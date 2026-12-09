import AppKit
import H3Engine
import SwiftUI
import UniformTypeIdentifiers

// Custom Clips' editor: in a joined generation every clip used to get the
// same prompt, so a story told in it (dark -> two lights -> singing -> a
// city) started over in each clip. The prompt box now holds what stays the
// same, and each clip says what happens in it, how long it is, which images
// it uses and which audio it lip-syncs to (CustomClips.swift). Clips can be
// written here, or in a storyboard file read in - by hand or by any tool.

/// The storyboard file the editor writes (and the simpler forms it reads).
struct StoryboardFile: Codable {
    struct Clip: Codable {
        var clip: Int
        var start: Double
        var seconds: Double
        var prompt: String
        /// Uses the form's reference images (written before Custom Clips;
        /// false reads as no images).
        var references: Bool? = nil
        var images: ChainClipSpec.Images? = nil
        var referencePaths: [String]? = nil
        /// The same references with a RefMod's strength and bundle member,
        /// written only when one has them (referencePaths alone would lose
        /// them); preferred over referencePaths when reading.
        var referenceItems: [ProjectDraft.Reference]? = nil
        var firstFrame: String? = nil
        var lastFrame: String? = nil
        var audio: ChainClipSpec.Audio? = nil
        var audioPath: String? = nil
        var audioOffset: Double? = nil
    }

    var version = 2
    var prompt: String
    var clips: [Clip]

    /// Reads the file written below, or looser forms: "clips" as plain
    /// strings, or the whole file one array of strings. Returns the common
    /// prompt (nil if the file has none) and the clips.
    static func read(_ data: Data) throws -> (prompt: String?, clips: [ChainClipSpec]) {
        let json = try JSONSerialization.jsonObject(with: data)
        func clips(_ value: Any?) -> [ChainClipSpec]? {
            guard let list = value as? [Any] else { return nil }
            var clips: [ChainClipSpec] = []
            for item in list {
                var clip = ChainClipSpec()
                if let text = item as? String {
                    clip.prompt = text
                } else if let object = item as? [String: Any], let text = object["prompt"] as? String {
                    clip.prompt = text
                    if let seconds = object["seconds"] as? Double {
                        clip.seconds = Int(seconds.rounded()).clamped(to: ChainClipSpec.secondsRange)
                    }
                    if object["references"] as? Bool == false { clip.images = .references }
                    if let images = (object["images"] as? String).flatMap(ChainClipSpec.Images.init(rawValue:)) {
                        clip.images = images
                    }
                    clip.references = ((object["referencePaths"] as? [String]) ?? []).map { path in
                        .init(kind: referenceKind(forPath: path).storedName, path: path)
                    }
                    if let items = object["referenceItems"] as? [[String: Any]] {
                        clip.references = items.compactMap { item in
                            guard let path = item["path"] as? String else { return nil }
                            let kind = (item["kind"] as? String) ?? referenceKind(forPath: path).storedName
                            let strength = (item["strength"] as? Double).map { Float(min(max($0, 0.05), 1)) }
                            return .init(kind: kind, path: path, strength: strength, member: item["member"] as? Int)
                        }
                    }
                    clip.firstFrame = object["firstFrame"] as? String
                    clip.lastFrame = object["lastFrame"] as? String
                    if let audio = (object["audio"] as? String).flatMap(ChainClipSpec.Audio.init(rawValue:)) {
                        clip.audio = audio
                    }
                    clip.audioPath = object["audioPath"] as? String
                    clip.audioOffset = (object["audioOffset"] as? Double) ?? 0
                } else {
                    return nil
                }
                clips.append(clip)
            }
            return clips.isEmpty ? nil : clips
        }
        if let list = clips(json) { return (nil, list) }
        guard let object = json as? [String: Any], let list = clips(object["clips"]) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let prompt = (object["prompt"] as? String) ?? (object["commonPrompt"] as? String)
        return (prompt, list)
    }
}

/// The form's row while the length is chained: what Custom Clips holds,
/// or a way into it from the equal clips of a length.
struct ClipPromptsSection: View {
    @ObservedObject var viewModel: GenerationViewModel
    @Binding var showingEditor: Bool
    @Environment(\.colorScheme) private var colorScheme
    private var palette: H3Palette { H3Palette(colorScheme) }

    var body: some View {
        if viewModel.usesCustomClips {
            HStack {
                Image(systemName: "list.number").foregroundStyle(palette.textSecondary)
                let total = String(format: "%.1f", viewModel.customClipsTotalSeconds)
                Text("Custom Clips: \(viewModel.customClips.count) clips, \(total) s in all").font(.caption)
                Spacer()
                Button("Edit…") {
                    viewModel.beginEditingClips()
                    showingEditor = true
                }
            }
            .padding(H3Spacing.md)
            .background(palette.surfaceMuted)
            .clipShape(RoundedRectangle(cornerRadius: H3Radius.control))
        } else {
            Button {
                viewModel.beginEditingClips()
                showingEditor = true
            } label: {
                Label("Edit the clips one by one…", systemImage: "list.number")
            }
            .font(.caption)
            .help("Set each joined clip's length, what happens in it, its images and its lip-sync audio (Custom Clips)")
        }
    }
}

struct CustomClipsSheet: View {
    @ObservedObject var viewModel: GenerationViewModel
    @ObservedObject var library: ModelLibrary
    @Binding var isPresented: Bool
    @State private var message: String?
    @Environment(\.colorScheme) private var colorScheme
    private var palette: H3Palette { H3Palette(colorScheme) }

    var body: some View {
        let plans = viewModel.chainClipPlans()
        let starts = chainClipStarts(frames: plans.map(\.frames), continues: plans.map(\.continues))
        VStack(alignment: .leading, spacing: H3Spacing.md) {
            Text("Custom Clips").font(.headline)
            Text("Lay out the joined clips one by one. From the second on, each clip carries over the last 0.9 s or so of the one before and continues it. Start from how the clip before ends, then describe the movement in this clip, how it ends, and what the camera does, and the story moves on.")
                .font(.caption)
                .foregroundStyle(palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: H3Spacing.lg) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Common directions (used for every clip: the people, their clothes, the style)").font(.caption.weight(.semibold))
                        ClipTextEditor(text: $viewModel.prompt, placeholder: "")
                    }
                    ForEach($viewModel.customClips) { $clip in
                        let index = viewModel.customClips.firstIndex { $0.id == clip.id } ?? 0
                        CustomClipRow(viewModel: viewModel, library: library, clip: $clip, index: index,
                                      start: index < starts.count ? starts[index] : 0,
                                      plan: index < plans.count ? plans[index] : nil)
                        Divider()
                    }
                    Button {
                        var clip = ChainClipSpec()
                        if let last = viewModel.customClips.last { clip.seconds = last.seconds }
                        viewModel.customClips.append(clip)
                    } label: {
                        Label("Add a Clip", systemImage: "plus")
                    }
                    .help("Adds one more clip below, continuing the story")
                }
                .padding(.trailing, H3Spacing.sm)
            }
            if let message {
                Text(message).font(.caption).foregroundStyle(palette.errorColor)
            }
            HStack {
                Button("Open…") { importFile() }
                    .help("Reads a file written here, or a JSON file of the same form")
                Button("Save…") { exportFile(starts: starts) }
                Spacer()
                Button("Cancel") {
                    viewModel.cancelEditingClips()
                    isPresented = false
                }
                .keyboardShortcut(.cancelAction)
                .help("Closes without the changes made here")
                Button("Done") {
                    viewModel.endEditingClips()
                    isPresented = false
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(H3Spacing.lg)
        // Fits a window at its minimum height (640); the clips scroll.
        .frame(width: 640)
        .frame(minHeight: 420, idealHeight: 560)
    }

    private func importFile() {
        message = nil
        guard let path = chooseFile(allowedContentTypes: [.json], startingIn: viewModel.project?.url.path) else {
            return
        }
        do {
            let file = try StoryboardFile.read(Data(contentsOf: URL(fileURLWithPath: path)))
            if let prompt = file.prompt, !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                viewModel.prompt = prompt
            }
            // The file can be anyone's: what it names is copied into the
            // project only from inside it (with none open, from nowhere -
            // nothing is inside the file itself).
            viewModel.noteInputsNamedOnDisk(file.clips.flatMap(\.paths),
                                            for: viewModel.project?.url ?? URL(fileURLWithPath: path),
                                            keeping: viewModel.formInputPaths)
            viewModel.customClips = file.clips
            viewModel.chained = true
            viewModel.chainCustom = true
        } catch {
            message = String(localized: "Couldn't read it. Choose a JSON file that lists the directions for each clip")
        }
    }

    private func exportFile(starts: [Int]) {
        message = nil
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "storyboard.json"
        if let project = viewModel.project { panel.directoryURL = project.url }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let file = StoryboardFile(
            prompt: viewModel.prompt,
            clips: viewModel.customClips.enumerated().map { index, clip in
                StoryboardFile.Clip(
                    clip: index + 1,
                    start: index < starts.count ? (Double(starts[index]) / 24 * 100).rounded() / 100 : 0,
                    seconds: (Double(clip.frames) / 24 * 100).rounded() / 100,
                    prompt: clip.prompt,
                    images: index > 0 ? clip.images : nil,
                    referencePaths: index > 0 && clip.images == .references ? clip.references.map(\.path) : nil,
                    referenceItems: index > 0 && clip.images == .references
                        && clip.references.contains(where: { $0.strength != nil || $0.member != nil })
                        ? clip.references : nil,
                    firstFrame: index > 0 && clip.images == .frames ? clip.firstFrame : nil,
                    lastFrame: index > 0 && clip.images == .frames ? clip.lastFrame : nil,
                    audio: index > 0 ? clip.audio : nil,
                    audioPath: index > 0 && clip.audio == .file ? clip.audioPath : nil,
                    audioOffset: index > 0 && clip.audio == .file ? clip.audioOffset : nil)
            })
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            try encoder.encode(file).write(to: url, options: .atomic)
        } catch {
            message = String(localized: "Couldn't save it (details: \(error.localizedDescription))")
        }
    }
}

/// One clip in Custom Clips' editor.
private struct CustomClipRow: View {
    @ObservedObject var viewModel: GenerationViewModel
    @ObservedObject var library: ModelLibrary
    @Binding var clip: ChainClipSpec
    /// A RefMod bundle just picked for this clip: which members to add.
    @State private var bundleChoice: RefModBundleChoice?
    let index: Int
    let start: Int
    let plan: ChainClipPlan?
    @Environment(\.colorScheme) private var colorScheme
    private var palette: H3Palette { H3Palette(colorScheme) }

    private var secondsRange: ClosedRange<Int> { ChainClipSpec.secondsRange }

    var body: some View {
        VStack(alignment: .leading, spacing: H3Spacing.sm) {
            HStack(spacing: H3Spacing.sm) {
                Text("Clip \(index + 1)").font(.callout.weight(.semibold))
                Text(timeRange).font(.caption).foregroundStyle(palette.textSecondary)
                if let audio = audioRange {
                    Text(audio).font(.caption).foregroundStyle(palette.textSecondary)
                }
                Spacer()
                Stepper(value: Binding(get: { clip.seconds },
                                       set: { clip.seconds = $0.clamped(to: secondsRange) }),
                        in: secondsRange) {
                    Text("\(clip.seconds) s").font(.caption).monospacedDigit()
                }
                .help("This clip's length")
                if viewModel.customClips.count > 1 {
                    Button {
                        let id = clip.id
                        viewModel.customClips.removeAll { $0.id == id }
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .help("Remove this clip")
                }
            }
            if index == 0 {
                Text("The first clip uses the panel's images (From image) and lip-sync settings.")
                    .font(.caption)
                    .foregroundStyle(palette.textSecondary)
            } else {
                imagesSection
                audioSection
            }
            ClipTextEditor(text: $clip.prompt, placeholder: String(localized: "(made from the common directions alone)"))
        }
        .sheet(item: $bundleChoice) { choice in
            RefModMemberPickerSheet(choice: choice, onCancel: { bundleChoice = nil }) { members in
                for member in members
                where !clip.references.contains(where: { $0.path == choice.path && $0.member == member }) {
                    clip.references.append(.init(kind: "refmod", path: choice.path, member: member))
                }
                bundleChoice = nil
            }
        }
    }

    // MARK: Images

    @ViewBuilder
    private var imagesSection: some View {
        Toggle("Use the same reference images", isOn: Binding(
            get: { clip.images == .same },
            set: { clip.images = $0 ? .same : .references }))
            .toggleStyle(.checkbox)
            .font(.caption)
            .help("Uses the reference images chosen in the panel for this clip too (without any there, the clip is made without images)")
        if clip.images != .same {
            VStack(alignment: .leading, spacing: H3Spacing.sm) {
                Picker("", selection: $clip.images) {
                    Text("Reference Images").tag(ChainClipSpec.Images.references)
                    Text("First/last image").tag(ChainClipSpec.Images.frames)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 280)
                if clip.images == .references {
                    ForEach(Array(clip.references.enumerated()), id: \.offset) { offset, reference in
                        if reference.kind == "refmod" {
                            RefModReferenceRow(
                                library: library, path: reference.path, member: reference.engineMember,
                                strength: Binding(
                                    get: { offset < clip.references.count ? clip.references[offset].strength ?? 1 : 1 },
                                    set: { value in
                                        guard offset < clip.references.count else { return }
                                        clip.references[offset].strength = value == 1 ? nil : value
                                    }),
                                onRemove: { clip.references.remove(at: offset) })
                        } else {
                            HStack {
                                Image(systemName: reference.kind == "audio" ? "waveform"
                                      : reference.kind == "video" ? "video" : "photo")
                                    .foregroundStyle(palette.textSecondary)
                                Text(URL(fileURLWithPath: reference.path).lastPathComponent).font(.caption)
                                Spacer()
                                Button("Remove") { clip.references.remove(at: offset) }.font(.caption)
                            }
                        }
                    }
                    HStack {
                        Button("Choose Files…") {
                            for path in chooseFiles(allowedContentTypes: referenceMediaTypes) {
                                addReference(path: path)
                            }
                        }
                        .font(.caption)
                        Menu("Add RefMod…") {
                            ForEach(library.refmods) { entry in
                                Button(entry.name) { addReference(path: entry.path) }
                            }
                            if !library.refmods.isEmpty { Divider() }
                            Button("Choose Files…") {
                                if let path = chooseFile(allowedContentTypes: safetensorsTypes, startingIn: defaultRefModDirectory) {
                                    addReference(path: path)
                                }
                            }
                        }
                        .font(.caption)
                        .fixedSize()
                        .help("Adds a saved RefMod (an encoded reference) to this clip's references. Model Manager > RefMod lists them.")
                        if clip.references.isEmpty {
                            Text("Without any, the clip continues the one before without images")
                                .font(.caption).foregroundStyle(palette.textSecondary)
                        }
                    }
                } else {
                    frameRow(label: String(localized: "First image"), path: $clip.firstFrame)
                    frameRow(label: String(localized: "Last image"), path: $clip.lastFrame)
                    Text(clip.firstFrame != nil
                         ? String(localized: "With a first frame, this clip doesn't continue the one before: it starts from that image (joined to the clip before with a cut).")
                         : String(localized: "With only a last frame, the clip still continues the one before and is made to end on that image."))
                        .font(.caption)
                        .foregroundStyle(palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.leading, H3Spacing.lg)
        }
    }

    /// Adds one picked file to this clip's references: a RefMod bundle asks
    /// which members to use (one row each), anything else is one row. A
    /// file (or bundle member) already there is not added twice.
    private func addReference(path: String) {
        viewModel.noteInputsChosen([path])
        let kind = referenceKind(forPath: path)
        if kind == .refmod, let info = try? H3RefModInfo.inspect(path: path), info.isBundle {
            bundleChoice = RefModBundleChoice(path: path, info: info)
            return
        }
        guard !clip.references.contains(where: { $0.path == path && $0.member == nil }) else { return }
        clip.references.append(.init(kind: kind.storedName, path: path))
    }

    private func frameRow(label: String, path: Binding<String?>) -> some View {
        HStack {
            Text(label).font(.caption)
            if let value = path.wrappedValue {
                Text(URL(fileURLWithPath: value).lastPathComponent).font(.caption)
                    .foregroundStyle(palette.textSecondary)
            }
            Spacer()
            Button(path.wrappedValue == nil ? String(localized: "Choose…") : String(localized: "Change…")) {
                if let chosen = chooseFile(allowedContentTypes: imageTypes) {
                    viewModel.noteInputsChosen([chosen])
                    path.wrappedValue = chosen
                }
            }
            .font(.caption)
            if path.wrappedValue != nil {
                Button("Remove") { path.wrappedValue = nil }.font(.caption)
            }
        }
    }

    // MARK: Audio

    @ViewBuilder
    private var audioSection: some View {
        HStack {
            Picker("Lip-sync audio", selection: $clip.audio) {
                Text("Carry on from the clip before").tag(ChainClipSpec.Audio.carryOn)
                Text("Change to another audio file").tag(ChainClipSpec.Audio.file)
                Text("No lip sync").tag(ChainClipSpec.Audio.none)
            }
            .font(.caption)
            .fixedSize()
            if clip.audio == .file {
                if let path = clip.audioPath {
                    Text(URL(fileURLWithPath: path).lastPathComponent).font(.caption)
                        .foregroundStyle(palette.textSecondary)
                }
                Button(clip.audioPath == nil ? String(localized: "Choose…") : String(localized: "Change…")) {
                    if let chosen = chooseFile(allowedContentTypes: forcedAudioTypes) {
                        viewModel.noteInputsChosen([chosen])
                        clip.audioPath = chosen
                    }
                }
                .font(.caption)
                TextField("Start", value: $clip.audioOffset, format: .number.precision(.fractionLength(0 ... 2)))
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 60)
                    .help("Where in the audio to start, in seconds")
                Text("s onward").font(.caption)
            }
        }
    }

    // MARK: Times

    private var timeRange: String {
        let from = String(format: "%.1f", Double(start) / 24)
        let to = String(format: "%.1f", Double(start + clip.frames) / 24)
        return String(localized: "\(from)–\(to) s")
    }

    /// With lip sync, where in the audio the clip is.
    private var audioRange: String? {
        guard let plan else { return nil }
        guard let path = plan.audioPath else {
            let lipSync = viewModel.forcedAudioPath != nil || viewModel.customClips.contains { $0.audio == .file }
            return lipSync ? String(localized: "(no lip sync)") : nil
        }
        let from = String(format: "%.1f", plan.audioOffset)
        let to = String(format: "%.1f", plan.audioOffset + Double(plan.frames) / 24)
        let name = URL(fileURLWithPath: path).lastPathComponent
        return String(localized: "(\(name) \(from)–\(to) s)")
    }
}

/// A short multi-line text box with a grey placeholder. PromptTextView
/// rather than TextEditor: it reports text an input method is still
/// converting, which TextEditor's binding doesn't see, so the placeholder
/// no longer sits over the first word of a Chinese prompt.
struct ClipTextEditor: View {
    @Binding var text: String
    var placeholder: String
    @State private var composing = false
    @Environment(\.colorScheme) private var colorScheme
    private var palette: H3Palette { H3Palette(colorScheme) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            PromptTextView(text: $text, onComposingChange: { composing = $0 })
            if text.isEmpty && !composing && !placeholder.isEmpty {
                Text(placeholder)
                    .font(.body)
                    .foregroundStyle(palette.textSecondary.opacity(0.75))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                    .allowsHitTesting(false)
            }
        }
        .frame(height: 58)
        .background(palette.surface)
        .clipShape(RoundedRectangle(cornerRadius: H3Radius.control))
        .overlay(RoundedRectangle(cornerRadius: H3Radius.control).stroke(palette.border, lineWidth: 1))
    }
}
