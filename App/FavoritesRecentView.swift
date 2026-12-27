import SwiftUI
import SwiftData
import BTCore
import BTUI
import BTPlayer

/// 收藏（P0-5）：favoriteRank 非 nil 的频道，按收藏序排列。
struct FavoritesView: View {
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Channel> { $0.favoriteRank != nil },
           sort: \Channel.favoriteRank)
    private var favorites: [Channel]
    @State private var playing: PlayTarget?

    var body: some View {
        List {
            ForEach(favorites) { channel in
                ChannelRow(channel: channel) {
                    playing = PlayTarget(channel: channel, url: channel.url, title: channel.name)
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
        .sheet(item: $playing) { target in
            BTKSPlayerWrapperSheet(target: target)
        }
    }
}

/// 最近播放（P0-5）：lastPlayedAt 倒序 + 一键清空。
struct RecentView: View {
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Channel> { $0.lastPlayedAt != nil },
           sort: \Channel.lastPlayedAt, order: .reverse)
    private var recents: [Channel]
    @State private var playing: PlayTarget?
    @State private var confirmingClear = false

    var body: some View {
        List {
            ForEach(recents) { channel in
                ChannelRow(channel: channel) {
                    playing = PlayTarget(channel: channel, url: channel.url, title: channel.name)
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
                .disabled(recents.isEmpty)
            }
        }
        .confirmationDialog("清空最近播放？", isPresented: $confirmingClear) {
            Button("清空", role: .destructive) {
                for channel in recents {
                    channel.lastPlayedAt = nil
                }
                try? context.save()
            }
        } message: {
            Text("仅清除记录，不删除频道。")
        }
        .overlay {
            if recents.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "clock")
                        .font(.system(size: 40, weight: .light))
                        .foregroundStyle(BENTVTheme.accent)
                    Text("还没有播放记录").font(.title2)
                }
            }
        }
        .sheet(item: $playing) { target in
            BTKSPlayerWrapperSheet(target: target)
        }
    }
}

/// 收藏/最近播放共用的播放 sheet（与 ChannelListView 同形态）
struct BTKSPlayerWrapperSheet: View {
    let target: PlayTarget
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        BTKSPlayerView(url: target.url, title: target.title) {
            dismiss()
        }
        .frame(minWidth: 720, minHeight: 420)
    }
}
