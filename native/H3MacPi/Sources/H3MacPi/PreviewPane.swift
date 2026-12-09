import AppKit
import H3Engine
import SwiftUI
import UniformTypeIdentifiers

struct PreviewPane: View {
    @ObservedObject var viewModel: GenerationViewModel
    /// So turning Progress preview on or off in General Settings shows here at once.
    @ObservedObject private var preferences = AppPreferences.shared
    // Room the floating composer takes at the bottom: the empty and
    // in-progress states centre their text above it. The finished video uses
    // the whole stage and the composer overlays it (its transport bar sits
    // on top for that reason).
    var bottomInset: CGFloat = 0
    @Environment(\.colorScheme) private var colorScheme
    private var palette: H3Palette { H3Palette(colorScheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: H3Spacing.md) {
            header
            centerContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, H3Spacing.xl)
        .padding(.bottom, H3Spacing.xl)
        .padding(.top, H3Spacing.sm)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.canvas)
    }

    private var header: some View {
        // The result actions sit up here: the bottom of the stage is where
        // the floating composer lives.
        HStack(alignment: .top) {
            // Tutorial bubbles about the stage hang from its title, below
            // it, rather than over the picture.
            Text("Preview").font(.system(size: 14, weight: .semibold)).foregroundStyle(palette.textPrimary)
                .tutorialAnchor(.preview, viewModel.tutorial)
            Text(statusLabel).font(.caption).foregroundStyle(palette.textSecondary)
            Spacer()
            if let image = shownImage {
                ImageActionsView(viewModel: viewModel, image: image)
                    .fixedSize()
                    .tutorialAnchor(.imageActions, viewModel.tutorial)
            } else if viewModel.resultURL != nil, !viewModel.isGeneratingImage,
                      let result = viewModel.lastResult {
                ResultActionsView(viewModel: viewModel, result: result)
                    .fixedSize()
            }
        }
    }

    /// The project image the stage shows, unless a generation is running.
    private var shownImage: ProjectImage? {
        viewModel.isGenerating ? nil : viewModel.displayedImage
    }

    private var statusLabel: String {
        if viewModel.isCancelling { return String(localized: "Canceling") }
        if viewModel.isGenerating {
            if let batch = viewModel.batchProgress {
                if viewModel.isGeneratingImage {
                    return String(localized: "Generating images (\(batch.index) of \(batch.total))")
                }
                return batch.chained
                    ? String(localized: "Joined generation (clip \(batch.index) of \(batch.total))")
                    : String(localized: "Generating the video (\(batch.index) of \(batch.total))")
            }
            return viewModel.isGeneratingImage ? String(localized: "Generating an image")
                                               : String(localized: "Generating the video")
        }
        if let image = shownImage {
            var parts = [image.url.lastPathComponent]
            if let record = image.record {
                parts.append("\(record.width)×\(record.height)")
                if let source = record.importedFrom { parts.append(String(localized: "Imported image: \(source)")) }
            }
            return parts.joined(separator: summarySeparator)
        }
        if let url = viewModel.resultURL {
            var label = String(localized: "Done")
            if let seconds = viewModel.lastResult?.generationSeconds {
                label = String(localized: "Done · generation time \(formatElapsed(seconds))")
            }
            if !viewModel.isTemporaryResult(url) {
                label += summarySeparator + url.lastPathComponent
            }
            return label
        }
        if let message = viewModel.errorMessage { return message }
        return ""
    }

    @ViewBuilder
    private var centerContent: some View {
        // An image being made shows its progress even when a video was left
        // in the preview (a video stays there until something replaces it).
        if viewModel.isGeneratingImage {
            generatingView
        } else if let image = shownImage {
            ImagePreviewView(url: image.url,
                             zoomsHere: { [weak viewModel] in !(viewModel?.isPointerOverComposer ?? false) })
                .id(image.url)
        } else if let url = viewModel.resultURL {
            ResultPlayerView(url: url, aspectRatio: viewModel.resultAspectRatio,
                             nativeSize: viewModel.lastResult.map {
                                 CGSize(width: CGFloat($0.sizeProfile.dimensions.width),
                                        height: CGFloat($0.sizeProfile.dimensions.height))
                             } ?? .zero,
                             zoomsHere: { [weak viewModel] in !(viewModel?.isPointerOverComposer ?? false) })
                // The player is created once per view; a new identity per
                // video makes showing another saved video (or a new result)
                // load it instead of keeping the previous one.
                .id(url)
        } else if viewModel.isGenerating {
            generatingView
        } else {
            emptyStateView
        }
    }

    private var emptyStateView: some View {
        VStack(spacing: H3Spacing.md) {
            Image(systemName: viewModel.generationKind.systemImage)
                .font(.system(size: 32))
                .foregroundStyle(palette.textSecondary)
            if viewModel.generationKind == .image {
                Text("Your image will appear here").font(.body).foregroundStyle(palette.textSecondary)
                Text("Use Import in the panel below to bring your own images into the project.")
                    .font(.caption)
                    .foregroundStyle(palette.textSecondary)
            } else {
                Text("Your video will appear here").font(.body).foregroundStyle(palette.textSecondary)
                Text("Describe your video in the panel below and generate it.")
                    .font(.caption)
                    .foregroundStyle(palette.textSecondary)
            }
            if let error = viewModel.errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(palette.errorColor)
                    .multilineTextAlignment(.center)
                    .padding(.top, H3Spacing.sm)
            }
        }
        .padding(.bottom, bottomInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.stage)
        .clipShape(RoundedRectangle(cornerRadius: H3Radius.stage))
    }

    private var generatingView: some View {
        GeometryReader { geometry in
            generatingStack(height: geometry.size.height)
                .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .background(palette.stage)
        .clipShape(RoundedRectangle(cornerRadius: H3Radius.stage))
    }

    /// The preview picture gets what the progress text below it leaves of
    /// the stage (above the composer), so that text always stays in view.
    private func denoisePreviewHeight(stage height: CGFloat) -> CGFloat {
        let text: CGFloat = viewModel.batchProgress == nil ? 190 : 290
        return min(360, max(60, height - bottomInset - text))
    }

    private func generatingStack(height: CGFloat) -> some View {
        VStack(spacing: H3Spacing.md) {
            if let image = viewModel.denoisePreviewImage {
                denoisePreview(image, maxHeight: denoisePreviewHeight(stage: height))
            } else if viewModel.isGeneratingImage ? preferences.showImageDenoisePreview : viewModel.denoisePreviewActive {
                Text("A preview appears once the noise removal is a little way along")
                    .font(.caption)
                    .foregroundStyle(palette.textSecondary)
            }
            if let batch = viewModel.batchProgress, let timing = viewModel.batchTiming {
                batchTimingView(batch, timing)
            }
            ProgressView(value: viewModel.progressBarFraction)
                .frame(maxWidth: 260)

            VStack(spacing: 2) {
                Text(viewModel.stageTitle).font(.callout)
                Text(viewModel.stageDetail)
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(palette.textSecondary)
            }

            VStack(spacing: 2) {
                Text(viewModel.batchProgress == nil
                     ? String(localized: "Elapsed \(formatElapsed(viewModel.elapsedSeconds))")
                     : String(localized: "Elapsed for this one \(formatElapsed(viewModel.elapsedSeconds))"))
                    .font(.caption)
                    .monospacedDigit()
                if let remaining = viewModel.estimatedRemainingSeconds,
                   let finishDate = viewModel.estimatedFinishDate {
                    Text(viewModel.batchProgress == nil
                         ? String(localized: "About \(formatElapsed(remaining)) left (done around \(formatClockTime(finishDate)))")
                         : String(localized: "About \(formatElapsed(remaining)) left for this one (done around \(formatClockTime(finishDate)))"))
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(palette.textSecondary)
                } else {
                    Text("Estimating the time left…")
                        .font(.caption)
                        .foregroundStyle(palette.textSecondary)
                }
            }
        }
        .padding(.bottom, bottomInset)
    }

    /// Progress preview: the picture the video is turning into, from the model's
    /// estimate of the finished latent (Advanced Settings).
    private func denoisePreview(_ image: CGImage, maxHeight: CGFloat) -> some View {
        VStack(spacing: 4) {
            Image(decorative: image, scale: 1)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(maxWidth: 640, maxHeight: maxHeight)
                .clipShape(RoundedRectangle(cornerRadius: H3Radius.control))
            Text(viewModel.isGeneratingImage
                 ? String(localized: "Progress preview (step \(viewModel.denoisePreviewStep)/\(viewModel.denoisePreviewSteps)). Details will differ in the finished image.")
                 : String(localized: "Preview at step \(viewModel.denoisePreviewStep) of \(viewModel.denoisePreviewSteps). The finished video will differ in the details."))
                .font(.caption)
                .foregroundStyle(palette.textSecondary)
        }
        .padding(.horizontal, H3Spacing.lg)
    }

    /// Several videos or a joined generation: which one this is and when the whole
    /// run should end, above the current video's own progress.
    private func batchTimingView(_ batch: BatchProgress, _ timing: BatchTiming) -> some View {
        VStack(spacing: 4) {
            Text(batch.chained
                 ? String(localized: "Joined generation: making clip \(batch.index) of \(batch.total)")
                 : String(localized: "Making video \(batch.index) of \(batch.total)"))
                .font(.callout.weight(.semibold))
            ProgressView(value: timing.fraction)
                .frame(maxWidth: 260)
            Text("Elapsed in all \(formatElapsed(timing.elapsed))")
                .font(.caption)
                .monospacedDigit()
            if let remaining = timing.remaining, let finishDate = timing.finishDate {
                Text("About \(formatElapsed(remaining)) left in all (all done around \(formatClockTime(finishDate)))")
                    .font(.caption)
                    .monospacedDigit()
            } else {
                Text("Estimating the total time left…")
                    .font(.caption)
                    .foregroundStyle(palette.textSecondary)
            }
            Divider().frame(maxWidth: 260).padding(.top, H3Spacing.sm)
        }
    }
}

/// A project image on the stage: fitted to it, at most 1:1, zoomed and moved
/// like the video (ZoomPanStage); the percentage in its corner resets it.
private struct ImagePreviewView: View {
    let url: URL
    var zoomsHere: () -> Bool = { true }
    @State private var image: NSImage?
    @State private var pixelSize: CGSize = .zero
    @State private var zoom: CGFloat = 1
    @State private var pan: CGSize = .zero
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack(alignment: .topTrailing) {
            H3Palette(colorScheme).stage
            if let image {
                ZoomPanStage(nativeSize: pixelSize, zoom: $zoom, pan: $pan, zoomsHere: zoomsHere) {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(zoom > 2 ? .medium : .high)
                }
                Button("\(Int((zoom * 100).rounded()))%") {
                    withAnimation(.easeInOut(duration: 0.15)) { zoom = 1; pan = .zero }
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .monospacedDigit()
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.regularMaterial, in: Capsule())
                .padding(10)
                .help("Pinch or use the mouse wheel to zoom, drag to move; double-click or press here for the original size")
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: H3Radius.stage))
        .task(id: url) {
            let url = url
            let loaded = await Task.detached(priority: .userInitiated) {
                ImageMetadata.loadImage(at: url).map {
 (NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)),
                     CGSize(width: $0.width, height: $0.height))
                }
            }.value
            image = loaded?.0
            pixelSize = loaded?.1 ?? .zero
        }
    }
}

/// What can be done with the image on the stage: hand it to the video form.
private struct ImageActionsView: View {
    @ObservedObject var viewModel: GenerationViewModel
    let image: ProjectImage

    var body: some View {
        HStack(spacing: H3Spacing.sm) {
            Button("Make a Video from This Image") { viewModel.makeVideo(from: image) }
                .help("Sets this image as the first frame, ready to make a video (does not start generating)")
            Button("Edit This Image") { viewModel.editImage(image) }
                .disabled(viewModel.isGenerating || !viewModel.imageModelCanEdit)
                .help("Sets up an edit of this image: a new image made from it as the prompt says (nothing is generated yet)")
            Button("Enlarge…") { viewModel.pendingImageUpscale = image }
                .disabled(viewModel.isGenerating || viewModel.isUpscalingVideo)
                .help("Makes a larger copy of this image (redrawing with the image model, AI super-resolution and more)")
                .tutorialAnchor(.upscaleButton, viewModel.tutorial)
            Menu("More") {
                ImageHandoffButtons(viewModel: viewModel, image: image)
                Divider()
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([image.url]) }
            }
            .fixedSize()
        }
    }
}

/// Use as Last Frame / Add as Reference Image (for a video) / Add as a Reference of the Image Edit (for an
/// image edit), shared by the preview and the list.
struct ImageHandoffButtons: View {
    @ObservedObject var viewModel: GenerationViewModel
    let image: ProjectImage
    var onDone: () -> Void = {}

    var body: some View {
        Button("Use as Last Frame") {
            viewModel.useImageAsLastFrame(image)
            onDone()
        }
        Button("Add as Reference Image") {
            if !viewModel.addImageAsReference(image) {
                viewModel.projectMessage = String(localized: "Reference images need Ref2VA added to this model: use \"Add Ref2VA…\" in Model Management. The image has been added to the references")
            }
            onDone()
        }
        Divider()
        Button("Add as a Reference of the Image Edit") {
            viewModel.addImageAsEditReference(image)
            onDone()
        }
        .disabled(viewModel.isGenerating || viewModel.imageEditReferences.count >= viewModel.imageReferenceLimit)
    }
}

private struct ResultActionsView: View {
    @ObservedObject var viewModel: GenerationViewModel
    let result: ResolvedResult
    @State private var showingSettings = false
    @State private var exportConfirmation: String?
    @State private var lastExportedURL: URL?
    @State private var isExporting = false

    var body: some View {
        VStack(alignment: .leading, spacing: H3Spacing.xs) {
            HStack(spacing: H3Spacing.sm) {
                Button("Export Video…") { exportVideo() }
                    .keyboardShortcut("s", modifiers: .command)
                    .disabled(isExporting)
                    .tutorialAnchor(.exportVideo, viewModel.tutorial)

                Button("Settings Used…") { showingSettings = true }
                    .popover(isPresented: $showingSettings) {
                        SettingsDetailView(viewModel: viewModel, result: result) {
                            showingSettings = false
                        }
                    }

                if let url = viewModel.resultURL {
                    Button("Use as Reference") { viewModel.useVideoAsReference(url) }
                        .help("Adds this video to the panel as a reference video")
                        .tutorialAnchor(.useAsReference, viewModel.tutorial)
                    if !viewModel.isTemporaryResult(url) {
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    }
                }
            }
            if let exportConfirmation {
                HStack(spacing: H3Spacing.sm) {
                    Text(exportConfirmation).font(.caption).foregroundStyle(.secondary)
                    if let lastExportedURL {
                        Button("Show Exported File in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([lastExportedURL])
                        }
                        .font(.caption)
                    }
                }
            }
        }
    }

    private static let exportDirectoryKey = "H3MacPi.lastExportDirectory"

    /// The folder the last export went to, or ~/Downloads the first time
    /// (and whenever that folder no longer exists).
    private static var initialExportDirectory: URL? {
        var isDirectory: ObjCBool = false
        if let path = UserDefaults.standard.string(forKey: exportDirectoryKey),
           FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory),
           isDirectory.boolValue {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
    }

    /// Saves the video somewhere of the user's choosing, saying it is
    /// AI-generated: always in its metadata, and in the picture's lower
    /// right unless the save panel's switch is off (AIDisclosure).
    private func exportVideo() {
        guard let sourceURL = viewModel.resultURLForExport else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = sourceURL.lastPathComponent
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.directoryURL = Self.initialExportDirectory
        let options = ExportOptionsAccessory()
        panel.accessoryView = options.view
        let guardDelegate = ExportPanelDelegate(source: sourceURL)
        panel.delegate = guardDelegate
        let response = panel.runModal()
        panel.delegate = nil
        guard response == .OK, let destination = panel.url else { return }
        AIDisclosure.addsLabel = options.addsLabel
        AIDisclosure.exportsH264 = options.makesH264
        VideoQuality.export = options.quality
        GenerationMetadata.exportsSettings = options.includesSettings
        let made = viewModel.recordForExport(sourceURL)
        isExporting = true
        exportConfirmation = String(localized: "Exporting…")
        Task {
            do {
                try await AIDisclosure.export(sourceURL, to: destination, withLabel: options.addsLabel,
                                              h264: options.makesH264, quality: options.quality)
                if let made {
                    GenerationMetadata.tag(destination, record: made.record, clips: made.clips,
                                           includeSettings: options.includesSettings)
                }
                // Remembered only once something was actually saved there.
                UserDefaults.standard.set(destination.deletingLastPathComponent().path,
                                          forKey: Self.exportDirectoryKey)
                lastExportedURL = destination
                exportConfirmation = options.addsLabel
                    ? String(localized: "Saved: \(destination.lastPathComponent)")
                    : String(localized: "Saved: \(destination.lastPathComponent) (when you publish it, say it is AI-generated with the platform's AI label or in the description)")
            } catch {
                exportConfirmation = String(localized: "Couldn't save to the chosen location (details: \(error.localizedDescription))")
            }
            isExporting = false
        }
    }
}

/// Keeps the save panel open, with a dialog, when the file chosen is the
/// video being exported itself: it is read while the export is written.
/// AIDisclosure.export refuses it too, for any other way in.
private final class ExportPanelDelegate: NSObject, NSOpenSavePanelDelegate {
    private let source: URL

    init(source: URL) {
        self.source = source
    }

    func panel(_ sender: Any, validate url: URL) throws {
        guard VideoUpscale.isSameFile(source, url) else { return }
        throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError, userInfo: [
            NSLocalizedDescriptionKey: String(localized: "Cannot export to the same file"),
            NSLocalizedRecoverySuggestionErrorKey:
                String(localized: "That is the video being exported. Choose another name or another place."),
        ])
    }
}

/// The save panel's switches: the AI label (AIDisclosure), the settings in
/// the file (GenerationMetadata), H.264 for players without HEVC, and the
/// quality a re-encoded export is written at. AppKit controls, not SwiftUI: the panel
/// shows its accessory view from another process (NSAccessoryViewWindow),
/// and SwiftUI checkboxes there don't take clicks - they stayed on.
private final class ExportOptionsAccessory: NSObject {
    let view: NSStackView
    private let labelBox: NSButton
    private let settingsBox: NSButton
    private let h264Box: NSButton
    private let qualityMenu: NSPopUpButton
    private let labelNote: NSTextField

    var addsLabel: Bool { labelBox.state == .on }
    var includesSettings: Bool { settingsBox.state == .on }
    var makesH264: Bool { h264Box.state == .on }
    var quality: VideoQuality { VideoQuality.allCases[max(qualityMenu.indexOfSelectedItem, 0)] }

    private static func labelNoteText(_ addsLabel: Bool) -> String {
        addsLabel
            ? String(localized: "MiniMax H3's license requires a clear disclosure that a video is AI-generated when you publish it. The file's metadata always records it too.")
            : String(localized: "When you publish it, say it is AI-generated with the platform's AI label or in the description (for example, “AI-generated video created with MiniMax H3”). The file's metadata still records it.")
    }

    private static func caption(_ text: String) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: text)
        field.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        field.textColor = .secondaryLabelColor
        field.preferredMaxLayoutWidth = 460
        field.widthAnchor.constraint(equalToConstant: 460).isActive = true
        return field
    }

    override init() {
        labelBox = NSButton(checkboxWithTitle: String(localized: "Add an AI-generated label (“\(AIDisclosure.label)” in the lower right)"),
                            target: nil, action: nil)
        labelBox.state = AIDisclosure.addsLabel ? .on : .off
        settingsBox = NSButton(checkboxWithTitle: String(localized: "Record the prompt and generation settings in the file"),
                               target: nil, action: nil)
        settingsBox.state = GenerationMetadata.exportsSettings ? .on : .off
        labelNote = Self.caption(Self.labelNoteText(AIDisclosure.addsLabel))
        let settingsNote = Self.caption(String(localized: "Records the prompt and the model in the video's metadata (XMP) with IPTC's standard fields, along with the settings to make it again. Off, it records only that the video is AI-generated and which model made it."))
        h264Box = NSButton(checkboxWithTitle: String(localized: "Export as H.264 (most compatible)"), target: nil, action: nil)
        h264Box.state = AIDisclosure.exportsH264 ? .on : .off
        let h264Note = Self.caption(String(localized: "Videos are kept in HEVC. Turn this on to convert to H.264 for players that can't play HEVC, such as older Windows (a little lower quality, and the file may be larger)."))
        qualityMenu = NSPopUpButton(frame: .zero, pullsDown: false)
        qualityMenu.addItems(withTitles: VideoQuality.allCases.map(\.label))
        qualityMenu.selectItem(at: VideoQuality.allCases.firstIndex(of: VideoQuality.export) ?? 1)
        let qualityRow = NSStackView(views: [NSTextField(labelWithString: String(localized: "Export quality:")), qualityMenu])
        qualityRow.spacing = 6
        let qualityNote = Self.caption(String(localized: "Used when the AI label is added or the video is converted to H.264. Otherwise the saved video is copied as it is."))
        view = NSStackView(views: [labelBox, labelNote, settingsBox, settingsNote, h264Box, h264Note,
                                   qualityRow, qualityNote])
        view.orientation = .vertical
        view.alignment = .leading
        view.spacing = 4
        view.setCustomSpacing(8, after: labelNote)
        view.setCustomSpacing(8, after: settingsNote)
        view.setCustomSpacing(8, after: h264Note)
        view.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        super.init()
        labelBox.target = self
        labelBox.action = #selector(labelChanged)
        // Tall enough for the longer of the label's two notes, so switching
        // it never clips the text.
        let shown = labelNote.stringValue
        var size = NSSize.zero
        for text in [Self.labelNoteText(true), Self.labelNoteText(false)] {
            labelNote.stringValue = text
            let fitting = view.fittingSize
            size = NSSize(width: max(size.width, fitting.width), height: max(size.height, fitting.height))
        }
        labelNote.stringValue = shown
        view.frame = NSRect(origin: .zero, size: size)
    }

    @objc private func labelChanged() {
        labelNote.stringValue = Self.labelNoteText(addsLabel)
    }
}

private extension GenerationViewModel {
    // Export needs the still-live temp file, which is intentionally not
    // otherwise exposed as a stable public URL (design spec: distinguish
    // the engine's temp output from a user-chosen save location).
    var resultURLForExport: URL? { resultURL }

    /// The record of the video at `url` (the .json next to it, or the temp
    /// result's), and for a joined video its clips' records.
    func recordForExport(_ url: URL) -> (record: ProjectVideoRecord, clips: [ProjectVideoRecord])? {
        func load(_ video: URL) -> ProjectVideoRecord? {
 (try? Data(contentsOf: video.deletingPathExtension().appendingPathExtension("json")))
                .flatMap { try? ProjectFiles.decoder.decode(ProjectVideoRecord.self, from: $0) }
        }
        func realPath(_ path: String) -> String? {
            path.withCString { raw in
                guard let real = realpath(raw, nil) else { return nil }
                defer { free(real) }
                return String(cString: real)
            }
        }
        guard let record = load(url)
            ?? temporaryResultRecord.flatMap({ $0.video == url.lastPathComponent ? $0 : nil }) else { return nil }
        let projectURL = project?.url
        // The record can name any path (absolute, "../", through a symbolic
        // link), and what is read here goes into the exported file: only a
        // clip's record that is in this project, once links are resolved, is
        // read - one anywhere else is left out. The file is opened once and
        // that descriptor is what is checked and read, so swapping the path
        // afterwards changes nothing.
        let projectRoot = projectURL.flatMap { realPath($0.path) }
            .map { $0.hasSuffix("/") ? $0 : $0 + "/" }
        let clips = (record.joinedClips ?? []).compactMap { stored -> ProjectVideoRecord? in
            guard let projectURL, let projectRoot else { return nil }
            let video = URL(fileURLWithPath: ProjectFiles.resolved(stored, in: projectURL))
            let fd = open(video.deletingPathExtension().appendingPathExtension("json").path,
                          O_RDONLY | O_NONBLOCK | O_CLOEXEC)
            guard fd >= 0 else { return nil }
            let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            var info = stat()
            var real = [CChar](repeating: 0, count: Int(MAXPATHLEN))
            guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
                  fcntl(fd, F_GETPATH, &real) == 0, String(cString: real).hasPrefix(projectRoot),
                  let data = try? file.readToEnd() else { return nil }
            return try? ProjectFiles.decoder.decode(ProjectVideoRecord.self, from: data)
        }
        return (record, clips)
    }
}

private struct SettingsDetailView: View {
    @ObservedObject var viewModel: GenerationViewModel
    let result: ResolvedResult
    var close: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: H3Spacing.sm) {
            Text("Settings used").font(.headline)
            ScrollView {
                Text(result.settingsSummaryText)
                    .font(.caption)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 260)

            HStack {
                Button("Back to the Form") {
                    viewModel.applyDraft(from: result)
                    close()
                }
                .help("Puts this video's prompt and settings back into the panel")
                Button("Save as Preset…") {
                    viewModel.presetPendingName = viewModel.presetFromResult(result)
                    close()
                }
                .help("Saves this video's settings (not the prompt) under a name")
                Spacer()
                Menu("More") {
                    Button("Copy Settings as Text") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(result.settingsSummaryText, forType: .string)
                    }
                    Button("Use the Same Seed") { viewModel.useSameSeed(from: result) }
                }
                .fixedSize()
            }
        }
        .padding(H3Spacing.lg)
        .frame(minWidth: 360)
    }
}
