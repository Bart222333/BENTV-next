import SwiftUI
import AppKit
import BTCore
import BTUI

/// 预览图三级缓存：内存（NSCache）→ 磁盘（App Support/PreviewCache，降采样 JPEG）→ 网络。
/// 实装 M4「预览图缓存」欠账：设置页「预览图缓存」分区的统计/清除由此供数。
/// 命中即秒出；降采样到长边 480px（Retina 海报卡足够），一页 35 张反复滚动不再重新下载。
@MainActor
final class ThumbnailCache {
    static let shared = ThumbnailCache()

    private let memory = NSCache<NSString, NSImage>()
    private let fileManager = FileManager.default

    private init() {
        memory.countLimit = 240
        memory.totalCostLimit = 96 * 1024 * 1024
    }

    /// 清除内存缓存（设置页「清除预览图缓存」同步调用）
    func clearMemory() {
        memory.removeAllObjects()
    }

    /// 取图（异步；调用方经 .task(id:) 挂接，视图滚走自动取消）
    func load(_ url: URL) async -> NSImage? {
        let key = Self.cacheKey(for: url) as NSString
        if let hit = memory.object(forKey: key) { return hit }
        let fileURL = Self.diskURL(for: url)
        if let diskData = await Self.readDisk(fileURL), let image = NSImage(data: diskData) {
            memory.setObject(image, forKey: key)
            return image
        }
        guard let processed = await Self.fetchProcessed(url) else { return nil }
        await Self.writeDisk(processed, to: fileURL)
        guard let image = NSImage(data: processed) else { return nil }
        memory.setObject(image, forKey: key)
        return image
    }

    // MARK: - 非隔离磁盘读写 / 下载降采样（Data 跨隔离边界，NSImage 只在主线程构造）

    nonisolated private static func readDisk(_ fileURL: URL) async -> Data? {
        await Task.detached(priority: .utility) {
            try? Data(contentsOf: fileURL)
        }.value
    }

    nonisolated private static func writeDisk(_ data: Data, to fileURL: URL) async {
        await Task.detached(priority: .utility) {
            let dir = BTPaths.previewCache
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? data.write(to: fileURL, options: .atomic)
        }.value
    }

    /// 常见 CDN 签名/过期参数，剔除后同一缩略图在不同签名周期内仍命中缓存；
    /// 其它参数（如 `?id=123`）保留并排序，避免误碰撞。
    nonisolated private static let volatileQueryParams: Set<String> = [
        "validfrom", "validto", "expires", "expire", "exp", "e",
        "signature", "sig", "token", "hash", "h",
        "hdnts", "hdnea", "auth_key", "key", "sign",
        "t", "ts", "timestamp", "ip", "ipa", "rate", "ttl", "st"
    ]

    /// 规范化缓存键：去掉易变签名 query 参数，其余部分确定性拼接
    nonisolated static func cacheKey(for url: URL) -> String {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url.absoluteString
        }
        if let items = components.queryItems, !items.isEmpty {
            let kept = items
                .filter { !volatileQueryParams.contains($0.name.lowercased()) }
                .sorted { ($0.name, $0.value ?? "") < ($1.name, $1.value ?? "") }
            components.queryItems = kept.isEmpty ? nil : kept
        }
        components.fragment = nil
        return components.string ?? url.absoluteString
    }

    /// 下载 + 降采样；返回可落盘的数据（原始或降采样 JPEG）。失败 → nil
    nonisolated private static func fetchProcessed(_ url: URL) async -> Data? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36",
                         forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              !data.isEmpty else { return nil }
        guard let image = NSImage(data: data) else { return data }
        let size = image.size
        let maxDimension: CGFloat = 480
        guard size.width > 0, size.height > 0,
              max(size.width, size.height) > maxDimension else { return data }
        let scale = maxDimension / max(size.width, size.height)
        let target = NSSize(width: (size.width * scale).rounded(),
                            height: (size.height * scale).rounded())
        guard target.width > 0, target.height > 0 else { return data }
        let scaled = NSImage(size: target)
        scaled.lockFocus()
        image.draw(in: NSRect(origin: .zero, size: target),
                   from: .zero, operation: .copy, fraction: 1)
        scaled.unlockFocus()
        guard let tiff = scaled.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let jpeg = rep.representation(using: .jpeg,
                                            properties: [.compressionFactor: 0.82]) else {
            return data
        }
        return jpeg
    }

    /// 磁盘键：规范化 URL FNV-1a 64（跨启动确定性；剔除易变签名参数）
    nonisolated static func diskURL(for url: URL) -> URL {
        var hash: UInt64 = 0xCBF29CE484222325
        for byte in cacheKey(for: url).utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x00000100000001B3
        }
        return BTPaths.previewCache
            .appendingPathComponent(String(hash, radix: 16))
            .appendingPathExtension("jpg")
    }
}

/// 缓存海报图：命中秒出，未命中走三级缓存下载；加载中/失败显示占位块
struct CachedThumbView: View {
    let url: URL?
    var contentMode: ContentMode = .fill

    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else {
                RoundedRectangle(cornerRadius: 8)
                    .fill(BENTVTheme.accent.opacity(0.12))
            }
        }
        .task(id: url) {
            image = nil
            guard let url else { return }
            image = await ThumbnailCache.shared.load(url)
        }
    }
}