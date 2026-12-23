from base.spider import Spider


class Spider(Spider):
    def init(self, extend=""):
        self.extend = extend

    def homeContent(self, filter):
        return {"class": [{"type_id": "1", "type_name": "电影"}],
                "list": [{"vod_id": "p1", "vod_name": "Python演示",
                          "vod_pic": "", "vod_remarks": "HD"}]}

    def categoryContent(self, tid, pg, filter, extend):
        return {"page": int(pg), "pagecount": 1, "limit": 20, "total": 1,
                "list": [{"vod_id": "p1", "vod_name": "分类" + tid}]}

    def detailContent(self, ids):
        return {"list": [{"vod_id": ids[0], "vod_name": "Python详情",
                          "vod_play_from": "线路",
                          "vod_play_url": "第1集$https://example.com/p.m3u8"}]}

    def searchContent(self, key, quick, pg="1"):
        return {"list": [{"vod_id": "p1", "vod_name": "搜到:" + key}]}

    def playerContent(self, flag, id, vipFlags):
        return {"parse": 0, "url": id}
