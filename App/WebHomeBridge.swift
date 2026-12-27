import SwiftUI
import WebKit
import Compression
import BTCore

/// webhome 页面请求主窗口切换分区（app.openLive / app.openVod → RootView 监听）
extension Notification.Name {
    static let bentvWebHomeNavigate = Notification.Name("bentv.webHome.navigate")
}

/// FongMi webhome 原生桥（移植参照：Arcane assets/webhome-sdk.js + 参考源码/webtv
/// `HomeWebBridge.java`/`WebCall.java` 的 invoke 契约）。
///
/// 链路：webhome-sdk.js（注入 WKWebView，定义 window.fm.*）→
/// `window.webkit.messageHandlers.fm.postMessage({id, method, payload})` →
/// 本类分发处理 → `evaluateJavaScript` 回调 `window.fongmiNative._res[id].resolve/reject`。
///
/// 配套 `NativeResourceGateway`：`native-resource://local/webResource?url=…&headers=…`
/// 自定义协议网关——页面经 `fm.res(url, {headers})` 取图/分片时由原生补上指定请求头。
///
/// 与 webtv 原版的已知差异（有意简化）：
/// - 无 bridge token/信任域分级（本地 App、用户主动浏览，全站信任）；
/// - 大结果不分块（evaluateJavaScript 内联返回，net.request 体上限 32MB）；
/// - player.control/status 仅最小实现（播放窗口未接远程控制总线）。
@MainActor
final class WebHomeBridge: NSObject, WKScriptMessageHandler {

    // MARK: - 输入

    let siteName: String
    let siteURL: String
    private weak var webView: WKWebView?

    /// 播放路由（player.playUrl / pan.play）：url + title + headers
    var onPlay: (@MainActor (String, String, [String: String]) -> Void)?
    /// 轻提示（ext.toast / 降级提示）
    var onToast: (@MainActor (String) -> Void)?
    /// 工具条显隐（ui.setToolbar / ui.restoreChrome）
    var onToolbar: (@MainActor (Bool) -> Void)?
    /// 最近播放提供器（app.history）
    var historyProvider: (@MainActor () -> [[String: Any]])?

    private var userScript: WKUserScript?

    private static let desktopUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
        + "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.4 Safari/605.1.15"
    private static let maxBodyBytes = 32 * 1024 * 1024

    init(siteName: String, siteURL: String) {
        self.siteName = siteName
        self.siteURL = siteURL
    }

    // MARK: - 挂接 / 摘除

    func attach(to webView: WKWebView) {
        self.webView = webView
        let configuration = webView.configuration
        configuration.userContentController.add(self, name: "fm")
        configuration.setURLSchemeHandler(NativeResourceGateway(), forURLScheme: "native-resource")
        if let sdk = BTResources.webHomeSDKSource {
            let script = WKUserScript(source: sdk, injectionTime: .atDocumentStart,
                                      forMainFrameOnly: false)
            configuration.userContentController.addUserScript(script)
            userScript = script
        }
    }

    func detach() {
        guard let webView else { return }
        // user script 随 configuration 一同废弃（WKUserContentController 无单个移除 API）
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "fm")
        webView.configuration.setURLSchemeHandler(nil, forURLScheme: "native-resource")
        userScript = nil
        self.webView = nil
    }

    // MARK: - 消息入口（WebKit 在主线程投递；协议方法非隔离，收敛回主 actor）

    nonisolated func userContentController(_ userContentController: WKUserContentController,
                                           didReceive message: WKScriptMessage) {
        MainActor.assumeIsolated {
            guard message.name == "fm",
                  let body = message.body as? [String: Any],
                  let id = body["id"] as? String,
                  let method = body["method"] as? String else { return }
            let payload = body["payload"] as? [String: Any] ?? [:]
            dispatch(id: id, method: method, payload: payload)
        }
    }

    private func dispatch(id: String, method: String, payload: [String: Any]) {
        switch method {
        case "net.request":
            Task { await netRequest(id: id, payload: payload) }
        case "net.resourceUrl":
            let url = payload["url"] as? String ?? ""
            resolve(id, Self.quote(gatewayURL(for: url, payload: payload)))
        case "player.playUrl":
            playURL(id: id, payload: payload)
        case "player.playVod", "player.playVodInline":
            playVOD(id: id, method: method, payload: payload)
        case "player.control", "player.preloadArtwork":
            resolve(id, [:])
        case "player.status":
            var status: [String: Any] = [:]
            if let played = PlayerWindowStore.shared.payload {
                status["url"] = played.url
                status["title"] = played.title
                status["playing"] = true
            }
            resolve(id, status)
        case "app.search":
            onToast?("网站内搜索暂不支持——请用侧边栏「点播」搜索框")
            resolve(id, [:])
        case "app.openLive":
            navigate(to: .live)
            resolve(id, [:])
        case "app.openVod":
            navigate(to: .vod)
            resolve(id, [:])
        case "app.openKeep", "app.history":
            if method == "app.history", let provider = historyProvider {
                resolve(id, provider())
            } else {
                onToast?("「收藏/最近」请走侧边栏分区")
                resolve(id, [:])
            }
        case "app.openSetting":
            NSApp.activate()
            NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
            resolve(id, [:])
        case "pan.check":
            resolve(id, [])
        case "pan.play":
            playURL(id: id, payload: payload)
        case "cache.get":
            resolve(id, cachedString(key: payload["k"] as? String ?? payload["key"] as? String ?? "",
                                     rule: payload["rule"] as? String))
        case "cache.set":
            cacheSet(payload)
            resolve(id, [:])
        case "cache.del":
            cacheDel(payload)
            resolve(id, [:])
        case "cache.clear":
            cacheClear(rule: payload["rule"] as? String)
            resolve(id, [:])
        case "device.info":
            resolve(id, deviceInfo())
        case "site.info":
            resolve(id, [
                "key": siteName, "name": siteName,
                "homePage": siteURL, "type": 3, "header": [:],
            ])
        case "config.info":
            resolve(id, [
                "id": "", "url": siteURL, "desc": siteName,
                "driveCheck": false, "familyFilterEnabled": false,
                "familyFilterKeywords": [],
            ])
        case "ext.info":
            resolve(id, [
                "siteKey": siteName, "siteName": siteName, "homePage": siteURL,
                "enabled": true, "matched": 0, "ready": 0,
            ])
        case "ext.log":
            let message = payload["message"] as? String ?? ""
            let data = payload["data"] == nil ? "" : String(describing: payload["data"]!)
            print("[webhome] \(message)\(data.isEmpty ? "" : " | \(data)")")
            resolve(id, [:])
        case "ext.toast":
            if let message = payload["message"] as? String, !message.isEmpty {
                onToast?(message)
            }
            resolve(id, [:])
        case "ui.setToolbar":
            onToolbar?(payload["visible"] as? Bool ?? true)
            resolve(id, [:])
        case "ui.setChrome":
            resolve(id, [:])
        case "ui.restoreChrome":
            onToolbar?(true)
            resolve(id, [:])
        case "ui.getViewport":
            let bounds = webView?.bounds ?? .zero
            resolve(id, ["width": Int(bounds.width), "height": Int(bounds.height)])
        case "navigation.back":
            if let webView, webView.canGoBack { webView.goBack() }
            resolve(id, [:])
        case "navigation.reload":
            webView?.reload()
            resolve(id, [:])
        default:
            // 未知方法容错：回空对象，避免页面 await 永挂（SDK 60s 超时兜底）
            resolve(id, [:])
        }
    }

    private func navigate(to section: BentvSection) {
        NotificationCenter.default.post(name: .bentvWebHomeNavigate,
                                        object: nil, userInfo: ["section": section.rawValue])
    }

    // MARK: - 播放路由

    private func playURL(id: String, payload: [String: Any]) {
        guard let url = payload["url"] as? String, !url.isEmpty else {
            resolve(id, [:])
            return
        }
        let title = (payload["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? url
        var headers: [String: String] = [:]
        if let dict = payload["headers"] as? [String: Any] {
            for (key, value) in dict {
                if let text = value as? String { headers[key] = text }
            }
        }
        // 与 webtv 不同：headers 直接透传播放器（KSOptions），不走资源网关二跳
        onPlay?(url, title, headers)
        resolve(id, [:])
    }

    private func playVOD(id: String, method: String, payload: [String: Any]) {
        // BENTV-next 网站面未接点播 spider：有 url 直连播放，否则降级提示
        if let url = payload["url"] as? String, !url.isEmpty {
            let title = (payload["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? url
            onPlay?(url, title, [:])
            resolve(id, ["siteKey": "", "vodId": payload["vodId"] as? String ?? ""])
            return
        }
        onToast?("「\(siteName)」的点播直连暂不支持（\(method)）——请用侧边栏「点播」")
        resolve(id, [:])
    }

    // MARK: - net.request（对齐 webtv WebCall.toJson 响应形状）

    private func netRequest(id: String, payload: [String: Any]) async {
        guard let urlString = (payload["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !urlString.isEmpty,
              var urlComponents = URLComponents(string: urlString),
              let scheme = urlComponents.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              let url = URL(string: urlString) else {
            resolve(id, errorBody("Unsupported url"))
            return
        }

        let method = ((payload["method"] as? String) ?? "GET").uppercased()
        let includeCookies = (payload["credentials"] as? String) == "include"
        let timeout = max(1, min(120, payload["timeout"] as? Int ?? 30))
        let responseType = payload["responseType"] as? String

        var request = URLRequest(url: url)
        request.timeoutInterval = TimeInterval(timeout)
        request.httpMethod = method
        request.setValue(Self.desktopUA, forHTTPHeaderField: "User-Agent")
        if let headerObject = payload["headers"] as? [String: Any] {
            for (key, value) in headerObject {
                if let text = value as? String { request.setValue(text, forHTTPHeaderField: key) }
            }
        }
        if !["GET", "HEAD"].contains(method), let body = payload["body"] as? String {
            request.httpBody = Data(body.utf8)
            if request.value(forHTTPHeaderField: "Content-Type") == nil {
                request.setValue("text/plain; charset=utf-8", forHTTPHeaderField: "Content-Type")
            }
        }

        // credentials=include：携带该站 cookie（与 WKWebView 登录态同源）
        if includeCookies, let webView {
            let cookies = (try? await webView.configuration.websiteDataStore
                .httpCookieStore.allCookies()) ?? []
            let host = url.host ?? ""
            let relevant = cookies.filter { cookie in
                let domain = cookie.domain.hasPrefix(".") ? String(cookie.domain.dropFirst()) : cookie.domain
                return host == domain || host.hasSuffix("." + domain)
            }
            if !relevant.isEmpty {
                let header = relevant.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
                request.setValue(header, forHTTPHeaderField: "Cookie")
            }
        }

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                resolve(id, errorBody("Invalid response"))
                return
            }
            let bytes = Self.decodeIfGzipped(data)

            // Set-Cookie 收集 + 回写 WKWebView cookie store（登录态延续）
            var setCookies: [String] = []
            if includeCookies, let webView {
                let store = webView.configuration.websiteDataStore.httpCookieStore
                for (key, value) in http.allHeaderFields
                where String(describing: key).lowercased() == "set-cookie" {
                    let text = String(describing: value)
                    setCookies.append(text)
                    if let cookie = HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": text],
                                                       for: url).first {
                        await store.setCookie(cookie)
                    }
                }
            }

            var result: [String: Any] = [
                "ok": (200...299).contains(http.statusCode),
                "status": http.statusCode,
                "url": http.url?.absoluteString ?? urlString,
                "headers": Self.headerDictionary(http.allHeaderFields),
                "cookies": setCookies,
            ]

            switch responseType {
            case "base64":
                result["body"] = bytes.base64EncodedString()
            case "json":
                if let object = try? JSONSerialization.jsonObject(with: bytes),
                   JSONSerialization.isValidJSONObject(object) {
                    result["body"] = object
                } else {
                    result["body"] = String(data: bytes, encoding: .utf8) ?? ""
                }
            default:
                result["body"] = String(data: bytes, encoding: .utf8)
                    ?? String(data: bytes, encoding: .isoLatin1) ?? ""
            }
            resolve(id, result)
        } catch {
            resolve(id, errorBody(String(describing: error)))
        }
    }

    private func errorBody(_ message: String) -> [String: Any] {
        ["ok": false, "status": 500, "body": "", "error": message, "headers": [:] as [String: String]]
    }

    private static func headerDictionary(_ fields: [AnyHashable: Any]) -> [String: [String]] {
        var result: [String: [String]] = [:]
        for (key, value) in fields {
            result[String(describing: key)] = [String(describing: value)]
        }
        return result
    }

    // MARK: - 资源网关地址（fm.res / net.resourceUrl）

    private func gatewayURL(for target: String, payload: [String: Any]) -> String {
        var out = "native-resource://local/webResource?url="
            + (target.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? target)
        if let headers = payload["headers"] as? [String: Any],
           let data = try? JSONSerialization.data(withJSONObject: headers),
           let text = String(data: data, encoding: .utf8) {
            out += "&headers=" + (text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? text)
        }
        if (payload["credentials"] as? String) == "include" {
            out += "&credentials=include"
        }
        return out
    }

    // MARK: - cache.*（UserDefaults 命名空间隔离，语义对齐 webtv Prefers+cacheKey）

    private var cachePrefix: String {
        let hash = abs(siteURL.hashValue)
        return "bentv.webhome.cache.\(hash)."
    }

    private static func sanitize(_ value: String?) -> String {
        guard let value else { return "" }
        return String(value.filter { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" || $0 == "." })
    }

    private func cacheKey(key rawKey: String, rule: String?) -> String {
        let rulePart = Self.sanitize(rule).isEmpty ? "" : Self.sanitize(rule) + "_"
        return cachePrefix + rulePart + Self.sanitize(rawKey)
    }

    private func cachedString(key rawKey: String, rule: String?) -> Any {
        UserDefaults.standard.string(forKey: cacheKey(key: rawKey, rule: rule)) ?? NSNull()
    }

    private func cacheSet(_ payload: [String: Any]) {
        let rawKey = (payload["k"] as? String) ?? (payload["key"] as? String) ?? ""
        let value = (payload["v"] as? String) ?? (payload["value"] as? String) ?? ""
        UserDefaults.standard.set(value, forKey: cacheKey(key: rawKey, rule: payload["rule"] as? String))
    }

    private func cacheDel(_ payload: [String: Any]) {
        let rawKey = (payload["k"] as? String) ?? (payload["key"] as? String) ?? ""
        UserDefaults.standard.removeObject(forKey: cacheKey(key: rawKey, rule: payload["rule"] as? String))
    }

    private func cacheClear(rule: String?) {
        let defaults = UserDefaults.standard
        let prefix = cachePrefix + (Self.sanitize(rule).isEmpty ? "" : Self.sanitize(rule) + "_")
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(prefix) {
            defaults.removeObject(forKey: key)
        }
    }

    // MARK: - device.info

    private func deviceInfo() -> [String: Any] {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let osVersion = "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
        return [
            "model": "Mac", "brand": "Apple", "manufacturer": "Apple",
            "platform": "macos", "osName": "macOS", "osVersion": osVersion,
            "app": "BENTV", "appVersion": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
        ]
    }

    // MARK: - resolve/reject 回程（兼容 _res[id] 与 fongmiNative.resolve 双约定）

    private func resolve(_ id: String, _ object: Any?) {
        var json = "null"
        if let object {
            // 任意合法 JSON 值包数组序列化（fragmentsAllowed）再剥壳：
            // 顶层裸字符串/标量走 data(withJSONObject:options:[]) 会抛
            // NSException——try? 抓不住 ObjC 异常（网关 resolve 闪退根因）
            let jsonOK = object is [Any] || object is [String: Any] || object is String
                || object is Int || object is Double || object is Bool
                || object is NSNull
            var sanitized: Any = object
            if let d = object as? Double, d.isInfinite || d.isNaN { sanitized = NSNull() }
            if jsonOK,
               let data = try? JSONSerialization.data(withJSONObject: [sanitized],
                                                      options: [.fragmentsAllowed]),
               var fragment = String(data: data, encoding: .utf8) {
                fragment.removeFirst()
                fragment.removeLast()
                json = fragment
            }
        }
        evaluate(id: id, action: "resolve", argument: json)
    }

    private func reject(_ id: String, _ message: String) {
        var json = "\"\""
        if let data = try? JSONSerialization.data(withJSONObject: [message], options: [.fragmentsAllowed]),
           var text = String(data: data, encoding: .utf8) {
            text.removeFirst()
            text.removeLast()
            json = text
        }
        evaluate(id: id, action: "reject", argument: json)
    }

    private func evaluate(id: String, action: String, argument: String) {
        let safeID = id.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let script = """
        (function(){var n=window.fongmiNative;if(!n)return;var r=n._res&&n._res["\(safeID)"]; \
        if(r){r.\(action)(\(argument));}else if(n.\(action)){n.\(action)("\
        \(safeID)",\(argument));}})();
        """
        webView?.evaluateJavaScript(script, completionHandler: nil)
    }

    private static func quote(_ text: String) -> String {
        if let data = try? JSONSerialization.data(withJSONObject: [text], options: [.fragmentsAllowed]),
           var out = String(data: data, encoding: .utf8) {
            out.removeFirst()
            out.removeLast()
            return out
        }
        return "\"\""
    }

    // MARK: - gzip 兜底解码（URLSession 已自动解时 magic 不会命中）

    private static func decodeIfGzipped(_ data: Data) -> Data {
        guard data.count > 18, data[data.startIndex] == 0x1f, data[data.startIndex + 1] == 0x8b else {
            return data
        }
        // 跳 gzip 头（10 字节 + FEXTRA/FNAME/FCOMMENT/FHCRC 可选段）
        var offset = data.startIndex + 10
        guard data.startIndex + 10 <= data.endIndex else { return data }
        let flags = data[data.startIndex + 3]
        if flags & 0x04 != 0 { // FEXTRA
            guard offset + 2 <= data.endIndex else { return data }
            let extraLen = Int(data[offset]) | (Int(data[offset + 1]) << 8)
            offset += 2 + extraLen
        }
        if flags & 0x08 != 0 { // FNAME
            while offset < data.endIndex, data[offset] != 0 { offset += 1 }
            offset += 1
        }
        if flags & 0x10 != 0 { // FCOMMENT
            while offset < data.endIndex, data[offset] != 0 { offset += 1 }
            offset += 1
        }
        if flags & 0x02 != 0 { offset += 2 } // FHCRC
        guard offset < data.endIndex else { return data }
        // 裸 deflate → 垫 zlib 头（0x78 0x9c 校验和合法）交给 COMPRESSION_ZLIB
        var payload = Data([0x78, 0x9c])
        payload.append(contentsOf: data[offset...])
        let capacity = max(64 * 1024, payload.count * 4)
        var buffer = [UInt8](repeating: 0, count: capacity)
        let decompressed = buffer.withUnsafeMutableBufferPointer { out -> Int in
            payload.withUnsafeBytes { raw -> Int in
                guard let base = raw.baseAddress else { return 0 }
                return compression_decode_buffer(out.baseAddress!, capacity, base,
                                                 payload.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard decompressed > 0 else { return data }
        return Data(buffer[0..<decompressed])
    }
}

// MARK: - native-resource 协议网关

/// `native-resource://local/webResource?url=<enc>&headers=<enc>&credentials=include`
/// 页面经 fm.res()/fm.net.resourceUrl() 生成的资源地址：由原生带指定头/cookie 回源，
/// 解决 CDN 校验 UA/Referer 时 <img>/<video>/分片 403 的问题（对齐 webtv Server /webResource）。
final class NativeResourceGateway: NSObject, WKURLSchemeHandler {

    /// WKURLSchemeTask 非 Sendable；经盒子过主 actor 边界
    private struct TaskBox: @unchecked Sendable {
        let task: WKURLSchemeTask
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        let box = TaskBox(task: urlSchemeTask)
        Task { @MainActor [webView] in
            await Self.serve(webView: webView, task: box.task)
        }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {
        // 停止回调后不再触碰 task（WebKit 约定）：serve 内的回调尽力而为
    }

    @MainActor
    private static func serve(webView: WKWebView, task: WKURLSchemeTask) async {
        guard let requestURL = task.request.url,
              let components = URLComponents(url: requestURL, resolvingAgainstBaseURL: false),
              let items = components.queryItems,
              let targetString = items.first(where: { $0.name == "url" })?.value,
              let target = URL(string: targetString),
              ["http", "https"].contains(target.scheme?.lowercased() ?? "") else {
            task.didFailWithError(NSError(domain: "native-resource", code: 400))
            return
        }

        var request = URLRequest(url: target)
        request.timeoutInterval = 30
        let ua = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
            + "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.4 Safari/605.1.15"
        request.setValue(ua, forHTTPHeaderField: "User-Agent")
        if let headersText = items.first(where: { $0.name == "headers" })?.value,
           let data = headersText.data(using: .utf8),
           let headers = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            for (key, value) in headers {
                if let text = value as? String { request.setValue(text, forHTTPHeaderField: key) }
            }
        }
        if items.contains(where: { $0.name == "credentials" && $0.value == "include" }) {
            let cookies = (try? await webView.configuration.websiteDataStore
                .httpCookieStore.allCookies()) ?? []
            let host = target.host ?? ""
            let relevant = cookies.filter { cookie in
                let domain = cookie.domain.hasPrefix(".") ? String(cookie.domain.dropFirst()) : cookie.domain
                return host == domain || host.hasSuffix("." + domain)
            }
            if !relevant.isEmpty {
                request.setValue(relevant.map { "\($0.name)=\($0.value)" }.joined(separator: "; "),
                                 forHTTPHeaderField: "Cookie")
            }
        }

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard var http = response as? HTTPURLResponse else {
                task.didFailWithError(NSError(domain: "native-resource", code: 502))
                return
            }
            // 源站漏发 Content-Type 时按扩展名回填（<img>/<video> 依赖 MIME 渲染）
            if http.value(forHTTPHeaderField: "Content-Type") == nil,
               let mime = mimeType(for: target) {
                http = HTTPURLResponse(url: http.url ?? target, statusCode: http.statusCode,
                                       httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": mime])
                    ?? http
            }
            task.didReceive(http)
            task.didReceive(data)
            task.didFinish()
        } catch {
            task.didFailWithError(error)
        }
    }

    private static func mimeType(for target: URL) -> String? {
        switch target.pathExtension.lowercased() {
        case "jpg", "jpeg": return "image/jpeg"
        case "png": return "image/png"
        case "webp": return "image/webp"
        case "gif": return "image/gif"
        case "mp4", "m4v": return "video/mp4"
        case "ts": return "video/mp2t"
        case "m3u8": return "application/vnd.apple.mpegurl"
        case "m4s": return "video/iso.segment"
        case "mp3", "m4a": return "audio/mp4"
        case "vtt": return "text/vtt"
        default: return nil
        }
    }
}
