import XCTest
@testable import BTvod

/// 网络探针（非 CI 稳定：无网络/站方变更时人工判读输出）：
/// Pornhub Widget 站源 loadHot → loadDetail 全链路
final class PornhubNetworkProbeTests: XCTestCase {

    func testLoadHotThenDetail() throws {
        let path = "/Volumes/E/telegram/Pornhub_TuT.js"
        guard FileManager.default.fileExists(atPath: path) else {
            throw XCTSkip("站源文件不在：\(path)")
        }
        let source = try String(contentsOfFile: path, encoding: .utf8)
        // 走默认堆上限（256MB）——验证默认值对详情页足够
        let runtime = try JsSpiderRuntime(source: source)
        let hot: String
        let detail: String
        do {
            hot = try runtime.callAsyncGlobal("loadHot", arguments: ["{\"page\":1}"])
        } catch {
            throw XCTSkip("网络/站源不可用：\(error)")
        }
        print("PROBE HOT:", hot.prefix(400))
        guard let array = try? JSONSerialization.jsonObject(with: Data(hot.utf8)) as? [[String: Any]],
              let id = array.first?["id"] as? String, !id.isEmpty else {
            print("PROBE HOT-UNPARSED:", hot.prefix(400))
            return
        }
        do {
            detail = try runtime.callAsyncGlobal("loadDetail", arguments: [id])
        } catch {
            throw XCTSkip("loadDetail 调用失败：\(error)")
        }
        print("PROBE DETAIL:", detail.prefix(500))
        let object = try? JSONSerialization.jsonObject(with: Data(detail.utf8)) as? [String: Any]
        print("PROBE DETAIL-ERROR:", object?["error"] ?? "none",
              "TITLE:", object?["title"] ?? "none")
        XCTAssertNil(object?["error"], "详情页解析不应报错：\(object?["error"] ?? "")")
        XCTAssertNotNil(object?["title"], "详情页应含标题")
    }
}
