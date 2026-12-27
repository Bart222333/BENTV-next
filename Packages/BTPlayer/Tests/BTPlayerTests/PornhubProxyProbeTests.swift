import XCTest
@testable import BTPlayer
@testable import BTvod

/// 网络探针：Pornhub 真实 m3u8 直连 vs 经 HLS 本地代理，定位播放链断点
final class PornhubProxyProbeTests: XCTestCase {

    func testDirectVsProxy() async throws {
        let path = "/Volumes/E/telegram/Pornhub_TuT.js"
        guard FileManager.default.fileExists(atPath: path) else {
            throw XCTSkip("站源文件不在：\(path)")
        }
        let source = try String(contentsOfFile: path, encoding: .utf8)
        let runtime = try JsSpiderRuntime(source: source)
        let hot = try await runtime.callAsyncGlobal("loadHot", arguments: ["{\"page\":1}"])
        guard let array = try? JSONSerialization.jsonObject(with: Data(hot.utf8)) as? [[String: Any]],
              let id = array.first?["id"] as? String else {
            throw XCTSkip("loadHot 无结果")
        }
        let resource = try await runtime.callAsyncGlobal("loadResource",
                                                   arguments: ["{\"id\":\"\(id)\",\"link\":\"\(id)\"}"])
        guard let sources = try? JSONSerialization.jsonObject(with: Data(resource.utf8)) as? [[String: Any]],
              let first = sources.first,
              let playURL = first["url"] as? String, !playURL.isEmpty,
              let headers = first["customHeaders"] as? [String: String] else {
            print("PROBE RESOURCE-UNPARSED:", resource.prefix(300))
            throw XCTSkip("loadResource 无可用源")
        }
        print("PROBE PLAY-URL:", playURL.prefix(160))
        print("PROBE HEADERS:", headers.keys.joined(separator: ","))

        // 1) 直连（播放器等效：带站点头）
        var direct = URLRequest(url: URL(string: playURL)!)
        for (k, v) in headers { direct.setValue(v, forHTTPHeaderField: k) }
        do {
            let (data, response) = try await URLSession.shared.data(for: direct)
            let http = response as? HTTPURLResponse
            let text = String(data: data.prefix(400), encoding: .utf8) ?? ""
            print("PROBE DIRECT:", http?.statusCode ?? -1,
                  http?.value(forHTTPHeaderField: "Content-Type") ?? "-",
                  text.prefix(120).replacingOccurrences(of: "\n", with: " "))
        } catch {
            print("PROBE DIRECT-FAIL:", error)
        }

        // 2) 经 HLS 代理（PlayerLaunch 等效）
        let rulesData = Data(#"{"enabled": true, "legacy": true, "hlsRules": []}"#.utf8)
        guard let localURL = HLSAdblockProxy.shared.filteredURL(
            for: playURL, headers: headers, rulesData: rulesData) else {
            print("PROBE PROXY: filteredURL nil")
            return
        }
        print("PROBE PROXY-URL:", localURL)
        var proxied = URLRequest(url: URL(string: localURL)!)
        for (k, v) in headers { proxied.setValue(v, forHTTPHeaderField: k) }
        do {
            let (data, response) = try await URLSession.shared.data(for: proxied)
            let http = response as? HTTPURLResponse
            let text = String(data: data.prefix(600), encoding: .utf8) ?? ""
            print("PROBE PROXY-STATUS:", http?.statusCode ?? -1)
            print("PROBE PROXY-BODY:", text.replacingOccurrences(of: "\n", with: " ").prefix(400))
            // 若为清单：检查链接是否已改写到代理
            if text.contains("#EXTM3U") {
                let rewritten = text.contains("/bentv/hls/media/")
                print("PROBE PROXY-REWRITTEN:", rewritten)
                // 全链路走查：root → variant → 分片，逐跳经代理取
                var currentURL = localURL
                for hop in 1...3 {
                    guard let hopURL = URL(string: currentURL) else { break }
                    var hopRequest = URLRequest(url: hopURL)
                    for (k, v) in headers { hopRequest.setValue(v, forHTTPHeaderField: k) }
                    let (hopData, hopResponse) = try await URLSession.shared.data(for: hopRequest)
                    let hopStatus = (hopResponse as? HTTPURLResponse)?.statusCode ?? -1
                    let hopText = String(data: hopData, encoding: .utf8) ?? ""
                    print("PROBE HOP\(hop):", hopStatus, "bytes:", hopData.count,
                          hopText.replacingOccurrences(of: "\n", with: " ").prefix(160))
                    if hopText.contains("URI=\"URI=") {
                        print("PROBE DOUBLED-URI= on hop\(hop)（改写状态机前缀越界）")
                    }
                    XCTAssertFalse(hopText.contains("URI=\"URI="),
                                   "URI= 属性不应双重替换：\(hopText.prefix(200))")
                    guard hopStatus == 200, !hopData.isEmpty else { break }
                    if hopText.contains("#EXTM3U") {
                        let next = hopText.split(separator: "\n")
                            .map(String.init)
                            .first { !$0.hasPrefix("#") && !$0.isEmpty }
                        guard let next else { break }
                        currentURL = next
                    } else {
                        break // 分片即终点
                    }
                }
            }
        } catch {
            print("PROBE PROXY-FAIL:", error)
        }
    }
}
