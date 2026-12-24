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
        _ urlString: String, headers: [String: String]
    ) async throws -> String {
        guard let url = normalizedURL(urlString) else {
            throw PlayerError.badURL(urlString)
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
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

    /// 探活专用单次请求：CMS 只打一枪 ac=list（分类与片单
    /// 通常同在这一包里），5 秒超时、不重试；插件只调一次
    /// home。旧探活走 catalog 全套兜底（片单→分类→重试→
    /// 再重试），一个死源能耗两三分钟，多仓几百个源时
    /// 检测永远跑不完，看起来像检测失效。
    static func probeResponse(site: Site) async throws -> CMSResponse {
        if site.isPlugin {
            let json = try await PluginEngine.call(
                site: site, function: "home", args: [true])
            return try decodeCMS(json)
        }
        return try await cmsRequest(
            site: site,
            query: [URLQueryItem(name: "ac", value: "list")],
            timeout: 5, retries: 0)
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
        let response = try await cmsRequest(site: site, query: [
            URLQueryItem(name: "ac", value: "detail"),
            URLQueryItem(name: "wd", value: keyword)
        ])
        return response.list.map { $0.toVodItem(site: site) }
    }

    static func detail(site: Site, vodId: String) async throws -> VodItem? {
        if site.isPlugin {
            let json = try await PluginEngine.call(
                site: site, function: "detail", args: [vodId]
            )
            return try decodeCMS(json).list.first?.toVodItem(site: site)
        }
        let response = try await cmsRequest(site: site, query: [
            URLQueryItem(name: "ac", value: "detail"),
            URLQueryItem(name: "ids", value: vodId)
        ])
        return response.list.first?.toVodItem(site: site)
    }
}

extension APIClient {
    static func decodeCMS(_ json: String) throws -> CMSResponse {
        guard let data = json.data(using: .utf8), !data.isEmpty else {
            return CMSResponse()
        }
        return try decodeCMSResponse(data)
    }

    struct PlayResult {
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
            return PlayResult(url: episodeURL, headers: [:], needsSniffing: false)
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
                return PlayResult(url: json, headers: [:], needsSniffing: false)
            }
            throw PlayerError.emptyResponse
        }
        return PlayResult(
            url: url,
            headers: response.header ?? [:],
            needsSniffing: (response.parse ?? 0) == 1 || (response.jx ?? 0) == 1
        )
    }
}

// MARK: - 源探活（测速/检测共用）

/// 统一探活：CMS 与插件分两条并发道（32 / 4）并行跑、
/// 相同源只测一次、单源单请求短超时加硬截止，
/// 结果分可用 / 无片单 / 失效（带原因）三类。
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

    /// 单源探活硬截止：CMS 单请求 5 秒超时、6 秒截止；
    /// 插件要拉脚本/起引擎，JAR 还要经网关下载转换+起 JVM，
    /// 冷启动几十秒是常态，10 秒截止会把活源整排误判超时
    /// （真机实测）。插件给 45 秒，CMS 道不受影响先出结果，
    /// 插件道随后陆续出；到点判超时让出槽位。
    static func deadline(for site: Site) -> TimeInterval {
        site.isPlugin ? 45 : 6
    }

    /// CMS 道并发上限。探活是单请求小包，32 路并行
    /// 在普通宽带下没问题；旧版 8 路时几百个源光排队
    /// 就要几分钟，看起来像检测卡死。
    static let cmsConcurrency = 32
    /// 插件道并发上限：JS/JAR 探活重（拉脚本、起引擎、
    /// 走网关），网关是免费小机器，8 路齐发会把网关压爆
    /// 整排超时（真机实测），限 4 路；且不占 CMS 槽位。
    static let pluginConcurrency = 4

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
            return outcome(for: try await APIClient.probeResponse(site: site))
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

    /// 批量探活：相同源去重只测一次，CMS 与插件分道
    /// 并行（互不堵槽位），逐个回调进度（主线程）。
    /// concurrency 是 CMS 道上限，插件道固定 pluginConcurrency；
    /// 插件道开跑前先唤醒网关（休眠唤醒不算进各源截止）。
    @MainActor
    static func probeAll(
        sites: [Site],
        concurrency: Int = cmsConcurrency,
        warmGateway: Bool = true,
        work: @escaping (Site) async -> Result = { site in
            await SiteProbe.probe(site: site)
        },
        onProgress: (Site, Result) -> Void
    ) async {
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
        let cmsGroups = groups.filter { !$0[0].isPlugin }
        let pluginGroups = groups.filter { $0[0].isPlugin }
        async let cmsDone: Void = probeLane(
            groups: cmsGroups, concurrency: concurrency,
            work: work, onProgress: onProgress)
        async let pluginDone: Void = probePluginLane(
            groups: pluginGroups, warmGateway: warmGateway,
            work: work, onProgress: onProgress)
        _ = await (cmsDone, pluginDone)
    }

    @MainActor
    private static func probePluginLane(
        groups: [[Site]],
        warmGateway: Bool,
        work: @escaping (Site) async -> Result,
        onProgress: (Site, Result) -> Void
    ) async {
        guard !groups.isEmpty else { return }
        if warmGateway {
            await JarPluginEngine.warmGateway()
        }
        await probeLane(
            groups: groups, concurrency: pluginConcurrency,
            work: work, onProgress: onProgress)
    }

    @MainActor
    private static func probeLane(
        groups: [[Site]],
        concurrency: Int,
        work: @escaping (Site) async -> Result,
        onProgress: (Site, Result) -> Void
    ) async {
        var index = 0
        await withTaskGroup(of: (Int, Result).self) { group in
            func enqueue() {
                guard index < groups.count else { return }
                let current = index
                index += 1
                let site = groups[current][0]
                group.addTask { (current, await work(site)) }
            }
            for _ in 0..<min(max(1, concurrency), groups.count) {
                enqueue()
            }
            for await (current, result) in group {
                for site in groups[current] {
                    onProgress(site, result)
                }
                enqueue()
            }
        }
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
