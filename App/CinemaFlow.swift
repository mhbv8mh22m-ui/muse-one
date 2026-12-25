import SwiftUI

// MARK: - 影院翻页效果（参考视频结构，原创实现）
//
// 学的是效果感觉，不抄对方品牌/标志/素材：
// 1. 大图手指横滑翻页：画面视差慢移、片名信息反向
//    滑入淡入、整页氛围色跟着当前海报换。
// 2. 大图下面：备受欢迎宽卡横排、分类浏览卡、
//    高分榜双卡（小图 + 名次列表）。
// 3. 继续观看 3D 海报翻页：中间一张正对放大，
//    两边向内倾斜，背景色随中间海报走。

/// 翻页过渡参数（纯逻辑，单测锁住方向和幅度）：
/// phase 是 scrollTransition 的相位，-1...1，
/// 0 = 正停在这一页。
enum CinemaPagingPolicy {
    /// 大图视差只留一点：主效果是下一张从中间
    /// 扩展，横移太多会抢了扩展的感觉。
    static func imageParallax(phase: Double) -> CGFloat {
        CGFloat(phase) * 16
    }
    /// 片名信息反向滑：比画面快，先一步落位。
    static func infoSlide(phase: Double) -> CGFloat {
        CGFloat(phase) * -56
    }
    static func infoOpacity(phase: Double) -> Double {
        max(0, 1 - abs(phase) * 1.15)
    }
    /// 翻页时下一张从海报中间位置开始扩展（真机
    /// 要求，看着舒服）：还没停稳时整页以中心为
    /// 锚点缩小成一张圆角卡，越接近停稳越展开
    /// 到整幅；停稳时是 1、无圆角。
    static func pageScale(phase: Double) -> CGFloat {
        let progress = 1 - min(1, abs(phase))
        // 缓出：前段展开快、落位前收住，不生硬。
        let eased = 1 - pow(1 - progress, 2)
        return 0.82 + 0.18 * CGFloat(eased)
    }
    static func pageOpacity(phase: Double) -> Double {
        0.72 + 0.28 * (1 - min(1, abs(phase)))
    }
    /// 扩展中的圆角：中间小卡时圆角明显，
    /// 展开到整幅时归零接满屏。
    static func pageCornerRadius(phase: Double) -> CGFloat {
        CGFloat(min(1, abs(phase))) * 24
    }
    /// 3D 海报翻页：两边向中间倾，中间正对。
    static func coverRotation(phase: Double) -> Double {
        phase * -38
    }
    static func coverScale(phase: Double) -> CGFloat {
        1 - CGFloat(abs(phase)) * 0.16
    }
    static func coverOpacity(phase: Double) -> Double {
        1 - abs(phase) * 0.35
    }
}

/// 发现页纵向视差覆盖（参考视频，真机要求）：
/// 海报墙向上拉时大海报钉在顶部只以约三分之一
/// 速度慢移，下面的海报排像一张纸盖上来；
/// 上拉大图微微放大、逐渐变暗，下拉（过滚）
/// 大图缩下一点，松手跟手指一起回来。
/// 全部用 tanh 软曲线跟手映射：前段跟得紧、
/// 后段自动收住，没有到点突然停的生硬感。
/// scroll = 纵向滚动距离，上拉为正、下拉过滚为负。
enum DiscoverParallaxPolicy {
    /// 上拉进度 0...1，软饱和：拉得越远增量越小。
    static func progress(scroll: CGFloat,
                         heroHeight: CGFloat) -> Double {
        guard scroll > 0, heroHeight > 0 else { return 0 }
        return tanh(Double(scroll) / Double(heroHeight * 0.55))
    }

    /// 大图补偿位移：上拉时抵消约三分之二滚动，
    /// 大图净移动只有海报排的约三分之一（钉住感）；
    /// 下拉过滚只抵消三成，大图跟着下来但慢半拍。
    static func heroOffset(scroll: CGFloat) -> CGFloat {
        scroll >= 0 ? scroll * 0.66 : scroll * 0.30
    }

    /// 上拉放大（最多约 +8.5%）、下拉缩下
    /// （最多约 -6%），都走软曲线不生硬。
    static func imageScale(scroll: CGFloat,
                           heroHeight: CGFloat) -> CGFloat {
        if scroll >= 0 {
            return 1 + 0.085 * CGFloat(progress(
                scroll: scroll, heroHeight: heroHeight))
        }
        return 1 - 0.06 * CGFloat(tanh(Double(-scroll) / 180))
    }

    /// 上拉时大图变暗淡出，让盖上来的海报排
    /// 成为前景；下拉不压暗。
    static func dimOpacity(scroll: CGFloat,
                           heroHeight: CGFloat) -> Double {
        0.5 * progress(scroll: scroll, heroHeight: heroHeight)
    }

    /// 片名信息先一步淡出上漂，不等被海报排
    /// 盖住才消失；平滑步进，无硬切。
    static func infoOpacity(scroll: CGFloat) -> Double {
        guard scroll > 0 else { return 1 }
        let t = min(1, Double(scroll) / 260)
        let smooth = t * t * (3 - 2 * t)
        return 1 - smooth
    }

    static func infoOffset(scroll: CGFloat) -> CGFloat {
        guard scroll > 0 else { return 0 }
        return -min(46, scroll * 0.18)
    }
}

/// 底部海报浮层（真机要求）：小海报那一排不再
/// 贴在一块实底面板上，而是透明地浮在大海报
/// 下沿上面——静止时就压住大图底部一截，上下
/// 拖动时整排跟手指走、大图在底下慢移变暗，
/// 卡片阴影随拖动变大变深、微微放大抬起，
/// 感觉是浮在上面的；延伸背景那块底拖动时
/// 淡下去，不再像一张纸盖住大图。
/// scroll 同视差：上拉为正、下拉过滚为负。
