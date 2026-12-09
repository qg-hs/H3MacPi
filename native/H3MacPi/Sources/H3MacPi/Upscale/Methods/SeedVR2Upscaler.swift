import Combine
import CoreVideo
import Foundation
import H3Upscale
import Metal
import SwiftUI

/// VideoUpscaler.seedVR2 and .seedVR2Video: SeedVR2-3B through the engine
/// (h3_seedvr2.h), frame by frame or on windows of frames.
struct SeedVR2Upscaler: UpscalerMethod {
    let id: VideoUpscaler
    private var video: Bool { id == .seedVR2Video }
    var label: String {
        video ? String(localized: "SeedVR2 video (less flicker; very slow, experimental)")
              : String(localized: "SeedVR2 (AI super-resolution, detail first; very slow, experimental)")
    }
    var detail: String {
        video ? String(localized: "Has SeedVR2-3B redraw the video in windows of 17 frames (its temporal VAE and 3D window attention). The detail is drawn the way the per-frame SeedVR2 draws it, with less flicker in hair, skin and fur (the windows share 5 cross-faded frames; in our comparison the frame-to-frame waver was 35–45% lower than per frame, with little difference on fast motion and anime, and slightly softer detail). It takes about twice the per-frame time: about 17 minutes for 5 s of 672×384 at 2x on an M5, with about 13 GB of GPU memory (up to 1920×1088 on a 24 GB Mac; above 1344×768 the state is kept in 8 bits and at 1920×1088 in 4 bits, which changes the output slightly; not on 16 GB Macs). The weights are those of the per-frame SeedVR2. Experimental.")
              : String(localized: "Redraws each frame with SeedVR2-3B (ByteDance Seed, Apache License 2.0). Fine detail such as eyelashes and skin texture comes out stronger than with SwiftVR, and the result can drift further from the source (a face’s look may change). Each frame takes seconds: enlarging a 5-second video 2x on an M5 takes about 8 minutes from 672×384 (about 21 minutes from 960×544), with about 10 GB of GPU memory. The weights are not bundled; they are downloaded and checked against the source’s record. Experimental.")
    }
    var model: (any UpscalerModel)? { SeedVR2Kit.shared }
    var isAvailable: Bool { SeedVR2Model.weightsPresent && MTLCreateSystemDefaultDevice() != nil }
    var missingReason: String {
        return String(localized: "The SeedVR2 model is not installed. Download the weights (about 4.7 GB) with “Set up model…” to choose it.")
    }
    var sizeCheck: (@Sendable (Int, Int, Int, Int) -> Bool)? {
        guard SeedVR2Model.weightsPresent else { return nil }
        if video {
            return H3SeedVR2Restorer.videoSizeCheck(modelDirectory: VideoUpscaler.seedVR2ModelDirectory,
                                                    windowFrames: SeedVR2VideoWindow.chosen.windowFrames)
        }
        return H3SeedVR2Restorer.sizeCheck(modelDirectory: VideoUpscaler.seedVR2ModelDirectory)
    }
    var recordedWindow: SeedVR2VideoWindow? { video ? SeedVR2VideoWindow.chosen : nil }
    var apiFields: [String: Any] {
        guard video else { return [:] }
        // How it cuts the video (appendix A.10's choice; fixed).
        let window = SeedVR2VideoWindow.chosen
        return ["window_frames": window.windowFrames, "overlap_frames": window.overlapFrames,
                "blend": window.blend ? "hann" : "cut"]
    }
    func makeScaler(_ job: UpscaleJob) throws -> ChunkedFrameScaler {
        guard SeedVR2Model.weightsPresent else { throw VideoUpscale.UpscaleError.unavailable(label) }
        let restorer: H3SeedVR2Restorer
        do {
            restorer = try H3SeedVR2Restorer(modelDirectory: VideoUpscaler.seedVR2ModelDirectory)
        } catch {
            throw VideoUpscale.UpscaleError.cannotWrite(error.localizedDescription)
        }
        if video {
            let window = SeedVR2VideoWindow.chosen
            let requirements = restorer.videoRequirements(inputWidth: job.inputWidth, inputHeight: job.inputHeight,
                                                          outputWidth: job.width, outputHeight: job.height,
                                                          windowFrames: window.windowFrames)
            guard requirements.supported else { throw VideoUpscale.UpscaleError.cannotWrite(requirements.reason) }
            do {
                // The length is left unknown (0): the frame count from the
                // duration can be off by one, and the session moves its
                // last window back onto the final frame on `isLast` anyway.
                return SeedVR2ChunkScaler(session: try restorer.openVideoSession(inputWidth: job.inputWidth, inputHeight: job.inputHeight,
                                                                                 outputWidth: job.width, outputHeight: job.height,
                                                                                 totalFrames: 0, settings: window.engineSettings),
                                          isCancelled: job.isCancelled)
            } catch {
                throw VideoUpscale.UpscaleError.cannotWrite(error.localizedDescription)
            }
        }
        let requirements = restorer.requirements(inputWidth: job.inputWidth, inputHeight: job.inputHeight,
                                                 outputWidth: job.width, outputHeight: job.height)
        guard requirements.supported else { throw VideoUpscale.UpscaleError.cannotWrite(requirements.reason) }
        do {
            return SeedVR2FrameScaler(session: try restorer.openSession(inputWidth: job.inputWidth, inputHeight: job.inputHeight,
                                                                        outputWidth: job.width, outputHeight: job.height),
                                      isCancelled: job.isCancelled)
        } catch {
            throw VideoUpscale.UpscaleError.cannotWrite(error.localizedDescription)
        }
    }
}

/// How SeedVR2 video cuts a video into windows: `windowFrames` (4n+1) per
/// window, `overlapFrames` of them shared with the next, and whether the
/// shared frames cross-fade (Hann) or switch over. Recorded with the video.
struct SeedVR2VideoWindow: Hashable, Codable {
    var windowFrames: Int
    var overlapFrames: Int
    var blend: Bool

    /// What the app runs: the configuration appendix A.10 chose (17 frames,
    /// 5 shared and cross-faded: a switch-over left a visible step at every
    /// window, 5-frame windows were worse than per frame, 29 frames don't
    /// fit 24 GB at 1344x768).
    static let standard = SeedVR2VideoWindow(windowFrames: 17, overlapFrames: 5, blend: true)

    /// `standard`, unless the developer environment variables
    /// H3_SV2_VIDEO_WINDOW / H3_SV2_VIDEO_OVERLAP / H3_SV2_VIDEO_BLEND (0/1)
    /// name another valid one (for comparisons; not a user setting).
    static var chosen: SeedVR2VideoWindow {
        let env = ProcessInfo.processInfo.environment
        guard env["H3_SV2_VIDEO_WINDOW"] != nil || env["H3_SV2_VIDEO_OVERLAP"] != nil || env["H3_SV2_VIDEO_BLEND"] != nil else {
            return standard
        }
        let other = SeedVR2VideoWindow(windowFrames: env["H3_SV2_VIDEO_WINDOW"].flatMap(Int.init) ?? standard.windowFrames,
                                       overlapFrames: env["H3_SV2_VIDEO_OVERLAP"].flatMap(Int.init) ?? standard.overlapFrames,
                                       blend: env["H3_SV2_VIDEO_BLEND"].map { $0 != "0" } ?? standard.blend)
        return other.engineSettings.isValid ? other : standard
    }

    /// The engine's form, with the per-frame path's seed.
    var engineSettings: H3SeedVR2VideoSettings {
        H3SeedVR2VideoSettings(windowFrames: windowFrames, overlapFrames: overlapFrames, blend: blend, seed: 42)
    }

    /// "17 frames (5 shared, cross-faded)", for the record.
    var label: String {
        blend ? String(localized: "\(windowFrames) frames (\(overlapFrames) shared, cross-faded)")
            : String(localized: "\(windowFrames) frames (\(overlapFrames) shared, switched over)")
    }
}

/// SeedVR2 on windows of frames through the engine's temporal path (the
/// same contract as SwiftVR's chunks): a window takes a minute or more, so
/// Cancel is read at every phase step.
final class SeedVR2ChunkScaler: ChunkedFrameScaler {
    let session: H3SeedVR2Restorer.VideoSession
    let isCancelled: () -> Bool
    init(session: H3SeedVR2Restorer.VideoSession, isCancelled: @escaping () -> Bool) {
        self.session = session
        self.isCancelled = isCancelled
    }
    var chunkFrames: Int { max(1, session.nextChunkFrames) }
    func process(_ frames: [CVPixelBuffer], isLast: Bool, pool: CVPixelBufferPool,
                 progress: @escaping (Double) -> Void) throws -> [CVPixelBuffer] {
        do {
            return try session.process(frames, isLast: isLast, pool: pool) { [session, isCancelled] share in
                if isCancelled() { session.cancel() }
                progress(share)
            }
        } catch H3VSRError.cancelled {
            throw VideoUpscale.UpscaleError.cancelled
        }
    }
    func cancel() { session.cancel() }
}

/// SeedVR2 through the engine: one frame at a time, each taking seconds, so
/// Cancel is read at every DiT block.
final class SeedVR2FrameScaler: ChunkedFrameScaler {
    let session: H3SeedVR2Restorer.Session
    let isCancelled: () -> Bool
    init(session: H3SeedVR2Restorer.Session, isCancelled: @escaping () -> Bool) {
        self.session = session
        self.isCancelled = isCancelled
    }
    var chunkFrames: Int { 1 }
    func process(_ frames: [CVPixelBuffer], isLast: Bool, pool: CVPixelBufferPool,
                 progress: @escaping (Double) -> Void) throws -> [CVPixelBuffer] {
        var outputs: [CVPixelBuffer] = []
        for (index, frame) in frames.enumerated() {
            do {
                outputs.append(try session.process(frame, pool: pool) { [session, isCancelled] share in
                    if isCancelled() { session.cancel() }
                    progress((Double(index) + share) / Double(frames.count))
                })
            } catch H3VSRError.cancelled {
                throw VideoUpscale.UpscaleError.cancelled
            }
        }
        return outputs
    }
    func cancel() { session.cancel() }
}
