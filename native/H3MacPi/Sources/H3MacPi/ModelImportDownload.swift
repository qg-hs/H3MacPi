import Foundation
import SwiftUI

// Downloads for the GGUF import wizard: a missing part straight from
// Hugging Face (the GGUF files), or - when no model is registered - only
// the official model's shared parts (tokenizer, configs, VAEs, about 11 GB)
// instead of the whole ~130 GB model. Tokenizers and VAEs have no GGUF form
// (a tokenizer is a few MB of JSON, not weights), so those come from the
// official repository as they are.

/// Where the wizard puts downloaded GGUF files.
let importDownloadsDirectory = h3MacPiSupportDirectory + "/Downloads"
/// Where the wizard puts the official model's shared parts. Not a model of
/// its own (no DiT, no text encoder weights), so it is not registered; the
/// wizard offers it as the base once the download has finished.
let importBaseDirectory = h3MacPiSupportDirectory + "/ImportBase/MiniMax-H3"
private let importBaseCompleteMarker = ".h3c-download-complete"

/// The shared-parts folder, when its download has finished.
func downloadedImportBase() -> H3ModelEntry? {
    guard FileManager.default.fileExists(atPath: importBaseDirectory + "/" + importBaseCompleteMarker) else {
        return nil
    }
    let entry = H3ModelEntry(id: UUID(uuidString: "6A1C0B5E-0000-4000-8000-00000000BA5E")!,
                             name: String(localized: "Official model's shared parts (downloaded)"),
                             path: importBaseDirectory)
    return isUsableImportBase(entry) ? entry : nil
}

/// Whether a base model's text encoder folder has weights (the shared-parts
/// download has only its configs).
func baseHasTextEncoderWeights(_ model: H3ModelEntry) -> Bool {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: model.path + "/FL2VA/text_encoder")) ?? []
    return names.contains { $0.hasSuffix(".safetensors") || $0.hasSuffix(".gguf") }
}

/// Whether a DiT GGUF is plain Q2_K (most of its weight bytes Q2_K): those
/// make broken videos (melted figures, a grid background, humming audio;
/// 27.7% relative error against Q8_0, vs 15.6% for Q3_K). Mixed files such
/// as unsloth's UD-Q2_K_XL are untested, so they are left alone.
func isPlainQ2KDiT(mainType: String, fileName: String) -> Bool {
    let name = fileName.uppercased()
    return mainType == "Q2_K" && !name.contains("UD-") && !name.contains("_XL")
}

/// What the wizard can download.
enum ImportDownloadKind: String, Identifiable, CaseIterable {
    case dit, ref2va, textEncoder, vision, shared
    var id: String { rawValue }

    /// Where a part comes from unless the user named another repository.
    var defaultRepo: String {
        switch self {
        case .dit, .ref2va, .shared: return "unsloth/MiniMax-H3-GGUF"
        case .textEncoder, .vision: return "Qwen/Qwen3-VL-32B-Instruct-GGUF"
        }
    }

    /// Publishers known to carry this part (offered next to the name field).
    var knownRepos: [String] {
        switch self {
        case .dit, .ref2va:
            return ["unsloth/MiniMax-H3-GGUF", "Abiray/MiniMax-H3-Pruned-GGUF", "Abiray/MiniMax-H3-GGUF",
                    "leejet/MiniMax-H3-GGUF", "molbal/MiniMax-H3-GGUF", "realrebelai/MiniMax-H3_GGUFs",
                    "joeygambino/MiniMax-H3-x-Z-Image-GGUF", "VideoRebirthAI/hyperflow-h3-flash"]
        case .textEncoder:
            return ["Qwen/Qwen3-VL-32B-Instruct-GGUF", "unsloth/MiniMax-H3-GGUF", "leejet/MiniMax-H3-GGUF",
                    "Abiray/MiniMax-H3-GGUF", "realrebelai/MiniMax-H3_GGUFs",
                    "nif0/Qwen3-VL-32B-Instruct-MiniMax-H3-GGUF"]
        case .vision:
            return ["Qwen/Qwen3-VL-32B-Instruct-GGUF", "nif0/Qwen3-VL-32B-Instruct-MiniMax-H3-GGUF"]
        case .shared:
            return ["unsloth/MiniMax-H3-GGUF", "Comfy-Org/MiniMax-H3"]
        }
    }

    /// The repository last used for this part (kept between runs).
    var savedRepo: String {
        get { UserDefaults.standard.string(forKey: "H3MacPi.downloadRepo." + rawValue) ?? defaultRepo }
        nonmutating set { UserDefaults.standard.set(newValue, forKey: "H3MacPi.downloadRepo." + rawValue) }
    }

    var title: String {
        switch self {
        case .dit: return String(localized: "DiT (FL2VA)")
        case .ref2va: return String(localized: "DiT (Ref2VA)")
        case .textEncoder: return String(localized: "Text encoder")
        case .vision: return String(localized: "Vision part")
        case .shared: return String(localized: "Tokenizer, VAEs and configs")
        }
    }

    var destination: String { self == .shared ? importBaseDirectory : importDownloadsDirectory }
}

/// One thing to download: a GGUF file, or the set of shared parts.
struct ImportDownloadChoice: Identifiable, Hashable {
    let id: String
    let title: String
    let entries: [HFFileEntry]
    /// Checked end to end with this app (the others are read by the same
    /// code, but their quality has not been looked at).
    let verified: Bool
    /// A text encoder file that also holds the vision tower.
    var includesVision = false
    /// What the import writes on top of the download (a 64-layer text
    /// encoder is cut to the 50 layers used).
    var importWrites: Int64 = 0
    /// Why it can't be used (shown, not selectable).
    var unsupported: String?
    var bytes: Int64 { entries.reduce(0) { $0 + $1.size } }

    /// The picker's line: title, and whether it is tested or unusable.
    var label: String {
        if let unsupported { return title + String(localized: " (unsupported: \(unsupported))") }
        return title + (verified ? String(localized: " (tested)") : "")
    }

    static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    /// Files the app has generated with end to end.
    private static let verifiedFiles: Set<String> = [
        "unsloth/MiniMax-H3-GGUF/minimax_h3_fl2va_pruned-Q8_0.gguf",
        "Qwen/Qwen3-VL-32B-Instruct-GGUF/Qwen3VL-32B-Instruct-Q8_0.gguf",
        "Qwen/Qwen3-VL-32B-Instruct-GGUF/mmproj-Qwen3VL-32B-Instruct-F16.gguf",
        "unsloth/MiniMax-H3-GGUF/vae/minimax_h3_video_vae_fp16.safetensors",
        "VideoRebirthAI/hyperflow-h3-flash/fl2va_gguf/minimax_h3_fl2va_hyperflow_flash_14b-Q4_K_M.gguf",
    ]

    private static func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    /// A part's files in `repo`, sorted out by reading each file's header:
    /// usable ones largest (best) first, then the ones the app can't read.
    static func list(_ kind: ImportDownloadKind, repo: String,
                     progress: @escaping @Sendable (Int, Int) -> Void = { _, _ in }) async throws -> [ImportDownloadChoice] {
        let repo = repo.trimmingCharacters(in: .whitespacesAndNewlines)
        if kind == .shared { return try await sharedChoices(vaeRepo: repo, progress: progress) }
        guard let source = HFSource(repo) else { throw HFSourceError(text: repo) }
        let files = try await HFRepoProbe.probe(source: source, progress: progress)
        let matches: [HFProbedFile] = files.filter { file in
            switch kind {
            case .dit: return file.kind == .dit && !file.isRef2VA
            case .ref2va: return file.kind == .dit && file.isRef2VA
            case .textEncoder: return file.kind == .textEncoder
            case .vision: return file.kind == .vision
            case .shared: return false
            }
        }
        return matches.map { choice(from: $0, kind: kind) }
            .sorted { ($0.unsupported == nil ? 0 : 1, -$0.bytes) < ($1.unsupported == nil ? 0 : 1, -$1.bytes) }
    }

    private static func choice(from file: HFProbedFile, kind: ImportDownloadKind) -> ImportDownloadChoice {
        var notes = [file.mainType, size(file.size)].filter { !$0.isEmpty }
        var unsupported = file.unsupported
        var writes: Int64 = 0
        switch kind {
        case .dit, .ref2va:
            if file.hyperflow == true {
                notes.append(String(localized: "HyperFlow H3 Flash (4, 6 or 8 steps, experimental)"))
            } else {
                notes.append(file.curveAdaLN ? String(localized: "curve-form AdaLN")
                             : String(localized: "dense AdaLN"))
            }
            if isPlainQ2KDiT(mainType: file.mainType, fileName: file.fileName) {
                notes.append(String(localized: "badly broken output (Q2_K)"))
            }
        case .textEncoder:
            if file.textLayers < 50 {
                unsupported = unsupported ?? String(localized: "Not enough layers (\(file.textLayers); 50 needed)")
            } else if file.textLayers > 50 {
                notes.append(String(localized: "\(file.textLayers) layers (cut to 50 when imported)"))
                writes = file.size / Int64(file.textLayers) * 50
            } else {
                notes.append(String(localized: "50 layers"))
            }
            if file.hasVision { notes.append(String(localized: "with image part")) }
        default:
            break
        }
        var entry = HFFileEntry(path: file.path, size: file.size, repo: file.repo)
        entry.revision = file.revision
        return ImportDownloadChoice(id: file.repo + "/" + file.path,
                                    title: ([file.fileName] + notes).joined(separator: itemSeparator),
                                    entries: [entry],
                                    verified: verifiedFiles.contains(file.repo + "/" + file.path),
                                    includesVision: file.hasVision, importWrites: writes,
                                    unsupported: unsupported)
    }

    /// The official model's shared parts (FL2VA without the DiT and text
    /// encoder weights, the Python sources and shard indexes; plus the two
    /// Ref2VA files that differ from FL2VA's), with the official VAEs or
    /// the video and audio VAEs found in `vaeRepo`, placed where the
    /// official ones go.
    private static func sharedChoices(vaeRepo: String, progress: @escaping @Sendable (Int, Int) -> Void)
        async throws -> [ImportDownloadChoice] {
        let fl2va = try await ModelDownloader.fetchEntries(repo: officialModelRepo, subpath: "FL2VA").filter {
            !$0.path.contains("/transformer/model") && !$0.path.contains("/text_encoder/model") &&
                !$0.path.hasSuffix(".py")
        }
        let ref2va = try await ModelDownloader.fetchEntries(repo: officialModelRepo, subpath: "Ref2VA").filter {
            $0.path == "Ref2VA/model_index.json" || $0.path == "Ref2VA/transformer/config.json"
        }
        let videoLocal = "FL2VA/video_vae/source/model.safetensors"
        let audioLocal = "FL2VA/audio_vae/model.safetensors"
        var choices = [ImportDownloadChoice(
            id: "shared", title: String(localized: "Official VAEs (MiniMaxAI/MiniMax-H3, video in F32)"),
            entries: fl2va + ref2va, verified: true)]
        guard !vaeRepo.isEmpty, vaeRepo != officialModelRepo else { return choices }
        guard let source = HFSource(vaeRepo) else { throw HFSourceError(text: vaeRepo) }

        let files = try await HFRepoProbe.probe(source: source, progress: progress)
        // The same file is sometimes published twice (unsloth's vae/ and
        // vae/official/); one of each is enough.
        var seen = Set<String>()
        let unique = files.filter { seen.insert("\($0.kind)|\($0.fileName)|\($0.size)").inserted }
        let audio = unique.first { $0.kind == .audioVAE && $0.unsupported == nil }
        let officialAudio = fl2va.first { $0.path == audioLocal }
        for video in unique where video.kind == .videoVAE {
            var entries = fl2va.filter { $0.path != videoLocal && $0.path != audioLocal } + ref2va
            var videoEntry = HFFileEntry(path: video.path, size: video.size, repo: source.repo)
            videoEntry.revision = video.revision
            videoEntry.localPath = videoLocal
            entries.append(videoEntry)
            var audioNote = String(localized: "official audio")
            if let audio {
                var audioEntry = HFFileEntry(path: audio.path, size: audio.size, repo: source.repo)
                audioEntry.revision = audio.revision
                audioEntry.localPath = audioLocal
                entries.append(audioEntry)
                audioNote = String(localized: "audio \(audio.mainType)")
            } else if let officialAudio {
                entries.append(officialAudio)
            }
            let title = String(localized: "VAEs from \(source.repo) (video \(video.mainType) · \(audioNote))")
            choices.append(ImportDownloadChoice(
                id: "shared|" + source.repo + "/" + video.path, title: title, entries: entries,
                verified: verifiedFiles.contains(source.repo + "/" + video.path), unsupported: video.unsupported))
        }
        return choices
    }
}

/// Text that is neither a repository name nor a Hugging Face URL.
struct HFSourceError: LocalizedError {
    let text: String
    var errorDescription: String? {
        String(localized: "“\(text)” can't be read as a Hugging Face repository name (such as unsloth/MiniMax-H3-GGUF) or URL")
    }
}

extension ImportDownloadKind {
    /// Places the user added with Custom… (newest first).
    var customRepos: [String] {
        get { UserDefaults.standard.stringArray(forKey: "H3MacPi.customRepos." + rawValue) ?? [] }
        nonmutating set { UserDefaults.standard.set(newValue, forKey: "H3MacPi.customRepos." + rawValue) }
    }
}

/// "Source": the Hugging Face repository a part comes from - typed, or
/// picked from the publishers known to carry it - and the button that
/// fetches its file list.
struct RepoSourceField: View {
    let kind: ImportDownloadKind
    @Binding var repo: String
    var busy: Bool
    var onFetch: () -> Void

    @State private var customs: [String] = []
    @State private var addingCustom = false
    @State private var customText = ""

    var body: some View {
        HStack(spacing: 4) {
            TextField("Source (Hugging Face repository or URL)", text: $repo)
                .textFieldStyle(.roundedBorder)
                .font(.caption)
                .onSubmit { onFetch() }
            Menu {
                if !customs.isEmpty {
                    Section("Custom") {
                        ForEach(customs, id: \.self) { text in
                            Button(HFSource(text)?.label ?? text) {
                                repo = text
                                onFetch()
                            }
                        }
                    }
                }
                if customs.isEmpty {
                    knownButtons
                } else {
                    Section("Known sources") { knownButtons }
                }
                Divider()
                Button("Custom…") {
                    customText = ""
                    addingCustom = true
                }
                if !customs.isEmpty {
                    Menu("Remove Custom") {
                        ForEach(customs, id: \.self) { text in
                            Button(HFSource(text)?.label ?? text) {
                                customs.removeAll { $0 == text }
                                kind.customRepos = customs
                            }
                        }
                    }
                }
            } label: {
                Image(systemName: "list.bullet")
            }
            .menuStyle(.borderlessButton)
            .frame(width: 28)
            .help("Choose from repositories known to publish this part")
            Button {
                onFetch()
            } label: {
                Image(systemName: "arrow.down.circle")
            }
            .buttonStyle(.borderless)
            .help("Fetches this repository's file list from Hugging Face and reads each file's header to sort them into parts")
            .disabled(busy || repo.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .onAppear { customs = kind.customRepos }
        .alert("Custom Source", isPresented: $addingCustom) {
            TextField("https://huggingface.co/…", text: $customText)
            Button("Add") { addCustom() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Enter a Hugging Face repository name, or the URL of a repository, folder or file (for example https://huggingface.co/unsloth/MiniMax-H3-GGUF/tree/main/vae).")
        }
    }

    @ViewBuilder private var knownButtons: some View {
        ForEach(kind.knownRepos, id: \.self) { name in
            Button(name) {
                repo = name
                onFetch()
            }
        }
    }

    /// Keeps the place in this part's list (newest first) and lists it.
    private func addCustom() {
        let text = customText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if HFSource(text) != nil {
            customs.removeAll { $0 == text }
            customs.insert(text, at: 0)
            kind.customRepos = customs
        }
        // An unreadable one is still tried, so the listing says why.
        repo = text
        onFetch()
    }
}

/// The download sheet the wizard opens for one part.
struct ImportDownloadView: View {
    let kind: ImportDownloadKind
    /// The downloaded GGUF file, or the shared-parts folder.
    var onFinished: (String) -> Void
    var onCancelled: () -> Void

    @StateObject private var downloader = ModelDownloader()
    @Environment(\.colorScheme) private var colorScheme
    @State private var choices: [ImportDownloadChoice] = []
    @State private var choiceID: String?
    @State private var listError: String?
    @State private var parent: String
    @State private var folderName: String
    @State private var repo: String
    @State private var loading = false
    @State private var probed: (done: Int, total: Int) = (0, 0)

    init(kind: ImportDownloadKind, onFinished: @escaping (String) -> Void, onCancelled: @escaping () -> Void) {
        self.kind = kind
        self.onFinished = onFinished
        self.onCancelled = onCancelled
        _parent = State(initialValue: (kind.destination as NSString).deletingLastPathComponent)
        _folderName = State(initialValue: (kind.destination as NSString).lastPathComponent)
        _repo = State(initialValue: kind.savedRepo)
    }

    private var destination: Result<String, DestinationError> {
        DownloadDestinationFields.path(parent: parent, name: folderName)
    }

    private var space: (text: String, fits: Bool)? {
        guard let choice, case .success(let path) = destination else { return nil }
        return downloadSpaceCheck(needed: choice.bytes - ModelDownloader.presentBytes(choice.entries, at: path),
                                  destination: path)
    }

    private var palette: H3Palette { H3Palette(colorScheme) }
    /// The picked file; unusable ones are never picked.
    private var choice: ImportDownloadChoice? {
        let usable = choices.filter { $0.unsupported == nil }
        return usable.first { $0.id == choiceID } ?? usable.first { $0.verified } ?? usable.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: H3Spacing.md) {
            Text("Download \(kind.title)").font(.system(size: 16, weight: .semibold))
            Text(kind == .shared ? String(localized: "Where the VAEs come from (Hugging Face)") : String(localized: "Source (Hugging Face)"))
                .font(.caption).foregroundStyle(palette.textSecondary)
            RepoSourceField(kind: kind, repo: $repo, busy: loading || downloader.state == .downloading) {
                Task { await loadChoices() }
            }
            Divider()
            if loading {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(probed.total > 0
                         ? String(localized: "Reading file headers (\(probed.done)/\(probed.total))…")
                         : String(localized: "Checking the file list…"))
                        .font(.caption).foregroundStyle(palette.textSecondary)
                }
            } else if let listError {
                Text(listError).font(.caption).foregroundStyle(palette.errorColor)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ScrollView {
                    Picker(kind == .shared ? "VAE" : String(localized: "File"),
                           selection: Binding(get: { choice?.id ?? "" }, set: { id in
                               // An unusable file stays listed but can't be picked.
                               if choices.first(where: { $0.id == id })?.unsupported == nil { choiceID = id }
                           })) {
                        ForEach(choices) { item in
                            Text(verbatim: kind == .shared ? "\(item.label)\(itemSeparator)\(gigabytes(item.bytes))" : item.label)
                                .foregroundStyle(item.unsupported == nil ? palette.textPrimary : palette.textSecondary)
                                .tag(item.id)
                        }
                    }
                    .pickerStyle(.radioGroup)
                    .disabled(downloader.state == .downloading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 160)
                Text(kindNote).font(.caption).foregroundStyle(palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ModelLicenseNotice(includesQwen: kind == .textEncoder || kind == .vision)
            DownloadDestinationFields(parent: $parent, name: $folderName,
                                      disabled: downloader.state == .downloading)
            if case .failure(let error) = destination {
                Text(error.message).font(.caption).foregroundStyle(palette.errorColor)
            } else if let space {
                Text(space.text).font(.caption)
                    .foregroundStyle(space.fits ? palette.textSecondary : palette.errorColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
            status
            Spacer(minLength: 0)
            footer
        }
        .padding(H3Spacing.lg)
        .frame(width: 640, height: 640)
        .background(palette.canvas)
        .task { await loadChoices() }
        .onDisappear { downloader.cancel() }
        .onChange(of: downloader.state) { _, state in
            if state == .completed { finish() }
        }
    }

    private var kindNote: String {
        switch kind {
        case .dit, .ref2va:
            return String(localized: "Each file's header was read and only DiT files are listed. Smaller types save space and lower the quality. Files not marked “tested” load, but their quality has not been checked yet.")
        case .textEncoder:
            return String(localized: "Files with more than 50 layers are cut to the 50 used when imported. One that includes the image part needs no mmproj.")
        case .vision:
            return String(localized: "Needed for generating from a first image or reference images.")
        case .shared:
            return String(localized: "Downloads only the official model's parts other than the DiT and text-part weights (tokenizer, VAEs and configs). These are not distributed as GGUF. For the VAEs you can also choose ones from the repository above (such as unsloth's FP16 video VAE).")
        }
    }

    @ViewBuilder private var status: some View {
        switch downloader.state {
        case .downloading:
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: Double(downloader.downloadedBytes), total: Double(max(downloader.totalBytes, 1)))
                Text(verbatim: "\(gigabytes(downloader.downloadedBytes)) / \(gigabytes(downloader.totalBytes))")
                    .font(.caption).foregroundStyle(palette.textSecondary)
                Text("If interrupted, it resumes where it left off next time.")
                    .font(.caption).foregroundStyle(palette.textSecondary)
            }
        case .failed(let message):
            Text(message).font(.caption).foregroundStyle(palette.errorColor)
                .fixedSize(horizontal: false, vertical: true)
        default:
            EmptyView()
        }
    }

    private var footer: some View {
        HStack {
            Button("Close") { downloader.cancel(); onCancelled() }
            Spacer()
            switch downloader.state {
            case .downloading:
                Button("Cancel") { downloader.cancel() }
            case .failed:
                Button("Resume") { start() }.buttonStyle(.borderedProminent)
                    .disabled(space?.fits == false)
            default:
                Button("Download") { start() }
                    .buttonStyle(.borderedProminent)
                    .disabled(choice == nil || space?.fits != true)
            }
        }
    }

    /// Lists the part's files in the named repository (reading each
    /// file's header), and remembers the repository once that worked.
    private func loadChoices() async {
        loading = true
        listError = nil
        choices = []
        probed = (0, 0)
        defer { loading = false }
        let name = repo.trimmingCharacters(in: .whitespaces)
        do {
            choices = try await ImportDownloadChoice.list(kind, repo: name) { done, total in
                Task { @MainActor in probed = (done, total) }
            }
            kind.savedRepo = name
            if choices.isEmpty {
                listError = String(localized: "No files for this part were found in “\(name)”.")
            } else if choices.allSatisfy({ $0.unsupported != nil }) {
                listError = String(localized: "None of the files for this part in “\(name)” can be used by this app.")
            }
        } catch {
            listError = ModelDownloadError.listingFailed(error.localizedDescription).errorDescription
        }
    }

    private func start() {
        guard let choice, case .success(let path) = destination else { return }
        if kind == .shared {
            try? FileManager.default.removeItem(atPath: path + "/" + importBaseCompleteMarker)
        }
        downloader.use(choice.entries)
        downloader.startDownload(destination: path)
    }

    private func finish() {
        guard let choice, case .success(let path) = destination else { return }
        if kind == .shared {
            FileManager.default.createFile(atPath: path + "/" + importBaseCompleteMarker, contents: Data())
            onFinished(path)
        } else {
            onFinished(path + "/" + (choice.entries.first?.local ?? ""))
        }
    }

    private func gigabytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

/// Inside a model folder being made by the download wizard: the downloaded
/// GGUF files and shared parts, on the same disk as the model so the import
/// clones them instead of copying.
let importDownloadFolderName = ".downloads"

/// "Destination": where a download goes - a folder chosen with Browse… (or typed),
/// and the name of the folder made in it.
struct DownloadDestinationFields: View {
    @Binding var parent: String
    @Binding var name: String
    var disabled = false
    @Environment(\.colorScheme) private var colorScheme

    private var palette: H3Palette { H3Palette(colorScheme) }

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: H3Spacing.sm, verticalSpacing: 6) {
            GridRow {
                Text("Location").font(.caption).foregroundStyle(palette.textSecondary)
                HStack {
                    TextField("Location", text: $parent)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)
                        .labelsHidden()
                    Button("Browse…") {
                        if let path = chooseDirectory() { parent = path }
                    }
                }
            }
            GridRow {
                Text("Folder name").font(.caption).foregroundStyle(palette.textSecondary)
                TextField("Folder name", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)
                    .labelsHidden()
                    .frame(maxWidth: 260)
            }
        }
        .disabled(disabled)
    }

    /// The folder the download makes, or nil with the reason it can't be
    /// used.
    static func path(parent: String, name: String) -> Result<String, DestinationError> {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let place = (parent as NSString).expandingTildeInPath
        guard !trimmed.isEmpty, !trimmed.contains("/"), trimmed != ".", trimmed != ".." else {
            return .failure(.badName)
        }
        guard place.hasPrefix("/") else { return .failure(.badParent) }
        return .success(place + "/" + trimmed)
    }
}

enum DestinationError: Error {
    case badName, badParent

    var message: String {
        switch self {
        case .badName: return String(localized: "Enter a folder name (“/” can't be used).")
        case .badParent: return String(localized: "Choose the location with “Browse…” or enter a path starting with “/”.")
        }
    }
}

/// "Required Space … · Available Space …" for a download into `destination`, and
/// whether it fits (with the downloader's margin).
@MainActor func downloadSpaceCheck(needed: Int64, destination: String) -> (text: String, fits: Bool) {
    let free = ModelDownloader.freeDiskSpace(near: destination)
    let fits = free.map { $0 >= needed + ModelDownloader.spaceMargin } ?? true
    let format = { (bytes: Int64) in ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
    var text = String(localized: "Space needed: about \(format(max(needed, 0))) · free: \(free.map(format) ?? "?")")
    if !fits {
        text += "\n" + String(localized: "Not enough free space on the destination disk (2 GB is kept in reserve). Choose another location or free up disk space.")
    }
    return (text, fits)
}

/// The license note shown wherever model files are downloaded: MiniMax H3's
/// own license covers the official model and the GGUF conversions of its
/// DiT (and unsloth's H3 text encoders); Qwen's files are Apache 2.0.
struct ModelLicenseNotice: View {
    var includesQwen = false
    @Environment(\.colorScheme) private var colorScheme

    private var palette: H3Palette { H3Palette(colorScheme) }

    var body: some View {
        HStack(alignment: .top, spacing: H3Spacing.sm) {
            Image(systemName: "doc.text.magnifyingglass").foregroundStyle(palette.accent)
            VStack(alignment: .leading, spacing: 4) {
                Text(includesQwen
                     ? "The MiniMax H3 model (the official one and unsloth's GGUF files) is under the “MiniMax H3 Community License Agreement”, Qwen's text and image parts under the “Apache License 2.0”. Read each license before downloading and using them, and follow their terms."
                     : "The MiniMax H3 model is under the “MiniMax H3 Community License Agreement”. Read the license before downloading and using it, and follow its terms.")
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                Text("HyperFlow H3 Flash (VideoRebirthAI) is a derivative of MiniMax H3 and follows the same license.")
                    .font(.caption)
                    .foregroundStyle(palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: H3Spacing.md) {
                    Link("MiniMax H3 license",
                         destination: URL(string: "https://huggingface.co/MiniMaxAI/MiniMax-H3/blob/main/LICENSE")!)
                    if includesQwen {
                        Link("Qwen3-VL license (Apache 2.0)",
                             destination: URL(string: "https://huggingface.co/Qwen/Qwen3-VL-32B-Instruct-GGUF")!)
                    }
                }
                .font(.caption)
            }
        }
        .padding(H3Spacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
    }
}
