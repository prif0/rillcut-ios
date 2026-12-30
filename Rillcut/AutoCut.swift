import Foundation

struct Interval: Equatable {
    var start: Double
    var end: Double
    var length: Double { max(0, end - start) }
}
enum AutoCut {
    static let step = 0.02
    static func silence(_ m: Media, pause: Double, threshold: Double) -> [Interval] {
        guard m.hasSound, !m.peaks.isEmpty else { return [] }
        let gate = Float(pow(10, threshold / 20))
        guard m.peaks.contains(where: { $0 > gate }) else { return [] }
        var gaps = [Interval]()
        var since: Int?
        for i in 0...m.peaks.count {
            if i < m.peaks.count && m.peaks[i] < gate {
                if since == nil { since = i }
            } else if let s = since {
                let a = Double(s) * step
                let b = min(m.duration, Double(i) * step)
                if b - a >= pause {
                    let margin = min(0.13, pause * 0.28)
                    gaps.append(
                        Interval(
                            start: a == 0 ? 0 : a + margin,
                            end: i == m.peaks.count ? m.duration : b - margin))
                }
                since = nil
            }
        }
        return gaps
    }
    static func spokenCuts(_ words: [Word], fillers: Bool, repeats: Bool) -> [Interval] {
        var out = [Interval]()
        let filler: Set<String> = [
            "um", "ums", "uh", "umm", "uhm", "erm", "er", "uhh", "ummm", "hmm", "em", "äh", "euh",
        ]
        for (i, w) in words.enumerated() {
            if fillers && filler.contains(w.key) {
                let prev = i == 0 ? 0 : words[i - 1].end
                let after = i + 1 < words.count ? words[i + 1].start : w.end + 0.07
                out.append(.init(start: max(prev, w.start - 0.045), end: min(after, w.end + 0.05)))
            }
            // Retakes need at least two consecutive, repeated words within a short break.
            if repeats {
                for count in stride(from: min(9, (words.count - i) / 2), through: 2, by: -1) {
                    let j = i + count
                    guard words[j].start - words[j - 1].end < 1.6,
                        words[i..<j].map(\.key) == words[j..<(j + count)].map(\.key)
                    else { continue }
                    out.append(.init(start: w.start, end: max(w.end, words[j].start - 0.065)))
                    break
                }
            }
        }
        return out
    }
    static func apply(
        to p: inout Project, media: [UUID: Media], pause: Double? = nil, threshold: Double = -38,
        fillers: Bool = false, repeats: Bool = false, additional: [Interval] = []
    ) -> Int {
        var gaps = additional + spokenCuts(p.transcript(media), fillers: fillers, repeats: repeats)
        if let pause {
            var at = 0.0
            var cached = [UUID: [Interval]]()
            for clip in p.clips {
                if let m = media[clip.source] {
                    if cached[m.id] == nil { cached[m.id] = silence(m, pause: pause, threshold: threshold) }
                    for g in cached[m.id] ?? [] {
                        let start = max(g.start, clip.input)
                        let end = min(g.end, clip.output)
                        if end - start > 0.04 {
                            gaps.append(
                                Interval(
                                    start: at + (start - clip.input) / clip.speed,
                                    end: at + (end - clip.input) / clip.speed))
                        }
                    }
                }
                at += clip.length
            }
        }
        return remove(gaps, from: &p)
    }
    @discardableResult static func remove(_ ranges: [Interval], from p: inout Project) -> Int {
        let duration = p.duration
        var gaps = [Interval]()
        for var g in ranges.sorted(by: { $0.start < $1.start }) {
            g.start = max(0, g.start)
            g.end = min(duration, g.end)
            guard g.length > 0.025 else { continue }
            if let prev = gaps.last, g.start <= prev.end + 0.055 {
                gaps[gaps.count - 1].end = max(prev.end, g.end)
            } else {
                gaps.append(g)
            }
        }
        guard !gaps.isEmpty else { return 0 }
        var clips = [Clip]()
        var at = 0.0
        var kept = [Interval]()
        for c in p.clips {
            var cursor = at
            let stop = at + c.length
            func keep(_ a: Double, _ b: Double) {
                guard b - a > 0.055 || (a == at && b == stop) else { return }
                kept.append(Interval(start: a, end: b))
                if a == at && b == stop {
                    clips.append(c)
                } else {
                    clips.append(c.piece(c.input + (a - at) * c.speed, min(c.output, c.input + (b - at) * c.speed)))
                }
            }
            for gap in gaps where gap.start < stop && gap.end > at {
                if gap.start > cursor { keep(cursor, gap.start) }
                cursor = max(cursor, gap.end)
            }
            keep(cursor, stop)
            at = stop
        }
        guard !clips.isEmpty, clips.count < 1500, kept.reduce(0.0, { $0 + $1.length }) > 0.10 else { return 0 }
        func projectTime(_ value: Double) -> Double {
            kept.reduce(0.0) { $0 + (value - $1.start).clamped(0, $1.length) }
        }
        p.layers = p.layers.compactMap { l in
            var result = l
            result.start = projectTime(l.start)
            result.length = projectTime(l.end) - result.start
            return result.length > 0.04 ? result : nil
        }
        p.clips = clips
        return gaps.count
    }
}

struct EditPlan: Codable {
    var pause: Double?
    var fillers: Bool?
    var retakes: Bool?
    var captions: Bool?
    var style: String?
    var color: String?
    var hook: String?
    var look: String?
    var punch: Bool?
    var fade: Bool?
    var speed: Double?
    var ratio: String?
    var remove: [[Double]]?
    var position: Double?
    var gateVoice: Bool?
    var duckMusic: Bool?

    static func local(_ request: String) -> EditPlan {
        var p = EditPlan()
        let s = request.lowercased()
        func has(_ terms: String...) -> Bool { terms.contains(where: s.contains) }
        if has("pause", "silence", "gap", "dead air", "tight", "punchy", "faster cuts")
            && !has("keep pause", "keep the pause", "keep silence", "keep the silence", "no cut")
        {
            p.pause = has("tight", "punchy", "fast") ? 0.38 : 0.61
        }
        if has("clean audio", "clean up audio", "clean voice", "noise", "enhance voice") { p.gateVoice = true }
        if has("lower music", "duck music", "quieter music") { p.duckMusic = true }
        if has("filler", "disfluenc")
            || s.split(whereSeparator: { !$0.isLetter }).contains(where: {
                ["ums", "uh", "um", "uhs"].contains(String($0))
            })
        {
            p.fillers = true
        }
        if has("retake", "repeat", "stutter") { p.retakes = true }
        if has("caption", "subtitle", "punchy") {
            p.captions = !has("no caption", "remove caption", "hide caption", "no subtitle", "remove subtitle")
        }
        if has("punch", "zoom") { p.punch = !has("no zoom", "remove zoom", "no punch", "remove punch") }
        if has("fade", "transition") { p.fade = !has("no fade", "remove transition") }
        if has("bold", "punchy", "pop") { p.style = CaptionStyle.pop.rawValue }
        if has("black and white", "b&w", "monochrome") { p.look = Look.mono.rawValue }
        for st in CaptionStyle.allCases where has(st.rawValue.lowercased()) { p.style = st.rawValue }
        for opt in Look.allCases where has(opt.rawValue.lowercased()) { p.look = opt.rawValue }
        for asp in Aspect.allCases where has(asp.rawValue) { p.ratio = asp.rawValue }
        for (color, hex) in [
            "yellow": "FFD740", "red": "FF544A", "orange": "FF8052", "green": "D1FF60", "blue": "67B8FF",
            "purple": "A287FF", "teal": "37F6E4", "pink": "FF409A", "white": "FFFFFF",
        ] where has(color) { p.color = hex }
        if has("square") { p.ratio = "1:1" }
        if has("landscape", "horizontal") { p.ratio = "16:9" }
        if has("vertical", "reel", "tiktok") { p.ratio = "9:16" }
        if has("caption") && has("higher", "top") { p.position = 0.31 }
        if has("caption") && has("lower", "bottom") { p.position = 0.79 }
        if has("slower", "slow down") { p.speed = 0.85 }
        if has("speed up", "faster playback") { p.speed = 1.2 }
        for v in [0.5, 0.75, 1.0, 1.25, 1.5, 2.0] where has(String(format: "%gx", v)) { p.speed = v }
        if has("hook", "title", "text") {
            let parts = request.replacingOccurrences(of: "“", with: "\"").replacingOccurrences(of: "”", with: "\"")
                .components(separatedBy: "\"")
            if parts.count >= 3 {
                p.hook = parts[1]
            } else if let i = request.firstIndex(of: ":") {
                p.hook = String(request[request.index(after: i)...]).trimmingCharacters(in: .whitespaces)
            }
        }
        return p
    }

    func apply(_ project: inout Project, media: [UUID: Media]) -> [String] {
        var changes = [String]()
        let before = project.duration
        let items = (remove ?? []).prefix(32).compactMap { arr -> Interval? in
            guard arr.count == 2, arr[0] >= 0, arr[1] <= before + 0.01, arr[1] > arr[0] else { return nil }
            return Interval(start: arr[0], end: arr[1])
        }
        let n = AutoCut.apply(
            to: &project, media: media, pause: pause?.clamped(0.24, 2.0), fillers: fillers == true,
            repeats: retakes == true, additional: items)
        if n > 0 { changes.append(String(format: "%d cuts · %.1f seconds removed", n, before - project.duration)) }
        if let speed {
            let ratio = speed.clamped(0.5, 2)
            let oldDuration = project.duration
            for i in project.clips.indices { project.clips[i].speed = ratio }
            let factor = project.duration / max(0.001, oldDuration)
            for i in project.layers.indices {
                project.layers[i].start *= factor
                if project.layers[i].media == nil { project.layers[i].length *= factor }
            }
            changes.append(String(format: "Playback at %g×", ratio))
        }
        if let style, let st = CaptionStyle.allCases.first(where: { $0.rawValue.lowercased() == style.lowercased() }) {
            project.brand.style = st
            if captions == nil { project.captions = true }
            changes.append(st.rawValue + " style")
        }
        if let captions {
            project.captions = captions
            changes.append(captions ? "Captions on" : "Captions off")
        }
        if let position {
            project.captionY = position.clamped(0.12, 0.88)
            changes.append("Caption position")
        }
        if let color {
            let hex = color.uppercased().filter(\.isHexDigit)
            if hex.count == 6 {
                project.brand.accent = hex
                changes.append("Accent color")
            }
        }
        if let ratio, let a = Aspect(rawValue: ratio) {
            project.aspect = a
            changes.append(a.rawValue + " frame")
        }
        if let look, let l = Look.allCases.first(where: { $0.rawValue.lowercased() == look.lowercased() }) {
            project.look = l
            changes.append(l.rawValue + " look")
        }
        if let punch {
            project.punch = punch
            changes.append(punch ? "Punch-in zooms" : "Punch-ins off")
        }
        if let fade {
            project.fade = fade
            changes.append(fade ? "Dip to black" : "Hard cuts")
        }
        if let gateVoice {
            project.gateVoice = gateVoice
            changes.append(gateVoice ? "Quieter gaps" : "Natural voice track")
        }
        if let duckMusic {
            project.duckMusic = duckMusic
            changes.append(duckMusic ? "Lower music under speech" : "Even music level")
        }
        if let hook, !hook.isEmpty {
            project.layers.append(
                Layer(
                    kind: .text, start: 0, length: min(3.4, project.duration), text: String(hook.prefix(130)), y: 0.22))
            changes.append("Opening title")
        }
        project.normalize()
        return changes
    }
}
