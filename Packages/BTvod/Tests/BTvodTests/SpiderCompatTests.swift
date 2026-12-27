import XCTest
@testable import BTvod

/// Widget 兼容层验证：mini cheerio 选择器 + async Promise 泵送（离线样例）
final class WidgetCompatTests: XCTestCase {

    private func runtime() throws -> JsSpiderRuntime {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/widget_probe.js")
        return try JsSpiderRuntime(source: try String(contentsOf: url, encoding: .utf8))
    }

    func testMiniCheerioSelectors() throws {
        let runtime = try runtime()
        let json = try runtime.callGlobal("probeSync")
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
        )
        XCTAssertEqual(object["t"] as? String, "Hello")
        XCTAssertEqual(object["og"] as? String, "OGTitle")
        XCTAssertEqual(object["n"] as? Int, 2)
    }

    func testAsyncFunctionPromisePumping() throws {
        let runtime = try runtime()
        let json = try runtime.callAsyncGlobal("probeAsync", arguments: ["{\"page\": 3}"])
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
        )
        XCTAssertEqual(object["async"] as? Bool, true)
        XCTAssertEqual(object["page"] as? Int, 3)
    }

    func testMissingGlobalFunctionThrows() throws {
        let runtime = try runtime()
        XCTAssertThrowsError(try runtime.callAsyncGlobal("nope"))
    }
}

/// Python spider sidecar 验证（离线探针 + 真实红果脚本启动）
final class PythonSpiderRuntimeTests: XCTestCase {

    private func fixture(_ name: String, _ ext: String) throws -> String {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures")
            .appendingPathComponent("\(name).\(ext)")
        return url.path
    }

    func testProbeSpiderProtocol() throws {
        let runtime = try PythonSpiderRuntime(scriptPath: try fixture("pyspider_probe", "py"))
        let home = try runtime.call("homeContent", arguments: ["{}"])
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(home.utf8)) as? [String: Any]
        )
        let classes = try XCTUnwrap(object["class"] as? [[String: Any]])
        XCTAssertEqual(classes.first?["type_name"] as? String, "probe")

        let search = try runtime.call("searchContent", arguments: ["x", "", "1"])
        let searchObject = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(search.utf8)) as? [String: Any]
        )
        let list = try XCTUnwrap(searchObject["list"] as? [[String: Any]])
        XCTAssertEqual(list.first?["vod_name"] as? String, "probe-x")

        let play = try runtime.call("playerContent", arguments: ["线路", "http://a/1.m3u8", "{}"])
        let playObject = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(play.utf8)) as? [String: Any]
        )
        XCTAssertEqual(playObject["url"] as? String, "http://a/1.m3u8")
    }

    func testRealHongguoSpiderLaunches() throws {
        let runtime = try PythonSpiderRuntime(scriptPath: try fixture("hongguo_local_fixed", "py"))
        // 红果 homeContent 离线返回空 class/list（数据内嵌，无需网络）
        let home = try runtime.call("homeContent", arguments: ["{}"])
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(home.utf8)) as? [String: Any]
        )
        XCTAssertNotNil(object["list"])
    }
}
