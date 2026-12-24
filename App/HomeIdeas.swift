import SwiftUI

// MARK: - 首页想法落地：动态氛围底 + 今晚推荐横排
//
// 大海报横幅、玻璃卡、留白、海报氛围粒子、助手陪看、
// 继续观看大卡此前已有；这里补齐两件一直没真正落地的：
// 1) 动态背景——氛围光团缓慢漂移呼吸，不再是死图；
// 2) 今晚推荐——有历史时也不只藏在耳语卡里，
//    首页直接一排玻璃推荐卡，点卡开播。
// 减少动态效果时背景静止，不抢海报、不伤可读。

/// 缓慢漂移的氛围光团：三团色光按不同周期游走，
/// 玻璃卡/侧栏压上去有活的折射感。
struct DynamicAmbientBlobs: View {
    var colors: [Color] = [
        Color(red: 0.10, green: 0.45, blue: 0.75),
        Color(red: 0.15, green: 0.75, blue: 0.70),
        Color(red: 0.95, green: 0.55, blue: 0.65),
    ]
    var opacityScale: Double = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if reduceMotion {
            blobs(phase: 0)
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 20.0)) { context in
                blobs(phase: context.date.timeIntervalSinceReferenceDate)
            }
        }
    }

    private func blobs(phase: TimeInterval) -> some View {
        ZStack {
            blob(index: 0, size: 520,
                 x: -420 + 70 * sin(phase / 17),
                 y: -340 + 55 * cos(phase / 21),
                 baseOpacity: Theme.isLight ? 0.13 : 0.22)
            blob(index: 1, size: 460,
                 x: 460 + 80 * cos(phase / 23),
                 y: 320 + 60 * sin(phase / 19),
                 baseOpacity: Theme.isLight ? 0.10 : 0.16)
            blob(index: 2, size: 380,
                 x: 380 + 60 * sin(phase / 13 + 2),
                 y: -360 + 70 * cos(phase / 15 + 1),
                 baseOpacity: Theme.isLight ? 0.07 : 0.10)
        }
        .allowsHitTesting(false)
    }

    private func blob(index: Int, size: CGFloat,
                      x: Double, y: Double,
                      baseOpacity: Double) -> some View {
        Circle()
            .fill(colors[min(index, colors.count - 1)]
                .opacity(baseOpacity * opacityScale))
            .frame(width: size, height: size)
            .blur(radius: 130)
            .offset(x: x, y: y)
    }
}

/// 今晚推荐横排：玻璃大卡（海报 + 片名 + 推荐理由 +
/// 开播胶囊），横滑挑，点卡直接开播/进详情。
struct TonightRecommendationRow<Destination: View>: View {
    let picks: [AssistantPick]
    @ViewBuilder var destination: (VodItem) -> Destination

    private var cardWidth: CGFloat { PadLayout.isPad ? 330 : 272 }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 12) {
                ForEach(Array(picks.prefix(8).enumerated()),
                        id: \.offset) { _, pick in
                    NavigationLink {
                        destination(pick.item)
                    } label: {
                        card(pick)
                    }
                    .buttonStyle(.droplet)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
        .cinePeekFade()
        .deepSeaShelf()
        .padding(.horizontal, 10)
    }

    private func card(_ pick: AssistantPick) -> some View {
        HStack(alignment: .top, spacing: 12) {
            CachedPosterImage(
                url: pick.item.pic.flatMap(URL.init(string:)),
                maxPixel: PosterImageLoader.wallMaxPixel) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                ZStack {
                    LinearGradient(
                        colors: [Theme.amber.opacity(0.45),
                                 Theme.amberDeep.opacity(0.30)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing)
                    Image(systemName: "film")
                        .font(.title2)
                        .foregroundStyle(.white.opacity(0.85))
                }
            }
            .frame(width: 84, height: 126)
            .clipShape(RoundedRectangle(cornerRadius: 12,
                                        style: .continuous))

            VStack(alignment: .leading, spacing: 6) {
                Text(pick.item.title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(TonightPick.reasonText(pick))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                HStack(spacing: 5) {
                    Image(systemName: "play.fill")
                        .font(.caption.bold())
                    Text("今晚看这个")
                        .font(.subheadline.bold())
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color.blue, in: Capsule())
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .frame(width: cardWidth, height: 150, alignment: .topLeading)
        .liquidGlass(cornerRadius: 22, interactive: true, strong: true)
        .posterReveal(seed: pick.item.title)
    }
}
