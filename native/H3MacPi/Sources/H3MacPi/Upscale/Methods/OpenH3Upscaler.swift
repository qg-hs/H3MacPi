import Combine
import Foundation
import Metal
import SwiftUI

/// VideoUpscaler.openH3: H3 itself regenerating the clip from its latent
/// (OpenH3Regenerate.swift). Not a frame scaler.
struct OpenH3Upscaler: UpscalerMethod {
    let id = VideoUpscaler.openH3
    var label: String { String(localized: "Open-H3 regeneration (redrawn by H3, up to 1344×768; very slow, experimental)") }
    var detail: String {
        String(localized: "Lets H3 itself redraw the video. The latents of the generation are widened onto a larger grid by Open-H3’s latent upscaler, noised back to the strength chosen, and generated again in just two or three steps with NVIDIA’s Open-H3 refiner LoRA and LightX2V Turbo v1.2. Pattern and texture come out at the quality of H3’s own generation, and the generation’s settings (prompt, seed) are carried over. The size stays within H3’s limit (1344×768 pixels), and only videos this app generated (with a latent file) qualify. About 12 minutes for 5 seconds at 1344×768 on an M5, with a generation’s memory (about 15 GB). The weights are not bundled: they are downloaded and checked against the source’s record, and the refiner LoRA is extracted on this Mac. Experimental.")
    }
    var model: (any UpscalerModel)? { OpenH3Kit.shared }
    var regeneratesFromLatent: Bool { true }
    var isAvailable: Bool { OpenH3Model.ready && MTLCreateSystemDefaultDevice() != nil }
    var missingReason: String {
        if OpenH3Model.upsamplerPresent && OpenH3Model.refinerPresent {
            return String(localized: "The LightX2V Turbo v1.2 file is missing. Download it with “Set up model…” to choose this.")
        }
        return String(localized: "The Open-H3 model is not installed. Download the merged LoRA (about 12.5 GB) and the latent upscaler with “Set up model…” and extract the refiner LoRA to choose this.")
    }
    func makeScaler(_ job: UpscaleJob) throws -> ChunkedFrameScaler {
        // Not a frame scaler: GenerationViewModel.runOpenH3Regeneration.
        throw VideoUpscale.UpscaleError.unavailable(label)
    }
}
