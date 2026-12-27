import AVFoundation
import Foundation

// MARK: - 播放内核（三核：AV 优先、外核兜底）
//
// 2026-12-26 恢复三核：只留 AV 且不自救的试用后真机
// 反而更卡（一条线死了就停下、格式播不了也没核兜底），
// 改回 AVPlayer 优先、VLC / 强核 mpv 兜底。project.yml
// 重新链接 VLCKit / MPVKit（iOS + tvOS，macOS 不加）。
// 失败自救顺序：原地自救 → 同核退避重连 → 自动换核 →
// 父级自动换线（点播同集其它线路 / 直播其它线路），
// 全部试完才停下明说，不无限重试、不无限换线。
enum PlaybackKernelAvailability {
    static let externalKernelsEnabled = true
    static var avOnlyTrial: Bool { !externalKernelsEnabled }
}

// MARK: - 自动重试 / 自动换线策略
//
// 不锁死线路：网络/未知失败同线退避重试，格式不支持
// 不在同线死磕、直接换核；换核耗尽后由父级自动换线。
// 通用判定给自动换线设上限（已试满 maxAutoTriedLines
// 条就停），父级换线另用已试集合防循环、试完即停。
enum PlaybackLineLockPolicy {
    static let locked = false
    static let allowsAutoSwitch = true
    static let allowsAutoRetry = true
    /// 通用自动换线上限：已试满这么多条线路就不再自动换。
    static let maxAutoTriedLines = 3

    static func shouldRetrySameLine(
        failure: PlaybackFailureKind) -> Bool {
        // 格式不支持同线重试没意义，交给换核/换线；
        // 网络抖动与未知失败值得退避重试。
        failure != .unsupported
    }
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
    /// 三核都在：AV 优先省电，VLC 兼容广，强核兜底
    /// ASS 特效字幕 / 杜比视界 / 怪格式。
    static let all: [PlaybackKernelDescriptor] = [
        .init(id: "av", name: "AVPlayer", isAvailable: true,
              summary: "优先系统核，播不了自动换核",
              strengths: ["画中画", "AirPlay", "自适应清晰度", "HDR"]),
        .init(id: "vlc", name: "VLC 核", isAvailable: true,
              summary: "手动用 VLC，MKV / TS / RTSP 兼容广",
              strengths: ["格式广", "直播协议", "内嵌字幕/音轨"]),
        .init(id: "strong", name: "强核 mpv", isAvailable: true,
              summary: "手动用 mpv，ASS / 杜比视界 / 兜底",
              strengths: ["特效字幕", "色调映射", "多音轨", "超分"]),
    ]

    /// 设置页可选偏好：自动 + 三核。id 直接写入
    /// playbackKernel，PlayerView 起播时按同一值选核。
    static let options: [PlaybackKernelDescriptor] = [
        .init(id: "auto", name: "自动", isAvailable: true,
              summary: "按格式在三核里选，失败自动换核",
              strengths: ["格式路由", "失败换核", "失败换线"]),
    ] + all

    static func descriptor(id: String) -> PlaybackKernelDescriptor? {
        all.first { $0.id == id }
    }

    static let strongKernelNote =
        "AVPlayer 优先，播不了自动换 VLC / 强核 mpv；"
        + "三核都救不回时自动换一条线路接着播。"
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
        .init(format: "HLS (.m3u8)", system: true, vlc: true,
              strong: true, note: "AVPlayer 优先，延迟低、画中画"),
        .init(format: "MP4 / MOV / M4V", system: true, vlc: true,
              strong: true, note: "AVPlayer 主场，画中画/AirPlay"),
        .init(format: "MKV", system: false, vlc: true,
              strong: true, note: "自动走 VLC，ASS/杜比视界走强核"),
        .init(format: "AVI / FLV / WMV / RMVB", system: false,
              vlc: true, strong: true,
              note: "自动走 VLC / 强核"),
        .init(format: "WebM / OGV / ASF / ISO", system: false,
              vlc: true, strong: true,
              note: "自动走 VLC / 强核"),
        .init(format: "TS / M2TS 直播流", system: false,
              vlc: true, strong: true,
              note: "裸 TS 流自动走 VLC"),
        .init(format: "RTSP / RTMP / UDP", system: false,
              vlc: true, strong: true,
              note: "直播协议自动走 VLC"),
        .init(format: "无扩展名直链", system: true, vlc: true,
              strong: true,
              note: "AVPlayer 先试，不出画面自动换核/换线"),
    ]

    static var summaryText: String {
        rows.map { row in
            let who = row.system
                ? "AVPlayer 优先"
                : (row.vlc && row.strong
                    ? "VLC / 强核" : "暂不支持")
            return "\(row.format)：\(who)（\(row.note)）"
        }.joined(separator: "\n")
    }
}

// MARK: 默认内核（AVPlayer 先播）

/// 默认内核改 AVPlayer（2026-12-25 真机要求）：新装直接
/// 默认 AV；旧设备存的是「自动」时一次性迁到 AV。后来
/// 真机点播/找片源都卡在手动 VLC（缓冲 0% 已加载
/// 5.1MB 不出画面），再一次性把旧手动 VLC 拉回 AV；
/// 旧手动值保留：恢复三核后手动 VLC / 强核照常生效，
/// 默认与自动模式 AV 优先、失败自动换核。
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

    /// 自动换核只给默认 AV / 自动模式；手动 VLC / 强核
    /// 不擅自换（首帧救回 AV 的例外见 planner）。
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

/// 起播失败自动换线判定（见 PlaybackLineLockPolicy）：
/// 还没出过画面、且自动换线次数没到上限时，换核
/// 耗尽后可以自动换下一条线路；已出画面中途断线
/// 先同线重连/换核，不轻易整线放弃。
enum StartupLineFallback {
    static func shouldSwitchLine(
        hasStartedPlayback: Bool,
        triedKernelCount: Int,
        lineAttempt: Int = 0) -> Bool {
        PlaybackLineLockPolicy.allowsAutoSwitch
            && !hasStartedPlayback
            && lineAttempt
                < PlaybackLineLockPolicy.maxAutoTriedLines
    }

    static func shouldRetrySameLine(
        hasStartedPlayback: Bool) -> Bool {
        PlaybackLineLockPolicy.allowsAutoRetry
    }
}

/// 解析播放地址总截止：插件 play() 本地 JS 给 30 秒、
/// 网关给 90 秒、嗅探再给 20 秒，串起来最坏等两分
/// 多钟骨架屏，看着就是卡死（1541 真机仍卡）。
/// 整段解析封顶 25 秒，到点判解析失败并自动换
/// 下一条线路解析；已试满上限条数才停下明说。
enum ResolveDeadline {
    /// 单线解析截止：15 秒没出地址就换下一条，
    /// 不让解析页停几十秒看着卡死（手动选源后
    /// 用户就在播放页等画面）。
    static let seconds: Double = 8
    static func shouldSwitchLineOnFailure(
        triedLineCount: Int) -> Bool {
        PlaybackLineLockPolicy.allowsAutoSwitch
            && triedLineCount
                < PlaybackLineLockPolicy.maxAutoTriedLines
    }

    static func shouldRetrySameLineOnFailure() -> Bool {
        PlaybackLineLockPolicy.allowsAutoRetry
    }

    /// 找地址总预算：换几条线都到点停下明说，
    /// 不长时间转圈装死（2026-12-27 用户定 16 秒）。
    static let totalBudgetSeconds: Double = 16
}

/// 失败干脆告知（学豆包：能播就播，不能播就
/// 告知）：解析失败把原因翻成一句人话明说，
/// 不吞错误只剩「没找到」装死。纯逻辑可单测。
enum ResolveFailureNotice {
    static func reason(for error: Error) -> String {
        if error is CancellationError { return "已取消" }
        if let playerError = error as? PlayerError {
            switch playerError {
            case .badURL:
                return "这条线的地址无效"
            case .http(let code):
                return code == 403
                    ? "源站拒绝访问（403）"
                    : code == 404 || code == 410
                        ? "这条线已失效（\(code)）"
                        : "源站报错（HTTP \(code)）"
            case .emptyResponse:
                return "源没返回内容"
            case .unsupportedSite:
                return "这个源不是直链接口"
            case .sniffTimeout:
                return "网页里没找到能播的地址"
            case .sniffUnsupportedOnTV:
                return "这集要网页嗅探，电视暂不支持"
            case .message(let text):
                return text
            }
        }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .timedOut:
                return "源响应太慢，超时了"
            case .notConnectedToInternet,
                 .networkConnectionLost:
                return "网络断了"
            case .cannotConnectToHost,
                 .cannotFindHost, .dnsLookupFailed:
                return "连不上源站"
            case .secureConnectionFailed,
                 .serverCertificateUntrusted:
                return "源站证书有问题"
            default:
                return "网络请求失败"
            }
        }
        return "源没返回能播的地址"
    }

    /// 自动换线时的状态：先说清这条为什么不行，
    /// 再说正在换下一条，不默默转圈。
    static func switchingStatus(reason: String) -> String {
        "这条线不行（\(reason)）· 正在换下一条…"
    }

    /// 全部试完停下的状态：原因 + 下一步，
    /// 配合重试/换源按钮，不卡死装死。
    static func finalStatus(reason: String,
                            manualLineOnly: Bool) -> String {
        manualLineOnly
            ? "播不了：\(reason) · 重试或换一条线路"
            : "播不了：\(reason) · 重试或换源"
    }
}

/// 真出画判定：续播 seek 到 13:44 后，周期回调立刻
/// 报 13:44、画面尺寸也可能先就绪，旧逻辑凭
/// 「位置 > 0.2」就标已出画——首帧看门狗被关掉、
/// 失败处理也不走，只剩 15 秒缓冲超时慢慢轮，
/// 看着一直卡死。必须真往前播过起播锚点才算。
enum PlaybackStartedLogic {
    static func isRealStart(position: Double,
                            anchorSeconds: Double,
                            rate: Double = 1) -> Bool {
        // 续播 seek 容差落点可能已越过锚点 0.5 秒，
        // rate=0 时只是落点不是出画，不能误标已播
        // 把首帧看门狗关掉（1601 真机卡死）。
        position.isFinite && rate > 0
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
/// 换核续播判定（纯逻辑，可单测）。
/// SwiftUI 换核时新核视图先以旧 resumePosition
/// 建好起播，onChange 随后才把当前进度写进来；
/// 外核 update 必须认这个迟到的续播位置，
/// 否则 VLC/mpv 从头下载、进度冻在换核点
/// （1611 真机：AV 播到 1:17 手动换 VLC 卡死）。
enum KernelSwitchLogic {
    /// 迟到的续播位置要不要补应用到外核：
    /// 还没真播起来、且与起播位置差 2 秒以上才补；
    /// 已播起来不许被状态刷新拽回去重 seek。
    static func shouldApplyUpdatedStartPosition(
        appliedSeconds: Double,
        updatedSeconds: Double,
        hasPlayed: Bool) -> Bool {
        !hasPlayed
            && abs(updatedSeconds - appliedSeconds) > 2
    }

    /// 外核进度上报是不是换核前的旧位置：
    /// 还没出画、锚点在 5 秒后、上报却远在锚点
    /// 之前 = 新核还在从头下，不许把当前进度
    /// 拽回片头、更不许记进续播存档。
    static func isStaleExternalReport(
        position: Double,
        anchorSeconds: Double,
        hasStartedPlayback: Bool) -> Bool {
        !hasStartedPlayback
            && anchorSeconds > 5
            && position < anchorSeconds - 5
    }
}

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
        return hasStartedPlayback && !isLive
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

    /// 线路几乎没数据（真机：网速 8KB/s、已加载
    /// 155KB 一直准备画面）：这是线路问题不是
    /// 解码问题，换核只会在同一条慢线上从头
    /// 重下、三核轮完再重连，几分钟都停在准备
    /// 画面。首帧超时且网速 <20KB/s、累计下载
    /// 不到 1MB 直接判死线，跳过换核去自动换线；
    /// 已下够数据还不出画才是格式/解码问题，
    /// 照常换核。
    static func isDeadLine(
        speedBytesPerSecond: Double?,
        loadedBytes: Double?) -> Bool {
        guard let speed = speedBytesPerSecond,
              speed.isFinite, speed >= 0,
              speed < 20_000 else { return false }
        if let loadedBytes, loadedBytes >= 1_000_000 {
            return false
        }
        return true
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

    /// 有资源在下就不换核/换线（真机：网速
    /// 128KB/s、已加载 1.8MB 还没起播，6 秒硬
    /// 截止到点就换核，已下的数据全丢从头来）。
    /// 已加载量最近几秒还在涨 = 线在送数据，
    /// 延长等待；只有下载停滞才自救。封顶防
    /// 格式真不支持时数据一直下、画面永不出：
    /// 首帧最多等 60 秒，播中缓冲最多 90 秒，
    /// 到顶照常换核/换线。
    static func shouldDeferForDownload(
        elapsed: Double,
        secondsSinceDownloadAdvance: Double,
        hasStartedPlayback: Bool) -> Bool {
        let cap = hasStartedPlayback ? 90.0 : 60.0
        guard elapsed < cap else { return false }
        return secondsSinceDownloadAdvance <= 3
    }

    /// 出画前卡顿不许开 waits：慢网单档 1080P 时
    /// AVPlayer 等攒够缓冲永远 rate=0 停死
    /// （1601 真机：已加载 2.7MB、进度停续播点）。
    /// 出画前只降码率上限，出过画面才等缓冲保流畅。
    static func stallWaitsAllowed(
        hasStartedPlayback: Bool) -> Bool {
        hasStartedPlayback
    }

    /// 卡顿/原地自救时前方预缓冲目标：出画前压回
    /// 起播小缓冲（≤6 秒），出画后也封顶 15 秒，
    /// 不套 45–270 秒的大目标让慢网一直攒不完。
    static func stallForwardBufferSeconds(
        isLive: Bool, stallLevel: Int,
        hasStartedPlayback: Bool,
        bitrateBps: Double? = nil) -> Double {
        let full = PlaybackBufferPolicy.policy(
            isLive: isLive, stallLevel: stallLevel)
            .forwardBufferSeconds
        // 4K 高码率再按字节封顶（约 48MiB），
        // 秒数封顶挡不住 25Mbps × 15 秒的内存占用。
        return FourKPlaybackPolicy.forwardBufferSeconds(
            baseSeconds: full, bitrateBps: bitrateBps,
            hasStartedPlayback: hasStartedPlayback)
    }

    /// 首帧硬截止：起播/换核/重连后约 10 秒还没
    /// 真出画就走看门狗，不被进度抖报、续播落点、
    /// 网速续命刷新掉。直播略短。
    static func firstFrameDeadlineSeconds(
        isLive: Bool) -> Double {
        isLive ? 6 : 6
    }

    static func firstFrameDeadlineExceeded(
        now: Date, deadline: Date?,
        hasStartedPlayback: Bool,
        userPaused: Bool) -> Bool {
        guard let deadline, !hasStartedPlayback,
              !userPaused else { return false }
        return now >= deadline
    }

    /// 缓冲够了却 rate=0（被 waits 按住）：踢一脚
    /// playImmediately，节流 3 秒一次；用户暂停、
    /// 已出画、缓冲不足都不踢。
    static func shouldKickPlayback(
        hasStartedPlayback: Bool, userPaused: Bool,
        bufferedAheadSeconds: Double?,
        rate: Double,
        secondsSinceLastKick: Double) -> Bool {
        guard !hasStartedPlayback, !userPaused,
              rate == 0,
              let bufferedAheadSeconds,
              bufferedAheadSeconds >= 3,
              secondsSinceLastKick >= 3 else {
            return false
        }
        return true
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
            // 没出画面且无核可换（三核都试过/格式
            // 不允许）：同核重连同一条死线只是把
            // 准备画面再拖几轮，直接收尾自动换线。
            if !canSwitch, !manual {
                return .giveUp(
                    message: "这条线不出画面 · 换一条线路试试")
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

// MARK: 4K 播放优化（纯逻辑，可单测）

/// 4K 专项策略（2026-12-26 用户要求优化 4K 播放；
/// 手机 4G 不好，按实测数据决策不拍脑袋）：
/// - 起播 ABR 阶梯：1.6 → 4 → 10 Mbps 逐级升，
///   不再顺播 8 秒一次性放开到不限、直跳 4K 又卡；
/// - 前方缓冲按字节封顶：秒数 × 码率不超约 48MiB，
///   25Mbps 的 4K 不再攒 270 秒（约 840MB）爆内存；
/// - 单档 4K 网速评估：实测网速撑不起码率时提前
///   明说建议换 1080P 源，不假死干等。
enum FourKPlaybackPolicy {
    /// 起播升档阶梯码率上限（bps），走完最后一档
    /// 才放开到用户档位/不限。
    static let startupLadderCaps: [Double] = [
        1_600_000, 4_000_000, 10_000_000,
    ]

    /// 当前阶梯档的码率上限；stage 超出阶梯返回 0
    /// （不限，交给用户档位）。
    static func startupStageCap(stage: Int) -> Double {
        guard stage >= 0, stage < startupLadderCaps.count
        else { return 0 }
        return startupLadderCaps[stage]
    }

    /// 能不能升下一档：前方缓冲攒够 8 秒说明当前
    /// 档位下载跑得赢播放，升一档试；缓冲还薄不升。
    /// 顺播满 25 秒兜底升一档（拿不到缓冲数据时
    /// 不一直低清），但一次只升一档、不直跳 4K。
    static func shouldAdvanceStartupStage(
        playedSeconds: Double,
        bufferedAheadSeconds: Double?) -> Bool {
        if playedSeconds >= 25 { return true }
        guard let buffered = bufferedAheadSeconds,
              buffered.isFinite else { return false }
        return buffered >= 8
    }

    /// 前方缓冲字节上限：约 48MiB。4K 高码率时
    /// 秒数自动缩短，内存不被预缓冲吃爆。
    static let maxForwardBufferBytes: Double = 48 * 1024 * 1024

    /// 按码率动态的前方预缓冲秒数：设定秒数与
    /// 字节上限换算秒数取小；码率未知按设定值，
    /// 出画后封顶 15 秒（1611 口径不变）。
    static func forwardBufferSeconds(
        baseSeconds: Double,
        bitrateBps: Double?,
        hasStartedPlayback: Bool) -> Double {
        var seconds = hasStartedPlayback
            ? min(baseSeconds, 15) : min(baseSeconds, 6)
        if let bitrateBps, bitrateBps > 0,
           bitrateBps.isFinite {
            let byBytes = maxForwardBufferBytes
                / (bitrateBps / 8)
            seconds = min(seconds, max(byBytes, 4))
        }
        return seconds
    }

    /// 单档流网速够不够：实测下载速度（字节/秒）
    /// 换算后低于码率的 75% 判定撑不起——缓冲只会
    /// 越播越薄、反复卡。网速/码率任一未知不判定，
    /// 不编造结论。
    static func singleVariantSpeedInsufficient(
        variantBitrateBps: Double?,
        speedBytesPerSecond: Double?) -> Bool {
        guard let variantBitrateBps, variantBitrateBps > 0,
              let speedBytesPerSecond,
              speedBytesPerSecond > 0 else { return false }
        return speedBytesPerSecond * 8
            < variantBitrateBps * 0.75
    }

    /// 是不是 4K 档（短边 ≥2000，与分辨率档位
    /// 同一认法）。
    static func is4K(width: Double, height: Double) -> Bool {
        min(width, height) >= 2000
    }

    /// 蜂窝播 4K 的流量估算（MB/分钟），码率未知
    /// 按 4K 档上限 25Mbps 估并由调用方注明约数。
    static func megabytesPerMinute(
        bitrateBps: Double?) -> Double {
        let bps = (bitrateBps ?? 0) > 0
            ? bitrateBps! : 25_000_000
        return bps / 8 * 60 / 1024 / 1024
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
