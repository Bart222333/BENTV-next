import XCTest
@testable import BTCore

final class M3UParserTests: XCTestCase {

    func testBasicExtInfWithAttributes() throws {
        let text = """
        #EXTM3U
        #EXTINF:-1 tvg-id="cctv1" tvg-logo="http://logo/cctv1.png" group-title="央视",CCTV-1 综合
        http://stream.example.com/cctv1.m3u8
        """
        let result = M3UParser.parse(text: text)
        XCTAssertEqual(result.channels.count, 1)
        let channel = try XCTUnwrap(result.channels.first)
        XCTAssertEqual(channel.name, "CCTV-1 综合")
        XCTAssertEqual(channel.tvgID, "cctv1")
        XCTAssertEqual(channel.tvgLogo, "http://logo/cctv1.png")
        XCTAssertEqual(channel.groupTitle, "央视")
        XCTAssertEqual(channel.url, "http://stream.example.com/cctv1.m3u8")
        XCTAssertEqual(result.groups, ["央视"])
    }

    func testExtGrpAppliesToNextChannel() throws {
        let text = """
        #EXTM3U
        #EXTGRP:卫视
        #EXTINF:-1,湖南卫视
        http://a/hn.m3u8
        """
        let result = M3UParser.parse(text: text)
        XCTAssertEqual(result.channels.first?.groupTitle, "卫视")
    }

    func testExtVLCoptHeadersAttachToNextChannelOnly() throws {
        let text = """
        #EXTM3U
        #EXTVLCOPT:http-user-agent=Mozilla/5.0
        #EXTVLCOPT:http-referrer=http://ref.example.com
        #EXTINF:-1,带带头
        http://a/1.m3u8
        #EXTINF:-1,不带
        http://a/2.m3u8
        """
        let result = M3UParser.parse(text: text)
        let first = try XCTUnwrap(result.channels.first { $0.name == "带带头" })
        let second = try XCTUnwrap(result.channels.first { $0.name == "不带" })
        XCTAssertEqual(first.httpHeaders["http-user-agent"], "Mozilla/5.0")
        XCTAssertEqual(first.httpHeaders["http-referrer"], "http://ref.example.com")
        XCTAssertTrue(second.httpHeaders.isEmpty)
    }

    func testSameNameSameGroupMerged() throws {
        let text = """
        #EXTM3U
        #EXTINF:-1 group-title="G",同名频道
        http://a/1.ts
        #EXTINF:-1 group-title="G",同名频道
        http://a/2.ts
        #EXTINF:-1 group-title="G",同名频道
        http://a/3.ts
        #EXTINF:-1 group-title="H",同名频道
        http://b/1.ts
        """
        let result = M3UParser.parse(text: text)
        XCTAssertEqual(result.channels.count, 2)
        let g = try XCTUnwrap(result.channels.first { $0.groupTitle == "G" })
        XCTAssertEqual(g.url, "http://a/1.ts")
        XCTAssertEqual(g.alternatives, ["http://a/2.ts", "http://a/3.ts"])
        XCTAssertEqual(result.mergedCount, 2)
    }

    func testEmptyExtInfNameFallsBackToTvgNameThenURL() throws {
        let text = """
        #EXTM3U
        #EXTINF:-1 tvg-name="备用名",
        http://host.example.com/path/video-01.m3u8
        #EXTINF:-1,
        http://host.example.com/other.ts
        """
        let result = M3UParser.parse(text: text)
        XCTAssertEqual(result.channels.first?.name, "备用名")
        XCTAssertEqual(result.channels.last?.name, "other")
    }

    func testTxtFormatNameCommaURL() throws {
        let text = """
        频道A,http://a/1.m3u8
        频道B,http://a/2.m3u8
        http://a/3.m3u8
        # 注释行
        """
        let result = M3UParser.parse(text: text)
        XCTAssertEqual(result.channels.count, 3)
        XCTAssertEqual(result.channels[0].name, "频道A")
        XCTAssertEqual(result.channels[1].url, "http://a/2.m3u8")
        XCTAssertEqual(result.channels[2].name, "3") // 纯地址回退 URL 尾段
    }

    func testCatchupAttributesParsed() throws {
        let text = """
        #EXTM3U
        #EXTINF:-1 catchup="default" catchup-source="http://a/catchup/{Ymd}/1.ts" catchup-days="3",回看台
        http://a/live.m3u8
        """
        let result = M3UParser.parse(text: text)
        let channel = try XCTUnwrap(result.channels.first)
        XCTAssertEqual(channel.catchupSource, "http://a/catchup/{Ymd}/1.ts")
        XCTAssertEqual(channel.catchupDays, 3)
    }

    func testNormalizeAddress() throws {
        XCTAssertEqual(SubscriptionService.normalizeAddress("15.204.105.50:25461/live/x.ts"),
                       "https://15.204.105.50:25461/live/x.ts")
        XCTAssertEqual(SubscriptionService.normalizeAddress(" http://a.b/c.m3u8 "), "http://a.b/c.m3u8")
    }
}
