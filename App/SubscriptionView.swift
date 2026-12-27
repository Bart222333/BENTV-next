import SwiftUI
import SwiftData
import BTCore
import BTUI

/// 订阅管理（P0-1）：订阅 + 站源两个分节列表（.js/.py 导入进站源，此处统一可见）
struct SubscriptionView: View {
    /// 侧边栏二级菜单：订阅 / 站源 两个独立面板
    enum Pane { case subscriptions, sources }
    var mode: Pane = .subscriptions

    @Environment(\.modelContext) private var context
    @Query(sort: \Subscription.title) private var subscriptions: [Subscription]
    @Query(sort: \TvBoxConfig.title) private var tvBoxConfigs: [TvBoxConfig]
    @State private var showAdd = false
    @State private var showManage = false
    @State private var editingConfig: TvBoxConfig?
    @State private var editingSub: Subscription?
    @State private var migrating = false
    @State private var migrationResult: String?
    @State private var migrationError: String?
    @State private var infoAlert: String?

    var body: some View {
        List {
            if mode == .subscriptions {
                Section("订阅（m3u / 文件频道列表）") {
                    ForEach(subscriptions) { sub in
                        SubscriptionRow(sub: sub, onEdit: { editingSub = sub })
                    }
                }
            } else {
                Section("站源（TVBox / JS / Python spider）") {
                    ForEach(tvBoxConfigs) { config in
                        TvBoxConfigRow(config: config, onEdit: { editingConfig = config })
                    }
                    if tvBoxConfigs.isEmpty {
                        Text("暂无站源——添加 .js/.py 文件或 TVBox JSON 配置后会出现在这里")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .listStyle(.inset)
        .navigationTitle(mode == .subscriptions ? "订阅管理" : "站源")
        .toolbar {
            if mode == .subscriptions {
                ToolbarItem {
                    Button {
                        migrating = true
                        Task {
                            defer { migrating = false }
                            do {
                                migrationResult = "迁移完成：\(try LegacyMigration.importLegacy(into: context)) 个频道"
                            } catch {
                                migrationError = String(describing: error)
                            }
                        }
                    } label: {
                        if migrating {
                            ProgressView().controlSize(.small)
                        } else {
                            Label("旧版迁移", systemImage: "clock.arrow.circlepath")
                        }
                    }
                    .disabled(migrating)
                    .help("从旧版 BENTV 库导入有效频道（Tools/old-db-channels-valid.json）")
                }
                ToolbarItem {
                    Button {
                        showAdd = true
                    } label: {
                        Label("添加订阅", systemImage: "plus")
                    }
                }
            } else {
                ToolbarItem {
                    Button {
                        showManage = true
                    } label: {
                        Label("站源管理…", systemImage: "slider.horizontal.3")
                    }
                }
            }
        }
        .sheet(isPresented: $showAdd) {
            AddSubscriptionView(onImported: { message in
                infoAlert = message
            })
        }
        .sheet(isPresented: $showManage) {
            TvBoxConfigManageView()
        }
        .sheet(item: $editingSub) { sub in
            EditSubscriptionView(sub: sub)
        }
        .sheet(item: $editingConfig) { config in
            EditSiteSourceView(config: config)
        }
        .alert("导入结果", isPresented: .init(
            get: { infoAlert != nil },
            set: { if !$0 { infoAlert = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(infoAlert ?? "")
        }
        .alert("旧版迁移", isPresented: .init(
            get: { migrationResult != nil || migrationError != nil },
            set: { if !$0 { migrationResult = nil; migrationError = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(migrationResult ?? migrationError ?? "")
        }
        .overlay {
            if (mode == .subscriptions && subscriptions.isEmpty)
                || (mode == .sources && tvBoxConfigs.isEmpty) {
                VStack(spacing: 10) {
                    Image(systemName: mode == .subscriptions ? "square.grid.2x2" : "play.rectangle")
                        .font(.system(size: 40, weight: .light))
                        .foregroundStyle(BENTVTheme.accent)
                    Text(mode == .subscriptions ? "还没有订阅" : "还没有站源").font(.title2)
                    Text(mode == .subscriptions
                         ? "添加 m3u 订阅、.js/.py 站源或单频道即可开始"
                         : "站源管理里导入 .js/.py 文件或 TVBox JSON 配置")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// 站源行：与订阅行同风格（用户定 2026-12-27 深夜——控件贴近标题、
/// 摘要 chevron 收起；此前控件甩最右/摘要常展为遗留②）
struct TvBoxConfigRow: View {
    @Environment(\.modelContext) private var context
    let config: TvBoxConfig
    var onEdit: (() -> Void)? = nil
    /// 摘要行默认收起（订阅行同款）
    @State private var expanded = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "play.rectangle")
                .foregroundStyle(BENTVTheme.accent)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(config.title).font(.body).lineLimit(1)
                    Text("站源 · \(config.sites.count) 站")
                        .font(.caption2)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(BENTVTheme.accent.opacity(0.18)))
                        .foregroundStyle(BENTVTheme.accent)
                    Button {
                        expanded.toggle()
                    } label: {
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(expanded ? "收起摘要" : "展开摘要")
                }
                if expanded {
                    Text(config.sourceURL ?? config.sourcePath ?? "")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            // 动作/开关贴近标题（订阅行同款，无大 Spacer 间隙）
            HStack(spacing: 6) {
                Text("启用").font(.caption2).foregroundStyle(.secondary)
                Toggle("", isOn: Binding(
                    get: { config.enabled },
                    set: { config.enabled = $0; try? context.save() }
                ))
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
                if let onEdit {
                    Button {
                        onEdit()
                    } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: 14, weight: .medium))
                    }
                    .buttonStyle(.plain)
                    .help("编辑（名称/站点/启用）")
                }
                Button(role: .destructive) {
                    context.delete(config)
                    try? context.save()
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 14, weight: .medium))
                }
                .buttonStyle(.plain)
                .help("删除（站点级联删除）")
            }
        }
        .padding(.vertical, 4)
    }
}

/// 站源编辑 sheet：配置改名 + 每站点 名称/地址/启用/删除（就地写模型）
struct EditSiteSourceView: View {
    @Environment(\.dismiss) private var dismiss
    let config: TvBoxConfig
    @State private var title: String

    init(config: TvBoxConfig) {
        self.config = config
        _title = State(initialValue: config.title)
    }

    var body: some View {
        VStack(spacing: 12) {
            Text("编辑站源").font(.title3.bold())
                .frame(maxWidth: .infinity, alignment: .center)
            TextField("站源名称", text: $title)
                .textFieldStyle(.roundedBorder)
            List {
                ForEach(config.sites.sorted(by: { $0.sortOrder < $1.sortOrder })) { site in
                    VStack(alignment: .leading, spacing: 6) {
                        TextField("站点名称", text: Binding(
                            get: { site.name },
                            set: { site.name = $0 }
                        ))
                        TextField("api 地址", text: Binding(
                            get: { site.api },
                            set: { site.api = $0 }
                        ))
                        HStack {
                            Toggle("启用", isOn: Binding(
                                get: { site.enabled },
                                set: { site.enabled = $0 }
                            ))
                            Spacer()
                            Button(role: .destructive) {
                                config.modelContext?.delete(site)
                                try? config.modelContext?.save()
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.plain)
                            .help("删除该站点")
                        }
                        .font(.caption)
                    }
                    .padding(.vertical, 4)
                }
            }
            HStack {
                Spacer()
                Button("完成") {
                    config.title = title
                    // 单站源配置：改名同步站点名（侧边栏点播子项显示站点名，
                    // 不同步则改名后侧边栏仍是旧名——用户实测反馈）
                    if config.sites.count == 1 {
                        config.sites.first?.name = title
                    }
                    try? config.modelContext?.save()
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 540, height: 500)
    }
}

struct SubscriptionRow: View {
    @Environment(\.modelContext) private var context
    let sub: Subscription
    var onEdit: (() -> Void)? = nil
    /// 摘要行默认收起（用户定 2026-12-27：不显示全；chevron 展开）
    @State private var expanded = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: sub.kind.icon)
                .foregroundStyle(BENTVTheme.accent)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(sub.title).font(.body).lineLimit(1)
                    if sub.isSelected {
                        Text("使用中")
                            .font(.caption2)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(BENTVTheme.accent.opacity(0.18)))
                            .foregroundStyle(BENTVTheme.accent)
                    }
                    if !sub.enabled {
                        Text("已停用")
                            .font(.caption2)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.secondary.opacity(0.15)))
                            .foregroundStyle(.secondary)
                    }
                    Button {
                        expanded.toggle()
                    } label: {
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(expanded ? "收起摘要" : "展开摘要")
                }
                if expanded {
                    Text(sub.summaryLine)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            // 动作/开关贴近标题（无大 Spacer 间隙，用户定 2026-12-27）
            HStack(spacing: 6) {
                Text("启用").font(.caption2).foregroundStyle(.secondary)
                Toggle("", isOn: Binding(
                    get: { sub.enabled },
                    set: { sub.enabled = $0; try? context.save() }
                ))
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
                Text("刷新").font(.caption2).foregroundStyle(.secondary)
                Toggle("", isOn: Binding(
                    get: { sub.autoRefresh },
                    set: { sub.autoRefresh = $0; try? context.save() }
                ))
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
                .help("仅远端订阅有效")
                if !sub.isSelected {
                    Button("使用") {
                        try? SubscriptionService.select(sub, in: context)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                if let onEdit {
                    Button {
                        onEdit()
                    } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: 14, weight: .medium))
                    }
                    .buttonStyle(.plain)
                    .help("编辑（名称/地址/凭据/User-Agent）")
                }
                Button(role: .destructive) {
                    try? SubscriptionService.remove(sub, from: context)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 14, weight: .medium))
                }
                .buttonStyle(.plain)
                .help("删除（频道级联删除）")
            }
        }
        .padding(.vertical, 4)
    }
}

/// 添加订阅：URL / 本地文件 / 单频道 三模式。
/// .js/.py 自动分流进站源；导入完成后经 onImported 回调告知去向。
struct AddSubscriptionView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    var onImported: ((String) -> Void)? = nil

    enum Mode: String, CaseIterable, Identifiable {
        case remoteURL = "URL"
        case localFile = "文件"
        case singleChannel = "单频道"
        var id: String { rawValue }
    }

    @State private var mode: Mode = .remoteURL
    @State private var title = ""
    @State private var remoteURL = ""
    @State private var username = ""
    @State private var password = ""
    @State private var userAgent = ""
    @State private var filePath: String?
    @State private var singleName = ""
    @State private var singleURL = ""
    @State private var singleGroup = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        VStack(spacing: 16) {
            Text("添加订阅").font(.title3.bold())
            Picker("", selection: $mode) {
                ForEach(Mode.allCases) { m in
                    Text(m.rawValue).tag(m)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Form {
                TextField("名称（可选，留空自动取）", text: $title)

                switch mode {
                case .remoteURL:
                    TextField("订阅地址（m3u/m3u8）", text: $remoteURL, prompt: Text("http://…/playlist.m3u8"))
                    HStack {
                        TextField("用户名（可选）", text: $username)
                        SecureField("密码（可选）", text: $password)
                    }
                    TextField("User-Agent（可选，部分站源校验客户端）", text: $userAgent)
                case .localFile:
                    HStack {
                        Text(filePath.map { ($0 as NSString).lastPathComponent } ?? "未选择文件")
                            .foregroundStyle(filePath == nil ? .secondary : .primary)
                            .lineLimit(1)
                        Spacer()
                        Button("选择…") { pickFile() }
                    }
                    if filePath == nil {
                        Text("先点「选择…」挑一个文件（.m3u/.txt 进订阅，.js/.py 进站源），再点添加")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                case .singleChannel:
                    TextField("频道名称（可选）", text: $singleName)
                    TextField("频道地址", text: $singleURL, prompt: Text("http://…"))
                    TextField("分组（可选）", text: $singleGroup)
                }
            }
            .formStyle(.grouped)

            if let error {
                Text(error)
                    .font(.callout)
                    .foregroundStyle(.red)
            }

            HStack {
                Button("取消") { dismiss() }
                Spacer()
                Button {
                    submit()
                } label: {
                    if busy { ProgressView().controlSize(.small) } else { Text("添加") }
                }
                .buttonStyle(.borderedProminent)
                .disabled(busy || !canSubmit)
            }
        }
        .padding(20)
        .frame(width: 480)
    }

    /// NSOpenPanel 模态选文件（.fileImporter 在 sheet 内偶发静默失灵，弃用）
    private func pickFile() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        filePath = url.path
        if title.isEmpty {
            title = url.deletingPathExtension().lastPathComponent
        }
    }

    private var canSubmit: Bool {
        switch mode {
        case .remoteURL: return !remoteURL.trimmingCharacters(in: .whitespaces).isEmpty
        case .localFile: return filePath != nil
        case .singleChannel: return !singleURL.trimmingCharacters(in: .whitespaces).isEmpty
        }
    }

    private func submit() {
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                switch mode {
                case .remoteURL:
                    let normalized = SubscriptionService.normalizeAddress(remoteURL)
                    if SubscriptionService.spiderFileKind(pathOrURL: normalized) {
                        _ = try SubscriptionService.addSpiderSource(title: title, path: nil,
                                                                    url: normalized, into: context)
                        onImported?("已导入为站源：到「点播」→ 站点菜单选择浏览")
                    } else {
                        let ua = userAgent.trimmingCharacters(in: .whitespaces)
                        let headers: [String: String] = ua.isEmpty ? [:] : ["User-Agent": ua]
                        switch try await SubscriptionService.importRemoteSmart(
                            title: title, urlString: remoteURL,
                            username: username.isEmpty ? nil : username,
                            password: password.isEmpty ? nil : password,
                            headers: headers,
                            into: context) {
                        case .subscription:
                            onImported?("已导入为订阅：到「直播」查看频道")
                        case .tvBoxConfig:
                            onImported?("已导入为站源（TVBox 配置）：到「点播」→ 站点菜单选择浏览")
                        }
                    }
                case .localFile:
                    if let filePath {
                        let lower = filePath.lowercased()
                        if SubscriptionService.spiderFileKind(pathOrURL: filePath) {
                            _ = try SubscriptionService.addSpiderSource(title: title, path: filePath,
                                                                        url: nil, into: context)
                            onImported?("已导入为站源：到「点播」→ 站点菜单选择浏览")
                        } else if lower.hasSuffix(".json") {
                            _ = try SubscriptionService.importLocalConfigFile(
                                title: title, path: filePath, into: context)
                            onImported?("已导入为站源（TVBox 配置）：到「点播」→ 站点菜单选择浏览")
                        } else {
                            _ = try SubscriptionService.addFile(title: title, path: filePath, into: context)
                            onImported?("已导入为订阅：到「直播」查看频道")
                        }
                    }
                case .singleChannel:
                    _ = try SubscriptionService.addSingleChannel(
                        name: singleName, url: singleURL,
                        group: singleGroup.isEmpty ? nil : singleGroup,
                        into: context)
                    onImported?("已添加单频道：到「直播」查看")
                }
                dismiss()
            } catch {
                self.error = (error as? ServiceErrorDescription)?.description ?? String(describing: error)
            }
        }
    }
}

/// 订阅编辑：名称/地址/凭据/User-Agent 写回模型。
/// 「保存并重拉」= 写回后经 SubscriptionService.refresh 按新凭据重取频道
///（重拉会重建频道实体，收藏/最近播放由 apply 按 URL 保留）。
struct EditSubscriptionView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let sub: Subscription

    @State private var title: String
    @State private var remoteURL: String
    @State private var username: String
    @State private var password: String
    @State private var userAgent: String
    @State private var busy = false
    @State private var error: String?

    init(sub: Subscription) {
        self.sub = sub
        _title = State(initialValue: sub.title)
        _remoteURL = State(initialValue: sub.remoteURL ?? sub.remoteURLs.first ?? "")
        _username = State(initialValue: sub.username ?? "")
        _password = State(initialValue: sub.password ?? "")
        _userAgent = State(initialValue: sub.httpHeaders["User-Agent"] ?? "")
    }

    var body: some View {
        VStack(spacing: 16) {
            Text("编辑订阅").font(.title3.bold())
            Form {
                TextField("名称", text: $title)
                TextField("订阅地址", text: $remoteURL)
                HStack {
                    TextField("用户名（可选）", text: $username)
                    SecureField("密码（可选）", text: $password)
                }
                TextField("User-Agent（可选）", text: $userAgent)
                if sub.kind == .localFile {
                    Text("本地文件订阅：仅名称可改；地址/凭据不适用")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)

            if let error {
                Text(error).font(.callout).foregroundStyle(.red)
            }

            HStack {
                Button("取消") { dismiss() }
                Spacer()
                Button("保存") { save(refetch: false) }
                    .disabled(busy)
                Button("保存并重拉") { save(refetch: true) }
                    .buttonStyle(.borderedProminent)
                    .disabled(busy)
            }
        }
        .padding(20)
        .frame(width: 480)
    }

    private func save(refetch: Bool) {
        busy = true
        error = nil
        Task {
            defer { busy = false }
            let trimmedURL = remoteURL.trimmingCharacters(in: .whitespaces)
            let ua = userAgent.trimmingCharacters(in: .whitespaces)
            if !title.trimmingCharacters(in: .whitespaces).isEmpty {
                sub.title = title.trimmingCharacters(in: .whitespaces)
            }
            if refetch || !trimmedURL.isEmpty {
                guard !trimmedURL.isEmpty else {
                    error = "订阅地址为空"
                    return
                }
                sub.remoteURL = SubscriptionService.normalizeAddress(trimmedURL)
            }
            sub.username = username.trimmingCharacters(in: .whitespaces).isEmpty
                ? nil
                : username.trimmingCharacters(in: .whitespaces)
            sub.password = password.isEmpty ? nil : password
            var headers = sub.httpHeaders
            if ua.isEmpty {
                headers.removeValue(forKey: "User-Agent")
            } else {
                headers["User-Agent"] = ua
            }
            sub.httpHeaders = headers
            if refetch {
                do {
                    try await SubscriptionService.refresh(sub)
                    dismiss()
                } catch {
                    self.error = (error as? ServiceErrorDescription)?.description
                        ?? String(describing: error)
                    try? context.save()
                }
            } else {
                try? context.save()
                dismiss()
            }
        }
    }
}

/// 错误文案桥接（避免 App 层直接耦合 BTCore 错误类型）
protocol ServiceErrorDescription {
    var description: String { get }
}

extension SubscriptionService.ServiceError: ServiceErrorDescription {}
