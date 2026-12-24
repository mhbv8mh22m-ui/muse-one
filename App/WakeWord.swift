import AVFoundation
import Foundation
#if !os(tvOS)
import Speech
#endif

/// 喊名字唤醒：前台免按键监听，听到助手名字（自定义名，
/// 原名 Muse 也可）自动回应「我在，刘杰」并聆听指令。
///
/// 默认关闭（设置 → 语音与唤醒里开）：需要麦克风+语音识别
/// 权限；仅 App 在前台时监听，后台/锁屏自动停；优先本地
/// 识别（requiresOnDeviceRecognition，设备支持时），录音
/// 不保存、不上传到我们的服务器（无服务器）。播放影片时
/// 影片声音可能干扰识别。tvOS 无 Speech 框架，不可用。
/// 与助手页按住说话的语音输入协调：手动输入时暂停唤醒监听。
@MainActor
final class WakeWordListener: ObservableObject {
    static let shared = WakeWordListener()
    static let enabledKey = "wakeWordEnabled"

    @Published var enabled: Bool {
        didSet {
            UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
            if enabled { start() } else { stop() }
        }
    }
    @Published var isListening = false
    @Published var statusText = ""
    /// 唤醒后听到的指令（seq 防重复消费）；空字符串=只喊了名字。
    @Published var lastCommand: (seq: Int, text: String)?

    private var commandSeq = 0
    private var suspended = false
    private var appActive = true

    private init() {
        enabled = UserDefaults.standard.bool(forKey: Self.enabledKey)
        statusText = Self.available
            ? "喊「\(AssistantIdentity.current)」就能叫醒他"
            : "Apple TV 无语音识别框架，喊名字唤醒不可用"
    }

    static var available: Bool {
        #if os(tvOS)
        return false
        #else
        return true
        #endif
    }

    func setAppActive(_ active: Bool) {
        appActive = active
        if active, enabled { start() }
        if !active { stopEngine() }
    }

    /// 手动语音输入占用麦克风时暂停，结束后恢复。
    func suspend() {
        suspended = true
        stopEngine()
    }

    func resume() {
        suspended = false
        if enabled { start() }
    }

    func start() {
        guard enabled, Self.available, appActive, !suspended else { return }
        #if !os(tvOS)
        requestPermissions { [weak self] granted in
            guard let self else { return }
            if granted {
                self.beginListening()
            } else {
                self.statusText = "麦克风或语音识别权限被拒绝，喊名字唤醒已关闭。可在系统设置里重新允许。"
                self.enabled = false
            }
        }
        #endif
    }

    func stop() {
        stopEngine()
    }

    private func deliver(command: String) {
        commandSeq += 1
        lastCommand = (seq: commandSeq, text: command)
    }

    #if !os(tvOS)
    private var routeObserver: NSObjectProtocol?
    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var generation = 0
    private var phase: Phase = .wake
    private var commandTranscript = ""
    private var commandDeadline: Task<Void, Never>?

    private enum Phase { case wake, command }

    private func requestPermissions(
        _ completion: @escaping @MainActor (Bool) -> Void) {
        SFSpeechRecognizer.requestAuthorization { status in
            guard status == .authorized else {
                Task { @MainActor in completion(false) }
                return
            }
            #if os(iOS)
            AVAudioSession.sharedInstance()
                .requestRecordPermission { granted in
                    Task { @MainActor in completion(granted) }
                }
            #else
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                Task { @MainActor in completion(granted) }
            }
            #endif
        }
    }

    private func beginListening() {
        guard enabled, appActive, !suspended, engine == nil else { return }
        phase = .wake
        startRecognition()
    }

    private func startRecognition() {
        stopEngine()
        generation += 1
        let gen = generation
        guard let recognizer = SFSpeechRecognizer(
            locale: Locale(identifier: "zh-CN")),
            recognizer.isAvailable else {
            statusText = "语音识别暂时不可用，稍后再试。"
            return
        }
        #if os(iOS)
        // 不要无条件 defaultToSpeaker：戴耳机时那会把视频
        // 声音也钉在扬声器。没耳机才默认扬声器（见 AudioRoute）。
        AudioRoute.activatePlayAndRecord()
        installRouteObserver()
        #endif
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        // 本地识别优先：设备支持时录音不出设备。
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }
        self.request = request
        let engine = AVAudioEngine()
        self.engine = engine
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) {
            buffer, _ in
            request.append(buffer)
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            statusText = "麦克风启动失败，喊名字唤醒暂停。"
            stopEngine()
            return
        }
        isListening = true
        statusText = phase == .wake
            ? "正在听，喊「\(AssistantIdentity.current)」叫醒他"
            : "在听你的指令…"
        task = recognizer.recognitionTask(with: request) {
            [weak self] result, error in
            Task { @MainActor in
                guard let self, gen == self.generation else { return }
                if let result {
                    self.handle(transcript: result.bestTranscription
                        .formattedString, isFinal: result.isFinal)
                }
                if error != nil || result?.isFinal == true {
                    // 识别任务约一分钟到期/出错：前台且开启则续听。
                    if self.phase == .command {
                        self.finishCommand()
                    } else if self.enabled, self.appActive,
                              !self.suspended {
                        self.startRecognition()
                    }
                }
            }
        }
    }

    private func handle(transcript: String, isFinal: Bool) {
        switch phase {
        case .wake:
            guard let command = AssistantIdentity.wakeCommand(
                in: transcript, name: AssistantIdentity.current)
            else { return }
            // 喊名时直接带了指令（「小慕暂停」）且已说完：直接执行。
            if isFinal, !command.isEmpty {
                deliver(command: command)
                startRecognition()
                return
            }
            if !command.isEmpty {
                // 还在说话，等 final 或短暂停顿后执行整句指令。
                commandTranscript = command
                scheduleCommandDeadline(seconds: 1.6)
                phase = .command
                return
            }
            // 只喊了名字：回应并进入聆听指令。
            phase = .command
            commandTranscript = ""
            respondAndListen()
        case .command:
            // 指令阶段的转写可能仍带名字前缀，剥掉。
            let stripped = AssistantIdentity.wakeCommand(
                in: transcript, name: AssistantIdentity.current)
            commandTranscript = stripped ?? transcript
            if isFinal {
                finishCommand()
            } else {
                scheduleCommandDeadline(seconds: 1.6)
            }
        }
    }

    private func respondAndListen() {
        stopEngine()
        MusePresence.shared.chatSpeaking()
        // 回应别每次一字不差，像真人随口应声；走情感语音引擎。
        let greetings = [
            "嗯，我在呢，刘杰。想看什么？",
            "来啦。说吧，想看什么，或者要我做什么？",
            "我在。怎么啦，刘杰？",
            "听着呢。今晚想看点什么？",
        ]
        EmotionalSpeech.shared.speak(greetings.randomElement() ?? greetings[0])
        // 等回应说完再开麦，避免把自己的声音听成指令。
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.2))
            guard enabled, appActive, !suspended else { return }
            phase = .command
            startRecognition()
            scheduleCommandDeadline(seconds: 7)
        }
    }

    private func scheduleCommandDeadline(seconds: Double) {
        commandDeadline?.cancel()
        commandDeadline = Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, phase == .command else { return }
            finishCommand()
        }
    }

    private func finishCommand() {
        guard phase == .command else { return }
        phase = .wake
        commandDeadline?.cancel()
        let command = commandTranscript
            .trimmingCharacters(in: .whitespacesAndNewlines)
        commandTranscript = ""
        deliver(command: command)
        if enabled, appActive, !suspended {
            startRecognition()
        } else {
            stopEngine()
        }
    }

    /// 戴上/摘下耳机时重设录音路由：戴上走耳机，
    /// 摘下回扬声器，不再一直外放。
    private func installRouteObserver() {
        #if os(iOS)
        guard routeObserver == nil else { return }
        routeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil, queue: .main) { [weak self] note in
            let reason = (note.userInfo?[
                AVAudioSessionRouteChangeReasonKey] as? UInt)
                .flatMap(AVAudioSession.RouteChangeReason.init)
            guard reason == .newDeviceAvailable
                    || reason == .oldDeviceUnavailable else { return }
            Task { @MainActor in
                guard let self, self.enabled, self.appActive,
                      !self.suspended, self.engine != nil else { return }
                self.startRecognition()
            }
        }
        #endif
    }

    private func stopEngine() {
        if let routeObserver {
            NotificationCenter.default.removeObserver(routeObserver)
            self.routeObserver = nil
        }
        generation += 1
        commandDeadline?.cancel()
        task?.cancel()
        task = nil
        request?.endAudio()
        request = nil
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        engine = nil
        isListening = false
    }
    #else
    private func stopEngine() { isListening = false }
    #endif
}
