import Foundation
import BTCore
import BTPlayer

/// 统一直播/点播播放入口：HLS 去广告开启且地址形似 m3u8 时，
/// 先经本地代理生成过滤地址（Arcane hls-adblock 管线移植，见 BTPlayer/HLSAdblock*）；
/// fail-open——代理未就绪/规则缺失/地址不似 m3u8 一律回落原始地址。
@MainActor
enum PlayerLaunch {

    /// 去广告总开关（设置→视频；缺省视为开启）
    static var adblockEnabled: Bool {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: "bentv.hlsAdblock") != nil else { return true }
        return defaults.bool(forKey: "bentv.hlsAdblock")
    }

    /// 地址启发式：仅 m3u8 形态地址走代理（mp4 直链/已代理地址直通）
    static func looksLikeHLS(_ urlString: String) -> Bool {
        guard let url = URL(string: urlString) else { return false }
        if url.host == "127.0.0.1", url.path.contains("/bentv/hls/") { return false }
        let path = url.path.lowercased()
        if path.hasSuffix(".m3u8") || path.hasSuffix(".m3u") { return true }
        if let query = url.query, query.lowercased().contains("m3u8") { return true }
        return false
    }

    /// 生成播放载荷（含去广告预处理）；调用方随后设 payload + openWindow(id: "player")
    static func prepare(url: String, title: String,
                        headers: [String: String] = [:]) async -> BTPlayerPayload {
        print("[launch] \(title) headers="
              + headers.sorted { $0.key < $1.key }
                  .map { "\($0.key)=\($0.value)" }.joined(separator: ","))
        var finalURL = url
        // 代理判定：去广告开且 m3u8 形态 → 过滤+载头；
        // 去广告关但载荷带自定义头（UA/Referer/Cookie/Authorization）→ 仍走代理
        // 作纯载头通道（空规则透传不过滤）。根因：AVPlayer 内核直连用
        // AppleCoreMedia UA 且 options.userAgent 失效（判据服务器实测），
        // UA 白名单源站（ottiptv）直连必回测试源；代理 session 头可靠直达。
        let carriesHeaders = headers.keys.contains {
            ["user-agent", "referer", "cookie", "authorization"].contains($0.lowercased())
        }
        let shouldProxy = (adblockEnabled && looksLikeHLS(url)) || carriesHeaders
        if shouldProxy {
            let rulesData = adblockEnabled
                ? BTResources.hlsRulesData()
                : Data(#"{"enabled": true, "legacy": false, "hlsRules": []}"#.utf8)
            if let rulesData {
                // 监听器首启含信号量等待（≤5s），离开主 actor 执行
                let filtered = await Task.detached(priority: .utility) {
                    HLSAdblockProxy.shared.filteredURL(for: url, headers: headers,
                                                       rulesData: rulesData)
                }.value
                if let filtered, !filtered.isEmpty {
                    finalURL = filtered
                }
            }
        }
        print("[launch] proxied=\(finalURL != url) final=\(finalURL.prefix(110))")
        return BTPlayerPayload(url: finalURL, title: title, headers: headers)
    }
}
