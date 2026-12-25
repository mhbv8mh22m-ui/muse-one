import SwiftUI

// MARK: - 共用大图层（重写：发现 / 现在播放 / 详情同一套）
//
// 以前三处各写一份：发现模糊垫底+靠右渐隐、现在播放
// 硬铺满、详情硬铺满，效果各不一样、改一处漏两处。
// 现在只留这一份：
// - fill：有横版剧照或竖屏，整幅铺满、偏上裁切保脸；
// - posterRight：横屏只有竖海报，整张靠右原比例，
//   左缘渐隐进同图模糊底，左边留给片名信息，
//   不硬铺满裁字裁脸，也没有左右拼图的硬缝。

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
                // 左侧压暗收住：片名区安静，向右渐渐
                // 放开接到海报本身，不再是硬缝。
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
