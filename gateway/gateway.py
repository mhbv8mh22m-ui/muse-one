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
                                     "ext": ext, "siteKey": site_key})
    else:
        raise ValueError(f"网关不支持的 api: {api[:80]}")

    worker = get_worker(key, factory)
    try:
        return worker.call(action, arguments)
    except (TimeoutError, BrokenPipeError, ValueError):
        drop_worker(key)
        raise


# ---------------------------------------------------------------- HTTP

class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt, *args):
        log(self.address_string(), fmt % args)

    def _send(self, code: int, body: bytes, ctype="application/json"):
        self.send_response(code)
        self.send_header("Content-Type", ctype + "; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def _json(self, code: int, obj: dict):
        self._send(code, json.dumps(obj, ensure_ascii=False).encode())

    def do_GET(self):
        if self.path.rstrip("/") in ("/health", ""):
            self._json(200, {"ok": True, "service": "muse-one-gateway",
                             "kinds": ["jar", "python", "js"],
                             "workers": len(_workers)})
        else:
            self._json(404, {"error": "not found"})

    def do_POST(self):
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
