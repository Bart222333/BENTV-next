import Foundation

/// 站源图标域名推导（纯函数；App 侧 SiteIconManager 组合成解析链）。
/// 推导优先级：站点主页 URL → spider api URL → spider 文件内容扫描 → 名称启发。
/// 本地 spider（.js/.py 文件）没有 URL 时，靠内容扫描或名称启发兜底
/// （例：Pornhub_TuT.js 内容含 www.pornhub.com×5 → 取站点域名而非 t.me）。
public enum SiteFavicon {

    // MARK: - URL 提取

    /// 从 URL 字符串提取小写 host（无 scheme / 解析失败 → nil）
    public static func host(from urlString: String?) -> String? {
        guard let urlString, urlString.contains("://"),
              let host = URL(string: urlString)?.host, !host.isEmpty else { return nil }
        return host.lowercased()
    }

    // MARK: - spider 文件内容扫描

    /// 基础设施域名（库/CDN/文档站）：内容扫描时按全等或子域后缀排除
    static let infrastructureHosts: [String] = [
        "t.me", "telegram.me", "telegram.org",
        "github.com", "githubusercontent.com",
        "google.com", "googleapis.com", "gstatic.com",
        "npmjs.com", "nodejs.org", "jsdelivr.net", "unpkg.com",
        "cdnjs.com", "bootstrapcdn.com",
        "w3.org", "schema.org", "json-schema.org",
    ]

    /// spider 文件内容扫描：取出现次数最多的非基础设施域名；
    /// 次数相同先出现者胜。全被排除 → nil。
    public static func host(fromSpiderContents contents: String) -> String? {
        let pattern = "https?://([A-Za-z0-9][A-Za-z0-9.-]*\\.[A-Za-z]{2,})"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(contents.startIndex..., in: contents)
        var counts: [String: Int] = [:]
        var firstOrder: [String: Int] = [:]
        for (index, match) in regex.matches(in: contents, range: range).enumerated() {
            guard let hostRange = Range(match.range(at: 1), in: contents) else { continue }
            let host = String(contents[hostRange]).lowercased()
            let infrastructure = infrastructureHosts.contains { host == $0 || host.hasSuffix("." + $0) }
            guard !infrastructure else { continue }
            counts[host, default: 0] += 1
            if firstOrder[host] == nil { firstOrder[host] = index }
        }
        return counts.sorted { lhs, rhs in
            if lhs.value != rhs.value { return lhs.value > rhs.value }
            return (firstOrder[lhs.key] ?? 0) < (firstOrder[rhs.key] ?? 0)
        }.first?.key
    }

    // MARK: - 名称启发

    /// 已知站点域名表：本地 spider 文件名/站源名含关键词时的兜底映射
    static let knownNameDomains: [(keyword: String, domain: String)] = [
        ("pornhub", "www.pornhub.com"),
        ("91porn", "porntube.cool"),
        ("porntube", "porntube.cool"),
        ("haijiao", "haijiao.com"),
        ("hongguo", "www.hongguo.com"),
        ("jable", "www.jable.tv"),
        ("missav", "www.missav.com"),
        ("hanime", "hanime1.me"),
        ("bilibili", "www.bilibili.com"),
        ("iqiyi", "www.iqiyi.com"),
        ("youku", "www.youku.com"),
        ("netflix", "www.netflix.com"),
        ("disney", "www.disneyplus.com"),
    ]

    /// 站源名/文件名启发（大小写不敏感子串匹配）；无命中 → nil
    public static func host(fromName name: String) -> String? {
        let lowered = name.lowercased()
        return knownNameDomains.first { lowered.contains($0.keyword) }?.domain
    }

    // MARK: - favicon 候选地址

    /// favicon 候选（按优先级）：站点自身 /favicon.ico → Google s2 缓存图
    /// （s2 对无缓存域名回 404 + 默认地球 PNG，探活按状态码判失败即自然跳过）
    public static func candidateURLs(forHost host: String) -> [URL] {
        var candidates: [URL] = []
        if let direct = URL(string: "https://\(host)/favicon.ico") {
            candidates.append(direct)
        }
        if let cached = URL(string: "https://www.google.com/s2/favicons?domain=\(host)&sz=64") {
            candidates.append(cached)
        }
        return candidates
    }
}