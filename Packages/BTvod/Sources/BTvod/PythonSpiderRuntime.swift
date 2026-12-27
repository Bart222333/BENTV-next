import Foundation

/// CatVod Python spider sidecar 运行时（M8）。
/// 子进程协议：python3 host.py <script.py> <base_dir>，stdin/stdout 逐行 JSON。
/// base_dir 内含 base/spider.py 桩（CatVod Spider 基类桌面实现）。
/// @unchecked Sendable：可变状态（process/nextId/pending）仅经串行 queue 读写。
public final class PythonSpiderRuntime: @unchecked Sendable {

    public enum SpiderError: Error, CustomStringConvertible {
        case launchFailed(String)
        case timeout
        case scriptError(String)

        public var description: String {
            switch self {
            case .launchFailed(let message): return "python spider 启动失败：\(message)"
            case .timeout: return "python spider 调用超时"
            case .scriptError(let message): return "python spider 错误：\(message)"
            }
        }
    }

    private let process = Process()
    private let stdinPipe = Pipe()
    private let stdoutPipe = Pipe()
    private let stderrPipe = Pipe()
    private let queue = DispatchQueue(label: "btvod.python-spider")
    private var nextId = 0
    private var pending = Data()

    public init(scriptPath: String) throws {
        guard let hostURL = Bundle.module.url(forResource: "host", withExtension: "py",
                                              subdirectory: "Resources/PyHost") else {
            throw SpiderError.launchFailed("host.py 资源缺失")
        }
        let baseDir = hostURL.deletingLastPathComponent().path

        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["python3", hostURL.path, scriptPath, baseDir]
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        do {
            try process.run()
        } catch {
            throw SpiderError.launchFailed(String(describing: error))
        }
    }

    deinit {
        if process.isRunning { process.terminate() }
    }

    /// 同步调用 spider 方法（30s 超时），返回结果的 JSON 字符串
    public func call(_ method: String, arguments: [String] = []) throws -> String {
        try queue.sync { try runCall(method: method, arguments: arguments) }
    }

    /// async 版 call：子进程 I/O 与轮询在串行队列后台执行，主线程不被占用
    /// （同名重载——async 上下文调用点自动升级）
    public func call(_ method: String, arguments: [String] = []) async throws -> String {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
            queue.async {
                do {
                    continuation.resume(returning: try self.runCall(method: method, arguments: arguments))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func runCall(method: String, arguments: [String]) throws -> String {
        guard process.isRunning else { throw SpiderError.scriptError("子进程已退出") }
        nextId += 1
        let requestId = nextId
        var request: [String: Any] = ["id": requestId, "method": method]
        if !arguments.isEmpty { request["args"] = arguments }
        let lineData = try JSONSerialization.data(withJSONObject: request)
        guard let lineText = String(data: lineData, encoding: .utf8) else {
            throw SpiderError.scriptError("请求序列化失败")
        }
        stdinPipe.fileHandleForWriting.write((lineText + "\n").data(using: .utf8)!)

        let deadline = Date().addingTimeInterval(30)
        while Date() < deadline {
            if let response = try readResponse(requestId: requestId) {
                return response
            }
            usleep(20_000)
        }
        throw SpiderError.timeout
    }

    private func readResponse(requestId: Int) throws -> String? {
        let handle = stdoutPipe.fileHandleForReading
        while true {
            let chunk = handle.availableData
            guard !chunk.isEmpty else { return nil }
            pending.append(chunk)
            while let newlineIndex = pending.firstIndex(of: 0x0A) {
                let line = pending.subdata(in: pending.startIndex..<newlineIndex)
                pending.removeSubrange(pending.startIndex...newlineIndex)
                guard !line.isEmpty,
                      let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                      let responseId = object["id"] as? Int else { continue }
                guard responseId == requestId else { continue }
                if let error = object["error"] as? String {
                    throw SpiderError.scriptError(error)
                }
                guard let result = object["result"] else { return "{}" }
                guard JSONSerialization.isValidJSONObject(result) else { return "{}" }
                guard let data = try? JSONSerialization.data(withJSONObject: result) else {
                    return "{}"
                }
                return String(data: data, encoding: .utf8) ?? "{}"
            }
        }
    }
}
