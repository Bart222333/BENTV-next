import SwiftUI
import SwiftData
import BTCore
import BTUI

/// 主窗口分区。结构参照 参考源码/tvbox-silicon/App/RootView.swift 的 AppSection 模式
/// （分区枚举 + SF Symbols + 按需实装），裁剪为 BENTV 所需分区。
enum BentvSection: String, CaseIterable, Identifiable {
    // 直播（APTV 等价面）
    case live = "直播"
    case allSources = "全部来源"
    case favorites = "收藏"
    case recent = "最近播放"
    case subscriptions = "订阅管理"
    // TVBox / webHome（WebHomeTV 形态）
    case vod = "点播"
    case websites = "网站"
    // 设置（菜单栏入口的侧边栏等价物：详情区内嵌设置页）
    case settings = "设置"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .live: "dot.radiowaves.left.and.right"
        case .allSources: "square.stack.3d.up.fill"
        case .favorites: "heart.fill"
        case .recent: "clock.fill"
        case .subscriptions: "square.grid.2x2.fill"
        case .vod: "play.rectangle.fill"
        case .websites: "globe"
        case .settings: "gearshape"
        }
    }

    /// 实装里程碑（技术方案 §七）
    var milestone: String {
        switch self {
        case .live, .favorites, .recent, .subscriptions: "M1"
        case .allSources, .websites: "M4"
        case .vod: "M6"
        case .settings: "M0"
        }
    }
}

/// 侧边栏选中项：订阅管理/点播/网站 三组可展开二级菜单
enum SidebarItem: Hashable {
    case live
    case allSources
    case favorites
    case recent
    case subscriptionList   // 订阅管理 > 订阅
    case sourceList         // 订阅管理 > 站源
    case vod(siteAPI: String?)   // 点播 > 站源（nil = 站源选择页）
    case website(url: String?)   // 网站 > 站点（nil = 列表视图）
    case settings
}

struct RootView: View {
    @Environment(\.modelContext) private var context
    @State private var selection: SidebarItem? = .live
    @State private var expanded: Set<String> = []
    @Query(sort: \TvBoxConfig.title) private var configs: [TvBoxConfig]
    @Query(sort: \WebSite.sortOrder) private var websites: [WebSite]

    private var enabledSites: [TvBoxSite] {
        configs.filter(\.enabled).flatMap(\.sites).filter { $0.enabled }
    }

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            detail
        }
        .navigationTitle("BENTV")
        // webhome 桥 app.openLive / app.openVod → 主窗口分区切换
        .onReceive(NotificationCenter.default.publisher(for: .bentvWebHomeNavigate)) { note in
            if let raw = note.userInfo?["section"] as? String,
               let section = BentvSection(rawValue: raw) {
                navigate(from: section)
            }
        }
        .task {
            SubscriptionRefreshScheduler.shared.start(context: context)
        }
    }

    // MARK: - 侧边栏（三组可展开二级菜单）

    private var sidebar: some View {
        List(selection: $selection) {
            Label("直播", systemImage: "dot.radiowaves.left.and.right").tag(SidebarItem.live)
            Label("全部来源", systemImage: "square.stack.3d.up.fill").tag(SidebarItem.allSources)
            Label("收藏", systemImage: "heart.fill").tag(SidebarItem.favorites)
            Label("最近播放", systemImage: "clock.fill").tag(SidebarItem.recent)

            group("订阅管理", "square.grid.2x2.fill", key: "subs") {
                Label("订阅", systemImage: "doc.text").tag(SidebarItem.subscriptionList)
                Label("站源", systemImage: "play.rectangle").tag(SidebarItem.sourceList)
            }
            group("点播", "play.rectangle.fill", key: "vod") {
                ForEach(enabledSites) { site in
                    Label(site.name, systemImage: "curlybraces").tag(SidebarItem.vod(siteAPI: site.api))
                }
                Label("选择站源…", systemImage: "ellipsis.circle")
                    .tag(SidebarItem.vod(siteAPI: nil))
            }
            group("网站", "globe", key: "web") {
                ForEach(websites.filter(\.enabled)) { site in
                    Label(site.name, systemImage: "globe").tag(SidebarItem.website(url: site.url))
                }
                Label("网站列表…", systemImage: "ellipsis.circle")
                    .tag(SidebarItem.website(url: nil))
            }

            Label("设置", systemImage: "gearshape").tag(SidebarItem.settings)
        }
        .navigationSplitViewColumnWidth(min: 180, ideal: 228, max: 260)
    }

    /// 可展开分组：header 按钮切换展开，子项可选
    private func group(_ title: String, _ icon: String, key: String,
                       @ViewBuilder children: () -> some View) -> some View {
        Section {
            if expanded.contains(key) {
                children()
            }
        } header: {
            Button {
                if expanded.contains(key) { expanded.remove(key) }
                else { expanded.insert(key) }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: expanded.contains(key) ? "chevron.down" : "chevron.right")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                    Image(systemName: icon)
                    Text(title)
                }
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - 详情分区

    @ViewBuilder
    private var detail: some View {
        switch selection ?? .live {
        case .live:
            ChannelListView()
        case .allSources:
            ChannelListView(allSources: true)
        case .favorites:
            FavoritesView()
        case .recent:
            RecentView()
        case .subscriptionList:
            SubscriptionView(mode: .subscriptions)
        case .sourceList:
            SubscriptionView(mode: .sources)
        case .vod(let siteAPI):
            VodView(presetSiteAPI: siteAPI)
        case .website(let url):
            WebSiteView(presetURL: url)
        case .settings:
            // 侧边栏「设置」分区：内嵌设置页（窗口版经菜单/Cmd+, 仍可用）
            SettingsRootView(inline: true)
        }
    }

    private func navigate(from section: BentvSection) {
        switch section {
        case .live: selection = .live
        case .allSources: selection = .allSources
        case .favorites: selection = .favorites
        case .recent: selection = .recent
        case .subscriptions:
            selection = .subscriptionList
            expanded.insert("subs")
        case .vod:
            selection = .vod(siteAPI: nil)
            expanded.insert("vod")
        case .websites:
            selection = .website(url: nil)
            expanded.insert("web")
        case .settings: selection = .settings
        }
    }
}

/// 未实装分区占位页。
struct SectionPlaceholder: View {
    let section: BentvSection

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: section.icon)
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(BENTVTheme.accent)
            Text(section.rawValue)
                .font(.title2.bold())
            Text("骨架阶段（M0）· \(section.milestone) 里程碑实装")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

#Preview {
    RootView()
}
