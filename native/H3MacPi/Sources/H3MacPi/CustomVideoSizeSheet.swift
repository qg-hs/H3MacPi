import SwiftUI

/// Size > Custom…: a video's finished width and height, typed in, and
/// whether to generate it at half and upscale 2x. The sides are rounded to
/// their step (32, or 64 with the upscale) within their range; the size
/// generated, its pixels against the limit and the time on this Mac are
/// shown as the numbers change, and nothing changes until it is applied.
struct CustomVideoSizeSheet: View {
    @ObservedObject var viewModel: GenerationViewModel
    let close: () -> Void
    @State private var width: Int
    @State private var height: Int
    @State private var upscaled: Bool

    init(viewModel: GenerationViewModel, close: @escaping () -> Void) {
        self.viewModel = viewModel
        self.close = close
        let current = viewModel.sizeProfile
        let output = current.dimensions
        _width = State(initialValue: Int(output.width))
        _height = State(initialValue: Int(output.height))
        _upscaled = State(initialValue: current.upscaled)
    }

    private func rounded(_ side: Int) -> Int32 {
        let range = SizeProfile.customSideRange(upscaled: upscaled)
        let step = Int(SizeProfile.customSideStep(upscaled: upscaled))
        let value = Int32(clamping: ((max(side, 0) + step / 2) / step) * step)
        return min(max(value, range.lowerBound), range.upperBound)
    }

    private var profile: SizeProfile {
        .custom(width: rounded(width), height: rounded(height), upscaled: upscaled)
    }

    var body: some View {
        let used = profile
        let output = used.dimensions
        VStack(alignment: .leading, spacing: H3Spacing.md) {
            Text("Video Size").font(.headline)
            HStack(alignment: .firstTextBaseline, spacing: H3Spacing.sm) {
                TextField("Width", value: $width, format: .number.grouping(.never))
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 80)
                Text(verbatim: "×")
                TextField("Height", value: $height, format: .number.grouping(.never))
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 80)
                Text("pixels")
                Button {
                    swap(&width, &height)
                } label: {
                    Label("Swap", systemImage: "arrow.left.arrow.right")
                }
                .help("Swaps the width and height")
            }
            Toggle("Generate at half size and upscale 2x", isOn: $upscaled)
            VStack(alignment: .leading, spacing: 4) {
                Text("Finished \(used.resolutionLabel) · generated at \(used.canvasLabel) (\(used.ditPixels.formatted()) pixels / limit \(SizeProfile.customMaxPixels.formatted()))")
                    .foregroundStyle(used.isWithinCustomLimit ? Color.primary : Color.red)
                if Int(output.width) != width || Int(output.height) != height {
                    Text(upscaled
                         ? "With the 2x upscale, the width and height are rounded to multiples of 64 within 512–2688 pixels."
                         : "Width and height are multiples of 32 within 256–1344 pixels. The nearest such size is used.")
                        .foregroundStyle(.secondary)
                }
                if !used.isWithinCustomLimit {
                    Text(upscaled
                         ? "The size generated is above the limit. Make the width or height smaller."
                         : "The size generated is above the limit. Make it smaller, or turn on “Generate at half size and upscale 2x”.")
                        .foregroundStyle(.red)
                } else if let estimate = viewModel.draftEstimatedSeconds(for: used) {
                    let minutes = max(Int((estimate / 60).rounded(.up)), 1)
                    Text("Estimate on this Mac: about \(minutes) min (at the current length and settings, from past generations)")
                        .foregroundStyle(.secondary)
                }
                Text("The upscale runs after generation, so it adds almost no time. Choosing Small, Medium or Large in the menu returns to the presets.")
                    .foregroundStyle(.secondary)
            }
            .font(.caption)
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: close)
                    .keyboardShortcut(.cancelAction)
                Button("Use This Size") {
                    viewModel.sizeProfile = used
                    close()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!used.isWithinCustomLimit)
            }
        }
        .padding(H3Spacing.lg)
        .frame(width: 460)
    }
}
