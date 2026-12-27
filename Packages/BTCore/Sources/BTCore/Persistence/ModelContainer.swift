import Foundation
import SwiftData

/// SwiftData 栈入口。
/// M0：默认库路径 ~/Library/Application Support/local.bart222.BENTV/。
/// M2：旧 Core Data 库迁移工具（参考源码方案见技术方案 §五）接入点。
public enum BTStore {
    public static let schema = Schema([
        Subscription.self,
        Channel.self,
        WebSite.self,
        TvBoxConfig.self,
        TvBoxSite.self,
        ProxyConfig.self,
        EPGProgram.self,
        PlayRecord.self,
        VodFavorite.self,
    ])

    public static func makeContainer() throws -> ModelContainer {
        let configuration = ModelConfiguration("BENTV", schema: schema)
        return try ModelContainer(for: schema, configurations: [configuration])
    }
}
