import SwiftUI
import SwiftData
import BTCore
import BTUI

@main
struct BENTVApp: App {
    let container: ModelContainer

    init() {
        do {
            container = try BTStore.makeContainer()
        } catch {
            fatalError("SwiftData 初始化失败：\(error)")
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .tint(BENTVTheme.accent)
        }
        .modelContainer(container)

        Settings {
            SettingsRootView()
        }
    }
}
