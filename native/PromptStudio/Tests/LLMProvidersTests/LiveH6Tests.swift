import Darwin
import XCTest
import H3APIClient
import LLMProviders
import StudioCore

/// Peak memory (phys_footprint, as Activity Monitor's "Memory") of some
/// processes and the swap in use, sampled every half second.
final class MemorySampler: @unchecked Sendable {
    private let lock = NSLock()
    private var peaks: [Int32: UInt64] = [:]
    private var pids: [Int32] = []
    private var running = true
    private(set) var swapStart: UInt64 = 0
    private var swapPeak: UInt64 = 0
    private var pressurePeak: Int32 = 0

    static func footprint(_ pid: Int32) -> UInt64? {
        var info = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        return status == 0 ? info.ri_phys_footprint : nil
    }

    static func swapUsed() -> UInt64 {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        sysctlbyname("vm.swapusage", &usage, &size, nil, 0)
        return usage.xsu_used
    }

    static func pressure() -> Int32 {
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0)
        return level   // 1 normal, 2 warning, 4 critical
    }

    init() {
        swapStart = Self.swapUsed()
        swapPeak = swapStart
        Thread.detachNewThread { [self] in
            while lock.withLock({ running }) {
                let watched = lock.withLock { pids }
                for pid in watched {
                    if let bytes = Self.footprint(pid) { lock.withLock { peaks[pid] = max(peaks[pid] ?? 0, bytes) } }
                }
                let swap = Self.swapUsed(), level = Self.pressure()
                lock.withLock { swapPeak = max(swapPeak, swap); pressurePeak = max(pressurePeak, level) }
                usleep(500_000)
            }
        }
    }

    func watch(_ pid: Int32) { lock.withLock { if !pids.contains(pid) { pids.append(pid) } } }
    func peak(_ pid: Int32) -> UInt64 { lock.withLock { peaks[pid] ?? 0 } }
    var swapPeakBytes: UInt64 { lock.withLock { swapPeak } }
    var pressurePeakLevel: Int32 { lock.withLock { pressurePeak } }
    func stop() { lock.withLock { running = false } }
}

private func gib(_ bytes: UInt64) -> Double { Double(bytes) / 1_073_741_824 }

/// H6 on this Mac with H3MacPi built from this repository running (API on,
/// its pid in H3_APP_PID): the GPU lock in both directions and the worker's
/// recovery (H3_LIVE_H6=1), and the whole flow written, stopped and
/// generated a few times with the memory measured (H3_LIVE_H6_FLOW=1,
/// H3_H6_ROUNDS). H3_LLM_WORKER (the app's bundled worker) and H3_LLM_MODEL.
final class LiveH6Tests: XCTestCase {
    var environment: [String: String] { ProcessInfo.processInfo.environment }
    let project = URL(fileURLWithPath: NSHomeDirectory() + "/H3MacPi-models/prompt-h2/project")

    func worker() throws -> WorkerProvider {
        guard let binary = environment["H3_LLM_WORKER"], let model = environment["H3_LLM_MODEL"] else {
            throw XCTSkip("H3_LLM_WORKER and H3_LLM_MODEL are not set")
        }
        return WorkerProvider(workerURL: URL(fileURLWithPath: binary), modelDirectory: URL(fileURLWithPath: model),
                              revision: nil)
    }

    func shortRequest(_ tokens: Int) -> LLMRequest {
        var sampling = Sampling.qwenDefault
        sampling.maxTokens = tokens
        sampling.seed = 1
        return LLMRequest(messages: [LLMMessage(.user, "Describe a quiet harbor at dawn in detail.")],
                          sampling: sampling)
    }

    func videoBody(_ text: String, seconds: Int = 1) -> String {
        var item = PromptItem(kind: .video, mode: .t2va, seconds: seconds, original: "x", targetEncoder: .qwen3vl4b)
        item.accepted = AcceptedPrompt(text: text, fromCandidate: nil)
        var profile = GenerationProfile.standard
        profile.steps = 8
        return H3RequestCompiler.body(item, profile, seed: 11)
    }

    func testGPULockBothWaysAndRecovery() async throws {
        guard environment["H3_LIVE_H6"] == "1" else { throw XCTSkip("H3_LIVE_H6 is not set") }
        let worker = try worker()
        let coordinator = GenerationCoordinator(api: H3API())
        let path = try await coordinator.openProject(directory: project, name: "H3 Prompt Studio test")
        let body = videoBody("integrated_multimodal_description: [Shot 1] A paper lantern sways in the wind.")

        // 1. The LLM holds the GPU: H3MacPi's checks and generate refuse.
        try await worker.start()
        let first = try await worker.complete(shortRequest(16))
        XCTAssertFalse(first.text.isEmpty)
        let verdict = await coordinator.validate(body)
        guard case .problems(let problems) = verdict else { return XCTFail("validate should refuse while the LLM runs") }
        XCTAssertTrue(problems.joined().contains("GPU"), "\(problems)")
        do {
            _ = try await coordinator.api.postRaw("/api/generate", body)
            XCTFail("generate should be refused while the LLM runs")
        } catch let error as H3APIError {
            XCTAssertEqual(error.kind, .conflict)
            print("generate while the LLM runs: \(error.message)")
        }
        let status = try await coordinator.api.get("/api/status")
        XCTAssertEqual(status["is_generating"] as? Bool, false)

        // 2. The worker dies mid-answer: the request fails, the lock goes.
        let pid = try XCTUnwrap(worker.processIdentifier)
        let long = Task { try await worker.complete(self.shortRequest(600)) }
        try await Task.sleep(nanoseconds: 2_000_000_000)
        kill(pid, SIGKILL)
        do { _ = try await long.value; XCTFail("a killed worker should fail the request") } catch {
            print("killed worker: \(error.localizedDescription)")
        }
        XCTAssertFalse(worker.isRunning)
        let after = await coordinator.validate(body)
        XCTAssertEqual(after, .valid, "the lock should be free once the worker is gone")

        // 3. H3MacPi generates: the worker refuses to load, then loads after.
        let job = Task { await coordinator.run(kind: .video, request: body, projectPath: path, modelName: nil) { _ in } }
        var generating = false
        for _ in 0..<60 where !generating {
            try await Task.sleep(nanoseconds: 500_000_000)
            generating = (try? await coordinator.api.get("/api/status"))?["is_generating"] as? Bool == true
        }
        XCTAssertTrue(generating)
        do {
            try await worker.start()
            XCTFail("the worker should not load while H3MacPi generates")
        } catch {
            print("worker while H3MacPi generates: \(error.localizedDescription)")
            XCTAssertTrue(error.localizedDescription.contains("H3MacPi is using the GPU"))
        }
        let done = await job.value
        XCTAssertEqual(done.state, .completed, done.message ?? "")
        let again = try await worker.complete(shortRequest(16))   // starts it again: recovered
        XCTAssertFalse(again.text.isEmpty)
        worker.stop()
        XCTAssertFalse(worker.isRunning)
    }

    func testWholeFlowOn24GB() async throws {
        guard environment["H3_LIVE_H6_FLOW"] == "1" else { throw XCTSkip("H3_LIVE_H6_FLOW is not set") }
        let appPID = try XCTUnwrap(environment["H3_APP_PID"].flatMap { Int32($0) })
        let rounds = Int(environment["H3_H6_ROUNDS"] ?? "3") ?? 3
        let encoder = TargetEncoder(rawValue: environment["H3_H6_ENCODER"] ?? "standard") ?? .standard
        let stories = ["古老港镇的早晨。渔夫拉起渔网，银色的鱼跃出水面",
                       "下雪的车站月台上，少女围着红围巾等电车。招牌上写着「北见」",
                       "夜晚的摊位上，店主在煮拉面。热气升腾，客人说「我开动了」",
                       "向日葵田里奔跑的狗。风吹动花朵，远处响起夏日的雷声"]
        let coordinator = GenerationCoordinator(api: H3API())
        let path = try await coordinator.openProject(directory: project, name: "H3 Prompt Studio test")
        let h3 = try await coordinator.environment()
        let log = URL(fileURLWithPath: NSHomeDirectory() + "/H3MacPi-models/prompt-h6/flow.jsonl")
        let sampler = MemorySampler()
        sampler.watch(appPID)
        defer { sampler.stop() }
        let began = Date()
        for round in 0..<rounds {
            let worker = try worker()
            var item = PromptItem(kind: .video, mode: .t2va, seconds: 5, original: stories[round % stories.count],
                                  level: .standard, targetEncoder: encoder)
            var sampling = Sampling.qwenDefault
            sampling.seed = UInt64(100 + round)
            let swapBefore = MemorySampler.swapUsed()
            let writeStart = Date()
            try await worker.start()
            let workerPID = try XCTUnwrap(worker.processIdentifier)
            sampler.watch(workerPID)
            let loadSeconds = Date().timeIntervalSince(writeStart)
            let candidate = await Enhancer.candidate(for: item, provider: worker, sampling: sampling)
            let writeSeconds = Date().timeIntervalSince(writeStart)
            XCTAssertNil(candidate.error, candidate.rawReply ?? "")
            let workerPeak = sampler.peak(workerPID)
            let stopStart = Date()
            worker.stop()
            let stopSeconds = Date().timeIntervalSince(stopStart)
            XCTAssertFalse(worker.isRunning)
            XCTAssertNil(MemorySampler.footprint(workerPID), "the worker should be gone")
            let appIdle = MemorySampler.footprint(appPID) ?? 0

            item.accepted = AcceptedPrompt(text: candidate.text ?? "", fromCandidate: candidate.id)
            let profile = GenerationProfile.standard
            let problems = H3RequestCompiler.problems(item, profile, h3)
            XCTAssertEqual(problems, [])
            let body = H3RequestCompiler.body(item, profile, seed: UInt64(200 + round))
            let generateStart = Date()
            let job = await coordinator.run(kind: .video, request: body, projectPath: path,
                                            modelName: h3.videoModel?.name) { _ in }
            let generateSeconds = Date().timeIntervalSince(generateStart)
            XCTAssertEqual(job.state, .completed, job.message ?? "")
            let row: [String: Any] = [
                "round": round, "encoder": encoder.rawValue, "failed_checks": candidate.failedChecks,
                "worker_load_s": loadSeconds, "write_s": writeSeconds, "stop_s": stopSeconds,
                "worker_peak_gib": gib(workerPeak), "app_idle_after_write_gib": gib(appIdle),
                "app_peak_so_far_gib": gib(sampler.peak(appPID)), "generate_s": generateSeconds,
                "result": job.result?.file ?? job.message ?? "", "swap_before_gib": gib(swapBefore),
                "swap_after_gib": gib(MemorySampler.swapUsed()), "pressure_peak": sampler.pressurePeakLevel,
            ]
            let line = try JSONSerialization.data(withJSONObject: row, options: [.sortedKeys])
            print("round \(round): " + String(decoding: line, as: UTF8.self))
            if let handle = try? FileHandle(forWritingTo: log) {
                handle.seekToEndOfFile(); handle.write(line + Data([0x0a])); try? handle.close()
            } else { try (line + Data([0x0a])).write(to: log) }
        }
        print(String(format: "flow: %d rounds in %.0f s; app peak %.2f GiB; swap %.2f -> peak %.2f GiB; pressure peak %d",
                     rounds, Date().timeIntervalSince(began), gib(sampler.peak(appPID)),
                     gib(sampler.swapStart), gib(sampler.swapPeakBytes), sampler.pressurePeakLevel))
    }
}
