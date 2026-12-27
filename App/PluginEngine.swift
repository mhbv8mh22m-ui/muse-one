import CommonCrypto
import CryptoKit
import Foundation
@preconcurrency import JavaScriptCore

enum PluginError: LocalizedError {
    case scriptFetch(String)
    case unsupportedAsset(String)
    case missingFunction(String, String)
    case jsException(String, String)
    case timeout(String)
    case unsupportedKind(SiteKind, String)
    case jarUnsupported(String, String)
    case jarMissing(String, String)

    var errorDescription: String? {
        switch self {
        case .scriptFetch(let message):
            return "插件脚本加载失败：\(message)"
        case .unsupportedAsset(let name):
            return "插件依赖了应用内资源「\(name)」，Muse One 暂未内置该库"
        case .missingFunction(let site, let function):
            return "插件源「\(site)」没有实现 \(function)()"
        case .jsException(let site, let message):
            return "插件源「\(site)」运行出错：\(message)"
        case .timeout(let site):
            return "插件源「\(site)」响应超时"
        case .unsupportedKind(let kind, let site):
            switch kind {
            case .jarPlugin:
                return "「\(site)」的 JAR 插件暂不支持"
            case .pythonPlugin:
                return "「\(site)」是 Python 插件，去「设置 → 插件源」"
                    + "填插件网关地址后就能用"
            default:
                return "「\(site)」的来源类型暂不支持"
            }
        case .jarMissing(let site, let className):
            return "「\(site)」是 JAR 插件（csp_\(className)），"
                + "但订阅里没带 JAR 地址（顶层 spider 为空）。"
                + "先在源管理里刷新这个仓；刷新后还这样，"
                + "就是这个仓本身没给 JAR，换同名源试。"
        case .jarUnsupported(let site, let className):
            return "「\(site)」是专有 JAR 插件（csp_\(className)），"
                + "iOS 不能直接跑 Android 代码。"
                + "这台设备还没填插件网关：去「设置 → 插件源」"
                + "填网关地址和 Token（每台设备都要填 Token，"
                + "地址会经 iCloud 同步）；"
                + "XBPQ 规则类和 App 接口类不用网关、直接可用。"
        }
    }
}

/// JavaScript spider runtime for TVBox `type: 3` sites whose `api` is a
/// `.js` file. Two shapes are supported:
///
/// 1. Standalone T3 spiders exporting { init, home, homeVod, category,
///    detail, search, play } (via `export default`, `__jsEvalReturn()`,
///    or plain global functions), including drpy engine scripts
///    (api = drpy2.min.js, ext = rule file) when their imports resolve.
/// 2. A fallback drpy rule interpreter: if the engine script cannot run
///    (e.g. it imports app-bundled assets), the rule file from `ext` is
///    evaluated on its own and common rule fields are interpreted
///    natively (see DrpyRule.swift).
///
/// Host bridges mirror the CatVod/TVBox JS environment: synchronous
/// `req`, `local` storage, `pdfh/pdfa/pd` HTML selectors, `md5X`,
/// base64, `aesX`, `joinUrl`, timers and console logging. Each site
/// gets its own JSContext on its own serial queue (max 12 cached).
enum PluginEngine {

    // MARK: Public API

    /// Call a spider function and return its result as a JSON string
    /// (spiders may return either a JSON string or an object).
    static func call(
        site: Site, function: String, args: [Any],
        allowGatewayFallback: Bool = true
    ) async throws -> String {
        // 入口强制离开调用方 actor：搜源/详情常从
        // MainActor 任务进来，prepare 里的脚本变换
        // 正则、JSContext 创建、prelude 求值都是
        // 同步重活，留在主线程会把秒数/返回一起
        // 冻住（1921 真机停 1 秒）。detached 后
        // 全程在后台，取消由外层竞速兜底。
        let siteBox = SiteBox(site)
        let argsBox = ArgsBox(args)
        return try await Task.detached(
            priority: .userInitiated
        ) {
            try await callOffMain(
                site: siteBox.site, function: function,
                args: argsBox.args,
                allowGatewayFallback: allowGatewayFallback)
        }.value
    }

    private final class SiteBox: @unchecked Sendable {
        let site: Site
        init(_ site: Site) { self.site = site }
    }

    private final class ArgsBox: @unchecked Sendable {
        let args: [Any]
        init(_ args: [Any]) { self.args = args }
    }

    private static func callOffMain(
        site: Site, function: String, args: [Any],
        allowGatewayFallback: Bool
    ) async throws -> String {
        if site.isJarPlugin {
            return try await JarPluginEngine.call(
                site: site, function: function, args: args)
        }
        if site.isPythonPlugin {
            // Python 源在插件网关上跑（iOS 不能内嵌 CPython 跑远程脚本）。
            guard let gateway = JarPluginEngine.gatewayURL() else {
                throw PluginError.unsupportedKind(site.kind, site.name)
            }
            return try await JarPluginEngine.callGateway(
                gateway: gateway, site: site,
                function: function, args: args)
        }
        guard site.isJSPlugin else {
            throw PluginError.unsupportedKind(site.kind, site.name)
        }
        let session = session(for: site)
        do {
            try await session.prepare()
            return try await session.call(function: function, args: args)
        } catch let error as PluginError {
            if case .timeout = error { evict(site) }
            // drpy 引擎跑不起来但 ext 是规则文件时，先切到
            // 本地 drpy 规则解释器重试一次（超时不重试）。
            switch error {
            case .jsException, .missingFunction, .unsupportedAsset:
                if (try? await session.forceDrpyFallback()) == true,
                   let result = try? await session.call(
                       function: function, args: args) {
                    return result
                }
            default:
                break
            }
            // 本地 JS 引擎跑不了（缺库/drpy 引擎资源等）时，
            // 填了网关就去网关 Node 环境再试一次。探活传
            // allowGatewayFallback=false 跳过这趟，免得
            // 测速整批被网关排队拖慢。
            if allowGatewayFallback,
               let gateway = JarPluginEngine.gatewayURL() {
                return try await JarPluginEngine.callGateway(
                    gateway: gateway, site: site,
                    function: function, args: args)
            }
            throw error
        }
    }

    // MARK: Session cache

    private static let cacheLock = NSLock()
    private static var sessions: [String: SpiderSession] = [:]
    private static var sessionOrder: [String] = []
    private static var scriptCache: [String: String] = [:]
    private static var scriptFetches: [String: Task<String, Error>] = [:]

    private static func cacheKey(_ site: Site) -> String {
        site.key + "|" + site.api + "|" + (site.ext ?? "")
    }

    private static func session(for site: Site) -> SpiderSession {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        let key = cacheKey(site)
        if let existing = sessions[key] { return existing }
        let session = SpiderSession(site: site)
        sessions[key] = session
        sessionOrder.append(key)
        while sessionOrder.count > 12 {
            let oldest = sessionOrder.removeFirst()
            sessions.removeValue(forKey: oldest)
        }
        return session
    }

    private static func evict(_ site: Site) {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        let key = cacheKey(site)
        sessions.removeValue(forKey: key)
        sessionOrder.removeAll { $0 == key }
    }

    /// Drop in-memory spider sessions and fetched scripts (Settings → 清除缓存).
    static func clearCaches() {
        cacheLock.lock()
        sessions.removeAll()
        sessionOrder.removeAll()
        scriptCache.removeAll()
        let inflight = Array(scriptFetches.values)
        scriptFetches.removeAll()
        cacheLock.unlock()
        inflight.forEach { $0.cancel() }
    }

    /// 拉插件脚本，相同地址并发合并成一枪：测速时几十个
    /// JS 源常共用同一份 drpy 引擎脚本，旧版 6 路同时
    /// 开测就把同一份几百 KB 脚本拉 6 遍，互相抢带宽。
    /// 现在先到的一路真拉，其余等同一份结果。
    static func fetchScript(_ urlString: String) async throws -> String {
        cacheLock.lock()
        if let cached = scriptCache[urlString] {
            cacheLock.unlock()
            return cached
        }
        if let inflight = scriptFetches[urlString] {
            cacheLock.unlock()
            return try await inflight.value
        }
        let task = Task { try await APIClient.fetchText(urlString) }
        scriptFetches[urlString] = task
        cacheLock.unlock()
        do {
            let text = try await task.value
            cacheLock.lock()
            scriptFetches[urlString] = nil
            // 脚本缓存封顶：最多 24 份、单份超 2MB 不常驻，防内存涨。
            if text.utf8.count <= 2 * 1024 * 1024 {
                if scriptCache.count >= 24 { scriptCache.removeAll() }
                scriptCache[urlString] = text
            }
            cacheLock.unlock()
            return text
        } catch {
            cacheLock.lock()
            scriptFetches[urlString] = nil
            cacheLock.unlock()
            throw error
        }
    }
}

// MARK: - One spider instance

final class SpiderSession {
    let site: Site
    private let queue = DispatchQueue(label: "muse.spider")
    private var context: JSContext?
    private var spider: JSValue?
    private var drpyRule: DrpyRule?
    private var prepared = false
    private var lastException: String?

    init(site: Site) { self.site = site }

    // MARK: Loading

    func prepare() async throws {
        if prepared { return }

        let rawScript: String
        if site.api == "muse://sample-spider" {
            rawScript = SampleSpider.source
        } else {
            do {
                rawScript = try await PluginEngine.fetchScript(site.api)
            } catch {
                // Engine unreachable but ext may be a drpy rule we can run.
                if try await prepareDrpyFallback() { prepared = true; return }
                throw PluginError.scriptFetch(error.localizedDescription)
            }
        }

        do {
            let script = try await ModuleTransform.transform(
                rawScript, baseURL: site.api, depth: 0
            )
            try await evaluateAndInit(script: script)
            prepared = true
        } catch {
            if try await prepareDrpyFallback() {
                prepared = true
                return
            }
            throw error
        }
    }

    private func evaluateAndInit(script: String) async throws {
        // JSContext 只在蜘蛛串行队列上创建/求值：
        // JSContext 非线程安全，旧版在调用方线程
        // 创建+跑 prelude，调用方是主线程就冻 UI，
        // 跨线程用同一 context 还可能崩。
        let ctx: JSContext = try await runOnQueue {
            let created = self.makeContext()
            self.context = created
            return created
        }

        let moduleValue: JSValue? = try await runOnQueue {
            self.lastException = nil
            ctx.evaluateScript(script, withSourceURL: APIClient.normalizedURL(self.site.api))
            if let message = self.lastException {
                throw PluginError.jsException(self.site.name, message)
            }
            return ctx.evaluateScript(
                "globalThis.__muse_modules && globalThis.__muse_modules["
                + ModuleTransform.jsString(self.site.api) + "]")
        }
        let exports = try await awaitPromise(moduleValue)

        try await runOnQueue {
            self.spider = self.findSpider(exports: exports, in: ctx)
            if self.spider == nil {
                // The script itself may be a drpy rule (var rule = {...}).
                if let rule = self.extractRule(exports: exports, from: ctx) {
                    self.drpyRule = DrpyRule(rule: rule, session: self)
                    return
                }
                throw PluginError.jsException(
                    self.site.name, "脚本没有导出 spider 对象"
                )
            }
        }

        if drpyRule == nil, let spider,
           spider.hasProperty("init"),
           spider.objectForKeyedSubscript("init").isObject {
            _ = try await call(function: "init", args: [site.ext ?? ""])
        }
    }

    /// ext points at a drpy rule file (or contains the rule text):
    /// evaluate it alone and interpret the rule natively.
    private func prepareDrpyFallback() async throws -> Bool {
        guard let ext = site.ext, !ext.isEmpty else { return false }
        let ruleText: String
        if ext.hasPrefix("http") {
            guard ext.lowercased().contains(".js") else { return false }
            ruleText = (try? await PluginEngine.fetchScript(ext)) ?? ""
        } else if ext.contains("rule") {
            ruleText = ext
        } else {
            return false
        }
        guard ruleText.contains("rule") else { return false }

        let baseURL = ext.hasPrefix("http") ? ext : site.api
        let script = try await ModuleTransform.transform(
            ruleText, baseURL: baseURL, depth: 0
        )
        let ctx: JSContext = try await runOnQueue {
            let created = self.makeContext()
            self.context = created
            self.spider = nil
            return created
        }
        let moduleValue: JSValue? = try await runOnQueue {
            self.lastException = nil
            ctx.evaluateScript(script)
            return ctx.evaluateScript(
                "globalThis.__muse_modules && globalThis.__muse_modules["
                + ModuleTransform.jsString(baseURL) + "]")
        }
        let exports = try await awaitPromise(moduleValue)
        let extracted: [String: Any]? = try await runOnQueue {
            self.extractRule(exports: exports, from: ctx)
        }
        guard let extracted else { return false }
        drpyRule = DrpyRule(rule: extracted, session: self)
        return true
    }

    /// 引擎已加载但调用失败时，强制切到 drpy 规则解释器。
    func forceDrpyFallback() async throws -> Bool {
        if drpyRule != nil { return true }
        let ok = try await prepareDrpyFallback()
        if ok { prepared = true }
        return ok
    }

    private func findSpider(exports: JSValue?, in ctx: JSContext) -> JSValue? {
        func usable(_ value: JSValue?) -> JSValue? {
            guard let value, value.isObject,
                  value.hasProperty("home") || value.hasProperty("category")
            else { return nil }
            return value
        }
        if let exports, exports.isObject {
            if let spider = usable(exports.objectForKeyedSubscript("default")) {
                ctx.setObject(spider, forKeyedSubscript: "__spider_default" as NSString)
                return spider
            }
            if let spider = usable(exports) { return spider }
            if let spider = usable(exports.objectForKeyedSubscript("__functions")) {
                return spider
            }
            if let factory = exports.objectForKeyedSubscript("__jsEvalReturn"),
               factory.isObject {
                lastException = nil
                if let spider = usable(factory.call(withArguments: [])),
                   lastException == nil {
                    return spider
                }
            }
        }
        if let spider = usable(ctx.objectForKeyedSubscript("__spider_default")) {
            return spider
        }
        if let factory = ctx.objectForKeyedSubscript("__jsEvalReturn"),
           factory.isObject {
            lastException = nil
            if let spider = usable(factory.call(withArguments: [])),
               lastException == nil {
                return spider
            }
        }
        // Plain global functions.
        let probe = ctx.evaluateScript("""
        (function () {
          var s = {};
          ['init','home','homeVod','category','detail','search','play']
            .forEach(function (n) {
              if (typeof globalThis[n] === 'function') s[n] = globalThis[n];
            });
          return s;
        })()
        """)
        return usable(probe)
    }

    private func extractRule(
        exports: JSValue?, from ctx: JSContext
    ) -> [String: Any]? {
        var ruleValue: JSValue?
        if let exports, exports.isObject {
            let candidate = exports.objectForKeyedSubscript("__rule")
            if let candidate, candidate.isObject { ruleValue = candidate }
        }
        if ruleValue == nil {
            let candidate = ctx.objectForKeyedSubscript("rule")
            if let candidate, candidate.isObject { ruleValue = candidate }
        }
        guard let ruleValue else { return nil }
        // js: 片段要用全局 rule，把模块作用域里的 rule 放回去。
        ctx.setObject(ruleValue, forKeyedSubscript: "rule" as NSString)
        guard let json = ctx.evaluateScript(
            "JSON.stringify(rule)"
        )?.toString(), !json.isEmpty,
              let data = json.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data)
                as? [String: Any] else {
            return nil
        }
        return dict
    }

    // MARK: Calling

    func call(function: String, args: [Any]) async throws -> String {
        if let drpyRule {
            return try await drpyRule.handle(function: function, args: args, site: site)
        }
        guard let spider else {
            throw PluginError.jsException(site.name, "插件尚未初始化")
        }
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let result = try self.callBlocking(
                        spider: spider, function: function, args: args
                    )
                    continuation.resume(returning: result)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// 等待模块 async IIFE 返回 exports（顶层 await/import 都在这里完成）。
    private func awaitPromise(_ value: JSValue?) async throws -> JSValue? {
        guard let value, value.isObject,
              let then = value.objectForKeyedSubscript("then"),
              then.isObject else {
            return value
        }
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let semaphore = DispatchSemaphore(value: 0)
                var resolved: JSValue?
                var rejected: String?
                let onResolve: @convention(block) (JSValue) -> Void = { result in
                    resolved = result
                    semaphore.signal()
                }
                let onReject: @convention(block) (JSValue) -> Void = { result in
                    rejected = result.toString() ?? "Promise rejected"
                    semaphore.signal()
                }
                self.runOnQueueSync {
                    then.call(withArguments: [onResolve, onReject])
                }
                if semaphore.wait(timeout: .now() + 30) == .timedOut {
                    continuation.resume(
                        throwing: PluginError.timeout(self.site.name))
                    return
                }
                if let rejected {
                    continuation.resume(throwing: PluginError.jsException(
                        self.site.name, rejected))
                    return
                }
                continuation.resume(returning: resolved)
            }
        }
    }

    private func callBlocking(
        spider: JSValue, function: String, args: [Any]
    ) throws -> String {
        var promise: JSValue?
        var immediate: JSValue?

        try runOnQueueSync {
            guard spider.hasProperty(function),
                  let fn = spider.objectForKeyedSubscript(function),
                  fn.isObject else {
                throw PluginError.missingFunction(self.site.name, function)
            }
            self.lastException = nil
            let result = fn.call(withArguments: args)
            if let message = self.lastException {
                throw PluginError.jsException(self.site.name, message)
            }
            guard let result, !result.isUndefined, !result.isNull else {
                immediate = nil
                return
            }
            if result.isObject,
               let then = result.objectForKeyedSubscript("then"),
               then.isObject {
                promise = result
            } else {
                immediate = result
            }
        }

        if let immediate {
            return Self.jsonString(from: immediate)
        }
        guard let promise else { return "" }

        // Await the promise (async spider functions).
        let semaphore = DispatchSemaphore(value: 0)
        var resolved: JSValue?
        var rejected: String?
        let onResolve: @convention(block) (JSValue) -> Void = { value in
            resolved = value
            semaphore.signal()
        }
        let onReject: @convention(block) (JSValue) -> Void = { value in
            rejected = value.toString() ?? "Promise rejected"
            semaphore.signal()
        }
        runOnQueueSync {
            promise.objectForKeyedSubscript("then")?
                .call(withArguments: [onResolve, onReject])
        }
        if semaphore.wait(timeout: .now() + 30) == .timedOut {
            throw PluginError.timeout(site.name)
        }
        if let rejected {
            throw PluginError.jsException(site.name, rejected)
        }
        guard let resolved, !resolved.isUndefined, !resolved.isNull else {
            return ""
        }
        return Self.jsonString(from: resolved)
    }

    static func jsonString(from value: JSValue) -> String {
        if value.isString { return value.toString() ?? "" }
        if let dict = value.toDictionary(),
           let data = try? JSONSerialization.data(withJSONObject: dict) {
            return String(data: data, encoding: .utf8) ?? ""
        }
        if let array = value.toArray(),
           let data = try? JSONSerialization.data(withJSONObject: array) {
            return String(data: data, encoding: .utf8) ?? ""
        }
        return value.toString() ?? ""
    }

    /// Evaluate a drpy `js:` snippet with `input` bound; returns the
    /// (possibly reassigned) input, plus VODS/d globals as JSON.
    func evaluateSnippet(
        _ code: String, input: String
    ) async throws -> (input: String, vodsJSON: String) {
        // 异步等蜘蛛队列，不 queue.sync 堵调用方：
        // 调用方若在主线程，蜘蛛队列被同步 req
        // 占着时主线程跟着冻（秒数停、返回无反应）。
        guard let context else { return (input, "") }
        return try await runOnQueue {
            context.setObject(input, forKeyedSubscript: "input" as NSString)
            context.evaluateScript("var VODS = []; var d = [];")
            self.lastException = nil
            context.evaluateScript(code)
            if let message = self.lastException {
                throw PluginError.jsException(self.site.name, message)
            }
            let newInput = context.objectForKeyedSubscript("input")?.toString() ?? input
            let vods = context.evaluateScript(
                "JSON.stringify((typeof VODS !== 'undefined' && VODS.length) ? VODS : d)"
            )?.toString() ?? ""
            return (newInput, vods)
        }
    }

    // MARK: Queue helpers

    private func runOnQueue<T>(_ work: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do { continuation.resume(returning: try work()) }
                catch { continuation.resume(throwing: error) }
            }
        }
    }

    @discardableResult
    func runOnQueueSync<T>(_ work: () throws -> T) rethrows -> T {
        try queue.sync(execute: work)
    }

    // MARK: JSContext + host bridges

    private func makeContext() -> JSContext {
        let ctx = JSContext()!
        ctx.exceptionHandler = { [weak self] _, exception in
            self?.lastException = exception?.toString()
        }
        HostBridge.install(into: ctx, session: self)
        ctx.evaluateScript(HostBridge.prelude + "\n" + HostBridge.preludeExtra)
        return ctx
    }

    func scheduleTimer(id: String, milliseconds: Double) {
        queue.asyncAfter(deadline: .now() + milliseconds / 1000) { [weak self] in
            self?.context?.evaluateScript(
                "if (globalThis.__timers && __timers['\(id)']) { var f = __timers['\(id)']; delete __timers['\(id)']; f(); }"
            )
        }
    }
}

// MARK: - Host bridges (CatVod JS environment)

enum HostBridge {
    static func install(into ctx: JSContext, session: SpiderSession) {
        let siteKey = session.site.key

        let reqBlock: @convention(block) (String, JSValue) -> NSDictionary = {
            url, options in
            SynchronousHTTP.request(url: url, options: options)
        }
        ctx.setObject(reqBlock, forKeyedSubscript: "req" as NSString)
        ctx.setObject(reqBlock, forKeyedSubscript: "http" as NSString)

        let pdfhBlock: @convention(block) (String, String) -> String = { html, rule in
            HTMLSelector.pdfh(html: html, rule: rule)
        }
        ctx.setObject(pdfhBlock, forKeyedSubscript: "__pdfh" as NSString)

        let pdfaBlock: @convention(block) (String, String) -> NSArray = { html, selector in
            HTMLSelector.pdfa(html: html, selector: selector) as NSArray
        }
        ctx.setObject(pdfaBlock, forKeyedSubscript: "__pdfa" as NSString)

        let pdBlock: @convention(block) (String, String, String) -> String = {
            html, rule, base in
            HTMLSelector.pd(html: html, rule: rule, baseURL: base)
        }
        ctx.setObject(pdBlock, forKeyedSubscript: "__pd" as NSString)

        let md5Block: @convention(block) (String) -> String = { text in
            Insecure.MD5.hash(data: Data(text.utf8))
                .map { String(format: "%02x", $0) }.joined()
        }
        ctx.setObject(md5Block, forKeyedSubscript: "__md5" as NSString)

        let shaBlock: @convention(block) (String) -> String = { text in
            SHA256.hash(data: Data(text.utf8))
                .map { String(format: "%02x", $0) }.joined()
        }
        ctx.setObject(shaBlock, forKeyedSubscript: "__sha256" as NSString)

        let aesBlock: @convention(block) (String, Bool, String, String, String) -> String = {
            mode, encrypt, input, key, iv in
            AESHelper.crypt(mode: mode, encrypt: encrypt, input: input, key: key, iv: iv)
        }
        ctx.setObject(aesBlock, forKeyedSubscript: "__aes" as NSString)

        let sha1Block: @convention(block) (String) -> String = { text in
            Insecure.SHA1.hash(data: Data(text.utf8))
                .map { String(format: "%02x", $0) }.joined()
        }
        ctx.setObject(sha1Block, forKeyedSubscript: "__sha1" as NSString)

        let aesBytesBlock: @convention(block) (
            String, Bool, String, String, String, String
        ) -> String = { mode, encrypt, input, key, iv, padding in
            AESHelper.cryptBytes(
                mode: mode, encrypt: encrypt, inputB64: input,
                keyB64: key, ivB64: iv, padding: padding)
        }
        ctx.setObject(aesBytesBlock,
                      forKeyedSubscript: "__aesBytes" as NSString)

        // 插件源变量（源管理里填的 Cookie/登录信息）：插件
        // 自己存过的值优先，没有时用用户填的变量兜底。
        let variables = (try? JSONDecoder().decode(
            [String: String].self,
            from: UserDefaults.standard.data(forKey: "pluginVariables")
                ?? Data())) ?? [:]
        ctx.setObject(variables as NSDictionary,
                      forKeyedSubscript: "museVariables" as NSString)
        let localGet: @convention(block) (String) -> String = { key in
            UserDefaults.standard.string(forKey: "spider.\(siteKey).\(key)")
                ?? variables[key] ?? ""
        }
        ctx.setObject(localGet, forKeyedSubscript: "__localGet" as NSString)

        let localSet: @convention(block) (String, String) -> Void = { key, value in
            UserDefaults.standard.set(value, forKey: "spider.\(siteKey).\(key)")
        }
        ctx.setObject(localSet, forKeyedSubscript: "__localSet" as NSString)

        let localDelete: @convention(block) (String) -> Void = { key in
            UserDefaults.standard.removeObject(forKey: "spider.\(siteKey).\(key)")
        }
        ctx.setObject(localDelete, forKeyedSubscript: "__localDelete" as NSString)

        let b64Encode: @convention(block) (String) -> String = { text in
            let bytes = text.unicodeScalars.map { UInt8(truncatingIfNeeded: $0.value) }
            return Data(bytes).base64EncodedString()
        }
        ctx.setObject(b64Encode, forKeyedSubscript: "__b64encode" as NSString)

        let b64Decode: @convention(block) (String) -> String = { text in
            guard let data = Data(base64Encoded: text) else { return "" }
            return String(data.map { Character(UnicodeScalar($0)) })
        }
        ctx.setObject(b64Decode, forKeyedSubscript: "__b64decode" as NSString)

        let logBlock: @convention(block) (String) -> Void = { message in
            print("[spider:\(siteKey)] \(message)")
        }
        ctx.setObject(logBlock, forKeyedSubscript: "__log" as NSString)

        let timerBlock: @convention(block) (String, Double) -> Void = {
            [weak session] id, milliseconds in
            session?.scheduleTimer(id: id, milliseconds: milliseconds)
        }
        ctx.setObject(timerBlock, forKeyedSubscript: "__hostSetTimeout" as NSString)
    }

    static let prelude = """
    var globalThis = this;
    var console = { log: function () {
      __log(Array.prototype.map.call(arguments, function (a) {
        return typeof a === 'object' ? JSON.stringify(a) : String(a);
      }).join(' '));
    }};
    console.info = console.log; console.warn = console.log; console.error = console.log;
    var log = console.log;
    var print = console.log;

    function btoa(text) { return __b64encode(String(text)); }
    function atob(text) { return __b64decode(String(text)); }

    // Promise-shaped fetch over the synchronous req bridge.
    function fetch(url, options) {
      var r = req(String(url), options || {});
      return Promise.resolve({
        ok: r.code >= 200 && r.code < 300,
        status: r.code,
        headers: { get: function (k) {
          return r.headers[String(k).toLowerCase()] || null;
        }},
        text: function () { return Promise.resolve(r.content); },
        json: function () { return Promise.resolve(JSON.parse(r.content)); }
      });
    }

    function TextEncoder() {}
    TextEncoder.prototype.encode = function (text) {
      var utf8 = unescape(encodeURIComponent(String(text)));
      var bytes = new Uint8Array(utf8.length);
      for (var i = 0; i < utf8.length; i++) bytes[i] = utf8.charCodeAt(i);
      return bytes;
    };
    function TextDecoder() {}
    TextDecoder.prototype.decode = function (bytes) {
      var binary = '';
      var view = bytes instanceof Uint8Array ? bytes : new Uint8Array(bytes);
      for (var i = 0; i < view.length; i++) {
        binary += String.fromCharCode(view[i]);
      }
      return decodeURIComponent(escape(binary));
    };

    var local = {
      get: function (k) { return __localGet(k); },
      set: function (k, v) { __localSet(k, String(v)); },
      delete: function (k) { __localDelete(k); },
      getItem: function (k) { return __localGet(k); },
      setItem: function (k, v) { __localSet(k, String(v)); },
      removeItem: function (k) { __localDelete(k); }
    };

    function md5X(text) { return __md5(String(text)); }
    function sha256X(text) { return __sha256(String(text)); }
    function base64Encode(text) {
      return btoa(unescape(encodeURIComponent(String(text))));
    }
    function base64Decode(text) {
      return decodeURIComponent(escape(atob(String(text))));
    }
    function aesX(mode, encrypt, input, key, iv) {
      return __aes(String(mode || ''), !!encrypt, String(input || ''),
                   String(key || ''), String(iv || ''));
    }
    function rsaX() { return ''; }
    function joinUrl(base, rel) {
      if (!rel) return base || '';
      if (/^https?:\\/\\//.test(rel)) return rel;
      if (rel.indexOf('//') === 0) return 'https:' + rel;
      if (!base) return rel;
      var m = String(base).match(/^(https?:\\/\\/[^\\/]+)(.*)$/);
      if (!m) return rel;
      if (rel.charAt(0) === '/') return m[1] + rel;
      var dir = (m[2] || '/').replace(/[^\\/]*$/, '');
      return m[1] + dir + rel;
    }
    function getProxy() { return ''; }
    function js2Proxy() { return ''; }

    var MY_URL = '';
    function pdfh(html, rule) { return __pdfh(String(html || ''), String(rule || '')); }
    function pdfa(html, selector) { return __pdfa(String(html || ''), String(selector || '')); }
    function pd(html, rule, base) {
      return __pd(String(html || ''), String(rule || ''), String(base || MY_URL || ''));
    }

    var __timers = {};
    var __timerSeq = 0;
    function setTimeout(fn, ms) {
      var id = 't' + (++__timerSeq);
      __timers[id] = fn;
      __hostSetTimeout(id, ms || 0);
      return id;
    }
    function clearTimeout(id) { delete __timers[id]; }

    // Minimal CryptoJS surface some spiders touch directly.
    var __cryptoStub = {
      MD5: function (t) { return { toString: function () { return __md5(String(t)); } }; },
      SHA256: function (t) { return { toString: function () { return __sha256(String(t)); } }; },
      enc: { Utf8: { parse: function (t) { return String(t); },
                     stringify: function (t) { return String(t); } } }
    };
    // Minimal cheerio surface backed by pdfh/pdfa.
    var __cheerioStub = {
      load: function (html) {
        return function (selector) {
          var els = selector ? pdfa(html, selector) : [html];
          return {
            length: els.length,
            text: function () { return els.map(function (e) { return pdfh(e, '&&Text'); }).join(''); },
            html: function () { return els.length ? pdfh(els[0], '&&Html') : ''; },
            attr: function (name) { return els.length ? pdfh(els[0], '&&' + name) : ''; },
            each: function (cb) { els.forEach(function (e, i) { cb(i, e); }); },
            eq: function (i) { return __cheerioStub.load(els[i] || '')(); },
            first: function () { return __cheerioStub.load(els[0] || '')(); }
          };
        };
      }
    };
    """

    static let preludeExtra = #"""
// CatVod/drpy host extras shared by App JSContext and gateway Node worker.
// Requires host globals: req, pdfh, pdfa, __md5, __sha1, __sha256, __aesBytes.
function __utf8Bytes(text) {
  var s = unescape(encodeURIComponent(String(text)));
  var out = [];
  for (var i = 0; i < s.length; i++) out.push(s.charCodeAt(i) & 255);
  return out;
}
function __bytesUtf8(bytes) {
  var s = '';
  for (var i = 0; i < bytes.length; i++) s += String.fromCharCode(bytes[i] & 255);
  try { return decodeURIComponent(escape(s)); } catch (e) { return s; }
}
function __bytesHex(bytes) {
  return bytes.map(function (b) { return ('0' + (b & 255).toString(16)).slice(-2); }).join('');
}
function __hexBytes(hex) {
  var s = String(hex).replace(/[^0-9a-fA-F]/g, '');
  if (s.length % 2) s = '0' + s;
  var out = [];
  for (var i = 0; i < s.length; i += 2) out.push(parseInt(s.substr(i, 2), 16));
  return out;
}
var __B64 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
function __bytesB64(bytes) {
  var out = '';
  for (var i = 0; i < bytes.length; i += 3) {
    var a = bytes[i], b = i + 1 < bytes.length ? bytes[i + 1] : 0;
    var c = i + 2 < bytes.length ? bytes[i + 2] : 0;
    out += __B64.charAt(a >> 2) + __B64.charAt(((a & 3) << 4) | (b >> 4));
    out += i + 1 < bytes.length ? __B64.charAt(((b & 15) << 2) | (c >> 6)) : '=';
    out += i + 2 < bytes.length ? __B64.charAt(c & 63) : '=';
  }
  return out;
}
function __b64Bytes(text) {
  var s = String(text).replace(/[^A-Za-z0-9+\/=]/g, '');
  var out = [];
  for (var i = 0; i < s.length; i += 4) {
    var a = __B64.indexOf(s.charAt(i)), b = __B64.indexOf(s.charAt(i + 1));
    var c = s.charAt(i + 2) === '=' ? -1 : __B64.indexOf(s.charAt(i + 2));
    var d = s.charAt(i + 3) === '=' ? -1 : __B64.indexOf(s.charAt(i + 3));
    if (a < 0 || b < 0) break;
    out.push(((a << 2) | (b >> 4)) & 255);
    if (c >= 0) out.push((((b & 15) << 4) | (c >> 2)) & 255);
    if (d >= 0) out.push((((c & 3) << 6) | d) & 255);
  }
  return out;
}
function __wordArray(bytes) {
  var words = [];
  for (var i = 0; i < bytes.length; i += 4) {
    words.push(((bytes[i] || 0) << 24) | ((bytes[i + 1] || 0) << 16) |
      ((bytes[i + 2] || 0) << 8) | (bytes[i + 3] || 0));
  }
  return {
    __bytes: bytes.slice(), words: words, sigBytes: bytes.length,
    toString: function (enc) {
      if (enc && enc.__name === 'Utf8') return __bytesUtf8(bytes);
      if (enc && enc.__name === 'Base64') return __bytesB64(bytes);
      if (enc && enc.__name === 'Latin1') {
        return bytes.map(function (b) { return String.fromCharCode(b); }).join('');
      }
      return __bytesHex(bytes);
    }
  };
}
function __toBytes(value) {
  if (value == null) return [];
  if (Array.isArray(value)) return value.map(function (b) { return b & 255; });
  if (value.__bytes) return value.__bytes.slice();
  if (value.words && typeof value.sigBytes === 'number') {
    var out = [];
    for (var i = 0; i < value.sigBytes; i++) {
      out.push((value.words[i >> 2] >>> (24 - (i % 4) * 8)) & 255);
    }
    return out;
  }
  if (typeof value === 'object' && typeof value.length === 'number') {
    var arr = [];
    for (var j = 0; j < value.length; j++) arr.push(value[j] & 255);
    return arr;
  }
  return __utf8Bytes(String(value));
}
function __encObj(name, parse, stringify) {
  return { __name: name, parse: parse, stringify: stringify };
}
var __cryptoEnc = {
  Utf8: __encObj('Utf8', function (t) { return __wordArray(__utf8Bytes(t)); },
    function (w) { return __bytesUtf8(__toBytes(w)); }),
  Hex: __encObj('Hex', function (t) { return __wordArray(__hexBytes(t)); },
    function (w) { return __bytesHex(__toBytes(w)); }),
  Base64: __encObj('Base64', function (t) { return __wordArray(__b64Bytes(t)); },
    function (w) { return __bytesB64(__toBytes(w)); }),
  Latin1: __encObj('Latin1', function (t) {
      var s = String(t), out = [];
      for (var i = 0; i < s.length; i++) out.push(s.charCodeAt(i) & 255);
      return __wordArray(out);
    }, function (w) {
      return __toBytes(w).map(function (b) { return String.fromCharCode(b); }).join('');
    })
};
function __evpKdf(passwordBytes, saltBytes, keyLen, ivLen) {
  var out = [], prev = [];
  while (out.length < keyLen + ivLen) {
    var input = prev.concat(passwordBytes).concat(saltBytes);
    prev = __hexBytes(__md5(__bytesUtf8(input)));
    // __md5 hashes UTF-8 text; binary password/salt bytes above 127 would
    // be re-encoded. Recompute via Latin1-safe path when host allows:
    out = out.concat(prev);
  }
  return { key: out.slice(0, keyLen), iv: out.slice(keyLen, keyLen + ivLen) };
}
function __aesCrypt(encrypt, dataBytes, keyBytes, ivBytes, modeName, padName) {
  var mode = String(modeName || 'CBC').toUpperCase().indexOf('ECB') >= 0 ? 'ECB' : 'CBC';
  var pad = 'pkcs7';
  var p = String(padName || '').toLowerCase();
  if (p.indexOf('nopadding') >= 0) pad = 'none';
  else if (p.indexOf('zero') >= 0) pad = 'zero';
  var outB64 = __aesBytes(mode, !!encrypt, __bytesB64(dataBytes),
    __bytesB64(keyBytes), __bytesB64(ivBytes || []), pad);
  return __b64Bytes(outB64 || '');
}
var __cryptoStub = {
  enc: __cryptoEnc,
  mode: { CBC: { name: 'CBC' }, ECB: { name: 'ECB' }, CFB: { name: 'CFB' },
          OFB: { name: 'OFB' }, CTR: { name: 'CTR' } },
  pad: { Pkcs7: { name: 'Pkcs7' }, NoPadding: { name: 'NoPadding' },
         ZeroPadding: { name: 'ZeroPadding' }, Iso10126: { name: 'Iso10126' },
         AnsiX923: { name: 'AnsiX923' }, Iso97971: { name: 'Iso97971' } },
  lib: { WordArray: { create: function (words, sigBytes) {
      if (Array.isArray(words) && typeof sigBytes === 'number') {
        return __wordArray(__toBytes({ words: words, sigBytes: sigBytes }));
      }
      return __wordArray(__toBytes(words || []));
    }, random: function (n) {
      var out = [];
      for (var i = 0; i < n; i++) out.push(Math.floor(Math.random() * 256));
      return __wordArray(out);
    } } },
  MD5: function (t) { return __wordArray(__hexBytes(__md5(String(t)))); },
  SHA1: function (t) { return __wordArray(__hexBytes(__sha1(String(t)))); },
  SHA256: function (t) { return __wordArray(__hexBytes(__sha256(String(t)))); },
  SHA512: function (t) { return __wordArray(__hexBytes(__sha256(String(t)))); },
  AES: {
    encrypt: function (message, key, cfg) {
      cfg = cfg || {};
      var data = __toBytes(message);
      var keyBytes, ivBytes, salt = null;
      if (typeof key === 'string') {
        salt = [];
        for (var i = 0; i < 8; i++) salt.push(Math.floor(Math.random() * 256));
        var derived = __evpKdf(__utf8Bytes(key), salt, 32, 16);
        keyBytes = derived.key; ivBytes = derived.iv;
      } else {
        keyBytes = __toBytes(key);
        ivBytes = cfg.iv ? __toBytes(cfg.iv) : [];
      }
      var cipher = __aesCrypt(true, data, keyBytes, ivBytes,
        cfg.mode && cfg.mode.name, cfg.padding && cfg.padding.name);
      var full = salt ? __utf8Bytes('Salted__').concat(salt).concat(cipher) : cipher;
      var result = __wordArray(full);
      var plainToString = result.toString;
      result.toString = function (enc) {
        return enc ? plainToString(enc) : __bytesB64(full);
      };
      result.ciphertext = __wordArray(cipher);
      result.salt = salt ? __wordArray(salt) : undefined;
      result.key = __wordArray(keyBytes);
      result.iv = __wordArray(ivBytes);
      return result;
    },
    decrypt: function (cipherParams, key, cfg) {
      cfg = cfg || {};
      var cipher;
      if (typeof cipherParams === 'string') cipher = __b64Bytes(cipherParams);
      else if (cipherParams && cipherParams.ciphertext) cipher = __toBytes(cipherParams.ciphertext);
      else cipher = __toBytes(cipherParams);
      var keyBytes, ivBytes;
      if (typeof key === 'string') {
        var salt = [];
        if (cipher.length > 16 &&
            __bytesUtf8(cipher.slice(0, 8)) === 'Salted__') {
          salt = cipher.slice(8, 16);
          cipher = cipher.slice(16);
        } else if (cipherParams && cipherParams.salt) {
          salt = __toBytes(cipherParams.salt);
        }
        var derived = __evpKdf(__utf8Bytes(key), salt, 32, 16);
        keyBytes = derived.key; ivBytes = cfg.iv ? __toBytes(cfg.iv) : derived.iv;
      } else {
        keyBytes = __toBytes(key);
        ivBytes = cfg.iv ? __toBytes(cfg.iv) : [];
      }
      return __wordArray(__aesCrypt(false, cipher, keyBytes, ivBytes,
        cfg.mode && cfg.mode.name, cfg.padding && cfg.padding.name));
    }
  }
};
__cryptoStub.DES = __cryptoStub.AES;
__cryptoStub.TripleDES = __cryptoStub.AES;
var CryptoJS = __cryptoStub;

function __importStub(name) {
  var cache = {};
  var fn = function () { return __importStub(name); };
  if (typeof Proxy === 'undefined') return fn;
  return new Proxy(fn, {
    get: function (target, prop) {
      if (prop === 'then') return undefined;
      if (prop === Symbol.toPrimitive) return function () { return ''; };
      if (prop === 'toString') return function () { return ''; };
      if (!(prop in cache)) cache[prop] = __importStub(name);
      return cache[prop];
    },
    set: function (target, prop, value) { cache[prop] = value; return true; },
    apply: function () { return __importStub(name); }
  });
}
var __templateStub = __importStub('template');
var __gbkStub = {
  encode: function (t) { return String(t); },
  decode: function (t) { return String(t); },
  gbkTool: null
};
__gbkStub.gbkTool = __gbkStub;

function __jsonPath(data, path) {
  var current = [data];
  var rest = String(path || '$');
  if (rest.charAt(0) === '$') rest = rest.slice(1);
  while (rest.length) {
    var recursive = false;
    if (rest.indexOf('..') === 0) { recursive = true; rest = rest.slice(2); }
    else if (rest.charAt(0) === '.') rest = rest.slice(1);
    if (!rest.length) break;
    var token = null, filter = null;
    if (rest.charAt(0) === '[') {
      var end = rest.indexOf(']');
      if (end < 0) break;
      var inside = rest.slice(1, end).trim();
      rest = rest.slice(end + 1);
      if (inside === '*') token = '*';
      else if (inside.indexOf('?(') === 0) filter = inside.slice(2, -1);
      else if (/^-?\d+$/.test(inside)) token = parseInt(inside, 10);
      else token = inside.replace(/^['"]|['"]$/g, '');
    } else if (rest.charAt(0) === '*') {
      token = '*'; rest = rest.slice(1);
    } else {
      var m = rest.match(/^[^.\[]+/);
      token = m ? m[0] : '';
      rest = rest.slice(token.length);
    }
    var next = [];
    function collect(value, depth) {
      if (filter != null) {
        var items = Array.isArray(value) ? value : [value];
        items.forEach(function (item) { if (__jpFilter(item, filter)) next.push(item); });
        return;
      }
      if (token === '*') {
        if (Array.isArray(value)) value.forEach(function (v) { next.push(v); });
        else if (value && typeof value === 'object') {
          Object.keys(value).forEach(function (k) { next.push(value[k]); });
        }
      } else if (typeof token === 'number') {
        if (Array.isArray(value)) {
          var idx = token < 0 ? value.length + token : token;
          if (idx >= 0 && idx < value.length) next.push(value[idx]);
        }
      } else if (value && typeof value === 'object' && token in value) {
        next.push(value[token]);
      }
      if (recursive && value && typeof value === 'object' && depth < 30) {
        var children = Array.isArray(value) ? value :
          Object.keys(value).map(function (k) { return value[k]; });
        children.forEach(function (child) { collect(child, depth + 1); });
      }
    }
    current.forEach(function (value) { collect(value, 0); });
    current = next;
  }
  return current;
}
function __jpFilter(item, expr) {
  var m = String(expr).match(/@\.([\w$]+)\s*(==|!=|>=|<=|>|<|=~)\s*(.+)$/);
  if (!m || !item || typeof item !== 'object') return false;
  var left = item[m[1]];
  var rightRaw = m[3].trim().replace(/^['"]|['"]$/g, '');
  var right = /^-?\d+(\.\d+)?$/.test(rightRaw) ? Number(rightRaw) : rightRaw;
  switch (m[2]) {
    case '==': return left == right;
    case '!=': return left != right;
    case '>': return left > right;
    case '<': return left < right;
    case '>=': return left >= right;
    case '<=': return left <= right;
    case '=~': return new RegExp(rightRaw).test(String(left));
  }
  return false;
}
function __jp(a, b) {
  var data = a, path = b;
  if (typeof a === 'string' && a.charAt(0) === '$') { path = a; data = b; }
  if (typeof data === 'string') { try { data = JSON.parse(data); } catch (e) {} }
  return __jsonPath(data, path);
}
function __jinjaValue(expr, vars) {
  expr = String(expr).trim();
  if (/^['"]/.test(expr)) return expr.replace(/^['"]|['"]$/g, '');
  if (/^-?\d+(\.\d+)?$/.test(expr)) return Number(expr);
  var parts = expr.split('.');
  var value = vars ? vars[parts[0]] : undefined;
  for (var i = 1; i < parts.length && value != null; i++) value = value[parts[i]];
  return value;
}
function __jinja2(template, vars) {
  var text = String(template || '');
  text = text.replace(/\{%\s*for\s+(\w+)\s+in\s+([\w.]+)\s*%\}([\s\S]*?)\{%\s*endfor\s*%\}/g,
    function (all, name, listExpr, inner) {
      var list = __jinjaValue(listExpr, vars) || [];
      if (!Array.isArray(list)) return '';
      return list.map(function (item) {
        var scope = {};
        Object.keys(vars || {}).forEach(function (k) { scope[k] = vars[k]; });
        scope[name] = item;
        return __jinja2(inner, scope);
      }).join('');
    });
  text = text.replace(/\{%\s*if\s+([^%]+?)\s*%\}([\s\S]*?)(?:\{%\s*else\s*%\}([\s\S]*?))?\{%\s*endif\s*%\}/g,
    function (all, cond, yes, no) {
      var neg = false;
      cond = cond.trim();
      if (cond.indexOf('not ') === 0) { neg = true; cond = cond.slice(4); }
      var value = __jinjaValue(cond, vars);
      var ok = !!value;
      if (neg) ok = !ok;
      return ok ? __jinja2(yes, vars) : __jinja2(no || '', vars);
    });
  return text.replace(/\{\{\s*([^}]+?)\s*\}\}/g, function (all, expr) {
    var value = __jinjaValue(expr.split('|')[0], vars);
    return value == null ? '' : String(value);
  });
}
function __cheerioCollection(html, elements) {
  var els = elements || [];
  var coll = {
    length: els.length,
    text: function () {
      return els.map(function (e) { return pdfh(e, '&&Text'); }).join('');
    },
    html: function () { return els.length ? pdfh(els[0], '&&Html') : ''; },
    attr: function (name) { return els.length ? pdfh(els[0], '&&' + name) : ''; },
    each: function (cb) { els.forEach(function (e, i) { cb(i, e); }); return coll; },
    map: function (cb) {
      return __cheerioCollection(html, els.map(function (e, i) { return cb(i, e); }));
    },
    eq: function (i) {
      var idx = i < 0 ? els.length + i : i;
      return __cheerioCollection(html, els[idx] ? [els[idx]] : []);
    },
    first: function () { return coll.eq(0); },
    last: function () { return coll.eq(-1); },
    find: function (selector) {
      var found = [];
      els.forEach(function (e) { found = found.concat(pdfa(e, selector)); });
      return __cheerioCollection(html, found);
    },
    children: function (selector) { return coll.find(selector || '*'); },
    get: function (i) { return i == null ? els.slice() : els[i < 0 ? els.length + i : i]; },
    toArray: function () { return els.slice(); },
    val: function () { return coll.attr('value'); }
  };
  els.forEach(function (e, i) { coll[i] = e; });
  return coll;
}
var __cheerioStub = {
  load: function (html) {
    var source = String(html || '');
    var dollar = function (selector) {
      if (!selector) return __cheerioCollection(source, [source]);
      if (typeof selector === 'string' && selector.trim().charAt(0) === '<') {
        return __cheerioCollection(source, [selector]);
      }
      return __cheerioCollection(source, pdfa(source, String(selector)));
    };
    dollar.html = function () { return source; };
    dollar.text = function () { return pdfh(source, '&&Text'); };
    dollar.root = function () { return __cheerioCollection(source, [source]); };
    dollar.load = __cheerioStub.load;
    dollar.jp = __jp;
    dollar.jinja2 = __jinja2;
    return dollar;
  },
  jp: __jp,
  jinja2: __jinja2
};

function request(url, options) {
  var r = req(String(url), options || {});
  return r && r.content != null ? String(r.content) : '';
}
function post(url, data, options) {
  var opts = options || {};
  opts.method = 'POST';
  if (data !== undefined) opts.data = data;
  var r = req(String(url), opts);
  return r && r.content != null ? String(r.content) : '';
}
function getProxyUrl() { return ''; }
var __intervals = {};
function setInterval(fn, ms) {
  var id = 'i' + Math.random().toString(36).slice(2);
  var tick = function () {
    if (!__intervals[id]) return;
    try { fn(); } catch (e) {}
    __intervals[id] = setTimeout(tick, ms || 0);
  };
  __intervals[id] = setTimeout(tick, ms || 0);
  return id;
}
function clearInterval(id) {
  if (__intervals[id]) clearTimeout(__intervals[id]);
  delete __intervals[id];
}
if (typeof Buffer === 'undefined') {
  var Buffer = {
    from: function (input, encoding) {
      var bytes;
      if (typeof input === 'string') {
        bytes = encoding === 'base64' ? __b64Bytes(input) :
          encoding === 'hex' ? __hexBytes(input) : __utf8Bytes(input);
      } else bytes = __toBytes(input);
      var view = new Uint8Array(bytes);
      view.toString = function (enc) {
        if (enc === 'base64') return __bytesB64(bytes);
        if (enc === 'hex') return __bytesHex(bytes);
        return __bytesUtf8(bytes);
      };
      return view;
    },
    alloc: function (n) { return new Uint8Array(n || 0); },
    concat: function (list) {
      var all = [];
      (list || []).forEach(function (item) { all = all.concat(__toBytes(item)); });
      return Buffer.from(all);
    },
    isBuffer: function (value) { return value instanceof Uint8Array; }
  };
}
if (typeof process === 'undefined') {
  var process = { env: {}, platform: 'ios', version: '' };
}
if (typeof navigator === 'undefined') {
  var navigator = { userAgent: 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X)' };
}
var window = globalThis;
var self = globalThis;
if (typeof URLSearchParams === 'undefined') {
  var URLSearchParams = function (init) {
    this._pairs = [];
    if (typeof init === 'string') {
      var selfParams = this;
      init.replace(/^\?/, '').split('&').forEach(function (part) {
        if (!part) return;
        var kv = part.split('=');
        selfParams._pairs.push([decodeURIComponent(kv[0] || ''),
          decodeURIComponent((kv[1] || '').replace(/\+/g, ' '))]);
      });
    } else if (init && typeof init === 'object') {
      var selfObj = this;
      Object.keys(init).forEach(function (k) { selfObj._pairs.push([k, String(init[k])]); });
    }
  };
  URLSearchParams.prototype.get = function (name) {
    for (var i = 0; i < this._pairs.length; i++) {
      if (this._pairs[i][0] === name) return this._pairs[i][1];
    }
    return null;
  };
  URLSearchParams.prototype.set = function (name, value) {
    this.delete(name); this._pairs.push([name, String(value)]);
  };
  URLSearchParams.prototype.append = function (name, value) {
    this._pairs.push([name, String(value)]);
  };
  URLSearchParams.prototype.delete = function (name) {
    this._pairs = this._pairs.filter(function (p) { return p[0] !== name; });
  };
  URLSearchParams.prototype.has = function (name) { return this.get(name) != null; };
  URLSearchParams.prototype.toString = function () {
    return this._pairs.map(function (p) {
      return encodeURIComponent(p[0]) + '=' + encodeURIComponent(p[1]);
    }).join('&');
  };
  URLSearchParams.prototype.forEach = function (cb) {
    this._pairs.forEach(function (p) { cb(p[1], p[0]); });
  };
}
if (typeof URL === 'undefined') {
  var URL = function (url, base) {
    var href = String(url || '');
    if (base && !/^[a-z][a-z0-9+.-]*:/i.test(href)) {
      href = joinUrl(String(base), href);
    }
    var m = href.match(/^([a-z][a-z0-9+.-]*:)\/\/([^/?#]*)([^?#]*)(\?[^#]*)?(#.*)?$/i);
    this.href = href;
    this.protocol = m ? m[1] : '';
    this.host = m ? m[2] : '';
    this.hostname = this.host.split(':')[0];
    this.port = this.host.indexOf(':') >= 0 ? this.host.split(':')[1] : '';
    this.pathname = m ? (m[3] || '/') : href;
    this.search = m ? (m[4] || '') : '';
    this.hash = m ? (m[5] || '') : '';
    this.origin = this.protocol && this.host ? this.protocol + '//' + this.host : '';
    this.searchParams = new URLSearchParams(this.search);
  };
  URL.prototype.toString = function () { return this.href; };
}

"""#
}

// MARK: - Synchronous HTTP for req()

enum SynchronousHTTP {
    static func request(url: String, options: JSValue) -> NSDictionary {
        guard let target = APIClient.normalizedURL(url) else {
            return ["content": "", "code": 0, "headers": [:]]
        }
        var request = URLRequest(url: target)
        // 默认 12 秒：同步 req 堵串行队列，
        // 死线不能占道太久；插件显式 timeout 照旧。
        request.timeoutInterval = 12
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15",
            forHTTPHeaderField: "User-Agent"
        )

        var bufferMode = 0
        if options.isObject, let dict = options.toDictionary() {
            if let method = dict["method"] as? String {
                request.httpMethod = method.uppercased()
            }
            if let headers = dict["headers"] as? [String: Any] {
                for (key, value) in headers {
                    request.setValue(String(describing: value), forHTTPHeaderField: key)
                }
            }
            if let timeout = (dict["timeout"] as? NSNumber)?.doubleValue, timeout > 0 {
                request.timeoutInterval = timeout > 1000 ? timeout / 1000 : timeout
            }
            if let buffer = (dict["buffer"] as? NSNumber)?.intValue {
                bufferMode = buffer
            }
            let body = dict["data"] ?? dict["body"]
            if let bodyString = body as? String {
                request.httpBody = Data(bodyString.utf8)
                if request.httpMethod == nil || request.httpMethod == "GET" {
                    request.httpMethod = "POST"
                }
            } else if let bodyDict = body as? [String: Any] {
                let contentType = request.value(forHTTPHeaderField: "Content-Type") ?? ""
                if contentType.contains("json") {
                    request.httpBody = try? JSONSerialization.data(withJSONObject: bodyDict)
                } else {
                    let form = bodyDict.map { key, value in
                        "\(key)=\(String(describing: value).addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")"
                    }.joined(separator: "&")
                    request.httpBody = Data(form.utf8)
                    if contentType.isEmpty {
                        request.setValue(
                            "application/x-www-form-urlencoded",
                            forHTTPHeaderField: "Content-Type"
                        )
                    }
                }
                if request.httpMethod == nil || request.httpMethod == "GET" {
                    request.httpMethod = "POST"
                }
            }
        }

        let semaphore = DispatchSemaphore(value: 0)
        var result: NSDictionary = ["content": "", "code": 0, "headers": [:]]
        let task = SharedHTTP.session.dataTask(with: request) { data, response, _ in
            var headers: [String: String] = [:]
            var code = 0
            if let http = response as? HTTPURLResponse {
                code = http.statusCode
                for (key, value) in http.allHeaderFields {
                    headers[String(describing: key).lowercased()] =
                        String(describing: value)
                }
            }
            let content: String
            if let data {
                content = bufferMode > 0
                    ? data.base64EncodedString()
                    : (String(data: data, encoding: .utf8)
                        ?? String(data: data, encoding: .gb18030) ?? "")
            } else {
                content = ""
            }
            result = ["content": content, "code": code, "headers": headers]
            semaphore.signal()
        }
        task.resume()
        if semaphore.wait(timeout: .now() + request.timeoutInterval + 5) == .timedOut {
            task.cancel()
        }
        return result
    }
}

// MARK: - AES (aesX bridge)

enum AESHelper {
    /// CatVod aesX(mode, encrypt, input, key, iv): mode like
    /// "AES/CBC/PKCS5Padding" or "AES/ECB/PKCS7Padding". Encrypt takes
    /// plaintext and returns base64; decrypt takes base64, returns text.
    static func crypt(
        mode: String, encrypt: Bool, input: String, key: String, iv: String
    ) -> String {
        let useECB = mode.uppercased().contains("ECB")
        let keyData = Data(key.utf8)
        guard [16, 24, 32].contains(keyData.count) else { return "" }
        let inputData = encrypt
            ? Data(input.utf8)
            : (Data(base64Encoded: input) ?? Data())
        guard !inputData.isEmpty else { return "" }

        let ivBytes = [UInt8](iv.utf8)
        var outLength = 0
        var outBytes = [UInt8](repeating: 0, count: inputData.count + kCCBlockSizeAES128)
        let status = CCCrypt(
            CCOperation(encrypt ? kCCEncrypt : kCCDecrypt),
            CCAlgorithm(kCCAlgorithmAES),
            CCOptions(kCCOptionPKCS7Padding | (useECB ? kCCOptionECBMode : 0)),
            [UInt8](keyData), keyData.count,
            useECB ? nil : ivBytes,
            [UInt8](inputData), inputData.count,
            &outBytes, outBytes.count,
            &outLength
        )
        guard status == kCCSuccess else { return "" }
        let out = Data(outBytes.prefix(outLength))
        return encrypt
            ? out.base64EncodedString()
            : (String(data: out, encoding: .utf8) ?? "")
    }

    /// 二进制版 AES（CryptoJS stub 用）：输入/密钥/IV 都是 base64，
    /// 支持 PKCS7 / ZeroPadding / NoPadding，密钥与 IV 自动补齐截断。
    static func cryptBytes(
        mode: String, encrypt: Bool, inputB64: String,
        keyB64: String, ivB64: String, padding: String
    ) -> String {
        let useECB = mode.uppercased().contains("ECB")
        var keyBytes = [UInt8](Data(base64Encoded: keyB64) ?? Data())
        let keyTarget = keyBytes.count <= 16 ? 16
            : keyBytes.count <= 24 ? 24 : 32
        if keyBytes.count < keyTarget {
            keyBytes += [UInt8](repeating: 0, count: keyTarget - keyBytes.count)
        } else if keyBytes.count > keyTarget {
            keyBytes = Array(keyBytes.prefix(keyTarget))
        }
        var ivBytes = [UInt8](Data(base64Encoded: ivB64) ?? Data())
        if ivBytes.count < kCCBlockSizeAES128 {
            ivBytes += [UInt8](
                repeating: 0, count: kCCBlockSizeAES128 - ivBytes.count)
        } else if ivBytes.count > kCCBlockSizeAES128 {
            ivBytes = Array(ivBytes.prefix(kCCBlockSizeAES128))
        }
        var inputData = Data(base64Encoded: inputB64) ?? Data()
        if padding != "pkcs7", encrypt,
           inputData.count % kCCBlockSizeAES128 != 0 {
            inputData.append(Data(repeating: 0,
                count: kCCBlockSizeAES128
                    - inputData.count % kCCBlockSizeAES128))
        }
        guard !inputData.isEmpty else { return "" }
        var outLength = 0
        var outBytes = [UInt8](
            repeating: 0, count: inputData.count + kCCBlockSizeAES128)
        let options = CCOptions(
            (padding == "pkcs7" ? kCCOptionPKCS7Padding : 0)
            | (useECB ? kCCOptionECBMode : 0))
        let status = CCCrypt(
            CCOperation(encrypt ? kCCEncrypt : kCCDecrypt),
            CCAlgorithm(kCCAlgorithmAES),
            options,
            keyBytes, keyBytes.count,
            useECB ? nil : ivBytes,
            [UInt8](inputData), inputData.count,
            &outBytes, outBytes.count,
            &outLength
        )
        guard status == kCCSuccess else { return "" }
        var out = Data(outBytes.prefix(outLength))
        if padding == "zero", !encrypt {
            while out.last == 0 { out.removeLast() }
        }
        return out.base64EncodedString()
    }
}

// MARK: - ES module shim

enum ModuleTransform {
    struct NamedImport {
        var imported: String
        var local: String
    }

    struct ImportDecl {
        var spec: String
        var defaultName: String?
        var namespace: String?
        var named: [NamedImport] = []
        var kind: String = "import"
        var local: String?
    }

    /// ES module -> async IIFE conversion. Compressed drpy engines put
    /// many imports and the whole engine on one line; only the import
    /// statements themselves are removed, same-line code is preserved.
    /// Each module gets its own exports scope so cheerio/template/gbk/
    /// drpy top-level variables cannot overwrite each other. A dependency
    /// that cannot be fetched becomes a stub instead of failing the site.
    static func transform(
        _ script: String, baseURL: String, depth: Int,
        visited: Set<String> = []
    ) async throws -> String {
        if visited.contains(baseURL) { return "" }
        var visited = visited
        visited.insert(baseURL)

        let parsed = parseLeadingImports(script)
        var imports = parsed.imports
        let exported = transformExports(parsed.body, imports: &imports)

        var deps: [String] = []
        var bindings: [String] = []
        for (index, imp) in imports.enumerated() {
            let isAsset = imp.spec.hasPrefix("assets://")
            let resolved = isAsset ? imp.spec : resolve(imp.spec, against: baseURL)
            if isAsset || depth >= 6 {
                deps.append(stubModuleCode(key: resolved, spec: imp.spec))
            } else if !visited.contains(resolved) {
                do {
                    let imported = try await PluginEngine.fetchScript(resolved)
                    deps.append(try await transform(
                        imported, baseURL: resolved,
                        depth: depth + 1, visited: visited))
                } catch {
                    deps.append(stubModuleCode(key: resolved, spec: imp.spec))
                }
            }
            let dep = "__dep\(index)"
            bindings.append(
                "const \(dep) = await globalThis.__muse_modules[\(jsString(resolved))];")
            switch imp.kind {
            case "reexportStar":
                bindings.append(
                    "if (\(dep)) Object.keys(\(dep)).forEach(function (k) {"
                    + " if (k !== \"default\") exports[k] = \(dep)[k]; });")
            case "reexportNamespace":
                if let local = imp.local {
                    bindings.append("exports[\(jsString(local))] = \(dep);")
                }
            case "reexportNamed":
                for item in imp.named {
                    bindings.append(
                        "exports[\(jsString(item.local))] = \(dep) ? \(dep)[\(jsString(item.imported))] : undefined;")
                }
            default:
                if let name = imp.defaultName {
                    bindings.append(
                        "const \(name) = (\(dep) && \(dep).default !== undefined)"
                        + " ? \(dep).default : \(dep);")
                }
                if let namespace = imp.namespace {
                    bindings.append("const \(namespace) = \(dep) || {};")
                }
                for item in imp.named {
                    bindings.append(
                        "const \(item.local) = \(dep) ? \(dep)[\(jsString(item.imported))] : undefined;")
                }
            }
        }

        // 分段拼再 joined：整串 + 拼接会让 type-check 超时
        // （Release #26 PluginEngine.swift:1610）。
        let key: String = jsString(baseURL)
        var parts: [String] = []
        parts.append(deps.joined(separator: "\n"))
        parts.append("globalThis.__muse_modules = globalThis.__muse_modules || {};")
        parts.append("if (!globalThis.__muse_modules[\(key)]) {")
        parts.append("globalThis.__muse_modules[\(key)] = (async function () {")
        parts.append("var exports = {}; var module = { exports: exports };")
        parts.append(bindings.joined(separator: "\n"))
        parts.append(exported.body)
        parts.append(exported.assignments.joined(separator: "\n"))
        parts.append("return exports;\n})();\n}")
        return parts.joined(separator: "\n") + "\n"
    }

    // MARK: Parsing

    private static func parseLeadingImports(
        _ script: String
    ) -> (imports: [ImportDecl], body: String) {
        var imports: [ImportDecl] = []
        var rest = script
        if rest.hasPrefix("\u{FEFF}") { rest.removeFirst() }
        while true {
            while let first = rest.first,
                  first.isWhitespace || first == ";" {
                rest.removeFirst()
            }
            if rest.hasPrefix("//") {
                if let newline = rest.firstIndex(of: "\n") {
                    rest = String(rest[rest.index(after: newline)...])
                } else {
                    rest = ""
                }
                continue
            }
            if rest.hasPrefix("/*") {
                if let end = rest.range(of: "*/") {
                    rest = String(rest[end.upperBound...])
                } else {
                    rest = ""
                }
                continue
            }
            if let match = firstMatch(
                #"^(['"])use strict\1\s*;?"#, in: rest),
               let range = Range(match.range, in: rest) {
                rest = String(rest[range.upperBound...])
                continue
            }
            guard let match = firstMatch(
                #"^import\s*(?:([^'";]+?)\s+from\s*)?(['"])([^'"]+)\2\s*;?"#,
                in: rest),
                  let spec = group(match, 3, in: rest) else {
                break
            }
            let clause = group(match, 1, in: rest) ?? ""
            var decl = parseImportClause(clause)
            decl.spec = spec
            imports.append(decl)
            guard let range = Range(match.range, in: rest) else { break }
            rest = String(rest[range.upperBound...])
        }
        return (imports, rest)
    }

    private static func parseImportClause(_ clause: String) -> ImportDecl {
        var decl = ImportDecl(spec: "")
        var rest = clause.trimmingCharacters(in: .whitespacesAndNewlines)
        if rest.isEmpty { return decl }
        if rest.hasPrefix("{") {
            decl.named = parseNamedList(
                rest.dropFirst().dropLastWhile { $0 == "}" || $0.isWhitespace })
            return decl
        }
        if rest.hasPrefix("*") {
            if let match = firstMatch(#"^\*\s+as\s+([^\s,;]+)$"#, in: rest) {
                decl.namespace = group(match, 1, in: rest)
            }
            return decl
        }
        if let comma = rest.firstIndex(of: ",") {
            let first = String(rest[..<comma])
                .trimmingCharacters(in: .whitespaces)
            if !first.isEmpty { decl.defaultName = first }
            rest = String(rest[rest.index(after: comma)...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if rest.hasPrefix("{") {
                decl.named = parseNamedList(
                    rest.dropFirst().dropLastWhile { $0 == "}" || $0.isWhitespace })
            } else if rest.hasPrefix("*"),
                      let match = firstMatch(
                        #"^\*\s+as\s+([^\s,;]+)$"#, in: rest) {
                decl.namespace = group(match, 1, in: rest)
            }
        } else {
            decl.defaultName = rest
        }
        return decl
    }

    private static func parseNamedList<S: StringProtocol>(
        _ text: S
    ) -> [NamedImport] {
        String(text).split(separator: ",").compactMap { part in
            let item = part.trimmingCharacters(in: .whitespacesAndNewlines)
            if item.isEmpty { return nil }
            if let match = firstMatch(
                #"^([^\s]+)\s+as\s+([^\s]+)$"#, in: item),
               let imported = group(match, 1, in: item),
               let local = group(match, 2, in: item) {
                return NamedImport(imported: imported, local: local)
            }
            return NamedImport(imported: item, local: item)
        }
    }

    private static func transformExports(
        _ originalBody: String, imports: inout [ImportDecl]
    ) -> (body: String, assignments: [String]) {
        var body = originalBody
        var assignments: [String] = []

        body = replaceMatches(
            #"(^|[;\n])\s*export\s+\*\s+as\s+([^\s;]+)\s+from\s+(['"])([^'"]+)\3\s*;?"#,
            in: body
        ) { match, text in
            if let name = group(match, 2, in: text),
               let spec = group(match, 4, in: text) {
                imports.append(ImportDecl(
                    spec: spec, kind: "reexportNamespace", local: name))
            }
            return group(match, 1, in: text) ?? ""
        }
        body = replaceMatches(
            #"(^|[;\n])\s*export\s+\*\s+from\s+(['"])([^'"]+)\2\s*;?"#,
            in: body
        ) { match, text in
            if let spec = group(match, 3, in: text) {
                imports.append(ImportDecl(spec: spec, kind: "reexportStar"))
            }
            return group(match, 1, in: text) ?? ""
        }
        body = replaceMatches(
            #"(^|[;\n])\s*export\s*\{([^}]*)\}\s+from\s+(['"])([^'"]+)\3\s*;?"#,
            in: body
        ) { match, text in
            if let list = group(match, 2, in: text),
               let spec = group(match, 4, in: text) {
                imports.append(ImportDecl(
                    spec: spec, named: parseNamedList(list),
                    kind: "reexportNamed"))
            }
            return group(match, 1, in: text) ?? ""
        }
        body = replaceMatches(
            #"(^|[;\n])\s*export\s*\{([^}]*)\}\s*;?"#, in: body
        ) { match, text in
            if let list = group(match, 2, in: text) {
                for item in parseNamedList(list) {
                    if item.local == "default" {
                        assignments.append(
                            "try { exports.default = \(item.imported); } catch (e) {}")
                    } else {
                        assignments.append(
                            "try { exports[\(jsString(item.local))] = \(item.imported); } catch (e) {}")
                    }
                }
            }
            return group(match, 1, in: text) ?? ""
        }
        body = replaceMatches(
            #"(^|[;\n])\s*export\s+(async\s+function|function|class|const|let|var)\s+([^\s({=;]+)"#,
            in: body
        ) { match, text in
            let prefix = group(match, 1, in: text) ?? ""
            let kind = group(match, 2, in: text) ?? ""
            let name = group(match, 3, in: text) ?? ""
            if !name.isEmpty {
                assignments.append(
                    "try { exports[\(jsString(name))] = \(name); } catch (e) {}")
            }
            return "\(prefix)\(kind) \(name)"
        }
        body = body.replacingOccurrences(
            of: #"\bexport\s+default\s+"#,
            with: "exports.default = ",
            options: .regularExpression)
        assignments.append(
            "try { if (typeof rule !== 'undefined') exports.__rule = rule; } catch (e) {}")
        assignments.append("exports.__functions = {};")
        assignments.append(
            "['init','home','homeVod','category','detail','search','play','__jsEvalReturn']"
            + ".forEach(function (n) { try { var f = eval(n);"
            + " if (typeof f === 'function') exports.__functions[n] = f; } catch (e) {} });")
        assignments.append(
            "try { if (module.exports && module.exports !== exports) {"
            + " if (typeof module.exports === 'object') Object.assign(exports, module.exports);"
            + " else if (exports.default === undefined) exports.default = module.exports; } } catch (e) {}")
        assignments.append(
            "try { if (exports.default === undefined && globalThis.__spider_default)"
            + " exports.default = globalThis.__spider_default; } catch (e) {}")
        return (body, assignments)
    }

    // MARK: Stubs / resolution / regex helpers

    private static func stubModuleCode(key: String, spec: String) -> String {
        let lower = spec.lowercased()
        let value: String
        if lower.contains("cheerio") || lower.contains("cat.js")
            || lower.contains("catvod") {
            value = "{ default: __cheerioStub, load: __cheerioStub.load,"
                + " jp: __cheerioStub.jp, jinja2: __cheerioStub.jinja2 }"
        } else if lower.contains("crypto") {
            value = "{ default: __cryptoStub }"
        } else if lower.contains("gbk") {
            value = "{ default: __gbkStub, gbkTool: __gbkStub,"
                + " encode: __gbkStub.encode, decode: __gbkStub.decode }"
        } else if lower.contains("template") || lower.contains("模板") {
            value = "__templateStub"
        } else {
            value = "__importStub(\(jsString(spec)))"
        }
        return "globalThis.__muse_modules = globalThis.__muse_modules || {};\n"
            + "if (!globalThis.__muse_modules[\(jsString(key))]) {"
            + " globalThis.__muse_modules[\(jsString(key))]"
            + " = Promise.resolve(\(value)); }\n"
    }

    private static func resolve(_ specifier: String, against base: String) -> String {
        if specifier.lowercased().hasPrefix("http://")
            || specifier.lowercased().hasPrefix("https://") {
            return APIClient.percentEncodedURLString(specifier)
        }
        guard let baseURL = APIClient.normalizedURL(base),
              let resolved = URL(
                string: APIClient.percentEncodedURLString(specifier),
                relativeTo: baseURL) else {
            return specifier
        }
        return resolved.absoluteString
    }

    static func jsString(_ value: String) -> String {
        if let data = try? JSONSerialization.data(withJSONObject: [value]),
           let text = String(data: data, encoding: .utf8),
           text.count >= 2 {
            return String(text.dropFirst().dropLast())
        }
        return "\"\""
    }

    private static func firstMatch(
        _ pattern: String, in text: String
    ) -> NSTextCheckingResult? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return nil
        }
        return regex.firstMatch(
            in: text, range: NSRange(text.startIndex..., in: text))
    }

    private static func group(
        _ match: NSTextCheckingResult, _ index: Int, in text: String
    ) -> String? {
        guard index < match.numberOfRanges,
              let range = Range(match.range(at: index), in: text) else {
            return nil
        }
        return String(text[range])
    }

    private static func replaceMatches(
        _ pattern: String, in text: String,
        handler: (NSTextCheckingResult, String) -> String
    ) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return text
        }
        let matches = regex.matches(
            in: text, range: NSRange(text.startIndex..., in: text))
        var result = text
        for match in matches.reversed() {
            guard let range = Range(match.range, in: result) else { continue }
            // Handler reads groups from the original text; ranges are
            // valid in `result` because we replace back-to-front.
            let replacement = handler(match, text)
            result.replaceSubrange(range, with: replacement)
        }
        return result
    }
}

private extension StringProtocol {
    func dropLastWhile(_ predicate: (Character) -> Bool) -> SubSequence {
        var end = endIndex
        while end > startIndex {
            let previous = index(before: end)
            if !predicate(self[previous]) { break }
            end = previous
        }
        return self[..<end]
    }
}


// MARK: - Built-in sample spider (pipeline smoke test)

enum SampleSpider {
    static let source = """
    // Muse One 内置示例 JS 插件：不访问任何影视站，只返回 Apple 官方示例流，
    // 用来验证插件管线（init/home/category/detail/search/play）是否通畅。
    var SAMPLE = 'https://devstreaming-cdn.apple.com/videos/streaming/examples/img_bipbop_adv_example_fmp4/master.m3u8';
    function item(id, name) {
      return { vod_id: id, vod_name: name, vod_pic: '',
               vod_remarks: '示例', vod_year: '2026' };
    }
    async function init(ext) { log('sample spider init: ' + ext); }
    async function home(filter) {
      return JSON.stringify({
        class: [{ type_id: 'demo', type_name: '示例分类' }],
        list: [item('demo-1', '示例影片一'), item('demo-2', '示例影片二')]
      });
    }
    async function homeVod() { return home(true); }
    async function category(tid, pg, filter, extend) {
      return JSON.stringify({
        page: pg, pagecount: 1, limit: 20, total: 2,
        list: [item('demo-1', '示例影片一'), item('demo-2', '示例影片二')]
      });
    }
    async function detail(id) {
      return JSON.stringify({ list: [{
        vod_id: id, vod_name: '示例影片', vod_pic: '',
        vod_content: '这是 Muse One 内置示例插件返回的详情，播放的是 Apple 官方 HLS 示例流。',
        vod_play_from: '示例线路',
        vod_play_url: '第1集$' + id + '-ep1#第2集$' + id + '-ep2'
      }]});
    }
    async function search(wd, quick, pg) {
      var all = [item('demo-1', '示例影片一'), item('demo-2', '示例影片二')];
      return JSON.stringify({ list: all.filter(function (v) {
        return v.vod_name.indexOf(wd) >= 0 || wd === '示例';
      })});
    }
    async function play(flag, id, flags) {
      return JSON.stringify({ parse: 0, url: SAMPLE, header: {} });
    }
    export default { init: init, home: home, homeVod: homeVod,
                     category: category, detail: detail,
                     search: search, play: play };
    """
}
