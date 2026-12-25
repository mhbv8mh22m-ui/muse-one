import SwiftUI

// MARK: - 影院翻页效果（参考视频结构，原创实现）
//
// 学的是效果感觉，不抄对方品牌/标志/素材：
// 1. 大图手指横滑翻页：画面视差慢移、片名信息反向
//    滑入淡入、整页氛围色跟着当前海报换。
// 2. 大图下面：备受欢迎宽卡横排、分类浏览卡、
//    高分榜双卡（小图 + 名次列表）。
// 3. 继续观看 3D 海报翻页：中间一张正对放大，
//    两边向内倾斜，背景色随中间海报走。

/// 翻页过渡参数（纯逻辑，单测锁住方向和幅度）：
/// phase 是 scrollTransition 的相位，-1...1，
/// 0 = 正停在这一页。
enum CinemaPagingPolicy {
    /// 大图视差只留一点：主效果是下一张从中间
    /// 扩展，横移太多会抢了扩展的感觉。
    static func imageParallax(phase: Double) -> CGFloat {
        CGFloat(phase) * 16
    }
    /// 片名信息反向滑：比画面快，先一步落位。
    static func infoSlide(phase: Double) -> CGFloat {
        CGFloat(phase) * -56
    }
    static func infoOpacity(phase: Double) -> Double {
        max(0, 1 - abs(phase) * 1.15)
    }
    /// 翻页时下一张从海报中间位置开始扩展（真机
    /// 要求，看着舒服）：还没停稳时整页以中心为
    /// 锚点缩小成一张圆角卡，越接近停稳越展开
    /// 到整幅；停稳时是 1、无圆角。
    static func pageScale(phase: Double) -> CGFloat {
        let progress = 1 - min(1, abs(phase))
        // 缓出：前段展开快、落位前收住，不生硬。
        let eased = 1 - pow(1 - progress, 2)
        return 0.82 + 0.18 * CGFloat(eased)
    }
    static func pageOpacity(phase: Double) -> Double {
        0.72 + 0.28 * (1 - min(1, abs(phase)))
    }
    /// 扩展中的圆角：中间小卡时圆角明显，
    /// 展开到整幅时归零接满屏。
    static func pageCornerRadius(phase: Double) -> CGFloat {
        CGFloat(min(1, abs(phase))) * 24
    }
    /// 3D 海报翻页：两边向中间倾，中间正对。
    static func coverRotation(phase: Double) -> Double {
        phase * -38
    }
    static func coverScale(phase: Double) -> CGFloat {
        1 - CGFloat(abs(phase)) * 0.16
    }
    static func coverOpacity(phase: Double) -> Double {
        1 - abs(phase) * 0.35
    }
}

/// 发现页纵向视差覆盖（参考视频，真机要求）：
/// 海报墙向上拉时大海报钉在顶部只以约三分之一
/// 速度慢移，下面的海报排像一张纸盖上来；
/// 上拉大图微微放大、逐渐变暗，下拉（过滚）
/// 大图缩下一点，松手跟手指一起回来。
/// 全部用 tanh 软曲线跟手映射：前段跟得紧、
/// 后段自动收住，没有到点突然停的生硬感。
/// scroll = 纵向滚动距离，上拉为正、下拉过滚为负。
enum DiscoverParallaxPolicy {
    /// 上拉进度 0...1，软饱和：拉得越远增量越小。
    static func progress(scroll: CGFloat,
                         heroHeight: CGFloat) -> Double {
        guard scroll > 0, heroHeight > 0 else { return 0 }
        return tanh(Double(scroll) / Double(heroHeight * 0.55))
    }

    /// 大图补偿位移：上拉时抵消约三分之二滚动，
    /// 大图净移动只有海报排的约三分之一（钉住感）；
    /// 下拉过滚只抵消三成，大图跟着下来但慢半拍。
    static func heroOffset(scroll: CGFloat) -> CGFloat {
        scroll >= 0 ? scroll * 0.66 : scroll * 0.30
    }

    /// 上拉放大（最多约 +8.5%）、下拉缩下
    /// （最多约 -6%），都走软曲线不生硬。
    static func imageScale(scroll: CGFloat,
                           heroHeight: CGFloat) -> CGFloat {
        if scroll >= 0 {
            return 1 + 0.085 * CGFloat(progress(
                scroll: scroll, heroHeight: heroHeight))
        }
        return 1 - 0.06 * CGFloat(tanh(Double(-scroll) / 180))
    }

    /// 上拉时大图变暗淡出，让盖上来的海报排
    /// 成为前景；下拉不压暗。
    static func dimOpacity(scroll: CGFloat,
                           heroHeight: CGFloat) -> Double {
        0.5 * progress(scroll: scroll, heroHeight: heroHeight)
    }

    /// 片名信息先一步淡出上漂，不等被海报排
    /// 盖住才消失；平滑步进，无硬切。
    static func infoOpacity(scroll: CGFloat) -> Double {
        guard scroll > 0 else { return 1 }
        let t = min(1, Double(scroll) / 260)
        let smooth = t * t * (3 - 2 * t)
        return 1 - smooth
    }

    static func infoOffset(scroll: CGFloat) -> CGFloat {
        guard scroll > 0 else { return 0 }
        return -min(46, scroll * 0.18)
    }
}

/// 底部海报浮层（真机要求）：小海报那一排不再
/// 贴在一块实底面板上，而是透明地浮在大海报
/// 下沿上面——静止时就压住大图底部一截，上下
/// 拖动时整排跟手指走、大图在底下慢移变暗，
/// 卡片阴影随拖动变大变深、微微放大抬起，
/// 感觉是浮在上面的；延伸背景那块底拖动时
/// 淡下去，不再像一张纸盖住大图。
/// scroll 同视差：上拉为正、下拉过滚为负。
enum DiscoverFloatingPolicy {
    /// 小海报浮层压住大海报下沿的高度：
    /// 行标题 + 卡片上半截都在大图上面，
    /// 大图片名信息相应上移让出这一截。
    static func overlap(isPad: Bool) -> CGFloat {
        isPad ? 64 : 48
    }

    /// 现在播放同款浮层：下面第一排是继续观看
    /// 3D 海报，行标题 + 大卡比发现横卡高，
    /// 浮层要压得更深，卡片上半截才真正在
    /// 大海报上面浮着。
    static func nowOverlap(isPad: Bool) -> CGFloat {
        isPad ? 120 : 96
    }

    /// 拖动抬升量 0...1：软曲线跟手，拉得越远
    /// 增量越小，松手回弹不生硬。
    static func lift(scroll: CGFloat) -> Double {
        tanh(Double(abs(scroll)) / 150)
    }

    /// 整排额外位移：上拉时再往上浮一点（和
    /// 大图慢移拉开层距），下拉时往下沉一点
    /// 离开大图信息，都是小幅度不抢滚动本身。
    static func rowOffset(scroll: CGFloat) -> CGFloat {
        let amount = CGFloat(lift(scroll: scroll))
        return scroll >= 0 ? -9 * amount : 6 * amount
    }

    /// 拖动时卡片微微放大，像被手指拎起来。
    static func cardScale(scroll: CGFloat) -> CGFloat {
        1 + 0.02 * CGFloat(lift(scroll: scroll))
    }

    /// 浮层阴影：静止已有明显投影离开大图，
    /// 拖动时半径/浓度/下落一起变大，浮得更高。
    static func shadowRadius(scroll: CGFloat) -> CGFloat {
        10 + 16 * CGFloat(lift(scroll: scroll))
    }

    static func shadowOpacity(scroll: CGFloat) -> Double {
        0.38 + 0.27 * lift(scroll: scroll)
    }

    static func shadowY(scroll: CGFloat) -> CGFloat {
        5 + 10 * CGFloat(lift(scroll: scroll))
    }

    /// 卡片玻璃收边亮度：拖动时边缘更亮，
    /// 和底下大图分得更开。
    static func rimOpacity(scroll: CGFloat) -> Double {
        0.16 + 0.22 * lift(scroll: scroll)
    }

    /// 延伸背景底的浓度：静止时完整垫在横排
    /// 后面和大图连成一幅；一上拉就淡下去，
    /// 小海报直接浮在变暗的大图上；下拉保持。
    static func sheetOpacity(scroll: CGFloat) -> Double {
        guard scroll > 0 else { return 1 }
        return 1 - 0.85 * tanh(Double(scroll) / 180)
    }
}

/// 备受欢迎：宽幅大卡横排，剧照优先、竖海报
/// 原比例垫模糊底不裁脸，片名压左下。
struct DiscoverWideRow: View {
    let title: String
    let items: [DiscoverItem]
    var scale: Double = 1.0

    private var cardWidth: CGFloat {
        (PadLayout.isPad ? 430 : 300) * scale
    }
    private var cardHeight: CGFloat { cardWidth * 9 / 16 }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CineRowHeader(title: title)
                .padding(.horizontal, PadLayout.isPad ? 34 : 20)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 14) {
                    ForEach(items) { item in
                        NavigationLink(value: item.sourceContext) {
                            wideCard(item)
                        }
                        .buttonStyle(.droplet)
                        .accessibilityLabel(
                            "\(item.title)，点开搜索片源")
                    }
                }
                .padding(.horizontal, PadLayout.isPad ? 34 : 20)
                .padding(.vertical, 4)
            }
        }
        .padding(.vertical, 10)
    }

    private func wideCard(_ item: DiscoverItem) -> some View {
        ZStack(alignment: .bottomLeading) {
            CachedPosterImage(
                url: URL(string: item.backdrop
                         ?? item.poster ?? ""),
                maxPixel: 900) { image in
                if item.backdrop != nil {
                    image.resizable().scaledToFill()
                } else {
                    ZStack {
                        image.resizable().scaledToFill()
                            .blur(radius: 18)
                            .overlay(Color.black.opacity(0.35))
                        image.resizable().scaledToFit()
                    }
                }
            } placeholder: { MusePosterPlaceholder() }
            .frame(width: cardWidth, height: cardHeight)
            .clipped()
            LinearGradient(colors: [.clear,
                                    .black.opacity(0.72)],
                           startPoint: .center,
                           endPoint: .bottom)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if let rating = item.rating, !rating.isEmpty {
                    Text("★ \(rating)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.amber)
                }
            }
            .padding(14)
        }
        .frame(width: cardWidth, height: cardHeight)
        .clipShape(RoundedRectangle(cornerRadius: 16,
                                    style: .continuous))
        .shadow(color: .black.opacity(0.35),
                radius: 10, y: 5)
    }
}

/// 分类浏览：每类一张卡，海报拼贴垫底 + 类名，
/// 点哪类就切到哪类（真功能，不是摆设）。
struct DiscoverCategoryCards: View {
    let rows: [DiscoverRow]
    let currentID: String
    let onSelect: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CineRowHeader(title: "分类浏览")
                .padding(.horizontal, PadLayout.isPad ? 34 : 20)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 14) {
                    ForEach(rows) { row in
                        Button { onSelect(row.id) } label: {
                            categoryCard(row)
                        }
                        .buttonStyle(.droplet)
                        .accessibilityLabel("切到\(row.label)")
                    }
                }
                .padding(.horizontal, PadLayout.isPad ? 34 : 20)
                .padding(.vertical, 4)
            }
        }
        .padding(.vertical, 10)
    }

    private func categoryCard(_ row: DiscoverRow) -> some View {
        let width: CGFloat = PadLayout.isPad ? 300 : 220
        return HStack(spacing: 12) {
            // 三张小海报叠拼，一眼看出这一类有什么。
            ZStack {
                ForEach(Array(row.items.prefix(3).enumerated()),
                        id: \.offset) { index, item in
                    CachedPosterImage(
                        url: URL(string: item.poster ?? ""),
                        maxPixel: 400) { image in
                        image.resizable().scaledToFit()
                    } placeholder: { MusePosterPlaceholder() }
                    .frame(width: 44, height: 66)
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                    .rotationEffect(.degrees(
                        Double(index - 1) * 9))
                    .offset(x: CGFloat(index - 1) * 26)
                }
            }
            .frame(width: 104, height: 76)
            VStack(alignment: .leading, spacing: 3) {
                Text(row.label)
                    .font(.headline.weight(.bold))
                    .lineLimit(1)
                Text("\(row.items.count) 部")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if row.id == currentID {
                    Text("正在看")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Theme.amber)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(width: width)
        .background(.ultraThinMaterial,
                    in: RoundedRectangle(cornerRadius: 16,
                                         style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16,
                             style: .continuous)
                .strokeBorder(
                    row.id == currentID
                        ? Theme.amber.opacity(0.8)
                        : .white.opacity(0.12),
                    lineWidth: row.id == currentID ? 2 : 1)
        }
    }
}

/// 高分榜双卡：左卡评分最高、右卡最新上映，
/// 每卡前五名小图 + 名次列表，点行找片源。
/// 数据全来自当前分类真实列表，不编造。
struct DiscoverScoreBoard: View {
    let items: [DiscoverItem]

    private var topRated: [DiscoverItem] {
        Array(items.sorted {
            (Double($0.rating ?? "") ?? 0)
                > (Double($1.rating ?? "") ?? 0)
        }.prefix(5))
    }
    private var newest: [DiscoverItem] {
        Array(items.sorted {
            ($0.year ?? "") > ($1.year ?? "")
        }.prefix(5))
    }

    var body: some View {
        if topRated.count >= 3 {
            VStack(alignment: .leading, spacing: 12) {
                CineRowHeader(title: "高分榜")
                    .padding(.horizontal,
                             PadLayout.isPad ? 34 : 20)
                HStack(alignment: .top, spacing: 14) {
                    boardCard(title: "评分最高",
                              items: topRated) { item in
                        item.rating.map { "★ \($0)" } ?? ""
                    }
                    if newest.count >= 3 {
                        boardCard(title: "最新上映",
                                  items: newest) { item in
                            item.year ?? ""
                        }
                    }
                }
                .padding(.horizontal, PadLayout.isPad ? 34 : 20)
            }
            .padding(.vertical, 10)
        }
    }

    private func boardCard(
        title: String, items: [DiscoverItem],
        badge: @escaping (DiscoverItem) -> String
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("《 \(title) 》")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.secondary)
            ForEach(Array(items.enumerated()),
                    id: \.element.id) { index, item in
                NavigationLink(value: item.sourceContext) {
                    HStack(spacing: 10) {
                        Text("\(index + 1)")
                            .font(.headline.weight(.black))
                            .foregroundStyle(
                                index == 0
                                    ? Theme.amber : .secondary)
                            .frame(width: 20)
                        CachedPosterImage(
                            url: URL(string: item.poster ?? ""),
                            maxPixel: 300) { image in
                            image.resizable().scaledToFit()
                        } placeholder: { MusePosterPlaceholder() }
                        .frame(width: 34, height: 50)
                        .clipShape(RoundedRectangle(
                            cornerRadius: 6))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.title)
                                .font(.subheadline.weight(
                                    .semibold))
                                .lineLimit(1)
                            let text = badge(item)
                            if !text.isEmpty {
                                Text(text)
                                    .font(.caption)
                                    .foregroundStyle(Theme.amber)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.droplet)
                .accessibilityLabel(
                    "第 \(index + 1) 名，\(item.title)")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.ultraThinMaterial,
                    in: RoundedRectangle(cornerRadius: 18,
                                         style: .continuous))
    }
}

/// 继续观看 3D 海报翻页：手指横滑，中间一张正对
/// 放大、两边向内倾斜变暗，背景氛围色随中间
/// 海报走；点中间那张直接续播。
struct ContinueCoverFlow: View {
    let entries: [HistoryEntry]
    /// 纵向拖动距离：这一排浮在现在播放大海报
    /// 上，拖动时投影变大、卡片微放大抬起，
    /// 见 DiscoverFloatingPolicy。
    var floatScroll: CGFloat = 0
    let onResume: (HistoryEntry) -> Void
    @State private var centerID: String?
    @Environment(\.accessibilityReduceMotion)
    private var reduceMotion

    private var cardWidth: CGFloat {
        PadLayout.isPad ? 230 : 168
    }
    private var cardHeight: CGFloat { cardWidth * 1.5 }

    private var centerEntry: HistoryEntry? {
        entries.first { $0.id == centerID } ?? entries.first
    }

    var body: some View {
        VStack(spacing: 2) {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 18) {
                    ForEach(entries) { entry in
                        coverCard(entry)
                            .id(entry.id)
                            .scrollTransition(
                                .interactive, axis: .horizontal
                            ) { content, phase in
                                content
                                    .rotation3DEffect(
                                        .degrees(reduceMotion
                                            ? 0
                                            : CinemaPagingPolicy
                                                .coverRotation(
                                                    phase:
                                                        phase.value)),
                                        axis: (x: 0, y: 1, z: 0),
                                        perspective: 0.55)
                                    .scaleEffect(reduceMotion
                                        ? 1
                                        : CinemaPagingPolicy
                                            .coverScale(
                                                phase: phase.value))
                                    .opacity(CinemaPagingPolicy
                                        .coverOpacity(
                                            phase: phase.value))
                            }
                    }
                }
                .scrollTargetLayout()
                // 浮层投影空间，拖动变大不被裁。
                .padding(.vertical, 24)
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $centerID)
            .contentMargins(.horizontal,
                            PadLayout.isPad ? 300 : 110,
                            for: .scrollContent)
            if let centerEntry {
                VStack(spacing: 2) {
                    Text(centerEntry.item.title)
                        .font(.headline.weight(.bold))
                        .lineLimit(1)
                    Text(centerEntry.episodeTitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 20)
                .animation(.easeInOut(duration: 0.3),
                           value: centerEntry.id)
            }
        }
        // 不再垫实底面板：卡片直接浮在现在播放
        // 大海报和整页氛围色上，靠投影离开底图；
        // 背景氛围仍随大海报走（整页 ambience）。
    }

    private func coverCard(_ entry: HistoryEntry) -> some View {
        Button { onResume(entry) } label: {
            ZStack(alignment: .bottomLeading) {
                CachedPosterImage(
                    url: entry.item.pic
                        .flatMap(URL.init(string:)),
                    maxPixel: 700) { image in
                    image.resizable().scaledToFit()
                } placeholder: { MusePosterPlaceholder() }
                .frame(width: cardWidth, height: cardHeight)
                .clipped()
                if let fraction = entry.progressFraction {
                    GeometryReader { geo in
                        VStack {
                            Spacer()
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(.white.opacity(0.3))
                                Capsule()
                                    .fill(Theme.amber)
                                    .frame(width: geo.size.width
                                           * fraction)
                            }
                            .frame(height: 4)
                            .padding(10)
                        }
                    }
                }
            }
            .frame(width: cardWidth, height: cardHeight)
            .clipShape(RoundedRectangle(cornerRadius: 16,
                                        style: .continuous))
            // 浮层收边 + 投影，上下拖动时变大变深。
            .overlay {
                RoundedRectangle(cornerRadius: 16,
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
        .buttonStyle(.droplet)
        .accessibilityLabel(
            "继续观看 \(entry.item.title) \(entry.episodeTitle)")
    }
}
