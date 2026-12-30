import Foundation

struct GainPoint: Equatable {
    let t: Double
    let level: Double
}
enum AudioEnvelope {
    // A fast gate on voice clips and a slower inverse envelope for added music.
    // Time spans are derived from 20 ms source RMS bins and mapped through trims and speed.
    static func quietSpans(_ p: Project, media: [UUID: Media]) -> [Interval] {
        var result = [Interval]()
        var cache = [UUID: [Interval]]()
        var at = 0.0
        for c in p.clips {
            if let m = media[c.source], m.hasSound && c.volume > 0 && m.peaks.contains(where: { $0 > 0.0126 }) {
                if cache[m.id] == nil { cache[m.id] = AutoCut.silence(m, pause: 0.39, threshold: -38) }
                for gap in cache[m.id] ?? [] {
                    let start = max(c.input, gap.start)
                    let end = min(c.output, gap.end)
                    if end - start > 0.06 {
                        result.append(
                            Interval(start: at + (start - c.input) / c.speed, end: at + (end - c.input) / c.speed))
                    }
                }
            } else {
                result.append(.init(start: at, end: at + c.length))
            }
            at += c.length
        }
        return result
    }
    static func gain(start: Double, length: Double, volume: Double, quiet: [Interval], voice: Bool, enabled: Bool)
        -> [GainPoint]
    {
        let edge = min(0.005, length / 4)
        let level = volume.clamped(0, 1)
        let base = enabled && !voice ? 0.36 * level : level
        let pause = voice ? level * 0.20 : level
        var points = [GainPoint(t: 0, level: 0), GainPoint(t: edge, level: base)]
        if enabled {
            for interval in quiet {
                let a = max(edge, interval.start - start)
                let b = min(length - edge, interval.end - start)
                guard b - a > 0.04 else { continue }
                let fade = min((b - a) * 0.45, voice ? 0.033 : 0.18)
                if a > (points.last?.t ?? 0) + 0.0001 { points.append(GainPoint(t: a, level: base)) }
                points += [
                    .init(t: a + fade, level: pause), .init(t: b - fade, level: pause), .init(t: b, level: base),
                ]
            }
        }
        if length - edge > (points.last?.t ?? 0) + 0.0001 { points.append(GainPoint(t: length - edge, level: base)) }
        points.append(GainPoint(t: length, level: 0))
        return points
    }
}
