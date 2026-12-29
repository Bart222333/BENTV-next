import Foundation
import SwiftData

/// SwiftData 栈入口：显式将数据库落盘于 ~/Library/Application Support/local.bart222.BENTV-next/BENTV.store，
/// 首启自动从旧路径无损复制迁移。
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
        BTPaths.migrateIfNeededFromLegacySharedPaths()
        let configuration = ModelConfiguration(schema: schema, url: BTPaths.storeURL)
        return try ModelContainer(for: schema, configurations: [configuration])
    }
}
