import SwiftUI
#if os(iOS)
import AVKit
import MediaPlayer
import UIKit
#endif

// MARK: - 播放控件（照参考视频重排）
//
// 用户 2026-12-25 发参考视频：「按键太乱了，照这个做」。
// 新排法（结构照视频、原创实现）：顶部返回+标题，右上
// 时钟电量/投屏/画中画/齿轮；画面中间 -10/大播放键/+10，
// 左边锁定、右边「跳过片头」；底部只留时间胶囊、信息
// 小牌、下一集+选集胶囊、倍速胶囊、回竖屏键，进度条
// 贴最底。字幕/音轨/分辨率/线路信息/画面/内核/收藏/
// 助手等全部收进齿轮打开的右侧「设置」面板（顶部方块
// 快捷键 + 下面列表行），不再一排 13 个圆形键挤底部。

/// 播放控件的一项。primary 直接露在圆形键一排，
/// menu 收进「…」，顺序即显示顺序。
enum PlayerProgressControl: String, CaseIterable, Identifiable {
    case previous
    case playPause
    case next
    case subtitles
    case speed
    case resolution
    case lineInfo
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
    /// 底部直接露的只有倍速胶囊（选集/下一集/回竖屏
    /// 是带字胶囊单独排，播放暂停在画面中间大键）。
    /// 其余全部收进齿轮「设置」面板，不再挤底部。
    static func primaryItems(hasPrevious: Bool, hasNext: Bool,
                             hasFavorite: Bool)
        -> [PlayerProgressControl] {
        [.speed]
    }

    /// 齿轮「设置」面板列表行顺序（照参考视频）：
    /// 片源与画质/字幕/音轨/弹幕走各自入口，画面/
    /// 内核/助手/收藏/锁定/全屏也在这里找得到，
    /// 一个功能都不丢。
    static func menuItems() -> [PlayerProgressControl] {
        [.resolution, .subtitles, .audioTrack, .aspect,
         .kernel, .lineInfo, .favorite, .assistant,
         .lock, .fullscreen]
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
        case .resolution: return "分辨率"
        case .lineInfo: return "线路信息"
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
        case .resolution: return "4k.tv"
        case .lineInfo: return "info.circle"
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

    /// 圆形键直径：横屏/iPad 一排 13 个正好放下用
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

/// 播放控件还原参数（2026-12-25 用户问效果图能否
/// 做得一样、要求提升还原）：数值直接按已确认的
/// 1180×820 iPad 横屏效果图量取——顶栏圆钮 52、
/// 中央播放键 90、两侧快进退 68、锁定 56、跳过
/// 片头 150×48、底部胶囊高 44、信息小牌高 30。
/// 顶栏/中央/底部/进度条共用这一套，效果图与
/// 代码同源，不再各画各的。手机横屏等比收一档，
/// 但点按区不小于 44。
struct PlayerControlsFidelityLayout: Equatable {
    let isLarge: Bool

    init(containerWidth: CGFloat) {
        isLarge = containerWidth >= 1000
    }

    var edgeInset: CGFloat { isLarge ? 28 : 16 }
    var topInset: CGFloat { isLarge ? 26 : 12 }
    var topButton: CGFloat { isLarge ? 52 : 44 }
    var topSpacing: CGFloat { isLarge ? 6 : 8 }
    var titleFontSize: CGFloat { isLarge ? 22 : 17 }
    var statusFontSize: CGFloat { isLarge ? 17 : 12 }
    var statusHeight: CGFloat { isLarge ? 40 : 28 }
    var statusMinWidth: CGFloat { isLarge ? 104 : 76 }
    var centerTopSpacer: CGFloat { isLarge ? 78 : 30 }
    var lockButton: CGFloat { isLarge ? 56 : 46 }
    var centerSideButton: CGFloat { isLarge ? 68 : 54 }
    var centerPlayButton: CGFloat { isLarge ? 90 : 70 }
    var centerSpacing: CGFloat { isLarge ? 59 : 32 }
    var centerSideIconSize: CGFloat { isLarge ? 30 : 24 }
    var centerPlayIconSize: CGFloat { isLarge ? 38 : 30 }
    var skipWidth: CGFloat { isLarge ? 150 : 118 }
    var skipHeight: CGFloat { isLarge ? 48 : 42 }
    var bottomCapsuleHeight: CGFloat { isLarge ? 44 : 40 }
    var bottomFontSize: CGFloat { isLarge ? 17 : 15 }
    var bottomSpacing: CGFloat { isLarge ? 10 : 8 }
    var chipHeight: CGFloat { isLarge ? 30 : 26 }
    var chipFontSize: CGFloat { isLarge ? 14 : 12 }
    var timeCapsuleMinWidth: CGFloat { isLarge ? 150 : 122 }
    var bottomInset: CGFloat { isLarge ? 48 : 14 }
    var progressHeight: CGFloat { isLarge ? 24 : 22 }
    var progressTrackHeight: CGFloat { 5 }
    var progressThumb: CGFloat { isLarge ? 22 : 20 }
    var fillOpacity: Double { 0.62 }
    var borderOpacity: Double { 0.32 }

    /// 中央三键总宽（单测与几何复算共用）。
    var centerRowWidth: CGFloat {
        centerSideButton * 2 + centerPlayButton
            + centerSpacing * 2
    }
}

/// 分辨率选择（用户 2026-12-25 要求控件里加
/// 分辨率选择键）：档位是「上限」，不是把低清
/// 源变高清。自适应流（HLS 多码率）三核都按
/// 上限选档：系统核 preferredMaximumResolution
/// + 码率上限，强核 hls-bitrate，VLC adaptive
/// 上限；单码率源只有一条流，选哪档都保持
/// 原画，菜单里明说当前真实分辨率，不假装
/// 能升档。选择记住，下次播放继续用。
enum PlaybackResolution: String, CaseIterable, Identifiable {
    case auto
    case p2160
    case p1440
    case p1080
    case p720
    case p480
    case p360

    static let storageKey = "playbackResolution"

    var id: String { rawValue }

    static func resolved(_ rawValue: String)
        -> PlaybackResolution {
        PlaybackResolution(rawValue: rawValue) ?? .auto
    }

    var label: String {
        switch self {
        case .auto: return "自动"
        case .p2160: return "4K"
        case .p1440: return "2K"
        case .p1080: return "1080P"
        case .p720: return "720P"
        case .p480: return "480P"
        case .p360: return "360P"
        }
    }

    /// 短边上限（竖屏片 1080×1920 也算 1080P，
    /// 与缓冲层清晰度同一认法）；自动为 0 不限。
    var shortSide: Int {
        switch self {
        case .auto: return 0
        case .p2160: return 2160
        case .p1440: return 1440
        case .p1080: return 1080
        case .p720: return 720
        case .p480: return 480
        case .p360: return 360
        }
    }

    /// 16:9 长边上限；自动为 0 不限。
    var longSide: Int {
        switch self {
        case .auto: return 0
        case .p2160: return 3840
        case .p1440: return 2560
        case .p1080: return 1920
        case .p720: return 1280
        case .p480: return 854
        case .p360: return 640
        }
    }

    /// 码率上限（bps）：和尺寸上限一起给，
    /// 自适应流两个条件都满足才选那一档，
    /// 免得同分辨率高码率档把网速吃满又卡。
    /// 自动为 0 不限。
    var peakBitRate: Double {
        switch self {
        case .auto: return 0
        case .p2160: return 25_000_000
        case .p1440: return 16_000_000
        case .p1080: return 10_000_000
        case .p720: return 5_000_000
        case .p480: return 2_000_000
        case .p360: return 1_000_000
        }
    }

    /// 系统核尺寸上限：按当前画面方向给，
    /// 竖屏片宽高互换，免得 1080P 上限把
    /// 1080×1920 的高边误杀降档。还没出
    /// 画面（尺寸未知）先按横屏给，尺寸就绪
    /// 后播放页会再应用一次。自动返回 .zero。
    func maximumResolution(videoWidth: Double,
                           videoHeight: Double) -> CGSize {
        guard shortSide > 0 else { return .zero }
        if videoHeight > videoWidth, videoWidth >= 16 {
            return CGSize(width: shortSide, height: longSide)
        }
        return CGSize(width: longSide, height: shortSide)
    }

    /// 生效码率上限：用户档位与卡顿自救降档
    /// 谁更低听谁的；任一为 0（不限）听另一个，
    /// 两个都不限才是 0。自救恢复时只撤自救
    /// 那份，用户选的档位不被冲掉。
    static func effectivePeakBitRate(userCap: Double,
                                     stallCap: Double) -> Double {
        switch (userCap > 0, stallCap > 0) {
        case (true, true): return min(userCap, stallCap)
        case (true, false): return userCap
        case (false, true): return stallCap
        case (false, false): return 0
        }
    }

    /// 强核 hls-bitrate 选项值：自动取最高档，
    /// 选了档位按码率上限选 HLS 变体。
    var mpvHLSBitrate: String {
        peakBitRate > 0 ? String(Int(peakBitRate)) : "max"
    }
}

/// 线路信息一行（用户 2026-12-25 要求）：
/// 控件里点开一眼看清现在播的是哪条线。
struct PlaybackLineInfoRow: Equatable, Identifiable {
    var label: String
    var value: String
    var icon: String
    var id: String { label }
}

/// 线路信息组装（纯逻辑，单测覆盖）：有什么
/// 显示什么，拿不到的不编造；服务器只露域名，
/// 不露完整地址（里面可能带令牌参数）。
enum PlaybackLineInfoLogic {
    static func rows(siteName: String?,
                     lineName: String?,
                     lineIndex: Int?,
                     lineCount: Int,
                     episodeTitle: String?,
                     isLive: Bool,
                     host: String?,
                     selectedResolution: PlaybackResolution,
                     currentClarity: String?,
                     kernelBadge: String,
                     speedLine: String?,
                     stateText: String)
        -> [PlaybackLineInfoRow] {
        var rows: [PlaybackLineInfoRow] = []
        let cleanLine = lineName?
            .trimmingCharacters(in: .whitespaces)
        if let cleanLine, !cleanLine.isEmpty {
            var value = cleanLine
            if let lineIndex, lineCount > 1 {
                value += "（第 \(lineIndex + 1)/\(lineCount) 条）"
            }
            rows.append(.init(label: "线路", value: value,
                              icon: "point.3.connected.trianglepath.dotted"))
        } else {
            rows.append(.init(
                label: "线路",
                value: isLive ? "直播线路" : "当前线路",
                icon: "point.3.connected.trianglepath.dotted"))
        }
        if let siteName,
           !siteName.trimmingCharacters(
               in: .whitespaces).isEmpty {
            rows.append(.init(label: "片源", value: siteName,
                              icon: "server.rack"))
        }
        if let episodeTitle,
           !episodeTitle.trimmingCharacters(
               in: .whitespaces).isEmpty {
            rows.append(.init(
                label: isLive ? "频道" : "集数",
                value: episodeTitle,
                icon: "rectangle.stack"))
        }
        if let host, !host.isEmpty {
            rows.append(.init(label: "服务器", value: host,
                              icon: "globe"))
        }
        rows.append(.init(
            label: "分辨率",
            value: currentClarity
                ?? "加载中（已选 \(selectedResolution.label)）",
            icon: "4k.tv"))
        if currentClarity != nil,
           selectedResolution != .auto {
            rows.append(.init(
                label: "已选档位",
                value: selectedResolution.label,
                icon: "slider.horizontal.3"))
        }
        rows.append(.init(label: "内核", value: kernelBadge,
                          icon: "cpu"))
        if let speedLine, !speedLine.isEmpty {
            rows.append(.init(label: "网速", value: speedLine,
                              icon: "speedometer"))
        }
        rows.append(.init(label: "状态", value: stateText,
                          icon: "play.circle"))
        return rows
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
    var layout = PlayerControlsFidelityLayout(
        containerWidth: 0)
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
        .font(.system(size: layout.statusFontSize,
                      weight: .semibold))
        .monospacedDigit()
        .foregroundStyle(.white)
        .padding(.horizontal, layout.isLarge ? 14 : 8)
        .frame(minWidth: layout.statusMinWidth,
               minHeight: layout.statusHeight)
        .background(
            Color.black.opacity(layout.fillOpacity),
            in: Capsule())
        .overlay(Capsule().strokeBorder(
            Color.white.opacity(layout.borderOpacity),
            lineWidth: 1))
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
        let batteryWidth: CGFloat = layout.isLarge ? 44 : 35
        let batteryHeight: CGFloat = layout.isLarge ? 20 : 16
        return HStack(spacing: 1) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 4,
                                 style: .continuous)
                    .fill(Color.black.opacity(0.35))
                RoundedRectangle(cornerRadius: 3,
                                 style: .continuous)
                    .fill(fill)
                    .frame(width: max(
                        3, (batteryWidth - 3) * CGFloat(percent) / 100))
                    .padding(1.5)
                Text("\(percent)")
                    .font(.system(size: layout.isLarge ? 11 : 9,
                                  weight: .black))
                    .monospacedDigit()
                    .foregroundStyle(
                        PlayerDeviceStatusLogic
                            .batteryTextIsDark(percent: percent)
                            ? Color.black : Color.white)
                    .frame(width: batteryWidth, alignment: .center)
                if isCharging {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 7, weight: .black))
                        .foregroundStyle(.green)
                        .shadow(color: .black.opacity(0.6),
                                radius: 2)
                        .frame(width: batteryWidth, alignment: .trailing)
                        .offset(x: 3, y: -7)
                }
            }
            .frame(width: batteryWidth,
                   height: batteryHeight)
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
