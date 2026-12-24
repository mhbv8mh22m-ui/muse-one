import SwiftUI

// MARK: - Liquid Glass （液态玻璃）
//
// 全应用统一的高级毛玻璃材质，对齐 iOS 26/27 系统液态玻璃：
// - iOS/tvOS/macOS 26+：直接用系统 `glassEffect`，真折射、
//   高光随光影走、按压有液态形变（interactive）。
// - 旧系统回退：毛玻璃材质 + 半透明底色 + 镜面高光描边
//   （上亮下暗）+ 顶部内高光 + 柔和投影，观感尽量贴近。
// 底色浓度由设置里的「玻璃强度」glassIntensity 控制；
// 底栏等必须可读的表面用 strong 档，底色更实、文字不被
// 背景吃掉。开启系统「降低透明度」时自动变实底。

struct LiquidGlassModifier<S: Shape>: ViewModifier {
    let shape: S
    var tint: Color? = nil
    var interactive: Bool = false
    var strong: Bool = false
    /// 压在视频/海报等深色画面上时强制深色玻璃，不跟随主题。
    var onDark: Bool = false

    @Environment(\.accessibilityReduceTransparency)
    private var reduceTransparency

    private var intensity: Double {
        let v = UserDefaults.standard.double(forKey: "glassIntensity")
        return v == 0 ? 0.55 : min(max(v, 0), 1)
    }

    func body(content: Content) -> some View {
        if #available(iOS 26.0, tvOS 26.0, macOS 26.0, *),
           !reduceTransparency {
            content.glassEffect(systemGlass, in: shape)
        } else {
            fallback(content)
        }
    }

    @available(iOS 26.0, tvOS 26.0, macOS 26.0, *)
    private var systemGlass: Glass {
        // 无色水滴：clear 清透玻璃只压在海报/视频等深色画面上；
        // 白底上 clear 会被系统压成深灰，黑字根本看不清（真机
        // 反馈），所以浅色底一律 regular 无色玻璃，strong 档
        // （底栏/卡片）同样 regular 保可读；tint 不带颜色。
        var glass = (strong || (Theme.isLight && !onDark))
            ? Glass.regular : Glass.clear
        _ = tint
        // 深色 strong 档（底栏/卡片/侧栏）染一层深海色：
        // 纯 regular 在黑底上发灰、像没擦干净，染深海后
        // 和背景同一片海，白字也更稳。浅色不动（真机夸过）。
        if strong && !Theme.isLight && !onDark {
            glass = glass.tint(
                Color(red: 0.05, green: 0.10, blue: 0.16)
                    .opacity(0.55))
        }
        if interactive { glass = glass.interactive() }
        return glass
    }

    private var material: Material {
        if reduceTransparency { return .regularMaterial }
        return intensity < 0.33 ? .ultraThinMaterial
            : intensity < 0.66 ? .thinMaterial : .regularMaterial
    }

    /// 半透明底色：浅色压白、深色压黑。strong 档更实保可读，
    /// 普通档更通透，让背景海报/氛围色透进来。
    private var wash: Color {
        if reduceTransparency {
            return Theme.isLight
                ? .white
                : Color(red: 0.07, green: 0.11, blue: 0.17)
        }
        let base = strong ? 0.62 : 0.34
        let opacity = base + intensity * (strong ? 0.18 : 0.22)
        // 深色压深海色而不是纯黑，和背景渐变同一片海。
        return (Theme.isLight && !onDark)
            ? Color.white.opacity(opacity)
            : Color(red: 0.05, green: 0.09, blue: 0.145)
                .opacity(opacity * 0.82)
    }

    private func fallback(_ content: Content) -> some View {
        content
            .background(material, in: shape)
            .background(wash, in: shape)
            .background {
                // 水滴内芯：中心微亮、边缘渐透，像一颗清水珠。
                shape.fill(RadialGradient(
                    colors: [.white.opacity(strong ? 0.20 : 0.30),
                             .white.opacity(0.04), .clear],
                    center: UnitPoint(x: 0.5, y: 0.38),
                    startRadius: 2, endRadius: 160))
            }
            // 镜面高光描边：顶部最亮、两侧渐隐、底部微反光，
            // 这是液态玻璃「边缘聚光」的关键一笔。
            .overlay {
                shape.stroke(
                    LinearGradient(
                        colors: [
                            .white.opacity(Theme.isLight && !onDark ? 0.95 : 0.65),
                            .white.opacity(0.18),
                            .white.opacity(0.55),
                            .white.opacity(Theme.isLight && !onDark ? 0.45 : 0.30),
                        ],
                        startPoint: .top, endPoint: .bottom),
                    lineWidth: 1.2)
            }
            // 顶部内高光：像光打在玻璃上沿的一层薄亮面。
            .overlay {
                shape.fill(
                    LinearGradient(
                        colors: [.white.opacity(Theme.isLight && !onDark ? 0.38 : 0.16),
                                 .clear],
                        startPoint: .top,
                        endPoint: UnitPoint(x: 0.5, y: 0.42)))
                    .allowsHitTesting(false)
            }
            .shadow(color: .black.opacity(Theme.isLight && !onDark ? 0.10 : 0.38),
                    radius: strong ? 20 : 14, y: 7)
            // 底部折射亮线：水滴下沿聚光。
            .overlay {
                shape.stroke(LinearGradient(
                    colors: [.clear, .white.opacity(0.35)],
                    startPoint: .center, endPoint: .bottom),
                    lineWidth: 1)
                    .allowsHitTesting(false)
            }
    }
}

extension View {
    /// 液态玻璃表面（任意形状）。
    func liquidGlass<S: Shape>(in shape: S,
                               tint: Color? = nil,
                               interactive: Bool = false,
                               strong: Bool = false,
                               onDark: Bool = false) -> some View {
        modifier(LiquidGlassModifier(shape: shape, tint: tint,
                                     interactive: interactive,
                                     strong: strong, onDark: onDark))
    }

    /// 液态玻璃圆角卡片。
    func liquidGlass(cornerRadius: CGFloat = 22,
                     tint: Color? = nil,
                     interactive: Bool = false,
                     strong: Bool = false,
                     onDark: Bool = false) -> some View {
        liquidGlass(in: RoundedRectangle(cornerRadius: cornerRadius,
                                         style: .continuous),
                    tint: tint, interactive: interactive,
                    strong: strong, onDark: onDark)
    }

    /// 液态玻璃胶囊（按钮/chip/浮层控件）。
    func liquidGlassCapsule(tint: Color? = nil,
                            interactive: Bool = true,
                            strong: Bool = false,
                            onDark: Bool = false) -> some View {
        liquidGlass(in: Capsule(), tint: tint,
                    interactive: interactive, strong: strong,
                    onDark: onDark)
    }

    /// 液态玻璃圆钮。
    func liquidGlassCircle(tint: Color? = nil,
                           interactive: Bool = true,
                           strong: Bool = false,
                           onDark: Bool = false) -> some View {
        liquidGlass(in: Circle(), tint: tint,
                    interactive: interactive, strong: strong,
                    onDark: onDark)
    }
}

extension View {
    /// 菜单/弹窗背景虚化：毛玻璃透出后面的海报/视频，
    /// 不用实底（用户 2026-12-23）。系统 Menu 本就虚化，
    /// 这里覆盖所有 sheet 式菜单。
    func blurredMenuBackground() -> some View {
        #if os(tvOS)
        return AnyView(self.presentationBackground(.ultraThinMaterial))
        #else
        return AnyView(self.presentationBackground(.ultraThinMaterial))
        #endif
    }
}
