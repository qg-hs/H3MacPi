# HyperFlow H3 Flash (13.7B, 4/6/8 steps) support — Plan

English | [简体中文](HYPERFLOW_PLAN.zh-Hans.md) | [繁體中文](HYPERFLOW_PLAN.zh-HK.md)

Created 2026-11-08 (base commit main ba59ec7). A plan to make the **GGUF version** of HyperFlow H3 Flash (a MiniMax-H3-derived Transformer by Video Rebirth) generatable with H3MacPi's C/Metal engine. Python is not used.

- Model: https://huggingface.co/VideoRebirthAI/hyperflow-h3-flash (`fl2va_gguf/`, `ref2va_gguf/`)
- Code: https://github.com/Video-Rebirth/hyperflow-h3-flash (Apache-2.0. `integrations/stable-diffusion.cpp/hyperflow-two-time.patch` is MIT, the ComfyUI node `Video-Rebirth/ComfyUI-HyperFlow-Flash` is GPL-3.0)
- Weight license: derivative of the MiniMax H3 Community License Agreement (regional restrictions, "MiniMax H3" attribution, and disclosure of AI generation are the same as the original model)

## 1. Purpose and expectations

- HyperFlow compresses the MiniMax-H3 Transformer to 13.7B (fl2va) / 13.9B (ref2va) and produces video + audio in 4/6/8 steps without CFG. The text encoder and the video/audio VAE use the same files as the original H3.
- H3MacPi already has Turbo (4-step LoRA) and DMAD. **On M5 the speed advantage is small**: attention still has hidden dimension 5376 and 56 heads, and at 1344×768 attention accounts for most of the computation. Estimating each step at 80–90% of the original H3, 6 steps is slower than Turbo's 4 steps, and 4 steps is only 10–20% faster.
- There are two expected advantages.
  1. **M1–M4 SSD streaming**: the amount read per step is about half (Transformer Q4_K_M 9.05 GB versus about 17 GB).
  2. **Quality at few steps** (distilled model versus Turbo LoRA. Unknown until measured).
- M5's resident memory is expected to be about 15 GiB versus the current int8 resident (about 18 GiB), so there is no big difference.
- Adoption will be decided by the measurements in phase 5. If it does not match Turbo/DMAD/standard 20 steps in quality, it will remain "experimental" or be rejected, and the results will be kept in the appendix of this document.

## 2. Confirmed facts

### 2.1 HyperFlow's GGUF (actual header, 2026-11-08, Q4_K_M)

fl2va `minimax_h3_fl2va_hyperflow_flash_14b-Q4_K_M.gguf` (9.05 GB, 647 tensors), ref2va likewise `ref2va` (9.22 GB, 683 tensors). Both are GGUF v3, with **zero metadata** (no `general.architecture`, alignment default 32).

- **Tensor names follow ComfyUI's MiniMax-H3 layout** (`blocks.N.attn.*`, `blocks.N.mlp.*`, no prefix). Dense blocks have fused `attn.qkv_proj.weight` [21504, 5376], `attn.out_proj.weight`, `mlp.fc1.weight` [28672, 5376], `mlp.fc2.weight` (Q4_K or Q6_K).
- **Removed blocks are compacted and renumbered.** fl2va has 47 blocks `blocks.0`–`blocks.46` (in the order excluding 6, 21, 22 from the config), ref2va has 49 blocks `blocks.0`–`blocks.48`. The missing numbers are only at the end (47–49 / 49), with no gaps.
- **Low-rank layers**: `blocks.N.attn.{q,k,v}_proj.{down,up}.weight`, `attn.out_proj.{down,up}.weight`, `mlp.fc{1,2}.{down,up}.weight`. `down` is [rank, in], `up` is [out, rank], no bias, `y = up(down(x))`. **Ranks are padded to a multiple of 256 and all are quantized as Q4_K/Q6_K** (matching the 256-element block of K quantization). Q, K, and V are separate, and their ranks are also separate (e.g., fl2va block 1 has q 768 / k 768 / v 1024 / out 1792 / fc1 1792 / fc2 2560, minimum 256, maximum 3328).
  - fl2va's low-rank blocks (GGUF numbering): 1, 2 (fc2 is dense), 4, 6–17, 19, 20, and only fc2 of 46. The remaining 29 blocks are dense.
  - ref2va: around 1, 4–8, 10–18, 20–23 are low-rank (the range that could be confirmed in the first 32 MB of the header. All of them will be enumerated during implementation).
- **Time conditioning**: `time_embedder.proj_in` [5376, 256] + bias, `proj_out` [**16**, 5376] + bias, `endpoint_time_embedder.*` has the same shape, all F32. `blocks.N.adaln_proj.linear.weight` is **[96768, 16]** BF16 + bias [96768], `final_layer.adaln_proj.linear.weight` is [10752, 16]. There is no curve table `adaln_t_table`. `hyperflow_gate` F32[1] = **0.25**.
- `hyperflow_sigmas` F32[7] = 1, 0.982655942, 0.914642572, 0.674755692, 0.385223746, 0.159055322, 0 (6 steps, video side, after applying shift 12).
- The rest is the same as the original H3: `video_patch_proj`, `audio_patch_proj`, `condition_proj`, `token_refiner.blocks.{0,1}` (fused QKV, Q4_K/Q6_K), `final_layer.{video_out,audio_out,norm}`, `rope.inv_freq`.

### 2.2 HyperFlow's algorithm (reading the public code transformer.py / schedule.py / sd.cpp patch / ComfyUI node)

- Two-time conditioning: each token has (t, r). `temb = E_t(t) + gate × (E_r(r) − E_t(t))` (gate 0.25). t = 1 − σ_i, r = 1 − σ_{i+1} (the arrival time of that step). The final step has r = 1. Conditioning tokens (keyframes, reference image/video/audio) have r = t. Text rows use the video's (t, r).
- Video and audio use different shifts on the same base grid (video 12, audio 3): `σ' = shift·s / (1 + (shift−1)·s)`. The base grids are 4: (1, .681872, .205019, .036496, 0), 6: (1, .825217, .471725, .147401, .049626, .015517, 0), 8: (1, .931506, .839236, .703462, .5, .296538, .160764, .068494, 0). Other step counts are rejected. CFG = 1, Euler. In the first step both video and audio have t = 0 but different r.
- Whether SiLU is applied immediately before the AdaLN projection cannot be determined from the public code (it calls the base model's `adaln_proj` as is). **It will be determined by the phase 0 reference dump.**
- The INT8 convrot version (safetensors, W8A8 with Hadamard rotation) is not included in the GGUF. Out of scope.

### 2.3 The H3MacPi side (main ba59ec7)

- Sampler: no CFG, Euler (`h3_host.c:706`, GPU `h3_euler_bf16`), video and audio have different Δσ in the same step. This is the same as HyperFlow's update rule, so **the sampler itself needs no change**.
- Schedule: `h3_serving_schedule_build_shifted(evaluations, audio_shift)` (`h3_host.c:184`) applies shift 12/3 to the evenly spaced base grid. `params->video_sigmas` overrides only the video (`h3.c:2967`).
- AdaLN: `prepare_rows` (`h3_dit_schedule.c:81`) assigns rows by t alone and shares one row when the video and audio t are equal. `time_embeddings` (`:173`) is proj_in → SiLU → proj_out → SiLU, and the output width is fixed at `H3_DIT_TIME_DIM` 2688. The curve-form `curve_projection` (`:397`) computes arbitrary coefficients [rows, rank] × [out, rank]ᵀ + b in F32. **It can be used as is for HyperFlow's rank-16 projection.**
- Blocks: `h3_dit_block` (`h3_dit.c:38`) has fused QKV [INNER×3, HIDDEN] ([q;k;v] per head), out, fc1, fc2, and an int8 version. `run_block` (`:3090`). The int8 QKV path writes query/key/value into separate buffers. The token refiner `run_refiner_block` (`:1301`) is a non-fused, straightforward sequence and serves as a template for the low-rank version.
- Loading: resident `load_block` (`:673`), SSD streaming `prepare_stream_layer` (`:829`, fixed 4 matrices, 2 slot pairs, staging sized to the first block), attention cache (fixed 50 records). `h3_gpu_tensor_read_file_mode` (`h3_gpu.m:870`) requires an exact match of the element count. The weight store's `qkv_split` decision (`h3_weights.c:140`) is triggered by "the GGUF has `video_patch_proj.weight`", so HyperFlow's fused QKV gets the same treatment.
- Block skipping: `block_active[50]`, `configure_active_blocks` (`:1719`), `configure_gate_ranked_blocks` (`:1743`, targets 2–48, returns early if a scheduled block is missing). The schedule, attention cache, and LoRA table all assume 50 blocks.
- Matrix multiplication: `h3_gpu_linear_bf16` uses MPSGraph (rows≥32, in≥256, out≥256), a 16×16 scalar kernel (arbitrary shapes), and the M5 tensor-op kernel (in%32, out%64. By default only qkv/attn shapes, generic via `h3_gpu_set_nax_linear_generic`). int8 linear requires in/out to be multiples of 128. **Since ranks are multiples of 256, the conditions of every path are satisfied.**
- LoRA adds a delta to dense weights (`h3_lora.c:811`). It cannot be applied to low-rank layers. Turbo/DMAD/user LoRAs cannot be used with HyperFlow.
- App: the model is a folder (`FL2VA/transformer/model.gguf`, optionally `Ref2VA/`). `h3_gguf_inspect` (`h3_gguf.c:438`) decides DiT by `video_patch_proj.weight`, and `dense_adaln` by shape[1]==2688 of `blocks.0.adaln_proj.linear.weight`. Ref2VA is decided by `ref2v` in the filename. `h3_params` has no model identity or CFG fields. `SpeedMode {quality, fast, fastest}`, `ComputeMode {attentionCache, resident, ssdStreaming}`. The record `ProjectDraft` has no model identity. The resident memory estimate is a constant (`h3.c:2061`).
- Reference environment: the CUDA machine (RTX PRO 4000, used for LTX evaluation) is not reachable over SSH; the user brings the script, runs it, and returns the results via NAS.

## 3. Design

### 3.1 Policy
- **Treat HyperFlow as a "property of the model", not as a speed preset.** Set `hyperflow` on weight-store detection, and only then enable (a) two-time AdaLN, (b) fixed-grid schedule, (c) low-rank support and the 47/49-block loader, (d) rejection of unsupported features. The normal H3 path remains bit-identical (locked down by existing tests).
- Use existing parts: the sampler, `curve_projection`, `block_active`, the non-fused sequence in the style of `run_refiner_block`, `h3_gpu_linear_bf16`, `h3_gguf_inspect`, and the provenance-display type of `LoRAProvenance`.
- Order is **resident (M5) → SSD streaming (M1–M4)**. Attention cache, LoRA, renoise, denoise/core reuse, token reduction, and layer reduction are disabled for HyperFlow (errors with reasons).

### 3.2 Detection and parameters (h3_weights.c / h3_gguf.c / h3.c / h3.h / h3_dit.c)
- `h3_hyperflow_info` (new): `two_time` (`endpoint_time_embedder.proj_in.weight` present), `gate` (`hyperflow_gate`), `time_dim` (shape[0] of `time_embedder.proj_out.weight`), `block_count` (the number of consecutively present `blocks.N.norm1.weight`: 47 / 49), dense/low-rank per block and each rank (shape[0] of `down`), `model_sigmas`. Also add `hyperflow`, `time_dim`, `block_count` to `h3_gguf_inspect` for the app's import decision.
- Reject with explicit errors any mixed form (e.g., only q is low-rank), a form with both fused `qkv_proj` and separate `q_proj`, or ranks that are not multiples of 256 (none exist in the real files).
- Do not add new fields to `h3_params`. For HyperFlow, validation rejects `steps ∉ {4, 6, 8}`, `loras`, `sampler=RENOISE`, `denoise_reuse>1`, `core_reuse>1`, `token_reduction`, changes to `dit_layers`, and `video_sigmas`, and `h3_model_info` reports the model kind (`hyperflow`, `hyperflow_steps`). Allow `forced_audio_clean` (lip sync, continuation generation); audio rows are t = r = 1.
- Include `hyperflow` in `h3_dit_prep` and the prepared-DiT key.

### 3.3 Schedule (h3_host.c / h3.c)
- `h3_hyperflow_schedule(steps, h3_sigma_schedule *out)` (new): video shift 12 and audio shift 3 on the constant base-grid table. Use it at `h3.c:2961` when HyperFlow. Compare the GGUF's `hyperflow_sigmas` at 6 steps and warn if it deviates by 1e-5 or more.
- Test: compare the shifted values of the 3 grids against the official README's `--sigmas` values at 1e-6 (6: 1, .982655942, .914642572, .674755692, .385223746, .159055322, 0. Confirmed to match the real `hyperflow_sigmas`).

### 3.4 Two-time AdaLN (h3_dit_schedule.c/.h)
- `h3_dit_schedule_precompute_two_time(weights, gpu, sigmas, visual_condition, audio_condition, gate, block_count, …)` (new).
  - Make row identity **(t, r)**. Video i: (1−σv_i, 1−σv_{i+1}), audio i: (1−σa_i, 1−σa_{i+1}), visual conditioning row (0.999, 0.999), audio conditioning row (1, 1). Generalize `prepare_rows` to (t, r) and keep the normal path (r = t) assigning the same rows as now (`test_real_dit_schedule`'s 40-row layout). Alias conditioning rows only when (t, r) match.
  - Generalize `time_embeddings` to take the prefix and output width as arguments, compute E_t(t) and E_r(r) in F32 → mix → (SiLU: determined in phase 0) → multiply by [96768, 16] and the bias via `curve_projection` (F32 computation, BF16 storage). Same for the final layer.
  - The block count is `block_count`. `h3_dit_schedule_gate_score`, `configure_gate_ranked_blocks`, and `h3_dit_schedule_prune` cap at `block_count`.
- The row map, final-layer map, and consumer (`run_block`) are unchanged.

### 3.5 Block loader and execution (h3_dit.c / h3_gpu.m / h3_shaders.metal)
- Add optional low-rank fields to `h3_dit_block`: `qkv_down` (q/k/v `down` stacked vertically as [rq+rk+rv, HIDDEN]), `q_up/k_up/v_up` [INNER, r], `out_down/out_up`, `fc1_down/fc1_up`, `fc2_down/fc2_up`, and each rank. NULL means dense (the current path).
- Block count 47/49: reflect `block_count` before `configure_active_blocks`, and cap all subsequent paths (loading, streaming, prefetch, ranking) at `block_count`. `H3_DIT_BLOCKS` 50 remains the array limit.
- Low-rank branch of `run_block` (modeled on the sequence in `run_refiner_block`):
  1. `linear_bf16(lr_tmp, mod_attention, qkv_down, rows, HIDDEN, rq+rk+rv)`
  2. `linear_bf16(query, q part of lr_tmp, q_up)`, likewise k and v (rather than taking column ranges, it is simpler to split `down` into 3 calls writing `lr_tmp_q/k/v`)
  3. **New kernel** `h3_gpu_qk_norm_rope_split_bf16(query, key, q_norm, k_norm, rope_cos, rope_sin, rows, HEADS, HEAD_DIM, ROPE_HALF)` (applies the same formula as the existing `grouped_qkv_rope` to separate buffers and passes them to SDPA in the same form as the int8 path)
  4. Existing SDPA (query/key/value version) → out: `linear_bf16(lr_tmp, attention, out_down)` → `linear_bf16(attention_output, lr_tmp, out_up)`
  5. gate/norm2/AdaLN as before → fc1: down → up into the `fc1` buffer [seq, FFN×2] → `swiglu_bf16` → fc2: down → up. For HyperFlow, always allocate the `fc1` buffer for the non-fused MLP.
  - Work buffer `lr_tmp`: seq × maximum rank (BF16).
  - Matrix multiplication uses `h3_gpu_linear_bf16` (rank ≥ 256, so MPSGraph or better). After the phase 2 measurements, decide whether to enable the generic tensor-op path restricted to low-rank shapes.
- Dense blocks are as before (int8 quantization and fused MLP on M5, BF16 when streaming).
- Do not create or use the attention cache for HyperFlow. Reject LoRA.

### 3.6 SSD streaming (h3_dit.c, phase 3)
- Make `h3_dit_stream_layer`'s sources variable-length (up to 12), and give each source a field kind and rank.
- In addition to the 4 dense slots, slots hold down/up tensors **allocated at the model-wide maximum rank** for low rank. Relax loading from element-count "exact match" to "first n elements" (add a length argument to `h3_gpu_tensor_stream_file_*`. The dense path still requires an exact match). Allocate staging at the model-wide maximum byte size of each field (since Q4_K/Q6_K are mixed, sizing by the first block is not enough).
- `expand_streamed` uses the existing `h3_gpu_dequantize`. Prefetch and slot alternation follow the existing flow.

### 3.7 App (Swift, phase 4)
- Import: add `VideoRebirthAI/hyperflow-h3-flash` (`fl2va_gguf/`, `ref2va_gguf/`) to `HFRepoProbe`'s known repositories. Decide by `hyperflow` from `h3_gguf_inspect`, and record `family: "hyperflow"`, `steps: [4, 6, 8]`, `defaultSteps: 6` in `ModelImportManifest`. The current `ref2v` naming rule is enough for Ref2VA detection. Copying tokenizer/VAE/config from the base model (`ImportBase`) is as before.
- Generation UI: when the model is HyperFlow, steps are a 3-way choice of 4/6/8 (default 6), and speed presets, LoRA, renoise, denoise reuse, and layer count are disabled with the reason shown. The API is just `steps`.
- Records: add `modelFamily` ("hyperflow") as an optional field to `ProjectDraft`/`ResolvedResult`/XMP. Unspecified behaves as before. Include it in the progress calibration key too.
- Display: show "HyperFlow H3 Flash (13.7B, 4/6/8 steps)" and the source/license in Model Manager details. One line in `ModelLicenseNotice`.
- Memory estimate: compute `dit_resident_bytes` from the block composition (dense/low-rank, ranks) (set coefficients from the phase 2 measurements).
- API: family and allowed steps in `GET /api/models/detail`, and reflect family in `POST /api/generate`'s `steps` validation.
- Docs: GGUF.ja/.md (new section "HyperFlow H3 Flash"), README, TECHNICAL, API, THIRD_PARTY_NOTICES (model provenance), site gguf.html/guide.html (Japanese/English, same anchors).

## 4. Phases and completion criteria (one branch at a time from main, ff-merge, delete)

| # | Branch | Work | Completion criteria |
|---|---|---|---|
| 0 | (investigation only) | Secure disk space (move unnecessary files to Google Drive etc. Moving/deleting after the user's choice). Obtain the GGUF (fl2va, and ref2va if needed). Create a **reference dump kit**: a script and README that run ComfyUI + ComfyUI-GGUF + the HyperFlow node "as a tool" on the CUDA machine with the same GGUF and the same inputs, and save, in F32, the per-block outputs at step 0 and the final velocity for a small configuration (256×256 class, 5 frames, 6 steps), the latents of all steps, and temb (before/after SiLU). The user runs it on the CUDA machine and returns the results via NAS. Manifest (commit, GGUF SHA-256, inputs, tolerances) | Presence/absence of SiLU determined and fixtures ready |
| 1 | `hyperflow-schedule` | 3.2 detection, 3.3 grid, 3.4 two-time AdaLN, parameter validation, `h3_gguf_inspect` extension. `tests/test_hyperflow.c` (weightless: grid, (t, r) row assignment and deduplication, mixing formula, unchanged row layout on the normal path). If fixtures exist, compare temb and AdaLN rows | `make test` passes, `test_real_dit_schedule` row layout unchanged, fixture temb/AdaLN rows match within BF16 rounding |
| 2 | `hyperflow-blocks` | 3.5 loader and low-rank execution, new kernel, 47/49 blocks, generation with `h3_generate_cli`. Comparison of block outputs and final velocity against fixtures (from the existing MLX consistency threshold rel 2.5%). On M5, time and peak memory (int8 resident) at 512×512・3 s and 672×384・5 s | Fixtures match, normal H3 generation output bit-identical before/after, HyperFlow 6-step generation completes on M5 |
| 3 | `hyperflow-streaming` | 3.6. Measure M1–M4-equivalent behavior and memory on M5 with non-TensorOps forced (the 2026-11-02 method) | Streaming output equals resident (bit-identical or within BF16 rounding), per-step read about half |
| 4 | `hyperflow-app` | 3.7 (import, UI, records, API, docs, Japanese/English). `check_localizations.sh` | Import the fl2va GGUF from the wizard, generate at 6 steps, family remains in the record. Same flow for ref2va |
| 5 | (measurement only) | With the same prompt and seed, HyperFlow 4/6/8 versus Turbo 4, DMAD, standard 20: time, peak memory, quality (existing eval kit). Both M5 and non-TensorOps forced | If at least one configuration matches or beats Turbo in quality, adopt as "experimental"; otherwise keep the results in the appendix and stop |

## 5. Verification
- `make test` (including the new tests). When weights and fixtures are available, `H3_HYPERFLOW_STRICT=1` turns skips into failures.
- Regression: normal H3 generation (672×384・3 s・fixed seed) and `test_real_dit_schedule` are bit-identical before and after.
- Real machine: keep the measurement tables (time, peak footprint, quality) for phases 2, 3, and 5 in the appendix. Exclude lid-closed time with pmset.
- App: import → generate → reload the record → API `steps` rejection.

## 6. Risks and unconfirmed items
- ~~Presence/absence of SiLU before the AdaLN projection~~ → determined by the 2026-11-09 reference dump (appendix A.2).
- Speed on M5 is expected to be equal to or lower than Turbo. The advantages are on streaming machines and in quality; do not promise until measured.
- Free disk is about 9 GiB. The GGUF and the import copy require about 18 GB.
- The reference dump uses the GPL ComfyUI node, but the code is not read or copied; only the output is used.
- Whether a 16 GB Mac can run it depends on the active peak during streaming (measured in phase 3).

## 7. Out of scope
INT8 convrot (safetensors) version, 7B, applying LoRA to low-rank layers, attention cache for HyperFlow, changing the default model, reusing code from the ComfyUI node.

## Appendix A. Progress

### A.1 2026-11-08 The parts of phase 1 and phase 2 that could be written without weights (branch hyperflow-schedule)

The GGUF itself (9.05 GB) will not be obtained until disk space is freed up. In the meantime, I implemented the parts that can be verified with the actual header and small tensors only.

What was implemented:
- `h3_hyperflow.c/.h`: detection (`h3_hyperflow_inspect`). Reads the two-time embedding, `hyperflow_gate`, `hyperflow_sigmas`, the compacted block count, and per-block dense/factorized and ranks from the tensor header. Rejects inconsistent shapes (only part of Q/K/V factorized, both dense and factorized present, gaps in numbering).
- `h3_host.c`: `h3_hyperflow_schedule_build` (4/6/8 base grids with video shift 12 and audio shift 3).
- `h3_dit_schedule.c`: `h3_dit_schedule_precompute_two_time` and `h3_dit_two_time_rows`. Rows are deduplicated by (t, r) pairs. Compute E_t and E_r in F32, mix → SiLU → [96768, 16] projection (sharing the same F32 projection function as the curve form). Build for the block count and leave the rest NULL. Write-out and read-back (AdaLN cache) allow NULL blocks.
- `h3_dit.c`: resident loading (`load_hyperflow_block`) and execution of factorized blocks. Q/K/V each down → up, Q and K get RMS norm + RoPE with the new kernel, V goes directly to value. Output projection and MLP also down → up. FC1's up is held split into the SwiGLU gate/up halves, avoiding a [seq, 2·FFN] buffer. Dense parts are int8-quantized as before. When the next block has factorized QKV, the previous block's int8 quantization is not fused. 47/49 blocks are represented by `block_active`, and gate-ranked layer reduction is not done. Attention cache is ignored (warning); layer reduction, core reuse, token reduction, and LoRA are rejected; SSD streaming of factorized blocks is rejected as "not implemented".
- `h3.c`: detect a GGUF Transformer, and reject steps other than 4/6/8, LoRA, renoise, various reuses, layer count changes, custom σ, and audio shift changes with reasons. Use the HyperFlow grid.
- `h3_gguf.c`: add `hyperflow`, `dit_blocks`, `factored_blocks` to `h3_gguf_info` (for the import screen).
- `h3_shaders.metal` / `h3_gpu.m`: `h3_qk_rope_split_bf16_coop` (mechanically derived from the existing cooperative kernel by splitting only the inputs) and `h3_swiglu_split_bf16`.

What was confirmed:
- `tests/test_hyperflow.c` (added to `make test`): the grid matches the official README's `--sigmas` at 1e-6. (t, r) row layout (14 rows at 6 steps with conditioning, 7 rows with audio fixed). The two new kernels are bit-identical to the existing fused kernels. down → up at ranks 768/256 matches the CPU reference.
- With a "sparse copy" of the actual GGUF (the entire header plus only the 173 MB of time embedding, AdaLN, gate, and sigmas fetched by byte ranges, with holes elsewhere), for both FL2VA and Ref2VA: detection (47/49 blocks, 18/19 factorized blocks, max rank 3328, gate 0.25, 16 dimensions), `hyperflow_sigmas` matching the own 6-step grid at 1e-6, two-time AdaLN matching the double-precision CPU reference with rel-L2 1.65e-3 (within BF16 rounding), and AdaLN cache write/read-back. Run with `H3_HYPERFLOW_DIR`.
- No impact on normal H3: with an imported GGUF (curve-form AdaLN), 256×256・25 frames・4 steps compared with main, all three paths (attention cache, SSD streaming, resident int8) produced bit-identical output frames.

What has not been confirmed yet:
- **The DiT forward pass including factorized blocks has not been run with the actual weights.** The parts (kernels, matrix multiplication, shape checks on loading) have been verified, but correctness of the wiring needs the GGUF itself and the reference dump (phase 0).
- The assumption that SiLU is applied before the AdaLN projection (same as the original H3) remains an estimate. It will be determined by the reference dump.
- Memory when resident (about 15 GiB expected for int8 of the dense 30 blocks and BF16 of the factorized parts) is unmeasured.

### A.2 2026-11-09 Results of the reference dump (phase 0)

Records taken with ComfyUI on an RTX PRO 4000 Blackwell (24 GB).
- Environment: ComfyUI v0.43.0-18-gb5a43215, ComfyUI-GGUF 6ea2651, ComfyUI-HyperFlow-Flash 20a22ab, torch 2.15.0+cu132.
- GGUF: FL2VA Q4_K_M. SHA-256 matches the published value `ee251661…`.
- Records: t2v twice, i2v once, 4-step t2v once. All 256×256・39 frames・seed 42.
- Location: NAS `work/h3c-dump` (about 11 GB).
- Tools: a self-made recording kit `h3c/hyperflow-ref-kit`. The HyperFlow node's code was not read.

What was determined:
- **The input to the AdaLN projection is SiLU(mix).** The mix is E_t + 0.25·(E_r − E_t).
  - The recorded `time_embedder` output is the already-mixed value, and it matched the mix built from the recorded E_t and E_r with rel 4.6e-7.
  - The input to the AdaLN projection matched that SiLU with rel 1.6e-3 (BF16 rounding).
  - Values computed in double precision from the sparse GGUF weights also matched the records: time embedding rel ≤ 5.9e-5, block 0 AdaLN output rel ≤ 1.5e-3, final layer AdaLN output rel ≤ 1.3e-3 (t2v・i2v, steps 0/3/5).
  - The phase 1 formula (sine order cos→sin, angle t × frequency, first frequency term 1) is correct as is.
- **(t, r) assignment is as implemented.**
  - Generated video rows are (1−σv_i, 1−σv_{i+1}), audio rows have the same form with shift 3.
  - The i2v first frame (conditioning row) is t = r = 0.999.
  - Text rows are the same as the video rows.
  - The same form held at 4 steps (step 0's r is 0.037424 for video and 0.134586 for audio).
  - ComfyUI sets the audio t at step 0 to 1.0e-6 (error from converting video σ to audio σ in float32). Our implementation uses 0. The effect is negligible.
- **The sampler is equivalent to separate Eulers.** ComfyUI has only one σ, the video's.
  - The audio latent is kept in the space X = (σv/σa)·y (data side scaled by 4, `audio_scale` 4.0).
  - The output is converted inside the model to −3y − (1+3σa)·f and returned (f is the final-layer audio output).
  - In this form it matched the outputs of all 6 steps with rel ≤ 6.8e-3.
  - Converted back to y, every step matched "an Euler advanced separately with audio σ (shift 3)" with rel ≤ 3.4e-3.
  - Therefore, an Euler using our own video Δσ and audio Δσ separately is correct.
  - The video velocity is the sign-flipped final-layer output, and the Euler sign is +1.
  - Time is passed to the model as σ×1000.
- **Block composition.**
  - There are no gaps in the 47 block numbers. 18 blocks are factorized (1, 2, 4, 6–17, 19, 20, 46). Ranks match the GGUF header values (e.g., block 1: q 768 / k 768 / v 1024 / out 1792 / fc1 1792 / fc2 2560).
  - Dense blocks' QKV is the already-fused `qkv_proj` ([21504, 5376]) in the GGUF.
- **Sequence layout and size (t2v).**
  - 768 video rows (24×12×16×16 with 2×2 patches), 130 audio rows ([32, 2, 65]), 24 text rows, 922 rows total.
  - i2v adds 64 conditioning-frame rows (which go through `video_patch_proj`) and 96 text rows, for 1058 rows total.
  - Text is already 5376-dimensional (refined) when it enters the blocks. Refinement happens outside the forward pass, so it is not in the records.
- **Reproducibility.** Two runs with the same settings matched exactly on all tensors (rel 0). The output mp4 was also byte-identical. The comparison tolerance need not consider GPU nondeterminism.
- The output videos of all 3 were fine (kite, hill, grass).

Materials to use in phase 2:
- All block outputs at step 0, and the internals of blocks 0 and 1 (norm, qkv/q,k,v, attention output, each MLP stage).
- Model inputs/outputs for all steps (latents, time) and the final-layer video/audio outputs.
- Feed this from the input of `blocks.0` through our block and compare. Text refinement is verified separately (Qwen's hidden states are not in the records).

### A.3 2026-11-09 Phase 2: forward pass with real weights (branch hyperflow-blocks)

- **Fixtures.** Extracted 114 MiB from the t2v records with `make_fixture.py` of the reference kit (outside the repository `h3c/hyperflow-fixtures/t2v_fixture.safetensors`). Contents: model inputs for steps 0 and 1, refined text, patch projection inputs, outputs of blocks 0–5, 18, 23, 46, and final-layer video/audio outputs.
- **Test.** `tests/test_hyperflow_real.c` (added to `make test`; skipped without `H3_HYPERFLOW_DIR` and `H3_HYPERFLOW_FIXTURE`).
  - Text refinement happens outside the records in ComfyUI, so the recorded refined text is injected with `h3_dit_debug_set_refined_text`. Verification of the refiner itself remains.
  - Block outputs are written with `H3_DUMP_BLOCK_HIDDEN` (step 0, resident only) and compared.
- **Results (int8 resident, M5).** BF16 resident is about 27 GB and does not fit on a 24 GB machine, so it was compared with the same int8 path as production.
  - The patch layout (video/audio) matched the reference projection input exactly. The video σ grid difference is 1.5e-8.
  - Block output rel-L2: block 0 0.98%, 1–5 0.58–0.67%, 18 0.85%, 23 1.9%, 46 8.9% (cos 0.996). The error magnitude is the same for factorized blocks (1, 2, 4) and dense blocks (0, 3, 5). The growth in later stages is attributed to accumulated int8 error (not confirmed on the BF16 path).
  - Final-layer output: step 0 video 4.7%・audio 3.4%, step 1 video 4.0%・audio 7.9% (cos ≥ 0.997).
  - The engine's velocity is the final-layer output itself. Flipping the sign and changing the scale is on the ComfyUI wrapper side (A.2).
- **Generation (`h3_generate_cli`, 6 steps, seed 42, kite prompt).** All 3 were fine. Audio averaged −41 dB, comparable to the CUDA output's −47 dB.

| Size | Model | 1st step | 2nd step onward | Total | Peak footprint |
|---|---|---|---|---|---|
| 512×512・73 frames | HyperFlow (MPSGraph linear) | 50.6 s | 14.4 s | 178.6 s | 16.0 GiB |
| 512×512・73 frames | HyperFlow (TensorOps linear) | 14.5 s | 14.5 s | 140.4 s | 17.2 GiB |
| 672×384・121 frames | HyperFlow (TensorOps linear) | 28.1 s | 28.0 s | 244.7 s | 17.0 GiB |
| 672×384・121 frames | Normal H3 GGUF (attention cache, 6-step Euler) | 32.9 s | 43.7 s | 326.9 s | 15.7 GiB |

- **Slowness of the first step.** Factorized linears have about 200 different shapes depending on the rank combination. MPSGraph builds a graph on first use for each shape, so the first step took 36 s extra. On M5, factorized linears are now sent to the TensorOps kernel (ranks are multiples of 256 so the conditions are met. `H3_HYPERFLOW_MPSGRAPH=1` restores the old behavior). Initially all DiT linears were routed there, but in phase 3 it was narrowed to factorized ones only (A.4. Speed is the same).
- **M5 speed.** 64% per step compared with normal H3's default (attention cache). Faster than the plan's estimate (80–90%). However, the comparison target was the attention-cache path, not int8-resident normal H3.
- **Regression.** Normal H3 GGUF generation (384×384・25 frames・4 steps・seed 7) produced completely identical video/audio decode results to main (the mp4 differs only in 21 bytes of time information). `make test` all passes.
- **Carried over to phase 4.**
  - The pre-generation estimate still uses the normal H3 constant and reports 23.1–23.9 GiB with a "risk of swap" warning. Measured is 16–17 GiB. Change it to compute from the block composition.
  - `h3_load_dir` requires `FL2VA/transformer/config.json`. HyperFlow's GGUF does not include it, so write it at import time (the contents are not read. This time the normal H3 one was placed).
  - If there are two `.gguf` files in the same folder, the weight store tries to read both. The import destination should be a single `model.gguf`.

### A.4 2026-11-09 Phase 3: SSD streaming (branch hyperflow-streaming)

- **Construction.**
  - Made one block's load sources variable-length (up to 13: q/k/v, out, FC1, FC2 factors, or the dense FC1's SwiGLU halves). The FC1 half is read as a row range of the same tensor in the checkpoint (rows align to quantization block boundaries).
  - The two slots are now "one BF16 region + one region loaded still quantized". The size is one largest block. Each block's matrices are aliases into it from page boundaries (`h3_gpu_tensor_alias_*`, `newBufferWithBytesNoCopy`). Having separate buffers per kind held both dense and factorized at once and used 1.2 GiB more.
  - Blocks with the same matrix composition share aliases. Creating a separate alias per block made normal H3 streaming 6% slower (buffer count 8 → 376). Sharing restored the original speed.
  - Added a function that allows "first n elements" instead of an exact element-count match (`h3_gpu_tensor_stream_file_prefix_*`).
- **Verification.** Added `H3_HYPERFLOW_SSD=1` to the fixture test. Streaming computes with BF16 matrices, so this is the only form in which the BF16 path can be compared with the reference on a 24 GB machine.
  - Blocks 0–5 are 0.38–0.56%, 23 is 1.0%, 46 is 5.2% (cos 0.9986).
  - Final-layer output: step 0 video 2.3%・audio 1.9%, step 1 video 3.9%・audio 5.4%.
  - Closer to the reference than int8 resident (8.9% at block 46). Even the BF16 path grows to a few percent in later stages, so most of the growth is accumulated BF16 rounding. Tolerances were set to 8% for BF16 and 15% for int8 (the public H3's consistency tests use 25%).
- **Regression.** Normal H3 GGUF streaming (384×384・25 frames・4 steps) produced completely identical video/audio decode results to main. Denoising 36.44 s vs 36.45 s, peak 7.82 GB, the same.

| 672×384・121 frames・6 steps | Read per step | 2nd step onward | Total | Peak footprint |
|---|---|---|---|---|
| HyperFlow, streaming (M5) | 7.8 GiB | 39.0 s | 303 s | 8.5 GiB |
| HyperFlow, streaming (M1–M4-equivalent emulation) | 7.8 GiB | 36.1 s | 415 s | 10.9 GiB |
| Normal H3 GGUF, streaming (M5) | 10.1 GiB | 51.9 s | 378 s | 8.9 GiB |
| HyperFlow, int8 resident (M5) | — | 30.3 s | 256 s | 16.5 GiB |

- The read amount is 77% of normal H3 GGUF (Q4_K_M, 11.4 GB). The plan's "about half" was an estimate assuming a 17 GB-class H3.
- The M1–M4-equivalent emulation uses the same method as 2026-11-02 (in a working copy, disable TensorOps, limit the GPU family to 8, build shaders with MSL 3.2). The times are for the M5's GPU, not real M1–M4 times. The total is long because VAE decoding is slow without TensorOps. The 10.9 GiB peak is also at VAE decode time. The video is almost the same as M5's output and fine.
- **Measurement noise.** Because an rsync to the NAS was reading the SSD in the background, one-off measurements varied by about ±2 s/step. Measuring 512×512・4 steps twice each, alternating "TensorOps for factorized only", "all TensorOps", and "emulation", streaming was 19.0–20.8 s and resident 13.7–14.0 s, a difference within the noise (one resident run was an outlier at 20.3 s). Read the table's times with a similar margin.
- **Remaining.** Whether streaming fits on a 16 GB machine looks likely from the peaks (8.5 GiB on M5, 10.9 GiB at VAE decode in emulation). Not confirmed on a real machine.

### A.5 2026-11-09 Phase 4: app (branch hyperflow-app)

- **Engine.** The pre-generation estimate now counts HyperFlow's resident memory from the block composition (int8 dense and BF16 low-rank). 672×384・5 s goes from 23.9 → 19.6 GiB (measured 16.5 GiB), and the swap warning no longer appears. The attention cache is not assumed.
- **Detection.** `H3ModelFamily.detect` reads `hyperflow` from the FL2VA DiT's GGUF header (`hyperflow`, `ditBlocks`, `factoredBlocks` added to `H3GGUFInfo`).
- **Generation screen.** For HyperFlow:
  - Steps are 4/6/8 (default 6). Switching back to a normal model restores the original step count.
  - Hide speed, reuse, layer count, and LoRA fields and show the reason.
  - Compute mode "int8 cache" runs resident (int8) on M5 with 24 GB or more, and as SSD streaming otherwise.
  - The AdaLN curve and Open-H3 regeneration are not used.
  - The values sent are replaced with `effective*` for HyperFlow. The form values are kept for normal models. Project drafts, presets, and result loading also do not bring in 20 steps or LoRA.
- **API.** `POST /api/generate` returns a 400 with reasons for steps other than 4/6/8, LoRA, speed presets, reuse, layer count, renoise, and audio shift other than 3. The default is 6 steps and reuse 1. `GET /api/models/detail` returns `family` and `steps`.
- **Records.**
  - `ProjectDraft.modelFamily`, and the result summary ("Model: HyperFlow H3 Flash". Layer count, speed, and reuse rows are not shown).
  - XMP `AISystemUsed`, progress calibration key `.hyperflow` (initial values from M5 measurements).
- **Import.**
  - Show the kind in the wizard and Hugging Face preview. Stop mixing FL2VA and Ref2VA kinds.
  - Keep `family` in `h3c-import.json`.
  - Added VideoRebirthAI/hyperflow-h3-flash to the known distribution sources and marked FL2VA Q4_K_M as verified. Added one license line.
  - `transformer/config.json` is copied from the base model as usual (contents are not read).
- **Verification (via API, M5).** Checked in the following order.
  1. Import dry run and actual import (`family` in the manifest).
  2. Detail display.
  3. Five kinds of rejection.
  4. Generation with the default settings at 672×384・5 s: 6 steps, resident, 309 s. Video fine, audio −41 dB, records and XMP correct.
  5. Switching back to a normal model (the step rule also returns to 3–40).
  - The advanced settings screen itself was not checked visually.
- **Docs.** Updated GGUF.ja/.md with a "HyperFlow H3 Flash" section, README, API, and THIRD_PARTY_NOTICES. The site (docs/) will be updated at release.
- **Remaining (phase 5).** Image-quality comparison with Turbo 4, DMAD, and standard 20 steps. HyperFlow Ref2VA (49 blocks) is unconfirmed for both import and generation.

### A.6 2026-11-09 Phase 5: quality and time comparison (measurement only)

- **Method.**
  - Generated 27 clips via the app's API (M5 24GB, 672×384・5 s, project HyperFlow-eval-20261109).
  - Prompts are the same 3 as the DMAD evaluation (cat with yarn, guitar in a plaza, student talking in a hallway).
  - Created all 6 configurations with seed 42. T4, D4, and HF6 were also created with seed 314.
  - 6 configurations:
    - R20: normal H3 GGUF 20 steps (int8 cache).
    - T4: Turbo v1.2 LoRA, 4 steps.
    - D4: DMAD LoRA, 4 steps (per-LoRA automatic sampler: renoise, audio shift 2).
    - HF4, HF6, HF8: HyperFlow FL2VA Q4_K_M, resident int8.
  - Scoring every 8 frames: MUSIQ, MANIQA (pyiqa), CLIPScore (agreement with the prompt), flicker (mean luminance difference between adjacent frames), loudness.
  - Comparison images placed frames 0/40/80/last at full size side by side.
  - Kit: `h3c/hyperflow-eval/` (`run_all.sh`, `score.py`, `scores.md`, `sheet_*.png`).
- **Results (average of 3 prompts at seed 42).**

| Configuration | Generation time | MUSIQ | MANIQA | CLIPScore | Flicker |
|---|---|---|---|---|---|
| R20 | 645 s | 64.6 | 0.382 | 0.914 | 0.82 |
| T4 | 182 s | 68.1 | 0.402 | 0.858 | 1.97 |
| D4 | 182 s | 64.3 | 0.372 | 0.831 | 1.40 |
| HF4 | 170 s | 65.9 | 0.369 | 0.866 | 0.96 |
| HF6 | 216 s | 67.5 | 0.365 | 0.877 | 1.13 |
| HF8 | 264 s | 68.7 | 0.388 | 0.853 | 1.22 |

  - Over the 6 clips with seeds 42 and 314, T4 is MUSIQ 68.7・MANIQA 0.397・CLIP 0.862・flicker 2.18, HF6 is 67.3・0.366・0.890・1.17, D4 is 64.6・0.377・0.852・1.34.
  - Per-clip values are in `scores.md`. Variation between prompts is larger than differences between configurations.
- **Visual comparison (full size).**
  - HyperFlow is fine at all of 4, 6, and 8 steps. As with the normal side (T4, D4, R20), composition, people, instruments, and yarn are preserved.
  - T4 is the sharpest with the strongest contrast. Accordingly, its inter-frame flicker is also the largest.
  - HF4 and HF6 have softer fur on the cat (seed 42) than T4 or HF8, and look slightly blurry. In the last frame, HF6's front paws and yarn blur and mix. HF8's fur stripes look as good as T4's.
  - For the guitar and the talking student, HF is equivalent to T4. D4, with the guitar (seed 314), has the distant face mixing with the microphone and collapsing.
  - I did not listen to the audio. HyperFlow's loudness is close to R20. T4 is 10–15 dB louder for the talking student and guitar.
- **Time (M5, resident).**
  - HF4 is about as fast as T4 (170 vs 182 s. The 15 normal-side clips overlapped with copying to the NAS and may be several seconds slower).
  - HF6 takes about 1.2× T4's time, HF8 about 1.45×.
  - HyperFlow's peak footprint is 17–18 GiB (resident). The normal side mmaps the int8 cache, so its footprint (5–7 GiB) cannot be compared.
  - For non-TensorOps (M1–M4 equivalent) time and memory, use the phase 3 measurements (SSD streaming 36 s per step, peak 10.9 GiB). Image quality uses the same weights and same formulas regardless of compute path, so it was not re-measured.
- **Verdict.** HF6 and HF8 match Turbo (T4) in image quality.
  - The MUSIQ difference is within 1 point, and MANIQA is slightly lower.
  - CLIPScore (agreement with the prompt) is higher, and flicker is about half. Visually equivalent as well.
  - It meets the plan's criterion (at least one configuration that matches or beats Turbo), so **adopt as "experimental"**. Do not change the default model.
  - On M5 there is no speed advantage (HF4 is about the same as T4). The advantages are lower flicker and better prompt agreement, and SSD streaming on M1–M4 (per-step read 7.8 vs 10.1 GiB).
- **Remaining.**
  - Import and generation of HyperFlow Ref2VA (49 blocks). → Confirmed in A.7.
  - "Experimental" display in the app.
  - Site (docs/) update at release.

### A.7 2026-11-10 Import and generation of HyperFlow Ref2VA (49 blocks) (measurement only)

- **Method.**
  - Obtained HyperFlow Ref2VA Q4_K_M (`ref2va_gguf/`, 9,220,352,512 bytes, SHA-256 a6b30182…ec2d) and added it as Ref2VA to the imported model "HyperFlow H3 Flash Q4_K_M" via the app's API (`/api/models/add_ref2va`).
  - Generated 8 clips via the app's API (M5 24GB, 672×384・5 s, seed 42, project HyperFlow-ref2va-20261109).
  - 3 kinds of references, one prompt per kind:
    - Image: one face image. "The woman in the reference image talks to the camera in a university hallway."
    - Video: one video of a talking person. "The woman in the reference video talks while holding coffee at a cafe seat."
    - Image + audio: a face image and 8 seconds of voice. "Speak in the voice of the reference audio."
  - Configurations:
    - R20: normal H3 GGUF Ref2VA, 20 steps (int8 cache). All 3 kinds.
    - HF4, HF6, HF8: HyperFlow Ref2VA, resident int8. All 3 for image, only HF6 for video and image+audio.
  - Scoring same as phase 5 (MUSIQ, MANIQA, CLIPScore per 8 frames, flicker, loudness).
  - Voice: converted to 16 kHz mono, measured the median fundamental frequency (autocorrelation) and the RMS distance of the 32-band long-term spectrum from the reference voice.
  - Comparison images placed frames 0/60/120 at full size. For image+audio, also made a strip every 10 frames.
  - Kit: `h3c/hyperflow-ref2va-eval/` (`run_all.sh`, `score.py`, `audio_stats.py`, `scores.md`, `frames/`).
- **Results.**

| Reference | Configuration | Generation time | Peak | MUSIQ | MANIQA | CLIPScore | Flicker | Loudness (mean / max) |
|---|---|---|---|---|---|---|---|---|
| Image | R20 | 638 s | 4.4 GiB | 74.8 | 0.490 | 0.793 | 1.59 | −22.1 / −1.5 dB |
| Image | HF4 | 184 s | 17.0 GiB | 70.4 | 0.457 | 0.711 | 1.42 | −16.7 / 0.0 dB |
| Image | HF6 | 225 s | 18.0 GiB | 73.4 | 0.451 | 0.703 | 1.30 | −17.2 / 0.0 dB |
| Image | HF8 | 280 s | 18.0 GiB | 75.7 | 0.516 | 0.680 | 1.43 | −17.0 / 0.0 dB |
| Image + audio | R20 | 698 s | 5.8 GiB | 75.1 | 0.486 | 0.715 | 1.05 | −17.6 / −1.8 dB |
| Image + audio | HF6 | 249 s | 17.0 GiB | 75.2 | 0.422 | 0.789 | 1.26 | −13.9 / 0.0 dB |
| Video | R20 | 2,285 s | 8.5 GiB | 71.6 | 0.393 | 0.745 | 1.38 | −30.3 / −14.1 dB |
| Video | HF6 | 1,180 s | 19.0 GiB | 70.4 | 0.382 | 0.818 | 1.60 | −23.1 / −2.5 dB |

  - R20's peak cannot be compared because the int8 cache is mmapped (same as phase 5).
  - Each is 1 clip (1 prompt・1 seed), so value differences are only indicative.
- **Import and behavior.**
  - Ref2VA with 49 blocks (19 of them low-rank factorized) imported without code changes and generated without errors for image, video, and image+audio references.
  - The distributor's README says the GGUF Ref2VA supports only image references (a statement about the distributor's runtime). In this engine, video and audio references also worked through the same path as normal Ref2VA.
- **Visual comparison (full size).**
  - Image reference: HF4, HF6, and HF8 all preserve the reference woman (hair, face, necklace) and follow the hallway prompt. Clothing differs from the reference in all 4 clips including R20. No breakage.
  - Video reference: both R20 and HF6 show the same woman holding a cup at a cafe seat. The user also visually confirmed that HF6 reflects the person from the reference video (2026-11-10).
  - Image + audio: in both R20 and HF6 the mouth moves (frames 0/60/120 happened to have the mouth closed, so this was checked in the 10-frame strip).
  - Person identity was not measured numerically.
- **Voice.**
  - The median fundamental frequency of the reference voice is 172 Hz.
  - The 4 clips without reference audio are 225–239 Hz. With reference audio, R20 is 174 Hz and HF6 is 182 Hz.
  - Spectral distance from the reference voice is 5.3–6.3 without audio, and 2.57 for R20 and 2.65 for HF6 with audio.
  - The reference voice takes effect in both the normal model and HyperFlow.
  - For the video reference, the distance from the reference video's voice is large — R20 9.30, HF6 8.87 — so it cannot be said that the voice carried over in either model.
  - HyperFlow Ref2VA's loudness is about 5 dB higher than R20, and the maximum reaches full scale. Of 331,648 samples, 2–14 are at 0.999 or above (HF4 14, HF6 10, HF8 3, HF6 image+audio 2). R20's image reference peaks at 0.837 and does not reach it.
  - The user listened to HF6's image+audio (20261110-062818_seed42.mp4) (2026-11-10). The voice is slightly distorted but just barely acceptable. Whether the distortion is related to the loudness reaching full scale has not been confirmed yet (hypothesis).
  - The user also listened to the other 7 clips (2026-11-10). The two video-reference clips (R20, HF6) are both fast-talking but fine.
- **Time (M5, resident).**
  - Image reference: HF4 184 s, HF6 225 s, HF8 280 s. 0.29–0.44× R20's 638 s. 9–16 s longer than text-to-video (the A.6 average).
  - The video reference is heavy in both models (R20 2,285 s, HF6 1,180 s). HF6's peak is 19.0 GiB, leaving little margin on a 24GB Mac.
  - Not compared with Turbo LoRA's Ref2VA.
- **Problems during measurement (app side).**
  - The first run stalled for 7 hours. The reference file was placed under `~/Documents` and passed via the API, so macOS's "access to Documents folder" confirmation appeared, and file reading waited until it was answered.
  - Moved the input to `~/models` and ran again. If an old path remains in the project draft, the same confirmation appears on the next launch.
  - Files passed via the API should be placed outside `~/Documents`, the Desktop, and Downloads. A note in the API documentation is not yet added.
- **Verdict.** HyperFlow Ref2VA works with image, video, and audio references. Include Ref2VA in the "experimental" scope. Do not change the default model.
- **Not confirmed.**
  - Other prompts and seeds. Multiple reference images.
  - Ref2VA with SSD streaming. → Confirmed in A.8.
  - Generation from first and last images with HyperFlow.
  - Combining continuation generation (with references) and HyperFlow.
- **Remaining.**
  - "Experimental" display in the app.
  - Site (docs/) publication in the next release.
  - Confirm whether HyperFlow Ref2VA's voice distortion (slight, just barely acceptable) decreases when the loudness is lowered.

### A.8 2026-11-10 Generating HyperFlow Ref2VA with SSD streaming (measurement only)

- **Method.**
  - Recreated A.7's 3 HF6 clips (image, image+audio, video references) via the app's API with the same request plus only `compute_mode: ssdStreaming` (M5 24GB, same project).
  - Confirmed that the record's `computeMode` is `ssdStreaming` and that there was no sleep during generation (pmset).
  - Since this runs on M5, it uses TensorOps. Not measured on real M1–M4 or with non-TensorOps forced.
  - Scoring, voice measurement, and comparison images use the same method as A.7. Comparison images are `frames/sheet-ssd-*.png`.
- **Results (HF6).**

| Reference | Compute mode | Generation time | Peak | MUSIQ | MANIQA | CLIPScore | Flicker | Loudness (mean / max) |
|---|---|---|---|---|---|---|---|---|
| Image | Resident | 225 s | 18.0 GiB | 73.4 | 0.451 | 0.703 | 1.30 | −17.2 / 0.0 dB |
| Image | SSD | 305 s | 6.8 GiB | 71.8 | 0.459 | 0.700 | 1.29 | −17.8 / 0.0 dB |
| Image + audio | Resident | 249 s | 17.0 GiB | 75.2 | 0.422 | 0.789 | 1.26 | −13.9 / 0.0 dB |
| Image + audio | SSD | 324 s | 7.0 GiB | 74.9 | 0.424 | 0.759 | 1.36 | −14.1 / 0.0 dB |
| Video | Resident | 1,180 s | 19.0 GiB | 70.4 | 0.382 | 0.818 | 1.60 | −23.1 / −2.5 dB |
| Video | SSD | 1,426 s | 9.3 GiB | 70.5 | 0.363 | 0.840 | 1.70 | −22.4 / −2.2 dB |

- **Behavior.** All 3 generated without errors. SSD streaming is 1.2–1.35× slower than resident, and the peak footprint is 6.8–9.3 GiB, about 40–50% of resident.
- **Differences from resident.**
  - The output is not identical. Resident computes in int8 and SSD streaming in BF16, so the difference grows over the steps. Per-frame PSNR is 20.5 dB for image, 17.7 dB for image+audio, and 14.8 dB for video (average).
  - At full size, frames 0/60/120 show the same person (face, hair, clothes, necklace), composition, and flow of expressions. The differences are in background details (hallway notices and windows, trees and chairs outside the cafe, presence of an awning). No breakage.
  - Which is closer to the reference cannot be distinguished visually. The scoring difference is about the same as or smaller than differences between A.7's configurations.
- **Voice.**
  - With reference audio, the median fundamental frequency is 181.8 Hz resident and 177.8 Hz SSD (reference 172 Hz). Spectral distance from the reference voice is 2.65 and 2.61. The reference voice also takes effect with SSD streaming.
  - The 2 clips without reference audio have nearly the same values as resident (image: 230 / 235 Hz, video: 200 / 200 Hz).
  - Loudness is also nearly the same as resident, and the maximum reaches full scale. The 3 SSD clips were not listened to.
- **Verdict.** HyperFlow Ref2VA works with image, video, and audio references with SSD streaming as well.
- **Not confirmed.**
  - Ref2VA time and memory on real M1–M4 (or with non-TensorOps forced). → Non-TensorOps forced was measured in A.9.
  - Listening to the 3 SSD clips.
- **Remaining.**
  - "Experimental" display in the app.
  - Site (docs/) publication in the next release.

### A.9 2026-11-10 Generating HyperFlow Ref2VA with M1–M4-equivalent SSD streaming (emulation, measurement only)

- **Method.**
  - The M1–M4-equivalent emulation uses the same method as 2026-11-02/phase 3. In a working copy of main (5ad69ce) (scratchpad's `emu-wt`, the repository is not changed), when the environment variable `H3_EMULATE_PRE_M5` is present, TensorOps are not used, the GPU family is limited to 8, and shaders are built with MSL 3.2. Since there is no int8 or TensorOps, the DiT uses SSD streaming (BF16) and attention runs split (chunked).
  - The app cannot be rebuilt while running, so generation used the engine CLI (`h3_generate_cli`). Only in the copy, added `H3SPIKE_REFS="image:…;audio:…;video:…"` to pass multiple references.
  - Read the folder of "HyperFlow H3 Flash Q4_K_M" imported by the app as is (confirmed in the log that the 49-block Ref2VA is selected).
  - Conditions are the same as A.8's HF6 (672×384・124 frames・6 steps・seed 42, same prompts and references). Peak was measured from the CLI's footprint every 3 seconds.
  - As a baseline, made 1 clip with the same CLI without emulation (M5 SSD streaming) for the image reference. PSNR with the app's A.8 output is 42.3 dB, and voice statistics are the same, so the CLI produces the same generation as the app.
  - Times are for the M5's GPU, not real M1–M4 times.
  - Kit: `h3c/hyperflow-ref2va-eval/` (`run_emu.sh`, `run_m5cli.sh`, `runs-emu.log`, `emu/`, `frames/sheet-emu-*.png`).
- **Results (HF6, SSD streaming).**

| Reference | Run | Total | of which denoising | of which VAE decode | Peak |
|---|---|---|---|---|---|
| Image | M5 (CLI) | 308 s | 235 s | 58 s | 8.1 GiB |
| Image | M1–M4 equivalent | 425 s | 222 s | 189 s | 10.0 GiB |
| Image + audio | M5 (app) | 324 s | — | — | 7.0 GiB |
| Image + audio | M1–M4 equivalent | 440 s | 237 s | 188 s | 11.0 GiB |
| Video | M5 (app) | 1,426 s | — | — | 9.3 GiB |
| Video | M1–M4 equivalent | 1,502 s | 580 s | 185 s | 10.0 GiB |

  - The M5 app measurements and CLI measurements use different footprint scopes (the app measures the whole app). Peaks are indicative.
  - For the video reference under M1–M4 equivalent, VAE encoding of the reference video took 634 s (79–713 s). The reference video alone uses 40% of the total generation.
- **Behavior.** All 3 generated without errors. Denoising time is nearly the same as M5; the slowdown is VAE decoding without TensorOps (about 3.2×). Peak is 10–11 GiB, which should fit on a 16GB Mac (not confirmed on a real machine).
- **Differences from M5 SSD streaming.**
  - Image+audio produced almost the same output as M5 (PSNR 41.6 dB).
  - Image and video diverged partway (PSNR 21.5 dB・20.0 dB). The likely cause is that changing the matrix-computation kernel changes rounding, and the difference grows over 6 steps (hypothesis. Why only image+audio did not diverge was not investigated).
  - At full size, frames 0/60/120 show the same person (face, hair, necklace), composition, and motion. The differences are the sweater pattern placement and the notice board at the back left for the image reference, and the view outside the cafe and the cup position in the last frame for the video reference. No breakage.
  - Voice: with reference audio, the median fundamental frequency is 177.8 Hz, the same as M5. Without reference audio, the image is 229 Hz (M5 235 Hz) and the video is 200 Hz (same as M5). Loudness is also the same as M5, and the maximum reaches full scale.
- **Verdict.** HyperFlow Ref2VA works with image, video, and audio references under M1–M4-equivalent SSD streaming as well.
- **Not confirmed.**
  - Time and memory on real M1–M4 (including 16GB Macs).
  - Listening to the 3 emulated clips.
- **Remaining.**
  - "Experimental" display in the app.
  - Site (docs/) publication in the next release.

### A.10 2026-11-11 Loading the int8 ConvRot version (safetensors for ComfyUI) (branch hyperflow-int8)

Made the int8 ConvRot version, which was out of scope in section 7, readable using ComfyUI's int8-format DiT loading (GGUF.md). The default remains the GGUF version.

- **File.** `fl2va_int8_convrot_comfyui/minimax_h3_fl2va_hyperflow_flash_14b-int8_convrot.safetensors` (16,005,009,056 B, revision `61f1311b`, SHA-256 `d38f0c0c…50710604` verified against the distributor's value). Uses ComfyUI tensor names, 47 blocks with removed blocks compacted, and includes `hyperflow_gate` and `hyperflow_sigmas`. int8 applies only to the usual 120 linears (`{"format": "int8_tensorwise", "convrot": true, "convrot_groupsize": 256}`, scales per row). Low-rank down / up, the token refiner, and AdaLN ([96768, 16]) are BF16. Ranks are padded to a multiple of 64 (GGUF uses multiples of 256. E.g., block 1's FC1 is 1664 vs 1792). The Ref2VA version (16.4 GB) has 49 blocks with the same 120 int8 matrices, and no MLP mixing int8 and low-rank.
- **Changes.**
  - `h3_weights.c`: a DiT with `<layer>.comfy_quant` is read as ComfyUI layout (QKV is [Q; K; V]) (this file has no curve-form AdaLN table and has a time embedding, so the previous decision would have treated it as the official layout).
  - `h3_weight_comfy_int8_scales` and SSD streaming accept row ranges. FL2VA's block 46 combines an int8 FC1 with a low-rank FC2, and FC1 is read in SwiGLU halves. Scales and rotations are independent per row, so this is handled as row-range loading rather than a block-46-specific branch.
  - `h3_gguf_inspect`: do not reject HyperFlow safetensors; return `hyperflow`, block count, and low-rank block count. The app treats it as HyperFlow for import, distributor list, model details, and family detection (`H3ModelFamily.detect`).
- **Verification.**
  - Unit test (`h3_quant_tests`): the result of restoring a row range on the GPU is bit-identical to restoring everything and splitting.
  - Weights (`h3_weight_compare`, GGUF Q4_K_M vs int8 version): all unquantized tensors have difference 0. int8 matrices are within QKV 8.0%・OUT 7.2%・FC1 7.5%・FC2 2.1% (the same magnitude as the 7.1% difference between the BF16 token refiner and Q4_K). Low-rank up×down products are 2.5–7.5%, and padded rows are 0 (re-measured in A.11, layers with small ranks had 10–14%. 2.5–7.5% was too narrow a range).
  - Reference records (A.2 fixtures, created with Q4_K_M weights): the int8 version is 0.64% at block 0, 2.3–3.0% at 1–5, 7.1% at 18, 9.0% at 23, 19.7% at 46, and 12–29% at the final layer (Q4_K_M is 0.38%, 0.54–0.56%, 0.66%, 1.0%, 5.2%, 2–5%). The reference is Q4_K_M weights, so the int8 version exceeding the tolerance (8%) is due to weight differences. This test cannot be used to judge the correctness of the int8 version.
- **Generation (M5・24 GB, app, 672×384・5 s・6 steps・seed 42).**

| Model・compute mode | Preparation | Denoising | Decoding | Total | Peak |
|---|---|---|---|---|---|
| int8 version, resident (talk / cat / talk rerun) | 16 s | 162 / 158 / 162 s | 58 s | 235 / 230 / 233 s | 15–16 GiB |
| Q4_K_M, resident (talk / cat) | 13 s | 184 / 173 s | 58 s | 254 / 243 s | 18 GiB |
| int8 version, SSD streaming (talk) | 9 s | 248 s | 60 s | 314 s | 6.9 GiB |
| Q4_K_M, SSD streaming (talk) | 9 s | 218 s | 60 s | 285 s | 6.7 GiB |

  - Resident: the int8 version is 10–20 s shorter and the peak is 2–3 GiB lower. Attributed to the smaller low-rank matrices (padded to multiples of 64) (hypothesis). Streaming is 29 s longer because it reads more (about 16 GB vs about 8 GB).
  - int8 version and Q4_K_M outputs are PSNR 19–23 dB at the same seed. The kinds of people and compositions are the same; details differ. Neither shows breakage. Superiority was not judged.
  - Records are in `h3c/hyperflow-int8-study/`, videos in `~/Movies/H3MacPi/HyperFlow-int8-20261111/`.
- **Not confirmed.** Ref2VA int8 version (not downloaded, generation unconfirmed) → confirmed in A.11. M1–M4 (real machine, emulation), 4/8 steps → confirmed in A.13. Generation from a first image, listening to the audio, comparison with Q8_0.

### A.11 2026-11-11 Generation with the Ref2VA int8 ConvRot version (measurement only, no code changes)

Obtained the Ref2VA int8 version that was unconfirmed in A.10, and confirmed reference-based generation in the app. The engine and app remain the A.10 build (2376784).

- **File.** `ref2va_int8_convrot_comfyui/minimax_h3_ref2va_hyperflow_flash_14b-int8_convrot.safetensors` (16,433,000,936 B, revision `61f1311b`, SHA-256 `38782037…a83bcead` verified against the distributor's value). `~/models/hyperflow-int8/download-ref2va/`.
- **Import.**
  - Manually added `Ref2VA/` to the "HyperFlow H3 Flash INT8 ConvRot" folder (copied the GGUF version's Ref2VA folder, replaced `transformer/model.gguf` with the int8 `model.safetensors`, and added the `ref2va` components to `h3c-import.json`). Import from the app screen was not performed.
  - Passing both the FL2VA and Ref2VA files with `dry_run` to the app's import (`POST /api/models/import`), Ref2VA was judged "DiT (Ref2VA)・INT8 ConvRot・16.43 GB・49 blocks, of which 19 are low-rank", `can_import` was true, and `problems` was empty.
  - Model details became "From reference image/video/audio: available (Ref2VA)".
- **Weights (`h3_weight_compare`, GGUF Q4_K_M Ref2VA vs int8 version).** 513 tensors. All unquantized tensors have difference 0. int8 matrices are within QKV 8.1%・OUT 7.2%・FC1 7.5%・FC2 2.3%. Low-rank matrices with the same rank are 1.7–9.8%. For the 170 with different ranks (the tool counts them as failures because shapes differ), extracted 15 layers and compared up×down products: 2.5–14.3%, padded rows 0. Measuring 6 FL2VA layers with the same tool gives 2.7–14.1%, so this is not specific to Ref2VA. Since GGUF has both up and down as Q4_K, the product difference is thought to be larger than a single matrix's difference (7–8%) (hypothesis).
- **Generation (M5・24 GB, app, 672×384・5 s・6 steps・seed 42, references and prompts same as A.7).**

| Reference・compute mode | Preparation | Denoising | Decoding | Total | Peak | GGUF Q4_K_M (total・peak) |
|---|---|---|---|---|---|---|
| Image, resident | 16 s | 156 s | 56 s | 230 s | 16 GiB | 234 s・17 GiB (same day), 225 s・18 GiB (A.7) |
| Image + audio, resident | 16 s | 172 s | 56 s | 244 s | 17 GiB | 249 s・17 GiB (A.7) |
| Video, resident | 682 s | 449 s | 56 s | 1,187 s | 18 GiB | 1,180 s・19 GiB (A.7) |
| Image, SSD streaming | 7 s | 241 s | 56 s | 305 s | 7.0 GiB | 305 s・6.8 GiB (A.8) |

  - In all 4, the DiT opened by the app was `Ref2VA/transformer/model.safetensors` (confirmed with `lsof`).
  - The same-day Q4_K_M (image, resident) matched A.7's output exactly (PSNR infinite). A.7 and A.8 values are from the previous build (0.8.0).
  - Time and peak are nearly the same as Q4_K_M. The int8 version's speed advantage seen with FL2VA (10–20 s) is not clear with Ref2VA (4 s difference for the same-day image, 1 clip each).
- **Output.**
  - All 4 without errors. Viewing frames 10/60/110 at full size, the reference person (face, hair, necklace) is carried over, with no visible breakage.
  - PSNR vs Q4_K_M: image 15.6 dB, image+audio 17.2 dB, image (SSD) 15.0 dB, video 18.5 dB. Clothes and background change; the kinds of people and compositions are the same. Between int8 resident and SSD streaming it is 18.8 dB. Superiority was not judged.
  - Median fundamental frequency of the voice (measured downsampled to 16 kHz): image 225 Hz (Q4_K_M 230 Hz), image+audio 177.8 Hz (181.8 Hz, reference 172 Hz), video 197.5 Hz (200 Hz). Long-term spectral distance from the reference voice is 2.55 for image+audio (Q4_K_M 2.65), and 5.4–6.1 without reference audio. It follows the reference audio.
  - Loudness (mean / max): image −16.8 / 0.0 dB (Q4_K_M −17.2 / 0.0), image+audio −14.5 / 0.0 (−13.9 / 0.0), image (SSD) −17.0 / 0.0 (−17.8 / 0.0), video −17.6 / −0.1 (−23.1 / −2.5). Only the video reference is about 6 dB louder in the int8 version. The reason was not investigated.
- **Verdict.** The Ref2VA int8 version works with image, video, and audio references, both resident and with SSD streaming. Remove A.10's "cannot be called supported". The default remains the GGUF version.
- **Not confirmed.** Performing import from the app screen (only dry_run judgment), M1–M4 (real machine, emulation) → emulation confirmed in A.12. 4/8 steps → confirmed in A.13. SSD streaming for video and image+audio, listening to the audio, multiple seeds.
- **Records.** `h3c/hyperflow-int8-ref2va-study/` (`runs.log`, `stages.log`, `weight_compare.txt`, `factor_check.txt`, `audio_stats.txt`, `compare_ref2va_int8_vs_q4km.jpg`), videos in `~/Movies/H3MacPi/HyperFlow-int8-ref2va-20261111/`.

### A.12 2026-11-11 Generating the int8 ConvRot version with M1–M4-equivalent SSD streaming (emulation, measurement only)

- **Method.**
  - Same emulation as A.9. Applied the same changes as A.9 to a working copy of main (8430803); when the environment variable `H3_EMULATE_PRE_M5` is present, do not use TensorOps, limit the GPU family to 8, and build shaders with MSL 3.2. The DiT uses SSD streaming (BF16) and attention runs split. The repository is not changed (changes are in `h3c/hyperflow-int8-ref2va-study/emu.patch`).
  - Used the engine CLI (`h3_generate_cli`) reading the "HyperFlow H3 Flash INT8 ConvRot" folder used by the app as is. Confirmed in the log that 49 blocks (19 low-rank) are selected with references and 47 blocks (18 low-rank) without.
  - Conditions are the same as A.11 and A.10 (672×384・124 frames・6 steps・seed 42, same prompts and references). Peak was measured from the CLI's footprint every 3 seconds.
  - As a baseline, made 1 clip with the same CLI without emulation (M5 SSD streaming) for the Ref2VA image reference. PSNR with the app's A.11 output is 47.3 dB, so the CLI produces the same generation as the app.
  - Times are for the M5's GPU, not real M1–M4 times.
- **Unit test.** `h3_quant_tests` passed under emulation (346,882 items, including row-range loading verification).
- **Results (int8 version, 6 steps, SSD streaming).**

| Model・reference | Run | Total | of which denoising | of which VAE decode | Peak | GGUF Q4_K_M emulation (A.9) |
|---|---|---|---|---|---|---|
| Ref2VA・image | M5 (CLI) | 315 s | 249 s | 54 s | 8.3 GiB | 308 s・8.1 GiB (M5 CLI) |
| Ref2VA・image | M1–M4 equivalent | 426 s | 232 s | 179 s | 10.0 GiB | 425 s・10.0 GiB |
| Ref2VA・image + audio | M1–M4 equivalent | 448 s | 258 s | 175 s | 10.0 GiB | 440 s・11.0 GiB |
| Ref2VA・video | M1–M4 equivalent | 1,395 s | 569 s | 171 s | 11.0 GiB | 1,502 s・10.0 GiB |
| FL2VA・text | M1–M4 equivalent | 417 s | 228 s | 176 s | 11.0 GiB | — |

  - For the video reference, VAE encoding of the reference video took 563 s (71–634 s).
  - Time and peak are nearly the same as the GGUF version's emulation. The slowdown is VAE decoding without TensorOps (about 3.3× M5), and denoising is nearly the same as M5.
- **Behavior.** All 4 generated 124 frames without errors. Peak is 10–11 GiB, which should fit on a 16GB Mac (not confirmed on a real machine).
- **Differences from M5.**
  - FL2VA text is PSNR 34.0 dB against the app's SSD streaming (A.10), almost the same image. Loudness is also the same (mean −29.8 dB).
  - Ref2VA image is PSNR 21.8 dB against the M5 CLI (SSD streaming). Person, clothes, and composition are the same; the background window frames and notice board differ.
  - Image+audio and video were compared with resident (A.11) because M5 SSD streaming of the int8 version was not produced: 22.0 dB・16.5 dB. Image+audio has the same person and composition but different clothes. Video has the same kind of person and place but different cup color and view outside the window. This comparison differs in both computation precision (resident int8, streaming BF16) and kernel.
  - Against the GGUF version's emulation (A.9) it is 15.4–18.3 dB.
  - Viewing frames 10/60/110 at full size, all 4 are fine.
  - Median fundamental frequency of the voice: image 237 Hz, image+audio 177.8 Hz (reference 172 Hz, same as M5), video 197.5 Hz (same as M5). Loudness (mean / max): image −16.8 / 0.0 dB, image+audio −14.7 / 0.0 dB, video −18.6 / −0.5 dB, within 1 dB of M5.
- **Verdict.** The int8 version works with M1–M4-equivalent SSD streaming for FL2VA text and for Ref2VA image, video, and audio references.
- **Not confirmed.** Time and memory on real M1–M4 (including 16GB Macs), 4/8 steps (M5 resident confirmed in A.13; unconfirmed in emulation), listening to the emulated audio, image+audio and video under M5 SSD streaming of the int8 version.
- **Records.** `h3c/hyperflow-int8-ref2va-study/` (`run_emu.sh`, `runs-emu.log`, `emu/`, `audio_stats_emu.txt`, `compare_int8_emu_vs_m5.jpg`).

### A.13 2026-11-11 The int8 version at 4/8 steps (measurement only)

- **Method.** Generated 6 clips via the API of H3MacPi 0.8.1 (notarized release build) (M5 24GB, resident, 672×384・5 s・seed 42, project HyperFlow-int8-steps-20261111). The requests are the same as GGUF Q4_K_M's 4/8 steps (A.6's HF4/HF8 talk-42 and cat-42, Ref2VA evaluation's HF4-img and HF8-img). For the GGUF side, used the outputs from November 9 and 10.
- **Time and peak (int8 version / GGUF version).**

| | 4 steps | 8 steps |
|---|---|---|
| FL2VA talking student | 180 s・15 GiB / 168 s・18 GiB | 275 s・16 GiB / 267 s・17 GiB |
| FL2VA cat | 183 s・16 GiB / 176 s・17 GiB | 312 s・15 GiB / 261 s・17 GiB |
| Ref2VA image reference | 189 s・17 GiB / 184 s・17 GiB | 291 s・16 GiB / 280 s・18 GiB |

  - Times are 5–12 s longer than the GGUF version (comparison on different days). Only the cat's 8 steps is 51 s longer; it was a single run and the reason was not investigated.
- **Behavior.** All 6 generated 124 frames without errors. The DiT opened was the int8 version's FL2VA and Ref2VA. Viewing frames 10/60/110, there is no breakage in the people, cat, or yarn.
- **Differences from the GGUF version.**
  - Even with the same seed, the image is different (PSNR 12.6–18.9 dB). Same as 6 steps.
  - Flicker (mean luminance difference between adjacent frames) is larger in the int8 version. In the order talking student, cat, Ref2VA, at 4 steps 1.83・2.16・2.44 (GGUF 1.03・1.12・1.42), at 8 steps 1.54・1.87・1.95 (GGUF 1.24・1.63・1.43). At 6 steps (A.10/A.11 outputs) also 1.58・1.84・2.07 vs 1.25・1.36・1.30. Since the image (subject size and motion) differs, it cannot be attributed to quantization.
  - Loudness (mean) is 2–7 dB lower than GGUF for the talking student, and 8–21 dB higher for the cat (ambient sound only). Ref2VA is within 1 dB.
- **Verdict.** The int8 version works at 4/8 steps as well. The larger flicker values than the GGUF version need to be confirmed with multiple seeds and full playback.
- **Not confirmed.** Listening to the audio, watching the videos all the way through, image-quality metrics such as MUSIQ, multiple seeds, 4/8 steps with SSD streaming and M1–M4 emulation, 4/8 steps with video/audio references.
- **Records.** `h3c/hyperflow-int8-steps-study/` (`runs.log`, `compare.py`, `compare.md`, `compare_steps.jpg`, `README.md`).
