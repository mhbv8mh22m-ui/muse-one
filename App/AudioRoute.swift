import Foundation
#if os(iOS) || os(tvOS)
import AVFoundation
#endif

/// 音频路由统一入口。
///
/// 耳机没声音的根源：喊名字唤醒监听用
/// `.playAndRecord + .defaultToSpeaker` 常驻，戴着耳机也把
/// 输出钉在手机扬声器上；VLC/强核播放时又没设音频类别，
/// 直接继承了这个扬声器路由。修法：
/// - 播放（三核统一）进 `.playback/.moviePlayback` 并清掉
///   扬声器覆盖，输出交给系统选（耳机/蓝牙/AirPlay 优先）；
/// - 录音监听先不带 `.defaultToSpeaker` 激活，看实际路由：
///   有耳机等外部输出就走外部，没有才默认扬声器
///   （否则 playAndRecord 会落到听筒，声音极小）。
enum AudioRoute {
    /// 外部输出端口（戴耳机/连蓝牙/投 AirPlay 时出现）。
    static let externalOutputPortRawValues: Set<String> = [
        "Headphones", "BluetoothA2DPOutput", "BluetoothHFP",
        "BluetoothLE", "USBAudio", "AirPlay", "CarAudio",
        "HDMI", "LineOut",
    ]

    /// 当前输出全是听筒时才需要默认扬声器；已经有耳机等
    /// 外部输出、或已经是扬声器，都不要再钉扬声器。
    static func shouldDefaultToSpeaker(
        outputPortRawValues: [String]) -> Bool {
        !outputPortRawValues.isEmpty
            && outputPortRawValues.allSatisfy { $0 == "Receiver" }
    }

    /// 视频播放音频：三核进播放页都调，耳机优先。
    static func activatePlayback() {
        #if os(iOS) || os(tvOS)
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback)
        // 清掉之前可能留下的扬声器强制覆盖。
        try? session.overrideOutputAudioPort(.none)
        try? session.setActive(true)
        #endif
    }

    #if os(iOS)
    /// 录音监听（唤醒/语音输入）音频：蓝牙耳机可进可出，
    /// 没耳机才默认扬声器，戴耳机时声音走耳机。
    static func activatePlayAndRecord() {
        let session = AVAudioSession.sharedInstance()
        let base: AVAudioSession.CategoryOptions = [
            .duckOthers, .allowBluetoothHFP, .allowBluetoothA2DP,
        ]
        try? session.setCategory(.playAndRecord, mode: .default,
                                 options: base)
        try? session.setActive(true)
        let outputs = session.currentRoute.outputs.map(\.portType.rawValue)
        if shouldDefaultToSpeaker(outputPortRawValues: outputs) {
            try? session.setCategory(
                .playAndRecord, mode: .default,
                options: base.union(.defaultToSpeaker))
            try? session.setActive(true)
        }
    }
    #endif
}
