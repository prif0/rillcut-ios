import AVKit
import SwiftUI

enum Panel: Identifiable, Equatable {
    case assistant, add, append, audio, video, silence, caption, title, sticker, looks, canvas, export, rename, brand,
        settings
    case clip(UUID)
    case layer(UUID)
    var id: String { String(describing: self) }
}
struct Change: Identifiable {
    var id = UUID()
    var request: String
    var steps: [String]
    var online: Bool
}
@MainActor final class EditSession: ObservableObject {
    let library: Library
    @Published var project: Project
    @Published var panel: Panel?
    @Published var time = 0.0
    @Published var playing = false
    @Published var loading = false
    @Published var issue: String?
    @Published var message: String?
    @Published var busy: String?
    @Published var log: [Change] = []
    @Published var draft = ""
    @Published var history: [Project] = []
    @Published var future: [Project] = []
    @Published var expanded = false
    @Published var selected: UUID?
    let player = AVPlayer()
    private var ticker: Any?
    private var watch: NSKeyValueObservation?
    private var generation: Task<Void, Never>?
    private var note: Task<Void, Never>?
    private var operation: Task<Void, Never>?
    private var started = false
    var scrubbing = false
    var media: [UUID: Media] { library.media }
    var locale: String { UserDefaults.standard.string(forKey: "language") ?? "en-US" }
    init(project: Project, library: Library) {
        self.project = project
        self.library = library
        player.actionAtItemEnd = .pause
        player.automaticallyWaitsToMinimizeStalling = false
    }
    func open(_ ai: Assistant) {
        guard !started else { return }
        started = true
        ticker = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) {
            [weak self] at in
            Task { @MainActor in
                guard let self, !self.scrubbing, self.playing, !self.loading, at.seconds.isFinite else { return }
                self.time = at.seconds.clamped(0, self.project.duration)
                if self.time >= self.project.duration - 0.025
                    || (self.player.rate == 0 && self.time >= self.project.duration - 0.12)
                {
                    self.pause()
                }
            }
        }
        let request = project.initialPrompt ?? ""
        let first = project.initialPrompt != nil
        let pause = project.initialPause
        project.initialPause = nil
        project.initialPrompt = nil
        if first { library.put(project) }
        rebuild()
        guard first else { return }
        if project.captions || pause != nil || !request.isEmpty {
            run(request, ai: ai, initial: true, firstPause: pause)
        }
    }
    func close() {
        pause()
        started = false
        generation?.cancel()
        operation?.cancel()
        note?.cancel()
        watch = nil
        if let ticker {
            player.removeTimeObserver(ticker)
            self.ticker = nil
        }
        player.replaceCurrentItem(with: nil)
    }
    func show(_ p: Panel) {
        pause()
        panel = p
    }
    func pause() {
        playing = false
        player.pause()
    }
    func play() {
        guard !loading else { return }
        if playing {
            pause()
            return
        }
        if time >= project.duration - 0.06 { seek(0) }
        playing = true
        player.play()
    }
    func seek(_ t: Double, loose: Bool = false) {
        let target = t.clamped(0, project.duration)
        time = target
        let tolerance = loose ? 0.05.cm : CMTime.zero
        player.seek(
            to: min(target, max(0, project.duration - 0.025)).cm, toleranceBefore: tolerance, toleranceAfter: tolerance)
    }
    func toast(_ value: String) {
        note?.cancel()
        message = value
        note = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_700_000_000)
            if !Task.isCancelled { self?.message = nil }
        }
    }
    func rebuild() {
        generation?.cancel()
        pause()
        loading = true
        let p = project
        let lookup = media
        generation = Task { [weak self] in
            do {
                let movie = try await Composer.make(p, media: lookup)
                try Task.checkCancellation()
                guard let self else { return }
                let item = movie.item
                self.watch = item.observe(\.status, options: [.new]) { [weak self] value, _ in
                    if value.status == .failed {
                        Task { @MainActor in
                            guard self?.player.currentItem === value else { return }
                            self?.issue = value.error?.localizedDescription ?? "The preview couldn’t open."
                        }
                    }
                }
                self.player.replaceCurrentItem(with: item)
                self.loading = false
                self.seek(self.time)
            } catch {
                if !Task.isCancelled {
                    self?.loading = false
                    self?.issue = error.localizedDescription
                }
            }
        }
    }
    func commit(_ new: Project, notice: String? = nil, seekTo: Double? = nil) {
        guard !new.clips.isEmpty else {
            issue = "Keep at least one video in the project."
            return
        }
        guard new != project else {
            if let notice { toast(notice) }
            return
        }
        history.append(project)
        if history.count > 45 { history.removeFirst() }
        future.removeAll()
        install(new, at: seekTo ?? time)
        if let notice { toast(notice) }
    }
    private func install(_ new: Project, at: Double) {
        var p = new
        p.normalize()
        p.date = Date()
        project = p
        time = at.clamped(0, p.duration)
        library.put(p)
        rebuild()
    }
    func undo() {
        if let previous = history.popLast() {
            future.append(project)
            install(previous, at: time)
            toast("Undone")
        }
    }
    func redo() {
        if let next = future.popLast() {
            history.append(project)
            install(next, at: time)
            toast("Redone")
        }
    }
    func split() {
        var p = project
        guard p.split(at: time) else {
            toast("Move the playhead inside a clip to split.")
            return
        }
        commit(p, notice: "Clip split")
    }
    func trim(_ id: UUID, left: Bool, seconds: Double) {
        var p = project
        guard let i = p.clips.firstIndex(where: { $0.id == id }), let original = media[p.clips[i].source] else {
            return
        }
        var c = p.clips[i]
        if left {
            c.input = (c.input + seconds * c.speed).clamped(0, c.output - 0.08 * c.speed)
        } else {
            c.output = (c.output + seconds * c.speed).clamped(c.input + 0.08 * c.speed, original.duration)
        }
        guard c.length >= 0.055, c.input >= 0, c.output <= original.duration + 0.0001 else { return }
        p.clips[i] = c
        commit(p, notice: "Clip trimmed", seekTo: left ? p.boundaries[i] : max(0, p.boundaries[i + 1] - 0.05))
    }
    func append(_ file: Media) {
        var p = project
        p.clips.append(Clip(source: file.id, input: 0, output: file.duration))
        commit(p, notice: "Clip added", seekTo: project.duration)
    }
    func attach(_ m: Media, kind: LayerKind) {
        var p = project
        let at = time > p.duration - 0.1 ? 0 : time
        let layer = Layer(
            kind: kind, start: at, length: min(m.duration, p.duration - at), text: m.title, media: m.id,
            x: kind == .video ? 0.7 : 0.5, y: 0.26, volume: kind == .audio ? 0.28 : 0)
        p.layers.append(layer)
        commit(p, notice: kind.rawValue + " added", seekTo: at)
    }
    func transcribe(force: Bool = false) async throws {
        try await library.transcribe(project, locale: locale, force: force)
        objectWillChange.send()
        rebuild()
    }
    func stopOperation() { operation?.cancel() }
    func run(_ text: String, ai: Assistant, initial: Bool = false, firstPause: Double? = nil) {
        guard busy == nil else { return }
        let prompt = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if prompt.isEmpty && !initial {
            show(.assistant)
            return
        }
        pause()
        let cloud = ai.online && !prompt.isEmpty
        draft = ""
        busy = "Reading timeline…"
        operation = Task {
            defer { busy = nil }
            var changes: [String] = []
            var warning: String?
            var p = project
            var speechTried = false
            @MainActor func readSpeech() async {
                if speechTried { return }
                speechTried = true
                busy = "Transcribing on this iPhone…"
                do { try await library.transcribe(p, locale: locale) } catch { warning = error.localizedDescription }
            }
            if (initial && p.captions) || (cloud && ai.shareWords) { await readSpeech() }
            if Task.isCancelled { return }
            var plan = EditPlan()
            if !prompt.isEmpty {
                busy = cloud ? "Planning with ChatGPT…" : "Applying your instructions…"
                do { plan = try await ai.plan(prompt, project: p, media: media) } catch {
                    if !Task.isCancelled {
                        warning = error.localizedDescription
                        draft = prompt
                    }
                }
            }
            if plan.captions == true || plan.style != nil || plan.fillers == true || plan.retakes == true {
                await readSpeech()
            }
            if Task.isCancelled { return }
            if plan.pause == nil { plan.pause = firstPause }
            changes += plan.apply(&p, media: media)
            if speechTried {
                let count = p.transcript(media).count
                if count > 0 {
                    changes.append("\(count) timed words")
                } else {
                    p.captions = false
                    changes.removeAll { $0 == "Captions on" }
                }
            }
            if p != project { commit(p) } else if speechTried { rebuild() }
            if changes.isEmpty {
                if plan.pause != nil || plan.retakes == true || plan.fillers == true {
                    changes.append("No matching gaps or words found")
                } else if !initial && warning == nil {
                    changes.append("No change. Try “cut pauses” or “neon captions”.")
                }
            }
            if let warning { changes.append(warning) }
            if !changes.isEmpty {
                log.append(Change(request: prompt.isEmpty ? "First pass" : prompt, steps: changes, online: cloud))
                if !initial || warning != nil { show(.assistant) } else { toast(changes.joined(separator: " · ")) }
            }
        }
    }
}
