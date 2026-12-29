import Foundation
import SwiftData

/// WebDAV 跨端同步服务（`bentv-sync-v1` 格式，与 Android 版 BENTV 1:1 互通）。
/// 兼容威联通 QNAP NAS、坚果云、Nextcloud 等标准 WebDAV。
@MainActor
public enum WebDAVSyncService {

    public enum SyncError: Error, LocalizedError {
        case emptyURL
        case invalidURL(String)
        case authFailed(Int)
        case notFound(String)
        case httpFailed(Int, String)
        case invalidPayload

        public var errorDescription: String? {
            switch self {
            case .emptyURL: return "请先填写 WebDAV 地址"
            case .invalidURL(let s): return "WebDAV 地址无效：\(s)"
            case .authFailed(let code): return "认证失败（HTTP \(code)），请检查用户名或应用密码"
            case .notFound(let msg): return msg
            case .httpFailed(let code, let action): return "\(action)失败（HTTP \(code)）"
            case .invalidPayload: return "远端同步文件 JSON 格式无效"
            }
        }
    }

    // MARK: - URL 规范化与认证

    public nonisolated static func normalizeTargetURL(_ raw: String) throws -> URL {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        guard !trimmed.isEmpty else { throw SyncError.emptyURL }
        if !trimmed.lowercased().hasPrefix("http://") && !trimmed.lowercased().hasPrefix("https://") {
            trimmed = "https://\(trimmed)"
        }
        let lower = trimmed.lowercased()
        let targetStr: String
        if lower.hasSuffix(".json") {
            targetStr = trimmed
        } else if lower.hasSuffix("/bentv") {
            targetStr = "\(trimmed)/bentv_sync.json"
        } else {
            targetStr = "\(trimmed)/BENTV/bentv_sync.json"
        }
        guard let url = URL(string: targetStr) else {
            throw SyncError.invalidURL(targetStr)
        }
        return url
    }

    private nonisolated static func makeRequest(url: URL, method: String, user: String, pass: String) -> URLRequest {
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 20
        let trimmedUser = user.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedUser.isEmpty {
            let token = Data("\(trimmedUser):\(pass)".utf8).base64EncodedString()
            req.setValue("Basic \(token)", forHTTPHeaderField: "Authorization")
        }
        return req
    }

    // MARK: - 网络操作

    public static func testConnection(baseURL: String, user: String, pass: String) async throws -> String {
        let target = try normalizeTargetURL(baseURL)
        let parent = target.deletingLastPathComponent()
        var req = makeRequest(url: parent, method: "PROPFIND", user: user, pass: pass)
        req.setValue("0", forHTTPHeaderField: "Depth")
        let (_, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if (200...299).contains(code) || code == 207 {
            return "连接成功（WebDAV 目录可访问）"
        }
        if code == 401 || code == 403 { throw SyncError.authFailed(code) }
        if code == 404 {
            let rootDir = parent.deletingLastPathComponent()
            if rootDir.absoluteString != parent.absoluteString {
                var rootReq = makeRequest(url: rootDir, method: "PROPFIND", user: user, pass: pass)
                rootReq.setValue("0", forHTTPHeaderField: "Depth")
                if let (_, rootResp) = try? await URLSession.shared.data(for: rootReq) {
                    let rootCode = (rootResp as? HTTPURLResponse)?.statusCode ?? 0
                    if (200...299).contains(rootCode) || rootCode == 207 {
                        return "连接成功（根目录可访问，首次上传将自动创建 /BENTV 目录）"
                    }
                }
            }
            throw SyncError.notFound("远程目录不存在（HTTP 404），请先在 NAS/网盘创建目录")
        }
        // 降级 OPTIONS 验证
        let optReq = makeRequest(url: parent, method: "OPTIONS", user: user, pass: pass)
        let (_, optResp) = try await URLSession.shared.data(for: optReq)
        let optCode = (optResp as? HTTPURLResponse)?.statusCode ?? 0
        if (200...299).contains(optCode) {
            return "连接成功（HTTP \(optCode)）"
        }
        throw SyncError.httpFailed(code, "连接")
    }

    public static func upload(baseURL: String, user: String, pass: String, context: ModelContext) async throws -> String {
        let target = try normalizeTargetURL(baseURL)
        let parent = target.deletingLastPathComponent()
        let mkcolReq = makeRequest(url: parent, method: "MKCOL", user: user, pass: pass)
        _ = try? await URLSession.shared.data(for: mkcolReq)
        let data = try exportSyncData(from: context)
        var req = makeRequest(url: target, method: "PUT", user: user, pass: pass)
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.httpBody = data
        let (_, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if (200...299).contains(code) || code == 201 || code == 204 {
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "bentv.webDavLastSyncAt")
            return "已上传同步至 WebDAV（\(target.lastPathComponent)）"
        }
        if code == 401 || code == 403 { throw SyncError.authFailed(code) }
        throw SyncError.httpFailed(code, "WebDAV 上传")
    }

    public static func pull(baseURL: String, user: String, pass: String,
                            overwrite: Bool, context: ModelContext) async throws -> String {
        let target = try normalizeTargetURL(baseURL)
        let req = makeRequest(url: target, method: "GET", user: user, pass: pass)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code == 404 {
            throw SyncError.notFound("远端尚无 bentv_sync.json，请先在一台设备上点击上传")
        }
        if code == 401 || code == 403 { throw SyncError.authFailed(code) }
        guard (200...299).contains(code) else {
            throw SyncError.httpFailed(code, "WebDAV 拉取")
        }

        let (summary, subsToRefresh, favURLs) = try applySyncData(data, overwrite: overwrite, into: context)
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "bentv.webDavLastSyncAt")

        // 对新拉取的远端直播订阅自动刷新频道并恢复收藏标记（失败不阻断同步）
        for sub in subsToRefresh where sub.enabled {
            try? await SubscriptionService.refresh(sub)
        }
        if !favURLs.isEmpty {
            let allChannels = (try? context.fetch(FetchDescriptor<Channel>())) ?? []
            var nextRank = (allChannels.compactMap(\.favoriteRank).max() ?? 0) + 1
            var changed = false
            for ch in allChannels where favURLs.contains(ch.url) && ch.favoriteRank == nil {
                ch.favoriteRank = nextRank
                nextRank += 1
                changed = true
            }
            if changed { try? context.save() }
        }
        return summary
    }

    // MARK: - 序列化（bentv-sync-v1，与 Android 端字段 1:1 对齐）

    public static func exportSyncData(from context: ModelContext) throws -> Data {
        let subs = (try? context.fetch(FetchDescriptor<Subscription>())) ?? []
        let channels = (try? context.fetch(FetchDescriptor<Channel>())) ?? []
        let configs = (try? context.fetch(FetchDescriptor<TvBoxConfig>())) ?? []
        let webs = (try? context.fetch(FetchDescriptor<WebSite>())) ?? []
        let vodFavs = (try? context.fetch(FetchDescriptor<VodFavorite>())) ?? []
        let records = (try? context.fetch(FetchDescriptor<PlayRecord>(
            sortBy: [SortDescriptor(\.playedAt, order: .reverse)]
        ))) ?? []

        let subArr: [[String: Any]] = subs.compactMap { s in
            let remoteUrl = s.remoteURL ?? s.remoteURLs.first ?? ""
            let ua = s.httpHeaders["User-Agent"] ?? s.httpHeaders["user-agent"] ?? ""
            // 无论是远程订阅（如 qqlive）还是本地 .m3u 文件，都将频道快照内联到 m3uContent（<=4MB），
            // 确保手机端拉取后即使离线或直连源站超时也能立刻展示全部频道并保留 UA
            var m3uContent = ""
            if remoteUrl.isEmpty, let p = s.sourcePath, !p.isEmpty,
               let fileData = try? Data(contentsOf: URL(fileURLWithPath: p)),
               fileData.count <= 4 * 1024 * 1024,
               let text = String(data: fileData, encoding: .utf8), !text.isEmpty {
                m3uContent = text
            } else if !s.channels.isEmpty {
                let serialized = serializeChannelsToM3U(s.channels)
                if serialized.utf8.count <= 4 * 1024 * 1024 {
                    m3uContent = serialized
                }
            }

            let resolvedUrl: String
            if !remoteUrl.isEmpty {
                resolvedUrl = remoteUrl
            } else {
                guard !m3uContent.isEmpty else { return nil }
                let fileName: String = {
                    if let p = s.sourcePath, !p.isEmpty {
                        return (p as NSString).lastPathComponent
                    }
                    let safeTitle = s.title.trimmingCharacters(in: .whitespacesAndNewlines)
                    return (safeTitle.isEmpty ? "local" : safeTitle) + ".m3u"
                }()
                resolvedUrl = "local://\(fileName)"
            }
            var dict: [String: Any] = [
                "id": UUID().uuidString,
                "title": s.title,
                "url": resolvedUrl,
                "userAgent": ua,
                "username": s.username ?? "",
                "password": s.password ?? "",
                "enabled": s.enabled
            ]
            if !m3uContent.isEmpty {
                dict["m3uContent"] = m3uContent
            }
            return dict
        }

        let cfgArr: [[String: Any]] = configs.compactMap { cfg in
            let fallbackLocal = cfg.sourcePath.map { "local://\(($0 as NSString).lastPathComponent)" } ?? ""
            let url = (cfg.sourceURL?.isEmpty == false ? cfg.sourceURL! : fallbackLocal)
            guard !url.isEmpty || !cfg.sites.isEmpty else { return nil }
            let siteArr: [[String: Any]] = cfg.sites.sorted { $0.sortOrder < $1.sortOrder }.map { site in
                var dict: [String: Any] = [
                    "id": UUID().uuidString,
                    "key": site.key,
                    "name": site.name,
                    "type": site.type,
                    "api": site.api,
                    "ext": site.ext ?? "",
                    "enabled": site.enabled
                ]
                // 本地 .js Spider 站源：一并内联脚本内容同步，供手机端无外接盘直接运行
                if site.api.lowercased().hasSuffix(".js"), !site.api.contains("://"),
                   let fileData = try? Data(contentsOf: URL(fileURLWithPath: site.api)),
                   fileData.count <= 2 * 1024 * 1024,
                   let scriptText = String(data: fileData, encoding: .utf8) {
                    dict["scriptContent"] = scriptText
                }
                return dict
            }
            return [
                "id": UUID().uuidString,
                "title": cfg.title,
                "sourceUrl": url,
                "enabled": cfg.enabled,
                "sites": siteArr
            ]
        }

        let webArr: [[String: Any]] = webs.sorted { $0.sortOrder < $1.sortOrder }.map { w in
            [
                "id": UUID().uuidString,
                "name": w.name,
                "url": w.url,
                "enabled": w.enabled
            ]
        }

        let favArr: [[String: Any]] = vodFavs.map { f in
            [
                "id": UUID().uuidString,
                "title": f.title,
                "picUrl": f.picURL,
                "remarks": f.remarks,
                "siteName": f.siteName,
                "siteApi": f.siteAPI,
                "vodId": f.vodID,
                "favoritedAt": Int64(f.favoritedAt.timeIntervalSince1970 * 1000)
            ]
        }

        let favChannelURLs = Array(Set(channels.filter { $0.favoriteRank != nil }.map(\.url)))

        let recArr: [[String: Any]] = records.prefix(80).map { r in
            [
                "id": UUID().uuidString,
                "title": r.title,
                "url": r.url,
                "sourceLabel": r.sourceLabel,
                "headers": r.headers,
                "alternatives": [String](),
                "picUrl": r.picURL,
                "isLive": false,
                "siteApi": r.siteAPI,
                "vodId": r.vodID,
                "playedAt": Int64(r.playedAt.timeIntervalSince1970 * 1000)
            ]
        }

        let ud = UserDefaults.standard
        var settingsDict: [String: Any] = [
            "alternativeAutoSwitch": ud.object(forKey: "bentv.alternativeAutoSwitch") as? Bool ?? true,
            "alternativeTimeoutSeconds": ud.object(forKey: "bentv.alternativeTimeoutSeconds") as? Int ?? 15,
            "mergeDuplicateChannels": ud.object(forKey: "bentv.mergeDuplicates") as? Bool ?? true
        ]
        if let tmdb = ud.string(forKey: "bentv.tmdbApiKey"), !tmdb.isEmpty {
            settingsDict["tmdbApiKey"] = tmdb
        }

        let root: [String: Any] = [
            "schema": "bentv-sync-v1",
            "exportedAt": Int64(Date().timeIntervalSince1970 * 1000),
            "subscriptions": subArr,
            "tvBoxConfigs": cfgArr,
            "webSites": webArr,
            "vodFavorites": favArr,
            "favoriteChannelUrls": favChannelURLs,
            "playRecords": recArr,
            "settings": settingsDict
        ]
        return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
    }

    private static func applySyncData(_ data: Data, overwrite: Bool,
                                      into context: ModelContext) throws -> (String, [Subscription], Set<String>) {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SyncError.invalidPayload
        }

        let remoteSubs = root["subscriptions"] as? [[String: Any]] ?? []
        let remoteConfigs = root["tvBoxConfigs"] as? [[String: Any]] ?? []
        let remoteWebs = root["webSites"] as? [[String: Any]] ?? []
        let remoteVodFavs = root["vodFavorites"] as? [[String: Any]] ?? []
        let remoteFavChURLs = Set(root["favoriteChannelUrls"] as? [String] ?? [])
        let remoteRecords = root["playRecords"] as? [[String: Any]] ?? []

        // 1. 直播订阅（同时支持远端 URL 与内联 m3uContent 的本地 M3U 订阅）
        let existingSubs = (try? context.fetch(FetchDescriptor<Subscription>())) ?? []
        var existingSubKeys = Set(existingSubs.compactMap { s -> String? in
            if let u = s.remoteURL ?? s.remoteURLs.first, !u.isEmpty { return u }
            if let p = s.sourcePath, !p.isEmpty { return "local://\((p as NSString).lastPathComponent)" }
            return s.title.isEmpty ? nil : "local://\(s.title).m3u"
        })
        if overwrite {
            for s in existingSubs where s.kind == .remoteURL || s.kind == .localFile {
                context.delete(s)
            }
            existingSubKeys.removeAll()
        }
        let playlistsDir = BTPaths.appSupport.appendingPathComponent("Playlists", isDirectory: true)
        var subsToRefresh: [Subscription] = []
        for obj in remoteSubs {
            let url = (obj["url"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !url.isEmpty, !existingSubKeys.contains(url) else { continue }
            let sub = Subscription()
            sub.title = (obj["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "直播订阅"
            let ua = (obj["userAgent"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !ua.isEmpty { sub.httpHeaders["User-Agent"] = ua }
            let u = (obj["username"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !u.isEmpty {
                sub.username = u
                sub.password = obj["password"] as? String
            }
            sub.enabled = obj["enabled"] as? Bool ?? true

            let m3uContent = obj["m3uContent"] as? String ?? ""
            if url.hasPrefix("local://") && !m3uContent.isEmpty {
                let fileName = String(url.dropFirst("local://".count))
                try? FileManager.default.createDirectory(at: playlistsDir, withIntermediateDirectories: true)
                let dest = playlistsDir.appendingPathComponent(fileName.isEmpty ? "\(sub.title).m3u" : fileName)
                try? m3uContent.write(to: dest, atomically: true, encoding: .utf8)
                sub.kind = .localFile
                sub.sourcePath = dest.path
                context.insert(sub)
                insertParsedChannels(m3uContent, for: sub, into: context)
            } else if !url.hasPrefix("local://") {
                sub.kind = .remoteURL
                sub.remoteURL = url
                sub.remoteURLs = [url]
                context.insert(sub)
                if !m3uContent.isEmpty {
                    insertParsedChannels(m3uContent, for: sub, into: context)
                } else {
                    subsToRefresh.append(sub)
                }
            } else {
                continue
            }
            existingSubKeys.insert(url)
        }

        // 2. 点播站源（同时支持远程 URL 与内联脚本的本地 .js Spider）
        let existingConfigs = (try? context.fetch(FetchDescriptor<TvBoxConfig>())) ?? []
        var existingCfgKeys = Set(existingConfigs.compactMap { cfg -> String? in
            if let u = cfg.sourceURL, !u.isEmpty { return u }
            if let p = cfg.sourcePath, !p.isEmpty { return "local://\((p as NSString).lastPathComponent)" }
            return nil
        })
        if overwrite {
            for c in existingConfigs { context.delete(c) }
            existingCfgKeys.removeAll()
        }
        let spidersDir = BTPaths.appSupport.appendingPathComponent("Spiders", isDirectory: true)
        for obj in remoteConfigs {
            let sourceUrl = (obj["sourceUrl"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !sourceUrl.isEmpty, !existingCfgKeys.contains(sourceUrl) else { continue }
            let cfg = TvBoxConfig()
            cfg.title = (obj["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "点播站源"
            if sourceUrl.hasPrefix("local://") {
                let fileName = String(sourceUrl.dropFirst("local://".count))
                cfg.sourcePath = spidersDir.appendingPathComponent(fileName).path
            } else {
                cfg.sourceURL = sourceUrl
            }
            cfg.enabled = obj["enabled"] as? Bool ?? true
            context.insert(cfg)
            let sitesArr = obj["sites"] as? [[String: Any]] ?? []
            for (idx, sObj) in sitesArr.enumerated() {
                let site = TvBoxSite()
                site.key = sObj["key"] as? String ?? ""
                site.name = sObj["name"] as? String ?? site.key
                site.type = sObj["type"] as? Int ?? 1
                var apiVal = sObj["api"] as? String ?? ""
                if let scriptContent = sObj["scriptContent"] as? String, !scriptContent.isEmpty,
                   !FileManager.default.fileExists(atPath: apiVal) {
                    try? FileManager.default.createDirectory(at: spidersDir, withIntermediateDirectories: true)
                    let fname = ((apiVal as NSString).lastPathComponent).isEmpty ? "\(site.key).js" : (apiVal as NSString).lastPathComponent
                    let dest = spidersDir.appendingPathComponent(fname)
                    try? scriptContent.write(to: dest, atomically: true, encoding: .utf8)
                    apiVal = dest.path
                }
                site.api = apiVal
                let extVal = sObj["ext"] as? String ?? ""
                if !extVal.isEmpty { site.ext = extVal }
                site.enabled = sObj["enabled"] as? Bool ?? true
                site.sortOrder = idx
                site.config = cfg
                context.insert(site)
            }
            existingCfgKeys.insert(sourceUrl)
        }

        // 3. 网站源
        let existingWebs = (try? context.fetch(FetchDescriptor<WebSite>())) ?? []
        var existingWebURLs = Set(existingWebs.map(\.url))
        if overwrite {
            for w in existingWebs { context.delete(w) }
            existingWebURLs.removeAll()
        }
        var nextWebOrder = (existingWebs.map(\.sortOrder).max() ?? -1) + 1
        for obj in remoteWebs {
            let url = (obj["url"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !url.isEmpty, !existingWebURLs.contains(url) else { continue }
            let w = WebSite()
            w.name = (obj["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? url
            w.url = url
            w.enabled = obj["enabled"] as? Bool ?? true
            w.sortOrder = nextWebOrder
            nextWebOrder += 1
            context.insert(w)
            existingWebURLs.insert(url)
        }

        // 4. 点播收藏
        let existingFavs = (try? context.fetch(FetchDescriptor<VodFavorite>())) ?? []
        var existingFavKeys = Set(existingFavs.map { "\($0.siteAPI)|\($0.vodID)" })
        if overwrite {
            for f in existingFavs { context.delete(f) }
            existingFavKeys.removeAll()
        }
        for obj in remoteVodFavs {
            let siteApi = obj["siteApi"] as? String ?? ""
            let vodId = obj["vodId"] as? String ?? ""
            let key = "\(siteApi)|\(vodId)"
            guard !vodId.isEmpty, !existingFavKeys.contains(key) else { continue }
            let fav = VodFavorite()
            fav.title = obj["title"] as? String ?? ""
            fav.picURL = obj["picUrl"] as? String ?? ""
            fav.remarks = obj["remarks"] as? String ?? ""
            fav.siteName = obj["siteName"] as? String ?? ""
            fav.siteAPI = siteApi
            fav.vodID = vodId
            if let ms = obj["favoritedAt"] as? NSNumber {
                fav.favoritedAt = Date(timeIntervalSince1970: ms.doubleValue / 1000.0)
            }
            context.insert(fav)
            existingFavKeys.insert(key)
        }

        // 5. 播放历史（仅同步非直播点播/网页记录到 PlayRecord）
        let existingRecs = (try? context.fetch(FetchDescriptor<PlayRecord>())) ?? []
        var existingRecKeys = Set(existingRecs.map { "\($0.url)|\($0.title)" })
        if overwrite {
            for r in existingRecs { context.delete(r) }
            existingRecKeys.removeAll()
        }
        for obj in remoteRecords {
            if (obj["isLive"] as? Bool) == true { continue }
            let url = obj["url"] as? String ?? ""
            let title = obj["title"] as? String ?? ""
            let key = "\(url)|\(title)"
            guard !url.isEmpty, !existingRecKeys.contains(key) else { continue }
            let rec = PlayRecord()
            rec.title = title
            rec.url = url
            rec.sourceLabel = obj["sourceLabel"] as? String ?? ""
            rec.headers = obj["headers"] as? [String: String] ?? [:]
            rec.picURL = obj["picUrl"] as? String ?? ""
            rec.siteAPI = obj["siteApi"] as? String ?? ""
            rec.vodID = obj["vodId"] as? String ?? ""
            if let ms = obj["playedAt"] as? NSNumber {
                rec.playedAt = Date(timeIntervalSince1970: ms.doubleValue / 1000.0)
            }
            context.insert(rec)
            existingRecKeys.insert(key)
        }

        // 6. 偏好设置
        if let sObj = root["settings"] as? [String: Any] {
            let ud = UserDefaults.standard
            if let v = sObj["alternativeAutoSwitch"] as? Bool {
                ud.set(v, forKey: "bentv.alternativeAutoSwitch")
            }
            if let v = sObj["alternativeTimeoutSeconds"] as? Int {
                ud.set(v, forKey: "bentv.alternativeTimeoutSeconds")
            }
            if let v = sObj["mergeDuplicateChannels"] as? Bool {
                ud.set(v, forKey: "bentv.mergeDuplicates")
            }
            if let tmdb = sObj["tmdbApiKey"] as? String, !tmdb.isEmpty {
                if overwrite || (ud.string(forKey: "bentv.tmdbApiKey") ?? "").isEmpty {
                    ud.set(tmdb, forKey: "bentv.tmdbApiKey")
                }
            }
        }

        try context.save()
        let modeText = overwrite ? "已覆盖恢复" : "已合并同步"
        let summary = "\(modeText)：\(remoteSubs.count) 个直播源 · \(remoteConfigs.count) 个点播源 · \(remoteWebs.count) 个网站 · \(remoteVodFavs.count) 条收藏"
        return (summary, subsToRefresh, remoteFavChURLs)
    }

    private static func insertParsedChannels(_ m3uContent: String, for sub: Subscription, into context: ModelContext) {
        let parsed = M3UParser.parse(text: m3uContent)
        for item in parsed.channels {
            let ch = Channel()
            ch.name = item.name
            ch.tvgID = item.tvgID
            ch.tvgLogo = item.tvgLogo
            ch.groupTitle = item.groupTitle
            ch.url = item.url
            ch.httpHeaders = item.httpHeaders
            ch.alternatives = item.alternatives
            ch.subscription = sub
            context.insert(ch)
        }
    }

    private static func serializeChannelsToM3U(_ channels: [Channel]) -> String {
        var lines: [String] = ["#EXTM3U"]
        for ch in channels {
            var attrs: [String] = []
            if let logo = ch.tvgLogo, !logo.isEmpty { attrs.append("tvg-logo=\"\(logo)\"") }
            if let group = ch.groupTitle, !group.isEmpty { attrs.append("group-title=\"\(group)\"") }
            let attrStr = attrs.isEmpty ? "" : " " + attrs.joined(separator: " ")
            let urls = [ch.url] + ch.alternatives
            for u in urls where !u.isEmpty {
                lines.append("#EXTINF:-1\(attrStr),\(ch.name)")
                if let ua = ch.httpHeaders["User-Agent"] ?? ch.httpHeaders["http-user-agent"], !ua.isEmpty {
                    lines.append("#EXTVLCOPT:http-user-agent=\(ua)")
                }
                if let ref = ch.httpHeaders["Referer"] ?? ch.httpHeaders["http-referrer"], !ref.isEmpty {
                    lines.append("#EXTVLCOPT:http-referrer=\(ref)")
                }
                lines.append(u)
            }
        }
        return lines.joined(separator: "\n")
    }
}
