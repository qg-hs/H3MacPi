import Combine
import AppKit
import H3Engine
import H3Upscale
import SwiftUI

/// The SwiftVR model on this Mac (VideoUpscaler.swiftVRModelDirectory):
/// the files Hugging Face serves at the pinned revision, which of them are
/// here, whether they were checked against that revision, and the .h3vc
/// cache the engine runs from (UPSCALE_PLAN §6.3, §7, appendix A.5).
///
/// None of the weights are bundled: the user downloads them here after
/// reading the license notice, and the app converts them for this Mac's
/// GPU. The download is pinned to the last revision of H-oliday/SwiftVR
/// whose README declared the weights under the Apache License 2.0
/// (2026-09-24). The repository moved new versions to the "SwiftVR Research
/// License" on 2026-10-10; that license's section 14 ("Historical
/// Releases") leaves versions previously released under the Apache License
/// 2.0 under it, and the three weight files are the same LFS objects at
/// both revisions. After the download the SHA-256 of every file is compared
/// with that revision's object ids and the result is written beside the
/// weights (H3VSR_PROVENANCE.json). The app shows the facts and the
/// license texts; which conditions apply to a use is the user's judgement.
enum SwiftVRModel {
    static let repo = "H-oliday/SwiftVR"
    /// The pinned revision (see above) and what its README declares.
    static let revision = "5e89ae51d17b564b40cb14029002b48a83c2ff50"
    static var revisionShort: String { String(revision.prefix(8)) }
    static let revisionDate = "2026-09-24"
    static let declaredLicense = "Apache-2.0"
    /// When the repository switched new versions to the Research License.
    static let researchLicenseDate = "2026-10-10"

    static let repoURL = URL(string: "https://huggingface.co/H-oliday/SwiftVR/tree/\(revision)")!
    /// The README of the pinned revision: `license: apache-2.0` in its
    /// front matter and "SwiftVR is released under the Apache License 2.0"
    /// in its License section.
    static let declarationURL = URL(string: "https://huggingface.co/H-oliday/SwiftVR/blob/\(revision)/README.md")!
    static let apacheLicenseURL = URL(string: "https://www.apache.org/licenses/LICENSE-2.0")!
    /// The current repository's license (the Research License, whose
    /// section 14 covers the earlier Apache-2.0 releases).
    static let currentLicenseURL = URL(string: "https://huggingface.co/H-oliday/SwiftVR/blob/main/LICENSE")!
    /// The Apache License 2.0 text that README points to (the GitHub
    /// repository's LICENSE, pinned to its commit); the Hugging Face
    /// revision has no LICENSE file of its own. Saved beside the weights
    /// as LICENSE, after its hash is checked.
    static let licenseTextURL = URL(string: "https://raw.githubusercontent.com/H-oliday/SwiftVR/6f54009b0f901ef72d03312b1de39eb2ac1f4939/LICENSE")!
    static let licenseTextSHA256 = "3c4b06673cfcd41f8967e42630b86457fabceedb2d8521f81b9396430af349f1"
    static let licenseFile = "LICENSE"

    /// The 20 GB F32 transformer weights: only converting reads them, so
    /// they can be removed once converted (h3_vsr_remove_original_weights).
    static let transformerWeights = "transformer/diffusion_pytorch_model.safetensors"
    /// What converting reads (h3_vsr_inspect_dir / h3_vsr_build_cache).
    static let requiredFiles = ["transformer/config.json", transformerWeights,
                                "reae.safetensors", "prompt_embedding.safetensors"]
    /// Kept beside them: the model card of that revision, which carries the
    /// license declaration.
    static let downloadedFiles = requiredFiles + ["README.md"]
    /// SHA-256 of each downloaded file at the pinned revision: the LFS
    /// object ids Hugging Face lists for the weights, computed for the two
    /// small files kept in git (UPSCALE_PLAN appendix A.5). Checked against
    /// the listing before the download and against the files after it.
    static let expectedSHA256: [String: String] = [
        "transformer/config.json": "dc00d9866e72cf77db6b531aaa33be4dc7148fef9338442bd0ae9181f7075e9b",
        transformerWeights: "f7ade5b8f7f4ff8b4e26a581772ebe5bcfb6a619ece2dd3483c5395c2d7e1a31",
        "reae.safetensors": "c915205d1833677b6887e2fdf675499d3fc781af0c644c99330f7d22fd855514",
        "prompt_embedding.safetensors": "cc4cf7b9aa9def4026bb5952b8aaec846ffc83eee43cafff0d3796b7e9fdf922",
        "README.md": "e27e571c31a3370a22b9abf797a93f1783cdf044b928a1f3a03460d9381c91b0",
    ]
    /// The listing of that revision (fixed: the revision is).
    static let approximateDownloadBytes: Int64 = 20_167_245_000
    /// The converted cache: int8 row-quantized on tensor hardware (M5),
    /// else BF16 (UPSCALE_PLAN §6.3).
    static let approximateCacheBytesInt8: Int64 = 4_600_000_000
    static let approximateCacheBytesBF16: Int64 = 8_900_000_000

    static var directory: String { VideoUpscaler.swiftVRModelDirectory }

    static var weightsPresent: Bool {
        requiredFiles.allSatisfy { FileManager.default.fileExists(atPath: directory + "/" + $0) }
    }

    /// The transformer weights were removed after conversion (the engine's
    /// record of them is here, the file is not).
    static var originalRemoved: Bool {
        !FileManager.default.fileExists(atPath: directory + "/" + transformerWeights)
            && FileManager.default.fileExists(atPath: directory + "/transformer/H3VSR_REMOVED")
    }

    static func fileSize(_ relativePath: String) -> Int64? {
 (try? FileManager.default.attributesOfItem(atPath: directory + "/" + relativePath)[.size]) as? Int64
    }

    /// Bytes of the transformer weights when they are here.
    static var originalBytes: Int64? { fileSize(transformerWeights) }

    /// Whether the original weights can be removed now: here, and a
    /// converted cache runs without them.
    static var originalRemovable: Bool { weightsPresent && cachePath != nil }

    /// The setup's option: remove the original weights once converted.
    static let removeOriginalAfterConversionKey = "H3MacPi.swiftVRRemoveOriginalAfterConversion"

    /// Deletes the transformer weights, keeping the converted cache usable.
    /// Returns the bytes freed.
    @discardableResult
    static func removeOriginalWeights() throws -> Int64 {
        Int64(try H3VideoSuperResolver.removeOriginalWeights(modelDirectory: directory))
    }

    /// The cache this Mac can run from, when the weights are converted.
    static var cachePath: String? { VideoUpscaler.swiftVRCachePath }

    /// Whether this GPU takes the int8 path (tensor hardware), from the
    /// installed model when there is one, else from Metal directly.
    static var usesInt8: Bool {
        if let info = try? H3VideoSuperResolver.inspect(modelDirectory: directory) { return info.int8Supported }
        return H3VideoSuperResolver.int8Supported
    }

    /// Where the cache for this Mac goes.
    static var targetCachePath: String {
        H3VideoSuperResolver.cachePath(modelDirectory: directory, int8: usesInt8)
    }

    static var approximateCacheBytes: Int64 { usesInt8 ? approximateCacheBytesInt8 : approximateCacheBytesBF16 }

    private static let licenseAcceptedKey = "H3MacPi.swiftVRLicenseAcceptedAt"

    /// When the user confirmed the license notice here (nil: not yet).
    static var licenseAcceptedAt: Date? {
        get { UserDefaults.standard.object(forKey: licenseAcceptedKey) as? Date }
        set { UserDefaults.standard.set(newValue, forKey: licenseAcceptedKey) }
    }

    // MARK: Provenance record

    /// Written beside the weights once their hashes were checked: which
    /// repository revision they are, what it declared, and each file's
    /// SHA-256 and size. Read back by the setup sheet and GET /api/upscalers;
    /// the engine never reads it.
    static let provenanceFile = "H3VSR_PROVENANCE.json"

    struct ProvenanceEntry: Codable, Equatable {
        var sha256: String
        var bytes: Int64
    }

    struct Provenance: Codable, Equatable {
        var repo: String
        var revision: String
        var revisionDate: String
        var declaredLicense: String
        var declaration: String
        var licenseText: String
        var files: [String: ProvenanceEntry]
        var verifiedAt: Date
        var note: String
    }

    static var provenance: Provenance? {
        guard let data = FileManager.default.contents(atPath: directory + "/" + provenanceFile) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(Provenance.self, from: data)
    }

    /// Takes these keys out of the provenance record at `recordPath` (the
    /// three models' records share this form) before their files are
    /// downloaded again: the record vouches only for the bytes it hashed,
    /// and a file fetched anew at the same size would otherwise pass as
    /// checked. The next check hashes it and records it again.
    static func forgetProvenance(of keys: [String], recordPath: String) throws {
        guard !keys.isEmpty, let data = FileManager.default.contents(atPath: recordPath) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        // A record that does not decode vouches for nothing already.
        guard var record = try? decoder.decode(Provenance.self, from: data) else { return }
        let before = record.files.count
        for key in keys { record.files[key] = nil }
        guard record.files.count != before else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(record).write(to: URL(fileURLWithPath: recordPath), options: .atomic)
    }

    /// Whether the files here are recorded as checked against the pinned
    /// revision: a record for this revision with the expected hashes, and
    /// every required file still at its recorded size (or the transformer
    /// weights gone after conversion, with the record kept).
    static var verified: Bool {
        guard let record = provenance, record.revision == revision else { return false }
        for name in requiredFiles {
            guard let entry = record.files[name], entry.sha256 == expectedSHA256[name] else { return false }
            if let size = fileSize(name) {
                if size != entry.bytes { return false }
            } else if !(name == transformerWeights && originalRemoved) {
                return false
            }
        }
        return true
    }

    enum VerificationError: LocalizedError {
        case listing(file: String, listed: String, expected: String)
        case mismatch(file: String, expected: String, actual: String)
        case licenseText(String)

        var errorDescription: String? {
            switch self {
            case .listing(let file, let listed, let expected):
                return String(localized: "The SHA-256 of \"\(file)\" in the publisher's listing (\(String(listed.prefix(16)))…) does not match the record of the version declared under the Apache License 2.0 (\(String(expected.prefix(16)))…). Nothing was downloaded.")
            case .mismatch(let file, let expected, let actual):
                return String(localized: "The SHA-256 of \"\(file)\" (\(String(actual.prefix(16)))…) does not match the record of the version declared under the Apache License 2.0 (\(String(expected.prefix(16)))…). The file was deleted; download it again.")
            case .licenseText(let message):
                return String(localized: "Could not fetch the license text (Apache License 2.0) (details: \(message))")
            }
        }
    }

    /// Checks the listing's object ids against the pinned ones before any
    /// byte is downloaded (a typo here, or a repository whose revision no
    /// longer serves these objects, stops the setup at once).
    static func checkListing(_ entries: [HFFileEntry]) throws {
        for entry in entries {
            guard let listed = entry.sha256, let expected = expectedSHA256[entry.path] else { continue }
            if listed != expected { throw VerificationError.listing(file: entry.path, listed: listed, expected: expected) }
        }
    }

    /// Hashes every downloaded file and compares it with the pinned
    /// revision's; fetches the Apache License 2.0 text when it is not here
    /// yet; then writes the provenance record. A file whose hash differs is
    /// deleted (the resumable download treats a file at the expected size
    /// as complete, so it could never be mended otherwise) and named in the
    /// error. `progress` gets (bytes hashed, bytes to hash).
    static func verify(progress: @escaping @Sendable (Int64, Int64) -> Void) async throws {
        let directory = self.directory
        let files = downloadedFiles.filter { FileManager.default.fileExists(atPath: directory + "/" + $0) }
        let total = files.reduce(Int64(0)) { $0 + (fileSize($1) ?? 0) }
        var done: Int64 = 0
        var record: [String: ProvenanceEntry] = [:]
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
                throw VerificationError.mismatch(file: name, expected: expected, actual: actual)
            }
            record[name] = ProvenanceEntry(sha256: actual, bytes: fileSize(name) ?? 0)
        }
        try await fetchLicenseText()
        let provenance = Provenance(
            repo: repo, revision: revision, revisionDate: revisionDate, declaredLicense: declaredLicense,
            declaration: "README.md of this revision: front matter `license: apache-2.0`, section License",
            licenseText: licenseFile, files: record, verifiedAt: Date(),
            note: "SwiftVR Research License 1.0 (effective \(researchLicenseDate)), section 14 Historical Releases: model versions previously released under the Apache License 2.0 remain subject to it. The weight files are the same LFS objects at that revision and at the current one.")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(provenance).write(to: URL(fileURLWithPath: directory + "/" + provenanceFile), options: .atomic)
    }

    /// The Apache License 2.0 text beside the weights, checked by hash;
    /// replaces a LICENSE of another version (an earlier setup saved the
    /// current repository's Research License there).
    private static func fetchLicenseText() async throws {
        let path = directory + "/" + licenseFile
        if let data = FileManager.default.contents(atPath: path), FileHash.sha256(of: data) == licenseTextSHA256 { return }
        do {
            let (data, response) = try await URLSession.shared.data(from: licenseTextURL)
            guard let http = response as? HTTPURLResponse, (200 ..< 300).contains(http.statusCode) else {
                throw VerificationError.licenseText("HTTP \((response as? HTTPURLResponse)?.statusCode ?? -1)")
            }
            guard FileHash.sha256(of: data) == licenseTextSHA256 else {
                throw VerificationError.licenseText(String(localized: "the fetched text's SHA-256 does not match the record"))
            }
            try data.write(to: URL(fileURLWithPath: path), options: .atomic)
        } catch let error as VerificationError {
            throw error
        } catch {
            throw VerificationError.licenseText(error.localizedDescription)
        }
    }

    /// Bytes of the files under the model folder (weights and caches).
    static func bytesOnDisk() -> Int64 {
        guard let enumerator = FileManager.default.enumerator(atPath: directory) else { return 0 }
        var total: Int64 = 0
        for case let item as String in enumerator {
            total += (try? FileManager.default.attributesOfItem(atPath: directory + "/" + item)[.size] as? Int64) ?? 0
        }
        return total
    }

    /// Removes the whole model folder (weights, license text and caches).
    static func removeAll() throws {
        try FileManager.default.removeItem(atPath: directory)
    }
}

/// Downloads, checks and converts the SwiftVR model: one for the whole app,
/// so a download keeps going when the sheet showing it closes. The weights
/// go to SwiftVRModel.directory through ModelDownloader (resumable, pinned
/// to SwiftVRModel.revision), their hashes are compared with that
/// revision's (SwiftVRModel.verify), then the engine writes the .h3vc cache
/// there (H3VideoSuperResolver.buildCache).
@MainActor
final class SwiftVRSetup: ObservableObject {
    static let shared = SwiftVRSetup()

    enum Phase: Equatable {
        case idle
        case listing
        case downloading
        case verifying(done: Int64, total: Int64)
        case converting(done: Int, total: Int)
        case failed(String)
        case done

        /// For GET /api/upscalers.
        var apiText: String {
            switch self {
            case .idle: return "idle"
            case .listing: return "listing"
            case .downloading: return "downloading"
            case .verifying: return "verifying"
            case .converting(let done, let total): return "converting \(done)/\(total)"
            case .failed(let message): return "failed: \(message)"
            case .done: return "done"
            }
        }
    }

    @Published private(set) var phase: Phase = .idle
    /// Why removing the original weights after the conversion failed (the
    /// conversion itself succeeded).
    @Published private(set) var removalNote: String?
    let downloader = ModelDownloader()
    private var task: Task<Void, Never>?

    var isBusy: Bool {
        switch phase {
        case .listing, .downloading, .verifying, .converting: return true
        default: return false
        }
    }

    /// Lists the pinned revision, downloads what is missing, checks the
    /// files against it and converts the weights for this Mac; each step
    /// is skipped when already done. Records the license confirmation first.
    func start() {
        guard !isBusy else { return }
        SwiftVRModel.licenseAcceptedAt = SwiftVRModel.licenseAcceptedAt ?? Date()
        phase = .listing
        task = Task { await run() }
    }

    /// Stops the download (it resumes next time), the check or the
    /// conversion (its partial cache is removed).
    func cancel() {
        task?.cancel()
        downloader.cancel()
        if isBusy { phase = .idle }
    }

    private func run() async {
        do {
            // Files fetched in this run are hashed whatever the record says.
            var fetched = false
            if !SwiftVRModel.weightsPresent || !Self.allFilesComplete() {
                fetched = try await download()
            }
            guard !Task.isCancelled else { return }
            if (fetched || !SwiftVRModel.verified) && SwiftVRModel.weightsPresent {
                phase = .verifying(done: 0, total: 0)
                try await SwiftVRModel.verify { done, total in
                    Task { @MainActor in
                        if case .verifying = self.phase { self.phase = .verifying(done: done, total: total) }
                    }
                }
            }
            guard !Task.isCancelled else { return }
            let converted = try await convert()
            guard !Task.isCancelled else { return }
            removalNote = nil
            if converted, UserDefaults.standard.bool(forKey: SwiftVRModel.removeOriginalAfterConversionKey),
               SwiftVRModel.originalRemovable {
                do {
                    try SwiftVRModel.removeOriginalWeights()
                } catch {
                    removalNote = String(localized: "The conversion finished, but the original weights could not be deleted (details: \(error.localizedDescription))")
                }
            }
            phase = .done
        } catch is CancellationError {
            phase = .idle
        } catch H3VSRError.cancelled {
            phase = .idle
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    /// Whether every downloaded file is here at its listed size (nil when
    /// the listing is not known yet: false is assumed then).
    private static var listedEntries: [HFFileEntry] = []
    private static func allFilesComplete() -> Bool {
        guard !listedEntries.isEmpty else { return false }
        return listedEntries.allSatisfy { entry in
            let size = (try? FileManager.default.attributesOfItem(atPath: SwiftVRModel.directory + "/" + entry.local)[.size] as? Int64) ?? -1
            return size == entry.size
        }
    }

    /// Returns whether any file is fetched or resumed (not at its listed
    /// size here).
    private func download() async throws -> Bool {
        let wanted = Set(SwiftVRModel.downloadedFiles)
        let listed = try await ModelDownloader.fetchEntries(repo: SwiftVRModel.repo, subpath: "", revision: SwiftVRModel.revision)
        let entries = listed.filter { wanted.contains($0.path) }
        let missing = SwiftVRModel.requiredFiles.filter { name in !entries.contains { $0.path == name } }
        guard missing.isEmpty else {
            throw ModelDownloadError.listingFailed(
                String(localized: "\(SwiftVRModel.repo) (revision \(SwiftVRModel.revisionShort)) does not have the files needed (\(missing.joined(separator: ", ")))"))
        }
        try SwiftVRModel.checkListing(entries)
        Self.listedEntries = entries
        try Task.checkCancellation()
        // What the downloader will fetch (it skips a file at its listed
        // size): the record no longer vouches for those.
        let fetching = entries.filter { SwiftVRModel.fileSize($0.local) != $0.size }
        try SwiftVRModel.forgetProvenance(of: fetching.map(\.path),
                                          recordPath: SwiftVRModel.directory + "/" + SwiftVRModel.provenanceFile)
        downloader.use(entries)
        downloader.startDownload(destination: SwiftVRModel.directory)
        phase = .downloading
        // The downloader runs its own task; wait for it to settle.
        for await state in downloader.$state.values {
            switch state {
            case .completed: return !fetching.isEmpty
            case .failed(let message): throw ModelDownloadError.listingFailed(message)
            case .ready, .idle:
                // Stopped (cancel()) before it finished.
                if phase == .downloading { throw CancellationError() }
                return !fetching.isEmpty
            default: continue
            }
        }
        return !fetching.isEmpty
    }

    /// Returns whether a conversion ran (false: a matching cache was here).
    private func convert() async throws -> Bool {
        let output = SwiftVRModel.targetCachePath
        if FileManager.default.fileExists(atPath: output),
           H3VideoSuperResolver.cacheMatches(path: output, modelDirectory: SwiftVRModel.directory) {
            return false
        }
        phase = .converting(done: 0, total: 0)
        for try await progress in H3VideoSuperResolver.buildCache(modelDirectory: SwiftVRModel.directory,
                                                                 outputPath: output, int8: SwiftVRModel.usesInt8) {
            phase = .converting(done: progress.completed, total: progress.total)
        }
        return true
    }
}

/// Set up the model: the license notice, the download, the check against the
/// pinned revision, the conversion, and what is installed. Shown by the
/// Enlarge sheet and the model manager.
struct SwiftVRSetupView: View {
    /// A generation (or cache build) is running: the conversion waits.
    var busy = false
    var close: () -> Void

    @ObservedObject private var setup = SwiftVRSetup.shared
    @ObservedObject private var downloader = SwiftVRSetup.shared.downloader
    @Environment(\.colorScheme) private var colorScheme
    @State private var agreed = SwiftVRModel.licenseAcceptedAt != nil
    @State private var confirmingRemoval = false
    @State private var confirmingOriginalRemoval = false
    @AppStorage(SwiftVRModel.removeOriginalAfterConversionKey) private var removeOriginalAfterConversion = false
    @State private var removalError: String?
    /// Bumped after a removal so the installed state is read again.
    @State private var version = 0

    private var palette: H3Palette { H3Palette(colorScheme) }

    private var installed: Bool { _ = version; return SwiftVRModel.weightsPresent }
    private var originalRemoved: Bool { _ = version; return SwiftVRModel.originalRemoved }
    private var converted: Bool { _ = version; return SwiftVRModel.cachePath != nil }
    private var verified: Bool { _ = version; _ = setup.phase; return SwiftVRModel.verified }

    private func gigabytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: H3Spacing.md) {
            Text("Set up the SwiftVR model").font(.headline)
            Text("Downloads the weights of SwiftVR (a one-step video super-resolution model based on Wan2.2) from the version of its Hugging Face publisher (\(SwiftVRModel.repo)) whose README declared them under the Apache License 2.0 (revision \(SwiftVRModel.revisionShort), \(SwiftVRModel.revisionDate)), checks each file's SHA-256 against that revision's record, and converts them for this Mac's GPU. The weights are about \(gigabytes(SwiftVRModel.approximateDownloadBytes)) and the converted cache about \(gigabytes(SwiftVRModel.approximateCacheBytes)) (\(SwiftVRModel.usesInt8 ? "int8" : "BF16")); both go in \"\(SwiftVRModel.directory)\".")
                .font(.caption).foregroundStyle(palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            licenseNotice
            Toggle(isOn: $agreed) {
                Text("I have read the notice above and will use the model under the terms of the Apache License 2.0 that applies to the version fetched")
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .disabled(setup.isBusy)
            if !converted {
                Toggle(isOn: $removeOriginalAfterConversion) {
                    Text("Delete the original weights (about \(gigabytes(SwiftVRModel.approximateDownloadBytes))) once converted")
                        .font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .disabled(setup.isBusy)
            }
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
        .frame(width: 620, height: 640)
        .background(palette.canvas)
        .alert("Delete the SwiftVR model", isPresented: $confirmingRemoval) {
            Button("Delete", role: .destructive) { remove() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Deletes the downloaded weights and the converted cache (\(gigabytes(SwiftVRModel.bytesOnDisk())) in all). To use SwiftVR again, download and convert them again.")
        }
        .alert("Delete Original Weights", isPresented: $confirmingOriginalRemoval) {
            Button("Delete", role: .destructive) { removeOriginal() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Deletes the downloaded original weights (\(gigabytes(SwiftVRModel.originalBytes ?? SwiftVRModel.approximateDownloadBytes))) and keeps only the cache converted for this Mac. SwiftVR keeps working. Converting again, for example when an app update changes the cache format, needs a new download.")
        }
    }

    private var licenseNotice: some View {
        HStack(alignment: .top, spacing: H3Spacing.sm) {
            Image(systemName: "doc.text.magnifyingglass").foregroundStyle(palette.accent)
            VStack(alignment: .leading, spacing: 4) {
                Text("The README of the version downloaded declares SwiftVR's weights released under the Apache License 2.0 (the code is Apache License 2.0 too). On 2026-10-10 the publisher moved new versions to the \"SwiftVR Research License\" (research, non-commercial); its section 14 states that versions previously released under the Apache License 2.0 remain under it. This app fetches only that earlier version and confirms by SHA-256 that the files are the same. The Apache License 2.0 has conditions of its own, among them keeping the copyright notice and the license text and marking changes. Which conditions apply to your use is for you (and, if needed, a professional) to judge.")
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                // Two rows: four links do not fit one line of the sheet.
                HStack(spacing: H3Spacing.md) {
                    Link("README with the declaration (that version)", destination: SwiftVRModel.declarationURL)
                    Link("Apache License 2.0 text", destination: SwiftVRModel.apacheLicenseURL)
                }
                .font(.caption)
                HStack(spacing: H3Spacing.md) {
                    Link("Current SwiftVR Research License (section 14)", destination: SwiftVRModel.currentLicenseURL)
                    Link("Source (Hugging Face)", destination: SwiftVRModel.repoURL)
                }
                .font(.caption)
            }
        }
        .padding(H3Spacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
    }

    private var verificationText: String {
        if verified, let record = SwiftVRModel.provenance {
            return String(localized: "SHA-256 matches that version's record (checked \(record.verifiedAt.formatted(date: .numeric, time: .shortened)))")
        }
        if originalRemoved && !installed {
            return String(localized: "Cannot be checked (the original weights were deleted and there is no record of a check)")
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
                Text("\(SwiftVRModel.repo) revision \(SwiftVRModel.revisionShort) (\(SwiftVRModel.revisionDate); README declares: Apache License 2.0)").font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
            GridRow {
                Text("Weights").font(.caption).foregroundStyle(palette.textSecondary)
                Text(installed ? String(localized: "Downloaded")
                     : originalRemoved ? String(localized: "Deleted after conversion (converting again downloads them again)")
                     : String(localized: "Not yet")).font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
            GridRow {
                Text("Check").font(.caption).foregroundStyle(palette.textSecondary)
                Text(verificationText).font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
            GridRow {
                Text("Conversion").font(.caption).foregroundStyle(palette.textSecondary)
                Text(converted
                     ? String(localized: "Converted for this Mac (\(SwiftVRModel.usesInt8 ? "int8" : "BF16"))")
                     : String(localized: "Not converted yet")).font(.caption)
            }
            GridRow {
                Text("Disk use").font(.caption).foregroundStyle(palette.textSecondary)
                Text(verbatim: gigabytes({ _ = version; return SwiftVRModel.bytesOnDisk() }())).font(.caption)
            }
            if let accepted = SwiftVRModel.licenseAcceptedAt {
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
        case .converting(let done, let total):
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: Double(done), total: Double(max(total, 1)))
                Text(total > 0
                     ? String(localized: "Converting for this Mac (\(done)/\(total))…")
                     : String(localized: "Converting for this Mac…"))
                    .font(.caption).foregroundStyle(palette.textSecondary)
            }
        case .failed(let message):
            Text(message).font(.caption).foregroundStyle(palette.errorColor)
                .fixedSize(horizontal: false, vertical: true)
        case .done:
            Text("SwiftVR is ready. Choose it in \"Enlarge video\".")
                .font(.caption).foregroundStyle(palette.textSecondary)
            if let note = setup.removalNote {
                Text(note).font(.caption).foregroundStyle(palette.errorColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .idle:
            if !converted {
                let needed = (installed ? 0 : SwiftVRModel.approximateDownloadBytes) + (converted ? 0 : SwiftVRModel.approximateCacheBytes)
                let space = downloadSpaceCheck(needed: needed, destination: SwiftVRModel.directory)
                Text(space.text).font(.caption)
                    .foregroundStyle(space.fits ? palette.textSecondary : palette.errorColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if busy {
                Text("The conversion can't run while a video is being generated. Start it once the generation is finished.")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
    }

    private var footer: some View {
        HStack {
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: SwiftVRModel.directory)])
            }
            .disabled(!FileManager.default.fileExists(atPath: SwiftVRModel.directory))
            if converted && installed {
                Button("Delete Original Weights…") { confirmingOriginalRemoval = true }
                    .disabled(setup.isBusy)
                    .help("Deletes the downloaded weights (about 20 GB) and keeps only the converted cache")
            }
            Button("Delete All…") { confirmingRemoval = true }
                .disabled(setup.isBusy || !FileManager.default.fileExists(atPath: SwiftVRModel.directory))
            Spacer()
            Button("Close") { close() }
                .keyboardShortcut(.cancelAction)
            if setup.isBusy {
                Button("Cancel") { setup.cancel() }
            } else if !converted {
                Button(installed ? String(localized: "Convert") : String(localized: "Download and convert")) {
                    setup.start()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!agreed || busy)
            } else if installed && !verified {
                // Converted before the download was pinned: the same chain
                // fetches the pinned revision's model card, hashes the
                // files that are here and writes the record (nothing is
                // converted again; the cache already matches).
                Button("Check against source") { setup.start() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!agreed)
                    .help("Compares the SHA-256 of the files here with the record of the version declared under the Apache License 2.0, and writes the result in the model folder")
            }
        }
    }

    private func removeOriginal() {
        do {
            try SwiftVRModel.removeOriginalWeights()
            removalError = nil
        } catch {
            removalError = String(localized: "Could not delete the original weights (details: \(error.localizedDescription))")
        }
        version += 1
    }

    private func remove() {
        do {
            try SwiftVRModel.removeAll()
            removalError = nil
        } catch {
            removalError = String(localized: "Could not delete it (details: \(error.localizedDescription))")
        }
        version += 1
    }
}

/// SwiftVR as the upscalers see its model (UpscalerModel): the model manager's
/// row, the sheet's button and GET /api/upscalers read it here.
final class SwiftVRKit: UpscalerModel {
    static let shared = SwiftVRKit()
    let id = "swiftVR"
    var title: String { VideoUpscaler.swiftVR.label }
    var directory: String { SwiftVRModel.directory }
    var isReady: Bool { VideoUpscaler.swiftVR.isAvailable }
    @MainActor var isBusy: Bool { SwiftVRSetup.shared.isBusy }
    @MainActor var phaseText: String { SwiftVRSetup.shared.phase.apiText }
    @MainActor var phaseChanged: AnyPublisher<Void, Never> {
        SwiftVRSetup.shared.$phase.dropFirst().map { _ in () }.receive(on: DispatchQueue.main).eraseToAnyPublisher()
    }

    @MainActor var statusText: String {
        if SwiftVRSetup.shared.isBusy {
            return String(localized: "Setting up (\(SwiftVRSetup.shared.phase.apiText))")
        }
        if VideoUpscaler.swiftVR.isAvailable {
            let size = ByteCountFormatter.string(fromByteCount: SwiftVRModel.bytesOnDisk(), countStyle: .file)
            let check = SwiftVRModel.verified ? "" : String(localized: ". Not yet checked against its source (from \"Manage…\")")
            if SwiftVRModel.originalRemoved {
                return String(localized: "Ready (converted as \(SwiftVRModel.usesInt8 ? "int8" : "BF16"), original weights deleted, \(size))") + check
            }
            return String(localized: "Ready (converted as \(SwiftVRModel.usesInt8 ? "int8" : "BF16"), \(size))") + check
        }
        if SwiftVRModel.originalRemoved {
            return String(localized: "The cache can no longer be used and the original weights were deleted. Download and convert them again.")
        }
        if SwiftVRModel.weightsPresent { return String(localized: "The weights are here but not converted for this Mac.") }
        return String(localized: "Not installed. It needs a download of about 20 GB and a conversion.")
    }


    @MainActor var apiFields: [String: Any] {
        var item: [String: Any] = [:]
            item["model_directory"] = SwiftVRModel.directory
            item["model_installed"] = SwiftVRModel.weightsPresent
            item["original_removed"] = SwiftVRModel.originalRemoved
            item["cache"] = SwiftVRModel.cachePath as Any
            item["license_accepted"] = SwiftVRModel.licenseAcceptedAt != nil
            item["setup"] = SwiftVRSetup.shared.phase.apiText
            // The pinned revision, what it declared, and whether the
            // files here were checked against it (appendix A.5).
            item["revision"] = SwiftVRModel.revision
            item["declared_license"] = SwiftVRModel.declaredLicense
            item["verified"] = SwiftVRModel.verified
            item["verified_at"] = SwiftVRModel.verified
                ? SwiftVRModel.provenance.map { ISO8601DateFormatter().string(from: $0.verifiedAt) } as Any
                : NSNull()
        return item
    }

    @MainActor func setupView(busy: Bool, close: @escaping () -> Void) -> AnyView {
        AnyView(SwiftVRSetupView(busy: busy, close: close))
    }
}
