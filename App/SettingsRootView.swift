import SwiftUI
import SwiftData
import BTCore
import BTUI

/// 设置窗口：7 页签语义对齐现版 BENTV（通用/缓存/视频/频道/EPG/高级/软件更新）。
/// 旧版最痛的工具栏 swizzle hack（bentv_compat.m）在此自然消失——标准 SwiftUI Settings。
/// `inline: true` 时供主窗口侧边栏「设置」分区内嵌（去窗口固定尺寸）。
/// 视觉风格对齐参考 App「界面显示」：小灰分组标签 + 圆角卡片行 + 行下灰字说明
///（用户定 2026-12-27）。
struct SettingsRootView: View {
    var inline: Bool = false

    var body: some View {
        TabView {
            GeneralSettingsPane()
                .tabItem { Label("通用", systemImage: "gearshape") }
            CacheSettingsPane()
                .tabItem { Label("缓存", systemImage: "externaldrive") }
            VideoSettingsPane()
                .tabItem { Label("视频", systemImage: "tv") }
            ChannelSettingsPane()
                .tabItem { Label("频道", systemImage: "antenna.radiowaves.left.and.right") }
            EPGSettingsPane()
                .tabItem { Label("EPG", systemImage: "calendar") }
            SyncSettingsPane()
                .tabItem { Label("同步", systemImage: "icloud") }
            AdvancedSettingsPane()
                .tabItem { Label("高级", systemImage: "slider.horizontal.3") }
            AboutPane()
                .tabItem { Label("软件更新", systemImage: "arrow.triangle.2.circlepath") }
        }
        .frame(width: inline ? .infinity : 640,
               height: inline ? .infinity : 420)
    }
}

// MARK: - 卡片行组件（参考 App「界面显示」风格）

/// 设置卡片行：标签+控制上行、灰字说明下行、圆角卡片底。
/// stacked=true 时控制控件整行置标签下方（radio/文本域等宽控件）。
struct SettingsCardRow<Control: View>: View {
    let label: String
    var description: String? = nil
    var stacked: Bool = false
    @ViewBuilder var control: () -> Control

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if stacked {
                Text(label).font(.system(size: 13))
                control()
            } else {
                HStack(spacing: 10) {
                    Text(label).font(.system(size: 13))
                    Spacer(minLength: 8)
                    control()
                }
            }
            if let description, !description.isEmpty {
                Text(description)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: BENTVCorner.md, style: .continuous)
                .fill(BENTVTheme.cardSurface)
        )
    }
}

/// 小灰分组标签（参考 FlClash / 参考 App 的分组标题）
struct SettingsGroupLabel: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.leading, 4)
            .padding(.top, 6)
    }
}

/// 设置卡片容器：中性页面底 + 限宽列 + 卡片间距
struct SettingsCardList<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                content()
            }
            .padding(20)
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(BENTVTheme.pageSurface)
    }
}

// MARK: - 通用

struct GeneralSettingsPane: View {
    @AppStorage("bentv.launchAtLogin") private var launchAtLogin = false
    @AppStorage("bentv.autoRefreshConfigs") private var autoRefreshConfigs = true
    @AppStorage("bentv.refreshIntervalMinutes") private var refreshIntervalMinutes = 60

    var body: some View {
        SettingsCardList {
            SettingsGroupLabel(text: "启动")
            SettingsCardRow(label: "登录时启动 BENTV") {
                Toggle("", isOn: $launchAtLogin)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
            SettingsGroupLabel(text: "订阅自动刷新")
            SettingsCardRow(label: "启用自动刷新",
                            description: "调度器每 60 秒巡检；仅对启用且开启自动刷新的远端订阅生效。") {
                Toggle("", isOn: $autoRefreshConfigs)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
            SettingsCardRow(label: "刷新间隔：\(refreshIntervalMinutes) 分钟",
                            stacked: true) {
                Stepper("", value: $refreshIntervalMinutes, in: 5...1440, step: 5)
                    .labelsHidden()
                    .disabled(!autoRefreshConfigs)
            }
        }
    }
}

// MARK: - 缓存

struct CacheSettingsPane: View {
    @AppStorage("bentv.autoRefreshPreview") private var autoRefreshPreview = false
    @State private var cacheBytes: Int64 = 0

    private static let formatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f
    }()

    var body: some View {
        SettingsCardList {
            SettingsGroupLabel(text: "预览图缓存")
            SettingsCardRow(label: "当前占用：\(Self.formatter.string(fromByteCount: cacheBytes))",
                            description: "目录：\(BTPaths.previewCache.path)") {
                HStack(spacing: 8) {
                    Button("清除") { clear() }
                    Button("重新统计") { measure() }
                }
            }
            SettingsCardRow(label: "自动刷新预览图") {
                Toggle("", isOn: $autoRefreshPreview)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
        }
        .onAppear(perform: measure)
    }

    private func measure() {
        cacheBytes = BTPaths.directorySize(BTPaths.previewCache)
    }

    private func clear() {
        let dir = BTPaths.previewCache
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        ThumbnailCache.shared.clearMemory()
        measure()
    }
}

// MARK: - 视频

struct VideoSettingsPane: View {
    @AppStorage("bentv.playerKernel") private var playerKernel = "auto"
    @AppStorage("bentv.videotoolbox") private var videotoolbox = true
    @AppStorage("bentv.hlsAdblock") private var hlsAdblock = true

    var body: some View {
        SettingsCardList {
            SettingsGroupLabel(text: "播放内核")
            SettingsCardRow(label: "内核策略",
                            description: "自动 = 双内核切换；AVPlayer HLS 优先；FFmpeg 兼容优先。",
                            stacked: true) {
                Picker("", selection: $playerKernel) {
                    Text("自动（双内核切换）").tag("auto")
                    Text("AVPlayer（HLS 优先）").tag("avplayer")
                    Text("FFmpeg（兼容优先）").tag("ffmpeg")
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
            }
            SettingsCardRow(label: "VideoToolbox 硬件解码") {
                Toggle("", isOn: $videotoolbox)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
            SettingsGroupLabel(text: "HLS 去广告")
            SettingsCardRow(label: "本地代理过滤（m3u8）",
                            description: "规则 + 启发式过滤 m3u8 流中的贴片/片头广告（移植自 Arcane 的 WebHTV 管线）。自定义规则：App Support/local.bart222.BENTV/Hls/rules.json（缺失时用内置默认）。") {
                Toggle("", isOn: $hlsAdblock)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
        }
    }
}

// MARK: - 频道

struct ChannelSettingsPane: View {
    @AppStorage("bentv.channelSort") private var channelSort = "name"
    @AppStorage("bentv.mergeDuplicates") private var mergeDuplicates = true
    @AppStorage("bentv.hideEmptyGroups") private var hideEmptyGroups = false

    var body: some View {
        SettingsCardList {
            SettingsGroupLabel(text: "列表")
            SettingsCardRow(label: "排序", stacked: true) {
                Picker("", selection: $channelSort) {
                    Text("名称").tag("name")
                    Text("分组").tag("group")
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
            }
            SettingsCardRow(label: "同名频道合并（主 + 备选）") {
                Toggle("", isOn: $mergeDuplicates)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
            SettingsCardRow(label: "隐藏空分组") {
                Toggle("", isOn: $hideEmptyGroups)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
        }
    }
}

// MARK: - EPG

struct EPGSettingsPane: View {
    @AppStorage("bentv.epgAutoUpdate") private var epgAutoUpdate = true
    @AppStorage("bentv.epgIntervalHours") private var epgIntervalHours = 12

    var body: some View {
        SettingsCardList {
            SettingsGroupLabel(text: "节目单")
            SettingsCardRow(label: "自动更新 EPG",
                            description: "EPG 地址在订阅内配置（M3 实装解析与节目单 UI）。") {
                Toggle("", isOn: $epgAutoUpdate)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
            SettingsCardRow(label: "更新间隔：\(epgIntervalHours) 小时", stacked: true) {
                Stepper("", value: $epgIntervalHours, in: 1...168)
                    .labelsHidden()
                    .disabled(!epgAutoUpdate)
            }
        }
    }
}

// MARK: - WebDAV 跨端同步

struct SyncSettingsPane: View {
    @Environment(\.modelContext) private var modelContext
    @AppStorage("bentv.webDavUrl") private var webDavUrl = ""
    @AppStorage("bentv.webDavUser") private var webDavUser = ""
    @AppStorage("bentv.webDavPass") private var webDavPass = ""
    @AppStorage("bentv.webDavLastSyncAt") private var lastSyncAt: Double = 0

    @State private var busy = false
    @State private var statusText: String? = nil
    @State private var isError = false

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()

    var body: some View {
        SettingsCardList {
            SettingsGroupLabel(text: "WebDAV 服务器（Mac ↔ Android 互通）")
            SettingsCardRow(label: "WebDAV 目录地址",
                            description: "适配威联通 QNAP NAS / 坚果云等标准 WebDAV；填写目录地址会自动读写 bentv_sync.json（不上传密码）。",
                            stacked: true) {
                TextField("https://nas:5006/BENTV", text: $webDavUrl)
                    .textFieldStyle(.roundedBorder)
            }
            SettingsCardRow(label: "账号与密码", stacked: true) {
                HStack(spacing: 8) {
                    TextField("用户名", text: $webDavUser)
                        .textFieldStyle(.roundedBorder)
                    SecureField("密码 / 应用密码", text: $webDavPass)
                        .textFieldStyle(.roundedBorder)
                }
            }
            SettingsGroupLabel(text: "同步操作")
            SettingsCardRow(label: "同步内容：直播订阅、点播站源、网站、收藏与播放历史",
                            description: lastSyncAt > 0
                                ? "上次同步：\(Self.dateFormatter.string(from: Date(timeIntervalSince1970: lastSyncAt)))"
                                : "尚未同步过",
                            stacked: true) {
                HStack(spacing: 8) {
                    Button("测试连接") {
                        runAction("正在测试连接...") {
                            try await WebDAVSyncService.testConnection(
                                baseURL: webDavUrl, user: webDavUser, pass: webDavPass
                            )
                        }
                    }
                    Button("上传至 WebDAV") {
                        runAction("正在上传同步...") {
                            try await WebDAVSyncService.upload(
                                baseURL: webDavUrl, user: webDavUser, pass: webDavPass, context: modelContext
                            )
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    Button("拉取合并") {
                        runAction("正在从 WebDAV 拉取合并...") {
                            try await WebDAVSyncService.pull(
                                baseURL: webDavUrl, user: webDavUser, pass: webDavPass,
                                overwrite: false, context: modelContext
                            )
                        }
                    }
                    Button("覆盖恢复") {
                        runAction("正在从 WebDAV 覆盖恢复...") {
                            try await WebDAVSyncService.pull(
                                baseURL: webDavUrl, user: webDavUser, pass: webDavPass,
                                overwrite: true, context: modelContext
                            )
                        }
                    }
                }
                .disabled(busy || webDavUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if let statusText {
                Text(statusText)
                    .font(.system(size: 12))
                    .foregroundStyle(isError ? Color.red : BENTVTheme.accent)
                    .padding(.horizontal, 4)
            }
        }
    }

    private func runAction(_ pending: String, work: @escaping @MainActor () async throws -> String) {
        busy = true
        isError = false
        statusText = pending
        Task {
            do {
                let msg = try await work()
                statusText = msg
                isError = false
            } catch {
                statusText = error.localizedDescription
                isError = true
            }
            busy = false
        }
    }
}

// MARK: - 高级

struct AdvancedSettingsPane: View {
    @Environment(\.modelContext) private var context
    @AppStorage("bentv.proxyMode") private var proxyMode = "system"
    @AppStorage("bentv.proxyHost") private var proxyHost = ""
    @AppStorage("bentv.proxyPort") private var proxyPort = ""
    @AppStorage("bentv.alternativeAutoSwitch") private var alternativeAutoSwitch = true
    @AppStorage("bentv.alternativeTimeoutSeconds") private var alternativeTimeout = 15
    @AppStorage("bentv.tmdbApiKey") private var tmdbApiKey = ""

    @State private var migrating = false
    @State private var migrationMessage: String?

    var body: some View {
        SettingsCardList {
            SettingsGroupLabel(text: "代理")
            SettingsCardRow(label: "模式", stacked: true) {
                Picker("", selection: $proxyMode) {
                    Text("跟随系统").tag("system")
                    Text("HTTP").tag("http")
                    Text("SOCKS5").tag("socks5")
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
            }
            if proxyMode != "system" {
                SettingsCardRow(label: "主机 / 端口", stacked: true) {
                    HStack(spacing: 8) {
                        TextField("主机", text: $proxyHost)
                            .textFieldStyle(.roundedBorder)
                        TextField("端口", text: $proxyPort)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 80)
                    }
                }
            }
            SettingsGroupLabel(text: "TMDB（Rex 官方站源）")
            SettingsCardRow(label: "API Key（v3）",
                            description: "「Rex TMDB 影视数据」模块拉取榜单/片单用；「动漫放送数据」无需 Key。修改后重新进入该站源即生效。",
                            stacked: true) {
                TextField("themoviedb.org 申请的 32 位 key", text: $tmdbApiKey)
                    .textFieldStyle(.roundedBorder)
            }
            SettingsGroupLabel(text: "备选频道")
            SettingsCardRow(label: "播放失败自动切换备选") {
                Toggle("", isOn: $alternativeAutoSwitch)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
            SettingsCardRow(label: "超时：\(alternativeTimeout) 秒", stacked: true) {
                Stepper("", value: $alternativeTimeout, in: 5...120)
                    .labelsHidden()
                    .disabled(!alternativeAutoSwitch)
            }
            SettingsGroupLabel(text: "数据迁移")
            SettingsCardRow(label: "从旧版 BENTV 导入频道",
                            description: migrationMessage ?? "一次性工具：从旧版库（Tools/old-db-channels-valid.json）导入有效频道。") {
                Button {
                    migrating = true
                    Task {
                        defer { migrating = false }
                        do {
                            let count = try LegacyMigration.importLegacy(into: context)
                            migrationMessage = "迁移完成：导入 \(count) 个频道"
                        } catch {
                            migrationMessage = "迁移失败：\(error)"
                        }
                    }
                } label: {
                    if migrating {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("旧版迁移")
                    }
                }
                .disabled(migrating)
            }
        }
    }
}

// MARK: - 软件更新 / 关于

private enum AppUpdateError: LocalizedError {
    case invalidRepo
    case badResponse(Int)
    case noRelease

    var errorDescription: String? {
        switch self {
        case .invalidRepo: return "项目地址格式无效，请填写 owner/repo 或 GitHub 仓库地址。"
        case .badResponse(let code): return "检查更新失败（HTTP \(code)）。"
        case .noRelease: return "仓库暂无 Release 或 Tag。"
        }
    }
}

private struct AppUpdateInfo: Identifiable {
    let id = UUID()
    let latestVersion: String
    let currentVersion: String
    let notes: String
    let releaseURL: URL?
    let hasUpdate: Bool
}

private enum AppUpdateChecker {
    static let githubHost = "github.com"
    static let githubAPIHost = "api.github.com"

    static func parseOwnerRepo(_ raw: String) -> (owner: String, repo: String)? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var cleaned = trimmed
        for prefix in ["https://\(githubHost)/", "http://\(githubHost)/", "\(githubHost)/"] {
            if cleaned.lowercased().hasPrefix(prefix) {
                cleaned = String(cleaned.dropFirst(prefix.count))
                break
            }
        }
        if cleaned.hasSuffix(".git") {
            cleaned = String(cleaned.dropLast(4))
        }
        let parts = cleaned.split(separator: "/").map(String.init)
        guard parts.count >= 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
        return (parts[0], parts[1])
    }

    static func normalizeRepoURL(_ raw: String) -> URL? {
        guard let (owner, repo) = parseOwnerRepo(raw) else { return nil }
        var components = URLComponents()
        components.scheme = "https"
        components.host = githubHost
        components.path = "/\(owner)/\(repo)"
        return components.url
    }

    static func compareSemver(_ lhs: String, _ rhs: String) -> Int {
        func parts(_ s: String) -> [Int] {
            let clean = s.trimmingCharacters(in: .whitespacesAndNewlines)
                .drop(while: { $0 == "v" || $0 == "V" })
                .split(separator: "-", maxSplits: 1).first ?? ""
            return clean.split(separator: ".").compactMap { Int($0) }
        }
        let a = parts(lhs)
        let b = parts(rhs)
        let maxLen = max(a.count, b.count)
        for i in 0..<maxLen {
            let av = i < a.count ? a[i] : 0
            let bv = i < b.count ? b[i] : 0
            if av != bv { return av < bv ? -1 : 1 }
        }
        return 0
    }

    static func check(repoInput: String, currentVersion: String) async throws -> AppUpdateInfo {
        guard let (owner, repo) = parseOwnerRepo(repoInput) else {
            throw AppUpdateError.invalidRepo
        }

        var latestComponents = URLComponents()
        latestComponents.scheme = "https"
        latestComponents.host = githubAPIHost
        latestComponents.path = "/repos/\(owner)/\(repo)/releases/latest"

        if let url = latestComponents.url {
            var req = URLRequest(url: url, timeoutInterval: 12)
            req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            let (data, resp) = try await URLSession.shared.data(for: req)
            if let http = resp as? HTTPURLResponse {
                if http.statusCode == 200,
                   let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let tag = obj["tag_name"] as? String, !tag.isEmpty {
                    let body = (obj["body"] as? String) ?? ""
                    let htmlURL = (obj["html_url"] as? String).flatMap(URL.init(string:))
                    return AppUpdateInfo(
                        latestVersion: tag,
                        currentVersion: currentVersion,
                        notes: body.trimmingCharacters(in: .whitespacesAndNewlines),
                        releaseURL: htmlURL ?? normalizeRepoURL(repoInput),
                        hasUpdate: compareSemver(currentVersion, tag) < 0
                    )
                }
                if http.statusCode != 404 {
                    throw AppUpdateError.badResponse(http.statusCode)
                }
            }
        }

        var tagsComponents = URLComponents()
        tagsComponents.scheme = "https"
        tagsComponents.host = githubAPIHost
        tagsComponents.path = "/repos/\(owner)/\(repo)/tags"
        tagsComponents.queryItems = [URLQueryItem(name: "per_page", value: "1")]
        guard let tagsURL = tagsComponents.url else { throw AppUpdateError.invalidRepo }
        var req = URLRequest(url: tagsURL, timeoutInterval: 12)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, http.statusCode != 200 {
            throw AppUpdateError.badResponse(http.statusCode)
        }
        guard let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              let first = arr.first,
              let name = first["name"] as? String, !name.isEmpty else {
            throw AppUpdateError.noRelease
        }
        return AppUpdateInfo(
            latestVersion: name,
            currentVersion: currentVersion,
            notes: "",
            releaseURL: normalizeRepoURL(repoInput),
            hasUpdate: compareSemver(currentVersion, name) < 0
        )
    }
}

struct AboutPane: View {
    @AppStorage("bentv.repoUrl") private var repoUrl = ""
    @State private var checking = false
    @State private var updateInfo: AppUpdateInfo?
    @State private var errorMessage: String?
    @State private var showRepoEditor = false
    @State private var repoDraft = ""
    @State private var copiedToast = false

    private var appVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.1.0"
    }

    private var buildNumber: String {
        (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "1"
    }

    var body: some View {
        SettingsCardList {
            VStack(spacing: 8) {
                Image(systemName: "tv.fill")
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(BENTVTheme.accent)
                Text("BENTV")
                    .font(.title2.bold())
                Text("版本 \(appVersion)（\(buildNumber)）· 重写版")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)

            SettingsGroupLabel(text: "版本与更新")
            SettingsCardRow(label: "检查更新",
                            description: repoUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                ? "请先在下方设置 GitHub 项目地址（owner/repo）。"
                                : "通过 GitHub Releases / Tags 检查新版本。") {
                Button {
                    triggerCheckUpdate()
                } label: {
                    if checking {
                        ProgressView()
                            .controlSize(.small)
                            .frame(width: 60)
                    } else {
                        Text("立即检查")
                    }
                }
                .disabled(checking)
            }

            SettingsCardRow(label: "项目地址",
                            description: repoUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                ? "未配置"
                                : repoUrl,
                            stacked: false) {
                HStack(spacing: 8) {
                    if let url = AppUpdateChecker.normalizeRepoURL(repoUrl) {
                        Button("打开") {
                            NSWorkspace.shared.open(url)
                        }
                        Button(copiedToast ? "已复制" : "复制") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(url.absoluteString, forType: .string)
                            copiedToast = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                copiedToast = false
                            }
                        }
                    }
                    Button("编辑") {
                        repoDraft = repoUrl
                        showRepoEditor = true
                    }
                }
            }

            SettingsGroupLabel(text: "说明")
            SettingsCardRow(label: "关于 BENTV",
                            description: "自研 SwiftUI 壳子，替代闭源 APTV 二进制 + dylib 注入方案。\n上游参考：APTV 1.4.2 · WebHomeTV（FongMi/CatVod 生态）\n技术方案：app开发/BENTV-重写技术方案.md") {
                EmptyView()
            }
        }
        .sheet(isPresented: $showRepoEditor) {
            VStack(alignment: .leading, spacing: 12) {
                Text("设置 GitHub 项目地址")
                    .font(.headline)
                Text("填写 owner/repo 或完整 GitHub 仓库地址，用于「检查更新」与快捷打开。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("owner/repo", text: $repoDraft)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 340)
                HStack {
                    Spacer()
                    Button("取消") { showRepoEditor = false }
                    Button("保存") {
                        repoUrl = repoDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                        showRepoEditor = false
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(20)
        }
        .alert(item: $updateInfo) { info in
            if info.hasUpdate {
                return Alert(
                    title: Text("发现新版本 \(info.latestVersion)"),
                    message: Text(info.notes.isEmpty
                        ? "当前版本：\(info.currentVersion)"
                        : "当前版本：\(info.currentVersion)\n\n\(info.notes.prefix(300))"),
                    primaryButton: .default(Text("前往下载")) {
                        if let url = info.releaseURL {
                            NSWorkspace.shared.open(url)
                        }
                    },
                    secondaryButton: .cancel(Text("稍后"))
                )
            } else {
                return Alert(
                    title: Text("已是最新版本"),
                    message: Text("当前版本 \(info.currentVersion)（最新：\(info.latestVersion)）"),
                    dismissButton: .default(Text("好"))
                )
            }
        }
        .alert("检查更新失败", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("好", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func triggerCheckUpdate() {
        let trimmed = repoUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            repoDraft = ""
            showRepoEditor = true
            return
        }
        checking = true
        Task {
            do {
                let info = try await AppUpdateChecker.check(repoInput: trimmed, currentVersion: appVersion)
                updateInfo = info
            } catch {
                errorMessage = error.localizedDescription
            }
            checking = false
        }
    }
}

#Preview {
    SettingsRootView()
}