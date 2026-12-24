import SwiftUI

/// 发现页: Douban hot lists + TMDB trending (user's own TMDB API key).
struct DiscoverItem: Identifiable {
    var id: String
    var title: String
    var poster: String?
    var rating: String?
    var year: String?
    var overview: String?
    /// 横版剧照（TMDB backdrop）；横排卡片优先用它，
    /// 没有时拿竖版海报裁切。
    var backdrop: String? = nil
}

/// 发现头图尺寸（真机反馈：大海报要填满，不要
/// 居中一张小海报、两边空着）。有横版剧照用剧照，
/// 只有竖版海报也整幅铺满、居中裁切；取图走
/// 最高清原图（TMDB original / 豆瓣 l 大图），
/// 铺满时尽量不糊。
enum DiscoverHeroLayout {
    /// 头图整幅铺满（不再居中封顶小海报）。
    static let fillsHero = true
    /// 头图铺满屏宽，iPad Retina 需要约 2360px，
    /// 按 2400px 解码。
    static let imageMaxPixel = PosterImageLoader.heroMaxPixel

    /// 铺满裁切的纵向焦点偏移（负数=画面上移露下部）。
    /// 竖版海报人物多在中上部，只露上部 12% 起的一段
    /// 保脸；横版剧照居中。按常见比例估算缩放后高度：
    /// 海报 2:3、剧照 16:9，估算偏差只影响裁切位置，
    /// 不会留空边（偏移夹在超出量以内）。
    static func focalOffset(width: CGFloat, height: CGFloat,
                            hasBackdrop: Bool) -> CGFloat {
        let scaledHeight = width * (hasBackdrop ? 9.0 / 16.0 : 1.5)
        let excess = max(0, scaledHeight - height)
        return -excess * (hasBackdrop ? 0.5 : 0.12)
    }
}

/// 不规律大小海报墙：每张卡高矮不一、错落排布，
/// 但海报本身仍按原比例完整显示、不裁切（空边垫
/// 深色渐变，同海报墙）。高矮由片子 id 稳定决定，
/// 同一部片每次打开都在同一个高度，不会跳来跳去；
/// 分列时把下一张放进当前最矮的一列，列底尽量齐。
enum DiscoverMasonryLayout {
    /// 卡片高宽比（高 ÷ 宽）：从接近横版到标准竖版
    /// 海报（1.5）都有，错落感就来自这里。
    static let heightRatios: [CGFloat] = [
        1.5, 1.02, 1.3, 0.84, 1.42,
        1.16, 0.96, 1.5, 1.24, 0.9,
    ]

    static func heightRatio(id: String, index: Int) -> CGFloat {
        // 稳定哈希（不用 Swift 的 hashValue，每次启动会变）
        var hash = 5381
        for byte in id.utf8 {
            hash = (hash &* 33) &+ Int(byte)
        }
        let slot = Int((hash &+ index).magnitude
            % UInt(heightRatios.count))
        return heightRatios[slot]
    }

    static func aspectRatio(id: String, index: Int) -> CGFloat {
        1 / heightRatio(id: id, index: index)
    }

    /// 贪心分列：逐张放进当前总高最矮的一列，
    /// 返回每列的下标（列内保持原顺序）。
    static func columns(ids: [String],
                        columnCount: Int) -> [[Int]] {
        let count = max(1, columnCount)
        var columns = Array(repeating: [Int](), count: count)
        var heights = Array(repeating: CGFloat(0), count: count)
        for (index, id) in ids.enumerated() {
            let target = heights.enumerated()
                .min { $0.element < $1.element }?.offset ?? 0
            columns[target].append(index)
            heights[target] += heightRatio(id: id, index: index)
        }
        return columns
    }
}

/// 分类横排的一行：一类一个标题，卡片横滑。
struct DiscoverRow: Identifiable {
    var id: String
    var label: String
    var items: [DiscoverItem]
}


/// 自定义分类：豆瓣按标签（电影/剧集），TMDB 按题材或关键词。
struct PosterWallCustomCategory: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var source: String          // douban / tmdb
    var kind: String            // doubanMovie/doubanTV/tmdbGenre/tmdbKeyword
    var value: String           // 标签名 / genre id / 关键词
}

struct PosterWallCategoryEntry: Identifiable {
    var id: String
    var label: String
    var isCustom: Bool
}

/// 海报墙自定义：卡片大小、个数、间距、位置、分类
/// （显隐/顺序/改名/新增），豆瓣与 TMDB 共用一份设置，
/// JSON 存 AppStorage，改完即时生效。
struct PosterWallSettings: Codable, Equatable {
    var cardScale: Double = 1.0
    var itemsPerRow: Int = 20
    var heroCount: Int = 8
    var cardSpacing: Double = 10
    var rowSpacing: Double = 26
    var wallPadding: Double = 14
    var titleAlignment: String = "leading"
    var heroAlignment: String = "center"
    var hidden: [String] = []
    var order: [String] = []
    var renamed: [String: String] = [:]
    var custom: [PosterWallCustomCategory] = []

    static func decode(_ json: String) -> PosterWallSettings {
        guard let data = json.data(using: .utf8),
              let value = try? JSONDecoder().decode(
                PosterWallSettings.self, from: data)
        else { return PosterWallSettings() }
        return value
    }

    var json: String {
        guard let data = try? JSONEncoder().encode(self),
              let text = String(data: data, encoding: .utf8)
        else { return "" }
        return text
    }

    func key(_ source: String, _ id: String) -> String {
        "\(source):\(id)"
    }

    /// 某数据源的分类清单：内置 + 自定义，按用户顺序排，
    /// 改名生效；includeHidden 时连隐藏的一起给（管理页用）。
    func categories(source: String, includeHidden: Bool = false)
        -> [PosterWallCategoryEntry] {
        var all: [PosterWallCategoryEntry] =
            source == "douban"
            ? DiscoverFeed.doubanCategories.map {
                PosterWallCategoryEntry(
                    id: $0.id, label: $0.label, isCustom: false) }
            : DiscoverFeed.tmdbCategories.map {
                PosterWallCategoryEntry(
                    id: $0.id, label: $0.label, isCustom: false) }
        all += custom.filter { $0.source == source }.map {
            PosterWallCategoryEntry(
                id: $0.id, label: $0.name, isCustom: true) }
        let rank = Dictionary(uniqueKeysWithValues:
            order.enumerated().map { ($0.element, $0.offset) })
        let sorted = all.enumerated().sorted { a, b in
            let ra = rank[key(source, a.element.id)] ?? Int.max
            let rb = rank[key(source, b.element.id)] ?? Int.max
            return ra == rb ? a.offset < b.offset : ra < rb
        }.map { $0.element }
        return sorted.compactMap { entry in
            let k = key(source, entry.id)
            if !includeHidden && hidden.contains(k) { return nil }
            return PosterWallCategoryEntry(
                id: entry.id,
                label: renamed[k] ?? entry.label,
                isCustom: entry.isCustom)
        }
    }

    /// 管理页分段用：我的自定义分类与内置视频分类分开，
    /// 各自保持用户顺序，不再混在一列里找不见。
    func categoryGroups(source: String)
        -> (custom: [PosterWallCategoryEntry],
            builtin: [PosterWallCategoryEntry]) {
        let all = categories(source: source, includeHidden: true)
        return (all.filter { $0.isCustom },
                all.filter { !$0.isCustom })
    }

    var titleAlignmentValue: Alignment {
        switch titleAlignment {
        case "center": return .center
        case "trailing": return .trailing
        default: return .leading
        }
    }

    var heroAlignmentValue: Alignment {
        switch heroAlignment {
        case "leading": return .leading
        case "trailing": return .trailing
        default: return .center
        }
    }

    var heroTextAlignment: TextAlignment {
        switch heroAlignment {
        case "leading": return .leading
        case "trailing": return .trailing
        default: return .center
        }
    }

    var heroStackAlignment: HorizontalAlignment {
        switch heroAlignment {
        case "leading": return .leading
        case "trailing": return .trailing
        default: return .center
        }
    }
}

struct DiscoverView: View {
    @EnvironmentObject private var store: Store
    @AppStorage("tmdbKey") private var tmdbKey = ""
    @AppStorage(AIConnection.enabledKey) private var assistantEnabled = true
    /// TMDB 分类（全部/电影/剧集/各题材），记住上次选的。
    @AppStorage("tmdbCategory") private var tmdbCategory = "all"
    @AppStorage("doubanCategory") private var doubanCategory = "movie-hot"
    @AppStorage("posterWallCustom") private var customJSON = ""
    @State private var showCustomize = false
    /// 发现页导航路径：搜索页返回键直接清路径弹回
    /// 发现根页（iPad 真机反馈返回三角失效，dismiss
    /// 在侧栏外壳里靠不住）。
    @State private var navPath = NavigationPath()

    private var wall: PosterWallSettings {
        PosterWallSettings.decode(customJSON)
    }

    private var wallBinding: Binding<PosterWallSettings> {
        Binding(get: { wall },
                set: { customJSON = $0.json })
    }
    @State private var source = "douban"
    @State private var items: [DiscoverItem] = []
    @State private var rows: [DiscoverRow] = []
    /// 分类横排上线时把旧布局切过来一次，之后尊重用户选择。
    @AppStorage("discoverRowsMigrated") private var rowsMigrated = false
    @State private var loading = false
    /// 加载代次：快速切数据源/分类时旧请求回来不许覆盖新结果。
    @State private var loadGeneration = 0
    @State private var error: String?
    @AppStorage("discoverLayout") private var layout = "rows"
    @AppStorage("discoverSort") private var sort = "hot"
    @State private var heroIndex = 0
    @State private var page = 1
    @State private var loadingMore = false
    @State private var hasMore = true
    @State private var palette: PosterRGB?
    /// 顶部大海报正在播预告的片名（nil=没在播）与静音状态：
    /// 预告静音自动播，点右下喇叭开声，换片自动回静音。
    @State private var heroTrailerTitle: String?
    @State private var heroTrailerMuted = true
    @State private var lastHeroChange = Date()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 头图贴顶（含状态栏下），「发现」透明大字与控件
    /// 浮在上面。大海报整幅填满（见 DiscoverHeroLayout）。
    private var heroHeight: CGFloat {
        let base: CGFloat
        #if os(tvOS)
        base = 430
        #elseif os(macOS)
        base = 420
        #else
        base = PadLayout.isPad ? 460 : 520
        #endif
        return base * CGFloat(0.8 + 0.2 * wall.cardScale)
    }

    private var heroItem: DiscoverItem? {
        guard !sortedItems.isEmpty else { return nil }
        return sortedItems[min(heroIndex, min(wall.heroCount, sortedItems.count) - 1)]
    }

    /// 全屏氛围色随当前头图海报走，轮播换图整页换光。
    private var ambience: PosterRGB {
        (palette ?? PosterRGB.fallback(
            forTitle: heroItem?.title ?? "发现")).ambience
    }

    /// 大海报（两列）与三列一样：整页下滑的海报墙，
    /// 不再左右翻页横滑。
    private var sortedItems: [DiscoverItem] {
        switch sort {
        case "rating":
            return items.sorted {
                (Double($0.rating ?? "") ?? 0) > (Double($1.rating ?? "") ?? 0)
            }
        case "year":
            return items.sorted { ($0.year ?? "") > ($1.year ?? "") }
        default:
            return items
        }
    }

    private var columns: [GridItem] {
        #if os(tvOS)
        // 电视上海报墙铺满，卡片大小调节改最小列宽。
        return [GridItem(.adaptive(
            minimum: 230 * wall.cardScale),
            spacing: wall.cardSpacing)]
        #else
        // 卡片越大列数越少、越小列数越多；iPad 每档多两列。
        let base = layout == "grid2" ? 2 : (layout == "grid4" ? 4 : 3)
        let count = PadLayout.discoverColumns(
            base: base, cardScale: wall.cardScale,
            isPad: PadLayout.isPad)
        return Array(repeating: GridItem(
            .flexible(), spacing: wall.cardSpacing), count: count)
        #endif
    }

    private func categoryLabel(_ id: String) -> String {
        wall.categories(source: source, includeHidden: true)
            .first { $0.id == id }?.label ?? "热门"
    }

    private var currentCategoryID: String {
        source == "douban" ? doubanCategory : tmdbCategory
    }

    private func selectCategory(_ id: String) {
        if source == "douban" {
            doubanCategory = id
        } else {
            tmdbCategory = id
        }
    }


    /// 头图图层：大海报整幅填满，不留空边。
    /// 有横版剧照（TMDB backdrop）用剧照；只有竖版
    /// 海报（豆瓣）也 scaledToFill 铺满整幅、偏上
    /// 裁切（人物多在海报中上部，偏上裁切保得住脸），
    /// 不再居中一张小海报加模糊底。定宽定高再裁，
    /// 防 scaledToFill 把整页撑宽（Pro 海报溢出教训）。
    private func heroImageLayer(item: DiscoverItem) -> some View {
        GeometryReader { geo in
            CachedPosterImage(
                url: URL(string: item.backdrop ?? item.poster ?? ""),
                maxPixel: DiscoverHeroLayout.imageMaxPixel
            ) { image in
                // 透明底框定尺寸，图片铺满后按焦点偏移，
                // 外层 clipped 统一裁掉溢出，不留空边。
                Color.clear
                    .frame(width: geo.size.width,
                           height: heroHeight)
                    .overlay {
                        image.resizable().scaledToFill()
                            .frame(width: geo.size.width,
                                   height: heroHeight,
                                   alignment: .top)
                            .offset(y: DiscoverHeroLayout
                                .focalOffset(
                                    width: geo.size.width,
                                    height: heroHeight,
                                    hasBackdrop:
                                        item.backdrop != nil))
                    }
                    .clipped()
            } placeholder: { Theme.amberGradient }
            .frame(width: geo.size.width, height: heroHeight)
            .clipped()
        }
        .frame(maxWidth: .infinity)
        .frame(height: heroHeight)
        .clipped()
    }

    // 拆小 body，防 SwiftUI 表达式 type-check 超时（Release #14）。
    private func heroPage(index: Int, item: DiscoverItem) -> some View {
                                  NavigationLink {
                                    SearchView(initialKeyword: item.title,
                                               onBack: { navPath = NavigationPath() })
                                        .environmentObject(store)
                                  } label: {
                                    ZStack(alignment: .bottom) {
                                        heroImageLayer(item: item)
                                        // 当前大海报自己播预告：
                                        // 海报打底，约 1 秒后静音
                                        // 淡入，查不到保持海报，
                                        // 不再飘粒子效果。
                                        HeroTrailerOverlay(
                                            title: item.title,
                                            year: item.year,
                                            isActive: index == heroIndex,
                                            muted: heroTrailerMuted
                                        ) { title, playing in
                                            if playing {
                                                heroTrailerTitle = title
                                            } else if heroTrailerTitle == title {
                                                heroTrailerTitle = nil
                                            }
                                        }
                                        .frame(maxWidth: .infinity)
                                        .frame(height: heroHeight)
                                        .clipped()
                                        LinearGradient(
                                            colors: [.clear, .black.opacity(0.82)],
                                            startPoint: .center, endPoint: .bottom)
                                        // 顶部压暗：「发现」透明大字与
                                        // 玻璃控件浮在海报上也看得清
                                        LinearGradient(
                                            colors: [.black.opacity(0.5), .clear],
                                            startPoint: .top, endPoint: .center)
                                        // 头图下沿融进页面氛围色，
                                        // 和下面货架没有硬边
                                        DeepSeaHeroMelt()
                                        VStack(alignment: wall.heroStackAlignment,
                                               spacing: 8) {
                                            Text(item.title)
                                                .font(.system(
                                                    size: 46, weight: .black,
                                                    design: .rounded))
                                                .foregroundStyle(.white)
                                                .multilineTextAlignment(wall.heroTextAlignment)
                                                .lineLimit(2)
                                                .minimumScaleFactor(0.6)
                                                .shadow(color: .black.opacity(0.5),
                                                        radius: 10, y: 3)
                                                .padding(.horizontal, 18)
                                            if let overview = item.overview,
                                               !overview.isEmpty {
                                                Text(overview)
                                                    .font(.subheadline)
                                                    .foregroundStyle(
                                                        .white.opacity(0.88))
                                                    .multilineTextAlignment(wall.heroTextAlignment)
                                                    .lineLimit(2)
                                                    .padding(.horizontal, 28)
                                            }
                                            // 真实评分玻璃行，不编匹配度
                                            HStack(spacing: 8) {
                                                if let rating = item.rating {
                                                    Label(rating,
                                                          systemImage: "star.fill")
                                                        .foregroundStyle(Theme.amber)
                                                }
                                                if let year = item.year,
                                                   !year.isEmpty {
                                                    Text(year)
                                                        .foregroundStyle(.white)
                                                }
                                                Text(source == "douban"
                                                     ? "豆瓣 · \(categoryLabel(doubanCategory))"
                                                     : "TMDB · \(categoryLabel(tmdbCategory))")
                                                    .foregroundStyle(
                                                        .white.opacity(0.85))
                                            }
                                            .font(.subheadline.bold())
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 7)
                                            .liquidGlassCapsule(onDark: true)
                                            Text(museLine(for: item))
                                                .font(.subheadline)
                                                .foregroundStyle(
                                                    .white.opacity(0.92))
                                                .multilineTextAlignment(wall.heroTextAlignment)
                                                .lineLimit(2)
                                                .padding(.horizontal, 24)
                                            // 影院式双按钮：找片源 + 更多，
                                            // 整张头图可点，进搜索找源
                                            CineHeroActions(
                                                primaryTitle: "找片源",
                                                secondaryTitle: "更多")
                                                .padding(.top, 4)
                                        }
                                        .frame(maxWidth: .infinity,
                                               alignment: wall.heroAlignmentValue)
                                        .padding(.bottom, 26)
                                    }
                                  }
                                  .buttonStyle(.droplet)
                                  .accessibilityLabel("\(item.title)，点开搜索片源")
                                    .tag(index)
    }

    @ViewBuilder
    private var heroCarousel: some View {
                        if !sortedItems.isEmpty {
                            TabView(selection: $heroIndex) {
                                ForEach(Array(sortedItems.prefix(wall.heroCount).enumerated()),
                                        id: \.offset) { index, item in
                                  heroPage(index: index, item: item)
                                }
                            }
                            #if os(macOS)
                            .tabViewStyle(.automatic)
                            #else
                            .tabViewStyle(.page(indexDisplayMode: .always))
                            #endif
                            .frame(height: heroHeight)
                            // 预告喇叭键浮在右下，点一下开声
                            .overlay(alignment: .bottomTrailing) {
                                if heroTrailerTitle != nil {
                                    HeroTrailerMuteButton(
                                        muted: $heroTrailerMuted)
                                        .padding(.trailing, 16)
                                        .padding(.bottom, 86)
                                }
                            }
                            .onChange(of: heroIndex) { _, _ in
                                lastHeroChange = Date()
                                // 换片预告回静音，不突然出声。
                                heroTrailerMuted = true
                            }
                            .onChange(of: items.isEmpty) { _, isEmpty in
                                // 刚加载出来从第一张看起，
                                // 不因加载耗时立刻被翻走。
                                if !isEmpty { lastHeroChange = Date() }
                            }
                        }
    }

    // body 继续拆小（Release #16 仍在 body 处 type-check 超时）：
    // 布局分支、行/格、内容状态、任务各自独立成小表达式。
    @ViewBuilder
    private var posterLayout: some View {
        if layout == "rows" {
            categoryRows
        } else if layout == "list" {
            listLayout
        } else if layout == "masonry" {
            masonryLayout
        } else {
            gridLayout
        }
    }

    private var listLayout: some View {
        LazyVStack(spacing: 8) {
            ForEach(Array(sortedItems.enumerated()),
                    id: \.element.id) { index, item in
                listRow(index: index, item: item)
            }
        }
        .padding(.horizontal, wall.wallPadding)
        .padding(.top, 2)
        .padding(.bottom, 6)
    }

    private func listRow(index: Int, item: DiscoverItem) -> some View {
        NavigationLink {
            SearchView(initialKeyword: item.title,
                                               onBack: { navPath = NavigationPath() })
                .environmentObject(store)
        } label: {
            listRowLabel(item: item)
        }
        .buttonStyle(.droplet)
        .posterReveal(seed: item.title)
        .onAppear { autoLoadIfNearEnd(index) }
    }

    private func listRowLabel(item: DiscoverItem) -> some View {
        HStack(spacing: 12) {
            CachedPosterImage(url: URL(string: item.poster ?? "")) { image in
                // 原比例完整显示，不裁切（同海报墙）。
                OriginalPosterImage(image: image)
            } placeholder: { Theme.amberGradient }
            .frame(width: 84 * wall.cardScale,
                   height: 120 * wall.cardScale)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title).font(.headline)
                    .lineLimit(2)
                Text(listRowSubtitle(item: item))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(8)
        .glassCard()
    }

    private func listRowSubtitle(item: DiscoverItem) -> String {
        let parts: [String?] = [
            item.year,
            item.rating.map { "评分 " + $0 },
        ]
        return parts.compactMap { $0 }.joined(separator: " · ")
    }

    private var gridLayout: some View {
        LazyVGrid(columns: columns, spacing: wall.cardSpacing) {
            ForEach(Array(sortedItems.enumerated()),
                    id: \.element.id) { index, item in
                gridCell(index: index, item: item)
            }
        }
        .padding(.horizontal, max(2, wall.wallPadding - 10))
        .padding(.top, 2)
        .padding(.bottom, 6)
    }

    /// 不规律大小：错落列排布，每张卡高矮不一。
    /// 列数跟大海报档走（手机 2 列、iPad 4 列），
    /// 卡片大小调节照常增减列数。
    private var masonryColumnCount: Int {
        #if os(tvOS)
        return 4
        #elseif os(macOS)
        return 4
        #else
        return PadLayout.discoverColumns(
            base: 2, cardScale: wall.cardScale,
            isPad: PadLayout.isPad)
        #endif
    }

    private var masonryLayout: some View {
        let columns = DiscoverMasonryLayout.columns(
            ids: sortedItems.map { $0.id },
            columnCount: masonryColumnCount)
        return HStack(alignment: .top,
                      spacing: wall.cardSpacing) {
            ForEach(Array(columns.enumerated()),
                    id: \.offset) { _, indices in
                LazyVStack(spacing: wall.cardSpacing) {
                    ForEach(indices, id: \.self) { index in
                        gridCell(
                            index: index,
                            item: sortedItems[index],
                            aspectRatio: DiscoverMasonryLayout
                                .aspectRatio(
                                    id: sortedItems[index].id,
                                    index: index))
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, max(2, wall.wallPadding - 10))
        .padding(.top, 2)
        .padding(.bottom, 6)
    }

    private func gridCell(index: Int, item: DiscoverItem,
                          aspectRatio: CGFloat = 2 / 3) -> some View {
        NavigationLink {
            SearchView(initialKeyword: item.title,
                                               onBack: { navPath = NavigationPath() })
                .environmentObject(store)
        } label: {
            DiscoverCard(item: item, aspectRatio: aspectRatio)
        }
        .buttonStyle(.droplet)
        .accessibilityLabel("\(item.title)，点开搜索片源")
        .onAppear { autoLoadIfNearEnd(index) }
    }

    @ViewBuilder
    private var emptyBackdrop: some View {
        // 海报还没出来时垫一层暖色底，透明大字不浮在白底上
        if sortedItems.isEmpty {
            Theme.amberGradient
                .frame(height: 340)
                #if os(iOS)
                .ignoresSafeArea(.container, edges: .top)
                #endif
        }
    }

    private var loadedContent: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                heroCarousel
                posterLayout
                if loadingMore {
                    PosterWallSkeleton(label: "海报加载中…",
                                       compact: true)
                        .padding(.bottom, 10)
                }
            }
        }
        #if os(iOS)
        // 头图贴顶铺满，连状态栏下一起填
        .ignoresSafeArea(.container, edges: .top)
        #endif
    }

    @ViewBuilder
    private var mainContent: some View {
        if loading {
            ScrollView {
                PosterWallSkeleton(label: "海报加载中…")
                    .padding(.top, 120)
            }
        } else if let error {
            EmptyHint(title: "加载失败", message: error)
                .padding(.top, 120)
        } else {
            loadedContent
        }
    }

    private var discoverStack: some View {
        ZStack(alignment: .top) {
            emptyBackdrop
            mainContent
            headerOverlay
        }
    }

    private var loadTaskID: String {
        let layoutKind = layout == "rows" ? "rows" : "wall"
        return [source, tmdbCategory, doubanCategory,
                customJSON, layoutKind].joined(separator: "|")
    }

    private func heroAutoAdvance() async {
        if !rowsMigrated {
            rowsMigrated = true
            layout = "rows"
        }
        // 头图自动轮播，不用手动滑；没预告 5 秒一换，
        // 预告播起来多停一会儿看完一段；手动滑过重新
        // 计时。减少动态效果时不自动换。
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(1))
            guard !reduceMotion, sortedItems.count > 1,
                  Date().timeIntervalSince(lastHeroChange)
                    >= HeroTrailerPolicy.dwellSeconds(
                        trailerPlaying: heroTrailerTitle != nil) else {
                continue
            }
            withAnimation(.easeInOut(duration: 0.55)) {
                heroIndex = (heroIndex + 1)
                    % min(wall.heroCount, sortedItems.count)
            }
        }
    }

    private func loadPalette() async {
        palette = await PosterPalette.load(
            urlString: heroItem?.poster)
    }

    var body: some View {
        // 修饰符必须挂在栈内根页面上，不能挂在 NavigationStack
        // 外层：挂外层时「隐藏导航栏」会连推入的搜索页一起隐藏，
        // 搜索页只剩一个点不动的返回箭头、标题也不出来
        // （真机反馈发现点海报搜片源后返回键没反应）。
        // 挂根页面只隐藏发现页自己的标题栏，推入页导航栏正常。
        NavigationStack(path: $navPath) {
            discoverStack
                .background { discoverAmbience }
                .navigationTitle("发现")
                #if os(iOS)
                // 不要标题栏：「发现」透明大字直接浮在海报墙里
                .toolbar(.hidden, for: .navigationBar)
                #endif
                .assistantEdgeSwipe()
                .sheet(isPresented: $showCustomize) {
                    PosterWallCustomizeView(settings: wallBinding,
                                            initialSource: source)
                        .blurredMenuBackground()
                }
                .task { await heroAutoAdvance() }
                .task(id: loadTaskID) { await load() }
                .task(id: heroItem?.poster) { await loadPalette() }
        }
    }

    /// 整页氛围色随当前海报走，光团缓慢漂移，
    /// 货架和玻璃控件折射的是活的光。
    private var discoverAmbience: some View {
        ZStack {
            AmbienceSpillBackground(ambience: ambience)
            DynamicAmbientBlobs(
                colors: [ambience.scaled(1.4).color,
                         Color(red: 0.15, green: 0.75, blue: 0.70),
                         Color.blue],
                opacityScale: 0.8)
        }
    }

    /// Muse 一句话：只引用真实评分/年份，不编造匹配度。
    private func museLine(for item: DiscoverItem) -> String {
        if let rating = item.rating, let value = Double(rating) {
            if value >= 8.5 {
                return "Muse：评分 \(rating)，这部值得今晚留给它。"
            }
            if value >= 7.5 {
                return "Muse：评分 \(rating)，口碑稳，想看就点海报墙找源。"
            }
            return "Muse：评分 \(rating)，先看看简介合不合口味。"
        }
        return "Muse：这部正在热播，点开海报墙就能找源开看。"
    }

    /// 浮在海报墙上的头部：「发现」透明大字 + 玻璃控件。
    /// 不占布局高度，头图从屏幕最顶端开始铺；
    /// 滚动时它浮在海报上（玻璃底保证可读）。
    private var headerOverlay: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                Text("发现")
                    .font(.system(size: 56, weight: .black,
                                  design: .rounded))
                    .tracking(8)
                    .foregroundStyle(.white.opacity(0.38))
                    .shadow(color: .black.opacity(0.35),
                            radius: 6, y: 2)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                headerControls
            }
            // 自定义、数据源各单独一颗带字胶囊常驻可见，
            // 不再埋进三点菜单和一长串视频分类挤在一起
            // 找不见；海报布局单独放在上边控制栏，
            // 三点只管分类。
            HStack(spacing: 8) {
                customizePill
                sourcePill
                Spacer()
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 2)
        // 玻璃控件在深色海报上按深色渲染，字才看得清
        .environment(\.colorScheme, .dark)
    }

    private var customizePill: some View {
        Button {
            showCustomize = true
        } label: {
            Label("自定义", systemImage: "slider.horizontal.3")
                .font(.subheadline.bold())
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .liquidGlassCapsule(onDark: true)
                .contentShape(Capsule())
        }
        .buttonStyle(.droplet)
        .accessibilityLabel("自定义海报墙")
    }

    private var sourcePill: some View {
        Menu {
            Button {
                source = "douban"
            } label: {
                if source == "douban" {
                    Label("豆瓣热门", systemImage: "checkmark")
                } else {
                    Text("豆瓣热门")
                }
            }
            Button {
                source = "tmdb"
            } label: {
                if source == "tmdb" {
                    Label("TMDB 趋势", systemImage: "checkmark")
                } else {
                    Text("TMDB 趋势")
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text(source == "douban"
                     ? "豆瓣 · \(categoryLabel(doubanCategory))"
                     : "TMDB · \(categoryLabel(tmdbCategory))")
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.caption.bold())
            }
            .font(.subheadline.bold())
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .liquidGlassCapsule(onDark: true)
            .contentShape(Capsule())
        }
        .accessibilityLabel("切换数据源")
    }

    /// 海报布局单独放在上边控制栏：点开只选布局，
    /// 不和电影分类混在一个菜单里。
    private var layoutMenuButton: some View {
        Menu {
            Section("海报布局") {
                ForEach([("rows", "分类横排"),
                         ("grid2", "大海报"),
                         ("grid3", "三列"),
                         ("grid4", "四列"),
                         ("masonry", "不规律大小"),
                         ("list", "列表")],
                        id: \.0) { value, label in
                    Button {
                        layout = value
                    } label: {
                        if layout == value {
                            Label(label, systemImage: "checkmark")
                        } else {
                            Text(label)
                        }
                    }
                }
            }
        } label: {
            Image(systemName: "square.grid.2x2")
                .font(.headline)
                .foregroundStyle(.white)
                .frame(width: 42, height: 38)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("海报布局，当前\(layoutLabel)")
    }

    private var layoutLabel: String {
        switch layout {
        case "grid2": return "大海报"
        case "grid3": return "三列"
        case "grid4": return "四列"
        case "masonry": return "不规律大小"
        case "list": return "列表"
        default: return "横排"
        }
    }

    private var headerControls: some View {
                HStack(spacing: 4) {
                    if assistantEnabled {
                    NavigationLink {
                        AIChatView().environmentObject(store)
                    } label: {
                        Image(systemName: "sparkles")
                            .font(.headline)
                            .foregroundStyle(Theme.amber)
                            .frame(width: 42, height: 38)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.droplet)
                    .accessibilityLabel("问 Muse")
                    }
                    Menu {
                        Button("热度排序") { sort = "hot" }
                        Button("评分排序") { sort = "rating" }
                        Button("年份排序") { sort = "year" }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.headline)
                            .foregroundStyle(.white)
                            .frame(width: 42, height: 38)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("排序")
                    Button {
                        Task { await load() }
                    } label: {
                        if loading {
                            ProgressView()
                                .tint(.white)
                                .frame(width: 42, height: 38)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.headline)
                                .foregroundStyle(.white)
                                .frame(width: 42, height: 38)
                                .contentShape(Rectangle())
                        }
                    }
                    .buttonStyle(.droplet)
                    .disabled(loading)
                    .accessibilityLabel("刷新")
                    layoutMenuButton
                    optionsMenu
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .liquidGlassCapsule(onDark: true)
                .padding(.top, 14)
    }

    private var optionsMenu: some View {
                    // 三点菜单只管视频分类：自定义、数据源
                    // 已单独做成胶囊，海报布局在上边控制栏，
                    // 分类也只列当前数据源的，不再豆瓣/TMDB
                    // 两长串叠在一起把别的选项挤没。
                    Menu {
                        Section(source == "douban"
                                ? "豆瓣分类" : "TMDB 分类") {
                            ForEach(wall.categories(source: source),
                                    id: \.id) { category in
                                Button {
                                    selectCategory(category.id)
                                } label: {
                                    if currentCategoryID == category.id {
                                        Label(category.label,
                                              systemImage: "checkmark")
                                    } else {
                                        Text(category.label)
                                    }
                                }
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.headline)
                            .foregroundStyle(.white)
                            .frame(width: 42, height: 38)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("视频分类")
    }

    /// 分类横排：每类一行、标题在左、卡片横滑，
    /// 上下滑换类，左右滑看这一类。
    private var categoryRows: some View {
        // 深海影院节奏：Top 10 打头，每类一行坐一张货架，
        // 区块之间留呼吸，行尾露出下一张勾着横滑。
        LazyVStack(alignment: .leading,
                   spacing: max(wall.rowSpacing,
                                DeepSeaBrowse.sectionSpacing(
                                    isPad: PadLayout.isPad))) {
            if CineBrowse.topTen(sortedItems).count >= 5 {
                CineTop10Row(items: CineBrowse.topTen(sortedItems),
                             scale: wall.cardScale) { item in
                    SearchView(initialKeyword: item.title,
                                               onBack: { navPath = NavigationPath() })
                        .environmentObject(store)
                }
                .padding(.horizontal,
                         DeepSeaBrowse.pagePadding(
                            isPad: PadLayout.isPad))
            }
            ForEach(rows) { row in
                categoryRow(row)
            }
        }
        .padding(.top, 18)
        .padding(.bottom, 16)
    }

    private func categoryRow(_ row: DiscoverRow) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            CineRowHeader(title: row.label,
                          subtitle: "\(row.items.count) 部")
                .padding(.horizontal, 14)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: wall.cardSpacing) {
                    ForEach(row.items) { item in
                        NavigationLink {
                            SearchView(initialKeyword: item.title,
                                               onBack: { navPath = NavigationPath() })
                                .environmentObject(store)
                        } label: {
                            DiscoverRowCard(item: item,
                                            scale: wall.cardScale)
                        }
                        .buttonStyle(.droplet)
                        .accessibilityLabel(
                            "\(item.title)，点开搜索片源")
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 4)
            }
            .cinePeekFade()
        }
        .padding(.vertical, 14)
        .deepSeaShelf()
        .padding(.horizontal,
                 DeepSeaBrowse.pagePadding(isPad: PadLayout.isPad))
    }

    /// 横排模式一次拉全部类：并发请求、保序，
    /// 哪类失败就少哪行，不整页报错。
    private func loadRows(generation: Int) async {
        if source == "tmdb", tmdbKey.isEmpty {
            guard generation == loadGeneration else { return }
            error = "先在「设置 → 发现」填入你的 TMDB API 密钥。"
            items = []
            rows = []
            return
        }
        // 分类显隐/顺序/改名/自定义都按用户设置走；
        // TMDB 内置题材只取前 13 类控制并发，自定义类全上。
        var categories = wall.categories(source: source)
        if source == "tmdb" {
            let rowIDs = Set(DiscoverFeed.tmdbRowCategories.map(\.id))
            categories = categories.filter {
                $0.isCustom || rowIDs.contains($0.id) }
        }
        let fetched = await withTaskGroup(
            of: (Int, DiscoverRow?).self
        ) { group in
            for (index, category) in categories.enumerated() {
                group.addTask {
                    let list = (try? await self.fetchCategory(
                        category.id,
                        limit: self.wall.itemsPerRow)) ?? []
                    guard !list.isEmpty else { return (index, nil) }
                    return (index, DiscoverRow(
                        id: category.id, label: category.label,
                        items: Array(list.prefix(self.wall.itemsPerRow))))
                }
            }
            var collected: [(Int, DiscoverRow)] = []
            for await (index, row) in group {
                if let row { collected.append((index, row)) }
            }
            return collected.sorted { $0.0 < $1.0 }.map { $0.1 }
        }
        // 期间切了数据源/分类或任务被取消，旧结果直接丢弃
        guard generation == loadGeneration,
              !Task.isCancelled else { return }
        rows = fetched
        items = fetched.first?.items ?? []
        hasMore = false
        if fetched.isEmpty {
            error = "分类海报没加载出来，点右上刷新再试。"
        }
    }

    private func fetchCategory(_ id: String, limit: Int = 30,
                               page: Int = 1) async throws
        -> [DiscoverItem] {
        if let custom = wall.custom.first(where: {
            $0.id == id && $0.source == source }) {
            switch custom.kind {
            case "doubanMovie", "doubanTV":
                return try await DiscoverFeed.doubanHot(
                    type: custom.kind == "doubanTV" ? "tv" : "movie",
                    tag: custom.value,
                    pageStart: (page - 1) * limit,
                    pageLimit: limit)
            case "tmdbGenre":
                return try await tmdbFetch(
                    category: custom.value, page: page).items
            default:
                return try await tmdbFetch(
                    category: "keyword:" + custom.value,
                    page: page).items
            }
        }
        if source == "douban" {
            guard let category = DiscoverFeed.doubanCategories
                .first(where: { $0.id == id }) else { return [] }
            return try await DiscoverFeed.doubanHot(
                type: category.type, tag: category.tag,
                pageStart: (page - 1) * limit,
                pageLimit: limit)
        }
        return try await tmdbFetch(category: id, page: page).items
    }

    /// 滚动接近墙底（最后几张海报出现）时自动续载。
    private func autoLoadIfNearEnd(_ index: Int) {
        if index >= sortedItems.count - 6 {
            Task { await loadMore() }
        }
    }

    private func load() async {
        loadGeneration += 1
        let generation = loadGeneration
        loading = true
        error = nil
        heroIndex = 0
        page = 1
        hasMore = true
        defer {
            if generation == loadGeneration { loading = false }
        }
        if layout == "rows" {
            await loadRows(generation: generation)
            return
        }
        do {
            let (fetched, more) = try await fetchPage(1)
            guard generation == loadGeneration,
                  !Task.isCancelled else { return }
            items = fetched
            hasMore = more
        } catch {
            guard generation == loadGeneration,
                  !(error is CancellationError) else { return }
            self.error = error.localizedDescription
        }
    }

    /// 自动续载下一批：去重追加，新海报浮现呈现；
    /// 拉空/重复/失败即停，避免自动重试打转。
    private func loadMore() async {
        guard !loading, !loadingMore, hasMore, !items.isEmpty else {
            return
        }
        let generation = loadGeneration
        loadingMore = true
        defer { loadingMore = false }
        do {
            let (fetched, more) = try await fetchPage(page + 1)
            guard generation == loadGeneration,
                  !Task.isCancelled else { return }
            let known = Set(items.map(\.id))
            let fresh = fetched.filter { !known.contains($0.id) }
            if fresh.isEmpty {
                hasMore = false
            } else {
                withAnimation(.easeInOut(duration: 0.4)) {
                    items += fresh
                }
                page += 1
                hasMore = more
            }
        } catch {
            hasMore = false
        }
    }

    private func fetchPage(_ page: Int) async throws
        -> (items: [DiscoverItem], hasMore: Bool) {
        if source == "douban" {
            let fetched = try await fetchCategory(
                doubanCategory, limit: 30, page: page)
            return (fetched, fetched.count >= 30)
        }
        return try await tmdbTrending(page: page)
    }

    private func tmdbTrending(page: Int) async throws
        -> (items: [DiscoverItem], hasMore: Bool) {
        let items = try await fetchCategory(
            tmdbCategory, limit: 30, page: page)
        return (items, items.count >= 10)
    }

    private func tmdbFetch(category: String, page: Int) async throws
        -> (items: [DiscoverItem], hasMore: Bool) {
        guard !tmdbKey.isEmpty else {
            throw PlayerError.message("先在「设置 → 发现」填入你的 TMDB API 密钥。")
        }
        let url = DiscoverFeed.tmdbURL(category: category,
                                       key: tmdbKey, page: page)
        let data = try await APIClient.fetchData(url)
        struct Response: Decodable {
            struct Result: Decodable {
                var id: Int
                var title: String?
                var name: String?
                var posterPath: String?
                var backdropPath: String?
                var voteAverage: Double?
                var releaseDate: String?
                var firstAirDate: String?
                var overview: String?
                var mediaType: String?
                enum CodingKeys: String, CodingKey {
                    case id, title, name, overview
                    case mediaType = "media_type"
                    case posterPath = "poster_path"
                    case backdropPath = "backdrop_path"
                    case voteAverage = "vote_average"
                    case releaseDate = "release_date"
                    case firstAirDate = "first_air_date"
                }
            }
            var results: [Result]
            var totalPages: Int?
            enum CodingKeys: String, CodingKey {
                case results
                case totalPages = "total_pages"
            }
        }
        let decoded = try JSONDecoder().decode(Response.self, from: data)
        let mapped = decoded.results
            .filter { $0.posterPath != nil }
            .map {
            DiscoverItem(
                id: "\($0.mediaType ?? "tmdb")-\($0.id)",
                title: $0.title ?? $0.name ?? "未命名",
                poster: $0.posterPath.map {
                    "https://image.tmdb.org/t/p/original\($0)"
                },
                rating: $0.voteAverage.map { String(format: "%.1f", $0) },
                year: String(($0.releaseDate ?? $0.firstAirDate ?? "").prefix(4)),
                overview: $0.overview,
                backdrop: $0.backdropPath.map {
                    // 头图要铺满屏宽，剧照走 original 原图
                    // （横排小卡共用，缓存只存一份）。
                    "https://image.tmdb.org/t/p/original\($0)"
                }
            )
            }
        return (mapped, page < (decoded.totalPages ?? page))
    }
}


/// 豆瓣热门（免配置）：发现页与助手推荐共用同一份数据。
enum DiscoverFeed {
    /// TMDB 分类：全部趋势/电影/剧集走 trending，
    /// 题材走 discover/movie 按热度排（genre id 为
    /// TMDB 电影题材编号）。
    struct TMDBCategory {
        var id: String
        var label: String
    }

    static let tmdbCategories: [TMDBCategory] = [
        .init(id: "all", label: "全部趋势"),
        .init(id: "movie", label: "电影"),
        .init(id: "tv", label: "剧集"),
        .init(id: "28", label: "动作"),
        .init(id: "35", label: "喜剧"),
        .init(id: "18", label: "剧情"),
        .init(id: "10749", label: "爱情"),
        .init(id: "878", label: "科幻"),
        .init(id: "14", label: "奇幻"),
        .init(id: "53", label: "惊悚"),
        .init(id: "27", label: "恐怖"),
        .init(id: "80", label: "犯罪"),
        .init(id: "9648", label: "悬疑"),
        .init(id: "16", label: "动画"),
        .init(id: "10751", label: "家庭"),
        .init(id: "10752", label: "战争"),
        .init(id: "99", label: "纪录片"),
    ]

    /// 横排模式展示的 TMDB 类（控制并发请求数，
    /// 其余题材仍可在三点菜单里单看）。
    static let tmdbRowCategories: [TMDBCategory] =
        Array(tmdbCategories.prefix(13))

    /// 豆瓣分类：电影与剧集的热门标签，
    /// 横排模式每类一行。
    struct DoubanCategory {
        var id: String
        var label: String
        var type: String
        var tag: String
    }

    static let doubanCategories: [DoubanCategory] = [
        .init(id: "movie-hot", label: "热门电影",
              type: "movie", tag: "热门"),
        .init(id: "tv-hot", label: "热门剧集",
              type: "tv", tag: "热门"),
        .init(id: "tv-kr", label: "韩剧",
              type: "tv", tag: "韩剧"),
        .init(id: "movie-new", label: "最新电影",
              type: "movie", tag: "最新"),
        .init(id: "movie-top", label: "豆瓣高分",
              type: "movie", tag: "豆瓣高分"),
        .init(id: "tv-us", label: "美剧",
              type: "tv", tag: "美剧"),
        .init(id: "movie-cn", label: "华语电影",
              type: "movie", tag: "华语"),
        .init(id: "movie-action", label: "动作",
              type: "movie", tag: "动作"),
        .init(id: "movie-comedy", label: "喜剧",
              type: "movie", tag: "喜剧"),
        .init(id: "movie-romance", label: "爱情",
              type: "movie", tag: "爱情"),
        .init(id: "movie-scifi", label: "科幻",
              type: "movie", tag: "科幻"),
        .init(id: "movie-suspense", label: "悬疑",
              type: "movie", tag: "悬疑"),
        .init(id: "tv-jp", label: "日剧",
              type: "tv", tag: "日剧"),
        .init(id: "movie-classic", label: "经典",
              type: "movie", tag: "经典"),
    ]

    static func tmdbCategoryLabel(_ id: String) -> String {
        tmdbCategories.first { $0.id == id }?.label ?? "趋势"
    }

    static func tmdbURL(category: String, key: String,
                        page: Int) -> String {
        let base = "https://api.themoviedb.org/3"
        let common = "api_key=\(key)&language=zh-CN&page=\(page)"
        if category.hasPrefix("keyword:") {
            let query = String(category.dropFirst(8))
                .addingPercentEncoding(
                    withAllowedCharacters: .urlQueryAllowed) ?? ""
            return "\(base)/search/multi?\(common)&query=\(query)"
                + "&include_adult=false"
        }
        switch category {
        case "all":
            return "\(base)/trending/all/week?\(common)"
        case "movie":
            return "\(base)/trending/movie/week?\(common)"
        case "tv":
            return "\(base)/trending/tv/week?\(common)"
        default:
            // 题材：按热度排，票数太少的冷门片不进墙
            return "\(base)/discover/movie?\(common)"
                + "&with_genres=\(category)"
                + "&sort_by=popularity.desc"
                + "&include_adult=false&vote_count.gte=50"
        }
    }

    static func doubanHot(type: String = "movie",
                          tag: String = "热门",
                          pageStart: Int = 0, pageLimit: Int = 30)
        async throws -> [DiscoverItem] {
        let encodedTag = tag.addingPercentEncoding(
            withAllowedCharacters: .urlQueryAllowed) ?? tag
        let url = "https://movie.douban.com/j/search_subjects?type=\(type)&tag=\(encodedTag)&sort=recommend&page_limit=\(pageLimit)&page_start=\(pageStart)"
        // 带 Referer 更稳（豆瓣图床无 Referer 直接 418，
        // 图片侧在 PosterImageLoader 里同样补了）。
        let text = try await APIClient.fetchText(
            url, headers: ["Referer": "https://movie.douban.com/"])
        guard let data = text.data(using: .utf8) else {
            throw PlayerError.emptyResponse
        }
        struct Response: Decodable {
            struct Subject: Decodable {
                var id: String
                var title: String
                var cover: String?
                var rate: String?
            }
            var subjects: [Subject]
        }
        return try JSONDecoder().decode(Response.self, from: data).subjects.map {
            // 接口给的 s_ratio_poster 只有 270px，头图/大海报会糊；
            // 直接换 l_ratio_poster 大图，加载层失败会回退原地址。
            let cover = $0.cover?
                .replacingOccurrences(of: "s_ratio_poster",
                                      with: "l_ratio_poster")
                .replacingOccurrences(of: "m_ratio_poster",
                                      with: "l_ratio_poster")
            return DiscoverItem(id: $0.id, title: $0.title, poster: cover,
                                rating: ($0.rate?.isEmpty == false) ? $0.rate : nil)
        }
    }
}

/// Discover poster with tvOS remote-focus zoom + amber ring.
/// Wrapped in a NavigationLink by the wall: tap/select searches
/// all configured sources for this title.
struct DiscoverCard: View {
    let item: DiscoverItem
    /// 卡片宽高比：默认标准海报 2:3；不规律大小
    /// 布局逐张传入不同比例，海报仍原比例完整
    /// 显示、不裁切，空边垫深色渐变。
    var aspectRatio: CGFloat = 2 / 3
    @Environment(\.isFocused) private var focused

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            CachedPosterImage(url: URL(string: item.poster ?? "")) { image in
                ZStack {
                    LinearGradient(
                        colors: [Theme.amberDeep.opacity(0.55),
                                 Color.black.opacity(0.85)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing)
                    image.resizable().scaledToFit()
                }
                .aspectRatio(aspectRatio, contentMode: .fit)
                .clipped()
            } placeholder: {
                Theme.amberGradient
                    .aspectRatio(aspectRatio, contentMode: .fill)
            }
            LinearGradient(colors: [.clear, .black.opacity(0.78)],
                           startPoint: .center, endPoint: .bottom)
                .allowsHitTesting(false)
            // 大标题叠在海报上，只留主字
            Text(item.title)
                .font(.headline.weight(.bold))
                .foregroundStyle(.white)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .shadow(color: .black.opacity(0.45), radius: 4, y: 1)
                .padding(10)
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10)
            .strokeBorder(Theme.amber,
                          lineWidth: focused ? 3.5 : 0))
        .overlay(alignment: .topTrailing) {
            if let rating = item.rating {
                Label(rating, systemImage: "star.fill")
                    .font(.caption.bold())
                    .padding(.horizontal, 7).padding(.vertical, 4)
                    .liquidGlassCapsule(tint: Theme.amber, onDark: true)
                    .foregroundStyle(Theme.amber)
                    .padding(6)
            }
        }
        .overlay(alignment: .topLeading) {
            Image(systemName: "magnifyingglass")
                .font(.caption.bold())
                .foregroundStyle(.white)
                .padding(6)
                .background(.black.opacity(0.45), in: Circle())
                .padding(6)
        }
        .posterReveal(seed: item.title)
        #if os(tvOS)
        .scaleEffect(focused ? 1.07 : 1)
        .shadow(color: focused ? Theme.amber.opacity(0.7) : .clear,
                radius: focused ? 22 : 0, y: 8)
        .animation(.spring(response: 0.28, dampingFraction: 0.8),
                   value: focused)
        #endif
    }
}


/// 横排卡片：横版大卡，剧照铺满、片名压左下，
/// 电视上焦点放大描边。
struct DiscoverRowCard: View {
    let item: DiscoverItem
    var scale: Double = 1.0
    @Environment(\.isFocused) private var focused

    private var cardSize: CGSize {
        let base: CGSize
        #if os(tvOS)
        base = CGSize(width: 420, height: 236)
        #elseif os(macOS)
        base = CGSize(width: 300, height: 169)
        #else
        base = CGSize(width: 248, height: 140)
        #endif
        return CGSize(width: base.width * scale,
                      height: base.height * scale)
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            CachedPosterImage(
                url: URL(string: item.backdrop ?? item.poster ?? "")
            ) { image in
                if item.backdrop != nil {
                    // 横版剧照铺满横卡，比例对得上。
                    image.resizable().scaledToFill()
                } else {
                    // 只有竖版海报：原比例完整显示，
                    // 两侧深色垫底，不裁切放大。
                    ZStack {
                        LinearGradient(
                            colors: [Theme.amberDeep.opacity(0.55),
                                     Color.black.opacity(0.85)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing)
                        OriginalPosterImage(image: image)
                            .frame(height: cardSize.height)
                    }
                }
            } placeholder: { Theme.amberGradient }
            .frame(width: cardSize.width, height: cardSize.height)
            .clipped()
            LinearGradient(colors: [.clear, .black.opacity(0.78)],
                           startPoint: .center, endPoint: .bottom)
                .allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .shadow(color: .black.opacity(0.5),
                            radius: 4, y: 1)
                if let rating = item.rating {
                    Label(rating, systemImage: "star.fill")
                        .font(.caption.bold())
                        .foregroundStyle(.white.opacity(0.92))
                }
            }
            .padding(12)
        }
        .frame(width: cardSize.width, height: cardSize.height)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12)
            .strokeBorder(.white, lineWidth: focused ? 3 : 0))
        .posterReveal(seed: item.title)
        #if os(tvOS)
        .scaleEffect(focused ? 1.06 : 1)
        .shadow(color: focused ? .black.opacity(0.55) : .clear,
                radius: focused ? 24 : 0, y: 10)
        .animation(.spring(response: 0.28, dampingFraction: 0.8),
                   value: focused)
        #endif
    }
}

/// 自定义海报墙：卡片大小、每行个数、间距、位置，
/// 分类显隐/顺序/改名/新增，改完即时生效并记住。
struct PosterWallCustomizeView: View {
    @Binding var settings: PosterWallSettings
    /// 与发现页上边控制栏共用同一个布局选择，
    /// 在这里选了那边同步，反之亦然。
    @AppStorage("discoverLayout") private var layout = "rows"
    @State private var editSource: String
    @State private var newName = ""
    @State private var addStatus: String?
    @State private var newKind = "doubanMovie"
    @State private var newValue = ""
    @State private var newGenre = "28"
    @Environment(\.dismiss) private var dismiss

    init(settings: Binding<PosterWallSettings>,
         initialSource: String) {
        _settings = settings
        _editSource = State(initialValue: initialSource)
    }

    var body: some View {
        NavigationStack {
            List {
                Section("预览") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        // 不规律大小时预览也错落高矮，
                        // 选之前先看到大概样子。
                        HStack(alignment: .bottom,
                               spacing: settings.cardSpacing) {
                            ForEach(0..<4, id: \.self) { index in
                                RoundedRectangle(cornerRadius: 12)
                                    .fill(Theme.amberGradient)
                                    .frame(
                                        width: 124 * settings.cardScale,
                                        height: previewHeight(index))
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
                Section("海报布局") {
                    Picker("海报布局", selection: $layout) {
                        Text("分类横排").tag("rows")
                        Text("大海报").tag("grid2")
                        Text("三列").tag("grid3")
                        Text("四列").tag("grid4")
                        Text("不规律大小").tag("masonry")
                        Text("列表").tag("list")
                    }
                    if layout == "masonry" {
                        Text("每张海报高矮不一、错落排布，海报本身不裁切。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                Section("卡片大小与个数") {
                    WallSliderRow(title: "卡片大小 \(Int(settings.cardScale * 100))%", value: $settings.cardScale,
                                  range: 0.7...1.6, step: 0.05)
                    WallCountRow(title: "每行个数",
                                 value: $settings.itemsPerRow,
                                 range: 5...30)
                    WallCountRow(title: "头图轮播个数",
                                 value: $settings.heroCount,
                                 range: 3...12)
                }
                Section("间距与位置") {
                    WallSliderRow(title: "卡片间距 \(Int(settings.cardSpacing))", value: $settings.cardSpacing,
                                  range: 2...24, step: 1)
                    WallSliderRow(title: "分类行距 \(Int(settings.rowSpacing))", value: $settings.rowSpacing,
                                  range: 8...48, step: 2)
                    WallSliderRow(title: "海报墙边距 \(Int(settings.wallPadding))", value: $settings.wallPadding,
                                  range: 0...28, step: 2)
                    Picker("分类标题位置",
                           selection: $settings.titleAlignment) {
                        Text("左").tag("leading")
                        Text("中").tag("center")
                        Text("右").tag("trailing")
                    }
                    .pickerStyle(.segmented)
                    Picker("头图文字位置",
                           selection: $settings.heroAlignment) {
                        Text("左").tag("leading")
                        Text("中").tag("center")
                        Text("右").tag("trailing")
                    }
                    .pickerStyle(.segmented)
                }
                Section("数据源") {
                    Picker("数据源", selection: $editSource) {
                        Text("豆瓣").tag("douban")
                        Text("TMDB").tag("tmdb")
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: editSource) { _, source in
                        newKind = source == "douban"
                            ? "doubanMovie" : "tmdbGenre"
                    }
                }
                // 我的自定义分类单独一段、新增表单紧跟其后，
                // 不再和一长串内置视频分类混在一起翻不到。
                Section("我的自定义分类") {
                    if groupedCategories.custom.isEmpty {
                        Text("还没有自定义分类，在下面添加。")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(groupedCategories.custom) { entry in
                        categoryEntryRow(entry)
                    }
                    addCategoryForm
                }
                Section("视频分类") {
                    ForEach(groupedCategories.builtin) { entry in
                        categoryEntryRow(entry)
                    }
                }
                Section {
                    Button("恢复默认", role: .destructive) {
                        settings = PosterWallSettings()
                    }
                }
            }
            .navigationTitle("自定义海报墙")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private func previewHeight(_ index: Int) -> CGFloat {
        guard layout == "masonry" else {
            return 70 * settings.cardScale
        }
        let ratios = DiscoverMasonryLayout.heightRatios
        return 62 * settings.cardScale
            * ratios[index % ratios.count]
    }

    private var groupedCategories:
        (custom: [PosterWallCategoryEntry],
         builtin: [PosterWallCategoryEntry]) {
        settings.categoryGroups(source: editSource)
    }

    private func categoryEntryRow(
        _ entry: PosterWallCategoryEntry
    ) -> some View {
        let all = settings.categories(source: editSource,
                                      includeHidden: true)
        let index = all.firstIndex { $0.id == entry.id } ?? 0
        return HStack(spacing: 10) {
            TextField("分类名", text: renameBinding(entry))
                .lineLimit(1)
            Spacer()
            Button {
                move(entry.id, by: -1)
            } label: {
                Image(systemName: "chevron.up")
            }
            .disabled(index == 0)
            Button {
                move(entry.id, by: 1)
            } label: {
                Image(systemName: "chevron.down")
            }
            .disabled(index >= all.count - 1)
            Button {
                toggleHidden(entry.id)
            } label: {
                Image(systemName: isHidden(entry.id)
                      ? "eye.slash" : "eye")
            }
            if entry.isCustom {
                Button(role: .destructive) {
                    settings.custom.removeAll {
                        $0.id == entry.id }
                } label: {
                    Image(systemName: "trash")
                }
            }
        }
        .buttonStyle(.droplet)
        .opacity(isHidden(entry.id) ? 0.45 : 1)
    }

    @ViewBuilder
    private var addCategoryForm: some View {
        TextField("分类名，如：港剧", text: $newName)
        if editSource == "douban" {
            Picker("类型", selection: $newKind) {
                Text("豆瓣电影标签").tag("doubanMovie")
                Text("豆瓣剧集标签").tag("doubanTV")
            }
            TextField("豆瓣标签，如：港剧 / 冷门佳片",
                      text: $newValue)
        } else {
            Picker("类型", selection: $newKind) {
                Text("TMDB 题材").tag("tmdbGenre")
                Text("TMDB 关键词").tag("tmdbKeyword")
            }
            if newKind == "tmdbGenre" {
                Picker("题材", selection: $newGenre) {
                    ForEach(Array(DiscoverFeed.tmdbCategories
                        .dropFirst(3)), id: \.id) { genre in
                        Text(genre.label).tag(genre.id)
                    }
                }
            } else {
                TextField("关键词，如：周星驰 / 宫崎骏",
                          text: $newValue)
            }
        }
        ConfirmActionButton(
            title: "确定添加分类",
            disabled: newName.trimmingCharacters(
                in: .whitespaces).isEmpty
                || (newKind != "tmdbGenre"
                    && newValue.trimmingCharacters(
                        in: .whitespaces).isEmpty)) {
            addCategory()
        }
        if let addStatus {
            InlineConfirmStatus(text: addStatus, succeeded: true)
        }
    }

    private func isHidden(_ id: String) -> Bool {
        settings.hidden.contains(settings.key(editSource, id))
    }

    private func toggleHidden(_ id: String) {
        let key = settings.key(editSource, id)
        if settings.hidden.contains(key) {
            settings.hidden.removeAll { $0 == key }
        } else {
            settings.hidden.append(key)
        }
    }

    private func renameBinding(
        _ entry: PosterWallCategoryEntry
    ) -> Binding<String> {
        Binding(
            get: { entry.label },
            set: { name in
                let key = settings.key(editSource, entry.id)
                if entry.isCustom {
                    if let index = settings.custom.firstIndex(
                        where: { $0.id == entry.id }) {
                        settings.custom[index].name = name
                    }
                } else if name.isEmpty {
                    settings.renamed.removeValue(forKey: key)
                } else {
                    settings.renamed[key] = name
                }
            })
    }

    private func move(_ id: String, by offset: Int) {
        var ids = settings.categories(source: editSource,
                                      includeHidden: true).map(\.id)
        guard let index = ids.firstIndex(of: id) else { return }
        let target = index + offset
        guard ids.indices.contains(target) else { return }
        ids.swapAt(index, target)
        let others = settings.order.filter {
            !$0.hasPrefix(editSource + ":") }
        settings.order = others + ids.map {
            settings.key(editSource, $0) }
    }

    private func addCategory() {
        let name = newName.trimmingCharacters(in: .whitespaces)
        let value = newKind == "tmdbGenre"
            ? newGenre
            : newValue.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !value.isEmpty else { return }
        settings.custom.append(PosterWallCustomCategory(
            id: "custom-" + UUID().uuidString,
            name: name, source: editSource,
            kind: newKind, value: value))
        addStatus = "已添加分类「\(name)」，在上面「我的自定义分类」里。"
        newName = ""
        newValue = ""
    }
}

/// 自定义页滑杆行：电视没有 Slider，换遥控 −/+ 步进。
struct WallSliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double

    var body: some View {
        VStack(alignment: .leading) {
            Text(title)
            #if os(tvOS)
            TVStepper(value: $value, range: range, step: step)
            #else
            Slider(value: $value, in: range, step: step)
            #endif
        }
    }
}

/// 自定义页个数行：电视没有 Stepper，同样换 −/+。
struct WallCountRow: View {
    let title: String
    @Binding var value: Int
    let range: ClosedRange<Int>

    var body: some View {
        #if os(tvOS)
        HStack {
            Text("\(title) \(value)")
            Spacer()
            Button {
                value = max(range.lowerBound, value - 1)
            } label: { Image(systemName: "minus.circle.fill") }
            .buttonStyle(.droplet)
            .disabled(value <= range.lowerBound)
            Button {
                value = min(range.upperBound, value + 1)
            } label: { Image(systemName: "plus.circle.fill") }
            .buttonStyle(.droplet)
            .disabled(value >= range.upperBound)
        }
        #else
        Stepper("\(title) \(value)", value: $value, in: range)
        #endif
    }
}
