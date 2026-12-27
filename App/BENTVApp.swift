import SwiftUI
import SwiftData
import BTCore
import BTUI
import BTPlayer

@main
struct BENTVApp: App {
    let container: ModelContainer

    init() {
        do {
            container = try BTStore.makeContainer()
        } catch {
            fatalError("SwiftData 初始化失败：\(error)")
        }
        // 内置中文字幕字体（Noto Sans CJK SC → KSOptions 双路注入，幂等）
        BTPlayerFonts.registerBundledSubtitleFont()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .tint(BENTVTheme.accent)
        }
        .modelContainer(container)

        // 照抄映匣 macOS 模式：播放为单实例共享窗口（非 sheet 嵌套），
        // 换集/换源在窗口内替换内容（PlayerWindowStore.payload 原地更新）
        WindowGroup(id: "player") {
            PlayerWindowView()
        }
        .defaultSize(width: 960, height: 540)

        Settings {
            SettingsRootView()
        }
    }
}

/// 播放窗口共享状态：设 payload + openWindow(id:) 即唤起/替换播放内容
@MainActor
public final class PlayerWindowStore: ObservableObject {
    public static let shared = PlayerWindowStore()
    @Published public var payload: BTPlayerPayload?

    private init() {}
}

struct PlayerWindowView: View {
    @ObservedObject private var store = PlayerWindowStore.shared
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        if let payload = store.payload {
            BTKSPlayerView(url: payload.url, title: payload.title, headers: payload.headers) {
                dismissWindow(id: "player")
            }
            .frame(minWidth: 640, minHeight: 360)
        } else {
            Text("播放器空闲")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black)
        }
    }
}
