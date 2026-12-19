import Foundation
import CryptoKit

private final class StreamDownloadDelegate: NSObject, URLSessionDownloadDelegate {
    private var completions: [Int: (Result<URL, Error>) -> Void] = [:]
    private let lock = NSLock()
    private var session: URLSession!

    override init() {
        super.init()
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 180
        config.httpMaximumConnectionsPerHost = 4
        self.session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }

    func download(url: URL, headers: [String: String]) async throws -> URL {
        var request = URLRequest(url: url)
        request.timeoutInterval = 45
        for (k, v) in headers {
            request.setValue(v, forHTTPHeaderField: k)
        }

        let taskHolder = Box<URLSessionDownloadTask>()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let task = self.session.downloadTask(with: request)
                self.lock.lock()
                taskHolder.value = task
                self.completions[task.taskIdentifier] = { result in
                    continuation.resume(with: result)
                }
                self.lock.unlock()
                task.resume()
                if Task.isCancelled {
                    task.cancel()
                }
            }
        } onCancel: {
            taskHolder.cancel()
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            finish(taskId: downloadTask.taskIdentifier, result: .failure(URLError(.badServerResponse)))
            return
        }
        let tempCopy = FileManager.default.temporaryDirectory
            .appendingPathComponent("stream_dl_\(UUID().uuidString).tmp")
        do {
            try? FileManager.default.removeItem(at: tempCopy)
            try FileManager.default.moveItem(at: location, to: tempCopy)
            let attrs = try? FileManager.default.attributesOfItem(atPath: tempCopy.path)
            let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
            let expected = downloadTask.countOfBytesExpectedToReceive
            if expected > 0 && size < expected {
                try? FileManager.default.removeItem(at: tempCopy)
                finish(taskId: downloadTask.taskIdentifier, result: .failure(URLError(.networkConnectionLost)))
                return
            }
            finish(taskId: downloadTask.taskIdentifier, result: .success(tempCopy))
        } catch {
            finish(taskId: downloadTask.taskIdentifier, result: .failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error = error {
            finish(taskId: task.taskIdentifier, result: .failure(error))
        } else {
            finish(taskId: task.taskIdentifier, result: .failure(URLError(.unknown)))
        }
    }

    private func finish(taskId: Int, result: Result<URL, Error>) {
        lock.lock()
        let cb = completions.removeValue(forKey: taskId)
        lock.unlock()
        cb?(result)
    }
}

private final class Box<T: AnyObject>: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: T?

    var value: T? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _value
        }
        set {
            lock.lock()
            _value = newValue
            lock.unlock()
        }
    }

    func cancel() {
        (value as? URLSessionTask)?.cancel()
    }
}

private final class StreamCacheIndex: @unchecked Sendable {
    private let lock = NSLock()
    private var map: [String: URL] = [:]

    func url(for prefix: String) -> URL? {
        lock.lock()
        defer { lock.unlock() }
        return map[prefix]
    }

    func setURL(_ url: URL, for prefix: String) {
        lock.lock()
        map[prefix] = url
        lock.unlock()
    }

    func removeIfMatching(_ url: URL, for prefix: String) {
        lock.lock()
        if map[prefix] == url {
            map.removeValue(forKey: prefix)
        }
        lock.unlock()
    }

    func replaceAll(_ newMap: [String: URL]) {
        lock.lock()
        map = newMap
        lock.unlock()
    }

    func removeAll() {
        lock.lock()
        map.removeAll()
        lock.unlock()
    }
}

@MainActor
final class AudioStreamCache: ObservableObject {
    static let shared = AudioStreamCache()

    @Published private(set) var totalCacheBytes: Int64 = 0

    var formattedCacheSize: String {
        formatByteSize(totalCacheBytes)
    }

    private static let cacheDirectory: URL = {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = caches.appendingPathComponent("AudioStreamCache", isDirectory: true)
        var dirURL = dir
        try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? dirURL.setResourceValues(values)
        return dir
    }()

    private let cacheDir: URL
    private var maxCacheBytes: Int64 = 1 * 1024 * 1024 * 1024
    private let downloader = StreamDownloadDelegate()
    private let ioQueue = DispatchQueue(label: "com.dlmusic.lossless.streamcache.io", qos: .utility)
    private let cacheIndex = StreamCacheIndex()
    private var inFlightTasks: [String: Task<URL?, Never>] = [:]

    private init() {
        self.cacheDir = Self.cacheDirectory
        if UserDefaults.standard.object(forKey: "dlmusic.streamCacheLimitGB") != nil {
            let stored = UserDefaults.standard.integer(forKey: "dlmusic.streamCacheLimitGB")
            self.maxCacheBytes = stored <= 0 ? 0 : Int64(min(10, stored)) * 1024 * 1024 * 1024
        }
        refreshCacheSize()
    }

    func updateMaxCacheLimit(gb: Int) {
        let newLimit: Int64 = gb <= 0 ? 0 : Int64(min(10, max(1, gb))) * 1024 * 1024 * 1024
        maxCacheBytes = newLimit
        guard newLimit > 0 else { return }
        let dir = cacheDir
        ioQueue.async { [weak self] in
            guard let self = self else { return }
            let result = Self.scanAndPrune(cacheDir: dir, maxCacheBytes: newLimit, preserving: "")
            self.cacheIndex.replaceAll(result.index)
            Task { @MainActor [weak self] in
                self?.totalCacheBytes = result.totalBytes
            }
        }
    }

    nonisolated private static func hashPrefix(trackKey: String, quality: String) -> String {
        let input = "\(trackKey)_\(quality.lowercased())"
        let digest = SHA256.hash(data: Data(input.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return String(hex.prefix(32))
    }

    nonisolated static func cacheDestinationURL(trackKey: String, quality: String, ext: String) -> URL? {
        let trimmedKey = trackKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else { return nil }
        let prefix = hashPrefix(trackKey: trimmedKey, quality: quality)
        let safeExt = ext.trimmingCharacters(in: CharacterSet.alphanumerics.inverted).lowercased()
        let finalExt = safeExt.isEmpty ? "flac" : safeExt
        return cacheDirectory.appendingPathComponent("\(prefix).\(finalExt)")
    }

    func commitCompletedCacheFile(at url: URL, trackKey: String, quality: String) {
        let trimmedKey = trackKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else { return }
        let prefix = Self.hashPrefix(trackKey: trimmedKey, quality: quality)

        cacheIndex.setURL(url, for: prefix)

        let dir = cacheDir
        let limit = maxCacheBytes
        ioQueue.async { [weak self] in
            guard let self = self else { return }
            var destVar = url
            var res = URLResourceValues()
            res.contentModificationDate = Date()
            try? destVar.setResourceValues(res)
            let result = Self.scanAndPrune(cacheDir: dir, maxCacheBytes: limit, preserving: prefix)
            self.cacheIndex.replaceAll(result.index)
            Task { @MainActor [weak self] in
                self?.totalCacheBytes = result.totalBytes
            }
        }
    }

    func cachedFileURL(trackKey: String, quality: String) -> URL? {
        let trimmedKey = trackKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else { return nil }
        let prefix = Self.hashPrefix(trackKey: trimmedKey, quality: quality)

        guard let fileURL = cacheIndex.url(for: prefix) else { return nil }
        ioQueue.async { [weak self] in
            guard let self = self else { return }
            let attrs = try? fileURL.resourceValues(forKeys: [.fileSizeKey])
            if let size = attrs?.fileSize, size >= 4096 {
                var mutableURL = fileURL
                var res = URLResourceValues()
                res.contentModificationDate = Date()
                try? mutableURL.setResourceValues(res)
            } else {
                try? FileManager.default.removeItem(at: fileURL)
                self.cacheIndex.removeIfMatching(fileURL, for: prefix)
            }
        }
        return fileURL
    }

    func verifiedCachedFileURL(trackKey: String, quality: String) -> URL? {
        guard let url = cachedFileURL(trackKey: trackKey, quality: quality) else { return nil }
        let trimmedKey = trackKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = Self.hashPrefix(trackKey: trimmedKey, quality: quality)
        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           let size = (attrs[.size] as? NSNumber)?.int64Value,
           size >= 4096 {
            return url
        }
        cacheIndex.removeIfMatching(url, for: prefix)
        ioQueue.async {
            try? FileManager.default.removeItem(at: url)
        }
        return nil
    }

    func prefetch(url: URL, headers: [String: String], trackKey: String, quality: String, ext: String) async -> URL? {
        let trimmedKey = trackKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else { return nil }

        if let existing = verifiedCachedFileURL(trackKey: trimmedKey, quality: quality) {
            return existing
        }

        let prefix = Self.hashPrefix(trackKey: trimmedKey, quality: quality)
        let targetTask: Task<URL?, Never>
        if let existingTask = inFlightTasks[prefix] {
            targetTask = existingTask
        } else {
            let safeExt = ext.trimmingCharacters(in: CharacterSet.alphanumerics.inverted).lowercased()
            let finalExt = safeExt.isEmpty ? "flac" : safeExt
            let destination = cacheDir.appendingPathComponent("\(prefix).\(finalExt)")
            let dir = cacheDir
            let limit = maxCacheBytes

            let createdTask = Task<URL?, Never> { [weak self] in
                guard let self = self else { return nil }
                defer {
                    self.inFlightTasks.removeValue(forKey: prefix)
                }
                do {
                    let tempFile = try await self.downloader.download(url: url, headers: headers)
                    if Task.isCancelled {
                        try? FileManager.default.removeItem(at: tempFile)
                        return nil
                    }

                    let movedURL: URL? = await withCheckedContinuation { continuation in
                        self.ioQueue.async { [weak self] in
                            defer { try? FileManager.default.removeItem(at: tempFile) }
                            guard let self = self else {
                                continuation.resume(returning: nil)
                                return
                            }
                            let attrs = try? FileManager.default.attributesOfItem(atPath: tempFile.path)
                            let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
                            guard size >= 4096 else {
                                continuation.resume(returning: nil)
                                return
                            }
                            do {
                                try? FileManager.default.removeItem(at: destination)
                                try FileManager.default.moveItem(at: tempFile, to: destination)
                                var destVar = destination
                                var res = URLResourceValues()
                                res.contentModificationDate = Date()
                                try? destVar.setResourceValues(res)

                                let scan = Self.scanAndPrune(cacheDir: dir, maxCacheBytes: limit, preserving: prefix)
                                self.cacheIndex.replaceAll(scan.index)
                                Task { @MainActor [weak self] in
                                    self?.totalCacheBytes = scan.totalBytes
                                }
                                continuation.resume(returning: destination)
                            } catch {
                                continuation.resume(returning: nil)
                            }
                        }
                    }
                    return movedURL
                } catch {
                    return nil
                }
            }
            inFlightTasks[prefix] = createdTask
            targetTask = createdTask
        }

        return await withTaskCancellationHandler {
            await targetTask.value
        } onCancel: {
            targetTask.cancel()
        }
    }

    func cancelAllPrefetches() {
        for (_, task) in inFlightTasks {
            task.cancel()
        }
        inFlightTasks.removeAll()
    }

    func refreshCacheSize() {
        let dir = cacheDir
        ioQueue.async { [weak self] in
            guard let self = self else { return }
            let result = Self.scanIndex(cacheDir: dir)
            self.cacheIndex.replaceAll(result.index)
            Task { @MainActor [weak self] in
                self?.totalCacheBytes = result.totalBytes
            }
        }
    }

    func clearCache() {
        cancelAllPrefetches()
        cacheIndex.removeAll()
        totalCacheBytes = 0

        let dir = cacheDir
        ioQueue.async {
            if let contents = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
                for url in contents {
                    try? FileManager.default.removeItem(at: url)
                }
            }
        }
    }

    nonisolated private static func scanIndex(cacheDir: URL) -> (index: [String: URL], totalBytes: Int64) {
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: cacheDir,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return ([:], 0)
        }
        var index: [String: URL] = [:]
        var sum: Int64 = 0
        for fileURL in contents {
            let size = Int64((try? fileURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
            if size >= 4096 {
                let prefix = fileURL.deletingPathExtension().lastPathComponent
                index[prefix] = fileURL
                sum += size
            } else {
                try? FileManager.default.removeItem(at: fileURL)
            }
        }
        return (index, sum)
    }

    nonisolated private static func scanAndPrune(
        cacheDir: URL,
        maxCacheBytes: Int64,
        preserving protectedPrefix: String
    ) -> (index: [String: URL], totalBytes: Int64) {
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: cacheDir,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return ([:], 0)
        }

        struct Entry {
            let url: URL
            let size: Int64
            let mtime: Date
            let prefix: String
        }

        var entries: [Entry] = []
        var total: Int64 = 0
        for url in contents {
            let vals = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let size = Int64(vals?.fileSize ?? 0)
            if size < 4096 {
                try? FileManager.default.removeItem(at: url)
                continue
            }
            let mtime = vals?.contentModificationDate ?? Date.distantPast
            total += size
            entries.append(Entry(url: url, size: size, mtime: mtime, prefix: url.deletingPathExtension().lastPathComponent))
        }

        if maxCacheBytes > 0 && total > maxCacheBytes {
            let sorted = entries.sorted { $0.mtime < $1.mtime }
            var removedURLs = Set<URL>()
            for entry in sorted {
                if total <= maxCacheBytes { break }
                if entry.prefix == protectedPrefix { continue }
                try? FileManager.default.removeItem(at: entry.url)
                total -= entry.size
                removedURLs.insert(entry.url)
            }
            entries.removeAll { removedURLs.contains($0.url) }
        }

        var index: [String: URL] = [:]
        for entry in entries {
            index[entry.prefix] = entry.url
        }
        return (index, max(0, total))
    }
}
