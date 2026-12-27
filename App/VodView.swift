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
    @Query private var vodFavorites: [VodFavorite]

    /// 侧边栏二级菜单预设站源（nil = 站源选择页）
    var presetSiteAPI: String? = nil

    @State private var site: TvBoxSite?
    @State private var page = 1
    @State private var tid: String?
    @State private var categories: [(id: String, name: String)] = []
    @State private var response: MaccmsListResponse?
    @State private var loading = false
    @State private var error: String?
    @State private var keyword = ""
    @State private var detail: VodDetailModel?
    @State private var detailLoading = false
    @State private var detailCacheBox = DetailCacheBox()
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
            .overlay {
                if detailLoading {
                    VStack(spacing: 10) {
                        ProgressView()
                        Text("正在拉取详情…")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 22)
                    .padding(.vertical, 16)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .task(id: refreshKey) {
                await load()
            }
            // 侧边栏二级菜单跳转：预设站源 → 选中并浏览
            .task(id: presetSiteAPI) {
                guard let presetSiteAPI else { return }
                if site?.api != presetSiteAPI,
                   let candidate = enabledSites.first(where: { $0.api == presetSiteAPI }) {
                    selectSite(candidate)
                }
            }
            // 收藏跳转移除：FavoritesView 写入 pendingOpen → 本 pane 出现/收到导航通知时消费
            .onAppear {
                consumeFavoriteLink()
            }
            .onReceive(NotificationCenter.default.publisher(for: .bentvWebHomeNavigate)) { _ in
                consumeFavoriteLink()
            }
            .sheet(isPresented: $showManage) {
                TvBoxConfigManageView()
            }
            .sheet(item: $detail) { model in
                VodDetailView(detail: model,
                              siteAPI: site?.api ?? "",
                              siteName: site?.name ?? "") { episode in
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
                                SiteIconView(site: candidate)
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
                // 站源管理入口（Rex 模块导入/URL 导入/文件导入都在这）
                Button {
                    showManage = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus.circle.fill")
                        Text("添加站源 / 导入 Rex 模块")
                    }
                    .font(.callout)
                    .foregroundStyle(BENTVTheme.accent)
                    .padding(.vertical, 8)
                    .padding(.horizontal, 16)
                    .background(
                        Capsule().strokeBorder(BENTVTheme.accent.opacity(0.45), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
                .padding(.top, 8)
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
                        VodCard(item: item, siteName: site?.name ?? "", onFavorite: {
                            addFavorite(item: item)
                        }) {
                            Task { await openDetail(id: item.vod_id) }
                        }
                    }
                }
                .padding(14)
            }
            paginationBar
        }
    }

    /// 分页栏：加大字号与按钮热区，顶部分隔线与内容区分层
    private var paginationBar: some View {
        HStack(spacing: 20) {
            Button {
                if page > 1 { page -= 1 }
            } label: {
                pageButtonSymbol("chevron.left")
            }
            .buttonStyle(.plain)
            .disabled(page <= 1)
            .help("上一页")

            Text(paginationLabel)
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()

            Button {
                if let pagecount = response?.pagecount, page < pagecount { page += 1 }
            } label: {
                pageButtonSymbol("chevron.right")
            }
            .buttonStyle(.plain)
            .disabled(response.map { page >= ($0.pagecount ?? 1) } ?? true)
            .help("下一页")
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(.bar)
        .overlay(alignment: .top) {
            Divider()
        }
    }

    private func pageButtonSymbol(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(BENTVTheme.accent)
            .frame(width: 30, height: 30)
            .background(Circle().fill(BENTVTheme.accent.opacity(0.12)))
            .contentShape(Circle())
    }

    private var paginationLabel: String {
        widgetMode
            ? "第 \(response?.page ?? page) 页 · 本页 \(response?.total ?? 0) 条"
            : "第 \(response?.page ?? page) / \(response?.pagecount ?? 1) 页 · 共 \(response?.total ?? 0) 部"
    }

    // MARK: - 收藏与跨分区跳转

    /// 消费收藏跳转移除（FavoritesView → 本 pane 重开详情）
    private func consumeFavoriteLink() {
        guard let pending = VodDeepLink.pendingOpen else { return }
        VodDeepLink.pendingOpen = nil
        Task { await openFavorite(siteAPI: pending.siteAPI, vodID: pending.vodID) }
    }

    /// 收藏回跳：重定位站源（含已停用的）→ 拉首页/分类 → 打开详情
    private func openFavorite(siteAPI: String, vodID: String) async {
        guard let candidate = configs.flatMap(\.sites).first(where: { $0.api == siteAPI }) else {
            error = "收藏对应的站源已不存在：\(siteAPI)"
            return
        }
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
            await setupJsSpider(candidate)
        } else if isPySite(candidate) {
            await setupPySpider(candidate)
        }
        await openDetail(id: VodID(raw: vodID))
    }

    private func favoriteExists(siteAPI: String, vodID: String) -> Bool {
        vodFavorites.contains { $0.siteAPI == siteAPI && $0.vodID == vodID }
    }

    /// 海报卡右键收藏（(siteAPI, vodID) 去重）
    private func addFavorite(item: MaccmsListResponse.Item) {
        guard let site else { return }
        let siteAPI = site.api
        let vodID = item.vod_id.raw
        guard !vodID.isEmpty, !favoriteExists(siteAPI: siteAPI, vodID: vodID) else { return }
        let record = VodFavorite()
        record.title = item.vod_name
        record.picURL = item.vod_pic ?? ""
        record.remarks = item.vod_remarks ?? ""
        record.siteName = site.name
        record.siteAPI = siteAPI
        record.vodID = vodID
        record.favoritedAt = Date()
        context.insert(record)
        try? context.save()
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
        detailCacheBox.entries = [:]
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
            print("[vod] setup \(candidate.name) widget=\(widgetMode)")
            _ = try? await runtime.call("init", arguments: [candidate.ext ?? "{}"])

            // Widget 协议（WebHomeTV 方言）：分类来自 WidgetMetadata.modules
            if widgetMode {
                let metadataJSON = try await runtime.callGlobal("__widgetMetadataJSON")
                if let metadata = try JSONSerialization.jsonObject(with: Data(metadataJSON.utf8)) as? [String: Any] {
                    let modules = (metadata["modules"] as? [[String: Any]]) ?? []
                    // stream/subtitle/danmu 为资源型入口而非可浏览列表；
                    // 搜索模块走搜索框不进分类菜单（getav 首模块即 stream 线路、
                    // search 模块 type 缺省——两者不过滤则默认列表/菜单皆乱）
                    let searchFn = (metadata["search"] as? [String: Any])?["functionName"] as? String
                    categories = modules.filter {
                            $0["id"] != nil
                            && isListWidgetModule($0)
                            && ($0["functionName"] as? String) != searchFn
                        }
                        .compactMap { module in
                            guard let id = module["id"] as? String,
                                  let name = module["title"] as? String else { return nil }
                            return (id: id, name: name)
                        }
                    // 详情缓存 TTL 取模块声明（detailCacheDuration 秒；上限 1h）
                    if let seconds = (metadata["detailCacheDuration"] as? NSNumber)?.doubleValue,
                       seconds > 0 {
                        detailCacheBox.ttl = min(seconds, 3600)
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
                let metadata = (try? JSONSerialization.jsonObject(with: Data(metadataJSON.utf8)))
                    as? [String: Any] ?? [:]
                let module = widgetModuleForCall(metadata: metadata, moduleId: tid,
                                                 keyword: keyword)
                let functionName = (module?["functionName"] as? String) ?? "loadHot"
                var params: [String: Any] = ["page": page]
                if !keyword.isEmpty { params["keyword"] = keyword }
                injectParamDefaults(&params, from: module, metadata: metadata)
                let paramJSON = String(data: try JSONSerialization.data(withJSONObject: params),
                                       encoding: .utf8) ?? "{}"
                print("[vod] load fn=\(functionName) params=\(paramJSON.prefix(220))")
                let json = try await runtime.callAsyncGlobal(functionName, arguments: [paramJSON])
                print("[vod] result \(json.count)B head=\(json.prefix(140))")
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
            print("[vod] load error: \(error)")
            self.error = String(describing: error)
        }
    }

    private func openDetail(id: VodID) async {
        guard let site else { return }
        detailLoading = true
        defer { detailLoading = false }
        do {
            let detailResponse: MaccmsDetailResponse
            if isPySite(site), let runtime = pythonRuntime {
                let json = try await runtime.call("detailContent", arguments: [id.raw])
                detailResponse = try JSONDecoder().decode(
                    MaccmsDetailResponse.self, from: Data(json.utf8)
                )
            } else if widgetMode, let runtime = jsRuntime {
                // 详情缓存：TTL 内重击同一视频直接命中（首载实测网络 1.7s +
                // 解析；命中零等待）。TTL 取模块 detailCacheDuration（默认 300s）
                let cacheKey = "\(site.api)|\(id.raw)"
                let json: String
                if let cached = detailCacheBox.entries[cacheKey], cached.expires > Date() {
                    json = cached.json
                } else {
                    json = try await runtime.callAsyncGlobal("loadDetail", arguments: [id.raw])
                    detailCacheBox.entries[cacheKey] =
                        (json, Date().addingTimeInterval(detailCacheBox.ttl))
                }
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
        // 播放历史入库（点播面；headers 同存供重播复现站点头；
        // siteAPI/vodID/picURL/seriesTitle 供最近播放行收藏回跳）
        let record = PlayRecord()
        record.title = "\(model.name) · \(episode.episodeName)"
        record.url = url
        record.sourceLabel = site?.name ?? "点播"
        record.headers = headers
        record.siteAPI = site?.api ?? ""
        record.vodID = model.id
        record.picURL = model.picURL?.absoluteString ?? ""
        record.seriesTitle = model.name
        record.playedAt = Date()
        context.insert(record)
        try? context.save()

        let payload = await PlayerLaunch.prepare(
            url: url, title: "\(model.name) · \(episode.episodeName)", headers: headers)
        PlayerWindowStore.shared.payload = payload
        openWindow(id: "player")
    }

    // MARK: - Widget 协议适配

    /// 资源型模块（stream/subtitle/danmu）不可作列表浏览入口
    private func isListWidgetModule(_ module: [String: Any]) -> Bool {
        guard let type = module["type"] as? String else { return true }
        return !["stream", "subtitle", "danmu"].contains(type)
    }

    /// 选列表/搜索模块：keyword 非空走顶层 search 声明；否则按分类 id；
    /// 缺省取首个列表型模块（getav 首模块为 stream 线路，直取 first 会空列表）
    private func widgetModuleForCall(metadata: [String: Any], moduleId: String?,
                                     keyword: String) -> [String: Any]? {
        let modules = (metadata["modules"] as? [[String: Any]]) ?? []
        if !keyword.isEmpty,
           let search = metadata["search"] as? [String: Any],
           search["functionName"] != nil {
            return search
        }
        if let moduleId,
           let module = modules.first(where: { $0["id"] as? String == moduleId }) {
            return module
        }
        // 缺省列表：首个列表型模块；keyword 为空时排除搜索型模块
        //（searchVideos 空 keyword 返回空数组——getav 的 search 模块
        // type 缺省会混进列表型，顶在 latest 前面致默认列表空）
        let searchFn = (metadata["search"] as? [String: Any])?["functionName"] as? String
        return modules.first(where: { module in
            isListWidgetModule(module)
                && (keyword.isEmpty
                    || (module["functionName"] as? String) != searchFn)
        }) ?? modules.first(where: { isListWidgetModule($0) })
    }

    /// Rex 约定参数注入：调用方未给的项按声明默认值补（value / enum 首项 / 占位首项）。
    /// getav 列表模块的 category 常量参数即靠此注入（否则各分类内容串味）
    private func injectParamDefaults(_ params: inout [String: Any],
                                     from module: [String: Any]?,
                                     metadata: [String: Any]?) {
        for source in [metadata?["globalParams"], module?["params"]] {
            guard let entries = source as? [[String: Any]] else { continue }
            for entry in entries {
                guard let name = entry["name"] as? String, !name.isEmpty,
                      params[name] == nil else { continue }
                if let value = entry["value"] as? String, !value.isEmpty {
                    params[name] = value
                    continue
                }
                if let enums = entry["enumOptions"] as? [[String: Any]],
                   let first = enums.first, let value = first["value"] as? String,
                   !value.isEmpty {
                    params[name] = value
                    continue
                }
                if let placeholders = entry["placeholders"] as? [[String: Any]],
                   let first = placeholders.first, let value = first["value"] as? String,
                   !value.isEmpty {
                    params[name] = value
                }
            }
        }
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

/// Widget 详情缓存盒：(siteAPI, vodID) → (原始 JSON, 过期时间)。
/// 类而非 struct 保证 @State 引用下的跨调用变更持久；TTL 取模块
/// detailCacheDuration（默认 300s，上限 1h）。
private final class DetailCacheBox {
    var entries: [String: (json: String, expires: Date)] = [:]
    var ttl: TimeInterval = 300
}

/// 海报卡（Infuse §6.3：2:3 海报圆角 + 名称 + 备注）；右键菜单收藏
struct VodCard: View {
    let item: MaccmsListResponse.Item
    var siteName: String = ""
    var onFavorite: (() -> Void)? = nil
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 4) {
                CachedThumbView(url: item.picURL)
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
        .contextMenu {
            if let onFavorite {
                Button {
                    onFavorite()
                } label: {
                    Label("收藏", systemImage: "heart")
                }
            }
        }
    }
}

/// 详情 sheet：简介 + 线路/剧集列表 → 播放；头部心形按钮收藏/取消收藏
struct VodDetailView: View {
    let detail: VodDetailModel
    var siteAPI: String = ""
    var siteName: String = ""
    let onPlay: (VodEpisode) -> Void

    @Environment(\.modelContext) private var context
    @Query private var favorites: [VodFavorite]

    private var favorite: VodFavorite? {
        favorites.first { $0.siteAPI == siteAPI && $0.vodID == detail.id }
    }

    private func toggleFavorite() {
        if let existing = favorite {
            context.delete(existing)
        } else {
            let record = VodFavorite()
            record.title = detail.name
            record.picURL = detail.picURL?.absoluteString ?? ""
            record.remarks = [detail.year, detail.tag].compactMap { $0 }.joined(separator: " · ")
            record.siteName = siteName
            record.siteAPI = siteAPI
            record.vodID = detail.id
            record.favoritedAt = Date()
            context.insert(record)
        }
        try? context.save()
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                CachedThumbView(url: detail.picURL)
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
                Button {
                    toggleFavorite()
                } label: {
                    Image(systemName: favorite == nil ? "heart" : "heart.fill")
                        .font(.title3)
                        .foregroundStyle(favorite == nil ? Color.secondary : BENTVTheme.accent)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(favorite == nil ? "收藏" : "取消收藏")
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
