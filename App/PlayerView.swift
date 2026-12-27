import AVKit
import CoreImage
import CoreMedia
import SwiftUI
#if os(iOS) || os(tvOS)
import UIKit
#endif


/// 换集兜底呈现：全屏覆盖跳转播放，不用 sheet 小窗
/// （iPad 上 sheet 是居中小卡，旧集还留在后面）。
/// macOS 没有 fullScreenCover，退回 sheet。
private struct EpisodeFallbackPresentation: ViewModifier {
    @Binding var episode: Episode?
    let item: VodItem?
    @EnvironmentObject private var store: Store

    func body(content: Content) -> some View {
        #if os(iOS) || os(tvOS)
        content.fullScreenCover(item: $episode) { selected in
            if let item {
                ResolvePlayView(item: item, episode: selected,
                                startsFullscreen: true,
                                autoPlayOnEntry: true)
                    .environmentObject(store)
            }
        }
        #else
        content.sheet(item: $episode) { selected in
            if let item {
                ResolvePlayView(item: item, episode: selected,
                                startsFullscreen: true,
                                autoPlayOnEntry: true)
                    .environmentObject(store)
            }
        }
        #endif
    }
}

struct PlayerView: View {
    let title: String
    let urlString: String
    /// Set for VOD so progress is saved and resumed; nil for live.
    var vodItem: VodItem?
    var episode: Episode?
    /// Headers returned by a plugin's play() (Referer / User-Agent ...).
    var headers: [String: String] = [:]
    /// 直播标记（选核/缓冲策略不同）；点播默认 false。
    var isLive: Bool = false
    /// 下一集直链（有则片尾预热；需解析的地址自动跳过）。
    var nextEpisodeURLString: String?
    var onEnded: (() -> Void)?
    /// 上一集（助手「上一集」指令用）；无选集上下文时为 nil。
    var onPrevious: (() -> Void)?
    /// 直播时遥控上下键直接换台（少按几下，不用开数字键盘）。
    var onLiveChannelStep: ((Int) -> Void)?
    /// 竖屏播放页入口（点播详情选集进来）：设备竖向时上面
    /// 视频、下面评分/缓存/换源/收藏/简介/选集；设备转横向
    /// 自动切全屏画面。方向平时跟随手机/iPad，点横屏键才请求横屏
    /// （2026-12-24 用户要求）。直播与无选集上下文不走竖屏页，
    /// 但同样跟随设备方向。
    var startsInPortrait: Bool = false
    /// 竖屏页选集/换线路：交回 ResolvePlayView 解析新地址。
    var onSelectEpisode: ((Episode) -> Void)?
    /// 竖屏页换片源：交回 ResolvePlayView 原地换条目续播，
    /// 不新弹/新推播放页叠层。
    var onSwitchSourceItem: ((VodItem, Episode?) -> Void)?
    /// 全屏/竖屏模式变化回调：换集重建播放页时保持当前模式，
    /// 全屏连播不掉回竖屏页。
    var onFullscreenChange: ((Bool) -> Void)?
    /// 本核自救（原地自救/重连/换核）耗尽时问父级：
    /// 父级能自动换到另一条线路返回 true，播放页就
    /// 不停下常驻报错；换不了返回 false 才收尾明说。
    /// 点播接 ResolvePlayView 同集换线，直播接
    /// LivePlaybackController 换线。
    var onRecoveryExhausted: (() -> Bool)?
    /// 进页是否自动起播。点播点海报进来传 false：
    /// 先露海报和信息、等用户点播放键，不一进来就
    /// 解析起播抢带宽卡住（2026-12-27 用户定版）；
    /// 选集/换源/下一集/直播等明确点播传 true。
    var autoPlayOnEntry: Bool = true
    /// 返回动作由父级给（手动选源进来：返回选源页
    /// 继续搜源，不整页弹回发现）；没给才 dismiss。
    var onBack: (() -> Void)? = nil

    /// 实际请求头：插件头 + 默认浏览器 UA（见
    /// PlaybackHeaders），三核共用同一套。
    private var effectiveHeaders: [String: String] {
        PlaybackHeaders.withDefaultUserAgent(headers)
    }

    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss

    private func goBack() {
        if let onBack { onBack() } else { dismiss() }
    }
    /// iOS 全屏：只决定是否沉浸铺满，不决定方向。
    /// 竖着拿就竖屏全屏，横着拿就横屏全屏。
    @State private var isFullscreen = true
    /// 竖屏播放页当前是否展开（全屏时收起，退出全屏回来）。
    @State private var portraitMode = true
    /// 竖屏页助手底部输入条：点右上角全透明助手出现，
    /// 不用时自动收回（见 scheduleAssistantBarRetract）。
    @State private var showAssistantBar = false
    @State private var assistantInput = ""
    @State private var assistantPrompt: String?
    @State private var assistantBarTask: Task<Void, Never>?
    @StateObject private var assistantVoice = VoiceInput()
    @FocusState private var assistantInputFocused: Bool
    /// 当前窗口尺寸：只用来判断设备现在是竖向还是横向，
    /// 据此在竖屏信息页与全屏画面之间切换，不掰方向。
    @State private var windowSize: CGSize = .zero
    /// 是否已按用户点横屏请求过横屏：离开播放页时
    /// 据此把方向还回去，不把主界面留在横屏。
    @State private var requestedLandscape = false
    /// 用户亲手点过「回竖屏」：历史/继续观看直接全屏
    /// 进来（startsInPortrait=false）也认竖屏信息页，
    /// 返回落回上面视频、下面介绍选集那个画面
    /// （2026-12-25 用户要求）。
    @State private var portraitInfoRequested = false
    /// 已点「回竖屏」、窗口还没转过来：这期间自动
    /// 横屏逻辑不许把全屏切回来跟用户打架，
    /// 转到竖向落信息页后清掉。
    @State private var returnToPortraitPending = false
    /// 点「回竖屏」但窗口没转过来（系统拒转屏/方向
    /// 锁定）：在当前横向窗口直接落竖屏信息页兜底，
    /// 点了必须有反应（2026-12-26 真机不转）。
    @State private var portraitLayoutForced = false
    @State private var returnPortraitTask: Task<Void, Never>?
    /// 最近一次自救发生时的进度：顺播过它 20 秒
    /// 才清重连计数（见 PlaybackWatchdog）。
    @State private var recoveryPosition: Double = 0
    /// 外核上次上报的进度：同一位置重复上报不算
    /// 在播，不许撤掉缓冲层装正常。
    @State private var lastExternalReportPosition: Double = -1
    /// 竖屏页视频要让开状态栏（全屏则铺满整屏）。
    @State private var windowSafeTop: CGFloat = 0
    @State private var windowSafeBottom: CGFloat = 0
    /// 直播换台会重建 PlayerView；用序号防旧页消失时误恢复
    /// 底栏（新页出现会递增，旧页的延迟恢复自动作废）。
    @MainActor private static var appearanceSeq = 0
    @State private var player: AVPlayer?
    @AppStorage("playbackRate") private var rate: Double = 1.0
    @AppStorage("skipIntroSeconds") private var skipIntro: Double = 0
    @AppStorage("skipOutroSeconds") private var skipOutro: Double = 0
    @State private var outroTriggered = false
    @AppStorage("playbackKernel") private var kernel = "av"
    @AppStorage("mpvSuperResolution") private var superResolution = "standard"
    /// 画面四分类（放大/拉伸/自适应/原画），记住选择。
    @AppStorage(VideoAspectMode.storageKey)
    private var aspectModeRaw = VideoAspectMode.fit.rawValue
    private var aspectMode: VideoAspectMode {
        VideoAspectMode(rawValue: aspectModeRaw) ?? .fit
    }
    /// 分辨率选择（自动/4K/2K/1080P/720P/480P/
    /// 360P），控件圆形一排里点开选，记住选择。
    @AppStorage(PlaybackResolution.storageKey)
    private var resolutionRaw = PlaybackResolution.auto.rawValue
    private var resolution: PlaybackResolution {
        PlaybackResolution.resolved(resolutionRaw)
    }
    /// 当前流真包含的 HLS 变体（异步解析 master
    /// playlist，失败为空）；菜单只列这些真档位。
    @State private var hlsVariants: [HLSVariant] = []
    /// 用户在菜单里选中的真变体：系统核按它的
    /// 真实尺寸/码率封顶，不按档位名猜上限。
    @State private var selectedVariant: HLSVariant?

    /// 胶囊/设置行显示的分辨率：当前实际播放
    /// 档位（如 720P），不是用户选的上限；实际
    /// 尺寸未知显示「自动」，绝不默认 2K/4K。
    private var currentResolutionLabel: String {
        let size = currentVideoSize
        return PlaybackResolution.actualLabel(
            width: size.map { Double($0.width) },
            height: size.map { Double($0.height) })
            ?? "自动"
    }
    /// 实际生效的画面模式：竖屏信息页是正常 16:9 空间，
    /// 不强制放大铺满、不裁切；四分类都按用户
    /// 选的走，竖横屏一致（2026-12-25 用户定版）。
    private var effectiveAspectMode: VideoAspectMode {
        aspectMode
    }
    /// 双指捏合放大倍数（1 = 原样，最高 3 倍），只放大画面
    /// 本身，控件/字幕不跟着放大；换集/切画面模式时复位。
    @State private var pinchScale: CGFloat = 1
    @State private var pinchBaseScale: CGFloat?
    @State private var timeObserver: Any?
    /// 播完通知观察者：重连/换核重建系统核时必须摘掉，
    /// 否则旧 item 播完还会误触发下一集、观察者越攒越多。
    @State private var endObserver: NSObjectProtocol?
    /// 缓冲层数据刷新节流：看门狗 0.25 秒一拍只做判定，
    /// 网速/已加载/耗时 0.75 秒才写界面，少抢主线程。
    @State private var lastBufferStatsAt = Date.distantPast
    @State private var lastTrafficSampleAt = Date.distantPast
    @State private var cues: [SubtitleCue] = []
    @State private var currentCue = ""
    /// 用助手翻译外挂字幕（字幕菜单里开关，记住选择）。
    @AppStorage("assistantSubtitleTranslate")
    private var subtitleTranslate = false
    @State private var translatedCues: [SubtitleCue] = []
    @State private var translatingSubtitles = false
    @State private var subtitleTranslateStatus = ""

    /// 实际显示的字幕：翻译完成且与原字幕对应时用译文，否则原文。
    private var effectiveCues: [SubtitleCue] {
        if subtitleTranslate, translatedCues.count == cues.count,
           !cues.isEmpty {
            return translatedCues
        }
        return cues
    }
    @State private var subtitleURL = ""
    @State private var showSubtitlePrompt = false
    @State private var danmaku: [DanmakuItem] = []
    @State private var nowSeconds: Double = 0
    @State private var danmakuURL = ""
    @State private var showDanmakuPrompt = false
    @AppStorage("companionMode") private var companion = true
    @AppStorage("companionWhisper") private var companionWhisper = true
    // 画质增强从设置移到播放控件「更多」里，边看边调；
    // 与设置共用同一批 key，改完下次播放生效（见 morePanelOverlay）。
    @AppStorage(AVPlaybackPreferences.hdrToneMappingKey)
    private var hdrToneMapping = "auto"
    @AppStorage(AVPlaybackPreferences.hdrEnhancementKey)
    private var hdrEnhancement = "auto"
    @AppStorage(AVPlaybackPreferences.preferredAudioLanguageKey)
    private var preferredAudioLanguage = "default"
    @AppStorage(AVPlaybackPreferences.sdrToHDRBetaKey)
    private var sdrToHDRBeta = false
    @AppStorage(AVPlaybackPreferences.hdrToSDRBetaKey)
    private var hdrToSDRBeta = false
    @AppStorage(AVPlaybackPreferences.frameInterpolationKey)
    private var frameInterpolation = false
    @AppStorage(AssistantIdentity.nameKey) private var assistantName = "Muse One"
    @ObservedObject private var presence = MusePresence.shared
    @ObservedObject private var commandCenter = PlayerCommandCenter.shared
    @State private var playbackToken: UUID?
    @State private var whisperText = ""
    @State private var lastWhisperAt = Date.distantPast
    @State private var whisperedEmotions: Set<String> = []
    @State private var vlcPlaying = false
    /// 缓冲等待动画（流光点阵，样式在设置 → 播放里选）：
    /// 刚进入还没出画面整屏黑底，播到一半卡住半透明压画面，
    /// 用户自己暂停时不显示。
    @AppStorage(BufferingAnimationStyle.storageKey)
    private var bufferingStyleRaw = BufferingAnimationStyle.default.rawValue
    @State private var isBuffering = false
    @State private var hasStartedPlayback = false
    @State private var userPaused = true
    @State private var bufferingSince = Date()
    @State private var bufferingElapsed: Double = 0
    /// 缓冲层数据：网速（三核网卡实测）+ 已加载量。
    @State private var bufferingStats = BufferingStats()
    /// 外核上报的缓冲数据（VLC 进度 / 强核缓存），
    /// 与网卡网速合并后进 bufferingStats。
    @State private var externalBufferStats = BufferingStats()
    @State private var trafficBaselineBytes: UInt64?
    @State private var trafficBaselineAt = Date()
    @State private var trafficSpeed: Double?
    /// 进入播放页以来网卡累计下载（外核「已加载」兜底）。
    @State private var sessionDownloadedBytes: Double = 0
    @State private var lastTrafficBytes: UInt64?
    /// 下载增长跟踪：已加载量还在涨就不换核/
    /// 换线（有资源在下，换了全丢）；只有停滞
    /// 才自救。mark 是上次确认增长时的累计量。
    @State private var downloadMarkBytes: Double = 0
    @State private var lastDownloadAdvanceAt = Date()
    /// 播放看门狗：记录进度最后一次真往前走的时刻，
    /// 首帧不来/进度冻住超时自动重连或换核（见 PlaybackWatchdog）。
    @State private var lastProgressPosition: Double = -1
    @State private var lastProgressAdvanceAt = Date()
    @State private var lastWatchdogTick = Date()
    /// 首帧硬截止（起播/换核/重连时记）：到点还没
    /// 真出画就走看门狗，不被进度抖报刷新。
    @State private var firstFrameDeadline: Date?
    @State private var lastKickAt = Date.distantPast
    @State private var showAudioTrackSheet = false
    @State private var companionSway = false
    @State private var durationSeconds: Double = 0
    // 初始没在播：缓冲时中心键露播放键，点下去是重试，
    // 不露暂停键误导点成用户暂停（看门狗会被关掉）。
    @State private var isPlaying = false
    @State private var showCompanionChat = false
    /// Transient "快进 10 秒" hint (tvOS remote / iOS double-tap).
    @State private var seekHint = ""
    @State private var showSubtitleSearch = false
    /// 音轨（AVPlayer audible media selection group）。
    @State private var audioGroup: AVMediaSelectionGroup?
    @State private var audioOptions: [AVMediaSelectionOption] = []
    @State private var selectedAudioName = ""
    // 2.0 智能选核/卡顿自救/下一集预热状态
    @State private var kernelOverride: String?
    @State private var showKernelInfo = false
    @State private var stallTimes: [Date] = []
    @State private var stallBanner = ""
    @State private var bitrateCapped = false
    /// 当前卡顿自救码率上限（0 不限）：分辨率菜单
    /// 重新应用时不能把深档上限冲回浅档。
    @State private var stallBitrateCap: Double = 0
    /// 起播低码率上限是否生效中：顺播过锚点 8 秒
    /// 后放开到用户档位（见 startupPeakBitRate）。
    @State private var startupBitrateCapActive = false
    /// 起播 ABR 阶梯当前档（1.6→4→10Mbps 逐级升，
    /// 见 FourKPlaybackPolicy）；走完阶梯才放开到
    /// 用户档位，不直跳 4K 又卡。
    @State private var startupStage = 0
    /// 当前流码率估计（bps）：选中的真变体带宽或
    /// accessLog indicatedBitrate，给缓冲字节封顶
    /// 与单档 4K 网速评估用；未知为 nil 不编造。
    @State private var currentBitrateBps: Double?
    /// 单档 4K 网速不够/蜂窝 4K 提醒各报一次，
    /// 换地址清零，不刷屏。
    @State private var warnedSingle4KURL: String?
    @State private var warnedCellular4KURL: String?
    @State private var startupAnchorSeconds: Double = 0
    /// 首次进页已把续播位置喂给外核/锚点：onAppear
    /// 重入（弹窗回来等）不再重置，免得锚点倒退。
    @State private var didInitialResumeSetup = false
    /// 用户已亲手点播放：点播进页等待手动起播的
    /// 闸门，点过一次后换线/换核照常自动续播。
    @State private var manualPlayStarted = false
    /// 进页那一刻的自动起播口径锁存：换源时父级
    /// 先把标记翻成明确点播，旧播放页不能跟着
    /// 突然起播旧源，等新页重建才认新口径。
    @State private var entryAutoPlay: Bool?
    private var awaitingManualPlay: Bool {
        !(entryAutoPlay ?? autoPlayOnEntry)
            && !manualPlayStarted
    }
    /// 起播代次：续播 seek 完成/兜底定时谁先到谁起播，
    /// 只起一次；换集/重连代次变了旧回调作废。
    @State private var startupBeginToken = 0
    @State private var startupBeganToken = 0
    @State private var startupSeekFinishedToken = 0
    @State private var nextPreloaded = false
    @State private var preloadedAsset: AVURLAsset?
    // 内核升级：失败自动换核/断线重连/卡顿分级/双核轨道
    @State private var recoveryAttempt = 0
    @State private var triedKernels: Set<PlaybackKernelChoice> = []
    @State private var failureHandled = false
    /// failureHandled 挂上的时刻：换核回调没触发/
    /// 重连回调被代次作废时这个标记会一直挂着，
    /// 看门狗被永久堵死、准备画面无限停。挂满
    /// 20 秒还没出画面就自清，重新走自救。
    @State private var failureHandledAt: Date?
    /// 自救终态：重连/换核都试完仍播不了。终态下缓冲层
    /// 不再被重新点亮、失败提示常驻，点播放才重新自救；
    /// 不设这个状态，放弃后看门狗被 failureHandled 堵死，
    /// 缓冲层却被内核回调点亮，无限停在「继续连接」
    /// （2026-12-25 真机：庆余年第 4 集卡死）。
    @State private var recoveryExhausted = false
    /// 重连代次：换集/换地址后旧的重连回调作废，
    /// 不串到新一集上误重启。
    @State private var recoveryGeneration = 0
    /// AirPlay 外放已提示过：画面投到外部设备时本机
    /// 只剩占位图标，不明说就像卡死黑屏。
    @State private var externalPlaybackNotified = false
    @State private var resumePosition: Double = 0
    @State private var vlcRestartToken = 0
    @State private var vlcAudioTracks: [PlaybackTrackInfo] = []
    @State private var vlcSubtitleTracks: [PlaybackTrackInfo] = []
    @State private var vlcTrackCommand: VLCTrackCommand?
    @State private var vlcTrackSeq = 0
    @State private var stallLevel = 0
    @State private var lastStallAt: Date?
    @State private var vlcProgressTicks = 0
    @AppStorage("subtitleOffsetSeconds") private var subtitleOffset: Double = 0
    /// 内置字幕轨（AVPlayer legible media selection group）。
    @State private var legibleGroup: AVMediaSelectionGroup?
    @State private var legibleOptions: [AVMediaSelectionOption] = []
    @State private var selectedLegibleName = ""
    // tvOS 底部控制条：显示/自动隐藏 + 焦点落点
    @State private var showSubtitleSheet = false
    @State private var showMorePanel = false
    /// 设置面板里「跳过片头片尾」行展开滑杆。
    @State private var showSkipSettings = false
    // iOS 播放控件层：点按显隐、4 秒自动收、锁定防误触、
    // 拖进度条时暂停自动收起。
    @State private var showControls = true
    @State private var controlsLocked = false
    @State private var controlsHideTask: Task<Void, Never>?
    /// 透明横滑选集条（进度条上方，A 款定版）：
    /// 点底部「选集」打开/收起，下滑或点画面也收。
    @State private var showEpisodePanel = false
    @State private var episodePanelSource: String?
    @State private var episodePanelReversed = false
    /// 选集条中间那集（打开时 = 当前播放集，
    /// 左右滑到哪集停在哪集，点中间播放）。
    @State private var episodeFocusIndex = 0
    @State private var episodeStripCenterID: Int?
    /// 历史/继续观看进来时影片可能没带选集（playURL 为空）：
    /// 点「剧集」时现拉详情补齐，不再点选集就返回。
    @State private var fetchedVodItem: VodItem?
    @State private var episodePanelLoading = false
    /// 入口没给换集回调（历史续播）时选中的集：就地解析播放，
    /// 不退出播放页返回详情。
    @State private var fallbackEpisode: Episode?
    /// 选集条每集剧照（TMDB 对号取，取不到用海报）。
    @State private var episodeArtwork: [Int: EpisodeArtwork] = [:]
    @AppStorage("tmdbKey") private var tmdbKey = ""
    /// 屏幕亮度（右半屏竖滑调节，与系统亮度同步）。
    @State private var screenBrightness: Double = 0.5
    /// 整机音量（左半屏竖滑调节，经隐藏设定器写入）。
    @State private var systemVolume: Double = 0.5
    /// 触摸调节进行中：左声音 / 右亮度 + 当前值，
    /// 中央小透明胶囊显示，松手 0.8 秒收起。
    @State private var touchAdjustKind: TouchAdjustLogic.Kind?
    @State private var touchAdjustValue: Double = 0
    @State private var touchAdjustStartValue: Double = 0
    @State private var touchAdjustHideTask: Task<Void, Never>?
    @State private var scrubValue: Double?
    /// 拖进度条时的略图预览（画面 + 时间，松手才 seek）。
    @StateObject private var scrubThumbnails =
        ScrubThumbnailProvider()
    @State private var isScrubbing = false
    @State private var lastScrubTouchAt = Date.distantPast
    @State private var lastTapAt = Date.distantPast
    @State private var controlsBeforeTap = true
    #if os(tvOS)
    @State private var showTVControls = true
    @State private var tvControlsHideTask: Task<Void, Never>?
    @FocusState private var tvFocus: TVPlayerFocus?
    #endif

    /// 2.0 智能选核：按格式/直播/协议自动选，并能说明为什么。
    private var kernelDecision: PlaybackKernelDecision {
        SmartKernel.decide(urlString: urlString,
                           preference: kernelOverride ?? kernel,
                           isLiveHint: isLive)
    }

    /// 非系统核（VLC / 强核 mpv）共用同一套控制面与轨道模型。
    private var useExternalKernel: Bool {
        kernelDecision.choice != .system
    }

    private var useStrongKernel: Bool {
        kernelDecision.choice == .strong
    }

    /// 当前是否竖屏播放页（iOS 点播）：入口允许、用户没点
    /// 全屏、且窗口当前真是竖向时，视频在上、信息在下；
    /// 设备转横向立刻切全屏画面，转回来再回信息页。
    private var effectivePortrait: Bool {
        #if os(iOS)
        // 方向锁定下点横屏再回竖屏：窗口已是竖向、
        // 用户明确要过竖屏信息页，就直接落信息页，
        // 不等状态同步（真机曾卡在竖屏全屏大黑边、
        // 回竖屏键还在，2026-12-27 截图）。
        if portraitInfoRequested,
           PortraitPlayerLogic.canReturnToPortraitInfo(
               isLive: isLive, hasVodItem: vodItem != nil),
           windowSize.width > 0,
           windowSize.height > windowSize.width {
            return true
        }
        if portraitLayoutForced {
            return portraitMode && portraitEligible
        }
        return portraitMode && PortraitPlayerLogic
            .shouldUsePortrait(
                startsInPortrait: startsInPortrait
                    || portraitInfoRequested,
                isLive: isLive, hasVodItem: vodItem != nil,
                windowWidth: Double(windowSize.width),
                windowHeight: Double(windowSize.height))
        #else
        return false
        #endif
    }

    /// 起播优先：还没出画面且等待没超过 6 秒时，
    /// 信息区评分/剧照/详情补拉先让路，不抢带宽；
    /// 出画立刻补，久等也补，不让信息区一直空着。
    private var secondaryLoadsDeferred: Bool {
        !hasStartedPlayback && bufferingElapsed < 6
    }

    /// 入口是否允许竖屏信息页（不看当前方向）。
    /// 点过「回竖屏」后同样允许，历史全屏进来也能回。
    private var portraitEligible: Bool {
        #if os(iOS)
        return PortraitPlayerLogic.shouldUsePortrait(
            startsInPortrait: startsInPortrait
                || portraitInfoRequested,
            isLive: isLive, hasVodItem: vodItem != nil)
        #else
        return false
        #endif
    }

    /// 横屏全屏右下进度条端的「回竖屏」键是否露：
    /// 点播有影片信息、当前不在竖屏信息页就露，
    /// 点了转竖并落回信息页（直播没有信息页不露）。
    private var canReturnToPortrait: Bool {
        #if os(iOS)
        return isFullscreen && !effectivePortrait
            && PortraitPlayerLogic.canReturnToPortraitInfo(
                isLive: isLive, hasVodItem: vodItem != nil)
        #else
        return false
        #endif
    }

    /// 控件还原参数：与已确认效果图同源量取，
    /// iPad 横屏用效果图尺寸，手机横屏收一档。
    private var controlsLayout: PlayerControlsFidelityLayout {
        PlayerControlsFidelityLayout(
            containerWidth: windowSize.width)
    }

    /// 窄窗口（手机竖屏全屏/转屏没转过来）：横屏全套
    /// 控件挤不下，收起时钟电量/信息小牌/下一集选集，
    /// 只留返回标题投屏画中画齿轮+倍速回竖屏，
    /// 不再挤成两行和竖条（2026-12-27 真机截图）。
    private var isNarrowWindow: Bool {
        windowSize.width > 0 && windowSize.width < 600
    }

    /// 选集用的影片：优先用现拉详情补齐的那份。
    private var episodeItem: VodItem? {
        fetchedVodItem ?? vodItem
    }

    /// 底部「选集」键是否常驻：只要是点播且有影片信息
    /// 就给，不再要求入口带换集回调或自带选集——历史/
    /// 继续观看进来时这两样常缺，旧条件把键藏掉、点
    /// 「选集」还直接返回（2026-12-24 真机反馈）。
    /// 点开透明横滑选集条，缺选集现拉详情补齐。
    /// 竖屏信息页下方已有选集，直播没有选集，都不走选集条。
    private var canSwipeEpisodes: Bool {
        #if os(iOS)
        return EpisodeStripLogic.shouldShowButton(
            isLive: isLive, hasVodItem: vodItem != nil,
            isPortraitInfo: effectivePortrait)
        #else
        return false
        #endif
    }

    var body: some View {
        GeometryReader { geo in
            playerBody
                .frame(width: geo.size.width,
                       height: geo.size.height)
                .position(x: geo.size.width / 2,
                          y: geo.size.height / 2)
                .onAppear {
                    windowSize = geo.size
                    windowSafeTop = geo.safeAreaInsets.top
                    windowSafeBottom = geo.safeAreaInsets.bottom
                    syncLayoutWithWindow(size: geo.size)
                }
                .onChange(of: geo.safeAreaInsets) { _, insets in
                    windowSafeTop = insets.top
                    windowSafeBottom = insets.bottom
                }
                .onChange(of: geo.size) { _, size in
                    windowSize = size
                    syncLayoutWithWindow(size: size)
                }
        }
        .ignoresSafeArea()
    }

    /// 自动横屏/竖屏（2026-12-25 用户要求）：手机转横
    /// 自动沉浸全屏、转回竖自动回信息页，不用点键；
    /// 亲手点过横屏键也一样，转回来就回信息页。
    /// 直播等无信息页入口不插手。只同步界面，
    /// 方向本身跟随设备（进页已放开方向限制）。
    private func syncLayoutWithWindow(size: CGSize) {
        #if os(iOS)
        let landscape = PortraitPlayerLogic.isWindowLandscape(
            width: Double(size.width),
            height: Double(size.height))
        // 历史/继续观看直接全屏进来（portraitEligible
        // 为假）时旧版直接 return：点横屏键强制横屏
        // 后再回竖屏，窗口竖了布局还停在全屏大黑边
        // （方向锁定下真机截图）。只要亲手点过横屏
        // 或回竖屏、窗口已回竖向，就落竖屏信息页。
        if !landscape, size.width > 0, isFullscreen,
           requestedLandscape || portraitInfoRequested
               || returnToPortraitPending,
           PortraitPlayerLogic.canReturnToPortraitInfo(
               isLive: isLive, hasVodItem: vodItem != nil) {
            isFullscreen = false
            portraitMode = true
            portraitInfoRequested = true
            requestedLandscape = false
            returnToPortraitPending = false
            portraitLayoutForced = false
            returnPortraitTask?.cancel()
            // 落回竖屏后放开方向限制恢复陀螺跟随，
            // 不然方向被锁死竖屏、再转横屏不转
            // （2026-12-27 真机）。
            PlayerOrientation.followDevice()
            pokeControls()
            return
        }
        guard portraitEligible else { return }
        guard let fullscreen = PortraitPlayerLogic
            .autoLayoutFullscreen(
                windowLandscape: landscape,
                isFullscreen: isFullscreen,
                returnToPortraitPending:
                    returnToPortraitPending)
        else { return }
        isFullscreen = fullscreen
        if fullscreen {
            portraitMode = false
            showAssistantBar = false
            assistantBarTask?.cancel()
            assistantInputFocused = false
        } else {
            portraitMode = true
            requestedLandscape = false
            // 点「回竖屏」后窗口转到竖向：落信息页，
            // 等待结束，之后转横仍自动全屏。
            returnToPortraitPending = false
            portraitLayoutForced = false
            returnPortraitTask?.cancel()
            // 同上：放开竖屏锁定，恢复陀螺跟随。
            PlayerOrientation.followDevice()
        }
        pokeControls()
        #endif
    }

    // 拆成三段分别 type-check：整条修饰链太长，
    // 编译器会在 playerBody 处超时（Release #17）。
    private var playerStage1: some View {
        Group {
            if effectivePortrait {
                portraitLayout
            } else {
                fullscreenLayout
            }
        }
        .onReceive(Timer.publish(every: 0.25, on: .main,
                                 in: .common).autoconnect()) { _ in
            refreshBufferingState()
        }
        #if os(iOS)
        .onReceive(NotificationCenter.default.publisher(
            for: UIDevice.orientationDidChangeNotification)) { _ in
            handleDeviceOrientation()
        }
        #endif
    }

    #if os(iOS)
    /// 跟随手机物理方向：方向锁定开着时系统不转屏，
    /// 但陀螺方向照样报；转横就请求横屏全屏、转回
    /// 竖就回竖屏信息页，和主流播放器一样不被锁定
    /// 卡住（2026-12-27 真机：锁屏下横竖不跟随）。
    private func handleDeviceOrientation() {
        guard PortraitPlayerLogic.canReturnToPortraitInfo(
            isLive: isLive, hasVodItem: vodItem != nil)
        else { return }
        switch UIDevice.current.orientation {
        case .landscapeLeft, .landscapeRight:
            guard !returnToPortraitPending else { return }
            if !isFullscreen {
                setFullscreen(true)
            } else if windowSize.height > windowSize.width,
                      windowSize.width > 0 {
                // 已是全屏但窗口还竖着（直达全屏进来）：
                // 把画面真转横。
                requestedLandscape = true
                PlayerOrientation.enterLandscape()
            }
        case .portrait:
            if isFullscreen,
               requestedLandscape || portraitInfoRequested
                   || startsInPortrait {
                setFullscreen(false)
            }
        default:
            break
        }
    }
    #endif

    private var fullscreenLayout: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            #if !os(iOS)
            .overlay(alignment: .topLeading) { kernelBadge }
            #endif
            .overlay { bufferingOverlay }
            .overlay(alignment: .top) { stallBannerView }
            #if os(tvOS)
            // 全屏沉浸：无导航栏，底部控制条浮在画面上，
            // 6 秒无操作自动收起只剩细进度线。
            .overlay(alignment: .bottom) { tvControlsOverlay }
            .ignoresSafeArea()
            .toolbar(.hidden, for: .navigationBar)
            #else
            .navigationTitle(title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            // 真全屏：画面铺满整屏（含刘海/底部安全区），
            // 状态栏与导航栏收起，底栏由 MuseApp 隐藏；
            // 顶部只留返回/标题/退出全屏浮层（见下）。
            .background(Color.black.ignoresSafeArea())
            .ignoresSafeArea()
            .statusBarHidden(isFullscreen)
            .toolbar(isFullscreen ? .hidden : .visible,
                     for: .navigationBar)
            // 顺序要紧：点按层（playerControlsOverlay）是整屏
            // DragGesture，必须在顶部浮层下面，否则返回/助手/
            // 退出全屏按钮的点按全被它吃掉、点了没反应。
            .overlay { playerControlsOverlay }
            .overlay(alignment: .top) { fullscreenTopBar }
            .animation(.easeInOut(duration: 0.25),
                       value: showControls)
            // 视频画面里不放助手（2026-12-24 用户要求两个都
            // 不要）：陪看形象只留 tvOS/Mac，iOS 助手在竖屏页
            // 缓存/收藏/换源那行，全屏走底部圆形键「…」里的助手。
            .overlay(alignment: .topLeading) { kernelBadge }
            #endif
            .toolbar { playerToolbar }
            #endif
    }

    // MARK: 竖屏播放页

    /// 竖屏页：上面正常 16:9 视频（顶部位置随视频高度
    /// 自适应、让开状态栏/灵动岛），下面滚动信息区
    /// （评分/缓存/换源/收藏/助手/简介/选集海报墙）；
    /// 视频画面里不放助手，助手在操作行点开底部输入框+话筒，
    /// 不用自动收回。
    @ViewBuilder
    private var portraitLayout: some View {
        #if os(iOS)
        VStack(spacing: 0) {
            portraitVideoBox
            ScrollView {
                if let vodItem {
                    PortraitPlayerInfo(
                        item: episodeItem ?? vodItem,
                        currentEpisode: episode,
                        isFavorite: store.isFavorite(vodItem),
                        assistantName: assistantName,
                        assistantMood:
                            companionEmotion.mood.rawValue,
                        assistantBarOpen: showAssistantBar,
                        secondaryLoadsDeferred:
                            secondaryLoadsDeferred,
                        onSelectEpisode: onSelectEpisode,
                        onSwitchSourceItem: onSwitchSourceItem,
                        onDownload: { downloadCurrent() },
                        onToggleFavorite: {
                            store.toggleFavorite(vodItem)
                        },
                        onAssistant: { toggleAssistantBar() })
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .task(id: secondaryLoadsDeferred) {
                // 历史/继续观看进来常没带介绍和选集，
                // 现拉详情补齐，下面信息区自动出全。
                // 起播没出画时先让带宽给出画。
                guard !secondaryLoadsDeferred else { return }
                await fetchEpisodeGroupsIfNeeded()
            }
        }
        // 顶部位置跟随 16:9 视频高度自适应：量到的 safeTop
        // 常为 0（全屏忽略安全区），只靠它会压状态栏/灵动岛。
        .padding(.top, CGFloat(PortraitPlayerLogic.topInset(
            safeTop: Double(windowSafeTop),
            width: Double(windowSize.width))))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .cinemaBackground()
        // 只忽略容器安全区（自己用上面的让位避状态栏），
        // 键盘安全区保留，输入条会被键盘顶起来不被盖住。
        .ignoresSafeArea(.container)
        .statusBarHidden(false)
        .toolbar(.hidden, for: .navigationBar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if showAssistantBar {
                portraitAssistantBar
                    .transition(.move(edge: .bottom)
                        .combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.86),
                   value: showAssistantBar)
        // 左边缘向右滑返回上一页，不用够返回键；与下方
        // 信息滚动、视频竖滑调节同时识别，只认边缘起手
        // 的横向大滑动（判定见 PortraitPlayerLogic）。
        .simultaneousGesture(
            DragGesture(minimumDistance: 24)
                .onEnded { value in
                    if PortraitPlayerLogic.shouldSwipeBack(
                        startX: Double(value.startLocation.x),
                        translationWidth:
                            Double(value.translation.width),
                        translationHeight:
                            Double(value.translation.height)) {
                        goBack()
                    }
                })
        .onChange(of: assistantVoice.transcript) { _, transcript in
            if assistantVoice.listening {
                assistantInput = transcript
            }
        }
        .onChange(of: assistantInput) { _, _ in
            scheduleAssistantBarRetract()
        }
        .onChange(of: assistantInputFocused) { _, _ in
            scheduleAssistantBarRetract()
        }
        #else
        fullscreenLayout
        #endif
    }

    #if os(iOS)
    private var portraitVideoBox: some View {
        ZStack {
            Color.black
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            bufferingOverlay
            playerControlsOverlay
            // 顶部只留左返回，不压标题、不放助手，
            // 片名在视频下方信息区。
            VStack {
                HStack(alignment: .top) {
                    Button { goBack() } label: {
                        // 返回键在视频左上、状态栏下方，半透明
                        // 圆底一眼能找到（以前裸箭头压在状态栏
                        // 时间上，2026-12-25 真机反馈）。
                        Image(systemName: "chevron.left")
                            .font(.headline.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(Color.black.opacity(0.38),
                                        in: Circle())
                            .overlay(Circle().strokeBorder(
                                Color.white.opacity(0.28),
                                lineWidth: 1))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.droplet)
                    .accessibilityLabel("返回")
                    Spacer()
                }
                Spacer()
            }
            .padding(.horizontal, 8)
            .padding(.top, 6)
            VStack {
                stallBannerView
                Spacer()
            }
            seekHintView
            VStack {
                Spacer()
                subtitleOverlay
            }
        }
        .frame(maxWidth: .infinity)
        // 正常 16:9 空间：高度 = 宽 × 9/16，随屏宽自适应，
        // 不加高、不裁切；下方信息区紧跟视频下沿。
        .frame(height: CGFloat(PortraitPlayerLogic
            .portraitVideoBoxHeight(
                windowWidth: Double(windowSize.width),
                windowHeight: Double(windowSize.height))))
        .clipped()
    }

    /// 底部输入条：输入框 + 话筒 + 发送；不用自动收回。
    private var portraitAssistantBar: some View {
        HStack(spacing: 10) {
            TextField(assistantVoice.listening
                      ? "正在听… \(assistantVoice.transcript)"
                      : "跟\(assistantName)说点什么…",
                      text: $assistantInput)
                .font(.body)
                .focused($assistantInputFocused)
                .submitLabel(.send)
                .onSubmit { submitAssistantInput() }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .liquidGlass(cornerRadius: 24, interactive: true,
                             strong: true)
            Button {
                assistantVoice.toggle { text in
                    handleAssistantText(text)
                }
                scheduleAssistantBarRetract()
            } label: {
                Image(systemName: assistantVoice.listening
                      ? "mic.fill" : "mic")
                    .font(.title2)
                    .foregroundStyle(assistantVoice.listening
                                     ? .red : Theme.amber)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.droplet)
            .accessibilityLabel(assistantVoice.listening
                                ? "说完了" : "语音输入")
            Button {
                submitAssistantInput()
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.title2)
                    .foregroundStyle(Theme.amber)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.droplet)
            .disabled(assistantInput
                .trimmingCharacters(in: .whitespaces).isEmpty)
            .accessibilityLabel("发送")
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, max(windowSafeBottom, 10))
        .background(.ultraThinMaterial)
    }

    private func toggleAssistantBar() {
        withAnimation(.spring(response: 0.35,
                              dampingFraction: 0.86)) {
            showAssistantBar.toggle()
        }
        if showAssistantBar {
            scheduleAssistantBarRetract()
        } else {
            assistantBarTask?.cancel()
            assistantInputFocused = false
        }
    }

    /// 不用自动收回：6 秒没打字/没听/框里没字就收；
    /// 正在用就再等一轮，不打断。
    private func scheduleAssistantBarRetract() {
        assistantBarTask?.cancel()
        guard showAssistantBar else { return }
        assistantBarTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled, showAssistantBar else { return }
            if PortraitPlayerLogic.assistantBarShouldRetract(
                isFocused: assistantInputFocused,
                isListening: assistantVoice.listening,
                input: assistantInput) {
                withAnimation(.easeInOut(duration: 0.3)) {
                    showAssistantBar = false
                }
            } else {
                scheduleAssistantBarRetract()
            }
        }
    }

    private func submitAssistantInput() {
        let text = assistantInput
        assistantInput = ""
        assistantInputFocused = false
        handleAssistantText(text)
    }

    /// 底部输入条的快速指令就地执行（暂停/继续/上下集/快进），
    /// 其余问题打开助手页自动发送，视频在后面继续播。
    private func handleAssistantText(_ raw: String) {
        let text = raw.trimmingCharacters(
            in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if text.contains("暂停") {
            if isPlaying { togglePlayPause() }
            showPlayerToast("已暂停")
        } else if text.contains("继续") || text.contains("播放") {
            if !isPlaying { togglePlayPause() }
            showPlayerToast("继续播放")
        } else if text.contains("下一集") {
            onEnded?()
            showPlayerToast("下一集")
        } else if text.contains("上一集") {
            onPrevious?()
            showPlayerToast("上一集")
        } else if text.contains("快进") {
            seekRelative(30)
        } else if text.contains("快退")
                    || text.contains("退回") {
            seekRelative(-30)
        } else {
            assistantPrompt = text
            showCompanionChat = true
        }
        withAnimation(.easeInOut(duration: 0.3)) {
            showAssistantBar = false
        }
        assistantBarTask?.cancel()
    }
    #endif

    private var playerStage2: some View {
        playerStage1
            // 「更多」原地玻璃浮层：压在画面上滑入，不跳转、
            // 不弹 sheet，视频继续播（用户 2026-12-23）。
            // 必须排在控件层之后，否则点按层会吃掉浮层点按。
            .overlay { morePanelOverlay }
            // 内核选择是右侧小透明浮卡，不再弹 sheet：
            // 横屏 sheet 会撑满整屏把视频全遮住（真机反馈）。
            .overlay { kernelPanelOverlay }
            .animation(.spring(response: 0.32,
                               dampingFraction: 0.86),
                       value: showKernelInfo)
            .alert("加载弹幕", isPresented: $showDanmakuPrompt) {
                TextField("弹幕地址（XML / JSON）", text: $danmakuURL)
                Button("加载") { Task { await loadDanmaku() } }
                Button("取消", role: .cancel) {}
            }
            .alert("加载字幕", isPresented: $showSubtitlePrompt) {
                TextField("字幕地址（.srt / .vtt）", text: $subtitleURL)
                Button("加载") { Task { await loadSubtitles() } }
                Button("取消", role: .cancel) {}
            }
            .sheet(isPresented: $showSubtitleSearch) {
                SubtitleSearchView(initialQuery: title) { picked in
                    cues = picked
                    translatedCues = []
                    if subtitleTranslate { translateSubtitles() }
                }
                .blurredMenuBackground()
            }
            .sheet(isPresented: $showCompanionChat) {
                AIChatView(initialPrompt: assistantPrompt)
                    .environmentObject(store)
                    .blurredMenuBackground()
                    .onDisappear { assistantPrompt = nil }
            }
            .sheet(isPresented: $showAudioTrackSheet) {
                audioTrackSheet.playbackGlassSheet()
            }
            .sheet(isPresented: $showSubtitleSheet) {
                subtitleSheet.playbackGlassSheet()
            }
            // 入口没给换集回调时的兜底：选集条点哪集，
            // 全屏跳转播放哪集，绝不弹小界面盖在旧集上
            // （真机反馈：点剧集出现小界面、不是跳转播放）。
            // 正常入口（详情/继续观看/历史）都走
            // ResolvePlayView 原地换集，不经过这里。
            .modifier(EpisodeFallbackPresentation(
                episode: $fallbackEpisode, item: episodeItem))
    }

    private var playerBody: some View {
        playerStage2
            .onReceive(Timer.publish(every: 1, on: .main, in: .common)
                .autoconnect()) { _ in
                // 外核 isPlaying 看真实状态：还没出画面或
                // 正在缓冲时不算在播，按钮露播放键，
                // 点下去走恢复/重启，不会误当暂停。
                let playingNow = useExternalKernel
                    ? (vlcPlaying && hasStartedPlayback && !isBuffering)
                    : (player?.rate ?? 0) > 0
                if playingNow != isPlaying {
                    isPlaying = playingNow
                    syncPresence()
                }
                if !useExternalKernel,
                   let item = player?.currentItem,
                   item.status == .failed {
                    handleFailure(PlaybackFailureClassifier
                        .kind(error: item.error))
                }
                if bitrateCapped,
                   StallEscalation.shouldRestoreBitrate(
                       lastStall: lastStallAt) {
                    bitrateCapped = false
                    stallBitrateCap = 0
                    stallLevel = 0
                    // 顺了恢复：撤等待缓冲与大预缓冲，
                    // 自救降档撤掉，用户分辨率档位保留。
                    player?.automaticallyWaitsToMinimizeStalling =
                        false
                    player?.currentItem?
                        .preferredForwardBufferDuration =
                        FourKPlaybackPolicy
                        .forwardBufferSeconds(
                            baseSeconds: PlaybackBufferPolicy
                                .policy(isLive: isLive,
                                        stallLevel: 0)
                                .forwardBufferSeconds,
                            bitrateBps: currentBitrateBps,
                            hasStartedPlayback:
                                hasStartedPlayback)
                    applyResolutionToSystemItem(
                        player?.currentItem)
                }
            }
            .onChange(of: commandCenter.last) { _, envelope in
                if let envelope { execute(envelope.command) }
            }
            .onChange(of: urlString) { oldURL, newURL in
                // 同页换源/换线：身份不变只换地址，系统核
                // 必须拆旧起新并从当前进度续播；只清状态
                // 不重启会让旧流占着播放器、新地址不起播。
                // 外核视图自己认地址变化，这里只管系统核。
                if PlaybackRestartLogic.shouldRestart(
                    oldURL: oldURL, newURL: newURL,
                    oldHeaders: headers, newHeaders: headers) {
                    resumePosition = isLive ? 0 : nowSeconds
                    startupAnchorSeconds = resumePosition
                    lastExternalReportPosition = -1
                    if !useExternalKernel {
                        teardownSystemPlayer()
                    }
                }
                hasStartedPlayback = false
                userPaused = awaitingManualPlay
                // 换集/换线/直播换台：上一条的自救状态
                // （已处理标记/终态/试过的核）全部清零，
                // 否则新地址卡住时看门狗被旧状态堵死。
                resetRecoveryState()
                kernelOverride = nil
                stallTimes = []
                stallLevel = 0
                bitrateCapped = false
                stallBitrateCap = 0
                startupStage = 0
                currentBitrateBps = nil
                warnedSingle4KURL = nil
                warnedCellular4KURL = nil
                resetWatchdogTimers()
                setBuffering(!awaitingManualPlay)
                pinchScale = 1
                pinchBaseScale = nil
                // 换核判定若同时变化会走下面的 onChange；
                // 同核换地址靠这里把新地址真正起起来。
                if !awaitingManualPlay,
                   !useExternalKernel, player == nil {
                    start()
                }
            }
            .onChange(of: headers) { oldHeaders, newHeaders in
                // 同地址换请求头（插件重解析出新 Referer）：
                // 旧资产没头会 403，同样拆旧起新续播。
                guard PlaybackRestartLogic.shouldRestart(
                    oldURL: urlString, newURL: urlString,
                    oldHeaders: oldHeaders,
                    newHeaders: newHeaders),
                      !awaitingManualPlay,
                      !useExternalKernel, player != nil
                else { return }
                resumePosition = isLive ? 0 : nowSeconds
                teardownSystemPlayer()
                hasStartedPlayback = false
                resetWatchdogTimers()
                setBuffering(true)
                start()
            }
            // 分辨率菜单的真档位：异步解析 master
            // playlist，换地址自动重拉，不阻塞播放。
            .task(id: "\(urlString)|\(hasStartedPlayback)") {
                // 出画后再拉分辨率清单，不抢首帧。
                guard hasStartedPlayback else { return }
                await loadHLSVariants()
            }
            .onChange(of: kernelDecision.choice) { _, choice in
                // 换核（手动/自动/卡顿自救）：停旧核、起新核，
                // 从刚才的进度接着播，不从头来。新核重新等首帧，
                // 看门狗计时从零开始，不能沿用旧核的等待时长。
                resumePosition = nowSeconds
                startupAnchorSeconds = nowSeconds
                lastExternalReportPosition = -1
                failureHandled = false
                // 手动/自动换核都解除自救终态与常驻提示；
                // triedKernels/重连计数保留，换核链不断。
                recoveryExhausted = false
                withAnimation { stallBanner = "" }
                hasStartedPlayback = false
                isScrubbing = false
                externalBufferStats = BufferingStats()
                resetWatchdogTimers()
                setBuffering(!awaitingManualPlay)
                vlcAudioTracks = []
                vlcSubtitleTracks = []
                if choice != .system {
                    teardownSystemPlayer()
                } else if !awaitingManualPlay {
                    start()
                }
                syncPresence()
            }
            #if os(iOS) || os(tvOS)
            .onReceive(NotificationCenter.default.publisher(
                for: AVAudioSession.routeChangeNotification)) { note in
                // 戴上/摘下耳机时把播放路由交回系统选，
                // 免得声音还钉在扬声器（或反过来）。
                let reason = (note.userInfo?[
                    AVAudioSessionRouteChangeReasonKey] as? UInt)
                    .flatMap(AVAudioSession.RouteChangeReason.init)
                if reason == .newDeviceAvailable
                    || reason == .oldDeviceUnavailable {
                    AudioRoute.activatePlayback()
                }
            }
            #endif
            .onReceive(NotificationCenter.default.publisher(
                for: .AVPlayerItemPlaybackStalled)) { note in
                // 只认当前 item：预告等别的播放器卡顿
                // 不能误触发正片自救降档。
                guard !useExternalKernel,
                      let item = note.object as? AVPlayerItem,
                      item === player?.currentItem else { return }
                handleStall()
            }
            .onReceive(NotificationCenter.default.publisher(
                for: .AVPlayerItemFailedToPlayToEndTime)) { note in
                guard !useExternalKernel,
                      let item = note.object as? AVPlayerItem,
                      item === player?.currentItem else { return }
                let error = note.userInfo?[
                    AVPlayerItemFailedToPlayToEndTimeErrorKey]
                    as? Error
                handleFailure(PlaybackFailureClassifier
                    .kind(error: error ?? item.error))
            }
            .onChange(of: companionEmotion) { _, emotion in
                maybeWhisper(emotion)
                syncPresence()
            }
            .onAppear {
                #if os(iOS)
                // 方向跟随设备：只放开旧版本可能留下的方向
                // 限制，不请求横屏也不请求竖屏。竖着拿进
                // 竖屏信息页/竖屏全屏，横着拿进横屏全屏。
                Self.appearanceSeq += 1
                UserDefaults.standard.set(
                    true, forKey: "musePlayerActive")
                UIDevice.current
                    .beginGeneratingDeviceOrientationNotifications()
                PlayerOrientation.followDevice()
                if portraitEligible {
                    portraitMode = true
                    isFullscreen = PortraitPlayerLogic
                        .isWindowLandscape(
                            width: Double(windowSize.width),
                            height: Double(windowSize.height))
                }
                #endif
                // 三核统一设播放音频类别：VLC/强核此前没设，
                // 会继承唤醒监听的扬声器路由，戴耳机也外放。
                AudioRoute.activatePlayback()
                playbackToken = presence.beginPlayback()
                #if os(iOS)
                screenBrightness =
                    Double(UIScreen.main.brightness)
                systemVolume = Double(
                    AVAudioSession.sharedInstance().outputVolume)
                pokeControls()
                #endif
                #if os(tvOS)
                pokeTVControls()
                #endif
                if !didInitialResumeSetup {
                    didInitialResumeSetup = true
                    // 外核起播位置只认 resumePosition，
                    // 首次进页把存的续播进度喂进去，
                    // VLC/强核不再从头播；锚点同步，
                    // 真出画判定才有基准。系统核 start()
                    // 里还会按同一进度定位，不冲突。
                    if resumePosition <= 5, !isLive,
                       let episode {
                        let saved = store.savedPosition(
                            itemTitle: vodItem?.title ?? title,
                            episode: episode)
                        if saved > 5 {
                            resumePosition = saved
                        }
                    }
                    startupAnchorSeconds = resumePosition
                }
                if entryAutoPlay == nil {
                    entryAutoPlay = autoPlayOnEntry
                }
                resetWatchdogTimers()
                if awaitingManualPlay {
                    // 等点播放：不建系统核、不渲染外核、
                    // 不报缓冲，画面停海报+播放键。
                    userPaused = true
                    vlcPlaying = false
                    isPlaying = false
                    setBuffering(false)
                } else {
                    userPaused = false
                    vlcPlaying = true
                    setBuffering(true)
                    start()
                }
                syncPresence()
                maybeWhisper(companionEmotion, force: true)
            }
            .onDisappear {
                #if os(iOS)
                // 退出播放恢复底栏；点横屏进来的把方向
                // 还回竖屏，不把主界面留在横屏；没点过
                // 横屏就继续跟随设备。延迟一拍，直播换台
                // 重建新页时旧页不误恢复（序号变了作废）。
                let seq = Self.appearanceSeq
                let wasLandscape = requestedLandscape
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(400))
                    guard Self.appearanceSeq == seq else { return }
                    UserDefaults.standard.set(
                        false, forKey: "musePlayerActive")
                    if wasLandscape {
                        PlayerOrientation.returnToPortrait()
                    } else {
                        PlayerOrientation.followDevice()
                    }
                }
                #endif
                stop()
                if let playbackToken {
                    presence.playbackEnded(token: playbackToken)
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        if awaitingManualPlay {
            manualPlayPoster
        } else if useExternalKernel {
            externalContent
        } else if let player {
            avContent(player)
        } else {
            loadingView
        }
    }

    /// 等点播放的画面：本片海报打底压暗，中间
    /// 播放键在控件层；不建任何播放器、不下流。
    private var manualPlayPoster: some View {
        ZStack {
            Color.black
            if let pic = vodItem?.pic, !pic.isEmpty,
               let url = URL(string: pic) {
                CachedPosterImage(url: url, maxPixel: 900) {
                    image in
                    image.resizable().scaledToFill()
                } placeholder: { Color.black }
                .frame(maxWidth: .infinity,
                       maxHeight: .infinity)
                .clipped()
                .opacity(0.55)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    @ViewBuilder
    private var externalContent: some View {
        #if os(iOS) || os(tvOS)
        Group {
            if useStrongKernel {
                MPVPlayerView(
                    urlString: urlString, headers: effectiveHeaders,
                    rate: rate,
                    preferredAudioLanguage:
                        AVPlaybackPreferences.preferredAudioLanguage,
                    isLive: isLive,
                    stallLevel: stallLevel,
                    superResolution: superResolution,
                    resolution: resolution,
                    aspectMode: effectiveAspectMode,
                    startPositionSeconds: resumePosition,
                    restartToken: vlcRestartToken,
                    onEnded: onEnded,
                    onError: { handleFailure(.unknown) },
                    onStall: { handleStall() },
                    onBuffering: { buffering in
                        // 自救终态不许外核回调重新点亮缓冲层。
                        if !buffering || PlaybackWatchdog
                            .bufferingOverlayAllowed(
                                recoveryExhausted:
                                    recoveryExhausted) {
                            setBuffering(buffering)
                        }
                    },
                    onBufferStats: {
                        externalBufferStats =
                            externalBufferStats.merging($0)
                    },
                    onTime: { position, duration in
                        handleVLCTime(position: position,
                                      duration: duration)
                    },
                    onTracks: { audio, subtitles in
                        vlcAudioTracks = audio
                        vlcSubtitleTracks = subtitles
                    },
                    command: commandCenter.last,
                    trackCommand: vlcTrackCommand)
            } else {
                VLCPlayerView(
                urlString: urlString, headers: effectiveHeaders,
                rate: rate,
                preferredAudioLanguage:
                    AVPlaybackPreferences.preferredAudioLanguage,
                isLive: isLive,
                stallLevel: stallLevel,
                resolution: resolution,
                aspectMode: effectiveAspectMode,
                startPositionSeconds: resumePosition,
                restartToken: vlcRestartToken,
                onEnded: onEnded,
                onError: { handleFailure(.unknown) },
                onStall: { handleStall() },
                onBuffering: { buffering in
                        // 自救终态不许外核回调重新点亮缓冲层。
                        if !buffering || PlaybackWatchdog
                            .bufferingOverlayAllowed(
                                recoveryExhausted:
                                    recoveryExhausted) {
                            setBuffering(buffering)
                        }
                    },
                onBufferStats: {
                        externalBufferStats =
                            externalBufferStats.merging($0)
                    },
                onTime: { position, duration in
                    handleVLCTime(position: position, duration: duration)
                },
                onTracks: { audio, subtitles in
                    vlcAudioTracks = audio
                    vlcSubtitleTracks = subtitles
                },
                command: commandCenter.last,
                trackCommand: vlcTrackCommand)
            }
        }
        .scaleEffect(pinchScale)
        .clipped()
        .overlay {
            if !danmaku.isEmpty {
                DanmakuOverlay(items: danmaku, now: nowSeconds)
            }
        }
        .overlay(alignment: .bottom) { subtitleOverlay }
        #if !os(iOS)
        .overlay(alignment: .bottomTrailing) { companionOverlay }
        #endif
        .overlay { seekHintView }
        #if os(tvOS)
        // 外部核（VLC/强核）同样支持遥控与底部控制条：
        // 方向键逻辑与系统核共用 handleTVMove。
        .focusable()
        .focused($tvFocus, equals: .video)
        .onMoveCommand { direction in handleTVMove(direction) }
        .onPlayPauseCommand { togglePlayPauseTV() }
        #endif
        #else
        // Mac 未链接外核：不干等提示页，先问父级
        // 自动换一条能播的线路，换不了才停下明说。
        EmptyHint(title: "此格式 AVPlayer 播不了",
                  message: "正在自动换一条能播的线路…")
            .onAppear {
                giveUpRecovery(
                    message: "此格式 AVPlayer 播不了 · 换一条 HLS / MP4 线路试试")
            }
        #endif
    }

    private func avContent(_ player: AVPlayer) -> some View {
        Group {
            #if os(iOS) || os(tvOS)
            PiPPlayerView(player: player, aspectMode: effectiveAspectMode)
            #else
            VideoPlayer(player: player)
            #endif
        }
        .scaleEffect(pinchScale)
        .clipped()
        .overlay {
            if !danmaku.isEmpty {
                DanmakuOverlay(items: danmaku, now: nowSeconds)
            }
        }
        #if !os(iOS)
        .overlay(alignment: .bottomTrailing) { companionOverlay }
        #endif
        .overlay(alignment: .leading) { edgeSeekOverlay(seconds: -10) }
        .overlay(alignment: .trailing) { edgeSeekOverlay(seconds: 10) }
        .overlay(alignment: .bottom) { subtitleOverlay }
        .overlay { seekHintView }
        #if os(tvOS)
        // Siri Remote：左右快退/快进、下键进底部控制条、
        // 上键收起、播放暂停键切换（见 handleTVMove）。
        .focusable()
        .focused($tvFocus, equals: .video)
        .onMoveCommand { direction in handleTVMove(direction) }
        .onPlayPauseCommand { togglePlayPauseTV() }
        #endif
    }

    /// 陪看情绪与助手页共享同一套（AssistantBrain）：随剧情阶段
    /// 兴奋/开心/紧张/感动/不舍，暂停时等你，深夜关心模式。
    /// 画面上只留 Muse 本人：没有状态栏、没有大卡片。
    private var companionEmotion: MuseEmotion {
        let progress = durationSeconds > 0
            ? nowSeconds / durationSeconds : 0
        return MuseEmotion.companion(
            progress: progress, isPlaying: isPlaying,
            hour: Calendar.current.component(.hour, from: Date()))
    }

    private var companionGlow: Color {
        switch companionEmotion {
        case .excited, .proud: return Theme.amber
        case .happy: return .pink
        case .tense: return .purple
        case .moved: return .cyan
        case .reluctant: return .orange
        case .sleepy: return .indigo
        case .calm, .waiting: return Theme.amber.opacity(0.6)
        }
    }

    private var companionTilt: Double {
        switch companionEmotion {
        case .excited: return 7
        case .happy, .proud: return 5
        case .tense: return 2.5
        case .moved: return 3
        case .reluctant: return 4
        case .calm, .waiting, .sleepy: return 2
        }
    }

    #if os(iOS)
    /// 全屏顶部浮层（照参考视频）：左返回圆钮 + 标题，
    /// 右边时钟电量胶囊 + 投屏 + 画中画 + 齿轮设置，
    /// 其余功能全收进齿轮面板，顶部不再堆键。
    @ViewBuilder
    private var fullscreenTopBar: some View {
        if isFullscreen && showControls && !controlsLocked {
            HStack(spacing: controlsLayout.topSpacing) {
                // 直播的返回由 LivePlayerView 常显在最上层，
                // 这里不重复放，免得两个键叠在一起。
                if !isLive {
                    Button { goBack() } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: controlsLayout.isLarge ? 22 : 18,
                                          weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: controlsLayout.topButton,
                                       height: controlsLayout.topButton)
                            .background(Color.black.opacity(controlsLayout.fillOpacity),
                                        in: Circle())
                            .overlay(Circle().strokeBorder(
                                Color.white.opacity(controlsLayout.borderOpacity),
                                lineWidth: 1))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.droplet)
                    .accessibilityLabel("返回")
                } else {
                    Color.clear.frame(width: controlsLayout.topButton,
                                       height: controlsLayout.topButton)
                }
                Text(title)
                    .font(.system(
                        size: controlsLayout.titleFontSize,
                        weight: .semibold))
                    .padding(.leading, controlsLayout.isLarge ? 8 : 2)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .shadow(color: .black.opacity(0.6), radius: 4)
                Spacer()
                if !isNarrowWindow {
                    PlayerDeviceStatusView(layout: controlsLayout)
                }
                AirPlayRoutePicker()
                    .frame(width: controlsLayout.isLarge ? 28 : 24,
                                   height: controlsLayout.isLarge ? 28 : 24)
                    .frame(width: controlsLayout.topButton,
                                       height: controlsLayout.topButton)
                    .background(Color.black.opacity(controlsLayout.fillOpacity),
                                in: Circle())
                    .overlay(Circle().strokeBorder(
                        Color.white.opacity(controlsLayout.borderOpacity), lineWidth: 1))
                    .accessibilityLabel("投屏 AirPlay")
                Button {
                    startPictureInPicture()
                    pokeControls()
                } label: {
                    Image(systemName: "pip.enter")
                        .font(.system(size: controlsLayout.isLarge ? 22 : 18,
                                          weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: controlsLayout.topButton,
                                       height: controlsLayout.topButton)
                        .background(Color.black.opacity(controlsLayout.fillOpacity),
                                    in: Circle())
                        .overlay(Circle().strokeBorder(
                            Color.white.opacity(controlsLayout.borderOpacity),
                            lineWidth: 1))
                        .contentShape(Circle())
                }
                .buttonStyle(.droplet)
                .accessibilityLabel("画中画")
                Button { openMorePanel() } label: {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: controlsLayout.isLarge ? 22 : 18,
                                          weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: controlsLayout.topButton,
                                       height: controlsLayout.topButton)
                        .background(Color.black.opacity(controlsLayout.fillOpacity),
                                    in: Circle())
                        .overlay(Circle().strokeBorder(
                            Color.white.opacity(controlsLayout.borderOpacity),
                            lineWidth: 1))
                        .contentShape(Circle())
                }
                .buttonStyle(.droplet)
                .accessibilityLabel("播放设置")
            }
            .padding(.horizontal, controlsLayout.edgeInset)
            .padding(.top, controlsLayout.topInset)
            .transition(.opacity)
        }
    }

    private func setFullscreen(_ fullscreen: Bool) {
        isFullscreen = fullscreen
        // 切换布局会重建外核视图并从当前进度续播，
        // 看门狗重新计时、缓冲层如实露出来带网速，
        // 不留一帧定格画面装卡死。
        resumePosition = nowSeconds
        resetWatchdogTimers()
        if useExternalKernel, !userPaused {
            setBuffering(true)
        }
        if fullscreen {
            // 点横屏/全屏 = 明确要横过来：收起竖屏信息
            // 页并真请求横屏，不再停在竖屏全屏留上下
            // 大黑边（2026-12-25 真机反馈）。
            portraitMode = false
            returnToPortraitPending = false
            portraitLayoutForced = false
            returnPortraitTask?.cancel()
            showAssistantBar = false
            assistantBarTask?.cancel()
            assistantInputFocused = false
            requestedLandscape = true
            PlayerOrientation.perform(
                PortraitPlayerLogic
                    .fullscreenOrientationAction(
                        entering: true,
                        returnToPortrait: false))
        } else {
            // 点「回竖屏」/退出全屏：点播有影片信息就
            // 请求竖屏并落回信息页（上面视频、下面
            // 介绍选集），历史直接全屏进来也一样，
            // 不只认 startsInPortrait 入口
            // （2026-12-25 用户要求）；直播等没有
            // 信息页的手机回竖屏、iPad 放开跟随设备。
            let backToPortrait = PortraitPlayerLogic
                .canReturnToPortraitInfo(
                    isLive: isLive,
                    hasVodItem: vodItem != nil)
            if backToPortrait {
                portraitMode = true
                portraitInfoRequested = true
                // 窗口还没转过来前不许自动横屏切回去；
                // 已经是竖向（竖屏全屏点回）直接落页。
                returnToPortraitPending = PortraitPlayerLogic
                    .isWindowLandscape(
                        width: Double(windowSize.width),
                        height: Double(windowSize.height))
                if returnToPortraitPending {
                    // 宽限内窗口没转过来（系统拒转屏/
                    // 方向锁定）就当前窗口落信息页，
                    // 不让回竖屏键像坏了一样没反应。
                    returnPortraitTask?.cancel()
                    let tappedAt = Date()
                    returnPortraitTask = Task { @MainActor in
                        try? await Task.sleep(for: .seconds(
                            PortraitPlayerLogic
                                .returnPortraitGraceSeconds))
                        guard !Task.isCancelled,
                              PortraitPlayerLogic
                                .shouldForcePortraitLayout(
                                    returnToPortraitPending:
                                        returnToPortraitPending,
                                    windowLandscape:
                                        PortraitPlayerLogic
                                            .isWindowLandscape(
                                                width: Double(
                                                    windowSize.width),
                                                height: Double(
                                                    windowSize.height)),
                                    elapsedSeconds: Date()
                                        .timeIntervalSince(tappedAt))
                        else { return }
                        portraitLayoutForced = true
                        pokeControls()
                    }
                }
            }
            requestedLandscape = false
            if backToPortrait, !returnToPortraitPending {
                // 窗口已经是竖向：直接放开跟随陀螺，
                // 别再请求竖屏把方向锁死。
                PlayerOrientation.followDevice()
            } else {
                PlayerOrientation.perform(
                    PortraitPlayerLogic
                        .fullscreenOrientationAction(
                            entering: false,
                            returnToPortrait: backToPortrait
                                || !PadLayout.isPad))
            }
        }
        onFullscreenChange?(fullscreen)
        pokeControls()
    }
    #endif

    /// 左上角小徽章：当前核 + 格式，点开看为什么这么选、可换核。
    /// 只留主字，不挡画面。
    @ViewBuilder
    private var kernelBadge: some View {
        #if os(iOS)
        // iOS 内核入口在右侧「音画」分类里，左上角不再挂徽章。
        EmptyView()
        #else
        kernelBadgeButton
        #endif
    }

    private var kernelBadgeButton: some View {
        Button { showKernelInfo = true } label: {
            HStack(spacing: 5) {
                Image(systemName: useStrongKernel ? "bolt.fill" : useExternalKernel ? "film.stack" : "play.rectangle")
                Text(kernelDecision.badgeText)
                    .font(.caption.bold())
                if nextPreloaded {
                    Image(systemName: "bolt.fill").font(.caption2)
                }
            }
            .font(.subheadline.weight(.bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 14).padding(.vertical, 9)
            .liquidGlassCapsule(strong: true, onDark: true)
            .overlay(Capsule().strokeBorder(Theme.amber.opacity(0.7),
                                            lineWidth: 1.2))
        }
        .buttonStyle(.droplet)
        .padding(.horizontal, 12)
        #if os(iOS)
        // 全屏时顶部有返回/标题浮层，徽章下移避开。
        .padding(.top, isFullscreen ? 60 : 12)
        #else
        .padding(.top, 12)
        #endif
        .accessibilityLabel("播放核：\(kernelDecision.explanation)，点开看说明")
    }

    /// 播放提示小牌（C · 极简）：半透明小牌 + 短句 +
    /// 底部绿色进度光，自动消失、不用点「知道了」。
    /// 提示牌只报自救状态（重连/换核/换线），
    /// 整牌不挡画面点按。
    @ViewBuilder
    private var stallBannerView: some View {
        if !stallBanner.isEmpty {
            VStack(spacing: 10) {
                PlaybackNoticeBanner(
                    message: stallBanner,
                    actionTitle: nil,
                    action: nil)
                // 自救耗尽干脆告知后给键：重试或
                // 返回换源，不停在常驻横幅装死。
                // 普通自救提示仍不挡画面点按。
                if recoveryExhausted {
                    HStack(spacing: 12) {
                        Button("重试") {
                            retryAfterFailure()
                        }
                        .buttonStyle(.borderedProminent)
                        Button(onBack != nil
                            ? "换一条线路" : "返回换源") {
                            goBack()
                        }
                        .buttonStyle(.bordered)
                        .tint(.white)
                    }
                }
            }
            .padding(.top, 52).padding(.horizontal)
            .allowsHitTesting(recoveryExhausted)
            .transition(.move(edge: .top)
                .combined(with: .opacity))
        }
    }

    /// 卡顿分级自救：降码率阶梯保流畅，反复卡给一键换核，
    /// 90 秒顺了自动恢复清晰度（见 StallEscalation）。
    private func handleStall() {
        // 自救终态：不再点亮缓冲层装作还在连接。
        if PlaybackWatchdog.bufferingOverlayAllowed(
            recoveryExhausted: recoveryExhausted) {
            setBuffering(true)
        }
        // 卡顿先在当前线路降档自救；真失败/看门狗超时
        // 走统一入口重连、换核，耗尽再自动换线。
        let now = Date()
        // 同一次卡顿连发通知只记一次，免得一次卡顿
        // 就误判反复卡顿、清晰度直接降到底。
        guard StallEscalation.shouldRecordStall(
            lastRecorded: stallTimes.last, now: now)
        else { return }
        stallTimes.append(now)
        stallTimes = stallTimes.filter {
            now.timeIntervalSince($0) <= 120
        }
        lastStallAt = now
        let plan = StallEscalation.plan(stallTimes: stallTimes,
                                        isLive: isLive, now: now)
        stallLevel = plan.level
        stallBitrateCap = plan.bitrateCap
        bitrateCapped = plan.bitrateCap > 0
        if !useExternalKernel {
            // 自救必须应用到正在播的这一核，不能只记
            // 个等级等下次起播：等够缓冲再播 + 加大
            // 预缓冲 + 降码率，三件当场生效保流畅。
            // 强核由 MPVPlayerView 收到 stallLevel 后
            // 在线加大 cache；VLC 缓存是起播选项，
            // 不为改缓存打断正在播的画面。
            // 出画前不许开 waits/加大预缓冲：慢网会
            // 永远等攒够、rate=0 停死，只降码率上限。
            player?.automaticallyWaitsToMinimizeStalling =
                plan.level > 0
                && PlaybackWatchdog.stallWaitsAllowed(
                    hasStartedPlayback: hasStartedPlayback)
            player?.currentItem?.preferredForwardBufferDuration =
                PlaybackWatchdog.stallForwardBufferSeconds(
                    isLive: isLive, stallLevel: plan.level,
                    hasStartedPlayback: hasStartedPlayback,
                    bitrateBps: currentBitrateBps)
            // 自救降档与用户分辨率档位取更低的那个，
            // 不把用户选的低档冲回高码率。
            applyResolutionToSystemItem(player?.currentItem)
        }
        if let message = plan.message {
            showBanner(message)
        }
    }

    private func showBanner(_ message: String,
                            persistent: Bool = false) {
        withAnimation { stallBanner = message }
        // 常驻提示（自救放弃）不自动消失，直到用户重试/
        // 换集/真播起来；普通提示看清一句短话就收起，
        // 且只清自己那条，不把后来常驻的那条提前清掉。
        guard !persistent else { return }
        DispatchQueue.main.asyncAfter(
            deadline: .now()
                + PlaybackNoticeBannerLayout.autoDismissSeconds) {
            if stallBanner == message {
                withAnimation { stallBanner = "" }
            }
        }
    }

    /// 清掉全部自救状态（换地址/用户点播放重试时）：
    /// 旧重连回调靠代次作废，不串集。
    private func resetRecoveryState() {
        failureHandled = false
        recoveryExhausted = false
        recoveryAttempt = 0
        recoveryPosition = 0
        triedKernels = []
        recoveryGeneration += 1
    }

    /// 播放失败统一入口：原地自救之外都走这里——
    /// 同核退避重连、自动换核，耗尽后问父级自动
    /// 换线，全部试完才停下明说（见 planner）。
    private func handleFailure(_ kind: PlaybackFailureKind) {
        guard PlaybackWatchdog.shouldAct(
            failureHandled: failureHandled,
            recoveryExhausted: recoveryExhausted,
            userPaused: false) else { return }
        failureHandled = true
        failureHandledAt = Date()
        recoveryPosition = nowSeconds
        let current = kernelDecision.choice
        // kernelOverride 是自动换核留下的当前核，不等于用户
        // 手动选核；自动模式必须继续按 auto 判定，否则换过
        // 一次核后后续失败会被误判成手动、换核链就断了。
        let action = KernelFallbackPlanner.nextAction(
            current: current,
            preference: kernel == "auto" ? "auto" : kernel,
            failure: kind,
            attempt: recoveryAttempt,
            isLive: isLive,
            otherKernelCanPlay: KernelFallbackPlanner
                .otherKernelCanPlay(
                    urlString: urlString, current: current,
                    tried: triedKernels),
            tried: triedKernels,
            hasStartedPlayback: hasStartedPlayback)
        switch action {
        case .reconnect(let delay, let message):
            resetWatchdogTimers()
            setBuffering(true)
            recoveryAttempt += 1
            resumePosition = nowSeconds
            showBanner(message)
            let generation = recoveryGeneration
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                // 期间换了集/地址：旧重连作废，不串集重启。
                guard generation == recoveryGeneration else {
                    return
                }
                failureHandled = false
                // 真重启这一刻重新计首帧超时，不拿退避
                // 等待的时间误判新一轮还没起播就超时。
                resetWatchdogTimers()
                setBuffering(true)
                if useExternalKernel {
                    vlcRestartToken += 1
                } else {
                    teardownSystemPlayer()
                    start()
                }
            }
        case .switchKernel(let to, let message):
            // override 映射回同核时换核回调不触发，
            // failureHandled 会一直挂着堵死看门狗
            // （VP9/直播协议救回 AV 被映射回 VLC）。
            // 先算映射后真落到哪一核：落回同核就
            // 收尾请手动换，落到别的核按真落点报。
            let decided = SmartKernel.decide(
                urlString: urlString,
                preference: to.preferenceValue,
                isLiveHint: isLive).choice
            if decided == current {
                failureHandled = false
                giveUpRecovery(message: message)
                return
            }
            resetWatchdogTimers()
            setBuffering(true)
            recoveryAttempt = 0
            triedKernels.insert(current)
            showBanner(decided == to
                ? message
                : "这条线不出画面 · 已换\(decided.rawValue)试试")
            kernelOverride = decided.preferenceValue
        case .giveUp(let message):
            // 本核自救耗尽：giveUpRecovery 先问父级
            // 自动换线，换不了才停下常驻提示。
            giveUpRecovery(message: message)
        }
    }

    /// 自救收尾：先问父级自动换线（点播同集其它
    /// 线路 / 直播其它线路），换成功就停掉本核、
    /// 报一句正在换线，不进常驻终态；父级也换不
    /// 了才进终态：撤缓冲层、提示常驻、真停播放器，
    /// 点播放键能重新自救。重连计数不归零：归零会让
    /// 下一次失败又从重连第一轮开始，无限假装连接。
    private func giveUpRecovery(message: String) {
        if onRecoveryExhausted?() == true {
            setBuffering(false, markStarted: false)
            failureHandled = false
            player?.pause()
            if useExternalKernel {
                PlayerCommandCenter.shared.send(.pause)
            }
            vlcPlaying = false
            isPlaying = false
            userPaused = false
            showBanner("这条线不行 · 正在自动换下一条…")
            return
        }
        setBuffering(false, markStarted: false)
        recoveryExhausted = true
        failureHandled = false
        player?.pause()
        if useExternalKernel {
            PlayerCommandCenter.shared.send(.pause)
        }
        vlcPlaying = false
        isPlaying = false
        userPaused = false
        showBanner(message, persistent: true)
    }

    /// 终态横幅「重试」：清自救状态真重启当前核
    /// （三平台共用，电视没有 iOS 的 togglePlayPause）。
    private func retryAfterFailure() {
        resetRecoveryState()
        withAnimation { stallBanner = "" }
        resumePosition = nowSeconds
        resetWatchdogTimers()
        setBuffering(true)
        if useExternalKernel {
            vlcRestartToken += 1
        } else {
            teardownSystemPlayer()
            start()
        }
        PlayerCommandCenter.shared.send(.resume)
        isPlaying = true
        vlcPlaying = true
        userPaused = false
    }

    /// VLC 进度回调：字幕/弹幕/陪看/续播与系统核同一套。
    private func handleVLCTime(position: Double, duration: Double) {
        // 外核进度真往前走才算在播、才撤缓冲层；同一
        // 位置重复上报是冻住了，不许撤层装正常，也
        // 不许只凭时长就标已出画面（2026-12-25 卡死）。
        // 换核后新核若还在从头下载，上报位置远在
        // 锚点之前：不拽回进度、不记存档，等它
        // seek 到锚点真播起来再认（1611 换核卡死）。
        if KernelSwitchLogic.isStaleExternalReport(
            position: position,
            anchorSeconds: startupAnchorSeconds,
            hasStartedPlayback: hasStartedPlayback) {
            if duration > 0 { durationSeconds = duration }
            return
        }
        let advancing = position
            > lastExternalReportPosition + 0.05
        lastExternalReportPosition = position
        // 续播 seek 跳到锚点本身不算出画：真往前
        // 播过锚点才标已出画，首帧看门狗不被误关。
        if advancing, PlaybackStartedLogic.isRealStart(
            position: position,
            anchorSeconds: startupAnchorSeconds) {
            setBuffering(false, markStarted: true)
        }
        nowSeconds = position
        if duration > 0 { durationSeconds = duration }
        if !cues.isEmpty {
            currentCue = SubtitleCueLookup.currentText(
                cues: effectiveCues, position: position,
                offsetSeconds: subtitleOffset)
        }
        maybePreloadNext(position: position, duration: duration)
        vlcProgressTicks += 1
        if vlcProgressTicks % 5 == 0, let vodItem, let episode {
            store.recordProgress(item: vodItem, episode: episode,
                                 position: position, duration: duration,
                                 headers: headers)
        }
        if skipOutro > 0, !outroTriggered, episode != nil,
           duration > skipOutro + 60,
           position >= duration - skipOutro {
            outroTriggered = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                onEnded?()
            }
        }
    }

    /// 下一集预热：片尾提前加载直链资产元数据，衔接更快。
    private func maybePreloadNext(position: Double, duration: Double) {
        guard !nextPreloaded,
              NextEpisodePreloader.shouldPreload(
                position: position, duration: duration,
                nextURLString: nextEpisodeURLString),
              let next = nextEpisodeURLString,
              let url = URL(string: next) else { return }
        // 仅 Wi-Fi 缓存开着且不在 Wi-Fi：先不预热下一集，
        // 也不标记已预热，连上 Wi-Fi 后还能补上。
        guard CacheSettings.canCacheNow else { return }
        // 当前集正在卡/已降档时不预热，不跟正片抢带宽；
        // 下一集若走 VLC/强核，预热系统资产也用不上。
        guard !isBuffering, stallLevel == 0,
              !SmartKernel.isKnownUnsupportedByAV(next)
        else { return }
        nextPreloaded = true
        // 带上插件请求头：没头的资产下一集可能 403，
        // 预热了也白预热。
        let asset = AVURLAsset(url: url, options: [
            "AVURLAssetHTTPHeaderFieldsKey": effectiveHeaders
        ])
        preloadedAsset = asset
        NextEpisodeAssetCache.shared.store(urlString: next, asset: asset)
        asset.loadValuesAsynchronously(
            forKeys: ["playable", "duration"]) {}
    }

    /// 把当前陪看状态同步给助手页/底栏（同一个 Muse）。
    private func syncPresence() {
        presence.companionUpdate(
            title: title, emotion: companionEmotion,
            isPlaying: isPlaying, visible: companion,
            kernel: kernelDecision.choice.rawValue)
    }

    /// 悄悄话：克制——只在开场/紧张/不舍/暂停/深夜这些节点，
    /// 每种情绪一场播放最多一次、间隔至少 45 秒，飘 4 秒就走。
    private func maybeWhisper(_ emotion: MuseEmotion, force: Bool = false) {
        guard companion, companionWhisper else { return }
        let milestones: Set<MuseEmotion> = [.excited, .tense,
                                            .reluctant, .waiting, .sleepy]
        guard milestones.contains(emotion) else { return }
        guard force || !whisperedEmotions.contains(emotion.rawValue)
        else { return }
        guard force || Date().timeIntervalSince(lastWhisperAt) > 45
        else { return }
        whisperedEmotions.insert(emotion.rawValue)
        lastWhisperAt = Date()
        let lines = emotion.whisperLines(title: title)
        whisperText = AssistantPhrases.pick(
            lines, seed: AssistantPhrases.daySeed + whisperedEmotions.count)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            withAnimation { whisperText = "" }
        }
    }

    /// 执行助手发来的播放指令（能真做的真做）。
    private func execute(_ command: PlayerCommand) {
        switch command {
        case .pause:
            player?.pause()
            vlcPlaying = false
            isPlaying = false
            userPaused = true
        case .resume:
            if awaitingManualPlay {
                beginManualPlay()
                syncPresence()
                return
            }
            player?.play()
            player?.rate = Float(rate)
            vlcPlaying = true
            isPlaying = true
            userPaused = false
        case .restart:
            if !useExternalKernel {
                player?.seek(to: .zero)
                seekHint = "回到开头"
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) {
                    seekHint = ""
                }
            }
        case .seek(let seconds):
            if !useExternalKernel { seek(by: seconds) }
            // VLC 内核由 VLCPlayerView 收到同一指令执行快进/快退。
        case .rate(let value):
            rate = value
            if isPlaying { player?.rate = Float(value) }
        case .mute(let muted):
            player?.isMuted = muted
        case .nextEpisode:
            onEnded?()
        case .previousEpisode:
            onPrevious?()
        case .openSubtitles:
            showSubtitleSearch = true
        case .openAudioTracks:
            showAudioTrackSheet = true
        }
        syncPresence()
    }

    /// 助手「换音轨」打开的音轨选择（系统内核真切换）。
    /// 透明水滴卡压在视频上，不用白色 List（iPad 真机反馈）。
    private var audioTrackSheet: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                PlaybackGlassHeader(title: "音轨") {
                    showAudioTrackSheet = false
                }
                if useExternalKernel {
                    if vlcAudioTracks.count < 2 {
                        PlaybackGlassCard {
                            Text(vlcAudioTracks.isEmpty
                                 ? "这个视频没有可切换的音轨（或还没加载出来）。"
                                 : "只有一条音轨：\(vlcAudioTracks[0].name)")
                                .font(.body)
                        }
                    } else {
                        ForEach(vlcAudioTracks) { track in
                            PlaybackGlassRow(
                                selected: track.isSelected) {
                                selectVLCTrack(track)
                                showAudioTrackSheet = false
                            } label: {
                                Text(track.name).font(.body)
                            }
                        }
                    }
                } else if audioOptions.count < 2 {
                    PlaybackGlassCard {
                        Text(audioOptions.isEmpty
                             ? "这个视频没有可切换的音轨。"
                             : "只有一条音轨：\(selectedAudioName)")
                            .font(.body)
                    }
                } else {
                    ForEach(audioOptions, id: \.displayName) { option in
                        PlaybackGlassRow(
                            selected: option.displayName
                                == selectedAudioName) {
                            selectAudio(option)
                            showAudioTrackSheet = false
                        } label: {
                            Text(option.displayName).font(.body)
                        }
                    }
                }
            }
            .padding(22)
        }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        #endif
    }

    /// 陪看画面只留 Muse 本人；悄悄话偶尔在他头顶飘一句就走。
    /// 退出后留一个小小的他，点一下叫回来。
    @ViewBuilder
    private var companionOverlay: some View {
        if companion {
            VStack(alignment: .trailing, spacing: 6) {
                if !whisperText.isEmpty {
                    Text(whisperText)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(.black.opacity(0.55), in: Capsule())
                        .overlay(Capsule().strokeBorder(
                            companionGlow.opacity(0.6)))
                        .transition(.opacity.combined(
                            with: .move(edge: .bottom)))
                }
                ZStack(alignment: .topTrailing) {
                    Button {
                        showCompanionChat = true
                    } label: {
                        AvatarVideoView(
                            fixedMood: companionEmotion.mood.rawValue)
                            .frame(width: 62, height: 62)
                            .clipShape(Circle())
                            .overlay(Circle().strokeBorder(
                                companionGlow.opacity(0.85), lineWidth: 2))
                            .shadow(color: companionGlow.opacity(0.75),
                                    radius: 14)
                            .rotationEffect(.degrees(companionSway
                                                     ? companionTilt
                                                     : -companionTilt))
                            .offset(y: companionSway ? -3 : 3)
                            .scaleEffect(companionEmotion == .tense
                                         ? 1.08 : 1.0)
                    }
                    .buttonStyle(.droplet)
                    .accessibilityLabel(
                        "\(assistantName) 陪看中，\(companionEmotion.label)，点开聊天")

                    Button {
                        withAnimation { companion = false }
                        whisperText = ""
                        syncPresence()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption2.bold())
                            .foregroundStyle(.white)
                            .frame(width: 20, height: 20)
                            .background(.black.opacity(0.65), in: Circle())
                            .overlay(Circle().strokeBorder(
                                Color.white.opacity(0.5)))
                    }
                    .buttonStyle(.droplet)
                    .offset(x: 6, y: -6)
                    .accessibilityLabel("退出陪看")
                }
            }
            .padding(14)
            #if os(tvOS)
            .padding(.bottom, 190)
            #elseif os(iOS)
            // 控件出现时陪看上移，避开底部圆形一排
            // 与右下剧集键，不和它们叠。
            .padding(.trailing, showControls && !controlsLocked ? 84 : 0)
            .padding(.bottom, showControls && !controlsLocked ? 92 : 0)
            #endif
            .transition(.scale.combined(with: .opacity))
            .onAppear {
                withAnimation(.easeInOut(duration: 1.4)
                    .repeatForever(autoreverses: true)) {
                    companionSway = true
                }
            }
        } else {
            // 叫回：角落小小的 Muse，半透明不挡画面。
            Button {
                withAnimation { companion = true }
                syncPresence()
                maybeWhisper(.excited, force: true)
            } label: {
                AvatarVideoView(fixedMood: MuseMood.idle.rawValue)
                    .frame(width: 34, height: 34)
                    .clipShape(Circle())
                    .overlay(Circle().strokeBorder(
                        Theme.amber.opacity(0.5)))
                    .opacity(0.55)
            }
            .buttonStyle(.droplet)
            .padding(14)
            .accessibilityLabel("叫\(assistantName)回来陪看")
        }
    }

    @ViewBuilder
    private func edgeSeekOverlay(seconds: Double) -> some View {
        #if os(iOS)
        Color.clear.frame(width: 70)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { seek(by: seconds) }
        #else
        EmptyView()
        #endif
    }

    @ViewBuilder
    private var subtitleOverlay: some View {
        if !currentCue.isEmpty {
            Text(currentCue)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16).padding(.vertical, 9)
                .background(.black.opacity(0.65),
                            in: RoundedRectangle(cornerRadius: 14))
                .padding(.horizontal, 16)
                #if os(tvOS)
                .padding(.bottom, 230)
                #elseif os(iOS)
                .padding(.bottom, showControls
                    ? (effectivePortrait ? 88 : 132) : 36)
                #else
                .padding(.bottom, 56)
                #endif
        }
    }

    private var loadingView: some View {
        // 等待呈现统一走流光点阵缓冲层（bufferingOverlay），
        // 这里只留黑底，避免两层动画叠在一起。
        Color.black.ignoresSafeArea()
    }

    /// 缓冲等待层：刚进入整屏黑底点阵，卡住时半透明；
    /// 画面准备好后整层淡出放大，视频透出来。
    @ViewBuilder
    private var bufferingOverlay: some View {
        if PlaybackBufferingLogic.shouldShow(
            isBuffering: isBuffering,
            hasStartedPlayback: hasStartedPlayback,
            userPaused: userPaused,
            recoveryExhausted: recoveryExhausted) {
            PlaybackBufferingOverlay(
                style: BufferingAnimationStyle.resolved(
                    bufferingStyleRaw),
                title: title,
                isInitial: PlaybackBufferingLogic.isInitial(
                    hasStartedPlayback: hasStartedPlayback),
                elapsedSeconds: bufferingElapsed,
                stats: bufferingStats,
                isCompact: effectivePortrait)
                .transition(.opacity.combined(
                    with: .scale(scale: 1.04)))
        }
    }

    /// markStarted 只许真实进度/画面尺寸就绪时传 true：
    /// 内核误报「不缓冲」不等于出了画面，误标已播
    /// 会让首帧看门狗与进度冻结看门狗两头落空。
    private func setBuffering(_ buffering: Bool,
                              markStarted: Bool = false) {
        // 状态没变不写 @State、不起动画：看门狗每
        // 0.25 秒都会报一次，旧版每次都触发整页重绘。
        guard PlaybackBufferingWriteLogic.shouldWrite(
            currentBuffering: isBuffering,
            nextBuffering: buffering,
            markStarted: markStarted,
            hasStartedPlayback: hasStartedPlayback)
        else { return }
        if buffering {
            if !isBuffering {
                bufferingSince = Date()
                bufferingElapsed = 0
            }
            withAnimation(.easeIn(duration: 0.18)) {
                isBuffering = true
            }
        } else {
            if markStarted { hasStartedPlayback = true }
            withAnimation(.easeOut(duration: 0.45)) {
                isBuffering = false
            }
            bufferingElapsed = 0
        }
    }

    /// 看门狗计时清零：换集/换核/重连后重新给足等待时间，
    /// 不能拿上一条线路的等待时长立刻判新线路超时。
    private func resetWatchdogTimers() {
        let now = Date()
        bufferingSince = now
        bufferingElapsed = 0
        lastProgressPosition = nowSeconds
        lastProgressAdvanceAt = now
        lastWatchdogTick = now
        downloadMarkBytes = sessionDownloadedBytes
        lastDownloadAdvanceAt = now
        // 首帧硬截止跟着每次起播/换核/重连重记；
        // 已出画不再需要。进度抖报不走这里，
        // 刷新不掉截止。
        firstFrameDeadline = hasStartedPlayback
            ? nil
            : now.addingTimeInterval(
                PlaybackWatchdog.firstFrameDeadlineSeconds(
                    isLive: isLive))
    }

    /// 定时器长时间没跑只挪时间戳，不清首帧死线：
    /// 主线程负载大时整表清零会让冻结计时永远到不了
    /// 阈值，越卡越不救。
    private func reanchorWatchdogTimers() {
        let now = Date()
        bufferingSince = now
        lastProgressPosition = nowSeconds
        lastProgressAdvanceAt = now
        lastWatchdogTick = now
        downloadMarkBytes = sessionDownloadedBytes
        lastDownloadAdvanceAt = now
    }

    /// 看门狗超时：没出画面先救回/换核，播到一半
    /// 冻住先原地自救，还不行走统一失败入口重连、
    /// 换核、自动换线。
    private func handleWatchdogTimeout() {
        guard PlaybackWatchdog.shouldAct(
            failureHandled: failureHandled,
            recoveryExhausted: recoveryExhausted,
            userPaused: userPaused) else { return }
        resetWatchdogTimers()
        if !hasStartedPlayback, !isLive,
           PlaybackWatchdog.isDeadLine(
               speedBytesPerSecond: trafficSpeed,
               loadedBytes: sessionDownloadedBytes) {
            // 线路几乎没数据（8KB/s 级）：换核救不了
            // 网络，直接收尾自动换下一条线；没线可
            // 换就停下明说点换源，不再三核轮一遍
            // 干等准备画面。
            giveUpRecovery(
                message: "这条线几乎没数据 · 点换源换一条试试")
            return
        }
        if !hasStartedPlayback, !isLive {
            let current = kernelDecision.choice
            if let next = KernelFallbackPlanner
                .noFrameRescueKernel(
                    current: current,
                    preference: kernel,
                    urlString: urlString,
                    tried: triedKernels) {
                // 映射回同核等于没换：不设已处理标记
                // 堵看门狗，落下去走统一失败入口收尾。
                let decided = SmartKernel.decide(
                    urlString: urlString,
                    preference: next.preferenceValue,
                    isLiveHint: isLive).choice
                if decided != current {
                    failureHandled = true
                    failureHandledAt = Date()
                    triedKernels.insert(current)
                    recoveryAttempt = 0
                    setBuffering(true)
                    showBanner(
                        "这条线不出画面 · 已换\(decided.rawValue)试试")
                    kernelOverride = decided.preferenceValue
                    return
                }
            }
            // 还不出画面：落到统一失败入口重连/换核，
            // 耗尽后自动换线。
        }
        if PlaybackWatchdog.shouldRecoverInPlace(
            hasStartedPlayback: hasStartedPlayback,
            isLive: isLive,
            recoveryAttempt: recoveryAttempt,
            isExternalKernel: useExternalKernel),
           let player {
            // 原地自救（网速不低还卡多是分片/选档
            // 卡住，不是断网）：降码率、等够缓冲、
            // 加大预缓冲、退 2 秒从已缓冲段续播。
            // 计数记一轮，下一轮还冻就重连、换核，
            // 不原地无限试。
            recoveryAttempt = 1
            recoveryPosition = nowSeconds
            stallLevel = max(stallLevel, 1)
            stallBitrateCap = PlaybackWatchdog
                .inPlaceBitrateCap
            bitrateCapped = true
            lastStallAt = Date()
            player.automaticallyWaitsToMinimizeStalling = true
            player.currentItem?
                .preferredForwardBufferDuration =
                PlaybackWatchdog.stallForwardBufferSeconds(
                    isLive: isLive, stallLevel: stallLevel,
                    hasStartedPlayback: hasStartedPlayback,
                    bitrateBps: currentBitrateBps)
            applyResolutionToSystemItem(player.currentItem)
            let target = max(0, nowSeconds
                - PlaybackWatchdog.inPlaceSeekBackSeconds)
            let tolerance = CMTime(seconds: 2,
                                   preferredTimescale: 600)
            player.seek(to: CMTime(seconds: target,
                                   preferredTimescale: 600),
                        toleranceBefore: tolerance,
                        toleranceAfter: tolerance)
            player.playImmediately(atRate: Float(rate))
            setBuffering(true)
            showBanner("网络有点慢 · 已自动降一档接着播")
            return
        }
        handleFailure(.network)
    }

    /// 网卡流量采样：每拍累加本次下载量；攒满约
    /// 0.75 秒算一次网速并平滑，数字不乱跳。
    /// 计数回绕/重置就重建基线，不显示假速度。
    private func sampleTraffic(now: Date) {
        // 网速本来就按 0.75 秒算，采样也降到同频，
        // 不每 0.25 秒读一遍网卡计数。
        guard now.timeIntervalSince(lastTrafficSampleAt) >= 0.7
        else { return }
        lastTrafficSampleAt = now
        guard let current = InterfaceTraffic.receivedBytes()
        else { return }
        if let last = lastTrafficBytes, current >= last {
            sessionDownloadedBytes += Double(current - last)
        }
        lastTrafficBytes = current
        guard let baseline = trafficBaselineBytes else {
            trafficBaselineBytes = current
            trafficBaselineAt = now
            return
        }
        if current < baseline {
            trafficBaselineBytes = current
            trafficBaselineAt = now
            trafficSpeed = nil
            return
        }
        if now.timeIntervalSince(trafficBaselineAt) >= 0.75 {
            if let speed = InterfaceTraffic.speed(
                previousBytes: baseline,
                previousAt: trafficBaselineAt,
                currentBytes: current, currentAt: now) {
                trafficSpeed = trafficSpeed.map {
                    $0 * 0.5 + speed * 0.5
                } ?? speed
            }
            trafficBaselineBytes = current
            trafficBaselineAt = now
        }
    }

    /// 每 0.25 秒核对一次缓冲状态：系统核看 AVPlayerItem，
    /// 外核状态由 onBuffering 回调维护；三核共用看门狗，
    /// 首帧不来/进度冻住超时自动自救，不无限缓冲。
    private func refreshBufferingState() {
        let now = Date()
        if awaitingManualPlay {
            // 没点播放不算缓冲/卡死：看门狗停表，
            // 只让信息区次要加载在几秒后放行。
            lastWatchdogTick = now
            lastProgressAdvanceAt = now
            if bufferingElapsed < 7 {
                bufferingElapsed += 0.25
            }
            return
        }
        // 定时器长时间没跑（切后台/页面被盖住）不算卡死，
        // 回来重新计时，避免一回前台就误判超时换核。
        if now.timeIntervalSince(lastWatchdogTick) > 5 {
            reanchorWatchdogTimers()
        }
        lastWatchdogTick = now
        sampleTraffic(now: now)
        // 已加载量涨够 16KB 算下载在推进：看门狗
        // 判定前先看它，涨着就不换核/换线。
        if sessionDownloadedBytes
            >= downloadMarkBytes + 16_384 {
            downloadMarkBytes = sessionDownloadedBytes
            lastDownloadAdvanceAt = now
        }
        // 判定每拍做，界面数据 0.75 秒才写一次。
        let statsDue = now.timeIntervalSince(
            lastBufferStatsAt) >= 0.75
        if statsDue { lastBufferStatsAt = now }
        // 外核：网卡网速 + 外核上报的进度/缓存 +
        // 本次播放累计下载，合并成缓冲层数据。
        if useExternalKernel, isBuffering, statsDue {
            var stats = externalBufferStats
            if stats.speedBytesPerSecond == nil {
                stats.speedBytesPerSecond = trafficSpeed
            }
            if stats.loadedBytes == nil,
               sessionDownloadedBytes > 0 {
                stats.loadedBytes = sessionDownloadedBytes
            }
            bufferingStats = stats
        }
        // 进度超过历史最高点才算真推进：冻住时位置
        // 来回抖报不刷新冻结计时，看门狗到点必自救。
        if PlaybackWatchdog.isRealAdvance(
            position: nowSeconds,
            highWaterMark: lastProgressPosition) {
            lastProgressPosition = nowSeconds
            lastProgressAdvanceAt = now
            // 顺播过恢复点 20 秒才清重连计数；只前进
            // 一两秒又冻住不清，免得无限同核重连、
            // 永远轮不到换核。
            if hasStartedPlayback,
               PlaybackWatchdog.shouldClearRecovery(
                   position: nowSeconds,
                   recoveryPosition: recoveryPosition) {
                recoveryAttempt = 0
                recoveryPosition = 0
            }
            // 起播 ABR 阶梯：顺播够 8 秒且前方缓冲
            // 攒够才升一档（1.6→4→10Mbps），不一次
            // 放开直跳 4K 又卡；走完阶梯才交回用户
            // 档位。升档时前方预缓冲按码率字节封顶。
            if startupBitrateCapActive, hasStartedPlayback,
               PlaybackResolution.shouldReleaseStartupCap(
                   playedSeconds: nowSeconds
                       - startupAnchorSeconds,
                   bufferedAheadSeconds:
                       bufferedAheadSeconds()),
               FourKPlaybackPolicy
                   .shouldAdvanceStartupStage(
                       playedSeconds: nowSeconds
                           - startupAnchorSeconds,
                       bufferedAheadSeconds:
                           bufferedAheadSeconds()) {
                startupStage += 1
                if FourKPlaybackPolicy.startupStageCap(
                    stage: startupStage) <= 0 {
                    startupBitrateCapActive = false
                }
                applyResolutionToSystemItem(player?.currentItem)
                player?.currentItem?
                    .preferredForwardBufferDuration =
                    FourKPlaybackPolicy.forwardBufferSeconds(
                        baseSeconds: PlaybackBufferPolicy
                            .policy(isLive: isLive,
                                    stallLevel: stallLevel)
                            .forwardBufferSeconds,
                        bitrateBps: currentBitrateBps,
                        hasStartedPlayback: true)
            }
            check4KNotices()
            // 进度真在走 = 播起来了：终态与常驻提示解除。
            if recoveryExhausted {
                recoveryExhausted = false
                recoveryAttempt = 0
                recoveryPosition = 0
                triedKernels = []
                withAnimation { stallBanner = "" }
            }
        } else if nowSeconds < lastProgressPosition - 5 {
            // 用户往回 seek / 换集从头：最高点跟着落，
            // 冻结计时重新算，不拿旧高点误判。
            lastProgressPosition = nowSeconds
            lastProgressAdvanceAt = now
        }
        // 卡住时进度不推进，4K 提醒也要能报出来。
        if statsDue { check4KNotices() }
        if statsDue, isBuffering || !hasStartedPlayback {
            bufferingElapsed = hasStartedPlayback
                ? now.timeIntervalSince(bufferingSince)
                : now.timeIntervalSince(lastProgressAdvanceAt)
        }
        if !useExternalKernel {
            if let player, let item = player.currentItem {
                // AirPlay 外放：本机只剩系统占位图标，
                // 明说画面在外部设备，不装卡死。
                if player.isExternalPlaybackActive {
                    if !externalPlaybackNotified {
                        externalPlaybackNotified = true
                        showBanner("画面在外部设备 · 点投屏键切回本机")
                    }
                } else {
                    externalPlaybackNotified = false
                }
                if item.status != .failed {
                    // 画面尺寸就绪、真在走、且真播过起播
                    // 锚点 = 出过画面。续播 seek 落点本身
                    // 不算，免得首帧看门狗被误关（1541）。
                    let frameSize = item.presentationSize
                    if !hasStartedPlayback,
                       frameSize.width >= 16,
                       frameSize.height >= 16,
                       player.rate > 0,
                       PlaybackStartedLogic.isRealStart(
                           position: item.currentTime().seconds,
                           anchorSeconds: startupAnchorSeconds) {
                        hasStartedPlayback = true
                    }
                    // 竖屏片尺寸就绪后把分辨率上限宽高
                    // 换过来，免得起播时按横屏给的上限
                    // 把竖屏高边误杀降档；只在方向对不上
                    // 时应用一次，不反复重置选档。
                    if resolution != .auto,
                       frameSize.height > frameSize.width,
                       frameSize.width >= 16,
                       item.preferredMaximumResolution.width
                           > item.preferredMaximumResolution.height {
                        applyResolutionToSystemItem(item)
                    }
                    let waiting = player.timeControlStatus
                        == .waitingToPlayAtSpecifiedRate
                    let buffering = PlaybackBufferingLogic
                        .avPlayerIsBuffering(
                            itemReady: item.status == .readyToPlay,
                            bufferEmpty: item.isPlaybackBufferEmpty,
                            waiting: waiting,
                            likelyToKeepUp:
                                item.isPlaybackLikelyToKeepUp)
                    // 画面真在走（rate > 0）就不算缓冲，避免闪一下；
                    // 自救终态也不许重新点亮缓冲层假装连接中。
                    setBuffering(buffering && player.rate == 0
                        && PlaybackWatchdog
                            .bufferingOverlayAllowed(
                                recoveryExhausted:
                                    recoveryExhausted))
                    // 系统核已加载量：accessLog 累计字节 +
                    // loadedTimeRanges 前方已缓冲秒数。
                    // accessLog 不便宜，只在数据刷新拍读。
                    if isBuffering, statsDue {
                        let events = item.accessLog()?.events ?? []
                        let loaded = events.reduce(0.0) {
                            $0 + Double($1.numberOfBytesTransferred)
                        }
                        let position = item.currentTime().seconds
                        let bufferedEnd = item.loadedTimeRanges
                            .map { $0.timeRangeValue.end.seconds }
                            .filter { $0.isFinite }
                            .max()
                        var stats = BufferingStats()
                        stats.speedBytesPerSecond = trafficSpeed
                            ?? events.last.flatMap { event in
                                event.observedBitrate.isFinite
                                    && event.observedBitrate > 0
                                    ? event.observedBitrate / 8 : nil
                            }
                        stats.loadedBytes = loaded > 0
                            ? loaded : sessionDownloadedBytes
                        if let indicated = events.last?
                            .indicatedBitrate,
                           indicated.isFinite, indicated > 0 {
                            currentBitrateBps = indicated
                        }
                        if let bufferedEnd, position.isFinite {
                            stats.bufferedSeconds =
                                max(0, bufferedEnd - position)
                        }
                        // 清晰度：系统核当前画面真实尺寸，
                        // HLS 切档后 presentationSize 跟着变。
                        let size = item.presentationSize
                        if size.width >= 16, size.height >= 16 {
                            stats.videoWidth = Double(size.width)
                            stats.videoHeight = Double(size.height)
                        }
                        bufferingStats = stats
                    }
                }
            } else if !hasStartedPlayback {
                setBuffering(true)
            }
        }
        if hasStartedPlayback {
            firstFrameDeadline = nil
        } else if !useExternalKernel, let player,
                  PlaybackWatchdog.shouldKickPlayback(
                      hasStartedPlayback: hasStartedPlayback,
                      userPaused: userPaused,
                      bufferedAheadSeconds:
                          bufferedAheadSeconds(),
                      rate: Double(player.rate),
                      secondsSinceLastKick:
                          now.timeIntervalSince(lastKickAt)) {
            // 缓冲够了却 rate=0：被 waits 按住了，
            // 撤等待、踢一脚先出画（3 秒节流）。
            lastKickAt = now
            player.automaticallyWaitsToMinimizeStalling =
                false
            player.playImmediately(atRate: Float(rate))
        }
        // 拖进度手势被打断收不到 onEnded 时 isScrubbing
        // 会永久卡 true、看门狗全失效：2 秒无新触摸
        // 按松手处理，落 seek 不丢拖到的位置。
        #if os(iOS)
        if isScrubbing,
           now.timeIntervalSince(lastScrubTouchAt) >= 2 {
            let pending = scrubValue
            isScrubbing = false
            scrubValue = nil
            scrubThumbnails.cancelPending()
            pokeControls()
            if let pending { seekAbsolute(pending) }
        }
        #endif
        // 用户暂停/拖进度时不判超时，计时跟着顺延，
        // 恢复播放后重新给足等待时间。
        guard !userPaused, !isScrubbing else {
            bufferingSince = now
            if bufferingElapsed != 0 { bufferingElapsed = 0 }
            lastProgressAdvanceAt = now
            downloadMarkBytes = sessionDownloadedBytes
            lastDownloadAdvanceAt = now
            if !hasStartedPlayback {
                firstFrameDeadline = now.addingTimeInterval(
                    PlaybackWatchdog
                        .firstFrameDeadlineSeconds(
                            isLive: isLive))
            }
            return
        }
        // failureHandled 自清三分支统一：换核/重连回调
        // 丢了不能永久堵死看门狗。播中给 20 秒（最长
        // 退避 15 秒），未出画 8 秒。
        let staleHandleLimit: Double =
            hasStartedPlayback ? 20 : 8
        if failureHandled, !recoveryExhausted,
           let handledAt = failureHandledAt,
           now.timeIntervalSince(handledAt)
               >= staleHandleLimit {
            failureHandled = false
            failureHandledAt = nil
        }
        if !hasStartedPlayback {
            // 首帧硬超时不看 isBuffering：内核误报
            // 不缓冲时也必须自救，绝不永久黑屏。
            let elapsed = now.timeIntervalSince(
                lastProgressAdvanceAt)
            if statsDue { bufferingElapsed = elapsed }
            // 首帧硬截止与网速伸缩超时任一到点就自救：
            // 硬截止不被进度抖报/续播落点刷新，
            // 数据在下也不无限续命。
            if PlaybackWatchdog.shouldDeferForDownload(
                   elapsed: elapsed,
                   secondsSinceDownloadAdvance:
                       now.timeIntervalSince(
                           lastDownloadAdvanceAt),
                   hasStartedPlayback: false) {
                // 有资源在下：截止顺延，不换核不换线，
                // 等它下够出画；停滞或等满 60 秒才救。
                firstFrameDeadline =
                    now.addingTimeInterval(3)
            } else if PlaybackWatchdog.firstFrameDeadlineExceeded(
                   now: now, deadline: firstFrameDeadline,
                   hasStartedPlayback: hasStartedPlayback,
                   userPaused: userPaused)
                || PlaybackWatchdog.noFrameTimedOut(
                    secondsSinceAdvance: elapsed,
                    hasStartedPlayback: hasStartedPlayback,
                    isLive: isLive,
                    speedBytesPerSecond: trafficSpeed,
                    loadedBytes: sessionDownloadedBytes) {
                if PlaybackWatchdog.shouldAct(
                    failureHandled: failureHandled,
                    recoveryExhausted: recoveryExhausted,
                    userPaused: userPaused) {
                    setBuffering(true)
                    handleWatchdogTimeout()
                }
                // 已在自救/终态时不清截止：failureHandled
                // 若卡住不清，清了就再没人救（1611 换核
                // 卡死十几秒无动作）；留着每拍复查，
                // shouldAct 转真立刻自救，不重复喊。
            }
        } else if isBuffering {
            let elapsed = now.timeIntervalSince(bufferingSince)
            if statsDue { bufferingElapsed = elapsed }
            if PlaybackWatchdog.bufferingTimedOut(
                elapsed: elapsed,
                hasStartedPlayback: hasStartedPlayback,
                isLive: isLive),
               !PlaybackWatchdog.shouldDeferForDownload(
                   elapsed: elapsed,
                   secondsSinceDownloadAdvance:
                       now.timeIntervalSince(
                           lastDownloadAdvanceAt),
                   hasStartedPlayback: hasStartedPlayback) {
                handleWatchdogTimeout()
            }
        } else if !PlaybackWatchdog.shouldDeferForDownload(
            elapsed: now.timeIntervalSince(
                lastProgressAdvanceAt),
            secondsSinceDownloadAdvance:
                now.timeIntervalSince(lastDownloadAdvanceAt),
            hasStartedPlayback: true),
            PlaybackWatchdog.progressFrozen(
            secondsSinceAdvance:
                now.timeIntervalSince(lastProgressAdvanceAt),
            hasStartedPlayback: hasStartedPlayback,
            userPaused: userPaused,
            isScrubbing: isScrubbing,
            position: nowSeconds,
            duration: durationSeconds,
            isLive: isLive) {
            // 没报缓冲但进度冻住（外核回调丢失/画面定格）：
            // 点亮缓冲层并走同一套自救。
            setBuffering(true)
            handleWatchdogTimeout()
        }
    }

    @ToolbarContentBuilder
    private var playerToolbar: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Button { showCompanionChat = true } label: {
                HStack(spacing: 5) {
                    AvatarVideoView()
                        .frame(width: 24, height: 24)
                        .clipShape(Circle())
                    Text("助手")
                        .font(.subheadline.weight(.semibold))
                }
            }
            .accessibilityLabel("助手")
        }
        #if os(iOS)
        ToolbarItem(placement: .primaryAction) {
            Button { setFullscreen(true) } label: {
                Label("全屏",
                      systemImage: "arrow.up.left.and.arrow.down.right")
                    .labelStyle(.iconOnly)
            }
            .accessibilityLabel("全屏播放")
        }
        #endif
        ToolbarItem(placement: .primaryAction) {
            Button {
                withAnimation { companion.toggle() }
                if !companion { whisperText = "" }
                syncPresence()
            } label: {
                Label(companion ? "退出陪看" : "陪看",
                      systemImage: companion
                          ? "person.crop.circle.badge.xmark"
                          : "person.crop.circle")
                    // 竖屏工具行挤：只留图标，标题才露得全；
                    // 陪看开关在画面上也有退出按钮。
                    .labelStyle(.iconOnly)
            }
            .accessibilityLabel(companion ? "退出陪看" : "陪看")
        }
        ToolbarItem(placement: .primaryAction) {
            Menu {
                ForEach([Float(0.5), 0.75, 1.0, 1.25, 1.5, 2.0, 3.0, 4.0], id: \.self) { value in
                    Button {
                        rate = Double(value)
                        player?.rate = Float(value)
                    } label: {
                        if rate == Double(value) {
                            Label("\(value, specifier: "%g")×", systemImage: "checkmark")
                        } else {
                            Text("\(value, specifier: "%g")×")
                        }
                    }
                }
            } label: {
                Text("\(rate, specifier: "%g")×").fontWeight(.semibold)
            }
        }
        ToolbarItem(placement: .primaryAction) {
            Menu {
                Button { showSubtitlePrompt = true } label: {
                    Label("填字幕地址", systemImage: "link")
                }
                Button { showSubtitleSearch = true } label: {
                    Label("在线搜索字幕", systemImage: "magnifyingglass")
                }
                if useExternalKernel, vlcSubtitleTracks.count > 1 {
                    Divider()
                    ForEach(vlcSubtitleTracks) { track in
                        Button { selectVLCTrack(track) } label: {
                            if track.isSelected {
                                Label(track.name, systemImage: "checkmark")
                            } else { Text(track.name) }
                        }
                    }
                } else if !useExternalKernel, legibleOptions.count > 1 {
                    Divider()
                    ForEach(legibleOptions, id: \.displayName) { option in
                        Button { selectLegible(option) } label: {
                            if option.displayName == selectedLegibleName {
                                Label(option.displayName,
                                      systemImage: "checkmark")
                            } else { Text(option.displayName) }
                        }
                    }
                }
                if !cues.isEmpty {
                    Divider()
                    Button {
                        subtitleOffset = max(-10, subtitleOffset - 0.5)
                    } label: {
                        Label("字幕提前 0.5 秒",
                              systemImage: "backward.frame")
                    }
                    Button {
                        subtitleOffset = min(10, subtitleOffset + 0.5)
                    } label: {
                        Label("字幕延后 0.5 秒",
                              systemImage: "forward.frame")
                    }
                    if subtitleOffset != 0 {
                        Button { subtitleOffset = 0 } label: {
                            Label("字幕偏移归零",
                                  systemImage: "arrow.counterclockwise")
                        }
                    }
                }
                if !cues.isEmpty {
                    Button(role: .destructive) {
                        cues = []
                        currentCue = ""
                    } label: {
                        Label("关闭字幕", systemImage: "captions.bubble")
                    }
                }
            } label: {
                Image(systemName: cues.isEmpty
                      ? "captions.bubble" : "captions.bubble.fill")
            }
        }
        ToolbarItem(placement: .primaryAction) {
            Menu {
                if useExternalKernel {
                    if vlcAudioTracks.count < 2 {
                        Text(vlcAudioTracks.isEmpty
                             ? "这个视频没有可切换的音轨"
                             : "只有一条音轨：\(vlcAudioTracks[0].name)")
                    } else {
                        ForEach(vlcAudioTracks) { track in
                            Button { selectVLCTrack(track) } label: {
                                if track.isSelected {
                                    Label(track.name,
                                          systemImage: "checkmark")
                                } else { Text(track.name) }
                            }
                        }
                    }
                } else if audioOptions.count < 2 {
                    Text(audioOptions.isEmpty
                         ? "这个视频没有可切换的音轨"
                         : "只有一条音轨：\(selectedAudioName)")
                } else {
                    ForEach(audioOptions, id: \.displayName) { option in
                        Button {
                            selectAudio(option)
                        } label: {
                            if option.displayName == selectedAudioName {
                                Label(option.displayName,
                                      systemImage: "checkmark")
                            } else {
                                Text(option.displayName)
                            }
                        }
                    }
                }
            } label: {
                Image(systemName: "waveform")
            }
        }
        ToolbarItem(placement: .primaryAction) {
            Button { showDanmakuPrompt = true } label: {
                Image(systemName: danmaku.isEmpty ? "text.bubble" : "text.bubble.fill")
            }
        }
    }

    private var seekHintIcon: String {
        if seekHint.hasPrefix("快进") { return "goforward.10" }
        if seekHint.hasPrefix("快退") { return "gobackward.10" }
        if seekHint.contains("画中画") { return "pip.enter" }
        return "arrow.up.left.and.arrow.down.right"
    }

    @ViewBuilder
    private var seekHintView: some View {
        if !seekHint.isEmpty {
            Label(seekHint, systemImage: seekHintIcon)
                .font(.title2.weight(.black))
                .padding(.horizontal, 24).padding(.vertical, 14)
                .liquidGlassCapsule(strong: true, onDark: true)
                .overlay(Capsule().strokeBorder(Theme.amber.opacity(0.8),
                                                lineWidth: 1.5))
                .shadow(color: Theme.amber.opacity(0.4), radius: 16)
                .foregroundStyle(.white)
                .transition(.opacity)
        }
    }

    private func start() {
        guard !useExternalKernel, player == nil else { return }
        // 外核关闭时 MKV / RTSP 等明确播不了的不黑屏
        // 干等，直接走失败入口（现行三核开启，选核层
        // 已把这类格式路由到 VLC，不会走到这里）。
        if PlaybackKernelAvailability.avOnlyTrial,
           SmartKernel.isKnownUnsupportedByAV(urlString) {
            handleFailure(.unsupported)
            return
        }
        guard let url = PlaybackURLNormalizer.url(
            from: urlString) else {
            // 地址清洗后仍无效：先问父级自动换线，
            // 换不了才明说停下，不静默无限缓冲。
            giveUpRecovery(
                message: "这条线地址不对 · 换一条线路试试")
            return
        }
        AudioRoute.activatePlayback()
        if !hasStartedPlayback {
            firstFrameDeadline = Date().addingTimeInterval(
                PlaybackWatchdog.firstFrameDeadlineSeconds(
                    isLive: isLive))
        }
        // 下一集预热过的资产直接复用，衔接不用从零加载。
        let asset = NextEpisodeAssetCache.shared.take(urlString: urlString)
            ?? AVURLAsset(url: url, options: [
                "AVURLAssetHTTPHeaderFieldsKey": effectiveHeaders
            ])
        let item = AVPlayerItem(asset: asset)
        // 缓冲优化：点播多预缓冲抗抖动，直播少缓冲保低延迟；
        // 卡顿后加大预缓冲（stallLevel）。
        let bufferPolicy = PlaybackBufferPolicy.policy(
            isLive: isLive, stallLevel: stallLevel)
        // 起播目标位置先算清：续播/跳片头都要定位，
        // 锚点给起播低码率放开判定用。
        let savedPosition = episode.map {
            store.savedPosition(
                itemTitle: vodItem?.title ?? title,
                episode: $0)
        } ?? 0
        let startTarget: Double = {
            if resumePosition > 5, !isLive {
                return resumePosition
            }
            if savedPosition > 5 { return savedPosition }
            if skipIntro > 0, !isLive { return skipIntro }
            return 0
        }()
        startupAnchorSeconds = startTarget
        startupBitrateCapActive = !isLive
        startupStage = 0
        // 分辨率档位 + 卡顿自救降档 + 起播低码率
        // 一起应用，先低档出画再升档。
        applyResolutionToSystemItem(item)
        // 起播先小预缓冲出画（默认设定 30 秒起播
        // 就套会拖慢 HLS 首帧），顺播放开起播
        // 低码率时升回设定值。
        // 出画前一律小预缓冲（≤6 秒），卡过几轮
        // 重连也不套大目标；出过画面重连封顶 15 秒。
        item.preferredForwardBufferDuration =
            PlaybackWatchdog.stallForwardBufferSeconds(
                isLive: isLive, stallLevel: stallLevel,
                hasStartedPlayback: hasStartedPlayback,
                bitrateBps: currentBitrateBps)
        item.canUseNetworkResourcesForLiveStreamingWhilePaused = isLive
        // HDR 动态映射/增强层：逐帧 HDR 元数据开关（下次播放生效）。
        item.appliesPerFrameHDRDisplayMetadata =
            AVPlaybackPreferences.appliesPerFrameHDRMetadata
        Task { @MainActor in
            if let group = try? await asset.loadMediaSelectionGroup(
                for: .audible) {
                audioGroup = group
                audioOptions = group.options
                // 音频首选语言：多音轨时自动选对应语言，
                // 找不到就用媒体默认；播放中手动切换不受影响。
                if let preferred = preferredAudioOption(in: group.options) {
                    item.select(preferred, in: group)
                    selectedAudioName = preferred.displayName
                } else {
                    selectedAudioName = item.currentMediaSelection
                        .selectedMediaOption(in: group)?.displayName
                        ?? group.defaultOption?.displayName ?? ""
                }
            }
        }
        // 字幕组与色彩转换不抢首帧：延后几秒再加载
        // （外部分析指出起播主线程任务偏多；音轨
        // 首选语言要赶在出声前，上面已先做）。
        // 期间换集/换核则作废，不给旧 item 套设置。
        Task { @MainActor in
            try? await Task.sleep(
                nanoseconds: 3_000_000_000)
            guard player?.currentItem === item else { return }
            if let group = try? await asset.loadMediaSelectionGroup(
                for: .legible) {
                guard player?.currentItem === item else { return }
                legibleGroup = group
                legibleOptions = group.options
                selectedLegibleName = item.currentMediaSelection
                    .selectedMediaOption(in: group)?.displayName ?? ""
            }
            await applyBetaColorConversion(item: item, asset: asset)
        }
        let avPlayer = AVPlayer(playerItem: item)
        // 出画前不许 waits：上一轮卡过 stallLevel>0
        // 时旧写法起播就等攒够，慢网停死。
        let waitsAtStartup = bufferPolicy
            .waitsToMinimizeStalling
            && PlaybackWatchdog.stallWaitsAllowed(
                hasStartedPlayback: hasStartedPlayback)
        avPlayer.automaticallyWaitsToMinimizeStalling =
            waitsAtStartup
        avPlayer.allowsExternalPlayback = true // AirPlay
        player = avPlayer

        // 先定位再播：旧写法 seek 还没完成就
        // playImmediately，系统会先下片头分片再跳，
        // 慢网白抢带宽、续播出画更慢。容差对齐
        // 关键帧，不精确 seek 干等。但 seek 回调
        // 一直不来时也不能永远不起播（点播卡死）：
        // 2 秒兜底先播，seek 完成后再到也不重复起。
        startupBeginToken += 1
        let beginToken = startupBeginToken
        let beginPlayback = { [weak avPlayer] in
            guard let avPlayer, self.player === avPlayer,
                  self.startupBeginToken == beginToken,
                  self.startupBeganToken != beginToken,
                  !self.userPaused else { return }
            self.startupBeganToken = beginToken
            if waitsAtStartup {
                avPlayer.play()
                avPlayer.rate = Float(self.rate)
            } else {
                // 起播优先：不等攒够缓冲，先出画再说；
                // 卡过之后才走上面等缓冲保流畅。
                avPlayer.playImmediately(
                    atRate: Float(self.rate))
            }
        }
        if startTarget > 0 {
            let tolerance = CMTime(
                seconds: PlaybackSeekLogic.toleranceSeconds(
                    isLive: isLive, isScrub: true),
                preferredTimescale: 600)
            avPlayer.seek(
                to: CMTime(seconds: startTarget,
                           preferredTimescale: 600),
                toleranceBefore: tolerance,
                toleranceAfter: tolerance) { _ in
                Task { @MainActor in
                    self.startupSeekFinishedToken = beginToken
                    beginPlayback()
                }
            }
            DispatchQueue.main.asyncAfter(
                deadline: .now() + 2) { [weak avPlayer] in
                Task { @MainActor in
                    guard let avPlayer,
                          self.player === avPlayer,
                          self.startupBeginToken == beginToken,
                          self.startupBeganToken != beginToken,
                          self.startupSeekFinishedToken
                              != beginToken else { return }
                    // seek 2 秒没完成就直接播会先下
                    // 片头分片抢带宽：取消重 seek 一次，
                    // 再给 1.5 秒兜底才先播，不无限等。
                    avPlayer.currentItem?.cancelPendingSeeks()
                    avPlayer.seek(
                        to: CMTime(seconds: startTarget,
                                   preferredTimescale: 600),
                        toleranceBefore: tolerance,
                        toleranceAfter: tolerance) { _ in
                        Task { @MainActor in
                            self.startupSeekFinishedToken =
                                beginToken
                            beginPlayback()
                        }
                    }
                    DispatchQueue.main.asyncAfter(
                        deadline: .now() + 1.5) {
                        Task { @MainActor in beginPlayback() }
                    }
                }
            }
        } else {
            beginPlayback()
        }
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
        ) { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { onEnded?() }
        }

        // 每秒更新进度（电视底部进度条要顺滑）；
        // 落盘仍每 5 秒一次（见下方节流）。
        timeObserver = avPlayer.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 1, preferredTimescale: 600),
            queue: .main
        ) { time in
            Task { @MainActor in
                nowSeconds = time.seconds
                // 续播落点不算出画：真播过锚点才标，
                // 首帧看门狗不被误关。
                if PlaybackStartedLogic.isRealStart(
                    position: time.seconds,
                    anchorSeconds: startupAnchorSeconds,
                    rate: Double(player?.rate ?? 0)) {
                    hasStartedPlayback = true
                }
                if let duration = player?.currentItem?.duration.seconds,
                   duration.isFinite, duration > 0 {
                    durationSeconds = duration
                }
                if skipOutro > 0, !outroTriggered, episode != nil,
                   let duration = player?.currentItem?.duration.seconds,
                   duration.isFinite, duration > skipOutro + 60,
                   time.seconds >= duration - skipOutro {
                    outroTriggered = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                        onEnded?()
                    }
                }
                if !cues.isEmpty {
                    currentCue = CueLookup.text(
                        in: effectiveCues, at: time.seconds - subtitleOffset,
                        start: \.start, end: \.end, text: \.text)
                }
                maybePreloadNext(position: time.seconds,
                                 duration: durationSeconds)
            }
            guard let vodItem, let episode,
                  Int(time.seconds) % 5 == 0 else { return }
            Task { @MainActor in
                store.recordProgress(
                    item: vodItem, episode: episode,
                    position: time.seconds, duration: durationSeconds,
                    headers: headers
                )
            }
        }
    }

    private func seek(by seconds: Double) {
        guard let player else { return }
        var target = max(0, player.currentTime().seconds + seconds)
        if durationSeconds > 0 {
            target = min(target, durationSeconds)
        }
        // 连点快进只认最后一次：取消在途 seek，
        // 容差对齐关键帧先出画，不排队精确 seek。
        player.currentItem?.cancelPendingSeeks()
        let tolerance = CMTime(
            seconds: PlaybackSeekLogic.toleranceSeconds(
                isLive: isLive),
            preferredTimescale: 600)
        player.seek(to: CMTime(seconds: target,
                               preferredTimescale: 600),
                    toleranceBefore: tolerance,
                    toleranceAfter: tolerance)
        showSeekHint(seconds)
    }

    /// 画面模式/画中画等短提示（复用 seekHint 浮层）。
    private func showPlayerToast(_ text: String) {
        withAnimation { seekHint = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
            withAnimation {
                if seekHint == text { seekHint = "" }
            }
        }
    }

    /// 画面分类直选：「…」→「画面」子菜单点哪档切哪档，
    /// 当场生效并记住，浮层报清当前档。
    private func setAspectMode(_ mode: VideoAspectMode) {
        aspectModeRaw = mode.rawValue
        pinchScale = 1
        pinchBaseScale = nil
        showPlayerToast(mode.toastText)
    }

    /// 当前画面真实尺寸：系统核看 presentationSize，
    /// 外核看上报的尺寸；没就绪返回 nil 不编造。
    private var currentVideoSize: CGSize? {
        if useExternalKernel {
            guard let w = externalBufferStats.videoWidth,
                  let h = externalBufferStats.videoHeight,
                  w >= 16, h >= 16 else { return nil }
            return CGSize(width: w, height: h)
        }
        guard let size = player?.currentItem?.presentationSize,
              size.width >= 16, size.height >= 16 else {
            return nil
        }
        return size
    }

    /// 分辨率菜单内容（共用：设置
    /// 「片源与画质」、旧圆形键）：只列档位行
    /// （自动 + 视频真包含的档位，当前档打勾），
    /// 不带说明文字/尺寸（2026-12-26 用户定版）；
    /// 解析不到或单档流只列当前实际一档 + 自动，
    /// 不编假菜单。
    @ViewBuilder
    private var resolutionMenuItems: some View {
        ForEach(ResolutionMenuLogic.options(
            variants: hlsVariants,
            currentWidth: currentVideoSize.map {
                Double($0.width)
            },
            currentHeight: currentVideoSize.map {
                Double($0.height)
            })) { option in
            Button {
                selectResolutionOption(option)
                pokeControls()
            } label: {
                if isResolutionOptionSelected(option) {
                    Label(option.label,
                          systemImage: "checkmark")
                } else {
                    Text(option.label)
                }
            }
        }
    }

    private func isResolutionOptionSelected(
        _ option: ResolutionMenuOption) -> Bool {
        switch option {
        case .auto:
            return resolution == .auto
        case .variant(let variant):
            if let selectedVariant {
                return selectedVariant == variant
            }
            return resolution == variant.tier
        case .tier(let tier):
            return selectedVariant == nil
                && resolution == tier
        case .current(let width, let height):
            return resolution != .auto
                && resolution == PlaybackResolution.tier(
                    width: width, height: height)
        }
    }

    private func selectResolutionOption(
        _ option: ResolutionMenuOption) {
        switch option {
        case .auto:
            setResolution(.auto)
        case .variant(let variant):
            setResolutionVariant(variant)
        case .tier(let tier):
            setResolution(tier)
        case .current(let width, let height):
            setResolutionVariant(HLSVariant(
                width: width, height: height, bandwidth: 0))
        }
    }

    /// 异步解析 master playlist 的真变体：带请求头、
    /// 不阻塞播放；失败/单档流留空，菜单退回
    /// 自动 + 当前实际一档。换地址自动重拉并清旧档。
    private func loadHLSVariants() async {
        hlsVariants = []
        selectedVariant = nil
        let target = urlString
        guard target.lowercased().contains(".m3u8"),
              let url = URL(string: target) else { return }
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        for (key, value) in effectiveHeaders {
            request.setValue(value, forHTTPHeaderField: key)
        }
        guard let (data, _) = try? await URLSession.shared
            .data(for: request),
              !Task.isCancelled,
              urlString == target,
              let text = String(data: data, encoding: .utf8)
        else { return }
        hlsVariants = HLSVariantParser.parse(text)
        // 单档 4K：首分片大、下载慢，首帧硬截止
        // 放宽 6 秒不误判换核（数据在走才放宽，
        // 没数据照常看门狗自救，不假死）。
        if hlsVariants.count == 1,
           let only = hlsVariants.first,
           only.tier == .p2160 {
            if only.bandwidth > 0 {
                currentBitrateBps = only.bandwidth
            }
            if !hasStartedPlayback,
               (trafficSpeed ?? 0) > 50_000,
               let deadline = firstFrameDeadline {
                firstFrameDeadline =
                    deadline.addingTimeInterval(6)
            }
        }
    }

    /// 4K 提醒（各报一次）：单档 4K 实测网速撑不
    /// 起码率时明说建议换 1080P 源；蜂窝真播到
    /// 4K 时提醒流量（开关在设置 → 缓存，只提醒
    /// 不拦播）。多档自适应流会自己降档，不报。
    private func check4KNotices() {
        guard !isLive else { return }
        let size = currentVideoSize
        let playing4K = size.map {
            FourKPlaybackPolicy.is4K(
                width: Double($0.width),
                height: Double($0.height))
        } ?? false
        if warnedSingle4KURL != urlString,
           hlsVariants.count <= 1, playing4K,
           FourKPlaybackPolicy
               .singleVariantSpeedInsufficient(
                   variantBitrateBps: currentBitrateBps,
                   speedBytesPerSecond: trafficSpeed),
           isBuffering || stallLevel > 0 {
            warnedSingle4KURL = urlString
            showBanner(
                "这条只有 4K 一档 · 网速不够，换 1080P 源更顺")
            return
        }
        if hasStartedPlayback,
           warnedCellular4KURL != urlString, playing4K,
           CacheSettings.cellular4KReminder,
           CacheSettings.isExpensiveNetwork {
            warnedCellular4KURL = urlString
            let mb = FourKPlaybackPolicy
                .megabytesPerMinute(
                    bitrateBps: currentBitrateBps)
            showBanner(String(
                format: "移动网络播 4K · 约 %.0f MB/分钟",
                mb))
        }
    }

    /// 系统核前方已缓冲秒数；拿不到返回 nil，
    /// 起播升档判定按旧逻辑处理，不编造。
    private func bufferedAheadSeconds() -> Double? {
        guard let item = player?.currentItem else {
            return nil
        }
        let position = item.currentTime().seconds
        guard position.isFinite,
              let end = item.loadedTimeRanges
                  .map({ $0.timeRangeValue.end.seconds })
                  .filter({ $0.isFinite }).max()
        else { return nil }
        return max(0, end - position)
    }

    /// 把分辨率档位应用到系统核：尺寸上限 +
    /// 码率上限（与卡顿自救降档取更低的那个）。
    /// 自适应流当场切档，单码率源保持原画。
    private func applyResolutionToSystemItem(
        _ item: AVPlayerItem?) {
        guard let item else { return }
        let size = currentVideoSize
        // 选了真变体就按它的真实尺寸/码率封顶
        // （1728×720 不被 1280×720 档位上限误杀，
        // 高码率档也不被档位码率上限排除）；
        // 没选变体才按档位上限。自动不限。
        let userCap: Double
        if resolution != .auto, let selectedVariant {
            item.preferredMaximumResolution = CGSize(
                width: selectedVariant.width,
                height: selectedVariant.height)
            userCap = selectedVariant.bandwidth > 0
                ? selectedVariant.bandwidth * 1.05
                : resolution.peakBitRate
        } else {
            item.preferredMaximumResolution =
                resolution.maximumResolution(
                    videoWidth: Double(size?.width ?? 0),
                    videoHeight: Double(size?.height ?? 0))
            userCap = resolution.peakBitRate
        }
        if startupBitrateCapActive, !isLive {
            // ABR 阶梯当前档与用户/自救上限取更低：
            // 用户选了 720P 不被阶梯冲回高码率。
            let ladder = FourKPlaybackPolicy
                .startupStageCap(stage: startupStage)
            let effective = PlaybackResolution
                .effectivePeakBitRate(
                    userCap: userCap,
                    stallCap: stallBitrateCap)
            item.preferredPeakBitRate = ladder > 0
                ? (effective > 0
                   ? min(effective, ladder) : ladder)
                : effective
        } else {
            item.preferredPeakBitRate = PlaybackResolution
                .effectivePeakBitRate(
                    userCap: userCap,
                    stallCap: stallBitrateCap)
        }
        if let selectedVariant,
           selectedVariant.bandwidth > 0 {
            currentBitrateBps = selectedVariant.bandwidth
        }
    }

    /// 点选分辨率档位：记住选择并当场生效。
    /// 系统核直接切档不断播；VLC/强核的自适应
    /// 上限是起播选项，按新档重连并从当前进度
    /// 续播（直播回直播边缘），缓冲层如实露出、
    /// 看门狗重新计时，不装作没中断。
    private func setResolution(_ value: PlaybackResolution) {
        selectedVariant = nil
        guard value != resolution else {
            applyResolutionToSystemItem(player?.currentItem)
            return
        }
        resolutionRaw = value.rawValue
        applyResolutionSelection(toastLabel: value.label)
    }

    /// 选真变体：档位记住（外核按档位上限），
    /// 系统核另按变体真实尺寸/码率封顶。
    private func setResolutionVariant(_ variant: HLSVariant) {
        let changed = selectedVariant != variant
            || resolution != variant.tier
        selectedVariant = variant
        resolutionRaw = variant.tier.rawValue
        guard changed else { return }
        applyResolutionSelection(toastLabel: variant.label)
    }

    private func applyResolutionSelection(toastLabel: String) {
        if useExternalKernel {
            resumePosition = isLive ? 0 : nowSeconds
            hasStartedPlayback = false
            failureHandled = false
            recoveryExhausted = false
            resetWatchdogTimers()
            setBuffering(true)
            vlcRestartToken += 1
        } else {
            applyResolutionToSystemItem(player?.currentItem)
        }
        showPlayerToast("分辨率 \(toastLabel)")
    }

    /// TV 控制条点按循环：放大 → 拉伸 → 自适应 → 原画。
    private func cycleAspectMode() {
        setAspectMode(aspectMode.next)
    }

    /// 画中画键：只有系统核能进小窗；VLC/强核没有可交给
    /// 系统的画面层，明确提示切系统核，不假装能开。
    private func startPictureInPicture() {
        #if os(iOS)
        if useExternalKernel {
            showPlayerToast("画中画暂不可用")
        } else if !PiPStarter.start() {
            showPlayerToast("画中画暂不可用")
        }
        #endif
    }

    private func showSeekHint(_ seconds: Double) {
        withAnimation {
            seekHint = seconds >= 0
                ? "快进 \(Int(seconds)) 秒" : "快退 \(Int(-seconds)) 秒"
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) {
            withAnimation { seekHint = "" }
        }
    }

    private func loadDanmaku() async {
        let url = danmakuURL.trimmingCharacters(in: .whitespaces)
        guard !url.isEmpty,
              let data = try? await APIClient.fetchData(url) else { return }
        // 解析放后台：大弹幕 XML 在主线程解析会冻住
        // 画面与控件（整 App 卡死那一类）。
        danmaku = await Task.detached(priority: .utility) {
            let xml = DanmakuParser.parseXML(data)
            return xml.isEmpty
                ? DanmakuParser.parseJSON(data) : xml
        }.value
    }

    private func loadSubtitles() async {
        let url = subtitleURL.trimmingCharacters(in: .whitespaces)
        guard !url.isEmpty,
              let text = try? await APIClient.fetchText(url) else { return }
        cues = await Task.detached(priority: .utility) {
            SubtitleParser.parse(text)
                .sorted { $0.start < $1.start }
        }.value
        translatedCues = []
        if subtitleTranslate { translateSubtitles() }
    }

    /// 按首选语言挑音轨：先比语言标签，再比音轨名关键词。
    private func preferredAudioOption(
        in options: [AVMediaSelectionOption]) -> AVMediaSelectionOption? {
        let language = AVPlaybackPreferences.preferredAudioLanguage
        guard language != "default", options.count > 1 else { return nil }
        if let byTag = options.first(where: {
            AVPlaybackPreferences.languageTag(
                $0.extendedLanguageTag ?? "", matches: language)
        }) {
            return byTag
        }
        let keywords = AVPlaybackPreferences.audioNameKeywords(for: language)
        return options.first { option in
            keywords.contains {
                option.displayName.localizedCaseInsensitiveContains($0)
            }
        }
    }

    /// SDR↔HDR Beta：文件型片源（非 HLS）做真色彩转换；
    /// HLS 流媒体不走合成管线，改由系统动态范围请求兼容
    /// （见 PiPPlayerView）。已是目标动态范围时不处理。
    private func applyBetaColorConversion(item: AVPlayerItem,
                                          asset: AVURLAsset) async {
        let toSDR = AVPlaybackPreferences.hdrToSDRBeta
        let toHDR = AVPlaybackPreferences.sdrToHDRBeta
        guard toSDR || toHDR,
              !urlString.lowercased().contains(".m3u8"),
              let track = try? await asset.loadTracks(
                withMediaType: .video).first else { return }
        let characteristics = (try? await track.load(.mediaCharacteristics))
            ?? []
        let formatDescriptions =
            (try? await track.load(.formatDescriptions)) ?? []
        let hasHDRTransfer = formatDescriptions.contains {
            let transfer = CMFormatDescriptionGetExtension(
                $0, extensionKey:
                    kCMFormatDescriptionExtension_TransferFunction)
            let text = String(describing: transfer ?? "" as CFString)
            return text.contains("2084") || text.contains("HLG")
                || text.contains("2100")
        }
        let isHDR = characteristics.contains(.containsHDRVideo)
            || hasHDRTransfer
        let context = CIContext()
        if toSDR, isHDR {
            let composition = AVMutableVideoComposition(
                asset: asset, applyingCIFiltersWithHandler: { request in
                    request.finish(with: request.sourceImage,
                                   context: context)
                })
            composition.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
            composition.colorTransferFunction =
                AVVideoTransferFunction_ITU_R_709_2
            composition.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
            item.videoComposition = composition
        } else if toHDR, !isHDR {
            let composition = AVMutableVideoComposition(
                asset: asset, applyingCIFiltersWithHandler: { request in
                    let filter = CIFilter(name: "CIColorControls")
                    filter?.setValue(request.sourceImage,
                                     forKey: kCIInputImageKey)
                    filter?.setValue(0.06, forKey: kCIInputBrightnessKey)
                    filter?.setValue(1.05, forKey: kCIInputContrastKey)
                    filter?.setValue(1.12, forKey: kCIInputSaturationKey)
                    request.finish(
                        with: filter?.outputImage ?? request.sourceImage,
                        context: context)
                })
            composition.colorPrimaries = AVVideoColorPrimaries_ITU_R_2020
            composition.colorTransferFunction =
                AVVideoTransferFunction_ITU_R_2100_HLG
            composition.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_2020
            item.videoComposition = composition
        }
    }

    private func selectVLCTrack(_ track: PlaybackTrackInfo) {
        vlcTrackSeq += 1
        vlcTrackCommand = VLCTrackCommand(seq: vlcTrackSeq,
                                          kind: track.kind,
                                          index: track.index)
        if track.kind == .audio {
            vlcAudioTracks = vlcAudioTracks.map {
                var copy = $0
                copy.isSelected = $0.index == track.index
                return copy
            }
        } else {
            vlcSubtitleTracks = vlcSubtitleTracks.map {
                var copy = $0
                copy.isSelected = $0.index == track.index
                return copy
            }
        }
    }

    private func selectLegible(_ option: AVMediaSelectionOption) {
        guard let legibleGroup, let item = player?.currentItem
        else { return }
        item.select(option, in: legibleGroup)
        selectedLegibleName = option.displayName
    }

    private func selectAudio(_ option: AVMediaSelectionOption) {
        guard let audioGroup, let item = player?.currentItem else { return }
        item.select(option, in: audioGroup)
        selectedAudioName = option.displayName
    }


    // MARK: - tvOS 底部控制条逻辑

    #if os(tvOS)
    @ViewBuilder
    private var tvControlsOverlay: some View {
        if showTVControls {
            TVPlayerControlBar(
                title: title,
                isPlaying: isPlaying,
                position: nowSeconds,
                duration: durationSeconds,
                rate: rate,
                isLive: isLive,
                focus: $tvFocus,
                onPlayPause: { togglePlayPauseTV(); pokeTVControls() },
                onSeek: { seekTV(by: $0); pokeTVControls() },
                onRate: { value in
                    rate = value
                    if isPlaying { player?.rate = Float(value) }
                    pokeTVControls()
                },
                aspectLabel: aspectMode.label,
                onAspect: { cycleAspectMode(); pokeTVControls() },
                onSubtitles: { showSubtitleSheet = true },
                onAudio: { showAudioTrackSheet = true },
                onMore: { openMorePanel() })
            .transition(.move(edge: .bottom)
                .combined(with: .opacity))
        } else if !isLive, durationSeconds > 0 {
            // 收起后只剩一条细进度线，不挡画面。
            GeometryReader { geo in
                Capsule().fill(Theme.amberGradient)
                    .frame(width: geo.size.width
                           * min(max(nowSeconds / durationSeconds,
                                     0), 1),
                           height: 5)
            }
            .frame(height: 5)
            .padding(.horizontal, 64)
            .padding(.bottom, 30)
            .transition(.opacity)
        }
    }

    /// 显示控制条并重置 6 秒自动收起（暂停时不收起）。
    private func pokeTVControls() {
        withAnimation(.easeOut(duration: 0.3)) {
            showTVControls = true
        }
        tvControlsHideTask?.cancel()
        tvControlsHideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled, isPlaying else { return }
            withAnimation(.easeIn(duration: 0.3)) {
                showTVControls = false
            }
            tvFocus = .video
        }
    }

    /// 遥控方向键状态机（画面焦点时）：
    /// 控制条收起：左右快退/快进，下键打开控制条并落到播放键，
    /// 直播上下换台。控制条打开：左右/下进入控制条对应按钮，
    /// 上键收起。直播下键优先换台，进控制条用右键。
    private func handleTVMove(_ direction: MoveCommandDirection) {
        if !showTVControls {
            switch direction {
            case .left: seekTV(by: -10)
            case .right: seekTV(by: 10)
            case .up:
                if isLive { onLiveChannelStep?(-1); pokeTVControls() }
            case .down:
                if isLive {
                    onLiveChannelStep?(1); pokeTVControls()
                } else {
                    pokeTVControls()
                    tvFocus = .play
                }
            default: break
            }
            return
        }
        switch direction {
        case .left: tvFocus = .back
        case .right: tvFocus = .forward
        case .down:
            if isLive { onLiveChannelStep?(1) }
            tvFocus = .play
        case .up:
            if isLive {
                onLiveChannelStep?(-1)
                pokeTVControls()
            } else {
                tvControlsHideTask?.cancel()
                withAnimation(.easeIn(duration: 0.3)) {
                    showTVControls = false
                }
                tvFocus = .video
            }
        default: break
        }
    }

    private func togglePlayPauseTV() {
        if awaitingManualPlay {
            beginManualPlay()
            pokeTVControls()
            return
        }
        if useExternalKernel {
            commandCenter.send(vlcPlaying ? .pause : .resume)
            vlcPlaying.toggle()
            isPlaying = vlcPlaying
            userPaused = !vlcPlaying
        } else if let player {
            if player.rate > 0 {
                player.pause()
                isPlaying = false
                userPaused = true
            } else {
                player.play()
                player.rate = Float(rate)
                isPlaying = true
                userPaused = false
            }
        }
        pokeTVControls()
    }

    private func seekTV(by seconds: Double) {
        if useExternalKernel {
            commandCenter.send(.seek(seconds))
            showSeekHint(seconds)
        } else {
            seek(by: seconds)
        }
    }
    #endif

    /// 用助手把外挂字幕批量译成中文：分批编号发送、按编号回收，
    /// 某批失败保留原文不整片报错。需要已填 API 密钥。
    private func translateSubtitles() {
        guard !cues.isEmpty, !translatingSubtitles else { return }
        guard AIConnection.assistantEnabled, AIConnection.usesAPIKey,
              !AIKeyStore.load().isEmpty else {
            subtitleTranslateStatus =
                "先去设置 → 助手填好 API 密钥，才能翻译。"
            return
        }
        translatingSubtitles = true
        subtitleTranslateStatus = ""
        let source = cues
        Task {
            var result = source
            var failed = 0
            let chunkSize = 30
            var index = 0
            while index < source.count {
                let end = min(index + chunkSize, source.count)
                let chunk = Array(source[index..<end])
                let numbered = chunk.enumerated().map {
                    "\($0.offset + 1). \($0.element.text.replacingOccurrences(of: "\n", with: " "))"
                }.joined(separator: "\n")
                do {
                    let text = try await AIConnection.complete(
                        endpoint: AIConnection.savedEndpoint,
                        apiKey: AIKeyStore.load(),
                        interfaceKind: AIConnection.savedInterfaceKind,
                        model: AIConnection.savedModel,
                        system: "你是字幕翻译。把每行译成简体中文，保持编号和行数不变，只输出译文行，不要解释。",
                        user: numbered)
                    var translated: [Int: String] = [:]
                    for line in text.split(separator: "\n") {
                        let trimmed = line.trimmingCharacters(
                            in: .whitespaces)
                        guard let dot = trimmed.firstIndex(where: {
                            $0 == "." || $0 == "、" || $0 == ":" || $0 == "："
                        }), let number = Int(trimmed[..<dot]) else {
                            continue
                        }
                        let value = trimmed[trimmed.index(after: dot)...]
                            .trimmingCharacters(in: .whitespaces)
                        if !value.isEmpty { translated[number] = value }
                    }
                    for offset in chunk.indices {
                        if let value = translated[offset + 1] {
                            result[index + offset].text = value
                        }
                    }
                } catch {
                    failed += 1
                }
                index = end
            }
            translatingSubtitles = false
            // 翻译期间换了字幕就作废，别把译文套到新字幕上。
            guard cues.count == source.count,
                  cues.first?.start == source.first?.start else { return }
            translatedCues = result
            subtitleTranslateStatus = failed == 0
                ? "已翻译成中文，关掉开关看原文。"
                : "翻译完成，\(failed) 批失败保留了原文。"
        }
    }

    /// 字幕面板（电视底部控制条「字幕」/工具栏共用逻辑）：
    /// 填地址、在线搜索、内置轨道、偏移、关闭。
    /// 透明水滴卡，不遮视频（iPad 真机反馈）。
    private var subtitleSheet: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                PlaybackGlassHeader(title: "字幕") {
                    showSubtitleSheet = false
                }
                PlaybackGlassRow {
                    showSubtitleSheet = false
                    DispatchQueue.main.asyncAfter(
                        deadline: .now() + 0.45) {
                        showSubtitlePrompt = true
                    }
                } label: {
                    Label("填字幕地址（.srt / .vtt）",
                          systemImage: "link")
                }
                PlaybackGlassRow {
                    showSubtitleSheet = false
                    DispatchQueue.main.asyncAfter(
                        deadline: .now() + 0.45) {
                        showSubtitleSearch = true
                    }
                } label: {
                    Label("在线搜索字幕",
                          systemImage: "magnifyingglass")
                }
                if useExternalKernel, vlcSubtitleTracks.count > 1 {
                    PlaybackGlassSectionTitle("内置字幕轨")
                    ForEach(vlcSubtitleTracks) { track in
                        PlaybackGlassRow(
                            selected: track.isSelected) {
                            selectVLCTrack(track)
                            showSubtitleSheet = false
                        } label: {
                            Text(track.name)
                        }
                    }
                } else if !useExternalKernel,
                          legibleOptions.count > 1 {
                    PlaybackGlassSectionTitle("内置字幕轨")
                    ForEach(legibleOptions,
                            id: \.displayName) { option in
                        PlaybackGlassRow(
                            selected: option.displayName
                                == selectedLegibleName) {
                            selectLegible(option)
                            showSubtitleSheet = false
                        } label: {
                            Text(option.displayName)
                        }
                    }
                }
                PlaybackGlassSectionTitle("助手翻译")
                PlaybackGlassCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle(isOn: $subtitleTranslate) {
                            Label("用助手翻译",
                                  systemImage: "sparkles")
                        }
                        .toggleStyle(.redGreen)
                        .onChange(of: subtitleTranslate) { _, on in
                            if on { translateSubtitles() }
                        }
                        if translatingSubtitles {
                            HStack(spacing: 8) {
                                ProgressView()
                                    .tint(.white)
                                Text("助手正在翻译字幕…")
                            }
                        } else if !subtitleTranslateStatus.isEmpty {
                            Text(subtitleTranslateStatus)
                                .foregroundStyle(.white.opacity(0.72))
                        }
                        if cues.isEmpty {
                            Text("先加载外挂字幕（填地址或在线搜索），再打开翻译。内置字幕轨读不到文字，译不了。")
                                .foregroundStyle(.white.opacity(0.72))
                        }
                    }
                }
                if !cues.isEmpty {
                    PlaybackGlassSectionTitle("外挂字幕")
                    PlaybackGlassRow {
                        subtitleOffset = max(-10, subtitleOffset - 0.5)
                    } label: {
                        Text("字幕提前 0.5 秒")
                    }
                    PlaybackGlassRow {
                        subtitleOffset = min(10, subtitleOffset + 0.5)
                    } label: {
                        Text("字幕延后 0.5 秒")
                    }
                    if subtitleOffset != 0 {
                        PlaybackGlassRow {
                            subtitleOffset = 0
                        } label: {
                            Text("字幕偏移归零")
                        }
                    }
                    PlaybackGlassRow(destructive: true) {
                        cues = []
                        currentCue = ""
                        showSubtitleSheet = false
                    } label: {
                        Label("关闭字幕",
                              systemImage: "captions.bubble")
                    }
                }
            }
            .padding(22)
        }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        #endif
    }

    // MARK: - 更多原地玻璃浮层
    //
    // 点「更多」不再跳转/弹 sheet：右侧滑入一块液态玻璃
    // 浮层压在画面上，视频继续播；点浮层外或 × 关闭，
    // 电视版按遥控 Menu 键关闭。

    private func openMorePanel() {
        // 浮层开着时控件不自动收起，免得底下先消失。
        controlsHideTask?.cancel()
        #if os(tvOS)
        tvControlsHideTask?.cancel()
        #endif
        withAnimation(.spring(response: 0.32,
                              dampingFraction: 0.86)) {
            showMorePanel = true
        }
    }

    private func closeMorePanel() {
        withAnimation(.spring(response: 0.32,
                              dampingFraction: 0.86)) {
            showMorePanel = false
        }
        #if os(iOS)
        pokeControls()
        #elseif os(tvOS)
        pokeTVControls()
        #endif
    }

    @ViewBuilder
    private var morePanelOverlay: some View {
        if showMorePanel {
            GeometryReader { geo in
                ZStack(alignment: .trailing) {
                    // 轻压暗画面突出浮层；点外面关闭。
                    // 底透明：只压一点，视频画面透出来。
                    Color.black.opacity(0.12)
                        .ignoresSafeArea()
                        .onTapGesture { closeMorePanel() }
                    morePanelCard(
                        width: min(360, max(280,
                                            geo.size.width * 0.42)),
                        maxHeight: max(240, geo.size.height - 32))
                        .padding(.trailing, 14)
                        .padding(.vertical, 16)
                        .transition(.move(edge: .trailing)
                            .combined(with: .opacity))
                }
            }
            .transition(.opacity)
            #if os(tvOS) || os(macOS)
            .onExitCommand { closeMorePanel() }
            #endif
        }
    }

    private func morePanelCard(width: CGFloat,
                               maxHeight: CGFloat) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("设置")
                    .font(.headline)
                Spacer()
                Button { closeMorePanel() } label: {
                    Image(systemName: "xmark")
                        .font(.subheadline.weight(.bold))
                        .frame(width: 32, height: 32)
                        .background(Color.white.opacity(0.16),
                                    in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭设置")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // 照参考视频：顶部方块快捷键，
                    // 下面一张列表卡逐行进子功能。
                    settingsTiles
                    settingsList
                    if !isLive, showSkipSettings {
                        morePanelSkip
                    }
                    morePanelQuality
                    VStack(alignment: .leading, spacing: 10) {
                        moreSectionTitle("陪看")
                        Toggle("陪看悄悄话", isOn: $companionWhisper)
                            .toggleStyle(.redGreen)
                    }
                }
                .padding(16)
            }
        }
        .frame(width: width)
        .frame(maxHeight: maxHeight)
        .foregroundStyle(.white)
        // 底透明毛玻璃：clear 清透档，底下视频直接透出来；
        // 只压一层很淡黑底保白字可读，不再 strong 实底。
        .background(Color.black.opacity(0.10),
                    in: RoundedRectangle(cornerRadius: 26,
                                         style: .continuous))
        .liquidGlass(cornerRadius: 26, onDark: true, clear: true)
        .shadow(color: .black.opacity(0.45), radius: 24, y: 10)
    }

    /// 设置面板顶部方块：智能补帧（开关）/视频信息/
    /// 喜欢/助手/画中画/投屏，选中白底黑字（照视频）。
    private var settingsTiles: some View {
        LazyVGrid(columns: Array(
            repeating: GridItem(.flexible(), spacing: 10),
            count: 3), spacing: 10) {
            settingsTile("智能补帧", icon: "wand.and.stars",
                         selected: frameInterpolation) {
                frameInterpolation.toggle()
            }
            Menu {
                Section("线路信息") {
                    ForEach(lineInfoRows) { row in
                        Label("\(row.label) \(row.value)",
                              systemImage: row.icon)
                    }
                }
            } label: {
                settingsTileLabel("视频信息",
                                  icon: "info.circle.fill",
                                  selected: false)
            }
            .buttonStyle(.plain)
            if vodItem != nil {
                settingsTile(progressFavoriteOn ? "已喜欢" : "喜欢",
                             icon: "heart.fill",
                             selected: progressFavoriteOn) {
                    if let vodItem {
                        store.toggleFavorite(vodItem)
                    }
                }
            }
            settingsTile(companion ? "退出陪看" : "叫 Muse 陪看",
                         icon: "person.crop.circle.fill",
                         selected: companion) {
                withAnimation { companion.toggle() }
                if !companion { whisperText = "" }
                syncPresence()
                closeMorePanel()
            }
            settingsTile("画中画", icon: "pip.enter",
                         selected: false) {
                closeMorePanel()
                startPictureInPicture()
            }
            #if os(iOS)
            ZStack {
                settingsTileLabel("投屏",
                                  icon: "airplayvideo",
                                  selected: false)
                AirPlayRoutePicker()
                    .frame(width: 44, height: 44)
                    .opacity(0.9)
            }
            .accessibilityLabel("投屏 AirPlay")
            #endif
        }
    }

    private func settingsTileLabel(_ title: String,
                                   icon: String,
                                   selected: Bool) -> some View {
        VStack(spacing: 7) {
            Image(systemName: icon)
                .font(.title3.weight(.semibold))
            Text(title)
                .font(.caption.weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .foregroundStyle(selected ? Color.black : Color.white)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .background(selected ? Color.white
                    : Color.white.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 16,
                                         style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 16,
                                       style: .continuous))
    }

    private func settingsTile(_ title: String, icon: String,
                              selected: Bool,
                              action: @escaping () -> Void)
        -> some View {
        Button(action: action) {
            settingsTileLabel(title, icon: icon,
                              selected: selected)
        }
        .buttonStyle(.plain)
    }

    /// 设置列表行：彩色图标 + 主字 + 当前值 + 箭头。
    private func settingsRow(_ title: String, icon: String,
                             color: Color, value: String,
                             action: @escaping () -> Void)
        -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(color)
                    .frame(width: 28)
                Text(title)
                    .foregroundStyle(.white)
                Spacer()
                Text(value)
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white.opacity(0.4))
            }
            .padding(.vertical, 13)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// 设置列表（照参考视频顺序）：片源与画质/字幕/
    /// 音轨/弹幕/画面/跳过片头片尾/选集/播放内核。
    private var settingsList: some View {
        VStack(spacing: 0) {
            Menu {
                resolutionMenuItems
            } label: {
                settingsRowLabel("片源与画质", icon: "4k.tv.fill",
                                 color: .purple,
                                 value: currentResolutionLabel)
            }
            .buttonStyle(.plain)
            settingsDivider
            settingsRow("字幕", icon: "captions.bubble.fill",
                        color: .orange,
                        value: cues.isEmpty ? "关" : "已加载") {
                closeMorePanel()
                DispatchQueue.main.asyncAfter(
                    deadline: .now() + 0.2) {
                    showSubtitleSheet = true
                }
            }
            settingsDivider
            settingsRow("音轨", icon: "waveform",
                        color: .pink, value: "") {
                closeMorePanel()
                DispatchQueue.main.asyncAfter(
                    deadline: .now() + 0.2) {
                    showAudioTrackSheet = true
                }
            }
            settingsDivider
            settingsRow("弹幕", icon: "text.bubble.fill",
                        color: .cyan,
                        value: danmaku.isEmpty ? "关" : "已加载") {
                closeMorePanel()
                DispatchQueue.main.asyncAfter(
                    deadline: .now() + 0.2) {
                    showDanmakuPrompt = true
                }
            }
            settingsDivider
            Menu {
                ForEach(VideoAspectMode.menuOrder, id: \.self) {
                    mode in
                    Button { setAspectMode(mode) } label: {
                        if mode == aspectMode {
                            Label(mode.label,
                                  systemImage: "checkmark")
                        } else {
                            Text(mode.label)
                        }
                    }
                }
            } label: {
                settingsRowLabel("画面", icon: "aspectratio.fill",
                                 color: .blue,
                                 value: aspectMode.label)
            }
            .buttonStyle(.plain)
            if !isLive {
                settingsDivider
                settingsRow("跳过片头片尾",
                            icon: "forward.end.alt.fill",
                            color: .green,
                            value: skipIntro > 0 || skipOutro > 0
                                ? "已设置" : "未设置") {
                    withAnimation { showSkipSettings.toggle() }
                }
            }
            #if os(iOS)
            if canSwipeEpisodes {
                settingsDivider
                settingsRow("选集", icon: "list.bullet",
                            color: .indigo, value: "") {
                    closeMorePanel()
                    DispatchQueue.main.asyncAfter(
                        deadline: .now() + 0.25) {
                        openEpisodePanel()
                    }
                }
            }
            #endif
            settingsDivider
            settingsRow("播放内核", icon: "cpu.fill",
                        color: .teal,
                        value: kernelDecision.badgeText) {
                closeMorePanel()
                DispatchQueue.main.asyncAfter(
                    deadline: .now() + 0.2) {
                    showKernelInfo = true
                }
            }
            if onPrevious != nil || onEnded != nil || isLive {
                settingsDivider
                HStack(spacing: 10) {
                    if isLive {
                        settingsStepButton("上一台",
                                           icon: "chevron.up") {
                            onLiveChannelStep?(-1)
                        }
                        settingsStepButton("下一台",
                                           icon: "chevron.down") {
                            onLiveChannelStep?(1)
                        }
                    } else {
                        if onPrevious != nil {
                            settingsStepButton(
                                "上一集",
                                icon: "backward.end.fill") {
                                onPrevious?()
                            }
                        }
                        if onEnded != nil {
                            settingsStepButton(
                                "下一集",
                                icon: "forward.end.fill") {
                                onEnded?()
                            }
                        }
                    }
                }
                .padding(.vertical, 10)
            }
        }
        .padding(.horizontal, 14)
        .background(Color.white.opacity(0.08),
                    in: RoundedRectangle(cornerRadius: 20,
                                         style: .continuous))
    }

    private var settingsDivider: some View {
        Divider().overlay(Color.white.opacity(0.12))
    }

    private func settingsRowLabel(_ title: String,
                                  icon: String, color: Color,
                                  value: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.body.weight(.semibold))
                .foregroundStyle(color)
                .frame(width: 28)
            Text(title)
                .foregroundStyle(.white)
            Spacer()
            Text(value)
                .foregroundStyle(.white.opacity(0.55))
                .lineLimit(1)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(.white.opacity(0.4))
        }
        .padding(.vertical, 13)
        .contentShape(Rectangle())
    }

    private func settingsStepButton(
        _ title: String, icon: String,
        action: @escaping () -> Void) -> some View {
        Button {
            closeMorePanel()
            action()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.caption.weight(.bold))
                Text(title)
                    .font(.subheadline.weight(.bold))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(Color.white.opacity(0.12),
                        in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func moreSectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.bold))
            .foregroundStyle(.white.opacity(0.55))
    }

    private func moreRow(_ title: String, _ icon: String,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .frame(width: 26)
                Text(title)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white.opacity(0.45))
            }
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// 弹幕、陪看、播放核、上下集、直播换台。
    private var morePanelActions: some View {
        VStack(alignment: .leading, spacing: 2) {
            moreSectionTitle("播放")
            moreRow(danmaku.isEmpty ? "加载弹幕" : "弹幕已加载",
                    danmaku.isEmpty
                        ? "text.bubble" : "text.bubble.fill") {
                closeMorePanel()
                DispatchQueue.main.asyncAfter(
                    deadline: .now() + 0.2) {
                    showDanmakuPrompt = true
                }
            }
            moreSectionTitle("音画与陪看")
                .padding(.top, 10)
            moreRow(companion ? "退出陪看" : "叫 Muse 陪看",
                    "person.crop.circle") {
                withAnimation { companion.toggle() }
                if !companion { whisperText = "" }
                syncPresence()
                closeMorePanel()
            }
            moreRow("播放核：\(kernelDecision.badgeText)",
                    "bolt.fill") {
                closeMorePanel()
                DispatchQueue.main.asyncAfter(
                    deadline: .now() + 0.2) {
                    showKernelInfo = true
                }
            }
            if onPrevious != nil {
                moreRow("上一集", "backward.end.fill") {
                    closeMorePanel()
                    onPrevious?()
                }
            }
            if onEnded != nil, !isLive {
                moreRow("下一集", "forward.end.fill") {
                    closeMorePanel()
                    onEnded?()
                }
            }
            if isLive {
                moreRow("上一频道", "chevron.up") {
                    closeMorePanel()
                    onLiveChannelStep?(-1)
                }
                moreRow("下一频道", "chevron.down") {
                    closeMorePanel()
                    onLiveChannelStep?(1)
                }
            }
        }
    }

    // 以下功能从设置移到播放控件：边看边调，
    // 不用退出播放去设置里找。
    private var morePanelSkip: some View {
        VStack(alignment: .leading, spacing: 12) {
            moreSectionTitle("片头片尾")
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("跳过片头")
                    Spacer()
                    Text(skipIntro > 0
                         ? "前 \(Int(skipIntro)) 秒" : "关")
                        .foregroundStyle(.white.opacity(0.6))
                }
                #if os(tvOS)
                TVStepper(value: $skipIntro,
                          range: 0...180, step: 5)
                #else
                Slider(value: $skipIntro, in: 0...180, step: 5)
                    .tint(.white)
                #endif
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("跳过片尾")
                    Spacer()
                    Text(skipOutro > 0
                         ? "提前 \(Int(skipOutro)) 秒连播" : "关")
                        .foregroundStyle(.white.opacity(0.6))
                }
                #if os(tvOS)
                TVStepper(value: $skipOutro,
                          range: 0...180, step: 5)
                #else
                Slider(value: $skipOutro, in: 0...180, step: 5)
                    .tint(.white)
                #endif
            }
        }
    }

    private var morePanelQuality: some View {
        VStack(alignment: .leading, spacing: 12) {
            moreSectionTitle("画质增强 · 下次播放生效")
            moreMenuRow("HDR 动态映射", selection: $hdrToneMapping,
                        options: [("auto", "自动"), ("on", "开"),
                                  ("off", "关")])
            moreMenuRow("HDR 增强层", selection: $hdrEnhancement,
                        options: [("auto", "自动"), ("on", "开"),
                                  ("off", "关")])
            moreMenuRow("音频首选语言",
                        selection: $preferredAudioLanguage,
                        options: [("default", "媒体默认"),
                                  ("zh", "中文"), ("yue", "粤语"),
                                  ("en", "英文"), ("ja", "日文"),
                                  ("ko", "韩文")])
            Toggle("SDR 转 HDR（Beta）", isOn: Binding(
                get: { sdrToHDRBeta },
                set: { sdrToHDRBeta = $0
                       if $0 { hdrToSDRBeta = false } }))
                .toggleStyle(.redGreen)
            Toggle("HDR 转 SDR（Beta）", isOn: Binding(
                get: { hdrToSDRBeta },
                set: { hdrToSDRBeta = $0
                       if $0 { sdrToHDRBeta = false } }))
                .toggleStyle(.redGreen)
            Toggle("视频补帧", isOn: $frameInterpolation)
                .toggleStyle(.redGreen)
        }
    }

    /// 浮层里的选项行：右边小胶囊显示当前值，点开选。
    private func moreMenuRow(
        _ title: String, selection: Binding<String>,
        options: [(String, String)]) -> some View {
        HStack(spacing: 10) {
            Text(title)
            Spacer()
            Menu {
                ForEach(options.indices, id: \.self) { index in
                    Button {
                        selection.wrappedValue = options[index].0
                    } label: {
                        if selection.wrappedValue == options[index].0 {
                            Label(options[index].1,
                                  systemImage: "checkmark")
                        } else {
                            Text(options[index].1)
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(options.first {
                        $0.0 == selection.wrappedValue
                    }?.1 ?? selection.wrappedValue)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption2.weight(.bold))
                }
                .font(.subheadline)
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.white.opacity(0.16),
                            in: Capsule())
                .contentShape(Capsule())
            }
        }
        .padding(.vertical, 2)
    }

    /// 拆系统核：时间观察者/播完观察者一起摘掉，
    /// 重连/换核/退出共用，不留旧观察者误触发。
    private func teardownSystemPlayer() {
        if let timeObserver {
            player?.removeTimeObserver(timeObserver)
        }
        timeObserver = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        endObserver = nil
        // 真释放：取消在途 seek、摘掉当前 item 让旧流
        // 停下载，不留两个播放器叠加抢带宽/解码。
        player?.currentItem?.cancelPendingSeeks()
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        preloadedAsset = nil
    }

    private func stop() {
        // 退出即记全程进度：三核都记（外核没有系统
        // player，旧版只记系统核，VLC/强核退出丢最后
        // 一段），并立即落盘不靠 30 秒节流/切后台。
        if let vodItem, let episode {
            let position = player?.currentTime().seconds
                ?? nowSeconds
            if position.isFinite, position > 5 {
                store.recordProgress(
                    item: vodItem, episode: episode,
                    position: position,
                    duration: durationSeconds, headers: headers
                )
            }
        }
        store.flushPendingSaves()
        teardownSystemPlayer()
    }
}

// MARK: - iOS 播放控件层 + 内核选择
//
// 苹果原生式控件（用户 2026-12-24：一排带字胶囊太
// 乱）：中央后退10/播放暂停/快进10 纯白图标无圆底，
// 底部进度条上方一行纯图标，不常用的收进「…」菜单，
// 顶部只留返回/标题，右下「剧集」键不动。
// 4 秒无操作自动收起，暂停时常显。

extension PlayerView {
    @ViewBuilder
    var playerControlsOverlay: some View {
        #if os(iOS)
        GeometryReader { geo in
            ZStack {
                // 点按层：单击显隐控件，双击左右快退/快进。
                // 左边缘留 28pt 不盖：给系统边缘滑动返回让路，
                // 否则整屏 DragGesture 会把滑动返回也吃掉。
                Color.clear
                    .contentShape(Rectangle())
                    .padding(.leading, 28)
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            // 触摸调节：左半屏竖滑调声音、
                            // 右半屏竖滑调亮度（上滑变大）。
                            // 锁定/选集开着时不抢手势，
                            // 选集条自己左右滑。
                            guard !controlsLocked,
                                  !showEpisodePanel
                            else { return }
                            if touchAdjustKind == nil {
                                guard TouchAdjustLogic
                                    .isAdjustDrag(
                                        translationWidth: value
                                            .translation.width,
                                        translationHeight: value
                                            .translation.height)
                                else { return }
                                let kind = TouchAdjustLogic
                                    .kind(
                                        startX: value
                                            .startLocation.x + 28,
                                        width: geo.size.width)
                                touchAdjustKind = kind
                                touchAdjustStartValue = kind
                                    == .volume
                                    ? Double(AVAudioSession
                                        .sharedInstance()
                                        .outputVolume)
                                    : Double(UIScreen.main
                                        .brightness)
                                touchAdjustHideTask?.cancel()
                            }
                            guard let kind = touchAdjustKind
                            else { return }
                            let adjusted = TouchAdjustLogic
                                .value(
                                    start: touchAdjustStartValue,
                                    translationHeight: value
                                        .translation.height,
                                    containerHeight: geo.size
                                        .height,
                                    kind: kind)
                            touchAdjustValue = adjusted
                            if kind == .volume {
                                systemVolume = adjusted
                            } else {
                                screenBrightness = adjusted
                                UIScreen.main.brightness =
                                    CGFloat(adjusted)
                            }
                        }
                        .onEnded { value in
                            // 调节松手：胶囊停 0.8 秒收起，
                            // 不当单击显隐控件。
                            if touchAdjustKind != nil {
                                touchAdjustHideTask?.cancel()
                                touchAdjustHideTask = Task {
                                    @MainActor in
                                    try? await Task.sleep(
                                        for: .milliseconds(800))
                                    guard !Task.isCancelled
                                    else { return }
                                    withAnimation(
                                        .easeOut(duration: 0.2)) {
                                        touchAdjustKind = nil
                                    }
                                }
                                // 调节也算操作：控件露着就
                                // 重新计时，别刚松手就收；
                                // 已收起的不叫出来。
                                if showControls {
                                    pokeControls()
                                }
                                return
                            }
                            // 选集开着时：下滑收起，轻点
                            // 选集条外的画面也收起；其余
                            // 仍是单击显隐/双击快进快退。
                            let swipe = EpisodeSwipeLogic.action(
                                translationWidth:
                                    value.translation.width,
                                translationHeight:
                                    value.translation.height,
                                panelOpen: showEpisodePanel,
                                canOpen: false)
                            switch swipe {
                            case .openEpisodes:
                                openEpisodePanel()
                            case .closeEpisodes:
                                closeEpisodePanel()
                            case .none:
                                if showEpisodePanel,
                                   abs(value.translation.width)
                                    + abs(value.translation.height)
                                    < 12 {
                                    closeEpisodePanel()
                                    return
                                }
                                handlePlayerTap(
                                    x: value.location.x + 28,
                                    width: geo.size.width,
                                    moved: abs(
                                        value.translation.width)
                                        + abs(value
                                            .translation.height))
                            }
                        })
                if controlsLocked {
                    // 锁定后只剩左边一颗解锁圆钮（照参考
                    // 视频锁定键位置），不挡画面。
                    HStack {
                        Button {
                            controlsLocked = false
                            pokeControls()
                        } label: {
                            Image(systemName: "lock.fill")
                                .font(.system(
                                    size: controlsLayout.isLarge
                                        ? 22 : 18,
                                    weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(
                                    width: controlsLayout.lockButton,
                                    height: controlsLayout.lockButton)
                                .background(Color.black.opacity(
                                    controlsLayout.fillOpacity),
                                            in: Circle())
                                .overlay(Circle().strokeBorder(
                                    Color.white.opacity(0.28),
                                    lineWidth: 1))
                                .contentShape(Circle())
                        }
                        .buttonStyle(.droplet)
                        .accessibilityLabel("解锁控件")
                        Spacer()
                    }
                    .padding(.leading, controlsLayout.edgeInset)
                } else if showControls {
                    VStack(spacing: 0) {
                        Spacer()
                        // 竖屏视频块矮，中间三键留在
                        // 视频块里居中；横屏在下面按
                        // 整幅画面正中单独定位（旧版
                        // 固定顶部间距把播放键顶到
                        // 画面上方，2026-12-25 真机反馈）。
                        if effectivePortrait,
                           !showEpisodePanel {
                            centerControlsRow
                            Spacer()
                        }
                        bottomControls
                    }
                    // 收起/露出淡入淡出，不硬跳。
                    .transition(.opacity)
                }
                // 横屏中间键：-10/大播放键/+10 在
                // 整幅画面正中，左边锁定、右边跳过
                // 片头。选集条打开时 iPad 高屏照常
                // 露（A 款效果图），手机横屏矮屏
                // 让位免得和选集条挤在一起。
                if showControls, !controlsLocked,
                   !effectivePortrait,
                   !showEpisodePanel || geo.size.height >= 560 {
                    centerControlsRow
                        .transition(.opacity)
                }
                // 触摸调节胶囊：小透明、不挡画面，
                // 图标 + 百分比 + 细进度条。
                if let kind = touchAdjustKind {
                    VStack(spacing: 7) {
                        Image(systemName: kind == .volume
                              ? (touchAdjustValue <= 0.01
                                 ? "speaker.slash.fill"
                                 : "speaker.wave.2.fill")
                              : "sun.max.fill")
                            .font(.title3.weight(.semibold))
                        Text("\(TouchAdjustLogic.percent(touchAdjustValue))%")
                            .font(.subheadline
                                .monospacedDigit().weight(.bold))
                        Capsule()
                            .fill(Color.white.opacity(0.25))
                            .frame(width: 72, height: 4)
                            .overlay(alignment: .leading) {
                                Capsule()
                                    .fill(Color.white)
                                    .frame(
                                        width: 72 * touchAdjustValue,
                                        height: 4)
                            }
                    }
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.5),
                            radius: 3)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 14)
                    .playerDropletCapsule(selected: false)
                    .allowsHitTesting(false)
                    .transition(.opacity)
                }
                // 隐藏的系统音量设定器（左滑写整机音量）。
                SystemVolumeSetter(value: $systemVolume)
                    .frame(width: 1, height: 1)
                    .opacity(0.01)
                    .allowsHitTesting(false)
                // 透明横滑选集条压在进度条上方；
                // 转回竖屏信息页不露（下方已有选集）。
                if showEpisodePanel, !effectivePortrait {
                    episodePanel(container: geo.size)
                        .transition(.move(edge: .bottom)
                            .combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.38,
                               dampingFraction: 0.86),
                       value: showEpisodePanel)
            // 双指捏合放大画面（1–3 倍），捏回 1 倍自动吸附
            // 原样；与单击显隐/双击快进并行不打架（捏合位移
            // 大，单击判定 moved<12 不会误触）。
            .simultaneousGesture(
                MagnificationGesture()
                    .onChanged { value in
                        if pinchBaseScale == nil {
                            pinchBaseScale = pinchScale
                        }
                        let base = pinchBaseScale ?? 1
                        pinchScale = min(max(base * value, 1), 3)
                    }
                    .onEnded { _ in
                        pinchBaseScale = nil
                        if pinchScale < 1.05 {
                            withAnimation(.easeOut(duration: 0.2)) {
                                pinchScale = 1
                            }
                        } else {
                            showPlayerToast(String(
                                format: "放大 %.1f×", pinchScale))
                        }
                        pokeControls()
                    })
        }
        #else
        EmptyView()
        #endif
    }

    #if os(tvOS)
    /// tvOS 版亲手起播（iOS 版在下方条件块里）：
    /// 开闸后系统核现建、外核现渲染，看门狗计时。
    func beginManualPlay() {
        guard awaitingManualPlay else { return }
        manualPlayStarted = true
        userPaused = false
        vlcPlaying = true
        isPlaying = true
        resetRecoveryState()
        resetWatchdogTimers()
        setBuffering(true)
        if !useExternalKernel {
            start()
        }
        syncPresence()
    }
    #endif

    #if os(iOS)
    /// 中间一排（照参考视频）：左锁定圆钮，中间
    /// -10/大播放暂停/+10 深色圆钮，右「跳过片头」
    /// 胶囊（只在片头段露）。竖屏视频块矮，只留中间
    /// 三键并略缩小，锁定/跳过不挤画面。
    private var centerControlsRow: some View {
        // 中间三键独立居中，锁定/跳过片头分居
        // 左右不参与排版——旧版三者同排，右边
        // 胶囊比左边圆钮宽，把播放键挤偏左。
        ZStack {
            centerControls
            if !effectivePortrait, !isNarrowWindow {
                HStack(spacing: 0) {
                    Button {
                        controlsLocked = true
                        controlsHideTask?.cancel()
                    } label: {
                        Image(systemName: "lock.open.fill")
                            .font(.system(
                                size: controlsLayout.isLarge
                                    ? 22 : 18,
                                weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(
                                width: controlsLayout.lockButton,
                                height: controlsLayout.lockButton)
                            .background(Color.black.opacity(
                                controlsLayout.fillOpacity),
                                        in: Circle())
                            .overlay(Circle().strokeBorder(
                                Color.white.opacity(
                                    controlsLayout.borderOpacity),
                                lineWidth: 1))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.droplet)
                    .accessibilityLabel("锁定控件")
                    Spacer()
                    // 跳过片头：设了片头秒数跳到那一点，
                    // 没设快进 90 秒；过了片头段自动消失。
                    if !isLive, nowSeconds < (skipIntro > 0
                            ? skipIntro : 180) {
                        Button {
                            seekAbsolute(skipIntro > 0
                                ? skipIntro : nowSeconds + 90)
                            pokeControls()
                        } label: {
                            Text("跳过片头")
                                .font(.system(
                                    size: controlsLayout
                                        .bottomFontSize,
                                    weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(
                                    width: controlsLayout.skipWidth,
                                    height: controlsLayout
                                        .skipHeight)
                                .background(Color.black.opacity(
                                    controlsLayout.fillOpacity),
                                            in: Capsule())
                                .overlay(Capsule().strokeBorder(
                                    Color.white.opacity(
                                        controlsLayout
                                            .borderOpacity),
                                    lineWidth: 1))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.droplet)
                        .accessibilityLabel("跳过片头")
                    } else {
                        Color.clear.frame(
                            width: controlsLayout.skipWidth,
                            height: controlsLayout.skipHeight)
                    }
                }
                .padding(.horizontal, controlsLayout.edgeInset)
            }
        }
    }

    /// 中心键图标看真实播放意图：已经出画面且用户
    /// 没暂停就是暂停标，哪怕此刻在缓冲/外核状态
    /// 回报慢一拍，也不能在播放时露三角播放标
    /// （2026-12-27 真机反馈）。
    private var showsPauseIcon: Bool {
        isPlaying
            || (hasStartedPlayback && !userPaused
                && !awaitingManualPlay)
    }

    private var centerControls: some View {
        HStack(spacing: controlsLayout.centerSpacing) {
            Button { seekRelative(-10); pokeControls() } label: {
                Image(systemName: "gobackward.10")
                    .font(.system(size: controlsLayout.centerSideIconSize,
                                  weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: controlsLayout.centerSideButton,
                           height: controlsLayout.centerSideButton)
                    .background(Color.black.opacity(controlsLayout.fillOpacity),
                                in: Circle())
                    .overlay(Circle().strokeBorder(
                        Color.white.opacity(controlsLayout.borderOpacity), lineWidth: 1))
                    .contentShape(Circle())
            }
            .buttonStyle(.droplet)
            .accessibilityLabel("快退 10 秒")
            Button { togglePlayPause() } label: {
                Image(systemName: showsPauseIcon
                      ? "pause.fill" : "play.fill")
                    .font(.system(size: controlsLayout.centerPlayIconSize,
                                  weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: controlsLayout.centerPlayButton,
                           height: controlsLayout.centerPlayButton)
                    .background(Color.black.opacity(controlsLayout.fillOpacity),
                                in: Circle())
                    .overlay(Circle().strokeBorder(
                        Color.white.opacity(controlsLayout.borderOpacity), lineWidth: 1))
                    .contentShape(Circle())
            }
            .buttonStyle(.droplet)
            .accessibilityLabel(showsPauseIcon ? "暂停" : "播放")
            Button { seekRelative(10); pokeControls() } label: {
                Image(systemName: "goforward.10")
                    .font(.system(size: controlsLayout.centerSideIconSize,
                                  weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: controlsLayout.centerSideButton,
                           height: controlsLayout.centerSideButton)
                    .background(Color.black.opacity(controlsLayout.fillOpacity),
                                in: Circle())
                    .overlay(Circle().strokeBorder(
                        Color.white.opacity(controlsLayout.borderOpacity), lineWidth: 1))
                    .contentShape(Circle())
            }
            .buttonStyle(.droplet)
            .accessibilityLabel("快进 10 秒")
        }
        .shadow(color: .black.opacity(0.4), radius: 8)
        // 竖屏页视频块矮，中央键略缩小不挤进度条。
        .scaleEffect(effectivePortrait || isNarrowWindow ? 0.82 : 1)
    }

    /// 底部（照参考视频重排）：上面一行右边信息小牌
    /// （内核/网速，拿不到不显示）
    /// + 下一集·选集胶囊 + 倍速胶囊
    /// + 回竖屏键；最底进度行当前时间在左端、
    /// 总时长在右端最后边（2026-12-26 用户定版，
    /// 不再挤在左下时间胶囊里）。竖屏信息页只留进度条一行，
    /// 功能在下方信息区。选集条打开时胶囊行照常
    /// 露，选集条压在胶囊行和进度条上方。
    private var bottomControls: some View {
        VStack(spacing: 8) {
            if effectivePortrait {
                portraitProgressRow
            } else {
                fullscreenCapsuleRow
                if !isLive && durationSeconds > 0 {
                    progressTimeRow
                }
            }
        }
        .padding(.horizontal, effectivePortrait
                 ? 16 : controlsLayout.edgeInset)
        .padding(.top, 16)
        .padding(.bottom, effectivePortrait
                 ? 10 : controlsLayout.bottomInset)
        .background(
            LinearGradient(colors: [.clear, .black.opacity(0.55)],
                           startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false))
    }

    /// 进度行：当前时间左端、进度条中间、
    /// 总时长右端最后边，单行不挤。
    private var progressTimeRow: some View {
        HStack(spacing: 10) {
            progressTimeLabel(timeText(scrubValue ?? nowSeconds))
            progressSlider
            progressTimeLabel(timeText(durationSeconds))
        }
        .font(.subheadline.monospacedDigit().weight(.semibold))
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.55), radius: 3)
    }

    private func progressTimeLabel(_ text: String) -> some View {
        Text(text)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
    }

    /// 竖屏页底部：当前时间 + 进度条 + 总时长
    /// + 放大（横屏）键在进度条右边最后
    /// （2026-12-27 用户定版，不放左边）。
    @ViewBuilder
    private var portraitProgressRow: some View {
        if !isLive && durationSeconds > 0 {
            HStack(spacing: 10) {
                progressTimeLabel(
                    timeText(scrubValue ?? nowSeconds))
                progressSlider
                progressTimeLabel(timeText(durationSeconds))
                portraitFullscreenButton
            }
            .font(.subheadline.monospacedDigit().weight(.semibold))
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.55), radius: 3)
        } else {
            HStack {
                Spacer()
                portraitFullscreenButton
            }
            .foregroundStyle(.white)
        }
    }

    private var progressSlider: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                // 效果图同款进度条外观：5pt 轨道 +
                // 白色已播段 + 22pt 圆钮。拖动走下面
                // 自绘手势（旧版透明 Slider 透明度太低
                // 系统不接触摸，2026-12-26 拖不动）。
                Capsule()
                    .fill(Color.white.opacity(0.32))
                    .frame(height: controlsLayout
                        .progressTrackHeight)
                Capsule()
                    .fill(Color.white)
                    .frame(
                        width: max(
                            controlsLayout.progressThumb,
                            geo.size.width * progressFraction),
                        height: controlsLayout
                            .progressTrackHeight)
                Circle()
                    .fill(Color.white)
                    .frame(width: controlsLayout.progressThumb,
                           height: controlsLayout.progressThumb)
                    .offset(x: min(
                        max(0,
                            geo.size.width * progressFraction
                                - controlsLayout.progressThumb / 2),
                        max(0, geo.size.width
                            - controlsLayout.progressThumb)))
                    .shadow(color: .black.opacity(0.35),
                            radius: 3)
            }
            .frame(maxWidth: .infinity,
                   maxHeight: .infinity,
                   alignment: .leading)
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let target = ProgressScrubLogic
                            .seconds(
                                locationX: value.location.x,
                                trackWidth: geo.size.width,
                                duration: durationSeconds)
                        isScrubbing = true
                        lastScrubTouchAt = Date()
                        scrubValue = target
                        scrubThumbnails.request(
                            urlString: urlString,
                            headers: headers,
                            seconds: target,
                            duration: durationSeconds)
                    }
                    .onEnded { _ in
                        isScrubbing = false
                        scrubThumbnails.cancelPending()
                        if let target = scrubValue {
                            seekAbsolute(target)
                            scrubValue = nil
                        }
                        pokeControls()
                    })
            .accessibilityLabel("播放进度")
            .accessibilityValue(
                timeText(scrubValue ?? nowSeconds))
            .overlay(alignment: .topLeading) {
                if isScrubbing {
                    scrubPreview(trackWidth: geo.size.width)
                        .offset(y: -132)
                }
            }
        }
        .frame(height: ProgressScrubLogic.hitHeight)
    }

    private var progressFraction: CGFloat {
        guard durationSeconds > 0 else { return 0 }
        return CGFloat(min(max(
            (scrubValue ?? nowSeconds) / durationSeconds,
            0), 1))
    }

    /// 信息小牌：内核/网速，拿不到不编。分辨率
    /// 胶囊已去掉（2026-12-26 用户定版），档位
    /// 只在齿轮设置「片源与画质」里看和切换，
    /// 底行不再重复显示。
    private var infoChips: [String] {
        var chips: [String] = []
        chips.append(kernelDecision.badgeText)
        if let trafficSpeed {
            chips.append(NetworkSpeed.format(
                bytesPerSecond: trafficSpeed))
        }
        return chips
    }

    private func bottomCapsule<Content: View>(
        @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 6) { content() }
            .font(.system(size: controlsLayout.bottomFontSize,
                          weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal,
                     controlsLayout.isLarge ? 18 : 14)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .frame(height: controlsLayout
                .bottomCapsuleHeight)
            .background(Color.black.opacity(
                controlsLayout.fillOpacity),
                        in: Capsule())
            .overlay(Capsule().strokeBorder(
                Color.white.opacity(
                    controlsLayout.borderOpacity), lineWidth: 1))
            .contentShape(Capsule())
    }

    private var fullscreenCapsuleRow: some View {
        HStack(spacing: controlsLayout.bottomSpacing) {
            // 左：直播露「直播」胶囊；点播时间已移到
            // 进度行两端，左下不再放时间胶囊。
            if isLive {
                bottomCapsule {
                    Image(systemName: "dot.radiowaves.left.and.right")
                        .font(.caption.weight(.bold))
                    Text("直播")
                }
            }
            Spacer()
            // 右：信息小牌，窄屏只露内核不挤胶囊。
            ForEach(Array(infoChips.enumerated()),
                    id: \.offset) { index, chip in
                if !isNarrowWindow,
                       windowSize.width >= 1000 || index == 0 {
                    Text(chip)
                        .font(.system(
                            size: controlsLayout.chipFontSize,
                            weight: .semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize(horizontal: true,
                                   vertical: false)
                        .foregroundStyle(.white)
                        .padding(.horizontal,
                                 controlsLayout.isLarge ? 14 : 10)
                        .frame(minHeight: controlsLayout
                            .chipHeight)
                        .background(Color.black.opacity(
                            controlsLayout.fillOpacity),
                                    in: Capsule())
                        .overlay(Capsule().strokeBorder(
                            Color.white.opacity(
                                controlsLayout.borderOpacity),
                            lineWidth: 1))
                }
            }
            if isLive {
                if onLiveChannelStep != nil {
                    bottomCapsule {
                        Button { onLiveChannelStep?(-1)
                            pokeControls() } label: {
                            Image(systemName: "chevron.up")
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("上一台")
                        Rectangle()
                            .fill(Color.white.opacity(0.3))
                            .frame(width: 1, height: 16)
                        Button { onLiveChannelStep?(1)
                            pokeControls() } label: {
                            Image(systemName: "chevron.down")
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("下一台")
                    }
                }
            } else if !isNarrowWindow,
                      canSwipeEpisodes || onEnded != nil {
                // 下一集 + 选集一个胶囊两个区（照视频）。
                bottomCapsule {
                    if onEnded != nil {
                        Button { onEnded?(); pokeControls() }
                            label: {
                            Text("下一集")
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("下一集")
                        Rectangle()
                            .fill(Color.white.opacity(0.3))
                            .frame(width: 1, height: 16)
                    }
                    if canSwipeEpisodes {
                        Button {
                            if showEpisodePanel {
                                closeEpisodePanel()
                            } else {
                                openEpisodePanel()
                            }
                        } label: {
                            Text("选集")
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(showEpisodePanel
                            ? "收起选集" : "打开选集")
                    }
                }
            }
            // 倍速胶囊：点开选档，当前档带对勾。
            Menu {
                ForEach([0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0],
                        id: \.self) { value in
                    Button {
                        rate = value
                        if isPlaying {
                            player?.rate = Float(value)
                        }
                        pokeControls()
                    } label: {
                        if rate == value {
                            Label("\(value, specifier: "%g")×",
                                  systemImage: "checkmark")
                        } else {
                            Text("\(value, specifier: "%g")×")
                        }
                    }
                }
            } label: {
                bottomCapsule {
                    Text(rate == 1 ? "倍速"
                         : "\(rate, specifier: "%g")×")
                        .monospacedDigit()
                }
            }
            .accessibilityLabel("倍速，当前 \(String(format: "%g", rate)) 倍")
            if canReturnToPortrait {
                landscapeReturnButton
            } else {
                Button {
                    setFullscreen(!isFullscreen)
                } label: {
                    Image(systemName: isFullscreen
                          ? "arrow.down.right.and.arrow.up.left"
                          : "arrow.up.left.and.arrow.down.right")
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(width: controlsLayout.bottomCapsuleHeight,
                               height: controlsLayout.bottomCapsuleHeight)
                        .background(Color.black.opacity(
                            controlsLayout.fillOpacity),
                                    in: Circle())
                        .overlay(Circle().strokeBorder(
                            Color.white.opacity(controlsLayout.borderOpacity),
                            lineWidth: 1))
                        .contentShape(Circle())
                }
                .buttonStyle(.droplet)
                .accessibilityLabel(isFullscreen
                    ? "退出全屏" : "全屏")
            }
        }
    }

    private var progressFavoriteOn: Bool {
        vodItem.map { store.isFavorite($0) } ?? false
    }

    @ViewBuilder
    private func progressControlItem(
        _ item: PlayerProgressControl,
        diameter: CGFloat) -> some View {
        switch item {
        case .speed: speedProgressItem(diameter: diameter)
        case .resolution: resolutionProgressItem(diameter: diameter)
        case .lineInfo: lineInfoProgressItem(diameter: diameter)
        case .airPlay: airPlayProgressItem(diameter: diameter)
        case .more: moreProgressItem(diameter: diameter)
        default: progressControlButton(item, diameter: diameter)
        }
    }

    /// 圆形毛玻璃键面：键上没有字，只有图标；暂停键
    /// 白色实心黑图标，其余半透明深色白图标（效果图）。
    private func progressCircleLabel(
        icon: String, diameter: CGFloat,
        solid: Bool = false) -> some View {
        Image(systemName: icon)
            .font(.system(size: diameter * 0.42,
                          weight: .semibold))
            .foregroundStyle(solid ? Color.black : Color.white)
            .frame(width: diameter, height: diameter)
            .background(
                solid ? Color.white
                      : Color.black.opacity(0.28),
                in: Circle())
            .liquidGlass(in: Circle(), interactive: true,
                         strong: false, onDark: true)
            .overlay {
                Circle().strokeBorder(
                    Color.white.opacity(solid ? 0.9 : 0.35),
                    lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.35), radius: 4)
            .contentShape(Circle())
    }

    private func progressControlButton(
        _ item: PlayerProgressControl,
        diameter: CGFloat) -> some View {
        let title = PlayerProgressControlLogic.title(
            for: item, isLive: isLive,
            isFullscreen: isFullscreen,
            isFavorite: progressFavoriteOn,
            isPlaying: showsPauseIcon)
        return Button {
            performProgressControl(item)
            if item != .lock { pokeControls() }
        } label: {
            progressCircleLabel(
                icon: PlayerProgressControlLogic.icon(
                    for: item, isFullscreen: isFullscreen,
                    isFavorite: progressFavoriteOn,
                    isPlaying: showsPauseIcon),
                diameter: diameter,
                solid: item == .playPause)
        }
        .buttonStyle(.droplet)
        .accessibilityLabel(title)
    }

    /// 「…」菜单：画面/内核/助手/全屏收这里，
    /// 点开才看见字，圆形键上没有字。「画面」展开
    /// 四分类子菜单（放大/拉伸/自适应/原画，当前档
    /// 带对勾），点哪档切哪档，不再轮流切碰运气。
    private func moreProgressItem(
        diameter: CGFloat) -> some View {
        Menu {
            ForEach(PlayerProgressControlLogic.menuItems()) { item in
                if item == .aspect {
                    Menu {
                        ForEach(VideoAspectMode.menuOrder,
                                id: \.self) { mode in
                            Button {
                                setAspectMode(mode)
                                pokeControls()
                            } label: {
                                if mode == aspectMode {
                                    Label(mode.label,
                                          systemImage: "checkmark")
                                } else {
                                    Text(mode.label)
                                }
                            }
                        }
                    } label: {
                        Label("画面 · \(aspectMode.label)",
                              systemImage: PlayerProgressControlLogic
                                .icon(for: item,
                                      isFullscreen: isFullscreen,
                                      isFavorite: progressFavoriteOn))
                    }
                } else {
                    Button {
                        performProgressControl(item)
                        pokeControls()
                    } label: {
                        Label(PlayerProgressControlLogic.title(
                            for: item, isLive: isLive,
                            isFullscreen: isFullscreen,
                            isFavorite: progressFavoriteOn),
                            systemImage: PlayerProgressControlLogic
                                .icon(for: item,
                                      isFullscreen: isFullscreen,
                                      isFavorite: progressFavoriteOn))
                    }
                }
            }
        } label: {
            progressCircleLabel(icon: "ellipsis",
                                diameter: diameter)
        }
        .accessibilityLabel("更多")
    }

    private func performProgressControl(
        _ item: PlayerProgressControl) {
        switch item {
        case .playPause:
            togglePlayPause()
        case .previous:
            if isLive { onLiveChannelStep?(-1) }
            else { onPrevious?() }
        case .next:
            if isLive { onLiveChannelStep?(1) }
            else { onEnded?() }
        case .speed, .resolution, .lineInfo, .airPlay, .more:
            break // 倍速/分辨率/线路信息/投屏/更多走菜单。
        case .subtitles:
            showSubtitleSheet = true
        case .audioTrack:
            showAudioTrackSheet = true
        case .aspect:
            cycleAspectMode()
        case .kernel:
            showKernelInfo = true
        case .favorite:
            if let vodItem { store.toggleFavorite(vodItem) }
        case .assistant:
            showCompanionChat = true
        case .pictureInPicture:
            startPictureInPicture()
        case .lock:
            controlsLocked = true
            controlsHideTask?.cancel()
        case .fullscreen:
            setFullscreen(!isFullscreen)
        }
    }

    /// 倍速键：圆形无字图标，点开菜单选档，
    /// 当前档带对勾（菜单里才有字）。
    private func speedProgressItem(
        diameter: CGFloat) -> some View {
        Menu {
            ForEach([0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0],
                    id: \.self) { value in
                Button {
                    rate = value
                    if isPlaying { player?.rate = Float(value) }
                    pokeControls()
                } label: {
                    if rate == value {
                        Label("\(value, specifier: "%g")×",
                              systemImage: "checkmark")
                    } else {
                        Text("\(value, specifier: "%g")×")
                    }
                }
            }
        } label: {
            progressCircleLabel(
                icon: PlayerProgressControlLogic.icon(
                    for: .speed, isFullscreen: isFullscreen,
                    isFavorite: progressFavoriteOn),
                diameter: diameter)
        }
        .accessibilityLabel("倍速，当前 \(String(format: "%g", rate)) 倍")
    }

    /// 分辨率键：圆形无字图标，点开菜单选档，
    /// 只列自动 + 真档位、当前档带对勾；
    /// 单码率源只有一条流、保持原画，不假装升档。
    private func resolutionProgressItem(
        diameter: CGFloat) -> some View {
        Menu {
            resolutionMenuItems
        } label: {
            progressCircleLabel(
                icon: PlayerProgressControlLogic.icon(
                    for: .resolution, isFullscreen: isFullscreen,
                    isFavorite: progressFavoriteOn),
                diameter: diameter)
        }
        .accessibilityLabel("分辨率，当前 \(currentResolutionLabel)")
    }

    /// 线路信息行：当前线路/片源/集数/服务器/
    /// 真实分辨率/内核/网速/状态，实时组装，
    /// 拿不到的不显示、不编造。
    private var lineInfoRows: [PlaybackLineInfoRow] {
        let groups = episodeItem?.episodeGroups ?? []
        let lineIndex = episode.flatMap { current in
            groups.firstIndex { $0.source == current.sourceName }
        }
        var stats = BufferingStats()
        if let size = currentVideoSize {
            stats.videoWidth = Double(size.width)
            stats.videoHeight = Double(size.height)
        }
        let stateText = userPaused ? "已暂停"
            : (isBuffering || !hasStartedPlayback)
                ? "缓冲中" : "播放中"
        return PlaybackLineInfoLogic.rows(
            siteName: vodItem?.siteName,
            lineName: episode?.sourceName,
            lineIndex: lineIndex,
            lineCount: groups.count,
            episodeTitle: episode?.title ?? (isLive ? title : nil),
            isLive: isLive,
            host: URL(string: urlString)?.host,
            selectedResolution: resolution,
            currentClarity: stats.clarityLine?
                .replacingOccurrences(of: "清晰度 ", with: ""),
            kernelBadge: kernelDecision.badgeText,
            speedLine: trafficSpeed.map {
                NetworkSpeed.format(bytesPerSecond: $0)
            },
            stateText: stateText)
    }

    /// 线路信息键：圆形无字图标，点开菜单看
    /// 现在播的是哪条线（只看不改，换线走
    /// 剧集面板/竖屏页换源）。
    private func lineInfoProgressItem(
        diameter: CGFloat) -> some View {
        Menu {
            Section("线路信息") {
                ForEach(lineInfoRows) { row in
                    Label("\(row.label) \(row.value)",
                          systemImage: row.icon)
                }
            }
        } label: {
            progressCircleLabel(
                icon: PlayerProgressControlLogic.icon(
                    for: .lineInfo, isFullscreen: isFullscreen,
                    isFavorite: progressFavoriteOn),
                diameter: diameter)
        }
        .accessibilityLabel("线路信息")
    }

    /// 投屏键：系统 AirPlay 选择器，压在圆形毛玻璃
    /// 底上，和一排圆形键同形、键上没有字。
    private func airPlayProgressItem(
        diameter: CGFloat) -> some View {
        AirPlayRoutePicker()
            .frame(width: diameter * 0.55,
                   height: diameter * 0.55)
            .frame(width: diameter, height: diameter)
            .background(Color.black.opacity(0.28),
                        in: Circle())
            .liquidGlass(in: Circle(), interactive: true,
                         strong: false, onDark: true)
            .overlay {
                Circle().strokeBorder(
                    Color.white.opacity(0.35), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.35), radius: 4)
            .accessibilityLabel("投屏 AirPlay")
    }

    /// 竖屏页进度条右端横屏键：点它真转横屏铺满
    /// （2026-12-25 用户要求）。
    private var portraitFullscreenButton: some View {
        Button { setFullscreen(true) } label: {
            Image(systemName:
                "arrow.up.left.and.arrow.down.right")
                .font(.headline.weight(.semibold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.55), radius: 3)
                .frame(width: 40, height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.droplet)
        .accessibilityLabel("横屏播放")
    }

    /// 横屏全屏进度条右端「回竖屏」键（2026-12-25
    /// 用户要求：横屏后要有返回竖屏键）：和竖屏页
    /// 横屏键同一位置镜像，带字胶囊一眼认得出，
    /// 不再埋进「…」菜单。点了请求竖屏，落回上面
    /// 视频、下面介绍选集的信息页，播放不中断。
    private var landscapeReturnButton: some View {
        Button { setFullscreen(false) } label: {
            HStack(spacing: 5) {
                Image(systemName:
                    "arrow.down.right.and.arrow.up.left")
                    .font(.caption.weight(.bold))
                Text("回竖屏")
                    .font(.system(
                        size: controlsLayout.bottomFontSize,
                        weight: .semibold))
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.5), radius: 3)
            .padding(.horizontal,
                     controlsLayout.isLarge ? 18 : 14)
            .frame(minHeight: controlsLayout
                .bottomCapsuleHeight)
            .background(Color.black.opacity(
                controlsLayout.fillOpacity), in: Capsule())
            .overlay(Capsule().strokeBorder(
                Color.white.opacity(
                    controlsLayout.borderOpacity), lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.droplet)
        .accessibilityLabel("返回竖屏信息页")
    }

    // MARK: 透明横滑选集条（进度条上方，点集真播放）

    private var orderedPanelEpisodes: [Episode] {
        guard let group = episodePanelGroup else { return [] }
        return episodePanelReversed
            ? Array(group.episodes.reversed()) : group.episodes
    }

    private func openEpisodePanel() {
        guard canSwipeEpisodes else { return }
        episodePanelSource = episode?.sourceName
        controlsHideTask?.cancel()
        showControls = true
        focusCurrentEpisode()
        withAnimation(.spring(response: 0.42,
                              dampingFraction: 0.86)) {
            showEpisodePanel = true
        }
        // 没带选集（历史续播常见）就现拉详情补齐，
        // 选集条先开、拉到自动出卡，不返回、不装死。
        if orderedPanelEpisodes.isEmpty {
            Task { await fetchEpisodeGroupsIfNeeded() }
        }
    }

    /// 初始居中 = 当前播放集（用户 2026-12-25）：
    /// 点「选集」第一屏中间就是正在播的那集。
    /// 按链接、集名（去前导零）、集号三层认，
    /// 集名写法不同（第01集/第1集）也不会落错。
    private func focusCurrentEpisode() {
        episodeFocusIndex = EpisodeStripLogic.initialFocusIndex(
            episodes: orderedPanelEpisodes, current: episode)
        episodeStripCenterID = episodeFocusIndex
    }

    private func fetchEpisodeGroupsIfNeeded() async {
        // 缺选集或缺介绍都现拉详情补齐（竖屏信息页
        // 下面要剧集介绍+分集，历史进来常两样都缺）。
        let needsDetail = (episodeItem?.episodeGroups.isEmpty
                           ?? true)
            || (episodeItem?.content?.isEmpty ?? true)
        guard let vodItem, needsDetail, !episodePanelLoading,
              let site = store.site(forKey: vodItem.siteKey)
        else { return }
        episodePanelLoading = true
        defer { episodePanelLoading = false }
        if let full = try? await APIClient.detail(
            site: site, vodId: vodItem.vodId),
           !full.episodeGroups.isEmpty
            || !(full.content?.isEmpty ?? true) {
            fetchedVodItem = full
            focusCurrentEpisode()
        }
    }

    private func closeEpisodePanel() {
        withAnimation(.spring(response: 0.38,
                              dampingFraction: 0.86)) {
            showEpisodePanel = false
        }
        pokeControls()
    }

    private var episodePanelGroup:
        (source: String, episodes: [Episode])? {
        guard let groups = episodeItem?.episodeGroups,
              !groups.isEmpty else { return nil }
        if let episodePanelSource,
           let group = groups.first(where: {
               $0.source == episodePanelSource
           }) { return group }
        if let episode,
           let group = groups.first(where: {
               $0.source == episode.sourceName
           }) { return group }
        return groups.first
    }

    /// 透明横滑选集条（A 款定版，取代扇面）：
    /// 进度条上方一排 16:9 剧照卡，背景透明只压
    /// 一层淡淡渐变，视频还看得见；当前集居中
    /// 绿框 +「正在播放」，左右滑翻集、停在哪集
    /// 哪集居中，点两边先滑到中间，点中间播放。
    /// 底部胶囊行和进度条照常露、照常能点。
    private func episodePanel(container: CGSize) -> some View {
        let episodes = orderedPanelEpisodes
        let cardWidth = EpisodeStripLogic.cardWidth(
            containerWidth: container.width)
        let reserve = EpisodeStripLogic.bottomReserve(
            isLarge: controlsLayout.isLarge)
        return VStack(spacing: 6) {
            Spacer(minLength: 0)
            if let group = episodePanelGroup, !episodes.isEmpty {
                episodeStripTools(group: group,
                                  count: episodes.count)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(
                        spacing: EpisodeStripLogic.cardSpacing) {
                        ForEach(Array(episodes.enumerated()),
                                id: \.offset) { index, item in
                            episodeStripCell(
                                item, index: index,
                                cardWidth: cardWidth)
                                .id(index)
                                .scrollTransition(
                                    .interactive,
                                    axis: .horizontal
                                ) { content, phase in
                                    content
                                        .scaleEffect(
                                            EpisodeStripLogic
                                                .scale(
                                                    phaseValue:
                                                        phase.value))
                                        .opacity(
                                            EpisodeStripLogic
                                                .opacity(
                                                    phaseValue:
                                                        phase.value))
                                }
                        }
                    }
                    .scrollTargetLayout()
                    // 放大/阴影的呼吸空间，不被裁。
                    .padding(.vertical, 10)
                }
                .scrollTargetBehavior(.viewAligned)
                .scrollPosition(id: $episodeStripCenterID)
                .contentMargins(
                    .horizontal,
                    EpisodeStripLogic.sideMargin(
                        containerWidth: container.width),
                    for: .scrollContent)
                .onChange(of: episodeStripCenterID) { _, newValue in
                    if let newValue {
                        episodeFocusIndex = EpisodeStripLogic
                            .clampedFocus(newValue,
                                          count: episodes.count)
                    }
                }
            } else {
                // 选集还没拉到：明说在获取，不空白装死。
                Text(episodePanelLoading
                     ? "正在获取剧集…" : "这个来源没有返回剧集")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.55), radius: 3)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .playerDropletCapsule()
                    .padding(.bottom, 18)
            }
        }
        .padding(.bottom, reserve)
        .frame(maxWidth: .infinity, maxHeight: .infinity,
               alignment: .bottom)
        .background(alignment: .bottom) {
            // 淡淡的透明渐变压住画面下沿，托住卡片
            // 和字，视频仍看得见；不拦点按。
            LinearGradient(
                colors: [.clear, .black.opacity(0.42)],
                startPoint: .top, endPoint: .bottom)
                .frame(height: EpisodeStripLogic.cardHeight(
                    containerWidth: container.width)
                    + reserve + 64)
                .allowsHitTesting(false)
        }
        .task(id: episodeItem?.id ?? "") {
            await loadEpisodeArtwork()
        }
    }

    /// 选集条上方一行：左换线路 / 正倒序，中间
    /// 提示，右边当前第几集/共几集。透明胶囊，
    /// 不占画面。
    private func episodeStripTools(
        group: (source: String, episodes: [Episode]),
        count: Int
    ) -> some View {
        ZStack {
            Text("左右滑选集 · 点中间播放")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white.opacity(0.92))
                .shadow(color: .black.opacity(0.55), radius: 3)
                .allowsHitTesting(false)
            HStack(spacing: 8) {
                if let groups = episodeItem?.episodeGroups,
                   groups.count > 1 {
                    Menu {
                        ForEach(groups, id: \.source) { candidate in
                            Button {
                                episodePanelSource = candidate.source
                                // 换线路也落回当前集居中，
                                // 不跳回第一集。
                                focusCurrentEpisode()
                            } label: {
                                if candidate.source == group.source {
                                    Label(candidate.source,
                                          systemImage: "checkmark")
                                } else {
                                    Text(candidate.source)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(group.source).lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.caption2.bold())
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .playerDropletCapsule()
                    }
                    .accessibilityLabel("选择线路")
                }
                Button {
                    episodePanelReversed.toggle()
                    let total = orderedPanelEpisodes.count
                    episodeFocusIndex = EpisodeStripLogic
                        .clampedFocus(total - 1 - episodeFocusIndex,
                                      count: total)
                    withAnimation(.easeInOut(duration: 0.35)) {
                        episodeStripCenterID = episodeFocusIndex
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.arrow.down")
                        Text(episodePanelReversed ? "倒序" : "正序")
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .playerDropletCapsule()
                    .contentShape(Capsule())
                }
                .buttonStyle(.droplet)
                .accessibilityLabel(episodePanelReversed
                                    ? "切换正序" : "切换倒序")
                Spacer()
                Text("\(episodeFocusIndex + 1)/\(count)")
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.85))
                    .shadow(color: .black.opacity(0.55), radius: 3)
            }
            .padding(.horizontal, controlsLayout.edgeInset)
        }
    }

    /// 每集剧照只取一次（换片时 task id 变化重取）；
    /// 取不到海报卡用影片海报兜底，不挡选集。
    private func loadEpisodeArtwork() async {
        guard let vodItem = episodeItem else { return }
        let maxEpisode = vodItem.episodeGroups
            .flatMap(\.episodes)
            .compactMap {
                PortraitPlayerLogic.episodeNumber(
                    fromTitle: $0.title)
            }.max() ?? 0
        episodeArtwork = await EpisodeArtworkLookup.fetch(
            title: vodItem.title, year: vodItem.year,
            apiKey: tmdbKey, maxEpisode: maxEpisode)
    }

    /// 选集条一张卡：16:9 剧照（没有就海报）+
    /// 集名压图上；当前集绿框 +「正在播放」，
    /// 中间那张白框。点两边先滑到中间，
    /// 点中间真播这一集。
    private func episodeStripCell(_ item: Episode, index: Int,
                                  cardWidth: CGFloat) -> some View {
        let isCurrent = episode.map {
            $0.title == item.title
                && ($0.sourceName.isEmpty
                    || $0.sourceName == item.sourceName)
        } ?? false
        let watchState = episodeItem.map {
            store.episodeWatchState(itemTitle: $0.title,
                                    episode: item)
        } ?? .unwatched
        let artwork = PortraitPlayerLogic.episodeNumber(
            fromTitle: item.title).flatMap { episodeArtwork[$0] }
        let isCenter = episodeStripCenterID == index
        let height = cardWidth * 9 / 16
        let imageURL = (artwork?.stillURL ?? episodeItem?.pic)
            .flatMap(URL.init(string:))
        return Button {
            if isCenter {
                showEpisodePanel = false
                // 真点播：有换集回调交回入口解析播放；
                // 没有（历史续播）就地解析这一集，
                // 绝不点选集就返回详情。
                if let onSelectEpisode {
                    onSelectEpisode(item)
                } else {
                    if isPlaying { togglePlayPause() }
                    fallbackEpisode = item
                }
                pokeControls()
            } else {
                withAnimation(.easeInOut(duration: 0.35)) {
                    episodeStripCenterID = index
                }
            }
        } label: {
            ZStack(alignment: .bottomLeading) {
                CachedPosterImage(
                    url: imageURL,
                    maxPixel: PosterImageLoader.episodeMaxPixel) {
                    image in
                    image.resizable().scaledToFill()
                        .frame(width: cardWidth, height: height)
                        .clipped()
                } placeholder: {
                    Color.white.opacity(0.08)
                        .frame(width: cardWidth, height: height)
                        .overlay(
                            Image(systemName: "play.rectangle")
                                .foregroundStyle(.white.opacity(0.6)))
                }
                LinearGradient(
                    colors: [.clear, .black.opacity(0.55)],
                    startPoint: .center, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(episodeStripTitle(item))
                            .font(.system(
                                size: controlsLayout.isLarge
                                    ? 19 : 16,
                                weight: .bold))
                            .lineLimit(1)
                        if !isCurrent {
                            Text(watchState.label)
                                .font(.caption.weight(.bold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(
                                    watchState == .finished
                                        ? Color.green.opacity(0.85)
                                        : watchState == .inProgress
                                            ? Color.orange
                                                .opacity(0.9)
                                            : Color.black
                                                .opacity(0.5),
                                    in: Capsule())
                        }
                    }
                    if isCurrent {
                        Text("正在播放")
                            .font(.caption.weight(.black))
                            .foregroundStyle(.green)
                    }
                }
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.6), radius: 3)
                .padding(10)
            }
            .frame(width: cardWidth, height: height)
            .clipShape(RoundedRectangle(
                cornerRadius: EpisodeStripLogic.cardCornerRadius,
                style: .continuous))
            .overlay(
                RoundedRectangle(
                    cornerRadius: EpisodeStripLogic
                        .cardCornerRadius,
                    style: .continuous)
                    .strokeBorder(
                        isCurrent ? Color.green
                            : Color.white.opacity(
                                isCenter ? 0.9 : 0.35),
                        lineWidth: isCurrent ? 2.5
                            : (isCenter ? 1.8 : 1.2)))
            .shadow(color: .black.opacity(isCenter ? 0.5 : 0.3),
                    radius: isCenter ? 12 : 6, y: 4)
            .contentShape(RoundedRectangle(
                cornerRadius: EpisodeStripLogic.cardCornerRadius,
                style: .continuous))
        }
        .buttonStyle(.droplet)
        .accessibilityLabel(item.title
                            + (isCurrent ? "，正在播放" : "")
                            + (isCenter ? "，点按播放"
                               : "，点按滑到中间"))
    }

    private func episodeStripTitle(_ item: Episode) -> String {
        if let number = PortraitPlayerLogic.episodeNumber(
            fromTitle: item.title) {
            return "第\(number)集"
        }
        return item.title
    }

    // MARK: 下载（竖屏信息页缓存键共用）

    private func downloadCurrent() {
        let lower = urlString.lowercased()
        if lower.contains(".m3u8") {
            showPlayerToast("HLS 流不能直接下载，换直链源再试")
            return
        }
        let downloadTitle = title
        let downloadURL = urlString
        let downloadHeaders = headers
        // 先判定再报提示，被仅 Wi-Fi 开关拦下时不要误报开始下载；
        // DownloadManager 内部还会再查一次。
        guard CacheSettings.canCacheNow else {
            showPlayerToast("已开启仅 Wi-Fi 缓存，连 Wi-Fi 后再下载")
            return
        }
        Task { @MainActor in
            DownloadManager.shared.download(
                title: downloadTitle, urlString: downloadURL,
                headers: downloadHeaders)
        }
        showPlayerToast("开始下载，进度在下载列表里看")
    }

    /// 拖进度略图卡：目标位置画面 + 时间，跟随滑块移动。
    /// 取不到帧（强核/VLC 独有格式等）退回海报，不空白。
    private func scrubPreview(trackWidth: CGFloat) -> some View {
        let previewWidth: CGFloat = 168
        let target = scrubValue ?? nowSeconds
        let fraction = durationSeconds > 0
            ? target / durationSeconds : 0
        return VStack(spacing: 0) {
            ZStack {
                Color.black
                if let frame = scrubThumbnails.image {
                    Image(decorative: frame, scale: 1)
                        .resizable()
                        .scaledToFill()
                } else if let pic = vodItem?.pic,
                          let posterURL = URL(string: pic) {
                    CachedPosterImage(url: posterURL) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        scrubPreviewPlaceholder
                    }
                } else {
                    scrubPreviewPlaceholder
                }
            }
            .frame(width: previewWidth, height: 94)
            .clipped()
            HStack(spacing: 4) {
                Text(timeText(target))
                    .font(.subheadline.monospacedDigit()
                        .weight(.bold))
                Text("/ \(timeText(durationSeconds))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.65))
            }
            .foregroundStyle(.white)
            .frame(width: previewWidth, height: 28)
            .background(Color.black.opacity(0.82))
        }
        .clipShape(RoundedRectangle(cornerRadius: 12,
                                    style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(.white.opacity(0.35), lineWidth: 1))
        .shadow(color: .black.opacity(0.5), radius: 12, y: 4)
        .offset(x: ScrubThumbnailLogic.previewX(
            fraction: fraction, trackWidth: trackWidth,
            previewWidth: previewWidth))
        .allowsHitTesting(false)
        .transition(.opacity)
    }

    private var scrubPreviewPlaceholder: some View {
        VStack(spacing: 4) {
            Image(systemName: "film")
                .font(.title3)
            if scrubThumbnails.isLoading {
                Text("预览加载中")
                    .font(.caption2)
            }
        }
        .foregroundStyle(.white.opacity(0.7))
    }

    private func timeText(_ seconds: Double) -> String {
        let total = max(0, Int(seconds))
        if total >= 3600 {
            return String(format: "%d:%02d:%02d",
                          total / 3600, (total % 3600) / 60, total % 60)
        }
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    func handlePlayerTap(x: CGFloat, width: CGFloat, moved: CGFloat) {
        guard !controlsLocked, moved < 12 else { return }
        let now = Date()
        if now.timeIntervalSince(lastTapAt) < 0.35 {
            // 双击：左右快退/快进，控件显隐恢复到单击前。
            lastTapAt = .distantPast
            seekRelative(x < width / 2 ? -10 : 10)
            withAnimation(.easeInOut(duration: 0.2)) {
                showControls = controlsBeforeTap
            }
            if showControls { pokeControls() }
            return
        }
        lastTapAt = now
        controlsBeforeTap = showControls
        withAnimation(.easeInOut(duration: 0.2)) {
            showControls.toggle()
        }
        if showControls {
            pokeControls()
        } else {
            controlsHideTask?.cancel()
        }
    }

    /// 控件露出来并开始收起计时：4 秒无操作自动收。
    /// 还在缓冲/没起播、拖进度、选集/更多/内核面板
    /// 或字幕音轨等 sheet 开着时不作废计时，
    /// 每秒复查，条件一满足就收——旧逻辑到点查一次
    /// 不过就作废，播起来后控件永远挂着不收
    /// （2026-12-25 用户反馈）。用户暂停时停计时
    /// 保持露出，点播放恢复时会重新 poke。
    func pokeControls() {
        showControls = true
        controlsHideTask?.cancel()
        controlsHideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(
                PlayerControlsAutoHideLogic
                    .autoHideSeconds))
            while !Task.isCancelled {
                let panelOpen = showEpisodePanel
                    || showMorePanel || showKernelInfo
                    || showSubtitleSheet
                    || showAudioTrackSheet
                    || showCompanionChat
                    || showSubtitleSearch
                    || touchAdjustKind != nil
                switch PlayerControlsAutoHideLogic.decision(
                    isPlaying: isPlaying,
                    userPaused: userPaused,
                    controlsLocked: controlsLocked,
                    controlsVisible: showControls,
                    isScrubbing: isScrubbing
                        || scrubValue != nil,
                    panelOpen: panelOpen) {
                case .retract:
                    withAnimation(
                        .easeInOut(duration: 0.25)) {
                        showControls = false
                    }
                    return
                case .keepVisible:
                    return
                case .waitAndRetry:
                    try? await Task.sleep(for: .seconds(
                        PlayerControlsAutoHideLogic
                            .retrySeconds))
                }
            }
        }
    }

    /// 亲手点播放才真起播：开闸后系统核现建、
    /// 外核现渲染（渲染即起播），看门狗从此刻计时。
    func beginManualPlay() {
        guard awaitingManualPlay else { return }
        manualPlayStarted = true
        userPaused = false
        vlcPlaying = true
        isPlaying = true
        resetRecoveryState()
        resetWatchdogTimers()
        setBuffering(true)
        if !useExternalKernel {
            start()
        }
        pokeControls()
        syncPresence()
    }

    func togglePlayPause() {
        if awaitingManualPlay {
            beginManualPlay()
            return
        }
        // 缓冲/没出画面时点中心键是重试，不是暂停。
        if isPlaying, !PlaybackResumeLogic.tapIsRetry(
            hasStartedPlayback: hasStartedPlayback,
            isBuffering: isBuffering,
            recoveryExhausted: recoveryExhausted) {
            PlayerCommandCenter.shared.send(.pause)
            isPlaying = false
            vlcPlaying = false
            userPaused = true
            // 暂停即记进度并落盘：历史里哪一集播到哪
            // 随时准，杀后台/闪退也不丢。
            if let vodItem, let episode, nowSeconds > 5 {
                store.recordProgress(
                    item: vodItem, episode: episode,
                    position: nowSeconds,
                    duration: durationSeconds, headers: headers)
            }
            store.flushPendingSaves()
            controlsHideTask?.cancel()
            showControls = true
        } else {
            // 点播放恢复：自救终态清状态重新自救；
            // 还没出过画面且等了几秒，真重启当前核
            // （系统核重建 item，外核 restartToken），
            // 不是只把暂停标志翻回来干等一个没起来的
            // 播放器。未终态时保留已试核/重连计数，
            // 换核链不断。
            if PlaybackResumeLogic.shouldRestart(
                hasStartedPlayback: hasStartedPlayback,
                recoveryExhausted: recoveryExhausted,
                secondsSinceAdvance: Date()
                    .timeIntervalSince(lastProgressAdvanceAt)) {
                if recoveryExhausted {
                    resetRecoveryState()
                }
                withAnimation { stallBanner = "" }
                resumePosition = nowSeconds
                resetWatchdogTimers()
                setBuffering(true)
                if useExternalKernel {
                    vlcRestartToken += 1
                } else {
                    teardownSystemPlayer()
                    start()
                }
            }
            PlayerCommandCenter.shared.send(.resume)
            isPlaying = true
            vlcPlaying = true
            userPaused = false
            pokeControls()
        }
    }

    func seekRelative(_ seconds: Double) {
        if useExternalKernel, !hasStartedPlayback {
            startupAnchorSeconds = max(0, nowSeconds + seconds)
            resumePosition = startupAnchorSeconds
        }
        resetWatchdogTimers()
        if useExternalKernel {
            PlayerCommandCenter.shared.send(.seek(seconds))
            showSeekHint(seconds)
        } else {
            seek(by: seconds)
        }
    }

    func seekAbsolute(_ target: Double) {
        if useExternalKernel, !hasStartedPlayback {
            startupAnchorSeconds = target
            resumePosition = target
        }
        if useExternalKernel {
            PlayerCommandCenter.shared.send(
                .seek(target - nowSeconds))
        } else if let player {
            player.currentItem?.cancelPendingSeeks()
            let tolerance = CMTime(
                seconds: PlaybackSeekLogic.toleranceSeconds(
                    isLive: isLive, isScrub: true),
                preferredTimescale: 600)
            player.seek(to: CMTime(seconds: target,
                                   preferredTimescale: 600),
                        toleranceBefore: tolerance,
                        toleranceAfter: tolerance)
        }
        nowSeconds = target
        resetWatchdogTimers()
    }
    #endif

    #if os(tvOS)
    /// tvOS 替代：与 iOS 同名成员（原定义在 iOS 条件块内，
    /// 设置面板/分辨率菜单在 tvOS 也引用）。收藏状态同逻辑。
    private var progressFavoriteOn: Bool {
        vodItem.map { store.isFavorite($0) } ?? false
    }

    private var lineInfoRows: [PlaybackLineInfoRow] {
        let groups = episodeItem?.episodeGroups ?? []
        let lineIndex = episode.flatMap { current in
            groups.firstIndex { $0.source == current.sourceName }
        }
        var stats = BufferingStats()
        if let size = currentVideoSize {
            stats.videoWidth = Double(size.width)
            stats.videoHeight = Double(size.height)
        }
        let stateText = userPaused ? "已暂停"
            : (isBuffering || !hasStartedPlayback)
                ? "缓冲中" : "播放中"
        return PlaybackLineInfoLogic.rows(
            siteName: vodItem?.siteName,
            lineName: episode?.sourceName,
            lineIndex: lineIndex,
            lineCount: groups.count,
            episodeTitle: episode?.title ?? (isLive ? title : nil),
            isLive: isLive,
            host: URL(string: urlString)?.host,
            selectedResolution: resolution,
            currentClarity: stats.clarityLine?
                .replacingOccurrences(of: "清晰度 ", with: ""),
            kernelBadge: kernelDecision.badgeText,
            speedLine: trafficSpeed.map {
                NetworkSpeed.format(bytesPerSecond: $0)
            },
            stateText: stateText)
    }

    /// tvOS 控件显隐：遥控操作时露出并开始收起计时，
    /// 逻辑与 iOS pokeControls 一致（面板开/暂停/缓冲时不收）。
    func pokeControls() {
        showControls = true
        controlsHideTask?.cancel()
        controlsHideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(
                PlayerControlsAutoHideLogic.autoHideSeconds))
            while !Task.isCancelled {
                let panelOpen = showEpisodePanel
                    || showMorePanel || showKernelInfo
                    || showSubtitleSheet
                    || showAudioTrackSheet
                    || showCompanionChat
                    || showSubtitleSearch
                    || touchAdjustKind != nil
                switch PlayerControlsAutoHideLogic.decision(
                    isPlaying: isPlaying,
                    userPaused: userPaused,
                    controlsLocked: controlsLocked,
                    controlsVisible: showControls,
                    isScrubbing: isScrubbing || scrubValue != nil,
                    panelOpen: panelOpen) {
                case .retract:
                    withAnimation(.easeInOut(duration: 0.25)) {
                        showControls = false
                    }
                    return
                case .keepVisible:
                    return
                case .waitAndRetry:
                    try? await Task.sleep(for: .seconds(
                        PlayerControlsAutoHideLogic.retrySeconds))
                }
            }
        }
    }
    #endif

    /// 播放内核选择：右侧小透明浮卡压在视频一侧，
    /// 大部分画面仍露出来、视频继续播；点卡外或关闭钮收起。
    /// 不用系统 sheet——横屏会撑满整屏（真机反馈）。
    @ViewBuilder
    private var kernelPanelOverlay: some View {
        if showKernelInfo {
            GeometryReader { geo in
                ZStack(alignment: .trailing) {
                    // 不压暗画面，只接住卡外点按用来关闭。
                    Color.black.opacity(0.001)
                        .ignoresSafeArea()
                        .onTapGesture { closeKernelPanel() }
                    kernelPanelCard(
                        width: PlaybackFloatingCardLayout.width(
                            containerWidth: geo.size.width,
                            containerHeight: geo.size.height),
                        maxHeight: PlaybackFloatingCardLayout
                            .maxHeight(
                                containerHeight: geo.size.height))
                        .padding(.trailing, 14)
                        .padding(.vertical, 12)
                        .transition(.move(edge: .trailing)
                            .combined(with: .opacity))
                }
            }
            .transition(.opacity)
            #if os(tvOS) || os(macOS)
            .onExitCommand { closeKernelPanel() }
            #endif
        }
    }

    private func closeKernelPanel() {
        withAnimation(.spring(response: 0.32,
                              dampingFraction: 0.86)) {
            showKernelInfo = false
        }
        #if os(iOS)
        pokeControls()
        #endif
    }

    private func kernelPanelCard(width: CGFloat,
                                 maxHeight: CGFloat) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text("播放内核")
                        .font(.headline)
                    Spacer()
                    Button { closeKernelPanel() } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.bold))
                            .frame(width: 28, height: 28)
                            .background(Color.white.opacity(0.14),
                                        in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("关闭")
                }
                ForEach(kernelOptions, id: \.value) { option in
                    kernelCompactRow(option)
                }
                Text(kernelDecision.explanation)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.66))
                    .lineLimit(3)
            }
            .padding(12)
        }
        .frame(width: width)
        .frame(maxHeight: maxHeight)
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.55), radius: 6, y: 2)
        // 清透玻璃 + 一层淡淡黑底：视频透出来，
        // 白字在亮画面上也读得清，不再是整屏灰卡。
        .background(Color.black.opacity(0.22),
                    in: RoundedRectangle(cornerRadius: 24,
                                         style: .continuous))
        .liquidGlass(cornerRadius: 24, onDark: true, clear: true)
        .shadow(color: .black.opacity(0.35), radius: 20, y: 8)
    }

    private func kernelCompactRow(
        _ option: (value: String, name: String, summary: String)
    ) -> some View {
        // 选中态按用户偏好报：自动就是自动，不拿
        // 当前实际落到的核冒充偏好。
        let selected = kernel == option.value
        return Button {
            // 手动换核先同步备好续播状态再改偏好：
            // 新核视图建好那一刻就要拿到当前进度，
            // 等 onChange 再写就晚了，VLC/mpv 会先
            // 从旧位置（常是 0）起播下载、冻住不动
            // （1611 真机 AV→VLC 卡死）。手动新选
            // 一核也清已试集合，救回链不被旧账堵。
            let decided = SmartKernel.decide(
                urlString: urlString,
                preference: option.value,
                isLiveHint: isLive).choice
            if decided != kernelDecision.choice {
                resumePosition = isLive ? 0 : nowSeconds
                startupAnchorSeconds = resumePosition
                lastExternalReportPosition = -1
                hasStartedPlayback = false
                failureHandled = false
                recoveryExhausted = false
                triedKernels = []
                recoveryAttempt = 0
                isScrubbing = false
                externalBufferStats = BufferingStats()
                resetWatchdogTimers()
                setBuffering(true)
                if decided != .system {
                    teardownSystemPlayer()
                }
            }
            kernel = option.value
            kernelOverride = nil
            closeKernelPanel()
        } label: {
            HStack(spacing: 8) {
                Text(option.name)
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 82, alignment: .leading)
                    .lineLimit(1)
                Text(option.summary)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.subheadline)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 42)
            .background {
                RoundedRectangle(cornerRadius: 14,
                                 style: .continuous)
                    .fill(selected
                          ? AnyShapeStyle(LinearGradient(
                                colors: [
                                    Color(red: 0.10, green: 0.45,
                                          blue: 0.95).opacity(0.62),
                                    Color(red: 0.05, green: 0.70,
                                          blue: 0.95).opacity(0.45),
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing))
                          : AnyShapeStyle(
                                Color.white.opacity(0.08)))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 14,
                                 style: .continuous)
                    .strokeBorder(
                        selected ? Color.white.opacity(0.55)
                                 : Color.white.opacity(0.18),
                        lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 14,
                                           style: .continuous))
        }
        .buttonStyle(.droplet)
    }

    private var kernelOptions:
        [(value: String, name: String, summary: String)] {
        [
            ("auto", "自动", "按格式选核，失败自动换核/换线"),
            ("av", "AVPlayer", "优先系统核，播不了自动换核"),
            ("vlc", "VLC 核", "MKV / TS / 直播协议兼容广"),
            ("strong", "强核 mpv", "ASS 字幕 / 杜比视界 / 兜底"),
        ]
    }
}
