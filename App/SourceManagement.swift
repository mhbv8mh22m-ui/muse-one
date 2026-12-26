import SwiftUI

/// 源管理（点播源页右上「管理」）：分组、隐藏/显示、
/// 检测、搜索顺序、订阅顺序、插件变量、DoH、自动更新、
/// 移除订阅、批量开关。图标无色，和全应用一致。
struct SourceManagementView: View {
    @EnvironmentObject private var store: Store
    @State private var updating = false
    @State private var updateMessage: String?

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                manageLink("新建分组", "folder",
                           detail: store.siteGroups.isEmpty
                               ? "给来源建自己的分组"
                               : "\(store.siteGroups.count) 个分组") {
                    SiteGroupsView()
                }
                manageLink("隐藏或显示源", "eye.slash",
                           detail: "已隐藏 \(store.hiddenSiteKeys.count) 个") {
                    HideSitesView()
                }
                manageLink("检测源", "checkmark.circle",
                           detail: "找出失效的源") {
                    DetectSitesView()
                }
                manageLink("自定义搜索顺序", "arrow.up.arrow.down",
                           detail: store.customSearchOrder ? "开" : "关") {
                    SearchOrderView()
                }
                manageLink("调整订阅顺序", "list.number",
                           detail: "重复时靠前的优先") {
                    SubscriptionOrderView()
                }
                manageLink("插件源变量", "key",
                           detail: store.pluginVariables.isEmpty
                               ? "提供给插件源的 Cookie 和登录信息"
                               : "\(store.pluginVariables.count) 个变量") {
                    PluginVariablesView()
                }
                manageLink("DNS over HTTPS", "globe",
                           detail: store.dohEnabled ? "开" : "关") {
                    DoHView()
                }
                autoUpdateRow
                manageLink("批量删除订阅", "trash",
                           detail: "一次删多个仓，可全选") {
                    RemoveSubscriptionsView()
                }
                manageLink("批量开关订阅", "square.grid.2x2",
                           detail: "一次开关多个") {
                    BatchToggleView()
                }
                if let updateMessage {
                    Text(updateMessage)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                }
            }
            .padding()
        }
        .cinemaBackground()
        .navigationTitle("管理")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private var autoUpdateRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.title3)
                .foregroundStyle(Theme.amber)
                .frame(width: 34)
            VStack(alignment: .leading, spacing: 3) {
                Text("自动更新订阅").font(.headline)
                    .foregroundStyle(Color.primary)
                Text(autoUpdateLabel)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Menu {
                ForEach([(0, "关"), (6, "每 6 小时"),
                         (24, "每天"), (168, "每周")], id: \.0) { hours, label in
                    Button {
                        store.autoUpdateHours = hours
                    } label: {
                        if store.autoUpdateHours == hours {
                            Label(label, systemImage: "checkmark")
                        } else {
                            Text(label)
                        }
                    }
                }
                Divider()
                Button(updating ? "更新中…" : "立即更新全部") {
                    updating = true
                    Task {
                        let count = await store.refreshAllSubscriptions()
                        updating = false
                        updateMessage = "已更新 \(count) 个仓，失败的保留旧数据。"
                    }
                }
                .disabled(updating)
            } label: {
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 16)
        .glassCard(cornerRadius: 16)
    }

    private var autoUpdateLabel: String {
        switch store.autoUpdateHours {
        case 0: return "关"
        case 6: return "每 6 小时"
        case 24: return "每天"
        case 168: return "每周"
        default: return "每 \(store.autoUpdateHours) 小时"
        }
    }

    private func manageLink<Destination: View>(
        _ title: String, _ icon: String, detail: String,
        @ViewBuilder destination: @escaping () -> Destination
    ) -> some View {
        NavigationLink {
            destination()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundStyle(Theme.amber)
                    .frame(width: 34)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.headline)
                        .foregroundStyle(Color.primary)
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 14)
            .padding(.horizontal, 16)
            .contentShape(Rectangle())
        }
        .buttonStyle(.droplet)
        .glassCard(cornerRadius: 16)
    }
}

/// 通用源行（管理各子页共用）。
private func manageSiteRow(_ site: Site, warehouse: String?) -> some View {
    VStack(alignment: .leading, spacing: 2) {
        Text(site.name).font(.body).lineLimit(1)
        Text([warehouse, site.kind.label]
            .compactMap { $0 }.joined(separator: " · "))
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }
}

/// 每个源行上的隐藏键（源测试、设置测速、隐藏或显示源
/// 共用）：没隐藏时写「隐藏」，隐藏后整行变暗、键变
/// 「显示」，点哪行只动哪个源，失效源藏不藏自己定。
struct HideSiteButton: View {
    @EnvironmentObject private var store: Store
    let site: Site

    var body: some View {
        let hidden = store.isHidden(site: site)
        Button {
            store.toggleHidden(site: site)
        } label: {
            Label(hidden ? "显示" : "隐藏",
                  systemImage: hidden ? "eye" : "eye.slash")
                .font(.caption.weight(.semibold))
                .foregroundStyle(hidden
                                 ? Color.secondary : Color.primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.primary.opacity(0.08),
                            in: Capsule())
                .overlay {
                    Capsule().strokeBorder(
                        Color.primary.opacity(0.14))
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(hidden
                            ? "显示源 \(site.name)"
                            : "隐藏源 \(site.name)")
    }
}

// MARK: - 分组

struct SiteGroupsView: View {
    @EnvironmentObject private var store: Store
    @State private var newName = ""
    @State private var showingNew = false

    var body: some View {
        List {
            if store.siteGroups.isEmpty {
                Text("还没有分组，点右上新建。")
                    .foregroundStyle(.secondary)
            }
            ForEach(store.siteGroups) { group in
                NavigationLink {
                    GroupDetailView(groupID: group.id)
                } label: {
                    HStack {
                        Image(systemName: "folder")
                            .foregroundStyle(Theme.amber)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(group.name)
                            Text("\(store.sites(in: group).count) 个源")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .onDelete { offsets in
                for index in offsets {
                    store.deleteGroup(store.siteGroups[index])
                }
            }
        }
        .navigationTitle("分组")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            Button {
                showingNew = true
            } label: {
                Label("新建分组", systemImage: "plus")
            }
        }
        .alert("新建分组", isPresented: $showingNew) {
            TextField("分组名", text: $newName)
            Button("取消", role: .cancel) { newName = "" }
            Button("创建") {
                let name = newName.trimmingCharacters(in: .whitespaces)
                if !name.isEmpty { store.createGroup(name: name) }
                newName = ""
            }
        }
    }
}

struct GroupDetailView: View {
    @EnvironmentObject private var store: Store
    let groupID: UUID
    @State private var editingMembers = false

    private var group: SiteGroup? {
        store.siteGroups.first { $0.id == groupID }
    }

    var body: some View {
        Group {
            if let group {
                let sites = store.sites(in: group)
                if sites.isEmpty {
                    EmptyHint(title: "分组里还没有源",
                              message: "点右上「编辑」把源加进来。")
                } else {
                    ScrollView {
                        LazyVGrid(columns: sourceCardColumns,
                                  spacing: 10) {
                            ForEach(sites) { site in
                                SourceBackgroundCard(site: site)
                            }
                        }
                        .padding()
                    }
                }
            } else {
                EmptyHint(title: "分组已删除", message: "返回上一页。")
            }
        }
        .navigationTitle(group?.name ?? "分组")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            Button("编辑") { editingMembers = true }
        }
        .sheet(isPresented: $editingMembers) {
            if let group {
                GroupMembersView(group: group)
            }
        }
    }
}

private struct GroupMembersView: View {
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    let group: SiteGroup
    @State private var selected: Set<String> = []
    @State private var query = ""
    @State private var saved = false

    private var sites: [Site] {
        let all = store.rawAllSites
        guard !query.isEmpty else { return all }
        return all.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        NavigationStack {
            List(sites) { site in
                Button {
                    if selected.contains(site.key) {
                        selected.remove(site.key)
                    } else {
                        selected.insert(site.key)
                    }
                } label: {
                    HStack {
                        Image(systemName: selected.contains(site.key)
                              ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(Theme.amber)
                        manageSiteRow(
                            site,
                            warehouse: store.warehouseName(
                                forSiteKey: site.key))
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .searchable(text: $query, prompt: "搜索源")
            .navigationTitle("选择源")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                Button("取消") { dismiss() }
                Button(saved ? "已保存 ✓"
                       : "确定保存（\(selected.count)）") {
                    guard !saved else { return }
                    // 保持原分组顺序，新加的排后面。
                    let kept = group.siteKeys.filter { selected.contains($0) }
                    let added = store.rawAllSites.map(\.key).filter {
                        selected.contains($0) && !kept.contains($0)
                    }
                    store.setGroupSites(group, keys: kept + added)
                    // 先在原页给回馈，停一下再关，不直接跳走。
                    saved = true
                    Task {
                        try? await Task.sleep(
                            nanoseconds: 800_000_000)
                        dismiss()
                    }
                }
                .disabled(saved)
            }
            .onAppear { selected = Set(group.siteKeys) }
        }
    }
}

// MARK: - 隐藏或显示源

struct HideSitesView: View {
    @EnvironmentObject private var store: Store
    @State private var query = ""

    private var sites: [Site] {
        let all = store.rawAllSites
        guard !query.isEmpty else { return all }
        return all.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        List {
            Section {
                Text("隐藏的源不会出现在点播源和搜索里，已隐藏 \(store.hiddenSiteKeys.count) 个。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if !store.hiddenSiteKeys.isEmpty {
                    Button("全部显示") { store.hiddenSiteKeys = [] }
                }
            }
            ForEach(sites) { site in
                HStack {
                    manageSiteRow(
                        site,
                        warehouse: store.warehouseName(forSiteKey: site.key))
                    Spacer()
                    HideSiteButton(site: site)
                }
                .opacity(store.isHidden(site: site) ? 0.45 : 1)
            }
        }
        .searchable(text: $query, prompt: "搜索源")
        .navigationTitle("隐藏或显示源")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}

/// DoH 预解析结果盒：探活与预解析重叠跑，结果回来
/// 后写入，探活 work 里线程安全读取。
final class DeadHostsBox: @unchecked Sendable {
    private let lock = NSLock()
    private var hosts = Set<String>()
    func set(_ value: Set<String>) {
        lock.lock(); hosts = value; lock.unlock()
    }
    func contains(_ host: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return hosts.contains(host)
    }
}

// MARK: - 检测源

struct DetectSitesView: View {
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    /// 长按仓/源「源测试」时限定范围：只测这个仓的源
    /// 或只测这一个源，进页自动开测；管理页进来的
    /// 不传 = 全部源、手动点开始。
    var scopeTitle: String?
    var scopedSites: [Site]?
    var scopedWarehouseName: String?
    var autoStart = false
    var showsCloseButton = false
    @State private var autoStarted = false
    @State private var results: [String: SiteProbe.Result] = [:]
    @State private var checking = false
    @State private var done = 0
    // 源列表与仓名进页时算一次存快照。旧版每次渲染都
    // rawAllSites 全表重算、每行再线性扫全部仓找仓名，
    // 多仓几百个源时每回来一个结果就卡一轮，
    // 检测看起来像失效/没反应。
    @State private var sites: [Site] = []
    @State private var warehouseNames: [String: String] = [:]
    @State private var loaded = false
    @State private var generation = 0
    @State private var detectTask: Task<Void, Never>?
    // 结果攒批刷新：几百个源逐个回来就逐个改 @State，
    // 整张列表每回来一个重排一轮，主线程被拖住，
    // 检测看起来一顿一顿。攒够 24 个或 120ms 刷一次。
    @State private var pending: [(Site, SiteProbe.Result)] = []
    @State private var flushScheduled = false
    private var failed: [Site] {
        sites.filter { results[$0.key]?.isFailed == true }
    }
    private var counts: SiteProbe.Counts {
        // 隐藏源一起测，摘要带隐藏数与已恢复可用数。
        SiteProbe.counts(of: sites.compactMap { site in
            results[site.key].map {
                (result: $0, hidden: store.isHidden(site: site))
            }
        })
    }
    /// 能用的放前面（快在前、置顶同组最前），
    /// 待检测其次，无片单/失效垫底，隐藏源整体
    /// 最后黑白显示（测活的排隐藏组首）。
    /// 结果攒批刷新才重排，列表不逐个结果乱跳。
    private var displayedSites: [Site] {
        SiteProbe.displayOrder(
            sites,
            key: \.key,
            result: { results[$0.key] },
            pinnedKeys: store.pinnedSiteKeys,
            hiddenKeys: Set(store.hiddenSiteKeys))
    }

    var body: some View {
        List {
            Section {
                Button(checking
                       ? "停止检测（已测 \(done)/\(sites.count)）"
                       : "开始检测（共 \(sites.count) 个源）") {
                    if checking {
                        stopDetect()
                    } else {
                        // 点按当场给反馈：先切到检测中
                        // （0/总数），不等异步任务排上。
                        checking = true
                        results = [:]
                        done = 0
                        detectTask = Task { await detect() }
                    }
                }
                .disabled(sites.isEmpty)
                if loaded, sites.isEmpty {
                    Text(scopedSites == nil
                         ? "还没有可检测的源，先导入订阅。"
                         : "没有可测试的源（暂不支持的源测不了）。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if checking || !results.isEmpty {
                    // 进度条随源走：可用绿、失效红、
                    // 无片单灰，按各自占总数比例分段，
                    // 测到哪段长到哪，未测部分留轨道色。
                    GeometryReader { geo in
                        let total = Double(max(sites.count, 1))
                        let greenW = geo.size.width
                            * Double(counts.usable) / total
                        let redW = geo.size.width
                            * Double(counts.failed) / total
                        let grayW = geo.size.width
                            * Double(counts.empty) / total
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.primary.opacity(0.15))
                            HStack(spacing: 0) {
                                Rectangle().fill(Color.green)
                                    .frame(width: greenW)
                                Rectangle().fill(Color.red)
                                    .frame(width: redW)
                                Rectangle()
                                    .fill(Color.gray.opacity(0.7))
                                    .frame(width: grayW)
                            }
                        }
                        .clipShape(Capsule())
                        .animation(.easeInOut(duration: 0.25),
                                   value: done)
                    }
                    .frame(height: 6)
                    .accessibilityLabel(
                        "已测 \(done)/\(sites.count)，可用 \(counts.usable)，失效 \(counts.failed)")
                }
                // 数量检测中就显示（已测 x/总数 · 能用 n），
                // 测完明确「能用 n / 共 m」；中途停下
                // 按未测完报已测进度，不冒充测完。
                if checking || !results.isEmpty {
                    Text(SiteProbe.summaryText(
                        counts: counts,
                        total: sites.count,
                        finished: !checking
                            && done >= sites.count))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if sites.contains(where: {
                        store.isPinned(site: $0)
                    }) {
                        Text(SiteProbe.pinRuleText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if !checking, !results.isEmpty {
                    if scopedSites == nil {
                        Button("一键整理（快源靠前 · 隐藏失效）") {
                            store.organizeBySpeed(results: sites
                                .compactMap { site in
                                    results[site.key].map {
                                        (site: site, result: $0)
                                    }
                                })
                        }
                    }
                    if !failed.isEmpty {
                        Button("隐藏全部失效源") {
                            store.hideSites(keys: failed.map(\.key))
                        }
                    }
                }
            }
            ForEach(displayedSites) { site in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        manageSiteRow(
                            site,
                            warehouse: warehouseNames[site.key])
                        if let reason = results[site.key]?.failureReason {
                            Text(reason)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        if store.isHidden(site: site) {
                            // 隐藏源一起测：测活了保持隐藏，
                            // 标明已恢复可用，显不显示用户定。
                            Text(results[site.key]?.outcome == .ok
                                 ? "已隐藏 · 已恢复可用，点「显示」恢复"
                                 : "已隐藏，不出现在点播源和搜索")
                                .font(.caption)
                                .foregroundStyle(
                                    results[site.key]?.outcome == .ok
                                        ? Color.primary : .secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 6) {
                    if let result = results[site.key] {
                        if result.outcome == .ok {
                            // 数字按速度分色：快绿、慢黄、太慢红；
                            // 失效另有红字标注（见下方分支）。
                            Text("\(result.ms) ms")
                                .font(.subheadline.bold())
                                .foregroundStyle(
                                    result.ms < 800 ? Color.green
                                    : result.ms <= 2000 ? Color.yellow
                                    : Color.red)
                        } else if result.outcome == .empty {
                            Text("无片单")
                                .font(.subheadline.bold())
                                .foregroundStyle(.secondary)
                        } else {
                            Text("失效")
                                .font(.subheadline.bold())
                                .foregroundStyle(.red)
                        }
                    } else if checking {
                        // 几百行各挂一个转圈会把列表拖卡，
                        // 待测只写字，进度看顶部进度条。
                        Text("待检测")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    HideSiteButton(site: site)
                    }
                }
                // 隐藏源黑白压暗沉底，失效明显去色，
                // 无片单灰显保留可查；隐藏状态不被
                // 检测改动，测活也等用户点「显示」。
                .saturation(SiteProbe.cardStyle(
                    result: results[site.key],
                    hidden: store.isHidden(site: site)).saturation)
                .opacity(store.isHidden(site: site)
                         ? 0.75
                         : SiteProbe.groupRank(
                            results[site.key]) >= 2
                         ? 0.55 : 1)
            }
        }
        .tint(Color.primary)
        .navigationTitle(scopeTitle ?? "检测源")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            if showsCloseButton {
                Button("关闭") { dismiss() }
            }
        }
        .onAppear {
            APIClient.warmProbeSession()
            if !loaded { loadSnapshot() }
            // 长按「源测试」进来直接开测，不用再点一次；
            // 只自动开一次，测完停在结果上。
            if autoStart, !autoStarted, !sites.isEmpty {
                autoStarted = true
                detectTask = Task { await detect() }
            }
        }
        .onDisappear { stopDetect() }
    }

    private func loadSnapshot() {
        loaded = true
        // 限定范围时只测传入的源（仓内全部/单个源），
        // 仓名用传入的；不限定测全部可用源。
        // 不限定范围测全部：隐藏/失效源一起测看复活，
        // 关掉的仓不测（probeSites 已含隐藏、排关仓）。
        sites = (scopedSites ?? store.probeSites)
            .filter(\.isSupported)
        var names: [String: String] = [:]
        if let scopedWarehouseName {
            for site in sites {
                names[site.key] = scopedWarehouseName
            }
        } else {
            for record in store.subscriptions {
                for site in record.sites where names[site.key] == nil {
                    names[site.key] = record.displayName
                }
            }
        }
        warehouseNames = names
    }

    private func stopDetect() {
        guard checking else { return }
        // 代次+1 让迟到的结果回调作废，界面立刻停，
        // 后台卡住的探活自己收尾。
        generation += 1
        detectTask?.cancel()
        detectTask = nil
        checking = false
        pending = []
        flushScheduled = false
    }

    private func flushPending(gen: Int) {
        guard gen == generation else { return }
        flushScheduled = false
        guard !pending.isEmpty else { return }
        var updated = results
        for (site, result) in pending {
            updated[site.key] = result
        }
        done += pending.count
        // 最近结果落盘：仓内卡片按它排可用在上、
        // 失效/隐藏在下，重启后仍认。
        store.recordProbeResults(
            pending.map { (site: $0.0, result: $0.1) })
        pending = []
        results = updated
    }

    private func detect() async {
        if !loaded { loadSnapshot() }
        generation += 1
        let gen = generation
        checking = true
        results = [:]
        done = 0
        pending = []
        flushScheduled = false
        let all = sites
        // 开了 DoH 并行预解析全部唯一域名，但与探活重叠跑、
        // 不堵开头：旧版先等 DoH（最多 3 秒）才开测，
        // 整批白等一截。DoH 结果回来后，还没轮到的死域名
        // 源直接判失效省一枪；已开测的照常测完。
        // 只有权威 NXDOMAIN 才直接判失效。
        let deadHosts = DeadHostsBox()
        if store.dohEnabled {
            let server = store.dohServer
            Task {
                deadHosts.set(await DoHResolver.nxdomainHosts(
                    among: all, server: server))
            }
        }
        // 统一快速探活：CMS 按网络 96/48 路、JS 6 路、
        // 网关 6 路三道并行，慢源让槽不堵队、
        // 相同源只测一次、CMS 前缀早退。
        await SiteProbe.probeAll(sites: all, work: { site in
            if let host = URL(string: site.api)?.host,
               deadHosts.contains(host) {
                return SiteProbe.Result(
                    outcome: .failed("域名解析失败"), ms: 0)
            }
            return await SiteProbe.probe(site: site)
        }) { site, result in
            guard gen == generation else { return }
            pending.append((site, result))
            // 第一个结果立刻上屏，不攒批等 120ms；
            // 之后才攒批防列表重排。
            if done == 0 || pending.count >= 24 {
                flushPending(gen: gen)
            } else if !flushScheduled {
                flushScheduled = true
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 120_000_000)
                    flushPending(gen: gen)
                }
            }
        }
        if gen == generation {
            flushPending(gen: gen)
            checking = false
            detectTask = nil
        }
    }
}

// MARK: - 自定义搜索顺序

struct SearchOrderView: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        List {
            Section {
                Toggle("自定义搜索顺序", isOn: $store.customSearchOrder)
                Text("开着时搜索先搜排在前面的源（置顶源仍然最先）。拖动右侧把手调整。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            ForEach(store.searchOrderSites) { site in
                manageSiteRow(
                    site,
                    warehouse: store.warehouseName(forSiteKey: site.key))
            }
            .onMove { store.moveSearchOrder(fromOffsets: $0, toOffset: $1) }
        }
        #if os(iOS)
        .environment(\.editMode, .constant(.active))
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .navigationTitle("自定义搜索顺序")
    }
}

// MARK: - 调整订阅顺序

struct SubscriptionOrderView: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        List {
            Section {
                Text("同一个源在多个仓里都有时，靠前的仓优先。拖动右侧把手调整。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            ForEach(store.subscriptions) { record in
                VStack(alignment: .leading, spacing: 2) {
                    Text(record.displayName).lineLimit(1)
                    Text("\(record.sites.count) 个源")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .onMove { store.moveSubscriptions(fromOffsets: $0, toOffset: $1) }
        }
        #if os(iOS)
        .environment(\.editMode, .constant(.active))
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .navigationTitle("调整订阅顺序")
    }
}

// MARK: - 插件源变量

struct PluginVariablesView: View {
    @EnvironmentObject private var store: Store
    @State private var newKey = ""
    @State private var newValue = ""
    @State private var savedStatus: String?

    private var keys: [String] { store.pluginVariables.keys.sorted() }

    var body: some View {
        List {
            Section {
                Text("提供给插件源的 Cookie 和登录信息：插件读取同名变量时自动带上。只存本机。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Section("已保存") {
                if keys.isEmpty {
                    Text("还没有变量").foregroundStyle(.secondary)
                }
                ForEach(keys, id: \.self) { key in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(key).font(.body)
                        Text(store.pluginVariables[key] ?? "")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .onDelete { offsets in
                    for index in offsets {
                        store.pluginVariables.removeValue(forKey: keys[index])
                    }
                }
            }
            Section("添加 / 修改") {
                TextField("变量名（如 cookie）", text: $newKey)
                    .autocorrectionDisabled()
                TextField("变量值", text: $newValue)
                    .autocorrectionDisabled()
                ConfirmActionButton(
                    title: "确定保存变量",
                    disabled: newKey.trimmingCharacters(
                        in: .whitespaces).isEmpty) {
                    let key = newKey.trimmingCharacters(in: .whitespaces)
                    guard !key.isEmpty else { return }
                    store.pluginVariables[key] = newValue
                    newKey = ""
                    newValue = ""
                    savedStatus = "已保存变量「\(key)」，插件源读取时会自动带上。"
                }
                if let savedStatus {
                    InlineConfirmStatus(text: savedStatus,
                                        succeeded: true)
                }
            }
        }
        .navigationTitle("插件源变量")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}

// MARK: - DNS over HTTPS

struct DoHView: View {
    @EnvironmentObject private var store: Store
    @State private var testResult: String?
    @State private var testing = false

    private let presets = [
        "https://dns.alidns.com/dns-query",
        "https://doh.pub/dns-query",
        "https://cloudflare-dns.com/dns-query",
        "https://dns.google/resolve",
    ]

    var body: some View {
        List {
            Section {
                Toggle("DNS over HTTPS", isOn: $store.dohEnabled)
                Text("开启后源检测先经加密 DNS 解析源站域名，域名被污染时更容易判断源是否真失效。视频播放走系统解析，不受影响。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Section("解析服务器") {
                ForEach(presets, id: \.self) { server in
                    Button {
                        store.dohServer = server
                    } label: {
                        HStack {
                            Text(server).font(.subheadline).lineLimit(1)
                            Spacer()
                            if store.dohServer == server {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(Theme.amber)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                TextField("自定义 DoH 地址", text: $store.dohServer)
                    .autocorrectionDisabled()
                    .font(.subheadline)
            }
            Section {
                Button(testing ? "测试中…" : "测试解析") {
                    Task { await test() }
                }
                .disabled(testing)
                if let testResult {
                    Text(testResult)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("DNS over HTTPS")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private func test() async {
        testing = true
        testResult = "正在测试解析…"
        defer { testing = false }
        let host = store.subscriptions.first
            .flatMap { URL(string: $0.urlString)?.host } ?? "example.com"
        do {
            let ips = try await DoHResolver.resolve(
                host: host, server: store.dohServer)
            testResult = ips.isEmpty
                ? "\(host) 没解析到地址，换个服务器试试。"
                : "\(host) → \(ips.joined(separator: ", "))"
        } catch {
            testResult = "解析失败：\(error.localizedDescription)"
        }
    }
}

/// DoH JSON 接口解析（阿里/腾讯/Cloudflare/Google 通用格式）。
enum DoHResolver {
    static func resolve(host: String, server: String) async throws -> [String] {
        let json = try await query(host: host, server: server, timeout: 10)
        let answers = json["Answer"] as? [[String: Any]] ?? []
        return answers.compactMap { $0["data"] as? String }
    }

    /// 域名是否被权威判不存在（NXDOMAIN，Status=3）。
    /// 只有这种才敢直接判源失效：DoH 服务器连不上、
    /// 超时、只回 AAAA 没回 A，都不算源死了，
    /// 交给探活本身用系统解析判断——旧版把 DoH
    /// 任何失败都判「域名解析失败」，DoH 服务器一慢
    /// 整批源全被误判失效。
    static func isNXDOMAIN(host: String, server: String) async -> Bool {
        guard let json = try? await query(
            host: host, server: server, timeout: 2) else {
            return false
        }
        return (json["Status"] as? Int) == 3
    }

    /// 批量预解析：唯一域名全部并行查，整体最多等
    /// 3 秒就开测（没查完的交给探活自己解析）。
    /// 旧版每个源探活前串行查一次 DoH、同域名反复查、
    /// 单次超时 10 秒，开了 DoH 检测反而慢一大截。
    static func nxdomainHosts(
        among sites: [Site], server: String
    ) async -> Set<String> {
        var seen = Set<String>()
        var hosts: [String] = []
        for site in sites {
            guard let host = URL(string: site.api)?.host,
                  seen.insert(host).inserted else { continue }
            hosts.append(host)
        }
        guard !hosts.isEmpty else { return [] }
        var dead = Set<String>()
        // 并发封顶 48：几百个域名齐发会把 DoH 服务器和
        // 本地网络一起打满，反而拖慢同时在跑的探活。
        await withTaskGroup(of: (String, Bool)?.self) { group in
            group.addTask {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                return nil
            }
            var index = 0
            func enqueue() {
                guard index < hosts.count else { return }
                let host = hosts[index]
                index += 1
                group.addTask {
                    (host, await isNXDOMAIN(host: host, server: server))
                }
            }
            for _ in 0..<min(48, hosts.count) { enqueue() }
            for await item in group {
                guard let item else {
                    group.cancelAll()
                    break
                }
                if item.1 { dead.insert(item.0) }
                enqueue()
            }
        }
        return dead
    }

    private static func query(
        host: String, server: String, timeout: TimeInterval
    ) async throws -> [String: Any] {
        var components = URLComponents(string: server)
        components?.queryItems = [
            URLQueryItem(name: "name", value: host),
            URLQueryItem(name: "type", value: "A"),
        ]
        guard let url = components?.url else {
            throw PlayerError.badURL(server)
        }
        var request = URLRequest(url: url)
        request.setValue("application/dns-json",
                         forHTTPHeaderField: "Accept")
        request.timeoutInterval = timeout
        let (data, _) = try await SharedHTTP.session.data(for: request)
        return try JSONSerialization.jsonObject(with: data)
            as? [String: Any] ?? [:]
    }
}

// MARK: - 移除订阅 / 批量开关

struct RemoveSubscriptionsView: View {
    @EnvironmentObject private var store: Store
    @State private var selected: Set<UUID> = []
    @State private var confirming = false

    var body: some View {
        List {
            Section {
                Text("勾选要删除的仓，仓里的源会一起删除，之后可以重新导入。想换新仓就点全选，一次删光旧的。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                HStack {
                    Button("全选") {
                        selected = Set(store.subscriptions.map(\.id))
                    }
                    .disabled(store.subscriptions.isEmpty
                              || selected.count
                                  == store.subscriptions.count)
                    Spacer()
                    Text("已选 \(selected.count) / \(store.subscriptions.count) 个仓")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("取消全选") { selected = [] }
                        .disabled(selected.isEmpty)
                }
            }
            ForEach(store.subscriptions) { record in
                Button {
                    if selected.contains(record.id) {
                        selected.remove(record.id)
                    } else {
                        selected.insert(record.id)
                    }
                } label: {
                    HStack {
                        Image(systemName: selected.contains(record.id)
                              ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(selected.contains(record.id)
                                             ? Color.red : Theme.amber)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(record.displayName).lineLimit(1)
                                .foregroundStyle(Color.primary)
                            Text("\(record.sites.count) 个源")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if !selected.isEmpty {
                Section {
                    Button("删除选中的 \(selected.count) 个仓",
                           role: .destructive) {
                        confirming = true
                    }
                }
            }
        }
        .navigationTitle("批量删除订阅")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .confirmationDialog("删除选中的仓？",
                            isPresented: $confirming,
                            titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                store.removeWarehouses(ids: selected)
                selected = []
            }
            Button("取消", role: .cancel) {}
        }
    }
}

struct BatchToggleView: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        List {
            Section {
                Text("关掉的仓不出现在点播源和搜索里，数据保留，随时可开回。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                HStack {
                    Button("全部开启") {
                        store.disabledWarehouseURLs = []
                    }
                    Spacer()
                    Button("全部关闭") {
                        store.disabledWarehouseURLs =
                            store.subscriptions.map(\.urlString)
                    }
                }
            }
            ForEach(store.subscriptions) { record in
                Toggle(isOn: Binding(
                    get: { store.isEnabled(warehouse: record) },
                    set: { store.setEnabled($0, warehouse: record) }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(record.displayName).lineLimit(1)
                        Text("\(record.sites.count) 个源")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("批量开关订阅")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}

// MARK: - 添加订阅（点播源页右上 +）

struct AddSubscriptionView: View {
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var url = ""
    @State private var busy = false
    @State private var pulling = false
    @State private var message: String?
    @State private var succeeded: Bool?

    var body: some View {
        NavigationStack {
            Form {
                Section("订阅地址（单仓 / 多仓 JSON）") {
                    TextField("https://…", text: $url)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        #endif
                        .onSubmit {
                            if !busy { Task { await add() } }
                        }
                    ConfirmActionButton(
                        title: "确定添加订阅",
                        busyTitle: "添加中…", busy: busy,
                        disabled: Store
                            .normalizedSubscriptionURLString(url)
                            .isEmpty) {
                        Task { await add() }
                    }
                    if let message {
                        InlineConfirmStatus(
                            text: message, succeeded: succeeded,
                            busy: busy || pulling)
                    }
                }
                Section {
                    ConfirmActionButton(
                        title: "从已导入订阅拉取直播列表",
                        busyTitle: "拉取中…", busy: pulling,
                        disabled: busy
                            || store.subscriptions.isEmpty,
                        icon: "antenna.radiowaves.left.and.right") {
                        pulling = true
                        succeeded = nil
                        message = "正在从已导入订阅拉取直播列表…"
                        Task {
                            let count = await store
                                .importSubscriptionLives()
                            pulling = false
                            succeeded = count > 0
                            message = count > 0
                                ? "已拉取 \(count) 个直播列表。"
                                : "订阅里没有可用的直播列表。"
                        }
                    }
                }
            }
            .navigationTitle("添加订阅")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                Button("关闭") { dismiss() }
            }
        }
    }

    private func add() async {
        // 点了立刻给反馈，多仓展开要等一会儿，不能像没反应。
        message = "正在添加订阅源，多仓会逐个展开，请稍等…"
        succeeded = nil
        busy = true
        defer { busy = false }
        do {
            let warehouses = try await store.importSubscription(
                urlString: Store.normalizedSubscriptionURLString(url))
            succeeded = true
            message = warehouses > 1
                ? "多仓导入成功，共展开 \(warehouses) 个仓库，已出现在点播源里。"
                : "订阅导入成功，已出现在点播源里。"
            url = ""
        } catch {
            succeeded = false
            message = "导入失败：\(error.localizedDescription)"
        }
    }
}
