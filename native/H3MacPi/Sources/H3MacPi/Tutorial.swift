import SwiftUI

// Tutorial: short tours in speech bubbles (popovers) pointing at the
// controls they explain, one step at a time, with Back / Next and Skip.
// Three kinds start by themselves, once each:
// - the basics, at a new user's first launch;
// - first-use tours (Tutorials.firstUse), the first time a feature's
//   control comes on screen - From images, a continuation, the project list,
//   Advanced Settings, Model Manager and so on (the anchor's registration offers it);
// - new-feature tours, at the first launch of a version that adds them.
// General Settings > Tutorials turns the first-use and the new-feature tours
// off separately, and any tour can be shown again from the Help menu. A
// step whose control is not on screen (an image's buttons while no image is
// shown, say) is shown as a card at the top of the window instead.
//
// Each window has its own controller (GenerationViewModel.tutorial); the
// controls register themselves with .tutorialAnchor(_:_:) while they are
// on screen. Which tours were shown is kept in UserDefaults.

enum TutorialAnchor: String {
    case kind, prompt, generate, preview, projectMenu
    case imageModel, imageSize, editReferences, imageActions, upscaleButton
    case imageInput, continuation, lipSync, exportVideo, useAsReference
    case projectList, advancedSettings, modelManager
}

/// What a step opens first so that its control is on screen (ContentView
/// does it; nothing while a generation runs).
enum TutorialReveal {
    /// The panel's image side.
    case imageSide
    /// The panel's video side, From images.
    case videoFromImage
    case projectList, advancedSettings, modelManager
}

struct TutorialStep {
    /// The control the bubble points at; nil: a card at the top.
    let anchor: TutorialAnchor?
    let title: String
    let body: String
    var reveal: TutorialReveal?
    var arrowEdge: Edge = .top
}

struct Tutorial: Identifiable {
    let id: String
    let title: String
    let steps: [TutorialStep]
}

enum Tutorials {
    /// The Help menu's list, in groups: the basics, the features as people
    /// come to them, then the newest.
    static var menuGroups: [[Tutorial]] {
        [[basics],
         [videoResult, videoFromImage, continuation, lipSync, projectList, advancedSettings, modelManager],
         [images, upscale, previews]]
    }

    /// Tours for a feature someone uses for the first time, by the control
    /// that shows it is in use.
    static var firstUse: [Tutorial] {
        [videoFromImage, continuation, lipSync, videoResult, projectList, advancedSettings, modelManager]
    }

    static func firstUse(for anchor: TutorialAnchor) -> Tutorial? {
        firstUse.first { $0.steps.first?.anchor == anchor }
    }

    static var basics: Tutorial {
        Tutorial(id: "basics", title: String(localized: "The Basics"), steps: [
            TutorialStep(anchor: .kind, title: String(localized: "Choose what to make"),
                         body: String(localized: "Switch between video and image here. Videos and images each keep their own prompt and settings.")),
            TutorialStep(anchor: .prompt, title: String(localized: "Write a prompt"),
                         body: String(localized: "Describe the scene you want in words. Press Tab to take the grey example. Enter generates; Shift+Enter starts a new line.")),
            TutorialStep(anchor: .generate, title: String(localized: "Generate"),
                         body: String(localized: "This button or Enter starts generating; while it runs, the button stops it. Choose the size and length with the items to its left.")),
            TutorialStep(anchor: .preview, title: String(localized: "See the result"),
                         body: String(localized: "Finished videos and images appear here. Pinch or use the mouse wheel to zoom, drag to move, double-click to return to the original size. Click a video or press Space to play or pause it."),
                         arrowEdge: .bottom),
            TutorialStep(anchor: .projectMenu, title: String(localized: "Project"),
                         body: String(localized: "Everything you make is saved in a project. From this menu you can open the list or save the project under a name."),
                         arrowEdge: .bottom),
        ])
    }

    // MARK: First-Use Features

    static var videoFromImage: Tutorial {
        Tutorial(id: "first-video-from-image", title: String(localized: "Making a Video from an Image"), steps: [
            TutorialStep(anchor: .imageInput, title: String(localized: "Start from an image"),
                         body: String(localized: "With First/last image, the video starts from the image you choose. Also Set the Last Image… sets the image it ends on too. In the prompt, describe what in the picture moves and how."),
                         reveal: .videoFromImage),
            TutorialStep(anchor: .imageInput, title: String(localized: "Reference images, videos and audio"),
                         body: String(localized: "With Reference images, videos and audio, a new video takes after what people and things look like, voices and so on. Its first frame need not match the reference."),
                         reveal: .videoFromImage),
        ])
    }

    static var continuation: Tutorial {
        Tutorial(id: "first-continuation", title: String(localized: "Continuing a Video"), steps: [
            TutorialStep(anchor: .continuation, title: String(localized: "Make a continuation"),
                         body: String(localized: "The new video carries on from the last 0.9 seconds or so of the original. In the prompt, describe what happens next.")),
            TutorialStep(anchor: .continuation, title: String(localized: "Join them into one"),
                         body: String(localized: "When the continuation is done, Join and Export in the panel, or Join Up to Here and Export in the project list, joins it to the original over their overlap as one video.")),
        ])
    }

    static var lipSync: Tutorial {
        Tutorial(id: "first-lip-sync", title: String(localized: "Matching Audio (Lip Sync)"), steps: [
            TutorialStep(anchor: .lipSync, title: String(localized: "Pictures that match the audio"),
                         body: String(localized: "The picture, mouth movements and all, is made to match the audio you chose, and the video's sound is that audio itself. Set here where in the audio to start. In the prompt, describe the speaker and the scene.")),
        ])
    }

    static var videoResult: Tutorial {
        Tutorial(id: "first-video-result", title: String(localized: "Using a Finished Video"), steps: [
            TutorialStep(anchor: .exportVideo, title: String(localized: "Export it, see its settings"),
                         body: String(localized: "Export Video… (⌘S) saves it wherever you like. Settings Used… shows this video's prompt, seed and other settings."),
                         arrowEdge: .bottom),
            TutorialStep(anchor: .useAsReference, title: String(localized: "Build on it"),
                         body: String(localized: "Use as Reference makes this video a reference for the next one. Continue in the panel makes a continuation of this video."),
                         arrowEdge: .bottom),
        ])
    }

    static var projectList: Tutorial {
        Tutorial(id: "first-project-list", title: String(localized: "A Project's Videos and Images"), steps: [
            TutorialStep(anchor: .projectList, title: String(localized: "Your videos and images"),
                         body: String(localized: "The videos and images made in this project. Show puts one in the preview, and Restore Settings puts its prompt and settings back in the panel. The switch at the top right looks through all projects too."),
                         reveal: .projectList, arrowEdge: .bottom),
            TutorialStep(anchor: .projectList, title: String(localized: "What More offers"),
                         body: String(localized: "A video's More menu continues it, joins up to it and exports, makes an enlarged copy, uses it as a reference, moves it to another project and more. An image's More menu edits or enlarges it."),
                         reveal: .projectList, arrowEdge: .bottom),
        ])
    }

    static var advancedSettings: Tutorial {
        Tutorial(id: "first-advanced-settings", title: String(localized: "Advanced Settings and Presets"), steps: [
            TutorialStep(anchor: .advancedSettings, title: String(localized: "Advanced Settings"),
                         body: String(localized: "Set the steps, the compute mode, speed, randomness (the seed), LoRAs and more. Changes apply from the next generation."),
                         reveal: .advancedSettings, arrowEdge: .bottom),
            TutorialStep(anchor: .advancedSettings, title: String(localized: "Presets"),
                         body: String(localized: "Save a shape, size, length and advanced settings you use often under a name in the panel's Presets, and bring them all back later (the prompt is not included)."),
                         reveal: .advancedSettings, arrowEdge: .bottom),
        ])
    }

    static var modelManager: Tutorial {
        Tutorial(id: "first-model-manager", title: String(localized: "Model Manager"), steps: [
            TutorialStep(anchor: .modelManager, title: String(localized: "Kinds of models"),
                         body: String(localized: "The H3 models that make videos, image models, LoRAs, RefMods and upscaling models each have their own tab above."),
                         reveal: .modelManager, arrowEdge: .bottom),
            TutorialStep(anchor: .modelManager, title: String(localized: "Adding models"),
                         body: String(localized: "Add an H3 model with Download and Add…, or register a GGUF file or folder you already have. Install upscaling models (SwiftVR, SeedVR2) to choose them when enlarging videos and images."),
                         reveal: .modelManager, arrowEdge: .bottom),
        ])
    }

    // MARK: New Features

    static var images: Tutorial {
        Tutorial(id: "images-0.10", title: String(localized: "Making and Editing Still Images"), steps: [
            TutorialStep(anchor: .kind, title: String(localized: "New: still images"),
                         body: String(localized: "Choose \"Image\" here to make still images. You can also change your own or generated pictures with an instruction.")),
            TutorialStep(anchor: .imageModel, title: String(localized: "Choose or install an image model"),
                         body: String(localized: "Still images use an image model. If you don't have one yet, download it from this menu (MiniMax H3 Image or P-H3-Image)."),
                         reveal: .imageSide),
            TutorialStep(anchor: .imageSize, title: String(localized: "Shape, size and count"),
                         body: String(localized: "Choose the shape, the size and how many to make. P-H3-Image does best at \"Extra Large\" (about 8 megapixels)."),
                         reveal: .imageSide),
            TutorialStep(anchor: .editReferences, title: String(localized: "Edit a picture"),
                         body: String(localized: "Add the picture to change as a reference, write what to change and what to keep, and generate. Example: Edit <Picture 1>. Replace the cup with a small bird. Keep everything else."),
                         reveal: .imageSide),
            TutorialStep(anchor: .imageActions, title: String(localized: "Use a finished picture"),
                         body: String(localized: "On a finished picture, \"Edit This Image\" changes it further, \"Enlarge…\" makes a larger copy, and \"Make a Video from This Image\" sets up a video that starts from it."),
                         arrowEdge: .bottom),
        ])
    }

    static var previews: Tutorial {
        Tutorial(id: "previews-0.10", title: String(localized: "Using the Preview"), steps: [
            TutorialStep(anchor: .preview, title: String(localized: "New: zooming pictures"),
                         body: String(localized: "Pictures now zoom like videos: pinch or use the mouse wheel, drag to move, double-click for the original size. Space plays or pauses a video (except while you type a prompt)."),
                         arrowEdge: .bottom),
            TutorialStep(anchor: .preview, title: String(localized: "New: image progress previews"),
                         body: String(localized: "While an image is being made, what it is turning into appears here after each step, so you can stop early if it isn't what you wanted. Turn it off under Generation in General Settings."),
                         arrowEdge: .bottom),
        ])
    }

    static var upscale: Tutorial {
        Tutorial(id: "image-upscale", title: String(localized: "Enlarging Images"), steps: [
            TutorialStep(anchor: .upscaleButton, title: String(localized: "New: enlarging images"),
                         body: String(localized: "Enlarge… on a finished picture makes a larger copy and adds it to the project as a new picture; the original stays as it is. In the project's list of pictures it is in the More menu."),
                         arrowEdge: .bottom),
            TutorialStep(anchor: .upscaleButton, title: String(localized: "Redraw or just enlarge"),
                         body: String(localized: "Redraw with the image model adds fine detail, but faces and patterns may change a little (strength: Gentle, Standard or Strong). To keep the picture as it is, choose one of the video enlargers, such as Real-ESRGAN or SwiftVR."),
                         arrowEdge: .bottom),
        ])
    }

    /// For people who used an earlier version: the API now starts off.
    static var apiOff: Tutorial {
        Tutorial(id: "api-off-0.10", title: String(localized: "About the API"), steps: [
            TutorialStep(anchor: nil, title: String(localized: "The API now starts off"),
                         body: String(localized: "From this version the HTTP API is on only when you turn it on. To use it from scripts, turn on \"Use the API\" in the API tab of General Settings (the app menu's \"General Settings…\", ⌥⌘,). Once on, it stays on at the next launch.")),
        ])
    }
}

@MainActor
final class TutorialController: ObservableObject {
    @Published private(set) var tutorial: Tutorial?
    @Published private(set) var index = 0
    /// Anchors now on screen.
    @Published private(set) var visible: Set<TutorialAnchor> = []
    /// Anchors whose bubble was closed from outside during this step; the
    /// step goes on in the card instead.
    @Published private var closed: Set<TutorialAnchor> = []
    /// Bumped when a step wants the folded panel opened (ContentView).
    @Published private(set) var expandComposerRequest = 0
    private var queue: [Tutorial] = []
    /// First-use tours offered before the launch's tours were sorted out
    /// (startPendingIfAny), to offer again then.
    private var deferredOffers: [TutorialAnchor] = []
    /// Opens what a step shows (ContentView).
    var reveal: (TutorialReveal) -> Void = { _ in }
    /// A tour ended: puts the panel back on the side it was on before the
    /// tour's steps switched it (ContentView).
    var restore: () -> Void = {}

    private static let seenKey = "H3MacPi.tutorialsSeen"
    /// General Settings > Tutorials: whether tours of new features start by
    /// themselves at launch (on by default). The basics for a new user and
    /// the API notice are not new-feature tours.
    nonisolated static let showsNewFeatureToursKey = "H3MacPi.showNewFeatureTutorials"
    nonisolated static var showsNewFeatureTours: Bool {
        UserDefaults.standard.object(forKey: showsNewFeatureToursKey) as? Bool ?? true
    }
    /// General Settings > Tutorials: whether the basics and the first-use tours
    /// start by themselves (on by default).
    nonisolated static let showsFirstUseToursKey = "H3MacPi.showFirstUseTutorials"
    nonisolated static var showsFirstUseTours: Bool {
        UserDefaults.standard.object(forKey: showsFirstUseToursKey) as? Bool ?? true
    }
    /// Only the first window starts tours by itself.
    private static var autoStarted = false
    /// The panel's controls: a step at one of them unfolds the panel.
    private static let composerAnchors: Set<TutorialAnchor> = [
        .kind, .prompt, .generate, .imageModel, .imageSize, .editReferences,
        .imageInput, .continuation, .lipSync,
    ]

    var step: TutorialStep? {
        guard let tutorial, tutorial.steps.indices.contains(index) else { return nil }
        return tutorial.steps[index]
    }

    /// The anchor the bubble is attached to now; nil while no tour runs or
    /// the step's control is not on screen (the window's card shows it).
    var presentedAnchor: TutorialAnchor? {
        guard let anchor = step?.anchor, visible.contains(anchor), !closed.contains(anchor) else { return nil }
        return anchor
    }

    var showsCard: Bool { tutorial != nil && presentedAnchor == nil }

    func register(_ anchor: TutorialAnchor) {
        visible.insert(anchor)
        offerFirstUse(at: anchor)
    }
    func unregister(_ anchor: TutorialAnchor) { visible.remove(anchor) }
    func closedFromOutside(_ anchor: TutorialAnchor) { closed.insert(anchor) }

    /// From the Help menu: this tour now, whatever was shown before.
    func show(_ tutorial: Tutorial) {
        queue = []
        begin(tutorial)
    }

    /// At a window's first appearance: the tours this user has not seen.
    /// A new user (no model and no project yet) gets the basics and the
    /// image tour; someone updating from an earlier version only what is
    /// new to them.
    func startPendingIfAny(isNewUser: Bool) {
        guard !Self.autoStarted, tutorial == nil else { return }
        Self.autoStarted = true
        let defaults = UserDefaults.standard
        var seen = Set(defaults.stringArray(forKey: Self.seenKey) ?? [])
        let firstTime = defaults.object(forKey: Self.seenKey) == nil
        if firstTime && !isNewUser {
            // They know the basics and the features of the versions they
            // used already.
            seen.insert(Tutorials.basics.id)
            seen.formUnion(Tutorials.firstUse.map(\.id))
        }
        // Someone updating hears first that their scripts need the API on.
        var pending: [Tutorial] = []
        // General Settings > Tutorials can keep either kind from starting by
        // itself; those stay unseen, so turning it back on shows them.
        if Self.showsFirstUseTours {
            pending.append(Tutorials.basics)
        }
        if Self.showsNewFeatureTours {
            pending += [Tutorials.images, Tutorials.upscale, Tutorials.previews]
        }
        // (Not if they have turned it on already.)
        if isNewUser || APIHost.shared.isEnabled {
            seen.insert(Tutorials.apiOff.id)
        } else {
            pending.insert(Tutorials.apiOff, at: 0)
        }
        defaults.set(Array(seen), forKey: Self.seenKey)
        queue = pending.filter { !seen.contains($0.id) }
        // Then what was on screen from the start (a project's video, say).
        let deferred = deferredOffers
        deferredOffers = []
        if !queue.isEmpty { begin(queue.removeFirst()) }
        for anchor in deferred where visible.contains(anchor) { offerFirstUse(at: anchor) }
    }

    /// A control of a feature came on screen: its first-use tour, once, now
    /// or after the tour that is running.
    private func offerFirstUse(at anchor: TutorialAnchor) {
        guard let tour = Tutorials.firstUse(for: anchor), Self.showsFirstUseTours,
              !hasSeen(tour.id), tutorial?.id != tour.id, !queue.contains(where: { $0.id == tour.id })
        else { return }
        guard Self.autoStarted else {
            if !deferredOffers.contains(anchor) { deferredOffers.append(anchor) }
            return
        }
        guard tutorial == nil else {
            queue.append(tour)
            return
        }
        // Let the control settle (a sheet sliding in) before the bubble.
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !hasSeen(tour.id), visible.contains(anchor) else { return }
            if tutorial == nil {
                begin(tour)
            } else if tutorial?.id != tour.id, !queue.contains(where: { $0.id == tour.id }) {
                queue.append(tour)
            }
        }
    }

    func next() {
        guard let tutorial else { return }
        if index + 1 < tutorial.steps.count {
            index += 1
            prepareStep()
        } else {
            finish()
        }
    }

    func back() {
        guard index > 0 else { return }
        index -= 1
        prepareStep()
    }

    /// Skip: this tour and the ones queued after it.
    func skip() {
        for pending in queue { markSeen(pending.id) }
        queue = []
        tutorial = nil
        restore()
    }

    private func finish() {
        tutorial = nil
        restore()
        // A first-use tour waits for its control: one whose control has
        // gone again is offered the next time it comes back.
        while let following = queue.first {
            queue.removeFirst()
            if Tutorials.firstUse.contains(where: { $0.id == following.id }),
               let anchor = following.steps.first?.anchor, !visible.contains(anchor) {
                continue
            }
            // Let the last bubble close before the next tour's opens.
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 400_000_000)
                begin(following)
            }
            return
        }
    }

    private func begin(_ tutorial: Tutorial) {
        markSeen(tutorial.id)
        self.tutorial = tutorial
        index = 0
        prepareStep()
    }

    private func prepareStep() {
        closed = []
        guard let step else { return }
        if let what = step.reveal { reveal(what) }
        if let anchor = step.anchor, Self.composerAnchors.contains(anchor) {
            expandComposerRequest += 1
        }
    }

    private func hasSeen(_ id: String) -> Bool {
 (UserDefaults.standard.stringArray(forKey: Self.seenKey) ?? []).contains(id)
    }

    private func markSeen(_ id: String) {
        var seen = Set(UserDefaults.standard.stringArray(forKey: Self.seenKey) ?? [])
        seen.insert(id)
        UserDefaults.standard.set(Array(seen), forKey: Self.seenKey)
    }
}

/// The bubble's content: what the step is about, where it is in the tour,
/// and Skip / Back / Next (Done on the last step).
struct TutorialBubble: View {
    @ObservedObject var controller: TutorialController

    var body: some View {
        if let tutorial = controller.tutorial, let step = controller.step {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Image(systemName: "lightbulb.fill").foregroundStyle(.yellow)
                    Text(step.title).font(.headline)
                    Spacer(minLength: 8)
                    Text("\(controller.index + 1)/\(tutorial.steps.count)")
                        .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
                Text(step.body)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                HStack {
                    Button("Skip") { controller.skip() }
                        .help("Closes this tutorial. You can see it again any time from Tutorials in the Help menu")
                    Spacer()
                    if controller.index > 0 {
                        Button("Back") { controller.back() }
                    }
                    Button(controller.index + 1 < tutorial.steps.count ? String(localized: "Next") : String(localized: "Done")) {
                        controller.next()
                    }
                    .keyboardShortcut(.defaultAction)
                }
                .controlSize(.small)
            }
            .padding(14)
            .frame(width: 340)
        }
    }
}

private struct TutorialAnchorModifier: ViewModifier {
    @ObservedObject var controller: TutorialController
    let anchor: TutorialAnchor

    func body(content: Content) -> some View {
        content
            .onAppear { controller.register(anchor) }
            .onDisappear { controller.unregister(anchor) }
            .popover(isPresented: Binding(
                get: { controller.presentedAnchor == anchor },
                // Closed from outside (a click elsewhere): the tour waits
                // in the card at the top of the window instead of vanishing.
                set: { shown in if !shown && controller.presentedAnchor == anchor { controller.closedFromOutside(anchor) } }),
                     arrowEdge: controller.step?.arrowEdge ?? .top) {
                TutorialBubble(controller: controller)
            }
    }
}

extension View {
    /// Lets tutorial steps point at this view while it is on screen.
    func tutorialAnchor(_ anchor: TutorialAnchor, _ controller: TutorialController) -> some View {
        modifier(TutorialAnchorModifier(controller: controller, anchor: anchor))
    }
}

/// A step whose control is not on screen, at the top of the window.
struct TutorialCard: View {
    @ObservedObject var controller: TutorialController

    var body: some View {
        if controller.showsCard {
            TutorialBubble(controller: controller)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.secondary.opacity(0.25)))
                .shadow(radius: 8, y: 2)
                .padding(.top, 12)
        }
    }
}
