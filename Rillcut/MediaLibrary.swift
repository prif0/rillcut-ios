import AVFoundation
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct IncomingMovie: Transferable {
    var url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { file in
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                .appendingPathExtension(file.file.pathExtension)
            try FileManager.default.copyItem(at: file.file, to: temp)
            return IncomingMovie(url: temp)
        }
    }
}

enum Inspector {
    static func ingest(_ source: URL, temporary: Bool, audio: Bool, title: String) async throws -> Media {
        let scope = source.startAccessingSecurityScopedResource()
        defer {
            if scope { source.stopAccessingSecurityScopedResource() }
            if temporary { try? FileManager.default.removeItem(at: source) }
        }
        let id = UUID()
        let name = id.uuidString + "." + (source.pathExtension.isEmpty ? (audio ? "m4a" : "mov") : source.pathExtension)
        let url = Disk.base.appendingPathComponent(name)
        if temporary {
            try FileManager.default.moveItem(at: source, to: url)
        } else {
            try FileManager.default.copyItem(at: source, to: url)
        }
        var accepted = false
        defer { if !accepted { try? FileManager.default.removeItem(at: url) } }
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let duration = try await asset.load(.duration).seconds
        let track = try await asset.loadTracks(withMediaType: .audio).first
        let hasVideo = try await !asset.loadTracks(withMediaType: .video).isEmpty
        guard duration.isFinite, duration > 0.09, audio ? track != nil : hasVideo else {
            throw CutError(
                audio
                    ? "Choose a file with playable audio."
                    : "Choose a playable video at least a tenth of a second long.")
        }
        let bytes = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        var item = Media(
            id: id, title: title, file: name, duration: duration,
            bytes: Int64(bytes), isAudio: audio, hasSound: track != nil, peaks: [], frames: 0)
        if let track { item.peaks = (try? envelope(asset, track: track)) ?? [] }
        try Task.checkCancellation()
        if !audio {
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 600, height: 690)
            generator.requestedTimeToleranceAfter = 0.25.cm
            generator.requestedTimeToleranceBefore = 0.25.cm
            let count = min(18, max(1, Int(duration / 1.35)))
            for i in 0..<count {
                let time = min(duration * 0.9, (Double(i) + 0.16) * duration / Double(count))
                if let frame = try? await generator.image(at: time.cm).image,
                    let data = UIImage(cgImage: frame).jpegData(compressionQuality: 0.78)
                {
                    try data.write(to: item.thumbnail(item.frames), options: .atomic)
                    item.frames += 1
                }
                generator.maximumSize = CGSize(width: 144, height: 164)
            }
        }
        accepted = true
        return item
    }
    static func envelope(_ asset: AVAsset, track: AVAssetTrack) throws -> [Float] {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderAudioMixOutput(
            audioTracks: [track],
            audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16, AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsFloatKey: false, AVLinearPCMIsNonInterleaved: false,
            ])
        guard reader.canAdd(output) else { return [] }
        reader.add(output)
        guard reader.startReading() else { return [] }
        var data = [Float]()
        var total = 0.0
        var count = 0
        let window = Int(16000 * AutoCut.step)
        while let sample = output.copyNextSampleBuffer() {
            if Task.isCancelled {
                reader.cancelReading()
                return []
            }
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            let n = CMBlockBufferGetDataLength(block)
            var pcm = [Int16](repeating: 0, count: n / 2)
            guard n % 2 == 0, n > 0 else { continue }
            let status = pcm.withUnsafeMutableBytes { p in
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: n, destination: p.baseAddress!)
            }
            guard status == kCMBlockBufferNoErr else { continue }
            for v in pcm {
                let x = Double(v) / 32768
                total += x * x
                count += 1
                if count == window {
                    data.append(Float(sqrt(total / Double(window))))
                    count = 0
                    total = 0
                }
            }
        }
        if count > 0 { data.append(Float(sqrt(total / Double(count)))) }
        return data
    }
}

struct Catalog: Codable {
    var brands = Brand.starter
    var media = [Media]()
    var projects = [Project]()
}

@MainActor final class Library: ObservableObject {
    @Published private(set) var catalog = Catalog()
    @Published var error: String?
    @Published var progress: String?
    private var canWrite = true
    var media: [UUID: Media] { Dictionary(uniqueKeysWithValues: catalog.media.map { ($0.id, $0) }) }
    init() {
        if FileManager.default.fileExists(atPath: Disk.base.appendingPathComponent("library.json").path) {
            do { catalog = try Disk.read(Catalog.self, from: "library.json") } catch {
                canWrite = false
                self.error =
                    "The library could not be opened. Your files have been kept. Unlock this iPhone and reopen Rillcut."
            }
        }
    }
    func save() {
        guard canWrite else { return }
        do { try Disk.write(catalog, to: "library.json") } catch {
            self.error = "Couldn’t save the library. Check free space on this iPhone."
        }
    }
    func put(_ project: Project) {
        catalog.projects.removeAll { $0.id == project.id }
        catalog.projects.insert(project, at: 0)
        save()
    }
    func put(_ brand: Brand) {
        if let i = catalog.brands.firstIndex(where: { $0.id == brand.id }) {
            catalog.brands[i] = brand
        } else {
            catalog.brands.insert(brand, at: 0)
        }
        save()
    }
    func deleteBrand(_ id: UUID) {
        catalog.brands.removeAll { $0.id == id }
        save()
    }
    func deleteProjects(_ ids: Set<UUID>) {
        catalog.projects.removeAll { ids.contains($0.id) }
        save()
    }
    func remove(_ item: Media) {
        guard canWrite else { return }
        guard !catalog.projects.contains(where: { $0.assets.contains(item.id) }) else {
            error = "This asset belongs to an edit. Remove it from those projects before deleting it."
            return
        }
        catalog.media.removeAll { $0.id == item.id }
        save()
        try? FileManager.default.removeItem(at: item.url)
        for i in 0..<item.frames { try? FileManager.default.removeItem(at: item.thumbnail(i)) }
    }
    func fromPhotos(_ items: [PhotosPickerItem]) async -> [Media] {
        guard !items.isEmpty else { return [] }
        var result = [Media]()
        defer { progress = nil }
        for (i, selection) in items.enumerated() {
            progress = "Preparing clip \(i+1) of \(items.count)"
            do {
                guard let file = try await selection.loadTransferable(type: IncomingMovie.self) else {
                    throw CutError("Couldn’t load a video. Make sure it’s downloaded in Photos.")
                }
                let item = try await Inspector.ingest(
                    file.url, temporary: true, audio: false, title: "Clip \(catalog.media.count+1)")
                catalog.media.insert(item, at: 0)
                save()
                result.append(item)
            } catch { self.error = error.localizedDescription }
        }
        return result
    }
    func fromFiles(_ urls: [URL], audio: Bool) async -> [Media] {
        defer { progress = nil }
        var result = [Media]()
        for (i, file) in urls.enumerated() {
            progress = "Preparing file \(i+1) of \(urls.count)"
            do {
                let item = try await Inspector.ingest(
                    file, temporary: false, audio: audio, title: file.deletingPathExtension().lastPathComponent)
                catalog.media.insert(item, at: 0)
                save()
                result.append(item)
            } catch { self.error = error.localizedDescription }
        }
        return result
    }
    func transcribe(_ project: Project, locale: String, force: Bool = false) async throws {
        let ids = Set(project.clips.map(\.source))
        let files = catalog.media.filter { ids.contains($0.id) && $0.hasSound }
        guard !files.isEmpty else { throw CutError("No audio track found. Add a speaking clip to create captions.") }
        for item in files where force || item.words.isEmpty || item.language != locale {
            let words = try await Transcript.recognize(item, locale: locale)
            if let i = catalog.media.firstIndex(where: { $0.id == item.id }), !words.isEmpty {
                catalog.media[i].words = words
                catalog.media[i].language = locale
                save()
            }
        }
        if project.transcript(media).isEmpty {
            throw CutError("No speech was recognized. Check the spoken language or add text by hand.")
        }
    }
}
