import AppKit
import H3Engine
import SwiftUI

/// The dialog behind the toolbar's "Model Management" button and the engine-status
/// popover's "Model Management…" link. Manages ModelLibrary's two independent
/// lists - registered H3 checkpoint directories and registered LoRA files -
/// side by side in one sheet, since both are "pick a file/folder once,
/// reuse it by name later" in the same shape.
struct ModelManagerView: View {
    @ObservedObject var library: ModelLibrary
    /// The window's tours (a first-use tour points at the title).
    let tutorial: TutorialController
    /// Called after the active model changes (a direct selection, or the
    /// previously-active model being removed) so GenerationViewModel can
    /// reload the engine. Not called for LoRA changes - the stack only takes
    /// effect at the next generate() call, no engine reload needed.
    var onActiveModelChange: (UUID?) -> Void
    /// A generation is running (the model in use can't be removed then).
    var isGenerating = false
    /// The active model takes no LoRA (HyperFlow H3 Flash): the LoRA list
    /// says so above its checks, which stay for a plain H3 model.
    var lorasUnused = false
    /// The section to open at ("loras", ...); nil: the H3 models.
    var startingSection: String? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var section: Section = .models
    /// The image model whose setup sheet is open.
    @State private var imageModelSetup: H3ImageModel?
    @State private var imageModelMessage: String?
    @State private var renamingModelID: UUID?
    @State private var renamingLoRAID: UUID?
    @State private var renameText: String = ""
    @State private var showingDownloadWizard = false
    @State private var detailModel: H3ModelEntry?
    @State private var removingModel: H3ModelEntry?
    @State private var addingRef2VA: H3ModelEntry?
    /// Bumped when a model's folder changed under the list (Ref2VA added):
    /// the rows read their folders while drawing, so they draw again.
    @State private var folderVersion = 0
    @State private var removalMessage: String?
    @State private var showingImport = false
    /// A LoRA picked from a folder macOS guards, waiting for the choice to
    /// move it into the LoRA folder.
    @State private var pendingProtectedLoRA: PendingLoRA?
    @State private var movingLoRA = false
    @State private var loraMoveError: String?

    private struct PendingLoRA: Identifiable {
        let id = UUID()
        let path: String
        let folderName: String
    }

    private var palette: H3Palette { H3Palette(colorScheme) }

    /// The upscaler model whose setup sheet is open.
    @State private var upscalerSetup: UpscalerModelRef?
    /// Bumped when a setup sheet closes: what it downloaded or removed is
    /// on disk, not in any state the rows would follow.
    @State private var upscalerVersion = 0

    private enum Section: String, CaseIterable, Identifiable {
        case models, images, loras, refmods, upscalers
        var id: String { rawValue }
        var label: String {
            switch self {
            case .models: return String(localized: "H3 models")
            case .images: return String(localized: "Image model")
            case .loras: return "LoRA"
            case .refmods: return "RefMod"
            case .upscalers: return String(localized: "Upscaling models")
            }
        }
    }

    @State private var renamingRefModID: UUID?
    @State private var refmodRenameText = ""
    @State private var refmodMessage: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Model Manager").font(.system(size: 18, weight: .semibold))
                    .tutorialAnchor(.modelManager, tutorial)
                Spacer()
                Button("Close") { dismiss() }
            }
            .padding(H3Spacing.lg)

            Picker("", selection: $section) {
                ForEach(Section.allCases) { item in Text(item.label).tag(item) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, H3Spacing.lg)
            .padding(.bottom, H3Spacing.md)

            Divider()

            switch section {
            case .models: modelsSection
            case .images: imageModelsSection
            case .loras: lorasSection
            case .refmods: refmodsSection
            case .upscalers: upscalersSection
            }
        }
        .frame(width: 560, height: 460)
        .background(palette.canvas)
        // A file put back, or the Documents-folder permission granted since,
        // shows up on the next look.
        .onAppear {
            if let wanted = startingSection.flatMap(Section.init(rawValue:)) { section = wanted }
            library.retryFailedLoRAInfo()
            library.retryFailedRefModInfo()
            library.syncRefModFolder()
        }
    }

    // MARK: H3 models

    private var modelsSection: some View {
        VStack(spacing: 0) {
            if library.models.isEmpty {
                emptyState(String(localized: "No H3 models are registered."))
            } else {
                List {
                    ForEach(library.models) { model in
                        modelRow(model)
                    }
                }
                .listStyle(.inset)
                .id(folderVersion)
            }
            if let removalMessage {
                Text(removalMessage).font(.caption).foregroundStyle(palette.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, H3Spacing.md).padding(.top, H3Spacing.sm)
            }
            HStack {
                Text("Register a folder containing FL2VA (and, optionally, Ref2VA).")
                    .font(.caption)
                    .foregroundStyle(palette.textSecondary)
                Spacer()
                Button("Import GGUF…") { showingImport = true }
                Button("Download and Add…") { showingDownloadWizard = true }
                Button("Add Folder…") { addModel() }
            }
            .padding(H3Spacing.md)
        }
        .sheet(item: $removingModel) { model in
            ModelRemoveView(model: model, others: library.models.filter { $0.id != model.id },
                            imageModels: library.imageModels,
                            onRemove: { plan in remove(model, deleting: plan) },
                            onCancel: { removingModel = nil })
        }
        .sheet(item: $detailModel) { model in
            ModelDetailView(model: model) { detailModel = nil }
        }
        .sheet(item: $addingRef2VA) { model in
            AddRef2VAView(model: model,
                          onFinished: { addingRef2VA = nil; folderVersion += 1 },
                          onCancelled: { addingRef2VA = nil; folderVersion += 1 })
        }
        .sheet(isPresented: $showingImport) {
            ModelImportView(
                library: library,
                onImported: { path, use in
                    let wasEmpty = library.models.isEmpty
                    library.addModel(path: path)
                    if use, let entry = library.models.first(where: { $0.path == path }) {
                        onActiveModelChange(entry.id)
                    } else if wasEmpty {
                        onActiveModelChange(library.activeModelID)
                    }
                    showingImport = false
                },
                onCancelled: { showingImport = false }
)
        }
        .sheet(isPresented: $showingDownloadWizard) {
            ModelDownloadWizardView(
                suggestedDestination: defaultH3ModelDownloadPath,
                onCompleted: { path, _ in
                    let wasEmpty = library.models.isEmpty
                    library.addModel(path: path)
                    if wasEmpty { onActiveModelChange(library.activeModelID) }
                    showingDownloadWizard = false
                },
                onCancelled: { showingDownloadWizard = false },
                library: library,
                onImported: { path, use in
                    let wasEmpty = library.models.isEmpty
                    library.addModel(path: path)
                    if use, let entry = library.models.first(where: { $0.path == path }) {
                        onActiveModelChange(entry.id)
                    } else if wasEmpty {
                        onActiveModelChange(library.activeModelID)
                    }
                    showingDownloadWizard = false
                }
)
        }
    }

    private func modelRow(_ model: H3ModelEntry) -> some View {
        HStack(alignment: .top, spacing: H3Spacing.sm) {
            Image(systemName: model.id == library.activeModelID ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(model.id == library.activeModelID ? palette.accent : palette.textSecondary)
            VStack(alignment: .leading, spacing: 2) {
                if renamingModelID == model.id {
                    TextField("Name", text: $renameText, onCommit: {
                        library.renameModel(id: model.id, name: renameText)
                        renamingModelID = nil
                    })
                    .textFieldStyle(.roundedBorder)
                } else {
                    Text(model.name).font(.body)
                }
                Text(model.path)
                    .font(.caption)
                    .foregroundStyle(palette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(modelStatusText(model))
                    .font(.caption2)
                    .foregroundStyle(palette.textSecondary)
            }
            Spacer()
            Button {
                detailModel = model
            } label: {
                Image(systemName: "info.circle")
            }
            .buttonStyle(.borderless)
            .help("Shows what this model holds (DiT, text part and VAE formats, caches and more)")
            Menu {
                Button("Show Details…") { detailModel = model }
                if !modelHasRef2VA(model) {
                    Button("Add Ref2VA…") { addingRef2VA = model }
                }
                Button("Rename") {
                    renameText = model.name
                    renamingModelID = model.id
                }
                Button("Delete…", role: .destructive) { removingModel = model }
                    .disabled(isGenerating && model.id == library.activeModelID)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .frame(width: 24)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            // switchModel(to:) always reloads (needed after a download
            // finishes into the already-active entry) - guard the redundant
            // case here instead, so re-tapping the current row is a no-op.
            if model.id != library.activeModelID { onActiveModelChange(model.id) }
        }
        .padding(.vertical, 4)
    }

    private func modelStatusText(_ model: H3ModelEntry) -> String {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        func has(_ subpath: String) -> Bool {
            fm.fileExists(atPath: model.path + subpath, isDirectory: &isDir) && isDir.boolValue
        }
        var parts = [
            has("/FL2VA") ? String(localized: "FL2VA present") : String(localized: "no FL2VA"),
            has("/Ref2VA") ? String(localized: "Ref2VA present") : String(localized: "no Ref2VA"),
        ]
        if let manifest = ModelImportManifest.load(modelPath: model.path) {
            parts.append(String(localized: "Imported from GGUF (\(manifest.summary))"))
        }
        return parts.joined(separator: summarySeparator)
    }

    /// Unregisters the model (moving off it first when it is in use, so the
    /// engine lets go of its files), then deletes the planned files.
    /// Unregisters the model (moving off it first when it is in use, so the
    /// engine lets go of its files), then deletes its caches and, if asked,
    /// moves its files to the Trash.
    private func remove(_ model: H3ModelEntry, deleting plan: ModelRemovalPlan) {
        removingModel = nil
        let name = model.name, path = model.path, deletesFiles = plan.includesFiles
        if deletesFiles {
            // Not from under an image being generated in any window that
            // reads this model's text encoder.
            let images = library.imageModels.map { (name: $0.name, path: $0.path) }
            if let problem = SharedTextEncoder.removalProblem(
                videoModel: path, imageModels: images, videoModelPaths: library.models.map(\.path)) {
                removalMessage = problem
                return
            }
            // From here on nothing new reads it, and no copy is given up
            // for it. A copy given up for it while the sheet was open has
            // made an image model read it that the sheet did not warn of:
            // not deleted then (the list as the sheet has it, this model first).
            let videos = [path] + library.models.filter { $0.id != model.id }.map(\.path)
            let readers = SharedTextEncoder.beginRemoval(ofVideoModel: path, imageModels: images, videoModelPaths: videos)
            if let reader = readers.first(where: { !plan.warnedDependents.contains($0.directory) }) {
                SharedTextEncoder.endRemoval(ofVideoModel: path)
                removalMessage = String(localized: "The image model \"\(reader.name)\" has come to read this video model's text encoder. No files were deleted. Open the deletion sheet again to see what happens to that image model.")
                return
            }
        }
        let wasActive = model.id == library.activeModelID
        library.removeModel(id: model.id)
        if wasActive { onActiveModelChange(library.activeModelID) }
        removalMessage = plan.includesFiles
            ? String(localized: "Moving the files of “\(name)” to the Trash…")
            : String(localized: "Removed “\(name)” from Model Manager (its files are kept).")
        Task {
            let failed = await Task.detached { plan.execute() }.value
            if deletesFiles { SharedTextEncoder.endRemoval(ofVideoModel: path) }
            let format = { (bytes: Int64) in ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
            var message: String
            if !failed.isEmpty {
                message = String(localized: "Some of “\(name)” could not be removed: \(failed.joined(separator: ", "))")
            } else if plan.includesFiles {
                message = plan.freedBytes < 1_000_000
                    ? String(localized: "Moved the files of “\(name)” to the Trash (they share their data with other files, so emptying it frees almost nothing).")
                    : String(localized: "Moved the files of “\(name)” to the Trash (emptying it frees about \(format(plan.freedBytes))).")
            } else {
                message = String(localized: "Removed “\(name)” from Model Manager (its files are kept).")
            }
            if failed.isEmpty && plan.cacheBytes > 0 {
                message += String(localized: " Deleting the caches freed about \(format(plan.cacheBytes)).")
            }
            removalMessage = message
        }
    }

    private func addModel() {
        guard let path = chooseDirectory() else { return }
        library.addModel(path: path)
    }

    // MARK: LoRA

    private var lorasSection: some View {
        VStack(spacing: 0) {
            if lorasUnused && !library.loras.isEmpty {
                Text("The current model (HyperFlow H3 Flash) takes no add-on models (LoRA). The checks stay and are used when you switch to a plain MiniMax-H3 model.")
                    .font(.caption)
                    .foregroundStyle(palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, H3Spacing.md)
                    .padding(.vertical, H3Spacing.sm)
            }
            if library.loras.isEmpty {
                emptyState(String(localized: "No LoRAs are registered."))
            } else {
                List {
                    ForEach(library.loras) { entry in
                        loraRow(entry)
                    }
                    .onMove { library.moveLoRAs(fromOffsets: $0, toOffset: $1) }
                }
                .listStyle(.inset)
            }
            HStack {
                if movingLoRA {
                    ProgressView().controlSize(.small)
                    Text("Moving to the LoRA folder…")
                        .font(.caption)
                        .foregroundStyle(palette.textSecondary)
                } else if let loraMoveError {
                    Text(loraMoveError)
                        .font(.caption)
                        .foregroundStyle(palette.errorColor)
                        .lineLimit(2)
                } else {
                    Text("Checked LoRAs are applied together (up to \(maxStackedLoRAs); drag to reorder).")
                        .font(.caption)
                        .foregroundStyle(palette.textSecondary)
                }
                Spacer()
                Button("Open Folder") { openLoRAFolder() }
                    .help("Opens the LoRA folder (\(defaultLoRADirectory)) in Finder. Put files there, then pick them with “Add…”.")
                Button("Add…") { addLoRA() }
                    .disabled(movingLoRA)
            }
            .padding(H3Spacing.md)
        }
        .confirmationDialog("Move it to the LoRA folder?", isPresented: Binding(
            get: { pendingProtectedLoRA != nil }, set: { if !$0 { pendingProtectedLoRA = nil } }
), presenting: pendingProtectedLoRA) { pending in
            Button("Move and Add") { addLoRA(pending.path, moving: true, copying: false) }
            Button("Copy and Add") { addLoRA(pending.path, moving: true, copying: true) }
            Button("Add Where It Is") { addLoRA(pending.path, moving: false, copying: false) }
            Button("Cancel", role: .cancel) {}
        } message: { pending in
            Text("The file you picked is in \(pending.folderName). macOS protects that folder, so if you add it from there you may be asked for access permission every time the app starts. Moving it to the LoRA folder (\(defaultLoRADirectory)) avoids that.")
        }
    }

    private func loraRow(_ entry: LoRAEntry) -> some View {
        VStack(alignment: .leading, spacing: H3Spacing.xs) {
            loraMainRow(entry)
            // Its own line under the name column: inside that column it
            // widened the row past the sheet and pushed the menu to the edge.
            loraSamplingControls(entry)
                .padding(.leading, loraCheckboxIndent)
            if let provenance = library.provenance(for: entry) {
                loraProvenanceText(provenance)
                    .padding(.leading, loraCheckboxIndent)
            }
        }
        .padding(.vertical, 4)
    }

    /// Where a file whose SHA-256 the app knows came from, and what that
    /// revision declared (ModelLibrary.knownLoRAProvenance). A record, not
    /// a judgement: which conditions apply to a use is the user's call.
    private func loraProvenanceText(_ provenance: LoRAProvenance) -> some View {
        Text("Recorded origin: its SHA-256 matches the file of \(provenance.repo) revision \(provenance.revisionShort) (\(provenance.revisionDate)). That revision's README declares the license \(provenance.declaredLicense). \(provenance.note)")
            .font(.caption2)
            .foregroundStyle(palette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Checkbox width plus the row spacing, so the line below lines up
    /// with the name.
    private let loraCheckboxIndent: CGFloat = 16 + H3Spacing.sm

    private func loraMainRow(_ entry: LoRAEntry) -> some View {
        HStack(alignment: .top, spacing: H3Spacing.sm) {
            Toggle("", isOn: Binding(
                get: { entry.enabled },
                set: { library.setLoRAEnabled(id: entry.id, $0) }
))
            .toggleStyle(.checkbox)
            .labelsHidden()
            .disabled(!entry.enabled && library.enabledLoRAs.count >= maxStackedLoRAs)
            VStack(alignment: .leading, spacing: 2) {
                if renamingLoRAID == entry.id {
                    TextField("Name", text: $renameText, onCommit: {
                        library.renameLoRA(id: entry.id, name: renameText)
                        renamingLoRAID = nil
                    })
                    .textFieldStyle(.roundedBorder)
                } else {
                    Text(entry.name).font(.body)
                }
                Text(entry.path)
                    .font(.caption)
                    .foregroundStyle(palette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                loraInfoText(entry)
            }
            Spacer()
            HStack(spacing: 4) {
                Text("Strength").font(.caption2).foregroundStyle(palette.textSecondary)
                TextField("1", text: Binding(
                    get: { entry.scaleText },
                    set: { library.setLoRAScale(id: entry.id, scaleText: $0) }
))
                .textFieldStyle(.roundedBorder)
                .frame(width: 56)
                .help("Multiplies the effect it was trained with. Blank means 1.")
                Text("Steps").font(.caption2).foregroundStyle(palette.textSecondary)
                TextField("—", text: Binding(
                    get: { entry.recommendedSteps.map(String.init) ?? "" },
                    set: { library.setLoRARecommendedSteps(id: entry.id, text: $0) }
))
                .textFieldStyle(.roundedBorder)
                .frame(width: 40)
                .help("The step count a Turbo (distilled) LoRA was trained for. Switching it on sets the generation steps to this. Blank for a regular LoRA.")
            }
            Menu {
                Button("Rename") {
                    renameText = entry.name
                    renamingLoRAID = entry.id
                }
                if protectedFolderName(for: entry.path) != nil {
                    Button("Move to LoRA Folder") { moveRegisteredLoRA(entry) }
                        .disabled(movingLoRA)
                }
                Button("Delete", role: .destructive) { library.removeLoRA(id: entry.id) }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .frame(width: 24)
        }
    }

    /// What h3_lora_inspect read from the file's header: layout, how much
    /// of the DiT it touches, rank - or why it can't be used.
    private func loraInfoText(_ entry: LoRAEntry) -> some View {
        let text: String
        var isError = false
        switch library.loraInfo(for: entry) {
        case nil:
            text = String(localized: "Reading the file’s information…")
        case .success(let info)?:
            var parts = [info.format,
                         String(localized: "\(info.blocks)/50 blocks") + (info.refinerBlocks > 0 ? "+refiner" : ""),
                         info.rankMin == info.rankMax ? "rank \(info.rankMax)" : "rank \(info.rankMin)–\(info.rankMax)"]
            // A pi-H3 adapter's other tensors are its own AdaLN, final
            // layer, replaced blocks and pixel head, which the engine uses.
            switch info.piH3 {
            // (Which of 2 and 4 steps it is for is the row's Step field.)
            case .pixels: parts.append(String(localized: "pi-H3 (frames from its pixel head)"))
            case .latent: parts.append(String(localized: "pi-H3 (decoded by the video VAE)"))
            case .none:
                if info.unsupported > 0 { parts.append(String(localized: "\(info.unsupported) unsupported ignored")) }
            }
            text = parts.joined(separator: summarySeparator)
        case .failure(let error)?:
            text = FileManager.default.fileExists(atPath: entry.path)
                ? String(localized: "Can't be loaded for MiniMax-H3: \(Self.loraFailureReason(error.localizedDescription, path: entry.path))")
                : String(localized: "File not found")
            isError = true
        }
        // A reason is shown whole (and in the tooltip): cut at two lines it
        // lost the part that says what to do.
        return Text(text)
            .font(.caption2)
            .foregroundStyle(isError ? palette.errorColor : palette.textSecondary)
            .lineLimit(isError ? 6 : 2)
            .fixedSize(horizontal: false, vertical: true)
            .help(isError ? text : "")
    }

    /// The engine's reason for not reading a LoRA file, with the file's whole
    /// path - which the engine names it by, and which the row shows just
    /// above - replaced by its name, so that the reason itself is what is read.
    static func loraFailureReason(_ reason: String, path: String) -> String {
        let name = (path as NSString).lastPathComponent
        guard !path.isEmpty, !name.isEmpty else { return reason }
        return reason.replacingOccurrences(of: path, with: name)
    }

    /// The step rule and audio shift this LoRA runs with, set by hand for
    /// files that don't declare them (see ModelLibrary.sampling(for:)).
    /// Auto shows what the file's metadata says.
    private func loraSamplingControls(_ entry: LoRAEntry) -> some View {
        let info = try? library.loraInfo(for: entry)?.get()
        let declared = info.map { $0.recommendsRenoise ? "re-noise" : "Euler" } ?? "…"
        let declaredShift = info?.recommendedAudioShift.map { $0.formatted() } ?? "3"
        return HStack(spacing: 6) {
            Text("Step rule").font(.caption2).foregroundStyle(palette.textSecondary)
                .fixedSize()
            Picker("", selection: Binding(
                get: { entry.sampler },
                set: { library.setLoRASampler(id: entry.id, $0) }
)) {
                Text("Auto (\(declared))").tag(LoRASampler.auto)
                Text("Euler").tag(LoRASampler.euler)
                Text("re-noise (LCM-style)").tag(LoRASampler.renoise)
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .controlSize(.small)
            .fixedSize()
            .help("Most LoRAs distilled for few steps recommend re-noise (the same rule as ComfyUI’s lcm sampler). Auto uses the rule the file’s metadata declares (Euler if none). With re-noise, denoising reuse runs at 1.")
            Text("Audio shift").font(.caption2).foregroundStyle(palette.textSecondary)
                .fixedSize()
            TextField(declaredShift, text: Binding(
                get: { entry.audioShiftText },
                set: { library.setLoRAAudioShift(id: entry.id, text: $0) }
))
            .textFieldStyle(.roundedBorder)
            .controlSize(.small)
            .frame(width: 44)
            .help("Sets how the audio noise is reduced. Empty uses the value in the file’s metadata (or the default 3).")
        }
    }

    private func addLoRA() {
        try? FileManager.default.createDirectory(atPath: defaultLoRADirectory, withIntermediateDirectories: true)
        guard let path = chooseFile(allowedContentTypes: safetensorsTypes, startingIn: defaultLoRADirectory) else { return }
        loraMoveError = nil
        if let folder = protectedFolderName(for: path) {
            pendingProtectedLoRA = PendingLoRA(path: path, folderName: folder)
        } else {
            library.addLoRA(path: path)
        }
    }

    private func addLoRA(_ path: String, moving: Bool, copying: Bool) {
        guard moving else { library.addLoRA(path: path); return }
        relocate(path, copying: copying) { library.addLoRA(path: $0) }
    }

    /// “Move to LoRA Folder” for an entry already registered from a guarded
    /// folder: the entry keeps its old path so older records still match.
    private func moveRegisteredLoRA(_ entry: LoRAEntry) {
        relocate(entry.path, copying: false) { library.relocateLoRA(id: entry.id, to: $0) }
    }

    private func relocate(_ path: String, copying: Bool, then done: @escaping (String) -> Void) {
        movingLoRA = true
        loraMoveError = nil
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try ModelLibrary.moveLoRAFileToFolder(path, copy: copying) }
            }.value
            movingLoRA = false
            switch result {
            case .success(let newPath): done(newPath)
            case .failure(let error):
                loraMoveError = String(localized: "Couldn’t move it to the LoRA folder: \(error.localizedDescription)")
            }
        }
    }

    private func openLoRAFolder() {
        try? FileManager.default.createDirectory(atPath: defaultLoRADirectory, withIntermediateDirectories: true)
        NSWorkspace.shared.open(URL(fileURLWithPath: defaultLoRADirectory, isDirectory: true))
    }

    // MARK: RefMods (saved reference latents, H3RefModInfo)

    private var refmodsSection: some View {
        VStack(spacing: 0) {
            if library.refmods.isEmpty {
                emptyState(String(localized: "No RefMods yet. Make one with \"Save as RefMod…\" on a reference image, video or audio row, or bring in a file with \"Add…\"."))
            } else {
                List {
                    ForEach(library.refmods) { entry in
                        refmodRow(entry)
                    }
                    .onMove { library.moveRefMods(fromOffsets: $0, toOffset: $1) }
                }
                .listStyle(.inset)
            }
            HStack {
                if let refmodMessage {
                    Text(refmodMessage)
                        .font(.caption)
                        .foregroundStyle(palette.errorColor)
                        .lineLimit(2)
                } else {
                    Text("Available from \"Add RefMod…\" in the references. Files are compatible with the ComfyUI-MiniMaxH3Mod format.")
                        .font(.caption)
                        .foregroundStyle(palette.textSecondary)
                }
                Spacer()
                Button("Open Folder") { openRefModFolder() }
                    .help("Opens the RefMod folder (\(defaultRefModDirectory)) in the Finder. Files put there are listed the next time this opens.")
                Button("Add…") { addRefMod() }
                    .help("Copies a RefMod file (.safetensors) into the RefMod folder and registers it.")
            }
            .padding(H3Spacing.md)
        }
    }

    private func refmodRow(_ entry: RefModEntry) -> some View {
        HStack(alignment: .top, spacing: H3Spacing.sm) {
            Image(systemName: refmodIcon(entry))
                .foregroundStyle(palette.textSecondary)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 2) {
                if renamingRefModID == entry.id {
                    TextField("Name", text: $refmodRenameText, onCommit: {
                        library.renameRefMod(id: entry.id, name: refmodRenameText)
                        renamingRefModID = nil
                    })
                    .textFieldStyle(.roundedBorder)
                } else {
                    Text(entry.name).font(.body)
                }
                Text(entry.path)
                    .font(.caption)
                    .foregroundStyle(palette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                refmodInfoText(entry)
            }
            Spacer()
            Menu {
                Button("Rename") {
                    refmodRenameText = entry.name
                    renamingRefModID = entry.id
                }
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: entry.path)])
                }
                Divider()
                if entry.isInRefModFolder {
                    Button("Move the file to the Trash and remove", role: .destructive) { trashRefMod(entry) }
                } else {
                    Button("Remove from the list", role: .destructive) { library.removeRefMod(id: entry.id) }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .frame(width: 24)
        }
        .padding(.vertical, 4)
    }

    private func refmodIcon(_ entry: RefModEntry) -> String {
        guard case .success(let info)? = library.refmodInfo(for: entry) else { return "cube" }
        if info.isBundle { return "cube.box" }
        switch info.members.first?.kind {
        case .video?: return "video"
        case .audio?: return "waveform"
        default: return "photo"
        }
    }

    /// What the file holds: kind, latent size, DiT tokens and mode per
    /// member (a bundle lists each).
    @ViewBuilder
    private func refmodInfoText(_ entry: RefModEntry) -> some View {
        switch library.refmodInfo(for: entry) {
        case nil:
            Text("Reading the file…").font(.caption2).foregroundStyle(palette.textSecondary)
        case .failure(let error)?:
            Text(error.localizedDescription).font(.caption2).foregroundStyle(palette.errorColor)
                .fixedSize(horizontal: false, vertical: true)
        case .success(let info)?:
            VStack(alignment: .leading, spacing: 1) {
                if info.isBundle {
                    Text("Bundle (\(info.members.count) members, format v\(info.formatVersion))")
                        .font(.caption2).foregroundStyle(palette.textSecondary)
                }
                ForEach(info.members) { member in
                    Text(refmodMemberSummary(member, inBundle: info.isBundle))
                        .font(.caption2).foregroundStyle(palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func addRefMod() {
        try? FileManager.default.createDirectory(atPath: defaultRefModDirectory, withIntermediateDirectories: true)
        guard let path = chooseFile(allowedContentTypes: safetensorsTypes) else { return }
        refmodMessage = nil
        do {
            let info = try H3RefModInfo.inspect(path: path)
            let target = (path as NSString).deletingLastPathComponent == defaultRefModDirectory
                ? path : try ModelLibrary.moveRefModFileToFolder(path, copy: true)
            library.addRefMod(path: target, name: info.name.isEmpty ? nil : info.name)
        } catch {
            refmodMessage = String(localized: "Could not add the RefMod: \(error.localizedDescription)")
        }
    }

    private func trashRefMod(_ entry: RefModEntry) {
        refmodMessage = nil
        do {
            try FileManager.default.trashItem(at: URL(fileURLWithPath: entry.path), resultingItemURL: nil)
            library.removeRefMod(id: entry.id)
        } catch {
            refmodMessage = String(localized: "Could not remove the RefMod: \(error.localizedDescription)")
        }
    }

    private func openRefModFolder() {
        try? FileManager.default.createDirectory(atPath: defaultRefModDirectory, withIntermediateDirectories: true)
        NSWorkspace.shared.open(URL(fileURLWithPath: defaultRefModDirectory, isDirectory: true))
    }

    // MARK: Upscalers (the models the Enlargement sheet's AI methods need)

    private var upscalersSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            List {
                ForEach(UpscalerRegistry.models.map(UpscalerModelRef.init)) { item in
                    HStack(alignment: .top, spacing: H3Spacing.md) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.model.title).font(.system(size: 13, weight: .medium))
                            Text(item.model.statusText).font(.caption).foregroundStyle(palette.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(verbatim: item.model.directory).font(.caption2).foregroundStyle(palette.textSecondary)
                                .textSelection(.enabled)
                        }
                        Spacer()
                        Button(item.model.isReady ? "Manage…" : "Set up…") { upscalerSetup = item }
                    }
                    .padding(.vertical, 4)
                    .id("\(item.id)-\(upscalerVersion)")
                }
                HStack(alignment: .top, spacing: H3Spacing.md) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Real-ESRGAN General / Anime").font(.system(size: 13, weight: .medium))
                        Text("Included in the app (BSD-3-Clause). Nothing to set up.")
                            .font(.caption).foregroundStyle(palette.textSecondary)
                    }
                    Spacer()
                }
                .padding(.vertical, 4)
            }
            .listStyle(.inset)
            Text("The models the AI methods of “Enlarge video” use. SwiftVR’s and SeedVR2’s weights are not bundled: here they are downloaded pinned to the revision whose publisher declared the Apache License 2.0 (checked by SHA-256; SwiftVR is also converted for this Mac). Open-H3 regeneration takes the refiner part out of NVIDIA’s merged LoRA (MiniMax H3 Community License) on this Mac.")
                .font(.caption).foregroundStyle(palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(H3Spacing.md)
        }
        .sheet(item: $upscalerSetup, onDismiss: { upscalerVersion += 1 }) { item in
            item.model.setupView(busy: isGenerating) { upscalerSetup = nil }
        }
    }

    // MARK: Image models

    /// The still-image models: apart from the H3 (video) models, with their
    /// own selection. One the app downloaded is managed in its setup sheet;
    /// any other is a folder the user points at.
    private var imageModelsSection: some View {
        VStack(spacing: 0) {
            if library.imageModels.isEmpty {
                emptyState(String(localized: "No image models are registered."))
            } else {
                List {
                    ForEach(library.imageModels) { model in
                        HStack(spacing: H3Spacing.md) {
                            Image(systemName: model.id == library.activeImageModelID ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(model.id == library.activeImageModelID ? palette.accent : palette.textSecondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(model.name).font(.callout)
                                Text(model.path).font(.caption).foregroundStyle(palette.textSecondary)
                                    .lineLimit(1).truncationMode(.middle)
                                if !FileManager.default.fileExists(atPath: model.path) {
                                    Text("Folder not found").font(.caption).foregroundStyle(palette.errorColor)
                                }
                            }
                            Spacer()
                            if model.id != library.activeImageModelID {
                                Button("Use") { library.selectImageModel(id: model.id) }
                            }
                            if let installed = H3ImageModel.installed(at: model.path) {
                                Button("Manage…") { imageModelSetup = installed }
                            } else {
                                Button("Remove from the list") { library.removeImageModel(id: model.id) }
                                    .help("Only removes it from the list; the folder is not deleted")
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
                .listStyle(.inset)
            }
            if let imageModelMessage {
                Text(imageModelMessage).font(.caption).foregroundStyle(palette.errorColor)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, H3Spacing.md).padding(.top, H3Spacing.sm)
            }
            HStack {
                Text("Models that make still images (MiniMax H3 Image, P-H3-Image), chosen apart from the video model.")
                    .font(.caption)
                    .foregroundStyle(palette.textSecondary)
                Spacer()
                Button("Add Folder…") { addImageModelFolder() }
                Menu(String(localized: "Download and Add…")) {
                    ForEach(H3ImageModel.all) { model in
                        Button(model.complete ? String(localized: "Manage \(model.displayName)…")
                                              : String(localized: "Download \(model.displayName)…")) {
                            imageModelSetup = model
                        }
                    }
                }
                .fixedSize()
            }
            .padding(H3Spacing.md)
        }
        .sheet(item: $imageModelSetup) { model in
            H3ImageModelSetupView(library: library, model: model) { imageModelSetup = nil }
        }
    }

    private func addImageModelFolder() {
        guard let path = chooseDirectory() else { return }
        if let existing = library.imageModels.first(where: { $0.path == path }) {
            library.selectImageModel(id: existing.id)
            imageModelMessage = nil
            return
        }
        do {
            _ = try H3ImageEngine(modelDirectory: path, textEncoderDirectory: SharedTextEncoder.directory(
                forImageModel: path, videoModelPaths: library.models.map(\.path)))
            library.addImageModel(path: path)
            imageModelMessage = nil
        } catch {
            imageModelMessage = String(localized: "Cannot be used as an image model (details: \(error.localizedDescription))")
        }
    }

    private func emptyState(_ text: String) -> some View {
        VStack {
            Spacer()
            Text(text).font(.callout).foregroundStyle(palette.textSecondary)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}
