import Foundation
import H3Engine

// Size tier of the preset sizes (the prompt field's “Size”).
enum SizeTier: String, CaseIterable, Identifiable {
    case small, medium, large
    var id: String { rawValue }

    var label: String {
        switch self {
        case .small: return String(localized: "Small")
        case .medium: return String(localized: "Medium")
        case .large: return String(localized: "Large")
        }
    }
}

// What the DiT generates and what the video is delivered at: a preset
// (shape x Small/Medium/Large - the DiT canvas, doubled by the upscale) or a custom
// finished size from Advanced Settings (generated at half of it when upscaled),
// either one optionally upscaled 2x on the host after decoding (Accelerate's high-quality
// resampling in h3_resize_rgb24_high_quality). Stored as rawValue in
// drafts, presets and project records; the six names from before the
// Small/Medium/Large presets keep their meaning.
struct SizeProfile: Hashable, Identifiable {
    enum Base: Hashable {
        case preset(AspectShape, SizeTier)
        /// The finished (output) size.
        case custom(width: Int32, height: Int32)
    }

    var base: Base
    var upscaled: Bool

    var id: String { rawValue }

    // DiT canvases: the large ones stay within customMaxPixels like a custom
    // size must. 960x544, 768x768 and 1920x1088/1536x1536 upscaled were
    // measured on a 24 GB M5 (plans/SPEEDUP_ROADMAP.md section 8).
    private static func presetCanvas(_ shape: AspectShape, _ tier: SizeTier) -> (width: Int32, height: Int32) {
        let landscape: (Int32, Int32)
        switch (shape, tier) {
        case (.square, .small): return (256, 256)
        case (.square, .medium): return (512, 512)
        case (.square, .large): return (768, 768)
        case (_, .small): landscape = (448, 256)
        case (_, .medium): landscape = (672, 384)
        case (_, .large): landscape = (960, 544)
        }
        return shape == .portrait ? (landscape.1, landscape.0) : landscape
    }

    /// The custom limit on the generated (DiT) canvas, before any upscale.
    static let customMaxPixels = 600_000
    /// Sides of the generated canvas.
    static let customCanvasSideRange: ClosedRange<Int32> = 256 ... 1344

    /// A custom finished size's sides: multiples of 32, or of 64 when
    /// upscaled (the generated canvas is half and must stay a multiple of 32).
    static func customSideStep(upscaled: Bool) -> Int32 { upscaled ? 64 : 32 }

    static func customSideRange(upscaled: Bool) -> ClosedRange<Int32> {
        let factor: Int32 = upscaled ? 2 : 1
        return customCanvasSideRange.lowerBound * factor ... customCanvasSideRange.upperBound * factor
    }

    /// Sides in range and on the step; the pixel limit is checked separately
    /// (isWithinCustomLimit) so an over-limit draft still loads and is flagged.
    static func isWellFormedCustom(width: Int32, height: Int32, upscaled: Bool) -> Bool {
        let range = customSideRange(upscaled: upscaled)
        let step = customSideStep(upscaled: upscaled)
        return range.contains(width) && range.contains(height)
            && width % step == 0 && height % step == 0
    }

    /// Whether a custom size is generated within customMaxPixels (presets
    /// always are).
    var isWithinCustomLimit: Bool { !isCustom || ditPixels <= Self.customMaxPixels }

    static let square = SizeProfile(base: .preset(.square, .medium), upscaled: false)

    static func preset(_ shape: AspectShape, _ tier: SizeTier, upscaled: Bool = false) -> SizeProfile {
        SizeProfile(base: .preset(shape, tier), upscaled: upscaled)
    }

    static func custom(width: Int32, height: Int32, upscaled: Bool) -> SizeProfile {
        SizeProfile(base: .custom(width: width, height: height), upscaled: upscaled)
    }

    /// Every preset (not custom sizes): the values the API lists.
    static var allCases: [SizeProfile] {
        AspectShape.allCases.flatMap { shape in
            SizeTier.allCases.flatMap { tier in
                [false, true].map { preset(shape, tier, upscaled: $0) }
            }
        }
    }

    var isCustom: Bool {
        if case .custom = base { return true }
        return false
    }

    var tier: SizeTier? {
        if case .preset(_, let tier) = base { return tier }
        return nil
    }

    /// The canvas the DiT runs at.
    var canvas: (width: Int32, height: Int32) {
        switch base {
        case .preset(let shape, let tier): return Self.presetCanvas(shape, tier)
        case .custom(let width, let height): return upscaled ? (width / 2, height / 2) : (width, height)
        }
    }

    /// The same size with the 2x upscale switched on or off. A preset keeps
    /// its canvas (so the output doubles); a custom size keeps its finished
    /// size, rounded to a multiple of 64 when switching the upscale on.
    func withUpscale(_ on: Bool) -> SizeProfile {
        guard case .custom(let width, let height) = base, on, !upscaled else {
            return SizeProfile(base: base, upscaled: on)
        }
        let range = Self.customSideRange(upscaled: true)
        func rounded(_ side: Int32) -> Int32 {
            min(max((side + 32) / 64 * 64, range.lowerBound), range.upperBound)
        }
        return .custom(width: rounded(width), height: rounded(height), upscaled: true)
    }

    var shape: AspectShape {
        switch base {
        case .preset(let shape, _): return shape
        case .custom(let width, let height):
            return width > height ? .landscape : width < height ? .portrait : .square
        }
    }

    /// Output size and, when upscaled, the lower internal render size
    /// (render 0 = generated directly at the output size).
    var dimensions: (width: Int32, height: Int32, renderWidth: Int32, renderHeight: Int32) {
        let canvas = canvas
        return upscaled ? (canvas.width * 2, canvas.height * 2, canvas.width, canvas.height)
                        : (canvas.width, canvas.height, 0, 0)
    }

    /// The size closest to a video's own, for continuing it: the video's
    /// size if it can be generated directly; else that size as the finished
    /// one, generated at half and upscaled; and if even half is too much, the
    /// largest canvas within the limits at the video's aspect. A preset when
    /// it comes out as one.
    static func matching(videoWidth: Int, height videoHeight: Int) -> SizeProfile {
        let width = Double(max(videoWidth, 1)), height = Double(max(videoHeight, 1))
        let maxSide = Double(customCanvasSideRange.upperBound), minSide = Double(customCanvasSideRange.lowerBound)
        let limit = Double(customMaxPixels)
        func side(_ value: Double, step: Int32, factor: Int32) -> Int32 {
            let range = customSideRange(upscaled: factor == 2)
            let rounded = Int32((value / Double(step)).rounded()) * step
            return min(max(rounded, range.lowerBound), range.upperBound)
        }
        var profile: SizeProfile
        if width * height <= limit && width <= maxSide && height <= maxSide {
            profile = .custom(width: side(max(width, minSide), step: 32, factor: 1),
                              height: side(max(height, minSide), step: 32, factor: 1), upscaled: false)
        } else {
            let half = (width / 2, height / 2)
            let scale = min(1, (limit / (half.0 * half.1)).squareRoot(), maxSide / half.0, maxSide / half.1)
            profile = .custom(width: side(width * scale, step: 64, factor: 2),
                              height: side(height * scale, step: 64, factor: 2), upscaled: true)
        }
        // Rounding up may cross the limit: a step down on the longer side.
        while profile.ditPixels > customMaxPixels, case .custom(var w, var h) = profile.base {
            let step = customSideStep(upscaled: profile.upscaled)
            if w >= h { w -= step } else { h -= step }
            profile = .custom(width: w, height: h, upscaled: profile.upscaled)
        }
        for shape in AspectShape.allCases {
            for tier in SizeTier.allCases {
                let preset = SizeProfile.preset(shape, tier, upscaled: profile.upscaled)
                if preset.canvas == profile.canvas { return preset }
            }
        }
        return profile
    }

    var ditPixels: Int { Int(canvas.width) * Int(canvas.height) }
    var outputPixels: Int { Int(dimensions.width) * Int(dimensions.height) }

    var resolutionLabel: String {
        let d = dimensions
        return "\(d.width)×\(d.height)"
    }

    var canvasLabel: String { "\(canvas.width)×\(canvas.height)" }

    var label: String {
        let name = isCustom ? String(localized: "Custom") : shape.label
        let text = "\(name) \(resolutionLabel)"
        return upscaled ? String(localized: "\(text) (2x from \(canvasLabel))") : text
    }

    private static let legacyNames: [String: SizeProfile] = [
        "smallSquare": preset(.square, .small),
        "square": preset(.square, .medium),
        "landscapeNative": preset(.landscape, .medium),
        "landscapeUpscaled": preset(.landscape, .medium, upscaled: true),
        "portraitNative": preset(.portrait, .medium),
        "portraitUpscaled": preset(.portrait, .medium, upscaled: true),
    ]

    /// Legacy names for the sizes that had one, else
    /// "<shape>-<tier>[-x2]" or "custom-<W>x<H>[-x2]".
    var rawValue: String {
        if let legacy = Self.legacyNames.first(where: { $0.value == self }) { return legacy.key }
        let suffix = upscaled ? "-x2" : ""
        switch base {
        case .preset(let shape, let tier): return "\(shape.rawValue)-\(tier.rawValue)\(suffix)"
        case .custom(let width, let height): return "custom-\(width)x\(height)\(suffix)"
        }
    }

    init(base: Base, upscaled: Bool) {
        self.base = base
        self.upscaled = upscaled
    }

    init?(rawValue: String) {
        if let legacy = Self.legacyNames[rawValue] {
            self = legacy
            return
        }
        var parts = rawValue.split(separator: "-").map(String.init)
        let upscaled = parts.last == "x2"
        if upscaled { parts.removeLast() }
        if parts.count == 2, parts[0] == "custom" {
            let size = parts[1].split(separator: "x").compactMap { Int32($0) }
            guard size.count == 2,
                  Self.isWellFormedCustom(width: size[0], height: size[1], upscaled: upscaled) else { return nil }
            self = .custom(width: size[0], height: size[1], upscaled: upscaled)
        } else if parts.count == 2, let shape = AspectShape(rawValue: parts[0]),
                  let tier = SizeTier(rawValue: parts[1]) {
            self = .preset(shape, tier, upscaled: upscaled)
        } else {
            return nil
        }
    }
}

// "Screen Shape": the spec asks for a semantic ratio choice (Landscape/Square/Portrait)
// rather than raw dimensions at the top level - only the three shapes that
// SizeProfile actually offers, never a fabricated 16:9/9:16.
enum AspectShape: String, CaseIterable, Identifiable {
    case landscape, square, portrait
    var id: String { rawValue }

    var label: String {
        switch self {
        case .landscape: return String(localized: "Landscape")
        case .square: return String(localized: "Square")
        case .portrait: return String(localized: "Portrait")
        }
    }

    var systemImage: String {
        switch self {
        case .landscape: return "rectangle"
        case .square: return "square"
        case .portrait: return "rectangle.portrait"
        }
    }
}

// "Creation Method": text-to-video vs. starting from an image. A second choice
// (ImageInputMode) narrows which image-driven mode within "From Image".
enum CreationMethod: String, CaseIterable, Identifiable {
    case text, image
    var id: String { rawValue }

    var label: String {
        switch self {
        case .text: return String(localized: "From text")
        case .image: return String(localized: "From images")
        }
    }
}

// FL2VA (first/last frame) and Ref2VA (reference images/videos/audio) use
// different transformer checkpoints/caches and can't be mixed (see
// build_job() in gui/server.py). Ref2VA itself accepts still images,
// videos, and audio-only files as references (H3ReferenceKind in
// H3Engine.swift) - the case name predates video/audio support here and
// stays for compatibility.
enum ImageInputMode: String, CaseIterable, Identifiable {
    case firstLastFrame, referenceImage
    var id: String { rawValue }

    var label: String {
        switch self {
        case .firstLastFrame: return String(localized: "First/last image")
        case .referenceImage: return String(localized: "Reference images, videos and audio")
        }
    }
}

// How the DiT weights are served. The three are mutually exclusive in the
// engine, not just in the UI:
// - attentionCache: pre-quantized int8 cache streamed from disk (+ streamed
//   MLP). Fast, needs the cache file, an M5-class GPU (tensor ops gate the
//   int8 path, h3_gpu.m).
// - resident: every DiT block loaded fully into memory at once instead of
//   streamed - h3_dit.c's plain load_block() path, the same one
//   attentionCache falls back on when H3_ATTENTION_CACHE isn't set. Needs
//   no cache file (quantizes to int8 in place at load time on a tensor-
//   capable GPU, same ~28s cost as building a cache, just not saved to
//   disk; falls back to full BF16 residency on older GPUs), but needs enough RAM to hold that residency - meant for a Mac with
//   memory to spare, not the default choice.
// - ssdStreaming: the original BF16 checkpoint, two blocks resident at a
//   time. No cache or quantization needed and far less memory, but slower.
// LoRA stacks apply in all three (h3_lora.c patches whichever weights the
// mode loads or streams).
// Approximations the engine already implements and validated (h3.h):
// DiT block skipping in HyperFlow's or H3-Tiny's order (dit_layers, dit_layer_order), transformer-core reuse across
// steps (core_reuse) and horizontal token pairing in the middle blocks
// (token_reduction). See GenerationViewModel.speedSettings for the values
// and the measurements behind them.
/// Which DiT blocks a layer count below 50 leaves out first (h3.h
/// dit_layer_order). HyperFlow's order is the long-standing default;
/// H3-Tiny's keeps the blocks the audio depends on. With the cat, ambient,
/// talking, music and reference scenes (plans/H3_TINY_PLAN.md 2-3),
/// HyperFlow's order broke the background sound at 42-43 layers, while
/// H3-Tiny's kept it down to 42; 42 lost two reference pictures in pi-H3
/// 2-step and plain H3, 43 kept them; 40 broke the audio either way.
enum DitLayerOrder: String, CaseIterable, Identifiable, Codable {
    case hyperflow
    case h3tiny

    var id: String { rawValue }

    var label: String {
        switch self {
        case .hyperflow: return String(localized: "HyperFlow's order")
        case .h3tiny: return String(localized: "H3-Tiny's order")
        }
    }

    /// h3.h H3_DIT_LAYER_ORDER_*.
    var engineValue: Int32 {
        switch self {
        case .hyperflow: return 0
        case .h3tiny: return 1
        }
    }

    /// Stored in drafts and presets: nil for the default, so ones saved
    /// before this setting still match.
    var storedValue: String? { self == .hyperflow ? nil : rawValue }

    init(stored: String?) {
        self = stored.flatMap(DitLayerOrder.init(rawValue:)) ?? .hyperflow
    }
}

enum SpeedMode: String, CaseIterable, Identifiable, Codable {
    case quality, fast, fastest
    var id: String { rawValue }

    var label: String {
        switch self {
        case .quality: return String(localized: "Standard (best quality)")
        case .fast: return String(localized: "Fast")
        case .fastest: return String(localized: "Fastest")
        }
    }

    var summaryLabel: String {
        switch self {
        case .quality: return String(localized: "Standard")
        case .fast: return String(localized: "Fast")
        case .fastest: return String(localized: "Fastest")
        }
    }
}

/// Advanced Settings' “Attention Computation”: how the DiT's attention is computed. Fast
/// (ccv's int8) and Sol-Attn (ccv's int8 block-sparse, h3_params.
/// sparse_attention) need an M5's neural accelerators and a ccv build
/// (H3Engine.fastAttentionAvailable), and exclude each other.
enum AttentionMethod: String, CaseIterable, Identifiable, Codable {
    case standard, fast, sol
    var id: String { rawValue }

    var label: String {
        switch self {
        case .standard: return String(localized: "Standard")
        case .fast: return String(localized: "Fast (int8)")
        case .sol: return String(localized: "Sol-Attn (sparse)")
        }
    }
}

/// Sol-Attn's routing threshold (h3_params.sparse_attention_tau): the two
/// values measured (plans/PI_H3_PLAN.md 8.15). Higher keeps fewer exact
/// blocks: faster, further from the standard attention.
enum SolStrength: String, CaseIterable, Identifiable, Codable {
    case moderate, strong
    var id: String { rawValue }

    var tau: Double { self == .moderate ? 0.5 : 1.0 }

    init(tau: Double) { self = tau > 0.75 ? .strong : .moderate }

    var label: String {
        switch self {
        case .moderate: return String(localized: "Faster (0.5)")
        case .strong: return String(localized: "Fastest (1.0)")
        }
    }
}

enum ComputeMode: String, CaseIterable, Identifiable, Codable {
    case attentionCache, resident, ssdStreaming
    var id: String { rawValue }

    /// Whether it only runs on a GPU with the int8 tensor-op path (M5): the
    /// engine's table (h3_compute_mode) says, by this mode's name.
    var needsTensorOps: Bool { H3ComputeModes.needsTensorOps(named: rawValue) }

    var label: String {
        switch self {
        case .attentionCache: return String(localized: "Fast (int8 cache)")
        case .resident: return String(localized: "Resident (for plenty of memory, no cache)")
        case .ssdStreaming: return String(localized: "Low memory (SSD streaming)")
        }
    }

    var summaryLabel: String {
        switch self {
        case .attentionCache: return String(localized: "int8 cache")
        case .resident: return String(localized: "Resident")
        case .ssdStreaming: return String(localized: "SSD streaming")
        }
    }
}

// Immutable snapshot of exactly what a completed generation used - kept
// separate from the live, still-editable draft in GenerationViewModel so
// showing "View Settings" or reusing it never depends on (and is never
// clobbered by) whatever the user has since typed. See invariant #1/#10 in
// the design spec.
/// One adapter of the stack a generation actually used.
struct ResolvedLoRA: Equatable {
    let name: String
    let path: String
    let strength: Float
}

struct ResolvedResult {
    let prompt: String
    let creationMethod: CreationMethod
    let imageInputMode: ImageInputMode?
    let sizeProfile: SizeProfile
    let requestedSeconds: Int
    let requestedFrames: Int
    let actualFrameCount: Int
    let fps: Int
    var actualDurationSeconds: Double?
    let steps: Int
    let denoiseReuse: Int           // the form's setting
    let effectiveDenoiseReuse: Int  // what ran (1 under a speed preset)
    let ditLayers: Int
    var ditLayerOrder: DitLayerOrder = .hyperflow
    let computeMode: ComputeMode
    let speedMode: SpeedMode
    // Requested (the checkbox), and what the engine reports actually ran.
    let fastAttention: Bool
    let ccvAttentionCalls: Int
    let ccvAttentionDirectCalls: Int
    /// Sol-Attn requested, and its threshold (nil: not requested).
    var solTau: Double? = nil
    let seed: UInt64
    let seedWasRandom: Bool
    let loras: [ResolvedLoRA]
    let sampling: GenerationViewModel.SamplingSettings
    /// File names of the images/videos/audio the mode used.
    let references: [String]
    let deviceLine: String
    let completedAt: Date
    // Wall-clock time from pressing generate to the finished file.
    let generationSeconds: Double
    /// Lip sync: the held audio file's name and where in it the video starts.
    var forcedAudio: String? = nil
    var forcedAudioOffset: Double = 0
    /// The project video this one continues, and the frames carried over.
    var continuedFrom: String? = nil
    var continueFrames: Int = continuationFrames
    /// Joined generation: how many clips were joined (of how many planned), and
    /// the clip length asked for.
    var chained = false
    var joinedClipCount: Int? = nil
    /// Brought in to be continued, from this file (not generated).
    var importedFrom: String? = nil
    /// Enlarged 2x after it was made, from this project video.
    var upscaledFrom: String? = nil
    var upscaler: VideoUpscaler? = nil
    var upscaleFactor: UpscaleFactor? = nil
    var upscaleStrength: OpenH3Strength? = nil
    /// SeedVR2 Video's windows.
    var upscaleWindow: SeedVR2VideoWindow? = nil
    var plannedClipCount: Int? = nil
    var chainClipFrames: Int? = nil
    /// What each clip added to the prompt (per-clip instructions).
    var clipPrompts: [String]? = nil
    var clipReferences: [Bool]? = nil
    /// Custom Clips: each clip's own settings.
    var customClips: [ChainClipSpec]? = nil
    /// "hyperflow" when HyperFlow H3 Flash made it (ProjectDraft.modelFamily).
    var modelFamily: String? = nil
    /// The light text encoder it was made with (ProjectDraft.textEncoder).
    var textEncoder: String? = nil

    var seedDecimalString: String { String(seed) }

    /// From the path that actually ran; a diagnostic environment override
    /// can route through ccv even with the setting at Standard.
    var attentionSummary: String {
        if let solTau {
            let label = AttentionMethod.sol.label
            if ccvAttentionCalls == 0 { return String(localized: "\(label) (requested but not used)") }
            return String(localized: "\(label), tau \(String(format: "%.1f", solTau))")
        }
        let fast = AttentionMethod.fast.label
        if ccvAttentionCalls == 0 {
            return fastAttention ? String(localized: "\(fast) (requested but not used)") : AttentionMethod.standard.label
        }
        let path = ccvAttentionDirectCalls == ccvAttentionCalls
            ? fast : String(localized: "\(fast), in part (ccv path)")
        return fastAttention ? path : path + String(localized: " (via the diagnostic environment variable)")
    }

    var settingsSummaryText: String {
        let method = imageInputMode.map { String(localized: "\(creationMethod.label) (\($0.label))") }
            ?? creationMethod.label
        let actual = actualDurationSeconds.map { String(format: String(localized: "%.1f s"), $0) }
            ?? String(localized: "unknown")
        var reuseLine = String(localized: "Denoiser reuse (reuse): \(effectiveDenoiseReuse)")
        if effectiveDenoiseReuse != denoiseReuse {
            reuseLine += String(localized: " (setting \(denoiseReuse); run at 1 because of the speed preset)")
        }
        var layersLine = String(localized: "Layer count: \(ditLayers) / 50")
        if ditLayers < 50 && ditLayerOrder != .hyperflow {
            layersLine += String(localized: " (\(ditLayerOrder.label))")
        }
        let seedLine = seedWasRandom
            ? String(localized: "Seed: \(seedDecimalString) (chosen at random)")
            : String(localized: "Seed: \(seedDecimalString) (fixed)")
        if let importedFrom {
            return String(localized: "Imported video: \(importedFrom) (not generated by H3MacPi; converted to the current size and 24 fps so it can be continued)")
        }
        var lines = [
            String(localized: "Prompt: \(prompt)"),
            String(localized: "Mode: \(method)"),
            String(localized: "Shape: \(sizeProfile.label)"),
            String(localized: "Length: \(requestedSeconds) s requested / \(actual) actual"),
            String(localized: "Steps: \(steps)"),
            reuseLine,
            layersLine,
            String(localized: "Compute mode: \(computeMode.label)"),
            String(localized: "Speed: \(speedMode.label)"),
            String(localized: "Attention: \(attentionSummary)"),
            String(localized: "Generation time: \(formatElapsed(generationSeconds))"),
            seedLine,
        ]
        if modelFamily == "hyperflow" { // H3ModelFamily.hyperflow
            // Its own schedule on all of its blocks: no reuse, layer count
            // or speed preset to report.
            let hidden: Set<String> = [reuseLine, layersLine,
                                       String(localized: "Speed: \(speedMode.label)")]
            lines.removeAll { hidden.contains($0) }
            lines.insert(String(localized: "Model: HyperFlow H3 Flash (for 4, 6 or 8 steps)"), at: min(4, lines.count))
        }
        if let encoder = textEncoder.flatMap(TextEncoderChoice.init(rawValue:)), encoder != .standard {
            lines.insert(String(localized: "Text encoder: \(encoder.label)"), at: min(4, lines.count))
        }
        if let upscaledFrom {
            lines.insert(String(localized: "Enlarged afterwards: \(upscaledFrom) at \((upscaleFactor ?? .two).label) (\((upscaler ?? .standard).label)). The settings below are the original's."), at: 0)
            if let upscaleStrength {
                lines.insert(String(localized: "Redraw strength: \(upscaleStrength.label)"), at: 1)
            }
            if let upscaleWindow {
                lines.insert(String(localized: "SeedVR2 video windows: \(upscaleWindow.label)"), at: 1)
            }
        }
        for lora in loras {
            let file = URL(fileURLWithPath: lora.path).lastPathComponent
            // As a String: a Float interpolated into a localized string
            // formats as %f ("0.800000").
            let strength = "\(lora.strength)"
            lines.append(lora.strength == 1
                ? String(localized: "Add-on model (LoRA): \(file)")
                : String(localized: "Add-on model (LoRA): \(file) (strength \(strength))"))
        }
        if sampling.renoise {
            lines.append(String(localized: "Step rule: re-noise (LCM-style, set by the add-on model)"))
        }
        if sampling.audioShift > 0 {
            // As a String, like the LoRA strength above.
            let shift = "\(sampling.audioShift)"
            lines.append(String(localized: "Audio shift: \(shift) (set by the add-on model)"))
        }
        if !references.isEmpty {
            lines.append(String(localized: "References: \(references.joined(separator: ", "))"))
        }
        if let joinedClipCount {
            let clip = chainClipFrames.flatMap(ChainClipLength.init(rawValue:))?.label
            var line = String(localized: "Joined video: \(joinedClipCount) clips joined over \(continueFrames)-frame overlaps")
            if let clip { line += String(localized: " (\(clip) each)") }
            if let plannedClipCount, plannedClipCount > joinedClipCount {
                line += String(localized: " (stopped before all \(plannedClipCount) planned clips)")
            }
            lines.append(line)
        }
        if let clipPrompts {
            lines.append(String(localized: "Directions for each clip:"))
            for (index, text) in clipPrompts.enumerated() {
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                lines.append(trimmed.isEmpty
                    ? String(localized: "  Clip \(index + 1): (common directions only)")
                    : String(localized: "  Clip \(index + 1): \(trimmed)"))
            }
        }
        if let customClips {
            lines.append(String(localized: "Custom Clips:"))
            for (index, clip) in customClips.enumerated() {
                var parts = [String(localized: "\(clip.seconds) s")]
                let text = clip.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
                if index > 0 {
                    switch clip.images {
                    case .same: break
                    case .references:
                        let names = clip.references.map { URL(fileURLWithPath: $0.path).lastPathComponent }
                        parts.append(names.isEmpty ? String(localized: "no reference images")
                                                   : String(localized: "References: \(names.joined(separator: ", "))"))
                    case .frames:
                        if let first = clip.firstFrame {
                            parts.append(String(localized: "first frame: \(URL(fileURLWithPath: first).lastPathComponent) (cut)"))
                        }
                        if let last = clip.lastFrame {
                            parts.append(String(localized: "last frame: \(URL(fileURLWithPath: last).lastPathComponent)"))
                        }
                    }
                    switch clip.audio {
                    case .carryOn: break
                    case .none: parts.append(String(localized: "No lip sync"))
                    case .file:
                        if let path = clip.audioPath {
                            let offset = formatAudioOffset(clip.audioOffset)
                            parts.append(String(localized: "audio: \(URL(fileURLWithPath: path).lastPathComponent) (from \(offset) s)"))
                        }
                    }
                }
                let head = String(localized: "  Clip \(index + 1) (\(parts.joined(separator: ", ")))")
                lines.append(text.isEmpty ? head : head + ": " + text)
            }
        }
        if let clipReferences, clipReferences.contains(false) {
            let off = clipReferences.indices.filter { !clipReferences[$0] }.map { String($0 + 1) }
            lines.append(String(localized: "Clips without reference images: \(off.joined(separator: ", "))"))
        }
        if let continuedFrom {
            lines.append(String(localized: "Continues: \(continuedFrom) (its last \(continueFrames) frames carried over)"))
        }
        if let forcedAudio {
            let offset = formatAudioOffset(forcedAudioOffset)
            lines.append(String(localized: "Matched to audio (lip sync): \(forcedAudio) (from \(offset) s)"))
        }
        lines.append(String(localized: "System: \(deviceLine)"))
        return lines.joined(separator: "\n")
    }
}
