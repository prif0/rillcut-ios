import AVFoundation
import SwiftUI

private final class PreviewView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}
private struct MoviePreview: UIViewRepresentable {
    let player: AVPlayer
    func makeUIView(context: Context) -> PreviewView {
        let v = PreviewView()
        v.backgroundColor = .black
        v.playerLayer.videoGravity = .resizeAspect
        v.playerLayer.player = player
        return v
    }
    func updateUIView(_ uiView: PreviewView, context: Context) { uiView.playerLayer.player = player }
    static func dismantleUIView(_ view: PreviewView, coordinator: ()) { view.playerLayer.player = nil }
}

struct Editor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) var phase
    @EnvironmentObject var ai: Assistant
    @EnvironmentObject var library: Library
    @StateObject var session: EditSession
    @FocusState private var writing: Bool
    init(project: Project, library: Library) {
        _session = StateObject(wrappedValue: EditSession(project: project, library: library))
    }
    var body: some View {
        GeometryReader { geo in
            let compact = geo.size.height < 710
            ZStack {
                Color.black.ignoresSafeArea()
                VStack(spacing: 0) {
                    if !session.expanded { header }
                    preview
                    transport
                    if !writing && !session.expanded { Timeline(session: session, row: compact ? 26 : 33) }
                    if !session.expanded {
                        ComposerBar(session: session, writing: $writing).padding(.horizontal, 14).padding(
                            .vertical, compact ? 4 : 8)
                        if ai.online { PlanIndicator().padding(.bottom, 3) }
                        if !writing { tools }
                    }
                }
                if let busy = session.busy, session.panel == nil {
                    WaitCard(title: busy)
                    VStack {
                        Spacer()
                        Button("Cancel") { session.stopOperation() }.buttonStyle(.bordered).tint(.white).padding(
                            .bottom, 40)
                    }
                }
            }
        }
        .onAppear { session.open(ai) }
        .onDisappear { session.close() }
        .onChange(of: phase) { _, current in if current != .active { session.pause() } }
        .sheet(item: $session.panel) { which in
            Group { panel(which) }
                .sheetStyle().failure($session.issue)
        }.alert(
            "Rillcut",
            isPresented: Binding(
                get: { session.issue != nil && session.panel == nil }, set: { if !$0 { session.issue = nil } })
        ) {
            Button("OK", role: .cancel) { session.issue = nil }
        } message: {
            Text(session.issue ?? "")
        }
        .failure($library.error)
    }
    private var header: some View {
        HStack(spacing: 5) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark").font(.system(size: 15, weight: .semibold)).frame(width: 34, height: 34)
                    .background(Color.panel, in: Circle()).frame(width: 44, height: 44)
            }.accessibilityLabel("Back to edits")
            Button {
                session.show(.rename)
            } label: {
                Text(session.project.name).font(.subheadline.weight(.semibold)).lineLimit(1).frame(
                    maxWidth: .infinity, alignment: .leading)
            }
            Button {
                session.undo()
            } label: {
                Image(systemName: "arrow.uturn.backward").frame(width: 36, height: 44)
            }.disabled(session.history.isEmpty).accessibilityLabel("Undo")
            Button {
                session.redo()
            } label: {
                Image(systemName: "arrow.uturn.forward").frame(width: 36, height: 44)
            }.disabled(session.future.isEmpty).accessibilityLabel("Redo")
            Button {
                session.show(.export)
            } label: {
                Text("Export").font(.subheadline.bold()).foregroundStyle(.black).padding(.horizontal, 14).frame(
                    height: 36
                ).background(.white, in: Capsule())
            }
        }.buttonStyle(.plain).padding(.leading, 7).padding(.trailing, 14).padding(.bottom, 3)
    }
    private var preview: some View {
        GeometryReader { geo in
            let ratio = session.project.aspect.ratio
            let w = max(0, min(geo.size.width, geo.size.height * ratio))
            let h = w / ratio
            ZStack {
                Color.black.contentShape(Rectangle()).onTapGesture { writing = false }
                MoviePreview(player: session.player).frame(width: w, height: h)
                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(.white.opacity(0.08)))
                    .contentShape(Rectangle()).onTapGesture { if writing { writing = false } else { session.play() } }
                    .overlay(alignment: .topTrailing) {
                        Button {
                            session.expanded.toggle()
                            writing = false
                        } label: {
                            Image(
                                systemName: session.expanded
                                    ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
                            )
                            .font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                            .frame(width: 30, height: 30).background(.black.opacity(0.4), in: Circle()).frame(
                                width: 44, height: 44)
                        }.accessibilityLabel(session.expanded ? "Exit full screen" : "Full screen")
                    }
                if session.loading { ProgressView().tint(.white) }
                if let message = session.message {
                    VStack {
                        Spacer()
                        Text(message).font(.caption.bold()).lineLimit(3).multilineTextAlignment(.center)
                            .padding(.vertical, 9).padding(.horizontal, 14).background(
                                .ultraThinMaterial, in: Capsule()
                            ).padding(8)
                    }
                    .allowsHitTesting(false)
                }
            }.frame(width: geo.size.width, height: geo.size.height)
        }
    }
    var transport: some View {
        ZStack {
            HStack {
                Text(session.time.timecode + " / " + session.project.duration.clock).font(.caption.monospacedDigit())
                    .foregroundStyle(Color.note)
                Spacer()
                Button {
                    session.show(.canvas)
                } label: {
                    Image(systemName: "aspectratio").frame(width: 42, height: 44)
                }.accessibilityLabel("Canvas size")
                Button {
                    session.split()
                } label: {
                    Image(systemName: "scissors").frame(width: 44, height: 44)
                }.accessibilityLabel("Split here")
            }
            Button {
                session.play()
            } label: {
                Image(systemName: session.playing ? "pause.fill" : "play.fill").font(.title3).frame(
                    width: 55, height: 44)
            }.accessibilityLabel(session.playing ? "Pause" : "Play")
        }.buttonStyle(.plain).padding(.leading, 17).padding(.trailing, 8)
    }
    var tools: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 3) {
                tool(.add, "plus.rectangle.on.rectangle", "Add")
                tool(.assistant, "bubble.left", "Assistant", tint: .iris)
                tool(.silence, "waveform", "Silences")
                tool(.caption, "captions.bubble", "Captions")
                tool(.title, "textformat", "Text")
                tool(.sticker, "face.smiling", "Stickers")
                tool(.looks, "camera.filters", "Looks")
                tool(.video, "rectangle.on.rectangle", "B-roll")
                tool(.audio, "music.note", "Audio")
                tool(.brand, "paintpalette", "Brand")
                tool(.canvas, "aspectratio", "Canvas")
                tool(.settings, "gearshape", "Settings")
            }.padding(.horizontal, 9)
        }.frame(height: 56)
    }
    func tool(_ type: Panel, _ icon: String, _ text: String, tint: Color = .white) -> some View {
        Button {
            session.show(type)
        } label: {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 19, weight: .medium)).frame(height: 23)
                Text(text).font(.caption2.weight(.medium)).lineLimit(1)
            }.foregroundStyle(tint).frame(minWidth: 57, minHeight: 49)
        }.buttonStyle(.plain)
    }

    @ViewBuilder func panel(_ which: Panel) -> some View {
        switch which {
        case .assistant: ChatPanel(session: session).presentationDetents([.medium, .large])
        case .settings: Preferences()
        case .rename, .looks, .canvas, .brand, .add: AdjustPanel(session: session, kind: which)
        case .silence: SilencePanel(session: session)
        case .caption: CaptionPanel(session: session)
        case .clip(let id): ClipPanel(session: session, id: id)
        case .title, .sticker: LayerPanel(session: session, kind: which == .sticker ? .sticker : .text)
        case .layer(let id): LayerPanel(session: session, id: id)
        case .append: AddMedia(title: "Append clip", audio: false) { session.append($0) }
        case .audio: AddMedia(title: "Audio track", audio: true) { session.attach($0, kind: .audio) }
        case .video: AddMedia(title: "Add B-roll", audio: false) { session.attach($0, kind: .video) }
        case .export: ExportPanel(session: session)
        }
    }
}

struct ComposerBar: View {
    @ObservedObject var session: EditSession
    @EnvironmentObject var ai: Assistant
    var writing: FocusState<Bool>.Binding
    private func send() {
        writing.wrappedValue = false
        session.run(session.draft, ai: ai)
    }
    var body: some View {
        HStack(spacing: 6) {
            Button {
                writing.wrappedValue = false
                session.show(.assistant)
            } label: {
                Image(systemName: "sparkle").font(.system(size: 19)).foregroundStyle(Color.iris).frame(
                    width: 29, height: 40)
            }.accessibilityLabel("Edit assistant")
            TextField(
                ai.online ? "Ask ChatGPT for an edit…" : "Ask for a change…", text: $session.draft, axis: .vertical
            )
            .font(.subheadline).lineLimit(1...3).focused(writing).submitLabel(.send)
            .onSubmit { send() }.onChange(of: writing.wrappedValue) { _, v in if v { session.pause() } }
            Button {
                send()
            } label: {
                Image(systemName: "arrow.up.circle.fill").symbolRenderingMode(.palette).foregroundStyle(.black, .white)
                    .font(.system(size: 25)).frame(width: 38, height: 42)
            }.accessibilityLabel("Apply prompt")
        }.padding(.leading, 9).padding(.trailing, 4).padding(.vertical, 2)
            .background(Color.panel, in: RoundedRectangle(cornerRadius: 24))
            .overlay(RoundedRectangle(cornerRadius: 24).stroke(.white.opacity(0.14)))
    }
}
struct ChatPanel: View {
    @ObservedObject var session: EditSession
    @EnvironmentObject var ai: Assistant
    @State private var prefs = false
    @FocusState private var writing: Bool
    var body: some View {
        ZStack {
            VStack(spacing: 10) {
                HStack {
                    Image(systemName: "sparkle").foregroundStyle(Color.iris)
                    Text("Rillcut").font(.headline)
                    Spacer()
                    Button(ai.online ? "ChatGPT" : "On device") { prefs = true }.font(.subheadline.weight(.medium))
                        .foregroundStyle(Color.iris)
                    Round("xmark", "Close") { session.panel = nil }
                }
                ScrollViewReader { reader in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 15) {
                            if session.log.isEmpty {
                                Text("What would you like to change?").font(.headline)
                                Text(
                                    ai.online
                                        ? "Ask for timing, caption styles, a hook or an overall look. Only instructions, edit settings and any enabled transcript go to OpenAI."
                                        : "Try one of these local commands or connect ChatGPT for more detailed directions."
                                )
                                .font(.subheadline).foregroundStyle(Color.note)
                                ForEach(
                                    [
                                        "Cut pauses and retakes", "Neon captions and punch-in zooms",
                                        "Warm look and a square crop",
                                    ], id: \.self
                                ) { s in
                                    Button {
                                        session.draft = s
                                    } label: {
                                        Text(s).font(.subheadline).foregroundStyle(.white).insetTile(11)
                                    }
                                }
                                if !ai.connected {
                                    Button("Continue with ChatGPT") { prefs = true }.buttonStyle(Primary())
                                }
                            }
                            ForEach(session.log) { entry in
                                HStack {
                                    Spacer()
                                    Text(entry.request).font(.subheadline).padding(12).background(
                                        Color.tile, in: RoundedRectangle(cornerRadius: 18))
                                }
                                ForEach(Array(entry.steps.enumerated()), id: \.offset) { _, step in
                                    Label(step, systemImage: "circle.fill").font(.subheadline).labelStyle(.titleAndIcon)
                                }
                                Text(entry.online ? "ChatGPT" : "On device").font(.caption).foregroundStyle(Color.note)
                            }
                            if !session.history.isEmpty {
                                Button("Undo last edit", systemImage: "arrow.uturn.backward") { session.undo() }.font(
                                    .subheadline)
                            }
                            Color.clear.frame(height: 1).id("end")
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.onAppear { reader.scrollTo("end", anchor: .bottom) }
                        .onChange(of: session.log.count) { _, _ in reader.scrollTo("end", anchor: .bottom) }
                }
                ComposerBar(session: session, writing: $writing)
                PlanIndicator()
            }.padding(16)
            if let busy = session.busy {
                WaitCard(title: busy)
                VStack {
                    Spacer()
                    Button("Cancel") { session.stopOperation() }.padding()
                }
            }
        }.sheet(isPresented: $prefs) { Preferences().sheetStyle() }.interactiveDismissDisabled(session.busy != nil)
    }
}
