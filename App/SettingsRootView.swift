import SwiftUI
import SwiftData
import ServiceManagement
import BTCore
import BTUI

/// 设置界面：全页签精简命名；「软件更新」页仅保留版本更新与项目地址。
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
            SoftwareUpdatePane()
                .tabItem { Label("软件更新", systemImage: "arrow.triangle.2.circlepath") }
        }
        .frame(width: inline ? .infinity : 640,
               height: inline ? .infinity : 420)
    }
}

// MARK: - 卡片行组件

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
            SettingsCardRow(label: "开机自启") {
                Toggle("", isOn: $launchAtLogin)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .onChange(of: launchAtLogin) { _, enabled in
                        if enabled {
                            try? SMAppService.mainApp.register()
                        } else {
                            try? SMAppService.mainApp.unregister()
                        }
                    }
            }
            SettingsGroupLabel(text: "订阅刷新")
            SettingsCardRow(label: "自动刷新") {
                Toggle("", isOn: $autoRefreshConfigs)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
            SettingsCardRow(label: "刷新间隔：\(refreshIntervalMinutes) 分钟") {
                Stepper("", value: $refreshIntervalMinutes, in: 5...1440, step: 5)
                    .labelsHidden()
                    .disabled(!autoRefreshConfigs)
            }
        }
        .onAppear {
            let status = SMAppService.mainApp.status
            if status == .enabled && !launchAtLogin {
                launchAtLogin = true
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
            SettingsCardRow(label: "图片缓存：\(Self.formatter.string(fromByteCount: cacheBytes))") {
                HStack(spacing: 8) {
                    Button("清除") { clear() }
                    Button("刷新") { measure() }
                }
            }
            SettingsCardRow(label: "自动更新封面") {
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
            SettingsCardRow(label: "播放内核", stacked: true) {
                Picker("", selection: $playerKernel) {
                    Text("自动").tag("auto")
                    Text("AVPlayer").tag("avplayer")
                    Text("FFmpeg").tag("ffmpeg")
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
            }
            SettingsCardRow(label: "硬件解码") {
                Toggle("", isOn: $videotoolbox)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
            SettingsCardRow(label: "HLS 去广告") {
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
            SettingsCardRow(label: "排序", stacked: true) {
                Picker("", selection: $channelSort) {
                    Text("按名称").tag("name")
                    Text("按分组").tag("group")
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
            }
            SettingsCardRow(label: "合并同名频道") {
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
            SettingsCardRow(label: "自动更新") {
                Toggle("", isOn: $epgAutoUpdate)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
            SettingsCardRow(label: "更新间隔：\(epgIntervalHours) 小时") {
                Stepper("", value: $epgIntervalHours, in: 1...168)
                    .labelsHidden()
                    .disabled(!epgAutoUpdate)
            }
        }
    }
}

// MARK: - 同步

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
            SettingsCardRow(label: "WebDAV 地址", stacked: true) {
                TextField("https://nas:5006（自动同步到 /BENTV）", text: $webDavUrl)
                    .textFieldStyle(.roundedBorder)
            }
            SettingsCardRow(label: "账号", stacked: true) {
                HStack(spacing: 8) {
                    TextField("用户名", text: $webDavUser)
                        .textFieldStyle(.roundedBorder)
                    SecureField("密码", text: $webDavPass)
                        .textFieldStyle(.roundedBorder)
                }
            }
            SettingsCardRow(label: "数据同步",
                            description: lastSyncAt > 0
                                ? "上次同步：\(Self.dateFormatter.string(from: Date(timeIntervalSince1970: lastSyncAt)))"
                                : "未同步",
                            stacked: true) {
                HStack(spacing: 8) {
                    Button("测试") {
                        runAction("正在连接...") {
                            try await WebDAVSyncService.testConnection(
                                baseURL: webDavUrl, user: webDavUser, pass: webDavPass
                            )
                        }
                    }
                    Button("上传") {
                        runAction("正在上传...") {
                            try await WebDAVSyncService.upload(
                                baseURL: webDavUrl, user: webDavUser, pass: webDavPass, context: modelContext
                            )
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    Button("拉取合并") {
                        runAction("正在拉取...") {
                            try await WebDAVSyncService.pull(
                                baseURL: webDavUrl, user: webDavUser, pass: webDavPass,
                                overwrite: false, context: modelContext
                            )
                        }
                    }
                    Button("覆盖恢复") {
                        runAction("正在恢复...") {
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
    @AppStorage("bentv.alternativeAutoSwitch") private var alternativeAutoSwitch = true
    @AppStorage("bentv.alternativeTimeoutSeconds") private var alternativeTimeout = 15
    @AppStorage("bentv.tmdbApiKey") private var tmdbApiKey = ""

    @State private var migrating = false
    @State private var migrationMessage: String?

    var body: some View {
        SettingsCardList {
            SettingsCardRow(label: "TMDB Key", stacked: true) {
                TextField("v3 API Key", text: $tmdbApiKey)
                    .textFieldStyle(.roundedBorder)
            }
            SettingsGroupLabel(text: "备选源")
            SettingsCardRow(label: "自动切换") {
                Toggle("", isOn: $alternativeAutoSwitch)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
            SettingsCardRow(label: "切源超时：\(alternativeTimeout) 秒") {
                Stepper("", value: $alternativeTimeout, in: 5...120)
                    .labelsHidden()
                    .disabled(!alternativeAutoSwitch)
            }
            SettingsGroupLabel(text: "数据")
            SettingsCardRow(label: "导入旧版频道",
                            description: migrationMessage) {
                Button {
                    migrating = true
                    Task {
                        defer { migrating = false }
                        do {
                            let count = try LegacyMigration.importLegacy(into: context)
                            migrationMessage = "已导入 \(count) 个频道"
                        } catch {
                            migrationMessage = "导入失败：\(error)"
                        }
                    }
                } label: {
                    if migrating {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("导入")
                    }
                }
                .disabled(migrating)
            }
        }
    }
}

// MARK: - 软件更新（仅保留更新与项目地址）

private enum AppUpdateError: LocalizedError {
    case badResponse(Int)
    case noRelease

    var errorDescription: String? {
        switch self {
        case .badResponse(let code): return "检查更新失败（HTTP \(code)）"
        case .noRelease: return "未找到可用版本信息"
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
    static let manifestURL = URL(string: "https://raw.githubusercontent.com/Bart222333/app-updates/main/versions.json")!
    static let defaultRepoURL = "https://github.com/Bart222333/BENTV-next"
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
        let effective = raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? defaultRepoURL : raw
        if let (owner, repo) = parseOwnerRepo(effective) {
            var components = URLComponents()
            components.scheme = "https"
            components.host = githubHost
            components.path = "/\(owner)/\(repo)"
            return components.url
        }
        return URL(string: effective)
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

    static func check(repoInput: String, currentVersion: String, currentBuild: Int) async throws -> AppUpdateInfo {
        // 1. 优先查询统一公开更新清单（Bart222333/app-updates/versions.json），私有仓库也可免鉴权检查与直下
        var manifestReq = URLRequest(url: manifestURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        manifestReq.setValue("BENTV-next/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        let (mData, mResp) = try await URLSession.shared.data(for: manifestReq)
        if let mHttp = mResp as? HTTPURLResponse {
            guard (200...299).contains(mHttp.statusCode) else {
                throw AppUpdateError.badResponse(mHttp.statusCode)
            }
            if let root = try? JSONSerialization.jsonObject(with: mData) as? [String: Any],
               let apps = root["apps"] as? [String: Any],
               let entry = (apps["BENTV-next"] as? [String: Any]),
               let latestVer = entry["version"] as? String, !latestVer.isEmpty {
                let latestBuild = entry["build"] as? Int ?? 0
                let notes = (entry["notes"] as? String) ?? ""
                #if arch(arm64)
                let preferredURLStr = (entry["macos_arm64_url"] as? String)
                    ?? (entry["macos_universal_url"] as? String)
                    ?? (entry["download_url"] as? String)
                #else
                let preferredURLStr = (entry["macos_universal_url"] as? String)
                    ?? (entry["download_url"] as? String)
                #endif
                let dlURL = preferredURLStr.flatMap(URL.init(string:)) ?? normalizeRepoURL(repoInput)
                let cmp = compareSemver(currentVersion, latestVer)
                let hasUpdate = cmp < 0 || (cmp == 0 && latestBuild > currentBuild)
                return AppUpdateInfo(
                    latestVersion: latestVer,
                    currentVersion: currentVersion,
                    notes: notes.trimmingCharacters(in: .whitespacesAndNewlines),
                    releaseURL: dlURL,
                    hasUpdate: hasUpdate
                )
            }
        }

        // 2. 若用户配置了其他第三方公开 GitHub 仓库，兜底查询 GitHub Releases API
        guard let (owner, repo) = parseOwnerRepo(repoInput),
              !(owner.lowercased() == "bart222333" && repo.lowercased() == "bentv-next") else {
            throw AppUpdateError.noRelease
        }
        let apiURL = URL(string: "https://\(githubAPIHost)/repos/\(owner)/\(repo)/releases/latest")!
        var req = URLRequest(url: apiURL, timeoutInterval: 12)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, http.statusCode != 200 {
            throw AppUpdateError.badResponse(http.statusCode)
        }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = obj["tag_name"] as? String, !tag.isEmpty else {
            throw AppUpdateError.noRelease
        }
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
}

struct SoftwareUpdatePane: View {
    @AppStorage("bentv.repoUrl") private var repoUrl = AppUpdateChecker.defaultRepoURL
    @State private var checking = false
    @State private var updateInfo: AppUpdateInfo?
    @State private var errorMessage: String?
    @State private var showRepoEditor = false
    @State private var repoDraft = ""
    @State private var copiedToast = false

    private var appVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.2.0"
    }

    private var buildNumber: Int {
        Int((Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "2") ?? 2
    }

    private var effectiveRepoDisplay: String {
        let trimmed = repoUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? AppUpdateChecker.defaultRepoURL : trimmed
    }

    var body: some View {
        SettingsCardList {
            SettingsCardRow(label: "软件更新",
                            description: "当前版本 v\(appVersion)") {
                Button {
                    triggerCheckUpdate()
                } label: {
                    if checking {
                        ProgressView()
                            .controlSize(.small)
                            .frame(width: 60)
                    } else {
                        Text("检查更新")
                    }
                }
                .disabled(checking)
            }

            SettingsCardRow(label: "项目地址",
                            description: effectiveRepoDisplay) {
                HStack(spacing: 8) {
                    if let url = AppUpdateChecker.normalizeRepoURL(effectiveRepoDisplay) {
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
                        repoDraft = effectiveRepoDisplay
                        showRepoEditor = true
                    }
                }
            }
        }
        .sheet(isPresented: $showRepoEditor) {
            VStack(alignment: .leading, spacing: 12) {
                Text("项目地址")
                    .font(.headline)
                TextField("https://github.com/owner/repo", text: $repoDraft)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 340)
                HStack {
                    Spacer()
                    Button("取消") { showRepoEditor = false }
                    Button("保存") {
                        let next = repoDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                        repoUrl = next.isEmpty ? AppUpdateChecker.defaultRepoURL : next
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
                    title: Text("发现新版本 v\(info.latestVersion.trimmingCharacters(in: CharacterSet(charactersIn: "vV")))"),
                    message: Text(info.notes.isEmpty
                        ? "当前版本：v\(info.currentVersion)"
                        : "当前版本：v\(info.currentVersion)\n\n\(info.notes.prefix(300))"),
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
                    message: Text("当前版本 v\(info.currentVersion)"),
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
        checking = true
        Task {
            do {
                updateInfo = try await AppUpdateChecker.check(
                    repoInput: effectiveRepoDisplay,
                    currentVersion: appVersion,
                    currentBuild: buildNumber
                )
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
