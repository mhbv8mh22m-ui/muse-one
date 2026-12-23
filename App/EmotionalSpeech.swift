import AVFoundation
import Foundation

/// 助手语音：要像正常人聊天，不要播音腔、不要机器人逐字念。
///
/// 两条路，优先真人感：
/// 1. 神经语音（真人感）：他已在设置里填了 AI 接口时，借同一把 Key
///    调服务商的语音合成（千问 Qwen-TTS / OpenAI gpt-4o-mini-tts /
///    兼容中转的 /audio/speech），带「像朋友聊天」的语气指令。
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
        case .gentle: return 0.47
        case .natural: return 0.50
        case .lively: return 0.53
        }
    }
    /// 音调贴着原声：系统音色一改音调就带电子味，只留一点点性格。
    var basePitch: Float {
        switch self {
        case .gentle: return 0.99
        case .natural: return 1.0
        case .lively: return 1.03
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
        case .gentle: return 0.95
        case .natural: return 1.0
        case .lively: return 1.06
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
    static let breathLength = 90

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
            var volume: Float = 0.97
            let scale = style.emotionScale
            switch dominant {
            case .warm:
                break
            case .question:
                pitch += 0.03 * scale
            case .excited:
                rate += 0.02 * scale; pitch += 0.04 * scale; volume = 1.0
            case .comfort:
                rate -= 0.03 * scale; pitch -= 0.02 * scale; volume = 0.9
            case .apologetic:
                rate -= 0.02 * scale; pitch -= 0.01 * scale; volume = 0.93
            case .suspense:
                rate -= 0.02 * scale; volume = 0.94
            }
            // 每口气一点点不一样，免得像节拍器；幅度小到听不出电子味。
            let wobble = Float((index * 37) % 5 - 2) / 2 // -1...1
            rate += wobble * 0.006 * scale
            pitch += wobble * 0.006 * scale
            if index == 0 { volume = min(volume, 0.95) }
            return SpeechSegment(
                text: chunk.joined(),
                emotion: dominant,
                rate: min(max(rate, 0.4), 0.58),
                pitch: min(max(pitch, 0.9), 1.15),
                volume: volume,
                delayBefore: index == 0 ? 0.03 : 0.14)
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
        return text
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
        case .qwen: return "千问真人感"
        case .openAIStyle: return "真人感语音"
        }
    }

    /// 语气指令：明确要求聊天感，压掉播音腔。
    static func instructions(style: VoiceStyle,
                             emotion: SpeechEmotion) -> String {
        var text = "用自然的普通话说话，像朋友面对面聊天一样，"
            + "不要播音腔，不要逐字念稿。语速像正常聊天，"
            + "句间自然停顿换气，语调有起伏，带一点笑意和亲近感。"
        switch style {
        case .gentle: text += "声音放轻一点，温柔些。"
        case .natural: break
        case .lively: text += "活泼一点，有精神。"
        }
        switch emotion {
        case .comfort: text += "对方有点累，语气放软、慢一点，像安慰人。"
        case .excited: text += "这句是好消息，开心一点，但别喊。"
        case .question: text += "这句在问对方，尾音自然上扬。"
        case .apologetic: text += "这句在道歉，诚恳一点，放慢。"
        case .suspense: text += "这句留点悬念，稍稍压低声音。"
        case .warm: break
        }
        return text
    }
}

enum NeuralVoiceError: Error {
    case unsupported, http(Int), empty, badResponse
}

/// 真正发声：优先神经语音，失败自动落回系统语音，全应用共用一个。
@MainActor
final class EmotionalSpeech: NSObject, ObservableObject {
    static let shared = EmotionalSpeech()
    private let synthesizer = AVSpeechSynthesizer()
    private var cachedVoice: AVSpeechSynthesisVoice?
    private var player: AVAudioPlayer?
    private var neuralTask: Task<Void, Never>?
    private var generation = 0

    /// 设备上最好的中文音色。默认音色多半是紧凑版，最像机器人。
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
        // 搞怪音色和他自己的个人声音都不适合当助手。
        if voice.traits.contains(.isNoveltyVoice) { value -= 60 }
        if voice.traits.contains(.isPersonalVoice) { value -= 60 }
        return value
    }

    // MARK: 神经语音可用性

    private var aiEndpoint: String {
        UserDefaults.standard.string(forKey: "aiEndpoint")
            ?? AIModelPreset.recommended.endpoint
    }
    private var aiKey: String {
        UserDefaults.standard.string(forKey: "aiKey") ?? ""
    }
    var neuralEnabled: Bool {
        // 默认开；设置里可关（关掉就只用系统音色，不联网合成）。
        UserDefaults.standard.object(forKey: "aiNeuralVoice") as? Bool ?? true
    }
    var neuralProvider: NeuralVoiceProvider? {
        guard neuralEnabled, !aiKey.isEmpty else { return nil }
        return NeuralVoiceProvider.detect(endpoint: aiEndpoint)
    }

    /// 设置页显示当前发声方式。
    var voiceDescription: String {
        if let provider = neuralProvider { return provider.label }
        guard let voice = bestVoice else { return "系统音色" }
        let quality: String
        switch voice.quality {
        case .premium: quality = "优质"
        case .enhanced: quality = "增强"
        default: quality = "普通"
        }
        return "\(voice.name) · \(quality)"
    }

    // MARK: 发声

    /// forceNeural：设置页试听时绕过失败冷却，立刻再试一次真人感。
    func speak(_ text: String, style: VoiceStyle = .current,
               forceNeural: Bool = false) {
        generation += 1
        let gen = generation
        neuralTask?.cancel()
        player?.stop()
        synthesizer.stopSpeaking(at: .immediate)

        let spoken = SpeechProsodyPlanner.spokenText(text)
        guard !spoken.isEmpty else { return }

        guard let provider = neuralProvider,
              forceNeural || !inCooldown(provider) else {
            speakSystem(text, style: style)
            return
        }
        neuralTask = Task { [weak self] in
            guard let self else { return }
            do {
                let data = try await self.synthesizeNeural(
                    provider: provider, text: spoken, style: style)
                guard gen == self.generation, !Task.isCancelled else {
                    return
                }
                try self.play(data)
            } catch {
                guard gen == self.generation, !Task.isCancelled else {
                    return
                }
                // 合成失败（没开通语音/额度/网络）：记冷却，落回系统音色，
                // 不能让助手哑掉，也不能每句都先等一轮失败。
                self.markCooldown(provider)
                self.speakSystem(text, style: style)
            }
        }
    }

    func stop() {
        generation += 1
        neuralTask?.cancel()
        player?.stop()
        synthesizer.stopSpeaking(at: .immediate)
    }

    private func speakSystem(_ text: String, style: VoiceStyle) {
        let segments = SpeechProsodyPlanner.plan(text, style: style)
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

    private func play(_ data: Data) throws {
        #if !os(tvOS)
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio,
                                 options: [.duckOthers])
        try? session.setActive(true)
        #endif
        let audioPlayer = try AVAudioPlayer(data: data)
        audioPlayer.delegate = self
        audioPlayer.prepareToPlay()
        audioPlayer.play()
        player = audioPlayer
    }

    // MARK: 失败冷却（同一服务商半小时内不重复白等）

    private func cooldownKey(_ provider: NeuralVoiceProvider) -> String {
        "aiNeuralVoiceCooldown.\(provider.label)"
    }
    private func inCooldown(_ provider: NeuralVoiceProvider) -> Bool {
        let until = UserDefaults.standard
            .double(forKey: cooldownKey(provider))
        return Date().timeIntervalSince1970 < until
    }
    private func markCooldown(_ provider: NeuralVoiceProvider) {
        UserDefaults.standard.set(
            Date().timeIntervalSince1970 + 1800,
            forKey: cooldownKey(provider))
    }

    // MARK: 合成请求

    private func synthesizeNeural(provider: NeuralVoiceProvider,
                                  text: String,
                                  style: VoiceStyle) async throws -> Data {
        // 神经语音单次长度有限；长回复只念前段，剩下的在屏幕上。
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
        switch provider {
        case .qwen:
            return try await synthesizeQwen(text: input)
        case .openAIStyle:
            return try await synthesizeOpenAIStyle(
                text: input, style: style, emotion: emotion)
        }
    }

    private func postJSON(url: URL, body: [String: Any],
                          timeout: TimeInterval = 20) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("Bearer \(aiKey)", forHTTPHeaderField: "Authorization")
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

    /// 千问 Qwen-TTS（百炼原生接口）：返回音频文件地址，再下载播放。
    private func synthesizeQwen(text: String) async throws -> Data {
        guard let url = URL(string:
            "https://dashscope.aliyuncs.com/api/v1/services/aigc/multimodal-generation/generation")
        else { throw NeuralVoiceError.unsupported }
        let body: [String: Any] = [
            "model": "qwen3-tts-flash",
            "input": [
                "text": text,
                "voice": "Cherry",
                "language_type": "Chinese",
            ],
        ]
        let data = try await postJSON(url: url, body: body)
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

    /// OpenAI / 兼容中转：chat 地址换成 /audio/speech，
    /// gpt-4o-mini-tts 带语气指令，coral 是偏温暖亲近的女声。
    private func synthesizeOpenAIStyle(text: String, style: VoiceStyle,
                                       emotion: SpeechEmotion)
        async throws -> Data {
        let endpoint = aiEndpoint
        let speechEndpoint: String
        if endpoint.contains("/chat/completions") {
            speechEndpoint = endpoint.replacingOccurrences(
                of: "/chat/completions", with: "/audio/speech")
        } else if endpoint.hasSuffix("/v1") || endpoint.hasSuffix("/v1/") {
            speechEndpoint = endpoint.trimmingCharacters(
                in: CharacterSet(charactersIn: "/")) + "/audio/speech"
        } else {
            throw NeuralVoiceError.unsupported
        }
        guard let url = URL(string: speechEndpoint) else {
            throw NeuralVoiceError.unsupported
        }
        let body: [String: Any] = [
            "model": "gpt-4o-mini-tts",
            "voice": "coral",
            "input": text,
            "instructions": NeuralVoiceProvider.instructions(
                style: style, emotion: emotion),
            "response_format": "mp3",
            "speed": style.neuralSpeed,
        ]
        let data = try await postJSON(url: url, body: body)
        guard data.count > 1024 else { throw NeuralVoiceError.empty }
        return data
    }
}

extension EmotionalSpeech: AVAudioPlayerDelegate {
    nonisolated func audioPlayerDidFinishPlaying(
        _ player: AVAudioPlayer, successfully flag: Bool) {
        #if !os(tvOS)
        Task { @MainActor in
            try? AVAudioSession.sharedInstance()
                .setActive(false, options: .notifyOthersOnDeactivation)
        }
        #endif
    }
}
