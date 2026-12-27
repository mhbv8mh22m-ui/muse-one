import Foundation

enum AppTab: String, CaseIterable, Identifiable {
    case now, sources, live, search, discover, favorites, drive, library, local, settings, assistant
    var id: String { rawValue }
    var title: String {
        switch self {
        case .now: return "现在播放"
        case .sources: return "点播源"
        case .live: return "直播"
        case .search: return "搜索"
        case .discover: return "发现"
        case .favorites: return "收藏"
        case .drive: return "网盘"
        case .library: return "媒体库"
        case .local: return "本地文件"
        case .settings: return "设置"
        case .assistant: return "助手"
        }
    }
    var icon: String {
        switch self {
        case .now: return "play.rectangle"
        case .sources: return "antenna.radiowaves.left.and.right"
        case .live: return "tv"
        case .search: return "magnifyingglass"
        case .discover: return "safari"
        case .favorites: return "heart"
        case .drive: return "externaldrive"
        case .library: return "server.rack"
        case .local: return "folder"
        case .settings: return "gearshape"
        case .assistant: return "sparkles"
        }
    }
    /// Default bottom bar（助手已移到现在播放/搜索右上角，不进底栏）
    static let defaultTabs = "now,sources,discover,settings"
    /// 打开软件默认落在发现页（真机要求），
    /// 开场播完直接看大海报找片。
    static let defaultSelection: AppTab = .discover
    /// 发现页签被关掉/儿童模式隐藏时，落到第一个
    /// 可用页签，不让启动停在不存在的页上白屏。
    static func initialSelection(tabs: [AppTab]) -> AppTab {
        tabs.contains(.discover) ? .discover : (tabs.first ?? .now)
    }
}

/// 底栏布局规则（纯逻辑，单测覆盖）：不超过 5 个图标时
/// 全部直达；超过 5 个时前 4 个直达，第 5 格固定「更多」，
/// 其余图标收进「更多」里点选（真机反馈，不再左右拖动露出）。
enum BottomTabBarLayout {
    /// 底栏一排最多露出的格数（含「更多」）。
    static let maxVisibleCount = 5
    /// 超过上限时仍直达的图标数，最后一格留给「更多」。
    static let directCountWhenOverflow = 4

    static func hasMore(tabCount: Int) -> Bool {
        tabCount > maxVisibleCount
    }

    /// 直接摆在底栏上的页签（保持用户开启的先后顺序）。
    static func primaryTabs(_ tabs: [AppTab]) -> [AppTab] {
        hasMore(tabCount: tabs.count)
            ? Array(tabs.prefix(directCountWhenOverflow))
            : tabs
    }

    /// 收进「更多」的页签；不超过 5 个时为空。
    static func overflowTabs(_ tabs: [AppTab]) -> [AppTab] {
        hasMore(tabCount: tabs.count)
            ? Array(tabs.dropFirst(directCountWhenOverflow))
            : []
    }

    /// 当前页在「更多」里时，「更多」格亮选中水滴。
    static func isSelectionInMore(_ selection: AppTab,
                                  tabs: [AppTab]) -> Bool {
        overflowTabs(tabs).contains(selection)
    }
}


// MARK: - TVBox subscription models

/// One entry of a multi-warehouse （多仓） config: a named link to a
/// single-warehouse （单仓） config. Published form:
/// `{"urls":[{"name":"仓库一","url":"https://…/tvbox.json"}, …]}`
struct WarehouseEntry: Decodable, Equatable {
    var name: String
    var url: String

    enum CodingKeys: String, CodingKey { case name, url }

    init(name: String, url: String) {
        self.name = name
        self.url = url
    }

    init(from decoder: Decoder) throws {
        // Tolerate a bare string entry ("https://…") as well as objects.
        if let single = try? decoder.singleValueContainer(),
           let value = try? single.decode(String.self) {
            name = ""
            url = value
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeFlexibleString(.name) ?? ""
        url = try c.decodeFlexibleString(.url) ?? ""
    }

    /// Absolute URL string, resolving relative warehouse links against
    /// the multi-warehouse config they were listed in.
    func resolvedURLString(against base: URL?) -> String {
        let trimmed = url.trimmingCharacters(in: .whitespaces)
        guard let base, !trimmed.hasPrefix("http") else { return trimmed }
        return URL(string: trimmed, relativeTo: base)?.absoluteString ?? trimmed
    }
}

struct TVBoxConfig: Decodable {
    var sites: [Site] = []
    var lives: [LiveSource] = []
    /// Multi-warehouse entries; empty for a plain single-warehouse config.
    var urls: [WarehouseEntry] = []
    /// Default spider JAR (Android DEX) referenced by csp_ sites.
    var spider: String?

    enum CodingKeys: String, CodingKey {
        case sites, lives, urls, spider, jar, defaultSpider
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sites = (try? c.decodeIfPresent([Site].self, forKey: .sites)) ?? []
        lives = (try? c.decodeIfPresent([LiveSource].self, forKey: .lives)) ?? []
        urls = ((try? c.decodeIfPresent([WarehouseEntry].self, forKey: .urls)) ?? [])
            .filter { !$0.url.trimmingCharacters(in: .whitespaces).isEmpty }
        // 顶层默认 JAR 有的仓写 spider，有的写 jar / defaultSpider，
        // 只认 spider 会让 csp_ 源到网关时 jar 为空回 502。
        spider = try c.decodeFlexibleString(.spider)
            ?? c.decodeFlexibleString(.jar)
            ?? c.decodeFlexibleString(.defaultSpider)
    }

    var isMultiWarehouse: Bool { !urls.isEmpty }
    var isEmpty: Bool { sites.isEmpty && lives.isEmpty && urls.isEmpty }
}

/// What kind of engine a site needs, derived from TVBox `type` + `api`.
enum SiteKind: String {
    case jsonCMS       // type 1, http API
    case xmlCMS        // type 0, http API (not implemented yet)
    case jsPlugin      // type 3, api is a .js spider / drpy engine
    case pythonPlugin  // type 3, api is a .py spider (runs on the gateway)
    case jarPlugin     // type 3, api is csp_ClassName (Android DEX in a JAR)
    case unknown

    var label: String {
        switch self {
        case .jsonCMS: return "JSON 源"
        case .xmlCMS: return "XML 源"
        case .jsPlugin: return "JS 插件源"
        case .pythonPlugin: return "Python 插件源"
        case .jarPlugin: return "JAR 插件源"
        case .unknown: return "未知类型 · 暂不支持"
        }
    }
}

struct Site: Codable, Identifiable, Hashable, Sendable {
    var key: String
    var name: String
    var type: Int
    var api: String
    var searchable: Int?
    var quickSearch: Int?
    /// Plugin parameter: a rule-file URL for drpy sites, or an arbitrary
    /// string / JSON object handed to the spider's init(). Stored raw.
    var ext: String?
    /// Per-site spider JAR override (csp_ sites).
    var jar: String?

    var id: String { key }

    var kind: SiteKind {
        let lower = api.lowercased()
        if type == 1, api.hasPrefix("http") { return .jsonCMS }
        if type == 0, api.hasPrefix("http") { return .xmlCMS }
        if type == 3 {
            if api.hasPrefix("csp_") { return .jarPlugin }
            if lower.hasSuffix(".py") || lower.contains(".py?") { return .pythonPlugin }
            if lower.contains(".js") || api.hasPrefix("muse://") { return .jsPlugin }
        }
        return .unknown
    }

    var isJSONCMS: Bool { kind == .jsonCMS }
    var isJSPlugin: Bool { kind == .jsPlugin }
    var isJarPlugin: Bool { kind == .jarPlugin }
    var isPythonPlugin: Bool { kind == .pythonPlugin }
    /// JS / JAR / Python 插件都走 PluginEngine 的统一调用层
    ///（Python 与专有 JAR 在网关上跑，JS 本地优先、失败走网关）。
    var isPlugin: Bool { isJSPlugin || isJarPlugin || isPythonPlugin }
    var isSupported: Bool { isJSONCMS || isPlugin || kind == .xmlCMS }

    enum CodingKeys: String, CodingKey {
        case key, name, type, api, searchable, quickSearch, ext, jar
    }

    init(key: String, name: String, type: Int, api: String,
         searchable: Int? = 1, quickSearch: Int? = 1,
         ext: String? = nil, jar: String? = nil) {
        self.key = key; self.name = name; self.type = type; self.api = api
        self.searchable = searchable; self.quickSearch = quickSearch
        self.ext = ext; self.jar = jar
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = try c.decodeFlexibleString(.key) ?? UUID().uuidString
        name = try c.decodeFlexibleString(.name) ?? key
        type = try c.decodeFlexibleInt(.type) ?? 0
        api = try c.decodeFlexibleString(.api) ?? ""
        searchable = try c.decodeFlexibleInt(.searchable)
        quickSearch = try c.decodeFlexibleInt(.quickSearch)
        ext = try c.decodeRawJSONValue(.ext)
        jar = try c.decodeFlexibleString(.jar)
    }

    /// Resolve relative api/ext/jar paths (e.g. "./js/rule.js") against
    /// the subscription URL they came from.
    func resolved(against base: URL?) -> Site {
        guard let base else { return self }
        var copy = self
        copy.api = Self.resolve(api, against: base)
        if let ext { copy.ext = Self.resolve(ext, against: base) }
        if let jar { copy.jar = Self.resolve(jar, against: base) }
        return copy
    }

    private static func resolve(_ value: String, against base: URL) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        // 相对路径不止 ./ ../ / 三种：不少仓直接写
        // lib/drpy2.min.js、js/规则.js、jar/spider.jar;md5;…，
        // 不拼完整的话 JS 引擎和 JAR 网关都拉不到文件。
        // ext 是任意字符串/JSON，只拼明确像路径的值，
        // 不把普通参数误当地址。
        let pathPart = trimmed.components(separatedBy: ";").first ?? trimmed
        let lower = pathPart.lowercased()
        let looksLikePath = trimmed.hasPrefix("./")
            || trimmed.hasPrefix("../") || trimmed.hasPrefix("/")
            || (!trimmed.contains(" ") && !trimmed.contains("{")
                && !trimmed.contains("\"")
                && (lower.hasSuffix(".js") || lower.hasSuffix(".py")
                    || lower.hasSuffix(".jar") || lower.hasSuffix(".json")
                    || lower.hasSuffix(".txt")
                    || (trimmed.contains("/") && !trimmed.contains(":"))))
        guard looksLikePath,
              !lower.hasPrefix("http://"), !lower.hasPrefix("https://"),
              !lower.hasPrefix("csp_"), !lower.hasPrefix("muse://"),
              !lower.hasPrefix("assets://") else { return value }
        return URL(string: APIClient.percentEncodedURLString(trimmed),
                   relativeTo: base)?.absoluteString ?? value
    }
}

struct LiveSource: Codable, Identifiable, Hashable {
    var name: String
    var url: String
    var type: Int?

    var id: String { url }

    enum CodingKeys: String, CodingKey { case name, url, type }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeFlexibleString(.name) ?? "直播"
        url = try c.decodeFlexibleString(.url) ?? ""
        type = try c.decodeFlexibleInt(.type)
    }
}

struct SubscriptionRecord: Codable, Identifiable {
    var id: UUID = UUID()
    var name: String
    var urlString: String
    var addedAt: Date = Date()
    var sites: [Site]
    var lives: [LiveSource]
    var spider: String?

    /// 仓有没有真名字（多仓条目给的「肥猫」「王二小」）。
    /// 名字等于地址域名（gh-proxy.org）或等于地址文件名
    /// （feimao）都是没拿到名字时的兜底，不算真名字：
    /// 刷新逐个重拉仓时不能拿兜底把真名字覆盖掉。
    var hasRealName: Bool {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return false }
        if trimmed == URL(string: urlString)?.host { return false }
        return trimmed.lowercased()
            != Self.fileStem(for: urlString).lowercased()
    }

    /// 显示用仓名：有真名字用真名字；名字已被域名或拼音
    /// 文件名占了的旧数据，按系统语言显示中文仓名
    /// （…/output/feimao.json → 肥猫），不用重新添加多仓；
    /// 认不出的仓保留文件名，至少每个仓不一样。
    var displayName: String {
        // 已知仓先认中文名：多仓条目本身给的也是英文缩写
        // （ttkx、jigedos、noimank…），或刷新后只剩文件名
        // （m、js、111…），都不能原样露在中文界面上。
        if let chinese = Self.knownChineseName(
            name: name, urlString: urlString) {
            return chinese
        }
        if hasRealName {
            return name.trimmingCharacters(in: .whitespaces)
        }
        return Self.fallbackName(for: urlString)
    }

    /// 常见仓的拼音/缩写文件名 → 中文名（仓的通行中文名）。
    /// 系统是中文界面，仓名就该显示中文，不露拼音文件名。
    static let knownChineseNames: [String: String] = [
        "feimao": "肥猫",
        "wangerxiao": "王二小",
        "laoliubei": "老刘备",
        "xiaoma": "小马",
        "fantaiying": "饭太硬",
        "xiaohezi": "小盒子单仓",
        "xh2_t3": "小盒子多仓",
        "citong": "刺桐娱乐",
        "gao_js": "高天流云",
        "shiguang": "拾光多仓",
        "tinghao": "挺好多仓",
        "fish": "小鱼",
        "tvbox443": "极简单仓",
        "hccx": "何诚茶锈",
        // 多仓条目直接给英文缩写的仓。
        "ttkx": "天天开心",
        "tmoom_xh": "小荷",
        "jigedos": "非凡",
        "jundie": "俊佬",
        "jundie_yosakoi": "俊佬",
        "mdxgh": "码点",
        "mdxqh": "码点",
        "noimank": "健康家用",
        // 刷新单个仓后只剩原始文件名的仓。
        "m": "老刘备",
        "js": "高天流云",
        "111": "欧歌",
        "xh": "小荷",
        "xyq": "香雅情",
        "top98": "俊佬",
        "wex": "王二小",
    ]

    /// 按仓名或地址认已知仓的中文名。文件名会撞（高天流云
    /// 的 XYQ.json 与香雅情 xyq 只差大小写），先按地址里
    /// 的作者/域名认，再退回文件名和仓名缩写。
    static func knownChineseName(name: String,
                                 urlString: String) -> String? {
        let url = urlString.lowercased()
            .removingPercentEncoding ?? urlString.lowercased()
        let byURL: [(String, String)] = [
            ("gaotianliuyun/gao/master/xyq", "高天流云香雅情"),
            ("gaotianliuyun", "高天流云"),
            ("xyq254245", "香雅情"),
            ("liucn.cc/box/m", "老刘备"),
            ("liu673cn/box/m", "老刘备"),
            ("nxog.top/m/111", "欧歌"),
            ("huichunniao.cn/xh", "小荷"),
            ("tmoom/xh", "小荷"),
            ("tmoom/ttkx", "天天开心"),
            ("ttkx.", "天天开心"),
            ("jigedos", "非凡"),
            ("jundie", "俊佬"),
            ("mdxgh", "码点"),
            ("noimank", "健康家用"),
            ("yoursmile66/tvbox", "南风"),
            ("yw88075", "心魔"),
            ("szyyds.cn/tv/x", "小马"),
            ("xhztv.top/xhz", "小盒子单仓"),
            ("xhztv.top/4k", "4K小盒子"),
            ("cttv.vip", "刺桐娱乐"),
            ("hechengchaxiu", "何诚茶锈"),
        ]
        for (pattern, chinese) in byURL where url.contains(pattern) {
            return chinese
        }
        if let chinese = knownChineseNames[
            fileStem(for: urlString).lowercased()] {
            return chinese
        }
        // 仓名本身就是缩写（ttkx、tmoom xh）时按缩写认。
        let key = name.trimmingCharacters(in: .whitespaces)
            .lowercased()
            .replacingOccurrences(of: " ", with: "_")
        return knownChineseNames[key]
    }

    /// 地址最后一段文件名（去扩展名）。
    static func fileStem(for urlString: String) -> String {
        URL(string: urlString)?.deletingPathExtension()
            .lastPathComponent
            .removingPercentEncoding?
            .trimmingCharacters(in: .whitespaces) ?? ""
    }

    /// 没名字时的兜底名：已知仓先给中文名；其余用地址
    /// 最后一段文件名（去扩展名），通用名（index/config）
    /// 没区分度，退回域名。
    static func fallbackName(for urlString: String) -> String {
        let stem = fileStem(for: urlString)
        if let chinese = knownChineseName(name: "",
                                          urlString: urlString) {
            return chinese
        }
        let generic: Set<String> = ["", "index", "config", "api"]
        if !generic.contains(stem.lowercased()) {
            return stem
        }
        return URL(string: urlString)?.host ?? "订阅"
    }
}

/// 仓卡 / 源卡长按菜单：每个仓、每个源都同一套四项，
/// 顺序固定（置顶、源测试、刷新、删除），界面按
/// allCases 逐项生成，单测锁住不许漏项或乱序。
enum WarehouseSourceMenuAction: String, CaseIterable {
    case pin
    case test
    case refresh
    case delete

    func title(pinned: Bool, refreshing: Bool = false) -> String {
        switch self {
        case .pin: return pinned ? "取消置顶" : "置顶"
        case .test: return "源测试"
        case .refresh: return refreshing ? "刷新中…" : "刷新"
        case .delete: return "删除"
        }
    }

    func systemImage(pinned: Bool) -> String {
        switch self {
        case .pin: return pinned ? "pin.slash" : "pin"
        case .test: return "checkmark.circle"
        case .refresh: return "arrow.clockwise"
        case .delete: return "trash"
        }
    }
}

/// 仓列表「满一屏 + 更多」：仓有几十个时不要全部列出，
/// 先显示满一屏，下面加「更多」，点一次再展开一屏，
/// 直到列完。页大小按可用宽高和卡片尺寸算（列数 ×
/// 一屏行数），旋转/分屏尺寸变了跟着变；单测锁住
/// 不许一上来全列、也不许点更多没反应。
enum WarehouseMorePolicy {
    /// 一屏能放几张仓卡。reservedHeight 是列表上方
    /// 已占掉的高度（设置页的添加框等），扣掉后剩下的
    /// 才算列表自己的一屏；至少留一行，不会算出 0。
    static func pageSize(viewportWidth: Double,
                         viewportHeight: Double,
                         minCardWidth: Double,
                         spacing: Double = 10,
                         aspect: Double = 1.45,
                         reservedHeight: Double = 0) -> Int {
        let width = max(viewportWidth, minCardWidth)
        let columns = max(
            1, Int((width + spacing) / (minCardWidth + spacing)))
        let cardWidth = (width - spacing * Double(columns - 1))
            / Double(columns)
        let cardHeight = cardWidth / max(aspect, 0.1)
        let usableHeight = max(viewportHeight - reservedHeight,
                               cardHeight)
        let rows = max(
            1, Int((usableHeight + spacing)
                   / (cardHeight + spacing)))
        return columns * rows
    }

    /// 实际显示几个：没点「更多」只列满一屏，
    /// 点一次「更多」加载全部（不再逐屏展开）。
    static func visibleCount(total: Int, expanded: Bool,
                             pageSize: Int) -> Int {
        guard total > 0, pageSize > 0 else { return 0 }
        return expanded ? total : min(total, pageSize)
    }

    /// 下面还要不要加「更多」。
    static func hasMore(total: Int, expanded: Bool,
                        pageSize: Int) -> Bool {
        visibleCount(total: total, expanded: expanded,
                     pageSize: pageSize) < total
    }

    /// 还没列出的仓有几个（「更多」按钮上写清）。
    static func remainingCount(total: Int, expanded: Bool,
                               pageSize: Int) -> Int {
        max(0, total - visibleCount(total: total,
                                    expanded: expanded,
                                    pageSize: pageSize))
    }
}

/// 最近进入的仓/源标记：从源列表/检测页返回时，
/// 刚看的那个仓卡（或源卡）放大高亮几秒，用户
/// 不用记刚才进的是哪个。只存内存不落盘。
struct RecentVisitMark: Equatable {
    var key: String
    var label: String
    var at: Date
}

enum RecentVisitHighlight {
    /// 高亮停留秒数：够看清是哪个，又不长期占着。
    static let durationSeconds: Double = 6

    static func isActive(markedAt: Date, now: Date) -> Bool {
        let elapsed = now.timeIntervalSince(markedAt)
        return elapsed >= 0 && elapsed < durationSeconds
    }

    static func remainingSeconds(markedAt: Date,
                                 now: Date) -> Double {
        max(0, durationSeconds - now.timeIntervalSince(markedAt))
    }

    /// 目标卡还没列出来（在「更多」后面）时要先展开，
    /// 否则滚过去也看不见。
    static func needsExpansion(index: Int,
                               visibleCount: Int) -> Bool {
        index >= visibleCount
    }
}

/// 用户自建的源分组（源管理 → 新建分组）：只存源 key，
/// 源本身仍在各自的仓里，刷新订阅不丢分组。
struct SiteGroup: Codable, Identifiable {
    var id: UUID = UUID()
    var name: String
    var siteKeys: [String] = []
}

struct PlaylistRecord: Codable, Identifiable {
    var id: UUID = UUID()
    var name: String
    var urlString: String
    var addedAt: Date = Date()
    var channels: [LiveChannel]
}

// MARK: - Catalog models

struct VodCategory: Identifiable, Hashable {
    var id: String
    var name: String
}

struct Episode: Identifiable, Hashable {
    /// m3u8 线的一集：线路名含 m3u8 或地址 .m3u8。
    /// 默认选线只认它（dytt 类测可用实际播不了，
    /// 2026-12-27 用户定只把 m3u8 默认）。
    var isM3U8Line: Bool {
        sourceName.lowercased().contains("m3u8")
            || urlString.lowercased().contains(".m3u8")
    }
    var sourceName: String
    var title: String
    var urlString: String
    var id: String { sourceName + "|" + title + "|" + urlString }
}

struct VodItem: Codable, Identifiable, Hashable {
    var siteKey: String
    var siteName: String
    var vodId: String
    var title: String
    var pic: String?
    var remarks: String?
    var year: String?
    var area: String?
    var typeName: String?
    var actor: String?
    var director: String?
    var content: String?
    var playFrom: String?
    var playURL: String?
    var score: String?

    var id: String { siteKey + "-" + vodId }

    /// 详情页干净片名：有些源把标题写成 SEO 长串
    /// （「2026 美国,芬兰动画片《愤怒的小鸟3》完整版_
    /// 在线云点播_视频高清下载-韩片网」），原样大字
    /// 显示又大又乱。有《》只取书名号里；没有就砍掉
    /// 下划线后的杂尾和「完整版/在线观看」类后缀。
    /// 只管显示，搜索/历史仍用原 title。
    var displayTitle: String {
        let raw = title.trimmingCharacters(in: .whitespaces)
        if let open = raw.firstIndex(of: "《"),
           let close = raw[open...].firstIndex(of: "》") {
            let inside = raw[raw.index(after: open)..<close]
                .trimmingCharacters(in: .whitespaces)
            if !inside.isEmpty { return inside }
        }
        var name = raw.components(separatedBy: "_").first ?? raw
        for suffix in ["完整版", "在线观看", "在线播放",
                       "高清下载", "免费观看"] {
            if let range = name.range(of: suffix) {
                name = String(name[..<range.lowerBound])
            }
        }
        name = name.trimmingCharacters(
            in: CharacterSet(charactersIn: " -·|"))
        return name.isEmpty ? raw : name
    }

    var metaLine: String {
        [year, area, typeName, remarks]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    /// TVBox play strings: sources separated by "$$$", episodes by "#",
    /// each episode is "title$url".
    var episodeGroups: [(source: String, episodes: [Episode])] {
        guard let playURL, !playURL.isEmpty else { return [] }
        let sources = (playFrom ?? "")
            .components(separatedBy: "$$$")
        let groups = playURL.components(separatedBy: "$$$")
        return groups.enumerated().compactMap { index, group in
            let sourceName = index < sources.count && !sources[index].isEmpty
                ? sources[index] : "线路 \(index + 1)"
            let episodes: [Episode] = group
                .components(separatedBy: "#")
                .compactMap { raw in
                    let parts = raw.components(separatedBy: "$")
                    guard parts.count >= 2 else { return nil }
                    let url = parts.dropFirst().joined(separator: "$")
                        .trimmingCharacters(in: .whitespaces)
                    guard !url.isEmpty else { return nil }
                    let title = parts[0].trimmingCharacters(in: .whitespaces)
                    return Episode(
                        sourceName: sourceName,
                        title: title.isEmpty ? "播放" : title,
                        urlString: url
                    )
                }
            return episodes.isEmpty ? nil : (sourceName, episodes)
        }
    }
    /// 默认线路组：有 m3u8 线只默认 m3u8 线，
    /// 没有 m3u8 才退第一条其他线。
    var defaultEpisodeGroup:
        (source: String, episodes: [Episode])? {
        let groups = episodeGroups
        return groups.first {
            $0.source.lowercased().contains("m3u8")
                || ($0.episodes.first?.isM3U8Line ?? false)
        } ?? groups.first
    }

    /// 默认第一集（默认线路组的第一集）。
    var defaultFirstEpisode: Episode? {
        defaultEpisodeGroup?.episodes.first
    }
}

/// M3U 回放（catchup）声明：源在 #EXTINF 里写的
/// catchup / catchup-source / catchup-days。没有声明的源
/// 不等于一定不能回放（见 LiveCatchupBuilder 的尝试模式），
/// 但只有声明了才算源明确支持。
struct LiveCatchup: Codable, Hashable {
    /// default / append / shift / flussonic / xtream / vod 等。
    var type: String
    /// 回放地址模板（含 {utc}/{duration} 等占位符），可空。
    var source: String?
    /// 可回看天数（catchup-days），可空。
    var days: Double?
}

struct LiveChannel: Codable, Identifiable, Hashable {
    var name: String
    var group: String
    var urlString: String
    var logo: String?
    var tvgId: String?
    var catchup: LiveCatchup? = nil

    var id: String { group + "|" + name + "|" + urlString }
}

/// 每集观看状态（影片介绍/选集区状态标）：
/// 播到接近片尾=已看，看了一截=继续，没看过=待播。
enum EpisodeWatchState: Equatable {
    case finished
    case inProgress
    case unwatched

    var label: String {
        switch self {
        case .finished: return "已看"
        case .inProgress: return "继续"
        case .unwatched: return "待播"
        }
    }

    /// 总时长未知时不编造已看：有进度只算继续。
    /// 播到 95% 或只剩最后一分钟内算播完（片尾字幕）。
    static func classify(positionSeconds: Double,
                         durationSeconds: Double?)
        -> EpisodeWatchState {
        guard positionSeconds > 5 else { return .unwatched }
        if let durationSeconds, durationSeconds > 30 {
            let fraction = positionSeconds / durationSeconds
            if fraction >= 0.95
                || (fraction >= 0.85
                    && durationSeconds - positionSeconds <= 60) {
                return .finished
            }
        }
        return .inProgress
    }
}

struct HistoryEntry: Codable, Identifiable {
    var item: VodItem
    var episodeTitle: String
    /// 解析后的直链。可能带签名会过期、也可能要
    /// 请求头才播得了，所以不能只存它就当续播地址
    /// （现在播放点海报进页直接卡死：详情入口现
    /// 解析是新直链+请求头，历史入口拿旧直链裸播）。
    var episodeURL: String
    var positionSeconds: Double
    var updatedAt: Date
    /// 本集总时长（秒）；旧记录没有，进度百分比就不显示，
    /// 不拿估算值糊弄。播放时由各内核回调补齐。
    var durationSeconds: Double?
    /// 当时播的那条线路名；旧记录没有，续播时按
    /// 集名在选集里找回原集重新解析。
    var sourceName: String?
    /// 解析时插件给的请求头（Referer/UA 等）；
    /// 旧记录没有，重新解析时现拿。
    var headers: [String: String]?

    /// 续播要解析的原集：在选集里按线路名+集名
    /// 找回（旧记录没线路名就按集名找第一条同名），
    /// 找不到才退回旧直链本身。续播先拿原集重新
    /// 解析出新直链+请求头，解析失败再用旧直链兜底。
    var resumeEpisode: Episode {
        HistoryResumeLogic.originalEpisode(
            item: item, episodeTitle: episodeTitle,
            sourceName: sourceName)
            ?? Episode(sourceName: sourceName ?? "",
                       title: episodeTitle,
                       urlString: episodeURL)
    }

    /// 选集里还找得到原集（能重新解析）；找不到
    /// 就只能用旧直链，别拿直链再走插件解析。
    var hasOriginalEpisode: Bool {
        HistoryResumeLogic.originalEpisode(
            item: item, episodeTitle: episodeTitle,
            sourceName: sourceName) != nil
    }

    var id: String { episodeURL }

    /// 真实观看进度 0...1；总时长未知时 nil。
    var progressFraction: Double? {
        guard let durationSeconds, durationSeconds > 30 else { return nil }
        return min(1, max(0, positionSeconds / durationSeconds))
    }

    var progressPercentText: String? {
        progressFraction.map { "\(Int(($0 * 100).rounded()))%" }
    }
}

/// 历史续播原集找回（纯逻辑，可单测）：存了线路名
/// 就只认那条线路的同名集，不串到别的线路；没存
/// （旧记录）按集名找第一条同名。找不到返回 nil，
/// 调用方退回旧直链。
enum HistoryResumeLogic {
    static func originalEpisode(item: VodItem,
                                episodeTitle: String,
                                sourceName: String?)
        -> Episode? {
        let groups = item.episodeGroups
        if let sourceName, !sourceName.isEmpty {
            if let group = groups.first(where: {
                $0.source == sourceName
            }), let episode = group.episodes.first(where: {
                $0.title == episodeTitle
            }) {
                return episode
            }
        }
        for group in groups {
            if let episode = group.episodes.first(where: {
                $0.title == episodeTitle
            }) {
                return episode
            }
        }
        return nil
    }
}

// MARK: - Flexible decoding helpers (CMS APIs mix strings and numbers)

extension KeyedDecodingContainer {
    func decodeFlexibleString(_ key: Key) throws -> String? {
        if let value = try? decodeIfPresent(String.self, forKey: key) {
            return value
        }
        if let value = try? decodeIfPresent(Int.self, forKey: key) {
            return String(value)
        }
        if let value = try? decodeIfPresent(Double.self, forKey: key) {
            return String(value)
        }
        return nil
    }

    func decodeFlexibleInt(_ key: Key) throws -> Int? {
        if let value = try? decodeIfPresent(Int.self, forKey: key) {
            return value
        }
        if let value = try? decodeIfPresent(String.self, forKey: key) {
            return Int(value)
        }
        return nil
    }
}

extension String {
    /// HTML 实体解码（全 App 简介/标题统一走这里）：
    /// 命名实体、十进制/十六进制数字实体都解，
    /// 双重编码（&amp;nbsp;）反复解到稳定为止；
    /// &nbsp 这类丢了分号的常见实体也认。
    /// 真机简介开头露字面量「&nbsp;」就是旧版只
    /// 替换带分号小写一种、源里写法一变就漏。
    var decodedHTMLEntities: String {
        var text = self
        for _ in 0..<3 {
            let decoded = text.decodingHTMLEntitiesOnce
            if decoded == text { break }
            text = decoded
        }
        return text
    }

    private var decodingHTMLEntitiesOnce: String {
        let named: [String: String] = [
            "nbsp": " ", "ensp": " ", "emsp": " ",
            "thinsp": " ", "amp": "&", "lt": "<",
            "gt": ">", "quot": "\"", "apos": "'",
            "hellip": "…", "mdash": "—", "ndash": "–",
            "lsquo": "‘", "rsquo": "’",
            "ldquo": "“", "rdquo": "”",
            "middot": "·", "bull": "•",
            "laquo": "«", "raquo": "»",
            "copy": "©", "reg": "®", "trade": "™",
            "deg": "°", "plusmn": "±", "times": "×",
            "divide": "÷", "yen": "¥", "pound": "£",
            "euro": "€", "cent": "¢", "shy": "",
            "zwnj": "", "zwj": "", "lrm": "", "rlm": "",
        ]
        // 常见实体分号可有可无；其余命名实体必须
        // 带分号，免得把正文里的 & 后单词误吞。
        let loose = named.keys.joined(separator: "|")
        let pattern = "&(#x[0-9a-fA-F]+|#[0-9]+|"
            + loose + ");?|&([a-zA-Z][a-zA-Z0-9]+);"
        guard let regex = try? NSRegularExpression(
            pattern: pattern, options: .caseInsensitive)
        else { return self }
        var result = self
        let matches = regex.matches(
            in: self,
            range: NSRange(self.startIndex..., in: self))
        for match in matches.reversed() {
            guard let whole = Range(match.range, in: result)
            else { continue }
            let body: String
            if match.range(at: 1).location != NSNotFound,
               let range = Range(match.range(at: 1),
                                 in: self) {
                body = String(self[range])
            } else if match.range(at: 2).location
                        != NSNotFound,
                      let range = Range(match.range(at: 2),
                                        in: self) {
                body = String(self[range])
            } else { continue }
            let replacement: String?
            let lower = body.lowercased()
            if lower.hasPrefix("#x") {
                replacement = UInt32(lower.dropFirst(2),
                                     radix: 16)
                    .flatMap(UnicodeScalar.init)
                    .map(String.init)
            } else if lower.hasPrefix("#") {
                replacement = UInt32(lower.dropFirst())
                    .flatMap(UnicodeScalar.init)
                    .map(String.init)
            } else {
                replacement = named[lower]
            }
            if let replacement {
                result.replaceSubrange(whole,
                                       with: replacement)
            }
        }
        return result
    }

    /// 简介纯文本：换行类标签转段落、其余标签去掉、
    /// 实体解码、多余空白收拢。全 App 显示简介
    /// 都用它，不再各处自己替换一两种实体。
    var strippedHTML: String {
        var text = replacingOccurrences(
            of: "(?i)<br\\s*/?>|</p>|</div>|</li>|</tr>",
            with: "\n", options: .regularExpression)
        text = text.replacingOccurrences(
            of: "<[^>]+>", with: "",
            options: .regularExpression)
        text = text.decodedHTMLEntities
        // 解码后可能露出原本编码着的标签，再清一遍。
        text = text.replacingOccurrences(
            of: "(?i)<br\\s*/?>|</p>|</div>|</li>|</tr>",
            with: "\n", options: .regularExpression)
        text = text.replacingOccurrences(
            of: "<[^>]+>", with: "",
            options: .regularExpression)
        let lines = text
            .replacingOccurrences(
                of: "[ \\t\\u{00A0}]+", with: " ",
                options: .regularExpression)
            .split(separator: "\n",
                   omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(
                in: .whitespaces) }
        var kept: [String] = []
        for line in lines {
            if line.isEmpty, kept.last?.isEmpty ?? true {
                continue
            }
            kept.append(line)
        }
        return kept.joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension KeyedDecodingContainer {
    /// Decode a value that may be a string, number, object or array and
    /// return it as raw text (objects/arrays are re-serialized to JSON).
    func decodeRawJSONValue(_ key: Key) throws -> String? {
        if let value = try? decodeIfPresent(String.self, forKey: key) {
            return value
        }
        if let value = try? decodeIfPresent(JSONValue.self, forKey: key),
           let data = try? JSONEncoder().encode(value) {
            return String(data: data, encoding: .utf8)
        }
        return nil
    }
}

enum JSONValue: Codable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: JSONValue])
    case array([JSONValue])
    case null

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([String: JSONValue].self) { self = .object(v) }
        else if let v = try? c.decode([JSONValue].self) { self = .array(v) }
        else { self = .null }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .bool(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .null: try c.encodeNil()
        }
    }
}
