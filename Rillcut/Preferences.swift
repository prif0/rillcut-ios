import Speech
import SwiftUI

struct PlanIndicator: View {
    @EnvironmentObject var ai: Assistant
    var body: some View {
        HStack(spacing: 6) {
            if ai.online {
                Text("Using ChatGPT plan")
                Text("·")
                Link("Manage usage", destination: OpenAIClient.usage).foregroundStyle(Color.iris)
            } else {
                Image(systemName: "iphone")
                Text("On device")
            }
        }.font(.caption).foregroundStyle(Color.note)
    }
}
struct Preferences: View {
    @EnvironmentObject var ai: Assistant
    @AppStorage("language") var language = "en-US"
    @Environment(\.dismiss) var dismiss
    var body: some View {
        NavigationStack {
            Form {
                Section("Edit assistant") {
                    if ai.connected {
                        Label(ai.email, systemImage: "checkmark.circle.fill").lineLimit(1).foregroundStyle(.white)
                        Toggle("Use ChatGPT for prompts", isOn: $ai.usePlan)
                        if ai.usePlan {
                            if !ai.models.isEmpty {
                                Picker("Model", selection: $ai.selected) {
                                    ForEach(ai.models) { model in Text(model.display_name).tag(model.slug) }
                                }
                            } else {
                                Button("Reload models") { Task { await ai.refreshModels() } }
                            }
                            Toggle("Include transcript", isOn: $ai.shareWords)
                            Text(
                                ai.shareWords
                                    ? "Each prompt includes up to 2,200 timed words. Turn this off to keep all speech on this device."
                                    : "Only your instruction and basic timeline settings go to OpenAI. No audio or video is sent."
                            )
                            .font(.footnote).foregroundStyle(Color.note)
                        }
                        if ai.online { Text("Using ChatGPT plan").font(.footnote).foregroundStyle(Color.note) }
                        Button("Sign out", role: .destructive) { Task { await ai.signOut() } }
                    } else {
                        Text(
                            "Use your ChatGPT plan to turn instructions into editable cuts, titles and styles. Rillcut also understands simple commands offline."
                        )
                        .font(.subheadline)
                        Toggle("Remember on this iPhone", isOn: $ai.remember)
                        Text(
                            ai.remember
                                ? "Your session will be stored in this iPhone’s Keychain."
                                : "Session tokens stay in memory. Rillcut keeps a registration ID for your next sign-in."
                        )
                        .font(.caption).foregroundStyle(Color.note)
                        ForEach(ai.profiles) { profile in
                            Button("Reconnect " + profile.title) { Task { await ai.signIn(profile) } }
                        }
                        Button {
                            Task { await ai.signIn() }
                        } label: {
                            Text(ai.profiles.isEmpty ? "Continue with ChatGPT" : "Use another ChatGPT account")
                        }.buttonStyle(Primary()).disabled(ai.busy)
                        if ai.busy { ProgressView("Connecting…") }
                    }
                    if let problem = ai.problem { Text(problem).foregroundStyle(.orange).font(.subheadline) }
                    Link("Manage usage", destination: OpenAIClient.usage)
                }
                Section("Speech") {
                    Picker("Spoken language", selection: $language) {
                        ForEach(Transcript.languages, id: \.0) { item in Text(item.1).tag(item.0) }
                    }
                    Text(
                        "Audio is analyzed on this iPhone. Apple may need to download a language model. Availability depends on your device and language."
                    )
                    .font(.footnote).foregroundStyle(Color.note)
                }
                Section("Storage") {
                    Text(
                        "Imported files and edits stay on this iPhone and are excluded from iCloud backup. Export finished movies before deleting the app."
                    )
                    .font(.footnote).foregroundStyle(Color.note)
                    LabeledContent("Rillcut", value: "1.0 · 1")
                }
            }.navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.disabled(ai.busy) }
                }
        }.interactiveDismissDisabled(ai.busy)
            .alert("ChatGPT connected", isPresented: $ai.welcome) {
                Button("Continue", role: .cancel) {}
                Link("Manage usage", destination: OpenAIClient.usage)
            } message: {
                Text(
                    "Eligible edits use your ChatGPT plan. Manage usage in ChatGPT settings. Your footage stays on this iPhone."
                )
            }
    }
}

struct ColorDots: View {
    @Binding var selection: String
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                ForEach(Brand.palette, id: \.self) { color in
                    Button {
                        selection = color
                    } label: {
                        Circle().fill(Color(rgb: color)).frame(width: 30, height: 30)
                            .overlay {
                                if selection == color {
                                    Image(systemName: "checkmark").font(.footnote.bold()).foregroundStyle(.black)
                                }
                            }
                            .frame(width: 44, height: 44)
                    }.accessibilityLabel("Color " + color).accessibilityAddTraits(color == selection ? .isSelected : [])
                }
                ColorPicker(
                    "Custom color",
                    selection: Binding(
                        get: { Color(rgb: selection) },
                        set: { color in
                            var r: CGFloat = 0
                            var g: CGFloat = 0
                            var b: CGFloat = 0
                            var a: CGFloat = 0
                            UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
                            selection = String(format: "%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
                        }), supportsOpacity: false
                ).labelsHidden().frame(width: 44, height: 44)
            }
        }
    }
}
struct StyleTiles: View {
    @Binding var kit: Brand
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 10) {
            ForEach(CaptionStyle.allCases) { style in
                Button {
                    kit.style = style
                } label: {
                    VStack(spacing: 5) {
                        Image(uiImage: art(style)).resizable().scaledToFit().padding(.horizontal, 5)
                            .frame(maxWidth: .infinity).frame(height: 52)
                            .background(.black, in: RoundedRectangle(cornerRadius: 11))
                            .overlay(
                                RoundedRectangle(cornerRadius: 11).strokeBorder(
                                    .white.opacity(style == kit.style ? 1 : 0), lineWidth: 1.7))
                        Text(style.rawValue).font(.caption2.weight(.medium)).lineLimit(1)
                            .foregroundStyle(style == kit.style ? .white : Color.note)
                    }
                }.buttonStyle(.plain).accessibilityAddTraits(style == kit.style ? .isSelected : [])
            }
        }
    }
    private func art(_ style: CaptionStyle) -> UIImage {
        var copy = kit
        copy.style = style
        return CaptionArt().caption(
            style == .blast ? ["WOW"] : ["Rill", "cut"], active: style == .blast || style == .type ? 0 : 1, brand: copy,
            size: 36, width: 300)
    }
}
struct BrandControls: View {
    @Binding var kit: Brand
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Eyebrow("Highlight")
            ColorDots(selection: $kit.accent)
            Eyebrow("Secondary color")
            ColorDots(selection: $kit.second)
            Eyebrow("Typeface")
            Picker("Font", selection: $kit.font) {
                ForEach(Brand.fonts, id: \.self) { Text($0).tag($0) }
            }.pickerStyle(.segmented)
            Eyebrow("Caption style")
            StyleTiles(kit: $kit)
        }
    }
}
struct BrandEditor: View {
    @Environment(\.dismiss) var dismiss
    @EnvironmentObject var library: Library
    @EnvironmentObject var ai: Assistant
    @State var brand: Brand
    @State private var brief = ""
    @State private var loading = false
    @State private var issue: String?
    @State private var confirm = false
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Round("xmark", "Discard changes") { dismiss() }
                Spacer()
                Text(brand.name).font(.headline).lineLimit(1)
                Spacer()
                Round("checkmark", "Save brand", bright: true) {
                    library.put(brand)
                    dismiss()
                }.disabled(brand.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }.padding(.horizontal, 16)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ZStack(alignment: .topTrailing) {
                        LinearGradient(colors: [Color.tile, .black, .black], startPoint: .top, endPoint: .bottom)
                        Text(brand.handle).font(.caption2.weight(.semibold)).padding(11).lineLimit(1)
                        Image(
                            uiImage: CaptionArt().caption(
                                ["this", "is", "your", "brand"], active: 3, brand: brand, size: 68, width: 560)
                        )
                        .resizable().scaledToFit().padding(.horizontal, 6).frame(maxHeight: .infinity)
                    }.frame(width: 155, height: 264).clipShape(RoundedRectangle(cornerRadius: 19))
                        .overlay(RoundedRectangle(cornerRadius: 19).stroke(.white.opacity(0.13)))
                        .frame(maxWidth: .infinity)
                    Eyebrow("Describe your brand")
                    TextField("Bold yellow captions for workouts", text: $brief, axis: .vertical).lineLimit(2...4)
                        .insetTile()
                    Button(ai.online ? "Style with ChatGPT" : "Match a style") { suggest() }.buttonStyle(Primary())
                        .disabled(loading || brief.isEmpty)
                    PlanIndicator()
                    Eyebrow("Identity")
                    VStack(spacing: 14) {
                        HStack {
                            Image(systemName: "textformat")
                            TextField("Brand name", text: $brand.name)
                        }
                        Divider()
                        HStack {
                            Image(systemName: "at")
                            TextField("@handle", text: $brand.handle).textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }
                    }.insetTile()
                    BrandControls(kit: $brand)
                    if library.catalog.brands.contains(where: { $0.id == brand.id }) {
                        Button("Delete brand kit", role: .destructive) { confirm = true }.frame(maxWidth: .infinity)
                            .padding(.top, 17)
                    }
                }.padding(18)
            }.scrollDismissesKeyboard(.interactively)
        }.background(.black).failure($issue)
            .confirmationDialog(
                "Delete this brand kit? Existing edits will keep their style.", isPresented: $confirm,
                titleVisibility: .visible
            ) {
                Button("Delete kit", role: .destructive) {
                    library.deleteBrand(brand.id)
                    dismiss()
                }
            }
    }
    func suggest() {
        loading = true
        Task {
            defer { loading = false }
            do {
                var temp = Project(name: "Brand", clips: [])
                temp.brand = brand
                let plan = try await ai.plan(
                    "Choose only caption style and highlight color for this brand. " + brief, project: temp, media: [:])
                if plan.style == nil && plan.color == nil {
                    issue = "Try a style and color, such as pink neon or bold yellow."
                } else {
                    _ = plan.apply(&temp, media: [:])
                    brand = temp.brand
                }
            } catch { issue = error.localizedDescription }
        }
    }
}
