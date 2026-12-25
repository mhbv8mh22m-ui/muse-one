import SwiftUI

// MARK: - 直播数字换台 + 手动换线
//
// 频道编号：同组同名的多条线路（M3U 里重复条目 / TXT 里 # 分隔的
// 多个地址）合并成一个频道、编号只占一个，线路按出现顺序排好。
// 编号顺序与直播列表一致：先按分组名排序，组内按导入顺序，1 起。
//
// 当前线路失败先重连/换核，耗尽后自动切到同台
// 未试过的线路（已试集合防循环，试完停下明说）；
// 手动换线/换台随时可用，并重置已试集合。

/// 合并后的一个频道：一个编号、多条线路。
struct LiveChannelEntry: Identifiable, Hashable {
    var number: Int
    var name: String
    var group: String
    var lines: [String]
    var logo: String?
    var tvgId: String?
    /// 与 lines 一一对应的回放声明（没声明的线路为 nil）。
    var lineCatchups: [LiveCatchup?] = []

    var id: String { group + "|" + name }
    var lineCount: Int { lines.count }

    /// 任一线路声明了回放就算这个台支持回放。
    var supportsCatchup: Bool { lineCatchups.contains { $0 != nil } }

    func catchup(forLine index: Int) -> LiveCatchup? {
        lineCatchups.indices.contains(index) ? lineCatchups[index] : nil
    }

    /// 收藏等旧接口仍用单条 LiveChannel（取第一条线路）。
    var asChannel: LiveChannel {
        LiveChannel(name: name, group: group,
                    urlString: lines.first ?? "",
                    logo: logo, tvgId: tvgId,
                    catchup: catchup(forLine: 0))
    }
}

enum LiveLineup {
    /// 把原始频道条目合并成带编号的频道表。
    static func entries(from channels: [LiveChannel]) -> [LiveChannelEntry] {
        var order: [String] = []
        var merged: [String: LiveChannelEntry] = [:]
        for channel in channels {
            let name = channel.name.trimmingCharacters(in: .whitespaces)
            let group = channel.group.trimmingCharacters(in: .whitespaces)
            let url = channel.urlString.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, !url.isEmpty else { continue }
            let key = group + "|" + name
            if var entry = merged[key] {
                if let existing = entry.lines.firstIndex(of: url) {
                    // 同一条线路重复出现：补上先前缺的回放声明。
                    if entry.catchup(forLine: existing) == nil,
                       channel.catchup != nil,
                       entry.lineCatchups.indices.contains(existing) {
                        entry.lineCatchups[existing] = channel.catchup
                    }
                } else {
                    entry.lines.append(url)
                    entry.lineCatchups.append(channel.catchup)
                }
                if entry.logo == nil { entry.logo = channel.logo }
                if entry.tvgId == nil { entry.tvgId = channel.tvgId }
                merged[key] = entry
            } else {
                order.append(key)
                merged[key] = LiveChannelEntry(
                    number: 0, name: name, group: group,
                    lines: [url], logo: channel.logo,
                    tvgId: channel.tvgId,
                    lineCatchups: [channel.catchup])
            }
        }
        // 与直播列表同样的顺序：分组名排序，组内保持导入顺序。
        let firstSeen = Dictionary(
            uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
        let sortedKeys = order.sorted { a, b in
            let ga = merged[a]?.group ?? ""
            let gb = merged[b]?.group ?? ""
            if ga != gb { return ga < gb }
            return (firstSeen[a] ?? 0) < (firstSeen[b] ?? 0)
        }
        return sortedKeys.enumerated().compactMap { index, key in
            guard var entry = merged[key] else { return nil }
            entry.number = index + 1
            return entry
        }
    }

    static func entry(number: Int,
                      in entries: [LiveChannelEntry]) -> LiveChannelEntry? {
        guard number >= 1, number <= entries.count else { return nil }
        return entries[number - 1]
    }

    /// 收藏的单条频道在频道表里的位置（按组+名，或任一线路命中）。
    static func index(of channel: LiveChannel,
                      in entries: [LiveChannelEntry]) -> Int? {
        entries.firstIndex {
            ($0.group == channel.group && $0.name == channel.name)
                || $0.lines.contains(channel.urlString)
        }
    }
}

/// 数字输入缓冲：像电视一样，输满位数（或再输一位必然超范围）
/// 就自动跳台，不用按确定。
struct DigitTuningBuffer: Equatable {
    private(set) var digits = ""

    var value: Int? { digits.isEmpty ? nil : Int(digits) }

    static func maxDigits(channelCount: Int) -> Int {
        String(max(channelCount, 1)).count
    }

    /// 输入一位数字；超范围/前导零会被拒绝（返回 false）。
    @discardableResult
    mutating func append(_ digit: Int, channelCount: Int) -> Bool {
        guard (0...9).contains(digit), channelCount > 0 else { return false }
        if digits.isEmpty, digit == 0 { return false }
        let candidate = digits + String(digit)
        guard candidate.count <= Self.maxDigits(channelCount: channelCount),
              let value = Int(candidate), value <= channelCount
        else { return false }
        digits = candidate
        return true
    }

    mutating func deleteLast() {
        if !digits.isEmpty { digits.removeLast() }
    }

    mutating func clear() { digits = "" }

    /// 是否已经能确定频道：位数输满，或再加一位必然超过频道总数。
    func isReadyToTune(channelCount: Int) -> Bool {
        guard let value, value >= 1, value <= channelCount else {
            return false
        }
        return digits.count >= Self.maxDigits(channelCount: channelCount)
            || value * 10 > channelCount
    }
}

// MARK: - 直播播放控制（换台 / 换线状态）

@MainActor
final class LivePlaybackController: ObservableObject {
    let entries: [LiveChannelEntry]
    @Published private(set) var channelIndex: Int
    @Published private(set) var lineIndex = 0
    @Published var banner = ""
    /// 正在回放的一段；nil = 看直播。回放时直播播放器
    /// 被换掉（不双开声音），点「回到直播」切回来。
    @Published private(set) var replay: LiveReplayPlayback?
    /// 本台已试过的线路下标：自动换线只切没试过的，
    /// 试完返回 false 停下明说，不来回打转。
    private var triedLineIndexes: Set<Int> = [0]


    init(entries: [LiveChannelEntry], startIndex: Int) {
        self.entries = entries
        self.channelIndex = entries.isEmpty
            ? 0 : min(max(startIndex, 0), entries.count - 1)
    }

    var current: LiveChannelEntry? {
        entries.indices.contains(channelIndex)
            ? entries[channelIndex] : nil
    }

    var currentURLString: String {
        guard let current, current.lines.indices.contains(lineIndex)
        else { return current?.lines.first ?? "" }
        return current.lines[lineIndex]
    }

    /// 换台/换线后播放器重建的标识；旧播放器的迟到回调靠它过滤。
    var generation: String { "\(channelIndex)-\(lineIndex)" }

    func startReplay(title: String, urlString: String) {
        replay = LiveReplayPlayback(title: title, urlString: urlString)
        banner = "回放中 · 点「回到直播」看实时"
    }

    func stopReplay() {
        guard replay != nil else { return }
        replay = nil
        // 亲手回直播：已试集合从当前线重新算。
        triedLineIndexes = [lineIndex]
        banner = current.map { "\($0.number) · \($0.name)" } ?? ""
    }

    @discardableResult
    func tune(number: Int) -> Bool {
        guard let entry = LiveLineup.entry(number: number, in: entries)
        else { return false }
        channelIndex = entry.number - 1
        lineIndex = 0
        triedLineIndexes = [0]
        replay = nil
        banner = "\(entry.number) · \(entry.name)"
        return true
    }

    func stepChannel(_ delta: Int) {
        guard !entries.isEmpty else { return }
        let next = (channelIndex + delta + entries.count) % entries.count
        tune(number: entries[next].number)
    }

    /// 手动换线：永远可用，并重置已试集合，
    /// 之后自动换线从这条线重新算。
    func switchLineManually(_ index: Int) {
        guard let current, current.lines.indices.contains(index),
              index != lineIndex else { return }
        lineIndex = index
        triedLineIndexes = [index]
        replay = nil
        banner = "已切到线路 \(index + 1)"
    }

    /// 自动换线：本线重连/换核都救不回时，切到同台
    /// 第一条没试过的线路；全部试完返回 false，
    /// 播放页停下明说，不无限打转。
    @discardableResult
    func autoSwitchLine() -> Bool {
        guard let current, replay == nil else { return false }
        triedLineIndexes.insert(lineIndex)
        guard let next = current.lines.indices.first(where: {
            !triedLineIndexes.contains($0)
        }) else { return false }
        lineIndex = next
        triedLineIndexes.insert(next)
        banner = "这条线不行 · 已自动切到线路 \(next + 1)"
        return true
    }

}

// MARK: - 直播播放页（数字换台 + 自动/手动换线）

struct LivePlayerView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: Store
    @StateObject private var controller: LivePlaybackController
    @State private var showPad = false
    @State private var showReplay = false
    @State private var padInitialDigits = ""

    init(entries: [LiveChannelEntry], startIndex: Int) {
        _controller = StateObject(wrappedValue: LivePlaybackController(
            entries: entries, startIndex: startIndex))
    }

    var body: some View {
        Group {
            if let entry = controller.current {
                player(entry)
            } else {
                EmptyHint(title: "还没有直播频道",
                          message: "在「设置」导入 M3U / TXT 直播列表。")
            }
        }
        .sheet(isPresented: $showPad) {
            LiveNumberPadView(
                entries: controller.entries,
                initialDigits: padInitialDigits
            ) { number in
                controller.tune(number: number)
            }
            .playbackGlassSheet()
        }
        .sheet(isPresented: $showReplay) {
            if let entry = controller.current {
                LiveReplaySheet(
                    channelName: entry.name,
                    streamURLString: controller.currentURLString,
                    catchup: entry.catchup(
                        forLine: controller.lineIndex),
                    programs: EPGParser.pastPrograms(
                        store.epgPrograms,
                        channelIDs: [entry.tvgId ?? "", entry.name])
                ) { title, url in
                    controller.startReplay(title: title, urlString: url)
                }
            }
        }
        .task(id: controller.banner) {
            guard !controller.banner.isEmpty else { return }
            let shown = controller.banner
            try? await Task.sleep(for: .seconds(4))
            if controller.banner == shown { controller.banner = "" }
        }
        // tvOS 遥控/外接键盘直接按数字键开键盘并预填；
        // 手机上点「数字换台」按钮用屏幕数字键盘。
        .focusable()
        .onKeyPress(characters: .decimalDigits) { press in
            guard !showPad, let digit = Int(press.characters) else {
                return .ignored
            }
            padInitialDigits = String(digit)
            showPad = true
            return .handled
        }
    }

    private func player(_ entry: LiveChannelEntry) -> some View {
        let generation = controller.generation
        return Group {
            if let replay = controller.replay {
                PlayerView(title: replay.title,
                           urlString: replay.urlString,
                           isLive: false)
                    .id("replay-" + replay.urlString)
            } else {
                livePlayer(entry, generation: generation)
            }
        }
        .overlay(alignment: .topTrailing) {
            channelBadge(entry).allowsHitTesting(false)
        }
        .overlay(alignment: .top) {
            bannerView.allowsHitTesting(false)
        }
        #if os(iOS)
        // 直播专属键（数字换台/回放/换线）也归到右边，
        // 竖排在频道徽章下方；上下台在播放器右侧「播放」类里。
        .overlay(alignment: .topTrailing) {
            controls(entry)
                .padding(.top, 58)
        }
        #else
        .overlay(alignment: .bottomLeading) { controls(entry) }
        #endif
        // 返回键压在最上层、常显：此前只在播放器控件浮层里，
        // 控件自动收起/被上层 overlay 盖住时点了没反应。
        // 直播层自己的 dismiss 直接回频道列表。
        .overlay(alignment: .topLeading) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 48)
                    .playerDropletCircle()
                    .contentShape(Circle())
            }
            .buttonStyle(.droplet)
            .padding(.leading, 14).padding(.top, 10)
            .accessibilityLabel("返回频道列表")
        }
    }

    private func livePlayer(_ entry: LiveChannelEntry,
                            generation: String) -> some View {
        PlayerView(
            title: "\(entry.number) · \(entry.name)",
            urlString: controller.currentURLString,
            isLive: true,
            onLiveChannelStep: { controller.stepChannel($0) },
            onRecoveryExhausted: { controller.autoSwitchLine() }
        )
        .id(generation)
    }

    private func channelBadge(_ entry: LiveChannelEntry) -> some View {
        Text(controller.replay != nil
             ? "\(entry.number) 台 · 回放中"
             : entry.lineCount > 1
             ? "\(entry.number) 台 · 线路 \(controller.lineIndex + 1)/\(entry.lineCount)"
             : "\(entry.number) 台")
            .font(.caption.bold())
            .foregroundStyle(.white)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .playerDropletCapsule()
            .padding(12)
    }

    /// 直播提示与播放页同一块小牌（C · 极简）：
    /// 半透明、短句、底部绿色进度光，自动消失。
    @ViewBuilder
    private var bannerView: some View {
        if !controller.banner.isEmpty {
            PlaybackNoticeBanner(message: controller.banner)
                .padding(.top, 108).padding(.horizontal)
                .transition(.move(edge: .top)
                    .combined(with: .opacity))
        }
    }

    @ViewBuilder
    private func controls(_ entry: LiveChannelEntry) -> some View {
        #if os(iOS)
        // 右侧竖排水滴胶囊：数字换台 / 回放 / 换线。
        // 上下台在播放器右侧「播放」分类里，不重复放。
        VStack(alignment: .trailing, spacing: 10) {
            liveSpecificButtons(entry)
        }
        .padding(.trailing, 12)
        #else
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                controlButton("上一台", systemImage: "chevron.up") {
                    controller.stepChannel(-1)
                }
                controlButton("下一台", systemImage: "chevron.down") {
                    controller.stepChannel(1)
                }
                liveSpecificButtons(entry)
            }
            .padding(14)
        }
        .focusSection()
        #endif
    }

    @ViewBuilder
    private func liveSpecificButtons(
        _ entry: LiveChannelEntry) -> some View {
        controlButton("数字换台", systemImage: "number.square") {
            padInitialDigits = ""
            showPad = true
        }
        if controller.replay != nil {
            controlButton("回到直播",
                          systemImage:
                            "dot.radiowaves.left.and.right") {
                controller.stopReplay()
            }
        } else {
            controlButton("回放",
                          systemImage: "clock.arrow.circlepath") {
                showReplay = true
            }
        }
        if entry.lineCount > 1 {
            Menu {
                ForEach(0..<entry.lineCount, id: \.self) { index in
                    Button {
                        controller.switchLineManually(index)
                    } label: {
                        if index == controller.lineIndex {
                            Label("线路 \(index + 1)",
                                  systemImage: "checkmark")
                        } else {
                            Text("线路 \(index + 1)")
                        }
                    }
                }
            } label: {
                Label("换线",
                      systemImage: "arrow.triangle.2.circlepath")
                    .font(.subheadline.bold())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .playerDropletCapsule()
            }
        }
    }

    private func controlButton(_ title: String, systemImage: String,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.subheadline.bold())
                .foregroundStyle(.white)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .playerDropletCapsule()
        }
        .buttonStyle(.droplet)
    }
}

// MARK: - 数字键盘（手机屏幕键盘 / tvOS 遥控点选都用它）

struct LiveNumberPadView: View {
    let entries: [LiveChannelEntry]
    var initialDigits = ""
    var onTune: (Int) -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var buffer = DigitTuningBuffer()
    @State private var errorText = ""
    @State private var seeded = false

    private var preview: LiveChannelEntry? {
        guard let value = buffer.value else { return nil }
        return LiveLineup.entry(number: value, in: entries)
    }

    var body: some View {
        VStack(spacing: 18) {
            Text("数字换台")
                .font(.title3.bold())
            VStack(spacing: 4) {
                Text(buffer.digits.isEmpty ? "—" : buffer.digits)
                    .font(.system(size: 52, weight: .black,
                                  design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Theme.amber)
                Text(preview.map { "\($0.number) · \($0.name)" }
                     ?? "共 \(entries.count) 个频道，输入编号")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if !errorText.isEmpty {
                    Text(errorText)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.red)
                }
            }
            .frame(minHeight: 104)

            VStack(spacing: 12) {
                ForEach([[1, 2, 3], [4, 5, 6], [7, 8, 9]], id: \.self) { row in
                    HStack(spacing: 12) {
                        ForEach(row, id: \.self) { digit in
                            padButton(String(digit)) { tap(digit) }
                        }
                    }
                }
                HStack(spacing: 12) {
                    padButton("删除", systemImage: "delete.left") {
                        buffer.deleteLast()
                        errorText = ""
                    }
                    padButton("0") { tap(0) }
                    padButton("确定", systemImage: "checkmark") { submit() }
                }
            }
            Button("取消") { dismiss() }
                .font(.body.weight(.semibold))
        }
        .padding(24)
        #if os(iOS)
        .presentationDetents([.medium, .large])
        #endif
        .onAppear {
            guard !seeded else { return }
            seeded = true
            for character in initialDigits {
                if let digit = Int(String(character)) {
                    buffer.append(digit, channelCount: entries.count)
                }
            }
        }
        // 输满位数自动跳台（电视习惯），留 0.6 秒看清频道名。
        .task(id: buffer.digits) {
            guard buffer.isReadyToTune(channelCount: entries.count)
            else { return }
            try? await Task.sleep(for: .milliseconds(600))
            if buffer.isReadyToTune(channelCount: entries.count) {
                submit()
            }
        }
        .focusable()
        .onKeyPress(characters: .decimalDigits) { press in
            guard let digit = Int(press.characters) else { return .ignored }
            tap(digit)
            return .handled
        }
        .onKeyPress(.delete) {
            buffer.deleteLast()
            errorText = ""
            return .handled
        }
        .onKeyPress(.return) {
            submit()
            return .handled
        }
    }

    private func padButton(_ title: String, systemImage: String? = nil,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if let systemImage {
                    Label(title, systemImage: systemImage)
                        .font(.title3.bold())
                } else {
                    Text(title)
                        .font(.system(size: 30, weight: .bold,
                                      design: .rounded))
                        .monospacedDigit()
                }
            }
            .frame(width: 92, height: 62)
            .background(Color.primary.opacity(0.06),
                        in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16)
                .strokeBorder(Theme.amber.opacity(0.45), lineWidth: 1.2))
        }
        .buttonStyle(.droplet)
    }

    private func tap(_ digit: Int) {
        if buffer.append(digit, channelCount: entries.count) {
            errorText = ""
        } else if !buffer.digits.isEmpty {
            errorText = "没有这个频道，共 \(entries.count) 个"
        }
    }

    private func submit() {
        guard let value = buffer.value,
              LiveLineup.entry(number: value, in: entries) != nil,
              onTune(value) else {
            errorText = "没有这个频道，共 \(entries.count) 个"
            return
        }
        dismiss()
    }
}
