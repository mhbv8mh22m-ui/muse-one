import AVKit
import CoreImage
import CoreMedia
import SwiftUI
#if os(iOS) || os(tvOS)
import UIKit
#endif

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
    /// 直播自动换源回调（LivePlayerView 注入）：返回 true 表示
    /// 已自动切到同频道其他线路，本页不用再走卡顿/失败自救；
    /// 返回 false（单线路/线路试完）继续原有重连/换核逻辑。
    var onLiveStall: (() -> Bool)?
    var onLiveFailure: (() -> Bool)?
    /// 直播时遥控上下键直接换台（少按几下，不用开数字键盘）。
    var onLiveChannelStep: ((Int) -> Void)?
    /// 竖屏播放页入口（点播详情选集进来）：设备竖向时上面
    /// 视频、下面评分/缓存/换源/收藏/简介/选集；设备转横向
    /// 自动切全屏画面。方向跟随手机/iPad，程序不强制横屏
    /// （2026-12-24 用户要求）。直播与无选集上下文不走竖屏页，
    /// 但同样跟随设备方向。
    var startsInPortrait: Bool = false
    /// 竖屏页选集/换线路：交回 ResolvePlayView 解析新地址。
    var onSelectEpisode: ((Episode) -> Void)?
    /// 全屏/竖屏模式变化回调：换集重建播放页时保持当前模式，
    /// 全屏连播不掉回竖屏页。
    var onFullscreenChange: ((Bool) -> Void)?

    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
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
    @AppStorage("playbackKernel") private var kernel = "auto"
    @AppStorage("mpvSuperResolution") private var superResolution = "standard"
    /// 画面模式（放大键循环：适应→放大铺满→拉伸），记住选择。
    @AppStorage(VideoAspectMode.storageKey)
    private var aspectModeRaw = VideoAspectMode.fit.rawValue
    private var aspectMode: VideoAspectMode {
        VideoAspectMode(rawValue: aspectModeRaw) ?? .fit
    }
    /// 双指捏合放大倍数（1 = 原样，最高 3 倍），只放大画面
    /// 本身，控件/字幕不跟着放大；换集/切画面模式时复位。
    @State private var pinchScale: CGFloat = 1
    @State private var pinchBaseScale: CGFloat?
    @State private var timeObserver: Any?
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
    @State private var vlcPlaying = true
    /// 缓冲等待动画（流光点阵，样式在设置 → 播放里选）：
    /// 刚进入还没出画面整屏黑底，播到一半卡住半透明压画面，
    /// 用户自己暂停时不显示。
    @AppStorage(BufferingAnimationStyle.storageKey)
    private var bufferingStyleRaw = BufferingAnimationStyle.default.rawValue
    @State private var isBuffering = true
    @State private var hasStartedPlayback = false
    @State private var userPaused = false
    @State private var bufferingSince = Date()
    @State private var bufferingElapsed: Double = 0
    @State private var bufferingSpeedText: String?
    @State private var showAudioTrackSheet = false
    @State private var companionSway = false
    @State private var durationSeconds: Double = 0
    @State private var isPlaying = true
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
    @State private var nextPreloaded = false
    @State private var preloadedAsset: AVURLAsset?
    // 内核升级：失败自动换核/断线重连/卡顿分级/双核轨道
    @State private var recoveryAttempt = 0
    @State private var triedKernels: Set<PlaybackKernelChoice> = []
    @State private var failureHandled = false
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
    // iOS 播放控件层：点按显隐、4 秒自动收、锁定防误触、
    // 拖进度条时暂停自动收起。
    @State private var showControls = true
    @State private var controlsLocked = false
    @State private var controlsHideTask: Task<Void, Never>?
    /// 右侧分类轨当前展开的分类（播放/音画/工具），nil = 收起。
    @State private var controlCategory: PlayerControlCategory?
    /// 上滑/右下「剧集」弧形选集面板（下滑/点外/关闭钮收起）。
    @State private var showEpisodePanel = false
    @State private var episodePanelSource: String?
    @State private var episodePanelReversed = false
    /// 弧形剧集焦点（中间最大那张）与 2 秒无操作收回。
    @State private var episodeFocusIndex = 0
    @State private var episodeArcHideTask: Task<Void, Never>?
    @State private var episodeArcDragStart: Int?
    /// 历史/继续观看进来时影片可能没带选集（playURL 为空）：
    /// 点「剧集」时现拉详情补齐，不再点选集就返回。
    @State private var fetchedVodItem: VodItem?
    @State private var episodePanelLoading = false
    /// 入口没给换集回调（历史续播）时选中的集：就地解析播放，
    /// 不退出播放页返回详情。
    @State private var fallbackEpisode: Episode?
    /// 弧形选集海报墙的每集剧照（TMDB 对号取，取不到用海报）。
    @State private var episodeArtwork: [Int: EpisodeArtwork] = [:]
    @AppStorage("tmdbKey") private var tmdbKey = ""
    /// 定时关闭（分钟，0 = 关）与 AB 循环点。
    @State private var sleepMinutes = 0
    @State private var sleepTask: Task<Void, Never>?
    @State private var loopPointA: Double?
    @State private var loopPointB: Double?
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
        return portraitMode && PortraitPlayerLogic
            .shouldUsePortrait(
                startsInPortrait: startsInPortrait,
                isLive: isLive, hasVodItem: vodItem != nil,
                windowWidth: Double(windowSize.width),
                windowHeight: Double(windowSize.height))
        #else
        return false
        #endif
    }

    /// 入口是否允许竖屏信息页（不看当前方向）。
    private var portraitEligible: Bool {
        #if os(iOS)
        return PortraitPlayerLogic.shouldUsePortrait(
            startsInPortrait: startsInPortrait,
            isLive: isLive, hasVodItem: vodItem != nil)
        #else
        return false
        #endif
    }

    /// 选集用的影片：优先用现拉详情补齐的那份。
    private var episodeItem: VodItem? {
        fetchedVodItem ?? vodItem
    }

    /// 右下「剧集」键是否常驻：只要是点播且有影片信息就给，
    /// 不再要求入口带换集回调或自带选集——历史/继续观看
    /// 进来时这两样常缺，旧条件把键藏掉、面板里点「选集」
    /// 还直接返回（2026-12-24 真机反馈）。选集已从播放
    /// 面板移出到这里，点开弧形选集，缺选集现拉详情补齐。
    /// 竖屏信息页下方已有选集，直播没有选集，都不走弧形。
    private var canSwipeEpisodes: Bool {
        #if os(iOS)
        return EpisodeArcLogic.shouldShowButton(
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

    /// 设备转动后同步布局：竖屏信息页入口下，横向切沉浸
    /// 全屏、竖向回信息页；用户亲手点了全屏（portraitMode
    /// 已关）就不插手，只让画面随方向转。直播等无信息页
    /// 入口也不插手。只同步界面，不请求任何方向。
    private func syncLayoutWithWindow(size: CGSize) {
        #if os(iOS)
        guard portraitMode, portraitEligible else { return }
        let landscape = PortraitPlayerLogic.isWindowLandscape(
            width: Double(size.width),
            height: Double(size.height))
        if landscape, !isFullscreen {
            isFullscreen = true
            showAssistantBar = false
            assistantBarTask?.cancel()
            assistantInputFocused = false
            pokeControls()
        } else if !landscape, isFullscreen {
            isFullscreen = false
            pokeControls()
        }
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
    }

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
            // 全屏状态栏隐藏，右上角补小时钟 + 电量；
            // 跟控件一起显示/隐藏（2026-12-24 用户要求），
            // 控件收起或锁定时不挡画面，不拦点按。
            .overlay(alignment: .topTrailing) {
                if isFullscreen && showControls && !controlsLocked {
                    PlayerDeviceStatusView()
                        .padding(.top, 10)
                        .padding(.trailing, 12)
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.25),
                       value: showControls)
            // 视频画面里不放助手（2026-12-24 用户要求两个都
            // 不要）：陪看形象只留 tvOS/Mac，iOS 助手在竖屏页
            // 缓存/收藏/换源那行，全屏走工具类里的助手入口。
            .overlay(alignment: .topLeading) { kernelBadge }
            #endif
            .toolbar { playerToolbar }
            #endif
    }

    // MARK: 竖屏播放页

    /// 竖屏页：上面 16:9 视频（让开状态栏），下面滚动信息区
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
                        item: vodItem,
                        currentEpisode: episode,
                        isFavorite: store.isFavorite(vodItem),
                        assistantName: assistantName,
                        assistantMood:
                            companionEmotion.mood.rawValue,
                        assistantBarOpen: showAssistantBar,
                        onSelectEpisode: onSelectEpisode,
                        onDownload: { downloadCurrent() },
                        onToggleFavorite: {
                            store.toggleFavorite(vodItem)
                        },
                        onAssistant: { toggleAssistantBar() })
                }
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .padding(.top, windowSafeTop)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .cinemaBackground()
        // 只忽略容器安全区（自己用 windowSafeTop 让状态栏），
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
                    Button { dismiss() } label: {
                        Image(systemName: "chevron.left")
                            .font(.headline.weight(.bold))
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.7),
                                    radius: 4)
                            .frame(width: 44, height: 44)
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
        .aspectRatio(16 / 9, contentMode: .fit)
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
            // 历史续播入口没给换集回调：弧形选集点哪集，
            // 就地解析播放哪集，不返回详情页。
            .sheet(item: $fallbackEpisode) { selected in
                if let episodeItem {
                    ResolvePlayView(item: episodeItem,
                                    episode: selected)
                        .environmentObject(store)
                }
            }
    }

    private var playerBody: some View {
        playerStage2
            .onReceive(Timer.publish(every: 1, on: .main, in: .common)
                .autoconnect()) { _ in
                isPlaying = useExternalKernel ? vlcPlaying : (player?.rate ?? 0) > 0
                if !useExternalKernel, player?.currentItem?.status == .failed {
                    handleFailure(.network)
                }
                if bitrateCapped,
                   StallEscalation.shouldRestoreBitrate(
                       lastStall: lastStallAt) {
                    bitrateCapped = false
                    stallLevel = 0
                    player?.currentItem?.preferredPeakBitRate = 0
                }
                // AB 循环：播到 B 点跳回 A（三核都走相对 seek）。
                if PlayerLoopLogic.shouldLoop(
                    now: nowSeconds, a: loopPointA, b: loopPointB),
                   let loopPointA {
                    if useExternalKernel {
                        commandCenter.send(
                            .seek(loopPointA - nowSeconds))
                    } else {
                        player?.seek(to: CMTime(
                            seconds: loopPointA,
                            preferredTimescale: 600))
                    }
                    nowSeconds = loopPointA
                }
                syncPresence()
            }
            .onChange(of: commandCenter.last) { _, envelope in
                if let envelope { execute(envelope.command) }
            }
            .onChange(of: urlString) { _, _ in
                hasStartedPlayback = false
                userPaused = false
                setBuffering(true)
                pinchScale = 1
                pinchBaseScale = nil
                // 换集/换台后旧 AB 点没意义，清掉防乱跳。
                loopPointA = nil
                loopPointB = nil
            }
            .onChange(of: kernelDecision.choice) { _, choice in
                // 换核（手动/自动/卡顿自救）：停旧核、起新核，
                // 从刚才的进度接着播，不从头来。
                resumePosition = nowSeconds
                failureHandled = false
                setBuffering(true)
                vlcAudioTracks = []
                vlcSubtitleTracks = []
                if choice != .system {
                    player?.pause()
                    player = nil
                } else {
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
                for: .AVPlayerItemPlaybackStalled)) { _ in
                handleStall()
            }
            .onReceive(NotificationCenter.default.publisher(
                for: .AVPlayerItemFailedToPlayToEndTime)) { _ in
                if !useExternalKernel { handleFailure(.network) }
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
                start()
                syncPresence()
                maybeWhisper(companionEmotion, force: true)
            }
            .onDisappear {
                sleepTask?.cancel()
                sleepTask = nil
                #if os(iOS)
                // 退出播放只恢复底栏，方向继续跟随设备，
                // 不把界面掰回竖屏；延迟一拍，直播换台重建
                // 新页时旧页不误恢复（序号变了就作废）。
                let seq = Self.appearanceSeq
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(400))
                    guard Self.appearanceSeq == seq else { return }
                    UserDefaults.standard.set(
                        false, forKey: "musePlayerActive")
                    PlayerOrientation.followDevice()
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
        if useExternalKernel {
            externalContent
        } else if let player {
            avContent(player)
        } else {
            loadingView
        }
    }

    @ViewBuilder
    private var externalContent: some View {
        #if os(iOS) || os(tvOS)
        Group {
            if useStrongKernel {
                MPVPlayerView(
                    urlString: urlString, headers: headers,
                    rate: rate,
                    preferredAudioLanguage:
                        AVPlaybackPreferences.preferredAudioLanguage,
                    isLive: isLive,
                    stallLevel: stallLevel,
                    superResolution: superResolution,
                    aspectMode: aspectMode,
                    startPositionSeconds: resumePosition,
                    restartToken: vlcRestartToken,
                    onEnded: onEnded,
                    onError: { handleFailure(.unknown) },
                    onStall: { handleStall() },
                    onBuffering: { setBuffering($0) },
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
                urlString: urlString, headers: headers,
                rate: rate,
                preferredAudioLanguage:
                    AVPlaybackPreferences.preferredAudioLanguage,
                isLive: isLive,
                stallLevel: stallLevel,
                aspectMode: aspectMode,
                startPositionSeconds: resumePosition,
                restartToken: vlcRestartToken,
                onEnded: onEnded,
                onError: { handleFailure(.unknown) },
                onStall: { handleStall() },
                onBuffering: { setBuffering($0) },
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
        EmptyHint(title: "此格式需要 VLC / 强核",
                  message: "Mac 版暂不支持，请在 iPhone 或 Apple TV 上播放。")
        #endif
    }

    private func avContent(_ player: AVPlayer) -> some View {
        Group {
            #if os(iOS) || os(tvOS)
            PiPPlayerView(player: player, aspectMode: aspectMode)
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
    /// 全屏顶部浮层：只留返回 + 标题。助手/全屏/内核等
    /// 控件全归到右侧分类轨（播放/音画/工具），顶部不堆键。
    /// 竖屏时不显示（导航栏回来）。
    @ViewBuilder
    private var fullscreenTopBar: some View {
        if isFullscreen && showControls && !controlsLocked {
            HStack(spacing: 12) {
                // 直播的返回由 LivePlayerView 常显在最上层，
                // 这里不重复放，免得两个键叠在一起。
                if !isLive {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.left")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .playerDropletCircle()
                        .contentShape(Circle())
                }
                .buttonStyle(.droplet)
                .accessibilityLabel("返回")
                } else {
                    Color.clear.frame(width: 48, height: 48)
                }
                Text(title)
                    .font(.headline)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .shadow(color: .black.opacity(0.6), radius: 4)
                Spacer()
            }
            .padding(.leading, 14)
            // 右上角小时钟/电量胶囊占位，标题不钻到它底下。
            .padding(.trailing, 132)
            .padding(.top, 10)
        }
    }

    private func setFullscreen(_ fullscreen: Bool) {
        isFullscreen = fullscreen
        if fullscreen {
            // 进全屏只收起竖屏信息页与助手输入条，在当前
            // 方向上铺满；竖着拿就竖屏全屏，不掰横屏。
            portraitMode = false
            showAssistantBar = false
            assistantBarTask?.cancel()
            assistantInputFocused = false
            resumePosition = nowSeconds
        } else {
            // 退出全屏回竖屏信息页（入口允许时）；设备还
            // 横着就先留在全屏画面，转回竖向自动回信息页。
            if startsInPortrait, !isLive, vodItem != nil {
                portraitMode = true
                resumePosition = nowSeconds
            }
        }
        PlayerOrientation.followDevice()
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
        .accessibilityLabel("播放核：\(kernelDecision.explanation)，点开可换核")
    }

    @ViewBuilder
    private var stallBannerView: some View {
        if !stallBanner.isEmpty {
            HStack(spacing: 8) {
                Image(systemName: "wifi.exclamationmark")
                Text(stallBanner).font(.subheadline.weight(.medium))
                if stallLevel >= 2 {
                    Button("换个核试试") {
                        stallBanner = ""
                        if let next = KernelFallbackPlanner.nextKernel(
                            current: kernelDecision.choice,
                            tried: triedKernels) {
                            triedKernels.insert(kernelDecision.choice)
                            kernelOverride = next.preferenceValue
                        }
                    }
                    .font(.subheadline.bold())
                    .foregroundStyle(Theme.amber)
                }
                Button("知道了") { stallBanner = "" }
                    .font(.subheadline.bold())
                    .foregroundStyle(Theme.amber)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(.black.opacity(0.72),
                        in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14)
                .strokeBorder(Theme.amber.opacity(0.6)))
            .padding(.top, 52).padding(.horizontal)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    /// 卡顿分级自救：降码率阶梯保流畅，反复卡给一键换核，
    /// 90 秒顺了自动恢复清晰度（见 StallEscalation）。
    private func handleStall() {
        setBuffering(true)
        // 直播多线路：先给自动换源判定（卡够次数就换线）。
        if isLive, let onLiveStall, onLiveStall() { return }
        let now = Date()
        stallTimes.append(now)
        stallTimes = stallTimes.filter {
            now.timeIntervalSince($0) <= 120
        }
        lastStallAt = now
        let plan = StallEscalation.plan(stallTimes: stallTimes,
                                        isLive: isLive, now: now)
        stallLevel = plan.level
        if plan.bitrateCap > 0 {
            bitrateCapped = true
            player?.currentItem?.preferredPeakBitRate = plan.bitrateCap
        }
        if let message = plan.message {
            showBanner(message)
        }
    }

    private func showBanner(_ message: String) {
        withAnimation { stallBanner = message }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
            withAnimation { stallBanner = "" }
        }
    }

    /// 播放失败统一入口：自动模式先退避重连、再自动换核；
    /// 手动选核不擅自换，只提示（见 KernelFallbackPlanner）。
    private func handleFailure(_ kind: PlaybackFailureKind) {
        guard !failureHandled else { return }
        failureHandled = true
        // 直播多线路：失败立刻自动换线，不等退避重连；
        // 没线路可换时回调返回 false，继续下面的重连/换核。
        if isLive, let onLiveFailure, onLiveFailure() { return }
        let current = kernelDecision.choice
        let action = KernelFallbackPlanner.nextAction(
            current: current,
            preference: kernelOverride ?? kernel,
            failure: kind,
            attempt: recoveryAttempt,
            isLive: isLive,
            otherKernelCanPlay: KernelFallbackPlanner
                .otherKernelCanPlay(urlString: urlString, current: current),
            tried: triedKernels)
        switch action {
        case .reconnect(let delay, let message):
            setBuffering(true)
            recoveryAttempt += 1
            resumePosition = nowSeconds
            showBanner(message)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                failureHandled = false
                if useExternalKernel {
                    vlcRestartToken += 1
                } else {
                    player?.pause()
                    player = nil
                    start()
                }
            }
        case .switchKernel(let to, let message):
            setBuffering(true)
            recoveryAttempt = 0
            triedKernels.insert(current)
            showBanner(message)
            kernelOverride = to.preferenceValue
        case .giveUp(let message):
            // 放弃自救就撤掉缓冲层，别把失败提示盖住。
            setBuffering(false, markStarted: false)
            recoveryAttempt = 0
            showBanner(message)
        }
    }

    /// VLC 进度回调：字幕/弹幕/陪看/续播与系统核同一套。
    private func handleVLCTime(position: Double, duration: Double) {
        // 外核开始报进度 = 画面已经出来，撤掉缓冲层；
        // 之后再卡住由 onBuffering / handleStall 重新点亮。
        if position > 0 || duration > 0 { setBuffering(false) }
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
                                 position: position, duration: duration)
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
        nextPreloaded = true
        let asset = AVURLAsset(url: url)
        preloadedAsset = asset
        NextEpisodeAssetCache.shared.store(urlString: next, asset: asset)
        asset.loadValuesAsynchronously(
            forKeys: ["playable", "duration", "tracks"]) {}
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
            // 右侧是分类轨：陪看往左让一格，控件出现时再
            // 上移避开底部进度条，不和轨/进度叠。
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
                .padding(.bottom, showControls ? 88 : 36)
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
            isBuffering: isBuffering, userPaused: userPaused) {
            PlaybackBufferingOverlay(
                style: BufferingAnimationStyle.resolved(
                    bufferingStyleRaw),
                title: title,
                isInitial: PlaybackBufferingLogic.isInitial(
                    hasStartedPlayback: hasStartedPlayback),
                elapsedSeconds: bufferingElapsed,
                speedText: bufferingSpeedText)
                .transition(.opacity.combined(
                    with: .scale(scale: 1.04)))
        }
    }

    private func setBuffering(_ buffering: Bool,
                              markStarted: Bool = true) {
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

    /// 每 0.25 秒核对一次缓冲状态：系统核看 AVPlayerItem，
    /// 外核状态由 onBuffering 回调维护，这里只更新等待时长。
    private func refreshBufferingState() {
        if isBuffering {
            bufferingElapsed = Date().timeIntervalSince(
                bufferingSince)
        }
        guard !useExternalKernel else { return }
        guard let player, let item = player.currentItem else {
            if !hasStartedPlayback { setBuffering(true) }
            return
        }
        if item.status == .failed { return }
        let waiting = player.timeControlStatus
            == .waitingToPlayAtSpecifiedRate
        let buffering = PlaybackBufferingLogic
            .avPlayerIsBuffering(
                itemReady: item.status == .readyToPlay,
                bufferEmpty: item.isPlaybackBufferEmpty,
                waiting: waiting,
                likelyToKeepUp: item.isPlaybackLikelyToKeepUp)
        // 画面真在走（rate > 0）就不算缓冲，避免闪一下。
        setBuffering(buffering && player.rate == 0)
        // 缓冲层显示系统核实测网速（observedBitrate）；
        // 外核拿不到这个数，不显示、不编造。
        if isBuffering,
           let bitrate = item.accessLog()?.events.last?
               .observedBitrate,
           bitrate.isFinite, bitrate > 0 {
            bufferingSpeedText = NetworkSpeed.format(
                bitsPerSecond: bitrate)
        } else if !isBuffering {
            bufferingSpeedText = nil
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
        guard !useExternalKernel, player == nil, let url = URL(string: urlString) else { return }
        AudioRoute.activatePlayback()
        // 下一集预热过的资产直接复用，衔接不用从零加载。
        let asset = NextEpisodeAssetCache.shared.take(urlString: urlString)
            ?? (headers.isEmpty
                ? AVURLAsset(url: url)
                : AVURLAsset(url: url, options: [
                    "AVURLAssetHTTPHeaderFieldsKey": headers
                ]))
        let item = AVPlayerItem(asset: asset)
        // 缓冲优化：点播多预缓冲抗抖动，直播少缓冲保低延迟；
        // 卡顿后加大预缓冲（stallLevel）。
        let bufferPolicy = PlaybackBufferPolicy.policy(
            isLive: isLive, stallLevel: stallLevel)
        if bitrateCapped {
            item.preferredPeakBitRate = StallEscalation.bitrateCaps[1]
        }
        item.preferredForwardBufferDuration =
            bufferPolicy.forwardBufferSeconds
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
            if let group = try? await asset.loadMediaSelectionGroup(
                for: .legible) {
                legibleGroup = group
                legibleOptions = group.options
                selectedLegibleName = item.currentMediaSelection
                    .selectedMediaOption(in: group)?.displayName ?? ""
            }
            await applyBetaColorConversion(item: item, asset: asset)
        }
        let avPlayer = AVPlayer(playerItem: item)
        avPlayer.automaticallyWaitsToMinimizeStalling =
            bufferPolicy.waitsToMinimizeStalling
        avPlayer.allowsExternalPlayback = true // AirPlay
        player = avPlayer

        if resumePosition > 5, !isLive {
            // 换核/重连回来：接着刚才的进度播。
            avPlayer.seek(to: CMTime(seconds: resumePosition,
                                     preferredTimescale: 600))
        } else if let episode {
            let saved = store.savedPosition(
                itemTitle: vodItem?.title ?? title,
                episode: episode)
            // 容差 seek：不必精确到帧，起播快一截（关键帧对齐）。
            let tolerance = CMTime(seconds: 2, preferredTimescale: 600)
            if saved > 5 {
                avPlayer.seek(to: CMTime(seconds: saved, preferredTimescale: 600),
                              toleranceBefore: tolerance,
                              toleranceAfter: tolerance)
            } else if skipIntro > 0 {
                avPlayer.seek(to: CMTime(seconds: skipIntro, preferredTimescale: 600),
                              toleranceBefore: tolerance,
                              toleranceAfter: tolerance)
            }
        }
        avPlayer.play()
        avPlayer.rate = Float(rate)
        NotificationCenter.default.addObserver(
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
                    position: time.seconds, duration: durationSeconds
                )
            }
        }
    }

    private func seek(by seconds: Double) {
        guard let player else { return }
        let target = max(0, player.currentTime().seconds + seconds)
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600))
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

    /// 放大键：适应 → 放大（铺满去黑边）→ 拉伸 → 适应。
    private func cycleAspectMode() {
        let next = aspectMode.next
        aspectModeRaw = next.rawValue
        pinchScale = 1
        pinchBaseScale = nil
        showPlayerToast(next == .fit ? "适应画面"
                        : next == .fill ? "放大铺满" : "拉伸全屏")
    }

    /// 画中画键：只有系统核能进小窗；VLC/强核没有可交给
    /// 系统的画面层，明确提示切系统核，不假装能开。
    private func startPictureInPicture() {
        #if os(iOS)
        if useExternalKernel {
            showPlayerToast("画中画需系统核，点内核切换")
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
        let xml = DanmakuParser.parseXML(data)
        danmaku = xml.isEmpty ? DanmakuParser.parseJSON(data) : xml
    }

    private func loadSubtitles() async {
        let url = subtitleURL.trimmingCharacters(in: .whitespaces)
        guard !url.isEmpty,
              let text = try? await APIClient.fetchText(url) else { return }
        cues = SubtitleParser.parse(text)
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
                        .tint(Color(red: 0.10, green: 0.50,
                                    blue: 0.95))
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
                    Color.black.opacity(0.32)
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
                Text("更多设置")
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
                .accessibilityLabel("关闭更多")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            Divider().overlay(Color.white.opacity(0.18))
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    morePanelActions
                    if !isLive { morePanelSkip }
                    morePanelQuality
                    VStack(alignment: .leading, spacing: 10) {
                        moreSectionTitle("陪看")
                        Toggle("陪看悄悄话", isOn: $companionWhisper)
                            .tint(.gray)
                    }
                }
                .padding(16)
            }
        }
        .frame(width: width)
        .frame(maxHeight: maxHeight)
        .foregroundStyle(.white)
        // 玻璃浮层：strong 深色档保可读，底下视频透出来；
        // 再压一层淡淡黑底，亮画面上白字也不糊。
        .background(Color.black.opacity(0.28),
                    in: RoundedRectangle(cornerRadius: 26,
                                         style: .continuous))
        .liquidGlass(cornerRadius: 26, strong: true, onDark: true)
        .shadow(color: .black.opacity(0.45), radius: 24, y: 10)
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
                .tint(.gray)
            Toggle("HDR 转 SDR（Beta）", isOn: Binding(
                get: { hdrToSDRBeta },
                set: { hdrToSDRBeta = $0
                       if $0 { sdrToHDRBeta = false } }))
                .tint(.gray)
            Toggle("视频补帧", isOn: $frameInterpolation)
                .tint(.gray)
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

    private func stop() {
        if let timeObserver {
            player?.removeTimeObserver(timeObserver)
        }
        timeObserver = nil
        if let vodItem, let episode, let player {
            store.recordProgress(
                item: vodItem, episode: episode,
                position: player.currentTime().seconds,
                duration: durationSeconds
            )
        }
        player?.pause()
        player = nil
    }
}

// MARK: - iOS 播放控件层 + 内核选择
//
// 控件全在右边、按类归好（用户 2026-12-24）：右侧水滴
// 分类轨（播放/音画/工具）点开透明面板；中央只留后退10/
// 播放暂停/快进10，底部只留进度条，顶部只留返回/标题。
// 全部清透水滴，不用实白圆钮。4 秒无操作自动收起，
// 面板展开时不收，暂停时常显。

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
                            // 锁定/选集开着/分类面板开着时
                            // 不抢手势，选集走右下「剧集」键。
                            guard !controlsLocked,
                                  !showEpisodePanel,
                                  controlCategory == nil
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
                                return
                            }
                            // 选集开着时下滑收起；其余仍是
                            // 单击显隐/双击快进快退。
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
                    // 锁定后只剩右侧一颗解锁水滴，不挡画面。
                    HStack {
                        Spacer()
                        Button {
                            controlsLocked = false
                            pokeControls()
                        } label: {
                            Image(systemName: "lock.fill")
                                .font(.headline)
                                .foregroundStyle(.white)
                                .frame(width: 48, height: 48)
                                .playerDropletCircle(selected: true)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.droplet)
                        .accessibilityLabel("解锁控件")
                    }
                    .padding(.trailing, 14)
                } else if showControls {
                    VStack(spacing: 0) {
                        Spacer()
                        // 弧形剧集打开时中央键让位，不和卡片打架。
                        if !showEpisodePanel {
                            centerControls
                        }
                        Spacer()
                        bottomControls
                    }
                    // 竖屏页视频只有 16:9 一块：右侧分类轨
                    // 收起，功能在下方信息区（缓存/收藏/换源/
                    // 选集）与全屏里，不挤画面。
                    if !effectivePortrait, !showEpisodePanel {
                        rightControlRail(container: geo.size)
                    }
                }
                // 右下角「剧集」呼出键：点开弧形选集，
                // 再点收回；跟控件一起显隐，不挡画面。
                if canSwipeEpisodes, showControls,
                   !controlsLocked {
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            Button {
                                if showEpisodePanel {
                                    closeEpisodePanel()
                                } else {
                                    openEpisodePanel()
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName:
                                        showEpisodePanel
                                        ? "xmark"
                                        : "rectangle.stack.fill")
                                        .font(.caption.weight(.bold))
                                    Text("剧集")
                                        .font(.subheadline
                                            .weight(.bold))
                                }
                                .foregroundStyle(.white)
                                .shadow(color: .black.opacity(0.5),
                                        radius: 3)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .playerDropletCapsule(
                                    selected: showEpisodePanel)
                                .contentShape(Capsule())
                            }
                            .buttonStyle(.droplet)
                            .accessibilityLabel(showEpisodePanel
                                ? "收起剧集" : "打开剧集选集")
                        }
                        .padding(.trailing, 14)
                        // 抬到进度条上方，右下角一眼能看见，
                        // 不和底部进度条挤在一起。
                        .padding(.bottom, 64)
                    }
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
                if showEpisodePanel {
                    episodePanel(container: geo.size)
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

    #if os(iOS)
    private var infoChips: some View {
        HStack(spacing: 6) {
            Text(Date(), format: .dateTime.hour().minute())
            Text(kernelDecision.formatLabel)
            Text(kernelDecision.choice.rawValue)
            if let size = player?.currentItem?.presentationSize,
               size.width > 0 {
                Text("\(Int(size.height))P")
            }
            if useStrongKernel, superResolution != "off" {
                Text(superResolution == "strong" ? "SR 强力" : "SR")
            }
            if aspectMode != .fit { Text(aspectMode.label) }
            if pinchScale > 1.02 {
                Text(String(format: "%.1f×", pinchScale))
            }
            if isLive { Text("直播") }
        }
        .font(.caption.bold())
        .foregroundStyle(.white)
        .padding(.horizontal, 10).padding(.vertical, 5)
        .playerDropletCapsule()
    }

    private var centerControls: some View {
        HStack(spacing: 34) {
            Button { seekRelative(-10); pokeControls() } label: {
                Image(systemName: "gobackward.10")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.5), radius: 4)
                    .frame(width: 58, height: 58)
                    .playerDropletCircle()
            }
            .buttonStyle(.droplet)
            .accessibilityLabel("快退 10 秒")
            Button { togglePlayPause() } label: {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 32, weight: .bold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.5), radius: 5)
                    .frame(width: 76, height: 76)
                    .playerDropletCircle(selected: true)
            }
            .buttonStyle(.droplet)
            .accessibilityLabel(isPlaying ? "暂停" : "播放")
            Button { seekRelative(10); pokeControls() } label: {
                Image(systemName: "goforward.10")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.5), radius: 4)
                    .frame(width: 58, height: 58)
                    .playerDropletCircle()
            }
            .buttonStyle(.droplet)
            .accessibilityLabel("快进 10 秒")
        }
        .shadow(color: .black.opacity(0.5), radius: 8)
        // 竖屏页视频块矮，中央键略缩小不挤进度条。
        .scaleEffect(effectivePortrait ? 0.82 : 1)
    }

    /// 底部只留进度条 + 时间（直播无进度时只留一条淡渐变
    /// 托底）。所有功能键都在右侧分类轨里。
    private var bottomControls: some View {
        VStack(spacing: 8) {
            if !isLive && durationSeconds > 0 {
                HStack(spacing: 10) {
                    Text(timeText(scrubValue ?? nowSeconds))
                    GeometryReader { geo in
                        Slider(
                            value: Binding(
                                get: { scrubValue ?? nowSeconds },
                                set: {
                                    scrubValue = $0
                                    scrubThumbnails.request(
                                        urlString: urlString,
                                        headers: headers,
                                        seconds: $0,
                                        duration: durationSeconds)
                                }),
                            in: 0...max(durationSeconds, 1)
                        ) { editing in
                            if editing {
                                isScrubbing = true
                                scrubThumbnails.request(
                                    urlString: urlString,
                                    headers: headers,
                                    seconds: scrubValue
                                        ?? nowSeconds,
                                    duration: durationSeconds)
                            } else {
                                isScrubbing = false
                                scrubThumbnails.cancelPending()
                                if let target = scrubValue {
                                    seekAbsolute(target)
                                    scrubValue = nil
                                    pokeControls()
                                }
                            }
                        }
                        .tint(.white)
                        .overlay(alignment: .topLeading) {
                            if isScrubbing {
                                scrubPreview(trackWidth: geo.size.width)
                                    .offset(y: -132)
                            }
                        }
                    }
                    .frame(height: 28)
                    Text(timeText(durationSeconds))
                    if sleepMinutes > 0 {
                        Label("\(sleepMinutes)分",
                              systemImage: "moon.zzz.fill")
                            .font(.caption.bold())
                    }
                    if PlayerLoopLogic.isArmed(
                        a: loopPointA, b: loopPointB) {
                        Label("AB", systemImage: "repeat")
                            .font(.caption.bold())
                    }
                    if effectivePortrait {
                        portraitFullscreenButton
                    }
                }
                .font(.subheadline.monospacedDigit().weight(.semibold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.55), radius: 3)
            } else if effectivePortrait {
                HStack {
                    Spacer()
                    portraitFullscreenButton
                }
                .foregroundStyle(.white)
            }
        }
        .padding(.leading, 16)
        // 全屏右侧给分类轨留位；竖屏页无轨，只留边距。
        .padding(.trailing, effectivePortrait ? 12
                    : (canSwipeEpisodes ? 116 : 84))
        .padding(.top, 22)
        .padding(.bottom, 12)
        .background(
            LinearGradient(colors: [.clear, .black.opacity(0.5)],
                           startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false))
    }

    /// 竖屏页进度条右端全屏键：点它在当前方向铺满，
    /// 不强制横屏；全屏里退出全屏再回竖屏页。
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
        .accessibilityLabel("全屏播放")
    }

    // MARK: 弧形剧集（右下呼出，点集真播放）

    private var orderedPanelEpisodes: [Episode] {
        guard let group = episodePanelGroup else { return [] }
        return episodePanelReversed
            ? Array(group.episodes.reversed()) : group.episodes
    }

    private func openEpisodePanel() {
        guard canSwipeEpisodes else { return }
        episodePanelSource = episode?.sourceName
        controlCategory = nil
        controlsHideTask?.cancel()
        showControls = true
        focusCurrentEpisode()
        withAnimation(.spring(response: 0.42,
                              dampingFraction: 0.82)) {
            showEpisodePanel = true
        }
        scheduleEpisodeArcHide()
        // 没带选集（历史续播常见）就现拉详情补齐，
        // 面板先开、拉到自动出卡，不返回、不装死。
        if orderedPanelEpisodes.isEmpty {
            Task { await fetchEpisodeGroupsIfNeeded() }
        }
    }

    /// 焦点落在正在播放那集（中间最大）。
    private func focusCurrentEpisode() {
        let episodes = orderedPanelEpisodes
        episodeFocusIndex = episodes.firstIndex {
            $0.title == episode?.title
                && ($0.sourceName.isEmpty
                    || $0.sourceName == episode?.sourceName)
        } ?? 0
    }

    private func fetchEpisodeGroupsIfNeeded() async {
        guard let vodItem, episodeItem?.episodeGroups.isEmpty ?? true,
              !episodePanelLoading,
              let site = store.site(forKey: vodItem.siteKey)
        else { return }
        episodePanelLoading = true
        defer { episodePanelLoading = false }
        if let full = try? await APIClient.detail(
            site: site, vodId: vodItem.vodId),
           !full.episodeGroups.isEmpty {
            fetchedVodItem = full
            focusCurrentEpisode()
            scheduleEpisodeArcHide()
        }
    }

    private func closeEpisodePanel() {
        episodeArcHideTask?.cancel()
        episodeArcDragStart = nil
        withAnimation(.spring(response: 0.38,
                              dampingFraction: 0.86)) {
            showEpisodePanel = false
        }
        pokeControls()
    }

    /// 无操作 2 秒自动收回角里；滑动/换线路时重新计时。
    private func scheduleEpisodeArcHide() {
        episodeArcHideTask?.cancel()
        episodeArcHideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(
                EpisodeArcLogic.autoHideSeconds))
            guard !Task.isCancelled, showEpisodePanel,
                  episodeArcDragStart == nil else { return }
            closeEpisodePanel()
        }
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

    /// 弧形选集：卡片从右下角「剧集」键一颗颗冒出来，
    /// 沿右边弧线延伸到右上角，中间最大、两角最小，
    /// 背景透明只留海报本身；上下滑动换焦点，
    /// 点哪张立刻播哪张。左侧和中间画面不遮挡。
    private func episodePanel(container: CGSize) -> some View {
        let episodes = orderedPanelEpisodes
        let focus = EpisodeArcLogic.clampedFocus(
            episodeFocusIndex, count: episodes.count)
        return ZStack {
            // 点弧线外收起，不压暗画面。
            Color.black.opacity(0.001)
                .contentShape(Rectangle())
                .onTapGesture { closeEpisodePanel() }
            if let group = episodePanelGroup, !episodes.isEmpty {
                // 只渲染焦点上下各 3 张，集再多也不卡。
                ForEach(-EpisodeArcLogic.visibleRadius
                        ... EpisodeArcLogic.visibleRadius,
                        id: \.self) { offset in
                    let index = focus + offset
                    if episodes.indices.contains(index) {
                        episodeArcCell(
                            episodes[index], offset: offset,
                            container: container)
                    }
                }
                episodeArcTools(group: group)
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
            }
        }
        .task(id: episodeItem?.id ?? "") {
            await loadEpisodeArtwork()
        }
        // 沿弧线上下滑动找集：上滑看后面的集。
        // 与卡片点按并行，轻点不触发换焦点。
        .simultaneousGesture(
            DragGesture(minimumDistance: 18)
                .onChanged { value in
                    if episodeArcDragStart == nil {
                        episodeArcDragStart = focus
                        episodeArcHideTask?.cancel()
                    }
                    let start = episodeArcDragStart ?? focus
                    let next = EpisodeArcLogic.focusAfterDrag(
                        startFocus: start,
                        translationHeight: value.translation.height,
                        count: episodes.count)
                    if next != episodeFocusIndex {
                        withAnimation(.spring(
                            response: 0.32,
                            dampingFraction: 0.84)) {
                            episodeFocusIndex = next
                        }
                    }
                }
                .onEnded { _ in
                    episodeArcDragStart = nil
                    scheduleEpisodeArcHide()
                })
    }

    /// 左下角小工具：换线路 / 正倒序（透明胶囊，
    /// 不占弧线位置）。操作后重新计 2 秒。
    private func episodeArcTools(
        group: (source: String, episodes: [Episode])
    ) -> some View {
        VStack {
            Spacer()
            HStack(spacing: 8) {
                if let groups = episodeItem?.episodeGroups,
                   groups.count > 1 {
                    Menu {
                        ForEach(groups, id: \.source) { candidate in
                            Button {
                                episodePanelSource = candidate.source
                                episodeFocusIndex = 0
                                scheduleEpisodeArcHide()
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
                    let count = orderedPanelEpisodes.count
                    episodeFocusIndex = EpisodeArcLogic
                        .clampedFocus(count - 1 - episodeFocusIndex,
                                      count: count)
                    scheduleEpisodeArcHide()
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
                Text("\(episodeFocusIndex + 1)/\(group.episodes.count)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .shadow(color: .black.opacity(0.55), radius: 3)
                Spacer()
            }
            .padding(.leading, 16)
            // 给右下「剧集」键和底部进度条留位。
            .padding(.bottom, 56)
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

    /// 弧线上一张透明卡：海报 + 集名压在图上，
    /// 没有实色背景；点按立刻播这一集。
    private func episodeArcCell(_ item: Episode, offset: Int,
                                container: CGSize) -> some View {
        let isCurrent = episode.map {
            $0.title == item.title
                && ($0.sourceName.isEmpty
                    || $0.sourceName == item.sourceName)
        } ?? false
        let watched = episodeItem.map {
            store.savedPosition(itemTitle: $0.title,
                                episode: item) > 5
        } ?? false
        let artwork = PortraitPlayerLogic.episodeNumber(
            fromTitle: item.title).flatMap { episodeArtwork[$0] }
        let width = EpisodeArcLogic.cardWidth(
            distance: offset, containerHeight: container.height)
        let center = EpisodeArcLogic.center(
            offset: offset, container: container)
        let imageURL = (artwork?.stillURL ?? episodeItem?.pic)
            .flatMap(URL.init(string:))
        return Button {
            episodeArcHideTask?.cancel()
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
        } label: {
            ZStack(alignment: .bottomLeading) {
                CachedPosterImage(
                    url: imageURL,
                    maxPixel: PosterImageLoader.wallMaxPixel) {
                    image in
                    image.resizable().scaledToFill()
                        .frame(width: width,
                               height: width * 9 / 16)
                        .clipped()
                } placeholder: {
                    Color.white.opacity(0.08)
                        .frame(width: width,
                               height: width * 9 / 16)
                        .overlay(
                            Image(systemName: "play.rectangle")
                                .foregroundStyle(.white.opacity(0.6)))
                }
                LinearGradient(
                    colors: [.clear, .black.opacity(0.62)],
                    startPoint: .center, endPoint: .bottom)
                // 三角：透明底白三角，当前集蓝色。
                Image(systemName: "play.fill")
                    .font(.system(size: offset == 0 ? 17 : 13,
                                  weight: .bold))
                    .foregroundStyle(.white)
                    .offset(x: 1)
                    .shadow(color: .black.opacity(0.6), radius: 4)
                    .frame(maxWidth: .infinity,
                           maxHeight: .infinity,
                           alignment: .center)
                HStack(spacing: 5) {
                    Text(episodeArcTitle(item))
                        .font(.system(
                            size: offset == 0 ? 15 : 12,
                            weight: .bold))
                        .lineLimit(1)
                    if isCurrent {
                        Text("播放中")
                            .font(.caption2.weight(.black))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.blue, in: Capsule())
                    } else if watched {
                        Text("看过")
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.black.opacity(0.5),
                                        in: Capsule())
                    }
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.6), radius: 3)
                .padding(7)
            }
            .frame(width: width, height: width * 9 / 16)
            .clipShape(RoundedRectangle(cornerRadius: 12,
                                        style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12,
                                 style: .continuous)
                    .strokeBorder(
                        isCurrent ? Color.blue
                            : Color.white.opacity(
                                offset == 0 ? 0.75 : 0.4),
                        lineWidth: isCurrent ? 2.5
                            : (offset == 0 ? 1.6 : 1)))
            .shadow(color: .black.opacity(0.45),
                    radius: offset == 0 ? 14 : 8, y: 4)
            .contentShape(RoundedRectangle(
                cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.droplet)
        .opacity(EpisodeArcLogic.opacity(distance: offset))
        .rotationEffect(.degrees(
            EpisodeArcLogic.rotationDegrees(offset: offset)))
        .position(center)
        .zIndex(Double(10 - abs(offset)))
        // 从右下角冒出来 / 收回角里。
        .transition(.scale(scale: 0.3, anchor: .bottomTrailing)
            .combined(with: .opacity))
        .accessibilityLabel(item.title
                            + (isCurrent ? "，播放中" : "")
                            + "，点按播放")
    }

    private func episodeArcTitle(_ item: Episode) -> String {
        if let number = PortraitPlayerLogic.episodeNumber(
            fromTitle: item.title) {
            return "第\(number)集"
        }
        return item.title
    }

    // MARK: 右侧分类轨 + 展开面板

    /// 右侧一条水滴分类轨；点分类在轨左侧展开透明面板。
    private func rightControlRail(container: CGSize) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Spacer(minLength: 0)
            if let category = controlCategory {
                categoryPanel(category, container: container)
                    .transition(.move(edge: .trailing)
                        .combined(with: .opacity))
            }
            VStack(spacing: 10) {
                ForEach(PlayerControlCategory.allCases) { category in
                    categoryRailButton(category)
                }
            }
        }
        .padding(.trailing, 12)
        .padding(.top, isFullscreen ? 62 : 14)
        .padding(.bottom, 74)
        .frame(maxWidth: .infinity, maxHeight: .infinity,
               alignment: .trailing)
    }

    private func categoryRailButton(
        _ category: PlayerControlCategory) -> some View {
        let selected = controlCategory == category
        return Button {
            withAnimation(.spring(response: 0.38,
                                  dampingFraction: 0.78)) {
                controlCategory = PlayerControlRailLogic.toggled(
                    current: controlCategory, tapped: category)
            }
            pokeControls()
        } label: {
            VStack(spacing: 3) {
                Image(systemName: category.icon)
                    .font(.system(size: 20, weight: .semibold))
                Text(category.title)
                    .font(.caption2.weight(.bold))
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.45), radius: 3)
            .frame(width: 54, height: 58)
            .playerDroplet(
                in: RoundedRectangle(cornerRadius: 20,
                                     style: .continuous),
                selected: selected)
            .overlay(alignment: .topTrailing) {
                if selected {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 9, height: 9)
                        .overlay(Circle().strokeBorder(
                            Color.blue, lineWidth: 2))
                        .offset(x: 3, y: -3)
                }
            }
            .scaleEffect(selected ? 1.08 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 20,
                                           style: .continuous))
        }
        .buttonStyle(.droplet)
        .accessibilityLabel("\(category.title)控件")
        .accessibilityValue(selected ? "已展开" : "未展开")
    }

    private func categoryPanel(_ category: PlayerControlCategory,
                               container: CGSize) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: category.icon)
                Text(category.title)
                    .font(.headline)
                Spacer()
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        controlCategory = nil
                    }
                    pokeControls()
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .frame(width: 30, height: 30)
                        .playerDropletCircle()
                        .contentShape(Circle())
                }
                .buttonStyle(.droplet)
                .accessibilityLabel("收起\(category.title)面板")
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 8)
            ScrollView(showsIndicators: false) {
                Group {
                    if category == .playback {
                        playbackPanel
                    } else if category == .audioVideo {
                        audioVideoPanel
                    } else {
                        toolsPanel
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 14)
            }
        }
        .foregroundStyle(.white)
        .frame(width: PlayerControlRailLogic.panelWidth(
            containerWidth: container.width))
        .frame(maxHeight: PlayerControlRailLogic.panelMaxHeight(
            containerHeight: container.height))
        .playerDroplet(
            in: RoundedRectangle(cornerRadius: 26,
                                 style: .continuous))
        .shadow(color: .black.opacity(0.4), radius: 20, y: 8)
    }

    /// 面板里的水滴小格：图标 + 主字，选中态蓝色水滴。
    private func railTile(_ title: String, _ icon: String,
                          selected: Bool = false,
                          action: @escaping () -> Void) -> some View {
        Button {
            action()
            pokeControls()
        } label: {
            VStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 19, weight: .semibold))
                Text(title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.45), radius: 3)
            .frame(maxWidth: .infinity)
            .frame(height: 60)
            .playerDroplet(
                in: RoundedRectangle(cornerRadius: 18,
                                     style: .continuous),
                selected: selected)
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark")
                        .font(.caption2.weight(.black))
                        .foregroundStyle(.white)
                        .frame(width: 18, height: 18)
                        .background(Color.blue, in: Circle())
                        .overlay(Circle().strokeBorder(
                            Color.white, lineWidth: 1.5))
                        .offset(x: 4, y: -4)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 18,
                                           style: .continuous))
        }
        .buttonStyle(.droplet)
        .accessibilityLabel(title)
        .accessibilityValue(selected ? "已选中" : "")
    }

    private var railGrid: [GridItem] {
        [GridItem(.flexible(), spacing: 8),
         GridItem(.flexible(), spacing: 8),
         GridItem(.flexible(), spacing: 8)]
    }

    // 播放类：换台/上下集、倍速、AB 循环、定时、收藏、下载。
    // 选集不在这里，移出到右下角「剧集」键。
    private var playbackPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            LazyVGrid(columns: railGrid, spacing: 8) {
                if isLive, let onLiveChannelStep {
                    railTile("上一台", "chevron.up") {
                        onLiveChannelStep(-1)
                    }
                    railTile("下一台", "chevron.down") {
                        onLiveChannelStep(1)
                    }
                } else {
                    // 「选集」已移出播放面板：右下角常驻
                    // 「剧集」键点开弧形选集（2026-12-24
                    // 用户要求），面板里不再重复放。
                    if onPrevious != nil {
                        railTile("上一集", "backward.end.fill") {
                            onPrevious?()
                        }
                    }
                    if onEnded != nil {
                        railTile("下一集", "forward.end.fill") {
                            onEnded?()
                        }
                    }
                }
                speedTile
                sleepTile
                if let vodItem {
                    railTile(store.isFavorite(vodItem)
                             ? "已收藏" : "收藏",
                             store.isFavorite(vodItem)
                             ? "heart.fill" : "heart",
                             selected: store.isFavorite(vodItem)) {
                        store.toggleFavorite(vodItem)
                    }
                }
                if !isLive {
                    railTile("下载", "arrow.down.circle") {
                        downloadCurrent()
                    }
                }
            }
            if !isLive {
                VStack(alignment: .leading, spacing: 8) {
                    Text("AB 循环")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white.opacity(0.65))
                    HStack(spacing: 8) {
                        railTile(loopPointA.map {
                            "A \(timeText($0))"
                        } ?? "设 A 点", "a.circle",
                                 selected: loopPointA != nil) {
                            loopPointA = nowSeconds
                            if let b = loopPointB, b <= nowSeconds {
                                loopPointB = nil
                            }
                            showPlayerToast("A 点 \(timeText(nowSeconds))")
                        }
                        railTile(loopPointB.map {
                            "B \(timeText($0))"
                        } ?? "设 B 点", "b.circle",
                                 selected: loopPointB != nil) {
                            if let a = loopPointA,
                               nowSeconds > a + 1 {
                                loopPointB = nowSeconds
                                showPlayerToast(
                                    "AB 循环 \(timeText(a))–\(timeText(nowSeconds))")
                            } else {
                                showPlayerToast("先设 A 点，再到后面设 B 点")
                            }
                        }
                        railTile("清除", "xmark.circle") {
                            loopPointA = nil
                            loopPointB = nil
                            showPlayerToast("AB 循环已清除")
                        }
                    }
                }
            }
        }
    }

    private var speedTile: some View {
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
            VStack(spacing: 5) {
                Text(String(format: "%g×", rate))
                    .font(.system(size: 17, weight: .bold))
                Text("倍速")
                    .font(.caption.weight(.semibold))
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.45), radius: 3)
            .frame(maxWidth: .infinity)
            .frame(height: 60)
            .playerDroplet(
                in: RoundedRectangle(cornerRadius: 18,
                                     style: .continuous),
                selected: rate != 1.0)
            .contentShape(RoundedRectangle(cornerRadius: 18,
                                           style: .continuous))
        }
        .accessibilityLabel("倍速")
    }

    private var sleepTile: some View {
        Menu {
            ForEach(PlayerSleepTimerLogic.options, id: \.self) {
                minutes in
                Button {
                    setSleepTimer(minutes: minutes)
                } label: {
                    if sleepMinutes == minutes {
                        Label(PlayerSleepTimerLogic.label(
                            minutes: minutes),
                              systemImage: "checkmark")
                    } else {
                        Text(PlayerSleepTimerLogic.label(
                            minutes: minutes))
                    }
                }
            }
        } label: {
            VStack(spacing: 5) {
                Image(systemName: "moon.zzz")
                    .font(.system(size: 19, weight: .semibold))
                Text(sleepMinutes > 0
                     ? "定时 \(sleepMinutes)分" : "定时关闭")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.45), radius: 3)
            .frame(maxWidth: .infinity)
            .frame(height: 60)
            .playerDroplet(
                in: RoundedRectangle(cornerRadius: 18,
                                     style: .continuous),
                selected: sleepMinutes > 0)
            .contentShape(RoundedRectangle(cornerRadius: 18,
                                           style: .continuous))
        }
        .accessibilityLabel("定时关闭")
    }

    private func setSleepTimer(minutes: Int) {
        sleepMinutes = minutes
        sleepTask?.cancel()
        sleepTask = nil
        pokeControls()
        guard minutes > 0 else {
            showPlayerToast("定时关闭已取消")
            return
        }
        showPlayerToast("\(minutes) 分钟后自动暂停")
        sleepTask = Task { @MainActor in
            try? await Task.sleep(
                for: .seconds(Double(minutes) * 60))
            guard !Task.isCancelled else { return }
            sleepMinutes = 0
            if isPlaying { togglePlayPause() }
            showPlayerToast("定时到，已暂停")
        }
    }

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

    // 音画类：字幕、音轨、画面、内核、弹幕、画质，附播放信息。
    private var audioVideoPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            LazyVGrid(columns: railGrid, spacing: 8) {
                railTile("字幕", "captions.bubble") {
                    controlCategory = nil
                    showSubtitleSheet = true
                }
                railTile("音轨", "waveform") {
                    controlCategory = nil
                    showAudioTrackSheet = true
                }
                railTile("画面·\(aspectMode.label)",
                         "aspectratio",
                         selected: aspectMode != .fit) {
                    cycleAspectMode()
                }
                railTile("内核", "cpu") {
                    controlCategory = nil
                    showKernelInfo = true
                }
                railTile(danmaku.isEmpty ? "弹幕" : "弹幕已开",
                         danmaku.isEmpty
                         ? "text.bubble" : "text.bubble.fill",
                         selected: !danmaku.isEmpty) {
                    controlCategory = nil
                    showDanmakuPrompt = true
                }
                railTile("画质", "sparkles") {
                    controlCategory = nil
                    openMorePanel()
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("播放信息")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white.opacity(0.65))
                infoChips
                Text(kernelDecision.explanation)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.75))
            }
        }
    }

    // 工具类：画中画、投屏、全屏、锁定、助手、更多设置。
    // 声音/亮度不在面板放滑杆，改屏幕竖滑（左声音右亮度）。
    // 视频画面里不放助手形象，陪看开关不在 iOS 出现。
    private var toolsPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            LazyVGrid(columns: railGrid, spacing: 8) {
                railTile("画中画", "pip.enter") {
                    startPictureInPicture()
                }
                VStack(spacing: 5) {
                    AirPlayRoutePicker()
                        .frame(width: 30, height: 26)
                    Text("投屏")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 60)
                .playerDroplet(
                    in: RoundedRectangle(cornerRadius: 18,
                                         style: .continuous))
                .accessibilityLabel("投屏 AirPlay")
                railTile(isFullscreen ? "退出全屏" : "全屏",
                         isFullscreen
                         ? "arrow.down.right.and.arrow.up.left"
                         : "arrow.up.left.and.arrow.down.right") {
                    setFullscreen(!isFullscreen)
                }
                railTile("锁定", "lock.open.fill") {
                    controlCategory = nil
                    controlsLocked = true
                    controlsHideTask?.cancel()
                }
                railTile("助手", "person.crop.circle") {
                    controlCategory = nil
                    showCompanionChat = true
                }
                railTile("更多设置", "ellipsis.circle") {
                    controlCategory = nil
                    openMorePanel()
                }
            }
        }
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
            if !showControls { controlCategory = nil }
        }
        if showControls {
            pokeControls()
        } else {
            controlsHideTask?.cancel()
        }
    }

    func pokeControls() {
        showControls = true
        controlsHideTask?.cancel()
        controlsHideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, isPlaying, !controlsLocked,
                  scrubValue == nil, !showEpisodePanel,
                  controlCategory == nil else { return }
            withAnimation(.easeInOut(duration: 0.25)) {
                showControls = false
            }
        }
    }

    func togglePlayPause() {
        if isPlaying {
            PlayerCommandCenter.shared.send(.pause)
            isPlaying = false
            vlcPlaying = false
            userPaused = true
            controlsHideTask?.cancel()
            showControls = true
        } else {
            PlayerCommandCenter.shared.send(.resume)
            isPlaying = true
            vlcPlaying = true
            userPaused = false
            pokeControls()
        }
    }

    func seekRelative(_ seconds: Double) {
        if useExternalKernel {
            PlayerCommandCenter.shared.send(.seek(seconds))
            showSeekHint(seconds)
        } else {
            seek(by: seconds)
        }
    }

    func seekAbsolute(_ target: Double) {
        if useExternalKernel {
            PlayerCommandCenter.shared.send(
                .seek(target - nowSeconds))
        } else if let player {
            player.seek(to: CMTime(seconds: target,
                                   preferredTimescale: 600))
        }
        nowSeconds = target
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
                HStack(spacing: 8) {
                    Text("SR 超分")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white.opacity(0.72))
                    Spacer()
                    ForEach(srOptions, id: \.value) { option in
                        Button {
                            superResolution = option.value
                        } label: {
                            Text(option.name)
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    superResolution == option.value
                                        ? Color(red: 0.10, green: 0.50,
                                                blue: 0.95)
                                            .opacity(0.65)
                                        : Color.white.opacity(0.10),
                                    in: Capsule())
                                .overlay(Capsule().strokeBorder(
                                    .white.opacity(0.22),
                                    lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(
                            "SR 超分\(option.name)：\(option.summary)")
                    }
                }
                .padding(.top, 2)
                Text(kernelDecision.explanation)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.66))
                    .lineLimit(1)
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
        let selected = (kernelOverride ?? kernel) == option.value
        return Button {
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

    private var srOptions:
        [(value: String, name: String, summary: String)] {
        [("off", "关闭", "原始画质，最省电"),
         ("standard", "标准", "EWA 超分 + 去色带，清晰度和功耗均衡"),
         ("strong", "强力", "更锐的 EWA 超分，低清片源效果最明显")]
    }

    private var kernelOptions:
        [(value: String, name: String, summary: String)] {
        [("auto", "自动", "智能选核，失败自动换"),
         ("av", "AVPlayer", "HLS/MP4，画中画"),
         ("strong", "mpv", "ASS 字幕 / 杜比视界"),
         ("vlc", "VLC", "MKV 等格式兜底")]
    }
}
