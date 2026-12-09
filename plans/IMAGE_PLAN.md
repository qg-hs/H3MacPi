# Still-image generation (MiniMax H3 Image) and gallery — implementation plan

English | [简体中文](IMAGE_PLAN.zh-Hans.md) | [繁體中文](IMAGE_PLAN.zh-HK.md)

Created 2026-11-14 (baseline commit main 04ceaec). This takes the design document "H3MacPi still-image generation and gallery implementation plan" (design version 1.0, same day) and makes it concrete against the current H3MacPi code and the upstream distributions. The design document's policy (video is the initial mode, model names are stated explicitly per use, images and latents are saved as a set, the product version needs no Python) is unchanged. What changes is the scope of work on the inference side, the handling of the VAE, the image sizes, and the positioning of direct latent reuse.

- Official code: https://github.com/MiniMax-AI/MiniMax-H3-Image (sha `40850901`. No model code, only a README and HTTP client examples)
- Official weights: https://huggingface.co/MiniMaxAI/MiniMax-H3-Image (sha `5f904730`, 204 GB total)
- ComfyUI-format weights: https://huggingface.co/Comfy-Org/MiniMax-H3-Image (sha `0bb149f5`)
- Baseline implementation: https://github.com/Anionex/h3-image-mlx (`eccdf321`, Apache-2.0. The three Metal kernels are MIT)
- P-H3-Image: https://huggingface.co/PrunaAI/P-H3-Image-Comfy (sha `44a0fb73`), diffusers version https://huggingface.co/PrunaAI/P-H3-Image (sha `7f98acef`)
- Implementations read to confirm the algorithm: diffusers main `43e30028`, ComfyUI master `eee59185`

In this document, "confirmed" means that the H3MacPi code was read directly, and for upstream, the source, configuration, and safetensors headers at the relevant commit were read. The code was not run, and the weight bodies were not obtained. Unverified points are collected in chapter 9.

## 1. Conclusions

1. **The image DiT does not need a port; extending the existing `h3_dit` is enough.** The official H3 Image DiT has the same shape as the video version (50 layers, hidden 5376, 56 heads × 128, and the same tensor names), and the existing engine can already read curve-format AdaLN and ComfyUI INT8 + ConvRot. What needs to be added is the "path without audio" and the "per-step PDD heads".
2. **The image VAE decoder is not convolutional but ViT-based**, in the same lineage as the existing video decoder. Making the constants variable is enough.
3. **The text encoder is the same file as the video version** (sha256 match). Validation of the sharing is done.
4. **The official model is designed to generate at 4MP and above**, and the video canvas upper bound (600,000 px) is below that supported range. The design document's "initial size on the order of 1024" and "direct latent reuse at matching size" both depend on phase 0 measurements.
5. **Direct latent reuse goes last.** What can be skipped is only the VAE encode of one frame; pixels are still needed for the Qwen vision encoder. Only latent saving is included from the start.

## 2. Confirmed facts

### 2.1 Official H3 Image configuration

**DiT** (`transformer/config.json`, diffusers `transformer_minimax_h3_image.py`)

- 50 layers, hidden 5376, 56 heads × 128 (internal 7168), SwiGLU FFN 14336, token refiner 2 layers, patch (1,2,2), input/output 24ch (row 96 dimensions), text 5120 dimensions, 33.1B. `audio_enabled: false`, and there are no audio projections or outputs.
- Single-stream self-attention. The columns are `[text | reference images | generated image]`.
- Time is t = 1 − σ. There is no guidance embedding. AdaLN is 6 parts × 5376 × 3 modalities = 96768 rows, with modality 0 for images and 1 for text. Text rows use the same t as generated rows. Reference image rows are fixed at σ = 0.001.
- RoPE has 3 axes. On the t axis, text is 0..N−1, references are N, N+1, …, and the generated image follows. h/w is area-normalized `(i/√(h·w) + (1 − n/√(h·w))/2)·32`.
- The output goes through the shared `final_layer.norm`, then through head i dedicated to step i.

**Sampler (PDD)**

- 6 steps fixed, σ = 1.0, 0.9675236940383911, 0.8875485062599182, 0.75, 0.5327739119529724, 0.23200887441635132, 0.0. No shift is applied. There is no CFG or negative prompt.
- The update is `x += (σ − σ_next)·v` (v points toward the data, F32). The initial noise is F32 [1,24,1,H/16,W/16].
- Head storage differs by distribution. The official `pdd_fused_heads.safetensors` has `video_out.weight` F32 [6,96,5376] and `bias` [6,96], i.e. six complete heads. The Comfy-Org version has `final_layer.video_out` [576,5376], where the first 96 rows are a complete head and the remaining 5 are differences from the first (step k ≥ 1 is head[0] + head[k]). Verified numerically against the official six (appendix A.1). The metadata holds `pdd_steps` and `pdd_sigmas`.

**Text encoder**

- Qwen3-VL 32B's `hidden_states[50]` (no final norm), hidden 5120. No chat template or special tokens; the prompt is tokenized as is and truncated at 4096 tokens.
- When editing, `"Picture i: "` (no angle brackets) and a vision block are prepended for each reference. P-H3 and the existing H3MacPi use `"<Picture i>: "`, a different format.

**VAE**

- The encoder uses the same causal 3D CNN as video ([128,256,256,512,512,1024], 2 layers per stage) with 1 frame. Latent 24ch, spatial 1/16, normalized with `latents_mean/std` (24 values each).
- The decoder is a 2D ViT. 24 layers, 16 heads × 64 = 1024 dimensions, 4 register tokens + 1 zero token, 2-axis RoPE (theta 100, rope_dim_ratio 0.5), LayerScale, `proj_out` 768 = 3·16·16. The output is denormalized with the ImageNet mean/std.
- Tiled decoding (256 px, overlap 64 px or more) is enabled by default. Disabling it changes the output.

**Resolution**

- Both sides are multiples of 32. The diffusers default is 2048×2048. Specifications below 4MP are generated on a 4MP canvas with the same aspect ratio and then downscaled. The effective range is about 4–20MP, recommended 16MP. The API minimum is 655,360 px, aspect ratio 1:3–3:1.
- h3-image-mlx is 256–4096, default 1024².

### 2.2 Distributions

| Source | DiT | AdaLN | PDD heads | VAE | Text |
| - | - | - | - | - | - |
| MiniMaxAI/MiniMax-H3-Image | BF16 12 shards 66.28 GB, original-format keys | Dense (`time_embedder` + 50 projections) | Separate file, 6 complete | F32 2.34 GB | BF16 14 shards 66.73 GB |
| Comfy-Org/MiniMax-H3-Image | Single file. bf16 40.2 GB / int8_convrot 21.0 GB / w4a8 12.5 GB | Curve format `adaln_t_table` [1025,8] | Inside the DiT, first + differences | fp16 1.17 GB | Same file as `Comfy-Org/MiniMax-H3` |

- For the official image and video versions (`MiniMaxAI/MiniMax-H3`, sha `0919fb68`), the sizes and sha256 of all 23 files in `text_encoder/`, 4 in `tokenizer/` and 7 in `processor/` match.
- The VAE matches in `latent_channels`, `latents_mean/std` and encoder configuration. Encoder weights were confirmed down to byte equality for 4 tensors (`encoder.conv_in.bias`, `conv_out.bias`, `norm_out.weight`, `quant_conv.weight`).
- INT8 targets 50 blocks × 4 linears (`qkv_proj`, `out_proj`, `fc1`, `fc2`). The format is `X.weight` (I8), `X.weight_scale` (F32), `X.comfy_quant` (`{"format":"int8_tensorwise","convrot":true,"convrot_groupsize":256}`). The token refiner stays BF16.
- h3-image-mlx uses the Comfy-Org int8_convrot version and fp16 VAE by default, with sha256 and revision pinned in `weights.json`.

### 2.3 H3MacPi current state (04ceaec)

**Things that can be used as is**

- The DiT constants and tensor names are the same: `H3_DIT_BLOCKS 50`, `H3_DIT_HIDDEN 5376` (`src/model/h3_dit_schedule.h`), `condition_proj`, `token_refiner.blocks.{0,1}`, `rope.inv_freq`, `video_patch_proj`, `final_layer.{norm,video_out}` (`src/model/h3_dit_setup.c:48-63, 124, 584-596`).
- The RoPE spatial position formula is the same: `h3_frame_grid` (`src/core/h3_host.c:298`).
- Curve-format AdaLN: reads `adaln_t_table` and `blocks.N.adaln_proj.linear` (`src/model/h3_adaln_curve.c:31, 314`). There is also a check for when a ComfyUI-derived checkpoint embeds the curve (`h3_adaln_curve_in_dir`).
- ComfyUI INT8 + ConvRot: from `src/io/h3_weights.c:571` and `src/io/h3_quant.c:417`. It can also be read with SSD streaming (`src/model/h3_dit_weights.c:255`).
- Text-only path: `h3_tokenizer_encode` → `h3_text_encode_bf16` (the first 50 layers of Qwen3-VL, `src/core/h3.c:1185-1193`).
- Custom sigma sequence: `h3_params.video_sigmas` (`include/h3.h:277`) and the Euler update.
- `0.999·x + 0.001·noise` for reference conditioning: `h3_augment_span` (`src/core/h3_conditioning.c:596`). The same formula as upstream's reference handling.
- The video VAE decoder is ViT-based, tile 256 px, overlap 64 px (`src/model/h3_video_vae.c:14-32`). The same lineage as the image decoder.
- The model family table (`src/model/h3_model_family.c:14`). The existing mechanism for fixing step counts and validating capabilities on the engine side.
- Reference material copying: `ProjectFiles.importReference` (`Projects.swift:494`). Form inputs are automatically imported into `references/` on save and generation, and failures remain in `failedReferenceImports` (`Projects.swift:1250-1274`).
- Precedent for feeding a generated result back as input: `useVideoAsReference` (`Projects.swift:1404`) and API `/api/project/use-as-reference`.
- Precedent for sharing files without increasing size: when adding Ref2VA, clone from FL2VA (`ModelAddRef2VA.swift:76`, APFS clone).

**Assumptions that block image generation**

- `h3_load_dir` requires `FL2VA/transformer`, `FL2VA/video_vae/source`, `FL2VA/audio_vae` (`src/core/h3.c:104-109`).
- `h3_generate` rejects fewer than 22 frames (`src/core/h3.c:466`). `h3_layout_build` rejects `frame_count < 5` (`src/core/h3_host.c`). The design document's "we do not take the approach of passing frame count 1" does not pass in the first place.
- The DiT assumes audio. It reads `final_layer.audio_out` unconditionally (`src/model/h3_dit_setup.c:598`) and rejects zero audio rows (`src/model/h3_dit.c:628`). `h3_dit_forward` and each denoise function take audio latents as arguments.
- The video VAE decoder shape is fixed by `enum` constants (`HIDDEN 2048`, `LAYERS 36`, `HEADS 32`, `ROPE_HALF 24`, `OUTPUT_PATCH 3·4·16·16`).
- There is no image export on the C side (in `src/io` there are only `h3_av_read_image_f32` and MP4 export).
- The app's model selection is one: `activeModelID` (`ModelLibrary.swift:228, 234`). One `H3Engine` per window (`GenerationViewModel.swift:791`).
- `ProjectDraft` is a video-only structure with required keys such as seconds, steps and compute method (`Projects.swift:67-83`).
- A project's generated-item list is `*.mp4` directly under the root and a same-named `.json` (`ProjectFiles.videos`, `Projects.swift:635`). The empty untitled project check is `containsVideo` (`Projects.swift:620`), and its callers are cleanup at startup (`Projects.swift:397`) and on close (`Projects.swift:1020`).
- The video canvas upper bound is 600,000 px, sides 256–1344 (`GenerationModels.swift:54-56`). The largest presets are 960×544 and 768×768.
- The project registry is only 10 "recent items" (`ProjectStore.maxRecents`, `Projects.swift:256`).

## 3. Points changed from the design document

| Design document | Change | Reason |
| - | - | - |
| §3 Port image-specific processing from h3-image-mlx | Add a no-audio path and PDD heads to the existing `h3_dit`. Use h3-image-mlx only as a numerical comparison baseline | The DiT has the same shape, and the loader already supports it (2.3) |
| §3 Dedicated implementation for the official image 2D decoder | Make the shape of the video decoder (`h3_video_vae.c`) variable and share it. Do not pass temporal chunking | Both are ViT-based. The differences are layer count, dimensions, RoPE ratio and output patch |
| §8 Add the image DiT to `src/model` | New files limited to PDD, layout, and the image entry point | Same as above |
| §11 Verify encoder file sharing | The official distribution is confirmed by sha256 match. Verify the match at install time and copy | 2.2 |
| §4 Initial image size on the order of 1024 | Decide in phase 0 by comparing 1024² and 2048². Default candidates are 2048² (official default) and 1024² (h3-image-mlx default) | Official generates below 4MP at 4MP and downscales |
| §6, §10.1 Use latents directly at matching size (512×512, 672×384) | After checking in phase 0 whether "images generated at video size are usable quality", decide whether to start. The phase order is after integration | The video canvas is below the official supported range (655,360 px and above) |
| §9 Stage 3 (latent handoff) → Stage 4 (integration) | Integration first, latent handoff later | Small effect, premises unconfirmed |
| §2 P-H3-Image is an H3-derived image model | Treat it as a derivative of video FL2VA. The DiT uses the existing path with the audio branch | 5.6 |
| §7 Compatibility with the old app is a separate issue | Added keys are optional, so the old version can open it. However, add a measure for data being deleted by the old version's startup cleanup | Chapter 7 |

## 4. First distribution to support

**The Comfy-Org int8_convrot DiT (21.0 GB) + fp16 VAE (1.17 GB) + the text encoder of an existing video model** are the first target.

- It maps directly onto the existing loader's format (single safetensors, INT8 + ConvRot, curve-format AdaLN).
- The baseline implementation h3-image-mlx uses the same files, so stage outputs can be compared directly.
- The official BF16 (66 GB, dense AdaLN, per-head files) comes after. It should fit the existing dense AdaLN path and int8 attention cache generation, but PDD heads are read differently.
- w4a8 (`asym_w4a8_int8`, 16-value codebook) is out of scope because the existing loader does not have it.

The model folder uses a layout separate from the video model (e.g. `image/transformer/`, `image/vae/`, `text_encoder/`, `tokenizer/`). Do not disguise it as `FL2VA/`. `ModelDetailView.swift` and `ModelManagerView.swift` decide their display by the presence of `FL2VA`/`Ref2VA`, so split this into per-use checks.

## 5. Implementation phases

### Phase 0: Fix the baseline and early checks

Finish the checks that decide whether and how far to proceed first.

1. **Loader** (done, appendix A.1): Open the header of the Comfy-Org int8_convrot DiT with `h3_gguf_inspect` (`include/h3.h:637`) and the weight store. Record whether the existing curve loading accepts `adaln_t_table` [1025,8], and where it stops because `final_layer.video_out` [576,5376] and `audio_patch_proj` are missing.
2. **Size and quality** (done, appendix A.2): Generate 768×768, 960×544, 1024² and 2048² with h3-image-mlx using the same prompt and seed, and compare. Decisions: the default size for image mode, presets, and whether to offer generation at video size as "a start image for video".
3. **Baseline outputs** (done, appendix A.3): For comparison, save the token sequence, initial noise (shared as a file. F32 normal random numbers from numpy PCG64 do not match `h3_rng`), text embeddings, refiner output, latents at each step, final latent, and decoded image. h3-image-mlx writes `embedding.safetensors` and `latent.safetensors` for each stage, so use those.
4. **License** (done, appendix A.4): Read the image version's LICENSE and NOTICE and settle the covered regions, display obligations and redistribution conditions (chapter 8).

Completion criteria: the results of 1–4 are in this document's appendix, and the default size and the handling of direct latent reuse are decided.

### Phase 1: App foundation

Can start without waiting for inference. Import existing image files as "generated images" and take them through one full round.

Status: implemented (branch `image-phase1`, 2026-11-15). Results and changes from the description below are in appendix B.

**Mode and draft**

- Add `GenerationKind { video, image }` to `GenerationModels.swift`. `CreationMethod.image` (`GenerationModels.swift:275`, "input an image to make a video") keeps its name and meaning.
- Create an image-specific size type separate from `SizeProfile` (`ImageSizeProfile`). Share `AspectShape`. Do not bring in 2× upscaling or `customMaxPixels`.
- Add optional `generationKind: String?` and `imageDraft: ImageDraft?` to `ProjectFile` (`Projects.swift:126`). `ImageDraft` is prompt, model ID, size, seed, count. Do not touch `ProjectDraft`. `version` stays 1.
- Add `generationKind` and image-specific public state (`imagePrompt` etc.) to `GenerationViewModel`, and write image versions of `currentDraft`/`applyDraft` (`Projects.swift:677, 714`). Route `requestGenerate` (`Projects.swift:824`) and Enter/the generate button (`CreationFormView.swift:473, 767`) to the current mode.

**Model selection**

- Add optional `kind: String?` (nil means video) to `H3ModelEntry` (`ModelLibrary.swift:67`). Saved lists can be read as is.
- Add `activeImageModelID` to `ModelLibrary` (a separate UserDefaults key). `activeModel` stays for video.
- Have separate engines for video and images. `loadModel` (`GenerationViewModel.swift:791`) stays for video, and the image engine is created the first time it is needed in image mode.

**Prompt field**

- At the start of the toolbar of `promptSection` (line 465) in `CreationFormView.swift`, put the `video`/`photo` menu and a model-name chip. Use `composerChip` (line 684).
- In image mode, do not show `topRow`'s "how to create", `imageInputSection`, `continuationSection`, `lipSyncSection`, `durationMenu`, the 2× upscale in `sizeMenu`, or `continueButtons`. Read `batchMenu` as the number of images (1 initially).
- `statusText`'s estimate and `validationMessage` (`GenerationViewModel.swift:994`) get image branches. When no model is installed, show "Add an image model".
- Keep presets (`SettingsPresets.swift`) targeting only video settings.

**Saving**

- Place `images/<yyyyMMdd-HHmmss_seedN>.png`, a same-named `.json` (`ProjectImageRecord`), and `.latent.safetensors`. Match the naming rule to `videoBaseName` (`Projects.swift:604`).
- Write under a temporary name, and move to the final name only after the PNG and record are both ready. If only the latent save fails, keep the image and write `latent: nil` and the reason in the record.
- `ProjectImageRecord` fields: assetID, PNG hash, model (display name, source, revision, weight fingerprint), prompt, seed, steps, sigma sequence, pixel size at generation, latent size, latentSpaceID, normalization identity, dtype, layout, generation time, app version.
- Replace `containsVideo` with "whether there are generated items" (mp4, or PNGs in `images/`), and fix the two callers. Keep the behavior of excluding `references/` as is.
- AI-generated indication: video is tagged with `GenerationMetadata.tag` (`GenerationViewModel.swift:1467`). Add PNG embedding to `GenerationMetadata.swift` and `AIDisclosure.swift`.

**Gallery and handoff**

- Extend `ProjectVideosSheet` (`ProjectViews.swift:333`), `VideoThumbnail` (line 682) and `VideoNode` (line 727) into `GalleryAsset` that lists images and videos side by side. Keep the video parent-child relationship (concatenated clips) handled by `VideoNode`.
- Create thumbnails lazily as reduced images and place them in `images/.thumbnails/` as a regenerable cache.
- Add image display to `PreviewPane.swift`. `resultURL` assumes video, so separate the display target for images and videos.
- Handoff has three forms like `useVideoAsReference`.
  - Create a video from this image: `generationKind = .video`, `creationMethod = .image`, `imageInputMode = .firstLastFrame`, `firstFramePath = image`. If the video prompt is empty, insert the image prompt. Do not start generation.
  - Use as the last image: `lastFramePath = image`.
  - Add as a reference image: `imageInputMode = .referenceImage`, add to `referenceImages`. If Ref2VA is missing, guide to `ModelAddRef2VA`.
- Even for images from another project, the existing automatic import copies them into `references/`. In case latents are used, make `importReference` also copy a same-named `.latent.safetensors` and the record.
- Add optional `sourceImage` (assetID of the source image) to the video record (`ProjectVideoRecord`, `Projects.swift:139`).
- "All projects" is limited in the initial version to recent items and directly under `~/Movies/H3MacPi`. Creating a registry is an open item in chapter 9.

**API and localization**

- Add `kind` to `/api/generate` or create `/api/generate-image`, and add images to `/api/result/image` and the `/api/project` list (`GenerationViewModel+API.swift`). Update `docs/API.md` and `docs/API.md`.
- Add strings to `Localizable.strings` in `Packaging/ja.lproj` and `Packaging/en.lproj`.

Completion criteria: with existing images, mode round-trips, saving, gallery, and handoff to video complete one round. Old projects open as video. An image-only untitled project survives a restart. (Met. Appendix B.2)

### Phase 2: Official image inference

Proceed in the order that can be checked in small steps. Compare each stage with h3-image-mlx's stage outputs.

Status: text-to-image is implemented (branch `image-phase2`, 2026-11-15). Results, changes from the description below, and what was left are in appendix C.

**2a. Image VAE decoder**

- Turn the `enum` constants in `h3_video_vae.c` (`HIDDEN`, `LAYERS`, `HEADS`, `FFN`, `ROPE_HALF`, `OUTPUT_PATCH`) into values of a struct determined from the loaded configuration. Video is 36 layers, 2048, 32 heads, output 3·4·16·16; image is 24 layers, 1024, 16 heads, output 3·16·16, RoPE ratio 0.5.
- The image entry point (`h3_image_vae_decode`) takes a latent [24,H/16,W/16] and runs tiles without the temporal chunks (`CHUNK_LATENT_TIME`, `FIRST_CHUNK_FRAMES`).
- Check: feed upstream's `latent.safetensors`, produce a PNG, and compare with upstream's decode. For video, check regressions with `tests/test_real_video_vae.c` and `tests/test_semantic_vae.c`.
- Check whether the fp16 VAE file can be read after expanding to F32 (the existing one is F32 `video_vae/source`).

**2b. Text**

- Use the existing text-only path as is. It is confirmed that no special tokens are added and that the image DiT works correctly with embeddings from this path (appendix A.3). `h3_tokenizer_encode` does not truncate, so impose the 4096-token limit at the image entry point.
- Compared with upstream's `embedding.safetensors` (BF16, [tokens,5120]) (appendix A.3). Per-token relative error is a median of just under 5%, median cosine similarity 0.999, and most of the difference is due to the weight quantization format (Q4_K_M vs int8). For comparisons from the DiT onward, use the baseline embeddings directly as input.

**2c. Image DiT**

- **Layout**: Add an image construction to `h3_layout_spec` (text, reference images, one generated image, no audio). Use `h3_frame_grid` for positions, with the t axis starting at text_len. Write host-side unit tests in the same form as `tests/test_plan.c`.
- **No-audio path**: Cut loading of `audio_patch_proj` and `final_layer.audio_out`, allocation of audio rows, and audio input/output of `h3_dit_forward` by profile. `h3_dit.c` has 227 places and `h3_dit_setup.c` 85 places mentioning `audio`, and this is the largest work in phase 2. First make only the change to "allow zero audio rows" and confirm that video regressions (`tests/test_real_dit.c`, `tests/test_determinism.c`, `tests/repro_check.c`) do not change before adding images.
- **AdaLN**: Call `h3_dit_schedule_precompute_curve` with image conditions (`visual_condition` only when there are reference images, `audio_condition` 0). Confirm with `h3_dit_schedule_row_map` that text rows use the same t as generated rows and reference rows use the σ = 0.001 row.
- **Identification on import**: `h3_gguf_inspect` reports the image DiT the same as the video H3 DiT (appendix A.1). Identify it as an image model by the absence of `audio_patch_proj.weight`, the row count of `final_layer.video_out.weight` being a multiple of 96 (96 × number of steps), and `pdd_steps` in the `config` metadata, and expose this in `h3_gguf_info`. The video model import path refuses an image DiT.
- **PDD heads**: Read `final_layer.video_out` as [steps,96,5376] and select per step. The Comfy-Org format is expanded to head[0] + head[k] when held. The official `pdd_fused_heads.safetensors` is read as complete heads. New file `src/model/h3_pdd.c`.
- **Sigma sequence**: Use the checkpoint's `pdd_sigmas` metadata. If absent, use the fixed values in 2.1.
- **Family**: Add `H3_FAMILY_H3_IMAGE` (6 steps only, capabilities `H3_CAN_ATTENTION_CACHE | H3_CAN_ADALN_CURVE`) to `h3_model_family.c`, and reject reuse, layer skipping, re-noise, audio shift and custom sigma on the engine side. LoRA comes later.

**2d. Entry point and Swift side**

- Put `h3_image_ctx`, `h3_image_load_dir`, `h3_image_params` (width, height, seed, progress, abort flag, latent save destination, initial noise override) and `h3_image_generate` in `include/h3_image.h`. Results are an RGB8 buffer and a normalized latent. Do not add them to `h3_params`.
- Write the memory preflight (equivalent to `h3_plan_generation`) for images. At 2048², the token count is 4096 image + text.
- Add `H3ImageEngine.swift` to the `H3Engine` module. Share `H3Engine.workQueue` (`H3Engine.swift:470`, currently `private static`) within the module so it does not overlap with video, cache generation or RefMod extraction. Keep App Nap suppression, the autorelease pool, and the order "close the stream after GPU cleanup has finished" (`H3Engine.swift:667-792`) the same.
- Decide the progress stage names and add image entries to the table in `ProgressEstimator.swift:50` and the `TimingCalibration` keys.
- Write PNG on the Swift side with ImageIO.

Completion criteria: each stage matches the baseline with the baseline inputs (after separating BF16 rounding and INT8 quantization differences). On an M5 24GB, generation, abort and regeneration work, and no GPU allocation remains after abort. Video regressions are unchanged.

### Phase 3: Integration

Status: implemented (branch `image-phase3`, 2026-11-15). Results and what was left are in appendix D.

- Multiple windows, API, video generation, image generation and upscaling must not run at the same time.
- Model management: the image install wizard (`ModelDownloadWizardView.swift`, `ModelDownloader.swift`). If a video model is installed, verify sha256 and copy the text encoder and tokenizer, and exclude them from the size estimate. Removal (`ModelRemoval.swift`) checks references from other profiles.
- Image model weights must not remain when switching to video during generation.
- Project move (`ProjectMove.swift`) and delete must move `images/`, latents and thumbnails together.
- Add sources and licenses for models, weights and implementation to `THIRD_PARTY_NOTICES.md` and the model install screen.
- Pass the regression items in design document §10.3.

### Phase 4: Latent handoff (conditional)

Status: after implementing the entry point and comparing, decided not to use it by default (branch `image-phase4`, 2026-11-15). Results are in appendix E.

Start only if phase 0 item 2 shows that "images generated at video size are usable".

- What can be skipped is only the VAE encode of the start/end image (`h3_pooled_video_encode`, `src/core/h3.c:1068`). The estimate is about 8 seconds at 768×768 (measured coefficient for reference video 14.2 µs/pixel-frame, `GenerationViewModel.swift:583`. Measure a single frame separately). The Qwen vision encoder needs the same pixels (`src/core/h3.c:1104-1113`), so image loading remains. For the second and later runs with the same input, the existing condition cache (`H3_CACHE_CONDITIONING`) applies.
- Entry: add `first_frame_latent`/`last_frame_latent` (safetensors paths) to `h3_params`, and instead of `h3_pooled_video_encode`, load them and pass them to `h3_dit_patchify_video`. If the latent grid does not match `h3_latent_canvas(render_width, render_height)`, fall back to the pixel path. Include the latent file in the condition key (`h3_conditioning_key`, `src/core/h3_conditioning.c:376`).
- For loading, refer to the RefMods safetensors check (`src/model/h3_refmod.c`), but keep the paths separate. Do not put it in `.h3lt`.
- Ref2VA references start out of scope because the reference canvas (`h3_reference_image_canvas`) differs from the video size.
- Upstream's reference encode is a sample from the posterior (fixed seed 42) and will not equal H3MacPi's encoder values. Record the difference between the generated latent and the re-encoded latent by the procedure in design document §10.1.

Even if not adopted, keep the latent saving from phase 1 (it can be used for image editing and re-decoding).

### Phase 5: Image editing (reference images and prompt)

Status: implemented (branch `image-phase5`, 2026-11-15). Results and changes from the design below are in appendix F. Per the user's instruction, it was done before P-H3-Image.

Pass one or more reference images and describe the edit in the prompt, and one edited image is produced. The same DiT of H3 Image performs the edit as is (no separate model or LoRA needed).

**Model-side behavior** (read from h3-image-mlx `eccdf32`'s `vision.py`, `ref_vae.py`, `dit.py`. Numbers are checked in 5a)

- Reference images enter through two paths.
  - **Text side**: For each reference, line up `"Picture i: "`, a vision start token, Qwen3-VL vision tokens, and a vision end token, then put the prompt (truncated at 4096 tokens) at the end and pass through the text encoder. The vision tokens are made from an image whose short side is set to 1024 (sides multiples of 32). 1024 of them for a square. Add the 3 DeepStack layers after language layers 0, 1, 2. The vision span (including boundary tokens) uses DiT modality tag 0, and text uses 1.
  - **DiT side**: Patchify the latent obtained by encoding the reference image with the VAE into the same form as the generated image and line it up in the columns. Keep the short side within 1024–2048 (enlarge small images to 1024, shrink large images to 2048, sides multiples of 32). Add noise `r·0.999 + noise·0.001` to the rows, and AdaLN uses the t = 0.999 row (modality 0). The position's time axis is `text_len + i`, and the generated image is `text_len + number of references`.
- The columns are `[text (including vision tokens) | reference 1 | … | reference n | generated image]`. The final layer reads only the generated image rows.
- Upstream accepts up to 16 references (PNG, JPEG, WebP, aspect ratio up to about 12.25). Refer to them in the prompt as `<Picture 1>` (e.g. `Edit <Picture 1>. Replace the white cup with the bird from <Picture 2>. Keep the teapot and table.`).

**Correspondence with existing engine parts**

| Upstream | H3MacPi | Difference |
| - | - | - |
| `vision.visual_features` | `h3_vision_encode_bf16` (1 frame) | Same vision tower. Used by video Ref2VA |
| `vision.prepare_prompt` | Ref2VA assembly in `h3_multimodal.c` | Label is `"<Picture n>: "`. Add an entry point for `"Picture n: "` for images. Position and tag assignment are the same |
| `ref_vae.encode_reference` | `h3_video_vae_encode`. The image VAE file contains the encoder, and all 118 tensors are byte-identical to the video VAE (confirmed 2026-11-15) | Upstream samples from the posterior (fixed seed 42). The engine uses the mean. Compare tiling too |
| Reference row noise | Write the same formula as `h3_augment_conditions` for images | Random numbers use `h3_rng`. 0.1%, so do not require the same values as upstream |
| Columns and positions | `H3_LAYOUT_REF_IMAGE` in `h3_layout_build` | Same (advance the time axis by one per reference) |
| Conditional AdaLN rows | visual condition (0.999) in `h3_dit_schedule` | Same |
| DiT | `h3_dit_load_conditioned` and `h3_dit_forward_image` | First time passing conditioned loading through an image model |

**Stages**

- **5a Baseline**: Run editing upstream and save the text embeddings and tags, reference latents, and per-step latents (1024×1024, fixed seed, 1 and 2 references). Make the tools in `tools/image_phase0/` able to take references.
- **5b Engine**: Add references (a list of paths) to `h3_image_params`. Connect vision encoding, `"Picture n: "` assembly, reference VAE encoding, noise, and the conditioned DiT in `h3_image.c`. Add "vision" and "reference encoding" to progress. Make the reference short-side limit an argument (default 2048, same as upstream).
- **5c Comparison**: Compare text embeddings (including vision), reference latents, and the DiT's per-step outputs with the baseline. Pass/fail is per step as in phase 2 (chapter 6). Measure time and memory on M5 24 GB and decide the default reference size.
- **5d App**: In image mode, a list of reference images (add, reorder, remove). "Edit" on gallery and preview images (make that image reference 1 and go to image mode). When there are references, offer output-size candidates matching reference 1's aspect ratio. A button to insert `<Picture n>` into the prompt field. Keep the reference list (project files, SHA-256, original image ID) in the record (`ProjectImageRecord`). API: `references` for `kind: "image"` in `/api/generate`, and `as: "edit"` for `/api/project/use-image`.
- **5e Direct latent reuse (decide after measuring)**: When the reference is an image generated by the app and the latent grid matches the reference canvas, the saved latent can be used instead of VAE encoding (use the phase 4 loading). In phase 4, the generated latent and the re-encoded latent differed by 17–21%. In editing, "keeping the reference unchanged" matters, so compare results and decide the default.

**Decisions to make**

- If there is one or more references, edit; otherwise generate from text. Do not add a creation-method switch.
- Copy reference files into the project (same treatment as video references). Make the same edit reproducible from the record.
- Set the limit to 16, the same as upstream, but time and memory grow with count and size. From the 5c measurements, give the recommended count and size for this Mac.
- Edited results also carry the same AI-generated identifier as generated images. Even if the source is a photograph, the output is a generated artifact.

### Phase 6: Finishing

Status: done (branch `image-phase6`, 2026-11-15). Results are in appendix G. Per the user's instruction it was done before P-H3-Image, and screen-operation checks were skipped this time.

Of the items left through phase 5, clear the ones needed before release.

- **Memory and token count preflight**: Before generation, estimate the text and DiT token counts and the memory of each stage, and reject requests that do not fit. Use the video estimate (`h3_plan_compute`) for images too.
- **Seed input field in image mode**.
- **Additional edit validation**: 3 references, a non-square reference, a reference smaller than 1024.
- **User guide** (`docs/GUIDE*.md`): add explanations of still images and editing.
- **English display and release build** checks.
- Do not check screen operations (buttons, right-click, file selection).

### Phase 7: Speed

Status: done (branch `image-phase7`, 2026-11-15). Results are in appendix H. Per the user's instruction it was done before P-H3-Image.

The image DiT was SSD-streaming only, and one 1024×1024 image took about 60 seconds (49 seconds of that denoising). Upstream's README says adding prefetch and asynchronous execution to streaming makes 1024×1024 take 23.6 seconds (M5 Pro).

- First measure the breakdown and identify what is consuming time.
- If weight expansion (the process of converting ComfyUI int8 + ConvRot back to BF16 per block and per step) is a fixed cost, add a path that computes in int8 as is, like upstream.
- Confirm that outputs stay in the same range as the baseline by the same per-step comparison as phase 2.
- Do not change the video path.

### Phase 8: P-H3-Image

Status: text-to-image and editing (up to 8 reference images) are implemented (branch `image-phase8`, 2026-11-15). Results are in appendix I. The prompt upsampler is not supported.

- **Origin**: Not H3 Image (released 2026-11-10) but a derivative of video FL2VA (released 10-28). The README says that applying the bundled LoRA (rank 128, qkv 384, 2.0 GB) to the video FL2VA DiT at strength 1.0 yields P-H3-Image. Whether the body is exactly the merge of FL2VA and the LoRA is unconfirmed.
- **DiT**: With the audio branch (`audio_patch_proj`, `final_layer.audio_out`), a single head [96,5376], curve-format AdaLN `adaln_t_table` [4097,16]. The columns are `[text | refs | audio | image]`, and 2 audio latents × 2ch are denoised simultaneously and discarded. Close to the existing video path.
- **Sampling**: 8 steps, no CFG, σ = 1.0, 0.984753, 0.967905, 0.951688, 0.925372, 0.881923, 0.810083, 0.528718, 0.0.
- **Text**: Qwen3-VL-4B (36 layers, hidden 2560). Concatenate `hidden_states[13,19,25,31,36]` (12800), standardize, Linear to 5120, denormalize, and replace the first token with `sink_embedding`. This is new implementation.
- **VAE**: The encoder is the same as video. The decoder is 36 layers, 2048 dimensions, 2D (`proj_out` [768,2048]), dimensions the same as the existing video decoder.
- **Distribution**: Single safetensors. bf16 / int8_convrot / w4a8. int8_convrot is DiT 21.2 GB, text 5.1 GB, VAE 3.1 GB.
- **License**: The video version's MiniMax H3 Community License.
- **Resolution**: Default 2912², recommended 8MP.

After the official model is finished, compare the load difference from the 4B encoder and quality, and decide priority.

### Phase 9: Install P-H3-Image in a smaller form

Status: done (branch `image-phase9`, 2026-11-15). Results are in appendix J.

- Make the text encoder and VAE the int8 version (ComfyUI int8 + ConvRot), reducing the install from about 36 GB to about 29 GB.
- For users who have a video model, add an install (about 10 GB) that applies the bundled LoRA (2 GB) to that FL2VA DiT.

## 6. Verification

Follow design document §10. Points added to match the code:

- Place unit tests in `tests/` following the existing arrangement: `test_image_layout.c` (positions and segments), `test_pdd.c` (head expansion and sigma), `test_real_image_vae.c`, `test_real_image_dit.c` (comparison with baseline latents). Add them to `Makefile`.
- Share the initial noise as a file. Use `h3_rng` for the app's seed and do not require the same image as upstream.
- Do not use final image agreement for pass/fail. A difference of just under 2% in the text embedding makes the latent after 6 steps deviate by 25–37% and become a different composition (appendix A.3). For the DiT, feed the baseline embeddings and initial noise and compare the first step's output; from step 2 onward, feed the baseline's "previous step's latent" and compare step by step.
- For video regressions, run `tests/repro_check.c` and `tests/test_determinism.c` at each point where the no-audio path and VAE variability are added.
- Measure speed and memory on M5 24GB, split into model load, text, DiT, VAE decode and save. Measure VAE decode separately since the number of tiles increases at 2048².

## 7. Risks

- **Data disappears when used together with the old version.** At startup the old version deletes untitled projects that contain no mp4 (`sweepEmptyUntitledProjects`, `Projects.swift:397`). An image-only untitled project created by the new version disappears once the old version is started. Measure: the new version puts untitled projects in a separate folder. The folder alone was not enough, and the mark in `project.json` was also changed (appendix B.1).
- **Opening and saving the new format in the old version drops the image draft.** Added keys are optional so the old version can open it, but if the old version rewrites `project.json`, `imageDraft` disappears. The files in `images/` remain.
- **Changes to the no-audio path affect video.** Limit the change to "allow zero audio rows" and do not branch the video code path.
- **Quality at low resolution.** It is used outside the official supported range. Decide in phase 0.
- **License differences** (chapter 8).

## 8. License

- **Code**: h3-image-mlx is Apache-2.0. The three Metal kernels are MIT (Copyright (c) 2026 David Dalcu, derived from ddalcu/mlx-serve). Nothing is brought in for the scope used as a numerical comparison baseline. If formulas or constants are moved, add the notice for the relevant file to `THIRD_PARTY_NOTICES.md`.
- **Official image model**: MiniMax-H3-Image Community License. A separate contract from the video version. What was confirmed by reading the text is in appendix A.4. Key points: in excluded regions (EU, UK, South Korea, United States) neither the weights nor the outputs may be used; annual revenue over 1 million USD or a hosting service requires prior permission (the video version is 20 million USD); when distributing weights, attach a copy of the agreement and the NOTICE; display "MiniMax-H3-Image" in commercial UIs; products that provide generation features to third parties need notices of usage restrictions and measures against abuse.
- **P-H3-Image**: The video version's MiniMax H3 Community License. Qwen-derived parts are Apache-2.0.
- The app's links are only for the video model (`AppMenus.swift:10-11`). Add a link to the image model's license and a display at install time.
- **Handling of Article V.5 (measures and reporting contact)**: Publicly available information was checked on 2026-11-15 (appendix A.5). No official view was found that requires mandatory filters or remote monitoring for a locally running distributed app. Nor is there anything explicitly saying it is out of scope. H3MacPi's policy is to do consent at install, display the terms of use, and state a contact point, without adding filters or monitoring. Where to place the contact is decided by the user (distributor).

## 9. Unverified / undecided

| Item | How to check |
| - | - |
| Depth of the DiT's audio dependency (the whole of `h3_dit.c` and `h3_dit_block.c` is unread) | Estimate the diff of the "allow zero audio rows" change at the start of phase 2c |
| 4096-token truncation. `h3_tokenizer_encode` does not truncate (that no special tokens are added is confirmed in appendix A.3) | Impose the limit at the image entry point in phase 2b |
| Comparison of H3MacPi and upstream text paths with the same weights. The comparison in appendix A.3 uses different weight formats (H3MacPi is Q4_K_M GGUF, upstream is int8_convrot), so it cannot be said that the difference is solely due to the quantization format. The engine's text encoder does not read int8_convrot | If needed, either build a Python reference that computes the Q4_K_M weights in floating point, or add int8_convrot text encoder loading to the engine and compare |
| Text encoder distribution used for the image model. If the premise is sharing the video model's GGUF (phase 3), embeddings differ from upstream by about 5%, and even with the same seed the picture differs from upstream. No quality difference is visible by eye (appendix A.3) | Decide when designing the install wizard. Also decide what to fetch for users who do not have a video model |
| Default image size, upper limit, presets. The proposal in appendix A.2 (default 1024², upper limit on the order of 2048) is based on visual inspection of 2 prompts × 1 seed | Add portrait, extreme aspect ratios, full-body people and fine text. Measure the 4096 class on M5 24GB |
| Whether to enable direct latent reuse. The premise (images at video size are usable) was met in appendix A.2 | Quality comparison in phase 4 |
| F16 latent saving | Compare error and size against F32 as the baseline. At 2048² F32 is about 1.5 MB, so there is no rush |
| How to hold an index of all projects | Initial version is recent items and the default folder. Designing a registry, including external disk disconnection and recovery after moves, is separate |
| Rounding of activation quantization (upstream is `mx.round`; whether half-even is unconfirmed) | Check if a difference appears in INT8 path numerical comparison |
| Whether the P-H3 body matches the merge of FL2VA + LoRA, and the maximum token length | Done (appendix I.1). Matches the merge within 1 bf16 step. Upstream does not truncate |

## Appendix A. Phase 0 results

### A.1 Loader (2026-11-14, branch `image-phase0`)

**Target and method**

- `Comfy-Org/MiniMax-H3-Image` `0bb149f5`'s `diffusion_models/minimax_h3_image_pruned_int8_convrot.safetensors` (20,979,314,802 bytes, 978 tensors).
- The 21.0 GB body was not obtained. Only the header (102,800 bytes) and all tensors except the large block and refiner matrices (170 MB, 205 ranges) were fetched, and it was tested with a sparse file of the same size with holes for the rest. **The contents of the INT8 block weights and refiner matrices were not read.**
- The inspection program is `tests/image_dit_probe.c` (`make h3_image_dit_probe`, not included in `make test`). `build/bin/h3_image_dit_probe <transformer dir> build/bin/h3_shaders.metal [load]`.
- For comparison, the header of the video version `Comfy-Org/MiniMax-H3` `54472221`'s `minimax_h3_fl2va_pruned_int8_convrot.safetensors` and the official `MiniMaxAI/MiniMax-H3-Image` `5f904730`'s `pdd_fused_heads.safetensors` (12.4 MB) were obtained.

**What passed as is**

| Stage | Result |
| - | - |
| `h3_weight_store_open` | 1 shard, 978 tensors. `pdd_steps` 6 and `pdd_sigmas` can be read from `config` metadata |
| `h3_gguf_inspect` | DiT, `INT8 ConvRot`, 50 blocks, curve AdaLN present. No errors |
| `h3_hyperflow_inspect` | two_time 0, 50 blocks |
| Block and refiner tensor names and shapes | `condition_proj`, `token_refiner.blocks.{0,1}`, `token_refiner.final_norm`, 8 kinds in `blocks.{0,49}`, `rope.inv_freq` [16], `video_patch_proj` [5376,96], `final_layer.norm` all as the video loader expects |
| INT8 + ConvRot | The 4 linears of `blocks.0` return 1 from `h3_weight_is_comfy_int8`, ConvRot group 256, and `weight_scale` can be read. `qkv_proj` is subject to reordering as ComfyUI's [Q;K;V] row order (the BF16 refiner too) |
| Curve AdaLN | `h3_adaln_curve_in_store` is 1, and `h3_adaln_curve_from_store` accepts grid 1025, rank 8. Weights (F16) and bias (BF16) of `blocks.{0,49}.adaln_proj.linear` [96768,8] and `final_layer.adaln_proj.linear` [10752,8] can be read after expanding to F32. No non-finite values |
| AdaLN with the PDD sigma sequence | `h3_dit_schedule_precompute_curve` accepts 6 steps. 6 time rows without conditions, 7 with reference conditioning (one extra conditioning row) |
| Video loader `h3_dit_load_t2va` (SSD streaming) | Proceeds through text refine, curve AdaLN precompute (50/50), and stream preparation for 50 blocks |

**Where it stops**

The video loader stops at the end of `load_core` (`src/model/h3_dit_setup.c:584-601`). The reported error is the last written `required weight is absent: final_layer.audio_out.bias`. The actual missing ones are the following 6, and there are no other differences.

| Tensor | Image version | Video loader expectation |
| - | - | - |
| `audio_patch_proj.weight` / `.bias` | Absent | [5376,32] / [5376] |
| `final_layer.audio_out.weight` / `.bias` | Absent | [32,5376] / [32] |
| `final_layer.video_out.weight` / `.bias` | [576,5376] / [576] | [96,5376] / [96] |

The differences when comparing the video version's pruned int8_convrot header were also just these 6 and the following 2 points.

- The AdaLN bias is BF16 (the video version is F16). Loading passes.
- There are 50 `blocks.N.attn.comfy_attention.config` (U8 [37], contents `[{"attention": "comfy_kitchen_int8"}]`). The engine does not read them, so they are ignored.

**PDD head arrangement**

The official 6 ([6,96,5376]) and the Comfy-Org version's 576 rows were compared.

- The first 96 rows are bit-identical to the official head[0] (relative error 0).
- The 96 rows for k = 1..5 match head[k] − head[0] (relative error 1e-8). The bias is the same.
- The L2 of each head is 58.85 for the first and 1.15–1.51 for the differences.

Therefore the head for step k can be restored as "first + k-th". The same reading as h3-image-mlx.

**Problems found**

- `h3_gguf_inspect` does not distinguish the image DiT from the video H3 DiT (role DiT, family MiniMax H3). If passed to the current import entry point, it is accepted as a video model and stops at the above error during generation. Identification was added in 2c.
- `tests/test_real_dit.c` does not compile as of 04ceaec (25 arguments for `h3_dit_load_t2va`'s 28; the call predates the LoRA and prep arguments). Since 2c lists it for regression checks, fix it before touching the no-audio path.

**Impact on the plan**

- Chapter 4's "maps directly onto the existing loader's format" was confirmed within the header and small tensors. What is newly needed for weight loading is only the path that does not read the 4 audio tensors and how the 6 heads are read.
- Do not touch the loaders for AdaLN, INT8 + ConvRot, refiner, RoPE or patch projection.
- The restored values of the INT8 body were confirmed in the follow-up below.

**Follow-up with the body (same day)**

The body (sha256 `83eb140f…6ee622`, matching the value in h3-image-mlx's `weights.json`) was obtained (location `~/H3MacPi-models/MiniMax-H3-Image/`. `~/Documents` is synced to the cloud, so keep it outside), and the same inspection was repeated on the body. The results were the same as with the sparse file.

In addition, the weights restored by the engine (`h3_weight_load_bf16`: INT8 × per-row scale, ConvRot inverse rotation, QKV row reordering) were compared with values restored by the upstream formula (h3-image-mlx `core.py`: `(int8 × scale)` multiplied by H256 for every 256 input elements). Dumped with `h3_image_dit_probe … dump <tensor> <out>` and compared with numpy.

| Tensor | Relative L2 error | Elements matching the BF16-rounded baseline |
| - | - | - |
| `blocks.0.attn.qkv_proj.weight` [21504,5376] | 1.66e-3 | 99.91% |
| `blocks.0.attn.out_proj.weight` [5376,7168] | 1.66e-3 | 99.86% |
| `blocks.0.mlp.fc1.weight` [28672,5376] | 1.66e-3 | 99.91% |
| `blocks.0.mlp.fc2.weight` [5376,14336] | 1.66e-3 | 99.88% |
| `blocks.27.attn.qkv_proj.weight` | 1.66e-3 | 99.91% |
| `blocks.49.mlp.fc2.weight` | 1.65e-3 | 99.89% |
| `token_refiner.blocks.1.attn.qkv_proj.weight` (BF16) | 0 | 100% |

The relative L2 of 1.66e-3 is exactly the error of rounding F32 to BF16, and the remaining 0.1% of elements differ by 1 ulp (difference in operation order before rounding). The QKV reordering (ComfyUI's [all Q; all K; all V] → per-head [q; k; v]) also matches the upstream reading.

**Points that remain as differences from upstream**: h3-image-mlx does not restore weights, but quantizes activations too after rotating them into INT8 and takes the product as W8A8 (`rotate_quantize`). H3MacPi restores weights to BF16 and then computes on its own path (BF16 or its own int8 quantization). Therefore outputs are not bit-identical. Phase 2c comparisons use tolerances that account for this difference.

### A.2 Size and quality (2026-11-14)

**Conditions**

- M5 (24 GB). h3-image-mlx `eccdf321` (0.1.0a5), mlx 0.32.4, `stream` mode, backend auto-selected (W8A8 TensorOps since it is an M5), prefetch and async off.
- DiT is Comfy-Org int8_convrot, VAE is fp16. seed 42, 6 steps.
- Text embeddings were made not by upstream's text stage but by H3MacPi's own path (`h3_image_text_embed`, local Qwen3-VL Q4_K_M, first 50 layers) and fed to the DiT stage. The next day the same 8 combinations were rebuilt with upstream embeddings (appendix A.3). Times, memory and the observations below are unchanged.
- Two prompts (`misc/image-phase0/prompts.json`): a portrait of a potter (`potter`), and a still life with text (`teapot`, a handwritten "OPEN" sign).

**Time and memory** (nearly the same for the 2 prompts. Values are for `teapot`)

| Size | Pixels | Sequence length | DiT stage | 1 step | DiT stage peak | VAE stage | VAE stage peak |
| - | - | - | - | - | - | - | - |
| 768×768 | 0.59 MP | 607 | 41.7 s | 6.8 s | 2.48 GB | 0.8 s | 1.02 GB |
| 960×544 | 0.52 MP | 541 | 40.8 s | 6.7 s | 2.48 GB | 0.9 s | 1.02 GB |
| 1024×1024 | 1.05 MP | 1055 | 50.5 s | 8.3 s | 2.48 GB | 1.2 s | 1.04 GB |
| 2048×2048 | 4.19 MP | 4127 | 133.0 s | 22.1 s | 3.35 GB | 4.0 s | 1.25 GB |

- The reason time does not shrink at smaller sizes is that `stream` mode rereads all blocks every step (reads 117 GB over 6 steps, 18 seconds loading + 7 seconds conversion). It would drop with a configuration that keeps weights resident.
- These are h3-image-mlx values, not H3MacPi's speed. Memory is the value when each stage ran as a separate process.

**Appearance** (`misc/image-phase0/<prompt>/sheet_full.jpg`, `sheet_crop.jpg`)

- At all 4 sizes, composition, people, hands and text came out without breakdown. `teapot` has "OPEN" correctly written at all sizes, with the yellow enamel pot, white cup and blue wooden table all present. `potter` has a natural face, hands, wheel and shelf vessels.
- Even at 768×768 and 960×544 (below the official supported range of 655,360 px), no breakdown or collapse is visible. Detail is somewhat hard (stronger contours), but it is usable as a video start image.
- 2048² has fine skin and glaze texture. 1024² has softer detail than 2048², but the difference is small in reduced display.
- The judgment is from looking at 2 prompts × 1 seed by eye; no metric-based evaluation was done. Portrait orientation, extreme aspect ratios, full-body people and fine text were not tried.

**Decisions (proposal)**

| Item | Proposal | Basis |
| - | - | - |
| Default size for image mode | 1024×1024 | Produces images without breakdown in just under 40% of the time of 2048² |
| Presets | 1024 class and 2048 class for each aspect ratio. Upper limit for now is the 2048 class | Make the official default (2048²) selectable. The 4096 class has no measurement on M5 24 GB |
| Generation at video size | Offer the same size as the video canvas as "a start image for video" | Usable images came out at 768×768 and 960×544 |
| Direct latent reuse (phase 4) | The premise is met. Whether to start is decided by the phase 4 quality comparison (difference between direct latent reuse and re-encoding) | Same as above |

The design document's "initial size on the order of 1024" can be adopted as is.

### A.3 Baseline outputs and text path (2026-11-14, 15)

**Text path**

- Token IDs: upstream's tokenizer (`tokenizers`, `add_special_tokens=False`) and `h3_tokenizer_encode` matched completely for 2 prompts (39 and 31 tokens). No special tokens are added. The sha256 of the local `tokenizer.json` matches the value h3-image-mlx pins (`a5d85b6d…`).
- Upstream's text encoder (`qwen3vl_32b_minimax_h3_int8_convrot.safetensors`, 27,141,342,152 bytes, sha256 `bc2ced0f…` matches h3-image-mlx's pinned value): the language layers are 50, and the metadata is `{"num_hidden_layers": 50, "output": "unnormalized_hidden_after_layer_50"}`. Same output position as H3MacPi's `h3_text_encode_bf16` (first 50 layers, no final norm). The embedding table and norm are BF16, and 7 projections × 50 layers are int8 + ConvRot. The vision tower (`visual.*`, BF16) is in the same file.
- Upstream's text stage takes 6.2–6.7 seconds for 31–39 tokens, peak 1.1–1.2 GB.

**Numerical comparison of embeddings** ([tokens,5120], BF16. The first token's row norm is about 15,100 and the others 240–370, so look at per-row values)

Three embeddings were compared. Upstream as is (int8 weights, activations also quantized to int8 as W8A8), the same int8 weights with activations not quantized (`H3_FLOAT_ACTIVATIONS=1` in `stage_trace.py`. Represents the weight values themselves), and H3MacPi (Q4_K_M GGUF).

| Baseline | Compared | Per-token relative L2 (median / max) | Per-token cosine (median / min) | Row norm ratio |
| - | - | - | - | - |
| int8 weights, activations not quantized | Upstream as is (W8A8) | 1.4% / 3.0–4.6% | 0.99990 / 0.9990 | 0.987–1.010 |
| int8 weights, activations not quantized | H3MacPi (Q4_K_M) | 4.5–4.7% / 16–21% | 0.9990 / 0.977–0.987 | 0.966–1.010 |
| Upstream as is (W8A8) | H3MacPi (Q4_K_M) | 4.6–4.9% / 19–21% | 0.9989 / 0.978–0.983 | 0.956–1.013 |

- The difference between H3MacPi and upstream comes more from the weight quantization format difference (Q4_K_M vs int8, around 4.5%) than from upstream's activation quantization (1.4%). The rows with the largest error against H3MacPi are words near the end of sentences (" te" in the second `teapot`, " of" in `potter`), and the last quarter of the sequence is somewhat larger.
- This is not a comparison of the same weights through both implementations. The engine's text encoder does not read int8_convrot, so it has not been shown that "the difference is solely due to the quantization format" (chapter 9). What is confirmed is that positions, layer counts and formats match, and that the difference is of a magnitude explainable by quantization.

**Effect of embedding differences on images** (same seed 42, same initial noise, relative L2 against results made with upstream embeddings as the baseline)

| Comparison | Size | Refiner output | After 1 step | After 3 steps | Final latent | Image PSNR |
| - | - | - | - | - | - | - |
| Re-run with the same input (`teapot`) | 768×768 | 0 | 0 | 0 | 0 | identical |
| Embedding with activations not quantized (`teapot` / `potter`) | 1024×1024 | 1.8% / 1.7% | 0.12% / 0.12% | 9.7% / 5.2% | 37% / 25% | 17.6 / 19.8 dB |
| H3MacPi embedding (`teapot`) | 4 sizes | 6.7% | 0.19–0.66% | 3.7–12% | 15–46% | 15.3–24.6 dB |
| H3MacPi embedding (`potter`) | 4 sizes | 8.8% | 0.23–0.43% | 4.9–12% | 24–52% | 13.4–20.4 dB |

- Upstream's DiT stage is bit-identical when rerun with the same input. Baseline outputs are reproducible.
- The 6-step sampler amplifies small embedding differences. Even a 1.7% difference in refiner output shifts the final latent by 25–37% and changes the composition. The shift from H3MacPi embeddings (15–52%) is the same order, not specially large.
- With any embedding the image follows the prompt, and no quality superiority is visible by eye (even with upstream embeddings, the "OPEN" sign is correctly written at all 4 sizes, and people's faces and hands are natural).
- Consequence for phase 2: final image agreement cannot be used for pass/fail. Feed the baseline input at each stage and compare (chapter 6). The first step's output stays within 0.7% even for a 7–9% difference in refiner output, so this is where to look at DiT implementation differences.

**VAE**

- The image VAE (Comfy-Org fp16)'s 116 encoder tensors and 2 `quant_conv` tensors were all bit-identical to the local video VAE (`video_vae/source/model.safetensors`, F16). All 296 decoder tensors differ in shape, and `post_quant_conv` is different too.
- The local video VAE is F16, and the existing loading reads it. Phase 2a's "can fp16 be read" already holds on the video side.

**What was saved** (`misc/image-phase0/<prompt>/`, gitignored, about 290 MB total)

There are 3 kinds of embeddings: `embedding.upstream.safetensors` (upstream as is. Baseline), `embedding.upstream-float.safetensors` (computation with activations not quantized), `embedding.h3c.safetensors` (H3MacPi. `ids` is included too).

Run results were placed in `<embedding kind>/<WxH>/`. `upstream/` is the baseline, 8 combinations of 2 prompts × 4 sizes. `h3c/` is the same 8 combinations made on November 14, `upstream-float/` is 2 combinations at 1024×1024, and `upstream-repeat/` is 1 combination of `teapot` 768×768 used to check reproducibility.

| File | Contents |
| - | - |
| `request.json` | prompt, size, seed |
| `embedding.safetensors` | `embedding` BF16 [tokens,5120], `tags` |
| `trace.safetensors` | `noise` F32 [24,H/16,W/16], `sigmas`, `angles` (RoPE angles [sequence length,48]), `refined_text` BF16 [tokens,5376], `block0_mod`・`block49_mod` [6,3,6,5376], `final_mod` [6,1,2,5376], `patches_after_step_1..6` and `head_out_step_1..6` F32 [rows,96] |
| `latent.safetensors` | final latent F32 [24,H/16,W/16] (normalized) |
| `image.png` | decoded result |
| `profile.dit.json`, `time.*.txt` | per-stage time and peak memory |

How to make them is in `tools/image_phase0/README.md`. Upstream's code was not rewritten; save lines are injected into the DiT stage's source at runtime (`stage_trace.py`).

**What is still missing**

- Baseline outputs with reference images (editing). It involves reference VAE encoding and the vision encoder, so it will be made in the latter half of phase 2.
- Numerical comparison with H3MacPi's DiT and VAE outputs. It will be done at each phase 2 stage using these baselines as input.

### A.4 License (2026-11-14)

What was read: `MiniMaxAI/MiniMax-H3-Image` `5f904730`'s `LICENSE` (18,208 bytes, updated 2026-11-11). Byte-identical to `LICENSE` in GitHub `MiniMax-AI/MiniMax-H3-Image` `40850901`. The `MODEL_LICENSE.txt` bundled with h3-image-mlx is an older version differing only in one line of the application URL. **There is no `NOTICE` file in the official repository.** The text is specified by III.4 of the agreement.

This is not a legal judgment but a reading of the clauses. Confirm the clauses themselves before distribution.

| Item | Clause | Content |
| - | - | - |
| Excluded regions | I.5, V.4, Annex A.1 | EU, UK, South Korea, United States. In these regions neither the weights nor **the outputs** may be used, copied, distributed or displayed. Japan is within the covered regions |
| Treatment of quantized versions | I.11 | Modifications and derivatives are Model Derivatives, and the same agreement applies. Comfy-Org's int8 version also falls under this |
| When distributing weights | III.1, III.2, III.4 | Provide a copy of the agreement. Mark modified files prominently as modified. Include in the `NOTICE` text: "MiniMax-H3-Image is licensed under the MiniMax-H3-Image Community License Agreement, Copyright © 2026 MiniMax. All Rights Reserved." |
| Recommended (not obligatory) | III.3 | Display "Powered by MiniMax-H3-Image", AI-generated identifiers in generated files, publication of the usage experience |
| Prior permission | IV.1 | When the annual revenue of the company and affiliates exceeds 1 million USD, or when providing a Hosted Service to third parties |
| UI display | IV.2 | Commercial products and services display "MiniMax-H3-Image" prominently in the UI |
| Binding users | V.2 | Before letting users use the weights or a product incorporating them, bind users to conditions at least equivalent to Chapter V and Annex A, and inform them that the restrictions apply |
| Improving other models | V.3 | Weights and outputs may not be used to improve other AI models |
| Products providing generation features | V.5 | Products that provide generation features to third parties must implement, maintain and check reasonable measures to prevent violating use, have a reporting contact for violations, and investigate and stop upon report |
| Rights to outputs | VI.4 | MiniMax claims no rights to outputs. Responsibility lies with the user |
| Display when publishing | Annex A.12 | When putting outputs in public places, clearly indicate that they are machine-generated |
| Governing law | IX | Hong Kong law, exclusive jurisdiction of Hong Kong courts |

**Impact on H3MacPi**

- As with the video version, do not bundle the weights; have the user obtain them. Even in that case, V.2 (notice of terms) and V.5 (measures for products providing generation features) can be read differently depending on whether they apply to "letting users use a product incorporating the weights" or "providing generation features". Default to showing a link to the full agreement and the excluded regions in the install wizard, and starting the download only after consent.
- The excluded regions extend to use of outputs. Show the regional restriction at the beginning of the install wizard.
- Show the model name "MiniMax-H3-Image" in the image mode UI (the model name chip satisfies this).
- Putting an AI-generated identifier in the PNG is recommended. In preparation for Annex A.12, it is worth adding a policy to phase 1 of chapter 5 to put it in metadata (tEXt/iTXt or XMP).
- How to satisfy V.5's "reporting contact" as a distributed app is undecided. Decide together with the video version's handling (`THIRD_PARTY_NOTICES.md`). Confirmation of public information is in A.5.

### A.5 Public information on Article V.5 (checked 2026-11-15)

Each source in the investigation results received from the user (from another AI) was fetched and read. This is not a legal judgment.

| Source | What was confirmed |
| - | - |
| GitHub `Comfy-Org/ComfyUI` Discussion #15959 "Guidance for downstream tools on MiniMax H3 Community License Section V.5?" | Posted 2026-08-29, unanswered (1 comment). The asker's conditions are MIT, free, Japanese, local execution via ComfyUI, weights not bundled. A question from almost the same position as H3MacPi, with no answer |
| Hugging Face `MiniMaxAI/MiniMax-H3` Discussion #12 "Any License Question Ask here!" | To a 2026-08-14 question (active filters cannot be applied to local weights; they want to bind downstream users to Annex A on the download page), a MiniMax organization member (ryanlee-dev) answered on 08-18 "All the arrangements you mentioned are allowed after you sign the license" and gave the application URL `https://platform.minimax.io/h3-license` |
| MiniMax's FAQ (`https://design.minimaxi.com/h3`, Chinese) | Safety measures are written as being about "when hosting H3 for others to use" |
| Hugging Face `MiniMaxAI/MiniMax-H3-Image` Discussion #3 "Q&A About the License" | Started 2026-11-10. No question deals with V.5. There are explanations of the reason for regional restrictions and answers about applying (`https://platform.minimax.io/console/license`): even an individual running locally and using outputs commercially can "get a waiver by applying. Free if annual revenue is under 1 million USD"; after applying it arrives by email in about a minute; even with permission for the video version H3, H3 Image requires a separate application |
| Reddit AMA | Not read. The received investigation says this point is unresolved |

**Reading**

- Nothing officially states that "locally running distributed apps are outside V.5". Conversely, there is also no official statement requiring mandatory filters or remote monitoring for such apps. The answer in #12 says, for local distribution where filters cannot be applied, that a form binding to the conditions is "allowed if you go through the permission procedure".
- Therefore there is currently no basis for adding mandatory filters or usage monitoring to H3MacPi. Do the following: show the agreement and excluded regions and obtain consent at install (implemented in phase 3), display the terms of use (same), state a contact for receiving violation reports (undecided. The distributor decides whether a contact on the distribution page or repository is enough), and respond within the scope the distributor controls (distributed materials, guidance) when a report is received.
- The answer in #3 shows that MiniMax recommends applying (free waiver) even for individual users. The permission link on the install screen already exists (`authorizationURL` in `ImageModelSetup.swift`). Whether the clauses require application cannot be read from the agreement (IV.1 is annual revenue over 1 million USD or hosting), so the app only provides guidance.
- If you want certainty, narrow the question to MiniMax: "Does Article V.5 apply to a local app distributed in Japan that does not bundle weights? If it applies, are a reporting contact, consent to terms, and responses within the distributor's control sufficient?" Inquiries and posts are made by the user.

## Appendix B. Phase 1 results

### B.1 What was implemented and changes from the plan (2026-11-15, branch `image-phase1`)

New files are `ImageModels.swift` (kind, size, draft, record, reading/writing `images/`), `ImageMetadata.swift` (PNG read/write and AI-generated indication), `GenerationViewModel+Images.swift` (import, display, handoff). Existing changes are `Projects.swift`, `GenerationViewModel.swift`, `GenerationViewModel+API.swift`, `ModelLibrary.swift`, `CreationFormView.swift`, `PreviewPane.swift`, `ProjectViews.swift`, `SettingsPresets.swift`, both languages' `Localizable.strings`, `docs/API.md`, `docs/API.md`.

Implemented as planned: `GenerationKind`, `ImageSizeProfile` (standard 1024 class, large 2048 class, video), `ProjectFile`'s `generationKind` and `imageDraft`, `ProjectImageRecord`, saving to `images/` (write under a hidden name then rename), a list mixing video and images, thumbnail cache (`images/.thumbnails/`), image display in the preview, the three handoffs, `ProjectVideoRecord.sourceImage`, copying of the record and latent following `importReference`, "All projects" (recent items, directly under `~/Movies/H3MacPi`, untitled projects).

Changes from the plan:

| Plan | Actual | Reason |
| - | - | - |
| Place the kind menu and model name chip at the start of the prompt field toolbar | The kind menu is at the start of the panel's top row (`topRow`). The model chip is only in the image mode toolbar | Adding two items to the toolbar does not fit the video-side chip and "continue generation" in the panel width (640 pt). Measured about 20 pt over, and further over when the continue button appears. The video model is in the window toolbar |
| Add `kind` to `H3ModelEntry` and keep it in the same list | `kind` was added. Image models are kept in a separate list (`H3ModelLibrary.imageModels`, `activeImageModelID`) | The old version loads all items in `models` as video models |
| Put untitled projects in a separate folder | Changed the folder to `UntitledProjects/` and the mark in `project.json` to `untitledProject`. Old projects in the old folder `Untitled/` are handled as is | The old version reopens the last opened project at startup, and on close deletes it if it is "`untitled` with no video". Changing only the folder would let image-only untitled projects disappear through this path |
| Add PNG AI-generated indication to `GenerationMetadata.swift` and `AIDisclosure.swift` | Written in `ImageMetadata.swift`. Put IPTC AI fields in XMP (iTXt) | There is no shared part with MP4 box operations |
| Add `kind` to `/api/generate` or create `/api/generate-image` | Added `kind` to `/api/generate` (`image` is 501). Also `/api/kind`, `/api/project/import-image`, `show-image`, `use-image`, `delete-image`, `/api/result/image`, and `form` in `GET /api/status` | Made import and handoff possible via the API too. Also used for test automation |

Handling of imports: PNGs are placed as is, byte for byte. Other formats are converted to PNG with orientation corrected, inheriting the original metadata (not losing provenance information the original image has). Imported images are not marked as AI-generated. Write `importedFrom` in the record.

### B.2 What was confirmed

`tools/image_phase1/roundtrip_check.py` (no model needed, via API, 42 items) all passes. The app runs a copy under a different name with the home pointed at a work folder, so it does not touch the installed app's projects or settings. What is checked:

- A new window is in video mode, untitled projects are created in `UntitledProjects/`, and there is no mark in `project.json` that the old version reacts to.
- Old-version untitled projects remain if they have video, and are cleaned up if empty.
- Image files (PNG and a JPEG saved rotated) can be imported. PNG is byte-identical, JPEG gets the correct orientation. The record gets the hash, ID and pixel size. Non-image files return a reason and add nothing.
- Display in the preview and `GET /api/result/image`.
- The three handoffs switch the video form, the image is copied with its record into `references/`, and `project.json` is saved with relative paths. Generation does not start.
- After force-quitting and restarting the app, an image-only untitled project remains, is reopened, and the image mode and handed-off form come back.
- Old-format projects open as video projects, and no image keys are added to `project.json`.

Separately checked by hand:

- With an imported image as the first image, generated a video with the local video model (GGUF, SSD streaming, 256×256, 1 second, 4 steps). The image ID is in the video record's `sourceImage` and appears in `GET /api/project`'s `source_image`. The preview switches from image to video.
- The AI-generated indication of `ImageMetadata` was written to and read back from a PNG by a standalone program (IPTC `DigitalSourceType`, `AISystemUsed`, `AISystemVersionUsed`, `AIPromptInformation`, `dc:description`, `xmp:CreatorTool`). It is not called from the app yet because the generation path does not exist.
- Screens (image mode, video mode, list, all projects) were checked with screenshots.
- `native/H3MacPi/check_localizations.sh`: 1229 keys, 0 missing.

### B.3 What is still missing, what is unconfirmed

- Image generation (phase 2). The generate button in image mode is always disabled, and the model management opened from "Add an image model" has no image model import entry point yet (phase 3).
- Seed input field in image mode. Drafts and records have the field.
- Image deletion: the operation and API were written but not executed (because files go to the trash).
- Operation to move an image to another project. It moves together with untitled project saving (folder move).
- Videos of other projects in "All projects" can only be used as references and shown in Finder.
- Display in the release build (`package_app.sh`) and English display. Checks were done by launching the debug build directly, so strings still appear with Japanese keys.
- Coexistence test by actually launching the old version (0.9.0). The old version's behavior was read from code.

## Appendix C. Phase 2 results

### C.1 What was implemented (2026-11-15, branch `image-phase2`)

| Part | File | Content |
| - | - | - |
| Image VAE decoder | `src/model/h3_image_vae.{h,c}` | 2D ViT tiled decoding. Layer count and width read from weight shapes. Overlap 16×16 latent tiles by 4 or more and blend linearly |
| Image DiT | `src/model/h3_dit_setup.c`, `h3_dit_block.c`, `h3_dit.c`, `h3_dit_private.h` | Allow layouts without audio rows. Expand `final_layer.video_out` into per-step heads (head[0] + differences). Final layer is F32. Entry point is `h3_dit_forward_image` |
| Family | `src/model/h3_model_family.c`, `include/h3.h` | `H3_FAMILY_H3_IMAGE` (6 steps only, no capabilities) |
| Entry point | `include/h3_image.h`, `src/core/h3_image.c` | `h3_image_load_dir`, `h3_image_generate`. Text (truncate at 4096 tokens) → DiT 6 steps → VAE. Sigma sequence read from checkpoint metadata |
| Identification on import | `src/io/h3_gguf.c`, `ModelImport.swift` | `h3_gguf_info.still_image`. Video model import excludes still-image DiTs with a reason |
| Swift | `H3ImageEngine.swift`, `GenerationViewModel+Images.swift` etc. | Generation, progress, abort, PNG (with AI-generated indication), record and latent saving, image model folder registration |
| API | `GenerationViewModel+API.swift`, `docs/API*.md` | `kind: "image"` in `/api/generate`, `/api/image-models`, `/api/image-models/add` |
| Checks | `tests/image_vae_check.c`, `tests/image_dit_check.c`, `tools/h3_image_cli.c`, `tools/image_phase2/` | Per-stage comparison with baselines and end-to-end runs |

The model folder is `transformer/`, `vae/` (including `config.json`), `text_encoder/`, `tokenizer/`. The DiT runs only with SSD streaming (2 blocks resident).

Changes from the plan:

| Plan | Actual | Reason |
| - | - | - |
| Make the constants of `h3_video_vae.c` configurable and share them | Made a separate file for images (`h3_image_vae.c`). GPU operations use the same ones as the video decoder | Video regressions do not occur because the video decoder is untouched. Making it variable for P-H3 (phase 8) is enough with this file |
| Put PDD heads in `src/model/h3_pdd.c` | Put in DiT loading (`load_step_heads`) | About 40 lines, and it was processing that writes to DiT internal state |
| Family capabilities are `H3_CAN_ATTENTION_CACHE \| H3_CAN_ADALN_CURVE` | No capabilities | int8 cache is not supported. The AdaLN curve is held by the checkpoint itself, and no external curve file is used |
| Add 4 image unit tests to `make test` | Added 3 inspection programs using real weights (outside `make test`). `make test` updates the family table test | Layout and positions: the existing `h3_layout_build` produces the image arrangement as is, so there is almost no new host-side logic |

### C.2 Bug found and fixed

On M5, weights whose path contains `/transformer/` are mapped directly from the file into a GPU buffer (`h3_gpu.m`). In the Comfy-Org image DiT, a 37-byte metadata tensor (`comfy_attention.config`) comes in between, so 307 BF16, F16 and F32 tensors are at positions not aligned to the element-size boundary. Mapping them as is corrupts the values, and all DiT outputs became non-finite. Opening the same file from a folder with a different name (`diffusion_models/`) does not map it, so it did not appear in the inspection program and only appeared in an end-to-end run through the model folder.

Fix: map only tensors at positions aligned to the element-size boundary, and load the rest as before. The video model file (the local INT8 ConvRot version) has no unaligned tensors, and behavior is unchanged.

### C.3 Comparison with the baseline (M5 24 GB)

**VAE**: Decoded upstream's final latents for 8 combinations (2 prompts × 4 sizes) and compared with upstream PNGs. PSNR 61.1–62.7 dB, maximum 8-bit value difference 3, 95–96% exactly identical. The difference is because upstream computes in half precision. Time is 1.9 seconds at 768², 2.8 seconds at 1024², 12.1 seconds at 2048² (upstream is 4.0 seconds. Slower because tiles are not grouped in fours).

**DiT, step by step** (speed comparison with the baseline's "latent before that step" as input):

| Baseline | Size | Relative L2 (6 steps) | Cosine (min) |
| - | - | - | - |
| Upstream as is (`teapot`) | 768×768 | 1.4–4.3% | 0.9991 |
| Upstream, activations not quantized (`teapot`) | 768×768 | 1.0–4.2% | 0.9991 |
| Upstream as is (`potter`) | 1024×1024 | 1.2–6.2% | 0.9981 |

- The difference does not shrink even compared with upstream without activation quantization. The main cause is not upstream's W8A8 but the engine-side computation (weights restored from int8 and activations held in BF16). It is within the existing tolerance for the video DiT (relative L2 under 10% in `tests/test_semantic_dit.c`).
- If any of positions, AdaLN rows or per-step heads were wrong, this agreement would not happen.

**DiT, 6 steps end to end** (from the baseline initial noise): final latent relative L2 is 20–40%. Same order of amplification as seen in A.3, becoming a different picture of the same scene. No superiority or inferiority to upstream by eye.

**Time and memory** (`h3_image_cli`, text is Q4_K_M):

| Size | Text | DiT 6 steps | VAE | Peak memory |
| - | - | - | - | - |
| 768×768 | 7.5 s | 34.9 s (upstream 41.7 s) | 2.1 s | — |
| 1024×1024 | 9.8 s | 48.1 s (upstream 50.5 s) | 2.9 s | 7.7 GB |
| 1344×768 (in app) | — | about 60 s total | — | — |

The peak is the text encoder stage. The DiT stage is 2.3 GB.

### C.4 App checks

Operated via the API on a test copy running with an isolated home.

- Registering an image model folder. Video model folders and nonexistent folders are not registered, returning a reason.
- Generation (768×768, 44.5 seconds): PNG, record (prompt, seed, sigma sequence, model name, latent description), latent file (safetensors, F32 [24,48,48]) go into `images/` and appear in the preview. The PNG's XMP contains the AI-generated indication and prompt.
- Abort during generation: stops in 2 seconds, the image is not saved, and the state returns. Consecutive generation of 2 images (first fixed seed, second random) passes.
- GPU allocation after generation is 0.63 → 0.65 → 0.67 → 0.67 GiB and does not keep growing (values with a video model loaded).
- Video regression: recreated the video made in phase 1 checks (GGUF, SSD streaming, 256×256, 4 steps, with first image) with the same seed, and the latent file (`.h3lt`) was byte-identical. `make test` also passes.

### C.5 What was left, what is unconfirmed

- **Generation with reference images (editing)**. Layout and AdaLN rows should be covered by existing ones, but reference VAE encoding (sampling from the posterior) and the `"Picture i: "` format vision block are not implemented. → Implemented in phase 5 (appendix F).
- **Speed**. The DiT is SSD streaming only. int8 cache and residency are not supported and not in the capability table. VAE tiles are not grouped.
- **Memory preflight**. The size limit is only the check up to side 4096, and there is no determination of whether it runs on this Mac. For 2048², only the inspection program's VAE was checked, and the DiT was not run.
- **Official BF16 distribution** (dense AdaLN, `pdd_fused_heads.safetensors`). Only the Comfy-Org int8_convrot version was run. GGUF image DiT identification is also not included.
- **Seed input field in image mode** and estimates from measured progress (`ProgressEstimator`, `TimingCalibration`). Remaining time is a simple extrapolation from elapsed time.
- **Model install wizard** (phase 3). Currently you select and register a folder. Image models do not appear in the model management screen.
- **Executing image deletion** (same reason as appendix B.3), **checks in the release build**, **checks in English display**.
- **Weight fingerprint**. The record's `model` is just a name.
- Text embeddings use the video model's GGUF, so even with the same seed the picture differs from upstream (A.3). Initial noise also uses `h3_rng`, different from upstream (numpy).

## Appendix D. Phase 3 results

### D.1 What was implemented (2026-11-15, branch `image-phase3`)

**Image model installation** (`ImageModelSetup.swift`)

- What is fetched and the pinned versions:

| File | Source and version | SHA-256 |
| - | - | - |
| DiT (int8 + ConvRot, 20,979,314,802 bytes) | Comfy-Org/MiniMax-H3-Image `892de7cb…` (2026-11-10) | `83eb140f…6ee622` |
| VAE (fp16, 1,168,505,312 bytes) | same as above | `d80e9c2e…8721af` |
| `vae/config.json`, `tokenizer/tokenizer.json` | MiniMaxAI/MiniMax-H3-Image `492fd8c4…` | `7fcc21be…e3e4bb`, `a5d85b6d…173c7` |
| `LICENSE` | MiniMaxAI/MiniMax-H3-Image `5f904730…` | `0ec3bb5e…6d423b` |

- The license text changed in one place on November 11 (the permission application URL changed from `platform.minimax.io/license` to `/console/license`). Pinned to the latest version read in appendix A.4.
- The text encoder copies the installed video model's `FL2VA/text_encoder`. On the same volume it becomes a clone and does not increase size (confirmed: free space does not change before and after copying 18.2 GB). If there is no video model at all, stop with a reason before starting the download.
- The location is `Application Support/H3MacPi/ImageModels/MiniMax-H3-Image/`. Write `LICENSE` and `H3IMAGE_PROVENANCE.json` (version, hash of each file, verification date) next to the weights.
- The install screen states that the contract differs from the video model, that the excluded regions (EU, UK, South Korea, United States) extend to images, prior permission for annual revenue over 1 million USD and hosting, display of "MiniMax-H3-Image" for commercial use, indication of machine generation when publishing, and prohibition of training/improving other models, with a link to the text. Download is impossible without a confirmation check.
- On completion it is registered in the lists of all windows (`ModelLibrary.registerImageModel`). The record's `model` gets the source and version.

**Model management**: Added an "Image models" section. List, switching the model in use, adding a folder (with inspection), managing and deleting downloaded models. Deletion removes only the image model folder. The text encoder is a copy, so there is no reference relationship with the video model.

**Projects**: Operation to move an image to another project (with record and latent. Add a number if the name collides at the destination). "Other" on images in the list and `/api/project/move-image`.

**License notices**: A MiniMax H3 Image section in `THIRD_PARTY_NOTICES.md`. Links to the image model license in "About H3MacPi" and the help menu.

**API**: `/api/image-models/setup`, `/api/image-models/setup/cancel`, `setup` in `GET /api/image-models`, `/api/project/move-image`.

### D.2 Exclusion of concurrent runs

- Video generation, image generation, int8 cache creation and RefMod extraction run on one serial queue per process (`H3Engine.workQueue`). The image engine uses the same queue, so starting overlapping work from another window or the API does not run simultaneously.
- The same window shares `isGenerating`. While an image is being generated, video generation and GPU-hogging upscaling (SwiftVR, SeedVR2, etc.) do not start, and image generation does not start during upscaling, importing or cache creation.
- What image generation loads (text encoder, DiT, VAE) is released on every generation. Image model weights do not remain when switching to video (appendix C.4 shows GPU allocation does not increase after generation).
- Existing constraints that remain: upscaling running in another window and generation in this window are not serialized (same as video).

### D.3 Items in design document §10.3

| Item | Status |
| - | - |
| New windows start with video, and old projects can open as video | Confirmed by checks |
| Drafts and model selection are preserved across mode round-trips | Confirmed by checks (drafts). Model selection is saved separately for video and images |
| Image-only untitled projects do not disappear on restart | Confirmed by checks (launch after force quit) |
| Content handed from the gallery to start/end/reference and the model display match | Confirmed by checks (form contents). Actually generated a video and also checked `sourceImage` |
| Deleting the source image or source project does not lose the input of the receiving video | Handed images are copied with their records into `references/` (confirmed by checks). The copy remains even if the source image is moved |
| Fallback for missing/corrupt latents, image editing, size mismatch, unsupported VAE | Direct latent reuse (phase 4) has not started, so currently input always comes from pixels |
| Regeneration after cancel, failure or insufficient space, and no partial files left as finished products | Confirmed regeneration after abort. Images are written under a hidden name then renamed. Insufficient space was not tried |
| Multiple windows, API, video generation, image generation and other heavy GPU processing respect the execution constraints | D.2. Actual runs with multiple windows were not done (shared serial queue confirmed in code) |
| Do not break existing video, concatenation, lip sync, RefMods, upscaling, model management | Video generation latents are byte-identical (appendix C.4). `make test` passes. Concatenation, lip sync, RefMods and upscaling were not actually run |
| From the generation record, the model and settings at generation can be identified and restored | The record contains prompt, seed, sigma sequence, size, model name, source and version. "Restore settings" returns to the image form |

### D.4 What was confirmed

- End-to-end install: placed an already-fetched DiT and actually downloaded the VAE (1.17 GB). List check, download, fetching the 3 small files, copying the text encoder, SHA-256 verification of 22 GB, writing the record and registration all passed, and an image could be generated with the installed model (768×768, 45.6 seconds). Downloading the 21 GB DiT itself uses the existing downloader path and was not run in this check.
- An API call without the confirmation check returns 400.
- Image move: image, record and latent move to the destination's `images/` and disappear from the source project. A folder that is not a project is refused.
- `tools/image_phase1/roundtrip_check.py`: all 47 items pass. `make test` and the localization check also pass.

### D.5 What was left, what is unconfirmed

- **Users without a video model** cannot install the image model (there is no path to fetch the text encoder alone).
- **The only source is Hugging Face**. ModelScope, which upstream uses by default, is not used.
- **License V.5** (notification of usage restrictions and a reporting mechanism required for products that provide generation features to third parties) remains undecided for a distributed app. Only showing the conditions in the install screen and help.
- Regressions for concatenation, lip sync, RefMods and upscaling were not actually run. Simultaneous operation in multiple windows was also not actually run.
- Executing image deletion, and checks in the release build and English display, are unconfirmed as in appendices B.3 and C.5.
- What remains from phase 2 (generation with reference images, memory preflight, seed input field, official BF16 distribution, speed) is unchanged. Generation with reference images was implemented in phase 5 (appendix F).

## Appendix E. Phase 4 results

### E.1 Confirming the premise (2026-11-15, branch `image-phase4`)

- The image VAE and video VAE have the same `latents_mean` and `latents_std` for all 24 values. The encoder weights are also the same (appendix A.3), so the normalized latent [24, H/16, W/16] produced by the image model is in the same space as the video start/end image conditioning latents.
- On the video side, the start/end image is passed as 1 frame through `h3_video_vae_encode` to obtain [24,1,h,w] and patchified (`src/core/h3.c`).

### E.2 Difference between the latent at generation and the re-encoded latent

`tests/image_latent_reencode.c`: pass the generated image's PNG through the video VAE encoder and compare with the latent saved at generation.

| Image | Relative L2 | Cosine | Channel with max difference | Encoding time |
| - | - | - | - | - |
| 768×768 | 20.9% | 0.9784 | 20 (74%) | 5.7 s |
| 1344×768 (1) | 17.2% | 0.9856 | 17 (50%) | 9.9 s |
| 1344×768 (2) | 16.6% | 0.9863 | 18 (36%) | 10.1 s |

The decoder and encoder are not inverses of each other, so the latent at generation is about 20% away from "the latent the encoder produces". The difference is concentrated in the later channels (16 and above).

### E.3 Entry point

- `h3_params.first_frame_latent`, `last_frame_latent` (safetensors paths). They are used instead of `h3_pooled_video_encode` only when the latent grid matches the video canvas and the metadata says it is a normalized latent of the H3 VAE. If the size differs, metadata is missing or different, the type differs, there are non-finite values, or it cannot be read, log the reason and encode the image (`h3_frame_latent_load`, 12 items in `tests/test_frame_latent.c`).
- The image itself is still needed (Qwen's vision encoder reads pixels). The latent file was added to the condition cache key.
- Swift side: `H3GenerationParams.firstFrameLatent`, `lastFrameLatent`. When the start/end image is a generated image (or a copy in `references/`) and the record's latent grid matches the canvas, pass the adjacent `.latent.safetensors` (`ProjectFiles.frameLatent`). Setting `useImageLatents` (default off) and API `frame_latents` (per-request specification).

### E.4 Comparison on video (M5 24 GB, GGUF, SSD streaming, 768×768, 1 second, 6 steps)

Using a 768×768 generated image as the first image, compared the two paths with the same seed.

| seed | Path | PSNR of the first frame vs. the original image | Generation time |
| - | - | - | - |
| 777 | Latent direct | 27.52 dB | 232.1 s (first run after launch) |
| 777 | Encode image | 28.12 dB | 224.1 s |
| 778 | Latent direct | 27.46 dB | 210.6 s |
| 778 | Latent direct (rerun, condition cache present) | 27.46 dB (latent byte-identical to the first run) | 202.9 s |
| 778 | Encode image | 28.08 dB | 214.3 s |

- **The first frame is closer to the original image with the conventional path that encodes the image** (about 0.6 dB for both seeds). The video model is trained conditioned on "the latent the encoder produces", so a generation latent 20% away from that is a somewhat off-distribution input as a condition.
- By eye, no quality difference is visible between the two paths' videos (compared first, middle and last frames side by side).
- **The time difference cannot be measured.** What can be skipped is 5.7 seconds of encoding, but runs vary by about 8 seconds even with the same settings. From the second run with the same input, the existing condition cache skips encoding.
- Rerunning the same input and path produced byte-identical latent files.

### E.5 Decision

- **Direct latent reuse is not used by default.** Reproducibility does not improve (it slightly decreases), and the time gain is smaller than run-to-run variation. The expected effect written in plan chapter 6 (about 8 seconds at 768×768) matches the measured encoding time of 5.7 seconds, but did not become a meaningful difference overall.
- Keep the entry point. It works with fallback and can be tried with API `frame_latents: true`. No switch is shown in the app UI.
- Keep the latent saving introduced in phase 1 (usable for re-decoding and generation with reference images).

### E.6 Unconfirmed

- Actual runs with the last image (`last_frame_latent`), comparisons at non-square sizes such as 960×544, and comparisons with long videos or settings with more steps.
- Actual runs of the engine's fallback (passing a latent of a different size and falling back to image encoding). Confirmed up to the load function's unit test and the app-side pre-check (pass only when grids match).
- The comparison is one image, two seeds, one setting, and the only metric is the first frame's PSNR.

## Appendix F. Phase 5 results (image editing)

### F.1 What was implemented (2026-11-15, branch `image-phase5`)

**Engine**

- `include/h3_image.h`: `h3_image_params` gets `references` (an array of `h3_image_reference`. `path` and an optional `latent_path`), `reference_count` (up to 16), `reference_max_short_edge` (0 means 2048). Results include the encoded size per reference, whether the latent was used, the number of text rows, and the time spent on references. `h3_image_reference_canvas` (the size used when references are used) was made public.
- `src/core/h3_image.c`: When there are references, vision tower (`h3_vision_encode_bf16`) → text (`h3_multimodal_encode_image_edit_bf16`) → reference VAE encoding (`h3_video_vae_encode`. Pass the image model's `vae/`) → add 0.1% noise to rows → `h3_dit_load_conditioned`. Each stage is wrapped in its own autorelease pool. Added `vision` and `reference` to progress stages.
- `src/model/h3_multimodal.c`: Assembly in `"Picture n: "` format (`build_pictures`). Truncate the prompt's own tokens at 4096. Positions and tags use the same functions as video. The video assembly is unchanged.
- `src/model/h3_video_encoder.c`: When `config.json` cannot be found at `<dir>/../config.json`, look at `<dir>/config.json` (the image model places it next to the weights). The search method for video models is unchanged.
- Checks and tools: `tests/test_image_reference.c` (reference size rules, 24 items, added to `make test`), `tests/image_reference_encode.c`, `tests/image_text_embed.c` (with references), `tests/image_dit_check.c` (with references), `tools/h3_image_cli.c` (references, `latent=`, `short=`), `tools/image_phase5/` (a tool that runs upstream editing stage by stage and saves intermediate values, and comparison scripts).

**App**

- "Add reference images…" in the image mode panel. When there are references, a numbered list of reduced images appears. Pressing `<Picture n>` under a reduced image inserts it at the end of the prompt. Right-click to swap order and remove.
- "Edit this image" on preview and list images (make that image the only reference and go to image mode. Size matches the image. If the prompt is empty, insert `Edit <Picture 1>. `), and "Add to image edit references" under "Other".
- Reference files are copied into the project's `references/` by the same mechanism as video inputs (with the image record and latent). `imageDraft.references` in `project.json` are relative paths. Generation waits for copying to finish before starting.
- The record (`ProjectImageRecord`) gets `references` (file, SHA-256, original image's `assetID`, encoded size, whether the latent was used) and `referenceSeconds`. Edited results also carry the AI-generated identifier (saved by the same path as generated images).
- API: `references`, `reference_short_edge`, `reference_latents` for `kind: "image"` in `/api/generate`. `edit`, `edit_reference` for `as` in `/api/project/use-image`. `form.image.references` in `GET /api/status`, and image `references` in `GET /api/project`. Written in `docs/API.md`, `docs/API.md`.
- Localization: added 18 strings in Japanese and English (check: 1305 keys, no missing).

**Changes from the design (chapter 5)**

| Design | Implementation | Reason |
| - | - | - |
| Reference files are held as "files inside the project" | Use the existing copy into `references/` as is. Do not create a new location | Same treatment as video inputs, and carrying records and latents (made in phase 4) can be shared |
| Output size "offers candidates" matching reference 1's aspect ratio | Match the size when the first reference is added (if it is a size the image model accepts, as is; otherwise the same shape at about 1 megapixel). The user can change it later | Do not add a screen for choosing candidates |
| The reference short-side limit defaults to 2048, same as upstream | Engine default 2048, app default 1024 | F.4 measurements show 2048 takes about twice the time |
| Direct latent reuse "decide after measuring" | Use by default for editing (F.5) | The unchanged parts are closer to the original image, and it is faster |
| (Not in the design) | Added an upper limit on the number of pixels for encoding references (equivalent to 2048×2048) | Prevent reference row counts from growing without bound with large wide images. A limit upstream does not have |

### F.2 Upstream baseline (M5 24 GB, 1024×1024, seed 42, int8 + W8A8, streaming)

References are two 1024×1024 images made with the phase 0 baseline (teapot, potter). Outputs are in `~/H3MacPi-models/image-phase5/` (outside the repository).

| | Text rows (vision of them) | Reference rows | Generated image rows | text | references | DiT | VAE |
| - | - | - | - | - | - | - | - |
| 1 reference | 1059 (1026) | 1024 | 1024 | 13.5 s | 3.9 s | 113.0 s | 1.2 s |
| 2 references | 2098 (2052) | 2048 | 1024 | 18.4 s | 6.0 s | 171.9 s | 1.2 s |

Maximum memory is 3.0 GB at the DiT stage (1 reference), 3.6 GB (2 references). The DiT without references was 50.5 seconds (appendix C.3).

### F.3 Comparison of engine and baseline

**Reference latents** (teapot, 64×64)

| Compared | Relative L2 | cos |
| - | - | - |
| Engine (mean) vs. upstream posterior mean | 0.0050 | 0.999988 |
| Engine (mean) vs. upstream sampled latent | 0.0290 | 0.999591 |
| Upstream sample vs. upstream's own mean | 0.0288 | 0.999602 |

The encoder produces the same values. Most of the difference is upstream's sampling (mean standard deviation after normalization 0.024), and the engine uses the mean. The error is not concentrated at tile seams.

**Text embeddings (including vision, 1 reference)**

- Row counts (1059) and tags (1026 vision rows, 33 language rows) match.
- Language rows: relative L2 0.010 (per-row median 0.054). The same level as the text-only comparison in phase 0.
- Vision rows: per-row median 0.098. Overall relative L2 is 0.76, but this is dominated by a few rows whose norm exceeds 5 times the median. Upstream has such rows at 0, 45, 80, 151 and 259, and the engine only at 0 and 80. Excluding them, 0.21.
- The vision tower output itself (before entering language layers): 0.0895 after merge (per-row median 0.048), 0.0217 for DeepStack's first stage. Upstream's vision tower does not quantize activations (W8A8 and floating-point runs produce identical output), so this difference is due to the difference between the engine's weights (GGUF Q4_K_M) and upstream's weights (int8). The input pixels are the same (1024×1024, no resize).
- Even between upstream variants (W8A8 and a run without activation quantization), the final embeddings differ by 0.086 overall and 0.021 per-row median.

The difference in vision rows is larger than in text rows. DiT comparisons were done by feeding upstream embeddings, and results with the engine's own embeddings were checked in actual editing (F.4).

**DiT** (upstream embeddings, tags, reference rows with noise added, initial noise, one step at a time)

| | Relative L2 of velocity (6 steps) | cos | 1 step | 6 steps |
| - | - | - | - | - |
| 1 reference | 0.0127–0.0230 | 0.99974 or above | 15.1–16.2 s | 94.6 s |
| 2 references | 0.0111–0.0234 | 0.99973 or above | 23.8–25.6 s | about 148 s |

With 1 reference, the final latent after running 6 steps continuously also matched the baseline with relative L2 0.0226 (cos 0.99975). In generation without references, 6 steps produce a different composition (appendix A.3), but in editing the reference determines the result, so the difference does not grow.

### F.4 End-to-end runs (M5 24 GB)

- **Engine alone (CLI)**, 1024×1024, 1 reference (1024×1024), seed 42: text 12.2 s, reference 9.5 s (vision tower and VAE encode), denoising 93.0 s, decode 2.9 s, total 117.8 s. Process maximum memory 8.40 GB (7.7 GB without references).
- In the resulting image, the white cup was replaced by a green ceramic bird, and the teapot, sign and table stayed original. Upstream's result for the same input kept the cup and placed the bird on top of it. The seed and text encoder differ, so this is not a comparison of which is correct.
- **App** (via API, specifying a PNG outside the project as reference): the reference was copied into `references/`, and an image and record were produced in 118.8 seconds total. The record contains the reference file, hash and size.
- **Edit an edited image further** (make the teapot red): only the color changed, keeping the bird, sign and table.
- **GPU allocation**: the remainder after editing was 0.812 GiB, and did not increase after 3 consecutive runs (0.626 GiB after generation without references).
- **Reference size** (2048×2048 reference, generation 1024×1024):

| Short side for encoding the reference | Reference rows | Reference | Denoising | Total | Maximum memory |
| - | - | - | - | - | - |
| 2048 (upstream rule) | 4096 | 45.0 s | 182.8 s | 244.4 s | 8.23 GB |
| 1024 | 1024 | 10.3 s | 95.3 s | 121.9 s | 8.39 GB |

The app default was set to 1024. 2048 can be specified with API `reference_short_edge`. No switch is shown in the UI.

### F.5 Direct latent reuse (5e)

Using a 1024×1024 image generated by the app as a reference, edited twice with the same prompt and seed (make the teapot red).

| | Time spent on the reference | Total | PSNR vs. the original image: median of 64-pixel blocks | Same: top quarter of blocks |
| - | - | - | - | - |
| Encode image | 9.6 s | 119.2 s | 32.19 dB | 37.67 dB |
| Use the saved latent | 1.2 s | 116.3 s | 32.97 dB | 40.41 dB |

PSNR between the two images is 36.38 dB, and no visual difference can be seen. For the parts not changed by editing (upper blocks), using the latent is about 2.7 dB closer to the original. This is the opposite result from the video first frame (appendix E), presumably because in editing the reference latent determines most of the output as is.

**Decision**: Use by default for editing (`useImageLatentsForEdits`, default on). It is used only when the reference is an image generated by the app (or its copy in `references/`), the size used as reference equals the image, and **the PNG hash matches the record**. Images modified outside are encoded from pixels. Can be disabled with API `reference_latents: false`. The comparison is only one pair.

### F.6 Differences from upstream

- Reference latents are the posterior mean (upstream is a sample with seed 42).
- Noise added to reference rows and initial noise use `h3_rng` (upstream uses numpy).
- The text encoder and vision tower are the video model's GGUF (upstream is int8 + W8A8). Vision row embeddings differ from upstream as in F.3.
- Upper limit on pixels for encoding references (equivalent to 2048×2048). The app's default short-side limit is 1024.
- Image resizing uses ImageIO/CoreGraphics (upstream uses Pillow's Lanczos). This comparison only used 1024×1024 references and did not go through resizing.

### F.7 What was confirmed

- `make test` passes (including 24 reference size rule items).
- `tools/image_phase1/roundtrip_check.py`: all 62 items pass (15 of them editing-related: reference settings, order, duplicates, copying into `references/`, relative paths in `project.json`, rejection of invalid requests, restoration after restart).
- Localization check: 1305 keys, no missing.
- Screens: visually checked the panel with 3 references, progress during editing, and the preview after editing.
- With default settings (no `reference_latents`), using a generated image as reference uses the latent (engine log). Aborting mid-edit stops and the image is not saved.
- The check app ran as a renamed copy with a separate home, and its settings area was deleted after exit. Nothing was written to the installed app's settings.

### F.8 What was left, what is unconfirmed

- **Screen operations themselves** (pressing buttons, right-click swapping, file selection). Checks went as far as via the API and the visual appearance. Drag-and-drop addition is not implemented.
- **Generation with 3 or more references**, 16 references, non-square references, references smaller than 1024 (enlarged), near the aspect ratio limit. Generation used only 1 and 2 1024×1024 references.
- Memory for **combinations of large output and references** (e.g. adding references to a 2048×2048 output). There is still no preflight.
- **The official MiniMax pipeline code was not read.** Reference size, labels, noise and posterior handling follow the h3-image-mlx implementation.
- **Actual runs of video regressions.** What was touched on the video side is only the addition of a VAE config file search location (the conventional location comes first) and function additions to `h3_multimodal.c`. `make test` passes, but no comparison by regenerating video was done.
- Restoring references from an edit record with "Restore settings", actual runs of the engine's fallback (falling back to pixels when a latent of a different size is passed), and `Edit <Picture 1>. ` being inserted into an empty prompt.
- Evaluation of edit quality. Only 3 edits were looked at (1 replacement, 2 color changes). People, text and composition of multiple references were not examined.
- Checks in English display and the release build, and user guidance (`docs/` guide) remain untouched as in previous phases.

## Appendix G. Phase 6 results (finishing)

### G.1 What was implemented (2026-11-15, branch `image-phase6`)

- **Preflight** (`h3_image_plan`, `include/h3_image.h`): Estimate the text and DiT token counts and the memory of each stage without reading weights. The computation uses the video `h3_plan_compute` as is. `h3_image_generate` runs this first and rejects requests that do not fit (judgment `H3_PLAN_TOO_LARGE`) with a reason. Can be skipped with `H3_PREFLIGHT=0`. The text token count is measured by actually assembling the edit sequence (`"Picture n: "`, vision tokens, prompt) (`h3_multimodal_image_edit_token_count`).
- **Text encoder prefetch**: In app image generation too, set it to 1 layer as for video (when `H3_QWEN_PREFETCH_DEPTH` is unset). The M5 default was 3 layers, and the text stage used about 3.7 GiB more.
- **App**: When there are references, show "tokens added by references" and "rough required memory" below the reference list. When there is no headroom or generation is impossible, show the reason, and when generation is impossible, also disable the generate button. Also expose it in `form.image.plan` of `GET /api/status`.
- **Seed input field**: "Seed" at the top of the image mode panel. Change every time / fix, enter a value, use the seed of the displayed image.
- **Guide**: Added "Creating and editing still images" to `docs/GUIDE.md`, `docs/GUIDE.md`. Also corrected the description of untitled project locations to the current implementation (`UntitledProjects`).
- **Tools**: `h3_image_cli … plan` (show only the estimate).
- Localization: added 8 strings in Japanese and English (1313 keys, no missing).

### G.2 Estimates and measurements (M5 24 GB, prefetch 1 layer)

| Request | Text tokens | DiT tokens | Estimate (largest stage) | Measured max | Total time |
| - | - | - | - | - | - |
| Text to 1024×1024 | 15 | 1039 | 4.8 GiB (text) | 4.76 GiB | 60 s |
| Edit, 1 reference (1024×1024) | 1048 | 3096 | 5.8 GiB (text) | 5.30 GiB | 122 s |
| Edit, reference 960×544 (read at 1792×1024), output 1344×768 | 1816 | 4616 | 6.0 GiB (text) | 5.51 GiB | 175 s |
| Edit, 3 references (two 1024×1024 and one 960×544) | 3915 | 8779 | 6.5 GiB (text) | 6.05 GiB | 401 s |

All four measurements fit inside the estimates. The text token count matched the row count measured at runtime. Making prefetch 1 layer reduced the maximum memory of a 1-reference edit from 8.4 GB (appendix F.4, prefetch 3 layers) to 5.7 GB, with no change in time.

Checked by estimate only:

- 8 square references: text 8265 tokens, exceeding the fast-processing limit (7936). Judgment is "process by the slow method". DiT 7.8 GiB.
- 16 square references: text 16509 tokens, exceeding the text encoder limit (16384). The engine rejects in 0.3 seconds. **The actual upper limit for square references is 15.**
- Text to 2688×1536: DiT 4.8 GiB. Not actually run (2048×2048 was run in G.6).

### G.3 Additional edit validation (engine alone)

- **Non-square, small reference** (read 960×544 enlarged to 1792×1024. Output 1344×768): composition and text were preserved, and the teapot became red. However, although the prompt said "keep the rest", the cup also became red.
- **3 references** ("Place the vessel from <Picture 2> on the table, and make the background the workshop from <Picture 3>. Keep the teapot, cup and sign."):

| | Vessel | Background | Teapot, cup, sign |
| - | - | - | - |
| Engine, seed 5 | Not placed | Picture 2's workshop | Remain |
| Engine, seed 6 | Placed | Picture 3's workshop | Remain |
| Engine, seed 42 | Placed | Workshop shelf (no person) | Remain |
| Upstream, seed 5 | Placed | Picture 2's workshop | Remain |
| Upstream DiT with the engine's text embeddings | Placed (almost the same picture as upstream) | Picture 2's workshop | Remain |

  Only engine seed 5 did not place the vessel. Feeding the engine's embeddings into the upstream DiT gave the same result as upstream, so the cause is not the engine's text/vision embeddings (the part that differed from upstream in appendix F.3) but the difference in initial noise (seed). Instructions using multiple references may be only partially reflected depending on the seed.
- For these 3 references' embeddings, vision rows differed from upstream by a per-row median of 0.136 and language rows by 0.069 (0.098 and 0.054 for 1 reference).

### G.4 What was confirmed

- `make test` passes. `tools/image_phase1/roundtrip_check.py` all 62 items pass. Localization check 1313 keys, no missing.
- The release configuration builds. The executable was made into a check bundle (different name, different settings area, different home), launched in English, and visually confirmed that the image mode panel (2 references, seed, memory estimate) appears in English.
- The app state (API) shows estimates for 1 and 2 references.

### G.5 What was left, what is unconfirmed

- **Screen operations** (buttons, right-click, file selection, opening the seed input field). Skipped this time per the user's instruction. For the seed, only the button display was checked.
- Displaying "no headroom" / "cannot generate" on screen (requires arranging 8 or more references). The correspondence between engine judgments and strings was checked.
- The text when the engine rejects a request remains in English (the app makes the same judgment beforehand and stops in Japanese, so it normally does not appear).
- Actual runs with 4 or more references, and actual runs at 2688×1536 (landscape/portrait "large"). 2048×2048 was checked in G.6.
- How well edit instructions are followed is limited to the few examples seen here. There were examples where a color change affected neighboring objects, and where part of the instruction was dropped depending on the seed.
- The public site pages (`docs/*.html`) were not updated. Do it at release.
- Actual runs of video regressions were not done, as in phase 5 (the video-side code was not touched this time. `H3Engine.swift` only factored the estimate conversion into a function).

### G.6 2048×2048 check (2026-11-15, added per user instruction)

**Engine alone** (M5 24 GB, prefetch 1 layer, seed 7)

| Request | DiT tokens | Estimate (largest stage) | Measured max | Text | Reference | Denoising | Decode | Total |
| - | - | - | - | - | - | - | - | - |
| Text to 2048×2048 | 4127 | 4.81 GiB (text) | 4.80 GiB | 8.0 s | - | 131.5 s | 11.9 s | 151.7 s |
| Edit, 2048×2048 reference read at 1024 | 6179 | 5.81 GiB (text) | 5.30 GiB | 11.5 s | 10.1 s | 212.9 s | 12.1 s | 247.0 s |
| Edit, 2048×2048 reference read at 2048 | 9251 | 5.82 GiB (DiT) | 5.63 GiB | 11.7 s | 43.7 s | 345.8 s | 11.9 s | 413.5 s |

- All three produced normal images, and measurements were inside the estimates. Text-to-image differs from the estimate by only 0.01 GiB (the text stage's fixed 4.8 GiB appears as is).
- In the text-to-image image, no tile seams were visible at 1:1 (VAE decoding was 121 tiles in 12 seconds).
- Both edits replaced the cup with a bird and kept the rest original. At 1:1 crops, details (down to the position of small scratches on the surface) were preserved. Reading the reference at 2048 or 1024 made no difference in closeness to the original in unchanged parts (median PSNR of 64-pixel blocks 28.08 dB and 27.75 dB, top quarter of blocks 33.09 dB and 33.47 dB). Time is 1.7 times. **The app default (read at 1024) does not need to change even for 2048×2048 output.**

**App** (via API, "large" square)

- Text to 2048×2048: 141.5 seconds. PNG 6.3 MB, latent 1.6 MB (128×128), record saved.
- Using that image as reference, edited at 2048×2048 (sunset to snowy night): 217.6 seconds. The lighthouse and rock shapes were preserved, and the sky, snow and lights changed. The record contains the reference, and the reference was read at 1024×1024 (because it differs from the image size, it was read from pixels, not the latent).
- GPU allocation after generation was 0.005 GiB both times (0.6–0.8 GiB remained before prefetch was set to 1 layer).

**Portrait close-ups** (engine alone, 2048×2048, from text. Images are in `misc/image-phase6/skin/`)

- An elderly fisherman's face (seed 21, text + denoising + decode total 141 seconds) and a freckled woman's face (seed 22, same 144 seconds). Both generated without breakdown.
- At 1:1, pores, wrinkles, spots, stubble, eyelashes and freckles are drawn one by one. No steps were found at tile boundaries (adjacent-pixel differences by column and row were at most under 5σ from the median. The positions were also not tile boundaries).
- At 1:1, the skin has a somewhat waxy sheen and contour emphasis. Whether this is the model's drawing style, the int8 weights, or this engine has not been separated (the initial noise differs from upstream, so comparison on the same picture is impossible).
- Fidelity to instructions: the woman was written as "in her 30s" but looks older. The fisherman was framed so close that the face goes off-screen.

**Unconfirmed**: Making multiple 2048×2048 images in a row, adding 2 or more references to a 2048×2048 output, and actual runs on Macs smaller than 24 GB (the estimate says the text stage's 4.8–5.8 GiB is the largest, so 16 GB should fit).

## Appendix H. Phase 7 results (speed)

### H.1 Breakdown (M5 24 GB, 1024×1024, from text, before changes)

- Of the 60 seconds total, denoising is 49 seconds. Weight reads were 108 GiB in 21 seconds (5.1 GiB/s), overlapping with computation, with only 0.01 seconds of wait. Reads are not the bottleneck.
- At 256×256 under the same conditions, denoising still took 24 seconds. There is a fixed cost of about 4 seconds per step independent of image size (token count).
- The fixed cost is the process of converting ComfyUI int8 + ConvRot weights back to BF16 per block and per step (`h3_gpu_comfy_int8_expand`). It writes 341 MB of int8 per block into 682 MB of BF16 and then does BF16 computation, using about 17 seconds of GPU time over 300 times in 6 steps (measured with temporary instrumentation code that waits for the GPU right after expansion).

### H.2 What was changed

Added a path that computes int8 weights as is without restoring them, like upstream (h3-image-mlx).

- ConvRot's rotation (a stack of 4-column Hadamard transforms) is its own inverse and equal to its transpose. Therefore "rotated weights × rotated input = original weights × original input". Instead of restoring weights, rotate each linear layer's input the same way (`h3_gpu_hadamard_rows_bf16`, input is a few MB per step).
- Quantize the rotated input and compute with the M5 int8 kernels used in the video resident mode (QKV, attention output, MLP FC1/FC2). Directly load the checkpoint's int8 values into the int8 replacement slot made for video (attention cache slot). Per-row scales stay resident. QKV is reordered from ComfyUI's `[all Q; all K; all V]` to per-head `[q; k; v]` at load time.
- Loading splits one block across 10 threads reading concurrently (with 4 threads, 3.9 GiB/s and 8.6 seconds of wait. With 10 threads, 5.4 GiB/s and 1.3 seconds of wait).
- Conditions: image model, SSD streaming specified, ComfyUI int8 checkpoint, M5 int8 kernels available, no LoRA. If any is missing, the conventional path remains. `H3_IMAGE_INT8_DIRECT=0` returns to the conventional path.
- The video path is unchanged. The int8 MLP function keeps the conventional entry point that calls it without rotation, sharing the body.

### H.3 Correctness

- `tests/test_quant.c`: rotated input matches the CPU reference implementation (`h3_convrot_rotate`) (within BF16 rounding, 3.8e-3), and int8 value × rotated input matches restored weights × original input (relative 1.7e-4). Included in `make test`.
- Per-step comparison with the baseline (upstream) (`h3_image_dit_check … forced`), relative L2 of velocity:

| | Before the change (restore to BF16) | After the change (stay int8) |
| - | - | - |
| From text (teapot, 1024×1024) | 1.0–4.5% | 1.2–6.4% |
| Edit, 1 reference | 1.3–2.3% (appendix F.3) | 1.4–2.6% |

  Only the second step has a slightly larger difference (4.5% → 6.4%, cos 0.998). Upstream itself also quantizes activations to int8 (W8A8), and the other steps are in the same range as before the change.
- Images with the same seed are close enough to be indistinguishable from before the change in composition, color and texture (details such as the direction of the cup handle differ).
- Video regression: recreated the video made in phase 1 checks (GGUF, SSD streaming, 1 second, 4 steps, with first image) with the same seed, and the latent file (`.h3lt`) was byte-identical.

### H.4 Time and memory (M5 24 GB, engine alone, prefetch 1 layer)

| Request | Before: total (denoising) | After: total (denoising) | Max memory before → after |
| - | - | - | - |
| Text to 1024×1024 | 60.3 s (49.4 s) | 35.1 s (22.4 s) | 5.11 → 4.34 GB |
| Edit, 1 reference, 1024×1024 | 122.2 s (97.0 s) | 81.3 s (56.5 s) | 5.69 → 5.70 GB |
| Text to 2048×2048 | 151.7 s (131.5 s) | 99.2 s (78.1 s) | 5.15 → 4.59 GB |
| Edit, 2048×2048 (reference read at 1024) | 247.0 s (212.9 s) | 159.0 s (125.3 s) | 5.69 → 5.69 GB |
| Edit, 3 references, 1024×1024 | 400.9 s (319.7 s) | 278.6 s (197.4 s) | 6.50 → 6.47 GB |

- The 3-reference runs have different seeds (5 before, 6 after) but the same token count.
- Denoising at 1024×1024 became 22.4 seconds. Before the change it was comparable to upstream's DiT run on the same machine (no prefetch, 50.5 seconds, appendix C.3). It is on par with upstream's README figure of 23.6 seconds (M5 Pro, with prefetch and asynchronous execution), but what that time includes is unconfirmed. GPU computation (19 seconds) is now the bottleneck, and read wait is 1.3 seconds.
- In editing, computation is the bottleneck because the token count grows, and the reduction stays at 30–40%.
- The preflight estimates (appendix G) are unchanged. All measurements are inside the estimates.

### H.5 App checks

- Via API, text to 1024×1024 took 32.5 seconds, and editing that image (reference from the saved latent) took 72.4 seconds. Confirmed that the new path appears in the log (`int8 blocks streamed as stored`) and that GPU allocation after generation returns to 0.009 GiB.
- Adjusted the progress allocation to the new times (denoising starts at 29%, 28% for editing).
- **Bug found and fixed**: If a video remained in the preview and an image was generated, that video was shown instead of the image's progress, and the video export button could be pressed. Made progress appear first while generating an image (`PreviewPane.swift`).

### H.6 Unconfirmed

- Actual switching to the conventional path on machines other than M5 (GPUs without int8 kernels). Condition judgment was only checked in code.
- Time when making 2 or more images in a row (the second and later still read the same weights. There is no room to keep weights resident on 24 GB).
- Speed with the official BF16 distribution (this path targets only the ComfyUI int8 version).
- Only one video regression. GPU functions other than the int8 MLP are unchanged.

## Appendix I. Phase 8 results (P-H3-Image)

### I.1 Contents of the distribution (2026-11-15, fetched headers and some tensors and compared)

Targets: `PrunaAI/P-H3-Image-Comfy` (`44a0fb73`) and the diffusers version `PrunaAI/P-H3-Image` (`7f98acef`). The comparison tool is `tools/image_phase8/fetch_tensor.py` (fetch one tensor at a time with range requests).

- **The DiT is exactly "video FL2VA + bundled LoRA (strength 1.0)".** Compared with `Comfy-Org/MiniMax-H3`'s `minimax_h3_fl2va_bf16`, the norms, patch projection, `condition_proj` and final layer (`video_out` is a single head [96,5376], `audio_out` too) are byte-identical. Block linears differ by 0.1–0.2%, and that difference matched `B·A·(alpha/rank)` (alpha 128, rank 128, multiplier 1.0) added and rounded to bf16 within 1 step for all elements (least-squares multiplier 0.9996, 1.0000). The LoRA touches only the 4 linears of 50 blocks and 2 token refiner layers. AdaLN is curve format with table [4097,16] (FL2VA's pruned version is [1025,8]).
- **The text encoder is a retrained Qwen3-VL-4B.** Compared with the commercial `Qwen/Qwen3-VL-4B-Instruct`, language layers and vision parts differ by 1.7–3.6% (only the final norm matches). The same file contains `text_connector.*` (F32).
- **VAE: the encoder is identical to the video VAE, and the decoder is the video decoder rebuilt for 1-frame output.** The name set is the same as the video VAE (only `mask_token` is missing). The encoder matches within fp16 rounding. The decoder has the same shape (36 layers, 32 heads × 64, RoPE 0.75) with weights differing by about 8%, and `proj_out` is [768,2048] (video is [3072,2048]).
- **License**: `LICENSE` is byte-identical to the video's MiniMax H3 Community License Agreement. Qwen3-VL-4B-derived parts are Apache-2.0 (`NOTICE`).
- **Maximum token length**: Neither diffusers nor ComfyUI truncates the prompt. The engine truncates at the image-common 4096 tokens (only prompts exceeding that differ from upstream).
- **Prompt upsampler** (Qwen3.5-9B, enabled by default) is not handled. It is a generation LLM that rewrites short requests into long prompts, with a structure the engine does not have (Qwen3.5). The guide describes how to write prompts.

### I.2 Upstream processing (read diffusers `43e30028` and ComfyUI `157db2e`)

- **Text**: Tokenize the prompt as is (no special tokens). Concatenate `hidden_states[13,19,25,31,36]` (13–31 are inputs to that layer, 36 is after the final norm) per token (12800), `(x − input_mean)/input_std`, `proj` (F32 [5120,12800], no bias), `× output_std + output_mean`, replace the first row with `sink_embedding`. All tags are text (1).
- **DiT**: The video model as is, `[text | audio | image]`. The image is 1 latent frame, and audio is 2 latents × 2 channels (32 dimensions). Positions are text 0..N−1, and audio and image times from N (audio is N, N+1, with channels 0 and 1 at both ends of the image's w grid; image is N). In editing, references take N, N+1, …, and the generated side follows after. Audio also uses the same 8-step σ sequence as images (no shift). Reference time is max(t, 0.999).
- **Sampling**: 8 steps, σ = 1.0, 0.984753, 0.967905, 0.951688, 0.925372, 0.881923, 0.810083, 0.528718, 0. No CFG. Audio is discarded.
- **VAE decoder**: The same blocks as the video decoder. RoPE is 3 axes (t, h, w), and t is `2·(0.5/7) − 1` for all tokens (the first position of the video's 7th frame). Output is 1 frame of 3×16×16. Tiles are 256 px with 64 px or more overlap (same rule as the image VAE).
- **Editing** (not implemented): For each reference, `"<Picture i>: "` (with angle brackets) and vision tokens, and `"Edit <Picture 1>. "` before the prompt (left as is if it already starts that way). Vision is about 1 MP, VAE reference 1–8 MP, and the editing screen makes Picture 1 4 MP or more.

### I.3 What was implemented

- `src/model/h3_text_encoder.c`: Language model dimensions (layer count, width, intermediate size, head count) are now read from weight shapes. If `text_connector.proj.weight` is in the same folder, treat it as P-H3-Image and run all 36 layers and the final norm, extract the 5 above locations, and compute the connector on CPU (Accelerate sgemm). The 32B path stays at 50 layers.
- `src/model/h3_image_vae.c`: If `post_quant_conv` is 3D (5-dimensional), treat it as the P-H3-Image decoder and make RoPE 3-axis (t fixed). Block linears on M5 are int8 like the video VAE (`H3_VAE_INT8=0` gives F32). The H3 Image decoder stays F32.
- `src/core/h3_image.c`: If the DiT has an audio branch and the text encoder has a connector, treat it as P-H3-Image, arrange the 2 audio latents, use the 8-step σ sequence, and advance image and audio together with the video `h3_dit_forward`. Editing is I.7. Added `h3_image_get_info` (model name, steps, editing availability, reference limit).
- `src/model/h3_dit_setup.c`: Treat 1-latent-frame video checkpoints as still images too, make the final layer F32, and use the phase 7 path that computes in int8 (video has 2 or more latent frames, so it is unchanged).
- App: Made image model installation switch on the "model description", and added P-H3-Image installation (3 files about 36 GB, `vae/config.json`, `tokenizer.json`, `LICENSE`, `LICENSE-APACHE`, `NOTICE`, SHA-256 verification and record). Selectable from model management and the panel menu. For models that cannot edit, disable adding reference images and "Edit this image", and also refuse via API (first used for P-H3-Image; since I.7 added editing support, both models can edit now). Added "extra large" (about 8MP: 2912×2912, 3808×2176) to image sizes. The PNG AI-generated indication and record include the model name used (P-H3-Image).
- Guide (Japanese and English), `THIRD_PARTY_NOTICES.md`, translations (1327 keys, 0 missing).

### I.4 Correctness

- **Text**: Compared `tools/image_phase8/ref_text.py` (runs transformers' Qwen3VL in bf16, with the connector using the same formula as diffusers) and the engine's output. Token sequences match. Per-token relative difference is median 0.60% (teapot, 31 tokens) and 0.64% (potter, 39 tokens), max 0.9% and 1.7%, min cos 0.99996 and 0.99987. The size of bf16 rounding.
- **VAE decoder**: Compared with `tools/image_phase8/ref_vae.py` (diffusers' decoder rewritten in PyTorch, F32) at 768×768 (16 tiles). PSNR 51.8 dB with the engine's F32, 48.4 dB with int8 (the engine side is PPM rounded to 8 bits). Pixels differing by more than 0.02 are 0.4%, only at corners where vertical and horizontal tile overlaps intersect (the engine mixes with the joined rows, diffusers mixes with tiles before joining. Same joining as H3 Image, so unchanged).
- **Arrangement**: Added to `tests/test_image_reference.c` a check against positions computed from diffusers' formula (text 7, 1 reference, audio 2, image 6×8) (`make test`).
- **DiT**: There is no upstream implementation that runs on Mac, so no per-step comparison was done. The DiT itself uses the same weights and code as video FL2VA, and what changed is only the arrangement (the test above) and the handling of 1 frame. Compared images with the same seed between the int8 path and the BF16-restoring path: PSNR 28.8 dB (same composition, differing details). At any size, images were produced without breakdown down to text ("OPEN") and people's skin details.
- **Regression**: H3 Image's text embeddings (32B) and VAE decode outputs are byte-identical to before the change. Video generation was not run (the DiT change is only for latent frame 1, and the 32B text encoder path was confirmed byte-identical).

### I.5 Time and memory (M5 24 GB, engine alone, from text)

| Size | Total | Text | Denoising | VAE | Maximum memory |
| - | - | - | - | - | - |
| 1024×1024 | 35.1 s | 1.5 s | 26.7 s | 6.2 s | 5.05 GB |
| 2048×2048 | 109.0 s | 1.5 s | 89.0 s | 18.2 s | 5.02 GB |
| 2912×2912 (8MP) | 235.0 s | 1.4 s | 203.3 s | 30.0 s | 5.09 GB |
| 2496×3360 (8MP, people) | 237.6 s | 1.8 s | 204.3 s | 31.2 s | 5.10 GB |

- The text encoder is 4B, so 1.5 seconds (H3 Image's 32B is about 8 seconds for a short prompt). VAE decoding is heavier than H3 Image (2.9 seconds at 1024×1024) (6.2 seconds, using 2.4B weights as int8).
- The total at 1024×1024 is almost the same as H3 Image (8 steps vs 6, but text is faster).
- With the conventional path that restores BF16, denoising at 1024×1024 is 62.0 seconds (2.3 times the int8-as-is path).
- The preflight's text encoder estimate stays at 32B (8.5 GiB), which is too much for 4B but on the safe side. The DiT estimate adds the 4 audio rows.

### I.6 App checks (isolated environment, API)

- Placed copies of already-fetched files and ran the install flow (check against the source list, fetching small files, SHA-256 verification of 36 GB, record, registration in the list). It works in an environment without a video model.
- 1024×1024 in 34.5 seconds, "extra large" (2912×2912) in 245 seconds. The record contains the model name, source, version and 8-step σ sequence, and the PNG's `AISystemUsed` and description become P-H3-Image.
- With the version before editing support, confirmed that generation with reference images and API `use-image as edit / edit_reference` are refused. Checks in the app after editing support are in I.7.

### I.7 Editing (reference images, added to the same phase per user instruction)

- **Vision part**: Made `src/model/h3_vision_encoder.c` dimensions read from weights (4B is 24 blocks, 1024 width, 64-dim heads, output 2560. DeepStack blocks are [8,16,24] for 32B and [5,11,17] for 4B, per the public configuration). The output width is kept in `h3_vision_output.width`, and refuse if it differs from the language model width. 32B editing embeddings are byte-identical to before the change.
- **Arrangement**: Labels are `<Picture n>: ` (H3 Image is `Picture n: `). If the instruction does not start with `Edit <Picture 1>.` or `subject_definitions:`, prepend `Edit <Picture 1>. ` (same as diffusers).
- **Size** (`h3_image_reference_canvas_ph3`, checked in `make test`): For the VAE, use the original size, and if the area is outside 1–8MP, shrink/enlarge to the nearest end. For the vision part, about 1 megapixel (original size if within 20%). Both preserve aspect ratio and are multiples of 32. Up to 8. Reference latents use the encoder mean and add 0.1% noise (same as H3 Image. diffusers samples from the posterior with seed 42 and rounds to fp16).
- **Correctness**: With one 1024×1024 reference and an instruction, the token sequence (1062) matches. Per-row relative difference is median 0.79% (max 5.6%) for vision rows and median 0.61% for prompt rows (`ref_text.py --image`, transformers' Qwen3VL and processor).
- **End-to-end runs** (M5 24 GB):

| Edit | Total | Text | Reference | Denoising | Maximum memory |
| - | - | - | - | - | - |
| 1 reference (1024²) → 1024² | 137.3 s | 4.1 s | 12.5 s | 110.5 s | 4.53 GB |
| 2 references (1024² ×2) → 1024² | 250.0 s | 10.9 s | 24.9 s | 204.0 s | 4.72 GB |
| App: 1 reference (saved latent) → 2048² | 294.2 s | | | | |

  In all cases only the instructed parts changed, and things said to keep (teapot, sign, background, people, workshop) stayed as is. An instruction to place the vessel from the second reference into the first image also worked.
- **App**: Take the reference limit from the model (P-H3-Image is 8). The size when the first reference is added matches 4–8MP for P-H3-Image (2048² for a 1024² reference). Reuse of saved latents is judged by P-H3-Image's size rules and was used in the 2048² edit above.

### I.8 What was left, what is unconfirmed

- **Prompt upsampler**: Not supported (I.1).
- **The path of using only the LoRA**: Applying the bundled LoRA (2 GB) to the local video FL2VA avoids fetching the 21 GB DiT. The engine can apply LoRA to the video DiT, but it is not used from the image path.
- int8 text encoder (5.1 GB) and VAE (3.1 GB): Whether they can be read is unconfirmed, so the install uses the bf16 versions (about 6.5 GB more in total).
- Screen operations (install sheet buttons, menus, editing field) are unconfirmed.
- Editing at 8MP reference or 8MP canvas (token count exceeds 10,000 and takes long. The preflight rejects by estimate), and 3 or more references. In an environment without a video model, a video model prompt appears at startup (existing behavior).
- Time when making 2 or more images in a row, and Macs other than M5.

## Appendix J. Phase 9 results (installing P-H3-Image in a smaller form)

### J.1 int8 text encoder and VAE (2026-11-15)

- **Loading**: The VAE, and the text encoder's first layer, embeddings and vision part, could be read by the weight store restoring ComfyUI int8. Only the text encoder layer prefetch (`read_weight_bf16`) refused int8, so added `h3_weight_comfy_int8_read_bf16` to restore BF16 on CPU and used it.
- **Text**: Per-row relative difference against the PyTorch baseline (bf16 weights) is median 1.05% from text (bf16 version 0.60%), 1.14% for editing (same 0.79%). Min cos 0.99989 and 0.99831.
- **VAE**: PSNR against the baseline is 48.4 dB, the same as when the bf16 weights are made int8 (both compute in int8 on M5).
- **Images**: With the same seed, indistinguishable from the bf16 set in composition and texture (the teapot differs in details such as the presence of flowers in the background. PSNR 23.5 dB). People's skin details are equivalent.
- **Time and memory** (1024×1024, from text): total 37.6 seconds (bf16 set 34.6 seconds. The VAE stage is 2.4 seconds longer because int8 is restored on CPU), maximum memory 6.19 GB (same 5.06 GB). Changing the temporary buffer for restoring int8 from malloc to mmap reduced it from 9.0 GB (malloc kept holding large freed blocks). The reason it is still about 1 GB more has not been investigated.
- The install size goes from 35.9 GB to 29.5 GB. The app's "P-H3-Image" uses this set.

### J.2 Video model + LoRA

- If the image model folder has `lora/`, apply the one .safetensors there to the DiT at strength 1.0 (`h3_image.c`). The engine's LoRA loading already supports the ComfyUI format (alpha, token refiner, QKV order). The DiT reads from SSD like the video path, and the int8-as-is path (phase 7) is not used.
- **Check** (user's video model, FL2VA Q4_K GGUF, 10.6 GiB, AdaLN curve format [1025,8]):
  - Applying the LoRA produced a person with the same composition, wrinkles and skin texture as the P-H3-Image body. Removing it gave a different style with smoother skin even with the same seed (FL2VA itself).
  - Text to 1024×1024: 73.4 seconds (denoising 64.1 seconds. FL2VA without LoRA is 46.8 seconds, the body's int8 is 27 seconds), maximum memory 5.96 GB.
  - 1-reference edit, 1024×1024: 143.2 seconds (body 137.3 seconds), maximum memory 6.13 GB. The edit replacing the cup with a bird gave almost the same result as the body.
- **App**: As "P-H3-Image LoRA" (folder `P-H3-Image-LoRA`), fetch the LoRA, int8 text encoder and VAE (about 10.2 GB), and copy the installed video model's `FL2VA/transformer` (confirmed that on the same volume it is a clone and free space does not change). If there is no video model, stop with a reason before fetching. Write the copy source in the record (`H3IMAGE_PROVENANCE.json`).
- In an isolated environment, confirmed the two install paths (verification and registration) and generation with each (body 36.7 seconds, LoRA 73.9 seconds) via the API. The PNG AI-generated indication is P-H3-Image for both.

### J.3 Unconfirmed

- Installing the LoRA when the video model is something other than FL2VA (HyperFlow etc.). HyperFlow does not accept LoRA, so generation should be refused, but the install stage does not stop it.
- Speed and image quality when the video model is bf16 or int8 FL2VA (only the Q4_K GGUF was checked).
- Why maximum memory is about 1 GB more when loading the int8 version.
- Screen operations (switching the install sheet, menus).
