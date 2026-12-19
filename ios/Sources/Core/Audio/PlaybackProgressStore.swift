import Foundation

@MainActor
final class PlaybackProgressStore: ObservableObject {
    static let shared = PlaybackProgressStore()

    @Published private(set) var currentTime: Double = 0
    @Published private(set) var bufferedTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var cacheDownloadProgress: Double = 0

    private init() {}

    func update(
        currentTime newTime: Double? = nil,
        bufferedTime newBuffered: Double? = nil,
        duration newDuration: Double? = nil,
        cacheDownloadProgress newCacheProgress: Double? = nil
    ) {
        if let t = newTime, t.isFinite {
            let clamped = max(0, t)
            if (clamped == 0 && currentTime != 0) || abs(clamped - currentTime) >= 0.05 {
                currentTime = clamped
            }
        }
        if let d = newDuration, d.isFinite {
            let clamped = max(0, d)
            if (clamped == 0 && duration != 0) || abs(clamped - duration) >= 0.1 {
                duration = clamped
            }
        }
        if let b = newBuffered, b.isFinite {
            let clamped = max(0, b)
            let dur = newDuration ?? duration
            let atEnd = dur > 0 && clamped >= dur && bufferedTime < dur
            if (clamped == 0 && bufferedTime != 0) || atEnd || abs(clamped - bufferedTime) >= 0.15 {
                bufferedTime = clamped
            }
        }
        if let p = newCacheProgress, p.isFinite {
            let clamped = min(1.0, max(0.0, p))
            let atBoundary = (clamped == 0 && cacheDownloadProgress != 0) || (clamped >= 1.0 && cacheDownloadProgress < 1.0)
            if atBoundary || abs(clamped - cacheDownloadProgress) >= 0.02 {
                cacheDownloadProgress = clamped
            }
        }
    }

    func reset(currentTime newTime: Double = 0, bufferedTime newBuffered: Double = 0, duration newDuration: Double = 0) {
        let ct = newTime.isFinite ? max(0, newTime) : 0
        let bt = newBuffered.isFinite ? max(0, newBuffered) : 0
        let dt = newDuration.isFinite ? max(0, newDuration) : 0
        if currentTime != ct { currentTime = ct }
        if bufferedTime != bt { bufferedTime = bt }
        if duration != dt { duration = dt }
        if cacheDownloadProgress != 0 { cacheDownloadProgress = 0 }
    }
}

@MainActor
final class ActiveLyricStore: ObservableObject {
    static let shared = ActiveLyricStore()

    @Published private(set) var currentLyricIndex: Int?
    @Published private(set) var currentLyricLine: LyricLine?

    private init() {}

    func update(index: Int?, line: LyricLine?) {
        if currentLyricIndex != index {
            currentLyricIndex = index
        }
        if currentLyricLine != line {
            currentLyricLine = line
        }
    }

    func reset() {
        if currentLyricIndex != nil {
            currentLyricIndex = nil
        }
        if currentLyricLine != nil {
            currentLyricLine = nil
        }
    }
}
