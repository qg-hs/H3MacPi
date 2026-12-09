import SwiftUI
import StudioCore

/// H3: a clip plan (5): the story, the settings, the common prompt, the
/// clips, their length, the storyboard file and the chain through H3MacPi.
struct ClipProjectEditor: View {
    @EnvironmentObject var model: AppModel
    let id: UUID
    @State private var confirming = false

    private func field<T>(_ keyPath: WritableKeyPath<ClipProject, T>, staleAll: Bool = false) -> Binding<T> {
        Binding(get: { model.clipProject(id)![keyPath: keyPath] },
                set: { value in
                    guard var project = model.clipProject(id) else { return }
                    project[keyPath: keyPath] = value
                    if staleAll { for index in project.clips.indices { project.clips[index].stale = true } }
                    model.updateClip(project)
                })
    }

    private func clipField<T>(_ clipID: UUID, _ keyPath: WritableKeyPath<ClipSpec, T>) -> Binding<T> {
        Binding(get: { model.clipProject(id)?.clips.first { $0.id == clipID }?[keyPath: keyPath]
                        ?? ClipSpec()[keyPath: keyPath] },
                set: { value in
                    guard var project = model.clipProject(id),
                          let index = project.clips.firstIndex(where: { $0.id == clipID }) else { return }
                    project.clips[index][keyPath: keyPath] = value
                    project.clips[index].stale = true
                    project.markStale(after: index)
                    model.updateClip(project)
                })
    }

    private func move(_ clipID: UUID, by offset: Int) {
        guard var project = model.clipProject(id), let index = project.clips.firstIndex(where: { $0.id == clipID }) else { return }
        let target = index + offset
        guard project.clips.indices.contains(target) else { return }
        project.clips.swapAt(index, target)
        project.clips[0].connection = .continuation
        for clip in project.clips.indices { project.clips[clip].stale = true }
        model.updateClip(project)
    }

    var body: some View {
        let project = model.clipProject(id)!
        let planning = model.planningProject == id
        let busy = model.generatingItem == id
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                TextField("Title", text: field(\.title)).font(.title3)
                Text("Story (original)").font(.headline)
                TextEditor(text: field(\.story)).frame(minHeight: 70).border(.quaternary)
                HStack {
                    Stepper("Target length: \(project.targetSeconds) s", value: field(\.targetSeconds), in: 5...90)
                    Button(planning ? "Writing…" : (project.clips.isEmpty ? "Make a plan" : "Make the plan again")) {
                        model.planClips(id)
                    }
                    .disabled(planning || project.story.isEmpty || model.planningProject != nil || model.busyItem != nil)
                    if planning {
                        ProgressView().controlSize(.small)
                        Text(model.progress).font(.caption).foregroundStyle(.secondary)
                        Button("Cancel") { model.cancelWriting() }
                    }
                    Spacer()
                    Text("Writer: \(model.writerDescription)").font(.caption).foregroundStyle(.secondary)
                }
                if let summary = project.summaryJa, !summary.isEmpty { Text(summary).font(.callout) }
                if let raw = project.lastRawReply {
                    DisclosureGroup("Reply that could not be read (as it came)") {
                        Text(raw).font(.system(.caption2, design: .monospaced)).textSelection(.enabled)
                    }.font(.caption)
                }

                Text("Settings").font(.headline)
                Grid(alignment: .leading) {
                    GridRow { Text("Style"); TextField("", text: field(\.bible.style, staleAll: true)) }
                    GridRow {
                        Text("Characters").bold()
                        VStack(alignment: .leading, spacing: 2) {
                            TextField("", text: field(\.bible.characters, staleAll: true))
                            Text("Check that the traits the story gives each character (an animal head, a mask, colors, numbers) are kept")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    GridRow { Text("Setting"); TextField("", text: field(\.bible.setting, staleAll: true)) }
                    GridRow { Text("Sound"); TextField("", text: field(\.bible.sound, staleAll: true)) }
                }.font(.callout)
                HStack {
                    Text("Common prompt (goes in front of every clip: the style and how the characters look only)").font(.headline)
                    Spacer()
                    Button("Rebuild from settings") {
                        guard var current = model.clipProject(id) else { return }
                        current.commonPrompt = ClipPlanner.assembleCommon(current.bible)
                        for index in current.clips.indices { current.clips[index].stale = true }
                        model.updateClip(current)
                    }.font(.caption)
                }
                ForEach(ClipPlanner.commonWarnings(project.commonPrompt, setting: project.bible.setting), id: \.self) { warning in
                    Text(warning == "action_in_common" ? "The common prompt has motion or camera words. Put motion in each clip"
                                                       : "The common prompt has place words. Put the place in each clip")
                        .font(.caption).foregroundStyle(.orange)
                }
                TextEditor(text: field(\.commonPrompt, staleAll: true)).frame(minHeight: 60).border(.quaternary)
                    .font(.system(.body, design: .monospaced))

                HStack {
                    Text("Clips").font(.headline)
                    Spacer()
                    Text(String(format: "Total %d frames ≈ %.1f s (target %d s)", ClipMath.totalFrames(project.clips),
                                ClipMath.totalSeconds(project.clips), project.targetSeconds))
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Add a clip") {
                        guard var current = model.clipProject(id) else { return }
                        current.clips.append(ClipSpec(title: "Clip \(current.clips.count + 1)"))
                        model.updateClip(current)
                    }
                }
                ForEach(Array(project.clips.enumerated()), id: \.element.id) { index, clip in
                    ClipRow(projectID: id, clip: clip, index: index, sentPrompt: project.sentPrompt(for: clip),
                            field: { clipField(clip.id, $0) }, moveUp: { move(clip.id, by: -1) },
                            moveDown: { move(clip.id, by: 1) },
                            remove: {
                                guard var current = model.clipProject(id) else { return }
                                current.clips.removeAll { $0.id == clip.id }
                                if !current.clips.isEmpty { current.clips[0].connection = .continuation }
                                model.updateClip(current)
                            })
                }

                Divider()
                HStack {
                    Text("Generate in H3MacPi").font(.headline)
                    Spacer()
                    Button("Check again") { Task { await model.refreshH3() } }
                }
                HStack {
                    Picker("Generation text encoder", selection: field(\.targetEncoder)) {
                        ForEach(TargetEncoder.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.frame(width: 340)
                    TextField("Size", text: Binding(
                        get: { (model.clipProject(id)?.profile ?? .standard).sizeProfile },
                        set: { value in
                            guard var current = model.clipProject(id) else { return }
                            var profile = current.profile ?? .standard
                            profile.sizeProfile = value
                            current.profile = profile
                            model.updateClip(current)
                        })).frame(width: 160)
                    Stepper("Steps \((project.profile ?? .standard).steps)", value: Binding(
                        get: { (model.clipProject(id)?.profile ?? .standard).steps },
                        set: { value in
                            guard var current = model.clipProject(id) else { return }
                            var profile = current.profile ?? .standard
                            profile.steps = value
                            current.profile = profile
                            model.updateClip(current)
                        }), in: 2...40)
                }
                let problems = model.clipProblems(project)
                ForEach(problems, id: \.self) { Text("• " + $0).font(.caption).foregroundStyle(.orange) }
                HStack {
                    Button("Put into H3MacPi's form") { model.sendToH3Form(model.formBody(project)) }
                        .disabled(project.clips.isEmpty || busy)
                        .help("Replaces the form in H3MacPi's open window with this custom clip. Does not start generating (when H3MacPi has /api/draft)")
                    Button("Export as storyboard…") { model.exportStoryboard(id) }
                        .help("H3MacPi's custom clip screen can read it (nothing starts generating)")
                        .disabled(project.clips.isEmpty)
                    if project.targetEncoder == .standard {
                        Button(busy ? "Generating…" : "Generate the chain…") { confirming = true }
                            .disabled(busy || model.generatingItem != nil || !problems.isEmpty)
                    } else {
                        Button(busy ? "Generating…" : "Generate each clip as a separate video") { model.generateClips(id, independently: true) }
                            .disabled(busy || model.generatingItem != nil || project.clips.isEmpty)
                            .help("A light encoder cannot be used for chained generation, so each clip becomes a separate video with no join or continuation")
                    }
                    if busy {
                        ProgressView().controlSize(.small)
                        Text(model.generationProgress).font(.caption).foregroundStyle(.secondary)
                        Button("Cancel") { model.cancelGeneration() }
                    }
                }
                .sheet(isPresented: $confirming) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Generate the chain in H3MacPi").font(.headline)
                        Text("Switches H3MacPi's window to the project \"\(model.projectPath)\". Stops the local LLM. Total about \(String(format: "%.1f", ClipMath.totalSeconds(project.clips))) s.")
                            .font(.callout)
                        ScrollView {
                            Text(model.clipPreviewBody(project)).font(.system(.caption, design: .monospaced))
                                .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        }.frame(height: 240).border(.quaternary)
                        HStack {
                            Spacer()
                            Button("Cancel") { confirming = false }.keyboardShortcut(.cancelAction)
                            Button("Generate") { confirming = false; model.generateClips(id, independently: false) }
                                .keyboardShortcut(.defaultAction)
                        }
                    }.padding().frame(width: 640)
                }
                ForEach(project.jobs ?? []) { job in
                    HStack(alignment: .top) {
                        Text(job.createdAt.formatted(date: .omitted, time: .shortened)).font(.caption)
                        Text(job.state.rawValue).font(.caption).foregroundStyle(job.state == .completed ? .green : .orange)
                        if let result = job.result {
                            Text(result.file).font(.caption).textSelection(.enabled)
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
            .padding()
        }
    }
}

struct ClipRow: View {
    @EnvironmentObject var model: AppModel
    let projectID: UUID
    let clip: ClipSpec
    let index: Int
    let sentPrompt: String
    let field: (WritableKeyPath<ClipSpec, String>) -> Binding<String>
    let moveUp: () -> Void
    let moveDown: () -> Void
    let remove: () -> Void
    @State private var showSent = false

    init(projectID: UUID, clip: ClipSpec, index: Int, sentPrompt: String,
         field: @escaping (WritableKeyPath<ClipSpec, String>) -> Binding<String>,
         moveUp: @escaping () -> Void, moveDown: @escaping () -> Void, remove: @escaping () -> Void) {
        self.projectID = projectID
        self.clip = clip
        self.index = index
        self.sentPrompt = sentPrompt
        self.field = field
        self.moveUp = moveUp
        self.moveDown = moveDown
        self.remove = remove
    }

    private func update(_ change: (inout ClipSpec) -> Void) {
        guard var project = model.clipProject(projectID),
              let position = project.clips.firstIndex(where: { $0.id == clip.id }) else { return }
        change(&project.clips[position])
        project.clips[position].stale = true
        project.markStale(after: position)
        model.updateClip(project)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(index + 1)").font(.headline)
                TextField("Title", text: field(\.title)).frame(width: 200)
                Stepper("\(clip.seconds) s", value: Binding(get: { clip.seconds }, set: { value in update { $0.seconds = value } }),
                        in: 3...15).frame(width: 110)
                if index > 0 {
                    Picker("", selection: Binding(get: { clip.connection }, set: { value in update { $0.connection = value } })) {
                        Text("Continuation").tag(ClipConnection.continuation)
                        Text("Cut").tag(ClipConnection.cut)
                    }.pickerStyle(.segmented).frame(width: 130)
                }
                if clip.stale { Text("Changed").font(.caption2).foregroundStyle(.orange) }
                Spacer()
                Button { moveUp() } label: { Image(systemName: "arrow.up") }.disabled(index == 0)
                Button { moveDown() } label: { Image(systemName: "arrow.down") }
                Button { remove() } label: { Image(systemName: "trash") }
            }
            if index > 0 && clip.connection == .cut {
                HStack {
                    Text("First picture:").font(.caption)
                    Text(clip.firstFramePath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Unresolved (choose one)")
                        .font(.caption).foregroundStyle(clip.firstFramePath == nil ? .orange : .primary)
                    Button("Choose a picture…") { model.chooseFirstFrame(projectID, clip: clip.id) }.font(.caption)
                }
            }
            TextEditor(text: field(\.prompt)).frame(minHeight: 44).border(.quaternary)
                .font(.system(.callout, design: .monospaced))
            DisclosureGroup("The prompt H3MacPi reads (common + this clip)", isExpanded: $showSent) {
                Text(sentPrompt).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.font(.caption)
        }
        .padding(8)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
    }
}
