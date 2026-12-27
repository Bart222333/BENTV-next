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
        ZStack {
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
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            // M5 起实装：底部控制排（播放/暂停 + ±10s + 时间 + 进度条）
            if let parsed = URL(string: url), !url.isEmpty {
                ControlBarView(coordinator: coordinator,
                               timeModel: coordinator.timemodel)
            }

            if let errorMessage {
                VStack {
                    Spacer()
                    Text(errorMessage)
                        .font(.callout)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(.ultraThinMaterial))
                        .foregroundStyle(.white)
                        .padding(.bottom, 76)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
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

    // MARK: - 控制排

    /// 底部控制排独立子视图：@ObservedObject 双观察 coordinator（播放态）与
    /// timemodel（时间/进度）。
    /// 坑：KSPlayer 的 timemodel 是独立 ObservableObject（ControllerTimeModel），
    /// 主视图直接读 coordinator.timemodel.xxx 不订阅其 publisher——时间恒 00:00、
    /// 进度条按初始值 totalTime=1 恒禁用（「不能拖动进度条」根因）；coordinator
    /// 不被观察时播放/暂停图标同样不翻转。子视图化后刷新范围也收敛在控制排。
    private struct ControlBarView: View {
        @ObservedObject var coordinator: KSVideoPlayer.Coordinator
        @ObservedObject var timeModel: ControllerTimeModel

        /// 进度条拖拽态（拖拽中只更新草稿值，松手才 commit seek）
        @State private var scrubbing = false
        @State private var scrubValue: Double = 0

        private var isPlaying: Bool { coordinator.state.isPlaying }

        private func togglePlay() {
            guard let layer = coordinator.playerLayer else { return }
            if isPlaying { layer.pause() } else { layer.play() }
        }

        var body: some View {
            HStack(spacing: 10) {
                Button(action: togglePlay) {
                    Image(systemName: isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 24))
                }
                .buttonStyle(.plain)
                .help(isPlaying ? "暂停" : "播放")

                Button(action: { coordinator.skip(interval: -10) }) {
                    Image(systemName: "gobackward.10")
                        .font(.system(size: 15))
                }
                .buttonStyle(.plain)
                .help("后退 10 秒")

                Button(action: { coordinator.skip(interval: 10) }) {
                    Image(systemName: "goforward.10")
                        .font(.system(size: 15))
                }
                .buttonStyle(.plain)
                .help("快进 10 秒")

                Text(timeLabel)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.85))
                    .fixedSize()

                seekSlider
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
            .padding(.horizontal, 24)
            .padding(.bottom, 18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }

        private var durationSeconds: Double { Double(timeModel.totalTime) }

        /// 直播/未知时长（totalTime ≤ 1）时进度条禁用降透明
        private var seekSlider: some View {
            Slider(
                value: Binding(
                    get: {
                        scrubbing ? scrubValue : Double(timeModel.currentTime)
                    },
                    set: { newValue in
                        if scrubbing {
                            scrubValue = newValue
                        } else {
                            coordinator.seek(time: newValue)
                        }
                    }
                ),
                in: 0...max(durationSeconds, 1),
                onEditingChanged: { editing in
                    scrubbing = editing
                    if !editing { coordinator.seek(time: scrubValue) }
                }
            )
            .disabled(durationSeconds <= 1)
            .opacity(durationSeconds <= 1 ? 0.4 : 1)
        }

        private var timeLabel: String {
            func format(_ seconds: Int) -> String {
                let hours = seconds / 3600
                let minutes = (seconds % 3600) / 60
                let secs = seconds % 60
                if hours > 0 { return String(format: "%d:%02d:%02d", hours, minutes, secs) }
                return String(format: "%02d:%02d", minutes, secs)
            }
            let current = timeModel.currentTime
            let total = timeModel.totalTime
            if total > 1 { return "\(format(current)) / \(format(total))" }
            return format(current)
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
