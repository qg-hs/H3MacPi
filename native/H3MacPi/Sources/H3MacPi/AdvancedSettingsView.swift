import H3Engine
import SwiftUI

/// Advanced Settings as its own dialog, opened from the composer's button. Everything here applies from the next generation.
struct AdvancedSettingsView: View {
    @ObservedObject var viewModel: GenerationViewModel
    @ObservedObject var library: ModelLibrary
    @Binding var showingModelManager: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @State private var settingUpEncoder: TextEncoderChoice?
    /// The tab last open (AdvancedSettingsTab's raw value); the API's
    /// window/show can set it.
    @AppStorage(AdvancedSettingsTab.defaultsKey) private var tabName = AdvancedSettingsTab.basic.rawValue

    private var palette: H3Palette { H3Palette(colorScheme) }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Advanced Settings").font(.system(size: 16, weight: .semibold))
                    .tutorialAnchor(.advancedSettings, viewModel.tutorial)
                if viewModel.hasSettingsChanges {
                    Text("Modified").font(.caption).foregroundStyle(palette.accent)
                }
                Spacer()
            }
            .padding(H3Spacing.lg)

            tabBar
                .padding(.horizontal, H3Spacing.lg)
                .padding(.bottom, H3Spacing.md)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: H3Spacing.lg) {
                    switch tab {
                    case .basic:
                        sizeSection
                        stepsSection
                        chainSection
                        seedSection
                        textEncoderSection
                    case .speed:
                        computeModeSection
                        if viewModel.isHyperFlow {
                            hyperFlowNote
                        } else {
                            speedSection
                            reuseSection
                            layersSection
                        }
                    case .lora:
                        loraSection
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(H3Spacing.lg)
            }

            Divider()

            HStack {
                Button("Restore Defaults") { viewModel.resetAdvancedSettings() }
                Spacer()
                if viewModel.isGenerating {
                    Text("Changes apply from the next generation").font(.caption).foregroundStyle(palette.textSecondary)
                }
                Button("Close") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(H3Spacing.lg)
        }
        .frame(width: 540, height: 720)
        .background(palette.canvas)
    }

    // MARK: Tabs

    private var tab: AdvancedSettingsTab {
        AdvancedSettingsTab(rawValue: tabName) ?? .basic
    }

    /// Basic · Speed · Additional Models, each marked when a setting on it differs
    /// from the default (like Changed).
    private var tabBar: some View {
        HStack(spacing: 2) {
            ForEach(AdvancedSettingsTab.allCases) { item in
                let selected = item == tab
                Button {
                    tabName = item.rawValue
                } label: {
                    HStack(spacing: 5) {
                        Text(item.label)
                            .font(.system(size: 13, weight: selected ? .semibold : .regular))
                        if hasChanges(on: item) {
                            Circle().fill(palette.accent).frame(width: 6, height: 6)
                                .accessibilityLabel(Text("Modified"))
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
                    .background(selected ? palette.textSecondary.opacity(0.18) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(palette.textSecondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }

    private func hasChanges(on tab: AdvancedSettingsTab) -> Bool {
        switch tab {
        case .basic: return viewModel.hasBasicSettingsChanges
        case .speed: return viewModel.hasSpeedSettingsChanges
        case .lora: return viewModel.hasLoRASettingsChanges
        }
    }

    // MARK: Generation Steps

    private var stepsSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Steps").font(.caption).foregroundStyle(palette.textSecondary)
            Picker("Steps", selection: $viewModel.steps) {
                ForEach(viewModel.availableSteps, id: \.self) { value in
                    Text("\(value)").tag(value)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .frame(maxWidth: 120)
            if viewModel.isHyperFlow {
                Text("HyperFlow H3 Flash generates in 4, 6 or 8 steps (6 by default).")
                    .font(.caption)
                    .foregroundStyle(palette.textSecondary)
            } else if viewModel.usesPiH3 {
                Text("A pi-H3 add-on model generates in 2 or 4 steps.")
                    .font(.caption)
                    .foregroundStyle(PiH3Rules.steps.contains(viewModel.effectiveSteps)
                                     ? palette.textSecondary : palette.errorColor)
            }
        }
    }

    // MARK: Size

    /// The size in use, shown only: it is chosen in the prompt field's “Screen Shape”
    /// “Size”, a custom one through Size > Custom… (CustomVideoSizeSheet).
    private var sizeSection: some View {
        let profile = viewModel.sizeProfile
        return VStack(alignment: .leading, spacing: 4) {
            Text("Size").font(.caption).foregroundStyle(palette.textSecondary)
            Text("Current: \(profile.label)")
            if !profile.isWithinCustomLimit {
                Text("The size generated is above the limit (\(SizeProfile.customMaxPixels.formatted()) pixels), so it cannot be generated as it is. Make it smaller with Size > Custom… in the prompt panel.")
                    .font(.caption)
                    .foregroundStyle(palette.errorColor)
            }
            Text("Choose the size in the prompt panel: a preset with Shape and Size, or a width and height of your own with Custom… in the Size menu.")
                .font(.caption)
                .foregroundStyle(palette.textSecondary)
            if let estimate = viewModel.draftEstimatedSeconds {
                let minutes = max(Int((estimate / 60).rounded(.up)), 1)
                Text("Estimate on this Mac: about \(minutes) min (from the current settings and past generations)")
                    .font(.caption)
                    .foregroundStyle(palette.textSecondary)
                if estimate > GenerationViewModel.longGenerationSeconds {
                    Text("This is expected to take over an hour. Consider a smaller size, a shorter length or fewer steps.")
                        .font(.caption)
                        .foregroundStyle(palette.errorColor)
                }
            }
        }
    }

    private var computeModeSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Compute mode").font(.caption).foregroundStyle(palette.textSecondary)
            Picker("Compute mode", selection: $viewModel.computeMode) {
                ForEach(ComputeMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                        .disabled(mode.needsTensorOps && !viewModel.supportsInt8Cache)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .frame(maxWidth: 260)
            switch !viewModel.modelFamily.can(.attentionCache) && viewModel.computeMode == .attentionCache ? nil : viewModel.computeMode {
            case nil:
                Text(viewModel.effectiveComputeMode == .resident
                     ? "HyperFlow H3 Flash does not use the int8 cache. On this Mac it generates resident (int8)."
                     : "HyperFlow H3 Flash does not use the int8 cache. On this Mac it generates with SSD streaming.")
                    .font(.caption)
                    .foregroundStyle(palette.textSecondary)
            case .attentionCache?:
                Text("Computes while reading a prebuilt int8 cache. Fast. Needs the cache and a GPU with tensor units (M5 or later).")
                    .font(.caption)
                    .foregroundStyle(palette.textSecondary)
            case .resident?:
                Text("Loads the whole model into memory at every launch instead of using a cache file. On a GPU with tensor units (M5 or later) it stays resident as int8, otherwise as BF16, so it is meant for a Mac with plenty of memory.")
                    .font(.caption)
                    .foregroundStyle(palette.textSecondary)
            case .ssdStreaming?:
                Text("Computes from the original BF16 model, reading only the blocks it needs from the SSD. Uses little memory but is slower. No cache is used.")
                    .font(.caption)
                    .foregroundStyle(palette.textSecondary)
            }
            if viewModel.supportsInt8Cache && viewModel.computeMode == .attentionCache && viewModel.modelFamily.can(.attentionCache) {
                attentionCacheBuildSection
            }
            if viewModel.isHeavySsdStreamingConfig {
                Text("The maximum resolution with a long duration and SSD streaming can run short of memory and swap, becoming very slow (possibly hours). A lower resolution or a shorter duration is recommended.")
                    .font(.caption)
                    .foregroundStyle(palette.errorColor)
            }
            if viewModel.isLowMemoryForResident {
                Text("With this Mac's physical memory, resident mode may swap. The int8 cache or SSD streaming is recommended.")
                    .font(.caption)
                    .foregroundStyle(palette.errorColor)
            }
        }
    }

    /// Why the speed, reuse, layer and LoRA settings are gone for a
    /// HyperFlow model (h3.c refuses them; the form keeps them for a plain
    /// H3 model).
    private var hyperFlowNote: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("HyperFlow H3 Flash (experimental)").font(.caption).foregroundStyle(palette.textSecondary)
            Text("This model is distilled for few steps, so the speed, reuse and layer settings and add-on models (LoRA) are not used. They work again as before when you switch to a regular MiniMax-H3 model.")
                .font(.caption)
                .foregroundStyle(palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var speedSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Speed").font(.caption).foregroundStyle(palette.textSecondary)
            Picker("Speed", selection: $viewModel.speedMode) {
                ForEach(SpeedMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 300)
            .disabled(viewModel.usesPiH3)
            Text(viewModel.usesPiH3
                 ? String(localized: "While a pi-H3 add-on model is on, every step is computed in full (the speed setting is kept and used again once the add-on model is off).")
                 : speedDescription)
                .font(.caption)
                .foregroundStyle(palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if viewModel.fastAttentionAvailable {
                Text("Attention (experimental)").font(.caption).foregroundStyle(palette.textSecondary)
                    .padding(.top, 6)
                Picker("Attention (experimental)", selection: $viewModel.attentionMethod) {
                    ForEach(AttentionMethod.allCases) { method in
                        Text(method.label).tag(method)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 360)
                if viewModel.attentionMethod == .sol {
                    Picker("Sparsity", selection: $viewModel.solStrength) {
                        ForEach(SolStrength.allCases) { strength in
                            Text(strength.label).tag(strength)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 360)
                }
                Text(attentionDescription)
                    .font(.caption)
                    .foregroundStyle(palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if viewModel.isGenerating {
                    Text("Changes made while generating apply from the next generation.")
                        .font(.caption)
                        .foregroundStyle(palette.textSecondary)
                }
            }
        }
    }

    private var attentionDescription: String {
        switch viewModel.attentionMethod {
        case .standard:
            return String(localized: "Computes the attention in full.")
        case .fast:
            return String(localized: "Computes attention in int8 on the M5's neural accelerators. The longer the video, the larger the gain (about 1.4x at 15 s and 20 steps, about 1.3 GB more memory); short videos gain little and can be slower in some conditions. The same seed gives a different video than standard. It can be combined with the speed setting above and with reuse, but the speed and quality of those combinations are not fully verified.")
        case .sol:
            return String(localized: "Computes the attention in int8 on the M5's neural accelerators, skipping part of it (never in the first 2 layers, nor for the text and audio). The gain grows with the picture size: at 20 steps for 5 seconds, denoising took about 16–20% less time at 512×512 and about 24–37% less at 960×544 (about 2 GB more memory at 960×544). With pi-H3 in 2 steps at 864×480 for 5 seconds, the whole generation went from about 137 s to about 101 s (Faster) and about 95 s (Fastest). The same seed gives a different picture and sound from Standard. Clips of 10 seconds or more, generation from images and combining it with the speed settings above have not been checked.")
        }
    }

    private var speedDescription: String {
        switch viewModel.speedMode {
        case .quality:
            return String(localized: "Computes everything, with no shortcuts.")
        case .fast:
            return String(localized: "Reuses transformer results across steps (about 2.7x faster in the DiT phase at 5 s and 20 steps). Quality holds, but the same seed gives a different composition than standard.")
        case .fastest:
            return String(localized: "Fast, plus computing some tokens together (about 2.9x faster in the DiT phase at 5 s and 20 steps). Fine detail can get slightly softer.")
        }
    }

    /// Shown under the compute-mode picker when the current mode/reference
    /// selection needs a cache that doesn't exist yet on disk - lets the
    /// user build it in-app instead of just being told it's missing.
    private var attentionCacheBuildSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            if viewModel.isBuildingCache {
                HStack {
                    ProgressView(value: viewModel.cacheBuildProgress)
                        .frame(maxWidth: 200)
                    Text(viewModel.cacheBuildProgress.map { String(localized: "\(Int($0 * 50))/50 blocks") } ?? String(localized: "Preparing…"))
                        .font(.caption)
                        .foregroundStyle(palette.textSecondary)
                    Spacer()
                    Button("Cancel") { viewModel.cancelCacheBuild() }
                        .font(.caption)
                }
                Text("Building the cache. Reading and quantizing the model weights takes from several tens of seconds to about a minute.")
                    .font(.caption)
                    .foregroundStyle(palette.textSecondary)
            } else if viewModel.attentionCacheMissing {
                HStack {
                    Text("There is no int8 cache yet.")
                        .font(.caption)
                        .foregroundStyle(palette.errorColor)
                    Spacer()
                    Button("Build Cache…") { viewModel.buildMissingAttentionCache() }
                        .font(.caption)
                }
            }
            if let cacheBuildError = viewModel.cacheBuildError {
                Text(cacheBuildError)
                    .font(.caption)
                    .foregroundStyle(palette.errorColor)
            }
        }
    }

    private var reuseSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Denoiser reuse (reuse)").font(.caption).foregroundStyle(palette.textSecondary)
            Picker("Denoiser reuse", selection: $viewModel.denoiseReuse) {
                ForEach(reuseRange, id: \.self) { value in
                    Text(reuseLabel(value)).tag(value)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .frame(maxWidth: 200)
            .disabled(viewModel.speedMode != .quality || viewModel.usesPiH3)
            Text("Runs the model only once every N steps and fills in the rest from earlier results. Higher is faster, and quality may drop.")
                .font(.caption)
                .foregroundStyle(palette.textSecondary)
            if viewModel.usesPiH3 {
                Text("While a pi-H3 add-on model is on, it runs at reuse 1 (the setting is kept and used again once the add-on model is off).")
                    .font(.caption)
                    .foregroundStyle(palette.textSecondary)
            } else if viewModel.speedMode != .quality {
                Text("While speed is “\(viewModel.speedMode.label)”, generation runs at reuse 1, since reuse can't be combined with transformer reuse (the setting is kept and used again when you switch back to “Standard”).")
                    .font(.caption)
                    .foregroundStyle(palette.textSecondary)
            }
            if viewModel.effectiveDenoiseReuse > 1 && viewModel.steps <= 7 {
                Text("With few steps, the model actually runs very few times.")
                    .font(.caption)
                    .foregroundStyle(palette.errorColor)
            }
        }
    }

    private var layersSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Layer count (DiT blocks)").font(.caption).foregroundStyle(palette.textSecondary)
            Picker("Layer count", selection: $viewModel.ditLayers) {
                ForEach(Array(ditLayersRange.reversed()), id: \.self) { value in
                    Text(value == defaultDitLayers ? String(localized: "\(value) (all layers, standard)") : "\(value)").tag(value)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .frame(maxWidth: 200)
            Text("Below 50, the least influential blocks are skipped to go faster. Works independently of the speed setting.")
                .font(.caption)
                .foregroundStyle(palette.textSecondary)
            Text("Order to leave out").font(.caption).foregroundStyle(palette.textSecondary)
                .padding(.top, 4)
            Picker("Order to leave out", selection: $viewModel.ditLayerOrder) {
                ForEach(DitLayerOrder.allCases) { order in
                    Text(order == .hyperflow ? String(localized: "\(order.label) (standard)") : order.label).tag(order)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Text("HyperFlow's order leaves out first the blocks HyperFlow H3 Flash removed or shrank. H3-Tiny's order leaves out first the blocks H3-Tiny measured as least influential, and keeps the blocks the audio depends on.")
                .font(.caption)
                .foregroundStyle(palette.textSecondary)
            if viewModel.ditLayers < defaultDitLayers {
                switch viewModel.ditLayerOrder {
                case .hyperflow:
                    Text("Fewer layers can break the audio (in tests it held up to 47 layers and turned into noise at 45). The video changes too.")
                        .font(.caption)
                        .foregroundStyle(palette.errorColor)
                case .h3tiny:
                    Text("In our tests, the audio and the reference pictures held down to 43 layers. At 42 layers, with two reference pictures, the second picture sometimes appeared as it is. At 41 layers or fewer the audio can break. The video changes too.")
                        .font(.caption)
                        .foregroundStyle(palette.errorColor)
                }
            }
        }
    }

    private var chainSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Clip length for joined generation").font(.caption).foregroundStyle(palette.textSecondary)
            Picker("Clip length for joined generation", selection: $viewModel.chainClipLength) {
                ForEach(ChainClipLength.allCases) { length in
                    Text(length == defaultChainClipLength
                         ? String(localized: "\(length.label) (standard)") : length.label).tag(length)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 220)
            Text("Lengths over 15 s (and 15 s Joined) are made as clips of this length, each continuing the one before, joined over their overlaps (about 0.9 s) into one video. Longer clips mean fewer joins.")
                .font(.caption)
                .foregroundStyle(palette.textSecondary)
        }
    }

    private func reuseLabel(_ value: Int) -> String {
        switch value {
        case 1: return String(localized: "1 (standard)")
        case 2: return String(localized: "2 (faster)")
        default: return String(localized: "\(value) (fastest)")
        }
    }

    private var seedSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Randomness").font(.caption).foregroundStyle(palette.textSecondary)
            Picker("Randomness", selection: Binding(
                get: { !viewModel.seedFixed },
                set: { useRandom in viewModel.seedFixed = !useRandom }
)) {
                Text("Random each time").tag(true)
                Text("Fixed").tag(false)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 240)

            if viewModel.seedFixed {
                TextField("Seed", text: $viewModel.seedText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 200)
                if let message = viewModel.seedValidationMessage {
                    Text(message).font(.caption).foregroundStyle(palette.errorColor)
                }
            }
        }
    }

    /// Text Encoder: H3's own, or a light one (TextEncoderSetup.swift).
    private var textEncoderSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Text encoder").font(.caption).foregroundStyle(palette.textSecondary)
            HStack {
                Picker("Text encoder", selection: $viewModel.textEncoder) {
                    ForEach(TextEncoderChoice.allCases) { choice in
                        Text(choice.isReady ? choice.label : String(localized: "\(choice.label) (not set up)"))
                            .tag(choice)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 340)
                if viewModel.textEncoder != .standard {
                    Button(viewModel.textEncoder.isReady ? String(localized: "Manage…") : String(localized: "Set up…")) {
                        settingUpEncoder = viewModel.textEncoder
                    }
                    .font(.caption)
                }
            }
            Text(viewModel.textEncoder.summary)
                .font(.caption).foregroundStyle(palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if viewModel.textEncoder != .standard {
                Text("An experimental feature. It works with text and images (first and last frames, image references), not with reference videos or audio, continuations, joined clips or given audio. The same seed gives a different video than the standard encoder.")
                    .font(.caption).foregroundStyle(palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let message = viewModel.textEncoderValidationMessage {
                Text(message).font(.caption).foregroundStyle(palette.errorColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .sheet(item: $settingUpEncoder) { choice in
            TextEncoderSetupView(choice: choice) { settingUpEncoder = nil }
        }
    }

    private var loraSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Add-on models (LoRA)").font(.caption).foregroundStyle(palette.textSecondary)
                Spacer()
                Button("Manage…") {
                    // One sheet at a time: close this dialog, then open the
                    // model manager from the main window.
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { showingModelManager = true }
                }
                    .font(.caption)
            }
            let usable = viewModel.modelFamily.can(.lora)
            if !usable {
                Text("The selected model (\(viewModel.modelFamily.label)) cannot use add-on models (LoRA). The ones switched on stay on and are used again after switching to a regular MiniMax-H3 model.")
                    .font(.caption)
                    .foregroundStyle(palette.errorColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if library.loras.isEmpty {
                Text("No add-on models are registered. You can add them from “Manage…”.")
                    .font(.caption)
                    .foregroundStyle(palette.textSecondary)
            } else {
                ForEach(library.loras) { entry in
                    loraStackRow(entry)
                }
                .disabled(!usable)
                Text("Add-on models that are switched on are applied together. Strength multiplies the effect they were trained with (blank = 1).")
                    .font(.caption)
                    .foregroundStyle(palette.textSecondary)
            }
            let enabled = usable ? library.enabledLoRAs : []
            let turbo = enabled.filter { $0.recommendedSteps != nil }
            if let first = turbo.first, let turboSteps = first.recommendedSteps {
                Text("“\(first.name)” is a Turbo add-on model. Steps were set to \(turboSteps) (quality drops at any other value than \(turboSteps)).")
                    .font(.caption)
                    .foregroundStyle(viewModel.steps == turboSteps ? palette.textSecondary : palette.errorColor)
            }
            if let renoiseEntry = enabled.first(where: { library.sampling(for: $0).renoise }) {
                Text("Following “\(renoiseEntry.name)”, steps use the re-noise (LCM-style) rule (denoising reuse runs at 1).")
                    .font(.caption)
                    .foregroundStyle(palette.textSecondary)
            }
            if viewModel.samplingSettings.audioShift > 0 {
                // As a String: a Float interpolated into a localized string
                // formats as %f.
                let shift = "\(viewModel.samplingSettings.audioShift)"
                Text("Following the add-on model, the audio shift is \(shift) (default 3).")
                    .font(.caption)
                    .foregroundStyle(palette.textSecondary)
            }
            if turbo.count > 1 {
                Text("Stacking several Turbo add-on models makes the effect too strong. Using just one is recommended.")
                    .font(.caption)
                    .foregroundStyle(palette.errorColor)
            }
            if !enabled.isEmpty {
                Text("Whether the file fits the model being loaded (first/last image, or reference images and videos) can't be checked in advance.")
                    .font(.caption)
                    .foregroundStyle(palette.textSecondary)
            }
        }
    }

    private func loraStackRow(_ entry: LoRAEntry) -> some View {
        HStack(spacing: H3Spacing.sm) {
            Toggle(isOn: Binding(
                get: { entry.enabled },
                set: { library.setLoRAEnabled(id: entry.id, $0) }
)) {
                Text(entry.name).lineLimit(1).truncationMode(.middle)
            }
            .toggleStyle(.checkbox)
            .disabled(!entry.enabled && library.enabledLoRAs.count >= maxStackedLoRAs)
            Spacer()
            if entry.enabled {
                Text("Strength").font(.caption).foregroundStyle(palette.textSecondary)
                TextField("1", text: Binding(
                    get: { entry.scaleText },
                    set: { library.setLoRAScale(id: entry.id, scaleText: $0) }
))
                .textFieldStyle(.roundedBorder)
                .frame(width: 56)
            }
        }
    }

}

/// Advanced Settings' tabs.
enum AdvancedSettingsTab: String, CaseIterable, Identifiable {
    case basic, speed, lora

    /// Where the tab last open is kept (UserDefaults).
    static let defaultsKey = "H3MacPi.advancedSettingsTab"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .basic: return String(localized: "Basics")
        case .speed: return String(localized: "Performance")
        case .lora: return String(localized: "Add-on Models")
        }
    }
}
