import SwiftUI

/// 竖屏播放页（用户 2026-12-24 参考图定版）：
/// 上面 16:9 视频，下面依次片名/元信息、豆瓣与 TMDB 评分、
/// 缓存/收藏/换源、内容介绍、选集。助手本人全透明浮在
/// 视频右上角（见 PlayerView.portraitAssistantButton），
/// 点开底部输入框+话筒，不用自动收回。
/// 只借结构感觉，布局与实现原创，不抄参考应用素材。

// MARK: - 纯逻辑（单测覆盖）

enum PortraitPlayerLogic {
    /// 是否走竖屏播放页：点播且有影片信息且入口允许时；
    /// 直播、网盘/本地文件等无选集上下文保持全屏。
    static func shouldUsePortrait(startsInPortrait: Bool,
                                  isLive: Bool,
                                  hasVodItem: Bool) -> Bool {
        startsInPortrait && !isLive && hasVodItem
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

// MARK: - 视频下方信息区

/// 竖屏页视频下方：片名、评分、缓存/收藏/换源、简介、选集。
/// 选集点按经 onSelectEpisode 交回 ResolvePlayView 解析播放，
/// 当前集高亮；换源可切线路，也可去搜其他片源的同名片。
struct PortraitPlayerInfo: View {
    let item: VodItem
    let currentEpisode: Episode?
    let isFavorite: Bool
    var onSelectEpisode: ((Episode) -> Void)?
    var onDownload: () -> Void
    var onToggleFavorite: () -> Void

    @EnvironmentObject private var store: Store
    @AppStorage("tmdbKey") private var tmdbKey = ""
    @State private var ratings: PortraitRatingLookup.Ratings?
    @State private var ratingsLoaded = false
    @State private var introExpanded = false
    @State private var reversed = false
    @State private var selectedSource: String?
    @State private var showSourceSheet = false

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

    // MARK: 缓存 / 收藏 / 换源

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
            Spacer(minLength: 0)
        }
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
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 96),
                                       spacing: 10)],
                    spacing: 10) {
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
        return Button {
            onSelectEpisode?(episode)
        } label: {
            VStack(spacing: 3) {
                Text(episode.title)
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if isCurrent {
                    Text("播放中")
                        .font(.caption2.weight(.bold))
                } else if watched {
                    Text("看过")
                        .font(.caption2)
                        .foregroundStyle(Theme.amber)
                }
            }
            .foregroundStyle(isCurrent ? Theme.onAmber : .primary)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 6)
            .padding(.vertical, 13)
            .background {
                if isCurrent {
                    RoundedRectangle(cornerRadius: 12,
                                     style: .continuous)
                        .fill(Theme.amberGradient)
                } else {
                    RoundedRectangle(cornerRadius: 12,
                                     style: .continuous)
                        .fill(Color.primary.opacity(
                            Theme.isLight ? 0.05 : 0.08))
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 12,
                                 style: .continuous)
                    .strokeBorder(
                        isCurrent ? Theme.amber
                            : Color.primary.opacity(0.06),
                        lineWidth: isCurrent ? 2 : 1))
            .contentShape(RoundedRectangle(
                cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.droplet)
        .disabled(onSelectEpisode == nil)
        .accessibilityLabel(episode.title
                            + (isCurrent ? "，播放中" : ""))
    }

    // MARK: 换源

    private var sourceSheet: some View {
        NavigationStack {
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
                    NavigationLink {
                        SearchView(initialKeyword: item.title)
                    } label: {
                        Label("在其他片源里精确找《\(item.title)》",
                              systemImage: "magnifyingglass")
                    }
                }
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
