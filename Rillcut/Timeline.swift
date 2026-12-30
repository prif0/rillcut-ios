import SwiftUI

struct Timeline: View {
    @ObservedObject var session: EditSession
    @State private var unit = 59.0
    @State private var zoomAnchor: Double?
    @State private var start: Double?
    @State private var dragID: UUID?
    @State private var trimLeft = false
    @State private var delta = 0.0
    @State private var words: [Word] = []
    @State private var edges: [Double] = []
    var row: CGFloat = 33
    var p: Project { session.project }
    var body: some View {
        GeometryReader { geo in
            let mid = geo.size.width / 2
            let width = geo.size.width
            let left = mid - session.time * unit
            let marks = edges.count == p.clips.count + 1 ? edges : p.boundaries
            let window = TimelineIndex.visible(marks, time: session.time, radius: (mid + 25.0) / unit)
            let media = session.media
            ZStack(alignment: .topLeading) {
                Color(white: 0.043).contentShape(Rectangle())
                ticks(width: width)
                ForEach(window, id: \.self) { i in
                    let c = p.clips[i]
                    let x = left + marks[i] * unit
                    let w = c.length * unit
                    if x < width + 12 && x + w > -12 {
                        strip(c, m: media[c.source], x: x, w: w, viewport: width)
                            .offset(y: row + 22)
                    }
                }
                overlays(left: left, width: width)
                if p.captions { captionBar(left: left, width: width) }
                let end = left + p.duration * unit
                if end > -30 && end < width {
                    Button {
                        session.show(.append)
                    } label: {
                        Image(systemName: "plus").font(.footnote.bold()).foregroundStyle(.black).frame(
                            width: 23, height: 23
                        )
                        .background(.white, in: RoundedRectangle(cornerRadius: 6)).frame(width: 40, height: 44)
                    }.offset(x: end - 10, y: row + 27).accessibilityLabel("Append video")
                }
                VStack(spacing: 0) {
                    Capsule().fill(.white).frame(width: 10, height: 4)
                    Rectangle().fill(.white).frame(width: 1.8)
                }.padding(.vertical, 4).frame(height: geo.size.height).offset(x: mid - 5).allowsHitTesting(false)
                VStack(spacing: 0) {
                    lane("square.stack.3d.up", "V2", height: row)
                    lane("film", "V1", height: 56)
                    lane(p.captions ? "captions.bubble" : "waveform", p.captions ? "CC" : "FX", height: row)
                }.padding(.top, 20).frame(width: 31).background(
                    LinearGradient(
                        colors: [.black, .black.opacity(0.77), .clear], startPoint: .leading, endPoint: .trailing)
                )
                .allowsHitTesting(false)
            }.frame(width: width, height: geo.size.height, alignment: .topLeading).contentShape(Rectangle())
                .simultaneousGesture(scrub)
                .simultaneousGesture(
                    MagnifyGesture().onChanged { value in
                        if zoomAnchor == nil { zoomAnchor = unit }
                        unit = ((zoomAnchor ?? unit) * value.magnification).clamped(12, 215)
                    }.onEnded { _ in zoomAnchor = nil }
                )
                .clipped()
                .accessibilityAction(named: "Seek forward") { session.seek(session.time + 1) }
                .accessibilityAction(named: "Seek back") { session.seek(session.time - 1) }
        }.frame(height: row * 2 + 84)
            .onChange(of: session.project, initial: true) { _, project in
                edges = project.boundaries
                words = project.transcript(session.media)
            }
            .onChange(of: session.loading) { _, loading in
                if !loading { words = session.project.transcript(session.media) }
            }
    }
    private func lane(_ symbol: String, _ name: String, height: CGFloat) -> some View {
        VStack(spacing: 2) {
            Image(systemName: symbol).font(.system(size: 11))
            Text(name).font(.system(size: 8, weight: .bold))
        }
        .foregroundStyle(.white.opacity(0.9)).frame(height: height)
    }
    var scrub: some Gesture {
        DragGesture(minimumDistance: 7).onChanged { value in
            guard dragID == nil, zoomAnchor == nil else { return }
            if start == nil {
                session.pause()
                session.scrubbing = true
                start = session.time
            }
            session.seek((start ?? 0) - value.translation.width / unit, loose: true)
        }.onEnded { _ in
            if start != nil {
                session.scrubbing = false
                start = nil
                session.seek(session.time)
            }
        }
    }
    func ticks(width: CGFloat) -> some View {
        Canvas { context, size in
            let tick = unit > 110 ? 1 : unit > 45 ? 2 : unit > 23 ? 4 : 8
            let origin = width / 2 - session.time * unit
            let first = max(0, Int(floor(-origin / unit / Double(tick))) * tick)
            for index in 0...10 {
                let t = Double(first + tick * index)
                if t > p.duration + 0.001 { break }
                let x = origin + t * unit
                let label = Text(t.clock).font(.system(size: 9, weight: .medium, design: .monospaced)).foregroundColor(
                    Color.note)
                context.draw(label, at: CGPoint(x: x + 4, y: 10), anchor: .leading)
                let point = CGPoint(x: x + Double(tick) * unit * 0.55, y: 10)
                if t + Double(tick) * 0.55 < p.duration {
                    context.fill(
                        Path(ellipseIn: CGRect(x: point.x, y: point.y, width: 2, height: 2)),
                        with: .color(Color.note.opacity(0.55)))
                }
            }
        }.frame(width: width, height: 20)
    }
    @ViewBuilder func strip(_ c: Clip, m: Media?, x: CGFloat, w: CGFloat, viewport: CGFloat) -> some View {
        let chosen = session.selected == c.id
        let d = dragID == c.id ? delta : 0
        let origin = x + (trimLeft ? d : 0)
        let length = max(3, w + (trimLeft ? -d : d))
        let skip = max(0, -origin)
        let shown = max(3, min(viewport, origin + length) - max(0, origin))
        ZStack(alignment: .leading) {
            Canvas { ctx, size in
                ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color.tile))
                guard let m else { return }
                let step = 30.0
                let first = Int(skip / step)
                for n in first...(first + Int(shown / step) + 1) {
                    let offset = Double(n) * step
                    let time = c.input + (offset / unit) * c.speed
                    let frame = max(0, min(m.frames - 1, Int(Double(m.frames) * time / m.duration)))
                    if let image = ThumbCache.image(m.thumbnail(frame)) {
                        let box = CGRect(x: offset - skip, y: 0, width: step + 0.75, height: size.height)
                        let factor = max(box.width / image.size.width, box.height / image.size.height)
                        let scaled = CGSize(width: image.size.width * factor, height: image.size.height * factor)
                        var cell = ctx
                        cell.clip(to: Path(box))
                        cell.draw(
                            Image(uiImage: image),
                            in: CGRect(
                                x: box.midX - scaled.width / 2, y: box.midY - scaled.height / 2, width: scaled.width,
                                height: scaled.height))
                    }
                }
                if !m.peaks.isEmpty {
                    var path = Path()
                    var point = 0.0
                    while point < size.width {
                        let t = c.input + ((point + skip) / unit) * c.speed
                        let index = min(m.peaks.count - 1, max(0, Int(t / AutoCut.step)))
                        let height = min(13.0, 0.8 + sqrt(Double(m.peaks[index])) * 31)
                        path.addRect(CGRect(x: point, y: size.height - height, width: 1.3, height: height))
                        point += 2.4
                    }
                    ctx.fill(path, with: .color(.white.opacity(0.75)))
                }
            }.frame(width: shown, height: 53).clipShape(RoundedRectangle(cornerRadius: 5))
                .overlay(
                    RoundedRectangle(cornerRadius: 5).strokeBorder(
                        chosen ? Color.iris : Color.black, lineWidth: chosen ? 2 : 0.65)
                )
                .contentShape(Rectangle())
                .onTapGesture {
                    session.selected = c.id
                    session.show(.clip(c.id))
                }
                .onLongPressGesture(minimumDuration: 0.3) {
                    session.selected = c.id
                    session.toast("Drag either edge to trim")
                }
                .accessibilityLabel("Clip \(c.length.timecode). Tap to edit or hold to trim.")
                .offset(x: max(0, origin))
            if chosen {
                if origin >= 0 { grip(c.id, left: true).offset(x: origin - 9) }
                if origin + length <= viewport { grip(c.id, left: false).offset(x: origin + length - 16) }
            }
        }.frame(width: viewport, height: 54, alignment: .leading)
    }
    func grip(_ id: UUID, left: Bool) -> some View {
        Capsule().fill(.white).frame(width: 5, height: 24).padding(.horizontal, 4).padding(.vertical, 10)
            .background(Color.iris, in: RoundedRectangle(cornerRadius: 5))
            .frame(width: 25, height: 54).contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged { value in
                    dragID = id
                    trimLeft = left
                    delta = value.translation.width
                    session.pause()
                }.onEnded { v in
                    session.trim(id, left: left, seconds: v.translation.width / unit)
                    delta = 0
                    dragID = nil
                }
            ).accessibilityLabel(left ? "Trim start" : "Trim end")
    }
    @ViewBuilder func overlays(left: CGFloat, width: CGFloat) -> some View {
        ForEach(p.layers) { layer in
            let x = left + layer.start * unit
            let w = max(10, layer.length * unit)
            if x < width && x + w > 0 {
                let audio = layer.kind == .audio
                let tint =
                    audio ? Color(rgb: "21685D") : layer.kind == .video ? Color(rgb: "503581") : Color(rgb: "644C28")
                Button {
                    session.show(.layer(layer.id))
                } label: {
                    HStack(spacing: 4) {
                        Image(
                            systemName: audio
                                ? "waveform" : layer.kind == .video ? "rectangle.on.rectangle" : "textformat")
                        Text(layer.label).lineLimit(1)
                    }.font(.caption2.weight(.semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 6).frame(
                            width: max(9, min(width, x + w) - max(0, x)), height: row - 3, alignment: .leading
                        )
                        .background(tint, in: RoundedRectangle(cornerRadius: 6)).clipped()
                }.offset(x: max(0, x), y: audio && !p.captions ? row + 80 : 20)
            }
        }
    }
    func captionBar(left: CGFloat, width: CGFloat) -> some View {
        Canvas { context, size in
            let first = max(0, TimelineIndex.floor(-left / unit, in: words, by: { $0.start }))
            for word in words.dropFirst(first) {
                let x = left + word.start * unit
                let w = max(3, (word.end - word.start) * unit - 1)
                if x > width { break }
                if x + w < 0 { continue }
                let area = CGRect(x: x, y: 0, width: w, height: size.height - 3)
                var box = context
                box.clip(to: Path(roundedRect: area, cornerRadius: 4))
                box.fill(Path(area), with: .color(Color(rgb: "43366B")))
                box.draw(
                    Text(word.text).font(.caption2.weight(.medium)).foregroundColor(.white),
                    at: CGPoint(x: x + 3, y: area.midY), anchor: .leading)
            }
        }.frame(width: width, height: row).contentShape(Rectangle()).onTapGesture { session.show(.caption) }
            .offset(y: row + 80).accessibilityLabel("Edit captions")
    }
}
