import SwiftUI

struct Knob: View {
    var name: String
    @Binding var value: Double
    var range: ClosedRange<Double>
    var unit: String
    init(_ name: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ unit: String = "") {
        self.name = name
        self._value = value
        self.range = range
        self.unit = unit
    }
    var body: some View {
        VStack(spacing: 3) {
            HStack {
                Text(name).font(.subheadline.weight(.medium))
                Spacer()
                Text(String(format: "%.2f", value) + unit).font(.caption.monospacedDigit()).foregroundStyle(Color.note)
            }
            Slider(value: $value, in: range).accessibilityLabel(name)
        }
    }
}
struct ClipPanel: View {
    @ObservedObject var session: EditSession
    @State private var clip: Clip
    @State private var index: Int
    let original: Int
    init(session: EditSession, id: UUID) {
        self.session = session
        original = session.project.clips.firstIndex(where: { $0.id == id }) ?? 0
        _clip = State(initialValue: session.project.clips[original])
        _index = State(initialValue: original)
    }
    var body: some View {
        VStack(spacing: 10) {
            PanelTop(title: "Edit clip")
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let file = session.media[clip.source] {
                        HStack(spacing: 14) {
                            Thumbnail(media: file).frame(width: 61, height: 80).clipShape(
                                RoundedRectangle(cornerRadius: 10))
                            VStack(alignment: .leading, spacing: 6) {
                                Text(file.title).font(.headline).lineLimit(1)
                                Text("\(clip.length.timecode) in timeline").font(.caption).foregroundStyle(Color.note)
                            }
                            Spacer()
                            Button("Reset") {
                                clip = Clip(id: clip.id, source: file.id, input: 0, output: file.duration)
                            }
                        }
                        Knob("In", $clip.input, 0...max(0.001, clip.output - 0.08), " s")
                        Knob("Out", $clip.output, min(clip.input + 0.08, file.duration - 0.001)...file.duration, " s")
                    }
                    if session.project.clips.count > 1 {
                        Stepper(
                            "Position \(index+1) of \(session.project.clips.count)", value: $index,
                            in: 0...(session.project.clips.count - 1))
                    }
                    Knob("Playback speed", $clip.speed, 0.5...2, "×")
                    Knob("Volume", $clip.volume, 0...1, "×")
                    Toggle("Fit inside canvas", isOn: $clip.fit)
                    Knob("Zoom", $clip.zoom, 1...3, "×")
                    Knob("Horizontal position", $clip.panX, -1...1)
                    Knob("Vertical position", $clip.panY, -1...1)
                    HStack {
                        Button("Duplicate", systemImage: "square.on.square") {
                            var p = session.project
                            var copy = clip
                            copy.id = UUID()
                            p.clips.insert(copy, at: original + 1)
                            session.commit(p, notice: "Duplicated", seekTo: p.boundaries[original + 1])
                            session.panel = nil
                        }
                        Spacer()
                        Button("Remove", systemImage: "trash", role: .destructive) {
                            var p = session.project
                            let edges = p.boundaries
                            AutoCut.remove([Interval(start: edges[original], end: edges[original + 1])], from: &p)
                            session.commit(p, notice: "Clip removed", seekTo: edges[original])
                            session.panel = nil
                        }.disabled(session.project.clips.count == 1)
                    }.buttonStyle(.bordered)
                }.padding(.bottom, 7)
            }
            Button("Apply") {
                var p = session.project
                p.clips.remove(at: original)
                p.clips.insert(clip, at: index)
                let target =
                    original == index
                    ? session.time.clamped(p.boundaries[index], p.boundaries[index + 1]) : p.boundaries[index]
                session.commit(p, seekTo: target)
                session.panel = nil
            }.buttonStyle(Primary())
        }.padding(18)
    }
}

struct LayerPanel: View {
    @ObservedObject var session: EditSession
    @State private var layer: Layer
    private let isNew: Bool
    init(session: EditSession, id: UUID? = nil, kind: LayerKind = .text) {
        self.session = session
        let existing = session.project.layers.first(where: { $0.id == id })
        isNew = existing == nil
        let at = session.time >= session.project.duration - 0.1 ? 0 : session.time
        _layer = State(
            initialValue: existing
                ?? Layer(
                    kind: kind, start: at, length: min(3, session.project.duration - at),
                    text: kind == .sticker ? "🔥" : ""))
    }
    var maxLength: Double {
        let remaining = session.project.duration - layer.start
        if let id = layer.media, let file = session.media[id] {
            return max(0.04, min(remaining, file.duration - layer.offset))
        }
        return max(0.04, remaining)
    }
    var body: some View {
        VStack(spacing: 12) {
            PanelTop(title: (isNew ? "Add " : "Edit ") + layer.kind.rawValue.lowercased())
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    if layer.kind == .text || layer.kind == .sticker {
                        if layer.kind == .sticker {
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6)) {
                                ForEach(
                                    [
                                        "🔥", "💜", "⚡️", "💬", "💥", "👀", "✨", "🎧", "🎬", "💡", "📍", "🍒", "👏", "↗️", "✅", "🫶",
                                        "🥇", "🎯",
                                    ], id: \.self
                                ) { icon in
                                    Button(icon) { layer.text = icon }.font(.title).frame(width: 43, height: 44)
                                        .background(
                                            layer.text == icon ? Color.tile : .clear,
                                            in: RoundedRectangle(cornerRadius: 11))
                                }
                            }
                        }
                        TextField("Your text", text: $layer.text, axis: .vertical).lineLimit(1...4).insetTile()
                        if layer.kind == .text { ColorDots(selection: $layer.color) }
                        Toggle("Animate on entry", isOn: $layer.animated)
                    }
                    if layer.kind == .video {
                        Picker("Layout", selection: $layer.mode) {
                            ForEach(LayoutMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }.pickerStyle(.segmented)
                    }
                    if layer.kind != .audio && layer.mode == .pip {
                        Knob("Left to right", $layer.x, 0.05...0.95)
                        Knob("Top to bottom", $layer.y, 0.05...0.95)
                        Knob("Size", $layer.scale, 0.4...2.0, "×")
                    }
                    if let id = layer.media, let m = session.media[id] {
                        Text(m.title).font(.subheadline).lineLimit(1)
                        Knob("Source offset", $layer.offset, 0...max(0.01, m.duration - 0.08), " s")
                        if m.hasSound { Knob("Volume", $layer.volume, 0...1, "×") }
                    }
                    Knob("Start", $layer.start, 0...max(0.001, session.project.duration - 0.08), " s")
                    Knob("Duration", $layer.length, min(0.12, maxLength / 2)...maxLength, " s")
                    if !isNew {
                        Button("Delete layer", systemImage: "trash", role: .destructive) {
                            var p = session.project
                            p.layers.removeAll { $0.id == layer.id }
                            session.commit(p)
                            session.panel = nil
                        }.buttonStyle(.bordered)
                    }
                }.padding(.bottom, 16)
            }.scrollDismissesKeyboard(.interactively)
            Button(isNew ? "Add to timeline" : "Apply") {
                var p = session.project
                layer.length = min(maxLength, layer.length)
                layer.text = String(layer.text.prefix(180))
                if let i = p.layers.firstIndex(where: { $0.id == layer.id }) {
                    p.layers[i] = layer
                } else {
                    p.layers.append(layer)
                }
                session.commit(p, seekTo: layer.start + min(layer.length / 2, 0.28))
                session.panel = nil
            }.buttonStyle(Primary()).disabled(layer.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }.padding(18)
            .onChange(of: maxLength) { _, n in layer.length = min(n, layer.length) }
    }
}

struct AdjustPanel: View {
    @EnvironmentObject var library: Library
    @ObservedObject var session: EditSession
    let kind: Panel
    @State var p: Project
    init(session: EditSession, kind: Panel) {
        self.session = session
        self.kind = kind
        _p = State(initialValue: session.project)
    }
    var title: String {
        switch kind {
        case .brand: return "Brand kit"
        case .looks: return "Finish"
        case .canvas: return "Canvas"
        case .rename: return "Rename edit"
        default: return "Add to timeline"
        }
    }
    var body: some View {
        VStack(spacing: 14) {
            PanelTop(title: title)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch kind {
                    case .rename:
                        TextField("Name", text: $p.name).insetTile()
                    case .brand:
                        ForEach(library.catalog.brands) { kit in
                            Button {
                                p.brand = kit
                            } label: {
                                BrandChip(brand: kit, selected: p.brand == kit)
                            }.buttonStyle(.plain)
                        }
                        TextField("Handle", text: $p.brand.handle).insetTile()
                        Text(
                            "The selected style and handle apply to this edit only. Turn on captions in the Captions tool."
                        ).font(.footnote).foregroundStyle(Color.note)
                    case .looks:
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 14) {
                            ForEach(Look.allCases, id: \.self) { look in
                                Button {
                                    p.look = look
                                } label: {
                                    VStack(spacing: 5) {
                                        Thumbnail(media: p.clips.first.flatMap { session.media[$0.source] })
                                            .saturation(look == .mono ? 0 : (look == .bright ? 1.4 : 1))
                                            .contrast(look == .faded ? 0.76 : (look == .chrome ? 1.24 : 1))
                                            .overlay(
                                                (look == .glow ? Color.orange : look == .dusk ? Color.indigo : .clear)
                                                    .opacity(0.28)
                                            )
                                            .frame(height: 79).clipShape(RoundedRectangle(cornerRadius: 13))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 13).strokeBorder(
                                                    .white.opacity(p.look == look ? 1 : 0), lineWidth: 2))
                                        Text(look.rawValue).font(.caption.weight(.medium))
                                    }
                                }.buttonStyle(.plain)
                            }
                        }
                        Toggle("Punch-in zooms", isOn: $p.punch)
                        Toggle("Dip to black between clips", isOn: $p.fade)
                        Eyebrow("Audio")
                        Toggle("Soften noise in pauses", isOn: $p.gateVoice)
                        Toggle("Lower music under speech", isOn: $p.duckMusic)
                        Text(
                            "Uses the main track’s volume to turn down quiet gaps or reduce background audio while someone speaks."
                        ).font(.footnote).foregroundStyle(Color.note)
                    case .canvas:
                        ForEach(Aspect.allCases, id: \.self) { a in
                            Button {
                                p.aspect = a
                            } label: {
                                HStack {
                                    RoundedRectangle(cornerRadius: 3).stroke(.white, lineWidth: 1.5).aspectRatio(
                                        a.ratio, contentMode: .fit
                                    ).frame(width: 32, height: 40)
                                    Text(a.rawValue).font(.headline)
                                    Spacer()
                                    if p.aspect == a {
                                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.iris)
                                    }
                                }.insetTile()
                            }.buttonStyle(.plain)
                        }
                    default:
                        let items: [(String, String, Panel)] = [
                            ("film", "Append video", .append),
                            ("rectangle.on.rectangle", "B-roll or split screen", .video),
                            ("music.note", "Audio from Files", .audio), ("textformat", "Text", .title),
                            ("face.smiling", "Sticker", .sticker),
                        ]
                        ForEach(items, id: \.0) { item in
                            Button {
                                session.panel = item.2
                            } label: {
                                HStack {
                                    Label(item.1, systemImage: item.0)
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.caption)
                                }.insetTile()
                            }.buttonStyle(.plain)
                        }
                        if !p.layers.isEmpty {
                            Eyebrow("All layers")
                            ForEach(p.layers) { l in
                                Button {
                                    session.panel = .layer(l.id)
                                } label: {
                                    HStack {
                                        Text(l.label).lineLimit(1)
                                        Spacer()
                                        Text(l.start.timecode).font(.caption)
                                    }.insetTile()
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            if kind != .add {
                Button("Apply") {
                    session.commit(p)
                    session.panel = nil
                }.buttonStyle(Primary()).disabled(p.name.isEmpty)
            }
        }.padding(18).presentationDetents(kind == .rename ? [.height(250)] : [.large])
    }
}
