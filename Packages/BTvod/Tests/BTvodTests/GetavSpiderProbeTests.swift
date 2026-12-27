import XCTest
@testable import BTvod

/// getav.js（Rex Widget 模块）全链探针：列表→详情→播放线路，逐跳打印
final class GetavSpiderProbeTests: XCTestCase {
    func testGetavChain() async throws {
        let path = "/Volumes/E/telegram/getav.js"
        try XCTSkipIf(!FileManager.default.fileExists(atPath: path))
        let source = try String(contentsOfFile: path, encoding: .utf8)
        let runtime = try JsSpiderRuntime(source: source)
        _ = try? await runtime.call("init", arguments: ["{}"])

        let meta = try await runtime.callGlobal("__widgetMetadataJSON")
        print("[getav] meta: \(meta.prefix(160))")

        let list = try await runtime.callAsyncGlobal("loadList", arguments: ["{\"page\":1}"])
        print("[getav] loadList(\(list.count)B): \(list.prefix(240))")

        guard let data = list.data(using: .utf8),
              let array = try JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              let first = array.first,
              let id = (first["id"] as? String) ?? (first["id"] as? Int).map(String.init)
        else {
            print("[getav] loadList 无形态可解析条目，终止")
            return
        }
        let detail = try await runtime.callAsyncGlobal("loadDetail", arguments: [id])
        print("[getav] loadDetail(\(id)): \(detail.prefix(240))")

        let params = ["id": id, "link": id, "title": (first["title"] as? String) ?? ""]
        let paramsJSON = String(data: try JSONSerialization.data(withJSONObject: params),
                                encoding: .utf8) ?? "{}"
        let resource = try await runtime.callAsyncGlobal("loadResource", arguments: [paramsJSON])
        print("[getav] loadResource: \(resource.prefix(240))")
    }

    /// App 侧精确参数形态：category 常量注入 + page（VodView injectParamDefaults 产物）
    func testGetavWithAppShapedParams() async throws {
        let path = "/Volumes/E/telegram/getav.js"
        try XCTSkipIf(!FileManager.default.fileExists(atPath: path))
        let source = try String(contentsOfFile: path, encoding: .utf8)
        let runtime = try JsSpiderRuntime(source: source)
        _ = try? await runtime.call("init", arguments: ["{}"])
        let json = try await runtime.callAsyncGlobal(
            "loadList",
            arguments: ["{\"page\":1,\"category\":\"latest?sort=uploadDate\"}"])
        print("[getav] app-shaped loadList: \(json.count)B head=\(json.prefix(160))")
    }
}