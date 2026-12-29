import SwiftUI
import AppKit
import SwiftData
import BTCore
import BTUI
import BTPlayer

/// 收藏（P0-5）：直播频道（favoriteRank 非 nil）+ 点播视频（VodFavorite，Infuse 风格 2:3 海报墙）。
/// 点播收藏点击 → 写跳转载荷 + 导航通知 → 点播 pane 重开详情。
struct FavoritesView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.openWindow) private var openWindow
    @Query(filter: #Predicate<Channel> { $0.favoriteRank != nil },
           sort: \Channel.favoriteRank)
    private var favoriteChannels: [Channel]
    @Query(sort: \VodFavorite.favoritedAt, order: .reverse)
    private var vodFavorites: [VodFavorite]

    private let posterColumns = [
        GridItem(.adaptive(minimum: 138, maximum: 172), spacing: 14)
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if !vodFavorites.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        sectionHeader(title: "点播视频", count: vodFavorites.count, icon: "play.rectangle.fill")
                        LazyVGrid(columns: posterColumns, spacing: 16) {
                            ForEach(vodFavorites) { favorite in
                                FavoritePosterCard(favorite: favorite, onOpen: {
                                    openInVod(favorite)
                                }, onRemove: {
                                    context.delete(favorite)
                                    try? context.save()
                                })
                            }
                        }
                    }
                }

                if !favoriteChannels.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        sectionHeader(title: "直播频道", count: favoriteChannels.count, icon: "play.tv.fill")
                        VStack(spacing: 4) {
                            ForEach(favoriteChannels) { channel in
                                ChannelRow(channel: channel) {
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
                                .padding(.horizontal, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: BENTVCorner.md, style: .continuous)
                                        .fill(BENTVTheme.cardSurface)
                                )
                            }
                        }
                    }
                }
            }
            .padding(20)
        }
        .background(BENTVTheme.pageSurface)
        .navigationTitle("收藏")
        .overlay {
            if favoriteChannels.isEmpty && vodFavorites.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "heart")
                        .font(.system(size: 40, weight: .light))
                        .foregroundStyle(BENTVTheme.accent)
                    Text("还没有收藏").font(.title2)
                    Text("直播：频道列表右键收藏；点播：海报右键或详情页点心形收藏")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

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

    /// 跳转移除：写载荷 → 导航到点播 pane（VodView onAppear/onReceive 消费重开详情）
    private func openInVod(_ favorite: VodFavorite) {
        VodDeepLink.pendingOpen = (siteAPI: favorite.siteAPI, vodID: favorite.vodID)
        NotificationCenter.default.post(name: .bentvWebHomeNavigate,
                                        object: nil,
                                        userInfo: ["section": BentvSection.vod.rawValue])
    }
}

/// 收藏页 2:3 海报卡（hover 微放大 + 站点标签 + 右键取消收藏）
private struct FavoritePosterCard: View {
    let favorite: VodFavorite
    let onOpen: () -> Void
    let onRemove: () -> Void

    @State private var hovered = false

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 6) {
                Color.clear
                    .aspectRatio(2.0 / 3.0, contentMode: .fit)
                    .overlay {
                        CachedThumbView(url: favorite.picURL.isEmpty ? nil : URL(string: favorite.picURL))
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if !favorite.siteName.isEmpty {
                            Text(favorite.siteName)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2.5)
                                .background(.black.opacity(0.62), in: RoundedRectangle(cornerRadius: BENTVCorner.xs, style: .continuous))
                                .padding(6)
                        }
                    }
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: BENTVCorner.md, style: .continuous))
                    .shadow(color: .black.opacity(hovered ? 0.24 : 0.08), radius: hovered ? 10 : 4, y: hovered ? 5 : 2)
                    .scaleEffect(hovered ? 1.025 : 1.0)
                    .animation(BENTVMotion.snappy, value: hovered)

                Text(favorite.title)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                Text(favorite.favoritedAt.formatted(.relative(presentation: .named)))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in hovered = hovering }
        .contextMenu {
            Button("查看详情", action: onOpen)
            Button(role: .destructive, action: onRemove) {
                Label("取消收藏", systemImage: "heart.slash")
            }
        }
    }
}

/// 最近播放（P0-5）：直播频道（Channel.lastPlayedAt）+ 点播/网站（PlayRecord）
/// 合并时间线倒序 + 一键清空；点击行重播（headers 与备选源随记录复现）。
struct RecentView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.openWindow) private var openWindow
    @Query(filter: #Predicate<Channel> { $0.lastPlayedAt != nil },
           sort: \Channel.lastPlayedAt, order: .reverse)
    private var recents: [Channel]
    @Query(sort: \PlayRecord.playedAt, order: .reverse)
    private var playRecords: [PlayRecord]
    @Query private var vodFavorites: [VodFavorite]
    @State private var confirmingClear = false

    private struct RecentItem: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let url: String
        let headers: [String: String]
        let alternatives: [String]
        let picURL: String
        let isLive: Bool
        let at: Date
        /// 来源模型引用（右键收藏/删除用；二选一非 nil）
        var channel: Channel? = nil
        var record: PlayRecord? = nil
    }

    private var merged: [RecentItem] {
        let channels = recents.map { channel in
            RecentItem(id: "ch-\(channel.persistentModelID.hashValue)",
                       title: channel.name,
                       subtitle: channel.subscription?.title ?? "直播",
                       url: channel.url,
                       headers: channel.effectivePlaybackHeaders,
                       alternatives: channel.alternatives,
                       picURL: channel.tvgLogo ?? "",
                       isLive: true,
                       at: channel.lastPlayedAt ?? .distantPast,
                       channel: channel)
        }
        let records = playRecords.map { record in
            RecentItem(id: "pr-\(record.persistentModelID.hashValue)",
                       title: record.title,
                       subtitle: record.sourceLabel,
                       url: record.url,
                       headers: record.headers,
                       alternatives: [],
                       picURL: record.picURL,
                       isLive: false,
                       at: record.playedAt,
                       record: record)
        }
        return (channels + records).sorted { $0.at > $1.at }
    }

    var body: some View {
        List {
            ForEach(merged) { item in
                Button {
                    Task {
                        let payload = await PlayerLaunch.prepare(
                            url: item.url,
                            title: item.title,
                            headers: item.headers,
                            alternatives: item.alternatives
                        )
                        PlayerWindowStore.shared.payload = payload
                        openWindow(id: "player")
                    }
                } label: {
                    HStack(spacing: 12) {
                        leadingVisual(item)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.title)
                                .font(.system(size: 13.5, weight: .medium))
                                .lineLimit(1)
                            HStack(spacing: 6) {
                                Text(item.isLive ? "直播" : "点播")
                                    .font(.caption2.weight(.medium))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Capsule().fill(BENTVTheme.accent.opacity(0.14)))
                                    .foregroundStyle(BENTVTheme.accent)
                                Text("\(item.subtitle) · \(item.at.formatted(.relative(presentation: .named)))")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer()
                        if isFavorited(item) {
                            Image(systemName: "heart.fill")
                                .font(.caption2)
                                .foregroundStyle(BENTVTheme.accent)
                        }
                    }
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu {
                    if let channel = item.channel {
                        Button(channel.favoriteRank == nil ? "收藏" : "取消收藏") {
                            toggleChannelFavorite(channel)
                        }
                    }
                    if let record = item.record, !record.vodID.isEmpty {
                        Button(favoriteFor(record) == nil ? "收藏" : "取消收藏") {
                            toggleRecordFavorite(record)
                        }
                    }
                    Button("拷贝链接") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(item.url, forType: .string)
                    }
                    Divider()
                    Button("删除此记录", role: .destructive) {
                        removeRecent(item)
                    }
                }
            }
        }
        .listStyle(.inset)
        .navigationTitle("最近播放")
        .toolbar {
            ToolbarItem {
                Button(role: .destructive) {
                    confirmingClear = true
                } label: {
                    Label("清空", systemImage: "trash")
                }
                .disabled(merged.isEmpty)
            }
        }
        .confirmationDialog("清空最近播放？", isPresented: $confirmingClear) {
            Button("清空", role: .destructive) {
                for channel in recents { channel.lastPlayedAt = nil }
                for record in playRecords { context.delete(record) }
                try? context.save()
            }
        } message: {
            Text("仅清除记录，不删除频道与站源。")
        }
        .overlay {
            if merged.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "clock")
                        .font(.system(size: 40, weight: .light))
                        .foregroundStyle(BENTVTheme.accent)
                    Text("还没有播放记录").font(.title2)
                }
            }
        }
    }

    @ViewBuilder
    private func leadingVisual(_ item: RecentItem) -> some View {
        if !item.picURL.isEmpty, let url = URL(string: item.picURL) {
            CachedThumbView(url: url, contentMode: item.isLive ? .fit : .fill)
                .frame(width: item.isLive ? 36 : 34, height: item.isLive ? 36 : 46)
                .background(BENTVTheme.insetSurface)
                .clipShape(RoundedRectangle(cornerRadius: BENTVCorner.sm, style: .continuous))
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: BENTVCorner.sm, style: .continuous)
                    .fill(BENTVTheme.accent.opacity(0.14))
                Image(systemName: item.isLive ? "tv.fill" : "play.circle.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(BENTVTheme.accent)
            }
            .frame(width: 36, height: 36)
        }
    }

    // MARK: - 行右键操作

    private func removeRecent(_ item: RecentItem) {
        if let channel = item.channel {
            channel.lastPlayedAt = nil
        } else if let record = item.record {
            context.delete(record)
        }
        try? context.save()
    }

    private func isFavorited(_ item: RecentItem) -> Bool {
        if let channel = item.channel { return channel.favoriteRank != nil }
        if let record = item.record, !record.vodID.isEmpty {
            return favoriteFor(record) != nil
        }
        return false
    }

    private func toggleChannelFavorite(_ channel: Channel) {
        channel.favoriteRank = channel.favoriteRank == nil ? 0 : nil
        try? context.save()
    }

    private func favoriteFor(_ record: PlayRecord) -> VodFavorite? {
        vodFavorites.first { $0.siteAPI == record.siteAPI && $0.vodID == record.vodID }
    }

    /// 播放记录 → 收藏：纯作品名 + 海报 + (siteAPI, vodID) 回跳键（已收藏则移除）
    private func toggleRecordFavorite(_ record: PlayRecord) {
        if let existing = favoriteFor(record) {
            context.delete(existing)
        } else {
            let favorite = VodFavorite()
            favorite.title = record.seriesTitle.isEmpty ? record.title : record.seriesTitle
            favorite.picURL = record.picURL
            favorite.remarks = record.sourceLabel
            favorite.siteName = record.sourceLabel
            favorite.siteAPI = record.siteAPI
            favorite.vodID = record.vodID
            favorite.favoritedAt = Date()
            context.insert(favorite)
        }
        try? context.save()
    }
}
