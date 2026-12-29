import Foundation
import CQuickJS

/// FongMi JS spider 运行时（M7）：QuickJS 内嵌 + `req`/`console` 原生桥 + `__JS_SPIDER__` 约定。
/// 单线程约束：所有调用经串行 queue；`req` 在 VM 线程内同步 HTTP（信号量等待）。
/// 参考实现约定：CatVodSpider / FongMi TV 的 js spider（init/home/homeVod/category/detail/play/search）。
/// @unchecked Sendable：可变状态（context/runtime）仅 init 写、queue 内读；异步重载
/// 经 queue.async 收敛到同一条串行队列，语义与同步版一致。
public final class JsSpiderRuntime: @unchecked Sendable {

    public enum SpiderError: Error, CustomStringConvertible {
        case evaluateFailed(String)
        case callFailed(String)
        case missingSpider(String)

        public var description: String {
            switch self {
            case .evaluateFailed(let message): return "spider 脚本加载失败：\(message)"
            case .callFailed(let message): return "spider 调用失败：\(message)"
            case .missingSpider(let name): return "脚本未导出 __JS_SPIDER__.\(name)"
            }
        }
    }

    private let runtime: OpaquePointer?
    private let context: OpaquePointer?
    private let queue: DispatchQueue

    /// 宿主注入本地代理端口提供器（供需要本机解码代理的 Widget 脚本读取 `globalThis.__localProxyBase`）
    public nonisolated(unsafe) static var localProxyPortProvider: (() -> UInt16?)?

    public init(source: String, memoryLimitBytes: Int = 256 * 1024 * 1024) throws {
        // 256MB：64MB 时 Pornhub 详情页（整页 HTML 数 MB + regex/cheerio 解析）
        // 会 out of memory（网络探针实证）；上限非预分配，按实际用量计
        queue = DispatchQueue(label: "btvod.js-spider")
        let rt = cj_new_runtime()
        cj_set_memory_limit(rt, memoryLimitBytes)
        let ctx = cj_new_context(rt)
        runtime = rt
        context = ctx
        installBridge(ctx)
        // Widget 协议兼容层（WebHomeTV Widget 方言站源）：源里用到 Widget.* 才注入
        if source.contains("WidgetMetadata") || source.contains("Widget.http")
            || source.contains("Widget.html") || source.contains("Widget.tmdb") {
            if let compatURL = Bundle.module.url(forResource: "WidgetCompat", withExtension: "js",
                                                 subdirectory: "Resources"),
               var compatSource = try? String(contentsOf: compatURL, encoding: .utf8) {
                // TMDB API Key + 本地代理基址注入
                let tmdbKey = UserDefaults.standard.string(forKey: "bentv.tmdbApiKey") ?? ""
                let proxyBase = Self.localProxyPortProvider?().map { "http://127.0.0.1:\($0)" } ?? ""
                compatSource = "globalThis.__tmdbApiKey = " + jsonEscape(tmdbKey) + ";\n"
                    + "globalThis.__localProxyBase = " + jsonEscape(proxyBase) + ";\n"
                    + compatSource
                let compatResult = compatSource.withCString { ptr in
                    cj_eval(ctx, ptr, strlen(ptr), "<widget-compat>")
                }
                if cj_is_exception(compatResult) {
                    let message = extractMessage(ctx, compatResult)
                    cj_free_value(ctx, compatResult)
                    throw SpiderError.evaluateFailed("Widget 兼容层加载失败：\(message)")
                }
                cj_free_value(ctx, compatResult)
            }
        }
        let result = source.withCString { ptr in
            cj_eval(ctx, ptr, strlen(ptr), "<spider>")
        }
        if cj_is_exception(result) {
            let message = extractMessage(ctx, result)
            cj_free_value(ctx, result)
            throw SpiderError.evaluateFailed(message)
        }
        cj_free_value(ctx, result)
    }

    deinit {
        if let context { cj_free_context(context) }
        if let runtime { cj_free_runtime(runtime) }
    }

    /// 调用 spider 入口函数（__JS_SPIDER__ 约定），返回其 JSON 字符串结果
    public func call(_ name: String, arguments: [String] = []) throws -> String {
        try queue.sync { try runInvoke(name: name, arguments: arguments, fromGlobal: false) }
    }

    /// async 版 call：JS 串行队列后台执行，主线程不被 spider 网络/解析占用
    /// （同名重载——async 上下文调用点自动升级，点击卡片鼠标不再转圈）
    public func call(_ name: String, arguments: [String] = []) async throws -> String {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
            queue.async {
                do {
                    continuation.resume(returning: try self.runInvoke(name: name, arguments: arguments, fromGlobal: false))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// 调用全局顶层函数（Widget 协议约定：loadHot/loadDetail/loadResource/search 等）
    public func callGlobal(_ name: String, arguments: [String] = []) throws -> String {
        try queue.sync { try runInvoke(name: name, arguments: arguments, fromGlobal: true) }
    }

    /// async 版 callGlobal（语义同 call，fromGlobal = true）
    public func callGlobal(_ name: String, arguments: [String] = []) async throws -> String {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
            queue.async {
                do {
                    continuation.resume(returning: try self.runInvoke(name: name, arguments: arguments, fromGlobal: true))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// 调用全局 async 函数（Widget 协议函数均为 async，返回 Promise）：
    /// 挂 then 捕获 → 泵送微任务直至 settled → 取回结果 JSON。
    public func callAsyncGlobal(_ name: String, arguments: [String] = []) throws -> String {
        try queue.sync { try runAsyncGlobal(name: name, arguments: arguments) }
    }

    /// async 版 callAsyncGlobal：主线程不被 JS 执行/网络/泵送占用
    public func callAsyncGlobal(_ name: String, arguments: [String] = []) async throws -> String {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
            queue.async {
                do {
                    continuation.resume(returning: try self.runAsyncGlobal(name: name, arguments: arguments))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func runAsyncGlobal(name: String, arguments: [String]) throws -> String {
            guard let context, let runtime else {
                throw SpiderError.callFailed("运行时已释放")
            }
            let ctx = context
            let argumentsJSON = "[" + arguments.map { argument in
                // 对象/数组形态参数按 JSON 原文注入（Widget 函数约定接收对象），其余转字符串字面量
                let trimmed = argument.trimmingCharacters(in: .whitespacesAndNewlines)
                if (trimmed.hasPrefix("{") || trimmed.hasPrefix("[")),
                   (try? JSONSerialization.jsonObject(with: Data(trimmed.utf8))) != nil {
                    return trimmed
                }
                return jsonEscape(argument)
            }.joined(separator: ",") + "]"
            let script = """
            globalThis.__widgetDone = false;
            globalThis.__widgetResult = null;
            (function () {
              var __fn = globalThis.\(name);
              if (typeof __fn !== "function") {
                __widgetDone = true;
                __widgetResult = { __missing: true, error: "missing function \(name)" };
                return;
              }
              Promise.resolve(__fn.apply(null, \(argumentsJSON))).then(
                function (value) { __widgetResult = value; __widgetDone = true; },
                function (error) {
                  __widgetResult = { error: String((error && error.message) || error) };
                  __widgetDone = true;
                }
              );
            })();
            """
            let evaluated = script.withCString { ptr in
                cj_eval(ctx, ptr, strlen(ptr), "<widget-async>")
            }
            if cj_is_exception(evaluated) {
                let message = extractMessage(ctx, evaluated)
                cj_free_value(ctx, evaluated)
                throw SpiderError.callFailed(message)
            }
            cj_free_value(ctx, evaluated)
            _ = cj_pump_jobs(runtime, ctx)

            let global = cj_get_global(ctx)
            defer { cj_free_value(ctx, global) }
            let done = cj_get_property_str(ctx, global, "__widgetDone")
            defer { cj_free_value(ctx, done) }
            guard cj_is_true(ctx, done) else {
                throw SpiderError.callFailed("\(name) 异步调用未在泵送上限内完成")
            }
            let result = cj_get_property_str(ctx, global, "__widgetResult")
            defer { cj_free_value(ctx, result) }
            if cj_is_object(result) {
                let missing = cj_get_property_str(ctx, result, "__missing")
                defer { cj_free_value(ctx, missing) }
                if cj_is_true(ctx, missing) {
                    let errorValue = cj_get_property_str(ctx, result, "error")
                    defer { cj_free_value(ctx, errorValue) }
                    let message: String = {
                        guard cj_is_string(errorValue), let raw = cj_to_c_string(ctx, errorValue) else {
                            return "未知错误"
                        }
                        defer { cj_free_c_string(ctx, raw) }
                        return String(cString: raw)
                    }()
                    throw SpiderError.missingSpider(message)
                }
            }
            if cj_is_string(result) {
                guard let raw = cj_to_c_string(ctx, result) else {
                    throw SpiderError.callFailed("字符串转换失败")
                }
                defer { cj_free_c_string(ctx, raw) }
                return String(cString: raw)
            }
            let stringified = cj_json_stringify(ctx, result)
            defer { cj_free_value(ctx, stringified) }
            guard let raw = cj_to_c_string(ctx, stringified) else {
                throw SpiderError.callFailed("序列化失败")
            }
            defer { cj_free_c_string(ctx, raw) }
            return String(cString: raw)
    }

    private func runInvoke(name: String, arguments: [String], fromGlobal: Bool) throws -> String {
            guard let context else { throw SpiderError.callFailed("运行时已释放") }
            let ctx = context
            let global = cj_get_global(ctx)
            defer { cj_free_value(ctx, global) }
            let holder: JSValue
            if fromGlobal {
                holder = global
            } else {
                holder = cj_get_property_str(ctx, global, "__JS_SPIDER__")
                defer { cj_free_value(ctx, holder) }
                guard cj_is_object(holder) else { throw SpiderError.missingSpider(name) }
            }
            let funcValue = cj_get_property_str(ctx, holder, name)
            defer { cj_free_value(ctx, funcValue) }
            guard !cj_is_undefined(funcValue) else { throw SpiderError.missingSpider(name) }

            var argv = arguments.map { cj_new_string(ctx, $0) }
            let result = argv.withUnsafeMutableBufferPointer { buffer in
                cj_call(ctx, funcValue, holder, Int32(arguments.count), buffer.baseAddress)
            }
            for value in argv { cj_free_value(ctx, value) }

            if cj_is_exception(result) {
                let message = extractMessage(ctx, result)
                cj_free_value(ctx, result)
                throw SpiderError.callFailed(message)
            }
            defer { cj_free_value(ctx, result) }
            if cj_is_string(result) {
                guard let raw = cj_to_c_string(ctx, result) else {
                    throw SpiderError.callFailed("字符串转换失败")
                }
                defer { cj_free_c_string(ctx, raw) }
                return String(cString: raw)
            }
            let stringified = cj_json_stringify(ctx, result)
            defer { cj_free_value(ctx, stringified) }
            guard let raw = cj_to_c_string(ctx, stringified) else {
                throw SpiderError.callFailed("序列化失败")
            }
            defer { cj_free_c_string(ctx, raw) }
            return String(cString: raw)
    }

    /// console.* 捕获的日志（排障用）
    public static func drainConsoleLog() -> [String] {
        ConsoleLog.shared.drain()
    }

    // MARK: - 内部

    private func installBridge(_ ctx: OpaquePointer?) {
        cj_set_req_impl_bits(unsafeBitCast(bentvReqImpl, to: UInt64.self))
        cj_set_console_impl_bits(unsafeBitCast(bentvConsoleImpl, to: UInt64.self))
        // req(url, options) → {statusCode, headers, content}（FongMi 约定）
        let reqFunc = cj_new_c_function_data(ctx, cj_req_tramp, 2, 0, 0, nil)
        let console = cj_new_object(ctx)
        for level in ["log", "error", "warn", "info"] {
            let levelFunc = cj_new_c_function_data(ctx, cj_console_tramp, 1, 0, 0, nil)
            cj_set_property_str(ctx, console, level, levelFunc)
        }
        let global = cj_get_global(ctx)
        cj_set_property_str(ctx, global, "req", reqFunc)
        cj_set_property_str(ctx, global, "console", console)
        cj_free_value(ctx, global)
    }

    private func extractMessage(_ ctx: OpaquePointer?, _ exception: JSValue) -> String {
        guard let ctx else { return "未知错误" }
        // QuickJS 中 eval/call 返回的 JS_EXCEPTION 只是占位哨兵，必须通过 JS_GetException 取出真实异常对象
        let actual = cj_get_exception(ctx)
        defer { cj_free_value(ctx, actual) }
        let target = cj_is_undefined(actual) ? exception : actual
        if cj_is_object(target) {
            let message = cj_get_property_str(ctx, target, "message")
            defer { cj_free_value(ctx, message) }
            if cj_is_string(message), let raw = cj_to_c_string(ctx, message) {
                defer { cj_free_c_string(ctx, raw) }
                let text = String(cString: raw)
                if !text.isEmpty { return text }
            }
        }
        if let raw = cj_to_c_string(ctx, target) {
            defer { cj_free_c_string(ctx, raw) }
            let text = String(cString: raw)
            if !text.isEmpty { return text }
        }
        return "未知错误"
    }
}

// MARK: - Swift 回调实现（@convention(c) 顶层函数，经 C 蹦床注册）

private typealias BentvCFunc = @convention(c) (
    OpaquePointer?, JSValue, Int32, UnsafePointer<JSValue>?, Int32, UnsafePointer<JSValue>?
) -> JSValue

/// req 原生桥：同步 HTTP。options.headers 对象逐键透传。
private let bentvReqImpl: BentvCFunc = { ctx, thisValue, argc, argv, magic, funcData in
    guard let ctx, let argv, argc >= 1 else { return cj_undefined() }
    var url = ""
    if let raw = cj_to_c_string(ctx, argv[0]) {
        url = String(cString: raw)
        cj_free_c_string(ctx, raw)
    }
    guard !url.isEmpty else { return cj_undefined() }

    var method = "GET"
    var bodyData: Data?
    var headers: [String: String] = [:]
    if argc >= 2 {
        let options = argv[1]
        if cj_is_object(options) {
            let methodValue = cj_get_property_str(ctx, options, "method")
            if cj_is_string(methodValue), let methodRaw = cj_to_c_string(ctx, methodValue) {
                let candidate = String(cString: methodRaw).trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                if !candidate.isEmpty { method = candidate }
                cj_free_c_string(ctx, methodRaw)
            }
            cj_free_value(ctx, methodValue)

            // bodyBase64：二进制请求体（如 AES 密文）经 base64 透传，绕开 UTF-8 字符串往返的字节损伤
            let bodyB64Value = cj_get_property_str(ctx, options, "bodyBase64")
            if cj_is_string(bodyB64Value), let b64Raw = cj_to_c_string(ctx, bodyB64Value) {
                bodyData = Data(base64Encoded: String(cString: b64Raw))
                cj_free_c_string(ctx, b64Raw)
            }
            cj_free_value(ctx, bodyB64Value)
            if bodyData == nil {
                let bodyValue = cj_get_property_str(ctx, options, "body")
                let dataValue = cj_is_undefined(bodyValue) ? cj_get_property_str(ctx, options, "data") : bodyValue
                if cj_is_string(dataValue), let bodyRaw = cj_to_c_string(ctx, dataValue) {
                    bodyData = String(cString: bodyRaw).data(using: .utf8)
                    cj_free_c_string(ctx, bodyRaw)
                } else if cj_is_object(dataValue) {
                    let stringified = cj_json_stringify(ctx, dataValue)
                    if cj_is_string(stringified), let jsonRaw = cj_to_c_string(ctx, stringified) {
                        bodyData = String(cString: jsonRaw).data(using: .utf8)
                        cj_free_c_string(ctx, jsonRaw)
                    }
                    cj_free_value(ctx, stringified)
                }
                if !cj_is_undefined(bodyValue) {
                    cj_free_value(ctx, bodyValue)
                } else {
                    cj_free_value(ctx, bodyValue)
                    cj_free_value(ctx, dataValue)
                }
            }

            let headerObject = cj_get_property_str(ctx, options, "headers")
            if cj_is_object(headerObject) {
                let count = max(cj_object_key_count(ctx, headerObject), 0)
                for index in 0..<count {
                    guard let keyRaw = cj_object_key_at(ctx, headerObject, index) else { continue }
                    let key = String(cString: keyRaw)
                    cj_free_c_string(ctx, keyRaw)
                    let valueValue = cj_object_value_at(ctx, headerObject, index)
                    if cj_is_string(valueValue), let valueRaw = cj_to_c_string(ctx, valueValue) {
                        headers[key] = String(cString: valueRaw)
                        cj_free_c_string(ctx, valueRaw)
                    }
                    cj_free_value(ctx, valueValue)
                }
            }
            cj_free_value(ctx, headerObject)
        }
    }

    var request = URLRequest(url: URL(string: url) ?? URL(string: "https://invalid.local")!)
    request.httpMethod = method
    request.timeoutInterval = 20
    if let bodyData, !bodyData.isEmpty {
        request.httpBody = bodyData
        if !headers.keys.contains(where: { $0.lowercased() == "content-type" }) {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
    }
    for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }

    final class SyncReqBox: @unchecked Sendable {
        let lock = NSLock()
        let semaphore = DispatchSemaphore(value: 0)
        var statusCode = 0
        var body = Data()
        var headers: [String: String] = [:]
    }
    let box = SyncReqBox()
    let task = URLSession.shared.dataTask(with: request) { data, response, _ in
        box.lock.lock()
        if let http = response as? HTTPURLResponse {
            box.statusCode = http.statusCode
            for (k, v) in http.allHeaderFields {
                if let ks = k as? String {
                    box.headers[ks] = String(describing: v)
                }
            }
        }
        box.body = data ?? Data()
        box.lock.unlock()
        box.semaphore.signal()
    }
    task.resume()
    if box.semaphore.wait(timeout: .now() + 25) == .timedOut {
        task.cancel()
    }

    box.lock.lock()
    let finalCode = box.statusCode
    let finalBody = box.body
    let finalHeaders = box.headers
    box.lock.unlock()

    let result = cj_new_object(ctx)
    cj_set_property_str(ctx, result, "statusCode", cj_new_int32(ctx, Int32(finalCode)))
    cj_set_property_str(ctx, result, "content",
                       cj_new_string(ctx, String(data: finalBody, encoding: .utf8) ?? ""))
    // contentBase64：二进制响应（UTF-8 解不掉的密文）的无损通道；文本响应同样带上，恒等冗余
    cj_set_property_str(ctx, result, "contentBase64",
                       cj_new_string(ctx, finalBody.base64EncodedString()))
    let hdrObj = cj_new_object(ctx)
    for (hk, hv) in finalHeaders {
        cj_set_property_str(ctx, hdrObj, hk, cj_new_string(ctx, hv))
    }
    cj_set_property_str(ctx, result, "headers", hdrObj)
    return result
}

/// console.* 捕获日志
private let bentvConsoleImpl: BentvCFunc = { ctx, thisValue, argc, argv, magic, funcData in
    guard let ctx, let argv else { return cj_undefined() }
    for index in 0..<Int(argc) {
        guard let raw = cj_to_c_string(ctx, argv[index]) else { continue }
        ConsoleLog.shared.append(String(cString: raw))
        cj_free_c_string(ctx, raw)
    }
    return cj_undefined()
}

/// JSON 字符串字面量转义（callAsyncGlobal 参数内插用）
private func jsonEscape(_ text: String) -> String {
    var out = "\""
    for character in text {
        switch character {
        case "\"": out += "\\\""
        case "\\": out += "\\\\"
        case "\n": out += "\\n"
        case "\r": out += "\\r"
        case "\t": out += "\\t"
        default: out.append(character)
        }
    }
    out += "\""
    return out
}

private final class ConsoleLog: @unchecked Sendable {
    static let shared = ConsoleLog()
    private let lock = NSLock()
    private var entries: [String] = []

    func append(_ entry: String) {
        lock.lock()
        entries.append(entry)
        lock.unlock()
    }

    func drain() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        let copy = entries
        entries = []
        return copy
    }
}
