import Foundation
import CQuickJS

/// FongMi JS spider 运行时（M7）：QuickJS 内嵌 + `req`/`console` 原生桥 + `__JS_SPIDER__` 约定。
/// 单线程约束：所有调用经串行 queue；`req` 在 VM 线程内同步 HTTP（信号量等待）。
/// 参考实现约定：CatVodSpider / FongMi TV 的 js spider（init/home/homeVod/category/detail/play/search）。
public final class JsSpiderRuntime {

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

    public init(source: String) throws {
        queue = DispatchQueue(label: "btvod.js-spider")
        let rt = cj_new_runtime()
        cj_set_memory_limit(rt, 64 * 1024 * 1024)
        let ctx = cj_new_context(rt)
        runtime = rt
        context = ctx
        installBridge(ctx)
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

    /// 调用 spider 入口函数，返回其 JSON 字符串结果
    public func call(_ name: String, arguments: [String] = []) throws -> String {
        try queue.sync {
            guard let context else { throw SpiderError.callFailed("运行时已释放") }
            let ctx = context
            let global = cj_get_global(ctx)
            defer { cj_free_value(ctx, global) }
            let spider = cj_get_property_str(ctx, global, "__JS_SPIDER__")
            defer { cj_free_value(ctx, spider) }
            guard cj_is_object(spider) else { throw SpiderError.missingSpider(name) }
            let funcValue = cj_get_property_str(ctx, spider, name)
            defer { cj_free_value(ctx, funcValue) }
            guard !cj_is_undefined(funcValue) else { throw SpiderError.missingSpider(name) }

            var argv = arguments.map { cj_new_string(ctx, $0) }
            let result = argv.withUnsafeMutableBufferPointer { buffer in
                cj_call(ctx, funcValue, spider, Int32(arguments.count), buffer.baseAddress)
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
        guard let ctx, cj_is_object(exception) else { return "未知错误" }
        let message = cj_get_property_str(ctx, exception, "message")
        defer { cj_free_value(ctx, message) }
        guard cj_is_string(message), let raw = cj_to_c_string(ctx, message) else {
            return "未知错误"
        }
        defer { cj_free_c_string(ctx, raw) }
        return String(cString: raw)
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

    var headers: [String: String] = [:]
    if argc >= 2 {
        let options = argv[1]
        if cj_is_object(options) {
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
    request.timeoutInterval = 20
    for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }

    let semaphore = DispatchSemaphore(value: 0)
    var statusCode = 0
    var body = Data()
    URLSession.shared.dataTask(with: request) { data, response, _ in
        if let http = response as? HTTPURLResponse { statusCode = http.statusCode }
        body = data ?? Data()
        semaphore.signal()
    }.resume()
    _ = semaphore.wait(timeout: .now() + 25)

    let result = cj_new_object(ctx)
    cj_set_property_str(ctx, result, "statusCode", cj_new_int32(ctx, Int32(statusCode)))
    cj_set_property_str(ctx, result, "content",
                       cj_new_string(ctx, String(data: body, encoding: .utf8) ?? ""))
    cj_set_property_str(ctx, result, "headers", cj_new_object(ctx))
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
