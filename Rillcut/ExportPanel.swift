import SwiftUI

struct ExportPanel: View {
    @ObservedObject var session: EditSession
    @State private var spec = ExportSpec()
    @State private var result: URL?
    @State private var working = false
    @State private var saving = false
    @State private var saved = false
    @State private var stop: Encoder?
    @State private var task: Task<Void, Never>?
    @State private var progress = 0.0
    @State private var preset = 0
    @State private var format = 0
    var movieMode: Bool { format < 2 }
    var kind: String { movieMode ? "movie" : (format == 2 ? "audio" : "subtitles") }
    var size: CGSize { session.project.aspect.size(short: spec.short) }
    var summary: String {
        if format == 2 { return session.project.duration.clock + " · AAC audio · M4A" }
        if format == 3 { return "Timed subtitles · SRT" }
        return
            "\(Int(size.width))×\(Int(size.height)) · \(spec.fps) fps · \(spec.hevc ? "HEVC" : "H.264") · ~\(spec.estimate(session.project.duration))"
    }
    var body: some View {
        VStack(spacing: 13) {
            if !working && !saving { PanelTop(title: "Export") }
            if let result {
                complete(result)
            } else if working {
                status
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ExportChoice(name: "Format", options: ["MP4", "MOV", "Audio", "SRT"], choice: $format)
                        if movieMode {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 9) {
                                    ForEach(
                                        Array(["Reels · Shorts", "Best quality", "Small file"].enumerated()),
                                        id: \.offset
                                    ) { i, title in
                                        Button {
                                            usePreset(i)
                                        } label: {
                                            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(
                                                preset == i ? .black : .white
                                            )
                                            .padding(.horizontal, 13).frame(height: 39).background(
                                                preset == i ? .white : Color.tile, in: Capsule())
                                        }
                                    }
                                }
                            }
                            ExportChoice(
                                name: "Resolution", options: ["720p", "1080p", "2K", "4K"],
                                choice: Binding(
                                    get: {
                                        [720, 1080, 1440, 2160].firstIndex(of: spec.short) ?? 1
                                    },
                                    set: {
                                        spec.short = [720, 1080, 1440, 2160][$0]
                                        preset = -1
                                    }))
                            ExportChoice(
                                name: "Frame rate", options: ["24", "25", "30", "50", "60"],
                                choice: Binding(
                                    get: {
                                        [24, 25, 30, 50, 60].firstIndex(of: spec.fps) ?? 2
                                    },
                                    set: {
                                        spec.fps = [24, 25, 30, 50, 60][$0]
                                        preset = -1
                                    }))
                            ExportChoice(
                                name: "Quality", options: ["Standard", "High", "Max"],
                                choice: Binding(
                                    get: {
                                        ["Standard", "High", "Max"].firstIndex(of: spec.quality) ?? 1
                                    },
                                    set: {
                                        spec.quality = ["Standard", "High", "Max"][$0]
                                        preset = -1
                                    }))
                            Text(String(format: "%.1f Mbps video", Double(spec.bitrate) / 1_000_000)).font(.caption)
                                .foregroundStyle(Color.note)
                            ExportChoice(
                                name: "Codec", options: ["H.264", "HEVC"],
                                choice: Binding(
                                    get: { spec.hevc ? 1 : 0 },
                                    set: {
                                        spec.hevc = $0 == 1
                                        preset = -1
                                    }))
                        } else {
                            VStack(spacing: 18) {
                                Image(systemName: format == 2 ? "waveform" : "captions.bubble").font(.largeTitle)
                                    .foregroundStyle(Color.iris)
                                Text(format == 2 ? "Save the edited mix" : "Save timed subtitles").font(.headline)
                                Text(
                                    format == 2
                                        ? "Export the voice and background tracks with your cuts and volume adjustments."
                                        : "Use your corrected words and timing in another editor. Turn on auto captions first to generate a transcript."
                                ).font(.subheadline).foregroundStyle(Color.note).multilineTextAlignment(.center)
                            }.padding(25).frame(maxWidth: .infinity).insetTile()
                        }
                    }.padding(.bottom, 6)
                }.scrollIndicators(.hidden)
                Text(summary).font(.caption.monospacedDigit()).foregroundStyle(Color.note).lineLimit(2)
                    .minimumScaleFactor(0.8)
                if movieMode {
                    Button("Export & save to Photos") { start(save: true) }.buttonStyle(Primary())
                    Button("Export to share or save to Files") { start(save: false) }.font(.subheadline.weight(.medium))
                        .foregroundStyle(Color.iris)
                } else {
                    Button("Export \(kind)") { start(save: false) }.buttonStyle(Primary())
                }
            }
        }.padding(19).presentationDetents([.height(690), .large]).interactiveDismissDisabled(working || saving)
            .onDisappear { if let result { try? FileManager.default.removeItem(at: result) } }
    }
    func usePreset(_ i: Int) {
        preset = i
        switch i {
        case 1: spec = ExportSpec(short: 2160, fps: 60, quality: "Max", hevc: true)
        case 2: spec = ExportSpec(short: 720, fps: 30, quality: "Standard", hevc: true)
        default: spec = ExportSpec()
        }
    }
    var status: some View {
        VStack(spacing: 22) {
            Spacer()
            ZStack {
                Circle().stroke(Color.tile, lineWidth: 7)
                Circle().trim(from: 0, to: progress).stroke(
                    Color.iris, style: StrokeStyle(lineWidth: 7, lineCap: .round)
                ).rotationEffect(.degrees(-90))
                if movieMode {
                    Text("\(Int(progress*100))%").font(.largeTitle.bold().monospacedDigit())
                } else {
                    ProgressView()
                }
            }.frame(width: 145, height: 145)
            Text("Rendering your edit").font(.title3.bold())
            Text("Keep Rillcut open until the export finishes.").font(.subheadline).foregroundStyle(Color.note)
            Spacer()
            Button("Cancel export", role: .destructive) {
                stop?.cancel()
                task?.cancel()
            }.buttonStyle(.bordered)
        }
    }
    func complete(_ file: URL) -> some View {
        VStack(spacing: 21) {
            Spacer()
            if saving {
                ProgressView("Saving to Photos…")
            } else {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 58)).foregroundStyle(Color.iris)
                Text(saved ? "Saved to Photos" : kind.capitalized + " ready").font(.title.bold())
                Text(summary).font(.caption).foregroundStyle(Color.note)
                Spacer()
                ShareLink(item: file) { Label("Share " + kind, systemImage: "square.and.arrow.up") }.buttonStyle(
                    Primary())
                if !saved && movieMode { Button("Save to Photos") { Task { await saveFile(file) } } }
                Button("Done") { session.panel = nil }.padding(8)
            }
        }
    }
    func saveFile(_ url: URL) async {
        saving = true
        defer { saving = false }
        do {
            try await Encoder.saveToPhotos(url)
            saved = true
        } catch { session.issue = error.localizedDescription }
    }
    private func start(save: Bool) {
        spec.mov = format == 1
        let encoder = Encoder()
        stop = encoder
        working = true
        progress = 0
        UIApplication.shared.isIdleTimerDisabled = true
        task = Task {
            defer {
                working = false
                UIApplication.shared.isIdleTimerDisabled = false
                stop = nil
                task = nil
            }
            do {
                if format == 3 {
                    let p = session.project
                    let content = Phrase.subtitles(
                        p.transcript(session.media), style: p.brand.style, duration: p.duration)
                    guard !content.isEmpty else {
                        throw CutError("Create a transcript in Captions before exporting subtitles.")
                    }
                    let url = FileManager.default.temporaryDirectory.appendingPathComponent(
                        "Rillcut-\(UUID().uuidString).srt")
                    try content.write(to: url, atomically: true, encoding: .utf8)
                    result = url
                    return
                }
                let movie = try await Composer.make(
                    session.project, media: session.media, short: spec.short, fps: spec.fps)
                if format == 2 {
                    result = try await Encoder.writeAudio(movie)
                    return
                }
                let output = try await encoder.write(movie, spec: spec) { value in
                    Task { @MainActor in progress = value }
                }
                result = output
                if save { await saveFile(output) }
            } catch is CancellationError {} catch { session.issue = error.localizedDescription }
        }
    }
}
private struct ExportChoice: View {
    let name: String
    let options: [String]
    @Binding var choice: Int
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(name).font(.caption.weight(.medium)).foregroundStyle(Color.note)
            HStack(spacing: 0) {
                ForEach(Array(options.enumerated()), id: \.offset) { i, label in
                    Button {
                        choice = i
                    } label: {
                        Text(label).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
                            .foregroundStyle(choice == i ? .black : .white).frame(maxWidth: .infinity, minHeight: 36)
                            .background(choice == i ? .white : .clear, in: Capsule())
                    }.buttonStyle(.plain).accessibilityAddTraits(choice == i ? .isSelected : [])
                }
            }.padding(4).background(Color.tile, in: Capsule())
        }
    }
}
