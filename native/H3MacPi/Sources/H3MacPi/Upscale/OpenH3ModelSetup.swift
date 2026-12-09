import Combine
import CH3
import H3Engine
import H3Upscale
import SwiftUI

/// The files the "Open-H3 regeneration" enlargement needs, pinned to one revision of
/// NVIDIA's Open-H3-Regenerate-2K (UPSCALE_PLAN appendix A.4/A.5): the
/// merged FP32 LoRA (refiner ranks 0-383 | LightX2V Turbo 384-511 | LMS
/// Sharp 512-575), from which the refiner part alone is extracted on this
/// Mac as BF16 (the merged file is then deleted), LBH-123-AI's latent
/// upscaler as that repository ships it, and LightX2V's Turbo v1.2 (its own
/// file, not the merged ranks), taken from the app's LoRA folder when a copy
/// of the recorded revision is there and downloaded here otherwise.
enum OpenH3Model {
    static let repo = "Efficient-Large-Model/Open-H3-Regenerate-2K"
    static let revision = "5809c33730c18b6b1c827b40974855a4288641b3"
    static var revisionShort: String { String(revision.prefix(8)) }
    static let revisionDate = "2026-10-28"
    /// The model card: `license: other`, `license_name: minimax-h3-community`.
    static let declaredLicense = "MiniMax H3 Community License"
    static let repoURL = URL(string: "https://huggingface.co/\(repo)/tree/\(revision)")!
    static let readmeURL = URL(string: "https://huggingface.co/\(repo)/blob/\(revision)/README.md")!
    /// The license the card links (MiniMax-H3 at the revision the bundle mirrors).
    static let h3LicenseURL = URL(string: "https://huggingface.co/MiniMaxAI/MiniMax-H3/blob/6818f6c32d12b210915e44ad56a4228c2608f160/LICENSE")!
    static let upsamplerSourceURL = URL(string: "https://github.com/LBH-123-AI/Comfyui_Minimax_h3_latent_Upscaler")!
    static let turboRepo = "lightx2v/Minimax-h3-Turbo"
    static let turboRevision = "3ec17a324ced54151364f24f8b5fb6bf7e26414f"
    static let turboRepoURL = URL(string: "https://huggingface.co/\(turboRepo)/tree/\(turboRevision)")!

    // Repository paths (also the paths under `directory`).
    static let mergedFile = "lora/open_h3_regenerate_2k_lora.safetensors"
    static let upsamplerFile = "latent_upsampler/minimax_h3_latent_upscaler_3d_conv_v1_bf16.safetensors"
    static let textFiles = ["base_model/LICENSE", "latent_upsampler/LICENSE", "NOTICE", "README.md",
                            "lora/lora_config.json", "lora/MERGE_VERIFY.json"]
    static let downloadedFiles = [mergedFile, upsamplerFile] + textFiles
    /// What the extraction writes (ranks 0-383 of the merge, BF16).
    static let refinerFile = "open_h3_refiner_r384_bf16.safetensors"
    static let refinerRanks = 0 ..< 384
    /// Turbo v1.2's own file: here when the LoRA folder has no copy.
    static let turboFileName = "minimax_h3_fl2v_turbo_4step_v1.2_768p_bf16.safetensors"
    static let turboFile = "turbo/" + turboFileName
    static let turboSHA256 = "c3d4a2cf618efea71b9e21a4baaa12d412f1eb6c2b6f86efacaf0ebb6814b689"
    static let turboBytes: Int64 = 1_383_677_808

    /// SHA-256 of the files at the pinned revision (the safetensors from the
    /// listing's LFS ids, the text files hashed on 2026-11-01).
    static let expectedSHA256: [String: String] = [
        mergedFile: "8e36a0912ab72f7f3b00f41e3c7c97c7dfdec21e66c88ab22f08b9b0c681bb04",
        upsamplerFile: "4f57821f5837f32f7142b67d815606dbd7550f194e5c769f7d6c3f83b146a5e6",
        "base_model/LICENSE": "59b99642b95ea21630e311198ddbfffbfe05aadba0c2f5d884cbdf4efcc90f44",
        "latent_upsampler/LICENSE": "cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30",
        "NOTICE": "154fe7fbdf198395d53c57d6786b2fbf7e63a083ff70843c5ef78c0c7303d91a",
        "README.md": "1d23b3f360cd4f8ba896c04c6d9bc7b9d81a8fc87c52a51e72b854dacf27727b",
        "lora/lora_config.json": "8c0b54b67cfa8be88814fabdebd1ec04d7cf72239d0b7ddd9756fe62e8cbd878",
        "lora/MERGE_VERIFY.json": "333dff709460e629d91ed0d9a116d83ca1c50571285494aa5d2fe841fbeedf70",
        turboFile: turboSHA256,
    ]
    static let mergedBytes: Int64 = 12_452_449_080
    static let upsamplerBytes: Int64 = 690_592_992
    /// The extracted refiner: 384/576 of the merge's rank rows and columns, F32 -> BF16.
    static let approximateRefinerBytes: Int64 = 4_150_000_000
    /// The merged file plus the upsampler; the extraction needs room for the
    /// refiner on top while the merge is still there.
    static var approximateDownloadBytes: Int64 { mergedBytes + upsamplerBytes + (turboNeedsDownload ? turboBytes : 0) }
    static var approximateSetupBytes: Int64 { approximateDownloadBytes + approximateRefinerBytes }

    static var directory: String { VideoUpscaler.openH3ModelDirectory }
    static var upsamplerDirectory: String { directory + "/latent_upsampler" }
    static var refinerPath: String { directory + "/" + refinerFile }
    static var mergedPath: String { directory + "/" + mergedFile }

    /// Turbo v1.2 in the app's LoRA folder (by name and size; hashed when
    /// the record is written), else the copy downloaded here.
    static var turboPath: String? {
        let own = directory + "/" + turboFile
        if fileSize(ofPath: own) == turboBytes { return own }
        let inFolder = defaultLoRADirectory + "/" + turboFileName
        if fileSize(ofPath: inFolder) == turboBytes { return inFolder }
        return nil
    }
    static var turboNeedsDownload: Bool { turboPath == nil }

    static func fileSize(ofPath path: String) -> Int64? {
 (try? FileManager.default.attributesOfItem(atPath: path)[.size]) as? Int64
    }
    static func fileSize(_ relativePath: String) -> Int64? { fileSize(ofPath: directory + "/" + relativePath) }

    static var upsamplerPresent: Bool { fileSize(upsamplerFile) == upsamplerBytes }
    static var refinerPresent: Bool { (fileSize(refinerFile) ?? 0) > 0 }
    static var mergedPresent: Bool { fileSize(mergedFile) != nil }
    /// Everything the regeneration runs with is here.
    static var ready: Bool { upsamplerPresent && refinerPresent && turboPath != nil }

    private static let licenseAcceptedKey = "H3MacPi.openH3LicenseAcceptedAt"
    static var licenseAcceptedAt: Date? {
        get { UserDefaults.standard.object(forKey: licenseAcceptedKey) as? Date }
        set { UserDefaults.standard.set(newValue, forKey: licenseAcceptedKey) }
    }

    // MARK: Provenance record (the same form as SwiftVRModel.Provenance)

    static let provenanceFile = "H3VSR_PROVENANCE.json"
    /// Keys in the record besides the repository paths.
    static let refinerKey = "extracted:" + refinerFile
    static let turboKey = "turbo:" + turboFileName

    static var provenance: SwiftVRModel.Provenance? {
        guard let data = FileManager.default.contents(atPath: directory + "/" + provenanceFile) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(SwiftVRModel.Provenance.self, from: data)
    }

    /// A record for this revision: the merge's hash matched before the
    /// extraction, the upsampler and the refiner still at their recorded
    /// sizes, Turbo's hash matched.
    static var verified: Bool {
        guard let record = provenance, record.revision == revision,
              record.files[mergedFile]?.sha256 == expectedSHA256[mergedFile],
              let up = record.files[upsamplerFile], up.sha256 == expectedSHA256[upsamplerFile],
              fileSize(upsamplerFile) == up.bytes,
              let refiner = record.files[refinerKey], fileSize(refinerFile) == refiner.bytes,
              let turbo = record.files[turboKey], turbo.sha256 == turboSHA256,
              let turboPath, fileSize(ofPath: turboPath) == turbo.bytes else { return false }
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

    enum SetupError: LocalizedError {
        case mismatch(file: String, expected: String, actual: String)
        case extracted(String)
        case noTurbo

        var errorDescription: String? {
            switch self {
            case .mismatch(let file, let expected, let actual):
                return String(localized: "The SHA-256 of “\(file)” (\(String(actual.prefix(16)))…) does not match that revision’s record (\(String(expected.prefix(16)))…). The file was deleted; download it again.")
            case .extracted(let message):
                return String(localized: "Extracting the refiner LoRA failed (details: \(message))")
            case .noTurbo:
                return String(localized: "The LightX2V Turbo v1.2 file was not found.")
            }
        }
    }

    /// Hashes a downloaded file against the pinned revision; a mismatch
    /// deletes it and throws.
    private static func check(_ relativePath: String, path: String? = nil, expected: String,
                              progress: @escaping @Sendable (Int64) -> Void) async throws -> SwiftVRModel.ProvenanceEntry {
        let path = path ?? directory + "/" + relativePath
        let actual = try await Task.detached(priority: .userInitiated) {
            var read: Int64 = 0
            return try FileHash.sha256(ofFile: path) { bytes in
                read += bytes
                progress(read)
            }
        }.value
        guard actual == expected else {
            try? FileManager.default.removeItem(atPath: path)
            throw SetupError.mismatch(file: relativePath, expected: expected, actual: actual)
        }
        return SwiftVRModel.ProvenanceEntry(sha256: actual, bytes: fileSize(ofPath: path) ?? 0)
    }

    /// After the download: hashes the merge, the upsampler, the text files
    /// and Turbo against the records, extracts the refiner (ranks 0-383,
    /// BF16) from the merge, writes the record, then deletes the merge.
    /// `progress` gets (phase, done, total) with bytes for the hashing and
    /// tensors for the extraction.
    static func verifyAndExtract(progress: @escaping @Sendable (String, Int64, Int64) -> Void) async throws {
        var record = provenance?.revision == revision ? provenance?.files ?? [:] : [:]
        guard let turboPath else { throw SetupError.noTurbo }
        // Hashing: whatever is here that the record does not cover yet.
        var toHash: [(key: String, path: String, expected: String)] = []
        if mergedPresent { toHash.append((mergedFile, mergedPath, expectedSHA256[mergedFile]!)) }
        for name in [upsamplerFile] + textFiles where fileSize(name) != nil {
            toHash.append((name, directory + "/" + name, expectedSHA256[name]!))
        }
        toHash.append((turboKey, turboPath, turboSHA256))
        let total = toHash.reduce(Int64(0)) { $0 + (fileSize(ofPath: $1.path) ?? 0) }
        var done: Int64 = 0
        for item in toHash {
            try Task.checkCancellation()
            let base = done
            let entry = try await check(item.key, path: item.path, expected: item.expected) { read in
                progress("verifying", base + read, total)
            }
            done += entry.bytes
            progress("verifying", done, total)
            record[item.key] = entry
        }
        // The refiner: extracted from the merge when the merge is here;
        // otherwise it must already be here from an earlier extraction.
        let extracting = mergedPresent
        if extracting {
            try Task.checkCancellation()
            let partial = refinerPath
            try await Task.detached(priority: .userInitiated) {
                try H3LoRAExtract.extractRanks(
                    from: mergedPath, to: partial, ranks: refinerRanks, bf16: true,
                    note: "Open-H3 refiner: ranks 0-383 of \(repo)@\(revision) \(mergedFile) (sha256 \(expectedSHA256[mergedFile]!)), extracted by H3MacPi, BF16") { done, total in
                        progress("extracting", Int64(done), Int64(total))
                        return !Task.isCancelled
                    }
            }.value
            try Task.checkCancellation()
            let sha = try await Task.detached(priority: .userInitiated) { try FileHash.sha256(ofFile: partial) }.value
            record[refinerKey] = SwiftVRModel.ProvenanceEntry(sha256: sha, bytes: fileSize(ofPath: partial) ?? 0)
        } else if let size = fileSize(refinerFile), size > 0, record[refinerKey] == nil {
            let sha = try await Task.detached(priority: .userInitiated) { try FileHash.sha256(ofFile: refinerPath) }.value
            record[refinerKey] = SwiftVRModel.ProvenanceEntry(sha256: sha, bytes: size)
        }
        guard refinerPresent else { throw SetupError.extracted(String(localized: "The extracted file is missing")) }
        let provenance = SwiftVRModel.Provenance(
            repo: repo, revision: revision, revisionDate: revisionDate, declaredLicense: declaredLicense,
            declaration: "Model card of this revision: `license: other`, `license_name: minimax-h3-community`; README section License: the refiner LoRA follows the MiniMax H3 Community License, the latent upscaler and the merged Turbo and LMS Sharp parts their own licenses",
            licenseText: "base_model/LICENSE", files: record, verifiedAt: Date(),
            note: "The refiner (\(refinerFile)) is ranks \(refinerRanks.lowerBound)-\(refinerRanks.upperBound - 1) of the merged FP32 LoRA \(mergedFile) (rank 576 = refiner 384 | LightX2V Turbo v1.2 128 | LMS Sharp 64), cut on this Mac and stored as BF16; the merged file was deleted after the extraction. Turbo v1.2 (\(turboFileName), \(turboRepo)@\(turboRevision)) is applied from its own file. The LMS Sharp part is not used.")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(provenance).write(to: URL(fileURLWithPath: directory + "/" + provenanceFile), options: .atomic)
        // Only once the record is saved: without the merge a later run
        // could not hash it again, and would never be verified.
        if extracting { try? FileManager.default.removeItem(atPath: mergedPath) }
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

/// Downloads, checks and extracts the Open-H3 files: one for the whole app,
/// so a download keeps going when the sheet showing it closes.
@MainActor
final class OpenH3Setup: ObservableObject {
    static let shared = OpenH3Setup()

    enum Phase: Equatable {
        case idle
        case listing
        case downloading
        case verifying(done: Int64, total: Int64)
        case extracting(done: Int64, total: Int64)
        case failed(String)
        case done

        var apiText: String {
            switch self {
            case .idle: return "idle"
            case .listing: return "listing"
            case .downloading: return "downloading"
            case .verifying: return "verifying"
            case .extracting: return "extracting"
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
        case .listing, .downloading, .verifying, .extracting: return true
        default: return false
        }
    }

    func start() {
        guard !isBusy else { return }
        OpenH3Model.licenseAcceptedAt = OpenH3Model.licenseAcceptedAt ?? Date()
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
            if !OpenH3Model.ready && !(OpenH3Model.mergedPresent && OpenH3Model.upsamplerPresent && !OpenH3Model.turboNeedsDownload) {
                fetched = try await download()
            }
            guard !Task.isCancelled else { return }
            if fetched || !OpenH3Model.verified {
                phase = .verifying(done: 0, total: 0)
                try await OpenH3Model.verifyAndExtract { stage, done, total in
                    Task { @MainActor in
                        guard self.isBusy else { return }
                        self.phase = stage == "extracting" ? .extracting(done: done, total: total)
                                                          : .verifying(done: done, total: total)
                    }
                }
            }
            guard !Task.isCancelled else { return }
            // A merge left by a run that ended between saving the record
            // and deleting it: verified, and the refiner is cut from it.
            if OpenH3Model.verified, OpenH3Model.refinerPresent, OpenH3Model.mergedPresent {
                try? FileManager.default.removeItem(atPath: OpenH3Model.mergedPath)
            }
            phase = .done
        } catch is CancellationError {
            phase = .idle
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    /// Returns whether any file is fetched or resumed (not at its listed
    /// size here).
    private func download() async throws -> Bool {
        // What is still needed: the merge only until the refiner exists.
        var wanted = Set(OpenH3Model.textFiles)
        if !OpenH3Model.upsamplerPresent { wanted.insert(OpenH3Model.upsamplerFile) }
        if !OpenH3Model.refinerPresent { wanted.insert(OpenH3Model.mergedFile) }
        let listed = try await ModelDownloader.fetchEntries(repo: OpenH3Model.repo, subpath: "", revision: OpenH3Model.revision)
        var entries = listed.filter { wanted.contains($0.path) }
        let missing = wanted.filter { name in !entries.contains { $0.path == name } }
        guard missing.isEmpty else {
            throw ModelDownloadError.listingFailed(
                String(localized: "\(OpenH3Model.repo) (revision \(OpenH3Model.revisionShort)) does not have the files needed (\(missing.sorted().joined(separator: ", ")))"))
        }
        try OpenH3Model.checkListing(entries)
        if OpenH3Model.turboNeedsDownload {
            let turbo = try await ModelDownloader.fetchEntries(repo: OpenH3Model.turboRepo, subpath: "", revision: OpenH3Model.turboRevision)
            guard var entry = turbo.first(where: { $0.path == OpenH3Model.turboFileName }) else {
                throw ModelDownloadError.listingFailed(
                    String(localized: "\(OpenH3Model.turboRepo) (revision \(String(OpenH3Model.turboRevision.prefix(8)))) has no \(OpenH3Model.turboFileName)"))
            }
            if let listed = entry.sha256, listed != OpenH3Model.turboSHA256 {
                throw SwiftVRModel.VerificationError.listing(file: entry.path, listed: listed, expected: OpenH3Model.turboSHA256)
            }
            entry.localPath = OpenH3Model.turboFile
            entries.append(entry)
        }
        try Task.checkCancellation()
        // What the downloader will fetch (it skips a file at its listed
        // size): the record no longer vouches for those (Turbo is recorded
        // under its own key).
        let fetching = entries.filter { OpenH3Model.fileSize($0.local) != $0.size }
        try SwiftVRModel.forgetProvenance(
            of: fetching.map { $0.local == OpenH3Model.turboFile ? OpenH3Model.turboKey : $0.path },
            recordPath: OpenH3Model.directory + "/" + OpenH3Model.provenanceFile)
        downloader.use(entries)
        downloader.startDownload(destination: OpenH3Model.directory)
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

/// Set up the model for the Open-H3 regeneration: the license notice, the
/// download, the check against the pinned revision, the extraction, and
/// what is installed.
struct OpenH3SetupView: View {
    var busy = false
    var close: () -> Void

    @ObservedObject private var setup = OpenH3Setup.shared
    @ObservedObject private var downloader = OpenH3Setup.shared.downloader
    @Environment(\.colorScheme) private var colorScheme
    @State private var agreed = OpenH3Model.licenseAcceptedAt != nil
    @State private var confirmingRemoval = false
    @State private var removalError: String?
    @State private var version = 0

    private var palette: H3Palette { H3Palette(colorScheme) }
    private var installed: Bool { _ = version; _ = setup.phase; return OpenH3Model.ready }
    private var verified: Bool { _ = version; _ = setup.phase; return OpenH3Model.verified }

    private func gigabytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: H3Spacing.md) {
            Text("Set up the Open-H3 regeneration model").font(.headline)
            Text("Downloads the merged LoRA (FP32, \(gigabytes(OpenH3Model.mergedBytes))) and the latent upscaler (\(gigabytes(OpenH3Model.upsamplerBytes))) of NVIDIA’s Open-H3-Regenerate-2K (Hugging Face \(OpenH3Model.repo), revision \(OpenH3Model.revisionShort), \(OpenH3Model.revisionDate)) and checks their SHA-256 against that revision’s record. Then the refiner part alone (ranks 0–383) is extracted on this Mac as BF16 (about \(gigabytes(OpenH3Model.approximateRefinerBytes))) and the merged file deleted. LightX2V Turbo v1.2 is taken from the LoRA folder when the same revision is there, else \(gigabytes(OpenH3Model.turboBytes)) is downloaded. Everything goes to “\(OpenH3Model.directory)”. A regeneration uses the memory of a generation (about 15 GB at 1344×768).")
                .font(.caption).foregroundStyle(palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            licenseNotice
            Toggle(isOn: $agreed) {
                Text("I have read the notice above and will use these under the conditions of their licenses")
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
        .frame(width: 640, height: 640)
        .background(palette.canvas)
        .alert("Delete the Open-H3 model", isPresented: $confirmingRemoval) {
            Button("Delete", role: .destructive) { remove() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Deletes the downloaded and extracted files (\(gigabytes(OpenH3Model.bytesOnDisk())) in total). Using it again needs another download. Turbo in the LoRA folder stays.")
        }
    }

    private var licenseNotice: some View {
        HStack(alignment: .top, spacing: H3Spacing.sm) {
            Image(systemName: "doc.text.magnifyingglass").foregroundStyle(palette.accent)
            VStack(alignment: .leading, spacing: 4) {
                Text("The Open-H3 refiner LoRA is under the same “MiniMax H3 Community License Agreement” as the base model (including its territory, use and redistribution terms). What is published is one file merging this refiner with LightX2V Turbo v1.2 and LMS Sharp; the app fetches only that revision, checks it against the record, and extracts and uses the refiner part alone (ranks 0–383). The extraction creates no permission; the Sharp part is not used. The latent upscaler (LBH-123-AI) is kept with its own LICENSE (Apache License 2.0). Turbo v1.2 is the revision whose publisher declared the Apache License 2.0 (revision \(String(OpenH3Model.turboRevision.prefix(8)))). Which conditions apply to your use is for you (with professional advice if needed) to judge.")
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: H3Spacing.md) {
                    Link("MiniMax H3 license", destination: OpenH3Model.h3LicenseURL)
                    Link("The README’s license section (that revision)", destination: OpenH3Model.readmeURL)
                }
                .font(.caption)
                HStack(spacing: H3Spacing.md) {
                    Link("Source (Hugging Face)", destination: OpenH3Model.repoURL)
                    Link("Latent upscaler (LBH-123-AI)", destination: OpenH3Model.upsamplerSourceURL)
                    Link("Turbo v1.2 (that revision)", destination: OpenH3Model.turboRepoURL)
                }
                .font(.caption)
            }
        }
        .padding(H3Spacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
    }

    private var verificationText: String {
        if verified, let record = OpenH3Model.provenance {
            return String(localized: "SHA-256 matches that version's record (checked \(record.verifiedAt.formatted(date: .numeric, time: .shortened)))")
        }
        if installed {
            return String(localized: "Not checked yet (\"Check against source\" does it)")
        }
        return String(localized: "Not yet")
    }

    private var filesText: String {
        _ = version; _ = setup.phase
        var parts: [String] = []
        parts.append(OpenH3Model.upsamplerPresent ? String(localized: "Latent upscaler: present") : String(localized: "Latent upscaler: missing"))
        parts.append(OpenH3Model.refinerPresent ? String(localized: "Refiner LoRA (extracted): present") : String(localized: "Refiner LoRA (extracted): missing"))
        if OpenH3Model.mergedPresent { parts.append(String(localized: "Merged file: present (deleted after the extraction)")) }
        if let turbo = OpenH3Model.turboPath {
            parts.append(turbo.hasPrefix(OpenH3Model.directory)
                         ? String(localized: "Turbo v1.2: downloaded here")
                         : String(localized: "Turbo v1.2: the LoRA folder’s copy is used"))
        } else {
            parts.append(String(localized: "Turbo v1.2: missing"))
        }
        return parts.joined(separator: ", ")
    }

    private var statusRows: some View {
        Grid(alignment: .leading, horizontalSpacing: H3Spacing.md, verticalSpacing: 6) {
            GridRow {
                Text("Source").font(.caption).foregroundStyle(palette.textSecondary)
                Text("\(OpenH3Model.repo) revision \(OpenH3Model.revisionShort) (\(OpenH3Model.revisionDate); model card declares: \(OpenH3Model.declaredLicense))").font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
            GridRow {
                Text("File").font(.caption).foregroundStyle(palette.textSecondary)
                Text(filesText).font(.caption).fixedSize(horizontal: false, vertical: true)
            }
            GridRow {
                Text("Check").font(.caption).foregroundStyle(palette.textSecondary)
                Text(verificationText).font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
            GridRow {
                Text("Disk use").font(.caption).foregroundStyle(palette.textSecondary)
                Text(verbatim: gigabytes({ _ = version; _ = setup.phase; return OpenH3Model.bytesOnDisk() }())).font(.caption)
            }
            if let accepted = OpenH3Model.licenseAcceptedAt {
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
        case .extracting(let done, let total):
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: Double(done), total: Double(max(total, 1)))
                Text("Extracting the refiner LoRA (\(done) / \(total) tensors)…")
                    .font(.caption).foregroundStyle(palette.textSecondary).monospacedDigit()
            }
        case .failed(let message):
            Text(message).font(.caption).foregroundStyle(palette.errorColor)
                .fixedSize(horizontal: false, vertical: true)
        case .done:
            Text("Open-H3 regeneration is ready. Choose it in “Enlarge video”.")
                .font(.caption).foregroundStyle(palette.textSecondary)
        case .idle:
            if !installed {
                let space = downloadSpaceCheck(needed: OpenH3Model.approximateSetupBytes, destination: OpenH3Model.directory)
                Text(space.text).font(.caption)
                    .foregroundStyle(space.fits ? palette.textSecondary : palette.errorColor)
                    .fixedSize(horizontal: false, vertical: true)
                Text("After the extraction and the deletion of the merged file, about \(gigabytes(OpenH3Model.approximateRefinerBytes + OpenH3Model.upsamplerBytes + (OpenH3Model.turboNeedsDownload ? OpenH3Model.turboBytes : 0))) remain.")
                    .font(.caption).foregroundStyle(palette.textSecondary)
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
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: OpenH3Model.directory)])
            }
            .disabled(!FileManager.default.fileExists(atPath: OpenH3Model.directory))
            Button("Delete All…") { confirmingRemoval = true }
                .disabled(setup.isBusy || !FileManager.default.fileExists(atPath: OpenH3Model.directory))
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
            try OpenH3Model.removeAll()
            removalError = nil
        } catch {
            removalError = String(localized: "Could not delete it (details: \(error.localizedDescription))")
        }
        version += 1
    }
}

/// OpenH3 as the upscalers see its model (UpscalerModel): the model manager's
/// row, the sheet's button and GET /api/upscalers read it here.
final class OpenH3Kit: UpscalerModel {
    static let shared = OpenH3Kit()
    let id = "openH3"
    var title: String { VideoUpscaler.openH3.label }
    var directory: String { OpenH3Model.directory }
    var isReady: Bool { VideoUpscaler.openH3.isAvailable }
    @MainActor var isBusy: Bool { OpenH3Setup.shared.isBusy }
    @MainActor var phaseText: String { OpenH3Setup.shared.phase.apiText }
    @MainActor var phaseChanged: AnyPublisher<Void, Never> {
        OpenH3Setup.shared.$phase.dropFirst().map { _ in () }.receive(on: DispatchQueue.main).eraseToAnyPublisher()
    }

    @MainActor var statusText: String {
        if OpenH3Setup.shared.isBusy {
            return String(localized: "Setting up (\(OpenH3Setup.shared.phase.apiText))")
        }
        if VideoUpscaler.openH3.isAvailable {
            let size = ByteCountFormatter.string(fromByteCount: OpenH3Model.bytesOnDisk(), countStyle: .file)
            let check = OpenH3Model.verified ? "" : String(localized: ". Not yet checked against its source (from \"Manage…\")")
            return String(localized: "Ready (refiner LoRA extracted, \(size))") + check
        }
        if OpenH3Model.upsamplerPresent && OpenH3Model.refinerPresent {
            return String(localized: "The LightX2V Turbo v1.2 file is missing (“Set up…” downloads it).")
        }
        return String(localized: "Not installed. It needs a download of about 13 GB and the extraction of the refiner LoRA (about 5 GB remain afterwards).")
    }


    @MainActor var apiFields: [String: Any] {
        var item: [String: Any] = [:]
            item["model_directory"] = OpenH3Model.directory
            item["model_installed"] = OpenH3Model.ready
            item["license_accepted"] = OpenH3Model.licenseAcceptedAt != nil
            item["setup"] = OpenH3Setup.shared.phase.apiText
            item["revision"] = OpenH3Model.revision
            item["declared_license"] = OpenH3Model.declaredLicense
            item["verified"] = OpenH3Model.verified
            item["verified_at"] = OpenH3Model.verified
                ? OpenH3Model.provenance.map { ISO8601DateFormatter().string(from: $0.verifiedAt) } as Any
                : NSNull()
            item["turbo"] = OpenH3Model.turboPath as Any
            item["max_pixels"] = OpenH3Plan.maxPixels
            item["default_strength"] = OpenH3Strength.standard.rawValue
            item["strengths"] = OpenH3Strength.allCases.map { strength -> [String: Any] in
                ["id": strength.rawValue, "label": strength.label, "sigmas": strength.sigmas.map { (Double($0) * 1e6).rounded() / 1e6 }]
            }
        return item
    }

    @MainActor func setupView(busy: Bool, close: @escaping () -> Void) -> AnyView {
        AnyView(OpenH3SetupView(busy: busy, close: close))
    }
}
