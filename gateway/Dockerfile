FROM eclipse-temurin:21-jdk-jammy

RUN apt-get update && apt-get install -y --no-install-recommends \
      python3 python3-pip nodejs curl unzip ca-certificates \
    && rm -rf /var/lib/apt/lists/* \
    && pip3 install --no-cache-dir requests beautifulsoup4 lxml pycryptodome

WORKDIR /app
COPY . /app

# 免费档只有 512M 内存：把 dex2jar 与插件 JVM 的堆压下来，
# 关掉字节码校验（dex2jar 产物有非法 stackmap，开校验会 VerifyError，
# 插件进程直接退出、整批请求 502），并发 worker 收到 3。
# 这几行是对 gateway.py 的构建期补丁，后续把改动并回源码后可删除。
RUN sed -i \
      -e 's/GATEWAY_VERSION = 4/GATEWAY_VERSION = 5/' \
      -e 's/MAX_WORKERS", "8"/MAX_WORKERS", "3"/' \
      -e 's/"-Xmx512m", "-cp"/"-Xmx192m", "-XX:MaxMetaspaceSize=96m", "-cp"/' \
      -e 's/\[JAVA, "-Xmx256m", "-XX:MaxMetaspaceSize=128m",/[JAVA, "-Xmx200m", "-XX:MaxMetaspaceSize=96m", "-Xss512k", "-Xverify:none",/' \
      gateway.py \
    && grep -q 'Xmx192m' gateway.py \
    && grep -q 'Xverify:none' gateway.py \
    && grep -q 'GATEWAY_VERSION = 5' gateway.py

RUN sh build.sh && mkdir -p /app/.cache

ENV PORT=8080 CACHE_DIR=/app/.cache JAVA_BIN=java NODE_BIN=node PYTHON_BIN=python3
EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=5s \
  CMD curl -fsS http://127.0.0.1:${PORT}/health || exit 1
CMD ["python3", "-u", "gateway.py"]
