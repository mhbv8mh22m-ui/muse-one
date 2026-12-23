import Foundation
import Network
import SwiftUI
#if os(iOS) || os(macOS)
import WebKit
#endif

// MARK: - Network reachability (Wi-Fi check for caching / downloads)

/// Watches the current network path for the settings status row.
/// 下载/缓存不限制网络：蜂窝、Wi-Fi 都能用。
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
    }

    var statusText: String {
        if !isConnected { return "无网络" }
        if isOnWiFiOrWired { return "Wi-Fi / 有线网络" }
        return isExpensive ? "蜂窝 / 计费网络" : "其他网络"
    }
}

// MARK: - 缓存可调（上限 + 播放缓冲）

/// 设置 → 数据与缓存里可调的三项，全部本机持久化：
/// - 磁盘缓存上限：海报/HTTP 缓存最多占多少，超了系统自动淘汰旧的；
/// - 播放缓存：点播预缓冲秒数（越大越抗卡、起播/拖动后等待越久）；
/// - 直播缓存：直播预缓冲秒数（越大越稳、延迟越高）。
/// 卡顿时会在设定值基础上自动再加大（见 PlaybackBufferPolicy）。
enum CacheSettings {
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

    /// 海报内存缓存随上限缩放：上限的 1/4，夹在 16–128MB。
    static var posterMemoryMB: Int {
        min(max(limitMB / 4, 16), 128)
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
        await Task.detached(priority: .utility) {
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
    /// data and in-memory plugin script/session caches.
    static func clearCache() async {
        SharedHTTP.cache.removeAllCachedResponses()
        PosterImageLoader.clearMemoryCache()
        PluginEngine.clearCaches()
        await Task.detached(priority: .utility) {
            let fm = FileManager.default
            for dir in cacheDirectories() {
                guard let items = try? fm.contentsOfDirectory(
                    at: dir, includingPropertiesForKeys: nil) else { continue }
                for item in items {
                    try? fm.removeItem(at: item)
                }
            }
        }.value
        #if os(iOS) || os(macOS)
        await withCheckedContinuation { continuation in
            WKWebsiteDataStore.default().removeData(
                ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
                modifiedSince: .distantPast
            ) {
                continuation.resume()
            }
        }
        #endif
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
