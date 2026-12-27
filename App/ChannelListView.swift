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

/// 直播频道列表（P0-3/P0-4）：配置选择 + 分组过滤 + 搜索 + 收藏/最近播放 + 播放。
/// `allSources: true` 时为「全部来源」聚合视图（P1-15）：合并所有启用配置的频道，行内标注来源。
struct ChannelListView: View {
    var allSources: Bool = false

    @Environment(\.modelContext) private var context
    @Environment(\.openWindow) private var openWindow
    @Query(sort: \Subscription.title) private var subscriptions: [Subscription]
    @Query(sort: \Channel.name) private var allChannels: [Channel]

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
        Array(Set(subChannels.compactMap(\.groupTitle))).sorted()
    }

    private var filtered: [Channel] {
        var result = subChannels
        if let groupFilter {
            result = result.filter { $0.groupTitle == groupFilter }
        }
        let query = search.trimmingCharacters(in: .whitespaces)
        if !query.isEmpty {
            result = result.filter { $0.name.localizedCaseInsensitiveContains(query) }
        }
        return result
    }

    var body: some View {
        Group {
            if activeSub == nil {
                emptyState
            } else {
                channelList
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

    private var channelList: some View {
        List {
            ForEach(filtered) { channel in
                ChannelRow(
                    channel: channel,
                    sourceBadge: allSources
                        ? (channel.subscription?.id).flatMap { sourceTitles[$0] }
                        : nil
                ) {
                    play(channel, url: channel.url)
                }
            }
        }
        .listStyle(.inset)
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

    private func play(_ channel: Channel, url: String) {
        channel.lastPlayedAt = Date()
        try? context.save()
        Task {
            let payload = await PlayerLaunch.prepare(
                url: url, title: channel.name, headers: channel.effectivePlaybackHeaders)
            PlayerWindowStore.shared.payload = payload
            openWindow(id: "player")
        }
    }
}

/// 频道行（Infuse §6.2/§6.3 语义：logo + 名称 + 分组/徽标）
struct ChannelRow: View {
    @Environment(\.modelContext) private var context
    @Environment(\.openWindow) private var openWindow
    let channel: Channel
    var sourceBadge: String? = nil
    let onPlay: () -> Void

    var body: some View {
        Button(action: onPlay) {
            HStack(spacing: 10) {
                logoView
                VStack(alignment: .leading, spacing: 2) {
                    Text(channel.name)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        if let group = channel.groupTitle, !group.isEmpty {
                            Text(group)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if let sourceBadge, !sourceBadge.isEmpty {
                            Text(sourceBadge)
                                .font(.caption2)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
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
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
                                let payload = await PlayerLaunch.prepare(
                                    url: alternative, title: channel.name,
                                    headers: channel.effectivePlaybackHeaders)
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
            AsyncImage(url: url) { image in
                image.resizable().aspectRatio(contentMode: .fit)
            } placeholder: {
                placeholder
            }
            .frame(width: 32, height: 32)
            .clipShape(RoundedRectangle(cornerRadius: 6))
        } else {
            placeholder
        }
    }

    private var placeholder: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6)
                .fill(BENTVTheme.accent.opacity(0.15))
            Image(systemName: "tv.fill")
                .font(.system(size: 14))
                .foregroundStyle(BENTVTheme.accent)
        }
        .frame(width: 32, height: 32)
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
