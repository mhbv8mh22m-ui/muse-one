FROM eclipse-temurin:21-jdk-jammy

RUN apt-get update && apt-get install -y --no-install-recommends \
      python3 python3-pip nodejs curl unzip ca-certificates \
    && rm -rf /var/lib/apt/lists/* \
    && pip3 install --no-cache-dir requests beautifulsoup4 lxml pycryptodome

WORKDIR /app
COPY . /app
RUN sh build.sh && mkdir -p /app/.cache

ENV PORT=8080 CACHE_DIR=/app/.cache JAVA_BIN=java NODE_BIN=node PYTHON_BIN=python3
EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=5s \
  CMD curl -fsS http://127.0.0.1:${PORT}/health || exit 1
CMD ["python3", "-u", "gateway.py"]
