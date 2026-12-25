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
    /// 纯透明档：只留清透折射和边缘高光，
    /// 几乎不压底色，后面的海报/界面直接透出来。
    var clear: Bool = false
    /// 边缘淡化：系统 glassEffect 的边缘聚光压不下去，
    /// 所以这一档不走系统玻璃，改走自绘回退并把描边/
    /// 内高光/下沿亮线/投影全部压淡。注意自绘磨砂会
    /// 发灰、没系统玻璃的质感（iPad 顶栏真机反馈后
    /// 已改回与发现页自定义栏同一套系统玻璃），
    /// 新表面默认不要用这一档。
    var softEdge: Bool = false
    /// 外壳档（侧栏/顶栏/挂件/详情返回键共用）：
    /// 承载文字，永不全透明——regular 玻璃 + 深海/
    /// 白衬底，浓度随玻璃强度走，亮海报上字也清楚。
    var shell: Bool = false

    @Environment(\.accessibilityReduceTransparency)
    private var reduceTransparency

    private var intensity: Double {
        let v = UserDefaults.standard.double(forKey: "glassIntensity")
        return v == 0 ? 0.55 : min(max(v, 0), 1)
    }

    func body(content: Content) -> some View {
        if #available(iOS 26.0, tvOS 26.0, macOS 26.0, *),
           !reduceTransparency, !softEdge {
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
        // 承载文字的表面永不 clear：clear 只留给压在
        // 视频/海报上、无文字的装饰层。顶栏曾走 clear
        // 档，亮海报上白字糊成一团（真机录屏）。
        var glass = (clear && !shell && !strong)
            ? Glass.clear : Glass.regular
        _ = tint
        if shell {
            // 外壳统一衬底：深色深海、浅色白，浓度
            // 随玻璃强度（滑杆在系统玻璃上重新有效）。
            let base = (Theme.isLight && !onDark)
                ? MuseDesign.shellTintLight
                : MuseDesign.shellTintDark
            glass = glass.tint(base.opacity(
                MuseDesign.shellTintOpacity(
                    intensity: intensity, strong: strong)))
        } else if strong && !Theme.isLight && !onDark {
            // 深色 strong 档（底栏/卡片）染一层深海色：
            // 纯 regular 在黑底上发灰、像没擦干净，染深海后
            // 和背景同一片海，白字也更稳。浅色不动（真机夸过）。
            glass = glass.tint(
                Color(red: 0.05, green: 0.10, blue: 0.16)
                    .opacity(0.55))
        }
        if interactive { glass = glass.interactive() }
        return glass
    }

    private var material: Material {
        if reduceTransparency { return .regularMaterial }
        if clear { return .ultraThinMaterial }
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
        // 纯透明档几乎不压底色（真机反馈：不压背景
        // 海报颜色），只留材质折射和边缘高光像玻璃；
        // 白字可读靠文字轻阴影，不靠压暗海报。
        if shell {
            let opacity = MuseDesign.shellWashOpacity(
                intensity: intensity, strong: strong)
            return (Theme.isLight && !onDark)
                ? Color.white.opacity(opacity)
                : MuseDesign.shellTintDark.opacity(opacity)
        }
        if clear { return Color.black.opacity(0.03) }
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
                    colors: [.white.opacity(
                                strong ? 0.20
                                : softEdge ? 0.03
                                : clear ? 0.06 : 0.30),
                             .white.opacity(0.04), .clear],
                    center: UnitPoint(x: 0.5, y: 0.38),
                    startRadius: 2, endRadius: 160))
            }
            // 镜面高光描边：顶部最亮、两侧渐隐、底部微反光，
            // 这是液态玻璃「边缘聚光」的关键一笔。softEdge
            // 档整体压到约三分之一、线更细，边缘若有若无。
            .overlay {
                shape.stroke(
                    LinearGradient(
                        colors: softEdge ? [
                            .white.opacity(MuseDesign.rimMidOpacity),
                            .white.opacity(0.06),
                            .white.opacity(0.10),
                            .white.opacity(0.12),
                        ] : [
                            .white.opacity(Theme.isLight && !onDark ? 0.95 : 0.65),
                            .white.opacity(0.18),
                            .white.opacity(0.55),
                            .white.opacity(Theme.isLight && !onDark ? 0.45 : 0.30),
                        ],
                        startPoint: .top, endPoint: .bottom),
                    lineWidth: softEdge ? 0.7 : 1.2)
            }
            // 顶部内高光：像光打在玻璃上沿的一层薄亮面。
            // softEdge 档压淡并拉长渐变，不留横向硬线。
            .overlay {
                shape.fill(
                    LinearGradient(
                        colors: [.white.opacity(
                                    softEdge ? 0.07
                                    : Theme.isLight && !onDark ? 0.38 : 0.16),
                                 .clear],
                        startPoint: .top,
                        endPoint: UnitPoint(
                            x: 0.5, y: softEdge ? 0.58 : 0.42)))
                    .allowsHitTesting(false)
            }
            .shadow(color: .black.opacity(
                        softEdge ? 0.16
                        : Theme.isLight && !onDark ? 0.10 : 0.38),
                    radius: strong ? 20 : softEdge ? 10 : 14,
                    y: softEdge ? 4 : 7)
            // 底部折射亮线：水滴下沿聚光，softEdge 档压淡。
            .overlay {
                shape.stroke(LinearGradient(
                    colors: [.clear,
                             .white.opacity(softEdge ? 0.10 : 0.35)],
                    startPoint: .center, endPoint: .bottom),
                    lineWidth: softEdge ? 0.7 : 1)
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
                               onDark: Bool = false,
                               clear: Bool = false,
                               softEdge: Bool = false,
                               shell: Bool = false) -> some View {
        modifier(LiquidGlassModifier(shape: shape, tint: tint,
                                     interactive: interactive,
                                     strong: strong, onDark: onDark,
                                     clear: clear,
                                     softEdge: softEdge,
                                     shell: shell))
    }

    /// 液态玻璃圆角卡片。
    func liquidGlass(cornerRadius: CGFloat = 22,
                     tint: Color? = nil,
                     interactive: Bool = false,
                     strong: Bool = false,
                     onDark: Bool = false,
                     clear: Bool = false,
                     shell: Bool = false) -> some View {
        liquidGlass(in: RoundedRectangle(cornerRadius: cornerRadius,
                                         style: .continuous),
                    tint: tint, interactive: interactive,
                    strong: strong, onDark: onDark, clear: clear,
                    shell: shell)
    }

    /// 液态玻璃胶囊（按钮/chip/浮层控件）。
    func liquidGlassCapsule(tint: Color? = nil,
                            interactive: Bool = true,
                            strong: Bool = false,
                            onDark: Bool = false,
                            clear: Bool = false,
                            softEdge: Bool = false,
                            shell: Bool = false) -> some View {
        liquidGlass(in: Capsule(), tint: tint,
                    interactive: interactive, strong: strong,
                    onDark: onDark, clear: clear,
                    softEdge: softEdge, shell: shell)
    }

    /// 顶栏玻璃收边：系统 glassEffect 只给折射，
    /// 亮海报上顶栏边缘容易糊掉。这一层补上参考
    /// 视频那种浮动胶囊的质感——上沿镜面高光、
    /// 两侧渐隐描边、下沿折射亮线、柔和投影；
    /// 不压底色，海报颜色照样透出来。
    func topBarGlassRim(onDark: Bool = true) -> some View {
        overlay {
            Capsule()
                .stroke(
                    LinearGradient(
                        colors: [
                            .white.opacity(onDark ? MuseDesign.rimTopOpacityDark : MuseDesign.rimTopOpacityLight),
                            .white.opacity(0.22),
                            .white.opacity(onDark ? MuseDesign.rimBottomOpacityDark : MuseDesign.rimBottomOpacityLight),
                        ],
                        startPoint: .top, endPoint: .bottom),
                    lineWidth: 1.1)
                .allowsHitTesting(false)
        }
        .overlay {
            // 顶部内高光：光打在玻璃上沿的薄亮面。
            Capsule()
                .fill(LinearGradient(
                    colors: [.white.opacity(onDark ? MuseDesign.rimInnerHighlightOpacity : 0.42),
                             .clear],
                    startPoint: .top,
                    endPoint: UnitPoint(x: 0.5, y: 0.55)))
                .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(
                    onDark ? MuseDesign.shellShadowOpacity : 0.16),
                radius: MuseDesign.capsuleShadowRadius, y: 6)
    }

    /// 侧栏玻璃收边：整块浮动面板的镜面高光描边 +
    /// 顶部内高光 + 大投影，浮在背景上而不是分区。
    /// 不压底色，后面的海报/氛围色透出来折射。
    func sidebarGlassRim(onDark: Bool = true) -> some View {
        let shape = RoundedRectangle(
            cornerRadius: PadLayout.sidebarCornerRadius,
            style: .continuous)
        return overlay {
            shape.stroke(
                LinearGradient(
                    colors: [
                        .white.opacity(onDark ? MuseDesign.rimTopOpacityDark : MuseDesign.rimTopOpacityLight),
                        .white.opacity(0.16),
                        .white.opacity(onDark ? MuseDesign.rimBottomOpacityDark : MuseDesign.rimBottomOpacityLight),
                    ],
                    startPoint: .top, endPoint: .bottom),
                lineWidth: 1.1)
                .allowsHitTesting(false)
        }
        .overlay {
            shape.fill(LinearGradient(
                colors: [.white.opacity(onDark ? MuseDesign.rimInnerHighlightOpacity : 0.36),
                         .clear],
                startPoint: .top,
                endPoint: UnitPoint(x: 0.5, y: 0.4)))
                .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(
                    onDark ? MuseDesign.shellShadowOpacity : 0.18),
                radius: MuseDesign.sidebarShadowRadius, y: 10)
    }

    /// 液态玻璃圆钮。
    func liquidGlassCircle(tint: Color? = nil,
                           interactive: Bool = true,
                           strong: Bool = false,
                           onDark: Bool = false,
                           shell: Bool = false) -> some View {
        liquidGlass(in: Circle(), tint: tint,
                    interactive: interactive, strong: strong,
                    onDark: onDark, shell: shell)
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

// MARK: - 播放页透明水滴卡
//
// 内核/字幕/音轨等选择卡压在视频上：不能用系统浅色
// sheet + 白色 List 行，iPad 上会变成一大块白卡把画面
// 遮住（真机反馈）。这里强制深色清透玻璃：视频透出来、
// 白字可读、选中项蓝色水滴明显。开启「降低透明度」时
// 自动加深底色保可读。

struct PlaybackGlassSheetModifier: ViewModifier {
    @Environment(\.accessibilityReduceTransparency)
    private var reduceTransparency

    func body(content: Content) -> some View {
        content
            .environment(\.colorScheme, .dark)
            .foregroundStyle(.white)
            .presentationBackground {
                ZStack {
                    Rectangle().fill(.ultraThinMaterial)
                    LinearGradient(
                        colors: [
                            Color.black.opacity(
                                reduceTransparency ? 0.78 : 0.42),
                            Color(red: 0.03, green: 0.08,
                                  blue: 0.14)
                                .opacity(
                                    reduceTransparency ? 0.82 : 0.34),
                        ],
                        startPoint: .top, endPoint: .bottom)
                    // 顶部水滴高光，边缘聚光。
                    LinearGradient(
                        colors: [.white.opacity(0.16), .clear],
                        startPoint: .top,
                        endPoint: UnitPoint(x: 0.5, y: 0.35))
                }
                .environment(\.colorScheme, .dark)
            }
        #if os(iOS)
            .presentationCornerRadius(30)
            .presentationDragIndicator(.visible)
            // 背景可交互：卡片开着也能点到后面的视频控件，
            // 不像模态白卡把整屏锁死。
            .presentationBackgroundInteraction(.enabled)
        #endif
    }
}

extension View {
    /// 播放页选择卡：透明深色水滴玻璃（iPad/iPhone 通用）。
    func playbackGlassSheet() -> some View {
        modifier(PlaybackGlassSheetModifier())
    }
}

/// 播放卡标题行：大标题 + 右上水滴关闭钮。
struct PlaybackGlassHeader: View {
    let title: String
    var close: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.title2.bold())
                .foregroundStyle(.white)
                .lineLimit(1)
            Spacer()
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.body.bold())
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(.white.opacity(0.12), in: Circle())
                    .overlay(Circle().strokeBorder(
                        .white.opacity(0.28), lineWidth: 1))
            }
            .buttonStyle(.droplet)
            .accessibilityLabel("关闭")
        }
    }
}

/// 播放卡分区小标题。
struct PlaybackGlassSectionTitle: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(.subheadline.bold())
            .foregroundStyle(.white.opacity(0.72))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 6)
    }
}

/// 播放卡里的透明玻璃行；选中时蓝色水滴 + 对勾，明显区别。
struct PlaybackGlassRow<Label: View>: View {
    var selected = false
    var destructive = false
    let action: () -> Void
    @ViewBuilder var label: () -> Label

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                label()
                Spacer(minLength: 8)
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.white)
                }
            }
            .foregroundStyle(destructive ? Color.red : .white)
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 18,
                                 style: .continuous)
                    .fill(selected
                          ? AnyShapeStyle(LinearGradient(
                                colors: [
                                    Color(red: 0.10, green: 0.45,
                                          blue: 0.95).opacity(0.88),
                                    Color(red: 0.05, green: 0.70,
                                          blue: 0.95).opacity(0.72),
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing))
                          : AnyShapeStyle(
                                Color.white.opacity(0.09)))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 18,
                                 style: .continuous)
                    .strokeBorder(
                        selected ? Color.white.opacity(0.65)
                                 : Color.white.opacity(0.20),
                        lineWidth: selected ? 1.4 : 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 18,
                                           style: .continuous))
        }
        .buttonStyle(.droplet)
    }
}

/// 播放页小浮卡尺寸：只占画面一侧，绝不像系统 sheet
/// 在横屏撑满整屏（真机反馈：内核卡撑满、没法看视频）。
/// 横屏约占宽四成以内，竖屏留边，高度封顶、超出内部滚动。
enum PlaybackFloatingCardLayout {
    static func width(containerWidth: CGFloat,
                      containerHeight: CGFloat) -> CGFloat {
        if containerWidth > containerHeight {
            return min(300, max(270, containerWidth * 0.36))
        }
        return min(340, max(260, containerWidth - 28))
    }

    static func maxHeight(containerHeight: CGFloat) -> CGFloat {
        min(320, max(240, containerHeight - 32))
    }
}

/// 播放卡里的透明玻璃信息块（说明文字/开关等非点选行）。
struct PlaybackGlassCard<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.08),
                        in: RoundedRectangle(cornerRadius: 18,
                                             style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 18,
                                 style: .continuous)
                    .strokeBorder(Color.white.opacity(0.18),
                                  lineWidth: 1)
            }
    }
}
