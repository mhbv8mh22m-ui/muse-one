import SwiftUI

/// 确定键的当场回馈：点了立刻在按钮下方出状态
/// （转圈→绿勾/红叉），不等返回上一界面才靠弹窗告知。
/// 真机反馈：添加订阅源、插件等点了像没反应，
/// 结果要回到下一界面才给回馈。
enum ConfirmFeedbackKind: Equatable {
    case working
    case succeeded
    case failed
    case info

    static func kind(busy: Bool, succeeded: Bool?) -> ConfirmFeedbackKind {
        if busy { return .working }
        switch succeeded {
        case true: return .succeeded
        case false: return .failed
        case nil: return .info
        }
    }

    var symbol: String? {
        switch self {
        case .working: return nil
        case .succeeded: return "checkmark.circle.fill"
        case .failed: return "xmark.circle.fill"
        case .info: return "info.circle.fill"
        }
    }
}

/// 按钮下方的即时状态行：处理中转圈，成功绿勾，失败红叉。
/// 状态一变就有轻震动回馈，手上也能感觉到点了生效。
struct InlineConfirmStatus: View {
    let text: String
    var succeeded: Bool? = nil
    var busy: Bool = false

    private var kind: ConfirmFeedbackKind {
        ConfirmFeedbackKind.kind(busy: busy, succeeded: succeeded)
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            if kind == .working {
                ProgressView()
                    .controlSize(.small)
            } else if let symbol = kind.symbol {
                Image(systemName: symbol)
                    .foregroundStyle(color)
            }
            Text(text)
                .font(.subheadline)
                .foregroundStyle(kind == .info ? Color.secondary : color)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(text)
        #if os(iOS)
        .sensoryFeedback(
            kind == .succeeded ? .success
                : (kind == .failed ? .error : .selection),
            trigger: text)
        #endif
    }

    private var color: Color {
        switch kind {
        case .working, .info: return .secondary
        case .succeeded: return .green
        case .failed: return .red
        }
    }
}

/// 带处理中状态的确定键：点了标题立刻变「…中」并转圈，
/// 处理完由调用方把标题/下方状态切成成功或失败。
struct ConfirmActionButton: View {
    let title: String
    var busyTitle: String? = nil
    var busy: Bool = false
    var disabled: Bool = false
    var icon: String = "checkmark.circle"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if busy {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: icon)
                }
                Text(busy ? (busyTitle ?? title) : title)
                    .fontWeight(.semibold)
            }
            .foregroundStyle(disabled && !busy
                             ? Color.secondary : Theme.amber)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.droplet)
        .disabled(disabled || busy)
        .accessibilityLabel(busy ? (busyTitle ?? title) : title)
    }
}
