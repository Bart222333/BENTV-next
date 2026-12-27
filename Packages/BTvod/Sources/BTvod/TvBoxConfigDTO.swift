import Foundation

/// TVBox/FongMi JSON 配置 DTO（P1-17，M6 实装解析链路；类型先钉死）。
/// 方言参考：FongMi/TV 与 motao123/webtv（见技术方案 §6.7/§6.8）。

/// ext 字段在 FongMi 系配置中既可是字符串也可是 JSON 对象，用宽松值类型承接。
public enum JSONValue: Decodable, Sendable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: JSONValue])
    case array([JSONValue])
    case null

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([String: JSONValue].self) {
            self = .object(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "无法解析的 JSON 值")
        }
    }
}

public struct TvBoxSiteDTO: Decodable, Sendable {
    public let key: String
    public let name: String
    public let type: Int?
    public let api: String?
    public let ext: JSONValue?
    /// webHome 首页：homePage / home_page / webHome / web_home 四种别名归一（对齐 WebHomeTV 语义）
    public let homePageURL: String?

    private enum CodingKeys: String, CodingKey {
        case key, name, type, api, ext
        case homePage
        case home_page
        case webHome
        case web_home
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        key = try container.decodeIfPresent(String.self, forKey: .key) ?? ""
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        type = try container.decodeIfPresent(Int.self, forKey: .type)
        api = try container.decodeIfPresent(String.self, forKey: .api)
        ext = try container.decodeIfPresent(JSONValue.self, forKey: .ext)
        homePageURL = try container.decodeIfPresent(String.self, forKey: .homePage)
            ?? container.decodeIfPresent(String.self, forKey: .home_page)
            ?? container.decodeIfPresent(String.self, forKey: .webHome)
            ?? container.decodeIfPresent(String.self, forKey: .web_home)
    }
}

public struct TvBoxConfigDTO: Decodable, Sendable {
    public let sites: [TvBoxSiteDTO]

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sites = try container.decodeIfPresent([TvBoxSiteDTO].self, forKey: .sites) ?? []
    }

    private enum CodingKeys: String, CodingKey {
        case sites
    }
}
