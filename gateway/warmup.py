"""构建期预热：把配好的 spider.jar / png-jar 提前转成 JVM 字节码并落进镜像缓存。

环境变量 WARMUP_JAR_URLS 空格分隔多个地址。单个地址失败只打印跳过，
不让整个构建挂掉（源站偶发抖动不该阻断发布）。
"""
import os
import sys

import gateway


def main() -> int:
    urls = os.environ.get("WARMUP_JAR_URLS", "").split()
    if not urls:
        print("warmup: WARMUP_JAR_URLS 为空，跳过")
        return 0
    ok = 0
    for url in urls:
        try:
            result = gateway.prepare_jar(url)
            print(f"warmup ok: {url} -> {result}")
            ok += 1
        except Exception as exc:  # noqa: BLE001 - 预热失败不影响服务启动
            print(f"warmup skip: {url} ({exc!r})")
    print(f"warmup done: {ok}/{len(urls)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
