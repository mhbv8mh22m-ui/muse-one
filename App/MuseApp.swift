import AVFoundation
import AVKit
import SwiftUI

@main
struct MuseApp: App {
    @StateObject private var store = Store()
    @AppStorage(AppearanceCustom.appearanceKey)
    private var appearance = AppearanceCustom.defaultAppearance
    // 外观自定义键在根视图观察：设置里改主题色/背景/风格，
    // 整棵树随之重算刷新（不用 .id 重建，导航栈不丢）。
    @AppStorage(AppearanceCustom.accentKey)
    private var accentChoice = "mono"
    @AppStorage(AppearanceCustom.accentCustomKey)
    private var accentCustomHex = "#0A84FF"
    @AppStorage(AppearanceCustom.backgroundKey)
    private var backgroundChoice = "default"
    @AppStorage(AppearanceCustom.backgroundCustomKey)
    private var backgroundCustomHex = "#F5F0E8"
    @AppStorage(AppearanceCustom.ambientKey)
    private var ambientIntensity = AppearanceCustom.defaultAmbient
    @AppStorage(AppearanceCustom.iconColorsKey)
    private var iconColorOverrides = ""
    @AppStorage(AppearanceCustom.iconStyleKey)
    private var iconStyle = AppearanceCustom.defaultIconStyle
    @AppStorage("uiStyle") private var uiStyle = "glass"
    @AppStorage("visibleTabs") private var visibleTabs = AppTab.defaultTabs
    /// 打开默认发现页（真机要求）；发现页签被关掉/
    /// 儿童模式隐藏时 onAppear 里落到第一个可用页。
    @State private var selection: AppTab = AppTab.defaultSelection
    /// 只实例化打开过的页签：冷启动不再把搜索/网盘/
    /// 助手等全部页面（及其网络任务）一口气建出来。
    @State private var visitedTabs: Set<AppTab> = [.discover]
    /// 开场同一次打开只播一次（见 SplashLaunchGate）：
    /// 退后台再回来、根视图被系统重建时，本进程已经
    /// 播过就直接进主界面，不重播；彻底关掉重开才再播。
    @State private var showSplash = !SplashLaunchGate.hasShownSplash
    /// 主界面是否已浮现落位：开场期间主界面在下面略小、
    /// 略低、带模糊，开场退出时一起动画落位（见
    /// SplashTransitionPolicy），不硬切。开场已播过时
    /// 主界面直接落位，不再带模糊偏移。
    @State private var mainRevealed = SplashLaunchGate.hasShownSplash
    @Environment(\.accessibilityReduceMotion)
    private var reduceMotion
    /// 喊名字唤醒时弹出的助手页（助手已不在底栏）。
    @State private var showAssistant = false
    /// 底栏滚动隐藏（真机反馈底栏太大）：下滑浏览时收起，
    /// 上滑或点底部小把手唤回。
    @State private var tabBarHidden = false
    /// 键盘升起时底栏收起、内容留白归零（真机反馈底栏被
    /// 键盘顶到半空且键盘收不掉，见 KeyboardDismiss.swift）。
    @State private var keyboardVisible = false
    /// 当前窗口宽度：iPad 大屏用左侧导航轨，分屏小窗回底栏。
    @State private var windowWidth: CGFloat =
        PadLayout.isPad ? 1024 : 0
    /// 当前窗口高度：和宽度一起判竖屏（竖屏改顶栏）。
    @State private var windowHeight: CGFloat = 0
    /// iPad 导航形态（与 PadSidebar/PadTopBar 同键）：
    /// 置顶 = 左侧栏，简化 = 整栏移到顶部做顶栏。
    @AppStorage(PadLayout.pinnedKey) private var padSidebarPinned = true
    /// 沉浸推入页（详情/找片源）计数：>0 时根层
    /// 浮动外壳撤出，不漏进详情页叠双顶栏。
    @AppStorage(MuseDesign.shellSuppressedCountKey)
    private var shellSuppressedCount = 0
    private var shellSuppressed: Bool { shellSuppressedCount > 0 }

    /// 是否用 iPad 大屏外壳（左栏/顶栏 + 内容硬让位）；播放全屏时撤掉。
    private var usePadShell: Bool {
        !playerActive && PadLayout.useShell(
            isPad: PadLayout.isPad, width: windowWidth)
    }
    /// 实际形态：iPad 竖屏一律顶栏、内容占满全宽
    /// （侧栏在竖屏占宽太多，卡片比例不对，真机反馈）；
    /// 存的置顶选择不改，转回横屏自动恢复侧栏。
    private var effectivePadPinned: Bool {
        PadLayout.effectivePinned(
            pinned: padSidebarPinned,
            width: windowWidth, height: windowHeight)
    }
    /// 播放页在前台时隐藏底栏并去掉底部留白，画面真全屏
    /// （PlayerView 出现/消失时写入）。
    @AppStorage("musePlayerActive") private var playerActive = false
    @AppStorage(Onboarding.seenKey) private var hasSeenOnboarding = false
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var wake = WakeWordListener.shared

    init() {
        // 默认改深色：旧设备首次启动新版切一次（见
        // AppearanceCustom.applyDarkDefaultMigration）。
        AppearanceCustom.applyDarkDefaultMigration()
        // 默认内核改 AVPlayer：旧存档「自动」一次性迁过去。
        PlaybackKernelDefault.applyMigration()
        // 防上次异常退出残留「播放中」标记把底栏藏没了。
        UserDefaults.standard.set(false, forKey: "musePlayerActive")
        // 防上次异常退出残留外壳抑制计数把导航藏没了。
        UserDefaults.standard.set(
            0, forKey: MuseDesign.shellSuppressedCountKey)
        // 音频会话推迟到真正播放时激活（PlayerView.start），
        // 冷启动少一步系统调用，也不抢占其他 App 的音频。
    }

    /// Extra bottom inset so scrollable content / the assistant
    /// input can clear the floating glass bar (taller now that
    /// tab labels are a size larger) instead of hiding under it.
    private var bottomBarClearance: CGFloat {
        // 沉浸详情页底栏撤出，留白收小，内容贴底。
        if shellSuppressed { return 18 }
        // 底栏稍微放大（图标 20 + 11pt 标签），实际高约 58；
        // 68 留足不藏最后一行又不浪费屏。tvOS 焦点放大后更高，多留一点。
        #if os(tvOS)
        return 110
        #else
        return KeyboardBarPolicy.bottomClearance(
            keyboardVisible: keyboardVisible,
            playerActive: playerActive,
            usePadShell: usePadShell,
            tabBarHidden: tabBarHidden)
        #endif
    }

    private var tabs: [AppTab] {
        let selected = visibleTabs.split(separator: ",")
            .compactMap { AppTab(rawValue: String($0)) }
        var base = selected.isEmpty ? [.now, .discover, .settings] : selected
        // 助手已移到现在播放/搜索右上角：旧存档底栏里的助手一并撤掉。
        base.removeAll { $0 == .assistant }
        // 「设置」常驻：关掉它就再也进不了设置把它打开回来，
        // 旧存档里若已被关掉，这里自动补回。
        if !base.contains(.settings) { base.append(.settings) }
        // 儿童模式上锁时隐藏源/搜索/直播/网盘/媒体库入口；
        // 设置保留但整页被 PIN 挡住（见 SettingsView）。
        guard ParentalLock.shared.isLocked else { return base }
        let hidden: Set<AppTab> = [.sources, .live, .search, .drive, .library, .discover]
        let filtered = base.filter { !hidden.contains($0) }
        return filtered.isEmpty ? [.now, .settings] : filtered
    }

    /// 开场结束（播完/失败/点按跳过/兜底计时）统一入口。
    private func dismissSplash() {
        guard showSplash else { return }
        // 开场顺光向左退、主界面浮现落位，同一条动画曲线，
        // 约 0.95 秒（减动效只短淡出）。
        withAnimation(.easeInOut(
            duration: SplashTransitionPolicy.duration(
                reduceMotion: reduceMotion))) {
            showSplash = false
            mainRevealed = true
        }
        startAfterSplashIfNeeded()
    }

    /// 开场结束后的启动任务，只跑一次。正常路径由
    /// dismissSplash 调用；根视图在开场中途被重建、
    /// 开场不再重播时，由根视图 onAppear 补调用，
    /// 唤醒监听/自动更新/预热不会跟着开场一起丢。
    private func startAfterSplashIfNeeded() {
        guard SplashLaunchGate.claimStartup() else { return }
        if wake.enabled { wake.start() }
        store.autoUpdateIfNeeded()
        #if !os(tvOS)
        // 开场后错峰预热各页签：第一次点底栏不用现建页面+
        // 现加载。节奏放缓（先等 1.2 秒、每页间隔 0.8 秒，
        // 助手页最重不预热）：预热太密会连续建重页面+拉海报，
        // 反而把刚打开时的按键拖卡（真机反馈按键延迟）。
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1200))
            for tab in tabs
            where tab != .assistant && !visitedTabs.contains(tab) {
                try? await Task.sleep(for: .milliseconds(800))
                visitedTabs.insert(tab)
            }
        }
        #endif
    }

    /// 主界面浮现起点 → 落位（开场退出动画里一起变）。
    private var mainScale: CGFloat {
        mainRevealed ? 1 : CGFloat(SplashTransitionPolicy
            .mainInitialScale(reduceMotion: reduceMotion))
    }
    private var mainBlur: CGFloat {
        mainRevealed ? 0 : CGFloat(SplashTransitionPolicy
            .mainInitialBlur(reduceMotion: reduceMotion))
    }
    private var mainOffsetY: CGFloat {
        mainRevealed ? 0 : CGFloat(SplashTransitionPolicy
            .mainInitialOffsetY(reduceMotion: reduceMotion))
    }
    private var mainOpacity: Double {
        mainRevealed ? 1 : SplashTransitionPolicy
            .mainInitialOpacity(reduceMotion: reduceMotion)
    }

    var body: some Scene {
        WindowGroup {
          ZStack {
            #if os(tvOS)
            // 电视版专属布局：左竖导航（可置顶/收起）+ 顶部
            // 搜索时间 + 大 hero 海报墙（见 TVHome.swift），
            // 不再把手机底栏套到电视上。
            TVRootView()
            .environmentObject(store)
            .tint(Theme.amber)
            .opacity(mainOpacity)
            .scaleEffect(mainScale)
            .blur(radius: mainBlur)
            .offset(y: mainOffsetY)
            // 不要用 .id(appearance) 强制重建整棵树：改外观/
            // 底栏时身份一变，NavigationStack 状态全丢，
            // 正看着的设置副页会被弹回首页（真机反馈
            // 「界面与交互里点按键老跳出」）。@AppStorage
            // 变化本身就会让 body 重算、主题色随之刷新。
            #else
            if usePadShell {
                PadAmbientBackground()
            }
            TabView(selection: $selection) {
                ForEach(tabs) { tab in
                    Group {
                        if visitedTabs.contains(tab) {
                        switch tab {
                        case .now: NowView()
                        case .sources: SourcesView()
                        case .live: LiveView()
                        case .search: SearchView()
                        case .discover: DiscoverView()
                        case .favorites: FavoritesView()
                        case .drive: DriveListView()
                        case .library: NavigationStack { MediaServersView() }
                        case .local: NavigationStack { LocalFilesView() }
                        case .settings: SettingsView()
                        case .assistant: AIChatView()
                        }
                        } else {
                            Color.clear
                        }
                    }
                    .safeAreaPadding(.bottom, bottomBarClearance)
                    #if !os(macOS)
                    .toolbar(.hidden, for: .tabBar)
                    #endif
                    .tag(tab)
                }
            }
            // 侧栏是浮在背景上的液态玻璃面板（参考图）：
            // 内容全宽铺到侧栏底下，背景连成一幅供玻璃
            // 折射，不再硬挤出一条沟槽做分区；只用安全区
            // 让文字/列表避开侧栏。简化后的纯文字玻璃顶栏
            // 同样浮在海报上方，内容不留沟槽。
            // 点「简化为顶栏」整栏拉到上面，点顶栏左端
            // 侧栏图标再拉回左边。竖屏自动顶栏、内容全宽，
            // 转回横屏恢复侧栏（effectivePadPinned）。
            .safeAreaPadding(.leading, usePadShell
                     && !shellSuppressed
                     ? PadLayout.contentLeadingInset(
                        pinned: effectivePadPinned) : 0)
            .padding(.top, usePadShell
                     ? PadLayout.contentTopInset(
                        pinned: effectivePadPinned) : 0)
            .animation(.spring(response: 0.42, dampingFraction: 0.82),
                       value: effectivePadPinned)
            .animation(.spring(response: 0.42, dampingFraction: 0.82),
                       value: usePadShell)
            .animation(.spring(response: 0.35, dampingFraction: 0.85),
                       value: shellSuppressed)
            .overlay(alignment: .leading) {
                if usePadShell && effectivePadPinned
                    && !shellSuppressed {
                    PadSidebar(tabs: tabs, selection: $selection) {
                        if AIConnection.assistantEnabled {
                            showAssistant = true
                        }
                    }
                    .transition(.move(edge: .leading)
                        .combined(with: .opacity))
                }
            }
            .overlay(alignment: .top) {
                if usePadShell && !effectivePadPinned
                    && !shellSuppressed {
                    PadTopBar(
                        tabs: tabs, selection: $selection,
                        onAssistant: {
                            if AIConnection.assistantEnabled {
                                showAssistant = true
                            }
                        },
                        // 竖屏顶栏不能展开侧栏，藏左端图标；
                        // 横屏简化顶栏照常能拉回左边。
                        canExpand: !PadLayout.isPortraitWindow(
                            width: windowWidth,
                            height: windowHeight))
                    .transition(.move(edge: .top)
                        .combined(with: .opacity))
                }
            }
            .background {
                GeometryReader { geo in
                    Color.clear
                        .onAppear {
                            windowWidth = geo.size.width
                            windowHeight = geo.size.height
                        }
                        .onChange(of: geo.size.width) { _, w in
                            windowWidth = w
                        }
                        .onChange(of: geo.size.height) { _, h in
                            windowHeight = h
                        }
                }
            }
            .overlay(alignment: .bottom) {
              Group {
                if shellSuppressed
                    || !KeyboardBarPolicy.shouldShowBottomBar(
                    keyboardVisible: keyboardVisible,
                    playerActive: playerActive,
                    usePadShell: usePadShell) {
                    // 播放全屏 / iPad 侧栏 / 键盘升起：底栏和
                    // 把手都不出现（键盘时不悬在键盘上方）。
                    EmptyView()
                } else if tabBarHidden {
                    // 收起后留一个小把手，点它唤回底栏。
                    Capsule()
                        .fill(Color.primary.opacity(0.45))
                        .frame(width: 56, height: 5)
                        .padding(.bottom, 10)
                        .contentShape(Rectangle().inset(by: -14))
                        .onTapGesture {
                            withAnimation(.spring(response: 0.35,
                                                  dampingFraction: 0.85)) {
                                tabBarHidden = false
                            }
                        }
                        .transition(.opacity)
                } else {
                    GlassTabBar(tabs: tabs, selection: $selection)
                        .transition(.move(edge: .bottom)
                            .combined(with: .opacity))
                }
              }
              .museAnchoredToScreenBottom()
            }
            // 滚动隐藏底栏：手指上滑（往下浏览）收起，下滑
            // （回看上方）唤回。simultaneous 不抢滚动/点按；
            // 只认纵向为主的手势，横滑海报行不受影响。
            .simultaneousGesture(
                DragGesture(minimumDistance: 28)
                    .onChanged { value in
                        let dy = value.translation.height
                        // 键盘升起时纵向拖动是收键盘，不动底栏状态。
                        guard !usePadShell, !keyboardVisible,
                              abs(dy) > abs(value.translation.width)
                        else { return }
                        if dy < -28, !tabBarHidden {
                            withAnimation(.spring(response: 0.35,
                                                  dampingFraction: 0.85)) {
                                tabBarHidden = true
                            }
                        } else if dy > 28, tabBarHidden {
                            withAnimation(.spring(response: 0.35,
                                                  dampingFraction: 0.85)) {
                                tabBarHidden = false
                            }
                        }
                    })
            // 边缘滑动返回：不用返回键，左边缘右滑回上一页（见 SwipeBack.swift）。
            .background(SwipeBackEnabler())
            // 键盘「完成」按钮 + 下滑收键盘，全 App 输入框统一装。
            .background(KeyboardDismissEnabler())
            .museTrackKeyboard(visible: $keyboardVisible)
            .environmentObject(store)
            .tint(Theme.amber)
            // 开场 → 主界面过渡：浮现落位（见 dismissSplash）。
            .opacity(mainOpacity)
            .scaleEffect(mainScale)
            .blur(radius: mainBlur)
            .offset(y: mainOffsetY)
            // 同 tvOS：不用 .id(appearance + visibleTabs) 重建，
            // 否则在「界面与交互」里改外观/拨底栏开关，
            // 导航栈被销毁、页面自动跳回设置首页。
            #endif
            if !showSplash && !hasSeenOnboarding {
                // 首次打开（开场动画之后）：新手引导，可跳过；
                // 设置 → 关于 → 重看新手引导 会把标记清掉再次显示。
                OnboardingView { hasSeenOnboarding = true }
                    .transition(.opacity)
                    .zIndex(9)
            }
            if showSplash {
                SplashView(onFinish: dismissSplash)
                    // 退出顺开场结尾光飞出的方向：向左退、
                    // 微微放大淡出，主界面同时浮现落位。
                    .transition(.asymmetric(
                        insertion: .identity,
                        removal: .opacity
                            .combined(with: .scale(scale: CGFloat(
                                SplashTransitionPolicy.splashExitScale(
                                    reduceMotion: reduceMotion))))
                            .combined(with: .offset(
                                x: CGFloat(SplashTransitionPolicy
                                    .splashExitOffsetX(
                                        reduceMotion: reduceMotion)),
                                y: 0))))
                    .zIndex(10)
                    // 露面即占住本进程的开场名额：中途退后台
                    // 再回来也不重播，只显示这一次。
                    .onAppear { SplashLaunchGate.claimSplash() }
                    .onTapGesture { dismissSplash() }
            }
          }
          // 明暗钉在根视图：preferredColorScheme 只挂在
          // TabView 上时不往子树传 environment，导航标题、
          // 卡片、底栏会停在系统那套，出现黑底配黑字白卡
          // （真机反馈深色看不清）。根上同时给 environment，
          // 全窗口一套明暗；跟随系统时不覆盖、走系统。
          .museColorScheme(appearance: appearance)
          .museReadableTextSize()
          // 全 App 开关统一红绿：开绿、关红（见 RedGreenToggleStyle）。
          .toggleStyle(.redGreen)
          .onAppear {
              // 默认发现；发现页签不在可用列表里
              // （被关掉/儿童模式）就落到第一个可用页。
              let initial = AppTab.initialSelection(tabs: tabs)
              if selection != initial { selection = initial }
              visitedTabs.insert(selection)
              // 开场已在本进程播过（退后台回来/根视图重建）：
              // 不重播，直接补跑开场后的启动任务（只跑一次）。
              if !showSplash { startAfterSplashIfNeeded() }
          }
          .onChange(of: selection) { _, tab in
              visitedTabs.insert(tab)
              tabBarHidden = false
          }
          .sensoryFeedback(.selection, trigger: selection)
          .onChange(of: scenePhase) { _, phase in
              // 喊名字唤醒仅前台监听，后台自动停（省电/隐私）。
              wake.setAppActive(phase == .active)
              // 进后台立即落盘待记的播放进度，不等节流计时。
              if phase != .active { store.flushPendingSaves() }
          }
          .onChange(of: wake.lastCommand?.seq) { _, _ in
              // 喊醒后弹出助手页执行指令（助手页消费 lastCommand；
              // 助手已移到右上角入口，不再切底栏页签）。
              // 助手关掉时不弹。
              if AIConnection.assistantEnabled { showAssistant = true }
          }
          .sheet(isPresented: $showAssistant) {
              AIChatView().environmentObject(store)
                  .museColorScheme(appearance: appearance)
          }
          .task {
              // 开场期间不启动唤醒监听（麦克风/识别引擎很重），
              // 开场结束后再启动，冷启动更轻。正常由视频播完/
              // 失败回调 dismissSplash；这里只是兜底，防任何
              // 情况下卡在开场（真机曾黑屏只能点一下进入）。
              // 兜底必须比开场视频（约 11.2 秒）长，
              // 不能在光还没飞完时截断开场、硬切主界面。
              try? await Task.sleep(for: .seconds(
                  SplashTransitionPolicy.fallbackSeconds))
              dismissSplash()
          }
        }
    }
}


/// Custom glass bottom bar. 图标不超过 5 个时一排均分直达；
/// 超过 5 个时前 4 个直达，第 5 格固定「更多」，其余图标
/// 收进「更多」面板里点选（真机反馈，取代左右拖动露出）。
struct GlassTabBar: View {
    let tabs: [AppTab]
    @Binding var selection: AppTab
    @State private var breathe = false
    @State private var spin = false
    /// 选中水滴滑动命名空间 + 当前按住的格（压扁回弹）。
    @Namespace private var dropletNS
    @State private var pressedTab: AppTab?
    /// 「更多」面板是否打开。
    @State private var showMore = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var primaryTabs: [AppTab] {
        BottomTabBarLayout.primaryTabs(tabs)
    }

    private var overflowTabs: [AppTab] {
        BottomTabBarLayout.overflowTabs(tabs)
    }

    private var hasMore: Bool { !overflowTabs.isEmpty }

    /// 当前页收在「更多」里时，「更多」格亮选中水滴。
    private var selectionInMore: Bool {
        BottomTabBarLayout.isSelectionInMore(selection, tabs: tabs)
    }

    var body: some View {
        HStack(alignment: .center, spacing: 0) {
            ForEach(primaryTabs) { tab in
                tabButton(tab)
            }
            if hasMore {
                moreButton
            }
        }
        // 点哪格水滴滑到哪格：弹簧带一点过冲，途中拉长，
        // 落位回弹；图标文字同时变蓝。减少动态效果时直切。
        .animation(reduceMotion ? nil
                   : .spring(response: 0.42, dampingFraction: 0.68),
                   value: selection)
        .padding(.horizontal, 6)
        .padding(.top, 4)
        .padding(.bottom, 4)
        .clipShape(RoundedRectangle(cornerRadius: 28,
                                    style: .continuous))
        // 液态玻璃底栏：strong 档底色更实，标签清楚可读，
        // 边缘聚光+通透层次跟 iOS 26/27 系统底栏一致。
        .liquidGlass(cornerRadius: 28, interactive: true, strong: true)
        .padding(.horizontal, 14)
        .padding(.bottom, 4)
        // tvOS：底栏是一个焦点区，遥控下键稳定落到这里。
        #if os(tvOS)
        .focusSection()
        #endif
        // 不再跑呼吸/旋转的无限动画：整条底栏持续重绘会拖慢
        // 点按响应（真机反馈）；助手头像视频本身会动，够了。
        .onAppear {
            breathe = true
            spin = false
        }
        // 图标减到 5 个以内时「更多」消失，面板别悬着。
        .onChange(of: tabs) { _, _ in
            if !hasMore { showMore = false }
        }
        .sheet(isPresented: $showMore) {
            BottomMoreTabsView(tabs: overflowTabs,
                               selection: $selection)
        }
    }

    /// 第 5 格「更多」：点开面板选收起来的图标。
    private var moreButton: some View {
        Button {
            showMore = true
        } label: {
            TabBarItem(tab: overflowTabs.first ?? .now,
                       selected: selectionInMore,
                       droplet: dropletNS,
                       iconOverride: "ellipsis",
                       titleOverride: "更多")
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("更多")
        .accessibilityHint("打开其余底栏图标")
    }

    @ViewBuilder
    private func tabButton(_ tab: AppTab) -> some View {
        if tab == .assistant {
            assistantButton
        } else {
            Button {
                selection = tab
            } label: {
                TabBarItem(tab: tab, selected: selection == tab,
                           droplet: dropletNS,
                           pressed: pressedTab == tab)
                    .contentShape(Rectangle())
            }
            // 底栏要跟手：手指按下立刻切页（不等抬起），
            // 水滴同时滑过来，不等动画播完才切。
            .buttonStyle(.plain)
            .pressToSelect {
                if selection != tab { selection = tab }
            }
            .dropletPress(tab, pressed: $pressedTab)
        }
    }

    private var assistantButton: some View {
        Button {
            selection = .assistant
        } label: {
            AssistantTabLabel(selected: selection == .assistant,
                              breathe: breathe, spin: spin,
                              droplet: dropletNS,
                              pressed: pressedTab == .assistant)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pressToSelect {
            if selection != .assistant { selection = .assistant }
        }
        .dropletPress(.assistant, pressed: $pressedTab)
    }
}

/// 「更多」面板：收起来的底栏图标网格点选，选中带对勾，
/// 点哪项切哪页并收起面板。
struct BottomMoreTabsView: View {
    let tabs: [AppTab]
    @Binding var selection: AppTab
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AppearanceCustom.iconColorsKey)
    private var iconColorOverrides = ""

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: 84), spacing: 12)]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("更多")
                .font(.title3.weight(.bold))
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(tabs) { tab in
                    moreItem(tab)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity,
               alignment: .topLeading)
        .background(Theme.background.ignoresSafeArea())
        #if os(iOS)
        .presentationDetents([.height(sheetHeight)])
        .presentationDragIndicator(.visible)
        #endif
    }

    /// 面板高度随行数走：3 列一排，收几个露几排，
    /// 不撑满半屏。
    private var sheetHeight: CGFloat {
        let rows = max(1, Int(ceil(Double(tabs.count) / 3.0)))
        return CGFloat(92 + rows * 96)
    }

    private func moreItem(_ tab: AppTab) -> some View {
        let selected = selection == tab
        let customColor = AppearanceCustom.iconColor(
            slot: "tab.\(tab.rawValue)",
            overridesRaw: iconColorOverrides,
            isLight: Theme.isLight)
        return Button {
            selection = tab
            dismiss()
        } label: {
            VStack(spacing: 6) {
                StyledIcon(base: tab.icon,
                           color: selected
                               ? (customColor ?? .blue)
                               : customColor
                                   ?? Color.primary.opacity(0.92),
                           size: 24)
                    .frame(height: 30)
                Text(tab.title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .foregroundStyle(selected
                        ? (customColor ?? .blue)
                        : Color.primary.opacity(0.92))
            }
            .frame(maxWidth: .infinity)
            .frame(height: 84)
            .background {
                RoundedRectangle(cornerRadius: 18,
                                 style: .continuous)
                    .fill(selected
                          ? Color.blue.opacity(
                              Theme.isLight ? 0.14 : 0.24)
                          : Color.primary.opacity(0.06))
                    .overlay {
                        RoundedRectangle(cornerRadius: 18,
                                         style: .continuous)
                            .strokeBorder(selected
                                ? Color.blue.opacity(0.45)
                                : Color.primary.opacity(0.10),
                                lineWidth: 1)
                    }
            }
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.blue)
                        .padding(6)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 18,
                                           style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}


/// 按下即触发（不等手指抬起）：底栏切页用，消除 Button
/// 松手才响应的那一下延迟感。tvOS 遥控选择仍走 Button 本身。
private struct PressToSelect: ViewModifier {
    let action: () -> Void

    func body(content: Content) -> some View {
        #if os(tvOS)
        content
        #else
        content.simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in action() })
        #endif
    }
}

extension View {
    func pressToSelect(_ action: @escaping () -> Void) -> some View {
        modifier(PressToSelect(action: action))
    }

    /// 底栏水滴按压：按住压扁、松手回弹。只记按压状态，
    /// 切页仍由 pressToSelect 按下即切，不拖慢响应。
    func dropletPress(_ tab: AppTab,
                      pressed: Binding<AppTab?>) -> some View {
        modifier(DropletPress(tab: tab, pressedTab: pressed))
    }
}

private struct DropletPress: ViewModifier {
    let tab: AppTab
    @Binding var pressedTab: AppTab?

    func body(content: Content) -> some View {
        #if os(tvOS)
        content
        #else
        content.simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    if pressedTab != tab {
                        withAnimation(.spring(response: 0.25,
                                              dampingFraction: 0.7)) {
                            pressedTab = tab
                        }
                    }
                }
                .onEnded { _ in
                    withAnimation(.spring(response: 0.38,
                                          dampingFraction: 0.5)) {
                        if pressedTab == tab { pressedTab = nil }
                    }
                })
        #endif
    }
}


extension View {
    /// 全窗口明暗：preferredColorScheme 管窗口/导航栏等
    /// 系统 chrome，environment 管子树 Color.primary/材质/
    /// 玻璃，两边一起给才不会黑底配黑字。auto 不覆盖，
    /// 跟随系统；tvOS 恒深色影院。
    @ViewBuilder
    func museColorScheme(appearance: String) -> some View {
        #if os(tvOS)
        self.preferredColorScheme(.dark)
            .environment(\.colorScheme, .dark)
        #else
        switch appearance {
        case "dark":
            self.preferredColorScheme(.dark)
                .environment(\.colorScheme, .dark)
        case "auto":
            self.preferredColorScheme(nil)
        case "light":
            self.preferredColorScheme(.light)
                .environment(\.colorScheme, .light)
        default:
            self.preferredColorScheme(.dark)
                .environment(\.colorScheme, .dark)
        }
        #endif
    }
}
