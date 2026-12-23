import SwiftUI

// MARK: - 设置页里的助手形象（本人会动）
//
// 刘杰 2026-12-24 要求：设置界面里的助手形象让他动起来，
// 工作 / 休息 / 高兴 / 无奈。四种状态用现有的四段本人视频
// （敲电脑=工作、闭眼=休息、笑脸=高兴、扶额=无奈），再叠
// 各自的小动作与标记区分：工作轻点下沉、休息呼吸摇晃+Zzz、
// 高兴蹦跳+星光、无奈歪头叹气+汗滴。默认每 6 秒轮换，
// 点状态胶囊可手动切（停留 20 秒再继续轮换）；助手关掉时
// 只休息；助手真在思考/找片时切到工作。减少动态效果时静止。

enum AssistantFigureState: String, CaseIterable {
    case working   // 工作
    case resting   // 休息
    case happy     // 高兴
    case helpless  // 无奈

    var label: String {
        switch self {
        case .working: return "工作"
        case .resting: return "休息"
        case .happy: return "高兴"
        case .helpless: return "无奈"
        }
    }

    var line: String {
        switch self {
        case .working: return "认真干活中，别吵我"
        case .resting: return "眯一会儿，叫我就来"
        case .happy: return "今天心情不错"
        case .helpless: return "唉，拿你没办法"
        }
    }

    var icon: String {
        switch self {
        case .working: return "laptopcomputer"
        case .resting: return "moon.zzz"
        case .happy: return "face.smiling"
        case .helpless: return "hand.raised"
        }
    }

    /// 对应的本人视频：敲电脑 / 闭眼 / 笑脸 / 扶额。
    var mood: MuseMood {
        switch self {
        case .working: return .working
        case .resting: return .playing
        case .happy: return .idle
        case .helpless: return .making
        }
    }

    var next: AssistantFigureState {
        let all = Self.allCases
        let index = all.firstIndex(of: self) ?? 0
        return all[(index + 1) % all.count]
    }
}

struct SettingsAssistantFigure: View {
    var enabled = true
    var name = "Muse One"

    @ObservedObject private var presence = MusePresence.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var state: AssistantFigureState = .happy
    @State private var manualUntil = Date.distantPast

    /// 实际显示的状态：关掉助手只休息；手动点选优先；
    /// 助手真在思考/找片时是工作；其余轮换。
    private var effective: AssistantFigureState {
        if !enabled { return .resting }
        if Date() < manualUntil { return state }
        if presence.moodOverride == .working { return .working }
        return state
    }

    private var figureSize: CGFloat {
        #if os(tvOS)
        return 230
        #else
        return 172
        #endif
    }

    var body: some View {
        VStack(spacing: 10) {
            figure
            VStack(spacing: 2) {
                Text("\(name) · \(effective.label)")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.primary)
                Text(enabled ? effective.line : "助手已关掉，我先休息")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            if enabled {
                HStack(spacing: 8) {
                    ForEach(AssistantFigureState.allCases, id: \.self) { item in
                        stateChip(item)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .animation(.spring(response: 0.45, dampingFraction: 0.8),
                   value: effective)
        .task {
            // 每 6 秒换一种状态；手动点选后停留 20 秒。
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(6))
                guard enabled, !reduceMotion,
                      Date() >= manualUntil,
                      presence.moodOverride != .working else { continue }
                state = state.next
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("助手形象，\(effective.label)")
    }

    private func stateChip(_ item: AssistantFigureState) -> some View {
        let selected = effective == item
        return Button {
            state = item
            manualUntil = Date().addingTimeInterval(20)
        } label: {
            Label(item.label, systemImage: item.icon)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .foregroundStyle(selected
                                 ? (Theme.isLight ? Color.white : Color.black)
                                 : Color.primary)
                .background(selected ? Color.primary
                            : Color.primary.opacity(0.08),
                            in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.droplet)
        .accessibilityLabel("让助手\(item.label)")
    }

    private var figure: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0,
                                paused: reduceMotion)) { context in
            let t = reduceMotion
                ? 0
                : context.date.timeIntervalSinceReferenceDate
            ZStack {
                AvatarVideoView(fixedMood: effective.mood.rawValue)
                    .frame(width: figureSize, height: figureSize)
                    .clipShape(RoundedRectangle(cornerRadius: 30))
                    .overlay(RoundedRectangle(cornerRadius: 30)
                        .strokeBorder(Color.primary.opacity(0.14),
                                      lineWidth: 1))
                    .shadow(color: Color.primary.opacity(0.18),
                            radius: 14, y: 6)
                badge(time: t)
                    .frame(width: figureSize, height: figureSize,
                           alignment: .topTrailing)
            }
            .offset(y: bobOffset(time: t))
            .rotationEffect(.degrees(tiltDegrees(time: t)))
            .scaleEffect(breathScale(time: t))
        }
        .frame(width: figureSize, height: figureSize)
    }

    // MARK: 每种状态的小动作

    private func bobOffset(time t: Double) -> CGFloat {
        switch effective {
        case .working: return CGFloat(sin(t * 6)) * 1.5
        case .resting: return CGFloat(sin(t * 1.6)) * 2
        case .happy: return -CGFloat(abs(sin(t * 5))) * 7
        case .helpless: return CGFloat(sin(t * 2.2)) * 1.5 + 2
        }
    }

    private func tiltDegrees(time t: Double) -> Double {
        switch effective {
        case .working: return 0
        case .resting: return sin(t * 1.6) * 1.4
        case .happy: return sin(t * 5) * 2
        case .helpless: return sin(t * 2.2) * 2.6
        }
    }

    private func breathScale(time t: Double) -> CGFloat {
        switch effective {
        case .resting: return 1 + CGFloat(sin(t * 1.6)) * 0.015
        case .helpless: return 0.99
        default: return 1
        }
    }

    /// 右上角小标记：Zzz / 星光 / 汗滴 / 工作点点。
    @ViewBuilder
    private func badge(time t: Double) -> some View {
        switch effective {
        case .working:
            HStack(spacing: 3) {
                ForEach(0..<3, id: \.self) { i in
                    Circle()
                        .fill(Color.primary.opacity(
                            0.35 + 0.65 * max(0, sin(t * 4 - Double(i) * 0.9))))
                        .frame(width: 6, height: 6)
                }
            }
            .padding(.horizontal, 9).padding(.vertical, 7)
            .background(.ultraThinMaterial, in: Capsule())
            .padding(10)
        case .resting:
            Text("Z z z")
                .font(.headline.weight(.black))
                .foregroundStyle(.secondary)
                .opacity(0.55 + 0.45 * sin(t * 1.6))
                .offset(y: CGFloat(sin(t * 1.6)) * -4)
                .padding(12)
        case .happy:
            Image(systemName: "sparkles")
                .font(.title3.weight(.bold))
                .foregroundStyle(.primary)
                .scaleEffect(1 + CGFloat(sin(t * 5)) * 0.18)
                .opacity(0.75 + 0.25 * sin(t * 5))
                .padding(12)
        case .helpless:
            Image(systemName: "drop.fill")
                .font(.title3)
                .foregroundStyle(.secondary)
                .offset(y: CGFloat((t.truncatingRemainder(dividingBy: 1.8))
                                   / 1.8) * 14)
                .opacity(0.9 - (t.truncatingRemainder(dividingBy: 1.8))
                         / 1.8 * 0.7)
                .padding(12)
        }
    }
}
