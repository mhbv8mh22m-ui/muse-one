import AVFoundation
import AVKit
import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif
#if !os(tvOS)
import PhotosUI
#endif

// MARK: - Shared bits
// MARK: - Cinema theme

enum Theme {
    /// 默认全应用图标无色：黑白灰（用户 2026-12-23 定版）。
    /// 2026-12-24 起可在设置 → 外观 自定义主题色/背景色/
    /// 界面风格，默认仍是这套无色。amber 保留旧名供全站引用；
    /// 海报与视频本身的颜色不受影响。
    static var accentName: String {
        UserDefaults.standard.string(forKey: AppearanceCustom.accentKey)
            ?? "mono"
    }
    private static var accentCustomHex: String {
        UserDefaults.standard.string(
            forKey: AppearanceCustom.accentCustomKey) ?? "#0A84FF"
    }
    static var amber: Color {
        AppearanceCustom.accentColor(choice: accentName,
                                     customHex: accentCustomHex,
                                     isLight: isLight)
            ?? (isLight ? Color(white: 0.12) : Color(white: 0.94))
    }
    static var amberDeep: Color {
        AppearanceCustom.accentDeepColor(choice: accentName,
                                         customHex: accentCustomHex,
                                         isLight: isLight)
            ?? (isLight ? Color(white: 0.38) : Color(white: 0.62))
    }
    /// 界面风格：glass（默认液态玻璃）/ cinema / tech / minimal。
    static var uiStyle: String {
        UserDefaults.standard.string(forKey: "uiStyle") ?? "glass"
    }
    /// 氛围光团浓度倍率（默认 1 = 现在的浓度）。
    static var ambientFactor: Double {
        let stored = UserDefaults.standard.object(
            forKey: AppearanceCustom.ambientKey) as? Double
            ?? AppearanceCustom.defaultAmbient
        return AppearanceCustom.ambientFactor(style: uiStyle,
                                              intensity: stored)
    }
    /// 深色影院（默认）；浅色白底、跟随系统可在设置里选。
    /// tvOS 恒深色影院（客厅暗光大屏白底刺眼、海报在黑底
    /// 更出片），导航/列表/设置/助手统一深色玻璃。
    static var isLight: Bool {
        #if os(tvOS)
        return false
        #else
        switch UserDefaults.standard.string(
            forKey: AppearanceCustom.appearanceKey)
            ?? AppearanceCustom.defaultAppearance {
        case "light": return true
        case "auto": return !systemIsDark
        default: return false
        }
        #endif
    }
    #if !os(tvOS)
    /// 跟随系统时读当前系统明暗（此前 auto 一律按浅色算，
    /// 系统深色时界面会白底配深色文字，看不清）。
    private static var systemIsDark: Bool {
        #if os(iOS)
        // 读屏幕的系统明暗，不要读 UITraitCollection.current：
        // 它会被海报头图等强制深色的子树污染，body 在那种
        // 上下文里求值时会误判成深色，出现黑底配黑字、
        // 白卡片的错位（真机反馈深色看不清）。
        return UIScreen.main.traitCollection.userInterfaceStyle == .dark
        #elseif canImport(UIKit)
        return UITraitCollection.current.userInterfaceStyle == .dark
        #elseif canImport(AppKit)
        return NSApp?.effectiveAppearance.bestMatch(
            from: [.aqua, .darkAqua]) == .darkAqua
        #else
        return false
        #endif
    }
    #endif
    static var background: LinearGradient {
        // 自定义背景色：浅色冲淡、深色压暗，保文字可读。
        if let rgb = AppearanceCustom.backgroundRGB(
            choice: UserDefaults.standard.string(
                forKey: AppearanceCustom.backgroundKey) ?? "default",
            customHex: UserDefaults.standard.string(
                forKey: AppearanceCustom.backgroundCustomKey)
                ?? "#F5F0E8") {
            return LinearGradient(
                colors: AppearanceCustom.backgroundGradient(
                    rgb: rgb, isLight: isLight),
                startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        if isLight {
            return LinearGradient(
                colors: [Color.white,
                         Color(red: 0.985, green: 0.98, blue: 0.965),
                         Color(red: 0.96, green: 0.955, blue: 0.94)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
        }
        // 深色不是纯黑：深海蓝灰渐变，和鲸鱼开场同一片海，
        // 海报压上去出片，玻璃卡也有层次，不发灰不刺眼。
        return LinearGradient(
            colors: [Color(red: 0.055, green: 0.10, blue: 0.16),
                     Color(red: 0.030, green: 0.055, blue: 0.095),
                     Color(red: 0.012, green: 0.022, blue: 0.042)],
            startPoint: .topLeading, endPoint: .bottomTrailing
        )
    }
    /// 页面底色边缘（头图融边/渐隐用）：浅色白、深色深海
    /// 末端色，和 background 渐变对齐，不留黑边。
    static var backgroundEdge: Color {
        isLight ? .white
            : Color(red: 0.012, green: 0.022, blue: 0.042)
    }

    /// 主按钮渐变：浅色深灰→黑、深色白→浅灰（苹果式反色
    /// 主按钮）；选了主题色则主题色→深一档。压在上面的字
    /// 一律用 onAmber，不要再写死黑字（深底黑字看不清）。
    static var amberGradient: LinearGradient {
        if AppearanceCustom.accentRGB(choice: accentName,
                                      customHex: accentCustomHex) != nil {
            return LinearGradient(colors: [amber, amberDeep],
                                  startPoint: .topLeading,
                                  endPoint: .bottomTrailing)
        }
        if isLight {
            return LinearGradient(
                colors: [Color(white: 0.32), Color(white: 0.05)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        return LinearGradient(
            colors: [Color(white: 0.97), Color(white: 0.80)],
            startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// 压在 amberGradient 上的字色：无色时浅色配白字、
    /// 深色配黑字；主题色太亮（黄/浅粉）配黑字，其余白字。
    static var onAmber: Color {
        let luminance = AppearanceCustom.accentRGB(
            choice: accentName, customHex: accentCustomHex)?.luminance
        return onAmberIsBlack(isLight: isLight,
                              accentLuminance: luminance)
            ? .black : .white
    }

    /// 纯逻辑版（单测覆盖）：给定明暗与主题色亮度选字色。
    static func onAmberIsBlack(isLight: Bool,
                               accentLuminance: Double?) -> Bool {
        if let accentLuminance { return accentLuminance > 0.55 }
        return !isLight
    }
}

extension View {
    /// 液态玻璃卡片：统一走 LiquidGlass 材质（iOS 26+ 系统
    /// glassEffect，旧系统高仿回退）。此前浅色模式是纯白实底，
    /// 没有玻璃感；现在半透明通透、边缘聚光，背景氛围色能
    /// 透进来，文字靠底色浓度保可读。
    func glassCard(cornerRadius: CGFloat = 22) -> some View {
        // 卡片承载文字，必须 strong 无色玻璃：白底上清透玻璃
        // 会变深灰、黑字看不清（真机反馈）。
        liquidGlass(cornerRadius: cornerRadius, strong: true)
    }

    /// 真机反馈整体字体过大（2026-12-22）：不再抬高 Dynamic
    /// Type 下限，回到系统默认 large 起；用户在系统里调大仍
    /// 按用户的来。tvOS 本来字就大，同样不抬。
    func museReadableTextSize() -> some View {
        #if os(tvOS)
        return AnyView(self)
        #else
        return AnyView(dynamicTypeSize(
            DynamicTypeSize.large...DynamicTypeSize.accessibility5))
        #endif
    }

    func cinemaBackground() -> some View {
        background {
            ZStack {
                Theme.background
                // 氛围光团：浓度由设置「氛围强度」× 界面风格决定
                // （默认 1 倍 = 现在的样子；极简纯净关掉）。
                if Theme.ambientFactor > 0 {
                    Circle()
                        .fill(Theme.amber.opacity(
                            (Theme.isLight ? 0.10 : 0.20) * Theme.ambientFactor))
                        .frame(width: 340, height: 340)
                        .blur(radius: 90)
                        .offset(x: -140, y: -260)
                    Circle()
                        .fill(Theme.amberDeep.opacity(
                            (Theme.isLight ? 0.07 : 0.16) * Theme.ambientFactor))
                        .frame(width: 300, height: 300)
                        .blur(radius: 90)
                        .offset(x: 160, y: 300)
                    // 液态玻璃需要有颜色可折射：再铺两团柔和的
                    // 冷/暖氛围色，玻璃卡片压上去才有通透层次，
                    // 浓度压得很低，不抢海报、不伤可读。
                    Circle()
                        .fill(Color(white: 0.55)
                            .opacity((Theme.isLight ? 0.10 : 0.14) * Theme.ambientFactor))
                        .frame(width: 320, height: 320)
                        .blur(radius: 100)
                        .offset(x: 150, y: -180)
                    Circle()
                        .fill(Color(white: 0.75)
                            .opacity((Theme.isLight ? 0.08 : 0.12) * Theme.ambientFactor))
                        .frame(width: 280, height: 280)
                        .blur(radius: 100)
                        .offset(x: -160, y: 180)
                }
                // 影院氛围：四周压暗的暗角，画面往中间聚。
                if Theme.uiStyle == "cinema" {
                    RadialGradient(
                        colors: [.clear,
                                 Color.black.opacity(
                                    Theme.isLight ? 0.10 : 0.42)],
                        center: .center, startRadius: 240, endRadius: 720)
                }
                // Tech grid overlay (tech style)
                if Theme.uiStyle == "tech" {
                Canvas { context, size in
                    let step: CGFloat = 44
                    var path = Path()
                    stride(from: 0, through: size.width, by: step).forEach { x in
                        path.move(to: CGPoint(x: x, y: 0))
                        path.addLine(to: CGPoint(x: x, y: size.height))
                    }
                    stride(from: 0, through: size.height, by: step).forEach { y in
                        path.move(to: CGPoint(x: 0, y: y))
                        path.addLine(to: CGPoint(x: size.width, y: y))
                    }
                    context.stroke(path, with: .color(Theme.amber.opacity(0.05)),
                                   lineWidth: 0.5)
                }
                }
            }
            .ignoresSafeArea()
        }
    }
}


// MARK: - Droplet press effect （水滴状按键）

/// Water-droplet button feedback: on press the label squashes like a
/// droplet (wider + flatter, anchored at the bottom), a glossy bead
/// highlight appears, and elliptical ripples spread out and fade.
/// On release it springs back with a soft wobble (low damping).
/// Usage: `.buttonStyle(.droplet)` — drop-in replacement for `.plain`.
struct DropletButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        DropletPressLabel(isPressed: configuration.isPressed) {
            configuration.label
        }
    }
}

extension ButtonStyle where Self == DropletButtonStyle {
    static var droplet: DropletButtonStyle { DropletButtonStyle() }
}

// MARK: - 红绿开关

/// 全 App 开关的轨道颜色判定：选中绿色、未选中红色。
/// 单独抽出来锁单测，避免以后又被主题色染回黑色。
enum RedGreenToggleLogic {
    static func trackIsGreen(isOn: Bool) -> Bool { isOn }
}

/// 系统 Toggle 只能给选中态上色，未选中轨道恒为灰色；
/// 用户要未选中也明确红色，所以全 App 开关用自绘样式：
/// 选中绿轨、未选中红轨，白圆钮照常左右滑。
struct RedGreenToggleStyle: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 12) {
            configuration.label
            Spacer(minLength: 12)
            // 用 Button 承载开关：iPhone/iPad 点按、TV 遥控聚焦
            // 选中都能切换，不会因自绘样式丢掉焦点。
            Button {
                guard isEnabled else { return }
                if reduceMotion {
                    configuration.isOn.toggle()
                } else {
                    withAnimation(.spring(response: 0.28,
                                          dampingFraction: 0.82)) {
                        configuration.isOn.toggle()
                    }
                }
            } label: {
                Capsule()
                    .fill(RedGreenToggleLogic.trackIsGreen(
                        isOn: configuration.isOn) ? Color.green : Color.red)
                    .frame(width: 51, height: 31)
                    .overlay {
                        Circle()
                            .fill(.white)
                            .frame(width: 27, height: 27)
                            .shadow(color: .black.opacity(0.18),
                                    radius: 2, y: 1)
                            .offset(x: configuration.isOn ? 10 : -10)
                    }
                    .opacity(isEnabled ? 1 : 0.55)
                    .frame(width: 51, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("开关")
            .accessibilityValue(configuration.isOn ? "已开启" : "已关闭")
        }
    }
}

extension ToggleStyle where Self == RedGreenToggleStyle {
    static var redGreen: RedGreenToggleStyle { RedGreenToggleStyle() }
}

private struct DropletPressLabel<Label: View>: View {
    let isPressed: Bool
    @ViewBuilder let label: () -> Label
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isFocused) private var focused
    @State private var ripples: [Int] = []
    @State private var nextRipple = 0

    var body: some View {
        label()
            // Droplet squash: spread sideways, flatten, settle down.
            .scaleEffect(x: isPressed ? 1.04 : 1,
                         y: isPressed ? 0.94 : 1,
                         anchor: .bottom)
            .offset(y: isPressed ? 2 : 0)
            .brightness(isPressed ? 0.08 : 0)
            // tvOS 焦点：放大 + 白色光晕。
            .scaleEffect(focused && !isPressed ? 1.05 : 1)
            .shadow(color: focused ? Theme.amber.opacity(0.75) : .clear,
                    radius: focused ? 18 : 0, y: 6)
            .animation(.spring(response: 0.28, dampingFraction: 0.8),
                       value: focused)
            .overlay {
              if isPressed || !ripples.isEmpty {
                GeometryReader { geo in
                    ZStack {
                        ForEach(ripples, id: \.self) { _ in
                            DropletRipple(diameter: rippleDiameter(geo.size))
                        }
                        if isPressed {
                            // Glossy bead highlight on top of the droplet.
                            Ellipse()
                                .fill(RadialGradient(
                                    colors: [.white.opacity(0.55),
                                             .white.opacity(0.18),
                                             .clear],
                                    center: .center,
                                    startRadius: 1,
                                    endRadius: rippleDiameter(geo.size) / 2))
                                .frame(width: rippleDiameter(geo.size),
                                       height: rippleDiameter(geo.size) * 0.62)
                                .transition(.opacity)
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                }
                .allowsHitTesting(false)
              }
            }
            // Low damping = jelly wobble as the droplet rebounds.
            .animation(.spring(response: 0.18, dampingFraction: 0.72),
                       value: isPressed)
            .onChange(of: isPressed) { _, pressed in
                guard pressed, !reduceMotion else { return }
                let id = nextRipple
                nextRipple += 1
                ripples.append(id)
                Task {
                    try? await Task.sleep(for: .milliseconds(420))
                    ripples.removeAll { $0 == id }
                }
            }
    }

    private func rippleDiameter(_ size: CGSize) -> CGFloat {
        // Big enough to read as a ripple, capped so wide buttons
        // (e.g. full-width 立即播放） don't get a giant ring.
        min(max(size.width * 1.15, 52), 190)
    }
}

/// One expanding elliptical ripple ring (plus a delayed echo ring),
/// like a droplet landing on water.
private struct DropletRipple: View {
    let diameter: CGFloat
    @State private var expanded = false

    var body: some View {
        ZStack {
            ring(delay: 0)
            ring(delay: 0.08)
        }
        .onAppear { expanded = true }
    }

    private func ring(delay: Double) -> some View {
        Ellipse()
            .strokeBorder(
                LinearGradient(colors: [.white.opacity(0.9),
                                        Color(white: 0.75).opacity(0.85),
                                        Color(white: 0.45).opacity(0.4)],
                               startPoint: .topLeading,
                               endPoint: .bottomTrailing),
                lineWidth: expanded ? 1 : 3)
            .frame(width: diameter, height: diameter * 0.62)
            .scaleEffect(expanded ? 1.45 : 0.35)
            .opacity(expanded ? 0 : 0.9)
            .animation(.easeOut(duration: 0.4).delay(delay),
                       value: expanded)
    }
}

/// 海报墙铺满：大图、少留白（iPhone 约两列大海报贴边排）。
private var posterColumns: [GridItem] {
    // 必须带 maximum：1701 真机 iPad 横屏海报墙只剩
    // 3 列巨格撑满整屏——adaptive 无上限时，格子内容
    // （1600px 海报原尺寸）的理想宽把列宽顶大、列数
    // 被压到 3。与骨架 skeletonColumns / 电视墙同口径
    // 封顶，系统按实际宽度排 5–6 列，首帧即正确。
    #if os(tvOS)
    [GridItem(.adaptive(minimum: 230, maximum: 280),
              spacing: 18)]
    #else
    // iPad：海报大一号、间距留呼吸，不再手机三列硬放大。
    PadLayout.isPad
        ? [GridItem(.adaptive(minimum: 172, maximum: 220),
                    spacing: 14)]
        : [GridItem(.adaptive(minimum: 150, maximum: 200),
                    spacing: 6)]
    #endif
}

/// 海报浮现动画：新海报自动淡入上浮落位（错峰），不用手动触发；
/// 尊重「减少动态效果」，开启时直接显示。
struct PosterReveal: ViewModifier {
    var delay: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false
    func body(content: Content) -> some View {
        content
            .opacity(shown || reduceMotion ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 26)
            .scaleEffect(shown || reduceMotion ? 1 : 0.96)
            .onAppear {
                guard !reduceMotion, !shown else { shown = true; return }
                withAnimation(.spring(response: 0.55, dampingFraction: 0.85)
                    .delay(delay)) { shown = true }
            }
    }
}

extension View {
    /// 按片名错峰浮现，整墙海报依次落位。
    func posterReveal(seed: String) -> some View {
        modifier(PosterReveal(
            delay: Double(abs(seed.hashValue) % 8) * 0.055))
    }
}

/// 加载指示以海报浮现为主：海报骨架块错峰呼吸浮现 + 一行主字，
/// 不是单独的加载菊花秀。compact 用于海报墙底部自动续载时。
struct PosterWallSkeleton: View {
    var label: String? = nil
    var compact = false
    var onDark = false
    /// 解析页专用：互不相同的海报组，第一张是所
    /// 播放影片的海报。给了就让晃动卡片各放一张
    /// 不同海报（用户明确不要一样的）、背景用第一
    /// 张虚化压暗垫底；空数组（海报墙加载等）
    /// 保持原来的空卡片。不够 6 张的格子退回占位，
    /// 不拿同一张重复充数。
    var posterURLs: [URL] = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false
    /// 列数不再靠 @State 测宽：1701 真机 iPad 仍整屏
    /// 3 列巨格——测宽状态没更新时兜底 390 恒算出
    /// 3 列，解析页更是写死 3 列，iPad 横屏每格约
    /// 390×585pt、两行超屏高，标签被挤出屏外，
    /// 看起来像卡死。改自适应列宽（与真实海报墙
    /// posterColumns 同口径），系统按实际宽度排列，
    /// 首帧即正确、无测宽时序问题。
    private var skeletonColumns: [GridItem] {
        #if os(tvOS)
        [GridItem(.adaptive(minimum: 230, maximum: 280),
                  spacing: 18)]
        #else
        PadLayout.isPad
            ? [GridItem(.adaptive(minimum: 172, maximum: 220),
                        spacing: 14)]
            : [GridItem(.adaptive(minimum: 150, maximum: 200),
                        spacing: 6)]
        #endif
    }

    /// 骨架格数：解析页固定 6 张晃动卡；海报墙给
    /// 足两三行（自适应列数下多给，超出屏外无妨，
    /// LazyVGrid 只建可见格）。
    private var tileCount: Int {
        posterURLs.isEmpty ? 18 : 6
    }

    var body: some View {
        VStack(spacing: 14) {
            // 标签放骨架上方并带转圈：旧版标签在骨架
            // 下方，iPad 上被巨格挤出屏外，用户看不到
            // 「加载中」只看到黑格子，以为卡死。
            if let label {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(label)
                        .font(.headline)
                        .foregroundStyle(onDark || !posterURLs.isEmpty ? .white : .primary)
                        .multilineTextAlignment(.center)
                }
            }
            if compact {
                HStack(spacing: 6) {
                    ForEach(0..<3, id: \.self) { tile($0) }
                }
                .frame(maxWidth: 360)
                .frame(height: 92)
            } else {
                LazyVGrid(columns: skeletonColumns,
                          spacing: 6) {
                    ForEach(0..<tileCount, id: \.self) {
                        tile($0)
                    }
                }
                // 解析页 6 张卡限宽居中：不限宽时
                // iPad 上卡片撑满整屏、标签出屏。
                .frame(maxWidth: posterURLs.isEmpty
                       ? .infinity : 720)
            }
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity)
        .background {
            // 背景用要播放影片海报（第一张）虚化压暗
            // 垫底，晃动卡片仍是主体；海报没加载
            // 出来就保持原底色。
            if let posterURL = posterURLs.first {
                CachedPosterImage(url: posterURL) { image in
                    image.resizable().scaledToFill()
                        .frame(maxWidth: .infinity,
                               maxHeight: .infinity)
                        .blur(radius: 36)
                        .overlay(Color.black.opacity(0.58))
                        .clipped()
                } placeholder: {
                    Color.clear
                }
                .ignoresSafeArea()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label ?? "加载中")
        .onAppear { if !reduceMotion { pulse = true } }
    }

    private func tile(_ index: Int) -> some View {
        // 每张卡放一张不同的海报（第一张本片，
        // 其余历史/收藏去重补齐）；海报不够的
        // 格子或还没加载出来才退回胶片图标占位，
        // 不重复同一张、不编造海报。
        Group {
            if index < posterURLs.count {
                CachedPosterImage(url: posterURLs[index]) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    placeholderTile
                }
            } else {
                placeholderTile
            }
        }
        .aspectRatio(2 / 3, contentMode: .fit)
        .clipShape(RoundedRectangle(
            cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10,
                             style: .continuous)
                .strokeBorder(.white.opacity(0.14),
                              lineWidth: 1))
            .opacity(pulse || reduceMotion ? 1 : 0.35)
            .offset(y: pulse || reduceMotion ? 0 : 18)
            .animation(reduceMotion ? nil
                       : .easeInOut(duration: 0.7)
                           .repeatForever(autoreverses: true)
                           .delay(Double(index) * 0.12),
                       value: pulse)
    }

    private var placeholderTile: some View {
        RoundedRectangle(cornerRadius: 10)
            .fill(MuseDesign.placeholderGradient)
            .overlay {
                Image(systemName: "film")
                    .font(.title3)
                    .foregroundStyle(.white.opacity(0.28))
            }
    }
}

/// 海报原尺寸完整显示（真机要求：不要裁切海报）：
/// 前景按原比例 scaledToFit 整张露出，比例和卡片
/// 2:3 不一致时空出的边用深色渐变垫底，不拉伸、
/// 不裁掉海报上下左右。卡片外框仍是整齐的 2:3。
struct OriginalPosterImage: View {
    let image: Image
    var aspect: CGFloat = 2 / 3
    /// 横海报：铺满裁切，不留空边。
    var fill = false
    var body: some View {
        ZStack {
            // 空边垫深色渐变（不用同图模糊：海报墙
            // 每张都模糊会拖慢滚动）。
            MuseDesign.placeholderGradient
            if fill {
                image.resizable().scaledToFill()
            } else {
                image.resizable().scaledToFit()
            }
        }
        .aspectRatio(aspect, contentMode: .fit)
        .clipped()
    }
}

struct PosterCard: View {
    let item: VodItem
    /// 横海报 16:9（置顶源用），默认竖版 2:3。
    var landscape = false
    /// tvOS remote focus (reflects the enclosing NavigationLink/Button).
    @Environment(\.isFocused) private var focused

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            // 墙卡解码封顶 800px：卡宽约 190pt，原来按
            // 1600px 解码，一屏十几张大图一起解就是卡死。
            CachedPosterImage(
                url: item.pic.flatMap(URL.init(string:)),
                maxPixel: 800) { image in
                OriginalPosterImage(
                    image: image,
                    aspect: landscape ? 16 / 9 : 2 / 3,
                    fill: landscape)
            } placeholder: {
                MusePosterPlaceholder()
                .aspectRatio(landscape ? 16 / 9 : 2 / 3,
                             contentMode: .fit)
            }
            // 底部渐变托住大标题，只留主字、不再有海报下方小字行
            LinearGradient(colors: [.clear, .black.opacity(0.78)],
                           startPoint: .center, endPoint: .bottom)
                .allowsHitTesting(false)
            Text(item.title)
                .font(.headline.weight(.bold))
                .foregroundStyle(.white)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .shadow(color: .black.opacity(0.45), radius: 4, y: 1)
                .padding(10)
        }
        // 卡片外框写死 2:3 并吃满格宽：旧版只靠图片
        // 自身比例撑高，海报原尺寸（1600px）成了格子
        // 理想尺寸，iPad 上网格被顶成 3 列巨格、行高
        // 超屏，看着像卡死（1701 真机）。
        .frame(maxWidth: .infinity)
        .aspectRatio(landscape ? 16 / 9 : 2 / 3, contentMode: .fit)
        .clipShape(RoundedRectangle(
            cornerRadius: MuseDesign.posterCornerRadius,
            style: .continuous))
        .overlay(
            RoundedRectangle(
                cornerRadius: MuseDesign.posterCornerRadius,
                style: .continuous)
                .strokeBorder(.white.opacity(focused ? 0.9 : 0.14),
                              lineWidth: focused ? 3.5 : 1))
        .overlay(alignment: .topTrailing) {
            if let score = item.score, !score.isEmpty, score != "0.0" {
                Text(score)
                    .font(.caption.bold())
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(.black.opacity(0.55), in: Capsule())
                    .foregroundStyle(.white)
                    .padding(6)
            }
        }
        .overlay(alignment: .topLeading) {
            if let remarks = item.remarks, !remarks.isEmpty {
                Text(remarks)
                    .font(.caption.bold())
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Theme.amberGradient, in: Capsule())
                    .foregroundStyle(Theme.onAmber)
                    .padding(6)
            }
        }
        #if os(tvOS)
        .scaleEffect(focused ? 1.07 : 1)
        .shadow(color: focused ? Theme.amber.opacity(0.8) : .clear,
                radius: focused ? 24 : 0, y: 10)
        .animation(.spring(response: 0.28, dampingFraction: 0.8),
                   value: focused)
        #endif
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(posterAccessibilityLabel)
    }

    private var posterAccessibilityLabel: String {
        var parts = [item.title]
        if let remarks = item.remarks, !remarks.isEmpty {
            parts.append(remarks)
        }
        if let score = item.score, !score.isEmpty, score != "0.0" {
            parts.append("评分 \(score)")
        }
        return parts.joined(separator: "，")
    }
}


// MARK: - 氛围随海报 + 进度组件（首页/发现/历史共用）
//
// 学成熟播放器的结构感觉、原创实现：整屏氛围色跟着当前
// 海报走，海报色像光一样漫到整页；Muse 的不同在于氛围
// 里始终有他本人——耳语卡、问 Muse 胶囊、防剧透陪聊。

enum WatchTime {
    static func text(_ seconds: Double) -> String {
        let total = max(0, Int(seconds))
        if total >= 3600 {
            return "\(total / 3600):\(String(format: "%02d", (total % 3600) / 60)):\(String(format: "%02d", total % 60))"
        }
        return "\(String(format: "%02d", total / 60)):\(String(format: "%02d", total % 60))"
    }
}

/// 全屏氛围背景：顶部是海报主色，向下漫开渐淡，
/// 浅色模式落回近白保可读，深色模式落回影院黑。
struct AmbienceSpillBackground: View {
    let ambience: PosterRGB

    var body: some View {
        ZStack {
            if Theme.isLight {
                LinearGradient(
                    colors: [ambience.scaled(1.55).color.opacity(0.55),
                             ambience.scaled(1.8).color.opacity(0.28),
                             ambience.scaled(2.1).color.opacity(0.10),
                             Color.white],
                    startPoint: .top, endPoint: .bottom)
            } else {
                LinearGradient(
                    colors: [ambience.color.opacity(0.85),
                             ambience.scaled(0.55).color.opacity(0.75),
                             Color.black],
                    startPoint: .top, endPoint: .bottom)
            }
            Circle()
                .fill(ambience.scaled(1.7).color.opacity(0.35))
                .frame(width: 380, height: 380)
                .blur(radius: 100)
                .offset(x: 150, y: -320)
            Circle()
                .fill(Theme.amber.opacity(0.16))
                .frame(width: 300, height: 300)
                .blur(radius: 100)
                .offset(x: -170, y: 260)
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.7), value: ambience)
    }
}

/// 进度环 + 百分比玻璃小胶囊（压在海报右下）。
struct ProgressRingPill: View {
    let fraction: Double

    var body: some View {
        HStack(spacing: 5) {
            ZStack {
                Circle().stroke(.white.opacity(0.35), lineWidth: 3)
                Circle()
                    .trim(from: 0, to: max(0.02, fraction))
                    .stroke(Theme.amber,
                            style: StrokeStyle(lineWidth: 3,
                                               lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 15, height: 15)
            Text("\(Int((fraction * 100).rounded()))%")
                .font(.caption.bold())
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 8).padding(.vertical, 4)
        .liquidGlassCapsule(onDark: true)
        .accessibilityLabel("已看 \(Int((fraction * 100).rounded()))%")
    }
}

/// 历史海报卡（三列墙）：海报 + 收藏心 + 进度% +
/// 片名/集名/从几点继续。点按续播，长按删除。
struct HistoryGridCard: View {
    @EnvironmentObject private var store: Store
    let entry: HistoryEntry
    var onResume: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack(alignment: .bottomTrailing) {
                CachedPosterImage(
                    url: entry.item.pic.flatMap(URL.init(string:)),
                    maxPixel: 800) { image in
                    OriginalPosterImage(image: image)
                } placeholder: {
                    ZStack {
                        LinearGradient(
                            colors: [Theme.amber.opacity(0.45),
                                     Theme.amberDeep.opacity(0.30)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing)
                        Image(systemName: "film")
                            .font(.title2)
                            .foregroundStyle(.white.opacity(0.85))
                    }
                    .aspectRatio(2 / 3, contentMode: .fit)
                }
                if let fraction = entry.progressFraction {
                    ProgressRingPill(fraction: fraction)
                        .padding(6)
                }
            }
            // 同 PosterCard：外框写死 2:3 吃满格宽，
            // 不让海报原尺寸把历史墙顶成巨格。
            .frame(maxWidth: .infinity)
            .aspectRatio(2 / 3, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(alignment: .topLeading) {
                Button {
                    store.toggleFavorite(entry.item)
                } label: {
                    Image(systemName: store.isFavorite(entry.item)
                          ? "heart.fill" : "heart")
                        .font(.subheadline.bold())
                        .foregroundStyle(store.isFavorite(entry.item)
                                         ? Theme.amber : .white)
                        .padding(7)
                        .liquidGlassCircle(onDark: true)
                }
                .buttonStyle(.droplet)
                .padding(6)
                .accessibilityLabel(store.isFavorite(entry.item)
                                    ? "取消收藏" : "收藏")
            }
            Text(entry.item.title)
                .font(.subheadline.bold())
                .lineLimit(1)
            Text(entry.episodeTitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            if entry.positionSeconds > 5 {
                Text("从 \(WatchTime.text(entry.positionSeconds)) 继续")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { onResume() }
        .contextMenu {
            Button(role: .destructive) {
                store.removeHistory(entry)
            } label: {
                Label("删除这条历史", systemImage: "trash")
            }
        }
        .posterReveal(seed: entry.item.title)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(.isButton)
    }

    private var accessibilityText: String {
        var parts = [entry.item.title, entry.episodeTitle]
        if let percent = entry.progressPercentText {
            parts.append("已看 \(percent)")
        }
        if entry.positionSeconds > 5 {
            parts.append("从 \(WatchTime.text(entry.positionSeconds)) 继续")
        }
        return parts.joined(separator: "，")
    }
}

struct EmptyHint: View {
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle().fill(Theme.amberGradient)
                    .frame(width: 64, height: 64)
                    .shadow(color: Theme.amber.opacity(0.5), radius: 16)
                Image(systemName: "play.fill")
                    .font(.title2.bold())
                    .foregroundStyle(Theme.onAmber)
                    .offset(x: 2)
            }
            Text(title).font(.title3.bold())
                .multilineTextAlignment(.center)
            Text(message)
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
        }
        .padding(32)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Watch Now（正在播放）
//
// 2026-12-25 定版重写：放弃旧版全幅大海报轮播 +
// 浮层 + 视差 + 继续观看横排 + 历史网格墙，
// 按参考软件的结构节奏原创重排（只借结构，
// 品牌/图标/素材/代码均为 Muse One 自己的）：
// 深紫氛围底随当前海报换光 → 顶部大竖海报倾斜
// 轮播（中间正对放大、两边交替倾斜变暗，点中间
// 续播）→ 紧凑历史列表（iPad 横屏双列、竖屏/
// 手机单列）→ 置顶源 / 今晚推荐 / 收藏横滑货架
// → 全部订阅源卡。不加日历/云存储/Trakt/观影
// 统计/追剧提醒。

/// 顶部轮播一张卡的数据：有历史是续播卡，
/// 没历史时用今晚推荐兜底（点中间开播）。
private struct NowCarouselEntry: Identifiable {
    let id: String
    let item: VodItem
    /// 非 nil = 历史续播；nil = 今晚推荐。
    let history: HistoryEntry?
    /// 卡内集数进度 / 推荐理由一行。
    let line: String
}

/// 历史行左滑删除：横滑露出红色删除键，
/// 点删除后由上层二次确认。竖滑不抢滚动。
private struct HistorySwipeDeleteRow<Content: View>: View {
    let enabled: Bool
    var onDelete: () -> Void
    @ViewBuilder var content: Content
    @State private var offset: CGFloat = 0
    @State private var baseOffset: CGFloat = 0

    var body: some View {
        ZStack(alignment: .trailing) {
            Button(role: .destructive) {
                withAnimation(.easeInOut(duration: 0.2)) {
                    offset = 0
                    baseOffset = 0
                }
                onDelete()
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: "trash")
                    Text("删除")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(.white)
                .frame(width: 76)
                .frame(maxHeight: .infinity)
                .background(Color.red.opacity(0.9),
                            in: RoundedRectangle(cornerRadius: 12,
                                                 style: .continuous))
            }
            .buttonStyle(.plain)
            .opacity(offset < -8 ? 1 : 0)
            .accessibilityLabel("删除这条历史")
            content
                .offset(x: offset)
                #if !os(tvOS)
                .simultaneousGesture(
                    DragGesture(minimumDistance: 18)
                        .onChanged { value in
                            guard enabled else { return }
                            let dx = value.translation.width
                            let dy = value.translation.height
                            guard abs(dx) > abs(dy) * 1.4 else {
                                return
                            }
                            offset = min(0, max(-84,
                                                baseOffset + dx))
                        }
                        .onEnded { value in
                            guard enabled else { return }
                            let open = offset < -42
                                || value.predictedEndTranslation
                                    .width < -90
                            withAnimation(
                                .easeInOut(duration: 0.2)) {
                                offset = open ? -84 : 0
                                baseOffset = offset
                            }
                        })
                #endif
        }
        .clipped()
        .onChange(of: enabled) { _, nowEnabled in
            if !nowEnabled {
                offset = 0
                baseOffset = 0
            }
        }
    }
}

struct NowView: View {
    @EnvironmentObject private var store: Store
    @AppStorage("aiMemory") private var aiMemory = ""
    /// 轮播当前正对中间的那张（nil = 第一张）。
    @State private var centerID: String?
    @State private var palette: PosterRGB?
    @State private var catalogCandidates: [VodItem] = []
    @State private var catalogPage = 0
    @State private var loadingMoreCatalog = false
    @State private var catalogExhausted = false
    @State private var resumeEntry: HistoryEntry?
    @State private var tonightItem: VodItem?
    /// 历史收纳：默认只露 3 部，点开显示全部；
    /// 多选删除在展开/收纳状态都能用。
    @State private var historyExpanded = false
    @State private var historySelecting = false
    @State private var selectedHistoryTitles: Set<String> = []
    @State private var confirmingHistoryDelete = false
    @State private var swipeDeleteTitle: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isPad: Bool { PadLayout.isPad }

    private var pagePadding: CGFloat {
        isPad ? ReferenceBrowsePolicy.contentPaddingPad
              : ReferenceBrowsePolicy.contentPaddingPhone
    }

    /// 历史同片只留最新一条（轮播与列表共用）。
    private var dedupedHistory: [HistoryEntry] {
        var seen = Set<String>()
        return store.history.filter {
            seen.insert($0.item.title).inserted
        }
    }

    /// 今晚候选：收藏 + 历史优先，不够时补
    /// 第一个源的首页片单。
    private var candidates: [VodItem] {
        var seen = Set<String>()
        return (store.favorites + store.history.map(\.item)
                + catalogCandidates).filter {
            seen.insert($0.title).inserted
        }
    }

    private var tasteGenres: [String] {
        AssistantMemory.tasteProfile(favorites: store.favorites,
                                     history: store.history).map(\.genre)
    }

    private var tonightPicks: [AssistantPick] {
        AssistantRecommender.rank(
            candidates: candidates, mood: nil, genre: nil,
            memoryRaw: aiMemory,
            watchedTitles: Set(store.history.map(\.item.title)),
            favoriteTitles: Set(store.favorites.map(\.title)),
            seed: AssistantPhrases.daySeed, tasteGenres: tasteGenres)
    }

    /// 顶部轮播：最近 8 部历史；没有历史时
    /// 今晚推荐前 8 部兜底，不留空顶。
    private var carouselEntries: [NowCarouselEntry] {
        let history = dedupedHistory.prefix(8)
        if !history.isEmpty {
            return history.map { entry in
                NowCarouselEntry(
                    id: "history-" + entry.id,
                    item: entry.item,
                    history: entry,
                    line: episodeLine(entry))
            }
        }
        return tonightPicks.prefix(8).map { pick in
            NowCarouselEntry(
                id: "tonight-" + pick.item.id,
                item: pick.item,
                history: nil,
                line: TonightPick.reasonText(pick))
        }
    }

    /// 当前正对中间的那张（下标失效时收回第一张）；
    /// 整页氛围光跟着它换。
    private var currentEntry: NowCarouselEntry? {
        let entries = carouselEntries
        return entries.first { $0.id == centerID } ?? entries.first
    }

    private var ambience: PosterRGB {
        (palette ?? PosterRGB.fallback(
            forTitle: currentEntry?.item.title ?? "Muse One")).ambience
    }

    private var historyTitleCount: Int {
        Set(store.history.map(\.item.title)).count
    }

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                ScrollView {
                    LazyVStack(
                        alignment: .leading,
                        spacing: ReferenceBrowsePolicy.shelfSpacing) {
                        header
                        carouselSection(viewport: geo.size)
                        if !dedupedHistory.isEmpty {
                            historySection(viewport: geo.size)
                        }
                        pinnedSection
                        tonightSection
                        favoritesSection
                        subscriptionsSection
                    }
                    .padding(.top, 10)
                    .padding(.bottom, 28)
                }
            }
            .background { ambienceBackground }
            .navigationTitle("现在播放")
            #if os(iOS)
            // 不要标题栏：页头与轮播直接占上部
            .toolbar(.hidden, for: .navigationBar)
            #endif
            .assistantEdgeSwipe()
            .navigationDestination(isPresented: Binding(
                get: { resumeEntry != nil },
                set: { if !$0 { resumeEntry = nil } })) {
                if let resumeEntry {
                    playerDestination(resumeEntry)
                }
            }
            .navigationDestination(isPresented: Binding(
                get: { tonightItem != nil },
                set: { if !$0 { tonightItem = nil } })) {
                if let tonightItem {
                    tonightDestination(tonightItem)
                }
            }
            .task(id: currentEntry?.id) {
                palette = await PosterPalette.load(
                    urlString: currentEntry?.item.pic)
            }
            .task {
                // 自动加载第一批源片单补今晚候选，
                // 不用手动触发。
                await loadMoreCatalog()
            }
            .task(id: carouselEntries.map(\.id)
                    .joined(separator: ",")) {
                // 轮播海报提前进缓存，换图不闪占位。
                PosterImageLoader.prefetch(urls: carouselEntries
                    .compactMap { $0.item.pic.flatMap(URL.init(string:)) })
            }
            .onChange(of: carouselEntries.map(\.id)) { _, ids in
                if let centerID, !ids.contains(centerID) {
                    self.centerID = nil
                }
            }
        }
    }

    // MARK: 页头（标题 + 历史入口 + 助手入口）

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("现在播放")
                    .font(.system(size: isPad ? 30 : 26,
                                  weight: .black))
                    .foregroundStyle(.white)
                Text(dedupedHistory.isEmpty
                     ? "今晚看点不一样" : "接着上次看")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.62))
            }
            Spacer(minLength: 0)
            NavigationLink {
                PlaybackHistoryView().environmentObject(store)
            } label: {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .frame(width: 42, height: 42)
                    .contentShape(Circle())
            }
            .buttonStyle(.droplet)
            .liquidGlassCircle(onDark: true)
            .accessibilityLabel("播放历史")
            AssistantCornerButton(onDark: true, prominent: true)
        }
        .padding(.horizontal, pagePadding)
    }

    // MARK: 深紫氛围底（随当前海报换光）

    private var ambienceBackground: some View {
        ZStack {
            ReferenceBrowsePolicy.shelfGradient
            // 深紫底光：顶部最浓，向下融进货架面。
            LinearGradient(
                colors: [Color(red: 0.24, green: 0.12, blue: 0.42)
                            .opacity(0.85),
                         .clear],
                startPoint: .top, endPoint: .center)
            // 当前海报的主色像光一样漫在顶部，
            // 换一张卡整页换一种光。
            Circle()
                .fill(ambience.scaled(1.5).color.opacity(0.42))
                .frame(width: 560, height: 560)
                .blur(radius: 130)
                .offset(x: -180, y: -320)
            Circle()
                .fill(ambience.color.opacity(0.30))
                .frame(width: 420, height: 420)
                .blur(radius: 120)
                .offset(x: 260, y: -140)
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.7), value: ambience)
    }

    // MARK: 顶部倾斜大卡轮播（继续观看）

    private func carouselSection(viewport: CGSize) -> some View {
        let entries = carouselEntries
        return Group {
            if entries.isEmpty {
                carouselPlaceholder
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ReferenceShelfHeader(
                        title: dedupedHistory.isEmpty
                            ? "今晚推荐" : "继续观看",
                        subtitle: dedupedHistory.isEmpty
                            ? "Muse 按你的口味挑" : "点中间那张接着看")
                        .padding(.horizontal, pagePadding)
                    tiltedCarousel(entries: entries,
                                   viewport: viewport)
                }
            }
        }
    }

    /// 一排大竖海报横滑：中间正对放大，两边
    /// 交替 3D 倾斜并变暗；点两边先滑到中间，
    /// 点中间才续播 / 开播。
    private func tiltedCarousel(entries: [NowCarouselEntry],
                                viewport: CGSize) -> some View {
        let cardSize = ReferenceBrowsePolicy.tiltedCardSize(isPad: isPad)
        let currentID = currentEntry?.id
        // 两端留白 = 半屏减半卡，第一张与最后一张
        // 都能正对中间。
        let sideMargin = max(pagePadding,
                             (viewport.width - cardSize.width) / 2)
        return ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(
                spacing: ReferenceBrowsePolicy.cardSpacing + 6) {
                ForEach(entries) { entry in
                    tiltedCard(entry, size: cardSize,
                               isCenter: entry.id == currentID)
                        .id(entry.id)
                        .scrollTransition(
                            .interactive, axis: .horizontal
                        ) { content, phase in
                            let amount = min(abs(phase.value), 1)
                            return content
                                .rotation3DEffect(
                                    .degrees(reduceMotion
                                        ? 0
                                        : ReferenceBrowsePolicy
                                            .tiltDegrees(
                                                phase: phase.value)),
                                    axis: (x: 0, y: 1, z: 0),
                                    perspective: 0.55)
                                .scaleEffect(reduceMotion
                                    ? 1
                                    : ReferenceBrowsePolicy
                                        .tiltScale(phase: phase.value)
                                        * CGFloat(1.03 - 0.03 * amount))
                                .opacity(1 - amount * 0.38)
                        }
                }
            }
            .scrollTargetLayout()
            // 倾斜 / 放大 / 投影的呼吸空间，不被裁。
            .padding(.vertical, 14)
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: $centerID)
        .contentMargins(.horizontal, sideMargin,
                        for: .scrollContent)
    }

    private func tiltedCard(_ entry: NowCarouselEntry,
                            size: CGSize,
                            isCenter: Bool) -> some View {
        let radius = ReferenceBrowsePolicy.cardCornerRadius + 4
        return Button {
            if isCenter {
                if let history = entry.history {
                    resumeEntry = history
                } else {
                    tonightItem = entry.item
                }
            } else {
                withAnimation(.easeInOut(duration: 0.45)) {
                    centerID = entry.id
                }
            }
        } label: {
            ZStack(alignment: .bottomLeading) {
                CachedPosterImage(
                    url: entry.item.pic.flatMap(URL.init(string:)),
                    maxPixel: PosterImageLoader.wallMaxPixel) { image in
                    image.resizable().scaledToFill()
                } placeholder: { MusePosterPlaceholder() }
                .frame(width: size.width, height: size.height)
                .clipped()
                LinearGradient(colors: [.clear,
                                        .black.opacity(0.85)],
                               startPoint: .center, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.item.displayTitle)
                        .font(.system(size: isPad ? 19 : 17,
                                      weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    // 片名下：评分 / 年份 / 类型，
                    // 真实数据才显示，不编造。
                    ReferenceMetaLine(rating: ratingText(entry.item),
                                      year: entry.item.year,
                                      genres: genres(entry.item))
                    if !entry.line.isEmpty {
                        HStack(spacing: 5) {
                            Image(systemName: entry.history == nil
                                  ? "sparkles" : "play.fill")
                                .font(.system(size: 10,
                                              weight: .bold))
                            Text(entry.line)
                                .font(.caption)
                                .lineLimit(1)
                        }
                        .foregroundStyle(.white.opacity(0.88))
                    }
                }
                .padding(14)
                .padding(.bottom,
                         entry.history?.progressFraction == nil
                             ? 0 : 6)
                if let fraction = entry.history?.progressFraction {
                    VStack {
                        Spacer()
                        GeometryReader { geo in
                            Capsule()
                                .fill(Color(red: 1, green: 0.45,
                                            blue: 0.25))
                                .frame(width: geo.size.width
                                       * CGFloat(min(max(fraction, 0), 1)),
                                       height: 3)
                        }
                        .frame(height: 3)
                    }
                }
            }
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: radius,
                                        style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: radius,
                                 style: .continuous)
                    .strokeBorder(.white.opacity(isCenter ? 0.35 : 0.10),
                                  lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.45), radius: 16, y: 8)
        }
        .buttonStyle(.droplet)
        .accessibilityLabel(isCenter
            ? "\(entry.item.displayTitle)，\(entry.line)，点按\(entry.history == nil ? "开播" : "继续播放")"
            : "\(entry.item.displayTitle)，点按滑到中间")
    }

    /// 还没历史也没有推荐候选时的占位卡，
    /// 不留空白大字区。
    private var carouselPlaceholder: some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(
                colors: [Color(red: 0.30, green: 0.16, blue: 0.48),
                         Color(red: 0.13, green: 0.08, blue: 0.24)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: "play.fill")
                    .font(.title.bold())
                    .foregroundStyle(.white)
                Text("还没有在看的")
                    .font(.headline)
                    .foregroundStyle(.white)
                Text("导入订阅、挑一部开播后，继续观看会出现在这里。")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(2)
            }
            .padding(20)
        }
        .frame(height: isPad ? 300 : 240)
        .clipShape(RoundedRectangle(cornerRadius: 20,
                                    style: .continuous))
        .padding(.horizontal, pagePadding)
    }

    // MARK: 紧凑历史列表（双列 / 单列）

    /// 轮播正下方：小横缩略图左、片名 + 集数
    /// 进度 + 评分右，行间细分隔。iPad 横屏
    /// 双列，竖屏与手机单列。
    private func historySection(viewport: CGSize) -> some View {
        let columns = ReferenceBrowsePolicy.listColumns(
            viewport: viewport, isPad: isPad)
        let all = dedupedHistory
        let shown = historyExpanded || historySelecting
            ? all : Array(all.prefix(3))
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                ReferenceShelfHeader(
                    title: "播放历史",
                    subtitle: "\(historyTitleCount) 部")
                Spacer(minLength: 0)
                Button {
                    historySelecting.toggle()
                    if !historySelecting {
                        selectedHistoryTitles = []
                    }
                } label: {
                    Text(historySelecting ? "完成" : "多选")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(.white.opacity(0.14),
                                    in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.droplet)
                .accessibilityLabel(historySelecting
                                    ? "完成多选" : "多选删除历史")
                Button {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        historyExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 3) {
                        Text(historyExpanded ? "收起" : "全部")
                            .font(.subheadline.weight(.semibold))
                        Image(systemName: historyExpanded
                              ? "chevron.up" : "chevron.down")
                            .font(.caption.bold())
                    }
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .contentShape(Capsule())
                }
                .buttonStyle(.droplet)
                .accessibilityLabel(historyExpanded
                                    ? "收起播放历史" : "显示全部播放历史")
            }
            .padding(.horizontal, pagePadding)
            LazyVGrid(
                columns: Array(
                    repeating: GridItem(.flexible(), spacing: 28,
                                        alignment: .top),
                    count: columns),
                alignment: .leading, spacing: 0) {
                ForEach(shown) { entry in
                    historyRow(entry)
                }
            }
            .padding(.horizontal, pagePadding)
            if historySelecting {
                HStack(spacing: 12) {
                    Button {
                        selectedHistoryTitles =
                            selectedHistoryTitles.count == all.count
                            ? [] : Set(all.map(\.item.title))
                    } label: {
                        Text(selectedHistoryTitles.count == all.count
                             ? "取消全选" : "全选")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(.white.opacity(0.14),
                                        in: Capsule())
                    }
                    .buttonStyle(.droplet)
                    Spacer(minLength: 0)
                    Button(role: .destructive) {
                        confirmingHistoryDelete = true
                    } label: {
                        Label("删除 \(selectedHistoryTitles.count) 部",
                              systemImage: "trash")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(selectedHistoryTitles.isEmpty
                                        ? Color.gray.opacity(0.5)
                                        : Color.red.opacity(0.85),
                                        in: Capsule())
                    }
                    .buttonStyle(.droplet)
                    .disabled(selectedHistoryTitles.isEmpty)
                }
                .padding(.horizontal, pagePadding)
                .padding(.top, 8)
            } else if all.count > 3 {
                Button {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        historyExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(historyExpanded
                             ? "收起" : "显示全部 \(all.count) 部")
                        Image(systemName: historyExpanded
                              ? "chevron.up" : "chevron.down")
                            .font(.caption.bold())
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(.white.opacity(0.10),
                                in: RoundedRectangle(cornerRadius: 14,
                                                     style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.droplet)
                .padding(.horizontal, pagePadding)
                .padding(.top, 6)
            }
        }
        .confirmationDialog(
            "删除选中的 \(selectedHistoryTitles.count) 部历史？",
            isPresented: $confirmingHistoryDelete,
            titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                store.removeHistory(titles: selectedHistoryTitles)
                selectedHistoryTitles = []
                historySelecting = false
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("删掉后无法恢复，收藏不受影响。")
        }
        .confirmationDialog(
            "删除《\(swipeDeleteTitle ?? "")》的播放历史？",
            isPresented: Binding(
                get: { swipeDeleteTitle != nil },
                set: { if !$0 { swipeDeleteTitle = nil } }),
            titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                if let title = swipeDeleteTitle {
                    store.removeHistory(titles: [title])
                }
                swipeDeleteTitle = nil
            }
            Button("取消", role: .cancel) {
                swipeDeleteTitle = nil
            }
        } message: {
            Text("删掉后无法恢复，收藏不受影响。")
        }
    }

    private func historyRow(_ entry: HistoryEntry) -> some View {
        HistorySwipeDeleteRow(enabled: !historySelecting) {
            swipeDeleteTitle = entry.item.title
        } content: {
            historyRowContent(entry)
        }
    }

    private func historyRowContent(_ entry: HistoryEntry) -> some View {
        Button {
            if historySelecting {
                if selectedHistoryTitles.contains(entry.item.title) {
                    selectedHistoryTitles.remove(entry.item.title)
                } else {
                    selectedHistoryTitles.insert(entry.item.title)
                }
            } else {
                resumeEntry = entry
            }
        } label: {
            VStack(spacing: 0) {
                HStack(alignment: .center, spacing: 12) {
                    if historySelecting {
                        Image(systemName: selectedHistoryTitles
                                .contains(entry.item.title)
                              ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(selectedHistoryTitles
                                    .contains(entry.item.title)
                                ? Color.red : .white.opacity(0.55))
                    }
                    ReferenceArtwork(
                        posterURL: entry.item.pic
                            .flatMap(URL.init(string:)),
                        backdropURL: nil,
                        size: CGSize(width: isPad ? 118 : 104,
                                     height: isPad ? 66 : 59),
                        maxPixel: 600)
                        .clipShape(RoundedRectangle(
                            cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(entry.item.displayTitle)
                            .font(.system(size: 15,
                                          weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(episodeLine(entry))
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.62))
                            .lineLimit(1)
                        HStack(spacing: 8) {
                            ReferenceMetaLine(
                                rating: ratingText(entry.item),
                                year: entry.item.year,
                                genres: genres(entry.item),
                                compact: true)
                            if let percent = entry.progressPercentText {
                                Text("已看 \(percent)")
                                    .font(.caption2)
                                    .foregroundStyle(
                                        .white.opacity(0.55))
                            }
                        }
                        if let fraction = entry.progressFraction {
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(.white.opacity(0.18))
                                    Capsule()
                                        .fill(Color(red: 1,
                                                    green: 0.45,
                                                    blue: 0.25))
                                        .frame(width: geo.size.width
                                               * CGFloat(min(
                                                   max(fraction, 0),
                                                   1)))
                                }
                            }
                            .frame(height: 3)
                            .padding(.top, 2)
                        }
                    }
                    Spacer(minLength: 0)
                    if !historySelecting {
                        Image(systemName: "play.circle.fill")
                            .font(.title3)
                            .foregroundStyle(.white.opacity(0.75))
                    }
                }
                .padding(.vertical, 10)
                Rectangle()
                    .fill(Color.white.opacity(0.08))
                    .frame(height: 0.5)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                store.toggleFavorite(entry.item)
            } label: {
                Label(store.isFavorite(entry.item)
                      ? "取消收藏" : "收藏",
                      systemImage: store.isFavorite(entry.item)
                          ? "heart.slash" : "heart")
            }
            Button(role: .destructive) {
                store.removeHistory(entry)
            } label: {
                Label("删除这条历史", systemImage: "trash")
            }
        }
        .accessibilityLabel(
            "\(entry.item.displayTitle)，\(episodeLine(entry))，点按继续播放")
    }

    // MARK: 横滑货架（置顶源 / 今晚推荐 / 收藏）

    /// 置顶源：观看历史下面直接露出来并展开
    /// 海报墙，不用先去点播源页找；没置顶源
    /// 时整段不占位。只露前 3 个，右上「更多」
    /// 进二级页看全部。
    @ViewBuilder
    private var pinnedSection: some View {
        if !store.pinnedSites.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    ReferenceShelfHeader(
                        title: "置顶源",
                        subtitle: "\(store.pinnedSites.count) 个")
                    if store.pinnedSites.count > 3 {
                        NavigationLink {
                            PinnedSourcesAllView()
                                .environmentObject(store)
                        } label: {
                            HStack(spacing: 3) {
                                Text("更多")
                                    .font(.subheadline
                                        .weight(.semibold))
                                Image(systemName: "chevron.right")
                                    .font(.caption.bold())
                            }
                            .foregroundStyle(.white.opacity(0.85))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(.white.opacity(0.12),
                                        in: Capsule())
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.droplet)
                        .accessibilityLabel("查看全部置顶源")
                    }
                }
                .padding(.horizontal, pagePadding)
                ForEach(Array(store.pinnedSites.prefix(3))) { site in
                    PinnedSitePosterWall(
                        site: site,
                        warehouseName: store
                            .warehouseName(forSiteKey: site.key))
                        .padding(.horizontal, pagePadding)
                }
            }
        }
    }

    /// 今晚推荐横滑卡排；没历史时轮播本身就是
    /// 今晚推荐，这里不重复一排。
    @ViewBuilder
    private var tonightSection: some View {
        if !dedupedHistory.isEmpty, tonightPicks.count > 1 {
            VStack(alignment: .leading, spacing: 6) {
                ReferenceShelfHeader(title: "今晚推荐",
                                     subtitle: "Muse 按你的口味挑")
                    .padding(.horizontal, pagePadding)
                TonightRecommendationRow(picks: tonightPicks) { item in
                    tonightDestination(item)
                }
            }
        }
    }

    @ViewBuilder
    private var favoritesSection: some View {
        if !store.favorites.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ReferenceShelfHeader(
                    title: "我的收藏",
                    subtitle: "\(store.favorites.count) 部")
                    .padding(.horizontal, pagePadding)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(
                        spacing: ReferenceBrowsePolicy.cardSpacing) {
                        ForEach(store.favorites) { item in
                            NavigationLink {
                                PosterDestinationView(item: item)
                            } label: {
                                ReferencePortraitCard(
                                    title: item.displayTitle,
                                    rating: ratingText(item),
                                    year: item.year,
                                    posterURL: item.pic
                                        .flatMap(URL.init(string:)),
                                    size: ReferenceBrowsePolicy
                                        .portraitCardSize(isPad: isPad))
                            }
                            .buttonStyle(.droplet)
                        }
                    }
                    .padding(.horizontal, pagePadding)
                    .padding(.vertical, 8)
                }
            }
        }
    }

    // MARK: 空状态 / 全部订阅源卡

    @ViewBuilder
    private var subscriptionsSection: some View {
        if store.subscriptions.isEmpty && store.playlists.isEmpty {
            EmptyHint(
                title: "还没有订阅",
                message: "去「设置」导入你自己的 TVBox 订阅或直播列表，Muse One 本身不提供任何内容。"
            )
            .glassCard(cornerRadius: 20)
            .padding(.horizontal, pagePadding)
        } else if !store.subscriptions.isEmpty {
            // 所有仓收进一张「全部订阅源」卡，
            // 界面不摊开；点卡进去看仓，再点仓看源。
            NavigationLink {
                AllSubscriptionsView()
            } label: {
                AllSubscriptionsCard()
            }
            .buttonStyle(.droplet)
            .padding(.horizontal, pagePadding)
        }
    }

    // MARK: 小件

    private func episodeLine(_ entry: HistoryEntry) -> String {
        var parts = [entry.episodeTitle]
        if entry.positionSeconds > 5 {
            parts.append(
                "从 \(WatchTime.text(entry.positionSeconds)) 继续")
        }
        return parts.filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    /// 评分只显示源给的真实分数，0 / 空不编造。
    private func ratingText(_ item: VodItem) -> String? {
        guard let score = item.score?
                .trimmingCharacters(in: .whitespaces),
              let value = Double(score), value > 0 else {
            return nil
        }
        return score
    }

    private func genres(_ item: VodItem) -> [String] {
        guard let typeName = item.typeName else { return [] }
        return typeName
            .components(separatedBy: CharacterSet(
                charactersIn: ",/、| "))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    private func playerDestination(
        _ entry: HistoryEntry) -> some View {
        // 继续观看也走 ResolvePlayView 持有选集状态：
        // 点哪集原地换哪集，不再弹一个小界面盖在旧集
        // 上面（真机反馈）。历史里存的直链可能过期、
        // 又没存请求头，裸播进页直接卡死（2026-12-26
        // 真机）；先按原集重新解析拿新直链+请求头，
        // 解析失败才用旧直链兜底。入口不写死全屏：
        // 手机竖着点海报进上面视频、下面介绍选集的
        // 信息页，横着才全屏。
        ResolvePlayView(
            item: entry.item,
            episode: entry.resumeEpisode,
            initialResolvedURL: entry.episodeURL,
            initialHeaders: entry.headers ?? [:],
            initialEpisodeID: entry.resumeEpisode.id,
            refreshInitialResolved: entry.hasOriginalEpisode
        )
    }

    /// 一键开播：有剧集直达播放，没有先去
    /// 详情补拉选集；看过就续上次那集。
    @ViewBuilder
    private func tonightDestination(_ item: VodItem) -> some View {
        if let episode = store.resumeEpisode(for: item)
            ?? item.defaultFirstEpisode {
            ResolvePlayView(item: item, episode: episode)
        } else {
            PosterDestinationView(item: item)
        }
    }

    /// 拉一页源首页片单补今晚候选，去重后追加；
    /// 拉空 / 重复 / 失败即停，避免自动重试打转。
    private func loadMoreCatalog() async {
        guard !loadingMoreCatalog, !catalogExhausted,
              let site = store.supportedSites.first else { return }
        loadingMoreCatalog = true
        defer { loadingMoreCatalog = false }
        let next = catalogPage + 1
        do {
            let fetched = try await APIClient.catalog(
                site: site, categoryId: nil, page: next)
            let known = Set(catalogCandidates.map(\.id))
            let fresh = fetched.filter { !known.contains($0.id) }
            if fresh.isEmpty {
                catalogExhausted = true
            } else {
                withAnimation(.easeInOut(duration: 0.4)) {
                    catalogCandidates += fresh
                }
                catalogPage = next
            }
        } catch {
            catalogExhausted = true
        }
    }
}

// MARK: - Sources (点播源)

/// 源页：界面不摊开仓和源（太乱）。置顶源直接露在顶部并
/// 展开海报墙，一眼知道源里都有什么视频，海报点开进详情，
/// 点源名进完整海报墙；所有仓收进一张「全部订阅源」卡，
/// 点卡看仓，再点仓看源、点源进海报墙（CatalogView）。
struct SourcesView: View {
    @EnvironmentObject private var store: Store
    @State private var showingAddSubscription = false

    var body: some View {
        NavigationStack {
            Group {
                if store.subscriptions.isEmpty {
                    EmptyHint(title: "还没有仓库",
                              message: "先在「设置」导入 TVBox 订阅，仓库会出现在这里。")
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading,
                                       spacing: DeepSeaBrowse.sectionSpacing(
                                        isPad: PadLayout.isPad)) {
                            // 置顶源直接露在顶部并展开海报墙，
                            // 一眼知道源里都有什么视频。
                            if !store.pinnedSites.isEmpty {
                                sourceSectionTitle(
                                    "置顶源",
                                    detail: "\(store.pinnedSites.count) 个")
                                ForEach(store.pinnedSites) { site in
                                    PinnedSitePosterWall(
                                        site: site,
                                        warehouseName: store
                                            .warehouseName(
                                                forSiteKey: site.key))
                                }
                            }
                            // 所有仓收进一张卡，不在界面上摊开；
                            // 点卡进去看仓（分组也收在里面）。
                            NavigationLink {
                                AllSubscriptionsView()
                            } label: {
                                AllSubscriptionsCard()
                            }
                            .buttonStyle(.droplet)
                        }
                        .padding()
                    }
                }
            }
            .cinemaBackground()
            .navigationTitle("点播源")
            .toolbar {
                Button {
                    showingAddSubscription = true
                } label: {
                    Label("添加订阅", systemImage: "plus")
                }
                NavigationLink {
                    SourceManagementView()
                } label: {
                    Label("管理", systemImage: "slider.horizontal.3")
                }
            }
            .sheet(isPresented: $showingAddSubscription) {
                AddSubscriptionView()
            }
        }
    }

    private func sourceSectionTitle(_ title: String,
                                    detail: String) -> some View {
        // 和首页/发现同一套行标题语言
        CineRowHeader(title: title, subtitle: detail)
            .padding(.horizontal, 4)
    }

}


/// 「全部订阅源」卡：所有仓收进这一张卡，界面只露这一行；
/// 点进去才是仓列表。首页和点播源页共用。
struct AllSubscriptionsCard: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "archivebox.fill")
                .font(.title3)
                .foregroundStyle(Theme.amber)
                .frame(width: 34)
            VStack(alignment: .leading, spacing: 3) {
                Text("全部订阅源")
                    .font(.headline)
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                Text("共 \(store.subscriptions.count) 个仓 · \(store.allSites.count) 个源")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                .font(.caption.bold())
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 16)
        .contentShape(Rectangle())
        .glassCard(cornerRadius: 16)
    }
}

/// 仓列表底部的「更多」：满一屏后下面加这一颗，
/// 点一次再展开一屏，不全部列出。还剩几个写清，
/// 点按当场展开（带动画），不跳页。全部展开后
/// remaining 传 nil，同一颗变「收起」回到一屏。
struct WarehouseMoreButton: View {
    let remaining: Int?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(remaining == nil ? "收起" : "更多")
                    .font(.headline.weight(.semibold))
                if let remaining {
                    Text("还剩 \(remaining) 个仓")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Image(systemName: remaining == nil
                      ? "chevron.up" : "chevron.down")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .contentShape(RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.droplet)
        .glassCard(cornerRadius: 16)
        .accessibilityLabel(remaining.map {
            "更多，还剩 \($0) 个仓"
        } ?? "收起")
    }
}

/// 全部订阅源：点卡进来才看到所有仓。仓两排图片卡
/// （手机两列、iPad 四列左右），背景是打包的真实照片
/// （建筑/风景/美食/人物等，按仓名稳定选一张，同一个仓
/// 每次同一张），仓名白字压左下。置顶的排最前，
/// 右上图钉置顶，长按置顶/源测试/刷新/删除。自建分组
/// 同款图片卡收在下面，不占源页界面。
struct AllSubscriptionsView: View {
    @EnvironmentObject private var store: Store
    @State private var showingAddSubscription = false
    @State private var warehouseToDelete: SubscriptionRecord?
    @State private var warehouseToTest: SubscriptionRecord?
    /// 正在刷新的仓（订阅地址）：菜单里禁用重复刷新，
    /// 卡上压「刷新中…」当场给反馈，不等结果才说话。
    @State private var refreshingWarehouseURLs: Set<String> = []
    @State private var warehouseStatus: [String: String] = [:]
    /// 满一屏 + 更多：先只列满一屏的仓，下面加「更多」，
    /// 点一次加载全部，再点收起。窗口尺寸量出来
    /// 算一屏几张，旋转/分屏跟着变。
    @State private var viewportSize = CGSize(
        width: PadLayout.isPad ? 1180 : 390,
        height: PadLayout.isPad ? 820 : 844)
    @State private var warehouseExpanded = false
    /// 返回高亮：刚检测/刚看过的仓卡放大描边几秒，
    /// 不用记刚才进的是哪个仓。
    @State private var highlightedWarehouseURL: String?
    @State private var highlightedWarehouseLabel = ""
    @State private var lastTestedWarehouseURL: String?

    private var warehousePageSize: Int {
        #if os(tvOS)
        let minCardWidth = 300.0
        #else
        let minCardWidth = PadLayout.isPad ? 248.0 : 160.0
        #endif
        return WarehouseMorePolicy.pageSize(
            viewportWidth: Double(viewportSize.width) - 32,
            viewportHeight: Double(viewportSize.height),
            minCardWidth: minCardWidth,
            reservedHeight: 32)
    }

    private var visibleWarehouses: [SubscriptionRecord] {
        Array(store.subscriptionsPinnedFirst.prefix(
            WarehouseMorePolicy.visibleCount(
                total: store.subscriptionsPinnedFirst.count,
                expanded: warehouseExpanded,
                pageSize: warehousePageSize)))
    }

    /// 仓卡网格列：手机严格两列，iPad/TV 按宽度多列，
    /// 和仓内源背景图卡同一套列宽。
    private var warehouseColumns: [GridItem] {
        #if os(tvOS)
        [GridItem(.adaptive(minimum: 300), spacing: 18)]
        #else
        PadLayout.isPad
            ? [GridItem(.adaptive(minimum: 248), spacing: 16)]
            : [GridItem(.flexible(), spacing: 10),
               GridItem(.flexible(), spacing: 10)]
        #endif
    }

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                LazyVGrid(columns: warehouseColumns, spacing: 10) {
                    ForEach(visibleWarehouses) { record in
                        warehouseCard(record)
                            .id("warehouse-" + record.urlString)
                    }
                }
                if WarehouseMorePolicy.hasMore(
                    total: store.subscriptionsPinnedFirst.count,
                    expanded: warehouseExpanded,
                    pageSize: warehousePageSize) {
                    WarehouseMoreButton(
                        remaining: WarehouseMorePolicy
                            .remainingCount(
                                total: store
                                    .subscriptionsPinnedFirst.count,
                                expanded: warehouseExpanded,
                                pageSize: warehousePageSize)) {
                        withAnimation(.easeInOut(duration: 0.3)) {
                            warehouseExpanded = true
                        }
                    }
                } else if warehouseExpanded {
                    WarehouseMoreButton(remaining: nil) {
                        withAnimation(.easeInOut(duration: 0.3)) {
                            warehouseExpanded = false
                        }
                    }
                }
                if !store.siteGroups.isEmpty {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("分组").font(.title3.weight(.bold))
                        Text("\(store.siteGroups.count) 个")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(.horizontal, 4)
                    .padding(.top, 8)
                    LazyVGrid(columns: warehouseColumns, spacing: 10) {
                        ForEach(store.siteGroups) { group in
                            groupCard(group)
                        }
                    }
                }
            }
            .padding()
        }
        // 返回时把刚检测/刚看过的仓滚到眼前并放大
        // 高亮几秒；在「更多」后面先展开再滚。
        .task(id: store.recentWarehouseMark) {
            await revealRecentWarehouse(proxy: proxy)
        }
        }
        .cinemaBackground()
        // 量窗口尺寸算一屏几张仓卡（满一屏 + 更多）。
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { viewportSize = proxy.size }
                    .onChange(of: proxy.size) { _, size in
                        viewportSize = size
                    }
            }
        }
        .navigationTitle("全部订阅源")
        .toolbar {
            Button {
                showingAddSubscription = true
            } label: {
                Label("添加订阅", systemImage: "plus")
            }
            NavigationLink {
                SourceManagementView()
            } label: {
                Label("管理", systemImage: "slider.horizontal.3")
            }
        }
        .sheet(isPresented: $showingAddSubscription) {
            AddSubscriptionView()
        }
        .sheet(item: $warehouseToTest, onDismiss: {
            // 检测页关掉才记，返回网格立刻高亮这个仓。
            if let url = lastTestedWarehouseURL {
                store.markRecentWarehouse(
                    urlString: url, label: "刚检测")
            }
            lastTestedWarehouseURL = nil
        }) { record in
            NavigationStack {
                DetectSitesView(
                    scopeTitle: "源测试 · \(record.displayName)",
                    scopedSites: store.sites(inWarehouse: record),
                    scopedWarehouseName: record.displayName,
                    autoStart: true,
                    showsCloseButton: true)
            }
        }
        .confirmationDialog("删除这个仓？",
                            isPresented: Binding(
                                get: { warehouseToDelete != nil },
                                set: { if !$0 {
                                    warehouseToDelete = nil
                                } }),
                            titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                if let record = warehouseToDelete {
                    withAnimation {
                        store.removeWarehouse(record)
                    }
                }
                warehouseToDelete = nil
            }
            Button("取消", role: .cancel) {
                warehouseToDelete = nil
            }
        } message: {
            Text("仓里的源会一起移除，之后可以重新导入。")
        }
    }

    /// 一个仓的图片卡：照片背景 + 底部压暗 + 仓名/源数
    /// 白字，右上图钉。点卡进仓看源。
    private func warehouseCard(_ record: SubscriptionRecord)
        -> some View {
        let supported = record.sites.filter(\.isSupported).count
        let pinned = store.isPinned(warehouse: record)
        return NavigationLink {
            WarehouseSourcesView(record: record)
        } label: {
            ZStack(alignment: .bottomLeading) {
                Image(SourceCardArtwork.assetName(
                    siteName: record.displayName,
                    key: record.urlString))
                    .resizable()
                    .scaledToFill()
                // 底部压暗，白字在任何照片上都看得清。
                LinearGradient(
                    colors: [.clear, .black.opacity(0.68)],
                    startPoint: .center, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 2) {
                    Text(record.displayName)
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .shadow(color: .black.opacity(0.55),
                                radius: 3, y: 1)
                    Text(warehouseSummary(record,
                                          supported: supported))
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.88))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .shadow(color: .black.opacity(0.55),
                                radius: 3, y: 1)
                }
                .padding(12)
                // 右下给开关键留位，仓名/源数不被开关压住。
                .padding(.trailing, 52)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .aspectRatio(1.45, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(.white.opacity(0.14),
                                  lineWidth: 1)
            }
            .opacity(store.isEnabled(warehouse: record) ? 1 : 0.55)
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.droplet)
        // 返回高亮：放大 + 亮描边光晕 + 小标，
        // scaleEffect 不挤其它卡，几秒后恢复。
        .scaleEffect(highlightedWarehouseURL == record.urlString
                     ? 1.04 : 1)
        .zIndex(highlightedWarehouseURL == record.urlString
                ? 1 : 0)
        .shadow(color: highlightedWarehouseURL == record.urlString
                ? Theme.amber.opacity(0.55) : .clear,
                radius: 14)
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(
                    Theme.amber,
                    lineWidth: highlightedWarehouseURL
                        == record.urlString ? 3 : 0)
        }
        .overlay(alignment: .top) {
            if highlightedWarehouseURL == record.urlString {
                Text(highlightedWarehouseLabel)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Theme.onAmber)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Theme.amberGradient,
                                in: Capsule())
                    .padding(.top, 8)
            }
        }
        .animation(.easeInOut(duration: 0.3),
                   value: highlightedWarehouseURL)
        .overlay(alignment: .bottomTrailing) {
            WarehousePowerSwitch(
                isOn: store.isEnabled(warehouse: record)) {
                store.setEnabled(
                    !store.isEnabled(warehouse: record),
                    warehouse: record)
            }
            .padding(.trailing, 4)
            .padding(.bottom, 2)
        }
        .overlay(alignment: .topTrailing) {
            Button {
                store.togglePin(warehouse: record)
            } label: {
                Image(systemName: pinned ? "pin.fill" : "pin")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(.black.opacity(0.32), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .padding(8)
            .accessibilityLabel(pinned ? "取消置顶" : "置顶")
        }
        .overlay(alignment: .topLeading) {
            if let status = warehouseStatus[record.urlString] {
                HStack(spacing: 5) {
                    if refreshingWarehouseURLs
                        .contains(record.urlString) {
                        ProgressView()
                            .controlSize(.small)
                            .tint(.white)
                    }
                    Text(status)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(.black.opacity(0.45), in: Capsule())
                .padding(8)
            }
        }
        .contextMenu {
            ForEach(WarehouseSourceMenuAction.allCases,
                    id: \.self) { action in
                Button(role: action == .delete
                       ? .destructive : nil) {
                    handleWarehouseMenu(action, record: record)
                } label: {
                    Label(action.title(
                        pinned: pinned,
                        refreshing: refreshingWarehouseURLs
                            .contains(record.urlString)),
                          systemImage: action
                            .systemImage(pinned: pinned))
                }
                .disabled(action == .refresh
                          && refreshingWarehouseURLs
                            .contains(record.urlString))
            }
        }
    }

    private func revealRecentWarehouse(
        proxy: ScrollViewProxy) async {
        guard let mark = store.recentWarehouseMark,
              RecentVisitHighlight.isActive(
                markedAt: mark.at, now: Date()),
              let index = store.subscriptionsPinnedFirst
                .firstIndex(where: { $0.urlString == mark.key })
        else { return }
        if RecentVisitHighlight.needsExpansion(
            index: index, visibleCount: visibleWarehouses.count) {
            warehouseExpanded = true
        }
        highlightedWarehouseURL = mark.key
        highlightedWarehouseLabel = mark.label
        // 等展开/布局落定再滚，不然滚到旧位置。
        try? await Task.sleep(nanoseconds: 350_000_000)
        guard !Task.isCancelled else { return }
        withAnimation(.easeInOut(duration: 0.35)) {
            proxy.scrollTo("warehouse-" + mark.key,
                           anchor: .center)
        }
        let remaining = RecentVisitHighlight
            .remainingSeconds(markedAt: mark.at, now: Date())
        try? await Task.sleep(nanoseconds: UInt64(
            max(0.1, remaining) * 1_000_000_000))
        guard !Task.isCancelled,
              store.recentWarehouseMark == mark else { return }
        withAnimation(.easeInOut(duration: 0.3)) {
            highlightedWarehouseURL = nil
        }
        store.recentWarehouseMark = nil
    }

    private func handleWarehouseMenu(
        _ action: WarehouseSourceMenuAction,
        record: SubscriptionRecord
    ) {
        switch action {
        case .pin:
            store.togglePin(warehouse: record)
        case .test:
            lastTestedWarehouseURL = record.urlString
            warehouseToTest = record
        case .refresh:
            refreshWarehouse(record)
        case .delete:
            warehouseToDelete = record
        }
    }

    /// 长按仓「刷新」：只刷这一个仓，点了立刻在卡上
    /// 显示刷新中，好了/失败了都在卡上说清，停几秒消失。
    private func refreshWarehouse(_ record: SubscriptionRecord) {
        guard !refreshingWarehouseURLs.contains(record.urlString)
        else { return }
        refreshingWarehouseURLs.insert(record.urlString)
        warehouseStatus[record.urlString] = "刷新中…"
        Task {
            do {
                let updated = try await store
                    .refreshWarehouse(record)
                warehouseStatus[record.urlString] =
                    "已刷新 · \(updated.sites.count) 个源"
            } catch {
                warehouseStatus[record.urlString] =
                    "刷新失败，保留旧数据"
            }
            refreshingWarehouseURLs.remove(record.urlString)
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if !refreshingWarehouseURLs.contains(record.urlString) {
                warehouseStatus[record.urlString] = nil
            }
        }
    }

    /// 自建分组图片卡：和仓卡同款，点进分组看源。
    private func groupCard(_ group: SiteGroup) -> some View {
        NavigationLink {
            GroupDetailView(groupID: group.id)
        } label: {
            ZStack(alignment: .bottomLeading) {
                Image(SourceCardArtwork.assetName(
                    siteName: group.name,
                    key: "group-" + group.id.uuidString))
                    .resizable()
                    .scaledToFill()
                LinearGradient(
                    colors: [.clear, .black.opacity(0.68)],
                    startPoint: .center, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 2) {
                    Text(group.name)
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .shadow(color: .black.opacity(0.55),
                                radius: 3, y: 1)
                    Text("\(store.sites(in: group).count) 个源")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.88))
                        .lineLimit(1)
                        .shadow(color: .black.opacity(0.55),
                                radius: 3, y: 1)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .aspectRatio(1.45, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(.white.opacity(0.14),
                                  lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.droplet)
    }

    private func warehouseSummary(_ record: SubscriptionRecord,
                                  supported: Int) -> String {
        var parts = ["\(record.sites.count) 个源"]
        if supported != record.sites.count {
            parts.append("\(supported) 个可用")
        }
        if !record.lives.isEmpty {
            parts.append("含直播")
        }
        if !store.isEnabled(warehouse: record) {
            parts.append("已关闭")
        }
        return parts.joined(separator: " · ")
    }
}

/// 仓开关键：直接长在仓卡片上（全部订阅源 / 设置订阅源
/// 同款），不用进管理页批量开关。开 = 绿色、关 = 红色
/// （他定过的开关配色），点按当场切换、不进仓。关掉的仓
/// 不出现在点播源和搜索里，数据保留，随时可开回
/// （底层走 store.setEnabled，与批量开关同一份状态）。
struct WarehousePowerSwitch: View {
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button {
            withAnimation(.spring(response: 0.28,
                                  dampingFraction: 0.75)) {
                action()
            }
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule()
                    .fill(isOn ? Color.green
                               : Color.red.opacity(0.85))
                    .frame(width: 46, height: 28)
                    .overlay {
                        Capsule()
                            .strokeBorder(.white.opacity(0.28),
                                          lineWidth: 1)
                    }
                Circle()
                    .fill(.white)
                    .frame(width: 24, height: 24)
                    .padding(2)
                    .shadow(color: .black.opacity(0.3),
                            radius: 2, y: 1)
            }
            // 点击区比开关本体大一圈，手指好点，
            // 且只吃开关这一块，不挡点卡进仓。
            .frame(width: 56, height: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isOn ? "关闭这个仓" : "开启这个仓")
        .accessibilityValue(isOn ? "已开启" : "已关闭")
    }
}

/// 置顶图钉按钮（仓/源行右侧，点按置顶/取消，长按行也有菜单）。
func pinButton(pinned: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
        Image(systemName: pinned ? "pin.fill" : "pin")
            .font(.body)
            .foregroundStyle(pinned ? Color.primary : Color.secondary)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(pinned ? "取消置顶" : "置顶")
}

/// 置顶源海报墙预览缓存：同一源在源页/仓内页来回切不重复
/// 拉首页片单，10 分钟内复用；点「重试」强制刷新。
@MainActor
private final class PinnedPosterCache {
    static let shared = PinnedPosterCache()
    private var entries: [String: (date: Date, items: [VodItem])] = [:]

    func items(forSiteKey key: String) -> [VodItem]? {
        guard let entry = entries[key],
              Date().timeIntervalSince(entry.date) < 600
        else { return nil }
        return entry.items
    }

    func store(_ items: [VodItem], forSiteKey key: String) {
        entries[key] = (Date(), items)
    }

    /// 长按源「刷新」后清掉旧海报，强制重拉首页片单。
    func remove(forSiteKey key: String) {
        entries[key] = nil
    }
}

/// 置顶源卡片：源名 + 横滑海报墙，让人一眼知道这个源里
/// 都有什么视频。海报点开进详情，点源名/「全部」进完整
/// 海报墙（分类 + 续载），图钉取消置顶后卡片收起。
/// 置顶源二级页：全部置顶源海报墙。
struct PinnedSourcesAllView: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                ForEach(store.pinnedSites) { site in
                    PinnedSitePosterWall(
                        site: site,
                        warehouseName: store
                            .warehouseName(forSiteKey: site.key))
                }
                if store.pinnedSites.isEmpty {
                    EmptyHint(title: "还没有置顶源",
                              message: "在订阅源里长按一个源置顶后，会出现在这里。")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
        }
        .background {
            AmbienceSpillBackground(
                ambience: PosterRGB.fallback(
                    forTitle: "置顶源").ambience)
        }
        .navigationTitle("置顶源 \(store.pinnedSites.count) 个")
    }
}

struct PinnedSitePosterWall: View {
    @EnvironmentObject private var store: Store
    let site: Site
    var warehouseName: String?
    /// 返回高亮小标（刚检测/刚看过），nil 不高亮。
    var recentBadge: String?
    @State private var items: [VodItem] = []
    @State private var loading = false
    @State private var error: String?
    @State private var reloadToken = 0
    @State private var showingTest = false
    @State private var confirmingDelete = false
    @State private var refreshing = false
    @State private var status: String?

    /// 横海报 16:9 宽。
    private var posterWidth: CGFloat {
        #if os(tvOS)
        300
        #else
        190
        #endif
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 0) {
                NavigationLink {
                    CatalogView(site: site)
                } label: {
                    header
                }
                .buttonStyle(.droplet)
                pinButton(pinned: store.isPinned(site: site)) {
                    store.togglePin(site: site)
                }
            }
            posterStrip
        }
        .padding(14)
        .glassCard(cornerRadius: 16)
        .scaleEffect(recentBadge == nil ? 1 : 1.02)
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(Theme.amber,
                              lineWidth: recentBadge == nil ? 0 : 3)
        }
        .overlay(alignment: .top) {
            if let recentBadge {
                Text(recentBadge)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Theme.onAmber)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Theme.amberGradient,
                                in: Capsule())
                    .offset(y: -10)
            }
        }
        .animation(.easeInOut(duration: 0.3), value: recentBadge)
        .contextMenu {
            ForEach(WarehouseSourceMenuAction.allCases,
                    id: \.self) { action in
                Button(role: action == .delete
                       ? .destructive : nil) {
                    handleMenu(action)
                } label: {
                    Label(action.title(
                        pinned: store.isPinned(site: site),
                        refreshing: refreshing),
                          systemImage: action.systemImage(
                            pinned: store.isPinned(site: site)))
                }
                .disabled(action == .refresh && refreshing)
            }
        }
        .sheet(isPresented: $showingTest, onDismiss: {
            store.markRecentSite(key: site.key, label: "刚检测")
        }) {
            NavigationStack {
                DetectSitesView(
                    scopeTitle: "源测试 · \(site.name)",
                    scopedSites: [site],
                    scopedWarehouseName: warehouseName
                        ?? store.warehouseName(forSiteKey: site.key),
                    autoStart: true,
                    showsCloseButton: true)
            }
        }
        .confirmationDialog("删除这个源？",
                            isPresented: $confirmingDelete,
                            titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                store.deleteSite(site)
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("会从点播源和搜索里移除，仓刷新也不会加回来；之后可在管理 → 隐藏或显示源里恢复。")
        }
        .task(id: "\(site.key)-\(reloadToken)") {
            await load(force: reloadToken > 0)
        }
    }

    private func handleMenu(_ action: WarehouseSourceMenuAction) {
        switch action {
        case .pin:
            store.togglePin(site: site)
        case .test:
            showingTest = true
        case .refresh:
            refreshSite()
        case .delete:
            confirmingDelete = true
        }
    }

    /// 长按源「刷新」：重拉所在仓 + 清海报缓存重拉片单，
    /// 状态写在副标题里当场可见。
    private func refreshSite() {
        guard !refreshing else { return }
        refreshing = true
        status = "刷新中…"
        Task {
            do {
                _ = try await store.refreshSite(site)
                PinnedPosterCache.shared.remove(forSiteKey: site.key)
                reloadToken += 1
                status = "已刷新"
            } catch {
                status = "刷新失败，保留旧数据"
            }
            refreshing = false
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if !refreshing { status = nil }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "pin.fill")
                .foregroundStyle(Theme.amber)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 3) {
                Text(site.name)
                    .font(.headline)
                    .lineLimit(1)
                    .foregroundStyle(Color.primary)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Text("全部")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            Image(systemName: "chevron.right")
                .font(.caption.bold())
                .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
    }

    private var subtitle: String {
        [status, warehouseName, site.kind.label]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    @ViewBuilder
    private var posterStrip: some View {
        if !items.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 8) {
                    ForEach(items) { item in
                        NavigationLink {
                            PosterDestinationView(item: item)
                        } label: {
                            PosterCard(item: item, landscape: true)
                                .frame(width: posterWidth,
                                       height: posterWidth * 9 / 16)
                        }
                        .buttonStyle(.droplet)
                    }
                }
                .padding(.vertical, 2)
            }
        } else if loading {
            HStack(spacing: 8) {
                ForEach(0..<4, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Color.primary.opacity(0.06))
                        .overlay {
                            Image(systemName: "film")
                                .foregroundStyle(.secondary)
                        }
                        .frame(width: posterWidth,
                               height: posterWidth * 9 / 16)
                }
                Spacer(minLength: 0)
            }
            .accessibilityLabel("海报加载中")
        } else if let error {
            HStack(spacing: 10) {
                Image(systemName: "film")
                    .foregroundStyle(.secondary)
                Text(error)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer()
                Button("重试") { reloadToken += 1 }
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.droplet)
            }
            .padding(.vertical, 8)
        } else {
            Text(site.isSupported
                 ? "这个源暂时没返回海报，点源名进去看看。"
                 : "这个源暂不支持，换个源置顶吧。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(.vertical, 8)
        }
    }

    private func load(force: Bool) async {
        guard site.isSupported else { return }
        if !force, let cached = PinnedPosterCache.shared
            .items(forSiteKey: site.key) {
            items = cached
            return
        }
        loading = true
        error = nil
        defer { loading = false }
        do {
            let fetched = try await APIClient.catalog(
                site: site, categoryId: nil, page: 1)
            var seen = Set<String>()
            let preview = fetched
                .filter { seen.insert($0.id).inserted }
                .prefix(12)
            items = Array(preview)
            PinnedPosterCache.shared.store(items, forSiteKey: site.key)
        } catch is CancellationError {
            return
        } catch {
            if items.isEmpty {
                self.error = "海报没加载出来，点源名进去看看。"
            }
        }
    }
}

/// 源背景图加载：拿源自己首页的第一张海报当卡片背景，
/// 和置顶源海报墙共用同一份 10 分钟缓存，互相预热。
/// 同时最多拉 4 个源，滚过一屏不会一起压上去；
/// 拉失败的源 10 分钟内不再重试，卡片用渐变兜底。
actor SourceCoverLoader {
    static let shared = SourceCoverLoader()
    private var running = 0
    private let limit = 4
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var failedAt: [String: Date] = [:]

    func coverURL(for site: Site) async -> URL? {
        guard site.isSupported else { return nil }
        if let cached = await PinnedPosterCache.shared
            .items(forSiteKey: site.key) {
            return Self.firstPic(in: cached)
        }
        if let failed = failedAt[site.key],
           Date().timeIntervalSince(failed) < 600 {
            return nil
        }
        await acquire()
        if Task.isCancelled {
            release()
            return nil
        }
        do {
            let fetched = try await APIClient.catalog(
                site: site, categoryId: nil, page: 1)
            var seen = Set<String>()
            let preview = fetched
                .filter { seen.insert($0.id).inserted }
                .prefix(12)
            let items = Array(preview)
            await PinnedPosterCache.shared.store(
                items, forSiteKey: site.key)
            release()
            return Self.firstPic(in: items)
        } catch {
            failedAt[site.key] = Date()
            release()
            return nil
        }
    }

    private static func firstPic(in items: [VodItem]) -> URL? {
        for item in items {
            if let pic = item.pic, !pic.isEmpty,
               let url = URL(string: pic) {
                return url
            }
        }
        return nil
    }

    private func acquire() async {
        if running < limit {
            running += 1
            return
        }
        await withCheckedContinuation { waiters.append($0) }
        running += 1
    }

    private func release() {
        running -= 1
        if !waiters.isEmpty {
            waiters.removeFirst().resume()
        }
    }
}

/// 源卡片背景的深海渐变色板：和鲸鱼开场同色系，
/// 按源名稳定取色，海报没拉到时也不空白。
enum SourceCardPalette {
    static let gradients: [(Color, Color)] = [
        (Color(red: 0.03, green: 0.13, blue: 0.26),
         Color(red: 0.05, green: 0.28, blue: 0.45)),   // 鲸鱼深海蓝
        (Color(red: 0.02, green: 0.20, blue: 0.24),
         Color(red: 0.04, green: 0.38, blue: 0.42)),   // 深海青
        (Color(red: 0.10, green: 0.10, blue: 0.30),
         Color(red: 0.22, green: 0.20, blue: 0.48)),   // 靛蓝
        (Color(red: 0.16, green: 0.10, blue: 0.28),
         Color(red: 0.34, green: 0.20, blue: 0.44)),   // 暮紫
        (Color(red: 0.04, green: 0.20, blue: 0.14),
         Color(red: 0.10, green: 0.38, blue: 0.26)),   // 深林绿
        (Color(red: 0.26, green: 0.10, blue: 0.12),
         Color(red: 0.45, green: 0.20, blue: 0.20)),   // 暗红
        (Color(red: 0.24, green: 0.16, blue: 0.06),
         Color(red: 0.46, green: 0.32, blue: 0.12)),   // 暗金棕
        (Color(red: 0.06, green: 0.16, blue: 0.30),
         Color(red: 0.10, green: 0.34, blue: 0.52)),   // 海洋蓝
    ]

    static func index(forKey key: String) -> Int {
        let sum = key.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        return sum % gradients.count
    }

    static func gradient(forKey key: String) -> LinearGradient {
        let pair = gradients[index(forKey: key)]
        return LinearGradient(colors: [pair.0, pair.1],
                              startPoint: .topLeading,
                              endPoint: .bottomTrailing)
    }
}

/// 源背景图卡：宽幅卡片，背景是这个源自己的海报，
/// 源名白字压左下，右上图钉置顶。点卡进完整海报墙。
/// 海报没拉到时是打包的真实照片（建筑/风景/美食/人物等，
/// 按源名语义选，见 SourceCardArtwork），不再全是同一张水印。
struct SourceBackgroundCard: View {
    @EnvironmentObject private var store: Store
    let site: Site
    /// 返回高亮小标（刚检测/刚看过），nil 不高亮。
    var recentBadge: String?
    @State private var coverURL: URL?
    @State private var showingTest = false
    @State private var confirmingDelete = false
    @State private var refreshing = false
    @State private var status: String?
    @State private var coverToken = 0
    #if os(tvOS)
    @Environment(\.isFocused) private var isFocused
    #endif

    var body: some View {
        NavigationLink {
            CatalogView(site: site)
        } label: {
            card
        }
        .buttonStyle(.droplet)
        .scaleEffect(recentBadge == nil ? 1 : 1.04)
        .zIndex(recentBadge == nil ? 0 : 1)
        .shadow(color: recentBadge == nil
                ? .clear : Theme.amber.opacity(0.55),
                radius: 14)
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(Theme.amber,
                              lineWidth: recentBadge == nil ? 0 : 3)
        }
        .overlay(alignment: .top) {
            if let recentBadge {
                Text(recentBadge)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Theme.onAmber)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Theme.amberGradient,
                                in: Capsule())
                    .padding(.top, 8)
            }
        }
        .animation(.easeInOut(duration: 0.3), value: recentBadge)
        .overlay(alignment: .topTrailing) { pinOverlay }
        .overlay(alignment: .bottomTrailing) { hideOverlay }
        .overlay(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 5) {
                if let status {
                    HStack(spacing: 5) {
                        if refreshing {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.white)
                        }
                        Text(status)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(.black.opacity(0.45), in: Capsule())
                }
                // 隐藏/失效小标：隐藏黑白卡标「已隐藏」
                // （测活标「已恢复可用」），失效未隐藏
                // 标「失效」，两者不混淆。
                if let badge = cardStyle.badgeText {
                    Text(badge)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            cardStyle == .failed
                                ? Color.red.opacity(0.75)
                                : cardStyle == .hiddenRecovered
                                ? Theme.amber.opacity(0.9)
                                : Color.black.opacity(0.55),
                            in: Capsule())
                }
            }
            .padding(8)
        }
        .contextMenu {
            ForEach(WarehouseSourceMenuAction.allCases,
                    id: \.self) { action in
                Button(role: action == .delete
                       ? .destructive : nil) {
                    handleMenu(action)
                } label: {
                    Label(action.title(
                        pinned: store.isPinned(site: site),
                        refreshing: refreshing),
                          systemImage: action.systemImage(
                            pinned: store.isPinned(site: site)))
                }
                .disabled(action == .refresh && refreshing)
            }
        }
        .sheet(isPresented: $showingTest, onDismiss: {
            store.markRecentSite(key: site.key, label: "刚检测")
        }) {
            NavigationStack {
                DetectSitesView(
                    scopeTitle: "源测试 · \(site.name)",
                    scopedSites: [site],
                    scopedWarehouseName: store
                        .warehouseName(forSiteKey: site.key),
                    autoStart: true,
                    showsCloseButton: true)
            }
        }
        .confirmationDialog("删除这个源？",
                            isPresented: $confirmingDelete,
                            titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                store.deleteSite(site)
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("会从点播源和搜索里移除，仓刷新也不会加回来；之后可在管理 → 隐藏或显示源里恢复。")
        }
        .task(id: "\(site.key)-\(coverToken)") {
            // 稍等一下再拉：快速滑动时划过的卡不白拉。
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard !Task.isCancelled else { return }
            coverURL = await SourceCoverLoader.shared
                .coverURL(for: site)
        }
    }

    private func handleMenu(_ action: WarehouseSourceMenuAction) {
        switch action {
        case .pin:
            store.togglePin(site: site)
        case .test:
            showingTest = true
        case .refresh:
            refreshSite()
        case .delete:
            confirmingDelete = true
        }
    }

    /// 长按源「刷新」：重拉所在仓拿到源最新定义，
    /// 清海报缓存让卡面背景跟着重拉；状态压在卡上。
    private func refreshSite() {
        guard !refreshing else { return }
        refreshing = true
        status = "刷新中…"
        Task {
            do {
                _ = try await store.refreshSite(site)
                PinnedPosterCache.shared.remove(forSiteKey: site.key)
                coverURL = nil
                coverToken += 1
                status = "已刷新"
            } catch {
                status = "刷新失败，保留旧数据"
            }
            refreshing = false
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if !refreshing { status = nil }
        }
    }

    /// 卡片外观：隐藏整卡黑白压暗，失效明显去色，
    /// 按最近检测结果判定（没测过彩色正常）。
    private var cardStyle: SiteProbe.CardStyle {
        SiteProbe.cardStyle(
            result: store.lastProbeResult(forKey: site.key),
            hidden: store.isHidden(site: site))
    }

    private var card: some View {
        ZStack(alignment: .bottomLeading) {
            background
            // 底部压暗，白字在任何海报上都看得清。
            LinearGradient(
                colors: [.clear, .black.opacity(0.62)],
                startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 2) {
                Text(site.name)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .shadow(color: .black.opacity(0.55),
                            radius: 3, y: 1)
                Text(site.kind.label)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(1)
                    .shadow(color: .black.opacity(0.55),
                            radius: 3, y: 1)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .aspectRatio(1.75, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(.white.opacity(0.14), lineWidth: 1)
        }
        // 隐藏源黑白（saturation 0）略压暗，源名
        // 白字仍可读；失效去色；不支持的类型最暗。
        .saturation(cardStyle.saturation)
        .brightness(cardStyle == .hidden
                    || cardStyle == .hiddenRecovered
                    ? -0.06 : 0)
        .opacity(site.isSupported ? cardStyle.opacity : 0.55)
        #if os(tvOS)
        .scaleEffect(isFocused ? 1.05 : 1)
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(.white,
                              lineWidth: isFocused ? 3 : 0)
        }
        .animation(.easeOut(duration: 0.18), value: isFocused)
        #endif
        .contentShape(RoundedRectangle(cornerRadius: 14))
    }

    @ViewBuilder
    private var background: some View {
        ZStack {
            SourceCardPalette.gradient(forKey: site.key)
            // 兜底照片常驻打底：源自己的海报拉到后淡入盖住它，
            // 没拉到（插件源/失效源）时卡面也是真实照片、不单一。
            Image(SourceCardArtwork.assetName(siteName: site.name,
                                              key: site.key))
                .resizable()
                .scaledToFill()
            if let coverURL {
                CachedPosterImage(url: coverURL,
                                  maxPixel: PosterImageLoader.wallMaxPixel) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Color.clear
                }
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.35), value: coverURL)
    }

    /// 隐藏/显示键：隐藏源黑白沉底，点眼睛恢复；
    /// 检测测活也不擅自显示，由用户点这里决定。
    private var hideOverlay: some View {
        let hidden = store.isHidden(site: site)
        return Button {
            store.toggleHidden(site: site)
        } label: {
            Image(systemName: hidden ? "eye" : "eye.slash")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(.black.opacity(0.32), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .padding(8)
        .accessibilityLabel(hidden
                            ? "显示源 \(site.name)"
                            : "隐藏源 \(site.name)")
    }

    private var pinOverlay: some View {
        Button {
            store.togglePin(site: site)
        } label: {
            Image(systemName: store.isPinned(site: site)
                  ? "pin.fill" : "pin")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(.black.opacity(0.32), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .padding(8)
        .accessibilityLabel(store.isPinned(site: site)
                            ? "取消置顶" : "置顶")
    }
}

/// 源背景图卡网格列：手机两列宽卡，电视四列左右，
/// 和参考的卡片墙一个感觉。
var sourceCardColumns: [GridItem] {
    #if os(tvOS)
    [GridItem(.adaptive(minimum: 300), spacing: 18)]
    #else
    PadLayout.isPad
        ? [GridItem(.adaptive(minimum: 248), spacing: 16)]
        : [GridItem(.adaptive(minimum: 160), spacing: 10)]
    #endif
}

/// 一个仓包含的源：置顶源展开海报墙排最前（一眼知道源里
/// 有什么），其余源是背景图卡网格，点源进完整海报墙。
struct WarehouseSourcesView: View {
    @EnvironmentObject private var store: Store
    let record: SubscriptionRecord
    @State private var showingTest = false
    /// 本仓刚测过：离开仓页返回全部订阅源时，
    /// 仓卡标「刚检测」而不是「刚看过」。
    @State private var didTestWarehouse = false
    @State private var highlightedSiteKey: String?
    @State private var highlightedSiteLabel = ""

    /// 仓的最新记录：长按源/仓「刷新」后 store 里的仓
    /// 已换新（id 也变，按订阅地址认），本页不能还拿着
    /// 进页时的旧快照，不然刷新了界面没变化。
    private var currentRecord: SubscriptionRecord {
        store.subscriptions.first {
            $0.urlString == record.urlString
        } ?? record
    }

    /// 本仓的置顶源（取 store 里的版本，带仓的默认 JAR）。
    private var pinnedSites: [Site] {
        let keys = Set(currentRecord.sites.map(\.key))
        return store.pinnedSites.filter { keys.contains($0.key) }
    }

    private var otherSites: [Site] {
        // 必须带仓的默认 JAR：直接用 record.sites 时 csp_ 源
        // jar 为空，点进去网关回「站点没有 jar 地址」502。
        // 隐藏源也留在仓内：黑白卡沉底、点眼睛恢复，
        // 不再直接消失找不回来。排序按最近检测结果：
        // 可用在上（快靠前、置顶同组最前），未测/
        // 无片单其次，失效在下，隐藏整体最后。
        SiteProbe.displayOrder(
            store.sites(inWarehouse: currentRecord)
                // 置顶源在上方海报墙；置顶又被隐藏的
                // 不进海报墙，落到网格底部黑白可恢复。
                .filter { !store.isPinned(site: $0)
                    || store.isHidden(site: $0) },
            key: \.key,
            result: { store.lastProbeResult(forKey: $0.key) },
            pinnedKeys: store.pinnedSiteKeys,
            hiddenKeys: Set(store.hiddenSiteKeys))
    }

    private var hiddenCount: Int {
        otherSites.filter { store.isHidden(site: $0) }.count
    }

    private var visibleCount: Int {
        pinnedSites.count + otherSites.count
    }

    var body: some View {
        Group {
            if visibleCount == 0 {
                EmptyHint(title: "这个仓没有点播源",
                          message: currentRecord.lives.isEmpty
                              ? "换个仓看看。"
                              : "这个仓只有直播，去「直播」页看。")
            } else {
                ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 12) {
                            Text(hiddenCount > 0
                                 ? "包含 \(visibleCount) 个源 · 隐藏 \(hiddenCount) 个在最后（黑白）"
                                 : "包含 \(visibleCount) 个源，点源看海报墙")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                            Spacer()
                            // 本仓开关键：关掉后这个仓不进
                            // 点播源和搜索，数据保留可开回。
                            WarehousePowerSwitch(
                                isOn: store.isEnabled(
                                    warehouse: currentRecord)) {
                                store.setEnabled(
                                    !store.isEnabled(
                                        warehouse: currentRecord),
                                    warehouse: currentRecord)
                            }
                            // 仓内一键测源：不用长按仓找入口，
                            // 点开只测本仓这批源并自动开测，
                            // 测完能隐藏失效源。
                            Button {
                                showingTest = true
                            } label: {
                                Label("一键测源",
                                      systemImage: "gauge.with.dots.needle.67percent")
                                    .font(.subheadline.weight(.bold))
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 10)
                                    .background(Color.white,
                                                in: Capsule())
                                    .foregroundStyle(.black)
                                    .overlay {
                                        Capsule().strokeBorder(
                                            Color.primary.opacity(0.15))
                                    }
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.droplet)
                        }
                        .padding(.horizontal, 4)
                        ForEach(pinnedSites) { site in
                            PinnedSitePosterWall(
                                site: site,
                                warehouseName: currentRecord.displayName,
                                recentBadge: highlightedSiteKey
                                    == site.key
                                    ? highlightedSiteLabel : nil)
                            .id("site-" + site.key)
                        }
                        LazyVGrid(columns: sourceCardColumns,
                                  spacing: 10) {
                            ForEach(otherSites) { site in
                                SourceBackgroundCard(
                                    site: site,
                                    recentBadge: highlightedSiteKey
                                        == site.key
                                        ? highlightedSiteLabel : nil)
                                .id("site-" + site.key)
                            }
                        }
                    }
                    .padding()
                }
                .task(id: store.recentSiteMark) {
                    await revealRecentSite(proxy: proxy)
                }
                }
            }
        }
        .cinemaBackground()
        .navigationTitle(currentRecord.displayName)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .onDisappear {
            // 离开仓页这一刻记下：返回全部订阅源时
            // 这个仓卡放大高亮，不用记刚才是哪个仓。
            // 进源海报墙也会触发，回来再记一次覆盖。
            store.markRecentWarehouse(
                urlString: currentRecord.urlString,
                label: didTestWarehouse ? "刚检测" : "刚看过")
        }
        .sheet(isPresented: $showingTest, onDismiss: {
            didTestWarehouse = true
        }) {
            NavigationStack {
                DetectSitesView(
                    scopeTitle: "源测试 · \(currentRecord.displayName)",
                    // 一键测源含隐藏/失效源一起测，看复活。
                    scopedSites: store.sites(
                        inWarehouse: currentRecord),
                    scopedWarehouseName: currentRecord.displayName,
                    autoStart: true,
                    showsCloseButton: true)
            }
            .environmentObject(store)
        }
    }

    private func revealRecentSite(
        proxy: ScrollViewProxy) async {
        guard let mark = store.recentSiteMark,
              RecentVisitHighlight.isActive(
                markedAt: mark.at, now: Date()),
              pinnedSites.contains(where: { $0.key == mark.key })
                || otherSites.contains(where: { $0.key == mark.key })
        else { return }
        highlightedSiteKey = mark.key
        highlightedSiteLabel = mark.label
        try? await Task.sleep(nanoseconds: 350_000_000)
        guard !Task.isCancelled else { return }
        withAnimation(.easeInOut(duration: 0.35)) {
            proxy.scrollTo("site-" + mark.key, anchor: .center)
        }
        let remaining = RecentVisitHighlight
            .remainingSeconds(markedAt: mark.at, now: Date())
        try? await Task.sleep(nanoseconds: UInt64(
            max(0.1, remaining) * 1_000_000_000))
        guard !Task.isCancelled,
              store.recentSiteMark == mark else { return }
        withAnimation(.easeInOut(duration: 0.3)) {
            highlightedSiteKey = nil
        }
        store.recentSiteMark = nil
    }
}

// MARK: - Catalog (one source)

struct CatalogView: View {
    @EnvironmentObject private var store: Store
    let site: Site
    @State private var categories: [VodCategory] = []
    @State private var selectedCategory: String?
    @State private var items: [VodItem] = []
    @State private var page = 1
    @State private var loading = false
    @State private var hasMore = true
    @State private var error: String?
    /// 加载超过 8 秒还没回来：明说源响应慢并给重试键，
    /// 不让用户对着骨架以为卡死（2026-12-26 iPad 真机）。
    @State private var slowLoading = false
    /// 请求代次：切分类/重试时旧请求回来不许覆盖新结果。
    @State private var loadGeneration = 0
    @State private var loadTask: Task<Void, Never>?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if !categories.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            categoryChip(name: "全部", id: nil)
                            ForEach(categories) { category in
                                categoryChip(name: category.name, id: category.id)
                            }
                        }
                        .padding(.horizontal)
                    }
                }

                if let error {
                    VStack(spacing: 4) {
                        EmptyHint(title: "加载失败", message: error)
                        retryButton
                    }
                } else if items.isEmpty && loading {
                    // 慢提示放骨架上方：骨架两三行高，
                    // 放下方会被挤出屏外看不见。
                    if slowLoading {
                        VStack(spacing: 10) {
                            Text("这个源响应慢，还在等它回话…")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            retryButton
                        }
                        .frame(maxWidth: .infinity)
                    }
                    PosterWallSkeleton(label: "海报加载中…")
                } else if items.isEmpty {
                    EmptyHint(title: "这里还没有内容", message: "换个分类试试。")
                } else {
                    LazyVGrid(columns: posterColumns, spacing: 6) {
                        ForEach(Array(items.enumerated()),
                                id: \.element.id) { index, item in
                            NavigationLink {
                                PosterDestinationView(item: item)
                            } label: {
                                PosterCard(item: item)
                            }
                            .buttonStyle(.droplet)
                            .onAppear {
                                // 接近墙底自动续载，不用手动点
                                if index >= items.count - 6, hasMore,
                                   !loading {
                                    startLoad(page: page + 1)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 6)
                    if loading {
                        PosterWallSkeleton(label: "海报加载中…",
                                           compact: true)
                    }
                }
            }
            .padding(.vertical)
        }
        .cinemaBackground()
        .navigationTitle(site.name)
        .onDisappear {
            // 返回仓内源列表时这个源卡放大高亮。
            store.markRecentSite(key: site.key, label: "刚看过")
            // 离开就掐掉在飞的请求，不占带宽等慢源。
            loadTask?.cancel()
        }
        .task {
            guard site.isSupported else {
                error = PluginError.unsupportedKind(site.kind, site.name)
                    .localizedDescription
                return
            }
            // 分类与第一页片单并行拉：旧版串行，慢源光
            // 分类就等 20 秒×重试，片单还没开始拉，
            // 骨架一挂一两分钟像卡死。谁先回来谁先上屏。
            async let fetchedCategories =
                try? await APIClient.categories(site: site)
            startLoad(page: 1)
            categories = await fetchedCategories ?? []
        }
    }

    private var retryButton: some View {
        Button {
            startLoad(page: 1)
        } label: {
            Label("重新加载", systemImage: "arrow.clockwise")
                .font(.subheadline.weight(.bold))
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .background(Theme.amberGradient, in: Capsule())
                .foregroundStyle(Theme.onAmber)
                .contentShape(Capsule())
        }
        .buttonStyle(.droplet)
    }

    private func categoryChip(name: String, id: String?) -> some View {
        Button(name) {
            selectedCategory = id
            startLoad(page: 1)
        }
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, 15).padding(.vertical, 8)
        .background(selectedCategory == id ? AnyShapeStyle(Theme.amberGradient)
                                           : AnyShapeStyle(Color.primary.opacity(0.05)),
                    in: Capsule())
        .foregroundStyle(selectedCategory == id ? Theme.onAmber : .primary)
        .buttonStyle(.droplet)
    }

    /// 发起一次加载：先掐掉上一次在飞的请求（切分类/
    /// 重试时旧慢请求不再占带宽、回来也不覆盖新结果）。
    private func startLoad(page newPage: Int) {
        loadTask?.cancel()
        loadGeneration += 1
        let generation = loadGeneration
        loadTask = Task { await load(page: newPage,
                                     generation: generation) }
    }

    private func load(page newPage: Int, generation: Int) async {
        loading = true
        slowLoading = false
        error = nil
        // 8 秒还没回来就明说慢并露重试键，不假死。
        let slowTimer = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            if generation == loadGeneration, loading {
                slowLoading = true
            }
        }
        defer {
            slowTimer.cancel()
            if generation == loadGeneration {
                loading = false
                slowLoading = false
            }
        }
        do {
            let fetched = try await APIClient.catalog(
                site: site, categoryId: selectedCategory, page: newPage
            )
            guard generation == loadGeneration,
                  !Task.isCancelled else { return }
            if newPage == 1 {
                items = fetched
                hasMore = !fetched.isEmpty
            } else {
                let known = Set(items.map(\.id))
                let fresh = fetched.filter { !known.contains($0.id) }
                items += fresh
                hasMore = !fresh.isEmpty
            }
            page = newPage
        } catch {
            // 自己掐掉的旧请求不报失败、不动新状态。
            guard generation == loadGeneration,
                  !Task.isCancelled else { return }
            if newPage == 1 {
                self.error = error.localizedDescription
            } else {
                hasMore = false
            }
        }
    }
}

/// Episode cell with a clear tvOS remote-focus state: amber fill,
/// dark text and a slight zoom so focus is obvious from the sofa.
struct EpisodeChip: View {
    let title: String
    var watchState: EpisodeWatchState = .unwatched
    @Environment(\.isFocused) private var focused

    private var watchStateColor: Color {
        switch watchState {
        case .finished: return .green
        case .inProgress: return Theme.amber
        case .unwatched: return .secondary
        }
    }

    var body: some View {
        VStack(spacing: 2) {
            Text(title)
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .fontWeight(focused ? .bold : .semibold)
            Text(watchState.label)
                .font(.caption2.weight(.bold))
                .foregroundStyle(focused ? .black.opacity(0.7)
                                 : watchStateColor)
        }
            .foregroundStyle(focused ? .black : .primary)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 6)
            .padding(.vertical, 15)
            .background {
                if focused {
                    RoundedRectangle(cornerRadius: 14)
                        .fill(Theme.amberGradient)
                } else {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(.thinMaterial)
                        .overlay(RoundedRectangle(cornerRadius: 10)
                            .fill(Theme.isLight
                                  ? Color.white.opacity(0.45)
                                  : Color.white.opacity(0.06)))
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 10)
                .strokeBorder(focused ? Theme.amber
                              : watchState == .unwatched
                                ? Color.primary.opacity(0.05)
                                : watchStateColor.opacity(0.6),
                              lineWidth: focused ? 2 : 1))
            #if os(tvOS)
            .scaleEffect(focused ? 1.07 : 1)
            .shadow(color: focused ? Theme.amber.opacity(0.65) : .clear,
                    radius: focused ? 14 : 0, y: 5)
            .animation(.spring(response: 0.25, dampingFraction: 0.8),
                       value: focused)
            #endif
    }
}

// MARK: - Detail & episodes


// MARK: - 详情上滑浮层（按上滑效果图定版）
// 上半海报/预告收小，片名留在浮层上方；下半深炭紫
// 浮层盖上来：把手、简介、按钮排、选集、相关推荐。
// 发现详情（找片源页）与源详情共用同一套，不再一处
// 改了另一处还是旧样子（真机反馈：详情没改）。

enum DetailSheetPolicy {
    /// 浮层占屏高比例（效果图约下半截六成）。
    static let expandedFraction: CGFloat = 0.60
    /// 上滑/下滑过这个距离才展开/收起，不误触。
    static let dragThreshold: CGFloat = 60
    static func shouldExpand(translationHeight: CGFloat) -> Bool {
        translationHeight < -dragThreshold
    }
    static func shouldCollapse(translationHeight: CGFloat) -> Bool {
        translationHeight > dragThreshold
    }
    /// 浮层底色：深炭紫，和货架面同一家。
    static let panelColor = Color(
        red: 0.07, green: 0.06, blue: 0.11)
}

struct DetailSheetPanel<Content: View>: View {
    let height: CGFloat
    let dragOffset: CGFloat
    var onHandleDrag: (CGFloat) -> Void
    var onHandleDragEnd: (CGFloat) -> Void
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(.white.opacity(0.35))
                .frame(width: 56, height: 5)
                .padding(.top, 10)
                .padding(.bottom, 6)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                #if !os(tvOS)
                .gesture(
                    DragGesture(minimumDistance: 8)
                        .onChanged {
                            onHandleDrag($0.translation.height)
                        }
                        .onEnded {
                            onHandleDragEnd($0.translation.height)
                        })
                #endif
                .accessibilityLabel("下滑收起详情")
            ScrollView {
                content()
                    .frame(maxWidth: PadLayout.isPad
                           ? 980 : .infinity,
                           alignment: .leading)
                    .padding(.horizontal, PadLayout.isPad
                             ? MuseDesign.pagePaddingPad
                             : MuseDesign.pagePaddingPhone)
                    .padding(.bottom, 28)
                    .frame(maxWidth: .infinity,
                           alignment: .center)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .background(
            DetailSheetPolicy.panelColor,
            in: UnevenRoundedRectangle(
                topLeadingRadius: 28, topTrailingRadius: 28,
                style: .continuous))
        .shadow(color: .black.opacity(0.5), radius: 24, y: -8)
        .offset(y: dragOffset)
        .environment(\.colorScheme, .dark)
        .foregroundStyle(.white)
    }
}

/// 选集小格：当前集白底黑字，其余深色玻璃格，
/// 看过的集名带一点金（效果图 1 白、2-7 深、… 展开）。
struct DetailEpisodeChip: View {
    let label: String
    let selected: Bool
    var watchState: EpisodeWatchState = .unwatched

    private var watchStateColor: Color {
        switch watchState {
        case .finished: return .green
        case .inProgress: return Theme.amber
        case .unwatched: return .white.opacity(0.55)
        }
    }

    var body: some View {
        VStack(spacing: 2) {
            Text(label)
                .font(.headline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(selected ? .black : .white)
            Text(watchState.label)
                .font(.caption2.weight(.bold))
                .foregroundStyle(selected
                                 && watchState == .unwatched
                                 ? Color.gray : watchStateColor)
        }
            .frame(minWidth: 56)
            .padding(.horizontal, 10)
            .padding(.vertical, 13)
            .background(
                selected ? Color.white
                    : Color.white.opacity(0.10),
                in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12)
                .strokeBorder(.white.opacity(0.18), lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 12))
    }
}

/// 详情按钮排：白色主按钮 + 玻璃次按钮（效果图同款）。
struct DetailGlassButton: View {
    let title: String
    var systemImage: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage)
                }
                Text(title).fontWeight(.semibold)
            }
            .font(.headline)
            .foregroundStyle(.white)
            .padding(.horizontal, 22)
            .padding(.vertical, 13)
            .background(Color.white.opacity(0.10),
                        in: Capsule())
            .overlay(Capsule().strokeBorder(
                .white.opacity(0.22), lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.droplet)
    }
}

/// 详情 A 版（2026-12-26 用户选定）：上大海报/预告，
/// 下边剧集+介绍（和手机竖版信息区同一套），整页上下滑，
/// 不再整屏海报 + 上滑浮层。纯逻辑，单测覆盖。
enum DetailLayoutPolicy {
    /// 头图正常尺寸走共用 DetailHeroLayout：横图
    /// 16:9，竖海报限高完整露出，不再整屏放大。
    static func heroSize(width: CGFloat, height: CGFloat,
                         isPad: Bool,
                         hasBackdrop: Bool) -> CGSize {
        DetailHeroLayout.mediaSize(
            width: width, height: height,
            isPad: isPad, hasBackdrop: hasBackdrop)
    }
    static func heroHeight(width: CGFloat, height: CGFloat,
                           isPad: Bool,
                           hasBackdrop: Bool = false) -> CGFloat {
        heroSize(width: width, height: height,
                 isPad: isPad,
                 hasBackdrop: hasBackdrop).height
    }
}

/// 已知源点海报恢复直达播放，不先全网搜源；
/// 搜索只作换源。发现等未知源（无对应站点）
/// 才进手动选源列表，点哪个源播哪个。tvOS 保持详情。
struct PosterDestinationView: View {
    @EnvironmentObject private var store: Store
    let item: VodItem

    var body: some View {
        #if os(iOS)
        if store.site(forKey: item.siteKey) != nil {
            DirectPortraitPlayView(item: item)
        } else {
            // 未知源也直达现在播放：后台搜源，
            // 本页底部纯文字选源，不再进搜源页
            // （2026-12-27 用户定）。
            DirectPortraitPlayView(
                item: item,
                discoverContext: SourceSearchContext(
                    title: item.displayTitle,
                    poster: item.pic,
                    year: item.year,
                    rating: item.score,
                    overview: item.content))
        }
        #else
        DetailView(item: item)
        #endif
    }
}

/// 手机竖屏点海报的直达页：自动补详情、选续播集/
/// 第一集进 ResolvePlayView 竖屏播放；补不到选集
/// 就停在本页，上头图下信息选集，状态明说，
/// 换源行照常可找其他片源，不退回纯详情。
struct DirectPortraitPlayView: View {
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @State var item: VodItem
    @State private var episode: Episode?
    @State private var status: String
    @State private var loading = true
    /// 进页只露海报+播放键，不解析播放地址；
    /// 亲手点播放（或选集/换源）才解析起播
    /// （2026-12-27 用户定版）。手动选源点进来的
    /// 例外：点源本身就是点播，进页直接准备
    /// 选中源的画面，不再多点一次播放键。
    @State private var userRequestedPlayback: Bool

    /// 返回动作（手动选源进来回选源页继续搜源）。
    var onBack: (() -> Void)? = nil
    /// 发现页直达：带片目信息进来，后台搜源，
    /// 本页底部纯文字行手动选源（无缩略图，
    /// 不抢线路，2026-12-27 用户定）。
    var discoverContext: SourceSearchContext? = nil
    @State private var discoverPlaceholder: VodItem?
    @State private var discoverPicked = false
    @State private var discoverResults: [VodItem] = []
    @State private var discoverRelated: [VodItem] = []
    @State private var discoverElapsed: [String: Double] = [:]
    @State private var discoverSearching = false
    @State private var discoverSearched = 0
    @State private var discoverTotal = 0
    @State private var discoverPrefetched = Set<String>()
    @State private var discoverPrefetchTasks:
        [Task<Void, Never>] = []
    @State private var discoverShowRelated = false
    /// 前 30 个源先搜（按测速/可用排序），
    /// 剩余源留着，用户点继续搜索才搜，
    /// 不一上来全冲抢带宽。
    @State private var discoverRemaining: [Site] = []
    @State private var discoverSearchTask: Task<Void, Never>?
    /// 线路探测状态（点源后列全部线路，能播的
    /// 播、不能播的不硬播，2026-12-27 用户定）。
    enum LineProbeState: Equatable {
        case probing
        case available(Int)
        case unavailable
        case needsResolve
    }
    @State private var lineStates: [String: LineProbeState] = [:]
    @State private var lineProbeTask: Task<Void, Never>?

    init(item: VodItem, autoPlayOnEntry: Bool = false,
         onBack: (() -> Void)? = nil,
         discoverContext: SourceSearchContext? = nil) {
        self.onBack = onBack
        self.discoverContext = discoverContext
        _item = State(initialValue: item)
        _discoverPlaceholder = State(
            initialValue: discoverContext == nil
                ? nil : item)
        _userRequestedPlayback = State(
            initialValue: autoPlayOnEntry)
        _status = State(initialValue: discoverContext != nil
            ? "选一个源播放" : (autoPlayOnEntry
            ? "正在准备选中源…" : "点播放开始"))
    }
    @State private var showAssistant = false
    @State private var trailerMuted = true
    @State private var trailerPlaying = false

    var body: some View {
        Group {
            if let episode {
                ResolvePlayView(
                    item: item, episode: episode,
                    autoPlayOnEntry: userRequestedPlayback,
                    manualLineOnly: discoverContext != nil
                        && discoverPicked,
                    onSwitchLine: discoverContext != nil
                        && discoverPicked
                        ? { backToLines() } : nil,
                    onBack: discoverContext != nil
                        && discoverPicked
                        ? { backToDiscoverSources() }
                        : onBack)
            } else {
                waitingBody
            }
        }
        .sheet(isPresented: $showAssistant) {
            AIChatView().environmentObject(store)
        }
        .task {
            if discoverContext != nil, !discoverPicked {
                loading = false
                startDiscoverSearch()
            } else {
                await loadAndStart(item)
            }
        }
        .onDisappear {
            discoverSearchTask?.cancel()
            lineProbeTask?.cancel()
            discoverPrefetchTasks.forEach { $0.cancel() }
            discoverPrefetchTasks = []
        }
    }

    private var waitingBody: some View {
        GeometryReader { geo in
            let mediaSize = DetailHeroLayout.mediaSize(
                width: geo.size.width,
                height: geo.size.height,
                isPad: PadLayout.isPad, hasBackdrop: false)
            let trailerSize = DetailHeroLayout.trailerSize(
                mediaSize: mediaSize)
            ScrollView {
                VStack(spacing: 0) {
                    ZStack(alignment: .top) {
                        ZStack {
                            Color.black
                            CachedPosterImage(
                                url: item.pic.flatMap(
                                    URL.init(string:)),
                                maxPixel: PosterImageLoader
                                    .heroMaxPixel
                            ) { image in
                                CineHeroImage(
                                    image: image,
                                    width: mediaSize.width,
                                    height: mediaSize.height,
                                    mode: .posterFit)
                            } placeholder: {
                                MusePosterPlaceholder()
                                    .frame(
                                        width: mediaSize.width,
                                        height: mediaSize.height)
                            }
                            // 等点播放时预告也不自动播，
                            // 不抢带宽、不盖播放键。
                            HeroTrailerOverlay(
                                title: item.displayTitle,
                                year: item.year,
                                isActive: false,
                                muted: trailerMuted,
                                contentMode: .fit
                            ) { _, playing in
                                trailerPlaying = playing
                            }
                            .frame(width: trailerSize.width,
                                   height: trailerSize.height)
                            .clipped()
                        }
                        .frame(width: mediaSize.width,
                               height: mediaSize.height)
                        .clipped()
                        .overlay {
                            if !userRequestedPlayback {
                                Button {
                                    requestPlaybackFromWaiting()
                                } label: {
                                    Image(systemName: "play.fill")
                                        .font(.system(
                                            size: 30,
                                            weight: .bold))
                                        .foregroundStyle(.white)
                                        .frame(width: 76,
                                               height: 76)
                                        .background(
                                            Color.black
                                                .opacity(0.45),
                                            in: Circle())
                                        .overlay(Circle()
                                            .strokeBorder(
                                                .white.opacity(0.35),
                                                lineWidth: 1))
                                        .contentShape(Circle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("播放")
                            }
                        }
                        HStack {
                            Button {
                                if let onBack { onBack() }
                                else { dismiss() }
                            } label: {
                                Image(systemName: "chevron.left")
                                    .font(.headline
                                        .weight(.bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 44,
                                           height: 44)
                                    .background(
                                        Color.black
                                            .opacity(0.38),
                                        in: Circle())
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("返回")
                            Spacer()
                            if trailerPlaying {
                                HeroTrailerMuteButton(
                                    muted: $trailerMuted)
                            }
                        }
                        .padding(.horizontal,
                                 MuseDesign.pagePaddingPhone)
                        .padding(.top, 54)
                    }
                    HStack(spacing: 10) {
                        if loading && userRequestedPlayback {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.white)
                        }
                        Text(status)
                            .font(.subheadline
                                .weight(.semibold))
                            .foregroundStyle(.white)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 14)
                    .background(Color(red: 0.05,
                                      green: 0.20,
                                      blue: 0.23))
                    if discoverContext != nil,
                       !discoverPicked {
                        discoverSourceSection
                    }
                    if discoverContext != nil,
                       discoverPicked,
                       !item.episodeGroups.isEmpty {
                        lineSection
                    }
                    PortraitPlayerInfo(
                        item: item,
                        currentEpisode: nil,
                        isFavorite: store.isFavorite(item),
                        onSelectEpisode: { selected in
                            // 亲手选集就是点播，但不能绕过
                            // 线路探测：测不通的线不硬播，
                            // 选定后其他后台全停独占网速。
                            if discoverContext != nil,
                               discoverPicked,
                               lineStates[lineKey(
                                   selected.sourceName,
                                   selected)] == .unavailable {
                                status = "这条线路测不通 · 选一条能播的"
                                return
                            }
                            startPlaying(selected)
                        },
                        onSwitchSourceItem: {
                            picked, pickedEpisode in
                            switchSource(
                                to: picked,
                                episode: pickedEpisode)
                        },
                        onDownload: {
                            status = "还没找到可播放的源，"
                                + "换个源再试"
                        },
                        onToggleFavorite: {
                            store.toggleFavorite(item)
                        },
                        onAssistant: {
                            showAssistant = true
                        })
                }
            }
            .background(Color(red: 0.03, green: 0.13,
                              blue: 0.15))
        }
        .ignoresSafeArea()
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        #endif
    }

    /// 发现直达的源列表：纯文字行，源名+
    /// 分辨率/备注，无缩略图不抢线路。
    private var discoverRanked: [VodItem] {
        AutoSourcePicker.ranked(
            discoverShowRelated
                ? discoverRelated : discoverResults,
            elapsedBySiteKey: discoverElapsed)
    }

    private var discoverSourceSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text("选一个源播放")
                    .font(.headline.weight(.bold))
                if discoverSearching {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white)
                    Text(discoverTotal > 0
                         ? "已搜 \(discoverSearched)/\(discoverTotal) · 已找到 \(discoverRanked.count) 个"
                         : "正在找源…")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.75))
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            if discoverRanked.isEmpty {
                Text(discoverSearching
                     ? "找到源会列在这里，点哪个播哪个"
                     : (!discoverShowRelated
                        && !discoverRelated.isEmpty
                        ? "没有同名片源" : "没有找到片源"))
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.8))
                    .padding(.horizontal, 18)
                    .padding(.bottom, 18)
            } else {
                ForEach(Array(discoverRanked.enumerated()),
                        id: \.element.id) { index, source in
                    Button {
                        pickDiscoverSource(source)
                    } label: {
                        HStack(spacing: 10) {
                            Text(source.siteName)
                                .font(.subheadline
                                    .weight(.semibold))
                                .lineLimit(1)
                            Spacer(minLength: 0)
                            if let resolution = AutoSourcePicker
                                .resolutionLabel(source) {
                                Text(resolution)
                                    .font(.footnote)
                                    .foregroundStyle(
                                        .white.opacity(0.8))
                            } else if let remarks = source.remarks,
                                      !remarks.isEmpty {
                                Text(remarks)
                                    .font(.footnote)
                                    .foregroundStyle(
                                        .white.opacity(0.8))
                                    .lineLimit(1)
                            }
                            Image(systemName: "chevron.right")
                                .font(.footnote.bold())
                                .foregroundStyle(
                                    .white.opacity(0.5))
                        }
                        .padding(.horizontal, 18)
                        .frame(height: 48)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if index < discoverRanked.count - 1 {
                        Divider()
                            .overlay(.white.opacity(0.15))
                            .padding(.leading, 18)
                    }
                }
            }
            if !discoverSearching,
               !discoverRemaining.isEmpty {
                Button("继续搜索剩余 \(discoverRemaining.count) 个源") {
                    startDiscoverSearch(
                        preserveResults: true,
                        continueRemaining: true)
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white.opacity(0.9))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }
            if !discoverSearching,
               !discoverRelated.isEmpty {
                Button(discoverShowRelated
                       ? "同名结果" : "相关结果") {
                    discoverShowRelated.toggle()
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white.opacity(0.9))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }
        }
        .foregroundStyle(.white)
        .background(Color(red: 0.05, green: 0.20,
                          blue: 0.23))
    }

    private func startDiscoverSearch(
        preserveResults: Bool = false,
        continueRemaining: Bool = false
    ) {
        guard let context = discoverContext else { return }
        // 返回源列表时前 30 已搜完、剩余还没搜：
        // 不自动冲剩余，等用户点继续搜索。
        if preserveResults, !continueRemaining,
           !discoverRemaining.isEmpty,
           !discoverResults.isEmpty {
            discoverSearching = false
            return
        }
        discoverSearchTask?.cancel()
        let priorityKeys = store.pinnedSiteKeys
            + (store.customSearchOrder
               ? store.searchOrderKeys : [])
        let sites: [Site]
        if continueRemaining {
            sites = discoverRemaining
            discoverRemaining = []
        } else {
            // 先搜前 30 个：置顶优先，其次上次
            // 真搜到同名且快的源（测速/可用排序）。
            let waves = SourceSearchPolicy.waves(
                store.supportedSites.filter {
                    $0.searchable != 0
                },
                priorityKeys: priorityKeys,
                records: SourceSearchMemory.load())
            sites = waves.first
            discoverRemaining = waves.rest
        }
        guard !sites.isEmpty else {
            discoverSearching = false
            return
        }
        discoverSearching = true
        if !preserveResults {
            discoverResults = []
            discoverRelated = []
            discoverPrefetched = []
        }
        discoverSearched = 0
        discoverTotal = sites.count
        discoverShowRelated = false
        let mergeExisting = preserveResults
        discoverSearchTask = Task { @MainActor in
            let found = await SearchEngine.searchPrecise(
                sites: sites,
                title: context.title,
                deadlineSeconds: continueRemaining
                    ? 20 : 12,
                earlyExactCount: continueRemaining
                    ? Int.max : 20,
                skipRestWhenEnough: !continueRemaining,
                prioritySiteKeys: priorityKeys,
                onProgress: { searched, total, _ in
                    if !Task.isCancelled {
                        discoverSearched = searched
                        discoverTotal = total
                    }
                }
            ) { exact, related, elapsed in
                if !Task.isCancelled {
                    if mergeExisting {
                        discoverResults = exact
                            + discoverResults.filter { old in
                                !exact.contains {
                                    $0.id == old.id
                                }
                            }
                        discoverRelated = related
                            + discoverRelated.filter { old in
                                !related.contains {
                                    $0.id == old.id
                                }
                            }
                        discoverElapsed.merge(elapsed) {
                            _, new in new
                        }
                    } else {
                        discoverResults = exact
                        discoverRelated = related
                        discoverElapsed = elapsed
                    }
                    prefetchTopDetails(discoverResults)
                }
            }
            if !Task.isCancelled {
                if mergeExisting {
                    discoverResults = found.exact
                        + discoverResults.filter { old in
                            !found.exact.contains {
                                $0.id == old.id
                            }
                        }
                    discoverRelated = found.related
                        + discoverRelated.filter { old in
                            !found.related.contains {
                                $0.id == old.id
                            }
                        }
                    discoverElapsed.merge(
                        found.elapsedBySiteKey) { _, new in
                        new
                    }
                } else {
                    discoverResults = found.exact
                    discoverRelated = found.related
                    discoverElapsed = found.elapsedBySiteKey
                }
                discoverSearching = false
            }
        }
    }

    /// 源一到就后台预热前 3 个源的详情选集，
    /// 点源时直接命中缓存，不再串行等详情。
    private func prefetchTopDetails(_ exact: [VodItem]) {
        for source in exact.prefix(3)
        where discoverPrefetched.insert(source.id).inserted {
            guard let site = store.site(
                forKey: source.siteKey) else { continue }
            let task = Task.detached(priority: .utility) {
                // 详情+第一集地址一起预热：点源点
                // 播放命中缓存直接播，不再串行等
                // 解析。不同源并行，同一源只预热
                // 一次（discoverPrefetched 去重），
                // 不堵正式解析的插件队列。
                var full = source
                if full.episodeGroups.isEmpty,
                   let detail = await APIClient
                       .detailWithDeadline(
                           site: site, vodId: source.vodId) {
                    full = detail
                }
                guard !Task.isCancelled,
                      let first = full.defaultFirstEpisode
                else { return }
                _ = try? await APIClient.resolvePlay(
                    site: site, flag: first.sourceName,
                    episodeURL: first.urlString)
            }
            discoverPrefetchTasks.append(task)
        }
    }

    /// 点源立刻停搜，进手动点播闸门：
    /// 只补详情选集，点播放键才解析。
    private func pickDiscoverSource(_ source: VodItem) {
        // 进播放全停后台：搜源、预热都停，
        // 网速全给当前片。
        discoverSearchTask?.cancel()
        discoverPrefetchTasks.forEach { $0.cancel() }
        discoverPrefetchTasks = []
        discoverSearching = false
        discoverPicked = true
        userRequestedPlayback = false
        episode = nil
        item = source
        lineStates = [:]
        status = "正在列线路…"
        Task { await loadAndStart(source) }
    }

    /// 播放页返回回本页源列表，已找到的源
    /// 保留，继续搜没搜完的。
    private func backToDiscoverSources() {
        episode = nil
        lineProbeTask?.cancel()
        lineStates = [:]
        discoverPicked = false
        userRequestedPlayback = false
        if let discoverPlaceholder {
            item = discoverPlaceholder
        }
        status = "选一个源播放"
        startDiscoverSearch(preserveResults: true)
    }

    /// 播不了回线路列表亲手换一条，不自动
    /// 硬播其他线（2026-12-27 用户定）。
    private func backToLines() {
        episode = nil
        userRequestedPlayback = false
        status = "选一条线路播放"
        startLineProbes(item)
    }

    /// 点中心播放键才算点播。线路已列出时等同
    /// 亲手点默认 m3u8 线：同步选集、停探测/
    /// 搜源/预热直接进播放，不再绕 loadAndStart
    /// 重走补详情/选线（1991 真机：点 ffm3u8
    /// 能播、点中心键卡死，两条路径不一致）。
    /// 选集还没补到才记下意图等补详情。
    private func requestPlaybackFromWaiting() {
        if discoverContext != nil, !discoverPicked {
            status = "先选下面一个源"
            return
        }
        if episode == nil, !item.episodeGroups.isEmpty {
            // 全测不通时 bestLineEpisode 已明说并
            // 关闸门，留在线路列表，不再绕回去重试。
            if let next = bestLineEpisode(item) {
                startPlaying(next)
            }
            return
        }
        userRequestedPlayback = true
        status = "正在准备播放…"
        if !loading, episode == nil {
            Task { await loadAndStart(item) }
        }
    }

    /// 选定一集直接播：停探测、停搜源、停预热，
    /// 网速全给这一集。点线、中心键、选集共用
    /// 同一条路，不再各走各的。
    private func startPlaying(_ next: Episode) {
        lineProbeTask?.cancel()
        discoverSearchTask?.cancel()
        discoverPrefetchTasks.forEach { $0.cancel() }
        discoverPrefetchTasks = []
        discoverSearching = false
        userRequestedPlayback = true
        status = "正在准备播放…"
        episode = next
    }

    private func loadAndStart(_ target: VodItem) async {
        loading = true
        status = discoverContext != nil && !discoverPicked
            ? "选一个源播放"
            : (userRequestedPlayback
               ? "正在准备播放…"
               : (discoverPicked
                  ? "正在列线路…" : "点播放开始"))
        var full = target
        if full.episodeGroups.isEmpty,
           let site = store.site(forKey: full.siteKey),
           let detail = await APIClient.detailWithDeadline(
               site: site, vodId: full.vodId) {
            full = detail
        }
        item = full
        loading = false
        if discoverContext != nil, discoverPicked,
           !userRequestedPlayback {
            // 点源先列全部线路轻探测，选线才播：
            // 能播的播，不能播的不硬播。
            if full.episodeGroups.isEmpty {
                status = "这个源没返回选集 · 点下面换源找其他片源"
            } else {
                status = "选一条线路播放"
                startLineProbes(full)
            }
            return
        }
        if let next = bestLineEpisode(full) {
            startPlaying(next)
        } else if full.episodeGroups.isEmpty,
                  discoverContext == nil
                    || discoverPicked {
            status = "这个源没返回选集 · 点下面换源找其他片源"
        }
    }

    /// 中心播放键：优先已测可用的线路，其次
    /// 待解析/测速中的，不硬播测不通的。
    private func bestLineEpisode(_ full: VodItem) -> Episode? {
        let groups = full.episodeGroups
        guard !groups.isEmpty else { return nil }
        if discoverContext == nil || !discoverPicked {
            return store.resumeEpisode(for: full)
                ?? full.defaultFirstEpisode
        }
        // 只把 m3u8 默认：有 m3u8 线中心键只选 m3u8，
        // 没有 m3u8 才退其他可用线。
        let hasM3U8 = groups.contains {
            $0.episodes.first?.isM3U8Line ?? false
        }
        let pool = hasM3U8
            ? groups.filter {
                $0.episodes.first?.isM3U8Line ?? false
            } : groups
        func state(_ group: (source: String,
                             episodes: [Episode]))
            -> LineProbeState? {
            // 还没探到的按测速中算：中心键在
            // 补详情时点下也不丢意图。
            group.episodes.first.map {
                lineStates[lineKey(group.source, $0)]
                    ?? .probing
            } ?? nil
        }
        let order: [LineProbeState] = [.available(0),
                                       .needsResolve,
                                       .probing]
        for wanted in order {
            if let group = pool.first(where: {
                switch (state($0), wanted) {
                case (.available, .available): return true
                case (.needsResolve, .needsResolve),
                     (.probing, .probing): return true
                default: return false
                }
            }), let first = group.episodes.first {
                if let resume = store.resumeEpisode(for: full),
                   resume.sourceName == group.source {
                    return resume
                }
                return first
            }
        }
        // 还没测完/全测不通：不硬播，留在线路列表。
        status = pool.allSatisfy {
            state($0) == .unavailable
        } ? (hasM3U8
             ? "m3u8 线路测不通 · 手动选其他线路或返回换源"
             : "这几条线路都测不通 · 返回换个源")
          : "选一条线路播放"
        userRequestedPlayback = false
        return nil
    }

    private func lineKey(_ source: String,
                         _ episode: Episode) -> String {
        source + "|" + episode.urlString
    }

    /// 线路列表：每组一条线，名称+集数+探测
    /// 状态，点可用线直接播那条线第一集。
    private var lineSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text("选一条线路")
                    .font(.headline.weight(.bold))
                Text("共 \(item.episodeGroups.count) 条")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.75))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            ForEach(Array(item.episodeGroups.enumerated()),
                    id: \.offset) { index, group in
                if let first = group.episodes.first {
                    let state = lineStates[
                        lineKey(group.source, first)]
                        ?? .probing
                    Button {
                        pickLine(group)
                    } label: {
                        HStack(spacing: 10) {
                            Circle()
                                .fill(lineDotColor(state))
                                .frame(width: 10, height: 10)
                            Text(group.source)
                                .font(.subheadline
                                    .weight(.semibold))
                                .lineLimit(1)
                            Text("共\(group.episodes.count)集")
                                .font(.footnote)
                                .foregroundStyle(
                                    .white.opacity(0.65))
                            Spacer(minLength: 0)
                            if let resolution = AutoSourcePicker
                                .lineResolutionLabel(
                                    [group.source,
                                     first.urlString,
                                     item.remarks ?? ""]) {
                                Text(resolution)
                                    .font(.footnote
                                        .weight(.semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(
                                        Color.white
                                            .opacity(0.16),
                                        in: Capsule())
                            }
                            Text(lineStateLabel(state))
                                .font(.footnote
                                    .weight(.semibold))
                                .foregroundStyle(
                                    lineDotColor(state))
                            Image(systemName: "chevron.right")
                                .font(.footnote.bold())
                                .foregroundStyle(
                                    .white.opacity(0.5))
                        }
                        .padding(.horizontal, 18)
                        .frame(height: 48)
                        .contentShape(Rectangle())
                        .opacity(state == .unavailable
                                 ? 0.55 : 1)
                    }
                    .buttonStyle(.plain)
                    if index < item.episodeGroups.count - 1 {
                        Divider()
                            .overlay(.white.opacity(0.15))
                            .padding(.leading, 18)
                    }
                }
            }
        }
        .foregroundStyle(.white)
        .background(Color(red: 0.05, green: 0.20,
                          blue: 0.23))
    }

    private func lineDotColor(
        _ state: LineProbeState) -> Color {
        switch state {
        case .available:
            return Color(red: 0.36, green: 0.95,
                         blue: 0.70)
        case .probing: return .yellow
        case .unavailable: return .gray
        case .needsResolve: return .orange
        }
    }

    private func lineStateLabel(
        _ state: LineProbeState) -> String {
        switch state {
        case .available(let ms): return "可用 · \(ms)ms"
        case .probing: return "测速中…"
        case .unavailable: return "不可用"
        case .needsResolve: return "待解析"
        }
    }

    private func pickLine(
        _ group: (source: String, episodes: [Episode])) {
        guard let first = group.episodes.first else { return }
        let state = lineStates[lineKey(group.source, first)]
            ?? .probing
        if state == .unavailable {
            // 不能播的不硬播：明说，留在线路列表。
            status = "这条线路测不通 · 选一条能播的"
            return
        }
        if let resume = store.resumeEpisode(for: item),
           resume.sourceName == group.source {
            startPlaying(resume)
        } else {
            startPlaying(first)
        }
    }

    /// 点源停搜后才探：直链 HEAD/Range 轻探测
    /// （超时 4 秒、并发 4），插件线不探标待解析，
    /// 不抢当前片带宽。
    private func startLineProbes(_ full: VodItem) {
        lineProbeTask?.cancel()
        let site = store.site(forKey: full.siteKey)
        let groups = full.episodeGroups
        for group in groups {
            guard let first = group.episodes.first
            else { continue }
            let key = lineKey(group.source, first)
            if lineStates[key] == nil {
                lineStates[key] = .probing
            }
        }
        lineProbeTask = Task { @MainActor in
            var pending: [(String, Episode)] = []
            for group in groups {
                guard let first = group.episodes.first
                else { continue }
                let key = lineKey(group.source, first)
                // 已测出结果的线不重复探（回线路
                // 列表换线时不白占网速）。
                if let known = lineStates[key],
                   known != .probing { continue }
                if let site, site.isPlugin,
                   !APIClient.isDirectMediaURL(
                       first.urlString) {
                    lineStates[key] = .needsResolve
                } else if !first.urlString
                    .hasPrefix("http") {
                    lineStates[key] = .needsResolve
                } else {
                    pending.append((key, first))
                }
            }
            // 并发封顶 4，一批一批探，轻量不抢线。
            for chunkStart in stride(
                from: 0, to: pending.count, by: 4) {
                if Task.isCancelled { return }
                let chunk = Array(pending[
                    chunkStart..<min(chunkStart + 4,
                                      pending.count)])
                await withTaskGroup(
                    of: (String, LineProbeState).self
                ) { taskGroup in
                    for (key, episode) in chunk {
                        taskGroup.addTask {
                            (key, await Self.probeLine(
                                episode.urlString))
                        }
                    }
                    for await (key, state) in taskGroup {
                        if !Task.isCancelled {
                            lineStates[key] = state
                        }
                    }
                }
            }
        }
    }

    /// 直链轻探测：HEAD 先行，不支持/被拦再
    /// Range 取 1KB；404/410 或连不上判不可用，
    /// 其余拿不准标待解析（可点试播，不误杀）。
    private static func probeLine(
        _ urlString: String) async -> LineProbeState {
        guard let url = URL(string: urlString)
        else { return .needsResolve }
        let start = Date()
        func ms() -> Int {
            max(1, Int(Date().timeIntervalSince(start)
                       * 1000))
        }
        func request(_ method: String,
                     range: Bool) async -> Int? {
            var req = URLRequest(url: url)
            req.httpMethod = method
            req.timeoutInterval = 4
            req.cachePolicy = .reloadIgnoringLocalCacheData
            if range {
                req.setValue("bytes=0-1023",
                             forHTTPHeaderField: "Range")
            }
            do {
                let (_, response) = try await SharedHTTP
                    .session.data(for: req)
                return (response as? HTTPURLResponse)?
                    .statusCode
            } catch {
                return nil
            }
        }
        if let code = await request("HEAD", range: false) {
            if (200..<400).contains(code) {
                return .available(ms())
            }
            if code == 404 || code == 410 {
                return .unavailable
            }
        }
        if Task.isCancelled { return .probing }
        if let code = await request("GET", range: true) {
            if code == 200 || code == 206 {
                return .available(ms())
            }
            if code == 404 || code == 410 {
                return .unavailable
            }
            return .needsResolve
        }
        return .unavailable
    }

    private func switchSource(to picked: VodItem,
                              episode pickedEpisode: Episode?) {
        // 亲手换源就是点播：新源直接解析起播；
        // 搜源/探测/预热全停，网速给新源。
        lineProbeTask?.cancel()
        discoverSearchTask?.cancel()
        discoverPrefetchTasks.forEach { $0.cancel() }
        discoverPrefetchTasks = []
        discoverSearching = false
        userRequestedPlayback = true
        status = "正在准备播放…"
        Task { @MainActor in
            var target = picked
            if target.episodeGroups.isEmpty,
               let site = store.site(forKey: target.siteKey),
               let detail = await APIClient.detailWithDeadline(
                   site: site, vodId: target.vodId) {
                target = detail
            }
            item = target
            if let pickedEpisode,
               target.episodeGroups.flatMap(\.episodes)
                   .contains(where: {
                       $0.urlString
                           == pickedEpisode.urlString
                   }) {
                episode = pickedEpisode
            } else if let next = store
                .resumeEpisode(for: target)
                ?? target.defaultFirstEpisode {
                episode = next
            } else {
                status = "这个源没返回选集 · 再换一个源试试"
            }
        }
    }
}

struct DetailView: View {
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @State var item: VodItem
    @State private var loadingDetail = false
    @State private var trailerMuted = true
    @State private var trailerPlaying = false
    /// 下边选集点哪集播哪集（导航到解析播放页）。
    @State private var selectedEpisode: Episode?
    @State private var showAssistant = false
    @State private var detailToast: String?

    /// 上次看到的那集（有则「继续播放」续它，不跳回第一集）。
    private var resume: Episode? { store.resumeEpisode(for: item) }
    private var playEpisode: Episode? {
        resume ?? item.defaultFirstEpisode
    }

    var body: some View {
        #if os(tvOS)
        // 电视版详情：左海报右信息 + 线路 + 选集格子（TVHome.swift）。
        TVDetailView(item: $item, loadingDetail: loadingDetail)
            .task { await loadDetailIfNeeded() }
        #else
        phoneBody
        #endif
    }

    /// A 版：整页上下滑，上大海报/预告，下边直接是
    /// 手机竖版那套信息区（片名/评分/缓存收藏换源助手/
    /// 匹配豆瓣/简介/选集横排大卡，线路选线/全部在
    /// 选集行右边），进页不用上滑就能看到剧集。
    private var phoneBody: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: 0) {
                    detailHero(size: geo.size)
                    detailInfoSection
                        .frame(maxWidth: PadLayout.isPad
                               ? 980 : .infinity)
                        .frame(maxWidth: .infinity,
                               alignment: .center)
                }
                .frame(maxWidth: .infinity,
                       minHeight: geo.size.height,
                       alignment: .top)
                .background(Color(red: 0.03, green: 0.13,
                                  blue: 0.15))
            }
            .background(Color(red: 0.03, green: 0.13,
                              blue: 0.15))
            .overlay(alignment: .top) { detailTopBar }
            .overlay(alignment: .bottom) {
                if let detailToast {
                    Text(detailToast)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 11)
                        .background(Color.black.opacity(0.72),
                                    in: Capsule())
                        .padding(.bottom, 28)
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.25),
                       value: detailToast)
        }
        .ignoresSafeArea()
        .hidesPadShell()
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        #endif
        .navigationDestination(item: $selectedEpisode) { episode in
            ResolvePlayView(item: item, episode: episode)
        }
        .sheet(isPresented: $showAssistant) {
            AIChatView().environmentObject(store)
        }
        .task { await loadDetailIfNeeded() }
    }

    private func detailHero(size: CGSize) -> some View {
        let heroSize = DetailLayoutPolicy.heroSize(
            width: size.width, height: size.height,
            isPad: PadLayout.isPad, hasBackdrop: false)
        return ZStack(alignment: .bottomTrailing) {
            detailBackground(size: heroSize)
                .frame(maxWidth: .infinity)
            if let playEpisode {
                Button {
                    selectedEpisode = playEpisode
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "play.fill")
                        Text(resume == nil
                             ? "立即播放" : "继续播放")
                            .fontWeight(.bold)
                    }
                    .font(.headline)
                    .foregroundStyle(.black)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 13)
                    .background(.white, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.droplet)
                .padding(.trailing, PadLayout.isPad
                         ? MuseDesign.pagePaddingPad
                         : MuseDesign.pagePaddingPhone)
                .padding(.bottom, 18)
                .accessibilityLabel(resume == nil
                                    ? "立即播放" : "继续播放")
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            // 点详情头图直接进播放（竖屏即竖屏
            // 播放页，横屏/iPad 按播放页方向逻辑）。
            if let playEpisode {
                selectedEpisode = playEpisode
            }
        }
        .accessibilityLabel("播放")
    }

    @ViewBuilder
    private var detailInfoSection: some View {
        if loadingDetail {
            PosterWallSkeleton(
                label: "正在获取剧集…", compact: true)
                .padding(.vertical, 18)
                .frame(maxWidth: .infinity)
                .background(Color(red: 0.05, green: 0.20,
                                  blue: 0.23))
        }
        PortraitPlayerInfo(
            item: item,
            currentEpisode: resume ?? playEpisode,
            isFavorite: store.isFavorite(item),
            onSelectEpisode: { episode in
                selectedEpisode = episode
            },
            onSwitchSourceItem: { picked, pickedEpisode in
                // 详情页换源：原地换条目，再导航推一次
                // 播放页（全屏单界面），不在换源弹窗里
                // 推播放叠在详情上。
                switchDetailSource(to: picked,
                                   episode: pickedEpisode)
            },
            onDownload: { downloadPlayEpisode() },
            onToggleFavorite: {
                store.toggleFavorite(item)
            },
            onAssistant: { showAssistant = true })
    }

    /// 缓存键：先解析当前集直链再下载，HLS/解析失败
    /// 当场提示，不假装开始下载。
    private func downloadPlayEpisode() {
        guard let playEpisode else {
            showDetailToast("这个来源没有返回播放地址")
            return
        }
        guard CacheSettings.canCacheNow else {
            showDetailToast("已开启仅 Wi-Fi 缓存，连 Wi-Fi 后再下载")
            return
        }
        showDetailToast("正在解析缓存地址…")
        Task { @MainActor in
            do {
                var result = try await APIClient.resolvePlay(
                    site: store.site(forKey: item.siteKey),
                    flag: playEpisode.sourceName,
                    episodeURL: playEpisode.urlString)
                if result.needsSniffing {
                    result.url = try await Sniffer.sniff(
                        pageURL: result.url,
                        headers: result.headers)
                }
                if result.url.lowercased().contains(".m3u8") {
                    showDetailToast("HLS 流不能直接下载，换直链源再试")
                    return
                }
                DownloadManager.shared.download(
                    title: "\(item.title) · \(playEpisode.title)",
                    urlString: result.url,
                    headers: result.headers)
                showDetailToast("开始下载，进度在下载列表里看")
            } catch {
                showDetailToast("缓存地址解析失败，换一条线路再试")
            }
        }
    }

    private func showDetailToast(_ text: String) {
        detailToast = text
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            if detailToast == text { detailToast = nil }
        }
    }

    /// 头图背景：竖海报完整居中、模糊垫底；预告
    /// 只在区域内的 16:9 框完整播放，不放大裁脸。
    private func detailBackground(size: CGSize) -> some View {
        let trailerSize = DetailHeroLayout.trailerSize(
            mediaSize: size)
        return ZStack {
            Color.black
            CachedPosterImage(
                url: item.pic.flatMap(URL.init(string:)),
                maxPixel: PosterImageLoader.heroMaxPixel
            ) { image in
                CineHeroImage(
                    image: image,
                    width: size.width, height: size.height,
                    mode: .posterFit)
            } placeholder: {
                MusePosterPlaceholder()
                    .frame(width: size.width,
                           height: size.height)
            }
            HeroTrailerOverlay(
                title: item.displayTitle,
                year: item.year,
                isActive: true,
                muted: trailerMuted,
                contentMode: .fit
            ) { _, playing in
                trailerPlaying = playing
            }
            .frame(width: trailerSize.width,
                   height: trailerSize.height)
            .clipped()
            LinearGradient(
                colors: [.black.opacity(0.45), .clear],
                startPoint: .top, endPoint: .center)
            LinearGradient(
                colors: [.clear, .black.opacity(0.55)],
                startPoint: .center, endPoint: .bottom)
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .allowsHitTesting(false)
    }

    private var detailTopBar: some View {
        VStack {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.left")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(Color.black.opacity(0.38),
                                    in: Circle())
                        .overlay(Circle().strokeBorder(
                            .white.opacity(0.28), lineWidth: 1))
                        .contentShape(Circle())
                }
                .buttonStyle(.droplet)
                .accessibilityLabel("返回")
                Spacer()
                if trailerPlaying {
                    HeroTrailerMuteButton(
                        muted: $trailerMuted)
                }
            }
            .padding(.horizontal, PadLayout.isPad
                     ? MuseDesign.pagePaddingPad
                     : MuseDesign.pagePaddingPhone)
            .padding(.top, 54)
            Spacer()
        }
    }

    /// 换源选中新片源：换条目、补详情、推播放页。
    /// 选了具体集就播那集，没选播续播集/第一集。
    private func switchDetailSource(to picked: VodItem,
                                    episode: Episode?) {
        item = picked
        Task { @MainActor in
            if item.episodeGroups.isEmpty,
               let site = store.site(forKey: item.siteKey),
               let full = try? await APIClient.detail(
                   site: site, vodId: item.vodId) {
                item = full
            }
            if let episode,
               item.episodeGroups.flatMap(\.episodes)
                   .contains(where: {
                       $0.urlString == episode.urlString
                   }) {
                selectedEpisode = episode
            } else {
                selectedEpisode = playEpisode
            }
        }
    }

    /// Search results sometimes lack play URLs; fetch the full detail.
    private func loadDetailIfNeeded() async {
        guard item.episodeGroups.isEmpty,
              let site = store.site(forKey: item.siteKey) else { return }
        loadingDetail = true
        if let full = try? await APIClient.detail(site: site, vodId: item.vodId) {
            item = full
        }
        loadingDetail = false
    }
}

// MARK: - Global search

/// 点海报找片源时带进来的片子信息：片名之外还有
/// 海报 / 横版剧照 / 年份，找片源页拿它做整屏背景，
/// 预告在背景里接着播，小卡片浮在上面找源，
/// 两边互不影响（用户定版）。
struct SourceSearchContext: Hashable {
    var title: String
    var poster: String? = nil
    var backdrop: String? = nil
    var year: String? = nil
    /// 详情页左下评分 / 简介（豆瓣或 TMDB 给的，
    /// 没有就不显示，不编造）。
    var rating: String? = nil
    var overview: String? = nil
    /// 类型（TMDB 给的，没有就不显示）。
    var genres: [String] = []
    /// 豆瓣条目 id/类型：详情背景预告优先豆瓣。
    var doubanID: String? = nil
    var doubanType: String? = nil

    /// 背景优先横版剧照，没有用竖版海报铺满。
    var backgroundURLString: String? { backdrop ?? poster }
}

/// 找片源小卡尺寸（用户定版：卡片缩小、透明，
/// 后面依然是海报背景）。纯逻辑，单测覆盖。
enum AutoSourceCardLayout {
    /// 卡里小海报宽，旧版 86，缩到 40。
    static let posterWidth: CGFloat = 40
    /// 手机卡片封顶宽：不再贴满左右，
    /// 背景海报 / 预告能从两边露出来。
    static let phoneCardMaxWidth: CGFloat = 340
    /// iPad 卡片封顶宽，不横贯整屏挡预告。
    static let padCardMaxWidth: CGFloat = 400
    /// 片源列表展开最高，列表在卡里滚，
    /// 不把卡撑满屏、不盖住背景预告。
    static let listMaxHeight: CGFloat = 220
    /// 片源列表一次显示五个源（用户定版），
    /// 往下滑看后面的，不一次铺满屏。
    static let visibleSourceRows = 5
    /// 每行缩到 44，仍够手指点按。
    static let sourceRowHeight: CGFloat = 44
    static func sourceListHeight(count: Int) -> CGFloat {
        CGFloat(min(max(count, 1), visibleSourceRows))
            * sourceRowHeight
    }
    /// 从大海报点进来预告接着播的等待，
    /// 远小于顶部大海报先看海报的 1.2 秒。
    static let trailerResumeDelayMilliseconds = 150
}

struct SearchView: View {
    /// 发现页点海报进来时带片名：直接在所有片源里搜这部。
    var initialKeyword: String = ""
    /// 返回动作由推入方给（直接清导航路径弹回根页）。
    /// iPad 真机反馈返回三角失效：dismiss() 在侧栏外壳
    /// 的导航栈里不可靠，改走路径清零、一点必退；
    /// 没给时才用 dismiss 兜底。
    var onBack: (() -> Void)? = nil
    /// 点进来的那部片（海报 / 年份），做背景海报
    /// 和预告；普通搜索没有，照旧纯背景。
    var context: SourceSearchContext? = nil
    /// 换源入口选中片源：交回父级原地换源，不在本页
    /// 导航栈里再推播放页（弹窗里推会叠出两个界面）。
    /// 普通找片源不传，照常推播放页。
    var onPickSourceItem: ((VodItem, Episode?) -> Void)? = nil
    /// 点海报进来的那个源：手动选源列表的种子行，
    /// 排第一兜底，同名源搜到后跟在后面。
    var seedItem: VodItem? = nil
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var keyword: String
    @State private var results: [VodItem] = []
    /// 精确找片源时片名不完全一致的相关结果，单独兜底，
    /// 不和同名结果混排（真机反馈不符的太多）。
    @State private var relatedResults: [VodItem] = []
    @State private var showRelated = false
    /// 每个源这次搜索的真实响应耗时（秒），全自动选
    /// 最快最好的片源按它排序。
    @State private var elapsedBySiteKey: [String: Double] = [:]
    /// 片源列表默认收起（非直达模式）：点「找片源播放」展开，
    /// 点「片源列表」才展开全部（用户定版）。
    @State private var showSourceList = false
    @State private var searching: Bool
    @State private var searched: Bool
    /// 背景预告静音 / 是否已播起来（喇叭键显隐）。
    /// 找源、展开列表都不碰它，预告照播。
    @State private var trailerMuted = true
    @State private var trailerPlaying = false
    /// 上滑浮层（按上滑效果图）：简介/按钮/选集/
    /// 相关推荐在下半截深色浮层里。
    @State private var sheetExpanded = false
    @State private var sheetDrag: CGFloat = 0
    @State private var sheetDetailItem: VodItem?
    @State private var fetchingSheetDetail = false
    @State private var showAllSheetEpisodes = false
    /// 浮层选集当前线路（多线路时点选切换，
    /// 不再只露第一条线路、其余选不到）。
    @State private var selectedSheetSource: String?
    /// 手机竖屏点海报直达播放的进页判定（只量一次）；
    /// 横屏/iPad 为 false，保持原详情找源页。
    @State private var directPortrait: Bool?
    /// 用户亲手点选的源：点哪个播哪个，交直达页
    /// 补详情起播；补不到停在竖屏页明说可换源。
    /// 不自动选源、不自动解析（2026-12-27 改手动）。
    @State private var pickedItem: VodItem?

    /// 从发现页带片名进来且没改关键词：只认同名精确结果。
    /// 自己改了关键词就回到普通搜索，不再过滤。
    private var isPreciseSearch: Bool {
        !initialKeyword.isEmpty
            && keyword.trimmingCharacters(in: .whitespaces)
                == initialKeyword
    }

    private var displayResults: [VodItem] {
        isPreciseSearch && showRelated ? relatedResults : results
    }

    /// 同名片源按速度+画质+完整度自动排序，第一名就是
    /// 推荐源；搜索还没完时先按已回来的排，找到更快
    /// 更好的会自动换推荐。
    private var rankedSources: [VodItem] {
        let ranked = AutoSourcePicker.ranked(
            displayResults, elapsedBySiteKey: elapsedBySiteKey)
        // 手动选源：点进来的源排第一兜底（相关结果
        // 模式不混种子行），搜到的同名源去重跟后面。
        guard isPreciseSearch, !showRelated,
              let seedItem,
              !ranked.contains(where: { $0.id == seedItem.id })
        else { return ranked }
        return [seedItem] + ranked
    }

    /// 点海报进来且没改片名：整屏海报 + 预告做背景，
    /// 小透明卡浮在上面。自己改了关键词回到普通搜索，
    /// 背景撤掉，不拿旧片海报配新片名。
    private var showsPosterBackdrop: Bool {
        !initialKeyword.isEmpty && isPreciseSearch
    }

    /// 背景图：点进来带的剧照 / 海报优先；
    /// 没带（换源入口等）等最优源回来用它的海报，
    /// 再没有就深海底，不留白屏。
    /// 蜂窝上搜源期间预告先让路：海报照露，预告等
    /// 搜完或同名够了再播，不跟搜源抢一条 4G。
    private var trailerAllowed: Bool {
        !CacheSettings.isExpensiveNetwork
            || !searching || results.count >= 8
    }

    private var backdropURLString: String? {
        context?.backgroundURLString
            ?? rankedSources.first?.pic
            ?? results.first?.pic
    }

    init(initialKeyword: String = "",
         onBack: (() -> Void)? = nil,
         context: SourceSearchContext? = nil,
         onPickSourceItem: ((VodItem, Episode?) -> Void)? = nil,
         seedItem: VodItem? = nil) {
        self.initialKeyword = initialKeyword
        self.onBack = onBack
        self.context = context
        self.onPickSourceItem = onPickSourceItem
        self.seedItem = seedItem
        _keyword = State(initialValue: initialKeyword)
        _searching = State(initialValue: !initialKeyword.isEmpty)
        _searched = State(initialValue: !initialKeyword.isEmpty)
    }
    @State private var searchTask: Task<Void, Never>?
    @AppStorage("searchHistory") private var historyRaw = ""

    private var history: [String] {
        historyRaw.split(separator: "\n").map(String.init)
    }

    var body: some View {
        // 从发现页推入时已在导航栈里，不再套一层。
        if initialKeyword.isEmpty {
            NavigationStack { content }
        } else {
            // 推入详情：根层外壳撤出，只留自己的返回键，
            // 不再双顶栏叠压。
            content.hidesPadShell()
        }
    }

    @ViewBuilder
    private var searchMainContent: some View {
                if let picked = pickedItem {
                    DirectPortraitPlayView(
                        item: picked,
                        // 手动选源也手动点播：进页只露
                        // 播放键，亲手点才解析起播
                        // （2026-12-27 用户强调手动）。
                        autoPlayOnEntry: false,
                        onBack: {
                            // 播放页返回：回选源页，
                            // 已找到的源保留，继续搜
                            // 没搜完的源。
                            pickedItem = nil
                            resumeSearch()
                        })
                } else if store.supportedSites.isEmpty {
                    EmptyHint(
                        title: "还没有可搜索的来源",
                        message: "先在「设置」导入 TVBox 订阅。支持 JSON 接口源和 JS 插件源。"
                    )
                } else if !searched && !history.isEmpty {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            HStack {
                                Text("搜索历史").font(.headline)
                                Spacer()
                                Button("清空") { historyRaw = "" }
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 102), spacing: 10)],
                                      alignment: .leading, spacing: 10) {
                                ForEach(history, id: \.self) { term in
                                    Button(term) {
                                        keyword = term
                                        startSearch()
                                    }
                                    .font(.subheadline)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                                    .padding(.horizontal, 15).padding(.vertical, 9)
                                    .liquidGlassCapsule()
                                    .buttonStyle(.droplet)
                                }
                            }
                        }
                        .padding()
                    }
                } else if showsPosterBackdrop {
                    // 详情页：进来后台自动搜片源，页面
                    // 先露海报 / 预告和片名，点「找片源
                    // 播放」才出列表（用户定版，简单点）。
                    detailSourceContent
                } else if searching && displayResults.isEmpty {
                    if false {
                        EmptyView()
                    } else {
                        ScrollView {
                            PosterWallSkeleton(
                                label: "正在所有来源中搜索…")
                                .padding(.top, 12)
                        }
                    }
                } else if searched && displayResults.isEmpty {
                    if showsPosterBackdrop {
                        bottomSourceCard {
                            HStack(spacing: 10) {
                                Text(!showRelated
                                     && !relatedResults.isEmpty
                                     ? "没有同名片源" : "没有找到")
                                    .font(.headline)
                                Spacer(minLength: 0)
                                if !showRelated
                                    && !relatedResults.isEmpty {
                                    Button("相关结果") {
                                        showRelated = true
                                    }
                                    .font(.headline)
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 9)
                                    .liquidGlassCapsule(
                                        onDark: true, clear: true)
                                    .buttonStyle(.droplet)
                                }
                            }
                        }
                    } else {
                        EmptyHint(title: "没有找到",
                                  message: "换个关键词试试。")
                    }
                } else if isPreciseSearch {
                    detailSourceContent
                } else {
                    ScrollView {
                        VStack(spacing: 10) {
                            if isPreciseSearch {
                                Text(showRelated
                                     ? "相关结果 · 片名不完全一致"
                                     : "同名片源 · \(results.count) 个")
                                    .font(.subheadline.bold())
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity,
                                           alignment: .leading)
                                    .padding(.horizontal, 12)
                            }
                            LazyVGrid(columns: posterColumns,
                                      spacing: 6) {
                                ForEach(displayResults) { item in
                                    NavigationLink {
                                        PosterDestinationView(item: item)
                                    } label: {
                                        PosterCard(item: item)
                                    }
                                    .buttonStyle(.droplet)
                                }
                            }
                            .padding(.horizontal, 6)
                            if isPreciseSearch && !searching
                                && !relatedResults.isEmpty {
                                Button(showRelated
                                       ? "只看同名结果"
                                       : "没找到对的？查看相关结果") {
                                    showRelated.toggle()
                                }
                                .font(.subheadline.bold())
                                .buttonStyle(.droplet)
                                .padding(.vertical, 6)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                }
    }

    private var content: some View {
            searchMainContent
            .frame(maxWidth: .infinity, maxHeight: .infinity,
                   alignment: .top)
            // 背景独立一层：找源状态、卡片展开收起
            // 都不重建它，预告不中断；普通搜索照旧
            // 影院底。喇叭键浮在右上、顶栏下面，
            // 不和底部小卡抢位置。
            .background {
                if showsPosterBackdrop,
                   pickedItem == nil {
                    posterTrailerBackground
                }
            }
            .overlay(alignment: .topTrailing) {
                if showsPosterBackdrop && trailerPlaying,
                   pickedItem == nil {
                    HeroTrailerMuteButton(muted: $trailerMuted)
                        .padding(.trailing, 16)
                        .padding(.top, 10)
                }
            }
            .cinemaBackground()
            .navigationTitle(initialKeyword.isEmpty ? "搜索" : "")
            #if os(iOS)
            // 从发现页推入时不用系统导航栏：根页隐藏标题栏
            // 会连带把这页标题和搜索框藏掉，只剩胶囊浮在
            // 黑屏上（真机录屏）。改自带顶栏（返回键+标题+
            // 助手+搜索框），内容必露；返回键保留，全屏
            // 滑动返回也同时可用。
            .toolbar(initialKeyword.isEmpty ? .automatic : .hidden,
                     for: .navigationBar)
            .navigationBarBackButtonHidden(!initialKeyword.isEmpty)
            #endif
            .safeAreaInset(edge: .top) {
                if !initialKeyword.isEmpty,
                   pickedItem == nil {
                    pushedHeader
                }
            }
            // 返回键保留在左上（点按返回），滑动返回同时
            // 可用：全屏任意位置向右滑由 SwipeBackEnabler
            // 统一处理，这里再留一层左边缘判定兜底（边缘
            // 32pt 内起手、右滑过 90pt、横向明显大于竖向），
            // 不误触海报墙上下滚动和点按。
            #if !os(tvOS)
            .simultaneousGesture(
                DragGesture(minimumDistance: 24)
                    .onEnded { value in
                        guard !initialKeyword.isEmpty,
                              pickedItem == nil,
                              PortraitPlayerLogic.shouldSwipeBack(
                                  startX: Double(value.startLocation.x),
                                  translationWidth:
                                      Double(value.translation.width),
                                  translationHeight:
                                      Double(value.translation.height))
                        else { return }
                        goBack()
                    }
            )
            #endif
            .toolbar {
                // 助手固定在搜索右上角（底栏不再放助手）；
                // 推入模式助手在自带顶栏里，不重复放。
                if initialKeyword.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        AssistantCornerButton()
                    }
                }
            }
            .onDisappear { searchTask?.cancel() }
            .museSearchable(enabled: initialKeyword.isEmpty,
                            text: $keyword, prompt: "片名")
            .task {
                // 带片名进来立刻搜（防抖任务只管 2 字以上，
                // 单字片名靠这里兜底；重复触发会取消上一轮）。
                if !initialKeyword.isEmpty {
                    startSearch()
                }
            }
            .onSubmit(of: .search) { startSearch() }
            // 防抖：停打 400ms 自动搜，连续输入只发最后一轮；
            // 新一轮会取消上一轮，慢源结果不会串到新关键词。
            .task(id: keyword) {
                let query = keyword.trimmingCharacters(in: .whitespaces)
                guard query.count >= 2 else { return }
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled else { return }
                startSearch()
            }
    }


    /// 详情头图：顶部正常尺寸区域，横版剧照 16:9
    /// 完整显示；只有竖海报时整张居中露出、模糊垫底。
    /// 下半部只留同图模糊暗底给标题/按钮，不再把
    /// 海报放大到整屏只剩局部。预告只在头图内的
    /// 16:9 框完整播放。这一层不随找源状态重建，
    /// 展开片源列表预告也不停。
    private var posterTrailerBackground: some View {
        GeometryReader { geo in
            let hasBackdrop = context?.backdrop != nil
            let mediaSize = DetailHeroLayout.mediaSize(
                width: geo.size.width,
                height: geo.size.height,
                isPad: PadLayout.isPad,
                hasBackdrop: hasBackdrop)
            ZStack(alignment: .top) {
                Color.black
                detailBlurredBackdrop(size: geo.size)
                VStack(spacing: 0) {
                    detailMedia(size: mediaSize,
                                hasBackdrop: hasBackdrop)
                        .frame(maxWidth: .infinity)
                    Spacer(minLength: 0)
                }
                LinearGradient(
                    colors: [.black.opacity(0.42), .clear],
                    startPoint: .top, endPoint: .center)
                    .frame(height: mediaSize.height)
                LinearGradient(
                    colors: [.clear, .black.opacity(0.62)],
                    startPoint: .center, endPoint: .bottom)
            }
            .frame(width: geo.size.width,
                   height: geo.size.height)
            .clipped()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// 下半部暗底：同图只作模糊氛围，不露放大局部。
    private func detailBlurredBackdrop(
        size: CGSize) -> some View {
        CachedPosterImage(
            url: backdropURLString
                .flatMap(URL.init(string:)),
            maxPixel: PosterImageLoader.heroMaxPixel
        ) { image in
            CineHeroImage(
                image: image,
                width: size.width, height: size.height,
                mode: .fill)
                .blur(radius: 42)
                .saturation(1.05)
                .overlay(Color.black.opacity(0.68))
        } placeholder: {
            LinearGradient(
                colors: [
                    Color(red: 0.03, green: 0.08,
                          blue: 0.14),
                    Color.black,
                ],
                startPoint: .top, endPoint: .bottom)
                .frame(width: size.width,
                       height: size.height)
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }

    /// 头图媒体框：海报/剧照与预告同框，预告
    /// 16:9 完整显示，静音键和返回键在框外上方。
    private func detailMedia(size: CGSize,
                             hasBackdrop: Bool)
        -> some View {
        let trailerSize = DetailHeroLayout.trailerSize(
            mediaSize: size)
        return ZStack {
            Color.black
            CachedPosterImage(
                url: backdropURLString
                    .flatMap(URL.init(string:)),
                maxPixel: PosterImageLoader.heroMaxPixel
            ) { image in
                CineHeroImage(
                    image: image,
                    width: size.width, height: size.height,
                    mode: hasBackdrop ? .fill : .posterFit)
            } placeholder: {
                LinearGradient(
                    colors: [
                        Color(red: 0.03, green: 0.08,
                              blue: 0.14),
                        Color.black,
                    ],
                    startPoint: .top, endPoint: .bottom)
                    .frame(width: size.width,
                           height: size.height)
            }
            HeroTrailerOverlay(
                title: initialKeyword,
                year: context?.year,
                isActive: trailerAllowed,
                muted: trailerMuted,
                doubanID: context?.doubanID,
                doubanType: context?.doubanType,
                posterDelayMilliseconds:
                    AutoSourceCardLayout
                        .trailerResumeDelayMilliseconds,
                contentMode: .fit
            ) { _, playing in
                trailerPlaying = playing
            }
            .frame(width: trailerSize.width,
                   height: trailerSize.height)
            .clipped()
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }

    /// 底部小透明卡外壳：卡缩小贴底，纯透明玻璃，
    /// 后面的海报 / 预告透出来；白字带轻阴影可读。
    /// iPad 封顶宽居中，不横贯整屏。
    private func bottomSourceCard<Content: View>(
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack {
            Spacer(minLength: 0)
            content()
                .padding(10)
                .frame(maxWidth: PadLayout.isPad
                       ? AutoSourceCardLayout.padCardMaxWidth
                       : AutoSourceCardLayout.phoneCardMaxWidth)
                .liquidGlass(cornerRadius: 22,
                             onDark: true, shell: true)
                .environment(\.colorScheme, .dark)
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.35),
                        radius: 6, y: 2)
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// 详情页：顶部正常尺寸头图，下边片名、年份
    /// 评分、简介。手机竖屏点海报直接进入竖屏
    /// 手动选源：后台搜同名源，列表直接露出来，
    /// 点哪个源播哪个，不自动解析；找不到停在
    /// 本页可看相关结果。
    private var detailSourceContent: some View {
        GeometryReader { geo in
            let panelHeight = geo.size.height
                * DetailSheetPolicy.expandedFraction
            ZStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 0) {
                    Spacer(minLength: 0)
                    if showSourceList {
                        sourceListCard
                            .transition(.move(edge: .bottom)
                                .combined(with: .opacity))
                    } else {
                        if !sheetExpanded,
                           directPortrait != true {
                            Button {
                                sheetExpanded = true
                            } label: {
                                VStack(spacing: 2) {
                                    Capsule()
                                        .fill(.white.opacity(0.45))
                                        .frame(width: 48,
                                               height: 5)
                                    Text("上滑查看详情")
                                        .font(.caption
                                            .weight(.semibold))
                                        .foregroundStyle(
                                            .white.opacity(0.75))
                                }
                                .frame(maxWidth: .infinity)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.droplet)
                            .padding(.bottom, 14)
                            .accessibilityLabel("上滑查看详情")
                        }
                        VStack(alignment: .leading,
                               spacing: 14) {
                            VStack(alignment: .leading,
                                   spacing: 6) {
                                Text(initialKeyword)
                                    .font(.system(
                                        size: PadLayout.isPad
                                            ? MuseDesign
                                                .detailTitlePad
                                            : MuseDesign
                                                .detailTitlePhone,
                                        weight: .bold,
                                        design: .serif))
                                    .lineLimit(2)
                                if let meta = detailMetaLine {
                                    Text(meta)
                                        .font(.subheadline)
                                        .foregroundStyle(
                                            .white.opacity(0.85))
                                        .lineLimit(1)
                                }
                                if !sheetExpanded,
                                   let overview =
                                    context?.overview,
                                   !overview.isEmpty {
                                    Text(overview.strippedHTML)
                                        .font(.subheadline)
                                        .foregroundStyle(
                                            .white.opacity(0.8))
                                        .lineLimit(3)
                                    .fixedSize(horizontal: false,
                                               vertical: true)
                                }
                            }
                            .frame(maxWidth: .infinity,
                                   alignment: .leading)
                            if directPortrait == true,
                               !sheetExpanded {
                                HStack(spacing: 10) {
                                    if searching {
                                        ProgressView()
                                            .controlSize(.small)
                                            .tint(.white)
                                    }
                                    Text(directStatusText)
                                        .font(.subheadline
                                            .weight(.semibold))
                                    Spacer(minLength: 0)
                                }
                                sourceListCard
                            } else if !sheetExpanded {
                                HStack {
                                    Spacer(minLength: 0)
                                    findSourceButton
                                }
                            }
                        }
                        .frame(maxWidth: .infinity,
                               alignment: .leading)
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.45),
                                radius: 8, y: 2)
                        .transition(.opacity)
                    }
                }
                .padding(.horizontal, PadLayout.isPad
                         ? MuseDesign.pagePaddingPad
                         : MuseDesign.pagePaddingPhone)
                .padding(.bottom, sheetExpanded
                         ? panelHeight + 18 : 24)
                .frame(maxWidth: .infinity,
                       maxHeight: .infinity,
                       alignment: .bottom)
                if !showSourceList,
                   directPortrait != true {
                    DetailSheetPanel(
                        height: panelHeight,
                        dragOffset: sheetExpanded
                            ? max(0, sheetDrag)
                            : panelHeight + min(0, sheetDrag),
                        onHandleDrag: {
                            sheetDrag = max(0, $0)
                        },
                        onHandleDragEnd: { height in
                            if DetailSheetPolicy
                                .shouldCollapse(
                                    translationHeight: height) {
                                sheetExpanded = false
                            }
                            sheetDrag = 0
                        }
                    ) {
                        searchDetailSheetContent
                    }
                }
            }
            .frame(width: geo.size.width,
                   height: geo.size.height)
            .onAppear { decideDirectPortrait(size: geo.size) }
            .onChange(of: geo.size) { _, size in
                decideDirectPortrait(size: size)
                // 旋转横竖：浮层回到展开/收起的定位置，
                // 不留旧方向的拖拽偏移把内容推走。
                sheetDrag = 0
            }
            .animation(.spring(response: 0.42,
                               dampingFraction: 0.86),
                       value: sheetExpanded)
            // 整页上滑展开浮层（按上滑效果图）；展开后
            // 只认把手下滑收起，浮层里照常滚动选集。
            #if !os(tvOS)
            .simultaneousGesture(
                DragGesture(minimumDistance: 24)
                    .onChanged { value in
                        guard !sheetExpanded,
                              !showSourceList,
                              directPortrait != true
                        else { return }
                        sheetDrag = min(
                            0, value.translation.height)
                    }
                    .onEnded { value in
                        guard !sheetExpanded,
                              !showSourceList,
                              directPortrait != true
                        else { return }
                        if DetailSheetPolicy.shouldExpand(
                            translationHeight:
                                value.translation.height) {
                            sheetExpanded = true
                        }
                        sheetDrag = 0
                    })
            #endif
            .task(id: sheetExpanded) {
                if sheetExpanded {
                    await fetchSheetDetailIfNeeded()
                }
            }
        }
        #if os(iOS)
        .ignoresSafeArea(.container, edges: .leading)
        #endif
        .animation(.easeInOut(duration: 0.25),
                   value: showSourceList)
    }

    private var directStatusText: String {
        if searching {
            return results.isEmpty
                ? "正在找同名源，点一个播放…"
                : "已找到 \(results.count) 个源，点一个播放"
        }
        if results.isEmpty {
            return relatedResults.isEmpty
                ? "没找到同名片源，可点相关结果或返回换一部"
                : "没找到同名片源，可看相关结果换源"
        }
        return "点一个源播放"
    }

    private var findSourceButton: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.25)) {
                sheetExpanded = false
                showSourceList = true
            }
        } label: {
            HStack(spacing: 7) {
                if searching && results.isEmpty {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.black)
                } else {
                    Image(systemName: "play.fill")
                }
                Text("找片源播放")
                    .fontWeight(.bold)
                    .lineLimit(1)
                    .fixedSize()
            }
            .font(.headline)
            .foregroundStyle(.black)
            .padding(.horizontal, 22)
            .padding(.vertical, 13)
            .background(.white, in: Capsule())
        }
        .buttonStyle(.droplet)
        .accessibilityLabel("找片源播放")
    }

    /// 上滑浮层内容（效果图顺序）：简介、按钮排、
    /// 选集、相关推荐。简介/选集来自最优源详情，
    /// 相关推荐来自同名搜索的相关结果，没有就不显示，
    /// 不编造。
    private var searchDetailSheetContent: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let synopsis = sheetSynopsis {
                VStack(alignment: .leading, spacing: 8) {
                    Text("简介")
                        .font(.title3.weight(.bold))
                    Text(synopsis)
                        .font(.body)
                        .foregroundStyle(.white.opacity(0.85))
                        .lineSpacing(4)
                    if let director = sheetDetailItem?
                        .director, !director.isEmpty {
                        Text("导演：\(director)")
                            .font(.subheadline)
                            .foregroundStyle(
                                .white.opacity(0.65))
                    }
                    if let actor = sheetDetailItem?.actor,
                       !actor.isEmpty {
                        Text("主演：\(actor)")
                            .font(.subheadline)
                            .foregroundStyle(
                                .white.opacity(0.65))
                            .lineLimit(2)
                    }
                }
            } else if fetchingSheetDetail {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white)
                    Text("正在获取简介…")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            HStack(spacing: 12) {
                findSourceButton
                if let favoriteItem = sheetDetailItem
                    ?? rankedSources.first {
                    DetailGlassButton(
                        title: store.isFavorite(favoriteItem)
                            ? "已收藏" : "收藏",
                        systemImage: store
                            .isFavorite(favoriteItem)
                            ? "heart.fill" : "heart"
                    ) {
                        store.toggleFavorite(favoriteItem)
                    }
                }
                #if !os(tvOS)
                ShareLink(item: initialKeyword) {
                    Text("分享")
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 13)
                        .background(Color.white.opacity(0.10),
                                    in: Capsule())
                        .overlay(Capsule().strokeBorder(
                            .white.opacity(0.22),
                            lineWidth: 1))
                        .contentShape(Capsule())
                }
                .buttonStyle(.droplet)
                #endif
                Spacer(minLength: 0)
            }
            sheetEpisodeSection
            sheetRelatedSection
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 6)
    }

    private var sheetSynopsis: String? {
        if let content = sheetDetailItem?.content?
            .strippedHTML, !content.isEmpty {
            return content
        }
        if let overview = context?.overview?
            .strippedHTML, !overview.isEmpty {
            return overview
        }
        return nil
    }

    @ViewBuilder
    private var sheetEpisodeSection: some View {
        if let item = sheetDetailItem,
           let group = item.episodeGroups.first(
               where: { $0.source == selectedSheetSource })
               ?? item.defaultEpisodeGroup {
            let episodes = group.episodes
            let visible = showAllSheetEpisodes
                ? episodes : Array(episodes.prefix(7))
            VStack(alignment: .leading, spacing: 12) {
                if item.episodeGroups.count > 1 {
                    ScrollView(.horizontal,
                               showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(item.episodeGroups,
                                    id: \.source) { candidate in
                                Button {
                                    selectedSheetSource =
                                        candidate.source
                                    showAllSheetEpisodes = false
                                } label: {
                                    Text(candidate.source)
                                        .font(.subheadline
                                            .weight(.semibold))
                                        .lineLimit(1)
                                        .foregroundStyle(
                                            candidate.source
                                                == group.source
                                                ? .black : .white)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 8)
                                        .background(
                                            candidate.source
                                                == group.source
                                                ? Color.white
                                                : Color.white
                                                    .opacity(0.12),
                                            in: Capsule())
                                        .contentShape(Capsule())
                                }
                                .buttonStyle(.droplet)
                                .accessibilityLabel(
                                    "线路 \(candidate.source)")
                            }
                        }
                    }
                    .scrollClipDisabled()
                }
                HStack {
                    Text("选集")
                        .font(.title3.weight(.bold))
                    Spacer()
                    Text(group.source)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                    if let resolution = AutoSourcePicker
                        .resolutionLabel(item) {
                        Text("· \(resolution)")
                            .font(.subheadline)
                            .foregroundStyle(
                                .white.opacity(0.7))
                    }
                }
                if showAllSheetEpisodes {
                    LazyVGrid(
                        columns: [GridItem(
                            .adaptive(minimum: 64),
                            spacing: 10)],
                        spacing: 10
                    ) {
                        ForEach(visible) { episode in
                            sheetEpisodeLink(
                                item: item, episode: episode)
                        }
                    }
                } else {
                    ScrollView(.horizontal,
                               showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(visible) { episode in
                                sheetEpisodeLink(
                                    item: item,
                                    episode: episode)
                            }
                            if episodes.count > visible.count {
                                Button {
                                    showAllSheetEpisodes = true
                                } label: {
                                    DetailEpisodeChip(
                                        label: "…",
                                        selected: false)
                                }
                                .buttonStyle(.droplet)
                                .accessibilityLabel(
                                    "展开全部选集")
                            }
                        }
                    }
                    .scrollClipDisabled()
                }
            }
        }
    }

    private func sheetEpisodeLink(
        item: VodItem, episode: Episode
    ) -> some View {
        let label = PortraitPlayerLogic
            .episodeNumber(fromTitle: episode.title)
            .map(String.init) ?? episode.title
        let selected = episode.id
            == (item.episodeGroups.first(
                where: { $0.source == selectedSheetSource })
                ?? item.defaultEpisodeGroup)?
            .episodes.first?.id
        return Group {
            if let onPickSourceItem {
                Button {
                    searchTask?.cancel()
                    onPickSourceItem(item, episode)
                } label: {
                    DetailEpisodeChip(
                        label: label, selected: selected,
                        watchState: store.episodeWatchState(
                            itemTitle: item.title,
                            episode: episode))
                }
            } else {
                NavigationLink {
                    ResolvePlayView(item: item, episode: episode)
                } label: {
                    DetailEpisodeChip(
                        label: label, selected: selected,
                        watchState: store.episodeWatchState(
                            itemTitle: item.title,
                            episode: episode))
                }
            }
        }
        .buttonStyle(.droplet)
        .accessibilityLabel(episode.title)
    }

    @ViewBuilder
    private var sheetRelatedSection: some View {
        let related = Array(relatedResults.prefix(12))
        // 换源模式不露相关推荐：点进去推详情再推播放
        // 又叠出两个界面；换源只选同名片源原地换。
        if !related.isEmpty, onPickSourceItem == nil {
            VStack(alignment: .leading, spacing: 12) {
                Text("相关推荐")
                    .font(.title3.weight(.bold))
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 14) {
                        ForEach(related) { item in
                            NavigationLink {
                                PosterDestinationView(item: item)
                            } label: {
                                VStack(alignment: .leading,
                                       spacing: 7) {
                                    ZStack(alignment: .topTrailing) {
                                        CachedPosterImage(
                                            url: item.pic
                                                .flatMap(
                                                    URL.init(
                                                        string:)),
                                            maxPixel:
                                                PosterImageLoader
                                                .wallMaxPixel
                                        ) { image in
                                            image.resizable()
                                                .scaledToFill()
                                                .frame(width: 168,
                                                       height: 95)
                                                .clipped()
                                        } placeholder: {
                                            MusePosterPlaceholder()
                                                .frame(width: 168,
                                                       height: 95)
                                        }
                                        if let score = item.score,
                                           let value =
                                            Double(score),
                                           value > 0 {
                                            Text("★ \(score)")
                                                .font(.caption
                                                    .weight(.bold))
                                                .foregroundStyle(
                                                    Theme.amber)
                                                .padding(
                                                    .horizontal, 8)
                                                .padding(
                                                    .vertical, 4)
                                                .background(
                                                    .black.opacity(
                                                        0.55),
                                                    in: Capsule())
                                                .padding(7)
                                        }
                                    }
                                    .frame(width: 168, height: 95)
                                    .clipShape(RoundedRectangle(
                                        cornerRadius: 12))
                                    Text(item.displayTitle)
                                        .font(.subheadline
                                            .weight(.semibold))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                        .frame(width: 168,
                                               alignment: .leading)
                                }
                            }
                            .buttonStyle(.droplet)
                        }
                    }
                }
                .scrollClipDisabled()
            }
        }
    }

    /// 展开浮层时拉最优源详情补简介/选集；拉不到
    /// 就只用发现页带来的简介，不挡找片源播放。
    private func fetchSheetDetailIfNeeded() async {
        guard sheetDetailItem == nil,
              !fetchingSheetDetail,
              let best = rankedSources.first,
              let site = store.site(forKey: best.siteKey)
        else { return }
        fetchingSheetDetail = true
        defer { fetchingSheetDetail = false }
        if best.episodeGroups.isEmpty {
            if let full = try? await APIClient.detail(
                site: site, vodId: best.vodId) {
                sheetDetailItem = full
            }
        } else {
            sheetDetailItem = best
        }
    }

    /// 年份 · 类型 · 评分，有什么写什么，不编造。
    private var detailMetaLine: String? {
        var parts: [String] = []
        if let year = context?.year, !year.isEmpty {
            parts.append(year)
        }
        if let genres = context?.genres, !genres.isEmpty {
            parts.append(genres.prefix(3)
                .joined(separator: " / "))
        }
        if let rating = context?.rating, !rating.isEmpty {
            parts.append("评分 " + rating)
        }
        return parts.isEmpty ? nil
            : parts.joined(separator: " · ")
    }

    /// 片源列表卡：透明玻璃浮在背景底部，一次
    /// 露五个源，往下滑看后面；快、画质好的
    /// 在前面（AutoSourcePicker 排序）。
    /// 片源行：只显示名称和分辨率，不带名次、速度、图标。
    private func sourceRowLabel(_ item: VodItem) -> some View {
        HStack(spacing: 8) {
            Text(item.siteName)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            Spacer(minLength: 0)
            if let resolution = AutoSourcePicker
                .resolutionLabel(item) {
                Text(resolution)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.8))
            }
        }
        .padding(.horizontal, 12)
        .frame(height: AutoSourceCardLayout.sourceRowHeight)
        .contentShape(Rectangle())
    }

    private var sourceListCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("选一个源播放")
                    .font(.subheadline.weight(.bold))
                if searching {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white)
                    Text(rankedSources.isEmpty
                         ? "先搜前 30 个源"
                         : "已找到 \(rankedSources.count) 个")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.75))
                }
                Spacer(minLength: 0)
                if directPortrait != true {
                Button {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        showSourceList = false
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.footnote.bold())
                        .frame(width: 28, height: 28)
                        .contentShape(Circle())
                }
                .buttonStyle(.droplet)
                .accessibilityLabel("收起片源")
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
            if rankedSources.isEmpty {
                HStack(spacing: 10) {
                    Text(searching ? "寻找片源…"
                         : (!showRelated
                            && !relatedResults.isEmpty
                            ? "没有同名片源" : "没有找到"))
                        .font(.subheadline)
                    Spacer(minLength: 0)
                    if !searching && !showRelated
                        && !relatedResults.isEmpty {
                        Button("相关结果") {
                            showRelated = true
                        }
                        .font(.subheadline)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .liquidGlassCapsule(onDark: true,
                                            clear: true)
                        .buttonStyle(.droplet)
                    }
                }
                .padding(.horizontal, 12)
                .frame(height:
                    AutoSourceCardLayout.sourceRowHeight)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(
                            rankedSources.enumerated()),
                            id: \.element.id) { index, item in
                            Group {
                                if let onPickSourceItem {
                                    Button {
                                        searchTask?.cancel()
                                        searching = false
                                        onPickSourceItem(item, nil)
                                    } label: {
                                        sourceRowLabel(item)
                                    }
                                } else {
                                    // 手动选源：搜索中点源
                                    // 立刻停搜、跳播放页
                                    // 准备选中源，不等搜完、
                                    // 不自动选别的源。
                                    Button {
                                        searchTask?.cancel()
                                        searching = false
                                        pickedItem = item
                                    } label: {
                                        sourceRowLabel(item)
                                    }
                                }
                            }
                            .buttonStyle(.droplet)
                            if index < rankedSources.count - 1 {
                                Divider()
                                    .overlay(
                                        .white.opacity(0.18))
                                    .padding(.leading, 12)
                            }
                        }
                    }
                }
                .frame(height: AutoSourceCardLayout
                    .sourceListHeight(
                        count: rankedSources.count))
                .scrollBounceBehavior(.basedOnSize)
                if !searching && !relatedResults.isEmpty {
                    Button(showRelated
                           ? "同名结果" : "相关结果") {
                        showRelated.toggle()
                    }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .buttonStyle(.droplet)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }
            }
        }
        .frame(maxWidth: PadLayout.isPad
               ? AutoSourceCardLayout.padCardMaxWidth
               : AutoSourceCardLayout.phoneCardMaxWidth)
        .liquidGlass(cornerRadius: 22,
                     onDark: true, shell: true)
        .environment(\.colorScheme, .dark)
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.35),
                radius: 6, y: 2)
        .frame(maxWidth: .infinity)
    }



    /// 进页判定：iPhone/iPad 一律直达播放自动找源。
    private func decideDirectPortrait(size: CGSize) {
        guard directPortrait == nil,
              size.width > 0, size.height > 0 else { return }
        #if os(iOS)
        directPortrait = PortraitPlayerLogic
            .shouldDirectPortraitPlay(
                isPad: PadLayout.isPad,
                windowWidth: Double(size.width),
                windowHeight: Double(size.height))
        #else
        directPortrait = false
        #endif
    }

    /// 滑动返回动作：先停搜索再清路径弹回发现页，
    /// 没给 onBack 时用 dismiss 兜底。
    private func goBack() {
        searchTask?.cancel()
        if let onBack {
            onBack()
        } else {
            dismiss()
        }
    }

    /// 推入模式自带顶栏：海报详情只留返回圆钮
    /// （外壳已撤出，不再双顶栏）；改了片名、背景
    /// 撤掉后才回搜索框 + 助手。返回键保留，
    /// 全屏滑动返回同时可用。
    private var pushedHeader: some View {
        HStack(spacing: 10) {
            Button { goBack() } label: {
                Image(systemName: "chevron.left")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(showsPosterBackdrop
                                     ? .white : .primary)
                    .frame(width: 40, height: 40)
                    .contentShape(Circle())
            }
            .buttonStyle(.droplet)
            .liquidGlassCircle(onDark: showsPosterBackdrop,
                               shell: true)
            .accessibilityLabel("返回")
            if showsPosterBackdrop {
                Spacer()
            } else {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(showsPosterBackdrop
                                     ? .white.opacity(0.8)
                                     : .secondary)
                TextField("片名", text: $keyword)
                    .foregroundStyle(showsPosterBackdrop
                                     ? .white : .primary)
                    .tint(showsPosterBackdrop ? .white : nil)
                    .submitLabel(.search)
                    .onSubmit { startSearch() }
                if searching {
                    ProgressView()
                        .controlSize(.small)
                        .tint(showsPosterBackdrop ? .white : nil)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .liquidGlassCapsule(onDark: showsPosterBackdrop,
                                shell: true)
            AssistantCornerButton(onDark: showsPosterBackdrop)
            }
        }
        .padding(.horizontal, PadLayout.isPad
                     ? MuseDesign.pagePaddingPad
                     : MuseDesign.pagePaddingPhone)
        .padding(.top, 6)
        .padding(.bottom, 8)
        .shadow(color: showsPosterBackdrop
                ? .black.opacity(0.35) : .clear,
                radius: 6, y: 2)
    }

    private func startSearch() {
        searchTask?.cancel()
        searchTask = Task { await search() }
    }

    /// 播放页返回继续搜：保留已找到的源，
    /// 新结果合并进来不清空重来。
    private func resumeSearch() {
        searchTask?.cancel()
        searchTask = Task {
            await search(preserveResults: true)
        }
    }

    private func search(
        preserveResults: Bool = false
    ) async {
        let query = keyword.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return }
        searching = true
        searched = true
        if !preserveResults {
            results = []
            relatedResults = []
        }
        showRelated = false
        elapsedBySiteKey = [:]
        sheetDetailItem = nil
        var terms = history.filter { $0 != query }
        terms.insert(query, at: 0)
        historyRaw = terms.prefix(12).joined(separator: "\n")
        if isPreciseSearch {
            // 发现页点海报：只认同名，相关结果单独兜底，
            // 完全不符的直接丢掉，不再刷满一屏。
            let priorityKeys = store.pinnedSiteKeys
                + (store.customSearchOrder
                   ? store.searchOrderKeys : [])
            let found = await SearchEngine.searchPrecise(
                sites: store.supportedSites, title: query,
                prioritySiteKeys: priorityKeys
            ) { exact, related, elapsed in
                if !Task.isCancelled {
                    // 继续搜时合并已找到的源，
                    // 不清空、不重复。
                    let kept = preserveResults
                        ? results.filter { old in
                            !exact.contains {
                                $0.id == old.id
                            }
                        } : []
                    results = exact + kept
                    relatedResults = related
                    elapsedBySiteKey = elapsed
                }
            }
            if !Task.isCancelled {
                let kept = preserveResults
                    ? results.filter { old in
                        !found.exact.contains {
                            $0.id == old.id
                        }
                    } : []
                results = found.exact + kept
                relatedResults = found.related
                elapsedBySiteKey = found.elapsedBySiteKey
            }
        } else {
            // 限流并发+流式出结果+12 秒截止，不等最慢的源。
            _ = await SearchEngine.search(
                sites: store.supportedSites, keyword: query
            ) { streamed in
                if !Task.isCancelled { results = streamed }
            }
        }
        if !Task.isCancelled { searching = false }
    }
}


/// 点「立即播放」：自动拉最优源详情、续上次那集或
/// 第一集直接播，不用再进详情页点一次播放。
struct AutoPlayBestView: View {
    @EnvironmentObject private var store: Store
    @State var item: VodItem
    @State private var failed = false

    private var episode: Episode? {
        store.resumeEpisode(for: item)
            ?? item.defaultFirstEpisode
    }

    var body: some View {
        Group {
            if let episode {
                ResolvePlayView(item: item, episode: episode)
            } else {
                // 直接进播放页补详情起播，找不到在
                // 播放页明说可换源，不停详情/解析页。
                DirectPortraitPlayView(item: item)
            }
        }
        .cinemaBackground()
        .task {
            guard item.episodeGroups.isEmpty,
                  let site = store.site(forKey: item.siteKey)
            else {
                if item.episodeGroups.isEmpty { failed = true }
                return
            }
            if let full = try? await APIClient.detail(
                site: site, vodId: item.vodId) {
                item = full
            }
            if item.episodeGroups.isEmpty { failed = true }
        }
    }
}

// MARK: - Live TV
//
// 频道带编号（同名多线路合并成一个编号），列表/播放页都能
// 数字换台；播放页失败自动重连/换核/换线，手动换线保留。

struct LiveView: View {
    @EnvironmentObject private var store: Store
    @State private var keyword = ""
    @State private var showPad = false
    @State private var tunedEntry: LiveChannelEntry?
    /// APTV 式分组横排：全部 / 收藏 / 各分组，点哪个看哪个。
    @State private var selectedGroup = "全部"
    /// 直播选源：顶部横排选全部源或某个源，只看选中源频道。
    @State private var showAddSource = false
    @State private var newSourceName = ""
    @State private var newSourceURL = ""
    @State private var importingSource = false
    @State private var sourceStatus: String?
    @State private var sourceSucceeded: Bool?

    private var entries: [LiveChannelEntry] {
        LiveLineup.entries(from: store.liveChannels)
    }

    private var groupNames: [String] {
        var seen: [String] = []
        for entry in entries where !seen.contains(entry.group) {
            seen.append(entry.group)
        }
        return seen
    }

    private var visible: [LiveChannelEntry] {
        var list = entries
        if selectedGroup == "收藏" {
            list = list.filter { store.isFavoriteChannel($0.asChannel) }
        } else if selectedGroup != "全部" {
            list = list.filter { $0.group == selectedGroup }
        }
        if !keyword.isEmpty {
            list = list.filter {
                $0.name.localizedCaseInsensitiveContains(keyword)
                    || String($0.number) == keyword
            }
        }
        return list
    }

    var body: some View {
        NavigationStack {
            Group {
                if store.playlists.isEmpty {
                    VStack(spacing: 16) {
                        EmptyHint(
                            title: "还没有直播源",
                            message: "添加 M3U / TXT 直播源，或在「设置」从已导入的订阅里拉取直播。"
                        )
                        Button {
                            showAddSource = true
                        } label: {
                            Label("添加直播源", systemImage: "plus")
                                .font(.headline)
                        }
                        .buttonStyle(.droplet)
                    }
                } else {
                    VStack(spacing: 0) {
                        sourceBar
                        groupBar
                        if visible.isEmpty {
                            EmptyHint(title: "这个分组没有频道",
                                      message: "换个分组看看。")
                        } else {
                            ScrollView {
                                LazyVGrid(
                                    columns: [GridItem(
                                        .adaptive(minimum:
                                            PadLayout.isPad ? 212 : 158),
                                        spacing: PadLayout.isPad ? 16 : 12)],
                                    spacing: 14
                                ) {
                                    ForEach(visible) { entry in
                                        channelCard(entry)
                                    }
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 12)
                            }
                        }
                    }
                }
            }
            .cinemaBackground()
            .navigationTitle("直播")
            // 直播是底栏根页，左上不要返回键（真机反馈
            // 根页也冒出系统返回键）；点频道进播放页的
            // 返回在播放页自己身上，不受这里影响。
            .navigationBarBackButtonHidden(true)
            .searchable(text: $keyword, prompt: "频道名或编号")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showAddSource = true
                    } label: {
                        Label("添加直播源", systemImage: "plus")
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showPad = true
                    } label: {
                        Label("数字换台", systemImage: "number.square")
                    }
                    .disabled(entries.isEmpty)
                }
            }
            .sheet(isPresented: $showPad) {
                LiveNumberPadView(entries: entries) { number in
                    guard let entry = LiveLineup.entry(
                        number: number, in: entries) else { return false }
                    tunedEntry = entry
                    return true
                }
                .blurredMenuBackground()
            }
            .sheet(isPresented: $showAddSource) {
                addSourceSheet
            }
            .navigationDestination(item: $tunedEntry) { entry in
                LivePlayerView(entries: entries,
                               startIndex: entry.number - 1)
            }
        }
    }

    /// 选源横排：全部源 / 每个已导入的源（带频道数），
    /// 点哪个只看哪个；长按某个源可刷新或删除。
    private var sourceBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                sourceChip(name: "全部源", count: store.allChannels.count,
                           url: "")
                ForEach(store.playlists) { playlist in
                    sourceChip(name: playlist.name,
                               count: playlist.channels.count,
                               url: playlist.urlString)
                        .contextMenu {
                            Button {
                                Task {
                                    try? await store.importPlaylist(
                                        urlString: playlist.urlString,
                                        name: playlist.name,
                                        select: false)
                                }
                            } label: {
                                Label("刷新这个源",
                                      systemImage: "arrow.clockwise")
                            }
                            Button(role: .destructive) {
                                store.playlists.removeAll {
                                    $0.id == playlist.id
                                }
                                selectedGroup = "全部"
                            } label: {
                                Label("删除这个源", systemImage: "trash")
                            }
                        }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }

    private func sourceChip(name: String, count: Int,
                            url: String) -> some View {
        let selected = store.selectedLiveSourceURL == url
        return Button {
            withAnimation(.easeInOut(duration: 0.2)) {
                store.selectedLiveSourceURL = url
                selectedGroup = "全部"
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: selected
                      ? "checkmark.circle.fill" : "antenna.radiowaves.left.and.right")
                    .font(.caption.bold())
                Text(name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text("\(count)")
                    .font(.caption.bold().monospacedDigit())
                    .opacity(0.75)
            }
            .foregroundStyle(selected ? Color.white : .primary)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(selected ? Theme.amber
                        : Color.primary.opacity(0.08),
                        in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.droplet)
        .accessibilityLabel("直播源 \(name)，\(count) 个频道")
    }

    private var addSourceSheet: some View {
        NavigationStack {
            Form {
                Section("直播源") {
                    TextField("名称（可不填）", text: $newSourceName)
                    TextField("M3U / TXT 地址", text: $newSourceURL)
                    if let sourceStatus {
                        InlineConfirmStatus(
                            text: sourceStatus,
                            succeeded: sourceSucceeded,
                            busy: importingSource)
                    }
                }
                Section {
                    ConfirmActionButton(
                        title: "确定添加并选中",
                        busyTitle: "添加中…", busy: importingSource,
                        disabled: newSourceURL
                            .trimmingCharacters(in: .whitespaces)
                            .isEmpty) {
                        importingSource = true
                        sourceSucceeded = nil
                        sourceStatus = "正在添加直播源，拉取频道列表中…"
                        Task {
                            do {
                                try await store.importPlaylist(
                                    urlString: newSourceURL,
                                    name: newSourceName)
                                selectedGroup = "全部"
                                newSourceName = ""
                                newSourceURL = ""
                                sourceSucceeded = true
                                sourceStatus = "已添加并选中，共 \(store.allChannels.count) 个频道。"
                                importingSource = false
                                // 先在原页给回馈，停一下再关。
                                try? await Task.sleep(
                                    nanoseconds: 900_000_000)
                                showAddSource = false
                                sourceStatus = nil
                                sourceSucceeded = nil
                            } catch {
                                sourceSucceeded = false
                                sourceStatus = "导入失败，检查地址能不能打开，再点「确定添加并选中」。"
                                importingSource = false
                            }
                        }
                    }
                }
            }
            .navigationTitle("添加直播源")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showAddSource = false }
                }
            }
        }
        .blurredMenuBackground()
    }

    /// 分组横排（央视/卫视/地方…），选中胶囊高亮。
    private var groupBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(["全部", "收藏"] + groupNames, id: \.self) { name in
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            selectedGroup = name
                        }
                    } label: {
                        Text(name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(selectedGroup == name
                                             ? Color.white : .primary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(
                                selectedGroup == name
                                    ? Theme.amber
                                    : Color.primary.opacity(0.08),
                                in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.droplet)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }

    /// 频道卡：16:9 台标略图 + 编号/LIVE 角标 + 台名 + 正在播。
    /// M3U 带 tvg-logo 的显示台标；没台标的用深海渐变 + 台名
    /// 占位，每台都有图、不留白。
    private func channelCard(_ entry: LiveChannelEntry) -> some View {
        NavigationLink {
            LivePlayerView(entries: entries,
                           startIndex: entry.number - 1)
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                thumbnail(entry)
                HStack(spacing: 5) {
                    Text("\(entry.number)")
                        .font(.caption.bold().monospacedDigit())
                        .foregroundStyle(Theme.amber)
                    Text(entry.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if entry.lineCount > 1 {
                        Text("\(entry.lineCount)线")
                            .font(.caption2.bold())
                            .foregroundStyle(.secondary)
                    }
                }
                if let tvgId = entry.tvgId,
                   let now = EPGParser.nowPlaying(
                       store.epgPrograms, channel: tvgId) {
                    Text(now.title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    Text(entry.group)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.droplet)
        .overlay(alignment: .topTrailing) {
            Button {
                store.toggleFavoriteChannel(entry.asChannel)
            } label: {
                Image(systemName: store.isFavoriteChannel(entry.asChannel)
                      ? "heart.fill" : "heart")
                    .font(.caption.bold())
                    .foregroundStyle(store.isFavoriteChannel(entry.asChannel)
                                     ? .red : .white)
                    .frame(width: 30, height: 30)
                    .background(Color.black.opacity(0.4), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.droplet)
            .padding(6)
            .accessibilityLabel("收藏 \(entry.name)")
        }
    }

    private func thumbnail(_ entry: LiveChannelEntry) -> some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.04, green: 0.16, blue: 0.30),
                         Color(red: 0.02, green: 0.07, blue: 0.16)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
            CachedPosterImage(
                url: entry.logo.flatMap(URL.init(string:)),
                maxPixel: 720
            ) { image in
                image.resizable().scaledToFit()
                    .padding(14)
            } placeholder: {
                VStack(spacing: 5) {
                    Image(systemName: "tv.fill")
                        .font(.title2)
                        .foregroundStyle(.white.opacity(0.85))
                    Text(entry.name)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                }
            }
            VStack {
                HStack {
                    Text("LIVE")
                        .font(.caption2.weight(.black))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.red, in: Capsule())
                    Spacer()
                }
                Spacer()
                if entry.supportsCatchup {
                    HStack {
                        Label("回放", systemImage: "clock.arrow.circlepath")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.black.opacity(0.55),
                                        in: Capsule())
                        Spacer()
                    }
                }
            }
            .padding(7)
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14)
            .strokeBorder(Color.primary.opacity(0.10)))
        .shadow(color: .black.opacity(0.16), radius: 6, y: 3)
    }
}

// MARK: - Favorites

struct FavoritesView: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        NavigationStack {
            Group {
                if store.favorites.isEmpty && store.favoriteChannels.isEmpty {
                    EmptyHint(title: "还没有收藏", message: "在详情页或直播列表里点爱心就能收藏。")
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 24) {
                            if !store.favorites.isEmpty {
                                LazyVGrid(columns: posterColumns, spacing: 6) {
                                    ForEach(store.favorites) { item in
                                        NavigationLink {
                                            PosterDestinationView(item: item)
                                        } label: {
                                            PosterCard(item: item)
                                        }
                                        .buttonStyle(.droplet)
                                    }
                                }
                                .padding(.horizontal)
                            }
                            if !store.favoriteChannels.isEmpty {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text("收藏的频道").font(.headline)
                                    ForEach(store.favoriteChannels) { channel in
                                        NavigationLink {
                                            // 收藏频道也走数字换台/手动换线：
                                            // 在频道表里就从它的编号开始播，
                                            // 不在（列表已删）就单频道播放。
                                            let lineup = LiveLineup.entries(
                                                from: store.allChannels)
                                            if let index = LiveLineup.index(
                                                of: channel, in: lineup) {
                                                LivePlayerView(
                                                    entries: lineup,
                                                    startIndex: index)
                                            } else {
                                                LivePlayerView(
                                                    entries: LiveLineup.entries(
                                                        from: [channel]),
                                                    startIndex: 0)
                                            }
                                        } label: {
                                            Label(
                                                "\(channel.name) · \(channel.group)",
                                                systemImage: "tv"
                                            )
                                        }
                                    }
                                }
                                .padding(.horizontal)
                            }
                        }
                        .padding(.vertical)
                    }
                }
            }
            .cinemaBackground()
            .navigationTitle("收藏")
        }
    }
}

// MARK: - Settings
//
// 设置首页是单独导航列表：每项一行、只留主字（无摘要小字），
// 订阅源 / 网盘 / 媒体库 / 本地文件等都分开显示，点行进各自副页。
// 现有功能全部保留可达。不含观影统计 / 剧集提醒 / 手机遥控。

/// 懒构建导航目的地：NavigationLink 默认会急切构建 destination，
/// 设置列表若全量预建（连带嵌套的播放器/扫码登录/媒体库
/// 等页面及其单例初始化），真机点进设置就可能秒退。包一层后
/// 只在真正点进副页时才构建那一页。
struct LazyDestinationView<Content: View>: View {
    let build: () -> Content
    var body: some View { build() }
}

/// 个人资料头像：系统内置（Muse 本人会动/软件图标/鲸鱼/符号）
/// 或相册自定义。自定义图只存本机 Documents，不云同步、不上传。
enum ProfileAvatar {
    static let nameKey = "profileName"
    static let kindKey = "profileAvatarKind"
    static let systemKind = "system"
    static let whaleKind = "whale"
    static let museKind = "muse"
    /// 软件图标的图片（紫蓝 M + 星光，和桌面图标同一张）。
    static let appIconKind = "appIcon"
    static let customKind = "custom"

    struct Option {
        let kind: String
        let label: String
    }

    static let builtInOptions: [Option] = [
        Option(kind: systemKind, label: "系统"),
        Option(kind: museKind, label: "Muse"),
        Option(kind: appIconKind, label: "软件图标"),
        Option(kind: whaleKind, label: "鲸鱼"),
        Option(kind: "symbol:play.fill", label: "播放"),
        Option(kind: "symbol:film.fill", label: "电影"),
        Option(kind: "symbol:star.fill", label: "星星"),
        Option(kind: "symbol:moon.fill", label: "月亮"),
        Option(kind: "symbol:music.note", label: "音乐"),
    ]

    /// 只有 Muse 本人是活的：个人资料里也放会动的本人视频，
    /// 不是一张静态图（用户 2026-12-24：「头像你动起来」）。
    static func isAnimated(_ kind: String) -> Bool {
        kind == museKind
    }

    /// 图片类头像对应的资产名；Muse 是其静态兜底图
    /// （减少动态效果时用）。符号/系统/自定义返回 nil。
    static func imageName(for kind: String) -> String? {
        switch kind {
        case museKind: return "Avatar"
        case appIconKind: return "AppIconArt"
        case whaleKind: return "Logo"
        default: return nil
        }
    }

    /// 符号类 kind 形如 "symbol:film.fill"；其余（系统/未知）
    /// 回到系统默认 person.fill。
    static func symbol(for kind: String) -> String {
        let prefix = "symbol:"
        guard kind.hasPrefix(prefix) else { return "person.fill" }
        let name = String(kind.dropFirst(prefix.count))
        return name.isEmpty ? "person.fill" : name
    }

    static func displayName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return (trimmed.isEmpty || trimmed == "我的片库") ? "Muse One" : trimmed
    }

    static var customFileURL: URL {
        FileManager.default.urls(for: .documentDirectory,
                                 in: .userDomainMask)[0]
            .appendingPathComponent("profile-avatar.jpg")
    }

    static func loadCustomData() -> Data? {
        try? Data(contentsOf: customFileURL)
    }

    static func saveCustomData(_ data: Data) throws {
        try data.write(to: customFileURL, options: .atomic)
    }

    static func removeCustom() {
        try? FileManager.default.removeItem(at: customFileURL)
    }

    /// 相册原图可能好几 MB，缩到最长边 512 再存，头像够清、
    /// 每次打开设置解码也快。解不了就返回 nil 用原数据。
    static func normalizedJPEG(_ data: Data) -> Data? {
        #if canImport(UIKit)
        guard let image = UIImage(data: data) else { return nil }
        let longest = max(image.size.width, image.size.height)
        guard longest > 512 else { return image.jpegData(compressionQuality: 0.85) }
        let scale = 512 / longest
        let target = CGSize(width: image.size.width * scale,
                            height: image.size.height * scale)
        let renderer = UIGraphicsImageRenderer(size: target)
        let resized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        return resized.jpegData(compressionQuality: 0.85)
        #else
        return nil
        #endif
    }
}

/// 个人资料里的 Muse 头像：本人视频会动，工作 / 休息 / 高兴 /
/// 无奈每 6 秒轮换（和设置页助手形象同一套状态），再叠轻微
/// 呼吸缩放与歪头，圆形小尺寸也一眼看得出他是活的。
/// 助手真在思考/找片时切工作；减少动态效果时静止成静态图。
struct AnimatedMuseProfileAvatar: View {
    let size: CGFloat
    @ObservedObject private var presence = MusePresence.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var figureState: AssistantFigureState = .happy
    @State private var bobbing = false

    private var effectiveState: AssistantFigureState {
        presence.moodOverride == .working ? .working : figureState
    }

    var body: some View {
        Group {
            if reduceMotion {
                Image("Avatar").resizable().scaledToFill()
            } else {
                AvatarVideoView(fixedMood: effectiveState.mood.rawValue)
            }
        }
        .frame(width: size, height: size)
        // 呼吸缩放 + 歪头都在圆形裁切内做，放大一点盖住
        // 旋转露出的边，不会出现空角。
        .scaleEffect(reduceMotion ? 1 : (bobbing ? 1.08 : 1.03))
        .rotationEffect(.degrees(reduceMotion ? 0
                                  : (bobbing ? 1.6 : -1.6)))
        .task {
            guard !reduceMotion else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(6))
                guard presence.moodOverride != .working else { continue }
                withAnimation(.spring(response: 0.45,
                                      dampingFraction: 0.75)) {
                    figureState = figureState.next
                }
            }
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.15)
                            .repeatForever(autoreverses: true)) {
                bobbing = true
            }
        }
    }
}

/// 子页背景开关：轻量页跳过影院氛围（四团大模糊），
/// 其余子页保持原样。
private struct CinemaBackgroundUnless: ViewModifier {
    let lightweight: Bool
    func body(content: Content) -> some View {
        if lightweight {
            content
        } else {
            content.cinemaBackground()
        }
    }
}

/// 设置卡表面：默认液态玻璃；plain 用实底（关于页轻量，
/// iPad 大卡玻璃折射 + 背景模糊叠加易拖满 GPU）。
private struct CardSurface: ViewModifier {
    let plain: Bool
    func body(content: Content) -> some View {
        if plain {
            content.background(
                Color.primary.opacity(0.06),
                in: RoundedRectangle(cornerRadius: 20))
        } else {
            content.glassCard(cornerRadius: 20)
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject private var store: Store
    @State private var subscriptionURL = ""
    @State private var playlistURL = ""
    @State private var playlistName = ""
    @State private var busy = false
    @State private var message: String?
    // 检查更新结果当场显示在按钮下方：设置首页 alert 在
    // 「更新」副页里不出现，要返回才弹，看起来像没反应。
    @State private var updateStatus: String?
    // 订阅结果直接显示在「添加订阅源」按钮下方：结果原先只靠
    // 设置首页的 alert，人在「订阅源」副页时弹窗不出现，
    // 多仓导入又要等一会儿，看起来像按键失效（同助手测试连接）。
    @State private var subscriptionStatus: String?
    @State private var subscriptionSucceeded: Bool?
    // 直播/插件/TMDB/字幕密钥同理：确定键下方当场回馈，
    // 不靠设置首页弹窗（副页里不出现，要返回才看得到）。
    @State private var liveBusy = false
    @State private var pullingLives = false
    // 设置里仓行/源行长按同款四项（置顶/源测试/刷新/删除）：
    // 测试弹限定范围的检测页，刷新状态写在行里当场可见。
    @State private var settingsWarehouseToTest: SubscriptionRecord?
    @State private var settingsWarehouseToDelete: SubscriptionRecord?
    @State private var settingsRefreshingWarehouses: Set<String> = []
    @State private var settingsWarehouseStatus: [String: String] = [:]
    // 设置里订阅源和全部订阅源同款图片卡，满一屏后
    // 下面加「更多」，点一次加载全部。
    @State private var settingsViewportSize = CGSize(
        width: PadLayout.isPad ? 1180 : 390,
        height: PadLayout.isPad ? 820 : 844)
    @State private var settingsWarehouseExpanded = false
    @State private var settingsSiteToTest: Site?
    @State private var settingsSiteToDelete: Site?
    @State private var settingsRefreshingSites: Set<String> = []
    @State private var settingsSiteStatus: [String: String] = [:]
    @State private var liveStatus: String?
    @State private var liveSucceeded: Bool?
    @State private var pluginStatus: String?
    @State private var pluginSucceeded: Bool?
    @State private var checkingGateway = false
    @State private var jarGatewayURLDraft = ""
    @State private var jarGatewayTokenDraft = ""
    @State private var pluginDraftLoaded = false
    @State private var tmdbKeyDraft = ""
    @State private var tmdbStatus: String?
    @State private var tmdbSucceeded: Bool?
    @State private var subtitleKeyDraft = ""
    @State private var subtitleKeyStatus: String?
    @State private var subtitleKeySucceeded: Bool?
    @State private var cloudSyncStatus: String?
    @State private var cloudSyncSucceeded: Bool?
    @State private var speedResults: [(site: Site, result: SiteProbe.Result)] = []
    // 测速行要显示仓名（同名源多仓都有，只看源名分不清
    // 是哪个仓的）；测速开始时一次算好存快照，不逐行扫仓。
    @State private var speedWarehouseNames: [String: String] = [:]
    @State private var testing = false
    @State private var speedDone = 0
    @State private var showingAddDrive = false
    @State private var showingSampleStream = false
    @AppStorage("aiEndpoint") private var aiEndpoint = AIModelPreset.recommended.endpoint
    // 密钥只存钥匙串，不再明文存 UserDefaults。
    @State private var aiKey = AIKeyStore.load()
    @AppStorage("aiModel") private var aiModel = AIModelPreset.recommended.model
    @AppStorage(AIConnection.enabledKey) private var assistantEnabled = true
    @AppStorage(AIConnection.methodKey) private var aiMethod = "apiKey"
    @AppStorage(AIConnection.providerKey) private var aiProvider = "deepseek"
    @AppStorage(AIConnection.interfaceKey) private var aiInterface = "chat"
    // 连接先填草稿、点「确定保存」才写入：真机反馈填完地址和
    // 密钥看不到确定键、不知道有没有生效，所以不再边打边存。
    @State private var aiServerDraft = ""
    @State private var aiKeyDraft = ""
    @State private var aiModelDraft = ""
    @State private var aiMethodDraft = "apiKey"
    @State private var aiProviderDraft = "deepseek"
    @State private var aiInterfaceDraft = "chat"
    @State private var aiDraftLoaded = false
    @State private var testingConnection = false
    // 测试/保存结果直接显示在按钮下方：结果原先只靠设置首页的
    // alert，人在「助手」子页时弹窗不出现，看起来像没反应。
    @State private var aiTestStatus: String?
    @State private var aiTestSucceeded: Bool?
    @State private var aiSaveStatus: String?
    @State private var aiSaveSucceeded: Bool?
    @State private var assistantNameStatus: String?
    @State private var confirmingRemoveKey = false
    @FocusState private var aiFieldFocused: Bool
    @AppStorage(AppearanceCustom.appearanceKey)
    private var appearance = AppearanceCustom.defaultAppearance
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
    @AppStorage("glassIntensity") private var glassIntensity = 0.5
    @AppStorage("uiStyle") private var uiStyle = "glass"
    // 外观页收纳：默认全收，点哪项只展开哪项。
    @State private var expandedAppearance: String?
    @AppStorage("tmdbKey") private var tmdbKey = ""
    @AppStorage("trailerAutoplay") private var trailerAutoplay = true
    @AppStorage("playbackKernel") private var playbackKernel = "av"
    @AppStorage("visibleTabs") private var visibleTabs = AppTab.defaultTabs
    @ObservedObject private var network = NetworkMonitor.shared
    @AppStorage(CacheSettings.wifiOnlyKey)
    private var wifiOnlyCache = false
    @AppStorage(CacheSettings.cellular4KReminderKey)
    private var cellular4KReminder = true
    @AppStorage(CacheSettings.limitKey)
    private var cacheLimitMB = CacheSettings.defaultLimitMB
    @AppStorage(CacheSettings.playbackKey)
    private var playbackCacheSeconds = CacheSettings.defaultPlaybackSeconds
    @AppStorage(CacheSettings.liveKey)
    private var liveCacheSeconds = CacheSettings.defaultLiveSeconds
    @State private var cacheSizeText = "计算中…"
    @State private var speedText: String?
    @State private var measuringSpeed = false
    @State private var clearingCache = false
    @State private var confirmingClearCache = false
    @ObservedObject private var parentalLock = ParentalLock.shared
    @ObservedObject private var cloudSync = CloudSyncManager.shared
    @ObservedObject private var wake = WakeWordListener.shared
    @ObservedObject private var points = PointsStore.shared
    @AppStorage(AssistantIdentity.nameKey) private var assistantName = "Muse One"
    @State private var nameDraft = ""
    @AppStorage(Onboarding.seenKey) private var hasSeenOnboarding = false
    @AppStorage(BufferingAnimationStyle.storageKey)
    private var bufferingStyleRaw = BufferingAnimationStyle.default.rawValue
    @AppStorage("companionMode") private var companionMode = true
    @AppStorage("aiVoiceReply") private var aiVoiceReply = false
    @AppStorage("aiVoiceStyle") private var aiVoiceStyle = "natural"
    @AppStorage("aiNeuralVoice") private var aiNeuralVoice = true
    @AppStorage("aiNaturalVoiceSource")
    private var aiNaturalVoiceSource = "follow"
    @AppStorage("aiNaturalVoiceName") private var aiNaturalVoiceName = "marin"
    @AppStorage(EmotionalSpeech.systemVoiceKey)
    private var aiSystemVoiceIdentifier = ""
    @State private var voiceKeyDraft = ""
    @State private var voiceKeySaved = !AIKeyStore.loadVoiceKey().isEmpty
    @State private var runningVoice = false
    @State private var voiceRunStatus: String?
    @State private var voiceRunSucceeded: Bool?
    @AppStorage("jarGatewayURL") private var jarGatewayURL = ""
    @AppStorage("jarGatewayToken") private var jarGatewayToken = ""
    @StateObject private var speechPreview = SpeechReply()
    @AppStorage("aiMemory") private var aiMemory = ""
    @AppStorage("openSubtitlesKey") private var openSubtitlesKey = ""
    // 个人资料：昵称 + 头像（系统内置可选，也可从相册自定义）。
    @AppStorage(ProfileAvatar.nameKey) private var profileName = ""
    @AppStorage(ProfileAvatar.kindKey)
    private var profileAvatarKind = ProfileAvatar.systemKind
    @State private var customAvatarData: Data? = ProfileAvatar.loadCustomData()
    @State private var showingProfileEditor = false
#if !os(tvOS)
    @State private var profilePhotoItem: PhotosPickerItem?
#endif
    var body: some View {
        NavigationStack {
            if parentalLock.isLocked {
                // 儿童模式：设置整页（含源管理/删除）被 PIN 挡住，行为不变。
                PINEntryView(title: "儿童模式已开启",
                             subtitle: "输入 PIN 才能进入设置") { pin in
                    parentalLock.unlock(pin: pin)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .cinemaBackground()
                .navigationTitle("设置")
            } else {
            ScrollView {
                // 参考视频的设置结构：顶部头卡 + 一列清单式分组，
                // 每行彩色图标+浅色主字，点行进各自副页；
                // 头卡用鲸鱼深海底色（与图标/开场同色系）。
                // 整齐版（2026-12-25 用户定版）：全设置统一一套
                // 规矩——组标题小灰字、卡片圆角 20、行高 56、
                // 图标 36 方托、主字 17、右侧当前值 + 箭头。
                // 分组顺序：播放 / 源与插件 / 外观 / 数据 / 助手 / 其他，
                // 功能一个不少，只统一排版，不推翻已定版的样子。
                VStack(alignment: .leading, spacing: 22) {
                    brandHeader
                    playbackGroup
                    sourcesGroup
                    appearanceGroup
                    dataGroup
                    assistantGroup
                    settingsGroup("其他") {
                        settingRow("积分与 Pro", "crown",
                                   slot: "settings.pro",
                                   value: points.isPro() ? "Pro" : nil) { proPage }
                        settingRow("关于 Muse One", "info.circle",
                                   slot: "settings.about",
                                   value: appVersionText) { aboutPage }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                // iPad 设置收成居中一列，不横着摊满整屏。
                .frame(maxWidth: PadLayout.isPad ? 860 : .infinity)
                .frame(maxWidth: .infinity)
            }
            .cinemaBackground()
            .navigationTitle("设置")
            .task { await refreshCacheSize() }
            .sheet(isPresented: $showingAddDrive) { AddDriveView().blurredMenuBackground() }
            .sheet(isPresented: $showingProfileEditor) { profileEditor.blurredMenuBackground() }
            .alert("提示", isPresented: Binding(
                get: { message != nil },
                set: { if !$0 { message = nil } }
            )) {
                Button("好") { message = nil }
            } message: {
                Text(message ?? "")
            }
            }
        }
    }

    // MARK: 首页头卡

    private var brandHeader: some View {
        // 参考个人资料页结构、原创实现：鲸鱼图片做顶部头图，
        // 个人头像圆形压在头图下沿正中，昵称在头像下方；
        // 点头像编辑个人资料（系统头像可选、相册自定义）。
        // 设置每项图标各有自己的颜色，文字保持浅灰；
        // 不加观看统计（用户明确去掉过）。
        VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                // 头图原图是 1024×614 的横版（整条鲸鱼 + one）。
                // iPad 卡片很宽，若 scaledToFill 只会截出中间一条，
                // 鲸鱼头尾和 one 都被裁掉、分不清是什么。改成深海
                // 渐变打底 + 整图 scaledToFit 完整显示，两侧留的
                // 深海底和原图同色系，看起来是一整片海。
                LinearGradient(
                    colors: [Color(red: 0.01, green: 0.14, blue: 0.42),
                             Color(red: 0.00, green: 0.05, blue: 0.24)],
                    startPoint: .top, endPoint: .bottom)
                Image("Logo")
                    .resizable().scaledToFit()
                    .frame(maxWidth: .infinity,
                           maxHeight: profileBannerHeight)
                    .frame(maxWidth: .infinity,
                           maxHeight: .infinity, alignment: .center)
                LinearGradient(
                    colors: [.black.opacity(0.28), .clear,
                             .black.opacity(0.30)],
                    startPoint: .top, endPoint: .bottom)
            }
            .frame(height: profileBannerHeight)
            .clipShape(RoundedRectangle(cornerRadius: 24))
            .overlay(RoundedRectangle(cornerRadius: 24)
                .strokeBorder(.white.opacity(0.14), lineWidth: 1))
            .shadow(color: Color(red: 0.02, green: 0.16, blue: 0.30)
                .opacity(0.35), radius: 14, y: 6)

            Button { showingProfileEditor = true } label: {
                profileAvatar(size: profileAvatarSize)
            }
            .buttonStyle(.droplet)
            .padding(.top, -profileAvatarSize / 2)
            .accessibilityLabel("个人资料，点按编辑头像和昵称")

            Text(ProfileAvatar.displayName(profileName))
                .font(.title3.weight(.black))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .padding(.top, 8)
            if points.isPro() {
                Label("Muse One Pro", systemImage: "crown.fill")
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Color.primary.opacity(0.10),
                                in: Capsule())
                    .padding(.top, 6)
            }
            Color.clear.frame(height: 2)
        }
    }

    private var profileBannerHeight: CGFloat {
        #if os(tvOS)
        return 300
        #else
        // iPad 卡片宽，头图加高让整条鲸鱼显示得大而完整；
        // 手机宽度和原图比例接近，保持原高。
        return PadLayout.isPad ? 260 : 190
        #endif
    }

    private var profileAvatarSize: CGFloat {
        #if os(tvOS)
        return 140
        #else
        return 88
        #endif
    }

    /// 个人头像：自定义相册图 / 会动的 Muse 本人 / 软件图标 /
    /// 鲸鱼 / 系统符号，统一圆形白描边，压在鲸鱼头图上也清楚。
    @ViewBuilder
    private func profileAvatar(size: CGFloat) -> some View {
        Group {
            if profileAvatarKind == ProfileAvatar.customKind,
               let customAvatarData,
               let image = customAvatarImage(customAvatarData) {
                image.resizable().scaledToFill()
            } else if ProfileAvatar.isAnimated(profileAvatarKind) {
                AnimatedMuseProfileAvatar(size: size)
            } else if let imageName = ProfileAvatar.imageName(
                        for: profileAvatarKind) {
                Image(imageName).resizable().scaledToFill()
            } else {
                ZStack {
                    Circle().fill(LinearGradient(
                        colors: [Color(white: 0.88), Color(white: 0.72)],
                        startPoint: .top, endPoint: .bottom))
                    Image(systemName: ProfileAvatar.symbol(
                        for: profileAvatarKind))
                        .font(.system(size: size * 0.46, weight: .semibold))
                        .foregroundStyle(Color(white: 0.12))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(.white, lineWidth: 4))
        .shadow(color: .black.opacity(0.28), radius: 10, y: 4)
    }

    private func customAvatarImage(_ data: Data) -> Image? {
        #if canImport(UIKit)
        if let image = UIImage(data: data) { return Image(uiImage: image) }
        #elseif canImport(AppKit)
        if let image = NSImage(data: data) { return Image(nsImage: image) }
        #endif
        return nil
    }

    // MARK: 个人资料编辑（昵称 + 系统头像 + 相册自定义）

    private var profileEditor: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    profileAvatar(size: 110)
                        .padding(.top, 6)
                    TextField("昵称", text: $profileName)
                        .font(.title3.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 14).padding(.vertical, 12)
                        .background(Color.primary.opacity(0.04),
                                    in: RoundedRectangle(cornerRadius: 12))
                    VStack(alignment: .leading, spacing: 12) {
                        Text("系统头像")
                            .font(.headline.weight(.bold))
                        LazyVGrid(
                            columns: [GridItem(.adaptive(minimum: 68),
                                               spacing: 14)],
                            spacing: 14) {
                            ForEach(ProfileAvatar.builtInOptions,
                                    id: \.kind) { option in
                                Button {
                                    profileAvatarKind = option.kind
                                } label: {
                                    VStack(spacing: 6) {
                                        profileAvatarPreview(
                                            kind: option.kind, size: 60)
                                            .overlay(
                                                Circle().strokeBorder(
                                                    Color.primary,
                                                    lineWidth:
                                                        profileAvatarKind
                                                        == option.kind
                                                        ? 3 : 0))
                                        Text(option.label)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.primary)
                                    }
                                }
                                .buttonStyle(.droplet)
                                .accessibilityLabel(
                                    "头像\(option.label)"
                                    + (profileAvatarKind == option.kind
                                       ? "，已选中" : ""))
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .glassCard()
                    #if !os(tvOS)
                    PhotosPicker(selection: $profilePhotoItem,
                                 matching: .images) {
                        Label("从相册选择头像", systemImage: "photo")
                            .font(.headline.weight(.bold))
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                    }
                    .buttonStyle(.droplet)
                    .glassCard()
                    .onChange(of: profilePhotoItem) { _, item in
                        guard let item else { return }
                        Task {
                            do {
                                if let data = try await item
                                    .loadTransferable(type: Data.self) {
                                    await MainActor.run {
                                        applyCustomAvatar(data)
                                    }
                                }
                            } catch {
                                // 读不到相册图就保持当前头像，不报错。
                            }
                        }
                    }
                    #endif
                    if profileAvatarKind == ProfileAvatar.customKind {
                        Button(role: .destructive) {
                            ProfileAvatar.removeCustom()
                            customAvatarData = nil
                            profileAvatarKind = ProfileAvatar.systemKind
                        } label: {
                            Text("移除自定义头像")
                                .font(.headline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                        }
                        .buttonStyle(.droplet)
                    }
                    Text("头像和昵称只存在这台设备上。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            }
            .cinemaBackground()
            .navigationTitle("个人资料")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { showingProfileEditor = false }
                        .fontWeight(.bold)
                }
            }
        }
    }

    /// 编辑页里每个系统头像的预览（不看当前选中项）；
    /// Muse 预览也是会动的本人，选之前就看得出他是活的。
    @ViewBuilder
    private func profileAvatarPreview(kind: String,
                                      size: CGFloat) -> some View {
        Group {
            if ProfileAvatar.isAnimated(kind) {
                AnimatedMuseProfileAvatar(size: size)
            } else if let imageName = ProfileAvatar.imageName(for: kind) {
                Image(imageName).resizable().scaledToFill()
            } else {
                ZStack {
                    Circle().fill(LinearGradient(
                        colors: [Color(white: 0.88), Color(white: 0.72)],
                        startPoint: .top, endPoint: .bottom))
                    Image(systemName: ProfileAvatar.symbol(for: kind))
                        .font(.system(size: size * 0.46, weight: .semibold))
                        .foregroundStyle(Color(white: 0.12))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }

    private func applyCustomAvatar(_ data: Data) {
        let processed = ProfileAvatar.normalizedJPEG(data) ?? data
        try? ProfileAvatar.saveCustomData(processed)
        customAvatarData = processed
        profileAvatarKind = ProfileAvatar.customKind
    }

    /// 整齐版分组：组标题小灰字在卡外，卡内多行等高、
    /// 行间细分隔线（学参考的结构感觉，原创实现）。
    private func settingsGroup<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)
            VStack(spacing: 0) { content() }
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
                .glassCard(cornerRadius: 20)
        }
    }

    private func settingRow<Dest: View>(_ title: String, _ icon: String,
                                        slot: String? = nil,
                                        value: String? = nil,
                                        @ViewBuilder dest: @escaping () -> Dest) -> some View {
        NavigationLink { LazyDestinationView { dest() } } label: {
            HStack(spacing: 14) {
                settingIcon(icon, slot: slot)
                Text(title)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 12)
                if let value, !value.isEmpty {
                    Text(value)
                        .font(.system(size: 15))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.primary.opacity(0.32))
            }
            .frame(maxWidth: .infinity, minHeight: 56,
                   alignment: .leading)
            .contentShape(Rectangle())
            .overlay(alignment: .bottom) {
                Divider().padding(.leading, 50)
            }
        }
        .buttonStyle(.droplet)
        .accessibilityLabel(value.map { "\(title)，\($0)" } ?? title)
    }

    /// 右侧当前值文案：只报真实状态，拿不到就不显示、不编造。
    private var appearanceValueText: String {
        switch appearance {
        case "light": return "浅色"
        case "auto": return "跟随系统"
        default: return "深色"
        }
    }

    private var kernelValueText: String {
        // 按设置里真实选中的偏好报，名称与可选项一致。
        switch playbackKernel {
        case "auto": return "自动"
        case "vlc": return "VLC 核"
        case "strong": return "强核 mpv"
        default: return "AVPlayer"
        }
    }

    /// 设置图标：每项自己的颜色 + 同色淡圆托；
    /// 水滴/徽章样式自带托底，不再叠一层。
    private func settingIcon(_ icon: String,
                             slot: String?) -> some View {
        let color = slot.flatMap {
            AppearanceCustom.resolvedSettingsIconColor(
                slot: $0, overridesRaw: iconColorOverrides,
                isLight: Theme.isLight)
        } ?? Color.primary.opacity(0.68)
        return ZStack {
            if iconStyle != "droplet" && iconStyle != "badge" {
                // 整齐版：统一 36 方托 + 白图标，每项自己的颜色。
                RoundedRectangle(cornerRadius: 10)
                    .fill(color)
                StyledIcon(base: icon, color: .white, size: 18)
            } else {
                StyledIcon(base: icon, color: color, size: 20)
            }
        }
        .frame(width: 36, height: 36)
    }

    private var appVersionText: String {
        let version = Bundle.main
            .object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            ?? "开发版"
        if let build = Bundle.main
            .object(forInfoDictionaryKey: "CFBundleVersion") as? String {
            return "\(version) 开发版（\(build)）"
        }
        return "\(version) 开发版"
    }

    private func subpage<Content: View>(_ title: String,
                                        lightweight: Bool = false,
                                        @ViewBuilder content: () -> Content) -> some View {
        ScrollView {
            VStack(spacing: 16) { content() }
                .padding(.horizontal, 12)
                .padding(.vertical, 14)
        }
        // 轻量页（关于）：纯色底，不铺四团大模糊氛围光，
        // iPad 全屏 blur + 玻璃卡叠加会把 GPU 拖满、点按发滞。
        .background {
            if lightweight {
                Theme.background.ignoresSafeArea()
            }
        }
        .modifier(CinemaBackgroundUnless(lightweight: lightweight))
        // 量窗口尺寸：订阅源卡算一屏几张（满一屏 + 更多）。
        // 只在尺寸真变了才写父级状态：无条件写会让整个
        // SettingsView（几千行）反复重绘，子页点按被饿死，
        // 真机关于页卡死即此。轻量页不量尺寸。
        .background {
            if !lightweight {
                GeometryReader { proxy in
                    Color.clear
                        .onAppear {
                            updateSettingsViewport(proxy.size)
                        }
                        .onChange(of: proxy.size) { _, size in
                            updateSettingsViewport(size)
                        }
                }
            }
        }
        .navigationTitle(title)
    }

    private func updateSettingsViewport(_ size: CGSize) {
        guard abs(size.width - settingsViewportSize.width) > 2
            || abs(size.height - settingsViewportSize.height) > 2
        else { return }
        settingsViewportSize = size
    }

    // MARK: 单独导航列表（每项一行、各自副页）

    private var sourcesGroup: some View {
        settingsGroup("源与插件") {
            settingRow("订阅源", "antenna.radiowaves.left.and.right",
                       slot: "settings.subscription",
                       value: store.subscriptions.isEmpty
                           ? nil : "\(store.subscriptions.count) 个仓") {
                subpage("订阅源") { subscriptionCard }
            }
            settingRow("直播源", "tv",
                       slot: "settings.live",
                       value: store.playlists.isEmpty
                           ? nil : "\(store.playlists.count) 个") {
                subpage("直播源") { liveCard }
            }
            settingRow("插件源", "puzzlepiece.extension",
                       slot: "settings.plugin") {
                subpage("插件源") { pluginCard }
            }
            settingRow("源测速", "gauge.medium",
                       slot: "settings.speed") {
                subpage("源测速") { speedCard }
            }
            settingRow("网盘", "externaldrive",
                       slot: "settings.drive",
                       value: store.drives.isEmpty
                           ? nil : "\(store.drives.count) 个") {
                subpage("网盘") { driveCard }
            }
            settingRow("媒体库", "server.rack",
                       slot: "settings.library",
                       value: store.mediaServers.isEmpty
                           ? nil : "\(store.mediaServers.count) 个") { MediaServersView() }
            settingRow("本地文件", "folder",
                       slot: "settings.local") { LocalFilesView() }
            settingRow("发现", "safari",
                       slot: "settings.discover") {
                subpage("发现") { discoverCard }
            }
        }
    }

    private var playbackGroup: some View {
        settingsGroup("播放") {
            settingRow("播放", "play.rectangle",
                       slot: "settings.playback",
                       value: kernelValueText) {
                subpage("播放") { playbackCard }
            }
            settingRow("字幕", "captions.bubble",
                       slot: "settings.subtitle",
                       value: openSubtitlesKey.isEmpty ? nil : "已保存") {
                subpage("字幕") { subtitleCard }
            }
            settingRow("陪看", "eyes",
                       slot: "settings.companion",
                       value: companionMode ? "开" : "关") {
                subpage("陪看") { companionCard }
            }
        }
    }

    private var appearanceGroup: some View {
        settingsGroup("外观") {
            settingRow("外观", "paintbrush",
                       slot: "settings.appearance",
                       value: appearanceValueText) {
                subpage("外观") { appearanceCard }
            }
            settingRow("底部栏", "rectangle.bottomthird.inset.filled",
                       slot: "settings.bottombar") {
                subpage("底部栏") { bottomBarCard }
            }
        }
    }

    private var dataGroup: some View {
        settingsGroup("数据") {
            settingRow("iCloud 同步", "icloud",
                       slot: "settings.icloud",
                       value: cloudSync.enabled ? "开" : "关") {
                subpage("iCloud 同步") { iCloudCard }
            }
            settingRow("播放历史", "clock.arrow.circlepath",
                       slot: "settings.history",
                       value: store.history.isEmpty
                           ? nil : "\(store.history.count) 条") { PlaybackHistoryView() }
            settingRow("我的下载", "arrow.down.circle",
                       slot: "settings.downloads") { DownloadsView() }
            settingRow("缓存", "internaldrive",
                       slot: "settings.cache",
                       value: cacheSizeText) {
                subpage("缓存") { cacheCard }
            }
            settingRow("儿童模式", "lock.shield",
                       slot: "settings.kids") { KidsModeView() }
        }
    }

    private var assistantGroup: some View {
        settingsGroup("助手") {
            settingRow("助手", "sparkles",
                       slot: "settings.assistant",
                       value: assistantEnabled ? assistantName : "关") {
                subpage("助手") { aiCard }
            }
            settingRow("语音与唤醒", "waveform",
                       slot: "settings.voice") {
                subpage("语音与唤醒") { voiceCard }
            }
            settingRow("更新", "arrow.triangle.2.circlepath",
                       slot: "settings.update") {
                subpage("更新") { updateCard }
            }
        }
    }

    private var proPage: some View {
        subpage("积分与 Pro") {
            ProPointsView()
        }
    }

    private var aboutPage: some View {
        subpage("关于 Muse One", lightweight: true) {
            header
            aboutCard
        }
    }

    // MARK: 通用小件

    private var header: some View {
        VStack(spacing: 8) {
            ZStack {
                Circle()
                    .fill(RadialGradient(
                        colors: [Theme.amber.opacity(0.45), .clear],
                        center: .center, startRadius: 14, endRadius: 95))
                    .frame(width: 190, height: 190)
                Circle()
                    .strokeBorder(Theme.amber.opacity(0.5), lineWidth: 1.5)
                    .frame(width: 92, height: 92)
                    .shadow(color: Theme.amber.opacity(0.8), radius: 12)
                Circle()
                    .fill(Theme.amberGradient)
                    .frame(width: 76, height: 76)
                    .shadow(color: Theme.amber.opacity(0.55), radius: 10)
                Image(systemName: "play.fill")
                    .font(.largeTitle.bold())
                    .foregroundStyle(Theme.onAmber)
                    .offset(x: 3)
            }
            Text("MUSE ONE")
                .font(.title2.bold())
                .tracking(6)
            Text("光影之间 · 发现好电影")
                .font(.subheadline)
                .foregroundStyle(Theme.amber)
        }
        .padding(.vertical, 8)
    }

    private func card<Content: View>(_ title: String,
                                     plain: Bool = false,
                                     @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(.primary)
            content()
        }
        .lineSpacing(3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .modifier(CardSurface(plain: plain))
    }

    private func field(_ placeholder: String, text: Binding<String>) -> some View {
        TextField(placeholder, text: text)
            .autocorrectionDisabled()
            #if os(iOS)
            .textInputAutocapitalization(.never)
            #endif
            .padding(.horizontal, 13).padding(.vertical, 12)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
    }

    private func amberButton(_ title: String, disabled: Bool,
                             busy: Bool = false,
                             busyTitle: String? = nil,
                             icon: String = "plus.circle",
                             action: @escaping () -> Void) -> some View {
        ConfirmActionButton(title: title, busyTitle: busyTitle,
                            busy: busy, disabled: disabled,
                            icon: icon, action: action)
    }

    private func linkRow<Dest: View>(_ title: String, _ icon: String,
                                     _ detail: String? = nil,
                                     @ViewBuilder dest: @escaping () -> Dest) -> some View {
        NavigationLink { LazyDestinationView { dest() } } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).foregroundStyle(Theme.amber)
                    .frame(width: 26)
                Text(title).fontWeight(.semibold)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .layoutPriority(1)
                Spacer(minLength: 6)
                if let detail {
                    Text(detail).font(.subheadline).foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Image(systemName: "chevron.right")
                    .font(.subheadline.bold()).foregroundStyle(.secondary)
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.droplet)
    }

    // MARK: 源与网盘的卡片

    private var subscriptionCard: some View {
        card("订阅源") {
            field("订阅地址（单仓 / 多仓 JSON）", text: $subscriptionURL)
                .onSubmit { addSubscription() }
            amberButton(
                "确定添加订阅源",
                disabled: Store
                    .normalizedSubscriptionURLString(subscriptionURL)
                    .isEmpty,
                busy: busy, busyTitle: "添加中…") {
                addSubscription()
            }
            if let subscriptionStatus {
                InlineConfirmStatus(
                    text: subscriptionStatus,
                    succeeded: subscriptionSucceeded,
                    busy: busy || pullingLives)
            }
            if !store.subscriptions.isEmpty {
                amberButton("从订阅拉取直播列表", disabled: busy,
                            busy: pullingLives, busyTitle: "拉取中…",
                            icon: "antenna.radiowaves.left.and.right") {
                    pullSubscriptionLives()
                }
                Divider().opacity(0.3)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("已导入的订阅").font(.subheadline.bold())
                    Text("共 \(store.subscriptions.count) 个仓")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                // 和全部订阅源同款图片卡：中文仓名白字压左下，
                // 置顶排最前。满一屏后下面加「更多」，
                // 点一次加载全部，再点收起。
                LazyVGrid(columns: settingsWarehouseColumns,
                          spacing: 10) {
                    ForEach(visibleSettingsWarehouses) { record in
                        settingsWarehouseCard(record)
                    }
                }
                if WarehouseMorePolicy.hasMore(
                    total: store.subscriptionsPinnedFirst.count,
                    expanded: settingsWarehouseExpanded,
                    pageSize: settingsWarehousePageSize) {
                    WarehouseMoreButton(
                        remaining: WarehouseMorePolicy
                            .remainingCount(
                                total: store
                                    .subscriptionsPinnedFirst.count,
                                expanded:
                                    settingsWarehouseExpanded,
                                pageSize:
                                    settingsWarehousePageSize)) {
                        withAnimation(.easeInOut(duration: 0.3)) {
                            settingsWarehouseExpanded = true
                        }
                    }
                } else if settingsWarehouseExpanded {
                    WarehouseMoreButton(remaining: nil) {
                        withAnimation(.easeInOut(duration: 0.3)) {
                            settingsWarehouseExpanded = false
                        }
                    }
                }
            }
        }
        .sheet(item: $settingsWarehouseToTest) { record in
            NavigationStack {
                DetectSitesView(
                    scopeTitle: "源测试 · \(record.displayName)",
                    scopedSites: store.sites(inWarehouse: record),
                    scopedWarehouseName: record.displayName,
                    autoStart: true,
                    showsCloseButton: true)
            }
        }
        .confirmationDialog("删除这个仓？",
                            isPresented: Binding(
                                get: {
                                    settingsWarehouseToDelete != nil
                                },
                                set: { if !$0 {
                                    settingsWarehouseToDelete = nil
                                } }),
                            titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                if let record = settingsWarehouseToDelete {
                    withAnimation {
                        store.removeWarehouse(record)
                    }
                }
                settingsWarehouseToDelete = nil
            }
            Button("取消", role: .cancel) {
                settingsWarehouseToDelete = nil
            }
        } message: {
            Text("仓里的源会一起移除，之后可以重新导入。")
        }
    }

    /// 设置里仓卡网格列：和全部订阅源同一套
    /// （手机两列、iPad/TV 按宽度多列）。
    private var settingsWarehouseColumns: [GridItem] {
        #if os(tvOS)
        [GridItem(.adaptive(minimum: 300), spacing: 18)]
        #else
        PadLayout.isPad
            ? [GridItem(.adaptive(minimum: 248), spacing: 16)]
            : [GridItem(.flexible(), spacing: 10),
               GridItem(.flexible(), spacing: 10)]
        #endif
    }

    /// 设置页一屏几张仓卡：上方添加框等占掉约 320，
    /// 剩下的高度才算列表的一屏。
    private var settingsWarehousePageSize: Int {
        #if os(tvOS)
        let minCardWidth = 300.0
        #else
        let minCardWidth = PadLayout.isPad ? 248.0 : 160.0
        #endif
        return WarehouseMorePolicy.pageSize(
            viewportWidth: Double(settingsViewportSize.width) - 60,
            viewportHeight: Double(settingsViewportSize.height),
            minCardWidth: minCardWidth,
            reservedHeight: 320)
    }

    private var visibleSettingsWarehouses: [SubscriptionRecord] {
        Array(store.subscriptionsPinnedFirst.prefix(
            WarehouseMorePolicy.visibleCount(
                total: store.subscriptionsPinnedFirst.count,
                expanded: settingsWarehouseExpanded,
                pageSize: settingsWarehousePageSize)))
    }

    /// 设置里一个仓的图片卡：和全部订阅源同款
    /// （照片背景 + 仓名/源数白字压左下 + 右上图钉），
    /// 点卡进仓看源，长按置顶/源测试/刷新/删除。
    private func settingsWarehouseCard(
        _ record: SubscriptionRecord
    ) -> some View {
        let pinned = store.isPinned(warehouse: record)
        return NavigationLink {
            WarehouseSourcesView(record: record)
        } label: {
            ZStack(alignment: .bottomLeading) {
                Image(SourceCardArtwork.assetName(
                    siteName: record.displayName,
                    key: record.urlString))
                    .resizable()
                    .scaledToFill()
                LinearGradient(
                    colors: [.clear, .black.opacity(0.68)],
                    startPoint: .center, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 2) {
                    // 中文仓名，不露拼音文件名（feimao → 肥猫）。
                    Text(record.displayName)
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .shadow(color: .black.opacity(0.55),
                                radius: 3, y: 1)
                    Text(settingsWarehouseCardSummary(record))
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.88))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .shadow(color: .black.opacity(0.55),
                                radius: 3, y: 1)
                }
                .padding(12)
                // 右下给开关键留位，仓名/源数不被开关压住。
                .padding(.trailing, 52)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .aspectRatio(1.45, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(.white.opacity(0.14),
                                  lineWidth: 1)
            }
            .opacity(store.isEnabled(warehouse: record) ? 1 : 0.55)
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.droplet)
        .overlay(alignment: .bottomTrailing) {
            WarehousePowerSwitch(
                isOn: store.isEnabled(warehouse: record)) {
                store.setEnabled(
                    !store.isEnabled(warehouse: record),
                    warehouse: record)
            }
            .padding(.trailing, 4)
            .padding(.bottom, 2)
        }
        .overlay(alignment: .topTrailing) {
            Button {
                store.togglePin(warehouse: record)
            } label: {
                Image(systemName: pinned ? "pin.fill" : "pin")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(.black.opacity(0.32), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .padding(8)
            .accessibilityLabel(pinned ? "取消置顶" : "置顶")
        }
        .overlay(alignment: .topLeading) {
            if let status =
                settingsWarehouseStatus[record.urlString] {
                HStack(spacing: 5) {
                    if settingsRefreshingWarehouses
                        .contains(record.urlString) {
                        ProgressView()
                            .controlSize(.small)
                            .tint(.white)
                    }
                    Text(status)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(.black.opacity(0.45), in: Capsule())
                .padding(8)
            }
        }
        .contextMenu {
            ForEach(WarehouseSourceMenuAction.allCases,
                    id: \.self) { action in
                Button(role: action == .delete
                       ? .destructive : nil) {
                    handleSettingsWarehouseMenu(
                        action, record: record)
                } label: {
                    Label(action.title(
                        pinned: pinned,
                        refreshing: settingsRefreshingWarehouses
                            .contains(record.urlString)),
                          systemImage: action
                            .systemImage(pinned: pinned))
                }
                .disabled(action == .refresh
                          && settingsRefreshingWarehouses
                            .contains(record.urlString))
            }
        }
    }

    private func settingsWarehouseCardSummary(
        _ record: SubscriptionRecord
    ) -> String {
        var parts = ["\(record.sites.count) 个源"]
        if !record.lives.isEmpty {
            parts.append("含直播")
        }
        if !store.isEnabled(warehouse: record) {
            parts.append("已关闭")
        }
        return parts.joined(separator: " · ")
    }

    private func handleSettingsWarehouseMenu(
        _ action: WarehouseSourceMenuAction,
        record: SubscriptionRecord
    ) {
        switch action {
        case .pin:
            store.togglePin(warehouse: record)
        case .test:
            settingsWarehouseToTest = record
        case .refresh:
            refreshSettingsWarehouse(record)
        case .delete:
            settingsWarehouseToDelete = record
        }
    }

    /// 设置里长按仓「刷新」：只刷这一个仓，状态写在行里。
    private func refreshSettingsWarehouse(
        _ record: SubscriptionRecord
    ) {
        guard !settingsRefreshingWarehouses
            .contains(record.urlString) else { return }
        settingsRefreshingWarehouses.insert(record.urlString)
        settingsWarehouseStatus[record.urlString] = "刷新中…"
        Task {
            do {
                let updated = try await store
                    .refreshWarehouse(record)
                settingsWarehouseStatus[record.urlString] =
                    "已刷新 · \(updated.sites.count) 个源"
            } catch {
                settingsWarehouseStatus[record.urlString] =
                    "刷新失败，保留旧数据"
            }
            settingsRefreshingWarehouses.remove(record.urlString)
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if !settingsRefreshingWarehouses
                .contains(record.urlString) {
                settingsWarehouseStatus[record.urlString] = nil
            }
        }
    }

    /// 点「添加订阅源」立刻在按钮下方显示进度，结果也显示在
    /// 这里，不再靠设置首页的弹窗（副页里弹窗不出现）。
    private func addSubscription() {
        let url = Store.normalizedSubscriptionURLString(subscriptionURL)
        guard !busy, !url.isEmpty else { return }
        busy = true
        subscriptionSucceeded = nil
        subscriptionStatus = "正在添加订阅源，多仓会逐个展开，请稍等…"
        Task {
            do {
                let warehouses = try await store.importSubscription(
                    urlString: url)
                subscriptionURL = ""
                let jsCount = store.allSites.filter(\.isJSPlugin).count
                let jsonCount = store.allSites.filter(\.isJSONCMS).count
                let head = warehouses > 1
                    ? "多仓导入成功，共展开 \(warehouses) 个仓库、"
                    : "订阅导入成功，共 "
                subscriptionStatus = "\(head)\(store.allSites.count) 个来源：JSON 源 \(jsonCount) 个、JS 插件源 \(jsCount) 个，其余为暂不支持的类型。"
                subscriptionSucceeded = true
            } catch {
                subscriptionStatus = "导入失败：\(error.localizedDescription)"
                subscriptionSucceeded = false
            }
            busy = false
        }
    }

    private func pullSubscriptionLives() {
        guard !busy, !pullingLives else { return }
        pullingLives = true
        subscriptionSucceeded = nil
        subscriptionStatus = "正在从订阅拉取直播列表…"
        Task {
            let count = await store.importSubscriptionLives()
            subscriptionStatus = count > 0
                ? "已导入 \(count) 个直播列表。"
                : "订阅里没有可用的直播列表。"
            subscriptionSucceeded = count > 0
            pullingLives = false
        }
    }

    /// 点「确定添加直播源」立刻在按钮下方显示进度和结果，
    /// 不再靠设置首页弹窗（副页里不出现，要返回才看得到）。
    private func addLivePlaylist() {
        let url = playlistURL.trimmingCharacters(
            in: .whitespacesAndNewlines)
        guard !liveBusy, !url.isEmpty else { return }
        liveBusy = true
        liveSucceeded = nil
        liveStatus = "正在添加直播源，拉取频道列表中…"
        Task {
            do {
                try await store.importPlaylist(
                    urlString: url, name: playlistName)
                playlistURL = ""
                playlistName = ""
                liveStatus = "直播源添加成功，共 \(store.allChannels.count) 个频道，已在直播页选中。"
                liveSucceeded = true
            } catch {
                liveStatus = "添加失败：\(error.localizedDescription) 检查地址能不能打开，再点「确定添加直播源」。"
                liveSucceeded = false
            }
            liveBusy = false
        }
    }

    private var liveCard: some View {
        card("直播源") {
            field("名称（可选）", text: $playlistName)
            field("列表地址（M3U / TXT）", text: $playlistURL)
                .onSubmit { addLivePlaylist() }
            amberButton("确定添加直播源",
                        disabled: playlistURL
                            .trimmingCharacters(in: .whitespaces)
                            .isEmpty,
                        busy: liveBusy, busyTitle: "添加中…") {
                addLivePlaylist()
            }
            if let liveStatus {
                InlineConfirmStatus(text: liveStatus,
                                    succeeded: liveSucceeded,
                                    busy: liveBusy)
            }
            ForEach(store.playlists) { playlist in
                HStack {
                    Image(systemName: "tv")
                        .foregroundStyle(Theme.amber)
                    VStack(alignment: .leading) {
                        Text(playlist.name)
                            .lineLimit(1).truncationMode(.tail)
                        Text("\(playlist.channels.count) 个频道")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(role: .destructive) {
                        store.playlists.removeAll { $0.id == playlist.id }
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.droplet)
                }
            }
        }
    }

    private var pluginCard: some View {
        card("插件源") {
            // 先填草稿、点「确定保存」才写入：以前边打边存，
            // 没有确定键，填完不知道有没有生效、地址对不对。
            field("插件网关地址（JAR/Python/JS）",
                  text: $jarGatewayURLDraft)
                .onSubmit { savePluginGateway() }
            SecureField("网关 Token（可选）",
                        text: $jarGatewayTokenDraft)
                .padding(.horizontal, 13).padding(.vertical, 12)
                .background(Color.primary.opacity(0.04),
                            in: RoundedRectangle(cornerRadius: 10))
                .onSubmit { savePluginGateway() }
            Text("每台设备都要填 Token；地址会经 iCloud 同步到其他设备。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            amberButton("确定保存插件网关", disabled: false,
                        busy: checkingGateway,
                        busyTitle: "已保存，检测网关中…",
                        icon: "checkmark.circle") {
                savePluginGateway()
            }
            if let pluginStatus {
                InlineConfirmStatus(text: pluginStatus,
                                    succeeded: pluginSucceeded,
                                    busy: checkingGateway)
            }
            amberButton("添加内置示例 JS 插件", disabled: false) {
                store.addSamplePlugin()
                pluginSucceeded = true
                pluginStatus = "已添加「示例 JS 插件」，到点播源的来源列表里打开它，可以验证插件管线。"
            }
                .foregroundStyle(.secondary)
        }
        .onAppear {
            if !pluginDraftLoaded {
                jarGatewayURLDraft = jarGatewayURL
                jarGatewayTokenDraft = jarGatewayToken
                pluginDraftLoaded = true
            }
        }
    }

    /// 点「确定保存插件网关」当场回馈：地址不对立刻红字说清，
    /// 对了立刻显示已保存，再在原地检测网关通不通，
    /// 不用返回上一界面、也不用等打开插件源才知道。
    private func savePluginGateway() {
        guard !checkingGateway else { return }
        let url = jarGatewayURLDraft
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let token = jarGatewayTokenDraft
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if url.isEmpty, token.isEmpty {
            jarGatewayURL = ""
            jarGatewayToken = ""
            pluginSucceeded = true
            pluginStatus = "已清除插件网关地址和 Token。"
            return
        }
        guard JarPluginEngine.normalizeGatewayURL(url) != nil else {
            pluginSucceeded = false
            pluginStatus = "地址不对，还没保存：填完整的网关地址，如 https://你的网关.onrender.com，改好再点「确定保存插件网关」。"
            return
        }
        jarGatewayURL = url
        jarGatewayToken = token
        jarGatewayURLDraft = url
        jarGatewayTokenDraft = token
        pluginSucceeded = nil
        checkingGateway = true
        pluginStatus = "已保存，正在检测网关通不通（闲置的免费网关唤醒要等一会儿）…"
        Task {
            let ok = await JarPluginEngine
                .checkGatewayHealth(rawURL: url)
            checkingGateway = false
            pluginSucceeded = ok
            pluginStatus = ok
                ? "已保存，网关连通，JAR/Python/JS 插件源可以打开了。"
                : "已保存，但网关暂时没连通：确认网关服务在运行、地址没填错，稍后再点一次「确定保存插件网关」检测。"
        }
    }

    private var speedCard: some View {
        card("源测速") {
            // 测速含隐藏/失效源一起测，看有没有复活
            // （probeSites 含隐藏、排关掉的仓）。
            amberButton(
                testing
                    ? "测速中… \(speedDone)/\(store.probeSites.count)"
                    : "测试所有源速度（含隐藏）",
                disabled: testing || store.probeSites.isEmpty) {
                // 点按当场切测速中（0/总数），不等任务排上。
                testing = true
                speedResults = []
                speedDone = 0
                Task { await testSpeed() }
            }
            // 数量测速中就显示（已测 x/总数 · 能用 n），
            // 测完明确「能用 n / 共 m」，与检测源页一致。
            if testing || !speedResults.isEmpty {
                Text(SiteProbe.summaryText(
                    counts: SiteProbe.counts(
                        of: speedResults.map {
                            (result: $0.result,
                             hidden: store.isHidden(site: $0.site))
                        }),
                    total: store.probeSites.count,
                    finished: !testing
                        && speedDone
                            >= store.probeSites.count))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if speedResults.contains(where: {
                    store.isPinned(site: $0.site)
                }) {
                    Text(SiteProbe.pinRuleText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if !testing, !speedResults.isEmpty {
                let failed = speedResults.filter { $0.result.isFailed }
                Button("一键整理（快源靠前 · 隐藏失效）") {
                    let done = store.organizeBySpeed(
                        results: speedResults)
                    subscriptionSucceeded = true
                    subscriptionStatus = "已整理：\(done.ordered) 个源按速度排好，隐藏 \(done.hidden) 个失效源（管理里可恢复）。"
                }
                .buttonStyle(.droplet)
                if !failed.isEmpty {
                    Button("隐藏全部失效源") {
                        store.hideSites(
                            keys: failed.map { $0.site.key })
                        subscriptionSucceeded = true
                        subscriptionStatus = "已隐藏 \(failed.count) 个失效源，可在点播源「管理」里恢复。"
                    }
                    .buttonStyle(.droplet)
                }
            }
            ForEach(speedResults, id: \.site.key) { entry in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(entry.site.name).lineLimit(1)
                            if store.isPinned(site: entry.site) {
                                Image(systemName: "pin.fill")
                                    .font(.caption)
                                    .foregroundStyle(Theme.amber)
                            }
                        }
                        Text([settingsSiteStatus[entry.site.key],
                              speedWarehouseNames[entry.site.key],
                              entry.site.kind.label,
                              entry.result.failureReason,
                              store.isHidden(site: entry.site)
                                && entry.result.outcome == .ok
                                ? "已隐藏 · 已恢复可用" : nil]
                            .compactMap { $0 }.joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    if settingsRefreshingSites
                        .contains(entry.site.key) {
                        ProgressView().controlSize(.small)
                    }
                    VStack(alignment: .trailing, spacing: 6) {
                    if entry.result.outcome == .ok {
                        Text("\(entry.result.ms) ms")
                            .foregroundStyle(Theme.amber)
                            .font(.subheadline.bold())
                    } else if entry.result.outcome == .empty {
                        Text("无片单")
                            .foregroundStyle(.secondary)
                            .font(.subheadline.bold())
                    } else {
                        Text("失效").foregroundStyle(.red)
                            .font(.subheadline.bold())
                    }
                    HideSiteButton(site: entry.site)
                    }
                }
                // 隐藏黑白沉底，失效去色，无片单灰显
                // 保留可查；隐藏测活不擅自显示。
                .saturation(SiteProbe.cardStyle(
                    result: entry.result,
                    hidden: store.isHidden(
                        site: entry.site)).saturation)
                .opacity(store.isHidden(site: entry.site)
                         ? 0.75
                         : SiteProbe.groupRank(entry.result) >= 2
                         ? 0.55 : 1)
                .contentShape(Rectangle())
                .contextMenu {
                    ForEach(WarehouseSourceMenuAction.allCases,
                            id: \.self) { action in
                        Button(role: action == .delete
                               ? .destructive : nil) {
                            handleSettingsSiteMenu(
                                action, site: entry.site)
                        } label: {
                            Label(action.title(
                                pinned: store.isPinned(
                                    site: entry.site),
                                refreshing: settingsRefreshingSites
                                    .contains(entry.site.key)),
                                  systemImage: action.systemImage(
                                    pinned: store.isPinned(
                                        site: entry.site)))
                        }
                        .disabled(action == .refresh
                                  && settingsRefreshingSites
                                    .contains(entry.site.key))
                    }
                }
            }
        }
        .sheet(item: $settingsSiteToTest) { site in
            NavigationStack {
                DetectSitesView(
                    scopeTitle: "源测试 · \(site.name)",
                    scopedSites: [site],
                    scopedWarehouseName: speedWarehouseNames[site.key]
                        ?? store.warehouseName(forSiteKey: site.key),
                    autoStart: true,
                    showsCloseButton: true)
            }
        }
        .confirmationDialog("删除这个源？",
                            isPresented: Binding(
                                get: { settingsSiteToDelete != nil },
                                set: { if !$0 {
                                    settingsSiteToDelete = nil
                                } }),
                            titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                if let site = settingsSiteToDelete {
                    store.deleteSite(site)
                    speedResults.removeAll {
                        $0.site.key == site.key
                    }
                }
                settingsSiteToDelete = nil
            }
            Button("取消", role: .cancel) {
                settingsSiteToDelete = nil
            }
        } message: {
            Text("会从点播源和搜索里移除，仓刷新也不会加回来；之后可在管理 → 隐藏或显示源里恢复。")
        }
    }

    private func handleSettingsSiteMenu(
        _ action: WarehouseSourceMenuAction, site: Site
    ) {
        switch action {
        case .pin:
            store.togglePin(site: site)
        case .test:
            settingsSiteToTest = site
        case .refresh:
            refreshSettingsSite(site)
        case .delete:
            settingsSiteToDelete = site
        }
    }

    /// 设置里长按源「刷新」：重拉所在仓，行里换上源的
    /// 最新定义，状态写在副标题里当场可见。
    private func refreshSettingsSite(_ site: Site) {
        guard !settingsRefreshingSites.contains(site.key)
        else { return }
        settingsRefreshingSites.insert(site.key)
        settingsSiteStatus[site.key] = "刷新中…"
        Task {
            do {
                let refreshed = try await store.refreshSite(site)
                PinnedPosterCache.shared
                    .remove(forSiteKey: site.key)
                if let index = speedResults.firstIndex(
                    where: { $0.site.key == site.key }) {
                    speedResults[index].site = refreshed
                }
                settingsSiteStatus[site.key] = "已刷新"
            } catch {
                settingsSiteStatus[site.key] =
                    "刷新失败，保留旧数据"
            }
            settingsRefreshingSites.remove(site.key)
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if !settingsRefreshingSites.contains(site.key) {
                settingsSiteStatus[site.key] = nil
            }
        }
    }

    private func testSpeed() async {
        testing = true
        speedResults = []
        speedDone = 0
        var names: [String: String] = [:]
        for record in store.subscriptions {
            for site in record.sites where names[site.key] == nil {
                names[site.key] = record.displayName
            }
        }
        speedWarehouseNames = names
        // CMS 按网络 96/48 路、JS 6 路、网关 6 路三道探活、
        // 相同源只测一次、慢源让槽不堵队；
        // 结果攒批进界面（24 个或 120ms 刷一次），
        // 几百个源逐个 append 会把整页重排几百轮。
        var pending: [(site: Site, result: SiteProbe.Result)] = []
        var flushScheduled = false
        func flush() {
            flushScheduled = false
            guard !pending.isEmpty else { return }
            // 最近结果落盘，仓内卡片按新结果重排。
            store.recordProbeResults(pending)
            speedResults.append(contentsOf: pending)
            speedDone += pending.count
            pending = []
            // 每批结果刷新时重排一次：能用的放前面
            // （快在前、置顶同组最前），无片单/失效
            // 垫底。不逐个结果重排，列表不乱跳。
            speedResults = SiteProbe.displayOrder(
                speedResults,
                key: { $0.site.key },
                result: { $0.result },
                pinnedKeys: store.pinnedSiteKeys,
                hiddenKeys: Set(store.hiddenSiteKeys))
        }
        await SiteProbe.probeAll(sites: store.probeSites) { site, result in
            pending.append((site: site, result: result))
            // 第一个结果立刻上屏，之后才攒批。
            if speedDone == 0 || pending.count >= 24 {
                flush()
            } else if !flushScheduled {
                flushScheduled = true
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 120_000_000)
                    flush()
                }
            }
        }
        flush()
        testing = false
    }

    private var driveCard: some View {
        card("网盘") {
            linkRow("扫码登录网盘（阿里云盘 / 夸克 / 115）",
                    "qrcode.viewfinder") { QRDriveLoginView() }
            Button {
                showingAddDrive = true
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "externaldrive.badge.plus")
                        .foregroundStyle(Theme.amber).frame(width: 26)
                    Text("添加 AList / WebDAV").fontWeight(.semibold)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.subheadline.bold()).foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.droplet)
            if store.drives.isEmpty {
            }
            ForEach(store.drives) { drive in
                HStack {
                    Image(systemName: "externaldrive.fill")
                        .foregroundStyle(Theme.amber)
                    VStack(alignment: .leading) {
                        Text(drive.name)
                            .lineLimit(1).truncationMode(.tail)
                        Text(drive.kind.isQRLogin ? "\(drive.kind.rawValue) · 扫码登录"
                                                  : drive.kind.rawValue)
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(role: .destructive) {
                        store.drives.removeAll { $0.id == drive.id }
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.droplet)
                }
            }
        }
    }

    private var discoverCard: some View {
        card("发现") {
            SecureField("TMDB API 密钥", text: $tmdbKeyDraft)
                .padding(.horizontal, 14).padding(.vertical, 11)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.05)))
                .onSubmit { saveTMDBKey() }
            amberButton("确定保存 TMDB 密钥", disabled: false,
                        icon: "checkmark.circle") {
                saveTMDBKey()
            }
            if let tmdbStatus {
                InlineConfirmStatus(text: tmdbStatus,
                                    succeeded: tmdbSucceeded)
            }
        }
        .onAppear { tmdbKeyDraft = tmdbKey }
    }

    private func saveTMDBKey() {
        let key = tmdbKeyDraft
            .trimmingCharacters(in: .whitespacesAndNewlines)
        tmdbKey = key
        tmdbKeyDraft = key
        tmdbSucceeded = true
        tmdbStatus = key.isEmpty
            ? "已清除 TMDB 密钥，发现页 TMDB 分类暂不可用。"
            : "已保存 TMDB 密钥，发现页切到 TMDB 就能用。"
    }

    // MARK: 界面的卡片

    private var appearanceCard: some View {
        card("外观") {
            appearancePreview
            // 收纳行：只留主字和箭头，右侧不放小字；
            // 点哪项只展开哪项，再点收回，不再满屏堆选项。
            linkRow("配色主题", "paintpalette") {
                ColorThemePage()
            }
            appearanceSection("mode", "外观模式") {
                Picker("", selection: $appearance) {
                    Text("深色").tag("dark")
                    Text("浅色").tag("light")
                    Text("跟随系统").tag("auto")
                }
                .pickerStyle(.segmented)
            }
            appearanceSection("style", "界面风格") {
                VStack(spacing: 0) {
                    ForEach(AppearanceCustom.styleChoices,
                            id: \.id) { style in
                        appearanceChoiceRow(style.name,
                                            selected: uiStyle == style.id) {
                            uiStyle = style.id
                        }
                    }
                }
            }
            appearanceSection("iconStyle", "图标样式") {
                iconStylePicker
            }
            appearanceSection("accent", "主题色") {
                colorChoiceRow(
                    title: "主题色",
                    choices: AppearanceCustom.accentChoices,
                    selection: $accentChoice,
                    customHex: $accentCustomHex,
                    showsHeader: false)
            }
            appearanceSection("background", "背景色") {
                colorChoiceRow(
                    title: "背景色",
                    choices: AppearanceCustom.backgroundChoices,
                    selection: $backgroundChoice,
                    customHex: $backgroundCustomHex,
                    showsHeader: false)
            }
            appearanceSection("glass", "玻璃强度") {
                #if os(tvOS)
                TVStepper(value: $glassIntensity, range: 0...1, step: 0.1)
                #else
                Slider(value: $glassIntensity, in: 0...1)
                #endif
            }
            appearanceSection("ambient", "氛围强度") {
                #if os(tvOS)
                TVStepper(value: $ambientIntensity, range: 0...1, step: 0.1)
                #else
                Slider(value: $ambientIntensity, in: 0...1)
                #endif
            }
            appearanceSection("iconScheme", "图标配色") {
                IconColorSchemePicker(
                    overridesRaw: $iconColorOverrides,
                    showsTitle: false)
            }
            linkRow("图标颜色（逐个微调）", "paintpalette") {
                IconColorSettingsView()
            }
            Button("恢复默认外观") {
                appearance = AppearanceCustom.defaultAppearance
                uiStyle = "glass"
                accentChoice = "mono"
                backgroundChoice = "default"
                glassIntensity = 0.5
                ambientIntensity = AppearanceCustom.defaultAmbient
                iconColorOverrides = ""
                iconStyle = AppearanceCustom.defaultIconStyle
                expandedAppearance = nil
            }
            .foregroundStyle(Theme.amber)
            .padding(.top, 4)
        }
        .animation(.easeInOut(duration: 0.22),
                   value: expandedAppearance)
    }

    /// 外观收纳行：主字 + 上下箭头，展开内容在行下方。
    private func appearanceSection<Content: View>(
        _ id: String, _ title: String,
        @ViewBuilder content: @escaping () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                expandedAppearance =
                    expandedAppearance == id ? nil : id
            } label: {
                HStack {
                    Text(title).fontWeight(.semibold)
                    Spacer()
                    Image(systemName: expandedAppearance == id
                          ? "chevron.up" : "chevron.down")
                        .font(.subheadline.bold())
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.droplet)
            .accessibilityLabel(title)
            if expandedAppearance == id {
                content()
            }
        }
    }

    private func appearanceChoiceRow(_ title: String,
                                     selected: Bool,
                                     action: @escaping () -> Void)
        -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .fontWeight(selected ? .bold : .regular)
                Spacer()
                if selected {
                    Image(systemName: "checkmark")
                        .font(.subheadline.bold())
                        .foregroundStyle(Theme.amber)
                }
            }
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.droplet)
    }

    /// 图标样式：六款带预览横滑自己挑，默认原生线条。
    private var iconStylePicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(AppearanceCustom.iconStyleChoices,
                            id: \.id) { choice in
                        Button {
                            iconStyle = choice.id
                        } label: {
                            VStack(spacing: 7) {
                                HStack(spacing: 9) {
                                    ForEach(["play.rectangle",
                                             "heart",
                                             "gearshape"],
                                            id: \.self) { symbol in
                                        StyledIcon(
                                            base: symbol,
                                            color: Theme.amber,
                                            size: 17,
                                            style: choice.id)
                                    }
                                }
                                .frame(height: 30)
                                Text(choice.name)
                                    .font(.subheadline.weight(
                                        iconStyle == choice.id
                                            ? .bold : .regular))
                                    .foregroundStyle(.primary)
                                Text(choice.desc)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(width: 104)
                            .padding(.vertical, 11)
                            .background(
                                Color.primary.opacity(
                                    iconStyle == choice.id
                                        ? 0.09 : 0.035),
                                in: RoundedRectangle(
                                    cornerRadius: 16,
                                    style: .continuous))
                            .overlay(RoundedRectangle(
                                cornerRadius: 16,
                                style: .continuous)
                                .strokeBorder(
                                    iconStyle == choice.id
                                        ? Theme.amber : .clear,
                                    lineWidth: 2))
                            .contentShape(RoundedRectangle(
                                cornerRadius: 16,
                                style: .continuous))
                        }
                        .buttonStyle(.droplet)
                        .accessibilityLabel(
                            "图标样式 \(choice.name)")
                    }
                }
                .padding(.vertical, 3)
                .padding(.horizontal, 2)
            }
        }
    }

    /// 外观实时预览：背景渐变 + 主题色图标 + 玻璃卡，
    /// 改任何一项立刻能看到效果，不用退出设置去猜。
    /// Muse One 那一栏不放「播放」胶囊（2026-12-24 用户要求去掉）。
    private var appearancePreview: some View {
        ZStack {
            Theme.background
            Circle()
                .fill(Theme.amber.opacity(
                    (Theme.isLight ? 0.18 : 0.32)
                        * Theme.ambientFactor))
                .frame(width: 150, height: 150)
                .blur(radius: 42)
                .offset(x: -80, y: -34)
            VStack(alignment: .leading, spacing: 10) {
                Text("Muse One")
                    .font(.headline)
                Text("光影之间 · 发现好电影")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    Image(systemName: "heart.fill")
                        .foregroundStyle(Theme.amber)
                    Image(systemName: "star.fill")
                        .foregroundStyle(Theme.amber)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .glassCard(cornerRadius: 18)
            .padding(14)
        }
        .frame(height: 148)
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20)
            .strokeBorder(Color.primary.opacity(0.08)))
    }

    /// 一行颜色选择：色点横排，选中带圈；选「自定义」后
    /// 出现系统取色器（电视版没有取色器，只用预设色）。
    private func colorChoiceRow(
        title: String,
        choices: [ThemeColorChoice],
        selection: Binding<String>,
        customHex: Binding<String>,
        showsHeader: Bool = true
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if showsHeader {
                Text(title)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(choices) { choice in
                        colorSwatch(choice,
                                    selected: selection.wrappedValue
                                        == choice.id,
                                    customHex: customHex.wrappedValue) {
                            selection.wrappedValue = choice.id
                        }
                    }
                }
                .padding(.vertical, 4)
                .padding(.horizontal, 2)
            }
            #if !os(tvOS)
            if selection.wrappedValue == "custom" {
                ColorPicker("自选颜色",
                            selection: Binding(
                                get: {
                                    (ThemeRGB.parse(
                                        hex: customHex.wrappedValue)
                                        ?? ThemeRGB(red: 0.04, green: 0.52,
                                                    blue: 1)).color
                                },
                                set: { newColor in
                                    customHex.wrappedValue =
                                        Self.hexString(of: newColor)
                                }),
                            supportsOpacity: false)
            }
            #endif
        }
    }

    private func colorSwatch(_ choice: ThemeColorChoice,
                             selected: Bool,
                             customHex: String,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                ZStack {
                    Circle()
                        .fill(swatchColor(choice, customHex: customHex))
                        .frame(width: 38, height: 38)
                        .overlay(Circle().strokeBorder(
                            Color.primary.opacity(0.15)))
                    if choice.id == "mono" || choice.id == "default" {
                        // 默认/无色：半黑半白，一眼看出是黑白灰。
                        Circle()
                            .trim(from: 0.25, to: 0.75)
                            .fill(Color(white: 0.12))
                            .frame(width: 38, height: 38)
                    }
                    if selected {
                        Image(systemName: "checkmark")
                            .font(.subheadline.bold())
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.45),
                                    radius: 2)
                    }
                }
                .overlay(Circle().strokeBorder(
                    selected ? Theme.amber : .clear, lineWidth: 2.5)
                    .frame(width: 46, height: 46))
                Text(choice.name)
                    .font(.caption2)
                    .foregroundStyle(selected ? .primary : .secondary)
            }
            .frame(width: 52)
        }
        .buttonStyle(.droplet)
        .accessibilityLabel(choice.name)
    }

    private func swatchColor(_ choice: ThemeColorChoice,
                             customHex: String) -> Color {
        if let rgb = choice.rgb { return rgb.color }
        if choice.id == "custom" {
            return (ThemeRGB.parse(hex: customHex)
                    ?? ThemeRGB(red: 0.04, green: 0.52, blue: 1)).color
        }
        return Color(white: 0.94)
    }

    /// 系统取色器选的颜色转 #RRGGBB 存设置。
    private static func hexString(of color: Color) -> String {
        #if canImport(UIKit)
        var red: CGFloat = 0, green: CGFloat = 0
        var blue: CGFloat = 0, alpha: CGFloat = 0
        UIColor(color).getRed(&red, green: &green,
                              blue: &blue, alpha: &alpha)
        return ThemeRGB(red: Double(red), green: Double(green),
                        blue: Double(blue)).hexString
        #elseif canImport(AppKit)
        let converted = NSColor(color)
            .usingColorSpace(.sRGB) ?? .black
        return ThemeRGB(red: Double(converted.redComponent),
                        green: Double(converted.greenComponent),
                        blue: Double(converted.blueComponent)).hexString
        #else
        return "#0A84FF"
        #endif
    }

    private var bottomBarCard: some View {
        card("底部栏") {
            ForEach(AppTab.allCases.filter { $0 != .assistant }) { tab in
                Toggle(isOn: Binding(
                    // 「设置」常驻不可关：关掉就进不来设置再打开。
                    get: { tab == .settings
                        || visibleTabs.split(separator: ",").contains(Substring(tab.rawValue)) },
                    set: { on in
                        guard tab != .settings else { return }
                        var current = visibleTabs.split(separator: ",").map(String.init)
                        if on {
                            if !current.contains(tab.rawValue) { current.append(tab.rawValue) }
                        } else {
                            current.removeAll { $0 == tab.rawValue }
                        }
                        visibleTabs = current.joined(separator: ",")
                    }
                )) {
                    Label(tab.title, systemImage: tab.icon)
                }
                // 选中绿、未选中红，一眼分清哪几个在底栏里。
                .toggleStyle(.redGreen)
                .disabled(tab == .settings)
            }
        }
    }

    // MARK: 播放的卡片

    private func kernelOptionRow(
        _ option: PlaybackKernelDescriptor) -> some View {
        // 旧存档或未知值按默认 AVPlayer 显示选中，
        // 点任意一项后就写入明确的偏好值。
        let selected = playbackKernel == option.id
            || (option.id == "av"
                && !PlaybackKernelRegistry.options
                    .contains { $0.id == playbackKernel })
        return Button {
            playbackKernel = option.id
        } label: {
            HStack(spacing: 12) {
                Text(option.name)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .frame(width: 104, alignment: .leading)
                Text(option.summary)
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity,
                           alignment: .leading)
                Image(systemName: selected
                      ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(selected
                                     ? Theme.amber
                                     : Color.primary.opacity(0.28))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                selected
                    ? Theme.amber.opacity(0.14)
                    : Color.primary.opacity(0.035),
                in: RoundedRectangle(cornerRadius: 14,
                                     style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14,
                                 style: .continuous)
                    .strokeBorder(
                        selected
                            ? Theme.amber.opacity(0.55)
                            : Color.primary.opacity(0.07),
                        lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 14,
                                           style: .continuous))
        }
        .buttonStyle(.droplet)
        .disabled(!option.isAvailable)
        .opacity(option.isAvailable ? 1 : 0.45)
        .accessibilityLabel(
            "播放内核 \(option.name)，\(option.summary)"
            + (selected ? "，已选中" : ""))
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private var playbackCard: some View {
        card("播放") {
            HStack {
                Text("播放内核")
                Spacer()
                Text(kernelValueText)
                    .foregroundStyle(.secondary)
            }
            // 自动 / AV / VLC / mpv 都能点选，写入的
            // playbackKernel 正是 PlayerView 起播读的偏好。
            VStack(spacing: 8) {
                ForEach(PlaybackKernelRegistry.options) { option in
                    kernelOptionRow(option)
                }
            }
            Toggle(isOn: $trailerAutoplay) {
                Text("自动预告")
            }
            Divider().opacity(0.3)
            // 缓冲等待动画：六款轻量线条光点，点一款就换，
            // 预览和真机缓冲同一画法（见 BufferingAnimation）。
            // 只留主字不加小字说明（2026-12-27 定）。
            HStack {
                Text("缓冲动画")
                Spacer()
                Text(BufferingAnimationStyle.resolved(
                    bufferingStyleRaw).title)
                    .foregroundStyle(.secondary)
            }
            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 10),
                          GridItem(.flexible(), spacing: 10),
                          GridItem(.flexible(), spacing: 10)],
                spacing: 12) {
                ForEach(BufferingAnimationStyle.allCases) { style in
                    Button {
                        bufferingStyleRaw = style.rawValue
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            BufferingAnimationPreview(style: style)
                                .overlay(alignment: .topTrailing) {
                                    if BufferingAnimationStyle
                                        .resolved(bufferingStyleRaw)
                                        == style {
                                        Image(systemName:
                                                "checkmark.circle.fill")
                                            .foregroundStyle(.white)
                                            .background(
                                                Circle().fill(
                                                    Color.black
                                                        .opacity(0.45)))
                                            .padding(5)
                                    }
                                }
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12)
                                        .strokeBorder(
                                            BufferingAnimationStyle
                                                .resolved(
                                                    bufferingStyleRaw)
                                                == style
                                                ? Theme.amber
                                                : Color.primary
                                                    .opacity(0.08),
                                            lineWidth:
                                                BufferingAnimationStyle
                                                    .resolved(
                                                        bufferingStyleRaw)
                                                    == style
                                                    ? 2 : 1))
                            Text(style.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("缓冲动画 \(style.title)")
                }
            }
            HStack {
                Text("失败自救")
                Spacer()
                Text("自动重试 · 换核 · 换线")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var subtitleCard: some View {
        card("字幕") {
            SecureField("OpenSubtitles API Key",
                        text: $subtitleKeyDraft)
                .padding(.horizontal, 14).padding(.vertical, 11)
                .background(Color.primary.opacity(0.04),
                            in: RoundedRectangle(cornerRadius: 12))
                .onSubmit { saveSubtitleKey() }
            amberButton("确定保存字幕密钥", disabled: false,
                        icon: "checkmark.circle") {
                saveSubtitleKey()
            }
            if let subtitleKeyStatus {
                InlineConfirmStatus(text: subtitleKeyStatus,
                                    succeeded: subtitleKeySucceeded)
            }
        }
        .onAppear { subtitleKeyDraft = openSubtitlesKey }
    }

    private func saveSubtitleKey() {
        let key = subtitleKeyDraft
            .trimmingCharacters(in: .whitespacesAndNewlines)
        openSubtitlesKey = key
        subtitleKeyDraft = key
        subtitleKeySucceeded = true
        subtitleKeyStatus = key.isEmpty
            ? "已清除 OpenSubtitles 密钥。"
            : "已保存 OpenSubtitles 密钥，播放时搜字幕就能用。"
    }

    private var companionCard: some View {
        card("陪看") {
            Toggle(isOn: $companionMode) {
                Label("\(assistantName) 陪看", systemImage: "eyes")
            }
        }
    }

    // MARK: 数据的卡片

    private var iCloudCard: some View {
        card("iCloud 同步") {
            Toggle(isOn: $cloudSync.enabled) {
                Label("iCloud 同步", systemImage: "icloud")
            }
            HStack(spacing: 6) {
                Image(systemName: cloudSync.enabled && cloudSync.isAvailable
                      ? "checkmark.icloud.fill" : "icloud.slash")
                    .foregroundStyle(cloudSync.enabled && cloudSync.isAvailable
                                     ? Theme.amber : .secondary)
                Text(cloudSync.statusText)
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            if let last = cloudSync.lastSyncRequestAt {
                Text("上次同步 \(syncTimeText(last))")
            }
            if let received = cloudSync.lastReceivedAt {
                Text("上次收到更新 \(syncTimeText(received))")
            }
            Button {
                let accepted = cloudSync.synchronizeNow()
                cloudSyncSucceeded = accepted
                cloudSyncStatus = accepted
                    ? "已请求同步。iCloud 由系统调度，到达其他设备可能需要一点时间。"
                    : "同步请求没被系统接受：确认已登录 iCloud，且开发者账号已开启 iCloud 能力。"
            } label: {
                Label("立即同步", systemImage: "arrow.triangle.2.circlepath.icloud")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
            }
            .buttonStyle(.droplet)
            .disabled(!cloudSync.enabled)
            if let cloudSyncStatus {
                InlineConfirmStatus(text: cloudSyncStatus,
                                    succeeded: cloudSyncSucceeded)
            }
        }
    }

    private func syncTimeText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter.string(from: date)
    }

    private var cacheCard: some View {
        card("缓存") {
            Toggle(isOn: $wifiOnlyCache) {
                Label("仅 Wi-Fi 缓存", systemImage: "wifi")
            }
            // 不再常显网络状态行；只在仅 Wi-Fi 开着且
            // 缓存被暂停时提醒一句，免得不知道为什么没缓存。
            if wifiOnlyCache, !network.isOnWiFiOrWired {
                InlineConfirmStatus(
                    text: "缓存已暂停，连 Wi-Fi 后恢复。",
                    succeeded: false)
            }
            Text("打开后离线下载、海报预取和下一集预热只在 Wi-Fi 下进行，在线播放不受影响。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Toggle(isOn: $cellular4KReminder) {
                Label("移动网络播 4K 提醒", systemImage: "4k.tv")
            }
            Text("用移动网络播 4K 时提醒一次流量消耗，只提醒、不拦播放。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            HStack {
                Label("网速", systemImage: "speedometer")
                Spacer()
                Text(measuringSpeed ? "测速中…"
                     : (speedText ?? "未测速"))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                Button(measuringSpeed ? "测速中" : "测速") {
                    Task { await measureSpeed() }
                }
                .buttonStyle(.droplet)
                .disabled(measuringSpeed)
            }
            Text("测速最多下载约 10 MB 数据，会耗流量。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            HStack {
                Label("缓存大小", systemImage: "internaldrive")
                Spacer()
                Text(cacheSizeText)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            HStack {
                Text("缓存上限")
                Spacer()
                Picker("", selection: $cacheLimitMB) {
                    ForEach(CacheSettings.limitPresetsMB, id: \.self) { mb in
                        Text(mb >= 1024 ? "\(mb / 1024) GB" : "\(mb) MB")
                            .tag(mb)
                    }
                }
                .pickerStyle(.menu)
            }
            .onChange(of: cacheLimitMB) { _, _ in
                CacheSettings.applyLimit()
                Task { await refreshCacheSize() }
            }
            cacheSecondsRow("播放缓存", seconds: $playbackCacheSeconds,
                            range: 5...180, step: 5)
            cacheSecondsRow("直播缓存", seconds: $liveCacheSeconds,
                            range: 2...30, step: 1)
            Text("播放/直播缓存下次播放生效，卡顿时自动加大。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button(role: .destructive) {
                confirmingClearCache = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "trash")
                    Text(clearingCache ? "清除中…" : "清除缓存")
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
            }
            .buttonStyle(.droplet)
            .disabled(clearingCache)
                .foregroundStyle(.secondary)
        }
        .task { await refreshCacheSize() }
        .confirmationDialog("清除全部缓存？", isPresented: $confirmingClearCache,
                            titleVisibility: .visible) {
            Button("清除缓存", role: .destructive) {
                Task {
                    clearingCache = true
                    await CacheManager.clearCache()
                    // 不等全盘重算大小才报完成：先显示 0，
                    // 真实剩余后台算完再刷新（旧版清完还
                    // 要枚举一遍，按钮多转好几秒）。
                    cacheSizeText = CacheManager.formattedSize(0)
                    clearingCache = false
                    message = "缓存已清除。"
                    Task { await refreshCacheSize() }
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("当前缓存约 \(cacheSizeText)，清除后图片会重新加载。")
        }
    }

    /// 缓存秒数滑杆（tvOS 遥控用 −/+ 步进）。
    private func cacheSecondsRow(_ title: String,
                                 seconds: Binding<Double>,
                                 range: ClosedRange<Double>,
                                 step: Double) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                Spacer()
                Text("\(Int(seconds.wrappedValue)) 秒")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(Theme.amber)
            }
            #if os(tvOS)
            TVStepper(value: seconds, range: range, step: step)
            #else
            Slider(value: seconds, in: range, step: step)
            #endif
        }
    }

    private func measureSpeed() async {
        measuringSpeed = true
        defer { measuringSpeed = false }
        do {
            let bytesPerSecond = try await NetworkSpeed.measure()
            let mbps = bytesPerSecond * 8 / 1_000_000
            speedText = NetworkSpeed.format(
                bytesPerSecond: bytesPerSecond)
                + String(format: "（%.0f Mbps）", mbps)
        } catch {
            speedText = "测速失败，检查网络再试"
        }
    }

    private func refreshCacheSize() async {
        let size = await CacheManager.cacheSize()
        cacheSizeText = CacheManager.formattedSize(size)
    }

    // MARK: 助手的卡片

    // 助手设置（照真机参考改版，原创实现、无色图标）：
    // 顶部开关 → 连接卡（连接方式/服务商/服务器/接口/API 密钥/
    // 测试连接/移除密钥）→ 模型卡 → 名字与偏好记忆。
    private var aiCard: some View {
        VStack(spacing: 16) {
            card("助手") {
                // 助手本人住在设置里：工作/休息/高兴/无奈会动，
                // 点状态胶囊可手动切；关掉助手时只休息。
                SettingsAssistantFigure(enabled: assistantEnabled,
                                        name: assistantName)
                Toggle(isOn: $assistantEnabled) {
                    Label("助手", systemImage: "sparkles")
                        .font(.title3.weight(.bold))
                }
                Text("在「现在播放」或「发现」从屏幕右边缘向左滑呼出助手，或轻点右上角助手头像。边看边翻译字幕：在播放器的「字幕」菜单里打开「用助手翻译」。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if assistantEnabled {
                connectionCard
                modelCard
                voiceKeyCard
                saveAIButton
            }
            nameMemoryCard
        }
        .onAppear {
            aiKey = AIKeyStore.load()
            voiceKeySaved = !AIKeyStore.loadVoiceKey().isEmpty
            if !aiDraftLoaded {
                aiServerDraft = AIConnection.serverBase(fromEndpoint: aiEndpoint)
                aiKeyDraft = aiKey
                aiModelDraft = aiModel
                aiMethodDraft = aiMethod
                aiProviderDraft = aiProvider
                aiInterfaceDraft = aiInterface
                aiDraftLoaded = true
            }
        }
        .confirmationDialog("移除 API 密钥？",
                            isPresented: $confirmingRemoveKey,
                            titleVisibility: .visible) {
            Button("移除 API 密钥", role: .destructive) {
                AIKeyStore.remove()
                aiKey = ""
                aiKeyDraft = ""
                message = "API 密钥已移除，助手先用本地能力。"
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只删这台设备钥匙串里的密钥，服务商那边不受影响。")
        }
    }

    private func connectionRow<Content: View>(
        _ title: String, _ icon: String,
        @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(.primary)
                .frame(width: 28)
            Text(title).fontWeight(.semibold)
            Spacer(minLength: 8)
            content()
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    private var connectionCard: some View {
        card("连接") {
            connectionRow("连接方式", "bolt.horizontal.circle") {
                Menu {
                    Button {
                        aiMethodDraft = "apiKey"
                    } label: {
                        if aiMethodDraft == "apiKey" {
                            Label("API 密钥", systemImage: "checkmark")
                        } else { Text("API 密钥") }
                    }
                    Button {
                        aiMethodDraft = "local"
                    } label: {
                        if aiMethodDraft == "local" {
                            Label("本地能力", systemImage: "checkmark")
                        } else { Text("本地能力") }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(aiMethodDraft == "local" ? "本地能力" : "API 密钥")
                            .fontWeight(.semibold)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption.bold())
                    }
                    .foregroundStyle(.primary)
                }
            }
            Divider().opacity(0.3)
            connectionRow("服务商", "point.3.connected.trianglepath.dotted") {
                Menu {
                    ForEach(AIConnection.providers) { provider in
                        Button {
                            selectProvider(provider)
                        } label: {
                            if aiProviderDraft == provider.id {
                                Label(provider.name, systemImage: "checkmark")
                            } else { Text(provider.name) }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(AIConnection.provider(id: aiProviderDraft).name)
                            .fontWeight(.semibold)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption.bold())
                    }
                    .foregroundStyle(.primary)
                }
            }
            Divider().opacity(0.3)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    Image(systemName: "server.rack")
                        .foregroundStyle(.primary)
                        .frame(width: 28)
                    Text("服务器").fontWeight(.semibold)
                }
                field("https://api.deepseek.com", text: $aiServerDraft)
                    .focused($aiFieldFocused)
                    .submitLabel(.done)
                    .onSubmit { saveAIConfig() }
            }
            Divider().opacity(0.3)
            connectionRow("接口", "arrow.left.arrow.right") {
                Menu {
                    Button {
                        aiInterfaceDraft = "chat"
                    } label: {
                        if aiInterfaceDraft == "chat" {
                            Label("Chat Completions", systemImage: "checkmark")
                        } else { Text("Chat Completions") }
                    }
                    Button {
                        aiInterfaceDraft = "responses"
                    } label: {
                        if aiInterfaceDraft == "responses" {
                            Label("Responses", systemImage: "checkmark")
                        } else { Text("Responses") }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(aiInterfaceDraft == "responses"
                             ? "Responses" : "Chat Completions")
                            .fontWeight(.semibold)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption.bold())
                    }
                    .foregroundStyle(.primary)
                }
            }
            Divider().opacity(0.3)
            connectionRow("API 密钥", "key") {
                SecureField(aiKey.isEmpty ? "填 API 密钥" : "已保存",
                            text: $aiKeyDraft)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .multilineTextAlignment(.trailing)
                    #endif
                    .focused($aiFieldFocused)
                    .submitLabel(.done)
                    .onSubmit { saveAIConfig() }
                    .frame(maxWidth: 190)
            }
            Divider().opacity(0.3)
            Button {
                testAIConnection()
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "checkmark.seal")
                        .foregroundStyle(.primary)
                        .frame(width: 28)
                    Text(testingConnection ? "测试中…" : "测试连接")
                        .fontWeight(.semibold)
                    Spacer()
                    if testingConnection {
                        ProgressView()
                    }
                }
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.droplet)
            .disabled(testingConnection)
            if let aiTestStatus {
                Label(aiTestStatus,
                      systemImage: testingConnection
                          ? "hourglass"
                          : (aiTestSucceeded == true
                             ? "checkmark.circle.fill"
                             : "exclamationmark.triangle.fill"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(testingConnection
                                     ? Color.secondary
                                     : (aiTestSucceeded == true
                                        ? Color.green : Color.red))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(aiTestStatus)
            }
            if !aiKey.isEmpty || !aiKeyDraft.isEmpty {
                Divider().opacity(0.3)
                Button(role: .destructive) {
                    confirmingRemoveKey = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "key.slash")
                            .frame(width: 28)
                        Text("移除 API 密钥").fontWeight(.semibold)
                        Spacer()
                    }
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.droplet)
            }
            Text("支持 OpenAI Responses 或 Chat Completions 接口的服务器均可。密钥只保存在这台设备的钥匙串里，不会同步。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private var modelCard: some View {
        card("模型") {
            connectionRow("模型", "cpu") {
                HStack(spacing: 6) {
                    TextField("模型名", text: $aiModelDraft)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .multilineTextAlignment(.trailing)
                        #endif
                        .focused($aiFieldFocused)
                        .submitLabel(.done)
                        .onSubmit { saveAIConfig() }
                        .frame(maxWidth: 190)
                    Menu {
                        ForEach(modelSuggestions, id: \.self) { model in
                            Button(model) { aiModelDraft = model }
                        }
                    } label: {
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption.bold())
                            .foregroundStyle(.primary)
                    }
                }
            }
        }
    }

    /// 大模型语音：聊天模型没语音（如 DeepSeek）时，
    /// 在助手页直接填一把 OpenAI/千问语音密钥，点「运行」
    /// 真合成一句播出来验通，不用去「语音与唤醒」里翻。
    private var voiceKeyCard: some View {
        card("大模型语音") {
            connectionRow("语音来源", "waveform") {
                Menu {
                    ForEach(NaturalVoiceSource.allCases) { source in
                        Button {
                            aiNaturalVoiceSource = source.rawValue
                            aiNaturalVoiceName =
                                source == .qwen ? "Serena" : "marin"
                            voiceRunStatus = nil
                            voiceRunSucceeded = nil
                        } label: {
                            if aiNaturalVoiceSource == source.rawValue {
                                Label(source.label,
                                      systemImage: "checkmark")
                            } else { Text(source.label) }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(NaturalVoiceSource(
                            rawValue: aiNaturalVoiceSource)?.label
                            ?? "跟随助手")
                            .fontWeight(.semibold)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption.bold())
                    }
                    .foregroundStyle(.primary)
                }
            }
            if aiNaturalVoiceSource == "openAI"
                || aiNaturalVoiceSource == "qwen" {
                Divider().opacity(0.3)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 12) {
                        Image(systemName: "key")
                            .foregroundStyle(.primary)
                            .frame(width: 28)
                        Text("语音密钥").fontWeight(.semibold)
                        if voiceKeySaved {
                            Text("已保存")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.green)
                        }
                    }
                    SecureField(voiceKeySaved
                                ? "已保存，填新的可替换"
                                : (aiNaturalVoiceSource == "openAI"
                                   ? "填 OpenAI 语音密钥"
                                   : "填千问语音密钥"),
                                text: $voiceKeyDraft)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        .focused($aiFieldFocused)
                        .submitLabel(.done)
                        .onSubmit { runVoiceKey() }
                        .padding(.horizontal, 13).padding(.vertical, 12)
                        .background(Color.primary.opacity(0.04),
                                    in: RoundedRectangle(cornerRadius: 10))
                }
            }
            Divider().opacity(0.3)
            HStack(spacing: 10) {
                if aiNaturalVoiceSource == "openAI"
                    || aiNaturalVoiceSource == "qwen" {
                    Button {
                        saveVoiceKey()
                    } label: {
                        Label(voiceKeySaved ? "更新密钥" : "保存密钥",
                              systemImage: "key")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(Color.primary.opacity(0.08),
                                        in: RoundedRectangle(
                                            cornerRadius: 12))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.droplet)
                    .disabled(voiceKeyDraft
                        .trimmingCharacters(
                            in: .whitespacesAndNewlines).isEmpty)
                }
                Button {
                    runVoiceKey()
                } label: {
                    HStack(spacing: 8) {
                        if runningVoice {
                            ProgressView()
                        } else {
                            Image(systemName: "play.fill")
                        }
                        Text(runningVoice ? "运行中…" : "运行")
                            .fontWeight(.bold)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(Theme.amber,
                                in: RoundedRectangle(cornerRadius: 12))
                    .foregroundStyle(Theme.isLight
                                     ? Color.white : Color.black)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.droplet)
                .disabled(runningVoice)
            }
            if let voiceRunStatus {
                Label(voiceRunStatus,
                      systemImage: runningVoice
                          ? "hourglass"
                          : (voiceRunSucceeded == true
                             ? "checkmark.circle.fill"
                             : "exclamationmark.triangle.fill"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(runningVoice
                                     ? Color.secondary
                                     : (voiceRunSucceeded == true
                                        ? Color.green : Color.red))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(voiceRunStatus)
            }
            Text(voiceKeyHint)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var voiceKeyHint: String {
        switch aiNaturalVoiceSource {
        case "openAI":
            return "聊天继续用现在的模型，声音单独走 OpenAI，按量计费、不用会员。填好点「运行」，听到声音就是通了。密钥只存这台设备的钥匙串。"
        case "qwen":
            return "聊天继续用现在的模型，声音单独走千问，按量计费。填好点「运行」，听到声音就是通了。密钥只存这台设备的钥匙串。"
        case "system":
            return "用手机系统音色，不用填密钥。点「运行」听一下。"
        default:
            return "跟随上面的助手接口发声。当前模型没有语音（如 DeepSeek）时，选 OpenAI 或千问，再填一把语音密钥。"
        }
    }

    private func saveVoiceKey() {
        let key = voiceKeyDraft
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        AIKeyStore.saveVoiceKey(key)
        voiceKeySaved = !AIKeyStore.loadVoiceKey().isEmpty
        voiceKeyDraft = ""
        aiFieldFocused = false
        voiceRunSucceeded = true
        voiceRunStatus = "语音密钥已保存，点「运行」听一下。"
    }

    /// 「运行」：先保存框里的新密钥、打开语音回复，
    /// 再真合成一句播出来；成败都显示在按钮下方。
    private func runVoiceKey() {
        guard !runningVoice else { return }
        if !voiceKeyDraft
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            AIKeyStore.saveVoiceKey(voiceKeyDraft)
            voiceKeySaved = !AIKeyStore.loadVoiceKey().isEmpty
            voiceKeyDraft = ""
        }
        aiFieldFocused = false
        aiVoiceReply = true
        aiNeuralVoice = true
        if aiNaturalVoiceSource == "system" {
            EmotionalSpeech.shared.speak(
                "嗯，我在呢。这个是手机系统音色。",
                forceSystem: true)
            voiceRunSucceeded = true
            voiceRunStatus = "系统音色运行中。"
            return
        }
        runningVoice = true
        voiceRunSucceeded = nil
        voiceRunStatus = "正在运行语音…"
        Task { @MainActor in
            do {
                let name = try await EmotionalSpeech.shared
                    .runVoiceTest()
                runningVoice = false
                voiceRunSucceeded = true
                voiceRunStatus = "运行成功，\(name) 已接通。"
            } catch {
                runningVoice = false
                voiceRunSucceeded = false
                voiceRunStatus = "运行失败：\(error.localizedDescription)"
            }
        }
    }

    private var modelSuggestions: [String] {
        switch aiProviderDraft {
        case "deepseek": return ["deepseek-chat", "deepseek-reasoner"]
        case "qwen": return ["qwen-plus", "qwen-max", "qwen-turbo"]
        case "openai": return ["gpt-4o-mini", "gpt-4o"]
        case "gemini": return ["gemini-2.0-flash", "gemini-2.0-flash-lite"]
        default: return ["deepseek-chat", "gpt-4o-mini", "qwen-plus"]
        }
    }

    private func selectProvider(_ provider: AIConnection.Provider) {
        aiProviderDraft = provider.id
        guard provider.id != "custom" else { return }
        aiServerDraft = provider.server
        aiModelDraft = provider.model
        aiInterfaceDraft = provider.interfaceKind
    }

    private var saveAIButton: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { saveAIConfig() } label: {
                HStack(spacing: 8) {
                    Image(systemName: aiConfigDirty
                          ? "checkmark.circle.fill" : "checkmark.circle")
                    Text("确定保存").fontWeight(.bold)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(aiConfigDirty
                            ? Theme.amber
                            : Color.primary.opacity(0.08),
                            in: RoundedRectangle(cornerRadius: 12))
                .foregroundStyle(aiConfigDirty
                                 ? (Theme.isLight ? Color.white : Color.black)
                                 : .primary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.droplet)
            Text(aiConfigDirty
                 ? "有修改还没保存，点「确定保存」后生效。"
                 : (aiMethod == "local"
                    ? "本地能力：搜片、推荐、陪看可用，不连大模型。"
                    : (aiKey.isEmpty
                       ? "还没填密钥，填好点「确定保存」。"
                       : "已保存，助手会用上面的连接和模型。")))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if let aiSaveStatus {
                InlineConfirmStatus(text: aiSaveStatus,
                                    succeeded: aiSaveSucceeded)
            }
        }
    }

    private var nameMemoryCard: some View {
        card("\(assistantName) 本人 · Muse One 独有") {
            VStack(alignment: .leading, spacing: 8) {
                Text("他的名字")
                    .font(.subheadline.bold()).foregroundStyle(Theme.amber)
                HStack(spacing: 10) {
                    TextField("默认 Muse One", text: $nameDraft)
                        .padding(.horizontal, 13).padding(.vertical, 11)
                        .background(Color.primary.opacity(0.04),
                                    in: RoundedRectangle(cornerRadius: 10))
                    Button("确定保存") {
                        assistantName = AssistantIdentity.sanitize(nameDraft)
                        nameDraft = assistantName
                        assistantNameStatus = "已保存，以后就叫他「\(assistantName)」，喊这个名字能叫醒他。"
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(Theme.amber)
                    .buttonStyle(.droplet)
                }
                if let assistantNameStatus {
                    InlineConfirmStatus(text: assistantNameStatus,
                                        succeeded: true)
                }
                HStack(spacing: 12) {
                    Spacer()
                    Button("恢复默认") {
                        assistantName = AssistantIdentity.defaultName
                        nameDraft = assistantName
                        assistantNameStatus = "已恢复默认名字「\(assistantName)」。"
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(Theme.amber)
                    .buttonStyle(.droplet)
                }
            }
            .onAppear { nameDraft = assistantName }
            Divider().opacity(0.3)
            VStack(alignment: .leading, spacing: 6) {
                Text("他记得的偏好")
                    .font(.subheadline.bold()).foregroundStyle(Theme.amber)
                Text(aiMemory.isEmpty ? "还没有" : aiMemory)
                if !aiMemory.isEmpty {
                    Button(role: .destructive) {
                        aiMemory = ""
                        message = "偏好记忆已清除，\(assistantName) 不记得你的口味了。"
                    } label: {
                        Label("让他忘掉偏好", systemImage: "trash")
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.droplet)
                }
            }
        }
    }

    /// 草稿和已保存配置是否不一致（粘贴带的首尾空白不算改动）。
    private var aiConfigDirty: Bool {
        aiServerDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            != AIConnection.serverBase(fromEndpoint: aiEndpoint)
            || aiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            != aiKey
            || aiModelDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            != aiModel
            || aiMethodDraft != aiMethod
            || aiProviderDraft != aiProvider
            || aiInterfaceDraft != aiInterface
    }

    /// 「确定保存」：校验后才写入，密钥进钥匙串，收键盘并明确告诉用户已生效。
    private func saveAIConfig() {
        let server = aiServerDraft
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let key = aiKeyDraft
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let model = aiModelDraft
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if aiMethodDraft != "local", !key.isEmpty {
            guard AIConnection.isValidServer(server) else {
                aiSaveSucceeded = false
                aiSaveStatus = "还没保存：服务器地址不对，要填完整的 http:// 或 https:// 地址，改好再点「确定保存」。"
                return
            }
            guard !model.isEmpty else {
                aiSaveSucceeded = false
                aiSaveStatus = "还没保存：模型还没填，填好再点「确定保存」。"
                return
            }
        }
        if AIConnection.isValidServer(server) {
            aiEndpoint = AIConnection.endpoint(
                server: server, interfaceKind: aiInterfaceDraft)
        }
        aiModel = model
        aiMethod = aiMethodDraft
        aiProvider = aiProviderDraft
        aiInterface = aiInterfaceDraft
        AIKeyStore.save(key)
        aiKey = key
        aiServerDraft = server
        aiKeyDraft = key
        aiModelDraft = model
        aiFieldFocused = false
        // 结果只显示在按钮下方，不再弹窗等返回设置首页才出现。
        aiSaveSucceeded = true
        aiSaveStatus = aiMethodDraft == "local"
            ? "已保存。助手只用本地能力，搜片、推荐、陪看照常。"
            : (key.isEmpty
               ? "已保存。还没填密钥，助手先用本地能力，填好密钥再点「确定保存」就能大模型闲聊。"
               : "已保存，助手会用「\(model)」跟你聊。点「测试连接」可以先验一下。")
    }

    /// 测试连接：用当前草稿真发一次最小请求，401/404 当场说清。
    private func testAIConnection() {
        let server = aiServerDraft
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let key = aiKeyDraft
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let model = aiModelDraft
            .trimmingCharacters(in: .whitespacesAndNewlines)
        func fail(_ text: String) {
            aiTestSucceeded = false
            aiTestStatus = text
        }
        guard aiMethodDraft != "local" else {
            fail("现在是本地能力，不用测连接。")
            return
        }
        // 草稿为空但已保存过密钥时用已保存的测（SecureField
        // 不回显，草稿可能没带上），不误报没填。
        let effectiveKey = key.isEmpty ? aiKey : key
        guard !effectiveKey.isEmpty else {
            fail("先填 API 密钥，再测连接。")
            return
        }
        guard AIConnection.isValidServer(server) else {
            fail("服务器地址不对，要填完整的 http:// 或 https:// 地址。")
            return
        }
        guard !model.isEmpty else {
            fail("模型还没填。")
            return
        }
        aiFieldFocused = false
        testingConnection = true
        aiTestSucceeded = nil
        aiTestStatus = "正在测试连接…"
        let endpoint = AIConnection.endpoint(
            server: server, interfaceKind: aiInterfaceDraft)
        let kind = aiInterfaceDraft
        Task { @MainActor in
            do {
                try await AIConnection.testConnection(
                    endpoint: endpoint, apiKey: effectiveKey,
                    interfaceKind: kind, model: model)
                testingConnection = false
                aiTestSucceeded = true
                aiTestStatus = "连接成功，「\(model)」能用。记得点「确定保存」。"
            } catch {
                testingConnection = false
                fail("连接失败：\(error.localizedDescription)")
            }
        }
    }

    private var voiceCard: some View {
        card("语音与唤醒") {
            Toggle(isOn: $aiVoiceReply) {
                Label("语音回复", systemImage: "speaker.wave.2")
            }
            Toggle(isOn: $aiNeuralVoice) {
                Label("自然语音", systemImage: "person.wave.2")
            }
            if aiNeuralVoice {
                Picker(selection: $aiNaturalVoiceSource) {
                    ForEach(NaturalVoiceSource.allCases) { source in
                        Text(source.label).tag(source.rawValue)
                    }
                } label: {
                    Label("语音来源", systemImage: "waveform")
                }
                .onChange(of: aiNaturalVoiceSource) { _, source in
                    // 换来源时音色切到该家默认，免得选择对不上。
                    aiNaturalVoiceName = source == "qwen" ? "Serena" : "marin"
                }
                // 语音密钥统一在助手页填（设置 → 助手 →
                // 大模型语音），那里有密钥框和「运行」键，
                // 这里不再重复一个框，免得两处填对不上。
                if aiNaturalVoiceSource == "openAI"
                    || aiNaturalVoiceSource == "qwen" {
                    Text(voiceKeySaved
                         ? "语音密钥已保存。更换或试听：设置 → 助手 → 大模型语音，点「运行」。"
                         : "还没填语音密钥：设置 → 助手 → 大模型语音，填好点「运行」。")
                        .font(.footnote).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .onAppear {
                            voiceKeySaved =
                                !AIKeyStore.loadVoiceKey().isEmpty
                        }
                }
                Picker(selection: $aiNaturalVoiceName) {
                    if aiNaturalVoiceSource == "qwen" {
                        Text("温柔女声").tag("Serena")
                        Text("阳光女声").tag("Cherry")
                        Text("温暖男声").tag("Ethan")
                    } else {
                        Text("自然女声").tag("marin")
                        Text("自然男声").tag("cedar")
                        Text("温暖女声").tag("coral")
                        Text("平静女声").tag("sage")
                    }
                } label: {
                    Label("音色", systemImage: "person.crop.circle")
                }
            }
            Picker(selection: $aiVoiceStyle) {
                ForEach(VoiceStyle.allCases) { style in
                    Text(style.label).tag(style.rawValue)
                }
            } label: {
                Label("语气", systemImage: "waveform.path")
            }
            .pickerStyle(.segmented)
            // 内置音色能自己挑：每个人的耳朵不一样，
            // 自动挑的未必最顺耳。选完立刻试听这一把。
            Picker(selection: $aiSystemVoiceIdentifier) {
                Text("自动挑最好").tag("")
                ForEach(EmotionalSpeech.shared.systemVoiceOptions,
                        id: \.identifier) { voice in
                    Text("\(voice.name) · "
                         + EmotionalSpeech
                            .systemVoiceQualityLabel(voice))
                        .tag(voice.identifier)
                }
            } label: {
                Label("内置音色", systemImage: "person.wave.2")
            }
            .onChange(of: aiSystemVoiceIdentifier) { _, _ in
                EmotionalSpeech.shared.speak(
                    "嗯，我在呢。这个声音听着舒服吗？",
                    forceSystem: true)
            }
            if EmotionalSpeech.shared.systemVoiceOptions
                .allSatisfy({ $0.quality == .default }) {
                Text("想更好听：系统设置 → 辅助功能 → 朗读内容 → 声音，下载一个中文增强音色，回来这里就能选。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Button {
                speechPreview.speak(
                    "嗯，我在呢。今晚想看点轻松的，还是来部刺激一点的？",
                    forceNeural: true)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "play.circle")
                        .foregroundStyle(Theme.amber).frame(width: 26)
                    Text("试听").fontWeight(.semibold)
                    Spacer()
                    Text(EmotionalSpeech.shared.voiceDescription)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.droplet)
            Divider().opacity(0.3)
            Toggle(isOn: $wake.enabled) {
                Label("喊名字唤醒", systemImage: "waveform")
            }
            .disabled(!WakeWordListener.available)
            Text(wake.statusText)
        }
    }

    private var updateCard: some View {
        card("更新") {
            HStack {
                Label("当前版本", systemImage: "number.circle")
                Spacer()
                Text(appVersionText)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Button {
                updateStatus = "已是最新版"
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .foregroundStyle(Theme.amber).frame(width: 26)
                    Text("检查更新").fontWeight(.semibold)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.subheadline.bold()).foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.droplet)
            if let updateStatus {
                Label(updateStatus,
                      systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.green)
                    .accessibilityLabel(updateStatus)
            }
            Divider().opacity(0.3)
            Button {
                hasSeenOnboarding = false
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "sparkles")
                        .foregroundStyle(Theme.amber).frame(width: 26)
                    Text("重看新手引导").fontWeight(.semibold)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.subheadline.bold()).foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.droplet)
        }
    }

    // MARK: 关于的卡片

    private var aboutCard: some View {
        card("关于", plain: true) {
            HStack {
                Label("版本", systemImage: "number.circle")
                Spacer()
                Text(appVersionText)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            // 示例流点按才建播放页：NavigationLink 目的地可能
            // 被系统预建，PlayerView 一堆 StateObject 跟着
            // 提前初始化，关于页还没点就先卡。按钮当场反馈。
            Button {
                showingSampleStream = true
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "play.circle")
                        .foregroundStyle(Theme.amber)
                        .frame(width: 26)
                    Text("播放 Apple 官方 HLS 示例流")
                        .fontWeight(.semibold)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 6)
                    Image(systemName: "chevron.right")
                        .font(.subheadline.bold())
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.droplet)
            .foregroundStyle(.secondary)
            .navigationDestination(isPresented: $showingSampleStream) {
                PlayerView(
                    title: "Apple 示例流",
                    urlString: "https://devstreaming-cdn.apple.com/videos/streaming/examples/img_bipbop_adv_example_fmp4/master.m3u8"
                )
            }
            HStack {
                Label("播放内核", systemImage: "cpu")
                Spacer()
                Text(kernelValueText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

}


/// 播放历史：氛围色随最近一部海报，玻璃搜索胶囊，
/// 三列海报墙 + 进度% + 从几点继续，点按续播。
/// Muse 的不同：顶部耳语卡记得你看到哪，前情回顾不剧透。
struct PlaybackHistoryView: View {
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var confirmingClear = false
    @State private var query = ""
    @State private var sort = "recent"
    @State private var palette: PosterRGB?
    @State private var resumeEntry: HistoryEntry?
    @State private var selecting = false
    @State private var selectedTitles: Set<String> = []
    @State private var confirmingDeleteSelected = false

    /// 同片只留最新一条。
    private var deduped: [HistoryEntry] {
        var seen = Set<String>()
        return store.history.filter {
            seen.insert($0.item.title).inserted
        }
    }

    private var visible: [HistoryEntry] {
        var list = deduped
        let q = query.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty {
            list = list.filter {
                $0.item.title.localizedCaseInsensitiveContains(q)
                    || $0.episodeTitle.localizedCaseInsensitiveContains(q)
            }
        }
        switch sort {
        case "progress":
            list.sort {
                ($0.progressFraction ?? -1) > ($1.progressFraction ?? -1)
            }
        case "title":
            list.sort { $0.item.title < $1.item.title }
        default:
            break
        }
        return list
    }

    private var ambience: PosterRGB {
        (palette ?? PosterRGB.fallback(
            forTitle: deduped.first?.item.title ?? "Muse One")).ambience
    }

    var body: some View {
        Group {
            if store.history.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    EmptyHint(title: "还没有播放历史",
                              message: "看过的影片会自动记在这里，点一下就能接着看。")
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.top, 8)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        header
                        searchCapsule
                        museNote
                        Text("\(visible.count) 部影片")
                            .font(.headline)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 4)
                        if visible.isEmpty {
                            EmptyHint(title: "没找到",
                                      message: "换个片名再搜搜。")
                        } else {
                            LazyVGrid(columns: columns, spacing: 14) {
                                ForEach(visible) { entry in
                                    HistoryGridCard(entry: entry) {
                                        if selecting {
                                            if selectedTitles.contains(
                                                entry.item.title) {
                                                selectedTitles.remove(
                                                    entry.item.title)
                                            } else {
                                                selectedTitles.insert(
                                                    entry.item.title)
                                            }
                                        } else {
                                            resumeEntry = entry
                                        }
                                    }
                                    .overlay(alignment: .topTrailing) {
                                        if selecting {
                                            Image(systemName: selectedTitles
                                                    .contains(entry.item.title)
                                                  ? "checkmark.circle.fill"
                                                  : "circle")
                                                .font(.title3)
                                                .foregroundStyle(selectedTitles
                                                        .contains(entry.item.title)
                                                    ? Color.red
                                                    : .white.opacity(0.8))
                                                .padding(6)
                                        }
                                    }
                                }
                            }
                            if selecting {
                                HStack(spacing: 12) {
                                    Button {
                                        selectedTitles =
                                            selectedTitles.count == visible.count
                                            ? [] : Set(visible.map(\.item.title))
                                    } label: {
                                        Text(selectedTitles.count == visible.count
                                             ? "取消全选" : "全选")
                                            .font(.subheadline.weight(.semibold))
                                            .padding(.horizontal, 16)
                                            .padding(.vertical, 10)
                                            .background(.white.opacity(0.14),
                                                        in: Capsule())
                                    }
                                    .buttonStyle(.droplet)
                                    Spacer(minLength: 0)
                                    Button(role: .destructive) {
                                        confirmingDeleteSelected = true
                                    } label: {
                                        Label("删除 \(selectedTitles.count) 部",
                                              systemImage: "trash")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 16)
                                            .padding(.vertical, 10)
                                            .background(selectedTitles.isEmpty
                                                        ? Color.gray.opacity(0.5)
                                                        : Color.red.opacity(0.85),
                                                        in: Capsule())
                                    }
                                    .buttonStyle(.droplet)
                                    .disabled(selectedTitles.isEmpty)
                                }
                                .padding(.top, 4)
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                    .padding(.bottom, 12)
                }
            }
        }
        .background { AmbienceSpillBackground(ambience: ambience) }
        .navigationTitle("播放历史")
        #if os(iOS)
        // 隐藏系统导航栏换大标题顶栏，代价是系统返回键
        // 和边缘滑动一起没了（真机反馈：设置里进历史
        // 出不去）。返回键改自带在 header 左上，滑动
        // 返回由全屏手势统一处理，这里再留左边缘兜底。
        .toolbar(.hidden, for: .navigationBar)
        .simultaneousGesture(
            DragGesture(minimumDistance: 24)
                .onEnded { value in
                    guard PortraitPlayerLogic.shouldSwipeBack(
                        startX: Double(value.startLocation.x),
                        translationWidth:
                            Double(value.translation.width),
                        translationHeight:
                            Double(value.translation.height))
                    else { return }
                    dismiss()
                }
        )
        #endif
        .navigationDestination(isPresented: Binding(
            get: { resumeEntry != nil },
            set: { if !$0 { resumeEntry = nil } })) {
            if let resumeEntry {
                // 历史续播同继续观看：原地换集，不弹小界面；
                // 竖着进信息页、横着全屏，不写死全屏。
                ResolvePlayView(
                    item: resumeEntry.item,
                    episode: resumeEntry.resumeEpisode,
                    initialResolvedURL: resumeEntry.episodeURL,
                    initialHeaders: resumeEntry.headers ?? [:],
                    initialEpisodeID: resumeEntry.resumeEpisode.id,
                    refreshInitialResolved:
                        resumeEntry.hasOriginalEpisode)
            }
        }
        .task(id: deduped.first?.item.pic) {
            palette = await PosterPalette.load(
                urlString: deduped.first?.item.pic)
        }
        .confirmationDialog("清空全部播放历史？", isPresented: $confirmingClear,
                            titleVisibility: .visible) {
            Button("清空全部", role: .destructive) {
                store.clearHistory()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("共 \(store.history.count) 条记录，清空后无法恢复。")
        }
        .confirmationDialog(
            "删除选中的 \(selectedTitles.count) 部历史？",
            isPresented: $confirmingDeleteSelected,
            titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                store.removeHistory(titles: selectedTitles)
                selectedTitles = []
                selecting = false
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("删掉后无法恢复，收藏不受影响。")
        }
    }

    private var columns: [GridItem] {
        #if os(tvOS)
        [GridItem(.adaptive(minimum: 230), spacing: 18)]
        #else
        Array(repeating: GridItem(.flexible(), spacing: 14),
              count: PadLayout.isPad ? 5 : 3)
        #endif
    }

    /// 返回键 + 大标题 + 玻璃胶囊工具栏（排序 / 清空）。
    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left")
                    .font(.headline.weight(.bold))
                    .frame(width: 40, height: 40)
                    .contentShape(Circle())
            }
            .buttonStyle(.droplet)
            .liquidGlassCircle()
            .accessibilityLabel("返回")
            Text("播放历史")
                .font(.system(size: 34, weight: .black, design: .rounded))
            Spacer()
            HStack(spacing: 4) {
                Button {
                    selecting.toggle()
                    if !selecting { selectedTitles = [] }
                } label: {
                    Text(selecting ? "完成" : "多选")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .frame(minWidth: 52, minHeight: 38)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.droplet)
                .accessibilityLabel(selecting ? "完成多选" : "多选删除历史")
                Menu {
                    Button("最近观看") { sort = "recent" }
                    Button("进度最高") { sort = "progress" }
                    Button("片名排序") { sort = "title" }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.headline)
                        .foregroundStyle(Theme.amber)
                        .frame(width: 42, height: 38)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("排序")
                Menu {
                    Button("清空全部", role: .destructive) {
                        confirmingClear = true
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .frame(width: 42, height: 38)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("更多")
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .liquidGlassCapsule(interactive: true, strong: true)
        }
        .padding(.top, 6)
    }

    private var searchCapsule: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("搜索播放历史", text: $query)
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.droplet)
                .accessibilityLabel("清空搜索")
            }
        }
        .font(.headline)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .liquidGlassCapsule(interactive: true, strong: true)
    }

    /// Muse 耳语：记得最近看到哪，点进去问前情回顾。
    private var museNote: some View {
        NavigationLink {
            AIChatView().environmentObject(store)
        } label: {
            HStack(spacing: 12) {
                AvatarVideoView(fixedMood: MuseMood.idle.rawValue)
                    .frame(width: 42, height: 42)
                    .clipShape(Circle())
                    .overlay(Circle().strokeBorder(
                        Theme.amber.opacity(0.85), lineWidth: 2))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Muse 记得你看到哪了")
                        .font(.headline)
                        .foregroundStyle(Theme.isLight ? .black : .white)
                    Text(noteText)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
                Image(systemName: "sparkles")
                    .foregroundStyle(Theme.amber)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .liquidGlass(cornerRadius: 20, tint: Theme.amber,
                         interactive: true, strong: true)
        }
        .buttonStyle(.droplet)
    }

    private var noteText: String {
        guard let entry = deduped.first else {
            return "看过的我都记着，回来接着看。"
        }
        var text = "《\(entry.item.title)》\(entry.episodeTitle)"
        if let percent = entry.progressPercentText {
            text += "，已看 \(percent)"
        } else if entry.positionSeconds > 5 {
            text += "，从 \(WatchTime.text(entry.positionSeconds)) 继续"
        }
        return text + "。前情回顾问我，不剧透。"
    }
}

/// 解析并发上限：截止输家不响应取消会在后台
/// 继续跑（JS/网关/嗅探最坏几十秒），换线连试
/// 时输家叠加抢带宽/CPU。全局最多 2 路真解析，
/// 其余排队；排队期间已判截止的直接跳过不跑。
/// 解析竞速的恢复闸门：解析与截止谁先到谁恢复
/// continuation，只恢复一次；输家任务只取消不等
/// 待（插件/嗅探不响应取消，等它等于没截止）。
/// 线程安全：工作、截止、外部取消可能并发到达。
final class ResolveRaceBox: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<
        APIClient.PlayResult, Error>?
    private var tasks: [Task<Void, Never>] = []
    private var finished = false

    var isFinished: Bool {
        lock.lock()
        defer { lock.unlock() }
        return finished
    }

    func setContinuation(
        _ continuation: CheckedContinuation<
            APIClient.PlayResult, Error>
    ) {
        lock.lock()
        self.continuation = continuation
        lock.unlock()
    }

    func setTasks(_ tasks: [Task<Void, Never>]) {
        lock.lock()
        self.tasks = tasks
        let alreadyFinished = finished
        lock.unlock()
        // 极快解析可能在任务登记前已恢复：补发取消，
        // 别让截止任务白睡 25 秒。
        if alreadyFinished {
            tasks.forEach { $0.cancel() }
        }
    }

    func finish(
        _ result: Result<APIClient.PlayResult, Error>
    ) {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        let continuation = self.continuation
        self.continuation = nil
        let tasks = self.tasks
        lock.unlock()
        tasks.forEach { $0.cancel() }
        continuation?.resume(with: result)
    }
}

/// 解析名额令牌的线程安全盒（工作/截止两任务共用）。
struct ResolvePlayView: View {
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var showAssistant = false
    /// 当前条目：换片源时原地替换，不新推播放页。
    @State var item: VodItem
    @State var episode: Episode
    /// 历史/继续观看首集已是解析后直链：直接播，
    /// 不拿直链再走一遍插件解析（会解析失败）。
    /// 换集后 episode 换成选集原始地址，照常解析。
    @State var initialResolvedURL: String?
    @State var initialHeaders: [String: String] = [:]
    /// 预解析直链对应哪一集：原始集地址与直链不同，
    /// 靠集 id 对上才用，换集后照常重新解析。
    @State var initialEpisodeID: String?
    /// 历史续播：initialResolvedURL 是存下来的旧
    /// 直链，可能过期/缺请求头。进页先按原集重新
    /// 解析拿新直链+请求头，失败才用旧直链兜底。
    /// 找片源预解析是刚解析的新直链，不设这个，
    /// 直接播不拖慢起播。
    @State var refreshInitialResolved = false
    /// 只给明确的全屏上下文用（TV、横屏选集条换集）：
    /// 手机/iPad 的正在播放、历史、助手续播都不传，
    /// 竖着进信息页、横着自动全屏。
    var startsFullscreen = false
    /// 返回动作（手动选源进来回选源页继续搜源）。
    var onBack: (() -> Void)? = nil
    /// 亲手选定的线路：只播这条，播不了提醒
    /// 换线路，不自动硬播其他线。
    var manualLineOnly = false
    var onSwitchLine: (() -> Void)? = nil
    /// 用户已明确点播（选集/换源/上下集/兜底选集）：
    /// 点海报进来先等点播放，明确点播后重建的
    /// 播放页直接起播，不再多点一次。
    @State private var userRequestedPlayback = false
    @State private var resolved: APIClient.PlayResult?
    /// 解析状态文案；解析失败自动换同集下一条线路
    /// 重新解析，全部试完才停下明说。
    @State private var resolveStatus = "点播放开始"
    /// 全部线路解析失败停下：画面区露播放键，
    /// 点下去清已试集合重新解析，不用退页重进。
    @State private var resolveFailed = false
    /// 是否现在就解析：iOS 进页先等点播放键，
    /// 点播（或选集/换源/上下集）后才解析；
    /// tvOS/macOS 没有这层外壳播放键，保持进页
    /// 解析（电视点选集本身就是点播）。
    private var shouldResolveNow: Bool {
        #if os(iOS)
        userRequestedPlayback
        #else
        true
        #endif
    }
    /// 本集已试过的线路地址（原始集地址）：自动换线
    /// 只切没试过的，防循环；用户亲手选集/选线、
    /// 上下集时重置，重新从那条线算起。
    @State private var triedEpisodeURLs: Set<String> = []
    /// 用户切到全屏后换集/连播保持全屏，不掉回竖屏页。
    @State private var preferFullscreen: Bool
    /// 换源代次：新源集地址恰好与旧集相同时也强制
    /// 重新解析/重建播放器，不沿用旧源画面。
    @State private var switchGeneration = 0
    /// 解析开始时刻+预算令牌：秒数靠 TimelineView
    /// 自己走、16 秒预算靠独立任务，不绑在外壳
    /// .task 上（外壳重建/取消曾让秒数和预算
    /// 一起失效，停同一句像卡死）。
    @State private var resolveStartedAt: Date?
    @State private var resolveBudgetToken = UUID()

    init(item: VodItem, episode: Episode,
         initialResolvedURL: String? = nil,
         initialHeaders: [String: String] = [:],
         initialEpisodeID: String? = nil,
         refreshInitialResolved: Bool = false,
         startsFullscreen: Bool = false,
         autoPlayOnEntry: Bool = false,
         manualLineOnly: Bool = false,
         onSwitchLine: (() -> Void)? = nil,
         onBack: (() -> Void)? = nil) {
        self.manualLineOnly = manualLineOnly
        self.onSwitchLine = onSwitchLine
        self.onBack = onBack
        _item = State(initialValue: item)
        _episode = State(initialValue: episode)
        _initialResolvedURL = State(
            initialValue: initialResolvedURL)
        _initialHeaders = State(initialValue: initialHeaders)
        _initialEpisodeID = State(
            initialValue: initialEpisodeID)
        _refreshInitialResolved = State(
            initialValue: refreshInitialResolved)
        self.startsFullscreen = startsFullscreen
        _preferFullscreen = State(
            initialValue: startsFullscreen)
        _userRequestedPlayback = State(
            initialValue: autoPlayOnEntry)
    }

    var body: some View {
        Group {
            if let resolvedResult = resolved {
              VStack {
                PlayerView(
                    title: "\(item.title) · \(episode.title)",
                    urlString: resolvedResult.url,
                    vodItem: item,
                    episode: Episode(
                        sourceName: episode.sourceName,
                        title: episode.title,
                        urlString: resolvedResult.url
                    ),
                    headers: resolvedResult.headers,
                    nextEpisodeURLString: nextEpisode?.urlString,
                    onEnded: { playNext() },
                    onPrevious: { playPrevious() },
                    // 点播播放页方向跟随设备：竖向视频在上、
                    // 评分/缓存/换源/收藏/简介/选集在下；横向
                    // 自动全屏画面。程序不强制横屏。
                    startsInPortrait: !preferFullscreen,
                    onSelectEpisode: { selected in
                        userRequestedPlayback = true
                        // 用户亲手选集/选线：重置已试集合，
                        // 自动换线从他选的这条重新算；
                        // 16 秒预算从这次点播重记。
                        triedEpisodeURLs = []
                        if selected.urlString
                            != episode.urlString {
                            switchGeneration += 1
                        }
                        // 地址没变时 .task 不重跑，不能先清
                        // resolved，否则骨架屏永远等不到解析。
                        if selected.urlString != episode.urlString {
                            resolved = nil
                        }
                        episode = selected
                    },
                    onSwitchSourceItem: { picked, pickedEpisode in
                        switchSource(to: picked,
                                     episode: pickedEpisode)
                    },
                    onFullscreenChange: { fullscreen in
                        preferFullscreen = fullscreen
                    },
                    onRecoveryExhausted: {
                        // 播不起来可能是缓存直链过期：
                        // 失效缓存，换线/重播重新解析。
                        Task {
                            await APIClient.dropCachedPlay(
                                site: store.site(
                                    forKey: item.siteKey),
                                flag: episode.sourceName,
                                episodeURL: episode.urlString)
                        }
                        // 亲手选的线播不了不自动硬播
                        // 其他线，停下提醒换线路；
                        // 其他入口本线救不回自动切线。
                        if manualLineOnly {
                            resolveFailed = true
                            resolved = nil
                            userRequestedPlayback = false
                            resolveStatus = ResolveFailureNotice
                                .finalStatus(
                                    reason: "这条线路没出画面",
                                    manualLineOnly: true)
                            return true
                        }
                        return autoSwitchLine()
                    },
                    autoPlayOnEntry: userRequestedPlayback,
                    onBack: onBack
                )
                .id("\(item.id)|\(switchGeneration)|"
                    + episode.urlString)
              }
            } else {
                // 解析页取消（2026-12-27 用户定版）：
                // 直接是播放页外壳，上画面下信息选集，
                // 状态在播放页明说，换源行照常可换源。
                #if os(iOS)
                resolvingPlayerShell
                #else
                VStack(spacing: 20) {
                    PosterWallSkeleton(
                        label: resolveStatus,
                        posterURLs: resolvePosterURLs)
                    // 电视/ Mac 失败也干脆告知+给键：
                    // 不停在骨架屏转圈装死。
                    if resolveFailed {
                        HStack(spacing: 16) {
                            Button("重试") {
                                requestPlaybackFromShell()
                            }
                            if let onSwitchLine {
                                Button("换一条线路") {
                                    onSwitchLine()
                                }
                            }
                            Button("返回换源") {
                                if let onBack { onBack() }
                                else { dismiss() }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity,
                       maxHeight: .infinity)
                #endif
            }
        }
        .task(id: "\(switchGeneration)|"
            + "\(shouldResolveNow)|"
            + episode.urlString) {
            // 进页不解析：等画面区播放键点下
            // （shouldResolveNow 变 true，.task
            // 随 id 变化重跑）才真解析起播。
            guard shouldResolveNow else {
                resolved = nil
                if !resolveFailed {
                    resolveStatus = "点播放开始"
                }
                return
            }
            resolved = nil
            resolveFailed = false
            triedEpisodeURLs.insert(episode.urlString)
            resolveStatus = triedEpisodeURLs.count > 1
                ? "这条线不行，正在自动换下一条…"
                : "正在找能播的地址…"
            if let initialResolvedURL,
               episode.urlString == initialResolvedURL
                || episode.id == initialEpisodeID {
                // 历史旧直链且找得到原集：先重新解析
                // （新直链+请求头，和详情入口一样），
                // 解析失败才退回旧直链兜底，不直接
                // 拿旧直链裸播卡死。原集地址与旧直链
                // 相同（CMS 原始地址）解析是即时的。
                if refreshInitialResolved,
                   episode.id == initialEpisodeID {
                    if let fresh = try? await resolveCurrent() {
                        resolved = fresh
                        return
                    }
                }
                resolved = APIClient.PlayResult(
                    url: initialResolvedURL,
                    headers: initialHeaders,
                    needsSniffing: false)
                return
            }
            // 解析失败/超时：自动换同集下一条没试过的
            // 线路重新解析（换线改 episode，.task 随之
            // 重跑）；全部线路试完才停下明说。
            do {
                let result = try await resolveCurrent()
                // 总预算已到点告知失败后，迟到的解析
                // 成功不偷偷起播：干脆告知后等用户
                // 点重试/换源，不装死也不突然出画。
                guard !resolveFailed else { return }
                resolved = result
            } catch {
                guard !Task.isCancelled, !resolveFailed
                else { return }
                await APIClient.dropCachedPlay(
                    site: store.site(forKey: item.siteKey),
                    flag: episode.sourceName,
                    episodeURL: episode.urlString)
                // 失败干脆告知：原因明说，换线也先
                // 说清这条为什么不行，不吞错误转圈。
                let reason = ResolveFailureNotice
                    .reason(for: error)
                if !manualLineOnly,
                   autoSwitchLine(reason: reason) {
                    return
                }
                resolveFailed = true
                userRequestedPlayback = false
                resolveStartedAt = nil
                resolveStatus = ResolveFailureNotice
                    .finalStatus(
                        reason: reason,
                        manualLineOnly: manualLineOnly)
            }
        }
        // id 不含集地址：自动换线不重置 16 秒
        // 总预算，换几条线都到点停。
        .task(id: "budget|\(switchGeneration)|"
            + "\(shouldResolveNow)") {
            guard shouldResolveNow else { return }
            let token = UUID()
            resolveBudgetToken = token
            resolveStartedAt = Date()
            // 独立任务睡满 16 秒再回主线程判停，
            // 不受外壳重建和解析任务取消影响。
            let sleeper = Task.detached(priority: .utility) {
                try? await Task.sleep(for: .seconds(
                    ResolveDeadline.totalBudgetSeconds))
            }
            await sleeper.value
            guard !Task.isCancelled,
                  resolveBudgetToken == token,
                  resolved == nil, !resolveFailed,
                  shouldResolveNow else { return }
            resolveFailed = true
            userRequestedPlayback = false
            resolveStartedAt = nil
            resolveStatus = ResolveFailureNotice
                .finalStatus(
                    reason: "找地址太久了",
                    manualLineOnly: manualLineOnly)
        }
    }

    /// 未出画时的播放页外壳：16:9 画面区放海报+
    /// 状态，下边信息/选集/换源（单层面板保留）。
    private var resolvingPlayerShell: some View {
        GeometryReader { geo in
            let mediaSize = DetailHeroLayout.mediaSize(
                width: geo.size.width,
                height: geo.size.height,
                isPad: PadLayout.isPad,
                hasBackdrop: false)
            ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    Color.clear.frame(height: 1)
                        .id("shellTop")
                    ZStack(alignment: .topLeading) {
                        Color.black
                        CachedPosterImage(
                            url: item.pic.flatMap(
                                URL.init(string:)),
                            maxPixel: PosterImageLoader
                                .heroMaxPixel
                        ) { image in
                            CineHeroImage(
                                image: image,
                                width: mediaSize.width,
                                height: mediaSize.height,
                                mode: .posterFit)
                        } placeholder: {
                            MusePosterPlaceholder()
                                .frame(
                                    width: mediaSize.width,
                                    height: mediaSize.height)
                        }
                        Button {
                            if let onBack { onBack() }
                            else { dismiss() }
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.headline.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(width: 44, height: 44)
                                .background(
                                    Color.black.opacity(0.38),
                                    in: Circle())
                                .contentShape(Circle())
                        }
                        .buttonStyle(.droplet)
                        .accessibilityLabel("返回")
                        .padding(.horizontal, 18)
                        .padding(.top, 54)
                    }
                    .frame(width: mediaSize.width,
                           height: mediaSize.height)
                    .clipped()
                    .overlay {
                        // 进页画面区就是海报+播放键，
                        // 点下去才解析；解析全失败也
                        // 露这个键重试。
                        if !userRequestedPlayback
                            || resolveFailed {
                            Button {
                                requestPlaybackFromShell()
                            } label: {
                                Image(systemName: "play.fill")
                                    .font(.system(
                                        size: 30,
                                        weight: .bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 76,
                                           height: 76)
                                    .background(
                                        Color.black
                                            .opacity(0.45),
                                        in: Circle())
                                    .overlay(Circle()
                                        .strokeBorder(
                                            .white.opacity(0.35),
                                            lineWidth: 1))
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.droplet)
                            .accessibilityLabel(
                                resolveFailed
                                    ? "重新解析播放" : "播放")
                        }
                    }
                    HStack(spacing: 10) {
                        if userRequestedPlayback
                            && !resolveFailed {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.white)
                        }
                        if userRequestedPlayback,
                           !resolveFailed,
                           let resolveStartedAt {
                            TimelineView(.periodic(
                                from: resolveStartedAt,
                                by: 1)) { context in
                                Text("正在找能播的地址… "
                                    + "\(max(1, Int(context.date.timeIntervalSince(resolveStartedAt)))) 秒")
                                    .font(.subheadline
                                        .weight(.semibold))
                                    .foregroundStyle(.white)
                            }
                        } else {
                            Text(resolveStatus)
                                .font(.subheadline
                                    .weight(.semibold))
                                .foregroundStyle(.white)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 14)
                    .background(Color(red: 0.05,
                                      green: 0.20,
                                      blue: 0.23))
                    if resolveFailed {
                        HStack(spacing: 12) {
                            Button("重试") {
                                requestPlaybackFromShell()
                            }
                            .buttonStyle(.borderedProminent)
                            if let onSwitchLine {
                                Button("换一条线路") {
                                    onSwitchLine()
                                }
                                .buttonStyle(.bordered)
                                .tint(.white)
                            } else {
                                // 没手动选线入口时，换源
                                // 键滚到下方信息区换源行，
                                // 不让用户自己找入口。
                                Button("换源") {
                                    withAnimation {
                                        proxy.scrollTo(
                                            "shellInfo",
                                            anchor: .top)
                                    }
                                }
                                .buttonStyle(.bordered)
                                .tint(.white)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)
                        .background(Color(red: 0.05,
                                          green: 0.20,
                                          blue: 0.23))
                    }
                    PortraitPlayerInfo(
                        item: item,
                        currentEpisode: episode,
                        isFavorite: store.isFavorite(item),
                        // 解析中评分/剧照不拉：不抢网速，
                        // 也不让信息区任务更新占主线程。
                        secondaryLoadsDeferred: true,
                        onSelectEpisode: { selected in
                            // 亲手选集就是点播：直接
                            // 解析那集，不再等播放键；
                            // 16 秒预算从这次点播重记。
                            userRequestedPlayback = true
                            resolveFailed = false
                            triedEpisodeURLs = []
                            switchGeneration += 1
                            episode = selected
                        },
                        onSwitchSourceItem: {
                            picked, pickedEpisode in
                            switchSource(
                                to: picked,
                                episode: pickedEpisode)
                        },
                        onDownload: {},
                        onToggleFavorite: {
                            store.toggleFavorite(item)
                        },
                        onAssistant: {
                            showAssistant = true
                        })
                    .id("shellInfo")
                }
            }
            .background(Color(red: 0.03, green: 0.13,
                              blue: 0.15))
            .onChange(of: userRequestedPlayback) {
                _, requested in
                if requested {
                    withAnimation {
                        proxy.scrollTo("shellTop",
                                       anchor: .top)
                    }
                }
            }
            }
        }
        .ignoresSafeArea()
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        #endif
        .sheet(isPresented: $showAssistant) {
            AIChatView().environmentObject(store)
        }
    }

    /// 点画面区播放键才解析：首次点播翻开闸门，
    /// .task 随 shouldResolveNow 变化重跑真解析；
    /// 解析全失败后点键清已试集合、代次+1 重跑。
    private func requestPlaybackFromShell() {
        if resolveFailed {
            triedEpisodeURLs = []
            resolveFailed = false
            resolved = nil
            switchGeneration += 1
        }
        userRequestedPlayback = true
        resolveStatus = "正在找能播的地址…"
    }

    /// 手动换片源：原地换条目+同集续播，只换地址
    /// 不新推/新弹播放页，全程一个界面。选中具体集
    /// 播那集；只选了源则按集名/位置在新源找同一集，
    /// 找不到播续播集/第一集。新源没带选集先补详情，
    /// 补不到停在解析页明说，不叠界面。
    private func switchSource(to picked: VodItem,
                              episode pickedEpisode: Episode?) {
        userRequestedPlayback = true
        resolveFailed = false
        let currentTitle = episode.title
        let currentIndex = currentPosition?.index
        Task { @MainActor in
            var target = picked
            if target.episodeGroups.isEmpty,
               let site = store.site(forKey: target.siteKey),
               let full = try? await APIClient.detail(
                   site: site, vodId: target.vodId) {
                target = full
            }
            guard !target.episodeGroups.isEmpty else {
                // 没选集不解析旧集地址：关闸门停在
                // 外壳明说，露播放键/换源行。
                userRequestedPlayback = false
                resolveFailed = true
                resolveStatus =
                    "这个片源没返回选集 · 点下面换源试试"
                resolved = nil
                item = target
                switchGeneration += 1
                return
            }
            let next: Episode?
            if let pickedEpisode,
               target.episodeGroups.flatMap(\.episodes)
                   .contains(where: {
                       $0.urlString == pickedEpisode.urlString
                   }) {
                next = pickedEpisode
            } else {
                next = target.defaultEpisodeGroup.flatMap {
                    PortraitPlayerLogic.matchingEpisode(
                        in: $0.episodes,
                        currentTitle: currentTitle,
                        currentIndex: currentIndex)
                } ?? store.resumeEpisode(for: target)
            }
            guard let next else { return }
            triedEpisodeURLs = []
            initialResolvedURL = nil
            initialHeaders = [:]
            initialEpisodeID = nil
            refreshInitialResolved = false
            resolved = nil
            item = target
            episode = next
            switchGeneration += 1
        }
    }

    /// 解析页晃动卡片的海报组（互不相同、最多
    /// 6 张）：第一张是要播放影片的海报（入口
    /// item.pic，没有就按片名从历史/收藏找），
    /// 其余从历史、收藏的海报里按 URL 去重补
    /// （跳过当前片），不够的格子退回胶片占位，
    /// 不重复同一张、不编造海报。背景虚化垫底
    /// 用第一张。
    private var resolvePosterURLs: [URL] {
        var urls: [URL] = []
        var seen: Set<String> = []
        func append(_ pic: String?) {
            guard urls.count < 6, let pic, !pic.isEmpty,
                  !seen.contains(pic),
                  let url = URL(string: pic) else { return }
            seen.insert(pic)
            urls.append(url)
        }
        append(item.pic)
        if urls.isEmpty {
            append(store.history.first {
                $0.item.title == item.title
            }?.item.pic)
            if urls.isEmpty {
                append(store.favorites.first {
                    $0.title == item.title
                }?.pic)
            }
        }
        for entry in store.history
        where entry.item.title != item.title {
            append(entry.item.pic)
        }
        for favorite in store.favorites
        where favorite.title != item.title {
            append(favorite.pic)
        }
        return urls
    }

    /// 解析当前集（插件 play() + 需要时嗅探），
    /// 历史重新解析与正常换集共用同一条路。
    private func resolveCurrent() async throws
        -> APIClient.PlayResult {
        try await resolveEpisode(episode)
    }

    /// 解析一集并封总截止：插件/网关/嗅探各自超时
    /// 串起来最坏两分多钟，整段 25 秒到点判解析
    /// 失败并自动换线（见 ResolveDeadline）。
    ///
    /// 不能用 withThrowingTaskGroup 做竞速：任务组
    /// 退出前必须等全部子任务收尾，而插件 JS 调用
    /// （信号量等 Promise 30 秒）、嗅探（continuation
    /// 等 WKWebView）都不响应取消，截止任务先抛错
    /// 也要陪等解析跑完，25 秒截止形同虚设，解析
    /// 页骨架屏看着卡死（1711 iPad 真机）。改非
    /// 结构化竞速：先到者恢复 continuation，输家
    /// 只发取消、不等待，后台自己收尾。
    private func resolveEpisode(_ target: Episode) async throws
        -> APIClient.PlayResult {
        let site = store.site(forKey: item.siteKey)
        let race = ResolveRaceBox()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation {
                (continuation: CheckedContinuation<
                    APIClient.PlayResult, Error>) in
                race.setContinuation(continuation)
                // 名额令牌：截止到点先释放名额让下一条
                // 线立刻解析，输家后台跑完的释放幂等
                // 不多放（旧版输家占名额几十秒，换线
                // 排队叠截止，解析页看着卡死）。
                // 不再排队等名额：旧版闸门让换线后
                // 的解析排在输家后面，截止叠排队，
                // 解析页停几十秒像卡死。直接解析，
                // 8 秒截止到点换线。
                // detached：不继承主线程，插件/嗅探
                // 同步等待不堵 UI 秒数和预算。
                let work = Task.detached(
                    priority: .userInitiated) {
                    guard !race.isFinished else { return }
                    do {
                        var result = try await APIClient
                            .resolvePlay(
                                site: site,
                                flag: target.sourceName,
                                episodeURL: target.urlString
                            )
                        if result.needsSniffing {
                            result.url = try await Sniffer
                                .sniff(
                                    pageURL: result.url,
                                    headers: result.headers
                                )
                            result.needsSniffing = false
                        }
                        race.finish(.success(result))
                    } catch {
                        race.finish(.failure(error))
                    }
                }
                let deadline = Task.detached(
                    priority: .utility) {
                    try? await Task.sleep(for: .seconds(
                        ResolveDeadline.seconds))
                    guard !Task.isCancelled else { return }
                    race.finish(.failure(PlayerError.message(
                        "这条线解析太久 · 正在换下一条试试")))
                }
                race.setTasks([work, deadline])
            }
        } onCancel: {
            race.finish(.failure(CancellationError()))
        }
    }

    /// 当前集在选集里的位置：先按线路+地址精确找，找不到
    /// （历史续播进来时线路名为空、地址是解析后直链）再按
    /// 集名兜底，避免上下集失效、连播跳集或停住。
    private var currentPosition:
        (group: (source: String, episodes: [Episode]), index: Int)? {
        if let group = item.episodeGroups.first(where: {
            $0.source == episode.sourceName
        }), let index = group.episodes.firstIndex(where: {
            $0.urlString == episode.urlString
        }) {
            return (group, index)
        }
        for group in item.episodeGroups {
            if let index = group.episodes.firstIndex(where: {
                $0.title == episode.title
            }) {
                return (group, index)
            }
        }
        return nil
    }

    /// 自动换线：切到同集名、没试过的另一条线路
    /// （按选集里的线路顺序），改 episode 后 .task
    /// 自动重新解析新集；全部试完返回 false 停下
    /// 明说。已试集合保证不来回打转，线路数就是
    /// 上限。initialResolvedURL 只对首集生效
    /// （靠集 id/地址对上），换线后不会误用旧直链。
    @discardableResult
    private func autoSwitchLine(reason: String? = nil)
        -> Bool {
        triedEpisodeURLs.insert(episode.urlString)
        // 自动换线封顶 3 条（ResolveDeadline 口径）：
        // 线路多的源每条等满截止能串十几条、几分钟
        // 骨架屏，看着就是卡死；试满停下明说，用户
        // 亲手选线/选集会重置已试集合重新算。
        guard ResolveDeadline.shouldSwitchLineOnFailure(
            triedLineCount: triedEpisodeURLs.count)
        else { return false }
        let candidates = item.episodeGroups
            .flatMap(\.episodes)
            .filter {
                $0.title == episode.title
                    && $0.urlString != episode.urlString
                    && !triedEpisodeURLs.contains($0.urlString)
            }
        // 自动换线也只先换 m3u8 线，没有才退其他线。
        let candidate = candidates.first { $0.isM3U8Line }
            ?? candidates.first
        guard let candidate else { return false }
        resolveStatus = reason.map {
            ResolveFailureNotice.switchingStatus(reason: $0)
        } ?? "这条线不行，正在自动换下一条…"
        resolved = nil
        episode = candidate
        return true
    }

    /// 助手「上一集」：同线路往前一集。
    private func playPrevious() {
        guard let (group, index) = currentPosition, index > 0
        else { return }
        userRequestedPlayback = true
        triedEpisodeURLs = []
        switchGeneration += 1
        if group.episodes[index - 1].urlString
            != episode.urlString {
            resolved = nil
        }
        episode = group.episodes[index - 1]
    }

    /// 下一集（同线路）：给播放页片尾预热用。
    private var nextEpisode: Episode? {
        guard let (group, index) = currentPosition,
              index + 1 < group.episodes.count else { return nil }
        return group.episodes[index + 1]
    }

    /// Auto-play the next episode in the same source group.
    private func playNext() {
        guard let next = nextEpisode else { return }
        userRequestedPlayback = true
        triedEpisodeURLs = []
        switchGeneration += 1
        if next.urlString != episode.urlString {
            resolved = nil
        }
        episode = next
    }

}


/// tvOS has neither Slider nor Stepper: − / + buttons the remote
/// can focus, used for glass intensity and skip intro/outro.
struct TVStepper: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double

    var body: some View {
        HStack(spacing: 24) {
            Button {
                value = max(range.lowerBound, value - step)
            } label: {
                Image(systemName: "minus.circle.fill")
                    .font(.title2)
            }
            .buttonStyle(.droplet)
            .disabled(value <= range.lowerBound)
            ProgressView(value: value - range.lowerBound,
                         total: range.upperBound - range.lowerBound)
            Button {
                value = min(range.upperBound, value + step)
            } label: {
                Image(systemName: "plus.circle.fill")
                    .font(.title2)
            }
            .buttonStyle(.droplet)
            .disabled(value >= range.upperBound)
        }
        .foregroundStyle(Theme.amber)
    }
}

/// 头像视频复用判定：从播放页返回「现在播放」时，右上角
/// 小头像若每次 onAppear 都新建播放器，首帧出来前会先黑
/// 一下；同一个形象直接接着播，不重建。
enum AvatarVideoPolicy {
    static func shouldReuse(current: String?, next: String) -> Bool {
        current == next
    }
}

#if os(macOS)
private final class AvatarPlayerNSView: NSView {
    override func makeBackingLayer() -> CALayer { AVPlayerLayer() }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.backgroundColor = CGColor(gray: 1, alpha: 1)
        playerLayer.videoGravity = .resizeAspectFill
        playerLayer.backgroundColor = CGColor(gray: 1, alpha: 1)
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

private struct AvatarVideoLayer: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AvatarPlayerNSView {
        let view = AvatarPlayerNSView(frame: .zero)
        view.playerLayer.player = player
        return view
    }

    func updateNSView(_ view: AvatarPlayerNSView, context: Context) {
        if view.playerLayer.player !== player {
            view.playerLayer.player = player
        }
    }
}
#else
/// layerClass 即 AVPlayerLayer：画面层严格等于头像小框。
/// 以前用 SwiftUI VideoPlayer（整套 AVKit 播放器控件），从
/// 播放页返回时它的画面会失控撑满整屏——先黑屏、然后
/// Muse 工作大图盖住「现在播放」（真机反馈）。小头像只
/// 需要一层画面，不要播放器控件。
private final class AvatarPlayerUIView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .white
        clipsToBounds = true
        isUserInteractionEnabled = false
        layer.masksToBounds = true
        playerLayer.videoGravity = .resizeAspectFill
        playerLayer.backgroundColor = CGColor(gray: 1, alpha: 1)
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

private struct AvatarVideoLayer: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> AvatarPlayerUIView {
        let view = AvatarPlayerUIView(frame: .zero)
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ view: AvatarPlayerUIView, context: Context) {
        if view.playerLayer.player !== player {
            view.playerLayer.player = player
        }
    }
}
#endif

/// The living Muse: looping avatar video (the character itself moves,
/// like in the chat interface), muted and cropped to a circle.
struct AvatarVideoView: View {
    /// When set ("avatar" idle / "avatar-playing" / "avatar-working"),
    /// stay in this mood instead of rotating (companion mode linkage).
    var fixedMood: String? = nil
    @ObservedObject private var presence = MusePresence.shared
    @State private var player: AVQueuePlayer?
    @State private var looper: AVPlayerLooper?
    @State private var currentResource: String?
    /// Muse's moods: idle （发呆）, working （工作）, playing （玩耍）, making.
    private let moods = ["avatar", "avatar-working", "avatar-playing",
                         "avatar", "avatar-making", "avatar-playing"]
    @State private var moodIndex = 0

    var body: some View {
        // 静态形象常垫在视频下面：首帧没出来、换形象、从
        // 播放页返回的瞬间都先露出他本人，绝不先黑屏。
        ZStack {
            Color.white
            Image("Avatar").resizable().scaledToFill()
            if let player {
                AvatarVideoLayer(player: player)
            }
        }
        .clipped()
        .allowsHitTesting(false)
        .onAppear { playMood() }
        .onChange(of: fixedMood) { _, _ in playMood() }
        .onChange(of: presence.mood) { _, _ in
            // 底栏的 Muse 与助手页/陪看是同一个他：思考、陪看
            // 紧张时，底栏形象跟着变；没事时自由轮换。
            if fixedMood == nil { playMood() }
        }
        .task {
            // Switch mood every ~20 seconds, like the chat avatar.
            while !Task.isCancelled && fixedMood == nil {
                try? await Task.sleep(for: .seconds(20))
                guard presence.moodOverride == nil else { continue }
                moodIndex = (moodIndex + 1) % moods.count
                playMood()
            }
        }
        .onDisappear { player?.pause() }
    }

    private func playMood() {
        let resource = fixedMood
            ?? presence.moodOverride?.rawValue
            ?? moods[moodIndex]
        // 同一个形象接着播：返回页面时不新建播放器，
        // 不给黑屏和大图留出现的机会。
        if AvatarVideoPolicy.shouldReuse(current: currentResource,
                                        next: resource),
           let player {
            player.play()
            return
        }
        guard let url = Bundle.main.url(forResource: resource,
                                        withExtension: "mp4") else { return }
        let item = AVPlayerItem(url: url)
        let queue = AVQueuePlayer()
        queue.isMuted = true
        looper = AVPlayerLooper(player: queue, templateItem: item)
        currentResource = resource
        player = queue
        queue.play()
    }
}


/// 右上角助手入口：Muse 本人头像（会动）+「助手」，
/// 现在播放与搜索共用，点开进助手页。底栏不再放助手。
/// 现在播放顶栏用 prominent：本人放大住在顶栏，工作/休息/
/// 高兴/无奈每 6 秒轮换（只留形象、无字，视频+小动作一起变），
/// 真在思考/找片时切工作；减少动态效果时静止。
struct AssistantCornerButton: View {
    var onDark = false
    var prominent = false
    @EnvironmentObject private var store: Store
    @AppStorage(AIConnection.enabledKey) private var assistantEnabled = true
    @ObservedObject private var presence = MusePresence.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var figureState: AssistantFigureState = .happy
    @State private var bobbing = false

    private var effectiveState: AssistantFigureState {
        presence.moodOverride == .working ? .working : figureState
    }

    var body: some View {
        if assistantEnabled {
        NavigationLink {
            AIChatView().environmentObject(store)
        } label: {
            HStack(spacing: 6) {
                avatar
                if !prominent {
                    Text("助手")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(onDark ? .white : .primary)
                }
            }
            .padding(.horizontal, prominent ? 4 : 8)
            .padding(.vertical, prominent ? 4 : 5)
            .contentShape(Capsule())
        }
        .buttonStyle(.droplet)
        .liquidGlassCapsule(strong: true, onDark: onDark)
        .accessibilityLabel(prominent
                            ? "助手，\(effectiveState.label)"
                            : "助手")
        .task {
            guard prominent, !reduceMotion else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(6))
                guard presence.moodOverride != .working else { continue }
                withAnimation(.spring(response: 0.45,
                                      dampingFraction: 0.75)) {
                    figureState = figureState.next
                }
            }
        }
        .onAppear {
            guard prominent, !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.15)
                            .repeatForever(autoreverses: true)) {
                bobbing = true
            }
        }
        }
    }

    /// 本人头像：视频本身会动，再叠上下浮动/歪头，
    /// 顶栏小尺寸也一眼看得出他是活的，不是静态图标。
    private var avatar: some View {
        let size: CGFloat = prominent ? 48 : 28
        return ZStack(alignment: .topTrailing) {
            AvatarVideoView(fixedMood: prominent
                            ? effectiveState.mood.rawValue : nil)
                .frame(width: size, height: size)
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(
                    Color.primary.opacity(0.35), lineWidth: 1.5))
        }
        .frame(width: size, height: size)
        .offset(y: prominent && bobbing ? -2 : 1)
        .rotationEffect(.degrees(prominent && bobbing ? 2.5 : -2.5))
        .scaleEffect(prominent && bobbing ? 1.04 : 1)
    }
}

/// One bottom-bar item with an obvious tvOS focus state (zoom + amber
/// capsule), distinct from the merely-selected state.
/// 底栏选中水滴：浅蓝胶囊带顶部高光，像一滴水托住图标；
/// 切换时靠 matchedGeometry 从旧格滑到新格，途中拉长变形，
/// 落位回弹（视频里系统底栏那种动态）。
struct TabDropletPill: View {
    var pressed = false

    var body: some View {
        Capsule()
            .fill(LinearGradient(
                colors: Theme.isLight
                    ? [Color.blue.opacity(0.17),
                       Color.blue.opacity(0.09)]
                    : [Color.white.opacity(0.22),
                       Color.blue.opacity(0.12)],
                startPoint: .top, endPoint: .bottom))
            .overlay {
                // 水滴顶部反光 + 边缘亮线。
                Capsule()
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(
                                        Theme.isLight ? 0.75 : 0.45),
                                     Color.blue.opacity(0.28)],
                            startPoint: .top, endPoint: .bottom),
                        lineWidth: 1)
                Ellipse()
                    .fill(Color.white.opacity(
                        Theme.isLight ? 0.5 : 0.22))
                    .frame(height: 10)
                    .blur(radius: 4)
                    .padding(.horizontal, 14)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, 3)
            }
            .shadow(color: Color.blue.opacity(0.20),
                    radius: 6, y: 2)
            // 按下压扁、松手回弹，水滴感。
            .scaleEffect(x: pressed ? 1.07 : 1,
                         y: pressed ? 0.90 : 1)
            .padding(.horizontal, 4)
    }
}

struct TabBarItem: View {
    let tab: AppTab
    let selected: Bool
    /// 底栏水滴滑动的命名空间；不传则水滴原地出现。
    var droplet: Namespace.ID? = nil
    var pressed = false
    /// 「更多」格借用本样式时覆盖图标/标题（它不是真页签，
    /// 也不吃某个页签的逐个选色）。
    var iconOverride: String? = nil
    var titleOverride: String? = nil
    @Environment(\.isFocused) private var focused
    @AppStorage(AppearanceCustom.iconColorsKey)
    private var iconColorOverrides = ""

    private var iconColor: Color? {
        guard iconOverride == nil else { return nil }
        return AppearanceCustom.iconColor(
            slot: "tab.\(tab.rawValue)",
            overridesRaw: iconColorOverrides,
            isLight: Theme.isLight)
    }

    /// 选中变蓝（用户逐个选过色的图标尊重他的选择）。
    private var selectedColor: Color { iconColor ?? .blue }

    var body: some View {
        VStack(spacing: 1) {
            StyledIcon(
                base: iconOverride ?? tab.icon,
                color: selected ? selectedColor
                    : iconColor ?? Color.primary.opacity(
                        focused ? 1 : 0.92),
                size: 20)
                .symbolEffect(.bounce, value: selected)
                .frame(height: 26)
            Text(titleOverride ?? tab.title)
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .foregroundStyle(selected ? selectedColor
                    : Color.primary.opacity(focused ? 1 : 0.92))
        }
        .scaleEffect(pressed ? 0.90 : 1)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background {
            if focused {
                Capsule()
                    .fill(Color.primary.opacity(0.16))
                    .overlay(Capsule().strokeBorder(
                        Color.primary.opacity(0.55), lineWidth: 1.6))
                    .padding(.horizontal, 4)
            } else if selected {
                if let droplet {
                    TabDropletPill(pressed: pressed)
                        .matchedGeometryEffect(id: "tabDroplet",
                                               in: droplet)
                } else {
                    TabDropletPill(pressed: pressed)
                }
            }
        }
        #if os(tvOS)
        .scaleEffect(focused ? 1.14 : 1)
        .animation(.spring(response: 0.25, dampingFraction: 0.8),
                   value: focused)
        #endif
        .shadow(color: focused
                ? Color.primary.opacity(0.25) : .clear, radius: 8)
    }
}

/// Center assistant button label with tvOS focus zoom + brighter ring.
struct AssistantTabLabel: View {
    let selected: Bool
    let breathe: Bool
    let spin: Bool
    var droplet: Namespace.ID? = nil
    var pressed = false
    @Environment(\.isFocused) private var focused

    var body: some View {
        // 与其他图标单层对齐（真机反馈上下两层错位）：头像
        // 缩到与图标同高一排，不再向上突出。
        VStack(spacing: 1) {
            ZStack {
                Circle()
                    .strokeBorder(
                        AngularGradient(
                            colors: [Color.primary.opacity(0.55), .clear,
                                     Color.primary.opacity(0.25),
                                     .clear, Color.primary.opacity(0.55)],
                            center: .center),
                        lineWidth: focused ? 3 : 2)
                    .frame(width: 28, height: 28)
                    .rotationEffect(.degrees(spin ? 360 : 0))
                AvatarVideoView()
                    .frame(width: 24, height: 24)
                    .clipShape(Circle())
                    .shadow(color: Color.primary.opacity(0.25),
                            radius: breathe ? 8 : 4)
            }
            .frame(height: 26)
            Text("助手")
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
                .foregroundStyle(selected ? Color.blue
                    : Color.primary.opacity(focused ? 1 : 0.92))
        }
        .scaleEffect(pressed ? 0.90 : 1)
        .padding(.vertical, 6)
        .background {
            if selected, !focused {
                if let droplet {
                    TabDropletPill(pressed: pressed)
                        .matchedGeometryEffect(id: "tabDroplet",
                                               in: droplet)
                } else {
                    TabDropletPill(pressed: pressed)
                }
            }
        }
        #if os(tvOS)
        .scaleEffect(focused ? 1.16 : 1)
        .animation(.spring(response: 0.25, dampingFraction: 0.8),
                   value: focused)
        #endif
    }
}
