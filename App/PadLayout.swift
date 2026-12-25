import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - iPad 大屏布局（原创）
//
// 参考视频里舒服的点不在某个具体界面，而在节奏：左侧一条
// 安静的导航轨、内容区留足呼吸、海报成墙、设置收成居中
// 一列。这里用 Muse One 自己的语言重做：深海氛围底 +
// 浮动液态玻璃侧栏 + 会动的 Muse 本人做品牌位，选中态
// 沿用水滴蓝。手机布局完全不变（宽度不够时自动回到底栏）。

enum PadLayout {
    /// 侧栏展开宽度（图标+文字横排，不挤）。
    static let sidebarWidth: CGFloat = MuseDesign.sidebarWidth
    /// 简化后整栏移到顶部：居中悬浮的纯文字玻璃胶囊
    /// （真机反馈：不要图标只要字体，像参考图那样浮在
    /// 海报上、玻璃透出背景颜色、不压海报色），高度 44（再缩小一圈）。
    static let topBarHeight: CGFloat = MuseDesign.topBarHeight
    /// 顶栏字体：和发现页挂件（自定义/数据源胶囊、右上
    /// 图标胶囊）同一套系统字——15pt 半粗、选中加粗。
    /// 隶变体笔画细，压在亮海报上看不见（真机反馈），
    /// 撤掉，顶栏和挂件统一。
    static let topBarFontSize: CGFloat = MuseDesign.topBarFontSize
    /// 侧栏浮动边距与圆角：整块玻璃面板四边离屏边
    /// 留一圈，浮在背景上（参考图效果），不是贴边分区。
    static let sidebarMargin: CGFloat = MuseDesign.sidebarMargin
    static let sidebarCornerRadius: CGFloat = MuseDesign.sidebarCornerRadius
    /// 内容安全区左让位 = 14 边距 + 152 侧栏 + 10 呼吸。
    /// 内容本身全宽铺到侧栏底下（背景/氛围色连成一幅，
    /// 玻璃折射的是后面的画面），只靠安全区让文字和
    /// 列表避开侧栏，不再把 TabView 框硬挤出一条沟槽。
    static let contentLeadingInset: CGFloat = MuseDesign.contentLeadingInset
    /// 简化：纯文字玻璃胶囊直接浮在内容（海报）上方，
    /// 内容不留沟槽——玻璃是清透的，背景海报颜色原样
    /// 透出来，不被栏压暗/染色（真机反馈按参考图做）。
    static let contentTopInset: CGFloat = 0
    /// 侧栏是否固定展开（置顶）与置顶页签的存储键。
    /// 置顶 = 左侧栏；简化（取消置顶）= 整栏移到顶部。
    static let pinnedKey = "padSidebarPinned"
    static let pinnedTabsKey = "padSidebarPinnedTabs"

    static func contentLeadingInset(pinned: Bool) -> CGFloat {
        pinned ? contentLeadingInset : 0
    }

    static func contentTopInset(pinned: Bool) -> CGFloat {
        pinned ? 0 : contentTopInset
    }
    /// 窗口窄于这个宽度（分屏小窗）回手机底栏，不硬塞侧栏。
    static let minShellWidth: CGFloat = 700

    static var isPad: Bool {
        #if os(iOS)
        return UIDevice.current.userInterfaceIdiom == .pad
        #elseif os(macOS)
        return true
        #else
        return false
        #endif
    }

    /// 当前窗口是否用大屏外壳（纯逻辑，单测覆盖）。
    static func useShell(isPad: Bool, width: CGFloat) -> Bool {
        isPad && width >= minShellWidth
    }

    /// iPad 竖屏窗口（高大于宽）。竖屏时侧栏占掉
    /// 172pt 后内容只剩约 648pt，卡片按横屏尺寸排
    /// 会被截断、比例不对（真机反馈）。
    static func isPortraitWindow(width: CGFloat,
                                 height: CGFloat) -> Bool {
        height > width
    }

    /// 实际导航形态：竖屏一律顶栏（整栏拉到上面，
    /// 内容占满全宽），不改用户存的置顶选择；转回
    /// 横屏自动恢复他选的侧栏/顶栏。纯逻辑，单测覆盖。
    static func effectivePinned(pinned: Bool, width: CGFloat,
                                height: CGFloat) -> Bool {
        pinned && !isPortraitWindow(width: width, height: height)
    }

    /// 发现页列数：手机的档位（2/3/4 列）到大屏各加两列，
    /// 卡片大小调节照常缩放，上限 7 列不碎。
    static func discoverColumns(base: Int, cardScale: Double,
                                isPad: Bool) -> Int {
        let effectiveBase = isPad ? base + 2 : base
        return min(7, max(1, Int(
            (Double(effectiveBase) / cardScale).rounded())))
    }
}

/// 侧栏页签顺序：长按置顶的页签排最前（按置顶先后，
/// 后置顶的更靠前），其余保持原顺序；设置永远钉在底部，
/// 不参与置顶。纯逻辑，单测覆盖。
enum PadSidebarOrder {
    static func pinnedTabs(raw: String) -> [AppTab] {
        var seen = Set<AppTab>()
        return raw.split(separator: ",")
            .compactMap { AppTab(rawValue: String($0)) }
            .filter { $0 != .settings && seen.insert($0).inserted }
    }

    static func ordered(_ tabs: [AppTab], pinnedRaw: String) -> [AppTab] {
        let main = tabs.filter { $0 != .settings }
        let pinned = pinnedTabs(raw: pinnedRaw).filter { main.contains($0) }
        return pinned + main.filter { !pinned.contains($0) }
    }

    static func toggling(_ tab: AppTab, pinnedRaw: String) -> String {
        var pinned = pinnedTabs(raw: pinnedRaw)
        if let index = pinned.firstIndex(of: tab) {
            pinned.remove(at: index)
        } else if tab != .settings {
            pinned.insert(tab, at: 0)
        }
        return pinned.map(\.rawValue).joined(separator: ",")
    }
}

/// 大屏氛围底：主题底色上漫三团很淡的深海色光，侧栏玻璃
/// 压上去有东西可折射；浓度低，不抢海报、不伤可读。
struct PadAmbientBackground: View {
    var body: some View {
        ZStack {
            Theme.background
            // 静态氛围光：动态光团 20fps 大模糊重绘是
            // 滚动停顿与切页重影的帮凶，撤掉；静态
            // 两团柔光足够玻璃折射，画面安静。
            Circle()
                .fill(Color(red: 0.15, green: 0.35, blue: 0.55)
                    .opacity(Theme.isLight ? 0.10 : 0.20))
                .frame(width: 520, height: 520)
                .blur(radius: 120)
                .offset(x: -320, y: -260)
            Circle()
                .fill(Color(red: 0.45, green: 0.25, blue: 0.45)
                    .opacity(Theme.isLight ? 0.07 : 0.14))
                .frame(width: 460, height: 460)
                .blur(radius: 120)
                .offset(x: 420, y: 300)
        }
        .ignoresSafeArea()
    }
}

/// 左侧浮动玻璃导航轨：顶部 Muse 本人（会动，点开助手），
/// 中间页签竖排，设置钉在底部。选中水滴蓝胶囊滑移。
struct PadSidebar: View {
    @EnvironmentObject private var store: Store
    let tabs: [AppTab]
    @Binding var selection: AppTab
    var onAssistant: () -> Void
    @Namespace private var droplet
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AppearanceCustom.iconColorsKey)
    private var iconColorOverrides = ""
    /// 置顶 = 左侧栏展开；点简化 = 整栏移到顶部做顶栏。
    @AppStorage(PadLayout.pinnedKey) private var pinned = true
    @AppStorage(PadLayout.pinnedTabsKey) private var pinnedTabsRaw = ""

    private var mainTabs: [AppTab] {
        PadSidebarOrder.ordered(tabs, pinnedRaw: pinnedTabsRaw)
    }
    private var hasSettings: Bool { tabs.contains(.settings) }

    // 参考式分组侧栏：搜索/添加资源库在上，
    // 「发现」组、「追剧」组带真实计数，设置钉底。
    // 页签不在可用列表时整行不出现，不造假入口。
    private var discoverTabs: [AppTab] {
        [.discover, .live, .library, .drive, .local]
            .filter { tabs.contains($0) }
    }
    private var watchingTabs: [AppTab] {
        [.now, .favorites, .sources]
            .filter { tabs.contains($0) }
    }
    private func count(for tab: AppTab) -> Int? {
        switch tab {
        case .now:
            let n = Set(store.history.map(\.item.title)).count
            return n > 0 ? n : nil
        case .favorites:
            return store.favorites.isEmpty ? nil : store.favorites.count
        case .sources:
            return store.subscriptions.isEmpty
                ? nil : store.subscriptions.count
        default:
            return nil
        }
    }
    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 14)
            .padding(.top, 14)
            .padding(.bottom, 4)
    }
    private var divider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.10))
            .frame(height: 1)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            brand
                .padding(.bottom, 6)
            pinToggle
                .padding(.bottom, 6)
            if tabs.contains(.search) {
                row(.search)
            }
            if tabs.contains(.sources) {
                row(.sources, titleOverride: "添加资源库")
            }
            divider
            if !discoverTabs.isEmpty {
                sectionHeader("发现")
                ForEach(discoverTabs) { tab in
                    row(tab)
                }
            }
            if !watchingTabs.isEmpty {
                sectionHeader("追剧")
                ForEach(watchingTabs) { tab in
                    row(tab, count: count(for: tab))
                }
            }
            Spacer(minLength: 12)
            if hasSettings {
                row(.settings)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 18)
        .animation(reduceMotion ? nil
                   : .spring(response: 0.42, dampingFraction: 0.72),
                   value: selection)
        .frame(width: PadLayout.sidebarWidth)
        .animation(reduceMotion ? nil
                   : .spring(response: 0.42, dampingFraction: 0.78),
                   value: pinned)
        .frame(maxHeight: .infinity)
        // 液态玻璃浮动面板：清透折射后面的背景，
        // 镜面收边 + 投影让它浮起来，不像一块分区。
        .liquidGlass(cornerRadius: PadLayout.sidebarCornerRadius,
                     strong: true, shell: true)
        .sidebarGlassRim(onDark: !Theme.isLight)
        .padding(.leading, PadLayout.sidebarMargin)
        .padding(.vertical, PadLayout.sidebarMargin)
    }

    private var brand: some View {
        Button(action: onAssistant) {
            HStack(spacing: 9) {
                AvatarVideoView()
                    .frame(width: 40, height: 40)
                    .clipShape(Circle())
                    .overlay {
                        Circle().strokeBorder(
                            Color.primary.opacity(0.14), lineWidth: 1)
                    }
                if pinned {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Muse One")
                        .font(.system(size: 16, weight: .bold,
                                      design: .rounded))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text("光影之间")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, pinned ? 6 : 0)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("打开 Muse 助手")
    }

    /// 简化开关：点按把整栏拉到上面做顶栏。
    private var pinToggle: some View {
        Button {
            withAnimation(reduceMotion ? nil
                          : .spring(response: 0.42,
                                    dampingFraction: 0.78)) {
                pinned.toggle()
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: pinned ? "pin.fill" : "pin")
                    .font(.system(size: 13, weight: .semibold))
                if pinned {
                    Text("简化为顶栏")
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                }
            }
            .foregroundStyle(pinned ? Color.blue : Color.secondary)
            .padding(.horizontal, pinned ? 12 : 0)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity)
            .background {
                Capsule().fill(Color.primary.opacity(0.06))
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("简化导航，把整栏移到顶部")
    }

    private func row(_ tab: AppTab, titleOverride: String? = nil,
                     count: Int? = nil) -> some View {
        let selected = selection == tab
        let custom = AppearanceCustom.iconColor(
            slot: "tab.\(tab.rawValue)",
            overridesRaw: iconColorOverrides,
            isLight: Theme.isLight)
        let tint = selected ? (custom ?? .blue) : (custom ?? .primary)
        return Button {
            // 裸设 selection：withAnimation 包住会把
            // TabView 页面切换一起动画化，新旧两页
            // 交叉淡入就是切页重影。水滴滑动靠容器
            // .animation(value: selection) 限定在栏内。
            selection = tab
        } label: {
            HStack(spacing: 11) {
                StyledIcon(base: tab.icon, color: tint,
                           size: MuseDesign.sidebarIconSize)
                    .frame(width: 26)
                    .symbolEffect(.bounce, value: selected)
                if pinned {
                    Text(titleOverride ?? tab.title)
                        .font(.system(size: MuseDesign.sidebarFontSize,
                                      weight: selected ? .bold : .semibold))
                        .foregroundStyle(selected ? tint : .primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    if PadSidebarOrder.pinnedTabs(raw: pinnedTabsRaw)
                        .contains(tab) {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Color.blue.opacity(0.8))
                    }
                    Spacer(minLength: 0)
                    if let count {
                        Text("\(count)")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, pinned ? 12 : 0)
            .frame(height: MuseDesign.sidebarRowHeight)
            .frame(maxWidth: .infinity)
            .background {
                if selected {
                    TabDropletPill()
                        .matchedGeometryEffect(id: "padDroplet",
                                               in: droplet)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if tab != .settings {
                let isPinned = PadSidebarOrder
                    .pinnedTabs(raw: pinnedTabsRaw).contains(tab)
                Button {
                    withAnimation(reduceMotion ? nil
                                  : .spring(response: 0.42,
                                            dampingFraction: 0.78)) {
                        pinnedTabsRaw = PadSidebarOrder.toggling(
                            tab, pinnedRaw: pinnedTabsRaw)
                    }
                } label: {
                    Label(isPinned ? "取消置顶" : "置顶到侧栏顶部",
                          systemImage: isPinned ? "pin.slash" : "pin")
                }
            }
        }
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}

/// 简化形态：整栏拉到上面，变成居中悬浮的纯文字玻璃胶囊。
/// 真机反馈按参考图：不要图标只要字体，左端一颗侧栏图标
/// （点它整栏拉回左边），选中项红字 + 水滴胶囊；玻璃清透，
/// 浮在海报上不压背景颜色。字色跟外观走：深色白字、
/// 浅色黑字（真机反馈：浅色下白字压在白底上看不清）。
struct PadTopBar: View {
    let tabs: [AppTab]
    @Binding var selection: AppTab
    var onAssistant: () -> Void
    /// 竖屏自动顶栏时不能展开侧栏（展开要等转横屏），
    /// 左端侧栏图标先藏起来，免得点了没反应。
    var canExpand: Bool = true
    @Namespace private var droplet
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(PadLayout.pinnedKey) private var pinned = true
    @AppStorage(PadLayout.pinnedTabsKey) private var pinnedTabsRaw = ""
    /// 外观切换时重绘顶栏字色（Theme.isLight 读存储，
    /// 本身不触发刷新，靠这个绑定跟上）。
    @AppStorage(AppearanceCustom.appearanceKey)
    private var appearanceRaw = AppearanceCustom.defaultAppearance
    private var isLight: Bool {
        switch appearanceRaw {
        case "light": return true
        case "dark": return false
        default: return Theme.isLight
        }
    }
    /// 未选字/图标色：浅色黑、深色白。
    private var idleColor: Color {
        isLight ? Color.black.opacity(0.85)
                : Color.white.opacity(0.92)
    }
    private var selectedColor: Color {
        isLight ? Color(red: 0.85, green: 0.12, blue: 0.18)
                : Color(red: 1.0, green: 0.27, blue: 0.34)
    }
    private var textShadow: Color {
        isLight ? Color.white.opacity(0.35)
                : Color.black.opacity(0.28)
    }
    private var mainTabs: [AppTab] {
        PadSidebarOrder.ordered(tabs, pinnedRaw: pinnedTabsRaw)
    }
    private var hasSettings: Bool { tabs.contains(.settings) }

    var body: some View {
        HStack(spacing: 2) {
            if canExpand {
                expandButton
            }
            ForEach(mainTabs) { tab in
                pill(tab)
            }
            if hasSettings {
                pill(.settings)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .frame(height: PadLayout.topBarHeight)
        .animation(reduceMotion ? nil
                   : .spring(response: 0.42, dampingFraction: 0.72),
                   value: selection)
        // 整排按理想宽展开，胶囊跟着变宽，不压缩文字。
        .fixedSize(horizontal: true, vertical: false)
        // 和发现页「自定义」胶囊同一套透明玻璃
        // （真机反馈：顶栏要做到和自定义栏一样的
        // 透明有质感）：走系统清透玻璃，真折射 +
        // 边缘聚光 + 按压液态形变，海报颜色透出来
        // 不发灰。之前顶栏走 softEdge 自绘磨砂档，
        // 绕开了系统玻璃，所以比自定义栏灰、没质感。
        .liquidGlassCapsule(onDark: !isLight, shell: true)
        // 顶栏玻璃收边：上沿高光 + 下沿折射 + 投影，
        // 浮在亮海报上边缘也清楚，不压海报颜色。
        .topBarGlassRim(onDark: !isLight)
        // 玻璃明暗跟外观走：深色按深色渲染压海报，
        // 浅色按浅色渲染配黑字，不再白字压白底。
        .environment(\.colorScheme, isLight ? .light : .dark)
        .padding(.top, 0)
    }

    /// 回到左侧栏（与侧栏里「简化为顶栏」互为开关），
    /// 参考图左端那颗侧栏图标。
    private var expandButton: some View {
        Button {
            withAnimation(reduceMotion ? nil
                          : .spring(response: 0.42,
                                    dampingFraction: 0.78)) {
                pinned = true
            }
        } label: {
            Image(systemName: "sidebar.left")
                .font(.system(size: MuseDesign.sidebarFontSize, weight: .semibold))
                .foregroundStyle(idleColor)
                .shadow(color: textShadow, radius: 3, y: 1)
                .frame(width: 36, height: 36)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("展开为左侧栏")
    }

    private func pill(_ tab: AppTab) -> some View {
        let selected = selection == tab
        return Button {
            // 裸设 selection：withAnimation 包住会把
            // TabView 页面切换一起动画化，新旧两页
            // 交叉淡入就是切页重影。水滴滑动靠容器
            // .animation(value: selection) 限定在栏内。
            selection = tab
        } label: {
            // 纯文字，不要图标；选中红字，未选深色白字/
            // 浅色黑字，轻阴影保海报上也看得清。
            Text(tab.title)
                // 和挂件同一套系统字：半粗、选中加粗+红字，
                // 亮海报上也看得清。
                .font(.system(size: PadLayout.topBarFontSize,
                              weight: selected ? .bold : .semibold))
                .foregroundStyle(selected ? selectedColor
                                          : idleColor)
                .shadow(color: textShadow, radius: 3, y: 1)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 12)
                .frame(height: MuseDesign.topBarPillHeight)
                .background {
                    if selected {
                        // 选中水滴：玻璃小胶囊，上亮下透，
                        // 红字压在上面亮海报也看得清。
                        Capsule()
                            .fill(LinearGradient(
                                colors: isLight
                                    ? [Color.black.opacity(0.10),
                                       Color.black.opacity(0.05)]
                                    : [Color.white.opacity(0.30),
                                       Color.white.opacity(0.13)],
                                startPoint: .top,
                                endPoint: .bottom))
                            .overlay {
                                Capsule().strokeBorder(
                                    LinearGradient(
                                        colors: [
                                            .white.opacity(
                                                isLight ? 0.5 : 0.75),
                                            .white.opacity(0.15),
                                        ],
                                        startPoint: .top,
                                        endPoint: .bottom),
                                    lineWidth: 0.9)
                            }
                            .shadow(color: .black.opacity(0.22),
                                    radius: 6, y: 2)
                            .matchedGeometryEffect(
                                id: "padTopDroplet", in: droplet)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if tab != .settings {
                let isPinned = PadSidebarOrder
                    .pinnedTabs(raw: pinnedTabsRaw).contains(tab)
                Button {
                    withAnimation(reduceMotion ? nil
                                  : .spring(response: 0.42,
                                            dampingFraction: 0.78)) {
                        pinnedTabsRaw = PadSidebarOrder.toggling(
                            tab, pinnedRaw: pinnedTabsRaw)
                    }
                } label: {
                    Label(isPinned ? "取消置顶" : "置顶到导航前面",
                          systemImage: isPinned ? "pin.slash" : "pin")
                }
            }
        }
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}

