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

    /// 点开找片源时带过去：找片源页拿海报 / 剧照
    /// 做整屏背景、预告接着播，小卡浮在上面。
    var sourceContext: SourceSearchContext {
        SourceSearchContext(title: title, poster: poster,
                            backdrop: backdrop, year: year,
                            rating: rating, overview: overview)
    }
}

/// 发现头图尺寸（真机反馈：大海报要填满，不要
/// 居中一张小海报、两边空着）。有横版剧照用剧照，
/// 只有竖版海报也整幅铺满、居中裁切；取图走
/// 最高清原图（TMDB original / 豆瓣 l 大图），
/// 铺满时尽量不糊。
enum DiscoverHeroLayout {
    /// 头图整幅铺满（不再居中封顶小海报）。
    static let fillsHero = true
    /// 大图不自动轮播：手指左右滑翻页，停在哪张看哪张。
    static let autoAdvances = false
    /// 竖海报不硬铺满横幅（会裁脸/看着失真）：整张
    /// 原比例靠右露出，左边留给片名信息，底垫同图模糊。
    /// 这条只管横屏——竖屏时大海报还是正常显示
    /// （真机要求）：整幅铺满，不做右边一张卡加
    /// 左边模糊垫底，竖海报在竖屏里比例本来就对。
    static let posterKeepsAspect = true
    static let portraitHeroFillsFullBleed = true

    /// 大图是否整幅铺满：有横版剧照整幅；竖屏时
    /// 只有竖海报也整幅正常显示；横屏只有竖海报
    /// 才整张靠右、模糊垫底防裁脸。
    static func heroFillsFullBleed(isPortrait: Bool,
                                   hasBackdrop: Bool) -> Bool {
        hasBackdrop || (isPortrait && portraitHeroFillsFullBleed)
    }
    /// 头图铺满屏宽，iPad Retina 需要约 2360px，
    /// 按 2400px 解码。
    static let imageMaxPixel = 1800
    /// 小卡解码上限：显示宽约 150-260pt，900px 已超
    /// Retina 需要；旧版 1600px 每张都大，滚动解码卡。
    static let cardMaxPixel = 900

    /// 全景大图高度：下面只留一排横向海报，横卡
    /// 高度比竖海报矮一大截，省出的高度全给大海报
    /// （真机要求）——大图再加高，下面的横排只在
    /// 屏底露头，往下滑才看全。
    static func panoramaHeight(isPad: Bool, isTV: Bool,
                               isMac: Bool,
                               cardScale: Double) -> CGFloat {
        let base: CGFloat
        if isTV {
            base = 720
        } else if isMac {
            base = 690
        } else {
            base = isPad ? 800 : 760
        }
        return base * CGFloat(0.85 + 0.15 * cardScale)
    }

    /// 大图下面只留一排（真机要求）：不再往下堆
    /// 宽卡/分类行/分类卡/高分榜，分类切换走
    /// 右上「…」菜单。
    static let rowsBelowHero = 1
    /// 下面一排改横向卡（16:9）：高度矮，给大海报
    /// 留出更大空间；背景是大海报向下延伸的模糊图，
    /// 和大图连成一整幅，不再是另一块底色。
    static let lowerRowIsLandscape = true
    static let lowerCardAspect: CGFloat = 16.0 / 9.0
    /// 竖屏时下边改竖式海报（真机要求）：横屏的
    /// 一排横卡在竖屏里又宽又矮、露不出几张；
    /// 竖屏换成 2:3 竖海报网格，列数随屏宽自适应、
    /// 行数随片单和列数自适应，往下滑看全。
    /// 横屏保持原来一排横卡，不动。
    static let portraitLowerIsVertical = true
    static let portraitCardAspect: CGFloat = 2.0 / 3.0

    /// 竖屏列数自适应：按目标卡宽算能排几列，
    /// 卡片大小调节越大列数越少；夹在 2...6 列，
    /// 分屏窄窗也不碎。iPad 竖屏约 5 列、手机约 3 列。
    static func portraitColumns(width: CGFloat, isPad: Bool,
                                cardScale: Double) -> Int {
        guard width > 0 else { return isPad ? 5 : 3 }
        let target = (isPad ? 132 : 112) * CGFloat(cardScale)
        let usable = max(0, width - 40)
        let columns = Int((usable + 12) / (target + 12))
        return min(6, max(2, columns))
    }

    /// 竖屏行数自适应：片单有多少、每行几列，
    /// 行数就长多少，不固定死一排。
    static func portraitRows(itemCount: Int,
                             columns: Int) -> Int {
        guard itemCount > 0, columns > 0 else { return 0 }
        return (itemCount + columns - 1) / columns
    }

    /// 竖屏大图高度随屏高收：横屏的 800/760 在
    /// 竖屏里会把下排竖海报挤到只露一条边。
    /// 竖屏大图占屏高约六成，下边第一屏能露出
    /// 一排多竖海报；不比横屏全景高更高。
    static func portraitHeroHeight(viewportHeight: CGFloat,
                                   isPad: Bool,
                                   cardScale: Double) -> CGFloat {
        let panorama = panoramaHeight(isPad: isPad, isTV: false,
                                      isMac: false,
                                      cardScale: cardScale)
        guard viewportHeight > 0 else { return panorama }
        let share: CGFloat = isPad ? 0.60 : 0.58
        return min(panorama,
                   max(400, viewportHeight * share))
    }
    /// 横屏大图高度随屏高收（真机反馈 1431）：
    /// 固定 800 在 iPad 横屏（屏高约 820）把下面
    /// 一排横卡顶到屏外、只露一条边，看着像没
    /// 显示。横屏先给底排留出整排高度（行标题 +
    /// 上下留白 + 横卡，扣掉浮层压住大图的重叠
    /// 和屏底小边距），剩下的才给大海报；屏够高
    /// 时仍是全景高度，不无谓变矮。
    static func landscapeHeroHeight(viewportHeight: CGFloat,
                                    isPad: Bool,
                                    cardScale: Double) -> CGFloat {
        let panorama = panoramaHeight(isPad: isPad, isTV: false,
                                      isMac: false,
                                      cardScale: cardScale)
        guard viewportHeight > 0 else { return panorama }
        let cardHeight = (isPad ? 122 : 102) * CGFloat(cardScale)
        // 行标题约 24 + 间距 8 + 横滑区上下留白 32。
        let rowBlock = 64 + cardHeight
        let reserve = rowBlock
            - DiscoverFloatingPolicy.overlap(isPad: isPad) + 10
        return min(panorama,
                   max(240, viewportHeight - reserve))
    }
    static let backgroundExtendsFromHero = true
    /// 底部小海报做浮层（真机要求）：整排压在
    /// 大海报下沿上，上下拖动时浮在上面，
    /// 不贴实底面板，见 DiscoverFloatingPolicy。
    static let lowerRowFloatsOverHero = true
    /// 下面一排海报正常显示、不给侧栏让位（真机
    /// 要求）：横排从左边缘按正常边距排，浮动玻璃
    /// 侧栏压在上面，海报从玻璃底下透出来，横滑
    /// 就能把被压住的那张滑出来看全。
    static let lowerRowIgnoresSidebarInset = true
    /// 字体也一样不让位（真机要求）：大图片名/评分/
    /// 按钮、行标题、左上「发现」都从左边缘正常排，
    /// 浮动玻璃侧栏压在上面、字从玻璃底下透出来，
    /// 不再单独给文字留一条沟槽。设置等文字页仍
    /// 避开侧栏，保证列表看得清、点得到。
    static let textIgnoresSidebarInset = true

    /// 大图左下热度行：第几名就是轮播顺序，不编造。
    static func rankLabel(index: Int) -> String {
        "本周热度第 \(index + 1)"
    }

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

/// 海报墙列数：选几列就是几列，iPad 不再偷偷多两列
/// （真机反馈：自定义写四列、墙上实际六列，排列不对）。
/// 卡片大小调节只影响横排卡尺寸，不再改列数。
enum DiscoverGridLayout {
    static func columns(layout: String) -> Int {
        switch layout {
        case "grid2": return 2
        case "grid4": return 4
        default: return 3
        }
    }
    static func masonryColumns(isPad: Bool) -> Int {
        isPad ? 4 : 2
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

/// 纵向滚动位置（内容顶边在滚动坐标系里的 minY）：
/// 驱动大海报视差覆盖，见 DiscoverParallaxPolicy。
private struct DiscoverScrollOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat,
                       nextValue: () -> CGFloat) {
        value = nextValue()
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
    /// 发现页导航路径：海报入口走值导航（value=片名），
    /// 搜索页返回键清路径弹回发现根页。普通
    /// NavigationLink(destination:) 不进路径，清路径
    /// 弹不回去——真机黑屏页返回键点了没反应就是这个。
    @State private var navPath: [SourceSearchContext] = []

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
    /// 大图翻页滚动位置（手指横滑停在哪张就是哪张）。
    @State private var heroScrollID: Int?
    @State private var page = 1
    @State private var loadingMore = false
    @State private var hasMore = true
    @State private var palette: PosterRGB?
    /// 顶部大海报正在播预告的片名（nil=没在播）与静音状态：
    /// 预告静音自动播，点右下喇叭开声，换片自动回静音。
    @State private var heroTrailerTitle: String?
    @State private var heroTrailerMuted = true
    /// 纵向滚动距离（上拉为正、下拉过滚为负）：
    /// 大海报视差覆盖用，跟手指走。
    @State private var heroScrollOffset: CGFloat = 0
    /// 当前窗口尺寸：竖屏下排改竖式海报、横屏保持
    /// 一排横卡，靠它判断方向（分屏/旋转都跟窗口走，
    /// 不看设备方向）。背景 GeometryReader 量根视图。
    @State private var viewportSize: CGSize = .zero
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init() {
        // 彻底改版一次性迁移：旧版存的网格布局会把
        // 新设计（一排横卡+浮层）挡在外面，真机上
        // 下边还是大竖海报墙。首帧前就迁回 rows，
        // 之后用户在「…」里改布局照常尊重。
        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: "discoverLayoutV2Migrated") {
            defaults.set(true, forKey: "discoverLayoutV2Migrated")
            defaults.set("rows", forKey: "discoverLayout")
        }
    }

    /// 是否竖屏排版（只手机/iPad；TV/Mac 不动）。
    /// 尺寸还没量到时手机按竖屏、iPad 按横屏起步，
    /// 避免首帧闪一下错排版。
    private var isPortraitLayout: Bool {
        #if os(iOS)
        guard viewportSize.width > 0 else {
            return !PadLayout.isPad
        }
        return PadLayout.isPortraitWindow(
            width: viewportSize.width,
            height: viewportSize.height)
        #else
        return false
        #endif
    }

    /// 视差只在手机/iPad 上（手指拉动）；TV/Mac
    /// 遥控器/滚轮保持原样，减动效开着也不动。
    private var parallaxScroll: CGFloat {
        #if os(iOS)
        return reduceMotion ? 0 : heroScrollOffset
        #else
        return 0
        #endif
    }

    /// 底部小海报浮层压住大海报下沿的高度
    /// （真机要求）：只在手机/iPad 的一排横卡
    /// 布局上浮，网格/列表墙和 TV/Mac 不动。
    private var floatingOverlap: CGFloat {
        #if os(iOS)
        guard layout == "rows" else { return 0 }
        return DiscoverFloatingPolicy.overlap(
            isPad: PadLayout.isPad)
        #else
        return 0
        #endif
    }

    /// 头图贴顶（含状态栏下），「发现」透明大字与控件
    /// 浮在上面。大海报整幅填满（见 DiscoverHeroLayout）。
    private var heroHeight: CGFloat {
        #if os(tvOS)
        return DiscoverHeroLayout.panoramaHeight(
            isPad: false, isTV: true, isMac: false,
            cardScale: wall.cardScale)
        #elseif os(macOS)
        return DiscoverHeroLayout.panoramaHeight(
            isPad: false, isTV: false, isMac: true,
            cardScale: wall.cardScale)
        #else
        // 竖屏大图随屏高收，给下排竖海报留出空间；
        // 横屏同样随屏高收，先保证下面一排横卡整排
        // 露在第一屏（固定 800 会把底排顶出屏外）。
        if isPortraitLayout {
            return DiscoverHeroLayout.portraitHeroHeight(
                viewportHeight: viewportSize.height,
                isPad: PadLayout.isPad,
                cardScale: wall.cardScale)
        }
        return DiscoverHeroLayout.landscapeHeroHeight(
            viewportHeight: viewportSize.height,
            isPad: PadLayout.isPad,
            cardScale: wall.cardScale)
        #endif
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
        // 选几列就是几列（手机/iPad 一致），排列对得上设置。
        let count = DiscoverGridLayout.columns(layout: layout)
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
                if DiscoverHeroLayout.heroFillsFullBleed(
                    isPortrait: isPortraitLayout,
                    hasBackdrop: item.backdrop != nil) {
                    // 整幅铺满正常显示：横版剧照居中裁切；
                    // 竖屏只有竖海报也整幅铺满（真机要求
                    // 大海报正常显示，不做右边一张卡），
                    // 偏上裁切保脸。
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
                } else {
                    // 横屏只有竖海报：不再硬铺满横幅裁脸失真。
                    // 同图模糊垫底，整张海报原比例（2:3）
                    // 靠右露出，左边留给片名/评分/按钮。
                    ZStack(alignment: .trailing) {
                        image.resizable().scaledToFill()
                            .frame(width: geo.size.width,
                                   height: heroHeight)
                            .blur(radius: 36)
                            .saturation(1.12)
                            .overlay(Color.black.opacity(0.42))
                            .drawingGroup()
                        // 左侧压暗收住：片名区安静，
                        // 向右渐渐放开接到海报本身，
                        // 不再是左右两张图拼的硬缝。
                        LinearGradient(
                            stops: [
                                .init(color: .black.opacity(0.55),
                                      location: 0),
                                .init(color: .black.opacity(0.18),
                                      location: 0.55),
                                .init(color: .clear, location: 0.85),
                            ],
                            startPoint: .leading,
                            endPoint: .trailing)
                        image.resizable().scaledToFit()
                            .frame(height: heroHeight)
                            // 海报左缘渐隐进模糊底，
                            // 接缝融成一整幅。
                            .mask {
                                LinearGradient(
                                    stops: [
                                        .init(color: .clear,
                                              location: 0),
                                        .init(color: .black,
                                              location: 0.22),
                                        .init(color: .black,
                                              location: 1),
                                    ],
                                    startPoint: .leading,
                                    endPoint: .trailing)
                            }
                            .shadow(color: .black.opacity(0.35),
                                    radius: 18, x: -8)
                    }
                    .frame(width: geo.size.width,
                           height: heroHeight)
                    .clipped()
                }
            } placeholder: { MusePosterPlaceholder() }
            .frame(width: geo.size.width, height: heroHeight)
            .clipped()
        }
        .frame(maxWidth: .infinity)
        .frame(height: heroHeight)
        .clipped()
    }

    // 拆小 body，防 SwiftUI 表达式 type-check 超时（Release #14）。
    private func heroPage(index: Int, item: DiscoverItem) -> some View {
                                  NavigationLink(value: item.sourceContext) {
                                    ZStack(alignment: .bottom) {
                                        // 纵向视差：上拉画面微微
                                        // 放大、下拉缩下，软曲线
                                        // 跟手不生硬；片名信息
                                        // 不跟着缩放，只淡出。
                                        ZStack {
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
                                        }
                                        .scaleEffect(
                                            DiscoverParallaxPolicy
                                                .imageScale(
                                                    scroll: parallaxScroll,
                                                    heroHeight: heroHeight),
                                            anchor: .center)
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
                                        // 上拉视差变暗：海报排盖
                                        // 上来时大图退成背景层，
                                        // 逐渐暗下去不抢前景。
                                        Color.black.opacity(
                                            DiscoverParallaxPolicy
                                                .dimOpacity(
                                                    scroll: parallaxScroll,
                                                    heroHeight: heroHeight))
                                            .frame(height: heroHeight)
                                            .allowsHitTesting(false)
                                        // 翻页过渡：片名信息反向
                                        // 滑入 + 淡入，比画面先
                                        // 一步落位（参考视频）。
                                        // 纵向拉动时信息先淡出
                                        // 上漂，不等被盖住。
                                        heroInfo(index: index, item: item)
                                            .opacity(DiscoverParallaxPolicy
                                                .infoOpacity(
                                                    scroll: parallaxScroll))
                                            .offset(y: DiscoverParallaxPolicy
                                                .infoOffset(
                                                    scroll: parallaxScroll))
                                            .scrollTransition(
                                                .interactive,
                                                axis: .horizontal
                                            ) { content, phase in
                                                content
                                                    .offset(x: reduceMotion
                                                        ? 0
                                                        : CinemaPagingPolicy
                                                            .infoSlide(
                                                                phase:
                                                                    phase.value))
                                                    .opacity(reduceMotion
                                                        ? 1
                                                        : CinemaPagingPolicy
                                                            .infoOpacity(
                                                                phase:
                                                                    phase.value))
                                            }
                                    }
                                  }
                                  .buttonStyle(.droplet)
                                  .accessibilityLabel("\(item.title)，点开搜索片源")
                                    .tag(index)
    }

    /// 全景大图左下信息（效果图定版）：热度行、大片名、
    /// 豆瓣/TMDB 评分行、一句简介、找片源/更多、轮播圆点。
    /// 全部左对齐压在预告画面上，右半边画面不挡。
    private func heroInfo(index: Int, item: DiscoverItem) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 5) {
                Image(systemName: "flame.fill")
                    .foregroundStyle(Theme.amber)
                Text(DiscoverHeroLayout.rankLabel(index: index))
                    .foregroundStyle(.white.opacity(0.92))
            }
            .font(.subheadline.weight(.semibold))
            .shadow(color: .black.opacity(0.55), radius: 6, y: 2)

            Text(item.title)
                .font(.system(size: PadLayout.isPad
                                  ? MuseDesign.heroTitlePad
                                  : MuseDesign.heroTitlePhone,
                              weight: .black, design: .serif))
                .foregroundStyle(.white)
                .lineLimit(2)
                .minimumScaleFactor(0.55)
                .shadow(color: .black.opacity(0.55),
                        radius: 10, y: 3)

            heroRatingLine(item: item)

            if let overview = item.overview, !overview.isEmpty {
                Text(overview)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.9))
                    .lineLimit(1)
                    .shadow(color: .black.opacity(0.55),
                            radius: 6, y: 2)
            }

            CineHeroActions(primaryTitle: "找片源",
                            secondaryTitle: "更多")
                .padding(.top, 3)

            heroDots(current: index)
                .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, PadLayout.isPad
                     ? MuseDesign.pagePaddingPad
                     : MuseDesign.pagePaddingPhone)
        // 底部小海报是浮在大图下沿的浮层，片名
        // 信息上移让出浮层压住的那一截，不叠字。
        .padding(.bottom, 30 + floatingOverlap)
        // 字体不给侧栏让位：片名/评分/按钮从左边缘
        // 正常排，浮动玻璃侧栏压在上面透出字来。
        #if !os(tvOS)
        .ignoresSafeArea(.container, edges: .leading)
        #endif
    }

    /// 评分行：绿「豆」标 + 分数 + 分类 + 年份，
    /// 没有评分就不显示标，不编造分数。
    private func heroRatingLine(item: DiscoverItem) -> some View {
        HStack(spacing: 7) {
            if let rating = item.rating, !rating.isEmpty {
                Text(source == "douban" ? "豆" : "TMDB")
                    .font(.caption.weight(.black))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(source == "douban"
                                ? Color(red: 0.13, green: 0.62,
                                        blue: 0.35)
                                : Color(red: 0.05, green: 0.45,
                                        blue: 0.75),
                                in: RoundedRectangle(cornerRadius: 4))
                Text(rating)
                    .fontWeight(.bold)
                    .foregroundStyle(.white)
            }
            Text(categoryLabel(currentCategoryID))
                .foregroundStyle(.white.opacity(0.88))
            if let year = item.year, !year.isEmpty {
                Text("· \(year)")
                    .foregroundStyle(.white.opacity(0.88))
            }
        }
        .font(.subheadline)
        .shadow(color: .black.opacity(0.55), radius: 6, y: 2)
    }

    /// 轮播圆点在左下（系统圆点居中，和全景版式不对），
    /// 当前张拉长成小胶囊。
    private func heroDots(current: Int) -> some View {
        HStack(spacing: 6) {
            ForEach(0..<min(wall.heroCount, sortedItems.count),
                    id: \.self) { dot in
                Capsule()
                    .fill(.white.opacity(dot == current ? 0.95 : 0.45))
                    .frame(width: dot == current ? 20 : 7, height: 7)
            }
        }
        .accessibilityHidden(true)
    }

    /// 翻页扩展中的圆角：偏离停稳位置越远圆角
    /// 越大（缩成圆角卡），停稳归零；减动效不裁。
    private func heroCornerRadius(minX: CGFloat,
                                  width: CGFloat) -> CGFloat {
        if reduceMotion { return 0 }
        let phase = min(1, abs(minX / max(width, 1)))
        return CinemaPagingPolicy.pageCornerRadius(
            phase: Double(phase))
    }

    /// 大图翻页：手机/iPad 手指横滑分页，画面视差
    /// 慢移、整页轻微缩放变暗，停稳就是正图；
    /// 不自动轮播。TV/Mac 保持系统分页（遥控器焦点）。
    @ViewBuilder
    private var heroPager: some View {
        #if os(iOS)
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 0) {
                ForEach(Array(sortedItems
                    .prefix(wall.heroCount).enumerated()),
                        id: \.offset) { index, item in
                    // 扩展中的圆角：VisualEffect 没有
                    // clipShape（#40/#41 两次栽在这），
                    // 改用 GeometryReader 量页面偏离
                    // 停稳位置的比例，在真视图上裁，
                    // 停稳圆角归零接满整幅。
                    GeometryReader { geo in
                        heroPage(index: index, item: item)
                            .frame(width: geo.size.width,
                                   height: heroHeight)
                            .clipShape(RoundedRectangle(
                                cornerRadius: heroCornerRadius(
                                    minX: geo.frame(
                                        in: .named(
                                            "heroPagerScroll"))
                                        .minX,
                                    width: geo.size.width),
                                style: .continuous))
                    }
                    .frame(height: heroHeight)
                        .containerRelativeFrame(.horizontal)
                        .id(index)
                        .scrollTransition(
                            .interactive, axis: .horizontal
                        ) { content, phase in
                            // 下一张从中间位置扩展：
                            // 以中心为锚点缩小成圆角卡，
                            // 滑到停稳展开成整幅大海报。
                            content
                                .offset(x: reduceMotion
                                    ? 0
                                    : CinemaPagingPolicy
                                        .imageParallax(
                                            phase: phase.value))
                                .scaleEffect(reduceMotion
                                    ? 1
                                    : CinemaPagingPolicy
                                        .pageScale(
                                            phase: phase.value))
                                .opacity(reduceMotion
                                    ? 1
                                    : CinemaPagingPolicy
                                        .pageOpacity(
                                            phase: phase.value))
                        }
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .coordinateSpace(name: "heroPagerScroll")
        .scrollPosition(id: $heroScrollID)
        .onChange(of: heroScrollID) { _, newValue in
            if let newValue, newValue != heroIndex {
                withAnimation(.easeInOut(duration: 0.35)) {
                    heroIndex = newValue
                }
            }
        }
        #else
        TabView(selection: $heroIndex) {
            ForEach(Array(sortedItems.prefix(wall.heroCount)
                .enumerated()), id: \.offset) { index, item in
                heroPage(index: index, item: item)
            }
        }
        #if os(macOS)
        .tabViewStyle(.automatic)
        #else
        .tabViewStyle(.page(indexDisplayMode: .never))
        #endif
        #endif
    }

    @ViewBuilder
    private var heroCarousel: some View {
                        if !sortedItems.isEmpty {
                            heroPager
                            .frame(height: heroHeight)
                            // 预告喇叭键浮在右下，点一下开声
                            .overlay(alignment: .bottomTrailing) {
                                if heroTrailerTitle != nil {
                                    HeroTrailerMuteButton(
                                        muted: $heroTrailerMuted)
                                        .padding(.trailing, 16)
                                        .padding(.bottom, 34)
                                        // 上拉时跟片名一起淡出，
                                        // 不浮在盖上来的海报排上。
                                        .opacity(DiscoverParallaxPolicy
                                            .infoOpacity(
                                                scroll: parallaxScroll))
                                }
                            }
                            .onChange(of: heroIndex) { _, newValue in
                                // 手滑翻页换片，预告回静音，
                                // 不突然出声；不自动轮播。
                                heroTrailerMuted = true
                                if heroScrollID != newValue {
                                    heroScrollID = newValue
                                }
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
        NavigationLink(value: item.sourceContext) {
            listRowLabel(item: item)
        }
        .buttonStyle(.droplet)
        .onAppear { autoLoadIfNearEnd(index) }
    }

    private func listRowLabel(item: DiscoverItem) -> some View {
        HStack(spacing: 12) {
            CachedPosterImage(url: URL(string: item.poster ?? ""),
                              maxPixel: 600) { image in
                // 原比例完整显示，不裁切（同海报墙）。
                OriginalPosterImage(image: image)
            } placeholder: { MusePosterPlaceholder() }
            .frame(width: 84 * wall.cardScale,
                   height: 120 * wall.cardScale)
            .clipShape(RoundedRectangle(
                cornerRadius: MuseDesign.posterCornerRadius,
                style: .continuous))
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
        return DiscoverGridLayout.masonryColumns(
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
        NavigationLink(value: item.sourceContext) {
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
            MuseDesign.placeholderGradient
                .frame(height: 340)
                #if os(iOS)
                .ignoresSafeArea(.container, edges: .top)
                #endif
        }
    }

    private var loadedContent: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                // 视差覆盖：大海报钉在顶部慢移（补偿
                // 位移抵消约三分之二滚动），下面的
                // 海报排在上层像一张纸盖上来；下拉
                // 过滚大图缩下、松手跟手指回来。
                heroCarousel
                    .offset(y: DiscoverParallaxPolicy
                        .heroOffset(scroll: parallaxScroll))
                    .zIndex(0)
                posterLayout
                    // 底部小海报做浮层：整排抬起来压在
                    // 大海报下沿上，上下拖动时再多浮
                    // 一点（上拉）/沉一点（下拉），大图
                    // 在底下慢移变暗，层距拉得开。
                    .offset(y: -floatingOverlap
                            + (layout == "rows"
                               ? DiscoverFloatingPolicy
                                   .rowOffset(
                                       scroll: parallaxScroll)
                               : 0))
                    .zIndex(1)
                    // 网格/列表墙盖上来时要有实底，不然
                    // 大图从海报间隙里透出来穿帮。一排
                    // 横卡是浮层：不要实底面板，小海报
                    // 直接浮在大图上（延伸背景在横排
                    // 自己身上，拖动时会淡下去）。
                    .background {
                        if layout != "rows" {
                            // 不透明实底（氛围色渐沉到黑/白），
                            // 不用带大模糊的氛围层，滚动不卡。
                            LinearGradient(
                                colors: Theme.isLight
                                    ? [ambience.scaled(1.9).color,
                                       Color.white]
                                    : [ambience.scaled(0.55).color,
                                       Color.black],
                                startPoint: .top, endPoint: .bottom)
                            // 静止时透明（保持原来的氛围底），
                            // 一上拉就快速实起来盖住大图。
                            .opacity(parallaxScroll > 0
                                     ? min(1, Double(parallaxScroll) / 60)
                                     : 0)
                        }
                    }
                if loadingMore {
                    PosterWallSkeleton(label: "海报加载中…",
                                       compact: true)
                        .padding(.bottom, 10)
                        .zIndex(1)
                }
            }
            .background {
                GeometryReader { geo in
                    Color.clear.preference(
                        key: DiscoverScrollOffsetKey.self,
                        value: geo.frame(
                            in: .named("discoverScroll")).minY)
                }
            }
        }
        .coordinateSpace(name: "discoverScroll")
        .onPreferenceChange(DiscoverScrollOffsetKey.self) { minY in
            // 量化到 1pt 再写状态，滚动时不无谓重绘。
            let offset = -minY
            if abs(offset - heroScrollOffset) >= 1 {
                heroScrollOffset = offset
            }
        }
        #if os(iOS)
        // 头图贴顶铺满，连状态栏下一起填；iPad 上
        // 海报和字体都不给浮动侧栏让位，整页从左
        // 边缘正常排、从玻璃底下透出来（手机竖屏
        // 没有侧栏，左边照常避开刘海）。
        .ignoresSafeArea(.container,
                         edges: PadLayout.isPad
                             ? [.top, .leading] : .top)
        #endif
    }

    @ViewBuilder
    private var mainContent: some View {
        if loading && sortedItems.isEmpty {
            ScrollView {
                PosterWallSkeleton(label: "海报加载中…")
                    .padding(.top, 120)
            }
        } else if let error, sortedItems.isEmpty {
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

    private func migrateLayoutOnce() {
        if !rowsMigrated {
            rowsMigrated = true
            layout = "rows"
        }
        // V2 迁移在 init 里已做（首帧前），这里兜底
        // 同步 @AppStorage 镜像，避免旧值回写。
        if layout != "rows",
           !UserDefaults.standard.bool(
               forKey: "discoverLayoutV2Applied") {
            UserDefaults.standard.set(
                true, forKey: "discoverLayoutV2Applied")
            layout = "rows"
        }
        // 大图不自动轮播（真机要求）：手指左右滑翻页，
        // 停在哪张预告播哪张，不自己跳走。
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
                // 量窗口尺寸判横竖屏：旋转/分屏尺寸一变
                // 就更新，下排横卡/竖海报跟着切换。
                .background {
                    GeometryReader { proxy in
                        Color.clear
                            .onAppear {
                                viewportSize = proxy.size
                            }
                            .onChange(of: proxy.size) { _, size in
                                viewportSize = size
                            }
                    }
                }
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
                .navigationDestination(
                    for: SourceSearchContext.self) { context in
                    SearchView(initialKeyword: context.title,
                               onBack: { navPath.removeAll() },
                               context: context)
                        .environmentObject(store)
                }
                .task { migrateLayoutOnce() }
                .task(id: loadTaskID) { await load() }
                .task(id: heroItem?.poster) { await loadPalette() }
        }
    }

    /// 整页氛围色随当前海报走，光团缓慢漂移，
    /// 货架和玻璃控件折射的是活的光。
    private var discoverAmbience: some View {
        // 只留静态氛围底：动态光团是 20fps 大模糊重绘，
        // 向下滑海报时停顿卡顿的主因之一，撤掉。
        AmbienceSpillBackground(ambience: ambience)
            // 翻页换图，整页氛围色平滑换光不跳色。
            .animation(.easeInOut(duration: 0.65),
                       value: ambience)
    }

    /// 浮在海报墙上的头部：上边挂件合并成一排——
    /// 左边「发现」大字，右上只留助手和「…」更多。
    /// 自定义/数据源/分类/布局/排序/刷新全收进「…」，
    /// 不再三颗胶囊浮在海报上压字。
    private var headerOverlay: some View {
        // 左上「发现」大字撤掉：和顶栏/侧栏选中项
        // 重复，滚动时钉在左上压海报像水印（真机
        // 录屏）。只留右上助手和「…」。
        HStack(alignment: .top) {
            Spacer()
            headerControls
        }
        .padding(.horizontal, 14)
        .padding(.top, 2)
        // 「发现」大字也不给侧栏让位，从左边缘正常
        // 排、从浮动玻璃底下透出来；右上助手/…位置
        // 不变（Spacer 把它们顶在右端）。
        #if !os(tvOS)
        .ignoresSafeArea(.container, edges: .leading)
        #endif
        .environment(\.colorScheme, .dark)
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
            moreMenu
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .liquidGlassCapsule(onDark: true, shell: true)
        .topBarGlassRim(onDark: true)
        .padding(.top, 14)
    }

    /// 右上「…」：原来散在上边的挂件全合并到这里。
    private var moreMenu: some View {
        Menu {
            Button {
                showCustomize = true
            } label: {
                Label("自定义", systemImage: "slider.horizontal.3")
            }
            Section("数据源") {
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
            }
            Section(source == "douban" ? "豆瓣分类" : "TMDB 分类") {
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
            Section("海报布局") {
                ForEach([("rows", "分类横排"),
                         ("grid2", "大海报 · 两列"),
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
            Section("排序") {
                Button("热度排序") { sort = "hot" }
                Button("评分排序") { sort = "rating" }
                Button("年份排序") { sort = "year" }
            }
            Button {
                Task { await load() }
            } label: {
                Label("刷新", systemImage: "arrow.clockwise")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.headline)
                .foregroundStyle(.white)
                .frame(width: 42, height: 38)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("更多")
    }

    /// 大图下面只留一排（真机要求）：热门榜单
    /// 一排横滑，给大海报留出空间；不再往下堆
    /// 备受欢迎宽卡、分类行、分类浏览卡、高分榜。
    /// 换分类走右上「…」菜单，榜单跟着换。
    private var categoryRows: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            if isPortraitLayout {
                // 竖屏：下边改竖式海报网格，列数随
                // 屏宽自适应、行数随片单自适应，
                // 不再是横屏那一排横卡。
                if sortedItems.count >= 5 {
                    portraitPosterGrid(
                        title: categoryLabel(currentCategoryID),
                        items: sortedItems)
                } else if let first = rows.first {
                    portraitPosterGrid(title: first.label,
                                       items: first.items)
                }
            } else if CineBrowse.topTen(sortedItems).count >= 5 {
                CineTop10Row(items: CineBrowse.topTen(sortedItems),
                             title: categoryLabel(currentCategoryID),
                             scale: wall.cardScale,
                             heroItem: heroItem,
                             floatScroll: parallaxScroll)
            } else if let first = rows.first {
                // 片单太少凑不齐榜单时，退回当前类一排。
                categoryRow(first)
            }
        }
        // 旋转切换横卡/竖海报时柔和过渡，不硬跳。
        .animation(reduceMotion ? nil
                   : .easeInOut(duration: 0.35),
                   value: isPortraitLayout)
        // 浮层整排上抬压住大图下沿，底部多留
        // 同样高度，延伸背景仍铺到原来位置不露边。
        .padding(.bottom, 28 + floatingOverlap)
        // 背景随大海报延伸下来：同一张图模糊压暗垫在
        // 横排后面，翻页换图跟着换，和大图连成一幅；
        // 延伸背景同样不给侧栏让位，铺到左边缘。
        // 上下拖动时这块底淡下去，小海报直接浮在
        // 变暗的大图上，不像一张纸盖上来。
        .background {
            heroExtensionBackground
                .opacity(DiscoverFloatingPolicy
                    .sheetOpacity(scroll: parallaxScroll))
                #if !os(tvOS)
                .ignoresSafeArea(.container, edges: .leading)
                #endif
        }
        .environment(\.colorScheme, .dark)
    }

    /// 竖屏下排：竖式海报（2:3）网格。列数随屏宽
    /// 自适应（iPad 约 5 列、手机约 3 列，卡片大小
    /// 调节照常增减），行数随片单自适应往下长，
    /// 整页下滑看全；第一排仍浮在大海报下沿上，
    /// 拖动阴影跟手，和横屏浮层同一套感觉。
    /// 片名排海报下面一行、评分小胶囊压右上，
    /// 排名小数字压左上，不编造。
    private func portraitPosterGrid(title: String,
                                    items: [DiscoverItem])
        -> some View {
        let columnCount = DiscoverHeroLayout.portraitColumns(
            width: viewportSize.width,
            isPad: PadLayout.isPad,
            cardScale: wall.cardScale)
        let gridColumns = Array(
            repeating: GridItem(.flexible(), spacing: 12),
            count: columnCount)
        return VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.title3.weight(.black))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.55),
                        radius: 5, y: 1)
                .padding(.horizontal, PadLayout.isPad ? 24 : 16)
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: gridColumns, spacing: 16) {
                ForEach(Array(items.enumerated()),
                        id: \.element.id) { index, item in
                    NavigationLink(value: item.sourceContext) {
                        DiscoverCard(
                            item: item,
                            aspectRatio: DiscoverHeroLayout
                                .portraitCardAspect)
                            .overlay(alignment: .topLeading) {
                                // 排名小数字压竖海报左上，
                                // 顺序就是榜单顺序。
                                Text("\(index + 1)")
                                    .font(.caption.weight(.black))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 3)
                                    .background(
                                        .black.opacity(0.55),
                                        in: Capsule())
                                    .padding(6)
                            }
                            // 浮层投影：静止离开大图一层，
                            // 上下拖动时变大变深。
                            .shadow(
                                color: .black.opacity(
                                    DiscoverFloatingPolicy
                                        .shadowOpacity(
                                            scroll: parallaxScroll)),
                                radius: DiscoverFloatingPolicy
                                    .shadowRadius(
                                        scroll: parallaxScroll),
                                y: DiscoverFloatingPolicy
                                    .shadowY(
                                        scroll: parallaxScroll))
                    }
                    .buttonStyle(.droplet)
                    .accessibilityLabel(
                        "第 \(index + 1) 名，\(item.title)，点开搜索片源")
                }
            }
            .padding(.horizontal, PadLayout.isPad ? 24 : 16)
            // 上下留浮层阴影空间，拖动投影不被裁。
            .padding(.vertical, 8)
        }
        .padding(.top, 2)
        // 海报和标题字体都不给侧栏让位（竖屏本来
        // 是顶栏，这里和横屏保持同一套）。
        #if !os(tvOS)
        .ignoresSafeArea(.container, edges: .leading)
        #endif
    }

    /// 大海报延伸背景：当前大图的剧照/海报模糊后
    /// 从大图下沿接下去，顶部与大图底部压暗融在一起，
    /// 向下渐渐沉到深色，横排海报浮在这层延伸上。
    @ViewBuilder
    private var heroExtensionBackground: some View {
        ZStack {
            AmbienceSpillBackground(ambience: ambience)
            if let heroItem {
                CachedPosterImage(
                    url: URL(string: heroItem.backdrop
                             ?? heroItem.poster ?? ""),
                    maxPixel: 900) { image in
                    image.resizable().scaledToFill()
                        .blur(radius: 30)
                        .saturation(1.15)
                } placeholder: { Color.clear }
                .id(heroItem.id)
                .transition(.opacity)
            }
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.82), location: 0),
                    .init(color: .black.opacity(0.38), location: 0.35),
                    .init(color: .black.opacity(0.72), location: 1),
                ],
                startPoint: .top, endPoint: .bottom)
        }
        .clipped()
        .animation(.easeInOut(duration: 0.65),
                   value: heroItem?.id)
        .allowsHitTesting(false)
    }

    private func categoryRow(_ row: DiscoverRow) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            CineRowHeader(title: row.label,
                          subtitle: "\(row.items.count) 部")
                .padding(.horizontal, 14)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: wall.cardSpacing) {
                    ForEach(row.items) { item in
                        NavigationLink(value: item.sourceContext) {
                            DiscoverRowCard(
                                item: item,
                                scale: wall.cardScale,
                                floatScroll: parallaxScroll)
                        }
                        .buttonStyle(.droplet)
                        .accessibilityLabel(
                            "\(item.title)，点开搜索片源")
                    }
                }
                .padding(.horizontal, 14)
                // 浮层阴影空间，拖动变大不被裁。
                .padding(.vertical, 16)
            }
        }
        .padding(.vertical, 14)
        // 兜底一排海报和行标题字体都不给侧栏让位，
        // 从左边缘正常排、从玻璃底下透出来。
        #if !os(tvOS)
        .ignoresSafeArea(.container, edges: .leading)
        #endif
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
        rows = fetched.map { row in
            DiscoverRow(id: row.id, label: row.label,
                        items: DiscoverFeed.deduped(row.items))
        }
        items = DiscoverFeed.deduped(
            fetched.first?.items ?? [])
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
            items = DiscoverFeed.deduped(fetched)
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
            // 按 id 和片名双重去重：分页接口会把
            // 同一部片换 id 再给一遍，海报墙就重复。
            let knownIDs = Set(items.map(\.id))
            let knownTitles = Set(items.map(\.title))
            let fresh = DiscoverFeed.deduped(fetched).filter {
                !knownIDs.contains($0.id)
                    && !knownTitles.contains($0.title)
            }
            if fresh.isEmpty {
                hasMore = false
            } else {
                items += fresh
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
    /// 片单去重：同 id 或同片名只留第一张，保序。
    static func deduped(_ items: [DiscoverItem])
        -> [DiscoverItem] {
        var seenIDs = Set<String>()
        var seenTitles = Set<String>()
        return items.filter {
            seenIDs.insert($0.id).inserted
                && seenTitles.insert($0.title).inserted
        }
    }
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
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topTrailing) {
                CachedPosterImage(
                    url: URL(string: item.poster ?? ""),
                    maxPixel: DiscoverHeroLayout.cardMaxPixel
                ) { image in
                    ZStack {
                        MuseDesign.placeholderGradient
                        image.resizable().scaledToFit()
                    }
                    .aspectRatio(aspectRatio, contentMode: .fit)
                    .clipped()
                } placeholder: {
                    MusePosterPlaceholder()
                        .aspectRatio(aspectRatio, contentMode: .fill)
                }
                if let rating = item.rating {
                    // 简单实底小胶囊，不用玻璃材质：
                    // 每张卡都模糊是滚动卡顿源之一。
                    Label(rating, systemImage: "star.fill")
                        .font(.caption2.bold())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(.black.opacity(0.55),
                                    in: Capsule())
                        .padding(6)
                }
            }
            .clipShape(RoundedRectangle(
                cornerRadius: MuseDesign.posterCornerRadius,
                style: .continuous))
            .overlay(RoundedRectangle(
                cornerRadius: MuseDesign.posterCornerRadius,
                style: .continuous))
                .strokeBorder(Theme.amber,
                              lineWidth: focused ? 3.5 : 0))
            // 片名排在海报下面一行，不再压图叠字，
            // 整墙对齐成行；放大镜图标去掉。
            Text(item.title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        #if os(tvOS)
        .scaleEffect(focused ? 1.07 : 1)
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
    /// 纵向拖动距离：浮层阴影/放大随拖动变，
    /// 见 DiscoverFloatingPolicy（兜底一排同榜单排）。
    var floatScroll: CGFloat = 0
    @Environment(\.isFocused) private var focused

    /// 下面一排横向卡（16:9，真机要求）：高度矮，
    /// 给大海报留空间。有横版剧照铺满；只有竖海报
    /// 时同图模糊垫底、整张靠右露出，不拉伸不变形。
    private var cardSize: CGSize {
        let height: CGFloat
        #if os(tvOS)
        height = 156
        #elseif os(macOS)
        height = 128
        #else
        height = PadLayout.isPad ? 122 : 102
        #endif
        let h = height * scale
        return CGSize(width: h * DiscoverHeroLayout.lowerCardAspect,
                      height: h)
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
                CachedPosterImage(
                    url: URL(string: item.backdrop ?? item.poster ?? ""),
                    maxPixel: DiscoverHeroLayout.cardMaxPixel
                ) { image in
                    if item.backdrop != nil {
                        image.resizable().scaledToFill()
                    } else {
                        ZStack(alignment: .trailing) {
                            image.resizable().scaledToFill()
                                .blur(radius: 18)
                                .overlay(Color.black.opacity(0.32))
                            image.resizable().scaledToFit()
                        }
                    }
                } placeholder: { MusePosterPlaceholder() }
                .frame(width: cardSize.width,
                       height: cardSize.height)
                .clipped()
                if let rating = item.rating {
                    Label(rating, systemImage: "star.fill")
                        .font(.caption2.bold())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(.black.opacity(0.55),
                                    in: Capsule())
                        .padding(6)
                }
            }
            .frame(width: cardSize.width, height: cardSize.height)
            .overlay(alignment: .bottomLeading) {
                // 片名压横卡左下，不再在卡下面占一行高度。
                Text(item.title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .shadow(color: .black.opacity(0.7),
                            radius: 4, y: 1)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 8)
                    .frame(width: cardSize.width,
                           alignment: .leading)
                    .background(LinearGradient(
                        colors: [.clear, .black.opacity(0.62)],
                        startPoint: .top, endPoint: .bottom))
            }
            .clipShape(RoundedRectangle(
                cornerRadius: MuseDesign.posterCornerRadius,
                style: .continuous))
            .overlay(RoundedRectangle(
                cornerRadius: MuseDesign.posterCornerRadius,
                style: .continuous))
                .strokeBorder(
                    .white.opacity(focused ? 1
                        : DiscoverFloatingPolicy
                            .rimOpacity(scroll: floatScroll)),
                    lineWidth: focused ? 3 : 1))
            // 浮在大海报上的投影，拖动时变大变深。
            .scaleEffect(DiscoverFloatingPolicy
                .cardScale(scroll: floatScroll))
            .shadow(color: .black.opacity(DiscoverFloatingPolicy
                        .shadowOpacity(scroll: floatScroll)),
                    radius: DiscoverFloatingPolicy
                        .shadowRadius(scroll: floatScroll),
                    y: DiscoverFloatingPolicy
                        .shadowY(scroll: floatScroll))
        #if os(tvOS)
        .scaleEffect(focused ? 1.06 : 1)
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
