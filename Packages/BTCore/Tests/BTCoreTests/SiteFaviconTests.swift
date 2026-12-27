import XCTest
@testable import BTCore

/// 站源图标域名推导验证（真实素材：Pornhub_TuT.js 域名分布 / hongguo_local_fixed.py 无 URL）
final class SiteFaviconTests: XCTestCase {

    func testHostFromURL() throws {
        XCTAssertEqual(SiteFavicon.host(from: "https://www.hongguo.com/"), "www.hongguo.com")
        XCTAssertEqual(SiteFavicon.host(from: "http://Example.com/path?q=1"), "example.com")
        // 本地裸路径无 scheme → nil（交给内容扫描/名称启发）
        XCTAssertNil(SiteFavicon.host(from: "/Volumes/E/telegram/Pornhub_TuT.js"))
        XCTAssertNil(SiteFavicon.host(from: nil))
    }

    func testHostFromSpiderContentsPrefersFrequentSiteDomain() {
        // 参照真实 Pornhub_TuT.js：t.me×2（基础设施）+ www.pornhub.com×5（站点域名）
        let contents = """
        description: "… | 频道：https://t.me/nostremby",
        site: "https://t.me/nostremby",
        "https://www.pornhub.com/view_video.php?viewkey=1"
        "https://www.pornhub.com/video/search?search=x"
        "https://www.pornhub.com/categories"
        "https://www.pornhub.com/users"
        "https://www.pornhub.com/pornstar"
        """
        XCTAssertEqual(SiteFavicon.host(fromSpiderContents: contents), "www.pornhub.com")
    }

    func testHostFromSpiderContentsExcludesInfrastructure() {
        let contents = """
        // https://github.com/some/lib
        // https://raw.githubusercontent.com/a/b/main/x.js
        // https://www.w3.org/1999/xhtml
        // https://cdn.jsdelivr.net/npm/x
        """
        XCTAssertNil(SiteFavicon.host(fromSpiderContents: contents))
    }

    func testHostFromSpiderContentsTieGoesToFirstSeen() {
        let contents = """
        "https://aaa-site.com/1"
        "https://bbb-site.com/1"
        "https://bbb-site.com/2"
        """
        // bbb×2 > aaa×1 → bbb 胜
        XCTAssertEqual(SiteFavicon.host(fromSpiderContents: contents), "bbb-site.com")
        let tie = "\"https://zzz-first.com/1\"\n\"https://aaa-second.com/1\""
        // 次数相同（各 1）→ 先出现的 zzz-first 胜
        XCTAssertEqual(SiteFavicon.host(fromSpiderContents: tie), "zzz-first.com")
    }

    func testHostFromNameHeuristic() {
        XCTAssertEqual(SiteFavicon.host(fromName: "Pornhub_TuT"), "www.pornhub.com")
        XCTAssertEqual(SiteFavicon.host(fromName: "hongguo_local_fixed"), "www.hongguo.com")
        XCTAssertEqual(SiteFavicon.host(fromName: "JABLE"), "www.jable.tv")
        XCTAssertNil(SiteFavicon.host(fromName: "随机站源"))
    }

    func testCandidateURLs() throws {
        let candidates = SiteFavicon.candidateURLs(forHost: "www.pornhub.com")
        XCTAssertEqual(candidates.count, 2)
        let direct = try XCTUnwrap(candidates.first)
        XCTAssertEqual(direct.absoluteString, "https://www.pornhub.com/favicon.ico")
        let cached = try XCTUnwrap(candidates.last)
        XCTAssertTrue(cached.absoluteString.hasPrefix("https://www.google.com/s2/favicons?domain=www.pornhub.com"))
    }
}