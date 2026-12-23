import SwiftUI

// MARK: - 海报氛围粒子
//
// 头图海报上飘一层跟影片气质走的粒子：雨夜悬疑下雨、
// 冬日圣诞落雪、爱情青春飘花瓣、山林田园落叶、战争
// 动作飞火星。雪/花瓣/落叶会在海报顶部积一层，拖动或
// 翻页时被抖落、加速飘散（学的是感觉，实现原创）。
// 风格判断：先看片名/简介/分类关键词，再看海报主色，
// 都对不上时按片名稳定选一种，不随机乱跳。
// 设置 → 自定义海报墙里可关；减少动态效果时静止稀疏。

enum PosterParticleKind: String, CaseIterable {
    case rain       // 雨滴 + 雨丝
    case snow       // 雪花 + 顶部积雪
    case petals     // 花瓣 + 顶部落花
    case leaves     // 落叶 + 顶部积叶
    case embers     // 火星上飘

    var label: String {
        switch self {
        case .rain: return "雨"
        case .snow: return "雪"
        case .petals: return "花瓣"
        case .leaves: return "落叶"
        case .embers: return "火星"
        }
    }

    /// 关键词 → 风格。顺序即优先级：雪/花这类强信号先判，
    /// 「爱情战争片」先飘花瓣还是火星由片名里的词决定。
    private static let keywordRules: [(PosterParticleKind, [String])] = [
        (.snow, ["雪", "冬", "冰", "圣诞", "新年", "极地", "北极",
                 "寒", "霜", "Christmas", "Winter", "Snow", "Frozen"]),
        (.petals, ["樱", "桃花", "花开", "春", "恋", "爱情", "浪漫",
                   "少女", "青春", "婚", "初恋", "心动", "Romance",
                   "Love", "Spring"]),
        (.embers, ["战", "火", "爆炸", "枪", "警匪", "黑帮", "复仇",
                   "末日", "机甲", "坦克", "战场", "War", "Fire"]),
        (.leaves, ["秋", "叶", "森林", "山林", "田园", "乡村", "自然",
                   "丛林", "荒野", "Autumn", "Forest"]),
        (.rain, ["雨", "夜", "悬疑", "侦探", "雾", "海港", "都市",
                 "犯罪", "惊悚", "恐怖", "Rain", "Night"]),
    ]

    static func classify(title: String,
                         overview: String? = nil,
                         category: String? = nil,
                         palette: PosterRGB? = nil) -> PosterParticleKind {
        // 片名权重最高，其次分类，最后简介（简介太长容易误判，
        // 只在前面都没命中时参考）。
        for text in [title, category ?? ""] where !text.isEmpty {
            for (kind, words) in keywordRules
            where words.contains(where: { text.contains($0) }) {
                return kind
            }
        }
        if let overview, !overview.isEmpty {
            let head = String(overview.prefix(60))
            for (kind, words) in keywordRules
            where words.contains(where: { head.contains($0) }) {
                return kind
            }
        }
        // 海报主色兜底：粉红偏亮飘花瓣、绿意落叶、深蓝下雨、
        // 冷白落雪、暗红橙飞火星。
        if let p = palette {
            let mx = max(p.red, p.green, p.blue)
            let mn = min(p.red, p.green, p.blue)
            let brightness = (p.red + p.green + p.blue) / 3
            if brightness > 0.72, mx - mn < 0.18 { return .snow }
            if p.green > p.red + 0.08, p.green > p.blue + 0.04 {
                return .leaves
            }
            if p.red > p.green + 0.18, p.red > p.blue + 0.22 {
                return brightness > 0.45 ? .petals : .embers
            }
            if p.blue > p.red + 0.10 { return .rain }
        }
        // 都对不上：按片名稳定三选一，同一部片永远同一种。
        let fallback: [PosterParticleKind] = [.rain, .petals, .leaves]
        var hash = 5381
        for scalar in title.unicodeScalars {
            hash = ((hash << 5) &+ hash) &+ Int(scalar.value)
        }
        return fallback[abs(hash) % fallback.count]
    }
}

/// 头图粒子层：压在海报上、不挡点按。shake 0…1.2 由父视图
/// 拖动/翻页时喂进来，粒子加速飘散、顶部积层被抖薄。
struct PosterParticleOverlay: View {
    let kind: PosterParticleKind
    /// 同一部片粒子布局稳定，换片换布局。
    let seedTitle: String
    var shake: Double = 0

    @AppStorage("posterParticles") private var enabled = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var seed: Double {
        var hash = 5381.0
        for scalar in seedTitle.unicodeScalars {
            hash = hash * 33 + Double(scalar.value)
        }
        return hash.truncatingRemainder(dividingBy: 997)
    }

    var body: some View {
        if enabled {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0,
                                    paused: reduceMotion)) { timeline in
                Canvas { context, size in
                    draw(context: context, size: size,
                         time: reduceMotion
                             ? 12.0
                             : timeline.date.timeIntervalSinceReferenceDate)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    /// 确定性伪随机：同一编号永远同参数，不用存粒子数组。
    private func rand(_ index: Int, _ salt: Int) -> Double {
        let value = sin(seed + Double(index * 37 + salt * 101) * 127.1)
            * 43758.5453
        return value - floor(value)
    }

    private var particleCount: Int {
        let base: Int
        switch kind {
        case .rain: base = 90
        case .snow: base = 70
        case .petals, .leaves: base = 42
        case .embers: base = 55
        }
        return reduceMotion ? base / 3 : base
    }

    private func draw(context: GraphicsContext, size: CGSize,
                      time: Double) {
        guard size.width > 10, size.height > 10 else { return }
        let speedBoost = 1.0 + shake * 2.4
        for index in 0..<particleCount {
            let phase = rand(index, 1)
            let laneX = rand(index, 2)
            let sizeScale = 0.55 + rand(index, 3) * 0.9
            let fallSpeed: Double
            switch kind {
            case .rain: fallSpeed = 0.55 + rand(index, 4) * 0.5
            case .snow: fallSpeed = 0.045 + rand(index, 4) * 0.05
            case .petals, .leaves:
                fallSpeed = 0.05 + rand(index, 4) * 0.045
            case .embers: fallSpeed = 0.06 + rand(index, 4) * 0.07
            }
            let progress = (time * fallSpeed * speedBoost + phase)
                .truncatingRemainder(dividingBy: 1)
            let swayAmp = (kind == .rain ? 2.0 : 16.0)
                * (1 + shake * 1.6) * sizeScale
            let sway = sin(time * (0.7 + rand(index, 5))
                           + phase * 6.283) * swayAmp
            let x = laneX * size.width + sway
                + shake * (rand(index, 6) - 0.5) * 60
            let travel = size.height + 60
            let y = kind == .embers
                ? size.height + 30 - progress * travel
                : progress * travel - 30
            let fade = min(1, min(progress, 1 - progress) * 6)
            switch kind {
            case .rain:
                drawRain(context, x: x, y: y, scale: sizeScale,
                         fade: fade, index: index)
            case .snow:
                let radius = (1.4 + rand(index, 7) * 3.2) * sizeScale
                context.fill(
                    Path(ellipseIn: CGRect(
                        x: x - radius, y: y - radius,
                        width: radius * 2, height: radius * 2)),
                    with: .color(.white.opacity(
                        (0.45 + rand(index, 8) * 0.5) * fade)))
            case .petals:
                drawPetal(context, x: x, y: y, scale: sizeScale,
                          fade: fade, index: index, time: time)
            case .leaves:
                drawLeaf(context, x: x, y: y, scale: sizeScale,
                         fade: fade, index: index, time: time)
            case .embers:
                let radius = (1.1 + rand(index, 7) * 2.2) * sizeScale
                let warm = rand(index, 8)
                context.fill(
                    Path(ellipseIn: CGRect(
                        x: x - radius * 2.6, y: y - radius * 2.6,
                        width: radius * 5.2, height: radius * 5.2)),
                    with: .color(Color(red: 1, green: 0.45,
                                       blue: 0.1)
                        .opacity(0.16 * fade)))
                context.fill(
                    Path(ellipseIn: CGRect(
                        x: x - radius, y: y - radius,
                        width: radius * 2, height: radius * 2)),
                    with: .color(Color(red: 1,
                                       green: 0.55 + warm * 0.35,
                                       blue: 0.15 + warm * 0.3)
                        .opacity(0.85 * fade)))
            }
        }
        drawCap(context, size: size)
    }

    /// 雨：斜雨丝 + 贴在「玻璃」上往下滑的水滴（带拖尾），
    /// 拖动时雨丝拉长、水滴滑得更快。
    private func drawRain(_ context: GraphicsContext,
                          x: Double, y: Double, scale: Double,
                          fade: Double, index: Int) {
        if index % 3 == 0 {
            // 水滴：圆头 + 上方渐细拖尾
            let radius = (2.2 + rand(index, 9) * 2.4) * scale
            var trail = Path()
            trail.move(to: CGPoint(x: x, y: y - radius * (4 + shake * 5)))
            trail.addLine(to: CGPoint(x: x, y: y))
            context.stroke(trail,
                           with: .color(.white.opacity(0.28 * fade)),
                           lineWidth: radius * 0.55)
            context.fill(
                Path(ellipseIn: CGRect(
                    x: x - radius, y: y - radius * 1.25,
                    width: radius * 2, height: radius * 2.5)),
                with: .color(.white.opacity(0.55 * fade)))
            context.fill(
                Path(ellipseIn: CGRect(
                    x: x - radius * 0.45, y: y - radius * 0.8,
                    width: radius * 0.7, height: radius * 0.7)),
                with: .color(.white.opacity(0.9 * fade)))
        } else {
            let length = (14 + rand(index, 9) * 22) * scale
                * (1 + shake * 0.9)
            let slant = length * 0.18
            var streak = Path()
            streak.move(to: CGPoint(x: x, y: y))
            streak.addLine(to: CGPoint(x: x + slant, y: y + length))
            context.stroke(streak,
                           with: .color(.white.opacity(
                               (0.18 + rand(index, 10) * 0.3) * fade)),
                           lineWidth: 1.1 * scale)
        }
    }

    private func drawPetal(_ context: GraphicsContext,
                           x: Double, y: Double, scale: Double,
                           fade: Double, index: Int, time: Double) {
        var ctx = context
        ctx.translateBy(x: x, y: y)
        ctx.rotate(by: .radians(
            time * (0.6 + rand(index, 11)) + rand(index, 12) * 6.283))
        let w = (7 + rand(index, 13) * 6) * scale
        let h = w * 0.62
        // 花瓣：一头尖一头圆的椭圆，粉白两色
        var petal = Path()
        petal.move(to: CGPoint(x: -w / 2, y: 0))
        petal.addQuadCurve(to: CGPoint(x: w / 2, y: 0),
                           control: CGPoint(x: 0, y: -h))
        petal.addQuadCurve(to: CGPoint(x: -w / 2, y: 0),
                           control: CGPoint(x: 0, y: h * 0.7))
        let pink = rand(index, 14)
        ctx.fill(petal, with: .color(
            Color(red: 1, green: 0.72 + pink * 0.24,
                  blue: 0.80 + pink * 0.18)
                .opacity(0.85 * fade)))
    }

    private func drawLeaf(_ context: GraphicsContext,
                          x: Double, y: Double, scale: Double,
                          fade: Double, index: Int, time: Double) {
        var ctx = context
        ctx.translateBy(x: x, y: y)
        ctx.rotate(by: .radians(
            sin(time * (0.9 + rand(index, 11))
                + rand(index, 12) * 6.283) * 1.1
            + rand(index, 15) * 6.283))
        let w = (9 + rand(index, 13) * 7) * scale
        let h = w * 0.45
        var leaf = Path()
        leaf.move(to: CGPoint(x: -w / 2, y: 0))
        leaf.addQuadCurve(to: CGPoint(x: w / 2, y: 0),
                          control: CGPoint(x: 0, y: -h))
        leaf.addQuadCurve(to: CGPoint(x: -w / 2, y: 0),
                          control: CGPoint(x: 0, y: h))
        // 绿 / 赭黄 / 棕红，秋意混色
        let palette: [Color] = [
            Color(red: 0.35, green: 0.62, blue: 0.28),
            Color(red: 0.85, green: 0.58, blue: 0.20),
            Color(red: 0.72, green: 0.32, blue: 0.18),
            Color(red: 0.55, green: 0.70, blue: 0.30),
        ]
        let color = palette[Int(rand(index, 14) * 4) % 4]
        ctx.fill(leaf, with: .color(color.opacity(0.9 * fade)))
        var vein = Path()
        vein.move(to: CGPoint(x: -w / 2, y: 0))
        vein.addLine(to: CGPoint(x: w / 2, y: 0))
        ctx.stroke(vein, with: .color(.black.opacity(0.18 * fade)),
                   lineWidth: 0.8)
    }

    /// 顶部积层：雪/落花/积叶在海报顶边积一层波浪边，
    /// 拖动抖动时变薄（被抖落了），松手慢慢积回来由
    /// 父视图的 shake 衰减动画驱动。
    private func drawCap(_ context: GraphicsContext, size: CGSize) {
        let color: Color
        let baseHeight: Double
        switch kind {
        case .snow:
            color = .white.opacity(0.92); baseHeight = 16
        case .petals:
            color = Color(red: 1, green: 0.82, blue: 0.88)
                .opacity(0.85); baseHeight = 10
        case .leaves:
            color = Color(red: 0.62, green: 0.48, blue: 0.24)
                .opacity(0.8); baseHeight = 9
        case .rain, .embers:
            return
        }
        let height = baseHeight * max(0.25, 1 - shake * 0.65)
        var cap = Path()
        cap.move(to: CGPoint(x: 0, y: 0))
        let steps = 24
        for step in 0...steps {
            let x = size.width * Double(step) / Double(steps)
            let bump = sin(Double(step) * 1.7 + seed) * 3.5
                + sin(Double(step) * 0.6 + seed * 2) * 2.5
            cap.addLine(to: CGPoint(
                x: x, y: max(2, height + bump)))
        }
        cap.addLine(to: CGPoint(x: size.width, y: 0))
        cap.closeSubpath()
        context.fill(cap, with: .color(color))
    }
}
