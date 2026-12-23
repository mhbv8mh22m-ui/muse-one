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

/// Top 10 大数字：描边空心数字压在海报左侧，
/// 数字越大越靠前，一眼知道今天什么最热。
struct CineRankNumber: View {
    let rank: Int
    var height: CGFloat = 168

    var body: some View {
        let size = height * (rank >= 10 ? 0.62 : 0.78)
        ZStack {
            // 多向偏移叠出描边感，中间保持透明露出背景
            ForEach(Array(offsets.enumerated()), id: \.offset) { _, o in
                Text("\(rank)")
                    .font(.system(size: size, weight: .black,
                                  design: .rounded))
                    .foregroundStyle(Theme.amber.opacity(0.9))
                    .offset(x: o.width, y: o.height)
            }
            Text("\(rank)")
                .font(.system(size: size, weight: .black,
                              design: .rounded))
                .foregroundStyle(.black.opacity(0.82))
        }
        .frame(width: rank >= 10 ? height * 0.92 : height * 0.55,
               height: height, alignment: .bottomTrailing)
        .accessibilityHidden(true)
    }

    private var offsets: [CGSize] {
        let d: CGFloat = 2.2
        return [CGSize(width: d, height: 0), CGSize(width: -d, height: 0),
                CGSize(width: 0, height: d), CGSize(width: 0, height: -d),
                CGSize(width: d, height: d), CGSize(width: -d, height: -d),
                CGSize(width: d, height: -d), CGSize(width: -d, height: d)]
    }
}

/// 今日热门 Top 10 横排：大数字 + 竖海报，横滑看完十部。
struct CineTop10Row<Destination: View>: View {
    let items: [DiscoverItem]
    var scale: Double = 1.0
    @ViewBuilder var destination: (DiscoverItem) -> Destination

    private var posterHeight: CGFloat {
        #if os(tvOS)
        return 300 * scale
        #else
        return (PadLayout.isPad ? 196 : 168) * scale
        #endif
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CineRowHeader(title: "今日热门 Top 10",
                          subtitle: "按当前热度排")
                .padding(.horizontal, 14)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .bottom, spacing: 14) {
                    ForEach(Array(items.enumerated()),
                            id: \.element.id) { index, item in
                        NavigationLink {
                            destination(item)
                        } label: {
                            HStack(alignment: .bottom, spacing: -14) {
                                CineRankNumber(rank: index + 1,
                                               height: posterHeight)
                                poster(item)
                            }
                        }
                        .buttonStyle(.droplet)
                        .accessibilityLabel(
                            "第 \(index + 1) 名，\(item.title)，点开搜索片源")
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 4)
            }
            .cinePeekFade()
        }
        .padding(.vertical, 14)
        .deepSeaShelf()
    }

    private func poster(_ item: DiscoverItem) -> some View {
        ZStack(alignment: .bottomLeading) {
            CachedPosterImage(url: URL(string: item.poster ?? "")) { image in
                image.resizable().scaledToFill()
            } placeholder: { Theme.amberGradient }
            .frame(width: posterHeight * 2 / 3, height: posterHeight)
            .clipped()
            LinearGradient(colors: [.clear, .black.opacity(0.78)],
                           startPoint: .center, endPoint: .bottom)
                .allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .shadow(color: .black.opacity(0.5), radius: 4, y: 1)
                if let rating = item.rating {
                    Label(rating, systemImage: "star.fill")
                        .font(.caption.bold())
                        .foregroundStyle(Theme.amber)
                }
            }
            .padding(9)
        }
        .frame(width: posterHeight * 2 / 3, height: posterHeight)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .shadow(color: .black.opacity(0.28), radius: 10, y: 5)
        .posterReveal(seed: item.title)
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
