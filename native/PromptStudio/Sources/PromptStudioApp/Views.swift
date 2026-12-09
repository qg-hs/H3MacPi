import AppKit
import SharedModels
import StudioCore
import SwiftUI

@main
struct PromptStudioApp: App {
    @StateObject private var model = AppModel()

    init() {
        // The interface defaults to Simplified Chinese; the choice is kept
        // for the next launch. This must run before any localized string.
        StudioLanguage.applyAtLaunch()
        // Run from `swift run` as a regular app with a window and a menu.
        NSApplication.shared.setActivationPolicy(.regular)
        DispatchQueue.main.async { NSApplication.shared.activate(ignoringOtherApps: true) }
    }

    var body: some Scene {
        WindowGroup("H3 Prompt Studio") {
            ContentView().environmentObject(model)
                .frame(minWidth: 900, minHeight: 600)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    model.stopWorker()
                }
        }
        Settings {
            SettingsView().environmentObject(model).frame(width: 640, height: 520)
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                Picker("", selection: $model.sidebarMode) {
                    Text("Prompts").tag(0)
                    Text("Clip plans").tag(1)
                }.pickerStyle(.segmented).padding(8)
                if model.sidebarMode == 0 {
                    List(selection: $model.selection) {
                        ForEach(model.items) { item in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title.isEmpty ? "Untitled" : item.title).lineLimit(1)
                                Text(item.original.isEmpty ? "(no request)" : item.original)
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .tag(item.id)
                            .contextMenu { Button("Move to Trash") { model.delete(item.id) } }
                        }
                    }
                } else {
                    List(selection: $model.clipSelection) {
                        ForEach(model.clipProjects) { project in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(project.title.isEmpty ? "Untitled" : project.title).lineLimit(1)
                                Text("\(project.clips.count) clips · about \(String(format: "%.0f", ClipMath.totalSeconds(project.clips))) s")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            .tag(project.id)
                            .contextMenu { Button("Move to Trash") { model.deleteClip(project.id) } }
                        }
                    }
                }
            }
            .toolbar {
                Button {
                    if model.sidebarMode == 0 { model.newItem() } else { model.newClipProject() }
                } label: { Label("New", systemImage: "plus") }
            }
            .navigationSplitViewColumnWidth(min: 220, ideal: 260)
        } detail: {
            if model.sidebarMode == 1 {
                if let id = model.clipSelection, model.clipProject(id) != nil {
                    ClipProjectEditor(id: id)
                } else {
                    Text("Use the + on the left to create a new clip plan").foregroundStyle(.secondary)
                }
            } else if let id = model.selection, model.binding(for: id) != nil {
                ItemEditor(id: id)
            } else {
                Text("Use the + on the left to create a new prompt").foregroundStyle(.secondary)
            }
        }
        .alert(model.message ?? "", isPresented: Binding(get: { model.message != nil },
                                                          set: { if !$0 { model.message = nil } })) {
            Button("OK") { model.message = nil }
        }
    }
}

struct ItemEditor: View {
    @EnvironmentObject var model: AppModel
    let id: UUID

    private func field<T>(_ keyPath: WritableKeyPath<PromptItem, T>) -> Binding<T> {
        Binding(get: { model.binding(for: id)![keyPath: keyPath] },
                set: { value in
                    guard var item = model.binding(for: id) else { return }
                    item[keyPath: keyPath] = value
                    model.update(item)
                })
    }

    var body: some View {
        let item = model.binding(for: id)!
        let busy = model.busyItem == id
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if model.readOnly.contains(id) {
                    Label("This file is in a newer version of the app's format. It is shown only and will not be saved.", systemImage: "lock")
                        .foregroundStyle(.orange)
                }
                TextField("Title", text: field(\.title)).font(.title3)
                HStack {
                    Picker("Kind", selection: field(\.kind)) {
                        Text("Video").tag(GenerationKind.video)
                        Text("Image").tag(GenerationKind.image)
                    }.frame(width: 160)
                    if item.kind == .video {
                        Picker("Start", selection: field(\.mode)) {
                            Text("From text").tag(VideoMode.t2va)
                            Text("From the first picture").tag(VideoMode.i2va)
                            Text("First and last pictures").tag(VideoMode.fl2va)
                        }.frame(width: 240)
                        Stepper("Length: \(item.seconds) s", value: field(\.seconds), in: 3...15)
                    }
                }
                HStack {
                    Picker("Level", selection: field(\.level)) {
                        Text("Original").tag(EnhanceLevel.original)
                        Text("Translate only").tag(EnhanceLevel.translateOnly)
                        Text("Minimal").tag(EnhanceLevel.minimal)
                        Text("Standard").tag(EnhanceLevel.standard)
                        Text("Creative").tag(EnhanceLevel.creative)
                    }.frame(width: 260)
                    Picker("Generation text encoder", selection: field(\.targetEncoder)) {
                        ForEach(TargetEncoder.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.frame(width: 340)
                }
                Text("Request (the original; unchanged by enhancement)").font(.headline)
                TextEditor(text: field(\.original))
                    .font(.body).frame(minHeight: 70).border(.quaternary)
                HStack {
                    Button(busy ? "Writing…" : "Create drafts") { model.enhance(id) }
                        .disabled(busy || model.busyItem != nil || item.original.isEmpty || model.readOnly.contains(id))
                        .keyboardShortcut(.return, modifiers: .command)
                    if busy {
                        ProgressView().controlSize(.small)
                        Text(model.progress).font(.caption).foregroundStyle(.secondary)
                        Button("Cancel") { model.cancelWriting() }
                    }
                    Spacer()
                    Text("Writer: \(model.writerDescription)").font(.caption).foregroundStyle(.secondary)
                    if model.workerRunning {
                        Button("Stop the local LLM") { model.stopWorker() }
                            .help("Frees memory, before generating in H3MacPi")
                    }
                }
                if !item.candidates.isEmpty {
                    Text("Drafts").font(.headline)
                    ForEach(item.candidates) { candidate in
                        CandidateView(candidate: candidate, accepted: item.accepted?.fromCandidate == candidate.id) {
                            model.accept(candidate, in: id)
                        }
                    }
                }
                AcceptedView(id: id)
            }
            .padding()
        }
    }
}

struct CandidateView: View {
    let candidate: PromptCandidate
    let accepted: Bool
    let accept: () -> Void
    @State private var showRaw = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(candidate.createdAt.formatted(date: .omitted, time: .standard)).font(.caption)
                Text(candidate.level.rawValue).font(.caption).padding(.horizontal, 4)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 3))
                if let writer = candidate.writer {
                    Text("\(writer.model)").font(.caption).foregroundStyle(.secondary)
                }
                if let seconds = candidate.seconds {
                    Text(String(format: "%.1f s", seconds)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if candidate.failedChecks.isEmpty && candidate.isUsable {
                    Label("Checks passed", systemImage: "checkmark.circle").foregroundStyle(.green).font(.caption)
                } else if !candidate.failedChecks.isEmpty {
                    Label(candidate.failedChecks.joined(separator: ", "), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange).font(.caption).lineLimit(2)
                }
                Button(accepted ? "Accepted" : "Accept") { accept() }
                    .disabled(!candidate.isUsable || accepted)
            }
            if let error = candidate.error { Text(error).foregroundStyle(.red).font(.callout) }
            if let summary = candidate.fields?.summaryJa, !summary.isEmpty {
                Text(summary).font(.callout)
            }
            if let text = candidate.text {
                Text(text).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    .padding(6).frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 4))
            }
            if let raw = candidate.rawReply {
                DisclosureGroup("Writer's reply (as it came)", isExpanded: $showRaw) {
                    Text(raw).font(.system(.caption2, design: .monospaced)).textSelection(.enabled)
                }.font(.caption)
            }
        }
        .padding(8)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(accepted ? Color.accentColor : Color.secondary.opacity(0.3)))
    }
}

struct AcceptedView: View {
    @EnvironmentObject var model: AppModel
    let id: UUID

    var body: some View {
        let item = model.binding(for: id)!
        VStack(alignment: .leading, spacing: 8) {
            Text("Accepted version (you can edit it)").font(.headline)
            if item.accepted == nil {
                Text("Press Accept on a draft to put it here.").foregroundStyle(.secondary)
            } else {
                TextEditor(text: Binding(
                    get: { model.binding(for: id)?.accepted?.text ?? "" },
                    set: { text in
                        guard var current = model.binding(for: id), current.accepted != nil else { return }
                        current.accepted!.text = text
                        current.accepted!.editedByUser = true
                        model.update(current)
                    }))
                .font(.system(.body, design: .monospaced)).frame(minHeight: 140).border(.quaternary)
                if item.accepted?.editedByUser == true {
                    Text("Edited by hand.").font(.caption).foregroundStyle(.secondary)
                }
                Text("Version to send (for \(item.targetEncoder.rawValue))").font(.headline)
                if let note = item.renderNote { Text(note).font(.caption).foregroundStyle(.orange) }
                Text(item.rendered ?? "").font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    .padding(6).frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 4))
                HStack {
                    Button("Copy the version to send") { model.copyRendered(id) }
                    Button("Export JSON…") { model.export(id) }
                    Spacer()
                }
                GenerateView(id: id)
            }
        }
    }
}

/// H2: one generation through H3MacPi's API.
struct GenerateView: View {
    @EnvironmentObject var model: AppModel
    let id: UUID
    @State private var confirming = false

    private func profile<T>(_ keyPath: WritableKeyPath<GenerationProfile, T>) -> Binding<T> {
        Binding(get: { model.profile(for: model.binding(for: id)!)[keyPath: keyPath] },
                set: { value in
                    guard var item = model.binding(for: id) else { return }
                    var profile = model.profile(for: item)
                    profile[keyPath: keyPath] = value
                    item.profile = profile
                    model.update(item)
                })
    }

    var body: some View {
        let item = model.binding(for: id)!
        let busy = model.generatingItem == id
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            HStack {
                Text("Generate in H3MacPi").font(.headline)
                Spacer()
                if let environment = model.h3Environment {
                    Text("Video model: \(environment.videoModel?.name ?? "none") · Image model: \(environment.imageModel?.name ?? "none")")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                } else {
                    Text(model.h3Problem ?? "Not checked").font(.caption).foregroundStyle(.orange).lineLimit(2)
                }
                Button("Check again") { Task { await model.refreshH3() } }
            }
            HStack {
                if item.kind == .video {
                    TextField("Size (size_profile)", text: profile(\.sizeProfile)).frame(width: 220)
                    Stepper("Steps \(model.profile(for: item).steps)", value: profile(\.steps), in: 2...40)
                } else {
                    TextField("Image size (image_size)", text: profile(\.imageSize)).frame(width: 220)
                }
                Toggle("Fix the seed", isOn: Binding(
                    get: { model.profile(for: item).seed != nil },
                    set: { fixed in
                        guard var current = model.binding(for: id) else { return }
                        var profile = model.profile(for: current)
                        profile.seed = fixed ? 20261201 : nil
                        current.profile = profile
                        model.update(current)
                    }))
                if model.profile(for: item).seed != nil {
                    TextField("Seed", value: profile(\.seed), format: .number).frame(width: 140)
                }
            }
            let problems = model.sendProblems(item)
            ForEach(problems, id: \.self) { Text("• " + $0).font(.caption).foregroundStyle(.orange) }
            HStack {
                Button(busy ? "Generating…" : "Review and generate…") { confirming = true }
                    .disabled(busy || model.generatingItem != nil || !problems.isEmpty || item.accepted == nil)
                Button("Put into H3MacPi's form") { model.sendToH3Form(model.formBody(item)) }
                    .disabled(busy || item.accepted == nil || item.kind != .video)
                    .help("Replaces the form in H3MacPi's open window with this content. Does not start generating (when H3MacPi has /api/draft)")
                if busy {
                    ProgressView().controlSize(.small)
                    Text(model.generationProgress).font(.caption).foregroundStyle(.secondary)
                    Button("Cancel") { model.cancelGeneration() }
                }
            }
            .sheet(isPresented: $confirming) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Generate in H3MacPi").font(.headline)
                    Text("Switches H3MacPi's window to the project \"\(model.projectPath)\" (creating it if needed). Stops the local LLM to free memory.")
                        .font(.callout)
                    Text("What will be sent (the seed is chosen at send time; here it is \(model.profile(for: item).seed.map(String.init) ?? "0 (placeholder)"))")
                        .font(.caption)
                    ScrollView {
                        Text(model.previewBody(item)).font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(height: 200).border(.quaternary)
                    HStack {
                        Spacer()
                        Button("Cancel") { confirming = false }.keyboardShortcut(.cancelAction)
                        Button("Generate") { confirming = false; model.generate(id) }.keyboardShortcut(.defaultAction)
                    }
                }.padding().frame(width: 620)
            }
            ForEach(item.jobs ?? []) { job in
                HStack(alignment: .top) {
                    Text(job.createdAt.formatted(date: .omitted, time: .shortened)).font(.caption)
                    Text(job.state.rawValue).font(.caption)
                        .foregroundStyle(job.state == .completed ? .green : .orange)
                    if let result = job.result {
                        Text(result.file).font(.caption).textSelection(.enabled)
                        if let seconds = result.generationSeconds { Text(String(format: "%.0f s", seconds)).font(.caption) }
                        Button("Show in Finder") { model.reveal(result.path) }.font(.caption)
                    } else if let message = job.message {
                        Text(message).font(.caption).foregroundStyle(.secondary)
                    }
                    if job.canReconnect {
                        Button("Reconnect") { model.reconnect(job, for: id) }.font(.caption)
                            .disabled(model.generatingItem != nil)
                            .help("Finds this generation in H3MacPi and follows it to the end (it is not sent again)")
                    }
                }
            }
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @AppStorage(StudioLanguage.defaultsKey) private var language = StudioLanguage.simplifiedChinese.rawValue
    @State private var serverKey = ""
    @State private var showsRestartNotice = false

    var body: some View {
        Form {
            Section("Language") {
                Picker("Language", selection: $language) {
                    ForEach(StudioLanguage.allCases) { language in
                        Text(language.label).tag(language.rawValue)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Text("The interface defaults to Simplified Chinese, whatever the system language is. A different language takes effect after H3 Prompt Studio is restarted.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Writer (LLM)") {
                Picker("Writer", selection: $model.writerKind) {
                    ForEach(WriterKind.allCases) { Text($0.label).tag($0) }
                }
                Slider(value: $model.temperature, in: 0...1.2, step: 0.1) {
                    Text("temperature \(model.temperature, specifier: "%.1f")")
                }
            }
            if model.writerKind == .worker {
                Section("Local") {
                    TextField("Worker (empty: the one bundled with the app)", text: $model.workerPath)
                    Stepper(model.idleStopMinutes == 0 ? "Never stop when idle"
                                                       : "Stop after \(model.idleStopMinutes) minutes idle",
                            value: $model.idleStopMinutes, in: 0...60)
                    Picker("Model", selection: $model.modelDirectory) {
                        Text("None selected").tag("")
                        ForEach(model.sharedModels) { status in
                            Text("\(status.model.label) — \(stateText(status.state)) (\(status.source))")
                                .tag(status.directory.path)
                        }
                    }
                    Text("Uses the weights of H3MacPi's light text encoders read-only. It does not read H3's matrices and downloads nothing extra.")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("Other folders to search (one per line)").font(.caption)
                    TextEditor(text: $model.extraFolders).frame(height: 48)
                    ForEach(model.sharedModels.filter { !$0.isReady }) { status in
                        HStack {
                            Text("\(status.model.label): \(stateText(status.state))").font(.caption)
                            Button("Set up in H3MacPi") { model.showSetupInH3(status.model.id) }.font(.caption)
                        }
                    }
                    Button("Search again") { Task { await model.refreshModels() } }
                }
            }
            Section("H3MacPi") {
                TextField("API port", value: $model.h3Port, format: .number)
                TextField("Folder for the generation project", text: $model.projectDirectory)
                TextField("Name of the generation project", text: $model.projectName)
                Text("H3 Prompt Studio generates only into this project; it does not use your usual project.").font(.caption).foregroundStyle(.secondary)
            }
            if model.writerKind == .openAI {
                Section("OpenAI-compatible server") {
                    TextField("URL", text: $model.serverURL)
                    TextField("Model name", text: $model.serverModel)
                    SecureField("Key (saved in the Keychain)", text: $serverKey)
                        .onSubmit { Keychain.write(model.serverURL + " " + model.serverModel, serverKey) }
                    Toggle("I agree to send the request to this server", isOn: $model.serverConsent)
                    Text("The request and the instructions are sent to this server.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .padding()
        .onChange(of: language) { _, newValue in
            StudioLanguage.set(StudioLanguage(rawValue: newValue) ?? .simplifiedChinese)
            showsRestartNotice = true
        }
        .alert("Restart to Apply the Language", isPresented: $showsRestartNotice) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Quit and reopen H3 Prompt Studio to see the interface in the selected language.")
        }
    }

    func stateText(_ state: SharedModelStatus.State) -> String {
        switch state {
        case .missing: return "Missing"
        case .incomplete(let files): return "Incomplete (\(files.count) files)"
        case .recordMismatch(let reason): return reason
        case .ready: return "Ready"
        }
    }
}
