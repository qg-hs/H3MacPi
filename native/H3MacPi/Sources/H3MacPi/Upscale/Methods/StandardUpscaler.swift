import Accelerate
import CoreVideo
import Foundation

/// VideoUpscaler.standard: the same high-quality resize as the ×2 sizes.
struct StandardUpscaler: UpscalerMethod {
    let id = VideoUpscaler.standard
    var label: String { String(localized: "Standard (high-quality resize)") }
    var detail: String {
        String(localized: "The same enlargement as the ×2 sizes: smooth, keeping the video's look as it is. Runs on the CPU.")
    }
    var isAvailable: Bool { true }
    /// A resizer at Same size would change nothing; it goes on as far as a side allows.
    var factorFloor: Double { 1.1 }
    var factorCeiling: Double { UpscaleFactor.maximum }
    func makeScaler(_ job: UpscaleJob) throws -> ChunkedFrameScaler { PerFrameChunkAdapter(VImageScaler()) }
}

/// VideoUpscaler.standard: vImage's Lanczos on the CPU.
struct VImageScaler: FrameScaler {
    func scale(_ source: CVPixelBuffer, into destination: CVPixelBuffer) throws {
        CVPixelBufferLockBaseAddress(source, .readOnly)
        CVPixelBufferLockBaseAddress(destination, [])
        defer {
            CVPixelBufferUnlockBaseAddress(source, .readOnly)
            CVPixelBufferUnlockBaseAddress(destination, [])
        }
        guard let input = CVPixelBufferGetBaseAddress(source),
              let output = CVPixelBufferGetBaseAddress(destination) else {
            throw VideoUpscale.UpscaleError.cannotWrite(String(localized: "Couldn't enlarge a frame"))
        }
        var from = vImage_Buffer(data: input,
                                 height: vImagePixelCount(CVPixelBufferGetHeight(source)),
                                 width: vImagePixelCount(CVPixelBufferGetWidth(source)),
                                 rowBytes: CVPixelBufferGetBytesPerRow(source))
        var to = vImage_Buffer(data: output,
                               height: vImagePixelCount(CVPixelBufferGetHeight(destination)),
                               width: vImagePixelCount(CVPixelBufferGetWidth(destination)),
                               rowBytes: CVPixelBufferGetBytesPerRow(destination))
        // Four 8-bit channels in any order: BGRA scales as ARGB does.
        guard vImageScale_ARGB8888(&from, &to, nil,
                                   vImage_Flags(kvImageHighQualityResampling | kvImageEdgeExtend)) == kvImageNoError else {
            throw VideoUpscale.UpscaleError.cannotWrite(String(localized: "Couldn't enlarge a frame"))
        }
    }
}
