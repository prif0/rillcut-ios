import Foundation

#if canImport(CoreMedia)
    import CoreGraphics
    import CoreMedia
#endif

struct CutError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

extension Double {
    func clamped(_ low: Double, _ high: Double) -> Double { max(low, min(self, high)) }
    #if canImport(CoreMedia)
        var cm: CMTime { CMTime(seconds: self, preferredTimescale: 60000) }
    #endif
    var clock: String {
        let s = max(0, Int(isFinite ? self : 0))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
    var timecode: String { clock + "." + String(Int(max(0, self) * 10) % 10) }
}

struct Word: Codable, Equatable, Identifiable {
    var id = UUID()
    var start: Double
    var end: Double
    var text: String
    var key: String { text.lowercased().filter(\.isLetter) }
}
struct Media: Codable, Identifiable, Equatable {
    var id: UUID
    var title: String
    var file: String
    var duration: Double
    var bytes: Int64
    var isAudio: Bool
    var hasSound: Bool
    var peaks: [Float]
    var frames: Int
    var words: [Word] = []
    var language: String?
    var url: URL { Disk.base.appendingPathComponent(file) }
    func thumbnail(_ n: Int = 0) -> URL {
        Disk.base.appendingPathComponent("\(id.uuidString)-\(n).jpg")
    }
    var size: String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
}
enum CaptionStyle: String, CaseIterable, Codable, Identifiable {
    case pop = "Bold Pop"
    case karaoke = "Karaoke"
    case blast = "Impact"
    case minimal = "Minimal"
    case boxed = "Boxed"
    case neon = "Neon"
    case type = "Typewriter"
    case classic = "Classic"
    case gradient = "Gradient"
    var id: String { rawValue }
}
enum Look: String, Codable, CaseIterable {
    case clean = "Original"
    case glow = "Warm"
    case chrome = "Chrome"
    case mono = "Noir"
    case dusk = "Dusk"
    case bright = "Vivid"
    case faded = "Fade"
}
enum Aspect: String, Codable, CaseIterable {
    case vertical = "9:16"
    case square = "1:1"
    case horizontal = "16:9"
    case post = "4:5"
    var ratio: Double {
        switch self {
        case .vertical: 9.0 / 16
        case .square: 1
        case .horizontal: 16.0 / 9
        case .post: 0.8
        }
    }
    func size(short: Int) -> CGSize {
        let s = Double(short)
        return CGSize(
            width: ratio > 1 ? (s * ratio / 2).rounded() * 2 : s,
            height: ratio < 1 ? (s / ratio / 2).rounded() * 2 : s)
    }
}
struct Brand: Codable, Equatable, Identifiable {
    var id = UUID()
    var name = "New brand"
    var handle = ""
    var accent = "FFD740"
    var second = "9E72FF"
    var style: CaptionStyle = .pop
    var font = "Rounded"
    static let fonts = ["Rounded", "Grotesk", "Serif", "Mono"]
    static let palette = [
        "FFD740", "A287FF", "37F6E4", "FF409A", "FF8052", "D1FF60", "67B8FF", "FFFFFF", "E44130", "35CC75",
    ]
    static var starter: [Brand] {
        [
            Brand(name: "Studio Talk", accent: "36EDDB", second: "FF48AB", style: .neon),
            Brand(name: "Daily Vlog", style: .pop, font: "Grotesk"),
            Brand(name: "Outdoors", accent: "FFAD62", second: "D0FE85", style: .minimal, font: "Serif"),
        ]
    }
}
struct Recipe: Identifiable {
    let id: Int
    let name: String
    let detail: String
    let style: CaptionStyle
    let color: String
    let look: Look
    let pause: Double?
    let punch: Bool
    static let all: [Recipe] = [
        .init(
            id: 0, name: "Quick explainer", detail: "Tight pauses, bright captions and rhythmic punch-ins.",
            style: .pop, color: "FFD740", look: .bright, pause: 0.38, punch: true),
        .init(
            id: 1, name: "Slow story", detail: "Soft warmth, natural breaths and understated subtitles.",
            style: .minimal, color: "C9F5CC", look: .glow, pause: 0.95, punch: false),
        .init(
            id: 2, name: "Podcast clip", detail: "Teal neon words, a quick pace and gentle close-ups.", style: .neon,
            color: "37F6E4", look: .clean, pause: 0.55, punch: true),
        .init(
            id: 3, name: "Cutaway", detail: "Chrome color, boxed words and room for your B-roll.", style: .boxed,
            color: "FF8052", look: .chrome, pause: 0.5, punch: false),
        .init(
            id: 4, name: "Motivation", detail: "One bold word at a time with quick bursts of movement.", style: .blast,
            color: "FFD740", look: .dusk, pause: 0.4, punch: true),
        .init(
            id: 5, name: "Travel diary", detail: "A soft film look, serif type and dissolves through black.",
            style: .classic, color: "FFFFFF", look: .faded, pause: nil, punch: false),
        .init(
            id: 6, name: "Recipe reel", detail: "Rich color and highlights that follow the ingredients.",
            style: .karaoke, color: "D1FF60", look: .bright, pause: 0.6, punch: false),
        .init(
            id: 7, name: "Product demo", detail: "Cool violet type with crisp, quick close-ups.", style: .gradient,
            color: "BCA5FF", look: .clean, pause: 0.55, punch: true),
    ]
}

struct Clip: Codable, Equatable, Identifiable {
    var id = UUID()
    var source: UUID
    var input: Double
    var output: Double
    var speed = 1.0
    var zoom = 1.0
    var panX = 0.0
    var panY = 0.0
    var volume = 1.0
    var fit = false
    var length: Double { (output - input) / speed }
    func piece(_ a: Double, _ b: Double) -> Clip {
        var part = self
        part.id = UUID()
        part.input = a
        part.output = b
        return part
    }
}
enum LayerKind: String, Codable, CaseIterable {
    case text = "Text"
    case sticker = "Sticker"
    case video = "B-roll"
    case audio = "Audio"
}
enum LayoutMode: String, Codable, CaseIterable {
    case pip = "Inset"
    case full = "Full frame"
    case split = "Split"
}
struct Layer: Codable, Equatable, Identifiable {
    var id = UUID()
    var kind: LayerKind
    var start: Double
    var length: Double
    var text = ""
    var media: UUID?
    var offset = 0.0
    var x = 0.5
    var y = 0.25
    var scale = 1.0
    var color = "FFFFFF"
    var volume = 0.0
    var mode = LayoutMode.pip
    var animated = true
    var end: Double { start + length }
    var label: String { text.isEmpty ? kind.rawValue : text }
}

struct Project: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var date = Date()
    var clips: [Clip]
    var layers: [Layer] = []
    var look = Look.clean
    var aspect = Aspect.vertical
    var brand = Brand(name: "Custom")
    var captions = false
    var captionY = 0.68
    var captionScale = 1.0
    var punch = false
    var fade = false
    var gateVoice = false
    var duckMusic = false
    var edits: [UUID: String] = [:]
    var initialPause: Double?
    var initialPrompt: String?
    var duration: Double { clips.reduce(0) { $0 + $1.length } }
    var assets: Set<UUID> { Set(clips.map(\.source) + layers.compactMap(\.media)) }
    var boundaries: [Double] { clips.reduce(into: [0.0]) { $0.append(($0.last ?? 0) + $1.length) } }
    func clipIndex(_ t: Double) -> Int {
        var at = 0.0
        for (i, c) in clips.enumerated() {
            at += c.length
            if t < at { return i }
        }
        return max(0, clips.count - 1)
    }
    mutating func split(at t: Double) -> Bool {
        let i = clipIndex(t)
        guard clips.indices.contains(i) else { return false }
        let c = clips[i]
        let f = c.input + (t - boundaries[i]) * c.speed
        guard f - c.input >= 0.08 * c.speed, c.output - f >= 0.08 * c.speed else { return false }
        clips.replaceSubrange(i...i, with: [c.piece(c.input, f), c.piece(f, c.output)])
        return true
    }
    mutating func normalize() {
        let limit = duration
        layers = layers.compactMap { item in
            var l = item
            l.start = l.start.clamped(0, limit)
            l.length = min(l.length, limit - l.start)
            return l.length > 0.03 ? l : nil
        }
    }
    func transcript(_ media: [UUID: Media]) -> [Word] {
        var words: [Word] = []
        var at = 0.0
        for c in clips {
            for var w in media[c.source]?.words ?? [] {
                let midpoint = (w.start + w.end) / 2
                guard midpoint >= c.input && midpoint < c.output else { continue }
                w.text = edits[w.id] ?? w.text
                if w.text.isEmpty { continue }
                w.start = at + (max(c.input, w.start) - c.input) / c.speed
                w.end = at + (min(w.end, c.output) - c.input) / c.speed
                words.append(w)
            }
            at += c.length
        }
        return words
    }
}

enum Disk {
    static let base: URL = {
        var root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Rillcut", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try? root.setResourceValues(flags)
        return root
    }()
    static func write<T: Encodable>(_ t: T, to file: String) throws {
        try JSONEncoder().encode(t).write(
            to: base.appendingPathComponent(file),
            options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
    static func read<T: Decodable>(_ t: T.Type, from file: String) throws -> T {
        try JSONDecoder().decode(t, from: Data(contentsOf: base.appendingPathComponent(file)))
    }
}
