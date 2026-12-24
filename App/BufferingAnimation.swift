import SwiftUI

/// Muse One 自己的缓冲等待动画。
///
/// 参考的只是“点阵图案”这个想法，图案与实现均为原创：
/// 纯黑底上只有一束光在点阵里慢慢流动（白热线芯 + 局部
/// 变色 + 大段黑间隔），和开场那束光同一个语言，而不是
/// 整屏均匀彩虹描边。视频准备好后整层淡出，画面透出来。
enum BufferingAnimationStyle: String, CaseIterable, Identifiable {
    case flow
    case breathing
    case ripple
    case ribbon
    case snow
    case classic

    static let storageKey = "bufferingAnimationStyle"
    static let `default` = BufferingAnimationStyle.flow

    var id: String { rawValue }

    var title: String {
        switch self {
        case .flow: return "流光"
        case .breathing: return "呼吸"
        case .ripple: return "涟漪"
        case .ribbon: return "光带"
        case .snow: return "雪花"
        case .classic: return "经典"
        }
    }

    var subtitle: String {
        switch self {
        case .flow: return "一束光流过"
        case .breathing: return "网点明暗"
        case .ripple: return "水面波纹"
        case .ribbon: return "斜向光带"
        case .snow: return "星点闪烁"
        case .classic: return "系统加载圈"
        }
    }

    static func resolved(_ rawValue: String) -> BufferingAnimationStyle {
        BufferingAnimationStyle(rawValue: rawValue) ?? .default
    }

    /// 点阵亮度（0...1）。x/y 为归一化坐标，time 为秒。
    /// 纯函数，方便单测锁住“局部有光、大段是黑”的感觉。
    func intensity(x: Double, y: Double, time: Double) -> Double {
        let value: Double
        switch self {
        case .flow:
            // 一条横贯画面的光波：中心线随 x 与时间起伏，
            // 亮头沿 x 慢慢走，尾巴渐暗，其余地方保持黑。
            let center = 0.52 + 0.20 * sin((x * 1.15 - time * 0.16)
                                           * 2 * Double.pi)
            let distance = abs(y - center)
            let core = exp(-pow(distance / 0.055, 2))
            let halo = exp(-pow(distance / 0.20, 2)) * 0.38
            let head = Self.fraction(time * 0.13)
            let headDistance = Self.circularDistance(x, head)
            let local = 0.18 + 0.82 * exp(-pow(headDistance / 0.24, 2))
            value = (core + halo) * local
        case .breathing:
            // 中心一团光慢慢呼吸，边缘几乎全黑。
            let dx = (x - 0.5) * 1.35
            let dy = y - 0.5
            let distance = sqrt(dx * dx + dy * dy)
            let breath = 0.72 + 0.28 * sin(time * 1.7)
            value = exp(-pow(distance / (0.34 * breath), 2)) * breath
        case .ripple:
            // 同心波纹向外扩散，波峰之间是黑间隔。
            let dx = (x - 0.5) * 1.35
            let dy = y - 0.5
            let distance = sqrt(dx * dx + dy * dy)
            let wave = 0.5 + 0.5 * sin((distance * 3.4 - time * 0.55)
                                       * 2 * Double.pi)
            value = pow(wave, 5) * exp(-distance * 1.7)
        case .ribbon:
            // 一条斜光带逐行扫过，带外保持黑。
            let phase = Self.fraction(x * 0.35 + y * 0.75 - time * 0.16)
            let distance = min(phase, 1 - phase)
            value = exp(-pow(distance / 0.10, 2))
        case .snow:
            // 稀疏星点各自闪烁，不连成面。
            let seed = Self.hash(x: x, y: y)
            let twinkle = 0.5 + 0.5 * sin(time * (1.2 + seed)
                                          + seed * 40)
            value = seed > 0.72 ? pow(twinkle, 6) : 0
        case .classic:
            value = 0
        }
        return min(1, max(0, value))
    }

    /// 光的颜色只在局部出现：沿 x 从橙粉慢慢变到青蓝，
    /// 亮芯接近白色。不是整圈彩虹。
    func color(x: Double, intensity: Double) -> Color {
        if intensity > 0.78 {
            return Color.white.opacity(0.35 + 0.65 * intensity)
        }
        let stops: [(Double, Double, Double)] = [
            (1.00, 0.55, 0.38), // 橙粉
            (0.98, 0.45, 0.72), // 粉紫
            (0.45, 0.55, 1.00), // 蓝
            (0.35, 0.90, 0.95), // 青
        ]
        let scaled = min(0.999, max(0, x)) * Double(stops.count - 1)
        let index = Int(scaled)
        let fraction = scaled - Double(index)
        let a = stops[index]
        let b = stops[min(index + 1, stops.count - 1)]
        return Color(
            red: a.0 + (b.0 - a.0) * fraction,
            green: a.1 + (b.1 - a.1) * fraction,
            blue: a.2 + (b.2 - a.2) * fraction
        ).opacity(0.16 + 0.84 * intensity)
    }

    private static func fraction(_ value: Double) -> Double {
        value - floor(value)
    }

    private static func circularDistance(_ a: Double,
                                         _ b: Double) -> Double {
        let distance = abs(a - b)
        return min(distance, 1 - distance)
    }

    private static func hash(x: Double, y: Double) -> Double {
        let value = sin(x * 127.1 + y * 311.7) * 43758.5453
        return fraction(value)
    }
}

/// 点阵画布：设置预览与播放缓冲共用同一套绘制。
struct BufferingDotMatrix: View {
    var style: BufferingAnimationStyle
    /// 预览小图点更密一点；全屏则疏一点，留黑。
    var compact: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0,
                                paused: reduceMotion)) { context in
            Canvas { canvas, size in
                draw(in: &canvas, size: size,
                     time: reduceMotion
                         ? 1.25
                         : context.date.timeIntervalSinceReferenceDate)
            }
        }
        .accessibilityHidden(true)
    }

    private func draw(in canvas: inout GraphicsContext,
                      size: CGSize, time: Double) {
        guard size.width > 1, size.height > 1 else { return }
        let spacing: CGFloat = compact ? 7 : 15
        let columns = max(8, Int(size.width / spacing))
        let rows = max(5, Int(size.height / spacing))
        let stepX = size.width / CGFloat(columns)
        let stepY = size.height / CGFloat(rows)
        let baseRadius = min(stepX, stepY) * (compact ? 0.16 : 0.13)

        for row in 0..<rows {
            let y = (Double(row) + 0.5) / Double(rows)
            for column in 0..<columns {
                let x = (Double(column) + 0.5) / Double(columns)
                let intensity = style.intensity(x: x, y: y, time: time)
                // 没光的点只留极淡的底点，黑仍然是主角。
                let alpha = 0.045 + intensity * 0.955
                let radius = baseRadius * (0.72 + intensity * 1.55)
                let center = CGPoint(x: (CGFloat(column) + 0.5) * stepX,
                                     y: (CGFloat(row) + 0.5) * stepY)
                let rect = CGRect(x: center.x - radius,
                                  y: center.y - radius,
                                  width: radius * 2,
                                  height: radius * 2)
                let color = intensity > 0.03
                    ? style.color(x: x, intensity: intensity)
                    : Color.white.opacity(alpha)
                if intensity > 0.55 {
                    // 白热线芯外的大光晕：先画一层柔光。
                    let glowRadius = radius * 3.4
                    let glowRect = CGRect(
                        x: center.x - glowRadius,
                        y: center.y - glowRadius,
                        width: glowRadius * 2,
                        height: glowRadius * 2)
                    canvas.fill(
                        Path(ellipseIn: glowRect),
                        with: .color(color.opacity(0.10 * intensity)))
                }
                canvas.fill(Path(ellipseIn: rect), with: .color(color))
            }
        }
    }
}

/// 播放页缓冲层：刚进入（initial）整屏黑底点阵；
/// 播到一半卡住（rebuffer）半透明压在画面上，不遮死视频。
struct PlaybackBufferingOverlay: View {
    var style: BufferingAnimationStyle
    var title: String
    var isInitial: Bool
    var elapsedSeconds: Double
    /// 当前下载网速（系统核实测），没有就不显示。
    var speedText: String? = nil

    private var label: String {
        if elapsedSeconds >= 12 {
            return "网络有点慢，正在继续连接…"
        }
        return isInitial ? "正在准备画面…" : "正在缓冲…"
    }

    var body: some View {
        ZStack {
            Color.black.opacity(isInitial ? 1 : 0.62)
                .ignoresSafeArea()
            if style == .classic {
                VStack(spacing: 16) {
                    ProgressView()
                        .controlSize(.large)
                        .tint(.white)
                    Text(label)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white.opacity(0.82))
                    if let speedText {
                        Label(speedText, systemImage:
                            "speedometer")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.white.opacity(0.6))
                    }
                }
            } else {
                BufferingDotMatrix(style: style)
                    .ignoresSafeArea()
                VStack(spacing: 8) {
                    Spacer()
                    Text("Muse One")
                        .font(.headline.weight(.semibold))
                        .tracking(3)
                        .foregroundStyle(.white.opacity(0.92))
                    Text(label)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.68))
                    if let speedText {
                        Label(speedText, systemImage:
                            "speedometer")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.white.opacity(0.55))
                    }
                    if !title.isEmpty {
                        Text(title)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.45))
                            .lineLimit(1)
                            .padding(.horizontal, 32)
                    }
                }
                .padding(.bottom, 44)
            }
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }
}

/// 设置页里的小预览（16:9 黑底点阵，和真机缓冲同一画法）。
struct BufferingAnimationPreview: View {
    var style: BufferingAnimationStyle

    var body: some View {
        ZStack {
            Color.black
            if style == .classic {
                ProgressView()
                    .controlSize(.small)
                    .tint(.white)
            } else {
                BufferingDotMatrix(style: style, compact: true)
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .accessibilityHidden(true)
    }
}

/// 缓冲状态判定（纯逻辑，单测覆盖）：
/// 刚进入还没出过画面 = initial；出过画面又等 = rebuffer；
/// 用户自己暂停时不算缓冲，不弹动画挡画面。
enum PlaybackBufferingLogic {
    static func shouldShow(isBuffering: Bool,
                           userPaused: Bool) -> Bool {
        isBuffering && !userPaused
    }

    static func isInitial(hasStartedPlayback: Bool) -> Bool {
        !hasStartedPlayback
    }

    /// AVPlayer 是否在等数据：还没 ready、buffer 空、
    /// 或 timeControlStatus 处于 waiting 都算。
    static func avPlayerIsBuffering(itemReady: Bool,
                                    bufferEmpty: Bool,
                                    waiting: Bool,
                                    likelyToKeepUp: Bool) -> Bool {
        if !itemReady { return true }
        if waiting { return true }
        return bufferEmpty && !likelyToKeepUp
    }
}
