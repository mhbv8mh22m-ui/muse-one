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
    static let sidebarWidth: CGFloat = 152
    /// 简化侧栏宽度：只剩图标轨，给海报墙多让出空间。
    static let compactSidebarWidth: CGFloat = 76
    /// 内容区给侧栏让出的左距（侧栏宽 + 两侧呼吸）。
    static let contentLeadingInset: CGFloat = 172
    static let compactContentLeadingInset: CGFloat = 96
    /// 侧栏是否固定展开（置顶）与置顶页签的存储键。
    static let pinnedKey = "padSidebarPinned"
    static let pinnedTabsKey = "padSidebarPinnedTabs"

    static func sidebarWidth(pinned: Bool) -> CGFloat {
        pinned ? sidebarWidth : compactSidebarWidth
    }

    static func contentLeadingInset(pinned: Bool) -> CGFloat {
        pinned ? contentLeadingInset : compactContentLeadingInset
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
            // 动态背景：深海光团缓慢漂移呼吸，侧栏玻璃
            // 折射的是活的光，不是死图。
            DynamicAmbientBlobs()
        }
        .ignoresSafeArea()
    }
}

/// 左侧浮动玻璃导航轨：顶部 Muse 本人（会动，点开助手），
/// 中间页签竖排，设置钉在底部。选中水滴蓝胶囊滑移。
struct PadSidebar: View {
    let tabs: [AppTab]
    @Binding var selection: AppTab
    var onAssistant: () -> Void
    @Namespace private var droplet
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AppearanceCustom.iconColorsKey)
    private var iconColorOverrides = ""
    /// 置顶 = 固定展开（图标+文字）；取消置顶 = 简化图标轨。
    @AppStorage(PadLayout.pinnedKey) private var pinned = true
    @AppStorage(PadLayout.pinnedTabsKey) private var pinnedTabsRaw = ""

    private var mainTabs: [AppTab] {
        PadSidebarOrder.ordered(tabs, pinnedRaw: pinnedTabsRaw)
    }
    private var hasSettings: Bool { tabs.contains(.settings) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            brand
                .padding(.bottom, 10)
            pinToggle
                .padding(.bottom, 8)
            ForEach(mainTabs) { tab in
                row(tab)
            }
            Spacer(minLength: 12)
            // 简化：品牌位本身就是助手入口，不再重复一行助手。
            if hasSettings {
                row(.settings)
            }
        }
        .padding(.horizontal, pinned ? 10 : 8)
        .padding(.vertical, 16)
        .frame(width: PadLayout.sidebarWidth(pinned: pinned))
        .animation(reduceMotion ? nil
                   : .spring(response: 0.42, dampingFraction: 0.78),
                   value: pinned)
        .frame(maxHeight: .infinity)
        .liquidGlass(cornerRadius: 30, strong: true)
        .padding(.leading, 12)
        .padding(.vertical, 12)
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

    /// 置顶/简化开关：置顶固定展开，取消后收成图标轨。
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
                    Text("已置顶 · 点按简化")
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
        .accessibilityLabel(pinned ? "侧栏已置顶，点按简化"
                                   : "侧栏已简化，点按置顶展开")
    }

    private func row(_ tab: AppTab) -> some View {
        let selected = selection == tab
        let custom = AppearanceCustom.iconColor(
            slot: "tab.\(tab.rawValue)",
            overridesRaw: iconColorOverrides,
            isLight: Theme.isLight)
        let tint = selected ? (custom ?? .blue) : (custom ?? .primary)
        return Button {
            withAnimation(reduceMotion ? nil
                          : .spring(response: 0.42,
                                    dampingFraction: 0.72)) {
                selection = tab
            }
        } label: {
            HStack(spacing: 11) {
                StyledIcon(base: tab.icon, color: tint, size: 19)
                    .frame(width: 26)
                    .symbolEffect(.bounce, value: selected)
                if pinned {
                    Text(tab.title)
                        .font(.system(size: 15,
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
                }
            }
            .padding(.horizontal, pinned ? 12 : 0)
            .padding(.vertical, 10)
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
