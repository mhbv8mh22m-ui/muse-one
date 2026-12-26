import SwiftUI

// MARK: - 影院式浏览（借鉴流媒体大厂的浏览节奏，原创实现）
//
// 学的是结构感觉：头图双按钮（播放 + 更多）、Top 10 大数字榜、
// 分类横排标题带箭头、横滑行尾露出下一张勾着往右滑。
// 皮是 Muse One 自己的：深海鲸鱼色 + 液态玻璃 + 水滴按压，
// 不用对方的红黑配色、标志或素材。

/// 横排标题：粗标题 + 小箭头，暗示这一行能横滑/展开。
struct CineRowHeader: View {
    let title: String
    var subtitle: String? = nil

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            DeepSeaMark()
            Text(title)
                .font(.title3.weight(.black))
                .lineLimit(1)
            Image(systemName: "chevron.right")
                .font(.subheadline.weight(.black))
                .foregroundStyle(Theme.amber)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// 头图双按钮：白胶囊主按钮 + 玻璃次按钮，像影院
/// 海报下的播放/详情。传了动作就是真按钮（点按
/// 当场反馈），不传才退回纯视觉层。旧版一律
/// allowsHitTesting(false) 靠整张头图 NavigationLink
/// 兜底，横滑分页里点按被手势吞掉、真机点
/// 「找片源」没反应（2026-12-26）。
struct CineHeroActions: View {
    var primaryTitle: String
    var secondaryTitle: String = "更多"
    var primaryIcon: String = "play.fill"
    var secondaryIcon: String = "info.circle"
    var onPrimary: (() -> Void)? = nil
    var onSecondary: (() -> Void)? = nil

    private var primaryLabel: some View {
        HStack(spacing: 7) {
            Image(systemName: primaryIcon)
            Text(primaryTitle).fontWeight(.bold)
        }
        .font(.headline)
        .foregroundStyle(.black)
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
        .background(.white, in: Capsule())
        .shadow(color: .black.opacity(0.35), radius: 10, y: 3)
        .contentShape(Capsule())
    }

    private var secondaryLabel: some View {
        HStack(spacing: 7) {
            Image(systemName: secondaryIcon)
            Text(secondaryTitle).fontWeight(.semibold)
        }
        .font(.headline)
        .foregroundStyle(.white)
        .padding(.horizontal, 22)
        .padding(.vertical, 14)
        .liquidGlassCapsule(onDark: true, clear: true)
        .contentShape(Capsule())
    }

    var body: some View {
        HStack(spacing: 12) {
            if let onPrimary {
                Button(action: onPrimary) { primaryLabel }
                    .buttonStyle(.droplet)
                    .accessibilityLabel(primaryTitle)
            } else {
                primaryLabel
            }
            if let onSecondary {
                Button(action: onSecondary) { secondaryLabel }
                    .buttonStyle(.droplet)
                    .accessibilityLabel(secondaryTitle)
            } else {
                secondaryLabel
            }
        }
        .allowsHitTesting(onPrimary != nil
                          || onSecondary != nil)
    }
}

extension View {
    /// 横滑行尾渐隐：下一张卡露半边又淡出去，
    /// 暗示还能往右滑，不用加滚动条。
    func cinePeekFade() -> some View {
        mask {
            LinearGradient(
                stops: [.init(color: .black, location: 0),
                        .init(color: .black, location: 0.92),
                        .init(color: .black.opacity(0.25), location: 1)],
                startPoint: .leading, endPoint: .trailing)
        }
    }
}
