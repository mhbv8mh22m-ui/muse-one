import AVFoundation
import Foundation

// MARK: - 播放内核（AV-only 试用）
//
// 2026-12-26 真机多轮仍卡死，用户定：先只留 AVPlayer，
// VLC / 强核 mpv 暂时不用。试用期选核、失败自救、设置与
// 播放面板都只认 AV；project.yml 也不再链接 VLCKit /
// MPVKit，包里不带两个外核。外核源码保留作恢复入口，
// 恢复时把 externalKernelsEnabled 改回 true、project.yml
// 加回两个包依赖，并恢复设置/面板选项。失败处理改自动
// 换线、断线重连、卡顿降档，不再换核。
enum PlaybackKernelAvailability {
    static let externalKernelsEnabled = false
    static var avOnlyTrial: Bool { !externalKernelsEnabled }
}

// MARK: - 锁死线路（试用）
//
// 2026-12-26 真机仍卡，用户定：锁死这一条线路不切换，
// 先隔离卡死是不是自动换线来回折腾造成的。锁死期
// 点播起播/解析失败不自动换线、直播卡顿/失败不自动
// 换源，也不再后台预解析下一条线抢带宽；失败只在
// 同一条线重连重试，收尾明说手动换线。用户亲手选集/
// 选线/换台永远可用，锁的只是自动切换。恢复自动换线
// 把 locked 改回 false 即可，各入口判定都走这里。
enum PlaybackLineLock {
    static let locked = true
    static var allowsAutoSwitch: Bool { !locked }
}

// MARK: 内核注册表（第三核插槽）

struct PlaybackKernelDescriptor: Equatable, Identifiable {
    var id: String            // auto 之外的手动值：av / vlc / strong
    var name: String
    var isAvailable: Bool
    var summary: String
    var strengths: [String]
}

enum PlaybackKernelRegistry {
    /// AV-only 试用：注册表也只露 AVPlayer，不给用户
    /// 一个点了没用的外核入口。
    static let all: [PlaybackKernelDescriptor] = [
        .init(id: "av", name: "AVPlayer", isAvailable: true,
              summary: "只用 AVPlayer，HLS / MP4 / MOV",
              strengths: ["画中画", "AirPlay", "自适应清晰度", "HDR"]),
    ]

    static func descriptor(id: String) -> PlaybackKernelDescriptor? {
        all.first { $0.id == id }
    }

    static let strongKernelNote =
        "试用只留 AVPlayer，线路已锁死不自动切换；"
        + "MKV / RTSP 等格式请手动换 HLS / MP4 线路。"
}

// MARK: 格式覆盖说明

struct FormatCoverage: Equatable, Identifiable {
    var format: String
    var system: Bool
    var vlc: Bool
    var strong: Bool = true
    var note: String
    var id: String { format }
}

enum FormatCoverageTable {
    static let rows: [FormatCoverage] = [
        .init(format: "HLS (.m3u8)", system: true, vlc: false,
              strong: false, note: "AVPlayer 延迟低、画中画"),
        .init(format: "MP4 / MOV / M4V", system: true, vlc: false,
              strong: false, note: "AVPlayer 主场，画中画/AirPlay"),
        .init(format: "MKV", system: false, vlc: false,
              strong: false, note: "AV 播不了，换 HLS / MP4 线路"),
        .init(format: "AVI / FLV / WMV / RMVB", system: false,
              vlc: false, strong: false,
              note: "AV 播不了，换 HLS / MP4 线路"),
        .init(format: "WebM / OGV / ASF / ISO", system: false,
              vlc: false, strong: false,
              note: "AV 播不了，换 HLS / MP4 线路"),
        .init(format: "TS / M2TS 直播流", system: false,
              vlc: false, strong: false,
              note: "裸 TS 流 AV 播不了，换 HLS 线路"),
        .init(format: "RTSP / RTMP / UDP", system: false,
              vlc: false, strong: false,
              note: "AV 不支持，换 HLS 线路"),
        .init(format: "无扩展名直链", system: true, vlc: false,
              strong: false, note: "AVPlayer 试播，线路锁死不自动切换"),
    ]

    static var summaryText: String {
        rows.map { row in
            let who = row.system ? "AVPlayer" : "暂不支持"
            return "\(row.format)：\(who)（\(row.note)）"
        }.joined(separator: "\n")
    }
}

// MARK: 默认内核（AVPlayer 先播）

/// 默认内核改 AVPlayer（2026-12-25 真机要求）：新装直接
/// 默认 AV；旧设备存的是「自动」时一次性迁到 AV。后来
/// 真机点播/找片源都卡在手动 VLC（缓冲 0% 已加载
/// 5.1MB 不出画面），再一次性把旧手动 VLC 拉回 AV；
/// AV-only 试用期旧存档一律按 AV 处理（选核层忽略
/// 旧手动值，不覆盖存档，恢复外核时原选择还在）。
enum PlaybackKernelDefault {
    static let key = "playbackKernel"
    static let migrationKey = "playbackKernelDefaultAVMigrated"
    static let vlcResetKey = "playbackKernelVLCResetToAV"
    /// 第二次拉回：1531 真机仍走 VLC——第一次迁移
    /// 时本机不是 VLC 就把标记写死，之后 iCloud 把
    /// 另一台的旧 VLC 盖回来再也不迁。内核已改每台
    /// 设备各存各的（见 CloudSync），再拉回一次。
    static let vlcResetKeyV2 = "playbackKernelVLCResetToAV2"
    static let defaultValue = "av"

    @discardableResult
    static func applyMigration(
        defaults: UserDefaults = .standard) -> Bool {
        var changed = false
        if !defaults.bool(forKey: migrationKey) {
            let stored = defaults.string(forKey: key)
            if stored == nil || stored == "auto" {
                defaults.set(defaultValue, forKey: key)
            }
            defaults.set(true, forKey: migrationKey)
            changed = true
        }
        if !defaults.bool(forKey: vlcResetKey) {
            if defaults.string(forKey: key) == "vlc" {
                defaults.set(defaultValue, forKey: key)
            }
            defaults.set(true, forKey: vlcResetKey)
            changed = true
        }
        if !defaults.bool(forKey: vlcResetKeyV2) {
            if defaults.string(forKey: key) == "vlc" {
                defaults.set(defaultValue, forKey: key)
            }
            defaults.set(true, forKey: vlcResetKeyV2)
            changed = true
        }
        return changed
    }

    /// AV-only 试用：不允许自动换核，失败改自动换线。
    static func allowsAutoSwitch(preference: String) -> Bool {
        PlaybackKernelAvailability.externalKernelsEnabled
            && (preference == "auto" || preference == defaultValue)
    }
}

// MARK: 起播地址清洗 / 默认请求头 / 自动换线

/// 起播地址清洗：源返回的直链常带空格、中文、引号，
/// URL(string:) 直接失败时旧写法 start() 静默返回，
/// 界面无限缓冲看着卡死。清洗后三核共用同一地址。
enum PlaybackURLNormalizer {
    static func normalized(_ raw: String) -> String {
        var text = raw.trimmingCharacters(
            in: .whitespacesAndNewlines)
        while text.count >= 2,
              (text.hasPrefix("\"") && text.hasSuffix("\""))
                || (text.hasPrefix("'") && text.hasSuffix("'")) {
            text = String(text.dropFirst().dropLast())
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if URL(string: text) != nil,
           !text.contains(" ") {
            return text
        }
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~:/?#[]@!$&'()*+,;=%")
        return text.addingPercentEncoding(
            withAllowedCharacters: allowed) ?? text
    }

    static func url(from raw: String) -> URL? {
        URL(string: normalized(raw))
    }
}

/// 默认请求头：CMS 直链不带头时 AVPlayer 用
/// AppleCoreMedia 身份、VLC 用 VLC 身份，部分 CDN
/// 防盗链直接 403/限速，别的播放器都带浏览器 UA。
/// 插件给了 UA 就尊重插件的，只补缺的那一个。
enum PlaybackHeaders {
    static let defaultUserAgent =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) "
        + "AppleWebKit/605.1.15"
    static func withDefaultUserAgent(
        _ headers: [String: String]) -> [String: String] {
        if headers.keys.contains(where: {
            $0.lowercased() == "user-agent"
        }) { return headers }
        var result = headers
        result["User-Agent"] = defaultUserAgent
        return result
    }

    /// VLC 的 Referer 选项拼写是 http-referrer，
    /// 写 http-referer 会被忽略，防盗链源等于没带头。
    static func vlcOptionName(forHeader key: String) -> String {
        switch key.lowercased() {
        case "referer", "referrer": return "http-referrer"
        case "user-agent": return "http-user-agent"
        default: return "http-\(key.lowercased())"
        }
    }
}

/// 起播自动换线：锁死线路试用期一律不换（见
/// PlaybackLineLock），失败入口给同线一次快重试，
/// 再收尾提示手动换线。解锁后恢复旧判定：AV-only
/// 没有第二核可换，每条线不出画面就换同集下一条。
enum StartupLineFallback {
    static let maxLines = 4
    static func shouldSwitchLine(
        hasStartedPlayback: Bool,
        triedKernelCount: Int,
        lineAttempt: Int = 0) -> Bool {
        PlaybackLineLock.allowsAutoSwitch
            && !hasStartedPlayback
    }
}

/// 解析播放地址总截止：插件 play() 本地 JS 给 30 秒、
/// 网关给 90 秒、嗅探再给 20 秒，串起来最坏等两分
/// 多钟骨架屏，看着就是卡死（1541 真机仍卡）。
/// 整段解析封顶 25 秒，到点判这条线解析失败、
/// 自动换同集另一条线，不让用户干等一条挂死的解析。
enum ResolveDeadline {
    static let seconds: Double = 25
    static func shouldSwitchLineOnFailure(
        triedLineCount: Int) -> Bool {
        PlaybackLineLock.allowsAutoSwitch
            && triedLineCount < StartupLineFallback.maxLines
    }
}

/// 真出画判定：续播 seek 到 13:44 后，周期回调立刻
/// 报 13:44、画面尺寸也可能先就绪，旧逻辑凭
/// 「位置 > 0.2」就标已出画——首帧看门狗被关掉、
/// 自动换线也不走，只剩 15 秒缓冲超时慢慢轮，
/// 看着一直卡死。必须真往前播过起播锚点才算。
enum PlaybackStartedLogic {
    static func isRealStart(position: Double,
                            anchorSeconds: Double) -> Bool {
        position.isFinite
            && position > anchorSeconds + 0.5
    }
}

// MARK: 失败自动换核 / 断线重连

enum PlaybackFailureKind: Equatable {
    case network        // 断线/超时/加载失败：先重连
    case unsupported    // 格式/编码不支持：直接换核
    case unknown
}

/// 失败分类：旧版系统核失败一律当网络错误，格式/编码
/// 不支持也要同核重连三轮才换核，起播白等十几秒。
/// 现在认 AVError 的格式/解码类错误码，立刻换核；
/// NSURLError 认网络，其余未知交给首帧策略判定。
enum PlaybackFailureClassifier {
    static func kind(avErrorCode: AVError.Code?) -> PlaybackFailureKind {
        guard let avErrorCode else { return .unknown }
        switch avErrorCode {
        case .fileFormatNotRecognized, .fileFailedToParse,
             .decodeFailed, .decoderNotFound:
            return .unsupported
        default:
            return .unknown
        }
    }

    static func kind(error: Error?) -> PlaybackFailureKind {
        guard let error else { return .unknown }
        if let avError = error as? AVError {
            return kind(avErrorCode: avError.code)
        }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            return .network
        }
        if nsError.domain == AVError.errorDomain {
            return kind(avErrorCode: AVError.Code(
                rawValue: nsError.code))
        }
        return .unknown
    }
}

/// seek 容差：精确到帧的 seek 要等关键帧+解码，
/// 快进/拖动/续播都明显慢一截。点播给容差对齐
/// 关键帧先出画；直播不容差，免得跳出直播边缘。
enum PlaybackSeekLogic {
    static func toleranceSeconds(isLive: Bool,
                                 isScrub: Bool = false) -> Double {
        if isLive { return 0 }
        return isScrub ? 2 : 1
    }
}

/// 缓冲状态写入判定：状态没变就不写 @State，
/// 免得看门狗每 0.25 秒触发整页 SwiftUI 重绘
/// 和无谓动画，播放时界面自己抢主线程。
enum PlaybackBufferingWriteLogic {
    static func shouldWrite(currentBuffering: Bool,
                            nextBuffering: Bool,
                            markStarted: Bool,
                            hasStartedPlayback: Bool) -> Bool {
        currentBuffering != nextBuffering
            || (markStarted && !hasStartedPlayback)
    }
}

/// 地址/请求头变化判定：同一播放页换源、换线时
/// SwiftUI 身份不变，只改 urlString；旧写法只清自救
/// 状态、不重启系统核，旧流还占着播放器，新地址
/// 永远不起播，看着就是卡死。变了就必须拆旧起新。
enum PlaybackRestartLogic {
    static func shouldRestart(oldURL: String, newURL: String,
                              oldHeaders: [String: String],
                              newHeaders: [String: String]) -> Bool {
        oldURL != newURL || oldHeaders != newHeaders
    }
}

enum KernelRecoveryAction: Equatable {
    case reconnect(delaySeconds: Double, message: String)
    case switchKernel(to: PlaybackKernelChoice, message: String)
    case giveUp(message: String)
}

enum ReconnectPolicy {
    /// 退避：0.5 → 2 → 4 → 8 → 15 秒封顶；
    /// 第一次多是瞬时抖动，快重试少等；直播多试几次。
    static func delay(attempt: Int) -> Double {
        let steps = [0.5, 2.0, 4.0, 8.0, 15.0]
        return steps[min(max(0, attempt), steps.count - 1)]
    }

    static func maxAttempts(isLive: Bool) -> Int { isLive ? 5 : 3 }
}

/// 播放看门狗：有些线路不会报错、也不会发卡顿通知，
/// 只是首帧一直不来或播到一半进度冻住。没有这层，
/// 界面会无限停在「正在缓冲…」。阈值留足慢网起播时间，
/// 超时后交给统一失败入口重连/换核，不让用户干等。
enum PlaybackWatchdog {
    /// 还没出过画面：8 秒不出首帧判超时换核。旧版点播
    /// 12 秒一核、三核轮完近 40 秒黑屏，真机看着就是
    /// 卡死（2026-12-25：VLC 网速 9KB/s、缓冲 0%）。
    static func initialTimeout(isLive: Bool) -> Double {
        8
    }

    /// 出过画面后持续缓冲 15 秒判超时。
    static let stallTimeout: Double = 15

    /// 进度冻结 10 秒判卡死：画面定格、没报缓冲时
    /// 等满 15 秒太像真卡死（2026-12-25 真机反馈），
    /// 10 秒无真实推进就重连/换核。
    static let frozenTimeout: Double = 10

    /// 真实推进：只认超过历史最高点。外核冻住时会
    /// 在同一位置附近来回抖报（18.0↔18.4），旧逻辑
    /// 用绝对差判推进，抖一下就刷新冻结计时，
    /// 看门狗永远等不到超时、画面无限卡死。
    static func isRealAdvance(position: Double,
                              highWaterMark: Double) -> Bool {
        position > highWaterMark + 0.2
    }

    /// 重连计数清零要等真顺播一段：重连后只前进
    /// 一两秒又冻住就清零，会无限同核重连、永远
    /// 轮不到换核。顺播过恢复点 20 秒才算真恢复。
    static func shouldClearRecovery(
        position: Double, recoveryPosition: Double) -> Bool {
        recoveryPosition <= 0
            || position >= recoveryPosition + 20
    }

    static func bufferingTimedOut(elapsed: Double,
                                  hasStartedPlayback: Bool,
                                  isLive: Bool) -> Bool {
        let limit = hasStartedPlayback
            ? stallTimeout
            : initialTimeout(isLive: isLive)
        return elapsed >= limit
    }

    /// 进度冻结判定：用户暂停/拖进度/接近片尾都不算卡死。
    static func progressFrozen(secondsSinceAdvance: Double,
                               hasStartedPlayback: Bool,
                               userPaused: Bool,
                               isScrubbing: Bool,
                               position: Double,
                               duration: Double,
                               isLive: Bool) -> Bool {
        guard hasStartedPlayback, !userPaused, !isScrubbing,
              secondsSinceAdvance >= frozenTimeout else {
            return false
        }
        if isLive || duration <= 0 { return true }
        return position < duration - 3
    }

    /// 自救放弃（重连/换核都试完）后进入终态：
    /// 看门狗不再反复触发，缓冲层也不许被内核回调
    /// 重新点亮——否则界面会无限停在「网络有点慢，
    /// 正在继续连接…」，看着像卡死，其实早已放弃。
    /// 终态只由用户动作解除（点播放重试/换集/换核）。
    static func shouldAct(failureHandled: Bool,
                          recoveryExhausted: Bool,
                          userPaused: Bool) -> Bool {
        !failureHandled && !recoveryExhausted && !userPaused
    }

    static func bufferingOverlayAllowed(
        recoveryExhausted: Bool) -> Bool {
        !recoveryExhausted
    }

    /// 还没出过画面时的硬超时：不看 isBuffering。
    /// 外核会在首帧前误报「不缓冲」（VLC 进度标度、
    /// mpv paused-for-cache 初值），旧逻辑只在
    /// isBuffering 时查首帧超时、只在出过画面后查
    /// 进度冻结，两头落空就永久黑屏（2026-12-25
    /// 真机：无缓冲层、无进度条、点播放也没反应）。
    /// 播到一半冻住先原地自救，不拆播放器重连：
    /// 真机 2026-12-25 网速 1.9MB/s 还卡——旧逻辑
    /// 一冻住就 teardown 重建、已缓冲全丢、从原
    /// 位置重下分片，网速冲得很高画面就是不动，
    /// 横幅还写「网络断了一下」。原地降码率 +
    /// 等够缓冲 + 退 2 秒续播先试，还不行下一轮
    /// 才重连、再不行换核。只限系统核点播首轮；
    /// 外核重启本来就是重建，直播走换线。
    static func shouldRecoverInPlace(
        hasStartedPlayback: Bool, isLive: Bool,
        recoveryAttempt: Int,
        isExternalKernel: Bool) -> Bool {
        hasStartedPlayback && !isLive
            && recoveryAttempt == 0 && !isExternalKernel
    }

    /// 原地自救降到的码率上限（bps）：1080P 自适应
    /// 流降到约 720P 档保流畅，顺了 90 秒恢复；
    /// 单码率源只有一条流，降档不生效但也不伤害。
    static let inPlaceBitrateCap: Double = 2_500_000
    /// 原地自救退回秒数：退到已缓冲段重新起播，
    /// 绕开卡住的那一小片分片。
    static let inPlaceSeekBackSeconds: Double = 2

    /// 首帧超时按下载实况伸缩：几乎没数据（<20KB/s）
    /// 5 秒就换核/换线，不干等满 8 秒；数据在走
    /// （>250KB/s）说明线在送、只是首帧/解码慢，
    /// 给到 10 秒（旧版 14 秒×两核×四线最坏等
    /// 近两分钟，1541 真机看着一直卡死，封顶收紧）。
    /// 已下载 2MB 还不出画多半是格式/解码问题，
    /// 不再按高网速续命，8 秒就换。网速是整机
    /// 网卡口径，海报/预告在下也会把数字顶高，
    /// 更不能只凭它无限续命。没测到网速按旧 8 秒。
    static func noFrameTimeout(
        isLive: Bool,
        speedBytesPerSecond: Double?,
        loadedBytes: Double? = nil) -> Double {
        if let loadedBytes, loadedBytes >= 2_000_000 {
            return 8
        }
        guard let speed = speedBytesPerSecond,
              speed.isFinite, speed >= 0 else {
            return initialTimeout(isLive: isLive)
        }
        if speed < 20_000 { return 5 }
        if speed > 250_000 { return 10 }
        return initialTimeout(isLive: isLive)
    }

    static func noFrameTimedOut(secondsSinceAdvance: Double,
                                hasStartedPlayback: Bool,
                                isLive: Bool,
                                speedBytesPerSecond: Double? = nil,
                                loadedBytes: Double? = nil)
        -> Bool {
        !hasStartedPlayback
            && secondsSinceAdvance >= noFrameTimeout(
                isLive: isLive,
                speedBytesPerSecond: speedBytesPerSecond,
                loadedBytes: loadedBytes)
    }
}

/// 点播放键恢复时要不要真重启当前核：自救终态必重启；
/// 进度已冻住几秒（没出画面或播到一半定格都算），
/// 只发 resume 给一个冻住的播放器等于没救，必须
/// 重建/restartToken 并从当前进度续播；刚进来还在
/// 正常缓冲、进度刚推进过时不重启，免越点越慢。
/// 用户正常暂停期间冻结计时被顺延，不会误重启。
enum PlaybackResumeLogic {
    static func shouldRestart(hasStartedPlayback: Bool,
                              recoveryExhausted: Bool,
                              secondsSinceAdvance: Double) -> Bool {
        if recoveryExhausted { return true }
        return secondsSinceAdvance >= 4
    }

    /// 缓冲/没出画面时点中心键算重试，不算暂停：旧逻辑
    /// 图标露暂停键，他一点就变成用户暂停，看门狗被
    /// userPaused 关掉、永远不自救，真卡死。
    static func tapIsRetry(hasStartedPlayback: Bool,
                           isBuffering: Bool,
                           recoveryExhausted: Bool) -> Bool {
        !hasStartedPlayback || isBuffering || recoveryExhausted
    }
}

enum KernelFallbackPlanner {
    /// 失败后的下一步（纯逻辑，可单测）：
    /// - 格式不支持：能换核就立刻换（另一核也播不了则放弃并说明）
    /// - 网络/未知：先同核退避重连；重连用尽且自动模式可换核时换核；
    ///   手动指定内核时不擅自换，放弃并提示手动换。
    /// attempt 从 0 起（第几次失败处理）。
    /// 换核链：系统核 → VLC 核 → 强核 mpv，逐级兜底；
    /// 已试过的核不再回头，避免三核之间无限循环。
    static func nextKernel(current: PlaybackKernelChoice,
                           tried: Set<PlaybackKernelChoice>)
        -> PlaybackKernelChoice? {
        // AV-only 试用：没有下一核。
        guard PlaybackKernelAvailability.externalKernelsEnabled
        else { return nil }
        let ordered: [PlaybackKernelChoice]
        // 三级换核链：系统 → VLC → 强核，逐级兜底不回头。
        switch current {
        case .system: ordered = [.vlc, .strong]
        case .vlc: ordered = [.strong, .system]
        case .strong: ordered = [.vlc, .system]
        }
        return ordered.first { !tried.contains($0) }
    }

    /// 首帧超时救回哪一核：手动 VLC/强核播 HLS/MP4 等
    /// 系统核主场格式却不出画面时，直接救回 AV，不再
    /// 同核重连干等（2026-12-25 真机：找片源与点播
    /// 都卡在 VLC 缓冲 0%）。MKV 等 AV 播不了的格式
    /// 仍尊重手动核；默认 AV/自动照常逐级换核，
    /// 已试过的核不回头。
    /// 系统核能不能播这个地址：扩展名不是 VLC 专属、
    /// 文件名没明说 VP9/AV1、不是直播协议。少查
    /// 后两样时，救回 AV 的 override 会被选核逻辑
    /// 映射回 VLC（同核），换核回调不触发、
    /// failureHandled 一直挂着，看门狗被永久堵死。
    static func systemCanPlay(urlString: String) -> Bool {
        let ext = SmartKernel.pathExtension(of: urlString)
        let lower = urlString.lowercased()
        return !SmartKernel.vlcExtensions.contains(ext)
            && !SmartKernel.hasUnsupportedSystemCodecHint(
                urlString)
            && !lower.hasPrefix("rtmp")
            && !lower.hasPrefix("rtsp")
            && !lower.hasPrefix("udp")
            && !lower.hasPrefix("rtp")
    }

    static func noFrameRescueKernel(
        current: PlaybackKernelChoice,
        preference: String,
        urlString: String,
        tried: Set<PlaybackKernelChoice>)
        -> PlaybackKernelChoice? {
        guard PlaybackKernelAvailability.externalKernelsEnabled
        else { return nil }
        // 只要不是 AV 明确播不了的格式（含无扩展名、
        // 未知扩展名直链）就先救回 AV 试：旧判定只认
        // 空/系统格式，域名后缀被误认成格式时救不回。
        if current != .system,
           !tried.contains(.system),
           systemCanPlay(urlString: urlString) {
            return .system
        }
        guard PlaybackKernelDefault.allowsAutoSwitch(
            preference: preference) else { return nil }
        return nextKernel(
            current: current,
            tried: tried.union([current]))
    }

    static func nextAction(current: PlaybackKernelChoice,
                           preference: String,
                           failure: PlaybackFailureKind,
                           attempt: Int,
                           isLive: Bool,
                           otherKernelCanPlay: Bool,
                           tried: Set<PlaybackKernelChoice> = [],
                           hasStartedPlayback: Bool = true)
        -> KernelRecoveryAction {
        // AV-only 试用：格式不支持直接收尾，播放页据此
        // 自动换线；没出画面且没线路可换时同线快重试
        // 一次，再失败收尾，不三轮退避装卡死。已出画面
        // 中途失败照常退避重连接着进度。
        if PlaybackKernelAvailability.avOnlyTrial {
            if failure == .unsupported {
                return .giveUp(
                    message: "这个格式 AVPlayer 播不了 · 换一条 HLS / MP4 线路")
            }
            if !hasStartedPlayback, !isLive {
                if attempt < 1 {
                    return .reconnect(
                        delaySeconds: ReconnectPolicy.delay(attempt: 0),
                        message: "有点卡 · 正在重新连接…")
                }
                return .giveUp(
                    message: "这条线不出画面 · 线路已锁死，手动换线试试")
            }
            if attempt < ReconnectPolicy.maxAttempts(isLive: isLive) {
                return .reconnect(
                    delaySeconds: ReconnectPolicy.delay(attempt: attempt),
                    message: isLive
                        ? "直播有点卡 · 正在重新连接…"
                        : "有点卡 · 正在重新连接，接着刚才的进度…")
            }
            return .giveUp(
                message: isLive
                    ? "这条直播线连不上 · 换个频道试试"
                    : "这条线连不上 · 回选集换一条线路")
        }
        let other = nextKernel(current: current,
                               tried: tried.union([current]))
            ?? current
        let canSwitch = otherKernelCanPlay && other != current
        // AV 是默认先播、不是锁死，播不了照样自动换核；
        // 只有手动 VLC/强核才不擅自换。
        let manual = preference == "vlc"
            || preference == "strong"
        if failure == .unsupported {
            if canSwitch && !manual {
                return .switchKernel(
                    to: other,
                    message: "这个格式\(current.rawValue)播不了 · 已换\(other.rawValue)接着播")
            }
            if canSwitch && manual {
                return .giveUp(
                    message: "手动选的\(current.rawValue)播不了 · 点左上角换\(other.rawValue)")
            }
            return .giveUp(
                message: "这个格式都播不了 · 换一条线路试试")
        }
        // 还没出过画面就失败：同核重连同一条挂死线路
        // 最浪费时间（真机：重连横幅挂着、缓冲 0% 不动）。
        // 默认 AV/自动模式第一次失败就立刻换下一核；
        // 手动核只同核重试一次，再失败就收尾提示，
        // 不三轮退避干等。直播先走换线逻辑，这里不抢。
        if !hasStartedPlayback, !isLive {
            if canSwitch, !manual {
                return .switchKernel(
                    to: other,
                    message: "这条线不出画面 · 已换\(other.rawValue)试试")
            }
            if manual, attempt >= 1 {
                return .giveUp(
                    message: "手动选的\(current.rawValue)不出画面 · 换线路或换个核")
            }
        }
        if attempt < ReconnectPolicy.maxAttempts(isLive: isLive) {
            let delay = ReconnectPolicy.delay(attempt: attempt)
            return .reconnect(
                delaySeconds: delay,
                message: isLive
                    ? "直播有点卡 · 正在重新连接…"
                    : "有点卡 · 正在重新连接，接着刚才的进度…")
        }
        if canSwitch && !manual {
            return .switchKernel(
                to: other,
                message: "重连没通 · 已换\(other.rawValue)试试")
        }
        return .giveUp(
            message: isLive
                ? "这条直播线连不上 · 换个频道试试"
                : "这条线连不上 · 回选集换一条线路")
    }

    /// 另一核能不能播这个地址（换核前先问，避免换过去也播不了）。
    /// 下一站要按已试过的核算：旧版不带 tried，强核
    /// 失败时以为下一站是 VLC（其实 VLC 已试过、
    /// 真下一站是系统核），MKV 也判能换，换过去
    /// override 被映射回 VLC 同核打转。
    static func otherKernelCanPlay(
        urlString: String,
        current: PlaybackKernelChoice,
        tried: Set<PlaybackKernelChoice> = []) -> Bool {
        guard PlaybackKernelAvailability.externalKernelsEnabled
        else { return false }
        let next = nextKernel(
            current: current, tried: tried.union([current]))
        guard let next else { return false }
        // 换核链下一站是 VLC/强核时覆盖面广，基本都值得一试；
        // 只有绕回系统核时才挑主场格式（其余它也播不了）。
        if next == .system {
            return systemCanPlay(urlString: urlString)
        }
        return true
    }
}

// MARK: 卡顿分级自救（降码率 → 换线/换核 → 恢复）

enum StallEscalation {
    /// 码率上限阶梯（bps）：卡一次降一档，0 = 不限。
    static let bitrateCaps: [Double] = [4_000_000, 2_500_000, 1_200_000]

    struct Plan: Equatable {
        var level: Int          // 0 无 / 1 降码率 / 2 建议换线换核
        var bitrateCap: Double  // 0 不限
        var message: String?
    }

    /// 60 秒窗口内卡顿次数 → 计划。2 次降一档，4 次降到底，
    /// 6 次建议换线/换核（界面给一键换核按钮，不擅自打断）。
    static func plan(stallTimes: [Date], isLive: Bool,
                     now: Date = Date()) -> Plan {
        let recent = stallTimes.filter {
            now.timeIntervalSince($0) <= 60
        }.count
        switch recent {
        case ..<2:
            return Plan(level: 0, bitrateCap: 0, message: nil)
        case 2...3:
            return Plan(level: 1, bitrateCap: bitrateCaps[1],
                        message: "网络有点慢 · 已自动降一档接着播")
        case 4...5:
            return Plan(level: 1, bitrateCap: bitrateCaps[2],
                        message: "还是有点慢 · 再降一档接着播")
        default:
            return Plan(level: 2, bitrateCap: bitrateCaps[2],
                        message: isLive
                            ? "这条直播线不太稳 · 换条线路更顺"
                            : "这条线反复卡 · 换条线路更顺")
        }
    }

    /// 卡顿通知去重：同一次卡顿系统核可能连发多条
    /// 通知，3 秒内只记一次，免得一次卡顿就误判
    /// 成反复卡顿、直接降到底档。
    static func shouldRecordStall(lastRecorded: Date?,
                                  now: Date = Date()) -> Bool {
        guard let lastRecorded else { return true }
        return now.timeIntervalSince(lastRecorded) >= 3
    }

    /// 90 秒没再卡 → 恢复不限码率。
    static func shouldRestoreBitrate(lastStall: Date?, now: Date = Date())
        -> Bool {
        guard let lastStall else { return false }
        return now.timeIntervalSince(lastStall) >= 90
    }
}

// MARK: 缓冲策略（随卡顿加深）

extension PlaybackBufferPolicy {
    /// 以用户设定的缓存秒数为基数（设置 → 缓存），
    /// 卡顿后自动加大到 1.5 倍抗抖动；直播仍比点播小保延迟。
    static func policy(isLive: Bool, stallLevel: Int) -> PlaybackBufferPolicy {
        let base = isLive ? CacheSettings.liveSeconds
                          : CacheSettings.playbackSeconds
        let seconds = stallLevel > 0
            ? min(base * 1.5, isLive ? 45 : 270)
            : base
        // 起播优先：没卡过就不等攒够缓冲、先出画
        // （旧版这里恒 true，与基础策略的起播优先相悖，
        // 每集起播都被多等一截）；卡过之后才等缓冲保流畅。
        // VLC 缓存封顶：用户缓存秒数调大时 network-caching
        // 跟着涨到 10 秒，点播起播先攒缓存不出画；
        // 首播最多 2 秒，卡过最多 5 秒抗抖动。
        let cappedVlcMillis = isLive
            ? vlcMillis(forSeconds: seconds)
            : min(vlcMillis(forSeconds: seconds),
                  stallLevel > 0 ? 5000 : 2000)
        return .init(forwardBufferSeconds: seconds,
                     vlcCacheMillis: cappedVlcMillis,
                     waitsToMinimizeStalling: stallLevel > 0)
    }

    /// 起播瞬间的前方预缓冲（秒）：点播默认设定
    /// 30 秒若起播就套上，慢网 HLS 首帧要先攒
    /// 一大截才出画（外部分析指出、与真机慢网
    /// 起播卡吻合）。起播先给 6 秒小缓冲出画，
    /// 顺播放开起播低码率时再升回设定值抗抖动；
    /// 直播本就小、卡过要大缓冲，都不压。
    static func startupForwardBufferSeconds(
        isLive: Bool, stallLevel: Int) -> Double {
        let full = policy(isLive: isLive,
                          stallLevel: stallLevel)
            .forwardBufferSeconds
        guard !isLive, stallLevel == 0 else { return full }
        return min(full, 6)
    }
}

// MARK: 下一集预加载资产复用

/// 预热好的下一集资产放这里，下一集播放页直接取用，
/// 不再从零加载。只缓存一份，用完即弃。
final class NextEpisodeAssetCache {
    static let shared = NextEpisodeAssetCache()
    private var cachedURL: String?
    private var cachedAsset: AVURLAsset?
    private let lock = NSLock()

    func store(urlString: String, asset: AVURLAsset) {
        lock.lock(); defer { lock.unlock() }
        cachedURL = urlString
        cachedAsset = asset
    }

    func take(urlString: String) -> AVURLAsset? {
        lock.lock(); defer { lock.unlock() }
        guard cachedURL == urlString else { return nil }
        let asset = cachedAsset
        cachedURL = nil
        cachedAsset = nil
        return asset
    }

    func clear() {
        lock.lock(); defer { lock.unlock() }
        cachedURL = nil
        cachedAsset = nil
    }
}

// MARK: 字幕 / 音轨统一模型

enum PlaybackTrackKind: Equatable {
    case audio
    case subtitle
}

struct PlaybackTrackInfo: Equatable, Identifiable {
    var kind: PlaybackTrackKind
    var index: Int32        // 内核侧轨道索引（VLC）或序号（系统核）
    var name: String
    var isSelected: Bool
    var id: String { "\(kind)-\(index)-\(name)" }
}

/// 外挂字幕按偏移取当前句（正偏移 = 字幕延后显示）。
enum SubtitleCueLookup {
    static func currentText(cues: [SubtitleCue], position: Double,
                            offsetSeconds: Double) -> String {
        // 复用二分查找：长字幕每秒多次查询不再线性扫全表。
        CueLookup.text(in: cues, at: position - offsetSeconds,
                       start: \.start, end: \.end, text: \.text)
    }
}
