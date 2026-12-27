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

    // MARK: - 侧边栏（分组头不可点；子项缩进常驻；网站并入点播）

    private var sidebar: some View {
        List(selection: $selection) {
            Label("直播", systemImage: "dot.radiowaves.left.and.right").tag(SidebarItem.live)
            Label("全部来源", systemImage: "square.stack.3d.up.fill").tag(SidebarItem.allSources)
            Label("收藏", systemImage: "heart.fill").tag(SidebarItem.favorites)
            Label("最近播放", systemImage: "clock.fill").tag(SidebarItem.recent)

            Label("订阅管理", systemImage: "square.grid.2x2.fill")
            Label("订阅", systemImage: "doc.text")
                .tag(SidebarItem.subscriptionList)
                .padding(.leading, 16)
            Label("站源", systemImage: "play.rectangle")
                .tag(SidebarItem.sourceList)
                .padding(.leading, 16)

            // 网站并入点播：二级菜单同列站源与网站（用户定 2026-12-27）
            Label("点播", systemImage: "play.rectangle.fill")
            ForEach(enabledSites) { site in
                Label(siteDisplayName(site), systemImage: siteRowSymbol(site))
                    .tag(SidebarItem.vod(siteAPI: site.api))
                    .padding(.leading, 16)
            }
            ForEach(websites.filter(\.enabled)) { site in
                Label(site.name, systemImage: "globe")
                    .tag(SidebarItem.website(url: site.url))
                    .padding(.leading, 16)
            }

            Label("设置", systemImage: "gearshape").tag(SidebarItem.settings)
        }
        .navigationSplitViewColumnWidth(min: 180, ideal: 228, max: 260)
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
            WebSiteView(preset: url.map(WebsitePreset.select) ?? .clear)
        case .settings:
            // 侧边栏「设置」分区：内嵌设置页（窗口版经菜单/Cmd+, 仍可用）
            SettingsRootView(inline: true)
        }
    }

    /// 侧边栏站源行符号（与网站行 globe 球形作区分，用户定 2026-12-27）：
    /// Rex/Widget 模块（js spider）→ 拼图块（模块隐喻）；Python → </>；
    /// HTTP 站源 → network；网页行（WebSite）保持 globe 球形
    private func siteRowSymbol(_ site: TvBoxSite) -> String {
        let api = site.api.lowercased()
        if api.hasSuffix(".py") { return "chevron.left.forwardslash.chevron.right" }
        if api.contains("://") { return "network" }
        return "puzzlepiece.extension.fill"
    }

    /// 单站源配置显示配置名（编辑 sheet 改的是配置名；站点名同步依赖「完成」，
    /// 显示层兜底防存量不一致时侧边栏显旧名）
    private func siteDisplayName(_ site: TvBoxSite) -> String {
        if let config = site.config, config.sites.count == 1 {
            return config.title.isEmpty ? site.name : config.title
        }
        return site.name
    }

    private func navigate(from section: BentvSection) {
        switch section {
        case .live: selection = .live
        case .allSources: selection = .allSources
        case .favorites: selection = .favorites
        case .recent: selection = .recent
        case .subscriptions: selection = .subscriptionList
        case .vod: selection = .vod(siteAPI: nil)
        case .websites: selection = .website(url: nil)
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
