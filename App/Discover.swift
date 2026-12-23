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

/// 分类横排的一行：一类一个标题，卡片横滑。
struct DiscoverRow: Identifiable {
    var id: String
    var label: String
    var items: [DiscoverItem]
}

struct DiscoverView: View {
    @EnvironmentObject private var store: Store
    @AppStorage("tmdbKey") private var tmdbKey = ""
    @AppStorage(AIConnection.enabledKey) private var assistantEnabled = true
    /// TMDB 分类（全部/电影/剧集/各题材），记住上次选的。
    @AppStorage("tmdbCategory") private var tmdbCategory = "all"
    @State private var source = "douban"
    @State private var items: [DiscoverItem] = []
    @State private var rows: [DiscoverRow] = []
    /// 分类横排上线时把旧布局切过来一次，之后尊重用户选择。
    @AppStorage("discoverRowsMigrated") private var rowsMigrated = false
    @State private var loading = false
    @State private var error: String?
    @AppStorage("discoverLayout") private var layout = "rows"
    @AppStorage("discoverSort") private var sort = "hot"
    @State private var heroIndex = 0
    @State private var page = 1
    @State private var loadingMore = false
    @State private var hasMore = true
    @State private var palette: PosterRGB?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 沉浸式头图（真机反馈）：大海报填满上部，
    /// 手机 480 高贴顶铺满（含状态栏下），「发现」透明大字
    /// 与控件浮在海报上；电视保持大图。
    private var heroHeight: CGFloat {
        #if os(tvOS)
        return 430
        #elseif os(macOS)
        return 420
        #else
        return 560
        #endif
    }

    private var heroItem: DiscoverItem? {
        guard !sortedItems.isEmpty else { return nil }
        return sortedItems[min(heroIndex, min(8, sortedItems.count) - 1)]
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
        // 电视上海报墙铺满：约 7 列大海报，焦点放大不挤。
        return [GridItem(.adaptive(minimum: 230), spacing: 18)]
        #else
        switch layout {
        case "grid2":
            return [GridItem(.flexible(), spacing: 6),
                    GridItem(.flexible(), spacing: 6)]
        case "grid4":
            return Array(repeating: GridItem(.flexible(), spacing: 4), count: 4)
        default:
            return Array(repeating: GridItem(.flexible(), spacing: 6), count: 3)
        }
        #endif
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
              // 海报还没出来时垫一层暖色底，透明大字不浮在白底上
              if sortedItems.isEmpty {
                  Theme.amberGradient
                      .frame(height: 340)
                      #if os(iOS)
                      .ignoresSafeArea(.container, edges: .top)
                      #endif
              }
              Group {
                if loading {
                    ScrollView {
                        PosterWallSkeleton(label: "海报加载中…")
                            .padding(.top, 120)
                    }
                } else if let error {
                    EmptyHint(title: "加载失败", message: error)
                        .padding(.top, 120)
                } else {
                    ScrollView {
                      LazyVStack(spacing: 0) {
                        if !sortedItems.isEmpty {
                            TabView(selection: $heroIndex) {
                                ForEach(Array(sortedItems.prefix(8).enumerated()),
                                        id: \.offset) { index, item in
                                  NavigationLink {
                                    SearchView(initialKeyword: item.title)
                                        .environmentObject(store)
                                  } label: {
                                    ZStack(alignment: .bottom) {
                                        CachedPosterImage(url: URL(string: item.poster ?? "")) { image in
                                            image.resizable().scaledToFill()
                                        } placeholder: { Theme.amberGradient }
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
                                        VStack(spacing: 8) {
                                            Text(item.title)
                                                .font(.system(
                                                    size: 46, weight: .black,
                                                    design: .rounded))
                                                .foregroundStyle(.white)
                                                .multilineTextAlignment(.center)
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
                                                    .multilineTextAlignment(.center)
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
                                                     ? "豆瓣热门"
                                                     : "TMDB · \(DiscoverFeed.tmdbCategoryLabel(tmdbCategory))")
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
                                                .multilineTextAlignment(.center)
                                                .lineLimit(2)
                                                .padding(.horizontal, 24)
                                        }
                                        .padding(.bottom, 26)
                                    }
                                  }
                                  .buttonStyle(.droplet)
                                  .accessibilityLabel("\(item.title)，点开搜索片源")
                                    .tag(index)
                                }
                            }
                            #if os(macOS)
                            .tabViewStyle(.automatic)
                            #else
                            .tabViewStyle(.page(indexDisplayMode: .always))
                            #endif
                            .frame(height: heroHeight)
                        }
                      if layout == "rows" {
                        categoryRows
                      } else if layout == "list" {
                        LazyVStack(spacing: 8) {
                            ForEach(Array(sortedItems.enumerated()),
                                    id: \.element.id) { index, item in
                              NavigationLink {
                                SearchView(initialKeyword: item.title)
                                    .environmentObject(store)
                              } label: {
                                HStack(spacing: 12) {
                                    CachedPosterImage(url: URL(string: item.poster ?? "")) { image in
                                        image.resizable().scaledToFill()
                                    } placeholder: { Theme.amberGradient }
                                    .frame(width: 84, height: 120)
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(item.title).font(.headline)
                                            .lineLimit(2)
                                        Text([item.year, item.rating.map { "评分 " + $0 }]
                                            .compactMap { $0 }.joined(separator: " · "))
                                            .font(.subheadline)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                }
                                .padding(8)
                                .glassCard()
                              }
                              .buttonStyle(.droplet)
                                .posterReveal(seed: item.title)
                                .onAppear { autoLoadIfNearEnd(index) }
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.top, 2)
                        .padding(.bottom, 6)
                      } else {
                        LazyVGrid(columns: columns,
                                  spacing: 6) {
                            ForEach(Array(sortedItems.enumerated()),
                                    id: \.element.id) { index, item in
                                NavigationLink {
                                    SearchView(initialKeyword: item.title)
                                        .environmentObject(store)
                                } label: {
                                    DiscoverCard(item: item)
                                }
                                .buttonStyle(.droplet)
                                .accessibilityLabel("\(item.title)，点开搜索片源")
                                    .onAppear { autoLoadIfNearEnd(index) }
                            }
                        }
                        .padding(.horizontal, 4)
                        .padding(.top, 2)
                        .padding(.bottom, 6)
                      }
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
              }
              headerOverlay
            }
            .background { AmbienceSpillBackground(ambience: ambience) }
            .navigationTitle("发现")
            #if os(iOS)
            // 不要标题栏：「发现」透明大字直接浮在海报墙里
            .toolbar(.hidden, for: .navigationBar)
            #endif
            .assistantEdgeSwipe()
            .task {
                if !rowsMigrated {
                    rowsMigrated = true
                    layout = "rows"
                }
                // 头图自动轮播（轮播感），不用手动滑；
                // 减少动态效果时不自动换。
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(5))
                    guard !reduceMotion, sortedItems.count > 1 else {
                        continue
                    }
                    withAnimation(.easeInOut(duration: 0.55)) {
                        heroIndex = (heroIndex + 1)
                            % min(8, sortedItems.count)
                    }
                }
            }
            .task(id: source + "|" + tmdbCategory + "|"
                    + (layout == "rows" ? "rows" : "wall")) {
                await load()
            }
            .task(id: heroItem?.poster) {
                palette = await PosterPalette.load(
                    urlString: heroItem?.poster)
            }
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
                        Image(systemName: "arrow.clockwise")
                            .font(.headline)
                            .foregroundStyle(.white)
                            .frame(width: 42, height: 38)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.droplet)
                    .accessibilityLabel("刷新")
                    // 数据源（豆瓣/TMDB）与海报布局（大海报/三列/
                    // 四列/列表）不再常驻占屏，收进右上三点菜单，
                    // 点开直接显示选项，当前项打勾。
                    Menu {
                        Section("数据源") {
                            Button {
                                source = "douban"
                            } label: {
                                if source == "douban" {
                                    Label("豆瓣热门",
                                          systemImage: "checkmark")
                                } else {
                                    Text("豆瓣热门")
                                }
                            }
                            Button {
                                source = "tmdb"
                            } label: {
                                if source == "tmdb" {
                                    Label("TMDB 趋势",
                                          systemImage: "checkmark")
                                } else {
                                    Text("TMDB 趋势")
                                }
                            }
                        }
                        // TMDB 分类：全部/电影/剧集 + 题材，
                        // 点哪类就切到 TMDB 看哪类海报。
                        Section("TMDB 分类") {
                            ForEach(DiscoverFeed.tmdbCategories,
                                    id: \.id) { category in
                                Button {
                                    tmdbCategory = category.id
                                    source = "tmdb"
                                } label: {
                                    if source == "tmdb"
                                        && tmdbCategory == category.id {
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
                                     ("grid2", "大海报"),
                                     ("grid3", "三列"),
                                     ("grid4", "四列"),
                                     ("list", "列表")],
                                    id: \.0) { value, label in
                                Button {
                                    layout = value
                                } label: {
                                    if layout == value {
                                        Label(label,
                                              systemImage: "checkmark")
                                    } else {
                                        Text(label)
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
                    .accessibilityLabel("显示选项")
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .liquidGlassCapsule(onDark: true)
                .padding(.top, 14)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 2)
        // 玻璃控件在深色海报上按深色渲染，字才看得清
        .environment(\.colorScheme, .dark)
    }

    /// 分类横排：每类一行、标题在左、卡片横滑，
    /// 上下滑换类，左右滑看这一类。
    private var categoryRows: some View {
        LazyVStack(alignment: .leading, spacing: 26) {
            ForEach(rows) { row in
                VStack(alignment: .leading, spacing: 10) {
                    Text(row.label)
                        .font(.title3.bold())
                        .padding(.horizontal, 14)
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 10) {
                            ForEach(row.items) { item in
                                NavigationLink {
                                    SearchView(initialKeyword: item.title)
                                        .environmentObject(store)
                                } label: {
                                    DiscoverRowCard(item: item)
                                }
                                .buttonStyle(.droplet)
                                .accessibilityLabel(
                                    "\(item.title)，点开搜索片源")
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 4)
                    }
                }
            }
        }
        .padding(.top, 16)
        .padding(.bottom, 14)
    }

    /// 横排模式一次拉全部类：并发请求、保序，
    /// 哪类失败就少哪行，不整页报错。
    private func loadRows() async {
        if source == "tmdb", tmdbKey.isEmpty {
            error = "先在「设置 → 订阅源与网盘」填入你的 TMDB API 密钥。"
            items = []
            rows = []
            return
        }
        let categories: [(id: String, label: String)] =
            source == "douban"
            ? DiscoverFeed.doubanCategories.map {
                (id: $0.id, label: $0.label) }
            : DiscoverFeed.tmdbRowCategories.map {
                (id: $0.id, label: $0.label) }
        let fetched = await withTaskGroup(
            of: (Int, DiscoverRow?).self
        ) { group in
            for (index, category) in categories.enumerated() {
                group.addTask {
                    let list = (try? await self.fetchCategory(
                        category.id)) ?? []
                    guard !list.isEmpty else { return (index, nil) }
                    return (index, DiscoverRow(
                        id: category.id, label: category.label,
                        items: Array(list.prefix(20))))
                }
            }
            var collected: [(Int, DiscoverRow)] = []
            for await (index, row) in group {
                if let row { collected.append((index, row)) }
            }
            return collected.sorted { $0.0 < $1.0 }.map { $0.1 }
        }
        rows = fetched
        items = fetched.first?.items ?? []
        hasMore = false
        if fetched.isEmpty {
            error = "分类海报没加载出来，点右上刷新再试。"
        }
    }

    private func fetchCategory(_ id: String) async throws
        -> [DiscoverItem] {
        if source == "douban" {
            guard let category = DiscoverFeed.doubanCategories
                .first(where: { $0.id == id }) else { return [] }
            return try await DiscoverFeed.doubanHot(
                type: category.type, tag: category.tag,
                pageLimit: 20)
        }
        return try await tmdbFetch(category: id, page: 1).items
    }

    /// 滚动接近墙底（最后几张海报出现）时自动续载。
    private func autoLoadIfNearEnd(_ index: Int) {
        if index >= sortedItems.count - 6 {
            Task { await loadMore() }
        }
    }

    private func load() async {
        loading = true
        error = nil
        heroIndex = 0
        page = 1
        hasMore = true
        defer { loading = false }
        if layout == "rows" {
            await loadRows()
            return
        }
        do {
            let (fetched, more) = try await fetchPage(1)
            items = fetched
            hasMore = more
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// 自动续载下一批：去重追加，新海报浮现呈现；
    /// 拉空/重复/失败即停，避免自动重试打转。
    private func loadMore() async {
        guard !loading, !loadingMore, hasMore, !items.isEmpty else {
            return
        }
        loadingMore = true
        defer { loadingMore = false }
        do {
            let (fetched, more) = try await fetchPage(page + 1)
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
            let fetched = try await DiscoverFeed.doubanHot(
                pageStart: (page - 1) * 30)
            return (fetched, fetched.count >= 30)
        }
        return try await tmdbTrending(page: page)
    }

    private func tmdbTrending(page: Int) async throws
        -> (items: [DiscoverItem], hasMore: Bool) {
        try await tmdbFetch(category: tmdbCategory, page: page)
    }

    private func tmdbFetch(category: String, page: Int) async throws
        -> (items: [DiscoverItem], hasMore: Bool) {
        guard !tmdbKey.isEmpty else {
            throw PlayerError.message("先在「设置 → 订阅源与网盘」填入你的 TMDB API 密钥。")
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
                poster: $0.posterPath.map { "https://image.tmdb.org/t/p/w500\($0)" },
                rating: $0.voteAverage.map { String(format: "%.1f", $0) },
                year: String(($0.releaseDate ?? $0.firstAirDate ?? "").prefix(4)),
                overview: $0.overview,
                backdrop: $0.backdropPath.map {
                    "https://image.tmdb.org/t/p/w780\($0)"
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
            // 换 m_ratio_poster（540px）仍轻量且清楚。
            let cover = $0.cover?.replacingOccurrences(
                of: "s_ratio_poster", with: "m_ratio_poster")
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
    @Environment(\.isFocused) private var focused

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            CachedPosterImage(url: URL(string: item.poster ?? "")) { image in
                image.resizable().aspectRatio(2 / 3, contentMode: .fill)
            } placeholder: {
                Theme.amberGradient
                    .aspectRatio(2 / 3, contentMode: .fill)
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
    @Environment(\.isFocused) private var focused

    private var cardSize: CGSize {
        #if os(tvOS)
        return CGSize(width: 420, height: 236)
        #elseif os(macOS)
        return CGSize(width: 300, height: 169)
        #else
        return CGSize(width: 248, height: 140)
        #endif
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            CachedPosterImage(
                url: URL(string: item.backdrop ?? item.poster ?? "")
            ) { image in
                image.resizable().scaledToFill()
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
