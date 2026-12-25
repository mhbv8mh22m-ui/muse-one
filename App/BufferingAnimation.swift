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

/// 点阵网格上限：iPad 全屏按 15pt 间距有六千多点，
/// 30fps 逐点算光晕会抢主线程，缓冲时越画越卡。
/// 大屏自动放大间距封顶，样子不变、点数可控。
enum BufferingDotGrid {
    /// 总点数上限：手机全屏约 1456 点不变，
    /// iPad 全屏六千多点按比例缩到上限内。
    static let maxDots = 2400

    static func size(width: Double, height: Double,
                     compact: Bool) -> (columns: Int, rows: Int) {
        let spacing = compact ? 7.0 : 15.0
        var columns = max(8, Int(width / spacing))
        var rows = max(5, Int(height / spacing))
        if columns * rows > maxDots {
            let scale = (Double(maxDots)
                / Double(columns * rows)).squareRoot()
            columns = max(8, Int(Double(columns) * scale))
            rows = max(5, Int(Double(rows) * scale))
        }
        return (columns, rows)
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
        let grid = BufferingDotGrid.size(
            width: Double(size.width),
            height: Double(size.height), compact: compact)
        let columns = grid.columns
        let rows = grid.rows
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
        return isInitial ? "正在准备画面…" : "正在缓冲…"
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
            Color.black.opacity(isInitial ? 1 : 0.62)
                .ignoresSafeArea(isCompact ? [] : .all)
            if style == .classic {
                VStack(spacing: isCompact ? 8 : 16) {
                    ProgressView()
                        .controlSize(isCompact ? .regular : .large)
                        .tint(.white)
                    Text(label)
                        .font((isCompact
                               ? Font.caption : Font.subheadline)
                            .weight(.medium))
                        .foregroundStyle(.white.opacity(0.82))
                    statsLines(opacity: 0.65)
                }
                .padding(.bottom, isCompact ? 44 : 0)
            } else {
                BufferingDotMatrix(style: style,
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
