import SwiftUI

// MARK: - 共用大图层（重写：发现 / 现在播放 / 详情同一套）
//
// 以前三处各写一份：发现模糊垫底+靠右渐隐、现在播放
// 硬铺满、详情硬铺满，效果各不一样、改一处漏两处。
// 现在只留这一份：
// - fill：有横版剧照或竖屏，整幅铺满、偏上裁切保脸；
// - posterRight：横屏只有竖海报，海报放大占右七成
//   偏上裁切保脸，左缘渐隐进同图底，左边只留
//   片名区。旧版整张原比例只占三成，左边大半屏
//   是模糊空区（2026-12-25 真机圈出），已废弃。

enum CineHeroLayout {
    /// 竖海报在大图里占的宽度比例：右七成，
    /// 左边三成留片名，不再大半屏模糊。
    static func posterWidth(width: CGFloat,
                            height: CGFloat) -> CGFloat {
        min(width * 0.72, max(width * 0.58, height * 1.02))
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
                    .blur(radius: 18)
                    .saturation(1.18)
                    .overlay(Color.black.opacity(0.28))
                    .drawingGroup()
                // 左侧只压片名区：向右很快放开接到
                // 海报本身，不再大半屏压暗模糊。
                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(0.52),
                              location: 0),
                        .init(color: .black.opacity(0.16),
                              location: 0.34),
                        .init(color: .clear, location: 0.58),
                    ],
                    startPoint: .leading,
                    endPoint: .trailing)
                // 海报放大占右七成、偏上裁切保脸，
                // 左缘渐隐进同图底，融成一整幅。
                image.resizable().scaledToFill()
                    .frame(
                        width: CineHeroLayout.posterWidth(
                            width: width, height: height),
                        height: height,
                        alignment: .top)
                    .clipped()
                    .mask {
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0),
                                .init(color: .black, location: 0.16),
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
