import SwiftUI

// MARK: - 发现页（2026-12-25 定版重写）
//
// 放弃旧版发现逻辑，按用户参考软件的界面结构重写：
// 全幅大图（手指横滑翻页、预告静音自动播）整屏做底，
// 不取主色、不染色；上拉时大图不动，透明货架
// 浮在大图上盖上来，货架依次是今日热播横卡排、每个
// 分类一排海报（热门剧集/韩剧/美剧…全部往下排，
// 不只露一排推荐）、分类浏览卡排（点卡进该分类
// 海报墙页）、高分榜双面板；
// 竖屏大图
// 整幅、下方竖海报网格自适应列数。只借结构与节奏，
// 原创实现（共用层见 ReferenceBrowse.swift）；
// 不加日历、云存储、Trakt、观影统计、追剧提醒。
// 旧布局模式（分类横排/网格/列表/不规律大小）已删，
// 自定义保留分类、数据源、排序，以及每个分类
// 自己的海报卡片定义（特大/大/中/小 × 横/竖，
// 默认自动跟随货架错落节奏）。

/// 发现页片目：豆瓣热门 + TMDB 趋势（用户自己的密钥）。
struct DiscoverItem: Identifiable, Codable {
    var id: String
    var title: String
    var poster: String?
    var rating: String?
    var year: String?
    var overview: String?
    /// 横版剧照（TMDB backdrop）；横卡与大图优先用它，
    /// 没有时竖海报原比例靠右、模糊垫底，不裁脸。
    var backdrop: String? = nil
    /// 类型（TMDB genre_ids 映射，豆瓣没有就不显示）。
    var genres: [String] = []
    /// 豆瓣条目 id/类型（豆瓣源片目自带）：大图与
    /// 详情预告优先取豆瓣预告片，不用 TMDB 密钥。
    var doubanID: String? = nil
    var doubanType: String? = nil

    /// 点开找片源时带过去：找片源页拿海报 / 剧照
    /// 做整屏背景、预告接着播，小卡浮在上面。
    var sourceContext: SourceSearchContext {
        SourceSearchContext(title: title, poster: poster,
                            backdrop: backdrop, year: year,
                            rating: rating, overview: overview,
                            genres: genres,
                            doubanID: doubanID,
                            doubanType: doubanType)
    }
}

/// 大图本身的规则（尺寸走 ReferenceBrowsePolicy）。
enum DiscoverHeroLayout {
    /// 大图整幅铺满，不居中一张小海报、两边空着。
    static let fillsHero = true
    /// 大图不自动轮播：手指左右滑翻页，停在哪张看哪张。
    static let autoAdvances = false
    /// 横屏只有竖海报时整张原比例靠右、模糊垫底，
    /// 不硬铺满横幅裁脸；竖屏竖海报整幅正常显示。
    static let posterKeepsAspect = true
    static let portraitHeroFillsFullBleed = true

    static func heroFillsFullBleed(isPortrait: Bool,
                                   hasBackdrop: Bool) -> Bool {
        hasBackdrop || (isPortrait && portraitHeroFillsFullBleed)
    }
    /// 大图铺满屏宽，iPad Retina 需要约 2360px，
    /// 按 1800px 解码兼顾清晰与滚动。
    static let imageMaxPixel = 1800
    /// 小卡解码上限：显示宽约 120-270pt，900px 已超
    /// Retina 需要；再大滚动解码卡。
    static let cardMaxPixel = 900
    /// 横卡 16:9。
    static let lowerCardAspect: CGFloat = 16.0 / 9.0
    static let portraitCardAspect: CGFloat = 2.0 / 3.0

    /// 大图左下热度行：第几名就是翻页顺序，不编造。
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

    /// 竖屏网格列数自适应：按目标卡宽算能排几列，
    /// 夹在 2...6 列，分屏窄窗也不碎。
    /// iPad 竖屏约 5 列、手机约 3 列。
    static func portraitColumns(width: CGFloat,
                                isPad: Bool) -> Int {
        guard width > 0 else { return isPad ? 5 : 3 }
        let padding = isPad
            ? ReferenceBrowsePolicy.contentPaddingPad
            : ReferenceBrowsePolicy.contentPaddingPhone
        let target: CGFloat = isPad ? 132 : 104
        let spacing = ReferenceBrowsePolicy.cardSpacing
        let usable = max(0, width - padding * 2)
        let columns = Int((usable + spacing) / (target + spacing))
        return min(6, max(2, columns))
    }
}

/// 一个分类的片单行：分类浏览卡与推荐排的数据来源。
struct DiscoverRow: Identifiable, Codable {
    var id: String
    var label: String
    var items: [DiscoverItem]
}

/// 货架排版节奏：布局要有横有竖、有大有小，
/// 不能每排都一个模子。分类排按顺序轮换六种：
/// 中竖 → 中横 → 大竖 → 横竖混合 → 小竖 → 大横，
/// 往下滑大小错落；混合排同一排里大竖、横、
/// 小竖、大横、中竖交替，底边对齐。
enum DiscoverShelfStyle: CaseIterable {
    case portrait
    case landscape
    case portraitLarge
    case mixed
    case portraitCompact
    case landscapeLarge

    static func at(_ index: Int) -> DiscoverShelfStyle {
        let all = allCases
        return all[((index % all.count) + all.count) % all.count]
    }

    /// 这一排第 itemIndex 张卡的朝向与尺寸。
    func cardSpec(isPad: Bool, itemIndex: Int)
        -> (isLandscape: Bool, size: CGSize) {
        switch self {
        case .portrait:
            return (false, isPad
                ? CGSize(width: 148, height: 222)
                : CGSize(width: 116, height: 174))
        case .landscape:
            return (true, ReferenceBrowsePolicy
                .landscapeCardSize(isPad: isPad))
        case .portraitLarge:
            return (false, isPad
                ? CGSize(width: 188, height: 282)
                : CGSize(width: 144, height: 216))
        case .portraitCompact:
            return (false, isPad
                ? CGSize(width: 112, height: 168)
                : CGSize(width: 88, height: 132))
        case .landscapeLarge:
            return (true, isPad
                ? CGSize(width: 360, height: 202)
                : CGSize(width: 288, height: 162))
        case .mixed:
            switch ((itemIndex % 5) + 5) % 5 {
            case 0: // 大竖
                return (false, isPad
                    ? CGSize(width: 176, height: 264)
                    : CGSize(width: 136, height: 204))
            case 1: // 中横
                return (true, ReferenceBrowsePolicy
                    .landscapeCardSize(isPad: isPad))
            case 2: // 小竖
                return (false, isPad
                    ? CGSize(width: 118, height: 177)
                    : CGSize(width: 92, height: 138))
            case 3: // 大横
                return (true, isPad
                    ? CGSize(width: 340, height: 191)
                    : CGSize(width: 272, height: 153))
            default: // 中竖
                return (false, isPad
                    ? CGSize(width: 148, height: 222)
                    : CGSize(width: 116, height: 174))
            }
        }
    }
}

/// 分类海报墙页路由：点分类浏览卡（或分类排标题）
/// 推入，只带 id/名/数据源，片单从 rows 现取、
/// 后续分页现拉，不把整份片单塞进导航路径。
struct DiscoverCategoryRoute: Hashable {
    var id: String
    var label: String
    var source: String
}

/// 热门演员（TMDB person/popular，用户自己的密钥；
/// 没密钥或豆瓣源时不显示，不编造演员）。
struct DiscoverActor: Identifiable {
    var id: Int
    var name: String
    var profile: String?
}

/// 海报卡片方向：自动跟随货架错落节奏，或
/// 该分类整排统一竖版 / 横版。
enum DiscoverCardOrientation: String, Codable, CaseIterable {
    case auto
    case portrait
    case landscape

    var label: String {
        switch self {
        case .auto: return "自动"
        case .portrait: return "竖版"
        case .landscape: return "横版"
        }
    }
}

/// 海报卡片大小四档：特大、大、中、小。
enum DiscoverCardSize: String, Codable, CaseIterable {
    case extraLarge
    case large
    case medium
    case small

    var label: String {
        switch self {
        case .extraLarge: return "特大"
        case .large: return "大"
        case .medium: return "中"
        case .small: return "小"
        }
    }
}

/// 一个分类的海报卡片定义：方向 + 大小。
/// 自动时大小不生效（整排按货架节奏横竖错落）；
/// 选了竖版/横版后整排统一成所选大小，
/// 竖版 2:3、横版 16:9，手机尺寸整体收一档。
struct DiscoverCardDefinition: Codable, Equatable {
    var orientation: DiscoverCardOrientation = .auto
    var size: DiscoverCardSize = .medium

    init(orientation: DiscoverCardOrientation = .auto,
         size: DiscoverCardSize = .medium) {
        self.orientation = orientation
        self.size = size
    }

    private enum CodingKeys: String, CodingKey {
        case orientation, size
    }

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        orientation = try box.decodeIfPresent(
            DiscoverCardOrientation.self,
            forKey: .orientation) ?? .auto
        size = try box.decodeIfPresent(
            DiscoverCardSize.self, forKey: .size) ?? .medium
    }

    /// 定义标签，如「特大竖」「中横」；自动就叫自动。
    var label: String {
        switch orientation {
        case .auto: return "自动"
        case .portrait: return size.label + "竖"
        case .landscape: return size.label + "横"
        }
    }

    /// 整排统一的卡片规格；自动返回 nil，
    /// 调用方继续用货架轮换样式。
    func cardSpec(isPad: Bool)
        -> (isLandscape: Bool, size: CGSize)? {
        switch orientation {
        case .auto:
            return nil
        case .portrait:
            let width: CGFloat
            switch size {
            case .extraLarge: width = isPad ? 232 : 176
            case .large: width = isPad ? 188 : 144
            case .medium: width = isPad ? 148 : 116
            case .small: width = isPad ? 112 : 88
            }
            return (false, CGSize(width: width,
                                  height: width * 1.5))
        case .landscape:
            let width: CGFloat
            switch size {
            case .extraLarge: width = isPad ? 440 : 336
            case .large: width = isPad ? 360 : 288
            case .medium: width = isPad ? 264 : 208
            case .small: width = isPad ? 200 : 160
            }
            return (true, CGSize(width: width,
                                 height: width * 9 / 16))
        }
    }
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

/// 发现自定义设置：分类（显隐/顺序/改名/新增）、
/// 每个分类的海报卡片定义与取数个数，JSON 存
/// AppStorage，改完即时生效。旧版存的卡片大小/
/// 间距/布局字段解码时自动忽略；新字段缺失时
/// 用默认值，旧设置不会因为加字段被整份丢掉。
struct PosterWallSettings: Codable, Equatable {
    var itemsPerRow: Int = 20
    var heroCount: Int = 8
    var hidden: [String] = []
    var order: [String] = []
    var renamed: [String: String] = [:]
    var custom: [PosterWallCustomCategory] = []
    /// 每分类卡片定义，键为 "数据源:分类id"，
    /// 豆瓣与 TMDB 同 id 分类互不串扰；没存的
    /// 分类就是自动。
    var cardDefinitions: [String: DiscoverCardDefinition] = [:]

    init(itemsPerRow: Int = 20, heroCount: Int = 8,
         hidden: [String] = [], order: [String] = [],
         renamed: [String: String] = [:],
         custom: [PosterWallCustomCategory] = [],
         cardDefinitions:
            [String: DiscoverCardDefinition] = [:]) {
        self.itemsPerRow = itemsPerRow
        self.heroCount = heroCount
        self.hidden = hidden
        self.order = order
        self.renamed = renamed
        self.custom = custom
        self.cardDefinitions = cardDefinitions
    }

    private enum CodingKeys: String, CodingKey {
        case itemsPerRow, heroCount, hidden, order
        case renamed, custom, cardDefinitions
    }

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        itemsPerRow = try box.decodeIfPresent(
            Int.self, forKey: .itemsPerRow) ?? 20
        heroCount = try box.decodeIfPresent(
            Int.self, forKey: .heroCount) ?? 8
        hidden = try box.decodeIfPresent(
            [String].self, forKey: .hidden) ?? []
        order = try box.decodeIfPresent(
            [String].self, forKey: .order) ?? []
        renamed = try box.decodeIfPresent(
            [String: String].self, forKey: .renamed) ?? [:]
        custom = try box.decodeIfPresent(
            [PosterWallCustomCategory].self,
            forKey: .custom) ?? []
        cardDefinitions = try box.decodeIfPresent(
            [String: DiscoverCardDefinition].self,
            forKey: .cardDefinitions) ?? [:]
    }

    /// 某分类的卡片定义（没定义过就是自动）。
    func cardDefinition(source: String, id: String)
        -> DiscoverCardDefinition {
        cardDefinitions[key(source, id)]
            ?? DiscoverCardDefinition()
    }

    mutating func setCardDefinition(
        _ definition: DiscoverCardDefinition,
        source: String, id: String) {
        cardDefinitions[key(source, id)] = definition
    }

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
}

/// 纵向滚动位置（内容顶边在滚动坐标系里的 minY）：
/// 驱动大图视差覆盖，见 DiscoverParallaxPolicy。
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
    @AppStorage("discoverSort") private var sort = "hot"
    /// iPad 侧栏置顶与否（外壳在 MuseApp/PadLayout，
    /// 这里只读它算大图信息区要不要给侧栏让位）。
    @AppStorage(PadLayout.pinnedKey) private var padSidebarPinned = true
    @State private var showCustomize = false
    /// 发现页导航路径：海报入口走值导航，搜索页
    /// 返回键清路径弹回发现根页。普通
    /// NavigationLink(destination:) 不进路径，清路径
    /// 弹不回去——真机黑屏页返回键点了没反应就是这个。
    /// 路径里混排找片源与分类页两种值，用
    /// NavigationPath；返回弹一层、找源页返回
    /// 从分类页进来时也只弹回分类页。
    @State private var navPath = NavigationPath()
    /// 大图找片源/更多/海报点按防重复推入：
    /// 点下立刻记片名、按钮变「找源中…」当场
    /// 反馈，导航弹回根页时清掉。
    @State private var openingHeroTitle: String?
    @State private var source = "douban"
    @State private var items: [DiscoverItem] = []
    @State private var rows: [DiscoverRow] = []
    @State private var actors: [DiscoverActor] = []
    @State private var loading = false
    /// 加载代次：快速切数据源/分类时旧请求回来不许覆盖新结果。
    @State private var loadGeneration = 0
    /// 货架其余分类还没补完（推入播放页时暂停
    /// 后台拉取，网速全给当前片；回发现页再补）。
    @State private var rowsIncomplete = false
    @State private var error: String?
    @State private var heroIndex = 0
    /// 大图翻页滚动位置（手指横滑停在哪张就是哪张）。
    @State private var heroScrollID: Int?
    @State private var page = 1
    @State private var loadingMore = false
    @State private var emptyPageStreak = 0
    @State private var hasMore = true
    /// 大图正在播预告的片名（nil=没在播）与静音状态：
    /// 预告静音自动播，点喇叭开声，换片自动回静音。
    @State private var heroTrailerTitle: String?
    @State private var heroTrailerMuted = true
    /// 纵向滚动距离（上拉为正、下拉过滚为负）：
    /// 大图视差覆盖用，跟手指走。
    @State private var heroScrollOffset: CGFloat = 0
    /// 当前窗口尺寸：竖屏下方改竖海报网格、横屏
    /// 货架排，靠它判断方向（分屏/旋转都跟窗口走，
    /// 不看设备方向）。背景 GeometryReader 量根视图。
    @State private var viewportSize: CGSize = .zero
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var wall: PosterWallSettings {
        PosterWallSettings.decode(customJSON)
    }

    private var wallBinding: Binding<PosterWallSettings> {
        Binding(get: { wall },
                set: { customJSON = $0.json })
    }

    private var isPad: Bool { PadLayout.isPad }

    /// 是否竖屏排版（只手机/iPad；TV/Mac 不动）。
    /// 尺寸还没量到时手机按竖屏、iPad 按横屏起步，
    /// 避免首帧闪一下错排版。
    private var isPortraitLayout: Bool {
        #if os(iOS)
        guard viewportSize.width > 0 else { return !isPad }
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

    private var contentPadding: CGFloat {
        isPad ? ReferenceBrowsePolicy.contentPaddingPad
              : ReferenceBrowsePolicy.contentPaddingPhone
    }

    private var shelfOverlap: CGFloat {
        ReferenceBrowsePolicy.shelfOverlap(isPad: isPad)
    }

    /// 大图高度走共用层：横屏占屏高约四分之三、
    /// 底排横卡整排露在第一屏；竖屏收至约六成。
    private var heroHeight: CGFloat {
        #if os(tvOS) || os(macOS)
        guard viewportSize.height > 0 else { return 640 }
        return min(720, viewportSize.height * 0.76)
        #else
        return ReferenceBrowsePolicy.heroHeight(
            viewport: viewportSize, isPad: isPad)
        #endif
    }

    /// 大图信息区左让位：大图本身整幅铺到浮动侧栏
    /// 底下（玻璃透出画面），片名/按钮留在内容区、
    /// 不被侧栏压住；顶栏/竖屏/手机只留正常边距。
    private var heroLeadingPadding: CGFloat {
        #if os(iOS)
        let shell = PadLayout.useShell(
            isPad: isPad, width: viewportSize.width)
        let pinned = shell && PadLayout.effectivePinned(
            pinned: padSidebarPinned,
            width: viewportSize.width,
            height: viewportSize.height)
        return pinned
            ? ReferenceBrowsePolicy.contentLeadingInset
                + contentPadding
            : contentPadding
        #else
        return contentPadding
        #endif
    }

    /// 货架左让位：iPad 横屏侧栏展开时让出整条
    /// 侧栏宽度，顶栏/竖屏/手机不让。
    private var shelfLeadingInset: CGFloat {
        #if os(iOS)
        guard isPad, padSidebarPinned,
              !isPortraitLayout else { return 0 }
        return ReferenceBrowsePolicy.contentLeadingInset
        #else
        return 0
        #endif
    }

    private var sortedItems: [DiscoverItem] {
        switch sort {
        case "rating":
            return items.sorted {
                (Double($0.rating ?? "") ?? 0)
                    > (Double($1.rating ?? "") ?? 0)
            }
        case "year":
            return items.sorted { ($0.year ?? "") > ($1.year ?? "") }
        default:
            return items
        }
    }

    private var heroItems: [DiscoverItem] {
        Array(sortedItems.prefix(max(1, wall.heroCount)))
    }

    private var currentHeroItem: DiscoverItem? {
        heroItems.indices.contains(heroIndex)
            ? heroItems[heroIndex] : heroItems.first
    }

    private func categoryLabel(_ id: String) -> String {
        wall.categories(source: source, includeHidden: true)
            .first { $0.id == id }?.label ?? "热门"
    }

    private var currentCategoryID: String {
        source == "douban" ? doubanCategory : tmdbCategory
    }

    /// 切分类真切换：改当前分类，loadTaskID 变化
    /// 触发 load() 重拉，hero 与货架跟着换片单。
    private func selectCategory(_ id: String) {
        guard id != currentCategoryID else { return }
        if source == "douban" {
            doubanCategory = id
        } else {
            tmdbCategory = id
        }
    }

    private func categoryRoute(id: String, label: String)
        -> DiscoverCategoryRoute {
        DiscoverCategoryRoute(id: id, label: label,
                              source: source)
    }

    private func posterURL(_ item: DiscoverItem) -> URL? {
        guard let poster = item.poster, !poster.isEmpty
        else { return nil }
        return URL(string: poster)
    }

    private func backdropURL(_ item: DiscoverItem) -> URL? {
        guard let backdrop = item.backdrop, !backdrop.isEmpty
        else { return nil }
        return URL(string: backdrop)
    }

    // MARK: 大图

    /// 大图图层：整幅填满不留空边。有横版剧照用剧照；
    /// 竖屏只有竖海报也整幅正常显示；横屏只有竖海报
    /// 整张靠右、模糊垫底防裁脸。定宽定高再裁，
    /// 防 scaledToFill 把整页撑宽（Pro 海报溢出教训）。
    private func heroImageLayer(item: DiscoverItem) -> some View {
        GeometryReader { geo in
            CachedPosterImage(
                url: URL(string: item.backdrop ?? item.poster ?? ""),
                maxPixel: DiscoverHeroLayout.imageMaxPixel
            ) { image in
                CineHeroImage(
                    image: image,
                    width: geo.size.width,
                    height: heroHeight,
                    mode: DiscoverHeroLayout.heroFillsFullBleed(
                        isPortrait: isPortraitLayout,
                        hasBackdrop: item.backdrop != nil)
                        ? .fill : .posterRight,
                    focalOffset: DiscoverHeroLayout.focalOffset(
                        width: geo.size.width,
                        height: heroHeight,
                        hasBackdrop: item.backdrop != nil))
            } placeholder: { MusePosterPlaceholder() }
            .frame(width: geo.size.width, height: heroHeight)
            .clipped()
        }
        .frame(maxWidth: .infinity)
        .frame(height: heroHeight)
        .clipped()
    }

    /// 当前大图自己播预告：海报打底，约 1 秒后静音
    /// 淡入，查不到保持海报，不飘粒子。预告整幅
    /// 铺满大图区域（2026-12-25 用户定版「把这个
    /// 区域铺满」），不再只占左侧一块、右边留海报；
    /// 没预告时仍是原比例海报靠右 + 模糊垫底。
    private func heroTrailerLayer(index: Int,
                                  item: DiscoverItem) -> some View {
        GeometryReader { geo in
            HeroTrailerOverlay(
                title: item.title,
                year: item.year,
                // 推入找片源/播放页后预告暂停，
                // 后台不抢带宽，优先当前片
                // （2026-12-27 用户定）。
                isActive: index == heroIndex
                    && navPath.isEmpty,
                muted: heroTrailerMuted,
                doubanID: item.doubanID,
                doubanType: item.doubanType
            ) { title, playing in
                if playing {
                    heroTrailerTitle = title
                } else if heroTrailerTitle == title {
                    heroTrailerTitle = nil
                }
            }
            .frame(width: geo.size.width, height: heroHeight)
            .clipped()
        }
        .frame(maxWidth: .infinity)
        .frame(height: heroHeight)
        .clipped()
    }

    /// 预取后面两张大图的预告直链并暖连接，
    /// 滑过去不用现查豆瓣等起播。
    private func prefetchHeroTrailers(after index: Int) {
        guard navPath.isEmpty else { return }
        for next in [index + 1, index + 2]
        where heroItems.indices.contains(next) {
            let item = heroItems[next]
            TrailerLookup.prefetchDoubanTrailer(
                title: item.title, year: item.year,
                subjectID: item.doubanID,
                subjectType: item.doubanType)
        }
    }

    /// 大图入口统一程序化推入找片源页：不靠
    /// NavigationLink 标签包裹整张大图（横滑分页 +
    /// 纵向滚动双层手势下点按被吞，真机点
    /// 「找片源」没反应）。点下先记状态给按钮
    /// 当场反馈，再推入；已在推入中不重复推。
    private func openHero(_ item: DiscoverItem) {
        guard openingHeroTitle == nil else { return }
        openingHeroTitle = item.title
        navPath.append(item.sourceContext)
    }

    // 拆小 body，防 SwiftUI 表达式 type-check 超时（Release #14）。
    private func heroPage(index: Int, item: DiscoverItem) -> some View {
        ZStack(alignment: .bottom) {
                // 上拉大图不动（不移不放大不变暗）；
                // 只有下拉过滚时缩下一点。
                ZStack {
                    heroImageLayer(item: item)
                    heroTrailerLayer(index: index, item: item)
                }
                .scaleEffect(
                    DiscoverParallaxPolicy.imageScale(
                        scroll: parallaxScroll,
                        heroHeight: heroHeight),
                    anchor: .center)
                // 不染色：大图/预告原样做底。底部只留
                // 一层很淡的黑，托住片名与缩略图白字，
                // 不带任何海报主色（红海报不再染红整页）。
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black.opacity(0.18),
                              location: 0.78),
                        .init(color: .black.opacity(0.38),
                              location: 1)
                    ],
                    startPoint: .center, endPoint: .bottom)
                    .allowsHitTesting(false)
                // 顶部压暗：玻璃控件浮在海报上也看得清。
                LinearGradient(
                    colors: [.black.opacity(0.5), .clear],
                    startPoint: .top, endPoint: .center)
                    .allowsHitTesting(false)
                // 翻页过渡：片名信息反向滑入 + 淡入；
                // 纵向上拉时信息和大图一起钉在原位，
                // 由盖上来的货架面自然遮住。
                heroInfo(index: index, item: item)
                    .scrollTransition(.interactive,
                                      axis: .horizontal) {
                        content, phase in
                        content
                            .offset(x: reduceMotion ? 0
                                : CinemaPagingPolicy.infoSlide(
                                    phase: phase.value))
                            .opacity(reduceMotion ? 1
                                : CinemaPagingPolicy.infoOpacity(
                                    phase: phase.value))
                    }
        }
        .contentShape(Rectangle())
        .onTapGesture { openHero(item) }
        .accessibilityLabel("\(item.title)，点开搜索片源")
        .accessibilityAddTraits(.isButton)
        .tag(index)
    }

    /// 大图左下信息：热度、片名、评分、简介、
    /// 找片源/更多、翻页圆点。全部左对齐压在
    /// 预告画面上，右半边画面不挡。
    private func heroInfo(index: Int, item: DiscoverItem) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            // 高级感：小字眉题 + 细线，不堆徽章。
            HStack(spacing: 10) {
                Text(categoryLabel(currentCategoryID))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white.opacity(0.85))
                Rectangle()
                    .fill(.white.opacity(0.45))
                    .frame(width: 44, height: 1)
            }
            .shadow(color: .black.opacity(0.55), radius: 6, y: 2)

            Text(item.title)
                .font(.system(size: isPad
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
                Text(overview.strippedHTML)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.9))
                    .lineLimit(2)
                    .frame(maxWidth: isPad ? 520 : 300, alignment: .leading)
                    .shadow(color: .black.opacity(0.55),
                            radius: 6, y: 2)
            }

            CineHeroActions(
                primaryTitle: openingHeroTitle == item.title
                    ? "找源中…" : "找片源播放",
                secondaryTitle: isHeroFavorite(item)
                    ? "已收藏" : "收藏",
                secondaryIcon: isHeroFavorite(item)
                    ? "checkmark" : "plus",
                onPrimary: { openHero(item) },
                onSecondary: { toggleHeroFavorite(item) })
                .padding(.top, 3)

        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, heroLeadingPadding)
        .padding(.trailing, contentPadding)
        // 货架面压住大图下沿，信息上移让出那一截。
        .padding(.bottom, shelfOverlap + (isPortraitLayout ? 88 : 30))
    }

    /// 评分行：来源标 + 真实分数 + 分类 + 年份 + 类型，
    /// 没有评分就不显示标，不编造分数。
    private func heroRatingLine(item: DiscoverItem) -> some View {
        HStack(spacing: 7) {
            if let rating = item.rating, !rating.isEmpty {
                Image(systemName: "star.fill")
                    .foregroundStyle(Theme.amber)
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
            if !item.genres.isEmpty {
                Text(item.genres.prefix(2)
                    .joined(separator: " · "))
                    .foregroundStyle(.white.opacity(0.88))
                    .lineLimit(1)
            }
        }
        .font(.subheadline)
        .shadow(color: .black.opacity(0.55), radius: 6, y: 2)
    }

    private func heroFavoriteItem(_ item: DiscoverItem) -> VodItem {
        VodItem(siteKey: "discover", siteName: "发现",
                vodId: item.id, title: item.title,
                pic: item.poster, remarks: nil,
                year: item.year, area: nil,
                typeName: item.genres.first, actor: nil,
                director: nil, content: item.overview,
                playFrom: nil, playURL: nil,
                score: item.rating)
    }
    private func isHeroFavorite(_ item: DiscoverItem) -> Bool {
        store.isFavorite(heroFavoriteItem(item))
    }
    private func toggleHeroFavorite(_ item: DiscoverItem) {
        store.toggleFavorite(heroFavoriteItem(item))
    }

    /// 右下轮播缩略图：点哪张跳哪张，当前张白描边，
    /// 替代圆点，干净高级（效果图定版）。
    private var heroThumbnails: some View {
        HStack(spacing: 8) {
            ForEach(Array(heroItems.prefix(5).enumerated()),
                    id: \.offset) { index, item in
                Button {
                    withAnimation(.easeInOut(duration: 0.35)) {
                        heroIndex = index
                        heroScrollID = index
                    }
                } label: {
                    CachedPosterImage(
                        url: posterURL(item),
                        maxPixel: 300) { image in
                        image.resizable().scaledToFill()
                    } placeholder: { MusePosterPlaceholder() }
                    .frame(width: isPad ? 64 : 46,
                           height: isPad ? 88 : 64)
                    .clipShape(RoundedRectangle(
                        cornerRadius: 8, style: .continuous))
                    .overlay {
                        RoundedRectangle(
                            cornerRadius: 8, style: .continuous)
                            .strokeBorder(
                                index == heroIndex
                                    ? Color.white : .clear,
                                lineWidth: 2.5)
                    }
                    .opacity(index == heroIndex ? 1 : 0.75)
                }
                .buttonStyle(.droplet)
                .accessibilityLabel("第 \(index + 1) 张，\(item.title)")
            }
        }
    }

    /// 分类胶囊：选中白底黑字，其余毛玻璃，点按真切换。
    private var categoryChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(wall.categories(source: source),
                        id: \.id) { category in
                    let selected = category.id == currentCategoryID
                    Button { selectCategory(category.id) } label: {
                        Text(category.label)
                            .font(.headline.weight(
                                selected ? .bold : .medium))
                            .foregroundStyle(selected
                                             ? .black : .white)
                            .padding(.horizontal, 22)
                            .padding(.vertical, 12)
                            .background(
                                selected ? Color.white
                                    : Color.black.opacity(0.42),
                                in: Capsule())
                            .shadow(color: .black.opacity(0.28),
                                    radius: 8, y: 3)
                            .overlay {
                                Capsule().strokeBorder(
                                    Color.white.opacity(
                                        selected ? 0 : 0.18),
                                    lineWidth: 1)
                            }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.droplet)
                    .accessibilityLabel(category.label)
                }
            }
            .padding(.horizontal, contentPadding)
            .padding(.vertical, 2)
        }
    }

    /// 翻页圆点在左下，当前张拉长成小胶囊。
    private func heroDots(current: Int) -> some View {
        HStack(spacing: 6) {
            ForEach(0..<heroItems.count, id: \.self) { dot in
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

    /// 大图翻页：手指横滑分页，画面视差慢移、整页
    /// 轻微缩放变暗，停稳就是正图；不自动轮播。
    /// TV/Mac 保持系统分页（遥控器焦点）。
    @ViewBuilder
    private var heroPager: some View {
        // 系统分页：自绘横滑 ScrollView 嵌在纵向
        // ScrollView 里，真机左右滑换不了片
        // （1701 反馈）。TabView 分页手势由系统
        // 管，找片源真按钮照常点。
        TabView(selection: $heroIndex) {
            ForEach(Array(heroItems.enumerated()),
                    id: \.offset) { index, item in
                heroPage(index: index, item: item)
                    .tag(index)
            }
        }
        #if os(macOS)
        .tabViewStyle(.automatic)
        #else
        .tabViewStyle(.page(indexDisplayMode: .never))
        #endif
    }

    @ViewBuilder
    private var heroCarousel: some View {
        if !heroItems.isEmpty {
            heroPager
                .frame(height: heroHeight)
                // 大图整幅铺到浮动侧栏底下，玻璃透出
                // 画面；信息区靠 heroLeadingPadding 让位。
                #if os(iOS)
                .ignoresSafeArea(.container, edges: .leading)
                #endif
                // 预告喇叭键浮在右下，点一下开声。
                .overlay(alignment: .bottomTrailing) {
                    heroThumbnails
                        .padding(.trailing, contentPadding)
                        .padding(.bottom, shelfOverlap + 18)
                }
                .overlay(alignment: .topTrailing) {
                    if heroTrailerTitle != nil {
                        HeroTrailerMuteButton(
                            muted: $heroTrailerMuted)
                            .padding(.trailing, 16)
                            .padding(.top, 64)
                            // 上拉时和大图一起钉在原位，
                            // 由货架面盖住，不浮在面上。
                    }
                }
                .onChange(of: heroIndex) { _, newValue in
                    // 手滑翻页换片，预告回静音，不突然
                    // 出声；不自动轮播。
                    heroTrailerMuted = true
                    heroScrollID = newValue
                    prefetchHeroTrailers(after: newValue)
                }
                .task(id: heroItems.first?.title ?? "") {
                    // 首屏就预取后两张，滑过去预告秒起。
                    prefetchHeroTrailers(after: heroIndex)
                }
        }
    }

    // MARK: 货架面

    /// 货架面全透明：分类胶囊与海报卡直接浮在
    /// 整屏大图底上（见 discoverBackdrop），
    /// 不垫实底、不取主色染色、不虚化垫图。
    /// 上拉时货架盖上来，大图在底下完全不动；
    /// 货架内容左让位侧栏，不被浮动侧栏压住。
    private var shelfSurface: some View {
        VStack(alignment: .leading,
               spacing: ReferenceBrowsePolicy.shelfSpacing) {
            categoryChips
            // 海报布局全改「备受欢迎」大卡：
            // 每类一张大卡横滑，上大图下小海报，
            // 小海报在卡内也能左右滑
            // （2026-12-27 用户定）。
            popularCardsShelf
            // 大卡下面恢复每类一排海报墙：
            // 全部题材/平台类都露出来下滑看，
            // 不再只藏在大卡横滑里显得分类少
            // （2026-12-27 真机反馈）。
            todayShelf
            categoryPosterShelves
            actorShelf
            categoryShelf
            rankShelf
            if loadingMore {
                PosterWallSkeleton(label: "海报加载中…",
                                   compact: true)
            }
            // 编辑功能放货架最底部：滑到底就能改分类
            // 显隐/排序/改名/新增/卡片定义，
            // 不用再钻右上「…」。
            bottomEditButton
            // 横屏滚到货架底自动续载下一页（去重追加）。
            Color.clear
                .frame(height: 1)
                .onAppear {
                    if hasMore && !sortedItems.isEmpty {
                        Task { await loadMore() }
                    }
                }
        }
        .padding(.top, 22)
        .padding(.bottom, 34 + shelfOverlap)
        // 上滑时透明货架盖上来，海报左让位侧栏
        // 宽度，不被浮动侧栏压住选不了；整屏底图
        // 本身铺满到左边缘（discoverBackdrop）。
        // 让位只认 iPad 横屏 + 侧栏展开，不依赖
        // viewport 测量（量到安全区内宽度时旧算法
        // 会算成不让位，真机每排第一张被侧栏压住
        // 选不了，2026-12-27 iPad 截图）。
        .padding(.leading, shelfLeadingInset)
        .frame(maxWidth: .infinity, alignment: .leading)
        // 货架垫实底：上沿淡入、往下纯深色，
        // 海报和字不再压在整屏大图上糊成一片
        // （2026-12-27 真机一塌糊涂后改）。
        .background {
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0),
                          location: 0),
                    .init(color: .black.opacity(0.88),
                          location: 0.06),
                    .init(color: Color(
                        red: 0.04, green: 0.05,
                        blue: 0.08),
                          location: 0.14),
                    .init(color: Color(
                        red: 0.04, green: 0.05,
                        blue: 0.08),
                          location: 1),
                ],
                startPoint: .top, endPoint: .bottom)
                .padding(.leading, -shelfLeadingInset)
        }
        .environment(\.colorScheme, .dark)
        .animation(reduceMotion ? nil
                   : .easeInOut(duration: 0.35),
                   value: isPortraitLayout)
    }

    /// 「备受欢迎」大卡排：每类一张大卡，
    /// 横向滑动换类；卡内小海报横向滑动看该类
    /// 更多，点小海报搜源，点大图进该类海报墙。
    @ViewBuilder
    private var popularCardsShelf: some View {
        let cardRows = popularCardRows
        if !cardRows.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 16) {
                    ForEach(cardRows, id: \.id) { row in
                        popularCard(row)
                    }
                }
                .padding(.horizontal, contentPadding)
                .padding(.vertical, 4)
            }
        }
    }

    private var popularCardRows: [DiscoverRow] {
        var list = rows.filter { !$0.items.isEmpty }
        if let current = list.firstIndex(where: {
            $0.id == currentCategoryID
        }), current > 0 {
            let row = list.remove(at: current)
            list.insert(row, at: 0)
        }
        if list.isEmpty, !sortedItems.isEmpty {
            list = [DiscoverRow(
                id: currentCategoryID,
                label: categoryLabel(currentCategoryID),
                items: sortedItems)]
        }
        return list
    }

    private func popularCard(_ row: DiscoverRow) -> some View {
        let width: CGFloat = isPad
            ? min(560, max(420, viewportSize.width * 0.46))
            : min(360, max(300, viewportSize.width * 0.88))
        let heroHeight = width * 0.52
        let smallWidth: CGFloat = isPad ? 150 : 122
        let smallSize = CGSize(
            width: smallWidth, height: smallWidth * 9 / 16)
        return VStack(spacing: 0) {
            NavigationLink(value: categoryRoute(
                id: row.id, label: row.label)) {
                ZStack(alignment: .bottom) {
                    if let first = row.items.first {
                        ReferenceArtwork(
                            posterURL: posterURL(first),
                            backdropURL: backdropURL(first),
                            size: CGSize(width: width,
                                         height: heroHeight))
                    }
                    LinearGradient(
                        colors: [.clear,
                                 .black.opacity(0.72)],
                        startPoint: .center,
                        endPoint: .bottom)
                    VStack(spacing: 3) {
                        HStack(spacing: 8) {
                            Image(systemName: "laurel.leading")
                            Text("备受欢迎 · \(row.label)")
                                .font(.system(
                                    size: isPad ? 22 : 19,
                                    weight: .bold))
                            Image(systemName: "laurel.trailing")
                        }
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.6),
                                radius: 5, y: 2)
                        if let first = row.items.first {
                            Text(first.title)
                                .font(.caption)
                                .foregroundStyle(
                                    .white.opacity(0.85))
                                .lineLimit(1)
                        }
                    }
                    .padding(.bottom, 14)
                }
                .frame(width: width, height: heroHeight)
                .clipped()
            }
            .buttonStyle(.droplet)
            .accessibilityLabel(
                "备受欢迎\(row.label)，点开看全部海报")
            // 卡内小海报：左右滑看该类更多。
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(row.items, id: \.id) { item in
                        NavigationLink(
                            value: item.sourceContext) {
                            VStack(alignment: .leading,
                                   spacing: 5) {
                                ReferenceArtwork(
                                    posterURL: posterURL(item),
                                    backdropURL:
                                        backdropURL(item),
                                    size: smallSize)
                                    .clipShape(RoundedRectangle(
                                        cornerRadius: 10,
                                        style: .continuous))
                                Text(item.title)
                                    .font(.system(
                                        size: 13,
                                        weight: .semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                Text(popularMeta(item))
                                    .font(.caption2)
                                    .foregroundStyle(
                                        .white.opacity(0.65))
                                    .lineLimit(1)
                            }
                            .frame(width: smallWidth,
                                   alignment: .leading)
                        }
                        .buttonStyle(.droplet)
                        .accessibilityLabel(
                            "\(row.label)，\(item.title)，点开搜索片源")
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 14)
            }
            .frame(width: width)
        }
        .frame(width: width)
        .background(Color(red: 0.10, green: 0.11,
                          blue: 0.15))
        .clipShape(RoundedRectangle(
            cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22,
                             style: .continuous)
                .strokeBorder(.white.opacity(0.12),
                              lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.35),
                radius: 10, y: 5)
    }

    private func popularMeta(_ item: DiscoverItem) -> String {
        var parts: [String] = []
        if let year = item.year, !year.isEmpty {
            parts.append(year)
        }
        if let rating = item.rating, !rating.isEmpty {
            parts.append("★ " + rating)
        }
        return parts.joined(separator: " · ")
    }

    /// 今日热播：一排 16:9 横卡，排名大数字压左下，
    /// 顺序就是当前分类片单顺序，不编造。
    @ViewBuilder
    private var todayShelf: some View {
        let today = Array(sortedItems.prefix(10))
        if !today.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                NavigationLink(value: categoryRoute(
                    id: currentCategoryID,
                    label: categoryLabel(currentCategoryID))) {
                    ReferenceShelfHeader(
                        title: "今日热门",
                        subtitle: categoryLabel(currentCategoryID),
                        chevron: true)
                }
                .buttonStyle(.droplet)
                .accessibilityLabel(
                    "查看\(categoryLabel(currentCategoryID))全部海报")
                .padding(.horizontal, contentPadding)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(
                        alignment: .bottom,
                        spacing: ReferenceBrowsePolicy.cardSpacing) {
                        ForEach(Array(today.enumerated()),
                                id: \.element.id) { index, item in
                            NavigationLink(value: item.sourceContext) {
                                // 第一排整排尺寸一样，
                                // 第一名不再放大压阵
                                // （2026-12-27 用户定）；
                                // 定义了卡片整排按定义，
                                // 自动整排中横。
                                if let spec = wall.cardDefinition(
                                    source: source,
                                    id: currentCategoryID)
                                    .cardSpec(isPad: isPad) {
                                    if spec.isLandscape {
                                        ReferenceLandscapeCard(
                                            title: item.title,
                                            rating: item.rating,
                                            year: item.year,
                                            posterURL:
                                                posterURL(item),
                                            backdropURL:
                                                backdropURL(item),
                                            size: spec.size,
                                            rank: index + 1)
                                    } else {
                                        ReferencePortraitCard(
                                            title: item.title,
                                            rating: item.rating,
                                            year: item.year,
                                            posterURL:
                                                posterURL(item),
                                            size: spec.size)
                                    }
                                } else {
                                    ReferenceLandscapeCard(
                                        title: item.title,
                                        rating: item.rating,
                                        year: item.year,
                                        posterURL: posterURL(item),
                                        backdropURL:
                                            backdropURL(item),
                                        size: ReferenceBrowsePolicy
                                            .landscapeCardSize(
                                                isPad: isPad),
                                        rank: index + 1)
                                }
                            }
                            .buttonStyle(.droplet)
                            .accessibilityLabel(
                                "第 \(index + 1) 名，\(item.title)，点开搜索片源")
                        }
                    }
                    .padding(.horizontal, contentPadding)
                    .padding(.vertical, 4)
                }
            }
        }
    }

    /// 分类海报排：每个分类一排海报往下排（当前类
    /// 已在今日热播/竖屏网格里，不重复）。以前只露
    /// 一排「推荐」，其余十几个分类的海报全藏着，
    /// 往下滑几下就到底——现在全部排出来，滑到底
    /// 才是分类浏览与高分榜。没定义卡片的分类排版
    /// 按 DiscoverShelfStyle 轮换：中竖、中横、大竖、
    /// 横竖混合、小竖、大横，有横有竖、有大有小；
    /// 在编辑里给分类定义了特大/大/中/小 × 横/竖的，
    /// 整排统一按定义，不再轮换。
    @ViewBuilder
    private var categoryPosterShelves: some View {
        let others = rows.filter {
            $0.id != currentCategoryID && !$0.items.isEmpty
        }
        ForEach(Array(others.enumerated()),
                id: \.element.id) { index, row in
            categoryPosterShelf(
                row, style: DiscoverShelfStyle.at(index))
        }
    }

    private func categoryPosterShelf(_ row: DiscoverRow,
                                     style: DiscoverShelfStyle)
        -> some View {
        VStack(alignment: .leading, spacing: 12) {
            NavigationLink(value: categoryRoute(
                id: row.id, label: row.label)) {
                ReferenceShelfHeader(
                    title: row.label,
                    subtitle: "\(row.items.count) 部",
                    chevron: true)
            }
            .buttonStyle(.droplet)
            .accessibilityLabel("查看\(row.label)全部海报")
            .padding(.horizontal, contentPadding)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(
                    alignment: .bottom,
                    spacing: ReferenceBrowsePolicy.cardSpacing) {
                    ForEach(Array(row.items.enumerated()),
                            id: \.element.id) { index, item in
                        let spec = wall.cardDefinition(
                            source: source, id: row.id)
                            .cardSpec(isPad: isPad)
                            ?? style.cardSpec(
                                isPad: isPad, itemIndex: index)
                        NavigationLink(value: item.sourceContext) {
                            if spec.isLandscape {
                                ReferenceLandscapeCard(
                                    title: item.title,
                                    rating: item.rating,
                                    year: item.year,
                                    posterURL: posterURL(item),
                                    backdropURL: backdropURL(item),
                                    size: spec.size)
                            } else {
                                ReferencePortraitCard(
                                    title: item.title,
                                    rating: item.rating,
                                    year: item.year,
                                    posterURL: posterURL(item),
                                    size: spec.size)
                            }
                        }
                        .buttonStyle(.droplet)
                        .accessibilityLabel(
                            "\(row.label)，\(item.title)，点开搜索片源")
                    }
                }
                .padding(.horizontal, contentPadding)
                .padding(.vertical, 4)
            }
        }
    }

    /// 编辑精选：全部分类片单里挑高分且有横版
    /// 剧照的，大横卡一排；真实评分排序，不编造。
    private var editorPicks: [DiscoverItem] {
        Array(rankPool
            .filter { (Double($0.rating ?? "") ?? 0) >= 7.5 }
            .sorted {
                let a = ($0.backdrop != nil ? 1 : 0,
                         Double($0.rating ?? "") ?? 0)
                let b = ($1.backdrop != nil ? 1 : 0,
                         Double($1.rating ?? "") ?? 0)
                return a > b
            }
            .prefix(10))
    }

    @ViewBuilder
    private var editorPicksShelf: some View {
        let picks = editorPicks
        if picks.count >= 4 {
            VStack(alignment: .leading, spacing: 12) {
                ReferenceShelfHeader(
                    title: "编辑精选", subtitle: "高分好片")
                    .padding(.horizontal, contentPadding)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(
                        alignment: .bottom,
                        spacing: ReferenceBrowsePolicy.cardSpacing) {
                        ForEach(Array(picks.enumerated()),
                                id: \.element.id) { index, item in
                            NavigationLink(
                                value: item.sourceContext) {
                                ReferenceLandscapeCard(
                                    title: item.title,
                                    rating: item.rating,
                                    year: item.year,
                                    posterURL: posterURL(item),
                                    backdropURL: backdropURL(item),
                                    // 大横与中横交替，
                                    // 不一排等大。
                                    size: index % 2 == 0
                                        ? (isPad
                                            ? CGSize(width: 380,
                                                     height: 214)
                                            : CGSize(width: 300,
                                                     height: 169))
                                        : (isPad
                                            ? CGSize(width: 300,
                                                     height: 169)
                                            : CGSize(width: 240,
                                                     height: 135)))
                            }
                            .buttonStyle(.droplet)
                            .accessibilityLabel(
                                "编辑精选，\(item.title)，点开搜索片源")
                        }
                    }
                    .padding(.horizontal, contentPadding)
                    .padding(.vertical, 4)
                }
            }
        }
    }

    /// 热门演员：圆形头像一排，点演员进他的
    /// 作品海报墙页。只在 TMDB 源且填了密钥时
    /// 有数据；没有就不占位置。
    @ViewBuilder
    private var actorShelf: some View {
        if !actors.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                ReferenceShelfHeader(
                    title: "热门演员", subtitle: "TMDB")
                    .padding(.horizontal, contentPadding)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .bottom, spacing: 16) {
                        ForEach(Array(actors.enumerated()),
                                id: \.element.id) { index, actor in
                            // 头像大小错落：大、中、小轮换。
                            let avatar: CGFloat = isPad
                                ? [96, 72, 84][index % 3]
                                : [78, 58, 68][index % 3]
                            NavigationLink(value: categoryRoute(
                                id: "cast:\(actor.id)",
                                label: actor.name)) {
                                VStack(spacing: 7) {
                                    CachedPosterImage(
                                        url: actor.profile.flatMap {
                                            URL(string: $0)
                                        },
                                        maxPixel: 400) { image in
                                        image.resizable()
                                            .scaledToFill()
                                    } placeholder: {
                                        MusePosterPlaceholder()
                                    }
                                    .frame(width: avatar,
                                           height: avatar)
                                    .clipShape(Circle())
                                    .overlay {
                                        Circle().strokeBorder(
                                            .white.opacity(0.14),
                                            lineWidth: 1)
                                    }
                                    Text(actor.name)
                                        .font(.system(
                                            size: 13,
                                            weight: .semibold))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                        .frame(width: isPad ? 96 : 80)
                                }
                            }
                            .buttonStyle(.droplet)
                            .accessibilityLabel(
                                "演员\(actor.name)，点开看作品")
                        }
                    }
                    .padding(.horizontal, contentPadding)
                    .padding(.vertical, 4)
                }
            }
        }
    }

    /// 分类浏览：一排海报拼贴卡，点哪类就进哪类
    /// 的海报墙页看该类全部海报（以前只在后台切
    /// 当前分类，人滑在页面底部什么都看不见变，
    /// 真机反馈点分类应出现所分类的内容海报）。
    /// 当前类（大图所用）描边并标注。
    @ViewBuilder
    private var categoryShelf: some View {
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                ReferenceShelfHeader(
                    title: "分类浏览",
                    subtitle: source == "douban"
                        ? "豆瓣热门" : "TMDB 趋势")
                    .padding(.horizontal, contentPadding)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(
                        alignment: .bottom,
                        spacing: ReferenceBrowsePolicy.cardSpacing) {
                        ForEach(Array(rows.enumerated()),
                                id: \.element.id) { index, row in
                            categoryCard(row, index: index)
                        }
                    }
                    .padding(.horizontal, contentPadding)
                    .padding(.vertical, 4)
                }
            }
        }
    }

    /// 底部编辑：货架滑到底的大按钮，点开分类编辑
    /// （显隐/排序/改名/新增/卡片定义）。只留主字，
    /// 按压有水滴回馈；分类还没加载出来也能点。
    private var bottomEditButton: some View {
        Button {
            showCustomize = true
        } label: {
            Label("编辑分类",
                  systemImage: "slider.horizontal.3")
                .font(.headline.weight(.semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 56)
                .background(Color.black.opacity(0.38),
                            in: RoundedRectangle(
                                cornerRadius: 18,
                                style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 18,
                                     style: .continuous)
                        .strokeBorder(Color.white.opacity(0.14),
                                      lineWidth: 1)
                }
                .contentShape(RoundedRectangle(
                    cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.droplet)
        .accessibilityLabel("编辑分类，显隐、排序、改名、新增、卡片大小")
        .padding(.horizontal, contentPadding)
    }

    private func categoryCard(_ row: DiscoverRow,
                              index: Int) -> some View {
        let isCurrent = row.id == currentCategoryID
        // 分类大版卡大小错落：大、中、小轮换。
        let size: CGSize = isPad
            ? [CGSize(width: 340, height: 191),
               CGSize(width: 264, height: 148),
               CGSize(width: 220, height: 124)][index % 3]
            : [CGSize(width: 272, height: 153),
               CGSize(width: 208, height: 117),
               CGSize(width: 176, height: 99)][index % 3]
        return NavigationLink(value: categoryRoute(
            id: row.id, label: row.label)) {
            ReferenceCategoryCard(
                title: row.label,
                subtitle: isCurrent
                    ? "当前分类 · \(row.items.count) 部"
                    : "\(row.items.count) 部",
                posterURLs: row.items.prefix(3).map {
                    posterURL($0)
                },
                size: size)
                .overlay {
                    RoundedRectangle(
                        cornerRadius: ReferenceBrowsePolicy
                            .cardCornerRadius,
                        style: .continuous)
                        .strokeBorder(
                            isCurrent ? Theme.amber
                                : Color.clear,
                            lineWidth: 2)
                }
        }
        .buttonStyle(.droplet)
        .accessibilityLabel(isCurrent
            ? "\(row.label)，当前分类，点开看全部海报"
            : "点开看\(row.label)全部海报")
    }

    /// 高分榜双面板：评分最高 / 最新上映，各前五，
    /// 小图 + 名次 + 真实评分年份。数据池是全部
    /// 分类片单去重合并；某面板没有真实数据
    /// （如豆瓣无年份）就不显示，不编造凑数。
    @ViewBuilder
    private var rankShelf: some View {
        let rated = topRatedItems
        let newest = newestItems
        if !rated.isEmpty || !newest.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                ReferenceShelfHeader(title: "高分榜")
                    .padding(.horizontal, contentPadding)
                rankPanels(rated: rated, newest: newest)
                    .padding(.horizontal, contentPadding)
            }
        }
    }

    @ViewBuilder
    private func rankPanels(rated: [DiscoverItem],
                            newest: [DiscoverItem]) -> some View {
        if isPortraitLayout || rated.isEmpty || newest.isEmpty {
            // 只剩一个面板时不撑满整宽（豆瓣无年份，
            // 最新上映为空，面板整宽内容全挤在左边）。
            VStack(spacing: ReferenceBrowsePolicy.cardSpacing) {
                if !rated.isEmpty {
                    rankPanel(title: "评分最高", items: rated)
                }
                if !newest.isEmpty {
                    rankPanel(title: "最新上映", items: newest)
                }
            }
            .frame(maxWidth: isPortraitLayout
                   ? .infinity : 620, alignment: .leading)
        } else {
            HStack(alignment: .top,
                   spacing: ReferenceBrowsePolicy.cardSpacing) {
                rankPanel(title: "评分最高", items: rated)
                rankPanel(title: "最新上映", items: newest)
            }
        }
    }

    private func rankPanel(title: String,
                           items: [DiscoverItem]) -> some View {
        ReferenceRankPanel(title: title) {
            VStack(spacing: 10) {
                ForEach(Array(items.enumerated()),
                        id: \.element.id) { index, item in
                    NavigationLink(value: item.sourceContext) {
                        rankRow(index: index, item: item)
                    }
                    .buttonStyle(.droplet)
                    .accessibilityLabel(
                        "第 \(index + 1) 名，\(item.title)，点开搜索片源")
                }
            }
        }
    }

    private func rankRow(index: Int,
                         item: DiscoverItem) -> some View {
        HStack(spacing: 10) {
            Text("\(index + 1)")
                .font(.system(size: 17, weight: .black,
                              design: .rounded))
                .foregroundStyle(index < 3
                                 ? Theme.amber
                                 : Color.white.opacity(0.55))
                .frame(width: 24)
            CachedPosterImage(url: posterURL(item),
                              maxPixel: 300) { image in
                image.resizable().scaledToFill()
            } placeholder: { MusePosterPlaceholder() }
            .frame(width: 46, height: 69)
            .clipShape(RoundedRectangle(cornerRadius: 8,
                                        style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                ReferenceMetaLine(rating: item.rating,
                                  year: item.year,
                                  genres: item.genres,
                                  compact: true)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }

    /// 榜单数据池：当前片单 + 全部分类片单去重合并。
    private var rankPool: [DiscoverItem] {
        DiscoverFeed.deduped(items + rows.flatMap { $0.items })
    }

    private var topRatedItems: [DiscoverItem] {
        Array(rankPool
            .filter { Double($0.rating ?? "") != nil }
            .sorted {
                (Double($0.rating ?? "") ?? 0)
                    > (Double($1.rating ?? "") ?? 0)
            }
            .prefix(5))
    }

    private var newestItems: [DiscoverItem] {
        Array(rankPool
            .filter { ($0.year ?? "").count == 4 }
            .sorted {
                if ($0.year ?? "") != ($1.year ?? "") {
                    return ($0.year ?? "") > ($1.year ?? "")
                }
                return (Double($0.rating ?? "") ?? 0)
                    > (Double($1.rating ?? "") ?? 0)
            }
            .prefix(5))
    }

    /// 竖屏下方：竖海报网格，列数随屏宽自适应、
    /// 行数随片单自适应，整页下滑看全并自动续载。
    @ViewBuilder
    private var portraitPosterGrid: some View {
        if !sortedItems.isEmpty {
            let columnCount = DiscoverHeroLayout.portraitColumns(
                width: viewportSize.width, isPad: isPad)
            let spacing = ReferenceBrowsePolicy.cardSpacing
            let usable = viewportSize.width
                - contentPadding * 2
                - spacing * CGFloat(columnCount - 1)
            let cardWidth = viewportSize.width > 0
                ? max(80, usable / CGFloat(columnCount))
                : ReferenceBrowsePolicy
                    .portraitCardSize(isPad: isPad).width
            let cardSize = CGSize(
                width: cardWidth,
                height: cardWidth
                    / DiscoverHeroLayout.portraitCardAspect)
            let gridColumns = Array(
                repeating: GridItem(.flexible(), spacing: spacing),
                count: columnCount)
            VStack(alignment: .leading, spacing: 12) {
                NavigationLink(value: categoryRoute(
                    id: currentCategoryID,
                    label: categoryLabel(currentCategoryID))) {
                    ReferenceShelfHeader(
                        title: "今日热门",
                        subtitle: categoryLabel(currentCategoryID),
                        chevron: true)
                }
                .buttonStyle(.droplet)
                .accessibilityLabel(
                    "查看\(categoryLabel(currentCategoryID))全部海报")
                .padding(.horizontal, contentPadding)
                // 第一排与下面大小一致、整齐网格，
                // 不再第一名整宽圆角大卡压阵
                // （与大图重复、看着像小图框）。
                LazyVGrid(columns: gridColumns, spacing: 16) {
                    ForEach(Array(sortedItems.enumerated()),
                            id: \.element.id) { index, item in
                        NavigationLink(value: item.sourceContext) {
                            ReferencePortraitCard(
                                title: item.title,
                                rating: item.rating,
                                year: item.year,
                                posterURL: posterURL(item),
                                size: cardSize)
                        }
                        .buttonStyle(.droplet)
                        .accessibilityLabel(
                            "第 \(index + 1) 名，\(item.title)，点开搜索片源")
                        .onAppear { autoLoadIfNearEnd(index) }
                    }
                }
                .padding(.horizontal, contentPadding)
            }
        }
    }

    // MARK: 页面骨架

    private var loadedContent: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                // 大图不动：补偿位移全额抵消上拉滚动，
                // 大图钉在顶部原位，透明货架在上层
                // 浮着盖上来，底下始终是整屏大图；
                // 下拉过滚大图缩下、松手跟手指回来。
                heroCarousel
                    .offset(y: DiscoverParallaxPolicy
                        .heroOffset(scroll: parallaxScroll,
                                    heroHeight: heroHeight))
                    .zIndex(0)
                shelfSurface
                    .offset(y: -(shelfOverlap * 0.35))
                    .zIndex(1)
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
        // 大图贴顶铺满，连状态栏下一起填；左让位
        // 只在 heroCarousel 自己身上放开给侧栏，
        // 货架内容照常避开侧栏。
        .ignoresSafeArea(.container, edges: .top)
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

    /// 整屏底图：当前大图原样铺满整屏做底，
    /// 延伸到货架与底栏后面；不取主色、不染色、
    /// 不虚化。货架全透明，海报直接浮在这张图上，
    /// 和效果图一样。翻页时淡入淡出换图；
    /// 与大图共用同一解码尺寸，走同一缓存，
    /// 不额外下载。没大图时黑底兜底。
    @ViewBuilder
    private var discoverBackdrop: some View {
        GeometryReader { geo in
            if let item = currentHeroItem {
                CachedPosterImage(
                    url: URL(string: item.backdrop
                             ?? item.poster ?? ""),
                    maxPixel: DiscoverHeroLayout.imageMaxPixel
                ) { image in
                    image.resizable().scaledToFill()
                } placeholder: { Color.black }
                .frame(width: geo.size.width,
                       height: geo.size.height,
                       alignment: .top)
                .clipped()
                .overlay {
                    LinearGradient(
                        colors: [.clear,
                                 .black.opacity(0.55),
                                 .black],
                        startPoint: .center,
                        endPoint: .bottom)
                }
                .id(item.id)
                .transition(.opacity)
            } else {
                Color.black
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .animation(reduceMotion ? nil
                   : .easeInOut(duration: 0.45),
                   value: heroIndex)
    }

    private var discoverStack: some View {
        ZStack(alignment: .top) {
            discoverBackdrop
            mainContent
            headerOverlay
        }
    }

    /// 分类海报墙页：首屏用 rows 里已拉到的该类
    /// 海报（点开立刻有图），下滑按页续载该类
    /// 下一页；取数闭包绑当前数据源与自定义分类。
    private func categoryPage(_ route: DiscoverCategoryRoute)
        -> some View {
        let initial = rows.first { $0.id == route.id }?.items ?? []
        return DiscoverCategoryView(
            route: route,
            initialItems: initial,
            pageSize: wall.itemsPerRow,
            onBack: {
                if !navPath.isEmpty { navPath.removeLast() }
            },
            fetchPage: { page in
                try await self.fetchCategory(
                    route.id, limit: self.wall.itemsPerRow,
                    page: page)
            })
    }

    private var loadTaskID: String {
        [source, tmdbCategory, doubanCategory, customJSON]
            .joined(separator: "|")
    }

    var body: some View {
        // 修饰符必须挂在栈内根页面上，不能挂在 NavigationStack
        // 外层：挂外层时「隐藏导航栏」会连推入的搜索页一起隐藏，
        // 搜索页只剩一个点不动的返回箭头、标题也不出来
        // （真机反馈发现点海报搜片源后返回键没反应）。
        // 挂根页面只隐藏发现页自己的标题栏，推入页导航栏正常。
        NavigationStack(path: $navPath) {
            discoverStack
                // 黑底只作大图没到时的兜底；正常时整屏
                // 是大图本身，不再按主色染底。
                .background {
                    Color.black
                        .ignoresSafeArea()
                }
                // 量窗口尺寸判横竖屏：旋转/分屏尺寸一变
                // 就更新，货架排/竖海报网格跟着切换。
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
                // 不要标题栏：控件直接浮在大图上。
                .toolbar(.hidden, for: .navigationBar)
                #endif
                .assistantEdgeSwipe()
                .sheet(isPresented: $showCustomize) {
                    PosterWallCustomizeView(settings: wallBinding,
                                            initialSource: source)
                        .blurredMenuBackground()
                }
                .navigationDestination(
                    for: DiscoverCategoryRoute.self) { route in
                    categoryPage(route)
                }
                .navigationDestination(
                    for: SourceSearchContext.self) { context in
                    // 点海报直达现在播放，不再进搜源页：
                    // 后台搜源，本页底部纯文字选源
                    // （2026-12-27 用户定）。
                    DirectPortraitPlayView(
                        item: VodItem(
                            siteKey: "",
                            siteName: "",
                            vodId: context.title,
                            title: context.title,
                            pic: context.poster,
                            remarks: nil,
                            year: context.year,
                            area: nil,
                            typeName: context.genres
                                .joined(separator: " / "),
                            actor: nil,
                            director: nil,
                            content: context.overview,
                            playFrom: nil,
                            playURL: nil,
                            score: context.rating),
                        onBack: {
                            if navPath.count > 1 {
                                navPath.removeLast()
                            } else {
                                navPath = NavigationPath()
                            }
                        },
                        discoverContext: context)
                        .environmentObject(store)
                }
                .onChange(of: navPath.count) { _, count in
                    if count == 0 {
                        openingHeroTitle = nil
                        if rowsIncomplete, !loading {
                            loadGeneration += 1
                            let generation = loadGeneration
                            Task {
                                await loadRows(
                                    generation: generation)
                            }
                        }
                    }
                }
                .task(id: loadTaskID) { await load() }
        }
    }

    /// 浮在大图上的头部：右上只留助手和「…」更多，
    /// 自定义/数据源/分类/排序/刷新全收进「…」。
    private var headerOverlay: some View {
        HStack(alignment: .top) {
            Spacer()
            headerControls
        }
        .padding(.horizontal, 14)
        .padding(.top, 2)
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

    /// 右上「…」：自定义、数据源、分类、排序、刷新。
    /// 旧布局菜单已删，版式固定为参考式货架。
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
            // 分类不在菜单里重复列：主页分类胶囊
            // 已经有了（2026-12-27 用户定）。
            Section("排序") {
                ForEach([("hot", "热度排序"),
                         ("rating", "评分排序"),
                         ("year", "年份排序")],
                        id: \.0) { value, label in
                    Button {
                        sort = value
                    } label: {
                        if sort == value {
                            Label(label, systemImage: "checkmark")
                        } else {
                            Text(label)
                        }
                    }
                }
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

    // MARK: 数据加载

    /// 一次拉全部类：并发请求、保序，哪类失败就
    /// 少哪行，不整页报错。分类浏览卡与推荐排
    /// 都靠这份 rows，hero 与今日热播用所选分类。
    private func loadRows(generation: Int) async {
        if source == "tmdb", tmdbKey.isEmpty {
            guard generation == loadGeneration else { return }
            error = "先在「设置 → 发现」填入你的 TMDB API 密钥。"
            items = []
            rows = []
            return
        }
        // 分类显隐/顺序/改名/自定义都按用户设置走；
        // TMDB 内置题材全上（每类一排海报），自定义类也全上。
        var categories = wall.categories(source: source)
        if source == "tmdb" {
            let rowIDs = Set(DiscoverFeed.tmdbRowCategories.map(\.id))
            categories = categories.filter {
                $0.isCustom || rowIDs.contains($0.id) }
        }
        // 翻到哪个界面加载哪个：先拉当前类和
        // 前几类出首屏，其余类后台慢慢补，
        // 不一次拉满二十类占带宽。
        let firstCount = min(4, categories.count)
        func fetchBatch(
            _ batch: ArraySlice<(offset: Int, element: PosterWallCategoryEntry)>
        ) async -> [DiscoverRow] {
            await withTaskGroup(
                of: (Int, DiscoverRow?).self
            ) { group in
                for (index, category) in batch.map({ ($0.offset, $0.element) }) {
                    group.addTask {
                        let list = (try? await self
                            .fetchCategory(
                                category.id,
                                limit: self.wall
                                    .itemsPerRow)) ?? []
                        guard !list.isEmpty else {
                            return (index, nil)
                        }
                        return (index, DiscoverRow(
                            id: category.id,
                            label: category.label,
                            items: Array(list.prefix(
                                self.wall.itemsPerRow))))
                    }
                }
                var collected: [(Int, DiscoverRow)] = []
                for await (index, row) in group {
                    if let row {
                        collected.append((index, row))
                    }
                }
                return collected.sorted { $0.0 < $1.0 }
                    .map { $0.1 }
            }
        }
        let indexed = Array(categories.enumerated())
        var fetched = await fetchBatch(
            indexed[..<firstCount])
        guard generation == loadGeneration,
              !Task.isCancelled else { return }
        rows = fetched.map { row in
            DiscoverRow(id: row.id, label: row.label,
                        items: DiscoverFeed.deduped(row.items))
        }
        items = DiscoverFeed.deduped(
            rows.first { $0.id == currentCategoryID }?.items
                ?? rows.first?.items ?? [])
        hasMore = !items.isEmpty
            && items.count >= wall.itemsPerRow
        if categories.count > firstCount {
            if navPath.isEmpty {
                // 其余分类分小批补：中途推入播放页
                // 下一批立刻停，不整批后台抢网速。
                var cursor = firstCount
                while cursor < indexed.count {
                    if !navPath.isEmpty {
                        rowsIncomplete = true
                        break
                    }
                    let end = min(cursor + 4,
                                  indexed.count)
                    let chunk = await fetchBatch(
                        indexed[cursor..<end])
                    guard generation == loadGeneration,
                          !Task.isCancelled else { return }
                    fetched += chunk
                    cursor = end
                    if cursor >= indexed.count {
                        rowsIncomplete = false
                    }
                }
            } else {
                // 已推入现在播放：其余分类不后台
                // 抢网速，回发现页再补全。
                rowsIncomplete = true
            }
        } else {
            rowsIncomplete = false
        }
        // 期间切了数据源/分类或任务被取消，旧结果直接丢弃。
        guard generation == loadGeneration,
              !Task.isCancelled else { return }
        rows = fetched.map { row in
            DiscoverRow(id: row.id, label: row.label,
                        items: DiscoverFeed.deduped(row.items))
        }
        // 大图与货架用所选分类的片单，不再永远
        // 第一类（选了别的类标题与片单对不上）。
        items = DiscoverFeed.deduped(
            rows.first { $0.id == currentCategoryID }?.items
                ?? rows.first?.items ?? [])
        // 当前类拉满一页就可能还有下一页，货架底
        // /竖屏网格接近末尾时自动续载（去重追加）。
        hasMore = !items.isEmpty
            && items.count >= wall.itemsPerRow
        if fetched.isEmpty {
            if rows.isEmpty {
                error = "分类海报没加载出来，点右上刷新再试。"
            }
        } else if !rowsIncomplete,
                  let data = try? JSONEncoder()
            .encode(rows) {
            UserDefaults.standard.set(
                data,
                forKey: "discoverRowsCache|" + source)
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
        if id.hasPrefix("cast:") {
            // 演员作品：电影与剧集各拉一页合并去重。
            let person = String(id.dropFirst(5))
            async let movies = tmdbFetch(
                category: "cast-movie:" + person, page: page)
            async let shows = tmdbFetch(
                category: "cast-tv:" + person, page: page)
            let merged = try await movies.items + shows.items
            return DiscoverFeed.deduped(merged)
        }
        return try await tmdbFetch(category: id, page: page).items
    }

    /// 滚动接近末尾（最后几张海报出现）时自动续载。
    private func autoLoadIfNearEnd(_ index: Int) {
        if index >= sortedItems.count - 6 {
            Task { await loadMore() }
        }
    }

    private func load() async {
        // 先露上次缓存的货架，进软件不用等
        // 重新拉完才有海报；后台再刷新。
        if rows.isEmpty,
           let data = UserDefaults.standard.data(
               forKey: "discoverRowsCache|" + source),
           let cached = try? JSONDecoder().decode(
               [DiscoverRow].self, from: data),
           !cached.isEmpty {
            rows = cached
            items = DiscoverFeed.deduped(
                cached.first {
                    $0.id == currentCategoryID
                }?.items ?? cached.first?.items ?? [])
        }
        loadGeneration += 1
        let generation = loadGeneration
        loading = true
        error = nil
        heroIndex = 0
        heroScrollID = 0
        page = 1
        emptyPageStreak = 0
        hasMore = true
        defer {
            if generation == loadGeneration { loading = false }
        }
        async let rowsTask: Void = loadRows(
            generation: generation)
        await loadActors(generation: generation)
        await rowsTask
    }

    /// 热门演员：TMDB 源 + 已填密钥才拉；
    /// 失败就空着，演员排不显示，不挡发现页。
    private func loadActors(generation: Int) async {
        guard source == "tmdb", !tmdbKey.isEmpty else {
            actors = []
            return
        }
        let url = "https://api.themoviedb.org/3/person/popular"
            + "?api_key=\(tmdbKey)&language=zh-CN&page=1"
        struct Response: Decodable {
            struct Result: Decodable {
                var id: Int
                var name: String?
                var profilePath: String?
                var department: String?
                enum CodingKeys: String, CodingKey {
                    case id, name
                    case profilePath = "profile_path"
                    case department = "known_for_department"
                }
            }
            var results: [Result]
        }
        guard let data = try? await APIClient.fetchData(url),
              let decoded = try? JSONDecoder().decode(
                Response.self, from: data),
              generation == loadGeneration,
              !Task.isCancelled else { return }
        actors = decoded.results
            .filter {
                $0.profilePath != nil
                    && ($0.department == nil
                        || $0.department == "Acting")
            }
            .prefix(20)
            .map {
                DiscoverActor(
                    id: $0.id,
                    name: $0.name ?? "未命名",
                    profile: $0.profilePath.map {
                        "https://image.tmdb.org/t/p/w185\($0)"
                    })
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
            let knownKeys = Set(items.map {
                TitleMatch.normalized($0.title)
                    + "|" + ($0.year ?? "")
            })
            let fresh = DiscoverFeed.deduped(fetched).filter {
                !knownIDs.contains($0.id)
                    && !knownKeys.contains(
                        TitleMatch.normalized($0.title)
                            + "|" + ($0.year ?? ""))
            }
            if fresh.isEmpty {
                // 整页全是重复不等于到底：推进页码
                // 再试，连续三页空才停。
                emptyPageStreak += 1
                if more && emptyPageStreak < 3 {
                    page += 1
                    hasMore = true
                } else {
                    hasMore = false
                }
            } else {
                emptyPageStreak = 0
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
                var voteCount: Int?
                var releaseDate: String?
                var firstAirDate: String?
                var overview: String?
                var mediaType: String?
                var genreIDs: [Int]?
                enum CodingKeys: String, CodingKey {
                    case id, title, name, overview
                    case mediaType = "media_type"
                    case posterPath = "poster_path"
                    case backdropPath = "backdrop_path"
                    case voteAverage = "vote_average"
                    case voteCount = "vote_count"
                    case releaseDate = "release_date"
                    case firstAirDate = "first_air_date"
                    case genreIDs = "genre_ids"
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
                    "https://image.tmdb.org/t/p/w500\($0)"
                },
                rating: DiscoverFeed.sanitizedRating(
                    average: $0.voteAverage,
                    voteCount: $0.voteCount),
                year: DiscoverFeed.sanitizedYear(
                    $0.releaseDate ?? $0.firstAirDate),
                overview: $0.overview,
                backdrop: $0.backdropPath.map {
                    // 大图要铺满屏宽，剧照走 original 原图
                    // （横卡共用，缓存只存一份）。
                    "https://image.tmdb.org/t/p/w1280\($0)"
                },
                genres: DiscoverFeed.genreNames(
                    ids: $0.genreIDs ?? [])
            )
            }
        return (mapped, page < (decoded.totalPages ?? page))
    }
}

/// 分类海报墙页：点分类浏览卡进来，整页都是
/// 该分类的海报（竖海报网格，列数随窗口自适应），
/// 下滑自动续载该类下一页，点海报进找片源。
/// 首屏用发现页已拉到的片单，点开立刻有图，
/// 不先转圈；没拉到（刷新中）才现拉第一页。
struct DiscoverCategoryView: View {
    let route: DiscoverCategoryRoute
    let pageSize: Int
    var onBack: (() -> Void)? = nil
    /// 按页取该分类片单（第 1 页起），由发现页
    /// 绑当前数据源/自定义分类传入。
    let fetchPage: (Int) async throws -> [DiscoverItem]

    @Environment(\.dismiss) private var dismiss
    /// 版式编辑：横竖混合 / 竖海报 / 横海报 / 大海报，
    /// 默认横竖混合（有横有竖、有大有小），
    /// 记住选择，下次进分类页还是这个版式。
    @AppStorage("discoverCategoryLayout")
    private var layoutRaw = DiscoverCategoryLayout.mixed.rawValue
    @State private var items: [DiscoverItem]
    @State private var page = 1
    @State private var loadingMore = false
    @State private var hasMore: Bool
    @State private var loadFailed = false
    @State private var emptyPageStreak = 0
    @State private var viewportSize: CGSize = .zero
    /// 版式面板开合。真机反馈系统 Menu 点了没反应：
    /// 菜单埋在滚动懒加载栈里、续载重绘时容易被拆掉，
    /// 改成页内玻璃面板，点开当场有回馈。
    @State private var showLayoutPanel = false

    init(route: DiscoverCategoryRoute,
         initialItems: [DiscoverItem],
         pageSize: Int,
         onBack: (() -> Void)? = nil,
         fetchPage: @escaping (Int) async throws
            -> [DiscoverItem]) {
        self.route = route
        self.pageSize = max(1, pageSize)
        self.onBack = onBack
        self.fetchPage = fetchPage
        _items = State(initialValue:
            DiscoverFeed.deduped(initialItems))
        // 首屏拉满一页才可能还有下一页；没拉满
        // 说明该类就这么多，不空转续载。
        _hasMore = State(initialValue:
            initialItems.count >= max(1, pageSize))
    }

    private var isPad: Bool { PadLayout.isPad }

    private var contentPadding: CGFloat {
        isPad ? ReferenceBrowsePolicy.contentPaddingPad
              : ReferenceBrowsePolicy.contentPaddingPhone
    }

    private var layout: DiscoverCategoryLayout {
        DiscoverCategoryLayout(rawValue: layoutRaw) ?? .mixed
    }

    private var columnCount: Int {
        DiscoverCategoryLayout.columns(
            width: viewportSize.width, isPad: isPad,
            layout: layout)
    }

    var body: some View {
        // 页头固定在滚动区外：返回键和版式键不随海报
        // 滚走、也不进懒加载栈（真机反馈版式键点了
        // 没反应，菜单在 LazyVStack 里会被续载重绘拆掉）。
        ZStack(alignment: .topTrailing) {
          VStack(spacing: 0) {
            header
                .padding(.horizontal, contentPadding)
                .padding(.top, 14)
                .padding(.bottom, 12)
            ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                if items.isEmpty {
                    if loadFailed {
                        VStack(spacing: 12) {
                            Text("这个分类的海报没加载出来")
                                .foregroundStyle(
                                    .white.opacity(0.75))
                            Button("重新加载") {
                                Task { await reload() }
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 80)
                    } else {
                        PosterWallSkeleton(label: "海报加载中…")
                    }
                } else {
                    posterGrid
                    footer
                }
            }
            .padding(.horizontal, contentPadding)
            .padding(.top, 2)
            .padding(.bottom, 40)
            }
          }
          if showLayoutPanel {
              layoutPanelBackdrop
              layoutPanel
          }
        }
        .background {
            ReferenceBrowsePolicy.shelfGradient
                .ignoresSafeArea()
        }
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { viewportSize = proxy.size }
                    .onChange(of: proxy.size) { _, size in
                        viewportSize = size
                    }
            }
        }
        .environment(\.colorScheme, .dark)
        .navigationTitle(route.label)
        #if os(iOS)
        // 不要系统标题栏：返回圆钮 + 大标题浮在
        // 深色底上，和发现页同一套。
        .toolbar(.hidden, for: .navigationBar)
        #endif
        .assistantEdgeSwipe()
        .task {
            // 首屏没带片单进来（发现页还在刷新）
            // 就现拉第一页，不留空页。
            if items.isEmpty { await reload() }
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            Button {
                if let onBack { onBack() } else { dismiss() }
            } label: {
                Image(systemName: "chevron.left")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 42, height: 42)
                    .background(.white.opacity(0.10),
                                in: Circle())
                    .overlay {
                        Circle().strokeBorder(
                            .white.opacity(0.14), lineWidth: 1)
                    }
                    .contentShape(Circle())
            }
            .buttonStyle(.droplet)
            .accessibilityLabel("返回发现")
            VStack(alignment: .leading, spacing: 2) {
                Text(route.label)
                    .font(.system(size: isPad ? 30 : 24,
                                  weight: .black))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.60))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            layoutMenu
        }
    }

    /// 版式编辑键：横竖混合 / 竖海报 / 横海报 / 大海报。
    /// 不用系统 Menu（真机点了没反应），点开页内玻璃
    /// 面板，箭头翻转、面板当场弹出，点哪档立刻换。
    private var layoutMenu: some View {
        Button {
            withAnimation(.spring(response: 0.32,
                                  dampingFraction: 0.82)) {
                showLayoutPanel.toggle()
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: layout.symbol)
                Text(layout.label)
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.bold))
                    .rotationEffect(.degrees(
                        showLayoutPanel ? 180 : 0))
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 13)
            .frame(minHeight: 44)
            .background(.white.opacity(
                showLayoutPanel ? 0.20 : 0.10),
                        in: Capsule())
            .overlay {
                Capsule().strokeBorder(
                    .white.opacity(0.14), lineWidth: 1)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.droplet)
        .accessibilityLabel("编辑版式，当前\(layout.label)")
        .accessibilityHint(showLayoutPanel
            ? "点按收起版式面板" : "点按打开版式面板")
    }

    /// 面板外点按收起：轻压暗海报，面板本身不被盖。
    private var layoutPanelBackdrop: some View {
        Color.black.opacity(0.22)
            .ignoresSafeArea()
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation(.spring(response: 0.32,
                                      dampingFraction: 0.82)) {
                    showLayoutPanel = false
                }
            }
            .transition(.opacity)
            .accessibilityHidden(true)
    }

    /// 版式面板：四档一列，当前档带对勾和亮底，
    /// 点哪档当场切换版式并收起面板。
    private var layoutPanel: some View {
        VStack(spacing: 2) {
            ForEach(DiscoverCategoryLayout.allCases,
                    id: \.rawValue) { option in
                Button {
                    layoutRaw = option.rawValue
                    withAnimation(.spring(response: 0.32,
                                          dampingFraction: 0.82)) {
                        showLayoutPanel = false
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: option.symbol)
                            .frame(width: 22)
                        Text(option.label)
                        Spacer(minLength: 0)
                        if layout == option {
                            Image(systemName: "checkmark")
                                .font(.subheadline.weight(.bold))
                        }
                    }
                    .font(.body.weight(
                        layout == option ? .bold : .regular))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 46)
                    .background(
                        layout == option
                            ? Color.white.opacity(0.16)
                            : Color.clear,
                        in: RoundedRectangle(
                            cornerRadius: 12,
                            style: .continuous))
                    .contentShape(RoundedRectangle(
                        cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.droplet)
                .accessibilityLabel(
                    layout == option
                        ? "\(option.label)，当前版式"
                        : option.label)
            }
        }
        .padding(6)
        .frame(width: 218)
        .background(.ultraThinMaterial,
                    in: RoundedRectangle(cornerRadius: 18,
                                         style: .continuous))
        .background(Color.black.opacity(0.38),
                    in: RoundedRectangle(cornerRadius: 18,
                                         style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18,
                             style: .continuous)
                .strokeBorder(.white.opacity(0.16),
                              lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.45),
                radius: 22, y: 10)
        .padding(.trailing, contentPadding)
        .padding(.top, 66)
        .transition(.opacity.combined(
            with: .scale(scale: 0.92,
                         anchor: .topTrailing))
            .combined(with: .move(edge: .top)))
        .environment(\.colorScheme, .dark)
    }

    private var subtitle: String {
        let sourceName: String
        if route.id.hasPrefix("cast:") {
            sourceName = "演员作品"
        } else if route.id.hasPrefix("network:") {
            sourceName = "平台剧集"
        } else {
            sourceName = route.source == "douban"
                ? "豆瓣热门" : "TMDB 趋势"
        }
        return items.isEmpty
            ? sourceName
            : "\(sourceName) · 已加载 \(items.count) 部"
    }

    @ViewBuilder
    private var posterGrid: some View {
        if layout == .mixed {
            mixedPosterGrid
        } else {
            uniformPosterGrid
        }
    }

    /// 横竖混合：瀑布流列，同一页里大竖、横、
    /// 小竖、方、大横交替，高度错落不齐排。
    /// 按列轮流分片，下滑续载照常追加。
    private var mixedPosterGrid: some View {
        let spacing = ReferenceBrowsePolicy.cardSpacing
        let usable = viewportSize.width
            - contentPadding * 2
            - spacing * CGFloat(columnCount - 1)
        let columnWidth = viewportSize.width > 0
            ? max(110, usable / CGFloat(columnCount))
            : ReferenceBrowsePolicy
                .portraitCardSize(isPad: isPad).width
        let indexed = Array(items.enumerated())
        return HStack(alignment: .top, spacing: spacing) {
            ForEach(0..<columnCount, id: \.self) { column in
                LazyVStack(spacing: 16) {
                    ForEach(indexed.filter {
                        $0.offset % columnCount == column
                    }, id: \.element.id) { index, item in
                        let spec = DiscoverCategoryLayout
                            .mixedCardSpec(index: index)
                        let size = CGSize(
                            width: columnWidth,
                            height: columnWidth
                                * spec.heightRatio)
                        NavigationLink(
                            value: item.sourceContext) {
                            if spec.isLandscape {
                                ReferenceLandscapeCard(
                                    title: item.title,
                                    rating: item.rating,
                                    year: item.year,
                                    posterURL: item.poster
                                        .flatMap { URL(string: $0) },
                                    backdropURL: item.backdrop
                                        .flatMap { URL(string: $0) },
                                    size: size)
                            } else {
                                ReferencePortraitCard(
                                    title: item.title,
                                    rating: item.rating,
                                    year: item.year,
                                    posterURL: item.poster
                                        .flatMap { URL(string: $0) },
                                    size: size)
                            }
                        }
                        .buttonStyle(.droplet)
                        .accessibilityLabel(
                            "\(route.label)，\(item.title)，点开搜索片源")
                        .onAppear {
                            if index >= items.count - 8 {
                                Task { await loadMore() }
                            }
                        }
                    }
                }
                .frame(width: columnWidth)
            }
        }
    }

    private var uniformPosterGrid: some View {
        let spacing = ReferenceBrowsePolicy.cardSpacing
        let usable = viewportSize.width
            - contentPadding * 2
            - spacing * CGFloat(columnCount - 1)
        let cardWidth = viewportSize.width > 0
            ? max(80, usable / CGFloat(columnCount))
            : ReferenceBrowsePolicy
                .portraitCardSize(isPad: isPad).width
        let cardSize = CGSize(
            width: cardWidth,
            height: cardWidth / layout.cardAspect)
        let columns = Array(
            repeating: GridItem(.flexible(), spacing: spacing),
            count: columnCount)
        return LazyVGrid(columns: columns, spacing: 16) {
            ForEach(Array(items.enumerated()),
                    id: \.element.id) { index, item in
                NavigationLink(value: item.sourceContext) {
                    if layout == .landscape {
                        ReferenceLandscapeCard(
                            title: item.title,
                            rating: item.rating,
                            year: item.year,
                            posterURL: item.poster.flatMap {
                                URL(string: $0)
                            },
                            backdropURL: item.backdrop.flatMap {
                                URL(string: $0)
                            },
                            size: cardSize)
                    } else {
                        ReferencePortraitCard(
                            title: item.title,
                            rating: item.rating,
                            year: item.year,
                            posterURL: item.poster.flatMap {
                                URL(string: $0)
                            },
                            size: cardSize)
                    }
                }
                .buttonStyle(.droplet)
                .accessibilityLabel(
                    "\(route.label)，\(item.title)，点开搜索片源")
                .onAppear {
                    // 滑到最后几张自动续载下一页，
                    // 海报实时往下长，不用点更多。
                    if index >= items.count - 8 {
                        Task { await loadMore() }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var footer: some View {
        if loadingMore {
            HStack(spacing: 8) {
                ProgressView()
                Text("正在加载更多海报…")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.65))
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 4)
        } else if loadFailed {
            Button("加载失败，点这里重试") {
                Task { await loadMore() }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Theme.amber)
            .frame(maxWidth: .infinity)
            .padding(.top, 4)
        } else if !hasMore {
            Text("这个分类的海报都在这里了")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.45))
                .frame(maxWidth: .infinity)
                .padding(.top, 4)
        }
    }

    private func reload() async {
        loadFailed = false
        do {
            let fetched = try await fetchPage(1)
            items = DiscoverFeed.deduped(fetched)
            page = 1
            emptyPageStreak = 0
            hasMore = fetched.count >= pageSize
            loadFailed = items.isEmpty
        } catch {
            loadFailed = true
        }
    }

    /// 续载下一页：去重追加；整页重复推进页码
    /// 再试，连续三页没新海报才停（与发现页
    /// 续载同一套，防分页换 id 重复）。
    private func loadMore() async {
        guard !loadingMore, hasMore, !items.isEmpty else {
            return
        }
        loadingMore = true
        loadFailed = false
        defer { loadingMore = false }
        do {
            let fetched = try await fetchPage(page + 1)
            let knownIDs = Set(items.map(\.id))
            let knownKeys = Set(items.map {
                TitleMatch.normalized($0.title)
                    + "|" + ($0.year ?? "")
            })
            let fresh = DiscoverFeed.deduped(fetched).filter {
                !knownIDs.contains($0.id)
                    && !knownKeys.contains(
                        TitleMatch.normalized($0.title)
                            + "|" + ($0.year ?? ""))
            }
            page += 1
            if fresh.isEmpty {
                emptyPageStreak += 1
                if fetched.count < pageSize
                    || emptyPageStreak >= 3 {
                    hasMore = false
                }
            } else {
                emptyPageStreak = 0
                items += fresh
                hasMore = fetched.count >= pageSize
            }
        } catch {
            loadFailed = true
        }
    }
}

/// 分类页版式：横竖混合（默认，有横有竖、
/// 有大有小）/ 竖海报 / 横海报 / 大海报，
/// 列数按版式与窗口自适应。
enum DiscoverCategoryLayout: String, CaseIterable {
    case mixed
    case portrait
    case landscape
    case large

    var label: String {
        switch self {
        case .mixed: return "横竖混合"
        case .portrait: return "竖海报"
        case .landscape: return "横海报"
        case .large: return "大海报"
        }
    }

    var symbol: String {
        switch self {
        case .mixed: return "square.grid.2x2.fill"
        case .portrait: return "rectangle.portrait"
        case .landscape: return "rectangle"
        case .large: return "rectangle.portrait.fill"
        }
    }

    /// 混合版式每张卡的朝向与高宽比，六张一轮：
    /// 大竖、横、中竖、方、小横、大竖。
    static func mixedCardSpec(index: Int)
        -> (isLandscape: Bool, heightRatio: CGFloat) {
        switch ((index % 6) + 6) % 6 {
        case 0: return (false, 1.5)
        case 1: return (true, 9.0 / 16.0)
        case 2: return (false, 1.25)
        case 3: return (false, 1.0)
        case 4: return (true, 0.75)
        default: return (false, 1.5)
        }
    }

    var cardAspect: CGFloat {
        self == .landscape
            ? DiscoverHeroLayout.lowerCardAspect
            : DiscoverHeroLayout.portraitCardAspect
    }

    static func columns(width: CGFloat, isPad: Bool,
                        layout: DiscoverCategoryLayout = .portrait)
        -> Int {
        guard width > 0 else {
            switch layout {
            case .mixed: return isPad ? 5 : 2
            case .portrait: return isPad ? 5 : 3
            case .landscape: return isPad ? 2 : 1
            case .large: return isPad ? 3 : 2
            }
        }
        let padding = isPad
            ? ReferenceBrowsePolicy.contentPaddingPad
            : ReferenceBrowsePolicy.contentPaddingPhone
        let target: CGFloat
        let cap: Int
        switch layout {
        case .mixed:
            target = isPad ? 180 : 150
            cap = 6
        case .portrait:
            target = isPad ? 132 : 108
            cap = 8
        case .landscape:
            target = isPad ? 330 : 280
            cap = 4
        case .large:
            target = isPad ? 205 : 160
            cap = 6
        }
        let spacing = ReferenceBrowsePolicy.cardSpacing
        let usable = max(0, width - padding * 2)
        let columns = Int((usable + spacing) / (target + spacing))
        return min(cap, max(layout == .landscape ? 1 : 2,
                            columns))
    }
}

/// 豆瓣热门（免配置）：发现页与助手推荐共用同一份数据。
enum DiscoverFeed {
    /// 片单去重：同 id、或归一化片名+年份相同，
    /// 只留第一张，保序。分页接口会把同一部片换
    /// id 再给一遍（trending 与 discover 的 id
    /// 前缀还不同），只认 id 挡不住重复片单。
    static func deduped(_ items: [DiscoverItem])
        -> [DiscoverItem] {
        var seenIDs = Set<String>()
        var seenKeys = Set<String>()
        return items.filter {
            let key = TitleMatch.normalized($0.title)
                + "|" + ($0.year ?? "")
            return seenIDs.insert($0.id).inserted
                && seenKeys.insert(key).inserted
        }
    }
    /// 评分只认真实票数：未上映/票数太少的
    /// vote_average 是 0 或几票刷出的假分，不显示。
    static func sanitizedRating(average: Double?,
                                voteCount: Int?) -> String? {
        guard let average, average > 0,
              (voteCount ?? 0) >= 50 else { return nil }
        return String(format: "%.1f", average)
    }
    static func sanitizedRatingText(_ raw: String?) -> String? {
        guard let raw, let value = Double(raw), value > 0
        else { return nil }
        return raw
    }
    /// 年份只认日期前四位数字，没有就不显示，
    /// 不拿当前年份充数。
    static func sanitizedYear(_ date: String?) -> String? {
        guard let date, date.count >= 4 else { return nil }
        let year = String(date.prefix(4))
        return year.allSatisfy { $0.isNumber } ? year : nil
    }
    /// TMDB genre id → 中文类型名（详情页显示，
    /// 不认识的 id 直接略过，不编造）。
    static func genreNames(ids: [Int]) -> [String] {
        let table: [Int: String] = [
            28: "动作", 12: "冒险", 16: "动画", 35: "喜剧",
            80: "犯罪", 99: "纪录", 18: "剧情", 10751: "家庭",
            14: "奇幻", 36: "历史", 27: "恐怖", 10402: "音乐",
            9648: "悬疑", 10749: "爱情", 878: "科幻",
            10770: "电视电影", 53: "惊悚", 10752: "战争",
            37: "西部", 10759: "动作冒险", 10762: "儿童",
            10763: "新闻", 10764: "真人秀", 10765: "科幻奇幻",
            10766: "肥皂剧", 10767: "脱口秀", 10768: "战争政治",
        ]
        return ids.compactMap { table[$0] }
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
        // 平台分类：按播出平台拉剧集（TMDB network
        // 编号），只用文字名、不使用平台标志。
        .init(id: "network:213", label: "Netflix"),
        .init(id: "network:2739", label: "Disney+"),
        .init(id: "network:2552", label: "Apple TV+"),
        .init(id: "network:49", label: "HBO"),
        .init(id: "network:1024", label: "Prime Video"),
        .init(id: "network:866", label: "tvN"),
    ]

    /// 货架展示的 TMDB 类：全部题材各一排海报，
    /// 不再只露前 13 类。
    static let tmdbRowCategories: [TMDBCategory] =
        tmdbCategories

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
        .init(id: "tv-cn", label: "国产剧",
              type: "tv", tag: "国产剧"),
        .init(id: "tv-uk", label: "英剧",
              type: "tv", tag: "英剧"),
        .init(id: "movie-kr", label: "韩国电影",
              type: "movie", tag: "韩国"),
        .init(id: "movie-jp", label: "日本电影",
              type: "movie", tag: "日本"),
        .init(id: "movie-horror", label: "恐怖",
              type: "movie", tag: "恐怖"),
        .init(id: "tv-doc", label: "纪录片",
              type: "tv", tag: "纪录片"),
    ]

    static func tmdbCategoryLabel(_ id: String) -> String {
        tmdbCategories.first { $0.id == id }?.label ?? "趋势"
    }

    static var todayString: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter.string(from: Date())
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
        if category.hasPrefix("network:") {
            let network = String(category.dropFirst(8))
            return "\(base)/discover/tv?\(common)"
                + "&with_networks=\(network)"
                + "&sort_by=popularity.desc"
                + "&include_adult=false&vote_count.gte=20"
                + "&first_air_date.lte=\(Self.todayString)"
        }
        if category.hasPrefix("cast-movie:")
            || category.hasPrefix("cast-tv:") {
            let isMovie = category.hasPrefix("cast-movie:")
            let person = String(category.dropFirst(
                isMovie ? 11 : 8))
            return "\(base)/discover/"
                + (isMovie ? "movie" : "tv")
                + "?\(common)&with_cast=\(person)"
                + "&sort_by=popularity.desc"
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
                + "&primary_release_date.lte=\(Self.todayString)"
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
                                rating: DiscoverFeed.sanitizedRatingText($0.rate),
                                doubanID: $0.id, doubanType: type)
        }
    }
}

/// 自定义发现：数据源、排序与分类（显隐/顺序/
/// 改名/新增），每个分类还能定义自己的海报卡片
/// （特大/大/中/小 × 横/竖，默认自动），
/// 改完即时生效并记住。
struct PosterWallCustomizeView: View {
    @Binding var settings: PosterWallSettings
    /// 与发现页「…」菜单共用同一个排序选择。
    @AppStorage("discoverSort") private var sort = "hot"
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
                Section("排序") {
                    Picker("排序", selection: $sort) {
                        Text("热度排序").tag("hot")
                        Text("评分排序").tag("rating")
                        Text("年份排序").tag("year")
                    }
                    .pickerStyle(.segmented)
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
            .navigationTitle("自定义发现")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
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
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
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
            cardDefinitionControls(entry)
        }
        .buttonStyle(.droplet)
        .opacity(isHidden(entry.id) ? 0.45 : 1)
    }

    /// 海报卡片定义：方向（自动/竖版/横版）+
    /// 大小（特大/大/中/小）两排分段选择，左边
    /// 小预览按所选横竖大小成比例，点哪档当场
    /// 记住；自动时大小不生效、预览置灰，
    /// 整排跟随货架横竖错落。
    private func cardDefinitionControls(
        _ entry: PosterWallCategoryEntry
    ) -> some View {
        let definition = settings.cardDefinition(
            source: editSource, id: entry.id)
        return HStack(alignment: .center, spacing: 12) {
            cardPreview(definition)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text("卡片")
                        .font(.subheadline.weight(.semibold))
                    Text(definition.label)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Picker("卡片方向",
                       selection: orientationBinding(entry)) {
                    ForEach(DiscoverCardOrientation.allCases,
                            id: \.self) { orientation in
                        Text(orientation.label)
                            .tag(orientation)
                    }
                }
                .pickerStyle(.segmented)
                Picker("卡片大小",
                       selection: sizeBinding(entry)) {
                    ForEach(DiscoverCardSize.allCases,
                            id: \.self) { size in
                        Text(size.label).tag(size)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(definition.orientation == .auto)
                .opacity(definition.orientation == .auto
                         ? 0.4 : 1)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(
            "\(entry.label)海报卡片\(definition.label)")
    }

    /// 卡片小预览：宽高比与真卡一致（竖 2:3、
    /// 横 16:9），大小四档成比例缩放。
    private func cardPreview(
        _ definition: DiscoverCardDefinition
    ) -> some View {
        let scale: CGFloat
        switch definition.size {
        case .extraLarge: scale = 1
        case .large: scale = 0.82
        case .medium: scale = 0.64
        case .small: scale = 0.48
        }
        let size: CGSize
        switch definition.orientation {
        case .landscape:
            size = CGSize(width: 54 * scale,
                          height: 54 * scale * 9 / 16)
        case .auto, .portrait:
            size = CGSize(width: 34 * scale,
                          height: 34 * scale * 1.5)
        }
        return RoundedRectangle(cornerRadius: 5,
                                style: .continuous)
            .fill(definition.orientation == .auto
                  ? Color.secondary.opacity(0.25)
                  : Color.accentColor.opacity(0.55))
            .frame(width: size.width, height: size.height)
            .frame(width: 56, height: 52)
    }

    private func orientationBinding(
        _ entry: PosterWallCategoryEntry
    ) -> Binding<DiscoverCardOrientation> {
        Binding(
            get: {
                settings.cardDefinition(
                    source: editSource,
                    id: entry.id).orientation
            },
            set: { orientation in
                var definition = settings.cardDefinition(
                    source: editSource, id: entry.id)
                definition.orientation = orientation
                settings.setCardDefinition(
                    definition, source: editSource,
                    id: entry.id)
            })
    }

    private func sizeBinding(
        _ entry: PosterWallCategoryEntry
    ) -> Binding<DiscoverCardSize> {
        Binding(
            get: {
                settings.cardDefinition(
                    source: editSource, id: entry.id).size
            },
            set: { size in
                var definition = settings.cardDefinition(
                    source: editSource, id: entry.id)
                definition.size = size
                settings.setCardDefinition(
                    definition, source: editSource,
                    id: entry.id)
            })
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
