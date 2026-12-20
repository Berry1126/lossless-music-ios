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

private final class NotificationObserverBag {
    private var observers: [NSObjectProtocol] = []

    func store(_ list: [NSObjectProtocol]) {
        removeAll()
        observers = list
    }

    func removeAll() {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
    }

    deinit {
        removeAll()
    }
}

@MainActor
final class AudioPlayerManager: ObservableObject {
    static let shared = AudioPlayerManager()

    @Published private(set) var queue: [TrackDto] = []
    @Published private(set) var currentIndex: Int = -1
    @Published private(set) var isPlaying: Bool = false
    @Published private(set) var isLoading: Bool = false
    @Published private(set) var isBuffering: Bool = false
    @Published private(set) var isPlayingFromCache: Bool = false
    let progress = PlaybackProgressStore.shared
    var currentTime: Double { progress.currentTime }
    var bufferedTime: Double { progress.bufferedTime }
    var duration: Double { progress.duration }
    @Published var playMode: PlayMode = .sequence {
        didSet {
            if playMode != .shuffle {
                upcomingShuffleIndex = nil
            }
            if AppSettings.shared.aggressivePrebufferEnabled, let track = currentTrack {
                scheduleNextTrackPrefetchIfReady(for: track)
            }
        }
    }
    @Published private(set) var activeQuality: String = "sq"
    @Published private(set) var activeFormat: String?
    @Published private(set) var lyrics: [LyricLine] = []
    let lyricStore = ActiveLyricStore.shared
    var currentLyricLine: LyricLine? { lyricStore.currentLyricLine }
    var currentLyricIndex: Int? { lyricStore.currentLyricIndex }
    @Published var errorMessage: String?

    var currentTrack: TrackDto? {
        guard currentIndex >= 0 && currentIndex < queue.count else { return nil }
        return queue[currentIndex]
    }

    private typealias StreamCandidate = (url: URL, headers: [String: String], ext: String)

    private let avPlayer: AVPlayer = {
        let p = AVPlayer()
        p.automaticallyWaitsToMinimizeStalling = true
        return p
    }()
    private var player: AVPlayer? {
        avPlayer.currentItem != nil ? avPlayer : nil
    }
    private var timeObserver: Any?
    private var itemStatusObserver: NSKeyValueObservation?
    private var timeControlObserver: NSKeyValueObservation?
    private var loadedRangesObserver: NSKeyValueObservation?
    private let notificationObserverBag = NotificationObserverBag()
    private var isAudioSessionActive: Bool = false

    private var playTask: Task<Void, Never>?
    private var lyricsTask: Task<Void, Never>?
    private var artworkTask: Task<Void, Never>?
    private var cacheSeekTask: Task<Void, Never>?
    private var nextTrackPrefetchTask: Task<Void, Never>?
    private var stallWatchdogTask: Task<Void, Never>?

    private var playbackGeneration: Int = 0
    private var lastBufferedCheckTime: TimeInterval = 0

    private var remainingCandidates: [StreamCandidate] = []
    private var activeStreamCandidate: StreamCandidate?
    private var activeProxySessionId: String?
    private var cachedLocalURLForCurrentTrack: URL?
    private var pendingResumeTime: Double = 0
    private var isSeeking: Bool = false
    private var seekGeneration: Int = 0
    private var prefetchedNextTrackId: String?
    private var upcomingShuffleIndex: Int?
    private var didTriggerNextPrefetchForCurrent: Bool = false
    private var stallRecoveryAttempts: Int = 0
    private var lastProgressAdvanceTime: Double = 0

    private var cachedArtwork: (url: String, artwork: MPMediaItemArtwork)?
    private var lastLyricIndex: Int?

    private init() {
        configureAudioSession()
        setupRemoteCommands()
        observeNotifications()
    }

    private func configureAudioSession() {
        guard !isAudioSessionActive else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default)
            try session.setActive(true)
            isAudioSessionActive = true
        } catch {
            isAudioSessionActive = false
        }
    }

    private func observeNotifications() {
        let didEnd = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let finishedItem = note.object as? AVPlayerItem else { return }
            Task { @MainActor in
                guard let self = self, finishedItem === self.player?.currentItem else { return }
                self.handleTrackEnded()
            }
        }

        let stalled = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemPlaybackStalled,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let stalledItem = note.object as? AVPlayerItem else { return }
            Task { @MainActor in
                guard let self = self, stalledItem === self.player?.currentItem else { return }
                self.handlePlaybackStalled()
            }
        }

        let interruption = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let info = note.userInfo,
                  let typeRaw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: typeRaw) else { return }
            Task { @MainActor in
                if type == .began {
                    self?.isAudioSessionActive = false
                    self?.pause()
                } else if type == .ended,
                          let optRaw = info[AVAudioSessionInterruptionOptionKey] as? UInt,
                          AVAudioSession.InterruptionOptions(rawValue: optRaw).contains(.shouldResume) {
                    self?.resume()
                }
            }
        }

        let routeChange = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let info = note.userInfo,
                  let reasonRaw = info[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: reasonRaw),
                  reason == .oldDeviceUnavailable else { return }
            Task { @MainActor in
                self?.pause()
            }
        }

        notificationObserverBag.store([didEnd, stalled, interruption, routeChange])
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
        upcomingShuffleIndex = nil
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
        upcomingShuffleIndex = nil
        currentIndex = index
        startCurrentTrack()
    }

    func playNext(track: TrackDto) {
        if queue.isEmpty {
            play(track: track)
            return
        }
        upcomingShuffleIndex = nil
        let insertAt = min(currentIndex + 1, queue.count)
        queue.insert(track, at: insertAt)
        prefetchedNextTrackId = nil
        didTriggerNextPrefetchForCurrent = false
        if AppSettings.shared.aggressivePrebufferEnabled, let cur = currentTrack {
            scheduleNextTrackPrefetchIfReady(for: cur)
        }
    }

    func enqueue(track: TrackDto) {
        if queue.isEmpty {
            play(track: track)
            return
        }
        if !queue.contains(where: { $0.id == track.id }) {
            queue.append(track)
            if queue.count == 2 && AppSettings.shared.aggressivePrebufferEnabled, let cur = currentTrack {
                didTriggerNextPrefetchForCurrent = false
                scheduleNextTrackPrefetchIfReady(for: cur)
            }
        }
    }

    func removeFromQueue(at offsets: IndexSet) {
        upcomingShuffleIndex = nil
        prefetchedNextTrackId = nil
        didTriggerNextPrefetchForCurrent = false
        let currentId = currentTrack?.id
        queue.remove(atOffsets: offsets)
        if queue.isEmpty {
            stop()
        } else if let cid = currentId, let newIdx = queue.firstIndex(where: { $0.id == cid }) {
            currentIndex = newIdx
        } else {
            currentIndex = min(max(0, currentIndex), queue.count - 1)
            startCurrentTrack()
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
        let resumeAt = currentTime
        startCurrentTrack(qualityOverride: newQuality, resumeAt: resumeAt)
    }

    func togglePlayPause() {
        if isPlaying {
            pause()
        } else {
            resume()
        }
    }

    func pause() {
        stallWatchdogTask?.cancel()
        stallWatchdogTask = nil
        player?.pause()
        isPlaying = false
        updateNowPlayingInfo()
    }

    func resume() {
        guard let track = currentTrack else { return }
        configureAudioSession()
        if player == nil {
            startCurrentTrack(resumeAt: currentTime)
            return
        }
        player?.play()
        isPlaying = true
        updateNowPlayingInfo()
        if player?.timeControlStatus == .waitingToPlayAtSpecifiedRate && !isLoading && !isSeeking {
            startStallWatchdog(for: track, generation: playbackGeneration)
        }
    }

    func stop() {
        playbackGeneration += 1
        playTask?.cancel()
        playTask = nil
        lyricsTask?.cancel()
        lyricsTask = nil
        artworkTask?.cancel()
        artworkTask = nil
        cacheSeekTask?.cancel()
        cacheSeekTask = nil
        nextTrackPrefetchTask?.cancel()
        nextTrackPrefetchTask = nil
        stallWatchdogTask?.cancel()
        stallWatchdogTask = nil
        if let sid = activeProxySessionId {
            activeProxySessionId = nil
            LocalStreamingProxy.shared.cancelSession(id: sid)
        }
        cleanupPlayer()
        avPlayer.replaceCurrentItem(with: nil)
        seekGeneration += 1
        isSeeking = false
        stallRecoveryAttempts = 0
        lastProgressAdvanceTime = 0
        lastBufferedCheckTime = 0
        queue.removeAll()
        currentIndex = -1
        isPlaying = false
        isLoading = false
        isBuffering = false
        isPlayingFromCache = false
        progress.reset()
        lyrics = []
        lyricStore.reset()
        lastLyricIndex = nil
        remainingCandidates = []
        activeStreamCandidate = nil
        cachedLocalURLForCurrentTrack = nil
        pendingResumeTime = 0
        prefetchedNextTrackId = nil
        upcomingShuffleIndex = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    func next() {
        guard !queue.isEmpty else { return }
        if playMode == .shuffle && queue.count > 1 {
            if let preIdx = upcomingShuffleIndex, preIdx >= 0, preIdx < queue.count, preIdx != currentIndex {
                currentIndex = preIdx
            } else {
                var nextIdx = Int.random(in: 0..<queue.count)
                if nextIdx == currentIndex {
                    nextIdx = (currentIndex + 1) % queue.count
                }
                currentIndex = nextIdx
            }
            upcomingShuffleIndex = nil
        } else {
            upcomingShuffleIndex = nil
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
        upcomingShuffleIndex = nil
        if playMode == .shuffle && queue.count > 1 {
            var prevIdx = Int.random(in: 0..<queue.count)
            if prevIdx == currentIndex {
                prevIdx = (currentIndex - 1 + queue.count) % queue.count
            }
            currentIndex = prevIdx
        } else {
            currentIndex = (currentIndex - 1 + queue.count) % queue.count
        }
        startCurrentTrack()
    }

    func seek(to seconds: Double) {
        guard let player = player else { return }
        let clamped = max(0, min(seconds, duration > 0 ? duration : seconds))
        seekGeneration += 1
        let gen = seekGeneration
        stallWatchdogTask?.cancel()
        stallWatchdogTask = nil
        lastProgressAdvanceTime = clamped
        let resolvedSeekBuffer: Double? = isPlayingFromCache
            ? (duration > 0 ? duration : clamped)
            : (clamped > bufferedTime ? clamped : nil)
        progress.update(
            currentTime: clamped,
            bufferedTime: resolvedSeekBuffer
        )
        syncCurrentLyricLine(at: clamped, forceUpdateNowPlaying: true)

        if !isPlayingFromCache,
           let localURL = cachedLocalURLForCurrentTrack,
           let track = currentTrack {
            if let sid = activeProxySessionId {
                activeProxySessionId = nil
                LocalStreamingProxy.shared.cancelSession(id: sid)
            }
            let wasPlaying = isPlaying
            let gen = playbackGeneration
            isPlayingFromCache = true
            pendingResumeTime = clamped
            cacheSeekTask?.cancel()
            cacheSeekTask = Task { [weak self] in
                guard let self = self, !Task.isCancelled, self.playbackGeneration == gen else { return }
                await self.startAVPlayer(with: localURL, headers: [:], track: track, generation: gen, autoPlay: wasPlaying)
            }
            return
        }

        isSeeking = true
        let cm = CMTime(seconds: clamped, preferredTimescale: 600)
        player.seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            Task { @MainActor in
                guard let self = self, self.seekGeneration == gen else { return }
                self.isSeeking = false
                let actualSec = self.player?.currentTime().seconds ?? clamped
                let resolvedSec = (finished && actualSec.isFinite && actualSec >= 0) ? actualSec : clamped
                self.lastProgressAdvanceTime = resolvedSec
                self.progress.update(currentTime: resolvedSec)
                if let item = self.player?.currentItem, let track = self.currentTrack {
                    self.updateBufferedTime(for: item, track: track)
                }
                self.syncCurrentLyricLine(at: resolvedSec, forceUpdateNowPlaying: true)
            }
        }
    }

    private func handleTrackEnded() {
        if playMode == .repeatOne {
            seek(to: 0)
            if !isPlaying {
                resume()
            }
        } else {
            next()
        }
    }

    private func handlePlaybackStalled() {
        guard let track = currentTrack else { return }
        let gen = playbackGeneration
        Task { @MainActor [weak self] in
            await self?.recoverFromStall(for: track, generation: gen)
        }
    }

    private func startStallWatchdog(for track: TrackDto, generation gen: Int) {
        stallWatchdogTask?.cancel()
        let trackId = track.id
        let startTime = currentTime
        stallWatchdogTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 5_500_000_000)
            guard !Task.isCancelled else { return }
            guard let self = self,
                  self.playbackGeneration == gen,
                  self.currentTrack?.id == trackId,
                  self.isPlaying,
                  !self.isLoading,
                  !self.isSeeking,
                  self.player?.timeControlStatus == .waitingToPlayAtSpecifiedRate,
                  abs(self.currentTime - startTime) < 0.25 else {
                return
            }
            await self.recoverFromStall(for: track, generation: gen)
        }
    }

    private func recoverFromStall(for track: TrackDto, generation gen: Int) async {
        guard playbackGeneration == gen, currentTrack?.id == track.id else { return }

        nextTrackPrefetchTask?.cancel()
        nextTrackPrefetchTask = nil

        if !isPlayingFromCache {
            let verifiedCache: URL?
            if let local = cachedLocalURLForCurrentTrack,
               FileManager.default.fileExists(atPath: local.path) {
                verifiedCache = local
            } else {
                verifiedCache = await AudioStreamCache.shared.verifiedCachedFileURLAsync(
                    trackKey: track.effectiveTrackKey,
                    quality: activeQuality
                )
            }
            guard !Task.isCancelled, playbackGeneration == gen, currentTrack?.id == track.id else { return }
            if let cachedURL = verifiedCache {
                if let sid = activeProxySessionId {
                    activeProxySessionId = nil
                    LocalStreamingProxy.shared.cancelSession(id: sid)
                }
                let resumeAt = currentTime > 0.5 ? currentTime : pendingResumeTime
                let wasPlaying = isPlaying
                isPlayingFromCache = true
                pendingResumeTime = resumeAt
                stallRecoveryAttempts = 0
                await startAVPlayer(with: cachedURL, headers: [:], track: track, generation: gen, autoPlay: wasPlaying)
                return
            }
        }

        guard stallRecoveryAttempts < 3 else {
            if isPlaying {
                player?.play()
            }
            return
        }
        stallRecoveryAttempts += 1

        if let sid = activeProxySessionId {
            activeProxySessionId = nil
            LocalStreamingProxy.shared.cancelSession(id: sid)
            if let candidate = activeStreamCandidate {
                pendingResumeTime = currentTime > 0.5 ? currentTime : pendingResumeTime
                await startAVPlayer(with: candidate.url, headers: candidate.headers, track: track, generation: gen, autoPlay: isPlaying)
                return
            }
        }

        if !remainingCandidates.isEmpty {
            let nextCandidate = remainingCandidates.removeFirst()
            activeStreamCandidate = nextCandidate
            pendingResumeTime = currentTime > 0.5 ? currentTime : pendingResumeTime
            await playCandidate(nextCandidate, for: track, generation: gen)
            return
        }

        if isPlaying {
            player?.play()
        }
    }

    private func startCurrentTrack(qualityOverride: String? = nil, resumeAt: Double = 0) {
        guard let track = currentTrack else { return }
        playbackGeneration += 1
        let gen = playbackGeneration
        playTask?.cancel()
        lyricsTask?.cancel()
        lyricsTask = nil
        artworkTask?.cancel()
        artworkTask = nil
        cacheSeekTask?.cancel()
        cacheSeekTask = nil
        nextTrackPrefetchTask?.cancel()
        nextTrackPrefetchTask = nil
        stallWatchdogTask?.cancel()
        stallWatchdogTask = nil
        if let sid = activeProxySessionId {
            activeProxySessionId = nil
            LocalStreamingProxy.shared.cancelSession(id: sid)
        }
        cleanupPlayer()

        errorMessage = nil
        isLoading = true
        isBuffering = false
        isPlaying = false
        isPlayingFromCache = false
        pendingResumeTime = resumeAt
        seekGeneration += 1
        isSeeking = false
        stallRecoveryAttempts = 0
        lastProgressAdvanceTime = resumeAt
        lastBufferedCheckTime = 0
        let rawDur = track.duration ?? 0
        let initialDur = rawDur > 10000 ? rawDur / 1000.0 : rawDur
        progress.reset(currentTime: resumeAt, bufferedTime: resumeAt, duration: initialDur)
        lyrics = []
        lyricStore.reset()
        lastLyricIndex = nil
        remainingCandidates = []
        activeStreamCandidate = nil
        cachedLocalURLForCurrentTrack = nil
        didTriggerNextPrefetchForCurrent = false
        prefetchedNextTrackId = nil

        let desiredQuality = qualityOverride ?? AppSettings.shared.preferredPlayQuality
        activeQuality = desiredQuality
        activeFormat = nil
        updateNowPlayingInfo()

        playTask = Task { [weak self] in
            guard let self = self else { return }
            await self.loadAndPlay(track: track, quality: desiredQuality, generation: gen)
        }
    }

    private func loadAndPlay(track: TrackDto, quality: String, generation gen: Int) async {
        // Fetch lyrics & record history concurrently
        lyricsTask?.cancel()
        lyricsTask = Task { [weak self] in
            await self?.fetchLyricsForTrack(track, generation: gen)
        }
        Task { try? await APIClient.shared.recordPlayHistory(track: track) }

        guard !Task.isCancelled, playbackGeneration == gen else { return }

        if let local = DownloadManager.shared.verifiedLocalFile(for: track) {
            let localURL = DownloadManager.shared.fileURL(for: local)
            activeQuality = local.quality
            activeFormat = local.format
            isPlayingFromCache = true
            await startAVPlayer(with: localURL, headers: [:], track: track, generation: gen)
            return
        }

        if let cachedURL = await AudioStreamCache.shared.verifiedCachedFileURLAsync(trackKey: track.effectiveTrackKey, quality: quality) {
            guard !Task.isCancelled, playbackGeneration == gen else { return }
            let ext = cachedURL.pathExtension
            if !ext.isEmpty { activeFormat = ext }
            isPlayingFromCache = true
            await startAVPlayer(with: cachedURL, headers: [:], track: track, generation: gen)
            return
        }

        guard !Task.isCancelled, playbackGeneration == gen else { return }

        if let rawUrlStr = track.url, rawUrlStr.hasPrefix("file://"), let fileURL = URL(string: rawUrlStr) {
            isPlayingFromCache = true
            await startAVPlayer(with: fileURL, headers: [:], track: track, generation: gen)
            return
        }

        let platform = track.platform ?? "netease"
        let songId = track.effectiveSongId
        var candidates: [StreamCandidate] = []
        var inferredExt = inferAudioExtension(format: nil, filename: nil, quality: quality)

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
                guard playbackGeneration == gen else { return }

                if let q = resolved.quality, !q.isEmpty {
                    activeQuality = q
                }
                activeFormat = resolved.format
                inferredExt = inferAudioExtension(format: resolved.format, filename: resolved.filename, quality: activeQuality)

                if let cachedResolved = await AudioStreamCache.shared.verifiedCachedFileURLAsync(trackKey: track.effectiveTrackKey, quality: activeQuality) {
                    guard !Task.isCancelled, playbackGeneration == gen else { return }
                    isPlayingFromCache = true
                    await startAVPlayer(with: cachedResolved, headers: [:], track: track, generation: gen)
                    return
                }
                guard !Task.isCancelled, playbackGeneration == gen else { return }

                if let directStr = resolved.url, let directURL = URL(string: directStr) {
                    candidates.append((directURL, StreamHeaders.upstreamHTTPHeaders(for: directStr), inferredExt))
                }
                for backup in resolved.backupUrls ?? [] {
                    if let bURL = URL(string: backup) {
                        candidates.append((bURL, StreamHeaders.upstreamHTTPHeaders(for: backup), inferredExt))
                    }
                }
                if let pToken = resolved.playbackToken, !pToken.isEmpty {
                    let base = await APIClient.shared.currentBaseURL()
                    guard !Task.isCancelled, playbackGeneration == gen else { return }
                    if let proxyURL = StreamHeaders.buildDownloadProxyURL(
                        baseURL: base,
                        token: pToken,
                        filename: resolved.filename,
                        inline: true,
                        embedTags: false,
                        trackKey: track.effectiveTrackKey
                    ) {
                        var proxyHeaders = await APIClient.shared.signedHeadersForURL(proxyURL, method: "GET")
                        guard !Task.isCancelled, playbackGeneration == gen else { return }
                        if let cookie = CookieStore.shared.cookieHeader(for: proxyURL) {
                            proxyHeaders["Cookie"] = cookie
                        }
                        candidates.append((proxyURL, proxyHeaders, inferredExt))
                    }
                }
            } catch is CancellationError {
                return
            } catch {
                guard playbackGeneration == gen else { return }
                if let fallbackUrlStr = track.url, let url = URL(string: fallbackUrlStr) {
                    candidates.append((url, StreamHeaders.upstreamHTTPHeaders(for: fallbackUrlStr), inferredExt))
                } else {
                    isLoading = false
                    errorMessage = error.localizedDescription
                    return
                }
            }
        } else if let direct = track.url, let directURL = URL(string: direct) {
            candidates.append((directURL, StreamHeaders.upstreamHTTPHeaders(for: direct), inferredExt))
        }

        guard playbackGeneration == gen, !Task.isCancelled else { return }

        guard !candidates.isEmpty else {
            isLoading = false
            errorMessage = L10n.t("未找到可用的播放地址", "再生可能なURLが見つかりません")
            return
        }

        let first = candidates[0]
        remainingCandidates = Array(candidates.dropFirst())
        activeStreamCandidate = first
        await playCandidate(first, for: track, generation: gen)
    }

    private func playCandidate(_ candidate: StreamCandidate, for track: TrackDto, generation gen: Int) async {
        guard playbackGeneration == gen, !Task.isCancelled else { return }
        if let sid = activeProxySessionId {
            activeProxySessionId = nil
            LocalStreamingProxy.shared.cancelSession(id: sid)
        }
        cachedLocalURLForCurrentTrack = nil

        if AppSettings.shared.aggressivePrebufferEnabled {
            let trackId = track.id
            let proxyResult = await LocalStreamingProxy.shared.startSession(
                remoteURL: candidate.url,
                headers: candidate.headers,
                trackKey: track.effectiveTrackKey,
                quality: activeQuality,
                ext: candidate.ext,
                onProgress: { [weak self] downloaded, total in
                    Task { @MainActor [weak self] in
                        guard let self = self, self.playbackGeneration == gen, self.currentTrack?.id == trackId, total > 0 else { return }
                        let pct = min(1.0, max(0.0, Double(downloaded) / Double(total)))
                        self.progress.update(cacheDownloadProgress: pct)
                    }
                },
                onCached: { [weak self] finalURL in
                    Task { @MainActor [weak self] in
                        guard let self = self, self.playbackGeneration == gen, self.currentTrack?.id == trackId else { return }
                        self.cachedLocalURLForCurrentTrack = finalURL
                        self.progress.update(cacheDownloadProgress: 1.0)
                        if !self.didTriggerNextPrefetchForCurrent {
                            self.scheduleNextTrackPrefetchIfReady(for: track)
                        }
                    }
                }
            )

            if Task.isCancelled || playbackGeneration != gen || currentTrack?.id != track.id {
                if let sid = proxyResult?.sessionId {
                    LocalStreamingProxy.shared.cancelSession(id: sid)
                }
                return
            }

            if let proxy = proxyResult {
                activeProxySessionId = proxy.sessionId
                await startAVPlayer(with: proxy.localURL, headers: [:], track: track, generation: gen)
                return
            }
        }

        await startAVPlayer(with: candidate.url, headers: candidate.headers, track: track, generation: gen)
    }

    private func startAVPlayer(
        with url: URL,
        headers: [String: String],
        track: TrackDto,
        generation gen: Int? = nil,
        autoPlay: Bool = true
    ) async {
        let activeGen = gen ?? playbackGeneration
        guard playbackGeneration == activeGen, !Task.isCancelled else { return }
        configureAudioSession()
        var options: [String: Any] = [:]
        if url.isFileURL {
            options[AVURLAssetPreferPreciseDurationAndTimingKey] = true
        }
        if !headers.isEmpty {
            options["AVURLAssetHTTPHeaderFieldsKey"] = headers
        }
        let asset = AVURLAsset(url: url, options: options.isEmpty ? nil : options)
        await startAVPlayer(withAsset: asset, track: track, generation: activeGen, autoPlay: autoPlay)
    }

    private func startAVPlayer(
        withAsset asset: AVURLAsset,
        track: TrackDto,
        generation gen: Int? = nil,
        autoPlay: Bool = true
    ) async {
        let activeGen = gen ?? playbackGeneration
        guard playbackGeneration == activeGen, !Task.isCancelled else { return }
        cleanupPlayer()
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = asset.url.isFileURL ? 0 : 30
        item.canUseNetworkResourcesForLiveStreamingWhilePaused = true

        avPlayer.replaceCurrentItem(with: item)
        let activePlayer = avPlayer
        lastBufferedCheckTime = 0

        if isPlayingFromCache && duration > 0 {
            progress.update(bufferedTime: duration, cacheDownloadProgress: 1.0)
        }

        itemStatusObserver = item.observe(\.status, options: [.new, .initial]) { [weak self] observedItem, _ in
            Task { @MainActor in
                guard let self = self,
                      self.playbackGeneration == activeGen,
                      self.avPlayer.currentItem === observedItem else { return }
                switch observedItem.status {
                case .readyToPlay:
                    self.isLoading = false
                    let durSec = observedItem.duration.seconds
                    if durSec.isFinite && durSec > 0 {
                        self.progress.update(duration: durSec)
                    }
                    if self.isPlayingFromCache {
                        self.progress.update(bufferedTime: self.duration, cacheDownloadProgress: 1.0)
                    } else {
                        self.updateBufferedTime(for: observedItem, track: track)
                    }
                    if self.pendingResumeTime > 0.5 {
                        let target = self.pendingResumeTime
                        self.pendingResumeTime = 0
                        self.seek(to: target)
                    }
                    self.updateNowPlayingInfo()
                    self.schedulePrebuffering(for: track, quality: self.activeQuality)

                case .failed:
                    if let sid = self.activeProxySessionId {
                        self.activeProxySessionId = nil
                        LocalStreamingProxy.shared.cancelSession(id: sid)
                    }
                    if !self.remainingCandidates.isEmpty, self.currentTrack?.id == track.id {
                        let nextCandidate = self.remainingCandidates.removeFirst()
                        self.activeStreamCandidate = nextCandidate
                        self.pendingResumeTime = self.currentTime > 0.5 ? self.currentTime : self.pendingResumeTime
                        await self.playCandidate(nextCandidate, for: track, generation: activeGen)
                        return
                    }
                    let songId = track.effectiveSongId
                    let plat = track.platform ?? "netease"
                    let qual = self.activeQuality
                    Task {
                        await APIClient.shared.invalidateResolvedMusic(platform: plat, songId: songId, quality: qual)
                    }
                    self.isLoading = false
                    self.isBuffering = false
                    self.isPlaying = false
                    self.errorMessage = observedItem.error?.localizedDescription ?? L10n.t("播放失败", "再生に失敗しました")

                case .unknown:
                    break
                @unknown default:
                    break
                }
            }
        }

        timeControlObserver = activePlayer.observe(\.timeControlStatus, options: [.new, .initial]) { [weak self] observedPlayer, _ in
            Task { @MainActor in
                guard let self = self,
                      self.playbackGeneration == activeGen,
                      self.avPlayer === observedPlayer else { return }
                let status = observedPlayer.timeControlStatus
                let waiting = status == .waitingToPlayAtSpecifiedRate
                if self.isBuffering != waiting {
                    self.isBuffering = waiting
                    self.updateNowPlayingInfo()
                }
                if waiting && self.isPlaying && !self.isLoading && !self.isSeeking {
                    self.startStallWatchdog(for: track, generation: activeGen)
                } else if status == .playing {
                    self.stallWatchdogTask?.cancel()
                    self.stallWatchdogTask = nil
                }
            }
        }

        loadedRangesObserver = item.observe(\.loadedTimeRanges, options: [.new]) { [weak self] observedItem, _ in
            Task { @MainActor in
                guard let self = self,
                      self.playbackGeneration == activeGen,
                      self.avPlayer.currentItem === observedItem else { return }
                self.updateBufferedTime(for: observedItem, track: track)
            }
        }

        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserver = activePlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] cmTime in
            Task { @MainActor in
                guard let self = self,
                      self.playbackGeneration == activeGen,
                      let currentItem = self.avPlayer.currentItem else { return }
                let sec = cmTime.seconds
                let dur = currentItem.duration.seconds
                let resolvedDur: Double? = (dur.isFinite && dur > 0) ? dur : nil

                if !self.isSeeking && sec.isFinite && sec >= 0 {
                    self.progress.update(currentTime: sec, duration: resolvedDur)
                    if self.isPlaying && !self.isBuffering && abs(sec - self.lastProgressAdvanceTime) >= 1.5 {
                        self.stallRecoveryAttempts = 0
                        self.lastProgressAdvanceTime = sec
                    }
                    self.syncCurrentLyricLine(at: sec)
                } else if let resolvedDur = resolvedDur {
                    self.progress.update(duration: resolvedDur)
                }

                if !(self.isPlayingFromCache && self.didTriggerNextPrefetchForCurrent) {
                    let nowTs = Date().timeIntervalSinceReferenceDate
                    if nowTs - self.lastBufferedCheckTime >= 1.0 {
                        self.lastBufferedCheckTime = nowTs
                        self.updateBufferedTime(for: currentItem, track: track)
                    }
                }
            }
        }

        if autoPlay {
            activePlayer.play()
            isPlaying = true
        } else {
            activePlayer.pause()
            isPlaying = false
        }
        updateNowPlayingInfo()

        artworkTask?.cancel()
        let coverURL = track.cover
        artworkTask = Task { [weak self] in
            await self?.fetchArtworkForNowPlaying(coverURLString: coverURL, generation: activeGen)
        }
    }

    private func updateBufferedTime(for item: AVPlayerItem, track: TrackDto) {
        if isPlayingFromCache {
            progress.update(
                bufferedTime: duration > 0 ? duration : currentTime,
                cacheDownloadProgress: 1.0
            )
            if !didTriggerNextPrefetchForCurrent {
                scheduleNextTrackPrefetchIfReady(for: track)
            }
            return
        }

        let now = currentTime
        let sortedRanges = item.loadedTimeRanges
            .map { $0.timeRangeValue }
            .compactMap { range -> (start: Double, end: Double)? in
                let start = range.start.seconds
                let len = range.duration.seconds
                guard start.isFinite, len.isFinite, len > 0 else { return nil }
                return (start, start + len)
            }
            .sorted { $0.start < $1.start }

        var contiguousEnd = now
        var matched = false
        for range in sortedRanges {
            if !matched {
                if range.start <= now + 0.35 && range.end > now {
                    contiguousEnd = max(now, range.end)
                    matched = true
                }
            } else if range.start <= contiguousEnd + 0.35 {
                contiguousEnd = max(contiguousEnd, range.end)
            } else {
                break
            }
        }

        let resolvedBuffered = min(duration > 0 ? duration : contiguousEnd, max(now, contiguousEnd))
        progress.update(bufferedTime: resolvedBuffered)

        if !didTriggerNextPrefetchForCurrent &&
            !isBuffering &&
            (resolvedBuffered - now >= 25 || (duration > 0 && resolvedBuffered >= duration - 3)) {
            scheduleNextTrackPrefetchIfReady(for: track)
        }
    }

    private func schedulePrebuffering(for track: TrackDto, quality: String) {
        guard AppSettings.shared.aggressivePrebufferEnabled else { return }

        if isPlayingFromCache || cachedLocalURLForCurrentTrack != nil {
            scheduleNextTrackPrefetchIfReady(for: track)
        }
    }

    private func scheduleNextTrackPrefetchIfReady(for track: TrackDto) {
        guard AppSettings.shared.aggressivePrebufferEnabled else { return }
        guard playMode != .repeatOne, queue.count > 1 else { return }

        didTriggerNextPrefetchForCurrent = true

        let nextIdx: Int
        if playMode == .shuffle {
            if let existing = upcomingShuffleIndex, existing >= 0, existing < queue.count, existing != currentIndex {
                nextIdx = existing
            } else {
                var candidate = Int.random(in: 0..<queue.count)
                if candidate == currentIndex {
                    candidate = (currentIndex + 1) % queue.count
                }
                upcomingShuffleIndex = candidate
                nextIdx = candidate
            }
        } else {
            nextIdx = (currentIndex + 1) % queue.count
        }

        let nextTrack = queue[nextIdx]
        guard nextTrack.id != track.id, prefetchedNextTrackId != nextTrack.id else { return }
        prefetchedNextTrackId = nextTrack.id

        let targetQuality = AppSettings.shared.preferredPlayQuality
        if DownloadManager.shared.localFile(for: nextTrack) != nil { return }
        if AudioStreamCache.shared.cachedFileURL(trackKey: nextTrack.effectiveTrackKey, quality: targetQuality) != nil { return }

        let gen = playbackGeneration
        nextTrackPrefetchTask?.cancel()
        nextTrackPrefetchTask = Task { [weak self] in
            let platform = nextTrack.platform ?? "netease"
            let songId = nextTrack.effectiveSongId
            guard !songId.isEmpty else { return }
            do {
                let resolved = try await APIClient.shared.resolveMusic(
                    MusicResolveRequest(
                        platform: platform,
                        songId: songId,
                        quality: targetQuality,
                        mediaMid: nextTrack.mediaMid,
                        title: nextTrack.title,
                        author: nextTrack.author ?? nextTrack.displayArtist,
                        artist: nextTrack.displayArtist,
                        album: nextTrack.album,
                        cover: nextTrack.cover,
                        lyrics: nil,
                        nameFmt: nil,
                        format: nil,
                        forPlay: true,
                        prefetch: true
                    )
                )
                guard let self = self, !Task.isCancelled, self.playbackGeneration == gen else { return }
                let resolvedQuality = (resolved.quality?.isEmpty == false ? resolved.quality! : targetQuality)
                let ext = self.inferAudioExtension(format: resolved.format, filename: resolved.filename, quality: resolvedQuality)

                if AudioStreamCache.shared.cachedFileURL(trackKey: nextTrack.effectiveTrackKey, quality: resolvedQuality) != nil {
                    return
                }

                var prefetchURL: URL?
                var prefetchHeaders: [String: String] = [:]
                if let directStr = resolved.url, let directURL = URL(string: directStr) {
                    prefetchURL = directURL
                    prefetchHeaders = StreamHeaders.upstreamHTTPHeaders(for: directStr)
                } else if let firstBackup = resolved.backupUrls?.first, let bURL = URL(string: firstBackup) {
                    prefetchURL = bURL
                    prefetchHeaders = StreamHeaders.upstreamHTTPHeaders(for: firstBackup)
                } else if let pToken = resolved.playbackToken, !pToken.isEmpty {
                    let base = await APIClient.shared.currentBaseURL()
                    guard !Task.isCancelled, self.playbackGeneration == gen else { return }
                    if let proxyURL = StreamHeaders.buildDownloadProxyURL(
                        baseURL: base,
                        token: pToken,
                        filename: resolved.filename,
                        inline: true,
                        embedTags: false,
                        trackKey: nextTrack.effectiveTrackKey
                    ) {
                        prefetchURL = proxyURL
                        prefetchHeaders = await APIClient.shared.signedHeadersForURL(proxyURL, method: "GET")
                        guard !Task.isCancelled, self.playbackGeneration == gen else { return }
                        if let cookie = CookieStore.shared.cookieHeader(for: proxyURL) {
                            prefetchHeaders["Cookie"] = cookie
                        }
                    }
                }

                guard let finalURL = prefetchURL, !Task.isCancelled, self.playbackGeneration == gen else { return }
                _ = await AudioStreamCache.shared.prefetch(
                    url: finalURL,
                    headers: prefetchHeaders,
                    trackKey: nextTrack.effectiveTrackKey,
                    quality: resolvedQuality,
                    ext: ext
                )
            } catch {
                // Silent prefetch failure
            }
        }
    }

    private func inferAudioExtension(format: String?, filename: String?, quality: String?) -> String {
        if let f = format?.lowercased(), !f.isEmpty {
            return ["flac", "mp3", "m4a", "ogg", "wav", "aac"].contains(f) ? f : "flac"
        }
        if let name = filename?.lowercased() {
            for ext in ["flac", "mp3", "m4a", "ogg", "wav", "aac"] {
                if name.hasSuffix(".\(ext)") { return ext }
            }
        }
        if let q = quality?.lowercased(), ["hires", "sq", "master", "jymaster", "atmos"].contains(q) {
            return "flac"
        }
        return "mp3"
    }

    private func cleanupPlayer() {
        stallWatchdogTask?.cancel()
        stallWatchdogTask = nil
        if let observer = timeObserver {
            avPlayer.removeTimeObserver(observer)
        }
        timeObserver = nil
        itemStatusObserver?.invalidate()
        itemStatusObserver = nil
        timeControlObserver?.invalidate()
        timeControlObserver = nil
        loadedRangesObserver?.invalidate()
        loadedRangesObserver = nil
        avPlayer.pause()
    }

    private func fetchLyricsForTrack(_ track: TrackDto, generation gen: Int) async {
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
            guard !Task.isCancelled, playbackGeneration == gen, currentTrack?.id == track.id else { return }
            lyrics = LyricsParser.parse(lyric: data.lyrics, translation: data.tlyric, roma: data.romalrc, yrc: data.yrc)
            lastLyricIndex = nil
            syncCurrentLyricLine(at: currentTime, forceUpdateNowPlaying: true)
        } catch {
            // Ignore lyric fetch failure
        }
    }

    func refreshNowPlayingInfo() {
        updateNowPlayingInfo()
    }

    private func syncCurrentLyricLine(at time: Double, forceUpdateNowPlaying: Bool = false) {
        let idx = LyricsParser.activeIndex(in: lyrics, at: time)
        let lineChanged = (idx != lastLyricIndex)
        if lineChanged || forceUpdateNowPlaying {
            lastLyricIndex = idx
            let line = idx.flatMap { i in i < lyrics.count ? lyrics[i] : nil }
            lyricStore.update(index: idx, line: line)
            if forceUpdateNowPlaying || (lineChanged && AppSettings.shared.lockScreenLyricsEnabled) {
                updateNowPlayingInfo()
            }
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

        let effectiveRate: Double = (isPlaying && !isBuffering) ? 1.0 : 0.0
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: displayTitle,
            MPMediaItemPropertyArtist: displayArtist,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: effectiveRate
        ]
        if let album = displayAlbum, !album.isEmpty {
            info[MPMediaItemPropertyAlbumTitle] = album
        }
        if duration > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = duration
        }
        if let cover = track.cover, let cached = cachedArtwork, cached.url == cover {
            info[MPMediaItemPropertyArtwork] = cached.artwork
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func fetchArtworkForNowPlaying(coverURLString: String?, generation gen: Int) async {
        guard let urlStr = coverURLString, !urlStr.isEmpty else { return }
        guard !Task.isCancelled, playbackGeneration == gen else { return }
        if cachedArtwork?.url == urlStr {
            updateNowPlayingInfo()
            return
        }
        if let image = await ImageCache.shared.loadImage(urlString: urlStr, targetPointSize: 300, scale: 2.0) {
            guard !Task.isCancelled, playbackGeneration == gen else { return }
            let art = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
            cachedArtwork = (urlStr, art)
            if currentTrack?.cover == urlStr {
                updateNowPlayingInfo()
            }
        }
    }
}
