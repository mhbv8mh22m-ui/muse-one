import AVFoundation
import Foundation

/// 助手语音：要像正常人聊天，不要播音腔、不要机器人逐字念。
///
/// 两条路，优先真人感：
/// 1. 神经语音（真人感）：他已在设置里填了 AI 接口时，借同一把 Key
///    调服务商的语音合成（千问 Qwen-TTS / OpenAI gpt-4o-mini-tts marin 声线 /
///    兼容中转的 /audio/speech），带真人对话的语气指令；
///    聊天模型没有语音时可单独填一把语音密钥。
///    这是和真人对话最接近的一档，系统音色再调也到不了。
/// 2. 系统语音兜底：没填 Key、服务商不支持语音（DeepSeek/Gemini）、
///    或网络失败时自动落回。兜底也按聊天感调：音调贴回原声
///    （逐句大幅改音调最像机器人）、语速回到正常说话速度、
///    短句合并成一口气说完（逐句断开重起调就是播音腔的来源）、
///    书面语先改成口语再念。
enum VoiceStyle: String, CaseIterable, Identifiable {
    case gentle, natural, lively
    var id: String { rawValue }
    var label: String {
        switch self {
        case .gentle: return "温和"
        case .natural: return "自然"
        case .lively: return "活泼"
        }
    }
    /// 基础语速：正常人聊天速度。太慢就成播音员念稿。
    var baseRate: Float {
        switch self {
        case .gentle: return 0.455
        case .natural: return 0.485
        case .lively: return 0.515
        }
    }
    /// 音调贴着原声：系统音色一改音调就带电子味，只留一点点性格。
    var basePitch: Float {
        switch self {
        case .gentle: return 0.985
        case .natural: return 1.0
        case .lively: return 1.015
        }
    }
    var emotionScale: Float {
        switch self {
        case .gentle: return 0.7
        case .natural: return 1.0
        case .lively: return 1.3
        }
    }
    /// 神经语音的语速倍率。
    var neuralSpeed: Double {
        switch self {
        case .gentle: return 0.96
        case .natural: return 1.0
        case .lively: return 1.04
        }
    }
    static var current: VoiceStyle {
        VoiceStyle(rawValue: UserDefaults.standard
            .string(forKey: "aiVoiceStyle") ?? "") ?? .natural
    }
}

enum SpeechEmotion: Equatable {
    case warm, question, excited, comfort, apologetic, suspense
}

struct SpeechSegment: Equatable {
    var text: String
    var emotion: SpeechEmotion
    var rate: Float
    var pitch: Float
    var volume: Float
    var delayBefore: TimeInterval
}

/// 纯逻辑：文本 -> 朗读计划，可单测。
enum SpeechProsodyPlanner {
    /// 一口气能说完的长度：短句合并进同一段，语调连贯；
    /// 只有攒够这么长才换气断开。
    static let breathLength = 132

    static func plan(_ raw: String,
                     style: VoiceStyle = .natural) -> [SpeechSegment] {
        var text = spokenText(raw)
        var truncated = false
        if text.count > 650 {
            let head = String(text.prefix(650))
            if let cut = head.lastIndex(where: { "。！？!?".contains($0) }) {
                text = String(head[...cut])
            } else {
                text = head
            }
            truncated = true
        }
        var sentences = splitSentences(text)
        if truncated {
            sentences.append("剩下的，我写在上面了。")
        }
        // 合并短句：一句一个 utterance 会每句重新起调、句间硬停，
        // 听起来就是一字一顿的播音腔。合并后系统自己处理句内停顿，
        // 语调像真人一口气说完一段话。
        var chunks: [[String]] = []
        for sentence in sentences {
            if var last = chunks.last,
               last.joined().count + sentence.count <= breathLength {
                last.append(sentence)
                chunks[chunks.count - 1] = last
            } else {
                chunks.append([sentence])
            }
        }
        return chunks.enumerated().map { index, chunk in
            let emotions = chunk.map { emotion(of: $0) }
            // 情绪取这一口气里最明显的那句（安慰/兴奋优先于平淡）。
            let dominant = emotions.first { $0 != .warm } ?? .warm
            var rate = style.baseRate
            var pitch = style.basePitch
            var volume: Float = 0.92
            let scale = style.emotionScale
            // 只微动语速、音量和音调。大幅改调会有电子味，
            // 完全不动又像念稿；这里控制在人耳只感到情绪、
            // 听不出变调的范围。
            switch dominant {
            case .warm:
                break
            case .question:
                rate -= 0.004 * scale
                pitch += 0.008 * scale
            case .excited:
                rate += 0.012 * scale; volume = 0.95
                pitch += 0.012 * scale
            case .comfort:
                rate -= 0.02 * scale; volume = 0.89
                pitch -= 0.018 * scale
            case .apologetic:
                rate -= 0.012 * scale; volume = 0.91
                pitch -= 0.01 * scale
            case .suspense:
                rate -= 0.012 * scale; volume = 0.91
                pitch -= 0.008 * scale
            }
            return SpeechSegment(
                text: chunk.joined(),
                emotion: dominant,
                rate: min(max(rate, 0.4), 0.58),
                pitch: min(max(pitch, 0.9), 1.15),
                volume: volume,
                delayBefore: index == 0 ? 0 : 0.14)
        }
    }

    static func emotion(of sentence: String) -> SpeechEmotion {
        let comfortWords = ["别难过", "别担心", "没事", "慢慢来", "辛苦了",
                            "累了", "休息", "抱抱", "心疼", "不容易", "放松"]
        let apologyWords = ["对不起", "抱歉", "我的错", "弄错了", "搞砸"]
        let excitedWords = ["太好了", "找到了", "成功", "装上了", "恭喜",
                            "厉害", "绝了", "好耶", "终于"]
        if comfortWords.contains(where: sentence.contains) { return .comfort }
        if apologyWords.contains(where: sentence.contains) {
            return .apologetic
        }
        if sentence.hasSuffix("？") || sentence.hasSuffix("?")
            || sentence.contains("吗？") || sentence.contains("呢？") {
            return .question
        }
        if sentence.hasSuffix("！") || sentence.hasSuffix("!")
            || excitedWords.contains(where: sentence.contains) {
            return .excited
        }
        if sentence.contains("…") || sentence.contains("其实") {
            return .suspense
        }
        return .warm
    }

    /// 流式回复里已说完的句子：边生成边念，不等整段写完，
    /// 这是 ChatGPT 语音那种「马上接话」感的关键。
    /// 返回可朗读的完整句和还没说完的尾巴。
    static func completedSentences(_ text: String)
        -> (ready: [String], remainder: String) {
        var ready: [String] = []
        var current = ""
        for ch in text {
            current.append(ch)
            // 不再一句一念：短句先攒到一口气的长度再开口。
            // 逐句单独合成会每句重新起调、句尾硬收，
            // 正是系统音色听着像机器人念稿的主要原因。
            if "。！？!?\n".contains(ch),
               current.trimmingCharacters(in: .whitespacesAndNewlines)
                   .count >= 22 {
                ready.append(current)
                current = ""
            }
        }
        // 一直没有句号的长句：攒够长度就在逗号处先开口。
        if current.count >= 52,
           let cut = current.lastIndex(where: { "，、".contains($0) }) {
            ready.append(String(current[...cut]))
            current = String(current[current.index(after: cut)...])
        }
        return (ready, current)
    }

    /// 按句末标点切句；过长的句子在逗号处再切，留换气口。
    static func splitSentences(_ text: String) -> [String] {
        var result: [String] = []
        var current = ""
        for ch in text {
            if ch == "\n" {
                if !current.trimmingCharacters(in: .whitespaces).isEmpty {
                    result.append(current)
                }
                current = ""
                continue
            }
            current.append(ch)
            if "。！？!?；;".contains(ch)
                || (ch == "…" && current.count > 6) {
                result.append(current)
                current = ""
            } else if current.count >= 58, "，、：".contains(ch) {
                result.append(current)
                current = ""
            }
        }
        if !current.trimmingCharacters(in: .whitespaces).isEmpty {
            result.append(current)
        }
        return result
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// 书面回复先改成口语再念：客服腔的词换成朋友聊天的话。
    static func spokenText(_ raw: String) -> String {
        var text = normalize(raw)
        let colloquial: [(String, String)] = [
            ("为您", "给你"), ("您", "你"),
            ("请稍等", "稍等我一下"), ("请稍候", "稍等我一下"),
            ("正在为你", "我正在给你"), ("已为你", "已经给你"),
            ("为您推荐", "给你推荐"), ("为你推荐", "给你推荐"),
            ("以下是", "我给你找了这些，"),
            ("如需", "要是想"), ("即可", "就行"),
            ("进行播放", "播放"), ("进行搜索", "搜一下"),
            ("非常抱歉", "不好意思"), ("十分感谢", "谢谢你"),
        ]
        for (from, to) in colloquial {
            text = text.replacingOccurrences(of: from, with: to)
        }
        // 念出来别带书面符号：书名号/引号去掉，分号冒号换成停顿，
        // 括号里的补充说明不念（念出来最像读稿）。
        text = regexReplace(text, pattern: "（[^）]*）", template: "")
        text = regexReplace(text, pattern: "\\([^)]*\\)", template: "")
        for mark in ["《", "》", "「", "」", "『", "』", "\u{201C}", "\u{201D}"] {
            text = text.replacingOccurrences(of: mark, with: "")
        }
        text = text
            .replacingOccurrences(of: "；", with: "。")
            .replacingOccurrences(of: ";", with: "。")
            .replacingOccurrences(of: "：", with: "，")
            .replacingOccurrences(of: ":", with: "，")
        text = regexReplace(text, pattern: "，{2,}", template: "，")
        text = regexReplace(text, pattern: "。{2,}", template: "。")
        // 感叹号会让系统音色突然拔高、发尖；聊天里压成句号，
        // 情绪交给语速和上下文。省略号改成自然停顿，
        // 顿号改逗号，避免一字一顿地报菜名。
        text = text
            .replacingOccurrences(of: "！", with: "。")
            .replacingOccurrences(of: "!", with: "。")
            .replacingOccurrences(of: "…", with: "，")
            .replacingOccurrences(of: "、", with: "，")
        text = regexReplace(text, pattern: "，{2,}", template: "，")
        text = regexReplace(text, pattern: "，。", template: "。")
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 把书面文本洗成适合朗读的口语。
    static func normalize(_ raw: String) -> String {
        var text = raw
        text = regexReplace(text, pattern: "!\\[[^\\]]*\\]\\([^)]*\\)",
                            template: "")
        text = regexReplace(text, pattern: "\\[([^\\]]+)\\]\\([^)]*\\)",
                            template: "$1")
        text = regexReplace(text, pattern: "https?://\\S+", template: "")
        text = regexReplace(text, pattern: "[Ss](\\d+)[Ee](\\d+)",
                            template: "第$1季第$2集")
        text = regexReplace(text, pattern: "(\\d+(?:\\.\\d+)?)\\s*%",
                            template: "百分之$1")
        text = regexReplace(text, pattern: "(?m)^\\s*[-•·]\\s*",
                            template: "")
        text = regexReplace(text, pattern: "(?m)^\\s*\\d+[.、)]\\s*",
                            template: "")
        for symbol in ["*", "#", "`", ">", "_"] {
            text = text.replacingOccurrences(of: symbol, with: "")
        }
        text = text
            .replacingOccurrences(of: "——", with: "，")
            .replacingOccurrences(of: "--", with: "，")
            .replacingOccurrences(of: "...", with: "…")
            .replacingOccurrences(of: "~", with: "到")
            .replacingOccurrences(of: "&", with: "和")
            .replacingOccurrences(of: "／", with: "、")
            .replacingOccurrences(of: "/", with: "、")
        text = String(String.UnicodeScalarView(
            text.unicodeScalars.filter { !$0.properties.isEmojiPresentation }))
        text = regexReplace(text, pattern: "([！!？?])\\1+", template: "$1")
        text = regexReplace(text, pattern: "[ \\t]+", template: " ")
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func regexReplace(_ text: String, pattern: String,
                                     template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return text
        }
        return regex.stringByReplacingMatches(
            in: text,
            range: NSRange(text.startIndex..., in: text),
            withTemplate: template)
    }
}

// MARK: - 神经语音（真人感）

/// 用他已填的 AI 接口合成真人感语音。纯逻辑部分可单测。
enum NeuralVoiceProvider: Equatable {
    case qwen        // 阿里百炼 Qwen-TTS，原生接口
    case openAIStyle // OpenAI 及兼容中转的 /audio/speech

    /// 哪些服务商有语音合成。DeepSeek、Gemini 没有，别白等一轮超时。
    static func detect(endpoint: String) -> NeuralVoiceProvider? {
        guard let host = URL(string: endpoint)?.host?.lowercased() else {
            return nil
        }
        if host.contains("dashscope") { return .qwen }
        if host.contains("deepseek") || host.contains("googleapis") {
            return nil
        }
        return .openAIStyle
    }

    var label: String {
        switch self {
        case .qwen: return "千问自然语音"
        case .openAIStyle: return "OpenAI 自然语音"
        }
    }

    /// 语气指令：照真人语音对话的样子说，不是朗读。
    static func instructions(style: VoiceStyle,
                             emotion: SpeechEmotion) -> String {
        var text = "用母语普通话自然地说话，像和朋友面对面聊天，"
            + "贴近麦克风、放松亲近。不要播音腔，不要客服腔，"
            + "不要逐字念稿，也不要表演。语速比朗读稍慢，"
            + "句子之间自然停顿、换气，重要词轻轻重读，"
            + "句尾语调自然落下，问句只在结尾轻轻上扬。"
            + "带一点真实的笑意和呼吸感，情绪克制，像真人随口说出来。"
            + "片名和数字说清楚，但不要一字一顿。"
        switch style {
        case .gentle: text += "声音再放轻、放慢一点，温柔些。"
        case .natural: break
        case .lively: text += "稍微活泼一点，有精神，但别喊。"
        }
        switch emotion {
        case .comfort: text += "对方有点累，语气放软、慢一点，像安慰人。"
        case .excited: text += "这是好消息，开心一点，但别喊。"
        case .question: text += "这是在问对方，尾音自然上扬。"
        case .apologetic: text += "这是在道歉，诚恳一点，放慢。"
        case .suspense: text += "留一点悬念，稍稍压低声音。"
        case .warm: break
        }
        return text
    }

    /// OpenAI 语音地址：聊天地址不管是 /chat/completions、/responses
    /// 还是服务器根地址，都拼到 /audio/speech。
    /// （旧版只认 chat 地址，Responses 用户其实一直落回系统音色。）
    static func speechEndpoint(from endpoint: String) -> String? {
        var base = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        for suffix in ["/chat/completions", "/responses", "/audio/speech"]
        where base.hasSuffix(suffix) {
            base = String(base.dropLast(suffix.count))
            break
        }
        while base.hasSuffix("/") { base = String(base.dropLast()) }
        guard URL(string: base)?.host != nil else { return nil }
        return base + "/audio/speech"
    }
}

enum NeuralVoiceError: Error {
    case unsupported, http(Int), empty, badResponse
}

/// 自然语音来源：可以跟随助手接口，也可以单独接一家语音。
/// 聊天用 DeepSeek（没有语音合成）时，单独填 OpenAI/千问语音密钥，
/// 就能听到接近 ChatGPT 语音的自然对话声，不用换聊天模型。
enum NaturalVoiceSource: String, CaseIterable, Identifiable {
    case follow, openAI, qwen, system
    var id: String { rawValue }
    var label: String {
        switch self {
        case .follow: return "跟随助手"
        case .openAI: return "OpenAI 自然语音"
        case .qwen: return "千问自然语音"
        case .system: return "系统音色"
        }
    }
    static var current: NaturalVoiceSource {
        NaturalVoiceSource(rawValue: UserDefaults.standard
            .string(forKey: "aiNaturalVoiceSource") ?? "") ?? .follow
    }
}

struct NaturalVoiceConfig {
    var provider: NeuralVoiceProvider
    var apiKey: String
    var endpoint: String
}

/// 真正发声：优先自然语音，失败自动落回系统语音，全应用共用一个。
/// 支持排队朗读：流式回复一句一句进来，依次说，不互相打断；
/// speak() 是打断重说，enqueue() 是排队接着说。
@MainActor
final class EmotionalSpeech: NSObject, ObservableObject {
    static let shared = EmotionalSpeech()
    private let synthesizer = AVSpeechSynthesizer()
    private var player: AVAudioPlayer?
    private var generation = 0
    private var queue: [(text: String, style: VoiceStyle,
                         forceNeural: Bool, coalesce: Bool,
                         forceSystem: Bool)] = []
    private var processing = false
    private var systemContinuation: CheckedContinuation<Void, Never>?
    private var systemUtterance: AVSpeechUtterance?
    private var playerContinuation: CheckedContinuation<Void, Never>?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    nonisolated static let systemVoiceKey = "aiSystemVoiceIdentifier"

    /// 设备上可用的中文音色，按自然程度排序。
    /// 不缓存：他在系统设置里下载了增强音色后，
    /// 回到 App 立刻能选到，不用重启。
    var systemVoiceOptions: [AVSpeechSynthesisVoice] {
        var seen = Set<String>()
        return AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix("zh") }
            .filter { seen.insert($0.identifier).inserted }
            .sorted { score($0) > score($1) }
    }

    /// 当前内置音色：他选过就用他选的，没选自动挑最好的。
    /// 默认音色多半是紧凑版，最像机器人。
    var bestVoice: AVSpeechSynthesisVoice? {
        let options = systemVoiceOptions
        if let chosen = UserDefaults.standard
            .string(forKey: Self.systemVoiceKey),
           let voice = options.first(where: { $0.identifier == chosen }) {
            return voice
        }
        return options.first
            ?? AVSpeechSynthesisVoice(language: "zh-CN")
    }

    static func systemVoiceQualityLabel(
        _ voice: AVSpeechSynthesisVoice) -> String {
        switch voice.quality {
        case .premium: return "优质"
        case .enhanced: return "增强"
        default: return "普通"
        }
    }

    private func score(_ voice: AVSpeechSynthesisVoice) -> Int {
        var value = 0
        if voice.language == "zh-CN" { value += 30 }
        else if voice.language == "zh-Hans-CN" { value += 28 }
        switch voice.quality {
        case .premium: value += 60
        case .enhanced: value += 40
        default: break
        }
        let lowered = voice.name.lowercased()
        let identifier = voice.identifier.lowercased()
        if lowered.contains("siri") || identifier.contains("siri") {
            value += 18
        }
        // 搞怪/个人声音不适合当助手默认音色。
        if lowered.contains("novelty") || lowered.contains("personal")
            || identifier.contains("novelty") {
            value -= 100
        }
        // 紧凑版最像机器人，明确排到最后。
        if identifier.contains("compact") { value -= 35 }
        return value
    }

    // MARK: 自然语音配置

    private var aiEndpoint: String {
        UserDefaults.standard.string(forKey: "aiEndpoint")
            ?? AIModelPreset.recommended.endpoint
    }
    private var aiKey: String {
        AIConnection.usesAPIKey ? AIKeyStore.load() : ""
    }
    var neuralEnabled: Bool {
        UserDefaults.standard.object(forKey: "aiNeuralVoice") as? Bool ?? true
    }

    var voiceName: String {
        UserDefaults.standard.string(forKey: "aiNaturalVoiceName") ?? "marin"
    }
    /// OpenAI 音色：marin/cedar 是官方推荐的最高质量档，
    /// 也是 ChatGPT 语音同系的自然声线。
    var openAIVoice: String {
        ["marin", "cedar", "coral", "sage"].contains(voiceName)
            ? voiceName : "marin"
    }
    var qwenVoice: String {
        ["Serena", "Cherry", "Ethan"].contains(voiceName)
            ? voiceName : "Serena"
    }
    static func voiceDisplayName(_ name: String) -> String {
        switch name {
        case "marin": return "自然女声"
        case "cedar": return "自然男声"
        case "coral": return "温暖女声"
        case "sage": return "平静女声"
        case "Serena": return "温柔女声"
        case "Cherry": return "阳光女声"
        case "Ethan": return "温暖男声"
        default: return name
        }
    }

    var naturalConfig: NaturalVoiceConfig? {
        guard neuralEnabled else { return nil }
        switch NaturalVoiceSource.current {
        case .system:
            return nil
        case .follow:
            guard !aiKey.isEmpty,
                  let provider = NeuralVoiceProvider.detect(
                    endpoint: aiEndpoint) else { return nil }
            return NaturalVoiceConfig(provider: provider, apiKey: aiKey,
                                      endpoint: aiEndpoint)
        case .openAI:
            // 单独语音密钥优先；聊天本身就是 OpenAI 时共用一把。
            let key = AIKeyStore.loadVoiceKey()
            let fallback = aiEndpoint.contains("openai.com") ? aiKey : ""
            let useKey = key.isEmpty ? fallback : key
            guard !useKey.isEmpty else { return nil }
            return NaturalVoiceConfig(
                provider: .openAIStyle, apiKey: useKey,
                endpoint: "https://api.openai.com/v1")
        case .qwen:
            let key = AIKeyStore.loadVoiceKey()
            let fallback = aiEndpoint.contains("dashscope") ? aiKey : ""
            let useKey = key.isEmpty ? fallback : key
            guard !useKey.isEmpty else { return nil }
            return NaturalVoiceConfig(
                provider: .qwen, apiKey: useKey,
                endpoint: "https://dashscope.aliyuncs.com/compatible-mode/v1")
        }
    }

    /// 设置页显示当前发声方式，听不到自然语音时一眼知道差在哪。
    var voiceDescription: String {
        if let config = naturalConfig {
            let voice = config.provider == .qwen ? qwenVoice : openAIVoice
            return "\(config.provider.label) · "
                + Self.voiceDisplayName(voice)
        }
        if neuralEnabled, NaturalVoiceSource.current != .system {
            if NaturalVoiceSource.current == .follow,
               NeuralVoiceProvider.detect(endpoint: aiEndpoint) == nil,
               !aiKey.isEmpty {
                return "当前模型无语音 · 系统音色"
            }
            return "未填语音密钥 · 系统音色"
        }
        guard let voice = bestVoice else { return "系统音色" }
        return "\(voice.name) · "
            + Self.systemVoiceQualityLabel(voice)
    }

    // MARK: 发声（排队 + 打断）

    /// 打断正在说的，立刻说这一句。
    func speak(_ text: String, style: VoiceStyle = .current,
               forceNeural: Bool = false,
               forceSystem: Bool = false) {
        stop()
        enqueue(text, style: style, forceNeural: forceNeural,
                coalesce: false, forceSystem: forceSystem)
    }

    /// 排队接着说：流式回复逐句进来时用，不打断上一句。
    func enqueue(_ text: String, style: VoiceStyle = .current,
                 forceNeural: Bool = false,
                 coalesce: Bool = true,
                 forceSystem: Bool = false) {
        let spoken = SpeechProsodyPlanner.spokenText(text)
        guard !spoken.isEmpty else { return }
        queue.append((spoken, style, forceNeural, coalesce,
                      forceSystem))
        guard !processing else { return }
        processing = true
        let gen = generation
        Task { [weak self] in
            guard let self else { return }
            while gen == self.generation, !self.queue.isEmpty {
                var item = self.queue.removeFirst()
                // 流式回复的短句先等一小会儿，把紧跟着来的
                // 下一句并成一口气再念。只等 0.35 秒，
                // 换来的是语调连贯，不再一句一顿。
                if item.coalesce, item.text.count < 72 {
                    try? await Task.sleep(
                        nanoseconds: 350_000_000)
                    guard gen == self.generation else { return }
                }
                while item.coalesce, item.text.count < 96,
                      let next = self.queue.first,
                      next.style == item.style,
                      next.forceNeural == item.forceNeural,
                      next.forceSystem == item.forceSystem {
                    item.text += next.text
                    self.queue.removeFirst()
                }
                await self.speakOne(item.text, style: item.style,
                                    forceNeural: item.forceNeural,
                                    forceSystem: item.forceSystem,
                                    generation: gen)
            }
            if gen == self.generation {
                self.processing = false
                self.deactivateSession()
            }
        }
    }

    func stop() {
        generation += 1
        queue = []
        processing = false
        player?.stop()
        player = nil
        synthesizer.stopSpeaking(at: .immediate)
        resumeSystem()
        resumePlayer()
    }

    private func speakOne(_ spoken: String, style: VoiceStyle,
                          forceNeural: Bool, forceSystem: Bool,
                          generation gen: Int) async {
        guard !forceSystem, let config = naturalConfig,
              forceNeural || !inCooldown(config) else {
            await speakSystem(spoken, style: style)
            return
        }
        do {
            let data = try await synthesizeNeural(
                config: config, text: spoken, style: style)
            guard gen == generation else { return }
            try await play(data)
        } catch {
            guard gen == generation else { return }
            // 合成失败（没开通语音/额度/网络）：记冷却，落回系统音色，
            // 不能让助手哑掉，也不能每句都先等一轮失败。
            markCooldown(config)
            await speakSystem(spoken, style: style)
        }
    }

    private func speakSystem(_ spoken: String,
                             style: VoiceStyle) async {
        activateSession()
        for segment in SpeechProsodyPlanner.plan(spoken, style: style) {
            let utterance = AVSpeechUtterance(string: segment.text)
            utterance.voice = bestVoice
            utterance.rate = segment.rate
            utterance.pitchMultiplier = segment.pitch
            utterance.volume = segment.volume
            utterance.preUtteranceDelay = segment.delayBefore
            await withCheckedContinuation { continuation in
                systemContinuation = continuation
                systemUtterance = utterance
                synthesizer.speak(utterance)
            }
        }
    }

    private func play(_ data: Data) async throws {
        activateSession()
        let audioPlayer = try AVAudioPlayer(data: data)
        audioPlayer.delegate = self
        audioPlayer.prepareToPlay()
        player = audioPlayer
        await withCheckedContinuation { continuation in
            playerContinuation = continuation
            if !audioPlayer.play() { resumePlayer() }
        }
        if player === audioPlayer { player = nil }
    }

    private func activateSession() {
        #if !os(tvOS)
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio,
                                 options: [.duckOthers])
        try? session.setActive(true)
        #endif
    }

    private func deactivateSession() {
        #if !os(tvOS)
        // 正在放视频时别停用会话（会把视频声音一起掐掉/
        // 路由打回扬声器），把类别还给播放即可。
        if UserDefaults.standard.bool(forKey: "musePlayerActive") {
            AudioRoute.activatePlayback()
        } else {
            try? AVAudioSession.sharedInstance()
                .setActive(false, options: .notifyOthersOnDeactivation)
        }
        #endif
    }

    private func resumeSystem() {
        systemContinuation?.resume()
        systemContinuation = nil
        systemUtterance = nil
    }

    private func resumePlayer() {
        playerContinuation?.resume()
        playerContinuation = nil
    }

    // MARK: 失败冷却（同一配置半小时内不重复白等）

    private func cooldownKey(_ config: NaturalVoiceConfig) -> String {
        let host = URL(string: config.endpoint)?.host ?? config.endpoint
        return "aiNeuralVoiceCooldown.\(config.provider.label).\(host)"
    }
    private func inCooldown(_ config: NaturalVoiceConfig) -> Bool {
        let until = UserDefaults.standard.double(forKey: cooldownKey(config))
        return Date().timeIntervalSince1970 < until
    }
    private func markCooldown(_ config: NaturalVoiceConfig) {
        UserDefaults.standard.set(
            Date().timeIntervalSince1970 + 1800,
            forKey: cooldownKey(config))
    }

    // MARK: 合成请求

    private func synthesizeNeural(config: NaturalVoiceConfig,
                                  text: String,
                                  style: VoiceStyle) async throws -> Data {
        var input = text
        if input.count > 600 {
            let head = String(input.prefix(600))
            if let cut = head.lastIndex(where: { "。！？!?".contains($0) }) {
                input = String(head[...cut]) + "剩下的，我写在上面了。"
            } else {
                input = head
            }
        }
        let emotion = SpeechProsodyPlanner.splitSentences(input)
            .map { SpeechProsodyPlanner.emotion(of: $0) }
            .first { $0 != .warm } ?? .warm
        switch config.provider {
        case .qwen:
            return try await synthesizeQwen(
                text: input, style: style, emotion: emotion,
                apiKey: config.apiKey)
        case .openAIStyle:
            return try await synthesizeOpenAIStyle(
                text: input, style: style, emotion: emotion,
                endpoint: config.endpoint, apiKey: config.apiKey)
        }
    }

    private func postJSON(url: URL, body: [String: Any], apiKey: String,
                          timeout: TimeInterval = 20) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw NeuralVoiceError.badResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            throw NeuralVoiceError.http(http.statusCode)
        }
        return data
    }

    /// 千问自然语音：优先带语气指令的 instruct 模型（能压播音腔），
    /// 账号没开通时退回普通模型，至少还是真人感音色。
    private func synthesizeQwen(text: String, style: VoiceStyle,
                                emotion: SpeechEmotion,
                                apiKey: String) async throws -> Data {
        do {
            return try await qwenRequest(
                model: "qwen3-tts-instruct-flash", text: text,
                voice: qwenVoice,
                instructions: NeuralVoiceProvider.instructions(
                    style: style, emotion: emotion),
                apiKey: apiKey)
        } catch NeuralVoiceError.http(let code) where code == 400 || code == 404 {
            return try await qwenRequest(
                model: "qwen3-tts-flash", text: text, voice: qwenVoice,
                instructions: nil, apiKey: apiKey)
        }
    }

    private func qwenRequest(model: String, text: String, voice: String,
                             instructions: String?,
                             apiKey: String) async throws -> Data {
        guard let url = URL(string:
            "https://dashscope.aliyuncs.com/api/v1/services/aigc/multimodal-generation/generation")
        else { throw NeuralVoiceError.unsupported }
        var input: [String: Any] = [
            "text": text,
            "voice": voice,
            "language_type": "Chinese",
        ]
        if let instructions { input["instructions"] = instructions }
        let body: [String: Any] = ["model": model, "input": input]
        let data = try await postJSON(url: url, body: body, apiKey: apiKey)
        guard let json = try JSONSerialization.jsonObject(with: data)
                as? [String: Any],
              let output = json["output"] as? [String: Any],
              let audio = output["audio"] as? [String: Any] else {
            throw NeuralVoiceError.badResponse
        }
        if let urlText = audio["url"] as? String,
           let audioURL = URL(string: urlText) {
            let (audioData, response) = try await URLSession.shared
                .data(from: audioURL)
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  !audioData.isEmpty else {
                throw NeuralVoiceError.empty
            }
            return audioData
        }
        if let base64 = audio["data"] as? String,
           let audioData = Data(base64Encoded: base64),
           !audioData.isEmpty {
            return audioData
        }
        throw NeuralVoiceError.empty
    }

    /// OpenAI / 兼容中转：gpt-4o-mini-tts + marin 自然声线 + 语气指令，
    /// 这是目前最接近 ChatGPT 语音的一档。
    private func synthesizeOpenAIStyle(text: String, style: VoiceStyle,
                                       emotion: SpeechEmotion,
                                       endpoint: String,
                                       apiKey: String) async throws -> Data {
        guard let speechEndpoint = NeuralVoiceProvider.speechEndpoint(
                from: endpoint),
              let url = URL(string: speechEndpoint) else {
            throw NeuralVoiceError.unsupported
        }
        let body: [String: Any] = [
            "model": "gpt-4o-mini-tts",
            "voice": openAIVoice,
            "input": text,
            "instructions": NeuralVoiceProvider.instructions(
                style: style, emotion: emotion),
            "response_format": "mp3",
            "speed": style.neuralSpeed,
        ]
        let data = try await postJSON(url: url, body: body, apiKey: apiKey)
        guard data.count > 1024 else { throw NeuralVoiceError.empty }
        return data
    }
}

extension EmotionalSpeech: AVAudioPlayerDelegate {
    nonisolated func audioPlayerDidFinishPlaying(
        _ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.resumePlayer() }
    }
}

extension EmotionalSpeech: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer,
        didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            if self.systemUtterance === utterance { self.resumeSystem() }
        }
    }

    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer,
        didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in
            if self.systemUtterance === utterance { self.resumeSystem() }
        }
    }
}
