import SwiftUI
import Darwin

/// 缓冲时给用户看的真实数据：网速 + 已加载量。
/// 网速三核共用网卡流量实测（见 InterfaceTraffic），
/// 已加载量各核报各自的：系统核是 accessLog 累计字节 +
/// 前方已缓冲秒数，VLC 是缓冲进度，强核是缓存秒数/百分比；
/// 外核另用进入播放页以来网卡累计下载字节兜底。
/// 没有真实数据就不显示，绝不编造。
struct BufferingStats: Equatable {
    var speedBytesPerSecond: Double?
    var loadedBytes: Double?
    var bufferedSeconds: Double?
    var percent: Double?
    /// 当前画面真实尺寸（三核各自上报），清晰度由此算，
    /// 不认源名标注、不编造；没就绪就留空不显示。
    var videoWidth: Double?
    var videoHeight: Double?

    var isEmpty: Bool {
        speedBytesPerSecond == nil && loadedBytes == nil
            && bufferedSeconds == nil && percent == nil
            && videoWidth == nil && videoHeight == nil
    }

    /// 新上报覆盖旧值，缺的字段保留旧的：外核分多次
    /// 报（先尺寸、后进度）时不互相冲掉。
    func merging(_ newer: BufferingStats) -> BufferingStats {
        var result = self
        if let v = newer.speedBytesPerSecond {
            result.speedBytesPerSecond = v
        }
        if let v = newer.loadedBytes { result.loadedBytes = v }
        if let v = newer.bufferedSeconds {
            result.bufferedSeconds = v
        }
        if let v = newer.percent { result.percent = v }
        if let v = newer.videoWidth { result.videoWidth = v }
        if let v = newer.videoHeight { result.videoHeight = v }
        return result
    }

    /// 清晰度档位按短边算（竖屏片 1080×1920 也是
    /// 1080P），后面带真实分辨率，一眼看清在播哪档。
    var clarityLine: String? {
        guard let videoWidth, let videoHeight,
              videoWidth >= 16, videoHeight >= 16 else {
            return nil
        }
        let w = Int(videoWidth.rounded())
        let h = Int(videoHeight.rounded())
        let short = min(w, h)
        let label: String
        switch short {
        case 2000...: label = "4K"
        case 1400...: label = "2K"
        case 1000...: label = "1080P"
        case 700...: label = "720P"
        case 460...: label = "480P"
        case 340...: label = "360P"
        default: label = "标清"
        }
        return "清晰度 \(label)（\(w)×\(h)）"
    }

    /// 第一行：网速 + 清晰度并排，有什么显示什么。
    var speedClarityLine: String? {
        let parts = [speedLine, clarityLine].compactMap { $0 }
        return parts.isEmpty ? nil
            : parts.joined(separator: " · ")
    }

    /// 第一行：网速。测到 0 也显示「0 KB/s」，
    /// 让用户一眼看出是线没数据，而不是界面没更新。
    var speedLine: String? {
        guard let speedBytesPerSecond else { return nil }
        return "网速 " + NetworkSpeed.format(
            bytesPerSecond: speedBytesPerSecond)
    }

    /// 第二行：已加载量 + 前方缓冲/进度，有什么显示什么。
    var loadedLine: String? {
        var parts: [String] = []
        if let loadedBytes, loadedBytes > 0 {
            parts.append("已加载 " + Self.formatBytes(loadedBytes))
        }
        if let bufferedSeconds, bufferedSeconds >= 1 {
            parts.append("前方缓冲 \(Int(bufferedSeconds.rounded())) 秒")
        }
        if let percent {
            let clamped = min(100, max(0, percent))
            parts.append("缓冲进度 \(Int(clamped.rounded()))%")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func formatBytes(_ bytes: Double) -> String {
        if bytes >= 1024 * 1024 * 1024 {
            return String(format: "%.2f GB",
                          bytes / 1024 / 1024 / 1024)
        }
        if bytes >= 1024 * 1024 {
            return String(format: "%.1f MB", bytes / 1024 / 1024)
        }
        return String(format: "%.0f KB", bytes / 1024)
    }

    /// VLC 缓冲回调的进度：不同版本有 0...1 与 0...100
    /// 两种标度，统一成百分比；越界/NaN 直接丢弃。
    static func normalizedPercent(_ progress: Double) -> Double? {
        guard progress.isFinite, progress >= 0 else { return nil }
        let percent = progress <= 1 ? progress * 100 : progress
        guard percent <= 100 else { return nil }
        return percent
    }

    /// VLC 缓冲进度是不是还在缓冲：progress 可能是
    /// 0...100 标度，旧写法 progress < 1 在 5% 时就
    /// 报「不缓冲」，缓冲层被撤、首帧看门狗落空。
    /// 先归一成百分比再判；拿不到进度按还在缓冲算。
    static func isBufferingProgress(_ progress: Double) -> Bool {
        guard let percent = normalizedPercent(progress) else {
            return true
        }
        return percent < 99.5
    }
}

/// 网卡累计接收字节（Wi-Fi en* + 蜂窝 pdp_ip*，不含回环）。
/// 三核都走系统网络栈，采样差分就是实时下载网速，
/// 不依赖各核私有接口。计数是设备级：播放时流量
/// 绝大部分来自当前视频，后台小流量会有少量偏差。
enum InterfaceTraffic {
    static func receivedBytes() -> UInt64? {
        var addresses: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addresses) == 0,
              let first = addresses else { return nil }
        defer { freeifaddrs(addresses) }
        var total: UInt64 = 0
        var found = false
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = cursor {
            defer { cursor = entry.pointee.ifa_next }
            guard let namePtr = entry.pointee.ifa_name,
                  let addr = entry.pointee.ifa_addr,
                  addr.pointee.sa_family == UInt8(AF_LINK)
            else { continue }
            let name = String(cString: namePtr)
            guard name.hasPrefix("en") || name.hasPrefix("pdp_ip")
            else { continue }
            guard let data = entry.pointee.ifa_data else { continue }
            let stats = data.assumingMemoryBound(to: if_data.self)
                .pointee
            total += UInt64(stats.ifi_ibytes)
            found = true
        }
        return found ? total : nil
    }

    /// 两次采样算网速：计数回绕/重置（变小）时返回 nil，
    /// 调用方重置基线，下一拍再出数，不显示假速度。
    static func speed(previousBytes: UInt64, previousAt: Date,
                      currentBytes: UInt64, currentAt: Date)
        -> Double? {
        let elapsed = currentAt.timeIntervalSince(previousAt)
        guard elapsed >= 0.5, currentBytes >= previousBytes
        else { return nil }
        return Double(currentBytes - previousBytes) / elapsed
    }
}

/// Muse One 自己的缓冲等待动画（2026-12-27 效果图定版）。
///
/// 六款都是深海藏青底上的线条与光点：流光环、呼吸点、
/// 涟漪、星轨、光带、水滴。纯 Canvas 矢量绘制，每款
/// 元素数封顶几十个，不下图片、不开粒子、不做模糊滤镜，
/// 缓冲时不抢播放的内存和主线程。设置预览与播放缓冲
/// 共用同一套画法，预览什么样真机就什么样。
enum BufferingAnimationStyle: String, CaseIterable, Identifiable {
    case flowRing
    case breathingDots
    case ripple
    case starOrbit
    case ribbon
    case droplet

    static let storageKey = "bufferingAnimationStyle"
    static let `default` = BufferingAnimationStyle.flowRing

    var id: String { rawValue }

    var title: String {
        switch self {
        case .flowRing: return "流光环"
        case .breathingDots: return "呼吸点"
        case .ripple: return "涟漪"
        case .starOrbit: return "星轨"
        case .ribbon: return "光带"
        case .droplet: return "水滴"
        }
    }

    var subtitle: String {
        switch self {
        case .flowRing: return "细光环旋转带拖尾"
        case .breathingDots: return "三颗光点呼吸缩放"
        case .ripple: return "同心圆波纹扩散"
        case .starOrbit: return "小星点沿圆轨运行"
        case .ribbon: return "斜向光带扫过进度条"
        case .droplet: return "玻璃水滴形变脉动"
        }
    }

    /// 每款一帧最多画多少个元素：封顶几十个，
    /// 证明轻量、不吃内存（单测锁住上限）。
    var elementCount: Int {
        switch self {
        case .flowRing: return 29
        case .breathingDots: return 10
        case .ripple: return 7
        case .starOrbit: return 24
        case .ribbon: return 6
        case .droplet: return 8
        }
    }

    /// 旧版点阵六款的存档迁移到新六款，不丢用户选择：
    /// 流光→流光环、呼吸→呼吸点、雪花→星轨、经典→水滴。
    static func resolved(_ rawValue: String)
        -> BufferingAnimationStyle {
        switch rawValue {
        case "flow": return .flowRing
        case "breathing": return .breathingDots
        case "snow": return .starOrbit
        case "classic": return .droplet
        default:
            return BufferingAnimationStyle(rawValue: rawValue)
                ?? .default
        }
    }

    /// 周期相位 0...1（纯函数，单测覆盖）。
    static func cyclePhase(time: Double, period: Double) -> Double {
        guard period > 0 else { return 0 }
        let value = time / period
        return value - floor(value)
    }
}

/// 六款共用的深海青配色：白热芯 + 青蓝光，不整屏彩虹。
enum BufferingPalette {
    static let core = Color.white
    static let cyan = Color(red: 0.38, green: 0.86, blue: 1.0)
    static let blue = Color(red: 0.16, green: 0.46, blue: 1.0)
    static let deep = Color(red: 0.015, green: 0.05, blue: 0.11)
}

/// 缓冲动画画布：设置预览与播放缓冲共用。
/// 30fps、每款几十个矢量元素；减动效时停在静态一帧。
struct BufferingAnimationCanvas: View {
    var style: BufferingAnimationStyle
    /// 竖屏视频框/设置预览里图形收小、中心略上提，
    /// 不压下方文案。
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
        guard size.width > 8, size.height > 8 else { return }
        let unit = min(size.width, size.height)
        let center = CGPoint(
            x: size.width / 2,
            y: size.height * (compact ? 0.46 : 0.44))
        switch style {
        case .flowRing:
            drawFlowRing(in: &canvas, center: center,
                         radius: unit * 0.20, time: time)
        case .breathingDots:
            drawBreathingDots(in: &canvas, center: center,
                              unit: unit, time: time)
        case .ripple:
            drawRipple(in: &canvas, center: center,
                       maxRadius: unit * 0.26, time: time)
        case .starOrbit:
            drawStarOrbit(in: &canvas, center: center,
                          radius: unit * 0.23, time: time)
        case .ribbon:
            drawRibbon(in: &canvas, center: center,
                       size: size, unit: unit, time: time)
        case .droplet:
            drawDroplet(in: &canvas, center: center,
                        unit: unit, time: time)
        }
    }

    /// 光点：外晕 + 中晕 + 白芯三层同心圆代替模糊滤镜。
    private func glowDot(in canvas: inout GraphicsContext,
                         center: CGPoint, radius: CGFloat,
                         opacity: Double) {
        for (scale, alpha) in [(3.2, 0.10), (1.9, 0.22), (1.0, 0.95)] {
            let r = radius * CGFloat(scale)
            canvas.fill(
                Path(ellipseIn: CGRect(x: center.x - r,
                                       y: center.y - r,
                                       width: r * 2, height: r * 2)),
                with: .color((scale == 1.0
                              ? BufferingPalette.core
                              : BufferingPalette.cyan)
                    .opacity(alpha * opacity)))
        }
    }

    /// 01 流光环：细环打底，亮弧带拖尾旋转，头上白热点。
    private func drawFlowRing(in canvas: inout GraphicsContext,
                              center: CGPoint, radius: CGFloat,
                              time: Double) {
        let ring = Path(ellipseIn: CGRect(
            x: center.x - radius, y: center.y - radius,
            width: radius * 2, height: radius * 2))
        canvas.stroke(ring,
                      with: .color(BufferingPalette.blue.opacity(0.35)),
                      lineWidth: max(1, radius * 0.02))
        // 拖尾：24 小段弧，越靠头越亮越粗。
        let head = time * 1.9
        let segments = 24
        for index in 0..<segments {
            let t = Double(index) / Double(segments)
            let start = head - t * 1.9
            var arc = Path()
            arc.addArc(center: center, radius: radius,
                       startAngle: .radians(start - 0.09),
                       endAngle: .radians(start), clockwise: false)
            canvas.stroke(
                arc,
                with: .color(BufferingPalette.cyan
                    .opacity(0.85 * pow(1 - t, 1.6))),
                style: StrokeStyle(
                    lineWidth: max(1, radius * 0.045 * (1 - t * 0.7)),
                    lineCap: .round))
        }
        let headPoint = CGPoint(
            x: center.x + radius * CGFloat(cos(head)),
            y: center.y + radius * CGFloat(sin(head)))
        glowDot(in: &canvas, center: headPoint,
                radius: radius * 0.045, opacity: 1)
    }

    /// 02 呼吸点：三颗光点依次呼吸缩放，脚下淡淡光影。
    private func drawBreathingDots(in canvas: inout GraphicsContext,
                                   center: CGPoint, unit: CGFloat,
                                   time: Double) {
        let shadow = CGRect(x: center.x - unit * 0.26,
                            y: center.y + unit * 0.13,
                            width: unit * 0.52, height: unit * 0.045)
        canvas.fill(Path(ellipseIn: shadow),
                    with: .color(BufferingPalette.blue.opacity(0.16)))
        for index in 0..<3 {
            let wave = 0.5 + 0.5 * sin(time * 2.4
                                       - Double(index) * 0.9)
            let x = center.x + CGFloat(index - 1) * unit * 0.17
            glowDot(in: &canvas,
                    center: CGPoint(x: x, y: center.y),
                    radius: unit * (0.016 + 0.020 * CGFloat(wave)),
                    opacity: 0.35 + 0.65 * wave)
        }
    }

    /// 03 涟漪：同心圆一圈圈扩散变淡，中心白热点。
    private func drawRipple(in canvas: inout GraphicsContext,
                            center: CGPoint, maxRadius: CGFloat,
                            time: Double) {
        for index in 0..<4 {
            let phase = BufferingAnimationStyle.cyclePhase(
                time: time + Double(index) * 0.65, period: 2.6)
            let radius = maxRadius * CGFloat(0.18 + 0.82 * phase)
            let ring = Path(ellipseIn: CGRect(
                x: center.x - radius, y: center.y - radius,
                width: radius * 2, height: radius * 2))
            canvas.stroke(
                ring,
                with: .color(BufferingPalette.cyan
                    .opacity(0.75 * (1 - phase))),
                lineWidth: max(1, maxRadius * 0.012))
        }
        glowDot(in: &canvas, center: center,
                radius: maxRadius * 0.055, opacity: 1)
    }

    /// 04 星轨：细圆轨 + 小星点拖尾沿轨运行，头上星芒。
    private func drawStarOrbit(in canvas: inout GraphicsContext,
                               center: CGPoint, radius: CGFloat,
                               time: Double) {
        let orbit = Path(ellipseIn: CGRect(
            x: center.x - radius, y: center.y - radius,
            width: radius * 2, height: radius * 2))
        canvas.stroke(orbit,
                      with: .color(BufferingPalette.blue.opacity(0.4)),
                      lineWidth: max(1, radius * 0.012))
        let head = -time * 1.35
        for index in 0..<18 {
            let t = Double(index) / 18
            let angle = head + t * 1.7
            let point = CGPoint(
                x: center.x + radius * CGFloat(cos(angle)),
                y: center.y + radius * CGFloat(sin(angle)))
            let r = radius * CGFloat(0.028 * (1 - t) + 0.006)
            canvas.fill(
                Path(ellipseIn: CGRect(x: point.x - r,
                                       y: point.y - r,
                                       width: r * 2, height: r * 2)),
                with: .color(BufferingPalette.cyan
                    .opacity(0.9 * (1 - t))))
        }
        let headPoint = CGPoint(
            x: center.x + radius * CGFloat(cos(head)),
            y: center.y + radius * CGFloat(sin(head)))
        glowDot(in: &canvas, center: headPoint,
                radius: radius * 0.035, opacity: 1)
        // 星芒十字线。
        let spark = radius * 0.16
        var cross = Path()
        cross.move(to: CGPoint(x: headPoint.x - spark,
                               y: headPoint.y))
        cross.addLine(to: CGPoint(x: headPoint.x + spark,
                                  y: headPoint.y))
        cross.move(to: CGPoint(x: headPoint.x,
                               y: headPoint.y - spark))
        cross.addLine(to: CGPoint(x: headPoint.x,
                                  y: headPoint.y + spark))
        canvas.stroke(cross,
                      with: .color(BufferingPalette.core.opacity(0.8)),
                      lineWidth: max(1, radius * 0.01))
        glowDot(in: &canvas, center: center,
                radius: radius * 0.03, opacity: 0.8)
    }

    /// 05 光带：玻璃进度条里斜向光带来回扫过。
    /// 条内填充只是呼吸明暗，不冒充真实缓冲百分比。
    private func drawRibbon(in canvas: inout GraphicsContext,
                            center: CGPoint, size: CGSize,
                            unit: CGFloat, time: Double) {
        let width = min(size.width * 0.72, unit * 2.1)
        let height = max(14, unit * 0.13)
        let rect = CGRect(x: center.x - width / 2,
                          y: center.y - height / 2,
                          width: width, height: height)
        let track = Path(roundedRect: rect,
                         cornerRadius: height / 2)
        canvas.fill(track,
                    with: .color(BufferingPalette.deep.opacity(0.75)))
        canvas.stroke(track,
                      with: .color(BufferingPalette.cyan.opacity(0.45)),
                      lineWidth: 1)
        let inner = rect.insetBy(dx: height * 0.18,
                                 dy: height * 0.18)
        let innerPath = Path(roundedRect: inner,
                             cornerRadius: inner.height / 2)
        let breath = 0.55 + 0.45 * sin(time * 1.8)
        canvas.fill(
            innerPath,
            with: .linearGradient(
                Gradient(colors: [
                    BufferingPalette.cyan.opacity(0.25 + 0.35 * breath),
                    BufferingPalette.blue.opacity(0.55),
                ]),
                startPoint: CGPoint(x: inner.minX, y: inner.midY),
                endPoint: CGPoint(x: inner.maxX, y: inner.midY)))
        // 斜光带：裁进条内，左右往返扫。
        var clipped = canvas
        clipped.clip(to: innerPath)
        let phase = BufferingAnimationStyle.cyclePhase(
            time: time, period: 2.2)
        let sweepX = inner.minX - inner.width * 0.25
            + inner.width * 1.5 * CGFloat(phase)
        let band = inner.width * 0.16
        var beam = Path()
        beam.move(to: CGPoint(x: sweepX, y: inner.maxY + height))
        beam.addLine(to: CGPoint(x: sweepX + band,
                                 y: inner.maxY + height))
        beam.addLine(to: CGPoint(x: sweepX + band + height * 1.6,
                                 y: inner.minY - height))
        beam.addLine(to: CGPoint(x: sweepX + height * 1.6,
                                 y: inner.minY - height))
        beam.closeSubpath()
        clipped.fill(beam,
                     with: .color(BufferingPalette.core.opacity(0.5)))
    }

    /// 06 水滴：玻璃水滴形变脉动，脚下涟漪椭圆。
    private func drawDroplet(in canvas: inout GraphicsContext,
                             center: CGPoint, unit: CGFloat,
                             time: Double) {
        let pulse = 1 + 0.045 * sin(time * 2.2)
        let height = unit * 0.44 * CGFloat(pulse)
        let width = height * 0.68
        let top = CGPoint(x: center.x,
                          y: center.y - height * 0.58)
        let bottomY = center.y + height * 0.42
        // 脚下涟漪。
        for index in 0..<3 {
            let phase = BufferingAnimationStyle.cyclePhase(
                time: time + Double(index) * 0.8, period: 2.4)
            let rx = width * CGFloat(0.55 + 0.85 * phase)
            let ry = rx * 0.22
            let ring = Path(ellipseIn: CGRect(
                x: center.x - rx, y: bottomY - ry,
                width: rx * 2, height: ry * 2))
            canvas.stroke(
                ring,
                with: .color(BufferingPalette.cyan
                    .opacity(0.55 * (1 - phase))),
                lineWidth: max(1, unit * 0.006))
        }
        // 水滴轮廓：尖顶 + 圆肚，两段贝塞尔。
        var drop = Path()
        drop.move(to: top)
        drop.addCurve(
            to: CGPoint(x: center.x, y: bottomY),
            control1: CGPoint(x: center.x + width * 0.52,
                              y: center.y - height * 0.05),
            control2: CGPoint(x: center.x + width * 0.5,
                              y: bottomY - height * 0.08))
        drop.addCurve(
            to: top,
            control1: CGPoint(x: center.x - width * 0.5,
                              y: bottomY - height * 0.08),
            control2: CGPoint(x: center.x - width * 0.52,
                              y: center.y - height * 0.05))
        canvas.fill(
            drop,
            with: .linearGradient(
                Gradient(colors: [
                    BufferingPalette.cyan.opacity(0.10),
                    BufferingPalette.blue.opacity(0.38),
                    BufferingPalette.cyan.opacity(0.55),
                ]),
                startPoint: top,
                endPoint: CGPoint(x: center.x, y: bottomY)))
        canvas.stroke(
            drop,
            with: .color(BufferingPalette.cyan.opacity(0.85)),
            lineWidth: max(1, unit * 0.008))
        // 左上高光 + 肚里小光点，玻璃感。
        let highlight = CGRect(
            x: center.x - width * 0.30,
            y: center.y - height * 0.02,
            width: width * 0.13, height: height * 0.30)
        canvas.fill(Path(ellipseIn: highlight),
                    with: .color(BufferingPalette.core.opacity(0.35)))
        glowDot(in: &canvas,
                center: CGPoint(x: center.x + width * 0.14,
                                y: bottomY - height * 0.20),
                radius: unit * 0.014, opacity: 0.9)
    }
}

/// 播放页缓冲层：刚进入（initial）整屏深海底 + 动画；
/// 播到一半卡住（rebuffer）半透明压在画面上，不遮死视频。
struct PlaybackBufferingOverlay: View {
    var style: BufferingAnimationStyle
    var title: String
    var isInitial: Bool
    var elapsedSeconds: Double
    /// 网速 + 已加载量（真实数据），没有就不显示。
    var stats: BufferingStats = BufferingStats()
    /// 竖屏信息页的顶部视频框只有 16:9 高：缓冲层
    /// 只铺视频框、文案收紧，不整屏盖住下方介绍选集，
    /// 也不重复显示下方已有的片名。
    var isCompact: Bool = false

    private var label: String {
        if elapsedSeconds >= 12 {
            return "网络有点慢，正在继续连接…"
        }
        return isInitial ? "正在加载画面…" : "正在缓冲…"
    }

    /// 网速一行、已加载一行，字号比状态文案小一档，
    /// 数字等宽不跳动；两行都没有时整块不占位。
    @ViewBuilder
    private func statsLines(opacity: Double) -> some View {
        if let speedLine = stats.speedClarityLine {
            Label(speedLine, systemImage: "speedometer")
                .font((isCompact ? Font.caption : Font.callout)
                    .weight(.medium).monospacedDigit())
                .foregroundStyle(.white.opacity(opacity))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        if let loadedLine = stats.loadedLine {
            Label(loadedLine, systemImage: "arrow.down.circle")
                .font((isCompact ? Font.caption2 : Font.caption)
                    .monospacedDigit())
                .foregroundStyle(.white.opacity(opacity * 0.85))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
    }

    var body: some View {
        ZStack {
            if isInitial {
                LinearGradient(
                    colors: [BufferingPalette.deep,
                             Color(red: 0.01, green: 0.03,
                                   blue: 0.07)],
                    startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea(isCompact ? [] : .all)
            } else {
                Color.black.opacity(0.62)
                    .ignoresSafeArea(isCompact ? [] : .all)
            }
            BufferingAnimationCanvas(style: style,
                                     compact: isCompact)
                .ignoresSafeArea(isCompact ? [] : .all)
            VStack(spacing: isCompact ? 4 : 8) {
                Spacer()
                if !isCompact {
                    Text("Muse One")
                        .font(.headline.weight(.semibold))
                        .tracking(3)
                        .foregroundStyle(.white.opacity(0.92))
                }
                Text(label)
                    .font(isCompact
                          ? Font.caption : Font.subheadline)
                    .foregroundStyle(.white.opacity(0.68))
                statsLines(opacity: 0.72)
                if !isCompact, !title.isEmpty {
                    Text(title)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.45))
                        .lineLimit(1)
                        .padding(.horizontal, 32)
                }
            }
            // 全屏底部控制条占约 110pt：文案抬到控制条
            // 上方，网速/已加载/片名不被圆形键盖住
            // （2026-12-25 真机截图里只露半行）。竖屏
            // 视频框矮，只留进度条一行高度。
            .padding(.bottom,
                     PlaybackBufferingLogic
                        .overlayBottomPadding(
                            isCompact: isCompact))
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }
}

/// 设置页里的小预览（深海底 + 同款动画，和真机缓冲同一画法）。
struct BufferingAnimationPreview: View {
    var style: BufferingAnimationStyle

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [BufferingPalette.deep,
                         Color(red: 0.01, green: 0.03, blue: 0.07)],
                startPoint: .top, endPoint: .bottom)
            BufferingAnimationCanvas(style: style, compact: true)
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

    /// 还没出过画面就必须露缓冲层，哪怕内核误报
    /// 「不缓冲」：黑屏无字最像卡死。用户暂停与
    /// 自救终态（常驻提示换线路）时不露。
    static func shouldShow(isBuffering: Bool,
                           hasStartedPlayback: Bool,
                           userPaused: Bool,
                           recoveryExhausted: Bool) -> Bool {
        !userPaused && !recoveryExhausted
            && (isBuffering || !hasStartedPlayback)
    }

    static func isInitial(hasStartedPlayback: Bool) -> Bool {
        !hasStartedPlayback
    }

    /// 缓冲文案离底距离：全屏让开底部胶囊行+进度条，
    /// 竖屏信息页视频框只让开进度条一行，文案不被
    /// 顶出 16:9 视频框、更不盖下方介绍选集。
    static func overlayBottomPadding(isCompact: Bool) -> Double {
        isCompact ? 52 : 118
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

// MARK: 播放提示小牌（C · 极简，2026-12-26 定版）

/// 播放提示统一版式：顶部居中半透明小牌、白字短句、
/// 底部一条绿色进度光。取代橙框长句 +「知道了」——
/// 提示自动消失，不用点；只有真能点的动作（换核）
/// 才在牌里留一个绿色文字键。
enum PlaybackNoticeBannerLayout {
    static let cornerRadius: Double = 14
    static let horizontalPadding: Double = 18
    static let verticalPadding: Double = 10
    static let progressHeight: Double = 2.5
    static let maxWidth: Double = 520
    /// 普通提示停留秒数：够看清一句短话就收起，
    /// 不像旧版挂 8 秒压画面。常驻失败提示不走这个。
    static let autoDismissSeconds: Double = 4.5

    /// 底部进度光亮段占比：随时间在 0.18…0.82 间
    /// 平滑往返，像一条在走的光，不冒充真实进度。
    static func progressFraction(at date: Date) -> Double {
        let phase = date.timeIntervalSinceReferenceDate
            .truncatingRemainder(dividingBy: 2.4) / 2.4
        let wave = 0.5 - 0.5 * cos(phase * 2 * Double.pi)
        return 0.18 + 0.64 * wave
    }
}

struct PlaybackNoticeBanner: View {
    var message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 10) {
            Text(message)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .lineLimit(2)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .font(.subheadline.bold())
                    .foregroundStyle(Color(red: 0.25, green: 0.95,
                                           blue: 0.62))
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal,
                 PlaybackNoticeBannerLayout.horizontalPadding)
        .padding(.vertical,
                 PlaybackNoticeBannerLayout.verticalPadding)
        .frame(maxWidth: PlaybackNoticeBannerLayout.maxWidth)
        .background {
            RoundedRectangle(
                cornerRadius: PlaybackNoticeBannerLayout
                    .cornerRadius)
                .fill(.ultraThinMaterial)
                .overlay(RoundedRectangle(
                    cornerRadius: PlaybackNoticeBannerLayout
                        .cornerRadius)
                    .fill(Color.black.opacity(0.38)))
                .overlay(RoundedRectangle(
                    cornerRadius: PlaybackNoticeBannerLayout
                        .cornerRadius)
                    .strokeBorder(Color.white.opacity(0.22),
                                  lineWidth: 1))
        }
        .overlay(alignment: .bottom) { progressLight }
        .clipShape(RoundedRectangle(
            cornerRadius: PlaybackNoticeBannerLayout.cornerRadius))
        .shadow(color: .black.opacity(0.35), radius: 14, y: 4)
    }

    /// 底部绿色进度光：轨道淡淡的，亮段来回走，
    /// 只表示「正在处理」，不编造百分比。
    private var progressLight: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) {
            context in
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Rectangle()
                        .fill(Color.white.opacity(0.16))
                    Rectangle()
                        .fill(LinearGradient(
                            colors: [Color(red: 0.10, green: 0.85,
                                           blue: 0.55),
                                     Color(red: 0.35, green: 1.0,
                                           blue: 0.72)],
                            startPoint: .leading,
                            endPoint: .trailing))
                        .frame(width: geo.size.width
                            * PlaybackNoticeBannerLayout
                                .progressFraction(at: context.date))
                }
            }
            .frame(height: PlaybackNoticeBannerLayout
                .progressHeight)
        }
        .allowsHitTesting(false)
    }
}
