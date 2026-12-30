import Foundation

struct Phrase {
    var words: [Word]
    var start: Double { words.first?.start ?? 0 }
    var end: Double { (words.last?.end ?? 0) + 0.12 }
    static func make(_ words: [Word], style: CaptionStyle) -> [Phrase] {
        var all = [Phrase]()
        var group = [Word]()
        let count = style == .blast ? 1 : (style == .minimal || style == .classic ? 6 : 4)
        for word in words {
            if let before = group.last,
                group.count >= count || word.start - before.end > 0.45 || ".!?。！？".contains(before.text.last ?? " ")
                    || group.reduce(0, { $0 + $1.text.count }) + word.text.count > 24
            {
                all.append(Phrase(words: group))
                group = []
            }
            group.append(word)
        }
        if !group.isEmpty { all.append(Phrase(words: group)) }
        return all
    }
    static func subtitles(_ words: [Word], style: CaptionStyle, duration: Double) -> String {
        func timestamp(_ time: Double) -> String {
            let total = max(0, Int((time * 1000).rounded()))
            return String(
                format: "%02d:%02d:%02d,%03d", total / 3_600_000, total / 60000 % 60, total / 1000 % 60, total % 1000)
        }
        let chunks = make(words, style: style)
        var lines = [String]()
        for (index, phrase) in chunks.enumerated() {
            let next = index + 1 == chunks.count ? duration : chunks[index + 1].start
            let end = min(phrase.end, next, duration)
            let line = phrase.words.map(\.text).joined(separator: " ").components(separatedBy: .newlines).joined(
                separator: " ")
            guard end > phrase.start, !line.isEmpty else { continue }
            lines.append("\(lines.count+1)\r\n\(timestamp(phrase.start)) --> \(timestamp(end))\r\n\(line)\r\n")
        }
        return lines.joined(separator: "\r\n")
    }
    static func at(_ time: Double, in list: [Phrase]) -> Phrase? {
        let i = TimelineIndex.floor(time, in: list, by: { $0.start })
        return i >= 0 && list[i].end > time ? list[i] : nil
    }
}
enum TimelineIndex {
    static func floor<T>(_ t: Double, in array: [T], by time: (T) -> Double) -> Int {
        var a = 0
        var b = array.count
        while a < b {
            let i = (a + b) / 2
            if time(array[i]) <= t { a = i + 1 } else { b = i }
        }
        return a - 1
    }
    static func visible(_ bounds: [Double], time: Double, radius: Double) -> Range<Int> {
        let total = max(0, bounds.count - 1)
        let start = max(0, floor(time - radius, in: bounds, by: { $0 }))
        let end = min(total, floor(time + radius, in: bounds, by: { $0 }) + 1)
        return start..<max(start, end)
    }
}
