import H3Engine
import QuickLook
import SwiftUI

// Shown in grey while the prompt is empty; Tab turns it into real text.
// One is picked at random, and a new one each time the prompt is cleared.
private let promptSuggestions = [
    // The site's examples (index, joined example, enlarging comparison).
    "A small orange cat plays with a ball of yarn on a wooden floor in soft afternoon light. Static camera, gentle movement. Soft room ambience, no speech, no music.",
    "A street musician plays an acoustic guitar in a quiet stone plaza at dusk, warm lights in the windows behind him. Slow push-in camera. Gentle guitar melody, distant footsteps, no speech.",
    "A fluffy orange cat sits on a wooden windowsill, watching the garden outside. The cat slowly turns its head and gently moves its ears. Soft afternoon sunlight, a calm atmosphere, a fixed camera, realistic video. Quiet outdoor ambience and birds chirping. No speech, no subtitles.",
    "A young woman with long dark hair and freckles, wearing a chunky knitted sweater, turns her head toward the camera and smiles while the wind moves her hair, soft daylight, photorealistic",
    "Anime style, hand-drawn look. A girl with short pink hair in a blue school uniform runs along a seaside road, her hair and skirt flowing, bright summer clouds behind her.",
    "A cat playing with a ball of yarn.",
    // Short ones.
    "A red fox walks through fresh snow in a pine forest.",
    "Waves crash against a rocky shore at sunset.",
    "A street musician plays the violin on a rainy night in Paris.",
    "A hummingbird hovers beside a bright red flower.",
    "A steam train crosses a stone bridge in the mountains.",
    "A barista pours latte art into a cup of coffee.",
    "Children laugh as they run through a field of sunflowers.",
    "A campfire crackles under a sky full of stars.",
    "A golden retriever splashes into a lake to fetch a stick.",
]

// The same for the image side.
private let imagePromptSuggestions = [
    "A portrait photograph of an elderly potter in a sunlit workshop, shaping a clay bowl on a wheel, shelves of glazed ceramics behind him, shallow depth of field, natural window light.",
    "A yellow enamel teapot and a white cup on a blue wooden table, with a small handwritten sign that reads \"OPEN\" leaning against the teapot.",
    "A red fox standing in fresh snow at the edge of a pine forest, soft morning light, photorealistic.",
    "Anime style, hand-drawn look. A girl with short pink hair in a blue school uniform stands on a seaside road, bright summer clouds behind her.",
    "A lighthouse on a rocky cliff at sunset, long exposure, waves blurred into mist.",
    "A bowl of ramen on a wooden counter, steam rising, seen from above.",
]

private func randomPromptSuggestion(for kind: GenerationKind = .video, excluding current: String? = nil) -> String {
    let suggestions = kind == .image ? imagePromptSuggestions : promptSuggestions
    return suggestions.filter { $0 != current }.randomElement() ?? suggestions[0]
}

struct CreationFormView: View {
    @ObservedObject var viewModel: GenerationViewModel
    @ObservedObject var library: ModelLibrary
    @Binding var showingModelManager: Bool
    @ObservedObject private var presetStore = PresetStore.shared
    // Floating-panel placement, owned by ContentView: offset from the
    // bottom-centre home position, clamped to `bounds` (the window).
    @Binding var offset: CGSize
    @Binding var isCollapsed: Bool
    var bounds: CGSize
    @Environment(\.colorScheme) private var colorScheme
    @State private var dragBase: CGSize?
    /// The panel's own height, so moving it (and opening it once moved)
    /// keeps all of it inside the window.
    @State private var panelHeight: CGFloat = 0
    /// The input file shown in Quick Look (clicking its name).
    @State private var quickLookURL: URL?
    @State private var showingClipEditor = false
    /// The image model whose setup sheet is open.
    @State private var imageModelSetup: H3ImageModel?
    @State private var showingImageSeed = false
    @State private var showingCustomImageSize = false
    @State private var showingCustomVideoSize = false
    /// “Save as RefMod…” for this reference (RefModExtractSheet).
    @State private var refModSources: RefModSources?
    @State private var promptSuggestion = randomPromptSuggestion()
    /// The input method is converting text not yet in the prompt
    /// (PromptTextView.onComposingChange): the suggestion is hidden.
    @State private var promptComposing = false

    private var palette: H3Palette { H3Palette(colorScheme) }

    static let panelWidth: CGFloat = 640

    var body: some View {
        VStack(alignment: .leading, spacing: H3Spacing.md) {
            dragHandle
            if !isCollapsed {
                topRow
                // The image side has none of these: no input images,
                // continuation, lip sync or clips.
                if viewModel.generationKind == .video {
                    if viewModel.creationMethod == .image {
                        imageInputSection
                    }
                    if viewModel.continuation != nil {
                        continuationSection
                    }
                    lipSyncSection
                    if viewModel.isChained {
                        ClipPromptsSection(viewModel: viewModel, showingEditor: $showingClipEditor)
                    }
                } else if !viewModel.imageEditReferences.isEmpty {
                    imageEditSection
                }
                promptSection
            }
            bottomBar
        }
        .padding(.horizontal, H3Spacing.lg)
        .padding(.bottom, H3Spacing.lg)
        .padding(.top, 6)
        .frame(width: Self.panelWidth)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(palette.border, lineWidth: 1))
        .shadow(color: .black.opacity(0.25), radius: 18, y: 6)
        .background(GeometryReader { geometry in
            Color.clear
                .onAppear { panelHeight = geometry.size.height }
                .onChange(of: geometry.size.height) { _, height in panelHeight = height }
        })
        // Opened (taller) or the window made smaller: back inside.
        .onChange(of: panelHeight) { _, _ in offset = clamped(offset) }
        .onChange(of: bounds) { _, _ in offset = clamped(offset) }
        .quickLookPreview($quickLookURL)
        .sheet(item: $imageModelSetup) { model in
            H3ImageModelSetupView(library: library, model: model, busy: viewModel.isGeneratingImage) {
                imageModelSetup = nil
            }
        }
        .sheet(isPresented: $showingCustomImageSize) {
            CustomImageSizeSheet(viewModel: viewModel) { showingCustomImageSize = false }
        }
        .sheet(isPresented: $showingCustomVideoSize) {
            CustomVideoSizeSheet(viewModel: viewModel) { showingCustomVideoSize = false }
        }
        .sheet(isPresented: $showingClipEditor) {
            CustomClipsSheet(viewModel: viewModel, library: library, isPresented: $showingClipEditor)
        }
        .sheet(item: $refModSources) { sources in
            RefModExtractSheet(sources: sources.references, viewModel: viewModel, library: library, isPresented: Binding(
                get: { refModSources != nil }, set: { if !$0 { refModSources = nil } }))
        }
        .sheet(item: $viewModel.pendingRefModBundle) { choice in
            RefModMemberPickerSheet(choice: choice, onCancel: { viewModel.pendingRefModBundle = nil }) { members in
                for member in members {
                    viewModel.referenceImages.append(
                        H3ReferenceInput(kind: .refmod, path: choice.path, member: Int32(member)))
                }
                viewModel.pendingRefModBundle = nil
            }
        }
    }

    // MARK: Move · Collapse

    /// Drag to move the panel anywhere over the preview; double-click to
    /// put it back at the bottom centre.
    private var dragHandle: some View {
        ZStack {
            Capsule()
                .fill(palette.textSecondary.opacity(0.45))
                .frame(width: 44, height: 5)
            // Collapsed, the bottom row is the (much larger) open target.
            if !isCollapsed {
                HStack {
                    Spacer()
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) { isCollapsed = true }
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(palette.textSecondary)
                            .frame(width: 40, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Collapse the panel")
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 22)
        .contentShape(Rectangle())
        .gesture(
            // Measured in the window: in the handle's own space the
            // translation shrinks as the panel moves under the pointer,
            // and the panel falls behind it.
            DragGesture(minimumDistance: 2, coordinateSpace: .global)
                .onChanged { value in
                    let base = dragBase ?? offset
                    dragBase = base
                    offset = clamped(CGSize(width: base.width + value.translation.width,
                                            height: base.height + value.translation.height))
                }
                .onEnded { _ in dragBase = nil }
)
        .onTapGesture(count: 2) { withAnimation { offset = .zero } }
        .help("Drag to move, double-click to put it back")
    }

    /// The panel sits 20 pt above the window's bottom edge (ContentView);
    /// it may go up until its top is 8 pt below the window's top.
    private func clamped(_ proposed: CGSize) -> CGSize {
        let maxX = max(0, (bounds.width - Self.panelWidth) / 2 - 8)
        let height = panelHeight > 0 ? panelHeight : 140
        let maxUp = max(0, bounds.height - 20 - height - 8)
        return CGSize(width: min(max(proposed.width, -maxX), maxX),
                      height: min(max(proposed.height, -maxUp), 0))
    }

    // MARK: Creation Method · Presets · Advanced Settings

    private var presetMenu: some View {
        Menu {
            if presetStore.presets.isEmpty {
                Text("No saved presets")
            } else {
                ForEach(presetStore.presets) { preset in
                    let name = preset.id == presetStore.defaultID
                        ? String(localized: "\(preset.name) (Default)") : preset.name
                    Button {
                        viewModel.applyPreset(preset)
                    } label: {
                        if preset.id == viewModel.activePresetID {
                            Label(name, systemImage: "checkmark")
                        } else {
                            Text(name)
                        }
                    }
                }
            }
            Divider()
            Button("Save Current Settings as Preset…") {
                viewModel.presetPendingName = viewModel.presetFromCurrentSettings()
            }
            if !presetStore.presets.isEmpty {
                // New windows without a project start from the default, and
                // Advanced Settings' "Changed" is measured against it.
                Menu("Make Default") {
                    ForEach(presetStore.presets) { preset in
                        Toggle(preset.name, isOn: Binding(
                            get: { presetStore.defaultID == preset.id },
                            set: { presetStore.setDefault(id: $0 ? preset.id : nil) }))
                    }
                    Divider()
                    Toggle("None (App Defaults)", isOn: Binding(
                        get: { presetStore.defaultID == nil || presetStore.defaultPreset == nil },
                        set: { if $0 { presetStore.setDefault(id: nil) } }))
                }
                Menu("Delete") {
                    ForEach(presetStore.presets) { preset in
                        Button(preset.name) { viewModel.deletePreset(id: preset.id) }
                    }
                }
            }
        } label: {
            // The preset in use, marked when the form has moved off it.
            if let active = viewModel.activePreset {
                Label(active.modified ? String(localized: "\(active.preset.name) · modified") : active.preset.name,
                      systemImage: "square.stack")
            } else {
                Label("Presets", systemImage: "square.stack")
            }
        }
        .fixedSize()
        .help("Saves and applies the shape, size, length and advanced settings together (not the prompt)")
    }

    /// What is made (videos or images) leads; the rest is the video's: its
    /// Creation Method, and the presets and Advanced Settings, which hold the video's settings.
    /// (The prompt box's own row has no room for the switch: with it, the
    /// video's chips and Continue Generation no longer fit the panel.)
    private var topRow: some View {
        HStack(spacing: H3Spacing.sm) {
            kindMenu
            if viewModel.generationKind == .video {
                Picker("Mode", selection: $viewModel.creationMethod) {
                    ForEach(CreationMethod.allCases) { method in
                        Text(method.label).tag(method)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 170)

                Spacer(minLength: 0)

                presetMenu

                Button {
                    viewModel.showingAdvancedSettings = true
                } label: {
                    Label(viewModel.hasSettingsChanges ? String(localized: "Advanced Settings · modified") : String(localized: "Advanced Settings"),
                          systemImage: "slider.horizontal.3")
                }
                .help("Open Advanced Settings (⌘,)")
            } else {
                Button {
                    viewModel.chooseImageEditReferences()
                } label: {
                    Label("Add Reference Images…", systemImage: "photo.badge.plus")
                }
                .disabled(viewModel.isGenerating || viewModel.imageEditReferences.count >= viewModel.imageReferenceLimit
                          || !viewModel.imageModelCanEdit)
                .help(viewModel.imageModelCanEdit
                      ? String(localized: "Edits pictures of your own: the image is made from them as the prompt says. For an image of the project, use \"Edit This Image\" in the list or the preview")
                      : String(localized: "This image model cannot edit pictures yet"))
                .tutorialAnchor(.editReferences, viewModel.tutorial)
                Spacer(minLength: 0)
                imageSeedButton
            }
        }
    }

    // MARK: Image Seed

    /// The image side's seed: drawn anew for every image, or given. With
    /// several images only the first uses a given seed.
    private var imageSeedButton: some View {
        Button {
            showingImageSeed = true
        } label: {
            Label(viewModel.imageSeedFixed
                    ? (UInt64(viewModel.imageSeedText) != nil ? String(localized: "Seed \(viewModel.imageSeedText)")
                                                            : String(localized: "Seed (not entered)"))
                    : String(localized: "Seed: New Every Time"),
                  systemImage: "dice")
                .lineLimit(1)
        }
        .disabled(viewModel.isGenerating)
        .help("The value that decides the image's randomness (the seed). Fixed, the same settings make the same image")
        .popover(isPresented: $showingImageSeed, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: H3Spacing.sm) {
                Text("Randomness").font(.caption).foregroundStyle(palette.textSecondary)
                Picker("Randomness", selection: Binding(
                    get: { !viewModel.imageSeedFixed },
                    set: { useRandom in viewModel.imageSeedFixed = !useRandom }
)) {
                    Text("Random each time").tag(true)
                    Text("Fixed").tag(false)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 240)
                if viewModel.imageSeedFixed {
                    TextField("Seed", text: $viewModel.imageSeedText)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 240)
                    if UInt64(viewModel.imageSeedText) == nil {
                        Text(viewModel.imageSeedText.isEmpty
                             ? String(localized: "Enter a seed")
                             : String(localized: "The seed must be an integer from 0 to 18446744073709551615"))
                            .font(.caption).foregroundStyle(palette.errorColor)
                    }
                    if viewModel.imageCount > 1 {
                        Text("When several images are made, only the first uses this seed.")
                            .font(.caption).foregroundStyle(palette.textSecondary)
                    }
                }
                if let seed = viewModel.displayedImage?.record?.seed {
                    Button("Use the Seed of the Image Shown (\(seed))") {
                        viewModel.imageSeedFixed = true
                        viewModel.imageSeedText = seed
                    }
                    .font(.caption)
                }
            }
            .padding(H3Spacing.md)
            .frame(width: 272, alignment: .leading)
        }
    }

    // MARK: Image Editing (Reference Images)

    /// The pictures an image is edited from, in the order the prompt
    /// numbers them.
    private var imageEditSection: some View {
        VStack(alignment: .leading, spacing: H3Spacing.sm) {
            HStack(alignment: .firstTextBaseline) {
                Text("Image edit").font(.caption.weight(.semibold))
                Spacer()
                Button("Remove all references", systemImage: "xmark.circle") {
                    viewModel.removeAllImageEditReferences()
                }
                .font(.caption)
                .disabled(viewModel.isGenerating)
                .help("Removes every reference picture, back to making a picture from the prompt alone")
            }
            Text("The image is made from the reference images, changed as the prompt says. The prompt calls them by number, like <Picture 1> (for example: Edit <Picture 1>. Replace the cup with a bird. Keep everything else.).")
                .font(.caption)
                .foregroundStyle(palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: H3Spacing.sm) {
                    ForEach(Array(viewModel.imageEditReferences.enumerated()), id: \.element) { index, path in
                        EditReferenceTile(
                            number: index + 1, path: path, count: viewModel.imageEditReferences.count,
                            preview: { quickLookURL = $0 },
                            insertTag: { viewModel.appendPictureTag(index + 1) },
                            move: { viewModel.moveImageEditReference(at: index, by: $0) },
                            remove: { viewModel.removeImageEditReference(at: index) })
                    }
                }
            }
            .disabled(viewModel.isGenerating)
            if let plan = viewModel.currentImagePlan {
                imagePlanView(plan)
            }
        }
        .task(id: viewModel.imagePlanKey) { await viewModel.refreshImagePlan() }
        .padding(H3Spacing.md)
        .background(palette.surfaceMuted)
        .clipShape(RoundedRectangle(cornerRadius: H3Radius.control))
    }

    /// What the edit's references add (h3_image_plan), and whether it fits.
    private func imagePlanView(_ plan: H3GenerationPlan) -> some View {
        let gib = 1024.0 * 1024.0 * 1024.0
        let peak = String(format: "%.1f", Double(plan.peakBytes) / gib)
        let memory = String(format: "%.0f", Double(plan.memoryBytes) / gib)
        return VStack(alignment: .leading, spacing: 2) {
            Text("Tokens the references add: \(plan.ditReferenceTokens + plan.visionTokens) (the more and the larger the references, the longer it takes)")
            Text("Memory needed: about \(peak) GB (this Mac has \(memory) GB)")
            switch plan.verdict {
            case .ok:
                EmptyView()
            case .tight:
                Text(plan.textTokens > plan.textFastLimit
                     ? String(localized: "The text encoder's tokens pass the fast method's limit (\(plan.textFastLimit)), so a slower method is used")
                     : String(localized: "Memory is tight. Expect swapping and a much slower run"))
                    .foregroundStyle(palette.errorColor)
            case .tooLarge:
                Text(plan.textTokens > plan.textTokenLimit
                     ? String(localized: "Too many reference images to generate. Use fewer references")
                     : String(localized: "Too large for this Mac's memory. Use fewer references or a smaller size"))
                    .foregroundStyle(palette.errorColor)
            }
        }
        .font(.caption)
        .foregroundStyle(palette.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Image Input

    private var imageInputSection: some View {
        VStack(alignment: .leading, spacing: H3Spacing.sm) {
            // Here rather than next to From Text · From Image: both segmented
            // pickers plus Presets and Advanced Settings were wider than the panel,
            // and the fixed-size row pushed out past both edges.
            Picker("Image use", selection: $viewModel.imageInputMode) {
                ForEach(ImageInputMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .tutorialAnchor(.imageInput, viewModel.tutorial)
            switch viewModel.imageInputMode {
            case .firstLastFrame:
                Text("The video starts from this image.").font(.caption).foregroundStyle(palette.textSecondary)
                ImagePickerRow(label: String(localized: "First image"), path: $viewModel.firstFramePath,
                               choose: viewModel.pickFirstFrame) { quickLookURL = $0 }
                if viewModel.lastFramePath != nil {
                    ImagePickerRow(label: String(localized: "Last image"), path: $viewModel.lastFramePath,
                                   choose: viewModel.pickLastFrame) { quickLookURL = $0 }
                } else {
                    Button("Also Set the Last Image…") { viewModel.pickLastFrame() }
                        .font(.caption)
                }

            case .referenceImage:
                Text("Makes a video guided by the look, motion or sound of the files. The first frame is not necessarily the same. Audio alone cannot be a reference: add it with an image or a video. Saved RefMods (encoded references) can be added too.")
                    .font(.caption)
                    .foregroundStyle(palette.textSecondary)
                HStack {
                    Text("Reference images, videos and audio").font(.caption).foregroundStyle(palette.textSecondary)
                    Spacer()
                    Menu("Add RefMod…") {
                        ForEach(library.refmods) { entry in
                            Button(entry.name) { viewModel.addReference(path: entry.path) }
                        }
                        if !library.refmods.isEmpty { Divider() }
                        Button("Choose Files…") {
                            if let path = chooseFile(allowedContentTypes: safetensorsTypes, startingIn: defaultRefModDirectory) {
                                viewModel.addReference(path: path)
                            }
                        }
                    }
                    .fixedSize()
                    .help("Adds a saved RefMod (an encoded reference) to the references. Model Manager > RefMod lists them.")
                    Button("Choose Files…") { viewModel.addReferenceImages() }
                }
                if !viewModel.referenceImages.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(viewModel.referenceImages.enumerated()), id: \.element.id) { index, reference in
                            if reference.kind == .refmod {
                                RefModReferenceRow(
                                    library: library, path: reference.path, member: reference.member,
                                    strength: Binding(
                                        get: { reference.strength },
                                        set: { viewModel.setReferenceStrength(id: reference.id, $0) }),
                                    number: index + 1,
                                    onRemove: { viewModel.removeReferenceImages(at: IndexSet(integer: index)) })
                            } else {
                                HStack {
                                    Image(systemName: referenceIcon(for: reference.kind))
                                        .foregroundStyle(palette.textSecondary)
                                    Text(verbatim: "\(index + 1).").font(.caption)
                                    FileLink(path: reference.path) { quickLookURL = $0 }
                                    Spacer()
                                    Button("Save as RefMod…") { refModSources = RefModSources(references: [reference]) }
                                        .font(.caption)
                                        .help("Encodes this reference once and saves it as a RefMod file.")
                                    Button("Remove") {
                                        viewModel.removeReferenceImages(at: IndexSet(integer: index))
                                    }
                                    .font(.caption)
                                }
                            }
                        }
                    }
                    let images = viewModel.referenceImages.filter { $0.kind == .image }
                    if images.count > 1 {
                        Button("Stack Images into a RefMod…") { refModSources = RefModSources(references: images) }
                            .font(.caption)
                            .help("Stacks the reference images into one RefMod (each encoded on its own and placed in order, the \"stack\" form of ComfyUI-MiniMaxH3Mod). Suited to several pictures of the same character.")
                    }
                    if let plan = viewModel.currentGenerationPlan {
                        referencePlanView(plan)
                    }
                }
            }
        }
        .task(id: viewModel.generationPlanKey) { await viewModel.refreshGenerationPlan() }
        .padding(H3Spacing.md)
        .background(palette.surfaceMuted)
        .clipShape(RoundedRectangle(cornerRadius: H3Radius.control))
    }

    /// What the references add (h3_plan_generation), and whether it fits.
    private func referencePlanView(_ plan: H3GenerationPlan) -> some View {
        let gib = 1024.0 * 1024.0 * 1024.0
        let ratio = String(format: "%.1f", plan.ditCostRatio)
        let peak = String(format: "%.1f", Double(plan.peakBytes) / gib)
        let memory = String(format: "%.0f", Double(plan.memoryBytes) / gib)
        return VStack(alignment: .leading, spacing: 2) {
            if plan.referenceVideoFrames > 0 {
                Text("The reference video's first \(plan.referenceVideoFrames) frames are used, at \(plan.referenceVideoWidth)×\(plan.referenceVideoHeight)")
            }
            Text("Tokens the references add: \(plan.ditReferenceTokens) (about \(ratio) times the computation without them)")
            Text("Text encoder: \(plan.textTokens) tokens (limit \(plan.textTokenLimit))")
            Text("Memory needed: about \(peak) GB (this Mac has \(memory) GB)")
            switch plan.verdict {
            case .ok:
                EmptyView()
            case .tight:
                Text(plan.textTokens > plan.textFastLimit
                     ? String(localized: "The text encoder's tokens pass the fast method's limit (\(plan.textFastLimit)), so a slower method is used")
                     : String(localized: "Memory is tight. Expect swapping and a much slower run"))
                    .foregroundStyle(palette.errorColor)
            case .tooLarge:
                Text(plan.textTokens > plan.textTokenLimit
                     ? String(localized: "This passes the text encoder's limit and cannot be generated. Use a shorter reference video or fewer references")
                     : String(localized: "This Mac does not have the memory to generate this. Use a shorter reference video, or a smaller size or duration"))
                    .foregroundStyle(palette.errorColor)
            }
        }
        .font(.caption)
        .foregroundStyle(palette.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Continue (continuation)

    @ViewBuilder
    private var continuationSection: some View {
        if let continuation = viewModel.continuation {
            VStack(alignment: .leading, spacing: H3Spacing.sm) {
                Text("Continues this video. Its last \(continuation.frames) frames (about 0.9 s) carry over, so the new video starts the way the original ends. To join them, use Join Up to Here and Export in Project Videos.")
                    .font(.caption)
                    .foregroundStyle(palette.textSecondary)
                if let enlargement = continuation.enlargement {
                    Text("This continues an enlarged video. The continuation is made at the original's size, then enlarged \(enlargement.factor.label) the same way (\(enlargement.upscaler.label)).")
                        .font(.caption)
                        .foregroundStyle(palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Image(systemName: "arrow.turn.down.right").foregroundStyle(palette.textSecondary)
                        .tutorialAnchor(.continuation, viewModel.tutorial)
                    Text("Continues").font(.caption)
                    FileLink(path: continuation.videoURL.path) { quickLookURL = $0 }
                    Spacer()
                    Button("Remove") { viewModel.continuation = nil }
                }
            }
            .padding(H3Spacing.md)
            .background(palette.surfaceMuted)
            .clipShape(RoundedRectangle(cornerRadius: H3Radius.control))
        }
    }

    // MARK: Match Audio (lip sync)

    /// Forced audio: the chosen file's audio becomes the soundtrack and the
    /// picture is generated to match it. A one-line button until a file is
    /// chosen, so the panel stays as small as before for everyone else.
    @ViewBuilder
    private var lipSyncSection: some View {
        if let path = viewModel.forcedAudioPath {
            VStack(alignment: .leading, spacing: H3Spacing.sm) {
                Text("Makes the picture, such as mouth movements, to match this audio. The video's sound is this audio itself.")
                    .font(.caption)
                    .foregroundStyle(palette.textSecondary)
                HStack {
                    Image(systemName: "waveform").foregroundStyle(palette.textSecondary)
                    Text("Audio").font(.caption)
                    FileLink(path: path) { quickLookURL = $0 }
                    Spacer()
                    TextField("Start", value: $viewModel.forcedAudioOffset,
                              format: .number.precision(.fractionLength(0 ... 2)))
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 64)
                        .help("Where in the audio to start, in seconds")
                    Text("s onward").font(.caption)
                        .tutorialAnchor(.lipSync, viewModel.tutorial)
                    Button("Change…") { viewModel.pickForcedAudio() }
                    Button("Remove") { viewModel.forcedAudioPath = nil }
                }
            }
            .padding(H3Spacing.md)
            .background(palette.surfaceMuted)
            .clipShape(RoundedRectangle(cornerRadius: H3Radius.control))
        } else {
            Button {
                viewModel.pickForcedAudio()
            } label: {
                Label("Match a Voice or Song (Lip Sync)…", systemImage: "waveform")
            }
            .font(.caption)
            .help("Choose an audio file to make a video that matches it")
        }
    }

    private func referenceIcon(for kind: H3ReferenceKind) -> String {
        switch kind {
        case .video, .videoAudio: return "video"
        case .audio: return "waveform"
        case .image: return "photo"
        case .refmod: return "cube"
        }
    }

    // MARK: Video Content (Prompt)

    private var promptSection: some View {
        VStack(alignment: .leading, spacing: H3Spacing.sm) {
            // Composer layout: the basic shape/size/length choices and the
            // generate button live in a toolbar along the bottom edge of the
            // prompt box. Return generates, Shift+Return starts a new line.
            VStack(spacing: 0) {
                ZStack(alignment: .topLeading) {
                    // Each side has its own prompt, kept while the other is used.
                    PromptTextView(text: viewModel.generationKind == .image ? $viewModel.imagePrompt : $viewModel.prompt,
                                   suggestion: promptSuggestion,
                                   onSubmit: { viewModel.requestGenerate() },
                                   onComposingChange: { promptComposing = $0 })
                    .frame(height: 84)
                    .tutorialAnchor(.prompt, viewModel.tutorial)
                    .onChange(of: shownPrompt.isEmpty) { wasEmpty, isEmpty in
                        if isEmpty && !wasEmpty {
                            promptSuggestion = randomPromptSuggestion(for: viewModel.generationKind, excluding: promptSuggestion)
                        }
                    }
                    .onChange(of: viewModel.generationKind) { _, kind in
                        promptSuggestion = randomPromptSuggestion(for: kind)
                    }
                    if shownPrompt.isEmpty && !promptComposing {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(promptSuggestion)
                                .font(.body)
                                .lineLimit(3)
                            Text("Tab to use · Enter to generate · Shift+Enter for a new line")
                                .font(.caption)
                        }
                        .foregroundStyle(palette.textSecondary.opacity(0.75))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .allowsHitTesting(false)
                    }
                }
                HStack(spacing: H3Spacing.sm) {
                    if viewModel.generationKind == .image {
                        // The video's model is in the window's toolbar.
                        imageModelMenu
                        imageAspectMenu
                        imageSizeMenu
                        imageCountMenu
                        Spacer(minLength: 0)
                        importImagesButton
                    } else {
                        aspectMenu
                        sizeMenu
                        durationMenu
                        // Several videos are kept in a project: without one,
                        // generating asks for it (BatchProjectSheet).
                        batchMenu
                        Spacer(minLength: 0)
                        continueButtons
                    }
                    generateButton
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
            .background(palette.surface)
            .clipShape(RoundedRectangle(cornerRadius: H3Radius.editor))
            .overlay(
                RoundedRectangle(cornerRadius: H3Radius.editor)
                    .stroke(palette.border, lineWidth: 1)
)

        }
    }

    /// The prompt the box shows: the video's or the image's.
    private var shownPrompt: String {
        viewModel.generationKind == .image ? viewModel.imagePrompt : viewModel.prompt
    }

    // MARK: Video / Image Switch and Image Model

    private var kindMenu: some View {
        Menu {
            Picker("Make", selection: $viewModel.generationKind) {
                ForEach(GenerationKind.allCases) { kind in
                    Label(kind.label, systemImage: kind.systemImage).tag(kind)
                }
            }
            .pickerStyle(.inline)
        } label: {
            composerChip(systemImage: viewModel.generationKind.systemImage, text: viewModel.generationKind.label)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(viewModel.isGenerating)
        .help("Switch between making videos and making images. Each keeps its own prompt and settings")
        .tutorialAnchor(.kind, viewModel.tutorial)
    }

    /// The image model in use. Without one, the way to add it.
    private var imageModelMenu: some View {
        let active = library.activeImageModel
        return Menu {
            if !library.imageModels.isEmpty {
                Picker("Image model", selection: Binding(
                    get: { active?.id },
                    set: { id in if let id { library.selectImageModel(id: id) } }
)) {
                    ForEach(library.imageModels) { model in
                        Text(model.name).tag(Optional(model.id))
                    }
                }
                .pickerStyle(.inline)
                Divider()
            }
            // The text encoder MiniMax H3 Image reads: the shared 32B or a
            // light one (P-H3-Image has its own).
            Picker("Text encoder", selection: $viewModel.imageTextEncoder) {
                ForEach(TextEncoderChoice.allCases) { choice in
                    Text(choice.isReady ? choice.label : String(localized: "\(choice.label) (not set up)")).tag(choice)
                }
            }
            .pickerStyle(.inline)
            if viewModel.imageTextEncoder != .standard {
                Button(viewModel.imageTextEncoder.isReady ? String(localized: "Manage Text Encoder…")
                                                          : String(localized: "Set Up Text Encoder…")) {
                    viewModel.textEncoderSetupShown = viewModel.imageTextEncoder
                }
            }
            Divider()
            Button("Download Image Model (MiniMax H3 Image)…") { imageModelSetup = .h3 }
            Button("Download Image Model (P-H3-Image)…") { imageModelSetup = .ph3 }
            Button("Download Image Model (P-H3-Image, Using the Video Model)…") { imageModelSetup = .ph3LoRA }
            Button("Add Image Model Folder…") { viewModel.chooseAndAddImageModel() }
            if let active {
                Button("Remove \"\(active.name)\" from the List") { library.removeImageModel(id: active.id) }
                    .help("Only removes it from the list; the folder is not deleted")
            }
        } label: {
            composerChip(systemImage: "cube",
                         text: active.map { shortModelName($0.name) } ?? String(localized: "Add Image Model"))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(viewModel.isGenerating)
        .help(active.map { String(localized: "Image model: \($0.name)") }
              ?? String(localized: "There is no model for making images yet. Download one, or choose a model folder to add"))
        .tutorialAnchor(.imageModel, viewModel.tutorial)
    }

    /// A model's name cut to fit the chip (the full one is in its help).
    private func shortModelName(_ name: String) -> String {
        name.count > 14 ? name.prefix(13) + "…" : name
    }

    // MARK: Image Shape · Size · Count

    private var imageAspectMenu: some View {
        Menu {
            Picker("Shape", selection: Binding(
                get: { viewModel.imageSizeProfile.shape },
                set: { shape in
                    // Keep Standard/Large, or the video canvas, when the shape changes;
                    // a custom size turns between landscape and portrait.
                    let current = viewModel.imageSizeProfile
                    let size = current.dimensions
                    if current.tier == nil, !current.isVideoCanvas, current.shape != .square, shape != .square {
                        viewModel.imageSizeProfile = .custom(width: size.height, height: size.width)
                    } else {
                        viewModel.imageSizeProfile = current.tier.map { .preset(shape, $0) } ?? .videoCanvas(shape)
                    }
                }
)) {
                ForEach(AspectShape.allCases) { shape in
                    Label(shape.label, systemImage: shape.systemImage).tag(shape)
                }
            }
            .pickerStyle(.inline)
        } label: {
            composerChip(systemImage: viewModel.imageSizeProfile.shape.systemImage,
                         text: viewModel.imageSizeProfile.shape.label)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Shape")
    }

    private var imageSizeMenu: some View {
        Menu {
            let current = viewModel.imageSizeProfile
            Picker("Size", selection: $viewModel.imageSizeProfile) {
                ForEach(ImageSizeTier.allCases) { tier in
                    let profile = ImageSizeProfile.preset(current.shape, tier)
                    Text("\(tier.label) (\(profile.resolutionLabel))").tag(profile)
                }
                // The video's own canvas: such an image starts a video of
                // the same size as it is.
                let video = ImageSizeProfile.videoCanvas(current.shape)
                Text("For video (\(video.resolutionLabel))").tag(video)
                if current.tier == nil && !current.isVideoCanvas {
                    Text("Custom (\(current.resolutionLabel))").tag(current)
                }
            }
            .pickerStyle(.inline)
            Divider()
            Button("Custom…") { showingCustomImageSize = true }
        } label: {
            composerChip(systemImage: "arrow.up.left.and.arrow.down.right", text: viewModel.imageSizeProfile.tierLabel)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Size (\(viewModel.imageSizeProfile.label))")
        .tutorialAnchor(.imageSize, viewModel.tutorial)
    }

    private var imageCountMenu: some View {
        Menu {
            Picker("Count", selection: $viewModel.imageCount) {
                ForEach([1, 2, 3, 4, 5, 6, 8, 10, 15, 20], id: \.self) { value in
                    Text("\(value) images").tag(value)
                }
            }
            .pickerStyle(.inline)
        } label: {
            composerChip(systemImage: "square.stack.3d.down.right",
                         text: String(localized: "×\(viewModel.imageCount)"))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Generates one after another with the same prompt and settings and a different seed each, saving them in the project")
    }

    /// Image files into the project's images, without generating.
    private var importImagesButton: some View {
        Button {
            viewModel.chooseAndImportImages()
        } label: {
            composerChip(systemImage: "square.and.arrow.down", text: String(localized: "Import"), menu: false)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .disabled(viewModel.isImportingImages || viewModel.isGenerating)
        .help("Brings image files into the project as its images (saved as PNG)")
    }

    // MARK: Screen Shape · Length (bottom of the prompt field)

    private var aspectMenu: some View {
        Menu {
            Picker("Shape", selection: Binding(
                get: { viewModel.sizeProfile.shape },
                set: { shape in
                    // Keep Small/Medium/Large and the upscale when the shape changes; a
                    // custom size goes back to the presets at Medium.
                    let current = viewModel.sizeProfile
                    viewModel.sizeProfile = .preset(shape, current.tier ?? .medium,
                                                    upscaled: current.upscaled)
                }
)) {
                ForEach(AspectShape.allCases) { shape in
                    Label(shape.label, systemImage: shape.systemImage).tag(shape)
                }
            }
            .pickerStyle(.inline)
        } label: {
            composerChip(systemImage: viewModel.sizeProfile.shape.systemImage,
                         text: viewModel.sizeProfile.shape.label)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Shape")
    }

    private var sizeMenu: some View {
        Menu {
            let current = viewModel.sizeProfile
            Picker("Size", selection: Binding(
                get: { current.tier },
                set: { tier in
                    guard let tier else { return }
                    viewModel.sizeProfile = .preset(current.shape, tier, upscaled: current.upscaled)
                }
)) {
                ForEach(SizeTier.allCases) { tier in
                    let profile = SizeProfile.preset(current.shape, tier, upscaled: current.upscaled)
                    Text("\(tier.label) (\(profile.resolutionLabel))").tag(Optional(tier))
                }
                if current.isCustom {
                    Text("Custom (\(current.resolutionLabel))").tag(SizeTier?.none)
                }
            }
            .pickerStyle(.inline)
            Divider()
            Toggle(isOn: Binding(
                get: { current.upscaled },
                set: { viewModel.sizeProfile = viewModel.sizeProfile.withUpscale($0) }
)) {
                Text("Upscale 2x (generated at \(current.canvasLabel))")
            }
            Button("Custom…") { showingCustomVideoSize = true }
        } label: {
            composerChip(systemImage: "arrow.up.left.and.arrow.down.right", text: sizeChipText)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Size (\(viewModel.sizeProfile.label))")
    }

    private var sizeChipText: String {
        let profile = viewModel.sizeProfile
        let name = profile.tier?.label ?? String(localized: "Custom")
        return profile.upscaled ? String(localized: "\(name) ×2") : name
    }

    /// 1-15 s in one generation, and for joined generation: 15 s of equal clips, or
    /// Custom Clips laid out clip by clip.
    private var durationMenu: some View {
        Menu {
            Picker("In One Generation", selection: durationSelection) {
                ForEach(secondsRange, id: \.self) { value in
                    Text("\(value) s").tag("single-\(value)")
                }
            }
            .pickerStyle(.inline)
            Picker("Joined Generation", selection: durationSelection) {
                Text("15 s Joined").tag("chain-\(chainedSecondsRange.lowerBound)")
            }
            .pickerStyle(.inline)
            // A toggle, for the menu's check mark while it is in use.
            Toggle("Custom Clips…", isOn: Binding(
                get: { viewModel.usesCustomClips },
                set: { _ in
                    viewModel.beginEditingClips()
                    showingClipEditor = true
                }))
        } label: {
            composerChip(systemImage: viewModel.isChained ? "film.stack" : "clock",
                         text: viewModel.durationLabel)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Length")
    }

    /// After a generation: carry on from the video in the preview, or join
    /// a continuation with what it continues.
    @ViewBuilder
    private var continueButtons: some View {
        if let video = viewModel.joinableDisplayedVideo {
            Button {
                viewModel.exportJoined(endingAt: video)
            } label: {
                composerChip(systemImage: "film.stack", text: String(localized: "Join and Export"), menu: false)
            }
            .buttonStyle(.plain)
            .help("Joins this video with the one it continues into one video, over their overlap")
        }
        if viewModel.canContinueDisplayedVideo {
            Button {
                viewModel.continueDisplayedVideo()
            } label: {
                composerChip(systemImage: "arrow.turn.down.right", text: String(localized: "Continue"), menu: false)
            }
            .buttonStyle(.plain)
            .help(viewModel.project == nil
                  ? String(localized: "Continues the video in the preview. First you create a project to keep it in")
                  : String(localized: "Continues the video in the preview (its last 0.9 s or so carry over)"))
        }
    }

    private var durationSelection: Binding<String> {
        Binding(
            get: {
                viewModel.usesCustomClips ? "custom"
                    : (viewModel.isChained ? "chain-" : "single-") + String(viewModel.seconds)
            },
            set: { tag in
                let parts = tag.split(separator: "-")
                guard parts.count == 2, let value = Int(parts[1]) else { return }
                viewModel.setDuration(seconds: value, chained: parts[0] == "chain")
            })
    }

    private var batchMenu: some View {
        Menu {
            Picker("Count", selection: $viewModel.batchCount) {
                ForEach([1, 2, 3, 4, 5, 6, 8, 10, 15, 20], id: \.self) { value in
                    Text("\(value) videos").tag(value)
                }
            }
            .pickerStyle(.inline)
        } label: {
            composerChip(systemImage: "square.stack.3d.down.right",
                         text: String(localized: "×\(viewModel.batchCount)"))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(viewModel.isChained)
        .help(viewModel.isChained
              ? String(localized: "A joined generation makes one video")
              : String(localized: "Makes several videos in a row with the same prompt and settings and different seeds, saved in the project (with a fixed seed, only the first video uses it; the rest are random). Without a project, you create or choose one when generating"))
    }

    private func composerChip(systemImage: String, text: String, menu: Bool = true) -> some View {
        HStack(spacing: 5) {
            Image(systemName: systemImage)
            Text(text).lineLimit(1)
            if menu {
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
        }
        .font(.callout)
        .foregroundStyle(palette.textPrimary)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(palette.surfaceMuted)
        .clipShape(Capsule())
    }

    // MARK: Bottom Fixed Area

    private var bottomBar: some View {
        HStack(spacing: H3Spacing.sm) {
            if isCollapsed {
                // Collapsed, the whole row (all but the generate button)
                // opens the panel - the chevron alone was too small a target.
                Button(action: expand) {
                    HStack(spacing: H3Spacing.sm) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(collapsedPromptLine)
                                .font(.callout)
                                .foregroundStyle(viewModel.promptIsEmpty ? palette.textSecondary : palette.textPrimary)
                                .lineLimit(1)
                            statusText.lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "chevron.up")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(palette.textSecondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Click to expand the panel")

                // The prompt box (and its buttons) is hidden while collapsed;
                // Continue Generation shows here too, as a finished video collapses it.
                if viewModel.generationKind == .video { continueButtons }
                generateButton
            } else {
                statusText
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var statusText: some View {
        Group {
            // An empty prompt already shows its grey suggestion; no need
            // for a red error line as well.
            if let message = viewModel.validationMessage, !viewModel.promptIsEmpty {
                Text(message).foregroundStyle(palette.errorColor)
            } else {
                Text(([viewModel.draftSummaryText] + [viewModel.draftEstimateText].compactMap { $0 })
                    .joined(separator: summarySeparator))
                    .foregroundStyle(palette.textSecondary)
                    .help("The estimate for this Mac comes from the current settings and past generations")
            }
        }
        .font(.caption)
    }

    private var collapsedPromptLine: String {
        let firstLine = shownPrompt
            .split(whereSeparator: \.isNewline)
            .first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return firstLine.map(String.init) ?? String(localized: "Enter a prompt")
    }

    private func expand() {
        withAnimation(.easeInOut(duration: 0.15)) { isCollapsed = false }
    }

    /// Round icon at the prompt's bottom-right: generate, or stop while a
    /// generation runs. ⌘Return also generates.
    private var generateButton: some View {
        Button {
            if viewModel.isGenerating { viewModel.cancel() } else { viewModel.requestGenerate() }
        } label: {
            Image(systemName: viewModel.isGenerating ? "stop.fill" : "arrow.up")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(Circle().fill(generateEnabled ? palette.accent : palette.textSecondary.opacity(0.4)))
        }
        .buttonStyle(.plain)
        .disabled(!generateEnabled)
        .keyboardShortcut(.return, modifiers: .command)
        .help(viewModel.isGenerating ? String(localized: "Cancel")
              : viewModel.generationKind == .image ? String(localized: "Make Image (Enter / ⌘Return)")
              : String(localized: "Generate (Enter / ⌘Return)"))
        .accessibilityLabel(viewModel.isGenerating ? String(localized: "Cancel")
                            : viewModel.generationKind == .image ? String(localized: "Make Image") : String(localized: "Generate"))
        .tutorialAnchor(.generate, viewModel.tutorial)
    }

    private var generateEnabled: Bool {
        viewModel.isGenerating ? !viewModel.isCancelling : viewModel.canGenerate
    }
}

/// One reference of an image edit: the picture, its number in the prompt
/// and what can be done with it. The picture is not cached anywhere (it
/// may be a file outside any project).
private struct EditReferenceTile: View {
    let number: Int
    let path: String
    let count: Int
    let preview: (URL) -> Void
    let insertTag: () -> Void
    let move: (Int) -> Void
    let remove: () -> Void
    @State private var image: NSImage?

    private var tag: String { GenerationViewModel.pictureTag(number) }

    var body: some View {
        VStack(spacing: 4) {
            Button {
                preview(URL(fileURLWithPath: path))
            } label: {
                ZStack(alignment: .topLeading) {
                    Color.black
                    if let image {
                        Image(nsImage: image).resizable().scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    Text(verbatim: "\(number)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.black.opacity(0.65), in: Capsule())
                        .padding(3)
                }
                .frame(width: 72, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .help("\(URL(fileURLWithPath: path).lastPathComponent) (click to look at it)")
            Button(action: insertTag) {
                Text(verbatim: tag).font(.caption2).lineLimit(1)
            }
            .buttonStyle(.link)
            .help("Adds \(tag) to the end of the prompt")
        }
        .contextMenu {
            Button("Add \(tag) to the Prompt", action: insertTag)
            Button("Move Earlier") { move(-1) }.disabled(number == 1)
            Button("Move Later") { move(1) }.disabled(number == count)
            Divider()
            Button("Remove", action: remove)
        }
        .overlay(alignment: .topTrailing) {
            // Large enough to find and hit at a glance (it was a 13-pt
            // mark that people did not notice).
            Button(action: remove) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 18))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, Color.black.opacity(0.75))
                    .shadow(color: .black.opacity(0.4), radius: 1.5)
            }
            .buttonStyle(.plain)
            .padding(2)
            .help("Remove this reference image")
        }
        .task(id: path) {
            let url = URL(fileURLWithPath: path)
            image = await Task.detached(priority: .utility) {
                ImageMetadata.thumbnail(at: url, maxSide: 216).map {
                    NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height))
                }
            }.value
        }
    }
}

private struct ImagePickerRow: View {
    let label: String
    @Binding var path: String?
    let choose: () -> Void
    let preview: (URL) -> Void

    var body: some View {
        HStack {
            Text(label).font(.caption).frame(width: 84, alignment: .leading)
            if let path {
                FileLink(path: path, preview: preview)
            } else {
                Text("Not selected").font(.caption)
            }
            Spacer()
            Button("Change…", action: choose)
            if path != nil {
                Button("Remove") { path = nil }
            }
        }
    }
}

/// An input file's name as a link: clicking it shows the file in Quick
/// Look (image, video or audio) without leaving the app.
private struct FileLink: View {
    let path: String
    let preview: (URL) -> Void
    @State private var hovering = false

    var body: some View {
        Button {
            preview(URL(fileURLWithPath: path))
        } label: {
            Text(URL(fileURLWithPath: path).lastPathComponent)
                .font(.caption)
                .underline(hovering)
                .foregroundStyle(Color.accentColor)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .buttonStyle(.plain)
        .onHover { inside in
            hovering = inside
            if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
        }
        .help("Click to preview")
    }
}

