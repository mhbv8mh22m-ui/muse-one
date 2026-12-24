#!/usr/bin/env python3
"""Muse One 插件网关：JAR(csp_) / Python / JS 三类 TVBox type-3 源。

协议（与 App 内 JarPlugin.swift 一致）：
  GET  /health
  POST /v1/spider/invoke   Authorization: Bearer <GATEWAY_TOKEN>
  {"version":1,"action":"home|category|search|detail|play",
   "site":{"key","name","api","jar","ext","type"},
   "arguments":{...}}
返回标准 CMS JSON（或 {"result": "..."}）。

执行模型：每类源在独立子进程里跑（JVM / Python / Node），
按 jar+site+ext 缓存常驻 worker（保留登录态/Cookie），
超时杀进程，环境变量清空，工作目录隔离。
JAR 里的 Android DEX 先用 dex2jar 转成 JVM 字节码，
再配 Android/CatVod 宿主 ABI 垫片在 JVM 里执行。
"""
import hashlib
import ipaddress
import json
import os
import queue
import re
import shutil
import socket
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
import zipfile
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

ROOT = Path(__file__).resolve().parent
CACHE = Path(os.environ.get("CACHE_DIR", ROOT / ".cache"))
TOKEN = os.environ.get("GATEWAY_TOKEN", "").strip()
PORT = int(os.environ.get("PORT", "8080"))
TIMEOUT = float(os.environ.get("WORKER_TIMEOUT", "28"))
ALLOW_PRIVATE = os.environ.get("ALLOW_PRIVATE", "") == "1"
ALLOW_NO_AUTH = os.environ.get("ALLOW_NO_AUTH", "") == "1"
JAVA = os.environ.get("JAVA_BIN", "java")
NODE = os.environ.get("NODE_BIN", "node")
PYTHON = os.environ.get("PYTHON_BIN", sys.executable)
MAX_WORKERS = int(os.environ.get("MAX_WORKERS", "12"))
IDLE_SECONDS = float(os.environ.get("WORKER_IDLE", "600"))
CACHE_TTL = float(os.environ.get("CACHE_TTL", str(6 * 3600)))
UA = "Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/120.0 Safari/537.36"


def log(*args):
    print("[gateway]", *args, flush=True)


# ---------------------------------------------------------------- 下载与 SSRF

def _host_is_private(host: str) -> bool:
    try:
        infos = socket.getaddrinfo(host, None)
    except socket.gaierror:
        return True
    for info in infos:
        ip = ipaddress.ip_address(info[4][0])
        if (ip.is_private or ip.is_loopback or ip.is_link_local
                or ip.is_reserved or ip.is_multicast or ip.is_unspecified):
            return True
    return False


def validate_url(url: str) -> str:
    url = url.split(";md5;")[0].strip()
    parsed = urllib.parse.urlparse(url)
    if parsed.scheme not in ("http", "https") or not parsed.hostname:
        raise ValueError(f"地址不合法: {url[:120]}")
    if not ALLOW_PRIVATE and _host_is_private(parsed.hostname):
        raise ValueError("拒绝访问内网地址")
    return url


class _Redirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        validate_url(newurl)
        return super().redirect_request(req, fp, code, msg, headers, newurl)


_opener = urllib.request.build_opener(_Redirect)


def download(url: str, max_bytes: int) -> Path:
    """下载到缓存（6 小时），返回本地路径。"""
    url = validate_url(url)
    CACHE.mkdir(parents=True, exist_ok=True)
    key = hashlib.sha256(url.encode()).hexdigest()
    dest = CACHE / key
    if dest.exists() and time.time() - dest.stat().st_mtime < CACHE_TTL:
        return dest
    req = urllib.request.Request(url, headers={"User-Agent": UA})
    tmp = dest.with_suffix(".part")
    with _opener.open(req, timeout=30) as resp, open(tmp, "wb") as fh:
        total = 0
        while True:
            chunk = resp.read(1 << 16)
            if not chunk:
                break
            total += len(chunk)
            if total > max_bytes:
                tmp.unlink(missing_ok=True)
                raise ValueError("文件过大")
            fh.write(chunk)
    tmp.replace(dest)
    return dest


# ---------------------------------------------------------------- JAR 准备

def prepare_jar(jar_url: str) -> list[str]:
    """下载 JAR，DEX 转 JVM 字节码，返回 classpath 路径列表。"""
    raw = download(jar_url, 64 << 20)
    out_dir = CACHE / ("jar-" + raw.name)
    marker = out_dir / ".done"
    if marker.exists():
        return sorted(str(p) for p in out_dir.glob("*.jar"))
    out_dir.mkdir(parents=True, exist_ok=True)
    paths: list[str] = []
    with zipfile.ZipFile(raw) as zf:
        names = zf.namelist()
        dexes = [n for n in names
                 if re.fullmatch(r"classes\d*\.dex", Path(n).name)]
        has_classes = any(n.endswith(".class") for n in names)
        if dexes:
            lib = ROOT / "lib"
            cp = os.pathsep.join(str(p) for p in sorted(lib.glob("*.jar")))
            for i, name in enumerate(sorted(dexes)):
                dex_path = out_dir / f"classes{i}.dex"
                dex_path.write_bytes(zf.read(name))
                out_jar = out_dir / f"converted{i}.jar"
                cmd = [JAVA, "-Xmx512m", "-cp", cp,
                       "com.googlecode.dex2jar.tools.Dex2jarCmd",
                       "-f", "-o", str(out_jar), str(dex_path)]
                proc = subprocess.run(cmd, capture_output=True, text=True,
                                      timeout=120)
                dex_path.unlink(missing_ok=True)
                if not out_jar.exists() or out_jar.stat().st_size == 0:
                    raise ValueError(
                        "DEX 转换失败: " + (proc.stderr or proc.stdout)[-400:])
                paths.append(str(out_jar))
        if has_classes:
            plain = out_dir / "classes.jar"
            shutil.copyfile(raw, plain)
            paths.append(str(plain))
    if not paths:
        raise ValueError("JAR 里没有 classes.dex 或 .class")
    marker.write_text("ok")
    return paths


# ---------------------------------------------------------------- Worker 池

class Worker:
    def __init__(self, key: str, cmd: list[str], init_payload: dict):
        self.key = key
        self.lock = threading.Lock()
        self.last_used = time.time()
        self.sandbox = CACHE / "sandbox" / key[:24]
        self.sandbox.mkdir(parents=True, exist_ok=True)
        env = {"PATH": os.environ.get("PATH", "/usr/bin:/bin"),
               "LANG": "C.UTF-8", "TZ": os.environ.get("TZ", "Asia/Seoul"),
               "HOME": str(self.sandbox)}
        self.proc = subprocess.Popen(
            cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
            stderr=subprocess.PIPE, text=True, bufsize=1,
            cwd=self.sandbox, env=env)
        self.lines: queue.Queue = queue.Queue()
        threading.Thread(target=self._pump, daemon=True).start()
        threading.Thread(target=self._drain_err, daemon=True).start()
        init_payload = dict(init_payload, sandbox=str(self.sandbox))
        reply = self._roundtrip(init_payload, timeout=TIMEOUT)
        if not reply.get("ok"):
            self.kill()
            raise ValueError(reply.get("error", "worker 初始化失败"))

    def _pump(self):
        try:
            for line in self.proc.stdout:
                self.lines.put(line)
        except Exception:
            pass
        self.lines.put(None)

    def _drain_err(self):
        try:
            for line in self.proc.stderr:
                log("worker", self.key[:8], line.rstrip()[:300])
        except Exception:
            pass

    def _roundtrip(self, payload: dict, timeout: float) -> dict:
        self.proc.stdin.write(json.dumps(payload, ensure_ascii=False) + "\n")
        self.proc.stdin.flush()
        try:
            line = self.lines.get(timeout=timeout)
        except queue.Empty:
            raise TimeoutError("插件执行超时")
        if line is None:
            raise ValueError("插件进程已退出")
        return json.loads(line)

    def call(self, action: str, arguments: dict) -> str:
        with self.lock:
            self.last_used = time.time()
            reply = self._roundtrip(
                {"action": action, "arguments": arguments}, TIMEOUT)
            if not reply.get("ok"):
                raise ValueError(reply.get("error", "插件调用失败"))
            result = reply.get("result", "")
            if not isinstance(result, str):
                result = json.dumps(result, ensure_ascii=False)
            return result

    def alive(self) -> bool:
        return self.proc.poll() is None

    def kill(self):
        try:
            self.proc.kill()
        except Exception:
            pass


_workers: dict[str, Worker] = {}
_workers_lock = threading.Lock()


def get_worker(key: str, factory) -> Worker:
    with _workers_lock:
        worker = _workers.get(key)
        if worker and worker.alive():
            return worker
        if worker:
            _workers.pop(key, None)
        while len(_workers) >= MAX_WORKERS:
            oldest = min(_workers.values(), key=lambda w: w.last_used)
            oldest.kill()
            _workers.pop(oldest.key, None)
        worker = factory()
        _workers[key] = worker
        return worker


def drop_worker(key: str):
    with _workers_lock:
        worker = _workers.pop(key, None)
    if worker:
        worker.kill()


def _reaper():
    while True:
        time.sleep(60)
        now = time.time()
        with _workers_lock:
            stale = [k for k, w in _workers.items()
                     if now - w.last_used > IDLE_SECONDS or not w.alive()]
            for k in stale:
                _workers.pop(k).kill()


threading.Thread(target=_reaper, daemon=True).start()


# ---------------------------------------------------------------- 调用分发

def invoke(payload: dict) -> str:
    action = payload.get("action", "")
    site = payload.get("site") or {}
    arguments = payload.get("arguments") or {}
    api = str(site.get("api", "")).strip()
    ext = site.get("ext") or ""
    if not isinstance(ext, str):
        ext = json.dumps(ext, ensure_ascii=False)
    site_key = str(site.get("key", ""))
    lower = api.lower()

    if api.startswith("csp_"):
        kind = "jar"
        jar_url = str(site.get("jar", "")).strip()
        if not jar_url:
            raise ValueError("站点没有 jar 地址（顶层 spider 未传到网关）")
        class_name = api[4:]
        if not re.fullmatch(r"[A-Za-z_$][\w$]*", class_name):
            raise ValueError("csp 类名不合法")
        key = hashlib.sha256(
            f"jar|{jar_url}|{site_key}|{ext}".encode()).hexdigest()

        def factory():
            jars = prepare_jar(jar_url)
            lib = ROOT / "lib"
            cp = os.pathsep.join(
                [str(ROOT / "gateway.jar")]
                + [str(p) for p in sorted(lib.glob("*.jar"))]
                + jars)
            cmd = [JAVA, "-Xmx384m", "-XX:MaxMetaspaceSize=192m",
                   "-Dfile.encoding=UTF-8", "-cp", cp,
                   "com.museone.gateway.WorkerMain"]
            return Worker(key, cmd, {"className": class_name,
                                     "ext": ext, "siteKey": site_key})
    elif ".py" in lower:
        kind = "python"
        key = hashlib.sha256(
            f"py|{api}|{site_key}|{ext}".encode()).hexdigest()

        def factory():
            script = download(api, 8 << 20)
            cmd = [PYTHON, "-u", str(ROOT / "workers" / "python_worker.py")]
            return Worker(key, cmd, {"scriptPath": str(script),
                                     "ext": ext, "siteKey": site_key})
    elif ".js" in lower:
        kind = "js"
        key = hashlib.sha256(
            f"js|{api}|{site_key}|{ext}".encode()).hexdigest()

        def factory():
            script = download(api, 8 << 20)
            cmd = [NODE, str(ROOT / "workers" / "js_worker.mjs")]
            return Worker(key, cmd, {"scriptPath": str(script),
                                     "apiUrl": api,
                                     "ext": ext, "siteKey": site_key})
    else:
        raise ValueError(f"网关不支持的 api: {api[:80]}")

    worker = get_worker(key, factory)
    try:
        return worker.call(action, arguments)
    except (TimeoutError, BrokenPipeError, ValueError):
        drop_worker(key)
        raise


# ---------------------------------------------------------------- UDID 页
# iPad/iPhone 无电脑取 UDID：Profile Service 描述文件只读 UDID/名称/型号，
# 设备回 POST 后 301 跳回显示页。UDID 不写日志、不存盘。

def _udid_page(body: str) -> bytes:
    return f"""<!doctype html><html lang="zh-CN"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<title>Muse One 设备注册</title><style>
body{{margin:0;font-family:-apple-system,"PingFang SC",sans-serif;background:#04121f;color:#fff;min-height:100vh;display:flex;align-items:center;justify-content:center}}
.card{{text-align:center;padding:32px 24px;max-width:480px;width:100%;box-sizing:border-box}}
h1{{font-size:32px;margin:0 0 10px}}.sub{{color:#9fc3d8;font-size:17px;line-height:1.7;margin:0 0 28px}}
a.btn,button.btn{{display:block;width:100%;box-sizing:border-box;background:#0a84ff;color:#fff;text-decoration:none;font-size:22px;font-weight:700;padding:20px;border-radius:20px;border:0}}
.steps{{text-align:left;color:#cfe6f2;font-size:17px;line-height:2;margin:26px 4px}}
.note{{color:#7d9db0;font-size:14px;line-height:1.7;margin-top:24px}}
.udid{{background:#0b2438;border:1px solid #1d4a68;border-radius:16px;padding:18px 12px;font-size:19px;word-break:break-all;line-height:1.6;margin:0 0 20px;-webkit-user-select:all;user-select:all}}
</style></head><body><div class="card">{body}</div></body></html>""".encode()


def _udid_home() -> bytes:
    return _udid_page("""
<h1>获取这台设备的 UDID</h1>
<p class="sub">用来把这台 iPad 注册到你的开发者账号，<br>注册后才能装 Muse One。</p>
<a class="btn" href="/udid/profile">点这里开始</a>
<div class="steps">
1. 弹窗点「允许」<br>
2. 打开「设置」，点最上面的「已下载描述文件」<br>
3. 点「安装」，输入锁屏密码，再点「安装」<br>
4. 自动跳回这一页，就会显示 UDID
</div>
<p class="note">必须用这台 iPad 的 Safari 打开本页。<br>
描述文件只读取 UDID、设备名和型号，不装任何东西；<br>
显示「未验证」是正常的。拿到 UDID 后可在设置里删掉它。</p>""")


def _udid_profile(host: str) -> bytes:
    callback = f"https://{host}/udid/callback"
    return f"""<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>PayloadContent</key><dict>
<key>URL</key><string>{callback}</string>
<key>DeviceAttributes</key><array>
<string>UDID</string><string>DEVICE_NAME</string>
<string>PRODUCT</string><string>VERSION</string>
</array></dict>
<key>PayloadDisplayName</key><string>Muse One 设备注册</string>
<key>PayloadDescription</key><string>只读取 UDID、设备名和型号，用于注册到你的开发者账号装 Muse One。</string>
<key>PayloadIdentifier</key><string>com.liujie.muse.udid</string>
<key>PayloadOrganization</key><string>Muse One</string>
<key>PayloadType</key><string>Profile Service</string>
<key>PayloadUUID</key><string>7E3A9C14-5B2D-4F8A-9E61-2C4D8B0A6F35</string>
<key>PayloadVersion</key><integer>1</integer>
</dict></plist>""".encode()


def _udid_show(query: str) -> bytes:
    import html as _html
    params = urllib.parse.parse_qs(query)
    udid = (params.get("u") or [""])[0]
    name = (params.get("n") or [""])[0]
    if not re.fullmatch(r"[0-9A-Fa-f-]{25,40}", udid or ""):
        return _udid_page("""
<h1>没拿到 UDID</h1>
<p class="sub">再试一次，按步骤装描述文件。</p>
<a class="btn" href="/udid">重新开始</a>""")
    label = _html.escape(name) if name else "这台设备"
    return _udid_page(f"""
<h1>拿到了</h1>
<p class="sub">{label} 的 UDID 是：</p>
<div class="udid" id="u">{_html.escape(udid)}</div>
<button class="btn" onclick="navigator.clipboard.writeText(document.getElementById('u').textContent.trim()).then(()=>this.textContent='已复制 ✓')">点这里复制 UDID</button>
<div class="steps">
1. 打开苹果设备注册页（下面链接）<br>
2. Device Name 填：iPad 10<br>
3. Device ID (UDID) 粘贴刚复制的<br>
4. 点 Continue，再点 Register
</div>
<a class="btn" style="background:#123a56" href="https://developer.apple.com/account/resources/devices/list">打开苹果注册页</a>
<p class="note">注册完告诉 Muse，重新打包后 iPad 就能装了。<br>UDID 不要发到聊天里，自己粘贴就行。</p>""")


# ---------------------------------------------------------------- HTTP

class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt, *args):
        # UDID 显示页的 query 里有 UDID，日志里抹掉。
        msg = fmt % args
        msg = re.sub(r"(/udid/show)\?[^ ]*", r"\1?<redacted>", msg)
        log(self.address_string(), msg)

    def _send(self, code: int, body: bytes, ctype="application/json"):
        self.send_response(code)
        self.send_header("Content-Type", ctype + "; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def _json(self, code: int, obj: dict):
        self._send(code, json.dumps(obj, ensure_ascii=False).encode())

    def do_GET(self):
        path, _, query = self.path.partition("?")
        if path.rstrip("/") in ("/health", ""):
            self._json(200, {"ok": True, "service": "muse-one-gateway",
                             "kinds": ["jar", "python", "js"],
                             "workers": len(_workers)})
        elif path.rstrip("/") == "/udid":
            self._send(200, _udid_home(), "text/html")
        elif path == "/udid/profile":
            host = self.headers.get("Host", "muse-one-gateway.onrender.com")
            body = _udid_profile(host)
            self.send_response(200)
            self.send_header("Content-Type", "application/x-apple-aspen-config")
            self.send_header("Content-Disposition",
                             'attachment; filename="muse-one-udid.mobileconfig"')
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        elif path == "/udid/show":
            self._send(200, _udid_show(query), "text/html")
        else:
            self._json(404, {"error": "not found"})

    def do_POST(self):
        if self.path.partition("?")[0] == "/udid/callback":
            try:
                length = int(self.headers.get("Content-Length", "0"))
                raw = self.rfile.read(min(max(length, 0), 1 << 20))
                text = raw.decode("utf-8", "ignore")

                def attr(key):
                    m = re.search(rf"<key>{key}</key>\s*<string>([^<]+)</string>",
                                  text)
                    return m.group(1).strip() if m else ""

                udid, name = attr("UDID"), attr("DEVICE_NAME")
                if not re.fullmatch(r"[0-9A-Fa-f-]{25,40}", udid or ""):
                    udid, name = "", ""
                target = "/udid/show?" + urllib.parse.urlencode(
                    {"u": udid, "n": name})
                # 设备 POST 后靠 301 跳回 Safari 显示页。
                self.send_response(301)
                self.send_header("Location", target)
                self.send_header("Content-Length", "0")
                self.end_headers()
            except Exception as exc:  # noqa: BLE001
                log("udid callback failed:", type(exc).__name__)
                self._json(502, {"error": "udid callback failed"})
            return
        if "/v1/spider/invoke" not in self.path:
            self._json(404, {"error": "not found"})
            return
        if TOKEN:
            auth = self.headers.get("Authorization", "")
            if auth != f"Bearer {TOKEN}":
                self._json(401, {"error": "unauthorized"})
                return
        elif not ALLOW_NO_AUTH:
            self._json(500, {"error": "网关未设置 GATEWAY_TOKEN"})
            return
        try:
            length = int(self.headers.get("Content-Length", "0"))
            if length <= 0 or length > (1 << 20):
                raise ValueError("请求体大小不合法")
            payload = json.loads(self.rfile.read(length))
            result = invoke(payload)
            # 结果本身是 CMS JSON 字符串，原样回给 App。
            try:
                parsed = json.loads(result)
                self._json(200, parsed if isinstance(parsed, dict)
                           else {"result": result})
            except Exception:
                self._json(200, {"result": result})
        except TimeoutError as exc:
            self._json(504, {"error": str(exc)})
        except Exception as exc:  # noqa: BLE001
            log("invoke failed:", exc)
            self._json(502, {"error": str(exc)[:500]})


def main():
    CACHE.mkdir(parents=True, exist_ok=True)
    if not TOKEN and not ALLOW_NO_AUTH:
        log("警告: 未设置 GATEWAY_TOKEN，invoke 将拒绝请求")
    server = ThreadingHTTPServer(("0.0.0.0", PORT), Handler)
    log(f"listening on :{PORT} cache={CACHE}")
    server.serve_forever()


if __name__ == "__main__":
    main()
