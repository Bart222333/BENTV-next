import Foundation

/// maccms HTTP API 客户端（type=1/2 站第一批）。
/// 列表/详情/搜索统一走 `?ac=` 方言；分类无独立接口时从列表页收割 type_id/type_name。
public enum TvBoxApiClient {

    public enum ApiError: Error, CustomStringConvertible {
        case badUrl(String)
        case http(String)
        case decode(String)

        public var description: String {
            switch self {
            case .badUrl(let value): return "接口地址无效：\(value)"
            case .http(let message): return "接口请求失败：\(message)"
            case .decode(let message): return "接口响应解析失败：\(message)"
            }
        }
    }

    /// 组装 maccms 查询地址（保留 api 原有 query）
    private static func makeURL(api: String, query: [URLQueryItem]) throws -> URL {
        var normalized = api.trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized.isEmpty { throw ApiError.badUrl(api) }
        if !normalized.contains("://") { normalized = "https://" + normalized }
        guard var components = URLComponents(string: normalized) else {
            throw ApiError.badUrl(normalized)
        }
        var items = components.queryItems ?? []
        items.append(contentsOf: query)
        components.queryItems = items
        guard let url = components.url else { throw ApiError.badUrl(normalized) }
        return url
    }

    private static func getJSON<T: Decodable>(_ type: T.Type, url: URL) async throws -> T {
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) BENTV/1.0",
                         forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw ApiError.http("HTTP \(http.statusCode)")
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw ApiError.decode(String(describing: error))
        }
    }

    public static func fetchList(api: String, page: Int,
                                 tid: Int? = nil, keyword: String? = nil) async throws -> MaccmsListResponse {
        var query = [URLQueryItem(name: "ac", value: "videolist"),
                     URLQueryItem(name: "pg", value: String(max(1, page)))]
        if let tid { query.append(URLQueryItem(name: "tid", value: String(tid))) }
        if let keyword, !keyword.isEmpty {
            query.append(URLQueryItem(name: "wd", value: keyword))
        }
        return try await getJSON(MaccmsListResponse.self, url: try makeURL(api: api, query: query))
    }

    public static func fetchDetail(api: String, id: Int) async throws -> MaccmsDetailResponse {
        try await getJSON(
            MaccmsDetailResponse.self,
            url: try makeURL(api: api, query: [
                URLQueryItem(name: "ac", value: "detail"),
                URLQueryItem(name: "ids", value: String(id)),
            ])
        )
    }

    /// 分类收割：翻 N 页列表，收集去重 (type_id, type_name)
    public static func harvestCategories(api: String, pages: Int = 4) async -> [(id: Int, name: String)] {
        var seen: [Int: String] = [:]
        for page in 1...max(1, pages) {
            guard let response = try? await fetchList(api: api, page: page) else { break }
            for item in response.list {
                if let tid = item.type_id, let name = item.type_name, !name.isEmpty {
                    seen[tid] = name
                }
            }
            if response.list.isEmpty { break }
        }
        return seen.sorted { $0.key < $1.key }.map { (id: $0.key, name: $0.value) }
    }
}
