import CryptoKit
import Foundation

/// The settings a generation is sent with (6, GenerationProfile). Every
/// value goes into the request: H3MacPi's POST /api/generate replaces the
/// form with the request and falls back to defaults for what is left out
/// (2.4), so nothing is left to the form.
public struct GenerationProfile: Codable, Equatable, Sendable {
    public var sizeProfile: String     // video: size_profile
    public var imageSize: String       // image: image_size
    public var steps: Int
    public var seed: UInt64?           // nil: a new random seed each time
    public var reuse: Int

    public static let standard = GenerationProfile(sizeProfile: "custom-672x384", imageSize: "1024x1024",
                                                   steps: 20, seed: nil, reuse: 2)

    public init(sizeProfile: String, imageSize: String, steps: Int, seed: UInt64?, reuse: Int) {
        self.sizeProfile = sizeProfile
        self.imageSize = imageSize
        self.steps = steps
        self.seed = seed
        self.reuse = reuse
    }
}

/// What H3MacPi reports and has, read just before sending (7.4).
public struct H3Environment: Equatable, Sendable {
    public struct VideoModel: Equatable, Sendable {
        public var id: String, name: String, path: String
        public var family: String               // "h3", "hyperflow"
        public var stepChoices: [Int]?          // HyperFlow: 4, 6, 8
        public var stepRange: ClosedRange<Int>  // otherwise
        public var hasStandardEncoder: Bool     // FL2VA/text_encoder in its folder
        public init(id: String, name: String, path: String, family: String, stepChoices: [Int]?,
                    stepRange: ClosedRange<Int>, hasStandardEncoder: Bool) {
            self.id = id; self.name = name; self.path = path; self.family = family
            self.stepChoices = stepChoices; self.stepRange = stepRange
            self.hasStandardEncoder = hasStandardEncoder
        }
    }
    public struct ImageModel: Equatable, Sendable {
        public var name: String
        public var isPH3: Bool
        public init(name: String, isPH3: Bool) { self.name = name; self.isPH3 = isPH3 }
    }
    public var engineReady: Bool
    public var generating: Bool
    public var videoModel: VideoModel?
    public var imageModel: ImageModel?
    /// Light text encoders H3MacPi reports ready (GET /api/text-encoders).
    public var readyEncoders: Set<TargetEncoder>
    public var projectPath: String?
    public var projectUntitled: Bool

    public init(engineReady: Bool, generating: Bool, videoModel: VideoModel?, imageModel: ImageModel?,
                readyEncoders: Set<TargetEncoder>, projectPath: String?, projectUntitled: Bool) {
        self.engineReady = engineReady
        self.generating = generating
        self.videoModel = videoModel
        self.imageModel = imageModel
        self.readyEncoders = readyEncoders
        self.projectPath = projectPath
        self.projectUntitled = projectUntitled
    }
}

/// One request sent to H3MacPi and what came of it (6, JobRecord).
extension Array where Element == JobRecord {
    /// The job in place of the one with its ID, or first (the list is
    /// newest first). A finished job is not put back to running by a late
    /// report of it.
    public func upserting(_ job: JobRecord) -> [JobRecord] {
        var list = self
        guard let index = list.firstIndex(where: { $0.id == job.id }) else { return [job] + list }
        let settled: Set<JobRecord.State> = [.completed, .failed, .cancelled, .interrupted]
        if settled.contains(list[index].state) && !settled.contains(job.state) { return list }
        list[index] = job
        return list
    }
}

public struct JobRecord: Codable, Identifiable, Equatable, Sendable {
    public enum State: String, Codable, Sendable {
        case submitting, running, completed, failed, cancelled
        /// The request may or may not have been taken (the connection broke
        /// while sending): never sent again by itself (7.5).
        case acceptanceUnknown
        /// H3MacPi quit while it ran (its job record says so after a restart).
        case interrupted
    }
    public struct ResultRef: Codable, Equatable, Sendable {
        public var file: String
        public var path: String
        public var seed: String?
        public var generationSeconds: Double?
        public init(file: String, path: String, seed: String?, generationSeconds: Double?) {
            self.file = file; self.path = path; self.seed = seed; self.generationSeconds = generationSeconds
        }
    }
    public var id: UUID
    public var createdAt: Date
    public var kind: GenerationKind
    /// The exact JSON sent (no token in it), and its SHA-256.
    public var request: String
    public var requestHash: String
    public var projectPath: String
    public var modelName: String?
    public var state: State
    public var message: String?
    public var result: ResultRef?
    public var wallSeconds: Double?
    /// Sent as "client_request_id" to an H3MacPi with jobs (API version 3,
    /// plans/PROMPT_PLAN.md H5): sending it again cannot start a second
    /// generation, and the job can be found by it after a lost reply.
    public var clientRequestID: String?
    /// H3MacPi's job ID for it, once known.
    public var appJobID: String?

    /// Still to be settled, and findable in H3MacPi by its client ID.
    public var canReconnect: Bool {
        clientRequestID != nil && [.submitting, .running, .acceptanceUnknown].contains(state)
    }

    public init(kind: GenerationKind, request: String, projectPath: String, modelName: String?) {
        self.id = UUID()
        self.createdAt = Date()
        self.kind = kind
        self.request = request
        self.requestHash = SHA256.hash(data: Data(request.utf8)).map { String(format: "%02x", $0) }.joined()
        self.projectPath = projectPath
        self.modelName = modelName
        self.state = .submitting
        self.clientRequestID = "studio-" + id.uuidString.lowercased()
    }
}

/// From a prompt item to the body of H3MacPi v0.13.1's POST /api/generate
/// (7.3), with the checks that come before sending (7.4). Only fields the
/// API takes; the writer's JSON never goes there.
public enum H3RequestCompiler {
    /// Why the item cannot be sent as it is (in English, for the screen).
    public static func problems(_ item: PromptItem, _ profile: GenerationProfile,
                                _ environment: H3Environment) -> [String] {
        var problems: [String] = []
        if (item.rendered ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            problems.append("There is no accepted version")
        }
        if !environment.engineReady { problems.append("H3MacPi's engine is not ready") }
        if environment.generating { problems.append("H3MacPi is generating something else") }
        if environment.projectUntitled || environment.projectPath == nil {
            problems.append("The named project for generation is not open")
        }
        let encoder = item.targetEncoder
        if encoder != .standard && !environment.readyEncoders.contains(encoder) {
            problems.append("The text encoder \"\(encoder.rawValue)\" is not ready in H3MacPi")
        }
        switch item.kind {
        case .video:
            if item.mode != .t2va { problems.append("Videos made from a first and last picture cannot be sent yet (H2 is text only)") }
            if !(1...15).contains(item.seconds) { problems.append("The length must be 1 to 15 seconds") }
            guard let model = environment.videoModel else {
                problems.append("H3MacPi has no video model in use")
                break
            }
            if encoder == .standard && !model.hasStandardEncoder {
                problems.append("The video model \"\(model.name)\" has no standard text encoder (32B). Choose a light text encoder instead")
            }
            if let choices = model.stepChoices {
                if !choices.contains(profile.steps) {
                    problems.append("This model (\(model.family)) takes one of these step counts: \(choices.map(String.init).joined(separator: ", "))")
                }
            } else if !model.stepRange.contains(profile.steps) {
                problems.append("The step count must be between \(model.stepRange.lowerBound) and \(model.stepRange.upperBound)")
            }
            if !validSize(profile.sizeProfile) { problems.append("The size \"\(profile.sizeProfile)\" cannot be used") }
        case .image:
            guard let model = environment.imageModel else {
                problems.append("H3MacPi has no image model in use")
                break
            }
            if model.isPH3 && encoder != .standard {
                problems.append("P-H3-Image can use only the standard text encoder")
            }
            if !validImageSize(profile.imageSize) { problems.append("The image size \"\(profile.imageSize)\" cannot be used") }
        }
        return problems
    }

    /// The request body, keys sorted so the same request hashes the same.
    public static func body(_ item: PromptItem, _ profile: GenerationProfile, seed: UInt64) -> String {
        var body: [String: Any] = ["kind": item.kind.rawValue, "text_encoder": item.targetEncoder.rawValue,
                                   "prompt": item.rendered ?? "", "seed": String(seed), "count": 1]
        switch item.kind {
        case .video:
            body["size_profile"] = profile.sizeProfile
            body["seconds"] = item.seconds
            body["steps"] = profile.steps
            body["speed_mode"] = "quality"
            body["reuse"] = profile.reuse
            body["loras"] = [Any]()
        case .image:
            body["image_size"] = profile.imageSize
        }
        let data = try! JSONSerialization.data(withJSONObject: body, options: [.sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }

    public static func validSize(_ profile: String) -> Bool {
        if profile.wholeMatch(of: /(square|landscape|portrait)-(small|medium|large)(-x2)?/) != nil { return true }
        guard let match = profile.wholeMatch(of: /custom-(\d+)x(\d+)(-x2)?/),
              let width = Int(match.1), let height = Int(match.2) else { return false }
        return width % 32 == 0 && height % 32 == 0 && width >= 128 && height >= 128
    }

    public static func validImageSize(_ size: String) -> Bool {
        if size.wholeMatch(of: /(square|landscape|portrait)-(standard|large|xl)/) != nil { return true }
        guard let match = size.wholeMatch(of: /(\d+)x(\d+)/), let width = Int(match.1), let height = Int(match.2)
        else { return false }
        return width % 32 == 0 && height % 32 == 0 && (256...4096).contains(width) && (256...4096).contains(height)
    }
}
