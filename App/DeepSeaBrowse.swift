import SwiftUI

// MARK: - 深海影院（Muse One 自己的浏览语言）
//
// 结合两边的优点、不用任何一家的皮：
// - 视频里舒服的节奏：安静导航（iPad 侧栏/手机水滴底栏）、
//   整页氛围色、圆角卡片留呼吸、设置居中一列；
// - 流媒体大厂的浏览法：头图双按钮、Top 10 大数字、
//   分类横排、行尾露出下一张勾着往右滑；
// - Muse One 自己的：深海鲸鱼色、水滴蓝、海报取色氛围、
//   海报氛围粒子、Muse 耳语卡与今晚推荐。
// 这里只放统一的节奏令牌与「货架」表面，让首页/发现/源页
// 是同一套东西，而不是几批功能拼在一起。

enum DeepSeaBrowse {
    /// 页面左右呼吸：大屏宽一点，手机不浪费屏宽。
    static func pagePadding(isPad: Bool) -> CGFloat {
        isPad ? 22 : 12
    }

    /// 区块之间留白：比普通列表松，眼睛不累。
    static func sectionSpacing(isPad: Bool) -> CGFloat {
        isPad ? 24 : 18
    }

    /// 货架圆角：和侧栏/底栏同一家族的大圆角。
    static let shelfRadius: CGFloat = 26
    /// 海报卡圆角。
    static let cardRadius: CGFloat = 16
}

/// 货架表面：一行内容坐在一张很淡的圆角托盘上，
/// 整页氛围色从托盘边缘透出来。只做背景，不加内边距，
/// 调用方自己决定呼吸；承载文字处浓度足够保可读，
/// 又不像实底卡片那样把页面切碎。
struct DeepSeaShelfModifier: ViewModifier {
    var shadow: Bool = true
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(
            cornerRadius: DeepSeaBrowse.shelfRadius,
            style: .continuous)
        content
            .background {
                shape.fill(Theme.isLight
                           ? Color.white.opacity(0.55)
                           : Color.white.opacity(0.06))
            }
            .overlay {
                shape.stroke(
                    LinearGradient(
                        colors: [.white.opacity(Theme.isLight ? 0.9 : 0.28),
                                 .white.opacity(0.08),
                                 Color.blue.opacity(0.14)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing),
                    lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .shadow(color: .black.opacity(
                        shadow ? (Theme.isLight ? 0.06 : 0.30) : 0),
                    radius: shadow ? 16 : 0, y: shadow ? 6 : 0)
    }
}

extension View {
    /// 把一行/一块内容放上深海货架。
    func deepSeaShelf(shadow: Bool = true) -> some View {
        modifier(DeepSeaShelfModifier(shadow: shadow))
    }
}

/// 头图下沿融进页面：海报底部渐隐到页面底色，
/// 头图和下面货架之间没有硬边，像光漫进深海。
struct DeepSeaHeroMelt: View {
    var body: some View {
        LinearGradient(
            colors: [.clear,
                     Theme.backgroundEdge
                        .opacity(0.55)],
            startPoint: .top, endPoint: .bottom)
            .frame(height: 110)
            .frame(maxWidth: .infinity, maxHeight: .infinity,
                   alignment: .bottom)
            .allowsHitTesting(false)
    }
}

/// 行标题前的深海记号：一道蓝到青的小光柱，
/// 是 Muse One 自己的记号，不借任何一家的标志。
struct DeepSeaMark: View {
    var body: some View {
        Capsule()
            .fill(LinearGradient(
                colors: [Color.blue,
                         Color(red: 0.15, green: 0.75, blue: 0.70)],
                startPoint: .top, endPoint: .bottom))
            .frame(width: 4, height: 20)
            .accessibilityHidden(true)
    }
}
