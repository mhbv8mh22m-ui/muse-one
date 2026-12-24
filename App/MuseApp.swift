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
    @State private var selection: AppTab = .now
    /// 只实例化打开过的页签：冷启动不再把搜索/发现/网盘/
    /// 助手等全部页面（及其网络任务）一口气建出来。
    @State private var visitedTabs: Set<AppTab> = [.now]
    @State private var showSplash = true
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
    /// iPad 导航形态（与 PadSidebar/PadTopBar 同键）：
    /// 置顶 = 左侧栏，简化 = 整栏移到顶部做顶栏。
    @AppStorage(PadLayout.pinnedKey) private var padSidebarPinned = true

    /// 是否用 iPad 大屏外壳（左栏/顶栏 + 内容硬让位）；播放全屏时撤掉。
    private var usePadShell: Bool {
        !playerActive && PadLayout.useShell(
            isPad: PadLayout.isPad, width: windowWidth)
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
        // 防上次异常退出残留「播放中」标记把底栏藏没了。
        UserDefaults.standard.set(false, forKey: "musePlayerActive")
        // 音频会话推迟到真正播放时激活（PlayerView.start），
        // 冷启动少一步系统调用，也不抢占其他 App 的音频。
    }

    /// Extra bottom inset so scrollable content / the assistant
    /// input can clear the floating glass bar (taller now that
    /// tab labels are a size larger) instead of hiding under it.
    private var bottomBarClearance: CGFloat {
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
        withAnimation(.easeOut(duration: 0.5)) { showSplash = false }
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
            // 左栏与内容硬让位：给 TabView 本身加 padding
            // 缩小它的框，左栏只待在左侧沟槽，永不压住
            // 后面的界面（真机反馈左栏遮住设置副页左边
            // 文字；safeAreaPadding 管不住导航栈里推入的
            // List）。简化后的纯文字玻璃顶栏则浮在海报
            // 上方（清透不压海报色），内容不留沟槽。
            // 点「简化为顶栏」整栏拉到上面，点顶栏左端
            // 侧栏图标再拉回左边。
            .padding(.leading, usePadShell
                     ? PadLayout.contentLeadingInset(
                        pinned: padSidebarPinned) : 0)
            .padding(.top, usePadShell
                     ? PadLayout.contentTopInset(
                        pinned: padSidebarPinned) : 0)
            .animation(.spring(response: 0.42, dampingFraction: 0.82),
                       value: padSidebarPinned)
            .animation(.spring(response: 0.42, dampingFraction: 0.82),
                       value: usePadShell)
            .overlay(alignment: .leading) {
                if usePadShell && padSidebarPinned {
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
                if usePadShell && !padSidebarPinned {
                    PadTopBar(tabs: tabs, selection: $selection) {
                        if AIConnection.assistantEnabled {
                            showAssistant = true
                        }
                    }
                    .transition(.move(edge: .top)
                        .combined(with: .opacity))
                }
            }
            .background {
                GeometryReader { geo in
                    Color.clear
                        .onAppear { windowWidth = geo.size.width }
                        .onChange(of: geo.size.width) { _, w in
                            windowWidth = w
                        }
                }
            }
            .overlay(alignment: .bottom) {
              Group {
                if !KeyboardBarPolicy.shouldShowBottomBar(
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
                    .transition(.opacity)
                    .zIndex(10)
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
              try? await Task.sleep(for: .seconds(11))
              dismissSplash()
          }
        }
    }
}


/// 底栏布局规则（纯逻辑，单测覆盖）：一屏最多露 5 个图标，
/// 超过 5 个的先藏在侧边，左右来回拖动才出现。
enum BottomTabBarLayout {
    static let visibleCount = 5

    static func isScrollable(tabCount: Int) -> Bool {
        tabCount > visibleCount
    }

    /// 选中项不在当前露出的 5 个里时，第一个露出图标应挪到哪：
    /// 选中在左边就把它挪到最左，在右边就让它落在最右一格；
    /// 已露出则原地不动（点可见图标不跳位）。
    static func firstIndexToReveal(selectedIndex: Int,
                                   currentFirstIndex: Int,
                                   tabCount: Int) -> Int {
        guard isScrollable(tabCount: tabCount) else { return 0 }
        let maxFirst = tabCount - visibleCount
        let first = min(max(currentFirstIndex, 0), maxFirst)
        if selectedIndex < first { return max(selectedIndex, 0) }
        if selectedIndex >= first + visibleCount {
            return min(selectedIndex - visibleCount + 1, maxFirst)
        }
        return first
    }
}

/// Custom glass bottom bar. 图标不超过 5 个时一排均分；
/// 超过 5 个时只露 5 个，其余藏在侧边，左右拖动底栏
/// 来回滑才出现（边缘渐隐 + 小箭头提示那边还有）。
struct GlassTabBar: View {
    let tabs: [AppTab]
    @Binding var selection: AppTab
    @State private var breathe = false
    @State private var spin = false
    /// 选中水滴滑动命名空间 + 当前按住的格（压扁回弹）。
    @Namespace private var dropletNS
    @State private var pressedTab: AppTab?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 当前露出的第一个图标（拖动时随滚动更新）。
    @State private var firstVisible: AppTab?

    private var scrollable: Bool {
        BottomTabBarLayout.isScrollable(tabCount: tabs.count)
    }

    private var firstIndex: Int {
        guard let firstVisible,
              let index = tabs.firstIndex(of: firstVisible)
        else { return 0 }
        return index
    }

    private var canDragBack: Bool { scrollable && firstIndex > 0 }
    private var canDragForward: Bool {
        scrollable
            && firstIndex + BottomTabBarLayout.visibleCount < tabs.count
    }

    var body: some View {
        Group {
            if scrollable {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .center, spacing: 0) {
                        ForEach(tabs) { tab in
                            tabButton(tab)
                                // 每格正好占可见宽的 1/5：
                                // 第 6 个起完整藏在侧边，拖动才露。
                                .containerRelativeFrame(
                                    .horizontal,
                                    count: BottomTabBarLayout.visibleCount,
                                    spacing: 0)
                                .id(tab)
                        }
                    }
                    .scrollTargetLayout()
                }
                // 拖动按图标格吸附，松手不会停在半个图标上。
                .scrollTargetBehavior(.viewAligned)
                .scrollPosition(id: $firstVisible, anchor: .leading)
                .scrollBounceBehavior(.basedOnSize)
            } else {
                HStack(alignment: .center, spacing: 0) {
                    ForEach(tabs) { tab in
                        tabButton(tab)
                    }
                }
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
        .overlay {
            // 哪边还藏着图标，哪边边缘渐隐 + 小箭头；
            // 拖到头那边的提示自动消失。不挡点按/拖动。
            if scrollable {
                HStack(spacing: 0) {
                    if canDragBack { edgeHint(forward: false) }
                    Spacer(minLength: 0)
                    if canDragForward { edgeHint(forward: true) }
                }
                .allowsHitTesting(false)
                .animation(.easeInOut(duration: 0.2),
                           value: firstVisible)
            }
        }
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
            revealSelection(animated: false)
        }
        .onChange(of: selection) { _, _ in
            revealSelection(animated: true)
        }
        .onChange(of: tabs) { _, _ in
            revealSelection(animated: false)
        }
    }

    /// 选中项被藏在侧边时（比如从别处切过去），
    /// 把底栏滑到能看见它；已露出则不动。
    private func revealSelection(animated: Bool) {
        guard scrollable,
              let selectedIndex = tabs.firstIndex(of: selection)
        else { return }
        let target = BottomTabBarLayout.firstIndexToReveal(
            selectedIndex: selectedIndex,
            currentFirstIndex: firstIndex,
            tabCount: tabs.count)
        guard target != firstIndex || firstVisible == nil else { return }
        if animated {
            withAnimation(.spring(response: 0.35,
                                  dampingFraction: 0.85)) {
                firstVisible = tabs[target]
            }
        } else {
            firstVisible = tabs[target]
        }
    }

    private func edgeHint(forward: Bool) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(LinearGradient(
                    colors: forward
                        ? [.clear,
                           Theme.backgroundEdge
                               .opacity(0.55)]
                        : [Theme.backgroundEdge
                               .opacity(0.55),
                           .clear],
                    startPoint: .leading, endPoint: .trailing))
            Image(systemName: forward ? "chevron.right" : "chevron.left")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(Color.primary.opacity(0.45))
                .offset(x: forward ? 4 : -4)
        }
        .frame(width: 22)
        .frame(maxHeight: .infinity)
        .transition(.opacity)
    }

    @ViewBuilder
    private func tabButton(_ tab: AppTab) -> some View {
        if tab == .assistant {
            assistantButton
        } else if scrollable {
            // 可拖动时不用按下即切：手指一落就切页的话，
            // 想拖底栏看藏起来的图标会先误切到按住的那个。
            // 走普通 Button，点按松手才切，拖动只滚动不切页。
            Button {
                selection = tab
            } label: {
                TabBarItem(tab: tab, selected: selection == tab,
                           droplet: dropletNS,
                           pressed: pressedTab == tab)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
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
        Group {
            if scrollable {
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
            } else {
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
