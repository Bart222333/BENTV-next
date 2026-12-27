import SwiftUI
import SwiftData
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

struct RootView: View {
    @State private var selection: BentvSection? = .live

    var body: some View {
        NavigationSplitView {
            List(BentvSection.allCases, selection: $selection) { section in
                Label(section.rawValue, systemImage: section.icon)
                    .tag(section)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 228, max: 260)
        } detail: {
            switch selection ?? .live {
            case .live:
                ChannelListView()
            case .allSources:
                ChannelListView(allSources: true)
            case .favorites:
                FavoritesView()
            case .recent:
                RecentView()
            case .subscriptions:
                SubscriptionView()
            case .websites:
                WebSiteView()
            case .vod:
                VodView()
            case .settings:
                // 侧边栏「设置」分区：内嵌设置页（窗口版经菜单/Cmd+, 仍可用）
                SettingsRootView(inline: true)
            }
        }
        .navigationTitle("BENTV")
        // webhome 桥 app.openLive / app.openVod → 主窗口分区切换
        .onReceive(NotificationCenter.default.publisher(for: .bentvWebHomeNavigate)) { note in
            if let raw = note.userInfo?["section"] as? String,
               let section = BentvSection(rawValue: raw) {
                selection = section
            }
        }
        .task {
            SubscriptionRefreshScheduler.shared.start(context: context)
        }
    }

    @Environment(\.modelContext) private var context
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
