import Combine
import Foundation

private let maximumConcurrentDownloads = 4

struct ActiveDownloadInfo: Identifiable {
    let id: String
    let trackKey: String
    let title: String
    let artist: String
    let quality: String
    var progress: Double

    var isQueued: Bool { progress == 0 }
}

private final class ChunkedFileDownloadWorker: NSObject, URLSessionDownloadDelegate {
    private struct Entry {
        let onProgress: (Double) -> Void
        let completion: (Result<URL, Error>) -> Void
        var lastReportTime: TimeInterval
    }

    private var entries: [Int: Entry] = [:]
    private let lock = NSLock()
    private var session: URLSession!

    override init() {
        super.init()
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 300
        config.httpMaximumConnectionsPerHost = maximumConcurrentDownloads
        self.session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }

    func download(
        request: URLRequest,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        let holder = DownloadTaskHolder()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let task = self.session.downloadTask(with: request)
                self.lock.lock()
                self.entries[task.taskIdentifier] = Entry(
                    onProgress: onProgress,
                    completion: { result in
                        continuation.resume(with: result)
                    },
                    lastReportTime: 0
                )
                self.lock.unlock()

                let cancelledBeforeStart = holder.setTaskAndCheckCancelled(task)
                if cancelledBeforeStart {
                    task.cancel()
                    self.finish(taskId: task.taskIdentifier, result: .failure(CancellationError()))
                } else {
                    task.resume()
                }
            }
        } onCancel: {
            holder.cancel()
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        guard var entry = entries[downloadTask.taskIdentifier] else {
            lock.unlock()
            return
        }
        guard entry.lastReportTime == 0 || now - entry.lastReportTime >= 0.25 else {
            lock.unlock()
            return
        }
        entry.lastReportTime = now
        entries[downloadTask.taskIdentifier] = entry
        let callback = entry.onProgress
        lock.unlock()

        let pct: Double
        if totalBytesExpectedToWrite > 0 {
            pct = min(0.99, max(0.01, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
        } else {
            pct = min(0.95, 0.1 + Double(totalBytesWritten % 1_000_000) / 1_200_000.0)
        }
        callback(pct)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let code = http.statusCode
            finish(
                taskId: downloadTask.taskIdentifier,
                result: .failure(APIError.httpStatus(code, L10n.t("下载失败 (HTTP \(code))", "ダウンロード失敗 (HTTP \(code))")))
            )
            return
        }
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("dlmusic_dl_" + UUID().uuidString + ".part")
        do {
            try? FileManager.default.removeItem(at: tempURL)
            try FileManager.default.moveItem(at: location, to: tempURL)
            let attrs = try? FileManager.default.attributesOfItem(atPath: tempURL.path)
            let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
            if size < 1024 {
                try? FileManager.default.removeItem(at: tempURL)
                finish(
                    taskId: downloadTask.taskIdentifier,
                    result: .failure(APIError.server(L10n.t("下载文件内容过小", "ダウンロードファイルサイズが小さすぎます")))
                )
                return
            }
            finish(taskId: downloadTask.taskIdentifier, result: .success(tempURL))
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            finish(taskId: downloadTask.taskIdentifier, result: .failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error = error {
            finish(taskId: task.taskIdentifier, result: .failure(error))
        } else {
            finish(taskId: task.taskIdentifier, result: .failure(APIError.invalidResponse))
        }
    }

    private func finish(taskId: Int, result: Result<URL, Error>) {
        lock.lock()
        let entry = entries.removeValue(forKey: taskId)
        lock.unlock()
        entry?.completion(result)
    }
}

private final class DownloadTaskHolder: @unchecked Sendable {
    private let lock = NSLock()
    private var task: URLSessionDownloadTask?
    private var isCancelled = false

    func setTaskAndCheckCancelled(_ newTask: URLSessionDownloadTask) -> Bool {
        lock.lock()
        task = newTask
        let cancelled = isCancelled
        lock.unlock()
        return cancelled
    }

    func cancel() {
        lock.lock()
        isCancelled = true
        let current = task
        lock.unlock()
        current?.cancel()
    }
}

@MainActor
final class DownloadManager: ObservableObject {
    static let shared = DownloadManager()

    @Published private(set) var downloadedFiles: [LocalAudioFile] = []
    @Published private(set) var activeProgress: [String: Double] = [:]
    @Published private(set) var activeDownloads: [String: ActiveDownloadInfo] = [:]
    @Published var lastError: String?

    private let downloadsDir: URL
    private let indexFileURL: URL
    private let worker = ChunkedFileDownloadWorker()
    private let ioQueue = DispatchQueue(label: "com.dlmusic.lossless.downloads.io", qos: .utility)
    private var downloadedByKey: [String: LocalAudioFile] = [:]
    private var pendingDownloads: [(track: TrackDto, quality: String)] = []
    private var activeTasks: [String: Task<Void, Never>] = [:]
    private var activeTaskIDs: [String: UUID] = [:]
    private var lastProgressReportTime: [String: TimeInterval] = [:]
    private var indexLoaded = false
    private var clearedBeforeIndexLoad = false
    private var deletedIdsBeforeIndexLoad: Set<String> = []

    private init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.downloadsDir = docs.appendingPathComponent("Downloads", isDirectory: true)
        self.indexFileURL = downloadsDir.appendingPathComponent("downloads_index.json")
        try? FileManager.default.createDirectory(at: downloadsDir, withIntermediateDirectories: true)
        loadIndex()
    }

    func localFile(for track: TrackDto) -> LocalAudioFile? {
        let key = track.effectiveTrackKey
        guard !key.isEmpty else { return nil }
        return downloadedByKey[key]
    }

    func verifiedLocalFile(for track: TrackDto) -> LocalAudioFile? {
        guard let match = localFile(for: track) else { return nil }
        let url = fileURL(for: match)
        if Self.isValidLocalAudioFile(at: url) {
            return match
        }
        downloadedFiles.removeAll { $0.id == match.id }
        rebuildLookupIndex()
        saveIndex()
        return nil
    }

    func fileURL(for file: LocalAudioFile) -> URL {
        downloadsDir.appendingPathComponent(file.fileName)
    }

    func isDownloading(_ track: TrackDto) -> Bool {
        activeProgress[track.effectiveTrackKey] != nil
    }

    func startPlaylistDownload(tracks: [TrackDto], quality: String) {
        for track in tracks where !isDownloading(track) && verifiedLocalFile(for: track) == nil {
            startDownload(track: track, quality: quality)
        }
    }

    func startDownload(track: TrackDto, quality: String) {
        let key = track.effectiveTrackKey
        guard !isDownloading(track) else { return }
        pendingDownloads.append((track, quality))
        activeProgress[key] = 0
        activeDownloads[key] = ActiveDownloadInfo(
            id: key,
            trackKey: key,
            title: track.title,
            artist: track.displayArtist,
            quality: quality,
            progress: 0
        )
        lastError = nil
        startQueuedDownloads()
    }

    private func startQueuedDownloads() {
        while activeTasks.count < maximumConcurrentDownloads, !pendingDownloads.isEmpty {
            let next = pendingDownloads.removeFirst()
            runDownload(track: next.track, quality: next.quality)
        }
    }

    private func runDownload(track: TrackDto, quality: String) {
        let key = track.effectiveTrackKey
        let taskId = UUID()
        activeTaskIDs[key] = taskId
        updateProgress(key: key, taskId: taskId, value: 0.01)

        let task = Task { [weak self] in
            guard let self = self else { return }
            defer {
                if self.activeTaskIDs[key] == taskId {
                    self.activeProgress.removeValue(forKey: key)
                    self.activeDownloads.removeValue(forKey: key)
                    self.activeTasks.removeValue(forKey: key)
                    self.activeTaskIDs.removeValue(forKey: key)
                    self.lastProgressReportTime.removeValue(forKey: key)
                    self.startQueuedDownloads()
                }
            }
            do {
                try Task.checkCancellation()
                try await self.performDownload(track: track, quality: quality, taskId: taskId)
            } catch {
                if !Task.isCancelled && self.activeTaskIDs[key] == taskId {
                    self.lastError = L10n.t("下载「\(track.title)」失败: \(error.localizedDescription)", "「\(track.title)」のダウンロードに失敗: \(error.localizedDescription)")
                }
            }
        }
        activeTasks[key] = task
    }

    func cancelDownload(trackKey: String) {
        pendingDownloads.removeAll { $0.track.effectiveTrackKey == trackKey }
        let task = activeTasks.removeValue(forKey: trackKey)
        activeTaskIDs.removeValue(forKey: trackKey)
        activeProgress.removeValue(forKey: trackKey)
        activeDownloads.removeValue(forKey: trackKey)
        lastProgressReportTime.removeValue(forKey: trackKey)
        task?.cancel()
        startQueuedDownloads()
    }

    func delete(_ file: LocalAudioFile) {
        let url = fileURL(for: file)
        if !indexLoaded {
            deletedIdsBeforeIndexLoad.insert(file.id)
        }
        downloadedFiles.removeAll { $0.id == file.id }
        rebuildLookupIndex()
        saveIndex()
        ioQueue.async {
            try? FileManager.default.removeItem(at: url)
        }
    }

    func clearAll() {
        let urls = downloadedFiles.map { fileURL(for: $0) }
        if !indexLoaded {
            clearedBeforeIndexLoad = true
            deletedIdsBeforeIndexLoad.removeAll()
        }
        downloadedFiles.removeAll()
        rebuildLookupIndex()
        saveIndex()
        ioQueue.async {
            for url in urls {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    private func updateProgress(key: String, taskId: UUID, value: Double) {
        guard activeTaskIDs[key] == taskId else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if value < 1.0, let lastTime = lastProgressReportTime[key] {
            guard now - lastTime >= 0.25 else { return }
            if let existing = activeProgress[key], abs(existing - value) < 0.02 {
                return
            }
        }
        lastProgressReportTime[key] = now
        activeProgress[key] = value
        if var info = activeDownloads[key] {
            info.progress = value
            activeDownloads[key] = info
        }
    }

    private func performDownload(track: TrackDto, quality: String, taskId: UUID) async throws {
        let key = track.effectiveTrackKey
        let platform = track.platform ?? "netease"
        let songId = track.effectiveSongId
        guard !songId.isEmpty else {
            throw APIError.server(L10n.t("缺少曲目 ID，无法解析下载链接", "楽曲IDが不足しているためダウンロードURLを取得できません"))
        }

        let resolved = try await APIClient.shared.resolveMusic(
            MusicResolveRequest(
                platform: platform,
                songId: songId,
                quality: quality,
                mediaMid: track.mediaMid,
                title: track.title,
                author: track.author ?? track.displayArtist,
                artist: track.displayArtist,
                album: track.album,
                cover: track.cover,
                lyrics: nil,
                nameFmt: nil,
                format: nil,
                forPlay: false,
                prefetch: false
            )
        )
        try Task.checkCancellation()
        guard activeTaskIDs[key] == taskId else { throw CancellationError() }

        let baseURL = await APIClient.shared.currentBaseURL()
        var candidates: [(url: URL, isProxy: Bool)] = []

        if let dlToken = resolved.downloadToken, !dlToken.isEmpty,
           let proxyURL = StreamHeaders.buildDownloadProxyURL(
               baseURL: baseURL,
               token: dlToken,
               filename: resolved.filename,
               inline: false,
               embedTags: true,
               trackKey: key
           ) {
            candidates.append((proxyURL, true))
        }
        if let directStr = resolved.url?.trimmingCharacters(in: .whitespacesAndNewlines),
           !directStr.isEmpty,
           let directURL = URL(string: directStr) {
            candidates.append((directURL, false))
        }
        for backupStr in resolved.backupUrls ?? [] {
            let trimmed = backupStr.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, let backupURL = URL(string: trimmed) {
                candidates.append((backupURL, false))
            }
        }
        if candidates.isEmpty,
           let trackURLStr = track.url?.trimmingCharacters(in: .whitespacesAndNewlines),
           !trackURLStr.isEmpty,
           let trackURL = URL(string: trackURLStr) {
            candidates.append((trackURL, false))
        }

        guard !candidates.isEmpty else {
            throw APIError.server(L10n.t("未获取到可用的下载地址", "利用可能なダウンロードURLが見つかりません"))
        }

        var downloadedTempURL: URL?
        var lastAttemptError: Error?

        defer {
            if let leftover = downloadedTempURL {
                ioQueue.async {
                    try? FileManager.default.removeItem(at: leftover)
                }
            }
        }

        for candidate in candidates {
            try Task.checkCancellation()
            guard activeTaskIDs[key] == taskId else { throw CancellationError() }
            do {
                var request = URLRequest(url: candidate.url)
                request.timeoutInterval = 120
                if candidate.isProxy {
                    let signed = await APIClient.shared.signedHeadersForURL(candidate.url, method: "GET")
                    for (k, v) in signed {
                        request.setValue(v, forHTTPHeaderField: k)
                    }
                    if let cookie = CookieStore.shared.cookieHeader(for: candidate.url) {
                        request.setValue(cookie, forHTTPHeaderField: "Cookie")
                    }
                } else {
                    let headers = StreamHeaders.upstreamHTTPHeaders(for: candidate.url.absoluteString)
                    for (k, v) in headers {
                        request.setValue(v, forHTTPHeaderField: k)
                    }
                }

                let tempURL = try await worker.download(request: request) { [weak self] pct in
                    Task { @MainActor [weak self] in
                        self?.updateProgress(key: key, taskId: taskId, value: pct)
                    }
                }
                downloadedTempURL = tempURL
                break
            } catch {
                if Task.isCancelled || activeTaskIDs[key] != taskId {
                    throw error
                }
                lastAttemptError = error
            }
        }

        guard let tempFile = downloadedTempURL else {
            throw lastAttemptError ?? APIError.server(L10n.t("所有下载节点均失败", "すべてのダウンロードノードで失敗しました"))
        }
        try Task.checkCancellation()
        guard activeTaskIDs[key] == taskId else { throw CancellationError() }

        let ext = inferredExtension(resolved: resolved)
        let safeName = sanitizeFilename("\(track.displayArtist) - \(track.title)")
        let fileName = "\(safeName)_\(Self.stableKeyHash(key)).\(ext)"
        let destination = downloadsDir.appendingPathComponent(fileName)
        try? FileManager.default.createDirectory(at: downloadsDir, withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: destination.path) {
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: tempFile)
        } else {
            try FileManager.default.moveItem(at: tempFile, to: destination)
        }
        downloadedTempURL = nil

        let attrs = try? FileManager.default.attributesOfItem(atPath: destination.path)
        let sizeBytes = (attrs?[.size] as? NSNumber)?.int64Value ?? 0

        let recordId = key.isEmpty ? fileName : key
        let record = LocalAudioFile(
            id: recordId,
            trackKey: key,
            title: track.title,
            artist: track.displayArtist,
            album: track.album,
            platform: track.platform,
            songId: track.effectiveSongId,
            quality: resolved.quality ?? quality,
            format: ext,
            fileName: fileName,
            fileSizeBytes: sizeBytes,
            coverUrl: track.cover,
            downloadedAt: Date()
        )
        let replacedFiles = downloadedFiles.filter { $0.id == record.id && $0.fileName != record.fileName }
        downloadedFiles.removeAll { $0.id == record.id }
        downloadedFiles.insert(record, at: 0)
        rebuildLookupIndex()
        saveIndex()
        updateProgress(key: key, taskId: taskId, value: 1.0)

        if !replacedFiles.isEmpty {
            let obsoleteURLs = replacedFiles.map { fileURL(for: $0) }
            ioQueue.async {
                for url in obsoleteURLs {
                    try? FileManager.default.removeItem(at: url)
                }
            }
        }

        Task {
            try? await APIClient.shared.reportDownloadStat(category: "audio")
        }
    }

    nonisolated private static func stableKeyHash(_ input: String) -> String {
        var hash: UInt64 = 14695981039346656037
        for byte in input.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return String(format: "%016llx", hash)
    }

    nonisolated private static func isValidLocalAudioFile(at url: URL) -> Bool {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir),
              !isDir.boolValue,
              let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (attrs[.size] as? NSNumber)?.int64Value else {
            return false
        }
        return size > 0
    }

    private func inferredExtension(resolved: ResolvedMusicData) -> String {
        if let f = resolved.format?.lowercased(), !f.isEmpty {
            return f == "flac" || f == "mp3" || f == "m4a" || f == "ogg" || f == "wav" ? f : "flac"
        }
        if let name = resolved.filename?.lowercased() {
            for ext in ["flac", "mp3", "m4a", "ogg", "wav", "aac"] {
                if name.hasSuffix(".\(ext)") { return ext }
            }
        }
        if let q = resolved.quality?.lowercased(), ["hires", "sq", "master", "jymaster", "atmos"].contains(q) {
            return "flac"
        }
        return "mp3"
    }

    private func sanitizeFilename(_ raw: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\?%*|\"<>:")
        let cleaned = raw.components(separatedBy: invalid).joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "track" : String(cleaned.prefix(80))
    }

    private func rebuildLookupIndex() {
        var map: [String: LocalAudioFile] = [:]
        for item in downloadedFiles {
            if !item.id.isEmpty && map[item.id] == nil {
                map[item.id] = item
            }
            if !item.trackKey.isEmpty && map[item.trackKey] == nil {
                map[item.trackKey] = item
            }
        }
        downloadedByKey = map
    }

    private func loadIndex() {
        let idxURL = indexFileURL
        let dir = downloadsDir
        ioQueue.async { [weak self] in
            let validItems: [LocalAudioFile]
            if let data = try? Data(contentsOf: idxURL),
               let items = try? JSONDecoder().decode([LocalAudioFile].self, from: data) {
                validItems = items.filter {
                    Self.isValidLocalAudioFile(at: dir.appendingPathComponent($0.fileName))
                }
            } else {
                validItems = []
            }
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.indexLoaded = true
                if self.clearedBeforeIndexLoad {
                    self.clearedBeforeIndexLoad = false
                    self.deletedIdsBeforeIndexLoad.removeAll()
                    return
                }
                let filtered = validItems.filter { !self.deletedIdsBeforeIndexLoad.contains($0.id) }
                self.deletedIdsBeforeIndexLoad.removeAll()
                if self.downloadedFiles.isEmpty {
                    self.downloadedFiles = filtered
                } else {
                    let existingIds = Set(self.downloadedFiles.map { $0.id })
                    self.downloadedFiles = self.downloadedFiles + filtered.filter { !existingIds.contains($0.id) }
                }
                self.rebuildLookupIndex()
            }
        }
    }

    private func saveIndex() {
        let snapshot = downloadedFiles
        let idxURL = indexFileURL
        let dir = downloadsDir
        ioQueue.async {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: idxURL, options: .atomic)
            }
        }
    }
}
