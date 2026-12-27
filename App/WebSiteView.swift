import SwiftUI
import SwiftData
import WebKit
import BTCore
import BTUI

/// 网站源（P1-16 webHome）：启用开关 + 名称 + 网页地址 + 删除（对齐用户截图形态），
/// 侧边栏「网站」分区内嵌 WKWebView 浏览；持久化 cookie/localStorage 保留站点登录态。
struct WebSiteView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \WebSite.sortOrder) private var sites: [WebSite]
    @State private var selected: WebSite?
    @State private var showAdd = false

    private var enabledSites: [WebSite] { sites.filter(\.enabled) }

    var body: some View {
        HSplitView {
            siteList
                .frame(minWidth: 180, idealWidth: 200, maxWidth: 260)
            browsePane
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle("网站")
        .toolbar {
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

/// 添加网站：名称 + 网页地址（截图形态的「添加」入口）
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

/// 内嵌浏览：细工具条（刷新 / 浏览器打开）+ WKWebView（持久化数据store）
struct WebBrowseView: View {
    let url: URL
    let title: String
    @State private var coordinator = Coordinator()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    coordinator.reload()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .help("刷新")
                Button {
                    NSWorkspace.shared.open(url)
                } label: {
                    Image(systemName: "safari")
                }
                .help("在浏览器打开")
                Spacer()
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.bar)

            Divider()
            WebViewContainer(url: url, coordinator: coordinator)
        }
    }

    @MainActor
    final class Coordinator: ObservableObject {
        var webView: WKWebView?
        func reload() { webView?.reload() }
    }
}

struct WebViewContainer: NSViewRepresentable {
    let url: URL
    let coordinator: WebBrowseView.Coordinator

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        // 持久化数据store：cookie/localStorage 跨会话保留（站点登录态）
        configuration.websiteDataStore = .default()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.allowsBackForwardNavigationGestures = true
        coordinator.webView = webView
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {
        coordinator.webView = nsView
    }
}
