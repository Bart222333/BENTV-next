import SwiftUI
import SwiftData
import BTCore
import BTUI
import BTvod

/// TVBox 站源管理（M6）：配置列表（URL/文件导入）+ 站点明细 + 删除。
/// 配置 JSON 方言：FongMi/CatVod `sites[]`（key/name/type/api/ext + homePage 系别名）。
struct TvBoxConfigManageView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \TvBoxConfig.title) private var configs: [TvBoxConfig]

    @State private var configURL = ""
    @State private var moduleURL = ""
    @State private var busy = false
    @State private var error: String?
    @State private var infoMessage: String?

    var body: some View {
        VStack(spacing: 14) {
            Text("TVBox 站源管理").font(.title3.bold())

            Form {
                Section("导入配置") {
                    HStack {
                        TextField("JSON 订阅地址", text: $configURL,
                                  prompt: Text("https://…/tvbox.json"))
                        Button("导入") {
                            Task { await importRemote() }
                        }
                        .disabled(busy || configURL.trimmingCharacters(in: .whitespaces).isEmpty)
                        Button("文件…") { pickConfigFile() }
                    }
                }
                Section("Rex 模块（Widget 协议）") {
                    HStack {
                        Button("Rex TMDB 影视数据") {
                            importRex(named: "rex-tmdb", title: "Rex TMDB")
                        }
                        Button("动漫放送数据") {
                            importRex(named: "rex-bangumi", title: "动漫放送数据")
                        }
                    }
                    HStack {
                        TextField("模块 URL（https://…/xxx.js）", text: $moduleURL)
                        Button("导入") {
                            Task { await importModuleURL() }
                        }
                        .disabled(busy || moduleURL.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    Text("内置官方模块一键入站源；也可粘贴任意 Rex/Widget 模块或 drpy spider 的 URL 导入。Rex TMDB 需在「设置→高级」填 TMDB API Key；动漫放送表无需 Key。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)

            if let error {
                Text(error).font(.callout).foregroundStyle(.red)
            }
            if let infoMessage {
                Text(infoMessage).font(.callout).foregroundStyle(BENTVTheme.accent)
            }

            List {
                ForEach(configs) { config in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(config.title).font(.body)
                            Text("\(config.sites.count) 站")
                                .font(.caption2)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(BENTVTheme.accent.opacity(0.16)))
                                .foregroundStyle(BENTVTheme.accent)
                        }
                        Text(config.sourceURL ?? config.sourcePath ?? "")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        ForEach(config.sites.sorted(by: { $0.sortOrder < $1.sortOrder })) { site in
                            HStack(spacing: 6) {
                                Text("type=\(site.type)")
                                    .font(.system(size: 9, design: .monospaced))
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1)
                                    .background(
                                        Capsule().fill(Color.secondary.opacity(0.15))
                                    )
                                Text(site.name).font(.caption).lineLimit(1)
                                Text(site.api).font(.caption2).foregroundStyle(.secondary)
                                    .lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Button(role: .destructive) {
                                    context.delete(site)
                                    try? context.save()
                                } label: {
                                    Image(systemName: "xmark.circle")
                                        .font(.caption)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                    .contextMenu {
                        Button("删除配置", role: .destructive) {
                            context.delete(config)
                            try? context.save()
                        }
                    }
                }
            }
            .overlay {
                if configs.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "square.grid.2x2")
                            .font(.system(size: 32, weight: .light))
                            .foregroundStyle(BENTVTheme.accent)
                        Text("还没有 TVBox 配置").font(.headline)
                        Text("导入 FongMi/CatVod 系 JSON 配置地址或文件")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(20)
        .frame(width: 640, height: 520)
    }

    /// NSOpenPanel 模态选配置文件
    private func pickConfigFile() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await importFile(url) }
    }

    /// Rex 官方模块一键入站源：内置资源 → App Support/Rex → 单站点配置
    ///（Widget 协议由 VodView 按 WidgetMetadata 自动识别）
    private func importRex(named: String, title: String) {
        do {
            let path = try BTResources.installRexModule(named: named)
            let duplicated = configs.contains { config in
                config.sites.contains { $0.api == path }
            }
            if duplicated {
                error = "「\(title)」已导入"
                return
            }
            try SubscriptionService.addSpiderSource(title: title, path: path, url: nil,
                                                    into: context)
        } catch {
            self.error = String(describing: error)
        }
    }

    /// 自定义模块 URL 导入：下载 .js/.py → App Support/Rex/ → 单站点配置
    ///（Widget/drp py 协议由 VodView 按内容与后缀自动识别）
    private func importModuleURL() async {
        busy = true
        error = nil
        defer { busy = false }
        let normalized = SubscriptionService.normalizeAddress(moduleURL)
        do {
            guard let url = URL(string: normalized) else {
                throw SubscriptionService.ServiceError.invalidAddress(normalized)
            }
            let (data, response) = try await URLSession.shared.data(from: url)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw SubscriptionService.ServiceError.downloadFailed(
                    "服务器返回 HTTP \(http.statusCode)（地址有误或服务宕机）")
            }
            guard !data.isEmpty else {
                throw SubscriptionService.ServiceError.downloadFailed("下载内容为空")
            }
            let directory = BTPaths.appSupport.appendingPathComponent("Rex", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var filename = (normalized as NSString).lastPathComponent
            if filename.isEmpty {
                filename = "module-\(Int(Date().timeIntervalSince1970)).js"
            }
            let destination = directory.appendingPathComponent(filename)
            try data.write(to: destination)
            let duplicated = configs.contains { config in
                config.sites.contains { $0.api == destination.path }
            }
            if duplicated {
                error = "「\(filename)」已导入"
                return
            }
            let title = (filename as NSString).deletingPathExtension
            try SubscriptionService.addSpiderSource(title: title.isEmpty ? filename : title,
                                                    path: destination.path, url: nil,
                                                    into: context)
            moduleURL = ""
        } catch {
            self.error = String(describing: error)
        }
    }

    private func importRemote() async {
        busy = true
        error = nil
        infoMessage = nil
        defer { busy = false }
        let normalized = SubscriptionService.normalizeAddress(configURL)
        do {
            guard let url = URL(string: normalized) else {
                throw SubscriptionService.ServiceError.invalidAddress(normalized)
            }
            let (data, response) = try await URLSession.shared.data(from: url)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw SubscriptionService.ServiceError.downloadFailed(
                    "服务器返回 HTTP \(http.statusCode)（服务可能宕机或地址有误）")
            }
            guard !data.isEmpty else {
                throw SubscriptionService.ServiceError.downloadFailed("下载内容为空（服务器回了空 body）")
            }
            let decrypted = try TvBoxConfigDecrypt.decryptIfEncrypted(data)
            // m3u/txt 订阅智能分流进站源管理（免猜入口）
            let head = String(decoding: decrypted.prefix(4096), as: UTF8.self)
            if head.contains("#EXTINF") || head.contains("#EXTM3U") {
                let dest = FileManager.default.temporaryDirectory
                    .appendingPathComponent("bentv-sub-\(Int(Date().timeIntervalSince1970)).m3u")
                try decrypted.write(to: dest)
                _ = try SubscriptionService.addFile(
                    title: url.host() ?? "订阅", path: dest.path, into: context)
                configURL = ""
                infoMessage = "已按 m3u/txt 导入为订阅——到「订阅管理 → 订阅」查看"
                return
            }
            _ = try persist(data: decrypted, sourceURL: normalized, title: nil)
            configURL = ""
        } catch let decoding as DecodingError {
            self.error = "不是合法 TVBox JSON 配置（\(decoding.localizedDescription)）——"
                + "m3u/txt 订阅请确认地址内容；JS/Python spider 走下方模块导入"
        } catch {
            self.error = (error as? ServiceErrorDescription)?.description
                ?? String(describing: error)
        }
    }

    private func importFile(_ url: URL) async {
        busy = true
        error = nil
        defer { busy = false }
        do {
            let data = try TvBoxConfigDecrypt.decryptIfEncrypted(Data(contentsOf: url))
            _ = try persist(
                data: data,
                sourceURL: nil,
                sourcePath: url.path,
                title: url.deletingPathExtension().lastPathComponent
            )
        } catch {
            self.error = String(describing: error)
        }
    }

    @discardableResult
    private func persist(data: Data, sourceURL: String? = nil,
                         sourcePath: String? = nil, title: String? = nil) throws -> TvBoxConfig {
        let dto = try JSONDecoder().decode(TvBoxConfigDTO.self, from: data)
        let config = TvBoxConfig()
        config.title = title ?? (sourceURL ?? sourcePath ?? "TVBox").components(separatedBy: "/").last ?? "TVBox"
        config.sourceURL = sourceURL
        config.sourcePath = sourcePath
        context.insert(config)
        for (index, dtoSite) in dto.sites.enumerated() {
            let site = TvBoxSite()
            site.key = dtoSite.key
            site.name = dtoSite.name.isEmpty ? dtoSite.key : dtoSite.name
            site.type = dtoSite.type ?? 3
            site.api = dtoSite.api ?? ""
            site.ext = serializeExt(dtoSite.ext)
            site.homePageURL = dtoSite.homePageURL
            site.sortOrder = index
            site.config = config
            context.insert(site)
        }
        try context.save()
        return config
    }

    private func serializeExt(_ value: JSONValue?) -> String? {
        guard let value else { return nil }
        switch value {
        case .string(let text): return text
        case .number(let number): return String(number)
        case .bool(let flag): return String(flag)
        case .null: return nil
        case .object(let dict):
            return dict.map { "\($0.key)=\(String(describing: $0.value))" }.joined(separator: ";")
        case .array(let list):
            return list.enumerated()
                .map { "\($0.offset)=\(String(describing: $0.element))" }
                .joined(separator: ";")
        }
    }
}
