@preconcurrency import AVFoundation
import Photos

struct ExportSpec: Equatable {
    var short = 1080
    var fps = 30
    var quality = "High"
    var hevc = false
    var mov = false
    var bitrate: Int {
        let rate = quality == "Standard" ? 4.2 : (quality == "High" ? 7.5 : 14)
        return Int(rate * 1_000_000 * pow(Double(short) / 1080, 1.75) * sqrt(Double(fps) / 30) * (hevc ? 0.72 : 1))
    }
    func estimate(_ seconds: Double) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(seconds * (Double(bitrate) + 192000) / 8), countStyle: .file)
    }
}

final class Encoder: @unchecked Sendable {
    private let lock = NSLock()
    private var isCancelled = false
    private var cancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isCancelled
    }
    func cancel() {
        lock.lock()
        isCancelled = true
        lock.unlock()
    }
    func write(_ movie: Movie, spec: ExportSpec, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        if cancelled { throw CancellationError() }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(
            "Rillcut-\(UUID().uuidString)." + (spec.mov ? "mov" : "mp4"))
        var success = false
        defer { if !success { try? FileManager.default.removeItem(at: url) } }
        let reader = try AVAssetReader(asset: movie.asset)
        let writer = try AVAssetWriter(outputURL: url, fileType: spec.mov ? .mov : .mp4)
        writer.shouldOptimizeForNetworkUse = true
        let videoTracks = try await movie.asset.loadTracks(withMediaType: .video)
        let audioTracks = try await movie.asset.loadTracks(withMediaType: .audio)
        let duration = movie.asset.duration.seconds
        let videoRead = AVAssetReaderVideoCompositionOutput(
            videoTracks: videoTracks,
            videoSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ])
        videoRead.videoComposition = movie.picture
        videoRead.alwaysCopiesSampleData = false
        let size = movie.picture.renderSize
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: spec.hevc ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: spec.bitrate,
                AVVideoExpectedSourceFrameRateKey: spec.fps,
                AVVideoMaxKeyFrameIntervalKey: spec.fps * 2,
            ],
        ]
        guard writer.canApply(outputSettings: videoSettings, forMediaType: .video) else {
            throw CutError("This codec and resolution aren’t available on this iPhone. Try 1080p or H.264.")
        }
        let videoWrite = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        var streams = [(AVAssetReaderOutput, AVAssetWriterInput)]()
        streams.append((videoRead, videoWrite))
        if !audioTracks.isEmpty {
            let a = AVAssetReaderAudioMixOutput(
                audioTracks: audioTracks,
                audioSettings: [
                    AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 2,
                    AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
                    AVLinearPCMIsNonInterleaved: false,
                ])
            a.audioMix = movie.mix
            let b = AVAssetWriterInput(
                mediaType: .audio,
                outputSettings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 2,
                    AVEncoderBitRateKey: 192000,
                ])
            streams.append((a, b))
        }
        for (out, input) in streams {
            guard reader.canAdd(out), writer.canAdd(input) else {
                throw CutError("The selected tracks can’t be exported together.")
            }
            reader.add(out)
            input.expectsMediaDataInRealTime = false
            writer.add(input)
        }
        guard writer.startWriting() else { throw writer.error ?? CutError("Couldn’t start the encoder.") }
        writer.startSession(atSourceTime: .zero)
        guard reader.startReading() else {
            writer.cancelWriting()
            throw reader.error ?? CutError("Couldn’t read the timeline.")
        }
        do {
            var finished = Array(repeating: false, count: streams.count)
            var last = -1.0
            var activity = Date()
            while finished.contains(false) {
                if cancelled || Task.isCancelled { throw CancellationError() }
                if writer.status == .failed || reader.status == .failed {
                    throw writer.error ?? reader.error ?? CutError("Couldn’t encode this movie.")
                }
                var consumed = false
                for (i, (out, input)) in streams.enumerated() where !finished[i] && input.isReadyForMoreMediaData {
                    try autoreleasepool {
                        if let sample = out.copyNextSampleBuffer() {
                            guard input.append(sample) else {
                                throw writer.error ?? CutError("Export stopped. Try another resolution.")
                            }
                            if i == 0 {
                                let fraction = CMSampleBufferGetPresentationTimeStamp(sample).seconds / duration
                                if fraction > last + 0.008 {
                                    last = fraction
                                    progress(min(0.99, fraction))
                                }
                            }
                        } else {
                            input.markAsFinished()
                            finished[i] = true
                        }
                    }
                    consumed = true
                }
                if consumed {
                    activity = Date()
                } else {
                    guard Date().timeIntervalSince(activity) < 60 else {
                        throw CutError("Encoding stalled. Try a lower resolution.")
                    }
                    try await Task.sleep(nanoseconds: 1_000_000)
                }
            }
            if cancelled { throw CancellationError() }
            guard reader.status != .failed else { throw reader.error ?? CutError("A frame couldn’t be decoded.") }
            await writer.finishWriting()
            guard writer.status == .completed else { throw writer.error ?? CutError("The movie file is incomplete.") }
            if cancelled { throw CancellationError() }
            progress(1)
            success = true
            return url
        } catch {
            if reader.status == .reading { reader.cancelReading() }
            if writer.status == .writing { writer.cancelWriting() }
            throw error
        }
    }
    static func writeAudio(_ movie: Movie) async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Rillcut-\(UUID().uuidString).m4a")
        let audio = try await movie.asset.loadTracks(withMediaType: .audio)
        guard !audio.isEmpty,
            let session = AVAssetExportSession(asset: movie.asset, presetName: AVAssetExportPresetAppleM4A)
        else {
            throw CutError("There’s no audible track to export. Check your clip volume or add audio.")
        }
        session.outputURL = url
        session.outputFileType = .m4a
        session.audioMix = movie.mix
        await withTaskCancellationHandler {
            await session.export()
        } onCancel: {
            session.cancelExport()
        }
        if session.status != .completed || Task.isCancelled {
            try? FileManager.default.removeItem(at: url)
            try Task.checkCancellation()
            throw session.error ?? CutError("Couldn’t export the audio track.")
        }
        return url
    }
    static func saveToPhotos(_ url: URL) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw CutError("Allow Add Photos in Settings, or share the finished movie to Files.")
        }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
        }
    }
}
