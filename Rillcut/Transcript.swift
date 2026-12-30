import AVFoundation
import Speech

enum Transcript {
    static let languages = [
        ("en-US", "English (US)"), ("en-GB", "English (UK)"), ("es-ES", "Spanish"), ("pt-BR", "Portuguese"),
        ("fr-FR", "French"), ("de-DE", "German"), ("it-IT", "Italian"), ("nl-NL", "Dutch"),
        ("ja-JP", "Japanese"), ("ko-KR", "Korean"), ("zh-CN", "Mandarin"), ("hi-IN", "Hindi"),
    ]
    static func recognize(_ m: Media, locale: String) async throws -> [Word] {
        let language = Locale(identifier: locale)
        let asset = AVURLAsset(url: m.url)
        if #available(iOS 26, *), SpeechTranscriber.isAvailable,
            let supported = await SpeechTranscriber.supportedLocale(equivalentTo: language)
        {
            do {
                let url = try await audio(asset, start: 0, duration: m.duration)
                defer { try? FileManager.default.removeItem(at: url) }
                let words = try await modern(url, locale: supported)
                if !words.isEmpty { return words }
            } catch is CancellationError { throw CancellationError() } catch
            { /* The local dictation model can still be available. */  }
        }
        let status = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard status == .authorized else {
            throw CutError("Allow Speech Recognition for Rillcut in Settings to create captions.")
        }
        guard let speech = SFSpeechRecognizer(locale: language), speech.supportsOnDeviceRecognition else {
            throw CutError(
                "On-device speech is unavailable for this language. Download its dictation model or choose another language."
            )
        }
        var words = [Word]()
        var start = 0.0
        while start < m.duration - 0.05 {
            try Task.checkCancellation()
            let length = min(45, m.duration - start)
            let url = try await audio(asset, start: start, duration: length)
            defer { try? FileManager.default.removeItem(at: url) }
            let part = try await LocalSpeech().read(speech, file: url, base: start)
            words.append(contentsOf: part)
            start += length
        }
        return words
    }
    private static func audio(_ asset: AVAsset, start: Double, duration: Double) async throws -> URL {
        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw CutError("Can’t prepare the audio track.")
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
        exporter.outputURL = url
        exporter.outputFileType = .m4a
        exporter.timeRange = CMTimeRange(start: start.cm, duration: duration.cm)
        await exporter.export()
        guard exporter.status == .completed else {
            try? FileManager.default.removeItem(at: url)
            throw CutError("Unable to read this audio track.")
        }
        return url
    }
    @available(iOS 26, *)
    private static func modern(_ url: URL, locale: Locale) async throws -> [Word] {
        let transcriber = SpeechTranscriber(
            locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange])
        if let install = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await install.downloadAndInstall()
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let file = try AVAudioFile(forReading: url)
        let collect = Task { () throws -> [Word] in
            var output = [Word]()
            for try await result in transcriber.results {
                guard result.isFinal else { continue }
                let text = result.text
                for run in text.runs {
                    let phrase = String(text[run.range].characters)
                    let words = phrase.split(whereSeparator: \.isWhitespace)
                    guard let range = run.audioTimeRange, !words.isEmpty else { continue }
                    let stride = range.duration.seconds / Double(words.count)
                    for (i, s) in words.enumerated() {
                        let start = range.start.seconds + stride * Double(i)
                        if s.allSatisfy(\.isPunctuation), !output.isEmpty {
                            output[output.count - 1].text += s
                        } else if start.isFinite && stride.isFinite {
                            output.append(Word(start: start, end: start + max(0.04, stride), text: String(s)))
                        }
                    }
                }
            }
            return output
        }
        do {
            if let end = try await analyzer.analyzeSequence(from: file) {
                try await analyzer.finalizeAndFinish(through: end)
            } else {
                await analyzer.cancelAndFinishNow()
            }
            return try await collect.value
        } catch {
            collect.cancel()
            await analyzer.cancelAndFinishNow()
            throw error
        }
    }
}

private final class LocalSpeech: @unchecked Sendable {
    private var job: SFSpeechRecognitionTask?
    private let lock = NSLock()
    private var completion: CheckedContinuation<[Word], Error>?
    private func finish(_ result: Result<[Word], Error>) {
        lock.lock()
        let pending = completion
        completion = nil
        lock.unlock()
        pending?.resume(with: result)
    }
    func read(_ engine: SFSpeechRecognizer, file: URL, base: Double) async throws -> [Word] {
        let request = SFSpeechURLRecognitionRequest(url: file)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        request.taskHint = .dictation
        defer {
            job?.cancel()
            job = nil
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in
                lock.lock()
                completion = c
                lock.unlock()
                job = engine.recognitionTask(with: request) { [weak self] response, error in
                    if let response, response.isFinal {
                        let words = response.bestTranscription.segments.map {
                            Word(
                                start: base + $0.timestamp, end: base + $0.timestamp + max(0.04, $0.duration),
                                text: $0.substring)
                        }
                        self?.finish(.success(words))
                    } else if let error {
                        let e = error as NSError
                        if e.code == 1110 {
                            self?.finish(.success([]))
                        } else {
                            self?.finish(
                                .failure(
                                    CutError("On-device transcription failed. Check the language and dictation model."))
                            )
                        }
                    }
                }
                DispatchQueue.global().asyncAfter(deadline: .now() + 95) { [weak self] in
                    self?.finish(.failure(CutError("Speech recognition timed out. Try a shorter clip.")))
                }
                if Task.isCancelled { finish(.failure(CancellationError())) }
            }
        } onCancel: {
            self.finish(.failure(CancellationError()))
        }
    }
}
