import Foundation
import CoreGraphics

enum ChatSpeaker: String, Codable {
    case myself, other
}

struct OCRLine: Codable, Equatable {
    let text: String
    let confidence: Float
    // Normalized image coordinates, origin at the top left.
    let x: Double
    let y: Double
    let width: Double
    let height: Double

    var speaker: ChatSpeaker? = nil

    var isTimeSeparator: Bool {
        let center = x + width / 2
        // Keep centered date/time separators outside either speaker's messages.
        let timePattern = #"^(?:(?:\d{2,4}[年/.-]\d{1,2}(?:[月/.-]\d{1,2}日?)?|\d{1,2}月\d{1,2}日|今天|昨天|前天|星期[一二三四五六日天]|周[一二三四五六日天])\s*)?(?:(?:上午|下午|晚上|凌晨|中午|早上)\s*)?(?:\d{1,2}[:：]\d{2}(?:\s*(?:AM|PM))?)?$"#
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return abs(center - 0.5) < 0.12 && !value.isEmpty &&
            value.range(of: timePattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    var transcriptText: String {
        if isTimeSeparator { return text }
        let resolved = speaker ?? (x + width / 2 >= 0.5 ? .myself : .other)
        return (resolved == .myself ? "【自己】" : "【对方】") + text
    }

    var matchKey: String {
        text.precomposedStringWithCanonicalMapping
            .components(separatedBy: .whitespacesAndNewlines).joined()
    }
}

enum ChatLayout {
    static func assigningSpeakers(_ lines: [OCRLine]) -> [OCRLine] {
        var result = lines
        var group: [Int] = []
        func finish() {
            guard !group.isEmpty else { return }
            let left = group.map { result[$0].x }.min()!
            let right = group.map { result[$0].x + result[$0].width }.max()!
            let speaker: ChatSpeaker = (left + right) / 2 >= 0.5 ? .myself : .other
            for index in group { result[index].speaker = speaker }
            group.removeAll()
        }
        for index in lines.indices {
            let line = lines[index]
            if line.isTimeSeparator || line.speaker != nil { finish(); continue }
            if let last = group.last {
                let previous = lines[last]
                let gap = line.y - (previous.y + previous.height)
                let height = min(line.height, previous.height)
                if abs(line.x - previous.x) > 0.018 || gap < -height * 0.15 || gap > height * 0.8 {
                    finish()
                }
            }
            group.append(index)
        }
        finish()
        return result
    }
}

enum ShareCards {
    static func collapse(_ lines: [OCRLine]) -> [OCRLine] {
        var removed = Set<Int>()
        var cards: [OCRLine] = []
        for footer in lines.indices where lines[footer].matchKey == "小红书" {
            let base = lines[footer]
            let column = lines.indices.filter {
                !removed.contains($0) && lines[$0].y < base.y &&
                base.y - lines[$0].y < base.height * 10 && abs(lines[$0].x - base.x) < 0.035
            }.sorted { lines[$0].y < lines[$1].y }
            // Require the complete card footer structure; mentioning 小红书 in
            // an ordinary message must never consume neighbouring chat text.
            guard let count = column.last(where: {
                lines[$0].matchKey.range(of: #"^\d+人分享$"#, options: .regularExpression) != nil &&
                base.y - lines[$0].y < base.height * 3
            }), let note = column.last(where: {
                lines[$0].matchKey == "的笔记" && lines[$0].y < lines[count].y &&
                lines[count].y - lines[$0].y < base.height * 2
            }), let author = column.last(where: {
                lines[$0].y < lines[note].y && lines[note].y - lines[$0].y < base.height * 2 &&
                lines[$0].text.range(of: #"^\s*[@＠◎]"#, options: .regularExpression) != nil
            }) else { continue }
            let above = column.filter { lines[$0].y < lines[author].y }
            var titleIndices: [Int] = []
            var next = lines[author]
            for index in above.reversed() {
                let line = lines[index]
                let gap = next.y - (line.y + line.height)
                guard gap >= -0.01, gap < max(line.height, next.height) * 0.9,
                      line.height >= base.height * 0.95, !line.isTimeSeparator,
                      titleIndices.count < 3 else { break }
                titleIndices.insert(index, at: 0)
                next = line
            }
            guard let first = titleIndices.first else { continue }
            var title = ""
            for index in titleIndices {
                let part = lines[index].text.trimmingCharacters(in: .whitespacesAndNewlines)
                if let last = title.last, let head = part.first,
                   last.isASCII && head.isASCII && last.isLetter && head.isLetter { title += " " }
                title += part
            }
            // The leading dog emoji in this card style is often OCR'd as “（”.
            title = title.replacingOccurrences(of: #"^(?:[🐶🐕◎]\s*|[（(]\s+)"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"\s*[|｜]\s*"#, with: "|", options: .regularExpression)
            guard !title.isEmpty else { continue }
            let left = min(base.x, lines[first].x)
            let right = (titleIndices + [author]).map { lines[$0].x + lines[$0].width }.max()!
            let top = lines[first].y
            let bottom = base.y + base.height
            // All text inside the recognized card, including thumbnail OCR,
            // is replaced by its title. Do not touch rows outside the card.
            for index in lines.indices {
                let line = lines[index]
                if line.y >= top - 0.005 && line.y + line.height <= bottom + 0.01 &&
                   line.x >= left - 0.02 && line.x + line.width <= min(1, right + 0.16) {
                    removed.insert(index)
                }
            }
            cards.append(OCRLine(text: "分享：" + title,
                confidence: titleIndices.map { lines[$0].confidence }.min()!,
                x: left, y: top, width: right - left, height: bottom - top,
                speaker: (left + right) / 2 >= 0.5 ? .myself : .other))
        }
        return (lines.indices.filter { !removed.contains($0) }.map { lines[$0] } + cards)
            .sorted { $0.y == $1.y ? $0.x < $1.x : $0.y < $1.y }
    }
}

struct MergeResult {
    let added: [OCRLine]
    let overlap: Int
    let needsReview: Bool
}

struct TranscriptMerger {
    private var previous: [OCRLine] = []
    private var hasPreviousPage = false

    static func samePage(_ lhs: [OCRLine], _ rhs: [OCRLine]) -> Bool {
        guard !lhs.isEmpty, lhs.count == rhs.count else { return false }
        return zip(lhs, rhs).allSatisfy {
            $0.matchKey == $1.matchKey && !$0.matchKey.isEmpty &&
            abs($0.x - $1.x) < 0.012 && abs($0.y - $1.y) < 0.012 &&
            abs($0.width - $1.width) < 0.02 && abs($0.height - $1.height) < 0.012
        }
    }

    mutating func append(_ lines: [OCRLine]) -> MergeResult {
        defer {
            if !lines.isEmpty {
                previous = lines
                hasPreviousPage = true
            }
        }
        guard hasPreviousPage else {
            return MergeResult(added: lines, overlap: 0, needsReview: lines.isEmpty)
        }
        if Self.samePage(previous, lines) {
            return MergeResult(added: [], overlap: lines.count, needsReview: false)
        }
        let limit = min(previous.count, lines.count)
        if limit > 0 {
            for count in stride(from: limit, through: 1, by: -1) {
                let tail = Array(previous.suffix(count))
                let head = Array(lines.prefix(count))
                guard zip(tail, head).allSatisfy({ !$0.matchKey.isEmpty && $0.matchKey == $1.matchKey }) else {
                    continue
                }
                // Text must also have moved upwards by a consistent distance.
                // Never globally deduplicate: repeated chat messages are meaningful.
                let offsets = zip(tail, head).map { $1.y - $0.y }
                let offset = offsets.reduce(0, +) / Double(count)
                let aligned = offset < -0.015 && offsets.allSatisfy { abs($0 - offset) < 0.025 }
                    && zip(tail, head).allSatisfy { abs($0.x - $1.x) < 0.04 }
                // A single short repeated word is too ambiguous to discard.
                if aligned && (count >= 2 || head[0].matchKey.count >= 10) {
                    return MergeResult(added: Array(lines.dropFirst(count)), overlap: count, needsReview: false)
                }
            }
        }
        // If OCR changes at an edge, keep the text rather than risk deleting it.
        return MergeResult(added: lines, overlap: 0, needsReview: true)
    }
}

struct FrameSignature {
    let pixels: [UInt8]

    func isSame(as other: FrameSignature) -> Bool {
        guard !pixels.isEmpty, pixels.count == other.pixels.count else { return false }
        var total = 0
        var changed = 0
        for (left, right) in zip(pixels, other.pixels) {
            let delta = abs(Int(left) - Int(right))
            total += delta
            if delta > 12 { changed += 1 }
        }
        // Only small rendering noise is tolerated. Empty OCR is never an end signal.
        return Double(total) / Double(pixels.count) < 0.08 && changed <= 2
    }
}

enum ScrollBoundary {
    // Boundary detection tolerates a few OCR misses, unlike transcript deduplication.
    // Require distributed, stationary anchors; repeated text that moved is not an end.
    static func stationary(_ before: [OCRLine], _ after: [OCRLine]) -> Bool {
        if TranscriptMerger.samePage(before, after) { return true }
        let old = before.filter { !$0.isTimeSeparator && $0.matchKey.count >= 2 }
        let new = after.filter { !$0.isTimeSeparator && $0.matchKey.count >= 2 }
        guard old.count >= 4, new.count >= 4 else { return false }
        var used = Set<Int>()
        var anchors: [OCRLine] = []
        for line in old {
            let matches = new.indices.filter { !used.contains($0) && new[$0].matchKey == line.matchKey }
            guard let index = matches.min(by: { abs(new[$0].y-line.y) < abs(new[$1].y-line.y) }) else { continue }
            let candidate = new[index]
            guard abs(candidate.y-line.y) < 0.004, abs(candidate.x-line.x) < 0.008 else { return false }
            used.insert(index)
            anchors.append(line)
        }
        guard anchors.count >= 4, Double(anchors.count) / Double(max(old.count,new.count)) >= 0.8,
              anchors.reduce(0, { $0 + $1.matchKey.count }) >= 20,
              let top = anchors.map(\.y).min(), let bottom = anchors.map(\.y).max() else { return false }
        return bottom-top >= 0.15
    }
}

struct BoundaryTracker {
    let required: Int
    private(set) var unchanged = 0

    mutating func observe(same: Bool) -> Bool {
        unchanged = same ? unchanged + 1 : 0
        return unchanged >= required
    }
}

enum CaptureGeometry {
    static func quartzRect(fromAppKit rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    static func localRect(_ region: CGRect, in display: CGRect) -> CGRect {
        region.offsetBy(dx: -display.minX, dy: -display.minY)
    }
}

struct RunOptions {
    let waitSeconds: Double
    let maxScrolls: Int
    let outputRoot: URL
}

struct CaptureFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

struct ScrollPulse {
    let pixels: Int32
    let delaySeconds: Double
}

enum ScrollRhythm {
    static func pulses(distance: Int32) -> [ScrollPulse] {
        guard distance > 0 else { return [] }
        var remaining = distance
        var result: [ScrollPulse] = []
        while remaining > 0 {
            let progress = Double(distance - remaining) / Double(distance)
            let envelope = 8 + 16 * sin(.pi * progress)
            let amount = min(remaining, max(1, Int32((envelope * Double.random(in: 0.85...1.15)).rounded())))
            result.append(ScrollPulse(pixels: amount, delaySeconds: Double.random(in: 0.035...0.075)))
            remaining -= amount
        }
        return result
    }

    static func pause(minimum: Double) -> Double {
        Double.random(in: minimum...(minimum * 1.5))
    }
}
