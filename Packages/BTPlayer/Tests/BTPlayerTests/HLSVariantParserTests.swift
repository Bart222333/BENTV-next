import Foundation
import Testing
@testable import BTPlayer

@Suite("HLSVariantParser")
struct HLSVariantParserTests {

    private func makeLocalURL(port: Int = 8080, path: String, query: String? = nil) -> URL {
        var c = URLComponents()
        c.scheme = "http"
        c.host = "127.0.0.1"
        c.port = port
        c.path = path
        c.query = query
        return c.url!
    }

    @Test("解析标准多清晰度 master 清单并按分辨率降序去重")
    func parsesMasterVariantsSortedDescending() {
        let m3u8 = """
        #EXTM3U
        #EXT-X-VERSION:3
        #EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360,CODECS="avc1.4d401e"
        360p/index.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=4500000,RESOLUTION=1920x1080,CODECS="avc1.640028"
        1080p/index.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=2200000,RESOLUTION=1280x720,CODECS="avc1.4d401f"
        720p/index.m3u8
        """
        let base = makeLocalURL(path: "/hls/master.m3u8")
        let options = HLSVariantParser.parse(text: m3u8, baseURL: base)
        #expect(options.count == 3)
        #expect(options.map(\.label) == ["1080p", "720p", "360p"])
        #expect(options[0].url == makeLocalURL(path: "/hls/1080p/index.m3u8").absoluteString)
        #expect(options[1].url == makeLocalURL(path: "/hls/720p/index.m3u8").absoluteString)
        #expect(options[2].url == makeLocalURL(path: "/hls/360p/index.m3u8").absoluteString)
    }

    @Test("同分辨率多码率时自动附加码率标注")
    func disambiguatesDuplicateHeightWithBitrate() {
        let uHigh = makeLocalURL(path: "/1080-high.m3u8").absoluteString
        let uLow = makeLocalURL(path: "/1080-low.m3u8").absoluteString
        let u720 = makeLocalURL(path: "/720.m3u8").absoluteString
        let m3u8 = """
        #EXTM3U
        #EXT-X-STREAM-INF:BANDWIDTH=6000000,RESOLUTION=1920x1080
        \(uHigh)
        #EXT-X-STREAM-INF:BANDWIDTH=3200000,RESOLUTION=1920x1080
        \(uLow)
        #EXT-X-STREAM-INF:BANDWIDTH=1800000,RESOLUTION=1280x720
        \(u720)
        """
        let base = makeLocalURL(path: "/master.m3u8")
        let options = HLSVariantParser.parse(text: m3u8, baseURL: base)
        #expect(options.count == 3)
        #expect(options[0].label == "1080p · 6.0M")
        #expect(options[1].label == "1080p · 3.2M")
        #expect(options[2].label == "720p")
    }

    @Test("普通分片清单（非 master）返回空列表")
    func ignoresMediaPlaylist() {
        let m3u8 = """
        #EXTM3U
        #EXT-X-TARGETDURATION:6
        #EXTINF:6.0,
        seg001.ts
        #EXT-X-ENDLIST
        """
        let base = makeLocalURL(path: "/media.m3u8")
        #expect(HLSVariantParser.parse(text: m3u8, baseURL: base).isEmpty)
    }

    @Test("shouldProbe 仅命中 HLS 或本地代理地址，跳过 mp4 直链")
    func shouldProbeFiltersNonHLS() {
        #expect(HLSVariantParser.shouldProbe(makeLocalURL(port: 54321, path: "/bentv/hls/media/abc/root.m3u8").absoluteString))
        #expect(HLSVariantParser.shouldProbe(makeLocalURL(path: "/live/index.m3u8", query: "token=1").absoluteString))
        #expect(!HLSVariantParser.shouldProbe(makeLocalURL(path: "/video/movie.mp4").absoluteString))
    }
}
