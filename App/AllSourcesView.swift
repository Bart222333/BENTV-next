import SwiftUI
import SwiftData
import BTCore
import BTUI
import BTPlayer

/// 全部来源聚合页：统一汇总「点播站源（TVBox/JS/Python）+ 网站（webHome）+ 直播频道（m3u）」
/// 支持顶部类型筛选胶囊 + 统一搜索框过滤；点播/网站点击直达，直播频道点击直接播放。
struct AllSourcesView: View {
    let onOpenVod: (String) -> Void
    let onOpenWebsite: (String) -> Void

    @Environment(\.modelContext) private var context
    @Environment(\.openWindow) private var openWindow
    @Query(sort: \TvBoxConfig.title) private var tvBoxConfigs: [TvBoxConfig]
    @Query(sort: \WebSite.sortOrder) private var websites: [WebSite]
    @Query(sort: \Subscription.title) private var subscriptions: [Subscription]
    @Query(sort: \Channel.name) private var allChannels: [Channel]

    enum Scope: String, CaseIterable, Identifiable {
        case all = "全部"
        case vod = "点播站源"
        case web = "网站"
        case live = "直播频道"
        var id: String { rawValue }
    }

    @State private var scope: Scope = .all
    @State private var search = ""

    private var query: String {
        search.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var enabledVodSites: [TvBoxSite] {
        tvBoxConfigs.filter(\.enabled)
            .flatMap(\.sites)
            .filter(\.enabled)
    }

    private var enabledWebSites: [WebSite] {
        websites.filter(\.enabled)
    }

    private var enabledSubMap: [PersistentIdentifier: String] {
        Dictionary(uniqueKeysWithValues: subscriptions.filter(\.enabled).map { ($0.id, $0.title) })
    }

    private var enabledLiveChannels: [Channel] {
        allChannels.filter { channel in
            guard let sid = channel.subscription?.id else { return false }
            return enabledSubMap[sid] != nil
        }
    }

    private var filteredVodSites: [TvBoxSite] {
        guard !query.isEmpty else { return enabledVodSites }
        return enabledVodSites.filter { site in
            siteDisplayName(site).localizedCaseInsensitiveContains(query)
                || site.api.localizedCaseInsensitiveContains(query)
                || (site.config?.title.localizedCaseInsensitiveContains(query) ?? false)
        }
    }

    private var filteredWebSites: [WebSite] {
        guard !query.isEmpty else { return enabledWebSites }
        return enabledWebSites.filter { site in
            site.name.localizedCaseInsensitiveContains(query)
                || site.url.localizedCaseInsensitiveContains(query)
        }
    }

    private var filteredLiveChannels: [Channel] {
        guard !query.isEmpty else { return enabledLiveChannels }
        return enabledLiveChannels.filter { channel in
            channel.name.localizedCaseInsensitiveContains(query)
                || (channel.groupTitle?.localizedCaseInsensitiveContains(query) ?? false)
                || (channel.subscription?.title.localizedCaseInsensitiveContains(query) ?? false)
        }
    }

    private var totalCount: Int {
        enabledVodSites.count + enabledWebSites.count + enabledLiveChannels.count
    }

    private var isEmptyResult: Bool {
        switch scope {
        case .all:
            return filteredVodSites.isEmpty && filteredWebSites.isEmpty && filteredLiveChannels.isEmpty
        case .vod:
            return filteredVodSites.isEmpty
        case .web:
            return filteredWebSites.isEmpty
        case .live:
            return filteredLiveChannels.isEmpty
        }
    }

    private let cardColumns = [
        GridItem(.adaptive(minimum: 220, maximum: 300), spacing: 12)
    ]

    var body: some View {
        VStack(spacing: 0) {
            scopeFilterBar
            BENTVHairline()
            if totalCount == 0 {
                emptyAllState
            } else if isEmptyResult {
                emptySearchState
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 22) {
                        if (scope == .all || scope == .vod) && !filteredVodSites.isEmpty {
                            vodSection
                        }
                        if (scope == .all || scope == .web) && !filteredWebSites.isEmpty {
                            webSection
                        }
                        if (scope == .all || scope == .live) && !filteredLiveChannels.isEmpty {
                            liveSection
                        }
                    }
                    .padding(20)
                }
            }
        }
        .background(BENTVTheme.pageSurface)
        .navigationTitle("全部来源")
        .searchable(text: $search, placement: .toolbar, prompt: "搜索站源、网站或直播频道")
    }

    // MARK: - 顶部筛选胶囊条

    private var scopeFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Scope.allCases) { item in
                    let isSelected = scope == item
                    Button {
                        scope = item
                    } label: {
                        HStack(spacing: 5) {
                            Text(item.rawValue)
                                .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                            Text("\(count(for: item))")
                                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                                .opacity(0.78)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(
                            Capsule().fill(isSelected ? BENTVTheme.accent : BENTVTheme.blockSurface)
                        )
                        .foregroundStyle(isSelected ? Color.white : Color.primary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
        }
        .background(.bar)
    }

    private func count(for item: Scope) -> Int {
        switch item {
        case .all: return filteredVodSites.count + filteredWebSites.count + filteredLiveChannels.count
        case .vod: return filteredVodSites.count
        case .web: return filteredWebSites.count
        case .live: return filteredLiveChannels.count
        }
    }

    // MARK: - 点播站源区

    private var vodSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(title: "点播站源", count: filteredVodSites.count, icon: "play.rectangle.fill")
            LazyVGrid(columns: cardColumns, spacing: 10) {
                ForEach(filteredVodSites) { site in
                    AllSourceEntryCard(
                        title: siteDisplayName(site),
                        subtitle: vodEngineLabel(site),
                        badge: site.config?.title ?? "TVBox"
                    ) {
                        SiteIconView(site: site)
                    } onTap: {
                        onOpenVod(site.api)
                    }
                }
            }
        }
    }

    // MARK: - 网站源区

    private var webSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(title: "网站", count: filteredWebSites.count, icon: "globe")
            LazyVGrid(columns: cardColumns, spacing: 10) {
                ForEach(filteredWebSites) { site in
                    AllSourceEntryCard(
                        title: site.name,
                        subtitle: URL(string: site.url)?.host ?? site.url,
                        badge: "网站"
                    ) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(BENTVTheme.accent.opacity(0.14))
                            Image(systemName: "globe")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(BENTVTheme.accent)
                        }
                        .frame(width: 28, height: 28)
                    } onTap: {
                        onOpenWebsite(site.url)
                    }
                }
            }
        }
    }

    // MARK: - 直播频道区

    private var liveSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(title: "直播频道", count: filteredLiveChannels.count, icon: "play.tv.fill")
            LazyVStack(spacing: 4) {
                ForEach(filteredLiveChannels) { channel in
                    ChannelRow(
                        channel: channel,
                        sourceBadge: (channel.subscription?.id).flatMap { enabledSubMap[$0] }
                    ) {
                        play(channel)
                    }
                    .padding(.horizontal, 6)
                    .background(
                        RoundedRectangle(cornerRadius: BENTVCorner.md, style: .continuous)
                            .fill(BENTVTheme.cardSurface)
                    )
                }
            }
        }
    }

    // MARK: - 辅助组件

    private func sectionHeader(title: String, count: Int, icon: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(BENTVTheme.accent)
            Text(title)
                .font(.title3.bold())
            Text("\(count)")
                .font(.caption.monospacedDigit())
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Capsule().fill(BENTVTheme.accent.opacity(0.14)))
                .foregroundStyle(BENTVTheme.accent)
            Spacer()
        }
    }

    private var emptyAllState: some View {
        VStack(spacing: 10) {
            Image(systemName: "square.stack.3d.up")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(BENTVTheme.accent)
            Text("还没有启用的来源").font(.title2)
            Text("在「订阅管理」添加 m3u 订阅、TVBox 站源，或添加网站后都会汇总在这里")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptySearchState: some View {
        VStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.secondary)
            Text("没有匹配的来源")
                .font(.headline)
            if !query.isEmpty || scope != .all {
                Button("重置筛选") {
                    search = ""
                    scope = .all
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func siteDisplayName(_ site: TvBoxSite) -> String {
        if let config = site.config, config.sites.count == 1 {
            return config.title.isEmpty ? site.name : config.title
        }
        return site.name
    }

    private func vodEngineLabel(_ site: TvBoxSite) -> String {
        let lower = site.api.lowercased()
        if lower.hasSuffix(".py") { return "Python Spider" }
        if lower.hasSuffix(".js") { return "JS / Widget 模块" }
        return "HTTP API 站源"
    }

    private func play(_ channel: Channel) {
        channel.lastPlayedAt = Date()
        try? context.save()
        Task {
            let payload = await PlayerLaunch.prepare(
                url: channel.url,
                title: channel.name,
                headers: channel.effectivePlaybackHeaders,
                alternatives: channel.alternatives
            )
            PlayerWindowStore.shared.payload = payload
            openWindow(id: "player")
        }
    }
}

/// 全部来源页：点播站源 / 网站 卡片入口（带 hover 高亮）
private struct AllSourceEntryCard<Icon: View>: View {
    let title: String
    let subtitle: String
    let badge: String
    @ViewBuilder var icon: () -> Icon
    let onTap: () -> Void

    @State private var hovered = false

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 10) {
                icon()
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .medium))
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        Text(badge)
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(BENTVTheme.accent.opacity(0.14)))
                            .foregroundStyle(BENTVTheme.accent)
                            .lineLimit(1)
                        Text(subtitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(hovered ? BENTVTheme.accent : .secondary)
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: BENTVCorner.md, style: .continuous)
                    .fill(BENTVTheme.cardSurface)
                    .overlay(
                        RoundedRectangle(cornerRadius: BENTVCorner.md, style: .continuous)
                            .fill(hovered ? BENTVTheme.cardHoverSurface : Color.clear)
                    )
            )
            .animation(BENTVMotion.snappy, value: hovered)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in hovered = hovering }
    }
}
