import AVKit
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// 音画副页的播放偏好（设置页写入，播放器下次播放时读取）。
/// 诚实分工：音频首选语言双内核真选轨；HDR 动态映射/增强层
/// 接系统逐帧 HDR 元数据与动态范围请求；SDR↔HDR Beta 对
/// 文件型片源做色彩转换、流媒体走系统兼容方式；补帧没有
/// 系统插帧接口，只请求高刷新率呈现（见设置页说明）。
enum AVPlaybackPreferences {
    static let hdrToneMappingKey = "hdrToneMapping"       // auto/on/off
    static let hdrEnhancementKey = "hdrEnhancement"       // auto/on/off
    static let preferredAudioLanguageKey = "preferredAudioLanguage"
    static let sdrToHDRBetaKey = "sdrToHDRBeta"
    static let hdrToSDRBetaKey = "hdrToSDRBeta"
    static let frameInterpolationKey = "frameInterpolation"

    private static var defaults: UserDefaults { .standard }
    static var hdrToneMapping: String {
        defaults.string(forKey: hdrToneMappingKey) ?? "auto"
    }
    static var hdrEnhancement: String {
        defaults.string(forKey: hdrEnhancementKey) ?? "auto"
    }
    static var preferredAudioLanguage: String {
        defaults.string(forKey: preferredAudioLanguageKey) ?? "default"
    }
    static var sdrToHDRBeta: Bool { defaults.bool(forKey: sdrToHDRBetaKey) }
    static var hdrToSDRBeta: Bool { defaults.bool(forKey: hdrToSDRBetaKey) }
    static var frameInterpolation: Bool {
        defaults.bool(forKey: frameInterpolationKey)
    }

    /// 逐帧 HDR 元数据（动态映射/增强层）是否应用：
    /// 任一关掉就不应用，自动与开都应用。
    static var appliesPerFrameHDRMetadata: Bool {
        hdrToneMapping != "off" && hdrEnhancement != "off"
    }

    /// 请求的显示动态范围：HDR→SDR Beta 优先压到标准范围；
    /// 其次 SDR→HDR Beta / 增强层开 请求高范围；增强层关
    /// 限制峰值；其余交给系统自动。
    enum DynamicRangeRequest { case automatic, standard, constrainedHigh, high }
    static var dynamicRangeRequest: DynamicRangeRequest {
        if hdrToSDRBeta { return .standard }
        if sdrToHDRBeta || hdrEnhancement == "on" { return .high }
        if hdrEnhancement == "off" { return .constrainedHigh }
        return .automatic
    }

    /// Apple TV 是否自动切换到内容原生帧率/动态范围：
    /// 动态映射关或 HDR→SDR 时不请求切到 HDR 模式。
    static var appliesDisplayCriteriaAutomatically: Bool {
        hdrToneMapping != "off" && !hdrToSDRBeta
    }

    /// 音轨名/语言标签匹配关键词（双内核共用）。
    static func audioNameKeywords(for language: String) -> [String] {
        switch language {
        case "zh": return ["中文", "国语", "普通话", "mandarin", "chinese"]
        case "yue": return ["粤语", "广东话", "cantonese"]
        case "en": return ["英文", "英语", "english"]
        case "ja": return ["日文", "日语", "japanese"]
        case "ko": return ["韩文", "韩语", "korean"]
        default: return []
        }
    }

    /// 语言标签的语言子标签是否命中首选语言。
    static func languageTag(_ tag: String, matches language: String) -> Bool {
        let primary = tag.lowercased()
            .split(separator: "-").first.map(String.init) ?? ""
        switch language {
        case "zh": return ["zh", "cmn", "zho", "chi"].contains(primary)
        case "yue": return primary == "yue"
        case "en": return ["en", "eng"].contains(primary)
        case "ja": return ["ja", "jpn"].contains(primary)
        case "ko": return ["ko", "kor"].contains(primary)
        default: return false
        }
    }
}

/// 画面显示模式（用户 2026-12-25 定版四分类，记住选择）：
/// 放大 = 等比放大铺满屏幕、裁掉多余边缘（去黑边）；
/// 拉伸 = 不等比拉满整屏（画面会变形）；
/// 自适应 = 完整画面等比收进屏幕、留黑边；
/// 原画 = 按片源原始尺寸显示，小片不硬放大到满屏，
/// 大片完整收进屏幕（不裁不拉）。
/// 「…」菜单里「画面」展开四分类直选、当前档带对勾；
/// TV 控制条点按按同一顺序循环。
/// 三核统一走这个模式：系统核 videoGravity、强核 mpv
/// panscan/keepaspect/video-unscaled、VLC scaleFactor。
enum VideoAspectMode: String, CaseIterable {
    case fit, fill, stretch, original

    static let storageKey = "videoAspectMode"

    /// 菜单里的分类顺序（用户原话顺序）：
    /// 放大、拉伸、自适应、原画。
    static let menuOrder: [VideoAspectMode] =
        [.fill, .stretch, .fit, .original]

    var label: String {
        switch self {
        case .fit: return "自适应"
        case .fill: return "放大"
        case .stretch: return "拉伸"
        case .original: return "原画"
        }
    }

    /// 切换后浮层提示（说清这一档干什么）。
    var toastText: String {
        switch self {
        case .fit: return "自适应画面"
        case .fill: return "放大铺满"
        case .stretch: return "拉伸全屏"
        case .original: return "原画尺寸"
        }
    }

    var next: VideoAspectMode {
        switch self {
        case .fill: return .stretch
        case .stretch: return .fit
        case .fit: return .original
        case .original: return .fill
        }
    }

    /// 原画相对「自适应」显示的缩放倍数：片源比屏幕小
    /// 时缩回原始尺寸（<1），片源不小于屏幕时完整收进
    /// 屏幕（=1，和自适应同形、不裁切）。尺寸未知按 1，
    /// 等拿到真实尺寸再重算，绝不先缩错。
    static func originalRelativeScale(videoSize: CGSize,
                                      containerSize: CGSize)
        -> CGFloat {
        guard videoSize.width > 1, videoSize.height > 1,
              containerSize.width > 1,
              containerSize.height > 1 else { return 1 }
        let fit = min(containerSize.width / videoSize.width,
                      containerSize.height / videoSize.height)
        guard fit > 1 else { return 1 }
        return 1 / fit
    }

    /// mpv 属性：放大 = panscan 裁切铺满；拉伸 = 关 keepaspect
    /// 不等比拉满；自适应 = 原样等比；原画 = video-unscaled
    /// 只缩小大片、不放大小片。
    var mpvProperties: [(String, String)] {
        switch self {
        case .fit:
            return [("keepaspect", "yes"), ("panscan", "0"),
                    ("video-unscaled", "no")]
        case .fill:
            return [("keepaspect", "yes"), ("panscan", "1"),
                    ("video-unscaled", "no")]
        case .stretch:
            return [("keepaspect", "no"), ("panscan", "0"),
                    ("video-unscaled", "no")]
        case .original:
            return [("keepaspect", "yes"), ("panscan", "0"),
                    ("video-unscaled", "downscale-big")]
        }
    }
}

/// AVPlayerViewController wrapper: enables Picture in Picture and
/// the system playback UI on iOS / tvOS.
#if os(iOS) || os(tvOS)
struct PiPPlayerView: UIViewControllerRepresentable {
    let player: AVPlayer
    var aspectMode: VideoAspectMode = .fit

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        controller.allowsPictureInPicturePlayback = true
        #if os(iOS)
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        // 控件是我们自己的圆钮排，系统控件关掉防双层；
        // 画中画由控件里的画中画键启动（见 Coordinator.startPiP）。
        controller.showsPlaybackControls = false
        #endif
        controller.videoGravity = videoGravity
        applyOriginalScale(to: controller)
        context.coordinator.controller = controller
        PiPStarter.current = context.coordinator
        applyAVPreferences(to: controller)
        context.coordinator.startHighRefreshIfNeeded()
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController,
                                context: Context) {
        if controller.player !== player {
            controller.player = player
        }
        if controller.videoGravity != videoGravity {
            controller.videoGravity = videoGravity
        }
        // 原画缩放随片源尺寸就绪/旋转重算（进度刷新
        // 会持续驱动 update，不用另加观察者）。
        applyOriginalScale(to: controller)
        context.coordinator.controller = controller
        PiPStarter.current = context.coordinator
        applyAVPreferences(to: controller)
    }

    static func dismantleUIViewController(
        _ controller: AVPlayerViewController, coordinator: Coordinator) {
        coordinator.stopHighRefresh()
        if PiPStarter.current === coordinator {
            PiPStarter.current = nil
        }
    }

    private var videoGravity: AVLayerVideoGravity {
        switch aspectMode {
        case .fit, .original: return .resizeAspect
        case .fill: return .resizeAspectFill
        case .stretch: return .resize
        }
    }

    /// 原画：videoGravity 先等比收进屏幕，再按原始尺寸
    /// 相对缩小（小片不硬放大）；其余档位复位不变形。
    /// 系统控件已关，缩放只作用在画面本身。
    private func applyOriginalScale(
        to controller: AVPlayerViewController) {
        let scale: CGFloat
        if aspectMode == .original {
            scale = VideoAspectMode.originalRelativeScale(
                videoSize: player.currentItem?
                    .presentationSize ?? .zero,
                containerSize: controller.view.bounds.size)
        } else {
            scale = 1
        }
        let target = CGAffineTransform(scaleX: scale, y: scale)
        if controller.view.transform != target {
            controller.view.transform = target
        }
    }

    private func applyAVPreferences(to controller: AVPlayerViewController) {
        #if os(tvOS)
        controller.appliesPreferredDisplayCriteriaAutomatically =
            AVPlaybackPreferences.appliesDisplayCriteriaAutomatically
        #endif
        // 系统动态范围请求（较新系统才有此接口；旧系统靠
        // 逐帧元数据开关与文件型片源的色彩转换兼容）。
        // preferredDisplayDynamicRange 只有 iOS 有，tvOS 用上面的
        // appliesPreferredDisplayCriteriaAutomatically（Xcode 26 编译实测）。
        #if os(iOS) && compiler(>=6.2)
        if #available(iOS 26.0, *) {
            switch AVPlaybackPreferences.dynamicRangeRequest {
            case .automatic:
                controller.preferredDisplayDynamicRange = .automatic
            case .standard:
                controller.preferredDisplayDynamicRange = .standard
            case .constrainedHigh:
                controller.preferredDisplayDynamicRange = .constrainedHigh
            case .high:
                controller.preferredDisplayDynamicRange = .high
            }
        }
        #endif
    }

    /// 「视频补帧」兼容方式：系统播放器没有真插帧接口，
    /// 开启时请求屏幕高刷新率呈现（ProMotion 设备），
    /// 动作更跟手，但不生成中间帧。
    final class Coordinator: NSObject {
        weak var controller: AVPlayerViewController?
        #if os(iOS)
        private var displayLink: CADisplayLink?
        private var pipController: AVPictureInPictureController?

        /// 控件画中画键：找到系统播放器的 AVPlayerLayer，
        /// 用它建 PiP 控制器启动小窗（AVPlayerViewController
        /// 本身没有公开的启动接口）。返回是否已发出启动。
        @discardableResult
        func startPiP() -> Bool {
            guard AVPictureInPictureController
                    .isPictureInPictureSupported(),
                  let root = controller?.view,
                  let layer = Self.playerLayer(in: root) else {
                return false
            }
            if pipController == nil {
                pipController = AVPictureInPictureController(
                    playerLayer: layer)
            }
            guard let pipController,
                  pipController.isPictureInPicturePossible else {
                return false
            }
            pipController.startPictureInPicture()
            return true
        }

        private static func playerLayer(in view: UIView)
            -> AVPlayerLayer? {
            if let layer = view.layer as? AVPlayerLayer {
                return layer
            }
            for subview in view.subviews {
                if let found = playerLayer(in: subview) {
                    return found
                }
            }
            return nil
        }
        #endif

        func startHighRefreshIfNeeded() {
            #if os(iOS)
            guard AVPlaybackPreferences.frameInterpolation,
                  displayLink == nil else { return }
            let link = CADisplayLink(target: self,
                                     selector: #selector(tick))
            link.preferredFrameRateRange = CAFrameRateRange(
                minimum: 60, maximum: 120, preferred: 120)
            link.add(to: .main, forMode: .common)
            displayLink = link
            #endif
        }

        func stopHighRefresh() {
            #if os(iOS)
            displayLink?.invalidate()
            displayLink = nil
            #endif
        }

        #if os(iOS)
        @objc private func tick() {}
        #endif
    }
}
#endif

/// 当前系统核播放器的 PiP 启动入口（控件画中画键用）。
/// 只有系统核能画中画；VLC/强核没有可交给系统的
/// AVPlayerLayer，控件会提示切系统核。
enum PiPStarter {
    static weak var current: PiPPlayerView.Coordinator?

    @discardableResult
    static func start() -> Bool {
        #if os(iOS)
        return current?.startPiP() ?? false
        #else
        return false
        #endif
    }
}

#if os(iOS)
/// 播放方向：平时跟随手机/iPad 本身，程序不自动
/// 强制横屏（2026-12-24 用户要求）；但用户亲手点
/// 「横屏/全屏」键就是明确要横过来，必须真请求横屏，
/// 不能只切成竖屏全屏留上下大黑边（2026-12-25 真机：
/// 「播放点横屏依然是这样，而且卡死」）。退出横屏
/// 回竖屏信息页时请求竖屏，离开播放页恢复跟随/竖屏。
/// 用 UIWindowScene.requestGeometryUpdate（iOS 16+，本应用
/// 部署目标 iOS 17）；Info.plist 已声明支持横竖方向。
enum PlayerOrientation {
    static func followDevice() { request(.allButUpsideDown) }

    static func enterLandscape() { request(.landscape) }

    static func returnToPortrait() { request(.portrait) }

    static func perform(_ action: PlayerOrientationAction) {
        switch action {
        case .followDevice: followDevice()
        case .landscape: enterLandscape()
        case .portrait: returnToPortrait()
        }
    }

    private static func request(
        _ orientations: UIInterfaceOrientationMask,
        isRetry: Bool = false) {
        DispatchQueue.main.async {
            let scenes = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
            guard let scene = scenes.first(where: {
                $0.activationState == .foregroundActive
            }) ?? scenes.first else { return }
            scene.requestGeometryUpdate(
                .iOS(interfaceOrientations: orientations)) { error in
                // 转屏请求会被系统拒（iPad 多任务/方向
                // 锁定），旧版把错误吞掉、点了像没反应。
                // 隔一拍重试一次；还不行由播放页在当前
                // 窗口落信息页兜底（见 PlayerView）。
                guard error != nil, !isRetry else { return }
                DispatchQueue.main.asyncAfter(
                    deadline: .now() + 0.35) {
                    request(orientations, isRetry: true)
                }
            }
        }
    }
}
#endif

// MARK: - Danmaku

struct DanmakuItem: Identifiable {
    var time: Double
    var text: String
    var id: String { "\(time)-\(text)" }
}

enum DanmakuParser {
    /// Bilibili-style XML: <d p="time,mode,size,color,...">text</d>
    static func parseXML(_ data: Data) -> [DanmakuItem] {
        let delegate = Delegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.items.sorted { $0.time < $1.time }
    }

    /// JSON array: [{"time": 12.3, "text": "..."}] or dandanplay format.
    static func parseJSON(_ data: Data) -> [DanmakuItem] {
        struct Entry: Decodable {
            var time: Double?
            var text: String?
            var p: String?
            var m: String?
        }
        struct Root: Decodable { var comments: [Entry]? }
        let decoder = JSONDecoder()
        let entries = (try? decoder.decode([Entry].self, from: data))
            ?? (try? decoder.decode(Root.self, from: data))?.comments
            ?? []
        return entries.compactMap { entry in
            if let time = entry.time, let text = entry.text {
                return DanmakuItem(time: time, text: text)
            }
            if let p = entry.p, let m = entry.m,
               let time = Double(p.split(separator: ",").first ?? "") {
                return DanmakuItem(time: time, text: m)
            }
            return nil
        }.sorted { $0.time < $1.time }
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        var items: [DanmakuItem] = []
        private var currentTime: Double?
        private var text = ""

        func parser(_ parser: XMLParser, didStartElement elementName: String,
                    namespaceURI: String?, qualifiedName qName: String?,
                    attributes attributeDict: [String: String] = [:]) {
            if elementName == "d", let p = attributeDict["p"] {
                currentTime = Double(p.split(separator: ",").first ?? "")
                text = ""
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if currentTime != nil { text += string }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String,
                    namespaceURI: String?, qualifiedName qName: String?) {
            if elementName == "d", let time = currentTime,
               !text.isEmpty {
                items.append(DanmakuItem(time: time, text: text))
            }
            if elementName == "d" { currentTime = nil }
        }
    }
}

/// 弹幕窗口：条目已按时间排序，二分定位当前窗口，
/// 不每秒全表扫描几万条；同屏上限防 Text 视图爆炸
/// 抢主线程（画面冻住、声音还在那一类）。
enum DanmakuWindow {
    static let lifetimeSeconds = 8.0
    static let maxOnScreen = 60

    static func active(items: [DanmakuItem], now: Double,
                       limit: Int = maxOnScreen) -> [DanmakuItem] {
        guard !items.isEmpty, limit > 0 else { return [] }
        let earliest = now - lifetimeSeconds
        var low = 0, high = items.count
        while low < high {
            let mid = (low + high) / 2
            if items[mid].time <= earliest {
                low = mid + 1
            } else {
                high = mid
            }
        }
        var result: [DanmakuItem] = []
        result.reserveCapacity(min(limit, items.count - low))
        var index = low
        while index < items.count, items[index].time <= now,
              result.count < limit {
            result.append(items[index])
            index += 1
        }
        return result
    }
}

/// Scrolling danmaku overlay: shows items whose time is near `now`.
struct DanmakuOverlay: View {
    let items: [DanmakuItem]
    let now: Double

    var body: some View {
        GeometryReader { geometry in
            let active = DanmakuWindow.active(items: items, now: now)
            ZStack(alignment: .topLeading) {
                ForEach(Array(active.enumerated()), id: \.element.id) { index, item in
                    let progress = (now - item.time) / 8
                    Text(item.text)
                        .font(.subheadline.bold())
                        .foregroundStyle(.white)
                        .shadow(color: .black, radius: 2)
                        .offset(
                            x: geometry.size.width * (1 - progress),
                            y: CGFloat(index % 6) * 28 + 12
                        )
                }
            }
        }
        .allowsHitTesting(false)
        .clipped()
    }
}
