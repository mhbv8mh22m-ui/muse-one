import SwiftUI
#if canImport(WebKit)
import WebKit
#endif

/// 详情页自动预告（照电视详情页的感觉）：
/// 点开详情，头图先显示海报，约 1 秒后预告自动静音播放、
/// 循环，点右下喇叭开声。预告来自 TMDB（用用户自己的密钥）
/// 按片名+年份匹配，再取官方预告片（YouTube 嵌入播放）。
/// 没填密钥 / 没匹配到 / 没预告时安静保持海报，不报错打扰。
/// tvOS 没有 WKWebView，电视版保持海报背景（见 TVHome）。
enum TrailerLookup {
    struct Video: Decodable {
        let key: String
        let site: String
        let type: String
        let official: Bool?
        let name: String?
    }

    private struct SearchResponse: Decodable {
        struct Result: Decodable {
            let id: Int
            let mediaType: String?
            let title: String?
            let name: String?
            let releaseDate: String?
            let firstAirDate: String?
            let popularity: Double?

            enum CodingKeys: String, CodingKey {
                case id, title, name, popularity
                case mediaType = "media_type"
                case releaseDate = "release_date"
                case firstAirDate = "first_air_date"
            }
        }
        let results: [Result]
    }

    private struct VideosResponse: Decodable {
        let results: [Video]
    }

    /// 选预告：YouTube 优先，Trailer > Teaser，官方优先。
    static func pickVideo(_ videos: [Video]) -> Video? {
        let youtube = videos.filter { $0.site == "YouTube" }
        func score(_ video: Video) -> Int {
            var value = 0
            if video.type == "Trailer" { value += 4 }
            if video.type == "Teaser" { value += 2 }
            if video.official == true { value += 1 }
            return value
        }
        return youtube.max { score($0) < score($1) }
    }

    /// 标题归一化比较：去空格标点、转小写。
    static func normalized(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    static func youtubeKey(title: String, year: String?,
                           apiKey: String) async -> String? {
        let key = apiKey.trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty, !title.isEmpty else { return nil }
        var components = URLComponents(
            string: "https://api.themoviedb.org/3/search/multi")!
        components.queryItems = [
            URLQueryItem(name: "api_key", value: key),
            URLQueryItem(name: "query", value: title),
            URLQueryItem(name: "language", value: "zh-CN"),
            URLQueryItem(name: "include_adult", value: "false"),
        ]
        guard let searchURL = components.url,
              let (data, _) = try? await URLSession.shared.data(
                from: searchURL),
              let search = try? JSONDecoder().decode(
                SearchResponse.self, from: data) else { return nil }
        let wanted = normalized(title)
        let candidates = search.results.filter {
            $0.mediaType == "movie" || $0.mediaType == "tv"
        }
        // 片名对得上优先，其次年份对得上，再按热度。
        let best = candidates.max { lhs, rhs in
            func score(_ result: SearchResponse.Result) -> Int {
                var value = 0
                let name = result.title ?? result.name ?? ""
                if normalized(name) == wanted { value += 8 }
                else if normalized(name).contains(wanted)
                    || wanted.contains(normalized(name)) { value += 3 }
                let date = result.releaseDate ?? result.firstAirDate ?? ""
                if let year, !year.isEmpty, date.hasPrefix(year) {
                    value += 4
                }
                return value
            }
            if score(lhs) != score(rhs) { return score(lhs) < score(rhs) }
            return (lhs.popularity ?? 0) < (rhs.popularity ?? 0)
        }
        guard let best, let mediaType = best.mediaType else { return nil }
        // 中文预告优先，没有再退英文。
        for language in ["zh-CN", "en-US"] {
            var videoComponents = URLComponents(
                string: "https://api.themoviedb.org/3/\(mediaType)/\(best.id)/videos")!
            videoComponents.queryItems = [
                URLQueryItem(name: "api_key", value: key),
                URLQueryItem(name: "language", value: language),
            ]
            guard let url = videoComponents.url,
                  let (videoData, _) = try? await URLSession.shared.data(
                    from: url),
                  let videos = try? JSONDecoder().decode(
                    VideosResponse.self, from: videoData),
                  let picked = pickVideo(videos.results) else { continue }
            return picked.key
        }
        return nil
    }
}

#if canImport(WebKit)
/// YouTube 官方嵌入：自动播放、静音、循环、无控件，
/// 画面铺满容器（16:9 裁切），不可点按（喇叭按钮在外层）。
struct TrailerWebView: View {
    let youtubeKey: String
    var muted: Bool

    var body: some View {
        TrailerWebRepresentable(youtubeKey: youtubeKey, muted: muted)
            .allowsHitTesting(false)
    }
}

private struct TrailerWebRepresentable {
    let youtubeKey: String
    var muted: Bool

    func makeWebView() -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.isOpaque = false
        webView.backgroundColor = .clear
        #if os(iOS)
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.backgroundColor = .clear
        #endif
        load(into: webView)
        return webView
    }

    func load(into webView: WKWebView) {
        // enablejsapi 让喇叭按钮能用 JS 开/关声，不用重载。
        let html = """
        <!DOCTYPE html><html><head>
        <meta name="viewport" content="width=device-width,initial-scale=1">
        <style>html,body{margin:0;padding:0;background:#000;height:100%;overflow:hidden}
        iframe{position:absolute;top:50%;left:50%;width:100vw;height:56.25vw;\
        min-height:100vh;min-width:177.78vh;transform:translate(-50%,-50%);border:0}
        </style></head><body>
        <iframe id="player" allow="autoplay; encrypted-media" \
        src="https://www.youtube-nocookie.com/embed/\(youtubeKey)?autoplay=1&mute=\(muted ? 1 : 0)&controls=0&loop=1&playlist=\(youtubeKey)&playsinline=1&rel=0&modestbranding=1&enablejsapi=1">
        </iframe></body></html>
        """
        webView.loadHTMLString(html, baseURL: URL(string: "https://www.youtube-nocookie.com"))
    }

    func applyMute(to webView: WKWebView) {
        let command = muted ? "mute" : "unMute"
        let js = """
        var f=document.getElementById('player');
        if(f){f.contentWindow.postMessage(JSON.stringify({event:'command',func:'\(command)',args:[]}),'*');}
        """
        webView.evaluateJavaScript(js, completionHandler: nil)
    }
}

#if os(iOS)
extension TrailerWebRepresentable: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView { makeWebView() }
    func updateUIView(_ webView: WKWebView, context: Context) {
        applyMute(to: webView)
    }
}
#elseif os(macOS)
extension TrailerWebRepresentable: NSViewRepresentable {
    func makeNSView(context: Context) -> WKWebView { makeWebView() }
    func updateNSView(_ webView: WKWebView, context: Context) {
        applyMute(to: webView)
    }
}
#endif
#endif

/// 详情头图：海报打底，预告查到后延迟淡入自动播放。
/// 点喇叭开/关声；查不到预告就一直是海报。
struct TrailerHeroView: View {
    let item: VodItem
    @AppStorage("tmdbKey") private var tmdbKey = ""
    @AppStorage("trailerAutoplay") private var trailerAutoplay = true
    @State private var youtubeKey: String?
    @State private var showTrailer = false
    @State private var muted = true

    var body: some View {
        ZStack {
            CachedPosterImage(
                url: item.pic.flatMap(URL.init(string:)),
                maxPixel: PosterImageLoader.heroMaxPixel) { image in
                image.resizable().aspectRatio(16 / 9, contentMode: .fill)
            } placeholder: {
                Theme.amberGradient.aspectRatio(16 / 9, contentMode: .fill)
            }
            #if canImport(WebKit)
            if showTrailer, let youtubeKey {
                TrailerWebView(youtubeKey: youtubeKey, muted: muted)
                    .transition(.opacity)
            }
            #endif
        }
        .frame(maxWidth: .infinity)
        .aspectRatio(16 / 9, contentMode: .fit)
        .clipped()
        .overlay(LinearGradient(
            colors: [.clear, .black.opacity(0.55)],
            startPoint: .center, endPoint: .bottom))
        .overlay(alignment: .bottomLeading) {
            Text(item.title)
                .font(.largeTitle.weight(.black))
                .foregroundStyle(.white)
                .lineLimit(2)
                .shadow(color: .black.opacity(0.5), radius: 6, y: 2)
                .padding(14)
                .padding(.trailing, 52)
        }
        .overlay(alignment: .bottomTrailing) {
            if showTrailer {
                Button {
                    muted.toggle()
                } label: {
                    Image(systemName: muted
                          ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(width: 38, height: 38)
                        .background(.black.opacity(0.45), in: Circle())
                }
                .buttonStyle(.droplet)
                .padding(12)
                .accessibilityLabel(muted ? "预告开声" : "预告静音")
            }
        }
        .posterReveal(seed: item.title)
        .task(id: item.id) {
            #if canImport(WebKit)
            guard trailerAutoplay else { return }
            // 先看海报约 1 秒再进预告，和电视详情页一个节奏；
            // 查预告与等待并行，慢了就等查到再淡入。
            async let lookup = TrailerLookup.youtubeKey(
                title: item.title, year: item.year, apiKey: tmdbKey)
            try? await Task.sleep(for: .milliseconds(1000))
            guard !Task.isCancelled else { return }
            youtubeKey = await lookup
            guard youtubeKey != nil, !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.6)) {
                showTrailer = true
            }
            #endif
        }
    }
}
