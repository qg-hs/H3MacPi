import Combine
import CoreVideo
import Foundation
import H3Upscale
import Metal
import SwiftUI

/// VideoUpscaler.swiftVR and .swiftVRFourX: SwiftVR through the engine
/// (h3_vsr.h), directly or restored at 4x and brought down.
struct SwiftVRUpscaler: UpscalerMethod {
    let id: VideoUpscaler
    private var fourX: Bool { id == .swiftVRFourX }
    var label: String {
        fourX ? String(localized: "SwiftVR, restore at 4x then shrink (gentler texture)")
              : String(localized: "SwiftVR (AI video super-resolution)")
    }
    var detail: String {
        fourX ? String(localized: "SwiftVR restores at 4x and the frames are brought down to the chosen size with the same method as the standard enlargement. It redraws eyes and brows less, with a gentler texture truer to the source. When the 4x intermediate does not fit the GPU's memory it is restored as overlapping tiles. About five times SwiftVR's time (about 4 minutes for 5 s of 544×960 at 2x on an M5).")
              : String(localized: "An AI model that looks at the whole video at once (SwiftVR, based on Wan2.2) enlarges it while drawing texture and detail back in. It works 24 frames at a time and takes far longer than Real-ESRGAN (about a minute for a 5-second video on an M5). Its weights are not bundled: the app downloads the version its publisher declared under the Apache License 2.0 (checked by SHA-256) and converts it.")
    }
    var model: (any UpscalerModel)? { SwiftVRKit.shared }
    var isAvailable: Bool { VideoUpscaler.swiftVRCachePath != nil && MTLCreateSystemDefaultDevice() != nil }
    var missingReason: String {
        if SwiftVRModel.originalRemoved {
            return String(localized: "The converted cache can no longer be used and the original weights were deleted (for example, an app update changed the cache format). Download the weights again and convert them with \"Set up model…\" to choose it.")
        }
        if SwiftVRModel.weightsPresent {
            return String(localized: "SwiftVR's weights are here but not converted for this Mac. Convert them with \"Set up model…\" to choose it.")
        }
        return String(localized: "The SwiftVR model is not installed. Download its weights (about 20 GB) and convert them with \"Set up model…\" to choose it.")
    }
    var sizeCheck: (@Sendable (Int, Int, Int, Int) -> Bool)? {
        guard let cachePath = VideoUpscaler.swiftVRCachePath else { return nil }
        return H3VideoSuperResolver.sizeCheck(modelDirectory: VideoUpscaler.swiftVRModelDirectory,
                                              int8: cachePath.hasSuffix("int8.h3vc"))
    }
    func makeScaler(_ job: UpscaleJob) throws -> ChunkedFrameScaler {
        guard let cachePath = VideoUpscaler.swiftVRCachePath else { throw VideoUpscale.UpscaleError.unavailable(label) }
        let resolver: H3VideoSuperResolver
        do {
            resolver = try H3VideoSuperResolver(modelDirectory: VideoUpscaler.swiftVRModelDirectory, cachePath: cachePath)
        } catch {
            throw VideoUpscale.UpscaleError.cannotWrite(error.localizedDescription)
        }
        // Generate at 4x then shrink: restore at 4x (in tiles when the frame
        // is large), or at 3x or 2x where the engine or the writer's limit
        // stops that; the size asked for when none of them is larger.
        var engineWidth = job.width, engineHeight = job.height
        if fourX {
            for large in [UpscaleFactor.four, .three, .two] where large.rawValue > job.factor.rawValue {
                let (w, h) = large.size(width: job.inputWidth, height: job.inputHeight)
                if w <= VideoUpscale.maximumSide && h <= VideoUpscale.maximumSide &&
                    resolver.requirements(inputWidth: job.inputWidth, inputHeight: job.inputHeight,
                                          outputWidth: w, outputHeight: h).supported {
                    engineWidth = w; engineHeight = h
                    break
                }
            }
        }
        let requirements = resolver.requirements(inputWidth: job.inputWidth, inputHeight: job.inputHeight,
                                                 outputWidth: engineWidth, outputHeight: engineHeight)
        guard requirements.supported else { throw VideoUpscale.UpscaleError.cannotWrite(requirements.reason) }
        do {
            let direct = VSRChunkScaler(session: try resolver.openSession(inputWidth: job.inputWidth, inputHeight: job.inputHeight,
                                                                          outputWidth: engineWidth, outputHeight: engineHeight),
                                        isCancelled: job.isCancelled)
            return engineWidth == job.width ? direct
                : HalvingChunkScaler(inner: direct, largeWidth: engineWidth, largeHeight: engineHeight)
        } catch {
            throw VideoUpscale.UpscaleError.cannotWrite(error.localizedDescription)
        }
    }
}

/// SwiftVR through the engine: 28 frames, then 24 at a time. A chunk
/// takes seconds, so Cancel is read at each DiT block (`isCancelled`) and
/// stops the engine there.
final class VSRChunkScaler: ChunkedFrameScaler {
    let session: H3VideoSuperResolver.Session
    let isCancelled: () -> Bool
    init(session: H3VideoSuperResolver.Session, isCancelled: @escaping () -> Bool) {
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

/// SwiftVR's "generate at 4x then shrink": the engine restores to 4x, and each frame
/// is brought down to the asked-for size with the standard resize. Gentler
/// than a direct 2x on soft sources (UPSCALE_PLAN appendix A.3), at about
/// four times the time. When the 4x frame does not fit the GPU's memory in
/// one piece the engine restores it as overlapping tiles and blends them.
final class HalvingChunkScaler: ChunkedFrameScaler {
    let inner: ChunkedFrameScaler
    private let largeWidth: Int, largeHeight: Int
    private var largePool: CVPixelBufferPool?
    private let resizer = VImageScaler()
    init(inner: ChunkedFrameScaler, largeWidth: Int, largeHeight: Int) {
        self.inner = inner
        self.largeWidth = largeWidth
        self.largeHeight = largeHeight
    }
    var chunkFrames: Int { inner.chunkFrames }
    func process(_ frames: [CVPixelBuffer], isLast: Bool, pool: CVPixelBufferPool,
                 progress: @escaping (Double) -> Void) throws -> [CVPixelBuffer] {
        if largePool == nil {
            let attributes: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: largeWidth,
                kCVPixelBufferHeightKey as String: largeHeight,
                kCVPixelBufferMetalCompatibilityKey as String: true,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:],
            ]
            var made: CVPixelBufferPool?
            CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &made)
            largePool = made
        }
        guard let largePool else {
            throw VideoUpscale.UpscaleError.cannotWrite(String(localized: "Couldn't enlarge a frame"))
        }
        let large = try inner.process(frames, isLast: isLast, pool: largePool, progress: progress)
        var outputs: [CVPixelBuffer] = []
        for frame in large {
            var halved: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &halved)
            guard let halved else {
                throw VideoUpscale.UpscaleError.cannotWrite(String(localized: "Couldn't enlarge a frame"))
            }
            try resizer.scale(frame, into: halved)
            outputs.append(halved)
        }
        return outputs
    }
    func cancel() { inner.cancel() }
}
