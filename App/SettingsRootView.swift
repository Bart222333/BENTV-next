import SwiftUI
import BTUI

/// 设置窗口：7 页签语义对齐现版 BENTV（通用/缓存/视频/频道/EPG/高级/软件更新）。
/// M0 为骨架：通用与关于实装占位，其余页签 M4 对齐旧版表单。
/// 旧版最痛的工具栏 swizzle hack（bentv_compat.m）在此自然消失——标准 SwiftUI Settings。
struct SettingsRootView: View {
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
        .frame(width: 640, height: 420)
    }
}

// MARK: - 通用（M0 即有真实设置项）

struct GeneralSettingsPane: View {
    @AppStorage("bentv.launchAtLogin") private var launchAtLogin = false
    @AppStorage("bentv.autoRefreshConfigs") private var autoRefreshConfigs = true

    var body: some View {
        Form {
            Section("启动") {
                Toggle("登录时启动 BENTV", isOn: $launchAtLogin)
            }
            Section("订阅") {
                Toggle("自动刷新订阅配置", isOn: $autoRefreshConfigs)
            }
            Section {
                Text("其余设置项于 M4 对齐旧版（缓存/视频/频道/EPG/高级页签同步实装）。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding(.top, 8)
    }
}

// MARK: - 占位页签（M4 实装）

struct PlaceholderSettingsPane: View {
    let title: String
    let milestone: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "hammer")
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(BENTVTheme.accent)
            Text(title)
                .font(.headline)
            Text("\(milestone) 里程碑实装，语义对齐现版 BENTV 对应页签")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct CacheSettingsPane: View {
    var body: some View { PlaceholderSettingsPane(title: "缓存", milestone: "M4") }
}

struct VideoSettingsPane: View {
    var body: some View { PlaceholderSettingsPane(title: "视频", milestone: "M4") }
}

struct ChannelSettingsPane: View {
    var body: some View { PlaceholderSettingsPane(title: "频道", milestone: "M4") }
}

struct EPGSettingsPane: View {
    var body: some View { PlaceholderSettingsPane(title: "EPG", milestone: "M3") }
}

struct AdvancedSettingsPane: View {
    var body: some View { PlaceholderSettingsPane(title: "高级", milestone: "M4") }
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
            Text("版本 0.1.0（1）· 重写版 M0 骨架")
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
