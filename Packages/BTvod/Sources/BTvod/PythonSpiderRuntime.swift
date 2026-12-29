import Foundation

/// CatVod Python spider sidecar 运行时（M8）。
/// 子进程协议：python3 host.py <script.py> <base_dir>，stdin/stdout 逐行 JSON。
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
    private let bufferLock = NSLock()
    private var nextId = 0
    private var pending = Data()
    private var completedLines: [Data] = []
    private var lineSemaphore = DispatchSemaphore(value: 0)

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

        // 异步排空 stderr，避免 Python 脚本输出警告/堆栈填满 64KB 管道导致死锁
        stderrPipe.fileHandleForReading.readabilityHandler = { handle in
            _ = handle.availableData
        }

        // 异步收集 stdout 行并通过信号量唤醒等待方，彻底消除同步 availableData 永久阻塞
        stdoutPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard let self else { return }
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                self.lineSemaphore.signal()
                return
            }
            self.bufferLock.lock()
            self.pending.append(chunk)
            var emitted = 0
            while let newlineIndex = self.pending.firstIndex(of: 0x0A) {
                let line = self.pending.subdata(in: self.pending.startIndex..<newlineIndex)
                self.pending.removeSubrange(self.pending.startIndex...newlineIndex)
                self.completedLines.append(line)
                emitted += 1
            }
            self.bufferLock.unlock()
            for _ in 0..<emitted {
                self.lineSemaphore.signal()
            }
        }

        do {
            try process.run()
        } catch {
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            stdoutPipe.fileHandleForReading.readabilityHandler = nil
            throw SpiderError.launchFailed(String(describing: error))
        }
    }

    deinit {
        stderrPipe.fileHandleForReading.readabilityHandler = nil
        stdoutPipe.fileHandleForReading.readabilityHandler = nil
        if process.isRunning { process.terminate() }
    }

    public func call(_ method: String, arguments: [String] = []) throws -> String {
        try queue.sync { try runCall(method: method, arguments: arguments) }
    }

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
        guard let lineText = String(data: lineData, encoding: .utf8),
              let payload = (lineText + "\n").data(using: .utf8) else {
            throw SpiderError.scriptError("请求序列化失败")
        }
        do {
            try stdinPipe.fileHandleForWriting.write(contentsOf: payload)
        } catch {
            throw SpiderError.scriptError("写入子进程失败：\(error.localizedDescription)")
        }

        let deadline = Date().addingTimeInterval(30)
        while true {
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 {
                if process.isRunning { process.terminate() }
                throw SpiderError.timeout
            }
            if let line = popLine() {
                if let parsed = try parseLine(line, requestId: requestId) {
                    return parsed
                }
                continue
            }
            if !process.isRunning {
                throw SpiderError.scriptError("子进程异常退出")
            }
            let waitResult = lineSemaphore.wait(timeout: .now() + min(remaining, 1.0))
            if waitResult == .timedOut && deadline.timeIntervalSinceNow <= 0 {
                if process.isRunning { process.terminate() }
                throw SpiderError.timeout
            }
        }
    }

    private func popLine() -> Data? {
        bufferLock.lock()
        defer { bufferLock.unlock() }
        guard !completedLines.isEmpty else { return nil }
        return completedLines.removeFirst()
    }

    private func parseLine(_ line: Data, requestId: Int) throws -> String? {
        guard !line.isEmpty,
              let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let responseId = object["id"] as? Int,
              responseId == requestId else {
            return nil
        }
        if let error = object["error"] as? String {
            throw SpiderError.scriptError(error)
        }
        guard let result = object["result"],
              JSONSerialization.isValidJSONObject(result),
              let data = try? JSONSerialization.data(withJSONObject: result) else {
            return "{}"
        }
        return String(data: data, encoding: .utf8) ?? "{}"
    }
}
