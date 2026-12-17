import Foundation
import UIKit
import ImageIO
import CryptoKit
import CoreImage

final class ImageCache: @unchecked Sendable {
    static let shared = ImageCache()

    private let memoryCache = NSCache<NSString, UIImage>()
    private let blurCache = NSCache<NSString, UIImage>()
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private let session: URLSession
    private let diskCacheDir: URL
    private let ioQueue = DispatchQueue(label: "com.dlmusic.lossless.imagecache.io", qos: .utility)
    private let lock = NSLock()
    private var inFlightDataTasks: [String: Task<Data?, Never>] = [:]

    private init() {
        memoryCache.countLimit = 180
        memoryCache.totalCostLimit = 60 * 1024 * 1024
        blurCache.countLimit = 16

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 45
        config.httpMaximumConnectionsPerHost = 6
        config.urlCache = URLCache(
            memoryCapacity: 24 * 1024 * 1024,
            diskCapacity: 120 * 1024 * 1024,
            directory: nil
        )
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
        let key = memoryKey(url: normalized, pixelSize: pixelSize)

        if let cached = memoryCache.object(forKey: key) {
            return cached
        }

        guard let data = await fetchImageData(urlString: normalized, url: url), !Task.isCancelled else {
            return nil
        }

        let decoded: UIImage? = await Task.detached(priority: .userInitiated) {
            Self.downsampleImage(data: data, maxPixelSize: pixelSize)
        }.value

        guard let image = decoded, !Task.isCancelled else { return nil }
        let cost = Int(image.size.width * image.scale * image.size.height * image.scale * 4)
        memoryCache.setObject(image, forKey: key, cost: max(1, cost))
        return image
    }

    func cachedBlurredBackground(urlString: String?) -> UIImage? {
        guard let normalized = normalizeURLString(urlString) else { return nil }
        return blurCache.object(forKey: normalized as NSString)
    }

    func loadBlurredBackground(urlString: String?) async -> UIImage? {
        guard let normalized = normalizeURLString(urlString) else { return nil }
        let blurKey = normalized as NSString
        if let existing = blurCache.object(forKey: blurKey) {
            return existing
        }

        guard let thumb = await loadImage(urlString: normalized, targetPointSize: 96, scale: 1.0),
              !Task.isCancelled else {
            return nil
        }

        let context = self.ciContext
        let blurred: UIImage? = await Task.detached(priority: .userInitiated) {
            guard let ciInput = CIImage(image: thumb) else { return thumb }
            let clamped = ciInput.clampedToExtent()
            guard let filter = CIFilter(name: "CIGaussianBlur") else { return thumb }
            filter.setValue(clamped, forKey: kCIInputImageKey)
            filter.setValue(11.0, forKey: kCIInputRadiusKey)
            guard let output = filter.outputImage?.cropped(to: ciInput.extent),
                  let cgImage = context.createCGImage(output, from: ciInput.extent) else {
                return thumb
            }
            return UIImage(cgImage: cgImage)
        }.value

        if let result = blurred, !Task.isCancelled {
            blurCache.setObject(result, forKey: blurKey)
        }
        return blurred
    }

    private func fetchImageData(urlString: String, url: URL) async -> Data? {
        let task: Task<Data?, Never>
        lock.lock()
        if let existing = inFlightDataTasks[urlString] {
            task = existing
            lock.unlock()
        } else {
            let diskURL = diskFileURL(for: urlString)
            let created = Task<Data?, Never> { [weak self] in
                guard let self = self else { return nil }
                defer {
                    self.lock.lock()
                    self.inFlightDataTasks.removeValue(forKey: urlString)
                    self.lock.unlock()
                }

                if let diskData = await self.readDiskCache(at: diskURL), !diskData.isEmpty {
                    return diskData
                }

                do {
                    var req = URLRequest(url: url)
                    req.timeoutInterval = 20
                    let headers = StreamHeaders.upstreamHTTPHeaders(for: urlString)
                    for (k, v) in headers {
                        req.setValue(v, forHTTPHeaderField: k)
                    }
                    let (data, response) = try await self.session.data(for: req)
                    if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                        return nil
                    }
                    guard !data.isEmpty else { return nil }
                    self.writeDiskCache(data: data, to: diskURL)
                    return data
                } catch {
                    return nil
                }
            }
            inFlightDataTasks[urlString] = created
            task = created
            lock.unlock()
        }

        return await task.value
    }

    private func readDiskCache(at fileURL: URL) async -> Data? {
        await withCheckedContinuation { continuation in
            ioQueue.async {
                let data = try? Data(contentsOf: fileURL)
                continuation.resume(returning: data)
            }
        }
    }

    private func writeDiskCache(data: Data, to fileURL: URL) {
        ioQueue.async {
            try? data.write(to: fileURL, options: .atomic)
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
        return min(960, rawPx)
    }

    private func memoryKey(url: String, pixelSize: Int) -> NSString {
        "\(url)#\(pixelSize)" as NSString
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
