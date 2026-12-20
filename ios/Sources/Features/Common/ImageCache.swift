import Foundation
import UIKit
import ImageIO
import CryptoKit
import CoreImage

final class ImageCache: @unchecked Sendable {
    static let shared = ImageCache()

    private static let maxDiskCacheBytes: Int64 = 150 * 1024 * 1024
    private static let diskCleanupTargetBytes: Int64 = 120 * 1024 * 1024
    private static let maxDiskCacheAge: TimeInterval = 30 * 24 * 3600
    private static let diskTouchInterval: TimeInterval = 3600
    private static let diskCleanupWriteThreshold = 40

    private let memoryCache = NSCache<NSString, UIImage>()
    private let blurCache = NSCache<NSString, UIImage>()
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private let session: URLSession
    private let diskCacheDir: URL
    private let ioQueue = DispatchQueue(label: "com.dlmusic.lossless.imagecache.io", qos: .utility)
    private let inFlightData = CoalescedTaskMap<Data>()
    private let inFlightImages = CoalescedTaskMap<UIImage>()
    private let inFlightBlurs = CoalescedTaskMap<UIImage>()
    private var memoryWarningObserver: NSObjectProtocol?
    private var diskWritesSinceCleanup = 0

    private init() {
        memoryCache.countLimit = 180
        memoryCache.totalCostLimit = 60 * 1024 * 1024
        blurCache.countLimit = 16
        blurCache.totalCostLimit = 12 * 1024 * 1024

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 45
        config.httpMaximumConnectionsPerHost = 6
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        self.session = URLSession(configuration: config)

        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = caches.appendingPathComponent("ArtworkCache", isDirectory: true)
        var dirVar = dir
        try? FileManager.default.createDirectory(at: dirVar, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? dirVar.setResourceValues(values)
        self.diskCacheDir = dir

        self.memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.clearMemoryCache()
        }

        ioQueue.async { [weak self] in
            self?.performDiskCleanup()
        }
    }

    deinit {
        if let observer = memoryWarningObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func clearMemoryCache() {
        memoryCache.removeAllObjects()
        blurCache.removeAllObjects()
    }

    func cleanupDiskCache() {
        ioQueue.async { [weak self] in
            self?.performDiskCleanup()
        }
    }

    func cachedImage(urlString: String?, targetPointSize: CGFloat, scale: CGFloat) -> UIImage? {
        guard let normalized = normalizeURLString(urlString) else { return nil }
        let pixelSize = maxPixelDimension(targetPointSize: targetPointSize, scale: scale)
        return memoryCache.object(forKey: memoryKey(url: normalized, pixelSize: pixelSize))
    }

    func loadImage(urlString: String?, targetPointSize: CGFloat, scale: CGFloat) async -> UIImage? {
        guard let normalized = normalizeURLString(urlString), let url = URL(string: normalized) else {
            return nil
        }
        let pixelSize = maxPixelDimension(targetPointSize: targetPointSize, scale: scale)
        let keyString = memoryKey(url: normalized, pixelSize: pixelSize) as String

        if let cached = memoryCache.object(forKey: keyString as NSString) {
            return cached
        }

        let image = await inFlightImages.run(key: keyString, priority: .userInitiated) { [weak self] in
            guard let self = self else { return nil }
            let cacheKey = keyString as NSString
            if let cached = self.memoryCache.object(forKey: cacheKey) {
                return cached
            }
            guard let data = await self.fetchImageData(urlString: normalized, url: url), !Task.isCancelled else {
                return nil
            }
            guard let decoded = Self.downsampleImage(data: data, maxPixelSize: pixelSize) else {
                self.removeDiskCache(for: normalized)
                return nil
            }
            self.memoryCache.setObject(decoded, forKey: cacheKey, cost: Self.imageByteCost(decoded))
            return decoded
        }

        return Task.isCancelled ? nil : image
    }

    func cachedBlurredBackground(urlString: String?) -> UIImage? {
        guard let normalized = normalizeURLString(urlString) else { return nil }
        return blurCache.object(forKey: normalized as NSString)
    }

    func loadBlurredBackground(urlString: String?) async -> UIImage? {
        guard let normalized = normalizeURLString(urlString) else { return nil }
        if let existing = blurCache.object(forKey: normalized as NSString) {
            return existing
        }

        let blurred = await inFlightBlurs.run(key: normalized, priority: .userInitiated) { [weak self] in
            guard let self = self else { return nil }
            let cacheKey = normalized as NSString
            if let existing = self.blurCache.object(forKey: cacheKey) {
                return existing
            }
            guard let thumb = await self.loadImage(urlString: normalized, targetPointSize: 96, scale: 1.0),
                  !Task.isCancelled else {
                return nil
            }

            let ciInput: CIImage
            if let cg = thumb.cgImage {
                ciInput = CIImage(cgImage: cg)
            } else if let converted = CIImage(image: thumb) {
                ciInput = converted
            } else {
                self.blurCache.setObject(thumb, forKey: cacheKey, cost: Self.imageByteCost(thumb))
                return thumb
            }

            let clamped = ciInput.clampedToExtent()
            guard let filter = CIFilter(name: "CIGaussianBlur") else {
                self.blurCache.setObject(thumb, forKey: cacheKey, cost: Self.imageByteCost(thumb))
                return thumb
            }
            filter.setValue(clamped, forKey: kCIInputImageKey)
            filter.setValue(11.0, forKey: kCIInputRadiusKey)
            let result: UIImage
            if let output = filter.outputImage?.cropped(to: ciInput.extent),
               let cgImage = self.ciContext.createCGImage(output, from: ciInput.extent) {
                result = UIImage(cgImage: cgImage)
            } else {
                result = thumb
            }
            self.blurCache.setObject(result, forKey: cacheKey, cost: Self.imageByteCost(result))
            return result
        }

        return Task.isCancelled ? nil : blurred
    }

    private func fetchImageData(urlString: String, url: URL) async -> Data? {
        let diskURL = diskFileURL(for: urlString)
        return await inFlightData.run(key: urlString, priority: .userInitiated) { [weak self] in
            guard let self = self else { return nil }

            if let diskData = await self.readDiskCache(at: diskURL), !diskData.isEmpty {
                return diskData
            }
            if Task.isCancelled { return nil }

            do {
                var req = URLRequest(url: url)
                req.timeoutInterval = 20
                req.cachePolicy = .reloadIgnoringLocalCacheData
                let headers = StreamHeaders.upstreamHTTPHeaders(for: urlString)
                for (k, v) in headers {
                    req.setValue(v, forHTTPHeaderField: k)
                }
                let (data, response) = try await self.session.data(for: req)
                if let http = response as? HTTPURLResponse {
                    guard (200...299).contains(http.statusCode) else {
                        return nil
                    }
                    if let contentType = http.value(forHTTPHeaderField: "Content-Type")?.lowercased(),
                       contentType.hasPrefix("text/") || contentType.contains("json") {
                        return nil
                    }
                }
                guard !data.isEmpty, Self.hasValidImageData(data) else { return nil }
                self.writeDiskCache(data: data, to: diskURL)
                return data
            } catch {
                return nil
            }
        }
    }

    private func readDiskCache(at fileURL: URL) async -> Data? {
        await withCheckedContinuation { continuation in
            ioQueue.async {
                guard let data = try? Data(contentsOf: fileURL), !data.isEmpty else {
                    continuation.resume(returning: nil)
                    return
                }
                if let values = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey]),
                   let mtime = values.contentModificationDate,
                   Date().timeIntervalSince(mtime) > Self.diskTouchInterval {
                    var updated = URLResourceValues()
                    updated.contentModificationDate = Date()
                    var mutableURL = fileURL
                    try? mutableURL.setResourceValues(updated)
                }
                continuation.resume(returning: data)
            }
        }
    }

    private func writeDiskCache(data: Data, to fileURL: URL) {
        ioQueue.async { [weak self] in
            guard let self = self else { return }
            try? data.write(to: fileURL, options: .atomic)
            self.diskWritesSinceCleanup += 1
            if self.diskWritesSinceCleanup >= Self.diskCleanupWriteThreshold {
                self.diskWritesSinceCleanup = 0
                self.performDiskCleanup()
            }
        }
    }

    private func removeDiskCache(for urlString: String) {
        let fileURL = diskFileURL(for: urlString)
        ioQueue.async {
            try? FileManager.default.removeItem(at: fileURL)
        }
    }

    private func performDiskCleanup() {
        let fm = FileManager.default
        let resourceKeys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        guard let urls = try? fm.contentsOfDirectory(
            at: diskCacheDir,
            includingPropertiesForKeys: resourceKeys,
            options: [.skipsHiddenFiles]
        ) else {
            return
        }

        let now = Date()
        let cutoff = now.addingTimeInterval(-Self.maxDiskCacheAge)
        var totalSize: Int64 = 0
        var surviving: [(url: URL, size: Int64, mtime: Date)] = []

        for url in urls {
            guard let values = try? url.resourceValues(forKeys: Set(resourceKeys)),
                  values.isRegularFile == true else {
                continue
            }
            let size = Int64(values.fileSize ?? 0)
            let mtime = values.contentModificationDate ?? .distantPast
            if mtime < cutoff || size <= 0 {
                try? fm.removeItem(at: url)
                continue
            }
            totalSize += size
            surviving.append((url: url, size: size, mtime: mtime))
        }

        guard totalSize > Self.maxDiskCacheBytes else { return }

        surviving.sort { $0.mtime < $1.mtime }
        for item in surviving {
            if totalSize <= Self.diskCleanupTargetBytes {
                break
            }
            if (try? fm.removeItem(at: item.url)) != nil {
                totalSize -= item.size
            }
        }
    }

    private func diskFileURL(for urlString: String) -> URL {
        let digest = SHA256.hash(data: Data(urlString.utf8))
        let name = digest.map { String(format: "%02x", $0) }.joined().prefix(32)
        return diskCacheDir.appendingPathComponent("\(name).img")
    }

    private func normalizeURLString(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private func maxPixelDimension(targetPointSize: CGFloat, scale: CGFloat) -> Int {
        let resolvedScale = max(1.0, scale)
        let rawPx = Int((max(24, targetPointSize) * resolvedScale).rounded(.up))
        // Bucket pixel sizes to avoid redundant cache keys from slight layout differences
        if rawPx <= 96 { return 96 }
        if rawPx <= 160 { return 160 }
        if rawPx <= 240 { return 240 }
        if rawPx <= 360 { return 360 }
        if rawPx <= 512 { return 512 }
        if rawPx <= 720 { return 720 }
        return 960
    }

    private func memoryKey(url: String, pixelSize: Int) -> NSString {
        "\(url)#\(pixelSize)" as NSString
    }

    private static func imageByteCost(_ image: UIImage) -> Int {
        if let cg = image.cgImage {
            return max(1, cg.bytesPerRow * cg.height)
        }
        return max(1, Int(image.size.width * image.scale * image.size.height * image.scale * 4))
    }

    private static func hasValidImageData(_ data: Data) -> Bool {
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else {
            return false
        }
        return CGImageSourceGetCount(source) > 0
    }

    private static func downsampleImage(data: Data, maxPixelSize: Int) -> UIImage? {
        let sourceOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: false
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else {
            return nil
        }
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) {
            return UIImage(cgImage: cgImage)
        }
        return UIImage(data: data)
    }
}

private final class CoalescedTaskMap<Value>: @unchecked Sendable {
    private struct Entry {
        let entryID: UUID
        let task: Task<Value?, Never>
        var waiters: [UUID: CheckedContinuation<Value?, Never>]
    }

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]

    deinit {
        lock.lock()
        let pending = Array(entries.values)
        entries.removeAll()
        lock.unlock()
        for entry in pending {
            entry.task.cancel()
            for continuation in entry.waiters.values {
                continuation.resume(returning: nil)
            }
        }
    }

    func run(
        key: String,
        priority: TaskPriority = .userInitiated,
        operation: @escaping @Sendable () async -> Value?
    ) async -> Value? {
        if Task.isCancelled { return nil }
        let waiterID = UUID()

        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Value?, Never>) in
                lock.lock()
                if Task.isCancelled {
                    lock.unlock()
                    continuation.resume(returning: nil)
                    return
                }
                if var existing = entries[key] {
                    existing.waiters[waiterID] = continuation
                    entries[key] = existing
                    lock.unlock()
                    return
                }
                let entryID = UUID()
                let task = Task.detached(priority: priority) { [weak self] () -> Value? in
                    let value = await operation()
                    self?.finish(key: key, entryID: entryID, value: value)
                    return value
                }
                entries[key] = Entry(entryID: entryID, task: task, waiters: [waiterID: continuation])
                lock.unlock()
            }
        } onCancel: {
            self.cancelWaiter(key: key, waiterID: waiterID)
        }
    }

    private func finish(key: String, entryID: UUID, value: Value?) {
        lock.lock()
        guard let entry = entries[key], entry.entryID == entryID else {
            lock.unlock()
            return
        }
        entries.removeValue(forKey: key)
        let waiters = Array(entry.waiters.values)
        lock.unlock()
        for continuation in waiters {
            continuation.resume(returning: value)
        }
    }

    private func cancelWaiter(key: String, waiterID: UUID) {
        lock.lock()
        guard var entry = entries[key], let continuation = entry.waiters.removeValue(forKey: waiterID) else {
            lock.unlock()
            return
        }
        let taskToCancel: Task<Value?, Never>?
        if entry.waiters.isEmpty {
            entries.removeValue(forKey: key)
            taskToCancel = entry.task
        } else {
            entries[key] = entry
            taskToCancel = nil
        }
        lock.unlock()
        taskToCancel?.cancel()
        continuation.resume(returning: nil)
    }
}
