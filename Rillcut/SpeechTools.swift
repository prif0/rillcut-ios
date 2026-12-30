import SwiftUI

struct SilencePanel: View {
    @ObservedObject var session: EditSession
    @State private var gate = -38.0
    @State private var duration = 0.55
    @State private var gaps = true
    @State private var fillers = false
    @State private var repeats = false
    @State private var busy = false
    var predicted: String {
        var copy = session.project
        let n = AutoCut.apply(
            to: &copy, media: session.media, pause: gaps ? duration : nil, threshold: gate, fillers: fillers,
            repeats: repeats)
        return String(format: "%d cuts · %.1f s shorter", n, session.project.duration - copy.duration)
    }
    var body: some View {
        ZStack {
            VStack(spacing: 14) {
                PanelTop(title: "Auto cut")
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(predicted).font(.title2.bold().monospacedDigit())
                        Text("The estimate uses the current transcript. You can undo all these cuts in one step.")
                            .font(.subheadline).foregroundStyle(Color.note)
                        Toggle("Trim silence", isOn: $gaps)
                        if gaps {
                            Knob("Shortest pause", $duration, 0.25...2, " s")
                            Knob("Silence below", $gate, -60 ... -18, " dB")
                        }
                        Divider()
                        Toggle("Remove fillers", isOn: $fillers)
                        Toggle("Cut repeated phrases", isOn: $repeats)
                        Text(
                            "Filler and retake cuts use words heard on this device. Retakes require at least two adjacent matching words. Review the result before exporting."
                        )
                        .font(.footnote).foregroundStyle(Color.note)
                    }
                }
                Button("Apply cuts") { apply() }.buttonStyle(Primary()).disabled(!gaps && !fillers && !repeats)
            }.padding(18)
            if busy { WaitCard(title: "Checking the transcript…") }
        }.presentationDetents([.height(595), .large]).interactiveDismissDisabled(busy)
    }
    func apply() {
        busy = true
        Task {
            defer { busy = false }
            do {
                if fillers || repeats { try await session.transcribe() }
                var p = session.project
                let n = AutoCut.apply(
                    to: &p, media: session.media, pause: gaps ? duration : nil, threshold: gate, fillers: fillers,
                    repeats: repeats)
                guard n > 0 else {
                    session.issue = "No matching gaps or phrases. Try a shorter pause or a higher threshold."
                    return
                }
                session.commit(p, notice: "\(n) cuts applied")
                session.panel = nil
            } catch { session.issue = error.localizedDescription }
        }
    }
}

struct CaptionPanel: View {
    @ObservedObject var session: EditSession
    @State private var p: Project
    @State private var busy = false
    @State private var words = [Word]()
    @State private var transcript = false
    @State private var word: Word?
    @State private var replacement = ""
    @AppStorage("language") private var language = "en-US"
    init(session: EditSession) {
        self.session = session
        _p = State(initialValue: session.project)
        _words = State(initialValue: session.project.transcript(session.media))
    }
    var body: some View {
        ZStack {
            VStack(spacing: 10) {
                PanelTop(title: "Captions")
                ScrollView {
                    VStack(alignment: .leading, spacing: 13) {
                        Toggle(isOn: $p.captions) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Auto captions").font(.headline)
                                Text(words.isEmpty ? "Transcribe on this iPhone" : "\(words.count) words").font(
                                    .caption
                                ).foregroundStyle(Color.note)
                            }
                        }.tint(.blue)
                        StyleTiles(kit: $p.brand)
                        if !words.isEmpty {
                            Button {
                                transcript = true
                            } label: {
                                Label("Correct words", systemImage: "text.word.spacing").frame(
                                    maxWidth: .infinity, minHeight: 44
                                )
                                .background(Color.tile, in: Capsule())
                            }.foregroundStyle(.white)
                        }
                        Eyebrow("Speech")
                        HStack {
                            Picker("Language", selection: $language) {
                                ForEach(Transcript.languages, id: \.0) { l in Text(l.1).tag(l.0) }
                            }
                            Spacer()
                            Button(words.isEmpty ? "Transcribe" : "Transcribe again") {
                                recognize(force: true, thenClose: false)
                            }
                        }.font(.subheadline)
                        Text(
                            "Language models may require a download. Audio stays on this device. Transcribing again updates all uses of the source."
                        )
                        .font(.footnote).foregroundStyle(Color.note)
                        Eyebrow("Appearance")
                        ColorDots(selection: $p.brand.accent)
                        Picker("Font", selection: $p.brand.font) {
                            ForEach(Brand.fonts, id: \.self) { Text($0).tag($0) }
                        }.pickerStyle(.segmented)
                        Knob("Position", $p.captionY, 0.12...0.88)
                        Knob("Scale", $p.captionScale, 0.56...1.5, "×")
                    }
                }.scrollIndicators(.hidden)
                Button(p.captions && words.isEmpty ? "Transcribe & apply" : "Apply") {
                    if p.captions && words.isEmpty { recognize(force: false, thenClose: true) } else { save() }
                }.buttonStyle(Primary())
            }.padding(18)
            if busy { WaitCard(title: "Transcribing on this iPhone…") }
        }.presentationDetents([.height(515), .large]).interactiveDismissDisabled(busy)
            .onChange(of: p.brand.style) { _, _ in p.captions = true }
            .sheet(isPresented: $transcript) { transcriptPanel }
    }
    private var transcriptPanel: some View {
        NavigationStack {
            List {
                Text(
                    "Tap a word to correct its caption. Swipe left to cut that moment from the video. Apply saves the changes."
                )
                .font(.footnote).foregroundStyle(Color.note)
                ForEach(Array(words.enumerated()), id: \.offset) { _, w in
                    Button {
                        replacement = p.edits[w.id] ?? w.text
                        word = w
                        session.seek(w.start)
                    } label: {
                        HStack {
                            Text(w.start.timecode).font(.caption.monospacedDigit()).foregroundStyle(Color.note)
                            Text(p.edits[w.id] ?? w.text).foregroundStyle(.white)
                            Spacer()
                            Image(systemName: "pencil").foregroundStyle(Color.iris)
                        }
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button("Cut video", systemImage: "scissors", role: .destructive) {
                            let a = max(0, w.start - 0.012)
                            let b = min(p.duration, w.end + 0.012)
                            if AutoCut.remove([Interval(start: a, end: b)], from: &p) > 0 {
                                words = p.transcript(session.media)
                                session.seek(min(a, p.duration))
                            }
                        }
                    }
                }
            }.navigationTitle("Correct words").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done") { transcript = false } }
                .alert("Edit word", isPresented: Binding(get: { word != nil }, set: { if !$0 { word = nil } })) {
                    TextField("Caption", text: $replacement)
                    Button("Save") { if let word { p.edits[word.id] = String(replacement.prefix(60)) } }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Leave blank to hide this word. The source audio is unchanged.")
                }
        }
    }
    func save() {
        session.commit(p)
        session.panel = nil
    }
    func recognize(force: Bool, thenClose: Bool) {
        busy = true
        Task {
            defer { busy = false }
            do {
                try await session.transcribe(force: force)
                words = p.transcript(session.media)
                p.captions = true
                if thenClose { save() }
            } catch { session.issue = error.localizedDescription }
        }
    }
}
