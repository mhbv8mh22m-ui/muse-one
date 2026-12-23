import AVFoundation
import Foundation

/// 助手语音：不再拿默认音色、固定语速把整段文字一口气念完。
///
/// 三件事一起改，听感才像人说话：
/// 1. 选设备上质量最高的中文音色（Premium > Enhanced > 普通），
///    而不是 `AVSpeechSynthesisVoice(language:)` 拿到的紧凑版默认音色；
/// 2. 按句切分，逐句判断情绪（疑问上扬、感叹提速、安慰放慢压低），
///    句间留真人换气停顿，长句在逗号处喘气；
/// 3. 朗读前把 Markdown/表情/链接/符号洗成口语，免得念出「星号」「链接」。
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
    /// 基础语速（系统默认 0.5，中文对话稍慢一点才不赶）。
    var baseRate: Float {
        switch self {
        case .gentle: return 0.45
        case .natural: return 0.48
        case .lively: return 0.51
        }
    }
    var basePitch: Float {
        switch self {
        case .gentle: return 0.98
        case .natural: return 1.02
        case .lively: return 1.08
        }
    }
    /// 情绪起伏幅度：温和收着点，活泼放开点。
    var emotionScale: Float {
        switch self {
        case .gentle: return 0.7
        case .natural: return 1.0
        case .lively: return 1.35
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

/// 纯逻辑：文本 -> 带情绪语调的朗读计划，可单测。
enum SpeechProsodyPlanner {
    static func plan(_ raw: String,
                     style: VoiceStyle = .natural) -> [SpeechSegment] {
        var text = normalize(raw)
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
        return sentences.enumerated().map { index, sentence in
            let emotion = emotion(of: sentence)
            var rate = style.baseRate
            var pitch = style.basePitch
            var volume: Float = 0.96
            let scale = style.emotionScale
            switch emotion {
            case .warm:
                break
            case .question:
                rate -= 0.01 * scale; pitch += 0.06 * scale
            case .excited:
                rate += 0.03 * scale; pitch += 0.08 * scale; volume = 1.0
            case .comfort:
                rate -= 0.04 * scale; pitch -= 0.04 * scale; volume = 0.88
            case .apologetic:
                rate -= 0.03 * scale; pitch -= 0.02 * scale; volume = 0.92
            case .suspense:
                rate -= 0.03 * scale; pitch -= 0.01 * scale; volume = 0.93
            }
            // 每句一点点不一样，免得像节拍器；幅度小到不夸张。
            let wobble = Float((index * 37) % 5 - 2) / 2 // -1...1
            rate += wobble * 0.008 * scale
            pitch += wobble * 0.015 * scale
            // 开头先轻轻起声，别一上来就顶满。
            if index == 0 { volume = min(volume, 0.94) }
            return SpeechSegment(
                text: sentence,
                emotion: emotion,
                rate: min(max(rate, 0.38), 0.58),
                pitch: min(max(pitch, 0.85), 1.25),
                volume: volume,
                delayBefore: delay(before: sentence, index: index,
                                   previous: index > 0
                                       ? sentences[index - 1] : nil))
        }
    }

    private static func delay(before sentence: String, index: Int,
                              previous: String?) -> TimeInterval {
        guard index > 0, let previous else { return 0.05 }
        if previous.hasSuffix("？") || previous.hasSuffix("?") { return 0.3 }
        if previous.hasSuffix("！") || previous.hasSuffix("!") { return 0.22 }
        if previous.hasSuffix("…") { return 0.35 }
        if previous.hasSuffix("，") || previous.hasSuffix("、")
            || previous.hasSuffix("：") { return 0.09 }
        return 0.18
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

    /// 把书面文本洗成适合朗读的口语。
    static func normalize(_ raw: String) -> String {
        var text = raw
        // Markdown 链接只念文字，图片和裸链接不念。
        text = regexReplace(text, pattern: "!\\[[^\\]]*\\]\\([^)]*\\)",
                            template: "")
        text = regexReplace(text, pattern: "\\[([^\\]]+)\\]\\([^)]*\\)",
                            template: "$1")
        text = regexReplace(text, pattern: "https?://\\S+", template: "")
        // 季/集写法念成人话。
        text = regexReplace(text, pattern: "[Ss](\\d+)[Ee](\\d+)",
                            template: "第$1季第$2集")
        // 百分比语序。
        text = regexReplace(text, pattern: "(\\d+(?:\\.\\d+)?)\\s*%",
                            template: "百分之$1")
        // 列表符号换成停顿，标题/强调符号去掉。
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
        // 表情符号不念名字，直接去掉。
        text = String(String.UnicodeScalarView(
            text.unicodeScalars.filter { !$0.properties.isEmojiPresentation }))
        // 重复感叹/问号收成一个，语气靠语调不靠吼。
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

/// 真正发声的合成器：全应用共用一个，逐句排队朗读。
@MainActor
final class EmotionalSpeech: ObservableObject {
    static let shared = EmotionalSpeech()
    private let synthesizer = AVSpeechSynthesizer()
    private var cachedVoice: AVSpeechSynthesisVoice?

    /// 设备上最好的中文音色。默认音色多半是紧凑版，最像机器人；
    /// 用户在系统里下过增强/优质音色时优先用那个。
    var bestVoice: AVSpeechSynthesisVoice? {
        if let cachedVoice { return cachedVoice }
        let candidates = AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix("zh") }
        let best = candidates.max { score($0) < score($1) }
            ?? AVSpeechSynthesisVoice(language: "zh-CN")
        cachedVoice = best
        return best
    }

    private func score(_ voice: AVSpeechSynthesisVoice) -> Int {
        var value = 0
        if voice.language == "zh-CN" { value += 20 }
        switch voice.quality {
        case .premium: value += 40
        case .enhanced: value += 25
        default: break
        }
        if voice.name.localizedCaseInsensitiveContains("siri") { value += 15 }
        return value
    }

    /// 设置页显示当前音色，普通音色时他就知道可以去系统里下更好的。
    var voiceDescription: String {
        guard let voice = bestVoice else { return "系统音色" }
        let quality: String
        switch voice.quality {
        case .premium: quality = "优质"
        case .enhanced: quality = "增强"
        default: quality = "普通"
        }
        return "\(voice.name) · \(quality)"
    }

    func speak(_ text: String, style: VoiceStyle = .current) {
        let segments = SpeechProsodyPlanner.plan(text, style: style)
        guard !segments.isEmpty else { return }
        synthesizer.stopSpeaking(at: .immediate)
        for segment in segments {
            let utterance = AVSpeechUtterance(string: segment.text)
            utterance.voice = bestVoice
            utterance.rate = segment.rate
            utterance.pitchMultiplier = segment.pitch
            utterance.volume = segment.volume
            utterance.preUtteranceDelay = segment.delayBefore
            synthesizer.speak(utterance)
        }
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
    }
}
