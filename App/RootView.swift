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
    /// 分组展开态（默认展开；点分组名收起——用户定 2026-12-27）
    @State private var expanded: Set<String> = ["vod"]
    @State private var pendingDeleteSite: TvBoxSite?
    @State private var pendingDeleteWebsite: WebSite?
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
            // 点播置顶（用户定 2026-12-27）；分组可收起：点分组名切换
            groupHeader("点播", "play.rectangle.fill", key: "vod")
            if expanded.contains("vod") {
                ForEach(enabledSites) { site in
                    Label(siteDisplayName(site), systemImage: siteRowSymbol(site))
                        .tag(SidebarItem.vod(siteAPI: site.api))
                        .padding(.leading, 16)
                        .contextMenu {
                            Button(role: .destructive) {
                                pendingDeleteSite = site
                            } label: {
                                Label("删除订阅", systemImage: "trash")
                            }
                        }
                }
                ForEach(websites.filter(\.enabled)) { site in
                    Label(site.name, systemImage: "globe")
                        .tag(SidebarItem.website(url: site.url))
                        .padding(.leading, 16)
                        .contextMenu {
                            Button(role: .destructive) {
                                pendingDeleteWebsite = site
                            } label: {
                                Label("删除订阅", systemImage: "trash")
                            }
                        }
                }
            }
            Label("直播", systemImage: "play.tv.fill").tag(SidebarItem.live)
            Label("收藏", systemImage: "heart.fill").tag(SidebarItem.favorites)
            Label("最近播放", systemImage: "clock.fill").tag(SidebarItem.recent)
            Label("订阅管理", systemImage: "square.grid.2x2.fill").tag(SidebarItem.subscriptionList)
            Label("全部来源", systemImage: "square.stack.3d.up.fill").tag(SidebarItem.allSources)
            Label("设置", systemImage: "gearshape.fill").tag(SidebarItem.settings)
        }
        .navigationSplitViewColumnWidth(min: 180, ideal: 228, max: 260)
        .alert(
            pendingDeleteSite.map { "删除「\(siteDisplayName($0))」？" } ?? "",
            isPresented: Binding(
                get: { pendingDeleteSite != nil },
                set: { if !$0 { pendingDeleteSite = nil } }
            )
        ) {
            Button("取消", role: .cancel) { pendingDeleteSite = nil }
            Button("删除", role: .destructive) {
                if let site = pendingDeleteSite { deleteVodSite(site) }
                pendingDeleteSite = nil
            }
        } message: {
            if let site = pendingDeleteSite,
               let config = site.config, config.sites.count > 1 {
                Text("仅从此聚合订阅中移除该站源，不影响同订阅下的其他站源。")
            } else {
                Text("将同时删除对应的订阅配置。")
            }
        }
        .alert(
            pendingDeleteWebsite.map { "删除「\($0.name)」？" } ?? "",
            isPresented: Binding(
                get: { pendingDeleteWebsite != nil },
                set: { if !$0 { pendingDeleteWebsite = nil } }
            )
        ) {
            Button("取消", role: .cancel) { pendingDeleteWebsite = nil }
            Button("删除", role: .destructive) {
                if let site = pendingDeleteWebsite { deleteWebsite(site) }
                pendingDeleteWebsite = nil
            }
        } message: {
            Text("删除后将从侧边栏和网站列表中移除。")
        }
    }

    /// 分组头：点名称收起/展开子项（无箭头符号，用户定 2026-12-27）。
    /// Label 行渲染（用户定 2026-12-27 深夜：图标回之前一版——蓝色、与其他标题同尺寸）；
    /// 勿改回 Button+plain：plain 按钮不继承 List 行 tint → 图标渲染主色黑，
    /// 且 HStack 内 Image 尺寸与 Label 行图标不一致
    private func groupHeader(_ title: String, _ icon: String, key: String) -> some View {
        Label(title, systemImage: icon)
            .contentShape(Rectangle())
            .onTapGesture {
                if expanded.contains(key) { expanded.remove(key) }
                else { expanded.insert(key) }
            }
    }

    // MARK: - 详情分区

    @ViewBuilder
    private var detail: some View {
        switch selection ?? .live {
        case .live:
            ChannelListView()
        case .allSources:
            AllSourcesView(
                onOpenVod: { api in
                    expanded.insert("vod")
                    selection = .vod(siteAPI: api)
                },
                onOpenWebsite: { url in
                    expanded.insert("vod")
                    selection = .website(url: url)
                }
            )
        case .favorites:
            FavoritesView()
        case .recent:
            RecentView()
        case .subscriptionList, .sourceList:
            SubscriptionView(mode: .all)
        case .vod(let siteAPI):
            VodView(presetSiteAPI: siteAPI)
        case .website(let url):
            WebSiteView(preset: url.map(WebsitePreset.select) ?? .clear)
        case .settings:
            // 侧边栏「设置」分区：内嵌设置页（窗口版经菜单/Cmd+, 仍可用）
            SettingsRootView(inline: true)
        }
    }

    /// 侧边栏站源行符号（二级标题=线条风格；一级标题=填充，用户定 2026-12-27）：
    /// Rex/Widget 模块（js spider）→ f(x)（与全部来源统一）；Python → </>；HTTP → network
    private func siteRowSymbol(_ site: TvBoxSite) -> String {
        let api = site.api.lowercased()
        if api.hasSuffix(".py") { return "chevron.left.forwardslash.chevron.right" }
        if api.contains("://") { return "network" }
        return "function"
    }

    /// 单站源配置显示配置名（编辑 sheet 改的是配置名；站点名同步依赖「完成」，
    /// 显示层兜底防存量不一致时侧边栏显旧名）
    private func siteDisplayName(_ site: TvBoxSite) -> String {
        if let config = site.config, config.sites.count == 1 {
            return config.title.isEmpty ? site.name : config.title
        }
        return site.name
    }

    private func deleteVodSite(_ site: TvBoxSite) {
        let deletedAPI = site.api
        if let config = site.config, config.sites.count <= 1 {
            context.delete(config)
        } else {
            context.delete(site)
        }
        try? context.save()
        if selection == .vod(siteAPI: deletedAPI) {
            selection = .vod(siteAPI: nil)
        }
    }

    private func deleteWebsite(_ site: WebSite) {
        let deletedURL = site.url
        context.delete(site)
        try? context.save()
        if selection == .website(url: deletedURL) {
            selection = .website(url: nil)
        }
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
