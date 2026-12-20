import Foundation

@MainActor
final class PlaybackProgressStore: ObservableObject {
    static let shared = PlaybackProgressStore()

    private(set) var currentTime: Double = 0
    private(set) var bufferedTime: Double = 0
    private(set) var duration: Double = 0
    private(set) var cacheDownloadProgress: Double = 0

    private init() {}

    func update(
        currentTime newTime: Double? = nil,
        bufferedTime newBuffered: Double? = nil,
        duration newDuration: Double? = nil,
        cacheDownloadProgress newCacheProgress: Double? = nil
    ) {
        var nextTime = currentTime
        var nextDuration = duration
        var nextBuffered = bufferedTime
        var nextCacheProgress = cacheDownloadProgress
        var changed = false

        if let d = newDuration, d.isFinite {
            let clamped = max(0, d)
            if (clamped == 0 && duration != 0) || abs(clamped - duration) >= 0.1 {
                nextDuration = clamped
                changed = true
            }
        }

        let effectiveDuration = nextDuration

        if let t = newTime, t.isFinite {
            let clamped = max(0, t)
            let atEnd = effectiveDuration > 0 && clamped >= effectiveDuration && currentTime < effectiveDuration
            if (clamped == 0 && currentTime != 0) || atEnd || abs(clamped - currentTime) >= 0.05 {
                nextTime = clamped
                changed = true
            }
        }

        if let b = newBuffered, b.isFinite {
            let clamped = max(0, b)
            let atEnd = effectiveDuration > 0 && clamped >= effectiveDuration && bufferedTime < effectiveDuration
            if (clamped == 0 && bufferedTime != 0) || atEnd || abs(clamped - bufferedTime) >= 0.15 {
                nextBuffered = clamped
                changed = true
            }
        }

        if let p = newCacheProgress, p.isFinite {
            let clamped = min(1.0, max(0.0, p))
            let atBoundary = (clamped == 0 && cacheDownloadProgress != 0) || (clamped >= 1.0 && cacheDownloadProgress < 1.0)
            if atBoundary || abs(clamped - cacheDownloadProgress) >= 0.02 {
                nextCacheProgress = clamped
                changed = true
            }
        }

        guard changed else { return }
        objectWillChange.send()
        currentTime = nextTime
        duration = nextDuration
        bufferedTime = nextBuffered
        cacheDownloadProgress = nextCacheProgress
    }

    func reset(currentTime newTime: Double = 0, bufferedTime newBuffered: Double = 0, duration newDuration: Double = 0) {
        let ct = newTime.isFinite ? max(0, newTime) : 0
        let bt = newBuffered.isFinite ? max(0, newBuffered) : 0
        let dt = newDuration.isFinite ? max(0, newDuration) : 0
        guard currentTime != ct || bufferedTime != bt || duration != dt || cacheDownloadProgress != 0 else {
            return
        }
        objectWillChange.send()
        currentTime = ct
        bufferedTime = bt
        duration = dt
        cacheDownloadProgress = 0
    }
}

@MainActor
final class ActiveLyricStore: ObservableObject {
    static let shared = ActiveLyricStore()

    private(set) var currentLyricIndex: Int?
    private(set) var currentLyricLine: LyricLine?

    private init() {}

    func update(index: Int?, line: LyricLine?) {
        guard currentLyricIndex != index || currentLyricLine != line else {
            return
        }
        objectWillChange.send()
        currentLyricIndex = index
        currentLyricLine = line
    }

    func reset() {
        guard currentLyricIndex != nil || currentLyricLine != nil else {
            return
        }
        objectWillChange.send()
        currentLyricIndex = nil
        currentLyricLine = nil
    }
}
