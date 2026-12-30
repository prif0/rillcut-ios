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
        let surface = Studio().environmentObject(Library()).environmentObject(Assistant()).preferredColorScheme(.dark)
        let controller = UIHostingController(rootView: surface)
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
        attachment.name = "first-run"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
