import SwiftUI

/// 发现页: Douban hot lists + TMDB trending (user's own TMDB API key).
struct DiscoverItem: Identifiable {
    var id: String
    var title: String
    var poster: String?
    var rating: String?
    var year: String?
    var overview: String?
}

struct DiscoverView: View {
    @EnvironmentObject private var store: Store
    @AppStorage("tmdbKey") private var tmdbKey = ""
    /// TMDB 分类（全部/电影/剧集/各题材），记住上次选的。
    @AppStorage("tmdbCategory") private var tmdbCategory = "all"
    @State private var source = "douban"
    @State private var items: [DiscoverItem] = []
    @State private var loading = false
    @State private var error: String?
    @AppStorage("discoverLayout") private var layout = "grid3"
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
                      if layout == "list" {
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
            .task {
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
            .task(id: source + "|" + tmdbCategory) { await load() }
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
                            ForEach([("grid2", "大海报"),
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
        guard !tmdbKey.isEmpty else {
            throw PlayerError.message("先在「设置 → 订阅源与网盘」填入你的 TMDB API 密钥。")
        }
        let url = DiscoverFeed.tmdbURL(category: tmdbCategory,
                                       key: tmdbKey, page: page)
        let data = try await APIClient.fetchData(url)
        struct Response: Decodable {
            struct Result: Decodable {
                var id: Int
                var title: String?
                var name: String?
                var posterPath: String?
                var voteAverage: Double?
                var releaseDate: String?
                var firstAirDate: String?
                var overview: String?
                var mediaType: String?
                enum CodingKeys: String, CodingKey {
                    case id, title, name, overview
                    case mediaType = "media_type"
                    case posterPath = "poster_path"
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
                overview: $0.overview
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

    static func doubanHot(pageStart: Int = 0, pageLimit: Int = 30)
        async throws -> [DiscoverItem] {
        let url = "https://movie.douban.com/j/search_subjects?type=movie&tag=%E7%83%AD%E9%97%A8&sort=recommend&page_limit=\(pageLimit)&page_start=\(pageStart)"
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
