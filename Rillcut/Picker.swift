import AVKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct ImportRow: View {
    @EnvironmentObject var library: Library
    var audio: Bool = false
    var multiple: Bool = true
    var finished: ([Media]) -> Void
    @State private var photos = [PhotosPickerItem]()
    @State private var files = false
    var body: some View {
        HStack(spacing: 10) {
            if !audio {
                PhotosPicker(
                    selection: $photos, maxSelectionCount: multiple ? 25 : 1, selectionBehavior: .ordered,
                    matching: .videos, preferredItemEncoding: .current
                ) {
                    Label("Photos", systemImage: "photo.on.rectangle").font(.headline)
                        .foregroundStyle(.black).frame(maxWidth: .infinity, minHeight: 49).background(
                            .white, in: Capsule())
                }.onChange(of: photos) { _, items in
                    guard !items.isEmpty else { return }
                    photos = []
                    Task {
                        let result = await library.fromPhotos(items)
                        if !result.isEmpty { finished(result) }
                    }
                }
            }
            Button {
                files = true
            } label: {
                Label(audio ? "Import audio from Files" : "Files", systemImage: audio ? "waveform" : "folder")
                    .font(.headline).foregroundStyle(.white).frame(maxWidth: .infinity, minHeight: 49).background(
                        Color.tile, in: Capsule())
            }
        }.fileImporter(
            isPresented: $files, allowedContentTypes: audio ? [.audio] : [.movie], allowsMultipleSelection: multiple
        ) { result in
            switch result {
            case .success(let urls):
                Task {
                    let added = await library.fromFiles(urls, audio: audio)
                    if !added.isEmpty { finished(added) }
                }
            case .failure(let error): library.error = error.localizedDescription
            }
        }
    }
}
struct AssetTile: View {
    var item: Media
    var number: Int?
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Thumbnail(media: item).aspectRatio(0.78, contentMode: .fit)
                .overlay(alignment: .bottomLeading) {
                    Text(item.duration.clock).font(.caption2.monospacedDigit().bold())
                        .padding(5).background(.black.opacity(0.6), in: Capsule()).padding(6)
                }.clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(alignment: .topTrailing) {
                    if let number {
                        Text(String(number)).font(.caption.bold()).foregroundStyle(.black)
                            .frame(width: 23, height: 23).background(.white, in: Circle()).padding(7)
                    }
                }.overlay(
                    RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(number == nil ? 0 : 1), lineWidth: 2)
                )
            Text(item.title).font(.caption.weight(.medium)).lineLimit(1)
            Text(item.size).font(.caption2).foregroundStyle(Color.note)
        }
    }
}
struct AssetShelf: View {
    @EnvironmentObject var library: Library
    @State private var audio = false
    @State private var preview: Media?
    @State private var remove: Media?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Assets").font(.title.bold())
                Picker("Asset type", selection: $audio) {
                    Text("Video").tag(false)
                    Text("Audio").tag(true)
                }.pickerStyle(.segmented)
                ImportRow(audio: audio) { _ in }
                let items = library.catalog.media.filter { $0.isAudio == audio }
                if items.isEmpty {
                    ContentUnavailableView(
                        audio ? "Add your audio" : "Bring in footage", systemImage: audio ? "music.note" : "film",
                        description: Text("Imported files stay here so you can reuse them across edits.")
                    ).padding(.top, 50)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 17) {
                    ForEach(items) { m in
                        Button {
                            preview = m
                        } label: {
                            AssetTile(item: m)
                        }.buttonStyle(.plain).contextMenu {
                            Button("Delete from Assets", systemImage: "trash", role: .destructive) { remove = m }
                        }
                    }
                }
            }.padding(18).padding(.bottom, 98)
        }.sheet(item: $preview) { m in AssetPreview(media: m) }
            .confirmationDialog(
                "Remove this local copy?",
                isPresented: Binding(get: { remove != nil }, set: { if !$0 { remove = nil } })
            ) {
                if let remove { Button("Delete \(remove.title)", role: .destructive) { library.remove(remove) } }
            }
    }
}
struct AssetPreview: View {
    let media: Media
    @State private var player = AVPlayer()
    var body: some View {
        VStack {
            PanelTop(title: media.title).padding(.horizontal, 16)
            VideoPlayer(player: player)
            ShareLink(item: media.url).padding()
        }.padding(.top, 16).onAppear {
            player.replaceCurrentItem(with: AVPlayerItem(url: media.url))
            player.play()
        }.onDisappear { player.pause() }
    }
}
struct AddMedia: View {
    @EnvironmentObject var library: Library
    @Environment(\.dismiss) var dismiss
    var title: String
    var audio: Bool
    var picked: (Media) -> Void
    var body: some View {
        ZStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    PanelTop(title: title)
                    ImportRow(audio: audio, multiple: false) { result in
                        if let m = result.first {
                            picked(m)
                            dismiss()
                        }
                    }
                    Eyebrow("From assets")
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 18) {
                        ForEach(library.catalog.media.filter { $0.isAudio == audio }) { m in
                            Button {
                                picked(m)
                                dismiss()
                            } label: {
                                AssetTile(item: m)
                            }.buttonStyle(.plain)
                        }
                    }
                }.padding(18)
            }
            if let progress = library.progress { WaitCard(title: progress) }
        }.interactiveDismissDisabled(library.progress != nil).failure($library.error)
    }
}
struct Wizard: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var ai: Assistant
    @Environment(\.dismiss) var dismiss
    @State var recipe: Int?
    var done: (Project) -> Void
    @State private var stage = 0
    @State private var sources: [UUID] = []
    @State private var kit: UUID?
    @State private var chooseReference = false
    @State private var reference: ReferenceStyle?
    @State private var prompt = ""
    @State private var title = ""
    @State private var captions = false
    @State private var trim = false
    @State private var settings = false
    @AppStorage("language") var language = "en-US"
    @FocusState private var writing: Bool
    init(initial: Int?, done: @escaping (Project) -> Void) {
        _recipe = State(initialValue: initial)
        _captions = State(initialValue: initial != nil)
        _trim = State(initialValue: initial.flatMap { Recipe.all[$0].pause } != nil)
        self.done = done
    }
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 8) {
                HStack {
                    Round(stage == 0 ? "xmark" : "chevron.left", "Back") {
                        if stage == 0 { dismiss() } else { stage -= 1 }
                    }
                    Spacer()
                    Text("New edit").font(.headline)
                    Spacer()
                    Round("gearshape", "Settings") { settings = true }
                }
                HStack(spacing: 5) {
                    ForEach(0...2, id: \.self) { n in Capsule().fill(n <= stage ? .white : Color.tile).frame(height: 3)
                    }
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 15) {
                        switch stage {
                        case 0: choose
                        case 1: style
                        default: brief
                        }
                    }.padding(.top, 4).padding(.bottom, 20).frame(maxWidth: .infinity, alignment: .leading)
                }.scrollDismissesKeyboard(.interactively).scrollIndicators(.hidden).id(stage)
                Button {
                    if stage < 2 { stage += 1 } else { create() }
                } label: {
                    Text(
                        stage == 2
                            ? (prompt.isEmpty ? "Open editor" : "Make my edit")
                            : (stage == 0 && !sources.isEmpty ? "Next  ·  \(sources.count) selected" : "Next"))
                }.buttonStyle(Primary()).disabled(sources.isEmpty).padding(.bottom, 7)
            }.padding(.horizontal, 18)
            if let progress = library.progress { WaitCard(title: progress) }
        }.sheet(isPresented: $settings) { Preferences().sheetStyle() }
            .sheet(isPresented: $chooseReference) {
                AddMedia(title: "Choose reference", audio: false) { item in match(item) }.sheetStyle()
            }
            .failure($library.error)
    }
    var choose: some View {
        Group {
            Text("Choose your clips").font(.title.bold()).tracking(-0.8)
            Text("Tap in playback order. You can rearrange clips later.").font(.subheadline).foregroundStyle(Color.note)
            ImportRow { items in sources.append(contentsOf: items.map(\.id)) }
            let videos = library.catalog.media.filter { !$0.isAudio }
            if videos.isEmpty {
                VStack(spacing: 14) {
                    Image(systemName: "rectangle.stack.badge.plus").font(.system(size: 39, weight: .light))
                        .foregroundStyle(Color.iris)
                    Text("Import a talking video").font(.headline)
                    Text("Rillcut works with a private copy. Your originals stay untouched.").multilineTextAlignment(
                        .center
                    ).font(.subheadline).foregroundStyle(Color.note)
                }.frame(maxWidth: .infinity).padding(.vertical, 45).insetTile(24).padding(.top, 15)
            } else {
                Eyebrow("From assets")
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 16) {
                    ForEach(videos) { m in
                        Button {
                            if sources.contains(m.id) { sources.removeAll { $0 == m.id } } else { sources.append(m.id) }
                        } label: {
                            AssetTile(item: m, number: sources.firstIndex(of: m.id).map { $0 + 1 })
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }
    var style: some View {
        Group {
            Text("Start from").font(.title.bold()).tracking(-0.8)
            Text("Choose a template, a brand kit, or keep it simple.").font(.subheadline).foregroundStyle(Color.note)
            Eyebrow("Use a video as a base")
            Button {
                chooseReference = true
            } label: {
                HStack(spacing: 12) {
                    if let reference {
                        Thumbnail(media: library.media[reference.id]).frame(width: 33, height: 42).clipShape(
                            RoundedRectangle(cornerRadius: 7))
                    } else {
                        Image(systemName: "wand.and.stars").font(.headline).frame(width: 34, height: 34).background(
                            Color.tile, in: RoundedRectangle(cornerRadius: 10))
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(reference?.name ?? "Choose a video").font(.subheadline.bold()).lineLimit(1)
                        Text(reference?.summary ?? "Estimate its framing, colors and pace.").font(.caption)
                            .foregroundStyle(Color.note)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(Color.note)
                }.insetTile(11)
            }.buttonStyle(.plain)
            Eyebrow("Templates")
            ScrollViewReader { reader in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(Recipe.all) { r in
                            Button {
                                reference = nil
                                recipe = recipe == r.id ? nil : r.id
                                captions = recipe != nil
                                trim = recipe != nil && r.pause != nil
                            } label: {
                                RecipeTile(recipe: r, selected: recipe == r.id)
                            }.buttonStyle(.plain).id(r.id)
                        }
                    }.padding(.horizontal, 18)
                }.padding(.horizontal, -18).onAppear { if let recipe { reader.scrollTo(recipe, anchor: .center) } }
            }
            if let recipe {
                Text(Recipe.all[recipe].detail).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            }
            Button {
                reference = nil
                recipe = nil
                captions = false
                trim = false
            } label: {
                Label(
                    "No template", systemImage: recipe == nil && reference == nil ? "checkmark.circle.fill" : "circle")
            }.foregroundStyle(.white)
            Eyebrow("Brand kit")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(library.catalog.brands) { brand in
                        Button {
                            kit = brand.id == kit ? nil : brand.id
                            if kit != nil { captions = true }
                        } label: {
                            BrandChip(brand: brand, selected: kit == brand.id)
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }
    var brief: some View {
        Group {
            Text("Describe your edit").font(.title.bold()).tracking(-0.8)
            HStack {
                Image(systemName: "pencil")
                TextField("Edit name", text: $title).submitLabel(.done)
            }.insetTile()
            TextField("Cut the pauses, add neon captions and zoom in…", text: $prompt, axis: .vertical)
                .focused($writing).lineLimit(4...7).insetTile()
            PlanIndicator()
            Text(
                ai.online
                    ? (ai.shareWords
                        ? "Your prompt, settings and transcript go to OpenAI."
                        : "Only the prompt and timeline settings go to OpenAI.")
                    : "Try “warm look”, “cut pauses” or “title: A new start”. Connect ChatGPT in Settings for open-ended prompts."
            )
            .font(.footnote).foregroundStyle(Color.note)
            VStack(spacing: 14) {
                Toggle("Remove pauses", isOn: $trim)
                Divider()
                Toggle("Auto captions", isOn: $captions)
                if captions {
                    Picker("Language", selection: $language) {
                        ForEach(Transcript.languages, id: \.0) { l in Text(l.1).tag(l.0) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }.insetTile()
            Text("Speech stays on device. Apple may download a speech model.").font(.footnote).foregroundStyle(
                Color.note)
        }
    }
    private func match(_ file: Media) {
        library.progress = "Reading the reference on device…"
        Task {
            defer { library.progress = nil }
            do {
                reference = try await ReferenceStyle.inspect(file)
                recipe = nil
                trim = true
                captions = true
            } catch { library.error = error.localizedDescription }
        }
    }
    private func create() {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let media = library.media
        let clips = sources.compactMap { id in media[id].map { Clip(source: id, input: 0, output: $0.duration) } }
        guard !clips.isEmpty else { return }
        var p = Project(
            name: name.isEmpty
                ? (recipe.map { Recipe.all[$0].name } ?? "Edit \(library.catalog.projects.count+1)") : name,
            clips: clips)
        if let recipe {
            let r = Recipe.all[recipe]
            p.brand.style = r.style
            p.brand.accent = r.color
            p.look = r.look
            p.punch = r.punch
            if r.id == 5 {
                p.fade = true
                p.brand.font = "Serif"
            }
        }
        if let reference {
            p.brand.style = reference.dynamic ? .pop : .minimal
            p.brand.accent = reference.accent
            p.aspect = reference.aspect
            p.look = reference.look
            p.punch = reference.dynamic
        }
        if let brand = library.catalog.brands.first(where: { $0.id == kit }) { p.brand = brand }
        p.captions = captions
        p.initialPause = trim ? (reference?.pace ?? recipe.flatMap { Recipe.all[$0].pause } ?? 0.56) : nil
        p.initialPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        done(p)
    }
}
