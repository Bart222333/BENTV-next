import SwiftUI
import SwiftData
import WebKit
import ObjectiveC
import BTCore
import BTUI
import BTPlayer

/// 混合内容放行（best-effort；WebKit 私有入口随 OS 版本漂移，探测式降级防崩溃）：
/// - macOS ≤26：WKPreferences 私有 KVC 键 `allowMixedContent`（setter 或 ivar 路径）；
/// - macOS 27+：该私有键被移除（实测 NSUnknownKeyException 崩），`_setEnabled:forFeature:`
///   等 feature 入口亦无效，且无公开 API——保持系统默认（拦截 https 页内 http 子资源）。
private func applyMixedContentAllowance(to preferences: WKPreferences) {
    let setter = Selector(("setAllowMixedContent:"))
    if preferences.responds(to: setter) {
        preferences.perform(setter, with: true)
        return
    }
    let cls = object_getClass(preferences)!
    if class_getInstanceVariable(cls, "_allowMixedContent") != nil {
        preferences.setValue(true, forKey: "allowMixedContent")
    }
}

/// 网站 pane 预设态：keep=不动 / clear=回列表管理视图 / select=直开站点
enum WebsitePreset: Hashable {
    case keep, clear, select(String)
}

/// 网站源（P1-16 webHome）：启用开关 + 名称 + 网页地址 + 删除（对齐用户截图形态），
/// 侧边栏「网站」分区内嵌 WKWebView 浏览；持久化 cookie/localStorage 保留站点登录态。
struct WebSiteView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \WebSite.sortOrder) private var sites: [WebSite]
    @State private var selected: WebSite?
    @State private var showAdd = false
    @State private var showManageList = false

    var preset: WebsitePreset = .keep

    private var enabledSites: [WebSite] { sites.filter(\.enabled) }

    var body: some View {
        Group {
            if selected == nil {
                HSplitView {
                    siteList
                        .frame(minWidth: 180, idealWidth: 200, maxWidth: 260)
                    browsePane
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                browsePane
            }
        }
        .navigationTitle("网站")
        .toolbar {
            ToolbarItem {
                if selected != nil {
                    Button {
                        showManageList = true
                    } label: {
                        Label("网站管理…", systemImage: "slider.horizontal.3")
                    }
                }
            }
            ToolbarItem {
                Button {
                    showAdd = true
                } label: {
                    Label("添加网站", systemImage: "plus")
                }
            }
        }
        .sheet(isPresented: $showAdd) {
            AddWebSiteView()
        }
        .sheet(isPresented: $showManageList) {
            VStack(spacing: 0) {
                siteList
                Divider()
                HStack {
                    Spacer()
                    Button("完成") { showManageList = false }
                        .keyboardShortcut(.defaultAction)
                }
                .padding(10)
            }
            .frame(width: 440, height: 460)
        }
        .task(id: preset) {
            switch preset {
            case .keep:
                break
            case .clear:
                selected = nil
            case .select(let url):
                if selected?.url != url {
                    selected = sites.first(where: { $0.url == url })
                }
            }
        }
    }

    private var siteList: some View {
        List(selection: $selected) {
            ForEach(sites) { site in
                HStack(spacing: 8) {
                    Toggle("", isOn: Binding(
                        get: { site.enabled },
                        set: { site.enabled = $0; try? context.save() }
                    ))
                    .toggleStyle(.switch)
                    .scaleEffect(0.6)
                    .labelsHidden()
                    VStack(alignment: .leading, spacing: 2) {
                        Text(site.name)
                            .lineLimit(1)
                            .opacity(site.enabled ? 1 : 0.5)
                        Text(site.url)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .tag(site)
                .contextMenu {
                    Button("删除", role: .destructive) {
                        context.delete(site)
                        try? context.save()
                        if selected == site { selected = nil }
                    }
                    Button("浏览器打开") {
                        if let url = URL(string: site.url) {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
            }
        }
        .overlay {
            if sites.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "globe")
                        .font(.system(size: 36, weight: .light))
                        .foregroundStyle(BENTVTheme.accent)
                    Text("还没有网站").font(.headline)
                    Text("添加网页地址即可在 App 内浏览")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var browsePane: some View {
        if let selected, let url = URL(string: selected.url), selected.enabled {
            WebBrowseView(url: url, title: selected.name)
                .id(selected.id)
        } else {
            VStack(spacing: 10) {
                Image(systemName: "globe.desk")
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(BENTVTheme.accent)
                Text("选择网站开始浏览").font(.title2)
                if let selected, !selected.enabled {
                    Text("「\(selected.name)」已停用，打开启用开关即可浏览")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// 添加网站：名称 + 网页地址
struct AddWebSiteView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var urlString = ""

    var body: some View {
        VStack(spacing: 16) {
            Text("添加网站").font(.title3.bold())
            Form {
                TextField("名称", text: $name, prompt: Text("如「玩偶」"))
                TextField("网页地址", text: $urlString, prompt: Text("https://…"))
            }
            .formStyle(.grouped)
            HStack {
                Button("取消") { dismiss() }
                Spacer()
                Button("添加") {
                    let site = WebSite()
                    site.name = name.trimmingCharacters(in: .whitespaces)
                    site.url = SubscriptionService.normalizeAddress(urlString)
                    site.sortOrder = Int(Date().timeIntervalSince1970)
                    context.insert(site)
                    try? context.save()
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty
                            || urlString.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 440)
    }
}

/// 内嵌浏览：细工具条（后退 / 前进 / 刷新 / 域名胶囊 / 浏览器打开）+ WKWebView
/// + FongMi webhome 桥（WebHomeBridge：window.fm.* / native-resource 网关 / toast / 工具条显隐）
struct WebBrowseView: View {
    let url: URL
    let title: String
    @Environment(\.modelContext) private var context
    @State private var coordinator = Coordinator()
    @StateObject private var errorBox = WebLoadErrorBox()
    @StateObject private var uiState = WebHomeUIState()
    @Environment(\.openWindow) private var openWindow
    @Query(filter: #Predicate<Channel> { $0.lastPlayedAt != nil },
           sort: \Channel.lastPlayedAt, order: .reverse)
    private var recentChannels: [Channel]

    var body: some View {
        VStack(spacing: 0) {
            if uiState.toolbarVisible {
                HStack(spacing: 10) {
                    Button {
                        coordinator.goBack()
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    .help("后退")
                    Button {
                        coordinator.goForward()
                    } label: {
                        Image(systemName: "chevron.right")
                    }
                    .help("前进")
                    Button {
                        coordinator.reload()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .help("刷新")

                    Spacer()

                    HStack(spacing: 6) {
                        Image(systemName: "globe")
                            .font(.caption2)
                            .foregroundStyle(BENTVTheme.accent)
                        Text(title)
                            .font(.caption.weight(.medium))
                        Text(url.host ?? url.absoluteString)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(BENTVTheme.cardSurface))

                    Spacer()

                    Button {
                        NSWorkspace.shared.open(url)
                    } label: {
                        Image(systemName: "safari")
                    }
                    .help("在浏览器打开")
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.bar)
                Divider()
            }
            WebViewContainer(url: url, coordinator: coordinator, errorBox: errorBox,
                             uiState: uiState, siteName: title, siteURL: url.absoluteString,
                             historyProvider: historyItems) { playURL, playTitle, headers in
                Task {
                    let record = PlayRecord()
                    record.title = playTitle
                    record.url = playURL
                    record.sourceLabel = "网站·\(title)"
                    record.headers = headers
                    record.playedAt = Date()
                    context.insert(record)
                    try? context.save()
                    let payload = await PlayerLaunch.prepare(
                        url: playURL, title: playTitle, headers: headers)
                    PlayerWindowStore.shared.payload = payload
                    openWindow(id: "player")
                }
            }
            .overlay { errorOverlay }
            .overlay { toastOverlay }
        }
    }

    private func historyItems() -> [[String: Any]] {
        recentChannels.prefix(50).map { channel in
            [
                "name": channel.name,
                "url": channel.url,
                "time": channel.lastPlayedAt.map {
                    ISO8601DateFormatter().string(from: $0)
                } ?? "",
            ]
        }
    }

    @ViewBuilder
    private var errorOverlay: some View {
        let message = errorBox.message
        VStack(spacing: 8) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(.orange)
            Text(message ?? "")
                .font(.callout)
                .multilineTextAlignment(.center)
            Text("源站可能不可达或被 UA/混合内容拦截——重试、换网络代理，或浏览器打开")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button("重试") {
                    coordinator.reload()
                }
                .buttonStyle(.borderedProminent)
                Button("浏览器打开") {
                    NSWorkspace.shared.open(url)
                }
            }
        }
        .padding(20)
        .background(RoundedRectangle(cornerRadius: 12).fill(.ultraThinMaterial))
        .padding(30)
        .opacity(message == nil ? 0 : 1)
        .allowsHitTesting(message != nil)
    }

    private var toastOverlay: some View {
        VStack {
            Spacer()
            Text(uiState.toast ?? "")
                .font(.callout)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Capsule().fill(.ultraThinMaterial))
                .padding(.bottom, 28)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .opacity(uiState.toast == nil ? 0 : 1)
        .allowsHitTesting(false)
    }

    @MainActor
    final class Coordinator: ObservableObject {
        var webView: WKWebView?
        var bridge: WebHomeBridge?
        /// 强持有 navigationDelegate（WKWebView.navigationDelegate 为 weak，防立即释放）
        var navigationDelegate: WKNavigationDelegate?
        func reload() { webView?.reload() }
        func goBack() { if webView?.canGoBack == true { webView?.goBack() } }
        func goForward() { if webView?.canGoForward == true { webView?.goForward() } }
    }
}

@MainActor
final class WebHomeUIState: ObservableObject {
    @Published var toast: String?
    @Published var toolbarVisible = true

    func showToast(_ message: String) {
        toast = message
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            if self?.toast == message { self?.toast = nil }
        }
    }
}

@MainActor
final class WebLoadErrorBox: ObservableObject {
    @Published var message: String?
}

struct WebViewContainer: NSViewRepresentable {
    let url: URL
    let coordinator: WebBrowseView.Coordinator
    let errorBox: WebLoadErrorBox
    let uiState: WebHomeUIState
    let siteName: String
    let siteURL: String
    let historyProvider: @MainActor () -> [[String: Any]]
    let onPlay: @MainActor (String, String, [String: String]) -> Void

    func makeCoordinator() -> WebBrowseView.Coordinator { coordinator }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        applyMixedContentAllowance(to: configuration.preferences)
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.allowsBackForwardNavigationGestures = true
        webView.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
            + "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.4 Safari/605.1.15"
        coordinator.webView = webView

        let bridge = WebHomeBridge(siteName: siteName, siteURL: siteURL)
        bridge.onPlay = onPlay
        bridge.onToast = { message in uiState.showToast(message) }
        bridge.onToolbar = { visible in uiState.toolbarVisible = visible }
        bridge.historyProvider = historyProvider
        bridge.attach(to: webView)
        coordinator.bridge = bridge

        let delegate = NavigationDelegate(errorBox: errorBox)
        coordinator.navigationDelegate = delegate
        webView.navigationDelegate = delegate
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {
        coordinator.webView = nsView
    }

    static func dismantleNSView(_ nsView: WKWebView, coordinator: WebBrowseView.Coordinator) {
        coordinator.bridge?.detach()
        coordinator.bridge = nil
        coordinator.navigationDelegate = nil
    }

    final class NavigationDelegate: NSObject, WKNavigationDelegate {
        let errorBox: WebLoadErrorBox
        init(errorBox: WebLoadErrorBox) { self.errorBox = errorBox }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            MainActor.assumeIsolated {
                errorBox.message = nil
            }
        }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                     withError error: Error) {
            let message = error.localizedDescription
            MainActor.assumeIsolated {
                errorBox.message = message
            }
        }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!,
                     withError error: Error) {
            let message = error.localizedDescription
            MainActor.assumeIsolated {
                errorBox.message = message
            }
        }
    }
}
