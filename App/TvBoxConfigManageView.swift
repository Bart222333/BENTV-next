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
    @State private var busy = false
    @State private var error: String?
    @State private var showFileImporter = false
    @State private var importedFileURL: URL?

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
                        Button("文件…") { showFileImporter = true }
                    }
                }
            }
            .formStyle(.grouped)

            if let error {
                Text(error).font(.callout).foregroundStyle(.red)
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
        .fileImporter(isPresented: $showFileImporter,
                      allowedContentTypes: [.json, .plainText, .item]) { result in
            if case .success(let url) = result {
                importedFileURL = url
                Task { await importFile(url) }
            }
        }
    }

    private func importRemote() async {
        busy = true
        error = nil
        defer { busy = false }
        let normalized = SubscriptionService.normalizeAddress(configURL)
        do {
            let (data, _) = try await URLSession.shared.data(from: URL(string: normalized)!)
            _ = try persist(data: try TvBoxConfigDecrypt.decryptIfEncrypted(data),
                            sourceURL: normalized, title: nil)
        } catch {
            self.error = String(describing: error)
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
