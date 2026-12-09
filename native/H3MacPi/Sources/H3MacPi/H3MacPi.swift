import Foundation
import SwiftUI

@main
struct H3MacPi: App {
    init() {
        // The interface defaults to Simplified Chinese, before any
        // localized string is read.
        AppLanguage.applyAtLaunch()
        // libh3.a resolves "h3_shaders.metal" relative to the process's
        // working directory (see h3.c). When running from inside an .app
        // bundle, LaunchServices doesn't guarantee any particular cwd, so
        // point it at Contents/Resources ourselves if the shader is there.
        if let resourcePath = Bundle.main.resourcePath,
           FileManager.default.fileExists(atPath: resourcePath + "/h3_shaders.metal") {
            FileManager.default.changeCurrentDirectoryPath(resourcePath)
        }
        // H3_ATTENTION_CACHE is no longer set here: GenerationViewModel now
        // picks the right cache (default/Ref2VA/Turbo) per job and passes it
        // through H3GenerationParams.attentionCachePath instead, since which
        // one is correct depends on that job's mode.

        // The primary model and the HTTP API exist from launch, independent
        // of windows (see AppModels).
        // Settles the app's folder (renamed from H3MacPi) before anything
        // reads paths under it.
        _ = h3MacPiSupportDirectory
        // Untitled projects a quit or crash left empty (Projects.swift).
        ProjectStore.shared.sweepEmptyUntitledProjects()
        // A copy of a text encoder that was being given up when the app
        // last stopped (SharedTextEncoder): finished, or put back.
        Task.detached(priority: .utility) { SharedTextEncoder.finishInterruptedSwitches() }
        _ = AppModels.shared
    }

    var body: some Scene {
        // The app is named H3MacPi wherever the user sees it - this
        // window's title, the app/menu-bar name from Info.plist, the
        // bundle and executable filenames from package_app.sh, and the
        // Application Support folder. Only internal identifiers (the bundle
        // id, settings keys) still say H3MacPi.
        WindowGroup("H3MacPi", id: mainWindowID) {
            WindowRoot()
        }
        .commands {
            AboutCommand()
            GeneralSettingsCommand()
            ProjectCommands()
            VideoCommands()
            HelpCommands()
        }
        // Design spec section 3: 1180x780 initial content area, 920x640
        // minimum. .automatic lets the window be resized by hand within
        // that range instead of being pinned to one exact size.
        .windowResizability(.automatic)
        .defaultSize(width: 1180, height: 780)
        // Without this, AppKit cascades each new window progressively
        // down/right from the last - after many relaunches during
        // development the window had drifted low enough to push its bottom
        // (Save As...) past the dock. Centering keeps it reachable.
        .defaultPosition(.center)

        Window("General Settings", id: generalSettingsWindowID) {
            GeneralSettingsView()
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
    }
}

let mainWindowID = "main"

/// The Project menu in the menu bar, acting on the frontmost window
/// (each window has its own project). Same items as the toolbar menu;
/// disabled while that window is generating. With no window open, creating
/// or opening a project opens a new window for it.
struct ProjectCommands: Commands {
    @FocusedObject private var viewModel: GenerationViewModel?
    @Environment(\.openWindow) private var openWindow
    @ObservedObject private var store = ProjectStore.shared

    var body: some Commands {
        CommandMenu("Project") {
            if let viewModel {
                ProjectMenuItems(viewModel: viewModel, store: store)
                    .disabled(viewModel.isGenerating)
            } else {
                Button("New Project…") { openWindow(for: .new) }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                Button("Open Project…") { openWindow(for: .choose) }
                    .keyboardShortcut("o", modifiers: .command)
                Menu("Recent Projects") {
                    ForEach(store.existingRecents.filter { !store.isOpen($0) }, id: \.self) { url in
                        Button(store.displayName(for: url)) { openWindow(for: .open(url)) }
                    }
                }
                .disabled(store.existingRecents.allSatisfy { store.isOpen($0) })
            }
        }
    }

    private func openWindow(for action: PendingProjectAction) {
        store.pendingAction = action
        openWindow(id: mainWindowID)
    }
}

/// The Video menu: enlarging the video in the frontmost window's preview,
/// or any video file - neither needs a project. Disabled while that window
/// is generating.
struct VideoCommands: Commands {
    @FocusedObject private var viewModel: GenerationViewModel?

    var body: some Commands {
        CommandMenu("Video") {
            let busy = viewModel.map { $0.isGenerating || $0.isUpscalingVideo } ?? true
            Button("Enlarge the Video Shown…") { viewModel?.upscaleDisplayedVideo() }
                .disabled(busy || !(viewModel?.canUpscaleDisplayedVideo ?? false))
            Button("Enlarge a Video File…") { viewModel?.pickVideoToUpscale() }
                .disabled(busy)
        }
    }
}

/// General Settings… in the app menu, where Settings… normally sits (⌥⌘,): the
/// settings for the whole app. Each window's own settings (Advanced Settings) open
/// from its prompt panel, or with ⌘, (ContentView).
struct GeneralSettingsCommand: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("General Settings…") { openWindow(id: generalSettingsWindowID) }
                .keyboardShortcut(",", modifiers: [.command, .option])
        }
    }
}
