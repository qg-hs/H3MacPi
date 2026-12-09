# pi-H3 (pi-Flow v2's 2/4 steps + DWD pixel head) — Preparation for adoption

English | [简体中文](PI_H3_PLAN.zh-Hans.md) | [繁體中文](PI_H3_PLAN.zh-HK.md)

Created 2026-11-20 (base commit main 24b0635, v0.10.2). pi-H3 distills MiniMax-H3 to few steps and outputs pixels directly from the final step without using the video VAE decoder. **The weights and inference code have not been published yet** (the author's plan was 2026-11-16–22). This document summarizes what was confirmed before publication, the tools added for it, and the procedure after publication.

- DWD paper: https://arxiv.org/abs/2611.22287 (Decoding Without a Decoder, 2026-11-17. H3 is in appendix B.5)
- Author's blog: https://hanshengchen.com/blog/pi-h3/
- Code (planned): https://github.com/Lakonik/LakonLab (README says "Upcoming: pi-H3". The repository is Apache-2.0)
- Weights (planned): https://huggingface.co/Lakonik/MiniMax-H3-piFlowV2-DWD (format and license unpublished)

In this document, "confirmed" means either that the H3MacPi code was read directly, or that the body of the paper and blog was read (2026-11-20). Since there are no weights, nothing has been measured about pi-H3's own image quality or speed.

## 1. Conclusion

- The key points of the external review notes (2026-11-20, comparing H3MacPi v0.10.2 with the paper's appendix) were confirmed in the code and the paper (section 3). The branch point is the final head of `h3_dit_encode_forward`, and the tensor read is `dit->final_video_norm` (only the target video rows, after final normalization and modulation, 5376 dimensions).
- We added a diagnostic switch `H3_DUMP_FINAL_VIDEO` that writes this row at the final step. Generation results do not change (frames are byte-identical with and without the switch).
- We measured whether the video VAE output can be read by linear regression from this row with the existing H3 (Turbo LoRA, 4 steps), and confirmed that **the token-to-pixel correspondence (32×32 pixels, time 1・4・4・4・4 frames) is correct on real video** (section 4).
- On M5, video VAE decoding accounts for 30–40% of generation time (2.3). The fewer the steps, the higher the proportion, so the advantage of omitting the decoder is expected to be comparable to or greater than the H100 report (9.87 s → 6.19 s). However, the author himself calls pi-H3's DWD "experimental".
- The sampler (pi-Flow v2's output form, time sequence), the handling of the 1-frame group, and the color space are unpublished. Once published, verify in the order of section 5.

## 2. Confirmed facts

### 2.1 Public information (paper and blog)

- **Position of the DWD head**: a linear layer parallel to the original output layer (denoising head). Both read "final-layer tokens (after normalization and modulation)" (paper 3.1, 3.2). `x_i = W h_i + b` (equation 1). Only the **last network evaluation** is used, and the time at that point is not 0 (evaluating at t = 0 greatly degrades quality. 3.2, 4.1). The final DWD step is evaluated once with only the conditioned input (A.3).
- **H3 dimensions** (B.5): hidden dimension 5376. One token is 32×32 pixels spatially and up to 4 frames temporally. 4×32×32×3 = 12288 outputs, more than twice the hidden dimension. A light corrector (DWD-conv etc.) therefore seems necessary, but the optimal configuration is undecided, and the H3 result is described as "purely preliminary".
- **DWD-conv** (A.1, general): pack the 2×2 pixels of the linear prediction into channels and process at half resolution. Tokens go through a 128-dimensional bottleneck into a 32-channel feature map and are added to the 1×1 projection of the packed pixels. Two residual blocks of 3×3 convolution and SiLU, the output convolution zero-initialized, and finally a sub-pixel convolution (pixel shuffle) restores the resolution. It outputs a residual to the linear prediction. For video, 2D convolution per frame. The number of layers and channel width inside the block and the kernel of the final convolution are not stated.
- **Linear head initialization** (A.1): least squares on 10,000 training images (solve weights and bias simultaneously with the normal equations). The section 4 experiment corresponds to the same operation.
- **Color space** (A.1, general): latent models predict pixels in "normalized Oklab", and the loss is converted to RGB and multiplied. The normalization constants and whether H3 is the same are not stated.
- **Training**: generally fine-tune the last K blocks, both heads, and the final modulation with all parameters (not LoRA. Wan 14B uses 8 of 40 blocks). H3's K is unknown. H3's teacher is the output of "the reference model's original final step + original decoder" (B.5), that is, its own generation decoded with the standard VAE.
- **1-frame group**: nothing is stated about H3. Wan uses a separate 1×16×16 head for the leading latent frame (A.1).
- **pi-Flow v2** (blog): "becomes a straight trajectory, eliminating the complexity of pi-Flow's substep integration". The policy type, output layer dimension, time sequence, shift, and presence of CFG are unpublished ("in a future release").
- **Audio**: remains ("768p・5 s・stereo audio"). The text encoder, audio decoder, and FP8 (W8A8) H3 body are shared with the comparison target.
- **Speed** (blog): 1344×768・24fps. On B200, 2 steps 3.81 s (5.2 s video), 4 steps 7.3 s. On H100, 2 steps + DWD is 6.19 s (denoiser 6.125 s), "PDMD 2 steps + H3 VAE" is 9.87 s (video decoder 3.972 s).
- **Conditioning**: there are examples of image-to-video and first-and-last-frame-to-video. There is no mention of references (Ref2VA).

### 2.2 The H3MacPi side (main 24b0635)

- The final head is at the end of `h3_dit_encode_forward` in `src/model/h3_dit_block.c`. The default path uses `h3_gpu_adaln_linear_bf16` to do the AdaLN of the target video rows (`video_target_start` through `video_rows` rows) and the projection to 96 dimensions (`VIDEO_PATCH` = 24 channels × 2×2) in one kernel, and does not keep the normalized rows. The non-fused path, such as `H3_DISABLE_FUSED_FINAL_HEAD`, creates `dit->final_video_norm` ([video_rows, 5376] BF16) with `h3_gpu_adaln_bf16_offset` and then projects with `h3_gpu_linear_bf16`. **The DWD head reads this `final_video_norm`**, so the DiT does not need to be run again.
- Audio is split off at the same place into a separate head (`final_audio_*`, 32 dimensions). Adding a pixel head does not change the audio path.
- The target video rows are contiguous at the end of the sequence (`video_target_start + video_rows == sequence`, `h3_dit.c`). Keyframe and reference rows are not included. The row order is time, vertical, horizontal (`h3_dit_patchify_video`).
- Time assignment is `h3_frame_per_token[5] = {1, 4, 4, 4, 4}` in `src/core/h3_host.c`. The frame count is rounded up to 5 + 17k (`h3_align_frame_count`), and the latent length is 5k + 2 (`h3_video_latent_t`). A request for 672×384・120 frames becomes 124 frames, 21×12 tokens, 37 stages, with 8 one-frame stages and 29 four-frame stages (`tools/pixel_head/layout.py` verifies for all frame counts).
- The video VAE decoder decodes 7 stages (22 frames) at a time, overlaps 2 stages (5 frames) with the neighboring chunk, and blends linearly (`h3_video_vae.c`). Frames at stages 5k and 5k+1 (k ≥ 1) are a blend of two decodes.
- The sampler is Euler without CFG, and the last evaluation time is not 0 (Turbo 4 steps has video σ = 0.8). This matches DWD's "output pixels at the last evaluation" form.
- `h3_gpu_linear_bf16` can handle the 5376 → 12288 shape with existing paths (output is a multiple of 64). The BF16 weights are 132 MB.

### 2.3 Share of video VAE on M5 (measured, 24 GB M5, int8 cache)

| Condition | Total | DiT | Video VAE (load and decode) |
|---|---|---|---|
| 384×384・56 frames・4 steps (Turbo LoRA, this time) | 57.5 s | 31.7 s | 15.4 s (27%) |
| 512×512・124 frames・2 steps (`diffusers-p0` baseline `a512_s2_base`) | 198.5 s | 98.4 s | 87.1 s (44%) |

One 5376 → 12288 linear layer is smaller than one DiT block (which contains 5376 → 21504 and 5376 → 28672). Even with DWD-conv, it is a few convolutions at half resolution with 32 channels, far smaller than the VAE decoder.

## 3. Comparison with the review notes

| Statement in the review notes | Result |
|---|---|
| DWD is called at the last DiT evaluation, and the time is t > 0 | Confirmed (paper 3.2). H3MacPi's last evaluation also has σ > 0 |
| Take the 5376 dimensions after final normalization and modulation, before shrinking to 96 dimensions | Confirmed (paper 3.1 "after normalization and modulation"). `final_video_norm` is that |
| The fast path does AdaLN and projection at once. It can be extracted by making only the final step non-fused | Confirmed. In the implementation, the fused head was run as is and normalization was done once more only for the dump (to avoid changing generation results). For actual adoption, replace the video side of the final step with "normalization → pixel head" |
| One token is 32×32 pixels and up to 4 frames; linear means 12288 outputs | Confirmed (B.5) |
| DWD-conv configuration, per-frame for video | Confirmed (A.1). However, whether the released H3 version uses it is undecided (B.5 says "a corrector seems necessary, configuration undecided") |
| Whether the color space is normalized Oklab is undetermined | Correct. General latent models use Oklab; there is no description for H3 |
| The 1・4・4・4・4 assignment can reconstruct 124 frames without loss or duplication (8 one-frame groups, 29 four-frame groups) | Confirmed (`layout.py`). It also matches real video (section 4) |
| Whether to output the 1-frame group with a dedicated head or output 4 and take some is undetermined | Correct. Wan uses a separate head (A.1). In the linear range, a separate head is better (section 4) |
| The H3 version of DWD uses standard VAE output as the teacher | Confirmed (B.5) |
| The time sequence for 2/4 steps is unconfirmed | Correct. It is not in the blog either |

## 4. Preparation added this time (branch `pi-h3-prep`)

### 4.1 `H3_DUMP_FINAL_VIDEO=<prefix>`

At the final step, writes `final_video_norm` to `<prefix>.bf16` (BF16 [rows, 5376]) and the shape to `<prefix>.json` (rows, latent stages, token height/width, step, σ). The fused head computation is untouched, and the same AdaLN is applied once more for the dump. Confirmed that frames match with and without the switch (384×384・56 frames・4 steps, comparing RGB dumps with `cmp`).

### 4.2 `tools/pixel_head/`

- `layout.py`: token-to-pixel correspondence (a copy of the engine's rule) and its self-check.
- `run.sh`, `batch.sh`: keep pairs of the final rows and the VAE output (RGB) of the same generation. Output goes to `~/H3MacPi-models/pi-h3-prep/`.
- `fit.py`: ridge regression from rows to pixel patches, and evaluation on different prompts and seeds. Runs on numpy alone.

### 4.3 Results (2026-11-20, 24 GB M5)

384×384・56 frames (12×12 tokens, 17 stages)・4 steps (Turbo LoRA v1.2)・int8 cache. 20 clips for fitting (37,440 four-frame tokens, 11,520 one-frame tokens), and 4 clips with different prompts and seeds for evaluation. Values are PSNR on the 4 evaluation clips (pixels are RGB in [-1, 1], VAE output is the reference). Ridge strength was chosen from 4 of the fitting clips (the weakest tried, 1e-7, was best; there are not enough samples).

| What is read | PSNR |
|---|---|
| Nothing (mean patch of the fitting set) | 10.87 dB |
| Four-frame token → 4×32×32 pixels (12288 values) | 21.18 dB |
| Same, 4×4 pixel average (768 values) | 23.19 dB |
| One-frame token → 32×32 pixels, dedicated head | 20.58 dB |
| Whole video (assembled from both heads, clamped to [-1, 1]) | 21.51 dB |

**Token-to-pixel correspondence** (8×8 pixel average, refit while shifting the read location):

| Shift | −32 px | −16 | −8 | 0 | +8 | +16 | +32 px |
|---|---|---|---|---|---|---|---|
| Horizontal | 19.39 | 23.28 | 24.81 | **25.62** | 25.10 | 23.89 | 20.24 |
| Vertical | 19.48 | 23.55 | 24.83 | **25.62** | 25.14 | 23.87 | 20.27 |

| Frame (from the start of the token) | −2 | −1 | 0 | +1 | +2 | +3 | +4 | +5 |
|---|---|---|---|---|---|---|---|---|
| Read 1 frame from a 4-frame token | 22.24 | 23.67 | **24.55** | **25.31** | **26.13** | **26.85** | 23.67 | 21.77 |
| Read 1 frame from a 1-frame token | 20.70 | 22.38 | **26.29** | 22.17 | 20.38 | 18.87 | 18.04 | 17.67 |

- Spatially, shift 0 is best and it falls off symmetrically left/right and up/down. The 32×32 pixel correspondence is correct.
- A four-frame token reads its own 4 frames (0 to +3) best, dropping 3.2 dB from +3 to +4. A one-frame token stands out only at its own frame. **The 1・4・4・4・4 assignment is correct on real video.** Within a group, later frames read better (consistent with the causal VAE, where the last frame of a stage is the basis for that stage). This is why shifting the 4 frames together gives a small difference between 0 and +1 (25.62 and 25.32).
- Per-stage values (4×4 average) are uniform at 22.9–23.5 dB and do not drop at stages where the VAE blends two decodes (5, 6, 10, 11, 15, 16). Chunk boundaries need no special treatment in the linear range.
- **One-frame stages**: applying the 4-frame head as is gives 15–18 dB (the 4th frame is closest) and is unusable. One head fitted on both stages (teacher repeated 4 times for 1 frame) gives 22.65 dB, and a dedicated head gives 23.23 dB (4×4 average. Four-frame stages stay at 23.13 and 23.19). In the linear range the dedicated head is 0.6 dB better, but sharing also works. Which one the released version uses can be told from the weight shapes.
- Output appearance (`held_NN_sheet.png`, VAE on top, linear head below): subject position and per-frame motion match; details become noise and a patch grid. Since this is a linear head read from 20 clips of an unfine-tuned body, the image quality itself is not an indicator of pi-H3.

Reproduction:

```
make -j8 libh3.a h3_generate_cli CCV_DIR=…
tools/pixel_head/batch.sh          # 24 clips, about 25 minutes, 1.2 GB in ~/H3MacPi-models/pi-h3-prep
(cd tools/pixel_head && python3 fit.py)   # about 2 minutes, results.json and linear_head.npz
```

`linear_head.npz` (weight4 [5376, 12288], weight1 [5376, 3072] and biases) can be used as a temporary head when trying the GPU implementation of section 5 item 3 before the weights are published.

## 5. What to do after the weights are published

1. **Read the release** (put the weights in `~/H3MacPi-models/`). Format (safetensors or diffusers), tensor names, license. Points to check:
   - The pixel head shape ([12288, 5376], or whether there is a separate head for 1 frame) and the presence and layer shapes of the corrector (DWD-conv).
   - The shape of the original output layer (`final_layer.video_out`). Whether it stays 96 or is expanded by pi-Flow v2's policy. This affects places that assume `VIDEO_PATCH` = 96 (head, Euler, preview).
   - The blocks that are replaced (the last K should be fine-tuned with all parameters) and the final modulation (`final_layer.adaln_proj`). If the body is distributed only in FP8 (W8A8), it becomes the same problem as HyperFlow's INT8 ConvRot version (`plans/HYPERFLOW_PLAN.md`).
   - Whether the time embedding is one time or two times, the time sequence and shift, and the presence of CFG.
2. **Read the inference code**. Order of values within a patch (frame, vertical, horizontal, channel), which output to take for one-frame stages, the color space and normalization constants, handling of chunk boundaries (stages 5k, 5k+1), and the time of the last evaluation. These cannot be decided by linear regression (any permutation fits with the same accuracy).
3. **Engine**. Detect it as a property of the model (the same treatment as HyperFlow), and replace the video side of the final step with "`final_video_norm` → pixel head (→ corrector) → frames". Use the distributed head applied with numpy to the rows extracted by the 4.1 switch as the reference, and match the GPU output.
4. **Generation flow**. Do not load the video VAE decoder (remove that stage from the memory plan). For features that need the latent (clip continuation, latent saving, latent upscaler, live preview), if the original output layer remains, running both heads at the final evaluation also yields the latent. If it does not remain, fall back to standard decoding for those features or disable them.
5. **Measure**. Image-quality difference from standard VAE decoding (same seed, DWD versus "same latent + VAE"), time, memory. Also check with M1–M4 SSD streaming.

## 6. Undetermined

- pi-Flow v2's output form and time sequence (section 5 item 1).
- Handling of one-frame stages, order within a patch, color space (section 5 item 2).
- The configuration of the released corrector. If convolution is needed, the GPU implementation is expected to use the video VAE's 2D convolution (`h3_gpu_conv.m`), but it cannot be decided until the shapes are seen.
- Weight license (should be a derivative of the MiniMax H3 Community License, but unpublished).
- Whether DWD works the same for Ref2VA (references) and generations with keyframes.

## 7. Released artifacts (confirmed 2026-11-21)

The weights and inference code were published on 2026-11-21. Here is a summary of the checks corresponding to section 5 items 1 and 2. **The actual release differs from the configuration predicted from the paper (appendix B.5)**. Where sections 2–6 disagree with the following, this is correct.

- Weights: https://huggingface.co/Lakonik/pi-H3 (revision 4a864589, 12.1 GiB total, derivative of the MiniMax H3 Community License). Local: `~/H3MacPi-models/pi-h3/weights/` (SHA-256 verified).
- Code: https://github.com/Lakonik/LakonLab v0.3.0 (c08dad1). Local: `~/H3MacPi-models/pi-h3/LakonLab/` (read only. Not executed). Training code is unpublished ("later").

### 7.1 Files

| File | Size | Contents |
|---|---|---|
| `pi_h3_{2,4}step_adapter/` | 0.47 GiB each | Distillation only (video decoded with the standard VAE) |
| `pi_h3_{2,4}step_dwd_adapter/` | 3.5 GiB each | Distillation + pixel head (diffusers names, F16) |
| `pi_h3_{2,4}step_dwd_adapter_int8_convrot.safetensors` | 2.0 GiB each | ComfyUI version of the same (**same tensor names as the engine**, the last 4 blocks and the pixel head's linear layers are int8) |

The base is H3 "pruned" (curve-form AdaLN, rank 8, 1025 grid). The `minimax_h3_fl2va_pruned-Q4_K.gguf` already imported into the app is the same form (`adaln_t_table` [1025, 8]), so the base can be used as is.

### 7.2 Adapter contents (from tensor shapes)

- **LoRA**: rank 64, only `attn.out_proj`・`mlp.fc1`・`mlp.fc2` (not QKV). No alpha record (scale 1). The non-DWD version covers all 50 blocks, the DWD version blocks 0–45.
- **DWD version blocks 46–49**: `out_proj`・`fc1`・`fc2` are **replaced including the weights** (full-parameter fine-tuning. K = 4). The AdaLN bias [96768] is also replaced for only these 4 blocks.
- **AdaLN**: `adaln_proj.linear.weight` [96768, 8] of all 50 blocks is replaced (the weights themselves, not deltas).
- **Final layer**: `final_layer.adaln_proj.linear` (weight and bias), `final_layer.norm.weight`, `video_out` (still [96, 5376]), and `audio_out` are replaced.
- **Pixel head** (DWD version): `dwd_norm_out.linear` [10752, 8] and `dwd_pixel_refiner.*` (below).
- Metadata `policy_config`: video and audio both `DX`・`grid`. The output layer stays 96 dimensions, and the pipeline advances the output as a normal velocity with Euler (no substep integration).

### 7.3 Sampler (`FlowEulerODEScheduler`, `pipeline_minimax_h3.py`)

- Raw times are `linspace(max_raw_t, max_raw_t * 0.6 / (steps - 1 + 0.6), steps)`, then 0. `max_raw_t` is 0.93 for 2 steps and 0.96 for 4 steps.
- Video uses shift 12 and audio shift 3 on the same raw times. No CFG, Euler.
- 4 steps: video σ = 0.9965, 0.9644, 0.8993, 0.6957, audio σ = 0.9863, 0.8715, 0.6906, 0.3636. 2 steps: video 0.9938, 0.8653, audio 0.9755, 0.6163.
- The DWD version outputs pixels from the features of the last evaluation (video σ = 0.6957 or 0.8653). The latent's last Euler step is not used for video (it is used for audio).
- Keyframe rows are fixed at t = 0.999 as before (`keyframe_noise_aug`).

### 7.4 Pixel head (`SolH3DWDHead`, `sol_h3/model.py`・`sol_h3.py`)

**It is not a linear head plus convolutional corrector** (`linear_head: false`). It runs the **last 8 layers** of Sol-H3-VAE (the H3 VAE decoder with 24 layers) directly from the DiT features. The layer construction is the same as the engine's video VAE decoder (`h3_video_vae.c`, 36 layers) (2048 dimensions, 32 heads × 64, SwiGLU 8192, LayerScale, 4 registers + 1 class token).

1. **Dedicated normalization**: `dwd_norm_out` is different from `final_layer.norm`. **LayerNorm (subtract mean, no affine, eps 1e-5)** followed by `x * (1 + scale) + shift`. `[scale, shift] = linear(silu(curve(t)))` (**scale first**, after applying SiLU to the 8-dimensional curve. `final_layer` has no SiLU and shift first). The input is the final block's output (not `final_video_norm`, but the hidden state before normalization).
2. **Expand**: `feature_expand` [8192, 5376] turns 1 token (32×32 pixels) into 2×2 Sol tokens (16×16 pixels, 2048 dimensions). The order is (vertical 2, horizontal 2, 2048).
3. **8 layers**: the window is "5 latent stages × 16×16 tokens". Odd-numbered layers (numbered in the original 24 layers; the 8 are 16–23) shift the window by 8 spatially and 2 temporally. Each 5-stage block has 5 global tokens (4 registers + zero), and the window also has the global tokens of overlapping blocks as keys. Global tokens see all tokens of their own block. RoPE uses positions within the window (θ = 100, 48 dimensions).
4. **Output**: LayerNorm (with affine) → the first stage of a 5-stage block uses `first_frame_proj_out` [768, 2048] (1 frame × 16×16 × RGB), and other stages use `proj_out` [3072, 2048] (4 frames). Value order is (channel, frame, vertical, horizontal).
5. **Color**: RGB (not Oklab). `pixel = output * std + mean`, mean = (-0.03, -0.088, -0.188), std = (0.458, 0.448, 0.45), clamped to [-1, 1].

Chunk boundaries: the whole video is processed at once, and window shifts cross boundaries (there is no standard VAE "7 stages at a time, overlap 2 and blend"). Frame assignment is 1・4・4・4・4, matching the section 4 confirmation.

### 7.5 Differences from the prediction and impact on the engine

- The extraction point is not `final_video_norm` but **the final block's output (before normalization)**. The 4.1 switch cannot be used as is.
- The pixel head is computation equivalent to 8/36 of the video VAE decoder's layers. It is not "the decoder disappears" but "36 layers become 8, and chunk overlap disappears".
- Parts already sufficient in the engine: curve-form AdaLN, LoRA (ComfyUI and diffusers names), loading ComfyUI int8 (ConvRot) weights, arbitrary video σ, video VAE layer computation.
- Newly needed: (a) pi-H3's time table, (b) replacement of the AdaLN weights and the final layer, (c) replacement of blocks 46–49 weights, (d) dedicated normalization and pixel head (window construction differs from the VAE), (e) generation flow without the video VAE decoder.

## 8. Applying it to the engine (2026-11-21–, branch `pi-h3-prep`, on main f54a9f8 = v0.11.0)

### 8.1 Usage (CLI)

Pass the adapter **as a LoRA**. With pixel head (DWD) use the ComfyUI version's single file (`pi_h3_{2,4}step_dwd_adapter_int8_convrot.safetensors`); without pixel head use the file inside the diffusers-format folder (`pi_h3_{2,4}step_adapter/diffusion_pytorch_model.safetensors`, 0.47 GiB. 8.7). The number of steps is 2 or 4 (match the file. The file itself does not record whether it is 2 or 4). The base is curve-form (pruned, rank 8) H3.

```
H3SPIKE_LORA=…/pi_h3_4step_dwd_adapter_int8_convrot.safetensors H3SPIKE_STEPS=4 build/bin/h3_generate_cli …
```

- `h3_lora_inspect` returns `pi_h3` (`H3_PI_H3_LATENT` / `H3_PI_H3_PIXELS`). The version without the pixel head is distributed only with diffusers names, so read it with those names (`H3_PI_H3_LATENT`, decode with the standard VAE). The diffusers form with a pixel head (`pi_h3_*_dwd_adapter/`, 3.5 GiB) is made an error, advising to use the ComfyUI version.
- `H3_PI_H3_VAE=1`: do not use the pixel head; decode the latent of the last Euler step with the standard VAE (for comparison).

### 8.2 Implementation

| Part | Location | Contents |
|---|---|---|
| Time table | `h3_pi_h3_schedule_build` (`h3_host.c`), `h3.c` | If there is a pi-H3 in the LoRA, use this time table (errors for steps other than 2/4) |
| Override store | `h3_weight_store_open_file`, `dit->overlay`, `h3_dit_store_of` | Open the adapter as a single-file weight store; places that read by name (final layer, resident blocks) read from the adapter if present |
| AdaLN | `overlay` of `h3_dit_schedule_precompute_curve` | Replace the curve projection's weight and bias with the adapter's. Do not use the schedule cache |
| LoRA | existing `h3_lora.c` as is | rank 64, blocks 0–45 (DWD version) |
| Blocks 46–49 | `h3_dit_prepare_overlay_blocks`, `h3_dit_block.c` | In the int8 cache path, restore the replaced OUT/FC1/FC2 (12 matrices) to BF16, then quantize per engine row to int8 and keep resident (1.08 GiB total). The resident path reads by name as is. SSD streaming streams the replaced matrices from the adapter file (8.7) |
| Pixel head input | `prepare_pixel_modulation`, `h3_dit_pixel_head_input` | Head-specific AdaLN (time of the last step) and the video rows of the final block output |
| Pixel head | `src/model/h3_pixel_head.c` | As in 7.4. Activations are resident (BF16 hidden state, Q, K, V, 16 KiB per token. Attention results are written back into Q's location), linear layers 512 rows at a time, attention batches same-size windows of 4096 key rows. Weights are read one layer at a time in F32 (lightened in 8.7. 8.3's figures are before lightening) |
| Generation flow | `h3.c` | If there is a pixel head, do not load the video VAE decoder; send the head's frames through the same output path (resize, encode, `on_frame`) |
| Kernels | `h3_gpu_gather_rows_bf16`, `h3_gpu_scatter_rows_bf16` (new), `h3_gpu_sdpa_batched_kv_bf16` (declaration moved to `h3_gpu.h`) | Collect rows per window and write back |
| Memory estimate | `h3_plan.c`, `h3_plan_generation.c` | For generation using the pixel head, use a "pixel head" stage (1.5 GiB + 19 KiB per head token. Before 8.7, 2.2 GiB + 27 KiB) instead of the video decoder stage. Count only the part of the adapter that remains beside the DiT. Goes into `h3_plan.video_decoder_bytes`, and `peak_stage` is "pixel head" |
| Reference implementation | `tools/pi_h3/pixel_head_ref.py` | numpy version of the pixel head (also undoes ComfyUI's int8/ConvRot) |
| Verification tool | `tests/pixel_head_probe.c` (`build/bin/h3_pixel_head_probe`) | Run the GPU head using only the dumped rows |

### 8.3 What was confirmed (2026-11-21–22, 24 GB M5, int8 cache, seed 42, fox prompt)

Result files are in `~/H3MacPi-models/pi-h3/runs/`.

- **Distillation part**: the 4-step DWD adapter + standard VAE decoding (`H3_PI_H3_VAE=1`) produces video without breakage. LoRA, AdaLN, final layer, blocks 46–49, and the time table are working.
- **Understanding the pixel head**: from the final block's video rows dumped by the engine, the numpy reference implementation produces video nearly identical to standard VAE decoding (`a4_compare.png`, PSNR 31.4 dB. The VAE side is the latent advanced one more Euler step, so they do not match exactly).
- **GPU pixel head = reference implementation**: PSNR with the numpy version is 66.9 dB, and the maximum difference at 8 bits is 1. The result while running inside generation is the same (78.5 dB).
- **2-step version**: the pixel-head image has no breakage. Decoding the same adapter with the standard VAE saturates the colors and becomes rough (`p_compare.jpg`, PSNR between the two 17.5 dB). The 2-step DWD version is meant to be used with the pixel head; `H3_PI_H3_VAE=1` can only be used for comparing the 4-step version.
- **Image quality (4 steps)**: PSNR against standard VAE is 31.4 dB at 384×384, 32.2 dB at 832×480, and 32.4 dB at 1344×768. At 100%, details such as fur are slightly softer with the pixel head (`l_compare.jpg`, `l_crop.png`).

Time (seconds. "Framing" is from after the audio VAE to the end: VAE is load + decode + encode, pixel head is head + encode):

| Size・frames | Steps | Total: head / VAE | Denoise: head / VAE | Framing: head / VAE |
|---|---|---|---|---|
| 384×384・56 | 4 | 43.8 / 56.0 | 29.7 / 30.9 | 5.0 / 16.0 |
| 384×384・56 | 2 | 28.9 / 41.5 | 15.0 / 15.5 | 4.8 / 16.2 |
| 832×480・124 | 4 | 267.2 / 332.0 | 235.0 / 235.0 | 22.9 / 87.8 |
| 1344×768・124 | 4 | 1112.3 / 1186.5 | 1049.8 / 989.4 | 52.8 / 188.1 |

Framing is 3–4× faster. At large sizes most of the total is the DiT, so the total difference is small (6% at 1344×768. These 2 runs have denoising itself off by 60 s, and half the difference is buried in that variation).

Memory (per-stage peak with `H3_MEMORY_TRACE=1`, GiB):

| Size・frames | Pixel head stage | VAE stage (int8) | DiT stage | Estimate (head stage) |
|---|---|---|---|---|
| 384×384・56 (9792 tokens) | 2.27 | not measured | 5.28 | 2.45 |
| 832×480・124 (57720) | 3.55 | 4.54 | 6.65 | 3.69 |
| 1344×768・124 (149184) | 5.79 (head alone. 6.38 with the pre-change layout inside generation) | 4.99 | 8.22–9.12 | 6.04 |

- The pixel head keeps the entire clip's activations resident, so **at large sizes it uses more than the int8 VAE** (the VAE is per tile and does not grow with the canvas). At every size it is smaller than the DiT stage, and the overall peak does not change.
- The first implementation used 24 KiB per token (attention results were kept in a separate array). Writing them back into Q's location brought it to 20 KiB. Output is byte-identical (832×480 went from 3.79 to 3.55 GiB). The 1344×768 value 5.79 is from running `h3_pixel_head_probe` on zero rows of the same shape (at 832×480 it matches the in-generation value: 3.54 and 3.55).
- The adapter itself holds LoRA coefficients and the replaced blocks' 1.08 GiB in the DiT stage. The estimate counts file size × 1.3 (2.65 GiB), about 1 GiB more than actual (measured 5.28 / 6.65 / 9.12 against planned 7.0 / 8.4 / 11.2 GiB).
- **Cannot be combined with token reduction**: adding `H3_TOKEN_REDUCTION=1` (the app's "fastest") makes generation complete but breaks the image (duplicated subjects, vertical seams. `p4tr_compare.jpg`, PSNR 12.4 dB against no reduction). Therefore, when a pi-H3 adapter is present, the engine ignores `token_reduction`, `core_reuse`, and `denoise_reuse` and logs one line (`h3.c`). Even if specified, the image is byte-identical to no reduction. The development environment variable `H3_TOKEN_REDUCTION` still works.
- `make test CCV_DIR=…`: passes (2026-11-22. The 21 requiring real weights or external fixtures are skipped as before). `h3_plan_tests` has 48 items including the pixel head stage.

### 8.4 What was added on the app (Swift) side (2026-11-22)

- `H3LoRAInfo.piH3` (`.none` / `.latent` / `.pixels`). Shows "pi-H3 (video via pixel head, 2 or 4 steps)" in the LoRA row of model management (does not show the count of unsupported tensors. Japanese/English strings exist).
- Added the progress stage name "pixel head" to the "conversion to video" stage (`ProgressEstimator.swift`, `OpenH3Regenerate.swift`). On the engine side, suppressed "encode 0/N" for the pixel head (frames do not arrive until the head's 8 layers finish, so the order is audio VAE → pixel head 0–8 → encode 1/N…).
- Step count uses the existing mechanism: the recommended step count comes from "2step"/"4step" in the filename, and enabling it follows that step count.
- Tests: `Tests/H3MacPiTests/PiH3AdapterTests.swift` (also verifies adapter recognition with `H3_PI_H3_ADAPTER=<file>`. Passes). `swift build` passes.
- Lowered the step count minimum from 3 to 2 (`stepsRange`. The engine accepts from 2). With 3, the 2-step version could not select 2 in either the API or the form, and the recommended step count was rounded to 3, so the engine only returned a "2 or 4 steps" error. `docs/API.md` and its localized versions were also changed to 2–40. The site's settings page (`docs/settings.html`) describes the public version and will be fixed at release.
- Made the API port configurable with the environment variable `H3_API_PORT` (default remains 8420). This is for running the development build on another port alongside the installed app.

### 8.5 What was confirmed by generating in the app (2026-11-22)

The development build (release configuration) was run with `tools/perf/app_status.sh`. Start a copy of the app in a dedicated home (separate settings and projects) and port 8421, and start generation from the local API. The installed app was left open and untouched. Added `--port`, `--lora=<file>` (only adds to the copy's LoRA list), and pi-H3 jobs to the script. The model is MiniMax-H3 GGUF, int8 cache, seed 7, "A cat playing with a ball of yarn." Records are in `~/H3MacPi-models/pi-h3/app-check/results.jsonl`.

| Job | Contents | Result | Total | Pixel head | App max memory |
|---|---|---|---|---|---|
| pi_h3_4step | 4 steps, 512×512・3 s (73 frames) | success | 84.1 s | 9.3 s | 4.86 GiB |
| pi_h3_2step | 2 steps, same as above | success | 53.8 s | 9.8 s | 4.72 GiB |
| pi_h3_fastest | 4 steps + speed mode "fastest" | success (latent identical to pi_h3_4step) | 81.3 s | 9.2 s | 4.10 GiB |
| pi_h3_first_frame | + first image | success (first frame is the input image) | 99.9 s | 9.3 s | 6.19 GiB |
| pi_h3_first_last | + first and last image | success (first and last frames are the input images) | 109.8 s | 8.7 s | 5.25 GiB |
| pi_h3_reference | + reference image (Ref2VA) | success | 98.3 s | 9.3 s | 5.14 GiB |
| pi_h3_continue | continuation of pi_h3_4step | success (below) | 114.4 s | 9.3 s | 5.37 GiB |
| pi_h3_preview | + show intermediate progress | success (obtained a 512×512 preview image) | 86.2 s | 9.2 s | 5.22 GiB |
| pi_h3_large | 4 steps, 960×544・5 s (124 frames) | success | 380.9 s | 27.9 s | 6.41 GiB |
| pi_h3_2step_large | 2 steps, same as above | success | 212.5 s | 29.0 s | 6.06 GiB |
| pi_h3_ssd | 4 steps, SSD streaming | failure (below) | 1.2 s | — | — |

- No video is broken (checked by lining up frames visually). 2 steps has softer details than 4 steps. Audio (AAC) is included.
- Progress appears in the order text encoder → denoise → audio VAE → pixel head → encode, and there are no engine log notices (error, warning, etc.). The memory plan is 7.4 GiB at 512×512 and 9.0 GiB at 960×544 (both DiT stage).
- Even with "fastest", the engine removes token reduction and step reuse, so the latent is the same as normal 4 steps (`.h3lt` hash matches). The MP4 difference is 51.3 dB, about the same as the difference between two runs of the same settings (49.8 dB). The video record (JSON) still says "fastest" and "reuse 2" as specified.
- Continuation: PSNR between the last 22 frames of the original clip and the first 22 frames of the continuation is 31.3 dB. The carried-over frames are also redrawn by the pixel head, so they are not the same image (VAE decoding also redraws, but it was not compared with that value).
- SSD streaming (at this point. Made to work in 8.7) stops right after generation starts with "Could not create video. (Details: … a pi-H3 adapter that replaces block projections … runs resident or with the int8 attention cache, not with SSD streaming)".
- App memory between generations grew from 0.09 GiB to 1.01 GiB over 10 clips. Even non-pi-H3 runs on 2026-11-21 grew to 0.74 GiB over 7, so it cannot be called growth specific to pi-H3 (cause not investigated).
- **Not seen**: the app window itself (operated via API, did not operate the screen). Display of the LoRA row in model management, appearance of the progress bar, display of the estimated duration, following of the step count when enabling the adapter in the form.

### 8.6 Remaining (as of the morning of 2026-11-22. Cleared in 8.7)

1. Confirmation in the app window. Handling when the step count is other than 2/4.
2. App speed mode display and recording. Handling when SSD streaming is selected.
3. Pixel head memory (about 2 GiB fixed + 20 KiB per token). int8 for the head's linear layers.
4. Replaced blocks in SSD streaming. Loading the non-DWD version (diffusers names).
5. Adapter memory estimate.
6. Comparison of the 2-step version with VAE only at 384×384.

### 8.7 Results of clearing 8.6 (2026-11-22)

**Engine**

- **SSD streaming**: stopped refusing and made it work. SSD streaming already has a mechanism to stream ComfyUI int8 weights from a file, so only the replaced matrices are streamed from the adapter file (`prepare_stream_rows` selects the store with `h3_dit_store_of`). 384×384・56 frames・4 steps in 70.0 s, DiT stage 3.71 GiB, image not broken (`ssd_compare.jpg`. Since the base quantization differs from the int8 cache result, the composition changes even with the same seed: PSNR 15.3 dB).
- **Version without pixel head (diffusers format)**: made `pi_h3_{2,4}step_adapter/diffusion_pytorch_model.safetensors` (0.47 GiB) readable. The LoRA part was already readable with the existing name mapping; only the AdaLN and final layer name mappings were added (`alias_name` in `h3_weights.c`). The name correspondence was verified by comparing the two formats with the same contents (the DWD diffusers version and the single-file version) byte by byte: 366 of 412 match, and the remaining 46 are the B of fc1's LoRA, which match when the first and second halves are swapped (handled by the existing LoRA mapping). Both 4-step and 2-step decode with the standard VAE without breaking (`diffusers_compare.jpg`, `m_2step_compare.jpg`). The 2-step saturation seen when decoding the DWD version with the VAE does not occur in this version. The diffusers form with a pixel head (3.5 GiB) is still an error, advising the single-file version.
- **Temporary area of replaced blocks remained**: in the int8 cache path, when restoring 12 matrices to BF16 and quantizing, the BF16 temporary matrices (2.2 GiB total) were not released until the end of generation. Now released per matrix (`h3_dit_prepare_overlay_blocks`). The DiT stage went from 5.01 → 3.35 GiB at 384×384 and 6.55 → 4.71 GiB at 832×480. Frames identical.
- **Pixel head memory**: reduced the work arrays (linear layers 4096 → 512 rows at a time, attention 24576 → 4096 key rows at a time. Frames identical, time same), and changed the resident hidden state from F32 to BF16 (20 → 16 KiB per token. Difference from the reference remains max 1 at 8 bits, PSNR 66.9 → 60.1 dB). The head's linear layers remain F32 (read one layer at a time, 0.26 GiB. Not int8).
- **Memory estimate**: count only the adapter part remaining beside the DiT (`h3_lora_info.pixel_head_bytes`・`replaced_bytes`. Of the 2.04 GiB file, LoRA coefficients etc. are 0.44 GiB, the pixel head 0.60 GiB, and the replaced blocks 1.00 GiB). The pixel head stage is 1.5 GiB + 19 KiB per token.
- Layer reduction (45 layers) and fast mode (CCV) did not break the image when combined with pi-H3 (`layers_ccv_compare.jpg`. 45 layers changes the composition). Not disabled.
- `make test CCV_DIR=…`: passes (20 skips).

Memory (per-stage peak inside generation, GiB. 24 GB M5, int8 cache, 4 steps):

| Size・frames | DiT stage: before → after | Pixel head stage: before → after | Version without pixel head: DiT / VAE stage | Estimate (overall peak): before → after |
|---|---|---|---|---|
| 384×384・56 | 5.28 → 3.35 | 2.27 → 1.55 | not measured | 7.0 → 5.9 |
| 832×480・124 | 6.65 → 4.71 | 3.55 → 2.11 | 3.72 / 4.27 | 8.4 → 7.4 |
| 1344×768・124 | 8.22–9.12 → not measured | 5.80 → 4.04 (head alone) | not measured | 11.2 → not measured |

- With the pixel head version, the overall peak became the text encoder stage (about 4.85 GiB) or the DiT stage. At 832×480 the pixel head stage (2.11 GiB) is half the int8 VAE stage (4.27–4.57 GiB).
- 1344×768 generation (about 18 minutes) was not rerun. Only the head-alone value.

Time (832×480・124 frames, seconds): with pixel head 2 steps 151.5, 4 steps 273.1. Without pixel head (VAE decoding) 2 steps 215.4, 4 steps 339.7.

**App**

- **Step count**: when a pi-H3 adapter is on, refuse steps other than 2/4 before starting generation (`PiH3Rules`. In the form, the line above the generate button; the API returns 409). "The additional model "…" (pi-H3) generates in 2 or 4 steps. Set "Generation steps" in advanced settings to 2 or 4." A step count different from the adapter file (e.g., the 2-step version at 4 steps) is not stopped.
- **Speed mode and reuse**: not used while the adapter is on (`stepReuseApplies`). In advanced settings, disable the selection and show the reason; the form's settings row and the video record use the values actually used (standard, reuse 1). Keep the form's setting values.
- **Duration estimate**: for pixel head generation, separate the learned values and put the measured values as initial. At 512×512・3 s, "about 1 second left" 1 second before the end (before the fix, "about 21 seconds left" 6 seconds before the end).
- **diffusers-format files**: all are named `diffusion_pytorch_model.safetensors`, so show them in the list by folder name (`pi_h3_4step_adapter`) and read the step count from there too.
- **Window**: only the development build's window was captured and checked (`~/H3MacPi-models/pi-h3/app-check/shots*`). Progress is "denoise 2/4 steps" → "conversion to video", and the settings row is "Steps 4・reuse 1・additional model: …". Since clicking is not possible, **the LoRA row in model management and the note in advanced settings were not seen**.
- Tests: 5 `PiH3AdapterTests` (2 require the real adapter. Both specified and pass). `check_localizations.sh` has 1519 items with nothing missing.

Final confirmation in the app (`tools/perf/app_status.sh`, 512×512・3 s, seed 7, int8 cache. All 14 jobs as intended):

| Job | Result | Total | Framing | DiT stage | Head / VAE stage |
|---|---|---|---|---|---|
| pi_h3_4step | success | 87.3 s | pixel head 9.2 s | 3.75 GiB | 1.63 GiB |
| pi_h3_2step | success | 46.4 s | 8.7 s | 3.85 | 1.76 |
| pi_h3_fastest (specified fastest) | success. Record says "standard, reuse 1" | 80.6 s | 9.2 s | 3.97 | 1.82 |
| pi_h3_first_frame | success | 98.2 s | 9.2 s | 4.13 | 1.86 |
| pi_h3_first_last | success | 109.9 s | 8.6 s | 4.27 | 1.98 |
| pi_h3_reference | success | 98.6 s | 8.7 s | 4.29 | 2.06 |
| pi_h3_continue | success | 114.6 s | 9.2 s | 4.51 | 2.01 |
| pi_h3_preview | success | 87.0 s | 9.3 s | 4.36 | 2.54 |
| pi_h3_large (960×544・5 s) | success | 383.5 s | 27.4 s | 5.85 | 3.53 |
| pi_h3_2step_large (same, 2 steps) | success | 209.1 s | 27.9 s | 6.44 | 3.73 |
| pi_h3_vae_4step (version without pixel head) | success | 109.8 s | VAE 39.8 s | 4.20 | 5.83 |
| pi_h3_vae_2step (same, 2 steps) | success | 77.2 s | VAE 40.9 s | 4.56 | 6.22 |
| pi_h3_ssd (SSD streaming) | success | 117.6 s | pixel head 8.7 s | 6.23 | 3.36 |
| pi_h3_steps_refused (specified 8 steps) | refused before starting (409) | — | — | — | — |

- The stage values in this table include memory the app keeps between generations. It grew from 0.09 → 1.94 GiB over the 14 clips, so later jobs appear larger (8.8 item 2 below).

### 8.8 Remaining (as of noon 2026-11-22. Cleared in 8.9)

1. Parts of the app screen not seen (the LoRA row in model management, the note in advanced settings).
2. App memory keeps growing between generations (not investigated).
3. Re-measurement inside 1344×768 generation.
4. Whether to stop step counts different from the adapter file.
5. int8 for the pixel head's linear layers. Loading the diffusers form with pixel head.
6. The site settings page's step range and the pi-H3 description (at release).

### 8.9 Results of clearing 8.8 (2026-11-22)

- **Re-measurement of 1344×768・124 frames・4 steps** (after improvements, pixel head before int8): total 1094.3 s. DiT stage 7.29 GiB (8.22–9.12 before improvement), pixel head stage 4.08 GiB (6.38 before improvement), text encoder stage 4.87 GiB. Estimate 10.1 GiB (DiT stage).
- **int8 for the pixel head**: made the 4 linear layers of a layer (QKV, attention output, 2 MLP) int8 in the same way as the video VAE decoder (M5 tensor units. `H3_VAE_INT8=0` returns to F32. Non-M5 Macs stay F32). Feature expansion and the final projection stay F32.

  | Size・frames (head alone) | Time: F32 → int8 | Memory: F32 → int8 |
  |---|---|---|
  | 384×384・56 | 4.18 → 1.77 s | 1.53 → 2.39 GiB |
  | 832×480・124 | 22.69 → 7.06 s | 2.12 → 2.23 GiB |
  | 1344×768・124 | 59.46 → 17.27 s | 4.04 → 3.95 GiB |

  - Image quality: PSNR with the F32 head 46.2 dB, maximum difference at 8 bits 11 (384×384. `int8_head_compare.png`, visually indistinguishable). 46.3 dB with the reference implementation.
  - Memory: the int8 path uses about 0.9 GiB more while preparing the first layer. For small clips that becomes the head's peak (2.39 GiB at 384×384), but smaller than the DiT or text encoder stage. For large clips nearly the same. Aligning row counts did not change it, so it is not the number of kernel shapes (what holds it was not investigated). The estimate is "2.5 GiB, or the larger of 1.5 GiB + 19 KiB per token".
  - Whole generation (384×384・56 frames): 4 steps 42.8 → 40.3 s, 2 steps 28.3 s.

- **Stopping different step counts in advance**: when the adapter's "steps" (entered from `2step`/`4step` in the filename, changeable in model management) and the generation step count differ, refuse before starting generation. "The additional model "…" (pi-H3) is for 4 steps. Set "Generation steps" in advanced settings to 4." Since the file itself does not record the step count, files whose name cannot be read only get the "2 or 4" check.
- **App screen**: added `POST /api/window/show` (`{"panel": "advanced_settings" | "model_manager" | "none", "section"?}`), and captured the advanced settings and model management sheets from the API. Advanced settings says "pi-H3 additional models generate in 2 or 4 steps.", the speed selection is disabled with a reason, and reuse is disabled with a reason (`~/H3MacPi-models/pi-h3/app-check/panels/`). Model management's LoRA row shows "native・46/50 blocks・rank 64・pi-H3 (video via pixel head…)", and the version without pixel head shows "pi_h3_4step_adapter" "diffusers・50/50 blocks・rank 64・pi-H3 (…)", with 4 or 2 in the "Steps" column (`panels2/`). The row labels were later changed to "pi-H3 (video via pixel head)" and "pi-H3 (decode with video VAE)" (which step count is shown in the "Steps" column). The screen after the change was not captured.
- **Confirmation in the app** (int8 pixel head, 512×512・3 s): pi_h3_4step 83.7 s (pixel head 2.7 s. Before int8 87.3 s・9.2 s), pi_h3_2step 40.9 s, pi_h3_first_frame 95.3 s, pi_h3_continue 108.7 s, pi_h3_large (960×544・5 s) 364.2 s (pixel head 7.7 s. Before 383.5 s・27.4 s), pi_h3_vae_4step 109.3 s, pi_h3_ssd 110.8 s. pi_h3_steps_mismatch (2 steps with the 4-step version) and pi_h3_steps_refused (8 steps) both refused with 409 before generation.
- `tools/perf/app_status.sh`: `--lora` puts the added LoRA at the head of the list (so it is visible in model management). Added job pi_h3_steps_mismatch.

### 8.10 Remaining

1. App memory keeps growing between generations (not investigated. Another session has a suggestion).
2. What the pixel head's int8 path uses about 0.9 GiB for at first.
3. Loading the diffusers form with pixel head (considered unnecessary because the single-file version with the same contents exists).
4. The site (settings page step range, pi-H3 addition to the LoRA description) is prepared in the release branch.

### 8.11 Confirmation with the v0.12.0 release build and comparison with ComfyUI-piFlow (2026-11-22)

- **Release build** (pre-signing binary, operated via local API separately from the installed app): 26 jobs all as intended. The 5 normal settings (256×256, 512×512 int8 cache and SSD streaming, first image, reference image) have latents byte-identical to the v0.10.0 records. pi-H3 is 16 jobs (including "resident". Resident is 290 s at 512×512・3 s, maximum memory 21.4 GiB). Records in `~/H3MacPi-models/release-0.12.0-check/app/results.jsonl`.
- **Time in the app** (512×512・3 s, app warmed up): normal 20 steps 206 s, with pixel head 4 steps 68 s・2 steps 37 s, without pixel head 4 steps 100 s・2 steps 71 s. The first generation after launch is about 15 s longer (84 s). For 672×384・5 s, the 3-prompt average is with pixel head 4 steps 2 min 18 s・2 steps 1 min 08 s, without pixel head 4 steps 3 min 05 s・2 steps 2 min 04 s (normal 20 steps 10 min 45 s, Turbo LoRA 4 steps 3 min 02 s: measured 2026-11-09).
- **What comparison showed**: with the same prompt and seed, with and without pixel head at the same step count give nearly the same scene. The 2-step and 4-step versions give different scenes.
- **Fixed before release**: adding the version without pixel head (all named `diffusion_pytorch_model.safetensors`) from "Download" etc. and moving it to the LoRA folder made the list name "LoRA" and the step count unreadable. When moving, use the original folder name as the filename.
- **Comparison with ComfyUI-piFlow (v1.4.1, 2026-11-21)**: the time table matches (`max_raw_t` 0.93・0.96, σ calculated from `final_step_size_scale` 0.6 matches the engine's σ). The base is pruned FL2VA, and the supported conditioning is text, first image, last image, the same as our assumptions. The guidance to save the version without pixel head under the name `pi_h3_4step_adapter.safetensors` also gives the same name as the fix above.
- **What we do not have**: the ComfyUI version and the distributor's implementation use Sol-Attn (block-sparse attention) for DiT attention except the first 2 blocks. It is written that on RTX 3090, 2 steps 864×480・5 s is 14.6 s and 1344×768・5 s is 41.0 s. Ours uses dense attention: 832×480・5 s 2 steps 151.5 s, 1344×768・5 s 4 steps 1094 s. Sol-Attn was investigated and deferred in section 5 of `plans/SPEEDUP_ROADMAP.md`. In pi-H3, DiT attention is most of the time, so the value of reevaluating it has increased. ComfyUI version notes: int8 Sol visibly degrades pi-H3 video (BF16 Sol is closer to official). Setting `extra_tokens` from 256 to 0 removed block-like seams (the same kind of breakage as the vertical seams from our token reduction).

### 8.12 After the v0.12.0 release: diffusers form with pixel head (2026-11-22)

- **Background**: in v0.12.0, adding `pi_h3_2step_dwd_adapter/diffusion_pytorch_model.safetensors` (F16, 3.8 GB) produced "Cannot load as MiniMax-H3: /Users/…". This form was not read by design, and because the engine's reason text starts with the file location, it did not fit in the row's 2 lines, and the guidance "use the single-file version" was not visible. In the distributor's table the folder name is shown first in bold, so choosing this is natural.
- **Made readable**: read the replaced block matrices with diffusers names (`transformer_blocks.N.attn.to_out.0`, `ff.net.0.proj`, `ff.net.2`). `ff.net.0.proj` is in [value; gate] order, so swap the halves when reading (`h3_weight_halves_swapped`. The resident and int8 cache paths use `expand_tensor`, and SSD streaming's `read_stream_matrix_thread` reads the second half of the file first). SSD streaming can also stream F16 safetensors. Pixel head weights have the same names and can be read as F16.
- **Verification**: relative difference between the single-file version (values restored from int8) and the diffusers version's matrices: attention output 1.0–1.1%, FC2 0.9%, FC1 0.9% with swapping (141% without), pixel head matrices 0.8%. The difference is the int8 quantization of the single-file version.
- **Generation** (384×384・56 frames, seed 42): 4 steps 42.2 s (single-file 44.1 s), DiT stage 3.36 GiB, pixel head stage 2.04 GiB (single-file 1.64 GiB). PSNR with the single-file version: 4 steps 22.5 dB, 2 steps 31.1 dB, SSD streaming 4 steps 27.3 dB, all the same scene without breakage (`q4_compare.jpg`, `q_more.jpg`).
- **App** (release-configuration build, via API): `pi_h3_dwd_diffusers` 70.3 s, `pi_h3_dwd_diffusers_ssd` 108.2 s. The latents of `base_3s` and `pi_h3_4step` are byte-identical to v0.12.0. Model management shows "pi_h3_2step_dwd_adapter" "diffusers・46/50 blocks・rank 64・pi-H3 (video via pixel head)".
- **Reason display**: when loading fails, the reason replaces the file location with the filename and shows it to the end (up to 6 lines, also in the tooltip). Verified on screen with one unreadable file placed.
- Memory estimate: replaced blocks are counted by the amount resident in int8 (number of values) regardless of file form (`replaced_values`).

### 8.13 Skipping blocks with HyperFlow's clues (2026-11-22)

- **Trigger**: a report on the CUDA version. Putting a pi-H3 adapter on the HyperFlow H3 Flash body distorted faces and faded colors (the cause is the 18 low-rank blocks HyperFlow retrained). Instead, with normal H3's pi-H3, skipping the blocks HyperFlow removed and the especially shrunken blocks preserved quality and was faster (7 blocks: 6, 8, 9, 12, 21, 22, 23). The fact that H3MacPi does not use LoRA with HyperFlow is consistent with this result.
- **Verified block correspondence**: matched each block's BF16 normalization weights (norm1, norm2, q_norm, k_norm) of HyperFlow (FL2VA, Q4_K_M GGUF, 47 blocks) against normal H3 (GGUF, 50 blocks). All 47 match the original blocks bit-for-bit (relative difference 0, next best 0.24 or more), and the original blocks with no match are **6, 21, 22**. The 18 low-rank blocks are 1, 2, 4, 7–18, 20, 23, 49 in original numbering. The smallest retained fraction compared with the dense matrix is 8 (12.1%), 11・12・23 (13.0%), 9 (13.8%), 4 (13.9%), 7 (14.8%). The CUDA version's 7 (the 3 removed + 8, 9, 12, 23) roughly match the top of this ranking (only 11 and 9 swap).
- **Engine**: `H3_DIT_SKIP_BLOCKS=6,8,9,12,21,22,23` skips the named blocks (`configure_named_blocks`, h3_dit_setup.c. Only 1–48, does not work for HyperFlow). Takes precedence over the layer count setting. The default does not change.

**Measurements** (M5 24GB, app (development build) via API, int8 cache, 672×384・5 s, seed 42, single-file version with pixel head. Time is the denoise stage, total in parentheses):

| Configuration | Cat 4 steps | Talking person 4 steps | Cat 2 steps |
|---|---|---|---|
| 50 blocks (current default) | 136.1 s (144.9) | 138.7 s (153.8) | 67.8 s (83.4) |
| Skip HyperFlow's 7 (43) | 122.0 s (131.5) | 118.5 s (134.1) | 58.5 s (73.6) |
| Skip only the 3 removed (47) | 130.1 s (139.1) | 129.4 s (145.0) | 63.5 s (79.1) |
| 43 with the current layer count setting (chosen by gate rank) | 118.3 s (127.2) | 118.6 s (133.8) | 58.5 s (73.6) |

- **Speed**: skipping 7 shortens denoising by 10–15%. With the same 43 blocks, speed is the same whichever blocks are skipped (no difference from the current layer count setting).
- **Memory**: unchanged (peak 3.8–4.7 GiB. Because the DiT weights are not resident with the int8 cache. The effect corresponding to the CUDA version's resident 11.2 → 9.7 GiB does not exist in this compute mode).
- **Image** (`~/H3MacPi-models/pi-h3/skip-blocks/sheet_{cat4,talk4,cat2}.jpg`): no configuration breaks. All compositions change from 50 blocks. PSNR against 50 blocks: for the talking person, 7 blocks 19.95 dB・3 blocks 21.50 dB・gate 43 13.73 dB (gate 43 becomes a different person and background. Selecting with HyperFlow's clues preserves the same person and composition). For the cat, 4 steps 12.5–12.7 dB, 2 steps 14.2–14.5 dB, all three about equally far. Mouth movement does not get smaller with 7 (visual). Audio-lip sync was not confirmed by listening.
- **What was learned**: with the same number of blocks, selecting with HyperFlow's clues can be closer to the 50-block image than the current gate ranking (talking person). Speed is the same. Audio was measured in 8.14 (with 7, the cat's ambient sound breaks).
- Uncertain: one generation each, 2 prompts. 2-step talking person, with image, SSD streaming/resident (should use less memory since the DiT weights need not be read) were not tried.

### 8.14 Omitting blocks in HyperFlow order in the layer count setting (2026-11-23)

- **Change**: when "layers to use" (`dit_layers` in the API) in advanced settings is below 50, changed the blocks to omit from smallest gate to HyperFlow order (`hyperflow_drop_order`, h3_dit_setup.c). The order is the 3 removed (6, 21, 22), then the low-ranked blocks in increasing retained fraction (8, 12, 23, 9, 11, 4, 7, 18, 17, 13, 10, 14, 15, 16, 20, 2). 11 is the same 13.0% as 12・23 but is placed after 9 so that 43 layers becomes the CUDA version's 7 and the 7 measured here. 1 and 49 are low-rank but not omitted, same as the gate ranking. Beyond 19 (below 31 layers, API only) uses gate order. `H3_DIT_LAYER_POLICY=gate` restores the original order, `=uniform` uses even spacing. Does not work on the HyperFlow body (it does not use layer count to begin with).
- **Measured audio** (including 8.13's videos; RMS, fraction of energy above 4 kHz, fraction of clipped samples, spectrogram. `~/H3MacPi-models/pi-h3/skip-blocks/spec_sheet.jpg`, `spec_sheet_order.jpg`, images `frames_order.jpg`). The shape when 45 layers (gate order) broke audio in 0.2.0 was large broadband noise and band-like sound (-49 dB → -24 dB).

| Configuration | pi-H3 cat 4 steps (672×384) | Normal H3 cat 20 steps (256×256, seed 7) |
|---|---|---|
| 50 | -16.3 dB, clipping 0% | -46.2 dB, above 4 kHz 11% |
| 47 (HyperFlow order) | -15.7 dB, 0%. Same shape as 50 | -42.8 dB, 13%. Same shape as 50 |
| 46 (HyperFlow order) | -12.9 dB, 0%. A few vertical streaks appear | — |
| 45 (HyperFlow order) | -5.3 dB, 6.7%. Band-like sound (broken shape) | -38.4 dB, 56%. Broadband noise and band-like sound begin to appear |
| 44・43 (HyperFlow order) | -5.7 dB・-5.3 dB, 5.2%・6.5%. Broken shape | — |
| 47 (gate order) | -10.9 dB, 0.02%. Band-like sound appears | — |
| 45・43 (gate order) | 43: -6.5 dB, 6.4%. Broken shape | 45: -13.2 dB. Same breakage as 0.2.0 (large broadband noise and band-like sound) |

- Talking person (pi-H3 4 steps): at 45 layers (HyperFlow order) and at 43 layers, the voice shape looks the same as 50 (-11.2 dB). Gate 43 mixes in band-like sound. pi-H3 cat 2 steps at 45 is -7.8 dB (50 is -11.5 dB), with a little band-like sound.
- **Image**: no breakage at any layer count (`frames_order.jpg`).
- **Speed** (comparison within the same run. Machine state differs from 8.13's run, and the same configuration was about 10% faster, so do not compare across runs): normal H3 denoise 50 layers 128.6 s, 47 layers 118.2 s (-8%), 45 layers 115.6 s. pi-H3 cat 4 steps 46 layers 118.5 s, 45 layers 108.0 s, 44 layers 104.4 s.
- **What was learned**: HyperFlow order is closer to 50 layers in both audio and image than gate order at the same layer count. Audio was preserved down to 47 layers (2 scenes). At 45 layers, even HyperFlow order breaks ambient sound (cat). Voice (talking person) was preserved at 45. Changed the app's warning to "in the range tested, preserved down to 47 layers; at 45 it turned into noise".
- **What changes**: past videos made with fewer than 50 layers will not be the same image even with the same seed (the omitted blocks change). Records keep only the layer count, not the order.
- Uncertain: one generation each, scenes are only the cat and the talking person. Not heard by ear (only numbers and spectrograms). With image, SSD streaming/resident, and M1–M4 not tried. The site's settings explanation ("strong noise at 45 layers" in `docs/{,en/}settings.html`) will be fixed at release.

### 8.15 Trying Sol-Attn (block-sparse attention) (2026-11-25, branch `pi-h3-sol`)

- **Trigger**: an article (note.com, 2026-11-24) using ComfyUI + ComfyUI-piFlow on a 64 GB Mac Studio reported 864×480・124 frames・2 steps at 141.4 s without Sol-Attn and 110.4 s with it. However, the article itself says all 124 frames matched, and on Mac Sol-Attn runs as dense attention (the distributor's Sol is CUDA CuTe-only. ComfyUI itself silently falls back to dense attention on unsupported devices).
- **This app under the same conditions** (24 GB M5, CLI in the same environment as the app. Without passing `H3_INT8_STREAM_MLP=1`・`H3_QWEN_PREFETCH_DEPTH=1`, the FFN int8 becomes resident for all blocks and the DiT stage becomes 13.6 GiB): dense attention 136.8–137.8 s (denoise 120 s, about 60 s per step). Fast mode (CCV int8 dense attention) 123.0 s (denoise 106 s).
- **One attention measurement** (actual Q/K/V dumped from 864×480 generation. 15,437 rows = text 38 + audio 414 + video 14,985. Blocks 2/step 0, 25/1, 49/1. `~/H3MacPi-models/pi-h3/sol-bench/results.txt`):

| One attention (56 heads) | Time | Relative L2 vs current output |
|---|---|---|
| MPSGraph (current default) | 653–666 ms | — |
| ccv int8 dense attention | 452–474 ms | 1.9–7.2% |
| ccv int8 Sol, tau 0.5 | 233–248 ms | 8.3–11.0% (blocks computed exactly 37–40%) |
| ccv int8 Sol, tau 1.0 | 169–177 ms | 12.1–15.7% (same 27–29%) |

  Attention is about 55% of one step (about 33 s over 50 calls). ccv's FP16 Sol (`SolAttentionKernel`) failed shader compilation on this SDK (address space mismatch. Same kind as what was fixed in the int8 version).
- **Engine**: `h3_params.sparse_attention`・`sparse_attention_tau` (0 means 0.5). For diagnostics `H3_ATTENTION_BACKEND=ccv_sol`・`H3_SOL_TAU`・`H3_SOL_FIRST_BLOCK`. Calls ccv's `NAInt8SolAttentionKernel` through the existing FP16 row-major bridge (B64, Q64, local radius 1). Following the distributor, the first 2 blocks stay dense, and rows before the target video (text, conditioning, audio) are not thinned (neither as queries nor keys). Cannot be used together with fast mode. Requires a CCV_DIR build and M5's neural accelerator (same as fast mode). Block 2/step 0 output matches the benchmark on the same input with relative L2 0.17% (difference between BF16 and FP16 output).
- **Generation** (CLI, same environment as the app, once each):

| | Researcher・seed 42 | Cat・seed 7 |
|---|---|---|
| Dense attention | 137.3 s (denoise 120.4) | 137.8 s (120.9) |
| Sol, tau 0.5 | 101.3 s (84.1) | 101.9 s (84.9) |
| Sol, tau 1.0 | 94.7 s (77.5) | 94.4 s (77.2) |

- **Image** (`~/H3MacPi-models/pi-h3/sol-run/sheet.jpg`・`cat_sheet.jpg`): no breakage. No block-like seams at 100% either. Composition changes from dense attention (PSNR 14–20 dB. For the researcher, the same person and motion with different camera distance and background. For the cat, the composition is also close).
- **Audio** (`spec_sheet.png`・`cat_spec_sheet.png`): shape similar to dense attention, with no broken shape (broadband noise, band-like sound). However, loudness increases: researcher RMS -22.4 → -17.2 / -18.0 dB, cat -30.1 → -25.3 / -21.8 dB (tau 0.5 / 1.0).
- **Memory**: process peak 5.2 → 6.2 GB (the bridge's FP16 Q/K/V/output and ccv work area). The plan's estimate does not count this, same as fast mode.
- **App**: changed the "fast mode (experimental)" checkbox in advanced settings to a 3-way choice "attention computation (experimental): standard / fast (int8) / Sol-Attn (sparse)", and only for Sol-Attn show "thinning strength: slightly fast (0.5) / fast (1.0)". On M5 (`H3Engine.fastAttentionAvailable`) it can be selected for any generation. Passed through presets, projects, video records (`solTau`), time estimates (history per tau), chained generation, and Open-H3 redraw. The API is `"sol_attention": true` and `"sol_tau"` (0.5 or 1.0).
- Uncertain: 2 scenes, once each. Not heard by ear (including dialogue-lip sync). 672×384・1344×768・4 steps・normal 20 steps・with image・SSD streaming not tried.

#### 8.15.1 Generation without pi-H3 (2026-11-25–26)

Ran the app (`ba48dc0` release-configuration build) via API, separately from the installed app. Standard settings (int8 cache・20 steps・reuse 2・quality priority), cat prompt, seed 7, 5 s, once each, AC power. Records in `~/H3MacPi-models/pi-h3/sol-std/` (`work/results.jsonl`, frame lists `m_sheet.jpg`・`l_sheet.jpg`, spectrograms `m_spec.png`・`l_spec.png`).

| Size | Attention | Generation time | of which denoise | Peak | Denoise stage | PSNR vs standard | Audio RMS |
|---|---|---|---|---|---|---|---|
| 512×512 | Standard | 379.7 s | 307.4 s | 4.62 GiB | 2.81 GiB | — | -50.0 dB |
| 512×512 | Fast (int8) | 363.1 s | 296.3 s | 5.02 GiB | 3.41 GiB | 18.7 dB | -54.0 dB |
| 512×512 | Sol 0.5 | 320.8 s | 256.9 s | 4.69 GiB | 3.89 GiB | 17.9 dB | -60.1 dB |
| 512×512 | Sol 1.0 | 310.8 s | 246.4 s | 4.78 GiB | 3.90 GiB | 16.5 dB | -59.9 dB |
| 960×544 | Standard | 965.6 s | 861.6 s | 4.71 GiB | 4.27 GiB | — | -66.2 dB |
| 960×544 | Fast (int8) | 854.9 s | 749.8 s | 6.00 GiB | 5.94 GiB | 20.5 dB | -65.6 dB |
| 960×544 | Sol 0.5 | 758.2 s | 654.0 s | 6.89 GiB | 6.89 GiB | 19.8 dB | -65.4 dB |
| 960×544 | Sol 1.0 | 645.0 s | 541.6 s | 6.89 GiB | 6.89 GiB | 19.6 dB | -62.5 dB |

- **Speed**: denoising is shorter by 4% (fast)・16% (Sol 0.5)・20% (Sol 1.0) at 512×512, and 13%・24%・37% at 960×544. Larger sizes benefit more (because attention is a larger share). ccv calls are 528 times (11 evaluated steps × 48 blocks with reuse 2). Only the first clip (512×512 standard) includes the text encoder (about 6 s).
- **Memory**: the denoise stage grows 4.27 → 5.94 (fast) → 6.89 GiB (Sol) at 960×544, and the process peak also became 6.89 GiB (Sol's FP16 Q/K/V/output bridge and ccv work area. Proportional to token count). Swap during generation is 2.7 → 3.4 GiB. The plan's estimate does not count this.
- **Image**: none break. No block-like seams at 100% (`l_crop.png`). Composition changes from standard (PSNR 16–21 dB, about the same difference as fast mode). Sol 1.0 at 960×544 became a different cat from the other 3.
- **Audio**: none have broken shapes (broadband noise, band-like sound). Loudness, unlike pi-H3, decreased at 512×512 (-50.0 → -60 dB). 960×544 is nearly the same (-66 → -65 to -62 dB). It cannot be said that Sol makes audio louder; consider it one of the ways it changes from standard. Not heard by ear.
- Uncertain: 1 scene, once each. 10 s or longer, with image, SSD streaming, combination with speed mode not tried.

### 8.16 Omitting H3-Tiny's 8 blocks (2026-11-30, `plans/H3_TINY_PLAN.md` section 2)

- Omitting the 8 blocks (6–11, 13, 15) that H3-Tiny (33B → 17B pruning) chose to protect audio with `H3_DIT_SKIP_BLOCKS`, at the same 42 layers, produced no broken shapes in 5 cat scenes (pi-H3 4/2 steps and normal H3, fef7ab2 and v0.13.0), whereas HyperFlow order (42/43 layers) breaks audio in every scene. The image is also close to the 50-layer composition. Denoising is about 15% shorter. At 40 layers (also omitting 12, 14) it breaks. Scenes such as the talking person and changing the order of the layer count setting are for the future.
- Talking person, music, ambient sound, reference image scenes (`plans/H3_TINY_PLAN.md` section 3):
  - With HyperFlow-style 42 layers, ambient sound broke in all 3 clips. The voice transcription did not change.
  - With H3-Tiny-style 42 layers, no broken shape appeared.
  - With a reference image, both 42-layer variants showed the second reference image as is in 2 steps and normal H3. The omission order does not fix it.
  - Breakage did not occur at 43–49 layers and first occurred at 42 (3.7). Omitting only block 6, or omitting the 7 other than 6, does not break. The 43 layers that keep 6 preserved the reference image while shortening the DiT by 13–15%.
  - The 43 layers that keep 6 (omitting 7–11, 13, 15) did not break audio in the 6 cat and ambient-sound places either (3.8). Proposed omission order: 49–43 layers 10, 7, 9, 11, 8, 13, 15; 42 layers 6.

### 8.17 pi-H3 1.5 (2026-12-05, `plans/PI_H3_1_5.md`)

The 1.5 adapter has the same tensor names as 1.0 and differs only in sampling constants (max_raw_t 1.0, final step 0.5). The version is determined by the filename (`pi_h3_1_5_`). Branch `pi-h3-1-5-schedule`, PR #7. Compared with 1.0 on 5 scenes × 2/4 steps, neither video nor audio broke. Audio shift still seems to be the default 12 in 1.5 (3 increases low frequencies). Listening confirmation remains. Results are in `plans/PI_H3_1_5.md`.
