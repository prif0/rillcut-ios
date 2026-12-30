@preconcurrency import AVFoundation
import CoreImage
import UIKit

struct Movie {
    let asset: AVMutableComposition
    let picture: AVMutableVideoComposition
    let mix: AVMutableAudioMix
    var item: AVPlayerItem {
        let playerItem = AVPlayerItem(asset: asset)
        playerItem.videoComposition = picture
        playerItem.audioMix = mix
        playerItem.audioTimePitchAlgorithm = .timeDomain
        return playerItem
    }
}
private struct SourceTrack {
    let asset: AVAsset
    let video: AVAssetTrack?
    let audio: AVAssetTrack?
    let transform: CGAffineTransform
    let audioRange: CMTimeRange
    let videoRange: CMTimeRange
    init(_ m: Media) async throws {
        let input = AVURLAsset(url: m.url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        asset = input
        video = try await input.loadTracks(withMediaType: .video).first
        audio = try await input.loadTracks(withMediaType: .audio).first
        transform = try await video?.load(.preferredTransform) ?? .identity
        audioRange = try await audio?.load(.timeRange) ?? .zero
        videoRange = try await video?.load(.timeRange) ?? .zero
    }
}
enum Composer {
    static func make(_ project: Project, media: [UUID: Media], short: Int = 540, fps: Int = 30) async throws -> Movie {
        var sources = [UUID: SourceTrack]()
        for id in project.assets {
            guard let m = media[id], FileManager.default.fileExists(atPath: m.url.path) else {
                throw CutError("A source clip is missing from this iPhone.")
            }
            sources[id] = try await SourceTrack(m)
        }
        try Task.checkCancellation()
        let composition = AVMutableComposition()
        func makeTrack(_ type: AVMediaType) throws -> AVMutableCompositionTrack {
            guard
                let t = composition.addMutableTrack(withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid)
            else {
                throw CutError("This iPhone can’t add another track.")
            }
            return t
        }
        let video = try makeTrack(.video)
        var voice: AVMutableCompositionTrack?
        var voiceParams: AVMutableAudioMixInputParameters?
        var parameters = [AVAudioMixInputParameters]()
        var cursor = CMTime.zero
        var scenes = [Scene]()
        var overlays = [UUID: TrackFrame]()
        let gaps = project.gateVoice || project.duckMusic ? AudioEnvelope.quietSpans(project, media: media) : []
        func sound(
            _ track: AVAssetTrack, _ destination: AVMutableCompositionTrack, _ params: AVMutableAudioMixInputParameters,
            sourceRange: CMTimeRange, available: CMTimeRange, time: CMTime, speed: Double, gain: Double, main: Bool,
            automate: Bool
        ) throws {
            let portion = CMTimeRangeGetIntersection(sourceRange, otherRange: available)
            guard portion.isValid && portion.duration.seconds > 0 else { return }
            let at = time + ((portion.start - sourceRange.start).seconds / speed).cm
            let length = (portion.duration.seconds / speed).cm
            try destination.insertTimeRange(portion, of: track, at: at)
            if speed != 1 {
                destination.scaleTimeRange(CMTimeRange(start: at, duration: portion.duration), toDuration: length)
            }
            let envelope = AudioEnvelope.gain(
                start: at.seconds, length: length.seconds, volume: gain, quiet: gaps, voice: main, enabled: automate)
            for (a, b) in zip(envelope, envelope.dropFirst()) where b.t.cm > a.t.cm {
                if a.level == b.level { continue }
                let r = CMTimeRange(start: at + a.t.cm, end: at + b.t.cm)
                params.setVolumeRamp(fromStartVolume: Float(a.level), toEndVolume: Float(b.level), timeRange: r)
            }
        }
        for clip in project.clips {
            try Task.checkCancellation()
            guard let s = sources[clip.source], let track = s.video else {
                throw CutError("This clip has no video track.")
            }
            let range = CMTimeRange(start: clip.input.cm, end: clip.output.cm)
            let portion = CMTimeRangeGetIntersection(range, otherRange: s.videoRange)
            guard portion.isValid, portion.duration.seconds > 0 else {
                throw CutError("The trimmed range contains no frames.")
            }
            let length = clip.length.cm
            try video.insertTimeRange(portion, of: track, at: cursor)
            if length != portion.duration {
                video.scaleTimeRange(CMTimeRange(start: cursor, duration: portion.duration), toDuration: length)
            }
            if let track = s.audio, clip.volume > 0 {
                if voice == nil {
                    let v = try makeTrack(.audio)
                    let p = AVMutableAudioMixInputParameters(track: v)
                    p.audioTimePitchAlgorithm = .timeDomain
                    voice = v
                    voiceParams = p
                    parameters.append(p)
                }
                if let voice, let voiceParams {
                    try sound(
                        track, voice, voiceParams, sourceRange: range, available: s.audioRange, time: cursor,
                        speed: clip.speed, gain: clip.volume, main: true, automate: project.gateVoice)
                }
            }
            scenes.append(
                Scene(start: cursor.seconds, clip: clip, frame: TrackFrame(id: video.trackID, transform: s.transform)))
            cursor = cursor + length
        }
        guard !scenes.isEmpty else { throw CutError("Add a clip to start.") }
        for layer in project.layers {
            guard let id = layer.media, let s = sources[id], layer.length > 0.02 else { continue }
            let range = CMTimeRange(start: layer.offset.cm, duration: layer.length.cm)
            if layer.kind == .video, let track = s.video {
                let portion = CMTimeRangeGetIntersection(range, otherRange: s.videoRange)
                if portion.duration.seconds > 0 {
                    let t = try makeTrack(.video)
                    try t.insertTimeRange(portion, of: track, at: layer.start.cm)
                    overlays[layer.id] = TrackFrame(id: t.trackID, transform: s.transform)
                }
            }
            if layer.volume > 0, let track = s.audio {
                let t = try makeTrack(.audio)
                let p = AVMutableAudioMixInputParameters(track: t)
                try sound(
                    track, t, p, sourceRange: range, available: s.audioRange, time: layer.start.cm, speed: 1,
                    gain: layer.volume, main: false, automate: project.duckMusic && layer.kind == .audio)
                parameters.append(p)
            }
        }
        let mix = AVMutableAudioMix()
        mix.inputParameters = parameters
        let output = AVMutableVideoComposition()
        output.renderSize = project.aspect.size(short: short)
        output.frameDuration = CMTime(value: 1, timescale: CMTimeScale(fps))
        output.customVideoCompositorClass = Renderer.self
        output.instructions = [
            FrameInstruction(
                project: project, scenes: scenes, overlays: overlays,
                words: project.transcript(media), duration: cursor)
        ]
        return Movie(asset: composition, picture: output, mix: mix)
    }
}

struct TrackFrame {
    let id: CMPersistentTrackID
    let transform: CGAffineTransform
}
struct Scene {
    let start: Double
    let clip: Clip
    let frame: TrackFrame
}
final class FrameInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = true
    let requiredSourceTrackIDs: [NSValue]? = nil
    let passthroughTrackID: CMPersistentTrackID = kCMPersistentTrackID_Invalid
    let project: Project
    let scenes: [Scene]
    let overlays: [UUID: TrackFrame]
    let phrases: [Phrase]
    init(project: Project, scenes: [Scene], overlays: [UUID: TrackFrame], words: [Word], duration: CMTime) {
        self.project = project
        self.scenes = scenes
        self.overlays = overlays
        phrases = Phrase.make(words, style: project.brand.style)
        timeRange = CMTimeRange(start: .zero, duration: duration)
    }
}

final class Renderer: NSObject, AVVideoCompositing, @unchecked Sendable {
    private let queue = DispatchQueue(label: "studio.rillcut.render", qos: .userInitiated)
    private let state = NSLock()
    private var generation = 0
    private let context = CIContext(options: [
        .cacheIntermediates: false, .workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
    ])
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    private let ink = CaptionArt()
    var sourcePixelBufferAttributes: [String: any Sendable]? {
        [
            kCVPixelBufferPixelFormatTypeKey as String: [
                kCVPixelFormatType_32BGRA, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
            ],
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ]
    }
    var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] {
        [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ]
    }
    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}
    func cancelAllPendingVideoCompositionRequests() {
        state.lock()
        generation += 1
        state.unlock()
    }
    private func epoch() -> Int {
        state.lock()
        defer { state.unlock() }
        return generation
    }
    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        let key = epoch()
        queue.async { [self] in
            autoreleasepool {
                guard key == epoch() else {
                    request.finishCancelledRequest()
                    return
                }
                guard let instruction = request.videoCompositionInstruction as? FrameInstruction,
                    let buffer = request.renderContext.newPixelBuffer()
                else {
                    request.finish(
                        with: CutError("There isn’t enough memory to render this frame. Try a smaller size."))
                    return
                }
                let bounds = CGRect(
                    x: 0, y: 0, width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
                guard let frame = composite(instruction, request: request, rect: bounds) else {
                    request.finish(with: CutError("No decoded frame was available."))
                    return
                }
                context.render(frame, to: buffer, bounds: bounds, colorSpace: colorSpace)
                request.finish(withComposedVideoFrame: buffer)
            }
        }
    }
    private func composite(_ info: FrameInstruction, request: AVAsynchronousVideoCompositionRequest, rect: CGRect)
        -> CIImage?
    {
        let t = request.compositionTime.seconds
        let p = info.project
        guard !info.scenes.isEmpty else { return nil }
        let scene = info.scenes[max(0, TimelineIndex.floor(t + 0.00001, in: info.scenes, by: { $0.start }))]
        let base = CIImage(color: .black).cropped(to: rect)
        let active = p.layers.filter { $0.start <= t && $0.end > t }
        let split = active.contains(where: { $0.kind == .video && $0.mode == .split })
        var main = rect
        if split { main.size.height *= 0.5 }
        let c = scene.clip
        var scale = c.zoom
        if p.punch {
            let beat = t.truncatingRemainder(dividingBy: 4.4)
            scale *= 1 + 0.15 * min((beat - 2.1) / 0.12, (4.05 - beat) / 0.14).clamped(0, 1)
        }
        func plate(_ track: TrackFrame, fill: CGRect, zoom: Double = 1, x: Double = 0, y: Double = 0, fit: Bool = false)
            -> CIImage?
        {
            guard let raw = request.sourceFrame(byTrackID: track.id) else { return nil }
            let m = track.transform
            var plane = CIImage(cvPixelBuffer: raw).transformed(
                by: CGAffineTransform(a: m.a, b: -m.b, c: -m.c, d: m.d, tx: 0, ty: 0))
            let dx = fill.width / plane.extent.width
            let dy = fill.height / plane.extent.height
            let factor = (fit ? min(dx, dy) : max(dx, dy)) * zoom
            plane = plane.transformed(by: CGAffineTransform(scaleX: factor, y: factor))
            let e = plane.extent
            let tx = fill.midX - e.midX + x * max(0, e.width - fill.width) / 2
            let ty = fill.midY - e.midY - y * max(0, e.height - fill.height) / 2
            return plane.transformed(by: CGAffineTransform(translationX: tx, y: ty)).cropped(to: fill)
        }
        guard var video = plate(scene.frame, fill: main, zoom: scale, x: c.panX, y: c.panY, fit: c.fit) else {
            return nil
        }
        switch p.look {
        case .clean: break
        case .glow:
            video = video.applyingFilter(
                "CITemperatureAndTint",
                parameters: ["inputNeutral": CIVector(x: 7200, y: 0), "inputTargetNeutral": CIVector(x: 6200, y: 0)])
        case .chrome: video = video.applyingFilter("CIPhotoEffectChrome")
        case .mono: video = video.applyingFilter("CIPhotoEffectNoir")
        case .dusk: video = video.applyingFilter("CIPhotoEffectProcess")
        case .bright:
            video = video.applyingFilter(
                "CIColorControls",
                parameters: ["inputSaturation": 1.24, "inputContrast": 1.06, "inputBrightness": 0.025])
        case .faded: video = video.applyingFilter("CIPhotoEffectFade")
        }
        if p.fade {
            let d = min(t - scene.start, c.length - (t - scene.start))
            let alpha = (d / min(0.20, c.length * 0.32)).clamped(0, 1)
            video = video.applyingFilter(
                "CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: alpha)])
        }
        var frame = video.composited(over: base)
        for layer in active where layer.kind == .video {
            guard let source = info.overlays[layer.id] else { continue }
            var bounds = rect
            switch layer.mode {
            case .full: break
            case .split:
                bounds.origin.y = rect.height / 2
                bounds.size.height /= 2
            case .pip:
                let w = rect.width * 0.42 * layer.scale
                let h = min(rect.height * 0.8, w * 1.25)
                bounds = CGRect(
                    x: rect.width * layer.x - w / 2, y: rect.height * (1 - layer.y) - h / 2, width: w, height: h)
            }
            if let overlay = plate(source, fill: bounds) { frame = overlay.composited(over: frame) }
        }
        func paint(_ image: UIImage?, x: Double, y: Double, factor: Double = 1) {
            guard let source = image?.cgImage else { return }
            var label = CIImage(cgImage: source)
            let ratio = min(1.0, rect.width * 0.97 / label.extent.width) * factor
            label = label.transformed(by: CGAffineTransform(scaleX: ratio, y: ratio))
            label = label.transformed(
                by: CGAffineTransform(
                    translationX: (rect.width * x - label.extent.midX).rounded(),
                    y: (rect.height * (1 - y) - label.extent.midY).rounded()))
            frame = label.composited(over: frame)
        }
        let unit = min(rect.height, rect.width) / 540
        for layer in active where layer.kind == .sticker || layer.kind == .text {
            let size = (layer.kind == .sticker ? 102.0 : 38.0) * layer.scale * unit
            let image = ink.title(
                layer.text, size: size, color: layer.color, width: rect.width * 0.92, emoji: layer.kind == .sticker)
            let f = ((t - layer.start) / 0.18).clamped(0, 1)
            paint(
                image, x: layer.x, y: layer.y,
                factor: layer.animated ? 1 - 0.24 * pow(1 - f, 3) + 0.045 * sin(f * .pi) : 1)
        }
        if p.captions, let phrase = Phrase.at(t, in: info.phrases) {
            let index = phrase.words.lastIndex(where: { $0.start <= t }) ?? 0
            let age = t - phrase.words[index].start
            let effect = p.brand.style == .pop || p.brand.style == .blast
            let bounce = effect ? 1 + 0.055 * sin((age / 0.17).clamped(0, 1) * .pi) : 1.0
            paint(
                ink.caption(
                    phrase.words.map(\.text), active: index, brand: p.brand, size: unit * 45 * p.captionScale,
                    width: rect.width * 0.93), x: 0.5, y: p.captionY, factor: bounce)
        }
        if !p.brand.handle.isEmpty {
            paint(
                ink.title(p.brand.handle, size: unit * 19, color: "FFFFFF", width: rect.width * 0.4, emoji: false),
                x: 0.76, y: 0.082)
        }
        return frame.cropped(to: rect)
    }
}
