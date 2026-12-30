import AVFoundation
import SwiftUI
import UIKit
import XCTest

@testable import Rillcut

final class RenderTests: XCTestCase {
    private func sampleMovie() async throws -> URL {
        let target = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        let writer = try AVAssetWriter(outputURL: target, fileType: .mov)
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: 320, AVVideoHeightKey: 180,
            ])
        input.transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 180, ty: 0)
        let buffers = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 180,
            ])
        writer.add(input)
        guard writer.startWriting() else { throw CutError("Can’t prepare test movie") }
        writer.startSession(atSourceTime: .zero)
        for n in 0..<60 {
            var attempts = 0
            while !input.isReadyForMoreMediaData && attempts < 2000 {
                try await Task.sleep(nanoseconds: 2_000_000)
                attempts += 1
            }
            let pool = try XCTUnwrap(buffers.pixelBufferPool)
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            let b = try XCTUnwrap(buffer)
            CVPixelBufferLockBaseAddress(b, [])
            let raw = try XCTUnwrap(CVPixelBufferGetBaseAddress(b))
            for y in 0..<180 {
                let row = raw.advanced(by: y * CVPixelBufferGetBytesPerRow(b)).assumingMemoryBound(to: UInt32.self)
                for x in 0..<320 { row[x] = x < 50 + n ? 0xFFFF_9955 : (y < 90 ? 0xFF5D_41AF : 0xFF12_6FA7) }
            }
            CVPixelBufferUnlockBaseAddress(b, [])
            guard buffers.append(b, withPresentationTime: CMTime(value: CMTimeValue(n), timescale: 30)) else {
                throw CutError("Can’t append a frame")
            }
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
        return target
    }
    private func fixture() async throws -> (Media, Project) {
        let file = try await sampleMovie()
        var asset = try await Inspector.ingest(file, temporary: true, audio: false, title: "Test")
        asset.words = [Word(start: 0.15, end: 0.7, text: "Rillcut"), Word(start: 0.75, end: 1.25, text: "Test")]
        let c = Clip(source: asset.id, input: 0, output: 1.8)
        var project = Project(name: "Test", clips: [c])
        project.captions = true
        project.punch = true
        project.brand.style = .neon
        project.layers = [
            Layer(kind: .text, start: 0, length: 1.6, text: "On device"),
            Layer(kind: .video, start: 0.6, length: 0.65, media: asset.id, x: 0.75, y: 0.55, scale: 0.7),
        ]
        _ = project.split(at: 0.8)
        return (asset, project)
    }
    private func clean(_ m: Media) {
        try? FileManager.default.removeItem(at: m.url)
        for i in 0..<m.frames { try? FileManager.default.removeItem(at: m.thumbnail(i)) }
    }
    func testRenderWithCaptionsAndOverlay() async throws {
        let (m, p) = try await fixture()
        defer { clean(m) }
        XCTAssertGreaterThan(m.frames, 0)
        let movie = try await Composer.make(p, media: [m.id: m], short: 720, fps: 30)
        let url = try await Encoder().write(movie, spec: ExportSpec(short: 720)) { _ in }
        defer { try? FileManager.default.removeItem(at: url) }
        let result = AVURLAsset(url: url)
        let duration = try await result.load(.duration)
        XCTAssertEqual(duration.seconds, 1.8, accuracy: 0.12)
        let generator = AVAssetImageGenerator(asset: result)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = 0.1.cm
        let frame = try await generator.image(at: 0.85.cm).image
        XCTAssertEqual(frame.width, 720)
        XCTAssertEqual(frame.height, 1280)
        let snap = XCTAttachment(image: UIImage(cgImage: frame))
        snap.name = "rotated-720p-with-inset-and-captions"
        snap.lifetime = .keepAlways
        add(snap)
        let file = XCTAttachment(contentsOfFile: url)
        file.name = "rendered"
        file.lifetime = .keepAlways
        add(file)
    }
    @MainActor func testPlayerBecomesReady() async throws {
        let (m, p) = try await fixture()
        defer { clean(m) }
        let movie = try await Composer.make(p, media: [m.id: m])
        let item = movie.item
        let player = AVPlayer(playerItem: item)
        let layer = AVPlayerLayer(player: player)
        layer.frame = CGRect(x: 0, y: 0, width: 224, height: 400)
        let parent = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        parent?.layer.addSublayer(layer)
        defer {
            layer.removeFromSuperlayer()
            player.pause()
        }
        player.play()
        for _ in 0..<160 {
            if item.status == .failed || (layer.isReadyForDisplay && player.currentTime().seconds > 0.15) { break }
            try await Task.sleep(nanoseconds: 75_000_000)
        }
        XCTAssertEqual(item.status, .readyToPlay, item.error?.localizedDescription ?? "Player unavailable")
        XCTAssertTrue(layer.isReadyForDisplay)
        XCTAssertGreaterThan(player.currentTime().seconds, 0.1)
    }
    private func noiseFixture() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".caf")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1))
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let pcm = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 88200))
        pcm.frameLength = 88200
        let samples = try XCTUnwrap(pcm.floatChannelData)[0]
        var random: UInt32 = 7093
        for i in 0..<88200 {
            random = random &* 1_664_525 &+ 1_013_904_223
            samples[i] = (25000..<58000).contains(i) ? 0 : (Float(random >> 16) / 65535.0 - 0.5) * 0.18
        }
        try file.write(from: pcm)
        return url
    }
    func testMixedAudioAndTranscode() async throws {
        let (m, sample) = try await fixture()
        defer { clean(m) }
        let bed = try await Inspector.ingest(try noiseFixture(), temporary: true, audio: true, title: "Noise check")
        defer { clean(bed) }
        XCTAssertGreaterThan(bed.peaks.count, 80)
        XCTAssertEqual(AutoCut.silence(bed, pause: 0.4, threshold: -38).count, 1)
        var p = sample
        p.layers.append(Layer(kind: .audio, start: 0, length: p.duration, media: bed.id, volume: 0.55))
        let movie = try await Composer.make(p, media: [m.id: m, bed.id: bed], short: 540, fps: 24)
        let encoder = Encoder()
        let mp4 = try await encoder.write(movie, spec: ExportSpec(short: 540, fps: 24)) { _ in }
        defer { try? FileManager.default.removeItem(at: mp4) }
        let result = AVURLAsset(url: mp4)
        let audio = try await result.loadTracks(withMediaType: .audio)
        let picture = try await result.loadTracks(withMediaType: .video)
        XCTAssertEqual(audio.count, 1)
        XCTAssertEqual(picture.count, 1)
        let aac = try await Encoder.writeAudio(movie)
        defer { try? FileManager.default.removeItem(at: aac) }
        let duration = try await AVURLAsset(url: aac).load(.duration)
        XCTAssertEqual(duration.seconds, p.duration, accuracy: 0.14)
    }
    func testCancelledRender() async throws {
        let (m, p) = try await fixture()
        defer { clean(m) }
        let movie = try await Composer.make(p, media: [m.id: m])
        let encoder = Encoder()
        encoder.cancel()
        do {
            _ = try await encoder.write(movie, spec: ExportSpec()) { _ in }
            XCTFail("Cancelled export returned a file")
        } catch is CancellationError {}
    }
    @MainActor func testCanvasLayouts() async throws {
        let (m, p) = try await fixture()
        defer { clean(m) }
        var different = p
        for aspect in Aspect.allCases {
            different.aspect = aspect
            let item = try await Composer.make(different, media: [m.id: m])
            let renderer = AVAssetImageGenerator(asset: item.asset)
            renderer.videoComposition = item.picture
            let frame = try await renderer.image(at: 0.5.cm).image
            XCTAssertEqual(frame.width, Int(item.picture.renderSize.width))
            XCTAssertEqual(frame.height, Int(item.picture.renderSize.height))
        }
    }
    @MainActor func testHomeLayout() async throws {
        let surface = Studio().environmentObject(Library()).environmentObject(Assistant())
        try await capture(surface, named: "first-run")
    }
    @MainActor func testEditingControls() async throws {
        let url = try await sampleMovie()
        defer { try? FileManager.default.removeItem(at: url) }
        let library = Library()
        let imported = await library.fromFiles([url], audio: false)
        let clip = try XCTUnwrap(imported.first)
        defer { library.remove(clip) }
        let project = Project(
            name: "Studio session", clips: [Clip(source: clip.id, input: 0, output: 1.8)],
            layers: [Layer(kind: .text, start: 0, length: 1.2, text: "On device")])
        let ai = Assistant()
        let session = EditSession(project: project, library: library)
        session.time = 0.7
        session.split()
        XCTAssertEqual(session.project.clips.count, 2)
        session.undo()
        XCTAssertEqual(session.project.clips.count, 1)
        session.redo()
        XCTAssertEqual(session.project.clips.count, 2)
        XCTAssertEqual(session.time, 0.7, accuracy: 0.03)
        session.close()
        library.deleteProjects([project.id])
        let editor = Editor(project: project, library: library).environmentObject(library).environmentObject(ai)
        try await capture(editor, named: "timeline")
        try await capture(
            CaptionPanel(session: session).environmentObject(library).environmentObject(ai), named: "caption-styles")
        try await capture(
            ExportPanel(session: session).environmentObject(library).environmentObject(ai), named: "export-options")
    }
    @MainActor private func capture<Content: View>(_ surface: Content, named name: String) async throws {
        let controller = UIHostingController(rootView: surface.preferredColorScheme(.dark).tint(.iris))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let host = UIWindow(windowScene: scene)
        host.rootViewController = controller
        host.isHidden = false
        defer { host.isHidden = true }
        try await Task.sleep(nanoseconds: 450_000_000)
        let view = try XCTUnwrap(controller.view)
        view.layoutIfNeeded()
        let image = UIGraphicsImageRenderer(bounds: view.bounds).image { _ in
            view.drawHierarchy(in: view.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
