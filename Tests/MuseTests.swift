import AVFoundation
import XCTest

final class MuseTests: XCTestCase {
    func testSubscriptionDecodeAndKinds() throws {
        let json = """
        {"sites":[
          {"key":"a","name":"JSON源","type":1,"api":"https://example.com/api.php/provide/vod/"},
          {"key":"b","name":"JS源","type":3,"api":"./js/rule.js","ext":"./js/ext.json"},
          {"key":"c","name":"JAR源","type":3,"api":"csp_Demo"},
          {"key":"d","name":"XML源","type":0,"api":"https://example.com/xml"},
          {"key":"e","name":"Python源","type":3,"api":"./py/demo.py"}
        ],"lives":[{"name":"直播","url":"https://example.com/live.m3u","type":0}]}
        """
        let config = try JSONDecoder().decode(TVBoxConfig.self, from: Data(json.utf8))
        XCTAssertEqual(config.sites.count, 5)
        XCTAssertEqual(config.lives.count, 1)
        XCTAssertEqual(config.sites[0].kind, .jsonCMS)
        XCTAssertEqual(config.sites[1].kind, .jsPlugin)
        XCTAssertEqual(config.sites[2].kind, .jarPlugin)
        XCTAssertEqual(config.sites[3].kind, .xmlCMS)
        XCTAssertEqual(config.sites[4].kind, .pythonPlugin)
        XCTAssertTrue(config.sites[4].isPlugin)
        XCTAssertTrue(config.sites[4].isSupported)
        let resolved = config.sites[1].resolved(against: URL(string: "https://example.com/sub/config.json"))
        XCTAssertEqual(resolved.api, "https://example.com/sub/js/rule.js")
    }

    func testMultiWarehouseDecode() throws {
        // 多仓：urls 里是带名字的单仓链接，相对链接按多仓地址解析。
        let json = """
        {"urls":[
          {"name":"仓库一","url":"https://example.com/a/tvbox.json"},
          {"name":"仓库二","url":"./b.json"},
          "https://example.com/c.json",
          {"name":"空链接","url":""}
        ]}
        """
        let config = try JSONDecoder().decode(TVBoxConfig.self, from: Data(json.utf8))
        XCTAssertTrue(config.isMultiWarehouse)
        XCTAssertFalse(config.isEmpty)
        XCTAssertEqual(config.urls.count, 3)
        XCTAssertEqual(config.urls[0].name, "仓库一")
        let base = URL(string: "https://example.com/multi/all.json")
        XCTAssertEqual(
            config.urls[1].resolvedURLString(against: base),
            "https://example.com/multi/b.json"
        )
        XCTAssertEqual(config.urls[2].url, "https://example.com/c.json")

        // 单仓没有 urls；空配置应被识别出来而不是静默导入 0 个源。
        let single = try JSONDecoder().decode(
            TVBoxConfig.self,
            from: Data(#"{"sites":[{"key":"a","name":"源","type":1,"api":"https://example.com/api"}]}"#.utf8)
        )
        XCTAssertFalse(single.isMultiWarehouse)
        let empty = try JSONDecoder().decode(TVBoxConfig.self, from: Data("{}".utf8))
        XCTAssertTrue(empty.isEmpty)
    }

    func testEpisodeGroups() {
        var item = VodItem(siteKey: "a", siteName: "源", vodId: "1", title: "测试")
        item.playFrom = "线路1$$$线路2"
        item.playURL = "第1集$https://example.com/1.m3u8#第2集$https://example.com/2.m3u8$$$第1集$https://example.com/a.m3u8"
        let groups = item.episodeGroups
        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(groups[0].episodes.count, 2)
        XCTAssertEqual(groups[0].episodes[1].title, "第2集")
    }

    func testM3UParse() {
        let text = """
        #EXTM3U
        #EXTINF:-1 group-title="央视",CCTV-1
        https://example.com/cctv1.m3u8
        #EXTINF:-1 group-title="卫视",湖南卫视
        https://example.com/hunan.m3u8
        """
        let channels = PlaylistParser.parse(text)
        XCTAssertEqual(channels.count, 2)
        XCTAssertEqual(channels[0].name, "CCTV-1")
        XCTAssertEqual(channels[0].group, "央视")
    }
}

extension MuseTests {
    func testWebDAVParse() {
        let xml = """
        <?xml version="1.0"?><multistatus xmlns="DAV:">
        <response><href>/dav/</href><propstat><prop><displayname>dav</displayname><resourcetype><collection/></resourcetype></prop></propstat></response>
        <response><href>/dav/%E7%94%B5%E5%BD%B1/</href><propstat><prop><displayname>电影</displayname><resourcetype><collection/></resourcetype></prop></propstat></response>
        <response><href>/dav/movie.mp4</href><propstat><prop><displayname>movie.mp4</displayname><resourcetype/><getcontentlength>1048576</getcontentlength></prop></propstat></response>
        </multistatus>
        """
        let items = WebDAVParser.parse(Data(xml.utf8), requestPath: "/dav")
        XCTAssertEqual(items.count, 2)
        XCTAssertTrue(items[0].isDirectory)
        XCTAssertEqual(items[0].name, "电影")
        XCTAssertTrue(items[1].isVideo)
    }
}

extension MuseTests {
    func testXMLCMSParse() {
        let xml = """
        <?xml version="1.0"?><rss><class><ty id="1">电影</ty><ty id="2">剧集</ty></class>
        <list><video><id>42</id><name>测试片</name><type>动作</type><pic>https://example.com/p.jpg</pic>
        <year>2024</year><area>大陆</area><state>HD</state><des>简介</des>
        <dl><dd flag="线路1">第1集$https://example.com/1.m3u8#第2集$https://example.com/2.m3u8</dd></dl>
        </video></list></rss>
        """
        let response = XMLCMSParser.parse(Data(xml.utf8))
        XCTAssertEqual(response.categories.count, 2)
        XCTAssertEqual(response.list.count, 1)
        XCTAssertEqual(response.list[0].title, "测试片")
        XCTAssertEqual(response.list[0].playFrom, "线路1")
        XCTAssertTrue(response.list[0].playURL?.contains("2.m3u8") == true)
    }
}

extension MuseTests {
    func testSubtitleAndEPG() {
        let srt = "1\n00:00:01,000 --> 00:00:03,500\n你好世界\n\n2\n00:00:04.000 --> 00:00:06.000\n第二句"
        let cues = SubtitleParser.parse(srt)
        XCTAssertEqual(cues.count, 2)
        XCTAssertEqual(cues[0].text, "你好世界")
        XCTAssertEqual(cues[0].end, 3.5, accuracy: 0.01)

        let xml = """
        <tv><programme channel="cctv1" start="20261221080000 +0800" stop="20261221090000 +0800">
        <title>新闻</title></programme></tv>
        """
        let programs = EPGParser.parse(Data(xml.utf8))
        XCTAssertEqual(programs.count, 1)
        XCTAssertEqual(programs[0].title, "新闻")
    }
}

extension MuseTests {
    func testDanmakuParse() {
        let xml = "<i><d p=\"12.5,1,25,16777215\">前方高能</d><d p=\"3.0,1,25,16777215\">第一</d></i>"
        let items = DanmakuParser.parseXML(Data(xml.utf8))
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[0].text, "第一")
        let json = "[{\"time\": 5.0, \"text\": \"好看\"}]"
        XCTAssertEqual(DanmakuParser.parseJSON(Data(json.utf8)).first?.text, "好看")
    }
}


extension MuseTests {
    func testQRDriveHelpers() throws {
        // 阿里云盘 bizExt 解析
        let payload = ["pds_login_result": ["accessToken": "a", "refreshToken": "r",
                                            "defaultDriveId": "d1", "nickName": "小明"]]
        let bizExt = try JSONSerialization.data(withJSONObject: payload)
            .base64EncodedString()
        let result = QRDriveClient.parseAliyunBizExt(bizExt)
        XCTAssertEqual(result?["refreshToken"] as? String, "r")
        XCTAssertEqual(result?["defaultDriveId"] as? String, "d1")
        // Cookie 合并（__puus 滚动刷新）
        let merged = QRDriveClient.mergeCookie(
            "__pus=old; __puus=old2",
            setCookieHeader: "__puus=new2; Path=/; HttpOnly")
        XCTAssertTrue(merged.contains("__pus=old"))
        XCTAssertTrue(merged.contains("__puus=new2"))
        // 115 状态文案
        XCTAssertEqual(QRDriveClient.pan115StatusText(2), "登录成功")
        XCTAssertTrue(QRDriveClient.pan115StatusText(-1).contains("过期"))
        // 旧版 DriveRecord（无扫码字段）仍可解码
        let legacy = """
        [{"id":"00000000-0000-0000-0000-000000000001","name":"旧网盘",
          "kind":"AList","baseURL":"https://example.com","username":"",
          "password":"","token":""}]
        """
        let records = try JSONDecoder().decode([DriveRecord].self,
                                               from: Data(legacy.utf8))
        XCTAssertEqual(records.count, 1)
        XCTAssertNil(records[0].cookie)
    }
}

extension MuseTests {
    func testCacheSizeFormatting() {
        XCTAssertFalse(CacheManager.formattedSize(0).isEmpty)
    }
}

extension MuseTests {
    func testMediaServerParsers() {
        let emby = MediaServerRecord(
            name: "家", kind: .jellyfin, baseURL: "192.168.1.10:8096/",
            token: "tok", userId: "u1")
        XCTAssertEqual(MediaServerClient.normalizedBase(emby.baseURL),
                       "http://192.168.1.10:8096")
        // 只填 IP 时按类型自动补默认端口；域名反代不乱加。
        XCTAssertEqual(MediaServerClient.normalizedBase(
            " 192.168.1.10 ", kind: .jellyfin),
            "http://192.168.1.10:8096")
        XCTAssertEqual(MediaServerClient.normalizedBase(
            "192.168.1.10", kind: .plex),
            "http://192.168.1.10:32400")
        XCTAssertEqual(MediaServerClient.normalizedBase(
            "https://media.example.com", kind: .jellyfin),
            "https://media.example.com")
        let auth = Data(#"{"AccessToken":"abc","User":{"Id":"u9"}}"#.utf8)
        XCTAssertEqual(MediaServerClient.parseEmbyAuth(auth).token, "abc")
        XCTAssertEqual(MediaServerClient.parseEmbyAuth(auth).userId, "u9")
        let items = Data("""
        {"Items":[
          {"Id":"1","Name":"电影库","Type":"CollectionFolder","IsFolder":true},
          {"Id":"2","Name":"某片","Type":"Movie","ProductionYear":2024},
          {"Id":"3","Name":"第一集","Type":"Episode","IndexNumber":1}
        ]}
        """.utf8)
        let parsed = MediaServerClient.parseEmbyItems(items, server: emby)
        XCTAssertEqual(parsed.count, 3)
        XCTAssertTrue(parsed[0].isFolder)
        XCTAssertFalse(parsed[1].isFolder)
        XCTAssertEqual(parsed[2].subtitle, "第 1 集")
        XCTAssertTrue(MediaServerClient.playURL(emby, item: parsed[1])
            .contains("/Videos/2/stream?static=true&api_key=tok"))

        let plex = MediaServerRecord(
            name: "P", kind: .plex, baseURL: "http://192.168.1.10:32400",
            token: "ptok")
        let xml = Data("""
        <MediaContainer>
          <Directory key="1" title="电影" type="movie"/>
          <Video ratingKey="99" title="某片" type="movie" year="2023" thumb="/library/metadata/99/thumb">
            <Media><Part key="/library/parts/5/file.mp4"/></Media>
          </Video>
        </MediaContainer>
        """.utf8)
        let plexItems = MediaServerClient.parsePlexXML(xml, server: plex)
        XCTAssertEqual(plexItems.count, 2)
        XCTAssertTrue(plexItems[0].isFolder)
        XCTAssertEqual(plexItems[0].id, "1")
        XCTAssertFalse(plexItems[1].isFolder)
        XCTAssertTrue(plexItems[1].playURL?.contains("/library/parts/5/file.mp4") == true)
        XCTAssertTrue(plexItems[1].playURL?.contains("X-Plex-Token=ptok") == true)
    }

    func testParentalLockPINHash() {
        XCTAssertEqual(ParentalLock.hash(pin: "1234"),
                       ParentalLock.hash(pin: "1234"))
        XCTAssertNotEqual(ParentalLock.hash(pin: "1234"),
                          ParentalLock.hash(pin: "4321"))
        XCTAssertEqual(ParentalLock.hash(pin: "1234").count, 64)
        XCTAssertFalse(ParentalLock.hash(pin: "1234").contains("1234"))
    }



    func testOpenSubtitlesParse() {
        let json = Data("""
        {"data":[{"attributes":{"release":"Movie.2024.WEB","language":"zh-cn",
          "download_count":42,"files":[{"file_id":777}]}},
                 {"attributes":{"release":"无文件","files":[]}}]}
        """.utf8)
        let results = OpenSubtitlesClient.parseSearchResults(json)
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results[0].fileId, 777)
        XCTAssertEqual(results[0].language, "zh-cn")
    }

    func testOnboardingPages() {
        XCTAssertEqual(Onboarding.pages.count, 4)
        XCTAssertFalse(Onboarding.isLast(0))
        XCTAssertTrue(Onboarding.isLast(Onboarding.pages.count - 1))
        XCTAssertEqual(Onboarding.pages.last?.title, "准备好了")
    }
}

extension MuseTests {
    // MARK: 内置助手本地意图解析（无 Key）

    func testAssistantIntentSearchAndPlay() {
        XCTAssertEqual(AssistantBrain.parse("搜一下流浪地球"), .search("流浪地球"))
        XCTAssertEqual(AssistantBrain.parse("找找《繁花》"), .search("繁花"))
        XCTAssertEqual(AssistantBrain.parse("我想看流浪地球"), .search("流浪地球"))
        XCTAssertEqual(AssistantBrain.parse("播放繁花"), .playSearch("繁花"))
        XCTAssertEqual(AssistantBrain.parse("流浪地球好看吗"), .search("流浪地球"))
        XCTAssertEqual(AssistantBrain.parse("有没有庆余年"), .search("庆余年"))
    }

    func testAssistantIntentRecommendMoodAndGenre() {
        XCTAssertEqual(AssistantBrain.parse("想哭一场"),
                       .recommend(mood: .tearjerker, genre: nil))
        XCTAssertEqual(AssistantBrain.parse("想笑一下"),
                       .recommend(mood: .laugh, genre: nil))
        XCTAssertEqual(AssistantBrain.parse("深夜看点安静的"),
                       .recommend(mood: .lateNight, genre: nil))
        XCTAssertEqual(AssistantBrain.parse("推荐一部科幻"),
                       .recommend(mood: nil, genre: "科幻"))
        XCTAssertEqual(AssistantBrain.parse("想看喜剧"),
                       .recommend(mood: nil, genre: "喜剧"))
        XCTAssertEqual(AssistantBrain.parse("心情不好"),
                       .recommend(mood: .relax, genre: nil))
        XCTAssertEqual(AssistantBrain.parse("推荐点什么"),
                       .recommend(mood: nil, genre: nil))
        XCTAssertEqual(AssistantBrain.parse("有什么热门"), .hot)
        XCTAssertEqual(AssistantBrain.parse("继续看上次的"), .continueWatching)
    }

    func testAssistantIntentMemoryAndFavorites() {
        XCTAssertEqual(AssistantBrain.parse("记住我喜欢科幻"), .remember("喜欢科幻"))
        XCTAssertEqual(AssistantBrain.parse("我不喜欢恐怖片"), .remember("不喜欢恐怖"))
        XCTAssertEqual(AssistantBrain.parse("别推荐烂片"), .remember("不喜欢烂片"))
        XCTAssertEqual(AssistantBrain.parse("忘掉偏好"), .forgetAll)
        XCTAssertEqual(AssistantBrain.parse("忘掉科幻"), .forget("科幻"))
        XCTAssertEqual(AssistantBrain.parse("你记得我什么"), .recallMemory)
        XCTAssertEqual(AssistantBrain.parse("我的收藏"), .listFavorites)
        XCTAssertEqual(AssistantBrain.parse("收藏流浪地球"), .addFavorite("流浪地球"))
        XCTAssertEqual(AssistantBrain.parse("加入收藏"), .addFavorite(nil))
        XCTAssertEqual(AssistantBrain.parse("把繁花移出收藏"), .removeFavorite("繁花"))
        XCTAssertEqual(AssistantBrain.parse("取消收藏繁花"), .removeFavorite("繁花"))
        XCTAssertEqual(AssistantBrain.parse("最近看过什么"), .listHistory)
        XCTAssertEqual(AssistantBrain.parse("清空历史"), .clearHistory)
    }

    func testAssistantIntentPlaybackControl() {
        XCTAssertEqual(AssistantBrain.parse("暂停"), .playback(.pause))
        XCTAssertEqual(AssistantBrain.parse("下一集"), .playback(.nextEpisode))
        XCTAssertEqual(AssistantBrain.parse("上一集"), .playback(.previousEpisode))
        XCTAssertEqual(AssistantBrain.parse("快进30秒"), .playback(.seek(30)))
        XCTAssertEqual(AssistantBrain.parse("快退一分钟"), .playback(.seek(-60)))
        XCTAssertEqual(AssistantBrain.parse("快进"), .playback(.seek(10)))
        XCTAssertEqual(AssistantBrain.parse("1.5倍速"), .playback(.rate(1.5)))
        XCTAssertEqual(AssistantBrain.parse("两倍速"), .playback(.rate(2.0)))
        XCTAssertEqual(AssistantBrain.parse("正常速度"), .playback(.rate(1.0)))
        XCTAssertEqual(AssistantBrain.parse("快一点"), .rateStep(0.25))
        XCTAssertEqual(AssistantBrain.parse("静音"), .playback(.mute(true)))
        XCTAssertEqual(AssistantBrain.parse("打开字幕"), .playback(.openSubtitles))
        XCTAssertEqual(AssistantBrain.parse("换音轨"), .playback(.openAudioTracks))
        // 「继续」看上下文：播放中=恢复播放，没播=续播上次。
        XCTAssertEqual(AssistantBrain.parse("继续", isPlayingNow: true),
                       .playback(.resume))
        XCTAssertEqual(AssistantBrain.parse("继续", isPlayingNow: false),
                       .continueWatching)
    }

    func testAssistantIntentFollowUpNeedsContext() {
        XCTAssertEqual(AssistantBrain.parse("这个怎么样", hasContext: true),
                       .followUp(.describe))
        XCTAssertEqual(AssistantBrain.parse("换一个", hasContext: true),
                       .followUp(.another))
        XCTAssertEqual(AssistantBrain.parse("就看这个", hasContext: true),
                       .followUp(.playThis))
        XCTAssertEqual(AssistantBrain.parse("收藏这个", hasContext: true),
                       .followUp(.favoriteThis))
        // 没有上下文时不瞎猜指代。
        XCTAssertEqual(AssistantBrain.parse("这个怎么样", hasContext: false),
                       .unknown)
        XCTAssertEqual(AssistantBrain.parse("退出陪看"), .companion(false))
        XCTAssertEqual(AssistantBrain.parse("陪我看"), .companion(true))
        XCTAssertEqual(AssistantBrain.parse("你能做什么"), .help)
        XCTAssertEqual(AssistantBrain.parse("你是谁"), .whoAreYou)
        XCTAssertEqual(AssistantBrain.parse("随便聊聊量子力学吧"), .unknown)
    }

    func testAssistantMemoryAddForgetAndTaste() {
        var memory = AssistantMemory.adding("喜欢科幻", to: "")
        memory = AssistantMemory.adding("不喜欢恐怖", to: memory)
        XCTAssertEqual(AssistantMemory.likes(memory), ["科幻"])
        XCTAssertEqual(AssistantMemory.dislikes(memory), ["恐怖"])
        // 同主题新说法覆盖旧的。
        memory = AssistantMemory.adding("不喜欢科幻", to: memory)
        XCTAssertEqual(AssistantMemory.likes(memory), [])
        XCTAssertTrue(AssistantMemory.dislikes(memory).contains("科幻"))
        let forgotten = AssistantMemory.forgetting("科幻", from: memory)
        XCTAssertEqual(forgotten.removed, 1)
        XCTAssertFalse(forgotten.raw.contains("科幻"))

        var fav = VodItem(siteKey: "a", siteName: "源", vodId: "1", title: "甲")
        fav.typeName = "科幻/动作"
        var fav2 = VodItem(siteKey: "a", siteName: "源", vodId: "2", title: "乙")
        fav2.typeName = "科幻"
        let taste = AssistantMemory.tasteProfile(
            favorites: [fav, fav2], history: [])
        XCTAssertEqual(taste.first?.genre, "科幻")
    }

    func testAssistantRecommenderHonestRanking() {
        func item(_ title: String, _ type: String, score: String? = nil)
            -> VodItem {
            var value = VodItem(siteKey: "a", siteName: "源",
                                vodId: title, title: title)
            value.typeName = type
            value.score = score
            return value
        }
        let candidates = [item("喜剧片", "喜剧", score: "8.0"),
                          item("恐怖片", "恐怖", score: "9.0"),
                          item("科幻片", "科幻", score: "8.5")]
        // 想笑 + 不喜欢恐怖：喜剧居首，恐怖被排除。
        let ranked = AssistantRecommender.rank(
            candidates: candidates, mood: .laugh, genre: nil,
            memoryRaw: "喜欢科幻；不喜欢恐怖",
            watchedTitles: [], favoriteTitles: [], seed: 1)
        XCTAssertEqual(ranked.first?.item.title, "喜剧片")
        XCTAssertFalse(ranked.contains { $0.item.title == "恐怖片" })
        XCTAssertTrue(ranked.first?.reasons.isEmpty == false)
        // 看过的降权，不重复推。
        let rewatch = AssistantRecommender.rank(
            candidates: candidates, mood: nil, genre: "科幻",
            memoryRaw: "", watchedTitles: ["科幻片"],
            favoriteTitles: [], seed: 1)
        XCTAssertNotEqual(rewatch.first?.item.title, "科幻片")
        // 介绍只用元数据，没简介不编剧情。
        let text = AssistantRecommender.describe(candidates[0],
                                                 isFavorite: false)
        XCTAssertTrue(text.contains("喜剧片"))
        XCTAssertTrue(text.contains("不编剧情"))
    }

    func testCompanionEmotionAndGreeting() {
        XCTAssertEqual(MuseEmotion.companion(progress: 0.05,
                                             isPlaying: true, hour: 20),
                       .excited)
        XCTAssertEqual(MuseEmotion.companion(progress: 0.6,
                                             isPlaying: true, hour: 20),
                       .tense)
        XCTAssertEqual(MuseEmotion.companion(progress: 0.95,
                                             isPlaying: true, hour: 20),
                       .reluctant)
        XCTAssertEqual(MuseEmotion.companion(progress: 0.5,
                                             isPlaying: false, hour: 20),
                       .waiting)
        XCTAssertEqual(MuseEmotion.companion(progress: 0.5,
                                             isPlaying: true, hour: 23),
                       .sleepy)
        // 情绪与形象联动：紧张=工作，兴奋=玩耍，等待=发呆。
        XCTAssertEqual(MuseEmotion.tense.mood, .working)
        XCTAssertEqual(MuseEmotion.excited.mood, .playing)
        XCTAssertEqual(MuseEmotion.waiting.mood, .idle)
        let greeting = AssistantPhrases.greeting(
            hour: 20, lastTitle: "繁花", lastEpisode: "第3集", seed: 1)
        XCTAssertTrue(greeting.contains("刘杰"))
        XCTAssertTrue(greeting.contains("繁花"))
        let late = AssistantPhrases.greeting(
            hour: 1, lastTitle: nil, lastEpisode: nil, seed: 1)
        XCTAssertTrue(late.contains("休息") || late.contains("睡"))
    }
}

extension MuseTests {
    func testCloudSyncScopeExcludesSensitiveData() {
        // 真同步：收藏/历史/收藏频道 + 偏好 + 助手记忆。
        XCTAssertEqual(Set(CloudSyncManager.storeKeys),
                       ["favorites", "history", "favoriteChannels"])
        XCTAssertTrue(CloudSyncManager.preferenceKeys.contains("aiMemory"))
        XCTAssertTrue(CloudSyncManager.preferenceKeys.contains("companionMode"))
        // 不同步：订阅/账号/密钥/PIN 等敏感数据绝不能进同步清单。
        let all = CloudSyncManager.storeKeys
            + CloudSyncManager.preferenceKeys
        for sensitive in ["subscriptions", "playlists", "drives",
                          "mediaServers", "aiKey", "tmdbKey",
                          "openSubtitlesKey", "aiEndpoint"] {
            XCTAssertFalse(all.contains(sensitive),
                           "\(sensitive) 不应同步")
        }
        XCTAssertLessThan(CloudSyncManager.maxValueBytes, 1_000_000)
    }
}

extension MuseTests {
    func testAssistantNameAndWakeWord() {
        // 默认名 Muse One，空/空白回落默认，过长截断。
        XCTAssertEqual(AssistantIdentity.defaultName, "Muse One")
        XCTAssertEqual(AssistantIdentity.sanitize(""), "Muse One")
        XCTAssertEqual(AssistantIdentity.sanitize("  小慕  "), "小慕")
        XCTAssertEqual(AssistantIdentity.sanitize("一二三四五六七八九十甲乙丙丁").count, 12)
        // 喊默认名唤醒，可带指令。
        XCTAssertEqual(AssistantIdentity.wakeCommand(
            in: "Muse One", name: "Muse One"), "")
        XCTAssertEqual(AssistantIdentity.wakeCommand(
            in: "嘿 Muse One，暂停", name: "Muse One"), "暂停")
        XCTAssertEqual(AssistantIdentity.wakeCommand(
            in: "MuseOne下一集", name: "Muse One"), "下一集")
        // 改名后喊新名字；原名仍可喊醒。
        XCTAssertEqual(AssistantIdentity.wakeCommand(
            in: "小慕，想笑一下", name: "小慕"), "想笑一下")
        XCTAssertEqual(AssistantIdentity.wakeCommand(
            in: "Muse One", name: "小慕"), "")
        // 没喊名字不误触发。
        XCTAssertNil(AssistantIdentity.wakeCommand(
            in: "暂停一下", name: "小慕"))
        XCTAssertNil(AssistantIdentity.wakeCommand(
            in: "这部电影真好看", name: "Muse One"))
    }
}

extension MuseTests {
    func testAIModelPresets() {
        XCTAssertEqual(AIModelPreset.recommended.id, "deepseek")
        XCTAssertEqual(AIModelPreset.recommended.endpoint,
                       "https://api.deepseek.com/chat/completions")
        XCTAssertEqual(AIModelPreset.all.count, 4)
        for preset in AIModelPreset.all {
            XCTAssertTrue(preset.endpoint.hasPrefix("https://"))
            XCTAssertFalse(preset.model.isEmpty)
            XCTAssertEqual(AIModelPreset.matching(
                endpoint: preset.endpoint, model: preset.model), preset)
        }
        XCTAssertNil(AIModelPreset.matching(
            endpoint: "https://example.com/v1/chat/completions",
            model: "custom"))
    }

    func testAIConnectionEndpoints() {
        // 服务器地址 ↔ 完整接口地址，两种接口都认。
        XCTAssertEqual(AIConnection.serverBase(
            fromEndpoint: "https://api.deepseek.com/chat/completions"),
            "https://api.deepseek.com")
        XCTAssertEqual(AIConnection.serverBase(
            fromEndpoint: "https://api.openai.com/v1/responses"),
            "https://api.openai.com/v1")
        XCTAssertEqual(AIConnection.endpoint(
            server: "https://api.deepseek.com", interfaceKind: "chat"),
            "https://api.deepseek.com/chat/completions")
        // DeepSeek 填 /v1 也能拼对：Chat 去 /v1，Responses 保留。
        XCTAssertEqual(AIConnection.endpoint(
            server: "https://api.deepseek.com/v1", interfaceKind: "chat"),
            "https://api.deepseek.com/chat/completions")
        XCTAssertEqual(AIConnection.endpoint(
            server: "https://api.deepseek.com/v1",
            interfaceKind: "responses"),
            "https://api.deepseek.com/v1/responses")
        XCTAssertEqual(AIConnection.endpoint(
            server: "https://api.openai.com/v1/",
            interfaceKind: "responses"),
            "https://api.openai.com/v1/responses")
        XCTAssertTrue(AIConnection.isValidServer("https://api.deepseek.com"))
        XCTAssertFalse(AIConnection.isValidServer("api.deepseek.com"))
        XCTAssertFalse(AIConnection.isValidServer(""))
        // 服务商预设齐全，自定义在最后。
        XCTAssertEqual(AIConnection.providers.count, 5)
        XCTAssertEqual(AIConnection.provider(id: "nope").id, "custom")
    }

    func testAIConnectionParsing() {
        let chat = Data(#"{"choices":[{"message":{"content":"你好"}}]}"#.utf8)
        XCTAssertEqual(AIConnection.parseCompletion(
            chat, interfaceKind: "chat"), "你好")
        let responses = Data(#"{"output_text":"你好"}"#.utf8)
        XCTAssertEqual(AIConnection.parseCompletion(
            responses, interfaceKind: "responses"), "你好")
        let responsesNested = Data(
            #"{"output":[{"content":[{"type":"output_text","text":"好"}]}]}"#.utf8)
        XCTAssertEqual(AIConnection.parseCompletion(
            responsesNested, interfaceKind: "responses"), "好")
        // 流式增量：两种接口都解析。
        let chatDelta = Data(
            #"{"choices":[{"delta":{"content":"你"}}]}"#.utf8)
        XCTAssertEqual(AIConnection.streamDelta(chatDelta), "你")
        let responsesDelta = Data(
            #"{"type":"response.output_text.delta","delta":"好"}"#.utf8)
        XCTAssertEqual(AIConnection.streamDelta(responsesDelta), "好")
        XCTAssertNil(AIConnection.streamDelta(Data("{}".utf8)))
    }

    func testAIConnectionStatusMessage() {
        // 测试连接失败要说清原因，不只甩状态码。
        XCTAssertTrue(AIConnection.statusMessage(401, detail: "")
            .contains("密钥"))
        XCTAssertTrue(AIConnection.statusMessage(402, detail: "")
            .contains("余额"))
        XCTAssertTrue(AIConnection.statusMessage(404, detail: "")
            .contains("模型"))
        XCTAssertTrue(AIConnection.statusMessage(500, detail: "：oops")
            .contains("oops"))
        // 测试请求带超时，不会无限转圈。
        let request = AIConnection.request(
            endpoint: "https://api.deepseek.com/chat/completions",
            apiKey: "k", interfaceKind: "chat", model: "deepseek-chat",
            system: "", messages: [["role": "user", "content": "ping"]],
            stream: false, timeout: 20)
        XCTAssertEqual(request?.timeoutInterval, 20)
    }
}

extension MuseTests {
    // MARK: 2.0 开发版

    func testTwoSmartKernel() {
        // 三核恢复：AV 优先，MKV / RTSP 自动走 VLC，
        // 手动偏好照常生效（Mac 强核回退自动选核）。
        XCTAssertFalse(PlaybackKernelAvailability.avOnlyTrial)
        XCTAssertTrue(PlaybackKernelAvailability
            .externalKernelsEnabled)
        XCTAssertEqual(SmartKernel.decide(
            urlString: "https://x.test/a.mkv").choice, .vlc)
        XCTAssertEqual(SmartKernel.decide(
            urlString: "https://x.test/live.m3u8",
            isLiveHint: true).choice, .system)
        XCTAssertEqual(SmartKernel.decide(
            urlString: "rtsp://x.test/stream").choice, .vlc)
        XCTAssertEqual(SmartKernel.decide(
            urlString: "https://x.test/a.mp4").choice, .system)
        XCTAssertEqual(SmartKernel.decide(
            urlString: "https://x.test/a.mp4",
            preference: "auto").choice, .system)
        XCTAssertEqual(SmartKernel.decide(
            urlString: "https://x.test/a.mp4",
            preference: "av").choice, .system)
        XCTAssertEqual(SmartKernel.decide(
            urlString: "https://x.test/a.mp4",
            preference: "vlc").choice, .vlc)
        #if os(macOS)
        XCTAssertEqual(SmartKernel.decide(
            urlString: "https://x.test/a.mp4",
            preference: "strong").choice, .system)
        #else
        XCTAssertEqual(SmartKernel.decide(
            urlString: "https://x.test/a.mp4",
            preference: "strong").choice, .strong)
        #endif
        XCTAssertTrue(PlaybackKernel.needsVLC(
            urlString: "https://x.test/a.avi"))
        XCTAssertFalse(PlaybackKernel.needsVLC(
            urlString: "https://x.test/a.m3u8"))
        XCTAssertTrue(SmartKernel.isKnownUnsupportedByAV(
            "https://x.test/a.mkv"))
        XCTAssertTrue(SmartKernel.isKnownUnsupportedByAV(
            "rtsp://x.test/stream"))
        XCTAssertFalse(SmartKernel.isKnownUnsupportedByAV(
            "https://x.test/a.m3u8"))
        XCTAssertFalse(SmartKernel.isKnownUnsupportedByAV(
            "https://x.test/movie.vp9.mp4"))
    }

    func testCacheSettingsClamp() {
        // 缓存可调：上限/秒数都夹在合理范围，档位含默认值。
        XCTAssertEqual(CacheSettings.clampedLimitMB(1), 32)
        XCTAssertEqual(CacheSettings.clampedLimitMB(99999), 4096)
        XCTAssertEqual(CacheSettings.clampedLimitMB(256), 256)
        XCTAssertTrue(CacheSettings.limitPresetsMB
            .contains(CacheSettings.defaultLimitMB))
        XCTAssertEqual(CacheSettings.clampedPlaybackSeconds(1), 5)
        XCTAssertEqual(CacheSettings.clampedPlaybackSeconds(999), 180)
        XCTAssertEqual(CacheSettings.clampedLiveSeconds(0), 2)
        XCTAssertEqual(CacheSettings.clampedLiveSeconds(99), 30)
        // VLC 毫秒随秒数缩放并封顶。
        XCTAssertEqual(PlaybackBufferPolicy.vlcMillis(forSeconds: 30), 3000)
        XCTAssertEqual(PlaybackBufferPolicy.vlcMillis(forSeconds: 6), 1000)
        XCTAssertEqual(PlaybackBufferPolicy.vlcMillis(forSeconds: 180), 10000)
        // 仅 Wi-Fi 缓存：关着任何网络都能缓存，开着只有
        // Wi-Fi/有线能缓存；默认关，不改变现有行为。
        XCTAssertTrue(CacheSettings.canCache(
            wifiOnly: false, isOnWiFiOrWired: false))
        XCTAssertTrue(CacheSettings.canCache(
            wifiOnly: false, isOnWiFiOrWired: true))
        XCTAssertFalse(CacheSettings.canCache(
            wifiOnly: true, isOnWiFiOrWired: false))
        XCTAssertTrue(CacheSettings.canCache(
            wifiOnly: true, isOnWiFiOrWired: true))
        let savedWifiOnly = UserDefaults.standard
            .object(forKey: CacheSettings.wifiOnlyKey)
        UserDefaults.standard.removeObject(
            forKey: CacheSettings.wifiOnlyKey)
        // 网速格式化：字节/秒与比特/秒两种单位。
        XCTAssertEqual(NetworkSpeed.format(
            bytesPerSecond: 3.2 * 1024 * 1024), "3.2 MB/s")
        XCTAssertEqual(NetworkSpeed.format(
            bytesPerSecond: 512 * 1024), "512 KB/s")
        XCTAssertEqual(NetworkSpeed.format(
            bitsPerSecond: 8 * 1024 * 1024), "1.0 MB/s")
        XCTAssertEqual(NetworkSpeed.format(
            bytesPerSecond: 0), "0 KB/s")
        XCTAssertFalse(CacheSettings.wifiOnly, "默认应为关")
        CacheSettings.wifiOnly = true
        XCTAssertTrue(CacheSettings.wifiOnly)
        if let savedWifiOnly {
            UserDefaults.standard.set(
                savedWifiOnly, forKey: CacheSettings.wifiOnlyKey)
        } else {
            UserDefaults.standard.removeObject(
                forKey: CacheSettings.wifiOnlyKey)
        }
    }

    func testTwoBufferStallAndPreload() {
        XCTAssertGreaterThan(
            PlaybackBufferPolicy.policy(isLive: false)
                .forwardBufferSeconds,
            PlaybackBufferPolicy.policy(isLive: true)
                .forwardBufferSeconds)
        let now = Date()
        XCTAssertEqual(StallAdvisor.advice(stallTimes: [now], now: now),
                       .none)
        XCTAssertEqual(StallAdvisor.advice(
            stallTimes: [now, now], now: now), .lowerBitrate)
        XCTAssertEqual(StallAdvisor.advice(
            stallTimes: [now, now, now, now], now: now), .suggestSwitch)
        XCTAssertTrue(NextEpisodePreloader.shouldPreload(
            position: 1700, duration: 1800,
            nextURLString: "https://x.test/ep2.m3u8"))
        XCTAssertFalse(NextEpisodePreloader.shouldPreload(
            position: 100, duration: 1800,
            nextURLString: "https://x.test/ep2.m3u8"))
        XCTAssertFalse(NextEpisodePreloader.shouldPreload(
            position: 1700, duration: 1800,
            nextURLString: "https://x.test/watch?id=2"))
    }

    func testTwoGroupPlanParse() {
        let plan = GroupPlanRequest.parse("四个人朋友聚会，两个小时，想笑一下")
        XCTAssertEqual(plan?.people, 4)
        XCTAssertEqual(plan?.minutes, 120)
        XCTAssertEqual(plan?.mood, .laugh)
        let family = GroupPlanRequest.parse("一家人一个半小时看点轻松的")
        XCTAssertEqual(family?.people, 3)
        XCTAssertEqual(family?.minutes, 90)
        XCTAssertNil(GroupPlanRequest.parse("推荐一部科幻"))
        XCTAssertEqual(AssistantBrain.parse("今晚看什么"), .tonightPick)
        if case .groupPlan = AssistantBrain.parse("两个人约会看部浪漫的") {
        } else {
            XCTFail("两个人约会应解析为组局")
        }
    }

    func testTwoSpoilerGuard() {
        XCTAssertTrue(SpoilerGuard.isPlotQuestion("结局是什么，别剧透"))
        XCTAssertTrue(SpoilerGuard.asksFuture("凶手是谁"))
        XCTAssertFalse(SpoilerGuard.isPlotQuestion("暂停"))
        XCTAssertEqual(WatchProgressContext.episodeNumber(in: "第12集"), 12)
        XCTAssertEqual(WatchProgressContext.episodeNumber(in: "EP3"), 3)
        let context = WatchProgressContext(
            title: "繁花", episodeTitle: "第3集", episodeNumber: 3,
            positionSeconds: 600)
        let reply = SpoilerGuard.localReply(
            question: "结局是什么", context: context, item: nil)
        XCTAssertTrue(reply.contains("第3集"))
        XCTAssertTrue(reply.contains("不说"))
        let constraint = SpoilerGuard.promptConstraint(context: context)
        XCTAssertTrue(constraint.contains("严禁透露"))
        XCTAssertTrue(constraint.contains("第3集"))
        if case .spoilerQuestion = AssistantBrain.parse("前情回顾") {
        } else {
            XCTFail("前情回顾应解析为防剧透问答")
        }
    }

    func testTwoMemoryAndTonightPick() {
        XCTAssertEqual(AssistantBrain.parse("以后多推荐科幻"),
                       .remember("喜欢科幻"))
        XCTAssertEqual(AssistantBrain.parse("少推荐恐怖片"),
                       .remember("不喜欢恐怖"))
        XCTAssertEqual(AssistantBrain.parse("我最近迷悬疑"),
                       .remember("喜欢悬疑"))
        func item(_ title: String, _ type: String) -> VodItem {
            var value = VodItem(siteKey: "a", siteName: "源",
                                vodId: title, title: title)
            value.typeName = type
            return value
        }
        let pick = TonightPick.choose(
            candidates: [item("喜剧片", "喜剧"), item("科幻片", "科幻")],
            memoryRaw: "喜欢科幻", watchedTitles: [],
            favoriteTitles: [], tasteGenres: ["科幻"], seed: 1)
        XCTAssertEqual(pick?.item.title, "科幻片")
        XCTAssertTrue(pick?.reasons.contains {
            $0.contains("喜欢科幻")
        } == true)
        // 海报兜底色稳定且随片名变化。
        XCTAssertEqual(PosterRGB.fallback(forTitle: "繁花"),
                       PosterRGB.fallback(forTitle: "繁花"))
    }
}

extension MuseTests {
    // MARK: 性能层（搜索限流/去重/早退、字幕二分、海报降采样）

    private func perfSite(_ key: String) -> Site {
        Site(key: key, name: key, type: 1,
             api: "https://example.com/\(key)")
    }

    @MainActor
    func testSearchEngineDedupesAndCapsConcurrency() async {
        let sites = (0..<12).map { perfSite("s\($0)") }
        let probe = ConcurrencyProbe()
        let results = await SearchEngine.search(
            sites: sites, keyword: "片", deadlineSeconds: 10,
            fetcher: { site, _ in
                await probe.enter()
                try? await Task.sleep(for: .milliseconds(30))
                await probe.leave()
                // 每源都返回同一条 + 一条独有，验证增量去重。
                return [
                    VodItem(siteKey: "dup", siteName: site.name,
                            vodId: "1", title: "片"),
                    VodItem(siteKey: site.key, siteName: site.name,
                            vodId: "2", title: "片 \(site.key)"),
                ]
            })
        XCTAssertEqual(results.count, 13)
        let peak = await probe.peak
        XCTAssertLessThanOrEqual(peak, SearchEngine.maxConcurrent)
    }

    @MainActor
    func testSearchEngineEarlyExactExit() async {
        let sites = (0..<10).map { perfSite("e\($0)") }
        let started = Date()
        let results = await SearchEngine.search(
            sites: sites, keyword: "目标", deadlineSeconds: 30,
            earlyExactCount: 2,
            fetcher: { site, _ in
                // 慢源 5 秒，快源立刻给精确命中：应早退不等慢源。
                if site.key.hasSuffix("9") {
                    try? await Task.sleep(for: .seconds(5))
                    return []
                }
                return [VodItem(siteKey: site.key, siteName: site.name,
                                vodId: "1", title: "目标")]
            })
        XCTAssertGreaterThanOrEqual(
            results.filter { $0.title == "目标" }.count, 2)
        XCTAssertLessThan(Date().timeIntervalSince(started), 4)
    }

    @MainActor
    func testSearchDeadlineHardStopsHangingSources() async {
        // 全部源挂死时截止到点必停：旧版只在有源返回时
        // 查截止，挂死要等各自超时（网关 90 秒）。
        let sites = (0..<8).map { perfSite("h\($0)") }
        let started = Date()
        let results = await SearchEngine.searchPrecise(
            sites: sites, title: "片", deadlineSeconds: 1,
            fetcher: { _, _ in
                try? await Task.sleep(for: .seconds(30))
                return []
            })
        XCTAssertTrue(results.exact.isEmpty)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
    }

    @MainActor
    func testSearchCMSLaneRunsWide() async {
        // CMS 道 32 路：12 个 CMS 源应一波全开，
        // 不再是旧版总共 6 路排队。
        let sites = (0..<12).map { perfSite("w\($0)") }
        let probe = ConcurrencyProbe()
        _ = await SearchEngine.search(
            sites: sites, keyword: "片", deadlineSeconds: 10,
            fetcher: { site, _ in
                await probe.enter()
                try? await Task.sleep(for: .milliseconds(50))
                await probe.leave()
                return [VodItem(siteKey: site.key, siteName: site.name,
                                vodId: "1", title: "片")]
            })
        let peak = await probe.peak
        XCTAssertGreaterThan(peak, 6)
        XCTAssertLessThanOrEqual(peak, SearchEngine.cmsConcurrent)
    }

    func testSearchRankedExactFirstAndPerTitleCap() {
        let items = [
            VodItem(siteKey: "a", siteName: "a", vodId: "1", title: "别名片"),
            VodItem(siteKey: "b", siteName: "b", vodId: "2", title: "片"),
            VodItem(siteKey: "c", siteName: "c", vodId: "3", title: "片"),
            VodItem(siteKey: "d", siteName: "d", vodId: "4", title: "片"),
        ]
        let ranked = SearchEngine.ranked(items, keyword: "片")
        XCTAssertEqual(ranked.first?.title, "片")
        XCTAssertEqual(ranked.filter { $0.title == "片" }.count, 2)
    }

    func testTitleMatchExactOnlySameTitle() {
        // 同名容忍标注/后缀/季数写法差异。
        XCTAssertTrue(TitleMatch.isExact(
            title: "流浪地球", keyword: "流浪地球"))
        XCTAssertTrue(TitleMatch.isExact(
            title: "流浪地球 (2019)", keyword: "流浪地球"))
        XCTAssertTrue(TitleMatch.isExact(
            title: "[国语]流浪地球HD", keyword: "流浪地球"))
        XCTAssertTrue(TitleMatch.isExact(
            title: "蜘蛛侠 英雄无归", keyword: "蜘蛛侠：英雄无归"))
        XCTAssertTrue(TitleMatch.isExact(
            title: "庆余年 2", keyword: "庆余年第二季"))
        XCTAssertTrue(TitleMatch.isExact(
            title: "庆余年第一季", keyword: "庆余年"))
        XCTAssertTrue(TitleMatch.isExact(
            title: "繁花 更新至12集", keyword: "繁花"))
        // 续集、蹭名、预告解说都不是同一部。
        XCTAssertFalse(TitleMatch.isExact(
            title: "流浪地球2", keyword: "流浪地球"))
        XCTAssertFalse(TitleMatch.isExact(
            title: "流浪地球之重返地球", keyword: "流浪地球"))
        XCTAssertFalse(TitleMatch.isExact(
            title: "地球流浪记", keyword: "流浪地球"))
        XCTAssertFalse(TitleMatch.isExact(
            title: "流浪地球预告片", keyword: "流浪地球"))
        XCTAssertFalse(TitleMatch.isExact(
            title: "庆余年第一季", keyword: "庆余年第二季"))
        // 相关只作兜底，完全不符的连相关都不是。
        XCTAssertTrue(TitleMatch.isRelated(
            title: "流浪地球2", keyword: "流浪地球"))
        XCTAssertFalse(TitleMatch.isRelated(
            title: "完全无关的片", keyword: "流浪地球"))
    }

    @MainActor
    func testSearchPreciseFiltersUnrelated() async {
        let sites = [perfSite("p0"), perfSite("p1")]
        let found = await SearchEngine.searchPrecise(
            sites: sites, title: "流浪地球", deadlineSeconds: 10,
            fetcher: { site, _ in
                [
                    VodItem(siteKey: site.key, siteName: site.name,
                            vodId: "1", title: "流浪地球"),
                    VodItem(siteKey: site.key, siteName: site.name,
                            vodId: "2", title: "流浪地球2"),
                    VodItem(siteKey: site.key, siteName: site.name,
                            vodId: "3", title: "完全无关的片"),
                ]
            })
        XCTAssertEqual(found.exact.count, 2)
        XCTAssertTrue(found.exact.allSatisfy { $0.title == "流浪地球" })
        XCTAssertEqual(found.related.count, 2)
        XCTAssertTrue(found.related.allSatisfy {
            $0.title == "流浪地球2"
        })
    }



    func testSourceSearchPolicyWavesAndLanes() {
        // 蜂窝降并发，Wi-Fi 全开。
        XCTAssertEqual(
            SourceSearchPolicy.lanes(expensiveNetwork: true).cms, 12)
        XCTAssertEqual(
            SourceSearchPolicy.lanes(expensiveNetwork: true).plugin, 4)
        XCTAssertEqual(
            SourceSearchPolicy.lanes(expensiveNetwork: false).cms, 32)
        // 上次真搜到同名且快的排前面，置顶永远最前。
        let slow = perfSite("slow")
        let fast = perfSite("fast")
        let pinned = perfSite("pinned")
        let records: [String: SourceSearchMemory.Record] = [
            "slow": .init(elapsed: 4, exactFound: true,
                          responded: true, updatedAt: 1),
            "fast": .init(elapsed: 0.4, exactFound: true,
                          responded: true, updatedAt: 1),
        ]
        let ordered = SourceSearchPolicy.ordered(
            [slow, fast, pinned], priorityKeys: ["pinned"],
            records: records)
        XCTAssertEqual(ordered.map(\.key),
                       ["pinned", "fast", "slow"])
        // 第一波最多 30 个，插件源保底 6 个名额。
        var many = (0..<40).map { perfSite("c\($0)") }
        many += (0..<10).map {
            Site(key: "j\($0)", name: "j\($0)", type: 3,
                 api: "csp_J\($0)")
        }
        let waves = SourceSearchPolicy.waves(many)
        XCTAssertEqual(waves.first.count, 30)
        XCTAssertEqual(
            waves.first.filter(\.isPlugin).count, 6)
        XCTAssertEqual(waves.rest.count, 20)
    }

    @MainActor
    func testSearchPreciseFirstWaveEnoughSkipsRest() async {
        // 前 30 个同名够 8 个就收工，其余源根本不查。
        let sites = (0..<40).map { perfSite("f\($0)") }
        let probe = ConcurrencyProbe()
        let found = await SearchEngine.searchPrecise(
            sites: sites, title: "片", deadlineSeconds: 10,
            earlyExactCount: 40, learnedRecords: [:],
            fetcher: { site, _ in
                await probe.enter()
                await probe.leave()
                return [VodItem(siteKey: site.key,
                                siteName: site.name,
                                vodId: "1", title: "片")]
            })
        XCTAssertGreaterThanOrEqual(found.exact.count, 8)
        let peak = await probe.peak
        XCTAssertGreaterThan(peak, 0)
        // 第一波 30 个全查完才判定够不够，不查第 31 个起。
        XCTAssertEqual(found.elapsedBySiteKey.count, 30)
    }

    func testAutoSourcePickerFastestBestFirst() {
        // 快的 1080P 胜过慢吞吞的 4K：最快最好是综合分，
        // 不是只拼画质也不是只拼速度。
        let fastHD = VodItem(siteKey: "a", siteName: "快源",
                             vodId: "1", title: "流浪地球",
                             pic: "https://x/p.jpg",
                             remarks: "1080P")
        let slow4K = VodItem(siteKey: "b", siteName: "慢源",
                             vodId: "2", title: "流浪地球",
                             pic: "https://x/p.jpg",
                             remarks: "4K")
        let ranked = AutoSourcePicker.ranked(
            [slow4K, fastHD],
            elapsedBySiteKey: ["a": 0.3, "b": 9])
        XCTAssertEqual(ranked.first?.siteKey, "a")
        XCTAssertEqual(
            AutoSourcePicker.best([slow4K, fastHD],
                                  elapsedBySiteKey: ["a": 0.3,
                                                     "b": 9])?.siteKey,
            "a")
        // 抢先版再快也不能当推荐，压到最后。
        let cam = VodItem(siteKey: "c", siteName: "枪版源",
                          vodId: "3", title: "流浪地球",
                          remarks: "抢先版")
        let ranked2 = AutoSourcePicker.ranked(
            [cam, slow4K],
            elapsedBySiteKey: ["c": 0.1, "b": 3])
        XCTAssertEqual(ranked2.last?.siteKey, "c")
        // 完结全集比更新中的更完整，同速排前面。
        let done = VodItem(siteKey: "d", siteName: "完结源",
                           vodId: "4", title: "繁花",
                           remarks: "全30集")
        let updating = VodItem(siteKey: "e", siteName: "更新源",
                               vodId: "5", title: "繁花",
                               remarks: "更新至12集")
        XCTAssertEqual(
            AutoSourcePicker.ranked(
                [updating, done],
                elapsedBySiteKey: ["d": 1, "e": 1]).first?.siteKey,
            "d")
        // 画质/速度文案只写源标注的，没标注不编造。
        XCTAssertEqual(AutoSourcePicker.qualityLabel(fastHD), "1080P")
        XCTAssertNil(AutoSourcePicker.qualityLabel(
            VodItem(siteKey: "f", siteName: "无标注",
                    vodId: "6", title: "流浪地球")))
        XCTAssertEqual(AutoSourcePicker.speedLabel(0.32), "响应 320ms")
        XCTAssertEqual(AutoSourcePicker.speedLabel(1.24), "响应 1.2秒")
        XCTAssertNil(AutoSourcePicker.speedLabel(nil))
        XCTAssertTrue(AutoSourcePicker.reason(fastHD, elapsed: 0.32)
            .contains("1080P"))
        // 片源列表只显示名称和分辨率：只认数字档，
        // 蓝光/高清不是分辨率不显示，没标注不编造。
        XCTAssertEqual(
            AutoSourcePicker.resolutionLabel(fastHD), "1080P")
        XCTAssertEqual(
            AutoSourcePicker.resolutionLabel(slow4K), "4K")
        XCTAssertEqual(AutoSourcePicker.resolutionLabel(
            VodItem(siteKey: "g", siteName: "720源",
                    vodId: "7", title: "流浪地球",
                    remarks: "720P")), "720P")
        XCTAssertNil(AutoSourcePicker.resolutionLabel(
            VodItem(siteKey: "h", siteName: "蓝光源",
                    vodId: "8", title: "流浪地球",
                    remarks: "蓝光")))
        XCTAssertNil(AutoSourcePicker.resolutionLabel(
            VodItem(siteKey: "i", siteName: "无标注",
                    vodId: "9", title: "流浪地球")))
    }

    func testAutoSourceSmallTransparentCardOverBackdrop() {
        // 卡片缩小、透明浮在海报 / 预告背景上：
        // 小海报、iPad 封顶宽、列表在卡里滚，
        // 都不许再长回占半屏的大卡。
        XCTAssertLessThan(AutoSourceCardLayout.posterWidth, 60)
        XCTAssertLessThanOrEqual(
            AutoSourceCardLayout.phoneCardMaxWidth, 340)
        XCTAssertLessThanOrEqual(
            AutoSourceCardLayout.padCardMaxWidth, 400)
        XCTAssertLessThanOrEqual(
            AutoSourceCardLayout.listMaxHeight, 220)
        XCTAssertEqual(
            AutoSourceCardLayout.sourceRowHeight, 44)
        // 片源列表一次显示五个源，往下滑看后面。
        XCTAssertEqual(
            AutoSourceCardLayout.visibleSourceRows, 5)
        XCTAssertEqual(
            AutoSourceCardLayout.sourceListHeight(count: 12),
            AutoSourceCardLayout.sourceRowHeight * 5)
        XCTAssertEqual(
            AutoSourceCardLayout.sourceListHeight(count: 2),
            AutoSourceCardLayout.sourceRowHeight * 2)
        // 从大海报点进来预告接着播，不重新等 1.2 秒。
        XCTAssertLessThan(
            AutoSourceCardLayout.trailerResumeDelayMilliseconds,
            HeroTrailerPolicy.posterDelayMilliseconds)
        // 背景优先横版剧照，没有退竖版海报。
        XCTAssertEqual(
            SourceSearchContext(title: "流浪地球",
                                poster: "p.jpg",
                                backdrop: "b.jpg")
                .backgroundURLString, "b.jpg")
        XCTAssertEqual(
            SourceSearchContext(title: "流浪地球",
                                poster: "p.jpg")
                .backgroundURLString, "p.jpg")
        XCTAssertNil(
            SourceSearchContext(title: "流浪地球")
                .backgroundURLString)
    }

    func testCueLookupBinarySearch() {
        let cues = (0..<1000).map {
            (start: Double($0 * 3), end: Double($0 * 3 + 2),
             text: "句\($0)")
        }
        XCTAssertEqual(
            CueLookup.text(in: cues, at: 1501, start: \.start,
                           end: \.end, text: \.text), "句500")
        XCTAssertEqual(
            CueLookup.text(in: cues, at: 1502.5, start: \.start,
                           end: \.end, text: \.text), "")
        XCTAssertEqual(
            CueLookup.text(in: cues, at: -1, start: \.start,
                           end: \.end, text: \.text), "")
    }

    func testPosterDownsampleRejectsGarbage() {
        XCTAssertNil(PosterImageLoader.downsample(
            data: Data("not an image".utf8), maxPixel: 420))
    }

    func testPosterHighestQuality() {
        // 海报墙/头图按最高清解码，不再拿 420px 小图撑大卡。
        XCTAssertGreaterThanOrEqual(PosterImageLoader.wallMaxPixel, 1600)
        XCTAssertGreaterThanOrEqual(PosterImageLoader.heroMaxPixel, 2400)
        // 已知图床缩略图换原图地址。
        XCTAssertEqual(
            PosterImageLoader.highestQualityURL(URL(
                string: "https://image.tmdb.org/t/p/w500/a.jpg")!)
                .absoluteString,
            "https://image.tmdb.org/t/p/original/a.jpg")
        XCTAssertEqual(
            PosterImageLoader.highestQualityURL(URL(
                string: "https://image.tmdb.org/t/p/w1280/b.jpg")!)
                .absoluteString,
            "https://image.tmdb.org/t/p/original/b.jpg")
        XCTAssertEqual(
            PosterImageLoader.highestQualityURL(URL(
                string: "https://img1.doubanio.com/view/photo/"
                    + "s_ratio_poster/public/p1.jpg")!)
                .absoluteString,
            "https://img1.doubanio.com/view/photo/"
                + "l_ratio_poster/public/p1.jpg")
        XCTAssertEqual(
            PosterImageLoader.highestQualityURL(URL(
                string: "https://lain.bgm.tv/pic/cover/s/a.jpg")!)
                .absoluteString,
            "https://lain.bgm.tv/pic/cover/l/a.jpg")
        XCTAssertEqual(
            PosterImageLoader.highestQualityURL(URL(
                string: "https://is1-ssl.mzstatic.com/image/thumb/"
                    + "Video/100x100bb.jpg")!).absoluteString,
            "https://is1-ssl.mzstatic.com/image/thumb/"
                + "Video/1600x1600bb.jpg")
        XCTAssertEqual(
            PosterImageLoader.highestQualityURL(URL(
                string: "https://upload.wikimedia.org/wikipedia/"
                    + "commons/thumb/a/ab/File.jpg/320px-File.jpg")!)
                .absoluteString,
            "https://upload.wikimedia.org/wikipedia/"
                + "commons/a/ab/File.jpg")
        // 升级地址失败时回退源地址；未知图床不乱改。
        let tmdb = URL(string: "https://image.tmdb.org/t/p/w500/a.jpg")!
        XCTAssertEqual(PosterImageLoader.candidateURLs(for: tmdb).count, 2)
        XCTAssertEqual(
            PosterImageLoader.candidateURLs(for: tmdb).last, tmdb)
        let signed = URL(
            string: "https://cdn.example.com/a.jpg?sig=abc&w=200")!
        XCTAssertEqual(
            PosterImageLoader.highestQualityURL(signed), signed)
        XCTAssertEqual(
            PosterImageLoader.candidateURLs(for: signed), [signed])
        // 小卡按需下图：选集剧照只下 w780，不下原图
        // 跟正片抢带宽；海报墙仍下原图保清晰。
        XCTAssertEqual(
            PosterImageLoader.sizedURL(
                URL(string: "https://image.tmdb.org/t/p/original/a.jpg")!,
                maxPixel: PosterImageLoader.episodeMaxPixel)
                .absoluteString,
            "https://image.tmdb.org/t/p/w780/a.jpg")
        XCTAssertEqual(
            PosterImageLoader.sizedURL(
                URL(string: "https://image.tmdb.org/t/p/w500/a.jpg")!,
                maxPixel: PosterImageLoader.wallMaxPixel)
                .absoluteString,
            "https://image.tmdb.org/t/p/original/a.jpg")
        // 豆瓣小卡不升 l 大图，慢网整墙不超时占位。
        XCTAssertTrue(PosterImageLoader.sizedURL(
            URL(string: "https://img1.doubanio.com/view/photo/l_ratio_poster/public/a.jpg")!,
            maxPixel: 500).absoluteString.contains("m_ratio_poster"))
        // 未上映假评分/年份不显示。
        XCTAssertNil(DiscoverFeed.sanitizedRating(
            average: 7.4, voteCount: 3))
        XCTAssertNil(DiscoverFeed.sanitizedRating(
            average: 0, voteCount: 999))
        XCTAssertEqual(DiscoverFeed.sanitizedRating(
            average: 7.4, voteCount: 500), "7.4")
        XCTAssertNil(DiscoverFeed.sanitizedYear(""))
        XCTAssertNil(DiscoverFeed.sanitizedYear(nil))
        XCTAssertEqual(DiscoverFeed.sanitizedYear("2024-01-01"),
                       "2024")
    }
}

private actor ConcurrencyProbe {
    private var current = 0
    private(set) var peak = 0
    private(set) var total = 0
    func enter() {
        current += 1
        total += 1
        peak = max(peak, current)
    }
    func leave() { current -= 1 }
}

extension MuseTests {
    // MARK: 内核升级（自动换核/重连/卡顿分级/轨道/第三核预留）

    func testKernelFallbackPlanner() {
        // 三核自救：格式不支持立刻换核，网络失败先
        // 重连/换核，全部耗尽才收尾（父级再自动换线）。
        XCTAssertEqual(KernelFallbackPlanner.nextKernel(
            current: .system, tried: []), .vlc)
        XCTAssertEqual(KernelFallbackPlanner.nextKernel(
            current: .vlc, tried: [.system]), .strong)
        XCTAssertNil(KernelFallbackPlanner.nextKernel(
            current: .strong, tried: [.system, .vlc]))
        XCTAssertTrue(KernelFallbackPlanner.otherKernelCanPlay(
            urlString: "https://x.test/a.mkv", current: .system))
        // 默认 AV / 自动：格式不支持直接换核；
        // 手动 VLC / 强核不擅自换，收尾提示。
        for preference in ["auto", "av"] {
            if case .switchKernel(let to, _) =
                KernelFallbackPlanner.nextAction(
                    current: .system, preference: preference,
                    failure: .unsupported, attempt: 0,
                    isLive: false, otherKernelCanPlay: true) {
                XCTAssertEqual(to, .vlc)
            } else { XCTFail("格式不支持应自动换核") }
        }
        for preference in ["vlc", "strong"] {
            if case .giveUp = KernelFallbackPlanner.nextAction(
                current: .system, preference: preference,
                failure: .unsupported, attempt: 0, isLive: false,
                otherKernelCanPlay: true) {
            } else { XCTFail("手动核不擅自换，应收尾提示") }
        }
        // 没出画面：第一次失败就换核，不同核干等。
        if case .switchKernel = KernelFallbackPlanner.nextAction(
            current: .system, preference: "av",
            failure: .network, attempt: 0, isLive: false,
            otherKernelCanPlay: true,
            hasStartedPlayback: false) {
        } else { XCTFail("没出画面应先换核") }
        // 已出画面中途断线：先同核退避重连。
        if case .reconnect = KernelFallbackPlanner.nextAction(
            current: .system, preference: "av",
            failure: .network, attempt: 0, isLive: false,
            otherKernelCanPlay: true,
            hasStartedPlayback: true) {
        } else { XCTFail("中途断线应先重连") }
        // 直播失败：先重连（换线由父级在耗尽后接手）。
        if case .reconnect = KernelFallbackPlanner.nextAction(
            current: .system, preference: "av",
            failure: .network, attempt: 0, isLive: true,
            otherKernelCanPlay: false,
            hasStartedPlayback: false) {
        } else { XCTFail("直播失败应先重连") }
        // 重连用尽且没核可换：收尾，文案不许再说锁死。
        if case .giveUp(let message) =
            KernelFallbackPlanner.nextAction(
                current: .system, preference: "av",
                failure: .network, attempt: 9,
                isLive: false, otherKernelCanPlay: false,
                hasStartedPlayback: true) {
            XCTAssertFalse(message.contains("锁死"))
        } else { XCTFail("自救耗尽应收尾") }
        XCTAssertEqual(ReconnectPolicy.delay(attempt: 0), 0.5)
        XCTAssertEqual(ReconnectPolicy.delay(attempt: 1), 2)
        XCTAssertEqual(ReconnectPolicy.delay(attempt: 3), 8)
        XCTAssertEqual(ReconnectPolicy.delay(attempt: 9), 15)
        XCTAssertGreaterThan(ReconnectPolicy.maxAttempts(isLive: true),
                             ReconnectPolicy.maxAttempts(isLive: false))
    }

    func testDefaultAVKernel() {
        // 默认 AV：旧存档自动一次性迁到 AV，旧手动 VLC
        // 也一次性拉回 AV（真机点播/找片源卡在 VLC）；
        // 迁移后他再改回自动/手动都保留。
        let suite = "muse.test.defaultAV"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defaults.set("auto", forKey: PlaybackKernelDefault.key)
        XCTAssertTrue(PlaybackKernelDefault.applyMigration(
            defaults: defaults))
        XCTAssertEqual(defaults.string(
            forKey: PlaybackKernelDefault.key), "av")
        defaults.set("auto", forKey: PlaybackKernelDefault.key)
        XCTAssertFalse(PlaybackKernelDefault.applyMigration(
            defaults: defaults))
        XCTAssertEqual(defaults.string(
            forKey: PlaybackKernelDefault.key), "auto")
        defaults.removePersistentDomain(forName: suite)
        defaults.set("vlc", forKey: PlaybackKernelDefault.key)
        PlaybackKernelDefault.applyMigration(defaults: defaults)
        XCTAssertEqual(defaults.string(
            forKey: PlaybackKernelDefault.key), "av")
        // 迁移后手动选回 VLC 保留，不再被拉回。
        defaults.set("vlc", forKey: PlaybackKernelDefault.key)
        XCTAssertFalse(PlaybackKernelDefault.applyMigration(
            defaults: defaults))
        XCTAssertEqual(defaults.string(
            forKey: PlaybackKernelDefault.key), "vlc")
        defaults.removePersistentDomain(forName: suite)
        // 首帧救回：手动 VLC 播 HLS 不出画面救回 AV；
        // MKV 救不回 AV 且手动核不擅自换，nil；
        // AV 已试过则逐级往强核走。
        XCTAssertEqual(KernelFallbackPlanner
            .noFrameRescueKernel(
                current: .vlc, preference: "vlc",
                urlString: "https://x.test/a.m3u8",
                tried: []), .system)
        XCTAssertNil(KernelFallbackPlanner
            .noFrameRescueKernel(
                current: .vlc, preference: "vlc",
                urlString: "https://x.test/a.mkv",
                tried: []))
        XCTAssertEqual(KernelFallbackPlanner
            .noFrameRescueKernel(
                current: .vlc, preference: "av",
                urlString: "https://x.test/a.m3u8",
                tried: [.system]), .strong)
        // 换核续播：新核先以旧位置 0 起播、当前进度
        // 77 迟到写进，没播起来必须补应用；已播起来
        // 或差 2 秒内不重 seek。
        XCTAssertTrue(KernelSwitchLogic
            .shouldApplyUpdatedStartPosition(
                appliedSeconds: 0, updatedSeconds: 77,
                hasPlayed: false))
        XCTAssertFalse(KernelSwitchLogic
            .shouldApplyUpdatedStartPosition(
                appliedSeconds: 0, updatedSeconds: 77,
                hasPlayed: true))
        XCTAssertFalse(KernelSwitchLogic
            .shouldApplyUpdatedStartPosition(
                appliedSeconds: 76, updatedSeconds: 77,
                hasPlayed: false))
        // 换核后新核从头上报的旧位置不认；锚点附近
        // 与已出画后的上报照常认。
        XCTAssertTrue(KernelSwitchLogic
            .isStaleExternalReport(
                position: 1, anchorSeconds: 77,
                hasStartedPlayback: false))
        XCTAssertFalse(KernelSwitchLogic
            .isStaleExternalReport(
                position: 76, anchorSeconds: 77,
                hasStartedPlayback: false))
        XCTAssertFalse(KernelSwitchLogic
            .isStaleExternalReport(
                position: 1, anchorSeconds: 77,
                hasStartedPlayback: true))
        XCTAssertFalse(KernelSwitchLogic
            .isStaleExternalReport(
                position: 0, anchorSeconds: 0,
                hasStartedPlayback: false))
        // 无扩展名直链：域名后缀不能当格式（1531 真机
        // 徽章「VLC 核 · COM」且救不回 AV）。
        XCTAssertEqual(SmartKernel.pathExtension(
            of: "https://cdn.example.com/play/12345"), "")
        XCTAssertEqual(SmartKernel.decide(
            urlString: "https://cdn.example.com/play/12345",
            preference: "av").choice, .system)
        XCTAssertEqual(KernelFallbackPlanner
            .noFrameRescueKernel(
                current: .vlc, preference: "vlc",
                urlString: "https://cdn.example.com/play/12345",
                tried: []), .system)
        // 起播地址清洗：空格/中文/引号不再静默卡死。
        XCTAssertEqual(PlaybackURLNormalizer.normalized(
            "  https://x.test/a b.m3u8 "),
            "https://x.test/a%20b.m3u8")
        XCTAssertNotNil(PlaybackURLNormalizer.url(
            from: "\"https://x.test/中文.m3u8\""))
        XCTAssertEqual(PlaybackURLNormalizer.normalized(
            "https://x.test/a.m3u8?k=1%202"),
            "https://x.test/a.m3u8?k=1%202")
        // 默认 UA 只补缺，插件 UA 保留；VLC 头拼写。
        XCTAssertEqual(PlaybackHeaders
            .withDefaultUserAgent([:])["User-Agent"],
            PlaybackHeaders.defaultUserAgent)
        XCTAssertEqual(PlaybackHeaders.withDefaultUserAgent(
            ["user-agent": "X"])["user-agent"], "X")
        XCTAssertEqual(PlaybackHeaders.vlcOptionName(
            forHeader: "Referer"), "http-referrer")
        // 自动重试/换线：不锁死，网络/未知同线重试，
        // 格式不支持不死磕同线；自动换线有上限。
        XCTAssertFalse(PlaybackLineLockPolicy.locked)
        XCTAssertTrue(PlaybackLineLockPolicy.allowsAutoSwitch)
        XCTAssertTrue(PlaybackLineLockPolicy.allowsAutoRetry)
        XCTAssertTrue(PlaybackLineLockPolicy.shouldRetrySameLine(
            failure: .network))
        XCTAssertTrue(PlaybackLineLockPolicy.shouldRetrySameLine(
            failure: .unknown))
        XCTAssertFalse(PlaybackLineLockPolicy.shouldRetrySameLine(
            failure: .unsupported))
        XCTAssertTrue(StartupLineFallback.shouldSwitchLine(
            hasStartedPlayback: false, triedKernelCount: 0,
            lineAttempt: 0))
        XCTAssertFalse(StartupLineFallback.shouldSwitchLine(
            hasStartedPlayback: false, triedKernelCount: 0,
            lineAttempt:
                PlaybackLineLockPolicy.maxAutoTriedLines))
        XCTAssertFalse(StartupLineFallback.shouldSwitchLine(
            hasStartedPlayback: true, triedKernelCount: 0,
            lineAttempt: 0))
        XCTAssertTrue(StartupLineFallback.shouldRetrySameLine(
            hasStartedPlayback: false))
        XCTAssertTrue(ResolveDeadline
            .shouldSwitchLineOnFailure(triedLineCount: 0))
        XCTAssertTrue(ResolveDeadline
            .shouldSwitchLineOnFailure(
                triedLineCount:
                    PlaybackLineLockPolicy.maxAutoTriedLines - 1))
        XCTAssertFalse(ResolveDeadline
            .shouldSwitchLineOnFailure(
                triedLineCount:
                    PlaybackLineLockPolicy.maxAutoTriedLines))
        XCTAssertTrue(ResolveDeadline
            .shouldRetrySameLineOnFailure())
        // 失败干脆告知：原因翻人话，状态带下一步。
        XCTAssertEqual(ResolveFailureNotice
            .reason(for: PlayerError.http(404)),
            "这条线已失效（404）")
        XCTAssertEqual(ResolveFailureNotice
            .reason(for: PlayerError.http(403)),
            "源站拒绝访问（403）")
        XCTAssertEqual(ResolveFailureNotice
            .reason(for: PlayerError.emptyResponse),
            "源没返回内容")
        XCTAssertEqual(ResolveFailureNotice
            .reason(for: URLError(.timedOut)),
            "源响应太慢，超时了")
        XCTAssertEqual(ResolveFailureNotice.finalStatus(
            reason: "源没返回内容", manualLineOnly: false),
            "播不了：源没返回内容 · 重试或换源")
        XCTAssertEqual(ResolveFailureNotice.finalStatus(
            reason: "找地址太久了", manualLineOnly: true),
            "播不了：找地址太久了 · 重试或换一条线路")
        XCTAssertTrue(ResolveFailureNotice.switchingStatus(
            reason: "源没返回内容")
            .contains("正在换下一条"))
        // 真出画：续播落点本身不算，真播过锚点才算。
        XCTAssertFalse(PlaybackStartedLogic.isRealStart(
            position: 824, anchorSeconds: 824))
        XCTAssertFalse(PlaybackStartedLogic.isRealStart(
            position: 824.4, anchorSeconds: 824))
        XCTAssertTrue(PlaybackStartedLogic.isRealStart(
            position: 825, anchorSeconds: 824))
        XCTAssertTrue(PlaybackStartedLogic.isRealStart(
            position: 0.6, anchorSeconds: 0))
        // VP9/直播协议救回 AV 会被映射回 VLC 同核
        // 堵死看门狗：判定必须先拦下。
        XCTAssertFalse(KernelFallbackPlanner
            .systemCanPlay(
                urlString: "https://x.test/a_vp9.mp4"))
        XCTAssertFalse(KernelFallbackPlanner
            .systemCanPlay(urlString: "rtsp://x.test/live"))
        XCTAssertNil(KernelFallbackPlanner
            .noFrameRescueKernel(
                current: .vlc, preference: "vlc",
                urlString: "https://x.test/a_vp9.mp4",
                tried: []))
        // 强核失败且 VLC 已试过：真下一站是系统核，
        // MKV 判不能换，不映射回 VLC 同核打转。
        XCTAssertFalse(KernelFallbackPlanner
            .otherKernelCanPlay(
                urlString: "https://x.test/a.mkv",
                current: .strong, tried: [.vlc]))
        XCTAssertTrue(KernelFallbackPlanner
            .otherKernelCanPlay(
                urlString: "https://x.test/a.m3u8",
                current: .strong, tried: [.vlc]))
        // 第一次迁移标记已写死、之后 iCloud 盖回旧
        // VLC：第二次拉回仍要生效，之后手动保留。
        defaults.removePersistentDomain(forName: suite)
        defaults.set(true, forKey:
            PlaybackKernelDefault.migrationKey)
        defaults.set(true, forKey:
            PlaybackKernelDefault.vlcResetKey)
        defaults.set("vlc", forKey: PlaybackKernelDefault.key)
        XCTAssertTrue(PlaybackKernelDefault.applyMigration(
            defaults: defaults))
        XCTAssertEqual(defaults.string(
            forKey: PlaybackKernelDefault.key), "av")
        defaults.set("vlc", forKey: PlaybackKernelDefault.key)
        XCTAssertFalse(PlaybackKernelDefault.applyMigration(
            defaults: defaults))
        XCTAssertEqual(defaults.string(
            forKey: PlaybackKernelDefault.key), "vlc")
        defaults.removePersistentDomain(forName: suite)
        // 回竖屏不转兜底：宽限内等转屏，超时落信息页；
        // 横向窗口视频框封高不挤没信息区。
        XCTAssertFalse(PortraitPlayerLogic
            .shouldForcePortraitLayout(
                returnToPortraitPending: true,
                windowLandscape: true, elapsedSeconds: 0.5))
        XCTAssertTrue(PortraitPlayerLogic
            .shouldForcePortraitLayout(
                returnToPortraitPending: true,
                windowLandscape: true, elapsedSeconds: 1.2))
        XCTAssertFalse(PortraitPlayerLogic
            .shouldForcePortraitLayout(
                returnToPortraitPending: true,
                windowLandscape: false, elapsedSeconds: 2))
        XCTAssertEqual(PortraitPlayerLogic
            .portraitVideoBoxHeight(windowWidth: 1180,
                                    windowHeight: 820),
                       820 * 0.52, accuracy: 0.001)
        XCTAssertEqual(PortraitPlayerLogic
            .portraitVideoBoxHeight(windowWidth: 390,
                                    windowHeight: 844),
                       390 * 9 / 16, accuracy: 0.001)
        // VLC 起播缓存封顶 2 秒，不先攒 10 秒缓存。
        XCTAssertLessThanOrEqual(
            PlaybackBufferPolicy.policy(
                isLive: false, stallLevel: 0)
                .vlcCacheMillis, 2000)
        XCTAssertTrue(PlaybackKernelDefault.allowsAutoSwitch(
            preference: "av"))
        XCTAssertTrue(PlaybackKernelDefault.allowsAutoSwitch(
            preference: "auto"))
        XCTAssertFalse(PlaybackKernelDefault.allowsAutoSwitch(
            preference: "vlc"))
        // 默认 AV 优先：HLS 走 AV，MKV 直接走 VLC 不干等。
        XCTAssertEqual(SmartKernel.decide(
            urlString: "https://x.test/a.m3u8",
            preference: "av").choice, .system)
        XCTAssertEqual(SmartKernel.decide(
            urlString: "https://x.test/a.mkv",
            preference: "av").choice, .vlc)
        // 缓冲/没出画面点中心键算重试，不算暂停。
        XCTAssertTrue(PlaybackResumeLogic.tapIsRetry(
            hasStartedPlayback: false, isBuffering: true,
            recoveryExhausted: false))
        XCTAssertFalse(PlaybackResumeLogic.tapIsRetry(
            hasStartedPlayback: true, isBuffering: false,
            recoveryExhausted: false))
    }

    func testBufferingStatsLines() {
        // 网速 + 已加载 + 前方缓冲三样都显示。
        var stats = BufferingStats()
        stats.speedBytesPerSecond = 3.2 * 1024 * 1024
        stats.loadedBytes = 45.6 * 1024 * 1024
        stats.bufferedSeconds = 18.4
        XCTAssertEqual(stats.speedLine, "网速 3.2 MB/s")
        XCTAssertEqual(stats.loadedLine,
                       "已加载 45.6 MB · 前方缓冲 18 秒")
        // VLC 只有进度时只显示进度，不编造字节数。
        var vlc = BufferingStats()
        vlc.percent = 42
        XCTAssertNil(vlc.speedLine)
        XCTAssertEqual(vlc.loadedLine, "缓冲进度 42%")
        // 空数据整块不显示；0 网速要显示（线没数据）。
        XCTAssertTrue(BufferingStats().isEmpty)
        XCTAssertNil(BufferingStats().loadedLine)
        var zero = BufferingStats()
        zero.speedBytesPerSecond = 0
        XCTAssertEqual(zero.speedLine, "网速 0 KB/s")
        // 清晰度按短边分档 + 真实分辨率；竖屏片同档；
        // 没尺寸不显示、不编造；网速与清晰度并排一行。
        var hd = BufferingStats()
        hd.speedBytesPerSecond = 3.2 * 1024 * 1024
        hd.videoWidth = 1920
        hd.videoHeight = 1080
        XCTAssertEqual(hd.clarityLine,
                       "清晰度 1080P（1920×1080）")
        XCTAssertEqual(hd.speedClarityLine,
                       "网速 3.2 MB/s · 清晰度 1080P（1920×1080）")
        var portrait = BufferingStats()
        portrait.videoWidth = 1080
        portrait.videoHeight = 1920
        XCTAssertEqual(portrait.clarityLine,
                       "清晰度 1080P（1080×1920）")
        var uhd = BufferingStats()
        uhd.videoWidth = 3840
        uhd.videoHeight = 2160
        XCTAssertEqual(uhd.clarityLine,
                       "清晰度 4K（3840×2160）")
        var sd = BufferingStats()
        sd.videoWidth = 854
        sd.videoHeight = 480
        XCTAssertEqual(sd.clarityLine,
                       "清晰度 480P（854×480）")
        XCTAssertNil(BufferingStats().clarityLine)
        XCTAssertNil(BufferingStats().speedClarityLine)
        // 外核分次上报合并：后报的进度不冲掉先报的尺寸。
        var sizeOnly = BufferingStats()
        sizeOnly.videoWidth = 1280
        sizeOnly.videoHeight = 720
        var percentOnly = BufferingStats()
        percentOnly.percent = 42
        let merged = sizeOnly.merging(percentOnly)
        XCTAssertEqual(merged.clarityLine,
                       "清晰度 720P（1280×720）")
        XCTAssertEqual(merged.percent, 42)
        // 字节格式化三档。
        XCTAssertEqual(BufferingStats.formatBytes(512 * 1024),
                       "512 KB")
        XCTAssertEqual(BufferingStats.formatBytes(
            1.5 * 1024 * 1024 * 1024), "1.50 GB")
        // VLC 进度两标度归一，越界丢弃。
        XCTAssertEqual(BufferingStats.normalizedPercent(0.42) ?? -1,
                       42, accuracy: 0.001)
        XCTAssertEqual(BufferingStats.normalizedPercent(42), 42)
        XCTAssertNil(BufferingStats.normalizedPercent(420))
        XCTAssertNil(BufferingStats.normalizedPercent(-1))
        // 网卡采样算速：1 秒涨 2MB = 2MB/s；
        // 计数变小（回绕）不算，间隔太短不算。
        let t0 = Date()
        XCTAssertEqual(InterfaceTraffic.speed(
            previousBytes: 1_000_000, previousAt: t0,
            currentBytes: 1_000_000 + 2 * 1024 * 1024,
            currentAt: t0.addingTimeInterval(1)),
            Double(2 * 1024 * 1024))
        XCTAssertNil(InterfaceTraffic.speed(
            previousBytes: 5_000_000, previousAt: t0,
            currentBytes: 100,
            currentAt: t0.addingTimeInterval(1)))
        XCTAssertNil(InterfaceTraffic.speed(
            previousBytes: 0, previousAt: t0,
            currentBytes: 1000,
            currentAt: t0.addingTimeInterval(0.2)))
    }

    func testPlaybackWatchdog() {
        // 首帧超时：8 秒不出画面就换核；出过画面 15 秒。
        XCTAssertFalse(PlaybackWatchdog.bufferingTimedOut(
            elapsed: 7.9, hasStartedPlayback: false, isLive: false))
        XCTAssertTrue(PlaybackWatchdog.bufferingTimedOut(
            elapsed: 8, hasStartedPlayback: false, isLive: false))
        XCTAssertTrue(PlaybackWatchdog.bufferingTimedOut(
            elapsed: 8, hasStartedPlayback: false, isLive: true))
        XCTAssertFalse(PlaybackWatchdog.bufferingTimedOut(
            elapsed: 14.9, hasStartedPlayback: true, isLive: false))
        XCTAssertTrue(PlaybackWatchdog.bufferingTimedOut(
            elapsed: 15, hasStartedPlayback: true, isLive: false))
        // 进度冻结：播到一半冻住 10 秒算卡死；
        // 暂停/拖进度/接近片尾/还没出画面都不算。
        XCTAssertFalse(PlaybackWatchdog.progressFrozen(
            secondsSinceAdvance: 9.9, hasStartedPlayback: true,
            userPaused: false, isScrubbing: false,
            position: 120, duration: 3600, isLive: false))
        XCTAssertTrue(PlaybackWatchdog.progressFrozen(
            secondsSinceAdvance: 10, hasStartedPlayback: true,
            userPaused: false, isScrubbing: false,
            position: 120, duration: 3600, isLive: false))
        XCTAssertFalse(PlaybackWatchdog.progressFrozen(
            secondsSinceAdvance: 60, hasStartedPlayback: true,
            userPaused: true, isScrubbing: false,
            position: 120, duration: 3600, isLive: false))
        XCTAssertFalse(PlaybackWatchdog.progressFrozen(
            secondsSinceAdvance: 60, hasStartedPlayback: true,
            userPaused: false, isScrubbing: true,
            position: 120, duration: 3600, isLive: false))
        XCTAssertFalse(PlaybackWatchdog.progressFrozen(
            secondsSinceAdvance: 60, hasStartedPlayback: true,
            userPaused: false, isScrubbing: false,
            position: 3599, duration: 3600, isLive: false))
        XCTAssertFalse(PlaybackWatchdog.progressFrozen(
            secondsSinceAdvance: 60, hasStartedPlayback: false,
            userPaused: false, isScrubbing: false,
            position: 0, duration: 0, isLive: false))
        XCTAssertTrue(PlaybackWatchdog.progressFrozen(
            secondsSinceAdvance: 10, hasStartedPlayback: true,
            userPaused: false, isScrubbing: false,
            position: 0, duration: 0, isLive: true))
        // 真实推进只认超过最高点：冻住时位置来回抖
        // （18.0↔18.4）不算推进，看门狗照样到点。
        XCTAssertTrue(PlaybackWatchdog.isRealAdvance(
            position: 18.3, highWaterMark: 18.0))
        XCTAssertFalse(PlaybackWatchdog.isRealAdvance(
            position: 18.1, highWaterMark: 18.0))
        XCTAssertFalse(PlaybackWatchdog.isRealAdvance(
            position: 18.0, highWaterMark: 18.4))
        // 重连计数要顺播过恢复点 20 秒才清：只前进
        // 一两秒又冻住不清，免无限同核重连不换核。
        XCTAssertFalse(PlaybackWatchdog.shouldClearRecovery(
            position: 20, recoveryPosition: 18))
        XCTAssertTrue(PlaybackWatchdog.shouldClearRecovery(
            position: 38, recoveryPosition: 18))
        XCTAssertTrue(PlaybackWatchdog.shouldClearRecovery(
            position: 5, recoveryPosition: 0))
        // 首帧硬超时不看 isBuffering：内核误报不缓冲
        // 也必须自救；出过画面后不走这条。
        XCTAssertFalse(PlaybackWatchdog.noFrameTimedOut(
            secondsSinceAdvance: 7.9,
            hasStartedPlayback: false, isLive: false))
        XCTAssertTrue(PlaybackWatchdog.noFrameTimedOut(
            secondsSinceAdvance: 8,
            hasStartedPlayback: false, isLive: false))
        XCTAssertTrue(PlaybackWatchdog.noFrameTimedOut(
            secondsSinceAdvance: 8,
            hasStartedPlayback: false, isLive: true))
        XCTAssertFalse(PlaybackWatchdog.noFrameTimedOut(
            secondsSinceAdvance: 60,
            hasStartedPlayback: true, isLive: false))
        // 首帧超时按网速伸缩：没数据 5 秒早换，
        // 数据在走给 10 秒封顶（旧 14 秒×两核×
        // 四线等太久），没测到按 8 秒。已下载
        // 2MB 还不出画 8 秒就换，不按高网速续命。
        XCTAssertTrue(PlaybackWatchdog.noFrameTimedOut(
            secondsSinceAdvance: 5,
            hasStartedPlayback: false, isLive: false,
            speedBytesPerSecond: 9_000))
        XCTAssertFalse(PlaybackWatchdog.noFrameTimedOut(
            secondsSinceAdvance: 8,
            hasStartedPlayback: false, isLive: false,
            speedBytesPerSecond: 515_000))
        XCTAssertTrue(PlaybackWatchdog.noFrameTimedOut(
            secondsSinceAdvance: 10,
            hasStartedPlayback: false, isLive: false,
            speedBytesPerSecond: 515_000))
        XCTAssertTrue(PlaybackWatchdog.noFrameTimedOut(
            secondsSinceAdvance: 8,
            hasStartedPlayback: false, isLive: false,
            speedBytesPerSecond: 515_000,
            loadedBytes: 5_100_000))
        // 有资源在下不换核（真机 128KB/s、已加载
        // 1.8MB 没起播被 6 秒截止换核）：下载刚
        // 涨过就延长等待，停滞才救，封顶到顶救。
        XCTAssertTrue(PlaybackWatchdog
            .shouldDeferForDownload(
                elapsed: 20,
                secondsSinceDownloadAdvance: 1,
                hasStartedPlayback: false))
        XCTAssertFalse(PlaybackWatchdog
            .shouldDeferForDownload(
                elapsed: 20,
                secondsSinceDownloadAdvance: 10,
                hasStartedPlayback: false))
        XCTAssertFalse(PlaybackWatchdog
            .shouldDeferForDownload(
                elapsed: 60,
                secondsSinceDownloadAdvance: 1,
                hasStartedPlayback: false))
        XCTAssertTrue(PlaybackWatchdog
            .shouldDeferForDownload(
                elapsed: 80,
                secondsSinceDownloadAdvance: 2,
                hasStartedPlayback: true))
        XCTAssertFalse(PlaybackWatchdog
            .shouldDeferForDownload(
                elapsed: 90,
                secondsSinceDownloadAdvance: 1,
                hasStartedPlayback: true))
        // 死线判定（真机 8KB/s、已加载 155KB）：
        // 换核救不了网络，直接换线；已下够 1MB
        // 还不出画是解码问题，不判死线照常换核；
        // 没测到网速不乱判。
        XCTAssertTrue(PlaybackWatchdog.isDeadLine(
            speedBytesPerSecond: 8_000,
            loadedBytes: 155_000))
        XCTAssertFalse(PlaybackWatchdog.isDeadLine(
            speedBytesPerSecond: 8_000,
            loadedBytes: 2_000_000))
        XCTAssertFalse(PlaybackWatchdog.isDeadLine(
            speedBytesPerSecond: 300_000,
            loadedBytes: 155_000))
        XCTAssertFalse(PlaybackWatchdog.isDeadLine(
            speedBytesPerSecond: nil,
            loadedBytes: 155_000))
        // 点播放恢复：终态必重启；进度冻够 4 秒重启
        // （没出画面/播到一半定格都算）；刚推进过
        // 不重启，免越点越慢。
        XCTAssertTrue(PlaybackResumeLogic.shouldRestart(
            hasStartedPlayback: true, recoveryExhausted: true,
            secondsSinceAdvance: 0))
        XCTAssertTrue(PlaybackResumeLogic.shouldRestart(
            hasStartedPlayback: false, recoveryExhausted: false,
            secondsSinceAdvance: 4))
        XCTAssertFalse(PlaybackResumeLogic.shouldRestart(
            hasStartedPlayback: false, recoveryExhausted: false,
            secondsSinceAdvance: 3.9))
        XCTAssertTrue(PlaybackResumeLogic.shouldRestart(
            hasStartedPlayback: true, recoveryExhausted: false,
            secondsSinceAdvance: 60))
        XCTAssertFalse(PlaybackResumeLogic.shouldRestart(
            hasStartedPlayback: true, recoveryExhausted: false,
            secondsSinceAdvance: 1))
        // 播到一半冻住先原地自救（降档退 2 秒），
        // 不拆播放器重连丢已缓冲：真机网速
        // 1.9MB/s 还卡就是旧重连在重下分片。
        // 只限系统核点播首轮；外核/直播/已试过
        // 一轮都走重连换核。
        XCTAssertTrue(PlaybackWatchdog.shouldRecoverInPlace(
            hasStartedPlayback: true, isLive: false,
            recoveryAttempt: 0, isExternalKernel: false))
        XCTAssertFalse(PlaybackWatchdog.shouldRecoverInPlace(
            hasStartedPlayback: false, isLive: false,
            recoveryAttempt: 0, isExternalKernel: false))
        XCTAssertFalse(PlaybackWatchdog.shouldRecoverInPlace(
            hasStartedPlayback: true, isLive: true,
            recoveryAttempt: 0, isExternalKernel: false))
        XCTAssertFalse(PlaybackWatchdog.shouldRecoverInPlace(
            hasStartedPlayback: true, isLive: false,
            recoveryAttempt: 1, isExternalKernel: false))
        XCTAssertFalse(PlaybackWatchdog.shouldRecoverInPlace(
            hasStartedPlayback: true, isLive: false,
            recoveryAttempt: 0, isExternalKernel: true))
        // VLC 缓冲进度两标度：5 是 5% 还在缓冲，
        // 不是旧写法的「大于 1 就不缓冲」。
        XCTAssertTrue(BufferingStats.isBufferingProgress(5))
        XCTAssertTrue(BufferingStats.isBufferingProgress(0.5))
        XCTAssertFalse(BufferingStats.isBufferingProgress(100))
        XCTAssertFalse(BufferingStats.isBufferingProgress(1))
        XCTAssertTrue(BufferingStats.isBufferingProgress(-1))
    }

    func testRecoveryExhaustedTerminalState() {
        // 自救放弃后进终态：看门狗不再触发、缓冲层
        // 不许被重新点亮，避免无限「继续连接」假卡死；
        // 用户点播放清掉终态后恢复自救。
        XCTAssertTrue(PlaybackWatchdog.shouldAct(
            failureHandled: false, recoveryExhausted: false,
            userPaused: false))
        XCTAssertFalse(PlaybackWatchdog.shouldAct(
            failureHandled: false, recoveryExhausted: true,
            userPaused: false))
        XCTAssertFalse(PlaybackWatchdog.shouldAct(
            failureHandled: true, recoveryExhausted: false,
            userPaused: false))
        XCTAssertFalse(PlaybackWatchdog.shouldAct(
            failureHandled: false, recoveryExhausted: false,
            userPaused: true))
        XCTAssertTrue(PlaybackWatchdog
            .bufferingOverlayAllowed(recoveryExhausted: false))
        XCTAssertFalse(PlaybackWatchdog
            .bufferingOverlayAllowed(recoveryExhausted: true))
        // 三核都试过且重连计数用尽：planner 收尾，
        // 交父级自动换线；计数归零（新线路）则重新
        // 从重连开始，不把旧线失败带到新线。
        let exhausted = KernelFallbackPlanner.nextAction(
            current: .strong, preference: "auto",
            failure: .network,
            attempt: ReconnectPolicy.maxAttempts(isLive: false),
            isLive: false, otherKernelCanPlay: true,
            tried: [.system, .vlc])
        if case .giveUp = exhausted {} else {
            XCTFail("计数保留应直接放弃，实际 \(exhausted)")
        }
        let restarted = KernelFallbackPlanner.nextAction(
            current: .strong, preference: "auto",
            failure: .network, attempt: 0,
            isLive: false, otherKernelCanPlay: true,
            tried: [.system, .vlc])
        if case .reconnect = restarted {} else {
            XCTFail("新线路计数归零应重新重连，实际 \(restarted)")
        }
    }

    func testFourKPlaybackPolicy() {
        // ABR 阶梯逐级升、走完放开。
        XCTAssertEqual(FourKPlaybackPolicy
            .startupStageCap(stage: 0), 1_600_000)
        XCTAssertEqual(FourKPlaybackPolicy
            .startupStageCap(stage: 2), 10_000_000)
        XCTAssertEqual(FourKPlaybackPolicy
            .startupStageCap(stage: 3), 0)
        XCTAssertTrue(FourKPlaybackPolicy
            .shouldAdvanceStartupStage(
                playedSeconds: 9,
                bufferedAheadSeconds: 8))
        XCTAssertFalse(FourKPlaybackPolicy
            .shouldAdvanceStartupStage(
                playedSeconds: 9,
                bufferedAheadSeconds: 3))
        XCTAssertTrue(FourKPlaybackPolicy
            .shouldAdvanceStartupStage(
                playedSeconds: 25,
                bufferedAheadSeconds: nil))
        // 缓冲字节封顶：25Mbps 时秒数被压到
        // 48MiB 以内，低码率不受影响。
        let capped = FourKPlaybackPolicy
            .forwardBufferSeconds(
                baseSeconds: 270, bitrateBps: 25_000_000,
                hasStartedPlayback: true)
        XCTAssertLessThanOrEqual(capped, 15)
        XCTAssertLessThanOrEqual(
            capped * 25_000_000 / 8,
            FourKPlaybackPolicy.maxForwardBufferBytes + 1)
        XCTAssertEqual(FourKPlaybackPolicy
            .forwardBufferSeconds(
                baseSeconds: 30, bitrateBps: 2_000_000,
                hasStartedPlayback: true), 15)
        XCTAssertLessThanOrEqual(FourKPlaybackPolicy
            .forwardBufferSeconds(
                baseSeconds: 30, bitrateBps: 25_000_000,
                hasStartedPlayback: false), 6)
        // 单档 4K 网速评估：400KB/s 撑不起 25Mbps，
        // 未知不判定。
        XCTAssertTrue(FourKPlaybackPolicy
            .singleVariantSpeedInsufficient(
                variantBitrateBps: 25_000_000,
                speedBytesPerSecond: 400_000))
        XCTAssertFalse(FourKPlaybackPolicy
            .singleVariantSpeedInsufficient(
                variantBitrateBps: 25_000_000,
                speedBytesPerSecond: 4_000_000))
        XCTAssertFalse(FourKPlaybackPolicy
            .singleVariantSpeedInsufficient(
                variantBitrateBps: nil,
                speedBytesPerSecond: 400_000))
        XCTAssertTrue(FourKPlaybackPolicy.is4K(
            width: 3840, height: 2160))
        XCTAssertFalse(FourKPlaybackPolicy.is4K(
            width: 1920, height: 1080))
        XCTAssertGreaterThan(FourKPlaybackPolicy
            .megabytesPerMinute(bitrateBps: 25_000_000),
            150)
    }

    func testStallEscalationAndBuffer() {
        let now = Date()
        XCTAssertEqual(StallEscalation.plan(
            stallTimes: [now], isLive: false, now: now).level, 0)
        let lowered = StallEscalation.plan(
            stallTimes: [now, now], isLive: false, now: now)
        XCTAssertEqual(lowered.level, 1)
        XCTAssertGreaterThan(lowered.bitrateCap, 0)
        let severe = StallEscalation.plan(
            stallTimes: Array(repeating: now, count: 6),
            isLive: false, now: now)
        XCTAssertEqual(severe.level, 2)
        XCTAssertLessThan(severe.bitrateCap, lowered.bitrateCap)
        XCTAssertTrue(StallEscalation.shouldRestoreBitrate(
            lastStall: now.addingTimeInterval(-100), now: now))
        XCTAssertFalse(StallEscalation.shouldRestoreBitrate(
            lastStall: now.addingTimeInterval(-10), now: now))
        // 卡顿后加大预缓冲；直播仍比点播小。
        XCTAssertGreaterThan(
            PlaybackBufferPolicy.policy(isLive: false, stallLevel: 1)
                .forwardBufferSeconds,
            PlaybackBufferPolicy.policy(isLive: false, stallLevel: 0)
                .forwardBufferSeconds)
        XCTAssertLessThan(
            PlaybackBufferPolicy.policy(isLive: true, stallLevel: 1)
                .vlcCacheMillis,
            PlaybackBufferPolicy.policy(isLive: false, stallLevel: 1)
                .vlcCacheMillis)
        // 起播先小预缓冲出画，顺播再升回设定值；
        // 直播与卡过不压小。
        XCTAssertLessThanOrEqual(
            PlaybackBufferPolicy.startupForwardBufferSeconds(
                isLive: false, stallLevel: 0), 6)
        XCTAssertEqual(
            PlaybackBufferPolicy.startupForwardBufferSeconds(
                isLive: true, stallLevel: 0),
            PlaybackBufferPolicy.policy(isLive: true, stallLevel: 0)
                .forwardBufferSeconds)
        XCTAssertEqual(
            PlaybackBufferPolicy.startupForwardBufferSeconds(
                isLive: false, stallLevel: 1),
            PlaybackBufferPolicy.policy(isLive: false, stallLevel: 1)
                .forwardBufferSeconds)
        // 出画前卡顿不开 waits、不加大预缓冲
        // （1601 真机慢网停死）；出画后才等缓冲，
        // 前方目标封顶 15 秒不套大值。
        XCTAssertFalse(PlaybackWatchdog.stallWaitsAllowed(
            hasStartedPlayback: false))
        XCTAssertTrue(PlaybackWatchdog.stallWaitsAllowed(
            hasStartedPlayback: true))
        XCTAssertLessThanOrEqual(
            PlaybackWatchdog.stallForwardBufferSeconds(
                isLive: false, stallLevel: 2,
                hasStartedPlayback: false), 6)
        XCTAssertLessThanOrEqual(
            PlaybackWatchdog.stallForwardBufferSeconds(
                isLive: false, stallLevel: 2,
                hasStartedPlayback: true), 15)
        // 首帧硬截止：到点未出画必触发，出画/暂停不触发。
        let deadline = now.addingTimeInterval(10)
        XCTAssertFalse(
            PlaybackWatchdog.firstFrameDeadlineExceeded(
                now: now, deadline: deadline,
                hasStartedPlayback: false, userPaused: false))
        XCTAssertTrue(
            PlaybackWatchdog.firstFrameDeadlineExceeded(
                now: deadline, deadline: deadline,
                hasStartedPlayback: false, userPaused: false))
        XCTAssertFalse(
            PlaybackWatchdog.firstFrameDeadlineExceeded(
                now: deadline, deadline: deadline,
                hasStartedPlayback: true, userPaused: false))
        XCTAssertFalse(
            PlaybackWatchdog.firstFrameDeadlineExceeded(
                now: deadline, deadline: deadline,
                hasStartedPlayback: false, userPaused: true))
        XCTAssertFalse(
            PlaybackWatchdog.firstFrameDeadlineExceeded(
                now: deadline, deadline: nil,
                hasStartedPlayback: false, userPaused: false))
        // 缓冲够却 rate=0 踢播：节流/暂停/已出画不踢。
        XCTAssertTrue(PlaybackWatchdog.shouldKickPlayback(
            hasStartedPlayback: false, userPaused: false,
            bufferedAheadSeconds: 5, rate: 0,
            secondsSinceLastKick: 3))
        XCTAssertFalse(PlaybackWatchdog.shouldKickPlayback(
            hasStartedPlayback: false, userPaused: false,
            bufferedAheadSeconds: 5, rate: 0,
            secondsSinceLastKick: 1))
        XCTAssertFalse(PlaybackWatchdog.shouldKickPlayback(
            hasStartedPlayback: false, userPaused: true,
            bufferedAheadSeconds: 5, rate: 0,
            secondsSinceLastKick: 9))
        XCTAssertFalse(PlaybackWatchdog.shouldKickPlayback(
            hasStartedPlayback: true, userPaused: false,
            bufferedAheadSeconds: 5, rate: 0,
            secondsSinceLastKick: 9))
        XCTAssertFalse(PlaybackWatchdog.shouldKickPlayback(
            hasStartedPlayback: false, userPaused: false,
            bufferedAheadSeconds: 2, rate: 0,
            secondsSinceLastKick: 9))
        XCTAssertFalse(PlaybackWatchdog.shouldKickPlayback(
            hasStartedPlayback: false, userPaused: false,
            bufferedAheadSeconds: 5, rate: 1,
            secondsSinceLastKick: 9))
        // 续播落点 rate=0 不算出画，真播过锚点才算。
        XCTAssertFalse(PlaybackStartedLogic.isRealStart(
            position: 355, anchorSeconds: 354, rate: 0))
        XCTAssertTrue(PlaybackStartedLogic.isRealStart(
            position: 355, anchorSeconds: 354, rate: 1))
    }

    func testSmartKernelFormatsAndStrongSlot() {
        // 三核格式路由：怪格式走 VLC，ASS/杜比视界
        // 走强核（Mac 未链接强核时回退 VLC），
        // 注册表三核齐全、覆盖表如实报 VLC/强核。
        for url in ["https://x.test/a.webm",
                    "https://x.test/a.m2ts",
                    "https://x.test/play?file=a.mkv"] {
            XCTAssertEqual(SmartKernel.decide(
                urlString: url).choice, .vlc, url)
        }
        for url in ["https://x.test/a.mkv?sub=b.ass",
                    "https://x.test/Movie.Dolby.Vision.mkv"] {
            #if os(macOS)
            XCTAssertEqual(SmartKernel.decide(
                urlString: url).choice, .vlc, url)
            #else
            XCTAssertEqual(SmartKernel.decide(
                urlString: url).choice, .strong, url)
            #endif
        }
        #if os(macOS)
        XCTAssertEqual(SmartKernel.decide(
            urlString: "https://x.test/a.mkv",
            preference: "strong").choice, .vlc)
        #else
        XCTAssertEqual(SmartKernel.decide(
            urlString: "https://x.test/a.mkv",
            preference: "strong").choice, .strong)
        #endif
        XCTAssertEqual(SmartKernel.decide(
            urlString: "https://x.test/live.m3u8",
            isLiveHint: true).isLive, true)
        XCTAssertEqual(PlaybackKernelRegistry.all.map(\.id),
                       ["av", "vlc", "strong"])
        // 设置页四项写入的正是选核偏好值：自动按格式，
        // AV 先系统核，VLC / 强核手动指定照常生效。
        XCTAssertEqual(PlaybackKernelRegistry.options.map(\.id),
                       ["auto", "av", "vlc", "strong"])
        XCTAssertEqual(SmartKernel.decide(
            urlString: "https://x.test/a.mkv",
            preference: "auto").choice, .vlc)
        XCTAssertEqual(SmartKernel.decide(
            urlString: "https://x.test/a.mp4",
            preference: "av").choice, .system)
        XCTAssertEqual(SmartKernel.decide(
            urlString: "https://x.test/a.mp4",
            preference: "vlc").choice, .vlc)
        XCTAssertNotNil(PlaybackKernelRegistry
            .descriptor(id: "strong"))
        XCTAssertNotNil(PlaybackKernelRegistry
            .descriptor(id: "vlc"))
        XCTAssertTrue(FormatCoverageTable.summaryText.contains("MKV"))
        XCTAssertTrue(FormatCoverageTable.summaryText
            .contains("VLC / 强核"))
        XCTAssertFalse(FormatCoverageTable.summaryText
            .contains("暂不支持"))
    }

    func testSubtitleOffsetLookup() {
        let cues = [SubtitleCue(start: 10, end: 12, text: "你好"),
                    SubtitleCue(start: 13, end: 15, text: "世界")]
        XCTAssertEqual(SubtitleCueLookup.currentText(
            cues: cues, position: 11, offsetSeconds: 0), "你好")
        // 字幕延后 1 秒：11 秒时正好显示第一句（原 10 秒句）。
        XCTAssertEqual(SubtitleCueLookup.currentText(
            cues: cues, position: 11, offsetSeconds: 1), "你好")
        XCTAssertEqual(SubtitleCueLookup.currentText(
            cues: cues, position: 10.5, offsetSeconds: 1), "")
        // 字幕提前 1 秒：12.5 秒已是第二句。
        XCTAssertEqual(SubtitleCueLookup.currentText(
            cues: cues, position: 12.5, offsetSeconds: -1), "世界")
    }

    func testLiveLineupNumberingMergesLines() {
        let channels = [
            LiveChannel(name: "CCTV-1", group: "央视",
                        urlString: "https://a.example/1.m3u8", logo: nil),
            LiveChannel(name: "湖南卫视", group: "卫视",
                        urlString: "https://a.example/hn.m3u8", logo: nil),
            // 同组同名第二条线路：合并，不占新编号；重复地址去重。
            LiveChannel(name: "CCTV-1", group: "央视",
                        urlString: "https://b.example/1.m3u8", logo: nil),
            LiveChannel(name: "CCTV-1", group: "央视",
                        urlString: "https://a.example/1.m3u8", logo: nil),
            LiveChannel(name: "CCTV-5", group: "央视",
                        urlString: "https://a.example/5.m3u8", logo: nil),
        ]
        let entries = LiveLineup.entries(from: channels)
        XCTAssertEqual(entries.count, 3)
        // 分组名排序（卫视 < 央视），组内保持导入顺序，编号 1 起。
        XCTAssertEqual(entries.map(\.name), ["湖南卫视", "CCTV-1", "CCTV-5"])
        XCTAssertEqual(entries.map(\.number), [1, 2, 3])
        XCTAssertEqual(entries[1].lines,
                       ["https://a.example/1.m3u8",
                        "https://b.example/1.m3u8"])
        XCTAssertEqual(LiveLineup.entry(number: 2, in: entries)?.name,
                       "CCTV-1")
        XCTAssertNil(LiveLineup.entry(number: 0, in: entries))
        XCTAssertNil(LiveLineup.entry(number: 4, in: entries))
        // TXT 多线路格式解析后同样合并。
        let txt = PlaylistParser.parseTXT(
            "央视,#genre#\nCCTV-1,https://a.example/1.m3u8#https://b.example/1.m3u8")
        let txtEntries = LiveLineup.entries(from: txt)
        XCTAssertEqual(txtEntries.count, 1)
        XCTAssertEqual(txtEntries[0].lineCount, 2)
    }

    func testLiveCatchupParsingAndURL() {
        // M3U 回放声明解析：类型/模板/天数，catchup 不能误中
        // catchup-source；没声明的台 catchup 为 nil。
        let m3u = """
        #EXTM3U x-tvg-url="https://epg.example/x.xml"
        #EXTINF:-1 tvg-id="cctv1" group-title="央视" catchup="default" catchup-days="7" catchup-source="https://cdn.example/replay?utc={utc}&duration={duration}",CCTV-1
        https://cdn.example/cctv1.m3u8
        #EXTINF:-1 tvg-id="hn" group-title="卫视",湖南卫视
        https://cdn.example/hn.m3u8
        """
        let channels = PlaylistParser.parseM3U(m3u)
        XCTAssertEqual(channels.count, 2)
        XCTAssertEqual(channels[0].catchup?.type, "default")
        XCTAssertEqual(channels[0].catchup?.days, 7)
        XCTAssertNil(channels[1].catchup)
        let entries = LiveLineup.entries(from: channels)
        XCTAssertTrue(entries.first { $0.name == "CCTV-1" }?
            .supportsCatchup ?? false)
        XCTAssertFalse(entries.first { $0.name == "湖南卫视" }?
            .supportsCatchup ?? true)

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let start = now.addingTimeInterval(-3600)
        // 模板展开 {utc}/{duration}。
        XCTAssertEqual(
            LiveCatchupBuilder.url(
                stream: "https://cdn.example/cctv1.m3u8",
                catchup: channels[0].catchup!,
                start: start, end: now, now: now),
            "https://cdn.example/replay?utc=\(Int(start.timeIntervalSince1970))&duration=3600")
        // append 型后缀拼到直播地址后；playseek 日期模板展开。
        XCTAssertEqual(
            LiveCatchupBuilder.url(
                stream: "https://cdn.example/a.m3u8?token=1",
                catchup: LiveCatchup(
                    type: "append",
                    source: "&playseek={yyyyMMddHHmmss}",
                    days: nil),
                start: start, end: now, now: now)?.hasPrefix(
                    "https://cdn.example/a.m3u8?token=1&playseek=20"),
            true)
        // flussonic 无模板拼法。
        XCTAssertEqual(
            LiveCatchupBuilder.url(
                stream: "https://cdn.example/index.m3u8",
                catchup: LiveCatchup(type: "flussonic",
                                     source: nil, days: 3),
                start: start, end: now, now: now),
            "https://cdn.example/index-\(Int(start.timeIntervalSince1970))-3600.m3u8")
        // 没声明的尝试地址带 playseek 参数。
        XCTAssertTrue(LiveCatchupBuilder.attemptURL(
            stream: "https://cdn.example/hn.m3u8",
            start: start, end: now, now: now)
            .contains("?playseek="))
        // 节目单往期节目：只留已开始的，最新在前。
        let programs = [
            EPGProgram(channel: "cctv1", title: "早间新闻",
                       start: now.addingTimeInterval(-7200),
                       stop: now.addingTimeInterval(-3600)),
            EPGProgram(channel: "cctv1", title: "午间新闻",
                       start: now.addingTimeInterval(-1800),
                       stop: now.addingTimeInterval(1800)),
            EPGProgram(channel: "cctv1", title: "晚间新闻",
                       start: now.addingTimeInterval(3600),
                       stop: now.addingTimeInterval(7200)),
        ]
        XCTAssertEqual(
            EPGParser.pastPrograms(programs, channelIDs: ["cctv1"],
                                   now: now).map(\.title),
            ["午间新闻", "早间新闻"])
    }

    func testLiveSourceSelection() {
        let a = PlaylistRecord(name: "源A", urlString: "https://a.example/x.m3u",
                               channels: [LiveChannel(
                                   name: "CCTV-1", group: "央视",
                                   urlString: "https://a.example/1.m3u8",
                                   logo: nil)])
        let b = PlaylistRecord(name: "源B", urlString: "https://b.example/y.m3u",
                               channels: [LiveChannel(
                                   name: "湖南卫视", group: "卫视",
                                   urlString: "https://b.example/hn.m3u8",
                                   logo: nil)])
        // 没选 = 全部源合并；选了只看那个源；选中的源没了回全部。
        XCTAssertEqual(Store.channels(playlists: [a, b], selectedURL: "").count, 2)
        XCTAssertEqual(Store.channels(playlists: [a, b],
                                      selectedURL: b.urlString).map(\.name),
                       ["湖南卫视"])
        XCTAssertEqual(Store.channels(playlists: [a, b],
                                      selectedURL: "https://gone.example/z.m3u").count, 2)
    }

    func testDigitTuningBuffer() {
        var buffer = DigitTuningBuffer()
        XCTAssertFalse(buffer.append(0, channelCount: 120)) // 前导零拒绝
        XCTAssertTrue(buffer.append(1, channelCount: 120))
        XCTAssertFalse(buffer.isReadyToTune(channelCount: 120))
        XCTAssertTrue(buffer.append(2, channelCount: 120))
        // 12 再加一位可能到 120，未确定，不自动跳。
        XCTAssertFalse(buffer.isReadyToTune(channelCount: 120))
        XCTAssertTrue(buffer.append(0, channelCount: 120))
        XCTAssertEqual(buffer.value, 120)
        XCTAssertTrue(buffer.isReadyToTune(channelCount: 120))
        XCTAssertFalse(buffer.append(1, channelCount: 120)) // 位数已满

        var small = DigitTuningBuffer()
        XCTAssertTrue(small.append(5, channelCount: 9))
        // 共 9 个频道，输 5 已确定，自动跳。
        XCTAssertTrue(small.isReadyToTune(channelCount: 9))
        small.deleteLast()
        XCTAssertNil(small.value)

        var over = DigitTuningBuffer()
        XCTAssertTrue(over.append(2, channelCount: 15))
        // 2x 必然超过 15：第二位拒绝，且 2 本身已确定。
        XCTAssertFalse(over.append(0, channelCount: 15))
        XCTAssertTrue(over.isReadyToTune(channelCount: 15))
    }

    func testLiveAutoSwitchPolicy() {
        // 直播自动换线：策略层允许自动切换与同线
        // 重试（格式不支持除外），控制器已试集合防循环。
        XCTAssertTrue(PlaybackLineLockPolicy.allowsAutoSwitch)
        XCTAssertTrue(PlaybackLineLockPolicy.shouldRetrySameLine(
            failure: .network))
        XCTAssertFalse(PlaybackLineLockPolicy.shouldRetrySameLine(
            failure: .unsupported))
    }
}

extension MuseTests {
    @MainActor
    func testHistoryPendingNotResurrectedAfterClear() {
        let store = Store()
        store.clearHistory()
        var item = VodItem(siteKey: "a", siteName: "源", vodId: "1",
                           title: "测试片")
        item.playURL = "第1集$https://example.com/1.m3u8"
        let episode = Episode(sourceName: "线路1", title: "第1集",
                              urlString: "https://example.com/1.m3u8")
        store.recordProgress(item: item, episode: episode, position: 120)
        XCTAssertEqual(store.history.count, 1)
        store.clearHistory()
        store.flushPendingSaves()
        XCTAssertTrue(store.history.isEmpty,
                      "清空后待记进度不应把旧条目复活")
        // 从头重看清掉旧续播进度。
        store.recordProgress(item: item, episode: episode, position: 120)
        XCTAssertEqual(store.savedPosition(forEpisodeURL: episode.urlString),
                       120)
        store.recordProgress(item: item, episode: episode, position: 2)
        XCTAssertEqual(store.savedPosition(forEpisodeURL: episode.urlString),
                       0)
        store.clearHistory()
    }

    func testAssistantRestartCommand() {
        XCTAssertEqual(AssistantBrain.parse("从头播放", isPlayingNow: true),
                       .playback(.restart))
        XCTAssertEqual(AssistantBrain.parse("回到开头", isPlayingNow: true),
                       .playback(.restart))
    }

    @MainActor
    func testLiveManualAndAutoLineSwitch() {
        let entries = LiveLineup.entries(from: [
            LiveChannel(name: "CCTV-1", group: "央视",
                        urlString: "https://a.example/1.m3u8", logo: nil),
            LiveChannel(name: "CCTV-1", group: "央视",
                        urlString: "https://b.example/1.m3u8", logo: nil),
        ])
        let controller = LivePlaybackController(entries: entries,
                                                startIndex: 0)
        // 起播停在第一条线；亲手换线照常可用。
        XCTAssertEqual(controller.lineIndex, 0)
        controller.switchLineManually(1)
        XCTAssertEqual(controller.lineIndex, 1)
        controller.switchLineManually(0)
        XCTAssertEqual(controller.lineIndex, 0)
        // 自动换线：切到没试过的线路，试完返回 false
        // 不打转；亲手换线/换台重置已试集合后能再自动换。
        XCTAssertTrue(controller.autoSwitchLine())
        XCTAssertEqual(controller.lineIndex, 1)
        XCTAssertFalse(controller.autoSwitchLine())
        XCTAssertEqual(controller.lineIndex, 1)
        controller.switchLineManually(0)
        XCTAssertTrue(controller.autoSwitchLine())
        XCTAssertEqual(controller.lineIndex, 1)
        XCTAssertTrue(controller.tune(number: 1))
        XCTAssertEqual(controller.lineIndex, 0)
        XCTAssertTrue(controller.autoSwitchLine())
        XCTAssertEqual(controller.lineIndex, 1)
    }
}

extension MuseTests {
    func testHistoryProgressPercentUsesRealDuration() {
        let item = VodItem(siteKey: "a", siteName: "源", vodId: "1",
                           title: "测试片")
        var entry = HistoryEntry(item: item, episodeTitle: "第1集",
                                 episodeURL: "https://example.com/1.m3u8",
                                 positionSeconds: 1586, updatedAt: Date(),
                                 durationSeconds: 2478)
        XCTAssertEqual(entry.progressPercentText, "64%")
        // 旧记录没有总时长：不显示百分比，不编造。
        entry.durationSeconds = nil
        XCTAssertNil(entry.progressFraction)
        XCTAssertNil(entry.progressPercentText)
    }

    // 现在播放点海报进页卡死：历史存的是解析后旧
    // 直链（可能过期、没请求头），续播必须找回原集
    // 重新解析。存了线路名只认那条线路，不串线；
    // 旧记录没线路名按集名找；找不到退回旧直链。
    func testHistoryResumeFindsOriginalEpisode() {
        var item = VodItem(siteKey: "a", siteName: "源", vodId: "1",
                           title: "测试片")
        item.playFrom = "线路A$$$线路B"
        item.playURL = "第1集$https://a.example/1"
            + "$$$第1集$https://b.example/1"
        var entry = HistoryEntry(
            item: item, episodeTitle: "第1集",
            episodeURL: "https://cdn.example/old.m3u8?sign=expired",
            positionSeconds: 600, updatedAt: Date())
        // 旧记录：按集名找第一条同名原集。
        XCTAssertEqual(entry.resumeEpisode.urlString,
                       "https://a.example/1")
        XCTAssertTrue(entry.hasOriginalEpisode)
        // 存了线路名：认那条线路的原集，不串到 A。
        entry.sourceName = "线路B"
        XCTAssertEqual(entry.resumeEpisode.sourceName, "线路B")
        XCTAssertEqual(entry.resumeEpisode.urlString,
                       "https://b.example/1")
        // 选集里没有这集：退回旧直链兜底，不编造。
        entry.episodeTitle = "第99集"
        XCTAssertFalse(entry.hasOriginalEpisode)
        XCTAssertEqual(entry.resumeEpisode.urlString,
                       "https://cdn.example/old.m3u8?sign=expired")
    }

    @MainActor
    func testRecordProgressStoresSourceAndHeaders() {
        let store = Store()
        store.clearHistory()
        let item = VodItem(siteKey: "a", siteName: "源", vodId: "1",
                           title: "测试片")
        let episode = Episode(
            sourceName: "线路B", title: "第1集",
            urlString: "https://cdn.example/1.m3u8")
        store.recordProgress(
            item: item, episode: episode, position: 120,
            headers: ["Referer": "https://example.com/"])
        XCTAssertEqual(store.history.first?.sourceName, "线路B")
        XCTAssertEqual(store.history.first?.headers?["Referer"],
                       "https://example.com/")
        store.clearHistory()
    }
}

extension MuseTests {
    func testSpeechProsodyEmotionAndPauses() {
        // 短句合并成一口气说完，不逐句断开重起调（那是播音腔）。
        let plan = SpeechProsodyPlanner.plan(
            "太好了，找到了！今晚想看这部吗？别担心，慢慢来。")
        XCTAssertEqual(plan.count, 1)
        XCTAssertEqual(plan[0].emotion, .excited)
        // 音调贴着原声，不大幅改调（改调最像机器人）。
        XCTAssertLessThan(abs(plan[0].pitch - 1.0), 0.08)
        // 长文本才换气分段，段间有停顿。
        let long = SpeechProsodyPlanner.plan(
            String(repeating: "今晚我们一起看一部轻松的电影吧。", count: 12))
        XCTAssertGreaterThan(long.count, 1)
        XCTAssertGreaterThan(long[1].delayBefore, 0)
        // 安慰句比兴奋句慢、音调低。
        let comfort = SpeechProsodyPlanner.plan("别担心，慢慢来。")
        XCTAssertEqual(comfort[0].emotion, .comfort)
        XCTAssertLessThan(comfort[0].rate, plan[0].rate)
        XCTAssertLessThan(comfort[0].pitch, plan[0].pitch)
    }

    func testSpeechSpokenRewriteAndNeuralProvider() {
        // 客服腔改口语再念。
        let spoken = SpeechProsodyPlanner.spokenText(
            "已为您找到，请稍等。以下是为您推荐的影片。")
        XCTAssertFalse(spoken.contains("您"))
        XCTAssertFalse(spoken.contains("请稍等"))
        XCTAssertTrue(spoken.contains("稍等我一下"))
        // 服务商识别：千问/OpenAI/中转有真人感语音，
        // DeepSeek/Gemini 没有，直接走系统音色不白等。
        XCTAssertEqual(NeuralVoiceProvider.detect(
            endpoint: "https://dashscope.aliyuncs.com/compatible-mode/v1/chat/completions"),
            .qwen)
        XCTAssertEqual(NeuralVoiceProvider.detect(
            endpoint: "https://api.openai.com/v1/chat/completions"),
            .openAIStyle)
        XCTAssertNil(NeuralVoiceProvider.detect(
            endpoint: "https://api.deepseek.com/chat/completions"))
        XCTAssertNil(NeuralVoiceProvider.detect(
            endpoint: "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions"))
        // 语气指令明确压播音腔。
        XCTAssertTrue(NeuralVoiceProvider.instructions(
            style: .natural, emotion: .warm).contains("不要播音腔"))
    }

    func testSpeechNormalizeForReading() {
        let text = SpeechProsodyPlanner.normalize(
            "**《庆余年》** S02E03 好评 92% 😀 [详情](https://example.com)")
        XCTAssertFalse(text.contains("*"))
        XCTAssertFalse(text.contains("http"))
        XCTAssertTrue(text.contains("第2季第3集"))
        XCTAssertTrue(text.contains("百分之92"))
    }

    func testNaturalVoiceEndpointAndStreamingSentences() {
        // Responses 地址也要能拼出语音接口（旧版落回系统音色）。
        XCTAssertEqual(NeuralVoiceProvider.speechEndpoint(
            from: "https://api.openai.com/v1/responses"),
            "https://api.openai.com/v1/audio/speech")
        XCTAssertEqual(NeuralVoiceProvider.speechEndpoint(
            from: "https://api.openai.com/v1/chat/completions"),
            "https://api.openai.com/v1/audio/speech")
        XCTAssertEqual(NeuralVoiceProvider.speechEndpoint(
            from: "https://api.openai.com/v1"),
            "https://api.openai.com/v1/audio/speech")
        // 流式回复：短句攒成一口气再念，不逐句断开重起调；
        // 没说完的尾巴等下一批。
        let (ready, remainder) = SpeechProsodyPlanner.completedSentences(
            "好呀，我找到了。今晚就看这部怎么样？还有")
        XCTAssertEqual(ready.count, 1)
        XCTAssertTrue(ready[0].contains("好呀"))
        XCTAssertTrue(ready[0].contains("怎么样"))
        XCTAssertEqual(remainder, "还有")
        // 感叹号压成句号，系统音色不再突然拔高发尖。
        XCTAssertFalse(SpeechProsodyPlanner.spokenText(
            "太好了！找到了！").contains("！"))
        // 书面符号不念：书名号、括号补充都去掉。
        let spoken = SpeechProsodyPlanner.spokenText(
            "推荐《庆余年》（评分很高）：很好看。")
        XCTAssertFalse(spoken.contains("《"))
        XCTAssertFalse(spoken.contains("评分很高"))
        XCTAssertFalse(spoken.contains("："))
        // 普通回复一口气说完，不逐句断开重起调。
        let plan = SpeechProsodyPlanner.plan(
            String(repeating: "今晚我们一起看一部轻松的电影吧。", count: 6))
        XCTAssertEqual(plan.count, 1)
        XCTAssertEqual(plan[0].pitch, 1.0, accuracy: 0.02)
    }

    func testSpeechStylesDiffer() {
        let gentle = SpeechProsodyPlanner.plan("我在呢。", style: .gentle)
        let lively = SpeechProsodyPlanner.plan("我在呢。", style: .lively)
        XCTAssertLessThan(gentle[0].rate, lively[0].rate)
        XCTAssertLessThan(gentle[0].pitch, lively[0].pitch)
    }

    func testSpeechNumbersAndEmotionHints() {
        // 数字按人话念：时间、集数、小数、时长。
        let spoken = SpeechProsodyPlanner.spokenText(
            "看到 06:20 了，第01集评分 8.5 分，全长 90分钟。")
        XCTAssertTrue(spoken.contains("6分20秒"))
        XCTAssertTrue(spoken.contains("第1集"))
        XCTAssertTrue(spoken.contains("8点5"))
        XCTAssertTrue(spoken.contains("一个半小时"))
        XCTAssertFalse(spoken.contains(":"))
        // 感叹号虽被压平，兴奋情绪不能丢。
        let excited = SpeechProsodyPlanner.plan("这部片子太棒了！")
        XCTAssertEqual(excited[0].emotion, .excited)
        XCTAssertFalse(excited[0].text.contains("！"))
        // 换行列表项之间有停顿，不连成一串。
        let lines = SpeechProsodyPlanner.plan("第一部不错\n第二部也行")
        XCTAssertTrue(lines[0].text.contains("不错。"))
    }

    func testNeuralChunksAndCooldown() {
        // 第一段短先出声，后面段更长保连贯；拼回去不丢字。
        let text = String(
            repeating: "今晚我们一起看一部轻松的电影吧，慢慢看不着急。",
            count: 12)
        let chunks = NeuralVoiceProvider.chunks(text)
        XCTAssertGreaterThan(chunks.count, 1)
        XCTAssertLessThanOrEqual(chunks[0].count, 110)
        XCTAssertEqual(chunks.joined(), text)
        // 密钥问题锁久，网络抖动只短暂退避。
        XCTAssertEqual(NeuralVoiceProvider.cooldownSeconds(
            for: NeuralVoiceError.http(401)), 1800)
        XCTAssertEqual(NeuralVoiceProvider.cooldownSeconds(
            for: NeuralVoiceError.http(503)), 120)
        XCTAssertLessThan(NeuralVoiceProvider.cooldownSeconds(
            for: URLError(.timedOut)), 1800)
    }

    func testVoiceRunErrorMessages() {
        // 「运行」失败要说人话显示在按钮下方，不报英文裸错误。
        XCTAssertTrue(NeuralVoiceError.notConfigured
            .localizedDescription.contains("语音密钥"))
        XCTAssertTrue(NeuralVoiceError.http(401)
            .localizedDescription.contains("密钥"))
        XCTAssertTrue(NeuralVoiceError.http(429)
            .localizedDescription.contains("429"))
    }
}

extension MuseTests {
    func testJarSiteKindAndCleanURL() {
        let site = Site(key: "k", name: "源", type: 3, api: "csp_XBPQ",
                        ext: "{}", jar: "https://example.com/a.jar;md5;abc")
        XCTAssertTrue(site.isJarPlugin)
        XCTAssertTrue(site.isPlugin)
        XCTAssertTrue(site.isSupported)
        XCTAssertEqual(JarPluginEngine.cleanJarURL(site.jar),
                       "https://example.com/a.jar")
        // 顶层 spider 相对路径必须按订阅地址拼完整，
        // 否则发给网关是 ./jar/spider.jar，网关回 502。
        XCTAssertEqual(
            JarPluginEngine.resolvedJarURL(
                "./jar/spider.jar;md5;abc",
                against: "https://example.com/box/dianshi.json"),
            "https://example.com/box/jar/spider.jar")
        XCTAssertEqual(
            JarPluginEngine.resolvedJarURL(
                "https://cdn.example.com/s.jar;md5;abc",
                against: "https://example.com/box/dianshi.json"),
            "https://cdn.example.com/s.jar")
    }

    func testGatewayURLNormalization() {
        // 少写 https:// 也要认，否则填了像没填。
        XCTAssertEqual(
            JarPluginEngine.normalizeGatewayURL(
                " muse-one-gateway.onrender.com\n")?.absoluteString,
            "https://muse-one-gateway.onrender.com/v1/spider/invoke")
        XCTAssertEqual(
            JarPluginEngine.normalizeGatewayURL(
                "https://example.com/")?.absoluteString,
            "https://example.com/v1/spider/invoke")
        XCTAssertEqual(
            JarPluginEngine.normalizeGatewayURL(
                "https://example.com/v1/spider/invoke")?.absoluteString,
            "https://example.com/v1/spider/invoke")
        XCTAssertNil(JarPluginEngine.normalizeGatewayURL(""))
        XCTAssertNil(JarPluginEngine.normalizeGatewayURL("not a url"))
        // 点「确定保存插件网关」后当场检测的健康地址。
        XCTAssertEqual(
            JarPluginEngine.gatewayHealthURL(
                for: JarPluginEngine.normalizeGatewayURL(
                    "muse-one-gateway.onrender.com")!)?.absoluteString,
            "https://muse-one-gateway.onrender.com/health")
    }

    func testConfirmFeedbackKind() {
        // 确定键点下去先转圈，成败当场变绿勾/红叉，
        // 不等返回上一界面才弹窗。
        XCTAssertEqual(
            ConfirmFeedbackKind.kind(busy: true, succeeded: nil),
            .working)
        XCTAssertEqual(
            ConfirmFeedbackKind.kind(busy: true, succeeded: true),
            .working)
        XCTAssertEqual(
            ConfirmFeedbackKind.kind(busy: false, succeeded: true),
            .succeeded)
        XCTAssertEqual(
            ConfirmFeedbackKind.kind(busy: false, succeeded: false),
            .failed)
        XCTAssertEqual(
            ConfirmFeedbackKind.kind(busy: false, succeeded: nil),
            .info)
        XCTAssertEqual(ConfirmFeedbackKind.succeeded.symbol,
                       "checkmark.circle.fill")
        XCTAssertEqual(ConfirmFeedbackKind.failed.symbol,
                       "xmark.circle.fill")
        XCTAssertNil(ConfirmFeedbackKind.working.symbol)
    }

    func testSubscriptionURLNormalization() {
        // 整行「多仓：地址」一起复制也要认，否则点了像没反应。
        XCTAssertEqual(
            Store.normalizedSubscriptionURLString(
                "多仓：https://tvbox.example.com/output/multi.json"),
            "https://tvbox.example.com/output/multi.json")
        XCTAssertEqual(
            Store.normalizedSubscriptionURLString(
                " https://example.com/box.json\n"),
            "https://example.com/box.json")
        XCTAssertEqual(
            Store.normalizedSubscriptionURLString(
                "\"https://example.com/box.json\""),
            "https://example.com/box.json")
        // 少写协议补 https://。
        XCTAssertEqual(
            Store.normalizedSubscriptionURLString(
                "example.com/box.json"),
            "https://example.com/box.json")
        XCTAssertEqual(
            Store.normalizedSubscriptionURLString("  \n"), "")
    }

    func testXBPQCategoriesAndURL() {
        let rule = ["分类": "电影$1#剧集$2",
                    "分类url": "https://example.com/vod/{cateId}-{catePg}.html"]
        let categories = XBPQRuleEngine.parseCategories(rule)
        XCTAssertEqual(categories.map(\.name), ["电影", "剧集"])
        XCTAssertEqual(
            XBPQRuleEngine.categoryURL(rule: rule, categoryId: "2", page: 3),
            "https://example.com/vod/2-3.html")
        let haikuo = ["分类": "电影&剧集", "分类值": "10&20"]
        XCTAssertEqual(XBPQRuleEngine.parseCategories(haikuo).map(\.id),
                       ["10", "20"])
    }

    func testXBPQCutAndBlocks() {
        let html = """
        <div class="item"><a href="/vod/1.html" title="片一">\
        <img data-original="/p1.jpg"><span class="pic-text">HD</span></a></div>
        <div class="item"><a href="/vod/2.html" title="片二">\
        <img data-original="/p2.jpg"></a></div>
        """
        let rule = ["数组": "class=\"item\"&&</div>",
                    "标题": "title=\"&&\"", "链接": "href=\"&&\"",
                    "图片": "data-original=\"&&\""]
        let items = XBPQRuleEngine.extractItems(
            html: html, rule: rule,
            pageURL: "https://example.com/list.html",
            context: "电影", search: false)
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[0]["vod_name"] as? String, "片一")
        XCTAssertEqual(items[0]["vod_id"] as? String,
                       "https://example.com/vod/1.html")
        XCTAssertEqual(items[0]["vod_pic"] as? String,
                       "https://example.com/p1.jpg")
    }

    func testXBPQEpisodesAndSniff() {
        let html = """
        <a href="/play/1-1.html">第1集</a><a href="/play/1-2.html">第2集</a>
        """
        let episodes = XBPQRuleEngine.extractEpisodes(
            html, rule: [:], pageURL: "https://example.com/vod/1.html")
        XCTAssertEqual(episodes.count, 2)
        XCTAssertTrue(episodes[0].hasPrefix("第1集$https://"))
        XCTAssertEqual(
            XBPQRuleEngine.sniffMediaURL(
                #"{"url":"https:\/\/cdn.example.com\/a.m3u8"}"#),
            "https://cdn.example.com/a.m3u8")
    }

    func testAppAPIBaseNormalize() {
        XCTAssertEqual(
            JarPluginEngine.normalizeAppBase("https://example.com/api.php/app/"),
            "https://example.com/api.php/app/video")
        let site = Site(key: "k", name: "源", type: 3, api: "csp_AppYs",
                        ext: "https://example.com/api.php/app/")
        XCTAssertEqual(JarPluginEngine.appAPIBase(site: site,
                                                  className: "AppYs"),
                       "https://example.com/api.php/app/video")
    }

    @MainActor
    func testPinSitesAndWarehouses() {
        let store = Store()
        let a = Site(key: "pin-a", name: "甲", type: 1, api: "https://a.example.com/")
        let b = Site(key: "pin-b", name: "乙", type: 1, api: "https://b.example.com/")
        let c = Site(key: "pin-c", name: "丙", type: 1, api: "https://c.example.com/")
        store.pinnedSiteKeys = []
        store.togglePin(site: c)
        store.togglePin(site: a)
        XCTAssertTrue(store.isPinned(site: a))
        // 后置顶的排更前，其余保持原顺序。
        XCTAssertEqual(store.pinnedFirst([a, b, c]).map(\.key),
                       ["pin-a", "pin-c", "pin-b"])
        store.togglePin(site: a)
        XCTAssertFalse(store.isPinned(site: a))
        XCTAssertEqual(store.pinnedFirst([a, b, c]).map(\.key),
                       ["pin-c", "pin-a", "pin-b"])
        // 源页顶部海报墙只露置顶源：按置顶先后，订阅里
        // 已不存在的置顶 key 自动过滤。
        store.subscriptions = [SubscriptionRecord(
            name: "仓", urlString: "https://w.example.com/x.json",
            sites: [a, b, c], lives: [])]
        store.togglePin(site: b)
        store.pinnedSiteKeys.append("pin-gone")
        XCTAssertEqual(store.pinnedSites.map(\.key),
                       ["pin-b", "pin-c"])
        XCTAssertEqual(store.warehouseName(forSiteKey: "pin-b"), "仓")
        store.subscriptions = []
        store.pinnedSiteKeys = []
        let w1 = SubscriptionRecord(name: "仓一", urlString: "https://w1.example.com/x.json",
                                    sites: [], lives: [])
        let w2 = SubscriptionRecord(name: "仓二", urlString: "https://w2.example.com/x.json",
                                    sites: [], lives: [])
        store.subscriptions = [w1, w2]
        store.pinnedWarehouseURLs = []
        store.togglePin(warehouse: w2)
        XCTAssertEqual(store.subscriptionsPinnedFirst.map(\.name), ["仓二", "仓一"])
        // 左滑删除仓：订阅、仓置顶、只属于该仓的置顶源
        // 一起清掉；同源在别的仓还有则保留置顶。
        let shared = Site(key: "pin-shared", name: "共", type: 1,
                          api: "https://s.example.com/")
        let w3 = SubscriptionRecord(
            name: "仓三", urlString: "https://w3.example.com/x.json",
            sites: [a, shared], lives: [])
        let w4 = SubscriptionRecord(
            name: "仓四", urlString: "https://w4.example.com/x.json",
            sites: [shared], lives: [])
        store.subscriptions = [w3, w4]
        store.pinnedSiteKeys = ["pin-a", "pin-shared"]
        store.togglePin(warehouse: w3)
        store.removeWarehouse(w3)
        XCTAssertEqual(store.subscriptions.map(\.name), ["仓四"])
        XCTAssertFalse(store.isPinned(warehouse: w3))
        XCTAssertEqual(store.pinnedSiteKeys, ["pin-shared"])
        store.pinnedWarehouseURLs = []
        store.pinnedSiteKeys = []
        store.subscriptions = []
    }

    @MainActor
    func testWarehouseSourceLongPressMenu() async {
        // 每个仓、每个源长按都是同一套四项，顺序固定：
        // 置顶、源测试、刷新、删除，不许漏项或乱序。
        XCTAssertEqual(WarehouseSourceMenuAction.allCases,
                       [.pin, .test, .refresh, .delete])
        XCTAssertEqual(
            WarehouseSourceMenuAction.allCases.map {
                $0.title(pinned: false)
            },
            ["置顶", "源测试", "刷新", "删除"])
        XCTAssertEqual(
            WarehouseSourceMenuAction.pin.title(pinned: true),
            "取消置顶")
        XCTAssertEqual(
            WarehouseSourceMenuAction.refresh.title(
                pinned: false, refreshing: true),
            "刷新中…")
        let store = Store()
        let a = Site(key: "menu-a", name: "甲", type: 1,
                     api: "https://a.example.com/")
        let b = Site(key: "menu-b", name: "乙", type: 1,
                     api: "https://b.example.com/")
        let w1 = SubscriptionRecord(
            name: "仓一", urlString: "https://w1.example.com/x.json",
            sites: [a], lives: [])
        let w2 = SubscriptionRecord(
            name: "仓二", urlString: "https://w2.example.com/x.json",
            sites: [a, b], lives: [])
        store.hiddenSiteKeys = []
        store.pinnedSiteKeys = []
        store.subscriptions = [w1, w2]
        // 源刷新认靠前的仓（和搜索去重一致）。
        XCTAssertEqual(
            store.warehouse(containingSiteKey: "menu-a")?.name,
            "仓一")
        XCTAssertEqual(
            store.warehouse(containingSiteKey: "menu-b")?.name,
            "仓二")
        // 长按源删除 = 隐藏 + 取消置顶，allSites 不再出现，
        // rawAllSites 还在（管理里可恢复）。
        store.togglePin(site: a)
        store.deleteSite(a)
        XCTAssertFalse(store.isPinned(site: a))
        XCTAssertTrue(store.isHidden(site: a))
        XCTAssertEqual(store.allSites.map(\.key), ["menu-b"])
        XCTAssertEqual(store.rawAllSites.map(\.key),
                       ["menu-a", "menu-b"])
        // 每个源自己的隐藏键：再点显示、再点隐藏，
        // 只动这一个源，别的源不受影响。
        store.toggleHidden(site: a)
        XCTAssertFalse(store.isHidden(site: a))
        XCTAssertFalse(store.isHidden(site: b))
        XCTAssertEqual(store.allSites.map(\.key),
                       ["menu-a", "menu-b"])
        store.toggleHidden(site: a)
        XCTAssertTrue(store.isHidden(site: a))
        XCTAssertFalse(store.isHidden(site: b))
        XCTAssertEqual(store.allSites.map(\.key), ["menu-b"])
        // 没订阅地址的仓刷新直接报错，不假装刷好了。
        let local = SubscriptionRecord(
            name: "本地", urlString: "muse://sample",
            sites: [b], lives: [])
        do {
            _ = try await store.refreshWarehouse(local)
            XCTFail("无地址仓刷新应抛错")
        } catch {
            XCTAssertTrue(error.localizedDescription
                .contains("没有可刷新的订阅地址"))
        }
        store.subscriptions = []
        store.hiddenSiteKeys = []
        store.pinnedSiteKeys = []
    }

    func testWarehouseMorePolicy() {
        // 满一屏 + 更多：先只列一屏，下面加「更多」，
        // 点一次加载全部。
        // iPad 横屏全部订阅源：4 列 × 3 行 = 12。
        XCTAssertEqual(
            WarehouseMorePolicy.pageSize(
                viewportWidth: 1148, viewportHeight: 740,
                minCardWidth: 248, reservedHeight: 32), 12)
        // 手机全部订阅源：2 列 × 5 行 = 10。
        XCTAssertEqual(
            WarehouseMorePolicy.pageSize(
                viewportWidth: 358, viewportHeight: 750,
                minCardWidth: 160, reservedHeight: 32), 10)
        // 设置页上方添加框占高，一屏只剩 4 列 × 2 行 = 8。
        XCTAssertEqual(
            WarehouseMorePolicy.pageSize(
                viewportWidth: 1120, viewportHeight: 740,
                minCardWidth: 248, reservedHeight: 320), 8)
        // 40 个仓：一屏 12，还剩 28；点一次「更多」
        // 加载全部，列完下面变「收起」不再有「更多」。
        XCTAssertEqual(
            WarehouseMorePolicy.visibleCount(
                total: 40, expanded: false, pageSize: 12), 12)
        XCTAssertTrue(
            WarehouseMorePolicy.hasMore(
                total: 40, expanded: false, pageSize: 12))
        XCTAssertEqual(
            WarehouseMorePolicy.remainingCount(
                total: 40, expanded: false, pageSize: 12), 28)
        XCTAssertEqual(
            WarehouseMorePolicy.visibleCount(
                total: 40, expanded: true, pageSize: 12), 40)
        XCTAssertFalse(
            WarehouseMorePolicy.hasMore(
                total: 40, expanded: true, pageSize: 12))
        XCTAssertEqual(
            WarehouseMorePolicy.remainingCount(
                total: 40, expanded: true, pageSize: 12), 0)
        // 仓少于一屏：全列出来，不加「更多」。
        XCTAssertEqual(
            WarehouseMorePolicy.visibleCount(
                total: 8, expanded: false, pageSize: 12), 8)
        XCTAssertFalse(
            WarehouseMorePolicy.hasMore(
                total: 8, expanded: false, pageSize: 12))
    }

    func testRecentVisitHighlight() {
        // 返回高亮 6 秒：刚记下有效，过时/未来时间无效。
        let marked = Date(timeIntervalSince1970: 1000)
        XCTAssertTrue(RecentVisitHighlight.isActive(
            markedAt: marked,
            now: marked.addingTimeInterval(0)))
        XCTAssertTrue(RecentVisitHighlight.isActive(
            markedAt: marked,
            now: marked.addingTimeInterval(5.9)))
        XCTAssertFalse(RecentVisitHighlight.isActive(
            markedAt: marked,
            now: marked.addingTimeInterval(6)))
        XCTAssertFalse(RecentVisitHighlight.isActive(
            markedAt: marked,
            now: marked.addingTimeInterval(-1)))
        XCTAssertEqual(RecentVisitHighlight.remainingSeconds(
            markedAt: marked,
            now: marked.addingTimeInterval(4)), 2, accuracy: 0.001)
        XCTAssertEqual(RecentVisitHighlight.remainingSeconds(
            markedAt: marked,
            now: marked.addingTimeInterval(99)), 0, accuracy: 0.001)
        // 目标仓在「更多」后面要先展开才滚得到。
        XCTAssertFalse(RecentVisitHighlight.needsExpansion(
            index: 3, visibleCount: 10))
        XCTAssertTrue(RecentVisitHighlight.needsExpansion(
            index: 10, visibleCount: 10))
        XCTAssertTrue(RecentVisitHighlight.needsExpansion(
            index: 25, visibleCount: 10))
    }

    func testSourceManagement() {
        let store = Store()
        let a = Site(key: "mg-a", name: "甲", type: 1, api: "https://a.example.com/")
        let b = Site(key: "mg-b", name: "乙", type: 1, api: "https://b.example.com/")
        let c = Site(key: "mg-c", name: "丙", type: 1, api: "https://c.example.com/")
        let w1 = SubscriptionRecord(name: "仓一", urlString: "https://w1.example.com/x.json",
                                    sites: [a, b], lives: [])
        let w2 = SubscriptionRecord(name: "仓二", urlString: "https://w2.example.com/x.json",
                                    sites: [c], lives: [])
        store.hiddenSiteKeys = []
        store.disabledWarehouseURLs = []
        store.siteGroups = []
        store.customSearchOrder = false
        store.searchOrderKeys = []
        store.pinnedSiteKeys = []
        store.subscriptions = [w1, w2]
        // 隐藏源：allSites 不出现，rawAllSites 还在，可恢复。
        store.setHidden(true, site: b)
        XCTAssertEqual(store.allSites.map(\.key), ["mg-a", "mg-c"])
        XCTAssertEqual(store.rawAllSites.map(\.key), ["mg-a", "mg-b", "mg-c"])
        store.setHidden(false, site: b)
        // 关仓（仓卡开关键走同一份状态）：整仓源不参与，
        // 开关状态读得回来，开回恢复；重复关不叠加记录。
        XCTAssertTrue(store.isEnabled(warehouse: w2))
        store.setEnabled(false, warehouse: w2)
        store.setEnabled(false, warehouse: w2)
        XCTAssertFalse(store.isEnabled(warehouse: w2))
        XCTAssertEqual(store.disabledWarehouseURLs.count, 1)
        XCTAssertEqual(store.allSites.map(\.key), ["mg-a", "mg-b"])
        store.setEnabled(true, warehouse: w2)
        XCTAssertTrue(store.isEnabled(warehouse: w2))
        // 分组：只存 key，隐藏的源不显示在分组里。
        let group = store.createGroup(name: "常用")
        store.setGroupSites(group, keys: ["mg-c", "mg-a", "mg-gone"])
        XCTAssertEqual(store.sites(in: store.siteGroups[0]).map(\.key),
                       ["mg-c", "mg-a"])
        // 自定义搜索顺序：排前的先搜。
        store.searchOrderKeys = ["mg-c", "mg-a", "mg-b"]
        store.customSearchOrder = true
        XCTAssertEqual(store.supportedSites.map(\.key),
                       ["mg-c", "mg-a", "mg-b"])
        store.moveSearchOrder(fromOffsets: IndexSet(integer: 2), toOffset: 0)
        XCTAssertEqual(store.searchOrderKeys, ["mg-b", "mg-c", "mg-a"])
        // 批量移除。
        store.removeWarehouses(ids: [w1.id])
        XCTAssertEqual(store.subscriptions.map(\.name), ["仓二"])
        store.subscriptions = []
        store.siteGroups = []
        store.customSearchOrder = false
        store.searchOrderKeys = []
        store.hiddenSiteKeys = []
        store.disabledWarehouseURLs = []
    }

    func testTMDBCategories() {
        // 全部/电影/剧集走 trending，题材走 discover 按 genre。
        XCTAssertTrue(DiscoverFeed.tmdbURL(
            category: "all", key: "k", page: 2)
            .contains("/trending/all/week?"))
        XCTAssertTrue(DiscoverFeed.tmdbURL(
            category: "movie", key: "k", page: 1)
            .contains("/trending/movie/week?"))
        XCTAssertTrue(DiscoverFeed.tmdbURL(
            category: "tv", key: "k", page: 1)
            .contains("/trending/tv/week?"))
        let action = DiscoverFeed.tmdbURL(
            category: "28", key: "k", page: 3)
        XCTAssertTrue(action.contains("/discover/movie?"))
        XCTAssertTrue(action.contains("with_genres=28"))
        XCTAssertTrue(action.contains("page=3"))
        // 平台分类走 discover/tv 按 network，演员作品
        // 走 with_cast（电影/剧集各一份）。
        let netflix = DiscoverFeed.tmdbURL(
            category: "network:213", key: "k", page: 2)
        XCTAssertTrue(netflix.contains("/discover/tv?"))
        XCTAssertTrue(netflix.contains("with_networks=213"))
        XCTAssertTrue(netflix.contains("page=2"))
        XCTAssertTrue(DiscoverFeed.tmdbURL(
            category: "cast-movie:287", key: "k", page: 1)
            .contains("with_cast=287"))
        XCTAssertTrue(DiscoverFeed.tmdbURL(
            category: "cast-tv:287", key: "k", page: 1)
            .contains("/discover/tv?"))
        for label in ["Netflix", "Disney+", "Apple TV+",
                      "HBO", "Prime Video", "tvN"] {
            XCTAssertTrue(DiscoverFeed.tmdbCategories
                .contains { $0.label == label }, label)
        }
        XCTAssertEqual(DiscoverFeed.tmdbCategoryLabel("28"), "动作")
        XCTAssertEqual(DiscoverFeed.tmdbCategoryLabel("tv"), "剧集")
        XCTAssertEqual(Set(DiscoverFeed.tmdbCategories.map(\.id)).count,
                       DiscoverFeed.tmdbCategories.count)
        // 分类横排：豆瓣/TMDB 每类一行，id 不重复。
        XCTAssertEqual(
            Set(DiscoverFeed.doubanCategories.map(\.id)).count,
            DiscoverFeed.doubanCategories.count)
        XCTAssertTrue(DiscoverFeed.doubanCategories
            .contains { $0.label == "韩剧" && $0.type == "tv" })
        XCTAssertFalse(DiscoverFeed.tmdbRowCategories.isEmpty)
        XCTAssertTrue(DiscoverFeed.tmdbRowCategories.allSatisfy {
            DiscoverFeed.tmdbCategories.map(\.id).contains($0.id)
        })
        // 分类海报排：豆瓣 20 类、TMDB 全部题材，
        // 每类一排往下排，不只露一排推荐。
        XCTAssertGreaterThanOrEqual(
            DiscoverFeed.doubanCategories.count, 20)
        XCTAssertEqual(DiscoverFeed.tmdbRowCategories.count,
                       DiscoverFeed.tmdbCategories.count)
        for label in ["国产剧", "英剧", "韩国电影",
                      "日本电影", "恐怖", "纪录片"] {
            XCTAssertTrue(DiscoverFeed.doubanCategories
                .contains { $0.label == label }, label)
        }
    }

    func testDiscoverCategoryPageLayout() {
        // 点分类进海报墙页：列数随窗口自适应，
        // iPad 横屏 7 列、竖屏 5 列、手机竖屏 3 列。
        XCTAssertEqual(DiscoverCategoryLayout.columns(
            width: 1180, isPad: true), 7)
        XCTAssertEqual(DiscoverCategoryLayout.columns(
            width: 820, isPad: true), 5)
        XCTAssertEqual(DiscoverCategoryLayout.columns(
            width: 393, isPad: false), 3)
        XCTAssertEqual(DiscoverCategoryLayout.columns(
            width: 0, isPad: true), 5)
        // 竖/横/大三种版式列数各自自适应。
        XCTAssertEqual(DiscoverCategoryLayout.columns(
            width: 1180, isPad: true, layout: .landscape), 3)
        XCTAssertEqual(DiscoverCategoryLayout.columns(
            width: 393, isPad: false, layout: .landscape), 1)
        XCTAssertEqual(DiscoverCategoryLayout.columns(
            width: 1180, isPad: true, layout: .large), 5)
        XCTAssertEqual(DiscoverCategoryLayout.columns(
            width: 393, isPad: false, layout: .large), 2)
        XCTAssertEqual(
            DiscoverCategoryLayout.allCases.map(\.label),
            ["横竖混合", "竖海报", "横海报", "大海报"])
        // 横竖混合默认版式：列数自适应，卡片朝向
        // 与高宽比六张一轮，有横有竖、有大有小。
        XCTAssertEqual(DiscoverCategoryLayout.columns(
            width: 1180, isPad: true, layout: .mixed), 5)
        XCTAssertEqual(DiscoverCategoryLayout.columns(
            width: 820, isPad: true, layout: .mixed), 4)
        XCTAssertEqual(DiscoverCategoryLayout.columns(
            width: 393, isPad: false, layout: .mixed), 2)
        let mixedSpecs = (0..<6).map {
            DiscoverCategoryLayout.mixedCardSpec(index: $0)
        }
        XCTAssertTrue(mixedSpecs.contains { $0.isLandscape })
        XCTAssertTrue(mixedSpecs.contains { !$0.isLandscape })
        XCTAssertGreaterThan(
            Set(mixedSpecs.map(\.heightRatio)).count, 3)
        // 货架节奏轮换：六种样式里横竖都有，
        // 尺寸有大有小，混合排同一排横竖交替。
        let styles = (0..<6).map { DiscoverShelfStyle.at($0) }
        XCTAssertEqual(Set(styles.map { "\($0)" }).count, 6)
        let shelfSpecs = styles.map {
            $0.cardSpec(isPad: true, itemIndex: 0)
        }
        XCTAssertTrue(shelfSpecs.contains { $0.isLandscape })
        XCTAssertTrue(shelfSpecs.contains { !$0.isLandscape })
        XCTAssertGreaterThan(
            Set(shelfSpecs.map(\.size.width)).count, 3)
        let mixedRow = (0..<5).map {
            DiscoverShelfStyle.mixed.cardSpec(
                isPad: true, itemIndex: $0)
        }
        XCTAssertTrue(mixedRow.contains { $0.isLandscape })
        XCTAssertTrue(mixedRow.contains { !$0.isLandscape })
        XCTAssertGreaterThan(
            Set(mixedRow.map(\.size.height)).count, 3)
        // 路由带数据源：同 id 不同源不串页。
        XCTAssertNotEqual(
            DiscoverCategoryRoute(
                id: "tv-kr", label: "韩剧", source: "douban"),
            DiscoverCategoryRoute(
                id: "tv-kr", label: "韩剧", source: "tmdb"))
    }

    func testPosterWallCustomization() {
        var settings = PosterWallSettings()
        settings.itemsPerRow = 12
        settings.hidden = ["douban:tv-jp"]
        settings.renamed = ["douban:movie-hot": "我爱看的"]
        settings.custom = [PosterWallCustomCategory(
            id: "custom-1", name: "港剧", source: "douban",
            kind: "doubanTV", value: "港剧")]
        settings.order = ["douban:custom-1", "douban:movie-hot"]
        let douban = settings.categories(source: "douban")
        XCTAssertEqual(douban.first?.id, "custom-1")
        XCTAssertEqual(douban[1].label, "我爱看的")
        XCTAssertFalse(douban.contains { $0.id == "tv-jp" })
        XCTAssertTrue(settings.categories(
            source: "douban", includeHidden: true)
            .contains { $0.id == "tv-jp" })
        // JSON 往返不丢设置
        XCTAssertEqual(PosterWallSettings.decode(settings.json),
                       settings)
        XCTAssertEqual(PosterWallSettings.decode("坏数据"),
                       PosterWallSettings())
        // 管理页分段：自定义与内置视频分类分开，不混一列
        let groups = settings.categoryGroups(source: "douban")
        XCTAssertEqual(groups.custom.map(\.id), ["custom-1"])
        XCTAssertFalse(groups.builtin.contains { $0.isCustom })
        XCTAssertTrue(groups.builtin.contains { $0.id == "tv-jp" })
        // TMDB 关键词自定义分类走 search
        XCTAssertTrue(DiscoverFeed.tmdbURL(
            category: "keyword:周星驰", key: "k", page: 1)
            .contains("/search/multi?"))
        // 每分类卡片定义：特大/大/中/小 × 横/竖，
        // 自动不统一规格、跟随货架错落。
        XCTAssertNil(DiscoverCardDefinition()
            .cardSpec(isPad: true))
        XCTAssertEqual(DiscoverCardOrientation.allCases
            .map(\.label), ["自动", "竖版", "横版"])
        XCTAssertEqual(DiscoverCardSize.allCases
            .map(\.label), ["特大", "大", "中", "小"])
        for isPad in [true, false] {
            let portrait = DiscoverCardSize.allCases.map {
                DiscoverCardDefinition(
                    orientation: .portrait, size: $0)
                    .cardSpec(isPad: isPad)!
            }
            XCTAssertTrue(portrait.allSatisfy {
                !$0.isLandscape
                    && abs($0.size.height
                           - $0.size.width * 1.5) < 0.01
            })
            XCTAssertEqual(portrait.map(\.size.width),
                           portrait.map(\.size.width)
                               .sorted(by: >))
            let landscape = DiscoverCardSize.allCases.map {
                DiscoverCardDefinition(
                    orientation: .landscape, size: $0)
                    .cardSpec(isPad: isPad)!
            }
            XCTAssertTrue(landscape.allSatisfy {
                $0.isLandscape
                    && abs($0.size.height
                           - $0.size.width * 9 / 16) < 0.01
            })
            XCTAssertEqual(landscape.map(\.size.width),
                           landscape.map(\.size.width)
                               .sorted(by: >))
            // 手机每档都比 iPad 收一档，不撑出画面。
            if !isPad {
                XCTAssertLessThan(portrait[0].size.width, 232)
                XCTAssertLessThan(landscape[0].size.width, 440)
            }
        }
        XCTAssertEqual(DiscoverCardDefinition(
            orientation: .portrait,
            size: .extraLarge).label, "特大竖")
        XCTAssertEqual(DiscoverCardDefinition(
            orientation: .landscape,
            size: .small).label, "小横")
        // 定义按数据源隔离、JSON 往返不丢；
        // 旧版 JSON 没有卡片定义字段也能解，
        // 原有显隐/改名不被整份丢掉。
        var defined = PosterWallSettings()
        defined.setCardDefinition(
            DiscoverCardDefinition(
                orientation: .landscape, size: .large),
            source: "douban", id: "tv-kr")
        XCTAssertEqual(defined.cardDefinition(
            source: "douban", id: "tv-kr").label, "大横")
        XCTAssertEqual(defined.cardDefinition(
            source: "tmdb", id: "tv-kr").label, "自动")
        XCTAssertEqual(PosterWallSettings.decode(defined.json),
                       defined)
        let legacy = PosterWallSettings.decode(
            "{\"hidden\":[\"douban:tv-jp\"],"
            + "\"renamed\":{\"douban:movie-hot\":\"我爱看的\"}}")
        XCTAssertEqual(legacy.hidden, ["douban:tv-jp"])
        XCTAssertEqual(legacy.renamed["douban:movie-hot"],
                       "我爱看的")
        XCTAssertTrue(legacy.cardDefinitions.isEmpty)
    }

    func testTrailerPick() {
        // 预告选择：官方 Trailer 最优先，只认 YouTube。
        let videos = [
            TrailerLookup.Video(key: "teaser", site: "YouTube",
                                type: "Teaser", official: true, name: nil),
            TrailerLookup.Video(key: "trailer", site: "YouTube",
                                type: "Trailer", official: false, name: nil),
            TrailerLookup.Video(key: "official", site: "YouTube",
                                type: "Trailer", official: true, name: nil),
            TrailerLookup.Video(key: "vimeo", site: "Vimeo",
                                type: "Trailer", official: true, name: nil),
        ]
        XCTAssertEqual(TrailerLookup.pickVideo(videos)?.key, "official")
        XCTAssertNil(TrailerLookup.pickVideo([]))
        // 豆瓣预告优先：预告片 > 花絮，没直链的不算，
        // 不用 TMDB 密钥也能播中文预告。
        let douban = [
            TrailerLookup.DoubanTrailer(
                videoURL: "https://vt1.doubanio.com/a.mp4",
                type: "B", typeName: "花絮", title: "拍摄花絮"),
            TrailerLookup.DoubanTrailer(
                videoURL: nil,
                type: "A", typeName: "预告片", title: "预告片"),
            TrailerLookup.DoubanTrailer(
                videoURL: "https://vt1.doubanio.com/b.mp4",
                type: "A", typeName: "预告片",
                title: "中国大陆预告片"),
        ]
        XCTAssertEqual(
            TrailerLookup.pickDoubanTrailer(douban)?.videoURL,
            "https://vt1.doubanio.com/b.mp4")
        XCTAssertNil(TrailerLookup.pickDoubanTrailer([]))
        XCTAssertEqual(TrailerLookup.normalized("Dune: Part Two"),
                       "duneparttwo")
        // 顶部大海报预告：当前页、前台、没开减动效才自动播；
        // 播起来轮播多停，没预告保持 5 秒节奏。
        XCTAssertTrue(HeroTrailerPolicy.shouldAutoplay(
            enabled: true, reduceMotion: false,
            isActive: true, sceneActive: true))
        XCTAssertFalse(HeroTrailerPolicy.shouldAutoplay(
            enabled: true, reduceMotion: false,
            isActive: false, sceneActive: true))
        XCTAssertFalse(HeroTrailerPolicy.shouldAutoplay(
            enabled: true, reduceMotion: true,
            isActive: true, sceneActive: true))
        XCTAssertFalse(HeroTrailerPolicy.shouldAutoplay(
            enabled: false, reduceMotion: false,
            isActive: true, sceneActive: true))
        XCTAssertEqual(HeroTrailerPolicy.dwellSeconds(
            trailerPlaying: false), 5)
        XCTAssertGreaterThan(HeroTrailerPolicy.dwellSeconds(
            trailerPlaying: true), 5)
        // 视频位置不留字：只有真正播放才露画面，
        // 未就绪 / 暂停 / 播完都藏回海报，缓冲不闪。
        XCTAssertTrue(TrailerRevealPolicy.shouldReveal(state: 1))
        XCTAssertFalse(TrailerRevealPolicy.shouldReveal(state: -1))
        XCTAssertFalse(TrailerRevealPolicy.shouldReveal(state: 2))
        XCTAssertTrue(TrailerRevealPolicy.shouldHide(state: -1))
        XCTAssertTrue(TrailerRevealPolicy.shouldHide(state: 0))
        XCTAssertTrue(TrailerRevealPolicy.shouldHide(state: 2))
        XCTAssertTrue(TrailerRevealPolicy.shouldHide(state: 5))
        XCTAssertFalse(TrailerRevealPolicy.shouldHide(state: 1))
        XCTAssertFalse(TrailerRevealPolicy.shouldHide(state: 3))
        XCTAssertGreaterThan(
            TrailerRevealPolicy.revealDelayMilliseconds, 0)
        // 预告无画面修复：嵌入身份用 Bundle ID 自报，
        // 不冒充 youtube 域名；状态事件丢了兜底露出，
        // 明确暂停/报错仍藏回海报。
        XCTAssertEqual(
            TrailerRevealPolicy.embedOrigin(
                bundleID: "com.liujie.muse.player"),
            "https://com.liujie.muse.player")
        XCTAssertEqual(
            TrailerRevealPolicy.embedOrigin(bundleID: nil),
            "https://com.liujie.muse.player")
        XCTAssertTrue(TrailerRevealPolicy
            .shouldFallbackReveal(state: -1))
        XCTAssertTrue(TrailerRevealPolicy
            .shouldFallbackReveal(state: 3))
        XCTAssertFalse(TrailerRevealPolicy
            .shouldFallbackReveal(state: 2))
        XCTAssertFalse(TrailerRevealPolicy
            .shouldFallbackReveal(
                state: TrailerRevealPolicy.errorState))
        XCTAssertGreaterThan(
            TrailerRevealPolicy.fallbackRevealMilliseconds,
            TrailerRevealPolicy.revealDelayMilliseconds)
        // 详情上滑浮层：上滑过阈值展开、下滑收起，
        // 浮层占下半截六成（上滑效果图）。
        XCTAssertTrue(DetailSheetPolicy
            .shouldExpand(translationHeight: -80))
        XCTAssertFalse(DetailSheetPolicy
            .shouldExpand(translationHeight: -30))
        XCTAssertTrue(DetailSheetPolicy
            .shouldCollapse(translationHeight: 80))
        XCTAssertFalse(DetailSheetPolicy
            .shouldCollapse(translationHeight: 30))
        XCTAssertEqual(DetailSheetPolicy.expandedFraction,
                       0.60, accuracy: 0.001)
        // 详情头图正常尺寸：横版剧照严格 16:9，
        // 竖海报限高完整露出，不再整屏放大裁脸。
        let phoneBackdrop = DetailHeroLayout.mediaSize(
            width: 393, height: 852, isPad: false,
            hasBackdrop: true)
        XCTAssertEqual(phoneBackdrop.width, 393,
                       accuracy: 0.001)
        XCTAssertEqual(phoneBackdrop.height, 393 * 9 / 16,
                       accuracy: 0.001)
        let phonePoster = DetailHeroLayout.mediaSize(
            width: 393, height: 852, isPad: false,
            hasBackdrop: false)
        XCTAssertEqual(phonePoster.height, 852 * 0.42,
                       accuracy: 0.001)
        XCTAssertLessThan(
            DetailHeroLayout.posterSize(
                mediaSize: phonePoster).width, 393)
        let padBackdrop = DetailHeroLayout.mediaSize(
            width: 1180, height: 820, isPad: true,
            hasBackdrop: true)
        XCTAssertEqual(
            padBackdrop.width / padBackdrop.height,
            16.0 / 9.0, accuracy: 0.001)
        XCTAssertLessThan(padBackdrop.width, 1180)
        XCTAssertLessThanOrEqual(padBackdrop.height,
                                 820 * 0.52)
        let trailer = DetailHeroLayout.trailerSize(
            mediaSize: phonePoster)
        XCTAssertEqual(trailer.width / trailer.height,
                       16.0 / 9.0, accuracy: 0.001)
        XCTAssertLessThanOrEqual(trailer.height,
                                 phonePoster.height)
        // 简介实体解码：带/不带分号、双重编码、
        // 数字实体、标签都清干净，不露字面量。
        XCTAssertEqual(
            "&nbsp;彼得·帕克".strippedHTML, "彼得·帕克")
        XCTAssertEqual(
            "&nbsp彼得".strippedHTML, "彼得")
        XCTAssertEqual(
            "&amp;nbsp;彼得".strippedHTML, "彼得")
        XCTAssertEqual(
            "<p>第一段</p><p>第二段&amp;结尾</p>"
                .strippedHTML,
            "第一段\n第二段&结尾")
        XCTAssertEqual(
            "&#x4f60;&#22909;&hellip;".strippedHTML,
            "你好…")
        XCTAssertEqual(
            "AT&T 正常文字".strippedHTML,
            "AT&T 正常文字")
        // 点海报进手动选源：iPhone/iPad 不分横竖；
        // 尺寸未量到不猜。
        XCTAssertTrue(PortraitPlayerLogic
            .shouldDirectPortraitPlay(
                isPad: false, windowWidth: 393,
                windowHeight: 852))
        XCTAssertTrue(PortraitPlayerLogic
            .shouldDirectPortraitPlay(
                isPad: false, windowWidth: 852,
                windowHeight: 393))
        XCTAssertTrue(PortraitPlayerLogic
            .shouldDirectPortraitPlay(
                isPad: true, windowWidth: 820,
                windowHeight: 1180))
        XCTAssertFalse(PortraitPlayerLogic
            .shouldDirectPortraitPlay(
                isPad: false, windowWidth: 0,
                windowHeight: 0))
        // 从播放页返回：小头像同一个形象复用播放器接着播，
        // 不重建（重建会先黑屏、大图盖住现在播放页）；
        // 换形象才新建。
        XCTAssertTrue(AvatarVideoPolicy.shouldReuse(
            current: "avatar-working", next: "avatar-working"))
        XCTAssertFalse(AvatarVideoPolicy.shouldReuse(
            current: "avatar-working", next: "avatar"))
        XCTAssertFalse(AvatarVideoPolicy.shouldReuse(
            current: nil, next: "avatar"))
        // 全屏滑动返回：任意位置右滑返回，左边缘归系统
        // 跟手返回不重复退；竖滑/左滑/根页面不触发；
        // 滑太短不退，短滑甩快也退。
        XCTAssertTrue(FullSwipeBackLogic.isEdgeStart(x: 10))
        XCTAssertFalse(FullSwipeBackLogic.isEdgeStart(x: 200))
        XCTAssertTrue(FullSwipeBackLogic.shouldBegin(
            velocityX: 300, velocityY: 40, canGoBack: true))
        XCTAssertFalse(FullSwipeBackLogic.shouldBegin(
            velocityX: 300, velocityY: 40, canGoBack: false))
        XCTAssertFalse(FullSwipeBackLogic.shouldBegin(
            velocityX: -300, velocityY: 0, canGoBack: true))
        XCTAssertFalse(FullSwipeBackLogic.shouldBegin(
            velocityX: 120, velocityY: 300, canGoBack: true))
        XCTAssertTrue(FullSwipeBackLogic.shouldPop(
            translationX: 140, translationY: 20, velocityX: 200))
        XCTAssertTrue(FullSwipeBackLogic.shouldPop(
            translationX: 60, translationY: 5, velocityX: 900))
        XCTAssertFalse(FullSwipeBackLogic.shouldPop(
            translationX: 50, translationY: 5, velocityX: 200))
        XCTAssertFalse(FullSwipeBackLogic.shouldPop(
            translationX: 140, translationY: 200, velocityX: 200))
    }

    func testSourceCardPaletteStable() {
        // 同一源每次取色一致，落在色板范围内。
        for key in ["a", "蜗牛", "csp_Demo", ""] {
            let index = SourceCardPalette.index(forKey: key)
            XCTAssertEqual(index, SourceCardPalette.index(forKey: key))
            XCTAssertTrue((0..<SourceCardPalette.gradients.count)
                .contains(index))
        }
        // 不同源尽量分散取色，不全挤一个颜色。
        let used = Set((0..<40).map {
            SourceCardPalette.index(forKey: "site-\($0)")
        })
        XCTAssertGreaterThan(used.count, 3)
    }

    func testSourceCardArtwork() {
        // 同一个源每次选到同一张图，且都在打包照片清单里。
        for (name, key) in [("蜻蜓·FM", "a"), ("贝乐虎·儿童", "b"),
                            ("随便一个源", "c"), ("", "")] {
            let picked = SourceCardArtwork.assetName(
                siteName: name, key: key)
            XCTAssertEqual(picked, SourceCardArtwork.assetName(
                siteName: name, key: key))
            XCTAssertTrue(SourceCardArtwork.all.contains(picked))
        }
        // 按源名语义选组：儿童/听书/音乐/美食各走各的照片组。
        XCTAssertTrue(SourceCardArtwork.pool(forSiteName: "贝乐虎·儿童")
            .contains("SourceArt-people-3"))
        XCTAssertTrue(SourceCardArtwork.pool(forSiteName: "世界·听书")
            .contains("SourceArt-life-1"))
        XCTAssertTrue(SourceCardArtwork.pool(forSiteName: "蜻蜓·FM")
            .contains("SourceArt-music-1"))
        XCTAssertTrue(SourceCardArtwork.pool(forSiteName: "美食天下")
            .contains("SourceArt-food-1"))
        // 没语义的源在全部照片里分散，不全挤同一张。
        let used = Set((0..<60).map {
            SourceCardArtwork.assetName(siteName: "源\($0)",
                                        key: "site-\($0)")
        })
        XCTAssertGreaterThan(used.count, 10)
    }

    func testWarehouseDisplayName() {
        // 多仓条目给的真名字原样显示。
        let named = SubscriptionRecord(
            name: "肥猫",
            urlString: "https://gh-proxy.org/https://raw.githubusercontent.com/x/output/feimao.json",
            sites: [], lives: [], spider: nil)
        XCTAssertTrue(named.hasRealName)
        XCTAssertEqual(named.displayName, "肥猫")
        // 名字被域名占了的旧数据：从文件名认仓并显示中文名，
        // 不再一排全是 gh-proxy.org 或拼音分不清。
        let clobbered = SubscriptionRecord(
            name: "gh-proxy.org",
            urlString: "https://gh-proxy.org/https://raw.githubusercontent.com/x/output/wangerxiao.json",
            sites: [], lives: [], spider: nil)
        XCTAssertFalse(clobbered.hasRealName)
        XCTAssertEqual(clobbered.displayName, "王二小")
        // 名字已被拼音文件名占了的旧数据同样认中文名，
        // 不用重新添加多仓，刷新时也不算真名字。
        let pinyin = SubscriptionRecord(
            name: "feimao",
            urlString: "https://gh-proxy.org/https://raw.githubusercontent.com/x/output/feimao.json",
            sites: [], lives: [], spider: nil)
        XCTAssertFalse(pinyin.hasRealName)
        XCTAssertEqual(pinyin.displayName, "肥猫")
        XCTAssertEqual(SubscriptionRecord.fallbackName(
            for: "https://example.com/gao_js.json"), "高天流云")
        // 截图里没转中文的仓：多仓条目给英文缩写、刷新后
        // 只剩原始文件名，旧数据打开新版直接显示中文名。
        let latin: [(String, String, String)] = [
            ("m", "https://raw.liucn.cc/box/m.json", "老刘备"),
            ("js", "https://raw.githubusercontent.com/gaotianliuyun/gao/master/js.json", "高天流云"),
            ("111", "http://tv.nxog.top/m/111.php?ou=x", "欧歌"),
            ("xh", "https://www.huichunniao.cn/xh/t.json", "小荷"),
            ("xyq", "https://raw.githubusercontent.com/xyq254245/xyqonlinerule/main/XYQTVBox.json", "香雅情"),
            ("XYQ", "https://raw.githubusercontent.com/gaotianliuyun/gao/master/XYQ.json", "高天流云香雅情"),
            ("ttkx", "https://x/output/ttkx.json", "天天开心"),
            ("tmoom_xh", "https://x/output/tmoom_xh.json", "小荷"),
            ("jigedos", "https://x/output/jigedos.json", "非凡"),
            ("jundie_yosakoi", "https://x/output/jundie_yosakoi.json", "俊佬"),
            ("mdxgh", "https://x/output/mdxgh.json", "码点"),
            ("noimank", "https://x/output/noimank.json", "健康家用"),
        ]
        for (name, url, chinese) in latin {
            let record = SubscriptionRecord(
                name: name, urlString: url,
                sites: [], lives: [], spider: nil)
            XCTAssertEqual(record.displayName, chinese, name)
        }
        // 通用文件名退回域名；不认识的仓保留文件名。
        XCTAssertEqual(SubscriptionRecord.fallbackName(
            for: "https://example.com/index.json"), "example.com")
        XCTAssertEqual(SubscriptionRecord.fallbackName(
            for: "https://example.com/svip.json"), "svip")
    }

    func testVideoAspectModeCycle() {
        // 画面四分类（用户定版）：菜单顺序放大/拉伸/
        // 自适应/原画，TV 点按按同一顺序循环。
        XCTAssertEqual(VideoAspectMode.menuOrder,
                       [.fill, .stretch, .fit, .original])
        XCTAssertEqual(VideoAspectMode.fill.next, .stretch)
        XCTAssertEqual(VideoAspectMode.stretch.next, .fit)
        XCTAssertEqual(VideoAspectMode.fit.next, .original)
        XCTAssertEqual(VideoAspectMode.original.next, .fill)
        XCTAssertEqual(VideoAspectMode.fill.label, "放大")
        XCTAssertEqual(VideoAspectMode.stretch.label, "拉伸")
        XCTAssertEqual(VideoAspectMode.fit.label, "自适应")
        XCTAssertEqual(VideoAspectMode.original.label, "原画")
        XCTAssertTrue(VideoAspectMode.fill.mpvProperties
            .contains { $0.0 == "panscan" && $0.1 == "1" })
        XCTAssertTrue(VideoAspectMode.stretch.mpvProperties
            .contains { $0.0 == "keepaspect" && $0.1 == "no" })
        XCTAssertTrue(VideoAspectMode.fit.mpvProperties
            .contains { $0.0 == "keepaspect" && $0.1 == "yes" })
        XCTAssertTrue(VideoAspectMode.original.mpvProperties
            .contains { $0.0 == "video-unscaled"
                && $0.1 == "downscale-big" })
        // 原画相对缩放：小片缩回原始尺寸，大片完整收进
        // 屏幕不裁切，尺寸未知不乱缩。
        XCTAssertEqual(VideoAspectMode.originalRelativeScale(
            videoSize: CGSize(width: 640, height: 360),
            containerSize: CGSize(width: 1280, height: 720)),
            0.5, accuracy: 0.001)
        XCTAssertEqual(VideoAspectMode.originalRelativeScale(
            videoSize: CGSize(width: 1920, height: 1080),
            containerSize: CGSize(width: 1180, height: 820)),
            1, accuracy: 0.001)
        XCTAssertEqual(VideoAspectMode.originalRelativeScale(
            videoSize: .zero,
            containerSize: CGSize(width: 1180, height: 820)),
            1, accuracy: 0.001)
        XCTAssertNil(VideoAspectMode(rawValue: "bogus"))
    }

    func testProfileAvatarKinds() {
        // 个人头像：系统默认、符号类解析、昵称兜底。
        XCTAssertEqual(ProfileAvatar.symbol(for: ProfileAvatar.systemKind),
                       "person.fill")
        XCTAssertEqual(ProfileAvatar.symbol(for: "symbol:film.fill"),
                       "film.fill")
        XCTAssertEqual(ProfileAvatar.symbol(for: "symbol:"),
                       "person.fill")
        XCTAssertEqual(ProfileAvatar.symbol(for: "unknown"), "person.fill")
        XCTAssertEqual(ProfileAvatar.displayName(""), "Muse One")
        XCTAssertEqual(ProfileAvatar.displayName("  "), "Muse One")
        XCTAssertEqual(ProfileAvatar.displayName("我的片库"), "Muse One")
        XCTAssertEqual(ProfileAvatar.displayName(" 刘杰 "), "刘杰")
        XCTAssertTrue(ProfileAvatar.builtInOptions.contains {
            $0.kind == ProfileAvatar.whaleKind
        })
        // Muse 头像是会动的本人；软件图标是新增的图片头像。
        XCTAssertTrue(ProfileAvatar.isAnimated(ProfileAvatar.museKind))
        XCTAssertFalse(ProfileAvatar.isAnimated(ProfileAvatar.appIconKind))
        XCTAssertFalse(ProfileAvatar.isAnimated(ProfileAvatar.systemKind))
        XCTAssertFalse(ProfileAvatar.isAnimated(ProfileAvatar.customKind))
        XCTAssertEqual(ProfileAvatar.imageName(
            for: ProfileAvatar.appIconKind), "AppIconArt")
        XCTAssertEqual(ProfileAvatar.imageName(
            for: ProfileAvatar.museKind), "Avatar")
        XCTAssertEqual(ProfileAvatar.imageName(
            for: ProfileAvatar.whaleKind), "Logo")
        XCTAssertNil(ProfileAvatar.imageName(
            for: ProfileAvatar.systemKind))
        XCTAssertNil(ProfileAvatar.imageName(for: "symbol:film.fill"))
        XCTAssertTrue(ProfileAvatar.builtInOptions.contains {
            $0.kind == ProfileAvatar.appIconKind && $0.label == "软件图标"
        })
        // 「播放」头像保留；要去掉的是外观预览 Muse One
        // 那一栏的「播放」胶囊，不是头像选项。
        XCTAssertTrue(ProfileAvatar.builtInOptions.contains {
            $0.label == "播放" && $0.kind == "symbol:play.fill"
        })
        XCTAssertEqual(ProfileAvatar.symbol(for: "symbol:play.fill"),
                       "play.fill")
        // 每个内置选项 kind 不重复，选中态不会串。
        let kinds = ProfileAvatar.builtInOptions.map(\.kind)
        XCTAssertEqual(Set(kinds).count, kinds.count)
    }

    func testCMSURLDedupQuery() {
        // api 自带 ac=list 时不能拼出 ac=list&ac=detail。
        let site = Site(
            key: "a", name: "源", type: 1,
            api: "https://example.com/api.php/provide/vod/?ac=list&from=tvbox")
        let url = APIClient.cmsURL(site: site, query: [
            URLQueryItem(name: "ac", value: "detail"),
            URLQueryItem(name: "pg", value: "1")
        ])
        let query = url?.query ?? ""
        XCTAssertTrue(query.contains("ac=detail"))
        XCTAssertFalse(query.contains("ac=list"))
        XCTAssertTrue(query.contains("from=tvbox"))
        XCTAssertTrue(query.contains("pg=1"))
    }

    func testDecodeCMSResponseTolerant() throws {
        // BOM / JSONP 包裹 / 前后垃圾都能解出片单。
        let body = #"{"list":[{"vod_id":"1","vod_name":"片名"}],"class":[{"type_id":"2","type_name":"电影"}]}"#
        for wrapped in ["\u{FEFF}" + body,
                        "callback(" + body + ");",
                        "  \n" + body + "\n<!-- ok -->"] {
            let decoded = try APIClient.decodeCMSResponse(
                Data(wrapped.utf8))
            XCTAssertEqual(decoded.list.first?.title, "片名")
            XCTAssertEqual(decoded.categories.first?.typeName, "电影")
        }
        XCTAssertThrowsError(
            try APIClient.decodeCMSResponse(Data("<html>403</html>".utf8)))
    }

    func testSiteProbeReasonMapping() {
        let site = Site(key: "a", name: "源", type: 1,
                        api: "https://example.com/api")
        XCTAssertEqual(
            SiteProbe.reason(for: URLError(.timedOut), site: site), "超时")
        XCTAssertEqual(
            SiteProbe.reason(for: URLError(.cannotFindHost), site: site),
            "域名解析失败")
        XCTAssertEqual(
            SiteProbe.reason(for: PlayerError.http(403), site: site),
            "HTTP 403 被拦截")
        XCTAssertEqual(
            SiteProbe.reason(
                for: PluginError.jarUnsupported("源", "Demo"), site: site),
            "需 JAR 网关")
        XCTAssertTrue(APIClient.isTransient(URLError(.timedOut)))
        XCTAssertTrue(APIClient.isTransient(PlayerError.http(503)))
        XCTAssertFalse(APIClient.isTransient(PlayerError.http(404)))
    }

    func testSiteProbeOutcomeClassification() {
        // 探活单请求分类：有片单或有分类都算可用，
        // 两样都没有是无片单（不算失效、不被一键隐藏）。
        var withList = APIClient.CMSResponse()
        withList.list = [APIClient.CMSVod(vodId: "1", title: "片")]
        XCTAssertEqual(SiteProbe.outcome(for: withList), .ok)
        var withClass = APIClient.CMSResponse()
        withClass.categories = [
            APIClient.CMSClass(typeId: "2", typeName: "电影")]
        XCTAssertEqual(SiteProbe.outcome(for: withClass), .ok)
        XCTAssertEqual(
            SiteProbe.outcome(for: APIClient.CMSResponse()), .empty)
        // 硬截止：CMS 流式早退后 5 秒足够；本地 JS 15 秒；
        // 网关插件 25 秒。旧版 30/45 秒整批被插件道拖住
        // （62 个源两分钟测 28 个，真机实测后收紧）。
        let cms = Site(key: "c", name: "CMS", type: 1,
                       api: "https://example.com/api")
        let js = Site(key: "j", name: "JS", type: 3,
                      api: "https://example.com/spider.js")
        let plugin = Site(key: "p", name: "插件", type: 3,
                          api: "csp_Demo")
        XCTAssertEqual(SiteProbe.deadline(for: cms), 5)
        XCTAssertEqual(SiteProbe.deadline(for: js), 15)
        XCTAssertEqual(SiteProbe.deadline(for: plugin), 25)
        // 三道并发：CMS 道按网络分档（Wi-Fi 宽、蜂窝收窄
        // 防自堵），JS/网关道窄，互不堵槽位。
        XCTAssertEqual(
            SiteProbe.cmsConcurrency(expensiveNetwork: false), 96)
        XCTAssertEqual(
            SiteProbe.cmsConcurrency(expensiveNetwork: true), 48)
        XCTAssertEqual(SiteProbe.jsConcurrency, 12)
        XCTAssertEqual(SiteProbe.gatewayConcurrency, 6)
        // 启动爬坡：首批小（蜂窝 12 / Wi-Fi 24）快源
        // 先出，每 150ms 翻倍，约半秒到全并发；
        // 源少时首批不超过总数。
        XCTAssertEqual(SiteProbe.initialConcurrency(
            cap: 48, total: 300, expensiveNetwork: true), 12)
        XCTAssertEqual(SiteProbe.initialConcurrency(
            cap: 96, total: 300, expensiveNetwork: false), 24)
        XCTAssertEqual(SiteProbe.initialConcurrency(
            cap: 48, total: 5, expensiveNetwork: true), 5)
        XCTAssertEqual(SiteProbe.rampIntervalSeconds, 0.15)
        XCTAssertEqual(SiteProbe.nextRampConcurrency(
            current: 12, cap: 48), 24)
        XCTAssertEqual(SiteProbe.nextRampConcurrency(
            current: 24, cap: 48), 48)
        XCTAssertEqual(SiteProbe.nextRampConcurrency(
            current: 48, cap: 48), 48)
    }

    func testSiteProbeCountsAndDisplayOrder() {
        // 计数与数量文案：检测中已测/能用，测完能用/共。
        let results: [SiteProbe.Result] = [
            .init(outcome: .ok, ms: 300),
            .init(outcome: .ok, ms: 100),
            .init(outcome: .empty, ms: 0),
            .init(outcome: .failed("超时"), ms: 0),
        ]
        let counts = SiteProbe.counts(of: results)
        XCTAssertEqual(counts, .init(
            tested: 4, usable: 2, empty: 1, failed: 1))
        XCTAssertEqual(SiteProbe.summaryText(
            counts: counts, total: 10, finished: false),
            "已测 4/10 · 能用 2 个")
        XCTAssertEqual(SiteProbe.summaryText(
            counts: counts, total: 4, finished: true),
            "能用 2 / 共 4 个 · 无片单 1 个 · 失效 1 个")
        // 排序：能用最前（置顶同组最前、其余快在前），
        // 待检测其次，无片单、失效垫底（置顶失效
        // 仍在失效组最前，不越过能用的）。
        func site(_ key: String) -> Site {
            Site(key: key, name: key, type: 1,
                 api: "https://example.com/\(key)")
        }
        let sites = ["failed", "slow", "pending", "empty",
                     "fast", "pinnedSlow", "pinnedFailed"]
            .map(site)
        let byKey: [String: SiteProbe.Result] = [
            "failed": .init(outcome: .failed("超时"), ms: 0),
            "slow": .init(outcome: .ok, ms: 900),
            "empty": .init(outcome: .empty, ms: 0),
            "fast": .init(outcome: .ok, ms: 100),
            "pinnedSlow": .init(outcome: .ok, ms: 2000),
            "pinnedFailed": .init(
                outcome: .failed("HTTP 403 被拦截"), ms: 0),
        ]
        let ordered = SiteProbe.displayOrder(
            sites,
            key: \.key,
            result: { byKey[$0.key] },
            pinnedKeys: ["pinnedSlow", "pinnedFailed"])
        XCTAssertEqual(ordered.map(\.key), [
            "pinnedSlow", "fast", "slow", "pending",
            "empty", "pinnedFailed", "failed",
        ])
        // 无置顶时纯按分组与速度，原顺序兜底稳定。
        let unpinned = SiteProbe.displayOrder(
            sites, key: \.key,
            result: { byKey[$0.key] }, pinnedKeys: [])
        XCTAssertEqual(unpinned.map(\.key), [
            "fast", "slow", "pinnedSlow", "pending",
            "empty", "failed", "pinnedFailed",
        ])
        // 隐藏源整体沉底（可用在上、失效在下、隐藏
        // 最后黑白）：隐藏组内测活的排组首，未测/
        // 失效随后；隐藏的快源也不越过未隐藏的。
        let withHidden = sites + ["hiddenFast", "hiddenDead",
                                  "hiddenPending"].map(site)
        var hiddenResults = byKey
        hiddenResults["hiddenFast"] = .init(outcome: .ok, ms: 50)
        hiddenResults["hiddenDead"] = .init(
            outcome: .failed("超时"), ms: 0)
        let hiddenOrdered = SiteProbe.displayOrder(
            withHidden, key: \.key,
            result: { hiddenResults[$0.key] },
            pinnedKeys: [],
            hiddenKeys: ["hiddenFast", "hiddenDead",
                         "hiddenPending"])
        XCTAssertEqual(hiddenOrdered.map(\.key), [
            "fast", "slow", "pinnedSlow", "pending",
            "empty", "failed", "pinnedFailed",
            "hiddenFast", "hiddenPending", "hiddenDead",
        ])
        XCTAssertEqual(SiteProbe.displayRank(
            result: .init(outcome: .ok, ms: 1), hidden: true), 4)
        XCTAssertEqual(SiteProbe.displayRank(
            result: .init(outcome: .failed("x"), ms: 0),
            hidden: false), 3)
        // 恢复计数：隐藏一起测，摘要带隐藏数与
        // 其中已恢复可用数；没隐藏时文案不变。
        let mixed = SiteProbe.counts(of: [
            (result: SiteProbe.Result(outcome: .ok, ms: 100),
             hidden: false),
            (result: SiteProbe.Result(outcome: .ok, ms: 200),
             hidden: true),
            (result: SiteProbe.Result(
                outcome: .failed("超时"), ms: 0), hidden: true),
            (result: SiteProbe.Result(
                outcome: .failed("超时"), ms: 0), hidden: false),
        ])
        XCTAssertEqual(mixed.hidden, 2)
        XCTAssertEqual(mixed.recoveredHidden, 1)
        XCTAssertEqual(SiteProbe.summaryText(
            counts: mixed, total: 4, finished: true),
            "能用 2 / 共 4 个 · 无片单 0 个 · 失效 2 个"
            + " · 隐藏 2 个（其中 1 个已恢复可用）")
        // 去色判定：隐藏黑白（测活标已恢复可用、
        // 仍黑白等用户显示），失效去色标「失效」，
        // 可用/未测彩色无小标。
        XCTAssertEqual(SiteProbe.cardStyle(
            result: .init(outcome: .ok, ms: 1), hidden: true),
            .hiddenRecovered)
        XCTAssertEqual(SiteProbe.cardStyle(
            result: .init(outcome: .failed("x"), ms: 0),
            hidden: true), .hidden)
        XCTAssertEqual(SiteProbe.cardStyle(
            result: nil, hidden: true), .hidden)
        XCTAssertEqual(SiteProbe.cardStyle(
            result: .init(outcome: .failed("x"), ms: 0),
            hidden: false), .failed)
        XCTAssertEqual(SiteProbe.cardStyle(
            result: .init(outcome: .ok, ms: 1), hidden: false),
            .normal)
        XCTAssertEqual(SiteProbe.CardStyle.hidden.saturation, 0)
        XCTAssertEqual(
            SiteProbe.CardStyle.hiddenRecovered.saturation, 0)
        XCTAssertEqual(SiteProbe.CardStyle.failed.saturation, 0.2)
        XCTAssertEqual(SiteProbe.CardStyle.normal.saturation, 1)
        XCTAssertEqual(
            SiteProbe.CardStyle.hiddenRecovered.badgeText,
            "已隐藏 · 已恢复可用")
        XCTAssertEqual(
            SiteProbe.CardStyle.failed.badgeText, "失效")
        XCTAssertNil(SiteProbe.CardStyle.normal.badgeText)
        // 最近结果落盘形态往返不丢（仓内卡片排序认它）。
        let stored = SiteProbe.StoredResult(
            result: .init(outcome: .failed("超时"), ms: 0),
            checkedAt: Date(timeIntervalSince1970: 1000))
        XCTAssertEqual(stored.result,
                       .init(outcome: .failed("超时"), ms: 0))
        let storedOK = SiteProbe.StoredResult(
            result: .init(outcome: .ok, ms: 321),
            checkedAt: Date(timeIntervalSince1970: 1000))
        XCTAssertEqual(storedOK.result,
                       .init(outcome: .ok, ms: 321))
    }

    func testSiteProbePrefixScan() {
        // CMS 前缀早退扫描：非空 list/class 立刻可用，
        // 两样都空才无片单，只看到一个空不能提前判。
        XCTAssertEqual(
            APIClient.probeScan(
                Data(#"{"code":1,"list":[{"vod_id":1}"#.utf8),
                isXML: false), .ok)
        XCTAssertEqual(
            APIClient.probeScan(
                Data(#"{"list":[],"class":[{"type_id":1}"#.utf8),
                isXML: false), .ok)
        XCTAssertEqual(
            APIClient.probeScan(
                Data(#"{"list":[],"class":[]}"#.utf8),
                isXML: false), .empty)
        XCTAssertNil(APIClient.probeScan(
            Data(#"{"list":[],"cla"#.utf8), isXML: false))
        XCTAssertNil(APIClient.probeScan(
            Data(#"{"code":1,"msg":"ok""#.utf8), isXML: false))
        // 带空格的 JSON 同样扫得中。
        XCTAssertEqual(
            APIClient.probeScan(
                Data(#"{ "list" : [ { "vod_id" : 1 }"#.utf8),
                isXML: false), .ok)
        // XML：有 video/ty 可用，整包结束还没有才无片单。
        XCTAssertEqual(
            APIClient.probeScan(
                Data("<rss><list><video><id>1".utf8),
                isXML: true), .ok)
        XCTAssertEqual(
            APIClient.probeScan(
                Data("<rss><class><ty id=\"1\">电影</ty>".utf8),
                isXML: true), .ok)
        XCTAssertEqual(
            APIClient.probeScan(
                Data("<rss><list></list></rss>".utf8),
                isXML: true), .empty)
        XCTAssertNil(APIClient.probeScan(
            Data("<rss><list>".utf8), isXML: true))
    }

    func testSiteProbeScanAcrossChunks() {
        // 分块扫描：标记被块边界切开（调用方带重叠窗）、
        // 空 list 与空 class 分在相隔很远的两块，都要判对，
        // 不用等整包下完。
        var split = APIClient.ProbeScanState()
        XCTAssertNil(split.consume(
            Data(#"{"code":1,"li"#.utf8), isXML: false))
        XCTAssertEqual(split.consume(
            Data(#"{"code":1,"list":[{"vod_id":1}"#.utf8),
            isXML: false), .ok)
        var separated = APIClient.ProbeScanState()
        XCTAssertNil(separated.consume(
            Data(#"{"list":[],"page":1}"#.utf8), isXML: false))
        XCTAssertEqual(separated.consume(
            Data(#"{"class":[]}"#.utf8), isXML: false), .empty)
        var xml = APIClient.ProbeScanState()
        XCTAssertNil(xml.consume(
            Data("<rss><list>".utf8), isXML: true))
        XCTAssertEqual(xml.consume(
            Data("</list></rss>".utf8), isXML: true), .empty)
    }

    @MainActor
    func testSiteProbeSlowSourceYieldsSlot() async {
        // 慢源让槽：并发 1 时第一个源拖住不回，过了
        // 让槽时间后面的源先开测先上报，慢源结果回来
        // 照常上报、不丢不误判。
        let sites = [
            Site(key: "a", name: "慢", type: 1,
                 api: "https://a.test/api"),
            Site(key: "b", name: "快1", type: 1,
                 api: "https://b.test/api"),
            Site(key: "c", name: "快2", type: 1,
                 api: "https://c.test/api"),
        ]
        var reported: [String] = []
        await SiteProbe.probeAll(
            sites: sites, concurrency: 1, softSeconds: 0.1,
            work: { site in
                if site.key == "a" {
                    try? await Task.sleep(
                        nanoseconds: 500_000_000)
                }
                return SiteProbe.Result(outcome: .ok, ms: 1)
            }) { site, _ in
                reported.append(site.key)
            }
        XCTAssertEqual(reported, ["b", "c", "a"])
    }

    func testSiteProbeInterleavesByHost() {
        // 同域名打散：槽位铺在不同域名上，不堵单域名上限。
        func group(_ key: String, _ host: String) -> [Site] {
            [Site(key: key, name: key, type: 1,
                  api: "https://\(host)/api")]
        }
        let groups = [
            group("a1", "a.test"), group("a2", "a.test"),
            group("a3", "a.test"), group("b1", "b.test"),
            group("c1", "c.test"), group("b2", "b.test"),
        ]
        let order = SiteProbe.interleavedByHost(groups)
            .map { $0[0].key }
        XCTAssertEqual(order, ["a1", "b1", "c1", "a2", "b2", "a3"])
    }

    func testPlaybackStartupDoesNotWaitForBuffer() {
        // 起播优先：没卡过不等缓冲先出画，卡过才等。
        XCTAssertFalse(PlaybackBufferPolicy.policy(
            isLive: false, stallLevel: 0).waitsToMinimizeStalling)
        XCTAssertTrue(PlaybackBufferPolicy.policy(
            isLive: false, stallLevel: 1).waitsToMinimizeStalling)
        // 下一集剩 3 分钟内就预热。
        XCTAssertTrue(NextEpisodePreloader.shouldPreload(
            position: 1620, duration: 1800,
            nextURLString: "https://x.test/ep2.m3u8"))
    }

    func testSiteProbeOrganizedOrder() {
        // 一键整理：可用按速度升序、无片单靠后、失效待隐藏，
        // 同 key 重复只算一次。
        func entry(_ key: String, _ outcome: SiteProbe.Outcome,
                   _ ms: Int) -> (site: Site, result: SiteProbe.Result) {
            (Site(key: key, name: key, type: 1,
                  api: "https://\(key).test/api"),
             SiteProbe.Result(outcome: outcome, ms: ms))
        }
        let plan = SiteProbe.organizedOrder(results: [
            entry("slow", .ok, 900),
            entry("dead", .failed("超时"), 5000),
            entry("fast", .ok, 120),
            entry("empty", .empty, 300),
            entry("fast", .ok, 120),
        ])
        XCTAssertEqual(plan.order, ["fast", "slow", "empty"])
        XCTAssertEqual(plan.failed, ["dead"])
    }

    @MainActor
    func testSiteProbeDedupesIdenticalSites() async {
        // 同一源在三个仓重复出现（名字/key 不同）只测一次，
        // 结果分发给每一份；不同 api 各测各的。
        let sites = [
            Site(key: "a1", name: "瓜子", type: 1,
                 api: "https://example.com/api"),
            Site(key: "a2", name: "瓜子优质", type: 1,
                 api: "https://example.com/api"),
            Site(key: "a3", name: "瓜子", type: 1,
                 api: " https://example.com/api "),
            Site(key: "b1", name: "别的", type: 1,
                 api: "https://other.example.com/api"),
        ]
        let probe = ConcurrencyProbe()
        var reported: [String] = []
        await SiteProbe.probeAll(sites: sites, work: { _ in
            await probe.enter()
            await probe.leave()
            return SiteProbe.Result(outcome: .ok, ms: 1)
        }) { site, _ in
            reported.append(site.key)
        }
        XCTAssertEqual(Set(reported), ["a1", "a2", "a3", "b1"])
        // 4 个源只有 2 种探活身份，实际只探 2 次。
        let total = await probe.total
        XCTAssertEqual(total, 2)
    }
}

extension MuseTests {
    func testPointsCheckInFeedbackAndRedeem() {
        let suite = "points-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PointsStore(defaults: defaults)
        let calendar = Calendar.current
        let day1 = calendar.date(from: DateComponents(
            year: 2026, month: 12, day: 24, hour: 9))!
        let day2 = calendar.date(byAdding: .day, value: 1, to: day1)!
        let day4 = calendar.date(byAdding: .day, value: 3, to: day1)!

        // 签到：首日 10、连签第 2 天 12、同日重复不给、断签重置。
        XCTAssertEqual(store.checkIn(now: day1), 10)
        XCTAssertNil(store.checkIn(now: day1))
        XCTAssertEqual(store.checkIn(now: day2), 12)
        XCTAssertEqual(store.streak, 2)
        XCTAssertEqual(store.checkIn(now: day4), 10)
        XCTAssertEqual(store.streak, 1)

        // 反馈每天最多奖励一次；任务只能领一次。
        XCTAssertEqual(store.awardFeedback(now: day4), 20)
        XCTAssertNil(store.awardFeedback(now: day4))
        XCTAssertTrue(store.claimTask(
            id: "first-subscription", title: "任务", points: 50, now: day4))
        XCTAssertFalse(store.claimTask(
            id: "first-subscription", title: "任务", points: 50, now: day4))
        XCTAssertEqual(store.balance, 10 + 12 + 10 + 20 + 50)

        // 余额不足不能兑换；够了兑换扣分并开通体验期，签到双倍。
        XCTAssertFalse(store.redeemPro(days: 7, cost: 300, now: day4))
        _ = store.claimTask(id: "bonus", title: "任务", points: 300,
                            now: day4)
        XCTAssertTrue(store.redeemPro(days: 7, cost: 300, now: day4))
        XCTAssertTrue(store.isPro(now: day4))
        XCTAssertEqual(store.balance, 102)
        let day5 = calendar.date(byAdding: .day, value: 1, to: day4)!
        XCTAssertEqual(store.checkIn(now: day5), 24) // 连签第2天 12×2
        // 等级按累计获得算，兑换不降级。
        XCTAssertEqual(store.levelName, "放映员")
    }

    func testPosterParticleClassify() {
        // 关键词优先：片名 > 分类 > 简介。
        XCTAssertEqual(PosterParticleKind.classify(
            title: "雪中悍刀行"), .snow)
        XCTAssertEqual(PosterParticleKind.classify(
            title: "樱花树下", category: "动作"), .petals)
        XCTAssertEqual(PosterParticleKind.classify(
            title: "无名之辈", category: "战争"), .embers)
        XCTAssertEqual(PosterParticleKind.classify(
            title: "山海情", overview: "讲述秋天里山村的故事"),
            .leaves)
        XCTAssertEqual(PosterParticleKind.classify(
            title: "长安十二时辰", category: "悬疑"), .rain)
        // 海报主色兜底。
        XCTAssertEqual(PosterParticleKind.classify(
            title: "某片", palette: PosterRGB(
                red: 0.30, green: 0.62, blue: 0.32)), .leaves)
        XCTAssertEqual(PosterParticleKind.classify(
            title: "某片", palette: PosterRGB(
                red: 0.20, green: 0.32, blue: 0.62)), .rain)
        XCTAssertEqual(PosterParticleKind.classify(
            title: "某片", palette: PosterRGB(
                red: 0.88, green: 0.86, blue: 0.90)), .snow)
        // 无信号时同一片名结果稳定。
        XCTAssertEqual(PosterParticleKind.classify(title: "流浪地球"),
                       PosterParticleKind.classify(title: "流浪地球"))
    }

    func testAppearanceCustomDefaultsAndColors() {
        // 默认就是现在这套：无色主题、默认背景、液态玻璃。
        XCTAssertNil(AppearanceCustom.accentRGB(
            choice: "mono", customHex: "#FF0000"))
        XCTAssertNil(AppearanceCustom.accentRGB(
            choice: "unknown", customHex: "#FF0000"))
        XCTAssertNil(AppearanceCustom.backgroundRGB(
            choice: "default", customHex: "#FF0000"))
        XCTAssertEqual(AppearanceCustom.styleName("glass"), "液态玻璃")
        XCTAssertEqual(AppearanceCustom.ambientFactor(
            style: "glass", intensity: 0.5), 1.0, accuracy: 0.001)
        XCTAssertEqual(AppearanceCustom.ambientFactor(
            style: "minimal", intensity: 1), 0, accuracy: 0.001)
        XCTAssertGreaterThan(AppearanceCustom.ambientFactor(
            style: "cinema", intensity: 0.5), 1.0)
        // 预设色与自定义色都能取到。
        XCTAssertNotNil(AppearanceCustom.accentRGB(
            choice: "whale", customHex: ""))
        XCTAssertEqual(AppearanceCustom.accentRGB(
            choice: "custom", customHex: "#FF8000"),
            ThemeRGB(red: 1, green: 128.0 / 255, blue: 0))
        // 坏的自定义色回退到蓝色，不崩。
        XCTAssertNotNil(AppearanceCustom.accentRGB(
            choice: "custom", customHex: "not-a-color"))
        // 背景渐变：浅色冲淡近白、深色压暗近黑。
        let whale = ThemeRGB(red: 0.05, green: 0.30, blue: 0.52)
        let light = AppearanceCustom.backgroundGradient(
            rgb: whale, isLight: true)
        let dark = AppearanceCustom.backgroundGradient(
            rgb: whale, isLight: false)
        XCTAssertEqual(light.count, 3)
        XCTAssertEqual(dark.count, 3)
        XCTAssertGreaterThan(
            whale.mixed(with: .white, amount: 0.92).luminance, 0.85)
        XCTAssertLessThan(
            whale.mixed(with: .black, amount: 0.93).luminance, 0.05)
        // hex 解析与往返。
        XCTAssertEqual(ThemeRGB.parse(hex: "#0A84FF")?.hexString,
                       "#0A84FF")
        XCTAssertEqual(ThemeRGB.parse(hex: "f80")?.hexString, "#FF8800")
        XCTAssertNil(ThemeRGB.parse(hex: "#12345"))
        XCTAssertNil(ThemeRGB.parse(hex: ""))
    }

    func testIconColorOverridesPerIcon() {
        // 逐个图标：解析/序列化往返，坏片段跳过。
        let raw = "tab.now=whale,settings.pro=#FF9500,broken,,tab.live=mono"
        let parsed = AppearanceCustom.parseIconOverrides(raw)
        XCTAssertEqual(parsed.count, 3)
        XCTAssertEqual(parsed["tab.now"], "whale")
        XCTAssertEqual(parsed["settings.pro"], "#FF9500")
        let serialized = AppearanceCustom
            .serializeIconOverrides(parsed)
        XCTAssertEqual(AppearanceCustom.parseIconOverrides(serialized),
                       parsed)
        // 没单独选的图标跟随主题（nil），选了的才有色。
        XCTAssertNil(AppearanceCustom.iconColor(
            slot: "tab.search", overridesRaw: raw, isLight: true))
        XCTAssertNotNil(AppearanceCustom.iconColor(
            slot: "tab.now", overridesRaw: raw, isLight: true))
        XCTAssertNotNil(AppearanceCustom.iconColor(
            slot: "settings.pro", overridesRaw: raw, isLight: false))
        XCTAssertNotNil(AppearanceCustom.iconColor(
            slot: "tab.live", overridesRaw: raw, isLight: true))
        // 槽位齐全且 id 不重复：底栏 11 + 设置 23 + 电视 11。
        XCTAssertEqual(AppearanceCustom.iconSlots.count, 45)
        XCTAssertEqual(Set(AppearanceCustom.iconSlots.map(\.id)).count,
                       45)
        XCTAssertEqual(AppearanceCustom.iconValueName(nil), "跟随主题")
        XCTAssertEqual(AppearanceCustom.iconValueName("#FF9500"),
                       "自定义")
        XCTAssertEqual(AppearanceCustom.iconValueName("whale"), "深海蓝")
        // 设置 23 项默认各有自己的颜色，且互不重复；
        // 用户选了黑白灰时仍以用户选择为准。
        let settingsSlots = AppearanceCustom.iconSlots
            .filter { $0.group == "设置" }
        XCTAssertEqual(settingsSlots.count, 23)
        XCTAssertEqual(
            AppearanceCustom.defaultSettingsIconValues.count, 23)
        XCTAssertEqual(
            Set(AppearanceCustom.defaultSettingsIconValues.keys),
            Set(settingsSlots.map(\.id)))
        XCTAssertEqual(
            Set(AppearanceCustom.defaultSettingsIconValues.values)
                .count, 23)
        for slot in settingsSlots {
            XCTAssertNotNil(AppearanceCustom
                .resolvedSettingsIconColor(
                    slot: slot.id, overridesRaw: "",
                    isLight: true), slot.id)
            XCTAssertNotNil(AppearanceCustom
                .resolvedSettingsIconColor(
                    slot: slot.id,
                    overridesRaw: "\(slot.id)=mono",
                    isLight: false), slot.id)
        }
        XCTAssertEqual(AppearanceCustom.iconValueName(
            nil, slot: "settings.subscription"), "默认彩色")
    }

    func testIconColorSchemesPreset() {
        // 内置几款现成配色，点一款整套换，不用逐个调。
        XCTAssertEqual(AppearanceCustom.iconColorSchemes.count, 7)
        XCTAssertEqual(
            Set(AppearanceCustom.iconColorSchemes.map(\.id)).count, 7)
        XCTAssertEqual(AppearanceCustom.defaultIconColorScheme,
                       "follow")
        // 跟随主题 = 空覆盖（默认不变）；其余每款盖满全部槽位。
        XCTAssertTrue(AppearanceCustom
            .iconOverrides(forScheme: "follow").isEmpty)
        XCTAssertTrue(AppearanceCustom
            .iconOverrides(forScheme: "unknown").isEmpty)
        for scheme in AppearanceCustom.iconColorSchemes
        where scheme.id != "follow" {
            let overrides = AppearanceCustom
                .iconOverrides(forScheme: scheme.id)
            XCTAssertEqual(overrides.count,
                           AppearanceCustom.iconSlots.count,
                           scheme.id)
            XCTAssertEqual(Set(overrides.keys),
                           Set(AppearanceCustom.iconSlots.map(\.id)),
                           scheme.id)
            // 序列化后能认出是哪一款（设置里高亮选中款）。
            let raw = AppearanceCustom
                .serializeIconOverrides(overrides)
            XCTAssertEqual(AppearanceCustom
                .matchingIconColorScheme(overridesRaw: raw),
                           scheme.id)
            XCTAssertFalse(AppearanceCustom
                .iconColorSchemePreview(scheme.id, isLight: true)
                .isEmpty)
        }
        XCTAssertEqual(AppearanceCustom
            .matchingIconColorScheme(overridesRaw: ""), "follow")
        // 在一款基础上逐个改一个，就不再是那一款（自定义）。
        var tweaked = AppearanceCustom
            .iconOverrides(forScheme: "system")
        tweaked["tab.now"] = "#123456"
        XCTAssertNil(AppearanceCustom.matchingIconColorScheme(
            overridesRaw: AppearanceCustom
                .serializeIconOverrides(tweaked)))
        XCTAssertEqual(AppearanceCustom
            .iconColorSchemeName("whale"), "深海鲸鱼")
        XCTAssertEqual(AppearanceCustom
            .iconColorSchemeName("unknown"), "跟随主题")
    }

    func testColorThemePresets() {
        // 配色主题整套一键换：经典默认不变，其余每款
        // 主题色/背景色/图标配色齐全且能被反推认出。
        XCTAssertEqual(ColorThemes.presets.count, 15)
        XCTAssertEqual(
            Set(ColorThemes.presets.map(\.id)).count, 15)
        let classic = ColorThemes.preset(ColorThemes.classicID)
        XCTAssertNotNil(classic)
        XCTAssertNil(classic?.accentHex)
        XCTAssertNil(classic?.backgroundHex)
        XCTAssertTrue(classic?.iconPalette.isEmpty ?? false)
        // 默认设置 = 经典。
        XCTAssertEqual(ColorThemes.matching(
            accentChoice: "mono", accentCustomHex: "#0A84FF",
            backgroundChoice: "default",
            backgroundCustomHex: "#F5F0E8",
            iconOverridesRaw: "", style: "glass",
            ambient: 0.5, glass: 0.5), "classic")
        for preset in ColorThemes.presets
        where preset.id != ColorThemes.classicID {
            XCTAssertNotNil(preset.accentHex.flatMap {
                ThemeRGB.parse(hex: $0) }, preset.id)
            XCTAssertNotNil(preset.backgroundHex.flatMap {
                ThemeRGB.parse(hex: $0) }, preset.id)
            XCTAssertFalse(preset.iconPalette.isEmpty, preset.id)
            for hex in preset.iconPalette {
                XCTAssertNotNil(ThemeRGB.parse(hex: hex),
                                "\(preset.id) \(hex)")
            }
            let overrides = ColorThemes.iconOverrides(for: preset)
            XCTAssertEqual(overrides.count,
                           AppearanceCustom.iconSlots.count,
                           preset.id)
            // 套上这款的全部设置后能认出是它（高亮选中）。
            XCTAssertEqual(ColorThemes.matching(
                accentChoice: "custom",
                accentCustomHex: preset.accentHex ?? "",
                backgroundChoice: "custom",
                backgroundCustomHex: preset.backgroundHex ?? "",
                iconOverridesRaw: AppearanceCustom
                    .serializeIconOverrides(overrides),
                style: preset.style, ambient: preset.ambient,
                glass: preset.glass), preset.id)
        }
        // 逐项微调过（改氛围）就不再是那一款 → 自定。
        let whale = ColorThemes.preset("whale")!
        XCTAssertNil(ColorThemes.matching(
            accentChoice: "custom",
            accentCustomHex: whale.accentHex ?? "",
            backgroundChoice: "custom",
            backgroundCustomHex: whale.backgroundHex ?? "",
            iconOverridesRaw: AppearanceCustom
                .serializeIconOverrides(
                    ColorThemes.iconOverrides(for: whale)),
            style: whale.style, ambient: 0.9, glass: whale.glass))
        XCTAssertEqual(ColorThemes.name(nil), "自定")
        XCTAssertEqual(ColorThemes.name("whale"), "深海鲸鱼")
    }

    func testIconStylesSelectable() {
        // 六款图标样式，默认原生线条，id 不重复。
        XCTAssertEqual(AppearanceCustom.iconStyleChoices.count, 6)
        XCTAssertEqual(
            Set(AppearanceCustom.iconStyleChoices.map(\.id)).count, 6)
        XCTAssertEqual(AppearanceCustom.defaultIconStyle, "classic")
        XCTAssertEqual(AppearanceCustom.iconStyleName("classic"),
                       "原生线条")
        XCTAssertEqual(AppearanceCustom.iconStyleName("unknown"),
                       "原生线条")
        // 原生/未知样式保持原符号；实心/徽章换实心版，
        // 没有实心版的保持原样不空白。
        XCTAssertEqual(AppearanceCustom.symbolName(
            base: "heart", style: "classic"), "heart")
        XCTAssertEqual(AppearanceCustom.symbolName(
            base: "heart", style: "unknown"), "heart")
        XCTAssertEqual(AppearanceCustom.symbolName(
            base: "heart", style: "filled"), "heart.fill")
        XCTAssertEqual(AppearanceCustom.symbolName(
            base: "gearshape", style: "badge"), "gearshape.fill")
        XCTAssertEqual(AppearanceCustom.symbolName(
            base: "sparkles", style: "filled"), "sparkles")
        XCTAssertEqual(AppearanceCustom.symbolName(
            base: "heart", style: "droplet"), "heart")
    }

    func testSettingsAssistantFigureStates() {
        // 设置页助手形象四状态：工作/休息/高兴/无奈，
        // 各对应一段本人视频，轮换一圈回到起点。
        XCTAssertEqual(AssistantFigureState.allCases.map(\.label),
                       ["工作", "休息", "高兴", "无奈"])
        XCTAssertEqual(AssistantFigureState.working.mood, .working)
        XCTAssertEqual(AssistantFigureState.resting.mood, .playing)
        XCTAssertEqual(AssistantFigureState.happy.mood, .idle)
        XCTAssertEqual(AssistantFigureState.helpless.mood, .making)
        XCTAssertEqual(AssistantFigureState.working.next, .resting)
        XCTAssertEqual(AssistantFigureState.helpless.next, .working)
        for state in AssistantFigureState.allCases {
            XCTAssertFalse(state.line.isEmpty)
            XCTAssertFalse(state.icon.isEmpty)
        }
    }

    func testExtraDrives() {
        // 网盘扩到十家：扫码四家（阿里/夸克/UC/115）+ 其余登录方式。
        XCTAssertEqual(DriveKind.allCases.count, 10)
        XCTAssertEqual(DriveKind.allCases.filter(\.isQRLogin).count, 4)
        XCTAssertTrue(DriveKind.uc.isQRLogin)
        XCTAssertEqual(DriveKind.alist.label, "AList / OpenList")
        XCTAssertEqual(QRDriveProvider.allCases.count, 4)
        XCTAssertEqual(QRDriveProvider.uc.kind, .uc)

        // 百度：只粘 BDUSS 值也能拼 Cookie；列表解析分目录/文件。
        XCTAssertEqual(ExtraDriveClient.baiduCookie("abc"), "BDUSS=abc")
        XCTAssertEqual(ExtraDriveClient.baiduCookie("BDUSS=a; STOKEN=b"),
                       "BDUSS=a; STOKEN=b")
        let baidu = ExtraDriveClient.baiduItems(["list": [
            ["server_filename": "电影", "path": "/电影", "isdir": 1,
             "size": 0],
            ["server_filename": "a.mkv", "path": "/电影/a.mkv",
             "isdir": 0, "size": 123],
        ]])
        XCTAssertEqual(baidu.count, 2)
        XCTAssertTrue(baidu[0].isDirectory)
        XCTAssertEqual(baidu[1].size, 123)

        // 123：CRC32 已知值 + 签名确定性 + 列表/下载地址解析。
        XCTAssertEqual(ExtraDriveClient.crc32("123456789"), 0xCBF4_3926)
        let sign1 = ExtraDriveClient.pan123Sign(
            path: "/b/api/file/list/new", timestamp: 1_700_000_000,
            random: 42, nowStr: "202312240130")
        let sign2 = ExtraDriveClient.pan123Sign(
            path: "/b/api/file/list/new", timestamp: 1_700_000_000,
            random: 42, nowStr: "202312240130")
        XCTAssertEqual(sign1.0, sign2.0)
        XCTAssertEqual(sign1.1, sign2.1)
        XCTAssertTrue(sign1.1.hasPrefix("1700000000-42-"))
        let pan123 = ExtraDriveClient.pan123Items(["data": ["InfoList": [
            ["FileName": "剧集", "FileId": 10, "Type": 1, "Size": 0,
             "Etag": "", "S3KeyFlag": ""],
            ["FileName": "b.mp4", "FileId": 11, "Type": 2, "Size": 99,
             "Etag": "etag1", "S3KeyFlag": "s3flag"],
        ]]])
        XCTAssertTrue(pan123[0].isDirectory)
        XCTAssertEqual(pan123[1].pickCode, "etag1|s3flag")
        let encoded = Data("https://cdn.example.com/b.mp4".utf8)
            .base64EncodedString()
        XCTAssertEqual(
            ExtraDriveClient.pan123DownloadURL(
                ["data": ["DownloadUrl":
                    "https://www.123pan.com/s/x?params=\(encoded)"]]),
            "https://cdn.example.com/b.mp4")

        // 天翼：folderList + fileList 合并，id 数字/字符串都认。
        let tianyi = ExtraDriveClient.tianyiItems(["fileListAO": [
            "count": 2,
            "folderList": [["id": 123, "name": "文件夹"]],
            "fileList": [["id": "456", "name": "c.mkv", "size": 7]],
        ]])
        XCTAssertEqual(tianyi.count, 2)
        XCTAssertTrue(tianyi[0].isDirectory)
        XCTAssertEqual(tianyi[0].path, "123")
        XCTAssertEqual(tianyi[1].path, "456")

        // 移动：Authorization 去 Basic 前缀；列表字段兼容。
        XCTAssertEqual(ExtraDriveClient.yun139Auth("Basic abc123"),
                       "abc123")
        XCTAssertEqual(ExtraDriveClient.yun139Auth("abc123"), "abc123")
        let yun139 = ExtraDriveClient.yun139Items(["data": ["items": [
            ["fileId": "f1", "name": "目录", "type": "folder"],
            ["fileId": "f2", "name": "d.mp4", "type": "file",
             "size": 55],
        ]]])
        XCTAssertTrue(yun139[0].isDirectory)
        XCTAssertEqual(yun139[1].size, 55)
        XCTAssertEqual(
            ExtraDriveClient.yun139DownloadURL(
                ["data": ["cdnUrl": "https://cdn.example.com/d.mp4"]]),
            "https://cdn.example.com/d.mp4")

        // WebDAV 预设含坚果云等，id 不重复。
        XCTAssertTrue(WebDAVPreset.all.contains { $0.name == "坚果云" })
        XCTAssertEqual(Set(WebDAVPreset.all.map(\.id)).count,
                       WebDAVPreset.all.count)
    }

    func testBottomTabBarMoreOverflow() {
        // 不超过 5 个：全部直达，没有「更多」。
        let five: [AppTab] = [.now, .sources, .discover, .live, .settings]
        XCTAssertFalse(BottomTabBarLayout.hasMore(tabCount: 4))
        XCTAssertFalse(BottomTabBarLayout.hasMore(tabCount: 5))
        XCTAssertEqual(BottomTabBarLayout.primaryTabs(five), five)
        XCTAssertTrue(BottomTabBarLayout.overflowTabs(five).isEmpty)
        XCTAssertFalse(BottomTabBarLayout.isSelectionInMore(
            .settings, tabs: five))

        // 超过 5 个：前 4 个直达，第 5 格「更多」，
        // 其余按原顺序收进「更多」。
        let eight: [AppTab] = [.now, .sources, .discover, .settings,
                               .live, .search, .favorites, .drive]
        XCTAssertTrue(BottomTabBarLayout.hasMore(tabCount: 6))
        XCTAssertTrue(BottomTabBarLayout.hasMore(tabCount: 10))
        XCTAssertEqual(BottomTabBarLayout.primaryTabs(eight),
                       [.now, .sources, .discover, .settings])
        XCTAssertEqual(BottomTabBarLayout.overflowTabs(eight),
                       [.live, .search, .favorites, .drive])
        // 当前页在「更多」里时「更多」格亮选中；直达页不亮。
        XCTAssertTrue(BottomTabBarLayout.isSelectionInMore(
            .search, tabs: eight))
        XCTAssertFalse(BottomTabBarLayout.isSelectionInMore(
            .discover, tabs: eight))
        // 刚好 6 个也收：前 4 直达 + 更多里 2 个。
        let six = Array(eight.prefix(6))
        XCTAssertEqual(BottomTabBarLayout.primaryTabs(six).count, 4)
        XCTAssertEqual(BottomTabBarLayout.overflowTabs(six),
                       [.live, .search])
        // 打开默认发现页；发现被关掉/隐藏时落第一个可用页。
        XCTAssertEqual(AppTab.defaultSelection, .discover)
        XCTAssertEqual(AppTab.initialSelection(
            tabs: [.now, .sources, .discover, .settings]),
            .discover)
        XCTAssertEqual(AppTab.initialSelection(
            tabs: [.now, .settings]), .now)
        XCTAssertEqual(AppTab.initialSelection(tabs: []), .now)
    }

    func testKeyboardBottomBarPolicy() {
        // 键盘升起：底栏收起、内容留白归零，不悬在键盘上方。
        XCTAssertFalse(KeyboardBarPolicy.shouldShowBottomBar(
            keyboardVisible: true, playerActive: false,
            usePadShell: false))
        XCTAssertEqual(KeyboardBarPolicy.bottomClearance(
            keyboardVisible: true, playerActive: false,
            usePadShell: false, tabBarHidden: false), 0)
        // 键盘落下：底栏回来、留白恢复。
        XCTAssertTrue(KeyboardBarPolicy.shouldShowBottomBar(
            keyboardVisible: false, playerActive: false,
            usePadShell: false))
        XCTAssertEqual(KeyboardBarPolicy.bottomClearance(
            keyboardVisible: false, playerActive: false,
            usePadShell: false, tabBarHidden: false), 68)
        XCTAssertEqual(KeyboardBarPolicy.bottomClearance(
            keyboardVisible: false, playerActive: false,
            usePadShell: false, tabBarHidden: true), 14)
        // 播放全屏 / iPad 侧栏照旧不显示底栏。
        XCTAssertFalse(KeyboardBarPolicy.shouldShowBottomBar(
            keyboardVisible: false, playerActive: true,
            usePadShell: false))
        XCTAssertFalse(KeyboardBarPolicy.shouldShowBottomBar(
            keyboardVisible: false, playerActive: false,
            usePadShell: true))
        XCTAssertEqual(KeyboardBarPolicy.bottomClearance(
            keyboardVisible: false, playerActive: false,
            usePadShell: true, tabBarHidden: false), 18)
    }

    func testPlaybackFloatingCardLayout() {
        // 横屏手机：小卡只占右侧一小块，不撑满整屏。
        let landscape = PlaybackFloatingCardLayout.width(
            containerWidth: 852, containerHeight: 393)
        XCTAssertEqual(landscape, 300, accuracy: 0.1)
        XCTAssertLessThan(landscape, 852 * 0.4)
        // 竖屏留边；高度封顶，横屏不顶满上下。
        XCTAssertEqual(
            PlaybackFloatingCardLayout.width(
                containerWidth: 393, containerHeight: 852),
            340, accuracy: 0.1)
        XCTAssertEqual(
            PlaybackFloatingCardLayout.maxHeight(
                containerHeight: 393),
            320, accuracy: 0.1)
        XCTAssertLessThan(
            PlaybackFloatingCardLayout.maxHeight(
                containerHeight: 393), 393)
    }

    func testPadLayoutShellAndColumns() {
        // iPad 大窗用侧栏外壳；分屏小窗/手机回底栏。
        XCTAssertTrue(PadLayout.useShell(isPad: true, width: 1180))
        XCTAssertTrue(PadLayout.useShell(isPad: true, width: 820))
        XCTAssertFalse(PadLayout.useShell(isPad: true, width: 500))
        XCTAssertFalse(PadLayout.useShell(isPad: false, width: 1180))
        // 发现列数：手机档位不变，iPad 每档多两列、上限 7。
        XCTAssertEqual(PadLayout.discoverColumns(
            base: 3, cardScale: 1, isPad: false), 3)
        XCTAssertEqual(PadLayout.discoverColumns(
            base: 3, cardScale: 1, isPad: true), 5)
        XCTAssertEqual(PadLayout.discoverColumns(
            base: 4, cardScale: 1, isPad: true), 6)
        XCTAssertEqual(PadLayout.discoverColumns(
            base: 4, cardScale: 0.6, isPad: true), 7)
        XCTAssertEqual(PadLayout.discoverColumns(
            base: 2, cardScale: 1.6, isPad: true), 3)
        // iPad 竖屏（820×1180）一律顶栏、内容全宽；
        // 横屏（1180×820）恢复他选的侧栏，简化选择不被改。
        XCTAssertTrue(PadLayout.isPortraitWindow(
            width: 820, height: 1180))
        XCTAssertFalse(PadLayout.isPortraitWindow(
            width: 1180, height: 820))
        XCTAssertFalse(PadLayout.effectivePinned(
            pinned: true, width: 820, height: 1180))
        XCTAssertTrue(PadLayout.effectivePinned(
            pinned: true, width: 1180, height: 820))
        XCTAssertFalse(PadLayout.effectivePinned(
            pinned: false, width: 1180, height: 820))
        XCTAssertFalse(PadLayout.effectivePinned(
            pinned: false, width: 820, height: 1180))
    }

    func testPadSidebarPinAndSimplify() {
        // 置顶 = 左侧栏（内容左让位，栏只占沟槽不压界面）；
        // 简化 = 纯文字玻璃胶囊浮在海报上方（内容不让位，
        // 玻璃清透不压海报色）。
        XCTAssertEqual(PadLayout.sidebarWidth, 248)
        XCTAssertEqual(PadLayout.contentLeadingInset(pinned: true), 284)
        XCTAssertEqual(PadLayout.contentLeadingInset(pinned: false), 0)
        XCTAssertEqual(PadLayout.contentTopInset(pinned: true), 0)
        XCTAssertEqual(PadLayout.contentTopInset(pinned: false), 0)
        // 顶栏是居中纯文字小胶囊，不占满横屏。
        XCTAssertEqual(PadLayout.topBarHeight, 46)
        // 顶栏字体和挂件同一套系统字（15pt 半粗/加粗），
        // 隶变体太细压亮海报看不见，已撤。
        XCTAssertEqual(PadLayout.topBarFontSize, 15)
        // 侧栏浮动面板：四边留边距、大圆角，浮在背景上。
        XCTAssertEqual(PadLayout.sidebarMargin, 18)
        XCTAssertEqual(PadLayout.sidebarCornerRadius, 28)
        // 安全区让位装得下栏本身加边距呼吸。
        XCTAssertGreaterThan(PadLayout.contentLeadingInset(pinned: true),
                             PadLayout.sidebarWidth)
        // 长按置顶的页签排最前，后置顶的更靠前；设置不参与。
        let tabs: [AppTab] = [.now, .sources, .discover, .settings]
        XCTAssertEqual(
            PadSidebarOrder.ordered(tabs, pinnedRaw: "discover,now"),
            [.discover, .now, .sources])
        XCTAssertEqual(
            PadSidebarOrder.ordered(tabs, pinnedRaw: "settings,gone,now"),
            [.now, .sources, .discover])
        XCTAssertEqual(
            PadSidebarOrder.toggling(.discover, pinnedRaw: "now"),
            "discover,now")
        XCTAssertEqual(
            PadSidebarOrder.toggling(.now, pinnedRaw: "discover,now"),
            "discover")
        XCTAssertEqual(
            PadSidebarOrder.toggling(.settings, pinnedRaw: "now"),
            "now")
    }

    func testDeepSeaBrowseTokens() {
        // 深海影院节奏：大屏留白更宽，手机不浪费屏宽；
        // 货架圆角和侧栏/底栏同一家族。
        XCTAssertGreaterThan(DeepSeaBrowse.pagePadding(isPad: true),
                             DeepSeaBrowse.pagePadding(isPad: false))
        XCTAssertGreaterThan(DeepSeaBrowse.sectionSpacing(isPad: true),
                             DeepSeaBrowse.sectionSpacing(isPad: false))
        XCTAssertEqual(DeepSeaBrowse.shelfRadius, 26)
        XCTAssertLessThan(DeepSeaBrowse.cardRadius,
                          DeepSeaBrowse.shelfRadius)
    }

    func testAudioRouteSpeakerDefault() {
        // 没耳机、只剩听筒：默认扬声器（否则声音极小）。
        XCTAssertTrue(AudioRoute.shouldDefaultToSpeaker(
            outputPortRawValues: ["Receiver"]))
        // 戴耳机/蓝牙/AirPlay：绝不钉扬声器。
        for port in ["Headphones", "BluetoothA2DPOutput",
                     "BluetoothHFP", "USBAudio", "AirPlay"] {
            XCTAssertFalse(AudioRoute.shouldDefaultToSpeaker(
                outputPortRawValues: [port]), port)
            XCTAssertTrue(
                AudioRoute.externalOutputPortRawValues.contains(port))
        }
        // 已是扬声器或无输出：不用再设。
        XCTAssertFalse(AudioRoute.shouldDefaultToSpeaker(
            outputPortRawValues: ["Speaker"]))
        XCTAssertFalse(AudioRoute.shouldDefaultToSpeaker(
            outputPortRawValues: []))
    }

    func testPortraitInfoAndAutoLandscape() {
        // 选集大卡：有每集名显示集名，没有用源集名。
        XCTAssertEqual(PortraitPlayerLogic.episodeCardTitle(
            artworkName: "沈家灭门", episodeTitle: "第1集"),
            "沈家灭门")
        XCTAssertEqual(PortraitPlayerLogic.episodeCardTitle(
            artworkName: nil, episodeTitle: "第1集"), "第1集")
        XCTAssertEqual(PortraitPlayerLogic.episodeCardTitle(
            artworkName: "  ", episodeTitle: "第2集"), "第2集")
        // 自动横屏：转横切全屏、转竖回信息页，
        // 已是目标布局不动。
        XCTAssertEqual(PortraitPlayerLogic
            .autoLayoutFullscreen(windowLandscape: true,
                                  isFullscreen: false), true)
        XCTAssertEqual(PortraitPlayerLogic
            .autoLayoutFullscreen(windowLandscape: false,
                                  isFullscreen: true), false)
        XCTAssertNil(PortraitPlayerLogic
            .autoLayoutFullscreen(windowLandscape: true,
                                  isFullscreen: true))
        XCTAssertNil(PortraitPlayerLogic
            .autoLayoutFullscreen(windowLandscape: false,
                                  isFullscreen: false))
        // 回竖屏键：点播有影片信息就能回信息页，
        // 历史直接全屏进来也一样；直播/无信息不回。
        XCTAssertTrue(PortraitPlayerLogic
            .canReturnToPortraitInfo(isLive: false,
                                     hasVodItem: true))
        XCTAssertFalse(PortraitPlayerLogic
            .canReturnToPortraitInfo(isLive: true,
                                     hasVodItem: true))
        XCTAssertFalse(PortraitPlayerLogic
            .canReturnToPortraitInfo(isLive: false,
                                     hasVodItem: false))
        // 点了回竖屏、窗口还没转过来：仍横向也不许
        // 自动切回全屏；转到竖向落信息页。
        XCTAssertNil(PortraitPlayerLogic
            .autoLayoutFullscreen(
                windowLandscape: true, isFullscreen: false,
                returnToPortraitPending: true))
        XCTAssertEqual(PortraitPlayerLogic
            .autoLayoutFullscreen(
                windowLandscape: false, isFullscreen: false,
                returnToPortraitPending: true), false)
        XCTAssertEqual(PortraitPlayerLogic
            .autoLayoutFullscreen(
                windowLandscape: false, isFullscreen: true,
                returnToPortraitPending: true), false)
    }

    func testPlayerOrientationFollowsDevice() {
        // 平时跟随设备不自动掰方向；只有亲手点横屏
        // 才请求横屏，退出回竖屏页请求竖屏，其余放开。
        XCTAssertEqual(PortraitPlayerLogic
            .fullscreenOrientationAction(
                entering: true, returnToPortrait: false),
            .landscape)
        XCTAssertEqual(PortraitPlayerLogic
            .fullscreenOrientationAction(
                entering: false, returnToPortrait: true),
            .portrait)
        XCTAssertEqual(PortraitPlayerLogic
            .fullscreenOrientationAction(
                entering: false, returnToPortrait: false),
            .followDevice)
        // 窗口竖向就是竖向，横向就是横向，
        // 程序按当前窗口选布局。
        XCTAssertTrue(PortraitPlayerLogic.isWindowPortrait(
            width: 402, height: 874))
        XCTAssertFalse(PortraitPlayerLogic.isWindowLandscape(
            width: 402, height: 874))
        XCTAssertFalse(PortraitPlayerLogic.isWindowPortrait(
            width: 874, height: 402))
        XCTAssertTrue(PortraitPlayerLogic.isWindowLandscape(
            width: 874, height: 402))
        // iPad 同理：竖向信息页，横向全屏画面。
        XCTAssertTrue(PortraitPlayerLogic.isWindowPortrait(
            width: 820, height: 1180))
        XCTAssertTrue(PortraitPlayerLogic.isWindowLandscape(
            width: 1180, height: 820))
        // 尺寸还没量到：先按竖向，量到后立刻纠正。
        XCTAssertTrue(PortraitPlayerLogic.isWindowPortrait(
            width: 0, height: 0))
        XCTAssertFalse(PortraitPlayerLogic.isWindowLandscape(
            width: 0, height: 0))
        // 竖屏信息页只在窗口竖向时显示；转横向切全屏，
        // 转回竖向再回来（入口条件不变）。
        XCTAssertTrue(PortraitPlayerLogic.shouldUsePortrait(
            startsInPortrait: true, isLive: false,
            hasVodItem: true,
            windowWidth: 402, windowHeight: 874))
        XCTAssertFalse(PortraitPlayerLogic.shouldUsePortrait(
            startsInPortrait: true, isLive: false,
            hasVodItem: true,
            windowWidth: 874, windowHeight: 402))
        // 竖屏视频正常 16:9 空间：高度只由宽度决定，
        // 手机 402 宽约 226 高，iPad 820 宽约 461 高，
        // 不加高、不裁切。
        XCTAssertEqual(PortraitPlayerLogic.videoBoxHeight(
            width: 402), 402 * 9 / 16, accuracy: 0.5)
        XCTAssertEqual(PortraitPlayerLogic.videoBoxHeight(
            width: 820), 820 * 9 / 16, accuracy: 0.5)
        // 顶部位置跟随 16:9 视频高度自适应：屏越宽视频
        // 越高、让位按比例略增并夹住区间；量不到安全区
        // 也不压状态栏/灵动岛，真实安全区更大时用真实值。
        XCTAssertEqual(PortraitPlayerLogic.topInset(
            safeTop: 0, width: 402), 402 * 9 / 16 * 0.27,
            accuracy: 0.5)
        XCTAssertEqual(PortraitPlayerLogic.topInset(
            safeTop: 0, width: 320), 320 * 9 / 16 * 0.27,
            accuracy: 0.5)
        XCTAssertEqual(PortraitPlayerLogic.topInset(
            safeTop: 0, width: 820), 32, accuracy: 0.5)
        XCTAssertEqual(PortraitPlayerLogic.topInset(
            safeTop: 70, width: 402), 70)
        // 左边缘滑动返回：边缘起手横滑过 90 才返回，
        // 中间起手、竖滑、滑太短都不返回。
        XCTAssertTrue(PortraitPlayerLogic.shouldSwipeBack(
            startX: 10, translationWidth: 120,
            translationHeight: 20))
        XCTAssertFalse(PortraitPlayerLogic.shouldSwipeBack(
            startX: 200, translationWidth: 120,
            translationHeight: 20))
        XCTAssertFalse(PortraitPlayerLogic.shouldSwipeBack(
            startX: 10, translationWidth: 120,
            translationHeight: 120))
        XCTAssertFalse(PortraitPlayerLogic.shouldSwipeBack(
            startX: 10, translationWidth: 50,
            translationHeight: 5))
    }

    func testScrubThumbnailLogic() {
        // 时间桶：短片 2 秒、常规 5 秒、长片 10 秒。
        XCTAssertEqual(ScrubThumbnailLogic.bucketSeconds(
            duration: 300), 2)
        XCTAssertEqual(ScrubThumbnailLogic.bucketSeconds(
            duration: 3600), 5)
        XCTAssertEqual(ScrubThumbnailLogic.bucketSeconds(
            duration: 7200), 10)
        // 同一桶内位置取同一张略图，越界夹住。
        XCTAssertEqual(ScrubThumbnailLogic.bucket(
            for: 61, duration: 3600), 12)
        XCTAssertEqual(ScrubThumbnailLogic.bucket(
            for: 64, duration: 3600), 12)
        XCTAssertEqual(ScrubThumbnailLogic.bucket(
            for: -5, duration: 3600), 0)
        XCTAssertEqual(ScrubThumbnailLogic.bucketTime(
            bucket: 12, duration: 3600), 62.5)
        // 略图卡跟随滑块，两端不超出进度条。
        XCTAssertEqual(ScrubThumbnailLogic.previewX(
            fraction: 0, trackWidth: 600, previewWidth: 168), 0)
        XCTAssertEqual(ScrubThumbnailLogic.previewX(
            fraction: 1, trackWidth: 600, previewWidth: 168), 432)
        XCTAssertEqual(ScrubThumbnailLogic.previewX(
            fraction: 0.5, trackWidth: 600, previewWidth: 168),
            216, accuracy: 0.001)
        XCTAssertEqual(ScrubThumbnailLogic.previewX(
            fraction: 0.5, trackWidth: 100, previewWidth: 168), 0)
    }

    func testDefaultAppearanceIsDark() {
        // 默认深色；旧设备存了浅色也只在首次启动新版时切
        // 一次，之后用户切回浅色不再被覆盖。
        XCTAssertEqual(AppearanceCustom.defaultAppearance, "dark")
        let suite = "muse-dark-default-test"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defaults.set("light", forKey: AppearanceCustom.appearanceKey)
        AppearanceCustom.applyDarkDefaultMigration(defaults: defaults)
        XCTAssertEqual(
            defaults.string(forKey: AppearanceCustom.appearanceKey),
            "dark")
        defaults.set("light", forKey: AppearanceCustom.appearanceKey)
        AppearanceCustom.applyDarkDefaultMigration(defaults: defaults)
        XCTAssertEqual(
            defaults.string(forKey: AppearanceCustom.appearanceKey),
            "light")
        defaults.removePersistentDomain(forName: suite)
    }

    func testDarkModeOnAmberTextColor() {
        // 无色主按钮：浅色深底配白字，深色白底配黑字，
        // 不能再黑字压深底（真机反馈深色看不清）。
        XCTAssertFalse(Theme.onAmberIsBlack(
            isLight: true, accentLuminance: nil))
        XCTAssertTrue(Theme.onAmberIsBlack(
            isLight: false, accentLuminance: nil))
        // 主题色：深色系配白字，太亮的配黑字，明暗都一样。
        XCTAssertFalse(Theme.onAmberIsBlack(
            isLight: false, accentLuminance: 0.30))
        XCTAssertTrue(Theme.onAmberIsBlack(
            isLight: false, accentLuminance: 0.80))
        XCTAssertTrue(Theme.onAmberIsBlack(
            isLight: true, accentLuminance: 0.80))
    }

    func testPlayerControlsAutoHide() {
        func decision(isPlaying: Bool = true,
                      userPaused: Bool = false,
                      locked: Bool = false,
                      visible: Bool = true,
                      scrubbing: Bool = false,
                      panel: Bool = false)
            -> PlayerControlsAutoHideLogic.Decision {
            PlayerControlsAutoHideLogic.decision(
                isPlaying: isPlaying, userPaused: userPaused,
                controlsLocked: locked,
                controlsVisible: visible,
                isScrubbing: scrubbing, panelOpen: panel)
        }
        // 真在播、没人占着：4 秒无操作收起。
        XCTAssertEqual(decision(), .retract)
        XCTAssertEqual(PlayerControlsAutoHideLogic
            .autoHideSeconds, 4)
        // 缓冲/没起播、拖进度、面板开着：先等再查，
        // 不作废计时（旧逻辑这里作废，控件永不收）。
        XCTAssertEqual(decision(isPlaying: false),
                       .waitAndRetry)
        XCTAssertEqual(decision(scrubbing: true),
                       .waitAndRetry)
        XCTAssertEqual(decision(panel: true), .waitAndRetry)
        // 用户暂停/锁定/已收起：保持，不收。
        XCTAssertEqual(decision(isPlaying: false,
                                userPaused: true),
                       .keepVisible)
        XCTAssertEqual(decision(locked: true), .keepVisible)
        XCTAssertEqual(decision(visible: false),
                       .keepVisible)
    }

    func testPlayerProgressControlsAndDeviceStatus() {
        // 照参考视频重排（2026-12-25）：底部只露倍速
        // 胶囊，播放暂停在中间大键，选集/下一集带字
        // 胶囊，其余全收进齿轮「设置」面板列表。
        XCTAssertEqual(PlayerProgressControlLogic.primaryItems(
            hasPrevious: true, hasNext: true, hasFavorite: true),
            [.speed])
        XCTAssertEqual(PlayerProgressControlLogic.primaryItems(
            hasPrevious: false, hasNext: false,
            hasFavorite: false),
            [.speed])
        XCTAssertEqual(PlayerProgressControlLogic.menuItems(),
            [.resolution, .subtitles, .audioTrack, .aspect,
             .kernel, .lineInfo, .favorite, .assistant,
             .lock, .fullscreen])
        // 圆形键尺寸：横屏 48、窄屏 40，一排 13 个
        // 横屏正好放下，窄屏横滑看全不挤。
        XCTAssertEqual(PlayerProgressControlLogic
            .circleDiameter(containerWidth: 844), 48)
        XCTAssertEqual(PlayerProgressControlLogic
            .circleDiameter(containerWidth: 390), 40)
        XCTAssertEqual(PlayerProgressControlLogic
            .circleRowWidth(itemCount: 11,
                            containerWidth: 844), 628)
        XCTAssertEqual(PlayerProgressControlLogic
            .circleRowWidth(itemCount: 0,
                            containerWidth: 844), 0)
        // 还原参数与 1180×820 效果图同源量取：
        // 顶栏 52、中央播放 90、两侧 68、底部胶囊
        // 44；手机横屏收一档但点按区不小于 44。
        let padLayout = PlayerControlsFidelityLayout(
            containerWidth: 1180)
        XCTAssertTrue(padLayout.isLarge)
        XCTAssertEqual(padLayout.edgeInset, 28)
        XCTAssertEqual(padLayout.topInset, 26)
        XCTAssertEqual(padLayout.topButton, 52)
        XCTAssertEqual(padLayout.centerPlayButton, 90)
        XCTAssertEqual(padLayout.centerSideButton, 68)
        XCTAssertEqual(padLayout.centerSpacing, 59)
        XCTAssertEqual(padLayout.centerRowWidth, 344)
        XCTAssertEqual(padLayout.lockButton, 56)
        XCTAssertEqual(padLayout.skipWidth, 150)
        XCTAssertEqual(padLayout.bottomCapsuleHeight, 44)
        XCTAssertEqual(padLayout.chipHeight, 30)
        XCTAssertEqual(padLayout.progressThumb, 22)
        XCTAssertEqual(padLayout.bottomInset, 48)
        let phoneLayout = PlayerControlsFidelityLayout(
            containerWidth: 844)
        XCTAssertFalse(phoneLayout.isLarge)
        let compactLayout = PlayerControlsFidelityLayout(
            containerWidth: 667)
        XCTAssertFalse(compactLayout.isLarge)
        XCTAssertGreaterThanOrEqual(
            compactLayout.topButton, 44)
        XCTAssertGreaterThanOrEqual(
            compactLayout.bottomCapsuleHeight, 40)
        // 暂停键图标/主字随播放状态变，键上无字靠图标认。
        XCTAssertEqual(PlayerProgressControlLogic.title(
            for: .playPause, isLive: false, isFullscreen: true,
            isFavorite: false, isPlaying: true), "暂停")
        XCTAssertEqual(PlayerProgressControlLogic.title(
            for: .playPause, isLive: false, isFullscreen: true,
            isFavorite: false, isPlaying: false), "播放")
        XCTAssertEqual(PlayerProgressControlLogic.icon(
            for: .playPause, isFullscreen: true,
            isFavorite: false, isPlaying: true), "pause.fill")
        XCTAssertEqual(PlayerProgressControlLogic.icon(
            for: .playPause, isFullscreen: true,
            isFavorite: false, isPlaying: false), "play.fill")
        // 菜单主字随直播/全屏/收藏状态变。
        XCTAssertEqual(PlayerProgressControlLogic.title(
            for: .previous, isLive: true, isFullscreen: true,
            isFavorite: false), "上一台")
        XCTAssertEqual(PlayerProgressControlLogic.title(
            for: .previous, isLive: false, isFullscreen: true,
            isFavorite: false), "上一集")
        XCTAssertEqual(PlayerProgressControlLogic.title(
            for: .fullscreen, isLive: false, isFullscreen: true,
            isFavorite: false), "退出全屏")
        XCTAssertEqual(PlayerProgressControlLogic.title(
            for: .favorite, isLive: false, isFullscreen: true,
            isFavorite: true), "已收藏")
        XCTAssertEqual(PlayerProgressControlLogic.title(
            for: .more, isLive: false, isFullscreen: true,
            isFavorite: false), "更多")
        // 右上角电量：0...1 转百分比，未知不显示，低电量提醒。
        XCTAssertEqual(PlayerDeviceStatusLogic.batteryPercent(
            level: 0.29), 29)
        XCTAssertEqual(PlayerDeviceStatusLogic.batteryPercent(
            level: 1), 100)
        XCTAssertEqual(PlayerDeviceStatusLogic.batteryPercent(
            level: 0), 0)
        XCTAssertNil(PlayerDeviceStatusLogic.batteryPercent(
            level: -1))
        XCTAssertTrue(PlayerDeviceStatusLogic.isLowBattery(
            percent: 20))
        XCTAssertFalse(PlayerDeviceStatusLogic.isLowBattery(
            percent: 21))
        XCTAssertFalse(PlayerDeviceStatusLogic.isLowBattery(
            percent: nil))
        // 百分比写在电池图标里：填充过半黑字、没过半白字。
        XCTAssertTrue(PlayerDeviceStatusLogic
            .batteryTextIsDark(percent: 81))
        XCTAssertTrue(PlayerDeviceStatusLogic
            .batteryTextIsDark(percent: 50))
        XCTAssertFalse(PlayerDeviceStatusLogic
            .batteryTextIsDark(percent: 29))
    }

    func testPlaybackResolutionAndLineInfo() {
        // 档位齐全、顺序自动→4K→…→360P，未知值回自动。
        XCTAssertEqual(PlaybackResolution.allCases.map(\.label),
                       ["自动", "4K", "2K", "1080P",
                        "720P", "480P", "360P"])
        XCTAssertEqual(PlaybackResolution.resolved("p720"), .p720)
        XCTAssertEqual(PlaybackResolution.resolved("不存在"), .auto)
        // 尺寸上限：短边定档、长边按 2.4:1 宽银幕
        // 给（1728×720 不被误杀），竖屏片宽高互换，
        // 自动不限（zero）。
        XCTAssertEqual(PlaybackResolution.p1080
            .maximumResolution(videoWidth: 1920,
                               videoHeight: 1080),
            CGSize(width: 2592, height: 1080))
        XCTAssertEqual(PlaybackResolution.p1080
            .maximumResolution(videoWidth: 1080,
                               videoHeight: 1920),
            CGSize(width: 1080, height: 2592))
        XCTAssertEqual(PlaybackResolution.p720.longSide, 1728)
        XCTAssertEqual(PlaybackResolution.auto
            .maximumResolution(videoWidth: 1920,
                               videoHeight: 1080), .zero)
        // 码率上限随档位递减；用户档与自救降档取更低，
        // 任一不限听另一个，都不限才是 0。
        XCTAssertGreaterThan(PlaybackResolution.p2160.peakBitRate,
                             PlaybackResolution.p1080.peakBitRate)
        XCTAssertGreaterThan(PlaybackResolution.p1080.peakBitRate,
                             PlaybackResolution.p360.peakBitRate)
        XCTAssertEqual(PlaybackResolution
            .effectivePeakBitRate(userCap: 5_000_000,
                                  stallCap: 2_500_000),
            2_500_000)
        XCTAssertEqual(PlaybackResolution
            .effectivePeakBitRate(userCap: 1_000_000,
                                  stallCap: 2_500_000),
            1_000_000)
        XCTAssertEqual(PlaybackResolution
            .effectivePeakBitRate(userCap: 5_000_000,
                                  stallCap: 0), 5_000_000)
        XCTAssertEqual(PlaybackResolution
            .effectivePeakBitRate(userCap: 0,
                                  stallCap: 2_500_000),
            2_500_000)
        XCTAssertEqual(PlaybackResolution
            .effectivePeakBitRate(userCap: 0, stallCap: 0), 0)
        // 起播先低档出画：点播自动封 1.6Mbps，
        // 用户更低档优先，直播不套起播档。
        XCTAssertEqual(PlaybackResolution
            .startupPeakBitRate(userCap: 0, stallCap: 0,
                                isLive: false),
            1_600_000)
        // 升档要等缓冲攒够：顺播 8 秒但前方只剩
        // 2 秒不升，攒够 6 秒升，20 秒兜底升。
        XCTAssertFalse(PlaybackResolution
            .shouldReleaseStartupCap(
                playedSeconds: 8, bufferedAheadSeconds: 2))
        XCTAssertTrue(PlaybackResolution
            .shouldReleaseStartupCap(
                playedSeconds: 8, bufferedAheadSeconds: 6))
        XCTAssertTrue(PlaybackResolution
            .shouldReleaseStartupCap(
                playedSeconds: 20, bufferedAheadSeconds: 0))
        XCTAssertFalse(PlaybackResolution
            .shouldReleaseStartupCap(
                playedSeconds: 7, bufferedAheadSeconds: 30))
        XCTAssertEqual(PlaybackResolution
            .startupPeakBitRate(userCap: 1_000_000,
                                stallCap: 0, isLive: false),
            1_000_000)
        XCTAssertEqual(PlaybackResolution
            .startupPeakBitRate(userCap: 0, stallCap: 0,
                                isLive: true), 0)
        XCTAssertEqual(PlaybackResolution.auto.mpvHLSBitrate,
                       "max")
        XCTAssertEqual(PlaybackResolution.p720.mpvHLSBitrate,
                       "5000000")
        // 实际档位标签按短边：1728×720 是 720P
        // 不是 2K；尺寸未知不编档位（胶囊显示自动）。
        XCTAssertEqual(PlaybackResolution.actualLabel(
            width: 1728, height: 720), "720P")
        XCTAssertEqual(PlaybackResolution.actualLabel(
            width: 3840, height: 2160), "4K")
        XCTAssertEqual(PlaybackResolution.actualLabel(
            width: 720, height: 1280), "720P")
        XCTAssertNil(PlaybackResolution.actualLabel(
            width: nil, height: nil))
        XCTAssertNil(PlaybackResolution.actualLabel(
            width: 0, height: 0))
        // master playlist 只解析真变体：音频与
        // I-FRAME 不算档，同尺寸留最高码率，按
        // 短边降序；CODECS 引号逗号不干扰。
        let master = """
        #EXTM3U
        #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="a",NAME="中文"
        #EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=854x480,CODECS="avc1.4d401f,mp4a.40.2"
        480.m3u8
        #EXT-X-STREAM-INF:CODECS="avc1.640028,mp4a.40.2",RESOLUTION=1728x720,BANDWIDTH=2500000
        720.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=1800000,RESOLUTION=1728x720
        720-low.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=6000000,RESOLUTION=1920x1080
        1080.m3u8
        #EXT-X-I-FRAME-STREAM-INF:BANDWIDTH=200000,RESOLUTION=1920x1080,URI="iframes.m3u8"
        #EXT-X-STREAM-INF:BANDWIDTH=128000
        audio-only.m3u8
        """
        let variants = HLSVariantParser.parse(master)
        XCTAssertEqual(variants.map(\.label),
                       ["1080P", "720P", "480P"])
        XCTAssertEqual(variants[1].width, 1728)
        XCTAssertEqual(variants[1].bandwidth, 2_500_000)
        XCTAssertEqual(variants[1].tier, .p720)
        // 单档媒体 playlist 没有变体，菜单只给
        // 自动 + 当前实际一档，不列假 2K/4K。
        let media = """
        #EXTM3U
        #EXT-X-TARGETDURATION:6
        #EXTINF:6.0,
        seg1.ts
        """
        XCTAssertTrue(HLSVariantParser.parse(media).isEmpty)
        // 菜单只露档位名，不带尺寸/码率说明字。
        // 标准档位一直都在、封顶到已知最高档：
        // 变体最高 1080P 就列到 360P，不列假 2K/4K；
        // 单档 720P 列 720P 以下各档封顶可选。
        XCTAssertEqual(ResolutionMenuLogic.options(
            variants: variants, currentWidth: 1728,
            currentHeight: 720).map(\.label),
            ["自动", "1080P", "720P", "480P", "360P"])
        XCTAssertEqual(ResolutionMenuLogic.options(
            variants: [], currentWidth: 1728,
            currentHeight: 720).map(\.label),
            ["自动", "720P", "480P", "360P"])
        XCTAssertEqual(ResolutionMenuLogic.options(
            variants: [], currentWidth: nil,
            currentHeight: nil).map(\.label),
            ["自动", "4K", "2K", "1080P", "720P",
             "480P", "360P"])
        // 线路信息：有什么显示什么，线路带第几条，
        // 服务器只露域名由调用方保证，这里锁组装。
        let rows = PlaybackLineInfoLogic.rows(
            siteName: "独播库", lineName: "线路一",
            lineIndex: 0, lineCount: 3,
            episodeTitle: "第8集", isLive: false,
            host: "cdn.example.com",
            selectedResolution: .p720,
            currentClarity: "720P（1280×720）",
            kernelBadge: "系统核 · HLS",
            speedLine: "3.2 MB/s", stateText: "播放中")
        XCTAssertEqual(rows.map(\.label),
                       ["线路", "片源", "集数", "服务器",
                        "分辨率", "已选档位", "内核",
                        "网速", "状态"])
        XCTAssertEqual(rows[0].value, "线路一（第 1/3 条）")
        XCTAssertEqual(rows[4].value, "720P（1280×720）")
        // 数据缺失不编造：没片源/集数/服务器/网速就不露，
        // 分辨率没就绪明说加载中 + 已选档。
        let sparse = PlaybackLineInfoLogic.rows(
            siteName: nil, lineName: nil, lineIndex: nil,
            lineCount: 0, episodeTitle: nil, isLive: true,
            host: nil, selectedResolution: .auto,
            currentClarity: nil, kernelBadge: "VLC 核 · TS",
            speedLine: nil, stateText: "缓冲中")
        XCTAssertEqual(sparse.map(\.label),
                       ["线路", "分辨率", "内核", "状态"])
        XCTAssertEqual(sparse[0].value, "直播线路")
        XCTAssertEqual(sparse[1].value, "加载中（已选 自动）")
    }

    func testBufferingAnimationStylesAndLogic() {
        // 六款与效果图一致，默认流光环；未知值回落默认。
        XCTAssertEqual(BufferingAnimationStyle.allCases.map(\.title),
                       ["流光环", "呼吸点", "涟漪",
                        "星轨", "光带", "水滴"])
        XCTAssertEqual(BufferingAnimationStyle.default, .flowRing)
        XCTAssertEqual(BufferingAnimationStyle.resolved("flowRing"),
                       .flowRing)
        XCTAssertEqual(BufferingAnimationStyle.resolved("不存在"),
                       .flowRing)
        // 旧版点阵存档迁移，不丢用户已选的那款。
        XCTAssertEqual(BufferingAnimationStyle.resolved("flow"),
                       .flowRing)
        XCTAssertEqual(BufferingAnimationStyle.resolved("breathing"),
                       .breathingDots)
        XCTAssertEqual(BufferingAnimationStyle.resolved("snow"),
                       .starOrbit)
        XCTAssertEqual(BufferingAnimationStyle.resolved("classic"),
                       .droplet)
        XCTAssertEqual(BufferingAnimationStyle.resolved("ripple"),
                       .ripple)
        XCTAssertEqual(BufferingAnimationStyle.resolved("ribbon"),
                       .ribbon)
        // 轻量封顶：每款一帧几十个元素，不吃内存。
        for style in BufferingAnimationStyle.allCases {
            XCTAssertLessThanOrEqual(style.elementCount, 32,
                                     "\(style)")
            XCTAssertGreaterThan(style.elementCount, 0, "\(style)")
        }
        // 周期相位始终落在 0...1，周期非法不崩。
        for time in [0.0, 1.7, 5.3, 100.25] {
            let phase = BufferingAnimationStyle.cyclePhase(
                time: time, period: 2.6)
            XCTAssertTrue((0...1).contains(phase))
        }
        XCTAssertEqual(BufferingAnimationStyle.cyclePhase(
            time: 3, period: 0), 0)
        // 显示判定：缓冲才显示，自己暂停不挡画面。
        XCTAssertTrue(PlaybackBufferingLogic.shouldShow(
            isBuffering: true, userPaused: false))
        XCTAssertFalse(PlaybackBufferingLogic.shouldShow(
            isBuffering: true, userPaused: true))
        XCTAssertFalse(PlaybackBufferingLogic.shouldShow(
            isBuffering: false, userPaused: false))
        // 没出过画面必须露缓冲层，哪怕内核误报不缓冲；
        // 用户暂停/自救终态不露。
        XCTAssertTrue(PlaybackBufferingLogic.shouldShow(
            isBuffering: false, hasStartedPlayback: false,
            userPaused: false, recoveryExhausted: false))
        XCTAssertFalse(PlaybackBufferingLogic.shouldShow(
            isBuffering: false, hasStartedPlayback: true,
            userPaused: false, recoveryExhausted: false))
        XCTAssertFalse(PlaybackBufferingLogic.shouldShow(
            isBuffering: false, hasStartedPlayback: false,
            userPaused: true, recoveryExhausted: false))
        XCTAssertFalse(PlaybackBufferingLogic.shouldShow(
            isBuffering: true, hasStartedPlayback: false,
            userPaused: false, recoveryExhausted: true))
        XCTAssertTrue(PlaybackBufferingLogic.isInitial(
            hasStartedPlayback: false))
        XCTAssertFalse(PlaybackBufferingLogic.isInitial(
            hasStartedPlayback: true))
        // 竖屏信息页缓冲层只占顶部视频框：文案离底
        // 收紧，不按全屏 118 顶出 16:9 框。
        XCTAssertEqual(PlaybackBufferingLogic
            .overlayBottomPadding(isCompact: true), 52)
        XCTAssertEqual(PlaybackBufferingLogic
            .overlayBottomPadding(isCompact: false), 118)
        // 播放提示小牌（C · 极简）：圆角/内边距/进度光
        // 尺寸锁死，普通提示 4.5 秒自动收起不用点；
        // 进度光占比始终在轨道内往返，不冒充真实进度。
        XCTAssertEqual(PlaybackNoticeBannerLayout.cornerRadius, 14)
        XCTAssertEqual(PlaybackNoticeBannerLayout.progressHeight, 2.5)
        XCTAssertEqual(PlaybackNoticeBannerLayout
            .autoDismissSeconds, 4.5)
        for t in [0.0, 0.6, 1.2, 1.8, 2.4, 7.7] {
            let f = PlaybackNoticeBannerLayout.progressFraction(
                at: Date(timeIntervalSinceReferenceDate: t))
            XCTAssertTrue((0.18...0.82).contains(f), "\(t): \(f)")
        }
        // AVPlayer 判定：没 ready / 在等数据都算缓冲；
        // buffer 空但能顺播不算，免得闪一下。
        XCTAssertTrue(PlaybackBufferingLogic.avPlayerIsBuffering(
            itemReady: false, bufferEmpty: false,
            waiting: false, likelyToKeepUp: true))
        XCTAssertTrue(PlaybackBufferingLogic.avPlayerIsBuffering(
            itemReady: true, bufferEmpty: false,
            waiting: true, likelyToKeepUp: true))
        XCTAssertTrue(PlaybackBufferingLogic.avPlayerIsBuffering(
            itemReady: true, bufferEmpty: true,
            waiting: false, likelyToKeepUp: false))
        XCTAssertFalse(PlaybackBufferingLogic.avPlayerIsBuffering(
            itemReady: true, bufferEmpty: true,
            waiting: false, likelyToKeepUp: true))
        XCTAssertFalse(PlaybackBufferingLogic.avPlayerIsBuffering(
            itemReady: true, bufferEmpty: false,
            waiting: false, likelyToKeepUp: true))
    }

    func testPlaybackOptimizationLogic() {
        // 失败分类：格式/解码不支持立刻换核，
        // 网络错误先重连，未知不乱判。
        XCTAssertEqual(PlaybackFailureClassifier.kind(
            avErrorCode: .fileFormatNotRecognized),
            .unsupported)
        XCTAssertEqual(PlaybackFailureClassifier.kind(
            avErrorCode: .decodeFailed), .unsupported)
        XCTAssertEqual(PlaybackFailureClassifier.kind(
            avErrorCode: .decoderNotFound), .unsupported)
        XCTAssertEqual(PlaybackFailureClassifier.kind(
            error: NSError(domain: NSURLErrorDomain,
                           code: NSURLErrorTimedOut)),
            .network)
        XCTAssertEqual(PlaybackFailureClassifier.kind(
            error: nil), .unknown)
        // 没出画面就失败：默认/自动立刻换核；已出
        // 画面或直播先重连；原地自救恢复允许。
        if case .switchKernel = KernelFallbackPlanner.nextAction(
            current: .system, preference: "auto",
            failure: .network, attempt: 0, isLive: false,
            otherKernelCanPlay: true,
            hasStartedPlayback: false) {
        } else { XCTFail("没出画面应换核") }
        if case .switchKernel = KernelFallbackPlanner.nextAction(
            current: .system, preference: "av",
            failure: .network, attempt: 1, isLive: false,
            otherKernelCanPlay: true,
            hasStartedPlayback: false) {
        } else { XCTFail("没出画面应换核") }
        if case .reconnect = KernelFallbackPlanner.nextAction(
            current: .system, preference: "auto",
            failure: .network, attempt: 1, isLive: false,
            otherKernelCanPlay: true,
            hasStartedPlayback: true) {
        } else { XCTFail("已出画面断线应重连") }
        if case .reconnect = KernelFallbackPlanner.nextAction(
            current: .system, preference: "auto",
            failure: .network, attempt: 1, isLive: true,
            otherKernelCanPlay: true,
            hasStartedPlayback: false) {
        } else { XCTFail("直播失败应先重连") }
        // 没出画面且无核可换：不再同核重连死线，
        // 直接收尾自动换线。
        if case .giveUp = KernelFallbackPlanner.nextAction(
            current: .strong, preference: "auto",
            failure: .network, attempt: 0, isLive: false,
            otherKernelCanPlay: false,
            tried: [.system, .vlc],
            hasStartedPlayback: false) {
        } else { XCTFail("无核可换应收尾换线") }
        XCTAssertTrue(PlaybackWatchdog.shouldRecoverInPlace(
            hasStartedPlayback: true, isLive: false,
            recoveryAttempt: 0, isExternalKernel: false))
        // 卡顿通知去重：3 秒内同一次卡顿只记一次。
        let now = Date()
        XCTAssertTrue(StallEscalation.shouldRecordStall(
            lastRecorded: nil, now: now))
        XCTAssertFalse(StallEscalation.shouldRecordStall(
            lastRecorded: now, now: now.addingTimeInterval(1)))
        XCTAssertTrue(StallEscalation.shouldRecordStall(
            lastRecorded: now, now: now.addingTimeInterval(3)))
        // seek 容差：点播快进 1 秒、拖动 2 秒、
        // 直播 0（不跳出直播边缘）。
        XCTAssertEqual(PlaybackSeekLogic.toleranceSeconds(
            isLive: false), 1)
        XCTAssertEqual(PlaybackSeekLogic.toleranceSeconds(
            isLive: false, isScrub: true), 2)
        XCTAssertEqual(PlaybackSeekLogic.toleranceSeconds(
            isLive: true, isScrub: true), 0)
        // 缓冲状态没变不写界面，变了/刚出画面才写。
        XCTAssertFalse(PlaybackBufferingWriteLogic.shouldWrite(
            currentBuffering: true, nextBuffering: true,
            markStarted: false, hasStartedPlayback: false))
        XCTAssertFalse(PlaybackBufferingWriteLogic.shouldWrite(
            currentBuffering: false, nextBuffering: false,
            markStarted: true, hasStartedPlayback: true))
        XCTAssertTrue(PlaybackBufferingWriteLogic.shouldWrite(
            currentBuffering: false, nextBuffering: false,
            markStarted: true, hasStartedPlayback: false))
        XCTAssertTrue(PlaybackBufferingWriteLogic.shouldWrite(
            currentBuffering: true, nextBuffering: false,
            markStarted: false, hasStartedPlayback: true))
    }

    func testPortraitPlayerLogic() {
        // 竖屏页只给点播且有影片信息的入口，直播保持全屏。
        XCTAssertTrue(PortraitPlayerLogic.shouldUsePortrait(
            startsInPortrait: true, isLive: false,
            hasVodItem: true))
        XCTAssertFalse(PortraitPlayerLogic.shouldUsePortrait(
            startsInPortrait: true, isLive: true,
            hasVodItem: true))
        XCTAssertFalse(PortraitPlayerLogic.shouldUsePortrait(
            startsInPortrait: false, isLive: false,
            hasVodItem: true))
        XCTAssertFalse(PortraitPlayerLogic.shouldUsePortrait(
            startsInPortrait: true, isLive: false,
            hasVodItem: false))
        // 正在播放/历史续播入口不写死全屏后：
        // 手机竖窗进信息页，横窗走全屏。
        XCTAssertTrue(PortraitPlayerLogic.shouldUsePortrait(
            startsInPortrait: true, isLive: false,
            hasVodItem: true,
            windowWidth: 393, windowHeight: 852))
        XCTAssertFalse(PortraitPlayerLogic.shouldUsePortrait(
            startsInPortrait: true, isLive: false,
            hasVodItem: true,
            windowWidth: 852, windowHeight: 393))
        // 助手输入条：不用才收回，打字/听写/有字不打断。
        XCTAssertTrue(PortraitPlayerLogic
            .assistantBarShouldRetract(
                isFocused: false, isListening: false, input: ""))
        XCTAssertFalse(PortraitPlayerLogic
            .assistantBarShouldRetract(
                isFocused: true, isListening: false, input: ""))
        XCTAssertFalse(PortraitPlayerLogic
            .assistantBarShouldRetract(
                isFocused: false, isListening: true, input: ""))
        XCTAssertFalse(PortraitPlayerLogic
            .assistantBarShouldRetract(
                isFocused: false, isListening: false,
                input: "暂停"))
        // 豆瓣评分解析：条目页 v:average 抠得出，坏数据不编造。
        XCTAssertEqual(PortraitPlayerLogic.doubanRating(
            fromHTML: "<strong property=\"v:average\"> 8.0 </strong>"),
            "8.0")
        XCTAssertNil(PortraitPlayerLogic.doubanRating(
            fromHTML: "<strong property=\"v:average\"></strong>"))
        XCTAssertNil(PortraitPlayerLogic.doubanRating(
            fromHTML: "没有评分"))
        // 评分匹配：同名+同年优先，模糊同名不对年不认。
        XCTAssertEqual(PortraitPlayerLogic.bestRatingIndex(
            titles: ["庆余年", "庆余年2"],
            years: ["2019", "2024"],
            wantedTitle: "庆余年2", wantedYear: "2024"), 1)
        XCTAssertNil(PortraitPlayerLogic.bestRatingIndex(
            titles: ["庆余年外传"], years: ["2020"],
            wantedTitle: "庆余年", wantedYear: "2019"))
        // 换线路找同一集：先集名，再位置兜底。
        let episodes = [
            Episode(sourceName: "线路2", title: "第1集",
                    urlString: "a"),
            Episode(sourceName: "线路2", title: "第2集",
                    urlString: "b"),
        ]
        XCTAssertEqual(PortraitPlayerLogic.matchingEpisode(
            in: episodes, currentTitle: "第2集",
            currentIndex: 0)?.urlString, "b")
        XCTAssertEqual(PortraitPlayerLogic.matchingEpisode(
            in: episodes, currentTitle: "不存在",
            currentIndex: 1)?.urlString, "b")
        // 集号解析：每集海报按集号对号，抠不到不乱贴。
        XCTAssertEqual(PortraitPlayerLogic.episodeNumber(
            fromTitle: "第12集"), 12)
        XCTAssertEqual(PortraitPlayerLogic.episodeNumber(
            fromTitle: "EP03"), 3)
        XCTAssertEqual(PortraitPlayerLogic.episodeNumber(
            fromTitle: "7"), 7)
        XCTAssertEqual(PortraitPlayerLogic.episodeNumber(
            fromTitle: "第5话"), 5)
        XCTAssertNil(PortraitPlayerLogic.episodeNumber(
            fromTitle: "正片"))
        XCTAssertNil(PortraitPlayerLogic.episodeNumber(
            fromTitle: "预告"))
    }

    func testDiscoverHeroPosterFillsHero() {
        // 发现头图：横版剧照整幅填满；竖海报原比例
        // 靠右整张露出，不硬铺满横幅裁脸失真。
        // 大图不自动轮播，手指滑翻页。
        XCTAssertTrue(DiscoverHeroLayout.fillsHero)
        XCTAssertTrue(DiscoverHeroLayout.posterKeepsAspect)
        XCTAssertFalse(DiscoverHeroLayout.autoAdvances)
        XCTAssertGreaterThanOrEqual(
            DiscoverHeroLayout.imageMaxPixel, 1600)
        XCTAssertLessThanOrEqual(
            DiscoverHeroLayout.cardMaxPixel, 900)
        // 竖海报偏上裁切保脸：偏移为负但不超超出量；
        // 手机窄屏超出少，偏移也小，不会露空边。
        let pad = DiscoverHeroLayout.focalOffset(
            width: 1100, height: 460, hasBackdrop: false)
        XCTAssertLessThan(pad, 0)
        XCTAssertGreaterThan(pad, -(1100 * 1.5 - 460))
        let phone = DiscoverHeroLayout.focalOffset(
            width: 390, height: 520, hasBackdrop: false)
        XCTAssertGreaterThan(phone, -20)
        // 横版剧照居中裁切。
        XCTAssertEqual(
            DiscoverHeroLayout.focalOffset(
                width: 1100, height: 460, hasBackdrop: true),
            -(1100 * 9.0 / 16.0 - 460) / 2, accuracy: 0.01)
    }

    func testMuseDesignTokensAndDiscoverDedup() {
        // 彻底改版设计参数唯一出处：效果图与真机同源。
        XCTAssertEqual(MuseDesign.padLandscapeSize.width, 1180)
        XCTAssertEqual(MuseDesign.padLandscapeSize.height, 820)
        XCTAssertEqual(MuseDesign.padPortraitSize.width, 820)
        XCTAssertEqual(MuseDesign.padPortraitSize.height, 1180)
        XCTAssertEqual(MuseDesign.sidebarWidth, 248)
        XCTAssertEqual(MuseDesign.sidebarMargin, 18)
        XCTAssertEqual(MuseDesign.sidebarCornerRadius, 28)
        XCTAssertEqual(MuseDesign.contentLeadingInset, 284)
        XCTAssertEqual(MuseDesign.topBarHeight, 46)
        XCTAssertEqual(MuseDesign.pagePaddingPad, 34)
        XCTAssertEqual(MuseDesign.pagePaddingPhone, 20)
        // 外壳玻璃衬底：强度拉满也压得住亮海报，
        // 拉最低仍有底，不会透到看不清字。
        XCTAssertGreaterThan(
            MuseDesign.shellTintOpacity(intensity: 0,
                                        strong: false), 0.2)
        XCTAssertLessThan(
            MuseDesign.shellTintOpacity(intensity: 1,
                                        strong: true), 0.7)
        XCTAssertGreaterThan(
            MuseDesign.shellTintOpacity(intensity: 1,
                                        strong: false),
            MuseDesign.shellTintOpacity(intensity: 0,
                                        strong: false))
        // 片单去重：同 id/同片名只留第一张，保序，
        // 分页不再刷出重复片单。
        let items = [
            DiscoverItem(id: "1", title: "甲"),
            DiscoverItem(id: "2", title: "乙"),
            DiscoverItem(id: "1", title: "甲"),
            DiscoverItem(id: "3", title: "乙"),
            DiscoverItem(id: "4", title: "丙"),
        ]
        XCTAssertEqual(DiscoverFeed.deduped(items).map(\.id),
                       ["1", "2", "4"])
        // 换 id 的同片（标点不同）也去重；同名不同
        // 年份是两部片，保留。
        let paged = [
            DiscoverItem(id: "movie-9", title: "流浪地球",
                         year: "2019"),
            DiscoverItem(id: "tmdb-9", title: "流浪地球！",
                         year: "2019"),
            DiscoverItem(id: "movie-10", title: "流浪地球",
                         year: "2023"),
        ]
        XCTAssertEqual(DiscoverFeed.deduped(paged).map(\.id),
                       ["movie-9", "movie-10"])
        // 类型映射：认识的给中文，不认识的略过。
        XCTAssertEqual(DiscoverFeed.genreNames(
            ids: [28, 878, 999999]), ["动作", "科幻"])
    }

    func testCinemaPagingTransition() {
        // 翻页过渡：停稳无偏移无缩放；滑到一半画面
        // 视差、信息反向滑且淡出；3D 海报两边倾斜。
        XCTAssertEqual(CinemaPagingPolicy.imageParallax(
            phase: 0), 0, accuracy: 0.01)
        XCTAssertEqual(CinemaPagingPolicy.infoOpacity(
            phase: 0), 1, accuracy: 0.01)
        XCTAssertEqual(CinemaPagingPolicy.pageScale(
            phase: 0), 1, accuracy: 0.01)
        XCTAssertGreaterThan(CinemaPagingPolicy
            .imageParallax(phase: 0.5), 0)
        XCTAssertLessThan(CinemaPagingPolicy
            .infoSlide(phase: 0.5), 0)
        XCTAssertLessThan(CinemaPagingPolicy
            .infoOpacity(phase: 0.5), 0.6)
        // 下一张从中间扩展：还没停稳时明显缩小成
        // 圆角卡，越接近停稳越大、圆角越小。
        XCTAssertEqual(CinemaPagingPolicy
            .pageScale(phase: 1), 0.82, accuracy: 0.01)
        XCTAssertGreaterThan(CinemaPagingPolicy
            .pageScale(phase: 0.5), 0.85)
        XCTAssertLessThan(CinemaPagingPolicy
            .pageScale(phase: 0.5), 1)
        XCTAssertEqual(CinemaPagingPolicy
            .pageCornerRadius(phase: 0), 0, accuracy: 0.01)
        XCTAssertGreaterThan(CinemaPagingPolicy
            .pageCornerRadius(phase: 1),
            CinemaPagingPolicy.pageCornerRadius(phase: 0.5))
        XCTAssertLessThan(CinemaPagingPolicy
            .coverRotation(phase: 1), -30)
        XCTAssertGreaterThan(CinemaPagingPolicy
            .coverRotation(phase: -1), 30)
        XCTAssertEqual(CinemaPagingPolicy.coverRotation(
            phase: 0), 0, accuracy: 0.01)
        XCTAssertLessThan(CinemaPagingPolicy
            .coverScale(phase: 1), 0.9)
    }

    func testDiscoverParallaxCover() {
        // 上拉大图完全不动（2026-12-25 定版）：
        // 补偿位移全额抵消滚动，净位移为零；
        // 不放大、不变暗，片名不淡不漂；
        // 货架整幅盖住后补偿封顶，大图随滚动离开。
        // 下拉过滚仍缩下、不压暗。
        let hero: CGFloat = 800
        XCTAssertEqual(DiscoverParallaxPolicy
            .heroOffset(scroll: 0, heroHeight: hero),
            0, accuracy: 0.01)
        // 上拉任意距离：补偿 = 滚动量，大图钉在原位。
        for scroll: CGFloat in [1, 120, 300, 799, 800] {
            XCTAssertEqual(DiscoverParallaxPolicy
                .heroOffset(scroll: scroll, heroHeight: hero),
                scroll, accuracy: 0.01)
            XCTAssertEqual(DiscoverParallaxPolicy
                .imageScale(scroll: scroll, heroHeight: hero),
                1, accuracy: 0.001)
            XCTAssertEqual(DiscoverParallaxPolicy
                .dimOpacity(scroll: scroll, heroHeight: hero),
                0, accuracy: 0.001)
            XCTAssertEqual(DiscoverParallaxPolicy
                .infoOpacity(scroll: scroll), 1, accuracy: 0.001)
            XCTAssertEqual(DiscoverParallaxPolicy
                .infoOffset(scroll: scroll), 0, accuracy: 0.001)
        }
        // 拉过整幅大图：补偿封顶在大图高度，
        // 大图在货架底下随滚动离开，不空转。
        XCTAssertEqual(DiscoverParallaxPolicy
            .heroOffset(scroll: 1500, heroHeight: hero),
            hero, accuracy: 0.01)
        // 下拉过滚：缩下但不压暗，信息不淡。
        let downScale = DiscoverParallaxPolicy
            .imageScale(scroll: -160, heroHeight: hero)
        XCTAssertLessThan(downScale, 1)
        XCTAssertGreaterThan(downScale, 0.94)
        XCTAssertEqual(DiscoverParallaxPolicy
            .dimOpacity(scroll: -160, heroHeight: hero),
            0, accuracy: 0.001)
        XCTAssertEqual(DiscoverParallaxPolicy
            .infoOpacity(scroll: -160), 1, accuracy: 0.001)
        XCTAssertEqual(DiscoverParallaxPolicy
            .heroOffset(scroll: -160, heroHeight: hero),
            -48, accuracy: 0.01)
    }

    func testReferenceDiscoverShelves() {
        // 参考式货架：大图高度随屏高、货架面上盖、
        // 竖屏列数自适应、热度行按顺序。
        let hero = ReferenceBrowsePolicy.heroHeight(
            viewport: CGSize(width: 1180, height: 820), isPad: true)
        XCTAssertEqual(hero, 623.2, accuracy: 0.1)
        XCTAssertGreaterThan(
            ReferenceBrowsePolicy.shelfOverlap(isPad: true), 0)
        XCTAssertEqual(DiscoverHeroLayout.portraitColumns(
            width: 820, isPad: true), 5)
        XCTAssertEqual(DiscoverHeroLayout.portraitColumns(
            width: 402, isPad: false), 3)
        XCTAssertEqual(DiscoverHeroLayout.rankLabel(index: 0),
                       "本周热度第 1")
        XCTAssertTrue(DiscoverHeroLayout.heroFillsFullBleed(
            isPortrait: true, hasBackdrop: false))
        XCTAssertFalse(DiscoverHeroLayout.heroFillsFullBleed(
            isPortrait: false, hasBackdrop: false))
    }

    func testTouchAdjustLogic() {
        // 左半屏调声音、右半屏调亮度。
        XCTAssertEqual(TouchAdjustLogic.kind(
            startX: 100, width: 844), .volume)
        XCTAssertEqual(TouchAdjustLogic.kind(
            startX: 700, width: 844), .brightness)
        // 竖滑才算调节，短滑/横滑不误触。
        XCTAssertTrue(TouchAdjustLogic.isAdjustDrag(
            translationWidth: 5, translationHeight: -40))
        XCTAssertFalse(TouchAdjustLogic.isAdjustDrag(
            translationWidth: 5, translationHeight: -10))
        XCTAssertFalse(TouchAdjustLogic.isAdjustDrag(
            translationWidth: 80, translationHeight: -40))
        // 上滑变大、下滑变小，夹在量程内；
        // 亮度不低于 5%，声音可以到 0。
        XCTAssertGreaterThan(TouchAdjustLogic.value(
            start: 0.5, translationHeight: -100,
            containerHeight: 390, kind: .volume), 0.5)
        XCTAssertLessThan(TouchAdjustLogic.value(
            start: 0.5, translationHeight: 100,
            containerHeight: 390, kind: .volume), 0.5)
        XCTAssertEqual(TouchAdjustLogic.value(
            start: 0.9, translationHeight: -390,
            containerHeight: 390, kind: .volume), 1)
        XCTAssertEqual(TouchAdjustLogic.value(
            start: 0.1, translationHeight: 390,
            containerHeight: 390, kind: .brightness), 0.05)
        XCTAssertEqual(TouchAdjustLogic.value(
            start: 0.1, translationHeight: 390,
            containerHeight: 390, kind: .volume), 0)
        XCTAssertEqual(TouchAdjustLogic.percent(0.456), 46)
        XCTAssertEqual(TouchAdjustLogic.percent(2), 100)
    }

    func testEpisodeSwipeLogic() {
        // 横屏上滑开选集、下滑收起；短滑/横滑不误触。
        XCTAssertEqual(EpisodeSwipeLogic.action(
            translationWidth: 10, translationHeight: -90,
            panelOpen: false, canOpen: true), .openEpisodes)
        XCTAssertEqual(EpisodeSwipeLogic.action(
            translationWidth: 10, translationHeight: 90,
            panelOpen: true, canOpen: true), .closeEpisodes)
        XCTAssertEqual(EpisodeSwipeLogic.action(
            translationWidth: 10, translationHeight: -30,
            panelOpen: false, canOpen: true), .none)
        XCTAssertEqual(EpisodeSwipeLogic.action(
            translationWidth: 120, translationHeight: -90,
            panelOpen: false, canOpen: true), .none)
        XCTAssertEqual(EpisodeSwipeLogic.action(
            translationWidth: 0, translationHeight: -90,
            panelOpen: false, canOpen: false), .none)
        XCTAssertEqual(EpisodeSwipeLogic.action(
            translationWidth: 0, translationHeight: -90,
            panelOpen: true, canOpen: true), .none)
    }

    func testEpisodeStripLogic() {
        // 透明横滑选集条（A 款定版，取代扇面）：
        // iPad 卡宽 190、手机横屏 150，16:9；
        // 两端留白半屏减半卡，首尾集都能居中。
        XCTAssertEqual(EpisodeStripLogic.cardWidth(
            containerWidth: 1180), 190)
        XCTAssertEqual(EpisodeStripLogic.cardWidth(
            containerWidth: 844), 150)
        XCTAssertEqual(EpisodeStripLogic.cardHeight(
            containerWidth: 1180), 190 * 9 / 16)
        XCTAssertEqual(EpisodeStripLogic.sideMargin(
            containerWidth: 1180), (1180 - 190) / 2)
        XCTAssertEqual(EpisodeStripLogic.sideMargin(
            containerWidth: 844), (844 - 150) / 2)
        // 底部预留盖住胶囊行 + 进度条 + 底边距，
        // 选集条压在它们上方不遮挡。
        XCTAssertEqual(EpisodeStripLogic.bottomReserve(
            isLarge: true), 154)
        XCTAssertEqual(EpisodeStripLogic.bottomReserve(
            isLarge: false), 114)
        // 进度条拖动换算：点哪到哪、越界钳住、
        // 没时长不乱跳（透明 Slider 拖不动已改
        // 自绘手势，触摸区 44pt）。
        XCTAssertEqual(ProgressScrubLogic.hitHeight, 44)
        XCTAssertEqual(ProgressScrubLogic.seconds(
            locationX: 200, trackWidth: 400,
            duration: 3600), 1800)
        XCTAssertEqual(ProgressScrubLogic.seconds(
            locationX: -50, trackWidth: 400,
            duration: 3600), 0)
        XCTAssertEqual(ProgressScrubLogic.seconds(
            locationX: 999, trackWidth: 400,
            duration: 3600), 3600)
        XCTAssertEqual(ProgressScrubLogic.seconds(
            locationX: 200, trackWidth: 0,
            duration: 3600), 0)
        // 中间最大最亮，两边收一档。
        XCTAssertEqual(EpisodeStripLogic.scale(phaseValue: 0), 1)
        XCTAssertLessThan(EpisodeStripLogic.scale(phaseValue: 1),
                          EpisodeStripLogic.scale(phaseValue: 0.5))
        XCTAssertEqual(EpisodeStripLogic.opacity(phaseValue: 0), 1)
        XCTAssertLessThan(EpisodeStripLogic.opacity(phaseValue: -1),
                          EpisodeStripLogic.opacity(phaseValue: 0))
        // 初始居中 = 当前播放集：链接最准，集名去
        // 前导零次之，集号兜底，认不出落第一集。
        let panelEpisodes = (1...25).map {
            Episode(sourceName: "hhyun",
                    title: "第\($0)集",
                    urlString: "https://example.com/\($0).m3u8")
        }
        XCTAssertEqual(EpisodeStripLogic.initialFocusIndex(
            episodes: panelEpisodes,
            current: Episode(
                sourceName: "hhyun", title: "第01集",
                urlString: "https://example.com/1.m3u8")), 0)
        XCTAssertEqual(EpisodeStripLogic.initialFocusIndex(
            episodes: panelEpisodes,
            current: Episode(
                sourceName: "other", title: "第11集 HD中字",
                urlString: "https://other.example.com/x.m3u8")), 10)
        XCTAssertEqual(EpisodeStripLogic.initialFocusIndex(
            episodes: panelEpisodes,
            current: Episode(
                sourceName: "hhyun", title: "HD中字",
                urlString: "")), 0)
        XCTAssertEqual(EpisodeStripLogic.initialFocusIndex(
            episodes: panelEpisodes, current: nil), 0)
        XCTAssertEqual(
            EpisodeStripLogic.normalizedEpisodeTitle("第 01 集"),
            "第1集")
        XCTAssertEqual(EpisodeStripLogic.clampedFocus(-3, count: 20), 0)
        XCTAssertEqual(EpisodeStripLogic.clampedFocus(99, count: 20), 19)
        // 底部「选集」键：点播有影片就给，历史续播
        // 没换集回调/没选集也给（现拉+就地解析）；
        // 直播与竖屏信息页不给。
        XCTAssertTrue(EpisodeStripLogic.shouldShowButton(
            isLive: false, hasVodItem: true,
            isPortraitInfo: false))
        XCTAssertFalse(EpisodeStripLogic.shouldShowButton(
            isLive: true, hasVodItem: true,
            isPortraitInfo: false))
        XCTAssertFalse(EpisodeStripLogic.shouldShowButton(
            isLive: false, hasVodItem: false,
            isPortraitInfo: false))
        XCTAssertFalse(EpisodeStripLogic.shouldShowButton(
            isLive: false, hasVodItem: true,
            isPortraitInfo: true))
    }
}

extension MuseTests {
    func testTopLevelSpiderBakedIntoSites() throws {
        // 瓜子优质那类源：站点自己没 jar，靠仓顶层 spider。
        // 导入/加载时必须把顶层 spider 写进每个 csp_ 源，
        // 否则从仓内点进去到网关就报「站点没有 jar 地址」。
        let json = """
        {"spider":"https://example.com/jar/vox.jar;md5;abc",
         "sites":[
          {"key":"csp_Guazi","name":"瓜子优质","type":3,"api":"csp_Guazi"},
          {"key":"other","name":"自带jar","type":3,"api":"csp_Other",
           "jar":"./jar/other.jar"}
         ]}
        """
        let config = try JSONDecoder().decode(
            TVBoxConfig.self, from: Data(json.utf8))
        XCTAssertEqual(config.spider, "https://example.com/jar/vox.jar;md5;abc")
        let record = SubscriptionRecord(
            name: "仓", urlString: "https://example.com/sub/config.json",
            sites: config.sites, lives: [], spider: config.spider)
        let baked = Store.recordWithDefaultJar(record)
        XCTAssertEqual(baked.sites[0].jar, "https://example.com/jar/vox.jar")
        XCTAssertEqual(baked.sites[1].jar, "https://example.com/sub/jar/other.jar")
        XCTAssertEqual(
            Store.sitesWithDefaultJar(record)[0].jar,
            "https://example.com/jar/vox.jar")

        // 顶层写 jar / defaultSpider 的仓也要认。
        for key in ["jar", "defaultSpider"] {
            let alt = try JSONDecoder().decode(
                TVBoxConfig.self,
                from: Data("{\"\(key)\":\"https://example.com/a.jar\",\"sites\":[]}".utf8))
            XCTAssertEqual(alt.spider, "https://example.com/a.jar")
        }
    }

    func testBareRelativePathsResolved() {
        let base = URL(string: "https://example.com/sub/config.json")
        let site = Site(
            key: "js", name: "JS源", type: 3,
            api: "lib/drpy2.min.js", ext: "js/规则.js")
        let resolved = site.resolved(against: base)
        XCTAssertEqual(resolved.api, "https://example.com/sub/lib/drpy2.min.js")
        XCTAssertTrue(resolved.ext?.hasPrefix("https://example.com/sub/js/") == true)
        // ext 是普通参数/JSON 时不能误拼成地址。
        let param = Site(
            key: "p", name: "参数源", type: 3, api: "csp_Demo",
            ext: "{\"url\":\"https://example.com/api\"}")
        XCTAssertEqual(param.resolved(against: base).ext, param.ext)
        let plain = Site(
            key: "q", name: "纯参数", type: 3, api: "csp_Demo", ext: "token123")
        XCTAssertEqual(plain.resolved(against: base).ext, "token123")
    }

    func testModuleTransformCompressedImports() async throws {
        // drpy2 压缩文件：多个 import 和引擎主体在同一行，
        // 转换只能删 import 本身，不能把同行代码一起删掉。
        let script = "import cheerio from 'assets://js/lib/cheerio.min.js';"
            + " import { gbkTool } from 'assets://js/lib/gbk.js';"
            + " var engineMarker = 'kept';"
            + " async function home() { return engineMarker; }"
            + " export { home as homePage };"
            + " export default { home: home };"
        let transformed = try await ModuleTransform.transform(
            script, baseURL: "https://example.com/lib/drpy2.min.js", depth: 0)
        XCTAssertTrue(transformed.contains("engineMarker"))
        XCTAssertTrue(transformed.contains("__cheerioStub"))
        XCTAssertTrue(transformed.contains("__gbkStub"))
        XCTAssertTrue(transformed.contains("exports.default"))
        XCTAssertTrue(transformed.contains("homePage"))
        XCTAssertFalse(transformed.contains("import cheerio"))
    }

    func testRedGreenToggleTrackColor() {
        // 底部栏开关：选中绿轨，未选中红轨。
        XCTAssertTrue(RedGreenToggleLogic.trackIsGreen(isOn: true))
        XCTAssertFalse(RedGreenToggleLogic.trackIsGreen(isOn: false))
    }

    func testDetailDisplayTitleCleansSEOTitle() {
        // 详情字体太乱：SEO 长标题只留干净片名。
        func item(_ title: String) -> VodItem {
            VodItem(siteKey: "s", siteName: "源",
                    vodId: "1", title: title)
        }
        XCTAssertEqual(
            item("2026 美国,芬兰动画片《愤怒的小鸟3》完整版_在线云点播_视频高清下载-韩片网")
                .displayTitle,
            "愤怒的小鸟3")
        XCTAssertEqual(item("庆余年第二季_在线观看").displayTitle,
                       "庆余年第二季")
        XCTAssertEqual(item("花朵盛开").displayTitle, "花朵盛开")
    }

    func testProHeroBackgroundFitsWholeLogo() {
        // Pro 背景图缩小到正常尺寸：1024×614 原图按屏宽完整
        // 露出，高度只由原比例决定，不放大裁切。
        XCTAssertEqual(ProHeroLayout.fittedHeight(width: 1024), 614,
                       accuracy: 0.001)
        XCTAssertEqual(ProHeroLayout.fittedHeight(width: 402),
                       402 * 614 / 1024, accuracy: 0.001)
        XCTAssertLessThan(ProHeroLayout.fittedHeight(width: 402), 402)
        XCTAssertEqual(ProHeroLayout.fittedHeight(width: 0), 0)
        // 颜色给图标和已完成状态：完成绿是真绿色，
        // 浅底深绿比亮绿暗，保证小字看得清。
        XCTAssertGreaterThan(ProPalette.completedRGB.green,
                             ProPalette.completedRGB.red + 0.3)
        XCTAssertGreaterThan(ProPalette.completedRGB.green,
                             ProPalette.completedRGB.blue + 0.2)
        XCTAssertLessThan(ProPalette.completedDeepRGB.green,
                          ProPalette.completedRGB.green)
        XCTAssertGreaterThan(ProPalette.completedDeepRGB.green,
                             ProPalette.completedDeepRGB.red + 0.3)
    }

    func testSplashShowsOncePerLaunch() {
        // 开场同一次打开只播一次，保留新鲜感：第一次
        // 占住，退后台再回来/根视图重建都不再重播；
        // 彻底关掉重开是新进程，门闩重新计数。
        var gate = SplashOnceGate()
        XCTAssertFalse(gate.hasClaimed)
        XCTAssertTrue(gate.claim())
        XCTAssertTrue(gate.hasClaimed)
        XCTAssertFalse(gate.claim())
        XCTAssertFalse(gate.claim())
    }

    func testSplashToMainTransition() {
        // 开场 → 主界面过渡：兜底计时必须比开场视频长，
        // 不能在光飞完前截断硬切。
        XCTAssertGreaterThan(SplashTransitionPolicy.fallbackSeconds,
                             SplashTransitionPolicy.videoDuration)
        // 2026-12-25 定版：开场从原版 6 秒处开始，约 11.2 秒。
        XCTAssertEqual(SplashTransitionPolicy.videoDuration,
                       11.2, accuracy: 0.001)
        // 正常：约 0.95 秒，主界面略小/略低/带模糊浮现，
        // 开场顺光向左退、微微放大。
        XCTAssertEqual(SplashTransitionPolicy.duration(
            reduceMotion: false), 0.95, accuracy: 0.001)
        XCTAssertLessThan(SplashTransitionPolicy.mainInitialScale(
            reduceMotion: false), 1)
        XCTAssertGreaterThan(SplashTransitionPolicy.mainInitialBlur(
            reduceMotion: false), 0)
        XCTAssertGreaterThan(SplashTransitionPolicy.mainInitialOffsetY(
            reduceMotion: false), 0)
        XCTAssertLessThan(SplashTransitionPolicy.splashExitOffsetX(
            reduceMotion: false), 0)
        XCTAssertGreaterThan(SplashTransitionPolicy.splashExitScale(
            reduceMotion: false), 1)
        // 减动效：只短淡出，不缩放不模糊不位移。
        XCTAssertEqual(SplashTransitionPolicy.duration(
            reduceMotion: true), 0.35, accuracy: 0.001)
        XCTAssertEqual(SplashTransitionPolicy.mainInitialScale(
            reduceMotion: true), 1)
        XCTAssertEqual(SplashTransitionPolicy.mainInitialBlur(
            reduceMotion: true), 0)
        XCTAssertEqual(SplashTransitionPolicy.splashExitOffsetX(
            reduceMotion: true), 0)
    }

    func testReferenceBrowsePolicy() {
        // 参考式重写几何锁：侧栏宽、货架上盖、
        // 横卡 16:9、竖卡 2:3、倾斜方向、双列列表。
        XCTAssertEqual(ReferenceBrowsePolicy.sidebarWidth, 248)
        XCTAssertEqual(ReferenceBrowsePolicy.contentLeadingInset, 284)
        let land = ReferenceBrowsePolicy.landscapeCardSize(isPad: true)
        XCTAssertEqual(land.width / land.height, 16.0 / 9.0,
                       accuracy: 0.02)
        let port = ReferenceBrowsePolicy.portraitCardSize(isPad: true)
        XCTAssertEqual(port.width / port.height, 2.0 / 3.0,
                       accuracy: 0.02)
        XCTAssertLessThan(ReferenceBrowsePolicy.tiltDegrees(phase: -1), 0)
        XCTAssertEqual(ReferenceBrowsePolicy.tiltDegrees(phase: 0), 0)
        XCTAssertGreaterThan(ReferenceBrowsePolicy.tiltDegrees(phase: 1), 0)
        XCTAssertEqual(ReferenceBrowsePolicy.listColumns(
            viewport: CGSize(width: 1180, height: 820), isPad: true), 2)
        XCTAssertEqual(ReferenceBrowsePolicy.listColumns(
            viewport: CGSize(width: 820, height: 1180), isPad: true), 1)
        let hero = ReferenceBrowsePolicy.heroHeight(
            viewport: CGSize(width: 1180, height: 820), isPad: true)
        XCTAssertLessThan(hero, 820)
        XCTAssertGreaterThan(hero, 500)
        // 货架底色随大海报主色：没取到色用兜底深色，
        // 暖海报顶部偏红、冷海报偏蓝，底部比顶部沉，
        // 且压暗到白字可读的范围。
        let fallback = ReferenceBrowsePolicy.shelfColors(
            palette: nil)
        XCTAssertEqual(fallback.top,
                       ReferenceBrowsePolicy.shelfTopRGB)
        XCTAssertEqual(fallback.bottom,
                       ReferenceBrowsePolicy.shelfBottomRGB)
        let warm = ReferenceBrowsePolicy.shelfColors(
            palette: PosterRGB(red: 0.9, green: 0.35, blue: 0.15))
        XCTAssertGreaterThan(warm.top.red, warm.top.blue)
        XCTAssertLessThan(warm.bottom.red, warm.top.red)
        XCTAssertLessThan(warm.top.red, 0.45)
        let cool = ReferenceBrowsePolicy.shelfColors(
            palette: PosterRGB(red: 0.1, green: 0.3, blue: 0.9))
        XCTAssertGreaterThan(cool.top.blue, cool.top.red)
        XCTAssertLessThan(cool.bottom.blue, cool.top.blue)
    }

    func testPlaybackChecklistLogic() {
        // 同页换源/换请求头必须重启系统核，同值不重启。
        XCTAssertTrue(PlaybackRestartLogic.shouldRestart(
            oldURL: "https://a/1.m3u8", newURL: "https://a/2.m3u8",
            oldHeaders: [:], newHeaders: [:]))
        XCTAssertTrue(PlaybackRestartLogic.shouldRestart(
            oldURL: "https://a/1.m3u8", newURL: "https://a/1.m3u8",
            oldHeaders: [:], newHeaders: ["Referer": "https://a"]))
        XCTAssertFalse(PlaybackRestartLogic.shouldRestart(
            oldURL: "https://a/1.m3u8", newURL: "https://a/1.m3u8",
            oldHeaders: [:], newHeaders: [:]))
        // VP9/AV1 明示 AV 播不了，HEVC 与随机串不误判。
        XCTAssertTrue(SmartKernel.hasUnsupportedSystemCodecHint(
            "https://a/movie.vp9.mp4"))
        XCTAssertTrue(SmartKernel.hasUnsupportedSystemCodecHint(
            "https://a/movie_av1.mkv"))
        XCTAssertFalse(SmartKernel.hasUnsupportedSystemCodecHint(
            "https://a/movie.hevc.mp4"))
        XCTAssertFalse(SmartKernel.hasUnsupportedSystemCodecHint(
            "https://a/xav1y.mp4"))
        XCTAssertEqual(SmartKernel.decide(
            urlString: "https://a/movie.vp9.mp4",
            preference: "av").choice, .system)
        // 弹幕窗口二分 + 同屏上限。
        let items = (0..<1000).map {
            DanmakuItem(time: Double($0), text: "d\($0)")
        }
        let active = DanmakuWindow.active(items: items, now: 500)
        XCTAssertEqual(active.first?.time, 493)
        XCTAssertEqual(active.last?.time, 500)
        let dense = (0..<500).map {
            DanmakuItem(time: 100, text: "x\($0)")
        }
        XCTAssertEqual(DanmakuWindow.active(
            items: dense, now: 100).count, 60)
    }

    func testCineHeroTrailerRegion() {
        // 海报打底不放大：原比例靠右。
        let poster = CineHeroLayout.posterWidth(width: 1180,
                                                height: 623)
        XCTAssertEqual(poster, 623 * 2 / 3, accuracy: 0.5)
        // 预告整幅铺满大图区域，不再只占左侧一块
        // （2026-12-25 用户定版「把这个区域铺满」）。
        XCTAssertEqual(CineHeroLayout.trailerRegionWidth(
            width: 1180, height: 623), 1180)
        XCTAssertEqual(CineHeroLayout.trailerRegionWidth(
            width: 852, height: 340), 852)
    }
    func testEpisodeWatchStateLabels() {
        // 没看过=待播，看了一截=继续，播到片尾=已看。
        XCTAssertEqual(EpisodeWatchState.classify(
            positionSeconds: 0, durationSeconds: 2700),
            .unwatched)
        XCTAssertEqual(EpisodeWatchState.classify(
            positionSeconds: 600, durationSeconds: 2700),
            .inProgress)
        XCTAssertEqual(EpisodeWatchState.classify(
            positionSeconds: 2600, durationSeconds: 2700),
            .finished)
        // 总时长未知不编造已看，有进度只算继续。
        XCTAssertEqual(EpisodeWatchState.classify(
            positionSeconds: 2600, durationSeconds: nil),
            .inProgress)
        XCTAssertEqual(EpisodeWatchState.finished.label, "已看")
        XCTAssertEqual(EpisodeWatchState.inProgress.label, "继续")
        XCTAssertEqual(EpisodeWatchState.unwatched.label, "待播")
    }

    func testDirectMediaURLSkipsSniffing() {
        XCTAssertTrue(APIClient.isDirectMediaURL(
            "https://cdn.example.com/a/index.m3u8?token=x"))
        XCTAssertTrue(APIClient.isDirectMediaURL(
            "https://cdn.example.com/a/movie.MP4"))
        XCTAssertFalse(APIClient.isDirectMediaURL(
            "https://example.com/play/123.html"))
        XCTAssertFalse(APIClient.isDirectMediaURL(
            "https://example.com/watch?id=1"))
    }
}
