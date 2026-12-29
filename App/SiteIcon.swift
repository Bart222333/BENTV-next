import SwiftUI
import AppKit
import SwiftData
import BTCore
import BTUI

/// 站源图标解析：域名推导（BTCore.SiteFavicon 纯函数链）→ favicon 候选探活 → 持久缓存。
/// 推导链：站点主页 URL → spider api URL → spider 文件内容扫描 → 名称启发。
/// 探活成功者写入 UserDefaults（下次启动即显示）；失败不持久化，下次启动可重试。
@MainActor
final class SiteIconManager: ObservableObject {
    static let shared = SiteIconManager()

    /// 缓存键（站源 api，空则名称）→ 探活成功的 favicon 地址
    @Published private var resolved: [String: String] = [:]
    private var inFlight: Set<String> = []

    private let defaultsKeyPrefix = "bentv.siteIcon."
    private var defaults: UserDefaults { .standard }

    /// 同步取已解析结果；未解析/失败 → nil（视图显示通用图标）
    func iconURLString(for site: TvBoxSite) -> String? {
        let key = cacheKey(for: site)
        if let cached = resolved[key] { return cached }
        if let persisted = defaults.string(forKey: defaultsKeyPrefix + key), !persisted.isEmpty {
            resolved[key] = persisted
            return persisted
        }
        return nil
    }

    /// 异步解析（幂等：已解析/解析中直接返回）
    func resolveIfNeeded(for site: TvBoxSite) {
        let key = cacheKey(for: site)
        guard resolved[key] == nil, !inFlight.contains(key) else { return }
        inFlight.insert(key)
        let name = site.name
        let api = site.api
        let homePageURL = site.homePageURL
        Task { [weak self] in
            let winner = await Self.probe(name: name, api: api, homePageURL: homePageURL)
            guard let self else { return }
            self.inFlight.remove(key)
            if let winner {
                self.resolved[key] = winner.absoluteString
                self.defaults.set(winner.absoluteString, forKey: self.defaultsKeyPrefix + key)
            }
        }
    }

    private func cacheKey(for site: TvBoxSite) -> String {
        site.api.isEmpty ? site.name : site.api
    }

    // MARK: - 非隔离探测（文件 IO 与网络不占主线程）

    /// 域名推导链 + 候选探活；全部失败 → nil
    nonisolated static func probe(name: String, api: String, homePageURL: String?) async -> URL? {
        guard let host = deriveHost(api: api, homePageURL: homePageURL, name: name) else { return nil }
        for candidate in SiteFavicon.candidateURLs(forHost: host) {
            if await isReachable(candidate) { return candidate }
        }
        return nil
    }

    /// 推导链：主页 URL → api URL → 本地 spider 文件内容扫描（前 128KB）→ 名称启发
    nonisolated static func deriveHost(api: String, homePageURL: String?, name: String) -> String? {
        if let host = SiteFavicon.host(from: homePageURL) { return host }
        if let host = SiteFavicon.host(from: api) { return host }
        if !api.isEmpty, !api.contains("://"),
           FileManager.default.fileExists(atPath: api),
           let handle = try? FileHandle(forReadingFrom: URL(fileURLWithPath: api)) {
            let prefix = try? handle.read(upToCount: 131_072)
            try? handle.close()
            if let prefix {
                // String(decoding:) 对截断的多字节容错（替换无效字节），扫描够用
                let contents = String(decoding: prefix, as: UTF8.self)
                if let host = SiteFavicon.host(fromSpiderContents: contents) { return host }
            }
        }
        return SiteFavicon.host(fromName: name)
    }

    /// 2xx 且返回体确实是可解码图片才视为可用图标源（过滤 SPA 站对 /favicon.ico 返回 200 HTML 的假阳性）
    nonisolated private static func isReachable(_ url: URL) async -> Bool {
        var request = URLRequest(url: url)
        request.timeoutInterval = 6
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36",
                         forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse,
                  (200...299).contains(http.statusCode),
                  !data.isEmpty else {
                return false
            }
            if let mime = http.mimeType?.lowercased(), mime.hasPrefix("text/") {
                return false
            }
            return NSImage(data: data) != nil
        } catch {
            return false
        }
    }
}

/// 站源行图标：favicon 优先（异步探活后显示），未解析/失败回落类型通用图标。
/// size 可缩（侧边栏 20pt 小芯片 / 选择站源页 36pt）
struct SiteIconView: View {
    let site: TvBoxSite
    var size: CGFloat = 36
    @ObservedObject private var manager = SiteIconManager.shared

    var body: some View {
        Group {
            if let urlString = manager.iconURLString(for: site), let url = URL(string: urlString) {
                AsyncImage(url: url) { image in
                    image.resizable().scaledToFit()
                } placeholder: {
                    fallback
                }
            } else {
                fallback
            }
        }
        .frame(width: size, height: size)
        .onAppear { manager.resolveIfNeeded(for: site) }
    }

    private var fallback: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.22)
                .fill(BENTVTheme.accent.opacity(0.12))
            Image(systemName: genericSymbol)
                .font(.system(size: size * 0.42, weight: .medium))
                .foregroundStyle(BENTVTheme.accent)
        }
    }

    private var genericSymbol: String {
        let api = site.api.lowercased()
        if api.hasSuffix(".py") { return "chevron.left.forwardslash.chevron.right" }
        if api.hasSuffix(".js") { return "function" }  // ƒ 比大括号秀气（用户定 2026-12-27）
        return "globe"
    }
}