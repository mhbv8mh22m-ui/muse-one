import SwiftUI
#if os(iOS)
import AVKit
import MediaPlayer
import UIKit
#endif

// MARK: - 播放控件右侧分类轨
//
// 控件不再一排白圆钮铺在底部：右侧一条水滴分类轨
// （播放 / 音画 / 工具），点哪类就在轨左侧展开哪类的
// 透明水滴面板。中央只留快退/播放/快进，底部只留进度条，
// 顶部只留返回/标题。按钮一律清透水滴（clear 玻璃 +
// 白图标），不再用实白底——真机反馈白色看着不舒服。

enum PlayerControlCategory: String, CaseIterable, Identifiable {
    case playback
    case audioVideo
    case tools

    var id: String { rawValue }

    var title: String {
        switch self {
        case .playback: return "播放"
        case .audioVideo: return "音画"
        case .tools: return "工具"
        }
    }

    var icon: String {
        switch self {
        case .playback: return "play.circle"
        case .audioVideo: return "slider.horizontal.3"
        case .tools: return "wrench.and.screwdriver"
        }
    }
}

enum PlayerControlRailLogic {
    /// 点已展开的分类收起面板，点别的分类切换过去。
    static func toggled(current: PlayerControlCategory?,
                        tapped: PlayerControlCategory)
        -> PlayerControlCategory? {
        current == tapped ? nil : tapped
    }

    /// 面板宽度：横屏给足 292，竖屏窄机也不能挤出屏幕
    /// （右侧分类轨约占 76pt）。
    static func panelWidth(containerWidth: CGFloat) -> CGFloat {
        min(292, max(208, containerWidth - 96))
    }

    /// 面板最大高度：上下给顶部标题和底部进度条留位。
    static func panelMaxHeight(containerHeight: CGFloat) -> CGFloat {
        max(220, containerHeight - 148)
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

/// AB 循环判定：A、B 都设好且 B 在 A 之后才算数；
/// 播到 B 点（容差 0.35 秒，定时器 1 秒一跳不漏）跳回 A。
enum PlayerLoopLogic {
    static func isArmed(a: Double?, b: Double?) -> Bool {
        guard let a, let b else { return false }
        return b > a + 1
    }

    static func shouldLoop(now: Double, a: Double?,
                           b: Double?) -> Bool {
        guard isArmed(a: a, b: b), let b else { return false }
        return now >= b - 0.35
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

/// 定时关闭档位（分钟），0 = 关闭。
enum PlayerSleepTimerLogic {
    static let options = [0, 15, 30, 45, 60, 90]

    static func label(minutes: Int) -> String {
        minutes == 0 ? "关闭" : "\(minutes) 分钟"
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

/// 系统音量滑杆（MPVolumeView 的滑杆部分）：调的是整机
/// 音量，三核都生效，不像 player.volume 只管系统核。
struct SystemVolumeSlider: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: .zero)
        view.showsRouteButton = false
        view.tintColor = .white
        return view
    }

    func updateUIView(_ uiView: MPVolumeView,
                      context: Context) {}
}

/// 全屏右上角小状态胶囊：手机时钟 + 电池图标（百分比
/// 写在图标里面）。跟控件一起显示/隐藏，不拦点按；
/// 充电绿色带小闪电，低电量变红提醒。
struct PlayerDeviceStatusView: View {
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
        .font(.system(size: 11, weight: .semibold))
        .monospacedDigit()
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .playerDropletCapsule()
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
        return HStack(spacing: 1) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 4,
                                 style: .continuous)
                    .fill(Color.black.opacity(0.35))
                RoundedRectangle(cornerRadius: 3,
                                 style: .continuous)
                    .fill(fill)
                    .frame(width: max(
                        3, 32 * CGFloat(percent) / 100))
                    .padding(1.5)
                Text("\(percent)")
                    .font(.system(size: 9, weight: .black))
                    .monospacedDigit()
                    .foregroundStyle(
                        PlayerDeviceStatusLogic
                            .batteryTextIsDark(percent: percent)
                            ? Color.black : Color.white)
                    .frame(width: 35, alignment: .center)
                if isCharging {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 7, weight: .black))
                        .foregroundStyle(.green)
                        .shadow(color: .black.opacity(0.6),
                                radius: 2)
                        .frame(width: 35, alignment: .trailing)
                        .offset(x: 3, y: -7)
                }
            }
            .frame(width: 35, height: 16)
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
