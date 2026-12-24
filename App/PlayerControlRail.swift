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
