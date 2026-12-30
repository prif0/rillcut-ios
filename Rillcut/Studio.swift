import AVFoundation
import AVKit
import PhotosUI
import SwiftUI

@main struct RillcutApp: App {
    @StateObject private var library = Library()
    @StateObject private var ai = Assistant()
    init() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
    }
    var body: some SwiftUI.Scene {
        WindowGroup {
            Studio().environmentObject(library).environmentObject(ai)
                .preferredColorScheme(.dark).tint(.iris)
                .task { if ai.online && ai.models.isEmpty { await ai.refreshModels() } }
        }
    }
}
extension Color {
    static let iris = Color(rgb: "AA8AFF")
    static let panel = Color(white: 0.078)
    static let tile = Color(white: 0.135)
    static let note = Color(white: 0.68)
    init(rgb: String) { self.init(uiColor: UIColor(rgb: rgb)) }
}
struct Primary: ButtonStyle {
    @Environment(\.isEnabled) var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline).foregroundStyle(.black).frame(maxWidth: .infinity, minHeight: 49)
            .background(.white, in: Capsule()).opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.38)
    }
}
struct Round: View {
    var icon: String
    var title: String
    var bright = false
    var action: () -> Void
    init(_ icon: String, _ title: String, bright: Bool = false, action: @escaping () -> Void) {
        self.icon = icon
        self.title = title
        self.bright = bright
        self.action = action
    }
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 17, weight: .semibold))
                .foregroundStyle(bright ? .black : .white).frame(width: 40, height: 40)
                .background(bright ? .white : Color.tile, in: Circle())
                .overlay(Circle().stroke(.white.opacity(0.08), lineWidth: 1)).frame(width: 44, height: 44)
        }.buttonStyle(.plain).accessibilityLabel(title)
    }
}
struct Eyebrow: View {
    let name: String
    init(_ name: String) { self.name = name }
    var body: some View {
        Text(name.uppercased()).font(.caption.weight(.semibold)).tracking(1.15).foregroundStyle(Color.note)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
    }
}
struct BarHeading: View {
    var title: String
    var action: String?
    var tap: () -> Void = {}
    var body: some View {
        HStack {
            Text(title).font(.title3.bold()).tracking(-0.4)
            Spacer()
            if let action {
                Button(action, action: tap).font(.subheadline.weight(.medium)).foregroundStyle(Color.note).frame(
                    minHeight: 38)
            }
        }
    }
}
struct PanelTop: View {
    @Environment(\.dismiss) var dismiss
    let title: String
    var body: some View {
        HStack {
            Text(title).font(.title3.weight(.bold))
            Spacer()
            Round("xmark", "Close") { dismiss() }
        }
    }
}
extension View {
    func insetTile(_ pad: CGFloat = 14) -> some View {
        self.padding(pad).background(Color.panel, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
    func sheetStyle() -> some View {
        self.presentationBackground(Color(white: 0.067)).presentationDragIndicator(.visible).presentationCornerRadius(
            32)
    }
    func failure(_ value: Binding<String?>) -> some View {
        self.alert(
            "Rillcut",
            isPresented: Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
        ) {
            Button("OK", role: .cancel) { value.wrappedValue = nil }
        } message: {
            Text(value.wrappedValue ?? "")
        }
    }
}
struct WaitCard: View {
    let title: String
    var body: some View {
        ZStack {
            Color.black.opacity(0.62).ignoresSafeArea()
            VStack(spacing: 16) {
                ProgressView().controlSize(.large).tint(.white)
                Text(title).font(.subheadline.weight(.semibold)).multilineTextAlignment(.center)
            }.padding(26).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24)).padding(.horizontal, 30)
        }
    }
}
struct Logo: View {
    var body: some View {
        HStack(spacing: 4) {
            Canvas { context, size in
                let s = size.width / 32
                context.scaleBy(x: s, y: s)
                var a = Path()
                a.move(to: .init(x: 2, y: 7))
                a.addQuadCurve(to: .init(x: 7, y: 3), control: .init(x: 2, y: 1))
                a.addLine(to: .init(x: 16, y: 7.5))
                a.addLine(to: .init(x: 6, y: 28))
                a.addQuadCurve(to: .init(x: 2, y: 25), control: .init(x: 2, y: 29))
                a.closeSubpath()
                context.fill(a, with: .color(.white))
                var b = Path()
                b.move(to: .init(x: 19, y: 9))
                b.addLine(to: .init(x: 28, y: 14))
                b.addQuadCurve(to: .init(x: 28, y: 18), control: .init(x: 32, y: 16))
                b.addLine(to: .init(x: 10, y: 27))
                b.closeSubpath()
                context.fill(b, with: .color(.iris))
            }.frame(width: 27, height: 27).overlay(alignment: .topTrailing) {
                Image(systemName: "sparkle").font(.system(size: 11)).foregroundStyle(Color.iris).offset(y: -2)
            }
            Text("Rillcut").font(.system(size: 27, weight: .black)).tracking(-1.45)
        }.accessibilityElement(children: .combine)
    }
}

enum GalleryArt {
    static let images: [UIImage] = {
        guard let sheet = UIImage(named: "Covers")?.cgImage else { return [] }
        let w = CGFloat(sheet.width) / 4
        let h = CGFloat(sheet.height) / 2
        return (0..<8).compactMap { n -> UIImage? in
            let crop = CGRect(x: CGFloat(n % 4) * w + 2, y: CGFloat(n / 4) * h + 2, width: w - 4, height: h - 4)
            guard let cg = sheet.cropping(to: crop) else { return nil }
            return UIImage(cgImage: cg)
        }
    }()
}
struct RecipeTile: View {
    let recipe: Recipe
    var selected: Bool = false
    var compact: Bool = false
    var body: some View {
        let w: CGFloat = compact ? 132 : 145
        let h: CGFloat = compact ? 212 : 251
        ZStack(alignment: .bottomLeading) {
            if GalleryArt.images.indices.contains(recipe.id) {
                Image(uiImage: GalleryArt.images[recipe.id]).resizable().scaledToFill().frame(width: w, height: h)
                    .clipped()
            }
            LinearGradient(
                colors: [.clear, .black.opacity(0.03), .black.opacity(0.91)], startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 4) {
                Text(recipe.name).font(.subheadline.weight(.bold)).lineLimit(2)
                Text(recipe.style.rawValue).font(.caption.weight(.medium)).foregroundStyle(Color(rgb: recipe.color))
            }.padding(12)
        }.frame(width: w, height: h).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(
                    .white.opacity(selected ? 1 : 0.09), lineWidth: selected ? 2.5 : 1)
            )
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill").font(.title2).symbolRenderingMode(.palette)
                        .foregroundStyle(.black, .white).padding(8)
                }
            }.accessibilityAddTraits(selected ? .isSelected : [])
    }
}
struct Swatches: View {
    let brand: Brand
    var body: some View {
        HStack(spacing: -6) {
            Circle().fill(Color(rgb: brand.accent)).frame(width: 22, height: 22)
            Circle().fill(Color(rgb: brand.second)).frame(width: 19, height: 19).overlay(
                Circle().stroke(Color.panel, lineWidth: 1.5))
        }
    }
}
struct BrandChip: View {
    let brand: Brand
    var selected = false
    var body: some View {
        HStack(spacing: 10) {
            Swatches(brand: brand)
            VStack(alignment: .leading, spacing: 2) {
                Text(brand.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(brand.style.rawValue).font(.caption).foregroundStyle(Color.note)
            }
        }.padding(.horizontal, 13).frame(height: 58).background(Color.panel, in: RoundedRectangle(cornerRadius: 17))
            .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(.white.opacity(selected ? 1 : 0), lineWidth: 1.5))
    }
}

struct Thumbnail: View {
    let media: Media?
    var frame = 0
    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.panel
                if let m = media, !m.isAudio, let image = ThumbCache.image(m.thumbnail(frame)) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: media?.isAudio == true ? "waveform" : "film").font(.title).foregroundStyle(
                        Color.iris)
                }
            }.frame(width: geo.size.width, height: geo.size.height).clipped()
        }
    }
}
enum ThumbCache {
    private static let cache: NSCache<NSURL, UIImage> = {
        let c = NSCache<NSURL, UIImage>()
        c.totalCostLimit = 40 * 1024 * 1024
        return c
    }()
    static func image(_ url: URL) -> UIImage? {
        if let hit = cache.object(forKey: url as NSURL) { return hit }
        guard let image = UIImage(contentsOfFile: url.path) else { return nil }
        cache.setObject(image, forKey: url as NSURL, cost: Int(image.size.width * image.size.height * 4))
        return image
    }
}

struct Studio: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var ai: Assistant
    @State private var tab = 0
    @State private var selectedRecipe: Int?
    @State private var wizard = false
    @State private var active: Project?
    @State private var brand: Brand?
    @State private var settings = false
    @State private var selection: Set<UUID> = []
    @State private var selecting = false
    @State private var confirm = false
    @State private var pending: Project?
    var projects: [Project] { library.catalog.projects }
    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    Logo()
                    Spacer()
                    Button {
                        settings = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: ai.connected ? "checkmark.circle.fill" : "sparkle")
                                .foregroundStyle(ai.connected ? Color(rgb: "61DFBD") : Color.iris)
                            Text("ChatGPT").font(.caption.weight(.semibold)).foregroundStyle(.white)
                        }.padding(.horizontal, 11).frame(height: 32).background(Color.panel, in: Capsule()).frame(
                            minHeight: 44)
                    }.buttonStyle(.plain)
                        .accessibilityLabel(ai.connected ? "ChatGPT account connected" : "Connect ChatGPT")
                    Round("gearshape", "Settings") { settings = true }
                }.padding(.horizontal, 16).padding(.vertical, 6)
                if tab == 0 { edits } else { AssetShelf() }
            }
            HStack(spacing: 1) {
                tabButton("Edits", "rectangle.stack.fill", 0)
                tabButton("Assets", "square.grid.2x2.fill", 1)
            }.padding(5).background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(.white.opacity(0.14))).shadow(color: .black.opacity(0.42), radius: 15)
                .padding(.bottom, 4)
            if let status = library.progress { WaitCard(title: status) }
        }
        .sheet(isPresented: $settings) { Preferences().sheetStyle() }
        .fullScreenCover(item: $brand) { kit in BrandEditor(brand: kit) }
        .fullScreenCover(
            isPresented: $wizard,
            onDismiss: {
                if let pending {
                    active = pending
                    self.pending = nil
                }
            }
        ) {
            Wizard(initial: selectedRecipe) { new in
                pending = new
                wizard = false
            }
        }
        .fullScreenCover(item: $active) { project in Editor(project: project, library: library) }
        .confirmationDialog(
            "Delete selected projects? Original clips stay in Assets.", isPresented: $confirm, titleVisibility: .visible
        ) {
            Button("Delete \(selection.count) edits", role: .destructive) {
                library.deleteProjects(selection)
                selection = []
                selecting = false
            }
        }
        .failure($library.error)
    }
    func tabButton(_ title: String, _ icon: String, _ i: Int) -> some View {
        Button {
            tab = i
            selection = []
            selecting = false
        } label: {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 19, weight: .semibold))
                Text(title).font(.caption2.weight(.semibold))
            }.foregroundStyle(tab == i ? .white : Color.note)
                .frame(width: 88, height: 50).background(.white.opacity(tab == i ? 0.17 : 0), in: Capsule())
        }.buttonStyle(.plain).accessibilityAddTraits(tab == i ? .isSelected : [])
    }
    var edits: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                Button {
                    begin(nil)
                } label: {
                    HStack(spacing: 16) {
                        Image(systemName: "plus").font(.system(size: 24, weight: .bold)).foregroundStyle(.black)
                            .frame(width: 53, height: 53).background(.white, in: Circle())
                        VStack(alignment: .leading, spacing: 5) {
                            Text("New edit").font(.title3.bold()).tracking(-0.4)
                            Text("Choose clips and describe your edit.").font(.subheadline).foregroundStyle(Color.note)
                                .multilineTextAlignment(.leading)
                        }
                        Spacer(minLength: 0)
                    }.padding(18).frame(maxWidth: .infinity, minHeight: 99, alignment: .leading)
                        .background(Color(white: 0.063), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(
                                LinearGradient(
                                    colors: [.iris, Color(rgb: "743BDE"), .iris.opacity(0.35)], startPoint: .topLeading,
                                    endPoint: .bottomTrailing), lineWidth: 1.4)
                        )
                        .shadow(color: Color.iris.opacity(0.14), radius: 12)
                }.buttonStyle(.plain).padding(.top, 11)
                VStack(spacing: 6) {
                    BarHeading(title: "Brand kits", action: "New") { brand = Brand() }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(library.catalog.brands) { b in
                                Button {
                                    brand = b
                                } label: {
                                    BrandChip(brand: b)
                                }.buttonStyle(.plain)
                            }
                            if library.catalog.brands.isEmpty {
                                Button("Create a color and caption style") { brand = Brand() }.insetTile()
                            }
                        }.padding(.horizontal, 18)
                    }.padding(.horizontal, -18)
                }
                if projects.isEmpty { templates }
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Your edits").font(.title3.bold()).tracking(-0.4)
                        Spacer()
                        if !projects.isEmpty {
                            if selecting && !selection.isEmpty {
                                Button("Delete (\(selection.count))", role: .destructive) { confirm = true }.tint(.red)
                            }
                            Button(selecting ? "Done" : "Select") {
                                selection = []
                                selecting.toggle()
                            }.foregroundStyle(Color.note)
                        }
                    }.font(.subheadline)
                    if projects.isEmpty {
                        Text("Your projects will appear here. Edits save automatically on this iPhone.")
                            .font(.subheadline).foregroundStyle(Color.note).padding(.top, 2)
                    } else {
                        Button {
                            tab = 1
                        } label: {
                            Label(
                                "\(projects.count) edits · \(storage) on this iPhone  ›", systemImage: "externaldrive"
                            )
                            .font(.caption).foregroundStyle(Color.note)
                        }
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 17) {
                            ForEach(projects) { project in projectTile(project) }
                        }.padding(.top, 6)
                    }
                }
                if !projects.isEmpty { templates }
            }.padding(.horizontal, 18).padding(.bottom, 116)
        }.scrollIndicators(.hidden)
    }
    var templates: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Start from a template").font(.title3.bold()).tracking(-0.4)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 11) {
                    ForEach(Recipe.all) { r in
                        Button {
                            begin(r.id)
                        } label: {
                            RecipeTile(recipe: r, compact: true)
                        }.buttonStyle(.plain)
                    }
                }.padding(.horizontal, 18)
            }.padding(.horizontal, -18)
        }
    }
    func begin(_ id: Int?) {
        selectedRecipe = id
        wizard = true
    }
    var storage: String {
        ByteCountFormatter.string(fromByteCount: library.catalog.media.reduce(0) { $0 + $1.bytes }, countStyle: .file)
    }
    func projectTile(_ project: Project) -> some View {
        let m = project.clips.first.flatMap { library.media[$0.source] }
        return Button {
            if selecting {
                if selection.contains(project.id) { selection.remove(project.id) } else { selection.insert(project.id) }
            } else {
                active = project
            }
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                Thumbnail(media: m).aspectRatio(9.0 / 15.6, contentMode: .fit)
                    .overlay(alignment: .bottomLeading) {
                        LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom)
                            .frame(height: 66)
                            .overlay(alignment: .bottomLeading) {
                                Text(project.duration.clock).font(.caption.bold().monospacedDigit()).padding(10)
                            }
                    }.clipShape(RoundedRectangle(cornerRadius: 18))
                    .overlay(alignment: .topTrailing) {
                        if selecting {
                            Image(systemName: selection.contains(project.id) ? "checkmark.circle.fill" : "circle").font(
                                .title2
                            ).padding(10)
                        }
                    }
                Text(project.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(project.date, style: .relative).font(.caption).foregroundStyle(Color.note)
            }
        }.buttonStyle(.plain).contextMenu {
            Button("Duplicate", systemImage: "plus.square.on.square") {
                var p = project
                p.id = UUID()
                p.name += " copy"
                p.date = Date()
                library.put(p)
            }
            Button("Delete", systemImage: "trash", role: .destructive) {
                selection = [project.id]
                confirm = true
            }
        }
    }
}
