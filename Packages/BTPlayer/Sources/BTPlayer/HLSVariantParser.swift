import Foundation

/// 播放器清晰度选项（统一承载 HLS master 变体与多流清晰度列表）
public struct BTQualityOption: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var label: String
    public var url: String
    public var height: Int
    public var bitrate: Int

    public init(id: String,
                label: String,
                url: String,
                height: Int = 0,
                bitrate: Int = 0) {
        self.id = id
        self.label = label
        self.url = url
        self.height = height
        self.bitrate = bitrate
    }
}

/// HLS Master Playlist（`#EXT-X-STREAM-INF`）清晰度解析与轻量探测。
/// - 仅对形似 HLS（`.m3u8`/`.m3u` 或本地去广告代理地址）发起读取；
/// - 使用流式读取限制最大 128KB，避免误读非清单媒体流。
public enum HLSVariantParser {

    /// 判断 URL 是否值得探测 HLS master 清单
    public static func shouldProbe(_ urlString: String) -> Bool {
        guard let url = URL(string: urlString.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else { return false }
        if url.host == "127.0.0.1", url.path.contains("/bentv/hls/") { return true }
        let path = url.path.lowercased()
        if path.hasSuffix(".m3u8") || path.hasSuffix(".m3u") { return true }
        if let query = url.query?.lowercased(), query.contains("m3u8") { return true }
        return false
    }

    /// 异步探测指定播放地址的 HLS 变体清晰度列表（非 master 清单返回空数组）
    public static func probe(urlString: String,
                             headers: [String: String] = [:]) async -> [BTQualityOption] {
        guard shouldProbe(urlString),
              let url = URL(string: urlString.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return []
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        // 本地 HLS 代理已内置上游头，直连时才附加站点头
        let isLocalProxy = url.host == "127.0.0.1" && url.path.contains("/bentv/hls/")
        if !isLocalProxy {
            for (key, value) in headers where !value.isEmpty {
                request.setValue(value, forHTTPHeaderField: key)
            }
        }
        do {
            let (bytes, response) = try await URLSession.shared.bytes(for: request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return []
            }
            var buffer = Data()
            buffer.reserveCapacity(8192)
            let maxBytes = 128 * 1024
            for try await byte in bytes {
                buffer.append(byte)
                if buffer.count == 7 {
                    let head = String(decoding: buffer, as: UTF8.self)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !head.hasPrefix("#EXTM3U") && !head.hasPrefix("#") {
                        return []
                    }
                }
                if buffer.count >= maxBytes { break }
            }
            let decoded = HLSAdblockProxyImpl.decodeIfGzipped(buffer)
            guard let text = String(data: decoded, encoding: .utf8) else { return [] }
            let base = (response as? HTTPURLResponse)?.url ?? url
            return parse(text: text, baseURL: base)
        } catch {
            return []
        }
    }

    /// 解析 HLS Master 清单文本中的 `#EXT-X-STREAM-INF` 变体列表（按分辨率/码率降序去重）
    public static func parse(text: String, baseURL: URL) -> [BTQualityOption] {
        let normalized = HLSAdblockCleaner.normalizeLineEndings(text)
        guard normalized.contains("#EXTM3U"), normalized.contains("#EXT-X-STREAM-INF:") else {
            return []
        }

        struct RawVariant {
            let height: Int
            let width: Int
            let bitrate: Int
            let explicitName: String?
            let url: String
        }

        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var rawVariants: [RawVariant] = []
        var pendingAttrLine: String?

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("#EXT-X-STREAM-INF:") {
                pendingAttrLine = String(line.dropFirst("#EXT-X-STREAM-INF:".count))
                continue
            }
            if line.hasPrefix("#") { continue }
            guard let attrLine = pendingAttrLine else { continue }
            pendingAttrLine = nil

            guard let resolved = resolveURL(line, against: baseURL) else { continue }
            let attrs = parseAttributes(attrLine)
            let (width, height) = parseResolution(attrs["RESOLUTION"])
            let bitrate = Int(attrs["AVERAGE-BANDWIDTH"] ?? attrs["BANDWIDTH"] ?? "") ?? 0
            let explicitName = attrs["NAME"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            rawVariants.append(RawVariant(
                height: height,
                width: width,
                bitrate: bitrate,
                explicitName: explicitName?.isEmpty == true ? nil : explicitName,
                url: resolved.absoluteString
            ))
        }

        guard !rawVariants.isEmpty else { return [] }

        // 按分辨率降序、码率降序排列，并按 (height, bitrate) 或 url 去重
        let sorted = rawVariants.sorted { lhs, rhs in
            if lhs.height != rhs.height { return lhs.height > rhs.height }
            return lhs.bitrate > rhs.bitrate
        }
        var seenKeys = Set<String>()
        var deduped: [RawVariant] = []
        for item in sorted {
            let key = item.height > 0 ? "\(item.height)x\(item.width)@\(item.bitrate)" : item.url
            if seenKeys.insert(key).inserted {
                deduped.append(item)
            }
        }

        var heightCounts: [Int: Int] = [:]
        for item in deduped where item.height > 0 {
            heightCounts[item.height, default: 0] += 1
        }

        return deduped.enumerated().map { idx, item in
            let label: String
            if item.height > 0 {
                if (heightCounts[item.height] ?? 0) > 1, item.bitrate > 0 {
                    let mbps = String(format: "%.1f", Double(item.bitrate) / 1_000_000.0)
                    label = "\(item.height)p · \(mbps)M"
                } else {
                    label = "\(item.height)p"
                }
            } else if let name = item.explicitName {
                label = name
            } else if item.bitrate > 0 {
                let mbps = String(format: "%.1f", Double(item.bitrate) / 1_000_000.0)
                label = "\(mbps)M"
            } else {
                label = "清晰度 \(idx + 1)"
            }
            let id = item.height > 0 ? "\(item.height)p@\(item.bitrate)#\(idx)" : item.url
            return BTQualityOption(
                id: id,
                label: label,
                url: item.url,
                height: item.height,
                bitrate: item.bitrate
            )
        }
    }

    private static func resolveURL(_ value: String, against base: URL) -> URL? {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        if let abs = URL(string: trimmed), abs.scheme != nil, abs.host != nil {
            return abs
        }
        return URL(string: trimmed, relativeTo: base)?.absoluteURL
    }

    private static func parseResolution(_ value: String?) -> (Int, Int) {
        guard let value else { return (0, 0) }
        let parts = value.lowercased().split(separator: "x")
        guard parts.count == 2,
              let w = Int(parts[0]), let h = Int(parts[1]),
              w > 0, h > 0 else { return (0, 0) }
        return (w, h)
    }

    /// 解析 `#EXT-X-STREAM-INF:` 属性串（支持引号内含逗号）
    private static func parseAttributes(_ line: String) -> [String: String] {
        var result: [String: String] = [:]
        var key = ""
        var value = ""
        var readingKey = true
        var inQuotes = false

        func flush() {
            let k = key.trimmingCharacters(in: .whitespaces).uppercased()
            let v = value.trimmingCharacters(in: .whitespaces)
            if !k.isEmpty { result[k] = v }
            key = ""
            value = ""
            readingKey = true
        }

        for ch in line {
            if ch == "\"" {
                inQuotes.toggle()
                continue
            }
            if ch == "=" && readingKey && !inQuotes {
                readingKey = false
                continue
            }
            if ch == "," && !inQuotes {
                flush()
                continue
            }
            if readingKey {
                key.append(ch)
            } else {
                value.append(ch)
            }
        }
        flush()
        return result
    }
}
