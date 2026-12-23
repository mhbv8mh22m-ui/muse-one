"""TVBox Python spider 宿主基类（网关垫片）。

常见 py 源写法：
    from base.spider import Spider
    class Spider(Spider):
        def init(self, extend=""): ...
        def homeContent(self, filter): return {"class": [...], "list": [...]}
        def categoryContent(self, tid, pg, filter, extend): ...
        def detailContent(self, ids): ...
        def searchContent(self, key, quick, pg="1"): ...
        def playerContent(self, flag, id, vipFlags): ...
"""
import json
import os
import re
import urllib.parse
import urllib.request

UA = ("Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 "
      "Chrome/120.0 Safari/537.36")


class _Resp:
    def __init__(self, status, headers, body):
        self.status_code = status
        self.headers = headers
        self.content = body
        self.text = body.decode("utf-8", "ignore")

    def json(self):
        return json.loads(self.text)


def _request(method, url, headers=None, data=None, timeout=20, **kw):
    try:
        import requests
        resp = requests.request(method, url, headers=headers, data=data,
                                timeout=timeout, **kw)
        resp.encoding = resp.encoding or "utf-8"
        return resp
    except ImportError:
        body = None
        hdrs = {"User-Agent": UA}
        if headers:
            hdrs.update(headers)
        if data is not None:
            if isinstance(data, dict):
                body = urllib.parse.urlencode(data).encode()
                hdrs.setdefault("Content-Type",
                                "application/x-www-form-urlencoded")
            elif isinstance(data, str):
                body = data.encode()
            else:
                body = data
        req = urllib.request.Request(url, data=body, headers=hdrs,
                                     method=method)
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return _Resp(resp.status, dict(resp.headers), resp.read())


class Spider:
    def __init__(self):
        self.siteKey = ""
        self.extend = ""

    # ---- 生命周期（子类覆盖）----
    def init(self, extend=""):
        self.extend = extend

    def destroy(self):
        pass

    def homeContent(self, filter):
        return {}

    def homeVideoContent(self):
        return {}

    def categoryContent(self, tid, pg, filter, extend):
        return {}

    def detailContent(self, ids):
        return {}

    def searchContent(self, key, quick, pg="1"):
        return {}

    def playerContent(self, flag, id, vipFlags):
        return {"parse": 0, "url": id}

    def localProxy(self, param):
        return [404, "text/plain", ""]

    # ---- 宿主工具 ----
    def fetch(self, url, headers=None, timeout=20, **kw):
        hdrs = {"User-Agent": UA}
        if headers:
            hdrs.update(headers)
        return _request("GET", url, headers=hdrs, timeout=timeout, **kw)

    def post(self, url, data=None, headers=None, timeout=20, **kw):
        hdrs = {"User-Agent": UA}
        if headers:
            hdrs.update(headers)
        return _request("POST", url, headers=hdrs, data=data,
                        timeout=timeout, **kw)

    def html(self, markup):
        from bs4 import BeautifulSoup
        return BeautifulSoup(markup, "html.parser")

    def getProxyUrl(self, local=True):
        return ""

    def log(self, *args):
        print("[py-spider]", *args, flush=True)

    @staticmethod
    def regStr(reg, src, group=1):
        match = re.search(reg, src or "", re.S)
        return match.group(group) if match else ""

    @staticmethod
    def removeHtmlTags(text):
        return re.sub(r"<[^>]+>", "", text or "").strip()

    def getCache(self, key):
        path = os.path.join(os.getcwd(), "cache.json")
        try:
            return json.load(open(path, encoding="utf-8")).get(key)
        except Exception:
            return None

    def setCache(self, key, value):
        path = os.path.join(os.getcwd(), "cache.json")
        data = {}
        try:
            data = json.load(open(path, encoding="utf-8"))
        except Exception:
            pass
        data[key] = value
        json.dump(data, open(path, "w", encoding="utf-8"),
                  ensure_ascii=False)
