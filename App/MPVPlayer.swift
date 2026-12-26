import SwiftUI
#if (os(iOS) || os(tvOS)) && canImport(Libmpv)
import Libmpv
import QuartzCore
import UIKit

/// 第三播放核（强核）：mpv / libmpv，经 MPVKit 的 LGPL 版
/// SPM 二进制接入（product "MPVKit"，非 GPL 版；见 KERNEL.md）。
/// 渲染走 gpu-next + MoltenVK + CAMetalLayer，硬解 VideoToolbox；
/// ASS 特效字幕由 libass 原生渲染，杜比视界/HDR 由 libplacebo
/// 色调映射。失败/卡顿/进度/轨道回调面与 VLC 核一致，
/// PlayerView 与 KernelFallbackPlanner 不用区分。
struct MPVPlayerView: UIViewRepresentable {
    let urlString: String
    var headers: [String: String] = [:]
    var rate: Double = 1.0
    var preferredAudioLanguage: String = "default"
    var isLive: Bool = false
    var stallLevel: Int = 0
    var superResolution: String = "standard"
    /// 分辨率档位：HLS 自适应按码率上限选变体。
    var resolution: PlaybackResolution = .auto
    /// 画面四分类：放大/拉伸/自适应/原画（见 VideoAspectMode）。
    var aspectMode: VideoAspectMode = .fit
    var startPositionSeconds: Double = 0
    var restartToken: Int = 0
    var onEnded: (() -> Void)?
    var onError: (() -> Void)?
    var onStall: (() -> Void)?
    /// 缓冲状态（true = 正在等数据），驱动流光点阵等待层。
    var onBuffering: ((Bool) -> Void)?
    /// 缓存秒数/百分比/填充速率，驱动缓冲层数据行。
    var onBufferStats: ((BufferingStats) -> Void)?
    var onTime: ((Double, Double) -> Void)?
    var onTracks: (([PlaybackTrackInfo], [PlaybackTrackInfo]) -> Void)?
    var command: PlayerCommandEnvelope?
    var trackCommand: VLCTrackCommand?

    func makeCoordinator() -> Coordinator {
        let coordinator = Coordinator()
        coordinator.syncCallbacks(from: self)
        coordinator.lastCommandSeq = command?.seq ?? 0
        coordinator.lastTrackSeq = trackCommand?.seq ?? 0
        coordinator.restartToken = restartToken
        return coordinator
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .black
        context.coordinator.attach(to: view)
        context.coordinator.begin(
            urlString: urlString, headers: headers, rate: rate,
            audioLanguage: preferredAudioLanguage, isLive: isLive,
            stallLevel: stallLevel, superResolution: superResolution,
            resolution: resolution,
            aspectMode: aspectMode,
            startPositionSeconds: startPositionSeconds)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        let coordinator = context.coordinator
        coordinator.syncCallbacks(from: self)
        coordinator.setRate(rate)
        coordinator.setStallLevel(stallLevel, isLive: isLive)
        coordinator.setSuperResolution(superResolution)
        coordinator.setResolution(resolution)
        coordinator.setAspectMode(aspectMode)
        // 同页换地址/换请求头必须重起（同 VLC 核）：
        // 只认 restartToken 会挂着旧流看着卡死。
        // 同 VLC 核：换核迟到的续播位置必须补应用，
        // 还没播起来就按新位置重起，不从头下载。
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
            coordinator.begin(
                urlString: urlString, headers: headers, rate: rate,
                audioLanguage: preferredAudioLanguage, isLive: isLive,
                stallLevel: stallLevel, superResolution: superResolution,
                resolution: resolution,
                aspectMode: aspectMode,
                startPositionSeconds: startPositionSeconds)
        }
        if let trackCommand, trackCommand.seq != coordinator.lastTrackSeq {
            coordinator.lastTrackSeq = trackCommand.seq
            coordinator.applyTrack(trackCommand)
        }
        guard let command, command.seq != coordinator.lastCommandSeq
        else { return }
        coordinator.lastCommandSeq = command.seq
        switch command.command {
        case .pause: coordinator.setPaused(true)
        case .resume:
            coordinator.setPaused(false)
            coordinator.setRate(rate)
        case .restart: coordinator.seekAbsolute(0)
        case .seek(let seconds): coordinator.seekRelative(seconds)
        case .rate(let value): coordinator.setRate(value)
        default: break
        }
    }

    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) {
        coordinator.teardown()
    }

    /// MoltenVK 会把 drawableSize 设成 1x1 强制完成呈现，
    /// 导致闪烁/卡在 1x1；忽略这种尺寸（mpv 上游已知问题）。
    final class MetalLayer: CAMetalLayer {
        override var drawableSize: CGSize {
            get { super.drawableSize }
            set {
                if Int(newValue.width) > 1 && Int(newValue.height) > 1 {
                    super.drawableSize = newValue
                }
            }
        }
    }

    final class Coordinator: NSObject {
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

        private var mpv: OpaquePointer?
        private var metalLayer = MetalLayer()
        private weak var hostView: UIView?
        private let queue = DispatchQueue(label: "muse.mpv",
                                          qos: .userInitiated)
        private var hasPlayed = false
        /// 本轮起播续播位置 + 是否真播起来过（同 VLC）。
        var appliedStartSeconds: Double = 0
        var hasPlayedOnce: Bool { hasPlayed }
        private var errorReported = false
        private var endedReported = false
        private var pendingStartSeconds: Double = 0
        private var lastTimeReport = Date.distantPast
        private var lastStallReport = Date.distantPast
        private var observersInstalled = false
        private var superResolution = "standard"
        private var resolution: PlaybackResolution = .auto
        private var aspectMode: VideoAspectMode = .fit
        private var videoWidth: Double = 0
        private var appliedRate: Double?
        private var appliedCacheSeconds: Int?
        private var lastBufferStatsReport = Date.distantPast

        func syncCallbacks(from view: MPVPlayerView) {
            onEnded = view.onEnded
            onError = view.onError
            onStall = view.onStall
            onBuffering = view.onBuffering
            onBufferStats = view.onBufferStats
            onTime = view.onTime
            onTracks = view.onTracks
        }

        func attach(to view: UIView) {
            hostView = view
            metalLayer.frame = view.bounds
            metalLayer.contentsScale = UIScreen.main.nativeScale
            metalLayer.framebufferOnly = true
            metalLayer.backgroundColor = UIColor.black.cgColor
            view.layer.addSublayer(metalLayer)
            // 尺寸跟随宿主视图（旋转/分屏）。
            view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        }

        func begin(urlString: String, headers: [String: String],
                   rate: Double, audioLanguage: String, isLive: Bool,
                   stallLevel: Int, superResolution: String,
                   resolution: PlaybackResolution = .auto,
                   aspectMode: VideoAspectMode = .fit,
                   startPositionSeconds: Double) {
            currentURLString = urlString
            currentHeaders = headers
            self.superResolution = superResolution
            self.resolution = resolution
            self.aspectMode = aspectMode
            videoWidth = 0
            appliedRate = nil
            appliedCacheSeconds = nil
            teardownPlayer()
            hasPlayed = false
            errorReported = false
            endedReported = false
            onBuffering?(true)
            pendingStartSeconds = startPositionSeconds
            appliedStartSeconds = startPositionSeconds
            guard let handle = mpv_create() else {
                reportError()
                return
            }
            mpv = handle
            // 渲染：gpu-next + Vulkan/MoltenVK 直出 Metal 层；
            // 硬解 VideoToolbox，失败自动软解。
            setOption("vo", "gpu-next")
            setOption("gpu-api", "vulkan")
            setOption("gpu-context", "moltenvk")
            setOption("hwdec", "videotoolbox")
            setOption("video-rotate", "no")
            applyAspectModeOptions()
            setOption("target-colorspace-hint", "yes") // HDR 直通提示
            applySuperResolutionOptions()
            // 分辨率档位：HLS 多码率按上限选变体，
            // 自动取最高；单码率源不受影响保持原画。
            setOption("hls-bitrate", resolution.mpvHLSBitrate)
            setOption("subs-match-os-language", "yes")
            setOption("subs-fallback", "yes")
            setOption("keep-open", "no")
            // 缓冲：直播小缓存保延迟，点播大缓存抗抖动；
            // 卡顿后 stallLevel 抬高缓存（与 VLC 核同一策略）。
            // 与系统/VLC 核同一策略：用户设定秒数，卡顿自动加大。
            // 起播缓存封顶：用户设定 30 秒全套上，
            // mpv 首帧前先攒缓存不出画；没卡过先给
            // 6 秒出画，卡过才加大抗抖动（同系统核）。
            // 缓存秒数封顶 30：4K 25Mbps 攒 270 秒
            // 约 840MB，字节上限先到、秒数白设还
            // 拖慢 seek；30 秒足够抗抖动。
            let cacheSeconds = Int(min(
                PlaybackBufferPolicy.policy(
                    isLive: isLive, stallLevel: stallLevel)
                    .forwardBufferSeconds,
                isLive || stallLevel > 0 ? 30 : 6))
            setOption("cache", "yes")
            setOption("cache-secs", String(cacheSeconds))
            setOption("demuxer-readahead-secs", String(cacheSeconds))
            appliedCacheSeconds = cacheSeconds
            // 高码率片内存封顶：前向 128MiB、回看
            // 32MiB，秒数与字节数谁先到谁算，防 4K
            // 预缓冲吃爆内存被系统杀进程。
            setOption("demuxer-max-bytes", "128MiB")
            setOption("demuxer-max-back-bytes", "32MiB")
            if let codes = Self.alangCodes(audioLanguage) {
                setOption("alang", codes)
                setOption("slang", codes)
            }
            // 插件直链的请求头：UA/Referer 走专用选项，
            // 其余走 http-header-fields。
            var extraHeaders: [String] = []
            for (key, value) in headers {
                switch key.lowercased() {
                case "user-agent": setOption("user-agent", value)
                case "referer", "referrer": setOption("referrer", value)
                default: extraHeaders.append("\(key): \(value)")
                }
            }
            if !extraHeaders.isEmpty {
                setOption("http-header-fields",
                          extraHeaders.joined(separator: ","))
            }
            _ = mpv_set_option(handle, "wid", MPV_FORMAT_INT64,
                               &metalLayer)
            // 续播直接从目标位置起播（mpv start 选项），
            // 不先下片头再 seek 抢带宽；FILE_LOADED
            // 后的 pending seek 只作兜底。
            if startPositionSeconds > 5 {
                setOption("start",
                          String(Int(startPositionSeconds)))
            }
            guard mpv_initialize(handle) >= 0 else {
                reportError()
                return
            }
            mpv_observe_property(handle, 0, "time-pos", MPV_FORMAT_DOUBLE)
            mpv_observe_property(handle, 0, "paused-for-cache",
                                 MPV_FORMAT_FLAG)
            mpv_observe_property(handle, 0,
                                 "cache-buffering-state",
                                 MPV_FORMAT_INT64)
            mpv_observe_property(handle, 0, "track-list", MPV_FORMAT_NONE)
            mpv_set_wakeup_callback(handle, { ctx in
                guard let ctx else { return }
                let client = Unmanaged<Coordinator>
                    .fromOpaque(ctx).takeUnretainedValue()
                client.readEvents()
            }, Unmanaged.passUnretained(self).toOpaque())
            installBackgroundObservers()
            setRate(rate)
            command("loadfile", args: [PlaybackURLNormalizer.normalized(urlString), "replace"])
        }

        /// SR 超分（libplacebo 高质量放大）：标准档
        /// EWA Lanczos Soft + Sigmoid 上采样 + 轻去色带，
        /// 低清/720p 提升最明显；强力档 EWA Lanczos
        /// Sharp 更锐但更耗电。源已是 2K+ 时强力档自动
        /// 降为标准档（本就无需放大，避免白烧 GPU）。
        /// 播放中切换即时生效，不用重播。
        /// 画面模式播放中切换即时生效：放大 panscan 裁切
        /// 铺满去黑边，拉伸关 keepaspect 不等比拉满。
        func setAspectMode(_ mode: VideoAspectMode) {
            guard mode != aspectMode else { return }
            aspectMode = mode
            applyAspectModeOptions()
        }

        private func applyAspectModeOptions() {
            for (name, value) in aspectMode.mpvProperties {
                setOption(name, value)
                setPropertyString(name, value)
            }
        }

        func setSuperResolution(_ level: String) {
            guard level != superResolution else { return }
            superResolution = level
            applySuperResolutionOptions()
        }

        /// 分辨率档位变化：写 property 备下次
        /// loadfile 用；播放页换档时会重连起播，
        /// 新档在 begin 的 option 里真正生效。
        func setResolution(_ value: PlaybackResolution) {
            guard value != resolution else { return }
            resolution = value
            setPropertyString("hls-bitrate",
                              value.mpvHLSBitrate)
        }

        private func applySuperResolutionOptions() {
            var level = superResolution
            // 源已 2K+：手机屏是缩小显示，EWA 超分
            // 白烧 GPU 还抢 4K 解码的功耗预算，直接
            // 关超分走轻量缩放，画面不降级。
            if videoWidth >= 2560 {
                level = "off"
            }
            let values: [(String, String)]
            switch level {
            case "strong":
                values = [("scale", "ewa_lanczossharp"),
                          ("cscale", "ewa_lanczossharp"),
                          ("dscale", "mitchell"),
                          ("sigmoid-upscaling", "yes"),
                          ("correct-downscaling", "yes"),
                          ("linear-downscaling", "yes"),
                          ("scale-antiring", "0.8"),
                          ("cscale-antiring", "0.8"),
                          ("deband", "yes"),
                          ("deband-iterations", "2"),
                          ("deband-threshold", "40"),
                          ("deband-range", "18"),
                          ("deband-grain", "0")]
            case "off":
                values = [("scale", "lanczos"),
                          ("cscale", "bilinear"),
                          ("dscale", "mitchell"),
                          ("sigmoid-upscaling", "no"),
                          ("correct-downscaling", "no"),
                          ("linear-downscaling", "no"),
                          ("scale-antiring", "0"),
                          ("cscale-antiring", "0"),
                          ("deband", "no")]
            default: // standard
                values = [("scale", "ewa_lanczossoft"),
                          ("cscale", "ewa_lanczossoft"),
                          ("dscale", "mitchell"),
                          ("sigmoid-upscaling", "yes"),
                          ("correct-downscaling", "yes"),
                          ("linear-downscaling", "yes"),
                          ("scale-antiring", "0.6"),
                          ("cscale-antiring", "0.6"),
                          ("deband", "yes"),
                          ("deband-iterations", "1"),
                          ("deband-threshold", "35"),
                          ("deband-range", "16"),
                          ("deband-grain", "0")]
            }
            // 初始化前走 option，播放中走 property 即时生效；
            // 两条都写，未初始化时 property 写会静默失败。
            for (name, value) in values {
                setOption(name, value)
                setPropertyString(name, value)
            }
        }

        func teardown() {
            teardownPlayer()
            if observersInstalled {
                NotificationCenter.default.removeObserver(self)
                observersInstalled = false
            }
        }

        private func teardownPlayer() {
            guard let handle = mpv else { return }
            mpv = nil
            mpv_set_wakeup_callback(handle, nil, nil)
            queue.async { mpv_terminate_destroy(handle) }
        }

        // MARK: 控制

        func setPaused(_ paused: Bool) {
            setFlag("pause", paused)
        }

        func setRate(_ rate: Double) {
            // updateUIView 每帧都来：倍速没变不重复写。
            if let appliedRate,
               abs(appliedRate - rate) < 0.001 { return }
            guard let handle = mpv else { return }
            appliedRate = rate
            var value = rate
            mpv_set_property(handle, "speed", MPV_FORMAT_DOUBLE, &value)
        }

        /// 卡顿后在线加大缓存：cache-secs 是 property，
        /// 播放中改了立刻生效，不用重连打断画面。
        /// 旧版 stallLevel 只在起播时读，卡了也白卡。
        func setStallLevel(_ level: Int, isLive: Bool) {
            let seconds = min(30, Int(PlaybackBufferPolicy
                .policy(isLive: isLive, stallLevel: level)
                .forwardBufferSeconds))
            guard seconds != appliedCacheSeconds,
                  mpv != nil else { return }
            appliedCacheSeconds = seconds
            setPropertyString("cache-secs", String(seconds))
            setPropertyString("demuxer-readahead-secs",
                              String(seconds))
        }

        func seekRelative(_ seconds: Double) {
            command("seek", args: [String(seconds), "relative"])
        }

        func seekAbsolute(_ seconds: Double) {
            command("seek", args: [String(seconds), "absolute"])
        }

        func applyTrack(_ trackCommand: VLCTrackCommand) {
            // mpv 轨道 id 即 PlaybackTrackInfo.index；-1 = 关闭。
            let property = trackCommand.kind == .audio ? "aid" : "sid"
            if trackCommand.index < 0 {
                setPropertyString(property, "no")
            } else {
                setPropertyString(property, String(trackCommand.index))
            }
            reportTracks()
        }

        // MARK: 事件

        private func readEvents() {
            queue.async { [weak self] in
                guard let self, let handle = self.mpv else { return }
                while self.mpv != nil {
                    guard let event = mpv_wait_event(handle, 0)?.pointee
                    else { break }
                    if event.event_id == MPV_EVENT_NONE { break }
                    switch event.event_id {
                    case MPV_EVENT_FILE_LOADED:
                        DispatchQueue.main.async { [weak self] in
                            guard let self else { return }
                            self.hasPlayed = true
                            self.onBuffering?(false)
                            self.videoWidth = self.getDouble("width")
                            self.applySuperResolutionOptions()
                            if self.pendingStartSeconds > 5 {
                                self.seekAbsolute(
                                    self.pendingStartSeconds)
                                self.pendingStartSeconds = 0
                            }
                            self.reportTracks()
                        }
                    case MPV_EVENT_END_FILE:
                        let reason = event.data.map {
                            $0.assumingMemoryBound(
                                to: mpv_event_end_file.self)
                                .pointee.reason
                        }
                        DispatchQueue.main.async { [weak self] in
                            guard let self else { return }
                            if reason == MPV_END_FILE_REASON_EOF,
                               self.hasPlayed {
                                if !self.endedReported {
                                    self.endedReported = true
                                    self.onEnded?()
                                }
                            } else if reason == MPV_END_FILE_REASON_ERROR
                                        || !self.hasPlayed {
                                self.reportError()
                            }
                        }
                    case MPV_EVENT_PROPERTY_CHANGE:
                        self.handlePropertyChange(event)
                    case MPV_EVENT_SHUTDOWN:
                        return
                    default:
                        break
                    }
                }
            }
        }

        private func handlePropertyChange(_ event: mpv_event) {
            guard let data = event.data else { return }
            let property = data.assumingMemoryBound(
                to: mpv_event_property.self).pointee
            guard let namePtr = property.name else { return }
            switch String(cString: namePtr) {
            case "time-pos":
                guard let valuePtr = property.data else { return }
                // 先节流再进主线程：time-pos 一秒来很多次，
                // 旧版每次都 dispatch 到主队列才判节流，
                // 主线程被进度事件淹没、界面跟着卡。
                guard Date().timeIntervalSince(lastTimeReport)
                    > 0.9 else { return }
                lastTimeReport = Date()
                let position = valuePtr.assumingMemoryBound(
                    to: Double.self).pointee
                let duration = getDouble("duration")
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    if position > 0 || duration > 0 {
                        self.onTime?(position, duration)
                    }
                }
            case "paused-for-cache":
                guard let valuePtr = property.data else { return }
                let buffering = valuePtr.assumingMemoryBound(
                    to: Int64.self).pointee > 0
                // 缓冲层跟 paused-for-cache 走；但文件
                // 还没加载时初值就是 false，那不等于
                // 出了画面，不许据此撤缓冲层。
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    if buffering || self.hasPlayed {
                        self.onBuffering?(buffering)
                    }
                }
                if buffering { reportBufferStats() }
                guard buffering else { return }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.hasPlayed,
                          Date().timeIntervalSince(self.lastStallReport)
                              > 5
                    else { return }
                    self.lastStallReport = Date()
                    self.onStall?()
                }
            case "cache-buffering-state":
                // 缓冲百分比变化时把缓存数据报给缓冲层：
                // 前方缓存秒数 + 百分比 + 缓存填充速率。
                reportBufferStats()
            case "track-list":
                DispatchQueue.main.async { [weak self] in
                    self?.reportTracks()
                }
            default:
                break
            }
        }

        /// 强核缓冲数据：demuxer-cache-duration 是前方
        /// 已缓存秒数，cache-speed 是缓存填充字节/秒，
        /// cache-buffering-state 是 0...100 百分比。
        /// 拿不到的字段留空，不编造。
        private func reportBufferStats() {
            // 缓存百分比变化很密：0.75 秒报一次足够
            // 缓冲层显示，不每次都读五个 property。
            guard Date().timeIntervalSince(
                lastBufferStatsReport) >= 0.75 else { return }
            lastBufferStatsReport = Date()
            var stats = BufferingStats()
            let seconds = getDouble("demuxer-cache-duration")
            if seconds.isFinite, seconds > 0 {
                stats.bufferedSeconds = seconds
            }
            let percent = getDouble("cache-buffering-state")
            if percent.isFinite, percent >= 0, percent <= 100 {
                stats.percent = percent
            }
            let speed = getDouble("cache-speed")
            if speed.isFinite, speed > 0 {
                stats.speedBytesPerSecond = speed
            }
            // 清晰度：强核当前视频真实尺寸（width/height，
            // 拿不到再看 video-params）。
            var width = getDouble("width")
            var height = getDouble("height")
            if width < 16 || height < 16 {
                width = getDouble("video-params/w")
                height = getDouble("video-params/h")
            }
            if width.isFinite, height.isFinite,
               width >= 16, height >= 16 {
                stats.videoWidth = width
                stats.videoHeight = height
            }
            guard !stats.isEmpty else { return }
            DispatchQueue.main.async { [weak self] in
                self?.onBufferStats?(stats)
            }
        }

        private func reportError() {
            guard !errorReported else { return }
            errorReported = true
            DispatchQueue.main.async { [weak self] in
                self?.onError?()
            }
        }

        /// track-list 以 JSON 返回：id/type/title/lang/selected。
        private func reportTracks() {
            guard let handle = mpv,
                  let cString = mpv_get_property_string(handle,
                                                        "track-list")
            else { return }
            defer { mpv_free(cString) }
            let json = String(cString: cString)
            guard let data = json.data(using: .utf8),
                  let list = try? JSONSerialization.jsonObject(with: data)
                      as? [[String: Any]]
            else { return }
            func tracks(_ type: String, kind: PlaybackTrackKind)
                -> [PlaybackTrackInfo] {
                var result = list.filter { $0["type"] as? String == type }
                    .enumerated().map { offset, track in
                        let title = (track["title"] as? String) ?? ""
                        let lang = (track["lang"] as? String) ?? ""
                        let name = !title.isEmpty ? title
                            : !lang.isEmpty ? lang
                            : "轨道 \(offset + 1)"
                        return PlaybackTrackInfo(
                            kind: kind,
                            index: Int32(track["id"] as? Int ?? offset + 1),
                            name: name,
                            isSelected: track["selected"] as? Bool ?? false)
                    }
                if kind == .subtitle, !result.isEmpty {
                    result.insert(PlaybackTrackInfo(
                        kind: kind, index: -1, name: "关闭",
                        isSelected: !result.contains { $0.isSelected }),
                        at: 0)
                }
                return result
            }
            onTracks?(tracks("audio", kind: .audio),
                      tracks("sub", kind: .subtitle))
        }

        // MARK: 前后台（回前台黑屏修复，与上游 demo 同法）

        private func installBackgroundObservers() {
            guard !observersInstalled else { return }
            observersInstalled = true
            NotificationCenter.default.addObserver(
                self, selector: #selector(enterBackground),
                name: UIApplication.didEnterBackgroundNotification,
                object: nil)
            NotificationCenter.default.addObserver(
                self, selector: #selector(enterForeground),
                name: UIApplication.willEnterForegroundNotification,
                object: nil)
        }

        @objc private func enterBackground() {
            setPaused(true)
            setPropertyString("vid", "no")
        }

        @objc private func enterForeground() {
            if let hostView {
                metalLayer.frame = hostView.bounds
            }
            setPropertyString("vid", "auto")
            setPaused(false)
        }

        // MARK: libmpv 小工具

        private func setOption(_ name: String, _ value: String) {
            guard let handle = mpv else { return }
            mpv_set_option_string(handle, name, value)
        }

        private func setPropertyString(_ name: String, _ value: String) {
            guard let handle = mpv else { return }
            mpv_set_property_string(handle, name, value)
        }

        private func setFlag(_ name: String, _ flag: Bool) {
            guard let handle = mpv else { return }
            var value: Int64 = flag ? 1 : 0
            mpv_set_property(handle, name, MPV_FORMAT_FLAG, &value)
        }

        private func getDouble(_ name: String) -> Double {
            guard let handle = mpv else { return 0 }
            var value = 0.0
            mpv_get_property(handle, name, MPV_FORMAT_DOUBLE, &value)
            return value
        }

        private func command(_ name: String, args: [String]) {
            guard let handle = mpv else { return }
            var cargs: [UnsafePointer<CChar>?] =
                ([name] + args).map { UnsafePointer(strdup($0)) }
            cargs.append(nil)
            defer {
                for ptr in cargs where ptr != nil {
                    free(UnsafeMutablePointer(mutating: ptr!))
                }
            }
            mpv_command(handle, &cargs)
        }

        private static func alangCodes(_ preference: String) -> String? {
            switch preference {
            case "zh": return "chi,zho,zh,cmn"
            case "yue": return "yue,chi"
            case "en": return "eng,en"
            case "ja": return "jpn,ja"
            case "ko": return "kor,ko"
            default: return nil
            }
        }
    }
}
#elseif os(iOS) || os(tvOS)
/// MPVKit 未链接时的占位（正常构建不会走到这里）。
struct MPVPlayerView: View {
    let urlString: String
    var headers: [String: String] = [:]
    var rate: Double = 1.0
    var preferredAudioLanguage: String = "default"
    var isLive: Bool = false
    var stallLevel: Int = 0
    var superResolution: String = "standard"
    var resolution: PlaybackResolution = .auto
    /// 画面四分类：放大/拉伸/自适应/原画（见 VideoAspectMode）。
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
        EmptyHint(title: "强核未链接",
                  message: "请切回自动选核，用系统核或 VLC 核播放。")
    }
}
#endif
