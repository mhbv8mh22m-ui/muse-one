# Muse One 插件网关（JAR / Python / JS）

iOS 不能直接跑 Android JAR（DEX）、Python 脚本，JS 也有本地引擎跑不了的。
这个网关在服务器上替 App 跑这三类 TVBox type-3 源，App 只收标准 CMS JSON。

## 怎么跑

- **JAR（csp_）**：下载站点 JAR → dex2jar 把 `classes.dex` 转成 JVM 字节码 →
  配 Android / CatVod 宿主 ABI 垫片（`java/src`）在独立 JVM 子进程里执行，
  调用 `init/homeContent/categoryContent/detailContent/searchContent/playerContent`。
- **Python（.py）**：独立 Python 子进程加载脚本，内置 `base.spider` 垫片
  （requests / BeautifulSoup / lxml / pycryptodome 已装）。
- **JS（.js）**：独立 Node 子进程，桥接 `req`（同步）/ `local` / `pdfh/pdfa/pd` /
  `md5X` / base64 等，与 App 内 JS 环境对齐。App 本地 JS 优先，跑不了才走网关。

每个站点一个常驻 worker（保留 Cookie/登录态），空闲 10 分钟回收；
子进程环境变量清空、工作目录隔离、单次调用 28 秒超时杀进程。
下载地址做 SSRF 检查（拒绝内网），接口必须带 Bearer Token。

## 部署（Render 免费档示例）

仓库根目录有 `render.yaml`。打开
<https://render.com/deploy?repo=https://github.com/mhbv8mh22m-ui/muse-one>
登录后点 Apply，Render 会自动生成 `GATEWAY_TOKEN`。
部署完在 Render 服务页复制地址（如 `https://muse-one-gateway.onrender.com`）
和环境变量里的 `GATEWAY_TOKEN`，填进 App「设置 → 插件源」：
网关地址填服务地址，Token 填那串值。免费档闲置会休眠，首次调用慢几十秒。

也可以在任何有 Docker 的机器上：

```sh
docker build -t muse-one-gateway gateway/
docker run -d -p 8080:8080 -e GATEWAY_TOKEN=自己定一串长随机值 muse-one-gateway
```

本地直接跑（需 JDK 21、Node、Python 3）：

```sh
cd gateway && sh build.sh
GATEWAY_TOKEN=xxx python3 gateway.py
```

## 协议

```
GET  /health
POST /v1/spider/invoke   Authorization: Bearer <GATEWAY_TOKEN>
{"version":1,"action":"home|category|search|detail|play",
 "site":{"key","name","api","jar","ext","type"},"arguments":{...}}
```

## 已知边界

- 加固/原生 JAR（带 .so、Guard 壳、WebView 嗅探）跑不了，会明确报错。
- JAR 垫片覆盖常用宿主 ABI；缺类/缺方法时错误信息会写明缺什么，补垫片即可。
- Python/JS/JAR 都是执行远程代码：只给自己用，Token 不要外泄，
  不要把网关公开给陌生人（等于开放远程执行）。
- 免费档休眠/限流时源会慢或超时；稳定用建议付费小实例或自有 VPS。

## 测试

```sh
cd gateway && sh tests/run_test.sh
```

演示源在 `tests/demo/`（Java 演示源现场编译成 DEX 打包），
三类各调 home/detail/play/search 并校验未授权 401。
