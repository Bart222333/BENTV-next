import XCTest
@testable import BTvod

/// M6 链路验证（靶子：lziapi 活接口，2026-12-27 实测存活）
final class TvBoxApiClientTests: XCTestCase {

    static let api = "https://cj.lziapi.com/api.php/provide/vod/"

    func testFetchList() async throws {
        let response = try await TvBoxApiClient.fetchList(api: Self.api, page: 1)
        XCTAssertFalse(response.list.isEmpty)
        XCTAssertNotNil(response.pagecount)
    }

    func testFetchDetailAndParseEpisodes() async throws {
        let list = try await TvBoxApiClient.fetchList(api: Self.api, page: 1)
        let idRaw = try XCTUnwrap(list.list.first?.vod_id.raw)
        let detail = try await TvBoxApiClient.fetchDetail(api: Self.api, id: idRaw)
        let item = try XCTUnwrap(detail.list.first)
        let model = VodDetailModel(detail: item)
        XCTAssertEqual(model.id, idRaw)
        XCTAssertFalse(model.name.isEmpty)
        XCTAssertFalse(model.episodes.isEmpty, "播放源应解析出剧集")
        let episode = try XCTUnwrap(model.episodes.first)
        XCTAssertFalse(episode.url.isEmpty)
        XCTAssertFalse(episode.url.contains("$"), "集内地址不应残留分隔符")
    }

    func testHarvestCategories() async throws {
        let categories = await TvBoxApiClient.harvestCategories(api: Self.api, pages: 2)
        XCTAssertFalse(categories.isEmpty)
        XCTAssertFalse(categories.first?.name.isEmpty ?? true)
    }

    func testSearch() async throws {
        let response = try await TvBoxApiClient.fetchList(api: Self.api, page: 1, keyword: "斗罗")
        XCTAssertFalse(response.list.isEmpty)
    }

    func testPlayUrlParsingMultiSource() throws {
        let item = MaccmsDetailResponse.Item(
            vod_id: VodID(raw: "1"),
            vod_name: "测试",
            vod_sub: nil,
            vod_content: "<p>简介<br/>文字</p>",
            vod_play_from: "线路甲$$$线路乙",
            vod_play_url: "第1集$http://a/1.m3u8#第2集$http://a/2.m3u8$$$第1集$http://b/1.m3u8",
            vod_pic: nil,
            vod_tag: nil,
            vod_year: "2026"
        )
        let model = VodDetailModel(detail: item)
        XCTAssertEqual(model.episodes.count, 3)
        XCTAssertEqual(model.episodes[0].sourceName, "线路甲")
        XCTAssertEqual(model.episodes[0].episodeName, "第1集")
        XCTAssertEqual(model.episodes[0].url, "http://a/1.m3u8")
        XCTAssertEqual(model.episodes[2].sourceName, "线路乙")
        XCTAssertEqual(model.summary, "简介 文字")
    }
}
