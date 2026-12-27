import XCTest
@testable import BTvod

/// 一次性计时探针（不入库常态跑）：Pornhub_TuT loadDetail 的网络/解析耗时分解
final class PornhubDetailTimingProbeTests: XCTestCase {
    func testLoadDetailTimingBreakdown() async throws {
        let spiderPath = "/Volumes/E/telegram/Pornhub_TuT.js"
        try XCTSkipIf(!FileManager.default.fileExists(atPath: spiderPath),
                      "spider 文件不在（外置盘未挂载）")
        let source = try String(contentsOfFile: spiderPath, encoding: .utf8)
        let runtime = try JsSpiderRuntime(source: source)
        _ = try? await runtime.call("init", arguments: ["{}"])

        let viewkey = "6ababf55a9f0f"
        let pageURL = URL(string: "https://www.pornhub.com/view_video.php?viewkey=\(viewkey)")!
        var req = URLRequest(url: pageURL)
        req.setValue("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36",
                     forHTTPHeaderField: "User-Agent")
        req.setValue("https://www.pornhub.com/", forHTTPHeaderField: "Referer")
        req.setValue("platform=pc; age_verified=1; accessAgeDisclaimerPH=1",
                     forHTTPHeaderField: "Cookie")

        let t0 = Date()
        let data: Data
        let http: Int
        do {
            let (fetched, resp) = try await URLSession.shared.data(for: req)
            data = fetched
            http = (resp as? HTTPURLResponse)?.statusCode ?? -1
        } catch {
            throw XCTSkip("网络波动，跳过计时探针：\(error)")
        }
        let netMs = Date().timeIntervalSince(t0) * 1000
        print("[probe] ① 裸网络 GET: \(Int(netMs))ms | HTTP \(http) | \(data.count) 字节")

        let t1 = Date()
        let json = try await runtime.callAsyncGlobal("loadDetail", arguments: [viewkey])
        let totalMs = Date().timeIntervalSince(t1) * 1000
        print("[probe] ② loadDetail 总耗时: \(Int(totalMs))ms | videoUrl \(json.contains("videoUrl") ? "✓" : "✗") | \(json.count) 字节")
        print("[probe] ③ 解析开销估算（②−①，含第二次同页网络）: ~\(Int(totalMs - netMs))ms")
    }
}