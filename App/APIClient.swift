import Foundation

enum PlayerError: LocalizedError {
    case badURL(String)
    case http(Int)
    case emptyResponse
    case unsupportedSite(String)
    case sniffTimeout
    case sniffUnsupportedOnTV
    case message(String)

    var errorDescription: String? {
        switch self {
        case .badURL(let value): return "地址无效：\(value)"
        case .http(let code): return "请求失败（HTTP \(code)）"
        case .emptyResponse: return "服务器返回了空内容"
        case .unsupportedSite(let name):
            return "「\(name)」不是 JSON 接口源"
        case .sniffTimeout: return "网页嗅探超时，未找到可播放的视频地址"
        case .sniffUnsupportedOnTV: return "该集需要网页嗅探，Apple TV 暂不支持，请在 iPhone 上播放"
        case .message(let text): return text
        }
    }
}

/// 起播短时缓存（借鉴光幕直连短路）：详情 5 分钟、
/// 插件解析直链 3 分钟，二次点开跳过串行等待秒起。
/// 只存成功且有选集/直链的结果，失败不存；过期自动
/// 重拉，签名直链不会被久存播错。容量封顶防涨。
final class StartupCache: @unchecked Sendable {
    static let shared = StartupCache()
    // 锁保护、不绑 MainActor：解析在 detached
    // 后台跑，旧版 @MainActor 让每次缓存读写都
    // 回主线程排队，主线程忙时解析跟着等。
    private let lock = NSLock()
    private var details: [String: (Date, VodItem)] = [:]
    private var plays: [String: (Date, APIClient.PlayResult)] = [:]
    func detail(_ key: String) async -> VodItem? {
        lock.lock(); defer { lock.unlock() }
        guard let hit = details[key],
              Date().timeIntervalSince(hit.0) < 300 else {
            details[key] = nil; return nil
        }
        return hit.1
    }
    func storeDetail(_ key: String, _ item: VodItem) async {
        lock.lock(); defer { lock.unlock() }
        if details.count > 64 { details.removeAll() }
        details[key] = (Date(), item)
    }
    func play(_ key: String) async -> APIClient.PlayResult? {
        lock.lock(); defer { lock.unlock() }
        guard let hit = plays[key],
              Date().timeIntervalSince(hit.0) < 180 else {
            plays[key] = nil; return nil
        }
        return hit.1
    }
    func storePlay(_ key: String, _ result: APIClient.PlayResult) async {
        lock.lock(); defer { lock.unlock() }
        if plays.count > 64 { plays.removeAll() }
        plays[key] = (Date(), result)
    }
    func dropPlay(_ key: String) async {
        lock.lock(); defer { lock.unlock() }
        plays[key] = nil
    }
}

enum APIClient {
    /// 订阅/脚本地址常带中文、空格：URL(string:) 直接判无效，
    /// 先百分号编码非 ASCII 再解析（已有 %XX 不重复编码）。
    static func percentEncodedURLString(_ value: String) -> String {
        let allowed = CharacterSet(charactersIn:
            "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"
            + "-._~:/?#[]@!$&'()*+,;=%")
        return value.addingPercentEncoding(withAllowedCharacters: allowed)
            ?? value
    }

    static func normalizedURL(_ value: String) -> URL? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: trimmed) { return url }
        return URL(string: percentEncodedURLString(trimmed))
    }

    /// 共享会话（连接复用+缓存），见 Performance.swift。
    /// 旧版每次请求新建 URLSession，连接与缓存全浪费。
    private static var session: URLSession { SharedHTTP.session }

    static func fetchData(_ urlString: String) async throws -> Data {
        try await fetchData(urlString, timeout: 20, retries: 1)
    }

    static func fetchData(
        _ urlString: String, timeout: TimeInterval, retries: Int
    ) async throws -> Data {
        guard let url = normalizedURL(urlString) else {
            throw PlayerError.badURL(urlString)
        }
        // 瞬时网络错误（超时/断连/5xx）自动重试一次：源站普遍不稳，
        // 一次失败就判死会让大量能用的源看起来失效。
        // 探活走 retries=0 的快速通道（见 SiteProbe）。
        var lastError: Error?
        for attempt in 0...max(0, retries) {
            do {
                var request = URLRequest(url: url)
                request.timeoutInterval = timeout
                request.setValue(
                    "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15",
                    forHTTPHeaderField: "User-Agent"
                )
                request.setValue(
                    "application/json, text/plain, */*",
                    forHTTPHeaderField: "Accept"
                )
                let (data, response) = try await session.data(for: request)
                if let http = response as? HTTPURLResponse,
                   !(200..<300).contains(http.statusCode) {
                    throw PlayerError.http(http.statusCode)
                }
                guard !data.isEmpty else { throw PlayerError.emptyResponse }
                return data
            } catch {
                lastError = error
                guard attempt < retries, isTransient(error) else { throw error }
                try? await Task.sleep(nanoseconds: 700_000_000)
            }
        }
        throw lastError ?? PlayerError.emptyResponse
    }

    /// 值得重试的瞬时错误：网络抖动与源站 5xx。
    static func isTransient(_ error: Error) -> Bool {
        if let urlError = error as? URLError {
            return [.timedOut, .networkConnectionLost,
                    .cannotConnectToHost, .dnsLookupFailed,
                    .resourceUnavailable].contains(urlError.code)
        }
        if let playerError = error as? PlayerError,
           case .http(let code) = playerError {
            return code >= 500
        }
        return false
    }

    static func fetchText(_ urlString: String) async throws -> String {
        try await fetchText(urlString, headers: [:])
    }

    static func fetchText(
        _ urlString: String, headers: [String: String],
        timeout: TimeInterval = 15
    ) async throws -> String {
        guard let url = normalizedURL(urlString) else {
            throw PlayerError.badURL(urlString)
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15",
            forHTTPHeaderField: "User-Agent"
        )
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw PlayerError.http(http.statusCode)
        }
        return String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .gb18030)
            ?? ""
    }

    // MARK: TVBox subscription

    static func fetchConfig(_ urlString: String) async throws -> TVBoxConfig {
        var text = try await fetchText(urlString)
        // Many published configs carry // comment lines; strip them before decoding.
        text = text
            .components(separatedBy: .newlines)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
        guard let data = text.data(using: .utf8) else {
            throw PlayerError.emptyResponse
        }
        return try JSONDecoder().decode(TVBoxConfig.self, from: data)
    }

    // MARK: JSON CMS (MacCMS-style) API

    struct CMSResponse: Decodable {
        var list: [CMSVod] = []
        var categories: [CMSClass] = []

        enum CodingKeys: String, CodingKey { case list, categories = "class" }

        init() {}

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            list = (try? c.decodeIfPresent([CMSVod].self, forKey: .list)) ?? []
            categories = (try? c.decodeIfPresent([CMSClass].self, forKey: .categories)) ?? []
        }
    }

    struct CMSClass: Decodable {
        var typeId: String
        var typeName: String

        init(typeId: String, typeName: String) {
            self.typeId = typeId; self.typeName = typeName
        }

        enum CodingKeys: String, CodingKey {
            case typeId = "type_id"
            case typeName = "type_name"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            typeId = try c.decodeFlexibleString(.typeId) ?? ""
            typeName = try c.decodeFlexibleString(.typeName) ?? ""
        }
    }

    struct CMSVod: Decodable {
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

        enum CodingKeys: String, CodingKey {
            case vodId = "vod_id"
            case title = "vod_name"
            case pic = "vod_pic"
            case remarks = "vod_remarks"
            case year = "vod_year"
            case area = "vod_area"
            case typeName = "type_name"
            case actor = "vod_actor"
            case director = "vod_director"
            case content = "vod_content"
            case playFrom = "vod_play_from"
            case playURL = "vod_play_url"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            vodId = try c.decodeFlexibleString(.vodId) ?? UUID().uuidString
            title = try c.decodeFlexibleString(.title) ?? "未命名"
            pic = try c.decodeFlexibleString(.pic)
            remarks = try c.decodeFlexibleString(.remarks)
            year = try c.decodeFlexibleString(.year)
            area = try c.decodeFlexibleString(.area)
            typeName = try c.decodeFlexibleString(.typeName)
            actor = try c.decodeFlexibleString(.actor)
            director = try c.decodeFlexibleString(.director)
            content = try c.decodeFlexibleString(.content)
            playFrom = try c.decodeFlexibleString(.playFrom)
            playURL = try c.decodeFlexibleString(.playURL)
        }

        init(vodId: String, title: String, pic: String? = nil,
             remarks: String? = nil, year: String? = nil, area: String? = nil,
             typeName: String? = nil, actor: String? = nil,
             director: String? = nil, content: String? = nil,
             playFrom: String? = nil, playURL: String? = nil) {
            self.vodId = vodId; self.title = title; self.pic = pic
            self.remarks = remarks; self.year = year; self.area = area
            self.typeName = typeName; self.actor = actor
            self.director = director; self.content = content
            self.playFrom = playFrom; self.playURL = playURL
        }

        func toVodItem(site: Site) -> VodItem {
            VodItem(
                siteKey: site.key, siteName: site.name, vodId: vodId,
                title: title, pic: pic, remarks: remarks, year: year,
                area: area, typeName: typeName, actor: actor,
                director: director, content: content,
                playFrom: playFrom, playURL: playURL
            )
        }
    }

    /// 拼 CMS 请求地址。不少订阅的 api 本身带 ?ac=list 之类参数，
    /// 直接追加会变成 ac=list&ac=detail，源站取第一个就返回错数据；
    /// 同名参数先去掉旧的再加新的。
    static func cmsURL(site: Site, query: [URLQueryItem]) -> URL? {
        guard var components = URLComponents(string: site.api) else {
            return nil
        }
        let names = Set(query.map(\.name))
        var items = (components.queryItems ?? [])
            .filter { !names.contains($0.name) }
        items.append(contentsOf: query)
        components.queryItems = items
        return components.url
    }

    private static func cmsRequest(
        site: Site, query: [URLQueryItem],
        timeout: TimeInterval = 20, retries: Int = 1
    ) async throws -> CMSResponse {
        guard site.isJSONCMS || site.kind == .xmlCMS else { throw PlayerError.unsupportedSite(site.name) }
        guard let url = cmsURL(site: site, query: query) else {
            throw PlayerError.badURL(site.api)
        }
        let data = try await fetchData(
            url.absoluteString, timeout: timeout, retries: retries)
        if site.kind == .xmlCMS {
            return XMLCMSParser.parse(data)
        }
        return try decodeCMSResponse(data)
    }

    /// 容错解码：源站常带 BOM、JSONP 包裹或前后垃圾字符，
    /// 严格解码失败时截取最外层 {…} 再试一次。
    static func decodeCMSResponse(_ data: Data) throws -> CMSResponse {
        if let decoded = try? JSONDecoder().decode(CMSResponse.self, from: data) {
            return decoded
        }
        var text = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .gb18030) ?? ""
        text = text.trimmingCharacters(
            in: CharacterSet(charactersIn: "\u{FEFF} \t\r\n"))
        if let start = text.firstIndex(of: "{"),
           let end = text.lastIndex(of: "}"), start <= end,
           let slice = String(text[start...end]).data(using: .utf8) {
            return try JSONDecoder().decode(CMSResponse.self, from: slice)
        }
        throw PlayerError.message("服务器返回格式不对")
    }

    static func categories(site: Site) async throws -> [VodCategory] {
        if site.isPlugin {
            let json = try await PluginEngine.call(
                site: site, function: "home", args: [true]
            )
            return try decodeCMS(json).categories
                .filter { !$0.typeId.isEmpty && !$0.typeName.isEmpty }
                .map { VodCategory(id: $0.typeId, name: $0.typeName) }
        }
        let response = try await cmsRequest(
            site: site, query: [URLQueryItem(name: "ac", value: "list")]
        )
        return response.categories
            .filter { !$0.typeId.isEmpty && !$0.typeName.isEmpty }
            .map { VodCategory(id: $0.typeId, name: $0.typeName) }
    }

    /// 探活专用单次请求：插件只调一次 home。CMS 不走这里，
    /// 走下面的流式早退（probeCMSOutcome）。
    static func probeResponse(site: Site) async throws -> CMSResponse {
        // 探活不走 JS 失败转网关兜底：本地跑不了就判
        // 失效，别再排一趟网关把整批拖慢（真播时仍兜底）。
        let json = try await PluginEngine.call(
            site: site, function: "home", args: [true],
            allowGatewayFallback: false)
        return try decodeCMS(json)
    }

    /// 探活专用会话：不吃缓存（测的是真速度）、单域名
    /// 连接上限放宽到 8（多仓同域名源多，共享会话的 6
    /// 会让槽位空等），与海报/正片请求互不挤占连接池。
    private static let probeSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 4
        config.timeoutIntervalForResource = 6
        config.httpMaximumConnectionsPerHost = 8
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    /// 进检测/测速页就先把探活会话建好，点开始时
    /// 不再现建 session 耽误首批请求。
    static func warmProbeSession() { _ = probeSession }

    /// CMS 探活流式早退：只打一枪 ac=list，但不等整包下完。
    /// ac=list 的整包常有几百 KB 到几 MB（全部分类+整页片单
    /// 带简介演员），下完整包再全字段解码才判可用，
    /// 慢源光下包就吃掉大半截止、几十路一起下还互相抢带宽。
    /// 边下边扫：第一块数据到就扫，前缀里一出现非空
    /// list/class（XML 是 video/ty）立刻判可用并掐断下载；
    /// 两样都明确为空判无片单；扫不出来才下完走原解码。
    /// 4 秒无数据超时、不重试、不吃缓存。
    /// 旧版用 AsyncBytes 逐字节迭代、攒满 16KB 才扫第一
    /// 次：逐字节 async 往返本身就慢，标记明明在包头
    /// 几百字节里也要等满 16KB。改委托分块回调，
    /// 一块到扫一块（带跨界重叠窗）。
    static func probeCMSOutcome(site: Site) async throws -> SiteProbe.Outcome {
        guard site.isJSONCMS || site.kind == .xmlCMS else {
            throw PlayerError.unsupportedSite(site.name)
        }
        guard let url = cmsURL(
            site: site, query: [URLQueryItem(name: "ac", value: "list")])
        else { throw PlayerError.badURL(site.api) }
        var request = URLRequest(url: url)
        request.timeoutInterval = 4
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.networkServiceType = .responsiveData
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15",
            forHTTPHeaderField: "User-Agent")
        request.setValue(
            "application/json, text/plain, */*",
            forHTTPHeaderField: "Accept")
        let stream = ProbeStream(
            isXML: site.kind == .xmlCMS, session: probeSession)
        return try await stream.run(request: request)
    }

    /// 分块流式探活：委托每收到一块就扫一块，扫中立刻
    /// 取消下载返回。只保留前 1MB 供扫不出来时整包
    /// 解码兜底（标记在包头，1MB 还扫不到的包解码
    /// 兜底也救不回来），几十路并发不囤内存；
    /// 超过 2MB 还扫不出标记判格式不对，别占槽位。
    private final class ProbeStream: NSObject,
        URLSessionDataDelegate, @unchecked Sendable {
        private let isXML: Bool
        private let session: URLSession
        private let lock = NSLock()
        private var continuation:
            CheckedContinuation<SiteProbe.Outcome, Error>?
        private var task: URLSessionDataTask?
        private var retained = Data()
        private var totalBytes = 0
        private var overlap = Data()
        private var scan = ProbeScanState()
        private var finished = false
        private var cancelled = false

        init(isXML: Bool, session: URLSession) {
            self.isXML = isXML
            self.session = session
        }

        func run(request: URLRequest) async throws -> SiteProbe.Outcome {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation {
                    (cont: CheckedContinuation<
                        SiteProbe.Outcome, Error>) in
                    lock.lock()
                    if cancelled {
                        finished = true
                        lock.unlock()
                        cont.resume(throwing: CancellationError())
                        return
                    }
                    continuation = cont
                    let dataTask = session.dataTask(with: request)
                    dataTask.delegate = self
                    dataTask.priority = URLSessionTask.highPriority
                    task = dataTask
                    lock.unlock()
                    dataTask.resume()
                }
            } onCancel: {
                lock.lock()
                cancelled = true
                let dataTask = task
                lock.unlock()
                // 取消后 didCompleteWithError 会收尾；
                // 任务还没建出来时靠上面的 cancelled 标记。
                dataTask?.cancel()
            }
        }

        private func finish(
            _ result: Result<SiteProbe.Outcome, Error>
        ) {
            lock.lock()
            if finished {
                lock.unlock()
                return
            }
            finished = true
            let cont = continuation
            continuation = nil
            let dataTask = task
            lock.unlock()
            dataTask?.cancel()
            cont?.resume(with: result)
        }

        func urlSession(
            _ session: URLSession, dataTask: URLSessionDataTask,
            didReceive response: URLResponse,
            completionHandler: @escaping (
                URLSession.ResponseDisposition) -> Void
        ) {
            if let http = response as? HTTPURLResponse,
               !(200..<300).contains(http.statusCode) {
                completionHandler(.cancel)
                finish(.failure(PlayerError.http(http.statusCode)))
                return
            }
            completionHandler(.allow)
        }

        func urlSession(
            _ session: URLSession, dataTask: URLSessionDataTask,
            didReceive data: Data
        ) {
            lock.lock()
            if finished {
                lock.unlock()
                return
            }
            totalBytes += data.count
            if retained.count < 1024 * 1024 {
                retained.append(
                    data.prefix(1024 * 1024 - retained.count))
            }
            var window = overlap
            window.append(data)
            overlap = Data(window.suffix(256))
            let outcome = scan.consume(window, isXML: isXML)
            let total = totalBytes
            lock.unlock()
            if let outcome {
                finish(.success(outcome))
            } else if total > 2 * 1024 * 1024 {
                finish(.failure(
                    PlayerError.message("服务器返回格式不对")))
            }
        }

        func urlSession(
            _ session: URLSession, task: URLSessionTask,
            didCompleteWithError error: Error?
        ) {
            if let error {
                finish(.failure(error))
                return
            }
            lock.lock()
            let all = retained
            let scanned = scan.outcome
            lock.unlock()
            if let scanned {
                finish(.success(scanned))
                return
            }
            guard !all.isEmpty else {
                finish(.failure(PlayerError.emptyResponse))
                return
            }
            if let outcome = APIClient.probeScan(all, isXML: isXML) {
                finish(.success(outcome))
                return
            }
            // 前缀扫不出来（标记在包尾等）：整包已下完，
            // 走原解码分类，结果与旧版一致。
            do {
                if isXML {
                    finish(.success(SiteProbe.outcome(
                        for: XMLCMSParser.parse(all))))
                } else {
                    finish(.success(SiteProbe.outcome(
                        for: try APIClient.decodeCMSResponse(all))))
                }
            } catch {
                finish(.failure(error))
            }
        }
    }

    /// 探活前缀扫描的预编译正则（几十路并发边下边扫，
    /// 不能每扫一次现编译）。
    static let probeListRegex = try? NSRegularExpression(
        pattern: "\"list\"\\s*:\\s*\\[\\s*(\\{|\\])")
    static let probeClassRegex = try? NSRegularExpression(
        pattern: "\"class\"\\s*:\\s*\\[\\s*(\\{|\\])")

    /// 前缀扫描判可用/无片单，判不了返回 nil 继续下。
    /// 标记全是 ASCII，GB18030 包也扫得中；list/class
    /// 只要有一个非空就是可用，两个都明确为空才是无片单
    /// （只看到一个空、另一个还没下到不能提前判）。
    static func probeScan(_ data: Data, isXML: Bool) -> SiteProbe.Outcome? {
        var state = ProbeScanState()
        return state.consume(data, isXML: isXML)
    }

    /// 跨块扫描状态：list/class 标记可能分在相隔很远的
    /// 两块里（空 list 在包头、空 class 在包尾），逐块
    /// 记住各自状态，两个都明确为空才判无片单，不用
    /// 等整包下完再扫。调用方带 256 字节重叠窗，
    /// 标记被块边界切开也扫得中。
    struct ProbeScanState {
        private var listState = -1
        private var classState = -1
        private var xmlEnded = false

        init() {}

        var outcome: SiteProbe.Outcome? {
            if listState == 1 || classState == 1 { return .ok }
            if listState == 0 && classState == 0 { return .empty }
            if xmlEnded { return .empty }
            return nil
        }

        mutating func consume(
            _ data: Data, isXML: Bool
        ) -> SiteProbe.Outcome? {
            if let outcome { return outcome }
            let text = String(decoding: data, as: UTF8.self)
            if isXML {
                if text.contains("<video") || text.contains("<ty ")
                    || text.contains("<ty>") {
                    listState = 1
                } else if text.contains("</rss>") {
                    xmlEnded = true
                }
            } else {
                if listState < 0 {
                    listState = Self.arrayState(
                        APIClient.probeListRegex, in: text)
                }
                if classState < 0 {
                    classState = Self.arrayState(
                        APIClient.probeClassRegex, in: text)
                }
            }
            return outcome
        }

        private static func arrayState(
            _ regex: NSRegularExpression?, in text: String
        ) -> Int {
            // 1=非空 0=空 -1=还没扫到
            guard let regex,
                  let match = regex.firstMatch(
                    in: text,
                    range: NSRange(text.startIndex..., in: text)),
                  let range = Range(match.range(at: 1), in: text)
            else { return -1 }
            return text[range] == "{" ? 1 : 0
        }
    }

    static func catalog(
        site: Site, categoryId: String?, page: Int
    ) async throws -> [VodItem] {
        if site.isPlugin {
            if categoryId == nil, page == 1 {
                // 首页没片单的插件很多：home → category("") →
                // 第一个分类，逐级兜底，别一上来就判源失效。
                if let json = try? await PluginEngine.call(
                    site: site, function: "home", args: [true]
                ), let items = try? decodeCMS(json).list
                    .map({ $0.toVodItem(site: site) }), !items.isEmpty {
                    return items
                }
                if let json = try? await PluginEngine.call(
                    site: site, function: "category",
                    args: ["", page, true, [String: String]()]
                ), let items = try? decodeCMS(json).list
                    .map({ $0.toVodItem(site: site) }), !items.isEmpty {
                    return items
                }
                if let first = try? await categories(site: site).first {
                    let json = try await PluginEngine.call(
                        site: site, function: "category",
                        args: [first.id, page, true, [String: String]()]
                    )
                    return try decodeCMS(json).list
                        .map { $0.toVodItem(site: site) }
                }
                // 三路都没拿到：再走一次 category("") 把真实错误抛出来，
                // 探活才能报对失败原因。
                let json = try await PluginEngine.call(
                    site: site, function: "category",
                    args: ["", page, true, [String: String]()]
                )
                return try decodeCMS(json).list.map { $0.toVodItem(site: site) }
            }
            let json = try await PluginEngine.call(
                site: site, function: "category",
                args: [categoryId ?? "", page, true, [String: String]()]
            )
            return try decodeCMS(json).list.map { $0.toVodItem(site: site) }
        }
        var query = [
            URLQueryItem(name: "ac", value: "detail"),
            URLQueryItem(name: "pg", value: String(page))
        ]
        if let categoryId {
            query.append(URLQueryItem(name: "t", value: categoryId))
        }
        do {
            let response = try await cmsRequest(site: site, query: query)
            let items = response.list.map { $0.toVodItem(site: site) }
            if !items.isEmpty || categoryId != nil || page != 1 {
                return items
            }
            // 有些 CMS 不带 t 就返回空 list：走第一个分类救回来。
            if let first = try? await categories(site: site).first,
               let rescued = try? await cmsRequest(site: site, query: [
                   URLQueryItem(name: "ac", value: "detail"),
                   URLQueryItem(name: "pg", value: "1"),
                   URLQueryItem(name: "t", value: first.id)
               ]) {
                return rescued.list.map { $0.toVodItem(site: site) }
            }
            return items
        } catch {
            // 首页接口坏了但分类接口可能还活着，同样兜底一次。
            if categoryId == nil, page == 1,
               let first = try? await categories(site: site).first,
               let rescued = try? await cmsRequest(site: site, query: [
                   URLQueryItem(name: "ac", value: "detail"),
                   URLQueryItem(name: "pg", value: "1"),
                   URLQueryItem(name: "t", value: first.id)
               ]), !rescued.list.isEmpty {
                return rescued.list.map { $0.toVodItem(site: site) }
            }
            throw error
        }
    }

    static func search(site: Site, keyword: String) async throws -> [VodItem] {
        if site.isPlugin {
            let json = try await PluginEngine.call(
                site: site, function: "search", args: [keyword, false, 1]
            )
            return try decodeCMS(json).list.map { $0.toVodItem(site: site) }
        }
        // 搜源是广撒网：单枪快通道，不重试、不等 20 秒，
        // 慢源让位给下一波（外层还有 5 秒硬截止）。
        let response = try await cmsRequest(site: site, query: [
            URLQueryItem(name: "ac", value: "detail"),
            URLQueryItem(name: "wd", value: keyword)
        ], timeout: 6, retries: 0)
        return response.list.map { $0.toVodItem(site: site) }
    }

    /// 详情补拉总截止：插件 detail 无截止时
    /// 可停几十秒，8 秒到点判失败换源，
    /// 输家后台自生自灭不堵 UI。
    static func detailWithDeadline(
        site: Site, vodId: String
    ) async -> VodItem? {
        await withCheckedContinuation { continuation in
            let box = DetailRaceBox(continuation)
            // detached：不继承调用方 actor，详情
            // 补拉的插件/解析同步段不占主线程。
            Task.detached(priority: .userInitiated) {
                let result = try? await detail(
                    site: site, vodId: vodId)
                box.finish(result)
            }
            Task.detached(priority: .utility) {
                try? await Task.sleep(for: .seconds(8))
                box.finish(nil)
            }
        }
    }

    static func detail(site: Site, vodId: String) async throws -> VodItem? {
        let cacheKey = site.key + "|" + vodId
        if let hit = await StartupCache.shared.detail(cacheKey) {
            return hit
        }
        let item: VodItem?
        if site.isPlugin {
            let json = try await PluginEngine.call(
                site: site, function: "detail", args: [vodId]
            )
            item = try decodeCMS(json).list.first?.toVodItem(site: site)
        } else {
            // 点源后拉详情在起播链路上：同样快通道，
            // 失败就换源，不在这一家身上重试耗十几秒。
            let response = try await cmsRequest(site: site, query: [
                URLQueryItem(name: "ac", value: "detail"),
                URLQueryItem(name: "ids", value: vodId)
            ], timeout: 8, retries: 0)
            item = response.list.first?.toVodItem(site: site)
        }
        if let item, !item.episodeGroups.isEmpty {
            await StartupCache.shared.storeDetail(cacheKey, item)
        }
        return item
    }
}

extension APIClient {
    static func decodeCMS(_ json: String) throws -> CMSResponse {
        guard let data = json.data(using: .utf8), !data.isEmpty else {
            return CMSResponse()
        }
        return try decodeCMSResponse(data)
    }

    struct PlayResult: Sendable {
        var url: String
        var headers: [String: String]
        var needsSniffing: Bool
    }

    /// Resolve an episode to a playable URL. JSON CMS episodes are
    /// already direct; plugin episodes go through the spider's play().
    static func resolvePlay(
        site: Site?, flag: String, episodeURL: String
    ) async throws -> PlayResult {
        guard let site, site.isPlugin else {
            // CMS 直连短路（光幕同款）：集地址就是直链，
            // 不走插件/网关，立刻交播放器 AV 起播。
            return PlayResult(url: episodeURL, headers: [:], needsSniffing: false)
        }
        let cacheKey = site.key + "|" + flag + "|" + episodeURL
        if let hit = await StartupCache.shared.play(cacheKey) {
            return hit
        }
        let json = try await PluginEngine.call(
            site: site, function: "play", args: [flag, episodeURL, [String]()]
        )
        struct PlayResponse: Decodable {
            var parse: Int?
            var jx: Int?
            var url: String?
            var header: [String: String]?

            enum CodingKeys: String, CodingKey { case parse, jx, url, header }
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                parse = try c.decodeFlexibleInt(.parse)
                jx = try c.decodeFlexibleInt(.jx)
                url = try c.decodeFlexibleString(.url)
                header = try? c.decodeIfPresent([String: String].self, forKey: .header)
            }
        }
        guard let data = json.data(using: .utf8),
              let response = try? JSONDecoder().decode(PlayResponse.self, from: data),
              let url = response.url, !url.isEmpty else {
            // Spider returned a bare URL string.
            if json.hasPrefix("http") {
                let bare = PlayResult(
                    url: json, headers: [:], needsSniffing: false)
                await StartupCache.shared.storePlay(cacheKey, bare)
                return bare
            }
            throw PlayerError.emptyResponse
        }
        // 插件标了 parse/jx 但返回的已是 m3u8/mp4 直链：
        // 跳过网页嗅探直接播，省一整段串行等待。
        let sniff = ((response.parse ?? 0) == 1
            || (response.jx ?? 0) == 1)
            && !isDirectMediaURL(url)
        let result = PlayResult(
            url: url,
            headers: response.header ?? [:],
            needsSniffing: sniff
        )
        if !sniff {
            await StartupCache.shared.storePlay(cacheKey, result)
        }
        return result
    }

    /// 播放/嗅探失败时失效该集解析缓存，
    /// 下次重新解析，不拿过期签名直链反复卡。
    static func dropCachedPlay(
        site: Site?, flag: String, episodeURL: String
    ) async {
        guard let site, site.isPlugin else { return }
        await StartupCache.shared.dropPlay(
            site.key + "|" + flag + "|" + episodeURL)
    }

    /// 直链判定：路径扩展名是流媒体格式即直链
    /// （带签名查询串也认），不用嗅探。
    static func isDirectMediaURL(_ value: String) -> Bool {
        let path = (URL(string: value)?.path ?? value)
            .lowercased()
        return [".m3u8", ".mp4", ".m4v", ".mov", ".mpd"]
            .contains { path.hasSuffix($0) }
    }

}

// MARK: - 源探活（测速/检测共用）

/// 统一探活：CMS / 本地 JS / 网关插件三条并发道
/// （CMS 按网络 96/48、JS 6、网关 6）并行跑、
/// 相同源只测一次、同域名打散
/// 排队、单源单请求短超时加硬截止，CMS 边下边扫
/// 前缀早退，结果分可用 / 无片单 / 失效（带原因）三类。
/// 多仓导入后源可达几百个，探活必须快进快出，
/// 不能走正常打开源的全套兜底重试。
enum SiteProbe {
    enum Outcome: Equatable {
        case ok
        /// 源活着但没返回片单（音乐/直播/弹幕/云盘类源常见），
        /// 不算失效，不该被一键隐藏误伤。
        case empty
        case failed(String)
    }

    struct Result: Equatable {
        var outcome: Outcome
        var ms: Int

        var isFailed: Bool {
            if case .failed = outcome { return true }
            return false
        }

        var failureReason: String? {
            if case .failed(let reason) = outcome { return reason }
            return nil
        }
    }

    /// 结果计数：检测中与完成后都显示数量，
    /// 能用几个一眼看清，不用自己数列表。
    struct Counts: Equatable {
        var tested = 0
        var usable = 0
        var empty = 0
        var failed = 0
        /// 本轮测到的隐藏源数（隐藏也一起检测，
        /// 看失效源有没有复活）。
        var hidden = 0
        /// 隐藏源里这轮测活的：保持隐藏由用户
        /// 自己决定显不显示，只标明已恢复可用。
        var recoveredHidden = 0
    }

    static func counts(
        of results: some Collection<Result>
    ) -> Counts {
        counts(of: results.map { (result: $0, hidden: false) })
    }

    static func counts(
        of entries: some Collection<(result: Result, hidden: Bool)>
    ) -> Counts {
        var counts = Counts()
        for entry in entries {
            counts.tested += 1
            switch entry.result.outcome {
            case .ok: counts.usable += 1
            case .empty: counts.empty += 1
            case .failed: counts.failed += 1
            }
            if entry.hidden {
                counts.hidden += 1
                if entry.result.outcome == .ok {
                    counts.recoveredHidden += 1
                }
            }
        }
        return counts
    }

    /// 数量摘要：检测中报已测进度与已能用数，
    /// 测完明确「能用 n / 共 m」；隐藏源一起测，
    /// 摘要带隐藏数与其中已恢复可用的个数。
    static func summaryText(
        counts: Counts, total: Int, finished: Bool
    ) -> String {
        var text: String
        if finished {
            text = "能用 \(counts.usable) / 共 \(total) 个"
                + " · 无片单 \(counts.empty) 个"
                + " · 失效 \(counts.failed) 个"
        } else {
            text = "已测 \(counts.tested)/\(total)"
                + " · 能用 \(counts.usable) 个"
        }
        if counts.hidden > 0 {
            text += " · 隐藏 \(counts.hidden) 个"
            if counts.recoveredHidden > 0 {
                text += "（其中 \(counts.recoveredHidden) 个已恢复可用）"
            }
        }
        return text
    }

    /// 最近一次检测结果的落盘形态：仓内卡片按它排序
    /// （可用在上、失效在下），重启后仍认。
    struct StoredResult: Codable, Equatable {
        var kind: String        // ok / empty / failed
        var ms: Int
        var reason: String?
        var checkedAt: Date

        init(result: Result, checkedAt: Date = Date()) {
            switch result.outcome {
            case .ok: kind = "ok"; reason = nil
            case .empty: kind = "empty"; reason = nil
            case .failed(let text): kind = "failed"; reason = text
            }
            ms = result.ms
            self.checkedAt = checkedAt
        }

        var result: Result {
            switch kind {
            case "ok": return Result(outcome: .ok, ms: ms)
            case "empty": return Result(outcome: .empty, ms: ms)
            default:
                return Result(outcome: .failed(reason ?? "失效"),
                              ms: ms)
            }
        }
    }

    /// 源卡片外观判定：隐藏源整卡黑白压暗（测活了也
    /// 保持黑白、标「已恢复可用」，显不显示用户定）；
    /// 失效未隐藏的明显去色加「失效」小标，
    /// 和隐藏区分开；其余彩色正常。
    enum CardStyle: Equatable {
        case normal
        case failed
        case hidden
        case hiddenRecovered

        var saturation: Double {
            switch self {
            case .normal: return 1
            case .failed: return 0.2
            case .hidden, .hiddenRecovered: return 0
            }
        }

        var opacity: Double {
            switch self {
            case .normal: return 1
            case .failed: return 0.88
            case .hidden, .hiddenRecovered: return 0.82
            }
        }

        var badgeText: String? {
            switch self {
            case .normal: return nil
            case .failed: return "失效"
            case .hidden: return "已隐藏"
            case .hiddenRecovered: return "已隐藏 · 已恢复可用"
            }
        }
    }

    static func cardStyle(
        result: Result?, hidden: Bool
    ) -> CardStyle {
        if hidden {
            return result?.outcome == .ok
                ? .hiddenRecovered : .hidden
        }
        return result?.isFailed == true ? .failed : .normal
    }

    /// 置顶规则明说：能用的整体靠前，
    /// 手动置顶的源在自己那一组里最前。
    static let pinRuleText = "置顶源在同组最前"

    /// 展示分组：能用最前（快在前），待检测其次，
    /// 无片单、失效垫底保留可查，不直接删。
    static func groupRank(_ result: Result?) -> Int {
        switch result?.outcome {
        case .ok: return 0
        case nil: return 1
        case .empty: return 2
        case .failed: return 3
        }
    }

    /// 含隐藏状态的展示分组：可用在上、未测/无片单
    /// 其次、失效在下，隐藏源整体最后（黑白卡沉底）；
    /// 隐藏组内测活的排组首，一眼看到复活的。
    static func displayRank(
        result: Result?, hidden: Bool
    ) -> Int {
        hidden ? 4 : groupRank(result)
    }

    /// 结果列表/仓内卡片排序：分组（隐藏沉底）→
    /// 隐藏组内按结果 → 置顶同组最前 → 能用按测速
    /// 快慢 → 原顺序兜底（稳定不乱跳）。检测中每批
    /// 结果刷新时重排一次即可，不逐个结果重排。
    static func displayOrder<T>(
        _ items: [T],
        key: (T) -> String,
        result: (T) -> Result?,
        pinnedKeys: [String],
        hiddenKeys: Set<String> = []
    ) -> [T] {
        let pinRank = Dictionary(
            pinnedKeys.enumerated().map { ($0.element, $0.offset) },
            uniquingKeysWith: { first, _ in first })
        return items.enumerated().sorted { lhs, rhs in
            let left = result(lhs.element)
            let right = result(rhs.element)
            let leftHidden = hiddenKeys.contains(key(lhs.element))
            let rightHidden = hiddenKeys.contains(key(rhs.element))
            let leftGroup = displayRank(
                result: left, hidden: leftHidden)
            let rightGroup = displayRank(
                result: right, hidden: rightHidden)
            if leftGroup != rightGroup {
                return leftGroup < rightGroup
            }
            // 隐藏组内：测活的在前，其次未测/无片单/失效。
            if leftHidden, rightHidden {
                let leftSub = groupRank(left)
                let rightSub = groupRank(right)
                if leftSub != rightSub {
                    return leftSub < rightSub
                }
            }
            let leftPin = pinRank[key(lhs.element)] ?? Int.max
            let rightPin = pinRank[key(rhs.element)] ?? Int.max
            if leftPin != rightPin { return leftPin < rightPin }
            if left?.outcome == .ok, right?.outcome == .ok,
               let left, let right, left.ms != right.ms {
                return left.ms < right.ms
            }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    /// 单源探活硬截止：CMS 流式早退后活源通常 1 秒内
    /// 出结果，5 秒截止足够、死源更快让出槽位；本地 JS
    /// 要拉脚本/起引擎给 15 秒；JAR/Python 经网关下载
    /// 转换+起 JVM 给 25 秒。旧版 JS 30 秒/网关 45 秒，
    /// 62 个源两分钟才测到 28 个（真机实测）：CMS 道
    /// 早测完，整批被插件道长截止拖住。探活判的是
    /// 「现在能不能用」，超过这个时间没回来的源真播
    /// 也等不起，判超时让槽位更符合实际。
    static func deadline(for site: Site) -> TimeInterval {
        if site.isJarPlugin || site.isPythonPlugin { return 25 }
        if site.isJSPlugin { return 15 }
        return 5
    }

    /// CMS 道并发上限，按网络分档。探活只下前缀就早退、
    /// 单请求小包，整批时间主要被死源占槽决定：Wi-Fi
    /// 放到 96 路，死源排队轮次最少；蜂窝/热点收回
    /// 48 路——弱 4G 上 64 路同时握手互相抢带宽，
    /// 活源也被拖到超时误判，适度收窄结果更准，
    /// 让槽机制补回吞吐。同域名打散排队后不会被单域名连接
    /// 上限堵住槽位。慢源让槽（probeLane）还会让
    /// 实际并行度在死源多时自动翻倍，见下。
    static func cmsConcurrency(expensiveNetwork: Bool) -> Int {
        expensiveNetwork ? 48 : 96
    }
    /// 本地 JS 道并发上限：每个源一个 JSContext 独立队列，
    /// 会话缓存封顶 12 个与之对齐不互相淘汰；本地跑
    /// 不占网关、也不等网关唤醒，进页立刻开测。旧版
    /// 6 路在插件多的仓里排队太久，提到 12 路。
    static let jsConcurrency = 12
    /// 网关道（JAR/Python）并发上限：网关已升级并行
    /// 建 worker、同 JAR 共用 JVM（version 2 已部署），
    /// 从旧版 4 路提到 6 路；再高免费小机器内存吃紧，
    /// 整排超时反而更慢。JS 本地失败转网关兜底的量
    /// 只是零头，不另占这条道。
    static let gatewayConcurrency = 6

    /// 启动爬坡：点检测瞬间不把 48/96 路握手一齐砸到
    /// 弱 4G 上——首批只发一小撮（蜂窝 12 / Wi-Fi 24），
    /// 快源先出结果，之后每 150ms 翻倍放行，约半秒到
    /// 全并发。旧版首批全开，几十路 TLS/DNS 互相抢，
    /// 第一个结果反而迟迟不出来（真机反馈开始太慢）。
    /// 小道（JS/网关 6 路）不爬坡、立刻全开。
    static func initialConcurrency(
        cap: Int, total: Int, expensiveNetwork: Bool
    ) -> Int {
        let first = expensiveNetwork ? 12 : 24
        return max(1, min(cap, total, first))
    }
    static let rampIntervalSeconds: TimeInterval = 0.15
    static func nextRampConcurrency(current: Int, cap: Int) -> Int {
        min(cap, max(current + 1, current * 2))
    }

    /// 探活身份：同类型、同 api、同 ext/jar 的源在多个仓里
    /// 重复出现时只测一次，结果分发给每一份。
    /// 名字和 key 不参与——同一源在不同仓名字常不一样。
    static func probeIdentity(for site: Site) -> String {
        let api = site.api.trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(site.type)|\(api)|\(site.ext ?? "")|\(site.jar ?? "")"
    }

    static func outcome(for response: APIClient.CMSResponse) -> Outcome {
        let hasCategories = response.categories.contains {
            !$0.typeId.isEmpty && !$0.typeName.isEmpty
        }
        return (!response.list.isEmpty || hasCategories) ? .ok : .empty
    }

    static func probe(site: Site) async -> Result {
        let start = Date()
        let outcome = await withDeadline(deadline(for: site)) {
            await attempt(site: site)
        }
        return Result(
            outcome: outcome,
            ms: Int(Date().timeIntervalSince(start) * 1000))
    }

    private static func attempt(site: Site) async -> Outcome {
        do {
            if site.isPlugin {
                return outcome(
                    for: try await APIClient.probeResponse(site: site))
            }
            return try await APIClient.probeCMSOutcome(site: site)
        } catch {
            return .failed(reason(for: error, site: site))
        }
    }

    /// 先到先得的截止竞速：work 与计时器谁先回来用谁的，
    /// 另一个取消（取消不掉的后台调用不阻塞返回）。
    private static func withDeadline(
        _ seconds: TimeInterval,
        work: @escaping @Sendable () async -> Outcome
    ) async -> Outcome {
        await withCheckedContinuation { continuation in
            let box = ResumeOnce(continuation)
            let workTask = Task {
                box.resume(with: await work())
            }
            Task {
                try? await Task.sleep(
                    nanoseconds: UInt64(seconds * 1_000_000_000))
                if box.resume(with: .failed("超时")) {
                    workTask.cancel()
                }
            }
        }
    }

    private final class ResumeOnce: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Outcome, Never>?

        init(_ continuation: CheckedContinuation<Outcome, Never>) {
            self.continuation = continuation
        }

        @discardableResult
        func resume(with outcome: Outcome) -> Bool {
            lock.lock()
            let pending = continuation
            continuation = nil
            lock.unlock()
            guard let pending else { return false }
            pending.resume(returning: outcome)
            return true
        }
    }

    /// 批量探活：相同源去重只测一次，CMS / 本地 JS /
    /// 网关插件三道并行（互不堵槽位），逐个回调进度
    /// （主线程）。concurrency 是 CMS 道上限，不传按
    /// 网络分档（Wi-Fi 96 / 蜂窝 48），JS/网关道
    /// 固定 jsConcurrency / gatewayConcurrency；网关道
    /// 开跑前先唤醒网关（唤醒不算进各源截止，最多等
    /// 30 秒就先开测），JS 道不等唤醒立刻开跑——旧版
    /// 全部插件排在唤醒后面，网关冷启动时 JS 源也白等。
    /// softSeconds 是慢源让槽时间（见 probeLane），
    /// 不传各道用自己的默认值。
    @MainActor
    static func probeAll(
        sites: [Site],
        concurrency: Int? = nil,
        softSeconds: TimeInterval? = nil,
        warmGateway: Bool = true,
        work: @escaping (Site) async -> Result = { site in
            await SiteProbe.probe(site: site)
        },
        onProgress: (Site, Result) -> Void
    ) async {
        let concurrency = concurrency ?? cmsConcurrency(
            expensiveNetwork: CacheSettings.isExpensiveNetwork)
        var groups: [[Site]] = []
        var groupIndex: [String: Int] = [:]
        for site in sites {
            let identity = probeIdentity(for: site)
            if let existing = groupIndex[identity] {
                groups[existing].append(site)
            } else {
                groupIndex[identity] = groups.count
                groups.append([site])
            }
        }
        let cmsGroups = interleavedByHost(
            groups.filter { !$0[0].isPlugin })
        let jsGroups = interleavedByHost(
            groups.filter { $0[0].isJSPlugin })
        let gatewayGroups = groups.filter {
            $0[0].isJarPlugin || $0[0].isPythonPlugin
        }
        async let cmsDone: Void = probeLane(
            groups: cmsGroups, concurrency: concurrency,
            softSeconds: softSeconds ?? 2.5,
            initialConcurrency: initialConcurrency(
                cap: concurrency, total: cmsGroups.count,
                expensiveNetwork:
                    CacheSettings.isExpensiveNetwork),
            work: work, onProgress: onProgress)
        async let jsDone: Void = probeLane(
            groups: jsGroups, concurrency: jsConcurrency,
            softSeconds: softSeconds ?? 5,
            work: work, onProgress: onProgress)
        async let gatewayDone: Void = probeGatewayLane(
            groups: gatewayGroups, warmGateway: warmGateway,
            softSeconds: softSeconds ?? 8,
            work: work, onProgress: onProgress)
        _ = await (cmsDone, jsDone, gatewayDone)
    }

    /// 同域名打散排队：多仓里同一域名常挂几十个源，
    /// 按原顺序排会让并发槽位全堵在同一域名上（单域名
    /// 连接上限 6，其余槽位空等）。按域名轮转取源，
    /// 槽位始终铺在不同域名上，整批完成时间最短。
    static func interleavedByHost(_ groups: [[Site]]) -> [[Site]] {
        var buckets: [[ [Site] ]] = []
        var bucketIndex: [String: Int] = [:]
        for group in groups {
            let host = URL(string: group[0].api)?.host
                ?? group[0].api
            if let existing = bucketIndex[host] {
                buckets[existing].append(group)
            } else {
                bucketIndex[host] = buckets.count
                buckets.append([group])
            }
        }
        var result: [[Site]] = []
        result.reserveCapacity(groups.count)
        var round = 0
        while result.count < groups.count {
            for bucket in buckets where round < bucket.count {
                result.append(bucket[round])
            }
            round += 1
        }
        return result
    }

    @MainActor
    private static func probeGatewayLane(
        groups: [[Site]],
        warmGateway: Bool,
        softSeconds: TimeInterval,
        work: @escaping (Site) async -> Result,
        onProgress: (Site, Result) -> Void
    ) async {
        guard !groups.isEmpty else { return }
        if warmGateway {
            // 唤醒只在后台并行打一枪，不挡开测：旧版先等
            // 唤醒（最多 30 秒）才开测，网关冷启动时整道
            // 白等半分钟。首批探活调用本身也会唤醒网关，
            // 谁先到谁算，探活截止从开测起算。
            Task.detached { await JarPluginEngine.warmGateway() }
        }
        await probeLane(
            groups: groups, concurrency: gatewayConcurrency,
            softSeconds: softSeconds,
            work: work, onProgress: onProgress)
    }

    private enum LaneEvent {
        case result(Int, Result)
        case softExpired(Int)
        case ramp
    }

    /// 一条探活道：并发上限内滚动开测，慢源让槽——
    /// 一个源测了 softSeconds 还没回来（CMS 2.5 秒，
    /// 活源通常 1 秒内出结果，拖到这时多半是死源或
    /// 极慢源），先把槽位让给排队后面的源，它自己
    /// 继续测到硬截止、结果回来照常上报，不误判。
    /// 旧版死源占满整个 5 秒截止才让槽，几百个源里
    /// 一半是死的时整批要等好几轮截止；让槽后死源
    /// 吞吐翻倍。实际同时在测的封顶并发的 2 倍，
    /// 不无限堆连接。
    @MainActor
    private static func probeLane(
        groups: [[Site]],
        concurrency: Int,
        softSeconds: TimeInterval,
        initialConcurrency: Int? = nil,
        work: @escaping (Site) async -> Result,
        onProgress: (Site, Result) -> Void
    ) async {
        guard !groups.isEmpty else { return }
        let cap = max(1, concurrency)
        let hardCap = cap * 2
        // 当前放行上限：首批小、快速爬坡到 cap；
        // 不传 initialConcurrency 的小道直接全开。
        var currentCap = min(
            cap, max(1, initialConcurrency ?? cap))
        var index = 0
        var inFlight = 0
        var slotsUsed = 0
        var returned = Set<Int>()
        var softFired = Set<Int>()
        await withTaskGroup(of: LaneEvent.self) { group in
            func enqueue() {
                while index < groups.count,
                      slotsUsed < currentCap, inFlight < hardCap {
                    let current = index
                    index += 1
                    slotsUsed += 1
                    inFlight += 1
                    let site = groups[current][0]
                    group.addTask {
                        .result(current, await work(site))
                    }
                    group.addTask {
                        try? await Task.sleep(nanoseconds:
                            UInt64(softSeconds * 1_000_000_000))
                        return .softExpired(current)
                    }
                }
            }
            enqueue()
            if currentCap < cap {
                group.addTask {
                    try? await Task.sleep(nanoseconds: UInt64(
                        rampIntervalSeconds * 1_000_000_000))
                    return .ramp
                }
            }
            events: for await event in group {
                if Task.isCancelled {
                    group.cancelAll()
                    break events
                }
                switch event {
                case .ramp:
                    currentCap = nextRampConcurrency(
                        current: currentCap, cap: cap)
                    enqueue()
                    if currentCap < cap, index < groups.count {
                        group.addTask {
                            try? await Task.sleep(
                                nanoseconds: UInt64(
                                    rampIntervalSeconds
                                        * 1_000_000_000))
                            return .ramp
                        }
                    }
                case .softExpired(let current):
                    // 已回来或已让过槽的不重复让。
                    if !returned.contains(current),
                       !softFired.contains(current) {
                        softFired.insert(current)
                        slotsUsed -= 1
                        enqueue()
                    }
                case .result(let current, let result):
                    returned.insert(current)
                    inFlight -= 1
                    if !softFired.contains(current) {
                        slotsUsed -= 1
                    }
                    for site in groups[current] {
                        onProgress(site, result)
                    }
                    if returned.count == groups.count {
                        // 全部有结果了，不等剩下的让槽计时器。
                        group.cancelAll()
                        break events
                    }
                    enqueue()
                }
            }
        }
    }

    /// 一键整理排序：可用源按速度升序、无片单源靠后、
    /// 失效源单独列出待隐藏。纯函数，测速/检测两处共用。
    static func organizedOrder(
        results: [(site: Site, result: Result)]
    ) -> (order: [String], failed: [String]) {
        var seen = Set<String>()
        let unique = results.filter { seen.insert($0.site.key).inserted }
        let ok = unique
            .filter { $0.result.outcome == .ok }
            .sorted { $0.result.ms < $1.result.ms }
        let empty = unique.filter { $0.result.outcome == .empty }
        let failed = unique.filter { $0.result.isFailed }
        return ((ok + empty).map { $0.site.key },
                failed.map { $0.site.key })
    }

    /// 把底层错误翻成一句人话，检测页直接显示。
    static func reason(for error: Error, site: Site) -> String {
        if let playerError = error as? PlayerError {
            switch playerError {
            case .http(let code):
                return code == 403 ? "HTTP 403 被拦截" : "HTTP \(code)"
            case .badURL: return "地址无效"
            case .emptyResponse: return "返回为空"
            case .unsupportedSite: return "类型不支持"
            default:
                return String((playerError.errorDescription ?? "失败").prefix(40))
            }
        }
        if let pluginError = error as? PluginError {
            switch pluginError {
            case .timeout: return "插件超时"
            case .jarUnsupported: return "需 JAR 网关"
            case .jarMissing: return "订阅缺 JAR 地址"
            case .scriptFetch(let message):
                return message.contains("网关")
                    ? "JAR 网关失败" : "插件脚本加载失败"
            case .missingFunction: return "插件缺接口"
            case .unsupportedAsset: return "插件缺内置库"
            case .jsException(_, let message):
                return "插件出错：\(String(message.prefix(30)))"
            case .unsupportedKind: return "类型不支持"
            }
        }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .timedOut: return "超时"
            case .cannotFindHost, .dnsLookupFailed: return "域名解析失败"
            case .cannotConnectToHost: return "连不上服务器"
            case .networkConnectionLost: return "网络中断"
            case .notConnectedToInternet: return "没网络"
            case .secureConnectionFailed, .serverCertificateUntrusted,
                 .serverCertificateHasBadDate,
                 .serverCertificateNotYetValid:
                return "证书问题"
            case .unsupportedURL, .badURL: return "地址无效"
            default: return "网络错误"
            }
        }
        if error is DecodingError { return "返回格式不对" }
        return String(
            ((error as? LocalizedError)?.errorDescription ?? "失败")
                .prefix(40))
    }
}

extension String.Encoding {
    static let gb18030 = String.Encoding(
        rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        )
    )
}

// MARK: - Live playlist parsers (M3U / TXT)

enum PlaylistParser {
    static func parse(_ text: String) -> [LiveChannel] {
        if text.contains("#EXTM3U") || text.contains("#EXTINF") {
            return parseM3U(text)
        }
        return parseTXT(text)
    }

    static func parseM3U(_ text: String) -> [LiveChannel] {
        var channels: [LiveChannel] = []
        var pendingName: String?
        var pendingGroup = "直播"
        var pendingLogo: String?
        var pendingTvgId: String?
        var pendingCatchup: LiveCatchup?
        // #EXTM3U 头上写的 catchup 是全表默认，单台没写时用它。
        var headerCatchup: LiveCatchup?

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#EXTM3U") {
                headerCatchup = catchup(in: line) ?? headerCatchup
            } else if line.hasPrefix("#EXTINF") {
                pendingGroup = attribute("group-title", in: line) ?? "直播"
                pendingLogo = attribute("tvg-logo", in: line)
                pendingTvgId = attribute("tvg-id", in: line)
                pendingCatchup = catchup(in: line)
                // 台名在最后一个属性引号后的逗号之后；
                // catchup-source 模板里可能带逗号，不能简单
                // 按逗号切最后一截。
                if let quote = line.range(of: "\",",
                                          options: .backwards) {
                    pendingName = String(line[quote.upperBound...])
                        .trimmingCharacters(in: .whitespaces)
                } else {
                    pendingName = line.components(separatedBy: ",").last?
                        .trimmingCharacters(in: .whitespaces)
                }
            } else if line.hasPrefix("http"), let name = pendingName, !name.isEmpty {
                channels.append(LiveChannel(
                    name: name, group: pendingGroup,
                    urlString: line, logo: pendingLogo,
                    tvgId: pendingTvgId,
                    catchup: pendingCatchup ?? headerCatchup
                ))
                pendingName = nil
                pendingLogo = nil
                pendingTvgId = nil
                pendingCatchup = nil
            }
        }
        return channels
    }

    /// 解析 #EXTINF / #EXTM3U 里的回放声明：
    /// catchup="default|append|shift|flussonic|xtream|vod"、
    /// catchup-source="模板"、catchup-days="7"（也有写
    /// catchup-time 小时数）、tvg-rec="1"。
    /// 只写了模板/天数没写类型时按 default 处理。
    static func catchup(in line: String) -> LiveCatchup? {
        let type = attribute("catchup", in: line)?
            .trimmingCharacters(in: .whitespaces).lowercased()
        let source = attribute("catchup-source", in: line)
        var days = attribute("catchup-days", in: line).flatMap(Double.init)
        if days == nil,
           let hours = attribute("catchup-time", in: line)
               .flatMap(Double.init), hours > 0 {
            days = hours / 24
        }
        let recorded = attribute("tvg-rec", in: line)
        let hasRec = recorded != nil && recorded != "0"
        guard type != nil || source != nil || days != nil || hasRec
        else { return nil }
        return LiveCatchup(type: type ?? "default",
                           source: source, days: days)
    }

    private static func attribute(_ name: String, in line: String) -> String? {
        // 属性名前带空格精确匹配：找 catchup 时不能误中
        // catchup-source / catchup-days。
        let needle = " \(name)=\""
        let range = line.range(of: needle)
            ?? line.range(of: "\(name)=\"")
        guard let start = range else { return nil }
        let rest = line[start.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        let value = String(rest[..<end])
        return value.isEmpty ? nil : value
    }

    /// TVBox TXT format:
    ///   分组名,#genre#
    ///   频道名,http://...  (multiple URLs separated by #)
    static func epgURL(in text: String) -> String? {
        for line in text.components(separatedBy: .newlines) where line.hasPrefix("#EXTM3U") {
            return attribute("x-tvg-url", in: line) ?? attribute("url-tvg", in: line)
        }
        return nil
    }

    static func parseTXT(_ text: String) -> [LiveChannel] {
        var channels: [LiveChannel] = []
        var group = "直播"

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            if line.contains("#genre#") {
                group = line.components(separatedBy: ",").first?
                    .trimmingCharacters(in: .whitespaces) ?? group
                continue
            }
            let parts = line.components(separatedBy: ",")
            guard parts.count >= 2 else { continue }
            let name = parts[0].trimmingCharacters(in: .whitespaces)
            let urls = parts.dropFirst().joined(separator: ",")
                .components(separatedBy: "#")
            for url in urls {
                let trimmed = url.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("http"), !name.isEmpty {
                    channels.append(LiveChannel(
                        name: name, group: group,
                        urlString: trimmed, logo: nil
                    ))
                }
            }
        }
        return channels
    }
}


/// MacCMS XML API (TVBox type 0): <rss><class><ty id="1">电影</ty></class>
/// <list><video><id>..</id><name>..</name><dl><dd flag="线路">集$url#..</dd></dl>
enum XMLCMSParser {
    static func parse(_ data: Data) -> APIClient.CMSResponse {
        let delegate = Delegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        var response = APIClient.CMSResponse()
        response.list = delegate.videos
        response.categories = delegate.categories
        return response
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        var videos: [APIClient.CMSVod] = []
        var categories: [APIClient.CMSClass] = []
        private var fields: [String: String] = [:]
        private var element = ""
        private var inVideo = false
        private var playFrom: [String] = []
        private var playURL: [String] = []
        private var ddFlag = ""
        private var tyId = ""

        func parser(_ parser: XMLParser, didStartElement elementName: String,
                    namespaceURI: String?, qualifiedName qName: String?,
                    attributes attributeDict: [String: String] = [:]) {
            element = elementName
            if elementName == "video" {
                inVideo = true; fields = [:]; playFrom = []; playURL = []
            }
            if elementName == "dd" { ddFlag = attributeDict["flag"] ?? "线路" }
            if elementName == "ty" { tyId = attributeDict["id"] ?? "" }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            fields[element, default: ""] += string
        }

        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            if let text = String(data: CDATABlock, encoding: .utf8) {
                fields[element, default: ""] += text
            }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String,
                    namespaceURI: String?, qualifiedName qName: String?) {
            switch elementName {
            case "dd":
                playFrom.append(ddFlag)
                playURL.append((fields["dd"] ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines))
                fields["dd"] = ""
            case "ty":
                let name = (fields["ty"] ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !tyId.isEmpty, !name.isEmpty {
                    categories.append(.init(typeId: tyId, typeName: name))
                }
                fields["ty"] = ""
            case "video":
                func f(_ key: String) -> String? {
                    let value = (fields[key] ?? "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    return value.isEmpty ? nil : value
                }
                videos.append(.init(
                    vodId: f("id") ?? UUID().uuidString,
                    title: f("name") ?? "未命名",
                    pic: f("pic"),
                    remarks: f("state") ?? f("remarks") ?? f("note"),
                    year: f("year"), area: f("area"),
                    typeName: f("type"), actor: f("actor"),
                    director: f("director"), content: f("des"),
                    playFrom: playFrom.isEmpty ? nil : playFrom.joined(separator: "$$$"),
                    playURL: playURL.isEmpty ? nil : playURL.joined(separator: "$$$")
                ))
                inVideo = false
            default:
                break
            }
            _ = inVideo
        }
    }
}

final class DetailRaceBox: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation:
        CheckedContinuation<VodItem?, Never>?
    init(_ continuation:
         CheckedContinuation<VodItem?, Never>) {
        self.continuation = continuation
    }
    func finish(_ value: VodItem?) {
        lock.lock()
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume(returning: value)
    }
}
