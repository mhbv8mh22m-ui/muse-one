import SwiftUI

// MARK: - 共用大图层（重写：发现 / 现在播放 / 详情同一套）
//
// 以前三处各写一份：发现模糊垫底+靠右渐隐、现在播放
// 硬铺满、详情硬铺满，效果各不一样、改一处漏两处。
// 现在只留这一份：
// - fill：有横版剧照或竖屏，整幅铺满、偏上裁切保脸；
// - posterRight：横屏只有竖海报，整张靠右原比例，
//   左缘渐隐进同图模糊底（没预告时的打底）。
//   预告播起来整幅铺满大图区域盖住海报
//   （2026-12-25 用户定版「把这个区域铺满」）。
//   海报本身不放大、不硬铺满裁字裁脸。

enum CineHeroLayout {
    /// 竖海报原比例（2:3）靠右占的宽度，只作
    /// 预告区域的几何估算，海报本身 scaledToFit。
    static func posterWidth(width: CGFloat,
                            height: CGFloat) -> CGFloat {
        min(width * 0.46, height * 2 / 3)
    }

    /// 预告区域宽度：整幅铺满，就是大图全宽。
    /// 以前只占左侧约七成、右边留海报，用户看完
    /// 效果图定版铺满（2026-12-25）。
    static func trailerRegionWidth(width: CGFloat,
                                   height: CGFloat) -> CGFloat {
        width
    }
}

enum CineHeroImageMode {
    case fill
    case posterRight
}

struct CineHeroImage: View {
    let image: Image
    let width: CGFloat
    let height: CGFloat
    var mode: CineHeroImageMode = .fill
    /// fill 模式偏上裁切量（保脸），0 为居中。
    var focalOffset: CGFloat = 0

    var body: some View {
        switch mode {
        case .fill:
            Color.clear
                .frame(width: width, height: height)
                .overlay {
                    image.resizable().scaledToFill()
                        .frame(width: width, height: height,
                               alignment: .top)
                        .offset(y: focalOffset)
                }
                .clipped()
        case .posterRight:
            ZStack(alignment: .trailing) {
                image.resizable().scaledToFill()
                    .frame(width: width, height: height)
                    .blur(radius: 36)
                    .saturation(1.12)
                    .overlay(Color.black.opacity(0.42))
                    .drawingGroup()
                // 左侧压暗收住：预告没播时片名区安静，
                // 向右渐渐放开接到海报本身，不再是硬缝。
                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(0.55),
                              location: 0),
                        .init(color: .black.opacity(0.18),
                              location: 0.55),
                        .init(color: .clear, location: 0.85),
                    ],
                    startPoint: .leading,
                    endPoint: .trailing)
                image.resizable().scaledToFit()
                    .frame(height: height)
                    // 海报左缘渐隐进模糊底，融成一整幅。
                    .mask {
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0),
                                .init(color: .black, location: 0.22),
                                .init(color: .black, location: 1),
                            ],
                            startPoint: .leading,
                            endPoint: .trailing)
                    }
                    .shadow(color: .black.opacity(0.35),
                            radius: 18, x: -8)
            }
            .frame(width: width, height: height)
            .clipped()
        }
    }
}

extension View {
    /// 条件搜索框：普通搜索页挂系统搜索框，推入的
    /// 详情页不挂——详情模式出现搜索胶囊就是双顶栏
    /// 的来源之一。条件由页面身份决定、存活期不变，
    /// 不会中途切换重建视图。
    @ViewBuilder
    func museSearchable(enabled: Bool,
                        text: Binding<String>,
                        prompt: String) -> some View {
        if enabled {
            searchable(text: text, prompt: prompt)
        } else {
            self
        }
    }
}
