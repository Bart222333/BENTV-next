import SwiftUI
import SwiftData
import BTCore
import BTUI
import BTPlayer

/// 收藏（P0-5）：直播频道（favoriteRank 非 nil）+ 点播视频（VodFavorite）。
/// 点播收藏点击 → 写跳转载荷 + 导航通知 → 点播 pane 重开详情。
struct FavoritesView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.openWindow) private var openWindow
    @Query(filter: #Predicate<Channel> { $0.favoriteRank != nil },
           sort: \Channel.favoriteRank)
    private var favoriteChannels: [Channel]
    @Query(sort: \VodFavorite.favoritedAt, order: .reverse)
    private var vodFavorites: [VodFavorite]

    var body: some View {
        List {
            if !favoriteChannels.isEmpty {
                Section("直播频道") {
                    ForEach(favoriteChannels) { channel in
                        ChannelRow(channel: channel) {
                            Task {
                                let payload = await PlayerLaunch.prepare(
                                    url: channel.url, title: channel.name,
                                    headers: channel.effectivePlaybackHeaders)
                                PlayerWindowStore.shared.payload = payload
                                openWindow(id: "player")
                            }
                        }
                    }
                }
            }
            Section("点播视频") {
                if vodFavorites.isEmpty {
                    Text("还没有收藏视频——在点播海报上右键，或详情页点心形按钮收藏")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(vodFavorites) { favorite in
                        Button {
                            openInVod(favorite)
                        } label: {
                            HStack(spacing: 10) {
                                posterThumbnail(favorite)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(favorite.title)
                                        .font(.body)
                                        .lineLimit(1)
                                    Text("\(favorite.siteName) · \(favorite.favoritedAt.formatted(.relative(presentation: .named)))")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                            }
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button(role: .destructive) {
                                context.delete(favorite)
                                try? context.save()
                            } label: {
                                Label("取消收藏", systemImage: "heart.slash")
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.inset)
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

    private func posterThumbnail(_ favorite: VodFavorite) -> some View {
        CachedThumbView(url: favorite.picURL.isEmpty ? nil : URL(string: favorite.picURL))
            .frame(width: 40, height: 54)
            .clipShape(RoundedRectangle(cornerRadius: 4))
    }

    /// 跳转移除：写载荷 → 导航到点播 pane（VodView onAppear/onReceive 消费重开详情）
    private func openInVod(_ favorite: VodFavorite) {
        VodDeepLink.pendingOpen = (siteAPI: favorite.siteAPI, vodID: favorite.vodID)
        NotificationCenter.default.post(name: .bentvWebHomeNavigate,
                                        object: nil,
                                        userInfo: ["section": BentvSection.vod.rawValue])
    }
}

/// 最近播放（P0-5）：直播频道（Channel.lastPlayedAt）+ 点播/网站（PlayRecord）
/// 合并时间线倒序 + 一键清空；点击行重播（headers 随记录复现站点头）。
/// 行右键收藏：直播频道切 favoriteRank；点播记录（有 vodID）转存 VodFavorite
///（旧记录/网站记录无 vodID → 不显示收藏菜单）。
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
        let at: Date
        /// 来源模型引用（右键收藏用；二选一非 nil）
        var channel: Channel? = nil
        var record: PlayRecord? = nil
    }

    private var merged: [RecentItem] {
        let channels = recents.map { channel in
            RecentItem(id: "ch-\(channel.persistentModelID.hashValue)",
                       title: channel.name,
                       subtitle: channel.subscription?.title ?? "直播",
                       url: channel.url, headers: channel.effectivePlaybackHeaders,
                       at: channel.lastPlayedAt ?? .distantPast,
                       channel: channel)
        }
        let records = playRecords.map { record in
            RecentItem(id: "pr-\(record.persistentModelID.hashValue)",
                       title: record.title, subtitle: record.sourceLabel,
                       url: record.url, headers: record.headers,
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
                            url: item.url, title: item.title, headers: item.headers)
                        PlayerWindowStore.shared.payload = payload
                        openWindow(id: "player")
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "play.circle")
                            .font(.title3)
                            .foregroundStyle(BENTVTheme.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title)
                                .font(.body)
                                .lineLimit(1)
                            Text("\(item.subtitle) · \(item.at.formatted(.relative(presentation: .named)))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        if isFavorited(item) {
                            Image(systemName: "heart.fill")
                                .font(.caption2)
                                .foregroundStyle(BENTVTheme.accent)
                        }
                    }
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

    // MARK: - 行右键收藏

    private func isFavorited(_ item: RecentItem) -> Bool {
        if let channel = item.channel { return channel.favoriteRank != nil }
        if let record = item.record, !record.vodID.isEmpty {
            return favoriteFor(record) != nil
        }
        return false
    }

    private func toggleChannelFavorite(_ channel: Channel) {
        // 与 ChannelRow 同逻辑：0 ↔ nil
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
