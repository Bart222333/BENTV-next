import XCTest
@testable import BTPlayer

/// HLS 去广告清洗管线单测（离线 fixture；移植自 Arcane hls-adblock.cjs 行为对齐验证）
final class HLSAdblockCleanerTests: XCTestCase {

    private let base = URL(string: "https://v.example.com/play/manifest.m3u8")!

    /// 构造 VOD 清单（带 ENDLIST）：segments = (相对路径, 时长)
    private func vodManifest(_ segments: [(String, Double)]) -> String {
        var lines = [
            "#EXTM3U",
            "#EXT-X-VERSION:3",
            "#EXT-X-TARGETDURATION:10",
            "#EXT-X-MEDIA-SEQUENCE:0",
        ]
        for (path, duration) in segments {
            let durationText = String(format: "%.3f", duration)
            lines.append("#EXTINF:\(durationText),")
            lines.append("https://v.example.com/\(path)")
        }
        lines.append("#EXT-X-ENDLIST")
        return lines.joined(separator: "\n") + "\n"
    }

    private func ruleConfig(json: String) throws -> HLSAdblockConfig {
        let config = try XCTUnwrap(HLSAdblockConfigLoader.load(from: Data(json.utf8)))
        XCTAssertTrue(config.enabled)
        return config
    }

    // MARK: - 规则命中删除

    func testRuleBasedAdRemoval() throws {
        var segments: [(String, Double)] = []
        segments.append(("main/intro.ts", 5))
        segments.append(("ads/open1.ts", 30))
        segments.append(("ads/open2.ts", 30))
        for index in 1...8 { segments.append(("main/seg\(index).ts", 5)) }
        segments.append(("ads/mid.ts", 20))
        segments.append(("main/tail.ts", 5))

        let config = try ruleConfig(json: """
        {"enabled": true, "legacy": false, "hlsRules": [{
          "id": "ad-path", "enabledByDefault": true,
          "playlistHostRegex": [".*"],
          "segmentUrlRegex": ["(^|/)ads?/"],
          "minimumSignals": 1
        }]}
        """)
        let result = HLSAdblockCleaner.clean(base: base,
                                             text: vodManifest(segments), config: config)
        XCTAssertFalse(result.didFallback)
        XCTAssertEqual(result.removed.count, 3)
        XCTAssertFalse(result.text.contains("/ads/"))
        XCTAssertTrue(result.text.contains("main/intro.ts"))
        XCTAssertTrue(result.text.contains("main/tail.ts"))
        // 13 分片删 3（比例 0.23、时长 80s 均在护栏内），余 10
        XCTAssertEqual(result.text.split(separator: "\n").filter { $0.hasSuffix(".ts") }.count,
                       segments.count - result.removed.count)
        XCTAssertEqual(segments.count - result.removed.count, 10)
    }

    // MARK: - fail-open 护栏

    func testFailOpenOnExoticTags() throws {
        let text = vodManifest([("a.ts", 5), ("ads/b.ts", 5), ("c.ts", 5)])
            .replacingOccurrences(of: "#EXT-X-VERSION:3",
                                  with: "#EXT-X-VERSION:3\n#EXT-X-PART:DURATION=0.5,URI=\"p1.bin\"")
        let config = try ruleConfig(json: """
        {"enabled": true, "hlsRules": [{
          "id": "r", "playlistHostRegex": [".*"],
          "segmentUrlRegex": ["ads/"], "minimumSignals": 1}]}
        """)
        let result = HLSAdblockCleaner.clean(base: base, text: text, config: config)
        XCTAssertTrue(result.didFallback)
        XCTAssertEqual(result.text, text)
    }

    func testFailOpenOnOverRemoval() throws {
        // 8/10 命中 → 比例 > 0.35 → 原样放行（误删嫌疑）
        var segments: [(String, Double)] = []
        for index in 1...8 { segments.append(("ads/s\(index).ts", 5)) }
        segments.append(("main/x.ts", 5))
        segments.append(("main/y.ts", 5))
        let config = try ruleConfig(json: """
        {"enabled": true, "hlsRules": [{
          "id": "r", "playlistHostRegex": [".*"],
          "segmentUrlRegex": ["ads/"], "minimumSignals": 1}]}
        """)
        let text = vodManifest(segments)
        let result = HLSAdblockCleaner.clean(base: base, text: text, config: config)
        XCTAssertTrue(result.didFallback)
        XCTAssertEqual(result.text, text)
    }

    func testAesWithoutIVIsPreserved() throws {
        var text = vodManifest([("a.ts", 5), ("ads/b.ts", 5), ("c.ts", 5)])
        text = text.replacingOccurrences(of: "#EXT-X-VERSION:3", with: """
        #EXT-X-VERSION:3
        #EXT-X-KEY:METHOD=AES-128,URI="https://v.example.com/key.bin"
        """)
        let config = try ruleConfig(json: """
        {"enabled": true, "hlsRules": [{
          "id": "r", "playlistHostRegex": [".*"],
          "segmentUrlRegex": ["ads/"], "minimumSignals": 1}]}
        """)
        let result = HLSAdblockCleaner.clean(base: base, text: text, config: config)
        XCTAssertTrue(result.didFallback, "无显式 IV 的 AES-128 清单应原样放行")
    }

    // MARK: - legacy 启发式（结构分组少数派）

    func testLegacyStructuralMinority() throws {
        var segments: [(String, Double)] = []
        for index in 1...17 { segments.append(("main/s\(index).ts", 5)) }
        segments.append(("ads/a1.ts", 5))
        segments.append(("ads/a2.ts", 5))
        segments.append(("ads/a3.ts", 5))
        let config = try ruleConfig(json: #"{"enabled": true, "legacy": true, "hlsRules": []}"#)
        let result = HLSAdblockCleaner.clean(base: base,
                                             text: vodManifest(segments), config: config)
        XCTAssertFalse(result.didFallback)
        XCTAssertEqual(result.removed.count, 3)
        XCTAssertTrue(result.removed.allSatisfy { $0.rule == "hls.legacy-fallback" })
        XCTAssertFalse(result.text.contains("/ads/"))
    }

    // MARK: - 直播滑窗前缀约束

    func testLiveOnlyPrefixRemoval() throws {
        let config = try ruleConfig(json: """
        {"enabled": true, "hlsRules": [{
          "id": "r", "playlistHostRegex": [".*"],
          "segmentUrlRegex": ["ads/"], "minimumSignals": 1}]}
        """)
        // 广告在中间（非前缀）→ fallback 原样
        var liveLines = [
            "#EXTM3U", "#EXT-X-VERSION:3", "#EXT-X-TARGETDURATION:10",
            "#EXT-X-MEDIA-SEQUENCE:100",
            "#EXTINF:5.000,", "https://v.example.com/main/a.ts",
            "#EXTINF:5.000,", "https://v.example.com/ads/b.ts",
            "#EXTINF:5.000,", "https://v.example.com/main/c.ts",
        ]
        let middle = liveLines.joined(separator: "\n")
        let middleResult = HLSAdblockCleaner.clean(base: base, text: middle, config: config)
        XCTAssertTrue(middleResult.didFallback, "直播滑窗中段的广告不删（序号断裂）")

        // 广告在前缀 + 有 MEDIA-SEQUENCE → 删除且序号顺延
        //（5 分片删 1：比例 0.2 在 35% 护栏内）
        var prefixLines = [
            "#EXTM3U", "#EXT-X-VERSION:3", "#EXT-X-TARGETDURATION:10",
            "#EXT-X-MEDIA-SEQUENCE:100",
            "#EXTINF:5.000,", "https://v.example.com/ads/b.ts",
            "#EXTINF:5.000,", "https://v.example.com/main/c.ts",
            "#EXTINF:5.000,", "https://v.example.com/main/d.ts",
            "#EXTINF:5.000,", "https://v.example.com/main/e.ts",
            "#EXTINF:5.000,", "https://v.example.com/main/f.ts",
        ]
        let prefix = prefixLines.joined(separator: "\n")
        let prefixResult = HLSAdblockCleaner.clean(base: base, text: prefix, config: config)
        XCTAssertFalse(prefixResult.didFallback)
        XCTAssertEqual(prefixResult.removed.count, 1)
        XCTAssertTrue(prefixResult.text.contains("#EXT-X-MEDIA-SEQUENCE:101"))
    }

    // MARK: - 配置编译

    func testConfigCompilationSkipsInvalidRules() throws {
        let config = try XCTUnwrap(HLSAdblockConfigLoader.load(from: Data("""
        {"enabled": true, "legacy": true, "hlsRules": [
          {"id": "ok", "playlistHostSuffixes": ["example.com"],
           "segmentUrlRegex": ["ads/"], "minimumSignals": 1},
          {"id": "no-scope", "segmentUrlRegex": ["ads/"], "minimumSignals": 1},
          {"id": "disabled", "enabled": false, "playlistHostRegex": [".*"],
           "segmentUrlRegex": ["ads/"], "minimumSignals": 1},
          {"id": "bad-regex", "playlistHostRegex": [".*"],
           "segmentUrlRegex": ["***("], "minimumSignals": 1},
          {"id": "bad-signals", "playlistHostRegex": [".*"],
           "segmentUrlRegex": ["ads/"], "minimumSignals": 5}
        ]}
        """.utf8)))
        XCTAssertEqual(config.rules.count, 1)
        XCTAssertEqual(config.rules.first?.id, "ok")
        XCTAssertEqual(config.rules.first?.playlistSuffixes, ["example.com"])
    }

    func testDurationRuleSignals() throws {
        let config = try XCTUnwrap(HLSAdblockConfigLoader.load(from: Data("""
        {"enabled": true, "hlsRules": [{
          "id": "long", "playlistHostRegex": [".*"],
          "minDuration": 20, "maxDuration": 300, "minimumSignals": 1}]}
        """.utf8)))
        XCTAssertEqual(config.rules.count, 1)
        XCTAssertEqual(config.rules.first?.minDuration, 20)
        XCTAssertEqual(config.rules.first?.maxDuration, 300)
    }
}
