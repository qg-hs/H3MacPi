import Foundation
import H3Engine
import SwiftUI
import UniformTypeIdentifiers

// Importing quantized (GGUF) checkpoints as a model folder the engine loads
// like a released one: FL2VA/ (and optionally Ref2VA/) with the DiT and text
// encoder from GGUF files and everything else - tokenizer, processor, VAEs,
// configs - cloned from a registered model. On APFS, FileManager.copyItem
// clones, so those copies take no extra space while the base model exists
// and stay valid if it is deleted later. The text encoder is rewritten
// with only the 50 layers the engine reads, and a text encoder without a
// vision tower gets the base model's (extracted, about 1.1 GB).
// The DiT can also be a single ComfyUI safetensors file with int8 (+
// ConvRot) linears - the engine restores the plain weights as it reads
// them - placed as model.safetensors.

let ggufTypes: [UTType] = [UTType(filenameExtension: "gguf") ?? .data]
/// What the import's file pickers offer: GGUF, and safetensors for a
/// ComfyUI int8 DiT.
let importFileTypes: [UTType] = ggufTypes + [UTType(filenameExtension: "safetensors") ?? .data]

/// Where imported models go: beside the default model folder, outside the
/// folders macOS asks permission for.
let importedModelsDirectory = h3MacPiSupportDirectory + "/Imported"

/// Written into an imported model folder: where its parts came from.
struct ModelImportManifest: Codable {
    struct Part: Codable {
        var role: String
        var file: String
        var source: String
        var type: String
        var bytes: UInt64
    }
    var importedAt: Date
    var baseModel: String
    var parts: [Part]
    /// "hyperflow" when the DiT is HyperFlow H3 Flash (H3ModelFamily);
    /// absent for plain H3 and in imports from before 0.8.
    var family: String? = nil

    static let fileName = "h3c-import.json"

    static func load(modelPath: String) -> ModelImportManifest? {
        let url = URL(fileURLWithPath: modelPath).appendingPathComponent(fileName)
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(ModelImportManifest.self, from: data)
    }

    func save(modelPath: String) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(self).write(
            to: URL(fileURLWithPath: modelPath).appendingPathComponent(Self.fileName))
    }

    /// e.g. "DiT Q8_0 · Text Q8_0" for the model list.
    var summary: String {
        let list = parts.filter { $0.role != "vision" }.map { part in
            let label = part.role == "textEncoder" ? String(localized: "Text") :
                part.role == "ref2va" ? "Ref2VA" : "DiT"
            return "\(label) \(part.type)"
        }
        return ((family == H3ModelFamily.hyperflow.rawValue ? ["HyperFlow"] : []) + list)
            .joined(separator: itemSeparator)
    }
}

/// One picked file and what h3_gguf_inspect found in it.
struct ImportPick: Equatable, Identifiable {
    let path: String
    let info: H3GGUFInfo?
    let error: String?
    /// A still-image DiT (MiniMax H3 Image): readable, but no part of a
    /// video model.
    let stillImage: Bool
    var id: String { path }

    init(path: String) {
        self.path = path
        do {
            let inspected = try H3GGUFInfo.inspect(path: path)
            stillImage = inspected.stillImage
            info = stillImage ? nil : inspected
            error = stillImage ? "a still-image DiT" : nil
        } catch {
            info = nil
            stillImage = false
            self.error = error.localizedDescription
        }
    }

    var fileName: String { (path as NSString).lastPathComponent }
    var isSafetensors: Bool { path.lowercased().hasSuffix(".safetensors") }
    /// The name a DiT file gets in a model's transformer folder (the
    /// engine tells the formats apart by it).
    var transformerFileName: String { isSafetensors ? "model.safetensors" : "model.gguf" }
    /// Why a file that could not be inspected is left out.
    var unreadableReason: String {
        if stillImage {
            return String(localized: "A still-image model (MiniMax H3 Image), so it is not used for a video model. Add it with \"Add Image Model Folder…\" in image mode")
        }
        return isSafetensors ? String(localized: "Not a DiT in ComfyUI's int8 format, so it is not used (the only safetensors layout that can be imported)")
                      : String(localized: "Cannot be read as GGUF, so it is not used")
    }

    /// A DiT file's own guess at which transformer it is: the two have the
    /// same tensors, so only the file name or general.name tells them apart.
    var looksLikeRef2VA: Bool {
        let text = (fileName + " " + (info?.name ?? "")).lowercased()
        return text.contains("ref2v")
    }
}

/// Where the vision tower of an import comes from.
enum ImportVisionSource: Equatable {
    case inTextEncoder          // the text-encoder GGUF holds it
    case file(ImportPick)       // an mmproj GGUF
    case extractFromBase        // copied out of the base model's text encoder
    case cloneFromBase(String)  // the base model's own vision file, cloned
    case baseTextEncoder        // the whole base text encoder is used
    case none
}

/// A stop request the trim/extract C routines poll from their own thread.
final class ImportCancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
    func set(_ newValue: Bool) { lock.lock(); value = newValue; lock.unlock() }
}

@MainActor
final class ModelImporter: ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var step: String = ""
    @Published private(set) var fraction: Double?
    @Published var errorMessage: String?
    private var task: Task<Void, Never>?
    private let cancelFlag = ImportCancelFlag()
    private var cancelled: Bool { cancelFlag.isSet }

    struct Request {
        var name: String
        var dit: ImportPick
        var ref2vaDit: ImportPick?
        var textEncoder: ImportPick?
        var vision: ImportVisionSource
        var base: H3ModelEntry
        /// No text encoder (Qwen3-VL-32B) and no vision tower in the model:
        /// it is used with a light text encoder (text to video) only.
        var withoutTextEncoder = false
        /// The model folder to fill; default a new one under Imported. It
        /// may exist already holding only the downloads (see
        /// importDownloadFolderName), which are left in place.
        var outputPath: String? = nil
    }

    func start(_ request: Request, onFinished: @escaping (String) -> Void) {
        guard !isRunning else { return }
        isRunning = true
        cancelFlag.set(false)
        errorMessage = nil
        task = Task {
            do {
                let path = try await run(request)
                onFinished(path)
            } catch is CancellationError {
                // the user stopped it - the partial folder is already gone
            } catch {
                NSLog("H3MacPi: GGUF import failed: %@", error.localizedDescription)
                errorMessage = String(localized: "Could not import (details: \(error.localizedDescription))")
            }
            isRunning = false
            step = ""
            fraction = nil
        }
    }

    func cancel() {
        cancelFlag.set(true)
        task?.cancel()
    }

    /// The same import, awaited (for the automation API).
    func importNow(_ request: Request) async throws -> String {
        guard !isRunning else { throw CancellationError() }
        isRunning = true
        cancelFlag.set(false)
        defer { isRunning = false; step = ""; fraction = nil }
        return try await run(request)
    }

    private func run(_ request: Request) async throws -> String {
        let fm = FileManager.default
        let root = request.outputPath ?? Self.uniqueFolder(name: request.name)
        // A folder named after the import is one directly in Imported.
        if request.outputPath == nil, URL(fileURLWithPath: root).standardized.deletingLastPathComponent().path
            != URL(fileURLWithPath: importedModelsDirectory).standardized.path {
            throw CocoaError(.fileWriteInvalidFileName, userInfo: [NSFilePathErrorKey: root])
        }
        if let existing = try? fm.contentsOfDirectory(atPath: root),
           existing.contains(where: { $0 != importDownloadFolderName && $0 != ".DS_Store" }) {
            throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: root])
        }
        try fm.createDirectory(atPath: root, withIntermediateDirectories: true)
        do {
            try await fill(root: root, request)
            return root
        } catch {
            // Everything this import made goes; downloads kept in the
            // folder stay for another try.
            for name in (try? fm.contentsOfDirectory(atPath: root)) ?? [] where name != importDownloadFolderName {
                try? fm.removeItem(atPath: root + "/" + name)
            }
            if ((try? fm.contentsOfDirectory(atPath: root)) ?? []).isEmpty { try? fm.removeItem(atPath: root) }
            throw error
        }
    }

    /// A folder name under Imported not taken yet, for a default.
    static func suggestedFolder(name: String) -> String { uniqueFolder(name: name) }

    private func fill(root: String, _ request: Request) async throws {
        let fm = FileManager.default
        let base = request.base.path
        var parts: [ModelImportManifest.Part] = []
        // Polled from the C routines' own thread: no main-actor state here.
        let flag = cancelFlag
        let isCancelled: @Sendable () -> Bool = { flag.isSet }

        // FL2VA: everything but the DiT weights and the text encoder from the
        // base model (clones).
        step = String(localized: "Cloning the shared parts from the base model")
        let fl2va = root + "/FL2VA"
        try fm.createDirectory(atPath: fl2va + "/transformer", withIntermediateDirectories: true)
        for item in ["tokenizer", "processor", "video_vae", "audio_vae", "model_index.json"] {
            try Self.cloneIfPresent(base + "/FL2VA/" + item, to: fl2va + "/" + item)
        }
        try fm.copyItem(atPath: base + "/FL2VA/transformer/config.json",
                        toPath: fl2va + "/transformer/config.json")
        try checkCancelled()

        step = String(localized: "Placing the DiT")
        let ditFile = request.dit.transformerFileName
        try fm.copyItem(atPath: request.dit.path, toPath: fl2va + "/transformer/" + ditFile)
        parts.append(.init(role: "dit", file: "FL2VA/transformer/" + ditFile,
                           source: request.dit.fileName, type: request.dit.info?.mainType ?? "",
                           bytes: request.dit.info?.fileBytes ?? 0))
        try checkCancelled()

        // Text encoder: the GGUF trimmed to 50 layers, or the base model's;
        // none for a model used with a light text encoder only.
        let textEncoder = fl2va + "/text_encoder"
        if request.withoutTextEncoder {
            // Nothing: the folder's absence is what says so.
        } else if let te = request.textEncoder, let info = te.info {
            try fm.createDirectory(atPath: textEncoder, withIntermediateDirectories: true)
            if info.textLayers > 50 {
                step = String(localized: "Trimming the text encoder to 50 layers")
                fraction = 0
                try await H3GGUFTools.trimTextEncoder(
                    source: te.path, output: textEncoder + "/model.gguf", layers: 50,
                    progress: { value in Task { @MainActor in self.fraction = value } },
                    isCancelled: isCancelled)
                fraction = nil
            } else {
                step = String(localized: "Placing the text encoder")
                try fm.copyItem(atPath: te.path, toPath: textEncoder + "/model.gguf")
            }
            parts.append(.init(role: "textEncoder", file: "FL2VA/text_encoder/model.gguf",
                               source: te.fileName, type: info.mainType,
                               bytes: (try? fm.attributesOfItem(atPath: textEncoder + "/model.gguf")[.size]
                                       as? UInt64) ?? 0))
            switch request.vision {
            case .file(let vision):
                step = String(localized: "Placing the vision part")
                try fm.copyItem(atPath: vision.path, toPath: textEncoder + "/mmproj.gguf")
                parts.append(.init(role: "vision", file: "FL2VA/text_encoder/mmproj.gguf",
                                   source: vision.fileName, type: vision.info?.mainType ?? "",
                                   bytes: vision.info?.fileBytes ?? 0))
            case .extractFromBase:
                step = String(localized: "Extracting the vision part from the base model")
                fraction = 0
                try await H3GGUFTools.extractTensors(
                    componentDirectory: base + "/FL2VA/text_encoder", prefix: "model.visual.",
                    output: textEncoder + "/vision.safetensors",
                    progress: { value in Task { @MainActor in self.fraction = value } },
                    isCancelled: isCancelled)
                fraction = nil
                parts.append(.init(role: "vision", file: "FL2VA/text_encoder/vision.safetensors",
                                   source: request.base.name, type: "BF16",
                                   bytes: (try? fm.attributesOfItem(atPath: textEncoder + "/vision.safetensors")[.size]
                                           as? UInt64) ?? 0))
            case .cloneFromBase(let source):
                step = String(localized: "Placing the vision part")
                let name = (source as NSString).lastPathComponent
                try fm.copyItem(atPath: source, toPath: textEncoder + "/" + name)
                parts.append(.init(role: "vision", file: "FL2VA/text_encoder/" + name,
                                   source: request.base.name,
                                   type: name.hasSuffix(".gguf") ? "GGUF" : "BF16",
                                   bytes: (try? fm.attributesOfItem(atPath: source)[.size] as? UInt64) ?? 0))
            case .inTextEncoder, .baseTextEncoder, .none:
                break
            }
        } else {
            step = String(localized: "Cloning the shared parts from the base model")
            try fm.copyItem(atPath: base + "/FL2VA/text_encoder", toPath: textEncoder)
        }
        try checkCancelled()

        // Ref2VA: its own DiT, the rest shared with FL2VA (clones).
        if let ref = request.ref2vaDit {
            step = String(localized: "Placing Ref2VA")
            let ref2va = root + "/Ref2VA"
            try fm.createDirectory(atPath: ref2va + "/transformer", withIntermediateDirectories: true)
            // The shared-parts download has only Ref2VA's two own files.
            func refSource(_ item: String) -> String {
                fm.fileExists(atPath: base + "/Ref2VA/" + item) ? base + "/Ref2VA/" + item : base + "/FL2VA/" + item
            }
            for item in ["tokenizer", "processor", "video_vae", "audio_vae", "model_index.json"] {
                try Self.cloneIfPresent(refSource(item), to: ref2va + "/" + item)
            }
            try fm.copyItem(atPath: refSource("transformer/config.json"),
                            toPath: ref2va + "/transformer/config.json")
            // A merge serving as both transformers is the FL2VA file again
            // (a clone on the same disk).
            let refFile = ref.transformerFileName
            try fm.copyItem(atPath: ref.path, toPath: ref2va + "/transformer/" + refFile)
            if !request.withoutTextEncoder {
                try fm.copyItem(atPath: textEncoder, toPath: ref2va + "/text_encoder")
            }
            parts.append(.init(role: "ref2va", file: "Ref2VA/transformer/" + refFile,
                               source: ref.fileName, type: ref.info?.mainType ?? "",
                               bytes: ref.info?.fileBytes ?? 0))
        }

        try ModelImportManifest(importedAt: Date(), baseModel: request.base.name, parts: parts,
                                family: request.dit.info?.hyperflow == true
                                    ? H3ModelFamily.hyperflow.rawValue : nil)
            .save(modelPath: root)
    }

    private func checkCancelled() throws {
        if cancelled || Task.isCancelled { throw CancellationError() }
    }

    private static func cloneIfPresent(_ source: String, to destination: String) throws {
        guard FileManager.default.fileExists(atPath: source) else { return }
        try FileManager.default.copyItem(atPath: source, toPath: destination)
    }

    private static func uniqueFolder(name: String) -> String {
        let cleaned = name.replacingOccurrences(of: "/", with: "-")
            .trimmingCharacters(in: .whitespaces)
        // "." and ".." name no folder (they would be Imported itself or the
        // folder above it): the default, as for an empty name.
        let stem = importedModelsDirectory + "/"
            + (cleaned.isEmpty || cleaned == "." || cleaned == ".." ? "MiniMax-H3 GGUF" : cleaned)
        var candidate = stem
        var number = 2
        while FileManager.default.fileExists(atPath: candidate) {
            candidate = stem + " \(number)"
            number += 1
        }
        return candidate
    }
}

/// The size of a base model's text encoder files (what an import without
/// a text-encoder GGUF clones from it).
func baseTextEncoderBytes(_ model: H3ModelEntry) -> Int64 {
    let directory = model.path + "/FL2VA/text_encoder"
    return ((try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? []).reduce(0) { total, name in
        total + (((try? FileManager.default.attributesOfItem(atPath: directory + "/" + name))?[.size] as? NSNumber)?.int64Value ?? 0)
    }
}

/// The base model must have every part an import leaves out.
func isUsableImportBase(_ model: H3ModelEntry) -> Bool {
    let fm = FileManager.default
    let fl2va = model.path + "/FL2VA/"
    // Not its text encoder: an import may leave it out (a light text
    // encoder) or bring its own GGUF; the plan says when it is needed.
    return ["tokenizer", "video_vae", "audio_vae", "transformer/config.json"]
        .allSatisfy { fm.fileExists(atPath: fl2va + $0) }
}

/// Where the base model keeps its vision tower: a file of its own that can
/// be cloned (an imported model's mmproj.gguf or vision.safetensors), or
/// inside a released text encoder's shards (extracted), or nowhere.
func baseVisionSource(_ model: H3ModelEntry) -> ImportVisionSource {
    let directory = model.path + "/FL2VA/text_encoder"
    let fm = FileManager.default
    for name in ["mmproj.gguf", "vision.safetensors"] where fm.fileExists(atPath: directory + "/" + name) {
        return .cloneFromBase(directory + "/" + name)
    }
    guard let names = try? fm.contentsOfDirectory(atPath: directory) else { return .none }
    if ModelImportManifest.load(modelPath: model.path) == nil,
       names.contains(where: { $0.hasSuffix(".safetensors") }) {
        return .extractFromBase
    }
    return .none
}

/// Released models first: they are the ones every part can come from.
func preferredImportBases(_ models: [H3ModelEntry]) -> [H3ModelEntry] {
    let usable = models.filter(isUsableImportBase)
    return usable.filter { ModelImportManifest.load(modelPath: $0.path) == nil } +
        usable.filter { ModelImportManifest.load(modelPath: $0.path) != nil }
}

/// A folder the user picked as the base without registering it (removing
/// a model from the app leaves its folder, which still has the shared
/// parts). Nothing is searched for: only registered models and folders
/// picked this way are offered. The id is derived from the path so the same
/// folder keeps one id.
func unregisteredImportBase(path: String, registered: [H3ModelEntry]) -> H3ModelEntry? {
    let fm = FileManager.default
    var folder = path
    // A Hugging Face snapshot nests the model one level down
    // (MiniMax-H3/MiniMax-H3/FL2VA).
    if !fm.fileExists(atPath: folder + "/FL2VA"),
       let children = try? fm.contentsOfDirectory(atPath: folder),
       let nested = children.first(where: { fm.fileExists(atPath: folder + "/" + $0 + "/FL2VA") }) {
        folder += "/" + nested
    }
    if registered.contains(where: { $0.path == folder }) { return nil }
    let probe = H3ModelEntry(name: "", path: folder)
    guard isUsableImportBase(probe) else { return nil }
    var hasher = Hasher()
    hasher.combine(folder)
    let seed = UInt64(bitPattern: Int64(hasher.finalize()))
    let id = UUID(uuid: (UInt8(seed & 0xff), UInt8((seed >> 8) & 0xff), UInt8((seed >> 16) & 0xff),
                         UInt8((seed >> 24) & 0xff), UInt8((seed >> 32) & 0xff), UInt8((seed >> 40) & 0xff),
                         0x40, UInt8((seed >> 48) & 0xff), 0x80, UInt8((seed >> 56) & 0xff),
                         0, 0, 0, 0, 0, 1))
    let label = String(localized: "\((folder as NSString).lastPathComponent) (chosen folder)")
    return H3ModelEntry(id: id, name: label, path: folder)
}

/// The GGUF files in a folder the user picked (and its subfolders, a few
/// levels down) that are MiniMax H3 parts, and the names of the ones that
/// are not (unreadable, other models, split shards). A safetensors file
/// counts only when it is a ComfyUI int8 DiT.
func importableGGUFs(in folder: String) -> (picks: [ImportPick], skipped: [String]) {
    // Walked by hand to follow linked folders too (a model folder of
    // links, as made for trying a layout), a few levels down; each file
    // once, however many links lead to it.
    let fm = FileManager.default
    var paths: [String] = []
    var seenFiles = Set<String>(), seenFolders = Set<String>()
    func walk(_ dir: String, depth: Int) {
        let resolved = (dir as NSString).resolvingSymlinksInPath
        guard depth <= 3, seenFolders.insert(resolved).inserted,
              let names = try? fm.contentsOfDirectory(atPath: dir) else { return }
        for name in names.sorted() where !name.hasPrefix(".") {
            let path = dir + "/" + name
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                if !name.hasSuffix(".app") { walk(path, depth: depth + 1) }
            } else if name.lowercased().hasSuffix(".gguf") || name.lowercased().hasSuffix(".safetensors"),
                      seenFiles.insert((path as NSString).resolvingSymlinksInPath).inserted {
                paths.append(path)
            }
        }
    }
    walk(folder, depth: 0)
    var picks: [ImportPick] = [], skipped: [String] = []
    for path in paths {
        let pick = ImportPick(path: path)
        if pick.info.map({ $0.role != .unknown }) == true {
            picks.append(pick)
        } else if pick.isSafetensors {
            // A model folder is full of safetensors that are not DiTs
            // (VAEs, text-encoder shards): passed over without a word.
            continue
        } else {
            skipped.append(String(path.dropFirst(min(path.count, folder.count + 1))))
        }
    }
    return (picks, skipped)
}

/// Free space on the volume a path is on (the import writes there).
func availableBytes(at path: String) -> Int64? {
    volumeFreeBytes(at: FileManager.default.fileExists(atPath: path) ? path : NSHomeDirectory())
}

// MARK: - What the picked files add up to

/// Sorts picked files into a model's parts, says what is missing, and
/// points out files that cover the same part (one of them is used - the
/// one chosen in `chosen`, else the first).
struct ImportPlan {
    enum Status { case ok, info, warning, missing }

    /// The parts a file can fill.
    enum Part: String, CaseIterable {
        case dit, ref2va, textEncoder, vision
    }

    struct Item: Identifiable {
        let id: String
        let title: String
        let status: Status
        let detail: String
        /// Where to get the part, when it is missing.
        let hint: String?
        var hintURL: URL? = nil
        /// What the wizard can download for it.
        var download: ImportDownloadKind? = nil
        /// Files that could fill this part; more than one is a duplicate the
        /// wizard asks to resolve by choosing one.
        var candidates: [ImportPick] = []
        var part: Part?
        var chosenPath: String?
    }

    var dit: ImportPick?
    var ref2vaDit: ImportPick?
    var textEncoder: ImportPick?
    var vision: ImportVisionSource = .none
    /// Problems that stop the import.
    var problems: [String] = []
    /// Points worth knowing that do not stop it (unused files, overlaps).
    var notes: [String] = []
    /// Picked files the import will not use, with the reason (the file list
    /// marks them).
    var unused: [String: String] = [:]
    var items: [Item] = []
    /// New data the import writes (trimmed text encoder, extracted vision).
    var bytesWritten: UInt64 = 0

    var canImport: Bool { dit != nil && problems.isEmpty }
    /// Parts with no file, required ones first: what the file page lists
    /// with where to get them.
    var absent: [Item] {
        items.filter { $0.hint != nil && $0.status == .missing } +
            items.filter { $0.hint != nil && $0.status != .missing }
    }

    static func part(of file: ImportPick, ref2vaPaths: Set<String>) -> Part? {
        switch file.info?.role {
        case .dit?: return ref2vaPaths.contains(file.path) ? .ref2va : .dit
        case .textEncoder?: return .textEncoder
        case .vision?: return .vision
        default: return nil
        }
    }

    /// How a file is named in the review: its file name, with the folder
    /// it is in when another picked file has the same name.
    static func labels(for files: [ImportPick]) -> [String: String] {
        var counts: [String: Int] = [:]
        for file in files { counts[file.fileName, default: 0] += 1 }
        var labels: [String: String] = [:]
        for file in files {
            let folder = ((file.path as NSString).deletingLastPathComponent as NSString).lastPathComponent
            labels[file.path] = (counts[file.fileName] ?? 0) > 1 ? folder + "/" + file.fileName : file.fileName
        }
        return labels
    }

    /// Left out on request (withoutTextEncoder): the model is then used
    /// with a light text encoder only.
    var withoutTextEncoder = false

    init(files: [ImportPick], ref2vaPaths: Set<String>, base: H3ModelEntry?,
         chosen: [Part: String] = [:], availableBytes: Int64? = nil,
         withoutTextEncoder: Bool = false) {
        self.withoutTextEncoder = withoutTextEncoder
        defer {
            // Clones cost nothing; what the import writes must fit, with
            // room to spare for the system.
            let margin: Int64 = 2 << 30
            if let availableBytes, Int64(bytesWritten) + margin > availableBytes {
                let need = ByteCountFormatter.string(fromByteCount: Int64(bytesWritten), countStyle: .file)
                let have = ByteCountFormatter.string(fromByteCount: availableBytes, countStyle: .file)
                problems.append(String(localized: "Not enough free space: about \(need) is written, and \(have) is free (2 GB is kept spare)."))
            }
        }
        let labels = Self.labels(for: files)
        func label(_ file: ImportPick) -> String { labels[file.path] ?? file.fileName }
        var candidates: [Part: [ImportPick]] = [:]
        for file in files {
            guard file.info != nil else {
                notes.append(file.isSafetensors
                    ? String(localized: "\(label(file)) is not a DiT in ComfyUI's int8 format, so it is not used")
                    : String(localized: "\(label(file)) cannot be read as GGUF and is not used"))
                unused[file.path] = file.unreadableReason
                continue
            }
            guard let part = Self.part(of: file, ref2vaPaths: ref2vaPaths) else {
                notes.append(String(localized: "\(label(file)) is not recognized as a MiniMax H3 part and is not used"))
                unused[file.path] = String(localized: "Not recognized as a MiniMax H3 part, so it is not used")
                continue
            }
            candidates[part, default: []].append(file)
        }
        func pick(_ part: Part) -> ImportPick? {
            let list = candidates[part] ?? []
            if let file = list.first(where: { $0.path == chosen[part] }) { return file }
            // Of text encoders in the same format, one already cut to the
            // 50 layers the engine reads needs nothing written.
            if part == .textEncoder, let first = list.first,
               let ready = list.first(where: {
                   $0.info?.textLayers == 50 && $0.info?.mainType == first.info?.mainType }) {
                return ready
            }
            return list.first
        }
        dit = pick(.dit)
        ref2vaDit = pick(.ref2va)
        // A merge that says it serves as both transformers fills Ref2VA
        // too, unless a file was picked for it.
        var sharedRef2VA = false
        if ref2vaDit == nil, let dit, dit.info?.bothTransformers == true {
            ref2vaDit = dit
            sharedRef2VA = true
        }
        textEncoder = withoutTextEncoder ? nil : pick(.textEncoder)
        let chosenVision = withoutTextEncoder ? nil : pick(.vision)
        if withoutTextEncoder {
            for file in (candidates[.textEncoder] ?? []) + (candidates[.vision] ?? []) {
                unused[file.path] = String(localized: "Not used: the standard text encoder (Qwen3-VL-32B) is left out")
            }
            candidates[.textEncoder] = nil
            candidates[.vision] = nil
        }
        // The files that lost to another for the same part.
        for part in Part.allCases {
            guard let used = pick(part) else { continue }
            for file in candidates[part] ?? [] where file.path != used.path {
                unused[file.path] = String(localized: "\(label(used)) is used for the same part instead")
            }
        }

        // The same file picked twice under different names (same size, type
        // and tensor count) is worth saying out loud.
        for list in candidates.values where list.count > 1 {
            for (i, a) in list.enumerated() {
                for b in list[(i + 1)...] {
                    let resolvedA = (a.path as NSString).resolvingSymlinksInPath
                    let resolvedB = (b.path as NSString).resolvingSymlinksInPath
                    if resolvedA == resolvedB {
                        notes.append(String(localized: "\(label(a)) and \(label(b)) are the same file (one links to the other)"))
                    } else if a.info?.fileBytes == b.info?.fileBytes &&
                                a.info?.mainType == b.info?.mainType {
                        notes.append(String(localized: "\(label(a)) and \(label(b)) may be the same file (same size and format)"))
                    }
                }
            }
        }

        if let info = textEncoder?.info, info.textLayers < 50 {
            problems.append(String(localized: "\(label(textEncoder!)): the text encoder has too few layers (50 are needed)"))
        }
        // The app sets the generation form from the FL2VA DiT's family; a
        // Ref2VA DiT of the other family would run with the wrong steps.
        if let fl2va = dit?.info, let ref = ref2vaDit?.info, fl2va.hyperflow != ref.hyperflow {
            problems.append(String(localized: "Use HyperFlow H3 Flash for both the FL2VA and the Ref2VA DiT, or regular MiniMax-H3 for both."))
        }
        if base == nil {
            problems.append(String(localized: "There is no model to copy from. Register the folder of the official model or an imported model, or download the shared parts."))
        }

        func size(_ bytes: UInt64) -> String {
            ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
        }
        func describe(_ file: ImportPick) -> String {
            var text = "\(label(file))\(itemSeparator)\(file.info?.mainType ?? "")\(itemSeparator)\(size(file.info?.fileBytes ?? 0))"
            if let info = file.info, info.hyperflow {
                text += "\n" + String(localized: "HyperFlow H3 Flash (\(info.ditBlocks) blocks, \(info.factoredBlocks) of them low-rank). It generates in 4, 6 or 8 steps and does not use LoRAs or the speed settings.")
            }
            if let info = file.info, info.comfyInt8 {
                text += "\n" + String(localized: "ComfyUI int8 format (safetensors). The weights are restored to their plain form as they are read.")
            }
            return text
        }
        /// The detail line, prefixed with the duplicate notice when several
        /// files compete for the part.
        func duplicateText(_ part: Part) -> String? {
            let list = candidates[part] ?? []
            guard list.count > 1 else { return nil }
            return String(localized: "\(list.count) files are for the same part (\(list.map(label).joined(separator: ", "))). Choose the one to use.")
        }
        let q2kWarning = String(localized: "A Q2_K DiT makes badly broken videos (melted figures, a grid-like background, humming audio). Q3_K_M or better is recommended.")
        func item(_ id: String, _ title: String, _ status: Status, _ detail: String,
                  hint: String? = nil, url: String? = nil, download: ImportDownloadKind? = nil,
                  part: Part? = nil, chosen file: ImportPick? = nil) -> Item {
            var status = status, detail = detail
            if let part, let duplicate = duplicateText(part) {
                status = status == .missing ? .missing : .warning
                detail = duplicate + "\n" + detail
            }
            return Item(id: id, title: title, status: status, detail: detail, hint: hint,
                        hintURL: url.flatMap(URL.init(string:)), download: download,
                        candidates: part.map { candidates[$0] ?? [] } ?? [], part: part,
                        chosenPath: file?.path)
        }

        // DiT (FL2VA)
        if let dit, dit.info != nil {
            let q2k = isPlainQ2KDiT(mainType: dit.info?.mainType ?? "", fileName: dit.fileName)
            items.append(item("dit", String(localized: "DiT (FL2VA)"), q2k ? .warning : .ok,
                              describe(dit) + (q2k ? "\n" + q2kWarning : ""),
                              part: .dit, chosen: dit))
        } else {
            items.append(item("dit", String(localized: "DiT (FL2VA)"), .missing,
                              String(localized: "Required. Used for generating from text and from a first image."),
                              hint: String(localized: "For example minimax_h3_fl2va_pruned-Q8_0.gguf in unsloth/MiniMax-H3-GGUF on Hugging Face (tested)"),
                              url: "https://huggingface.co/unsloth/MiniMax-H3-GGUF", download: .dit))
        }

        // Text encoder
        if withoutTextEncoder {
            items.append(item("text", String(localized: "Text encoder"), .info,
                              String(localized: "Not included. This model is used with a light text encoder chosen under Basics in Advanced Settings (Qwen3-VL-4B or 2B, Qwen3.5-9B). First and last frames and image references work; reference videos and audio and continuations do not. It saves keeping Qwen3-VL-32B (about 18 GB).")))
        } else if let te = textEncoder, let info = te.info {
            let trimmed = info.textLayers > 50
            let written = trimmed ? info.fileBytes / UInt64(info.textLayers) * 50 : 0
            bytesWritten += written
            let detail = describe(te) + itemSeparator + (trimmed
                ? String(localized: "Trimmed from \(info.textLayers) layers to 50 and written out (about \(size(written)))")
                : String(localized: "Uses its \(info.textLayers) layers as they are"))
            items.append(item("text", String(localized: "Text encoder"), .ok, detail,
                              part: .textEncoder, chosen: te))
        } else if let base, !baseHasTextEncoderWeights(base) {
            problems.append(String(localized: "A text-part GGUF is needed (“\(base.name)” has no text-part weights)"))
            items.append(item("text", String(localized: "Text encoder"), .missing,
                              String(localized: "Required. The base has no text-part weights, so provide them as a GGUF."),
                              hint: String(localized: "For example Qwen3VL-32B-Instruct-Q8_0.gguf in Qwen/Qwen3-VL-32B-Instruct-GGUF on Hugging Face (tested; H3's text encoder has the same weights as Qwen3-VL-32B-Instruct)"),
                              url: "https://huggingface.co/Qwen/Qwen3-VL-32B-Instruct-GGUF", download: .textEncoder))
        } else if base == nil {
            items.append(item("text", String(localized: "Text encoder"), .warning,
                              String(localized: "No base yet. Optional when the official model is the base, but required when only the shared parts are downloaded."),
                              hint: String(localized: "For example Qwen3VL-32B-Instruct-Q8_0.gguf in Qwen/Qwen3-VL-32B-Instruct-GGUF on Hugging Face (tested; H3's text encoder has the same weights as Qwen3-VL-32B-Instruct)"),
                              url: "https://huggingface.co/Qwen/Qwen3-VL-32B-Instruct-GGUF", download: .textEncoder))
        } else {
            let baseText = size(UInt64(max(base.map(baseTextEncoderBytes) ?? 0, 0)))
            items.append(item("text", String(localized: "Text encoder"), .info,
                              String(localized: "No GGUF for it, so the base model's (about \(baseText)) is used. On the same disk it takes no extra space, but that space stays in use if the base model is deleted."),
                              hint: String(localized: "For example Qwen3VL-32B-Instruct-Q8_0.gguf in Qwen/Qwen3-VL-32B-Instruct-GGUF on Hugging Face (tested; H3's text encoder has the same weights as Qwen3-VL-32B-Instruct)"),
                              url: "https://huggingface.co/Qwen/Qwen3-VL-32B-Instruct-GGUF", download: .textEncoder))
        }

        // Vision
        let visionTitle = String(localized: "Vision part")
        if withoutTextEncoder {
            vision = .none
            items.append(item("vision", visionTitle, .info,
                              String(localized: "Not included (no Qwen3-VL-32B; the light text encoders read images themselves).")))
        } else if let te = textEncoder, let info = te.info {
            if info.hasVision {
                vision = .inTextEncoder
                if let file = chosenVision {
                    notes.append(String(localized: "The vision part is also in \(label(te)), so \(label(file)) is not used"))
                    for other in candidates[.vision] ?? [] {
                        unused[other.path] = String(localized: "The vision part is also in \(label(te)), so this is not used")
                    }
                }
                items.append(item("vision", visionTitle, .ok,
                                  String(localized: "Included in the text encoder file (\(label(te)))")))
            } else if let file = chosenVision {
                vision = .file(file)
                items.append(item("vision", visionTitle, .ok, describe(file), part: .vision, chosen: file))
            } else if let base, case .cloneFromBase(let source) = baseVisionSource(base) {
                vision = .cloneFromBase(source)
                items.append(item("vision", visionTitle, .info,
                                  String(localized: "No GGUF for it, so the base model's is cloned (no extra space)")))
            } else if let base, baseVisionSource(base) == .extractFromBase {
                vision = .extractFromBase
                bytesWritten += 1_190_572_912
                items.append(item("vision", visionTitle, .info,
                                  String(localized: "No GGUF for it, so it is extracted from the base model (about 1.1 GB)"),
                                  hint: String(localized: "As GGUF: mmproj-Qwen3VL-32B-Instruct-F16.gguf in Qwen/Qwen3-VL-32B-Instruct-GGUF"),
                                  url: "https://huggingface.co/Qwen/Qwen3-VL-32B-Instruct-GGUF", download: .vision))
            } else {
                vision = .none
                items.append(item("vision", visionTitle, .warning,
                                  String(localized: "None. Generating from a first image or reference images is not possible."),
                                  hint: String(localized: "For example mmproj-Qwen3VL-32B-Instruct-F16.gguf in Qwen/Qwen3-VL-32B-Instruct-GGUF"),
                                  url: "https://huggingface.co/Qwen/Qwen3-VL-32B-Instruct-GGUF", download: .vision))
            }
        } else if base.map(baseHasTextEncoderWeights) != true {
            // No text encoder yet: which vision tower is used depends on it.
            vision = .none
            items.append(item("vision", visionTitle, .info,
                              String(localized: "Decided once the text part is. A text-part GGUF without the image part also needs an mmproj GGUF."),
                              hint: chosenVision == nil
                                  ? String(localized: "For example mmproj-Qwen3VL-32B-Instruct-F16.gguf in Qwen/Qwen3-VL-32B-Instruct-GGUF") : nil,
                              url: chosenVision == nil ? "https://huggingface.co/Qwen/Qwen3-VL-32B-Instruct-GGUF" : nil,
                              download: chosenVision == nil ? .vision : nil,
                              part: .vision, chosen: chosenVision))
        } else {
            vision = .baseTextEncoder
            if let file = chosenVision {
                notes.append(String(localized: "The base model's text encoder is used, so \(label(file)) is not"))
                for other in candidates[.vision] ?? [] {
                    unused[other.path] = String(localized: "Not used, since the base model's text encoder is used (it is used once a text encoder GGUF is added)")
                }
            }
            items.append(item("vision", visionTitle, .ok,
                              String(localized: "Included in the base model's text encoder")))
        }

        // Ref2VA
        if sharedRef2VA, let ref = ref2vaDit {
            items.append(item("ref2va", String(localized: "DiT (Ref2VA)"), .ok,
                              String(localized: "Uses the same file as the DiT (FL2VA): \(label(ref)). It is a merged model that serves as both FL2VA and Ref2VA (no extra space on the same disk).")))
        } else if let ref = ref2vaDit, let info = ref.info {
            let q2k = isPlainQ2KDiT(mainType: info.mainType, fileName: ref.fileName)
            items.append(item("ref2va", String(localized: "DiT (Ref2VA)"),
 (info.curveAdaLN || info.hyperflow) && !q2k ? .ok : .warning,
                              describe(ref) + (q2k ? "\n" + q2kWarning : ""), part: .ref2va, chosen: ref))
        } else {
            items.append(item("ref2va", String(localized: "DiT (Ref2VA)"), .info,
                              String(localized: "None. Generating from reference images, videos or audio is not possible (text and first-image generation still work)."),
                              hint: String(localized: "For example minimax_h3_ref2va_pruned-Q8_0.gguf in unsloth/MiniMax-H3-GGUF (a DiT file whose name contains ref2va is taken as Ref2VA)"),
                              url: "https://huggingface.co/unsloth/MiniMax-H3-GGUF", download: .ref2va))
        }

        // Shared parts
        if let base {
            items.append(item("shared", String(localized: "Tokenizer, VAEs and configs"), .ok,
                              String(localized: "Cloned from \"\(base.name)\" (no extra space)")))
        } else {
            items.append(item("shared", String(localized: "Tokenizer, VAEs and configs"), .missing,
                              String(localized: "Not in the GGUF files (tokenizers and VAEs are not distributed as GGUF). Copied from a model in Model Manager or from the downloaded shared parts."),
                              hint: String(localized: "If you have the official model or an imported model, register its folder. Otherwise you can download just the shared parts of the official model (about 11 GB; there is no GGUF form of them)."),
                              url: "https://huggingface.co/MiniMaxAI/MiniMax-H3", download: .shared))
        }
    }
}

// MARK: - The wizard

struct ModelImportView: View {
    @ObservedObject var library: ModelLibrary
    var onImported: (_ path: String, _ use: Bool) -> Void
    var onCancelled: () -> Void

    @StateObject private var importer = ModelImporter()
    @Environment(\.colorScheme) private var colorScheme
    @State private var page = 0
    @State private var files: [ImportPick] = []
    @State private var ref2vaPaths: Set<String> = []
    @State private var chosen: [ImportPlan.Part: String] = [:]
    @State private var name = "MiniMax-H3 GGUF"
    @State private var baseID: UUID?
    @State private var importedPath: String?
    @State private var useImported = true
    /// Don't Include a Text Encoder: the model is used with a light text
    /// encoder only (TextEncoderSetup.swift).
    @State private var withoutTextEncoder = false
    /// Base folders picked with Register Folder that are not models of
    /// their own (no DiT weights), so were not registered.
    @State private var extraBases: [H3ModelEntry] = []
    @State private var baseFolderError: String?
    @State private var baseFolderMessage: String?
    @State private var downloading: ImportDownloadKind?
    /// Downloaded GGUF files the finished import used (the import keeps its
    /// own copies, so these can go).
    @State private var downloadedSources: [String] = []
    /// What the last Add Folder found.
    @State private var folderMessage: String?

    private var palette: H3Palette { H3Palette(colorScheme) }
    private var bases: [H3ModelEntry] {
        preferredImportBases(library.models) + preferredImportBases(extraBases) +
 (downloadedImportBase().map { [$0] } ?? [])
    }
    private var base: H3ModelEntry? { bases.first { $0.id == baseID } ?? bases.first }
    private var plan: ImportPlan {
        ImportPlan(files: files, ref2vaPaths: ref2vaPaths, base: base, chosen: chosen,
                   availableBytes: availableBytes(at: importedModelsDirectory),
                   withoutTextEncoder: withoutTextEncoder)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: H3Spacing.md) {
            header
            Divider()
            switch page {
            case 0: filesPage
            case 1: reviewPage
            default: importPage
            }
            Spacer(minLength: 0)
            footer
        }
        .padding(H3Spacing.lg)
        .frame(width: 640, height: 640)
        .background(palette.canvas)
        .sheet(item: $downloading) { kind in
            ImportDownloadView(kind: kind, onFinished: { path in
                downloading = nil
                downloaded(kind, path: path)
            }, onCancelled: { downloading = nil })
        }
    }

    /// A finished download: a GGUF joins the files, the shared parts become
    /// the base.
    private func downloaded(_ kind: ImportDownloadKind, path: String) {
        if kind == .shared {
            if path == importBaseDirectory {
                baseID = downloadedImportBase()?.id
            } else if let entry = unregisteredImportBase(path: path, registered: library.models + extraBases) {
                extraBases.append(entry)
                baseID = entry.id
            }
            return
        }
        guard !files.contains(where: { $0.path == path }) else { return }
        files.append(ImportPick(path: path))
        if kind == .ref2va { ref2vaPaths.insert(path) }
    }

    /// Registers a model folder (official or imported) in Model Management
    /// and makes it the base. A folder with the shared parts but no DiT is
    /// only used as the base.
    private func registerBaseFolder() {
        guard let path = chooseDirectory() else { return }
        baseFolderError = nil
        baseFolderMessage = nil
        if let entry = (library.models + extraBases).first(where: {
            $0.path == path || $0.path.hasPrefix(path + "/") }), isUsableImportBase(entry) {
            baseID = entry.id
            return
        }
        guard let entry = unregisteredImportBase(path: path, registered: library.models) else {
            baseFolderError = String(localized: "This folder does not have the FL2VA tokenizer, VAEs and configs.")
            return
        }
        let transformer = (try? FileManager.default.contentsOfDirectory(atPath: entry.path + "/FL2VA/transformer")) ?? []
        if transformer.contains(where: { $0.hasSuffix(".safetensors") || $0.hasSuffix(".gguf") }) {
            library.addModel(path: entry.path)
            baseID = library.models.first { $0.path == entry.path }?.id
            baseFolderMessage = String(localized: "Registered “\((entry.path as NSString).lastPathComponent)” in Model Manager.")
        } else {
            extraBases.append(entry)
            baseID = entry.id
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Import GGUF").font(.system(size: 16, weight: .semibold))
            HStack(spacing: 6) {
                ForEach(Array([String(localized: "Choose files"), String(localized: "Review"),
                               String(localized: "Import")].enumerated()), id: \.offset) { index, title in
                    Text("\(index + 1). \(title)")
                        .font(.caption.weight(index == page ? .semibold : .regular))
                        .foregroundStyle(index == page ? palette.accent : palette.textSecondary)
                    if index < 2 {
                        Image(systemName: "chevron.right").font(.caption2)
                            .foregroundStyle(palette.textSecondary)
                    }
                }
            }
        }
    }

    // Page 1: pick files; each is identified from its tensor table.
    private var filesPage: some View {
        VStack(alignment: .leading, spacing: H3Spacing.sm) {
            Text("Choose the quantized model (GGUF) files together, or a folder holding them. Each file is inspected (DiT, text part, image part) to show which parts are there and which are missing. Parts not in GGUF files are copied from a registered model.")
                .font(.caption)
                .foregroundStyle(palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if files.isEmpty {
                Text("No files yet.")
                    .font(.caption).foregroundStyle(palette.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                let unused = plan.unused
                List {
                    ForEach(files) { file in fileRow(file, unused: unused[file.path]) }
                }
                .listStyle(.inset)
                .frame(minHeight: 200)
                if !unused.isEmpty {
                    Text("Some files will not be used. You can import as is, or remove the ones you do not need.")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
            HStack {
                Button("Add Model Files…") { addFiles() }
                Button("Add from Folder…") { addFolder() }
                Spacer()
            }
            if let folderMessage {
                Text(folderMessage).font(.caption).foregroundStyle(palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            absentParts
        }
    }

    /// What the picked files leave out and where to get it.
    @ViewBuilder private var absentParts: some View {
        let plan = self.plan
        let absent = plan.absent.filter { $0.id != "shared" || $0.status == .missing }
        if !absent.isEmpty {
            Divider()
            Text(files.isEmpty ? String(localized: "Parts needed") : String(localized: "Missing parts"))
                .font(.callout.weight(.semibold))
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(absent) { item in
                        HStack(alignment: .top, spacing: H3Spacing.sm) {
                            Image(systemName: icon(item.status)).foregroundStyle(color(item.status))
                                .frame(width: 18)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.status == .missing ? String(localized: "\(item.title) (required)")
                                                             : String(localized: "\(item.title) (optional)"))
                                    .font(.caption.weight(.semibold))
                                hintText(item)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder private func hintText(_ item: ImportPlan.Item) -> some View {
        if let hint = item.hint {
            Text(hint).font(.caption2).foregroundStyle(palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        if let url = item.hintURL {
            Link(url.absoluteString.replacingOccurrences(of: "https://", with: ""), destination: url)
                .font(.caption2)
        }
        let needsBase = item.id == "shared" && item.status == .missing
        if item.download != nil || needsBase {
            HStack {
                if let kind = item.download {
                    Button(kind == .shared ? String(localized: "Download Shared Parts…")
                                           : String(localized: "Download…")) { downloading = kind }
                }
                if needsBase {
                    Button("Register Folder…") { registerBaseFolder() }
                }
            }
            .controlSize(.small)
            if needsBase {
                baseFolderStatus
            }
        }
    }

    @ViewBuilder private var baseFolderStatus: some View {
        if let baseFolderMessage {
            Text(baseFolderMessage).font(.caption).foregroundStyle(palette.textSecondary)
        }
        if let baseFolderError {
            Text(baseFolderError).font(.caption).foregroundStyle(palette.errorColor)
        }
    }

    private func fileRow(_ file: ImportPick, unused: String? = nil) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(ImportPlan.labels(for: files)[file.path] ?? file.fileName)
                    .font(.callout).lineLimit(1).truncationMode(.middle)
                    .help(file.path)
                Text(fileDescription(file)).font(.caption)
                    .foregroundStyle(file.info == nil || file.info?.role == .unknown
                                     ? palette.errorColor : palette.textSecondary)
                if let unused {
                    Label(String(localized: "Not used: \(unused)"),
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            Spacer()
            if file.info?.role == .dit {
                Picker("", selection: Binding(
                    get: { ref2vaPaths.contains(file.path) },
                    set: { isRef in
                        if isRef { ref2vaPaths.insert(file.path) } else { ref2vaPaths.remove(file.path) }
                    })) {
                    Text("FL2VA").tag(false)
                    Text("Ref2VA").tag(true)
                }
                .labelsHidden()
                .frame(width: 96)
            }
            Button {
                remove(file)
            } label: { Image(systemName: "xmark.circle") }
            .buttonStyle(.borderless)
            .help("Remove this file")
        }
        .padding(.vertical, 2)
    }

    private func fileDescription(_ file: ImportPick) -> String {
        guard let info = file.info else {
            return file.isSafetensors
                ? String(localized: "Not a DiT in ComfyUI's int8 format")
                : String(localized: "Cannot be read as GGUF")
        }
        let size = ByteCountFormatter.string(fromByteCount: Int64(info.fileBytes), countStyle: .file)
        var parts: [String]
        switch info.role {
        case .dit:
            parts = [String(localized: "DiT"), info.mainType, size,
                     info.curveAdaLN ? String(localized: "curve-form AdaLN") : String(localized: "dense AdaLN")]
        case .textEncoder:
            parts = [String(localized: "Text encoder"), info.mainType, size,
                     String(localized: "\(info.textLayers) layers")]
            parts.append(info.hasVision ? String(localized: "includes the vision part")
                                        : String(localized: "without the vision part"))
        case .vision:
            parts = [String(localized: "Vision part (mmproj)"), info.mainType, size]
        case .unknown:
            return String(localized: "Not recognized as a MiniMax H3 part")
        }
        return parts.joined(separator: summarySeparator)
    }

    private func addFiles() {
        for path in chooseFiles(allowedContentTypes: importFileTypes)
            where !files.contains(where: { $0.path == path }) {
            let file = ImportPick(path: path)
            files.append(file)
            if file.info?.role == .dit && file.looksLikeRef2VA { ref2vaPaths.insert(path) }
        }
    }

    /// Adds every MiniMax H3 part among the GGUF files in a folder.
    private func addFolder() {
        guard let folder = chooseDirectory() else { return }
        let found = importableGGUFs(in: folder)
        var added = 0
        for file in found.picks where !files.contains(where: { $0.path == file.path }) {
            files.append(file)
            if file.info?.role == .dit && file.looksLikeRef2VA { ref2vaPaths.insert(file.path) }
            added += 1
        }
        let name = (folder as NSString).lastPathComponent
        var message = found.picks.isEmpty && found.skipped.isEmpty
            ? String(localized: "No GGUF files in “\(name)”.")
            : added == 1 ? String(localized: "Added 1 file from “\(name)”. ")
                         : String(localized: "Added \(added) files from “\(name)”. ")
        if !found.skipped.isEmpty {
            message += String(localized: "Left out (not MiniMax H3 parts): \(found.skipped.joined(separator: ", "))")
        }
        folderMessage = message
    }

    private func remove(_ file: ImportPick) {
        files.removeAll { $0.path == file.path }
        ref2vaPaths.remove(file.path)
        for (part, path) in chosen where path == file.path { chosen[part] = nil }
    }

    // Page 2: the picked files, what they add up to, what is missing or
    // doubled, and where to get the rest. Files can still be added here.
    private var reviewPage: some View {
        let plan = self.plan
        return ScrollView {
            VStack(alignment: .leading, spacing: H3Spacing.sm) {
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(files) { file in fileRow(file, unused: plan.unused[file.path]) }
                    }
                } label: {
                    Text("Chosen files (\(files.count))").font(.callout.weight(.semibold))
                }
                HStack {
                    Button("Add Model Files…") { addFiles() }
                    Button("Add from Folder…") { addFolder() }
                    Spacer()
                }
                if let folderMessage {
                    Text(folderMessage).font(.caption).foregroundStyle(palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Divider()
                Text("Parts").font(.callout.weight(.semibold))
                Toggle(isOn: $withoutTextEncoder) {
                    Text("Leave out the standard text encoder (Qwen3-VL-32B) and use a light one only").font(.caption)
                }
                .toggleStyle(.checkbox)
                .help("Imports without Qwen3-VL-32B (about 18 GB). Generations then use a light text encoder chosen under Basics in Advanced Settings. Images work; reference videos and audio and continuations do not.")
                ForEach(plan.items) { item in reviewRow(item) }
                ForEach(plan.problems, id: \.self) { problem in
                    Label(problem, systemImage: "xmark.octagon.fill")
                        .font(.caption).foregroundStyle(palette.errorColor)
                }
                ForEach(plan.notes, id: \.self) { note in
                    Label(note, systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange)
                }
                Divider()
                HStack {
                    Text("Clone parts from").font(.caption)
                    Picker("", selection: Binding(get: { base?.id }, set: { baseID = $0 })) {
                        ForEach(bases) { model in Text(model.name).tag(Optional(model.id)) }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 300)
                    Button("Register Folder…") { registerBaseFolder() }
                }
                if let base {
                    Text(base.path).font(.caption2).foregroundStyle(palette.textSecondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                baseFolderStatus
                HStack {
                    Text("Name").font(.caption)
                    TextField("Name", text: $name).textFieldStyle(.roundedBorder).frame(maxWidth: 260)
                }
                Text(spaceText(plan)).font(.caption).foregroundStyle(palette.textSecondary)
            }
        }
    }

    private func reviewRow(_ item: ImportPlan.Item) -> some View {
        HStack(alignment: .top, spacing: H3Spacing.sm) {
            Image(systemName: icon(item.status))
                .foregroundStyle(color(item.status))
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.body)
                Text(item.detail).font(.caption).foregroundStyle(palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let part = item.part, item.candidates.count > 1 {
                    Picker("File to use", selection: Binding(
                        get: { item.chosenPath ?? item.candidates.first?.path ?? "" },
                        set: { chosen[part] = $0 })) {
                        ForEach(item.candidates) { file in
                            Text("\(ImportPlan.labels(for: files)[file.path] ?? file.fileName) (\(file.info?.mainType ?? ""))")
                                .tag(file.path)
                        }
                    }
                    .pickerStyle(.radioGroup)
                    .font(.caption)
                }
                hintText(item)
            }
        }
    }

    private func icon(_ status: ImportPlan.Status) -> String {
        switch status {
        case .ok: return "checkmark.circle.fill"
        case .info: return "info.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .missing: return "xmark.circle.fill"
        }
    }

    private func color(_ status: ImportPlan.Status) -> Color {
        switch status {
        case .ok: return .green
        case .info: return palette.accent
        case .warning: return .orange
        case .missing: return palette.errorColor
        }
    }

    private func spaceText(_ plan: ImportPlan) -> String {
        let free = volumeFreeBytes(at: NSHomeDirectory())
        let written = ByteCountFormatter.string(fromByteCount: Int64(plan.bytesWritten), countStyle: .file)
        let freeText = free.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "?"
        if plan.bytesWritten == 0 {
            return String(localized: "Nothing new is written (everything is cloned, no extra space on the same disk). Free space: \(freeText)")
        }
        return String(localized: "Newly written: about \(written) (the rest are clones, no extra space on the same disk). Free space: \(freeText)")
    }

    // Page 3: progress, then the result.
    private var importPage: some View {
        VStack(alignment: .leading, spacing: H3Spacing.md) {
            if importer.isRunning {
                HStack {
                    if let fraction = importer.fraction {
                        ProgressView(value: fraction).frame(maxWidth: 240)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                    Text(importer.step).font(.caption).foregroundStyle(palette.textSecondary)
                }
            } else if let path = importedPath {
                Label("Imported", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text(path).font(.caption).foregroundStyle(palette.textSecondary)
                    .lineLimit(2).truncationMode(.middle)
                Toggle("Switch to this model", isOn: $useImported).toggleStyle(.checkbox)
                if !downloadedSources.isEmpty {
                    HStack {
                        Text("The downloaded GGUF files (\(downloadedSources.count)) are still there, separate from the imported model.")
                            .font(.caption).foregroundStyle(palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Move to Trash") { trashDownloadedSources() }.controlSize(.small)
                    }
                }
                if plan.dit?.info?.hyperflow != true {
                    Text("To use it in the M5 fast mode, build its int8 cache with Build Cache… in the advanced settings after switching.")
                        .font(.caption).foregroundStyle(palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let message = importer.errorMessage {
                Text(message).font(.caption).foregroundStyle(palette.errorColor)
            }
        }
    }

    private var footer: some View {
        HStack {
            if page == 1 && !importer.isRunning {
                Button("Back") { page = 0 }
            }
            Spacer()
            if importer.isRunning {
                Button("Cancel") { importer.cancel() }
            } else if importedPath != nil {
                Button("Done") { onImported(importedPath!, useImported) }
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("Cancel") { onCancelled() }
                switch page {
                case 0:
                    Button("Next") { page = 1 }
                        .keyboardShortcut(.defaultAction)
                        .disabled(files.isEmpty)
                case 1:
                    Button("Import") { startImport() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(!plan.canImport)
                default:
                    Button("Back") { page = 1; importer.errorMessage = nil }
                }
            }
        }
    }

    private func trashDownloadedSources() {
        for path in downloadedSources {
            try? FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil)
        }
        downloadedSources = []
    }

    private func startImport() {
        let plan = self.plan
        guard let dit = plan.dit, let base else { return }
        page = 2
        importer.start(.init(name: name, dit: dit, ref2vaDit: plan.ref2vaDit,
                             textEncoder: plan.textEncoder, vision: plan.vision, base: base,
                             withoutTextEncoder: plan.withoutTextEncoder)) { path in
            importedPath = path
            downloadedSources = [plan.dit, plan.ref2vaDit, plan.textEncoder, {
                if case .file(let file) = plan.vision { return file } else { return nil }
            }()].compactMap { $0?.path }.filter { $0.hasPrefix(importDownloadsDirectory + "/") }
        }
    }
}
