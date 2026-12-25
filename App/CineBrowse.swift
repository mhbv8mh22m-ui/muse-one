import SwiftUI

// MARK: - 影院式浏览（借鉴流媒体大厂的浏览节奏，原创实现）
//
// 学的是结构感觉：头图双按钮（播放 + 更多）、Top 10 大数字榜、
// 分类横排标题带箭头、横滑行尾露出下一张勾着往右滑。
// 皮是 Muse One 自己的：深海鲸鱼色 + 液态玻璃 + 水滴按压，
// 不用对方的红黑配色、标志或素材。

enum CineBrowse {
    /// Top 10 取法：按当前排序取前十，同名只留第一张，
    /// 不够十部就按实际部数，不凑数不编造排名。
    static func topTen(_ items: [DiscoverItem]) -> [DiscoverItem] {
        var seen = Set<String>()
        return Array(items.filter {
            seen.insert($0.title).inserted
        }.prefix(10))
    }
}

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

/// 头图双按钮（视觉层，整张头图本身可点）：
/// 白胶囊主按钮 + 玻璃次按钮，像影院海报下的播放/详情。
struct CineHeroActions: View {
    var primaryTitle: String
    var secondaryTitle: String = "更多"
    var primaryIcon: String = "play.fill"
    var secondaryIcon: String = "info.circle"

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: primaryIcon)
                Text(primaryTitle).fontWeight(.bold)
            }
            .font(.headline)
            .foregroundStyle(.black)
            .padding(.horizontal, 22)
            .padding(.vertical, 11)
            .background(.white, in: Capsule())
            .shadow(color: .black.opacity(0.35), radius: 10, y: 3)

            HStack(spacing: 7) {
                Image(systemName: secondaryIcon)
                Text(secondaryTitle).fontWeight(.semibold)
            }
            .font(.headline)
            .foregroundStyle(.white)
            .padding(.horizontal, 20)
            .padding(.vertical, 11)
            .liquidGlassCapsule(onDark: true)
        }
        .allowsHitTesting(false)
    }
}

/// 全景热门榜单：紧贴大图下方，标题就是当前分类
/// （热门电影/热门剧集…），海报横排，排名大数字压在
/// 海报左下、片名和年份排在数字右边（全景效果图）。
/// 不再套货架盒子，和大图融成一整页。
struct CineTop10Row: View {
    let items: [DiscoverItem]
    var title: String = "热门电影"
    var scale: Double = 1.0

    private var posterHeight: CGFloat {
        #if os(tvOS)
        return 300 * scale
        #else
        return (PadLayout.isPad ? 210 : 168) * scale
        #endif
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.title2.weight(.black))
                .padding(.horizontal, PadLayout.isPad ? 34 : 20)
                .accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 16) {
                    ForEach(Array(items.enumerated()),
                            id: \.element.id) { index, item in
                        // 值导航进发现页路径，返回清路径才弹得回
                        NavigationLink(value: item.sourceContext) {
                            rankedCard(index: index, item: item)
                        }
                        .buttonStyle(.droplet)
                        .accessibilityLabel(
                            "第 \(index + 1) 名，\(item.title)，点开搜索片源")
                    }
                }
                .padding(.horizontal, PadLayout.isPad ? 34 : 20)
                .padding(.vertical, 4)
            }
        }
        .padding(.vertical, 10)
    }

    private func rankedCard(index: Int,
                            item: DiscoverItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            poster(index: index, item: item)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                rankedSubtitle(item)
            }
            .frame(width: posterHeight * 2 / 3, alignment: .leading)
        }
    }

    @ViewBuilder
    private func rankedSubtitle(_ item: DiscoverItem) -> some View {
        let parts = [item.rating.map { "★ \($0)" },
                     item.year].compactMap { $0 }
            .filter { !$0.isEmpty }
        if !parts.isEmpty {
            Text(parts.joined(separator: " · "))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private func poster(index: Int,
                        item: DiscoverItem) -> some View {
        ZStack(alignment: .bottomLeading) {
            CachedPosterImage(
                url: URL(string: item.poster ?? ""),
                maxPixel: 800) { image in
                // 原比例完整显示，不裁切不拉伸。
                ZStack {
                    LinearGradient(
                        colors: [Theme.amberDeep.opacity(0.55),
                                 Color.black.opacity(0.85)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing)
                    image.resizable().scaledToFit()
                }
            } placeholder: { Theme.amberGradient }
            // 排名大数字压海报左下（定版排列），
            // 不再排在海报下面和片名挤一行。
            Text("\(index + 1)")
                .font(.system(size: 44, weight: .black,
                              design: .rounded))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.75),
                        radius: 6, y: 2)
                .padding(.leading, 8)
                .padding(.bottom, 2)
        }
        .frame(width: posterHeight * 2 / 3, height: posterHeight)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: 14,
                                    style: .continuous))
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
