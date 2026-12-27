import Foundation
import SwiftData

/// 旧版 BENTV 数据迁移（M2）。
/// 输入：Tools/extract_old_db.py 抽取的结构化 JSON（BLOB 反归档在 Python 侧完成，
/// Swift 只消费扁平记录，避开 NSKeyedUnarchiver 类名伪装路线）。
/// 有效性清理（Tools/probe_validity.py + apply_validity.py）先行时，
/// 输入文件为 old-db-channels-valid.json（仅有效频道）。
public enum LegacyMigration {

    public struct LegacyChannelRecord: Decodable {
        public let config: Int
        public let configTitle: String
        public let name: String
        public let group: String
        public let url: String
        public let logo: String
        public let tvgName: String
        public let seq: Int?
        public let httpHeader: String
        public let httpUserAgent: String
        public let httpReferrer: String
    }

    public enum MigrationError: Error, CustomStringConvertible {
        case missingFile(String)
        case unreadable(String)

        public var description: String {
            switch self {
            case .missingFile(let path): return "迁移输入不存在：\(path)"
            case .unreadable(let reason): return "迁移输入解析失败：\(reason)"
            }
        }
    }

    /// 默认迁移输入（有效频道子集）
    public static var defaultInputPath: String {
        NSHomeDirectory() + "/Workspace/antigravity/app开发/BENTV-next/Tools/old-db-channels-valid.json"
    }

    /// 导入旧版配置与频道。按 configTitle 归组为订阅；同名同组合并复用解析器逻辑。
    /// 幂等：同标题的 legacy 配置已存在时先删后建。
    @MainActor
    @discardableResult
    public static func importLegacy(into context: ModelContext,
                                    path: String = defaultInputPath) throws -> Int {
        let url = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw MigrationError.missingFile(path)
        }
        guard let data = try? Data(contentsOf: url) else {
            throw MigrationError.unreadable("读取失败")
        }
        let records: [LegacyChannelRecord]
        do {
            records = try JSONDecoder().decode([LegacyChannelRecord].self, from: data)
        } catch {
            throw MigrationError.unreadable(String(describing: error))
        }
        guard !records.isEmpty else { throw MigrationError.unreadable("空记录") }

        // 幂等清理旧迁移产物
        let existing = try context.fetch(
            FetchDescriptor<Subscription>(predicate: #Predicate { $0.kindRaw == "legacy" })
        )
        for old in existing { context.delete(old) }
        try context.save()

        var imported = 0
        let grouped = Dictionary(grouping: records, by: { $0.configTitle })
        for (title, group) in grouped.sorted(by: { $0.key < $1.key }) {
            let parsed: [ParsedChannel] = group.map { record in
                var headers: [String: String] = [:]
                if !record.httpHeader.isEmpty { headers["http-header"] = record.httpHeader }
                if !record.httpUserAgent.isEmpty { headers["http-user-agent"] = record.httpUserAgent }
                if !record.httpReferrer.isEmpty { headers["http-referrer"] = record.httpReferrer }
                return ParsedChannel(
                    name: record.name.isEmpty ? record.tvgName : record.name,
                    url: record.url,
                    tvgLogo: record.logo.isEmpty ? nil : record.logo,
                    groupTitle: record.group.isEmpty ? nil : record.group,
                    httpHeaders: headers
                )
            }
            let result = M3UParser.mergeAll(parsed)

            let sub = Subscription()
            sub.title = title
            sub.kind = .legacy
            sub.sourcePath = path
            context.insert(sub)
            for channel in result.channels {
                let model = Channel()
                model.name = channel.name
                model.tvgID = nil
                model.tvgLogo = channel.tvgLogo
                model.groupTitle = channel.groupTitle
                model.url = channel.url
                model.httpHeaders = channel.httpHeaders
                model.alternatives = channel.alternatives
                model.subscription = sub
                context.insert(model)
                imported += 1
            }
        }
        try context.save()
        return imported
    }
}
