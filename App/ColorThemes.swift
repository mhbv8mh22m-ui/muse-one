import SwiftUI

// MARK: - 配色主题（整套一键换）
//
// 参考用户给的配色主题页结构、原创配色：每款是一整套
// （高亮/主题色 + 页面背景色 + 图标配色 + 界面风格 +
// 氛围/玻璃强度），点一下全换，不用逐项调。深色、浅色
// 都适配（背景色浅色冲淡、深色压暗，见 AppearanceCustom），
// 外观模式（浅/深/跟随系统）不被主题改动，用户自己选。
// 「经典」就是原本的样子（白底无色黑白灰），默认不变。
// 不另存主题键：选中款由现有设置值反推，之后逐项微调
// 过就显示「自定」；现有键都已在 iCloud 同步名单里。

struct ColorThemePreset: Identifiable, Equatable {
    let id: String
    let name: String
    /// 主题色 #RRGGBB；nil = 经典无色。
    let accentHex: String?
    /// 背景色 #RRGGBB；nil = 默认白底/黑底。
    let backgroundHex: String?
    /// 图标色轮换表；空 = 跟随主题（经典）。
    let iconPalette: [String]
    let style: String
    let ambient: Double
    let glass: Double
}

enum ColorThemes {
    static let classicID = "classic"
    static let customID = "custom"

    static let presets: [ColorThemePreset] = [
        ColorThemePreset(
            id: classicID, name: "经典",
            accentHex: nil, backgroundHex: nil, iconPalette: [],
            style: "glass", ambient: 0.5, glass: 0.5),
        ColorThemePreset(
            id: "whale", name: "深海鲸鱼",
            accentHex: "#0A5FA8", backgroundHex: "#0B4F7C",
            iconPalette: ["#0A4D8C", "#0A84FF", "#30B0C7",
                          "#00A6A6", "#5E5CE6", "#48CAE4"],
            style: "glass", ambient: 0.6, glass: 0.5),
        ColorThemePreset(
            id: "watermelon", name: "西瓜",
            accentHex: "#D92B45", backgroundHex: "#35A06F",
            iconPalette: ["#E63B52", "#248A3D", "#FF6482",
                          "#66A80F", "#F43F5E", "#2A9D8F"],
            style: "glass", ambient: 0.55, glass: 0.5),
        ColorThemePreset(
            id: "tropical", name: "热带",
            accentHex: "#D81B60", backgroundHex: "#0E9594",
            iconPalette: ["#FF2D55", "#0E9594", "#FF9500",
                          "#30D158", "#FF6482", "#00C7BE"],
            style: "glass", ambient: 0.6, glass: 0.45),
        ColorThemePreset(
            id: "sunset", name: "晚霞",
            accentHex: "#D94F30", backgroundHex: "#7B4B9E",
            iconPalette: ["#FF9500", "#FF6B35", "#BF5AF2",
                          "#FF2D55", "#E85D75", "#AF52DE"],
            style: "cinema", ambient: 0.7, glass: 0.5),
        ColorThemePreset(
            id: "mintlemon", name: "薄荷柠檬",
            accentHex: "#0B7A6E", backgroundHex: "#C9B93A",
            iconPalette: ["#0E9594", "#B58900", "#248A3D",
                          "#30B0C7", "#74A12E", "#0F766E"],
            style: "glass", ambient: 0.5, glass: 0.45),
        ColorThemePreset(
            id: "peach", name: "蜜桃苏打",
            accentHex: "#D94F6A", backgroundHex: "#F2A65A",
            iconPalette: ["#FF6482", "#30B0C7", "#FF9500",
                          "#E85D75", "#5E5CE6", "#F2A65A"],
            style: "glass", ambient: 0.55, glass: 0.4),
        ColorThemePreset(
            id: "neon", name: "霓虹之夜",
            accentHex: "#A64DE0", backgroundHex: "#2B2A6B",
            iconPalette: ["#BF5AF2", "#0A84FF", "#FF375F",
                          "#30D158", "#64D2FF", "#FFD60A"],
            style: "tech", ambient: 0.8, glass: 0.55),
        ColorThemePreset(
            id: "aurora", name: "极光",
            accentHex: "#008F8F", backgroundHex: "#14406B",
            iconPalette: ["#00A6A6", "#30D158", "#5E5CE6",
                          "#FF6482", "#64D2FF", "#BF5AF2"],
            style: "cinema", ambient: 0.75, glass: 0.5),
        ColorThemePreset(
            id: "christmas", name: "圣诞",
            accentHex: "#B0232A", backgroundHex: "#1E6B45",
            iconPalette: ["#D70015", "#248A3D", "#B58900",
                          "#E63B52", "#0E9594", "#FF9500"],
            style: "glass", ambient: 0.6, glass: 0.5),
        ColorThemePreset(
            id: "newyear", name: "新年",
            accentHex: "#9A6B00", backgroundHex: "#3B2A6B",
            iconPalette: ["#B58900", "#BF5AF2", "#FF6482",
                          "#0A84FF", "#FF9500", "#5E5CE6"],
            style: "cinema", ambient: 0.65, glass: 0.5),
        ColorThemePreset(
            id: "spring", name: "春节",
            accentHex: "#B0232A", backgroundHex: "#9E3B26",
            iconPalette: ["#D70015", "#B58900", "#FF6B35",
                          "#E63B52", "#FF9500", "#C2410C"],
            style: "glass", ambient: 0.6, glass: 0.5),
        ColorThemePreset(
            id: "graphite", name: "石墨",
            accentHex: "#3F4756", backgroundHex: "#3A3F47",
            iconPalette: ["#0A84FF", "#5E5CE6", "#30B0C7",
                          "#8E8E93", "#64D2FF", "#48484A"],
            style: "minimal", ambient: 0.35, glass: 0.6),
        ColorThemePreset(
            id: "beach", name: "阳光海滩",
            accentHex: "#C96A00", backgroundHex: "#3AA6C9",
            iconPalette: ["#FF9500", "#0A84FF", "#FF6482",
                          "#30B0C7", "#FFD60A", "#00A6A6"],
            style: "glass", ambient: 0.55, glass: 0.4),
        ColorThemePreset(
            id: "lavender", name: "兰紫",
            accentHex: "#6D4BD8", backgroundHex: "#9B8CF2",
            iconPalette: ["#7B5CD6", "#BF5AF2", "#FF6482",
                          "#5E5CE6", "#30B0C7", "#AF52DE"],
            style: "glass", ambient: 0.55, glass: 0.45),
    ]

    static func preset(_ id: String) -> ColorThemePreset? {
        presets.first { $0.id == id }
    }

    /// 某款主题展开成的图标覆盖表（盖满全部槽位）；
    /// 经典为空表（跟随主题、无色）。
    static func iconOverrides(
        for preset: ColorThemePreset) -> [String: String] {
        guard !preset.iconPalette.isEmpty else { return [:] }
        var result: [String: String] = [:]
        for (index, slot) in AppearanceCustom.iconSlots.enumerated() {
            result[slot.id] =
                preset.iconPalette[index % preset.iconPalette.count]
        }
        return result
    }

    /// 当前设置正好等于哪款主题；逐项微调过返回 nil（自定）。
    static func matching(
        accentChoice: String, accentCustomHex: String,
        backgroundChoice: String, backgroundCustomHex: String,
        iconOverridesRaw: String, style: String,
        ambient: Double, glass: Double) -> String? {
        let overrides = AppearanceCustom
            .parseIconOverrides(iconOverridesRaw)
        for preset in presets {
            guard preset.style == style,
                  abs(preset.ambient - ambient) < 0.001,
                  abs(preset.glass - glass) < 0.001,
                  iconOverrides(for: preset) == overrides
            else { continue }
            if let accent = preset.accentHex {
                guard accentChoice == "custom",
                      accentCustomHex.uppercased() == accent
                else { continue }
            } else {
                guard accentChoice == "mono" else { continue }
            }
            if let background = preset.backgroundHex {
                guard backgroundChoice == "custom",
                      backgroundCustomHex.uppercased() == background
                else { continue }
            } else {
                guard backgroundChoice == "default" else { continue }
            }
            return preset.id
        }
        return nil
    }

    static func name(_ id: String?) -> String {
        guard let id else { return "自定" }
        return preset(id)?.name ?? "自定"
    }
}

// MARK: - 配色主题页

/// 网格选主题：每款深+浅双预览，点选整套生效；
/// 「自定」表示当前是自己逐项调的搭配，点它不改动。
struct ColorThemePage: View {
    @AppStorage(AppearanceCustom.accentKey)
    private var accentChoice = "mono"
    @AppStorage(AppearanceCustom.accentCustomKey)
    private var accentCustomHex = "#0A84FF"
    @AppStorage(AppearanceCustom.backgroundKey)
    private var backgroundChoice = "default"
    @AppStorage(AppearanceCustom.backgroundCustomKey)
    private var backgroundCustomHex = "#F5F0E8"
    @AppStorage(AppearanceCustom.iconColorsKey)
    private var iconColorOverrides = ""
    @AppStorage("uiStyle") private var uiStyle = "glass"
    @AppStorage(AppearanceCustom.ambientKey)
    private var ambientIntensity = AppearanceCustom.defaultAmbient
    @AppStorage("glassIntensity") private var glassIntensity = 0.5

    private var selectedID: String? {
        ColorThemes.matching(
            accentChoice: accentChoice,
            accentCustomHex: accentCustomHex,
            backgroundChoice: backgroundChoice,
            backgroundCustomHex: backgroundCustomHex,
            iconOverridesRaw: iconColorOverrides,
            style: uiStyle, ambient: ambientIntensity,
            glass: glassIntensity)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 104),
                                       spacing: 16)],
                    spacing: 22) {
                    ForEach(ColorThemes.presets) { preset in
                        themeCell(preset,
                                  selected: selectedID == preset.id) {
                            apply(preset)
                        }
                    }
                    customCell(selected: selectedID == nil)
                }
                Text("点一款整套换：高亮色、页面背景和图标一起变，深色浅色都适配；外观模式（浅色/深色/跟随系统）在上一页选。「经典」是应用原本的样子。之后逐项微调过，这里会显示「自定」。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineSpacing(3)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
            .frame(maxWidth: PadLayout.isPad ? 860 : .infinity)
            .frame(maxWidth: .infinity)
        }
        .cinemaBackground()
        .navigationTitle("配色主题")
    }

    private func apply(_ preset: ColorThemePreset) {
        if let accent = preset.accentHex {
            accentChoice = "custom"
            accentCustomHex = accent
        } else {
            accentChoice = "mono"
        }
        if let background = preset.backgroundHex {
            backgroundChoice = "custom"
            backgroundCustomHex = background
        } else {
            backgroundChoice = "default"
        }
        iconColorOverrides = AppearanceCustom.serializeIconOverrides(
            ColorThemes.iconOverrides(for: preset))
        uiStyle = preset.style
        ambientIntensity = preset.ambient
        glassIntensity = preset.glass
    }

    private func themeCell(_ preset: ColorThemePreset,
                           selected: Bool,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                HStack(spacing: -14) {
                    miniPreview(preset, isLight: false)
                    miniPreview(preset, isLight: true)
                }
                .padding(6)
                .overlay(RoundedRectangle(cornerRadius: 20,
                                          style: .continuous)
                    .strokeBorder(selected ? Color(red: 0.25,
                                                   green: 0.62,
                                                   blue: 0.95)
                                  : .clear,
                                  lineWidth: 2.5))
                Text(preset.name)
                    .font(.subheadline.weight(
                        selected ? .bold : .regular))
                    .foregroundStyle(.primary)
                checkCircle(selected: selected)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.droplet)
        .accessibilityLabel(
            "配色主题 \(preset.name)" + (selected ? "，已选中" : ""))
    }

    /// 「自定」格：预览用当前实际颜色，点按不改动
    /// （它表示现在这套是自己调的）。
    private func customCell(selected: Bool) -> some View {
        let current = ColorThemePreset(
            id: ColorThemes.customID, name: "自定",
            accentHex: accentChoice == "custom"
                ? accentCustomHex : nil,
            backgroundHex: backgroundChoice == "custom"
                ? backgroundCustomHex : nil,
            iconPalette: Array(AppearanceCustom
                .parseIconOverrides(iconColorOverrides)
                .values.sorted().prefix(6)),
            style: uiStyle, ambient: ambientIntensity,
            glass: glassIntensity)
        return themeCell(current, selected: selected) {}
    }

    private func checkCircle(selected: Bool) -> some View {
        ZStack {
            Circle()
                .strokeBorder(selected ? Color(red: 0.25,
                                               green: 0.62,
                                               blue: 0.95)
                              : Color.primary.opacity(0.35),
                              lineWidth: 1.5)
                .background(Circle().fill(
                    selected ? Color(red: 0.25, green: 0.62,
                                     blue: 0.95) : .clear))
                .frame(width: 24, height: 24)
            if selected {
                Image(systemName: "checkmark")
                    .font(.caption.bold())
                    .foregroundStyle(.white)
            }
        }
    }

    /// 一台小手机预览：侧边图标点 + 内容块 + 高亮胶囊，
    /// 深/浅各一张，和参考图一样的双预览读法。
    private func miniPreview(_ preset: ColorThemePreset,
                             isLight: Bool) -> some View {
        let background = previewBackground(preset, isLight: isLight)
        let accent = preset.accentHex
            .flatMap { ThemeRGB.parse(hex: $0) }?.color
            ?? (isLight ? Color(white: 0.15) : Color(white: 0.92))
        let dots: [Color] = preset.iconPalette.isEmpty
            ? [0.25, 0.45, 0.65, 0.85].map {
                isLight ? Color(white: $0)
                    : Color(white: 1 - $0 * 0.7)
            }
            : preset.iconPalette.prefix(4).compactMap {
                ThemeRGB.parse(hex: $0)?.color
            }
        return HStack(spacing: 5) {
            VStack(spacing: 5) {
                ForEach(Array(dots.enumerated()),
                        id: \.offset) { _, color in
                    Circle().fill(color)
                        .frame(width: 6, height: 6)
                }
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 5) {
                RoundedRectangle(cornerRadius: 5)
                    .fill(isLight ? Color.black.opacity(0.10)
                          : Color.white.opacity(0.22))
                    .frame(height: 24)
                Capsule().fill(accent)
                    .frame(width: 26, height: 9)
                Spacer(minLength: 0)
            }
        }
        .padding(7)
        .frame(width: 52, height: 66)
        .background(background,
                    in: RoundedRectangle(cornerRadius: 13,
                                         style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 13,
                                  style: .continuous)
            .strokeBorder(Color.black.opacity(0.12), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.18), radius: 3, y: 1)
    }

    private func previewBackground(_ preset: ColorThemePreset,
                                   isLight: Bool) -> Color {
        guard let hex = preset.backgroundHex,
              let rgb = ThemeRGB.parse(hex: hex) else {
            return isLight ? Color(white: 0.97)
                : Color(white: 0.08)
        }
        return isLight
            ? rgb.mixed(with: .white, amount: 0.78).color
            : rgb.mixed(with: .black, amount: 0.68).color
    }
}
