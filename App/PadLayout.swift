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
    /// 侧栏宽度（图标+文字横排，不挤）。
    static let sidebarWidth: CGFloat = 152
    /// 内容区给侧栏让出的左距（侧栏宽 + 两侧呼吸）。
    static let contentLeadingInset: CGFloat = 172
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

/// 大屏氛围底：主题底色上漫三团很淡的深海色光，侧栏玻璃
/// 压上去有东西可折射；浓度低，不抢海报、不伤可读。
struct PadAmbientBackground: View {
    var body: some View {
        ZStack {
            Theme.background
            Circle()
                .fill(Color(red: 0.10, green: 0.45, blue: 0.75)
                    .opacity(Theme.isLight ? 0.13 : 0.22))
                .frame(width: 520, height: 520)
                .blur(radius: 130)
                .offset(x: -420, y: -340)
            Circle()
                .fill(Color(red: 0.15, green: 0.75, blue: 0.70)
                    .opacity(Theme.isLight ? 0.10 : 0.16))
                .frame(width: 460, height: 460)
                .blur(radius: 130)
                .offset(x: 460, y: 320)
            Circle()
                .fill(Color(red: 0.95, green: 0.55, blue: 0.65)
                    .opacity(Theme.isLight ? 0.07 : 0.10))
                .frame(width: 380, height: 380)
                .blur(radius: 130)
                .offset(x: 380, y: -360)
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

    private var mainTabs: [AppTab] { tabs.filter { $0 != .settings } }
    private var hasSettings: Bool { tabs.contains(.settings) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            brand
                .padding(.bottom, 14)
            ForEach(mainTabs) { tab in
                row(tab)
            }
            Spacer(minLength: 12)
            assistantRow
            if hasSettings {
                row(.settings)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 16)
        .frame(width: PadLayout.sidebarWidth)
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
            .padding(.horizontal, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("打开 Muse 助手")
    }

    private var assistantRow: some View {
        Button(action: onAssistant) {
            HStack(spacing: 11) {
                AvatarVideoView()
                    .frame(width: 26, height: 26)
                    .clipShape(Circle())
                Text("助手")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("打开 Muse 助手")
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
                Text(tab.title)
                    .font(.system(size: 15,
                                  weight: selected ? .bold : .semibold))
                    .foregroundStyle(selected ? tint : .primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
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
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}
