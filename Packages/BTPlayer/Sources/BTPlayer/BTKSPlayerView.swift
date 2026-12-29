import SwiftUI
#if os(macOS)
import AppKit
#endif
import KSPlayer
import KSPlayerUI

/// 播放窗口载荷（单窗口场景用；Codable 以备窗口状态恢复）
public struct BTPlayerPayload: Codable, Sendable, Identifiable {
    public var id: UUID
    public var url: String
    public var title: String
    public var headers: [String: String]
    /// 备选播放地址（如直播频道的同名合并备选源，支持失败自动切换与手动切源）
    public var alternatives: [String]
    /// 预设清晰度选项（如 Widget 多清晰度流）；空时由播放器自动探测 HLS master 清单
    public var qualityOptions: [BTQualityOption]

    public init(id: UUID = UUID(),
                url: String,
                title: String,
                headers: [String: String] = [:],
                alternatives: [String] = [],
                qualityOptions: [BTQualityOption] = []) {
        self.id = id
        self.url = url
        self.title = title
        self.headers = headers
        self.alternatives = alternatives
        self.qualityOptions = qualityOptions
    }
}

/// 播放视图：KSPlayer 双内核（KSAVPlayer/KSMEPlayer 策略可配，VideoToolbox 硬解可配）。
/// 支持 Infuse 风格悬停自动显隐毛玻璃控制排、清晰度切换、倍速、静音、快捷键、缓冲提示以及备选源自动/手动切换。
public struct BTKSPlayerView: View {
    private let sources: [String]
    private let displayName: String
    private let headers: [String: String]
    private let presetQualityOptions: [BTQualityOption]
    private let onClose: () -> Void

    @State private var activeIndex: Int = 0
    @State private var coordinator = KSVideoPlayer.Coordinator()
    @State private var currentTitle: String
    @State private var errorMessage: String?
    @State private var switchBanner: String?
    @State private var controlsVisible = true
    @State private var hoveringControls = false
    @State private var hideTask: Task<Void, Never>?
    @State private var timeoutTask: Task<Void, Never>?
    @State private var probedQualityOptions: [BTQualityOption] = []
    @State private var selectedQuality: BTQualityOption?
    @State private var actualResolution: String?
    @State private var pendingStartTime: Double = 0
    @State private var reloadNonce: Int = 0
    @State private var isFullScreen = false

    public init(url: String,
                title: String,
                headers: [String: String] = [:],
                alternatives: [String] = [],
                qualityOptions: [BTQualityOption] = [],
                onClose: @escaping () -> Void) {
        var list: [String] = []
        if !url.isEmpty { list.append(url) }
        for alt in alternatives where !alt.isEmpty && !list.contains(alt) {
            list.append(alt)
        }
        self.sources = list
        self.displayName = title
        self.headers = headers
        self.presetQualityOptions = qualityOptions
        self.onClose = onClose
        _currentTitle = State(initialValue: title)
    }

    private var baseURL: String {
        guard sources.indices.contains(activeIndex) else { return "" }
        return sources[activeIndex]
    }

    private var activeURL: String {
        selectedQuality?.url ?? baseURL
    }

    private var effectiveQualityOptions: [BTQualityOption] {
        if activeIndex == 0 && presetQualityOptions.count > 1 {
            return presetQualityOptions
        }
        return probedQualityOptions
    }

    private var autoSwitchEnabled: Bool {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "bentv.alternativeAutoSwitch") == nil { return true }
        return defaults.bool(forKey: "bentv.alternativeAutoSwitch")
    }

    private var autoSwitchTimeout: Int {
        let val = UserDefaults.standard.integer(forKey: "bentv.alternativeTimeoutSeconds")
        return val > 0 ? val : 15
    }

    /// KSOptions 注入站点头 + 接线设置页「播放内核」与「VideoToolbox 硬解」
    private func makeOptions() -> KSOptions {
        let defaults = UserDefaults.standard
        let kernel = defaults.string(forKey: "bentv.playerKernel") ?? "auto"
        switch kernel {
        case "avplayer":
            KSOptions.firstPlayerType = KSAVPlayer.self
            KSOptions.secondPlayerType = nil
        case "ffmpeg":
            KSOptions.firstPlayerType = KSMEPlayer.self
            KSOptions.secondPlayerType = nil
        default:
            KSOptions.firstPlayerType = KSAVPlayer.self
            KSOptions.secondPlayerType = KSMEPlayer.self
        }

        let options = KSOptions()
        let hwDecode = defaults.object(forKey: "bentv.videotoolbox") == nil
            ? true
            : defaults.bool(forKey: "bentv.videotoolbox")
        options.hardwareDecode = hwDecode

        if pendingStartTime > 1 {
            options.startPlayTime = pendingStartTime
        }

        for (key, value) in headers {
            switch key.lowercased() {
            case "referer": options.referer = value
            case "user-agent": options.userAgent = value
            default: options.appendHeader([key: value])
            }
        }
        return options
    }

    private var hasValidURL: Bool {
        URL(string: activeURL) != nil && !activeURL.isEmpty
    }

    public var body: some View {
        VStack(spacing: 0) {
            ZStack {
                if let parsed = URL(string: activeURL), !activeURL.isEmpty {
                    KSCorePlayerView(config: coordinator, url: parsed, options: makeOptions(),
                                     title: $currentTitle, subtitleDataSource: nil)
                        .id("\(activeIndex)-\(reloadNonce)-\(activeURL)")
                } else {
                    invalidAddressView
                }

                // 缓冲中毛玻璃提示（常驻浮层 opacity 模式，防 SwiftUI 编译器断言）
                bufferingIndicator
                    .opacity((coordinator.state == .buffering || coordinator.state == .preparing) && errorMessage == nil ? 1 : 0)
                    .allowsHitTesting(false)

                // 清晰度/备选源切换轻提示（顶部液态玻璃胶囊）
                VStack {
                    Text(switchBanner ?? "")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .playerLiquidGlass(in: Capsule())
                        .padding(.top, 18)
                    Spacer()
                }
                .opacity(switchBanner == nil ? 0 : 1)
                .animation(.easeInOut(duration: 0.2), value: switchBanner)
                .allowsHitTesting(false)

                // 错误提示条（含手动切换下一备选源按钮）
                VStack {
                    Spacer()
                    HStack(spacing: 12) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(errorMessage ?? "")
                            .font(.callout)
                            .foregroundStyle(.white)
                        if activeIndex + 1 < sources.count {
                            Button("切备选源") {
                                switchToSource(index: activeIndex + 1, autoTriggered: false)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .playerLiquidGlass(in: Capsule())
                    .padding(.bottom, isFullScreen ? 82 : 20)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .opacity(errorMessage == nil ? 0 : 1)
                .allowsHitTesting(errorMessage != nil)

                // 全屏模式：悬浮毛玻璃控制排（悬停/交互自动显隐）
                if isFullScreen && hasValidURL {
                    makeControlBar(docked: false)
                        .opacity(controlsVisible || !coordinator.state.isPlaying ? 1 : 0)
                        .animation(.easeInOut(duration: 0.22), value: controlsVisible)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()

            // 窗口模式：独立常驻底栏放视频下方，绝不遮挡画面
            if !isFullScreen && hasValidURL {
                makeControlBar(docked: true)
            }
        }
        .background(Color.black)
        .background {
            #if os(macOS)
            WindowFullScreenObserver(isFullScreen: $isFullScreen)
            #endif
        }
        .onChange(of: isFullScreen) { _, fullScreen in
            if fullScreen {
                revealControls()
            } else {
                hideTask?.cancel()
                controlsVisible = true
            }
        }
        .onContinuousHover { phase in
            guard isFullScreen else { return }
            switch phase {
            case .active:
                revealControls()
            case .ended:
                scheduleAutoHide()
            }
        }
        .task(id: baseURL) {
            probedQualityOptions = []
            actualResolution = nil
            guard !(activeIndex == 0 && presetQualityOptions.count > 1) else { return }
            let probed = await HLSVariantParser.probe(urlString: baseURL, headers: headers)
            guard !Task.isCancelled else { return }
            probedQualityOptions = probed
        }
        .onAppear {
            revealControls()
            armAutoSwitchTimeout()
        }
        .onDisappear {
            hideTask?.cancel()
            timeoutTask?.cancel()
        }
        .onReceive(coordinator.$state) { state in
            switch state {
            case .error:
                timeoutTask?.cancel()
                if autoSwitchEnabled, activeIndex + 1 < sources.count {
                    switchToSource(index: activeIndex + 1, autoTriggered: true)
                } else {
                    errorMessage = "播放出错——检查地址 / 网络 / 源有效性"
                    controlsVisible = true
                }
            case .readyToPlay, .paused, .playedToTheEnd:
                timeoutTask?.cancel()
                errorMessage = nil
                refreshActualResolution()
                scheduleAutoHide()
            case .buffering, .preparing:
                errorMessage = nil
            default:
                break
            }
        }
        // 快捷键绑定（Space 播放暂停 / ←→ 快退快进 / M 静音）
        .background {
            Group {
                Button("") { togglePlayShortcut() }
                    .keyboardShortcut(.space, modifiers: [])
                Button("") {
                    coordinator.skip(interval: -10)
                    revealControls()
                }
                .keyboardShortcut(.leftArrow, modifiers: [])
                Button("") {
                    coordinator.skip(interval: 10)
                    revealControls()
                }
                .keyboardShortcut(.rightArrow, modifiers: [])
                Button("") {
                    coordinator.isMuted.toggle()
                    revealControls()
                }
                .keyboardShortcut("m", modifiers: [])
            }
            .opacity(0)
            .frame(width: 0, height: 0)
        }
    }

    private func togglePlayShortcut() {
        guard let layer = coordinator.playerLayer else { return }
        if coordinator.state.isPlaying {
            layer.pause()
            controlsVisible = true
        } else {
            layer.play()
            scheduleAutoHide()
        }
    }

    private func revealControls() {
        if !controlsVisible { controlsVisible = true }
        scheduleAutoHide()
    }

    private func scheduleAutoHide() {
        hideTask?.cancel()
        guard !hoveringControls else { return }
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            if !hoveringControls && coordinator.state.isPlaying {
                controlsVisible = false
            }
        }
    }

    private func armAutoSwitchTimeout() {
        timeoutTask?.cancel()
        guard autoSwitchEnabled, activeIndex + 1 < sources.count else { return }
        let seconds = autoSwitchTimeout
        timeoutTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(seconds) * 1_000_000_000)
            guard !Task.isCancelled else { return }
            if coordinator.state == .preparing || coordinator.state == .buffering {
                switchToSource(index: activeIndex + 1, autoTriggered: true)
            }
        }
    }

    private func refreshActualResolution() {
        guard let size = coordinator.playerLayer?.player.naturalSize,
              size.height > 0 else { return }
        actualResolution = "\(Int(size.height))p"
    }

    private func showBanner(_ text: String) {
        switchBanner = text
        Task {
            try? await Task.sleep(nanoseconds: 2_800_000_000)
            if switchBanner == text { switchBanner = nil }
        }
    }

    private func switchQuality(to option: BTQualityOption?) {
        guard option?.id != selectedQuality?.id else { return }
        timeoutTask?.cancel()
        errorMessage = nil
        let current = Double(coordinator.timemodel.currentTime)
        let total = Double(coordinator.timemodel.totalTime)
        pendingStartTime = (total > 1 && current > 1) ? current : 0
        selectedQuality = option
        actualResolution = option.flatMap { $0.height > 0 ? "\($0.height)p" : nil }
        reloadNonce += 1
        coordinator = KSVideoPlayer.Coordinator()
        if let option {
            showBanner("已切换至 \(option.label)")
        } else {
            showBanner("已切换至最高画质（自动）")
        }
        armAutoSwitchTimeout()
    }

    private func switchToSource(index: Int, autoTriggered: Bool) {
        guard sources.indices.contains(index), index != activeIndex else { return }
        timeoutTask?.cancel()
        errorMessage = nil
        pendingStartTime = 0
        selectedQuality = nil
        actualResolution = nil
        activeIndex = index
        reloadNonce += 1
        coordinator = KSVideoPlayer.Coordinator()
        let label = index == 0 ? "主源" : "备选源 \(index + 1)/\(sources.count)"
        let bannerText = autoTriggered ? "当前源不可用，已自动切换至\(label)" : "已切换至\(label)"
        showBanner(bannerText)
        armAutoSwitchTimeout()
    }

    private var bufferingIndicator: some View {
        HStack(spacing: 10) {
            ProgressView()
                .controlSize(.small)
                .tint(.white)
            Text("正在缓冲…")
                .font(.callout)
                .foregroundStyle(.white.opacity(0.9))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .playerLiquidGlass(in: Capsule())
    }

    // MARK: - 控制排

    private func makeControlBar(docked: Bool) -> some View {
        ControlBarView(
            coordinator: coordinator,
            timeModel: coordinator.timemodel,
            docked: docked,
            sourceCount: sources.count,
            activeIndex: activeIndex,
            qualityOptions: effectiveQualityOptions,
            selectedQuality: selectedQuality,
            actualResolution: actualResolution,
            onSelectQuality: { option in
                switchQuality(to: option)
            },
            onSelectSource: { idx in
                switchToSource(index: idx, autoTriggered: false)
            },
            onHoverChanged: { hovering in
                hoveringControls = hovering
                if hovering {
                    controlsVisible = true
                    hideTask?.cancel()
                } else if isFullScreen {
                    scheduleAutoHide()
                }
            },
            onInteraction: {
                if isFullScreen { revealControls() }
            }
        )
    }

    /// 底部控制排独立子视图：@ObservedObject 双观察 coordinator（播放态）与
    /// timemodel（时间/进度），保证时间、进度条与播放图标实时响应。
    private struct ControlBarView: View {
        @ObservedObject var coordinator: KSVideoPlayer.Coordinator
        @ObservedObject var timeModel: ControllerTimeModel
        let docked: Bool
        let sourceCount: Int
        let activeIndex: Int
        let qualityOptions: [BTQualityOption]
        let selectedQuality: BTQualityOption?
        let actualResolution: String?
        let onSelectQuality: (BTQualityOption?) -> Void
        let onSelectSource: (Int) -> Void
        let onHoverChanged: (Bool) -> Void
        let onInteraction: () -> Void

        @State private var scrubbing = false
        @State private var scrubValue: Double = 0
        @State private var selectedRate: Float = 1.0
        @State private var volume: Float = 1.0
        @State private var showVolumePopover = false

        private let rates: [Float] = [0.75, 1.0, 1.25, 1.5, 2.0]

        private var volumeIconName: String {
            if coordinator.isMuted || volume <= 0.001 { return "speaker.slash.fill" }
            if volume < 0.5 { return "speaker.wave.1.fill" }
            return "speaker.wave.2.fill"
        }

        private func applyVolume(_ newValue: Float) {
            let clamped = min(max(newValue, 0), 1)
            volume = clamped
            coordinator.playerLayer?.player.playbackVolume = clamped
            if clamped > 0 && coordinator.isMuted {
                coordinator.isMuted = false
            }
        }

        private var isPlaying: Bool { coordinator.state.isPlaying }

        private func togglePlay() {
            onInteraction()
            guard let layer = coordinator.playerLayer else { return }
            if isPlaying { layer.pause() } else { layer.play() }
        }

        var body: some View {
            HStack(spacing: 12) {
                Button(action: togglePlay) {
                    Image(systemName: isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 26))
                }
                .buttonStyle(.plain)
                .help(isPlaying ? "暂停（空格）" : "播放（空格）")

                Button(action: {
                    onInteraction()
                    coordinator.skip(interval: -10)
                }) {
                    Image(systemName: "gobackward.10")
                        .font(.system(size: 15, weight: .medium))
                }
                .buttonStyle(.plain)
                .help("后退 10 秒（←）")

                Button(action: {
                    onInteraction()
                    coordinator.skip(interval: 10)
                }) {
                    Image(systemName: "goforward.10")
                        .font(.system(size: 15, weight: .medium))
                }
                .buttonStyle(.plain)
                .help("快进 10 秒（→）")

                Text(timeLabel)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.88))
                    .fixedSize()

                seekSlider

                // 视频清晰度切换菜单（自动探测 HLS master 变体或接收多清晰度流）
                Menu {
                    Button {
                        onSelectQuality(nil)
                        onInteraction()
                    } label: {
                        HStack {
                            Text("最高画质（自动）")
                            if selectedQuality == nil {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                    if qualityOptions.count <= 1 {
                        let onlyLabel = actualResolution ?? qualityOptions.first?.label ?? "未知"
                        Text("当前流：\(onlyLabel)（仅此一档）")
                    } else {
                        Divider()
                        ForEach(qualityOptions) { option in
                            Button {
                                onSelectQuality(option)
                                onInteraction()
                            } label: {
                                HStack {
                                    Text(option.label)
                                    if selectedQuality?.id == option.id {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    }
                } label: {
                    Text(qualityBadgeText)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.white.opacity(0.14), in: Capsule())
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("视频清晰度")

                // 倍速选择（仅非直播/已知时长流或任意点播）
                Menu {
                    ForEach(rates, id: \.self) { rate in
                        Button {
                            selectedRate = rate
                            coordinator.playbackRate = rate
                            onInteraction()
                        } label: {
                            HStack {
                                Text(rateLabel(rate))
                                if abs(selectedRate - rate) < 0.01 {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    Text(rateLabel(selectedRate))
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color.white.opacity(0.14), in: Capsule())
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("播放倍速")

                // 备选源切换菜单（存在多路源时显现）
                if sourceCount > 1 {
                    Menu {
                        ForEach(0..<sourceCount, id: \.self) { idx in
                            Button {
                                onSelectSource(idx)
                                onInteraction()
                            } label: {
                                HStack {
                                    Text(idx == 0 ? "主源" : "备选源 \(idx + 1)")
                                    if idx == activeIndex {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "antenna.radiowaves.left.and.right")
                                .font(.system(size: 11))
                            Text("源 \(activeIndex + 1)/\(sourceCount)")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.white.opacity(0.14), in: Capsule())
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help("切换播放源")
                }

                // 音量调节按钮（点击弹出滑块与静音开关；M 键仍可直接静音）
                Button {
                    if let current = coordinator.playerLayer?.player.playbackVolume {
                        volume = min(max(current, 0), 1)
                    }
                    showVolumePopover.toggle()
                    onInteraction()
                } label: {
                    Image(systemName: volumeIconName)
                        .font(.system(size: 14, weight: .medium))
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .help("调节音量（静音快捷键 M）")
                .popover(isPresented: $showVolumePopover, arrowEdge: .top) {
                    HStack(spacing: 10) {
                        Button {
                            coordinator.isMuted.toggle()
                            onInteraction()
                        } label: {
                            Image(systemName: volumeIconName)
                                .font(.system(size: 14, weight: .medium))
                                .frame(width: 22, height: 22)
                        }
                        .buttonStyle(.plain)
                        .help(coordinator.isMuted ? "取消静音（M）" : "静音（M）")

                        Slider(
                            value: Binding(
                                get: { coordinator.isMuted ? 0 : Double(volume) },
                                set: { newValue in
                                    applyVolume(Float(newValue))
                                    onInteraction()
                                }
                            ),
                            in: 0...1
                        )
                        .frame(width: 110)

                        Text("\(coordinator.isMuted ? 0 : Int(round(volume * 100)))%")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(width: 36, alignment: .trailing)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, docked ? 9 : 10)
            .modifier(PlayerBarSurfaceModifier(docked: docked))
            .padding(.horizontal, docked ? 0 : 24)
            .padding(.bottom, docked ? 0 : 20)
            .onHover { hovering in
                onHoverChanged(hovering)
            }
            .frame(maxWidth: .infinity, maxHeight: docked ? nil : .infinity, alignment: .bottom)
        }

        private var qualityBadgeText: String {
            if let selectedQuality { return selectedQuality.label }
            if let actualResolution { return actualResolution }
            if let first = qualityOptions.first {
                return first.height > 0 ? "\(first.height)p" : first.label
            }
            return "画质"
        }

        private func rateLabel(_ rate: Float) -> String {
            rate == floor(rate) ? "\(Int(rate)).0x" : "\(rate)x"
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
                    onInteraction()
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
            Text(activeURL)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .foregroundStyle(.white.opacity(0.85))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

#if os(macOS)
/// 监听承载本播放视图的 NSWindow 全屏状态切换（只响应自身窗口，不误伤主窗口）
private struct WindowFullScreenObserver: NSViewRepresentable {
    @Binding var isFullScreen: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(isFullScreen: $isFullScreen)
    }

    func makeNSView(context: Context) -> ObserverView {
        let view = ObserverView()
        view.onWindowChanged = { [weak coordinator = context.coordinator] window in
            coordinator?.attach(to: window)
        }
        return view
    }

    func updateNSView(_ nsView: ObserverView, context: Context) {
        context.coordinator.isFullScreen = $isFullScreen
        if let window = nsView.window {
            context.coordinator.attach(to: window)
        }
    }

    final class ObserverView: NSView {
        var onWindowChanged: ((NSWindow?) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onWindowChanged?(window)
        }
    }

    @MainActor
    final class Coordinator: NSObject {
        var isFullScreen: Binding<Bool>
        private weak var observedWindow: NSWindow?
        nonisolated(unsafe) private var tokens: [NSObjectProtocol] = []

        init(isFullScreen: Binding<Bool>) {
            self.isFullScreen = isFullScreen
        }

        func attach(to window: NSWindow?) {
            guard observedWindow !== window else { return }
            detach()
            observedWindow = window
            guard let window else { return }

            let current = window.styleMask.contains(.fullScreen)
            Task { @MainActor [weak self] in
                self?.isFullScreen.wrappedValue = current
            }

            let center = NotificationCenter.default
            let enter1 = center.addObserver(forName: NSWindow.willEnterFullScreenNotification, object: window, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.isFullScreen.wrappedValue = true }
            }
            let enter2 = center.addObserver(forName: NSWindow.didEnterFullScreenNotification, object: window, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.isFullScreen.wrappedValue = true }
            }
            let exit1 = center.addObserver(forName: NSWindow.willExitFullScreenNotification, object: window, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.isFullScreen.wrappedValue = false }
            }
            let exit2 = center.addObserver(forName: NSWindow.didExitFullScreenNotification, object: window, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.isFullScreen.wrappedValue = false }
            }
            tokens = [enter1, enter2, exit1, exit2]
        }

        private func detach() {
            let center = NotificationCenter.default
            for token in tokens { center.removeObserver(token) }
            tokens.removeAll()
            observedWindow = nil
        }

        deinit {
            let center = NotificationCenter.default
            for token in tokens { center.removeObserver(token) }
        }
    }
}
#endif

private struct PlayerBarSurfaceModifier: ViewModifier {
    let docked: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if docked {
            content
                .background(Color(white: 0.11))
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(Color.white.opacity(0.10))
                        .frame(height: 0.5)
                }
        } else {
            content
                .playerLiquidGlass(in: Capsule(), interactive: true)
        }
    }
}

private extension View {
    @ViewBuilder
    func playerLiquidGlass<S: InsettableShape>(in shape: S = Capsule(), interactive: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            if interactive {
                self.glassEffect(.regular.interactive(), in: shape)
            } else {
                self.glassEffect(.regular, in: shape)
            }
        } else {
            self
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8))
                .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
        }
    }
}
