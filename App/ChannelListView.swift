import SwiftUI
import AppKit
import SwiftData
import BTCore
import BTUI
import BTPlayer

/// 播放目标：频道 + 实际地址 + 站点头（历史遗留定义，播放统一走 PlayerWindowStore）
struct PlayTarget: Identifiable {
    let id = UUID()
    let channel: Channel?
    let url: String
    let title: String
    var headers: [String: String] = [:]
}

/// 直播频道列表（P0-3/P0-4）：配置选择 + 分组快捷胶囊 + 搜索 + 收藏/最近播放 + 备选源播放。
/// `allSources: true` 时为「全部来源」聚合视图（P1-15）：合并所有启用配置的频道，行内标注来源。
struct ChannelListView: View {
    var allSources: Bool = false

    @Environment(\.modelContext) private var context
    @Environment(\.openWindow) private var openWindow
    @Query(sort: \Subscription.title) private var subscriptions: [Subscription]
    @Query(sort: \Channel.name) private var allChannels: [Channel]

    @AppStorage("bentv.channelSort") private var channelSort = "name"
    @AppStorage("bentv.hideEmptyGroups") private var hideEmptyGroups = false

    @State private var displayedSub: Subscription?
    @State private var search = ""
    @State private var groupFilter: String?

    private var activeSub: Subscription? {
        if allSources { return nil }
        return displayedSub ?? subscriptions.first(where: \.isSelected) ?? subscriptions.first(where: { $0.enabled })
    }

    private var scopeSubs: [Subscription] {
        if allSources { return subscriptions.filter(\.enabled) }
        return activeSub.map { [$0] } ?? []
    }

    private var sourceTitles: [PersistentIdentifier: String] {
        Dictionary(uniqueKeysWithValues: subscriptions.map { ($0.id, $0.title) })
    }

    private var subChannels: [Channel] {
        let ids = Set(scopeSubs.map(\.id))
        return allChannels.filter { channel in
            guard let sid = channel.subscription?.id else { return false }
            return ids.contains(sid)
        }
    }

    private var groups: [String] {
        let raw = subChannels.compactMap { channel -> String? in
            let title = channel.groupTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if title.isEmpty { return hideEmptyGroups ? nil : "未分组" }
            return title
        }
        return Array(Set(raw)).sorted()
    }

    private var filtered: [Channel] {
        var result = subChannels
        if let groupFilter {
            result = result.filter { channel in
                let title = channel.groupTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let normalized = title.isEmpty ? "未分组" : title
                return normalized == groupFilter
            }
        }
        let query = search.trimmingCharacters(in: .whitespaces)
        if !query.isEmpty {
            result = result.filter {
                $0.name.localizedCaseInsensitiveContains(query)
                    || ($0.groupTitle?.localizedCaseInsensitiveContains(query) ?? false)
            }
        }
        if channelSort == "group" {
            result.sort { lhs, rhs in
                let lg = lhs.groupTitle ?? ""
                let rg = rhs.groupTitle ?? ""
                if lg != rg { return lg.localizedCompare(rg) == .orderedAscending }
                return lhs.name.localizedCompare(rhs.name) == .orderedAscending
            }
        }
        return result
    }

    var body: some View {
        Group {
            if scopeSubs.isEmpty {
                emptyState
            } else {
                channelList
                    .safeAreaInset(edge: .top, spacing: 0) {
                        if !groups.isEmpty {
                            groupFilterBar
                                .padding(.horizontal, 14)
                                .padding(.top, 10)
                                .padding(.bottom, 6)
                        }
                    }
            }
        }
        .navigationTitle(allSources ? "全部来源" : activeSub?.title ?? "直播")
        .toolbar {
            if !allSources {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        ForEach(subscriptions.filter { $0.enabled }) { sub in
                            Button {
                                displayedSub = sub
                                groupFilter = nil
                            } label: {
                                HStack {
                                    Text(sub.title)
                                    if sub.id == activeSub?.id {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        Label("配置", systemImage: "slider.horizontal.3")
                    }
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button {
                        groupFilter = nil
                    } label: {
                        HStack {
                            Text("全部分组")
                            if groupFilter == nil { Image(systemName: "checkmark") }
                        }
                    }
                    ForEach(groups, id: \.self) { group in
                        Button {
                            groupFilter = group
                        } label: {
                            HStack {
                                Text(group)
                                if groupFilter == group { Image(systemName: "checkmark") }
                            }
                        }
                    }
                } label: {
                    Label("分组", systemImage: "square.stack.3d.up")
                }
            }
        }
        .searchable(text: $search, placement: .toolbar, prompt: "搜索频道")
    }

    /// 顶部悬浮液态玻璃分组胶囊条（频道列表滚动从玻璃底下穿过）
    private var groupFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                groupChip(title: "全部", count: subChannels.count, selected: groupFilter == nil) {
                    groupFilter = nil
                }
                ForEach(groups, id: \.self) { group in
                    groupChip(title: group, count: nil, selected: groupFilter == group) {
                        groupFilter = group
                    }
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
        }
        .bentvLiquidGlass(in: Capsule())
    }

    private func groupChip(title: String, count: Int?, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 12, weight: selected ? .semibold : .medium))
                if let count {
                    Text("\(count)")
                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                        .opacity(0.75)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .background(
                Capsule().fill(selected ? BENTVTheme.accent : Color.clear)
            )
            .foregroundStyle(selected ? Color.white : Color.primary.opacity(0.9))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .animation(BENTVMotion.snappy, value: selected)
    }

    private var channelList: some View {
        List {
            ForEach(filtered) { channel in
                ChannelRow(
                    channel: channel,
                    sourceBadge: allSources
                        ? (channel.subscription?.id).flatMap { sourceTitles[$0] }
                        : nil
                ) {
                    play(channel, url: channel.url, alternatives: channel.alternatives)
                }
            }
        }
        .listStyle(.inset)
        .overlay {
            if filtered.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 32, weight: .light))
                        .foregroundStyle(.secondary)
                    Text("没有匹配的频道")
                        .font(.headline)
                    if !search.isEmpty || groupFilter != nil {
                        Button("清除筛选") {
                            search = ""
                            groupFilter = nil
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "dot.radiowaves.left.and.right")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(BENTVTheme.accent)
            Text(allSources ? "没有启用的配置" : "没有可用配置").font(.title2)
            Text("到「订阅管理」添加 m3u 订阅后回到这里")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private func play(_ channel: Channel, url: String, alternatives: [String] = []) {
        channel.lastPlayedAt = Date()
        try? context.save()
        Task {
            let payload = await PlayerLaunch.prepare(
                url: url,
                title: channel.name,
                headers: channel.effectivePlaybackHeaders,
                alternatives: alternatives
            )
            PlayerWindowStore.shared.payload = payload
            openWindow(id: "player")
        }
    }
}

/// 频道行（Infuse §6.2/§6.3 语义：缓存 logo + 名称 + 分组/徽标 + 悬停播放提示）
struct ChannelRow: View {
    @Environment(\.modelContext) private var context
    @Environment(\.openWindow) private var openWindow
    let channel: Channel
    var sourceBadge: String? = nil
    let onPlay: () -> Void

    @State private var hovered = false

    var body: some View {
        Button(action: onPlay) {
            HStack(spacing: 12) {
                logoView
                VStack(alignment: .leading, spacing: 3) {
                    Text(channel.name)
                        .font(.system(size: 13.5, weight: .medium))
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        if let group = channel.groupTitle, !group.isEmpty {
                            Text(group)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if let sourceBadge, !sourceBadge.isEmpty {
                            Text(sourceBadge)
                                .font(.caption2.weight(.medium))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(BENTVTheme.accent.opacity(0.16)))
                                .foregroundStyle(BENTVTheme.accent)
                        }
                        if channel.favoriteRank != nil {
                            Image(systemName: "heart.fill")
                                .font(.caption2)
                                .foregroundStyle(BENTVTheme.accent)
                        }
                        if !channel.alternatives.isEmpty {
                            Text("\(channel.alternatives.count + 1) 源")
                                .font(.caption2)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Color.secondary.opacity(0.14)))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Spacer()
                Image(systemName: "play.circle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(BENTVTheme.accent)
                    .opacity(hovered ? 0.9 : 0)
                    .animation(BENTVMotion.snappy, value: hovered)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: BENTVCorner.sm, style: .continuous)
                    .fill(hovered ? BENTVTheme.cardHoverSurface : Color.clear)
            )
            .animation(BENTVMotion.snappy, value: hovered)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in hovered = hovering }
        .contextMenu {
            Button(channel.favoriteRank == nil ? "收藏" : "取消收藏") {
                toggleFavorite()
            }
            Button("拷贝链接") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(channel.url, forType: .string)
            }
            if !channel.alternatives.isEmpty {
                Menu("备选频道") {
                    ForEach(Array(channel.alternatives.enumerated()), id: \.offset) { index, alternative in
                        Button("备选 \(index + 2)") {
                            channel.lastPlayedAt = Date()
                            try? context.save()
                            Task {
                                let remaining = [channel.url] + channel.alternatives.filter { $0 != alternative }
                                let payload = await PlayerLaunch.prepare(
                                    url: alternative,
                                    title: channel.name,
                                    headers: channel.effectivePlaybackHeaders,
                                    alternatives: remaining
                                )
                                PlayerWindowStore.shared.payload = payload
                                openWindow(id: "player")
                            }
                        }
                    }
                }
            }
            Button("播放") { onPlay() }
        }
    }

    @ViewBuilder
    private var logoView: some View {
        if let logo = channel.tvgLogo, !logo.isEmpty, let url = URL(string: logo) {
            CachedThumbView(url: url, contentMode: .fit)
                .frame(width: 34, height: 34)
                .background(BENTVTheme.insetSurface)
                .clipShape(RoundedRectangle(cornerRadius: BENTVCorner.sm, style: .continuous))
        } else {
            placeholder
        }
    }

    private var placeholder: some View {
        ZStack {
            RoundedRectangle(cornerRadius: BENTVCorner.sm, style: .continuous)
                .fill(BENTVTheme.accent.opacity(0.14))
            Image(systemName: "tv.fill")
                .font(.system(size: 14))
                .foregroundStyle(BENTVTheme.accent)
        }
        .frame(width: 34, height: 34)
    }

    private func toggleFavorite() {
        if channel.favoriteRank == nil {
            channel.favoriteRank = 0
        } else {
            channel.favoriteRank = nil
        }
        try? context.save()
    }
}
