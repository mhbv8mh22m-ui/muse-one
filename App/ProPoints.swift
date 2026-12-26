import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// MARK: - Muse One Pro 与积分
//
// 积分是本机真账本：签到、任务、反馈、兑换都实际记账并持久化，
// 不是演示数字。付费 Pro 尚未开通（无支付渠道），页面诚实标注
// 「即将开通」；积分兑换的 Pro 体验是真的——兑换后体验期内
// Pro 标识、专属光效、签到双倍、反馈优先标记立即生效。
// 现有核心功能（播放、强核、源、助手基础能力）不设付费墙，
// Pro 只加增益与个性，不锁已有功能。

/// Pro 头图背景（鲸鱼 + one，原图 1024×614 横版）按原比例
/// 完整显示：只按宽度定高，绝不 scaledToFill 放大裁切——
/// 塞进高头图填充时鲸鱼和 one 会被放大到只剩局部。
enum ProHeroLayout {
    static let logoWidth: CGFloat = 1024
    static let logoHeight: CGFloat = 614

    /// 给定显示宽度，背景图完整露出的高度。
    static func fittedHeight(width: CGFloat) -> CGFloat {
        guard width > 0 else { return 0 }
        return width * logoHeight / logoWidth
    }
}

/// 积分页配色：颜色给图标和已完成状态，不给积分数字上色。
/// 每个图标有自己的颜色（同设置页一样）；签到完成、任务已领取、
/// 已可用统一绿色，一眼能看出哪些已经做完了。
enum ProPalette {
    /// 已完成绿（签到对勾、已领取、已可用、明细正分）。
    static let completedRGB = (red: 0.10, green: 0.72, blue: 0.32)
    /// 浅底上的深绿字，保证小字也看得清。
    static let completedDeepRGB = (red: 0.02, green: 0.52, blue: 0.22)
    static var completed: Color {
        Color(red: completedRGB.red, green: completedRGB.green,
              blue: completedRGB.blue)
    }
    static var completedDeep: Color {
        Color(red: completedDeepRGB.red, green: completedDeepRGB.green,
              blue: completedDeepRGB.blue)
    }
}

final class PointsStore: ObservableObject {
    static let shared = PointsStore()

    struct Entry: Codable, Identifiable {
        var id = UUID()
        let title: String
        let delta: Int
        let date: Date
    }

    /// 连签奖励表：第 1…7 天，之后每天按第 7 天算。
    static let checkInRewards = [10, 12, 15, 18, 20, 25, 30]
    static let feedbackReward = 20
    /// 积分兑换 Pro 体验的档位。
    static let redeemOptions: [(days: Int, cost: Int)] = [
        (7, 300), (30, 1000)
    ]
    /// 累计获得积分的等级门槛（只升不降，兑换不扣等级）。
    static let levels: [(threshold: Int, name: String)] = [
        (0, "新朋友"), (100, "影迷"), (300, "放映员"),
        (800, "鲸鱼伙伴"), (2000, "深海领航员")
    ]

    @Published private(set) var entries: [Entry] = []
    @Published private(set) var streak = 0
    @Published private(set) var proUntil: Date?
    @Published private(set) var claimedTasks: Set<String> = []
    @Published private(set) var proWaitlisted = false

    private let defaults: UserDefaults
    private var lastCheckInDay: Date?
    private var lastFeedbackDay: Date?

    private enum Key {
        static let entries = "pointsLedgerV1"
        static let streak = "pointsStreak"
        static let lastCheckIn = "pointsLastCheckInDay"
        static let lastFeedback = "pointsLastFeedbackDay"
        static let claimed = "pointsClaimedTasksV1"
        static let proUntil = "proUntil"
        static let waitlist = "proWaitlisted"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Key.entries),
           let decoded = try? JSONDecoder().decode([Entry].self, from: data) {
            entries = decoded
        }
        streak = defaults.integer(forKey: Key.streak)
        lastCheckInDay = defaults.object(forKey: Key.lastCheckIn) as? Date
        lastFeedbackDay = defaults.object(forKey: Key.lastFeedback) as? Date
        claimedTasks = Set(defaults.stringArray(forKey: Key.claimed) ?? [])
        proUntil = defaults.object(forKey: Key.proUntil) as? Date
        proWaitlisted = defaults.bool(forKey: Key.waitlist)
    }

    var balance: Int { entries.reduce(0) { $0 + $1.delta } }
    var lifetimeEarned: Int {
        entries.filter { $0.delta > 0 }.reduce(0) { $0 + $1.delta }
    }
    func isPro(now: Date = Date()) -> Bool {
        guard let proUntil else { return false }
        return proUntil > now
    }
    var levelName: String {
        Self.levels.last { lifetimeEarned >= $0.threshold }?.name ?? "新朋友"
    }
    /// 距下一等级还差多少累计积分；已满级为 nil。
    var pointsToNextLevel: Int? {
        guard let next = Self.levels.first(where: {
            lifetimeEarned < $0.threshold
        }) else { return nil }
        return next.threshold - lifetimeEarned
    }
    var levelProgress: Double {
        let current = Self.levels.last { lifetimeEarned >= $0.threshold }
        guard let next = Self.levels.first(where: {
            lifetimeEarned < $0.threshold
        }) else { return 1 }
        let base = current?.threshold ?? 0
        return Double(lifetimeEarned - base) / Double(next.threshold - base)
    }

    func checkedInToday(now: Date = Date()) -> Bool {
        guard let lastCheckInDay else { return false }
        return Calendar.current.isDate(lastCheckInDay, inSameDayAs: now)
    }

    /// 下一次签到应得积分（含 Pro 双倍）。已签到时返回今天已得数。
    func nextCheckInReward(now: Date = Date()) -> Int {
        let dayIndex: Int
        if checkedInToday(now: now) {
            dayIndex = max(1, streak)
        } else if let lastCheckInDay,
                  Calendar.current.isDate(
                    lastCheckInDay,
                    inSameDayAs: Calendar.current.date(
                        byAdding: .day, value: -1, to: now) ?? now) {
            dayIndex = streak + 1
        } else {
            dayIndex = 1
        }
        let base = Self.checkInRewards[
            min(dayIndex, Self.checkInRewards.count) - 1]
        return isPro(now: now) ? base * 2 : base
    }

    /// 今日签到。成功返回到账积分，今天已签过返回 nil。
    @discardableResult
    func checkIn(now: Date = Date()) -> Int? {
        guard !checkedInToday(now: now) else { return nil }
        let calendar = Calendar.current
        if let lastCheckInDay,
           calendar.isDate(
            lastCheckInDay,
            inSameDayAs: calendar.date(byAdding: .day, value: -1,
                                       to: now) ?? now) {
            streak += 1
        } else {
            streak = 1
        }
        let reward = nextCheckInReward(now: now)
        lastCheckInDay = calendar.startOfDay(for: now)
        append(title: isPro(now: now)
               ? "每日签到（连签 \(streak) 天 · Pro 双倍）"
               : "每日签到（连签 \(streak) 天）",
               delta: reward, now: now)
        defaults.set(streak, forKey: Key.streak)
        defaults.set(lastCheckInDay, forKey: Key.lastCheckIn)
        return reward
    }

    func feedbackRewardedToday(now: Date = Date()) -> Bool {
        guard let lastFeedbackDay else { return false }
        return Calendar.current.isDate(lastFeedbackDay, inSameDayAs: now)
    }

    /// 提交有效反馈的奖励：每天最多一次，防刷分。
    @discardableResult
    func awardFeedback(now: Date = Date()) -> Int? {
        guard !feedbackRewardedToday(now: now) else { return nil }
        lastFeedbackDay = Calendar.current.startOfDay(for: now)
        defaults.set(lastFeedbackDay, forKey: Key.lastFeedback)
        append(title: "提交反馈", delta: Self.feedbackReward, now: now)
        return Self.feedbackReward
    }

    /// 一次性任务领取。领过返回 false。
    @discardableResult
    func claimTask(id: String, title: String, points: Int,
                   now: Date = Date()) -> Bool {
        guard !claimedTasks.contains(id) else { return false }
        claimedTasks.insert(id)
        defaults.set(Array(claimedTasks), forKey: Key.claimed)
        append(title: title, delta: points, now: now)
        return true
    }

    /// 积分兑换 Pro 体验。余额不足返回 false；体验期可叠加延长。
    @discardableResult
    func redeemPro(days: Int, cost: Int, now: Date = Date()) -> Bool {
        guard balance >= cost else { return false }
        let base = max(now, proUntil ?? now)
        proUntil = Calendar.current.date(byAdding: .day, value: days,
                                         to: base)
        defaults.set(proUntil, forKey: Key.proUntil)
        append(title: "兑换 Pro 体验 \(days) 天", delta: -cost, now: now)
        return true
    }

    func joinWaitlist() {
        proWaitlisted = true
        defaults.set(true, forKey: Key.waitlist)
    }

    private func append(title: String, delta: Int, now: Date) {
        entries.insert(Entry(title: title, delta: delta, date: now), at: 0)
        if entries.count > 200 { entries = Array(entries.prefix(200)) }
        if let data = try? JSONEncoder().encode(entries) {
            defaults.set(data, forKey: Key.entries)
        }
    }
}

// MARK: - 页面

struct ProPointsView: View {
    @EnvironmentObject private var store: Store
    @ObservedObject private var points = PointsStore.shared
    @Environment(\.openURL) private var openURL
    @State private var feedbackKind = "问题"
    @State private var feedbackText = ""
    @State private var notice: String?
    @State private var shine = false
    @State private var showingPoster = true

    private var isPro: Bool { points.isPro() }

    var body: some View {
        VStack(spacing: 16) {
            heroCard
            checkInCard
            tasksCard
            feedbackCard
            benefitsCard
            redeemCard
            rulesCard
            ledgerCard
        }
        .alert("积分与 Pro", isPresented: Binding(
            get: { notice != nil },
            set: { if !$0 { notice = nil } })) {
            Button("好", role: .cancel) { notice = nil }
        } message: {
            Text(notice ?? "")
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 2.6)
                .repeatForever(autoreverses: true)) { shine = true }
        }
        .sheet(isPresented: $showingPoster) {
            ProPosterView(isPro: isPro, proUntil: points.proUntil) {
                showingPoster = false
            }
        }
    }

    // MARK: 头图：鲸鱼深海底 + Pro 状态 + 余额 + 等级

    private var heroCard: some View {
        ZStack(alignment: .bottomLeading) {
            // 同海报头图：透明底框定尺寸，图片只做 overlay，
            // 免得宽幅图把卡片撑出屏幕。
            // 背景按原比例完整露出（顶部对齐），余下深海底色，
            // 不放大裁切鲸鱼和 one。
            Color(red: 0.01, green: 0.10, blue: 0.20)
                .frame(maxWidth: .infinity)
                .frame(height: 250)
                .overlay(alignment: .top) {
                    Image("Logo").resizable().scaledToFit()
                }
                .clipped()
            LinearGradient(
                colors: [.black.opacity(0.15), .clear,
                         Color(red: 0.01, green: 0.10, blue: 0.20)
                            .opacity(0.88)],
                startPoint: .top, endPoint: .bottom)
            // Pro 专属光效：体验期内头图有一道缓慢扫过的光带。
            if isPro {
                LinearGradient(
                    colors: [.clear, .white.opacity(0.28), .clear],
                    startPoint: .leading, endPoint: .trailing)
                    .frame(width: 140)
                    .rotationEffect(.degrees(18))
                    .offset(x: shine ? 420 : -220)
                    .blendMode(.screen)
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Label("Muse One Pro", systemImage: "crown.fill")
                        .font(.title2.weight(.black))
                    Spacer()
                    Text(proStatusText)
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(.white.opacity(0.20), in: Capsule())
                }
                Text("光影之间 · 发现好电影")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.88))
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(points.balance)")
                        .font(.system(size: 44, weight: .black,
                                      design: .rounded))
                        .monospacedDigit()
                    Text("积分").font(.headline.weight(.bold))
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(points.levelName)
                            .font(.headline.weight(.bold))
                        Text(levelHint)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.85))
                    }
                }
                ProgressView(value: points.levelProgress)
                    .tint(.white)
            }
            .foregroundStyle(.white)
            .padding(18)
        }
        .frame(height: 250)
        .clipShape(RoundedRectangle(cornerRadius: 24))
        .overlay(RoundedRectangle(cornerRadius: 24)
            .strokeBorder(.white.opacity(0.16), lineWidth: 1))
        .shadow(color: Color(red: 0.02, green: 0.16, blue: 0.30)
            .opacity(0.35), radius: 14, y: 6)
    }

    private var proStatusText: String {
        if isPro, let until = points.proUntil {
            return "Pro 体验中 · 至 \(Self.dayText(until))"
        }
        return "Pro 未开通"
    }

    private var levelHint: String {
        if let remain = points.pointsToNextLevel {
            return "累计 \(points.lifetimeEarned) 分 · 距下一等级 \(remain) 分"
        }
        return "累计 \(points.lifetimeEarned) 分 · 已满级"
    }

    static func dayText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日"
        return formatter.string(from: date)
    }

    // MARK: 签到

    private var checkInCard: some View {
        section("每日签到", "calendar.badge.checkmark", tint: .orange) {
            HStack(spacing: 8) {
                ForEach(1...7, id: \.self) { day in
                    let done = points.checkedInToday()
                        ? day <= min(points.streak, 7)
                        : day < min(points.streak + 1, 7)
                    let isToday = !points.checkedInToday()
                        && day == min(points.streak + 1, 7)
                    VStack(spacing: 5) {
                        Image(systemName: done
                              ? "checkmark.circle.fill"
                              : "circle")
                            .font(.title3)
                            .foregroundStyle(done
                                             ? ProPalette.completed
                                             : isToday ? .orange
                                             : .secondary)
                        Text("+\(PointsStore.checkInRewards[day - 1])")
                            .font(.caption.weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(done
                                             ? ProPalette.completedDeep
                                             : .primary)
                        Text(day == 7 ? "7天+" : "第\(day)天")
                            .font(.caption2)
                            .foregroundStyle(done
                                             ? ProPalette.completedDeep
                                             : .secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(
                        done ? ProPalette.completed.opacity(0.14)
                            : isToday ? Color.orange.opacity(0.14)
                            : .clear,
                        in: RoundedRectangle(cornerRadius: 12))
                }
            }
            Text(points.checkedInToday()
                 ? "今天已签到 · 连签 \(points.streak) 天，明天继续积分更高"
                 : "连签越久积分越多，断签从第 1 天重新算"
                    + (isPro ? " · Pro 体验期内签到双倍" : ""))
                .font(.subheadline).foregroundStyle(.secondary)
            Button {
                if let reward = points.checkIn() {
                    notice = "签到成功，+\(reward) 积分已到账"
                }
            } label: {
                Group {
                    if points.checkedInToday() {
                        Label("今日已签到",
                              systemImage: "checkmark.circle.fill")
                            .foregroundStyle(ProPalette.completedDeep)
                    } else {
                        Text("今日签到 +\(points.nextCheckInReward()) 积分")
                    }
                }
                .fontWeight(.bold)
                .frame(maxWidth: .infinity).padding(.vertical, 12)
            }
            .buttonStyle(.droplet)
            .disabled(points.checkedInToday())
        }
    }

    // MARK: 任务

    private var profileDone: Bool {
        let defaults = UserDefaults.standard
        let name = (defaults.string(forKey: ProfileAvatar.nameKey) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let kind = defaults.string(forKey: ProfileAvatar.kindKey)
            ?? ProfileAvatar.systemKind
        return !name.isEmpty || kind != ProfileAvatar.systemKind
    }

    private var tasksCard: some View {
        section("做任务赚积分", "checklist", tint: .blue) {
            taskRow(id: "first-subscription", icon: "antenna.radiowaves.left.and.right",
                    tint: .blue,
                    title: "导入第一个订阅源",
                    detail: "在点播源右上点 + 添加订阅",
                    points: 50, ready: !store.subscriptions.isEmpty)
            Divider()
            taskRow(id: "first-favorite", icon: "heart.fill",
                    tint: .pink,
                    title: "收藏第一部作品",
                    detail: "在详情页点收藏，方便下次续看",
                    points: 20, ready: !store.favorites.isEmpty)
            Divider()
            taskRow(id: "profile", icon: "person.crop.circle.fill",
                    tint: .purple,
                    title: "完善个人资料",
                    detail: "在设置点头像，改昵称或换头像",
                    points: 30, ready: profileDone)
            Divider()
            taskRow(id: "first-history", icon: "play.circle.fill",
                    tint: .orange,
                    title: "开始第一次播放",
                    detail: "播放任意一部作品，历史会记在这里",
                    points: 20, ready: !store.history.isEmpty)
        }
    }

    private func taskRow(id: String, icon: String, tint: Color,
                         title: String,
                         detail: String, points value: Int,
                         ready: Bool) -> some View {
        let claimed = points.claimedTasks.contains(id)
        return HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(claimed ? ProPalette.completed : tint)
                .frame(width: 38, height: 38)
                .background(
                    (claimed ? ProPalette.completed : tint)
                        .opacity(0.14),
                    in: RoundedRectangle(cornerRadius: 11))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.semibold)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if claimed {
                Label("已领取", systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(ProPalette.completedDeep)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(ProPalette.completed.opacity(0.14),
                                in: Capsule())
            } else {
                Button {
                    if points.claimTask(id: id, title: "任务：\(title)",
                                        points: value) {
                        notice = "+\(value) 积分已到账"
                    }
                } label: {
                    Text(ready ? "领取 +\(value)" : "+\(value)")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(ready
                                         ? ProPalette.completedDeep
                                         : .secondary)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(ready
                                    ? ProPalette.completed.opacity(0.16)
                                    : Color.primary.opacity(0.05),
                                    in: Capsule())
                }
                .buttonStyle(.droplet)
                .disabled(!ready)
            }
        }
        .padding(.horizontal, claimed ? 10 : 0)
        .padding(.vertical, claimed ? 8 : 4)
        .background(claimed
                    ? ProPalette.completed.opacity(0.08) : .clear,
                    in: RoundedRectangle(cornerRadius: 14))
    }

    // MARK: 反馈

    private var feedbackCard: some View {
        section("反馈赚积分", "bubble.left.and.text.bubble.right", tint: .purple) {
            Text("把问题、建议或失效的源告诉我们，帮助 Muse One 变好。"
                 + "每次有效反馈 +\(PointsStore.feedbackReward) 积分，"
                 + "每天最多奖励一次；提交会复制反馈内容并打开交流群，"
                 + "粘贴发送即可。")
                .font(.subheadline).foregroundStyle(.secondary)
            Picker("反馈类型", selection: $feedbackKind) {
                Text("问题").tag("问题")
                Text("建议").tag("建议")
                Text("源失效").tag("源失效")
            }
            .pickerStyle(.segmented)
            #if os(tvOS)
            TextField("写下反馈", text: $feedbackText, axis: .vertical)
                .lineLimit(3...6)
                .padding(8)
                .background(Color.primary.opacity(0.05),
                            in: RoundedRectangle(cornerRadius: 12))
            #else
            TextEditor(text: $feedbackText)
                .frame(minHeight: 92)
                .padding(8)
                .background(Color.primary.opacity(0.05),
                            in: RoundedRectangle(cornerRadius: 12))
            #endif
            HStack {
                Text(points.feedbackRewardedToday()
                     ? "今天的反馈积分已领取，仍可继续反馈"
                     : "写满 10 个字即可提交领积分")
                    .font(.caption)
                    .foregroundStyle(points.feedbackRewardedToday()
                                     ? ProPalette.completedDeep
                                     : .secondary)
                Spacer()
                Text("\(feedbackText.count) 字")
                    .font(.caption).foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Button {
                submitFeedback()
            } label: {
                Text(points.feedbackRewardedToday()
                     ? "提交反馈"
                     : "提交反馈 +\(PointsStore.feedbackReward) 积分")
                    .fontWeight(.bold)
                    .frame(maxWidth: .infinity).padding(.vertical, 12)
            }
            .buttonStyle(.droplet)
            .disabled(feedbackText.trimmingCharacters(
                in: .whitespacesAndNewlines).count < 10)
        }
    }

    private func submitFeedback() {
        let version = Bundle.main
            .object(forInfoDictionaryKey: "CFBundleShortVersionString")
            as? String ?? ""
        let build = Bundle.main
            .object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        let text = (isPro ? "【Pro 优先反馈】" : "")
            + "【\(feedbackKind)】\(feedbackText)"
            + "\n（Muse One \(version) · 构建 \(build)）"
        copyToPasteboard(text)
        let reward = points.awardFeedback()
        feedbackText = ""
        if let url = URL(string: "https://t.me/museoneplayer") {
            openURL(url)
        }
        notice = reward != nil
            ? "反馈已复制，+\(reward!) 积分到账。在交流群粘贴发送即可"
            : "反馈已复制，在交流群粘贴发送即可（今天的反馈积分已领过）"
    }

    private func copyToPasteboard(_ text: String) {
        #if os(iOS)
        UIPasteboard.general.string = text
        #elseif os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }

    // MARK: Pro 权益

    private var benefitsCard: some View {
        section("Pro 权益", "crown", tint: .orange) {
            Text("播放、订阅源、助手基础能力一直免费，"
                 + "Pro 只加增益和个性，不锁已有功能。")
                .font(.subheadline).foregroundStyle(.secondary)
            benefitRow("crown.fill", tint: .orange, "Pro 标识与专属光效",
                       "设置头图与本页显示 Pro 状态，鲸鱼头图带专属光带",
                       available: true)
            benefitRow("calendar.badge.checkmark", tint: .orange, "签到积分双倍",
                       "体验期内每日签到积分翻倍，连签攒得更快",
                       available: true)
            benefitRow("bolt.fill", tint: .orange, "反馈优先处理",
                       "反馈自动带 Pro 优先标记，问题先看、先修",
                       available: true)
            benefitRow("sparkles", tint: .purple, "画质预设包",
                       "HDR 场景预设一键套用，不用逐项调",
                       available: false)
            benefitRow("face.smiling", tint: .pink, "助手情绪与音色包",
                       "陪看情绪更丰富，自然语音更多声线可选",
                       available: false)
            benefitRow("waveform.path.ecg", tint: .teal, "源健康自动巡检",
                       "定期检测订阅源，失效源自动提醒并建议隐藏",
                       available: false)
            benefitRow("rocket.fill", tint: .blue, "新功能抢先体验",
                       "新版本功能先给 Pro 体验，再逐步开放",
                       available: false)
        }
    }

    private func benefitRow(_ icon: String, tint: Color,
                            _ title: String,
                            _ detail: String, available: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(available ? tint : .secondary)
                .frame(width: 38, height: 38)
                .background((available ? tint : Color.secondary)
                                .opacity(0.14),
                            in: RoundedRectangle(cornerRadius: 11))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.semibold)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Label(available ? "已可用" : "规划中",
                  systemImage: available
                      ? "checkmark.circle.fill" : "clock")
                .font(.caption.weight(.bold))
                .padding(.horizontal, 9).padding(.vertical, 4)
                .background(available
                            ? ProPalette.completed.opacity(0.14)
                            : Color.primary.opacity(0.05),
                            in: Capsule())
                .foregroundStyle(available
                                 ? ProPalette.completedDeep : .secondary)
        }
        .padding(.vertical, 4)
    }

    // MARK: 兑换与付费计划

    private var redeemCard: some View {
        section("积分兑换 Pro 体验", "gift", tint: .pink) {
            ForEach(Array(PointsStore.redeemOptions.enumerated()),
                    id: \.offset) { _, option in
                HStack(spacing: 12) {
                    Image(systemName: "crown.fill")
                        .font(.title3)
                        .foregroundStyle(.pink)
                        .frame(width: 38, height: 38)
                        .background(Color.pink.opacity(0.14),
                                    in: RoundedRectangle(cornerRadius: 11))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Pro 体验 \(option.days) 天")
                            .fontWeight(.semibold)
                        Text("兑换后立即生效，可叠加延长")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        if points.redeemPro(days: option.days,
                                            cost: option.cost) {
                            notice = "兑换成功，Pro 体验已生效"
                        }
                    } label: {
                        Text("\(option.cost) 积分")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(
                                points.balance >= option.cost
                                    ? ProPalette.completedDeep
                                    : Color.secondary)
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(
                                ProPalette.completed.opacity(
                                    points.balance >= option.cost
                                        ? 0.16 : 0.05),
                                in: Capsule())
                    }
                    .buttonStyle(.droplet)
                    .disabled(points.balance < option.cost)
                }
                .padding(.vertical, 4)
            }
            Divider()
            Text("付费 Pro（月度 / 年度 / 终身）即将开通，"
                 + "开通前不会收费，也不会锁现有功能。")
                .font(.subheadline).foregroundStyle(.secondary)
            Button {
                points.joinWaitlist()
                notice = "已记下，开通时会第一时间在应用内告诉你"
            } label: {
                Label(points.proWaitlisted
                      ? "已加入开通提醒" : "加入开通提醒",
                      systemImage: points.proWaitlisted
                          ? "checkmark.circle.fill" : "bell")
                    .fontWeight(.bold)
                    .frame(maxWidth: .infinity).padding(.vertical, 12)
            }
            .buttonStyle(.droplet)
            .disabled(points.proWaitlisted)
        }
    }

    // MARK: 规则说明

    private var rulesCard: some View {
        section("积分规则", "list.bullet.clipboard", tint: .teal) {
            ruleRow("怎么赚",
                    "每日签到 10–30 分（连签递增，Pro 体验期双倍）；"
                    + "完成任务一次 20–50 分；提交有效反馈每次 "
                    + "\(PointsStore.feedbackReward) 分，每天最多奖励一次。")
            ruleRow("怎么用",
                    "300 分兑换 Pro 体验 7 天，1000 分兑换 30 天，"
                    + "兑换立即生效、可以叠加延长。")
            ruleRow("等级",
                    "按累计获得的积分升级（新朋友 → 影迷 → 放映员 → "
                    + "鲸鱼伙伴 → 深海领航员），兑换花掉积分不降级。")
            ruleRow("有效期",
                    "积分不过期；Pro 体验到期后标识与双倍签到暂停，"
                    + "积分余额保留，可再次兑换。")
            ruleRow("说明",
                    "积分只记录在本机，没有现金价值，不能转让或提现；"
                    + "删除应用或清除数据会一并清掉积分与体验期。")
        }
    }

    private func ruleRow(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).fontWeight(.semibold)
            Text(detail).font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 3)
    }

    // MARK: 明细

    private var ledgerCard: some View {
        section("积分明细", "list.bullet.rectangle", tint: .indigo) {
            if points.entries.isEmpty {
                Text("还没有积分记录，先完成今日签到吧")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                ForEach(points.entries.prefix(12)) { entry in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.title).fontWeight(.semibold)
                                .lineLimit(1)
                            Text(Self.dateText(entry.date))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(entry.delta >= 0
                             ? "+\(entry.delta)" : "\(entry.delta)")
                            .font(.headline.weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(entry.delta >= 0
                                ? ProPalette.completedDeep
                                : Color.secondary)
                    }
                    .padding(.vertical, 3)
                }
            }
        }
    }

    static func dateText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter.string(from: date)
    }

    private func section<Content: View>(
        _ title: String, _ icon: String, tint: Color,
        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .foregroundStyle(tint)
                    .frame(width: 34, height: 34)
                    .background(tint.opacity(0.14),
                                in: RoundedRectangle(cornerRadius: 10))
                Text(title)
            }
            .font(.title3.weight(.black))
            content()
        }
        .lineSpacing(3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .glassCard()
    }
}

// MARK: - Pro 介绍海报
//
// 点「积分与 Pro」先跳出的原创海报：深海鲸鱼原图完整露出、光带扫过、
// 气泡上浮，标题/设备/权益逐个浮现。状态文案按真实账本写——
// 体验中显示到期日，未开通就明说可用积分兑换，不冒充永久激活。

struct ProPosterView: View {
    let isPro: Bool
    let proUntil: Date?
    let onContinue: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false
    @State private var drift = false

    private let devices: [(icon: String, name: String, color: Color)] = [
        ("iphone", "iPhone", Color(red: 0.98, green: 0.45, blue: 0.55)),
        ("ipad", "iPad", Color(red: 0.20, green: 0.85, blue: 0.80)),
        ("laptopcomputer", "Mac", Color(red: 0.55, green: 0.65, blue: 1.0)),
        ("appletv", "Apple TV", Color(red: 0.30, green: 0.70, blue: 1.0))
    ]

    // 浅色版：浅蓝白底 + 深海墨字，鲸鱼图完整露出在顶部。
    private let pageBG = Color(red: 0.94, green: 0.97, blue: 1.0)
    private let ink = Color(red: 0.04, green: 0.10, blue: 0.20)

    var body: some View {
        ZStack(alignment: .topTrailing) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    hero
                    devicesSection
                    actionsSection
                }
                // 钉死为屏幕宽，整页不被头图撑出屏幕。
                .containerRelativeFrame(.horizontal)
            }
            .background(pageBG.ignoresSafeArea())
            closeButton
        }
        .foregroundStyle(ink)
        .environment(\.colorScheme, .light)
        .onAppear { startAnimations() }
    }

    // MARK: 海报头图

    private var hero: some View {
        // 背景图按原比例完整露出（正常尺寸）：横版图只按屏宽
        // 定高，鲸鱼和 one 全部看得见，不再放大裁切；标题和
        // 状态挪到图下方浅色底上，不压图。
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                Image("Logo")
                    .resizable().scaledToFit()
                    .frame(maxWidth: .infinity)
                // 下沿渐隐进浅色底，图与页面衔接不生硬。
                LinearGradient(
                    colors: [.clear, .clear, pageBG],
                    startPoint: .top, endPoint: .bottom)
                lightSweep
                bubbles
            }
            .clipped()
            heroText
        }
        .background(pageBG)
    }

    private var lightSweep: some View {
        LinearGradient(
            colors: [.clear, .white.opacity(0.30),
                     Color(red: 0.45, green: 0.85, blue: 1).opacity(0.22),
                     .clear],
            startPoint: .leading, endPoint: .trailing)
            .frame(width: 170)
            .rotationEffect(.degrees(16))
            .offset(x: drift ? 520 : -260)
            .blendMode(.screen)
            .allowsHitTesting(false)
    }

    private var bubbles: some View {
        ZStack {
            ForEach(0..<14, id: \.self) { index in
                Circle()
                    .strokeBorder(.white.opacity(0.35), lineWidth: 1)
                    .background(Circle().fill(.white.opacity(0.08)))
                    .frame(width: bubbleSize(index),
                           height: bubbleSize(index))
                    .offset(x: bubbleX(index),
                            y: drift ? bubbleRise(index) : 70)
                    .opacity(drift ? 0.85 : 0.25)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
    }

    private func bubbleSize(_ index: Int) -> CGFloat {
        CGFloat(5 + (index * 7) % 16)
    }
    private func bubbleX(_ index: Int) -> CGFloat {
        CGFloat(-170 + (index * 53) % 340)
    }
    private func bubbleRise(_ index: Int) -> CGFloat {
        CGFloat(-100 + (index * 37) % 110)
    }

    private var heroText: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("MUSE ONE PRO · 多屏通行证")
                .font(.subheadline.weight(.bold))
                .tracking(2)
                .foregroundStyle(ink.opacity(0.62))
                .modifier(ProPosterReveal(appeared: appeared, delay: 0.05))
            Text("深海有光，\n好戏登场。")
                .font(.system(size: 54, weight: .black))
                .lineSpacing(4)
                .shadow(color: ink.opacity(0.10), radius: 8, y: 3)
                .modifier(ProPosterReveal(appeared: appeared, delay: 0.16))
            statusBlock
                .modifier(ProPosterReveal(appeared: appeared, delay: 0.34))
                .padding(.top, 18)
        }
        .padding(.horizontal, 26)
        .padding(.top, 6)
        .padding(.bottom, 30)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private var statusBlock: some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(statusTitle, systemImage: isPro
                  ? "checkmark.seal.fill" : "crown.fill")
                .font(.title2.weight(.black))
                .foregroundStyle(isPro ? ProPalette.completedDeep
                                       : .orange)
            Text(statusDetail)
                .font(.body.weight(.semibold))
                .foregroundStyle(ink.opacity(0.68))
                .lineSpacing(3)
        }
    }

    private var statusTitle: String {
        if isPro, let proUntil {
            return "Pro 体验中 · 至 \(ProPointsView.dayText(proUntil))"
        }
        return "Muse One Pro"
    }

    private var statusDetail: String {
        isPro
            ? "每一块屏幕，都陪你接着看。"
            : "签到、任务和反馈攒积分，兑换 Pro 体验；基础功能一直免费。"
    }

    // MARK: 设备

    private var devicesSection: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Text("一块通行证，多屏同行")
                    .font(.title3.weight(.black))
                Spacer()
                Label(isPro ? "体验有效" : "积分兑换",
                      systemImage: "checkmark.shield")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(ProPalette.completedDeep)
            }
            HStack(spacing: 10) {
                ForEach(Array(devices.enumerated()), id: \.offset) {
                    index, device in
                    VStack(spacing: 9) {
                        Image(systemName: device.icon)
                            .font(.system(size: 34, weight: .semibold))
                            .foregroundStyle(device.color)
                            .frame(height: 44)
                        Text(device.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(ink.opacity(0.78))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .frame(maxWidth: .infinity)
                    .modifier(ProPosterReveal(appeared: appeared,
                                           delay: 0.46 + Double(index) * 0.09))
                }
            }
        }
        .padding(.horizontal, 26)
        .padding(.vertical, 26)
    }

    // MARK: 下一步

    private var actionsSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("下一幕，由你开启。")
                .font(.title.weight(.black))
                .padding(.bottom, 10)
                .modifier(ProPosterReveal(appeared: appeared, delay: 0.84))
            posterRow(icon: "antenna.radiowaves.left.and.right",
                      color: Color(red: 1, green: 0.72, blue: 0.25),
                      title: "带上你的片源",
                      detail: "订阅、直播、网盘和媒体库，都由你自己配置",
                      delay: 0.94)
            posterRow(icon: "arrow.triangle.2.circlepath",
                      color: Color(red: 0.35, green: 0.80, blue: 1),
                      title: "每一屏接着看",
                      detail: "收藏、历史与偏好可在设备之间同步",
                      delay: 1.04)
            posterRow(icon: "sparkles",
                      color: Color(red: 0.95, green: 0.55, blue: 0.85),
                      title: "探索全部 Pro 权益",
                      detail: "已可用与规划中的权益，在积分页分开标明",
                      delay: 1.14)
            Button(action: onContinue) {
                Text(isPro ? "查看积分与权益" : "查看积分，兑换体验")
                    .font(.headline.weight(.black))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(
                        LinearGradient(
                            colors: [Color(red: 0.02, green: 0.25,
                                           blue: 0.55),
                                     Color(red: 0.05, green: 0.45,
                                           blue: 0.85)],
                            startPoint: .leading, endPoint: .trailing),
                        in: RoundedRectangle(cornerRadius: 16))
            }
            .buttonStyle(.droplet)
            .padding(.top, 22)
            .modifier(ProPosterReveal(appeared: appeared, delay: 1.26))
            Text("光影之间 · 发现好电影")
                .font(.caption.weight(.semibold))
                .foregroundStyle(ink.opacity(0.50))
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.top, 18)
                .padding(.bottom, 28)
        }
        .padding(.horizontal, 26)
    }

    private func posterRow(icon: String, color: Color, title: String,
                           detail: String, delay: Double) -> some View {
        HStack(spacing: 16) {
            Image(systemName: icon)
                .font(.title2.weight(.bold))
                .foregroundStyle(color)
                .frame(width: 42, height: 42)
                .background(color.opacity(0.16),
                            in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline.weight(.bold))
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(ink.opacity(0.62))
                    .lineSpacing(2)
            }
            Spacer()
            Image(systemName: "arrow.up.right")
                .font(.headline.weight(.bold))
                .foregroundStyle(ink.opacity(0.45))
        }
        .padding(.vertical, 16)
        .overlay(alignment: .bottom) {
            Rectangle().fill(ink.opacity(0.10)).frame(height: 1)
        }
        .modifier(ProPosterReveal(appeared: appeared, delay: delay))
    }

    private var closeButton: some View {
        Button(action: onContinue) {
            Image(systemName: "xmark")
                .font(.headline.weight(.black))
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(.black.opacity(0.38), in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.22)))
        }
        .buttonStyle(.droplet)
        .padding(18)
        .accessibilityLabel("关闭 Pro 介绍")
    }

    private func startAnimations() {
        guard !reduceMotion else {
            appeared = true
            drift = true
            return
        }
        withAnimation(.spring(response: 0.72, dampingFraction: 0.82)) {
            appeared = true
        }
        withAnimation(.easeInOut(duration: 7)
            .repeatForever(autoreverses: true)) {
            drift = true
        }
    }
}

/// 海报元素入场：从下方浮起并淡入，按 delay 逐个出现。
private struct ProPosterReveal: ViewModifier {
    let appeared: Bool
    let delay: Double

    func body(content: Content) -> some View {
        content
            .opacity(appeared ? 1 : 0)
            .offset(y: appeared ? 0 : 26)
            .scaleEffect(appeared ? 1 : 0.97)
            .animation(.spring(response: 0.68, dampingFraction: 0.84)
                .delay(delay), value: appeared)
    }
}
