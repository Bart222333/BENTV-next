import XCTest
import Network
@testable import BTPlayer

/// HLS 本地代理端到端集成测试：测试源站（NWListener）→ filteredURL 开会话 →
/// 拉取过滤清单（广告分片被删、剩余链接改写到代理）→ 拉取改写后的分片（透传回源）。
final class HLSAdblockProxyIntegrationTests: XCTestCase {

    private final class OriginServer: @unchecked Sendable {
        let listener: NWListener
        let ready = DispatchSemaphore(value: 0)
        private(set) var port: UInt16 = 0
        private let lock = NSLock()
        private var served: [String] = []

        init() throws {
            listener = try NWListener(using: .tcp, on: 0)
            listener.newConnectionHandler = { [weak self] connection in
                self?.handle(connection)
            }
            listener.stateUpdateHandler = { [weak self] state in
                if case .ready = state {
                    self?.port = self?.listener.port?.rawValue ?? 0
                    self?.ready.signal()
                }
            }
            listener.start(queue: DispatchQueue(label: "test.origin"))
            _ = ready.wait(timeout: .now() + 5)
        }

        var servedPaths: [String] {
            lock.lock()
            defer { lock.unlock() }
            return served
        }

        private func handle(_ connection: NWConnection) {
            connection.start(queue: DispatchQueue(label: "test.origin.conn"))
            var data = Data()
            func readLoop() {
                connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) {
                    chunk, _, _, _ in
                    guard let chunk, !chunk.isEmpty else {
                        self.respond(connection, data: data)
                        return
                    }
                    data.append(chunk)
                    if data.range(of: Data("\r\n\r\n".utf8)) != nil {
                        self.respond(connection, data: data)
                    } else {
                        readLoop()
                    }
                }
            }
            readLoop()
        }

        private func respond(_ connection: NWConnection, data: Data) {
            guard let head = String(data: data, encoding: .utf8),
                  let requestLine = head.split(separator: "\r\n").first else {
                connection.cancel()
                return
            }
            let parts = requestLine.split(separator: " ")
            guard parts.count >= 2 else { connection.cancel(); return }
            let path = String(parts[1])
            lock.lock()
            served.append(path)
            lock.unlock()

            var body = Data()
            if path.contains("/ads/") {
                body = Data("AD-SEGMENT".utf8)
            } else if path.contains("/main/") {
                body = Data("MAIN-SEGMENT".utf8)
            } else if path.hasSuffix(".m3u8") {
                body = Data(playlist(port: port).utf8)
            }
            let headBytes = "HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\n"
                + "Content-Length: \(body.count)\r\nConnection: close\r\n\r\n"
            var payload = Data(headBytes.utf8)
            payload.append(body)
            connection.send(content: payload, contentContext: .finalMessage,
                            isComplete: true,
                            completion: .contentProcessed { _ in connection.cancel() })
        }

        private func playlist(port: UInt16) -> String {
            """
            #EXTM3U
            #EXT-X-VERSION:3
            #EXT-X-TARGETDURATION:10
            #EXT-X-MEDIA-SEQUENCE:0
            #EXTINF:5.000,
            http://127.0.0.1:\(port)/main/1.ts
            #EXTINF:5.000,
            http://127.0.0.1:\(port)/ads/2.ts
            #EXTINF:5.000,
            http://127.0.0.1:\(port)/main/3.ts
            #EXTINF:5.000,
            http://127.0.0.1:\(port)/main/4.ts
            #EXT-X-ENDLIST
            """
        }
    }

    func testEndToEndFilteredPlayback() async throws {
        let origin = try OriginServer()
        XCTAssertGreaterThan(origin.port, 0)

        let rulesData = Data("""
        {"enabled": true, "legacy": false, "hlsRules": [{
          "id": "test-ad", "playlistHostRegex": [".*"],
          "segmentUrlRegex": ["/ads/"], "minimumSignals": 1}]}
        """.utf8)

        let localURL = HLSAdblockProxy.shared.filteredURL(
            for: "http://127.0.0.1:\(origin.port)/playlist.m3u8",
            headers: ["User-Agent": "BENTV-Test"],
            rulesData: rulesData)
        let unwrappedURL = try XCTUnwrap(localURL)
        XCTAssertTrue(unwrappedURL.contains("/bentv/hls/media/"))

        // 拉取过滤清单：广告分片被删，剩余链接全部改写到代理句柄
        let (manifestData, _) = try await URLSession.shared.data(
            from: URL(string: unwrappedURL)!)
        let manifest = try XCTUnwrap(String(data: manifestData, encoding: .utf8))
        XCTAssertTrue(manifest.hasPrefix("#EXTM3U"))
        XCTAssertFalse(manifest.contains("/ads/2.ts"), "广告分片应被移除：\(manifest)")
        XCTAssertFalse(manifest.contains("http://127.0.0.1:\(origin.port)/main/"),
                       "剩余链接应改写到代理：\(manifest)")
        XCTAssertTrue(manifest.contains("/bentv/hls/media/"))
        let segmentLines = manifest.split(separator: "\n")
            .filter { !$0.hasPrefix("#") && !$0.isEmpty }
        XCTAssertEqual(segmentLines.count, 3, "应余 3 个正片分片")

        // 逐个拉取改写后的分片：代理透传回源
        for line in segmentLines {
            let segmentURL = try XCTUnwrap(URL(string: String(line)))
            let (segmentData, _) = try await URLSession.shared.data(from: segmentURL)
            XCTAssertEqual(String(data: segmentData, encoding: .utf8), "MAIN-SEGMENT")
        }

        // 源站确实收到过回源请求（清单 + 3 分片）
        let served = origin.servedPaths
        XCTAssertTrue(served.contains { $0.hasSuffix(".m3u8") })
        XCTAssertTrue(served.filter { $0.contains("/main/") }.count >= 3)
    }

    func testNonM3U8UrlStillProxiedAsPassthrough() async throws {
        // 直接对非清单地址开会话：root 链接按 media 透传（fail-open 语义）
        let origin = try OriginServer()
        let localURL = HLSAdblockProxy.shared.filteredURL(
            for: "http://127.0.0.1:\(origin.port)/main/9.ts",
            headers: [:],
            rulesData: Data(#"{"enabled": true, "hlsRules": []}"#.utf8))
        let unwrappedURL = try XCTUnwrap(localURL)
        let (data, _) = try await URLSession.shared.data(from: URL(string: unwrappedURL)!)
        XCTAssertEqual(String(data: data, encoding: .utf8), "MAIN-SEGMENT")
    }
}
