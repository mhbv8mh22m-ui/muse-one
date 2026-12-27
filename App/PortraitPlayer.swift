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

    /// 点海报进手动选源（2026-12-27 用户定版改手动）：
    /// iPhone/iPad 不分横竖一律先露同名源列表，
    /// 点哪个源播哪个，不自动解析；尺寸未量到不猜。
    static func shouldDirectPortraitPlay(
        isPad: Bool, windowWidth: Double,
        windowHeight: Double) -> Bool {
        windowWidth > 0 && windowHeight > 0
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

    /// 选集大卡标题：有每集名显示集名（参考图卡下
    /// 是集名不是集号），没有就显示源里的集名，
    /// 不编造剧情标题。
    static func episodeCardTitle(artworkName: String?,
                                 episodeTitle: String) -> String {
        let name = (artworkName ?? "")
            .trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? episodeTitle : name
    }

    /// 横屏全屏能不能回竖屏信息页：点播且有影片信息
    /// 就能回（历史/继续观看直接全屏进来也一样，
    /// 2026-12-25 用户要求「返回还要回到这个画面」）；
    /// 直播、网盘/本地文件没有信息页，不给回竖屏键。
    static func canReturnToPortraitInfo(isLive: Bool,
                                        hasVodItem: Bool) -> Bool {
        !isLive && hasVodItem
    }

    /// 自动横屏/竖屏：手机转横自动全屏、转回竖自动回
    /// 信息页（2026-12-25 用户要求），不用点键；
    /// 已经是目标布局就不动，避免反复重建画面。
    /// 亲手点「回竖屏」后、窗口还没转过来时
    /// （returnToPortraitPending），窗口仍是横向也不许
    /// 自动切回全屏跟用户打架，等转到竖向落信息页。
    /// 返回 true=切全屏，false=回竖屏信息，nil=不动。
    static func autoLayoutFullscreen(
        windowLandscape: Bool, isFullscreen: Bool,
        returnToPortraitPending: Bool = false) -> Bool? {
        if returnToPortraitPending {
            return windowLandscape ? nil : false
        }
        if windowLandscape, !isFullscreen { return true }
        if !windowLandscape, isFullscreen { return false }
        return nil
    }

    /// 点「回竖屏」后等窗口转过来的宽限（秒）：系统
    /// 转屏请求可能被拒（iPad 多任务/方向锁定），
    /// 错误旧版被吞掉、界面纹丝不动像键坏了
    /// （2026-12-26 真机「回竖屏不转」）。宽限内没
    /// 转过来就直接在当前窗口落竖屏信息页兜底，
    /// 点了必须有反应；真转过来后照常落页。
    static let returnPortraitGraceSeconds: Double = 1.1

    static func shouldForcePortraitLayout(
        returnToPortraitPending: Bool,
        windowLandscape: Bool,
        elapsedSeconds: Double) -> Bool {
        returnToPortraitPending && windowLandscape
            && elapsedSeconds >= returnPortraitGraceSeconds
    }

    /// 竖屏信息页视频框高度上限：横向窗口兜底落页时
    /// 宽×9/16 会超过屏高、把信息区挤没；封到窗口
    /// 高的 52%，下方介绍选集照常露。竖向窗口不受影响。
    static func portraitVideoBoxHeight(
        windowWidth: Double, windowHeight: Double) -> Double {
        let natural = videoBoxHeight(width: windowWidth)
        guard windowHeight > 0 else { return natural }
        return min(natural, windowHeight * 0.52)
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
                        "https://image.tmdb.org/t/p/w780\($0)"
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
    var watchState: EpisodeWatchState = .unwatched
    var onDark: Bool = false
    var width: CGFloat? = nil

    private var imageURL: URL? {
        (artwork?.stillURL ?? fallbackPoster)
            .flatMap(URL.init(string:))
    }

    private var watchStateBadgeColor: Color {
        switch watchState {
        case .finished: return Color.green.opacity(0.85)
        case .inProgress: return Color.orange.opacity(0.9)
        case .unwatched: return Color.black.opacity(0.55)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottomLeading) {
                Color.primary.opacity(onDark ? 0.14 : 0.08)
                CachedPosterImage(
                    url: imageURL,
                    maxPixel: PosterImageLoader.episodeMaxPixel) {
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
                    } else {
                        Text(watchState.label)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(watchStateBadgeColor,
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

/// 竖屏页视频下方（2026-12-25 用户参考图定版）：
/// 深海底上依次片名、年份/类型、豆瓣与 TMDB 评分、
/// 缓存/收藏/换源/助手圆键、匹配豆瓣条目、内容介绍、
/// 选集横排大卡（剧照+时长+集名，当前集绿色描边）。
/// 只借结构感觉，布局与实现原创，不抄参考应用素材；
/// 没有的数据（IMDb 等）不编造，只显示查到的评分。
/// 助手只在这行出现一个，视频画面里不放。
/// 选集点按经 onSelectEpisode 交回 ResolvePlayView 解析播放，
/// 当前集高亮；换源可切线路，也可去搜其他片源的同名片。
struct PortraitPlayerInfo: View {
    let item: VodItem
    let currentEpisode: Episode?
    let isFavorite: Bool
    var assistantName: String = "Muse"
    var assistantMood: String? = nil
    var assistantBarOpen: Bool = false
    /// 起播优先：还没出画面时评分/剧照先不拉，
    /// 不跟视频抢慢网带宽；出画或等够几秒再补。
    var secondaryLoadsDeferred: Bool = false
    var onSelectEpisode: ((Episode) -> Void)?
    /// 换片源选中：交回父级原地换源（播放页原地换地址、
    /// 详情页原地换条目再推播放），不在换源弹窗里再推
    /// 一个播放页叠在后面那页上（真机双界面）。
    var onSwitchSourceItem: ((VodItem, Episode?) -> Void)?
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
    @State private var showAllEpisodes = false
    // 换源单层交互：点「换源」立刻自动查找，查找中只在
    // 当前界面露小牌；结果一到才弹单层底部面板，选完/
    // 没结果自动收起，不再弹窗里推搜索页多层覆盖。
    @State private var searchingSources = false
    @State private var sourceResults: [VodItem] = []
    @State private var sourceElapsed: [String: Double] = [:]
    @State private var showSourcePanel = false
    @State private var sourceTip: String?
    @State private var sourceSearchTask: Task<Void, Never>?
    @State private var episodeArtwork: [Int: EpisodeArtwork] = [:]

    /// 深海底与当前集绿：竖屏信息区固定深色，
    /// 和参考图一样上面视频、下面整片深海色，
    /// 不随浅色模式变白（视频下方看剧照更清楚）。
    private var deepTop: Color {
        Color(red: 0.05, green: 0.20, blue: 0.23)
    }
    private var deepBottom: Color {
        Color(red: 0.03, green: 0.13, blue: 0.15)
    }
    private var mint: Color {
        Color(red: 0.36, green: 0.95, blue: 0.70)
    }
    private var dimText: Color { Color.white.opacity(0.62) }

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
        return item.defaultEpisodeGroup
    }

    private var currentIndex: Int? {
        guard let group = activeGroup, let currentEpisode
        else { return nil }
        return group.episodes.firstIndex {
            $0.title == currentEpisode.title
        }
    }

    private func isCurrent(_ episode: Episode) -> Bool {
        currentEpisode.map {
            $0.title == episode.title
                && ($0.sourceName.isEmpty
                    || $0.sourceName == episode.sourceName)
        } ?? false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            titleBlock
            ratingRow
            actionRow
            sourceSearchBanner
            matchRow
            introBlock
            episodeBlock
        }
        .padding(.horizontal, 18)
        .padding(.top, 18)
        .padding(.bottom, 32)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(colors: [deepTop, deepBottom],
                           startPoint: .top, endPoint: .bottom))
        .foregroundStyle(.white)
        .task(id: "\(item.id)-ratings-\(secondaryLoadsDeferred)") {
            guard !secondaryLoadsDeferred else { return }
            await loadRatings()
        }
        .task(id: "\(item.id)-art-\(secondaryLoadsDeferred)") {
            guard !secondaryLoadsDeferred else { return }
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
        .sheet(isPresented: $showSourcePanel,
               onDismiss: {
                   // 下滑/点面板外手动收起：查找一并停，
                   // 回到原界面无残留遮罩。选源收起也走
                   // 这里停查找，不影响已交回的换源。
                   if searchingSources {
                       sourceSearchTask?.cancel()
                       searchingSources = false
                   }
               }) {
            sourcePanel
        }
        .sheet(isPresented: $showAllEpisodes) {
            allEpisodesSheet
        }
    }

    private func loadRatings() async {
        ratingsLoaded = false
        ratings = await PortraitRatingLookup.fetch(
            title: item.title, year: item.year,
            tmdbKey: tmdbKey)
        ratingsLoaded = true
    }

    // MARK: 片名与元信息

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(item.displayTitle)
                .font(.system(size: 28, weight: .black))
                .foregroundStyle(.white)
                .lineLimit(2)
            if !item.metaLine.isEmpty {
                Text(item.metaLine)
                    .font(.subheadline)
                    .foregroundStyle(dimText)
                    .lineLimit(1)
            }
        }
    }

    // MARK: 豆瓣 / TMDB 评分（紧凑一排，只显示查到的）

    @ViewBuilder
    private var ratingRow: some View {
        let douban = ratings?.douban
        let tmdb = ratings?.tmdb
        let sourceScore = (item.score?.isEmpty == false
                           && item.score != "0.0") ? item.score : nil
        if douban != nil || tmdb != nil || sourceScore != nil
            || !ratingsLoaded {
            HStack(spacing: 16) {
                if let douban {
                    ratingChip(label: "豆", value: douban,
                               color: Color(red: 0.13, green: 0.62,
                                            blue: 0.32))
                } else if !ratingsLoaded {
                    ratingChip(label: "豆", value: "…",
                               color: .gray)
                }
                if let tmdb {
                    ratingChip(label: "TMDB", value: tmdb,
                               color: Color(red: 0.05, green: 0.55,
                                            blue: 0.75))
                } else if !ratingsLoaded,
                          !tmdbKey.trimmingCharacters(
                            in: .whitespaces).isEmpty {
                    ratingChip(label: "TMDB", value: "…",
                               color: .gray)
                }
                if douban == nil, tmdb == nil, ratingsLoaded,
                   let sourceScore {
                    ratingChip(label: "源", value: sourceScore,
                               color: .gray)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func ratingChip(label: String, value: String,
                            color: Color) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.caption2.weight(.black))
                .foregroundStyle(.white)
                .padding(.horizontal, 5).padding(.vertical, 2)
                .background(color, in: RoundedRectangle(
                    cornerRadius: 4, style: .continuous))
            Text(value)
                .font(.headline.weight(.bold).monospacedDigit())
                .foregroundStyle(.white)
        }
        .accessibilityLabel("\(label)评分 \(value)")
    }

    // MARK: 缓存 / 收藏 / 换源 / 助手

    private var actionRow: some View {
        HStack(spacing: 30) {
            actionButton(title: "缓存",
                         icon: "arrow.down") {
                onDownload()
            }
            actionButton(title: isFavorite ? "已收藏" : "收藏",
                         icon: isFavorite ? "heart.fill" : "heart",
                         active: isFavorite) {
                onToggleFavorite()
            }
            actionButton(title: searchingSources
                             ? "找源中" : "换源",
                         icon: "magnifyingglass",
                         active: searchingSources) {
                startSourceSearch()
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
                            ? mint
                            : Color.white.opacity(0.14),
                        lineWidth: assistantBarOpen ? 2 : 1))
                Text(assistantName)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(dimText)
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
                    .font(.system(size: 23, weight: .semibold))
                    .foregroundStyle(active ? mint : .white)
                    .frame(width: 58, height: 58)
                    .background(Color.black.opacity(0.42),
                                in: Circle())
                    .overlay(Circle().strokeBorder(
                        Color.white.opacity(0.10), lineWidth: 1))
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(dimText)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.droplet)
        .accessibilityLabel(title)
    }

    // MARK: 匹配豆瓣条目

    /// 点了重新按片名+年份匹配豆瓣条目并刷新评分；
    /// 已匹配上时右边打勾，不假装匹配。
    private var matchRow: some View {
        Button {
            Task { await loadRatings() }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "link")
                    .font(.headline.weight(.bold))
                Text("匹配豆瓣条目")
                    .font(.title3.weight(.semibold))
                if ratings?.douban != nil {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.subheadline)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(mint)
            .contentShape(Rectangle())
        }
        .buttonStyle(.droplet)
        .accessibilityLabel("匹配豆瓣条目，刷新评分")
    }

    // MARK: 内容介绍

    @ViewBuilder
    private var introBlock: some View {
        let content = item.content?.strippedHTML ?? ""
        VStack(alignment: .leading, spacing: 8) {
            if let director = item.director, !director.isEmpty {
                Text("导演：\(director.strippedHTML)")
                    .font(.subheadline)
                    .foregroundStyle(dimText)
            }
            if let actor = item.actor, !actor.isEmpty {
                Text("主演：\(actor.strippedHTML)")
                    .font(.subheadline)
                    .foregroundStyle(dimText)
                    .lineLimit(2)
            }
            if !content.isEmpty {
                Text(content)
                    .font(.body)
                    .foregroundStyle(Color.white.opacity(0.78))
                    .lineSpacing(5)
                    .lineLimit(introExpanded ? nil : 3)
                Button(introExpanded ? "收起" : "更多") {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        introExpanded.toggle()
                    }
                }
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .buttonStyle(.droplet)
            }
        }
    }

    // MARK: 选集（横排大卡）

    @ViewBuilder
    private var episodeBlock: some View {
        if let group = activeGroup {
            VStack(alignment: .leading, spacing: 14) {
                episodeHeader(group: group)
                episodeRow(group: group)
            }
        } else {
            Text("这个来源没有返回选集。")
                .font(.subheadline)
                .foregroundStyle(dimText)
        }
    }

    private func episodeHeader(
        group: (source: String, episodes: [Episode]))
        -> some View {
        HStack(spacing: 10) {
            Text("选集")
                .font(.title3.weight(.black))
                .foregroundStyle(.white)
            Text("\(group.episodes.count)")
                .font(.headline)
                .foregroundStyle(dimText)
            Button {
                reversed.toggle()
            } label: {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(Color.black.opacity(0.42),
                                in: Circle())
                    .overlay(Circle().strokeBorder(
                        Color.white.opacity(0.10), lineWidth: 1))
            }
            .buttonStyle(.droplet)
            .accessibilityLabel(reversed ? "正序" : "倒序")
            Spacer(minLength: 0)
            Text(group.source)
                .font(.subheadline)
                .foregroundStyle(dimText)
                .lineLimit(1)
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
                    capsuleLabel("选线", chevron: "chevron.down")
                }
                .accessibilityLabel("选择线路")
            }
            Button {
                showAllEpisodes = true
            } label: {
                capsuleLabel("全部", chevron: "chevron.right")
            }
            .buttonStyle(.droplet)
            .accessibilityLabel("全部选集")
        }
    }

    private func capsuleLabel(_ title: String,
                              chevron: String) -> some View {
        HStack(spacing: 4) {
            Text(title)
            Image(systemName: chevron)
                .font(.caption.bold())
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Color.black.opacity(0.42), in: Capsule())
        .overlay(Capsule().strokeBorder(
            Color.white.opacity(0.10), lineWidth: 1))
    }

    /// 选集横排：大卡左右滑，当前集自动滚到可见处；
    /// 每张剧照+时长+集名，和参考图一样一排露两张多。
    private func episodeRow(
        group: (source: String, episodes: [Episode]))
        -> some View {
        let episodes = reversed
            ? Array(group.episodes.reversed()) : group.episodes
        return ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(episodes) { episode in
                        episodeCell(episode)
                            .id(episode.id)
                    }
                }
                .padding(.vertical, 2)
            }
            .onAppear {
                if let current = episodes.first(
                    where: { isCurrent($0) }) {
                    proxy.scrollTo(current.id, anchor: .leading)
                }
            }
        }
        // 横排贴到屏幕右沿，右边露半张提示能滑。
        .padding(.trailing, -18)
    }

    private func episodeCell(_ episode: Episode) -> some View {
        let current = isCurrent(episode)
        let watchState = store.episodeWatchState(
            itemTitle: item.title, episode: episode)
        let artwork = PortraitPlayerLogic.episodeNumber(
            fromTitle: episode.title).flatMap { episodeArtwork[$0] }
        return Button {
            onSelectEpisode?(episode)
        } label: {
            PortraitEpisodeCard(
                episode: episode, artwork: artwork,
                fallbackPoster: item.pic,
                isCurrent: current, watchState: watchState)
        }
        // 选集卡不用水滴涟漪：点下去冒个偏圆圈
        // 像出错，播放键自己动就够了。
        .buttonStyle(.plain)
        .disabled(onSelectEpisode == nil)
        .accessibilityLabel(episode.title
                            + (current ? "，播放中"
                               : "，" + watchState.label))
    }

    /// 「全部」：整屏选集墙，点哪集播哪集并收起。
    private var allEpisodesSheet: some View {
        NavigationStack {
            ScrollView {
                if let group = activeGroup {
                    LazyVGrid(
                        columns: [GridItem(.flexible(), spacing: 12),
                                  GridItem(.flexible(), spacing: 12)],
                        spacing: 16) {
                        ForEach(reversed
                                ? Array(group.episodes.reversed())
                                : group.episodes) { episode in
                            Button {
                                showAllEpisodes = false
                                onSelectEpisode?(episode)
                            } label: {
                                EpisodePosterCard(
                                    episode: episode,
                                    artwork: PortraitPlayerLogic
                                        .episodeNumber(
                                            fromTitle: episode.title)
                                        .flatMap {
                                            episodeArtwork[$0]
                                        },
                                    fallbackPoster: item.pic,
                                    isCurrent: isCurrent(episode),
                                    watchState: store
                                        .episodeWatchState(
                                            itemTitle: item.title,
                                            episode: episode),
                                    onDark: true)
                            }
                            .buttonStyle(.droplet)
                            .disabled(onSelectEpisode == nil)
                        }
                    }
                    .padding(16)
                }
            }
            .background(deepBottom.ignoresSafeArea())
            .navigationTitle("选集")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { showAllEpisodes = false }
                }
            }
        }
        #if os(iOS)
        .presentationDetents([.large])
        #endif
    }

    // MARK: 换源（自动查找 + 单层面板）

    /// 查找进度小牌：只占当前界面一行，不新弹一层
    /// 盖住详情/播放；没结果的一句提示也走这里，
    /// 几秒后自动消失不留空层。
    @ViewBuilder
    private var sourceSearchBanner: some View {
        if searchingSources, !showSourcePanel {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                    .tint(.white)
                Text(sourceResults.isEmpty
                     ? "正在自动找源…"
                     : "已找到 \(rankedSourceResults.count) 个片源…")
                    .font(.subheadline.weight(.medium))
                Spacer(minLength: 0)
                if groups.count > 1
                    || !rankedSourceResults.isEmpty {
                    Button("查看") { showSourcePanel = true }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(mint)
                }
                Button("取消") { cancelSourceSearch() }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(mint)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color.white.opacity(0.10),
                        in: Capsule())
        } else if let sourceTip {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                Text(sourceTip)
                    .font(.subheadline.weight(.medium))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color.white.opacity(0.10),
                        in: Capsule())
        }
    }

    /// 其他片源结果：同名精确、按速度画质排序，
    /// 当前这条不算换源目标。
    private var rankedSourceResults: [VodItem] {
        AutoSourcePicker.ranked(
            sourceResults.filter { $0.id != item.id },
            elapsedBySiteKey: sourceElapsed)
    }

    /// 点「换源」立刻自动查找，不用再点搜索/确认；
    /// 结果一到自动弹单层面板，查找在面板里继续补。
    private func startSourceSearch() {
        guard !searchingSources else { return }
        searchingSources = true
        sourceTip = nil
        sourceResults = []
        sourceElapsed = [:]
        let priorityKeys = store.pinnedSiteKeys
            + (store.customSearchOrder
               ? store.searchOrderKeys : [])
        sourceSearchTask = Task {
            let found = await SearchEngine.searchPrecise(
                sites: store.supportedSites, title: item.title,
                prioritySiteKeys: priorityKeys
            ) { exact, _, elapsed in
                guard !Task.isCancelled else { return }
                sourceResults = exact
                sourceElapsed = elapsed
                if !rankedSourceResults.isEmpty {
                    showSourcePanel = true
                }
            }
            guard !Task.isCancelled else { return }
            sourceResults = found.exact
            sourceElapsed = found.elapsedBySiteKey
            searchingSources = false
            if rankedSourceResults.isEmpty, groups.count <= 1 {
                // 没结果/超时：面板自动收起，一句提示，
                // 不留空层等用户关。
                showSourcePanel = false
                showSourceTip("没找到其他片源，稍后再试")
            } else {
                showSourcePanel = true
            }
        }
    }

    private func cancelSourceSearch() {
        sourceSearchTask?.cancel()
        searchingSources = false
        showSourcePanel = false
    }

    private func showSourceTip(_ text: String) {
        sourceTip = text
        Task {
            try? await Task.sleep(for: .seconds(3))
            if sourceTip == text { sourceTip = nil }
        }
    }

    /// 单层底部面板：只这一层，里面不再推页。
    /// 选完自动收起原地起播；下滑/点面板外手动收起。
    private var sourcePanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("换源")
                    .font(.headline.weight(.bold))
                if searchingSources {
                    ProgressView()
                        .controlSize(.small)
                    Text("已找到 \(rankedSourceResults.count) 个，还在找…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("共 \(rankedSourceResults.count) 个片源")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button("关闭") { cancelSourceSearch() }
                    .font(.subheadline.weight(.semibold))
            }
            .padding(.horizontal, 18)
            .padding(.top, 16)
            .padding(.bottom, 8)
            List {
                if groups.count > 1 {
                    Section("换线路（同一片源）") {
                        ForEach(groups, id: \.source) { group in
                            Button {
                                showSourcePanel = false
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
                Section("其他片源") {
                    if rankedSourceResults.isEmpty {
                        Text(searchingSources
                             ? "正在查找…" : "没找到其他片源")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(rankedSourceResults) { picked in
                        Button {
                            pickSource(picked)
                        } label: {
                            HStack(spacing: 8) {
                                VStack(alignment: .leading,
                                       spacing: 2) {
                                    Text(picked.siteName)
                                        .font(.subheadline
                                            .weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    if let remarks = picked.remarks,
                                       !remarks.isEmpty {
                                        Text(remarks)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer(minLength: 0)
                                if let resolution = AutoSourcePicker
                                    .resolutionLabel(picked) {
                                    Text(resolution)
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                    }
                }
            }
            #if os(tvOS)
            .listStyle(.grouped)
            #else
            .listStyle(.insetGrouped)
            #endif
        }
        .blurredMenuBackground()
        #if os(iOS)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        #endif
    }

    /// 选完源：面板自动隐藏收起，再交回父级原地
    /// 换源起播，不在面板里推播放页叠层。
    private func pickSource(_ picked: VodItem) {
        showSourcePanel = false
        sourceSearchTask?.cancel()
        searchingSources = false
        DispatchQueue.main.asyncAfter(
            deadline: .now() + 0.35) {
            onSwitchSourceItem?(picked, nil)
        }
    }

    private func switchTo(
        group: (source: String, episodes: [Episode])) {
        selectedSource = group.source
        showSourcePanel = false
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

/// 竖屏选集横排大卡：16:9 剧照（没有就影片海报）、
/// 右下时长、下面集名（有每集名显示集名，当前集绿色）
/// 和第几集小字。当前集绿色描边，一眼找到播到哪。
struct PortraitEpisodeCard: View {
    let episode: Episode
    let artwork: EpisodeArtwork?
    let fallbackPoster: String?
    let isCurrent: Bool
    var watchState: EpisodeWatchState = .unwatched

    private var mint: Color {
        Color(red: 0.36, green: 0.95, blue: 0.70)
    }

    private var imageURL: URL? {
        (artwork?.stillURL ?? fallbackPoster)
            .flatMap(URL.init(string:))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ZStack(alignment: .bottomTrailing) {
                Color.white.opacity(0.08)
                CachedPosterImage(
                    url: imageURL,
                    maxPixel: PosterImageLoader.episodeMaxPixel) {
                    image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Image(systemName: "play.rectangle.fill")
                        .font(.title2)
                        .foregroundStyle(.white.opacity(0.55))
                        .frame(maxWidth: .infinity,
                               maxHeight: .infinity)
                }
                if let runtime = artwork?.runtimeMinutes,
                   runtime > 0 {
                    Text("\(runtime) 分钟")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(.black.opacity(0.55),
                                    in: Capsule())
                        .padding(7)
                }
                if !isCurrent {
                    Text(watchState.label)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(
                            watchState == .finished
                                ? Color.green.opacity(0.85)
                                : watchState == .inProgress
                                    ? Color.orange.opacity(0.9)
                                    : Color.black.opacity(0.55),
                            in: Capsule())
                        .frame(maxWidth: .infinity,
                               maxHeight: .infinity,
                               alignment: .topLeading)
                        .padding(7)
                }
                if isCurrent {
                    Image(systemName: "play.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.black.opacity(0.8))
                        .offset(x: 1)
                        .frame(width: 34, height: 34)
                        .background(mint, in: Circle())
                        .frame(maxWidth: .infinity,
                               maxHeight: .infinity,
                               alignment: .center)
                }
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 10,
                                        style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10,
                                 style: .continuous)
                    .strokeBorder(
                        isCurrent ? mint
                            : Color.white.opacity(0.10),
                        lineWidth: isCurrent ? 2.5 : 1))
            Text(PortraitPlayerLogic.episodeCardTitle(
                artworkName: artwork?.name,
                episodeTitle: episode.title))
                .font(.subheadline.weight(
                    isCurrent ? .bold : .semibold))
                .foregroundStyle(isCurrent ? mint : .white)
                .lineLimit(1)
            Text(subtitleLine)
                .font(.caption)
                .foregroundStyle(Color.white.opacity(0.55))
                .lineLimit(1)
        }
        .frame(width: 168)
        .contentShape(Rectangle())
    }

    private var subtitleLine: String {
        var parts: [String] = []
        if let number = PortraitPlayerLogic.episodeNumber(
            fromTitle: episode.title) {
            parts.append("第\(number)集")
        }
        if isCurrent {
            parts.append("播放中")
        } else {
            parts.append(watchState.label)
        }
        return parts.isEmpty ? episode.title
            : parts.joined(separator: " · ")
    }
}
