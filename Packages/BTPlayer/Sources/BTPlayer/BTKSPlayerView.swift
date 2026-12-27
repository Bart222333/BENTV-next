import SwiftUI
import KSPlayer
import KSPlayerUI

/// 播放窗口载荷（单窗口场景用；Codable 以备窗口状态恢复）
public struct BTPlayerPayload: Codable, Sendable {
    public var url: String
    public var title: String
    public var headers: [String: String]

    public init(url: String, title: String, headers: [String: String] = [:]) {
        self.url = url
        self.title = title
        self.headers = headers
    }
}

/// M1 播放视图：KSPlayer 双内核（KSAVPlayer/KSMEPlayer 自动切换，VideoToolbox 硬解）。
/// 顶栏浮钮按 Infuse §6.5（圆形毛玻璃 + 白细线标题）；中央控制排/进度条全量重绘在 M5。
/// 错误提示：经 Coordinator 的 @Published state 观察 `.error`（见 BENTV-UI设计基准 §6.5）。
public struct BTKSPlayerView: View {
    private let url: String
    private let displayName: String
    private let headers: [String: String]
    private let onClose: () -> Void

    @State private var coordinator = KSVideoPlayer.Coordinator()
    @State private var currentTitle: String
    @State private var errorMessage: String?

    public init(url: String, title: String, headers: [String: String] = [:],
                onClose: @escaping () -> Void) {
        self.url = url
        self.displayName = title
        self.headers = headers
        self.onClose = onClose
        _currentTitle = State(initialValue: title)
    }

    /// KSOptions 注入站点头（Pornhub 等 CDN 校验 UA/Referer，缺了直接 403）
    private func makeOptions() -> KSOptions {
        var options = KSOptions()
        for (key, value) in headers {
            switch key.lowercased() {
            case "referer": options.referer = value
            case "user-agent": options.userAgent = value
            default: options.appendHeader([key: value])
            }
        }
        return options
    }

    public var body: some View {
        ZStack(alignment: .topLeading) {
            if let parsed = URL(string: url), !url.isEmpty {
                KSCorePlayerView(config: coordinator, url: parsed, options: makeOptions(),
                                 title: $currentTitle, subtitleDataSource: nil)
            } else {
                invalidAddressView
            }

            // Infuse §6.5：圆形毛玻璃浮钮 + 标题
            HStack(spacing: 10) {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(.plain)
                .background(Circle().fill(.ultraThinMaterial))
                .help("关闭")
                Text(currentTitle.isEmpty ? displayName : currentTitle)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .shadow(color: .black.opacity(0.6), radius: 2)
                Spacer()
            }
            .padding(14)

            if let errorMessage {
                VStack {
                    Spacer()
                    Text(errorMessage)
                        .font(.callout)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(.ultraThinMaterial))
                        .foregroundStyle(.white)
                        .padding(.bottom, 48)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .background(Color.black)
        .onReceive(coordinator.$state) { state in
            switch state {
            case .error:
                errorMessage = "播放出错——检查地址 / 网络 / 源有效性"
            case .readyToPlay, .buffering, .preparing, .paused, .playedToTheEnd:
                errorMessage = nil
            default:
                break
            }
        }
    }

    private var invalidAddressView: some View {
        VStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 36, weight: .light))
            Text("播放地址无效")
                .font(.headline)
            Text(url)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .foregroundStyle(.white.opacity(0.85))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
