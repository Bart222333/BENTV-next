import Foundation

// HLS 去广告规则模型与配置编译（移植自 Arcane assets/runtime/hls-adblock.cjs
// 的 compile()/config()；上游为 WebHTV HlsManifestCleaner（GPL-3.0）与
// Media3 HlsAdsParser（Apache-2.0））。规则 JSON 由 BTCore 内置或
// App Support/Hls/rules.json 覆盖提供。

/// 单条 HLS 去广告规则（编译产物）
public struct HLSAdblockRule: Sendable {
    public let id: String
    /// 生效范围：播放域后缀精确/子域匹配
    public let playlistSuffixes: [String]
    /// 生效范围：播放域正则
    public let playlistScopes: [NSRegularExpression]
    /// 命中信号：分片 host 后缀
    public let hosts: [String]
    /// 命中信号：分片 URL 正则
    public let urlPatterns: [NSRegularExpression]
    /// 命中信号：时长范围（秒）
    public let minDuration: Double?
    public let maxDuration: Double?
    /// 命中信号：分片前置 DISCONTINUITY
    public let requireDiscontinuity: Bool
    /// 命中信号：分片跨域（host != 播放域）
    public let requireCrossDomain: Bool
    /// 触发所需最少信号数
    public let minimumSignals: Int
}

/// 去广告配置（enabled 总开关 + legacy 启发式开关 + 编译规则表）
public struct HLSAdblockConfig: Sendable {
    public let enabled: Bool
    public let legacyFallback: Bool
    public let rules: [HLSAdblockRule]

    public static let empty = HLSAdblockConfig(enabled: false, legacyFallback: false, rules: [])
}

/// 规则编译错误（跳过该条规则，不致命——fail-open 哲学）
struct HLSAdblockRuleError: Error, CustomStringConvertible {
    let description: String
}

public enum HLSAdblockConfigLoader {

    /// 从规则 JSON 编译配置；解析失败返回 nil（调用方回落原始地址）
    public static func load(from data: Data?) -> HLSAdblockConfig? {
        guard let data,
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return nil
        }
        let enabled = (object["enabled"] as? Bool) ?? true
        let legacy = (object["legacy"] as? Bool) ?? true

        var rules: [HLSAdblockRule] = []
        let hlsRows = (object["hlsRules"] as? [[String: Any]]) ?? []
        if hlsRows.count > 256 {
            print("[hls-adblock] hlsRules 超过 256 条，截断")
        }
        for row in hlsRows.prefix(256) {
            do {
                if let rule = try compileRule(row) { rules.append(rule) }
            } catch {
                print("[hls-adblock] 规则编译跳过：\(error)")
            }
        }
        // legacy 方言转换（与 HlsRuleConfig 同构）：hosts 范围 + exclude URL 表达式
        let legacyRows = (object["rules"] as? [[String: Any]]) ?? []
        for (index, row) in legacyRows.prefix(256).enumerated() {
            let excludes = stringList(row["exclude"])
            let hosts = stringList(row["hosts"])
            guard !excludes.isEmpty, !hosts.isEmpty else { continue }
            do {
                let name = (row["name"] as? String) ?? String(index)
                rules.append(HLSAdblockRule(
                    id: "legacy:\(name)",
                    playlistSuffixes: [],
                    playlistScopes: try patterns(hosts),
                    hosts: [],
                    urlPatterns: try patterns(excludes),
                    minDuration: nil, maxDuration: nil,
                    requireDiscontinuity: false, requireCrossDomain: false,
                    minimumSignals: 1))
            } catch {
                // 与 JS 版一致：legacy 转换失败静默跳过
            }
        }
        return HLSAdblockConfig(enabled: enabled, legacyFallback: legacy,
                                rules: Array(rules.prefix(256)))
    }

    // MARK: - 单条规则编译（对齐 JS compile() 行语义；坏规则跳过而非全局失败）

    private static func compileRule(_ row: [String: Any]) throws -> HLSAdblockRule? {
        // enabled === false 或（未定义且 enabledByDefault === false）→ 跳过
        if row["enabled"] as? Bool == false { return nil }
        if row["enabled"] == nil, row["enabledByDefault"] as? Bool == false { return nil }

        guard let id = row["id"] as? String, !id.isEmpty else {
            throw HLSAdblockRuleError(description: "规则缺少 id")
        }
        let suffixes = stringList(row["playlistHostSuffixes"]).map { $0.lowercased() }
        let scopes = try patterns(stringList(row["playlistHostRegex"]))
        guard !suffixes.isEmpty || !scopes.isEmpty else {
            throw HLSAdblockRuleError(description: "规则 \(id) 缺少播放域名范围")
        }

        let hosts = stringList(row["hostSuffixes"]).map { $0.lowercased() }
        let urlPatterns = try patterns(stringList(row["segmentUrlRegex"]))
        let min = doubleValue(row["minDuration"])
        let max = doubleValue(row["maxDuration"])
        let discontinuity = (row["requireDiscontinuity"] as? Bool) == true
        let cross = (row["requireCrossDomain"] as? Bool) == true
        let signals = intValue(row["minimumSignals"]) ?? -1

        let hasDuration = min != nil || max != nil
        if hasDuration {
            guard let min, let max, min >= 0, max >= min else {
                throw HLSAdblockRuleError(description: "规则 \(id) 时长范围无效")
            }
        }
        let available = (hosts.isEmpty ? 0 : 1) + (urlPatterns.isEmpty ? 0 : 1)
            + (hasDuration ? 1 : 0) + (discontinuity ? 1 : 0) + (cross ? 1 : 0)
        guard signals >= 1, signals <= available else {
            throw HLSAdblockRuleError(description: "规则 \(id) minimumSignals 无效")
        }
        return HLSAdblockRule(
            id: id, playlistSuffixes: suffixes, playlistScopes: scopes,
            hosts: hosts, urlPatterns: urlPatterns,
            minDuration: min, maxDuration: max,
            requireDiscontinuity: discontinuity, requireCrossDomain: cross,
            minimumSignals: signals)
    }

    // MARK: - 值提取工具（对齐 JS strings()/patterns() 校验）

    /// JS `strings(value)`：≤32 项且全为非空字符串，否则空数组
    static func stringList(_ value: Any?) -> [String] {
        guard let list = value as? [Any], list.count <= 32 else { return [] }
        var result: [String] = []
        for item in list {
            guard let text = item as? String,
                  !text.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
            result.append(text)
        }
        return result
    }

    /// JS `patterns(values)`：复杂度护栏（禁 `.*` 接 `[.*]`、`.+.+`、括号内量词再接量词），
    /// 支持 `(?i)` 内联 flag（ICU 原生支持）
    static func patterns(_ values: [String]) throws -> [NSRegularExpression] {
        let complexity = try NSRegularExpression(
            pattern: #"\.\*[.*]|\.\+\.\+|\([^)]*[+*][^)]*\)[+*]"#)
        var result: [NSRegularExpression] = []
        for value in values {
            guard !value.trimmingCharacters(in: .whitespaces).isEmpty,
                  value.count <= 512 else {
                throw HLSAdblockRuleError(description: "无效 HLS 正则")
            }
            let range = NSRange(value.startIndex..., in: value)
            if complexity.firstMatch(in: value, range: range) != nil {
                throw HLSAdblockRuleError(description: "复杂度过高的 HLS 正则：\(value)")
            }
            guard let regex = try? NSRegularExpression(pattern: value) else {
                throw HLSAdblockRuleError(description: "HLS 正则编译失败：\(value)")
            }
            result.append(regex)
        }
        return result
    }

    static func doubleValue(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        if let text = value as? String { return Double(text) }
        return nil
    }

    static func intValue(_ value: Any?) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        if let text = value as? String { return Int(text) }
        return nil
    }
}

/// NSRegularExpression 便捷测试（UTF-16 range）
enum HLSRegex {
    static func matches(_ regex: NSRegularExpression?, _ text: String) -> Bool {
        guard let regex else { return false }
        return regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    static func firstGroup(_ regex: NSRegularExpression, _ text: String, group: Int = 1) -> String? {
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range) else { return nil }
        let target = match.range(at: group)
        guard target.location != NSNotFound,
              let swiftRange = Range(target, in: text) else { return nil }
        return String(text[swiftRange])
    }
}
