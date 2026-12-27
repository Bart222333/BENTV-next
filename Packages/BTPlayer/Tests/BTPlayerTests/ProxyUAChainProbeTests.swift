import XCTest
@testable import BTPlayer

/// 一次性穿透探针：复刻 App 播放链全嵌套走查
/// （根清单 → 子清单/片段），逐层打印状态与首段，定位测试源在哪一跳出现
final class ProxyUAChainProbeTests: XCTestCase {
    func testProxyChainFullNesting() async throws {
        let channelURL = "https://live.ottiptv.cc/mg/608807423.m3u8?userid=7882000888&sign=2b31a584b466667dc89f591c4e7e58e26f85056a9ed33c0a7c5279b4b8d63c0baf2d99137b24d1dcc4355b2e6cc57f11cd958a4537bb4c2c3fe90d0362de7f9ae6b024f69b194144b8e58cca4fe54c45a5&auth_token=96a310f1c8b453c4744ed79aaf09b072"
        let rulesData = Data(#"{"enabled": true, "legacy": true, "hlsRules": []}"#.utf8)
        guard let root = HLSAdblockProxy.shared.filteredURL(
            for: channelURL, headers: ["User-Agent": "qqlive"], rulesData: rulesData) else {
            XCTFail("filteredURL nil")
            return
        }

        var current = root
        print("[chain] root=\(root)")
        for level in 0...2 {
            guard let requestURL = URL(string: current) else {
                print("[chain] L\(level) URL 解析失败: \(current.prefix(160))")
                break
            }
            var request = URLRequest(url: requestURL)
            request.timeoutInterval = 20
            request.setValue("BENTV/1.0 CFNetwork/1700.0.4 Darwin/25.1.0",
                             forHTTPHeaderField: "User-Agent")
            let (data, resp) = try await URLSession.shared.data(for: request)
            let http = (resp as? HTTPURLResponse)?.statusCode ?? -1
            let text = String(decoding: data, as: UTF8.self)
            let preview = level == 0 ? text : text.replacingOccurrences(of: "\n", with: "⏎ ")
            print("[chain] L\(level) HTTP \(http) | \(data.count)B | \(preview.prefix(700))")
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.hasPrefix("#EXTM3U") {
                let firstCode = text.first.flatMap { Int($0.asciiValue ?? 0) } ?? -1
                print("[chain] L\(level) 走查结束：非清单（首字符码 \(firstCode)）")
                break
            }
            let lines = text.split(whereSeparator: \.isNewline).map(String.init)
            guard let next = lines.first(where: { !$0.hasPrefix("#") && !$0.isEmpty }) else {
                print("[chain] L\(level) 走查结束：无非#行（\(lines.count) 行，首行「\(lines.first ?? "?")」）")
                break
            }
            print("[chain] L\(level) 下一跳: \(next.prefix(100))")
            if next.hasPrefix("http") {
                current = next
            } else if let baseURL = URL(string: current),
                      let resolved = URL(string: next, relativeTo: baseURL) {
                current = resolved.absoluteString
            } else {
                print("[chain] L\(level) 相对解析失败: \(next.prefix(120))")
                break
            }
        }
    }
}