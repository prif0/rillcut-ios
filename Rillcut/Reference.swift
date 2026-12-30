import AVFoundation
import CoreImage
import Foundation
import UIKit

struct ReferenceStyle: Identifiable {
    var id: UUID
    var name: String
    var aspect: Aspect
    var accent: String
    var look: Look
    var pace: Double
    var dynamic: Bool
    var summary: String {
        "\(aspect.rawValue) · \(look.rawValue) · \(dynamic ? "Quick cuts" : "Relaxed pace")"
    }
    static func inspect(_ item: Media) async throws -> ReferenceStyle {
        let source = AVURLAsset(url: item.url)
        let frames = AVAssetImageGenerator(asset: source)
        frames.maximumSize = CGSize(width: 140, height: 140)
        frames.appliesPreferredTrackTransform = true
        frames.requestedTimeToleranceBefore = 0.08.cm
        frames.requestedTimeToleranceAfter = 0.08.cm
        let n = min(30, max(2, Int(item.duration * 3)))
        let context = CIContext(options: [.cacheIntermediates: false])
        var aspect = Aspect.vertical
        var previous = [UInt8]()
        var change = 0.0
        var saturation = 0.0
        var warmth = 0.0
        var count = 0
        var hues = [Double](repeating: 0, count: 18)
        var samples = 0
        for i in 0..<n {
            try Task.checkCancellation()
            let time = min(item.duration * 0.95, (Double(i) + 0.32) * min(15, item.duration) / Double(n))
            guard let frame = try? await frames.image(at: time.cm).image else { continue }
            let ratio = Double(frame.width) / Double(frame.height)
            aspect = Aspect.allCases.min(by: { abs($0.ratio - ratio) < abs($1.ratio - ratio) }) ?? .vertical
            let ci = CIImage(cgImage: frame)
            let small = ci.transformed(by: .init(scaleX: 12.0 / ci.extent.width, y: 12.0 / ci.extent.height))
            var pixels = [UInt8](repeating: 0, count: 12 * 12 * 4)
            context.render(
                small, toBitmap: &pixels, rowBytes: 48, bounds: CGRect(x: 0, y: 0, width: 12, height: 12),
                format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
            if !previous.isEmpty {
                var diff = 0
                for j in pixels.indices { diff += abs(Int(pixels[j]) - Int(previous[j])) }
                change += Double(diff) / Double(12 * 12 * 3 * 255)
            }
            previous = pixels
            samples += 1
            for pos in stride(from: 0, to: pixels.count, by: 4) {
                let r = CGFloat(pixels[pos]) / 255
                let g = CGFloat(pixels[pos + 1]) / 255
                let b = CGFloat(pixels[pos + 2]) / 255
                var h: CGFloat = 0
                var s: CGFloat = 0
                var v: CGFloat = 0
                var a: CGFloat = 0
                UIColor(red: r, green: g, blue: b, alpha: 1).getHue(&h, saturation: &s, brightness: &v, alpha: &a)
                if v < 0.12 || v > 0.98 && s < 0.16 { continue }
                count += 1
                saturation += s
                warmth += r - b
                if s > 0.25 { hues[min(17, Int(h * 18))] += s * v * v }
            }
        }
        guard samples > 0 else { throw CutError("Couldn’t read this reference video.") }
        let mean = saturation / Double(max(1, count))
        var look: Look = .clean
        if mean < 0.08 {
            look = .mono
        } else if mean > 0.50 {
            look = .bright
        } else if warmth / Double(max(1, count)) > 0.125 {
            look = .glow
        } else if mean < 0.19 {
            look = .faded
        }
        var color = "FFFFFF"
        if let best = hues.indices.max(by: { hues[$0] < hues[$1] }), hues[best] > 1 {
            let accent = UIColor(hue: (Double(best) + 0.5) / 18, saturation: 0.67, brightness: 1, alpha: 1)
            var r: CGFloat = 0
            var g: CGFloat = 0
            var b: CGFloat = 0
            var a: CGFloat = 0
            accent.getRed(&r, green: &g, blue: &b, alpha: &a)
            color = String(format: "%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
        }
        let fast = change / Double(max(1, samples - 1)) > 0.14
        return ReferenceStyle(
            id: item.id, name: item.title, aspect: aspect, accent: color, look: look, pace: fast ? 0.38 : 0.79,
            dynamic: fast)
    }
}
