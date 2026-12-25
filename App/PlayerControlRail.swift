import SwiftUI
#if os(iOS)
import AVKit
import MediaPlayer
import UIKit
#endif

// MARK: - 播放控件（圆形无字）
//
// 用户 2026-12-24 看了参考视频后定版：画面中间全空，
// 没有中央圆钮、没有右侧控件；底部进度条（已播 +
// 剩余时间）下方一排小圆形毛玻璃键，键上没有字——
// 上一集/暂停/下一集/字幕/音轨/倍速/画中画/投屏/
// 收藏/锁定/更多，暂停键白色实心、其余半透明。
// 点字幕/音轨/倍速在键上方弹毛玻璃菜单，菜单里才
// 有字；画面/内核/助手/全屏收进「…」更多。
// 右下「剧集」键位置不动，左声音/右亮度竖滑不变。

/// 播放控件的一项。primary 直接露在圆形键一排，
/// menu 收进「…」，顺序即显示顺序。
enum PlayerProgressControl: String, CaseIterable, Identifiable {
    case previous
    case playPause
    case next
    case subtitles
    case speed
    case pictureInPicture
    case airPlay
    case fullscreen
    case more
    case audioTrack
    case aspect
    case kernel
    case favorite
    case assistant
    case lock

    var id: String { rawValue }
}

enum PlayerProgressControlLogic {
    /// 圆形键一排直接露的（效果图定版顺序）：
    /// 上一集/暂停/下一集/字幕/音轨/倍速/画中画/
    /// 投屏/收藏/锁定/更多。没上下集、没影片信息
    /// （直播）就不占位。
    static func primaryItems(hasPrevious: Bool, hasNext: Bool,
                             hasFavorite: Bool)
        -> [PlayerProgressControl] {
        [.previous, .playPause, .next, .subtitles,
         .audioTrack, .speed, .pictureInPicture, .airPlay,
         .favorite, .lock, .more]
            .filter { item in
                switch item {
                case .previous: return hasPrevious
                case .next: return hasNext
                case .favorite: return hasFavorite
                default: return true
                }
            }
    }

    /// 「…」菜单里的：不常用的收起来，画面才干净。
    /// 全屏也收这里（圆形一排不放），退出全屏从这走。
    static func menuItems() -> [PlayerProgressControl] {
        [.aspect, .kernel, .assistant, .fullscreen]
    }

    static func title(for item: PlayerProgressControl,
                      isLive: Bool, isFullscreen: Bool,
                      isFavorite: Bool,
                      isPlaying: Bool = true) -> String {
        switch item {
        case .playPause: return isPlaying ? "暂停" : "播放"
        case .previous: return isLive ? "上一台" : "上一集"
        case .next: return isLive ? "下一台" : "下一集"
        case .speed: return "倍速"
        case .subtitles: return "字幕"
        case .audioTrack: return "音轨"
        case .aspect: return "画面"
        case .kernel: return "内核"
        case .favorite: return isFavorite ? "已收藏" : "收藏"
        case .assistant: return "助手"
        case .pictureInPicture: return "画中画"
        case .airPlay: return "投屏"
        case .lock: return "锁定"
        case .fullscreen: return isFullscreen ? "退出全屏" : "全屏"
        case .more: return "更多"
        }
    }

    static func icon(for item: PlayerProgressControl,
                     isFullscreen: Bool,
                     isFavorite: Bool,
                     isPlaying: Bool = true) -> String {
        switch item {
        case .playPause:
            return isPlaying ? "pause.fill" : "play.fill"
        case .previous: return "backward.end.fill"
        case .next: return "forward.end.fill"
        case .speed: return "gauge.with.dots.needle.50percent"
        case .subtitles: return "captions.bubble.fill"
        case .audioTrack: return "waveform"
        case .aspect: return "aspectratio"
        case .kernel: return "cpu"
        case .favorite: return isFavorite ? "heart.fill" : "heart"
        case .assistant: return "person.crop.circle"
        case .pictureInPicture: return "pip.enter"
        case .airPlay: return "airplayvideo"
        case .lock: return "lock.fill"
        case .fullscreen:
            return isFullscreen
                ? "arrow.down.right.and.arrow.up.left"
                : "arrow.up.left.and.arrow.down.right"
        case .more: return "ellipsis"
        }
    }

    /// 圆形键直径：横屏/iPad 一排 11 个正好放下用
    /// 48，窄屏（竖屏全屏）缩到 40 并允许横滑看全，
    /// 不挤成一团、点按区不小于 40。
    static func circleDiameter(containerWidth: CGFloat)
        -> CGFloat {
        containerWidth >= 560 ? 48 : 40
    }

    static func circleSpacing(containerWidth: CGFloat)
        -> CGFloat {
        containerWidth >= 560 ? 10 : 8
    }

    /// 一排圆形键总宽（居中排布与单测共用）。
    static func circleRowWidth(itemCount: Int,
                               containerWidth: CGFloat) -> CGFloat {
        guard itemCount > 0 else { return 0 }
        let d = circleDiameter(containerWidth: containerWidth)
        let gap = circleSpacing(containerWidth: containerWidth)
        return CGFloat(itemCount) * d
            + CGFloat(itemCount - 1) * gap
    }
}

/// 控件自动收起判定（纯逻辑，单测覆盖）。
/// 旧逻辑 4 秒到点只查一次：还在缓冲/没起播时
/// 判定不过就作废，之后播起来控件永远不收
/// （2026-12-25 用户反馈「控件收起」）。
/// 现在分三档：真在播且没人占着控件就收；
/// 缓冲/拖进度/面板浮层开着先等一会再查，
/// 不作废；用户暂停/锁定/已收起就停，
/// 恢复播放/解锁时会重新 poke 计时。
enum PlayerControlsAutoHideLogic {
    enum Decision: Equatable {
        case retract
        case waitAndRetry
        case keepVisible
    }

    /// 无操作多久收起（秒）。
    static let autoHideSeconds: Double = 4
    /// 等待档复查间隔（秒）：缓冲结束/面板关掉后
    /// 最多再等这么久就收，不用用户再点一下。
    static let retrySeconds: Double = 1

    static func decision(isPlaying: Bool,
                         userPaused: Bool,
                         controlsLocked: Bool,
                         controlsVisible: Bool,
                         isScrubbing: Bool,
                         panelOpen: Bool) -> Decision {
        if !controlsVisible || controlsLocked
            || userPaused {
            return .keepVisible
        }
        if !isPlaying || isScrubbing || panelOpen {
            return .waitAndRetry
        }
        return .retract
    }
}

/// 横屏上滑选集判定：竖直滑动够长且明显比横向大才算，
/// 免得和双击快进、横滑、捏合打架；下滑收起面板。
enum EpisodeSwipeLogic {
    enum Action: Equatable {
        case openEpisodes
        case closeEpisodes
        case none
    }

    static func action(translationWidth: CGFloat,
                       translationHeight: CGFloat,
                       panelOpen: Bool,
                       canOpen: Bool) -> Action {
        let vertical = abs(translationHeight)
        let horizontal = abs(translationWidth)
        guard vertical >= 56, vertical > horizontal * 1.2
        else { return .none }
        if translationHeight < 0 {
            return canOpen && !panelOpen ? .openEpisodes : .none
        }
        return panelOpen ? .closeEpisodes : .none
    }

    /// 选集面板高度：装得下标题行 + 一排海报卡，
    /// 上方视频仍露大半；矮屏有下限、高屏有上限，
    /// 不撑满整屏。
    static func panelHeight(containerHeight: CGFloat) -> CGFloat {
        min(320, max(214, containerHeight * 0.5))
    }
}


/// 触摸调节（用户 2026-12-24）：工具面板不再放声音/亮度
/// 滑杆，改屏幕竖滑——左半屏调声音、右半屏调亮度，
/// 上滑变大、下滑变小，中央小透明胶囊显示百分比。
enum TouchAdjustLogic {
    enum Kind: Equatable {
        case volume
        case brightness
    }

    /// 起手点在左半屏调声音，右半屏调亮度。
    static func kind(startX: CGFloat, width: CGFloat) -> Kind {
        startX < width / 2 ? .volume : .brightness
    }

    /// 竖滑才算调节：位移够大且明显比横向大，
    /// 不和双击快进、捏合、横滑打架。
    static func isAdjustDrag(translationWidth: CGFloat,
                             translationHeight: CGFloat) -> Bool {
        let vertical = abs(translationHeight)
        return vertical >= 18
            && vertical > abs(translationWidth) * 1.2
    }

    /// 上滑变大、下滑变小；滑满一屏高约走满量程，
    /// 亮度不低于 5% 免得黑到看不见。
    static func value(start: Double,
                      translationHeight: CGFloat,
                      containerHeight: CGFloat,
                      kind: Kind) -> Double {
        let span = max(containerHeight, 1)
        let raw = start - Double(translationHeight / span) * 1.2
        let floor = kind == .brightness ? 0.05 : 0
        return min(max(raw, floor), 1)
    }

    static func percent(_ value: Double) -> Int {
        Int((min(max(value, 0), 1) * 100).rounded())
    }
}

/// 牌堆剧集（用户 2026-12-24 定版，12-25 手绘定型）：
/// 右下角「剧集」键呼出，先只露出焦点集一张大卡，
/// 其余集同尺寸叠在它正后方。第一屏只要一点点
/// 堆叠感、分层不用太多（用户 2026-12-25）：后面
/// 只露两层卡边，其余先藏在牌堆里，滑动展开
/// 时才全部排出来。
/// 焦点集在最前面完整露出；手指一滑动，牌堆像
/// 扇面一样打开（用户 2026-12-25）：选择区仍在
/// 右下最大，其余集往右上展开、逐张倾斜、第二张
/// 开始逐张递减，每张集名都露出来；松手定住扇面可点任意集。
/// 点卡播那一集（真选集，不是花架子），无操作 2 秒收回。
enum EpisodeArcLogic {
    /// 一次叠的张数：最前面焦点集 1 张 + 后面 6 张。
    static let visibleRadius = 3
    /// 选择区槽位：牌堆最前面一张（右下角大卡）。
    static let selectionSlot = visibleRadius

    static func isSelectionSlot(_ slot: Int) -> Bool {
        slot == selectionSlot
    }

    /// 牌堆深度：0 是最前面，越大越靠后。
    static func depth(slot: Int) -> Int {
        max(0, selectionSlot - slot)
    }

    /// 第一屏露出的层数：最前面一张 + 后面两层卡边。
    /// 一点点堆叠感就行，分层不用太多（用户
    /// 2026-12-25）；更靠后的卡先藏在牌堆里，
    /// 滑动扇面打开时再全部排出来。
    static let deckVisibleDepth = 2

    /// 牌堆状态下实际错开的深度，封顶两层：
    /// 深度 3...6 的卡与深度 2 同位，被它完全盖住，
    /// 第一屏只看见三层。
    static func deckDepth(slot: Int) -> Int {
        min(depth(slot: slot), deckVisibleDepth)
    }

    /// 槽位 -3...3 对应的集下标：焦点集在最前面（槽位 3），
    /// 后面的槽位依次是它前面的集，越靠后集数越小。
    static func episodeIndex(focus: Int, slot: Int) -> Int {
        focus + slot - selectionSlot
    }
    /// 无操作自动收回秒数。
    static let autoHideSeconds = 2.0

    /// 右下「剧集」键常驻条件：点播 + 有影片信息即可，
    /// 不要求入口带换集回调/自带选集（历史续播常缺，
    /// 缺了现拉详情、就地解析，绝不点选集就返回）。
    /// 直播没选集、竖屏信息页下方已有选集，不显示。
    static func shouldShowButton(isLive: Bool,
                                 hasVodItem: Bool,
                                 isPortraitInfo: Bool) -> Bool {
        !isLive && hasVodItem && !isPortraitInfo
    }

    /// 初始焦点 = 当前播放集（用户 2026-12-25）：
    /// 点「剧集」第一屏选择区就是正在播的那集，
    /// 不是第一集、也不是上次滑到的位置。认法三层：
    /// 播放链接相同最准；集名去掉空格和前导零相同
    /// （「第01集」=「第1集」）；再不行认集号。
    /// 都认不出才落第一集，不编造。
    static func initialFocusIndex(episodes: [Episode],
                                  current: Episode?) -> Int {
        guard let current, !episodes.isEmpty else { return 0 }
        if !current.urlString.isEmpty,
           let index = episodes.firstIndex(where: {
               $0.urlString == current.urlString
           }) {
            return index
        }
        let currentTitle = normalizedEpisodeTitle(current.title)
        if !currentTitle.isEmpty,
           let index = episodes.firstIndex(where: {
               normalizedEpisodeTitle($0.title) == currentTitle
           }) {
            return index
        }
        if let number = episodeNumber(in: current.title),
           let index = episodes.firstIndex(where: {
               episodeNumber(in: $0.title) == number
           }) {
            return index
        }
        return 0
    }

    /// 集名归一：去空格、转小写、数字去掉前导零。
    static func normalizedEpisodeTitle(_ title: String) -> String {
        var result = ""
        var digits = ""
        func flushDigits() {
            if !digits.isEmpty {
                result += String(Int(digits) ?? 0)
                digits = ""
            }
        }
        for character in title.lowercased() {
            if character.isNumber {
                digits.append(character)
            } else {
                flushDigits()
                if !character.isWhitespace {
                    result.append(character)
                }
            }
        }
        flushDigits()
        return result
    }

    /// 集名里的第一个数字（集号），没有返回 nil。
    static func episodeNumber(in title: String) -> Int? {
        var digits = ""
        for character in title {
            if character.isNumber {
                digits.append(character)
            } else if !digits.isEmpty {
                break
            }
        }
        return digits.isEmpty ? nil : Int(digits)
    }

    static func clampedFocus(_ focus: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return min(max(focus, 0), count - 1)
    }

    /// 上滑（translationHeight 为负）看后面的集，
    /// 下滑回前面的集；每滑约 54pt 换一集。
    static func focusAfterDrag(startFocus: Int,
                               translationHeight: CGFloat,
                               count: Int) -> Int {
        let steps = Int((-translationHeight / 54).rounded())
        return clampedFocus(startFocus + steps, count: count)
    }

    /// 牌堆里每张同尺寸（用户手绘）：后面的卡不缩小，
    /// 只靠往右上错开一条边露出层数。
    static func scale(slot: Int) -> CGFloat {
        1
    }

    /// 扇面打开后每张的大小（用户 2026-12-25）：
    /// 选择区（深度 0）最大，第二张开始逐张递减，
    /// 越往右上越小，不再大小错落。iPad 宽依次约
    /// 232、200、176、155、137、121、107pt。
    static func spreadScale(slot: Int) -> CGFloat {
        let scales: [CGFloat] = [1, 0.86, 0.76, 0.67,
                                 0.59, 0.52, 0.46]
        return scales[min(depth(slot: slot), scales.count - 1)]
    }

    /// 手指滑多远扇面全打开：约 140pt 跟手展开，
    /// 滑一点开一点，不是松手才跳变。
    static func spreadProgress(
        translationHeight: CGFloat) -> CGFloat {
        min(1, abs(translationHeight) / 140)
    }

    /// 卡宽度：iPad 横屏（高约 820）232pt，集数和剧照
    /// 都看得清；手机横屏随屏高收，不撑出画面。
    /// 牌堆时七张同宽；滑动展开后按 spreadScale
    /// 逐张递减，进度中间值平滑插值。
    static func cardWidth(slot: Int,
                          containerHeight: CGFloat,
                          spreadProgress: CGFloat = 0) -> CGFloat {
        let base = min(232, max(132, containerHeight * 0.42))
        let progress = min(max(spreadProgress, 0), 1)
        let scale = 1 + (spreadScale(slot: slot) - 1) * progress
        return base * scale
    }

    /// 集名字号：选择区 19 号；展开后其余集 13 号，
    /// 跟展开进度走，牌堆时不露字所以不跳。
    static func titleFontSize(slot: Int,
                              spreadProgress: CGFloat = 0) -> CGFloat {
        if isSelectionSlot(slot) { return 19 }
        let progress = min(max(spreadProgress, 0), 1)
        return 19 - 6 * progress
    }

    /// 后一层比前一层往右上错开的距离：iPad 8pt、
    /// 手机横屏 5pt，只露两层、总共错开 16/10pt，
    /// 一点点堆叠感，不是一摞厚牌。
    static func stackStep(containerHeight: CGFloat) -> CGFloat {
        containerHeight >= 600 ? 8 : 5
    }

    /// 卡片中心点：最前面一张压在右下角、完整露出，
    /// 后面只露两层卡边（上边和右边各一条），
    /// 更靠后的藏在牌堆里。最外层卡边离屏边 18pt，
    /// 最前面那张的下沿给「剧集」键和进度条留位；
    /// 滑动时从牌堆插值到扇面位置。
    static func center(slot: Int, container: CGSize,
                       spreadProgress: CGFloat = 0) -> CGPoint {
        let progress = min(max(spreadProgress, 0), 1)
        let deck = deckCenter(slot: slot, container: container)
        if progress == 0 { return deck }
        let spread = spreadCenter(slot: slot,
                                  container: container)
        return CGPoint(
            x: deck.x + (spread.x - deck.x) * progress,
            y: deck.y + (spread.y - deck.y) * progress)
    }

    /// 牌堆中心点（未滑动时）。
    static func deckCenter(slot: Int,
                           container: CGSize) -> CGPoint {
        let width = cardWidth(slot: slot,
                              containerHeight: container.height)
        let height = width * 9 / 16
        let step = stackStep(containerHeight: container.height)
        let depth = CGFloat(deckDepth(slot: slot))
        let maxDepth = CGFloat(deckVisibleDepth)
        let rightInset = 18 + maxDepth * step
        let bottomInset: CGFloat = container.height >= 600
            ? 118 : 88
        let x = container.width - rightInset - width / 2
            + depth * step
        let y = container.height - bottomInset - height / 2
            - depth * step
        return CGPoint(x: x, y: y)
    }

    /// 扇面打开后的中心点（用户 2026-12-25「扇面
    /// 打开」，后纠正方向）：选择区留在右下原位
    /// 最大，其余集沿一条往右上弯的弧线展开——
    /// 越靠后越往上、越往右，贴着右边缘延伸，
    /// 配合逐张倾斜（见 rotationDegrees）像扇子
    /// 打开；第二张开始逐张递减，每张集名都露出来，选择区
    /// 下沿仍给「剧集」键和进度条留位。
    static func spreadCenter(slot: Int,
                             container: CGSize) -> CGPoint {
        let front = deckCenter(slot: selectionSlot,
                               container: container)
        let depth = CGFloat(depth(slot: slot))
        let topY = max(120, container.height * 0.18)
        let spacing = (front.y - topY)
            / CGFloat(visibleRadius * 2)
        // 弧线右偏：iPad 每深一层往右 12pt、
        // 手机横屏 7pt，向右上延伸；后面的卡更窄，
        // 加上倾斜外接框仍不出右屏边。
        let lean: CGFloat = container.height >= 600 ? 12 : 7
        let x = front.x + depth * lean
        let y = front.y - depth * spacing
        return CGPoint(x: x, y: y)
    }

    /// 倾斜：牌堆时是直的（整齐一摞）；扇面打开时
    /// 越靠后越往右倾（顺时针），每深一层多倾
    /// 5 度、最靠后倾 30 度，跟展开进度走，
    /// 滑一点倾一点，扇面朝右上打开。
    static func rotationDegrees(
        slot: Int, spreadProgress: CGFloat = 0) -> Double {
        let progress = min(max(spreadProgress, 0), 1)
        return Double(depth(slot: slot)) * 5
            * Double(progress)
    }

    /// 层级：最前面压住后面。卡本身不透，
    /// 不然后面的集名会透过前面的卡 ghost 出来；
    /// 后面的深浅靠卡面压暗分层（见选集卡）。
    static func opacity(slot: Int) -> Double {
        1
    }

    static func zIndex(slot: Int) -> Double {
        Double(10 + slot)
    }
}

/// 全屏右上角手机状态：系统状态栏全屏时隐藏，
/// 这里补一颗小小的时钟 + 电量，不挡画面。
enum PlayerDeviceStatusLogic {
    /// UIDevice.batteryLevel 是 0...1，未知时为 -1。
    static func batteryPercent(level: Float) -> Int? {
        guard level >= 0 else { return nil }
        return min(100, max(0, Int((level * 100).rounded())))
    }

    static func isLowBattery(percent: Int?) -> Bool {
        guard let percent else { return false }
        return percent <= 20
    }

    /// 电量百分比写在电池图标里面：填充过半时数字压在
    /// 填充上用黑字，没过半数字在暗底上用白字。
    static func batteryTextIsDark(percent: Int) -> Bool {
        percent >= 50
    }
}

#if os(iOS)
/// AirPlay / 投屏选择器（系统路由面板）。系统核可投画面，
/// VLC/强核至少能把声音送到 AirPlay 设备。
struct AirPlayRoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .white
        view.activeTintColor = UIColor.systemBlue
        view.prioritizesVideoDevices = true
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView,
                      context: Context) {}
}

/// 隐藏的系统音量设定器：控件行不放音量滑杆，
/// 左半屏竖滑时靠它把整机音量写进去（三核都生效，
/// 不像 player.volume 只管系统核）。本体 1×1 近乎
/// 全透明、不拦点按，系统音量 HUD 由它一并压住。
struct SystemVolumeSetter: UIViewRepresentable {
    @Binding var value: Double

    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: .zero)
        view.showsRouteButton = false
        view.alpha = 0.01
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: MPVolumeView,
                      context: Context) {
        // MPVolumeView 的滑杆是私有子视图，找出来写值。
        guard let slider = uiView.subviews
            .compactMap({ $0 as? UISlider }).first
        else { return }
        let target = Float(min(max(value, 0), 1))
        if abs(slider.value - target) > 0.001 {
            slider.value = target
            slider.sendActions(for: .valueChanged)
        }
    }
}

/// 全屏右上角小状态胶囊：手机时钟 + 电池图标（百分比
/// 写在图标里面）。跟控件一起显示/隐藏，不拦点按；
/// 充电绿色带小闪电，低电量变红提醒。
struct PlayerDeviceStatusView: View {
    @State private var now = Date()
    @State private var batteryLevel: Float = -1
    @State private var batteryState: UIDevice.BatteryState = .unknown

    private var percent: Int? {
        PlayerDeviceStatusLogic.batteryPercent(level: batteryLevel)
    }

    private var isCharging: Bool {
        batteryState == .charging || batteryState == .full
    }

    var body: some View {
        HStack(spacing: 6) {
            Text(now, format: .dateTime.hour().minute())
            if let percent {
                batteryIcon(percent: percent)
            }
        }
        .font(.system(size: 11, weight: .semibold))
        .monospacedDigit()
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .playerDropletCapsule()
        .shadow(color: .black.opacity(0.35), radius: 3)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .onAppear { refresh() }
        .onReceive(Timer.publish(every: 15, on: .main,
                                 in: .common).autoconnect()) { _ in
            refresh()
        }
        .onReceive(NotificationCenter.default.publisher(
            for: UIDevice.batteryLevelDidChangeNotification)) { _ in
            refresh()
        }
        .onReceive(NotificationCenter.default.publisher(
            for: UIDevice.batteryStateDidChangeNotification)) { _ in
            refresh()
        }
    }

    /// 电池图标：填充按电量走，百分比数字写在图标里面；
    /// 充电绿色带小闪电，低电量变红。
    private func batteryIcon(percent: Int) -> some View {
        let low = PlayerDeviceStatusLogic.isLowBattery(
            percent: percent) && !isCharging
        let fill: Color = low ? .red
            : (isCharging ? .green : .white)
        return HStack(spacing: 1) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 4,
                                 style: .continuous)
                    .fill(Color.black.opacity(0.35))
                RoundedRectangle(cornerRadius: 3,
                                 style: .continuous)
                    .fill(fill)
                    .frame(width: max(
                        3, 32 * CGFloat(percent) / 100))
                    .padding(1.5)
                Text("\(percent)")
                    .font(.system(size: 9, weight: .black))
                    .monospacedDigit()
                    .foregroundStyle(
                        PlayerDeviceStatusLogic
                            .batteryTextIsDark(percent: percent)
                            ? Color.black : Color.white)
                    .frame(width: 35, alignment: .center)
                if isCharging {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 7, weight: .black))
                        .foregroundStyle(.green)
                        .shadow(color: .black.opacity(0.6),
                                radius: 2)
                        .frame(width: 35, alignment: .trailing)
                        .offset(x: 3, y: -7)
                }
            }
            .frame(width: 35, height: 16)
            .overlay(
                RoundedRectangle(cornerRadius: 4,
                                 style: .continuous)
                    .strokeBorder(Color.white.opacity(0.65),
                                  lineWidth: 1))
            RoundedRectangle(cornerRadius: 1,
                             style: .continuous)
                .fill(Color.white.opacity(0.65))
                .frame(width: 2, height: 7)
        }
    }

    private var accessibilityText: String {
        let time = now.formatted(date: .omitted, time: .shortened)
        guard let percent else { return "时间 \(time)" }
        return "时间 \(time)，电量 \(percent)%"
            + (isCharging ? "，充电中" : "")
    }

    private func refresh() {
        now = Date()
        UIDevice.current.isBatteryMonitoringEnabled = true
        batteryLevel = UIDevice.current.batteryLevel
        batteryState = UIDevice.current.batteryState
    }
}
#endif

extension View {
    /// 播放控件水滴面：清透玻璃 + 一层极淡黑底保白图标
    /// 在亮画面上也读得出，绝不用实白底。
    func playerDroplet<S: InsettableShape>(in shape: S,
                                 selected: Bool = false) -> some View {
        self
            .background(
                (selected ? Color.blue.opacity(0.55)
                          : Color.black.opacity(0.16)),
                in: shape)
            .liquidGlass(in: shape, interactive: true,
                         strong: false, onDark: true)
            // 选中必须一眼看得出：蓝水滴 + 双层亮边
            // （外白内蓝）+ 柔光，未选只有清透玻璃。
            .overlay {
                if selected {
                    shape.strokeBorder(Color.white.opacity(0.95),
                                       lineWidth: 2)
                    shape.strokeBorder(Color.blue.opacity(0.9),
                                       lineWidth: 4)
                        .blur(radius: 3)
                }
            }
            .shadow(color: selected
                    ? Color.blue.opacity(0.65) : .clear,
                    radius: selected ? 12 : 0)
    }

    func playerDropletCircle(selected: Bool = false) -> some View {
        playerDroplet(in: Circle(), selected: selected)
    }

    func playerDropletCapsule(selected: Bool = false) -> some View {
        playerDroplet(in: Capsule(), selected: selected)
    }
}
