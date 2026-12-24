import Foundation

/// 源卡片的兜底照片背景：源自己的海报没拉到（插件源、
/// 网关没填、源暂时失效）时，不再全是同一张鲸鱼水印，
/// 而是建筑 / 风景 / 美食 / 人物 / 音乐等真实照片。
/// 按源名语义选一组，再按源 key 稳定取一张：同一个源
/// 每次打开都是同一张图，不同源尽量不重样。
/// 照片打包在 App 里（SourceArt-* imageset），离线也能显示，
/// 出处见 docs/source-card-artwork.md。
enum SourceCardArtwork {
    static let all: [String] = [
        "SourceArt-architecture-1", "SourceArt-architecture-2",
        "SourceArt-architecture-3",
        "SourceArt-city-1", "SourceArt-city-2", "SourceArt-city-3",
        "SourceArt-landscape-1", "SourceArt-landscape-2",
        "SourceArt-landscape-3", "SourceArt-landscape-4",
        "SourceArt-food-1", "SourceArt-food-2",
        "SourceArt-food-3", "SourceArt-food-4",
        "SourceArt-people-1", "SourceArt-people-2",
        "SourceArt-people-3", "SourceArt-people-4",
        "SourceArt-people-5",
        "SourceArt-music-1", "SourceArt-music-2",
        "SourceArt-life-1", "SourceArt-life-2",
        "SourceArt-nature-1", "SourceArt-pet-1",
    ]

    /// 语义分组：(源名关键词, 照片组)。从上往下先命中先用，
    /// 所以「儿童」排在「音乐」前面，「听书」排在「书」类前面。
    static let pools: [([String], [String])] = [
        (["儿童", "亲子", "少儿", "宝宝", "贝乐虎", "兔小贝"],
         ["SourceArt-people-3", "SourceArt-pet-1",
          "SourceArt-nature-1", "SourceArt-food-2",
          "SourceArt-food-4", "SourceArt-city-2",
          "SourceArt-landscape-3"]),
        (["听书", "小说", "阅读", "有声", "书"],
         ["SourceArt-life-1", "SourceArt-life-2",
          "SourceArt-people-5", "SourceArt-landscape-4",
          "SourceArt-landscape-1", "SourceArt-architecture-3",
          "SourceArt-nature-1", "SourceArt-people-2"]),
        (["美食", "吃", "菜", "厨房"],
         ["SourceArt-food-1", "SourceArt-food-2",
          "SourceArt-food-3", "SourceArt-food-4",
          "SourceArt-life-2", "SourceArt-nature-1"]),
        (["音乐", "FM", "电台", "戏曲", "相声", "小品", "歌曲"],
         ["SourceArt-music-1", "SourceArt-music-2",
          "SourceArt-city-2", "SourceArt-people-4",
          "SourceArt-city-3", "SourceArt-people-5",
          "SourceArt-architecture-1"]),
        (["动漫", "二次元", "动画"],
         ["SourceArt-nature-1", "SourceArt-pet-1",
          "SourceArt-food-4", "SourceArt-landscape-4"]),
        (["体育", "球", "健身", "户外"],
         ["SourceArt-people-1", "SourceArt-people-2",
          "SourceArt-landscape-1", "SourceArt-landscape-2"]),
        (["新闻", "资讯", "直播"],
         ["SourceArt-city-2", "SourceArt-city-3",
          "SourceArt-city-1", "SourceArt-life-1"]),
        (["短视", "视频", "电影", "影视", "剧", "影院"],
         ["SourceArt-city-2", "SourceArt-music-1",
          "SourceArt-people-4", "SourceArt-city-3",
          "SourceArt-people-5"]),
        (["自然", "纪录", "动物", "风景", "旅游"],
         ["SourceArt-landscape-1", "SourceArt-landscape-2",
          "SourceArt-landscape-3", "SourceArt-landscape-4",
          "SourceArt-nature-1"]),
    ]

    static func pool(forSiteName name: String) -> [String] {
        for (keywords, pool) in pools
        where keywords.contains(where: { name.contains($0) }) {
            return pool
        }
        return all
    }

    /// FNV-1a 稳定哈希：不依赖 Swift 的随机化 hash，
    /// 同一个源在每次启动、每台设备上选到同一张图。
    static func stableHash(_ text: String) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return hash
    }

    static func assetName(siteName: String, key: String) -> String {
        let pool = pool(forSiteName: siteName)
        let index = Int(stableHash(key + "|" + siteName)
                        % UInt64(pool.count))
        return pool[index]
    }
}
