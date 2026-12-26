import SwiftUI

// MARK: - Muse One 统一设计参数（彻底改版）
//
// 参考成熟播放器的结构感觉（浮动玻璃导航、深色氛围底、
// 大圆角面板、海报成墙），皮是 Muse One 自己的：深海色、
// 液态玻璃、水滴按压，不抄对方品牌/代码/素材。
//
// 这里是全 App 视觉数值的唯一出处：侧栏/顶栏/挂件/卡片/
// 占位/详情都从这里取。效果图按同一组数值、iPad 10
// 横屏 1180×820pt 渲染，图上几何与真机一致；改数值
// 先改这里，效果图与真机一起变，不再各画各的。

enum MuseDesign {
    // 画布（效果图与真机对齐的基准尺寸，单位 pt）
    static let padLandscapeSize = CGSize(width: 1180, height: 820)
    static let padPortraitSize = CGSize(width: 820, height: 1180)

    // 浮动玻璃外壳：侧栏面板四边离屏边留一圈，
    // 浮在氛围背景上，不是贴边分区。
    static let sidebarWidth: CGFloat = ReferenceBrowsePolicy.sidebarWidth
    static let sidebarMargin: CGFloat = ReferenceBrowsePolicy.sidebarMargin
    static let sidebarCornerRadius: CGFloat = ReferenceBrowsePolicy.sidebarCornerRadius
    /// 内容让位 = 边距 + 栏宽 + 呼吸。
    static let contentLeadingInset: CGFloat =
        sidebarMargin + sidebarWidth + 18
    static let sidebarRowHeight: CGFloat = 46
    static let sidebarIconSize: CGFloat = 19
    static let sidebarFontSize: CGFloat = 15

    // 顶栏：居中纯文字玻璃胶囊，字与挂件同一套系统字。
    static let topBarHeight: CGFloat = 46
    static let topBarFontSize: CGFloat = 15
    static let topBarPillHeight: CGFloat = 37

    // 页面节奏
    static let pagePaddingPad: CGFloat = 34
    static let pagePaddingPhone: CGFloat = 20
    static let sectionSpacingPad: CGFloat = 26
    static let sectionSpacingPhone: CGFloat = 20
    static let rowSpacing: CGFloat = 14

    // 圆角：面板 > 卡片 > 海报 > 小胶囊，一套收边。
    static let panelCornerRadius: CGFloat = 28
    static let cardCornerRadius: CGFloat = 16
    static let posterCornerRadius: CGFloat = 14
    static let chipCornerRadius: CGFloat = 10

    // 字号阶梯（大图/详情/行标题）
    static let heroTitlePad: CGFloat = 54
    static let heroTitlePhone: CGFloat = 42
    static let detailTitlePad: CGFloat = 44
    static let detailTitlePhone: CGFloat = 34

    // 玻璃衬底：承载文字的表面永不全透明。
    // 深色染深海、浅色染白，浓度随「玻璃强度」走，
    // 亮海报上字也看得清，背景氛围仍透得出来。
    static func shellTintOpacity(intensity: Double,
                                 strong: Bool) -> Double {
        let clamped = min(max(intensity, 0), 1)
        return (strong ? 0.30 : 0.24) + 0.32 * clamped
    }
    static let shellTintDark = Color(red: 0.04, green: 0.08,
                                     blue: 0.13)
    static let shellTintLight = Color.white
    /// 回退路径（旧系统自绘玻璃）底色浓度，与系统档对齐。
    static func shellWashOpacity(intensity: Double,
                                 strong: Bool) -> Double {
        let clamped = min(max(intensity, 0), 1)
        return (strong ? 0.46 : 0.40) + 0.22 * clamped
    }
    // 玻璃收边：上沿镜面高光、两侧渐隐、下沿折射亮线。
    static let rimTopOpacityDark = 0.55
    static let rimMidOpacity = 0.12
    static let rimBottomOpacityDark = 0.28
    static let rimTopOpacityLight = 0.90
    static let rimBottomOpacityLight = 0.35
    static let rimInnerHighlightOpacity = 0.16
    static let shellShadowOpacity = 0.32
    static let sidebarShadowRadius: CGFloat = 24
    static let capsuleShadowRadius: CGFloat = 18

    // 海报占位：深海渐变，不再橙/棕色块。
    // 加载中、坏链、返回重绘时都是安静的深色，
    // 不抢画面、不像报错。
    static let placeholderTop = Color(red: 0.10, green: 0.16,
                                      blue: 0.24)
    static let placeholderBottom = Color(red: 0.02, green: 0.04,
                                         blue: 0.08)
    static var placeholderGradient: LinearGradient {
        LinearGradient(colors: [placeholderTop, placeholderBottom],
                       startPoint: .topLeading,
                       endPoint: .bottomTrailing)
    }

    /// 详情推入时外壳撤出（顶栏/侧栏/底栏都不漏进
    /// 详情页），计数存 UserDefaults，根视图观察。
    static let shellSuppressedCountKey =
        "musePadShellSuppressedCount"
}

/// 海报占位块：深海渐变 + 一枚淡淡的胶片图标。
/// 所有海报加载中/失败都用它，不再出现橙色块。
struct MusePosterPlaceholder: View {
    var showsIcon = true

    var body: some View {
        ZStack {
            MuseDesign.placeholderGradient
            if showsIcon {
                Image(systemName: "film")
                    .font(.title3)
                    .foregroundStyle(.white.opacity(0.28))
            }
        }
        .accessibilityHidden(true)
    }
}

extension View {
    /// 推入的沉浸页（详情/找片源）挂这个：出现时
    /// 根层浮动外壳撤出，只留页面自己的返回键；
    /// 返回时外壳回来。计数而非布尔，嵌套推入
    /// （详情里再进播放）不会提前把外壳放回来。
    func hidesPadShell() -> some View {
        modifier(HidePadShellModifier())
    }
}

private struct HidePadShellModifier: ViewModifier {
    @AppStorage(MuseDesign.shellSuppressedCountKey)
    private var suppressedCount = 0
    @State private var counted = false

    func body(content: Content) -> some View {
        content
            .onAppear {
                guard !counted else { return }
                counted = true
                suppressedCount += 1
            }
            .onDisappear {
                guard counted else { return }
                counted = false
                suppressedCount = max(0, suppressedCount - 1)
            }
    }
}
