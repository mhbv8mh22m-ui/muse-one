import AVFoundation
import Combine
import CoreGraphics
import Foundation

/// 进度条拖动略图（用户 2026-12-24）：拖进度时在进度条
/// 上方浮出目标位置的画面预览 + 时间，松手才真正 seek。
///
/// 取帧走独立的 AVAssetImageGenerator（带插件返回的
/// Referer/UA 等请求头），不打断正在播放的画面；按时间
/// 桶缓存 + 防抖，快速来回拖不反复打源站。系统核解不
/// 了的格式（部分 mkv 等强核/VLC 片源）取帧会失败，
/// 界面退回海报 + 时间，不空白、不假装有预览。
enum ScrubThumbnailLogic {
    /// 时间桶大小：短片细、长片粗，拖动时略图更新
    /// 跟手又不至于每秒都取一帧。
    static func bucketSeconds(duration: Double) -> Double {
        if duration <= 600 { return 2 }
        if duration <= 3600 { return 5 }
        return 10
    }

    static func bucket(for seconds: Double,
                       duration: Double) -> Int {
        guard duration > 0 else { return 0 }
        let size = bucketSeconds(duration: duration)
        let clamped = min(max(seconds, 0), duration)
        return Int(clamped / size)
    }

    /// 桶对应的取帧时刻（桶中间，略图和目标位置最接近）。
    static func bucketTime(bucket: Int, duration: Double) -> Double {
        let size = bucketSeconds(duration: duration)
        return min(duration, Double(bucket) * size + size / 2)
    }

    /// 略图卡在进度条内的横向位置：跟随滑块中心，
    /// 两端夹住不超出进度条范围。
    static func previewX(fraction: Double, trackWidth: Double,
                         previewWidth: Double) -> Double {
        guard trackWidth > previewWidth else { return 0 }
        let thumbInset = 14.0
        let center = thumbInset
            + min(max(fraction, 0), 1) * (trackWidth - thumbInset * 2)
        return min(max(center - previewWidth / 2, 0),
                   trackWidth - previewWidth)
    }
}

@MainActor
final class ScrubThumbnailProvider: ObservableObject {
    /// 当前略图（可能是相邻时间桶的，拖动中先顶着，
    /// 新帧回来再换，避免闪空白）。
    @Published private(set) var image: CGImage?
    /// 正在取帧（界面显示加载提示只在还没有图时用）。
    @Published private(set) var isLoading = false

    private var cache: [Int: CGImage] = [:]
    private var failedBuckets: Set<Int> = []
    private var currentKey = ""
    private var generator: AVAssetImageGenerator?
    private var task: Task<Void, Never>?
    private var pendingBucket: Int?

    func request(urlString: String, headers: [String: String],
                 seconds: Double, duration: Double) {
        guard duration > 0, let url = URL(string: urlString) else {
            return
        }
        let key = urlString + "|" + headers
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: "&")
        if key != currentKey {
            // 换集/换源：旧略图全部作废，绝不串图。
            currentKey = key
            cache = [:]
            failedBuckets = []
            image = nil
            task?.cancel()
            generator?.cancelAllCGImageGeneration()
            let asset = headers.isEmpty
                ? AVURLAsset(url: url)
                : AVURLAsset(url: url, options: [
                    "AVURLAssetHTTPHeaderFieldsKey": headers
                ])
            let maker = AVAssetImageGenerator(asset: asset)
            maker.appliesPreferredTrackTransform = true
            maker.maximumSize = CGSize(width: 384, height: 216)
            // 容差取半个桶：优先关键帧，取帧快得多，
            // 略图和目标位置的偏差在可接受范围。
            let tolerance = CMTime(
                seconds: ScrubThumbnailLogic
                    .bucketSeconds(duration: duration) / 2,
                preferredTimescale: 600)
            maker.requestedTimeToleranceBefore = tolerance
            maker.requestedTimeToleranceAfter = tolerance
            generator = maker
        }
        let bucket = ScrubThumbnailLogic.bucket(
            for: seconds, duration: duration)
        if let hit = cache[bucket] {
            image = hit
            isLoading = false
            pendingBucket = nil
            return
        }
        // 这个桶取帧失败过（格式不支持等）：不再重试，
        // 保留上一张/海报兜底。
        if failedBuckets.contains(bucket) {
            isLoading = false
            return
        }
        if pendingBucket == bucket { return }
        pendingBucket = bucket
        task?.cancel()
        generator?.cancelAllCGImageGeneration()
        guard let generator else { return }
        isLoading = true
        let time = ScrubThumbnailLogic.bucketTime(
            bucket: bucket, duration: duration)
        task = Task { [weak self] in
            // 防抖：手指快速划过的位置不取帧，停稳了再取。
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled, let self else { return }
            do {
                let (frame, _) = try await generator.image(
                    at: CMTime(seconds: time,
                               preferredTimescale: 600))
                guard !Task.isCancelled else { return }
                cache[bucket] = frame
                // 缓存上限：只留最近的 24 张，防长片拖满内存。
                if cache.count > 24 {
                    let far = cache.keys.sorted {
                        abs($0 - bucket) > abs($1 - bucket)
                    }
                    for old in far.prefix(cache.count - 24) {
                        cache.removeValue(forKey: old)
                    }
                }
                image = frame
            } catch {
                guard !Task.isCancelled else { return }
                failedBuckets.insert(bucket)
            }
            if pendingBucket == bucket {
                pendingBucket = nil
                isLoading = false
            }
        }
    }

    /// 松手/离开播放页：停掉在途取帧，缓存留着
    /// （同一集再拖直接命中）。
    func cancelPending() {
        task?.cancel()
        generator?.cancelAllCGImageGeneration()
        pendingBucket = nil
        isLoading = false
    }
}
