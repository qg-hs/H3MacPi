import AppKit
import AVFoundation
import SwiftUI

/// Toolbar menu: the open project's name, and everything to do with
/// projects (the same items as the menu bar's Project menu).
struct ProjectMenu: View {
    @ObservedObject var viewModel: GenerationViewModel

    var body: some View {
        Menu {
            ProjectMenuItems(viewModel: viewModel, store: ProjectStore.shared, inMenuBar: false)
        } label: {
            Label(viewModel.project?.name ?? String(localized: "No Project"), systemImage: "folder")
        }
        .disabled(viewModel.isGenerating)
        .help("Keeps the prompt, settings, reference files and generated videos together in a folder")
    }
}

/// The project items, shared by the toolbar menu and the menu bar.
struct ProjectMenuItems: View {
    @ObservedObject var viewModel: GenerationViewModel
    @ObservedObject var store: ProjectStore
    /// Shortcuts belong to the menu bar only, so they aren't registered twice.
    var inMenuBar = true

    var body: some View {
        Button("New Project…") { viewModel.showingNewProject = true }
            .keyboardShortcut(inMenuBar ? KeyboardShortcut("n", modifiers: [.command, .shift]) : nil)
        Button("Save as Project…") {
            viewModel.continueAfterSavingAsProject = false
            viewModel.showingSaveAsProject = true
        }
            .disabled(!(viewModel.project?.untitled ?? true) || viewModel.isMovingProjectFiles)
            .help(viewModel.project?.untitled == true
                  ? "Names the untitled project and saves it with every video made so far"
                  : "Saves the current prompt and settings, and the video in the preview, as a named project")
        Button("Open Project…") { viewModel.chooseAndOpenProject() }
            .keyboardShortcut(inMenuBar ? KeyboardShortcut("o", modifiers: .command) : nil)
        let recents = store.existingRecents.filter { $0.standardizedFileURL != viewModel.project?.url.standardizedFileURL }
        Menu("Recent Projects") {
            ForEach(recents, id: \.self) { url in
                Button(store.displayName(for: url)) { viewModel.openProject(at: url) }
            }
        }
        .disabled(recents.isEmpty)
        Divider()
        Button("Project Videos and Images…") { viewModel.showingProjectVideos = true }
            .disabled(viewModel.project == nil)
        Button("Use the Shown Video as Reference") {
            if let url = viewModel.resultURL { viewModel.useVideoAsReference(url) }
        }
        .disabled(viewModel.resultURL == nil)
        Button("Continue the Video in the Preview") {
            if let video = viewModel.continuableDisplayedVideo { viewModel.continueFromProjectVideo(video) }
        }
        .disabled(viewModel.continuableDisplayedVideo == nil || viewModel.isGenerating)
        Button("Continue a Video File…") { viewModel.pickVideoToContinue() }
            .disabled(viewModel.project == nil || viewModel.isGenerating || viewModel.isImportingVideo)
            .help("Brings a video made elsewhere (or one you filmed) into the project at the current size and continues it")
        Button("Show Project in Finder") {
            if let url = viewModel.project?.url { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
        .disabled(viewModel.project == nil)
        Divider()
        Button("Close Project") { viewModel.closeProjectToUntitled() }
            .disabled(viewModel.project == nil || viewModel.closingProjectChangesNothing
                      || viewModel.isMovingProjectFiles)
    }
}

/// New Project, and Save as Project (`savingAs`): an Untitled Project
/// moves to the folder named here with its videos; with no project open,
/// the temp video shown in the preview moves in.
struct NewProjectSheet: View {
    @ObservedObject var viewModel: GenerationViewModel
    @Binding var isPresented: Bool
    var savingAs = false
    @State private var name = ""
    @State private var parent = ProjectStore.defaultParentDirectory

    private var savingUntitled: Bool { savingAs && viewModel.project?.untitled == true }

    private var folder: URL {
        let folderName = ProjectFiles.folderName(for: name)
        return parent.appendingPathComponent(folderName.isEmpty ? "…" : folderName)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: H3Spacing.md) {
            Text(savingAs ? "Save as Project" : "New Project").font(.headline)
            TextField("Project name", text: $name)
                .textFieldStyle(.roundedBorder)
            HStack(alignment: .firstTextBaseline) {
                Text("Save to").foregroundStyle(.secondary)
                Text(folder.path)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                Spacer()
                Button("Change…") { chooseParent() }
            }
            .font(.callout)
            Text(description)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let message = viewModel.projectMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if viewModel.isMovingProjectFiles {
                    ProgressView().controlSize(.small)
                    Text("Saving…").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel") {
                    viewModel.projectMessage = nil
                    isPresented = false
                }
                    .keyboardShortcut(.cancelAction)
                    .disabled(viewModel.isMovingProjectFiles)
                Button(savingAs ? "Save" : "Create") {
                    viewModel.projectMessage = nil
                    if savingUntitled {
                        Task {
                            if await viewModel.saveUntitledProject(name: name, parent: parent) { isPresented = false }
                        }
                    } else if savingAs {
                        viewModel.saveAsProject(name: name, parent: parent)
                        if viewModel.project != nil { isPresented = false }
                    } else {
                        viewModel.createProject(name: name, parent: parent)
                        if viewModel.project != nil { isPresented = false }
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || viewModel.isMovingProjectFiles)
            }
        }
        .padding(H3Spacing.lg)
        .frame(width: 480)
    }

    private var description: String {
        guard savingAs else {
            return String(localized: "The current prompt, settings and reference files go into the project. Generated videos are saved in this folder and kept until you delete them.")
        }
        if savingUntitled {
            return String(localized: "Saves the untitled project under a name. The videos made so far (\(viewModel.projectVideos.count)), their settings records and latent files, the current prompt and settings, and the reference files move into this folder.")
        }
        if let pending = viewModel.savableTemporaryResult {
            return String(localized: "Saves the current prompt and settings, the reference files and the video in the preview (\(pending.url.lastPathComponent)) as a project. Videos you generate next are saved in this folder too and stay until you delete them.")
        }
        return String(localized: "Saves the current prompt and settings and the reference files as a project (there is no video in the preview to save). Videos you generate next are saved in this folder and stay until you delete them.")
    }

    private func chooseParent() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = parent
        if panel.runModal() == .OK, let url = panel.url { parent = url }
    }
}

/// Generating several videos with no project open: the videos are kept in
/// a project, so this asks for a new or an existing one, then generates.
/// Cancelling goes back to the prompt without generating.
struct BatchProjectSheet: View {
    @ObservedObject var viewModel: GenerationViewModel
    @ObservedObject var store: ProjectStore
    @Binding var isPresented: Bool

    private enum Mode: Hashable { case new, existing }
    @State private var mode = Mode.new
    @State private var name = ""
    @State private var parent = ProjectStore.defaultParentDirectory
    @State private var selection: URL?
    @State private var chosenElsewhere: URL?
    @State private var overwriteTarget: URL?

    private var folder: URL {
        let folderName = ProjectFiles.folderName(for: name)
        return parent.appendingPathComponent(folderName.isEmpty ? "…" : folderName)
    }

    private var candidates: [URL] {
        var urls = store.existingRecents
        if let chosenElsewhere,
           !urls.contains(where: { $0.standardizedFileURL == chosenElsewhere.standardizedFileURL }) {
            urls.insert(chosenElsewhere, at: 0)
        }
        return urls
    }

    private var canConfirm: Bool {
        switch mode {
        case .new: return !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .existing: return selection != nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: H3Spacing.md) {
            Text("Choose a Project to Generate").font(.headline)
            Text(viewModel.isChained
                 ? String(localized: "A joined generation needs a project to keep its clips and the joined video. Create a new project or choose an existing one. The current prompt, settings and reference files are saved in it.")
                 : String(localized: "Generating several videos (\(viewModel.batchCount)) needs a project to save them in. Create a new project or choose an existing one. The current prompt, settings and reference files are saved in that project."))
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Picker("", selection: $mode) {
                Text("New Project").tag(Mode.new)
                Text("Existing Project").tag(Mode.existing)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            switch mode {
            case .new:
                TextField("Project name", text: $name)
                    .textFieldStyle(.roundedBorder)
                HStack(alignment: .firstTextBaseline) {
                    Text("Save to").foregroundStyle(.secondary)
                    Text(folder.path)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button("Change…") { chooseParent() }
                }
                .font(.callout)
            case .existing:
                if candidates.isEmpty {
                    Text("No recent projects. Choose a folder with “Choose Another Project…”.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    List(candidates, id: \.self, selection: $selection) { url in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(store.displayName(for: url))
                            Text(url.deletingLastPathComponent().path)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    .frame(height: 150)
                }
                Button("Choose Another Project…") { chooseExisting() }
            }

            if let message = viewModel.projectMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel") {
                    viewModel.projectMessage = nil
                    isPresented = false
                }
                .keyboardShortcut(.cancelAction)
                Button(mode == .new ? "Create and Generate" : "Open and Generate") { confirm() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canConfirm)
            }
        }
        .padding(H3Spacing.lg)
        .frame(width: 520)
        .alert(Text("Overwrite the settings of “\(overwriteTarget?.lastPathComponent ?? "")”?"),
               isPresented: Binding(get: { overwriteTarget != nil },
                                    set: { if !$0 { overwriteTarget = nil } })) {
            Button("Overwrite and Generate") {
                if let url = overwriteTarget { openAndGenerate(url) }
                overwriteTarget = nil
            }
            Button("Cancel", role: .cancel) { overwriteTarget = nil }
        } message: {
            Text("The prompt and settings saved in this project differ from the current ones. Overwriting generates with the current prompt and settings and saves them in the project.")
        }
    }

    private func confirm() {
        viewModel.projectMessage = nil
        switch mode {
        case .new:
            if viewModel.createProjectAndGenerate(name: name, parent: parent) { isPresented = false }
        case .existing:
            guard let selection else { return }
            // Ask before replacing a project's own prompt and settings.
            if viewModel.projectDraftDiffers(at: selection) {
                overwriteTarget = selection
            } else {
                openAndGenerate(selection)
            }
        }
    }

    private func openAndGenerate(_ url: URL) {
        if viewModel.openProjectAndGenerate(at: url) { isPresented = false }
    }

    private func chooseParent() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = parent
        if panel.runModal() == .OK, let url = panel.url { parent = url }
    }

    private func chooseExisting() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = ProjectStore.defaultParentDirectory
        guard panel.runModal() == .OK, let url = panel.url else { return }
        chosenElsewhere = url
        selection = url
    }
}

/// The open project's videos, newest first.
/// What the project's list shows: everything, or one kind.
enum GalleryFilter: String, CaseIterable, Identifiable {
    case all, videos, images
    var id: String { rawValue }

    var label: String {
        switch self {
        case .all: return String(localized: "All")
        case .videos: return String(localized: "Video")
        case .images: return String(localized: "Image")
        }
    }
}

/// Whose videos and images the list shows.
enum GalleryScope: String, CaseIterable, Identifiable {
    case project, all
    var id: String { rawValue }

    var label: String {
        switch self {
        case .project: return String(localized: "This Project")
        case .all: return String(localized: "All Projects")
        }
    }
}

/// Another project's videos and images, for All Projects.
struct GalleryProject: Identifiable {
    let url: URL
    let name: String
    let images: [ProjectImage]
    let videos: [ProjectVideo]
    var id: String { url.path }
}

/// The project's videos and images in one list, newest first.
struct ProjectVideosSheet: View {
    @ObservedObject var viewModel: GenerationViewModel
    @Binding var isPresented: Bool
    @State private var pendingDelete: ProjectVideo?
    @State private var pendingImageDelete: ProjectImage?
    @State private var filter: GalleryFilter = .all
    @State private var scope: GalleryScope = .project
    /// The other projects, read when All Projects is chosen.
    @State private var otherProjects: [GalleryProject] = []
    @State private var loadingOthers = false
    @State private var tree: [VideoNode] = []
    /// Make an Enlarged Copy…: shown from here, this being a sheet.
    @State private var upscaleRequest: GenerationViewModel.PendingUpscale?
    /// Move to Another Project…: the video to move.
    @State private var moveRequest: ProjectVideo?
    @State private var moveImageRequest: ProjectImage?

    var body: some View {
        VStack(alignment: .leading, spacing: H3Spacing.md) {
            HStack {
                Text(viewModel.project?.name ?? "").font(.headline)
                    .tutorialAnchor(.projectList, viewModel.tutorial)
                Text("\(viewModel.projectVideos.count) videos · \(viewModel.projectImages.count) images")
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("Scope", selection: $scope) {
                    ForEach(GalleryScope.allCases) { Text($0.label).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                .help("All Projects: looks in recently opened projects, projects in the default folder (Movies › H3MacPi) and untitled projects")
                Picker("Show", selection: $filter) {
                    ForEach(GalleryFilter.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Button("Close") { isPresented = false }
                    .keyboardShortcut(.cancelAction)
            }
            if scope == .all {
                allProjectsList
            } else if tree.isEmpty {
                Text(emptyText)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                // Joined videos lead; the clips they were joined from fold
                // under them (a joined video can itself be a clip of another).
                List(tree, children: \.children) { node in
                    if let image = node.image {
                        imageRow(image)
                    } else if let video = node.video {
                        row(video, clipIndex: node.clipIndex)
                    } else {
                        missingRow(node)
                    }
                }
            }
        }
        .padding(H3Spacing.lg)
        .frame(width: 720, height: 520)
        .onAppear {
            viewModel.reloadProjectVideos()
            tree = buildTree()
        }
        .onChange(of: viewModel.projectVideos) { _, _ in tree = buildTree() }
        .onChange(of: viewModel.projectImages) { _, _ in tree = buildTree() }
        .onChange(of: filter) { _, _ in tree = buildTree() }
        .onChange(of: scope) { _, scope in if scope == .all { loadOtherProjects() } }
        .confirmationDialog("Delete this image?", isPresented: Binding(
            get: { pendingImageDelete != nil }, set: { if !$0 { pendingImageDelete = nil } }
), presenting: pendingImageDelete) { image in
            Button("Move to Trash", role: .destructive) { viewModel.deleteProjectImage(image) }
        } message: { _ in
            Text("The image and its settings record will be moved to the Trash.")
        }
        .sheet(item: $upscaleRequest) { pending in
            UpscaleSheet(viewModel: viewModel, pending: pending) { upscaleRequest = nil }
        }
        .sheet(item: $moveRequest) { video in
            MoveVideoSheet(viewModel: viewModel, store: ProjectStore.shared, video: video) { moveRequest = nil }
        }
        .sheet(item: $moveImageRequest) { image in
            MoveVideoSheet(viewModel: viewModel, store: ProjectStore.shared, video: nil, image: image) {
                moveImageRequest = nil
            }
        }
        .confirmationDialog("Delete this video?", isPresented: Binding(
            get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }
), presenting: pendingDelete) { video in
            Button("Move to Trash", role: .destructive) { viewModel.deleteProjectVideo(video) }
        } message: { video in
            if let clips = video.record?.joinedClips, viewModel.chainFolder(of: video) != nil {
                Text("Moves the joined video and the \(clips.count) clips it was made from to the Trash.")
            } else {
                Text("The video and its settings record are moved to the Trash.")
            }
        }
    }

    private func row(_ video: ProjectVideo, clipIndex: Int?) -> some View {
        HStack(spacing: H3Spacing.md) {
            Button { show(video) } label: {
                VideoThumbnail(url: video.url, size: clipIndex == nil ? 72 : 56)
                    .overlay(alignment: .bottomTrailing) {
                        // A joined video is marked so it isn't mistaken for
                        // the continuation it ends with.
                        if video.record?.joinedClips != nil {
                            Image(systemName: "film.stack")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(4)
                                .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 4))
                                .padding(3)
                        }
                    }
            }
            .buttonStyle(.plain)
            .disabled(viewModel.isGenerating)
            .help(showHelp(video))
            VStack(alignment: .leading, spacing: 2) {
                if let record = video.record, let clips = record.joinedClips {
                    Label(String(localized: "Joined video (\(clips.count) clips, \(actualLength(record)))"),
                          systemImage: "film.stack")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                }
                if let clipIndex {
                    Text("Clip \(clipIndex)").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
                Text(video.url.lastPathComponent)
                    .font(.callout.monospaced())
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let record = video.record {
                    Text(summary(record)).font(.caption).foregroundStyle(.secondary)
                    if let previous = record.draft.continueFrom {
                        Label(String(localized: "Continues \(URL(fileURLWithPath: previous).lastPathComponent)"),
                              systemImage: "arrow.turn.down.right")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Text(record.draft.prompt)
                        .font(.caption)
                        .lineLimit(1)
                        .truncationMode(.tail)
                } else {
                    Text("No settings record").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button("Show") { show(video) }
                .disabled(viewModel.isGenerating)
                .help(showHelp(video))
            Button("Restore Settings") {
                viewModel.restoreProjectVideo(video)
                isPresented = false
            }
            .disabled(video.record == nil)
            .help("Puts this video's prompt and settings back into the panel with its seed fixed; generating then makes the same video")
            Menu("More") {
                Button("Continue This Video") {
                    viewModel.continueFromProjectVideo(video)
                    isPresented = false
                }
                .disabled(!viewModel.canContinue(video) || viewModel.isGenerating)
                Button("Join Up to Here and Export") {
                    viewModel.exportJoined(endingAt: video)
                }
                .disabled(viewModel.continuationChain(endingAt: video) == nil || viewModel.isExportingJoined)
                Button("Make an Enlarged Copy…") {
                    Task { upscaleRequest = await viewModel.upscaleRequest(for: video) }
                }
                .disabled(!viewModel.canUpscale(video))
                .help("Makes a new project video: this one enlarged 1.5x to 4x (the sound stays as it is).")
                Divider()
                Button("Use as Reference") {
                    viewModel.useVideoAsReference(video.url)
                    isPresented = false
                }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([video.url]) }
                Button("Move to Another Project…") { moveRequest = video }
                    // A joined generation's clip moves only with its joined video.
                    .disabled(viewModel.projectFilesBusyReason != nil || (clipIndex != nil && !isInProjectFolder(video)))
                    .help("Moves this video, with its settings record and latent file, to another project")
                Divider()
                Button("Delete…", role: .destructive) { pendingDelete = video }
            }
            .fixedSize()
        }
        .padding(.vertical, 2)
    }

    // MARK: All Projects

    /// This project first, then the others, each under its name. Another
    /// project's items can be shown and handed to the form (they are copied
    /// into this project when used); changing them is done in their project.
    private var allProjectsList: some View {
        List {
            if !tree.isEmpty {
                Section(viewModel.project?.name ?? "") {
                    OutlineGroup(tree, children: \.children) { node in
                        if let image = node.image {
                            imageRow(image)
                        } else if let video = node.video {
                            row(video, clipIndex: node.clipIndex)
                        } else {
                            missingRow(node)
                        }
                    }
                }
            }
            ForEach(otherProjects) { project in
                let images = filter == .videos ? [] : project.images
                let videos = filter == .images ? [] : project.videos
                if !images.isEmpty || !videos.isEmpty {
                    // An untitled one by its name and date: several share a name.
                    Section(ProjectStore.isUntitledFolder(project.url)
                            ? ProjectStore.shared.displayName(for: project.url) : project.name) {
                        ForEach(images) { imageRow($0, foreign: true) }
                        ForEach(videos) { foreignVideoRow($0) }
                    }
                }
            }
            if loadingOthers {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Looking through other projects…").font(.caption).foregroundStyle(.secondary)
                }
            } else if tree.isEmpty && otherProjects.isEmpty {
                Text(emptyText).foregroundStyle(.secondary)
            }
        }
    }

    private func loadOtherProjects() {
        guard !loadingOthers else { return }
        let current = viewModel.project?.url.standardizedFileURL.path
        let folders = ProjectStore.shared.galleryProjectFolders().filter { $0.standardizedFileURL.path != current }
        loadingOthers = true
        Task {
            otherProjects = await Task.detached(priority: .userInitiated) {
                folders.compactMap { url -> GalleryProject? in
                    guard let file = try? ProjectFiles.read(url) else { return nil }
                    let images = ProjectFiles.images(in: url), videos = ProjectFiles.videos(in: url)
                    guard !images.isEmpty || !videos.isEmpty else { return nil }
                    return GalleryProject(url: url, name: file.name, images: images, videos: videos)
                }
            }.value
            loadingOthers = false
        }
    }

    /// A video of another project: it can be used as a reference here.
    private func foreignVideoRow(_ video: ProjectVideo) -> some View {
        HStack(spacing: H3Spacing.md) {
            VideoThumbnail(url: video.url, size: 56)
            VStack(alignment: .leading, spacing: 2) {
                Text(video.url.lastPathComponent)
                    .font(.callout.monospaced())
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let record = video.record {
                    Text(summary(record)).font(.caption).foregroundStyle(.secondary)
                    Text(record.draft.prompt).font(.caption).lineLimit(1).truncationMode(.tail)
                }
            }
            Spacer()
            Button("Use as Reference") {
                viewModel.useVideoAsReference(video.url)
                isPresented = false
            }
            .disabled(viewModel.isGenerating)
            .help("Adds this video to the panel as a reference video (it is copied into this project)")
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([video.url]) }
        }
        .padding(.vertical, 2)
    }

    private var emptyText: String {
        switch filter {
        case .all: return String(localized: "No videos or images yet. Generated videos and images are saved here.")
        case .videos: return String(localized: "No videos yet. Generated videos are saved here.")
        case .images: return String(localized: "No images yet. Generated and imported images are saved here.")
        }
    }

    /// `foreign`: an image of another project (All Projects).
    private func imageRow(_ image: ProjectImage, foreign: Bool = false) -> some View {
        HStack(spacing: H3Spacing.md) {
            Button { show(image) } label: {
                ImageThumbnail(url: image.url, size: 72)
                    .overlay(alignment: .bottomTrailing) {
                        // So a still is not taken for a video's thumbnail.
                        Image(systemName: "photo")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(4)
                            .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 4))
                            .padding(3)
                    }
            }
            .buttonStyle(.plain)
            .disabled(viewModel.isGenerating)
            .help("Shows this image in the preview")
            VStack(alignment: .leading, spacing: 2) {
                Text(image.url.lastPathComponent)
                    .font(.callout.monospaced())
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let record = image.record {
                    Text(imageSummary(record)).font(.caption).foregroundStyle(.secondary)
                    if let prompt = record.prompt {
                        Text(prompt)
                            .font(.caption)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                } else {
                    Text("No settings record").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button("Show") { show(image) }
                .disabled(viewModel.isGenerating)
                .help("Shows this image in the preview")
            Button("Make Video") {
                viewModel.makeVideo(from: image)
                isPresented = false
            }
            .disabled(viewModel.isGenerating)
            .help("Sets this image as the first frame, ready to make a video (does not start generating)")
            Menu("More") {
                Button("Edit This Image") {
                    viewModel.editImage(image)
                    isPresented = false
                }
                .disabled(viewModel.isGenerating || !viewModel.imageModelCanEdit)
                ImageHandoffButtons(viewModel: viewModel, image: image) { isPresented = false }
                Button("Enlarge…") {
                    isPresented = false
                    // After this list's sheet has gone: one sheet at a time.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        viewModel.pendingImageUpscale = image
                    }
                }
                .disabled(viewModel.isGenerating || viewModel.isUpscalingVideo || foreign)
                Button("Restore Settings") {
                    viewModel.restoreProjectImage(image)
                    isPresented = false
                }
                .disabled(image.record?.draft == nil)
                Divider()
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([image.url]) }
                if !foreign {
                    Button("Move to Another Project…") { moveImageRequest = image }
                        .disabled(viewModel.projectFilesBusyReason != nil)
                        .help("Moves this image to another project with its settings record and latent file")
                    Divider()
                    Button("Delete…", role: .destructive) { pendingImageDelete = image }
                }
            }
            .fixedSize()
        }
        .padding(.vertical, 2)
    }

    private func show(_ image: ProjectImage) {
        viewModel.showProjectImage(image)
        isPresented = false
    }

    private func imageSummary(_ record: ProjectImageRecord) -> String {
        var parts = [String(localized: "Image"), "\(record.width)×\(record.height)"]
        if let source = record.importedFrom {
            parts.append(String(localized: "Imported image: \(source)"))
        } else {
            if let model = record.model { parts.append(model.name) }
            if let count = record.references?.count, count > 0 { parts.append(String(localized: "Edit of \(count) reference(s)")) }
            if let seed = record.seed { parts.append(String(localized: "Seed \(seed)")) }
            if let seconds = record.generationSeconds {
                parts.append(String(localized: "Generation time \(formatElapsed(seconds))"))
            }
        }
        return parts.joined(separator: summarySeparator)
    }

    /// Whether the video sits in the project's own folder (not in chains/).
    private func isInProjectFolder(_ video: ProjectVideo) -> Bool {
        guard let project = viewModel.project else { return false }
        return video.url.deletingLastPathComponent().standardizedFileURL.path == project.url.standardizedFileURL.path
    }

    /// The list as a tree: videos no joined video includes, newest first,
    /// with each joined video's clips under it in order.
    private func buildTree() -> [VideoNode] {
        guard let project = viewModel.project else { return [] }
        let included = Set(viewModel.projectVideos.flatMap { $0.record?.joinedClips ?? [] })
        let videos = filter == .images ? [] : viewModel.projectVideos
            .filter { !included.contains(ProjectFiles.stored($0.url.path, in: project.url)) }
            .map { node(for: $0, path: $0.id, parentID: "", clipIndex: nil, depth: 0) }
        let images = filter == .videos ? [] : viewModel.projectImages.map {
            VideoNode(id: "image/" + $0.id, path: $0.id, video: nil, clipIndex: nil, children: nil, image: $0)
        }
        // Both are named by when they were made: one list, newest first.
        return (videos + images).sorted {
            URL(fileURLWithPath: $0.path).lastPathComponent > URL(fileURLWithPath: $1.path).lastPathComponent
        }
    }

    private func node(for video: ProjectVideo?, path: String, parentID: String,
                      clipIndex: Int?, depth: Int) -> VideoNode {
        let id = parentID + "/" + path
        // depth guards against a record that (wrongly) includes itself.
        let children = depth < 8 ? video?.record?.joinedClips?.enumerated().map { index, clip in
            node(for: viewModel.projectVideo(atStoredPath: clip), path: clip, parentID: id,
                 clipIndex: index + 1, depth: depth + 1)
        } : nil
        return VideoNode(id: id, path: path, video: video, clipIndex: clipIndex, children: children)
    }

    /// A clip a joined video lists but the project no longer has.
    private func missingRow(_ node: VideoNode) -> some View {
        HStack(spacing: H3Spacing.md) {
            if let clipIndex = node.clipIndex {
                Text("Clip \(clipIndex)").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            Text(URL(fileURLWithPath: node.path).lastPathComponent)
                .font(.caption.monospaced())
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            Text("Not found").font(.caption).foregroundStyle(.secondary)
        }
    }

    /// Shows the video and puts its settings (seed pinned) into the form,
    /// so the window and the panel describe the same video.
    private func show(_ video: ProjectVideo) {
        viewModel.showProjectVideo(video)
        viewModel.restoreProjectVideo(video)
        isPresented = false
    }

    private func showHelp(_ video: ProjectVideo) -> String {
        video.record == nil
            ? String(localized: "Shows this video in the preview")
            : String(localized: "Shows this video in the preview and puts its prompt and settings back in the panel with the seed fixed")
    }

    /// The length a video really has, from its frames ("19.3 s").
    private func actualLength(_ record: ProjectVideoRecord) -> String {
        guard record.actualFrameCount > 0 else { return String(localized: "\(record.draft.seconds) s") }
        return formatPlaybackSeconds(Double(record.actualFrameCount) / Double(max(record.fps, 1)))
    }

    private func summary(_ record: ProjectVideoRecord) -> String {
        let draft = record.draft
        var parts: [String] = []
        if let profile = SizeProfile(rawValue: draft.sizeProfile) { parts.append(profile.label) }
        // How long the video plays (from its frames: a 5 s request plays
        // 5.2 s, and a joined video's draft is only its last clip's).
        parts.append(String(localized: "Length \(actualLength(record))"))
        if let speed = SpeedMode(rawValue: draft.speedMode) { parts.append(speed.summaryLabel) }
        if draft.solTau != nil {
            parts.append(AttentionMethod.sol.label)
        } else if draft.fastAttention {
            parts.append(AttentionMethod.fast.label)
        }
        parts.append(String(localized: "Seed \(record.seed)"))
        parts.append(record.joinedClips != nil
                     ? String(localized: "Generation time \(formatElapsed(record.generationSeconds)) in total")
                     : String(localized: "Generation time \(formatElapsed(record.generationSeconds))"))
        return parts.joined(separator: summarySeparator)
    }
}

/// Move to Another Project…: picks the project a video moves to - a recent
/// one (also those open in other windows, untitled ones too) or any
/// project folder.
struct MoveVideoSheet: View {
    @ObservedObject var viewModel: GenerationViewModel
    @ObservedObject var store: ProjectStore
    /// What moves: a video, or (then nil) `image`.
    let video: ProjectVideo?
    var image: ProjectImage? = nil
    var close: () -> Void
    @State private var selection: URL?
    @State private var chosenElsewhere: URL?
    @State private var error: String?

    private var candidates: [URL] {
        let current = viewModel.project?.url.standardizedFileURL.path
        var urls = store.existingRecents.filter { $0.standardizedFileURL.path != current }
        if let chosenElsewhere,
           !urls.contains(where: { $0.standardizedFileURL == chosenElsewhere.standardizedFileURL }) {
            urls.insert(chosenElsewhere, at: 0)
        }
        return urls
    }

    /// What goes along besides the video, record and latent.
    private var note: String? {
        guard let video, let clips = video.record?.joinedClips, !clips.isEmpty else { return nil }
        return viewModel.chainFolder(of: video) != nil
            ? String(localized: "The \(clips.count) clips it was joined from move with it.")
            : String(localized: "This video was exported by joining others. Its \(clips.count) source videos stay in this project.")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: H3Spacing.md) {
            Text("Move to Another Project").font(.headline)
            if let video {
                Text("Moves “\(video.url.lastPathComponent)” to the project you choose. Its settings record and latent file (used to continue it and for Open-H3 regeneration) move with it, and the reference files it uses are copied into that project.")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let image {
                Text("Moves \"\(image.url.lastPathComponent)\" to the chosen project, with its settings record and latent file. Videos made from this image stay in the current project.")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let note {
                Text(note).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if candidates.isEmpty {
                Text("There are no other projects. Use “Choose Another Project…” to pick a folder.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                List(candidates, id: \.self, selection: $selection) { url in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(store.displayName(for: url))
                        Text(ProjectStore.isUntitledFolder(url)
                             ? String(localized: "Not yet named")
                             : url.deletingLastPathComponent().path)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .frame(height: 170)
            }
            Button("Choose Another Project…") { chooseElsewhere() }
            if let error {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if viewModel.isMovingProjectFiles {
                    ProgressView().controlSize(.small)
                    Text("Moving…").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel") { close() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(viewModel.isMovingProjectFiles)
                Button("Move") { move() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(selection == nil || viewModel.isMovingProjectFiles)
            }
        }
        .padding(H3Spacing.lg)
        .frame(width: 520)
    }

    private func move() {
        guard let selection else { return }
        error = nil
        Task {
            var failure: String?
            if let video {
                failure = await viewModel.moveProjectVideo(video, to: selection)
            } else if let image {
                failure = await viewModel.moveProjectImage(image, to: selection)
            }
            if let failure { error = failure } else { close() }
        }
    }

    private func chooseElsewhere() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = ProjectStore.defaultParentDirectory
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard (try? ProjectFiles.read(url)) != nil else {
            error = ProjectError.notAProject(url.path).localizedDescription
            return
        }
        error = nil
        chosenElsewhere = url
        selection = url
    }
}

/// A still from one second into the video.
struct VideoThumbnail: View {
    let url: URL
    var size: CGFloat = 72
    @State private var image: NSImage?
    @State private var duration: Double?

    var body: some View {
        ZStack {
            Color.black
            if let image {
                Image(nsImage: image).resizable().scaledToFit()
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(alignment: .bottomLeading) {
            // The playback length, read from the file itself.
            if let duration {
                Text(formatPlaybackSeconds(duration))
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 3)
                    .padding(.vertical, 1)
                    .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 3))
                    .padding(3)
            }
        }
        .task(id: url) {
            duration = try? await AVURLAsset(url: url).load(.duration).seconds
            image = await Self.thumbnail(for: url)
        }
    }

    private static func thumbnail(for url: URL) async -> NSImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 216, height: 216)
        guard let (image, _) = try? await generator.image(at: CMTime(seconds: 1, preferredTimescale: 600)) else {
            return nil
        }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }
}

/// A project image's small copy, cached in images/.thumbnails/ (made
/// again when missing or older than the image).
struct ImageThumbnail: View {
    let url: URL
    var size: CGFloat = 72
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            Color.black
            if let image {
                Image(nsImage: image).resizable().scaledToFit()
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .task(id: url) {
            let url = url
            image = await Task.detached(priority: .utility) { Self.thumbnail(for: url) }.value
        }
    }

    private nonisolated static func thumbnail(for url: URL) -> NSImage? {
        let cache = ProjectFiles.imageThumbnailURL(for: url)
        func modified(_ url: URL) -> Date? {
 (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        }
        if let cached = modified(cache), let source = modified(url), cached >= source,
           let image = NSImage(contentsOf: cache) {
            return image
        }
        guard let small = ImageMetadata.thumbnail(at: url, maxSide: 216) else { return nil }
        if let jpeg = ImageMetadata.jpegData(small, quality: 0.8) {
            try? FileManager.default.createDirectory(at: cache.deletingLastPathComponent(),
                                                     withIntermediateDirectories: true)
            try? jpeg.write(to: cache, options: .atomic)
        }
        return NSImage(cgImage: small, size: NSSize(width: small.width, height: small.height))
    }
}

/// One row of the project's list: a video (with the clips it was joined
/// from under it; a missing clip has no video) or an image.
struct VideoNode: Identifiable {
    let id: String
    let path: String
    let video: ProjectVideo?
    let clipIndex: Int?
    let children: [VideoNode]?
    var image: ProjectImage? = nil
}

/// "5.2 s", "1 min 30.5 s".
func formatPlaybackSeconds(_ seconds: Double) -> String {
    let tenths = (seconds * 10).rounded() / 10
    guard tenths >= 60 else { return String(format: String(localized: "%.1f s"), tenths) }
    let minutes = Int(tenths / 60)
    return String(format: String(localized: "%lld min %.1f s"), minutes, tenths - Double(minutes * 60))
}
