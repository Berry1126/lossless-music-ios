import Foundation

struct ActiveDownloadInfo: Identifiable {
    let id: String
    let trackKey: String
    let title: String
    let artist: String
    let quality: String
    var progress: Double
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
        config.httpMaximumConnectionsPerHost = 4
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
                holder.task = task
                self.lock.lock()
                self.entries[task.taskIdentifier] = Entry(
                    onProgress: onProgress,
                    completion: { result in
                        continuation.resume(with: result)
                    },
                    lastReportTime: 0
                )
                self.lock.unlock()
                task.resume()
            }
        } onCancel: {
            holder.task?.cancel()
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let now = Date().timeIntervalSinceReferenceDate
        lock.lock()
        guard var entry = entries[downloadTask.taskIdentifier] else {
            lock.unlock()
            return
        }
        guard now - entry.lastReportTime >= 0.25 else {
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
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".part")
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
    var task: URLSessionDownloadTask?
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
    private var activeTasks: [String: Task<Void, Never>] = [:]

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
        if FileManager.default.fileExists(atPath: url.path) {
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

    func startDownload(track: TrackDto, quality: String) {
        let key = track.effectiveTrackKey
        guard activeTasks[key] == nil else { return }
        activeProgress[key] = 0.01
        activeDownloads[key] = ActiveDownloadInfo(
            id: key,
            trackKey: key,
            title: track.title,
            artist: track.displayArtist,
            quality: quality,
            progress: 0.01
        )
        lastError = nil

        let task = Task { [weak self] in
            guard let self = self else { return }
            defer {
                self.activeProgress.removeValue(forKey: key)
                self.activeDownloads.removeValue(forKey: key)
                self.activeTasks.removeValue(forKey: key)
            }
            do {
                try await self.performDownload(track: track, quality: quality)
            } catch {
                if !Task.isCancelled {
                    self.lastError = L10n.t("下载「\(track.title)」失败: \(error.localizedDescription)", "「\(track.title)」のダウンロードに失敗: \(error.localizedDescription)")
                }
            }
        }
        activeTasks[key] = task
    }

    func cancelDownload(trackKey: String) {
        activeTasks[trackKey]?.cancel()
        activeTasks.removeValue(forKey: trackKey)
        activeProgress.removeValue(forKey: trackKey)
        activeDownloads.removeValue(forKey: trackKey)
    }

    func delete(_ file: LocalAudioFile) {
        let url = fileURL(for: file)
        downloadedFiles.removeAll { $0.id == file.id }
        rebuildLookupIndex()
        saveIndex()
        ioQueue.async {
            try? FileManager.default.removeItem(at: url)
        }
    }

    func clearAll() {
        let urls = downloadedFiles.map { fileURL(for: $0) }
        downloadedFiles.removeAll()
        rebuildLookupIndex()
        saveIndex()
        ioQueue.async {
            for url in urls {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    private func updateProgress(key: String, value: Double) {
        if value < 1.0, let existing = activeProgress[key], abs(existing - value) < 0.02 {
            return
        }
        activeProgress[key] = value
        if var info = activeDownloads[key] {
            info.progress = value
            activeDownloads[key] = info
        }
    }

    private func performDownload(track: TrackDto, quality: String) async throws {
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
        if let directStr = resolved.url, let directURL = URL(string: directStr) {
            candidates.append((directURL, false))
        }
        for backupStr in resolved.backupUrls ?? [] {
            if let backupURL = URL(string: backupStr) {
                candidates.append((backupURL, false))
            }
        }
        if candidates.isEmpty, let trackURLStr = track.url, let trackURL = URL(string: trackURLStr) {
            candidates.append((trackURL, false))
        }

        guard !candidates.isEmpty else {
            throw APIError.server(L10n.t("未获取到可用的下载地址", "利用可能なダウンロードURLが見つかりません"))
        }

        var downloadedTempURL: URL?
        var lastAttemptError: Error?

        for candidate in candidates {
            try Task.checkCancellation()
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
                        self?.updateProgress(key: key, value: pct)
                    }
                }
                downloadedTempURL = tempURL
                break
            } catch {
                if Task.isCancelled { throw error }
                lastAttemptError = error
            }
        }

        guard let tempFile = downloadedTempURL else {
            throw lastAttemptError ?? APIError.server(L10n.t("所有下载节点均失败", "すべてのダウンロードノードで失敗しました"))
        }

        let ext = inferredExtension(resolved: resolved)
        let safeName = sanitizeFilename("\(track.displayArtist) - \(track.title)")
        let fileName = "\(safeName)_\(abs(key.hashValue)).\(ext)"
        let destination = downloadsDir.appendingPathComponent(fileName)
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: tempFile, to: destination)

        let attrs = try? FileManager.default.attributesOfItem(atPath: destination.path)
        let sizeBytes = (attrs?[.size] as? NSNumber)?.int64Value ?? 0

        let record = LocalAudioFile(
            id: key.isEmpty ? fileName : key,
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
        downloadedFiles.removeAll { $0.id == record.id }
        downloadedFiles.insert(record, at: 0)
        rebuildLookupIndex()
        saveIndex()
        updateProgress(key: key, value: 1.0)

        Task {
            try? await APIClient.shared.reportDownloadStat(category: "audio")
        }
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
            guard let data = try? Data(contentsOf: idxURL),
                  let items = try? JSONDecoder().decode([LocalAudioFile].self, from: data) else {
                return
            }
            let validItems = items.filter {
                FileManager.default.fileExists(atPath: dir.appendingPathComponent($0.fileName).path)
            }
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                if self.downloadedFiles.isEmpty {
                    self.downloadedFiles = validItems
                } else {
                    let existingIds = Set(self.downloadedFiles.map { $0.id })
                    self.downloadedFiles = self.downloadedFiles + validItems.filter { !existingIds.contains($0.id) }
                }
                self.rebuildLookupIndex()
            }
        }
    }

    private func saveIndex() {
        let snapshot = downloadedFiles
        let idxURL = indexFileURL
        ioQueue.async {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: idxURL, options: .atomic)
            }
        }
    }
}
