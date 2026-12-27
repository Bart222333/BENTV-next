import SwiftUI
import SwiftData
import BTCore
import BTUI
import BTPlayer
import BTvod

/// 点播（M6 第一批）：TVBox/FongMi type=1/2 苹果 CMS HTTP API 站。
/// 链路：站点选择 → 首页/分类网格 → 搜索 → 详情（线路/剧集）→ KSPlayer 播放。
struct VodView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \TvBoxConfig.title) private var configs: [TvBoxConfig]

    @State private var site: TvBoxSite?
    @State private var page = 1
    @State private var tid: Int?
    @State private var categories: [(id: Int, name: String)] = []
    @State private var response: MaccmsListResponse?
    @State private var loading = false
    @State private var error: String?
    @State private var keyword = ""
    @State private var detail: VodDetailModel?
    @State private var playing: PlayTarget?
    @State private var showManage = false

    private var enabledSites: [TvBoxSite] {
        configs.filter(\.enabled)
            .flatMap(\.sites)
            .filter { $0.enabled && $0.type != 3 && $0.type != 4 }
    }

    private var refreshKey: String {
        "\(site?.api ?? "")|\(page)|\(tid ?? -1)|\(keyword)"
    }

    var body: some View {
        content
            .navigationTitle("点播")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        ForEach(enabledSites) { candidate in
                            Button {
                                site = candidate
                                page = 1
                                tid = nil
                                categories = []
                            } label: {
                                HStack {
                                    Text(candidate.name)
                                    if candidate.id == site?.id {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                        if enabledSites.isEmpty {
                            Text("暂无 type=1/2 站源").font(.caption)
                        }
                    } label: {
                        Label("站点", systemImage: "play.rectangle")
                    }
                    .disabled(enabledSites.isEmpty)
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button {
                            tid = nil
                            page = 1
                        } label: {
                            HStack {
                                Text("全部")
                                if tid == nil { Image(systemName: "checkmark") }
                            }
                        }
                        ForEach(categories, id: \.id) { category in
                            Button {
                                tid = category.id
                                page = 1
                            } label: {
                                HStack {
                                    Text(category.name)
                                    if tid == category.id { Image(systemName: "checkmark") }
                                }
                            }
                        }
                    } label: {
                        Label("分类", systemImage: "square.stack.3d.up")
                    }
                    .disabled(categories.isEmpty)
                }
                ToolbarItem {
                    Button {
                        showManage = true
                    } label: {
                        Label("站源管理", systemImage: "slider.horizontal.3")
                    }
                }
            }
            .searchable(text: $keyword, placement: .toolbar, prompt: "搜索影片")
            .task(id: refreshKey) {
                await load()
            }
            .sheet(isPresented: $showManage) {
                TvBoxConfigManageView()
            }
            .sheet(item: $detail) { model in
                VodDetailView(detail: model) { episode in
                    playing = PlayTarget(
                        channel: nil, url: episode.url,
                        title: "\(model.name) · \(episode.episodeName)"
                    )
                }
                .frame(minWidth: 560, minHeight: 480)
            }
            .sheet(item: $playing) { target in
                BTKSPlayerView(url: target.url, title: target.title) {
                    playing = nil
                }
                .frame(minWidth: 720, minHeight: 420)
            }
    }

    @ViewBuilder
    private var content: some View {
        if site == nil {
            VStack(spacing: 10) {
                Image(systemName: "play.rectangle")
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(BENTVTheme.accent)
                Text("尚未选择站点").font(.title2)
                Text("到「站源管理」导入 TVBox JSON 配置，再回这里选站浏览")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if loading {
            ProgressView("加载中…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let error {
            VStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 32, weight: .light))
                    .foregroundStyle(.orange)
                Text(error).font(.callout).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            grid
        }
    }

    private var grid: some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 5),
                          spacing: 14) {
                    ForEach(response?.list ?? [], id: \.vod_id) { item in
                        VodCard(item: item) {
                            Task { await openDetail(id: item.vod_id) }
                        }
                    }
                }
                .padding(14)
            }
            paginationBar
        }
    }

    private var paginationBar: some View {
        HStack(spacing: 12) {
            Button {
                if page > 1 { page -= 1 }
            } label: {
                Image(systemName: "chevron.left")
            }
            .disabled(page <= 1)
            Text("第 \(response?.page ?? page) / \(response?.pagecount ?? 1) 页 · 共 \(response?.total ?? 0) 部")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button {
                if let pagecount = response?.pagecount, page < pagecount { page += 1 }
            } label: {
                Image(systemName: "chevron.right")
            }
            .disabled(response.map { page >= $0.pagecount ?? 1 } ?? true)
        }
        .buttonStyle(.plain)
        .padding(8)
        .background(.bar)
    }

    private func load() async {
        guard let site else { return }
        loading = true
        error = nil
        defer { loading = false }
        do {
            response = try await TvBoxApiClient.fetchList(
                api: site.api, page: page, tid: tid,
                keyword: keyword.isEmpty ? nil : keyword
            )
            if categories.isEmpty && keyword.isEmpty && tid == nil {
                categories = await TvBoxApiClient.harvestCategories(api: site.api)
            }
        } catch {
            self.error = String(describing: error)
        }
    }

    private func openDetail(id: Int) async {
        guard let site else { return }
        if let response = try? await TvBoxApiClient.fetchDetail(api: site.api, id: id),
           let item = response.list.first {
            detail = VodDetailModel(detail: item)
        }
    }
}

/// 海报卡（Infuse §6.3：2:3 海报圆角 + 名称 + 备注）
struct VodCard: View {
    let item: MaccmsListResponse.Item
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 4) {
                AsyncImage(url: item.picURL) { image in
                    image.resizable().aspectRatio(contentMode: .fill)
                } placeholder: {
                    RoundedRectangle(cornerRadius: 8).fill(BENTVTheme.accent.opacity(0.12))
                }
                .frame(height: 168)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                Text(item.vod_name)
                    .font(.caption)
                    .lineLimit(1)
                if let remarks = item.vod_remarks, !remarks.isEmpty {
                    Text(remarks)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// 详情 sheet：简介 + 线路/剧集列表 → 播放
struct VodDetailView: View {
    let detail: VodDetailModel
    let onPlay: (VodEpisode) -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                AsyncImage(url: detail.picURL) { image in
                    image.resizable().aspectRatio(contentMode: .fill)
                } placeholder: {
                    RoundedRectangle(cornerRadius: 8).fill(BENTVTheme.accent.opacity(0.12))
                }
                .frame(width: 84, height: 116)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 4) {
                    Text(detail.name).font(.headline).lineLimit(2)
                    if let subtitle = detail.subtitle, !subtitle.isEmpty {
                        Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    HStack(spacing: 8) {
                        if let year = detail.year, !year.isEmpty {
                            Text(year).font(.caption2).foregroundStyle(.secondary)
                        }
                        if let tag = detail.tag, !tag.isEmpty {
                            Text(tag).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                Spacer()
            }
            .padding(14)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !detail.summary.isEmpty {
                        Text(detail.summary)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(groupedEpisodes, id: \.source) { group in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(group.source).font(.subheadline.bold())
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4),
                                      spacing: 8) {
                                ForEach(group.episodes) { episode in
                                    Button {
                                        onPlay(episode)
                                    } label: {
                                        Text(episode.episodeName)
                                            .font(.caption)
                                            .lineLimit(1)
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 6)
                                            .background(
                                                RoundedRectangle(cornerRadius: 6)
                                                    .fill(BENTVTheme.accent.opacity(0.14))
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                .padding(14)
            }
        }
    }

    private struct EpisodeGroup {
        let source: String
        let episodes: [VodEpisode]
    }

    private var groupedEpisodes: [EpisodeGroup] {
        var order: [String] = []
        var map: [String: [VodEpisode]] = [:]
        for episode in detail.episodes {
            if map[episode.sourceName] == nil {
                order.append(episode.sourceName)
                map[episode.sourceName] = []
            }
            map[episode.sourceName]?.append(episode)
        }
        return order.map { EpisodeGroup(source: $0, episodes: map[$0] ?? []) }
    }
}
