import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// MARK: - 外观自定义（模式 / 界面风格 / 颜色）
//
// 默认就是现在这套：深色影院 + 液态玻璃 + 无色黑白灰。
// 用户可在设置 → 外观 里改：
// - 外观模式 appearanceV2：light / dark / auto（已有键）
// - 界面风格 uiStyle：glass（默认）/ cinema / tech / minimal
// - 主题色 accentChoice：mono（默认无色）/ 预设色 / custom 自定义
// - 背景色 backgroundChoice：default（默认）/ 预设色 / custom 自定义
// - 氛围强度 ambientIntensity：0...1，默认 0.5 = 现在的浓度
// 自定义颜色以 #RRGGBB 存 accentCustomHex / backgroundCustomHex。

/// 简单 RGB（0...1），方便混色与单测，不依赖平台颜色类。
struct ThemeRGB: Equatable {
    var red: Double
    var green: Double
    var blue: Double

    var color: Color { Color(red: red, green: green, blue: blue) }

    /// 向另一颜色混 amount（0 = 自己，1 = 对方）。
    func mixed(with other: ThemeRGB, amount: Double) -> ThemeRGB {
        let t = min(max(amount, 0), 1)
        return ThemeRGB(
            red: red + (other.red - red) * t,
            green: green + (other.green - green) * t,
            blue: blue + (other.blue - blue) * t)
    }

    var luminance: Double {
        0.2126 * red + 0.7152 * green + 0.0722 * blue
    }

    static let white = ThemeRGB(red: 1, green: 1, blue: 1)
    static let black = ThemeRGB(red: 0, green: 0, blue: 0)

    /// 解析 #RRGGBB / RRGGBB / #RGB，失败返回 nil。
    static func parse(hex: String) -> ThemeRGB? {
        var text = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("#") { text.removeFirst() }
        if text.count == 3 {
            text = text.map { "\($0)\($0)" }.joined()
        }
        guard text.count == 6,
              let value = UInt32(text, radix: 16) else { return nil }
        return ThemeRGB(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255)
    }

    var hexString: String {
        func part(_ v: Double) -> String {
            String(format: "%02X", Int((min(max(v, 0), 1) * 255).rounded()))
        }
        return "#" + part(red) + part(green) + part(blue)
    }
}

/// 一个可选颜色：id 存设置，name 显示，rgb 为基准色。
/// 深色模式下自动提亮，保证压在黑底上也看得清。
struct ThemeColorChoice: Identifiable, Equatable {
    let id: String
    let name: String
    let rgb: ThemeRGB?
}

enum AppearanceCustom {
    /// 外观模式键与默认值：默认深色（2026-12-24 用户定版），
    /// 浅色 / 跟随系统仍可在设置 → 外观里选。
    static let appearanceKey = "appearanceV2"
    static let defaultAppearance = "dark"
    /// 旧设备一次性切到新默认的标记（只存本机、不进 iCloud
    /// 同步，每台设备各自迁一次）。
    static let darkDefaultMigrationKey =
        "appearanceDarkDefaultMigratedV1"

    /// 旧版本可能已把浅色存进 appearanceV2，只改 @AppStorage
    /// 默认值的话旧设备不会变深。首次启动新版时强制切一次
    /// 深色并打标记；之后用户自己切回浅色 / 跟随系统都保留，
    /// 不再被覆盖。
    static func applyDarkDefaultMigration(
        defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: darkDefaultMigrationKey)
        else { return }
        defaults.set(defaultAppearance, forKey: appearanceKey)
        defaults.set(true, forKey: darkDefaultMigrationKey)
    }

    static let accentKey = "accentChoice"
    static let accentCustomKey = "accentCustomHex"
    static let backgroundKey = "backgroundChoice"
    static let backgroundCustomKey = "backgroundCustomHex"
    static let ambientKey = "ambientIntensity"
    static let defaultAmbient = 0.5

    /// 主题色预设。mono 是默认（无色黑白灰，和现在一样）。
    static let accentChoices: [ThemeColorChoice] = [
        ThemeColorChoice(id: "mono", name: "无色", rgb: nil),
        ThemeColorChoice(id: "whale", name: "深海蓝",
                         rgb: ThemeRGB(red: 0.04, green: 0.36, blue: 0.62)),
        ThemeColorChoice(id: "amber", name: "琥珀",
                         rgb: ThemeRGB(red: 0.85, green: 0.52, blue: 0.08)),
        ThemeColorChoice(id: "coral", name: "珊瑚红",
                         rgb: ThemeRGB(red: 0.88, green: 0.30, blue: 0.24)),
        ThemeColorChoice(id: "pink", name: "樱粉",
                         rgb: ThemeRGB(red: 0.90, green: 0.38, blue: 0.58)),
        ThemeColorChoice(id: "purple", name: "紫罗兰",
                         rgb: ThemeRGB(red: 0.50, green: 0.32, blue: 0.85)),
        ThemeColorChoice(id: "teal", name: "青绿",
                         rgb: ThemeRGB(red: 0.02, green: 0.58, blue: 0.55)),
        ThemeColorChoice(id: "green", name: "森绿",
                         rgb: ThemeRGB(red: 0.18, green: 0.62, blue: 0.30)),
        ThemeColorChoice(id: "custom", name: "自定义", rgb: nil),
    ]

    /// 背景色预设。default 是默认（深色深海 / 浅色白底渐变）。
    static let backgroundChoices: [ThemeColorChoice] = [
        ThemeColorChoice(id: "default", name: "默认", rgb: nil),
        ThemeColorChoice(id: "whale", name: "深海",
                         rgb: ThemeRGB(red: 0.05, green: 0.30, blue: 0.52)),
        ThemeColorChoice(id: "warm", name: "暖阳",
                         rgb: ThemeRGB(red: 0.88, green: 0.55, blue: 0.22)),
        ThemeColorChoice(id: "rose", name: "玫瑰",
                         rgb: ThemeRGB(red: 0.88, green: 0.42, blue: 0.52)),
        ThemeColorChoice(id: "lavender", name: "薰衣草",
                         rgb: ThemeRGB(red: 0.55, green: 0.45, blue: 0.88)),
        ThemeColorChoice(id: "mint", name: "薄荷",
                         rgb: ThemeRGB(red: 0.25, green: 0.75, blue: 0.58)),
        ThemeColorChoice(id: "sky", name: "天青",
                         rgb: ThemeRGB(red: 0.30, green: 0.62, blue: 0.90)),
        ThemeColorChoice(id: "custom", name: "自定义", rgb: nil),
    ]

    /// 界面风格：id / 显示名。glass 是默认（现在的液态玻璃）。
    static let styleChoices: [(id: String, name: String)] = [
        ("glass", "液态玻璃"),
        ("cinema", "影院氛围"),
        ("tech", "科技霓虹"),
        ("minimal", "极简纯净"),
    ]

    static func accentName(_ id: String) -> String {
        accentChoices.first { $0.id == id }?.name ?? "无色"
    }

    static func backgroundName(_ id: String) -> String {
        backgroundChoices.first { $0.id == id }?.name ?? "默认"
    }

    static func styleName(_ id: String) -> String {
        styleChoices.first { $0.id == id }?.name ?? "液态玻璃"
    }

    /// 当前主题色基准 RGB；mono / 未知返回 nil（走无色黑白灰）。
    static func accentRGB(choice: String, customHex: String) -> ThemeRGB? {
        if choice == "custom" {
            return ThemeRGB.parse(hex: customHex)
                ?? ThemeRGB(red: 0.04, green: 0.52, blue: 1.0)
        }
        return accentChoices.first { $0.id == choice }?.rgb
    }

    /// 当前背景色基准 RGB；default / 未知返回 nil（走默认渐变）。
    static func backgroundRGB(choice: String,
                              customHex: String) -> ThemeRGB? {
        if choice == "custom" {
            return ThemeRGB.parse(hex: customHex)
                ?? ThemeRGB(red: 0.96, green: 0.92, blue: 0.85)
        }
        return backgroundChoices.first { $0.id == choice }?.rgb
    }

    /// 主题色在当前明暗下的实际颜色：深色提亮、浅色压暗过亮色，
    /// 保证当文字/图标时两种底都看得清。
    static func accentColor(choice: String, customHex: String,
                            isLight: Bool) -> Color? {
        guard let base = accentRGB(choice: choice,
                                   customHex: customHex) else {
            return nil
        }
        if isLight {
            // 太亮的颜色（黄/浅粉）在白底上看不清，压暗一点。
            let adjusted = base.luminance > 0.55
                ? base.mixed(with: .black, amount: 0.28) : base
            return adjusted.color
        }
        return base.mixed(with: .white, amount: 0.30).color
    }

    /// 主题色深一档（渐变尾、次要强调）。
    static func accentDeepColor(choice: String, customHex: String,
                                isLight: Bool) -> Color? {
        guard let base = accentRGB(choice: choice,
                                   customHex: customHex) else {
            return nil
        }
        return isLight
            ? base.mixed(with: .black, amount: 0.22).color
            : base.mixed(with: .white, amount: 0.08).color
    }

    /// 背景渐变三档：浅色把所选色冲淡成近白，深色压暗成近黑，
    /// 文字可读性不被背景色破坏。
    static func backgroundGradient(rgb: ThemeRGB,
                                   isLight: Bool) -> [Color] {
        if isLight {
            return [rgb.mixed(with: .white, amount: 0.92).color,
                    rgb.mixed(with: .white, amount: 0.84).color,
                    rgb.mixed(with: .white, amount: 0.74).color]
        }
        return [rgb.mixed(with: .black, amount: 0.72).color,
                rgb.mixed(with: .black, amount: 0.84).color,
                rgb.mixed(with: .black, amount: 0.93).color]
    }

    /// 氛围光团浓度倍率：滑杆 0...1，默认 0.5 = 现在的浓度（1 倍）；
    /// 极简风格直接关掉氛围，影院/科技加强。
    static func ambientFactor(style: String, intensity: Double) -> Double {
        let base = min(max(intensity, 0), 1) * 2
        switch style {
        case "minimal": return 0
        case "cinema": return base * 1.6
        case "tech": return base * 1.3
        default: return base
        }
    }
}

// MARK: - 图标逐个选色
//
// 每个主要图标一个槽位：底栏 tab.*、电视导航 tv.*、
// 设置清单 settings.*。设置图标默认每项有自己的颜色；
// 逐个选了颜色只影响那一个图标，选黑白灰整套则全变无色。存法：
// iconColorOverrides = "tab.now=whale,settings.pro=#FF9500"

struct IconColorSlot: Identifiable, Equatable {
    let id: String
    let group: String
    let title: String
    let icon: String
}

extension AppearanceCustom {
    static let iconColorsKey = "iconColorOverrides"

    static let iconSlots: [IconColorSlot] = [
        // 底栏（手机/iPad/Mac）
        IconColorSlot(id: "tab.now", group: "底部栏",
                      title: "现在播放", icon: "play.rectangle"),
        IconColorSlot(id: "tab.sources", group: "底部栏",
                      title: "点播源",
                      icon: "antenna.radiowaves.left.and.right"),
        IconColorSlot(id: "tab.live", group: "底部栏",
                      title: "直播", icon: "tv"),
        IconColorSlot(id: "tab.search", group: "底部栏",
                      title: "搜索", icon: "magnifyingglass"),
        IconColorSlot(id: "tab.discover", group: "底部栏",
                      title: "发现", icon: "safari"),
        IconColorSlot(id: "tab.favorites", group: "底部栏",
                      title: "收藏", icon: "heart"),
        IconColorSlot(id: "tab.drive", group: "底部栏",
                      title: "网盘", icon: "externaldrive"),
        IconColorSlot(id: "tab.library", group: "底部栏",
                      title: "媒体库", icon: "server.rack"),
        IconColorSlot(id: "tab.local", group: "底部栏",
                      title: "本地文件", icon: "folder"),
        IconColorSlot(id: "tab.settings", group: "底部栏",
                      title: "设置", icon: "gearshape"),
        IconColorSlot(id: "tab.assistant", group: "底部栏",
                      title: "助手", icon: "sparkles"),
        // 设置单独导航列表
        IconColorSlot(id: "settings.subscription", group: "设置",
                      title: "订阅源", icon: "antenna.radiowaves.left.and.right"),
        IconColorSlot(id: "settings.live", group: "设置",
                      title: "直播源", icon: "tv"),
        IconColorSlot(id: "settings.plugin", group: "设置",
                      title: "插件源", icon: "puzzlepiece.extension"),
        IconColorSlot(id: "settings.speed", group: "设置",
                      title: "源测速", icon: "gauge.medium"),
        IconColorSlot(id: "settings.drive", group: "设置",
                      title: "网盘", icon: "externaldrive"),
        IconColorSlot(id: "settings.library", group: "设置",
                      title: "媒体库", icon: "server.rack"),
        IconColorSlot(id: "settings.local", group: "设置",
                      title: "本地文件", icon: "folder"),
        IconColorSlot(id: "settings.discover", group: "设置",
                      title: "发现", icon: "safari"),
        IconColorSlot(id: "settings.appearance", group: "设置",
                      title: "外观", icon: "paintbrush"),
        IconColorSlot(id: "settings.bottombar", group: "设置",
                      title: "底部栏", icon: "rectangle.bottomthird.inset.filled"),
        IconColorSlot(id: "settings.playback", group: "设置",
                      title: "播放", icon: "play.rectangle"),
        IconColorSlot(id: "settings.subtitle", group: "设置",
                      title: "字幕", icon: "captions.bubble"),
        IconColorSlot(id: "settings.companion", group: "设置",
                      title: "陪看", icon: "eyes"),
        IconColorSlot(id: "settings.icloud", group: "设置",
                      title: "iCloud 同步", icon: "icloud"),
        IconColorSlot(id: "settings.history", group: "设置",
                      title: "播放历史", icon: "clock.arrow.circlepath"),
        IconColorSlot(id: "settings.downloads", group: "设置",
                      title: "我的下载", icon: "arrow.down.circle"),
        IconColorSlot(id: "settings.cache", group: "设置",
                      title: "缓存", icon: "internaldrive"),
        IconColorSlot(id: "settings.kids", group: "设置",
                      title: "儿童模式", icon: "lock.shield"),
        IconColorSlot(id: "settings.assistant", group: "设置",
                      title: "助手", icon: "sparkles"),
        IconColorSlot(id: "settings.voice", group: "设置",
                      title: "语音与唤醒", icon: "waveform"),
        IconColorSlot(id: "settings.update", group: "设置",
                      title: "更新", icon: "arrow.triangle.2.circlepath"),
        IconColorSlot(id: "settings.pro", group: "设置",
                      title: "积分与 Pro", icon: "crown"),
        IconColorSlot(id: "settings.about", group: "设置",
                      title: "关于 Muse One", icon: "info.circle"),
        // 电视导航
        IconColorSlot(id: "tv.home", group: "电视导航",
                      title: "首页", icon: "house.fill"),
        IconColorSlot(id: "tv.movie", group: "电视导航",
                      title: "电影", icon: "film.fill"),
        IconColorSlot(id: "tv.series", group: "电视导航",
                      title: "电视剧", icon: "tv.fill"),
        IconColorSlot(id: "tv.anime", group: "电视导航",
                      title: "动漫", icon: "wand.and.stars"),
        IconColorSlot(id: "tv.variety", group: "电视导航",
                      title: "综艺", icon: "theatermasks.fill"),
        IconColorSlot(id: "tv.favorites", group: "电视导航",
                      title: "收藏", icon: "heart.fill"),
        IconColorSlot(id: "tv.history", group: "电视导航",
                      title: "历史", icon: "clock.arrow.circlepath"),
        IconColorSlot(id: "tv.live", group: "电视导航",
                      title: "直播",
                      icon: "antenna.radiowaves.left.and.right"),
        IconColorSlot(id: "tv.sources", group: "电视导航",
                      title: "点播源", icon: "square.stack.3d.up.fill"),
        IconColorSlot(id: "tv.settings", group: "电视导航",
                      title: "设置", icon: "gearshape.fill"),
        IconColorSlot(id: "tv.search", group: "电视导航",
                      title: "搜索", icon: "magnifyingglass"),
    ]

    /// 解析 "slot=value,slot=value"；坏片段跳过。
    static func parseIconOverrides(_ raw: String) -> [String: String] {
        var result: [String: String] = [:]
        for pair in raw.split(separator: ",") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let slot = parts[0].trimmingCharacters(in: .whitespaces)
            let value = parts[1].trimmingCharacters(in: .whitespaces)
            if !slot.isEmpty && !value.isEmpty {
                result[slot] = value
            }
        }
        return result
    }

    /// 按槽位 id 排序序列化，存取稳定。
    static func serializeIconOverrides(
        _ overrides: [String: String]) -> String {
        overrides.keys.sorted()
            .map { "\($0)=\(overrides[$0] ?? "")" }
            .joined(separator: ",")
    }

    /// 某个图标槽位的颜色；没单独选返回 nil（跟随主题）。
    /// value 可以是预设 id（whale/amber/…）、mono 无色、
    /// 或 #RRGGBB 自定义。
    static func iconColor(slot: String, overridesRaw: String,
                          isLight: Bool) -> Color? {
        guard let value = parseIconOverrides(overridesRaw)[slot]
        else { return nil }
        return iconColor(value: value, isLight: isLight)
    }

    static func iconColor(value: String, isLight: Bool) -> Color? {
        if value == "mono" {
            return isLight ? Color(white: 0.12) : Color(white: 0.94)
        }
        if value.hasPrefix("#") {
            return accentColor(choice: "custom", customHex: value,
                               isLight: isLight)
        }
        return accentColor(choice: value, customHex: "#0A84FF",
                           isLight: isLight)
    }

    /// 当前存档里某槽位的颜色（渲染处直接读）。
    static func storedIconColor(slot: String, isLight: Bool) -> Color? {
        iconColor(slot: slot,
                  overridesRaw: UserDefaults.standard.string(
                      forKey: iconColorsKey) ?? "",
                  isLight: isLight)
    }

    /// 设置清单默认配色：23 项各有自己的颜色，不用先去选
    /// 图标配色才有颜色。用户逐个改色或选整套配色后，
    /// 以存档里的选择为准（包括黑白灰）。
    static let defaultSettingsIconValues: [String: String] = [
        "settings.subscription": "#0A84FF",
        "settings.live": "#FF2D55",
        "settings.plugin": "#AF52DE",
        "settings.speed": "#FF9500",
        "settings.drive": "#30B0C7",
        "settings.library": "#5E5CE6",
        "settings.local": "#B25000",
        "settings.discover": "#248A3D",
        "settings.appearance": "#FF6482",
        "settings.bottombar": "#0E7C86",
        "settings.playback": "#D70015",
        "settings.subtitle": "#7D7AFF",
        "settings.companion": "#E85D75",
        "settings.icloud": "#2E9BE6",
        "settings.history": "#8E6E00",
        "settings.downloads": "#1B7A6E",
        "settings.cache": "#64748B",
        "settings.kids": "#D97706",
        "settings.assistant": "#BF5AF2",
        "settings.voice": "#00A6A6",
        "settings.update": "#2E9E5B",
        "settings.pro": "#C2410C",
        "settings.about": "#3A7BD5",
    ]

    static func defaultIconColor(slot: String,
                                 isLight: Bool) -> Color? {
        guard let value = defaultSettingsIconValues[slot]
        else { return nil }
        return iconColor(value: value, isLight: isLight)
    }

    /// 设置行实际颜色：先用用户选择，没有选择时用该项
    /// 自己的默认颜色。
    static func resolvedSettingsIconColor(
        slot: String, overridesRaw: String,
        isLight: Bool) -> Color? {
        iconColor(slot: slot, overridesRaw: overridesRaw,
                  isLight: isLight)
            ?? defaultIconColor(slot: slot, isLight: isLight)
    }

    static func iconValueName(_ value: String?,
                              slot: String? = nil) -> String {
        guard let value else {
            return slot.flatMap {
                defaultSettingsIconValues[$0]
            } == nil ? "跟随主题" : "默认彩色"
        }
        if value.hasPrefix("#") { return "自定义" }
        return accentName(value)
    }
}

/// 一款现成图标配色：点一下整套图标一起换色，
/// 不用逐个调；之后想改某一个，仍可去逐个微调。
struct IconColorScheme: Identifiable, Equatable {
    let id: String
    let name: String
    let desc: String
    /// 按槽位顺序轮换的色值（#RRGGBB 或 mono）；
    /// 空 = 跟随主题（默认，就是现在这套）。
    let palette: [String]
}

extension AppearanceCustom {
    static let defaultIconColorScheme = "follow"

    static let iconColorSchemes: [IconColorScheme] = [
        IconColorScheme(id: "follow", name: "跟随主题",
                        desc: "设置默认彩色", palette: []),
        IconColorScheme(id: "system", name: "系统彩色",
                        desc: "苹果式多彩",
                        palette: ["#0A84FF", "#FF9500", "#FF2D55",
                                  "#248A3D", "#AF52DE", "#B25000",
                                  "#30B0C7", "#FF6482", "#5E5CE6",
                                  "#0E9594", "#D70015"]),
        IconColorScheme(id: "whale", name: "深海鲸鱼",
                        desc: "蓝青渐变",
                        palette: ["#0A4D8C", "#0A84FF", "#30B0C7",
                                  "#1B6AC9", "#00A6A6", "#3A7BD5",
                                  "#5E5CE6", "#0077B6", "#48CAE4",
                                  "#023E8A"]),
        IconColorScheme(id: "sunset", name: "暖阳晚霞",
                        desc: "橙红粉金",
                        palette: ["#FF9500", "#FF6B35", "#FF2D55",
                                  "#B25000", "#FF6482", "#E85D75",
                                  "#D97706", "#F43F5E", "#EA580C",
                                  "#C2410C"]),
        IconColorScheme(id: "forest", name: "森系青绿",
                        desc: "绿意清新",
                        palette: ["#248A3D", "#0E9594", "#66A80F",
                                  "#2A9D8F", "#40916C", "#30B0C7",
                                  "#588157", "#1B7A6E", "#74A12E",
                                  "#0F766E"]),
        IconColorScheme(id: "neon", name: "紫夜霓虹",
                        desc: "紫蓝亮色",
                        palette: ["#BF5AF2", "#0A84FF", "#FF375F",
                                  "#5E5CE6", "#30D158", "#64D2FF",
                                  "#AF52DE", "#FF6482", "#7D7AFF",
                                  "#00C7BE"]),
        IconColorScheme(id: "mono", name: "黑白灰",
                        desc: "极简无色", palette: ["mono"]),
    ]

    static func iconColorSchemeName(_ id: String) -> String {
        iconColorSchemes.first { $0.id == id }?.name ?? "跟随主题"
    }

    /// 某款配色展开成全部槽位的覆盖表；跟随主题为空表。
    static func iconOverrides(
        forScheme id: String) -> [String: String] {
        guard let scheme = iconColorSchemes.first(
            where: { $0.id == id }),
              !scheme.palette.isEmpty else { return [:] }
        var result: [String: String] = [:]
        for (index, slot) in iconSlots.enumerated() {
            result[slot.id] =
                scheme.palette[index % scheme.palette.count]
        }
        return result
    }

    /// 当前覆盖表正好等于哪款配色；逐个改过就返回 nil
    /// （显示为自定义），空表是跟随主题。
    static func matchingIconColorScheme(
        overridesRaw: String) -> String? {
        let current = parseIconOverrides(overridesRaw)
        if current.isEmpty { return defaultIconColorScheme }
        return iconColorSchemes.first {
            !$0.palette.isEmpty
                && iconOverrides(forScheme: $0.id) == current
        }?.id
    }

    /// 配色预览色（设置里画色点用）；跟随主题返回空。
    static func iconColorSchemePreview(
        _ id: String, isLight: Bool) -> [Color] {
        guard let scheme = iconColorSchemes.first(
            where: { $0.id == id }) else { return [] }
        if scheme.id == defaultIconColorScheme {
            return iconSlots.filter { $0.group == "设置" }
                .prefix(5).compactMap {
                    defaultIconColor(slot: $0.id,
                                     isLight: isLight)
                }
        }
        return scheme.palette.prefix(5).compactMap {
            iconColor(value: $0, isLight: isLight)
        }
    }
}


// MARK: - 图标样式（几款可选，默认原生）
//
// classic 原生线条（默认，就是现在这套）/ filled 实心 /
// droplet 水滴玻璃 / badge 徽章方块 / neon 霓虹光晕 /
// minimal 极简细线。样式只改主要图标的画法（底栏、设置
// 清单、电视导航），颜色仍跟随主题色与逐个选色。

extension AppearanceCustom {
    static let iconStyleKey = "iconStyle"
    static let defaultIconStyle = "classic"

    static let iconStyleChoices: [(id: String, name: String,
                                   desc: String)] = [
        ("classic", "原生线条", "苹果原生风"),
        ("filled", "实心饱满", "填满更醒目"),
        ("droplet", "水滴玻璃", "玻璃水滴托"),
        ("badge", "徽章方块", "彩底白图标"),
        ("neon", "霓虹光晕", "发光描边"),
        ("minimal", "极简细线", "细线更轻"),
    ]

    static func iconStyleName(_ id: String) -> String {
        iconStyleChoices.first { $0.id == id }?.name ?? "原生线条"
    }

    /// 实心版符号名（只收确定存在的，拿不准的保持原样，
    /// 免得符号不存在变空白）。
    private static let filledSymbols: [String: String] = [
        "play.rectangle": "play.rectangle.fill",
        "tv": "tv.fill",
        "safari": "safari.fill",
        "heart": "heart.fill",
        "externaldrive": "externaldrive.fill",
        "folder": "folder.fill",
        "gearshape": "gearshape.fill",
        "paintbrush": "paintpalette.fill",
        "internaldrive": "internaldrive.fill",
        "crown": "crown.fill",
        "info.circle": "info.circle.fill",
        "house": "house.fill",
        "film": "film.fill",
        "theatermasks": "theatermasks.fill",
        "magnifyingglass": "magnifyingglass.circle.fill",
    ]

    /// 某样式下实际用的符号名；未知样式回退原生。
    static func symbolName(base: String, style: String) -> String {
        switch style {
        case "filled", "badge":
            return filledSymbols[base] ?? base
        default:
            return base
        }
    }
}

/// 按当前图标样式画一个主要图标。style 传值时画指定样式
/// （设置里预览用），不传跟随用户选择。
struct StyledIcon: View {
    let base: String
    var color: Color = .primary
    var size: CGFloat = 20
    var style: String? = nil
    /// 徽章样式下图标反色（电视焦点黑图标压亮底时用）。
    var inverted: Bool = false
    @AppStorage(AppearanceCustom.iconStyleKey)
    private var storedStyle = AppearanceCustom.defaultIconStyle

    private var effectiveStyle: String { style ?? storedStyle }

    var body: some View {
        let name = AppearanceCustom.symbolName(
            base: base, style: effectiveStyle)
        switch effectiveStyle {
        case "filled":
            Image(systemName: name)
                .font(.system(size: size, weight: .bold))
                .foregroundStyle(color)
        case "minimal":
            Image(systemName: name)
                .font(.system(size: size * 0.94, weight: .light))
                .foregroundStyle(color.opacity(0.88))
        case "neon":
            Image(systemName: name)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(color)
                .shadow(color: color.opacity(0.85), radius: 5)
                .shadow(color: color.opacity(0.45), radius: 11)
        case "droplet":
            ZStack {
                Circle()
                    .fill(color.opacity(Theme.isLight ? 0.10 : 0.20))
                    .overlay(Circle().strokeBorder(
                        LinearGradient(
                            colors: [.white.opacity(0.75),
                                     color.opacity(0.25),
                                     .white.opacity(0.15)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing),
                        lineWidth: 1))
                    .overlay(alignment: .topLeading) {
                        Ellipse()
                            .fill(.white.opacity(0.55))
                            .frame(width: size * 0.42,
                                   height: size * 0.20)
                            .blur(radius: 2)
                            .offset(x: size * 0.16, y: size * 0.10)
                    }
                Image(systemName: name)
                    .font(.system(size: size * 0.60,
                                  weight: .semibold))
                    .foregroundStyle(color)
            }
            .frame(width: size * 1.28, height: size * 1.28)
        case "badge":
            ZStack {
                RoundedRectangle(cornerRadius: size * 0.34,
                                 style: .continuous)
                    .fill(LinearGradient(
                        colors: [color, color.opacity(0.72)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing))
                    .shadow(color: color.opacity(0.35),
                            radius: 4, y: 2)
                Image(systemName: name)
                    .font(.system(size: size * 0.58, weight: .bold))
                    .foregroundStyle(badgeIconColor)
            }
            .frame(width: size * 1.24, height: size * 1.24)
        default: // classic 原生线条（默认）
            Image(systemName: name)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(color)
        }
    }

    private var badgeIconColor: Color {
        // 浅色底（黑/彩色徽章）配白图标；深色下徽章多为
        // 白/提亮色，配黑图标才看得清。焦点反色时对调。
        let dark = !Theme.isLight
        return (dark != inverted) ? .black : .white
    }
}

/// 现成图标配色选择：点一款整套换色，不用逐个调；
/// 逐个微调仍保留，改过一款里的某个就变成自定义。
struct IconColorSchemePicker: View {
    @Binding var overridesRaw: String
    var onPick: (() -> Void)? = nil
    var showsTitle = true

    var body: some View {
    VStack(alignment: .leading, spacing: 8) {
        if showsTitle {
            Text("图标配色")
                .font(.headline)
                .padding(.horizontal, 4)
        }
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(AppearanceCustom.iconColorSchemes) {
                    scheme in
                    let selected = AppearanceCustom
                        .matchingIconColorScheme(
                            overridesRaw: overridesRaw)
                        == scheme.id
                    Button {
                        overridesRaw = AppearanceCustom
                            .serializeIconOverrides(
                                AppearanceCustom.iconOverrides(
                                    forScheme: scheme.id))
                        onPick?()
                    } label: {
                        VStack(spacing: 7) {
                            HStack(spacing: 5) {
                                let preview = AppearanceCustom
                                    .iconColorSchemePreview(
                                        scheme.id,
                                        isLight: Theme.isLight)
                                if preview.isEmpty {
                                    Image(systemName: "paintbrush")
                                        .foregroundStyle(.secondary)
                                } else {
                                    ForEach(Array(preview
                                        .enumerated()),
                                        id: \.offset) { _, color in
                                        Circle().fill(color)
                                            .frame(width: 14,
                                                   height: 14)
                                    }
                                }
                            }
                            .frame(height: 18)
                            Text(scheme.name)
                                .font(.subheadline.weight(
                                    selected ? .bold : .regular))
                                .foregroundStyle(.primary)
                            Text(scheme.desc)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .frame(width: 104)
                        .padding(.vertical, 11)
                        .background(
                            Color.primary.opacity(
                                selected ? 0.09 : 0.035),
                            in: RoundedRectangle(
                                cornerRadius: 16,
                                style: .continuous))
                        .overlay(RoundedRectangle(
                            cornerRadius: 16,
                            style: .continuous)
                            .strokeBorder(
                                selected ? Theme.amber : .clear,
                                lineWidth: 2))
                        .contentShape(RoundedRectangle(
                            cornerRadius: 16,
                            style: .continuous))
                    }
                    .buttonStyle(.droplet)
                    .accessibilityLabel(
                        "图标配色 \(scheme.name)")
                }
            }
            .padding(.vertical, 3)
            .padding(.horizontal, 2)
        }
    }
}
}

/// 图标颜色逐个设置页：按组列出每个图标，点开选色，
/// 选「跟随主题」恢复默认。改完即时生效。
struct IconColorSettingsView: View {
    @AppStorage(AppearanceCustom.iconColorsKey)
    private var overridesRaw = ""
    @State private var expandedSlot: String?

    private var overrides: [String: String] {
        AppearanceCustom.parseIconOverrides(overridesRaw)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                IconColorSchemePicker(
                    overridesRaw: $overridesRaw) {
                    expandedSlot = nil
                }
                ForEach(["底部栏", "设置", "电视导航"], id: \.self) {
                    group in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(group)
                            .font(.headline)
                            .padding(.horizontal, 4)
                        VStack(spacing: 0) {
                            ForEach(AppearanceCustom.iconSlots
                                .filter { $0.group == group }) { slot in
                                slotRow(slot)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 6)
                        .glassCard()
                    }
                }
                if !overrides.isEmpty {
                    Button("全部恢复跟随主题") {
                        overridesRaw = ""
                        expandedSlot = nil
                    }
                    .foregroundStyle(Theme.amber)
                    .padding(.horizontal, 4)
                }
            }
            .padding(16)
        }
        .cinemaBackground()
        .navigationTitle("图标颜色")
    }

    private func slotRow(_ slot: IconColorSlot) -> some View {
        VStack(spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    expandedSlot = expandedSlot == slot.id
                        ? nil : slot.id
                }
            } label: {
                HStack(spacing: 14) {
                    StyledIcon(
                        base: slot.icon,
                        color: AppearanceCustom
                            .resolvedSettingsIconColor(
                                slot: slot.id,
                                overridesRaw: overridesRaw,
                                isLight: Theme.isLight)
                            ?? Theme.amber,
                        size: 20)
                        .frame(width: 34)
                    Text(slot.title)
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(
                            Color.primary.opacity(0.68))
                    Spacer()
                    Text(AppearanceCustom.iconValueName(
                        overrides[slot.id], slot: slot.id))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Image(systemName: expandedSlot == slot.id
                          ? "chevron.down" : "chevron.right")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(
                            Color.primary.opacity(0.38))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 13)
                .contentShape(Rectangle())
            }
            .buttonStyle(.droplet)
            if expandedSlot == slot.id {
                slotColorPicker(slot)
                    .padding(.bottom, 14)
            }
            Divider().opacity(0.3)
        }
    }

    private func slotColorPicker(_ slot: IconColorSlot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    swatch(title: "跟随主题", color: nil,
                           selected: overrides[slot.id] == nil) {
                        setValue(nil, for: slot)
                    }
                    ForEach(AppearanceCustom.accentChoices
                        .filter { $0.id != "custom" }) { choice in
                        swatch(title: choice.name,
                               color: choice.rgb?.color
                                   ?? Color(white: 0.94),
                               selected: overrides[slot.id] == choice.id) {
                            setValue(choice.id, for: slot)
                        }
                    }
                }
                .padding(.vertical, 4)
                .padding(.horizontal, 2)
            }
            #if !os(tvOS)
            ColorPicker("自选颜色",
                        selection: Binding(
                            get: {
                                if let value = overrides[slot.id],
                                   value.hasPrefix("#"),
                                   let rgb = ThemeRGB.parse(hex: value) {
                                    return rgb.color
                                }
                                return Theme.amber
                            },
                            set: { newColor in
                                setValue(Self.hexString(of: newColor),
                                         for: slot)
                            }),
                        supportsOpacity: false)
            #endif
        }
    }

    private func swatch(title: String, color: Color?, selected: Bool,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                ZStack {
                    Circle()
                        .fill(color ?? Color(white: 0.94))
                        .frame(width: 38, height: 38)
                        .overlay(Circle().strokeBorder(
                            Color.primary.opacity(0.15)))
                    if color == nil {
                        Image(systemName: "paintbrush")
                            .font(.subheadline)
                            .foregroundStyle(Color(white: 0.35))
                    }
                    if selected {
                        Image(systemName: "checkmark")
                            .font(.subheadline.bold())
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.45),
                                    radius: 2)
                    }
                }
                .overlay(Circle().strokeBorder(
                    selected ? Theme.amber : .clear, lineWidth: 2.5)
                    .frame(width: 46, height: 46))
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(selected ? .primary : .secondary)
            }
            .frame(width: 56)
        }
        .buttonStyle(.droplet)
        .accessibilityLabel(title)
    }

    private func setValue(_ value: String?, for slot: IconColorSlot) {
        var next = overrides
        if let value {
            next[slot.id] = value
        } else {
            next.removeValue(forKey: slot.id)
        }
        overridesRaw = AppearanceCustom.serializeIconOverrides(next)
    }

    private static func hexString(of color: Color) -> String {
        #if canImport(UIKit)
        var red: CGFloat = 0, green: CGFloat = 0
        var blue: CGFloat = 0, alpha: CGFloat = 0
        UIColor(color).getRed(&red, green: &green,
                              blue: &blue, alpha: &alpha)
        return ThemeRGB(red: Double(red), green: Double(green),
                        blue: Double(blue)).hexString
        #elseif canImport(AppKit)
        let converted = NSColor(color)
            .usingColorSpace(.sRGB) ?? .black
        return ThemeRGB(red: Double(converted.redComponent),
                        green: Double(converted.greenComponent),
                        blue: Double(converted.blueComponent)).hexString
        #else
        return "#0A84FF"
        #endif
    }
}
