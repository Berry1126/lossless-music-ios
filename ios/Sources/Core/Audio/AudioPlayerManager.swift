import Foundation
import AVFoundation
import MediaPlayer
import UIKit

enum PlayMode: String, CaseIterable {
    case sequence
    case repeatOne
    case shuffle

    var iconName: String {
        switch self {
        case .sequence: return "repeat"
        case .repeatOne: return "repeat.1"
        case .shuffle: return "shuffle"
        }
    }

    var label: String {
        switch self {
        case .sequence: return L10n.t("顺序循环", "順番リピート")
        case .repeatOne: return L10n.t("单曲循环", "1曲リピート")
        case .shuffle: return L10n.t("随机播放", "シャッフル")
        }
    }

    func nextMode() -> PlayMode {
        switch self {
        case .sequence: return .repeatOne
        case .repeatOne: return .shuffle
        case .shuffle: return .sequence
        }
    }
}

@MainActor
final class AudioPlayerManager: ObservableObject {
    static let shared = AudioPlayerManager()

    @Published private(set) var queue: [TrackDto] = []
    @Published private(set) var currentIndex: Int = -1
    @Published private(set) var isPlaying: Bool = false
    @Published private(set) var isLoading: Bool = false
    @Published var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published var playMode: PlayMode = .sequence
    @Published private(set) var activeQuality: String = "sq"
    @Published private(set) var activeFormat: String?
    @Published private(set) var lyrics: [LyricLine] = []
    @Published private(set) var currentLyricLine: LyricLine?
    @Published var errorMessage: String?

    var currentTrack: TrackDto? {
        guard currentIndex >= 0 && currentIndex < queue.count else { return nil }
        return queue[currentIndex]
    }

    private var player: AVPlayer?
    private var timeObserver: Any?
    private var itemStatusObserver: NSKeyValueObservation?
    private var playTask: Task<Void, Never>?
    private var cachedArtwork: (url: String, image: UIImage)?
    private var lastLyricIndex: Int?

    private init() {
        configureAudioSession()
        setupRemoteCommands()
        observeNotifications()
    }

    private func configureAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default)
            try session.setActive(true)
        } catch {
            // Audio session activation may retry during playback
        }
    }

    private func observeNotifications() {
        NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleTrackEnded()
            }
        }

        NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let info = note.userInfo,
                  let typeRaw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: typeRaw) else { return }
            Task { @MainActor in
                if type == .began {
                    self?.pause()
                } else if type == .ended,
                          let optRaw = info[AVAudioSessionInterruptionOptionKey] as? UInt,
                          AVAudioSession.InterruptionOptions(rawValue: optRaw).contains(.shouldResume) {
                    self?.resume()
                }
            }
        }
    }

    private func setupRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.next() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previous() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let posEvent = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor in self?.seek(to: posEvent.positionTime) }
            return .success
        }
    }

    func play(track: TrackDto, in list: [TrackDto]? = nil, quality: String? = nil) {
        if let list = list, !list.isEmpty {
            queue = list
            if let idx = list.firstIndex(where: { $0.id == track.id }) {
                currentIndex = idx
            } else {
                queue.insert(track, at: 0)
                currentIndex = 0
            }
        } else if let idx = queue.firstIndex(where: { $0.id == track.id }) {
            currentIndex = idx
        } else {
            queue.insert(track, at: 0)
            currentIndex = 0
        }
        startCurrentTrack(qualityOverride: quality)
    }

    func playAt(index: Int) {
        guard index >= 0 && index < queue.count else { return }
        currentIndex = index
        startCurrentTrack()
    }

    func playNext(track: TrackDto) {
        if queue.isEmpty {
            play(track: track)
            return
        }
        let insertAt = min(currentIndex + 1, queue.count)
        queue.insert(track, at: insertAt)
    }

    func enqueue(track: TrackDto) {
        if queue.isEmpty {
            play(track: track)
            return
        }
        if !queue.contains(where: { $0.id == track.id }) {
            queue.append(track)
        }
    }

    func removeFromQueue(at offsets: IndexSet) {
        let currentId = currentTrack?.id
        queue.remove(atOffsets: offsets)
        if queue.isEmpty {
            stop()
        } else if let cid = currentId, let newIdx = queue.firstIndex(where: { $0.id == cid }) {
            currentIndex = newIdx
        } else {
            currentIndex = min(currentIndex, queue.count - 1)
        }
    }

    func switchToTrack(_ newTrack: TrackDto) {
        guard currentIndex >= 0 && currentIndex < queue.count else {
            play(track: newTrack)
            return
        }
        queue[currentIndex] = newTrack
        startCurrentTrack()
    }

    func switchQuality(_ newQuality: String) {
        guard currentTrack != nil else { return }
        startCurrentTrack(qualityOverride: newQuality)
    }

    func togglePlayPause() {
        if isPlaying {
            pause()
        } else {
            resume()
        }
    }

    func pause() {
        player?.pause()
        isPlaying = false
        updateNowPlayingInfo()
    }

    func resume() {
        guard currentTrack != nil else { return }
        configureAudioSession()
        if player == nil {
            startCurrentTrack()
            return
        }
        player?.play()
        isPlaying = true
        updateNowPlayingInfo()
    }

    func stop() {
        playTask?.cancel()
        cleanupPlayer()
        queue.removeAll()
        currentIndex = -1
        isPlaying = false
        isLoading = false
        currentTime = 0
        duration = 0
        lyrics = []
        currentLyricLine = nil
        lastLyricIndex = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    func next() {
        guard !queue.isEmpty else { return }
        if playMode == .shuffle && queue.count > 1 {
            var nextIdx = Int.random(in: 0..<queue.count)
            if nextIdx == currentIndex {
                nextIdx = (currentIndex + 1) % queue.count
            }
            currentIndex = nextIdx
        } else {
            currentIndex = (currentIndex + 1) % queue.count
        }
        startCurrentTrack()
    }

    func previous() {
        guard !queue.isEmpty else { return }
        if currentTime > 3 {
            seek(to: 0)
            return
        }
        if playMode == .shuffle && queue.count > 1 {
            currentIndex = Int.random(in: 0..<queue.count)
        } else {
            currentIndex = (currentIndex - 1 + queue.count) % queue.count
        }
        startCurrentTrack()
    }

    func seek(to seconds: Double) {
        guard let player = player else { return }
        let clamped = max(0, min(seconds, duration > 0 ? duration : seconds))
        let cm = CMTime(seconds: clamped, preferredTimescale: 600)
        player.seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                self?.currentTime = clamped
                self?.syncCurrentLyricLine(at: clamped, forceUpdateNowPlaying: true)
            }
        }
    }

    private func handleTrackEnded() {
        if playMode == .repeatOne {
            seek(to: 0)
            resume()
        } else {
            next()
        }
    }

    private func startCurrentTrack(qualityOverride: String? = nil) {
        guard let track = currentTrack else { return }
        playTask?.cancel()
        cleanupPlayer()

        errorMessage = nil
        isLoading = true
        isPlaying = false
        currentTime = 0
        duration = track.duration ?? 0
        lyrics = []
        currentLyricLine = nil
        lastLyricIndex = nil

        let desiredQuality = qualityOverride ?? AppSettings.shared.preferredPlayQuality
        activeQuality = desiredQuality
        activeFormat = nil
        updateNowPlayingInfo()

        playTask = Task { [weak self] in
            guard let self = self else { return }
            await self.loadAndPlay(track: track, quality: desiredQuality)
        }
    }

    private func loadAndPlay(track: TrackDto, quality: String) async {
        // Fetch lyrics & record history concurrently
        Task { await self.fetchLyricsForTrack(track) }
        Task { try? await APIClient.shared.recordPlayHistory(track: track) }

        if let local = DownloadManager.shared.localFile(for: track) {
            let localURL = DownloadManager.shared.fileURL(for: local)
            if FileManager.default.fileExists(atPath: localURL.path) {
                activeQuality = local.quality
                activeFormat = local.format
                await startAVPlayer(with: localURL, headers: [:], track: track)
                return
            }
        }

        if let rawUrlStr = track.url, rawUrlStr.hasPrefix("file://"), let fileURL = URL(string: rawUrlStr) {
            await startAVPlayer(with: fileURL, headers: [:], track: track)
            return
        }

        let platform = track.platform ?? "netease"
        let songId = track.effectiveSongId
        var candidates: [(url: URL, headers: [String: String])] = []

        if !songId.isEmpty {
            do {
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
                        forPlay: true,
                        prefetch: false
                    )
                )
                try Task.checkCancellation()

                if let q = resolved.quality, !q.isEmpty {
                    activeQuality = q
                }
                activeFormat = resolved.format

                if let directStr = resolved.url, let directURL = URL(string: directStr) {
                    candidates.append((directURL, StreamHeaders.upstreamHTTPHeaders(for: directStr)))
                }
                for backup in resolved.backupUrls ?? [] {
                    if let bURL = URL(string: backup) {
                        candidates.append((bURL, StreamHeaders.upstreamHTTPHeaders(for: backup)))
                    }
                }
                if let pToken = resolved.playbackToken, !pToken.isEmpty {
                    let base = await APIClient.shared.currentBaseURL()
                    if let proxyURL = StreamHeaders.buildDownloadProxyURL(
                        baseURL: base,
                        token: pToken,
                        filename: resolved.filename,
                        inline: true,
                        embedTags: false,
                        trackKey: track.effectiveTrackKey
                    ) {
                        var proxyHeaders = await APIClient.shared.signedHeadersForURL(proxyURL, method: "GET")
                        if let cookie = CookieStore.shared.cookieHeader(for: proxyURL) {
                            proxyHeaders["Cookie"] = cookie
                        }
                        candidates.append((proxyURL, proxyHeaders))
                    }
                }
            } catch is CancellationError {
                return
            } catch {
                if let fallbackUrlStr = track.url, let url = URL(string: fallbackUrlStr) {
                    candidates.append((url, StreamHeaders.upstreamHTTPHeaders(for: fallbackUrlStr)))
                } else {
                    isLoading = false
                    errorMessage = error.localizedDescription
                    return
                }
            }
        } else if let direct = track.url, let directURL = URL(string: direct) {
            candidates.append((directURL, StreamHeaders.upstreamHTTPHeaders(for: direct)))
        }

        guard !candidates.isEmpty else {
            isLoading = false
            errorMessage = L10n.t("未找到可用的播放地址", "再生可能なURLが見つかりません")
            return
        }

        for (index, candidate) in candidates.enumerated() {
            if Task.isCancelled { return }
            let options: [String: Any]? = candidate.headers.isEmpty ? nil : ["AVURLAssetHTTPHeaderFieldsKey": candidate.headers]
            let asset = AVURLAsset(url: candidate.url, options: options)
            do {
                let playable = try await asset.load(.isPlayable)
                if playable {
                    await startAVPlayer(withAsset: asset, track: track)
                    return
                }
            } catch is CancellationError {
                return
            } catch {
                if index == candidates.count - 1 {
                    await startAVPlayer(withAsset: asset, track: track)
                    return
                }
            }
        }

        isLoading = false
        errorMessage = L10n.t("音频资源加载失败，请尝试切换音源", "音声の読み込みに失敗しました。音源を切り替えてお試しください")
    }

    private func startAVPlayer(with url: URL, headers: [String: String], track: TrackDto) async {
        let options: [String: Any]? = headers.isEmpty ? nil : ["AVURLAssetHTTPHeaderFieldsKey": headers]
        let asset = AVURLAsset(url: url, options: options)
        await startAVPlayer(withAsset: asset, track: track)
    }

    private func startAVPlayer(withAsset asset: AVURLAsset, track: TrackDto) async {
        configureAudioSession()
        let item = AVPlayerItem(asset: asset)
        let newPlayer = AVPlayer(playerItem: item)
        self.player = newPlayer

        itemStatusObserver = item.observe(\.status, options: [.new, .initial]) { [weak self] observedItem, _ in
            Task { @MainActor in
                guard let self = self else { return }
                switch observedItem.status {
                case .readyToPlay:
                    self.isLoading = false
                    let durSec = observedItem.duration.seconds
                    if durSec.isFinite && durSec > 0 {
                        self.duration = durSec
                    }
                    self.updateNowPlayingInfo()
                case .failed:
                    self.isLoading = false
                    self.isPlaying = false
                    self.errorMessage = observedItem.error?.localizedDescription ?? L10n.t("播放失败", "再生に失敗しました")
                case .unknown:
                    break
                @unknown default:
                    break
                }
            }
        }

        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserver = newPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] cmTime in
            Task { @MainActor in
                guard let self = self else { return }
                let sec = cmTime.seconds
                if sec.isFinite && sec >= 0 {
                    self.currentTime = sec
                    self.syncCurrentLyricLine(at: sec)
                }
                if let dur = self.player?.currentItem?.duration.seconds, dur.isFinite && dur > 0 {
                    self.duration = dur
                }
            }
        }

        newPlayer.play()
        isPlaying = true
        updateNowPlayingInfo()
        await fetchArtworkForNowPlaying(coverURLString: track.cover)
    }

    private func cleanupPlayer() {
        if let observer = timeObserver, let player = player {
            player.removeTimeObserver(observer)
        }
        timeObserver = nil
        itemStatusObserver?.invalidate()
        itemStatusObserver = nil
        player?.pause()
        player = nil
    }

    private func fetchLyricsForTrack(_ track: TrackDto) async {
        let songId = track.effectiveSongId
        let platform = track.platform ?? "netease"
        guard !songId.isEmpty else { return }
        do {
            let data = try await APIClient.shared.fetchLyrics(
                platform: platform,
                songId: songId,
                title: track.title,
                artist: track.displayArtist
            )
            if currentTrack?.id == track.id {
                lyrics = LyricsParser.parse(lyric: data.lyrics, translation: data.tlyric, roma: data.romalrc, yrc: data.yrc)
                lastLyricIndex = nil
                syncCurrentLyricLine(at: currentTime, forceUpdateNowPlaying: true)
            }
        } catch {
            // Ignore lyric fetch failure
        }
    }

    func refreshNowPlayingInfo() {
        updateNowPlayingInfo()
    }

    private func syncCurrentLyricLine(at time: Double, forceUpdateNowPlaying: Bool = false) {
        let idx = LyricsParser.activeIndex(in: lyrics, at: time)
        if idx != lastLyricIndex || forceUpdateNowPlaying {
            lastLyricIndex = idx
            currentLyricLine = idx.flatMap { i in i < lyrics.count ? lyrics[i] : nil }
            updateNowPlayingInfo()
        }
    }

    private func updateNowPlayingInfo() {
        guard let track = currentTrack else { return }
        let useLyricTitle = AppSettings.shared.lockScreenLyricsEnabled
        let lyricText = currentLyricLine?.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        let displayTitle: String
        let displayArtist: String
        let displayAlbum: String?

        if useLyricTitle && !lyricText.isEmpty {
            displayTitle = lyricText
            displayArtist = "\(track.title) - \(track.displayArtist)"
            if AppSettings.shared.showTranslatedLyrics,
               let trans = currentLyricLine?.translation?.trimmingCharacters(in: .whitespacesAndNewlines),
               !trans.isEmpty {
                displayAlbum = trans
            } else {
                displayAlbum = track.album
            }
        } else {
            displayTitle = track.title
            displayArtist = track.displayArtist
            displayAlbum = track.album
        }

        var info: [String: Any] = [
            MPMediaItemPropertyTitle: displayTitle,
            MPMediaItemPropertyArtist: displayArtist,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]
        if let album = displayAlbum, !album.isEmpty {
            info[MPMediaItemPropertyAlbumTitle] = album
        }
        if duration > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = duration
        }
        if let cover = track.cover, let cached = cachedArtwork, cached.url == cover {
            let art = MPMediaItemArtwork(boundsSize: cached.image.size) { _ in cached.image }
            info[MPMediaItemPropertyArtwork] = art
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func fetchArtworkForNowPlaying(coverURLString: String?) async {
        guard let urlStr = coverURLString, let url = URL(string: urlStr) else { return }
        if cachedArtwork?.url == urlStr {
            updateNowPlayingInfo()
            return
        }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            if let image = UIImage(data: data) {
                cachedArtwork = (urlStr, image)
                updateNowPlayingInfo()
            }
        } catch {
            // Artwork optional
        }
    }
}
