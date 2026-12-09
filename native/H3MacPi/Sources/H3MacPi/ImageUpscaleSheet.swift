import SwiftUI

/// Upscale…: how to enlarge a project image (ImageUpscale.swift) - the
/// method, the factor with the size it makes, and for a redraw how far it
/// may depart from the picture.
struct ImageUpscaleSheet: View {
    @ObservedObject var viewModel: GenerationViewModel
    let image: ProjectImage
    let close: () -> Void
    @State private var method: ImageUpscaleMethod = .redraw
    @State private var factor: UpscaleFactor = .two
    @State private var strength: RedrawStrength = .standard

    private var size: (width: Int, height: Int) {
        image.record.map { ($0.width, $0.height) } ?? (0, 0)
    }

    private var choices: [(factor: UpscaleFactor, width: Int, height: Int)] {
        ImageUpscale.choices(method, width: size.width, height: size.height)
    }

    private var chosen: (factor: UpscaleFactor, width: Int, height: Int)? {
        choices.first { $0.factor == factor }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: H3Spacing.md) {
            Text("Enlarge Image").font(.headline)
            Text("Enlarges \(image.url.lastPathComponent) (\("\(size.width)×\(size.height)")) into a new image in the project. The original stays as it is.")
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)

            Picker("Method", selection: $method) {
                ForEach(ImageUpscaleMethod.available) { method in
                    Text(method == .redraw ? String(localized: "Redraw with the image model (recommended)") : method.label)
                        .tag(method)
                }
            }
            Text(method.detail)
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !ImageUpscaleMethod.frameUpscalers.allSatisfy({ $0.method.isAvailable }) {
                Text("SwiftVR and SeedVR2 can be chosen once their models are installed under Upscaling models in the Model Manager.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            if choices.isEmpty {
                Text("This method can't make this image any larger.")
                    .font(.callout).foregroundStyle(.orange)
            } else {
                Picker("Size", selection: $factor) {
                    ForEach(choices, id: \.factor) { choice in
                        Text("\(choice.factor.label) (\("\(choice.width)×\(choice.height)"))").tag(choice.factor)
                    }
                }
                if method == .redraw, let chosen, chosen.width * chosen.height < Int(Double(size.width * size.height) * chosen.factor.rawValue * chosen.factor.rawValue * 0.95) {
                    Text("A redraw goes up to about 8 megapixels, so this is the size it makes.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            if method == .redraw {
                Picker("Redraw strength", selection: $strength) {
                    ForEach(RedrawStrength.allCases) { strength in
                        Text(strength.label).tag(strength)
                    }
                }
                .pickerStyle(.segmented)
                Text(strength.detail).font(.caption).foregroundStyle(.secondary)
                let prompt = viewModel.redrawPrompt(for: image)
                Text(prompt.isEmpty
                     ? String(localized: "Prompt: none (describe the image in the panel's image prompt)")
                     : String(localized: "Prompt: \(prompt)"))
                    .font(.caption)
                    .foregroundStyle(prompt.isEmpty ? .orange : .secondary)
                    .lineLimit(3)
                if let model = viewModel.library.activeImageModel {
                    Text("Image model: \(model.name)").font(.caption).foregroundStyle(.secondary)
                }
            }

            if let reason = viewModel.imageUpscaleBlockedReason(method) {
                Text(reason).font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: close)
                    .keyboardShortcut(.cancelAction)
                Button("Enlarge") {
                    if viewModel.upscaleImage(image, method: method, factor: factor, strength: strength) { close() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(chosen == nil || viewModel.imageUpscaleBlockedReason(method) != nil
                          || (method == .redraw && viewModel.redrawPrompt(for: image).isEmpty))
            }
        }
        .padding(H3Spacing.xl)
        .frame(width: 480)
        .onChange(of: method) { _, _ in pickFactor() }
        .onAppear(perform: pickFactor)
    }

    /// 2× when the method offers it, else the largest it offers.
    private func pickFactor() {
        if choices.contains(where: { $0.factor == factor }) { return }
        factor = choices.first(where: { $0.factor == .two })?.factor ?? choices.last?.factor ?? .two
    }
}
