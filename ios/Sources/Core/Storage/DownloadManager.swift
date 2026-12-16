import Foundation

@MainActor
final class DownloadManager: ObservableObject {
    static let shared = DownloadManager()

    @Published private(set) var downloadedFiles: [LocalAudioFile] = []
    @Published private(set) var activeProgress: [String: Double] = [:]
    @Published var lastError: String?

    private let downloadsDir: URL
    private let indexFileURL: URL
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
        if let match = downloadedFiles.first(where: { $0.trackKey == key || (!key.isEmpty && $0.id == key) }) {
            let url = fileURL(for: match)
            if FileManager.default.fileExists(atPath: url.path) {
                return match
            }
        }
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
        lastError = nil

        let task = Task { [weak self] in
            guard let self = self else { return }
            defer {
                self.activeProgress.removeValue(forKey: key)
                self.activeTasks.removeValue(forKey: key)
            }
            do {
                try await self.performDownload(track: track, quality: quality)
            } catch {
                self.lastError = L10n.t("下载「\(track.title)」失败: \(error.localizedDescription)", "「\(track.title)」のダウンロードに失敗: \(error.localizedDescription)")
            }
        }
        activeTasks[key] = task
    }

    func cancelDownload(trackKey: String) {
        activeTasks[trackKey]?.cancel()
        activeTasks.removeValue(forKey: trackKey)
        activeProgress.removeValue(forKey: trackKey)
    }

    func delete(_ file: LocalAudioFile) {
        let url = fileURL(for: file)
        try? FileManager.default.removeItem(at: url)
        downloadedFiles.removeAll { $0.id == file.id }
        saveIndex()
    }

    func clearAll() {
        for file in downloadedFiles {
            try? FileManager.default.removeItem(at: fileURL(for: file))
        }
        downloadedFiles.removeAll()
        saveIndex()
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

                let tempURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent(UUID().uuidString + ".part")
                let (bytesStream, response) = try await URLSession.shared.bytes(for: request)
                guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                    let code = (response as? HTTPURLResponse)?.statusCode ?? -1
                    throw APIError.httpStatus(code, L10n.t("下载失败 (HTTP \(code))", "ダウンロード失敗 (HTTP \(code))"))
                }

                FileManager.default.createFile(atPath: tempURL.path, contents: nil)
                let handle = try FileHandle(forWritingTo: tempURL)
                defer { try? handle.close() }

                let total = max(http.expectedContentLength, 1)
                var received: Int64 = 0
                var buffer = Data()
                buffer.reserveCapacity(65536)

                for try await byte in bytesStream {
                    try Task.checkCancellation()
                    buffer.append(byte)
                    received += 1
                    if buffer.count >= 65536 {
                        try handle.write(contentsOf: buffer)
                        buffer.removeAll(keepingCapacity: true)
                        if http.expectedContentLength > 0 {
                            activeProgress[key] = min(0.99, Double(received) / Double(total))
                        } else {
                            activeProgress[key] = min(0.95, 0.1 + Double(received % 1_000_000) / 1_200_000.0)
                        }
                    }
                }
                if !buffer.isEmpty {
                    try handle.write(contentsOf: buffer)
                }

                if received < 1024 {
                    try? FileManager.default.removeItem(at: tempURL)
                    throw APIError.server(L10n.t("下载文件内容过小", "ダウンロードファイルサイズが小さすぎます"))
                }
                downloadedTempURL = tempURL
                break
            } catch {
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
        saveIndex()
        activeProgress[key] = 1.0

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

    private func loadIndex() {
        guard let data = try? Data(contentsOf: indexFileURL),
              let items = try? JSONDecoder().decode([LocalAudioFile].self, from: data) else {
            return
        }
        downloadedFiles = items.filter { FileManager.default.fileExists(atPath: fileURL(for: $0).path) }
    }

    private func saveIndex() {
        if let data = try? JSONEncoder().encode(downloadedFiles) {
            try? data.write(to: indexFileURL, options: .atomic)
        }
    }
}
