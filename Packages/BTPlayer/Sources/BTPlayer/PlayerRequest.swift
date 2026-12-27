import Foundation

/// M0 占位：M1 接入 KSPlayer（github.com/kingslay/KSPlayer，SPM 依赖，GPL-3.0）。
/// 本类型先钉死播放请求边界，M1 以 KSPlayer 封装替换实现，调用方接口不变。
public struct PlayerRequest: Sendable {
    public var url: String
    public var title: String
    public var headers: [String: String]

    public init(url: String, title: String = "", headers: [String: String] = [:]) {
        self.url = url
        self.title = title
        self.headers = headers
    }
}
