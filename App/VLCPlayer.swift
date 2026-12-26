import SwiftUI
#if (os(iOS) || os(tvOS)) && canImport(VLCKit)
import VLCKit
import UIKit

/// Second playback kernel: VLC (FFmpeg-based) for formats AVPlayer
/// cannot handle (MKV / AVI / RMVB / FLV / WMV ...).
/// 失败/卡顿/进度/轨道都回调给 PlayerView，由统一的
/// KernelFallbackPlanner 决定重连还是换核（见 PlaybackEngine）。
struct VLCPlayerView: UIViewRepresentable {
    let urlString: String
    var headers: [String: String] = [:]
    var rate: Double = 1.0
    /// 音频首选语言（设置页）：VLC 按此自动选音轨。
    var preferredAudioLanguage: String = "default"
    var isLive: Bool = false
    /// 卡顿等级（0 正常）：越高网络缓存越大，抗抖动。
    var stallLevel: Int = 0
    /// 分辨率档位：HLS 自适应按尺寸/码率上限选变体。
    var resolution: PlaybackResolution = .auto
    /// 画面四分类：放大/拉伸/自适应/原画（见 VideoAspectMode）。
    var aspectMode: VideoAspectMode = .fit
    /// 换核/重连时从这里接着播（秒）；0 = 从头/直播边缘。
    var startPositionSeconds: Double = 0
    /// 重连代次：变化时重建播放（断线重连用）。
    var restartToken: Int = 0
    var onEnded: (() -> Void)?
    var onError: (() -> Void)?
    var onStall: (() -> Void)?
    /// 缓冲状态（true = 正在等数据），驱动流光点阵等待层。
    var onBuffering: ((Bool) -> Void)?
    /// 缓冲进度（百分比），驱动缓冲层「缓冲进度」。
    var onBufferStats: ((BufferingStats) -> Void)?
    /// 进度回调（秒, 总时长秒），约每秒一次：字幕/陪看/续播共用。
    var onTime: ((Double, Double) -> Void)?
    /// 轨道清单回调：(音轨, 字幕轨)，含当前选中项。
    var onTracks: (([PlaybackTrackInfo], [PlaybackTrackInfo]) -> Void)?
    /// 助手播放指令（暂停/继续/快进/倍速），seq 变化时执行一次。
    var command: PlayerCommandEnvelope?
    /// 音轨/字幕轨切换指令，seq 变化时执行一次。
    var trackCommand: VLCTrackCommand?

    func makeCoordinator() -> Coordinator {
        let coordinator = Coordinator()
        coordinator.onEnded = onEnded
        coordinator.onError = onError
        coordinator.onStall = onStall
        coordinator.onBuffering = onBuffering
        coordinator.onBufferStats = onBufferStats
        coordinator.onTime = onTime
        coordinator.onTracks = onTracks
        // 不重放进入播放页之前发出的旧指令。
        coordinator.lastCommandSeq = command?.seq ?? 0
        coordinator.lastTrackSeq = trackCommand?.seq ?? 0
        coordinator.restartToken = restartToken
        return coordinator
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .black
        context.coordinator.attach(to: view)
        startPlayback(context.coordinator)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        let coordinator = context.coordinator
        // 回调闭包每次刷新都换新，避免捕获旧状态。
        coordinator.onEnded = onEnded
        coordinator.onError = onError
        coordinator.onStall = onStall
        coordinator.onBuffering = onBuffering
        coordinator.onBufferStats = onBufferStats
        coordinator.onTime = onTime
        coordinator.onTracks = onTracks
        coordinator.applyRate(rate)
        coordinator.applyAspectMode(aspectMode)
        // 同页换地址/换请求头必须重起：旧版只认
        // restartToken，地址变了还播旧流/挂旧流，
        // 看着卡死（系统核同类问题修过，外核漏了）。
        // 换核时本视图可能先以旧续播位置起播，
        // onChange 迟到写进的当前进度必须补应用：
        // 还没播起来就按新位置重起（带 start-time），
        // 不从头下载冻住（1611 AV→VLC 卡死）。
        if coordinator.restartToken != restartToken
            || coordinator.currentURLString != urlString
            || coordinator.currentHeaders != headers
            || KernelSwitchLogic
                .shouldApplyUpdatedStartPosition(
                    appliedSeconds:
                        coordinator.appliedStartSeconds,
                    updatedSeconds: startPositionSeconds,
                    hasPlayed: coordinator.hasPlayedOnce) {
            coordinator.restartToken = restartToken
            startPlayback(coordinator)
        }
        if let trackCommand, trackCommand.seq != coordinator.lastTrackSeq {
            coordinator.lastTrackSeq = trackCommand.seq
            coordinator.applyTrack(trackCommand)
        }
        guard let command, command.seq != coordinator.lastCommandSeq
        else { return }
        coordinator.lastCommandSeq = command.seq
        switch command.command {
        case .pause:
            coordinator.player?.pause()
        case .resume:
            coordinator.player?.play()
            coordinator.applyRate(rate, force: true)
        case .restart:
            coordinator.player?.position = 0
        case .seek(let seconds):
            if seconds >= 0 {
                coordinator.player?.jumpForward(seconds)
            } else {
                coordinator.player?.jumpBackward(-seconds)
            }
        case .rate(let value):
            coordinator.applyRate(value, force: true)
        default:
            break
        }
    }

    private func startPlayback(_ coordinator: Coordinator) {
        coordinator.begin(urlString: urlString, headers: headers,
                          rate: rate,
                          audioLanguageCodes: vlcAudioLanguageCodes,
                          cacheMillis: PlaybackBufferPolicy
                              .policy(isLive: isLive,
                                      stallLevel: stallLevel)
                              .vlcCacheMillis,
                          resolution: resolution,
                          startPositionSeconds: startPositionSeconds)
        coordinator.applyAspectMode(aspectMode)
    }

    /// libvlc 偏好音轨语言代码（逗号分隔，按优先级）。
    private var vlcAudioLanguageCodes: String? {
        switch preferredAudioLanguage {
        case "zh": return "chi,zho,zh,cmn"
        case "yue": return "yue,chi"
        case "en": return "eng,en"
        case "ja": return "jpn,ja"
        case "ko": return "kor,ko"
        default: return nil
        }
    }

    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) {
        coordinator.teardown()
    }

    final class Coordinator: NSObject, VLCMediaPlayerDelegate {
        var player: VLCMediaPlayer?
        private weak var drawableView: UIView?
        var lastCommandSeq = 0
        var lastTrackSeq = 0
        var restartToken = 0
        /// 当前在播地址/请求头：updateUIView 靠它
        /// 发现同页换线并重起。
        var currentURLString: String?
        var currentHeaders: [String: String] = [:]
        var onEnded: (() -> Void)?
        var onError: (() -> Void)?
        var onStall: (() -> Void)?
        var onBuffering: ((Bool) -> Void)?
        var onBufferStats: ((BufferingStats) -> Void)?
        var onTime: ((Double, Double) -> Void)?
        var onTracks: (([PlaybackTrackInfo], [PlaybackTrackInfo]) -> Void)?
        private var hasPlayed = false
        /// 本轮起播用的续播位置 + 是否真播起来过：
        /// updateUIView 靠它发现换核迟到的续播位置。
        var appliedStartSeconds: Double = 0
        var hasPlayedOnce: Bool { hasPlayed }
        private var errorReported = false
        private var pendingStartSeconds: Double = 0
        private var lastTimeReport = Date.distantPast
        private var lastStallReport = Date.distantPast
        private var appliedRate: Double?
        private var lastBufferingReported: Bool?
        private var lastBufferStatsReport = Date.distantPast

        /// 倍速没变不重复写：updateUIView 每帧都来。
        func applyRate(_ rate: Double, force: Bool = false) {
            if !force, let appliedRate,
               abs(appliedRate - rate) < 0.001 { return }
            appliedRate = rate
            player?.rate = Float(rate)
        }

        /// 缓冲状态没变不重复回调，免得上层反复写状态。
        private func reportBuffering(_ buffering: Bool) {
            guard lastBufferingReported != buffering else {
                return
            }
            lastBufferingReported = buffering
            onBuffering?(buffering)
        }

        func attach(to view: UIView) { drawableView = view }

        /// 已应用的画面档位 + 容器尺寸 + 片源尺寸；
        /// 片源尺寸晚到时靠它发现变化并重算。
        private var appliedAspect:
            (VideoAspectMode, CGSize, CGSize)?

        /// 画面四分类：放大 = 相对自适应再放大到铺满裁切，
        /// 去黑边；拉伸 = 强制画面比例等于屏幕比例，不等比
        /// 拉满；自适应 = 清掉两者等比收进屏幕；原画 =
        /// 相对自适应缩回原始尺寸（小片不硬放大）。
        /// 屏幕比例取 drawable 实际尺寸，旋转/片源尺寸
        /// 就绪后会重算（updateUIView 驱动）。
        func applyAspectMode(_ mode: VideoAspectMode) {
            guard let player, let bounds = drawableView?.bounds,
                  bounds.width > 1, bounds.height > 1 else { return }
            let video = player.videoSize
            if let applied = appliedAspect,
               applied.0 == mode,
               abs(applied.1.width - bounds.width) < 2,
               abs(applied.1.height - bounds.height) < 2,
               abs(applied.2.width - video.width) < 2,
               abs(applied.2.height - video.height) < 2 {
                return
            }
            appliedAspect = (mode, bounds.size, video)
            let ratio = String(
                format: "%d:%d",
                Int(bounds.width.rounded()),
                Int(bounds.height.rounded()))
            // VLCKit 4 的 Swift 接口没有 videoCropGeometry，
            // 放大/原画改用 scaleFactor：相对「自适应」再
            // 放大到铺满 / 缩回原始尺寸；倍数 1 用 0 表示。
            switch mode {
            case .fit:
                player.videoAspectRatio = nil
                player.scaleFactor = 0
            case .fill:
                player.videoAspectRatio = nil
                if video.width > 1, video.height > 1 {
                    let fit = min(bounds.width / video.width,
                                  bounds.height / video.height)
                    let fill = max(bounds.width / video.width,
                                   bounds.height / video.height)
                    player.scaleFactor = Float(fill / fit)
                } else {
                    player.scaleFactor = 0
                }
            case .stretch:
                player.scaleFactor = 0
                player.videoAspectRatio = ratio
            case .original:
                player.videoAspectRatio = nil
                let scale = VideoAspectMode
                    .originalRelativeScale(
                        videoSize: video,
                        containerSize: bounds.size)
                player.scaleFactor = scale < 1
                    ? Float(scale) : 0
            }
        }

        func begin(urlString: String, headers: [String: String],
                   rate: Double, audioLanguageCodes: String?,
                   cacheMillis: Int,
                   resolution: PlaybackResolution = .auto,
                   startPositionSeconds: Double) {
            currentURLString = urlString
            currentHeaders = headers
            player?.stop()
            appliedAspect = nil
            appliedRate = nil
            lastBufferingReported = nil
            hasPlayed = false
            errorReported = false
            pendingStartSeconds = startPositionSeconds
            appliedStartSeconds = startPositionSeconds
            reportBuffering(true)
            let player = VLCMediaPlayer()
            player.delegate = self
            player.drawable = drawableView
            if let url = PlaybackURLNormalizer.url(
                from: urlString),
               let media = VLCMedia(url: url) {
                for (key, value) in headers {
                    media.addOption(
                        ":\(PlaybackHeaders.vlcOptionName(forHeader: key))=\(value)")
                }
                // 缓冲：直播小缓存保延迟，点播大缓存抗抖动；
                // 卡顿后 stallLevel 抬高缓存（见 PlaybackEngine）。
                media.addOption(":network-caching=\(cacheMillis)")
                // 续播直接从目标位置起播，不先播片头
                // 再 seek：HLS 先下片头分片抢带宽，
                // 慢网下 seek 迟迟落不了地看着卡死。
                if startPositionSeconds > 5 {
                    media.addOption(
                        ":start-time=\(Int(startPositionSeconds))")
                }
                media.addOption(":http-reconnect=true")
                // 硬解优先：4K HEVC 软解必卡必烫，
                // VideoToolbox 能解就走硬解。
                media.addOption(":avcodec-hw=any")
                // 自适应按实测带宽选档（不一上来就
                // 最高档 4K 冷启动）；上限按用户档位，
                // 自动封顶 4K/25Mbps 防异常高码率档。
                media.addOption(":adaptive-logic=rate")
                let cap = resolution == .auto
                    ? PlaybackResolution.p2160 : resolution
                media.addOption(
                    ":adaptive-maxwidth=\(cap.longSide)")
                media.addOption(
                    ":adaptive-maxheight=\(cap.shortSide)")
                media.addOption(
                    ":adaptive-max-bw=\(Int(cap.peakBitRate))")
                if let codes = audioLanguageCodes {
                    media.addOption(":audio-language=\(codes)")
                }
                player.media = media
            }
            self.player = player
            if player.media == nil {
                // 地址清洗后仍无效：立刻上报走换核/换线，
                // 不空转等看门狗。
                DispatchQueue.main.async { [weak self] in
                    self?.onError?()
                }
                return
            }
            player.play()
            applyRate(rate, force: true)
        }

        func teardown() {
            player?.stop()
            player = nil
        }

        func applyTrack(_ command: VLCTrackCommand) {
            guard let player else { return }
            // VLCKit 4.0 轨道 API：audioTracks/textTracks + isSelectedExclusively；
            // index 是列表位置，-1 = 关闭（deselectAll）。
            switch command.kind {
            case .audio:
                if command.index < 0 {
                    player.deselectAllAudioTracks()
                } else if player.audioTracks.indices
                    .contains(Int(command.index)) {
                    player.audioTracks[Int(command.index)]
                        .isSelectedExclusively = true
                }
            case .subtitle:
                if command.index < 0 {
                    player.deselectAllTextTracks()
                } else if player.textTracks.indices
                    .contains(Int(command.index)) {
                    player.textTracks[Int(command.index)]
                        .isSelectedExclusively = true
                }
            }
            reportTracks()
        }

        // VLCKit 4.0 代理：状态直接传枚举，缓冲走单独回调；
        // 没有 buffering/ended 状态（播完以 stopped 到达）。
        func mediaPlayerStateChanged(_ newState: VLCMediaPlayerState) {
            switch newState {
            case .playing:
                hasPlayed = true
                reportBuffering(false)
                seekToPendingStartIfNeeded()
                reportTracks()
            case .error:
                if !errorReported {
                    errorReported = true
                    onError?()
                }
            case .stopped:
                // 没播起来就停 = 加载失败；播完停 = 正常结束。
                if hasPlayed {
                    onEnded?()
                } else if !errorReported {
                    errorReported = true
                    onError?()
                }
            default:
                break
            }
        }

        func mediaPlayerBufferingChanged(_ progress: Float) {
            // 缓冲层跟真实进度走：没满就是在等，满了撤层。
            // progress 可能是 0...100 标度，先归一再判，
            // 否则 5% 就误报不缓冲、黑屏无提示。
            reportBuffering(BufferingStats
                .isBufferingProgress(Double(progress)))
            // 进度报给缓冲层显示（0...1 / 0...100 两标度兼容）；
            // 回调很密，0.75 秒报一次，满格立刻报。
            let statsDue = Date().timeIntervalSince(
                lastBufferStatsReport) >= 0.75
                || !BufferingStats.isBufferingProgress(
                    Double(progress))
            if statsDue,
               let percent = BufferingStats.normalizedPercent(
                Double(progress)) {
                lastBufferStatsReport = Date()
                var stats = BufferingStats()
                stats.percent = percent
                // 清晰度：VLC 当前视频真实尺寸。
                if let player, player.videoSize.width >= 16,
                   player.videoSize.height >= 16 {
                    stats.videoWidth =
                        Double(player.videoSize.width)
                    stats.videoHeight =
                        Double(player.videoSize.height)
                }
                onBufferStats?(stats)
            }
            // 播起来之后又缓冲 = 卡顿（限频上报，防刷屏）。
            guard hasPlayed,
                  BufferingStats.isBufferingProgress(Double(progress)),
                  Date().timeIntervalSince(lastStallReport) > 5
            else { return }
            lastStallReport = Date()
            onStall?()
        }

        func mediaPlayerTimeChanged(_ aNotification: Notification) {
            guard let player,
                  Date().timeIntervalSince(lastTimeReport) > 0.9
            else { return }
            lastTimeReport = Date()
            let position = Double(player.time.intValue) / 1000
            let duration = Double(player.media?.length.intValue ?? 0) / 1000
            if position > 0 || duration > 0 {
                onTime?(position, duration)
            }
            seekToPendingStartIfNeeded()
        }

        private func seekToPendingStartIfNeeded() {
            guard pendingStartSeconds > 5, let player,
                  let length = player.media?.length.intValue,
                  length > 0 else { return }
            let target = pendingStartSeconds
            pendingStartSeconds = 0
            // start-time 已落在目标附近就不重复 seek，
            // 免得把刚出画的画面又打回缓冲。
            let current = Double(player.time.intValue) / 1000
            guard abs(current - target) > 3 else { return }
            player.position = min(0.99,
                                  target / (Double(length) / 1000))
        }

        private func reportTracks() {
            guard let player else { return }
            // VLCKit 4.0：轨道对象带 trackName/isSelected，
            // index 用列表位置（切换时按位置选，见 applyTrack）。
            func tracks(_ list: [VLCMediaPlayer.Track],
                        kind: PlaybackTrackKind) -> [PlaybackTrackInfo] {
                var result = list.enumerated().map { offset, track in
                    PlaybackTrackInfo(
                        kind: kind, index: Int32(offset),
                        name: track.trackName.isEmpty
                            ? "轨道 \(offset + 1)" : track.trackName,
                        isSelected: track.isSelected)
                }
                if kind == .subtitle, !result.isEmpty {
                    result.insert(PlaybackTrackInfo(
                        kind: kind, index: -1, name: "关闭",
                        isSelected: !result.contains { $0.isSelected }),
                        at: 0)
                }
                return result
            }
            onTracks?(tracks(player.audioTracks, kind: .audio),
                      tracks(player.textTracks, kind: .subtitle))
        }
    }
}

/// VLC 音轨/字幕轨切换指令（seq 保证重复点同一轨也能再执行）。
struct VLCTrackCommand: Equatable {
    var seq: Int
    var kind: PlaybackTrackKind
    var index: Int32
}
#elseif os(iOS) || os(tvOS)
/// Stub until VLCKit SPM resolution is fixed; AVPlayer handles playback.
struct VLCPlayerView: View {
    let urlString: String
    var headers: [String: String] = [:]
    var rate: Double = 1.0
    var preferredAudioLanguage: String = "default"
    var isLive: Bool = false
    var stallLevel: Int = 0
    var resolution: PlaybackResolution = .auto
    var aspectMode: VideoAspectMode = .fit
    var startPositionSeconds: Double = 0
    var restartToken: Int = 0
    var onEnded: (() -> Void)?
    var onError: (() -> Void)?
    var onStall: (() -> Void)?
    /// 缓冲状态（true = 正在等数据），驱动流光点阵等待层。
    var onBuffering: ((Bool) -> Void)?
    var onBufferStats: ((BufferingStats) -> Void)?
    var onTime: ((Double, Double) -> Void)?
    var onTracks: (([PlaybackTrackInfo], [PlaybackTrackInfo]) -> Void)?
    var command: PlayerCommandEnvelope?
    var trackCommand: VLCTrackCommand?
    var body: some View {
        EmptyHint(title: "此格式暂不支持",
                  message: "VLC 内核正在修复中，请换一个源或格式试试。")
    }
}

struct VLCTrackCommand: Equatable {
    var seq: Int
    var kind: PlaybackTrackKind
    var index: Int32
}
#endif

#if os(macOS)
/// Mac 无 VLC 核：类型占位，保证 PlayerView 跨平台编译。
struct VLCTrackCommand: Equatable {
    var seq: Int
    var kind: PlaybackTrackKind
    var index: Int32
}
#endif

enum PlaybackKernel {
    /// 智能选核的兼容入口（判定与说明见 SmartKernel）。
    static func needsVLC(urlString: String) -> Bool {
        SmartKernel.decide(urlString: urlString).choice == .vlc
    }
}
