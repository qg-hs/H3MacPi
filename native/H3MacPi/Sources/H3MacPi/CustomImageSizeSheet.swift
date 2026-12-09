import SwiftUI

/// Size > Custom…: an image's width and height, typed in. The sides are
/// rounded to the image model's step (32) and kept within its range
/// (256-4096); what will be used, its megapixels and its time against
/// Standard are shown as the numbers change.
struct CustomImageSizeSheet: View {
    @ObservedObject var viewModel: GenerationViewModel
    let close: () -> Void
    @State private var width: Int
    @State private var height: Int

    init(viewModel: GenerationViewModel, close: @escaping () -> Void) {
        self.viewModel = viewModel
        self.close = close
        let current = viewModel.imageSizeProfile.dimensions
        _width = State(initialValue: Int(current.width))
        _height = State(initialValue: Int(current.height))
    }

    private var size: (width: Int32, height: Int32) {
 (ImageSizeProfile.roundedSide(width), ImageSizeProfile.roundedSide(height))
    }

    private var megapixels: Double { Double(size.width) * Double(size.height) / (1024 * 1024) }

    var body: some View {
        let used = size
        VStack(alignment: .leading, spacing: H3Spacing.md) {
            Text("Image Size").font(.headline)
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
            VStack(alignment: .leading, spacing: 4) {
                Text("Size to make: \(String(used.width))×\(String(used.height)) (\(String(format: "%.1f", megapixels)) megapixels)")
                if Int(used.width) != width || Int(used.height) != height {
                    Text("Width and height are multiples of 32 from 256 to 4096 pixels; the nearest such size is used.")
                        .foregroundStyle(.secondary)
                }
                Text("Time: about \(String(format: "%.1f", ImageSizeProfile.relativeTime(width: used.width, height: used.height))) times Standard (1024×1024), without reference images")
                    .foregroundStyle(.secondary)
                if megapixels > 8.5 {
                    Text("Beyond about 8 megapixels, time and memory grow fast, and this Mac's memory may not be enough.")
                        .foregroundStyle(.orange)
                } else if viewModel.imageModelIsPH3 {
                    Text("P-H3-Image does best at about 8 megapixels (Extra Large).")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.caption)
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: close)
                    .keyboardShortcut(.cancelAction)
                Button("Use This Size") {
                    viewModel.imageSizeProfile = .custom(width: used.width, height: used.height)
                    close()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(H3Spacing.lg)
        .frame(width: 460)
    }
}
