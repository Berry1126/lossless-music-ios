import Foundation

struct LyricLine: Identifiable, Equatable {
    let id = UUID()
    let time: Double
    let text: String
    var translation: String?
}

enum LyricsParser {
    private static let tagRegex = try? NSRegularExpression(pattern: #"\[(\d{1,3}):(\d{2})(?:[.:](\d{1,6}))?\]"#)
    private static let offsetRegex = try? NSRegularExpression(pattern: #"^\[offset:\s*([+-]?\d+)\s*\]$"#, options: [.caseInsensitive])
    private static let yrcTagRegex = try? NSRegularExpression(pattern: #"\(\d+,\d+,\d+\)|\[\d+,\d+\]"#)

    static func parse(lyric: String?, translation: String? = nil, roma: String? = nil, yrc: String? = nil) -> [LyricLine] {
        var mainLines = parseLRC(lyric)
        if mainLines.isEmpty, let yrc = yrc, !yrc.isEmpty {
            mainLines = parseYRCFallback(yrc)
        }
        if mainLines.isEmpty {
            return []
        }

        let transLines = parseLRC(translation).filter { isMeaningfulSecondaryText($0.text) }
        let romaLines = parseLRC(roma).filter { isMeaningfulSecondaryText($0.text) }
        let secondary = !transLines.isEmpty ? transLines : romaLines

        if !secondary.isEmpty {
            // Both mainLines and secondary are sorted by time; match nearest within 0.35s in O(N + M).
            var secIdx = 0
            for i in mainLines.indices {
                let t = mainLines[i].time
                while secIdx + 1 < secondary.count &&
                      abs(secondary[secIdx + 1].time - t) <= abs(secondary[secIdx].time - t) {
                    secIdx += 1
                }
                let candidate = secondary[secIdx]
                if abs(candidate.time - t) <= 0.35 {
                    let trimmedTrans = candidate.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if isMeaningfulSecondaryText(trimmedTrans) {
                        mainLines[i].translation = trimmedTrans
                    }
                }
            }
        }
        return mainLines
    }

    private static func isMeaningfulSecondaryText(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed != "//" && trimmed != "/"
    }

    static func parseLRC(_ raw: String?) -> [LyricLine] {
        guard let raw = raw?.replacingOccurrences(of: "\u{FEFF}", with: ""),
              !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let regex = tagRegex else {
            return []
        }

        var result: [LyricLine] = []
        var offsetSeconds: Double = 0
        let lines = raw.components(separatedBy: .newlines)

        for line in lines {
            let trimmedLine = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedLine.isEmpty else { continue }

            let ns = trimmedLine as NSString
            let fullRange = NSRange(location: 0, length: ns.length)

            if let offsetRegex = offsetRegex,
               let offsetMatch = offsetRegex.firstMatch(in: trimmedLine, range: fullRange),
               offsetMatch.numberOfRanges > 1 {
                let rawMs = Double(ns.substring(with: offsetMatch.range(at: 1))) ?? 0
                let clampedMs = max(-30_000, min(30_000, rawMs))
                offsetSeconds = clampedMs / 1000.0
                continue
            }

            let allMatches = regex.matches(in: trimmedLine, range: fullRange)
            guard !allMatches.isEmpty else { continue }

            // Collect only leading consecutive timestamp tags (allowing whitespace between tags)
            // so bracketed text later in a lyric line does not truncate the line.
            var leadingMatches: [NSTextCheckingResult] = []
            var cursor = 0
            for m in allMatches {
                if m.range.location > cursor {
                    let gap = ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
                    if !gap.trimmingCharacters(in: .whitespaces).isEmpty {
                        break
                    }
                }
                leadingMatches.append(m)
                cursor = m.range.location + m.range.length
            }
            guard !leadingMatches.isEmpty else { continue }

            let lyricText = ns.substring(from: cursor).trimmingCharacters(in: .whitespacesAndNewlines)
            if lyricText.isEmpty { continue }

            for m in leadingMatches {
                let minStr = ns.substring(with: m.range(at: 1))
                let secStr = ns.substring(with: m.range(at: 2))
                let msRange = m.range(at: 3)
                let min = Double(minStr) ?? 0
                let sec = Double(secStr) ?? 0
                var frac = 0.0
                if msRange.location != NSNotFound {
                    let fracStr = ns.substring(with: msRange)
                    let val = Double(fracStr) ?? 0
                    var divisor = 1.0
                    for _ in 0..<fracStr.count { divisor *= 10.0 }
                    frac = val / divisor
                }
                let rawTime = min * 60.0 + sec + frac
                result.append(LyricLine(time: max(0, rawTime - offsetSeconds), text: lyricText, translation: nil))
            }
        }

        let sorted = result.sorted { $0.time < $1.time }
        guard sorted.count > 1 else { return sorted }

        var deduped: [LyricLine] = []
        deduped.reserveCapacity(sorted.count)
        for line in sorted {
            if let prev = deduped.last,
               abs(prev.time - line.time) < 0.001,
               prev.text == line.text {
                continue
            }
            deduped.append(line)
        }
        return deduped
    }

    private static func parseYRCFallback(_ raw: String) -> [LyricLine] {
        guard let yrcRegex = yrcTagRegex else { return [] }
        let normalized = raw.replacingOccurrences(of: "\u{FEFF}", with: "")
        var linesOut: [LyricLine] = []
        var fallbackTime = 0.0

        for line in normalized.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix("{") { continue }

            var lineTime = fallbackTime
            if trimmed.hasPrefix("[") {
                let parts = trimmed.dropFirst().split(separator: ",", maxSplits: 1)
                if let ms = parts.first.flatMap({ Double($0) }), ms.isFinite {
                    lineTime = max(0, ms / 1000.0)
                }
            }
            let ns = trimmed as NSString
            let cleaned = yrcRegex.stringByReplacingMatches(in: trimmed, range: NSRange(location: 0, length: ns.length), withTemplate: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty {
                linesOut.append(LyricLine(time: lineTime, text: cleaned, translation: nil))
                fallbackTime = lineTime + 3.0
            }
        }
        return linesOut.sorted { $0.time < $1.time }
    }

    static func activeIndex(in lines: [LyricLine], at time: Double) -> Int? {
        guard !lines.isEmpty, time.isFinite else { return nil }
        let target = time + 0.15
        var low = 0
        var high = lines.count - 1
        var found: Int? = nil
        while low <= high {
            let mid = (low + high) / 2
            if lines[mid].time <= target {
                found = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return found
    }
}
