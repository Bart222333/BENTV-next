import XCTest
@testable import BTvod

/// M7 JS spider 运行时验证（真实样例：Jsnzkpg 配置内的 👖IPTV drpy .js 站源，含网络请求）
final class JsSpiderRuntimeTests: XCTestCase {

    private var source: String {
        get throws {
            let url = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .appendingPathComponent("Fixtures/spider.js")
            return try String(contentsOf: url, encoding: .utf8)
        }
    }

    func testFullSpiderLifecycle() throws {
        let runtime = try JsSpiderRuntime(source: source)

        let initResult = try runtime.call("init", arguments: ["{}"])
        XCTAssertFalse(initResult.isEmpty)

        // home → 分类列表
        let homeJSON = try runtime.call("home")
        let home = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(homeJSON.utf8)) as? [String: Any]
        )
        let classes = try XCTUnwrap(home["class"] as? [[String: Any]])
        XCTAssertFalse(classes.isEmpty, "home 应返回分类")
        let firstTypeId = try XCTUnwrap(classes.first?["type_id"] as? String)

        // homeVod → 首页列表
        let homeVodJSON = try runtime.call("homeVod")
        let homeVod = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(homeVodJSON.utf8)) as? [String: Any]
        )
        let vodList = try XCTUnwrap(homeVod["list"] as? [[String: Any]])
        XCTAssertFalse(vodList.isEmpty, "homeVod 应返回频道列表")

        // category 分页
        let categoryJSON = try runtime.call("category", arguments: [firstTypeId, "1", "", ""])
        let category = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(categoryJSON.utf8)) as? [String: Any]
        )
        XCTAssertNotNil(category["list"])

        // detail → 播放源（maccms 形状）
        let firstItem = try XCTUnwrap(vodList.first)
        let rawId = firstItem["vod_id"]
        let vodId: String
        if let text = rawId as? String {
            vodId = text
        } else if let value = rawId as? Int {
            vodId = String(value)
        } else {
            throw XCTSkip("样例列表项无 vod_id：\(rawId ?? "nil")")
        }
        let detailJSON = try runtime.call("detail", arguments: [vodId])
        let detail = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(detailJSON.utf8)) as? [String: Any]
        )
        let detailList = try XCTUnwrap(detail["list"] as? [[String: Any]])
        XCTAssertFalse(detailList.isEmpty)

        // play → 播放地址
        let playJSON = try runtime.call("play", arguments: [vodId, "", ""])
        XCTAssertFalse(playJSON.isEmpty)
    }

    func testBrokenScriptThrows() throws {
        XCTAssertThrowsError(
            try JsSpiderRuntime(source: "var x = ; syntax error")
        )
    }

    func testMissingSpiderExportsThrows() throws {
        let runtime = try JsSpiderRuntime(source: "var nothing = 1;")
        XCTAssertThrowsError(try runtime.call("home"))
    }
}
