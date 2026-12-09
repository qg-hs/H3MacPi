import AppKit
import Combine
import H3Engine
import SwiftUI

/// An image model as the app installs it, each file pinned to a revision
/// and checked by SHA-256:
///
/// - MiniMax H3 Image (plans/IMAGE_PLAN.md, phase 3): the ComfyUI int8 +
///   ConvRot DiT and the fp16 VAE from Comfy-Org's re-publication, the VAE's
///   config.json and the license text from MiniMax's own repository, and the
///   text encoder of a video model already on this Mac (the image model
///   uses the same one). On the video model's volume it is copied, which
///   there takes no extra space; on another disk it is read where the
///   video model keeps it, and which video model that is, is recorded in
///   the image model's folder (SharedTextEncoder).
/// - P-H3-Image (Pruna AI; phase 8): the int8 + ConvRot DiT and the bf16
///   text encoder (Qwen3-VL-4B with its text connector) and VAE from
///   PrunaAI/P-H3-Image-Comfy, the VAE config and the tokenizer from the
///   diffusers repository PrunaAI/P-H3-Image. It needs no video model.
///
/// Nothing is bundled. The user downloads the weights here after reading
/// what the license asks: MiniMax H3 Image's is not the video model's (it
/// shuts out whole territories, and its conditions reach the pictures made
/// with the model); P-H3-Image's is the video model's own.
struct H3ImageModel: Identifiable, Hashable {
    enum Kind: String { case h3, ph3 }

    /// A weight file: where it is in the repository, where the engine
    /// looks for it, and what it must be.
    struct Weight: Hashable {
        let repoPath: String
        let localPath: String
        let bytes: Int64
        let sha256: String
    }

    /// A small file fetched whole and checked before it is written.
    struct SmallFile: Hashable {
        let url: URL
        let localPath: String
        let sha256: String
    }

    let kind: Kind
    /// The install: "h3", "ph3" (P-H3-Image's own DiT, all int8) or
    /// "ph3-lora" (a video model's FL2VA DiT with P-H3-Image's LoRA).
    let id: String
    let displayName: String
    let folderName: String
    let weightsRepo: String
    let weightsRevision: String
    let weightsRevisionDate: String
    let licenseName: String
    let licenseURL: URL
    let officialURL: URL
    let authorizationURL: URL?
    let weights: [Weight]
    let smallFiles: [SmallFile]
    /// It takes the text encoder of a video model already installed: a
    /// clone in its own folder, or the video model's read in place.
    let sharesTextEncoder: Bool
    let licenseAcceptedKey: String
    let provenanceNote: String
    let declaration: String
    /// It takes the FL2VA DiT of a video model already installed (copied
    /// into transformer/) and applies the LoRA in lora/ to it.
    var usesVideoTransformer = false

    static func == (a: H3ImageModel, b: H3ImageModel) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    static let licenseFile = "LICENSE"
    static let textEncoderFolder = "text_encoder"
    static let transformerFolder = "transformer"
    static let provenanceFile = "H3IMAGE_PROVENANCE.json"

    // MARK: MiniMax H3 Image

    private static let h3Repo = "Comfy-Org/MiniMax-H3-Image"
    private static let h3Revision = "892de7cb61df49753bf15145a711154803a355cb"
    private static let h3OfficialRepo = "MiniMaxAI/MiniMax-H3-Image"
    /// The revision the VAE config and the tokenizer are read from.
    private static let h3OfficialRevision = "492fd8c4eca666f1085f57e30738c1e0d86b3439"
    /// The revision of the license text (it last changed on 2026-11-11).
    private static let h3LicenseRevision = "5f90473023975e6271b0ed1dd84c4e88e4bbc6d3"

    private static func h3Official(_ repoPath: String) -> URL {
        URL(string: "https://huggingface.co/\(h3OfficialRepo)/resolve/\(h3OfficialRevision)/\(repoPath)")!
    }

    static let h3 = H3ImageModel(
        kind: .h3, id: "h3", displayName: "MiniMax H3 Image", folderName: "MiniMax-H3-Image",
        weightsRepo: h3Repo, weightsRevision: h3Revision, weightsRevisionDate: "2026-11-10",
        licenseName: "MiniMax-H3-Image Community License Agreement",
        licenseURL: URL(string: "https://huggingface.co/\(h3OfficialRepo)/blob/\(h3LicenseRevision)/LICENSE")!,
        officialURL: URL(string: "https://huggingface.co/\(h3OfficialRepo)")!,
        authorizationURL: URL(string: "https://platform.minimax.io/console/license")!,
        weights: [
            Weight(repoPath: "diffusion_models/minimax_h3_image_pruned_int8_convrot.safetensors",
                   localPath: "transformer/minimax_h3_image_pruned_int8_convrot.safetensors",
                   bytes: 20_979_314_802,
                   sha256: "83eb140f1ff95c068f8a6886e6d3f3d0d4ab2e07bb2fe6d2ef992a51146ee622"),
            Weight(repoPath: "vae/minimax_h3_image_vae_fp16.safetensors",
                   localPath: "vae/minimax_h3_image_vae_fp16.safetensors",
                   bytes: 1_168_505_312,
                   sha256: "d80e9c2e5cfc9844869961ff5a58c9a9e52182df6bfb30b26018dd7f348721af"),
        ],
        smallFiles: [
            SmallFile(url: h3Official("vae/config.json"), localPath: "vae/config.json",
                      sha256: "7fcc21bec549804ff0a04d8246e7f90e679d4f8d4b0a27a252bbd18c30e3e4bb"),
            SmallFile(url: h3Official("tokenizer/tokenizer.json"), localPath: "tokenizer/tokenizer.json",
                      sha256: "a5d85b6dcc535e6b93115a9ef287e6132fdbf30270da6218194ba742261173c7"),
            SmallFile(url: URL(string: "https://huggingface.co/\(h3OfficialRepo)/resolve/\(h3LicenseRevision)/LICENSE")!,
                      localPath: licenseFile,
                      sha256: "0ec3bb5e6d9e885fa2aaf15e84689e50fd51f42b53fa24d3a64ed9d8c76d423b"),
        ],
        sharesTextEncoder: true,
        licenseAcceptedKey: "H3MacPi.imageModelLicenseAcceptedAt",
        provenanceNote: "The DiT (ComfyUI int8 + ConvRot) and the fp16 VAE are Comfy-Org's re-publication of MiniMax H3 Image; vae/config.json and tokenizer/tokenizer.json are from \(h3OfficialRepo) at \(h3OfficialRevision); LICENSE is that repository's at \(h3LicenseRevision).",
        declaration: "Model card of this revision: license_name minimax-h3-image-community-license-agreement")

    // MARK: P-H3-Image

    private static let ph3Repo = "PrunaAI/P-H3-Image-Comfy"
    private static let ph3Revision = "44a0fb73f299da1bb715bdb5ff59ce3fd3c6f543"
    /// The diffusers repository, where the VAE config and the tokenizer are.
    private static let ph3DiffusersRepo = "PrunaAI/P-H3-Image"
    private static let ph3DiffusersRevision = "7f98acef503cf2bcfba821a78cb1cf1a9928b2df"

    private static func ph3File(_ repoPath: String) -> URL {
        URL(string: "https://huggingface.co/\(ph3Repo)/resolve/\(ph3Revision)/\(repoPath)")!
    }

    private static func ph3Diffusers(_ repoPath: String) -> URL {
        URL(string: "https://huggingface.co/\(ph3DiffusersRepo)/resolve/\(ph3DiffusersRevision)/\(repoPath)")!
    }

    private static let ph3TextEncoder = Weight(
        repoPath: "text_encoders/p-h3-image_text_encoder_int8_convrot.safetensors",
        localPath: "text_encoder/p-h3-image_text_encoder_int8_convrot.safetensors",
        bytes: 5_120_870_504,
        sha256: "fb42c9ff0597e61729475d0b48b69b591ffe06d0b442a79dde22b14fadbe1c0f")
    private static let ph3VAE = Weight(
        repoPath: "vae/p-h3-image_vae_int8_convrot.safetensors",
        localPath: "vae/p-h3-image_vae_int8_convrot.safetensors",
        bytes: 3_146_996_440,
        sha256: "583e0d43354b6b833aa9a0815a5fac831b1ef6d0c19a7eaa0616980a3dab5ffe")

    /// P-H3-Image's own DiT, text encoder and VAE, all int8 + ConvRot
    /// (about 29 GB; the bf16 text encoder and VAE, 6.5 GB more, gave the
    /// same pictures - plans/IMAGE_PLAN.md, appendix J).
    static let ph3 = H3ImageModel(
        kind: .ph3, id: "ph3", displayName: "P-H3-Image", folderName: "P-H3-Image",
        weightsRepo: ph3Repo, weightsRevision: ph3Revision, weightsRevisionDate: "2026-11-03",
        licenseName: "MiniMax H3 Community License Agreement",
        licenseURL: URL(string: "https://huggingface.co/\(ph3Repo)/blob/\(ph3Revision)/LICENSE")!,
        officialURL: URL(string: "https://huggingface.co/\(ph3DiffusersRepo)")!,
        authorizationURL: nil,
        weights: [
            Weight(repoPath: "diffusion_models/p-h3-image_int8_convrot.safetensors",
                   localPath: "transformer/p-h3-image_int8_convrot.safetensors",
                   bytes: 21_213_068_840,
                   sha256: "b156fd4fe9d169e58cb2b07f9594ec740ff8f0e052d62b009e6dd034de5865e7"),
            ph3TextEncoder, ph3VAE,
        ],
        smallFiles: ph3SmallFiles,
        sharesTextEncoder: false,
        licenseAcceptedKey: "H3MacPi.ph3ImageModelLicenseAcceptedAt",
        provenanceNote: "P-H3-Image by Pruna AI: the DiT, the text encoder (Qwen3-VL-4B with its text connector) and the VAE, all int8 + ConvRot, are \(ph3Repo)'s files, with its LICENSE, LICENSE-APACHE and NOTICE; vae/config.json and tokenizer/tokenizer.json are from \(ph3DiffusersRepo) at \(ph3DiffusersRevision).",
        declaration: ph3Declaration)

    /// P-H3-Image on a video model's own FL2VA DiT: Pruna AI's LoRA, which
    /// P-H3-Image's DiT is FL2VA with merged, and the int8 text encoder and
    /// VAE (about 10 GB). Slower: the DiT runs as the video model's does.
    static let ph3LoRA = H3ImageModel(
        kind: .ph3, id: "ph3-lora", displayName: "P-H3-Image LoRA", folderName: "P-H3-Image-LoRA",
        weightsRepo: ph3Repo, weightsRevision: ph3Revision, weightsRevisionDate: "2026-11-03",
        licenseName: "MiniMax H3 Community License Agreement",
        licenseURL: URL(string: "https://huggingface.co/\(ph3Repo)/blob/\(ph3Revision)/LICENSE")!,
        officialURL: URL(string: "https://huggingface.co/\(ph3DiffusersRepo)")!,
        authorizationURL: nil,
        weights: [
            Weight(repoPath: "loras/p-h3-image_lora_bf16.safetensors",
                   localPath: "lora/p-h3-image_lora_bf16.safetensors",
                   bytes: 1_956_195_360,
                   sha256: "0e9013ae2873e3415dcb7bb59a9677293bdbdb6f663e138a79bb9bdced00ea61"),
            ph3TextEncoder, ph3VAE,
        ],
        smallFiles: ph3SmallFiles,
        sharesTextEncoder: false,
        licenseAcceptedKey: "H3MacPi.ph3ImageModelLicenseAcceptedAt",
        provenanceNote: "P-H3-Image by Pruna AI as its LoRA on a video model's FL2VA DiT: lora/, the text encoder (Qwen3-VL-4B with its text connector) and the VAE, int8 + ConvRot, are \(ph3Repo)'s files, with its LICENSE, LICENSE-APACHE and NOTICE; vae/config.json and tokenizer/tokenizer.json are from \(ph3DiffusersRepo) at \(ph3DiffusersRevision).",
        declaration: ph3Declaration,
        usesVideoTransformer: true)

    private static let ph3Declaration =
        "Model card of this revision: license_name minimax-h3-community-license-agreement (Qwen3-VL-4B parts: Apache-2.0)"

    private static let ph3SmallFiles = [
            SmallFile(url: ph3Diffusers("vae/config.json"), localPath: "vae/config.json",
                      sha256: "63d82611cd65279518d52b42b38eef80580cb7bac0c04b3afbba41b37d597ca7"),
            SmallFile(url: ph3Diffusers("tokenizer/tokenizer.json"), localPath: "tokenizer/tokenizer.json",
                      sha256: "be75606093db2094d7cd20f3c2f385c212750648bd6ea4fb2bf507a6a4c55506"),
            SmallFile(url: ph3File("LICENSE"), localPath: licenseFile,
                      sha256: "59b99642b95ea21630e311198ddbfffbfe05aadba0c2f5d884cbdf4efcc90f44"),
            SmallFile(url: ph3File("LICENSE-APACHE"), localPath: "LICENSE-APACHE",
                      sha256: "bbedc3fda3305820b977265f01b8619d87570a6739de3a5582c3464840f1e57a"),
            SmallFile(url: ph3File("NOTICE"), localPath: "NOTICE",
                      sha256: "f518e346f0c20d4ea2c70c0c953add326d5594df7e0bcbcb647e21dec1f8b89f"),
    ]

    static let all = [h3, ph3, ph3LoRA]

    /// The model the app installed at this folder, if it is one - also
    /// when the path is a link to the folder: what is done to the install
    /// (its text encoder compared, a copy given up) is done to that folder.
    static func installed(at path: String) -> H3ImageModel? {
        all.first { SharedTextEncoder.sameFolder($0.directory, path) }
    }

    var weightsURL: URL { URL(string: "https://huggingface.co/\(weightsRepo)/tree/\(weightsRevision)")! }
    var downloadBytes: Int64 { weights.reduce(0) { $0 + $1.bytes } }

    /// Where the app's image models go unless another place was chosen.
    static let defaultLocation = h3MacPiSupportDirectory + "/ImageModels"

    private var locationKey: String { "H3MacPi.imageModelLocation." + id }

    /// Save Location: the folder this model's own folder is made in - the
    /// app's, or the one chosen in the model's sheet (another disk, say).
    var location: String {
        get { UserDefaults.standard.string(forKey: locationKey) ?? Self.defaultLocation }
        nonmutating set {
            if newValue == Self.defaultLocation {
                UserDefaults.standard.removeObject(forKey: locationKey)
            } else {
                UserDefaults.standard.set(newValue, forKey: locationKey)
            }
        }
    }

    var usesDefaultLocation: Bool { location == Self.defaultLocation }

    var directory: String { location + "/" + folderName }

    /// Something of the model is in its folder: the location stays as it
    /// is until that is removed.
    var hasFiles: Bool {
        !((try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? []).isEmpty
    }

    /// Why nothing can be written at `location`, if so. The app's own
    /// folder is made when it is first needed; a chosen one must be there
    /// (a disk that is not connected is not).
    static func locationProblem(_ location: String) -> String? {
        if location == defaultLocation { return nil }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: location, isDirectory: &isDirectory), isDirectory.boolValue else {
            return String(localized: "The location \"\(location)\" was not found. Check that the disk is connected, or choose the location again.")
        }
        guard FileManager.default.isWritableFile(atPath: location) else {
            return String(localized: "Cannot write to \"\(location)\" (a read-only disk, or a folder you are not allowed to write to). Choose another location.")
        }
        return nil
    }

    func path(_ relative: String) -> String { directory + "/" + relative }

    func fileSize(_ relative: String) -> Int64? {
 (try? FileManager.default.attributesOfItem(atPath: path(relative))[.size]) as? Int64
    }

    /// The downloaded weights are here, each at its full size.
    var weightsPresent: Bool {
        weights.allSatisfy { fileSize($0.localPath) == $0.bytes }
    }

    var hasTextEncoder: Bool {
        !((try? FileManager.default.contentsOfDirectory(atPath: path(Self.textEncoderFolder))) ?? []).isEmpty
    }

    var hasTransformer: Bool {
        !((try? FileManager.default.contentsOfDirectory(atPath: path(Self.transformerFolder))) ?? []).isEmpty
    }

    /// The video model whose text encoder this model reads in place:
    /// nil when it has its own, or when there is none to read.
    func textEncoderSource(in videoModelPaths: [String] = ModelLibrary.storedVideoModelPaths()) -> String? {
        sharesTextEncoder ? SharedTextEncoder.source(forImageModel: directory, videoModelPaths: videoModelPaths) : nil
    }

    /// Where the text encoder is read from (.own for a model that never
    /// reads a video model's).
    func textEncoderReading(in videoModelPaths: [String] = ModelLibrary.storedVideoModelPaths()) -> SharedTextEncoder.Reading {
        sharesTextEncoder ? SharedTextEncoder.reading(forImageModel: directory, videoModelPaths: videoModelPaths) : .own
    }

    /// Everything the engine needs: the folder is an image model (with a
    /// video model's text encoder to read, when it keeps none - or, for
    /// MiniMax H3 Image, none at all: it then reads a light text encoder).
    var complete: Bool {
        weightsPresent && smallFiles.allSatisfy { fileSize($0.localPath) != nil }
            && (hasTextEncoder || textEncoderSource() != nil || sharesTextEncoder)
            && (!usesVideoTransformer || hasTransformer)
    }

    var licenseAcceptedAt: Date? {
        get { UserDefaults.standard.object(forKey: licenseAcceptedKey) as? Date }
        nonmutating set { UserDefaults.standard.set(newValue, forKey: licenseAcceptedKey) }
    }

    // MARK: Provenance record (the form the upscaler models use)

    var provenance: SwiftVRModel.Provenance? {
        guard let data = FileManager.default.contents(atPath: path(Self.provenanceFile)) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(SwiftVRModel.Provenance.self, from: data)
    }

    /// A record for these revisions with the expected hashes, the weights
    /// still at their recorded sizes.
    var verified: Bool {
        guard let record = provenance, record.revision == weightsRevision else { return false }
        return weights.allSatisfy { weight in
            record.files[weight.localPath]?.sha256 == weight.sha256 && fileSize(weight.localPath) == weight.bytes
        }
    }

    enum SetupError: LocalizedError {
        case listing(file: String)
        case mismatch(file: String)
        case smallFile(String, String)
        case textEncoderChoice
        case noVideoTransformer
        case copy(String)
        case location(String)

        var errorDescription: String? {
            switch self {
            case .location(let problem):
                return problem
            case .listing(let file):
                return String(localized: "\"\(file)\" in the source's listing does not match the recorded revision (size or SHA-256). The download has not started.")
            case .mismatch(let file):
                return String(localized: "The SHA-256 of \"\(file)\" does not match the recorded revision. The file has been deleted. Please download it again.")
            case .smallFile(let file, let detail):
                return String(localized: "Could not fetch \"\(file)\" (details: \(detail))")
            case .textEncoderChoice:
                return String(localized: "The text encoder of the video model chosen was not found. The other video models hold a different one, so none is taken automatically. Choose which to use in the \"Text encoder\" row.")
            case .noVideoTransformer:
                return String(localized: "This setup uses the DiT of an installed video model (MiniMax-H3, FL2VA). Install a video model first, then try again.")
            case .copy(let detail):
                return String(localized: "Could not copy the text encoder (details: \(detail))")
            }
        }
    }

    /// A small file at its pinned revision, written only when its bytes are
    /// the recorded ones.
    func fetchSmallFile(_ file: SmallFile) async throws {
        let relative = file.localPath
        if let data = FileManager.default.contents(atPath: path(relative)), FileHash.sha256(of: data) == file.sha256 { return }
        let data: Data
        do {
            let (body, response) = try await URLSession.shared.data(from: file.url)
            guard let http = response as? HTTPURLResponse, (200 ..< 300).contains(http.statusCode) else {
                throw SetupError.smallFile(relative, "HTTP \((response as? HTTPURLResponse)?.statusCode ?? -1)")
            }
            data = body
        } catch let error as SetupError {
            throw error
        } catch {
            throw SetupError.smallFile(relative, error.localizedDescription)
        }
        guard FileHash.sha256(of: data) == file.sha256 else {
            throw SetupError.smallFile(relative, String(localized: "the SHA-256 of what was fetched does not match the record"))
        }
        let destination = URL(fileURLWithPath: path(relative))
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: destination, options: .atomic)
    }

    /// The video model whose FL2VA DiT the LoRA install uses.
    static func transformerSource(in modelPaths: [String]) -> String? {
        modelPaths.map { $0 + "/FL2VA/transformer" }.first { folder in
            !((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).isEmpty
        }
    }

    /// Copies a video model's FL2VA DiT (a clone where the volume makes
    /// one), as shareTextEncoder copies the text encoder.
    func shareTransformer(from source: String) throws {
        if hasTransformer { return }
        try shareFolder(from: source, to: Self.transformerFolder)
    }

    /// Copies a video model's text encoder unless one is here already.
    /// Only where the copy is a clone (SharedTextEncoder.copyIsClone);
    /// elsewhere the video model's is read in place. Off the main actor.
    func shareTextEncoder(from source: String) throws {
        if hasTextEncoder { return }
        try shareFolder(from: source, to: Self.textEncoderFolder)
    }

    private func shareFolder(from source: String, to folder: String) throws {
        let destination = path(folder)
        try? FileManager.default.removeItem(atPath: destination)
        let staging = destination + ".copying"
        try? FileManager.default.removeItem(atPath: staging)
        do {
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
            try FileManager.default.copyItem(atPath: source, toPath: staging)
            try FileManager.default.moveItem(atPath: staging, toPath: destination)
        } catch {
            try? FileManager.default.removeItem(atPath: staging)
            throw SetupError.copy(error.localizedDescription)
        }
    }

    /// Hashes the weights against the pinned revision and writes the
    /// record. A file whose hash differs is deleted and named in the error.
    func verify(textEncoderNote: String?, transformerSource: String? = nil,
                progress: @escaping @Sendable (Int64, Int64) -> Void) async throws {
        let total = downloadBytes
        var done: Int64 = 0
        var record: [String: SwiftVRModel.ProvenanceEntry] = [:]
        for weight in weights {
            let file = path(weight.localPath)
            let base = done
            let actual = try await Task.detached(priority: .userInitiated) {
                var read: Int64 = 0
                return try FileHash.sha256(ofFile: file) { bytes in
                    read += bytes
                    progress(base + read, total)
                }
            }.value
            done += weight.bytes
            progress(done, total)
            guard actual == weight.sha256 else {
                try? FileManager.default.removeItem(atPath: file)
                throw SetupError.mismatch(file: weight.localPath)
            }
            record[weight.localPath] = .init(sha256: actual, bytes: weight.bytes)
        }
        for small in smallFiles.map(\.localPath) {
            if let data = FileManager.default.contents(atPath: path(small)) {
                record[small] = .init(sha256: FileHash.sha256(of: data), bytes: Int64(data.count))
            }
        }
        var note = provenanceNote
        if let textEncoderNote { note += textEncoderNote }
        if let transformerSource {
            note += " transformer/ is a copy of the video model's FL2VA DiT at \(transformerSource), to which lora/ is applied at strength 1."
        }
        let provenance = SwiftVRModel.Provenance(
            repo: weightsRepo, revision: weightsRevision, revisionDate: weightsRevisionDate,
            declaredLicense: licenseName, declaration: declaration,
            licenseText: Self.licenseFile, files: record, verifiedAt: Date(), note: note)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(provenance).write(to: URL(fileURLWithPath: path(Self.provenanceFile)), options: .atomic)
    }

    /// What the record says of a text encoder copied from a video model.
    static func textEncoderNote(copiedFrom folder: String) -> String {
        " text_encoder/ is a copy of the video model's at \(folder) (the same Qwen3-VL language layers)."
    }

    /// What the record says when the video model's text encoder is read in place.
    static func textEncoderNote(sharedFrom folder: String) -> String {
        " There is no text_encoder/ here: the app reads the video model's at \(folder) (the same Qwen3-VL language layers)."
    }

    /// Rewrites the record's note once the folder's own text encoder has
    /// gone for a video model's (the hashes it holds are untouched).
    func noteTextEncoderShared(from folder: String) {
        guard var record = provenance else { return }
        record.note = provenanceNote + Self.textEncoderNote(sharedFrom: folder)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(record).write(to: URL(fileURLWithPath: path(Self.provenanceFile)), options: .atomic)
    }

    func bytesOnDisk() -> Int64 {
        guard let enumerator = FileManager.default.enumerator(atPath: directory) else { return 0 }
        var total: Int64 = 0
        for case let item as String in enumerator {
            total += (try? FileManager.default.attributesOfItem(atPath: directory + "/" + item)[.size] as? Int64) ?? 0
        }
        return total
    }

    func removeAll() throws {
        try FileManager.default.removeItem(atPath: directory)
    }
}

/// Downloads and checks an image model: one per model for the whole app,
/// so a download keeps going when the sheet showing it closes.
@MainActor
final class H3ImageModelSetup: ObservableObject {
    static let shared = H3ImageModelSetup(model: .h3)
    private static let others = [H3ImageModel.ph3, H3ImageModel.ph3LoRA].map(H3ImageModelSetup.init(model:))

    static func of(_ model: H3ImageModel) -> H3ImageModelSetup {
        others.first { $0.model == model } ?? shared
    }

    let model: H3ImageModel

    private init(model: H3ImageModel) {
        self.model = model
    }

    enum Phase: Equatable {
        case idle
        case listing
        case downloading
        case sharing
        /// Share with the Video Model: the copy and the video model's text
        /// encoder are read through and compared before the copy goes.
        case comparing(done: Int64, total: Int64)
        /// A video model's text encoder is read through for its SHA-256,
        /// before it is recorded as the one the model reads.
        case reading(done: Int64, total: Int64)
        case verifying(done: Int64, total: Int64)
        case failed(String)
        case done

        var apiText: String {
            switch self {
            case .idle: return "idle"
            case .listing: return "listing"
            case .downloading: return "downloading"
            case .sharing: return "copying the text encoder"
            case .comparing: return "comparing the text encoder"
            case .reading: return "reading the text encoder"
            case .verifying: return "verifying"
            case .failed(let message): return "failed: \(message)"
            case .done: return "done"
            }
        }
    }

    @Published private(set) var phase: Phase = .idle

    /// A video model picked for its text encoder, read through and found
    /// to differ from the one chosen before: recorded only on the user's
    /// word (confirmChoice), since the pictures change with it.
    struct PendingChoice: Equatable {
        let videoModel: String
        let files: [String: SharedTextEncoder.FileMark]
    }

    @Published private(set) var pendingChoice: PendingChoice?
    let downloader = ModelDownloader()
    private var task: Task<Void, Never>?

    var isBusy: Bool {
        switch phase {
        case .listing, .downloading, .sharing, .comparing, .reading, .verifying: return true
        default: return false
        }
    }

    /// `videoModelPaths`: the registered video models, the one in use
    /// first - where a text encoder to share is looked for.
    func start(videoModelPaths: [String]) {
        guard !isBusy else { return }
        model.licenseAcceptedAt = model.licenseAcceptedAt ?? Date()
        phase = .listing
        task = Task { await run(videoModelPaths: videoModelPaths) }
    }

    func cancel() {
        task?.cancel()
        downloader.cancel()
        switch phase {
        case .comparing, .reading:
            // Busy until the task says it has stopped: it may already be
            // deleting the copy, which no cancellation stops, and nothing
            // else - a generation, another switch - may begin before that.
            break
        default:
            if isBusy { phase = .idle }
        }
    }

    /// Share with the Video Model…: gives up the model's own copy of the text
    /// encoder for the video model's (`named`, or the one holding the same
    /// files), once the two have been read through and found the same.
    /// Not while an image is generated in any window: the copy is what
    /// that generation reads. Returns why it cannot start, or nil once it
    /// has.
    @discardableResult
    func shareTextEncoder(videoModelPaths: [String], named: String? = nil) -> String? {
        guard !isBusy else { return String(localized: "The text encoder cannot be shared while the model is being set up.") }
        guard !AppModels.shared.isGeneratingImageAnywhere else {
            return SharedTextEncoder.SwitchError.generating.localizedDescription
        }
        // What an earlier switch left is settled first; a folder its
        // record does not account for stays, and stops this one.
        SharedTextEncoder.finishInterruptedSwitch(imageModel: model.directory, videoModelPaths: videoModelPaths)
        let leaving = SharedTextEncoder.ownFolder(ofImageModel: model.directory) + ".removing"
        guard !FileManager.default.fileExists(atPath: leaving) else {
            return SharedTextEncoder.SwitchError.leftover(leaving).localizedDescription
        }
        guard let offer = SharedTextEncoder.possibleSwitch(forImageModel: model.directory, videoModelPaths: videoModelPaths,
                                                           named: named) else {
            return SharedTextEncoder.SwitchError.nothingToGiveUp.localizedDescription
        }
        phase = .comparing(done: 0, total: 0)
        task = Task { await runShare(videoModel: offer.videoModel) }
        return nil
    }

    private func runShare(videoModel: String) async {
        let model = self.model
        do {
            let compared = try await Self.compare(imageModel: model.directory, videoModel: videoModel) { done, total in
                Task { @MainActor in
                    if case .comparing = self.phase { self.phase = .comparing(done: done, total: total) }
                }
            }
            try Task.checkCancellation()
            // A generation begun since reads the copy: it stays. (None
            // begins from here on: the form refuses while this runs.)
            guard !AppModels.shared.isGeneratingImageAnywhere else { throw SharedTextEncoder.SwitchError.generating }
            try await Task.detached(priority: .userInitiated) {
                try SharedTextEncoder.switchToShared(imageModel: model.directory, videoModel: videoModel, compared: compared)
                model.noteTextEncoderShared(from: SharedTextEncoder.folder(inVideoModel: videoModel))
            }.value
            phase = .idle
        } catch is CancellationError {
            phase = .idle
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    /// Off the main actor, and stopped by the task's cancellation.
    private nonisolated static func compare(
        imageModel: String, videoModel: String, progress: @escaping @Sendable (Int64, Int64) -> Void
) async throws -> SharedTextEncoder.Compared {
        try SharedTextEncoder.compareContents(imageModel: imageModel, videoModel: videoModel, progress: progress)
    }

    /// The same for one folder: every file's SHA-256 (read through unless
    /// known already).
    private nonisolated static func readThrough(
        _ folder: String, progress: @escaping @Sendable (Int64, Int64) -> Void
) async throws -> [String: SharedTextEncoder.FileMark] {
        let total = SharedTextEncoder.bytes(of: folder)
        return try SharedTextEncoder.fullFingerprint(of: folder) { progress($0, total) }
    }

    /// The text encoder of `videoModel`, read through, with the phase
    /// showing how far it is.
    private func textEncoderFiles(ofVideoModel videoModel: String) async throws -> [String: SharedTextEncoder.FileMark] {
        phase = .reading(done: 0, total: 0)
        return try await Self.readThrough(SharedTextEncoder.folder(inVideoModel: videoModel)) { done, total in
            Task { @MainActor in
                if case .reading = self.phase { self.phase = .reading(done: done, total: total) }
            }
        }
    }

    /// Use Another Video Model's: makes `videoModel` the one whose text
    /// encoder the model reads. Its files are read through first; when
    /// they are not the ones chosen before, it is recorded only if
    /// `confirmed` (the API's explicit request), and otherwise waits in
    /// pendingChoice for the user's word. Returns why it cannot start.
    @discardableResult
    func chooseTextEncoder(videoModel: String, confirmed: Bool = false) -> String? {
        guard !isBusy else { return String(localized: "The text encoder cannot be changed while the model is being set up.") }
        guard !AppModels.shared.isGeneratingImageAnywhere else {
            return String(localized: "The text encoder cannot be changed while an image is being generated.")
        }
        pendingChoice = nil
        phase = .reading(done: 0, total: 0)
        task = Task {
            let model = self.model
            do {
                let files = try await textEncoderFiles(ofVideoModel: videoModel)
                try Task.checkCancellation()
                let record = SharedTextEncoder.record(forImageModel: model.directory)
                if confirmed || record == nil || SharedTextEncoder.isSame(files, record?.files) {
                    try SharedTextEncoder.choose(videoModel: videoModel, files: files, forImageModel: model.directory)
                } else {
                    pendingChoice = PendingChoice(videoModel: videoModel, files: files)
                }
                phase = .idle
            } catch is CancellationError {
                phase = .idle
            } catch {
                phase = .failed(error.localizedDescription)
            }
        }
        return nil
    }

    /// The user's answer to pendingChoice. A yes is refused, and the
    /// choice kept waiting, while an image is generated in any window (one
    /// may have begun while the question was up) or the model is being
    /// set up. Returns why it was refused.
    @discardableResult
    func confirmChoice(_ accepted: Bool) -> String? {
        guard let choice = pendingChoice else { return nil }
        guard accepted else {
            pendingChoice = nil
            return nil
        }
        guard !isBusy else { return String(localized: "The text encoder cannot be changed while the model is being set up.") }
        guard !AppModels.shared.isGeneratingImageAnywhere else {
            return String(localized: "The text encoder cannot be changed while an image is being generated. Confirm again once the generation has ended.")
        }
        pendingChoice = nil
        do {
            try SharedTextEncoder.choose(videoModel: choice.videoModel, files: choice.files, forImageModel: model.directory)
            phase = .idle
        } catch {
            phase = .failed(error.localizedDescription)
        }
        return nil
    }

    private func run(videoModelPaths: [String]) async {
        let model = self.model
        do {
            if let problem = H3ImageModel.locationProblem(model.location) {
                throw H3ImageModel.SetupError.location(problem)
            }
            // Before the weights come down: what the model cannot do without.
            if model.sharesTextEncoder {
                // A copy that was being given up when the app last stopped.
                let directory = model.directory
                await Task.detached {
                    _ = SharedTextEncoder.finishInterruptedSwitch(imageModel: directory, videoModelPaths: videoModelPaths)
                }.value
            }
            let hasTextEncoder = model.hasTextEncoder
            let reading = model.textEncoderReading(in: videoModelPaths)
            let source = model.textEncoderSource(in: videoModelPaths)
            // With no video model's to read, MiniMax H3 Image is set up
            // anyway: it then makes images with a light text encoder.
            guard !model.sharesTextEncoder || hasTextEncoder || source != nil || reading != .needsChoice else {
                throw H3ImageModel.SetupError.textEncoderChoice
            }
            // What the record will say of the text encoder: nothing new for
            // one that was here already.
            var textEncoderNote: String?
            let hasTransformer = model.hasTransformer
            let transformerSource = model.usesVideoTransformer
                ? H3ImageModel.transformerSource(in: videoModelPaths) : nil
            guard !model.usesVideoTransformer || hasTransformer || transformerSource != nil else {
                throw H3ImageModel.SetupError.noVideoTransformer
            }
            var fetched = false
            if !model.weightsPresent { fetched = try await download() }
            try Task.checkCancellation()
            for file in model.smallFiles { try await model.fetchSmallFile(file) }
            try Task.checkCancellation()
            if !hasTextEncoder, let source {
                // A clone on the video model's volume; read in place from
                // another disk, where a copy would take its whole size again.
                let folder = SharedTextEncoder.folder(inVideoModel: source)
                try FileManager.default.createDirectory(atPath: model.directory, withIntermediateDirectories: true)
                // Not for a model already made to read a video model's.
                let recorded = SharedTextEncoder.record(forImageModel: model.directory) != nil
                if !recorded, SharedTextEncoder.copyIsClone(from: folder, to: model.directory) {
                    phase = .sharing
                    try await Task.detached(priority: .userInitiated) {
                        try model.shareTextEncoder(from: folder)
                    }.value
                    textEncoderNote = H3ImageModel.textEncoderNote(copiedFrom: folder)
                } else {
                    // One chosen before stays the choice, also while its
                    // disk is away and another holding the same is read.
                    // A new choice is recorded with its files' SHA-256,
                    // by which another video model can later be known to
                    // hold the same encoder.
                    if !recorded {
                        let files = try await textEncoderFiles(ofVideoModel: source)
                        try Task.checkCancellation()
                        try SharedTextEncoder.choose(videoModel: source, files: files, forImageModel: model.directory)
                    }
                    textEncoderNote = H3ImageModel.textEncoderNote(sharedFrom: folder)
                }
            }
            if !hasTransformer, let transformerSource {
                phase = .sharing
                try await Task.detached(priority: .userInitiated) {
                    try model.shareTransformer(from: transformerSource)
                }.value
            }
            try Task.checkCancellation()
            if fetched || !model.verified {
                phase = .verifying(done: 0, total: 0)
                // An encoder here from before: as the record was written
                // then, a copy of the video model first in the list.
                if textEncoderNote == nil, model.sharesTextEncoder, hasTextEncoder,
                   let first = SharedTextEncoder.candidates(in: videoModelPaths).first {
                    textEncoderNote = H3ImageModel.textEncoderNote(
                        copiedFrom: SharedTextEncoder.folder(inVideoModel: first))
                }
                try await model.verify(textEncoderNote: textEncoderNote, transformerSource: transformerSource) { done, total in
                    Task { @MainActor in
                        if case .verifying = self.phase { self.phase = .verifying(done: done, total: total) }
                    }
                }
            }
            try Task.checkCancellation()
            // Listed for every window, whether or not the sheet is open.
            if model.complete {
                ModelLibrary.registerImageModel(path: model.directory, name: model.displayName)
            }
            phase = .done
        } catch is CancellationError {
            phase = .idle
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    /// Save Location > Change…: where the model is downloaded to and looked
    /// for from now on (nil: the app's own folder). A folder named as the
    /// model's own is taken as that folder, not as the place for another
    /// inside it. Only while nothing of the model is at the present place
    /// (Remove All… first); a list entry left pointing there goes, and a
    /// model already complete at the new place is listed. Returns why not,
    /// or nil once changed.
    @discardableResult
    func setLocation(_ chosen: String?, library: ModelLibrary) -> String? {
        var location = chosen.map { (($0 as NSString).expandingTildeInPath as NSString).standardizingPath }
            ?? H3ImageModel.defaultLocation
        if (location as NSString).lastPathComponent == model.folderName {
            location = (location as NSString).deletingLastPathComponent
        }
        if location == model.location { return nil }
        guard !isBusy else { return String(localized: "The location cannot be changed while the model is being set up.") }
        guard !model.hasFiles else {
            return String(localized: "This model has files at its present location. To change the location, delete them first with \"Delete All…\".")
        }
        if let problem = H3ImageModel.locationProblem(location) { return problem }
        for entry in library.imageModels where entry.path == model.directory {
            library.removeImageModel(id: entry.id)
        }
        model.location = location
        phase = .idle
        if model.complete {
            ModelLibrary.registerImageModel(path: model.directory, name: model.displayName)
        }
        return nil
    }

    /// Returns whether any file was fetched or resumed.
    private func download() async throws -> Bool {
        var entries: [HFFileEntry] = []
        for folder in Set(model.weights.map { ($0.repoPath as NSString).deletingLastPathComponent }) {
            entries += try await ModelDownloader.fetchEntries(
                repo: model.weightsRepo, subpath: folder, revision: model.weightsRevision)
        }
        var wanted: [HFFileEntry] = []
        for weight in model.weights {
            guard var entry = entries.first(where: { $0.path == weight.repoPath }),
                  entry.size == weight.bytes, entry.sha256 == nil || entry.sha256 == weight.sha256 else {
                throw H3ImageModel.SetupError.listing(file: weight.repoPath)
            }
            entry.localPath = weight.localPath
            wanted.append(entry)
        }
        try Task.checkCancellation()
        let fetching = wanted.filter { model.fileSize($0.local) != $0.size }
        try SwiftVRModel.forgetProvenance(of: fetching.map(\.local),
                                          recordPath: model.path(H3ImageModel.provenanceFile))
        downloader.use(wanted)
        downloader.startDownload(destination: model.directory)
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

/// Set Up Image Model: what the license asks, the download, the check against
/// the pinned revisions, and what is installed.
struct H3ImageModelSetupView: View {
    @ObservedObject var library: ModelLibrary
    let model: H3ImageModel
    /// An image is being generated: the model's files stay.
    var busy = false
    var close: () -> Void

    @ObservedObject private var setup: H3ImageModelSetup
    @ObservedObject private var downloader: ModelDownloader
    @Environment(\.colorScheme) private var colorScheme
    @State private var agreed: Bool
    @State private var confirmingRemoval = false
    @State private var removalError: String?
    @State private var locationError: String?
    @State private var version = 0
    /// The folder's own text encoder can go for a video model's (it is a
    /// copy that takes space): looked up in the background.
    @State private var textEncoderSwitch: SharedTextEncoder.Switch?
    @State private var confirmingSwitch = false
    @State private var switchError: String?
    /// Counts the background looks at the folder, so the rows that read
    /// it are drawn again after each.
    @State private var looked = 0
    /// The question about setup.pendingChoice is up.
    @State private var confirmingChoice = false

    init(library: ModelLibrary, model: H3ImageModel = .h3, busy: Bool = false, close: @escaping () -> Void) {
        self.library = library
        self.model = model
        self.busy = busy
        self.close = close
        let setup = H3ImageModelSetup.of(model)
        _setup = ObservedObject(wrappedValue: setup)
        _downloader = ObservedObject(wrappedValue: setup.downloader)
        _agreed = State(initialValue: model.licenseAcceptedAt != nil)
    }

    private var palette: H3Palette { H3Palette(colorScheme) }
    private var installed: Bool { _ = version; _ = setup.phase; return model.complete }
    private var verified: Bool { _ = version; _ = setup.phase; return model.verified }
    private var registered: Bool {
        library.imageModels.contains { $0.path == model.directory }
    }
    /// The video models a text encoder can be shared from, the active first.
    private var videoModelPaths: [String] {
 ([library.activeModel].compactMap { $0 } + library.models).map(\.path)
    }

    private func gigabytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: H3Spacing.md) {
            HStack(alignment: .firstTextBaseline) {
                Text("Set Up the Image Model").font(.headline)
                Text(verbatim: model.displayName).font(.headline).foregroundStyle(palette.textSecondary)
            }
            Group {
                if model.usesVideoTransformer {
                    Text("Uses the still-image model \"P-H3-Image\" (Pruna AI) by applying its LoRA to the DiT (FL2VA) of an installed video model. Downloads the LoRA and the text encoder and VAE (int8) from \(model.weightsRepo) on Hugging Face (revision \(String(model.weightsRevision.prefix(8))), \(model.weightsRevisionDate)) and checks each file's SHA-256 against the record of that revision. About \(gigabytes(model.downloadBytes)) is placed in \"\(model.directory)\". The video model's DiT is copied (on the same disk this takes no extra space). Images take about twice as long as with P-H3-Image's own DiT.")
                } else if model.kind == .ph3 {
                    Text("Downloads the weights of the still-image model \"P-H3-Image\" (Pruna AI's image model based on MiniMax H3; the DiT, the text encoder and the VAE, all int8) from \(model.weightsRepo) on Hugging Face (for ComfyUI, revision \(String(model.weightsRevision.prefix(8))), \(model.weightsRevisionDate)) and checks each file's SHA-256 against the record of that revision. About \(gigabytes(model.downloadBytes)) is placed in \"\(model.directory)\". No video model is needed. It makes images from text and edits pictures with up to 8 reference images.")
                } else {
                    Text("Downloads the weights of the still-image model \"MiniMax H3 Image\" from \(model.weightsRepo) on Hugging Face (the int8 version for ComfyUI, revision \(String(model.weightsRevision.prefix(8))), \(model.weightsRevisionDate)) and checks each file's SHA-256 against the record of that revision. About \(gigabytes(model.downloadBytes)) is placed in \"\(model.directory)\". The text encoder is that of a video model you already have: copied when the video model is on the same disk (this takes no extra space), and read where the video model keeps it, without a copy, when it is on another disk.")
                }
            }
            .font(.caption).foregroundStyle(palette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            licenseNotice
            Toggle(isOn: $agreed) {
                Text("I have read the notes above and the license text. I will not use it in an excluded territory and will follow its conditions")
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
            if let locationError {
                Text(locationError).font(.caption).foregroundStyle(palette.errorColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let switchError {
                Text(switchError).font(.caption).foregroundStyle(palette.errorColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            footer
        }
        .padding(H3Spacing.lg)
        .frame(width: 640, height: 680)
        .background(palette.canvas)
        .onChange(of: setup.phase) { _, _ in version += 1 }
        .alert("Delete the Image Model", isPresented: $confirmingRemoval) {
            Button("Delete", role: .destructive) { remove() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Deletes the downloaded image model (\(gigabytes(model.bytesOnDisk())) in all) and removes it from the list. Using it again needs another download. Video models are not affected.")
        }
        .alert("Share the Video Model's Text Encoder", isPresented: $confirmingSwitch, presenting: textEncoderSwitch) { offer in
            Button("Compare and Share", role: .destructive) {
                switchError = setup.shareTextEncoder(videoModelPaths: videoModelPaths, named: offer.videoModel)
            }
            Button("Cancel", role: .cancel) {}
        } message: { offer in
            Text("Reads through the copy of the text encoder in this image model's folder (about \(gigabytes(offer.freedBytes))) and the one of the video model \"\(videoModelName(offer.videoModel))\", and checks that their contents (SHA-256) are the same. If they are, the copy is deleted and the video model's is read from then on. If not, nothing is changed. The comparison takes a few minutes.")
        }
        .onChange(of: setup.pendingChoice) { _, choice in
            if choice != nil { confirmingChoice = true }
        }
        .alert("Change the Text Encoder", isPresented: $confirmingChoice, presenting: setup.pendingChoice) { _ in
            // Refused while an image is generated: the choice stays
            // waiting (the row below), to be confirmed once it has ended.
            Button("Change", role: .destructive) { switchError = setup.confirmChoice(true) }
            Button("Cancel", role: .cancel) { setup.confirmChoice(false) }
        } message: { choice in
            Text("The text encoder of the video model \"\(videoModelName(choice.videoModel))\" is not the one read so far (its SHA-256 differs). The same prompt and seed will give a different image than before.")
        }
        .task(id: version) {
            guard model.sharesTextEncoder else { return }
            let directory = model.directory, paths = videoModelPaths
            let busy = setup.isBusy
            textEncoderSwitch = await Task.detached {
                // What a switch cut short left behind (not while one runs).
                if !busy { _ = SharedTextEncoder.finishInterruptedSwitch(imageModel: directory, videoModelPaths: paths) }
                return SharedTextEncoder.possibleSwitch(forImageModel: directory, videoModelPaths: paths)
            }.value
            looked += 1
        }
    }

    /// The name a video model folder is listed under.
    private func videoModelName(_ path: String) -> String {
        library.models.first { $0.path == path }?.name ?? (path as NSString).lastPathComponent
    }

    /// The menu's pick: its files are read through; it is taken at once
    /// when they are the ones chosen before, and asked about when not.
    private func pick(_ path: String) {
        switchError = setup.chooseTextEncoder(videoModel: path)
    }

    private var licenseNotice: some View {
        HStack(alignment: .top, spacing: H3Spacing.sm) {
            Image(systemName: "doc.text.magnifyingglass").foregroundStyle(palette.accent)
            VStack(alignment: .leading, spacing: 4) {
                if model.kind == .ph3 {
                    Text("P-H3-Image is under the \"\(model.licenseName)\", the same agreement as the video model (MiniMax H3). The parts of its text encoder that come from Qwen3-VL-4B are under the Apache License 2.0. The main conditions are:")
                        .font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("• It may not be used in the EU, the UK, the Republic of Korea or the USA (Japan is within the territory).")
                        Text("• If your commercial products and services make more than USD 20 million a year, you need MiniMax's prior written authorization.")
                        Text("• Products and services built with this model show \"Powered by MiniMax H3\".")
                        Text("• An image is disclosed as machine-generated when it is published.")
                        Text("• It may not be used to improve other AI models, and some uses are prohibited (Exhibit A).")
                    }
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("MiniMax H3 Image is covered by the \"\(model.licenseName)\". It is a different agreement from the video model's (MiniMax H3). Its main conditions:")
                        .font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("• Neither the model nor the images made with it may be used in the EU, the UK, the Republic of Korea or the USA (Japan is within the applicable territory).")
                        Text("• A prior written authorization from MiniMax is required above 1 million USD of annualized revenue, or when offering it to third parties as a hosted service.")
                        Text("• A commercial product or service displays \"MiniMax-H3-Image\".")
                        Text("• An image is disclosed as machine-generated when it is published.")
                        Text("• It may not be used to train or improve other AI models. Some uses are prohibited (Exhibit A).")
                    }
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                }
                Text("This is a summary, not the agreement itself. Read the text and judge for yourself (with a professional if needed) which conditions apply to your use. The app saves the text beside the weights.")
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: H3Spacing.md) {
                    Link("License Text (That Revision)", destination: model.licenseURL)
                    if let authorizationURL = model.authorizationURL {
                        Link("Authorization Requests (MiniMax)", destination: authorizationURL)
                    }
                }
                .font(.caption)
                HStack(spacing: H3Spacing.md) {
                    if model.kind == .ph3 {
                        Link("Original model (Pruna AI)", destination: model.officialURL)
                    } else {
                        Link("Original Model (MiniMax)", destination: model.officialURL)
                    }
                    Link("Source (Hugging Face)", destination: model.weightsURL)
                }
                .font(.caption)
            }
        }
        .padding(H3Spacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
    }

    private var verificationText: String {
        if verified, let record = model.provenance {
            return String(localized: "SHA-256 matches that version's record (checked \(record.verifiedAt.formatted(date: .numeric, time: .shortened)))")
        }
        if model.weightsPresent {
            return String(localized: "Not checked yet (\"Check against source\" does it)")
        }
        return String(localized: "Not yet")
    }

    private var statusRows: some View {
        Grid(alignment: .leading, horizontalSpacing: H3Spacing.md, verticalSpacing: 6) {
            GridRow {
                Text("Location").font(.caption).foregroundStyle(palette.textSecondary)
                locationRow
            }
            GridRow {
                Text("Weights").font(.caption).foregroundStyle(palette.textSecondary)
                Text(model.weightsPresent ? String(localized: "Downloaded") : String(localized: "Not yet")).font(.caption)
            }
            GridRow {
                Text("Check").font(.caption).foregroundStyle(palette.textSecondary)
                Text(verificationText).font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if model.usesVideoTransformer {
                GridRow {
                    Text("DiT").font(.caption).foregroundStyle(palette.textSecondary)
                    Text(transformerText).font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if model.sharesTextEncoder {
                GridRow {
                    Text("Text encoder").font(.caption).foregroundStyle(palette.textSecondary)
                    textEncoderRow
                }
            }
            if model.sharesTextEncoder && model.hasTextEncoder {
                GridRow {
                    Text("Disk use").font(.caption).foregroundStyle(palette.textSecondary)
                    Text("\(gigabytes({ _ = version; return model.bytesOnDisk() }())) (including the copied text encoder; on the same disk only the download takes real space)")
                        .font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                GridRow {
                    Text("Disk use").font(.caption).foregroundStyle(palette.textSecondary)
                    Text(verbatim: gigabytes({ _ = version; return model.bytesOnDisk() }())).font(.caption)
                }
            }
            if let accepted = model.licenseAcceptedAt {
                GridRow {
                    Text("Licenses").font(.caption).foregroundStyle(palette.textSecondary)
                    Text("Notice confirmed on \(accepted.formatted(date: .numeric, time: .shortened))").font(.caption)
                }
            }
        }
    }

    /// Whether Save Location can change: nothing is being set up, and nothing
    /// of the model is at the present place.
    private var canChangeLocation: Bool {
        _ = version; _ = setup.phase
        return !setup.isBusy && !busy && !model.hasFiles
    }

    private var locationRow: some View {
        let canChange = canChangeLocation
        let lockedHelp = String(localized: "This model has files at its present location. To change the location, delete them first with \"Delete All…\".")
        return HStack(spacing: H3Spacing.sm) {
            Text(verbatim: model.directory).font(.caption)
                .lineLimit(1).truncationMode(.middle)
                .textSelection(.enabled)
                .help(model.directory)
            Button("Change…") { chooseLocation() }
                .controlSize(.small)
                .disabled(!canChange)
                .help(canChange ? String(localized: "Choose the folder to keep this model in, on another disk for example. A \"\(model.folderName)\" folder is made inside it")
                                : lockedHelp)
            if !model.usesDefaultLocation {
                Button("Use Default") { setLocation(nil) }
                    .controlSize(.small)
                    .disabled(!canChange)
                    .help(canChange ? String(localized: "Goes back to the app's default location (\(H3ImageModel.defaultLocation))") : lockedHelp)
            }
        }
    }

    private func chooseLocation() {
        let message = String(localized: "Choose the folder to keep \"\(model.displayName)\" in. A \"\(model.folderName)\" folder is made inside it.")
        guard let path = chooseDirectory(canCreate: true, message: message) else { return }
        setLocation(path)
    }

    private func setLocation(_ path: String?) {
        locationError = setup.setLocation(path, library: library)
        version += 1
    }

    private var transformerText: String {
        _ = version; _ = setup.phase
        if model.hasTransformer { return String(localized: "Copied from the video model") }
        if H3ImageModel.transformerSource(in: videoModelPaths) != nil {
            return String(localized: "Copied from an installed video model (FL2VA)")
        }
        return String(localized: "No video model. Install a video model (MiniMax-H3) first")
    }

    private var textEncoderText: String {
        _ = version; _ = setup.phase; _ = looked
        if model.hasTextEncoder {
            return String(localized: "Copied")
        }
        let record = SharedTextEncoder.record(forImageModel: model.directory)
        switch model.textEncoderReading(in: videoModelPaths) {
        case .shared(let source):
            if let record, record.videoModel != source {
                return String(localized: "Reading the one of the video model \"\(videoModelName(source))\" (the one chosen, of \"\(videoModelName(record.videoModel))\", was not found, and this one has the same contents)")
            }
            if record == nil,
               SharedTextEncoder.copyIsClone(from: SharedTextEncoder.folder(inVideoModel: source), to: model.directory) {
                return String(localized: "Will be copied from an installed video model")
            }
            return String(localized: "Read from the video model \"\(videoModelName(source))\" (no copy is made)")
        case .needsChoice:
            return String(localized: "The text encoder of the video model chosen, \"\(videoModelName(record?.videoModel ?? ""))\", was not found. Those of the other video models are not known to have the same contents, so none is taken automatically (different contents give a different image for the same seed). Choose which to use")
        case .missing, .own:
            if let record {
                return String(localized: "The text encoder of the video model chosen, \"\(videoModelName(record.videoModel))\", was not found. Connect its disk, or install a video model")
            }
            return String(localized: "No video model. Install a video model (MiniMax-H3) first")
        }
    }

    /// The video models whose text encoder could be chosen in place of the
    /// one read now (all that have one, when one must be chosen).
    private var otherTextEncoderSources: [String] {
        _ = version; _ = setup.phase
        guard !model.hasTextEncoder, SharedTextEncoder.record(forImageModel: model.directory) != nil else { return [] }
        let source = model.textEncoderSource(in: videoModelPaths)
        return SharedTextEncoder.candidates(in: videoModelPaths).filter { $0 != source }
    }

    private var textEncoderNeedsChoice: Bool {
        _ = version; _ = setup.phase
        return model.textEncoderReading(in: videoModelPaths) == .needsChoice
    }

    @ViewBuilder private var textEncoderRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(textEncoderText).font(.caption)
                .foregroundStyle(textEncoderNeedsChoice ? palette.errorColor : palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            if model.hasTextEncoder, let offer = textEncoderSwitch {
                HStack(spacing: H3Spacing.sm) {
                    Button("Share the Video Model's…") { confirmingSwitch = true }
                        .controlSize(.small)
                        .disabled(setup.isBusy || busy)
                        .help("Deletes the copy in this folder and reads the text encoder of the video model \"\(videoModelName(offer.videoModel))\". Before deleting, the contents are checked to be the same")
                    Text("The copy takes about \(gigabytes(offer.freedBytes))").font(.caption)
                        .foregroundStyle(palette.textSecondary)
                }
            } else if !otherTextEncoderSources.isEmpty {
                Menu(textEncoderNeedsChoice ? String(localized: "Choose the Video Model to Use") : String(localized: "Use Another Video Model's")) {
                    ForEach(otherTextEncoderSources, id: \.self) { path in
                        Button(videoModelName(path)) { pick(path) }
                    }
                }
                .controlSize(.small)
                .fixedSize()
                .disabled(setup.isBusy || busy)
                .help("Reads through the text encoder of the video model you pick. If its contents (SHA-256) are the same as before, it is taken at once. If they differ, the same seed gives a different image, so you are asked before it changes")
            }
            if let choice = setup.pendingChoice, !confirmingChoice {
                HStack(spacing: H3Spacing.sm) {
                    Text("The change to the one of the video model \"\(videoModelName(choice.videoModel))\" is waiting to be confirmed").font(.caption)
                        .foregroundStyle(palette.textSecondary)
                    Button("Confirm…") { confirmingChoice = true }
                        .controlSize(.small)
                        .disabled(setup.isBusy || busy)
                    Button("Discard") { setup.confirmChoice(false) }
                        .controlSize(.small)
                }
            }
            if let leftover = { _ = version; _ = setup.phase; _ = looked; return SharedTextEncoder.leftover(inImageModel: model.directory) }(),
               !setup.isBusy {
                if leftover.recognized {
                    HStack(spacing: H3Spacing.sm) {
                        Text("A copy that could not be fully deleted (about \(gigabytes(leftover.bytes))) is left in the folder").font(.caption)
                            .foregroundStyle(palette.textSecondary)
                        Button("Clean Up") { version += 1 }
                            .controlSize(.small)
                            .help("Deletes the rest when the text encoder of a video model known to have the same contents can be read; puts the copy back when nothing else can be read and the copy is whole")
                    }
                } else {
                    Text("A folder \"text_encoder.removing\" (about \(gigabytes(leftover.bytes))) is left, but it does not match the record of a switch, so the app neither deletes it nor puts it back. Check what it holds with \"Show in Finder\" and delete it if you do not need it")
                        .font(.caption).foregroundStyle(palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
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
        case .sharing:
            HStack {
                ProgressView().controlSize(.small)
                if model.usesVideoTransformer {
                    Text("Copying the video model's DiT…").font(.caption).foregroundStyle(palette.textSecondary)
                } else {
                    Text("Copying the text encoder…").font(.caption).foregroundStyle(palette.textSecondary)
                }
            }
        case .comparing(let done, let total):
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: Double(done), total: Double(max(total, 1)))
                Text("Comparing the contents of the copy and the video model's text encoder (\(gigabytes(done)) / \(gigabytes(total)))…")
                    .font(.caption).foregroundStyle(palette.textSecondary).monospacedDigit()
            }
        case .reading(let done, let total):
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: Double(done), total: Double(max(total, 1)))
                Text("Reading through the video model's text encoder to record its contents (SHA-256) (\(gigabytes(done)) / \(gigabytes(total)))…")
                    .font(.caption).foregroundStyle(palette.textSecondary).monospacedDigit()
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
            Text("The image model is ready. Switch the panel from Video to Image to generate.")
                .font(.caption).foregroundStyle(palette.textSecondary)
        case .idle:
            if let problem = locationProblem {
                Text(problem).font(.caption).foregroundStyle(palette.errorColor)
                    .fixedSize(horizontal: false, vertical: true)
            } else if !model.weightsPresent {
                let space = downloadSpaceCheck(needed: model.downloadBytes, destination: model.directory)
                Text(space.text).font(.caption)
                    .foregroundStyle(space.fits ? palette.textSecondary : palette.errorColor)
                    .fixedSize(horizontal: false, vertical: true)
            } else if installed && !registered {
                Text("Downloaded. \"Add to List\" makes it available.")
                    .font(.caption).foregroundStyle(palette.textSecondary)
            }
        }
    }

    /// Why nothing can be downloaded to the chosen place, if so.
    private var locationProblem: String? {
        _ = version; _ = setup.phase
        return H3ImageModel.locationProblem(model.location)
    }

    private var footer: some View {
        HStack {
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: model.directory)])
            }
            .disabled(!FileManager.default.fileExists(atPath: model.directory))
            Button("Delete All…") { confirmingRemoval = true }
                .disabled(setup.isBusy || busy
                          || !FileManager.default.fileExists(atPath: model.directory))
            Spacer()
            Button("Close") { close() }
                .keyboardShortcut(.cancelAction)
            if setup.isBusy {
                Button("Cancel") { setup.cancel() }
            } else if !installed {
                Button(model.weightsPresent ? String(localized: "Set Up the Rest") : String(localized: "Download")) {
                    setup.start(videoModelPaths: videoModelPaths)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!agreed || locationProblem != nil)
            } else if !verified {
                Button("Check against source") { setup.start(videoModelPaths: videoModelPaths) }
                    .buttonStyle(.borderedProminent)
                    .disabled(!agreed)
                    .help("Compares the SHA-256 of the files here with that revision’s record and writes the result into the model folder")
            } else if !registered {
                Button("Add to List") { registerIfComplete() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!agreed)
            }
        }
    }

    private func registerIfComplete() {
        guard model.complete else { return }
        ModelLibrary.registerImageModel(path: model.directory, name: model.displayName)
        version += 1
    }

    private func remove() {
        do {
            for entry in library.imageModels where entry.path == model.directory {
                library.removeImageModel(id: entry.id)
            }
            try model.removeAll()
            removalError = nil
        } catch {
            removalError = String(localized: "Could not delete it (details: \(error.localizedDescription))")
        }
        version += 1
    }
}
