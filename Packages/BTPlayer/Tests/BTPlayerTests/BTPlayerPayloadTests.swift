import XCTest
@testable import BTPlayer

/// 播放窗口载荷编解码（单实例共享窗口模式的状态恢复基础）
final class BTPlayerPayloadTests: XCTestCase {

    func testPayloadCodableRoundTrip() throws {
        let payload = BTPlayerPayload(
            url: "https://example.com/live/1.m3u8",
            title: "测试频道 · 1",
            headers: ["User-Agent": "BENTV", "Referer": "https://example.com"]
        )
        let data = try JSONEncoder().encode(payload)
        let decoded = try JSONDecoder().decode(BTPlayerPayload.self, from: data)
        XCTAssertEqual(decoded.url, payload.url)
        XCTAssertEqual(decoded.title, payload.title)
        XCTAssertEqual(decoded.headers, payload.headers)
    }

    func testPayloadDefaultHeadersEmpty() {
        let payload = BTPlayerPayload(url: "https://a/b.mp4", title: "t")
        XCTAssertTrue(payload.headers.isEmpty)
    }
}
