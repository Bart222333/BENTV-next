import Foundation

// M6 TVBox 站源（第一批：type=1/2 苹果 CMS HTTP API 站）。
// 方言基准：FongMi/CatVod 生态 maccms JSON（实测 lziapi/bfzy，见技术方案 §6.7）。

/// 容错 vod_id：maccms 返回整数，drpy .js spider 返回字符串（如 "分类$$$下标"）
public struct VodID: Decodable, Hashable, Sendable, CustomStringConvertible {
    public let raw: String

    public init(raw: String) { self.raw = raw }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let text = try? container.decode(String.self) {
            raw = text
        } else if let value = try? container.decode(Int.self) {
            raw = String(value)
        } else {
            raw = ""
        }
    }

    public var description: String { raw }
}

/// maccms `?ac=videolist` 列表响应
public struct MaccmsListResponse: Decodable, Sendable {
    public struct Item: Decodable, Sendable {
        public let vod_id: VodID
        public let vod_name: String
        public let type_id: Int?
        public let type_name: String?
        public let vod_pic: String?
        public let vod_remarks: String?
        public let vod_time: String?

        public var picURL: URL? {
            guard let vod_pic, !vod_pic.isEmpty else { return nil }
            return URL(string: vod_pic)
        }
    }

    public let code: Int?
    public let page: Int?
    public let pagecount: Int?
    public let total: Int?
    public let list: [Item]

    public init(code: Int?, page: Int?, pagecount: Int?, total: Int?, list: [Item]) {
        self.code = code
        self.page = page
        self.pagecount = pagecount
        self.total = total
        self.list = list
    }
}

/// maccms `?ac=detail&ids=` 详情响应
public struct MaccmsDetailResponse: Decodable, Sendable {
    public struct Item: Decodable, Sendable {
        public let vod_id: VodID
        public let vod_name: String
        public let vod_sub: String?
        public let vod_content: String?
        public let vod_play_from: String?
        public let vod_play_url: String?
        public let vod_pic: String?
        public let vod_tag: String?
        public let vod_year: String?
    }

    public let list: [Item]
}

/// HTML 实体解码（纯 Foundation 实现，覆盖常见命名实体与十进制/十六进制数字实体）
public func decodeHtmlEntities(_ raw: String) -> String {
    guard raw.contains("&") else { return raw }
    var text = raw
        .replacingOccurrences(of: "&amp;", with: "&")
        .replacingOccurrences(of: "&lt;", with: "<")
        .replacingOccurrences(of: "&gt;", with: ">")
        .replacingOccurrences(of: "&quot;", with: "\"")
        .replacingOccurrences(of: "&#39;", with: "'")
        .replacingOccurrences(of: "&#039;", with: "'")
        .replacingOccurrences(of: "&apos;", with: "'")
        .replacingOccurrences(of: "&nbsp;", with: " ")

    guard let regex = try? NSRegularExpression(pattern: "&#(x[0-9a-fA-F]+|[0-9]+);") else {
        return text
    }
    let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
    let matches = regex.matches(in: text, range: nsRange)
    for match in matches.reversed() {
        guard let fullRange = Range(match.range, in: text),
              let codeRange = Range(match.range(at: 1), in: text) else { continue }
        let codeToken = text[codeRange]
        let scalarValue: UInt32?
        if codeToken.hasPrefix("x") || codeToken.hasPrefix("X") {
            scalarValue = UInt32(codeToken.dropFirst(), radix: 16)
        } else {
            scalarValue = UInt32(codeToken, radix: 10)
        }
        if let scalarValue, let scalar = Unicode.Scalar(scalarValue) {
            text.replaceSubrange(fullRange, with: String(Character(scalar)))
        }
    }
    return text
}

/// 演员 / 频道标签（供详情页跳转演员主页）
public struct VodActor: Sendable, Hashable, Identifiable {
    public let name: String
    public let path: String
    public let kind: String

    public var id: String { path.isEmpty ? "\(kind):\(name)" : path }

    public init(name: String, path: String = "", kind: String = "actor") {
        self.name = name
        self.path = path
        self.kind = kind
    }
}

/// 解析后的剧集
public struct VodEpisode: Sendable, Hashable, Identifiable {
    public let sourceName: String
    public let episodeName: String
    public let url: String

    public var id: String { sourceName + "\u{1}" + episodeName + "\u{1}" + url }
}

/// 解析后的详情视图模型
public struct VodDetailModel: Sendable, Identifiable {
    public let id: String
    public let name: String
    public let subtitle: String?
    public let summary: String
    public let tag: String?
    public let year: String?
    public let picURL: URL?
    public let episodes: [VodEpisode]
    public let actors: [VodActor]

    public init(detail: MaccmsDetailResponse.Item, actors: [VodActor] = []) {
        id = detail.vod_id.raw
        name = decodeHtmlEntities(detail.vod_name)
        subtitle = detail.vod_sub.map { decodeHtmlEntities($0) }
        // maccms 简介为 HTML，先剥标签再解码实体
        let stripped = detail.vod_content?
            .replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        summary = decodeHtmlEntities(stripped)
        tag = detail.vod_tag
        year = detail.vod_year
        picURL = detail.vod_pic.flatMap { $0.isEmpty ? nil : URL(string: $0) }
        self.actors = actors

        // vod_play_from / vod_play_url：源以 $$$ 分隔；源内集以 # 分隔；集内 名称$地址
        let sources = (detail.vod_play_from ?? "").components(separatedBy: "$$$")
        let sourceBatches = (detail.vod_play_url ?? "").components(separatedBy: "$$$")
        var episodes: [VodEpisode] = []
        for (index, batch) in sourceBatches.enumerated() {
            let sourceName = index < sources.count && !sources[index].isEmpty
                ? sources[index]
                : "线路\(index + 1)"
            for episode in batch.components(separatedBy: "#") where !episode.isEmpty {
                guard let dollar = episode.firstIndex(of: "$") else { continue }
                let name = String(episode[episode.startIndex..<dollar])
                let url = String(episode[episode.index(after: dollar)...])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !url.isEmpty else { continue }
                episodes.append(VodEpisode(sourceName: sourceName,
                                           episodeName: name.isEmpty ? url : name,
                                           url: url))
            }
        }
        self.episodes = episodes
    }
}
