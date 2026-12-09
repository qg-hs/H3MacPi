import Combine
import AppKit
import H3Engine
import H3Upscale
import SwiftUI

/// The SeedVR2-3B model on this Mac (VideoUpscaler.seedVR2ModelDirectory):
/// the MLX 8-bit export the engine reads directly (no conversion), the
/// revision it is pinned to, and whether the files were checked against it
/// (UPSCALE_PLAN appendix A.7).
///
/// Nothing is bundled: the user downloads the weights here after reading
/// the license notice. The weights are ByteDance Seed's SeedVR2-3B
/// (Apache License 2.0), converted to MLX's 8-bit format by the
/// mlx-community export (its model card declares apache-2.0); the app
/// records the revision and each file's SHA-256 beside the weights
/// (H3VSR_PROVENANCE.json) and saves the upstream Apache License 2.0 text.
enum SeedVR2Model {
    static let repo = "mlx-community/SeedVR2-3B-mlx-int8"
    static let revision = "9dbcb304916d94b4a9769b588ea28439054ce3bb"
    static var revisionShort: String { String(revision.prefix(8)) }
    static let revisionDate = "2026-06-06"
    static let declaredLicense = "Apache-2.0"
    /// The original model and its license.
    static let upstream = "ByteDance-Seed/SeedVR2-3B"
    static let upstreamURL = URL(string: "https://huggingface.co/ByteDance-Seed/SeedVR2-3B")!
    static let repoURL = URL(string: "https://huggingface.co/mlx-community/SeedVR2-3B-mlx-int8/tree/\(revision)")!
    /// The model card of the pinned revision: `license: apache-2.0` and the
    /// provenance chain (ByteDance Seed -> fp16 safetensors -> MLX).
    static let declarationURL = URL(string: "https://huggingface.co/mlx-community/SeedVR2-3B-mlx-int8/blob/\(revision)/README.md")!
    static let apacheLicenseURL = URL(string: "https://www.apache.org/licenses/LICENSE-2.0")!
    /// The upstream repository's LICENSE (Apache License 2.0), pinned to the
    /// commit that added it; saved beside the weights after a hash check.
    static let licenseTextURL = URL(string: "https://raw.githubusercontent.com/ByteDance-Seed/SeedVR/790ea601a9798eb3ff3b5292dc80ace62fa17cb5/LICENSE")!
    static let licenseTextSHA256 = "5967a0c153e731109b76c5d83b5e0fae2382b6aaf7b898d08ff03702eea59430"
    static let licenseFile = "LICENSE"

    /// What the engine reads (h3_seedvr2_inspect_dir / h3_seedvr2_open).
    static let requiredFiles = ["config.json", "transformer.safetensors", "vae.safetensors", "pos_emb.safetensors"]
    static let downloadedFiles = requiredFiles + ["README.md"]
    /// SHA-256 of each file at the pinned revision: the LFS object ids
    /// Hugging Face lists for the weights, computed for the two small files.
    static let expectedSHA256: [String: String] = [
        "config.json": "20000eddfa8854c83d211c3c55d2ea3e36da538cd51191a2bcb9cd0ba42e29fd",
        "transformer.safetensors": "4f0d2b3786440d50b94cf7566cd244c4626f3f418d903f75e8422bfd48023dec",
        "vae.safetensors": "a2efbfb38a82a99a9cd16432ca5d564510678d228ce6209692d528aa32285cfb",
        "pos_emb.safetensors": "d2e06cadb10f1f149b5aa781185b250eb60f0e64327f12efd17886cecc9c2984",
        "README.md": "9cd5b962fe8dabb9bd92ca50ea44f02551606ef114d441eff5ba796c019feaf7",
    ]
    static let approximateDownloadBytes: Int64 = 4_719_450_000
    /// Resident on the GPU while enlarging (BF16 transformer + F32 VAE).
    static let approximateResidentBytes: Int64 = 7_000_000_000

    static var directory: String { VideoUpscaler.seedVR2ModelDirectory }

    static var weightsPresent: Bool {
        requiredFiles.allSatisfy { FileManager.default.fileExists(atPath: directory + "/" + $0) }
    }

    static func fileSize(_ relativePath: String) -> Int64? {
 (try? FileManager.default.attributesOfItem(atPath: directory + "/" + relativePath)[.size]) as? Int64
    }

    private static let licenseAcceptedKey = "H3MacPi.seedVR2LicenseAcceptedAt"

    static var licenseAcceptedAt: Date? {
        get { UserDefaults.standard.object(forKey: licenseAcceptedKey) as? Date }
        set { UserDefaults.standard.set(newValue, forKey: licenseAcceptedKey) }
    }

    // MARK: Provenance record (the same form as SwiftVRModel.Provenance)

    static let provenanceFile = "H3VSR_PROVENANCE.json"

    static var provenance: SwiftVRModel.Provenance? {
        guard let data = FileManager.default.contents(atPath: directory + "/" + provenanceFile) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(SwiftVRModel.Provenance.self, from: data)
    }

    /// A record for this revision with the expected hashes, every required
    /// file still at its recorded size.
    static var verified: Bool {
        guard let record = provenance, record.revision == revision else { return false }
        for name in requiredFiles {
            guard let entry = record.files[name], entry.sha256 == expectedSHA256[name],
                  let size = fileSize(name), size == entry.bytes else { return false }
        }
        return true
    }

    static func checkListing(_ entries: [HFFileEntry]) throws {
        for entry in entries {
            guard let listed = entry.sha256, let expected = expectedSHA256[entry.path] else { continue }
            if listed != expected {
                throw SwiftVRModel.VerificationError.listing(file: entry.path, listed: listed, expected: expected)
            }
        }
    }

    /// Hashes the downloaded files against the pinned revision, fetches the
    /// license text when it is not here, writes the record. A file whose
    /// hash differs is deleted and named in the error.
    static func verify(progress: @escaping @Sendable (Int64, Int64) -> Void) async throws {
        let directory = self.directory
        let files = downloadedFiles.filter { FileManager.default.fileExists(atPath: directory + "/" + $0) }
        let total = files.reduce(Int64(0)) { $0 + (fileSize($1) ?? 0) }
        var done: Int64 = 0
        var record: [String: SwiftVRModel.ProvenanceEntry] = [:]
        for name in files {
            let path = directory + "/" + name
            let expected = expectedSHA256[name] ?? ""
            let base = done
            let actual = try await Task.detached(priority: .userInitiated) {
                var read: Int64 = 0
                return try FileHash.sha256(ofFile: path) { bytes in
                    read += bytes
                    progress(base + read, total)
                }
            }.value
            done += fileSize(name) ?? 0
            progress(done, total)
            guard actual == expected else {
                try? FileManager.default.removeItem(atPath: path)
                throw SwiftVRModel.VerificationError.mismatch(file: name, expected: expected, actual: actual)
            }
            record[name] = SwiftVRModel.ProvenanceEntry(sha256: actual, bytes: fileSize(name) ?? 0)
        }
        try await fetchLicenseText()
        let provenance = SwiftVRModel.Provenance(
            repo: repo, revision: revision, revisionDate: revisionDate, declaredLicense: declaredLicense,
            declaration: "README.md of this revision: front matter `license: apache-2.0`, section Provenance & license",
            licenseText: licenseFile, files: record, verifiedAt: Date(),
            note: "SeedVR2-3B by ByteDance Seed (ByteDance-Seed/SeedVR, Apache License 2.0), converted to MLX affine 8-bit (group 64) by the mlx-community export; a format conversion of the same weights. LICENSE is the upstream repository's Apache License 2.0 text.")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(provenance).write(to: URL(fileURLWithPath: directory + "/" + provenanceFile), options: .atomic)
    }

    private static func fetchLicenseText() async throws {
        let path = directory + "/" + licenseFile
        if let data = FileManager.default.contents(atPath: path), FileHash.sha256(of: data) == licenseTextSHA256 { return }
        do {
            let (data, response) = try await URLSession.shared.data(from: licenseTextURL)
            guard let http = response as? HTTPURLResponse, (200 ..< 300).contains(http.statusCode) else {
                throw SwiftVRModel.VerificationError.licenseText("HTTP \((response as? HTTPURLResponse)?.statusCode ?? -1)")
            }
            guard FileHash.sha256(of: data) == licenseTextSHA256 else {
                throw SwiftVRModel.VerificationError.licenseText(String(localized: "the fetched text's SHA-256 does not match the record"))
            }
            try data.write(to: URL(fileURLWithPath: path), options: .atomic)
        } catch let error as SwiftVRModel.VerificationError {
            throw error
        } catch {
            throw SwiftVRModel.VerificationError.licenseText(error.localizedDescription)
        }
    }

    static func bytesOnDisk() -> Int64 {
        guard let enumerator = FileManager.default.enumerator(atPath: directory) else { return 0 }
        var total: Int64 = 0
        for case let item as String in enumerator {
            total += (try? FileManager.default.attributesOfItem(atPath: directory + "/" + item)[.size] as? Int64) ?? 0
        }
        return total
    }

    static func removeAll() throws {
        try FileManager.default.removeItem(atPath: directory)
    }
}

/// Downloads and checks the SeedVR2 model: one for the whole app, so a
/// download keeps going when the sheet showing it closes. No conversion:
/// the engine reads the downloaded files.
@MainActor
final class SeedVR2Setup: ObservableObject {
    static let shared = SeedVR2Setup()

    enum Phase: Equatable {
        case idle
        case listing
        case downloading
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
    let downloader = ModelDownloader()
    private var task: Task<Void, Never>?

    var isBusy: Bool {
        switch phase {
        case .listing, .downloading, .verifying: return true
        default: return false
        }
    }

    func start() {
        guard !isBusy else { return }
        SeedVR2Model.licenseAcceptedAt = SeedVR2Model.licenseAcceptedAt ?? Date()
        phase = .listing
        task = Task { await run() }
    }

    func cancel() {
        task?.cancel()
        downloader.cancel()
        if isBusy { phase = .idle }
    }

    private func run() async {
        do {
            // Files fetched in this run are hashed whatever the record says.
            var fetched = false
            if !SeedVR2Model.weightsPresent || !Self.allFilesComplete() {
                fetched = try await download()
            }
            guard !Task.isCancelled else { return }
            if (fetched || !SeedVR2Model.verified) && SeedVR2Model.weightsPresent {
                phase = .verifying(done: 0, total: 0)
                try await SeedVR2Model.verify { done, total in
                    Task { @MainActor in
                        if case .verifying = self.phase { self.phase = .verifying(done: done, total: total) }
                    }
                }
            }
            guard !Task.isCancelled else { return }
            phase = .done
        } catch is CancellationError {
            phase = .idle
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    private static var listedEntries: [HFFileEntry] = []
    private static func allFilesComplete() -> Bool {
        guard !listedEntries.isEmpty else { return false }
        return listedEntries.allSatisfy { entry in
            let size = (try? FileManager.default.attributesOfItem(atPath: SeedVR2Model.directory + "/" + entry.local)[.size] as? Int64) ?? -1
            return size == entry.size
        }
    }

    /// Returns whether any file is fetched or resumed (not at its listed
    /// size here).
    private func download() async throws -> Bool {
        let wanted = Set(SeedVR2Model.downloadedFiles)
        let listed = try await ModelDownloader.fetchEntries(repo: SeedVR2Model.repo, subpath: "", revision: SeedVR2Model.revision)
        let entries = listed.filter { wanted.contains($0.path) }
        let missing = SeedVR2Model.requiredFiles.filter { name in !entries.contains { $0.path == name } }
        guard missing.isEmpty else {
            throw ModelDownloadError.listingFailed(
                String(localized: "\(SeedVR2Model.repo) (revision \(SeedVR2Model.revisionShort)) does not have the files needed (\(missing.joined(separator: ", ")))"))
        }
        try SeedVR2Model.checkListing(entries)
        Self.listedEntries = entries
        try Task.checkCancellation()
        // What the downloader will fetch (it skips a file at its listed
        // size): the record no longer vouches for those.
        let fetching = entries.filter { SeedVR2Model.fileSize($0.local) != $0.size }
        try SwiftVRModel.forgetProvenance(of: fetching.map(\.path),
                                          recordPath: SeedVR2Model.directory + "/" + SeedVR2Model.provenanceFile)
        downloader.use(entries)
        downloader.startDownload(destination: SeedVR2Model.directory)
        phase = .downloading
        for await state in downloader.$state.values {
            switch state {
            case .completed: return !fetching.isEmpty
            case .failed(let message): throw ModelDownloadError.listingFailed(message)
            case .ready, .idle:
                if phase == .downloading { throw CancellationError() }
                return !fetching.isEmpty
            default: continue
            }
        }
        return !fetching.isEmpty
    }
}

/// Set up the SeedVR2 model: the license notice, the download, the check
/// against the pinned revision, and what is installed.
struct SeedVR2SetupView: View {
    var busy = false
    var close: () -> Void

    @ObservedObject private var setup = SeedVR2Setup.shared
    @ObservedObject private var downloader = SeedVR2Setup.shared.downloader
    @Environment(\.colorScheme) private var colorScheme
    @State private var agreed = SeedVR2Model.licenseAcceptedAt != nil
    @State private var confirmingRemoval = false
    @State private var removalError: String?
    @State private var version = 0

    private var palette: H3Palette { H3Palette(colorScheme) }
    private var installed: Bool { _ = version; _ = setup.phase; return SeedVR2Model.weightsPresent }
    private var verified: Bool { _ = version; _ = setup.phase; return SeedVR2Model.verified }

    private func gigabytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: H3Spacing.md) {
            Text("Set up the SeedVR2 model").font(.headline)
            Text("Downloads the weights of SeedVR2-3B (ByteDance Seed’s one-step diffusion super-resolution model) from \(SeedVR2Model.repo) on Hugging Face (the 8-bit MLX export, revision \(SeedVR2Model.revisionShort), \(SeedVR2Model.revisionDate)) and checks each file’s SHA-256 against that revision’s record. No conversion: about \(gigabytes(SeedVR2Model.approximateDownloadBytes)) goes to “\(SeedVR2Model.directory)”. Enlarging uses about \(gigabytes(SeedVR2Model.approximateResidentBytes)) of GPU memory.")
                .font(.caption).foregroundStyle(palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            licenseNotice
            Toggle(isOn: $agreed) {
                Text("I have read the notice above and will use the weights under the terms of the Apache License 2.0")
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .disabled(setup.isBusy)
            Divider()
            statusRows
            progressView
            if let removalError {
                Text(removalError).font(.caption).foregroundStyle(palette.errorColor)
            }
            Spacer(minLength: 0)
            footer
        }
        .padding(H3Spacing.lg)
        .frame(width: 620, height: 560)
        .background(palette.canvas)
        .alert("Delete the SeedVR2 model", isPresented: $confirmingRemoval) {
            Button("Delete", role: .destructive) { remove() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Deletes the downloaded weights (\(gigabytes(SeedVR2Model.bytesOnDisk())) in all). Using SeedVR2 again needs another download.")
        }
    }

    private var licenseNotice: some View {
        HStack(alignment: .top, spacing: H3Spacing.sm) {
            Image(systemName: "doc.text.magnifyingglass").foregroundStyle(palette.accent)
            VStack(alignment: .leading, spacing: 4) {
                Text("SeedVR2-3B is a model ByteDance Seed released under the Apache License 2.0. The revision downloaded here is those weights converted to MLX’s 8-bit format (mlx-community; its model card declares apache-2.0): a format conversion, not a different model. The app fetches only this revision, confirms by SHA-256 that the files match the record, and saves the original repository’s Apache License 2.0 text beside the weights. The Apache License 2.0 has conditions such as keeping the copyright notice and the license text, and stating changes. Which conditions apply to your use is for you (with an expert if needed) to judge.")
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: H3Spacing.md) {
                    Link("README with the declaration (that version)", destination: SeedVR2Model.declarationURL)
                    Link("Apache License 2.0 text", destination: SeedVR2Model.apacheLicenseURL)
                }
                .font(.caption)
                HStack(spacing: H3Spacing.md) {
                    Link("Original model (ByteDance Seed)", destination: SeedVR2Model.upstreamURL)
                    Link("Source (Hugging Face)", destination: SeedVR2Model.repoURL)
                }
                .font(.caption)
            }
        }
        .padding(H3Spacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
    }

    private var verificationText: String {
        if verified, let record = SeedVR2Model.provenance {
            return String(localized: "SHA-256 matches that version's record (checked \(record.verifiedAt.formatted(date: .numeric, time: .shortened)))")
        }
        if installed {
            return String(localized: "Not checked yet (\"Check against source\" does it)")
        }
        return String(localized: "Not yet")
    }

    private var statusRows: some View {
        Grid(alignment: .leading, horizontalSpacing: H3Spacing.md, verticalSpacing: 6) {
            GridRow {
                Text("Source").font(.caption).foregroundStyle(palette.textSecondary)
                Text("\(SeedVR2Model.repo) revision \(SeedVR2Model.revisionShort) (\(SeedVR2Model.revisionDate); README declares: Apache License 2.0)").font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
            GridRow {
                Text("Weights").font(.caption).foregroundStyle(palette.textSecondary)
                Text(installed ? String(localized: "Downloaded") : String(localized: "Not yet")).font(.caption)
            }
            GridRow {
                Text("Check").font(.caption).foregroundStyle(palette.textSecondary)
                Text(verificationText).font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
            GridRow {
                Text("Disk use").font(.caption).foregroundStyle(palette.textSecondary)
                Text(verbatim: gigabytes({ _ = version; return SeedVR2Model.bytesOnDisk() }())).font(.caption)
            }
            if let accepted = SeedVR2Model.licenseAcceptedAt {
                GridRow {
                    Text("Licenses").font(.caption).foregroundStyle(palette.textSecondary)
                    Text("Notice confirmed on \(accepted.formatted(date: .numeric, time: .shortened))").font(.caption)
                }
            }
        }
    }

    @ViewBuilder private var progressView: some View {
        switch setup.phase {
        case .listing:
            HStack {
                ProgressView().controlSize(.small)
                Text("Checking the file list…").font(.caption).foregroundStyle(palette.textSecondary)
            }
        case .downloading:
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: Double(downloader.downloadedBytes), total: Double(max(downloader.totalBytes, 1)))
                Text(verbatim: "\(gigabytes(downloader.downloadedBytes)) / \(gigabytes(downloader.totalBytes))"
                     + (downloader.bytesPerSecond > 0 ? "  \(gigabytes(Int64(downloader.bytesPerSecond)))/s" : ""))
                    .font(.caption).foregroundStyle(palette.textSecondary).monospacedDigit()
                Text("The download keeps going when this window is closed. If it is stopped, it resumes next time.")
                    .font(.caption).foregroundStyle(palette.textSecondary)
            }
        case .verifying(let done, let total):
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: Double(done), total: Double(max(total, 1)))
                Text("Checking the files' SHA-256 (\(gigabytes(done)) / \(gigabytes(total)))…")
                    .font(.caption).foregroundStyle(palette.textSecondary).monospacedDigit()
            }
        case .failed(let message):
            Text(message).font(.caption).foregroundStyle(palette.errorColor)
                .fixedSize(horizontal: false, vertical: true)
        case .done:
            Text("SeedVR2 is ready. Choose it in “Enlarge video”.")
                .font(.caption).foregroundStyle(palette.textSecondary)
        case .idle:
            if !installed {
                let space = downloadSpaceCheck(needed: SeedVR2Model.approximateDownloadBytes, destination: SeedVR2Model.directory)
                Text(space.text).font(.caption)
                    .foregroundStyle(space.fits ? palette.textSecondary : palette.errorColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if busy {
                Text("The download can run during a generation; enlarging waits until it finishes.")
                    .font(.caption).foregroundStyle(palette.textSecondary)
            }
        }
    }

    private var footer: some View {
        HStack {
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: SeedVR2Model.directory)])
            }
            .disabled(!FileManager.default.fileExists(atPath: SeedVR2Model.directory))
            Button("Delete All…") { confirmingRemoval = true }
                .disabled(setup.isBusy || !FileManager.default.fileExists(atPath: SeedVR2Model.directory))
            Spacer()
            Button("Close") { close() }
                .keyboardShortcut(.cancelAction)
            if setup.isBusy {
                Button("Cancel") { setup.cancel() }
            } else if !installed {
                Button("Download") { setup.start() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!agreed)
            } else if !verified {
                Button("Check against source") { setup.start() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!agreed)
                    .help("Compares the SHA-256 of the files here with that revision’s record and writes the result into the model folder")
            }
        }
    }

    private func remove() {
        do {
            try SeedVR2Model.removeAll()
            removalError = nil
        } catch {
            removalError = String(localized: "Could not delete it (details: \(error.localizedDescription))")
        }
        version += 1
    }
}

/// SeedVR2 as the upscalers see its model (UpscalerModel): the model manager's
/// row, the sheet's button and GET /api/upscalers read it here.
final class SeedVR2Kit: UpscalerModel {
    static let shared = SeedVR2Kit()
    let id = "seedVR2"
    var title: String { VideoUpscaler.seedVR2.label }
    var directory: String { SeedVR2Model.directory }
    var isReady: Bool { VideoUpscaler.seedVR2.isAvailable }
    @MainActor var isBusy: Bool { SeedVR2Setup.shared.isBusy }
    @MainActor var phaseText: String { SeedVR2Setup.shared.phase.apiText }
    @MainActor var phaseChanged: AnyPublisher<Void, Never> {
        SeedVR2Setup.shared.$phase.dropFirst().map { _ in () }.receive(on: DispatchQueue.main).eraseToAnyPublisher()
    }

    @MainActor var statusText: String {
        if SeedVR2Setup.shared.isBusy {
            return String(localized: "Setting up (\(SeedVR2Setup.shared.phase.apiText))")
        }
        if VideoUpscaler.seedVR2.isAvailable {
            let size = ByteCountFormatter.string(fromByteCount: SeedVR2Model.bytesOnDisk(), countStyle: .file)
            let check = SeedVR2Model.verified ? "" : String(localized: ". Not yet checked against its source (from \"Manage…\")")
            return String(localized: "Ready (\(size))") + check
        }
        return String(localized: "Not installed yet. About 4.7 GB to download (no conversion).")
    }


    @MainActor var apiFields: [String: Any] {
        var item: [String: Any] = [:]
            item["model_directory"] = SeedVR2Model.directory
            item["model_installed"] = SeedVR2Model.weightsPresent
            item["license_accepted"] = SeedVR2Model.licenseAcceptedAt != nil
            item["setup"] = SeedVR2Setup.shared.phase.apiText
            item["revision"] = SeedVR2Model.revision
            item["declared_license"] = SeedVR2Model.declaredLicense
            item["verified"] = SeedVR2Model.verified
            item["verified_at"] = SeedVR2Model.verified
                ? SeedVR2Model.provenance.map { ISO8601DateFormatter().string(from: $0.verifiedAt) } as Any
                : NSNull()
        return item
    }

    @MainActor func setupView(busy: Bool, close: @escaping () -> Void) -> AnyView {
        AnyView(SeedVR2SetupView(busy: busy, close: close))
    }
}
