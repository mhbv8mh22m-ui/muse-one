import Foundation

/// JAR（csp_）插件支持。
///
/// JAR 里是 Android DEX 字节码，iOS 没有 DEX 运行时、也不能下载执行
/// 远程代码，所以分三层落地，覆盖绝大多数 csp_ 源：
/// 1. 通用规则类（csp_XBPQ / XBiubiu 等）：ext 本身就是截取规则 JSON，
///    在本机原生解释规则抓站，不需要跑 JAR；
/// 2. App 接口类（csp_AppYs / AppRJ 等）：ext 是采集接口地址，
///    直接按 MacCMS JSON 接口调用；
/// 3. 其余专有类：走用户自备的远程 JAR 网关（设置 → 插件源里填地址），
///    由网关在 Android Worker 里执行 DEX，本机只收标准 CMS JSON。
enum JarPluginEngine {

    static func call(site: Site, function: String,
                     args: [Any]) async throws -> String {
        let className = String(site.api.dropFirst("csp_".count))

        // 1) 规则类：ext 里带「分类url」的都按 XBPQ 规则解释。
        if let rule = try? await loadRule(site: site),
           rule["分类url"] != nil || ruleClasses.contains(className) {
            return try await XBPQRuleEngine.call(
                site: site, rule: rule, function: function, args: args)
        }
        // 2) App 接口类 / ext 直接是采集接口。
        if let apiBase = appAPIBase(site: site, className: className) {
            return try await callAppAPI(
                base: apiBase, function: function, args: args)
        }
        // 3) 远程网关兜底。jar 为空/还是相对路径时别发网关
        // 吃 502，当场说清是订阅没带顶层 spider。
        let jar = cleanJarURL(site.jar) ?? ""
        guard jar.lowercased().hasPrefix("http://")
                || jar.lowercased().hasPrefix("https://") else {
            throw PluginError.jarMissing(site.name, className)
        }
        if let gateway = gatewayURL() {
            return try await callGateway(
                gateway: gateway, site: site,
                function: function, args: args)
        }
        throw PluginError.jarUnsupported(site.name, className)
    }

    private static let ruleClasses: Set<String> = [
        "XBPQ", "XBiubiu", "XYQHiker", "XYQ", "XPath", "XPathFilter",
    ]

    // MARK: ext / jar 地址清洗

    /// spider/jar 字段常带 `;md5;xxxx` 后缀，只取地址部分。
    static func cleanJarURL(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let first = raw.components(separatedBy: ";").first ?? raw
        let trimmed = first.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// 顶层 spider 常写相对路径（./jar/spider.jar;md5;…），
    /// 必须按订阅地址拼成完整 URL 再发网关，否则网关判地址不合法回 502。
    static func resolvedJarURL(_ raw: String?,
                               against base: String?) -> String? {
        guard let cleaned = cleanJarURL(raw) else { return nil }
        if cleaned.hasPrefix("http") {
            return APIClient.percentEncodedURLString(cleaned)
        }
        guard let base, let baseURL = APIClient.normalizedURL(base),
              let resolved = URL(
                string: APIClient.percentEncodedURLString(cleaned),
                relativeTo: baseURL)
        else { return cleaned }
        return resolved.absoluteString
    }

    /// ext 可能是规则 JSON、规则文件 URL、或采集接口 URL。
    static func loadRule(site: Site) async throws -> [String: String] {
        guard let ext = site.ext?.trimmingCharacters(in: .whitespaces),
              !ext.isEmpty else { return [:] }
        var text = ext
        if ext.hasPrefix("http"), !ext.contains("{") {
            // 规则文件 URL；采集接口 URL 不是规则，拉回来也解析不出字段。
            text = (try? await APIClient.fetchText(ext)) ?? ""
        }
        guard let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let dict = object as? [String: Any] else { return [:] }
        var rule: [String: String] = [:]
        for (key, value) in dict {
            if let string = value as? String {
                rule[key] = string
            } else if let number = value as? NSNumber {
                rule[key] = number.stringValue
            }
        }
        return rule
    }

    // MARK: App 接口类

    static func appAPIBase(site: Site, className: String) -> String? {
        let appClasses: Set<String> = [
            "AppYs", "AppYsV2", "AppRJ", "AppMao", "AppSK", "AppGet",
            "AppFox", "App99", "AppTT", "AppQi",
        ]
        guard let ext = site.ext?.trimmingCharacters(in: .whitespaces),
              !ext.isEmpty else { return nil }
        var candidate: String?
        if ext.hasPrefix("http") {
            candidate = ext
        } else if let data = ext.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data),
                  let dict = object as? [String: Any] {
            for key in ["url", "api", "host", "site"] {
                if let value = dict[key] as? String,
                   value.hasPrefix("http") {
                    candidate = value
                    break
                }
            }
        }
        guard let base = candidate else { return nil }
        let looksLikeAPI = base.contains("api.php")
            || base.contains("provide/vod") || base.contains("/app/")
            || base.hasSuffix("/app")
        guard appClasses.contains(className) || looksLikeAPI else {
            return nil
        }
        return normalizeAppBase(base)
    }

    /// 苹果 CMS App 接口：…/api.php/app/ 后面要接 video；
    /// provide/vod 直接带查询即可。
    static func normalizeAppBase(_ base: String) -> String {
        var value = base.trimmingCharacters(in: .whitespaces)
        if value.hasSuffix("/api.php/app/") || value.hasSuffix("/api.php/app") {
            value = value.hasSuffix("/") ? value + "video" : value + "/video"
        }
        return value
    }

    private static func callAppAPI(base: String, function: String,
                                   args: [Any]) async throws -> String {
        func fetch(_ query: [URLQueryItem]) async throws -> String {
            guard var components = URLComponents(string: base) else {
                throw PlayerError.badURL(base)
            }
            var items = components.queryItems ?? []
            items.append(contentsOf: query)
            components.queryItems = items
            guard let url = components.url else {
                throw PlayerError.badURL(base)
            }
            return try await APIClient.fetchText(url.absoluteString)
        }
        switch function {
        case "home":
            // 分类 + 首页列表合并，和 JS 插件 home 的返回形状一致。
            async let classes = fetch([URLQueryItem(name: "ac", value: "list")])
            async let list = fetch([
                URLQueryItem(name: "ac", value: "detail"),
                URLQueryItem(name: "pg", value: "1"),
            ])
            var merged: [String: Any] = [:]
            for text in [try await classes, try await list] {
                if let data = text.data(using: .utf8),
                   let object = try? JSONSerialization.jsonObject(with: data),
                   let dict = object as? [String: Any] {
                    for (key, value) in dict where merged[key] == nil {
                        merged[key] = value
                    }
                }
            }
            return jsonString(merged)
        case "category":
            var query = [
                URLQueryItem(name: "ac", value: "detail"),
                URLQueryItem(name: "pg", value: "\(intArg(args, 1, 1))"),
            ]
            let tid = stringArg(args, 0)
            if !tid.isEmpty {
                query.append(URLQueryItem(name: "t", value: tid))
            }
            return try await fetch(query)
        case "search":
            return try await fetch([
                URLQueryItem(name: "ac", value: "detail"),
                URLQueryItem(name: "wd", value: stringArg(args, 0)),
            ])
        case "detail":
            return try await fetch([
                URLQueryItem(name: "ac", value: "detail"),
                URLQueryItem(name: "ids", value: stringArg(args, 0)),
            ])
        case "play":
            return jsonString(["parse": 0, "url": stringArg(args, 1)])
        default:
            return "{}"
        }
    }

    // MARK: 远程 JAR 网关

    static func gatewayURL() -> URL? {
        normalizeGatewayURL(
            UserDefaults.standard.string(forKey: "jarGatewayURL") ?? "")
    }

    /// 地址容错：少写 https://、带空格/换行/引号都认，
    /// 否则填了也判无效、界面只说「去填网关」，像没修复。
    static func normalizeGatewayURL(_ raw: String) -> URL? {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        if !value.lowercased().hasPrefix("http://"),
           !value.lowercased().hasPrefix("https://") {
            value = "https://" + value
        }
        guard let parsed = URL(string: value),
              let host = parsed.host, host.contains(".") else {
            return nil
        }
        if value.contains("/v1/spider/invoke") {
            return parsed
        }
        return URL(string: value.hasSuffix("/")
            ? value + "v1/spider/invoke"
            : value + "/v1/spider/invoke")
    }

    /// 网关健康检查地址：调用地址去掉 /v1/spider/invoke 换 /health。
    static func gatewayHealthURL(for invokeURL: URL) -> URL? {
        var text = invokeURL.absoluteString
        let suffix = "/v1/spider/invoke"
        if text.hasSuffix(suffix) {
            text = String(text.dropLast(suffix.count))
        }
        return URL(string: text + "/health")
    }

    /// 批量探活前先唤醒网关：免费网关闲置休眠，首次调用
    /// 光唤醒就可能几十秒；不先唤醒，第一批插件源会把
    /// 唤醒时间算进自己的探活截止，整排误判超时。
    /// 没填网关直接返回；唤醒失败也不拦探活（各源自己报）。
    static func warmGateway() async {
        guard let invoke = gatewayURL(),
              let health = gatewayHealthURL(for: invoke) else { return }
        var request = URLRequest(url: health)
        request.timeoutInterval = 50
        request.cachePolicy = .reloadIgnoringLocalCacheData
        _ = try? await URLSession.shared.data(for: request)
    }

    /// 点「确定保存」后当场验一下网关通不通，结果显示在
    /// 按钮下方；免费网关休眠唤醒慢，给足 45 秒。
    static func checkGatewayHealth(rawURL: String) async -> Bool {
        guard let invoke = normalizeGatewayURL(rawURL),
              let health = gatewayHealthURL(for: invoke) else {
            return false
        }
        var request = URLRequest(url: health)
        request.timeoutInterval = 45
        request.cachePolicy = .reloadIgnoringLocalCacheData
        do {
            let (_, response) = try await URLSession.shared
                .data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return false
            }
            return (200..<300).contains(http.statusCode)
        } catch {
            return false
        }
    }

    static func callGateway(gateway: URL, site: Site,
                                    function: String,
                                    args: [Any]) async throws -> String {
        var arguments: [String: Any] = [:]
        switch function {
        case "home":
            arguments["filter"] = true
        case "category":
            arguments = ["tid": stringArg(args, 0),
                         "page": intArg(args, 1, 1), "filter": true,
                         "extend": [String: String]()]
        case "search":
            arguments = ["keyword": stringArg(args, 0),
                         "quick": false, "page": intArg(args, 2, 1)]
        case "detail":
            arguments = ["ids": [stringArg(args, 0)]]
        case "play":
            arguments = ["flag": stringArg(args, 0),
                         "id": stringArg(args, 1),
                         "vipFlags": [String]()]
        default:
            break
        }
        let payload: [String: Any] = [
            "version": 1,
            "action": function,
            "site": [
                "key": site.key, "name": site.name, "api": site.api,
                "type": site.type,
                "jar": cleanJarURL(site.jar) ?? "",
                "ext": site.ext ?? "",
            ],
            "arguments": arguments,
        ]
        var request = URLRequest(url: gateway)
        request.httpMethod = "POST"
        // 免费网关闲置会休眠，首次唤醒可能几十秒，别 30 秒就放弃。
        request.timeoutInterval = 90
        request.setValue("application/json",
                         forHTTPHeaderField: "Content-Type")
        let token = (UserDefaults.standard.string(
            forKey: "jarGatewayToken") ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !token.isEmpty {
            request.setValue("Bearer \(token)",
                             forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse,
           !(200..<300).contains(http.statusCode) {
            // 网关错误体里有具体原因（地址不合法/缺垫片等），
            // 显示出来，别只报一个 HTTP 码让人猜是源还是插件问题。
            var detail = ""
            if let object = try? JSONSerialization.jsonObject(with: data),
               let dict = object as? [String: Any],
               let message = dict["error"] as? String
                   ?? dict["message"] as? String,
               !message.isEmpty {
                detail = "：\(message)"
            }
            throw PluginError.scriptFetch(
                "插件网关返回 HTTP \(http.statusCode)\(detail)")
        }
        let text = String(data: data, encoding: .utf8) ?? ""
        // 网关可直接回 CMS JSON，也可包一层 {result|data|error}。
        if let object = try? JSONSerialization.jsonObject(with: data),
           let dict = object as? [String: Any] {
            if let message = dict["error"] as? String
                ?? dict["message"] as? String,
               dict["list"] == nil, dict["class"] == nil,
               dict["url"] == nil {
                throw PluginError.scriptFetch("插件网关：\(message)")
            }
            for key in ["result", "data"] {
                if let inner = dict[key] as? String { return inner }
                if let inner = dict[key] as? [String: Any] {
                    return jsonString(inner)
                }
            }
        }
        return text
    }

    // MARK: 小工具

    static func stringArg(_ args: [Any], _ index: Int) -> String {
        guard args.indices.contains(index) else { return "" }
        if let value = args[index] as? String { return value }
        if let value = args[index] as? NSNumber { return value.stringValue }
        return "\(args[index])"
    }

    static func intArg(_ args: [Any], _ index: Int, _ fallback: Int) -> Int {
        guard args.indices.contains(index) else { return fallback }
        if let value = args[index] as? Int { return value }
        if let value = args[index] as? NSNumber { return value.intValue }
        return Int(stringArg(args, index)) ?? fallback
    }

    static func jsonString(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let text = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return text
    }
}

// MARK: - XBPQ 规则解释器

enum XBPQRuleEngine {

    static func call(site: Site, rule: [String: String],
                     function: String, args: [Any]) async throws -> String {
        switch function {
        case "home":
            let categories = parseCategories(rule)
            var list: [[String: Any]] = []
            if let first = categories.first {
                list = (try? await categoryItems(
                    rule: rule, categoryId: first.id,
                    categoryName: first.name, page: 1)) ?? []
            }
            return JarPluginEngine.jsonString([
                "class": categories.map {
                    ["type_id": $0.id, "type_name": $0.name]
                },
                "list": list,
            ])
        case "category":
            let tid = JarPluginEngine.stringArg(args, 0)
            let name = parseCategories(rule)
                .first { $0.id == tid }?.name ?? tid
            let items = try await categoryItems(
                rule: rule, categoryId: tid, categoryName: name,
                page: JarPluginEngine.intArg(args, 1, 1))
            return JarPluginEngine.jsonString(["list": items])
        case "search":
            let items = try await searchItems(
                rule: rule,
                keyword: JarPluginEngine.stringArg(args, 0),
                page: JarPluginEngine.intArg(args, 2, 1))
            return JarPluginEngine.jsonString(["list": items])
        case "detail":
            let item = try await detailItem(
                rule: rule, vodId: JarPluginEngine.stringArg(args, 0))
            return JarPluginEngine.jsonString(["list": [item]])
        case "play":
            return try await playResult(
                rule: rule, episodeURL: JarPluginEngine.stringArg(args, 1))
        default:
            return "{}"
        }
    }

    // MARK: 分类

    struct RuleCategory: Equatable { var id: String; var name: String }

    /// 「分类」两种写法：电影$1#剧集$2，或海阔式 电影&剧集 + 分类值 1&2。
    static func parseCategories(_ rule: [String: String]) -> [RuleCategory] {
        let raw = rule["分类"] ?? ""
        guard !raw.isEmpty else {
            return [RuleCategory(id: "1", name: "全部")]
        }
        if raw.contains("$") {
            return raw.components(separatedBy: "#").compactMap { part in
                let pair = part.components(separatedBy: "$")
                guard pair.count >= 2 else { return nil }
                return RuleCategory(id: pair[1].trimmingCharacters(in: .whitespaces),
                                    name: pair[0].trimmingCharacters(in: .whitespaces))
            }
        }
        let names = raw.components(separatedBy: "&")
        let values = (rule["分类值"] ?? "").components(separatedBy: "&")
        return names.enumerated().map { index, name in
            RuleCategory(
                id: index < values.count && !values[index].isEmpty
                    ? values[index] : "\(index + 1)",
                name: name.trimmingCharacters(in: .whitespaces))
        }
    }

    static func categoryURL(rule: [String: String], categoryId: String,
                            page: Int) -> String {
        var url = rule["分类url"] ?? rule["主页url"] ?? ""
        // 末尾 ;;xxx 是给 JAR 的附加标记，不是地址的一部分。
        if let range = url.range(of: ";;") {
            url = String(url[..<range.lowerBound])
        }
        let replacements = [
            "{cateId}": categoryId, "{catePg}": "\(page)",
            "{pg}": "\(page)", "{area}": "", "{class}": "",
            "{year}": "", "{by}": "", "{lang}": "", "{letter}": "",
            "{cate}": categoryId,
        ]
        for (key, value) in replacements {
            url = url.replacingOccurrences(of: key, with: value)
        }
        // 第一页模板 [xxx] 表示仅第一页带这段。
        if page <= 1 {
            url = url.replacingOccurrences(of: "[", with: "")
                .replacingOccurrences(of: "]", with: "")
        } else if let open = url.firstIndex(of: "["),
                  let close = url.firstIndex(of: "]"), open < close {
            url.removeSubrange(open...close)
        }
        return url
    }

    // MARK: 列表 / 搜索

    private static func categoryItems(
        rule: [String: String], categoryId: String,
        categoryName: String, page: Int
    ) async throws -> [[String: Any]] {
        let url = categoryURL(rule: rule, categoryId: categoryId, page: page)
        let html = try await fetchPage(rule: rule, url: url)
        return extractItems(html: html, rule: rule, pageURL: url,
                            context: categoryName, search: false)
    }

    private static func searchItems(
        rule: [String: String], keyword: String, page: Int
    ) async throws -> [[String: Any]] {
        let encoded = keyword.addingPercentEncoding(
            withAllowedCharacters: .urlQueryAllowed) ?? keyword
        var candidates: [String] = []
        if let searchURL = rule["搜索url"], !searchURL.isEmpty {
            candidates.append(searchURL
                .replacingOccurrences(of: "{wd}", with: encoded)
                .replacingOccurrences(of: "{catePg}", with: "\(page)")
                .replacingOccurrences(of: "{pg}", with: "\(page)"))
        } else if let origin = origin(of: rule) {
            // MacCMS 常见搜索路径，挨个试，哪个出结果用哪个。
            candidates = [
                "\(origin)/vodsearch/\(encoded)----------\(page)---.html",
                "\(origin)/index.php/vod/search/wd/\(encoded).html",
                "\(origin)/search.html?wd=\(encoded)",
                "\(origin)/?wd=\(encoded)",
            ]
        }
        for candidate in candidates {
            guard let html = try? await fetchPage(rule: rule, url: candidate)
            else { continue }
            let items = extractItems(html: html, rule: rule,
                                     pageURL: candidate,
                                     context: "搜索", search: true)
            let matched = items.filter {
                ($0["vod_name"] as? String)?.contains(keyword) == true
            }
            if !matched.isEmpty { return matched }
            if candidates.count == 1, !items.isEmpty { return items }
        }
        return []
    }

    static func extractItems(html: String, rule: [String: String],
                             pageURL: String, context: String,
                             search: Bool) -> [[String: Any]] {
        var body = html
        let secondRule = search
            ? (rule["搜索二次截取"] ?? rule["二次截取"])
            : rule["二次截取"]
        if let secondRule, !secondRule.isEmpty {
            body = cut(body, rule: secondRule, context: context) ?? body
        }
        let arrayRule = search
            ? (rule["搜索数组"] ?? rule["数组"]) : rule["数组"]
        var blocks: [String] = []
        if let arrayRule, !arrayRule.isEmpty {
            blocks = extractBlocks(body, rule: arrayRule, context: context)
        }
        if blocks.isEmpty {
            blocks = genericBlocks(body)
        }
        let titleRule = search ? (rule["搜索标题"] ?? rule["标题"]) : rule["标题"]
        let picRule = search ? (rule["搜索图片"] ?? rule["图片"]) : rule["图片"]
        let linkRule = search ? (rule["搜索链接"] ?? rule["链接"]) : rule["链接"]
        let linkPrefix = (search ? rule["搜索链接前缀"] : rule["链接前缀"]) ?? ""
        let linkSuffix = (search ? rule["搜索链接后缀"] : rule["链接后缀"]) ?? ""

        var seen = Set<String>()
        var items: [[String: Any]] = []
        for block in blocks {
            let title = cleanText(field(block, rule: titleRule, context: context)
                ?? firstMatch(block, pattern: #"title="([^"]+)""#)
                ?? firstMatch(block, pattern: #"alt="([^"]+)""#) ?? "")
            var link = field(block, rule: linkRule, context: context)
                ?? firstMatch(block, pattern: #"href="([^"]+)""#) ?? ""
            link = linkPrefix + link + linkSuffix
            let resolved = resolve(link, against: pageURL)
            guard !title.isEmpty, !resolved.isEmpty,
                  seen.insert(resolved).inserted else { continue }
            let pic = field(block, rule: picRule, context: context)
                ?? firstMatch(block, pattern: #"data-original="([^"]+)""#)
                ?? firstMatch(block, pattern: #"data-src="([^"]+)""#)
                ?? firstMatch(block, pattern: #"<img[^>]+src="([^"]+)""#) ?? ""
            let remarks = cleanText(field(
                block, rule: rule["副标题"], context: context)
                ?? firstMatch(block,
                              pattern: #"pic-text[^>]*>([^<]+)<"#) ?? "")
            items.append([
                "vod_id": resolved,
                "vod_name": title,
                "vod_pic": resolve(pic, against: pageURL),
                "vod_remarks": remarks,
            ])
            if items.count >= 60 { break }
        }
        return items
    }

    /// 没写数组规则时的通用海报块：带图片的链接。
    static func genericBlocks(_ html: String) -> [String] {
        guard let regex = try? NSRegularExpression(
            pattern: #"<a\b[^>]*href="[^"]+"[^>]*>.*?</a>"#,
            options: [.dotMatchesLineSeparators, .caseInsensitive])
        else { return [] }
        let range = NSRange(html.startIndex..., in: html)
        return regex.matches(in: html, range: range).compactMap { match in
            guard let r = Range(match.range, in: html) else { return nil }
            let block = String(html[r])
            return block.contains("<img") ? block : nil
        }
    }

    // MARK: 详情 / 播放

    private static func detailItem(
        rule: [String: String], vodId: String
    ) async throws -> [String: Any] {
        let url = resolve(vodId, against: origin(of: rule) ?? "")
        let html = try await fetchPage(rule: rule, url: url)
        let title = cleanText(
            firstMatch(html, pattern: #"<h1[^>]*>([^<]+)</h1>"#)
            ?? firstMatch(html, pattern: #"<title>([^<]+)</title>"#) ?? "")
        let pic = firstMatch(html, pattern: #"data-original="([^"]+)""#)
            ?? firstMatch(html, pattern: #"<img[^>]+src="([^"]+)""#) ?? ""

        // 线路名
        var lineNames: [String] = []
        if let lineRule = rule["线路数组"], !lineRule.isEmpty {
            lineNames = extractBlocks(html, rule: lineRule, context: "")
                .map { cleanText(field($0, rule: rule["线路标题"],
                                       context: "") ?? $0) }
                .filter { !$0.isEmpty && $0.count <= 20 }
        }
        // 每条线路的选集
        var lines: [[String]] = []
        if let playRule = rule["播放数组"], !playRule.isEmpty {
            for block in extractBlocks(html, rule: playRule, context: "") {
                let episodes = extractEpisodes(
                    block, rule: rule, pageURL: url)
                if !episodes.isEmpty { lines.append(episodes) }
            }
        }
        if lines.isEmpty {
            let episodes = extractEpisodes(html, rule: rule, pageURL: url)
            if !episodes.isEmpty { lines = [episodes] }
        }
        if lines.isEmpty, let direct = sniffMediaURL(html) {
            lines = [["正片$\(direct)"]]
        }
        while lineNames.count < lines.count {
            lineNames.append("线路\(lineNames.count + 1)")
        }
        return [
            "vod_id": vodId,
            "vod_name": title,
            "vod_pic": resolve(pic, against: url),
            "vod_remarks": cleanText(field(
                html, rule: rule["影片状态"], context: "") ?? ""),
            "vod_director": cleanText(field(
                html, rule: rule["导演"], context: "") ?? ""),
            "vod_actor": cleanText(field(
                html, rule: rule["主演"], context: "") ?? ""),
            "vod_content": cleanText(field(
                html, rule: rule["简介"], context: "") ?? ""),
            "vod_play_from": lineNames.prefix(lines.count)
                .joined(separator: "$$$"),
            "vod_play_url": lines
                .map { $0.joined(separator: "#") }
                .joined(separator: "$$$"),
        ]
    }

    static func extractEpisodes(_ html: String, rule: [String: String],
                                pageURL: String) -> [String] {
        var blocks: [String] = []
        if let listRule = rule["播放列表"], !listRule.isEmpty {
            blocks = extractBlocks(html, rule: listRule, context: "")
        }
        if blocks.isEmpty {
            // 通用：指向播放页的链接。
            guard let regex = try? NSRegularExpression(
                pattern: #"<a\b[^>]*href="([^"]*(?:play|vodplay)[^"]*)"[^>]*>(.*?)</a>"#,
                options: [.dotMatchesLineSeparators, .caseInsensitive])
            else { return [] }
            let range = NSRange(html.startIndex..., in: html)
            var seen = Set<String>()
            var episodes: [String] = []
            for match in regex.matches(in: html, range: range) {
                guard let hrefRange = Range(match.range(at: 1), in: html),
                      let textRange = Range(match.range(at: 2), in: html)
                else { continue }
                let href = resolve(String(html[hrefRange]), against: pageURL)
                let name = cleanText(String(html[textRange]))
                guard !href.isEmpty, seen.insert(href).inserted else {
                    continue
                }
                episodes.append("\(name.isEmpty ? "正片" : name)$\(href)")
            }
            return episodes
        }
        return blocks.compactMap { block in
            let name = cleanText(field(
                block, rule: rule["播放标题"], context: "")
                ?? firstMatch(block, pattern: #">([^<]+)<"#) ?? "")
            var link = field(block, rule: rule["播放链接"], context: "")
                ?? firstMatch(block, pattern: #"href="([^"]+)""#) ?? ""
            link = (rule["播放链接前缀"] ?? "") + link
                + (rule["播放链接后缀"] ?? "")
            let resolved = resolve(link, against: pageURL)
            guard !resolved.isEmpty else { return nil }
            return "\(name.isEmpty ? "正片" : name)$\(resolved)"
        }
    }

    private static func playResult(
        rule: [String: String], episodeURL: String
    ) async throws -> String {
        if isMediaURL(episodeURL) {
            return JarPluginEngine.jsonString(
                ["parse": 0, "url": episodeURL])
        }
        let url = resolve(episodeURL, against: origin(of: rule) ?? "")
        if let html = try? await fetchPage(rule: rule, url: url),
           let media = sniffMediaURL(html) {
            return JarPluginEngine.jsonString(["parse": 0, "url": media])
        }
        // 嗅不到就交给应用内网页嗅探（parse=1）。
        return JarPluginEngine.jsonString(["parse": 1, "url": url])
    }

    static func isMediaURL(_ value: String) -> Bool {
        let lower = value.lowercased()
        return lower.contains(".m3u8") || lower.contains(".mp4")
            || lower.contains(".mkv") || lower.contains(".flv")
    }

    static func sniffMediaURL(_ html: String) -> String? {
        let unescaped = html
            .replacingOccurrences(of: "\\/", with: "/")
            .replacingOccurrences(of: "&amp;", with: "&")
        if let match = firstMatch(
            unescaped,
            pattern: #"(https?://[^\s"'<>]+\.(?:m3u8|mp4)[^\s"'<>]*)"#) {
            return match
        }
        // MacCMS 播放页 player_aaaa 里的 url 字段。
        if let value = firstMatch(
            unescaped, pattern: #""url"\s*:\s*"([^"]+)""#) {
            let decoded = value.removingPercentEncoding ?? value
            if isMediaURL(decoded) { return decoded }
        }
        return nil
    }

    // MARK: 截取原语

    /// 字段取值：规则带 && 是截取，不带是固定值；支持 + 拼接与 Base64()。
    static func field(_ text: String, rule: String?,
                      context: String) -> String? {
        guard let rule, !rule.isEmpty else { return nil }
        return cut(text, rule: rule, context: context)
    }

    static func cut(_ text: String, rule rawRule: String,
                    context: String) -> String? {
        var rule = variant(rawRule, context: context)
        var decodeBase64 = false
        if rule.hasPrefix("Base64("), rule.hasSuffix(")") {
            decodeBase64 = true
            rule = String(rule.dropFirst("Base64(".count).dropLast())
        }
        // [替换:a>>b#c>>空] 后缀
        var replacements: [(String, String)] = []
        if let open = rule.range(of: "[替换:"),
           let close = rule.range(of: "]", range: open.upperBound..<rule.endIndex) {
            let body = String(rule[open.upperBound..<close.lowerBound])
            for pair in body.components(separatedBy: "#") {
                let parts = pair.components(separatedBy: ">>")
                if parts.count == 2 {
                    replacements.append(
                        (parts[0], parts[1] == "空" ? "" : parts[1]))
                }
            }
            rule.removeSubrange(open.lowerBound..<close.upperBound)
        }
        // [包含:..] / [不包含:..] 是数组筛选，单值截取时忽略。
        if let open = rule.range(of: "["),
           rule.hasSuffix("]"),
           rule[open.lowerBound...].contains("包含:") {
            rule = String(rule[..<open.lowerBound])
        }
        var result: String?
        if rule.contains("+"), !rule.hasPrefix("http") {
            // + 拼接：带 && 的段截取，其余段是字面量。
            var joined = ""
            var anyCut = false
            for part in rule.components(separatedBy: "+") {
                if part.contains("&&") || part.contains("$$") {
                    if let value = cutOnce(text, pattern: part) {
                        joined += value
                        anyCut = true
                    }
                } else {
                    joined += part
                }
            }
            result = anyCut ? joined : nil
        } else if rule.contains("&&") || rule.contains("$$") {
            result = cutOnce(text, pattern: rule)
        } else {
            result = rule // 固定值
        }
        guard var value = result else { return nil }
        for (from, to) in replacements where !from.isEmpty {
            value = value.replacingOccurrences(of: from, with: to)
        }
        if decodeBase64,
           let data = Data(base64Encoded: value),
           let decoded = String(data: data, encoding: .utf8) {
            value = decoded
        }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 单次截取：取 start 之后、end 之前的内容。start 里的 * 是通配。
    static func cutOnce(_ text: String, pattern: String) -> String? {
        let separator = pattern.contains("&&") ? "&&" : "$$"
        let parts = pattern.components(separatedBy: separator)
        guard parts.count >= 2 else { return nil }
        let start = unescape(parts[0])
        let end = unescape(parts[1])
        var searchFrom = text.startIndex
        if !start.isEmpty {
            // 通配符 *：分段顺序查找，最后一段之后开始截取。
            for piece in start.components(separatedBy: "*")
            where !piece.isEmpty {
                guard let range = text.range(
                    of: piece, range: searchFrom..<text.endIndex)
                else { return nil }
                searchFrom = range.upperBound
            }
        }
        if end.isEmpty {
            return String(text[searchFrom...])
        }
        guard let endRange = text.range(
            of: end, range: searchFrom..<text.endIndex) else { return nil }
        return String(text[searchFrom..<endRange.lowerBound])
    }

    /// 数组截取：start 标记出现几次就有几个块，块到 end 标记为止。
    static func extractBlocks(_ text: String, rule rawRule: String,
                              context: String) -> [String] {
        var rule = variant(rawRule, context: context)
        // 筛选后缀 [不包含:a#b] / [包含:a]
        var include: [String] = []
        var exclude: [String] = []
        if let open = rule.range(of: "["),
           rule.hasSuffix("]") {
            let body = String(rule[rule.index(after: open.lowerBound)..<rule.index(before: rule.endIndex)])
            if body.hasPrefix("不包含:") {
                exclude = String(body.dropFirst("不包含:".count))
                    .components(separatedBy: "#")
            } else if body.hasPrefix("包含:") {
                include = String(body.dropFirst("包含:".count))
                    .components(separatedBy: "#")
            }
            if !include.isEmpty || !exclude.isEmpty {
                rule = String(rule[..<open.lowerBound])
            }
        }
        let separator = rule.contains("&&") ? "&&" : "$$"
        let parts = rule.components(separatedBy: separator)
        guard parts.count >= 2 else { return [] }
        let start = unescape(parts[0])
        let end = unescape(parts[1])
        guard !start.isEmpty else { return [] }
        // start 带通配时用最后一段做定位标记。
        let marker = start.components(separatedBy: "*").last ?? start
        var blocks: [String] = []
        var cursor = text.startIndex
        while let range = text.range(of: marker,
                                     range: cursor..<text.endIndex) {
            let blockStart = range.lowerBound
            var blockEnd = text.endIndex
            if !end.isEmpty,
               let endRange = text.range(
                of: end, range: range.upperBound..<text.endIndex) {
                blockEnd = endRange.upperBound
            }
            blocks.append(String(text[blockStart..<blockEnd]))
            cursor = blockEnd > range.upperBound ? blockEnd : range.upperBound
            if blocks.count >= 200 { break }
        }
        if !include.isEmpty {
            blocks = blocks.filter { block in
                include.allSatisfy { block.contains($0) }
            }
        }
        if !exclude.isEmpty {
            blocks = blocks.filter { block in
                !exclude.contains { !$0.isEmpty && block.contains($0) }
            }
        }
        return blocks
    }

    /// 指定截取：`默认--a&&b||分类名--c&&d`，按 context 选，没对上用第一组。
    static func variant(_ rule: String, context: String) -> String {
        guard rule.contains("||") else { return rule }
        let groups = rule.components(separatedBy: "||")
        var fallback: String?
        for group in groups {
            if let range = group.range(of: "--") {
                let name = String(group[..<range.lowerBound])
                let body = String(group[range.upperBound...])
                if fallback == nil { fallback = body }
                if !context.isEmpty, name == context { return body }
            } else if fallback == nil {
                fallback = group
            }
        }
        return fallback ?? rule
    }

    private static func unescape(_ value: String) -> String {
        value.replacingOccurrences(of: "\\#", with: "#")
            .replacingOccurrences(of: "\\&", with: "&")
            .replacingOccurrences(of: "\\$", with: "$")
            .replacingOccurrences(of: "\\*", with: "*")
    }

    // MARK: 页面抓取与文本清洗

    private static func fetchPage(rule: [String: String],
                                  url: String) async throws -> String {
        var headers: [String: String] = [:]
        if rule["请求头"] != "手机" {
            headers["User-Agent"] =
                "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
                + "AppleWebKit/537.36 (KHTML, like Gecko) "
                + "Chrome/120.0 Safari/537.36"
        }
        // 头部集合：Key$Value#Key2$Value2
        if let headerSet = rule["头部集合"] {
            for pair in headerSet.components(separatedBy: "#") {
                let parts = pair.components(separatedBy: "$")
                if parts.count == 2 {
                    headers[parts[0]] = parts[1]
                }
            }
        }
        // 搜索 POST 写法：网址;post;键=值&键2=值2
        if url.contains(";post;") {
            let parts = url.components(separatedBy: ";post;")
            guard parts.count == 2, let target = URL(string: parts[0])
            else { throw PlayerError.badURL(url) }
            var request = URLRequest(url: target)
            request.httpMethod = "POST"
            request.timeoutInterval = 15
            request.httpBody = parts[1].data(using: .utf8)
            request.setValue("application/x-www-form-urlencoded",
                             forHTTPHeaderField: "Content-Type")
            for (key, value) in headers {
                request.setValue(value, forHTTPHeaderField: key)
            }
            let (data, _) = try await URLSession.shared.data(for: request)
            return String(data: data, encoding: .utf8)
                ?? String(data: data, encoding: .gb18030) ?? ""
        }
        return try await APIClient.fetchText(url, headers: headers)
    }

    static func origin(of rule: [String: String]) -> String? {
        for key in ["主页url", "分类url"] {
            if let value = rule[key],
               let url = URL(string: value), let scheme = url.scheme,
               let host = url.host {
                return "\(scheme)://\(host)"
                    + (url.port.map { ":\($0)" } ?? "")
            }
        }
        return nil
    }

    static func resolve(_ link: String, against base: String) -> String {
        let trimmed = link.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.hasPrefix("http") { return trimmed }
        if trimmed.hasPrefix("//") { return "https:" + trimmed }
        guard let baseURL = URL(string: base),
              let resolved = URL(string: trimmed, relativeTo: baseURL)
        else { return trimmed }
        return resolved.absoluteString
    }

    static func cleanText(_ raw: String) -> String {
        var text = raw
        if let regex = try? NSRegularExpression(pattern: "<[^>]+>") {
            text = regex.stringByReplacingMatches(
                in: text,
                range: NSRange(text.startIndex..., in: text),
                withTemplate: "")
        }
        return text
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func firstMatch(_ text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(
            pattern: pattern,
            options: [.dotMatchesLineSeparators, .caseInsensitive]),
              let match = regex.firstMatch(
                in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1,
              let range = Range(match.range(at: 1), in: text)
        else { return nil }
        return String(text[range])
    }
}
