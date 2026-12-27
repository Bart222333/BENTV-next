import Foundation
import SwiftData

// 数据模型定稿见《BENTV-重写技术方案》§4.3。
// 语义与旧 Core Data 库（private.sqlite：ZCONFIG/ZFAVORITE/ZRECENTLYPLAY/ZPROXY）1:1 兼容，
// 物理建模现代化：收藏/最近播放并入 Channel，EPG 单地址升级为多源。

/// 订阅配置（对应旧 ZCONFIG）。kind：localFile=本地 m3u/txt，remoteURL=远端订阅。
@Model
public final class Subscription {
    public var title: String = ""
    public var kindRaw: String = "localFile"
    public var sourcePath: String?
    /// 单地址（兼容旧 ZREMOTEURL 单值语义）
    public var remoteURL: String?
    /// P1-15 单配置多地址聚合
    public var remoteURLs: [String] = []
    public var username: String?
    public var password: String?
    public var httpHeaders: [String: String] = [:]
    public var epgURLs: [String] = []
    public var catchupTemplate: String?
    public var autoRefresh: Bool = false
    public var refreshIntervalMinutes: Int = 60
    public var autoRefreshPreview: Bool = false
    public var enabled: Bool = true
    /// 当前使用配置（排他，对应旧版 selectConfigId）
    public var isSelected: Bool = false
    /// 自动刷新上次执行时间（调度器判据）
    public var lastRefreshedAt: Date?
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()

    @Relationship(deleteRule: .cascade, inverse: \Channel.subscription)
    public var channels: [Channel] = []

    public init() {}

    public var kind: Kind {
        get { Kind(rawValue: kindRaw) ?? .localFile }
        set { kindRaw = newValue.rawValue }
    }

    public enum Kind: String, Codable, CaseIterable {
        case localFile
        case remoteURL
        case singleChannel
        /// 旧版 BENTV 库迁移产物（M2）
        case legacy

        public var icon: String {
            switch self {
            case .localFile: "doc.text"
            case .remoteURL: "link"
            case .singleChannel: "plus.bubble"
            case .legacy: "clock.arrow.circlepath"
            }
        }

        public var label: String {
            switch self {
            case .localFile: "本地文件"
            case .remoteURL: "远程订阅"
            case .singleChannel: "单频道"
            case .legacy: "旧版迁移"
            }
        }
    }

    /// 订阅管理列表副标题行
    public var summaryLine: String {
        var parts = [kind.label, "\(channels.count) 频道"]
        if let address = remoteURL ?? remoteURLs.first {
            parts.append(address)
        } else if let path = sourcePath {
            parts.append((path as NSString).lastPathComponent)
        }
        return parts.joined(separator: " · ")
    }
}

/// 频道。收藏（favoriteRank）与最近播放（lastPlayedAt）并入本实体，
/// 备选频道 alternatives 支持组内与跨源同名合并（P1-15）。
@Model
public final class Channel {
    public var name: String = ""
    public var tvgID: String?
    public var tvgLogo: String?
    public var groupTitle: String?
    public var url: String = ""
    /// 频道级 HTTP 头覆盖（对应旧表 ZHTTPHEADER/ZHTTPREFERRER/ZHTTPUSERAGENT 能力）
    public var httpHeaders: [String: String] = [:]
    public var alternatives: [String] = []
    /// nil = 非收藏；非 nil = 收藏排序
    public var favoriteRank: Int?
    public var lastPlayedAt: Date?

    /// 播放请求头：频道级优先、订阅级兜底合并。
    /// 订阅级 User-Agent 等既用于 m3u 拉取也须用于频道播放——
    /// 例：ottiptv（肥羊）流媒体按 UA 白名单放行，UA 不对回「测试源」公告视频
    public var effectivePlaybackHeaders: [String: String] {
        var merged = subscription?.httpHeaders ?? [:]
        for (key, value) in httpHeaders { merged[key] = value }
        return merged
    }

    public var subscription: Subscription?

    public init() {}
}

/// P1-16 网站源（webHome）
@Model
public final class WebSite {
    public var name: String = ""
    public var url: String = ""
    public var enabled: Bool = true
    public var sortOrder: Int = 0

    public init() {}
}

/// P1-17 TVBox JSON 配置订阅
@Model
public final class TvBoxConfig {
    public var title: String = ""
    public var sourceURL: String?
    public var sourcePath: String?
    public var enabled: Bool = true

    @Relationship(deleteRule: .cascade, inverse: \TvBoxSite.config)
    public var sites: [TvBoxSite] = []

    public init() {}
}

/// TVBox 站点条目。type：1/2=HTTP API 站，3=Spider（js/py/jar），4=Jar（暂缓）。
@Model
public final class TvBoxSite {
    public var key: String = ""
    public var name: String = ""
    public var type: Int = 3
    public var api: String = ""
    public var ext: String?
    /// webHome 首页（FongMi homePage/home_page/webHome/web_home 字段归一）
    public var homePageURL: String?
    public var enabled: Bool = true
    public var sortOrder: Int = 0

    public var config: TvBoxConfig?

    public init() {}
}

/// 代理配置（对应旧 ZPROXY）
@Model
public final class ProxyConfig {
    /// http / socks5
    public var type: String = "http"
    public var host: String = ""
    public var port: Int = 0
    public var username: String?
    public var password: String?

    public init() {}
}

/// EPG 节目条目（XMLTV 解析入库，M3 实装写入逻辑）
@Model
public final class EPGProgram {
    public var channel: Channel?
    public var start: Date = Date()
    public var end: Date = Date()
    public var title: String = ""
    public var summary: String?
    public var iconURL: String?

    public init() {}
}

/// 播放历史记录（点播/网站面；直播频道沿用 Channel.lastPlayedAt）。
/// headers 随记录保存——最近播放一键重播可复现站点头（CDN 403 防护）。
/// siteAPI/vodID/picURL/seriesTitle 为点播回定位信息——最近播放行收藏用
///（旧记录为空 → 不显示收藏菜单；网站面记录无 vodID 同样不显示）。
@Model
public final class PlayRecord {
    public var title: String = ""
    public var url: String = ""
    /// 来源标签（站源名 / 「网站·站点名」），列表副标题展示
    public var sourceLabel: String = ""
    public var headers: [String: String] = [:]
    public var playedAt: Date = Date()
    /// 站源 api（本地路径或 URL）——收藏回跳定位键
    public var siteAPI: String = ""
    public var vodID: String = ""
    public var picURL: String = ""
    /// 纯作品名（title 为「作品 · 集名」；收藏标题用纯作品名）
    public var seriesTitle: String = ""

    public init() {}
}

/// 点播收藏（收藏面；直播频道收藏沿用 Channel.favoriteRank）。
/// siteAPI 用于回定位站源重开详情；(siteAPI, vodID) 去重。
@Model
public final class VodFavorite {
    public var title: String = ""
    public var picURL: String = ""
    /// 备注行（年份/标签或站点备注）
    public var remarks: String = ""
    public var siteName: String = ""
    /// 站源 api（本地路径或 URL）——收藏回跳重开详情的定位键
    public var siteAPI: String = ""
    public var vodID: String = ""
    public var favoritedAt: Date = Date()

    public init() {}
}
