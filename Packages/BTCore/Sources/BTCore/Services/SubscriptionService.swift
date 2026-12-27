import Foundation
import SwiftData

/// 订阅导入/刷新/选择服务（P0-1）。@MainActor：所有写操作经 ModelContext。
@MainActor
public enum SubscriptionService {

    public enum ServiceError: Error, CustomStringConvertible {
        case invalidAddress(String)
        case downloadFailed(String)
        case emptyResult
        case missingSource(String)

        public var description: String {
            switch self {
            case .invalidAddress(let value): return "地址无效：\(value)"
            case .downloadFailed(let message): return "下载失败：\(message)"
            case .emptyResult: return "解析结果为 0 个频道"
            case .missingSource(let message): return message
            }
        }
    }

    // MARK: - 导入

    /// 远端订阅（URL + 可选 Basic 认证 / 自定义头），下载→解析→入库
    public static func addRemote(title: String, urlString: String,
                                 username: String? = nil, password: String? = nil,
                                 headers: [String: String] = [:],
                                 into context: ModelContext) async throws -> Subscription {
        let normalized = normalizeAddress(urlString)
        let result = try await downloadAndParse(urlString: normalized,
                                                username: username, password: password,
                                                headers: headers)
        let sub = Subscription()
        sub.title = title.isEmpty ? (normalized as NSString).lastPathComponent : title
        sub.kind = .remoteURL
        sub.remoteURL = normalized
        sub.remoteURLs = [normalized]
        sub.username = username
        sub.password = password
        sub.httpHeaders = headers
        context.insert(sub)
        apply(result, to: sub, context: context)
        try context.save()
        return sub
    }

    /// 本地 m3u/txt 文件导入
    public static func addFile(title: String, path: String,
                               into context: ModelContext) throws -> Subscription {
        let result = try M3UParser.parseFile(URL(fileURLWithPath: path))
        guard !result.channels.isEmpty else { throw ServiceError.emptyResult }
        let sub = Subscription()
        sub.title = title.isEmpty ? (path as NSString).lastPathComponent : title
        sub.kind = .localFile
        sub.sourcePath = path
        context.insert(sub)
        apply(result, to: sub, context: context)
        try context.save()
        return sub
    }

    /// 单频道添加（对应旧版「单频道配置」，复用同一条 singleChannel 配置）
    @discardableResult
    public static func addSingleChannel(name: String, url: String, group: String?,
                                        headers: [String: String] = [:],
                                        into context: ModelContext) throws -> Subscription {
        let normalized = normalizeAddress(url)
        let sub: Subscription
        if let existing = try fetchSubscriptions(context).first(where: { $0.kindRaw == Subscription.Kind.singleChannel.rawValue }) {
            sub = existing
        } else {
            sub = Subscription()
            sub.title = "单频道"
            sub.kind = .singleChannel
            context.insert(sub)
        }
        let channel = Channel()
        channel.name = name.isEmpty ? defaultName(forURL: normalized) : name
        channel.url = normalized
        channel.groupTitle = group
        channel.httpHeaders = headers
        channel.subscription = sub
        context.insert(channel)
        try context.save()
        return sub
    }

    // MARK: - 刷新 / 删除 / 选择

    /// 重新拉取并替换频道（自动刷新与手动刷新共用）
    public static func refresh(_ sub: Subscription) async throws {
        let context = sub.modelContext
        switch sub.kind {
        case .remoteURL:
            let address = sub.remoteURL ?? sub.remoteURLs.first ?? ""
            guard !address.isEmpty else { throw ServiceError.missingSource("订阅缺少地址") }
            let result = try await downloadAndParse(urlString: address,
                                                    username: sub.username, password: sub.password,
                                                    headers: sub.httpHeaders)
            apply(result, to: sub, context: context!)
        case .localFile:
            guard let path = sub.sourcePath else { throw ServiceError.missingSource("本地文件路径缺失") }
            let result = try M3UParser.parseFile(URL(fileURLWithPath: path))
            apply(result, to: sub, context: context!)
        case .singleChannel, .legacy:
            // 单频道与旧版迁移产物无远端/文件源可重拉
            return
        }
        sub.updatedAt = Date()
        try context?.save()
    }

    public static func remove(_ sub: Subscription, from context: ModelContext) throws {
        context.delete(sub) // channels 级联删除
        try context.save()
    }

    /// 选定当前配置（排他，对应旧版 selectConfigId）
    public static func select(_ sub: Subscription, in context: ModelContext) throws {
        for candidate in try fetchSubscriptions(context) {
            candidate.isSelected = (candidate == sub)
        }
        try context.save()
    }

    public static func fetchSubscriptions(_ context: ModelContext) throws -> [Subscription] {
        try context.fetch(FetchDescriptor<Subscription>(sortBy: [SortDescriptor(\.title)]))
    }

    // MARK: - 内部

    private static func apply(_ result: M3UParseResult, to sub: Subscription, context: ModelContext) {
        for old in sub.channels { context.delete(old) }
        sub.channels = []
        for parsed in result.channels {
            let channel = Channel()
            channel.name = parsed.name
            channel.tvgID = parsed.tvgID
            channel.tvgLogo = parsed.tvgLogo
            channel.groupTitle = parsed.groupTitle
            channel.url = parsed.url
            channel.httpHeaders = parsed.httpHeaders
            channel.alternatives = parsed.alternatives
            channel.subscription = sub
            context.insert(channel)
        }
        sub.updatedAt = Date()
    }

    private static func downloadAndParse(urlString: String, username: String?,
                                         password: String?, headers: [String: String]) async throws -> M3UParseResult {
        guard let url = URL(string: urlString) else { throw ServiceError.invalidAddress(urlString) }
        var request = URLRequest(url: url)
        request.timeoutInterval = 60
        if let username, !username.isEmpty {
            let token = "\(username):\(password ?? "")".data(using: .utf8)!.base64EncodedString()
            request.setValue("Basic \(token)", forHTTPHeaderField: "Authorization")
        }
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw ServiceError.downloadFailed("HTTP \(http.statusCode)")
        }
        let text = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .isoLatin1)
            ?? ""
        let result = M3UParser.parse(text: text)
        guard !result.channels.isEmpty else { throw ServiceError.emptyResult }
        return result
    }

    /// 无 scheme 的地址补 https://（用户常直接粘贴 host:port/path）
    public nonisolated static func normalizeAddress(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.contains("://") ? trimmed : "https://\(trimmed)"
    }

    /// .js/.py 为 spider 站源文件（非 m3u 订阅）：导入时应进站源而非订阅
    public nonisolated static func spiderFileKind(pathOrURL: String) -> Bool {
        let lower = pathOrURL.lowercased()
        return lower.hasSuffix(".js") || lower.hasSuffix(".py")
    }

    /// 导入 spider 站源（.js/.py 文件或 URL）为单站点 TVBox 配置
    @discardableResult
    public static func addSpiderSource(title: String, path: String?, url: String?,
                                       into context: ModelContext) throws -> TvBoxConfig {
        let config = TvBoxConfig()
        config.title = title.isEmpty
            ? (((path ?? url) ?? "") as NSString).lastPathComponent
            : title
        config.sourcePath = path
        config.sourceURL = url
        context.insert(config)
        let site = TvBoxSite()
        site.key = config.title
        site.name = config.title
        site.type = 3
        site.api = url ?? path ?? ""
        site.sortOrder = 0
        site.config = config
        context.insert(site)
        try context.save()
        return config
    }

    private static func defaultName(forURL url: String) -> String {
        let base = url.split(whereSeparator: { $0 == "?" || $0 == "#" }).first.map(String.init) ?? url
        return (base as NSString).lastPathComponent
    }
}
