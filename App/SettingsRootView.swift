import SwiftUI
import SwiftData
import BTCore
import BTUI

/// 设置窗口：7 页签语义对齐现版 BENTV（通用/缓存/视频/频道/EPG/高级/软件更新）。
/// 旧版最痛的工具栏 swizzle hack（bentv_compat.m）在此自然消失——标准 SwiftUI Settings。
/// `inline: true` 时供主窗口侧边栏「设置」分区内嵌（去窗口固定尺寸）。
/// 视觉风格对齐参考 App「界面显示」：小灰分组标签 + 圆角卡片行 + 行下灰字说明
///（用户定 2026-12-27）。
struct SettingsRootView: View {
    var inline: Bool = false

    var body: some View {
        TabView {
            GeneralSettingsPane()
                .tabItem { Label("通用", systemImage: "gearshape") }
            CacheSettingsPane()
                .tabItem { Label("缓存", systemImage: "externaldrive") }
            VideoSettingsPane()
                .tabItem { Label("视频", systemImage: "tv") }
            ChannelSettingsPane()
                .tabItem { Label("频道", systemImage: "antenna.radiowaves.left.and.right") }
            EPGSettingsPane()
                .tabItem { Label("EPG", systemImage: "calendar") }
            AdvancedSettingsPane()
                .tabItem { Label("高级", systemImage: "slider.horizontal.3") }
            AboutPane()
                .tabItem { Label("软件更新", systemImage: "arrow.triangle.2.circlepath") }
        }
        .frame(width: inline ? .infinity : 640,
               height: inline ? .infinity : 420)
    }
}

// MARK: - 卡片行组件（参考 App「界面显示」风格）

/// 设置卡片行：标签+控制上行、灰字说明下行、圆角卡片底。
/// stacked=true 时控制控件整行置标签下方（radio/文本域等宽控件）。
struct SettingsCardRow<Control: View>: View {
    let label: String
    var description: String? = nil
    var stacked: Bool = false
    @ViewBuilder var control: () -> Control

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if stacked {
                Text(label).font(.system(size: 13))
                control()
            } else {
                HStack(spacing: 10) {
                    Text(label).font(.system(size: 13))
                    Spacer(minLength: 8)
                    control()
                }
            }
            if let description, !description.isEmpty {
                Text(description)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color.primary.opacity(0.045))
        )
    }
}

/// 小灰分组标签（参考 App 的「窗口/动画」式小标签）
struct SettingsGroupLabel: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .padding(.top, 4)
    }
}

/// 设置卡片容器：滚动 + 限宽列 + 卡片间距
struct SettingsCardList<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                content()
            }
            .padding(16)
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - 通用

struct GeneralSettingsPane: View {
    @AppStorage("bentv.launchAtLogin") private var launchAtLogin = false
    @AppStorage("bentv.autoRefreshConfigs") private var autoRefreshConfigs = true
    @AppStorage("bentv.refreshIntervalMinutes") private var refreshIntervalMinutes = 60

    var body: some View {
        SettingsCardList {
            SettingsGroupLabel(text: "启动")
            SettingsCardRow(label: "登录时启动 BENTV") {
                Toggle("", isOn: $launchAtLogin)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
            SettingsGroupLabel(text: "订阅自动刷新")
            SettingsCardRow(label: "启用自动刷新",
                            description: "调度器每 60 秒巡检；仅对启用且开启自动刷新的远端订阅生效。") {
                Toggle("", isOn: $autoRefreshConfigs)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
            SettingsCardRow(label: "刷新间隔：\(refreshIntervalMinutes) 分钟",
                            stacked: true) {
                Stepper("", value: $refreshIntervalMinutes, in: 5...1440, step: 5)
                    .labelsHidden()
                    .disabled(!autoRefreshConfigs)
            }
        }
    }
}

// MARK: - 缓存

struct CacheSettingsPane: View {
    @AppStorage("bentv.autoRefreshPreview") private var autoRefreshPreview = false
    @State private var cacheBytes: Int64 = 0

    private static let formatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f
    }()

    var body: some View {
        SettingsCardList {
            SettingsGroupLabel(text: "预览图缓存")
            SettingsCardRow(label: "当前占用：\(Self.formatter.string(fromByteCount: cacheBytes))",
                            description: "目录：\(BTPaths.previewCache.path)") {
                HStack(spacing: 8) {
                    Button("清除") { clear() }
                    Button("重新统计") { measure() }
                }
            }
            SettingsCardRow(label: "自动刷新预览图") {
                Toggle("", isOn: $autoRefreshPreview)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
        }
        .onAppear(perform: measure)
    }

    private func measure() {
        cacheBytes = BTPaths.directorySize(BTPaths.previewCache)
    }

    private func clear() {
        let dir = BTPaths.previewCache
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        measure()
    }
}

// MARK: - 视频

struct VideoSettingsPane: View {
    @AppStorage("bentv.playerKernel") private var playerKernel = "auto"
    @AppStorage("bentv.videotoolbox") private var videotoolbox = true
    @AppStorage("bentv.hlsAdblock") private var hlsAdblock = true

    var body: some View {
        SettingsCardList {
            SettingsGroupLabel(text: "播放内核")
            SettingsCardRow(label: "内核策略",
                            description: "自动 = 双内核切换；AVPlayer HLS 优先；FFmpeg 兼容优先。",
                            stacked: true) {
                Picker("", selection: $playerKernel) {
                    Text("自动（双内核切换）").tag("auto")
                    Text("AVPlayer（HLS 优先）").tag("avplayer")
                    Text("FFmpeg（兼容优先）").tag("ffmpeg")
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
            }
            SettingsCardRow(label: "VideoToolbox 硬件解码") {
                Toggle("", isOn: $videotoolbox)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
            SettingsGroupLabel(text: "HLS 去广告")
            SettingsCardRow(label: "本地代理过滤（m3u8）",
                            description: "规则 + 启发式过滤 m3u8 流中的贴片/片头广告（移植自 Arcane 的 WebHTV 管线）。自定义规则：App Support/local.bart222.BENTV/Hls/rules.json（缺失时用内置默认）。") {
                Toggle("", isOn: $hlsAdblock)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
        }
    }
}

// MARK: - 频道

struct ChannelSettingsPane: View {
    @AppStorage("bentv.channelSort") private var channelSort = "name"
    @AppStorage("bentv.mergeDuplicates") private var mergeDuplicates = true
    @AppStorage("bentv.hideEmptyGroups") private var hideEmptyGroups = false

    var body: some View {
        SettingsCardList {
            SettingsGroupLabel(text: "列表")
            SettingsCardRow(label: "排序", stacked: true) {
                Picker("", selection: $channelSort) {
                    Text("名称").tag("name")
                    Text("分组").tag("group")
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
            }
            SettingsCardRow(label: "同名频道合并（主 + 备选）") {
                Toggle("", isOn: $mergeDuplicates)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
            SettingsCardRow(label: "隐藏空分组") {
                Toggle("", isOn: $hideEmptyGroups)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
        }
    }
}

// MARK: - EPG

struct EPGSettingsPane: View {
    @AppStorage("bentv.epgAutoUpdate") private var epgAutoUpdate = true
    @AppStorage("bentv.epgIntervalHours") private var epgIntervalHours = 12

    var body: some View {
        SettingsCardList {
            SettingsGroupLabel(text: "节目单")
            SettingsCardRow(label: "自动更新 EPG",
                            description: "EPG 地址在订阅内配置（M3 实装解析与节目单 UI）。") {
                Toggle("", isOn: $epgAutoUpdate)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
            SettingsCardRow(label: "更新间隔：\(epgIntervalHours) 小时", stacked: true) {
                Stepper("", value: $epgIntervalHours, in: 1...168)
                    .labelsHidden()
                    .disabled(!epgAutoUpdate)
            }
        }
    }
}

// MARK: - 高级

struct AdvancedSettingsPane: View {
    @AppStorage("bentv.proxyMode") private var proxyMode = "system"
    @AppStorage("bentv.proxyHost") private var proxyHost = ""
    @AppStorage("bentv.proxyPort") private var proxyPort = ""
    @AppStorage("bentv.alternativeAutoSwitch") private var alternativeAutoSwitch = true
    @AppStorage("bentv.alternativeTimeoutSeconds") private var alternativeTimeout = 15
    @AppStorage("bentv.tmdbApiKey") private var tmdbApiKey = ""

    var body: some View {
        SettingsCardList {
            SettingsGroupLabel(text: "代理")
            SettingsCardRow(label: "模式", stacked: true) {
                Picker("", selection: $proxyMode) {
                    Text("跟随系统").tag("system")
                    Text("HTTP").tag("http")
                    Text("SOCKS5").tag("socks5")
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
            }
            if proxyMode != "system" {
                SettingsCardRow(label: "主机 / 端口", stacked: true) {
                    HStack(spacing: 8) {
                        TextField("主机", text: $proxyHost)
                            .textFieldStyle(.roundedBorder)
                        TextField("端口", text: $proxyPort)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 80)
                    }
                }
            }
            SettingsGroupLabel(text: "TMDB（Rex 官方站源）")
            SettingsCardRow(label: "API Key（v3）",
                            description: "「Rex TMDB 影视数据」模块拉取榜单/片单用；「动漫放送数据」无需 Key。修改后重新进入该站源即生效。",
                            stacked: true) {
                TextField("themoviedb.org 申请的 32 位 key", text: $tmdbApiKey)
                    .textFieldStyle(.roundedBorder)
            }
            SettingsGroupLabel(text: "备选频道")
            SettingsCardRow(label: "播放失败自动切换备选") {
                Toggle("", isOn: $alternativeAutoSwitch)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
            SettingsCardRow(label: "超时：\(alternativeTimeout) 秒", stacked: true) {
                Stepper("", value: $alternativeTimeout, in: 5...120)
                    .labelsHidden()
                    .disabled(!alternativeAutoSwitch)
            }
        }
    }
}

// MARK: - 软件更新 / 关于

struct AboutPane: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "tv.fill")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(BENTVTheme.accent)
            Text("BENTV")
                .font(.title.bold())
            Text("版本 0.1.0（1）· 重写版")
                .font(.callout)
                .foregroundStyle(.secondary)
            GroupBox {
                VStack(alignment: .leading, spacing: 6) {
                    Text("自研 SwiftUI 壳子，替代闭源 APTV 二进制 + dylib 注入方案。")
                    Text("上游参考：APTV 1.4.2 · WebHomeTV（FongMi/CatVod 生态）")
                    Text("技术方案：app开发/BENTV-重写技术方案.md")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(6)
            }
            Spacer()
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

#Preview {
    SettingsRootView()
}