import SwiftUI
import SwiftData
import BTCore
import BTUI

/// 设置窗口：7 页签语义对齐现版 BENTV（通用/缓存/视频/频道/EPG/高级/软件更新）。
/// 旧版最痛的工具栏 swizzle hack（bentv_compat.m）在此自然消失——标准 SwiftUI Settings。
/// `inline: true` 时供主窗口侧边栏「设置」分区内嵌（去窗口固定尺寸）。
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

// MARK: - 通用

struct GeneralSettingsPane: View {
    @AppStorage("bentv.launchAtLogin") private var launchAtLogin = false
    @AppStorage("bentv.autoRefreshConfigs") private var autoRefreshConfigs = true
    @AppStorage("bentv.refreshIntervalMinutes") private var refreshIntervalMinutes = 60

    var body: some View {
        Form {
            Section("启动") {
                Toggle("登录时启动 BENTV", isOn: $launchAtLogin)
            }
            Section("订阅自动刷新") {
                Toggle("启用自动刷新", isOn: $autoRefreshConfigs)
                Stepper("刷新间隔：\(refreshIntervalMinutes) 分钟",
                        value: $refreshIntervalMinutes, in: 5...1440, step: 5)
                    .disabled(!autoRefreshConfigs)
                Text("调度器每 60 秒巡检；仅对启用且开启自动刷新的远端订阅生效。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding(.top, 8)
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
        Form {
            Section("预览图缓存") {
                LabeledContent("当前占用", value: Self.formatter.string(fromByteCount: cacheBytes))
                Toggle("自动刷新预览图", isOn: $autoRefreshPreview)
                HStack {
                    Button("清除预览图缓存") { clear() }
                    Button("重新统计") { measure() }
                }
                Text("目录：\(BTPaths.previewCache.path)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .formStyle(.grouped)
        .padding(.top, 8)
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
        Form {
            Section("播放内核（M5 接入 KSOptions）") {
                Picker("内核策略", selection: $playerKernel) {
                    Text("自动（双内核切换）").tag("auto")
                    Text("AVPlayer（HLS 优先）").tag("avplayer")
                    Text("FFmpeg（兼容优先）").tag("ffmpeg")
                }
                .pickerStyle(.radioGroup)
                Toggle("VideoToolbox 硬件解码", isOn: $videotoolbox)
            }
            Section("HLS 去广告") {
                Toggle("本地代理过滤（m3u8）", isOn: $hlsAdblock)
                Text("规则 + 启发式过滤 m3u8 流中的贴片/片头广告（移植自 Arcane 的 WebHTV 管线）。自定义规则：App Support/local.bart222.BENTV/Hls/rules.json（缺失时用内置默认）。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding(.top, 8)
    }
}

// MARK: - 频道

struct ChannelSettingsPane: View {
    @AppStorage("bentv.channelSort") private var channelSort = "name"
    @AppStorage("bentv.mergeDuplicates") private var mergeDuplicates = true
    @AppStorage("bentv.hideEmptyGroups") private var hideEmptyGroups = false

    var body: some View {
        Form {
            Section("列表") {
                Picker("排序", selection: $channelSort) {
                    Text("名称").tag("name")
                    Text("分组").tag("group")
                }
                .pickerStyle(.radioGroup)
                Toggle("同名频道合并（主 + 备选）", isOn: $mergeDuplicates)
                Toggle("隐藏空分组", isOn: $hideEmptyGroups)
            }
        }
        .formStyle(.grouped)
        .padding(.top, 8)
    }
}

// MARK: - EPG

struct EPGSettingsPane: View {
    @AppStorage("bentv.epgAutoUpdate") private var epgAutoUpdate = true
    @AppStorage("bentv.epgIntervalHours") private var epgIntervalHours = 12

    var body: some View {
        Form {
            Section("节目单") {
                Toggle("自动更新 EPG", isOn: $epgAutoUpdate)
                Stepper("更新间隔：\(epgIntervalHours) 小时",
                        value: $epgIntervalHours, in: 1...168)
                    .disabled(!epgAutoUpdate)
                Text("EPG 地址在订阅内配置（M3 实装解析与节目单 UI）。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding(.top, 8)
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
        Form {
            Section("代理") {
                Picker("模式", selection: $proxyMode) {
                    Text("跟随系统").tag("system")
                    Text("HTTP").tag("http")
                    Text("SOCKS5").tag("socks5")
                }
                .pickerStyle(.radioGroup)
                if proxyMode != "system" {
                    HStack {
                        TextField("主机", text: $proxyHost)
                        TextField("端口", text: $proxyPort)
                            .frame(width: 80)
                    }
                }
            }
            Section("TMDB（Rex 官方站源）") {
                TextField("API Key（v3）", text: $tmdbApiKey,
                          prompt: Text("themoviedb.org 申请的 32 位 key"))
                Text("「Rex TMDB 影视数据」模块拉取榜单/片单用；「动漫放送数据」无需 Key。修改后重新进入该站源即生效。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Section("备选频道") {
                Toggle("播放失败自动切换备选", isOn: $alternativeAutoSwitch)
                Stepper("超时：\(alternativeTimeout) 秒",
                        value: $alternativeTimeout, in: 5...120)
                    .disabled(!alternativeAutoSwitch)
            }
        }
        .formStyle(.grouped)
        .padding(.top, 8)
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
