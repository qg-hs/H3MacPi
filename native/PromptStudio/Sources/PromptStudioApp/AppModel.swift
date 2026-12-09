import AppKit
import Foundation
import H3APIClient
import LLMProviders
import Security
import SharedModels
import StudioCore

/// Which writer the user chose (8, Settings).
enum WriterKind: String, CaseIterable, Identifiable {
    case worker, openAI, mock
    var id: String { rawValue }
    var label: String {
        switch self {
        case .worker: return "Local (Qwen3-VL shared with H3MacPi)"
        case .openAI: return "OpenAI-compatible server"
        case .mock: return "Try-out (canned replies)"
        }
    }
}

/// The OpenAI-compatible server's key, in the Keychain only (9.4).
enum Keychain {
    static let service = "H3 Prompt Studio"

    static func read(_ account: String) -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account,
                                    kSecReturnData as String: true]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func write(_ account: String, _ value: String) {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account]
        SecItemDelete(query as CFDictionary)
        guard !value.isEmpty else { return }
        var add = query
        add[kSecValueData as String] = Data(value.utf8)
        SecItemAdd(add as CFDictionary, nil)
    }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var items: [PromptItem] = []
    @Published var selection: UUID?
    @Published var readOnly: Set<UUID> = []
    @Published var problems: [String] = []
    @Published var busyItem: UUID? { didSet { workerUsageChanged() } }
    @Published var progress: String = ""
    @Published var sharedModels: [SharedModelStatus] = []
    @Published var message: String?

    // Settings (UserDefaults; the server key goes to the Keychain).
    @Published var writerKind: WriterKind { didSet { defaults.set(writerKind.rawValue, forKey: "writerKind"); dropProvider() } }
    @Published var workerPath: String { didSet { defaults.set(workerPath, forKey: "workerPath"); dropProvider() } }
    @Published var modelDirectory: String { didSet { defaults.set(modelDirectory, forKey: "modelDirectory"); dropProvider() } }
    @Published var extraFolders: String { didSet { defaults.set(extraFolders, forKey: "extraFolders") } }
    @Published var serverURL: String { didSet { defaults.set(serverURL, forKey: "serverURL"); dropProvider() } }
    @Published var serverModel: String { didSet { defaults.set(serverModel, forKey: "serverModel"); dropProvider() } }
    @Published var serverConsent: Bool { didSet { defaults.set(serverConsent, forKey: "serverConsent") } }
    @Published var temperature: Double { didSet { defaults.set(temperature, forKey: "temperature") } }
    @Published var h3Port: Int { didSet { defaults.set(h3Port, forKey: "h3Port") } }
    /// The local LLM stops by itself after this many idle minutes (0: never),
    /// giving its memory back (9.2, H6).
    @Published var idleStopMinutes: Int { didSet { defaults.set(idleStopMinutes, forKey: "idleStopMinutes"); workerUsageChanged() } }
    @Published var projectDirectory: String { didSet { defaults.set(projectDirectory, forKey: "projectDirectory") } }
    @Published var projectName: String { didSet { defaults.set(projectName, forKey: "projectName") } }

    // Clip plans (H3)
    @Published var sidebarMode = 0          // 0: prompts, 1: clip plans
    @Published var clipProjects: [ClipProject] = []
    @Published var clipSelection: UUID?
    @Published var planningProject: UUID? { didSet { workerUsageChanged() } }
    let clipStore: ClipStore

    // H3MacPi (H2)
    @Published var h3Environment: H3Environment?
    @Published var h3Problem: String?
    @Published var generatingItem: UUID?
    @Published var generationProgress: String = ""
    /// H3MacPi's job ID for the generation running now (API version 3).
    @Published var currentAppJobID: String?

    let store: PlanStore
    private let defaults = UserDefaults.standard
    private var provider: LLMProvider?
    private var saveTasks: [UUID: Task<Void, Never>] = [:]
    private var idleStop: Task<Void, Never>?

    /// The worker inside the app bundle (H3 Prompt Studio.app/Contents/MacOS).
    nonisolated static var bundledWorkerPath: String? {
        let path = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/h3_llm_worker").path
        return FileManager.default.isExecutableFile(atPath: path) ? path : nil
    }

    /// The worker to start: the one set in the settings when it is there,
    /// else the app's own, else a development build.
    var resolvedWorkerPath: String {
        if !workerPath.isEmpty, FileManager.default.isExecutableFile(atPath: workerPath) { return workerPath }
        return Self.bundledWorkerPath ?? (NSHomeDirectory() + "/H3MacPi-models/prompt-h6/build/bin/h3_llm_worker")
    }

    /// Stops the idle local LLM after idleStopMinutes; called whenever it
    /// starts or stops being used.
    func workerUsageChanged() {
        idleStop?.cancel()
        guard busyItem == nil, planningProject == nil, idleStopMinutes > 0 else { return }
        let seconds = UInt64(idleStopMinutes) * 60
        idleStop = Task { [weak self] in
            try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
            guard !Task.isCancelled, let self, self.busyItem == nil, self.planningProject == nil,
                  self.workerRunning else { return }
            self.stopWorker()
            self.message = "The local LLM was stopped after \(self.idleStopMinutes) minutes idle (memory freed)"
        }
    }

    /// H3_PROMPT_STUDIO_FOLDER moves the saved prompts (for trying the app
    /// without touching the usual ones).
    nonisolated static func defaultStore() -> PlanStore {
        if let path = ProcessInfo.processInfo.environment["H3_PROMPT_STUDIO_FOLDER"], !path.isEmpty {
            return PlanStore(folder: URL(fileURLWithPath: path, isDirectory: true))
        }
        return PlanStore()
    }

    nonisolated static func defaultClipStore() -> ClipStore {
        if let path = ProcessInfo.processInfo.environment["H3_PROMPT_STUDIO_FOLDER"], !path.isEmpty {
            return ClipStore(folder: URL(fileURLWithPath: path, isDirectory: true).appendingPathComponent("ClipProjects"))
        }
        return ClipStore()
    }

    init(store: PlanStore = AppModel.defaultStore(), clipStore: ClipStore = AppModel.defaultClipStore()) {
        self.store = store
        self.clipStore = clipStore
        let defaults = UserDefaults.standard
        writerKind = WriterKind(rawValue: defaults.string(forKey: "writerKind") ?? "") ?? .worker
        workerPath = defaults.string(forKey: "workerPath") ?? ""
        idleStopMinutes = defaults.object(forKey: "idleStopMinutes") as? Int ?? 5
        modelDirectory = defaults.string(forKey: "modelDirectory") ?? ""
        extraFolders = defaults.string(forKey: "extraFolders") ?? ""
        serverURL = defaults.string(forKey: "serverURL") ?? "http://127.0.0.1:8080"
        serverModel = defaults.string(forKey: "serverModel") ?? ""
        serverConsent = defaults.bool(forKey: "serverConsent")
        temperature = defaults.object(forKey: "temperature") as? Double ?? Sampling.qwenDefault.temperature
        h3Port = defaults.object(forKey: "h3Port") as? Int ?? 8420
        projectDirectory = defaults.string(forKey: "projectDirectory") ??
            (NSHomeDirectory() + "/Documents/H3 Prompt Studio")
        projectName = defaults.string(forKey: "projectName") ?? "H3 Prompt Studio"
        reload()
        Task { await refreshModels(); await refreshH3() }
    }

    // MARK: items

    func reload() {
        let loaded = store.loadAll()
        items = loaded.items
        readOnly = loaded.readOnly
        problems = loaded.problems.map { "\($0.file): \($0.reason)" }
        if selection == nil { selection = items.first?.id }
        let clips = clipStore.loadAll()
        clipProjects = clips.projects
        readOnly.formUnion(clips.readOnly)
        problems += clips.problems
        if clipSelection == nil { clipSelection = clipProjects.first?.id }
    }

    func binding(for id: UUID) -> PromptItem? { items.first { $0.id == id } }

    func newItem() {
        var item = PromptItem()
        item.title = "New prompt"
        items.insert(item, at: 0)
        selection = item.id
        save(item)
    }

    func update(_ item: PromptItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }), items[index] != item else { return }
        var changed = item
        changed.updatedAt = Date()
        items[index] = changed
        scheduleSave(changed)
    }

    private func scheduleSave(_ item: PromptItem) {
        saveTasks[item.id]?.cancel()
        saveTasks[item.id] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            self?.save(item)
        }
    }

    func save(_ item: PromptItem) {
        guard !readOnly.contains(item.id) else { return }
        do { try store.save(item) } catch { message = "Could not save: \(error.localizedDescription)" }
    }

    func delete(_ id: UUID) {
        do {
            try store.delete(id)
            items.removeAll { $0.id == id }
            if selection == id { selection = items.first?.id }
        } catch { message = "Could not delete: \(error.localizedDescription)" }
    }

    // MARK: writing

    var writerDescription: String {
        switch writerKind {
        case .worker:
            let name = URL(fileURLWithPath: modelDirectory).lastPathComponent
            return modelDirectory.isEmpty ? "Local (no model selected)" : "Local: \(name)"
        case .openAI: return "OpenAI-compatible: \(serverModel) @ \(URL(string: serverURL)?.host ?? serverURL)"
        case .mock: return "Try-out"
        }
    }

    private func dropProvider() {
        (provider as? WorkerProvider)?.stop()
        provider = nil
    }

    private func makeProvider() throws -> LLMProvider {
        if let provider { return provider }
        let made: LLMProvider
        switch writerKind {
        case .mock:
            made = MockProvider(replies: Array(repeating: MockProvider.sampleVideoReply, count: 1000))
        case .openAI:
            guard serverConsent else {
                throw ProviderError.badReply("Agree in the settings to send the request to an external server")
            }
            guard let url = URL(string: serverURL), !serverModel.isEmpty else {
                throw ProviderError.badReply("Enter the server URL and model name in the settings")
            }
            made = OpenAICompatibleProvider(baseURL: url, model: serverModel,
                                            apiKey: Keychain.read(serverURL + " " + serverModel))
        case .worker:
            let status = sharedModels.first { $0.directory.path == modelDirectory }
            guard let status, status.isReady else {
                throw ProviderError.workerFailed("Choose a ready model in the settings")
            }
            let workerPath = resolvedWorkerPath
            guard FileManager.default.isExecutableFile(atPath: workerPath) else {
                throw ProviderError.workerFailed("The worker (h3_llm_worker) was not found: \(workerPath)")
            }
            let worker = WorkerProvider(workerURL: URL(fileURLWithPath: workerPath),
                                        modelDirectory: status.directory,
                                        revision: status.model.revision)
            worker.onEvent = { [weak self] event, value in
                Task { @MainActor in
                    if event == "progress" { self?.progress = "\(value) tokens" }
                    if event == "started" { self?.progress = "Reading \(value) prompt tokens" }
                }
            }
            made = worker
        }
        provider = made
        return made
    }

    func enhance(_ id: UUID) {
        guard busyItem == nil, let item = binding(for: id) else { return }
        let writer: LLMProvider?
        if item.level == .original {
            writer = nil
        } else {
            do { writer = try makeProvider() } catch {
                message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
                return
            }
        }
        busyItem = id
        progress = "Preparing"
        var sampling = Sampling.qwenDefault
        sampling.temperature = temperature
        sampling.seed = UInt64.random(in: 1...UInt64(UInt32.max))
        Task {
            let candidate = await Enhancer.candidate(for: item, provider: writer, sampling: sampling)
            if var current = self.binding(for: id) {
                current.candidates.insert(candidate, at: 0)
                self.update(current)
            }
            if let error = candidate.error { self.message = error }
            self.busyItem = nil
            self.progress = ""
        }
    }

    func cancelWriting() {
        (provider as? WorkerProvider)?.cancelCurrent()
    }

    /// Lets the local LLM's memory go (9.2), before H3MacPi generates.
    func stopWorker() {
        (provider as? WorkerProvider)?.stop()
        provider = nil
    }

    var workerRunning: Bool { (provider as? WorkerProvider)?.isRunning == true }

    func accept(_ candidate: PromptCandidate, in id: UUID) {
        guard var item = binding(for: id), let text = candidate.text else { return }
        item.accepted = AcceptedPrompt(text: text, fromCandidate: candidate.id)
        update(item)
    }

    func copyRendered(_ id: UUID) {
        guard let text = binding(for: id)?.rendered else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        message = "Copied the version to send"
    }

    func export(_ id: UUID) {
        guard let item = binding(for: id), let data = try? PlanStore.exportData(item) else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = (item.title.isEmpty ? "prompt" : item.title) + ".json"
        panel.allowedContentTypes = [.json]
        if panel.runModal() == .OK, let url = panel.url {
            do { try data.write(to: url, options: .atomic) } catch {
                message = "Could not export: \(error.localizedDescription)"
            }
        }
    }

    // MARK: H3MacPi (H2)

    var coordinator: GenerationCoordinator { GenerationCoordinator(api: H3API(port: h3Port)) }

    func refreshH3() async {
        do {
            h3Environment = try await coordinator.environment()
            h3Problem = nil
        } catch {
            h3Environment = nil
            h3Problem = (error as? LocalizedError)?.errorDescription ?? "\(error)"
        }
    }

    func profile(for item: PromptItem) -> GenerationProfile { item.profile ?? .standard }

    /// The problems that would stop sending, against what H3MacPi reported
    /// last; the project is checked again when it is opened.
    func sendProblems(_ item: PromptItem) -> [String] {
        guard let environment = h3Environment else { return [h3Problem ?? "H3MacPi's state has not been read yet"] }
        var assumed = environment
        assumed.projectPath = projectPath
        assumed.projectUntitled = false
        return H3RequestCompiler.problems(item, profile(for: item), assumed)
    }

    var projectPath: String {
        URL(fileURLWithPath: NSString(string: projectDirectory).expandingTildeInPath, isDirectory: true)
            .appendingPathComponent(projectName).path
    }

    func previewBody(_ item: PromptItem) -> String {
        H3RequestCompiler.body(item, profile(for: item), seed: profile(for: item).seed ?? 0)
    }

    /// 9.2: the local LLM gives its memory back, H3MacPi opens the helper's
    /// project, and the request goes once.
    func generate(_ id: UUID) {
        guard generatingItem == nil, busyItem == nil, let item = binding(for: id) else { return }
        stopWorker()
        generatingItem = id
        generationProgress = "Checking H3MacPi"
        let coordinator = self.coordinator
        let directory = URL(fileURLWithPath: NSString(string: projectDirectory).expandingTildeInPath, isDirectory: true)
        let name = projectName
        Task {
            defer { self.generatingItem = nil; self.generationProgress = ""; self.currentAppJobID = nil }
            do {
                let path = try await coordinator.openProject(directory: directory, name: name)
                let environment = try await coordinator.environment()
                self.h3Environment = environment
                let problems = H3RequestCompiler.problems(item, self.profile(for: item), environment)
                guard problems.isEmpty else {
                    self.message = problems.joined(separator: "\n")
                    return
                }
                let seed = self.profile(for: item).seed ?? UInt64.random(in: 0...UInt64(UInt32.max))
                let body = H3RequestCompiler.body(item, self.profile(for: item), seed: seed)
                let model = item.kind == .video ? environment.videoModel?.name : environment.imageModel?.name
                let job = await coordinator.run(kind: item.kind, request: body, projectPath: path, modelName: model,
                                                record: self.recorder(for: id)) { progress in
                    Task { @MainActor in
                        var text = progress.phase
                        if let fraction = progress.fraction { text += String(format: " %.0f%%", fraction * 100) }
                        if let elapsed = progress.elapsed { text += String(format: " (%.0f s)", elapsed) }
                        self.generationProgress = text
                    }
                }
                self.keepJob(job, for: id)
                if job.state != .completed { self.message = job.message ?? "The generation did not finish" }
            } catch {
                self.message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            }
        }
    }

    /// POST /api/draft: the request goes into H3MacPi's form (the window's
    /// current project) without generating, so the user can look at it and
    /// press Generate there. Refused when the form changed since it was read.
    func sendToH3Form(_ body: String) {
        let coordinator = self.coordinator
        Task {
            do {
                let problems = try await coordinator.draft(body)
                self.message = problems.isEmpty
                    ? "Put into H3MacPi's form (nothing was generated)"
                    : "Put into H3MacPi's form (nothing was generated). H3MacPi's notes: " + problems.joined(separator: " / ")
            } catch {
                self.message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            }
        }
    }

    func formBody(_ item: PromptItem) -> String {
        H3RequestCompiler.body(item, profile(for: item),
                               seed: profile(for: item).seed ?? UInt64.random(in: 0...UInt64(UInt32.max)))
    }

    func formBody(_ project: ClipProject) -> String {
        let profile = project.profile ?? .standard
        return ClipRequest.body(project, profile, seed: profile.seed ?? UInt64.random(in: 0...UInt64(UInt32.max)))
    }

    func cancelGeneration() {
        let coordinator = self.coordinator
        let jobID = currentAppJobID
        Task { await coordinator.cancel(jobID: jobID) }
    }

    /// Keeps `job` in the prompt or clip plan `id` (in place of its earlier
    /// self), so a running job is saved and can be reconnected to.
    func keepJob(_ job: JobRecord, for id: UUID) {
        if var item = binding(for: id) {
            item.jobs = (item.jobs ?? []).upserting(job)
            update(item)
        } else if var project = clipProject(id) {
            project.jobs = (project.jobs ?? []).upserting(job)
            updateClip(project)
        }
    }

    func recorder(for id: UUID) -> @Sendable (JobRecord) -> Void {
        { job in
            Task { @MainActor in
                self.currentAppJobID = job.appJobID
                self.keepJob(job, for: id)
            }
        }
    }

    /// "Reconnect": finds a kept job in H3MacPi by its client ID and follows
    /// it to the end (after the helper quit or a reply was lost). Sends nothing.
    func reconnect(_ job: JobRecord, for id: UUID) {
        guard generatingItem == nil, job.canReconnect else { return }
        generatingItem = id
        generationProgress = "Looking for this generation in H3MacPi"
        currentAppJobID = job.appJobID
        let coordinator = self.coordinator
        Task {
            defer { self.generatingItem = nil; self.generationProgress = ""; self.currentAppJobID = nil }
            let settled = await coordinator.reconnect(job) { progress in
                Task { @MainActor in
                    var text = progress.phase
                    if let fraction = progress.fraction { text += String(format: " %.0f%%", fraction * 100) }
                    self.generationProgress = text
                }
            }
            self.keepJob(settled, for: id)
            if settled.state != .completed { self.message = settled.message ?? "The generation has not finished yet" }
        }
    }

    func reveal(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    // MARK: clip plans (H3)

    func clipProject(_ id: UUID) -> ClipProject? { clipProjects.first { $0.id == id } }

    func newClipProject() {
        var project = ClipProject()
        project.title = "New clip plan"
        clipProjects.insert(project, at: 0)
        clipSelection = project.id
        saveClip(project)
    }

    func updateClip(_ project: ClipProject) {
        guard let index = clipProjects.firstIndex(where: { $0.id == project.id }), clipProjects[index] != project else { return }
        var changed = project
        changed.updatedAt = Date()
        clipProjects[index] = changed
        saveTasks[project.id]?.cancel()
        saveTasks[project.id] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            self?.saveClip(changed)
        }
    }

    func saveClip(_ project: ClipProject) {
        guard !readOnly.contains(project.id) else { return }
        do { try clipStore.save(project) } catch { message = "Could not save: \(error.localizedDescription)" }
    }

    func deleteClip(_ id: UUID) {
        do {
            try clipStore.delete(id)
            clipProjects.removeAll { $0.id == id }
            if clipSelection == id { clipSelection = clipProjects.first?.id }
        } catch { message = "Could not delete: \(error.localizedDescription)" }
    }

    /// The writer makes the plan; on a reply that cannot be read the plan
    /// stays as it was (the raw reply is kept to look at).
    func planClips(_ id: UUID) {
        guard planningProject == nil, busyItem == nil, let project = clipProject(id) else { return }
        let writer: LLMProvider
        do { writer = try makeProvider() } catch {
            message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            return
        }
        planningProject = id
        progress = "Writing the plan"
        var sampling = Sampling.qwenDefault
        sampling.temperature = temperature
        sampling.seed = UInt64.random(in: 1...UInt64(UInt32.max))
        Task {
            let outcome = await ClipPlanner.plan(project, provider: writer, sampling: sampling)
            if var current = self.clipProject(id) {
                current.writer = outcome.writer
                if let plan = outcome.plan {
                    current.bible = plan.bible
                    current.commonPrompt = plan.commonPrompt
                    current.clips = plan.clips
                    current.summaryJa = plan.summaryJa
                    current.lastRawReply = nil
                    if !outcome.failedChecks.isEmpty {
                        self.message = "The plan is in. Please check: " + outcome.failedChecks.joined(separator: ", ")
                    }
                } else {
                    current.lastRawReply = outcome.rawReply
                    self.message = outcome.error
                }
                self.updateClip(current)
            }
            self.planningProject = nil
            self.progress = ""
        }
    }

    func chooseFirstFrame(_ projectID: UUID, clip clipID: UUID) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url, var project = clipProject(projectID),
              let index = project.clips.firstIndex(where: { $0.id == clipID }) else { return }
        project.clips[index].firstFramePath = url.path
        project.clips[index].stale = true
        updateClip(project)
    }

    func exportStoryboard(_ id: UUID) {
        guard let project = clipProject(id) else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "storyboard.json"
        panel.allowedContentTypes = [.json]
        if panel.runModal() == .OK, let url = panel.url {
            do { try ClipRequest.storyboard(project).write(to: url, options: .atomic) } catch {
                message = "Could not export: \(error.localizedDescription)"
            }
        }
    }

    func clipProblems(_ project: ClipProject) -> [String] {
        guard let environment = h3Environment else { return [h3Problem ?? "H3MacPi's state has not been read yet"] }
        var assumed = environment
        assumed.projectPath = projectPath
        assumed.projectUntitled = false
        return ClipRequest.problems(project, project.profile ?? .standard, assumed)
    }

    func clipPreviewBody(_ project: ClipProject) -> String {
        ClipRequest.body(project, project.profile ?? .standard, seed: project.profile?.seed ?? 0)
    }

    /// The whole plan as one chain (standard encoder), or with a light
    /// encoder each clip as a video of its own (5.2).
    func generateClips(_ id: UUID, independently: Bool) {
        guard generatingItem == nil, planningProject == nil, let project = clipProject(id) else { return }
        stopWorker()
        generatingItem = id
        generationProgress = "Checking H3MacPi"
        let coordinator = self.coordinator
        let directory = URL(fileURLWithPath: NSString(string: projectDirectory).expandingTildeInPath, isDirectory: true)
        let name = projectName
        Task {
            defer { self.generatingItem = nil; self.generationProgress = ""; self.currentAppJobID = nil }
            do {
                let path = try await coordinator.openProject(directory: directory, name: name)
                let environment = try await coordinator.environment()
                self.h3Environment = environment
                let profile = project.profile ?? .standard
                let seed = profile.seed ?? UInt64.random(in: 0...UInt64(UInt32.max))
                var jobs: [JobRecord] = []
                let report: @Sendable (GenerationCoordinator.Progress) -> Void = { progress in
                    Task { @MainActor in
                        var text = progress.phase
                        if let fraction = progress.fraction { text += String(format: " %.0f%%", fraction * 100) }
                        self.generationProgress = text
                    }
                }
                if independently {
                    for (index, item) in ClipRequest.independentItems(project).enumerated() {
                        let problems = H3RequestCompiler.problems(item, profile, environment)
                        guard problems.isEmpty else { self.message = "Clip \(index + 1): " + problems.joined(separator: "\n"); break }
                        self.generationProgress = "Clip \(index + 1) / \(project.clips.count)"
                        let job = await coordinator.run(kind: .video, request: H3RequestCompiler.body(item, profile, seed: seed),
                                                        projectPath: path, modelName: environment.videoModel?.name,
                                                        record: self.recorder(for: id), progress: report)
                        jobs.append(job)
                        self.keepJob(job, for: id)
                        if job.state != .completed { self.message = job.message; break }
                    }
                } else {
                    let problems = ClipRequest.problems(project, profile, environment)
                    guard problems.isEmpty else { self.message = problems.joined(separator: "\n"); return }
                    let job = await coordinator.run(kind: .video, request: ClipRequest.body(project, profile, seed: seed),
                                                    projectPath: path, modelName: environment.videoModel?.name,
                                                    record: self.recorder(for: id), progress: report)
                    jobs.append(job)
                    self.keepJob(job, for: id)
                    if job.state != .completed { self.message = job.message }
                }
                if var current = self.clipProject(id) {
                    if jobs.allSatisfy({ $0.state == .completed }) && !jobs.isEmpty {
                        for index in current.clips.indices { current.clips[index].stale = false }
                    }
                    self.updateClip(current)
                }
            } catch {
                self.message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            }
        }
    }

    // MARK: models

    var extraFolderURLs: [URL] {
        extraFolders.split(whereSeparator: \.isNewline).map {
            URL(fileURLWithPath: NSString(string: String($0).trimmingCharacters(in: .whitespaces)).expandingTildeInPath,
                isDirectory: true)
        }
    }

    func refreshModels() async {
        let fromApp = await SharedModelResolver.directoriesFromApp()
        let found = SharedModelResolver.scan(extraFolders: extraFolderURLs, appDirectories: fromApp)
        sharedModels = found
        // The 4B first (the first release's model, plans/PROMPT_PLAN.md H6).
        if modelDirectory.isEmpty,
           let first = found.first(where: { $0.isReady && $0.model.id == "qwen3vl-4b" }) ?? found.first(where: { $0.isReady }) {
            modelDirectory = first.directory.path
        }
    }

    /// Opens H3MacPi's own text encoder setup for a model the helper lacks:
    /// the helper never downloads or accepts a licence itself (9.6).
    func showSetupInH3(_ modelID: String) {
        let api = H3API(port: h3Port)
        Task {
            do {
                _ = try await api.post("/api/window/show", ["panel": "text_encoder_setup", "section": modelID])
                self.message = "Opened the text encoder setup in H3MacPi. When it finishes, press Search again"
            } catch {
                self.message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            }
        }
    }
}
