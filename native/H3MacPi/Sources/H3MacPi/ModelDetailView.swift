import Foundation
import H3Engine
import SwiftUI

// Model Management's "Details": what a registered model folder holds, read
// from the files themselves - each part of FL2VA and Ref2VA (format, size,
// layers, whether the vision tower is there), the caches built for it, how
// it was imported, and so what it can be used for.

/// What a model folder holds. Built off the main thread (it reads the
/// safetensors and GGUF headers).
struct ModelDetail: Sendable {
    enum Status: Sendable { case ok, info, warning, missing }

    struct Row: Identifiable, Sendable {
        let id = UUID()
        let title: String
        let status: Status
        let lines: [String]
    }

    struct Section: Identifiable, Sendable {
        let id = UUID()
        let title: String
        let note: String?
        let rows: [Row]
    }

    var sections: [Section] = []
    var totalBytes: Int64 = 0

    static func inspect(path: String, id: UUID) -> ModelDetail {
        var detail = ModelDetail()
        var features: [Row] = []
        let fl2va = inspectPartition(path + "/FL2VA", required: true)
        let ref2va = inspectPartition(path + "/Ref2VA", required: false)
        features.append(Row(title: String(localized: "From text, first and last images"),
                            status: fl2va.usable ? .ok : .missing,
                            lines: [fl2va.usable ? String(localized: "Available (FL2VA)")
                                                 : String(localized: "Not available (FL2VA is missing parts)")]))
        if fl2va.usable && !fl2va.vision {
            features.append(Row(title: String(localized: "Generating with images"), status: .warning,
                                lines: [String(localized: "No image part, so first and last images can't be used")]))
        }
        features.append(Row(title: String(localized: "From reference images, video, audio"),
                            status: ref2va.usable && ref2va.vision ? .ok : .info,
                            lines: [ref2va.usable && ref2va.vision ? String(localized: "Available (Ref2VA)")
                                    : ref2va.present ? String(localized: "Not available (Ref2VA is missing parts)")
                                    : String(localized: "Not available (no Ref2VA; add it with “…” → “Add Ref2VA…” in the Model Manager)")]))

        let cache = modelCacheDirectory(path: path, id: id)
        let cacheRows = [
 ("dit_int8_v2.cache", String(localized: "int8 cache (FL2VA)")),
 ("dit_int8_v2_ref2va.cache", String(localized: "int8 cache (Ref2VA)")),
 ("adaln_fl2va.curve", String(localized: "Conditioning approximation (FL2VA)")),
 ("adaln_ref2va.curve", String(localized: "Conditioning approximation (Ref2VA)")),
        ].map { name, title -> Row in
            let size = fileSize(cache + "/" + name)
            let inFile = (name == "adaln_fl2va.curve" && fl2va.curveInFile) ||
 (name == "adaln_ref2va.curve" && ref2va.curveInFile)
            if inFile && size == 0 {
                return Row(title: title, status: .ok, lines: [String(localized: "Not needed (included in the DiT file)")])
            }
            return Row(title: title, status: size > 0 ? .ok : .info,
                       lines: [size > 0 ? bytes(size) : String(localized: "Not built yet")])
        }
        let int8Ready = cacheRows.first?.status == .ok
        if fl2va.hyperflow {
            features.append(Row(title: String(localized: "HyperFlow H3 Flash (experimental)"), status: .ok, lines: [
                String(localized: "A derivative model distilled for few steps. It generates in 4, 6 or 8 steps."),
                String(localized: "It does not use the int8 cache, add-on models (LoRA) or the speed settings. It runs resident (int8) on M5 and with SSD streaming elsewhere."),
            ]))
        } else {
            features.append(Row(title: String(localized: "Fast mode (M5 int8 cache)"),
                                status: int8Ready ? .ok : .info,
                                lines: [int8Ready ? String(localized: "Available: the cache is built")
                                                  : String(localized: "Available after “Build Cache…” in Advanced Settings (M5 only)")]))
        }

        detail.sections.append(Section(title: String(localized: "What this model can do"), note: nil, rows: features))
        detail.sections.append(Section(title: "FL2VA", note: String(localized: "Used for generating from text and from first/last images"),
                                       rows: fl2va.rows))
        detail.sections.append(Section(title: "Ref2VA", note: String(localized: "Used for generating with reference images, video and audio"),
                                       rows: ref2va.rows))
        if !fl2va.hyperflow {
            detail.sections.append(Section(title: String(localized: "Caches"), note: cache, rows: cacheRows))
        }

        if let manifest = ModelImportManifest.load(modelPath: path) {
            let formatter = DateFormatter()
            formatter.dateStyle = .medium
            formatter.timeStyle = .short
            var rows = [Row(title: String(localized: "Import"), status: .info,
                            lines: [formatter.string(from: manifest.importedAt),
                                    String(localized: "Tokenizer, VAEs and configs copied from: \(baseName(manifest.baseModel))")])]
            for part in manifest.parts {
                let role: String
                switch part.role {
                case "dit": role = String(localized: "DiT (FL2VA)")
                case "ref2va": role = String(localized: "DiT (Ref2VA)")
                case "textEncoder": role = String(localized: "Text encoder")
                default: role = String(localized: "Vision part")
                }
                rows.append(Row(title: role, status: .info,
                                lines: ["\(part.source)\(itemSeparator)\(part.type)\(itemSeparator)\(bytes(Int64(part.bytes)))"]))
            }
            detail.sections.append(Section(title: String(localized: "Imported from GGUF"), note: nil, rows: rows))
        }

        detail.totalBytes = folderSize(path)
        return detail
    }

    /// The import records the base's name as shown then, in the language
    /// of that moment; the names the app made itself are shown in today's.
    private static func baseName(_ recorded: String) -> String {
        let shared = String(localized: "Downloaded shared parts")
        let official = String(localized: "Official model's shared parts (downloaded)")
        let known = ["Downloaded shared parts": shared, "Downloaded shared parts": shared,
                     "Official model's shared parts (downloaded)": official,
                     "Official model's shared parts (downloaded)": official]
        return known[recorded] ?? recorded
    }

    // MARK: One partition (FL2VA or Ref2VA)

    private struct Partition {
        var rows: [Row] = []
        var present = false
        var usable = false
        var vision = false
        /// The DiT carries its own curve-form AdaLN (no curve file needed).
        var curveInFile = false
        /// The DiT is HyperFlow H3 Flash (no cache or curve files at all).
        var hyperflow = false
    }

    private static func inspectPartition(_ dir: String, required: Bool) -> Partition {
        var part = Partition()
        let fm = FileManager.default
        guard fm.fileExists(atPath: dir) else {
            part.rows = [Row(title: String(localized: "Folder"), status: required ? .missing : .info,
                             lines: [String(localized: "None")])]
            return part
        }
        part.present = true
        var dit = false, text = false

        // DiT
        let transformer = dir + "/transformer"
        if let gguf = files(transformer, ".gguf").first, let info = try? H3GGUFInfo.inspect(path: gguf) {
            dit = true
            part.curveInFile = info.curveAdaLN
            part.hyperflow = info.hyperflow
            part.rows.append(Row(title: String(localized: "DiT"), status: .ok, lines: [
                "GGUF\(itemSeparator)\(info.mainType)\(itemSeparator)\(bytes(Int64(info.fileBytes)))",
                info.hyperflow
                    ? String(localized: "HyperFlow H3 Flash (\(info.ditBlocks) blocks, \(info.factoredBlocks) of them low-rank)")
                    : info.curveAdaLN ? String(localized: "AdaLN in curve form (includes the approximation)") : String(localized: "dense AdaLN"),
            ]))
        } else if let file = files(transformer, ".safetensors").first,
                  files(transformer, ".safetensors").count == 1,
                  let info = try? H3GGUFInfo.inspect(path: file), info.comfyInt8 {
            // A single ComfyUI int8 file (the importer's other DiT format).
            dit = true
            part.curveInFile = info.curveAdaLN
            part.hyperflow = info.hyperflow
            part.rows.append(Row(title: String(localized: "DiT"), status: .ok, lines: [
                "safetensors\(itemSeparator)\(info.mainType)\(itemSeparator)\(bytes(Int64(info.fileBytes)))",
                String(localized: "ComfyUI int8 format (safetensors). The weights are restored to their plain form as they are read."),
                info.hyperflow
                    ? String(localized: "HyperFlow H3 Flash (\(info.ditBlocks) blocks, \(info.factoredBlocks) of them low-rank)")
                    : info.curveAdaLN ? String(localized: "AdaLN in curve form (includes the approximation)") : String(localized: "dense AdaLN"),
            ]))
        } else if let st = SafetensorsSummary(dir: transformer) {
            dit = true
            part.curveInFile = st.names.contains("adaln_t_table")
            part.rows.append(Row(title: String(localized: "DiT"), status: .ok, lines: [
                st.formatLine,
                st.names.contains("adaln_t_table") ? String(localized: "AdaLN in curve form (includes the approximation)")
                                                   : String(localized: "AdaLN in dense form (official)"),
            ]))
        } else {
            part.rows.append(Row(title: String(localized: "DiT"), status: .missing, lines: [String(localized: "None")]))
        }

        // Text encoder and vision tower
        let encoder = dir + "/text_encoder"
        var visionLine: String?
        if let gguf = files(encoder, ".gguf").first(where: { !$0.hasSuffix("/mmproj.gguf") }),
           let info = try? H3GGUFInfo.inspect(path: gguf) {
            text = info.textLayers >= 50
            part.rows.append(Row(title: String(localized: "Text encoder"), status: text ? .ok : .warning, lines: [
                "GGUF\(itemSeparator)\(info.mainType)\(itemSeparator)\(bytes(Int64(info.fileBytes)))",
                layerLine(info.textLayers),
            ]))
            if info.hasVision { visionLine = String(localized: "Included in the text-part file") }
        } else if let st = SafetensorsSummary(dir: encoder) {
            let layers = st.layerCount(prefix: "model.language_model.layers.")
            text = layers >= 50
            part.rows.append(Row(title: String(localized: "Text encoder"), status: text ? .ok : .warning,
                                 lines: [st.formatLine, layerLine(layers)]))
            if st.names.contains(where: { $0.hasPrefix("model.visual.") }) {
                visionLine = String(localized: "Included in the text-part file")
            }
        } else if !fm.fileExists(atPath: encoder) {
            // Left out on purpose (Import's Don't Include a Text Encoder):
            // the model runs with a light text encoder.
            text = true
            part.rows.append(Row(title: String(localized: "Text encoder"), status: .info,
                                 lines: [String(localized: "Not included (used with a light text encoder chosen under Basics in Advanced Settings; images work too)")]))
        } else {
            part.rows.append(Row(title: String(localized: "Text encoder"), status: .missing,
                                 lines: [String(localized: "None")]))
        }
        if visionLine == nil, let mmproj = files(encoder, ".gguf").first(where: { $0.hasSuffix("/mmproj.gguf") }),
           let info = try? H3GGUFInfo.inspect(path: mmproj) {
            visionLine = "mmproj.gguf\(itemSeparator)GGUF\(itemSeparator)\(info.mainType)\(itemSeparator)\(bytes(Int64(info.fileBytes)))"
        }
        if visionLine == nil, fm.fileExists(atPath: encoder + "/vision.safetensors") {
            visionLine = "vision.safetensors\(itemSeparator)\(bytes(fileSize(encoder + "/vision.safetensors")))"
        }
        part.vision = visionLine != nil
        part.rows.append(Row(title: String(localized: "Vision part"), status: part.vision ? .ok : .warning,
                             lines: [visionLine ?? String(localized: "None (generating with images is not possible)")]))

        // VAEs
        if let st = SafetensorsSummary(dir: dir + "/video_vae/source") {
            let kind = st.mainType == "F32" ? String(localized: "Same form as the official one") : String(localized: "Smaller than the official one (unsloth/ComfyUI)")
            part.rows.append(Row(title: String(localized: "Video VAE"), status: .ok, lines: [st.formatLine, kind]))
        } else {
            part.rows.append(Row(title: String(localized: "Video VAE"), status: .missing, lines: [String(localized: "None")]))
        }
        if let st = SafetensorsSummary(dir: dir + "/audio_vae") {
            let kind = st.names.contains { $0.hasSuffix(".weight_g") }
                ? String(localized: "Same form as the official one") : String(localized: "Weight normalization already applied (unsloth/ComfyUI)")
            part.rows.append(Row(title: String(localized: "Audio VAE"), status: .ok, lines: [st.formatLine, kind]))
        } else {
            part.rows.append(Row(title: String(localized: "Audio VAE"), status: .missing, lines: [String(localized: "None")]))
        }

        // Tokenizer and configs
        let needed = ["tokenizer/tokenizer.json", "transformer/config.json", "video_vae/config.json",
                      "audio_vae/config.json"]
        let missing = needed.filter { !fm.fileExists(atPath: dir + "/" + $0) }
        part.rows.append(Row(title: String(localized: "Tokenizer and configs"), status: missing.isEmpty ? .ok : .missing,
                             lines: [missing.isEmpty ? String(localized: "Complete")
                                                     : String(localized: "Missing: \(missing.joined(separator: ", "))")]))

        part.usable = dit && text && missing.isEmpty &&
            !part.rows.contains { $0.status == .missing }
        return part
    }

    private static func layerLine(_ layers: Int) -> String {
        if layers == 50 { return String(localized: "50 layers (just what the engine uses)") }
        if layers > 50 { return String(localized: "\(layers) layers (the engine uses 50)") }
        return String(localized: "\(layers) layers (50 are needed)")
    }

    // MARK: Files

    static func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }

    private static func files(_ dir: String, _ suffix: String) -> [String] {
 ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [])
            .filter { $0.hasSuffix(suffix) && !$0.hasPrefix(".") }.sorted().map { dir + "/" + $0 }
    }

    static func fileSize(_ path: String) -> Int64 {
 ((try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber)?.int64Value ?? 0
    }

    /// The files' sizes added up (clones on the same disk share their
    /// space, so this can be more than the folder really takes).
    private static func folderSize(_ path: String) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: URL(fileURLWithPath: path), includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            if values?.isRegularFile == true { total += Int64(values?.fileSize ?? 0) }
        }
        return total
    }
}

/// The safetensors files in a folder: how many, how big, which dtype holds
/// most of the bytes, and the tensor names.
private struct SafetensorsSummary {
    var files = 0
    var bytes: Int64 = 0
    var dtypeBytes: [String: Int64] = [:]
    var names: Set<String> = []

    init?(dir: String) {
        let paths = ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [])
            .filter { $0.hasSuffix(".safetensors") && !$0.hasPrefix(".") }.map { dir + "/" + $0 }
        for path in paths {
            files += 1
            bytes += ModelDetail.fileSize(path)
            guard let header = Self.header(path) else { continue }
            for (name, value) in header where name != "__metadata__" {
                names.insert(name)
                guard let tensor = value as? [String: Any], let dtype = tensor["dtype"] as? String,
                      let offsets = tensor["data_offsets"] as? [NSNumber], offsets.count == 2 else { continue }
                // Negative or out-of-order offsets, or a total that would
                // overflow, skip the entry instead of trapping.
                let begin = offsets[0].int64Value, end = offsets[1].int64Value
                guard begin >= 0, begin <= end else { continue }
                let total = dtypeBytes[dtype, default: 0].addingReportingOverflow(end - begin)
                guard !total.overflow else { continue }
                dtypeBytes[dtype] = total.partialValue
            }
        }
        if files == 0 { return nil }
    }

    var mainType: String { dtypeBytes.max { $0.value < $1.value }?.key ?? "?" }

    var formatLine: String {
        files == 1 ? "safetensors\(itemSeparator)\(mainType)\(itemSeparator)\(ModelDetail.bytes(bytes))"
                   : String(localized: "safetensors · \(mainType) · \(files) files · \(ModelDetail.bytes(bytes))")
    }

    /// Layers under a name prefix ("…layers.N.…"), from the highest index.
    func layerCount(prefix: String) -> Int {
        var highest = -1
        for name in names where name.hasPrefix(prefix) {
            let rest = name.dropFirst(prefix.count)
            // An index of Int.max is treated as malformed, so `highest + 1` cannot overflow.
            if let index = Int(rest.prefix { $0.isNumber }), index < Int.max { highest = max(highest, index) }
        }
        return highest + 1
    }

    private static func header(_ path: String) -> [String: Any]? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        guard let lengthData = try? handle.read(upToCount: 8), lengthData.count == 8 else { return nil }
        let length = lengthData.withUnsafeBytes { $0.loadUnaligned(as: UInt64.self) }.littleEndian
        guard length > 0, length < 256 << 20, let json = try? handle.read(upToCount: Int(length)) else { return nil }
        return (try? JSONSerialization.jsonObject(with: json)) as? [String: Any]
    }
}

// MARK: - The sheet

struct ModelDetailView: View {
    let model: H3ModelEntry
    var onClose: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var detail: ModelDetail?

    private var palette: H3Palette { H3Palette(colorScheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: H3Spacing.md) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.name).font(.system(size: 16, weight: .semibold))
                    Text(model.path).font(.caption).foregroundStyle(palette.textSecondary)
                        .lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                    if let detail {
                        Text("Files total: \(ModelDetail.bytes(detail.totalBytes)) (copies on the same disk share their space)")
                            .font(.caption).foregroundStyle(palette.textSecondary)
                    }
                }
                Spacer()
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: model.path)])
                }
            }
            Divider()
            if let detail {
                ScrollView {
                    VStack(alignment: .leading, spacing: H3Spacing.md) {
                        ForEach(detail.sections) { section in sectionView(section) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Reading the files…").font(.caption).foregroundStyle(palette.textSecondary)
                }
                Spacer(minLength: 0)
            }
            HStack {
                Spacer()
                Button("Close") { onClose() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(H3Spacing.lg)
        .frame(width: 620, height: 640)
        .background(palette.canvas)
        .task {
            let path = model.path, id = model.id
            detail = await Task.detached { ModelDetail.inspect(path: path, id: id) }.value
        }
    }

    private func sectionView(_ section: ModelDetail.Section) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(section.title).font(.callout.weight(.semibold))
            if let note = section.note {
                Text(note).font(.caption2).foregroundStyle(palette.textSecondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            ForEach(section.rows) { row in
                HStack(alignment: .top, spacing: H3Spacing.sm) {
                    Image(systemName: icon(row.status)).foregroundStyle(color(row.status)).frame(width: 18)
                    Text(row.title).font(.caption).frame(width: 150, alignment: .leading)
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(row.lines, id: \.self) { line in
                            Text(line).font(.caption).foregroundStyle(palette.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        }
                    }
                }
            }
        }
    }

    private func icon(_ status: ModelDetail.Status) -> String {
        switch status {
        case .ok: return "checkmark.circle.fill"
        case .info: return "info.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .missing: return "xmark.circle.fill"
        }
    }

    private func color(_ status: ModelDetail.Status) -> Color {
        switch status {
        case .ok: return .green
        case .info: return palette.accent
        case .warning: return .orange
        case .missing: return palette.errorColor
        }
    }
}
