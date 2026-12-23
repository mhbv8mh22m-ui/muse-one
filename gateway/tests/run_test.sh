#!/bin/sh
# 本地端到端测试：JAR(DEX) / Python / JS 三类演示源各调 home/search/play。
set -eu
cd "$(dirname "$0")/.."
sh build.sh >/dev/null
cd tests/demo
rm -rf classes && mkdir -p classes
javac --release 8 -encoding UTF-8 \
  -cp ../../gateway.jar:../../lib/gson-2.11.0.jar -d classes Demo.java 2>/dev/null
java -cp ../../lib/dx-30.0.2.jar com.android.dx.command.Main \
  --dex --output=classes.dex classes
jar --create --file demo-spider.jar classes.dex
rm -rf classes classes.dex
cd ../..

python3 -m http.server 18081 --directory tests/demo >/dev/null 2>&1 &
FILE_PID=$!
GATEWAY_TOKEN=test123 ALLOW_PRIVATE=1 PORT=18080 \
  CACHE_DIR="$(pwd)/.cache-test" python3 -u gateway.py >/tmp/gateway-test.log 2>&1 &
GW_PID=$!
trap 'kill $FILE_PID $GW_PID 2>/dev/null || true' EXIT
sleep 2
curl -fsS http://127.0.0.1:18080/health; echo

call() {
  curl -fsS -X POST http://127.0.0.1:18080/v1/spider/invoke \
    -H 'Authorization: Bearer test123' -H 'Content-Type: application/json' \
    -d "$1"; echo
}
BASE=http://127.0.0.1:18081
echo "== JAR home =="
call "{\"action\":\"home\",\"site\":{\"key\":\"demo\",\"name\":\"演示\",\"api\":\"csp_Demo\",\"jar\":\"$BASE/demo-spider.jar\",\"ext\":\"\"},\"arguments\":{\"filter\":true}}"
echo "== JAR detail =="
call "{\"action\":\"detail\",\"site\":{\"key\":\"demo\",\"name\":\"演示\",\"api\":\"csp_Demo\",\"jar\":\"$BASE/demo-spider.jar\",\"ext\":\"\"},\"arguments\":{\"ids\":[\"m1\"]}}"
echo "== Python home =="
call "{\"action\":\"home\",\"site\":{\"key\":\"pydemo\",\"name\":\"演示\",\"api\":\"$BASE/demo.py\",\"ext\":\"\"},\"arguments\":{\"filter\":true}}"
echo "== Python play =="
call "{\"action\":\"play\",\"site\":{\"key\":\"pydemo\",\"name\":\"演示\",\"api\":\"$BASE/demo.py\",\"ext\":\"\"},\"arguments\":{\"flag\":\"线路\",\"id\":\"https://example.com/p.m3u8\",\"vipFlags\":[]}}"
echo "== JS home =="
call "{\"action\":\"home\",\"site\":{\"key\":\"jsdemo\",\"name\":\"演示\",\"api\":\"$BASE/demo.js\",\"ext\":\"\"},\"arguments\":{\"filter\":true}}"
echo "== JS search =="
call "{\"action\":\"search\",\"site\":{\"key\":\"jsdemo\",\"name\":\"演示\",\"api\":\"$BASE/demo.js\",\"ext\":\"\"},\"arguments\":{\"keyword\":\"测试\",\"quick\":false,\"page\":1}}"
echo "== 未授权应 401 =="
curl -s -o /dev/null -w '%{http_code}\n' -X POST \
  http://127.0.0.1:18080/v1/spider/invoke -d '{}'
