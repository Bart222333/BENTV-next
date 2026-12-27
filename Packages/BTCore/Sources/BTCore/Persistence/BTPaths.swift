import Foundation

/// 应用文件路径常量（持久化/缓存目录约定）
public enum BTPaths {
    public static var appSupport: URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home.appendingPathComponent("Library/Application Support/local.bart222.BENTV", isDirectory: true)
    }

    public static var previewCache: URL {
        appSupport.appendingPathComponent("PreviewCache", isDirectory: true)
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