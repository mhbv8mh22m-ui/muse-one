FROM eclipse-temurin:21-jdk-jammy

RUN apt-get update && apt-get install -y --no-install-recommends \
      python3 python3-pip nodejs curl unzip ca-certificates \
    && rm -rf /var/lib/apt/lists/* \
    && pip3 install --no-cache-dir requests beautifulsoup4 lxml pycryptodome

WORKDIR /app
COPY . /app

# 免费档只有 0.1 核 / 512M：JVM 堆压小、关掉字节码校验
# （dex2jar 产物有非法 stackmap，开校验会 VerifyError，
# 插件进程直接退出、整批请求 502）。
# worker 数从 8 降到 2：0.1 核上开 3 个只会互相抢 CPU，
# 每个都变慢；开 2 个让请求快进快出，比多开更准更快。
# 这几行是对 gateway.py 的构建期补丁，后续把改动并回源码后可删除。
# 版本 8：DEX 转换缓存按内容哈希失效+产物校验（修厂长源缺 FM/K/h），/health 能看出部署有没有生效。
RUN sed -i \
      -e 's/GATEWAY_VERSION = 4/GATEWAY_VERSION = 8/' \
      -e 's/GATEWAY_VERSION = 5/GATEWAY_VERSION = 8/' \
      -e 's/GATEWAY_VERSION = 6/GATEWAY_VERSION = 8/' \
      -e 's/GATEWAY_VERSION = 7/GATEWAY_VERSION = 8/' \
      -e 's/MAX_WORKERS", "8"/MAX_WORKERS", "2"/' \
      -e 's/MAX_WORKERS", "3"/MAX_WORKERS", "2"/' \
      -e 's/"-Xmx512m", "-cp"/"-Xmx192m", "-XX:MaxMetaspaceSize=96m", "-cp"/' \
      -e 's/\[JAVA, "-Xmx256m", "-XX:MaxMetaspaceSize=128m",/[JAVA, "-Xmx200m", "-XX:MaxMetaspaceSize=96m", "-Xss512k", "-Xverify:none",/' \
      gateway.py \
    && grep -q 'Xmx192m' gateway.py \
    && grep -q 'Xverify:none' gateway.py \
    && grep -q 'GATEWAY_VERSION = 8' gateway.py \
    && grep -q 'MAX_WORKERS", "2"' gateway.py

RUN sh build.sh && mkdir -p /app/.cache

# 构建期预热：把用到的源仓 spider.jar 当场转成 JVM 字节码，连缓存一起烤进镜像。
# 免费档 0.1 核现场转换要几分钟，第一次测速会整排超时；
# 镜像里带着缓存，实例一起来就是热的（配合 .github 里的保活）。
# 大叔现在的两个仓：qist 的 spider.jar 和肥猫那颗 445KB 的 png 伪装 jar。
# 换仓时改 WARMUP_JAR_URLS（空格分隔多个），单个失败不阻断构建。
ENV CACHE_DIR=/app/.cache
ENV WARMUP_JAR_URLS="https://qist.wyfc.qzz.io/xiaosa/spider.jar https://img2.gelonghui.com/library/39734-6aae12c8-0cd4-4119-941b-0c0db3c355be.png"
RUN sed -i 's/timeout=120)/timeout=900)/' gateway.py \
    && python3 warmup.py \
    && du -sh /app/.cache

ENV PORT=8080 JAVA_BIN=java NODE_BIN=node PYTHON_BIN=python3
expose 8080
HEALTHCHECK --interval=30s --timeout=5s \
  CMD curl -fsS http://127.0.0.1:${PORT}/health || exit 1
CMD ["python3", "-u", "gateway.py"]
