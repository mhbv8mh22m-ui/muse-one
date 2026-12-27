import SwiftUI

// MARK: - 参考式浏览层（原创实现）
//
// 2026-12-25 定版：发现与正在播放放弃旧版逻辑，
// 按用户参考软件的界面结构重写——浮动玻璃侧栏、
// 全幅大图、深色货架面多排上盖、倾斜大卡轮播、
// 紧凑双列列表。只借结构与节奏，品牌、图标、
// 素材、代码均为 Muse One 原创；不引入日历、
// 云存储、Trakt、观影统计、追剧提醒。

enum ReferenceBrowsePolicy {
    /// iPad 横屏基准画布（效果图与真机同几何）。
    static let padLandscape = CGSize(width: 1180, height: 820)
    /// 侧栏：参考图约占屏宽五分之一强，浮在背景上。
    static let sidebarWidth: CGFloat = 248
    static let sidebarMargin: CGFloat = 18
    static let sidebarCornerRadius: CGFloat = 28
    static let contentLeadingInset: CGFloat =
        sidebarMargin + sidebarWidth + 18
    static let contentPaddingPad: CGFloat = 28
    static let contentPaddingPhone: CGFloat = 18
    static let shelfSpacing: CGFloat = 30
    static let cardSpacing: CGFloat = 14
    static let cardCornerRadius: CGFloat = 14
    static let panelCornerRadius: CGFloat = 20

    /// 发现大图：横屏占屏高约四分之三，底排横卡
    /// 整排露在第一屏；竖屏收至约六成给竖海报货架。
    static func heroHeight(viewport: CGSize, isPad: Bool) -> CGFloat {
        guard viewport.height > 0 else { return isPad ? 620 : 560 }
        if viewport.height > viewport.width {
            // 竖屏大图占近七成屏高、整幅铺满，
            // 不缩成一张圆角小卡浮在黑底上。
            return min(isPad ? 820 : 660, viewport.height * 0.68)
        }
        return min(isPad ? 640 : 340, viewport.height * 0.76)
    }

    /// 货架面压住大图下沿的高度（上盖过渡起点）。
    static func shelfOverlap(isPad: Bool) -> CGFloat {
        isPad ? 54 : 40
    }

    /// 横卡（16:9）与竖卡（2:3）尺寸，参考图比例。
    static func landscapeCardSize(isPad: Bool) -> CGSize {
        isPad ? CGSize(width: 264, height: 148)
              : CGSize(width: 208, height: 117)
    }
    static func portraitCardSize(isPad: Bool) -> CGSize {
        isPad ? CGSize(width: 148, height: 222)
              : CGSize(width: 116, height: 174)
    }
    /// 正在播放倾斜大卡尺寸。
    static func tiltedCardSize(isPad: Bool) -> CGSize {
        isPad ? CGSize(width: 238, height: 356)
              : CGSize(width: 176, height: 264)
    }
    /// 倾斜角：中间正对、两侧交替内倾（度）。
    static func tiltDegrees(phase: Double) -> Double {
        max(-7, min(7, phase * 7))
    }
    static func tiltScale(phase: Double) -> CGFloat {
        CGFloat(1 - min(abs(phase), 1) * 0.06)
    }
    /// 双列列表列数：iPad 横屏双列、竖屏/手机单列。
    static func listColumns(viewport: CGSize, isPad: Bool) -> Int {
        isPad && viewport.width > viewport.height ? 2 : 1
    }
    /// 货架面底色兜底：深炭带一点紫。主色还没
    /// 取到（或取色失败）时用它，不闪白不跳色。
    static let shelfTopRGB = PosterRGB(
        red: 0.13, green: 0.11, blue: 0.16)
    static let shelfBottomRGB = PosterRGB(
        red: 0.07, green: 0.06, blue: 0.09)
    static var shelfTop: Color { shelfTopRGB.color }
    static var shelfBottom: Color { shelfBottomRGB.color }
    static var shelfGradient: LinearGradient {
        shelfGradient(palette: nil)
    }

    /// 货架底色随大海报主色走：顶部带海报的
    /// 颜色、往下慢慢沉到深底，和大图底部渐变
    /// 接成一片（效果图那种过渡）。主色先压暗
    /// 提饱和再混深底，白字压在上面仍清楚；
    /// 顶部最浓、底部只留一点余色。
    static func shelfColors(
        palette: PosterRGB?
    ) -> (top: PosterRGB, bottom: PosterRGB) {
        guard let palette else {
            return (shelfTopRGB, shelfBottomRGB)
        }
        let ambience = palette.ambience
        let top = mix(ambience.scaled(0.55),
                      with: shelfTopRGB, baseWeight: 0.35)
        let bottom = mix(ambience.scaled(0.30),
                         with: shelfBottomRGB, baseWeight: 0.45)
        return (top, bottom)
    }

    static func shelfGradient(
        palette: PosterRGB?
    ) -> LinearGradient {
        let colors = shelfColors(palette: palette)
        let middle = mix(colors.top, with: colors.bottom,
                         baseWeight: 0.5)
        return LinearGradient(
            stops: [
                .init(color: colors.top.color, location: 0),
                .init(color: middle.color, location: 0.32),
                .init(color: colors.bottom.color, location: 1)
            ],
            startPoint: .top, endPoint: .bottom)
    }

    private static func mix(_ color: PosterRGB,
                            with base: PosterRGB,
                            baseWeight: Double) -> PosterRGB {
        let weight = min(1, max(0, baseWeight))
        return PosterRGB(
            red: color.red * (1 - weight) + base.red * weight,
            green: color.green * (1 - weight)
                + base.green * weight,
            blue: color.blue * (1 - weight)
                + base.blue * weight)
    }
}

/// 货架标题：小节名 + 右侧小字，参考图式安静排版。
struct ReferenceShelfHeader: View {
    let title: String
    var subtitle: String? = nil
    /// 标题可点进分类页时右侧露小箭头，
    /// 让人知道点标题能看该类全部海报。
    var chevron = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(1)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if chevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white.opacity(0.45))
            }
        }
        .shadow(color: .black.opacity(0.65), radius: 6, y: 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// 评分/年份/类型小标一行（真实数据才显示，不编造）。
struct ReferenceMetaLine: View {
    var rating: String? = nil
    var year: String? = nil
    var genres: [String] = []
    var compact = false

    /// 评分 0 / 非数字不显示（未上映片 TMDB 给 0，
    /// 显示出来像假评分）；年份只认四位数字。
    private var cleanRating: String? {
        guard let rating,
              let value = Double(rating), value > 0
        else { return nil }
        return rating
    }
    private var cleanYear: String? {
        guard let year, year.count == 4,
              year.allSatisfy({ $0.isNumber })
        else { return nil }
        return year
    }

    var body: some View {
        HStack(spacing: 6) {
            if let rating = cleanRating {
                HStack(spacing: 2) {
                    Image(systemName: "star.fill")
                        .font(.system(size: 9, weight: .bold))
                    Text(rating)
                        .font(.system(size: compact ? 11 : 12,
                                      weight: .bold))
                }
                .foregroundStyle(Color(red: 1, green: 0.78, blue: 0.25))
            }
            if let year = cleanYear {
                Text(year)
                    .font(.system(size: compact ? 11 : 12))
                    .foregroundStyle(.white.opacity(0.75))
            }
            if !genres.isEmpty {
                Text(genres.prefix(2).joined(separator: " · "))
                    .font(.system(size: compact ? 11 : 12))
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(1)
            }
        }
    }
}

/// 海报图面：有横版剧照铺满；只有竖海报时整张
/// 原比例靠右、模糊垫底，不裁脸不变形。
struct ReferenceArtwork: View {
    let posterURL: URL?
    let backdropURL: URL?
    let size: CGSize
    var maxPixel = 780

    var body: some View {
        CachedPosterImage(url: backdropURL ?? posterURL,
                          maxPixel: maxPixel) { image in
            if backdropURL != nil {
                image.resizable().scaledToFill()
            } else {
                ZStack(alignment: .trailing) {
                    image.resizable().scaledToFill()
                        .blur(radius: 18)
                        .overlay(Color.black.opacity(0.30))
                    image.resizable().scaledToFit()
                }
            }
        } placeholder: { MusePosterPlaceholder() }
        .frame(width: size.width, height: size.height)
        .clipped()
    }
}

/// 横卡：图面 + 底部渐变 + 片名/元信息压左下，
/// 可选排名大数字（榜单排）。
struct ReferenceLandscapeCard: View {
    let title: String
    var subtitle: String? = nil
    var rating: String? = nil
    var year: String? = nil
    let posterURL: URL?
    let backdropURL: URL?
    let size: CGSize
    var rank: Int? = nil
    var progress: Double? = nil

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            ReferenceArtwork(posterURL: posterURL,
                             backdropURL: backdropURL, size: size)
            LinearGradient(colors: [.clear, .black.opacity(0.78)],
                           startPoint: .center, endPoint: .bottom)
            HStack(alignment: .bottom, spacing: 8) {
                if let rank {
                    Text("\(rank)")
                        .font(.system(size: 34, weight: .black,
                                      design: .rounded))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.7),
                                radius: 5, y: 2)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.85))
                            .lineLimit(1)
                    } else {
                        ReferenceMetaLine(rating: rating, year: year,
                                          compact: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            if let progress {
                VStack {
                    Spacer()
                    GeometryReader { geo in
                        Capsule()
                            .fill(Color(red: 1, green: 0.45, blue: 0.25))
                            .frame(width: geo.size.width
                                   * min(max(progress, 0), 1),
                                   height: 3)
                    }
                    .frame(height: 3)
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(
            cornerRadius: ReferenceBrowsePolicy.cardCornerRadius,
            style: .continuous))
        .overlay {
            RoundedRectangle(
                cornerRadius: ReferenceBrowsePolicy.cardCornerRadius,
                style: .continuous)
                .strokeBorder(.white.opacity(0.10), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.35), radius: 10, y: 5)
    }
}

/// 竖卡：整张海报 + 底部渐变片名/评分。
struct ReferencePortraitCard: View {
    let title: String
    var rating: String? = nil
    var year: String? = nil
    let posterURL: URL?
    let size: CGSize
    var progress: Double? = nil

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            CachedPosterImage(url: posterURL, maxPixel: 500) { image in
                image.resizable().scaledToFill()
            } placeholder: { MusePosterPlaceholder() }
            .frame(width: size.width, height: size.height)
            .clipped()
            LinearGradient(colors: [.clear, .black.opacity(0.80)],
                           startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                ReferenceMetaLine(rating: rating, year: year,
                                  compact: true)
            }
            .padding(10)
            if let progress {
                VStack {
                    Spacer()
                    GeometryReader { geo in
                        Capsule()
                            .fill(Color(red: 1, green: 0.45, blue: 0.25))
                            .frame(width: geo.size.width
                                   * min(max(progress, 0), 1),
                                   height: 3)
                    }
                    .frame(height: 3)
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(
            cornerRadius: ReferenceBrowsePolicy.cardCornerRadius,
            style: .continuous))
        .overlay {
            RoundedRectangle(
                cornerRadius: ReferenceBrowsePolicy.cardCornerRadius,
                style: .continuous)
                .strokeBorder(.white.opacity(0.10), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.35), radius: 10, y: 5)
    }
}

/// 分类卡：海报拼贴底 + 类名，参考图分类浏览排。
/// 用我们自己的分类，不用任何平台/公司标志。
struct ReferenceCategoryCard: View {
    let title: String
    var subtitle: String? = nil
    let posterURLs: [URL?]
    let size: CGSize

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            HStack(spacing: 0) {
                ForEach(Array(posterURLs.prefix(3).enumerated()),
                        id: \.offset) { _, url in
                    CachedPosterImage(url: url, maxPixel: 342) { image in
                        image.resizable().scaledToFill()
                    } placeholder: { MusePosterPlaceholder() }
                    .frame(width: size.width / 3, height: size.height)
                    .clipped()
                }
            }
            .frame(width: size.width, height: size.height)
            .clipped()
            LinearGradient(colors: [.black.opacity(0.15),
                                    .black.opacity(0.82)],
                           startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 16, weight: .black))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.85))
                        .lineLimit(1)
                }
            }
            .padding(12)
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(
            cornerRadius: ReferenceBrowsePolicy.cardCornerRadius,
            style: .continuous))
        .overlay {
            RoundedRectangle(
                cornerRadius: ReferenceBrowsePolicy.cardCornerRadius,
                style: .continuous)
                .strokeBorder(.white.opacity(0.10), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.35), radius: 10, y: 5)
    }
}

/// 榜单面板：标题 + 前五小图名次行（真实评分年份）。
struct ReferenceRankPanel<Row: View>: View {
    let title: String
    @ViewBuilder var rows: () -> Row

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.white.opacity(0.92))
            rows()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.black.opacity(0.38),
                    in: RoundedRectangle(
                        cornerRadius:
                            ReferenceBrowsePolicy.panelCornerRadius,
                        style: .continuous))
        .overlay {
            RoundedRectangle(
                cornerRadius: ReferenceBrowsePolicy.panelCornerRadius,
                style: .continuous)
                .strokeBorder(.white.opacity(0.08), lineWidth: 1)
        }
    }
}
