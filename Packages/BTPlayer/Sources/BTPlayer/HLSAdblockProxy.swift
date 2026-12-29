import Foundation
import Network
import Compression

// 本地 HLS 代理（对应 Arcane hls-adblock.cjs 的 http-server 钩子，Node → 原生 NWListener）。
//
// 会话模型与 Arcane 一致：configure 语义内联到 filteredURL()——
// 种子链接 root.m3u8 → 返回 http://127.0.0.1:<port>/bentv/hls/media/<token>/root.m3u8；
// 播放器播该地址，代理回源：manifest → clean() → rewrite()（剩余链接全部改写到代理，
// 支持嵌套清单，深度 ≤ 8）；分片/密钥带 Range 透传。
// 会话 2 小时空闲逐出、上限 32 个；fail-open：任何异常回落上游原始内容。

/// 会话内的一条链接登记
final class HLSLinkEntry: @unchecked Sendable {
    var url: String
    var depth: Int
    var manifest: Bool

    init(url: String, depth: Int, manifest: Bool) {
        self.url = url
        self.depth = depth
        self.manifest = manifest
    }
}

/// 播放会话（引用语义：actor 重入点之间共享）
final class HLSAdblockSession: @unchecked Sendable {
    let token: String
    let root: URL
    let headers: [String: String]
    let config: HLSAdblockConfig
    var links: [String: HLSLinkEntry] = [:]
    var reverseLinks: [String: String] = [:]
    var removed: [String: HLSSRemovedSegment] = [:]
    var lastTouched = Date()
    var fallbackCount = 0
    var observed = false
    var bytes = 0
    let lock = NSLock()

    init(token: String, root: URL, headers: [String: String], config: HLSAdblockConfig) {
        self.token = token
        self.root = root
        self.headers = headers
        self.config = config
    }

    func linkHandle(for urlText: String, base: URL, manifest: Bool, depth: Int,
                    port: UInt16) -> String? {
        lock.lock()
        defer { lock.unlock() }
        // 相对地址按清单 base 解析（JS 版 new URL(value, base) 同语义）
        guard let url = Self.resolve(urlText, against: base),
              let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme) else { return nil }
        let href = url.absoluteString
        if let existing = reverseLinks[href] {
            if manifest { links[existing]?.manifest = true }
            return "http://127.0.0.1:\(port)/bentv/hls/media/\(token)/\(existing)"
        }
        guard links.count < 25_000 else { return nil }
        var ext = ""
        if manifest {
            ext = ".m3u8"
        } else if let match = HLSRegex.firstGroup(
            try! NSRegularExpression(pattern: #"\.(m3u8|ts|m4s|mp4|aac|vtt|key)$"#, options: [.caseInsensitive]),
            url.path) {
            ext = match
        }
        let handle = HLSAdblockProxy.randomHex(16) + ext
        links[handle] = HLSLinkEntry(url: href, depth: depth + 1, manifest: manifest)
        reverseLinks[href] = handle
        return "http://127.0.0.1:\(port)/bentv/hls/media/\(token)/\(handle)"
    }

    /// 绝对地址直通；相对地址按 base 解析（清单内相对分片/子清单）
    static func resolve(_ value: String, against base: URL) -> URL? {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        if let absolute = URL(string: trimmed), absolute.scheme != nil, absolute.host != nil {
            return absolute
        }
        return URL(string: trimmed, relativeTo: base)?.absoluteURL
    }
}

public enum HLSAdblockProxy {

    public static let shared = HLSAdblockProxyImpl()

    static func randomHex(_ byteCount: Int) -> String {
        (0..<byteCount).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
    }
}

/// NWListener 版本地代理实现
public final class HLSAdblockProxyImpl: @unchecked Sendable {

    private static let defaultUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
        + "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.4 Safari/605.1.15"
    private static let maxSessions = 32
    private static let sessionTTL: TimeInterval = 2 * 60 * 60

    private let stateLock = NSLock()
    private let initLock = NSLock()
    private var listener: NWListener?
    private var listenPort: UInt16 = 0
    private var sessions: [String: HLSAdblockSession] = [:]
    private let listenerQueue = DispatchQueue(label: "bentv.hls-adblock.listener")

    // MARK: - 公开入口

    /// 确保本地代理已监听并返回端口（供 JS Widget 构造 `/bentv/hj/*` 解码代理地址）
    public func ensureLocalPort() -> UInt16? {
        ensureListener()
    }

    /// 为 m3u8 地址开一个过滤会话，返回本地代理地址；nil = 不过滤（fail-open）
    public func filteredURL(for urlString: String, headers: [String: String],
                            rulesData: Data?) -> String? {
        guard let config = HLSAdblockConfigLoader.load(from: rulesData), config.enabled else {
            return nil
        }
        guard let root = URL(string: urlString.trimmingCharacters(in: .whitespaces)),
              let scheme = root.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              root.host != nil, root.user == nil else { return nil }
        guard let port = ensureListener() else { return nil }

        evictStaleSessions()
        let token = HLSAdblockProxy.randomHex(24)
        let session = HLSAdblockSession(token: token, root: root,
                                        headers: normalizedHeaders(headers), config: config)
        // 根链接一律 manifest=false：清单判定在回源后按内容嗅探（#EXTM3U 前缀），
        // 避免对无扩展名/非清单根地址误判
        session.links["root.m3u8"] = HLSLinkEntry(url: root.absoluteString, depth: 0, manifest: false)
        session.reverseLinks[root.absoluteString] = "root.m3u8"
        stateLock.lock()
        sessions[token] = session
        stateLock.unlock()

        return "http://127.0.0.1:\(port)/bentv/hls/media/\(token)/root.m3u8"
    }

    /// 会话统计（诊断/调试用）
    public func stats() -> [String: Any] {
        stateLock.lock()
        let snapshot = Array(sessions)
        let port = Int(listenPort)
        stateLock.unlock()
        var result: [String: Any] = ["sessions": snapshot.count, "port": port]
        for (token, session) in snapshot {
            session.lock.lock()
            result[token] = [
                "rules": session.config.rules.count,
                "links": session.links.count,
                "removed": session.removed.count,
                "fallbackCount": session.fallbackCount,
                "bytes": session.bytes,
            ]
            session.lock.unlock()
        }
        return result
    }

    // MARK: - 监听器

    private func ensureListener() -> UInt16? {
        stateLock.lock()
        let existing = listener
        let existingPort = listenPort
        stateLock.unlock()
        if existing != nil, existingPort > 0 { return existingPort }

        initLock.lock()
        defer { initLock.unlock() }

        stateLock.lock()
        let again = listener
        let againPort = listenPort
        stateLock.unlock()
        if again != nil, againPort > 0 { return againPort }

        let semaphoreBox = ListenerReadyBox()
        do {
            let newListener = try NWListener(using: .tcp, on: 0)
            newListener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    semaphoreBox.port = newListener.port?.rawValue ?? 0
                    semaphoreBox.signal()
                case .failed(let error):
                    semaphoreBox.error = error
                    semaphoreBox.signal()
                default:
                    break
                }
            }
            newListener.newConnectionHandler = { [weak self] connection in
                self?.handle(connection: connection)
            }
            newListener.start(queue: listenerQueue)
            _ = semaphoreBox.semaphore.wait(timeout: .now() + 5)
            guard semaphoreBox.port > 0 else {
                if let error = semaphoreBox.error { print("[hls-adblock] 监听失败：\(error)") }
                return nil
            }
            stateLock.lock()
            listener = newListener
            listenPort = semaphoreBox.port
            stateLock.unlock()
            return semaphoreBox.port
        } catch {
            print("[hls-adblock] 监听器创建失败：\(error)")
            return nil
        }
    }

    /// 监听就绪信号盒（@Sendable 闭包捕获收敛）
    private final class ListenerReadyBox: @unchecked Sendable {
        let semaphore = DispatchSemaphore(value: 0)
        var port: UInt16 = 0
        var error: Error?
        func signal() { semaphore.signal() }
    }

    private func evictStaleSessions() {
        let now = Date()
        stateLock.lock()
        var touchedMap: [String: Date] = [:]
        for (token, session) in sessions {
            session.lock.lock()
            touchedMap[token] = session.lastTouched
            session.lock.unlock()
        }
        for (token, touched) in touchedMap where now.timeIntervalSince(touched) > Self.sessionTTL {
            sessions.removeValue(forKey: token)
        }
        if sessions.count > Self.maxSessions {
            let overflow = sessions.count - Self.maxSessions
            let oldestTokens = sessions.keys.sorted {
                (touchedMap[$0] ?? .distantPast) < (touchedMap[$1] ?? .distantPast)
            }.prefix(overflow)
            for tok in oldestTokens { sessions.removeValue(forKey: tok) }
        }
        stateLock.unlock()
    }

    // MARK: - 连接处理

    private func handle(connection: NWConnection) {
        // NWConnection 必须先 start 才能 receive/send（逐连接私有队列）
        connection.start(queue: DispatchQueue(label: "bentv.hls-adblock.conn"))
        let box = ConnectionBox(connection: connection)
        Task.detached(priority: .utility) { [weak self] in
            guard let self else { box.cancel(); return }
            do {
                let request = try await self.readRequest(box)
                await self.route(box, request: request)
            } catch {
                self.send(box.connection, status: 400, headers: ["Content-Type": "text/plain"],
                         body: Data("bad request".utf8), headOnly: false)
            }
        }
    }

    /// NWConnection 非 Sendable 语境收敛盒
    private struct ConnectionBox: @unchecked Sendable {
        let connection: NWConnection
        func cancel() { connection.cancel() }
    }

    private struct HTTPRequest {
        var method: String
        var path: String
        var headers: [String: String]
    }

    private func readRequest(_ box: ConnectionBox) async throws -> HTTPRequest {
        var data = Data()
        while data.range(of: Data("\r\n\r\n".utf8)) == nil {
            let chunk: Data = try await withCheckedThrowingContinuation { continuation in
                box.connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) {
                    payload, _, _, error in
                    if let error { continuation.resume(throwing: error) }
                    else { continuation.resume(returning: payload ?? Data()) }
                }
            }
            if chunk.isEmpty { break }
            data.append(chunk)
            if data.count > 65_536 { break }
        }
        guard let headEnd = data.range(of: Data("\r\n\r\n".utf8)),
              let headText = String(data: data[data.startIndex..<headEnd.lowerBound], encoding: .utf8)
        else { throw URLError(.badServerResponse) }

        var lines = headText.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        guard !lines.isEmpty else { throw URLError(.badServerResponse) }
        let requestLine = lines.removeFirst().split(separator: " ", maxSplits: 2).map(String.init)
        guard requestLine.count >= 2 else { throw URLError(.badServerResponse) }
        var headers: [String: String] = [:]
        for line in lines {
            guard let separator = line.range(of: ": ") else { continue }
            let name = String(line[line.startIndex..<separator.lowerBound]).lowercased()
            let value = String(line[separator.upperBound...])
            headers[name] = value
        }
        return HTTPRequest(method: requestLine[0].uppercased(), path: requestLine[1], headers: headers)
    }

    private func route(_ box: ConnectionBox, request: HTTPRequest) async {
        // 海角本地解码代理（图片自定义 base64 / AES-XOR 密钥 / m3u8 重写）
        if request.path.hasPrefix("/bentv/hj/") {
            await routeHaiJiao(box, request: request)
            return
        }
        // /bentv/hls/media/<token>/<handle>（句柄段剥离 query 再查表）
        let components = request.path.split(separator: "/").map(String.init)
        guard components.count >= 5, components[0] == "bentv", components[1] == "hls",
              components[2] == "media",
              let session = session(forToken: components[3]),
              let entry = session.linkHandleEntry(
                  components[4].split(separator: "?").first.map(String.init) ?? components[4]),
              ["GET", "HEAD"].contains(request.method) else {
            send(box.connection, status: 404, headers: [:], body: Data(), headOnly: request.method == "HEAD")
            return
        }
        touchSession(session)
        guard entry.depth <= 8 else {
            send(box.connection, status: 502, headers: [:], body: Data("HLS nesting limit".utf8),
                 headOnly: request.method == "HEAD")
            return
        }

        let playlistHint = entry.manifest
            || (HLSRegex.matches(try? NSRegularExpression(pattern: #"\.m3u8(?:[?#]|$)"#,
                                                          options: [.caseInsensitive]),
                                 entry.url) ?? false)

        var upstreamRequest = URLRequest(url: URL(string: entry.url) ?? session.root)
        upstreamRequest.timeoutInterval = 30
        var headers = session.headers
        headers["accept-encoding"] = "identity"
        if headers["user-agent"] == nil, let requestUA = request.headers["user-agent"] {
            headers["user-agent"] = requestUA
        }
        // 跨源（相对 root）剥离凭证头
        let rootHost = session.root.host ?? ""
        let entryHost = URL(string: entry.url)?.host ?? ""
        if entryHost != rootHost {
            for key in Array(headers.keys) where ["authorization", "cookie"].contains(key.lowercased()) {
                headers.removeValue(forKey: key)
            }
        }
        for (key, value) in headers { upstreamRequest.setValue(value, forHTTPHeaderField: key) }
        if let range = request.headers["range"], !playlistHint {
            upstreamRequest.setValue(range, forHTTPHeaderField: "Range")
        }

        do {
            let (data, response) = try await URLSession.shared.data(for: upstreamRequest)
            guard let http = response as? HTTPURLResponse else {
                send(box.connection, status: 502, headers: [:], body: Data(), headOnly: true)
                return
            }
            recordBytes(session, count: data.count)

            // 清单判定：命中 hint 或内容嗅探 #EXTM3U 前缀（回源后再判，根地址非清单也不误伤）
            let headText = String(decoding: data.prefix(64), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let isManifest = (200...299).contains(http.statusCode)
                && (playlistHint || headText.hasPrefix("#EXTM3U"))

            if isManifest {
                await serveManifest(box, session: session, entry: entry, http: http,
                                    upstreamURL: http.url ?? URL(string: entry.url)!,
                                    data: data, headOnly: request.method == "HEAD")
            } else {
                var passthrough: [String: String] = [:]
                for name in ["content-type", "content-length", "content-range",
                             "accept-ranges", "last-modified", "content-encoding"] {
                    if let value = http.value(forHTTPHeaderField: name), !value.isEmpty {
                        passthrough[name] = value
                    }
                }
                send(box.connection, status: http.statusCode, headers: passthrough,
                     body: data, headOnly: request.method == "HEAD")
            }
        } catch {
            send(box.connection, status: 502,
                 headers: ["Content-Type": "text/plain"],
                 body: Data("HLS proxy request failed".utf8),
                 headOnly: request.method == "HEAD")
        }
    }

    // MARK: - manifest 服务（回源 → clean → rewrite）

    private func serveManifest(_ box: ConnectionBox, session: HLSAdblockSession,
                               entry: HLSLinkEntry, http: HTTPURLResponse,
                               upstreamURL: URL, data: Data, headOnly: Bool) async {
        let decoded = Self.decodeIfGzipped(data)
        guard let text = String(data: decoded, encoding: .utf8),
              text.drop(while: { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" })
                .hasPrefix("#EXTM3U") else {
            send(box.connection, status: 502, headers: [:], body: Data(), headOnly: true)
            return
        }
        let filtered = HLSAdblockCleaner.clean(base: upstreamURL, text: text, config: session.config)
        if filtered.didFallback {
            recordFallback(session)
        }
        for removed in filtered.removed {
            let key = "\(upstreamURL.absoluteString)|\(removed.startTime)|\(removed.duration)"
            recordRemoval(session, key: key, removed: removed)
        }
        let rewritten = rewrite(filtered.text, base: upstreamURL, session: session,
                                port: listenPort, depth: entry.depth)
        let body = Data(rewritten.utf8)
        send(box.connection, status: 200,
             headers: [
                 "Content-Type": "application/vnd.apple.mpegurl",
                 "Cache-Control": "no-store",
             ],
             body: body, headOnly: headOnly)
    }

    /// 清单内所有 http(s) 链接改写到代理句柄（对齐 JS rewrite()）
    private func rewrite(_ text: String, base: URL, session: HLSAdblockSession,
                         port: UInt16, depth: Int) -> String {
        let streamURIRegex = try? NSRegularExpression(pattern: #"URI="([^"\r\n]+)""#)
        let playlistAttrRegex = try? NSRegularExpression(
            pattern: #"^#EXT-X-(MEDIA|I-FRAME-STREAM-INF|RENDITION-REPORT):"#)
        var variant = false
        var output: [String] = []
        let normalized = HLSAdblockCleaner.normalizeLineEndings(text)
        for line in normalized.split(separator: "\n", omittingEmptySubsequences: false) {
            let raw = String(line)
            let trim = raw.trimmingCharacters(in: .whitespaces)
            if trim.isEmpty {
                output.append(raw)
                continue
            }
            if !trim.hasPrefix("#") {
                if let linked = session.linkHandle(for: trim, base: base, manifest: variant,
                                                   depth: depth, port: port) {
                    output.append(linked)
                } else {
                    output.append(trim)
                }
                variant = false
                continue
            }
            if trim.hasPrefix("#EXT-X-STREAM-INF:") {
                variant = true
            }
            let playlistAttribute = playlistAttrRegex != nil
                && (HLSRegex.matches(playlistAttrRegex, trim) ?? false)
            if raw.contains("URI=\""), let streamURIRegex {
                // 状态机逐个替换 URI="..."（一行可能多个；JS 版对全部行生效）
                var replaced = ""
                var rest = Substring(raw)
                while true {
                    guard let open = rest.range(of: "URI=\"") else {
                        replaced += rest
                        break
                    }
                    let after = rest[open.upperBound...]
                    guard let close = after.firstIndex(of: "\"") else {
                        replaced += rest
                        break
                    }
                    let uri = String(after[..<close])
                    let linked = session.linkHandle(for: uri, base: base, manifest: playlistAttribute,
                                                    depth: depth, port: port) ?? uri
                    // 前缀切到匹配起点之前（JS 版整段替换 URI="…"，此处勿含匹配文本）
                    replaced += rest[rest.startIndex..<open.lowerBound]
                    replaced += "URI=\"\(linked)\""
                    rest = after[after.index(after: close)...]
                }
                output.append(replaced)
                continue
            }
            output.append(raw)
        }
        return output.joined(separator: "\n")
    }

    // MARK: - 海角本地解码代理（/bentv/hj/{img,key,m3u8}）

    private static let hjAlphabet = Array("ABCD*EFGHIJKLMNOPQRSTUVWX#YZabcdefghijklmnopqrstuvwxyz1234567890")
    private static let hjLookup: [UInt8: Int] = {
        var map: [UInt8: Int] = [:]
        for (i, ch) in hjAlphabet.enumerated() {
            if let ascii = ch.asciiValue { map[ascii] = i }
        }
        return map
    }()
    private static let hjHeaders: [String: String] = [
        "Referer": "https://haijiao.com/",
        "Origin": "https://haijiao.com",
        "User-Agent": defaultUA,
    ]

    private func routeHaiJiao(_ box: ConnectionBox, request: HTTPRequest) async {
        guard let urlComponents = URLComponents(string: "http://127.0.0.1" + request.path) else {
            send(box.connection, status: 400, headers: [:], body: Data(), headOnly: request.method == "HEAD")
            return
        }
        let path = urlComponents.path
        let query = Dictionary(uniqueKeysWithValues: (urlComponents.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        let headOnly = request.method == "HEAD"

        do {
            if path == "/bentv/hj/img" {
                guard let raw = query["url"], let upstream = URL(string: raw) else {
                    send(box.connection, status: 400, headers: [:], body: Data(), headOnly: headOnly)
                    return
                }
                var req = URLRequest(url: upstream, timeoutInterval: 20)
                for (k, v) in Self.hjHeaders { req.setValue(v, forHTTPHeaderField: k) }
                let (data, resp) = try await URLSession.shared.data(for: req)
                if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    send(box.connection, status: http.statusCode,
                         headers: ["Cache-Control": "no-store"], body: Data(), headOnly: headOnly)
                    return
                }
                let text = String(decoding: data, as: UTF8.self)
                var decoded = Self.hjCustomBase64Decode(text)
                var contentType = "application/octet-stream"
                if let s1 = String(data: decoded, encoding: .utf8), s1.hasPrefix("data:"),
                   let comma = s1.firstIndex(of: ",") {
                    let mime = s1[s1.index(s1.startIndex, offsetBy: 5)..<comma].lowercased()
                    let payload = String(s1[s1.index(after: comma)...])
                    if let inner = Data(base64Encoded: payload, options: .ignoreUnknownCharacters) {
                        decoded = inner
                    }
                    contentType = mime.contains("png") ? "image/png" : (mime.contains("gif") ? "image/gif" : "image/jpeg")
                } else if decoded.count > 3 {
                    let b0 = decoded[0], b1 = decoded[1], b2 = decoded[2]
                    if b0 == 0xFF && b1 == 0xD8 { contentType = "image/jpeg" }
                    else if b0 == 0x89 && b1 == 0x50 { contentType = "image/png" }
                    else if b0 == 0x47 && b1 == 0x49 && b2 == 0x46 { contentType = "image/gif" }
                }
                send(box.connection, status: 200,
                     headers: ["Content-Type": contentType, "Cache-Control": "public, max-age=86400"],
                     body: decoded, headOnly: headOnly)
                return
            }

            if path == "/bentv/hj/key" {
                guard let kRaw = query["k"], let kURL = URL(string: kRaw),
                      let mRaw = query["m"], let mURL = URL(string: mRaw) else {
                    send(box.connection, status: 400, headers: [:], body: Data(), headOnly: headOnly)
                    return
                }
                var kReq = URLRequest(url: kURL, timeoutInterval: 20)
                var mReq = URLRequest(url: mURL, timeoutInterval: 20)
                for (k, v) in Self.hjHeaders {
                    kReq.setValue(v, forHTTPHeaderField: k)
                    mReq.setValue(v, forHTTPHeaderField: k)
                }
                let (rawKey, kResp) = try await URLSession.shared.data(for: kReq)
                if let kHttp = kResp as? HTTPURLResponse, !(200...299).contains(kHttp.statusCode) {
                    send(box.connection, status: kHttp.statusCode,
                         headers: ["Cache-Control": "no-store"], body: Data(), headOnly: headOnly)
                    return
                }
                let (matData, mResp) = try await URLSession.shared.data(for: mReq)
                if let mHttp = mResp as? HTTPURLResponse, !(200...299).contains(mHttp.statusCode) {
                    send(box.connection, status: mHttp.statusCode,
                         headers: ["Cache-Control": "no-store"], body: Data(), headOnly: headOnly)
                    return
                }
                let matText = String(decoding: matData, as: UTF8.self)
                let matBytes = Data(base64Encoded: matText, options: .ignoreUnknownCharacters) ?? Data()
                let n = min(rawKey.count, matBytes.count, 16)
                var out = Data(rawKey)
                for i in 0..<n { out[i] ^= matBytes[i] }
                send(box.connection, status: 200,
                     headers: ["Content-Type": "application/octet-stream", "Cache-Control": "no-store"],
                     body: out, headOnly: headOnly)
                return
            }

            if path == "/bentv/hj/m3u8" {
                guard let raw = query["url"], let upstream = URL(string: raw) else {
                    send(box.connection, status: 400, headers: [:], body: Data(), headOnly: headOnly)
                    return
                }
                var req = URLRequest(url: upstream, timeoutInterval: 20)
                for (k, v) in Self.hjHeaders { req.setValue(v, forHTTPHeaderField: k) }
                let (data, resp) = try await URLSession.shared.data(for: req)
                if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    send(box.connection, status: http.statusCode,
                         headers: ["Cache-Control": "no-store"], body: Data(), headOnly: headOnly)
                    return
                }
                guard let m3u8 = String(data: Self.decodeIfGzipped(data), encoding: .utf8) else {
                    send(box.connection, status: 502, headers: [:], body: Data(), headOnly: headOnly)
                    return
                }
                let matURL = raw.replacingOccurrences(of: ".m3u8", with: ".jpg", options: .caseInsensitive)
                guard let port = ensureListener() else {
                    send(box.connection, status: 502, headers: [:], body: Data(), headOnly: headOnly)
                    return
                }
                var outLines: [String] = []
                for line in m3u8.split(separator: "\n", omittingEmptySubsequences: false) {
                    let text = String(line)
                    let trim = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trim.hasPrefix("#EXT-X-KEY:"), let uriRange = trim.range(of: "URI=\""),
                       let endQuote = trim[uriRange.upperBound...].firstIndex(of: "\"") {
                        let keyPart = String(trim[uriRange.upperBound..<endQuote])
                        let keyURL = URL(string: keyPart, relativeTo: upstream)?.absoluteURL.absoluteString ?? keyPart
                        var kc = URLComponents()
                        kc.scheme = "http"
                        kc.host = "127.0.0.1"
                        kc.port = Int(port)
                        kc.path = "/bentv/hj/key"
                        kc.queryItems = [
                            URLQueryItem(name: "k", value: keyURL),
                            URLQueryItem(name: "m", value: matURL),
                        ]
                        if let proxyKeyURL = kc.string {
                            let replaced = text.replacingOccurrences(of: "URI=\"\(keyPart)\"", with: "URI=\"\(proxyKeyURL)\"")
                            outLines.append(replaced)
                            continue
                        }
                    }
                    if trim.isEmpty || trim.hasPrefix("#") {
                        outLines.append(text)
                    } else if trim.hasPrefix("http://") || trim.hasPrefix("https://") {
                        outLines.append(trim)
                    } else {
                        let resolved = URL(string: trim, relativeTo: upstream)?.absoluteURL.absoluteString ?? trim
                        outLines.append(resolved)
                    }
                }
                send(box.connection, status: 200,
                     headers: ["Content-Type": "application/vnd.apple.mpegurl", "Cache-Control": "no-store"],
                     body: Data(outLines.joined(separator: "\n").utf8), headOnly: headOnly)
                return
            }

            send(box.connection, status: 404, headers: [:], body: Data(), headOnly: headOnly)
        } catch {
            send(box.connection, status: 502,
                 headers: ["Content-Type": "text/plain; charset=utf-8"],
                 body: Data("haijiao proxy error: \(error)".utf8), headOnly: headOnly)
        }
    }

    private static func hjCustomBase64Decode(_ text: String) -> Data {
        var vals: [Int] = []
        vals.reserveCapacity(text.utf8.count)
        for byte in text.utf8 {
            if let idx = hjLookup[byte] { vals.append(idx) }
        }
        var out: [UInt8] = []
        out.reserveCapacity((vals.count * 3) / 4)
        var i = 0
        while i < vals.count {
            let o = vals[i]
            let r = (i + 1 < vals.count) ? vals[i + 1] : 64
            let s = (i + 2 < vals.count) ? vals[i + 2] : 64
            let l = (i + 3 < vals.count) ? vals[i + 3] : 64
            let n = ((15 & r) << 4) | (s >> 2)
            let b = ((3 & s) << 6) | (l == 64 ? 0 : l)
            out.append(UInt8(((o << 2) | (r >> 4)) & 255))
            if s != 64 { out.append(UInt8(n & 255)) }
            if l != 64 { out.append(UInt8(b & 255)) }
            i += 4
        }
        return Data(out)
    }

    // MARK: - HTTP 响应

    private func send(_ connection: NWConnection, status: Int, headers: [String: String],
                      body: Data, headOnly: Bool) {
        var head = "HTTP/1.1 \(status) \(Self.reasonPhrase(status))\r\n"
        var emittedLength = false
        for (name, value) in headers {
            head += "\(name): \(value)\r\n"
            if name.lowercased() == "content-length" { emittedLength = true }
        }
        if !emittedLength {
            // HEAD 也报完整 Content-Length（与 Arcane 一致：只省 body）
            head += "Content-Length: \(body.count)\r\n"
        }
        head += "Connection: close\r\n\r\n"
        var payload = Data(head.utf8)
        if !headOnly { payload.append(body) }
        connection.send(content: payload,
                        contentContext: .finalMessage,
                        isComplete: true,
                        completion: .contentProcessed { _ in
                            connection.cancel()
                        })
    }

    // MARK: - 会话统计（async 上下文经同步辅助收敛 NSLock）

    private func touchSession(_ session: HLSAdblockSession) {
        session.lock.lock()
        session.lastTouched = Date()
        session.lock.unlock()
    }

    private func recordBytes(_ session: HLSAdblockSession, count: Int) {
        session.lock.lock()
        session.observed = true
        session.bytes += count
        session.lock.unlock()
    }

    private func recordFallback(_ session: HLSAdblockSession) {
        session.lock.lock()
        session.fallbackCount += 1
        session.lock.unlock()
    }

    private func recordRemoval(_ session: HLSAdblockSession, key: String,
                               removed: HLSSRemovedSegment) {
        session.lock.lock()
        if session.removed.count < 10_000 { session.removed[key] = removed }
        session.lock.unlock()
    }

    private static func reasonPhrase(_ status: Int) -> String {
        switch status {
        case 200: return "OK"
        case 400: return "Bad Request"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 416: return "Range Not Satisfiable"
        case 502: return "Bad Gateway"
        default: return "OK"
        }
    }

    // MARK: - 工具

    private func session(forToken token: String) -> HLSAdblockSession? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return sessions[token]
    }

    private func normalizedHeaders(_ headers: [String: String]) -> [String: String] {
        var result: [String: String] = [:]
        for (name, value) in headers {
            let lower = name.lowercased()
            guard !["host", "connection", "content-length", "transfer-encoding",
                    "range", "accept-encoding"].contains(lower) else { continue }
            guard !name.contains("\r"), !name.contains("\n"),
                  !value.contains("\r"), !value.contains("\n") else { continue }
            result[lower] = value
        }
        return result
    }

    /// gzip 兜底解码（URLSession 通常已自动解压；magic 命中才动手）
    static func decodeIfGzipped(_ data: Data) -> Data {
        guard data.count > 18, data[data.startIndex] == 0x1f,
              data[data.startIndex + 1] == 0x8b else { return data }
        var offset = data.startIndex + 10
        let flags = data[data.startIndex + 3]
        if flags & 0x04 != 0 {
            guard offset + 2 <= data.endIndex else { return data }
            let extraLength = Int(data[offset]) | (Int(data[offset + 1]) << 8)
            offset += 2 + extraLength
        }
        if flags & 0x08 != 0 {
            while offset < data.endIndex, data[offset] != 0 { offset += 1 }
            offset += 1
        }
        if flags & 0x10 != 0 {
            while offset < data.endIndex, data[offset] != 0 { offset += 1 }
            offset += 1
        }
        if flags & 0x02 != 0 { offset += 2 }
        guard offset < data.endIndex else { return data }
        var payload = Data([0x78, 0x9c])
        payload.append(contentsOf: data[offset...])
        let capacity = max(64 * 1024, payload.count * 4)
        var buffer = [UInt8](repeating: 0, count: capacity)
        let decompressed = payload.withUnsafeBytes { raw -> Int in
            buffer.withUnsafeMutableBufferPointer { out -> Int in
                guard let base = raw.baseAddress else { return 0 }
                return compression_decode_buffer(out.baseAddress!, capacity, base,
                                                 payload.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard decompressed > 0 else { return data }
        return Data(buffer[0..<decompressed])
    }
}

extension HLSAdblockSession {
    func linkHandleEntry(_ handle: String) -> HLSLinkEntry? {
        lock.lock()
        defer { lock.unlock() }
        return links[handle]
    }
}
