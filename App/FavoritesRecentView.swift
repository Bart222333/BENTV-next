import SwiftUI
import SwiftData
import BTCore
import BTUI
import BTPlayer

/// 收藏（P0-5）：favoriteRank 非 nil 的频道，按收藏序排列。
struct FavoritesView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.openWindow) private var openWindow
    @Query(filter: #Predicate<Channel> { $0.favoriteRank != nil },
           sort: \Channel.favoriteRank)
    private var favorites: [Channel]

    var body: some View {
        List {
            ForEach(favorites) { channel in
                ChannelRow(channel: channel) {
                    Task {
                        let payload = await PlayerLaunch.prepare(
                            url: channel.url, title: channel.name,
                            headers: channel.httpHeaders)
                        PlayerWindowStore.shared.payload = payload
                        openWindow(id: "player")
                    }
                }
            }
        }
        .listStyle(.inset)
        .navigationTitle("收藏")
        .overlay {
            if favorites.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "heart")
                        .font(.system(size: 40, weight: .light))
                        .foregroundStyle(BENTVTheme.accent)
                    Text("还没有收藏").font(.title2)
                    Text("在频道列表右键频道即可收藏")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// 最近播放（P0-5）：直播频道（Channel.lastPlayedAt）+ 点播/网站（PlayRecord）
/// 合并时间线倒序 + 一键清空；点击行重播（headers 随记录复现站点头）。
struct RecentView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.openWindow) private var openWindow
    @Query(filter: #Predicate<Channel> { $0.lastPlayedAt != nil },
           sort: \Channel.lastPlayedAt, order: .reverse)
    private var recents: [Channel]
    @Query(sort: \PlayRecord.playedAt, order: .reverse)
    private var playRecords: [PlayRecord]
    @State private var confirmingClear = false

    private struct RecentItem: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let url: String
        let headers: [String: String]
        let at: Date
    }

    private var merged: [RecentItem] {
        let channels = recents.map { channel in
            RecentItem(id: "ch-\(channel.persistentModelID.hashValue)",
                       title: channel.name,
                       subtitle: channel.subscription?.title ?? "直播",
                       url: channel.url, headers: channel.httpHeaders,
                       at: channel.lastPlayedAt ?? .distantPast)
        }
        let records = playRecords.map { record in
            RecentItem(id: "pr-\(record.persistentModelID.hashValue)",
                       title: record.title, subtitle: record.sourceLabel,
                       url: record.url, headers: record.headers,
                       at: record.playedAt)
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
                    }
                }
                .buttonStyle(.plain)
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
}
