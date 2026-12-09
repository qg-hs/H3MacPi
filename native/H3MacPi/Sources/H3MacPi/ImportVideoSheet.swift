import AVFoundation
import SwiftUI

/// Continue a Video File: what the chosen video is, and the size to bring
/// it in (and make its continuation) at - the video's own by default.
struct ImportVideoSheet: View {
    @ObservedObject var viewModel: GenerationViewModel
    let pending: GenerationViewModel.PendingVideoImport
    @State private var choice: SizeProfile
    @State private var carryFrames = continuationFrames
    /// The video's last frame: where the continuation starts.
    @State private var lastFrame: CGImage?
    @State private var lastFrameFailed = false
    /// Where the kept part sits, 0-1 across what is cut off (0.5 centred).
    @State private var cropPosition = CGPoint(x: 0.5, y: 0.5)
    @State private var dragStart: CGPoint?
    @Environment(\.colorScheme) private var colorScheme
    private var palette: H3Palette { H3Palette(colorScheme) }

    init(viewModel: GenerationViewModel, pending: GenerationViewModel.PendingVideoImport) {
        self.viewModel = viewModel
        self.pending = pending
        _choice = State(initialValue: pending.suggested)
    }

    /// The video's size first, then the form's (if different), then the
    /// presets.
    private var choices: [SizeProfile] {
        var list = [pending.suggested]
        if viewModel.sizeProfile != pending.suggested { list.append(viewModel.sizeProfile) }
        for shape in AspectShape.allCases {
            for tier in SizeTier.allCases {
                let preset = SizeProfile.preset(shape, tier)
                if !list.contains(preset) { list.append(preset) }
            }
        }
        return list
    }

    private func carryTitle(_ frames: Int) -> String {
        let seconds = String(format: "%.1f", Double(frames) / 24)
        return frames == continuationFrames
            ? String(localized: "About \(seconds) s (\(frames) frames, standard)")
            : String(localized: "About \(seconds) s (\(frames) frames)")
    }

    private func title(_ profile: SizeProfile) -> String {
        if profile == pending.suggested { return String(localized: "Match the video: \(profile.label)") }
        if profile == viewModel.sizeProfile { return String(localized: "Current setting: \(profile.label)") }
        return profile.label
    }

    /// The video and the chosen size have different shapes (cropped).
    private var crops: Bool {
        let video = Double(pending.width) / Double(max(pending.height, 1))
        let size = Double(choice.dimensions.width) / Double(max(choice.dimensions.height, 1))
        return abs(video - size) / video > 0.02
    }

    /// The part of the frame the chosen size keeps (scaled to fill it, at
    /// cropPosition - as convertForContinuing does), in 0-1 coordinates.
    private var keptRect: CGRect {
        let video = Double(pending.width) / Double(max(pending.height, 1))
        let size = Double(choice.dimensions.width) / Double(max(choice.dimensions.height, 1))
        if size < video {
            let width = size / video
            return CGRect(x: (1 - width) * cropPosition.x, y: 0, width: width, height: 1)
        }
        let height = video / size
        return CGRect(x: 0, y: (1 - height) * cropPosition.y, width: 1, height: height)
    }

    /// Moves the kept part with the pointer, across what is cut off.
    private func drag(_ translation: CGSize, shown: CGSize) {
        let start = dragStart ?? cropPosition
        dragStart = start
        let kept = keptRect
        let slack = CGSize(width: (1 - kept.width) * shown.width, height: (1 - kept.height) * shown.height)
        cropPosition = CGPoint(
            x: slack.width > 0.5 ? min(max(start.x + translation.width / slack.width, 0), 1) : 0.5,
            y: slack.height > 0.5 ? min(max(start.y + translation.height / slack.height, 0), 1) : 0.5)
    }

    /// The last frame with what the chosen size keeps outlined and the rest
    /// darkened.
    @ViewBuilder private var preview: some View {
        let frame = CGSize(width: max(pending.width, 1), height: max(pending.height, 1))
        let scale = min(488 / frame.width, 240 / frame.height)
        let shown = CGSize(width: frame.width * scale, height: frame.height * scale)
        let kept = keptRect
        let keptShown = CGRect(x: kept.minX * shown.width, y: kept.minY * shown.height,
                               width: kept.width * shown.width, height: kept.height * shown.height)
        VStack(alignment: .leading, spacing: H3Spacing.xs) {
            ZStack(alignment: .topLeading) {
                if let lastFrame {
                    Image(decorative: lastFrame, scale: 1)
                        .resizable()
                        .frame(width: shown.width, height: shown.height)
                } else {
                    Rectangle().fill(palette.textSecondary.opacity(0.15))
                        .frame(width: shown.width, height: shown.height)
                        .overlay {
                            if lastFrameFailed {
                                Text("Can’t show a preview").font(.caption)
                                    .foregroundStyle(palette.textSecondary)
                            } else {
                                ProgressView().controlSize(.small)
                            }
                        }
                }
                Path { path in
                    path.addRect(CGRect(origin: .zero, size: shown))
                    path.addRect(keptShown)
                }
                .fill(Color.black.opacity(0.6), style: FillStyle(eoFill: true))
                Rectangle()
                    .stroke(Color.white, lineWidth: 2)
                    .frame(width: keptShown.width, height: keptShown.height)
                    .offset(x: keptShown.minX, y: keptShown.minY)
            }
            .frame(width: shown.width, height: shown.height)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .animation(.easeInOut(duration: 0.15), value: choice)
            .contentShape(Rectangle())
            .pointerStyle(crops ? (dragStart == nil ? .grabIdle : .grabActive) : nil)
            .gesture(DragGesture(minimumDistance: 1)
                .onChanged { drag($0.translation, shown: shown) }
                .onEnded { _ in dragStart = nil })
            .onTapGesture(count: 2) { cropPosition = CGPoint(x: 0.5, y: 0.5) }
 (crops ? Text("What is imported (the video’s last frame). Drag the frame to move it; double-click to centre it.")
                   : Text("What is imported (the video’s last frame)"))
                .font(.caption)
                .foregroundStyle(palette.textSecondary)
        }
        .frame(maxWidth: .infinity)
    }

    /// The last frame of the video track (the sound may run longer, so
    /// not the file's own end).
    private static func lastFrame(of url: URL) async -> CGImage? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let range = try? await track.load(.timeRange) else { return nil }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 976, height: 976)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = .zero
        let end = range.end.seconds - 0.05
        if let image = try? await generator.image(at: CMTime(seconds: max(end, 0), preferredTimescale: 600)).image {
            return image
        }
        // Whatever frame is nearest a little before the end.
        generator.requestedTimeToleranceBefore = .positiveInfinity
        generator.requestedTimeToleranceAfter = .positiveInfinity
        return try? await generator.image(at: CMTime(seconds: max(end - 0.5, 0), preferredTimescale: 600)).image
    }

    var body: some View {
        VStack(alignment: .leading, spacing: H3Spacing.md) {
            Text("Bring In a Video").font(.headline)
            Text("\(pending.url.lastPathComponent): \(pending.width)×\(pending.height), \(String(format: "%.0f", pending.fps)) fps, \(String(format: "%.1f", pending.seconds)) s")
                .font(.callout)
            preview
            Picker("Size to generate", selection: $choice) {
                ForEach(choices, id: \.self) { profile in
                    Text(title(profile)).tag(profile)
                }
            }
            .fixedSize()
            Picker("Carry over", selection: $carryFrames) {
                ForEach(GenerationViewModel.importCarryFrames, id: \.self) { frames in
                    Text(carryTitle(frames)).tag(frames)
                }
            }
            .fixedSize()
            VStack(alignment: .leading, spacing: 4) {
                Text("The video is converted to this size and 24 fps, and its continuation is made at the same size. The panel's size setting becomes this size too.")
                if choice.upscaled {
                    Text("The video is large, so it is generated at half size and upscaled 2x.")
                }
                if crops {
                    Text("The video's aspect ratio differs, so the framed part is cropped out.")
                }
                Text("Carrying over more makes importing and generating take longer, and the continuation adds less that is new.")
            }
            .font(.caption)
            .foregroundStyle(palette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { viewModel.pendingVideoImport = nil }
                    .keyboardShortcut(.cancelAction)
                Button("Import") {
                    let size = choice
                    let url = pending.url
                    let carry = carryFrames
                    let position = cropPosition
                    viewModel.pendingVideoImport = nil
                    Task { await viewModel.importVideoToContinue(url, size: size, carryFrames: carry,
                                                                 cropPosition: position) }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(H3Spacing.lg)
        .frame(width: 520)
        .task {
            lastFrame = await Self.lastFrame(of: pending.url)
            lastFrameFailed = lastFrame == nil
        }
    }
}
