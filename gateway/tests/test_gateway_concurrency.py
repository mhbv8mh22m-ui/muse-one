#!/usr/bin/env python3
"""网关并发回归测试（无 Java/网络依赖，假 worker 进程）。

覆盖插件整排超时的三个根源修复：
1. 建 worker 不攥全局锁——一个 key 建得慢，不堵其他 key；
2. 同 key 并发只建一次；
3. multiplex worker 并行调用、回复按 id 分发不串话；
4. 单站报错/超时不杀共用 worker。
运行：python3 gateway/tests/test_gateway_concurrency.py
"""
import os
import sys
import tempfile
import threading
import time
from pathlib import Path

os.environ.setdefault("CACHE_DIR", tempfile.mkdtemp(prefix="gw-test-"))
os.environ.setdefault("ALLOW_NO_AUTH", "1")
os.environ.setdefault("ALLOW_PRIVATE", "1")  # 下载兜底测试不真连外网
sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

import gateway  # noqa: E402

FAKE_WORKER = r"""
import json, sys, threading, time
def handle(payload):
    delay = float((payload.get("arguments") or {}).get("delay", 0))
    if delay:
        time.sleep(delay)
    reply = {"id": payload.get("id"), "ok": True,
             "result": json.dumps({"site": payload.get("siteKey", ""),
                                   "action": payload.get("action", "")})}
    if (payload.get("arguments") or {}).get("fail"):
        reply = {"id": payload.get("id"), "ok": False, "error": "站内报错"}
    sys.stdout.write(json.dumps(reply) + "\n")
    sys.stdout.flush()
for line in sys.stdin:
    payload = json.loads(line)
    if "action" not in payload:
        sys.stdout.write(json.dumps(
            {"id": payload.get("id"), "ok": True}) + "\n")
        sys.stdout.flush()
    else:
        threading.Thread(target=handle, args=(payload,),
                         daemon=True).start()
"""


def make_worker(key):
    return gateway.Worker(
        key, [sys.executable, "-u", "-c", FAKE_WORKER],
        {"className": "Demo", "ext": "", "siteKey": key},
        multiplex=True)


def test_creation_not_serialized():
    started = time.time()
    results = {}

    def slow_factory(name):
        def factory():
            time.sleep(1.5)  # 模拟下载+转 JAR
            return make_worker(name)
        return factory

    threads = [
        threading.Thread(
            target=lambda n=n: results.__setitem__(
                n, gateway.get_worker("slow-" + n, slow_factory(n))))
        for n in ("a", "b", "c")
    ]
    for t in threads:
        t.start()
    for t in threads:
        t.join(timeout=10)
    elapsed = time.time() - started
    assert len(results) == 3, results
    # 并行建约 1.5 秒；旧版全局锁串行要 4.5 秒以上。
    assert elapsed < 3.0, f"建 worker 被串行化了: {elapsed:.1f}s"
    print(f"ok 建 worker 并行 {elapsed:.1f}s")


def test_same_key_created_once():
    calls = []
    barrier = threading.Barrier(6)

    def factory():
        calls.append(1)
        time.sleep(0.5)
        return make_worker("same")

    got = []

    def run():
        barrier.wait()
        got.append(gateway.get_worker("same-key", factory))

    threads = [threading.Thread(target=run) for _ in range(6)]
    for t in threads:
        t.start()
    for t in threads:
        t.join(timeout=10)
    assert len(calls) == 1, f"同 key 建了 {len(calls)} 次"
    assert len({id(w) for w in got}) == 1
    print("ok 同 key 只建一次")


def test_multiplex_parallel_and_routed():
    worker = gateway.get_worker("mux", lambda: make_worker("mux"))
    results = {}
    started = time.time()

    def run(name, delay):
        results[name] = worker.call(
            "home", {"delay": delay},
            {"className": "Demo", "ext": "", "siteKey": name})

    threads = [threading.Thread(target=run, args=(f"s{i}", 1.0))
               for i in range(4)]
    for t in threads:
        t.start()
    for t in threads:
        t.join(timeout=10)
    elapsed = time.time() - started
    assert elapsed < 2.0, f"共用 worker 调用被串行化了: {elapsed:.1f}s"
    for i in range(4):
        assert f'"site": "s{i}"' in results[f"s{i}"], results
    print(f"ok 共用 worker 并行且不串话 {elapsed:.1f}s")


def test_site_error_keeps_worker():
    worker = gateway.get_worker("mux", lambda: make_worker("mux"))
    try:
        worker.call("home", {"fail": True},
                    {"className": "Demo", "ext": "", "siteKey": "bad"})
        raise AssertionError("应抛 WorkerCallError")
    except gateway.WorkerCallError:
        pass
    assert worker.alive()
    assert gateway.get_worker("mux", lambda: make_worker("mux")) is worker
    print("ok 单站报错不杀共用 worker")


def test_download_mirror_fallback():
    """fan.txt 原链 403（冷归档）时走镜像，不整排挂。"""
    import urllib.error
    dead = ("https://fs-im-kefu.7moor-fs1.com/29397395/x/"
            "1707044072121/fan.txt")
    assert gateway.mirror_urls(dead) == [gateway._FAN_MIRROR]
    assert gateway.mirror_urls(
        "https://github.moeyy.xyz/raw.githubusercontent.com/a/b/main/x.jar"
    ) == ["https://raw.githubusercontent.com/a/b/main/x.jar"]
    assert gateway.mirror_urls("https://example.com/x.jar") == []

    real_fetch = gateway._fetch_to
    tried = []

    def fake_fetch(url, tmp, max_bytes, headers):
        tried.append(url)
        if url == dead:
            raise urllib.error.HTTPError(url, 403, "Forbidden", None, None)
        tmp.write_bytes(b"PK-mirror")

    gateway._fetch_to = fake_fetch
    try:
        path = gateway.download(dead, 1 << 20)
        assert path.read_bytes() == b"PK-mirror"
        assert tried[-1] == gateway._FAN_MIRROR, tried
        # 都下不动时错误说人话，带站名和 HTTP 码。
        def always_403(url, tmp, max_bytes, headers):
            raise urllib.error.HTTPError(url, 403, "Forbidden", None, None)
        gateway._fetch_to = always_403
        try:
            gateway.download("https://dead.example.com/x.jar", 1 << 20)
            raise AssertionError("应抛下载失败")
        except ValueError as exc:
            assert "dead.example.com" in str(exc) and "403" in str(exc), exc
    finally:
        gateway._fetch_to = real_fetch
    print("ok 下载 403 走镜像兜底、报错说人话")


def test_native_guard_detected():
    # 王二小仓 spider 结构：加密 payload + ARM .so，
    # 必须识别为原生加固包快速说人话，不起 JVM 硬撞。
    wex = ["classes.dex", "META-INF/MANIFEST.MF",
           "assets/wexguard_v7.so", "assets/wexguard_v8.so",
           "assets/wexshinidie.guard"]
    reason = gateway._native_guard_reason(wex)
    assert reason and "原生加固包" in reason, reason
    # 普通 JAR（只有 dex）不误判；只有 .so 没 .guard 也不判。
    assert gateway._native_guard_reason(
        ["classes.dex", "META-INF/MANIFEST.MF"]) is None
    assert gateway._native_guard_reason(
        ["classes.dex", "lib/arm64-v8a/libx.so"]) is None
    print("ok 原生加固包识别、不误判普通 JAR")


if __name__ == "__main__":
    gateway.TIMEOUT = 10
    test_creation_not_serialized()
    test_same_key_created_once()
    test_multiplex_parallel_and_routed()
    test_site_error_keeps_worker()
    test_download_mirror_fallback()
    test_native_guard_detected()
    for worker in list(gateway._workers.values()):
        worker.kill()
    print("全部通过")
