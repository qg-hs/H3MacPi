import Combine
import H3Engine
import SwiftUI

/// One file of a light text encoder's download, pinned (TextEncoderCatalog.swift).
struct TextEncoderFile: Equatable {
    let path: String
    let bytes: Int64
    let sha256: String
}

/// One repository at one revision that a light text encoder needs: a model
/// as its publisher ships it (Qwen3-VL-4B/2B, Qwen3.5-9B, its MLX 4-bit
/// conversion) or the small files that map it to H3's text rows (the keys of
/// kamahara/Qwen3-VL-PK-MiniMax-H3, the projection and LoRA of
/// Alissonerdx/Qwen3.5-9B-Minimax-H3). Each lives in its own folder under
/// TextEncoders/, named after the repository, with the files at their
/// repository paths and a record of their SHA-256.
struct TextEncoderComponent: Identifiable, Equatable {
    let id: String
    let repo: String
    let revision: String
    let files: [TextEncoderFile]

    static func named(_ id: String) -> TextEncoderComponent {
        guard let component = catalog.first(where: { $0.id == id }) else {
            fatalError("no text encoder component \(id)")
        }
        return component
    }

    /// TextEncoders/ in the app's folder (H3_TEXT_ENCODER_DIR overrides it).
    static var root: String {
        if let path = ProcessInfo.processInfo.environment["H3_TEXT_ENCODER_DIR"], !path.isEmpty { return path }
        return h3MacPiSupportDirectory + "/TextEncoders"
    }
    var folderName: String { repo.split(separator: "/").last.map(String.init) ?? id }
    var directory: String { Self.root + "/" + folderName }
    var revisionShort: String { String(revision.prefix(8)) }
    var repoURL: URL { URL(string: "https://huggingface.co/\(repo)/tree/\(revision)")! }
    var bytes: Int64 { files.reduce(0) { $0 + $1.bytes } }
    func path(_ file: String) -> String { directory + "/" + file }

    static func fileSize(ofPath path: String) -> Int64? {
 (try? FileManager.default.attributesOfItem(atPath: path)[.size]) as? Int64
    }
    /// Every file here at its pinned size.
    var present: Bool { files.allSatisfy { Self.fileSize(ofPath: path($0.path)) == $0.bytes } }
    /// What is still to download (a partial file counts as its rest).
    var missingBytes: Int64 {
        files.reduce(0) { total, file in total + max(0, file.bytes - min(Self.fileSize(ofPath: path(file.path)) ?? 0, file.bytes)) }
    }

    static let provenanceFile = "H3_TEXT_ENCODER_PROVENANCE.json"
    var provenancePath: String { directory + "/" + Self.provenanceFile }
    var provenance: SwiftVRModel.Provenance? {
        guard let data = FileManager.default.contents(atPath: provenancePath) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(SwiftVRModel.Provenance.self, from: data)
    }
    /// A record for this revision with the pinned hashes, every file still
    /// at its recorded size.
    var verified: Bool {
        guard let record = provenance, record.revision == revision else { return false }
        return files.allSatisfy { file in
            guard let entry = record.files[file.path] else { return false }
            return entry.sha256 == file.sha256 && entry.bytes == file.bytes &&
                Self.fileSize(ofPath: path(file.path)) == file.bytes
        }
    }
    var bytesOnDisk: Int64 {
        files.reduce(0) { $0 + (Self.fileSize(ofPath: path($1.path)) ?? 0) }
    }
}

/// The text encoders a video can be made with. `standard` is H3's own
/// (Qwen3-VL-32B, in the model folder); the others replace it for text to
/// video, each a small model and the file that maps it to H3's text rows
/// (plans/QWEN35_ENCODER_PLAN.md, Q3).
enum TextEncoderChoice: String, CaseIterable, Identifiable, Codable {
    case standard = "standard"
    case qwen3vl4b = "qwen3vl-4b"
    case qwen3vl4bFourLayer = "qwen3vl-4b-4layer"
    case qwen3vl2b = "qwen3vl-2b"
    case qwen35_9b = "qwen3.5-9b"
    case qwen35_9bMLX4 = "qwen3.5-9b-mlx4"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .standard: return String(localized: "Standard (Qwen3-VL-32B)")
        case .qwen3vl4b: return String(localized: "Qwen3-VL-4B + key")
        case .qwen3vl4bFourLayer: return String(localized: "Qwen3-VL-4B + key (4 layers)")
        case .qwen3vl2b: return String(localized: "Qwen3-VL-2B + key")
        case .qwen35_9b: return String(localized: "Qwen3.5-9B + projection + LoRA")
        case .qwen35_9bMLX4: return String(localized: "Qwen3.5-9B (4-bit) + projection + LoRA")
        }
    }

    /// What it is good and weak at, in a line (the plan's measurements).
    var summary: String {
        switch self {
        case .standard:
            return String(localized: "H3's own text encoder. It also works with reference images, first and last frames and continuations.")
        case .qwen3vl4b:
            return String(localized: "The same tokenizer as H3. Chinese and English lines are read faithfully. It also reads first and last frames and image references (its reading of pictures is further from the 32B than the 9B's).")
        case .qwen3vl4bFourLayer:
            return String(localized: "A key that reads four layers of the 4B. Closer to the 32B by the numbers than the one-layer key; in the dialogue scenes tried it kept the 32B's composition. It also reads first and last frames and image references.")
        case .qwen3vl2b:
            return String(localized: "The smallest choice. A little further from the 32B than the 4B. It also reads first and last frames and image references (its reading of pictures is further from the 32B than the 9B's).")
        case .qwen35_9b:
            return String(localized: "Strong on Chinese prose; its pictures can follow the text more closely than the 32B. It also reads first and last frames and image references.")
        case .qwen35_9bMLX4:
            return String(localized: "The MLX 4-bit version of Qwen3.5-9B. A smaller download; its conditioning moves a little from the BF16 version's (the picture holds, the composition changes). It also reads first and last frames and image references.")
        }
    }

    /// The model folder the engine reads.
    var encoderComponentID: String? {
        switch self {
        case .standard: return nil
        case .qwen3vl4b, .qwen3vl4bFourLayer: return "qwen3vl4b"
        case .qwen3vl2b: return "qwen3vl2b"
        case .qwen35_9b: return "qwen35_9b"
        case .qwen35_9bMLX4: return "qwen35_9b_mlx4"
        }
    }

    /// The key or projection: (component, file).
    var projection: (component: String, file: String)? {
        switch self {
        case .standard: return nil
        case .qwen3vl4b: return ("h3_qwen3vl_keys", "qwen3-vl/minimax_h3_32b_pk_ridge_qwen3vl_4b.safetensors")
        case .qwen3vl4bFourLayer: return ("h3_qwen3vl_keys", "qwen3-vl/minimax_h3_32b_pk_ridge_4layer_qwen3vl_4b.safetensors")
        case .qwen3vl2b: return ("h3_qwen3vl_keys", "qwen3-vl/minimax_h3_32b_pk_ridge_qwen3vl_2b.safetensors")
        case .qwen35_9b, .qwen35_9bMLX4: return ("h3_qwen35_adapter", "minimax_h3_qwen3.5_9b_projection_v2.safetensors")
        }
    }

    var lora: (component: String, file: String)? {
        switch self {
        case .qwen35_9b, .qwen35_9bMLX4: return ("h3_qwen35_adapter", "minimax_h3_qwen3.5_9b_lora_v2.safetensors")
        default: return nil
        }
    }

    /// Everything to download for it. The keys' and the adapter's
    /// repositories are downloaded whole (all three keys, 0.3 GB; the
    /// projection and LoRA, 0.5 GB) so that choices sharing them share the
    /// download.
    var components: [TextEncoderComponent] {
        var ids: [String] = []
        if let encoderComponentID { ids.append(encoderComponentID) }
        if let projection, !ids.contains(projection.component) { ids.append(projection.component) }
        if let lora, !ids.contains(lora.component) { ids.append(lora.component) }
        return ids.map(TextEncoderComponent.named)
    }

    /// Ready to generate with: H3's own always (the model folder decides),
    /// the others once every file is here and checked.
    var isReady: Bool {
        self == .standard || components.allSatisfy { $0.present && $0.verified }
    }
    var missingBytes: Int64 { components.reduce(0) { $0 + $1.missingBytes } }
    var totalBytes: Int64 { components.reduce(0) { $0 + $1.bytes } }

    /// Fills the engine's fields (nil fields for H3's own).
    func apply(to params: inout H3GenerationParams) {
        guard let encoderComponentID, let projection else {
            params.textProjection = nil
            params.textEncoderDirectory = nil
            params.textEncoderLoRA = nil
            params.textEncoderLoRAStrength = 1
            return
        }
        params.textProjection = TextEncoderComponent.named(projection.component).path(projection.file)
        params.textEncoderDirectory = TextEncoderComponent.named(encoderComponentID).directory
        params.textEncoderLoRA = lora.map { TextEncoderComponent.named($0.component).path($0.file) }
        params.textEncoderLoRAStrength = 1
    }

    /// The same for an image (MiniMax H3 Image).
    func apply(to params: inout H3ImageParams) {
        guard let encoderComponentID, let projection else {
            params.textProjection = nil
            params.textEncoderDirectory = nil
            params.textEncoderLoRA = nil
            params.textEncoderLoRAStrength = 1
            return
        }
        params.textProjection = TextEncoderComponent.named(projection.component).path(projection.file)
        params.textEncoderDirectory = TextEncoderComponent.named(encoderComponentID).directory
        params.textEncoderLoRA = lora.map { TextEncoderComponent.named($0.component).path($0.file) }
        params.textEncoderLoRAStrength = 1
    }

    /// The other choices that read this component's files.
    func sharing(_ component: TextEncoderComponent) -> [TextEncoderChoice] {
        Self.allCases.filter { $0 != self && $0.components.contains(component) }
    }

    /// Whether it reads pictures (first and last frames, image references):
    /// every choice. Qwen3.5-9B with its own vision tower (plan Q2; the MLX
    /// conversion keeps the tower in BF16), the Qwen3-VL keys with the small
    /// model's (plan Q4; the keys were fitted on text, so their picture rows
    /// are further from the 32B's).
    var takesPictures: Bool { true }

    /// Why a request cannot use it, or nil. references lists the kinds of
    /// the request's references (empty for none).
    func requestProblem(firstFrame: Bool, lastFrame: Bool, references: [H3ReferenceKind],
                        referenceMode: Bool, continuation: Bool, forcedAudio: Bool) -> String? {
        if self == .standard { return nil }
        let otherReference = references.contains { $0 != .image && $0 != .refmod }
        guard otherReference || continuation || forcedAudio else { return nil }
        return String(localized: "The chosen text encoder reads text and images only (first and last frames, image references): no reference videos or audio, no continuations and no given audio (RefMods work). Set the text encoder back to Standard, or remove them.")
    }
}

/// Downloads and checks the files of one light text encoder: one for the
/// whole app, so a download goes on when its sheet closes.
@MainActor
final class TextEncoderSetup: ObservableObject {
    static let shared = TextEncoderSetup()

    enum Phase: Equatable {
        case idle
        case listing(String)
        case downloading(String)
        case verifying(done: Int64, total: Int64)
        case failed(String)
        case done

        var apiText: String {
            switch self {
            case .idle: return "idle"
            case .listing: return "listing"
            case .downloading: return "downloading"
            case .verifying: return "verifying"
            case .failed(let message): return "failed: \(message)"
            case .done: return "done"
            }
        }
    }

    @Published private(set) var phase: Phase = .idle
    /// What the current or last run set up.
    @Published private(set) var choice: TextEncoderChoice?
    let downloader = ModelDownloader()
    private var task: Task<Void, Never>?

    var isBusy: Bool {
        switch phase {
        case .listing, .downloading, .verifying: return true
        default: return false
        }
    }

    private static let licenseAcceptedKey = "H3MacPi.textEncoderLicenseAcceptedAt"
    static var licenseAcceptedAt: Date? {
        get { UserDefaults.standard.object(forKey: licenseAcceptedKey) as? Date }
        set { UserDefaults.standard.set(newValue, forKey: licenseAcceptedKey) }
    }

    func start(_ choice: TextEncoderChoice) {
        guard !isBusy, choice != .standard else { return }
        Self.licenseAcceptedAt = Self.licenseAcceptedAt ?? Date()
        self.choice = choice
        phase = .listing(choice.components.first?.repo ?? "")
        task = Task { await run(choice) }
    }

    func cancel() {
        task?.cancel()
        downloader.cancel()
        if isBusy { phase = .idle }
    }

    enum SetupError: LocalizedError {
        case mismatch(file: String, expected: String, actual: String)
        case listing(file: String, listed: String, expected: String)
        case missing(repo: String, files: [String])

        var errorDescription: String? {
            switch self {
            case .mismatch(let file, let expected, let actual):
                return String(localized: "The SHA-256 of “\(file)” (\(String(actual.prefix(16)))…) does not match that revision’s record (\(String(expected.prefix(16)))…). The file was deleted; download it again.")
            case .listing(let file, let listed, let expected):
                return String(localized: "The SHA-256 of \"\(file)\" in the repository's listing (\(String(listed.prefix(16)))…) does not match the version the app records (\(String(expected.prefix(16)))…). The download has not started.")
            case .missing(let repo, let files):
                return String(localized: "The pinned revision of \(repo) lacks the files it needs (\(files.joined(separator: ", ")))")
            }
        }
    }

    private func run(_ choice: TextEncoderChoice) async {
        do {
            for component in choice.components where !(component.present && component.verified) {
                try Task.checkCancellation()
                phase = .listing(component.repo)
                let fetched = try await download(component)
                try Task.checkCancellation()
                if fetched || !component.verified {
                    try await verify(component)
                }
            }
            phase = .done
        } catch is CancellationError {
            phase = .idle
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    /// Fetches the component's files that are not here at their pinned
    /// size; returns whether any was fetched.
    private func download(_ component: TextEncoderComponent) async throws -> Bool {
        let wanted = Dictionary(uniqueKeysWithValues: component.files.map { ($0.path, $0) })
        let listed = try await ModelDownloader.fetchEntries(repo: component.repo, subpath: "", revision: component.revision)
        let entries = listed.filter { wanted[$0.path] != nil }
        let missing = component.files.map(\.path).filter { name in !entries.contains { $0.path == name } }
        guard missing.isEmpty else { throw SetupError.missing(repo: component.repo, files: missing) }
        for entry in entries {
            guard let file = wanted[entry.path] else { continue }
            if let listedSHA = entry.sha256, listedSHA != file.sha256 {
                throw SetupError.listing(file: entry.path, listed: listedSHA, expected: file.sha256)
            }
            if entry.size != file.bytes {
                throw SetupError.listing(file: entry.path, listed: "\(entry.size) bytes", expected: "\(file.bytes) bytes")
            }
        }
        let fetching = entries.filter { TextEncoderComponent.fileSize(ofPath: component.path($0.path)) != $0.size }
        guard !fetching.isEmpty else { return false }
        try FileManager.default.createDirectory(atPath: component.directory, withIntermediateDirectories: true)
        // The record vouches only for the bytes it hashed.
        try SwiftVRModel.forgetProvenance(of: fetching.map(\.path), recordPath: component.provenancePath)
        downloader.use(entries)
        downloader.startDownload(destination: component.directory)
        phase = .downloading(component.repo)
        for await state in downloader.$state.values {
            switch state {
            case .completed: return true
            case .failed(let message): throw ModelDownloadError.listingFailed(message)
            case .ready, .idle:
                if case .downloading = phase { throw CancellationError() }
                return true
            default: continue
            }
        }
        return true
    }

    /// Hashes every file against the pinned values and writes the record;
    /// a mismatch deletes the file and throws.
    private func verify(_ component: TextEncoderComponent) async throws {
        let total = component.bytes
        var done: Int64 = 0
        var record: [String: SwiftVRModel.ProvenanceEntry] = [:]
        phase = .verifying(done: 0, total: total)
        for file in component.files {
            try Task.checkCancellation()
            let path = component.path(file.path)
            let base = done
            let actual = try await Task.detached(priority: .userInitiated) {
                var read: Int64 = 0
                return try FileHash.sha256(ofFile: path) { bytes in
                    read += bytes
                    let now = base + read
                    Task { @MainActor in
                        if case .verifying = TextEncoderSetup.shared.phase {
                            TextEncoderSetup.shared.phase = .verifying(done: now, total: total)
                        }
                    }
                }
            }.value
            guard actual == file.sha256 else {
                try? FileManager.default.removeItem(atPath: path)
                throw SetupError.mismatch(file: file.path, expected: file.sha256, actual: actual)
            }
            record[file.path] = SwiftVRModel.ProvenanceEntry(sha256: actual, bytes: file.bytes)
            done += file.bytes
        }
        let provenance = SwiftVRModel.Provenance(
            repo: component.repo, revision: component.revision, revisionDate: "",
            declaredLicense: "Apache-2.0",
            declaration: "Model card of this revision: `license: apache-2.0`",
            licenseText: component.files.contains { $0.path == "LICENSE" } ? "LICENSE" : "",
            files: record, verifiedAt: Date(),
            note: "Downloaded by H3MacPi as a light text encoder for MiniMax H3 (text to video); the files are as the repository ships them.")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(provenance).write(to: URL(fileURLWithPath: component.provenancePath), options: .atomic)
    }

    /// The API's view of every choice.
    static func apiList(current: TextEncoderChoice) -> [[String: Any]] {
        TextEncoderChoice.allCases.map { choice in
            var item: [String: Any] = ["id": choice.rawValue, "label": choice.label,
                                       "ready": choice.isReady, "selected": choice == current,
                                       "text_to_video_only": !choice.takesPictures,
                                       "takes_images": choice.takesPictures]
            if choice != .standard {
                item["download_bytes"] = choice.totalBytes
                item["missing_bytes"] = choice.missingBytes
                item["components"] = choice.components.map { component -> [String: Any] in
                    ["repo": component.repo, "revision": component.revision,
                     "directory": component.directory, "present": component.present,
                     "verified": component.verified, "bytes": component.bytes]
                }
            }
            return item
        }
    }
}

/// Set Up a Text Encoder: what a light text encoder is, its licenses,
/// the download and the check, and what is here.
/// The licence of a light text encoder's files, with a link to each
/// repository: in its setup sheet and in the model download wizard.
struct TextEncoderLicenseNotice: View {
    let choice: TextEncoderChoice
    @Environment(\.colorScheme) private var colorScheme

    private var palette: H3Palette { H3Palette(colorScheme) }

    var body: some View {
        HStack(alignment: .top, spacing: H3Spacing.sm) {
            Image(systemName: "doc.text.magnifyingglass").foregroundStyle(palette.accent)
            VStack(alignment: .leading, spacing: 4) {
                Text("Every file is declared Apache License 2.0 by its repository's model card. The Qwen models (Qwen3-VL, Qwen3.5) are kept as published, unchanged. The files that map them to H3's conditioning come from kamahara/Qwen3-VL-PK-MiniMax-H3 (for Qwen3-VL) and Alissonerdx/Qwen3.5-9B-Minimax-H3 (for Qwen3.5). Videos you make remain under MiniMax H3's license, as before. Which conditions apply to your use is for you (and, if needed, a professional) to judge.")
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: H3Spacing.md) {
                    ForEach(choice.components) { component in
                        Link(component.repo, destination: component.repoURL)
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

struct TextEncoderSetupView: View {
    let choice: TextEncoderChoice
    var close: () -> Void

    @ObservedObject private var setup = TextEncoderSetup.shared
    @ObservedObject private var downloader = TextEncoderSetup.shared.downloader
    @Environment(\.colorScheme) private var colorScheme
    @State private var agreed = TextEncoderSetup.licenseAcceptedAt != nil
    @State private var confirmingRemoval = false
    @State private var removalError: String?
    @State private var version = 0

    private var palette: H3Palette { H3Palette(colorScheme) }
    private var ready: Bool { _ = version; _ = setup.phase; return choice.isReady }
    private var mine: Bool { setup.choice == choice }
    private var encoder: TextEncoderComponent? { choice.encoderComponentID.map(TextEncoderComponent.named) }

    private func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: H3Spacing.md) {
            Text("Set Up a Text Encoder: \(choice.label)").font(.headline)
            Text(choice.summary)
                .font(.caption).foregroundStyle(palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("Instead of H3's own text encoder (Qwen3-VL-32B), a small model and a file that maps its output to H3's conditioning. The files below are downloaded from pinned revisions of their repositories and checked by SHA-256. They are saved in \"\(TextEncoderComponent.root)\".")
                .font(.caption).foregroundStyle(palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            TextEncoderLicenseNotice(choice: choice)
            Toggle(isOn: $agreed) {
                Text("I have read the notice above and will use these under the conditions of their licenses").font(.caption)
            }
            .disabled(setup.isBusy)
            Divider()
            componentRows
            progressView
            if let removalError {
                Text(removalError).font(.caption).foregroundStyle(palette.errorColor)
            }
            Spacer(minLength: 0)
            footer
        }
        .padding(H3Spacing.lg)
        .frame(width: 640, height: 620)
        .background(palette.canvas)
        .alert("Delete the Model", isPresented: $confirmingRemoval) {
            Button("Delete", role: .destructive) { removeEncoder() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(removalMessage)
        }
    }

    private func status(_ component: TextEncoderComponent) -> String {
        _ = version; _ = setup.phase
        if component.present && component.verified { return String(localized: "Present (SHA-256 checked)") }
        if component.present { return String(localized: "Present (not checked yet)") }
        if component.missingBytes < component.bytes { return String(localized: "Partly downloaded (resumes where it stopped)") }
        return String(localized: "None")
    }

    private var componentRows: some View {
        Grid(alignment: .leading, horizontalSpacing: H3Spacing.md, verticalSpacing: 6) {
            ForEach(choice.components) { component in
                GridRow {
                    Text(verbatim: "\(component.repo) @\(component.revisionShort)").font(.caption)
                    Text(verbatim: size(component.bytes)).font(.caption).monospacedDigit()
                    Text(status(component)).font(.caption).foregroundStyle(palette.textSecondary)
                }
            }
        }
    }

    @ViewBuilder private var progressView: some View {
        if mine {
            switch setup.phase {
            case .listing(let repo):
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Checking the file list of \(repo)…").font(.caption).foregroundStyle(palette.textSecondary)
                }
            case .downloading(let repo):
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: Double(downloader.downloadedBytes), total: Double(max(downloader.totalBytes, 1)))
                    Text(verbatim: "\(repo): \(size(downloader.downloadedBytes)) / \(size(downloader.totalBytes))"
                         + (downloader.bytesPerSecond > 0 ? "  \(size(Int64(downloader.bytesPerSecond)))/s" : ""))
                        .font(.caption).foregroundStyle(palette.textSecondary).monospacedDigit()
                    Text("The download keeps going when this window is closed. If it is stopped, it resumes next time.")
                        .font(.caption).foregroundStyle(palette.textSecondary)
                }
            case .verifying(let done, let total):
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: Double(done), total: Double(max(total, 1)))
                    Text("Checking the files' SHA-256 (\(size(done)) / \(size(total)))…")
                        .font(.caption).foregroundStyle(palette.textSecondary).monospacedDigit()
                }
            case .failed(let message):
                Text(message).font(.caption).foregroundStyle(palette.errorColor)
                    .fixedSize(horizontal: false, vertical: true)
            case .done:
                Text("Ready. Choose it under Basics in Advanced Settings.").font(.caption).foregroundStyle(palette.textSecondary)
            case .idle:
                idleText
            }
        } else if setup.isBusy {
            Text("Another text encoder is being set up. Start this one when it has finished.")
                .font(.caption).foregroundStyle(palette.textSecondary)
        } else {
            idleText
        }
    }

    @ViewBuilder private var idleText: some View {
        if !ready {
            let space = downloadSpaceCheck(needed: choice.missingBytes, destination: TextEncoderComponent.root)
            Text(space.text).font(.caption)
                .foregroundStyle(space.fits ? palette.textSecondary : palette.errorColor)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var removalMessage: String {
        guard let encoder else { return "" }
        let others = choice.sharing(encoder).map(\.label)
        var text = String(localized: "Deletes the files of \(encoder.repo) (\(size(encoder.bytesOnDisk))). Using it again needs another download.")
        if !others.isEmpty {
            text += " " + String(localized: "This model is also used by \"\(others.joined(separator: "”“"))\".")
        }
        return text
    }

    private var footer: some View {
        HStack {
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: TextEncoderComponent.root)])
            }
            .disabled(!FileManager.default.fileExists(atPath: TextEncoderComponent.root))
            Button("Delete the Model…") { confirmingRemoval = true }
                .disabled(setup.isBusy || encoder.map { !FileManager.default.fileExists(atPath: $0.directory) } ?? true)
            Spacer()
            Button("Close") { close() }
                .keyboardShortcut(.cancelAction)
            if setup.isBusy && mine {
                Button("Cancel") { setup.cancel() }
            } else if !ready {
                Button("Download") { setup.start(choice) }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!agreed || setup.isBusy)
            }
        }
    }

    private func removeEncoder() {
        guard let encoder else { return }
        do {
            try FileManager.default.removeItem(atPath: encoder.directory)
            removalError = nil
        } catch {
            removalError = String(localized: "Could not delete it (details: \(error.localizedDescription))")
        }
        version += 1
    }
}

extension GenerationViewModel {
    /// Whether the active model folder has H3's own text encoder
    /// (FL2VA/text_encoder): a folder set up for the light encoders only
    /// does not.
    var modelHasOwnTextEncoder: Bool {
        guard let model = library.activeModel else { return true }
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: model.path + "/FL2VA/text_encoder", isDirectory: &directory)
            && directory.boolValue
    }

    /// Why the form cannot be generated with the chosen text encoder, or nil.
    var textEncoderValidationMessage: String? {
        if textEncoder == .standard {
            return modelHasOwnTextEncoder ? nil
                : String(localized: "This model's folder has no H3 text encoder (Qwen3-VL-32B). Choose a light text encoder under Basics in Advanced Settings")
        }
        if !textEncoder.isReady {
            return String(localized: "The text encoder \"\(textEncoder.label)\" is not set up yet. Set it up with \"Set up…\" under Basics in Advanced Settings")
        }
        let referenceMode = creationMethod == .image && imageInputMode == .referenceImage
        return textEncoder.requestProblem(
            firstFrame: creationMethod == .image && imageInputMode == .firstLastFrame,
            lastFrame: false,
            references: referenceMode ? referenceImages.map(\.kind) : [],
            referenceMode: referenceMode,
            continuation: continuation != nil || isChained || usesCustomClips,
            forcedAudio: forcedAudioPath != nil)
    }
}
