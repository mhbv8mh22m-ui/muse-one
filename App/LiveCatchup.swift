import SwiftUI

// MARK: - 直播回放（catchup / 时移）
//
// 回放能不能播取决于源：M3U 在 #EXTINF 里声明
// catchup / catchup-source / catchup-days 的，按声明拼
// 回放地址；没声明的源只能「尝试」国内 CDN 常见的
// playseek 参数，服务器不支持就播不了，界面上明说，
// 不假装支持。节目单（EPG）里已经播完的节目直接点
// 回放；没有节目单时按时间回看（30 分钟前 / 1 小时前 /
// 自选时间）。

/// 正在回放的一段（标题 + 回放地址）。
struct LiveReplayPlayback: Identifiable, Equatable {
    var title: String
    var urlString: String
    var id: String { urlString }
}

enum LiveCatchupBuilder {
    /// 按源的 catchup 声明拼回放地址；拼不出来返回 nil。
    /// start/end 是想看的那段时间（end 不晚于现在由调用方保证，
    /// 这里再夹一次，免得向服务器要未来节目）。
    static func url(stream: String, catchup: LiveCatchup,
                    start: Date, end: Date,
                    now: Date = Date()) -> String? {
        let begin = min(start, now.addingTimeInterval(-60))
        let finish = min(max(end, begin.addingTimeInterval(60)), now)
        let duration = Int(finish.timeIntervalSince(begin).rounded())

        if let source = catchup.source?
            .trimmingCharacters(in: .whitespaces), !source.isEmpty {
            let expanded = expand(source, start: begin, end: finish,
                                  duration: duration, now: now)
            if expanded.hasPrefix("http") { return expanded }
            // append 型模板是拼在直播地址后面的后缀
            // （?utc=... 或 /timeshift/...）。
            if catchup.type == "append"
                || expanded.hasPrefix("?") || expanded.hasPrefix("&")
                || expanded.hasPrefix("/") {
                return stream + expanded
            }
            return expanded
        }

        switch catchup.type {
        case "flussonic", "flussonic-hls":
            return flussonicURL(stream: stream, start: begin,
                                duration: duration)
        case "xtream":
            return xtreamURL(stream: stream, start: begin,
                             duration: duration)
        case "vod":
            // vod 型必须有 catchup-source 模板，没模板拼不出来。
            return nil
        default:
            // default / shift / append 无模板：给直播地址加
            // utc/lutc 时移参数（Kodi shift 约定）。
            return appendingQuery(
                stream,
                items: [("utc", String(Int(begin.timeIntervalSince1970))),
                        ("lutc", String(Int(now.timeIntervalSince1970)))])
        }
    }

    /// 源没声明回放时的尝试地址：国内 IPTV CDN 常见的
    /// playseek=yyyyMMddHHmmss-yyyyMMddHHmmss（北京时间）。
    /// 服务器不支持时会直接报错，界面须标注「尝试」。
    static func attemptURL(stream: String, start: Date, end: Date,
                           now: Date = Date()) -> String {
        let begin = min(start, now.addingTimeInterval(-60))
        let finish = min(max(end, begin.addingTimeInterval(60)), now)
        let stamp = playseekStamp(begin) + "-" + playseekStamp(finish)
        return appendingQuery(stream, items: [("playseek", stamp)])
    }

    /// 可回看的最早时间：声明了 catchup-days 按声明，
    /// 没声明默认 7 天（只是界面可选范围，不保证能播）。
    static func earliest(catchup: LiveCatchup?, now: Date = Date()) -> Date {
        let days = catchup?.days.flatMap { $0 > 0 ? $0 : nil } ?? 7
        return now.addingTimeInterval(-days * 86_400)
    }

    // MARK: 模板展开

    /// 展开 catchup-source 占位符：
    /// {utc}/{start}/{timestamp}/${start} 开始秒级时间戳，
    /// {end}/{utcend}/${end} 结束，{lutc}/{now} 现在，
    /// {duration}/${duration} 时长秒，{offset} 距现在秒数；
    /// {(Y-m-d:H:M:S)} Kodi 式 UTC 格式化；
    /// {yyyyMMddHHmmss} 类 playseek 式本地时间格式化
    /// （含 yyyy 的花括号段按 DateFormatter 格式处理，
    /// 其中的 start/end 词先换成对应时间）。
    static func expand(_ template: String, start: Date, end: Date,
                       duration: Int, now: Date) -> String {
        var result = template
        // 先处理 {(...)}，免得被普通占位符替换搅乱。
        result = expandKodiFormats(result, start: start)
        result = expandDateFormats(result, start: start, end: end)
        let pairs: [(String, String)] = [
            ("${start}", epoch(start)), ("{utc}", epoch(start)),
            ("{start}", epoch(start)), ("{timestamp}", epoch(start)),
            ("${end}", epoch(end)), ("{utcend}", epoch(end)),
            ("{end}", epoch(end)),
            ("{lutc}", epoch(now)), ("{now}", epoch(now)),
            ("${duration}", String(duration)),
            ("{duration}", String(duration)),
            ("{offset}", String(Int(now.timeIntervalSince(start)))),
        ]
        for (token, value) in pairs {
            result = result.replacingOccurrences(of: token, with: value)
        }
        return result
    }

    private static func epoch(_ date: Date) -> String {
        String(Int(date.timeIntervalSince1970))
    }

    /// {(Y-m-d:H:M:S)}：括号内是 strftime 式字母，
    /// 按 UTC 格式化开始时间（Kodi 约定）。
    private static func expandKodiFormats(_ template: String,
                                          start: Date) -> String {
        var result = template
        while let open = result.range(of: "{("),
              let close = result.range(of: ")}",
                                       range: open.upperBound..<result.endIndex) {
            let raw = String(result[open.upperBound..<close.lowerBound])
            let formatted = kodiFormat(raw, date: start)
            result.replaceSubrange(open.lowerBound..<close.upperBound,
                                   with: formatted)
        }
        return result
    }

    private static func kodiFormat(_ raw: String, date: Date) -> String {
        var format = ""
        for character in raw {
            switch character {
            case "Y": format += "yyyy"
            case "m": format += "MM"
            case "d": format += "dd"
            case "H": format += "HH"
            case "M": format += "mm"
            case "S": format += "ss"
            default: format.append(character)
            }
        }
        let formatter = DateFormatter()
        formatter.dateFormat = format
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter.string(from: date)
    }

    /// {yyyyMMddHHmmss} / {start:yyyyMMddHHmmss} /
    /// {end:yyyyMMddHHmmss}：playseek 式本地时间。
    private static func expandDateFormats(_ template: String,
                                          start: Date, end: Date) -> String {
        var result = template
        var searchFrom = result.startIndex
        // 裸 {yyyyMMddHHmmss} 出现两次时按 playseek 习惯
        // 第一个是开始、第二个是结束。
        var bareCount = 0
        while let open = result.range(of: "{",
                                      range: searchFrom..<result.endIndex),
              let close = result.range(of: "}",
                                       range: open.upperBound..<result.endIndex) {
            let inner = String(result[open.upperBound..<close.lowerBound])
            let parts = inner.split(separator: ":", maxSplits: 1)
                .map(String.init)
            let formatPart = parts.last ?? ""
            guard formatPart.contains("yyyy") else {
                searchFrom = close.upperBound
                continue
            }
            let useEnd: Bool
            if parts.count == 2 {
                useEnd = parts[0] == "end"
            } else {
                bareCount += 1
                useEnd = bareCount > 1
            }
            let formatter = DateFormatter()
            formatter.dateFormat = formatPart
            formatter.locale = Locale(identifier: "en_US_POSIX")
            let formatted = formatter.string(from: useEnd ? end : start)
            result.replaceSubrange(open.lowerBound..<close.upperBound,
                                   with: formatted)
            searchFrom = result.index(open.lowerBound,
                                      offsetBy: formatted.count)
        }
        return result
    }

    // MARK: 各类型拼法

    /// Flussonic：.../index.m3u8 -> .../index-{utc}-{duration}.m3u8
    private static func flussonicURL(stream: String, start: Date,
                                     duration: Int) -> String? {
        let suffix = "-\(Int(start.timeIntervalSince1970))-\(duration)"
        if let query = stream.firstIndex(of: "?") {
            let path = String(stream[..<query])
            let rest = String(stream[query...])
            guard path.hasSuffix(".m3u8") else { return nil }
            return String(path.dropLast(5)) + suffix + ".m3u8" + rest
        }
        guard stream.hasSuffix(".m3u8") else { return nil }
        return String(stream.dropLast(5)) + suffix + ".m3u8"
    }

    /// Xtream：/live/用户/密码/台号.ts ->
    /// /timeshift/用户/密码/时长分钟/yyyy-MM-dd:HH-mm/台号.ts
    /// 时间按 UTC（服务器时区未知，拼错会播不了，不假装）。
    private static func xtreamURL(stream: String, start: Date,
                                  duration: Int) -> String? {
        guard let url = URL(string: stream) else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count >= 4, parts[0] == "live" else { return nil }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd:HH-mm"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        let minutes = max(1, duration / 60)
        var rebuilt = URLComponents()
        rebuilt.scheme = url.scheme
        rebuilt.host = url.host
        rebuilt.port = url.port
        rebuilt.path = "/timeshift/\(parts[1])/\(parts[2])"
            + "/\(minutes)/\(formatter.string(from: start))"
            + "/\(parts[3])"
        return rebuilt.string
    }

    private static func appendingQuery(
        _ stream: String, items: [(String, String)]) -> String {
        let separator = stream.contains("?") ? "&" : "?"
        let query = items.map { "\($0.0)=\($0.1)" }.joined(separator: "&")
        return stream + separator + query
    }

    private static func playseekStamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMddHHmmss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        return formatter.string(from: date)
    }
}

// MARK: - 节目单往期节目

extension EPGParser {
    /// 某频道已经开始（可回放）的节目，最新在前。
    /// channelIDs 传 tvg-id 和台名两个候选，节目单里
    /// channel 字段写哪个都能对上。
    static func pastPrograms(_ programs: [EPGProgram],
                             channelIDs: [String],
                             now: Date = Date(),
                             limit: Int = 60) -> [EPGProgram] {
        let ids = Set(channelIDs.filter { !$0.isEmpty })
        guard !ids.isEmpty else { return [] }
        return programs
            .filter { ids.contains($0.channel) && $0.start < now }
            .sorted { $0.start > $1.start }
            .prefix(limit)
            .map { $0 }
    }
}

// MARK: - 回放选择页

/// 点「回放」弹出的选择页：节目单往期节目 + 按时间回看。
/// 选好后回调 (标题, 回放地址)，播放页切到回放播放。
struct LiveReplaySheet: View {
    let channelName: String
    let streamURLString: String
    let catchup: LiveCatchup?
    let programs: [EPGProgram]
    var onPlay: (String, String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var customStart = Date().addingTimeInterval(-3600)
    @State private var customMinutes = 60

    private var declared: Bool { catchup != nil }

    var body: some View {
        NavigationStack {
            List {
                if !declared {
                    Section {
                        Label(
                            "这个源没有声明回放，下面是尝试回看，"
                                + "服务器不支持会播不了。",
                            systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .listRowBackground(
                                Color.white.opacity(0.08))
                    }
                }
                quickSection
                if !programs.isEmpty {
                    programSection
                }
                customSection
            }
            #if !os(tvOS)
            .scrollContentBackground(.hidden)
            #endif
            .navigationTitle("\(channelName) · 回放")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
        .playbackGlassSheet()
    }

    private var quickSection: some View {
        Section("按时间回看") {
            ForEach([30, 60, 120, 180], id: \.self) { minutes in
                Button {
                    play(start: Date().addingTimeInterval(
                        -Double(minutes) * 60),
                         end: Date(),
                         title: "\(minutes) 分钟前")
                } label: {
                    Label("\(minutes) 分钟前开始",
                          systemImage: "gobackward")
                }
                .listRowBackground(Color.white.opacity(0.08))
            }
        }
    }

    private var programSection: some View {
        Section("节目回放") {
            ForEach(programs) { program in
                Button {
                    play(start: program.start, end: program.stop,
                         title: program.title)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "play.circle.fill")
                            .foregroundStyle(Theme.amber)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(program.title.isEmpty
                                 ? "节目" : program.title)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text(Self.timeRange(program))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if program.stop > Date() {
                            Text("正在播")
                                .font(.caption2.bold())
                                .foregroundStyle(.red)
                        }
                    }
                }
                .listRowBackground(Color.white.opacity(0.08))
            }
        }
    }

    private var customSection: some View {
        Section("自选时间") {
            #if os(tvOS)
            Picker("开始时间", selection: Binding(
                get: { max(1, Int(Date().timeIntervalSince(customStart) / 3600)) },
                set: { customStart = Date().addingTimeInterval(-Double($0) * 3600) })) {
                ForEach([1, 2, 3, 6, 12, 24], id: \.self) { hours in
                    Text("\(hours) 小时前").tag(hours)
                }
            }
            .listRowBackground(Color.white.opacity(0.08))
            #else
            DatePicker(
                "开始时间",
                selection: $customStart,
                in: LiveCatchupBuilder.earliest(catchup: catchup)...Date(),
                displayedComponents: [.date, .hourAndMinute])
                .listRowBackground(Color.white.opacity(0.08))
            #endif
            Picker("看多久", selection: $customMinutes) {
                Text("30 分钟").tag(30)
                Text("1 小时").tag(60)
                Text("2 小时").tag(120)
                Text("3 小时").tag(180)
            }
            .listRowBackground(Color.white.opacity(0.08))
            Button {
                play(start: customStart,
                     end: customStart.addingTimeInterval(
                        Double(customMinutes) * 60),
                     title: "回放")
            } label: {
                Label("开始回放", systemImage: "play.fill")
            }
            .listRowBackground(Color.white.opacity(0.08))
        }
    }

    private func play(start: Date, end: Date, title: String) {
        let url: String?
        if let catchup {
            url = LiveCatchupBuilder.url(
                stream: streamURLString, catchup: catchup,
                start: start, end: end)
                ?? LiveCatchupBuilder.attemptURL(
                    stream: streamURLString, start: start, end: end)
        } else {
            url = LiveCatchupBuilder.attemptURL(
                stream: streamURLString, start: start, end: end)
        }
        guard let url else { return }
        onPlay("\(channelName) · \(title)", url)
        dismiss()
    }

    private static func timeRange(_ program: EPGProgram) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 HH:mm"
        let endFormatter = DateFormatter()
        endFormatter.locale = Locale(identifier: "zh_CN")
        endFormatter.dateFormat = "HH:mm"
        return formatter.string(from: program.start)
            + "–" + endFormatter.string(from: program.stop)
    }
}
