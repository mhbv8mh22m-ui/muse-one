import SwiftUI
import AVFoundation
#if canImport(WebKit)
import WebKit
#endif

/// 详情页自动预告（照电视详情页的感觉）：
/// 点开详情，头图先显示海报，约 1 秒后预告自动静音播放、
/// 循环，点右下喇叭开声。预告优先走豆瓣：豆瓣源片目
/// 带条目 id 直接取豆瓣预告片直链（中文预告、不用密钥、
/// 原生播放器播，不走网页嵌入）；没有豆瓣 id 的按片名
/// 在豆瓣搜条目再取。豆瓣查不到再退 TMDB（用户自己的
/// 密钥）官方预告片 YouTube 嵌入。都查不到安静保持海报。
/// tvOS 没有 WKWebView，但豆瓣直链原生可播，电视版也有预告。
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

    /// 同一部片反复轮播到头图时不重复查 TMDB：
    /// 查到、查不到都记本机内存，换片直接用。
    private actor KeyCache {
        static let shared = KeyCache()
        private var values: [String: String?] = [:]
        func value(for key: String) -> String?? { values[key] }
        func store(_ value: String?, for key: String) {
            // .some 包一层：直接赋 nil 会删键，负缓存存不住。
            values[key] = .some(value)
        }
    }

    static func youtubeKey(title: String, year: String?,
                           apiKey: String) async -> String? {
        let cacheKey = normalized(title) + "|" + (year ?? "")
        if let cached = await KeyCache.shared.value(for: cacheKey) {
            return cached
        }
        let result = await lookupYouTubeKey(
            title: title, year: year, apiKey: apiKey)
        // 没填密钥时不记负缓存：填好密钥后立刻能查。
        if !apiKey.trimmingCharacters(in: .whitespaces).isEmpty {
            await KeyCache.shared.store(result, for: cacheKey)
        }
        return result
    }

    private static func lookupYouTubeKey(
        title: String, year: String?,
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

    // MARK: 豆瓣预告

    /// 豆瓣条目里的预告片（rexxar 接口 trailers 数组）。
    struct DoubanTrailer: Decodable {
        let videoURL: String?
        let type: String?
        let typeName: String?
        let title: String?

        enum CodingKeys: String, CodingKey {
            case type, title
            case videoURL = "video_url"
            case typeName = "type_name"
        }
    }

    private struct DoubanSubjectResponse: Decodable {
        let trailers: [DoubanTrailer]?
    }

    private struct DoubanSuggestItem: Decodable {
        let id: String
        let title: String
        let year: String?
        let type: String?
        let episode: String?
    }

    /// 选豆瓣预告：预告片优先，其次先行/花絮；
    /// 没有直链的不算。
    static func pickDoubanTrailer(
        _ trailers: [DoubanTrailer]) -> DoubanTrailer? {
        let playable = trailers.filter {
            !($0.videoURL ?? "").isEmpty
        }
        func score(_ trailer: DoubanTrailer) -> Int {
            var value = 0
            if trailer.typeName == "预告片"
                || trailer.type == "A" { value += 4 }
            if (trailer.title ?? "").contains("预告") {
                value += 2
            }
            if trailer.typeName == "花絮" { value -= 1 }
            return value
        }
        return playable.max { score($0) < score($1) }
    }

    /// 豆瓣直链短缓存：直链带时效但小时级有效，
    /// 缓 20 分钟足够滑来滑去秒起；查不到缓 5 分钟
    /// 不反复打豆瓣。过期自动现取。
    private actor DoubanCache {
        static let shared = DoubanCache()
        private var values: [String: (url: URL?, expiry: Date)] = [:]
        func value(for key: String) -> URL?? {
            guard let entry = values[key],
                  entry.expiry > Date() else { return nil }
            return .some(entry.url)
        }
        func store(_ url: URL?, for key: String) {
            let ttl: TimeInterval = url == nil ? 300 : 1200
            values[key] = (url, Date().addingTimeInterval(ttl))
        }
    }

    /// 豆瓣预告直链：有条目 id 直接取；没有按片名
    /// 在豆瓣搜（同名优先、年份对得上优先）。
    /// movie/tv 两型并行竞速（原串行最坏两跳 30 秒），
    /// 每跳 6 秒截止，慢了宁可保持海报不干等。
    static func doubanTrailerURL(
        title: String, year: String?,
        subjectID: String?, subjectType: String?) async -> URL? {
        let cacheKey = [normalized(title), year ?? "",
                        subjectID ?? ""].joined(separator: "|")
        if let cached = await DoubanCache.shared.value(for: cacheKey) {
            return cached
        }
        let result = await lookupDoubanTrailerURL(
            title: title, year: year,
            subjectID: subjectID, subjectType: subjectType)
        await DoubanCache.shared.store(result, for: cacheKey)
        return result
    }

    /// 预取下一张大图的预告：提前查直链进缓存 +
    /// Range 拉首段暖 CDN/TLS，滑过去直接播。
    /// 后台低优先级，不抢当前预告带宽太多（只拉 64KB）。
    static func prefetchDoubanTrailer(
        title: String, year: String?,
        subjectID: String?, subjectType: String?) {
        Task(priority: .utility) {
            guard let url = await doubanTrailerURL(
                title: title, year: year,
                subjectID: subjectID,
                subjectType: subjectType) else { return }
            var request = URLRequest(url: url)
            request.timeoutInterval = 8
            request.setValue("bytes=0-65535",
                             forHTTPHeaderField: "Range")
            request.setValue("https://movie.douban.com/",
                             forHTTPHeaderField: "Referer")
            _ = try? await URLSession.shared.data(for: request)
        }
    }

    private static func lookupDoubanTrailerURL(
        title: String, year: String?,
        subjectID: String?, subjectType: String?) async -> URL? {
        var resolvedID = subjectID
        var resolvedType = subjectType
        if resolvedID == nil || resolvedID?.isEmpty == true {
            let found = await doubanSuggest(
                title: title, year: year)
            resolvedID = found?.id
            if let episode = found?.episode,
               !episode.isEmpty {
                resolvedType = "tv"
            } else {
                resolvedType = found?.type
            }
        }
        guard let id = resolvedID, !id.isEmpty,
              id.allSatisfy({ $0.isNumber }) else { return nil }
        // 首选型排前，两型并行取，谁先回来用谁；
        // 都回来优先首选型（防同 id 串片）。
        var types: [String] = []
        if let resolvedType,
           resolvedType == "movie" || resolvedType == "tv" {
            types.append(resolvedType)
        }
        for fallback in ["movie", "tv"]
        where !types.contains(fallback) {
            types.append(fallback)
        }
        return await withTaskGroup(
            of: (Int, URL?).self
        ) { group in
            for (index, type) in types.enumerated() {
                group.addTask {
                    (index, await doubanSubjectTrailer(
                        type: type, id: id))
                }
            }
            var results: [Int: URL] = [:]
            for await (index, url) in group {
                if let url { results[index] = url }
                // 首选型已回来直接用，不等另一型。
                if let preferred = results[0] {
                    group.cancelAll()
                    return preferred
                }
            }
            return results.values.first
        }
    }

    private static func doubanSubjectTrailer(
        type: String, id: String) async -> URL? {
        let url = "https://m.douban.com/rexxar/api/v2/"
            + "\(type)/\(id)"
        guard let text = try? await APIClient.fetchText(
            url, headers: [
                "Referer": "https://m.douban.com/",
            ], timeout: 6),
              let data = text.data(using: .utf8),
              let subject = try? JSONDecoder().decode(
                DoubanSubjectResponse.self, from: data),
              let picked = pickDoubanTrailer(
                subject.trailers ?? []),
              let video = picked.videoURL,
              let videoURL = URL(string: video)
        else { return nil }
        return videoURL
    }

    private static func doubanSuggest(
        title: String, year: String?) async -> DoubanSuggestItem? {
        let query = title.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return nil }
        let encoded = query.addingPercentEncoding(
            withAllowedCharacters: .urlQueryAllowed) ?? query
        let url = "https://movie.douban.com/j/subject_suggest"
            + "?q=\(encoded)"
        guard let text = try? await APIClient.fetchText(
            url, headers: [
                "Referer": "https://movie.douban.com/",
            ], timeout: 6),
              let data = text.data(using: .utf8),
              let items = try? JSONDecoder().decode(
                [DoubanSuggestItem].self, from: data)
        else { return nil }
        let wanted = normalized(query)
        return items.max { lhs, rhs in
            func score(_ item: DoubanSuggestItem) -> Int {
                var value = 0
                if normalized(item.title) == wanted {
                    value += 8
                } else if normalized(item.title).contains(wanted)
                    || wanted.contains(normalized(item.title)) {
                    value += 3
                }
                if let year, !year.isEmpty,
                   item.year == year { value += 4 }
                return value
            }
            return score(lhs) < score(rhs)
        }
    }
}

/// 预告画面露出策略（真机反馈：视频位置里的字都去掉）。
/// YouTube 嵌入层在未播放时会压标题、频道名和大播放钮，
/// 刚起播时标题还会停留一会儿；所以没真正播起来之前
/// 一律不露画面（底下是海报），播起来等标题淡掉再淡入。
/// 暂停 / 播完 / 未就绪立刻藏回海报，缓冲时保持现状不闪。
enum TrailerRevealPolicy {
    /// 起播后等嵌入层标题淡掉再露出画面。
    static let revealDelayMilliseconds = 1400
    /// 状态事件迟迟不来时的兜底露出（真机反馈：
    /// 预告无画面）：状态握手丢了但视频其实在播时，
    /// 一直藏着就只剩海报。等够久标题早淡掉了，
    /// 露出来至少有画面；明确报错（-2）仍藏回海报，
    /// 不把错误卡压在海报上。
    static let fallbackRevealMilliseconds = 7000
    /// 嵌入层报错时 JS 转发的状态码（非 YouTube 官方码）。
    static let errorState = -2
    /// YouTube 播放状态：1 播放、3 缓冲，其余都不露。
    static func shouldReveal(state: Int) -> Bool { state == 1 }
    static func shouldHide(state: Int) -> Bool {
        state != 1 && state != 3
    }
    static func shouldFallbackReveal(state: Int) -> Bool {
        // 只兜「没收到事件 / 一直缓冲」：明确暂停、播完、
        // 报错都藏回海报，不露嵌入层标题和错误卡。
        state == -1 || state == 3
    }
    /// 嵌入页身份：YouTube 现在要求嵌入方用 Referer
    /// 自报家门（https://<Bundle ID>）。以前 baseURL
    /// 写成 youtube-nocookie.com 等于冒充 YouTube 自己，
    /// 被拒播（152/153），预告只有海报没有画面。
    static func embedOrigin(bundleID: String?) -> String {
        let id = (bundleID ?? "com.liujie.muse.player")
            .lowercased()
        return "https://" + id
    }
}

/// 预告画面比例：发现大图可铺满裁切；详情头图
/// 必须完整显示，不放大裁脸。
enum TrailerContentMode {
    case fill
    case fit
}

#if canImport(WebKit)
/// YouTube 官方嵌入：自动播放、静音、循环、无控件，
/// 不可点按（喇叭按钮在外层）。
/// 嵌入层的标题 / 频道名 / 播放钮 / 水印不露出来：
/// 真正播放且标题淡掉后才把画面淡入，其余时间透明，
/// 露出底下的海报（见 TrailerRevealPolicy）。
struct TrailerWebView: View {
    let youtubeKey: String
    var muted: Bool
    var contentMode: TrailerContentMode = .fill
    @State private var playerState = -1
    @State private var revealed = false

    var body: some View {
        TrailerWebRepresentable(
            youtubeKey: youtubeKey, muted: muted,
            contentMode: contentMode) {
            playerState = $0
        }
        // 保留 1% 不透明度，确保 WebKit 不把自动播放当不可见暂停；
        // 嵌入层文字在海报上基本看不见，播起来后才完全露出。
        .opacity(revealed ? 1 : 0.01)
        .allowsHitTesting(false)
        .task(id: playerState) {
            if TrailerRevealPolicy.shouldReveal(state: playerState) {
                try? await Task.sleep(for: .milliseconds(
                    TrailerRevealPolicy.revealDelayMilliseconds))
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 0.45)) {
                    revealed = true
                }
            } else if TrailerRevealPolicy.shouldHide(state: playerState) {
                revealed = false
            }
        }
        // 兜底露出：状态事件丢了也不能一直没画面。
        .task(id: youtubeKey) {
            revealed = false
            playerState = -1
            try? await Task.sleep(for: .milliseconds(
                TrailerRevealPolicy.fallbackRevealMilliseconds))
            guard !Task.isCancelled, !revealed,
                  TrailerRevealPolicy.shouldFallbackReveal(
                    state: playerState) else { return }
            withAnimation(.easeInOut(duration: 0.45)) {
                revealed = true
            }
        }
    }
}

private struct TrailerWebRepresentable {
    let youtubeKey: String
    var muted: Bool
    var contentMode: TrailerContentMode = .fill
    var onStateChange: (Int) -> Void

    final class Coordinator: NSObject, WKScriptMessageHandler {
        var onStateChange: (Int) -> Void
        /// 已加载的预告 key：换片时同一 WebView 要重载，
        /// 不能还放上一部的预告 / 黑画面。
        var loadedKey: String?
        init(onStateChange: @escaping (Int) -> Void) {
            self.onStateChange = onStateChange
        }
        func userContentController(
            _ userContentController: WKUserContentController,
            didReceive message: WKScriptMessage) {
            guard message.name == "trailerState",
                  let state = (message.body as? NSNumber)?.intValue
                    ?? message.body as? Int else { return }
            DispatchQueue.main.async { [weak self] in
                self?.onStateChange(state)
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onStateChange: onStateChange)
    }

    func makeWebView(coordinator: Coordinator) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.userContentController.add(
            coordinator, name: "trailerState")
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
        // enablejsapi 让喇叭按钮能用 JS 开/关声，不用重载；
        // 同时监听播放状态，真正播起来才露出画面，
        // 嵌入层的标题 / 频道名 / 播放钮不压在视频上。
        // iv_load_policy=3 关标注，cc_load_policy=0 不自动出字幕。
        // 身份必须自报：baseURL 与 origin 都用
        // https://<Bundle ID>，冒充 youtube 域名会被
        // YouTube 拒播（152/153），真机就是无画面。
        let origin = TrailerRevealPolicy.embedOrigin(
            bundleID: Bundle.main.bundleIdentifier)
        let encodedOrigin = origin
            .replacingOccurrences(of: ":", with: "%3A")
            .replacingOccurrences(of: "/", with: "%2F")
        // fill 才按视口放大裁切；fit 严格贴合父容器，
        // 详情头图是 16:9 小区域时不再被 104vh 撑爆。
        let iframeCSS = contentMode == .fit
            ? "position:absolute;inset:0;width:100%;height:100%;"
                + "border:0;pointer-events:none"
            : "position:absolute;top:50%;left:50%;width:104vw;"
                + "height:58.5vw;min-height:104vh;"
                + "min-width:184.9vh;"
                + "transform:translate(-50%,-50%);"
                + "border:0;pointer-events:none"
        let html = """
        <!DOCTYPE html><html><head>
        <meta name="viewport" content="width=device-width,initial-scale=1">
        <meta name="referrer" content="strict-origin-when-cross-origin">
        <style>html,body{margin:0;padding:0;background:#000;height:100%;overflow:hidden}
        iframe{\(iframeCSS)}
        </style></head><body>
        <iframe id="player" allow="autoplay; encrypted-media" \
        referrerpolicy="strict-origin-when-cross-origin" \
        src="https://www.youtube.com/embed/\(youtubeKey)?autoplay=1&mute=\(muted ? 1 : 0)&controls=0&loop=1&playlist=\(youtubeKey)&playsinline=1&rel=0&modestbranding=1&iv_load_policy=3&cc_load_policy=0&fs=0&disablekb=1&enablejsapi=1&origin=\(encodedOrigin)">
        </iframe>
        <script>
        var frame=document.getElementById('player');
        var playing=false;
        function post(state){
          if(window.webkit&&window.webkit.messageHandlers
             &&window.webkit.messageHandlers.trailerState){
            window.webkit.messageHandlers.trailerState
              .postMessage(state);
          }
        }
        function command(func){
          if(frame&&frame.contentWindow){
            frame.contentWindow.postMessage(JSON.stringify(
              {event:'command',func:func,args:[]}),'*');
          }
        }
        function listen(){
          if(frame&&frame.contentWindow){
            frame.contentWindow.postMessage(
              JSON.stringify({event:'listening',id:'player',
                              channel:'widget'}),'*');
          }
        }
        frame.addEventListener('load',function(){
          listen(); command('playVideo');
        });
        var tries=0;
        var timer=setInterval(function(){
          listen();
          // 自动播放被拦 / 还没起播就催播，播起来停催。
          if(!playing){ command('playVideo'); }
          if(++tries>24||playing){clearInterval(timer);}
        },500);
        window.addEventListener('message',function(event){
          try{
            var data=typeof event.data==='string'
              ?JSON.parse(event.data):event.data;
            if(!data){return;}
            if(data.event==='onStateChange'){
              playing=(data.info===1);
              post(data.info);
            }else if(data.event==='onError'){
              post(\(TrailerRevealPolicy.errorState));
            }else if(data.event==='onReady'){
              command('playVideo');
            }else if(data.info
                     &&typeof data.info.currentTime==='number'
                     &&data.info.currentTime>0.5
                     &&data.info.playerState===1){
              // 状态事件丢了但进度在走：就是在播。
              playing=true;
              post(1);
            }
          }catch(error){}
        });
        </script></body></html>
        """
        webView.loadHTMLString(
            html, baseURL: URL(string: origin))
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
    func makeUIView(context: Context) -> WKWebView {
        context.coordinator.loadedKey = youtubeKey
        return makeWebView(coordinator: context.coordinator)
    }
    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.onStateChange = onStateChange
        if context.coordinator.loadedKey != youtubeKey {
            context.coordinator.loadedKey = youtubeKey
            load(into: webView)
        } else {
            applyMute(to: webView)
        }
    }
    static func dismantleUIView(
        _ webView: WKWebView, coordinator: Coordinator) {
        webView.configuration.userContentController
            .removeScriptMessageHandler(forName: "trailerState")
    }
}
#elseif os(macOS)
extension TrailerWebRepresentable: NSViewRepresentable {
    func makeNSView(context: Context) -> WKWebView {
        context.coordinator.loadedKey = youtubeKey
        return makeWebView(coordinator: context.coordinator)
    }
    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.onStateChange = onStateChange
        if context.coordinator.loadedKey != youtubeKey {
            context.coordinator.loadedKey = youtubeKey
            load(into: webView)
        } else {
            applyMute(to: webView)
        }
    }
    static func dismantleNSView(
        _ webView: WKWebView, coordinator: Coordinator) {
        webView.configuration.userContentController
            .removeScriptMessageHandler(forName: "trailerState")
    }
}
#endif
#endif

/// 豆瓣预告原生播放层：直链 mp4 用 AVPlayer 播，
/// 静音循环、无控件无字。比网页嵌入稳，
/// tvOS 也能播。播不起来回调 onFailure，父层退回
/// TMDB 预告或海报。
struct DoubanTrailerPlayerView: View {
    let url: URL
    let muted: Bool
    var contentMode: TrailerContentMode = .fill
    let onReady: () -> Void
    let onFailure: () -> Void

    var body: some View {
        DoubanTrailerRepresentable(
            url: url, muted: muted,
            contentMode: contentMode,
            onReady: onReady, onFailure: onFailure)
            .allowsHitTesting(false)
    }
}

private final class DoubanTrailerPlayerCore {
    let player = AVPlayer()
    private var statusObservation: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    private var reportedReady = false
    private var reportedFailure = false
    var onReady: (() -> Void)?
    var onFailure: (() -> Void)?

    func start(url: URL, muted: Bool) {
        let asset = AVURLAsset(url: url, options: [
            "AVURLAssetHTTPHeaderFieldsKey": [
                "Referer": "https://movie.douban.com/",
                "User-Agent": "Mozilla/5.0 (iPhone; CPU "
                    + "iPhone OS 17_0 like Mac OS X) "
                    + "AppleWebKit/605.1.15",
            ],
        ])
        let item = AVPlayerItem(asset: asset)
        // 预告只要先出画：前方缓冲压到 1.5 秒、
        // 不等攒够缓冲，立刻播（慢网先动起来）。
        item.preferredForwardBufferDuration = 1.5
        player.automaticallyWaitsToMinimizeStalling = false
        player.replaceCurrentItem(with: item)
        player.isMuted = muted
        player.actionAtItemEnd = .none
        statusObservation = item.observe(
            \.status, options: [.initial, .new]
        ) { [weak self] item, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                switch item.status {
                case .readyToPlay:
                    if !self.reportedReady {
                        self.reportedReady = true
                        self.onReady?()
                    }
                case .failed:
                    if !self.reportedFailure {
                        self.reportedFailure = true
                        self.onFailure?()
                    }
                default:
                    break
                }
            }
        }
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item, queue: .main
        ) { [weak self] _ in
            self?.player.seek(to: .zero)
            self?.player.play()
        }
        applyAudio(muted: muted)
        player.playImmediately(atRate: 1)
    }

    func setMuted(_ muted: Bool) {
        player.isMuted = muted
        applyAudio(muted: muted)
        if player.timeControlStatus != .playing {
            player.play()
        }
    }

    private func applyAudio(muted: Bool) {
        #if os(iOS) || os(tvOS)
        if !muted {
            try? AVAudioSession.sharedInstance().setCategory(
                .playback, mode: .moviePlayback)
            try? AVAudioSession.sharedInstance().setActive(true)
        }
        #endif
    }

    func stop() {
        player.pause()
        statusObservation?.invalidate()
        statusObservation = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        player.replaceCurrentItem(with: nil)
    }
}

#if os(macOS)
private final class DoubanTrailerLayerView: NSView {
    let core = DoubanTrailerPlayerCore()
    private let playerLayer = AVPlayerLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        playerLayer.player = core.player
        playerLayer.videoGravity = .resizeAspectFill
        playerLayer.backgroundColor = NSColor.black.cgColor
        layer?.addSublayer(playerLayer)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        playerLayer.frame = bounds
    }

    func setContentMode(_ mode: TrailerContentMode) {
        playerLayer.videoGravity = mode == .fit
            ? .resizeAspect : .resizeAspectFill
    }
}

private struct DoubanTrailerRepresentable: NSViewRepresentable {
    let url: URL
    let muted: Bool
    var contentMode: TrailerContentMode = .fill
    let onReady: () -> Void
    let onFailure: () -> Void

    func makeNSView(context: Context) -> DoubanTrailerLayerView {
        let view = DoubanTrailerLayerView()
        view.setContentMode(contentMode)
        view.core.onReady = onReady
        view.core.onFailure = onFailure
        view.core.start(url: url, muted: muted)
        return view
    }

    func updateNSView(_ view: DoubanTrailerLayerView,
                      context: Context) {
        view.setContentMode(contentMode)
        view.core.onReady = onReady
        view.core.onFailure = onFailure
        view.core.setMuted(muted)
    }

    static func dismantleNSView(
        _ view: DoubanTrailerLayerView, coordinator: ()) {
        view.core.stop()
    }
}
#else
private final class DoubanTrailerLayerView: UIView {
    let core = DoubanTrailerPlayerCore()
    private let playerLayer = AVPlayerLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        playerLayer.player = core.player
        playerLayer.videoGravity = .resizeAspectFill
        layer.addSublayer(playerLayer)
    }

    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        playerLayer.frame = bounds
    }

    func setContentMode(_ mode: TrailerContentMode) {
        playerLayer.videoGravity = mode == .fit
            ? .resizeAspect : .resizeAspectFill
    }
}

private struct DoubanTrailerRepresentable: UIViewRepresentable {
    let url: URL
    let muted: Bool
    var contentMode: TrailerContentMode = .fill
    let onReady: () -> Void
    let onFailure: () -> Void

    func makeUIView(context: Context) -> DoubanTrailerLayerView {
        let view = DoubanTrailerLayerView()
        view.setContentMode(contentMode)
        view.core.onReady = onReady
        view.core.onFailure = onFailure
        view.core.start(url: url, muted: muted)
        return view
    }

    func updateUIView(_ view: DoubanTrailerLayerView,
                      context: Context) {
        view.setContentMode(contentMode)
        view.core.onReady = onReady
        view.core.onFailure = onFailure
        view.core.setMuted(muted)
    }

    static func dismantleUIView(
        _ view: DoubanTrailerLayerView, coordinator: ()) {
        view.core.stop()
    }
}
#endif

/// 详情头图：海报打底，预告查到后延迟淡入自动播放
/// （豆瓣优先、TMDB 兜底，见 HeroTrailerOverlay）。
/// 点喇叭开/关声；查不到预告就一直是海报。
struct TrailerHeroView: View {
    let item: VodItem
    @State private var trailerPlaying = false
    @State private var muted = true

    var body: some View {
        // 容器定 16:9；竖海报绝不硬拉成 16:9
        // （真机反馈拉伸太严重）：原比例靠右整张
        // 露出，左边同图模糊垫底，预告整幅铺满。
        Color.clear
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                GeometryReader { geo in
                    ZStack {
                        CachedPosterImage(
                            url: item.pic.flatMap(
                                URL.init(string:)),
                            maxPixel:
                                PosterImageLoader.heroMaxPixel
                        ) { image in
                            CineHeroImage(
                                image: image,
                                width: geo.size.width,
                                height: geo.size.height,
                                mode: .posterRight)
                        } placeholder: {
                            Theme.amberGradient
                        }
                        HeroTrailerOverlay(
                            title: item.title,
                            year: item.year,
                            isActive: true,
                            muted: muted,
                            posterDelayMilliseconds: 350,
                            contentMode: .fit
                        ) { _, playing in
                            trailerPlaying = playing
                        }
                    }
                }
            }
            .clipped()
            .overlay(LinearGradient(
                colors: [.clear, .black.opacity(0.55)],
                startPoint: .center, endPoint: .bottom))
            .overlay(alignment: .bottomTrailing) {
                if trailerPlaying {
                    Button {
                        muted.toggle()
                    } label: {
                        Image(systemName: muted
                              ? "speaker.slash.fill"
                              : "speaker.wave.2.fill")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 38, height: 38)
                            .background(.black.opacity(0.45),
                                        in: Circle())
                    }
                    .buttonStyle(.droplet)
                    .padding(12)
                    .accessibilityLabel(
                        muted ? "预告开声" : "预告静音")
                }
            }
            .posterReveal(seed: item.title)
    }
}

/// 顶部大海报预告策略（真机反馈：置顶大海报不要粒子
/// 效果了，要它自己播放预告片）。纯逻辑，单测覆盖。
enum HeroTrailerPolicy {
    /// 先看清海报再淡入预告，不一进来就动。
    static let posterDelayMilliseconds = 350
    /// 没预告时轮播节奏照旧；预告播起来多停一会儿，
    /// 不然刚播两秒就被自动翻走。
    static func dwellSeconds(trailerPlaying: Bool) -> TimeInterval {
        trailerPlaying ? 20 : 5
    }
    static func shouldAutoplay(enabled: Bool, reduceMotion: Bool,
                               isActive: Bool,
                               sceneActive: Bool) -> Bool {
        enabled && !reduceMotion && isActive && sceneActive
    }
}

/// 顶部大海报自动预告层：压在海报图上、标题按钮之下，
/// 当前轮播到的那张才查、才播；滑走/滚走/切后台立刻停。
/// 静音自动播放（喇叭键在父视图，避开整图点按链接）。
/// 预告优先豆瓣直链原生播（不用 TMDB 密钥、中文预告），
/// 豆瓣查不到/播不起来再退 TMDB YouTube 嵌入；
/// 都没有就安静保持海报。
struct HeroTrailerOverlay: View {
    let title: String
    let year: String?
    let isActive: Bool
    let muted: Bool
    /// 豆瓣条目 id/类型（豆瓣源片目自带，取预告最准；
    /// 没有就按片名在豆瓣搜）。
    var doubanID: String? = nil
    var doubanType: String? = nil
    /// 海报先露多久再淡入预告。顶部大海报用默认
    /// 1.2 秒看清海报；找片源页是从大海报点进来的，
    /// 预告要接着播，只等一瞬就淡入，不重新等。
    var posterDelayMilliseconds: Int =
        HeroTrailerPolicy.posterDelayMilliseconds
    /// 发现大图铺满裁切；详情头图完整显示。
    var contentMode: TrailerContentMode = .fill
    /// (片名, 是否正在播)：父视图靠片名分辨是哪张在播，
    /// 旧页停播通知不会误关新页的喇叭键。
    let onPlayingChange: (String, Bool) -> Void

    @AppStorage("tmdbKey") private var tmdbKey = ""
    @AppStorage("trailerAutoplay") private var trailerAutoplay = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var doubanURL: URL?
    @State private var doubanReady = false
    @State private var youtubeKey: String?
    @State private var isShowing = false
    @State private var notifiedPlaying = false

    private var taskID: String {
        [title, year ?? "", doubanID ?? "",
         isActive ? "active" : "idle",
         scenePhase == .active ? "foreground" : "background",
         trailerAutoplay ? "on" : "off"].joined(separator: "|")
    }

    var body: some View {
        ZStack {
            if let doubanURL {
                DoubanTrailerPlayerView(
                    url: doubanURL, muted: muted,
                    contentMode: contentMode,
                    onReady: {
                        withAnimation(.easeInOut(duration: 0.6)) {
                            doubanReady = true
                        }
                        notifyPlaying(true)
                    },
                    onFailure: {
                        // 豆瓣直链播不起来，退 TMDB 预告。
                        self.doubanURL = nil
                        doubanReady = false
                        Task { await loadYouTube() }
                    })
                    .opacity(doubanReady ? 1 : 0)
            } else {
                #if canImport(WebKit)
                if isShowing, let youtubeKey {
                    TrailerWebView(
                        youtubeKey: youtubeKey, muted: muted,
                        contentMode: contentMode)
                        .transition(.opacity)
                }
                #endif
            }
        }
        // 明确填满父视图给的区域：发现页给大图区域，
        // 详情页给 16:9 头图框。尺寸不靠子视图自报，
        // 避免播着却没画面。
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .allowsHitTesting(false)
        .task(id: taskID) { await run() }
        .onDisappear { stop() }
    }

    private func run() async {
        guard HeroTrailerPolicy.shouldAutoplay(
            enabled: trailerAutoplay, reduceMotion: reduceMotion,
            isActive: isActive,
            sceneActive: scenePhase == .active) else {
            stop()
            return
        }
        // 查豆瓣预告与看海报的等待并行，
        // 慢了等查到再淡入。
        async let lookup = TrailerLookup.doubanTrailerURL(
            title: title, year: year,
            subjectID: doubanID, subjectType: doubanType)
        try? await Task.sleep(
            for: .milliseconds(posterDelayMilliseconds))
        guard !Task.isCancelled else { return }
        if let url = await lookup, !Task.isCancelled {
            doubanReady = false
            doubanURL = url
            return
        }
        guard !Task.isCancelled else { return }
        await loadYouTube()
    }

    private func loadYouTube() async {
        #if canImport(WebKit)
        guard let key = await TrailerLookup.youtubeKey(
            title: title, year: year, apiKey: tmdbKey),
              !Task.isCancelled else { return }
        youtubeKey = key
        withAnimation(.easeInOut(duration: 0.6)) {
            isShowing = true
        }
        notifyPlaying(true)
        #endif
    }

    private func notifyPlaying(_ playing: Bool) {
        guard notifiedPlaying != playing else { return }
        notifiedPlaying = playing
        onPlayingChange(title, playing)
    }

    private func stop() {
        doubanURL = nil
        doubanReady = false
        isShowing = false
        notifyPlaying(false)
    }
}

/// 顶部大海报预告喇叭键：静音自动播，点一下开声，
/// 再点静音。父视图放在头图右下、轮播圆点上方。
struct HeroTrailerMuteButton: View {
    @Binding var muted: Bool

    var body: some View {
        Button {
            muted.toggle()
        } label: {
            Image(systemName: muted
                  ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(.black.opacity(0.45), in: Circle())
                .overlay(Circle().strokeBorder(
                    .white.opacity(0.35), lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.droplet)
        .accessibilityLabel(muted ? "预告开声" : "预告静音")
    }
}
