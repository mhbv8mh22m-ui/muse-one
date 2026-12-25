import AVFoundation
import SwiftUI
#if os(macOS)
import AppKit
#endif

/// 开场 → 主界面的过渡参数（真机反馈：开场和进入界面
/// 应该有个合理的过渡，不能硬切）。
///
/// 开场结尾是光带着 Muse One 向左飞出，所以退出时整幅
/// 开场顺着光的方向再向左退一点、微微放大淡出；主界面
/// 已经在开场下面建好，从略小、略低、带一点模糊的状态
/// 浮现落位，像镜头从光里推近到片库。约 0.95 秒，
/// 不拖沓也不硬切。减动效时只做短淡出，不缩放不模糊。
/// 开场一次门闩：同一次打开软件只播一次，保留新鲜感。
/// 退到后台再回来、根视图被系统重建，都不再重播；
/// 只有把软件彻底关掉后重新打开（新进程）才再播。
/// 状态只存在内存里，不落盘——落盘会变成以后永远不播。
struct SplashOnceGate {
    private(set) var hasClaimed = false

    /// 第一次调用返回 true 并占住，之后永远 false。
    mutating func claim() -> Bool {
        guard !hasClaimed else { return false }
        hasClaimed = true
        return true
    }
}

/// 进程级开场门闩。开场本身和开场后的启动任务
/// （唤醒监听、自动更新、页签预热）各占一次：
/// 根视图在开场中途被重建时，开场不再重播，
/// 但启动任务仍要补跑一次，不能跟着一起丢。
enum SplashLaunchGate {
    private static var splashGate = SplashOnceGate()
    private static var startupGate = SplashOnceGate()

    /// 本进程是否已经播过开场。
    static var hasShownSplash: Bool { splashGate.hasClaimed }

    /// 开场真正露面时占住；返回是否这是第一次。
    @discardableResult
    static func claimSplash() -> Bool { splashGate.claim() }

    /// 开场后的启动任务只跑一次。
    static func claimStartup() -> Bool { startupGate.claim() }
}

enum SplashTransitionPolicy {
    /// 开场视频约 11.2 秒（2026-12-25 他确认从原版
    /// 6 秒处开始，前段剪掉）；兜底计时必须比它长，
    /// 不能在光还没飞完时把开场截断。
    static let videoDuration: Double = 11.2
    static let fallbackSeconds: Double = 13.5

    static func duration(reduceMotion: Bool) -> Double {
        reduceMotion ? 0.35 : 0.95
    }

    /// 主界面浮现起点（落位时回到 1 / 0）。
    static func mainInitialScale(reduceMotion: Bool) -> Double {
        reduceMotion ? 1 : 0.965
    }
    static func mainInitialBlur(reduceMotion: Bool) -> Double {
        reduceMotion ? 0 : 12
    }
    static func mainInitialOffsetY(reduceMotion: Bool) -> Double {
        reduceMotion ? 0 : 18
    }
    static func mainInitialOpacity(reduceMotion: Bool) -> Double {
        reduceMotion ? 1 : 0.25
    }

    /// 开场退出终点：顺光向左退、微微放大。
    static func splashExitScale(reduceMotion: Bool) -> Double {
        reduceMotion ? 1 : 1.045
    }
    static func splashExitOffsetX(reduceMotion: Bool) -> Double {
        reduceMotion ? 0 : -42
    }
}

/// Launch animation: neon light shapes (glowing frame, eye,
/// capsule, rainbow wave) resolve into Muse One over the wave,
/// then the letters fly out to the left into the main interface.
/// The bundled video is ~11s, plays at 1x. Tap to skip.
///
/// 真机修复（2026-12-22）：旧版把 AVPlayerLayer 作为子层加进
/// UIView、只在 updateUIView 里设一次 frame，真机上层尺寸为零
/// → 全程黑屏、只能点一下跳过。现改用 layerClass 标准做法，
/// 层随视图自动铺满；播放失败/播完都回调 onFinish 自动进入，
/// 绝不黑等。
struct SplashView: View {
    /// 播完或播放失败时回调，父级据此淡出进入主界面。
    var onFinish: () -> Void = {}

    /// Apple TV / Mac get the 1280x720 landscape cut; iPhone/iPad
    /// get a 720x1280 vertical cut with the landscape picture
    /// centred on black (the picture is black-based, so the bars
    /// are seamless and the wide light wave / letters stay whole,
    /// no side crop under resizeAspectFill).
    static var splashURL: URL? {
        #if os(tvOS) || os(macOS)
        if let tv = Bundle.main.url(forResource: "splash-tv", withExtension: "mp4") {
            return tv
        }
        #endif
        return Bundle.main.url(forResource: "splash", withExtension: "mp4")
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            // 视频首帧出来前先垫 Logo，任何情况下都不纯黑屏。
            VStack(spacing: 16) {
                Image("Logo").resizable().scaledToFit()
                    .frame(width: 220)
                Text("光影之间 · 发现好电影")
                    .foregroundStyle(Theme.amber)
            }
            if let url = Self.splashURL {
                SplashVideo(url: url, onFinish: onFinish)
                    .ignoresSafeArea()
            }
        }
        .task {
            // 资源缺失时别黑等 11 秒，短暂停留后直接进入。
            if Self.splashURL == nil {
                try? await Task.sleep(for: .seconds(1.2))
                onFinish()
            }
        }
    }
}

/// 播放开场视频并监听状态：ready 后播放，播完/失败回调。
/// 音频会话在此激活，静音开关下也能出声。
private final class SplashPlayerController {
    private var player: AVPlayer?
    private var statusObservation: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    private var finished = false
    private let onFinish: () -> Void

    init(onFinish: @escaping () -> Void) {
        self.onFinish = onFinish
    }

    func attach(to layer: AVPlayerLayer, url: URL) {
        #if !os(macOS)
        try? AVAudioSession.sharedInstance()
            .setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
        let item = AVPlayerItem(url: url)
        let player = AVPlayer(playerItem: item)
        player.isMuted = false
        player.actionAtItemEnd = .pause
        self.player = player
        layer.player = player
        layer.videoGravity = .resizeAspectFill
        layer.backgroundColor = CGColor(gray: 0, alpha: 1)

        statusObservation = item.observe(\.status, options: [.initial, .new]) {
            [weak self] item, _ in
            guard let self else { return }
            switch item.status {
            case .readyToPlay:
                self.player?.play()
            case .failed:
                self.finish()
            default:
                break
            }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification,
            object: item, queue: .main) { [weak self] _ in
            self?.finish()
        }
        // 看门狗：本地文件 3 秒还没开始播（rate 仍为 0）就直接
        // 进入主界面，不让用户对着黑屏等。
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, !self.finished else { return }
            if (self.player?.rate ?? 0) == 0 { self.finish() }
        }
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        // 声音跟着画面一起退：点按跳过时音乐不硬断，
        // 约 0.35 秒渐弱后暂停（自然播完时已无声，直接停）。
        // 闭包攥住 player，开场视图移除、控制器释放后
        // 渐弱仍能跑完。
        if let player, player.rate > 0 {
            self.player = nil
            Self.fadeOut(player, step: 7)
        } else {
            player?.pause()
        }
        DispatchQueue.main.async { [onFinish] in onFinish() }
    }

    private static func fadeOut(_ player: AVPlayer, step: Int) {
        guard step > 0 else {
            player.pause()
            return
        }
        player.volume = Float(step - 1) / 7
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            fadeOut(player, step: step - 1)
        }
    }

    deinit {
        statusObservation?.invalidate()
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        player?.pause()
    }
}

#if os(macOS)
private final class SplashPlayerNSView: NSView {
    override func makeBackingLayer() -> CALayer { AVPlayerLayer() }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

private struct SplashVideo: NSViewRepresentable {
    let url: URL
    let onFinish: () -> Void

    func makeNSView(context: Context) -> SplashPlayerNSView {
        let view = SplashPlayerNSView(frame: .zero)
        context.coordinator.controller.attach(to: view.playerLayer, url: url)
        return view
    }

    func updateNSView(_ view: SplashPlayerNSView, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    final class Coordinator {
        let controller: SplashPlayerController
        init(onFinish: @escaping () -> Void) {
            controller = SplashPlayerController(onFinish: onFinish)
        }
    }
}
#else
/// layerClass 即 AVPlayerLayer：层随视图尺寸自动铺满，
/// 不再手动设 frame（旧版黑屏根源）。
private final class SplashPlayerUIView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

private struct SplashVideo: UIViewRepresentable {
    let url: URL
    let onFinish: () -> Void

    func makeUIView(context: Context) -> SplashPlayerUIView {
        let view = SplashPlayerUIView(frame: .zero)
        context.coordinator.controller.attach(to: view.playerLayer, url: url)
        return view
    }

    func updateUIView(_ view: SplashPlayerUIView, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    final class Coordinator {
        let controller: SplashPlayerController
        init(onFinish: @escaping () -> Void) {
            controller = SplashPlayerController(onFinish: onFinish)
        }
    }
}
#endif
