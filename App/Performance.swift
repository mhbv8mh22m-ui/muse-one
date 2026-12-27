import Foundation
import ImageIO
import SwiftUI

// MARK: - 性能层（启动 / 滚动 / 海报 / 搜索 / 内存）
// 原则：连接复用、海报只解码到显示尺寸、并发有上限、
// 重复请求合并、慢源不拖住快源。纯逻辑可单测。

/// 全应用共享的 HTTP 会话：连接池复用 + 磁盘/内存 URLCache。
/// 之前 APIClient 每次请求新建 URLSession，TLS/连接全重来、
/// 缓存也攒不下来，是搜索与海报慢的主因之一。
enum SharedHTTP {
    static let cache = URLCache(
        memoryCapacity: min(max(CacheSettings.limitMB / 8, 8), 64)
            * 1024 * 1024,
        diskCapacity: CacheSettings.limitMB * 1024 * 1024,
        diskPath: "muse-http-cache")

    static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.urlCache = cache
        config.requestCachePolicy = .useProtocolCachePolicy
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        config.httpMaximumConnectionsPerHost = 6
        config.waitsForConnectivity = false
        config.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15"
        ]
        return URLSession(configuration: config)
    }()
}

// MARK: 海报加载：降采样 + 内存缓存 + 请求合并 + 并发上限

final class CGImageBox: NSObject {
    let image: CGImage
    init(_ image: CGImage) { self.image = image }
    var cost: Int { image.width * image.height * 4 }
}

enum PosterImageLoader {
    /// 海报墙统一按最高清取图：卡片在 iPad 上可达约
    /// 390pt 宽，Retina 下需要约 1170px 高；1600px
    /// 留足放大/自定义大卡余量，又不把 4K 原图整张
    /// 解进内存。头图铺满屏宽，单独放到 2400px。
    static let wallMaxPixel = 1600
    static let heroMaxPixel = 2400
    /// 选集剧照卡解码上限：卡宽约 260pt，780px 够
    /// Retina；旧版按海报墙 1600 取 TMDB 原图，
    /// 一排剧照几 MB 跟正片抢 4G 带宽、起播更卡
    /// （2026-12-25 真机慢网反馈）。
    static let episodeMaxPixel = 780

    /// 内存缓存按解码后像素计，系统内存紧张时 NSCache
    /// 自动回收；滚动回看命中缓存零网络零解码。
    private static let memoryCache: NSCache<NSString, CGImageBox> = {
        let cache = NSCache<NSString, CGImageBox>()
        cache.totalCostLimit = CacheSettings.posterMemoryMB * 1024 * 1024
        cache.countLimit = max(240, CacheSettings.posterMemoryMB * 4)
        return cache
    }()

    /// 设置里改缓存上限时同步调整海报内存缓存（见 CacheSettings）。
    static func setMemoryLimitMB(_ mb: Int) {
        memoryCache.totalCostLimit = mb * 1024 * 1024
        memoryCache.countLimit = max(240, mb * 4)
    }

    private actor Inflight {
        static let shared = Inflight()
        private var tasks: [String: Task<CGImageBox?, Never>] = [:]
        func task(for key: String,
                  make: @Sendable () -> Task<CGImageBox?, Never>)
            -> Task<CGImageBox?, Never> {
            if let existing = tasks[key] { return existing }
            let created = make()
            tasks[key] = created
            return created
        }
        func finish(_ key: String) { tasks.removeValue(forKey: key) }
    }

    /// 同时下载的海报上限，避免海报墙几十张一起抢带宽/解码。
    private actor Gate {
        static let shared = Gate(limit: 6)
        private var available: Int
        private var waiters: [CheckedContinuation<Void, Never>] = []
        init(limit: Int) { available = limit }
        func acquire() async {
            if available > 0 { available -= 1; return }
            await withCheckedContinuation { waiters.append($0) }
        }
        func release() {
            if waiters.isEmpty { available += 1 }
            else { waiters.removeFirst().resume() }
        }
    }

    /// 各处实际用到的解码尺寸。同一张海报在头图/海报墙/
    /// 小卡之间跨尺寸复用：返回上一页时先拿已有尺寸顶上，
    /// 不再因为尺寸不同重解码闪占位。
    private static let knownSizes = [48, 300, 342, 400, 500, 600, 700,
                                     720, 800, 900, 1600,
                                     1800, 2400]

    static func cached(url: URL, maxPixel: Int) -> CGImage? {
        if let exact = memoryCache.object(
            forKey: cacheKey(url, maxPixel) as NSString) {
            return exact.image
        }
        // 优先够大的最小一张，其次已有最大的。
        for size in knownSizes.filter({ $0 >= maxPixel }) {
            if let hit = memoryCache.object(
                forKey: cacheKey(url, size) as NSString) {
                return hit.image
            }
        }
        for size in knownSizes.filter({ $0 < maxPixel })
            .sorted(by: >) {
            if let hit = memoryCache.object(
                forKey: cacheKey(url, size) as NSString) {
                return hit.image
            }
        }
        return nil
    }

    /// 只认够大的缓存（小图顶帧可以，不能当终图糊着）。
    static func cachedAtLeast(url: URL,
                              maxPixel: Int) -> CGImage? {
        for size in ([maxPixel] + knownSizes)
            .filter({ $0 >= maxPixel }).sorted() {
            if let hit = memoryCache.object(
                forKey: cacheKey(url, size) as NSString) {
                return hit.image
            }
        }
        return nil
    }

    /// 失败负缓存：坏海报链接（404/防盗链）滚动时不再反复重试，
    /// 5 分钟后才再试，避免海报墙被死链拖住、流量白耗。
    private static let failureLock = NSLock()
    private static var failures: [String: Date] = [:]
    static let failureTTL: TimeInterval = 45

    static func isRecentlyFailed(_ cacheKey: String,
                                 now: Date = Date()) -> Bool {
        failureLock.lock(); defer { failureLock.unlock() }
        guard let at = failures[cacheKey] else { return false }
        if now.timeIntervalSince(at) > failureTTL {
            failures.removeValue(forKey: cacheKey)
            return false
        }
        return true
    }

    private static func markFailed(_ cacheKey: String) {
        failureLock.lock(); defer { failureLock.unlock() }
        if failures.count > 600 { failures.removeAll() }
        failures[cacheKey] = Date()
    }

    static func load(url: URL, maxPixel: Int,
                     ignoreFailureCache: Bool = false) async -> CGImage? {
        let cacheKey = cacheKey(url, maxPixel)
        if let hit = cachedAtLeast(url: url, maxPixel: maxPixel) {
            return hit
        }
        if !ignoreFailureCache, isRecentlyFailed(cacheKey) {
            return nil
        }
        // 同一张海报多处同时出现（首页/收藏/搜索）只下一次。
        let task = await Inflight.shared.task(for: cacheKey) {
            Task.detached(priority: .userInitiated) {
                await Gate.shared.acquire()
                let box = await fetchAndDecode(url: url, maxPixel: maxPixel)
                await Gate.shared.release()
                if let box {
                    memoryCache.setObject(box, forKey: cacheKey as NSString,
                                          cost: box.cost)
                } else {
                    markFailed(cacheKey)
                }
                await Inflight.shared.finish(cacheKey)
                return box
            }
        }
        return await task.value?.image
    }

    /// 预取下一屏海报（只暖缓存，不阻塞界面）。
    /// 仅 Wi-Fi 缓存开着且不在 Wi-Fi 时跳过预取省流量；
    /// 界面上真正要看的海报走 load，不受影响。
    static func prefetch(
        urls: [URL],
        maxPixel: Int = PosterImageLoader.wallMaxPixel) {
        let targets = Array(urls.prefix(18))
        Task { @MainActor in
            guard CacheSettings.canCacheNow else { return }
            for url in targets
            where cached(url: url, maxPixel: maxPixel) == nil {
                Task.detached(priority: .utility) {
                    _ = await load(url: url, maxPixel: maxPixel)
                }
            }
        }
    }

    static func clearMemoryCache() {
        memoryCache.removeAllObjects()
        failureLock.lock(); failures.removeAll(); failureLock.unlock()
    }

    private static func key(_ url: URL, _ maxPixel: Int) -> String {
        "\(maxPixel)|\(url.absoluteString)"
    }

    /// 缓存键按实际要下的尺寸地址算：同一张图小卡
    /// 下 w780、大图下原图，互不冒充也不重复占。
    private static func cacheKey(_ url: URL,
                                 _ maxPixel: Int) -> String {
        key(sizedURL(url, maxPixel: maxPixel), maxPixel)
    }

    /// 按解码上限选图床尺寸：TMDB 小卡只下 w780、
    /// 中卡 w1280，海报墙/头图才下原图。旧版一律
    /// 升原图再本地缩小，慢网下剧照/小卡白抢正片
    /// 带宽。其它图床沿用最高清升级。
    static func sizedURL(_ url: URL, maxPixel: Int) -> URL {
        let host = url.host?.lowercased() ?? ""
        if host == "doubanio.com" || host.hasSuffix(".doubanio.com") {
            // 豆瓣小卡只下 s/m 图，不一律升 l 大图：
            // 慢网下整墙 l 图超时后全是占位格。
            var text = url.absoluteString
            let target = maxPixel <= 400 ? "s" : (maxPixel <= 800 ? "m" : "l")
            for known in ["s", "m", "l"] {
                text = text
                    .replacingOccurrences(
                        of: "\(known)_ratio_poster",
                        with: "\(target)_ratio_poster")
                    .replacingOccurrences(
                        of: "/view/photo/\(known)/public/",
                        with: "/view/photo/\(target)/public/")
            }
            return URL(string: text) ?? url
        }
        guard host == "image.tmdb.org" else {
            return highestQualityURL(url)
        }
        let size: String
        switch maxPixel {
        case ...342: size = "w342"
        case ...500: size = "w500"
        case ...780: size = "w780"
        case ...1280: size = "w1280"
        default: return highestQualityURL(url)
        }
        var text = url.absoluteString
        for known in ["w92", "w154", "w185", "w342", "w500",
                      "w780", "w1280", "h632", "original"] {
            text = text.replacingOccurrences(
                of: "/t/p/\(known)/", with: "/t/p/\(size)/")
        }
        return URL(string: text) ?? url
    }

    /// 豆瓣图床防盗链：不带 Referer 直接 418（真机实测发现页
    /// 海报全不出来，2026-12-22），带 movie.douban.com 才给图。
    static func referer(for url: URL) -> String? {
        let host = url.host?.lowercased() ?? ""
        if host == "doubanio.com" || host.hasSuffix(".doubanio.com") {
            return "https://movie.douban.com/"
        }
        return nil
    }

    /// 把已知图床的缩略图地址换成最高清原图地址。
    /// 只认明确的尺寸路径，不乱改带签名的任意 URL；
    /// 升级地址若不存在，fetchAndDecode 会回退原地址，
    /// 所以不会因为换大图反而没海报。
    static func highestQualityURL(_ url: URL) -> URL {
        let host = url.host?.lowercased() ?? ""
        var text = url.absoluteString

        if host == "image.tmdb.org" {
            // /t/p/w500/...、/t/p/w1280/... -> /t/p/original/...
            let sizes = ["w92", "w154", "w185", "w342", "w500",
                         "w780", "w1280", "h632"]
            for size in sizes {
                text = text.replacingOccurrences(
                    of: "/t/p/\(size)/", with: "/t/p/original/")
            }
        } else if host == "doubanio.com"
                    || host.hasSuffix(".doubanio.com") {
            // 豆瓣 s=270px、m=540px，l 为大图。
            text = text
                .replacingOccurrences(of: "s_ratio_poster",
                                      with: "l_ratio_poster")
                .replacingOccurrences(of: "m_ratio_poster",
                                      with: "l_ratio_poster")
                .replacingOccurrences(of: "/view/photo/s/public/",
                                      with: "/view/photo/l/public/")
                .replacingOccurrences(of: "/view/photo/m/public/",
                                      with: "/view/photo/l/public/")
        } else if host == "lain.bgm.tv" {
            text = text
                .replacingOccurrences(of: "/pic/cover/s/",
                                      with: "/pic/cover/l/")
                .replacingOccurrences(of: "/pic/cover/m/",
                                      with: "/pic/cover/l/")
                .replacingOccurrences(of: "/pic/cover/c/",
                                      with: "/pic/cover/l/")
        } else if host.hasSuffix(".mzstatic.com") {
            // Apple artwork: 100x100bb.jpg -> 1600x1600bb.jpg。
            if let regex = try? NSRegularExpression(
                pattern: #"/\d+x\d+(bb|-\d+)?\.(jpg|png)$"#) {
                let range = NSRange(text.startIndex..., in: text)
                text = regex.stringByReplacingMatches(
                    in: text, range: range,
                    withTemplate: "/1600x1600bb.$2")
            }
        } else if host == "upload.wikimedia.org",
                  text.contains("/thumb/") {
            // .../thumb/a/ab/File.jpg/320px-File.jpg
            // -> .../a/ab/File.jpg（原图）。
            var parts = text.components(separatedBy: "/thumb/")
            if parts.count == 2 {
                var tail = parts[1].split(separator: "/")
                    .map(String.init)
                if tail.count >= 4 { tail.removeLast() }
                parts[1] = tail.joined(separator: "/")
                text = parts.joined(separator: "/")
            }
        }
        return URL(string: text) ?? url
    }

    /// 先试按需尺寸地址，失败再试源给的原地址。
    static func candidateURLs(for url: URL,
                              maxPixel: Int = wallMaxPixel)
        -> [URL] {
        let sized = sizedURL(url, maxPixel: maxPixel)
        return sized == url ? [url] : [sized, url]
    }

    private static func fetchAndDecode(url: URL,
                                       maxPixel: Int) async -> CGImageBox? {
        for candidate in candidateURLs(for: url, maxPixel: maxPixel) {
            if let box = await fetchOnce(url: candidate,
                                         maxPixel: maxPixel,
                                         ignoreCache: false) {
                return box
            }
            // 旧版无 Referer 时 418 可能已进 URLCache，缓存键只有 URL、
            // 不看请求头，不绕缓存会一直拿旧的失败响应。绕缓存重试一次。
            if referer(for: candidate) != nil,
               let box = await fetchOnce(url: candidate,
                                         maxPixel: maxPixel,
                                         ignoreCache: true) {
                return box
            }
        }
        return nil
    }

    private static func fetchOnce(url: URL, maxPixel: Int,
                                  ignoreCache: Bool) async -> CGImageBox? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        // 海报基本不变：优先用缓存，省流量也秒开。
        request.cachePolicy = ignoreCache
            ? .reloadIgnoringLocalCacheData
            : .returnCacheDataElseLoad
        if let referer = referer(for: url) {
            request.setValue(referer, forHTTPHeaderField: "Referer")
        }
        guard let (data, response) = try? await SharedHTTP.session
            .data(for: request),
            (response as? HTTPURLResponse).map({
                (200..<300).contains($0.statusCode)
            }) ?? true,
            let image = downsample(data: data, maxPixel: maxPixel)
        else { return nil }
        return CGImageBox(image)
    }

    /// 按海报墙最高清上限解码：原图再大也只解到
    /// maxPixel，避免 4K 海报整张进内存拖慢滚动；
    /// 1600px 对 iPad 大卡和自定义放大都够 Retina。
    static func downsample(data: Data, maxPixel: Int) -> CGImage? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData,
                                                       options)
        else { return nil }
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(64, maxPixel),
        ]
        return CGImageSourceCreateThumbnailAtIndex(
            source, 0, thumbOptions as CFDictionary)
    }
}

/// AsyncImage 的缓存版替身：签名一致，命中内存缓存时首帧
/// 就有图（无占位闪烁），滚动复用零重复下载/解码。
struct CachedPosterImage<Content: View, Placeholder: View>: View {
    let url: URL?
    var maxPixel: Int = PosterImageLoader.wallMaxPixel
    @ViewBuilder var content: (Image) -> Content
    @ViewBuilder var placeholder: () -> Placeholder
    @State private var loaded: CGImage?
    @State private var loadedKey = ""

    private var taskKey: String {
        "\(url?.absoluteString ?? "")|\(maxPixel)"
    }

    var body: some View {
        Group {
            if let image = (loadedKey == taskKey
                            ? loaded : nil) ?? url.flatMap({
                PosterImageLoader.cached(url: $0, maxPixel: maxPixel)
            }) {
                content(Image(decorative: image, scale: 1)
                    .interpolation(.high))
            } else {
                placeholder()
            }
        }
        .task(id: taskKey) {
            guard let url else { loaded = nil; loadedKey = ""; return }
            // 单元格复用换了海报：先清掉上一张，绝不串图闪现。
            if loadedKey != taskKey { loaded = nil }
            loadedKey = taskKey
            if let hit = PosterImageLoader.cachedAtLeast(
                url: url, maxPixel: maxPixel) {
                loaded = hit
                return
            }
            loaded = await PosterImageLoader.load(url: url,
                                                  maxPixel: maxPixel)
            // 慢网一次超时不该整墙占位到底：
            // 隔几秒绕过失败负缓存再试一次。
            if loaded == nil, !Task.isCancelled {
                try? await Task.sleep(
                    nanoseconds: 2_500_000_000)
                guard !Task.isCancelled,
                      loadedKey == taskKey else { return }
                loaded = await PosterImageLoader.load(
                    url: url, maxPixel: maxPixel,
                    ignoreFailureCache: true)
            }
        }
    }
}

// MARK: 搜索：限流并发 + 增量去重 + 截止时间 + 精确命中早退

/// 片名精确匹配：发现页点海报找片源时只认同名，
/// 不把续集、蹭名、解说预告一股脑塞进来。
/// 归一化只抹掉不影响「是不是同一部」的差异：
/// 空格标点、繁简、全半角、括号标注（年份/国语）、
/// 画质语言后缀、季数写法（第二季 = 2 = S02，第一季可省）。
/// 片名本体多一个字少一个字都算不符。
enum TitleMatch {
    static func normalized(_ raw: String) -> String {
        var s = raw.lowercased()
        if let simplified = s.applyingTransform(
            StringTransform(rawValue: "Hant-Hans"), reverse: false) {
            s = simplified
        }
        s = s.folding(options: [.widthInsensitive,
                                .diacriticInsensitive], locale: nil)
        s = removingBracketed(s)
        s = canonicalSeasons(s)
        // 只留字母数字（含汉字），空格标点全去掉：
        // 「蜘蛛侠：英雄无归」=「蜘蛛侠 英雄无归」。
        var t = String(String.UnicodeScalarView(
            s.unicodeScalars.filter {
                CharacterSet.alphanumerics.contains($0)
            }))
        t = strippingEpisodeTail(t)
        // 尾巴上的年份标注：「流浪地球2019」=「流浪地球」；
        // 本体太短时不剥，免得把《2012》剥没了。
        if t.count > 6, let tail = Int(t.suffix(4)),
           (1900...2099).contains(tail) {
            t = String(t.dropLast(4))
        }
        // 画质/语言/版本后缀反复剥：「片名国语HD」=「片名」。
        // 预告/花絮/解说不在表里，那是别的视频，不能算同名。
        let suffixes = ["未删减版", "导演剪辑版", "完整版",
                        "国语版", "粤语版", "中字版", "双字版",
                        "高清版", "蓝光版", "修复版", "重制版",
                        "抢先版", "国语", "粤语", "中字", "双字",
                        "高清", "蓝光", "完结", "连载",
                        "1080p", "720p", "2160p", "webdl",
                        "4k", "hd", "bd", "dvd"]
        var stripped = true
        while stripped {
            stripped = false
            for suffix in suffixes
            where t.count > suffix.count && t.hasSuffix(suffix) {
                t = String(t.dropLast(suffix.count))
                stripped = true
            }
        }
        return t
    }

    /// 是不是同一部：归一化后完全相等才算。
    static func isExact(title: String, keyword: String) -> Bool {
        let a = normalized(title)
        return !a.isEmpty && a == normalized(keyword)
    }

    /// 相关但不完全同名（续集、带副标题等），
    /// 只在精确找不到时兜底展示，不和同名混排。
    static func isRelated(title: String, keyword: String) -> Bool {
        let a = normalized(title)
        let b = normalized(keyword)
        guard a.count >= 2, b.count >= 2, a != b else { return false }
        return a.contains(b) || b.contains(a)
    }

    /// 去掉括号标注整段：「[国语]片名(2019)」→「片名」。
    private static func removingBracketed(_ s: String) -> String {
        var out = ""
        var depth = 0
        for ch in s {
            // 《》是书名号，里面是片名本体，不能当标注去掉。
            if "([{【（".contains(ch) {
                depth += 1
            } else if ")]}】）".contains(ch) {
                depth = max(0, depth - 1)
            } else if depth == 0 {
                out.append(ch)
            }
        }
        return out
    }

    /// 季/部写法统一成数字：「第二季」「第2季」「S02」→「2」，
    /// 第一季/第1部直接省掉（源里第一季常不写季数）。
    private static func canonicalSeasons(_ s: String) -> String {
        var result = s
        let patterns = [
            "第([0-9]+|[一二三四五六七八九十]+)[季部]",
            "(?<![a-z])s0*([0-9]+)(?![0-9])",
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(
                pattern: pattern) else { continue }
            let matches = regex.matches(
                in: result,
                range: NSRange(result.startIndex..., in: result))
            for match in matches.reversed() {
                guard let whole = Range(match.range, in: result),
                      let group = Range(match.range(at: 1),
                                        in: result),
                      let number = seasonNumber(
                        String(result[group])) else { continue }
                result.replaceSubrange(
                    whole, with: number <= 1 ? "" : "\(number)")
            }
        }
        return result
    }

    private static func seasonNumber(_ raw: String) -> Int? {
        if let value = Int(raw) { return value }
        let digits: [Character: Int] = [
            "一": 1, "二": 2, "三": 3, "四": 4, "五": 5,
            "六": 6, "七": 7, "八": 8, "九": 9,
        ]
        if raw == "十" { return 10 }
        if raw.hasPrefix("十"), raw.count == 2,
           let ones = digits[raw.last!] { return 10 + ones }
        if raw.hasSuffix("十"), raw.count == 2,
           let tens = digits[raw.first!] { return tens * 10 }
        if raw.count == 3, raw.contains("十") {
            let parts = raw.split(separator: "十")
            if parts.count == 2,
               let tens = digits[parts[0].first!],
               let ones = digits[parts[1].first!] {
                return tens * 10 + ones
            }
        }
        return raw.count == 1 ? digits[raw.first!] : nil
    }

    /// 集数尾巴：「更新至12集」「全24集」「第12集」不算片名本体。
    private static func strippingEpisodeTail(_ t: String) -> String {
        guard let regex = try? NSRegularExpression(
            pattern: "(更新至|更新到|全|第)?[0-9]+集$") else {
            return t
        }
        let range = NSRange(t.startIndex..., in: t)
        guard let match = regex.firstMatch(in: t, range: range),
              let whole = Range(match.range, in: t),
              whole.lowerBound != t.startIndex else { return t }
        return String(t[..<whole.lowerBound])
    }
}

/// 全自动选片源（发现页点海报/找片源）：不用用户在一墙
/// 同名海报里自己挑，按「响应速度 + 画质 + 完整度」综合
/// 打分排序，最快最好的自动排第一直接显示，点开才看
/// 全部片源列表。速度是这次搜索每个源的真实响应耗时，
/// 画质只认源自己写的标注（4K/1080P/蓝光/HD/抢先版），
/// 没标注不编造、给中性分；抢先/枪版再快也压下去。
enum AutoSourcePicker {
    static func ranked(_ items: [VodItem],
                       elapsedBySiteKey: [String: Double] = [:])
        -> [VodItem] {
        items.sorted { a, b in
            let sa = score(a, elapsed: elapsedBySiteKey[a.siteKey])
            let sb = score(b, elapsed: elapsedBySiteKey[b.siteKey])
            if sa != sb { return sa > sb }
            let ea = elapsedBySiteKey[a.siteKey] ?? .infinity
            let eb = elapsedBySiteKey[b.siteKey] ?? .infinity
            if ea != eb { return ea < eb }
            return a.siteName < b.siteName
        }
    }

    static func best(_ items: [VodItem],
                     elapsedBySiteKey: [String: Double] = [:])
        -> VodItem? {
        ranked(items, elapsedBySiteKey: elapsedBySiteKey).first
    }

    static func score(_ item: VodItem, elapsed: Double?) -> Double {
        qualityPoints(item) + completenessPoints(item)
            + speedPoints(elapsed)
    }

    private static func qualityPoints(_ item: VodItem) -> Double {
        let text = qualityText(item)
        // 抢先/枪版画质差，再快也不能当「最好」推荐。
        if ["抢先", "枪版", "tc版", "ts版", "偷拍"]
            .contains(where: text.contains) { return 2 }
        if text.contains("4k") || text.contains("2160") { return 50 }
        if text.contains("1080") || text.contains("蓝光")
            || text.contains("bluray") { return 42 }
        if text.contains("720") { return 32 }
        if text.contains("hd") || text.contains("高清") { return 28 }
        return 18
    }

    private static func completenessPoints(_ item: VodItem) -> Double {
        var points = 0.0
        let remarks = item.remarks ?? ""
        if remarks.contains("完结") || remarks.contains("全集")
            || remarks.contains("全") && remarks.contains("集") {
            points += 15
        } else if remarks.contains("更新") {
            points += 8
        }
        let groups = item.episodeGroups
        if !groups.isEmpty {
            // 已带播放地址、线路越多越稳；搜索结果没带地址
            // 时给中性分，不冤枉还没拉详情的源。
            points += 10 + min(5, Double(groups.count))
        } else {
            points += 6
        }
        if let score = item.score.flatMap(Double.init), score > 0 {
            points += min(5, score / 2)
        }
        if let pic = item.pic, !pic.isEmpty { points += 3 }
        return points
    }

    private static func speedPoints(_ elapsed: Double?) -> Double {
        guard let elapsed else { return 12 }
        switch elapsed {
        case ..<0.5: return 30
        case ..<1: return 26
        case ..<2: return 20
        case ..<4: return 14
        case ..<8: return 8
        default: return 3
        }
    }

    private static func qualityText(_ item: VodItem) -> String {
        [item.title, item.remarks ?? "", item.typeName ?? ""]
            .joined(separator: " ").lowercased()
    }

    /// 源自己标注的画质，没标注返回 nil 不编造。
    static func qualityLabel(_ item: VodItem) -> String? {
        let text = qualityText(item)
        if text.contains("抢先") { return "抢先版" }
        if text.contains("4k") || text.contains("2160") { return "4K" }
        if text.contains("1080") { return "1080P" }
        if text.contains("蓝光") || text.contains("bluray") {
            return "蓝光"
        }
        if text.contains("720") { return "720P" }
        if text.contains("hd") || text.contains("高清") { return "高清" }
        return nil
    }

    /// 片源列表只显示名称和分辨率：分辨率只认源标注的
    /// 数字档（4K/1080P/720P/480P），蓝光/高清这类
    /// 不是分辨率的字不显示，没标注返回 nil 不编造。
    static func resolutionLabel(_ item: VodItem) -> String? {
        let text = qualityText(item)
        if text.contains("4k") || text.contains("2160") {
            return "4K"
        }
        if text.contains("1080") { return "1080P" }
        if text.contains("720") { return "720P" }
        if text.contains("480") { return "480P" }
        return nil
    }

    /// 线路分辨率标：只认线路名/地址/备注里
    /// 真写了的档位（4K/2K/1080P/720P/480P/
    /// 360P），按传入顺序优先线路自身信息，
    /// 没有返回 nil 不编造。数字档要求带 p 或
    /// 分隔符，免得地址里的随机数字误判。
    static func lineResolutionLabel(
        _ texts: [String]) -> String? {
        for raw in texts {
            let text = raw.lowercased()
            if text.contains("4k") || text.contains("2160") {
                return "4K"
            }
            if text.contains("2k") || text.contains("1440") {
                return "2K"
            }
            for (token, label) in [("1080", "1080P"),
                                   ("720", "720P"),
                                   ("576", "576P"),
                                   ("480", "480P"),
                                   ("360", "360P")] {
                if text.contains(token + "p")
                    || text.contains(token + "_")
                    || text.contains(token + "-")
                    || text.contains(token + "/")
                    || text.contains("/" + token)
                    || text.contains(" " + token)
                    || text == token {
                    return label
                }
            }
        }
        return nil
    }

    static func speedLabel(_ elapsed: Double?) -> String? {
        guard let elapsed else { return nil }
        if elapsed < 1 {
            return "响应 \(Int((elapsed * 1000).rounded()))ms"
        }
        return String(format: "响应 %.1f秒", elapsed)
    }

    /// 推荐理由一行：响应速度 · 画质 · 更新状态，
    /// 有什么写什么，没有的不凑。
    static func reason(_ item: VodItem, elapsed: Double?) -> String {
        var parts: [String] = []
        if let speed = speedLabel(elapsed) { parts.append(speed) }
        if let quality = qualityLabel(item) { parts.append(quality) }
        if let remarks = item.remarks, !remarks.isEmpty,
           remarks != qualityLabel(item) {
            parts.append(remarks)
        }
        return parts.joined(separator: " · ")
    }
}


/// 搜源分波策略（2026-12-26 对照参考视频）：人家只先搜
/// 前 30 个源、结果先露选集，不是一上来 75 个全冲。
/// 我们旧版全部源一起开、蜂窝上 32+10 路互相抢带宽，
/// 看着就慢。改成：置顶/自定义顺序优先，其次上次真搜到
/// 同名且快的源；第一波最多 30 个（保底留插件名额，
/// 4K 常在插件源里），同名攒够 8 个就停，不够才搜其余。
enum SourceSearchPolicy {
    static let firstWaveLimit = 30
    static let enoughExactToSkipRest = 8
    static let reservedPluginSlots = 6

    static func lanes(expensiveNetwork: Bool)
        -> (cms: Int, plugin: Int) {
        expensiveNetwork ? (12, 4) : (32, 10)
    }

    static func ordered(
        _ sites: [Site], priorityKeys: [String] = [],
        records: [String: SourceSearchMemory.Record] = [:]
    ) -> [Site] {
        var seenPriority = Set<String>()
        let uniquePriority = priorityKeys.filter {
            seenPriority.insert($0).inserted
        }
        let priority = Dictionary(uniqueKeysWithValues:
            uniquePriority.enumerated()
                .map { ($0.element, $0.offset) })
        return sites.enumerated().sorted { a, b in
            let pa = priority[a.element.key] ?? Int.max
            let pb = priority[b.element.key] ?? Int.max
            if pa != pb { return pa < pb }
            let ra = records[a.element.key]
            let rb = records[b.element.key]
            let ba = bucket(ra), bb = bucket(rb)
            if ba != bb { return ba < bb }
            let ea = ra?.elapsed ?? .infinity
            let eb = rb?.elapsed ?? .infinity
            if ea != eb { return ea < eb }
            return a.offset < b.offset
        }.map(\.element)
    }

    private static func bucket(
        _ record: SourceSearchMemory.Record?) -> Int {
        guard let record else { return 2 }
        if record.exactFound { return 0 }
        return record.responded ? 1 : 3
    }

    /// 第一波：最多 30 个；插件源保底 6 个名额，
    /// 免得快 CMS 把带 4K 的插件源全挤出第一波。
    static func firstWave(
        _ ordered: [Site], priorityKeys: [String] = []
    ) -> [Site] {
        guard ordered.count > firstWaveLimit else { return ordered }
        var selected = Array(ordered.prefix(firstWaveLimit))
        let priority = Set(priorityKeys)
        let wantPlugins = min(reservedPluginSlots,
                              ordered.filter(\.isPlugin).count)
        var pluginCount = selected.filter(\.isPlugin).count
        if pluginCount < wantPlugins {
            let selectedKeys = Set(selected.map(\.key))
            for candidate in ordered
            where candidate.isPlugin
                && !selectedKeys.contains(candidate.key) {
                guard pluginCount < wantPlugins,
                      let replaceIndex = selected.lastIndex(where: {
                          !$0.isPlugin
                              && !priority.contains($0.key)
                      }) else { break }
                selected[replaceIndex] = candidate
                pluginCount += 1
            }
        }
        // 换入的插件按原排序位置站队，不打乱优先级。
        let rank = Dictionary(uniqueKeysWithValues:
            ordered.enumerated().map { ($0.element.key, $0.offset) })
        return selected.sorted {
            (rank[$0.key] ?? .max) < (rank[$1.key] ?? .max)
        }
    }

    static func waves(
        _ sites: [Site], priorityKeys: [String] = [],
        records: [String: SourceSearchMemory.Record] = [:]
    ) -> (first: [Site], rest: [Site]) {
        let ordered = ordered(sites, priorityKeys: priorityKeys,
                              records: records)
        let first = firstWave(ordered, priorityKeys: priorityKeys)
        let firstKeys = Set(first.map(\.key))
        return (first, ordered.filter { !firstKeys.contains($0.key) })
    }
}

/// 上次搜源的真实成绩：哪个源真搜到同名、用时多少，
/// 记下来下次排前面。只记速度与是否命中，不记片名。
enum SourceSearchMemory {
    struct Record: Codable, Equatable {
        var elapsed: Double
        var exactFound: Bool
        var responded: Bool
        var updatedAt: Double
    }

    static let defaultsKey = "sourceSearchMemoryV1"
    private static let lock = NSLock()

    static func load() -> [String: Record] {
        guard let data = UserDefaults.standard
            .data(forKey: defaultsKey),
              let records = try? JSONDecoder()
                .decode([String: Record].self, from: data)
        else { return [:] }
        return records
    }

    static func record(siteKey: String, elapsed: Double,
                       exactFound: Bool, responded: Bool) {
        lock.lock(); defer { lock.unlock() }
        var records = load()
        records[siteKey] = Record(
            elapsed: elapsed, exactFound: exactFound,
            responded: responded,
            updatedAt: Date().timeIntervalSince1970)
        // 只留最近 400 个源，旧成绩不无限涨。
        if records.count > 400 {
            let keep = records.sorted {
                $0.value.updatedAt > $1.value.updatedAt
            }.prefix(400)
            records = Dictionary(uniqueKeysWithValues:
                keep.map { ($0.key, $0.value) })
        }
        if let data = try? JSONEncoder().encode(records) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
    }
}

final class SearchRaceBox: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation:
        CheckedContinuation<[VodItem], Never>?
    private var tasks: [Task<Void, Never>] = []
    init(_ continuation:
         CheckedContinuation<[VodItem], Never>) {
        self.continuation = continuation
    }
    func add(_ task: Task<Void, Never>) {
        lock.lock()
        if continuation == nil {
            lock.unlock()
            task.cancel()
            return
        }
        tasks.append(task)
        lock.unlock()
    }
    func finish(_ value: [VodItem]) {
        lock.lock()
        let cont = continuation
        continuation = nil
        let pending = tasks
        tasks = []
        lock.unlock()
        guard let cont else { return }
        pending.forEach { $0.cancel() }
        cont.resume(returning: value)
    }
}

enum SearchEngine {
    /// 分道并发：CMS 是普通 HTTP 请求，便宜，32 路一起查；
    /// 插件源要跑 JS/网关，10 路封顶别把网关和本机压爆。
    /// 旧版不分道总共只有 6 路，99 个源排队查，
    /// 前面几个慢插件源就能把整排找源拖几十秒。
    static let cmsConcurrent = 32
    static let pluginConcurrent = 10
    static let maxConcurrent = cmsConcurrent + pluginConcurrent
    static let resultCap = 300
    /// 单源搜索超时：找源是广撒网，单个源超过这个时间
    /// 直接放弃换下一个，不等它自己的 90 秒网关超时。
    static let cmsTimeoutSeconds: Double = 5
    static let pluginTimeoutSeconds: Double = 6

    private static func laneCap(
        _ site: Site, expensiveNetwork: Bool = false) -> Int {
        let lanes = SourceSearchPolicy.lanes(
            expensiveNetwork: expensiveNetwork)
        return site.isPlugin ? lanes.plugin : lanes.cms
    }

    private static func timeoutSeconds(_ site: Site) -> Double {
        site.isPlugin ? pluginTimeoutSeconds : cmsTimeoutSeconds
    }

    /// 同一源在多个仓里重复出现（api+ext+jar 全同）只查一次：
    /// 多仓时重复源能占掉一半并发，查回来还是同一批结果。
    private static func deduped(_ sites: [Site]) -> [Site] {
        var seen = Set<String>()
        return sites.filter { site in
            seen.insert(site.api + "|" + (site.ext ?? "")
                        + "|" + (site.jar ?? "")).inserted
        }
    }

    /// 有 JAR/Python 插件源时先并行唤醒网关：免费网关
    /// 休眠唤醒要几十秒，CMS 道先出结果的同时把网关叫醒，
    /// 插件道排到时不用再干等唤醒。
    private static func warmGatewayIfNeeded(_ sites: [Site]) {
        guard sites.contains(where: {
            $0.isJarPlugin || $0.isPythonPlugin
        }) else { return }
        Task.detached { await JarPluginEngine.warmGateway() }
    }

    /// 单源超时竞速：非结构化，先到先走。
    /// 旧版任务组超时后仍等输家收尾才退出，
    /// 插件 JS/网关不响应取消，慢源占着并发道
    /// 几十秒，快源排队——搜源看着卡的主因。
    private static func fetchWithTimeout(
        site: Site, keyword: String,
        fetcher: @escaping @Sendable (Site, String) async -> [VodItem]
    ) async -> [VodItem] {
        let limit = timeoutSeconds(site)
        return await withCheckedContinuation { continuation in
            let box = SearchRaceBox(continuation)
            box.add(Task {
                box.finish(await fetcher(site, keyword))
            })
            box.add(Task {
                try? await Task.sleep(
                    for: .milliseconds(Int(limit * 1000)))
                box.finish([])
            })
        }
    }

    /// 流式搜索：每批结果一回来就回调（界面先出图），
    /// 增量去重 O(n)；到截止时间或精确命中足够多就停，
    /// 不等最慢的源。fetcher 可注入便于单测。
    @MainActor
    static func search(
        sites: [Site], keyword: String,
        deadlineSeconds: Double = 12,
        earlyExactCount: Int = 0,
        fetcher: @escaping @Sendable (Site, String) async -> [VodItem] = {
            (try? await APIClient.search(site: $0, keyword: $1)) ?? []
        },
        onBatch: @MainActor ([VodItem]) -> Void = { _ in }
    ) async -> [VodItem] {
        let searchable = deduped(sites.filter { $0.searchable != 0 })
        let expensiveNetwork = CacheSettings.isExpensiveNetwork
        warmGatewayIfNeeded(searchable)
        guard !searchable.isEmpty else { return [] }
        var results: [VodItem] = []
        var seen = Set<String>()
        var exact = 0
        var pending = searchable
        var inFlightCMS = 0
        var inFlightPlugin = 0

        // 截止哨兵：到点必停。旧版只在有源返回时才查截止，
        // 全部源都挂着时要等各自超时（网关 90 秒）才停。
        await withTaskGroup(of: (Site?, [VodItem]).self) { group in
            func enqueueReady() {
                var index = 0
                while index < pending.count {
                    let site = pending[index]
                    let inFlight = site.isPlugin
                        ? inFlightPlugin : inFlightCMS
                    guard inFlight < laneCap(site, expensiveNetwork: expensiveNetwork) else {
                        index += 1
                        continue
                    }
                    pending.remove(at: index)
                    if site.isPlugin {
                        inFlightPlugin += 1
                    } else {
                        inFlightCMS += 1
                    }
                    group.addTask {
                        let items = await fetchWithTimeout(
                            site: site, keyword: keyword,
                            fetcher: fetcher)
                        return (site, items)
                    }
                }
            }
            group.addTask {
                try? await Task.sleep(
                    for: .milliseconds(Int(deadlineSeconds * 1000)))
                return (nil, [])
            }
            enqueueReady()
            for await (site, batch) in group {
                guard let site else {
                    group.cancelAll()
                    break
                }
                if site.isPlugin {
                    inFlightPlugin -= 1
                } else {
                    inFlightCMS -= 1
                }
                if Task.isCancelled { group.cancelAll(); break }
                let fresh = batch.filter { seen.insert($0.id).inserted }
                if !fresh.isEmpty {
                    results += fresh
                    exact += fresh.filter { $0.title == keyword }.count
                    onBatch(Array(results.prefix(resultCap)))
                }
                let enoughExact = earlyExactCount > 0
                    && exact >= earlyExactCount
                if enoughExact || results.count >= resultCap {
                    group.cancelAll()
                    break
                }
                enqueueReady()
            }
        }
        return Array(results.prefix(resultCap))
    }

    /// 精确片名优先、同名最多留两个源（助手回复不刷屏）。
    static func ranked(_ items: [VodItem], keyword: String) -> [VodItem] {
        let sorted = items.sorted { rank($0, keyword) < rank($1, keyword) }
        var perTitle: [String: Int] = [:]
        return sorted.filter { item in
            let key = TitleMatch.normalized(item.title)
            perTitle[key, default: 0] += 1
            return perTitle[key, default: 0] <= 2
        }
    }

    private static func rank(_ item: VodItem, _ keyword: String) -> Int {
        if TitleMatch.isExact(title: item.title, keyword: keyword) {
            return 0
        }
        if TitleMatch.isRelated(title: item.title, keyword: keyword) {
            return 1
        }
        return 2
    }

    /// 精确找片源（发现页点海报）：各源返回的模糊结果先过
    /// 片名精确匹配，同名才进 exact；续集/带副标题等相关
    /// 结果单独放 related 兜底，完全不符的直接丢掉，
    /// 不占结果上限、也不刷屏。同名攒够就早退不等慢源。
    @MainActor
    static func searchPrecise(
        sites: [Site], title: String,
        deadlineSeconds: Double = 12,
        earlyExactCount: Int = 20,
        skipRestWhenEnough: Bool = true,
        prioritySiteKeys: [String] = [],
        expensiveNetwork: Bool? = nil,
        learnedRecords: [String: SourceSearchMemory.Record]? = nil,
        fetcher: @escaping @Sendable (Site, String) async -> [VodItem] = {
            (try? await APIClient.search(site: $0, keyword: $1)) ?? []
        },
        onProgress: @MainActor (Int, Int, Int) -> Void
            = { _, _, _ in },
        onBatch: @MainActor ([VodItem], [VodItem],
                             [String: Double]) -> Void = { _, _, _ in }
    ) async -> (exact: [VodItem], related: [VodItem],
                elapsedBySiteKey: [String: Double]) {
        let searchable = deduped(sites.filter { $0.searchable != 0 })
        let expensiveNetwork = expensiveNetwork
            ?? CacheSettings.isExpensiveNetwork
        // 分波：先搜最可能出片的前 30 个，同名够了就停；
        // 不够才把其余源放进来。网关只在第一波有插件源
        // 时才唤醒，不为用不上的插件白占带宽。
        let waves = SourceSearchPolicy.waves(
            searchable, priorityKeys: prioritySiteKeys,
            records: learnedRecords ?? SourceSearchMemory.load())
        warmGatewayIfNeeded(waves.first)
        guard !searchable.isEmpty else { return ([], [], [:]) }
        var exact: [VodItem] = []
        var related: [VodItem] = []
        var elapsedBySiteKey: [String: Double] = [:]
        var seen = Set<String>()
        var pending = waves.first
        var rest = waves.rest
        var searchedCount = 0
        let totalCount = searchable.count
        onProgress(0, totalCount, 0)
        var inFlightCMS = 0
        var inFlightPlugin = 0

        // 每批带回这个源的真实响应耗时，全自动选片源
        // 按速度+画质排序就靠它，不拿到达顺序冒充测速。
        await withTaskGroup(
            of: (Site?, Double, [VodItem]).self) { group in
            func enqueueReady() {
                var index = 0
                while index < pending.count {
                    let site = pending[index]
                    let inFlight = site.isPlugin
                        ? inFlightPlugin : inFlightCMS
                    guard inFlight < laneCap(site, expensiveNetwork: expensiveNetwork) else {
                        index += 1
                        continue
                    }
                    pending.remove(at: index)
                    if site.isPlugin {
                        inFlightPlugin += 1
                    } else {
                        inFlightCMS += 1
                    }
                    group.addTask {
                        let start = Date()
                        let items = await fetchWithTimeout(
                            site: site, keyword: title,
                            fetcher: fetcher)
                        return (site,
                                Date().timeIntervalSince(start), items)
                    }
                }
            }
            // 截止哨兵到点硬停，不等挂死的源自己超时。
            group.addTask {
                try? await Task.sleep(
                    for: .milliseconds(Int(deadlineSeconds * 1000)))
                return (nil, deadlineSeconds, [])
            }
            enqueueReady()
            for await (site, elapsed, batch) in group {
                guard let site else {
                    group.cancelAll()
                    break
                }
                if site.isPlugin {
                    inFlightPlugin -= 1
                } else {
                    inFlightCMS -= 1
                }
                elapsedBySiteKey[site.key] = elapsed
                if learnedRecords == nil {
                    SourceSearchMemory.record(
                        siteKey: site.key, elapsed: elapsed,
                        exactFound: batch.contains {
                            TitleMatch.isExact(
                                title: $0.title, keyword: title)
                        },
                        responded: elapsed
                            < timeoutSeconds(site) - 0.05)
                }
                searchedCount += 1
                onProgress(searchedCount, totalCount,
                           exact.count)
                if Task.isCancelled { group.cancelAll(); break }
                var changed = false
                for item in batch where seen.insert(item.id).inserted {
                    if TitleMatch.isExact(title: item.title,
                                          keyword: title) {
                        if exact.count < resultCap {
                            exact.append(item)
                            changed = true
                        }
                    } else if related.count < 60,
                              TitleMatch.isRelated(title: item.title,
                                                   keyword: title) {
                        related.append(item)
                        changed = true
                    }
                }
                if changed { onBatch(exact, related, elapsedBySiteKey) }
                onProgress(searchedCount, totalCount,
                           exact.count)
                if exact.count >= earlyExactCount {
                    group.cancelAll()
                    break
                }
                // 第一波跑完：同名够 8 个直接收工，
                // 不再搜其余几十个源抢带宽；不够才放行第二波。
                if pending.isEmpty, inFlightCMS == 0,
                   inFlightPlugin == 0, !rest.isEmpty {
                    if skipRestWhenEnough,
                       exact.count
                        >= SourceSearchPolicy
                            .enoughExactToSkipRest {
                        group.cancelAll()
                        break
                    }
                    pending = rest
                    rest = []
                    warmGatewayIfNeeded(pending)
                }
                enqueueReady()
            }
        }
        onProgress(searchedCount, totalCount, exact.count)
        return (exact, ranked(related, keyword: title),
                elapsedBySiteKey)
    }
}

// MARK: 字幕二分查找（原线性扫描每 5 秒一遍全表）

enum CueLookup {
    static func text<C>(in cues: [C], at seconds: Double,
                        start: (C) -> Double,
                        end: (C) -> Double,
                        text: (C) -> String) -> String {
        var low = 0, high = cues.count - 1, candidate: C?
        while low <= high {
            let mid = (low + high) / 2
            if start(cues[mid]) <= seconds {
                candidate = cues[mid]
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        guard let candidate, seconds <= end(candidate) else { return "" }
        return text(candidate)
    }
}
