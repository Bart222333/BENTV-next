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

    public init(detail: MaccmsDetailResponse.Item) {
        id = detail.vod_id.raw
        name = detail.vod_name
        subtitle = detail.vod_sub
        // maccms 简介为 HTML，剥标签留纯文本
        summary = detail.vod_content?
            .replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        tag = detail.vod_tag
        year = detail.vod_year
        picURL = detail.vod_pic.flatMap { $0.isEmpty ? nil : URL(string: $0) }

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
