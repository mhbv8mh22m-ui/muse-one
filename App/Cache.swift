import Foundation
import Network
import SwiftUI
#if os(iOS) || os(macOS)
import WebKit
#endif

// MARK: - Network reachability (Wi-Fi check for caching / downloads)

/// Watches the current network path for the settings status row.
/// 默认不限制网络；用户在设置 → 缓存打开「仅 Wi-Fi 缓存」后，
/// 离线下载与后台预取只在 Wi-Fi / 有线时进行，在线播放不受影响。
@MainActor
final class NetworkMonitor: ObservableObject {
    static let shared = NetworkMonitor()

    /// True when the current path goes over Wi-Fi or wired ethernet.
    @Published private(set) var isOnWiFiOrWired = false
    /// True when the current path is metered (e.g. cellular / hotspot).
    @Published private(set) var isExpensive = false
    @Published private(set) var isConnected = false

    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "muse.network-monitor")

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let wifiOrWired = path.usesInterfaceType(.wifi)
                || path.usesInterfaceType(.wiredEthernet)
            let expensive = path.isExpensive
            let connected = path.status == .satisfied
            CacheSettings.updateNetworkSnapshot(
                isOnWiFiOrWired: wifiOrWired,
                isExpensive: expensive)
            Task { @MainActor in
                self?.isOnWiFiOrWired = wifiOrWired
                self?.isExpensive = expensive
                self?.isConnected = connected
            }
        }
        monitor.start(queue: queue)
        // Seed synchronously so the first download attempt isn't judged
        // against the default `false` before the first path update lands.
        let path = monitor.currentPath
        isOnWiFiOrWired = path.usesInterfaceType(.wifi)
            || path.usesInterfaceType(.wiredEthernet)
        isExpensive = path.isExpensive
        isConnected = path.status == .satisfied
        CacheSettings.updateNetworkSnapshot(
            isOnWiFiOrWired: isOnWiFiOrWired,
            isExpensive: isExpensive)
    }

    var statusText: String {
        if !isConnected { return "无网络" }
        if isOnWiFiOrWired { return "Wi-Fi / 有线网络" }
        return isExpensive ? "移动网络" : "其他网络"
    }
}

// MARK: - 缓存可调（上限 + 播放缓冲）

/// 设置 → 缓存里可调的三项，全部本机持久化：
/// - 磁盘缓存上限：海报/HTTP 缓存最多占多少，超了系统自动淘汰旧的；
/// - 播放缓存：点播预缓冲秒数（越大越抗卡、起播/拖动后等待越久）；
/// - 直播缓存：直播预缓冲秒数（越大越稳、延迟越高）。
/// 卡顿时会在设定值基础上自动再加大（见 PlaybackBufferPolicy）。
enum CacheSettings {
    static let wifiOnlyKey = "wifiOnlyCacheV2"
    /// 蜂窝播 4K 流量提醒开关（默认开、只提醒不拦播）。
    static let cellular4KReminderKey = "cellular4KReminder"
    static let limitKey = "cacheLimitMB"
    static let playbackKey = "playbackCacheSeconds"
    static let liveKey = "liveCacheSeconds"

    static let defaultLimitMB = 256
    static let defaultPlaybackSeconds = 30.0
    static let defaultLiveSeconds = 6.0

    /// 缓存上限档位（MB），设置里点选。
    static let limitPresetsMB = [64, 128, 256, 512, 1024, 2048]

    static func clampedLimitMB(_ mb: Int) -> Int {
        min(max(mb, 32), 4096)
    }
    static func clampedPlaybackSeconds(_ s: Double) -> Double {
        min(max(s, 5), 180)
    }
    static func clampedLiveSeconds(_ s: Double) -> Double {
        min(max(s, 2), 30)
    }

    /// 仅 Wi-Fi 缓存开关，默认关（保持移动网络也能缓存的现状，
    /// 他在设置里打开后才限制）。
    /// 蜂窝 4K 提醒：没设过默认开，用户关掉后不再提醒。
    static var cellular4KReminder: Bool {
        get {
            UserDefaults.standard.object(
                forKey: cellular4KReminderKey) as? Bool ?? true
        }
        set {
            UserDefaults.standard.set(
                newValue, forKey: cellular4KReminderKey)
        }
    }

    static var wifiOnly: Bool {
        get { UserDefaults.standard.bool(forKey: wifiOnlyKey) }
        set { UserDefaults.standard.set(newValue, forKey: wifiOnlyKey) }
    }

    /// 纯判定（可单测）：没开开关任何网络都能缓存；
    /// 开了只有 Wi-Fi / 有线能缓存。
    static func canCache(wifiOnly: Bool, isOnWiFiOrWired: Bool) -> Bool {
        !wifiOnly || isOnWiFiOrWired
    }

    // 网络状态快照（锁保护）：播放页/预取等非主线程上下文
    // 也能同步判定，不用跨主线程等 NetworkMonitor。
    private static let networkLock = NSLock()
    private static var wifiOrWiredSnapshot = false
    private static var expensiveSnapshot = false

    static func updateNetworkSnapshot(
        isOnWiFiOrWired: Bool, isExpensive: Bool = false) {
        networkLock.lock()
        wifiOrWiredSnapshot = isOnWiFiOrWired
        expensiveSnapshot = isExpensive
        networkLock.unlock()
    }

    /// 蜂窝/热点等计费网络：搜源降并发、详情预告先让路，
    /// 不让几十个请求和预告在一条 4G 上互相抢带宽。
    static var isExpensiveNetwork: Bool {
        networkLock.lock()
        let expensive = expensiveSnapshot
        networkLock.unlock()
        return expensive
    }

    /// 现在能不能做缓存/下载类动作（离线下载、海报预取、
    /// 下一集预热）。在线播放与界面上正常加载海报不走这里。
    static var canCacheNow: Bool {
        networkLock.lock()
        let onWiFi = wifiOrWiredSnapshot
        networkLock.unlock()
        return canCache(wifiOnly: wifiOnly, isOnWiFiOrWired: onWiFi)
    }

    static var limitMB: Int {
        let raw = UserDefaults.standard.object(forKey: limitKey) as? Int
        return clampedLimitMB(raw ?? defaultLimitMB)
    }
    static var playbackSeconds: Double {
        let raw = UserDefaults.standard.object(forKey: playbackKey) as? Double
        return clampedPlaybackSeconds(raw ?? defaultPlaybackSeconds)
    }
    static var liveSeconds: Double {
        let raw = UserDefaults.standard.object(forKey: liveKey) as? Double
        return clampedLiveSeconds(raw ?? defaultLiveSeconds)
    }

    /// 海报内存缓存随上限缩放：最高清海报一张解码后
    /// 约 7MB，缓存太小滚动会反复重解。取上限的 1/2，
    /// 夹在 64–192MB（默认 256MB 上限对应 128MB）。
    static var posterMemoryMB: Int {
        min(max(limitMB / 2, 64), 192)
    }

    /// 改完上限立即生效：调整 URLCache 容量（调小会自动淘汰超量部分）
    /// 与海报内存缓存，不用重启。
    static func applyLimit() {
        SharedHTTP.cache.diskCapacity = limitMB * 1024 * 1024
        SharedHTTP.cache.memoryCapacity =
            min(max(limitMB / 8, 8), 64) * 1024 * 1024
        PosterImageLoader.setMemoryLimitMB(posterMemoryMB)
    }
}

// MARK: - Cache size & clearing

/// Measures and clears on-disk caches: image / HTTP responses (URLCache),
/// the app Caches directory, temporary files and web-view data.
/// Downloads (Documents), favorites, history and settings are untouched.
enum CacheManager {

    /// Total cache size in bytes (Caches + temporary directory).
    /// URLCache's disk store lives inside Caches, so it is included.
    static func cacheSize() async -> Int64 {
        await Task.detached(priority: .userInitiated) {
            var total: Int64 = 0
            for dir in cacheDirectories() {
                total += directorySize(dir)
            }
            return total
        }.value
    }

    static func formattedSize(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    /// One-tap clear: HTTP/image cache, Caches + tmp contents, web-view
    /// cache and in-memory plugin script/session caches.
    ///
    /// 提速（2026-12-27 真机 233MB 清半天）：旧版三段串行且
    /// 文件删除跑 .utility 低优先级、逐个删；网页数据还清
    /// 全部类型（含 Cookie/本地存储）且回调不回来就永远
    /// 「清除中…」。现在：网页缓存与文件删除并行、只清
    /// 缓存类数据、文件摊平后并发删、网页清不完 5 秒
    /// 先放行（后台继续清），界面不再干等。
    static func clearCache() async {
        async let web: Void = clearWebCache()
        await Task.detached(priority: .userInitiated) {
            SharedHTTP.cache.removeAllCachedResponses()
            PosterImageLoader.clearMemoryCache()
            PluginEngine.clearCaches()
            deleteCacheFiles()
        }.value
        await web
    }

    /// 并发删 Caches + tmp 内容：先把目录摊平两层拿到
    /// 足够多的工作项，再多路同时删；单个大目录
    /// （URLCache 的 muse-http-cache）不再一条道删到底。
    private static func deleteCacheFiles() {
        let fm = FileManager.default
        var topLevel: [URL] = []
        for dir in cacheDirectories() {
            if let items = try? fm.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: nil) {
                topLevel.append(contentsOf: items)
            }
        }
        var work = topLevel
        for _ in 0..<2 where work.count < 256 {
            var expanded: [URL] = []
            var didExpand = false
            for item in work {
                let values = try? item.resourceValues(
                    forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                if values?.isDirectory == true,
                   values?.isSymbolicLink != true,
                   let children = try? fm.contentsOfDirectory(
                       at: item, includingPropertiesForKeys: nil),
                   !children.isEmpty {
                    expanded.append(contentsOf: children)
                    didExpand = true
                } else {
                    expanded.append(item)
                }
            }
            work = expanded
            if !didExpand { break }
        }
        let workItems = work
        DispatchQueue.concurrentPerform(
            iterations: workItems.count) { index in
            try? FileManager().removeItem(at: workItems[index])
        }
        // 摊平后剩下的空目录壳再扫一遍（已空，删得快）。
        for item in topLevel {
            try? fm.removeItem(at: item)
        }
    }

    /// 只清网页缓存类数据，不动 Cookie / 本地存储
    /// （清那些又慢又会把网页登录态清掉）。
    /// 回调 5 秒不回来先放行，系统后台继续清。
    private static func clearWebCache() async {
        #if os(iOS) || os(macOS)
        let types: Set<String> = [
            WKWebsiteDataTypeDiskCache,
            WKWebsiteDataTypeMemoryCache,
            WKWebsiteDataTypeOfflineWebApplicationCache,
            WKWebsiteDataTypeFetchCache,
        ]
        await withCheckedContinuation { continuation in
            let gate = ResumeOnce(continuation)
            WKWebsiteDataStore.default().removeData(
                ofTypes: types,
                modifiedSince: .distantPast
            ) {
                gate.resume()
            }
            DispatchQueue.global(qos: .userInitiated)
                .asyncAfter(deadline: .now() + 5) {
                    gate.resume()
                }
        }
        #endif
    }

    /// continuation 只恢复一次（清完回调与超时竞速）。
    private final class ResumeOnce: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Void, Never>?
        init(_ continuation: CheckedContinuation<Void, Never>) {
            self.continuation = continuation
        }
        func resume() {
            lock.lock()
            let pending = continuation
            continuation = nil
            lock.unlock()
            pending?.resume()
        }
    }

    private static func cacheDirectories() -> [URL] {
        var dirs: [URL] = []
        if let caches = FileManager.default.urls(
            for: .cachesDirectory, in: .userDomainMask).first {
            dirs.append(caches)
        }
        dirs.append(FileManager.default.temporaryDirectory)
        return dirs
    }

    private static func directorySize(_ dir: URL) -> Int64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: dir,
            includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(
                forKeys: [.totalFileAllocatedSizeKey, .fileSizeKey])
            total += Int64(values?.totalFileAllocatedSize
                           ?? values?.fileSize ?? 0)
        }
        return total
    }
}

// MARK: - 网速（缓存页测速 + 缓冲时实时显示）

/// 网速测量与格式化。
/// 测速是用户在设置 → 缓存里手动点的：从 Cloudflare 测速端点
/// 下载一段数据计时，最多约 10 MB / 6 秒，先到先停；
/// 不点不测，不偷偷耗流量。
enum NetworkSpeed {
    static let maxBytes = 10 * 1024 * 1024
    static let maxSeconds = 6.0

    /// 字节/秒 → 人话，如 "3.2 MB/s"、"512 KB/s"。
    static func format(bytesPerSecond: Double) -> String {
        guard bytesPerSecond.isFinite, bytesPerSecond > 0 else {
            return "0 KB/s"
        }
        if bytesPerSecond >= 1024 * 1024 {
            return String(format: "%.1f MB/s",
                          bytesPerSecond / 1024 / 1024)
        }
        return String(format: "%.0f KB/s", bytesPerSecond / 1024)
    }

    /// 比特/秒（AVPlayer observedBitrate 的单位）→ 人话。
    static func format(bitsPerSecond: Double) -> String {
        format(bytesPerSecond: bitsPerSecond / 8)
    }

    /// 测一次下载速度，返回字节/秒。
    static func measure() async throws -> Double {
        guard let url = URL(string:
            "https://speed.cloudflare.com/__down?bytes=25000000")
        else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 12
        let meter = SpeedMeter()
        return try await meter.run(request: request)
    }

    /// 分块计数计时：首包到达才开始计时，避开建连耗时；
    /// 到上限字节/时长就主动停，用已收字节算速度。
    private final class SpeedMeter: NSObject,
        URLSessionDataDelegate, @unchecked Sendable {
        private let lock = NSLock()
        private var received = 0
        private var firstByteAt: Date?
        private var continuation:
            CheckedContinuation<Double, Error>?
        private var session: URLSession?
        private var finished = false

        func run(request: URLRequest) async throws -> Double {
            try await withCheckedThrowingContinuation { cont in
                lock.lock()
                continuation = cont
                lock.unlock()
                let config = URLSessionConfiguration.ephemeral
                config.requestCachePolicy =
                    .reloadIgnoringLocalCacheData
                let session = URLSession(
                    configuration: config, delegate: self,
                    delegateQueue: nil)
                self.session = session
                session.dataTask(with: request).resume()
                // 硬截止：慢网也最多等 maxSeconds + 建连余量。
                Task { [weak self] in
                    try? await Task.sleep(
                        for: .seconds(NetworkSpeed.maxSeconds + 4))
                    self?.finish(error: nil)
                }
            }
        }

        func urlSession(_ session: URLSession,
                        dataTask: URLSessionDataTask,
                        didReceive data: Data) {
            lock.lock()
            if firstByteAt == nil { firstByteAt = Date() }
            received += data.count
            let total = received
            let elapsed = Date().timeIntervalSince(firstByteAt!)
            lock.unlock()
            if total >= NetworkSpeed.maxBytes
                || elapsed >= NetworkSpeed.maxSeconds {
                finish(error: nil)
            }
        }

        func urlSession(_ session: URLSession,
                        task: URLSessionTask,
                        didCompleteWithError error: Error?) {
            // 主动停（到上限）会报 cancelled，那不是失败，
            // finish 里按已收字节算。
            finish(error: error)
        }

        private func finish(error: Error?) {
            lock.lock()
            guard !finished else { lock.unlock(); return }
            finished = true
            let total = received
            let start = firstByteAt
            let cont = continuation
            continuation = nil
            lock.unlock()
            session?.invalidateAndCancel()
            session = nil
            guard let cont else { return }
            if total > 0, let start {
                let elapsed = max(
                    Date().timeIntervalSince(start), 0.1)
                cont.resume(returning: Double(total) / elapsed)
            } else {
                cont.resume(throwing: error ?? URLError(.timedOut))
            }
        }
    }
}
