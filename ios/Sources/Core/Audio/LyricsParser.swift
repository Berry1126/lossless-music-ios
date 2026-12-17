import Foundation

struct LyricLine: Identifiable, Equatable {
    let id = UUID()
    let time: Double
    let text: String
    var translation: String?
}

enum LyricsParser {
    private static let tagRegex = try? NSRegularExpression(pattern: #"\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]"#)
    private static let yrcTagRegex = try? NSRegularExpression(pattern: #"\(\d+,\d+,\d+\)|\[\d+,\d+\]"#)

    static func parse(lyric: String?, translation: String? = nil, roma: String? = nil, yrc: String? = nil) -> [LyricLine] {
        var mainLines = parseLRC(lyric)
        if mainLines.isEmpty, let yrc = yrc, !yrc.isEmpty {
            mainLines = parseYRCFallback(yrc)
        }
        if mainLines.isEmpty {
            return []
        }

        let transLines = parseLRC(translation)
        let romaLines = parseLRC(roma)
        let secondary = !transLines.isEmpty ? transLines : romaLines

        if !secondary.isEmpty {
            for i in mainLines.indices {
                let t = mainLines[i].time
                if let match = secondary.min(by: { abs($0.time - t) < abs($1.time - t) }),
                   abs(match.time - t) <= 0.35 {
                    let trimmedTrans = match.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmedTrans.isEmpty && trimmedTrans != "//" && trimmedTrans != "/" {
                        mainLines[i].translation = trimmedTrans
                    }
                }
            }
        }
        return mainLines
    }

    static func parseLRC(_ raw: String?) -> [LyricLine] {
        guard let raw = raw, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let regex = tagRegex else {
            return []
        }

        var result: [LyricLine] = []
        let lines = raw.components(separatedBy: .newlines)

        for line in lines {
            let ns = line as NSString
            let matches = regex.matches(in: line, range: NSRange(location: 0, length: ns.length))
            guard !matches.isEmpty else { continue }

            let lastEnd = matches.last.map { $0.range.location + $0.range.length } ?? 0
            let lyricText = ns.substring(from: lastEnd).trimmingCharacters(in: .whitespacesAndNewlines)
            if lyricText.isEmpty { continue }

            for m in matches {
                let minStr = ns.substring(with: m.range(at: 1))
                let secStr = ns.substring(with: m.range(at: 2))
                let msRange = m.range(at: 3)
                let min = Double(minStr) ?? 0
                let sec = Double(secStr) ?? 0
                var frac = 0.0
                if msRange.location != NSNotFound {
                    let fracStr = ns.substring(with: msRange)
                    let val = Double(fracStr) ?? 0
                    if fracStr.count == 1 { frac = val / 10.0 }
                    else if fracStr.count == 2 { frac = val / 100.0 }
                    else { frac = val / 1000.0 }
                }
                result.append(LyricLine(time: min * 60.0 + sec + frac, text: lyricText, translation: nil))
            }
        }

        return result.sorted { $0.time < $1.time }
    }

    private static func parseYRCFallback(_ raw: String) -> [LyricLine] {
        guard let yrcRegex = yrcTagRegex else { return [] }
        var linesOut: [LyricLine] = []
        var fallbackTime = 0.0

        for line in raw.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix("{") { continue }

            var lineTime = fallbackTime
            if trimmed.hasPrefix("[") {
                let parts = trimmed.dropFirst().split(separator: ",", maxSplits: 1)
                if let ms = parts.first.flatMap({ Double($0) }) {
                    lineTime = ms / 1000.0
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
        return linesOut
    }

    static func activeIndex(in lines: [LyricLine], at time: Double) -> Int? {
        guard !lines.isEmpty else { return nil }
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
