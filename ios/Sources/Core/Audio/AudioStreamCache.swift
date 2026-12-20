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
            try? FileManager.default.removeItem(at: tempCopy)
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
    private var pendingCommits: [String: (url: URL, epoch: Int)] = [:]
    private var epoch: Int = 0

    func currentEpoch() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return epoch
    }

    func url(for prefix: String) -> URL? {
        lock.lock()
        defer { lock.unlock() }
        return map[prefix]
    }

    func setPendingURL(_ url: URL, for prefix: String) -> Int {
        lock.lock()
        let e = epoch
        map[prefix] = url
        pendingCommits[prefix] = (url, e)
        lock.unlock()
        return e
    }

    func removeIfMatching(_ url: URL, for prefix: String) {
        lock.lock()
        if map[prefix] == url {
            map.removeValue(forKey: prefix)
        }
        if pendingCommits[prefix]?.url == url {
            pendingCommits.removeValue(forKey: prefix)
        }
        lock.unlock()
    }

    func mergeScanResult(_ scanned: [String: URL], scanEpoch: Int, completedPendingPrefix: String? = nil) {
        lock.lock()
        guard scanEpoch == epoch else {
            lock.unlock()
            return
        }
        if let completed = completedPendingPrefix {
            pendingCommits.removeValue(forKey: completed)
        }
        var merged = scanned
        for (prefix, entry) in pendingCommits where entry.epoch == epoch {
            merged[prefix] = entry.url
        }
        map = merged
        lock.unlock()
    }

    func clearAndBumpEpoch() -> Int {
        lock.lock()
        epoch += 1
        let newEpoch = epoch
        map.removeAll()
        pendingCommits.removeAll()
        lock.unlock()
        return newEpoch
    }
}

private struct InFlightPrefetch {
    let id: UUID
    let task: Task<URL?, Never>
    var waiters: Int
}

private final class PrefetchWaiterFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var released = false

    func markReleased() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if released { return false }
        released = true
        return true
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
    private var inFlightTasks: [String: InFlightPrefetch] = [:]
    private var statsRevision: Int = 0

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
        let index = cacheIndex
        let scanEpoch = index.currentEpoch()
        statsRevision += 1
        let rev = statsRevision
        ioQueue.async { [weak self] in
            guard index.currentEpoch() == scanEpoch else { return }
            let result = Self.scanAndPrune(cacheDir: dir, maxCacheBytes: newLimit, preserving: "")
            index.mergeScanResult(result.index, scanEpoch: scanEpoch)
            Task { @MainActor [weak self] in
                guard let self = self, self.statsRevision == rev else { return }
                self.totalCacheBytes = result.totalBytes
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

        let index = cacheIndex
        let commitEpoch = index.setPendingURL(url, for: prefix)
        statsRevision += 1
        let rev = statsRevision

        let dir = cacheDir
        let limit = maxCacheBytes
        ioQueue.async { [weak self] in
            guard index.currentEpoch() == commitEpoch else { return }
            Self.removeSiblingFiles(in: dir, prefix: prefix, keeping: url)
            var destVar = url
            var res = URLResourceValues()
            res.contentModificationDate = Date()
            try? destVar.setResourceValues(res)
            let result = Self.scanAndPrune(cacheDir: dir, maxCacheBytes: limit, preserving: prefix)
            index.mergeScanResult(result.index, scanEpoch: commitEpoch, completedPendingPrefix: prefix)
            Task { @MainActor [weak self] in
                guard let self = self, self.statsRevision == rev else { return }
                self.totalCacheBytes = result.totalBytes
            }
        }
    }

    func cachedFileURL(trackKey: String, quality: String) -> URL? {
        let trimmedKey = trackKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else { return nil }
        let prefix = Self.hashPrefix(trackKey: trimmedKey, quality: quality)

        let index = cacheIndex
        guard let fileURL = index.url(for: prefix) else { return nil }
        ioQueue.async {
            let attrs = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            if attrs?.isRegularFile == true, let size = attrs?.fileSize, size >= 4096 {
                var mutableURL = fileURL
                var res = URLResourceValues()
                res.contentModificationDate = Date()
                try? mutableURL.setResourceValues(res)
            } else {
                try? FileManager.default.removeItem(at: fileURL)
                index.removeIfMatching(fileURL, for: prefix)
            }
        }
        return fileURL
    }

    func verifiedCachedFileURL(trackKey: String, quality: String) -> URL? {
        let trimmedKey = trackKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else { return nil }
        let prefix = Self.hashPrefix(trackKey: trimmedKey, quality: quality)
        guard let url = cacheIndex.url(for: prefix) else { return nil }
        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           let size = (attrs[.size] as? NSNumber)?.int64Value,
           size >= 4096 {
            ioQueue.async {
                var mutableURL = url
                var res = URLResourceValues()
                res.contentModificationDate = Date()
                try? mutableURL.setResourceValues(res)
            }
            return url
        }
        cacheIndex.removeIfMatching(url, for: prefix)
        ioQueue.async {
            try? FileManager.default.removeItem(at: url)
        }
        return nil
    }

    func verifiedCachedFileURLAsync(trackKey: String, quality: String) async -> URL? {
        let trimmedKey = trackKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else { return nil }
        let prefix = Self.hashPrefix(trackKey: trimmedKey, quality: quality)
        guard let url = cacheIndex.url(for: prefix) else { return nil }
        let index = cacheIndex
        return await withCheckedContinuation { continuation in
            ioQueue.async {
                let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
                let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
                if size >= 4096 {
                    var mutableURL = url
                    var res = URLResourceValues()
                    res.contentModificationDate = Date()
                    try? mutableURL.setResourceValues(res)
                    continuation.resume(returning: url)
                } else {
                    index.removeIfMatching(url, for: prefix)
                    try? FileManager.default.removeItem(at: url)
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    func prefetch(url: URL, headers: [String: String], trackKey: String, quality: String, ext: String) async -> URL? {
        let trimmedKey = trackKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else { return nil }

        if let existing = await verifiedCachedFileURLAsync(trackKey: trimmedKey, quality: quality) {
            return existing
        }

        let prefix = Self.hashPrefix(trackKey: trimmedKey, quality: quality)
        let entryId: UUID
        let targetTask: Task<URL?, Never>

        if var existingEntry = inFlightTasks[prefix] {
            existingEntry.waiters += 1
            inFlightTasks[prefix] = existingEntry
            entryId = existingEntry.id
            targetTask = existingEntry.task
        } else {
            let safeExt = ext.trimmingCharacters(in: CharacterSet.alphanumerics.inverted).lowercased()
            let finalExt = safeExt.isEmpty ? "flac" : safeExt
            let destination = cacheDir.appendingPathComponent("\(prefix).\(finalExt)")
            let dir = cacheDir
            let limit = maxCacheBytes
            let startEpoch = cacheIndex.currentEpoch()
            let newEntryId = UUID()

            let createdTask = Task<URL?, Never> { [weak self] in
                guard let self = self else { return nil }
                defer {
                    if self.inFlightTasks[prefix]?.id == newEntryId {
                        self.inFlightTasks.removeValue(forKey: prefix)
                    }
                }
                do {
                    let tempFile = try await self.downloader.download(url: url, headers: headers)
                    if Task.isCancelled || self.cacheIndex.currentEpoch() != startEpoch {
                        try? FileManager.default.removeItem(at: tempFile)
                        return nil
                    }

                    self.statsRevision += 1
                    let rev = self.statsRevision
                    let index = self.cacheIndex
                    let movedURL: URL? = await withCheckedContinuation { continuation in
                        self.ioQueue.async { [weak self] in
                            defer { try? FileManager.default.removeItem(at: tempFile) }
                            guard index.currentEpoch() == startEpoch else {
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
                                Self.removeSiblingFiles(in: dir, prefix: prefix, keeping: destination)
                                try? FileManager.default.removeItem(at: destination)
                                try FileManager.default.moveItem(at: tempFile, to: destination)
                                var destVar = destination
                                var res = URLResourceValues()
                                res.contentModificationDate = Date()
                                try? destVar.setResourceValues(res)

                                let scan = Self.scanAndPrune(cacheDir: dir, maxCacheBytes: limit, preserving: prefix)
                                index.mergeScanResult(scan.index, scanEpoch: startEpoch)
                                Task { @MainActor [weak self] in
                                    guard let self = self, self.statsRevision == rev else { return }
                                    self.totalCacheBytes = scan.totalBytes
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
            inFlightTasks[prefix] = InFlightPrefetch(id: newEntryId, task: createdTask, waiters: 1)
            entryId = newEntryId
            targetTask = createdTask
        }

        let waiterFlag = PrefetchWaiterFlag()
        let result = await withTaskCancellationHandler {
            await targetTask.value
        } onCancel: {
            if waiterFlag.markReleased() {
                Task { @MainActor [weak self] in
                    self?.releasePrefetchWaiter(prefix: prefix, entryId: entryId, cancelIfLast: true)
                }
            }
        }
        if waiterFlag.markReleased() {
            releasePrefetchWaiter(prefix: prefix, entryId: entryId, cancelIfLast: false)
        }
        return result
    }

    private func releasePrefetchWaiter(prefix: String, entryId: UUID, cancelIfLast: Bool) {
        guard var entry = inFlightTasks[prefix], entry.id == entryId else {
            return
        }
        entry.waiters = max(0, entry.waiters - 1)
        if cancelIfLast && entry.waiters == 0 {
            inFlightTasks.removeValue(forKey: prefix)
            entry.task.cancel()
        } else {
            inFlightTasks[prefix] = entry
        }
    }

    func cancelAllPrefetches() {
        for (_, entry) in inFlightTasks {
            entry.task.cancel()
        }
        inFlightTasks.removeAll()
    }

    func refreshCacheSize() {
        let dir = cacheDir
        let index = cacheIndex
        let scanEpoch = index.currentEpoch()
        statsRevision += 1
        let rev = statsRevision
        ioQueue.async { [weak self] in
            guard index.currentEpoch() == scanEpoch else { return }
            let result = Self.scanIndex(cacheDir: dir)
            index.mergeScanResult(result.index, scanEpoch: scanEpoch)
            Task { @MainActor [weak self] in
                guard let self = self, self.statsRevision == rev else { return }
                self.totalCacheBytes = result.totalBytes
            }
        }
    }

    func clearCache() {
        cancelAllPrefetches()
        _ = cacheIndex.clearAndBumpEpoch()
        statsRevision += 1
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

    nonisolated private static func removeSiblingFiles(in cacheDir: URL, prefix: String, keeping targetURL: URL) {
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: cacheDir,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }
        for url in contents where url.lastPathComponent != targetURL.lastPathComponent {
            if url.deletingPathExtension().lastPathComponent == prefix {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    nonisolated private static func scanIndex(cacheDir: URL) -> (index: [String: URL], totalBytes: Int64) {
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: cacheDir,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return ([:], 0)
        }
        var index: [String: URL] = [:]
        var sum: Int64 = 0
        for fileURL in contents {
            let vals = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard vals?.isRegularFile == true else { continue }
            let size = Int64(vals?.fileSize ?? 0)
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
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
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
            let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey])
            guard vals?.isRegularFile == true else { continue }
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
