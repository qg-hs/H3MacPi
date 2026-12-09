import SwiftUI

/// First-run (and "Model Management" > "Add by Downloading…") setup flow. The user
/// picks what to download first:
/// - GGUF: quantized DiT and text encoder plus only the official model's
///   shared parts (tokenizer, configs, VAEs), downloaded together and then
///   imported as a model folder (ModelImporter) - a fraction of the size.
/// - The official model: MiniMax-H3's real file list from Hugging Face,
///   FL2VA (and optionally Ref2VA), downloaded with ModelDownloader.
/// Sizes are fetched as soon as a choice is shown, so the one button reads
/// what it will do and how much. An official download hands its folder back
/// via `onCompleted` (the caller decides whether that updates an entry or
/// adds one), saying whether the user chose that folder here - picked an
/// existing one, or downloaded somewhere other than the folder suggested -
/// or only accepted the suggestion; a GGUF import hands back the imported
/// folder via `onImported`.
struct ModelDownloadWizardView: View {
    enum Source: Hashable { case gguf, official }

    let onCompleted: (_ path: String, _ chosenByUser: Bool) -> Void
    private let suggestedDestination: String
    let onCancelled: () -> Void
    /// Needed for the GGUF route (the import registers nothing itself; the
    /// caller does, through onImported).
    var library: ModelLibrary? = nil
    var onImported: ((_ path: String, _ use: Bool) -> Void)? = nil
    /// The light text encoder chosen for a model imported without the 32B,
    /// when Done is pressed (the window selects it); nil where no window
    /// takes it.
    var onTextEncoderChosen: ((TextEncoderChoice) -> Void)? = nil

    @StateObject private var downloader = ModelDownloader()
    @StateObject private var importer = ModelImporter()
    @Environment(\.colorScheme) private var colorScheme
    // Where the official model goes: a place and a folder name.
    @State private var officialParent: String
    @State private var officialName: String
    // Where the GGUF model is made (its downloads go inside it).
    @State private var ggufParent = importedModelsDirectory
    @State private var ggufName = (ModelImporter.suggestedFolder(name: "MiniMax-H3 GGUF") as NSString).lastPathComponent
    @State private var includeRef2VA = false
    /// Don't Include a Text Encoder: neither Qwen3-VL-32B nor its vision
    /// tower is downloaded; the model is used with a light text encoder
    /// (text to video) only.
    @State private var withoutTextEncoder = false
    /// The light text encoder set up alongside a model without the 32B.
    @State private var lightEncoder = TextEncoderChoice.qwen3vl4b
    @State private var lightLicenseAgreed = TextEncoderSetup.licenseAcceptedAt != nil
    @ObservedObject private var encoderSetup = TextEncoderSetup.shared
    @State private var source: Source
    @State private var showingImport = false

    // GGUF route
    @State private var choices: [ImportDownloadKind: [ImportDownloadChoice]] = [:]
    @State private var picked: [ImportDownloadKind: String] = [:]
    /// Each part's repository (Hugging Face), its listing's error, and the
    /// headers read so far while it is listed.
    @State private var repos: [ImportDownloadKind: String] =
        Dictionary(uniqueKeysWithValues: ImportDownloadKind.allCases.map { ($0, $0.savedRepo) })
    @State private var listErrors: [ImportDownloadKind: String] = [:]
    @State private var listing: [ImportDownloadKind: (done: Int, total: Int)] = [:]
    @State private var trashDownloads = true
    @State private var importError: String?
    @State private var importedPath: String?

    init(suggestedDestination: String, onCompleted: @escaping (_ path: String, _ chosenByUser: Bool) -> Void,
         onCancelled: @escaping () -> Void,
         library: ModelLibrary? = nil, onImported: ((_ path: String, _ use: Bool) -> Void)? = nil,
         onTextEncoderChosen: ((TextEncoderChoice) -> Void)? = nil,
         startingLight: TextEncoderChoice? = nil) {
        self.onCompleted = onCompleted
        self.suggestedDestination = suggestedDestination
        self.onCancelled = onCancelled
        self.library = library
        self.onImported = onImported
        self.onTextEncoderChosen = onTextEncoderChosen
        if let startingLight {
            _withoutTextEncoder = State(initialValue: true)
            _lightEncoder = State(initialValue: startingLight)
        }
        _officialParent = State(initialValue: (suggestedDestination as NSString).deletingLastPathComponent)
        _officialName = State(initialValue: (suggestedDestination as NSString).lastPathComponent)
        _source = State(initialValue: library != nil ? .gguf : .official)
    }

    private var palette: H3Palette { H3Palette(colorScheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: H3Spacing.md) {
            HStack(alignment: .firstTextBaseline) {
                Text("Set Up the MiniMax-H3 Model")
                    .font(.system(size: 18, weight: .semibold))
                Spacer()
                Link("Not sure which to choose? (Choosing a model)", destination: AppLinks.site("choose-model.html"))
                    .font(.caption)
            }

            existingFolderRow

            Divider()

            if library != nil {
                Picker("What to download", selection: $source) {
                    Text("GGUF (quantized) and needed parts").tag(Source.gguf)
                    Text("Official model (BF16)").tag(Source.official)
                }
                .pickerStyle(.segmented)
                .disabled(isBusy)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: H3Spacing.md) {
                    switch source {
                    case .gguf: ggufSection
                    case .official: officialSection
                    }
                    statusSection
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            footer
        }
        .padding(H3Spacing.xl)
        .frame(width: 720, height: 660)
        .background(palette.canvas)
        .onDisappear { downloader.cancel(); importer.cancel() }
        .task(id: source) { await prepare() }
        .onChange(of: includeRef2VA) { _, _ in
            if source == .official { downloader.listFiles(includeRef2VA: includeRef2VA) }
        }
        .onChange(of: downloader.state) { _, state in
            if state == .completed && source == .gguf { importDownloaded() }
        }
        .sheet(isPresented: $showingImport) {
            if let library {
                ModelImportView(library: library, onImported: { path, use in
                    showingImport = false
                    onImported?(path, use)
                }, onCancelled: { showingImport = false })
            }
        }
    }

    private var isBusy: Bool {
        downloader.state == .downloading || downloader.state == .listing || importer.isRunning
    }

    /// Lets a user who already has the model on disk (copied from another
    /// Mac, downloaded outside this app, or GGUF files at hand) register it
    /// without downloading again.
    private var existingFolderRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("If you already have a folder containing FL2VA (and Ref2VA, if any), you can register it without downloading.")
                    .font(.caption)
                    .foregroundStyle(palette.textSecondary)
                Spacer()
                Button("Add Folder…") { addExistingFolder() }
                    .disabled(isBusy)
            }
            if library != nil {
                HStack {
                    Text("If you already have GGUF files, import them with the import wizard.")
                        .font(.caption)
                        .foregroundStyle(palette.textSecondary)
                    Spacer()
                    Button("Import GGUF…") { showingImport = true }
                        .disabled(isBusy)
                }
            }
        }
    }

    private func addExistingFolder() {
        guard let path = chooseDirectory() else { return }
        onCompleted(path, true)
    }

    // MARK: Official model

    private var officialSection: some View {
        VStack(alignment: .leading, spacing: H3Spacing.md) {
            Text("Downloads the official model as is from Hugging Face (MiniMaxAI/MiniMax-H3). FL2VA alone is about 130 GB, about 260 GB with Ref2VA, so use a connection and disk with time and space to spare.")
                .font(.caption)
                .foregroundStyle(palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            DownloadDestinationFields(parent: $officialParent, name: $officialName, disabled: isBusy)
            Toggle("Also include Ref2VA (reference images and videos; roughly doubles the size)", isOn: $includeRef2VA)
                .disabled(isBusy)
            ModelLicenseNotice()
            if case .failure(let error) = officialDestination {
                Text(error.message).font(.caption).foregroundStyle(palette.errorColor)
            } else if let space = officialSpace {
                Text(space.text).font(.caption)
                    .foregroundStyle(space.fits ? palette.textSecondary : palette.errorColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var officialDestination: Result<String, DestinationError> {
        DownloadDestinationFields.path(parent: officialParent, name: officialName)
    }

    /// The official download's space, checked as soon as the size is known
    /// (a resumed download counts only what is left).
    private var officialSpace: (text: String, fits: Bool)? {
        guard downloader.state == .ready || isFailed, case .success(let path) = officialDestination else { return nil }
        return downloadSpaceCheck(needed: downloader.remainingBytes(at: path), destination: path)
    }

    private var ggufDestination: Result<String, DestinationError> {
        DownloadDestinationFields.path(parent: ggufParent, name: ggufName)
    }

    /// A GGUF model folder must be new, or hold only an earlier try's
    /// downloads.
    private var ggufFolderTaken: Bool {
        guard case .success(let path) = ggufDestination,
              let names = try? FileManager.default.contentsOfDirectory(atPath: path) else { return false }
        return names.contains { $0 != importDownloadFolderName && $0 != ".DS_Store" }
    }

    // MARK: GGUF

    /// The part's picked file; unusable files are never picked.
    private func choice(_ kind: ImportDownloadKind) -> ImportDownloadChoice? {
        let list = (choices[kind] ?? []).filter { $0.unsupported == nil }
        return list.first { $0.id == picked[kind] } ?? list.first { $0.verified } ?? list.first
    }

    /// Every part the download needs has a usable file.
    private var ggufReady: Bool {
        var kinds: [ImportDownloadKind] = withoutTextEncoder ? [.dit, .shared] : [.dit, .textEncoder, .shared]
        if needsVision { kinds.append(.vision) }
        if includeRef2VA { kinds.append(.ref2va) }
        return kinds.allSatisfy { choice($0) != nil } && listing.isEmpty
    }

    /// The text encoder lacks the vision tower: the mmproj file is added.
    private var needsVision: Bool { !withoutTextEncoder && choice(.textEncoder)?.includesVision == false }

    private var ggufDownloads: [(ImportDownloadKind, ImportDownloadChoice)] {
        var kinds: [ImportDownloadKind] = withoutTextEncoder ? [.dit, .shared] : [.dit, .textEncoder, .shared]
        if needsVision { kinds.append(.vision) }
        if includeRef2VA { kinds.append(.ref2va) }
        return kinds.compactMap { kind in choice(kind).map { (kind, $0) } }
    }

    private var ggufBytes: Int64 { ggufDownloads.reduce(0) { $0 + $1.1.bytes } }
    private var ggufWrites: Int64 { ggufDownloads.reduce(0) { $0 + $1.1.importWrites } }

    @ViewBuilder private var ggufSection: some View {
        Text("Downloads the quantized DiT and text part (GGUF) plus only the tokenizer, VAEs and configs of the official model, and imports them as a model. Much smaller than the official model.")
            .font(.caption)
            .foregroundStyle(palette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
        Grid(alignment: .leading, horizontalSpacing: H3Spacing.md, verticalSpacing: 6) {
            partRows(.dit, String(localized: "DiT (FL2VA)"))
            GridRow {
                Toggle("Leave out the standard text encoder (Qwen3-VL-32B)", isOn: $withoutTextEncoder)
                    .font(.caption)
                    .disabled(isBusy)
                Text("Used with a light text encoder only, without downloading Qwen3-VL-32B (about 18 GB or more). Images work; reference videos and audio and continuations do not")
                    .font(.caption).foregroundStyle(palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if withoutTextEncoder {
                GridRow {
                    Text("Text encoder").font(.caption)
                    VStack(alignment: .leading, spacing: 2) {
                        Picker("Light text encoder", selection: $lightEncoder) {
                            ForEach(TextEncoderChoice.allCases.filter { $0 != .standard }) { choice in
                                Text(lightEncoderLabel(choice)).tag(choice)
                            }
                        }
                        .labelsHidden()
                        .font(.caption)
                        .disabled(isBusy || encoderSetup.isBusy)
                        Text(lightEncoder.summary)
                            .font(.caption).foregroundStyle(palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                GridRow {
                    Text("Vision part").font(.caption)
                    Text("Read by the light text encoder").font(.caption).foregroundStyle(palette.textSecondary)
                }
            } else {
            partRows(.textEncoder, String(localized: "Text encoder"))
            if needsVision {
                partRows(.vision, String(localized: "Vision part (mmproj)"))
            } else {
                GridRow {
                    Text("Vision part").font(.caption)
                    Text(choice(.textEncoder) == nil ? "" : String(localized: "Included in the text-part file"))
                        .font(.caption).foregroundStyle(palette.textSecondary)
                }
            }
            }
            partRows(.shared, String(localized: "VAEs (with the shared parts)"))
            GridRow {
                Toggle("Include Ref2VA", isOn: $includeRef2VA)
                    .font(.caption)
                    .disabled(isBusy)
                Text("Needed for generating with reference images, video or audio")
                    .font(.caption).foregroundStyle(palette.textSecondary)
            }
            if includeRef2VA {
                partRows(.ref2va, String(localized: "DiT (Ref2VA)"))
            }
        }
        Text(ggufNote).font(.caption2).foregroundStyle(palette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
        ModelLicenseNotice(includesQwen: true)
        if withoutTextEncoder {
            TextEncoderLicenseNotice(choice: lightEncoder)
            Toggle(isOn: $lightLicenseAgreed) {
                Text("I have read the notice above and will use these under the conditions of their licenses").font(.caption)
            }
            .disabled(isBusy || encoderSetup.isBusy)
            lightEncoderProgress
        }
        Text("Destination (the imported model's folder; the downloaded files go inside it too)")
            .font(.caption).foregroundStyle(palette.textSecondary)
        DownloadDestinationFields(parent: $ggufParent, name: $ggufName, disabled: isBusy)
        if case .failure(let error) = ggufDestination {
            Text(error.message).font(.caption).foregroundStyle(palette.errorColor)
        } else if ggufFolderTaken {
            Text("A folder with that name already exists. Change the folder name.")
                .font(.caption).foregroundStyle(palette.errorColor)
        }
        Toggle("Move the downloaded files to the Trash after importing (the imported model has its own copies)",
               isOn: $trashDownloads)
            .font(.caption)
            .disabled(isBusy)
        Text(spaceLine).font(.caption)
            .foregroundStyle(hasRoom ? palette.textSecondary : palette.errorColor)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// A part's two lines: where it comes from (a Hugging Face repository,
    /// with the button that lists it), and which of its files to use.
    @ViewBuilder private func partRows(_ kind: ImportDownloadKind, _ title: String) -> some View {
        GridRow {
            Text(title).font(.caption)
            RepoSourceField(kind: kind,
                            repo: Binding(get: { repos[kind] ?? kind.defaultRepo }, set: { repos[kind] = $0 }),
                            busy: isBusy || listing[kind] != nil) {
                Task { await load(kind) }
            }
        }
        GridRow {
            Color.clear.frame(width: 1, height: 1)
            if let progress = listing[kind] {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(progress.total > 0
                         ? String(localized: "Reading file headers (\(progress.done)/\(progress.total))…")
                         : String(localized: "Checking the file list…"))
                        .font(.caption).foregroundStyle(palette.textSecondary)
                }
            } else if let error = listErrors[kind] {
                Text(error).font(.caption).foregroundStyle(palette.errorColor)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    picker(kind)
                    // The picker cuts long lines short; the picked file in full.
                    if let picked = choice(kind) {
                        Text(verbatim: kind == .shared ? "\(picked.label)\(itemSeparator)\(size(picked.bytes))" : picked.label)
                            .font(.caption2).foregroundStyle(palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                }
            }
        }
    }

    private func picker(_ kind: ImportDownloadKind) -> some View {
        Picker("", selection: Binding(get: { choice(kind)?.id ?? "" }, set: { id in
            // An unusable file stays listed but can't be picked.
            if choices[kind]?.first(where: { $0.id == id })?.unsupported == nil { picked[kind] = id }
        })) {
            ForEach(choices[kind] ?? []) { item in
                Text(verbatim: kind == .shared ? "\(item.label)\(itemSeparator)\(size(item.bytes))" : item.label)
                    .tag(item.id)
            }
        }
        .labelsHidden()
        .frame(maxWidth: 480, alignment: .leading)
        .disabled(isBusy)
    }

    /// Lists a part's files in its repository (reading each header) and
    /// remembers the repository once that worked.
    private func load(_ kind: ImportDownloadKind) async {
        let repo = (repos[kind] ?? kind.defaultRepo).trimmingCharacters(in: .whitespaces)
        listing[kind] = (0, 0)
        listErrors[kind] = nil
        defer { listing[kind] = nil }
        do {
            let list = try await ImportDownloadChoice.list(kind, repo: repo) { done, total in
                Task { @MainActor in if listing[kind] != nil { listing[kind] = (done, total) } }
            }
            choices[kind] = list
            picked[kind] = nil
            kind.savedRepo = repo
            if list.isEmpty {
                listErrors[kind] = String(localized: "No files for this part were found in “\(repo)”.")
            } else if list.allSatisfy({ $0.unsupported != nil }) {
                listErrors[kind] = String(localized: "None of the files for this part in “\(repo)” can be used by this app.")
            }
        } catch {
            choices[kind] = []
            listErrors[kind] = ModelDownloadError.listingFailed(error.localizedDescription).errorDescription
        }
    }

    private var ggufNote: String {
        String(localized: "Files not marked “tested” load, but their quality has not been checked yet. Smaller types save space and lower the quality. Qwen's own text part is cut to the 50 layers used when imported.")
    }

    /// The download as placed in the model folder.
    private var ggufEntries: [HFFileEntry] {
        ggufDownloads.flatMap { kind, choice in
            choice.entries.map {
                $0.placed(under: kind == .shared ? importDownloadFolderName + "/base" : importDownloadFolderName)
            }
        }
    }

    private var ggufSpace: (text: String, fits: Bool)? {
        guard case .success(let path) = ggufDestination else { return nil }
        let remaining = ggufBytes - ModelDownloader.presentBytes(ggufEntries, at: path)
        return downloadSpaceCheck(needed: remaining + ggufWrites, destination: path)
    }

    private var hasRoom: Bool { ggufSpace?.fits ?? false }

    private var spaceLine: String {
        var text = String(localized: "Download: about \(size(ggufBytes))")
        if withoutTextEncoder && lightBytes > 0 {
            text += String(localized: " · Light text encoder: about \(size(lightBytes)) (kept in the app's folder)")
        }
        if ggufWrites > 0 {
            text += String(localized: " · written by the import: about \(size(ggufWrites))")
        }
        if let space = ggufSpace { text += "\n" + space.text }
        return text
    }

    private func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    // MARK: Light text encoder

    /// The button's total: the model and, without the 32B, the light text encoder.
    private var ggufTotalBytes: Int64 { ggufBytes + (withoutTextEncoder ? lightBytes : 0) }

    /// What is still to download for the chosen light text encoder.
    private var lightBytes: Int64 { lightEncoder.isReady ? 0 : lightEncoder.missingBytes }

    private func lightEncoderLabel(_ choice: TextEncoderChoice) -> String {
        choice.isReady ? String(localized: "\(choice.label) (set up)")
                       : "\(choice.label) (\(size(choice.missingBytes)))"
    }

    /// Sets the chosen light text encoder up beside the model's download:
    /// the app's one setup, which goes on when the wizard closes.
    private func startLightEncoder() {
        guard withoutTextEncoder, lightLicenseAgreed, !lightEncoder.isReady,
              !encoderSetup.isBusy else { return }
        encoderSetup.start(lightEncoder)
    }

    @ViewBuilder private var lightEncoderProgress: some View {
        if encoderSetup.choice == lightEncoder {
            switch encoderSetup.phase {
            case .listing, .downloading, .verifying:
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Setting up the light text encoder (it goes on when this window closes)…")
                        .font(.caption).foregroundStyle(palette.textSecondary)
                }
            case .failed(let message):
                Text(message).font(.caption).foregroundStyle(palette.errorColor)
                    .fixedSize(horizontal: false, vertical: true)
            case .done:
                Text("The light text encoder is ready.").font(.caption).foregroundStyle(palette.textSecondary)
            case .idle:
                EmptyView()
            }
        } else if lightEncoder.isReady {
            Text("This text encoder is already set up.").font(.caption).foregroundStyle(palette.textSecondary)
        }
    }

    // MARK: Flow

    private func prepare() async {
        switch source {
        case .official:
            if downloader.state == .idle || downloader.state == .ready || downloader.state == .completed {
                downloader.listFiles(includeRef2VA: includeRef2VA)
            }
        case .gguf:
            if downloader.state != .downloading { downloader.reset() }
            // One after another: parts from the same repository reuse the
            // headers read for the first.
            for kind in ImportDownloadKind.allCases where choices[kind] == nil && listing[kind] == nil {
                await load(kind)
            }
        }
    }

    private func startGGUFDownload() {
        guard case .success(let path) = ggufDestination, !ggufFolderTaken else { return }
        importError = nil
        startLightEncoder()
        downloader.use(ggufEntries)
        downloader.startDownload(destination: path)
    }

    /// The downloads are in place: mark the shared parts complete and import.
    private func importDownloaded() {
        guard case .success(let root) = ggufDestination else { return }
        let downloads = root + "/" + importDownloadFolderName
        let base = H3ModelEntry(name: String(localized: "Downloaded shared parts"), path: downloads + "/base")
        guard isUsableImportBase(base) else {
            importError = String(localized: "The downloaded shared parts are incomplete.")
            return
        }
        func file(_ kind: ImportDownloadKind) -> String? {
            choice(kind)?.entries.first.map { downloads + "/" + $0.local }
        }
        var paths = [file(.dit), withoutTextEncoder ? nil : file(.textEncoder)].compactMap { $0 }
        if needsVision, let vision = file(.vision) { paths.append(vision) }
        var ref2va: Set<String> = []
        if includeRef2VA, let ref = file(.ref2va) {
            paths.append(ref)
            ref2va.insert(ref)
        }
        let plan = ImportPlan(files: paths.map(ImportPick.init(path:)), ref2vaPaths: ref2va, base: base,
                              availableBytes: ModelDownloader.freeDiskSpace(near: root),
                              withoutTextEncoder: withoutTextEncoder)
        guard let dit = plan.dit, plan.canImport else {
            importError = (plan.problems + plan.items.filter { $0.status == .missing }.map(\.title))
                .joined(separator: "\n")
            NSLog("H3MacPi: downloaded GGUFs not imported: %@", importError ?? "")
            return
        }
        let trash = trashDownloads
        importer.start(.init(name: ggufName, dit: dit, ref2vaDit: plan.ref2vaDit,
                             textEncoder: plan.textEncoder, vision: plan.vision, base: base,
                             withoutTextEncoder: plan.withoutTextEncoder,
                             outputPath: root)) { path in
            if trash {
                try? FileManager.default.trashItem(at: URL(fileURLWithPath: downloads), resultingItemURL: nil)
            }
            importedPath = path
        }
    }

    @ViewBuilder
    private var statusSection: some View {
        switch downloader.state {
        case .idle:
            EmptyView()

        case .listing:
            HStack {
                ProgressView().controlSize(.small)
                Text("Checking the file list…").font(.caption).foregroundStyle(palette.textSecondary)
            }

        case .ready:
            if source == .official {
                Text("\(formatGB(downloader.totalBytes)) in total (\(downloader.totalFiles) files).")
                    .font(.caption)
                    .foregroundStyle(palette.textSecondary)
            }

        case .downloading:
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: Double(downloader.downloadedBytes), total: Double(max(downloader.totalBytes, 1)))
                Text([
                    "\(formatGB(downloader.downloadedBytes)) / \(formatGB(downloader.totalBytes))",
                    String(localized: "\(downloader.filesCompleted)/\(downloader.totalFiles) files"),
                    formatSpeed(downloader.bytesPerSecond),
                ].joined(separator: summarySeparator))
                    .font(.caption)
                    .foregroundStyle(palette.textSecondary)
                Text("If interrupted, it resumes where it left off next time.")
                    .font(.caption)
                    .foregroundStyle(palette.textSecondary)
            }

        case .failed(let message):
            Text(message).font(.caption).foregroundStyle(palette.errorColor)
                .fixedSize(horizontal: false, vertical: true)

        case .completed:
            if source == .official {
                Text("Download complete.").font(.caption).foregroundStyle(palette.textSecondary)
            }
        }
        if source == .gguf {
            if importer.isRunning {
                HStack {
                    if let fraction = importer.fraction {
                        ProgressView(value: fraction).frame(maxWidth: 200)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                    Text(importer.step).font(.caption).foregroundStyle(palette.textSecondary)
                }
            } else if importedPath != nil {
                Label("Downloaded and imported", systemImage: "checkmark.circle.fill")
                    .font(.caption).foregroundStyle(.green)
                Text("To use the fast M5 mode, build the int8 cache with “Build Cache…” in Advanced Settings.")
                    .font(.caption).foregroundStyle(palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let message = importError ?? importer.errorMessage {
                Text(message).font(.caption).foregroundStyle(palette.errorColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var footer: some View {
        HStack {
            Button("Later") { onCancelled() }
            Spacer()
            if downloader.state == .downloading {
                Button("Cancel") { downloader.cancel() }
            } else if importer.isRunning {
                Button("Cancel") { importer.cancel() }
            } else {
                switch source {
                case .official: officialButton
                case .gguf: ggufButton
                }
            }
        }
        .controlSize(.large)
    }

    @ViewBuilder private var officialButton: some View {
        switch downloader.state {
        case .completed:
            Button("Done") {
                // Another folder than the one suggested, not the same
                // one spelled differently.
                if case .success(let path) = officialDestination {
                    func folder(_ path: String) -> String {
                        URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
                    }
                    onCompleted(path, folder(path) != folder(suggestedDestination))
                }
            }
            .buttonStyle(.borderedProminent)
        case .failed:
            Button("Resume Download") { startOfficialDownload() }
                .buttonStyle(.borderedProminent)
                .disabled(officialSpace?.fits == false)
        default:
            Button(downloader.state == .ready
                   ? String(localized: "Start Download (\(formatGB(downloader.totalBytes)))")
                   : String(localized: "Start Download")) {
                startOfficialDownload()
            }
            .buttonStyle(.borderedProminent)
            .disabled(downloader.state != .ready || officialSpace?.fits != true)
        }
    }

    @ViewBuilder private var ggufButton: some View {
        if let importedPath {
            Button("Done") {
                if withoutTextEncoder { onTextEncoderChosen?(lightEncoder) }
                onImported?(importedPath, true)
            }
                .buttonStyle(.borderedProminent)
        } else if downloader.state == .completed {
            Button("Retry Import") { importDownloaded() }
                .buttonStyle(.borderedProminent)
        } else {
            Button(isFailed
                   ? String(localized: "Resume Download")
                   : String(localized: "Download and Import (\(size(ggufTotalBytes)))")) {
                startGGUFDownload()
            }
            .buttonStyle(.borderedProminent)
            .disabled(!ggufReady || !hasRoom || ggufFolderTaken ||
 (withoutTextEncoder && !lightLicenseAgreed))
        }
    }

    private func startOfficialDownload() {
        guard case .success(let path) = officialDestination else { return }
        downloader.startDownload(destination: path)
    }

    private var isFailed: Bool {
        if case .failed = downloader.state { return true }
        return false
    }

    /// The same units as the space check ("144.05 GB"), not GiB.
    private func formatGB(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func formatSpeed(_ bytesPerSecond: Double) -> String {
        guard bytesPerSecond > 0 else { return String(localized: "Measuring…") }
        return String(format: "%.1fMB/s", bytesPerSecond / 1_048_576)
    }
}
