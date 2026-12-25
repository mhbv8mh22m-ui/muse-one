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

/// 全景热门榜单：紧贴大图下方只留一排横向卡
/// （16:9，真机要求）——横卡高度矮，省出的高度
/// 给大海报；排名数字、片名、评分都压在卡内，
/// 卡下面不再占一行。背景由发现页拿大海报延伸
/// 下来垫底（见 heroExtensionBackground），
/// 这一排和大图连成一整幅。
struct CineTop10Row: View {
    let items: [DiscoverItem]
    var title: String = "热门电影"
    var scale: Double = 1.0
    /// 当前大图（背景延伸在发现页做，这里只收
    /// 备将来对齐；不参与排版）。
    var heroItem: DiscoverItem? = nil
    /// 纵向拖动距离（上拉正、下拉负）：这一排是
    /// 浮在大海报上的浮层，拖动时卡片阴影变大、
    /// 微微放大抬起，见 DiscoverFloatingPolicy。
    var floatScroll: CGFloat = 0

    private var cardHeight: CGFloat {
        #if os(tvOS)
        return 156 * scale
        #elseif os(macOS)
        return 128 * scale
        #else
        return (PadLayout.isPad ? 122 : 102) * scale
        #endif
    }

    private var cardWidth: CGFloat {
        cardHeight * DiscoverHeroLayout.lowerCardAspect
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.title3.weight(.black))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.55),
                        radius: 5, y: 1)
                .padding(.horizontal, PadLayout.isPad
                     ? MuseDesign.pagePaddingPad
                     : MuseDesign.pagePaddingPhone)
                .accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top,
                           spacing: MuseDesign.rowSpacing) {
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
                .padding(.horizontal, PadLayout.isPad
                     ? MuseDesign.pagePaddingPad
                     : MuseDesign.pagePaddingPhone)
                // 上下留足浮层阴影的空间，拖动时
                // 投影变大也不被横滑区裁掉。
                .padding(.vertical, 16)
            }
        }
        .padding(.top, 2)
        .padding(.bottom, 0)
        // 海报排和行标题字体都不给浮动侧栏让位：
        // 从左边缘正常排，侧栏玻璃压在上面透出
        // 海报和字，横滑能把被压住的滑出来看全。
        #if !os(tvOS)
        .ignoresSafeArea(.container, edges: .leading)
        #endif
    }

    private func rankedCard(index: Int,
                            item: DiscoverItem) -> some View {
        ZStack(alignment: .bottomLeading) {
            poster(item: item)
            LinearGradient(
                colors: [.clear, .black.opacity(0.72)],
                startPoint: .center, endPoint: .bottom)
            HStack(alignment: .bottom, spacing: 8) {
                // 排名大数字压横卡左下。
                Text("\(index + 1)")
                    .font(.system(size: 36, weight: .black,
                                  design: .rounded))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.75),
                            radius: 5, y: 2)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .shadow(color: .black.opacity(0.7),
                                radius: 4, y: 1)
                    rankedSubtitle(item)
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, 10)
            .padding(.trailing, 8)
            .padding(.bottom, 7)
        }
        .frame(width: cardWidth, height: cardHeight)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: MuseDesign.posterCornerRadius,
                                    style: .continuous))
        // 浮层收边 + 投影：静止就离开大图一层，
        // 上下拖动时阴影变大变深、卡片微微放大，
        // 感觉是浮在大海报上面的。
        .overlay {
            RoundedRectangle(cornerRadius: MuseDesign.posterCornerRadius,
                             style: .continuous)
                .strokeBorder(
                    .white.opacity(DiscoverFloatingPolicy
                        .rimOpacity(scroll: floatScroll)),
                    lineWidth: 1)
        }
        .scaleEffect(DiscoverFloatingPolicy
            .cardScale(scroll: floatScroll))
        .shadow(color: .black.opacity(DiscoverFloatingPolicy
                    .shadowOpacity(scroll: floatScroll)),
                radius: DiscoverFloatingPolicy
                    .shadowRadius(scroll: floatScroll),
                y: DiscoverFloatingPolicy
                    .shadowY(scroll: floatScroll))
    }

    @ViewBuilder
    private func rankedSubtitle(_ item: DiscoverItem) -> some View {
        let parts = [item.rating.map { "★ \($0)" },
                     item.year].compactMap { $0 }
            .filter { !$0.isEmpty }
        if !parts.isEmpty {
            Text(parts.joined(separator: " · "))
                .font(.caption)
                .foregroundStyle(.white.opacity(0.88))
                .lineLimit(1)
        }
    }

    private func poster(item: DiscoverItem) -> some View {
        CachedPosterImage(
            url: URL(string: item.backdrop ?? item.poster ?? ""),
            maxPixel: 800) { image in
            if item.backdrop != nil {
                // 横版剧照铺满横卡，比例对得上不失真。
                image.resizable().scaledToFill()
            } else {
                // 只有竖海报：同图模糊垫底，整张原比例
                // 靠右露出，不硬裁不变形。
                ZStack(alignment: .trailing) {
                    image.resizable().scaledToFill()
                        .blur(radius: 18)
                        .overlay(Color.black.opacity(0.30))
                    image.resizable().scaledToFit()
                }
            }
        } placeholder: { MusePosterPlaceholder() }
        .frame(width: cardWidth, height: cardHeight)
        .clipped()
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
