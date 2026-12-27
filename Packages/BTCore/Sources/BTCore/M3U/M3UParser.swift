import Foundation

/// m3u/txt 解析出的频道条目（合并前语义：alternatives 为同名合并吸收的备选地址）。
public struct ParsedChannel: Sendable, Hashable {
    public var name: String
    public var tvgID: String?
    public var tvgLogo: String?
    public var groupTitle: String?
    public var url: String
    public var duration: Int?
    /// 频道级 HTTP 头覆盖（键：http-header / http-referrer / http-user-agent，对齐旧表列语义）
    public var httpHeaders: [String: String]
    /// 同名合并吸收的备选地址（主地址之外的其余项）
    public var alternatives: [String]
    /// 回看源模板与天数（M3 回看实装，先行解析入库）
    public var catchupSource: String?
    public var catchupDays: Int?

    public init(name: String, url: String,
                tvgID: String? = nil, tvgLogo: String? = nil,
                groupTitle: String? = nil, duration: Int? = nil,
                httpHeaders: [String: String] = [:],
                alternatives: [String] = [],
                catchupSource: String? = nil, catchupDays: Int? = nil) {
        self.name = name
        self.url = url
        self.tvgID = tvgID
        self.tvgLogo = tvgLogo
        self.groupTitle = groupTitle
        self.duration = duration
        self.httpHeaders = httpHeaders
        self.alternatives = alternatives
        self.catchupSource = catchupSource
        self.catchupDays = catchupDays
    }
}

public struct M3UParseResult: Sendable {
    /// 同名合并后的频道（主地址 + alternatives）
    public var channels: [ParsedChannel] = []
    /// 去重排序后的分组名（nil 分组不入列，UI 以「未分组」呈现）
    public var groups: [String] = []
    public var rawCount: Int = 0
    /// 被同名合并吸收的条目数
    public var mergedCount: Int = 0
}

public enum M3UParseError: Error, CustomStringConvertible {
    case unreadableFile(String)

    public var description: String {
        switch self {
        case .unreadableFile(let path): return "无法读取文件：\(path)"
        }
    }
}

/// m3u/m3u8/txt 解析器（P0-2）。
/// 支持：#EXTINF 全属性（tvg-id/tvg-name/tvg-logo/group-title/catchup*）、#EXTGRP、
/// #EXTVLCOPT/#KODIPROP http-* 头、txt 行格式（name,url 或纯 url）、同名同组自动合并。
public enum M3UParser {

    public static func parseFile(_ url: URL) throws -> M3UParseResult {
        guard let data = try? Data(contentsOf: url) else { throw M3UParseError.unreadableFile(url.path) }
        let text = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .isoLatin1)
            ?? String(decoding: data, as: UTF8.self)
        return parse(text: text)
    }

    public static func parse(text: String) -> M3UParseResult {
        var result = M3UParseResult()
        let isM3U = text.contains("#EXTINF") || text.contains("#EXTM3U")

        var pendingName = ""
        var pendingAttrs: [String: String] = [:]
        var pendingDuration: Int?
        var pendingGroup: String?
        var pendingHeaders: [String: String] = [:]

        func commit(name: String, url: String, attrs: [String: String],
                    duration: Int?, group: String?, headers: [String: String]) {
            guard !url.isEmpty else { return }
            result.rawCount += 1
            let resolvedName = !name.isEmpty ? name : (attrs["tvg-name"] ?? defaultName(forURL: url))
            // group-title 属性优先，#EXTGRP 兜底
            let resolvedGroup = attrs["group-title"] ?? group
            var channel = ParsedChannel(
                name: resolvedName, url: url,
                tvgID: attrs["tvg-id"], tvgLogo: attrs["tvg-logo"],
                groupTitle: resolvedGroup, duration: duration,
                httpHeaders: headers,
                catchupSource: attrs["catchup-source"],
                catchupDays: attrs["catchup-days"].flatMap(Int.init)
            )
            merge(&result, &channel)
        }

        for rawLine in text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }

            if line.hasPrefix("#") {
                if isM3U {
                    if line.hasPrefix("#EXTINF:") {
                        let (duration, name, attrs) = parseExtInf(String(line.dropFirst("#EXTINF:".count)))
                        pendingDuration = duration
                        pendingName = name
                        pendingAttrs = attrs
                    } else if line.hasPrefix("#EXTGRP:") {
                        pendingGroup = String(line.dropFirst("#EXTGRP:".count)).trimmingCharacters(in: .whitespaces)
                    } else if line.hasPrefix("#EXTVLCOPT:") {
                        applyDirectiveOption(String(line.dropFirst("#EXTVLCOPT:".count)), into: &pendingHeaders)
                    } else if line.hasPrefix("#KODIPROP:") {
                        applyDirectiveOption(String(line.dropFirst("#KODIPROP:".count)), into: &pendingHeaders)
                    }
                }
                continue
            }

            if isM3U {
                commit(name: pendingName, url: line, attrs: pendingAttrs,
                       duration: pendingDuration, group: pendingGroup, headers: pendingHeaders)
                pendingName = ""
                pendingAttrs = [:]
                pendingDuration = nil
                pendingGroup = nil
                pendingHeaders = [:]
            } else {
                // txt：`名称,地址` 或纯地址
                if let comma = line.firstIndex(of: ","),
                   !line[line.startIndex..<comma].contains("://") {
                    let name = String(line[line.startIndex..<comma]).trimmingCharacters(in: .whitespaces)
                    let url = String(line[line.index(after: comma)...]).trimmingCharacters(in: .whitespaces)
                    commit(name: name, url: url, attrs: [:], duration: nil, group: nil, headers: [:])
                } else {
                    commit(name: "", url: line, attrs: [:], duration: nil, group: nil, headers: [:])
                }
            }
        }

        result.groups = Array(Set(result.channels.compactMap(\.groupTitle))).sorted()
        return result
    }

    // MARK: - 内部工具

    /// 批量同名同组合并（供解析器与旧库迁移共用）
    public static func mergeAll(_ channels: [ParsedChannel]) -> M3UParseResult {
        var result = M3UParseResult()
        var working = channels
        for channel in working {
            result.rawCount += 1
            var copy = channel
            merge(&result, &copy)
        }
        result.groups = Array(Set(result.channels.compactMap(\.groupTitle))).sorted()
        return result
    }

    /// 同名同组合并：首条为主频道，其余进 alternatives（对齐 APTV「自动合并相同名称的频道」）
    private static func merge(_ result: inout M3UParseResult, _ channel: inout ParsedChannel) {
        let key = "\(channel.groupTitle ?? "")\u{1}\(channel.name)"
        if let index = result.channels.firstIndex(where: { mergeKey($0) == key }) {
            result.channels[index].alternatives.append(channel.url)
            result.mergedCount += 1
        } else {
            result.channels.append(channel)
        }
    }

    private static func mergeKey(_ channel: ParsedChannel) -> String {
        "\(channel.groupTitle ?? "")\u{1}\(channel.name)"
    }

    /// `#EXTINF:-1 tvg-id="x" group-title="y",名称` 或 `#EXTINF:-1,名称 tvg-id="x"` 两种排列通吃：
    /// 时长取首段整数；其余文本用属性掩码剥离，非属性残留即名称。
    private static func parseExtInf(_ body: String) -> (duration: Int?, name: String, attrs: [String: String]) {
        var rest = Substring(body)
        var duration: Int?
        if let boundary = body.firstIndex(where: { $0 == " " || $0 == "," }) {
            duration = Int(body[body.startIndex..<boundary])
            rest = body[body.index(after: boundary)...]
        } else {
            duration = Int(body)
            rest = ""
        }

        let regex = /([A-Za-z0-9_-]+)\s*=\s*"([^"]*)"/
        var attrs: [String: String] = [:]
        var covered: [Range<String.Index>] = []
        for match in rest.matches(of: regex) {
            attrs[match.output.1.lowercased()] = String(match.output.2)
            covered.append(match.range)
        }
        var leftover = ""
        var cursor = rest.startIndex
        for range in covered {
            leftover += rest[cursor..<range.lowerBound]
            cursor = range.upperBound
        }
        leftover += rest[cursor..<rest.endIndex]
        let name = leftover.trimmingCharacters(in: .whitespaces)
            .trimmingCharacters(in: CharacterSet(charactersIn: ","))
        return (duration, name, attrs)
    }

    private static func applyDirectiveOption(_ option: String, into headers: inout [String: String]) {
        guard let equals = option.firstIndex(of: "=") else { return }
        let key = String(option[option.startIndex..<equals]).trimmingCharacters(in: .whitespaces).lowercased()
        let value = String(option[option.index(after: equals)...]).trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty else { return }
        switch key {
        case "http-header", "headers":
            headers["http-header"] = value
        case "http-referrer", "referrer":
            headers["http-referrer"] = value
        case "http-user-agent", "user-agent":
            headers["http-user-agent"] = value
        default:
            break
        }
    }

    private static func defaultName(forURL url: String) -> String {
        let base = url.split(whereSeparator: { $0 == "?" || $0 == "#" }).first.map(String.init) ?? url
        let name = (base as NSString).lastPathComponent
        return (name as NSString).deletingPathExtension.isEmpty
            ? name
            : (name as NSString).deletingPathExtension
    }
}
