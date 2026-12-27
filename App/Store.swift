import Foundation

@MainActor
final class Store: ObservableObject {
    @Published var subscriptions: [SubscriptionRecord] = [] {
        didSet { save(subscriptions, key: "subscriptions"); rebuildSiteCache() }
    }
    @Published var playlists: [PlaylistRecord] = [] {
        didSet {
            save(playlists, key: "playlists"); rebuildChannelCache()
            // 选中的直播源被删了就回到全部源，不留空列表。
            if !selectedLiveSourceURL.isEmpty,
               !playlists.contains(where: {
                   $0.urlString == selectedLiveSourceURL
               }) {
                selectedLiveSourceURL = ""
            }
        }
    }
    /// 当前选中的直播源（PlaylistRecord.urlString）；
    /// 空 = 全部源合并。直播页顶部选源，重启保留。
    @Published var selectedLiveSourceURL = "" {
        didSet { save(selectedLiveSourceURL, key: "selectedLiveSourceURL") }
    }
    @Published var favorites: [VodItem] = [] { didSet { save(favorites, key: "favorites") } }
    @Published var favoriteChannels: [LiveChannel] = [] { didSet { save(favoriteChannels, key: "favoriteChannels") } }
    /// 历史落盘节流：播放中每 5 秒记进度，旧版每次都全量
    /// JSON 编码+写盘+iCloud 推送；现合并为最多 20 秒一次，
    /// 切后台/暂停时 flushPendingSaves() 立即落盘不丢进度。
    @Published var history: [HistoryEntry] = [] {
        didSet { scheduleHistorySave() }
    }
    /// 置顶的源（site key，有序：后置顶的排更前）与置顶的仓
    /// （订阅 URL，刷新/重导入不变）。源页、仓列表、搜索源序都
    /// 置顶优先。
    @Published var pinnedSiteKeys: [String] = [] {
        didSet { save(pinnedSiteKeys, key: "pinnedSiteKeys"); rebuildSiteCache() }
    }
    @Published var pinnedWarehouseURLs: [String] = [] {
        didSet { save(pinnedWarehouseURLs, key: "pinnedWarehouseURLs") }
    }
    // MARK: 源管理（隐藏/分组/顺序/开关/变量/DoH/自动更新）
    /// 隐藏的源（site key）：源页、搜索都不出现，管理里可恢复。
    @Published var hiddenSiteKeys: [String] = [] {
        didSet { save(hiddenSiteKeys, key: "hiddenSiteKeys"); rebuildSiteCache() }
    }
    /// 关掉的仓（订阅 URL）：整仓源不参与显示与搜索。
    @Published var disabledWarehouseURLs: [String] = [] {
        didSet { save(disabledWarehouseURLs, key: "disabledWarehouseURLs"); rebuildSiteCache() }
    }
    @Published var siteGroups: [SiteGroup] = [] {
        didSet { save(siteGroups, key: "siteGroups") }
    }
    /// 自定义搜索顺序开关 + 顺序（site key，先搜排前）。
    @Published var customSearchOrder = false {
        didSet { save(customSearchOrder, key: "customSearchOrder"); rebuildSiteCache() }
    }
    @Published var searchOrderKeys: [String] = [] {
        didSet { save(searchOrderKeys, key: "searchOrderKeys"); rebuildSiteCache() }
    }
    /// 插件源变量（Cookie/登录信息等）：JS 插件经
    /// localStorage 读取同名 key 时兜底返回，见 PluginEngine。
    @Published var pluginVariables: [String: String] = [:] {
        didSet { save(pluginVariables, key: "pluginVariables") }
    }
    @Published var dohEnabled = false {
        didSet { save(dohEnabled, key: "dohEnabled") }
    }
    @Published var dohServer = "https://dns.alidns.com/dns-query" {
        didSet { save(dohServer, key: "dohServer") }
    }
    /// 自动更新订阅间隔（小时，0 = 关）。
    @Published var autoUpdateHours = 0 {
        didSet { save(autoUpdateHours, key: "autoUpdateHours") }
    }
    /// 最近一次检测结果（site key → 结果）：仓内卡片
    /// 按它排可用在上/失效在下、隐藏黑白，重启保留。
    /// 检测每批结果合并写入，只落一次盘。
    @Published var lastProbeResults: [String: SiteProbe.StoredResult] = [:] {
        didSet { save(lastProbeResults, key: "lastProbeResults") }
    }
    /// 最近进入的仓/源（返回高亮用，只存内存）：
    /// 离开仓页/关检测页时记下，全部订阅源网格
    /// 返回就把那个仓卡放大标「刚检测/刚看过」。
    @Published var recentWarehouseMark: RecentVisitMark?
    @Published var recentSiteMark: RecentVisitMark?

    func markRecentWarehouse(urlString: String,
                             label: String) {
        recentWarehouseMark = RecentVisitMark(
            key: urlString, label: label, at: Date())
    }

    func markRecentSite(key: String, label: String) {
        recentSiteMark = RecentVisitMark(
            key: key, label: label, at: Date())
    }

    @Published var drives: [DriveRecord] = [] { didSet { save(drives, key: "drives") } }
    @Published var mediaServers: [MediaServerRecord] = [] { didSet { save(mediaServers, key: "mediaServers") } }
    @Published var epgPrograms: [EPGProgram] = []

    private var loading = true
    private var cachedSites: [Site] = []
    private var cachedSupported: [Site] = []
    private var cachedChannels: [LiveChannel] = []
    private var historySaveTask: Task<Void, Never>?
    private var pendingProgress: HistoryEntry?
    private var lastProgressPublish = Date.distantPast

    init() {
        // 旧数据迁移：顶层 spider 只存在仓记录里时，
        // 从仓内点源（record.sites）会绕过 allSites 的补 jar，
        // 到网关就报「站点没有 jar 地址」。加载时直接把
        // 默认 JAR 写进每个 csp_ 源，之后哪条路径都带 jar。
        subscriptions = (load([SubscriptionRecord].self,
                              key: "subscriptions") ?? [])
            .map(Self.recordWithDefaultJar)
        playlists = load([PlaylistRecord].self, key: "playlists") ?? []
        selectedLiveSourceURL = load(String.self,
                                     key: "selectedLiveSourceURL") ?? ""
        favorites = load([VodItem].self, key: "favorites") ?? []
        favoriteChannels = load([LiveChannel].self, key: "favoriteChannels") ?? []
        history = load([HistoryEntry].self, key: "history") ?? []
        pinnedSiteKeys = load([String].self, key: "pinnedSiteKeys") ?? []
        pinnedWarehouseURLs = load([String].self, key: "pinnedWarehouseURLs") ?? []
        hiddenSiteKeys = load([String].self, key: "hiddenSiteKeys") ?? []
        disabledWarehouseURLs = load([String].self, key: "disabledWarehouseURLs") ?? []
        siteGroups = load([SiteGroup].self, key: "siteGroups") ?? []
        customSearchOrder = load(Bool.self, key: "customSearchOrder") ?? false
        searchOrderKeys = load([String].self, key: "searchOrderKeys") ?? []
        pluginVariables = load([String: String].self, key: "pluginVariables") ?? [:]
        dohEnabled = load(Bool.self, key: "dohEnabled") ?? false
        dohServer = load(String.self, key: "dohServer")
            ?? "https://dns.alidns.com/dns-query"
        autoUpdateHours = load(Int.self, key: "autoUpdateHours") ?? 0
        lastProbeResults = load(
            [String: SiteProbe.StoredResult].self,
            key: "lastProbeResults") ?? [:]
        drives = load([DriveRecord].self, key: "drives") ?? []
        mediaServers = load([MediaServerRecord].self, key: "mediaServers") ?? []
        loading = false
        rebuildSiteCache()
        rebuildChannelCache()
        // iCloud 外部变更（另一台设备改了收藏/历史）时热更新。
        NotificationCenter.default.addObserver(
            forName: CloudSyncManager.storeChangedNotification,
            object: nil, queue: .main) { [weak self] note in
            let keys = (note.userInfo?["keys"] as? [String]) ?? []
            Task { @MainActor in self?.reloadFromCloud(keys: keys) }
        }
    }

    private func reloadFromCloud(keys: [String]) {
        loading = true
        defer { loading = false }
        for key in keys {
            guard let data = CloudSyncManager.shared.cloudData(forKey: key)
            else { continue }
            switch key {
            case "favorites":
                if let value = try? JSONDecoder().decode(
                    [VodItem].self, from: data) { favorites = value }
            case "history":
                if let value = try? JSONDecoder().decode(
                    [HistoryEntry].self, from: data) { history = value }
            case "favoriteChannels":
                if let value = try? JSONDecoder().decode(
                    [LiveChannel].self, from: data) {
                    favoriteChannels = value
                }
            default:
                break
            }
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    // 视图每帧都读这三个：缓存好，订阅/列表变了才重算，
    // 不再每次 flatMap+去重全表（源多时滚动明显掉帧）。
    var allSites: [Site] { cachedSites }
    var supportedSites: [Site] { cachedSupported }
    var allChannels: [LiveChannel] { cachedChannels }

    /// 直播页实际显示的频道：选了某个源就只看那个源的，
    /// 没选（或选中的源已不在）看全部源合并。
    var liveChannels: [LiveChannel] {
        Self.channels(playlists: playlists,
                      selectedURL: selectedLiveSourceURL)
    }

    nonisolated static func channels(playlists: [PlaylistRecord],
                         selectedURL: String) -> [LiveChannel] {
        guard !selectedURL.isEmpty,
              let record = playlists.first(
                where: { $0.urlString == selectedURL })
        else { return playlists.flatMap(\.channels) }
        return record.channels
    }

    var selectedPlaylist: PlaylistRecord? {
        playlists.first { $0.urlString == selectedLiveSourceURL }
    }

    /// 全部源（含隐藏的、关掉的仓里的）：源管理页用，
    /// 普通界面走 allSites（已过滤）。
    var rawAllSites: [Site] {
        var seen = Set<String>()
        return subscriptions.flatMap { Self.sitesWithDefaultJar($0) }
            .filter { seen.insert($0.key).inserted }
    }

    /// 检测名单：隐藏源、失效源一起测（看有没有复活），
    /// 不因隐藏被跳过；关掉的仓整仓不测，
    /// 暂不支持的类型测不了也不进名单。
    var probeSites: [Site] {
        let disabled = Set(disabledWarehouseURLs)
        var seen = Set<String>()
        return subscriptions
            .filter { !disabled.contains($0.urlString) }
            .flatMap { Self.sitesWithDefaultJar($0) }
            .filter { $0.isSupported }
            .filter { seen.insert($0.key).inserted }
    }

    /// 记下最近检测结果：检测页/设置测速每批结果
    /// 合并写入，仓内卡片立刻按新结果重排；
    /// 隐藏源测活不擅自取消隐藏，只记结果标复活。
    func recordProbeResults(
        _ entries: [(site: Site, result: SiteProbe.Result)]
    ) {
        guard !entries.isEmpty else { return }
        var updated = lastProbeResults
        let now = Date()
        for entry in entries {
            updated[entry.site.key] = SiteProbe.StoredResult(
                result: entry.result, checkedAt: now)
        }
        lastProbeResults = updated
    }

    func lastProbeResult(forKey key: String) -> SiteProbe.Result? {
        lastProbeResults[key]?.result
    }

    private func rebuildSiteCache() {
        let hidden = Set(hiddenSiteKeys)
        let disabled = Set(disabledWarehouseURLs)
        var seen = Set<String>()
        cachedSites = subscriptions
            .filter { !disabled.contains($0.urlString) }
            .flatMap { Self.sitesWithDefaultJar($0) }
            .filter { !hidden.contains($0.key) }
            .filter { seen.insert($0.key).inserted }
        // 排序：置顶源最前；开了自定义搜索顺序时其余按
        // 用户排的顺序（搜索先搜排前的），没排过的保持订阅顺序。
        let pinRank = Dictionary(uniqueKeysWithValues:
            pinnedSiteKeys.enumerated().map { ($0.element, $0.offset) })
        let orderRank = customSearchOrder
            ? Dictionary(uniqueKeysWithValues:
                searchOrderKeys.enumerated().map { ($0.element, $0.offset) })
            : [:]
        if !pinRank.isEmpty || !orderRank.isEmpty {
            cachedSites = cachedSites.enumerated().sorted { a, b in
                let pa = pinRank[a.element.key] ?? Int.max
                let pb = pinRank[b.element.key] ?? Int.max
                if pa != pb { return pa < pb }
                let oa = orderRank[a.element.key] ?? Int.max
                let ob = orderRank[b.element.key] ?? Int.max
                return oa != ob ? oa < ob : a.offset < b.offset
            }.map(\.element)
        }
        cachedSupported = cachedSites.filter(\.isSupported)
    }

    private func rebuildChannelCache() {
        cachedChannels = playlists.flatMap(\.channels)
    }

    func site(forKey key: String) -> Site? {
        allSites.first { $0.key == key }
    }

    /// 一个仓的源（带仓的默认 JAR）：仓内列表、置顶、搜索
    /// 必须走同一份，不能有的补 jar、有的不补。
    func sites(inWarehouse record: SubscriptionRecord) -> [Site] {
        Self.sitesWithDefaultJar(record)
    }

    nonisolated static func sitesWithDefaultJar(
        _ record: SubscriptionRecord
    ) -> [Site] {
        let fallback = JarPluginEngine.resolvedJarURL(
            record.spider, against: record.urlString)
        return record.sites.map { site in
            var copy = site
            if copy.jar == nil
                || copy.jar?.trimmingCharacters(
                    in: .whitespaces).isEmpty == true {
                copy.jar = fallback
            } else if let jar = copy.jar {
                // 站点自己的 jar 也可能是相对路径，统一拼完整。
                copy.jar = JarPluginEngine.resolvedJarURL(
                    jar, against: record.urlString)
            }
            return copy
        }
    }

    /// 把仓的默认 JAR 烘焙进源里再落盘，旧订阅加载时也跑一遍，
    /// 这样 record.sites 本身就完整，不依赖调用方记得补。
    nonisolated static func recordWithDefaultJar(
        _ record: SubscriptionRecord
    ) -> SubscriptionRecord {
        var copy = record
        copy.sites = sitesWithDefaultJar(record)
        return copy
    }

    // MARK: Import

    /// Import a single-warehouse （单仓） or multi-warehouse （多仓）
    /// subscription. A multi-warehouse config lists named links to
    /// single-warehouse configs; each reachable warehouse becomes its
    /// own subscription record, so the user can use or delete them
    /// individually. Warehouses that fail to load are skipped as long
    /// as at least one succeeds. Returns how many warehouses were
    /// imported (1 for a plain single-warehouse config).
    /// On failure the previous copies are kept untouched.
    /// 订阅地址容错：用户常把整行「多仓：https://…」一起复制，
    /// 或带空格/换行/引号、少写 https://。旧版直接拿去请求，
    /// 地址无效又没反馈，看起来像「添加订阅源」按键失效。
    /// 这里先把真正的 URL 抠出来再请求。
    nonisolated static func normalizedSubscriptionURLString(
        _ raw: String
    ) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // 整段文字里找第一个 http(s) 地址（前面可能有「多仓：」）。
        for scheme in ["https://", "http://"] {
            if let range = text.range(of: scheme,
                                      options: .caseInsensitive) {
                text = String(text[range.lowerBound...])
                break
            }
        }
        // 地址后面粘连的空格/换行/中文标点都截掉。
        if let cut = text.firstIndex(where: {
            $0.isWhitespace || "，。；、\"'“”‘’<>《》".contains($0)
        }) {
            text = String(text[..<cut])
        }
        text = text.trimmingCharacters(
            in: CharacterSet(charactersIn: "\"'“”‘’<>《》"))
        // 少写协议的域名地址补 https://（相对路径不补，
        // 多仓里的相对仓址还要靠 base 解析）。
        if !text.lowercased().hasPrefix("http://"),
           !text.lowercased().hasPrefix("https://"),
           !text.hasPrefix("/"), !text.hasPrefix("."),
           text.contains(".") {
            text = "https://" + text
        }
        return text
    }

    @discardableResult
    func importSubscription(urlString: String) async throws -> Int {
        let records = try await fetchSubscriptionRecords(
            urlString: urlString, name: nil, depth: 0, visited: []
        )
        guard !records.isEmpty else { throw PlayerError.emptyResponse }
        for record in records {
            if let index = subscriptions.firstIndex(
                where: { $0.urlString == record.urlString }
            ) {
                // 刷新是逐个仓重拉的，拉回来没有多仓条目给的
                // 名字、只有域名兜底；旧记录有真名字（肥猫）
                // 就保留，不能一刷新全变成 gh-proxy.org。
                var merged = record
                if subscriptions[index].hasRealName,
                   !record.hasRealName {
                    merged.name = subscriptions[index].name
                }
                subscriptions[index] = merged
            } else {
                subscriptions.append(record)
            }
        }
        return records.count
    }

    private func fetchSubscriptionRecords(
        urlString: String, name: String?, depth: Int,
        visited: Set<String>
    ) async throws -> [SubscriptionRecord] {
        // 顶层地址先容错（整行复制/少写协议）；仓内相对地址
        // 已按 base 解析过，只去空白，不能乱补协议。
        let trimmed = depth == 0
            ? Self.normalizedSubscriptionURLString(urlString)
            : urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !visited.contains(trimmed) else { return [] }
        let config = try await APIClient.fetchConfig(trimmed)
        guard !config.isEmpty else { throw PlayerError.emptyResponse }
        let base = URL(string: trimmed)

        var records: [SubscriptionRecord] = []
        // A config may carry its own sites and also list warehouses.
        if !config.sites.isEmpty || !config.lives.isEmpty {
            let fallback = SubscriptionRecord.fallbackName(
                for: trimmed)
            records.append(Self.recordWithDefaultJar(SubscriptionRecord(
                name: (name?.isEmpty == false) ? name! : fallback,
                urlString: trimmed,
                sites: config.sites.map { $0.resolved(against: base) },
                lives: config.lives,
                spider: config.spider
            )))
        }
        if config.isMultiWarehouse, depth < 2 {
            // 多仓并行展开（每批 6 个、保序）：旧版逐个串行拉，
            // 20 仓的多仓订阅要点完等几十秒甚至几分钟，按钮
            // 又没进度，看起来就是按键失效。单个仓死了只跳过
            // 它，不拖垮整次导入。
            var seen = visited
            seen.insert(trimmed)
            var entries: [(name: String?, url: String)] = []
            for entry in config.urls {
                let warehouseURL = entry.resolvedURLString(against: base)
                guard seen.insert(warehouseURL).inserted else { continue }
                entries.append((
                    name: entry.name.isEmpty ? nil : entry.name,
                    url: warehouseURL))
            }
            let childVisited = seen
            let batchSize = 6
            var start = 0
            while start < entries.count {
                let chunk = Array(
                    entries[start..<min(start + batchSize, entries.count)])
                let chunkStart = start
                let fetched = await withTaskGroup(
                    of: (Int, [SubscriptionRecord]).self
                ) { group in
                    for (offset, entry) in chunk.enumerated() {
                        group.addTask {
                            let nested = (try? await self
                                .fetchSubscriptionRecords(
                                    urlString: entry.url,
                                    name: entry.name,
                                    depth: depth + 1,
                                    visited: childVisited)) ?? []
                            return (chunkStart + offset, nested)
                        }
                    }
                    var collected: [(Int, [SubscriptionRecord])] = []
                    for await item in group { collected.append(item) }
                    return collected.sorted { $0.0 < $1.0 }
                }
                for (_, nested) in fetched {
                    records.append(contentsOf: nested)
                }
                start += batchSize
            }
        }
        return records
    }

    func importPlaylist(urlString: String, name: String,
                        select: Bool = true) async throws {
        let trimmed = urlString.trimmingCharacters(in: .whitespaces)
        let text = try await APIClient.fetchText(trimmed)
        let channels = PlaylistParser.parse(text)
        if let epg = PlaylistParser.epgURL(in: text),
           let data = try? await APIClient.fetchData(epg) {
            epgPrograms = EPGParser.parse(data)
        }
        guard !channels.isEmpty else { throw PlayerError.emptyResponse }
        let record = PlaylistRecord(
            name: name.isEmpty ? (URL(string: trimmed)?.host ?? "直播列表") : name,
            urlString: trimmed, channels: channels
        )
        if let index = playlists.firstIndex(where: { $0.urlString == trimmed }) {
            playlists[index] = record
        } else {
            playlists.append(record)
        }
        // 刚导入的源直接选中，直播页立刻只看它；
        // 批量拉取时不抢选择。
        if select { selectedLiveSourceURL = trimmed }
    }

    /// Built-in sample JS spider, for verifying the plugin pipeline
    /// without a subscription. Plays only Apple's sample HLS stream.
    func addSamplePlugin() {
        let site = Site(
            key: "muse_sample_js", name: "示例 JS 插件",
            type: 3, api: "muse://sample-spider", ext: "demo"
        )
        let record = SubscriptionRecord(
            name: "内置示例", urlString: "muse://sample",
            sites: [site], lives: [], spider: nil
        )
        if let index = subscriptions.firstIndex(where: { $0.urlString == record.urlString }) {
            subscriptions[index] = record
        } else {
            subscriptions.append(record)
        }
    }

    /// Pull every live playlist referenced by imported subscriptions.
    func importSubscriptionLives() async -> Int {
        var imported = 0
        for live in subscriptions.flatMap(\.lives) where live.url.hasPrefix("http") {
            do {
                try await importPlaylist(urlString: live.url, name: live.name,
                                         select: false)
                imported += 1
            } catch {
                continue
            }
        }
        return imported
    }

    // MARK: Pinning （源/仓置顶）

    func isPinned(site: Site) -> Bool { pinnedSiteKeys.contains(site.key) }

    func togglePin(site: Site) {
        if let index = pinnedSiteKeys.firstIndex(of: site.key) {
            pinnedSiteKeys.remove(at: index)
        } else {
            pinnedSiteKeys.insert(site.key, at: 0)
        }
    }

    /// 置顶源在前（按置顶先后），其余保持原顺序。
    func pinnedFirst(_ sites: [Site]) -> [Site] {
        guard !pinnedSiteKeys.isEmpty else { return sites }
        let rank = Dictionary(uniqueKeysWithValues:
            pinnedSiteKeys.enumerated().map { ($0.element, $0.offset) })
        return sites.enumerated().sorted { a, b in
            let ra = rank[a.element.key] ?? Int.max
            let rb = rank[b.element.key] ?? Int.max
            return ra != rb ? ra < rb : a.offset < b.offset
        }.map(\.element)
    }

    /// 已置顶且仍在订阅里的源（按置顶先后，后置顶的排更前）。
    /// 源页顶部只露出这些源并展开海报墙，其余源仍收在仓里，
    /// 界面不乱；置顶源被删/订阅刷新没了的自动不显示。
    var pinnedSites: [Site] {
        guard !pinnedSiteKeys.isEmpty else { return [] }
        let byKey = Dictionary(allSites.map { ($0.key, $0) },
                               uniquingKeysWith: { first, _ in first })
        return pinnedSiteKeys.compactMap { byKey[$0] }
    }

    /// 源所在的仓名（置顶源海报墙副标题用，知道源从哪个仓来）。
    func warehouseName(forSiteKey key: String) -> String? {
        warehouse(containingSiteKey: key)?.displayName
    }

    /// 源所在的仓（同源多仓都有时取靠前的仓，和搜索去重
    /// 保留先出现的一致）：长按源「刷新」只重拉这个仓。
    func warehouse(containingSiteKey key: String)
        -> SubscriptionRecord? {
        subscriptions.first {
            $0.sites.contains { $0.key == key }
        }
    }

    /// 长按源「删除」：源来自仓的订阅、本身删不掉，
    /// 刷新仓还会回来，所以删除 = 隐藏 + 取消置顶，
    /// 点播源/搜索/仓内都不再出现；管理 → 隐藏或显示源
    /// 里可恢复，仓刷新也不会把它加回来。
    func deleteSite(_ site: Site) {
        pinnedSiteKeys.removeAll { $0 == site.key }
        setHidden(true, site: site)
    }

    func isPinned(warehouse record: SubscriptionRecord) -> Bool {
        pinnedWarehouseURLs.contains(record.urlString)
    }

    func togglePin(warehouse record: SubscriptionRecord) {
        if let index = pinnedWarehouseURLs.firstIndex(of: record.urlString) {
            pinnedWarehouseURLs.remove(at: index)
        } else {
            pinnedWarehouseURLs.insert(record.urlString, at: 0)
        }
    }

    /// 删除一个仓：订阅移除，仓的置顶记录和只属于这个仓的
    /// 置顶源一并清掉（同源在别的仓还有则保留置顶）。
    func removeWarehouse(_ record: SubscriptionRecord) {
        subscriptions.removeAll { $0.id == record.id }
        pinnedWarehouseURLs.removeAll { $0 == record.urlString }
        disabledWarehouseURLs.removeAll { $0 == record.urlString }
        let remaining = Set(allSites.map(\.key))
        pinnedSiteKeys.removeAll { !remaining.contains($0) }
    }

    /// 置顶仓在前，其余保持导入顺序。
    var subscriptionsPinnedFirst: [SubscriptionRecord] {
        guard !pinnedWarehouseURLs.isEmpty else { return subscriptions }
        let rank = Dictionary(uniqueKeysWithValues:
            pinnedWarehouseURLs.enumerated().map { ($0.element, $0.offset) })
        return subscriptions.enumerated().sorted { a, b in
            let ra = rank[a.element.urlString] ?? Int.max
            let rb = rank[b.element.urlString] ?? Int.max
            return ra != rb ? ra < rb : a.offset < b.offset
        }.map(\.element)
    }

    // MARK: 源管理操作

    func isHidden(site: Site) -> Bool { hiddenSiteKeys.contains(site.key) }

    /// 每个源自己的隐藏键：点一下隐藏、再点显示，
    /// 失效源藏不藏由用户自己定，不自动替他藏。
    func toggleHidden(site: Site) {
        setHidden(!isHidden(site: site), site: site)
    }

    func setHidden(_ hidden: Bool, site: Site) {
        if hidden {
            if !hiddenSiteKeys.contains(site.key) {
                hiddenSiteKeys.append(site.key)
            }
        } else {
            hiddenSiteKeys.removeAll { $0 == site.key }
        }
    }

    /// 批量隐藏：一次写入只重建一轮缓存。旧版逐个
    /// setHidden，几百个失效源就重建几百轮全表排序，
    /// 点「隐藏全部失效源」界面能卡好几秒。
    func hideSites(keys: [String]) {
        let fresh = keys.filter { !hiddenSiteKeys.contains($0) }
        guard !fresh.isEmpty else { return }
        hiddenSiteKeys += fresh
    }

    /// 一键整理（测速/检测后）：可用源按速度排搜索顺序
    /// （快源先搜、点播源也靠前，置顶源仍最前）、
    /// 无片单靠后、失效源批量隐藏。返回隐藏与排序个数。
    @discardableResult
    func organizeBySpeed(
        results: [(site: Site, result: SiteProbe.Result)]
    ) -> (hidden: Int, ordered: Int) {
        let plan = SiteProbe.organizedOrder(results: results)
        hideSites(keys: plan.failed)
        if !plan.order.isEmpty {
            searchOrderKeys = plan.order
            customSearchOrder = true
        }
        return (plan.failed.count, plan.order.count)
    }

    func isEnabled(warehouse record: SubscriptionRecord) -> Bool {
        !disabledWarehouseURLs.contains(record.urlString)
    }

    func setEnabled(_ enabled: Bool, warehouse record: SubscriptionRecord) {
        if enabled {
            disabledWarehouseURLs.removeAll { $0 == record.urlString }
        } else if !disabledWarehouseURLs.contains(record.urlString) {
            disabledWarehouseURLs.append(record.urlString)
        }
    }

    /// 批量移除订阅（源管理 → 移除订阅）。
    func removeWarehouses(ids: Set<UUID>) {
        for record in subscriptions where ids.contains(record.id) {
            removeWarehouse(record)
        }
    }

    /// 调整订阅顺序：重复源靠前的仓优先（去重保留先出现的）。
    func moveSubscriptions(fromOffsets: IndexSet, toOffset: Int) {
        subscriptions.move(fromOffsets: fromOffsets, toOffset: toOffset)
    }

    @discardableResult
    func createGroup(name: String) -> SiteGroup {
        let group = SiteGroup(name: name)
        siteGroups.append(group)
        return group
    }

    func deleteGroup(_ group: SiteGroup) {
        siteGroups.removeAll { $0.id == group.id }
    }

    func setGroupSites(_ group: SiteGroup, keys: [String]) {
        guard let index = siteGroups.firstIndex(where: { $0.id == group.id })
        else { return }
        siteGroups[index].siteKeys = keys
    }

    /// 分组里的源（仍在订阅里、没被隐藏的，按分组内顺序）。
    func sites(in group: SiteGroup) -> [Site] {
        let byKey = Dictionary(allSites.map { ($0.key, $0) },
                               uniquingKeysWith: { first, _ in first })
        return group.siteKeys.compactMap { byKey[$0] }
    }

    /// 搜索顺序列表：已排的在前，其余可搜索源补在后面。
    var searchOrderSites: [Site] {
        let supported = rawAllSites.filter(\.isSupported)
        let byKey = Dictionary(supported.map { ($0.key, $0) },
                               uniquingKeysWith: { first, _ in first })
        let ordered = searchOrderKeys.compactMap { byKey[$0] }
        let rest = supported.filter { !searchOrderKeys.contains($0.key) }
        return ordered + rest
    }

    func moveSearchOrder(fromOffsets: IndexSet, toOffset: Int) {
        var keys = searchOrderSites.map(\.key)
        keys.move(fromOffsets: fromOffsets, toOffset: toOffset)
        searchOrderKeys = keys
    }

    /// 重新拉取全部订阅（自动更新/手动刷新）：失败的仓
    /// 保留旧数据，返回成功更新的仓数。
    @discardableResult
    func refreshAllSubscriptions() async -> Int {
        var updated = 0
        for record in subscriptions
        where record.urlString.hasPrefix("http") {
            if (try? await importSubscription(
                urlString: record.urlString)) != nil {
                updated += 1
            }
        }
        UserDefaults.standard.set(Date(), forKey: "lastSubscriptionUpdate")
        return updated
    }

    /// 长按仓「刷新」：只重新拉取这一个仓，不动其他仓；
    /// 失败抛错、旧数据保留（importSubscription 的保证）。
    /// 返回刷新后的仓记录（id 会变，按订阅地址认）。
    @discardableResult
    func refreshWarehouse(_ record: SubscriptionRecord)
        async throws -> SubscriptionRecord {
        guard record.urlString.hasPrefix("http") else {
            throw PlayerError.message("这个仓没有可刷新的订阅地址")
        }
        try await importSubscription(urlString: record.urlString)
        guard let updated = subscriptions.first(
            where: { $0.urlString == record.urlString })
        else {
            throw PlayerError.message("刷新后没找到这个仓")
        }
        return updated
    }

    /// 长按源「刷新」：重拉源所在仓，拿到源的最新定义
    /// （地址/ext/jar 变了立刻生效）；刷新后源不在仓里
    /// 了就抛错说明，不假装刷好了。
    @discardableResult
    func refreshSite(_ site: Site) async throws -> Site {
        guard let record = warehouse(containingSiteKey: site.key)
        else {
            throw PlayerError.message("没找到这个源所在的仓")
        }
        let updated = try await refreshWarehouse(record)
        guard let refreshed = sites(inWarehouse: updated)
            .first(where: { $0.key == site.key })
        else {
            throw PlayerError.message("刷新后这个源不在仓里了")
        }
        return refreshed
    }

    /// 启动时调用：开了自动更新且到间隔了才刷新。
    func autoUpdateIfNeeded() {
        guard autoUpdateHours > 0, !subscriptions.isEmpty else { return }
        let last = UserDefaults.standard.object(
            forKey: "lastSubscriptionUpdate") as? Date
        if let last,
           Date().timeIntervalSince(last) < Double(autoUpdateHours) * 3600 {
            return
        }
        Task { await refreshAllSubscriptions() }
    }

    // MARK: Favorites & history

    func isFavorite(_ item: VodItem) -> Bool {
        favorites.contains { $0.id == item.id }
    }

    func toggleFavorite(_ item: VodItem) {
        if let index = favorites.firstIndex(where: { $0.id == item.id }) {
            favorites.remove(at: index)
        } else {
            favorites.insert(item, at: 0)
        }
    }

    func isFavoriteChannel(_ channel: LiveChannel) -> Bool {
        favoriteChannels.contains { $0.id == channel.id }
    }

    func toggleFavoriteChannel(_ channel: LiveChannel) {
        if let index = favoriteChannels.firstIndex(where: { $0.id == channel.id }) {
            favoriteChannels.remove(at: index)
        } else {
            favoriteChannels.insert(channel, at: 0)
        }
    }

    func recordProgress(item: VodItem, episode: Episode, position: Double,
                        duration: Double = 0,
                        headers: [String: String] = [:]) {
        guard position > 5 else {
            // 从头重看这一集：清掉旧进度，下次不再跳回中间。
            if pendingProgress?.episodeURL == episode.urlString {
                pendingProgress = nil
            }
            // 已看完的集保留「已看」记录：从头重看不抹掉
            // 全程记录（选集状态/历史都还在）；没看完的
            // 才清旧进度，避免下次跳回中间。
            history.removeAll {
                $0.episodeURL == episode.urlString
                    && EpisodeWatchState.classify(
                        positionSeconds: $0.positionSeconds,
                        durationSeconds: $0.durationSeconds)
                        != .finished
            }
            return
        }
        // 内核偶尔报 0 时长：沿用这条历史已知的总时长，
        // 进度百分比不闪没。
        let knownDuration = duration > 30 ? duration
            : history.first { $0.episodeURL == episode.urlString }?
                .durationSeconds
        let entry = HistoryEntry(
            item: item, episodeTitle: episode.title,
            episodeURL: episode.urlString,
            positionSeconds: position, updatedAt: Date(),
            durationSeconds: knownDuration,
            // 线路名+请求头一起存：续播才能找回原集
            // 重新解析，不拿可能过期/缺头的旧直链裸播。
            sourceName: episode.sourceName.isEmpty
                ? nil : episode.sourceName,
            headers: headers.isEmpty ? nil : headers
        )
        pendingProgress = entry
        // 同一集连续记进度时，30 秒才刷新一次已发布的历史，
        // 避免播放中每 5 秒触发全应用视图重排；换集立即刷新。
        let isNewEpisode = history.first?.episodeURL != episode.urlString
        guard isNewEpisode
            || Date().timeIntervalSince(lastProgressPublish) >= 30
        else { return }
        publishPendingProgress()
    }

    private func publishPendingProgress() {
        guard let entry = pendingProgress else { return }
        // 发布即清空待记进度：否则删历史/清空后 flush 会把旧条目复活，
        // 切后台也会重复插入同一条。
        pendingProgress = nil
        lastProgressPublish = Date()
        // 同一集只留最新一条：换源/换线路地址变了也按
        // 「片名 + 集名」去重，哪一集播到哪不重复记。
        // 上限 300 条：一部长剧每集一条也不挤掉别的片。
        history.removeAll {
            $0.episodeURL == entry.episodeURL
                || ($0.item.title == entry.item.title
                    && $0.episodeTitle == entry.episodeTitle)
        }
        history.insert(entry, at: 0)
        if history.count > 300 { history = Array(history.prefix(300)) }
        let shared = UserDefaults(suiteName: "group.com.liujie.muse")
        shared?.set(entry.item.title, forKey: "widgetTitle")
        shared?.set(entry.episodeTitle, forKey: "widgetEpisode")
    }

    private func scheduleHistorySave() {
        guard !loading else { return }
        historySaveTask?.cancel()
        historySaveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(20))
            guard !Task.isCancelled, let self else { return }
            self.save(self.history, key: "history")
        }
    }

    /// 切后台/退出播放时调用：待记进度与待落盘历史立即写。
    func flushPendingSaves() {
        publishPendingProgress()
        historySaveTask?.cancel()
        historySaveTask = nil
        if !loading { save(history, key: "history") }
    }

    func savedPosition(forEpisodeURL url: String) -> Double {
        if let pending = pendingProgress, pending.episodeURL == url {
            return pending.positionSeconds
        }
        return history.first { $0.episodeURL == url }?.positionSeconds ?? 0
    }

    /// 历史里存的是解析后的直链，详情页选集是解析前的原始地址，
    /// 两者常常对不上（带签名的直链还会变），只按 URL 查会把
    /// 看过的集显示成没看过、续播也找不到进度。按
    /// 「片名 + 集名」兜底匹配，watched / 续播 / 续看同一集。
    func savedPosition(itemTitle: String, episode: Episode) -> Double {
        let byURL = savedPosition(forEpisodeURL: episode.urlString)
        if byURL > 5 { return byURL }
        if let pending = pendingProgress,
           pending.item.title == itemTitle,
           pending.episodeTitle == episode.title {
            return pending.positionSeconds
        }
        return history.first {
            $0.item.title == itemTitle
                && $0.episodeTitle == episode.title
        }?.positionSeconds ?? byURL
    }

    /// 每集观看状态：待记进度优先，其次历史；
    /// 按地址或「片名 + 集名」匹配（换源也认得）。
    func episodeWatchState(itemTitle: String,
                           episode: Episode)
        -> EpisodeWatchState {
        let entry: HistoryEntry?
        if let pending = pendingProgress,
           pending.episodeURL == episode.urlString
            || (pending.item.title == itemTitle
                && pending.episodeTitle == episode.title) {
            entry = pending
        } else {
            entry = history.first {
                $0.episodeURL == episode.urlString
                    || ($0.item.title == itemTitle
                        && $0.episodeTitle == episode.title)
            }
        }
        guard let entry else { return .unwatched }
        return EpisodeWatchState.classify(
            positionSeconds: entry.positionSeconds,
            durationSeconds: entry.durationSeconds)
    }

    /// 上次看到的那一集（详情「继续播放」/ 首页一键定片用）：
    /// 在当前选集里按集名找回，避免每次都从第一集跳回去。
    /// 没看过或选集里找不到（换源集名变了）返回 nil。
    func resumeEpisode(for item: VodItem) -> Episode? {
        guard let entry = history.first(where: {
            $0.item.title == item.title && $0.positionSeconds > 5
        }) else { return nil }
        for group in item.episodeGroups {
            if let episode = group.episodes.first(where: {
                $0.title == entry.episodeTitle
                    || $0.urlString == entry.episodeURL
            }) {
                return episode
            }
        }
        return nil
    }

    func removeHistory(_ entry: HistoryEntry) {
        if pendingProgress?.episodeURL == entry.episodeURL {
            pendingProgress = nil
        }
        history.removeAll { $0.episodeURL == entry.episodeURL }
    }

    /// 多选删除：同片名下所有集的历史一起删。
    func removeHistory(titles: Set<String>) {
        if let pending = pendingProgress,
           titles.contains(pending.item.title) {
            pendingProgress = nil
        }
        history.removeAll { titles.contains($0.item.title) }
    }

    func clearHistory() {
        pendingProgress = nil
        history = []
    }

    // MARK: Persistence (UserDefaults + iCloud KV，见 CloudSync.swift)
    // 收藏/历史/收藏频道经 iCloud 同步（开关在设置 → iCloud 同步）；
    // 订阅、网盘、媒体库等敏感数据只存本机，不同步。

    private func save<T: Encodable>(_ value: T, key: String) {
        guard !loading else { return }
        if let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: key)
            CloudSyncManager.shared.pushStoreData(key: key, data: data)
        }
    }

    private func load<T: Decodable>(_ type: T.Type, key: String) -> T? {
        // 同步开启时优先云端副本（另一台设备同步过来的）。
        if CloudSyncManager.storeKeys.contains(key),
           let cloud = CloudSyncManager.shared.cloudData(forKey: key),
           let value = try? JSONDecoder().decode(type, from: cloud) {
            return value
        }
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}
