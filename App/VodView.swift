import SwiftUI
import SwiftData
import BTCore
import BTUI
import BTPlayer
import BTvod

/// 点播（M6/M7）：TVBox/FongMi 站源浏览链路。
/// - type=1/2：maccms HTTP API（TvBoxApiClient）
/// - type=3 且 api 以 .js 结尾：drpy JS spider / Widget 协议（JsSpiderRuntime，QuickJS 内嵌）
/// - type=3 且 api 以 .py 结尾：CatVod Python spider（PythonSpiderRuntime）
/// 链路：站点选择 → 首页/分类胶囊 + 自适应 2:3 海报墙 → 搜索 → Infuse 式 Hero 详情 → KSPlayer 播放。
struct VodView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \TvBoxConfig.title) private var configs: [TvBoxConfig]
    @Query private var vodFavorites: [VodFavorite]

    /// 侧边栏二级菜单预设站源（nil = 站源选择页）
    var presetSiteAPI: String? = nil

    @State private var site: TvBoxSite?
    @State private var page = 1
    @State private var tid: String?
    @State private var categories: [VodCategoryItem] = []
    @State private var selectedFilters: [String: String] = [:]
    @State private var activeActor: VodActor?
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
    @State private var retryNonce = 0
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

    private var selectedFiltersKey: String {
        selectedFilters.keys.sorted().map { "\($0)=\(selectedFilters[$0] ?? "")" }.joined(separator: ",")
    }

    private var activeCategoryFilters: [VodFilterGroup] {
        guard let tid else { return [] }
        return categories.first(where: { $0.id == tid })?.filters ?? []
    }

    private var refreshKey: String {
        "\(site?.api ?? "")|\(page)|\(tid ?? "")|\(keyword)|\(selectedFiltersKey)|\(activeActor?.id ?? "")|\(jsRuntime != nil)|\(widgetMode)|\(retryNonce)"
    }

    private let posterColumns = [
        GridItem(.adaptive(minimum: 142, maximum: 176), spacing: 16)
    ]

    var body: some View {
        content
            .navigationTitle(site?.name ?? "点播")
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
                            selectedFilters = [:]
                            activeActor = nil
                            page = 1
                        } label: {
                            HStack {
                                Text("全部")
                                if tid == nil { Image(systemName: "checkmark") }
                            }
                        }
                        ForEach(categories) { category in
                            Button {
                                tid = category.id
                                selectedFilters = [:]
                                activeActor = nil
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
                    .bentvLiquidGlass(in: RoundedRectangle(cornerRadius: BENTVCorner.lg, style: .continuous))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .task(id: refreshKey) {
                await load()
            }
            .task(id: presetSiteAPI) {
                guard let presetSiteAPI else { return }
                if site?.api != presetSiteAPI,
                   let candidate = enabledSites.first(where: { $0.api == presetSiteAPI }) {
                    selectSite(candidate)
                }
            }
            .onAppear {
                consumeFavoriteLink()
            }
            .onReceive(NotificationCenter.default.publisher(for: .bentvWebHomeNavigate)) { _ in
                consumeFavoriteLink()
            }
            .sheet(isPresented: $showManage) {
                TvBoxConfigManageView()
            }
            .onChange(of: keyword) { _, newValue in
                if !newValue.isEmpty {
                    activeActor = nil
                }
            }
            .sheet(item: $detail) { model in
                VodDetailView(detail: model,
                              siteAPI: site?.api ?? "",
                              siteName: site?.name ?? "",
                              onSelectActor: { actor in
                    keyword = ""
                    activeActor = actor
                    page = 1
                }) { episode in
                    detail = nil
                    Task { await playEpisode(model: model, episode: episode) }
                }
                .frame(minWidth: 640, minHeight: 540)
            }
    }

    @ViewBuilder
    private var content: some View {
        if site == nil {
            sitePicker
        } else {
            ZStack {
                if loading {
                    ProgressView("加载中…")
                        .padding(.horizontal, 20)
                        .padding(.vertical, 14)
                        .bentvLiquidGlass(in: RoundedRectangle(cornerRadius: BENTVCorner.lg, style: .continuous))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let error {
                    VStack(spacing: 12) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 34, weight: .light))
                            .foregroundStyle(.orange)
                        Text(error)
                            .font(.callout)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 460)
                        Button {
                            retryNonce += 1
                        } label: {
                            Label("重试", systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    grid
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                floatingTopChrome
            }
        }
    }

    /// 顶部悬浮液态玻璃导航区（海报墙滚动时从玻璃底下穿行折射）
    @ViewBuilder
    private var floatingTopChrome: some View {
        if let actor = activeActor {
            actorBanner(actor)
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 6)
        } else if !categories.isEmpty && keyword.isEmpty {
            BENTVGlassGroup(spacing: 8) {
                VStack(alignment: .leading, spacing: 8) {
                    categoryBar
                    if !activeCategoryFilters.isEmpty {
                        filterBar
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 6)
        }
    }

    /// 演员 / 频道主页悬浮玻璃提示胶囊（点击关闭回到列表）
    private func actorBanner(_ actor: VodActor) -> some View {
        HStack(spacing: 10) {
            Image(systemName: actor.kind == "channel" ? "tv" : "person.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(BENTVTheme.accent)
            Text(actor.name)
                .font(.system(size: 13, weight: .semibold))
            Text(actor.kind == "channel" ? "频道" : "演员")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Capsule().fill(Color.primary.opacity(0.08)))
            Spacer(minLength: 12)
            Button {
                activeActor = nil
                page = 1
            } label: {
                Label("返回", systemImage: "xmark.circle.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .bentvLiquidGlass(in: Capsule(), interactive: true)
    }

    /// 顶部悬浮液态玻璃分类胶囊条
    private var categoryBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                categoryChip(title: "全部", selected: tid == nil) {
                    tid = nil
                    selectedFilters = [:]
                    activeActor = nil
                    page = 1
                }
                ForEach(categories) { category in
                    categoryChip(title: category.name, selected: tid == category.id) {
                        tid = category.id
                        selectedFilters = [:]
                        activeActor = nil
                        page = 1
                    }
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
        }
        .bentvLiquidGlass(in: Capsule())
    }

    /// 二级悬浮液态玻璃筛选胶囊条（JS Widget enumOptions）
    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(activeCategoryFilters) { group in
                    HStack(spacing: 4) {
                        if !group.title.isEmpty {
                            Text(group.title)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.leading, 4)
                        }
                        let current = selectedFilters[group.name] ?? group.defaultValue
                        ForEach(group.options) { option in
                            filterChip(title: option.title, selected: current == option.value) {
                                selectedFilters[group.name] = option.value
                                page = 1
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
        }
        .bentvLiquidGlass(in: Capsule())
    }

    private func filterChip(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    Capsule().fill(selected ? BENTVTheme.accent.opacity(0.22) : Color.clear)
                )
                .foregroundStyle(selected ? BENTVTheme.accent : Color.primary.opacity(0.88))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .animation(BENTVMotion.snappy, value: selected)
    }

    private func categoryChip(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                .padding(.horizontal, 12)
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

    /// 未选站源时的中央选择列表；单站源时自动选中
    private var sitePicker: some View {
        ScrollView {
            VStack(spacing: 12) {
                Image(systemName: "play.rectangle.fill")
                    .font(.system(size: 38, weight: .light))
                    .foregroundStyle(BENTVTheme.accent)
                Text("选择点播站源").font(.title2.bold())
                if enabledSites.isEmpty {
                    Text("还没有站源——到「订阅管理」添加 .js/.py 文件或 TVBox JSON 配置")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    Text("点播内容来自已启用的站源模块")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    VStack(spacing: 8) {
                        ForEach(enabledSites) { candidate in
                            SitePickerRow(candidate: candidate, subtitle: siteSubtitle(candidate)) {
                                selectSite(candidate)
                            }
                        }
                    }
                    .padding(.top, 4)
                }
                Button {
                    showManage = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus.circle.fill")
                        Text("添加站源 / 导入 Rex 模块")
                    }
                    .font(.callout.weight(.medium))
                    .foregroundStyle(BENTVTheme.accent)
                    .padding(.vertical, 8)
                    .padding(.horizontal, 18)
                    .background(
                        Capsule().strokeBorder(BENTVTheme.accent.opacity(0.45), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
                .padding(.top, 8)
            }
            .padding(24)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .task {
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
        return "\(kind) · \(site.api)"
    }

    private var grid: some View {
        ScrollView {
            let items = response?.list ?? []
            if items.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "film.stack")
                        .font(.system(size: 36, weight: .light))
                        .foregroundStyle(.secondary)
                    Text(keyword.isEmpty ? "当前分类暂无影片" : "没有搜到「\(keyword)」")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 90)
                .frame(maxWidth: .infinity)
            } else {
                LazyVGrid(columns: posterColumns, spacing: 18) {
                    ForEach(items, id: \.vod_id) { item in
                        let isFav = site.map { favoriteExists(siteAPI: $0.api, vodID: item.vod_id.raw) } ?? false
                        VodCard(
                            item: item,
                            isFavorited: isFav,
                            onToggleFavorite: {
                                toggleFavorite(item: item)
                            }
                        ) {
                            Task { await openDetail(id: item.vod_id) }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            paginationBar
        }
    }

    /// 底部居中悬浮液态玻璃分页胶囊（海报墙滚到下方时透过胶囊折射）
    private var paginationBar: some View {
        HStack(spacing: 16) {
            Button {
                if page > 1 { page -= 1 }
            } label: {
                pageButtonSymbol("chevron.left")
            }
            .buttonStyle(.plain)
            .disabled(page <= 1)
            .opacity(page <= 1 ? 0.38 : 1)
            .help("上一页")

            Text(paginationLabel)
                .font(.callout.weight(.medium))
                .foregroundStyle(.primary.opacity(0.85))
                .monospacedDigit()

            Button {
                if let pagecount = response?.pagecount, page < pagecount { page += 1 }
            } label: {
                pageButtonSymbol("chevron.right")
            }
            .buttonStyle(.plain)
            .disabled(response.map { page >= ($0.pagecount ?? 1) } ?? true)
            .opacity((response.map { page >= ($0.pagecount ?? 1) } ?? true) ? 0.38 : 1)
            .help("下一页")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .bentvLiquidGlass(in: Capsule(), interactive: true)
        .padding(.bottom, 14)
        .padding(.top, 6)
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

    private func consumeFavoriteLink() {
        guard let pending = VodDeepLink.pendingOpen else { return }
        VodDeepLink.pendingOpen = nil
        Task { await openFavorite(siteAPI: pending.siteAPI, vodID: pending.vodID) }
    }

    private func openFavorite(siteAPI: String, vodID: String) async {
        guard let candidate = configs.flatMap(\.sites).first(where: { $0.api == siteAPI }) else {
            error = "收藏对应的站源已不存在：\(siteAPI)"
            return
        }
        site = candidate
        page = 1
        tid = nil
        categories = []
        selectedFilters = [:]
        activeActor = nil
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

    /// 海报卡右键收藏/取消收藏（(siteAPI, vodID) 去重）
    private func toggleFavorite(item: MaccmsListResponse.Item) {
        guard let site else { return }
        let siteAPI = site.api
        let vodID = item.vod_id.raw
        guard !vodID.isEmpty else { return }
        if let existing = vodFavorites.first(where: { $0.siteAPI == siteAPI && $0.vodID == vodID }) {
            context.delete(existing)
        } else {
            let record = VodFavorite()
            record.title = item.vod_name
            record.picURL = item.vod_pic ?? ""
            record.remarks = item.vod_remarks ?? ""
            record.siteName = site.name
            record.siteAPI = siteAPI
            record.vodID = vodID
            record.favoritedAt = Date()
            context.insert(record)
        }
        try? context.save()
    }

    // MARK: - 行为

    private func selectSite(_ candidate: TvBoxSite) {
        site = candidate
        page = 1
        tid = nil
        categories = []
        selectedFilters = [:]
        activeActor = nil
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
                guard let pyURL = URL(string: candidate.api) else {
                    throw URLError(.badURL)
                }
                let (data, _) = try await URLSession.shared.data(from: pyURL)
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

    private func classCategories(from json: String) -> [VodCategoryItem] {
        guard let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              let classArray = object["class"] as? [[String: Any]] else { return [] }
        return classArray.compactMap { item in
            let id = (item["type_id"] as? String) ?? (item["type_id"] as? Int).map(String.init)
            guard let id, let name = item["type_name"] as? String else { return nil }
            return VodCategoryItem(id: id, name: name, filters: [])
        }
    }

    private func setupJsSpider(_ candidate: TvBoxSite) async {
        loading = true
        error = nil
        defer { loading = false }
        do {
            let source: String
            if candidate.api.contains("://"), let url = URL(string: candidate.api) {
                let (data, _) = try await URLSession.shared.data(from: url)
                source = String(data: data, encoding: .utf8) ?? ""
            } else {
                source = try String(contentsOfFile: candidate.api, encoding: .utf8)
            }
            let runtime = try JsSpiderRuntime(source: source)
            let isWidget = source.contains("WidgetMetadata")
            print("[vod] setup \(candidate.name) widget=\(isWidget)")
            _ = try? await runtime.call("init", arguments: [candidate.ext ?? "{}"])
            widgetMode = isWidget
            jsRuntime = runtime

            if widgetMode {
                let metadataJSON = try await runtime.callGlobal("__widgetMetadataJSON")
                if let metadata = try JSONSerialization.jsonObject(with: Data(metadataJSON.utf8)) as? [String: Any] {
                    let modules = (metadata["modules"] as? [[String: Any]]) ?? []
                    let searchFn = (metadata["search"] as? [String: Any])?["functionName"] as? String
                    categories = modules.filter {
                            $0["id"] != nil
                            && isListWidgetModule($0)
                            && ($0["functionName"] as? String) != searchFn
                        }
                        .compactMap { module in
                            guard let id = module["id"] as? String,
                                  let name = module["title"] as? String else { return nil }
                            return VodCategoryItem(id: id, name: name,
                                                   filters: parseWidgetFilters(from: module))
                        }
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
                    return VodCategoryItem(id: id, name: name, filters: [])
                }
            }
        } catch {
            self.error = String(describing: error)
        }
    }

    private func load() async {
        guard let site else { return }
        if isJsSite(site), jsRuntime == nil, !widgetMode { return }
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
                let json: String
                if let actor = activeActor {
                    let actorParams: [String: Any] = [
                        "path": actor.path,
                        "name": actor.name,
                        "page": page
                    ]
                    let actorJSON = String(data: try JSONSerialization.data(withJSONObject: actorParams),
                                           encoding: .utf8) ?? "{}"
                    let raw = (try? await runtime.callAsyncGlobal("loadActorVideos", arguments: [actorJSON])) ?? ""
                    if raw.isEmpty || raw.contains("\"__missing\":true") || raw.contains("\"__missing\": true") {
                        let searchModule = widgetModuleForCall(metadata: metadata, moduleId: nil, keyword: actor.name)
                        let searchFn = (searchModule?["functionName"] as? String) ?? "search"
                        var fallbackParams: [String: Any] = ["keyword": actor.name, "page": page]
                        injectParamDefaults(&fallbackParams, from: searchModule, metadata: metadata)
                        let fallbackJSON = String(data: try JSONSerialization.data(withJSONObject: fallbackParams),
                                                  encoding: .utf8) ?? "{}"
                        json = try await runtime.callAsyncGlobal(searchFn, arguments: [fallbackJSON])
                    } else {
                        json = raw
                    }
                } else {
                    let module = widgetModuleForCall(metadata: metadata, moduleId: tid,
                                                     keyword: keyword)
                    let functionName = (module?["functionName"] as? String) ?? "loadHot"
                    var params: [String: Any] = ["page": page]
                    if !keyword.isEmpty { params["keyword"] = keyword }
                    for (key, value) in selectedFilters where !value.isEmpty {
                        params[key] = value
                    }
                    injectParamDefaults(&params, from: module, metadata: metadata)
                    let paramJSON = String(data: try JSONSerialization.data(withJSONObject: params),
                                           encoding: .utf8) ?? "{}"
                    print("[vod] load fn=\(functionName) params=\(paramJSON.prefix(220))")
                    json = try await runtime.callAsyncGlobal(functionName, arguments: [paramJSON])
                }
                print("[vod] result \(json.count)B head=\(json.prefix(140))")
                response = mapWidgetItems(json)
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
                        .map { VodCategoryItem(id: String($0.id), name: $0.name, filters: []) }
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
            var actors: [VodActor] = []
            if isPySite(site), let runtime = pythonRuntime {
                let json = try await runtime.call("detailContent", arguments: [id.raw])
                detailResponse = try JSONDecoder().decode(
                    MaccmsDetailResponse.self, from: Data(json.utf8)
                )
            } else if widgetMode, let runtime = jsRuntime {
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
                actors = parseWidgetActors(from: json)
            } else if isJsSite(site), let runtime = jsRuntime {
                let json = try await runtime.call("detail", arguments: [id.raw])
                detailResponse = try JSONDecoder().decode(
                    MaccmsDetailResponse.self, from: Data(json.utf8)
                )
            } else {
                detailResponse = try await TvBoxApiClient.fetchDetail(api: site.api, id: id.raw)
            }
            if let item = detailResponse.list.first {
                detail = VodDetailModel(detail: item, actors: actors)
            }
        } catch {
            self.error = String(describing: error)
        }
    }

    private func playEpisode(model: VodDetailModel, episode: VodEpisode) async {
        var url = episode.url
        var headers: [String: String] = [:]
        var qualityOptions: [BTQualityOption] = []
        if let runtime = pythonRuntime, isPySite(site),
           let json = try? await runtime.call("playerContent",
                                        arguments: [episode.sourceName, episode.url, "{}"]),
           let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] {
            if let played = object["url"] as? String, !played.isEmpty { url = played }
            headers = (object["headers"] as? [String: String]) ?? [:]
        } else if widgetMode, let runtime = jsRuntime {
            // episodeUrl/episodeName：多集源（短剧等）需要知道用户点的是哪一集；
            // 旧源忽略多余键不受影响。episode.url 即 loadDetail streams 里该集的 url。
            let params = ["id": model.id, "link": model.id, "title": model.name,
                          "episodeUrl": episode.url, "episodeName": episode.episodeName]
            if let paramJSON = try? JSONSerialization.data(withJSONObject: params),
               let paramText = String(data: paramJSON, encoding: .utf8),
               let json = try? await runtime.callAsyncGlobal("loadResource", arguments: [paramText]),
               let sources = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]],
               let first = sources.first,
               let played = first["url"] as? String, !played.isEmpty {
                url = played
                headers = (first["customHeaders"] as? [String: String]) ?? [:]
                let parsedSources: [BTQualityOption] = sources.enumerated().compactMap { idx, item in
                    guard let streamURL = item["url"] as? String, !streamURL.isEmpty else { return nil }
                    let rawName = (item["name"] as? String) ?? (item["quality"] as? String) ?? (item["title"] as? String) ?? ""
                    let label = rawName.isEmpty ? "线路 \(idx + 1)" : decodeHtmlEntities(rawName)
                    let height = Self.extractHeight(from: label)
                    return BTQualityOption(id: "res-\(idx)-\(streamURL)", label: label, url: streamURL, height: height)
                }
                if parsedSources.count > 1 {
                    qualityOptions = parsedSources
                }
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
        // 详情页本身有多个同片清晰度/线路且未从 loadResource 拿到多流时，一并传给播放器方便切画质
        if qualityOptions.isEmpty && model.episodes.count > 1 {
            let sameSource = model.episodes.filter { $0.sourceName == episode.sourceName }
            let candidates = sameSource.count > 1 ? sameSource : model.episodes
            let looksLikeQualities = candidates.allSatisfy { Self.extractHeight(from: $0.episodeName) > 0 }
            if looksLikeQualities {
                qualityOptions = candidates.enumerated().map { idx, ep in
                    BTQualityOption(
                        id: "ep-\(idx)-\(ep.url)",
                        label: ep.episodeName,
                        url: ep.url,
                        height: Self.extractHeight(from: ep.episodeName)
                    )
                }.sorted { $0.height > $1.height }
            }
        }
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
            url: url,
            title: "\(model.name) · \(episode.episodeName)",
            headers: headers,
            qualityOptions: qualityOptions
        )
        PlayerWindowStore.shared.payload = payload
        openWindow(id: "player")
    }

    private static func extractHeight(from label: String) -> Int {
        let lower = label.lowercased()
        if lower.contains("4k") || lower.contains("2160") { return 2160 }
        if lower.contains("1440") || lower.contains("2k") { return 1440 }
        if lower.contains("1080") { return 1080 }
        if lower.contains("720") { return 720 }
        if lower.contains("480") { return 480 }
        if lower.contains("360") { return 360 }
        if lower.contains("240") { return 240 }
        return 0
    }

    // MARK: - Widget 协议适配

    private func isListWidgetModule(_ module: [String: Any]) -> Bool {
        guard let type = module["type"] as? String else { return true }
        return !["stream", "subtitle", "danmu"].contains(type)
    }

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
        let searchFn = (metadata["search"] as? [String: Any])?["functionName"] as? String
        return modules.first(where: { module in
            isListWidgetModule(module)
                && (keyword.isEmpty
                    || (module["functionName"] as? String) != searchFn)
        }) ?? modules.first(where: { isListWidgetModule($0) })
    }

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

    private func parseWidgetFilters(from module: [String: Any]) -> [VodFilterGroup] {
        guard let entries = module["params"] as? [[String: Any]] else { return [] }
        return entries.compactMap { entry in
            guard let name = entry["name"] as? String, !name.isEmpty,
                  let enumOptions = entry["enumOptions"] as? [[String: Any]],
                  enumOptions.count > 1 else { return nil }
            let options: [VodFilterOption] = enumOptions.compactMap { opt in
                let value = (opt["value"] as? String) ?? (opt["value"] as? Int).map(String.init) ?? ""
                let title = (opt["title"] as? String) ?? value
                guard !value.isEmpty else { return nil }
                return VodFilterOption(title: decodeHtmlEntities(title), value: value)
            }
            guard options.count > 1 else { return nil }
            let title = (entry["title"] as? String) ?? name
            let defaultVal = (entry["value"] as? String) ?? options.first?.value ?? ""
            return VodFilterGroup(name: name, title: decodeHtmlEntities(title),
                                  defaultValue: defaultVal, options: options)
        }
    }

    private func parseWidgetActors(from json: String) -> [VodActor] {
        guard let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              let array = object["actors"] as? [[String: Any]] else { return [] }
        return array.compactMap { item in
            guard let rawName = item["name"] as? String, !rawName.isEmpty else { return nil }
            let name = decodeHtmlEntities(rawName).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return nil }
            let path = (item["path"] as? String) ?? ""
            let kind = (item["kind"] as? String) ?? "actor"
            return VodActor(name: name, path: path, kind: kind)
        }
    }

    private func mapWidgetItems(_ json: String) -> MaccmsListResponse? {
        guard let array = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]] else {
            return nil
        }
        let mapped = array.map { item -> [String: Any] in
            var entry: [String: Any] = [:]
            entry["vod_id"] = (item["id"] as? String) ?? (item["id"] as? Int).map(String.init) ?? ""
            entry["vod_name"] = decodeHtmlEntities(item["title"] as? String ?? "")
            entry["vod_pic"] = widgetCover(item)
            let rawRemarks = (item["durationText"] as? String) ?? (item["releaseDate"] as? String) ?? ""
            entry["vod_remarks"] = decodeHtmlEntities(rawRemarks)
            return entry
        }
        guard let data = try? JSONSerialization.data(withJSONObject: ["list": mapped]) else {
            return nil
        }
        return try? JSONDecoder().decode(MaccmsListResponse.self, from: data)
    }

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

    private func widgetDetailJSON(_ json: String, id: String) -> MaccmsDetailResponse? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else {
            return nil
        }
        if object["__missing"] as? Bool == true {
            error = "该站源为数据型模块（仅浏览榜单，无详情/播放链路）"
            return nil
        }
        if let detailError = object["error"] as? String, !detailError.isEmpty {
            error = "详情拉取失败：\(detailError)"
            return nil
        }
        var playURL = ""
        if let streams = object["streams"] as? [[String: Any]], !streams.isEmpty {
            playURL = streams.compactMap { stream in
                let streamURL = stream["url"] as? String ?? ""
                guard !streamURL.isEmpty else { return nil }
                let name = (stream["name"] as? String) ?? (stream["quality"] as? String) ?? "线路"
                return name + "$" + streamURL
            }.joined(separator: "#")
        }
        if playURL.isEmpty, let videoURL = object["videoUrl"] as? String, !videoURL.isEmpty {
            playURL = "HD$" + videoURL
        }
        let mapped: [String: Any] = ["list": [[
            "vod_id": id,
            "vod_name": decodeHtmlEntities(object["title"] as? String ?? ""),
            "vod_content": decodeHtmlEntities(object["description"] as? String ?? ""),
            "vod_play_from": "线路",
            "vod_play_url": playURL,
            "vod_pic": object["coverUrl"] as? String ?? "",
        ]]]
        guard let data = try? JSONSerialization.data(withJSONObject: mapped) else { return nil }
        return try? JSONDecoder().decode(MaccmsDetailResponse.self, from: data)
    }
}

/// 站源选择卡片行（带 hover 反馈）
private struct SitePickerRow: View {
    let candidate: TvBoxSite
    let subtitle: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                SiteIconView(site: candidate)
                VStack(alignment: .leading, spacing: 2) {
                    Text(candidate.name).font(.body.weight(.medium))
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(hovered ? BENTVTheme.accent : .secondary)
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(hovered ? BENTVTheme.cardHoverSurface : BENTVTheme.cardSurface)
            )
            .animation(.easeOut(duration: 0.14), value: hovered)
        }
        .buttonStyle(.plain)
        .onHover { hovering in hovered = hovering }
    }
}

private struct VodFilterOption: Identifiable, Hashable {
    let title: String
    let value: String
    var id: String { value }
}

private struct VodFilterGroup: Identifiable, Hashable {
    let name: String
    let title: String
    let defaultValue: String
    let options: [VodFilterOption]
    var id: String { name }
}

private struct VodCategoryItem: Identifiable, Hashable {
    let id: String
    let name: String
    let filters: [VodFilterGroup]
}

/// Widget 详情缓存盒：(siteAPI, vodID) → (原始 JSON, 过期时间)。
private final class DetailCacheBox {
    var entries: [String: (json: String, expires: Date)] = [:]
    var ttl: TimeInterval = 300
}

/// 海报卡（Infuse §6.3：严格 2:3 圆角海报 + 右下备注角标 + 右上收藏徽标 + hover 微放大与阴影）
struct VodCard: View {
    let item: MaccmsListResponse.Item
    var isFavorited: Bool = false
    var onToggleFavorite: (() -> Void)? = nil
    let onTap: () -> Void

    @State private var hovered = false

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 6) {
                Color.clear
                    .aspectRatio(2.0 / 3.0, contentMode: .fit)
                    .overlay {
                        CachedThumbView(url: item.picURL)
                    }
                    .overlay {
                        // 悬停液态玻璃播放圆钮
                        Image(systemName: "play.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(.white)
                            .offset(x: 1.5)
                            .frame(width: 44, height: 44)
                            .bentvLiquidGlass(in: Circle(), interactive: true)
                            .opacity(hovered ? 1 : 0)
                            .scaleEffect(hovered ? 1 : 0.85)
                            .animation(.easeOut(duration: 0.16), value: hovered)
                    }
                    .overlay {
                        // 顶部收藏角标 + 底部备注胶囊
                        VStack {
                            HStack {
                                Spacer()
                                if isFavorited {
                                    Image(systemName: "heart.fill")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.white)
                                        .padding(5)
                                        .background(BENTVTheme.accent.opacity(0.92), in: Circle())
                                        .padding(6)
                                }
                            }
                            Spacer()
                            if let remarks = item.vod_remarks, !remarks.isEmpty {
                                HStack {
                                    Spacer()
                                    Text(remarks)
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2.5)
                                        .background(.black.opacity(0.65),
                                                    in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                                        .padding(6)
                                }
                            }
                        }
                    }
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .shadow(color: .black.opacity(hovered ? 0.28 : 0.09),
                            radius: hovered ? 10 : 4,
                            y: hovered ? 5 : 2)
                    .scaleEffect(hovered ? 1.03 : 1.0)
                    .animation(.easeOut(duration: 0.16), value: hovered)

                Text(item.vod_name)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in hovered = hovering }
        .contextMenu {
            Button("查看详情", action: onTap)
            if let onToggleFavorite {
                Button(action: onToggleFavorite) {
                    Label(isFavorited ? "取消收藏" : "收藏",
                          systemImage: isFavorited ? "heart.slash" : "heart")
                }
            }
        }
    }
}

/// Infuse §6.4 详情 sheet：全幅模糊剧照 Hero 头部 + 主播放胶囊钮 + 圆形毛玻璃收藏钮 + 线路分段切换
struct VodDetailView: View {
    let detail: VodDetailModel
    var siteAPI: String = ""
    var siteName: String = ""
    var onSelectActor: ((VodActor) -> Void)? = nil
    let onPlay: (VodEpisode) -> Void

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var favorites: [VodFavorite]
    @State private var selectedSourceIndex = 0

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

    private var activeGroup: EpisodeGroup? {
        guard groupedEpisodes.indices.contains(selectedSourceIndex) else {
            return groupedEpisodes.first
        }
        return groupedEpisodes[selectedSourceIndex]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                heroHeader

                VStack(alignment: .leading, spacing: 18) {
                    if !detail.summary.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("简介")
                                .font(.subheadline.bold())
                                .foregroundStyle(.secondary)
                            Text(detail.summary)
                                .font(.callout)
                                .foregroundStyle(.primary.opacity(0.85))
                                .lineSpacing(3)
                        }
                    }

                    if !detail.actors.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("演员 / 频道")
                                .font(.subheadline.bold())
                                .foregroundStyle(.secondary)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(detail.actors) { actor in
                                        Button {
                                            dismiss()
                                            onSelectActor?(actor)
                                        } label: {
                                            HStack(spacing: 5) {
                                                Image(systemName: actor.kind == "channel" ? "tv" : "person.fill")
                                                    .font(.system(size: 11))
                                                    .foregroundStyle(BENTVTheme.accent)
                                                Text(actor.name)
                                                    .font(.system(size: 12, weight: .medium))
                                                    .foregroundStyle(.primary)
                                            }
                                            .padding(.horizontal, 11)
                                            .padding(.vertical, 5)
                                            .background(
                                                Capsule().fill(BENTVTheme.cardSurface)
                                            )
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }

                    if !groupedEpisodes.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(spacing: 8) {
                                Text("选集播放")
                                    .font(.headline)
                                if let count = activeGroup?.episodes.count {
                                    Text("\(count) 集")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                            }

                            // 多线路时使用分段胶囊切换，避免长列表堆叠
                            if groupedEpisodes.count > 1 {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 8) {
                                        ForEach(Array(groupedEpisodes.enumerated()), id: \.offset) { index, group in
                                            let isSelected = index == selectedSourceIndex
                                            Button {
                                                selectedSourceIndex = index
                                            } label: {
                                                Text("\(group.source) (\(group.episodes.count))")
                                                    .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                                                    .padding(.horizontal, 12)
                                                    .padding(.vertical, 5)
                                                    .background(
                                                        Capsule().fill(isSelected ? BENTVTheme.accent : BENTVTheme.cardSurface)
                                                    )
                                                    .foregroundStyle(isSelected ? Color.white : Color.primary)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                            } else if let onlySource = groupedEpisodes.first?.source, !onlySource.isEmpty {
                                Text(onlySource)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }

                            if let episodes = activeGroup?.episodes {
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 110, maximum: 150), spacing: 8)],
                                          spacing: 8) {
                                    ForEach(episodes) { episode in
                                        EpisodeChipButton(title: episode.episodeName) {
                                            onPlay(episode)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(20)
            }
        }
        .overlay(alignment: .topTrailing) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .bentvLiquidGlass(in: Circle(), interactive: true)
            }
            .buttonStyle(.plain)
            .keyboardShortcut("w", modifiers: .command)
            .padding(14)
            .help("关闭（⌘W / Esc）")
            .background {
                Button("") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .opacity(0)
                    .accessibilityHidden(true)
            }
        }
    }

    private var heroHeader: some View {
        ZStack(alignment: .bottomLeading) {
            // 模糊海报背景 + 暗化渐变（Color.clear 锁容器边界，防横图撑破）
            Color.clear
                .frame(height: 220)
                .frame(maxWidth: .infinity)
                .overlay {
                    CachedThumbView(url: detail.picURL)
                        .blur(radius: 26)
                        .scaleEffect(1.15)
                }
                .overlay(
                    LinearGradient(
                        colors: [
                            Color.black.opacity(0.35),
                            Color.black.opacity(0.72),
                            Color(nsColor: .windowBackgroundColor)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .clipped()

            HStack(alignment: .bottom, spacing: 18) {
                Color.clear
                    .frame(width: 112, height: 168)
                    .overlay {
                        CachedThumbView(url: detail.picURL)
                    }
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .shadow(color: .black.opacity(0.35), radius: 12, y: 6)

                VStack(alignment: .leading, spacing: 8) {
                    Text(detail.name)
                        .font(.title2.bold())
                        .foregroundStyle(.white)
                        .lineLimit(2)

                    if let subtitle = detail.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.callout)
                            .foregroundStyle(.white.opacity(0.8))
                            .lineLimit(1)
                    }

                    HStack(spacing: 8) {
                        if let year = detail.year, !year.isEmpty {
                            metaBadge(year)
                        }
                        if let tag = detail.tag, !tag.isEmpty {
                            metaBadge(tag)
                        }
                        if !siteName.isEmpty {
                            metaBadge(siteName)
                        }
                    }

                    HStack(spacing: 10) {
                        if let firstEpisode = activeGroup?.episodes.first {
                            Button {
                                onPlay(firstEpisode)
                            } label: {
                                Label("立即播放", systemImage: "play.fill")
                                    .font(.callout.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 20)
                                    .padding(.vertical, 8)
                                    .background(BENTVTheme.accentGradient, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }

                        Button {
                            toggleFavorite()
                        } label: {
                            Image(systemName: favorite == nil ? "heart" : "heart.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(favorite == nil ? .white : BENTVTheme.accent)
                                .frame(width: 36, height: 36)
                                .bentvLiquidGlass(in: Circle(), interactive: true)
                        }
                        .buttonStyle(.plain)
                        .help(favorite == nil ? "收藏" : "取消收藏")
                    }
                    .padding(.top, 4)
                }
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
        }
    }

    private func metaBadge(_ text: String) -> some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .foregroundStyle(.white.opacity(0.9))
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Color.white.opacity(0.16), in: Capsule())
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

/// 剧集按钮（带 hover 高亮反馈）
private struct EpisodeChipButton: View {
    let title: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.medium))
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 8)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(hovered ? BENTVTheme.accent : BENTVTheme.accent.opacity(0.14))
                )
                .foregroundStyle(hovered ? Color.white : Color.primary)
                .animation(.easeOut(duration: 0.12), value: hovered)
        }
        .buttonStyle(.plain)
        .onHover { hovering in hovered = hovering }
    }
}
