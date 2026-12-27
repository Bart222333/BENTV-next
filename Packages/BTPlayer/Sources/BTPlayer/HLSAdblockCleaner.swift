import Foundation

// HLS manifest 清洗管线（移植自 Arcane hls-adblock.cjs 的
// parse()/match()/clean()/legacy()，行为逐条对齐，含全部 fail-open 护栏）。

/// manifest 节点：plain 行 或 分片（含前置 tag 行）
struct HLSManifestNode {
    /// 前置 tag 行（分片节点 = EXTINF 等；plain 节点 = 本行内容在 line）
    var lines: [String] = []
    var line: String?
    var uri: String?
    var duration: Double = 0
    var discontinuity = false
    var key = ""
    var map = ""
    var index = -1

    var isSegment: Bool { uri != nil }
}

/// clean() 结果
struct HLSCleanResult {
    var text: String
    var removed: [HLSSRemovedSegment]
    var didFallback: Bool
}

/// 被移除分片的记录（诊断用）
struct HLSSRemovedSegment {
    var rule: String
    var startTime: Double
    var duration: Double
    var host: String
}

enum HLSAdblockCleaner {

    private static let maxManifestBytes = 2 * 1024 * 1024
    private static let maxManifestLines = 20_000

    // MARK: - 解析

    /// 行尾归一：\r\n 与裸 \r（个别源站清单为 CR-only 行尾）统一为 \n。
    /// 不归一时整份清单按 split("\n") 只算一行——rewrite/规则匹配全部失明
    /// （ottiptv CCTV 流实测踩中：变体行不被改写 → 播放器回源代理 404）
    static func normalizeLineEndings(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }

    /// m3u8 文本 → 节点流（对齐 JS parse()；EXTINF 非法即 throw → fail-open）
    static func parse(_ text: String) throws -> [HLSManifestNode] {
        var nodes: [HLSManifestNode] = []
        var pending: [String] = []
        var discontinuity = false
        var key = ""
        var map = ""
        var segmentIndex = 0

        func flush() {
            let drained = pending
            pending.removeAll()
            for line in drained { nodes.append(HLSManifestNode(line: line)) }
        }

        let normalized = normalizeLineEndings(text)
        for line in normalized.split(separator: "\n", omittingEmptySubsequences: false) {
            let raw = String(line)
            let trim = raw.trimmingCharacters(in: .whitespaces)
            if trim.isEmpty && pending.isEmpty { continue }
            if trim == "#EXT-X-DISCONTINUITY" { discontinuity = true }
            if trim.hasPrefix("#EXT-X-KEY:") { key = trim }
            if trim.hasPrefix("#EXT-X-MAP:") { map = trim }
            if trim.hasPrefix("#EXTINF:") {
                flush()
                pending.append(raw)
                continue
            }
            if !trim.isEmpty && !trim.hasPrefix("#") {
                if let inf = pending.first(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("#EXTINF:") }) {
                    let prefix = inf.trimmingCharacters(in: .whitespaces)
                        .dropFirst(8) // "#EXTINF:"
                    let durationText = String(prefix.split(separator: ",", maxSplits: 1).first ?? "")
                    guard let duration = Double(durationText.trimmingCharacters(in: .whitespaces)),
                          duration.isFinite, duration >= 0 else {
                        throw HLSAdblockRuleError(description: "Invalid EXTINF")
                    }
                    var node = HLSManifestNode()
                    node.lines = pending
                    pending.removeAll()
                    node.uri = raw
                    node.duration = duration
                    node.discontinuity = discontinuity
                    node.key = key
                    node.map = map
                    node.index = segmentIndex
                    segmentIndex += 1
                    nodes.append(node)
                    discontinuity = false
                } else {
                    flush()
                    nodes.append(HLSManifestNode(line: raw))
                }
            } else {
                pending.append(raw)
            }
        }
        flush()
        return nodes
    }

    // MARK: - 匹配

    private static func hostMatches(_ host: String, _ values: [String]) -> Bool {
        values.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    /// 相对地址解析为绝对 URL（JS canonical 的本地 /m3u8-proxy 拆包在 BENTV 无对应物，省略）
    static func resolve(_ value: String, against base: URL) -> URL? {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        if let absolute = URL(string: trimmed), absolute.scheme != nil, absolute.host != nil {
            return absolute
        }
        return URL(string: trimmed, relativeTo: base)?.absoluteURL
    }

    /// 分片命中规则 → rule id（对齐 JS match()）
    static func match(base: URL, segment: HLSManifestNode,
                      rules: [HLSAdblockRule]) -> String? {
        guard let uri = segment.uri,
              let url = resolve(uri, against: base),
              let baseHost = base.host?.lowercased() else { return nil }
        let host = (url.host ?? "").lowercased()
        for rule in rules {
            let scopeOK = hostMatches(baseHost, rule.playlistSuffixes)
                || rule.playlistScopes.contains { HLSRegex.matches($0, baseHost) }
            if !scopeOK { continue }
            var signals = 0
            if hostMatches(host, rule.hosts) { signals += 1 }
            if rule.urlPatterns.contains(where: { HLSRegex.matches($0, url.absoluteString) }) {
                signals += 1
            }
            if let min = rule.minDuration, let max = rule.maxDuration,
               segment.duration >= min, segment.duration <= max { signals += 1 }
            if rule.requireDiscontinuity, segment.discontinuity { signals += 1 }
            if rule.requireCrossDomain, host != baseHost { signals += 1 }
            if signals >= rule.minimumSignals { return rule.id }
        }
        return nil
    }

    // MARK: - legacy 启发式（结构分组 → 前缀分组 → 不连续块频数，对齐 JS legacy()）

    private static func groups(_ values: [String], key: (String) -> String) -> [String: [Int]] {
        var result: [String: [Int]] = [:]
        for (index, value) in values.enumerated() {
            let name = key(value)
            result[name, default: []].append(index)
        }
        return result
    }

    /// 少数派组：最大组占比超半数时，收集所有小组下标
    private static func minority(_ grouped: [String: [Int]]) -> Set<Int> {
        let sizes = grouped.values.map(\.count)
        let total = sizes.reduce(0, +)
        guard let max = sizes.max() else { return [] }
        guard max * 2 > total else { return [] }
        var result = Set<Int>()
        for (_, indices) in grouped where indices.count < max { result.formUnion(indices) }
        return result
    }

    static func legacyRemovals(segments: [HLSManifestNode]) -> Set<Int> {
        guard segments.count >= 2 else { return [] }
        let urls = segments.map { ($0.uri ?? "").trimmingCharacters(in: .whitespaces) }

        // 结构分组：scheme://host 或目录前缀
        let structural = groups(urls) { value in
            if let scheme = value.range(of: "://"), scheme.upperBound < value.endIndex {
                let rest = value[scheme.upperBound...]
                if let slash = rest.firstIndex(of: "/") { return String(value[value.startIndex..<slash]) }
                return value
            }
            if let slash = value.lastIndex(of: "/") { return String(value[value.startIndex..<slash]) }
            return "NO_PATH"
        }
        var found = Set<Int>()
        if structural.count > 1, structural.count <= 10 {
            found = minority(structural)
        } else {
            // 公共前缀分组扫描（长度 5..<min(2048, 最短-4)）
            let minLength = urls.map(\.count).min() ?? 0
            let upper = min(2048, minLength - 4)
            var best = -1
            var score = 0.0
            if upper > 5 {
                for length in 5..<upper {
                    let grouped = groups(urls) { value in
                        String(value.prefix(length))
                    }
                    guard grouped.count > 1, grouped.count <= 10 else { continue }
                    let ratio = Double((grouped.values.map(\.count).max() ?? 0)) / Double(urls.count)
                    if ratio >= 0.85, ratio > score {
                        score = ratio
                        best = length
                    }
                }
            }
            if best > 0 {
                found = minority(groups(urls) { String($0.prefix(best)) })
            }
        }
        if !found.isEmpty { return found }

        // 不连续块频数分析（末块刻意排除，与 HlsAdsParser 一致）
        var blocks: [[Int]] = []
        var block: [Int] = []
        for (index, segment) in segments.enumerated() {
            if segment.discontinuity, !block.isEmpty {
                blocks.append(block)
                block = []
            }
            block.append(index)
        }
        if !block.isEmpty { blocks.append(block) }
        let analysis = blocks.dropLast()
        guard !analysis.isEmpty else { return [] }

        var frequencies: [Int: Int] = [:]
        for part in analysis { frequencies[part.count, default: 0] += 1 }
        guard let mode = frequencies.min(by: { lhs, rhs in
            // JS sort：频次降序，频次同则长度降序
            if lhs.value != rhs.value { return lhs.value > rhs.value }
            return lhs.key > rhs.key
        })?.key else { return [] }

        var selected = analysis.filter { Double($0.count) < Double(mode) * 0.75 }
        if selected.isEmpty,
           Double(mode) * 2 < Double(analysis.map(\.count).max() ?? 0) {
            selected = analysis.filter { $0.count <= mode }
        }
        let minutes = segments.reduce(0.0) { $0 + $1.duration } / 60
        let threshold: Int
        if minutes <= 30 { threshold = 3 }
        else if minutes <= 60 { threshold = 4 }
        else if minutes <= 90 { threshold = 5 }
        else { threshold = 6 }
        let flat = selected.flatMap { $0 }
        guard !flat.isEmpty, flat.count <= threshold else { return [] }
        return Set(flat)
    }

    // MARK: - clean 主入口

    static func clean(base: URL, text: String, config: HLSAdblockConfig) -> HLSCleanResult {
        var unchanged = HLSCleanResult(text: text, removed: [], didFallback: false)
        guard config.enabled else { return unchanged }
        guard text.drop(while: { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" })
            .hasPrefix("#EXTM3U") else { return unchanged }

        // fail-open 上限：体积/行数/不支持的扩展 tag
        let hasExoticTags = HLSRegex.matches(
            try? NSRegularExpression(pattern: #"#EXT-X-(BYTERANGE|SKIP|PART|PRELOAD-HINT)(:|\n)"#), text) ?? false
        if text.utf16.count > maxManifestBytes
            || normalizeLineEndings(text).split(separator: "\n", omittingEmptySubsequences: false).count > maxManifestLines
            || hasExoticTags {
            unchanged.didFallback = true
            return unchanged
        }

        let nodes: [HLSManifestNode]
        do { nodes = try parse(text) } catch {
            unchanged.didFallback = true
            return unchanged
        }
        let segments = nodes.filter(\.isSegment)
        if segments.isEmpty || text.contains("#EXT-X-STREAM-INF:") { return unchanged }

        // 规则命中
        var chosen: [Int: String] = [:]
        for segment in segments {
            if let rule = match(base: base, segment: segment, rules: config.rules) {
                chosen[segment.index] = rule
            }
        }

        if !chosen.isEmpty {
            let duration = segments.filter { chosen[$0.index] != nil }
                .reduce(0.0) { $0 + $1.duration }
            let ratio = Double(chosen.count) / Double(segments.count)
            if chosen.count == segments.count || ratio > 0.35 || duration > 90 {
                unchanged.didFallback = true
                return unchanged
            }
        } else if config.legacyFallback, text.contains("#EXT-X-ENDLIST") {
            let indices = legacyRemovals(segments: segments)
            for index in indices { chosen[index] = "hls.legacy-fallback" }
        }

        guard !chosen.isEmpty, chosen.count < segments.count else { return unchanged }

        // AES-128 无显式 IV：删除分片会移位隐式 IV——暂不支持 IV 改写，原样放行
        let methodRegex = try? NSRegularExpression(pattern: #"METHOD=(?!NONE(?:,|$))"#)
        let ivRegex = try? NSRegularExpression(pattern: #"(?:^|,)IV="#)
        let encryptedWithoutIV = segments.contains { segment in
            guard HLSRegex.matches(methodRegex, segment.key) else { return false }
            return !HLSRegex.matches(ivRegex, segment.key)
        }
        if encryptedWithoutIV {
            unchanged.didFallback = true
            return unchanged
        }

        // 直播滑窗：被删分片必须是前缀（否则序号断裂）
        var sequence = 0
        var discontinuities = 0
        if !text.contains("#EXT-X-ENDLIST") {
            var kept = false
            for segment in segments {
                if chosen[segment.index] == nil {
                    kept = true
                } else {
                    if kept {
                        unchanged.didFallback = true
                        return unchanged
                    }
                    sequence += 1
                    if segment.discontinuity { discontinuities += 1 }
                }
            }
            if (sequence > 0 && !text.contains("#EXT-X-MEDIA-SEQUENCE:"))
                || (discontinuities > 0 && !text.contains("#EXT-X-DISCONTINUITY-SEQUENCE:")) {
                unchanged.didFallback = true
                return unchanged
            }
        }

        // 重建 manifest
        var result: [String] = []
        var removed: [HLSSRemovedSegment] = []
        var start = 0.0
        let isPrefixLine = { (value: String) -> Bool in
            HLSRegex.matches(
                try? NSRegularExpression(pattern: #"^#EXT-X-(DISCONTINUITY$|PROGRAM-DATE-TIME:)"#),
                value.trimmingCharacters(in: .whitespaces)) ?? false
        }
        let keyMapRegex = try? NSRegularExpression(pattern: #"^#EXT-X-(KEY|MAP):"#)

        for (index, node) in nodes.enumerated() {
            if node.isSegment {
                if chosen[node.index] != nil {
                    removed.append(HLSSRemovedSegment(
                        rule: chosen[node.index]!,
                        startTime: start,
                        duration: node.duration,
                        host: resolve(node.uri ?? "", against: base)?.host ?? ""))
                } else {
                    result.append(contentsOf: node.lines)
                    result.append(node.uri ?? "")
                }
                start += node.duration
                continue
            }
            guard let line = node.line else { continue }
            if isPrefixLine(line) {
                // 前缀 tag（DISCONTINUITY/PROGRAM-DATE-TIME）若只服务于被删分片则一并删除
                var next = index + 1
                while next < nodes.count, !nodes[next].isSegment {
                    let nextLine = nodes[next].line ?? ""
                    let nextTrim = nextLine.trimmingCharacters(in: .whitespaces)
                    if isPrefixLine(nextLine)
                        || (HLSRegex.matches(keyMapRegex, nextTrim) ?? false) {
                        next += 1
                    } else { break }
                }
                if next < nodes.count, nodes[next].isSegment,
                   chosen[nodes[next].index] != nil {
                    continue
                }
            }
            var outputLine = line
            let increments: [(String, Int)] = [
                ("#EXT-X-MEDIA-SEQUENCE:", sequence),
                ("#EXT-X-DISCONTINUITY-SEQUENCE:", discontinuities),
            ]
            for (tag, increment) in increments where increment > 0 {
                let trim = line.trimmingCharacters(in: .whitespaces)
                guard trim.hasPrefix(tag) else { continue }
                let numberText = trim.dropFirst(tag.count)
                    .trimmingCharacters(in: .whitespaces)
                guard let number = UInt64(numberText) else {
                    unchanged.didFallback = true
                    return unchanged
                }
                let updated = number &+ UInt64(increment)
                outputLine = tag + String(updated)
            }
            result.append(outputLine)
        }

        var cleaned = result.joined(separator: "\n")
        // 尾随换行形态与原清单一致
        if text.hasSuffix("\n") {
            while cleaned.hasSuffix("\n") { cleaned.removeLast() }
            cleaned += "\n"
        } else {
            while cleaned.hasSuffix("\n") { cleaned.removeLast() }
        }
        return HLSCleanResult(text: cleaned, removed: removed, didFallback: false)
    }
}
