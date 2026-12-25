import SwiftUI

/// 竖屏播放页（用户 2026-12-24 参考图定版）：
/// 上面 16:9 视频，下面依次片名/元信息、豆瓣与 TMDB 评分、
/// 缓存/收藏/换源/助手、内容介绍、选集海报墙。
/// 视频画面里不放助手（2026-12-24 用户要求：两个都不要），
/// 只在缓存/收藏/换源那行放一个，点开底部输入框+话筒，
/// 不用自动收回。选集每集一张海报卡（TMDB 每集剧照优先，
/// 没有就用影片海报兜底）。
/// 只借结构感觉，布局与实现原创，不抄参考应用素材。

// MARK: - 纯逻辑（单测覆盖）

/// 播放方向动作（纯逻辑，单测覆盖）。
enum PlayerOrientationAction: Equatable {
    case followDevice
    case landscape
    case portrait
}

enum PortraitPlayerLogic {
    /// 窗口当前是否竖向。尺寸还没量到时先按竖向处理，
    /// 避免进页第一帧闪一下全屏；量到真实尺寸后立刻纠正。
    /// 播放方向平时跟随手机/iPad，点横屏键才请求横屏
    /// （2026-12-24 用户要求）。
    static func isWindowPortrait(width: Double,
                                 height: Double) -> Bool {
        width <= 0 || height <= 0 || height >= width
    }

    /// 点「横屏/全屏」键后的方向动作：平时跟随设备，
    /// 只有用户亲手点横屏才请求横屏（2026-12-25 真机：
    /// 点了横屏还停在竖屏全屏、上下大黑边）；退出时
    /// 回竖屏信息页的入口请求竖屏，其余放开跟随设备。
    static func fullscreenOrientationAction(
        entering: Bool, returnToPortrait: Bool)
        -> PlayerOrientationAction {
        if entering { return .landscape }
        return returnToPortrait ? .portrait : .followDevice
    }

    /// 窗口当前是否横向（尺寸未知时不算横向）。
    static func isWindowLandscape(width: Double,
                                  height: Double) -> Bool {
        width > 0 && height > 0 && width > height
    }

    /// 是否走竖屏播放页：点播且有影片信息且入口允许，
    /// 并且窗口当前真是竖向时；设备转成横向就切全屏画面，
    /// 转回竖向再回来。直播、网盘/本地文件等无选集上下文
    /// 保持全屏；点横屏键请求横屏，退出回竖屏。
    static func shouldUsePortrait(startsInPortrait: Bool,
                                  isLive: Bool,
                                  hasVodItem: Bool,
                                  windowWidth: Double = 0,
                                  windowHeight: Double = 0) -> Bool {
        startsInPortrait && !isLive && hasVodItem
            && isWindowPortrait(width: windowWidth,
                                height: windowHeight)
    }

    /// 竖屏视频框高度：正常 16:9 空间，高度只由宽度决定
    /// （宽 × 9/16），不加高、不裁切（2026-12-25 用户定版：
    /// 「16 比 9 的正常空间」）。宽银幕影片在框内上下留
    /// 黑边是影片本身比例，不拉伸不放大。
    static func videoBoxHeight(width: Double) -> Double {
        guard width > 0 else { return 240 * 9 / 16 }
        return width * 9 / 16
    }

    /// 竖屏页顶部位置：跟随 16:9 视频高度自适应——视频
    /// 越高、顶部让位按比例略增，夹在合理区间内；全屏
    /// GeometryReader 忽略安全区后量到的 safeTop 常为 0，
    /// 不能只靠它，否则视频和返回键压状态栏/灵动岛。
    /// 真实安全区更大时用真实值。手机约 44–62，
    /// iPad 约 24–32。
    static func topInset(safeTop: Double,
                         width: Double) -> Double {
        let videoHeight = videoBoxHeight(width: width)
        let adaptive = width > 600
            ? min(max(videoHeight * 0.07, 24), 32)
            : min(max(videoHeight * 0.27, 44), 62)
        return max(safeTop, adaptive)
    }

    /// 左边缘滑动返回判定：从左边缘 32pt 内起手、向右滑
    /// 过 90pt、且横向明显大于竖向才算返回，不误触下方
    /// 信息区上下滚动和视频竖滑调声音/亮度。
    static func shouldSwipeBack(startX: Double,
                                translationWidth: Double,
                                translationHeight: Double) -> Bool {
        startX <= 32 && translationWidth > 90
            && translationWidth > abs(translationHeight) * 1.5
    }

    /// 助手输入条是否该自动收回：没在打字、没在听、
    /// 输入框为空时才收，不打断用户。
    static func assistantBarShouldRetract(isFocused: Bool,
                                          isListening: Bool,
                                          input: String) -> Bool {
        !isFocused && !isListening
            && input.trimmingCharacters(
                in: .whitespacesAndNewlines).isEmpty
    }

    /// 标题归一化：去空格标点转小写，评分匹配用。
    static func normalizedTitle(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// 从豆瓣条目页 HTML 抠评分（v:average）；抠不到返回 nil，
    /// 不编造分数。
    static func doubanRating(fromHTML html: String) -> String? {
        let marker = "v:average"
        guard let markerRange = html.range(of: marker) else {
            return nil
        }
        let tail = html[markerRange.upperBound...]
        // 形如 > 8.0 </strong> 或 content="8.0"。
        var number = ""
        var seenDot = false
        for char in tail.prefix(80) {
            if char.isNumber {
                number.append(char)
            } else if char == ".", !number.isEmpty, !seenDot {
                number.append(char)
                seenDot = true
            } else if !number.isEmpty {
                break
            }
        }
        guard let value = Double(number), value > 0, value <= 10
        else { return nil }
        return String(format: "%.1f", value)
    }

    /// 评分候选挑选：片名完全一致优先，年份一致加分，
    /// 对不上宁可不要，避免把同名翻拍的分数贴错。
    static func bestRatingIndex(titles: [String],
                                years: [String?],
                                wantedTitle: String,
                                wantedYear: String?) -> Int? {
        let wanted = normalizedTitle(wantedTitle)
        guard !wanted.isEmpty else { return nil }
        var best: (index: Int, score: Int)?
        for (index, title) in titles.enumerated() {
            let name = normalizedTitle(title)
            var score = 0
            if name == wanted { score += 8 }
            else if name.contains(wanted) || wanted.contains(name) {
                score += 3
            } else { continue }
            if let wantedYear, !wantedYear.isEmpty,
               years.indices.contains(index),
               years[index] == wantedYear {
                score += 4
            }
            if best == nil || score > best!.score {
                best = (index, score)
            }
        }
        // 只有模糊包含且年份也对不上时不认，避免贴错分。
        guard let best, best.score >= 7 else { return nil }
        return best.index
    }

    /// 从集名抠集号（第12集 / EP12 / 12 / 第12话），
    /// 给每集剧照对号；抠不到返回 nil，海报卡退回影片海报。
    static func episodeNumber(fromTitle title: String) -> Int? {
        let text = title.trimmingCharacters(in: .whitespaces)
        // 纯数字集名直接认。
        if let value = Int(text), value > 0 { return value }
        let patterns = [#"第\s*(\d+)\s*[集话期]"#,
                        #"(?i)\bEP?\s*(\d+)\b"#,
                        #"^(\d+)\s*[-、.．:：]"#]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(
                pattern: pattern),
                  let match = regex.firstMatch(
                    in: text,
                    range: NSRange(text.startIndex..., in: text)),
                  match.numberOfRanges > 1,
                  let range = Range(match.range(at: 1), in: text),
                  let value = Int(text[range]), value > 0
            else { continue }
            return value
        }
        return nil
    }

    /// 换源时在新线路里找同一集：先按集名，再按位置兜底。
    static func matchingEpisode(in episodes: [Episode],
                                currentTitle: String,
                                currentIndex: Int?) -> Episode? {
        if let exact = episodes.first(where: {
            $0.title == currentTitle
        }) { return exact }
        if let currentIndex, episodes.indices.contains(currentIndex) {
            return episodes[currentIndex]
        }
        return episodes.first
    }
}

// MARK: - 评分查询（豆瓣免配置 / TMDB 用用户自己的密钥）

enum PortraitRatingLookup {
    struct Ratings: Equatable {
        var douban: String?
        var tmdb: String?
    }

    static func fetch(title: String, year: String?,
                      tmdbKey: String) async -> Ratings {
        async let douban = doubanRating(title: title, year: year)
        async let tmdb = tmdbRating(title: title, year: year,
                                    apiKey: tmdbKey)
        return await Ratings(douban: douban, tmdb: tmdb)
    }

    /// 豆瓣：先 suggest 按片名找条目，再读条目页评分。
    /// 查不到/被限流就安静返回 nil，界面不显示假分。
    static func doubanRating(title: String,
                             year: String?) async -> String? {
        let query = title.addingPercentEncoding(
            withAllowedCharacters: .urlQueryAllowed) ?? title
        let suggestURL =
            "https://movie.douban.com/j/subject_suggest?q=\(query)"
        guard let text = try? await APIClient.fetchText(
            suggestURL,
            headers: ["Referer": "https://movie.douban.com/"]),
              let data = text.data(using: .utf8) else { return nil }
        struct Subject: Decodable {
            var id: String
            var title: String
            var year: String?
        }
        guard let subjects = try? JSONDecoder().decode(
            [Subject].self, from: data),
              let index = PortraitPlayerLogic.bestRatingIndex(
                titles: subjects.map(\.title),
                years: subjects.map(\.year),
                wantedTitle: title, wantedYear: year)
        else { return nil }
        let pageURL =
            "https://movie.douban.com/subject/\(subjects[index].id)/"
        guard let html = try? await APIClient.fetchText(
            pageURL,
            headers: ["Referer": "https://movie.douban.com/"])
        else { return nil }
        return PortraitPlayerLogic.doubanRating(fromHTML: html)
    }

    /// TMDB：search/multi 按片名+年份匹配取 vote_average；
    /// 没填密钥直接跳过（设置 → 发现 里填）。
    static func tmdbRating(title: String, year: String?,
                           apiKey: String) async -> String? {
        let key = apiKey.trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty else { return nil }
        var components = URLComponents(
            string: "https://api.themoviedb.org/3/search/multi")!
        components.queryItems = [
            URLQueryItem(name: "api_key", value: key),
            URLQueryItem(name: "query", value: title),
            URLQueryItem(name: "language", value: "zh-CN"),
            URLQueryItem(name: "include_adult", value: "false"),
        ]
        guard let url = components.url,
              let (data, _) = try? await URLSession.shared.data(
                from: url) else { return nil }
        struct Response: Decodable {
            struct Result: Decodable {
                var mediaType: String?
                var title: String?
                var name: String?
                var releaseDate: String?
                var firstAirDate: String?
                var voteAverage: Double?
                var voteCount: Int?
                enum CodingKeys: String, CodingKey {
                    case title, name
                    case mediaType = "media_type"
                    case releaseDate = "release_date"
                    case firstAirDate = "first_air_date"
                    case voteAverage = "vote_average"
                    case voteCount = "vote_count"
                }
            }
            var results: [Result]
        }
        guard let decoded = try? JSONDecoder().decode(
            Response.self, from: data) else { return nil }
        let candidates = decoded.results.filter {
            ($0.mediaType == "movie" || $0.mediaType == "tv")
                && ($0.voteAverage ?? 0) > 0
                && ($0.voteCount ?? 0) > 0
        }
        let years: [String?] = candidates.map {
            let date = $0.releaseDate ?? $0.firstAirDate ?? ""
            return date.count >= 4 ? String(date.prefix(4)) : nil
        }
        guard let index = PortraitPlayerLogic.bestRatingIndex(
            titles: candidates.map { $0.title ?? $0.name ?? "" },
            years: years, wantedTitle: title, wantedYear: year),
              let value = candidates[index].voteAverage
        else { return nil }
        return String(format: "%.1f", value)
    }
}

// MARK: - 每集海报（TMDB 每集剧照）

/// 一集的海报素材：剧照 + 集名 + 时长（分钟）。
/// 源数据本身没有每集图，剧照从 TMDB 按集号对号取；
/// 没填密钥/查不到/电影就返回空，海报卡用影片海报兜底，
/// 不拿别的集的图冒充。
struct EpisodeArtwork: Equatable {
    var stillURL: String?
    var name: String?
    var runtimeMinutes: Int?
}

enum EpisodeArtworkLookup {
    /// 按集号返回剧照表。maxEpisode 是选集里最大的集号，
    /// 一季不够就顺着往后季累计（集号连排的剧常见）。
    static func fetch(title: String, year: String?,
                      apiKey: String,
                      maxEpisode: Int) async
        -> [Int: EpisodeArtwork] {
        let key = apiKey.trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty, maxEpisode > 0 else { return [:] }
        guard let showID = await tvShowID(
            title: title, year: year, apiKey: key)
        else { return [:] }
        var result: [Int: EpisodeArtwork] = [:]
        var offset = 0
        // 最多顺 6 季，防长寿剧把请求拖没完。
        for season in 1...6 {
            let episodes = await seasonEpisodes(
                showID: showID, season: season, apiKey: key)
            if episodes.isEmpty { break }
            for episode in episodes {
                let number = offset + episode.number
                result[number] = EpisodeArtwork(
                    stillURL: episode.stillPath.map {
                        "https://image.tmdb.org/t/p/original\($0)"
                    },
                    name: episode.name,
                    runtimeMinutes: episode.runtime)
            }
            offset += episodes.count
            if offset >= maxEpisode { break }
        }
        return result
    }

    private static func tvShowID(title: String, year: String?,
                                 apiKey: String) async -> Int? {
        var components = URLComponents(
            string: "https://api.themoviedb.org/3/search/tv")!
        components.queryItems = [
            URLQueryItem(name: "api_key", value: apiKey),
            URLQueryItem(name: "query", value: title),
            URLQueryItem(name: "language", value: "zh-CN"),
            URLQueryItem(name: "include_adult", value: "false"),
        ]
        guard let url = components.url,
              let (data, _) = try? await URLSession.shared.data(
                from: url) else { return nil }
        struct Response: Decodable {
            struct Result: Decodable {
                var id: Int
                var name: String?
                var firstAirDate: String?
                enum CodingKeys: String, CodingKey {
                    case id, name
                    case firstAirDate = "first_air_date"
                }
            }
            var results: [Result]
        }
        guard let decoded = try? JSONDecoder().decode(
            Response.self, from: data) else { return nil }
        let years: [String?] = decoded.results.map {
            let date = $0.firstAirDate ?? ""
            return date.count >= 4 ? String(date.prefix(4)) : nil
        }
        guard let index = PortraitPlayerLogic.bestRatingIndex(
            titles: decoded.results.map { $0.name ?? "" },
            years: years, wantedTitle: title, wantedYear: year)
        else { return nil }
        return decoded.results[index].id
    }

    private struct SeasonEpisode {
        var number: Int
        var name: String?
        var stillPath: String?
        var runtime: Int?
    }

    private static func seasonEpisodes(showID: Int, season: Int,
                                       apiKey: String) async
        -> [SeasonEpisode] {
        var components = URLComponents(
            string: "https://api.themoviedb.org/3/tv/\(showID)"
                + "/season/\(season)")!
        components.queryItems = [
            URLQueryItem(name: "api_key", value: apiKey),
            URLQueryItem(name: "language", value: "zh-CN"),
        ]
        guard let url = components.url,
              let (data, _) = try? await URLSession.shared.data(
                from: url) else { return [] }
        struct Response: Decodable {
            struct Episode: Decodable {
                var episodeNumber: Int
                var name: String?
                var stillPath: String?
                var runtime: Int?
                enum CodingKeys: String, CodingKey {
                    case name, runtime
                    case episodeNumber = "episode_number"
                    case stillPath = "still_path"
                }
            }
            var episodes: [Episode]
        }
        guard let decoded = try? JSONDecoder().decode(
            Response.self, from: data) else { return [] }
        return decoded.episodes.map {
            SeasonEpisode(number: $0.episodeNumber, name: $0.name,
                          stillPath: $0.stillPath,
                          runtime: $0.runtime)
        }
    }
}

/// 选集海报卡：16:9 剧照（没有就影片海报）+ 集名 +
/// 播放中/看过标记。竖屏选集墙与横屏上滑面板共用，
/// onDark 时文字走白色（横屏透明面板上）。
struct EpisodePosterCard: View {
    let episode: Episode
    let artwork: EpisodeArtwork?
    let fallbackPoster: String?
    let isCurrent: Bool
    let watched: Bool
    var onDark: Bool = false
    var width: CGFloat? = nil

    private var imageURL: URL? {
        (artwork?.stillURL ?? fallbackPoster)
            .flatMap(URL.init(string:))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottomLeading) {
                Color.primary.opacity(onDark ? 0.14 : 0.08)
                CachedPosterImage(
                    url: imageURL,
                    maxPixel: PosterImageLoader.wallMaxPixel) {
                    image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Image(systemName: "play.rectangle.fill")
                        .font(.title2)
                        .foregroundStyle(.white.opacity(0.55))
                        .frame(maxWidth: .infinity,
                               maxHeight: .infinity)
                }
                // 底部压一层渐变，集名/时长在亮图上也读得出。
                LinearGradient(
                    colors: [.clear, .black.opacity(0.55)],
                    startPoint: .center, endPoint: .bottom)
                HStack(spacing: 6) {
                    if isCurrent {
                        Text("播放中")
                            .font(.caption2.weight(.black))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.blue, in: Capsule())
                    } else if watched {
                        Text("看过")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(.black.opacity(0.55),
                                        in: Capsule())
                    }
                    Spacer(minLength: 0)
                    if let runtime = artwork?.runtimeMinutes,
                       runtime > 0 {
                        Text("\(runtime) 分钟")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.6),
                                    radius: 3)
                    }
                }
                .padding(7)
                // 中间三角播放键：透明水滴圆 + 白三角，
                // 一眼知道点海报就是播这一集，不挡画面。
                Image(systemName: "play.fill")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .offset(x: 1.5)
                    .frame(width: 38, height: 38)
                    .background(
                        (isCurrent ? Color.blue.opacity(0.75)
                                   : Color.black.opacity(0.32)),
                        in: Circle())
                    .overlay(Circle().strokeBorder(
                        Color.white.opacity(0.55), lineWidth: 1))
                    .shadow(color: .black.opacity(0.45), radius: 5)
                    .frame(maxWidth: .infinity,
                           maxHeight: .infinity,
                           alignment: .center)
                if isCurrent {
                    Image(systemName: "checkmark")
                        .font(.caption2.weight(.black))
                        .foregroundStyle(.white)
                        .frame(width: 20, height: 20)
                        .background(Color.blue, in: Circle())
                        .overlay(Circle().strokeBorder(
                            Color.white, lineWidth: 1.5))
                        .frame(maxWidth: .infinity,
                               maxHeight: .infinity,
                               alignment: .topTrailing)
                        .padding(6)
                }
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 12,
                                        style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12,
                                 style: .continuous)
                    .strokeBorder(
                        isCurrent ? Color.blue
                            : Color.primary.opacity(
                                onDark ? 0.18 : 0.08),
                        lineWidth: isCurrent ? 2.5 : 1))
            Text(episodeTitleLine)
                .font(.subheadline.weight(
                    isCurrent ? .bold : .medium))
                .foregroundStyle(
                    isCurrent ? (onDark ? Color.white : Theme.amber)
                        : (onDark ? Color.white : Color.primary))
                .lineLimit(1)
            if let name = artwork?.name, !name.isEmpty,
               name != episode.title {
                Text(name)
                    .font(.caption)
                    .foregroundStyle(
                        onDark ? Color.white.opacity(0.75)
                            : Color.secondary)
                    .lineLimit(1)
            }
        }
        .frame(width: width)
        .contentShape(Rectangle())
    }

    private var episodeTitleLine: String {
        if let number = PortraitPlayerLogic.episodeNumber(
            fromTitle: episode.title) {
            return "第\(number)集"
        }
        return episode.title
    }
}

// MARK: - 视频下方信息区

/// 竖屏页视频下方：片名、评分、缓存/收藏/换源/助手、简介、
/// 选集海报墙。助手只在这行出现一个，视频画面里不放。
/// 选集点按经 onSelectEpisode 交回 ResolvePlayView 解析播放，
/// 当前集高亮；换源可切线路，也可去搜其他片源的同名片。
struct PortraitPlayerInfo: View {
    let item: VodItem
    let currentEpisode: Episode?
    let isFavorite: Bool
    var assistantName: String = "Muse"
    var assistantMood: String? = nil
    var assistantBarOpen: Bool = false
    var onSelectEpisode: ((Episode) -> Void)?
    var onDownload: () -> Void
    var onToggleFavorite: () -> Void
    var onAssistant: () -> Void = {}

    @EnvironmentObject private var store: Store
    @AppStorage("tmdbKey") private var tmdbKey = ""
    @State private var ratings: PortraitRatingLookup.Ratings?
    @State private var ratingsLoaded = false
    @State private var introExpanded = false
    @State private var reversed = false
    @State private var selectedSource: String?
    @State private var showSourceSheet = false
    /// 换源弹窗导航路径：搜索页返回直接清路径回换源页。
    @State private var sourceNavPath: [SourceSearchContext] = []
    @State private var episodeArtwork: [Int: EpisodeArtwork] = [:]

    private var groups: [(source: String, episodes: [Episode])] {
        item.episodeGroups
    }

    private var activeGroup:
        (source: String, episodes: [Episode])? {
        if let selectedSource,
           let group = groups.first(where: {
               $0.source == selectedSource
           }) { return group }
        if let currentEpisode,
           let group = groups.first(where: {
               $0.source == currentEpisode.sourceName
           }) { return group }
        return groups.first
    }

    private var currentIndex: Int? {
        guard let group = activeGroup, let currentEpisode
        else { return nil }
        return group.episodes.firstIndex {
            $0.title == currentEpisode.title
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            titleBlock
            ratingRow
            actionRow
            introBlock
            episodeBlock
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 28)
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: item.id) {
            ratingsLoaded = false
            ratings = await PortraitRatingLookup.fetch(
                title: item.title, year: item.year,
                tmdbKey: tmdbKey)
            ratingsLoaded = true
        }
        .task(id: item.id) {
            // 每集剧照：按选集最大集号去 TMDB 对号取，
            // 取不到海报卡自动用影片海报，不挡选集。
            let maxEpisode = groups.flatMap(\.episodes)
                .compactMap {
                    PortraitPlayerLogic.episodeNumber(
                        fromTitle: $0.title)
                }.max() ?? 0
            episodeArtwork = await EpisodeArtworkLookup.fetch(
                title: item.title, year: item.year,
                apiKey: tmdbKey, maxEpisode: maxEpisode)
        }
        .sheet(isPresented: $showSourceSheet) {
            sourceSheet
        }
    }

    // MARK: 片名与元信息

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(item.title)
                .font(.title.weight(.black))
                .lineLimit(2)
            if !item.metaLine.isEmpty {
                Text(item.metaLine)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if let episode = currentEpisode {
                Text("正在播放 · \(episode.title)"
                     + (episode.sourceName.isEmpty
                        ? "" : " · \(episode.sourceName)"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.amber)
                    .lineLimit(1)
            }
        }
    }

    // MARK: 豆瓣 / TMDB 评分

    @ViewBuilder
    private var ratingRow: some View {
        let douban = ratings?.douban
        let tmdb = ratings?.tmdb
        let sourceScore = (item.score?.isEmpty == false
                           && item.score != "0.0") ? item.score : nil
        if douban != nil || tmdb != nil || sourceScore != nil
            || !ratingsLoaded {
            HStack(spacing: 8) {
                if let douban {
                    ratingChip(label: "豆瓣", value: douban,
                               color: Color(red: 0.13, green: 0.62,
                                            blue: 0.32))
                } else if !ratingsLoaded {
                    ratingChip(label: "豆瓣", value: "…",
                               color: .secondary)
                }
                if let tmdb {
                    ratingChip(label: "TMDB", value: tmdb,
                               color: Color(red: 0.05, green: 0.55,
                                            blue: 0.75))
                } else if !ratingsLoaded,
                          !tmdbKey.trimmingCharacters(
                            in: .whitespaces).isEmpty {
                    ratingChip(label: "TMDB", value: "…",
                               color: .secondary)
                }
                if douban == nil, tmdb == nil, ratingsLoaded,
                   let sourceScore {
                    ratingChip(label: "源评分", value: sourceScore,
                               color: .secondary)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func ratingChip(label: String, value: String,
                            color: Color) -> some View {
        HStack(spacing: 5) {
            Text(label)
                .font(.caption.weight(.black))
                .foregroundStyle(.white)
                .padding(.horizontal, 6).padding(.vertical, 3)
                .background(color, in: RoundedRectangle(
                    cornerRadius: 5, style: .continuous))
            Text(value)
                .font(.headline.weight(.bold).monospacedDigit())
            Image(systemName: "star.fill")
                .font(.caption)
                .foregroundStyle(.yellow)
        }
        .accessibilityLabel("\(label)评分 \(value)")
    }

    // MARK: 缓存 / 收藏 / 换源 / 助手

    private var actionRow: some View {
        HStack(spacing: 28) {
            actionButton(title: "缓存",
                         icon: "arrow.down.circle") {
                onDownload()
            }
            actionButton(title: isFavorite ? "已收藏" : "收藏",
                         icon: isFavorite ? "heart.fill" : "heart",
                         active: isFavorite) {
                onToggleFavorite()
            }
            actionButton(title: "换源",
                         icon: "magnifyingglass") {
                showSourceSheet = true
            }
            assistantActionButton
            Spacer(minLength: 0)
        }
    }

    /// 助手只放这一个：和缓存/收藏/换源同一行、同一尺寸，
    /// 点开底部输入框+话筒；视频画面里不再有他。
    private var assistantActionButton: some View {
        Button {
            onAssistant()
        } label: {
            VStack(spacing: 7) {
                AvatarVideoView(fixedMood: assistantMood)
                    .frame(width: 58, height: 58)
                    .clipShape(Circle())
                    .overlay(Circle().strokeBorder(
                        assistantBarOpen
                            ? Theme.amber
                            : Color.primary.opacity(0.10),
                        lineWidth: assistantBarOpen ? 2 : 1))
                Text(assistantName)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.droplet)
        .accessibilityLabel(assistantBarOpen
                            ? "收起助手输入框"
                            : "叫\(assistantName)，打开输入框")
    }

    private func actionButton(title: String, icon: String,
                              active: Bool = false,
                              action: @escaping () -> Void)
        -> some View {
        Button(action: action) {
            VStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(active ? Theme.amber : .primary)
                    .frame(width: 58, height: 58)
                    .liquidGlassCircle(strong: true)
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.droplet)
        .accessibilityLabel(title)
    }

    // MARK: 内容介绍

    @ViewBuilder
    private var introBlock: some View {
        let content = item.content?.strippedHTML ?? ""
        VStack(alignment: .leading, spacing: 8) {
            if let director = item.director, !director.isEmpty {
                Text("导演：\(director)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if let actor = item.actor, !actor.isEmpty {
                Text("主演：\(actor)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            if !content.isEmpty {
                Text(content)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .lineSpacing(4)
                    .lineLimit(introExpanded ? nil : 4)
                Button(introExpanded ? "收起" : "更多") {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        introExpanded.toggle()
                    }
                }
                .font(.body.weight(.semibold))
                .buttonStyle(.droplet)
            }
        }
    }

    // MARK: 选集

    @ViewBuilder
    private var episodeBlock: some View {
        if let group = activeGroup {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Text("选集")
                        .font(.title3.weight(.black))
                    Text("\(group.episodes.count)")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                    Button {
                        reversed.toggle()
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.subheadline.weight(.bold))
                            .frame(width: 34, height: 34)
                            .liquidGlassCircle(strong: true)
                    }
                    .buttonStyle(.droplet)
                    .accessibilityLabel(reversed ? "正序" : "倒序")
                    Spacer(minLength: 0)
                    if groups.count > 1 {
                        Menu {
                            ForEach(groups, id: \.source) { candidate in
                                Button {
                                    selectedSource = candidate.source
                                } label: {
                                    if candidate.source == group.source {
                                        Label(candidate.source,
                                              systemImage: "checkmark")
                                    } else {
                                        Text(candidate.source)
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(group.source)
                                    .lineLimit(1)
                                Image(systemName: "chevron.down")
                                    .font(.caption.bold())
                            }
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                            .liquidGlassCapsule(strong: true)
                        }
                        .accessibilityLabel("选择线路")
                    } else {
                        Text(group.source)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                // 选集海报墙：每集一张 16:9 海报卡，两列排开。
                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 12),
                              GridItem(.flexible(), spacing: 12)],
                    spacing: 16) {
                    ForEach(reversed
                            ? Array(group.episodes.reversed())
                            : group.episodes) { episode in
                        episodeCell(episode)
                    }
                }
            }
        } else {
            Text("这个来源没有返回选集。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private func episodeCell(_ episode: Episode) -> some View {
        let isCurrent = currentEpisode.map {
            $0.title == episode.title
                && ($0.sourceName.isEmpty
                    || $0.sourceName == episode.sourceName)
        } ?? false
        let watched = store.savedPosition(
            itemTitle: item.title, episode: episode) > 5
        let artwork = PortraitPlayerLogic.episodeNumber(
            fromTitle: episode.title).flatMap { episodeArtwork[$0] }
        return Button {
            onSelectEpisode?(episode)
        } label: {
            EpisodePosterCard(
                episode: episode, artwork: artwork,
                fallbackPoster: item.pic,
                isCurrent: isCurrent, watched: watched)
        }
        .buttonStyle(.droplet)
        .disabled(onSelectEpisode == nil)
        .accessibilityLabel(episode.title
                            + (isCurrent ? "，播放中" : ""))
    }

    // MARK: 换源

    private var sourceSheet: some View {
        NavigationStack(path: $sourceNavPath) {
            List {
                if groups.count > 1 {
                    Section("换线路（同一片源）") {
                        ForEach(groups, id: \.source) { group in
                            Button {
                                switchTo(group: group)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading,
                                           spacing: 2) {
                                        Text(group.source)
                                            .foregroundStyle(.primary)
                                        Text("\(group.episodes.count) 集")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if group.source
                                        == activeGroup?.source {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(Theme.amber)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                        }
                    }
                }
                Section("换片源") {
                    NavigationLink(value: SourceSearchContext(
                        title: item.title, poster: item.pic,
                        year: item.year)) {
                        Label("在其他片源里精确找《\(item.title)》",
                              systemImage: "magnifyingglass")
                    }
                }
            }
            .navigationDestination(
                for: SourceSearchContext.self) { context in
                SearchView(initialKeyword: context.title,
                           onBack: { sourceNavPath.removeAll() },
                           context: context)
            }
            .navigationTitle("换源")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { showSourceSheet = false }
                }
            }
        }
        .blurredMenuBackground()
        #if os(iOS)
        .presentationDetents([.medium, .large])
        #endif
    }

    private func switchTo(
        group: (source: String, episodes: [Episode])) {
        selectedSource = group.source
        showSourceSheet = false
        guard let currentEpisode,
              group.source != currentEpisode.sourceName,
              let target = PortraitPlayerLogic.matchingEpisode(
                in: group.episodes,
                currentTitle: currentEpisode.title,
                currentIndex: currentIndex)
        else { return }
        onSelectEpisode?(target)
    }
}
