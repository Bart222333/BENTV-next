import SwiftUI
import SwiftData
import BTCore
import BTUI
import BTPlayer
import BTvod

/// 点播（M6/M7）：TVBox/FongMi 站源浏览链路。
/// - type=1/2：maccms HTTP API（TvBoxApiClient）
/// - type=3 且 api 以 .js 结尾：drpy JS spider（JsSpiderRuntime，QuickJS 内嵌）
/// 链路：站点选择 → 首页/分类网格 → 搜索 → 详情（线路/剧集）→ KSPlayer 播放。
struct VodView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \TvBoxConfig.title) private var configs: [TvBoxConfig]

    @State private var site: TvBoxSite?
    @State private var page = 1
    @State private var tid: String?
    @State private var categories: [(id: String, name: String)] = []
    @State private var response: MaccmsListResponse?
    @State private var loading = false
    @State private var error: String?
    @State private var keyword = ""
    @State private var detail: VodDetailModel?
    @State private var showManage = false
    @State private var jsRuntime: JsSpiderRuntime?
    @State private var pythonRuntime: PythonSpiderRuntime?
    @State private var widgetMode = false
    @Environment(\.openWindow) private var openWindow

    private var enabledSites: [TvBoxSite] {
        configs.filter(\.enabled)
            .flatMap(\.sites)
            .filter { $0.enabled && ($0.type == 1 || $0.type == 2 || isJsUrl($0.api) || isPyUrl($0.api)) }
    }

    private func isJsUrl(_ api: String) -> Bool {
        api.lowercased().hasSuffix(".js")
    }

    private func isPyUrl(_ api: String) -> Bool {
        api.lowercased().hasSuffix(".py")
    }

    private func isJsSite(_ candidate: TvBoxSite?) -> Bool {
        guard let candidate else { return false }
        return candidate.type == 3 && isJsUrl(candidate.api)
    }

    private func isPySite(_ candidate: TvBoxSite?) -> Bool {
        guard let candidate else { return false }
        return candidate.type == 3 && isPyUrl(candidate.api)
    }

    private var refreshKey: String {
        "\(site?.api ?? "")|\(page)|\(tid ?? "")|\(keyword)|\(jsRuntime != nil)|\(widgetMode)"
    }

    var body: some View {
        content
            .navigationTitle("点播")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        ForEach(enabledSites) { candidate in
                            Button {
                                selectSite(candidate)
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
                            Text("暂无可用站源（type=1/2 或 .js）").font(.caption)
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
                    Task { await playEpisode(model: model, episode: episode) }
                }
                .frame(minWidth: 560, minHeight: 480)
            }
    }

    @ViewBuilder
    private var content: some View {
        if site == nil {
            sitePicker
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

    /// 未选站源时的中央选择列表（不再藏进右上角菜单）；单站源时自动选中
    private var sitePicker: some View {
        ScrollView {
            VStack(spacing: 10) {
                Image(systemName: "play.rectangle")
                    .font(.system(size: 36, weight: .light))
                    .foregroundStyle(BENTVTheme.accent)
                Text("选择站源").font(.title2.bold())
                if enabledSites.isEmpty {
                    Text("还没有站源——到「订阅管理」添加 .js/.py 文件或 TVBox JSON 配置")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    Text("点播内容来自站源 spider")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ForEach(enabledSites) { candidate in
                        Button {
                            selectSite(candidate)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: siteIcon(candidate))
                                    .font(.title3)
                                    .foregroundStyle(BENTVTheme.accent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(candidate.name).font(.body)
                                    Text(siteSubtitle(candidate))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(12)
                            .background(
                                RoundedRectangle(cornerRadius: 10)
                                    .fill(BENTVTheme.accent.opacity(0.08))
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .task {
            // 单站源自动选中，省一次点击
            if enabledSites.count == 1 {
                selectSite(enabledSites[0])
            }
        }
    }

    private func siteIcon(_ site: TvBoxSite) -> String {
        if isPyUrl(site.api) { return "chevron.left.forwardslash.chevron.right" }
        if isJsUrl(site.api) { return "curlybraces" }
        return "globe"
    }

    private func siteSubtitle(_ site: TvBoxSite) -> String {
        let kind: String
        if isPyUrl(site.api) { kind = "Python spider" }
        else if isJsUrl(site.api) { kind = "JS spider" }
        else { kind = "HTTP API" }
        let source = site.api
        return "\(kind) · \(source)"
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
            Text(widgetMode
                 ? "第 \(response?.page ?? page) 页 · 本页 \(response?.total ?? 0) 条"
                 : "第 \(response?.page ?? page) / \(response?.pagecount ?? 1) 页 · 共 \(response?.total ?? 0) 部")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button {
                if let pagecount = response?.pagecount, page < pagecount { page += 1 }
            } label: {
                Image(systemName: "chevron.right")
            }
            .disabled(response.map { page >= ($0.pagecount ?? 1) } ?? true)
        }
        .buttonStyle(.plain)
        .padding(8)
        .background(.bar)
    }

    // MARK: - 行为

    private func selectSite(_ candidate: TvBoxSite) {
        site = candidate
        page = 1
        tid = nil
        categories = []
        response = nil
        jsRuntime = nil
        pythonRuntime = nil
        widgetMode = false
        error = nil
        if isJsSite(candidate) {
            Task { await setupJsSpider(candidate) }
        } else if isPySite(candidate) {
            Task { await setupPySpider(candidate) }
        }
    }

    private func setupPySpider(_ candidate: TvBoxSite) async {
        loading = true
        error = nil
        defer { loading = false }
        do {
            let scriptPath: String
            if candidate.api.contains("://") {
                let (data, _) = try await URLSession.shared.data(from: URL(string: candidate.api)!)
                let dest = FileManager.default.temporaryDirectory
                    .appendingPathComponent("bentv-spider-\(abs(candidate.api.hashValue)).py")
                try data.write(to: dest)
                scriptPath = dest.path
            } else {
                scriptPath = candidate.api
            }
            let runtime = try PythonSpiderRuntime(scriptPath: scriptPath)
            pythonRuntime = runtime
            _ = try? await runtime.call("init", arguments: ["{}"])
            let home = try await runtime.call("homeContent", arguments: ["{}"])
            response = try JSONDecoder().decode(MaccmsListResponse.self, from: Data(home.utf8))
            categories = classCategories(from: home)
        } catch {
            self.error = String(describing: error)
        }
    }

    /// homeContent/categoryContent 的 class 数组 → 分类菜单（type_id 容错 Int/String）
    private func classCategories(from json: String) -> [(id: String, name: String)] {
        guard let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              let classArray = object["class"] as? [[String: Any]] else { return [] }
        return classArray.compactMap { item in
            let id = (item["type_id"] as? String) ?? (item["type_id"] as? Int).map(String.init)
            guard let id, let name = item["type_name"] as? String else { return nil }
            return (id: id, name: name)
        }
    }

    private func setupJsSpider(_ candidate: TvBoxSite) async {
        loading = true
        error = nil
        defer { loading = false }
        do {
            // 本地路径直读；远程地址走 URLSession（无 scheme 的裸路径会 unsupported URL）
            let source: String
            if candidate.api.contains("://"), let url = URL(string: candidate.api) {
                let (data, _) = try await URLSession.shared.data(from: url)
                source = String(data: data, encoding: .utf8) ?? ""
            } else {
                source = try String(contentsOfFile: candidate.api, encoding: .utf8)
            }
            let runtime = try JsSpiderRuntime(source: source)
            // 状态先于任何 await 同步落定：jsRuntime 与 widgetMode 必须同一主线程
            // 轮次生效，否则 .task(id: refreshKey) 先看到 jsRuntime 变化、以旧
            // widgetMode 跑 load()（竞态：Widget 源被当 drpy 走 homeVod 分支报错）
            widgetMode = source.contains("WidgetMetadata")
            jsRuntime = runtime
            _ = try? await runtime.call("init", arguments: [candidate.ext ?? "{}"])

            // Widget 协议（WebHomeTV 方言）：分类来自 WidgetMetadata.modules
            if widgetMode {
                let metadataJSON = try await runtime.callGlobal("__widgetMetadataJSON")
                if let metadata = try JSONSerialization.jsonObject(with: Data(metadataJSON.utf8)) as? [String: Any],
                   let modules = metadata["modules"] as? [[String: Any]] {
                    categories = modules.compactMap { module in
                        guard let id = module["id"] as? String,
                              let name = module["title"] as? String else { return nil }
                        return (id: id, name: name)
                    }
                }
                return
            }
            let homeJSON = try await runtime.call("home")
            if let home = try JSONSerialization.jsonObject(with: Data(homeJSON.utf8)) as? [String: Any],
               let classArray = home["class"] as? [[String: Any]] {
                categories = classArray.compactMap { item in
                    guard let id = item["type_id"] as? String,
                          let name = item["type_name"] as? String else { return nil }
                    return (id: id, name: name)
                }
            }
        } catch {
            self.error = String(describing: error)
        }
    }

    private func load() async {
        guard let site else { return }
        if isJsSite(site), jsRuntime == nil, !widgetMode { return }  // 等 setupJsSpider
        if isPySite(site), pythonRuntime == nil { return }
        loading = true
        error = nil
        defer { loading = false }
        do {
            if isPySite(site), let runtime = pythonRuntime {
                let json: String
                if !keyword.isEmpty {
                    json = try await runtime.call("searchContent", arguments: [keyword, "", String(page)])
                } else if let tid, !tid.isEmpty {
                    json = try await runtime.call("categoryContent",
                                            arguments: [tid, String(page), "", "{}"])
                } else {
                    json = try await runtime.call("homeContent", arguments: ["{}"])
                }
                response = try JSONDecoder().decode(MaccmsListResponse.self, from: Data(json.utf8))
                if categories.isEmpty && keyword.isEmpty && tid == nil {
                    categories = classCategories(from: json)
                }
            } else if widgetMode, let runtime = jsRuntime {
                let metadataJSON = try await runtime.callGlobal("__widgetMetadataJSON")
                let functionName = widgetFunctionName(metadataJSON: metadataJSON,
                                                      moduleId: tid, keyword: keyword)
                var params: [String: Any] = ["page": page]
                if !keyword.isEmpty { params["keyword"] = keyword }
                let paramJSON = String(data: try JSONSerialization.data(withJSONObject: params),
                                       encoding: .utf8) ?? "{}"
                let json = try await runtime.callAsyncGlobal(functionName, arguments: [paramJSON])
                response = mapWidgetItems(json)
                // Widget 协议无 pagecount：本页有条目即允许下一页
                if let mapped = response {
                    response = MaccmsListResponse(
                        code: nil, page: page,
                        pagecount: mapped.list.isEmpty ? page : page + 1,
                        total: mapped.list.count,
                        list: mapped.list
                    )
                }
            } else if isJsSite(site), let runtime = jsRuntime {
                let json: String
                if !keyword.isEmpty {
                    json = try await runtime.call("search", arguments: [keyword, ""])
                } else if let tid, !tid.isEmpty {
                    json = try await runtime.call("category", arguments: [tid, String(page), "", ""])
                } else {
                    json = try await runtime.call("homeVod")
                }
                response = try JSONDecoder().decode(
                    MaccmsListResponse.self, from: Data(json.utf8)
                )
            } else {
                response = try await TvBoxApiClient.fetchList(
                    api: site.api, page: page, tid: tid.flatMap(Int.init),
                    keyword: keyword.isEmpty ? nil : keyword
                )
                if categories.isEmpty && keyword.isEmpty && tid == nil {
                    categories = await TvBoxApiClient.harvestCategories(api: site.api)
                        .map { (id: String($0.id), name: $0.name) }
                }
            }
        } catch {
            self.error = String(describing: error)
        }
    }

    private func openDetail(id: VodID) async {
        guard let site else { return }
        do {
            let detailResponse: MaccmsDetailResponse
            if isPySite(site), let runtime = pythonRuntime {
                let json = try await runtime.call("detailContent", arguments: [id.raw])
                detailResponse = try JSONDecoder().decode(
                    MaccmsDetailResponse.self, from: Data(json.utf8)
                )
            } else if widgetMode, let runtime = jsRuntime {
                let json = try await runtime.callAsyncGlobal("loadDetail", arguments: [id.raw])
                guard let adapted = widgetDetailJSON(json, id: id.raw) else { return }
                detailResponse = adapted
            } else if isJsSite(site), let runtime = jsRuntime {
                let json = try await runtime.call("detail", arguments: [id.raw])
                detailResponse = try JSONDecoder().decode(
                    MaccmsDetailResponse.self, from: Data(json.utf8)
                )
            } else {
                detailResponse = try await TvBoxApiClient.fetchDetail(api: site.api, id: id.raw)
            }
            if let item = detailResponse.list.first {
                detail = VodDetailModel(detail: item)
            }
        } catch {
            self.error = String(describing: error)
        }
    }

    /// 剧集播放：JS spider 过 play()、Widget 过 loadResource()、Python 过 playerContent()；
    /// 各引擎返回的站点头（UA/Referer 等）一并透传给播放器
    private func playEpisode(model: VodDetailModel, episode: VodEpisode) async {
        var url = episode.url
        var headers: [String: String] = [:]
        if let runtime = pythonRuntime, isPySite(site),
           let json = try? await runtime.call("playerContent",
                                        arguments: [episode.sourceName, episode.url, "{}"]),
           let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] {
            if let played = object["url"] as? String, !played.isEmpty { url = played }
            headers = (object["headers"] as? [String: String]) ?? [:]
        } else if widgetMode, let runtime = jsRuntime {
            let params = ["id": model.id, "link": model.id, "title": model.name]
            if let paramJSON = try? JSONSerialization.data(withJSONObject: params),
               let paramText = String(data: paramJSON, encoding: .utf8),
               let json = try? await runtime.callAsyncGlobal("loadResource", arguments: [paramText]),
               let sources = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]],
               let first = sources.first,
               let played = first["url"] as? String, !played.isEmpty {
                url = played
                headers = (first["customHeaders"] as? [String: String]) ?? [:]
            }
        } else if isJsSite(site), let runtime = jsRuntime,
                  let json = try? await runtime.call("play", arguments: [model.id, episode.url, ""]),
                  let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] {
            if let played = object["url"] as? String, !played.isEmpty { url = played }
            if let dict = object["header"] as? [String: String] {
                headers = dict
            } else if let text = object["header"] as? String, !text.isEmpty,
                      let parsed = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: String] {
                headers = parsed
            }
        }
        // 播放历史入库（点播面；headers 同存供重播复现站点头）
        let record = PlayRecord()
        record.title = "\(model.name) · \(episode.episodeName)"
        record.url = url
        record.sourceLabel = site?.name ?? "点播"
        record.headers = headers
        record.playedAt = Date()
        context.insert(record)
        try? context.save()

        let payload = await PlayerLaunch.prepare(
            url: url, title: "\(model.name) · \(episode.episodeName)", headers: headers)
        PlayerWindowStore.shared.payload = payload
        openWindow(id: "player")
    }

    // MARK: - Widget 协议适配

    private func widgetFunctionName(metadataJSON: String, moduleId: String?,
                                    keyword: String) -> String {
        guard let metadata = try? JSONSerialization.jsonObject(with: Data(metadataJSON.utf8)) as? [String: Any] else {
            return "loadHot"
        }
        if !keyword.isEmpty,
           let search = metadata["search"] as? [String: Any],
           let functionName = search["functionName"] as? String {
            return functionName
        }
        let modules = (metadata["modules"] as? [[String: Any]]) ?? []
        if let moduleId,
           let module = modules.first(where: { $0["id"] as? String == moduleId }),
           let functionName = module["functionName"] as? String {
            return functionName
        }
        return (modules.first?["functionName"] as? String) ?? "loadHot"
    }

    /// Widget 列表项（id/title/coverUrl/link…）→ maccms Item 形状
    private func mapWidgetItems(_ json: String) -> MaccmsListResponse? {
        guard let array = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]] else {
            return nil
        }
        let mapped = array.map { item -> [String: Any] in
            var entry: [String: Any] = [:]
            entry["vod_id"] = (item["id"] as? String) ?? (item["id"] as? Int).map(String.init) ?? ""
            entry["vod_name"] = item["title"] as? String ?? ""
            entry["vod_pic"] = widgetCover(item)
            entry["vod_remarks"] = (item["durationText"] as? String)
                ?? (item["releaseDate"] as? String) ?? ""
            return entry
        }
        guard let data = try? JSONSerialization.data(withJSONObject: ["list": mapped]) else {
            return nil
        }
        return try? JSONDecoder().decode(MaccmsListResponse.self, from: data)
    }

    /// Widget 封面：coverUrl 原样；Rex 模块的 posterPath/backdropPath 为 TMDB 相对路径，补图床前缀
    private func widgetCover(_ item: [String: Any]) -> String {
        if let cover = item["coverUrl"] as? String, !cover.isEmpty {
            return cover
        }
        for key in ["posterPath", "backdropPath"] {
            if let path = item[key] as? String, !path.isEmpty {
                return path.hasPrefix("http")
                    ? path
                    : "https://image.tmdb.org/t/p/w342" + (path.hasPrefix("/") ? path : "/\(path)")
            }
        }
        return ""
    }

    /// Widget loadDetail 对象 → MaccmsDetailResponse 形状
    private func widgetDetailJSON(_ json: String, id: String) -> MaccmsDetailResponse? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else {
            return nil
        }
        // 数据型模块（Rex 官方等）无 loadDetail：给明确指引而非空详情
        if object["__missing"] as? Bool == true {
            error = "该站源为数据型模块（仅浏览榜单，无详情/播放链路）"
            return nil
        }
        // loadDetail 抛错（Cloudflare 拦截/堆超限等）：把真实原因亮出来，避免空 sheet
        if let detailError = object["error"] as? String, !detailError.isEmpty {
            error = "详情拉取失败：\(detailError)"
            return nil
        }
        var playURL = ""
        if let videoURL = object["videoUrl"] as? String, !videoURL.isEmpty {
            playURL = "HD$" + videoURL
        } else if let streams = object["streams"] as? [[String: Any]] {
            playURL = streams.map { stream in
                let name = stream["name"] as? String ?? "线路"
                let streamURL = stream["url"] as? String ?? ""
                return name + "$" + streamURL
            }.joined(separator: "#")
        }
        let mapped: [String: Any] = ["list": [[
            "vod_id": id,
            "vod_name": object["title"] as? String ?? "",
            "vod_content": object["description"] as? String ?? "",
            "vod_play_from": "线路",
            "vod_play_url": playURL,
            "vod_pic": object["coverUrl"] as? String ?? "",
        ]]]
        guard let data = try? JSONSerialization.data(withJSONObject: mapped) else { return nil }
        return try? JSONDecoder().decode(MaccmsDetailResponse.self, from: data)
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
