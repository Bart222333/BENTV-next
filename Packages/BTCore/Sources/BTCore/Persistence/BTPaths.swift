import Foundation

/// 应用文件路径常量（独立目录 local.bart222.BENTV-next，与旧版 BENTV 彻底隔离；首启自动无损迁移历史数据）
public enum BTPaths {
    public static var appSupport: URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let dir = home.appendingPathComponent("Library/Application Support/local.bart222.BENTV-next", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public static var storeURL: URL {
        appSupport.appendingPathComponent("BENTV.store")
    }

    public static var previewCache: URL {
        appSupport.appendingPathComponent("PreviewCache", isDirectory: true)
    }

    /// 首次切换到独立 Bundle ID 时，无损迁移旧目录数据库、脚本资产与偏好设置（保留原文件不破坏旧版）
    public static func migrateIfNeededFromLegacySharedPaths() {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let appSupportRoot = home.appendingPathComponent("Library/Application Support", isDirectory: true)
        let targetDir = appSupport
        let targetStore = storeURL

        // 1. 迁移 SwiftData 主库（旧版未传 url 时默认落在 ~/Library/Application Support/BENTV.store*）
        if !fm.fileExists(atPath: targetStore.path) {
            let legacyRootStore = appSupportRoot.appendingPathComponent("BENTV.store")
            let legacyDirStore = appSupportRoot
                .appendingPathComponent("local.bart222.BENTV", isDirectory: true)
                .appendingPathComponent("BENTV.store")
            let sourceBase = fm.fileExists(atPath: legacyRootStore.path) ? legacyRootStore : legacyDirStore

            if fm.fileExists(atPath: sourceBase.path) {
                for suffix in ["", "-shm", "-wal"] {
                    let src = URL(fileURLWithPath: sourceBase.path + suffix)
                    let dst = URL(fileURLWithPath: targetStore.path + suffix)
                    if fm.fileExists(atPath: src.path), !fm.fileExists(atPath: dst.path) {
                        try? fm.copyItem(at: src, to: dst)
                    }
                }
            }
        }

        // 2. 迁移 Spiders / Rex / Hls 自定义资源目录
        let legacySharedDir = appSupportRoot.appendingPathComponent("local.bart222.BENTV", isDirectory: true)
        if fm.fileExists(atPath: legacySharedDir.path) {
            for sub in ["Spiders", "Rex", "Hls"] {
                let src = legacySharedDir.appendingPathComponent(sub, isDirectory: true)
                let dst = targetDir.appendingPathComponent(sub, isDirectory: true)
                if fm.fileExists(atPath: src.path), !fm.fileExists(atPath: dst.path) {
                    try? fm.copyItem(at: src, to: dst)
                }
            }
        }

        // 3. 迁移旧 Bundle 域中的 bentv.* 偏好设置（仅迁移一次）
        let migrationFlag = "bentv.migratedFromLegacyBundleId_v1"
        let std = UserDefaults.standard
        if !std.bool(forKey: migrationFlag) {
            if let legacyDefaults = UserDefaults(suiteName: "local.bart222.BENTV") {
                for (key, value) in legacyDefaults.dictionaryRepresentation() where key.hasPrefix("bentv.") {
                    if std.object(forKey: key) == nil {
                        std.set(value, forKey: key)
                    }
                }
            }
            std.set(true, forKey: migrationFlag)
        }
    }

    public static func directorySize(_ url: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: [.fileSizeKey],
            options: []
        ) else { return 0 }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            total += Int64(size)
        }
        return total
    }
}
