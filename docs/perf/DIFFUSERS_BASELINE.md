# Diffusers adoption plan P0: baseline measurements and buffer lifetime

English | [简体中文](DIFFUSERS_BASELINE.zh-Hans.md) | [繁體中文](DIFFUSERS_BASELINE.zh-HK.md)

Date measured: November 17, 2026  
Scope: P0 in `DIFFUSERS_H3_ADOPTION_PLAN.md`, and P0b, which was added from its results (sections 8.2 and 4.1)  
Branch: `diffusers-p0` (`52372a9` with the measurement changes and the P0b changes added)

The numbers in sections 3–7 are measurements from before P0b was added (the state where `activated` has its own buffer). After P0b, the activation area of the int8 path goes from 158.4 to 116.4 KiB/token. The state before P0b can be reproduced with `H3_DISABLE_DIT_ACTIVATED_IN_QKV=1`.

## 1. Conclusions

1. **With the app settings on this Mac (M5, 24GB), DiT memory is not the constraint.** The DiT-stage peak is "fixed part + 158.3 KiB × token count", and even at 960×544, 15 seconds (55,785 tokens) it was 10.4–10.9GiB. Time is what reaches its limit first. 20 steps under these conditions take about 2.9 hours, and 87% of that is attention (section 5).
2. **The activation area is entirely real memory.** A buffer that the GPU has written to even in part has all its pages resident. Only a third of `qkv` on the int8 path is used, yet the whole of it consumes memory (section 7).
3. **The activation area was cut by 26% without splitting (P0b, enabled by default).** Sharing `activated` with the `qkv` buffer and shrinking `qkv` to that size takes it from 158.4 to 116.4 KiB/token. The output matched bit for bit in frames (images) and latents across 17 video configurations and 4 still-image model configurations (section 8.2; 2 of those are outside the sharing and confirm that it still works as before). This is a larger reduction than the paper estimate for P1 (FFN splitting) in the plan (35 KiB/token), and there are no kernel changes.
4. **The SDPA execution mode (full/chunked) does not change memory, and the time difference is within 6%.** The idea of "reducing memory by switching modes" has no effect (section 6).
5. **The memory plan (`h3_plan.c`) overestimated the int8 path by 2–4GiB.** This is because the BF16-path coefficients (199.5 KiB/token, fixed 4GiB) were used for all modes (section 4). With P0b, the int8-path coefficient became 126 KiB/token and the size of the LoRA files is now counted (section 4.1).
6. **The text encoder takes about 6 seconds in T2V, less than 1% of the total.** The time advantage of ClipProj (P3) does not exist in T2V. On the other hand, at 512×512, 5 seconds the text encoder (4.75GiB) is the whole-process peak.
7. **Time measurements have to be made on AC power.** This Mac is configured so that low power mode is enabled on battery, and the DiT becomes about 1.7× slower (section 5).

## 2. Measurement conditions

| Item | Details |
|---|---|
| Hardware | MacBook Pro (Mac17,2), Apple M5, 24GB unified memory, macOS 27.0 (26A428) |
| Model | "MiniMax-H3 GGUF" already imported into the app (the DiT is `minimax_h3_fl2va_pruned-Q4_K.gguf` and the text encoder is `qwen3vl_32b_minimax_h3-Q4_K_M.gguf`). The public BF16 checkpoint is not on this Mac |
| Execution path | int8 cache (`dit_int8_v2.cache`). The same settings as the app's "fast, int8 cache": `H3_ATTENTION_CACHE`, `H3_INT8_STREAM_MLP=1`, `H3_QWEN_PREFETCH_DEPTH=1` |
| Approximation | All disabled: whole-velocity reuse 1, core reuse 1, no token reduction, no fast attention (ccv) |
| prompt/seed | "A cat playing with a ball of yarn."/7 |
| Run | `tools/perf/p0_run.sh` (launches `build/bin/h3_generate_cli` with the settings above and keeps the settings JSON and log) |
| Measurement | `H3_MEMORY_TRACE=1` (maximum footprint per stage), `H3_PROFILE=1`, `H3_SDPA_LOG=1`, and `H3_DIT_ARENA_TRACE=1`, added this time |

The logs, settings JSON, videos, and frames and latents for comparison are in `~/H3MacPi-models/diffusers-p0/` (outside the repository).

Cases:

| Case | Size | Frames | DiT tokens |
|---|---|---|---|
| A | 512×512 | 124 (5 seconds) | 9,895 |
| B | 768×768 | 124 (5 seconds) | 21,735 |
| C | 960×544 | 362 (15 seconds) | 55,785 |

By default `h3_generate_cli` does not set `H3_INT8_STREAM_MLP`. In that case the int8 MLP weights of about 10.8GiB stay resident for all blocks, and even at 256×256 with 22 frames the DiT-stage footprint is 11.3GiB. The "21.09GiB peak at 768×768, 15 seconds" in `docs/TECHNICAL.md` is a value with this CLI default, not the app settings. Measurements that are compared with the app must always set the three variables above.

## 3. Memory by stage

Maximum footprint (GiB). Runs of 2 steps.

| Stage | A | B | C |
|---|---|---|---|
| Text encoder | 4.75 | 4.75 | 4.75 |
| After loading the DiT | 2.08 | 2.11 | 2.14 |
| DiT denoise | 3.94 | 5.73–5.75 | 10.44–10.90 |
| Video VAE decode | 3.84–4.49 | 4.10–4.70 | 5.31–5.41 |

- The whole-process peak is the text encoder for A and the DiT for B and C.
- The video VAE peak varies by about 0.5GiB even between runs under the same conditions.

## 4. Breakdown of DiT memory

| | A | B | C |
|---|---|---|---|
| Activation area (allocated = resident) | 1.50GiB | 3.28GiB | 8.42GiB |
| Per token | 158.4 KiB | 158.3 KiB | 158.3 KiB |
| DiT peak − activation area | 2.44GiB | 2.46GiB | 2.31GiB |
| `h3_plan.c` estimate | 5.9GiB | 8.1GiB | 14.6GiB |
| Measured DiT peak | 3.94GiB | 5.74GiB | 10.73GiB (10.90GiB on the second run) |

- For 2-step runs, DiT peak ≒ 2.4GiB + 158.3 KiB × token count.
- The fixed part grows as the step count increases. For A with 20 steps, the value after loading is 2.41GiB and the DiT peak is 4.27GiB, 0.33GiB more than with 2 steps (the AdaLN schedule is proportional to the step count). The fixed part for 20 steps is about 2.75GiB. **The peak of the shortened 2-step run is about 0.33GiB lower than the 20-step peak**, so add this difference to values from shortened runs.
- With this formula, installed memory reaches 85% (the threshold at which `h3_plan.c` judges "tight") at about 117k tokens on 24GB and about 72k tokens on 16GB. This is an extrapolation; measurements go up to 56k tokens.
- After P0b the per-token value is 116.4 KiB, so the same calculation gives about 159k tokens on 24GB and about 97k tokens on 16GB (extrapolation). The point at which the memory plan starts to judge "tight" on 24GB moved from about 86k tokens to about 136k tokens (fixed 4.0GiB, coefficient 199.5 → 126 KiB).
- SDPA's internal allocation (full mode) was 0.2–0.3GiB and was almost constant regardless of sequence length.

### 4.1 Memory plan coefficients (changed in P0b)

The DiT-stage estimate in `h3_plan.c` is "fixed 4.0GiB + a per-token coefficient + 64 KiB per text row + resident weights". There are two changes.

- **The int8-path coefficient is now 126 KiB/token.** It applies to GPUs with tensor compute units (M5) when neither SSD streaming nor HyperFlow is used (`h3_plan_input.dit_int8`). The breakdown is four BF16 buffers of width 5,376 (`hidden`, `mod_attention`, `attention_output`, and the save area for token reduction), three of width 7,168, one of width 14,336, and one int8 buffer of width 14,336. The measurement is 116.4 KiB/token (without token reduction). All other paths, and the still-image plan (`h3_image.c`; the path that streams int8 ConvRot as it is is also subject to sharing, but its plan is unchanged), keep the previous 199.5 KiB/token.
- **1.3× the LoRA file size is added.** With the block-streaming method, the LoRA coefficients stay on the GPU during denoise. A 1.29GiB LoRA increased the DiT-stage peak by 1.61GiB (2.97 → 4.58GiB at 4,547 tokens and 4 steps). This was not counted before and was hidden by the margin in the BF16 coefficients.

The fixed 4.0GiB is unchanged. The measured fixed part is 2.45GiB (2 steps) to 2.78GiB (20 steps), so the difference of about 1.2GiB is margin. core reuse adds two buffers of width 5,376 (137.5 KiB/token measured), but this is not included in the coefficient. It fits within the fixed-part margin up to about 60k tokens.

| Configuration (with sharing) | Tokens | Measured DiT peak | New estimate |
|---|---|---|---|
| A, 2 steps | 9,895 | 3.56GiB | 5.2GiB |
| A, 20 steps | 9,895 | 3.88GiB | 5.2GiB |
| B, 2 steps | 21,735 | 4.86–4.87GiB | 6.6GiB |
| C, 2 steps | 55,785 | 8.67GiB | 10.7GiB (previously 14.6GiB) |
| 512×512, 2 seconds, LoRA, 4 steps | 4,547 | 4.58GiB | 6.2GiB |
| 512×512, 2 seconds, resident, 2 steps | 4,547 | 20.82GiB | 22.5GiB |

## 5. Time

Values on AC power (no low power mode). A is a 20-step run; B and C are 2-step runs.

| | A | B | C |
|---|---|---|---|
| Text encoder | 6.2 s | 6.2 s | 6.2 s |
| Denoise, 1 step (full mode) | 28.2 s | 94–96 s | 528–531 s |
| Of which attention (estimated) | 15.7 s (56%) | 68 s (71%) | 461 s (87%) |
| Of which non-attention (estimated) | 12.5 s | 27 s | 68 s |
| Video VAE decode | 62 s | 107 s | 301 s |
| 20-step denoise | 565 s (measured) | about 32 min (extrapolated) | about 2.9 hours (extrapolated) |

- A with 20 steps takes 635 s in total. The breakdown is 89% denoise, 10% video VAE decode and 1% text encoder. The per-step time was stable at 28.0–28.8 s.
- Attention time grows with roughly the square of the sequence length (1.9 power from A to B, 2.0 power from B to C), and the rest grows with about the first power. The longer the sequence, the more attention dominates.
- The split between "attention" and "the rest" is an estimate. SDPA in full mode is not included in the profile's GPU time (`root-gpu`), while it is in chunked mode, so "wall-clock time − `root-gpu`" in full mode was taken as the attention time.
- At about 117k tokens, where 85% of 24GB is reached, this growth makes one step take 30 minutes or more. On this Mac, time becomes the practical limit before DiT memory does.

**Effect of power:** This Mac is set to "low power mode on battery" (`pmset -g custom`). On battery, one step of A took 47.3 s (1.68× AC power) and C took about 1,000 s (1.89×). Memory values do not change with the power source. Measurements that compare times are made on AC power, and the power source is recorded before and after the run (`tools/perf/p0_run.sh` writes it to the JSON and the log). Of this round's measurements, the runs from 09:08 to 10:30 (`b768_s2_chunked`, `c960_s2_full`, `a512_s2_base`/`share1`/`share2`, `b768_s2_share2`, `a512_s20_full`) were on battery, and `b768_s2_full` changed power source partway through. These times are not used. Runs retaken on AC power have names ending in `_ac`.

## 6. SDPA execution mode

The default on the M5 is full (a single MPSGraph call). It was compared with `H3_SDPA_MODE=chunked`. AC power, one run each, 2 steps.

| | full (1st/2nd step) | chunked (1st/2nd step) | DiT peak full/chunked |
|---|---|---|---|
| A | 30.6/31.9 s | 33.2/32.9 s | 3.94/3.94GiB |
| B | 95.9/94.3 s | 91.3/92.8 s | 5.73/5.75GiB |
| C | 531.0/527.7 s | 513.6/496.9 s | 10.90/10.44GiB |

- There is no difference in memory (the 0.3–0.5GiB difference for C is about the same as two runs in full mode giving 10.73 and 10.90GiB). On the int8 path, Q, K and V are created head-major from the start, so chunked mode needs no scratch, and full mode does not materialise the score matrix internally either.
- The time difference is within 6%; full is slightly faster for A and chunked for B and C. With one run each, the ranking cannot be settled.
- "Automatic selection of the SDPA mode for long sequences", items 9 and 10 of P0 in the plan, has no effect as a memory reduction measure.

## 7. Allocated and resident amounts

**A buffer that the GPU has written to even in part has all its pages resident.** The result of a standalone probe (allocating a 1GiB BF16 buffer and writing only the first quarter with a GPU copy):

| Point in time | Process footprint | Resident amount of the 1GiB buffer |
|---|---|---|
| Right after allocating | No change | 0 |
| After the GPU wrote the first quarter | +1.03GiB | 1.00GiB |
| After the GPU also wrote the last quarter | No change | 1.00GiB |

A buffer that is only allocated does not consume memory, but once it is bound to a GPU operation, the whole thing becomes real memory, including the parts that are not written. The answer to the point left open in section 2.3 of the plan is "real memory, not apparent allocation".

`H3_DIT_ARENA_TRACE=1` prints the allocated and resident amount of each activation area when the DiT is released. In all three cases the allocated and resident amounts matched for every area.

## 8. Reduction without splitting

### 8.1 Activation area lifetime table

The areas that `allocate_activations()` (`src/model/h3_dit_setup.c`) allocates and `run_block()` (`src/model/h3_dit_block.c`) uses. Width is the number of elements per token, and KiB is the number of bytes per token (2 bytes for BF16, 1 byte for int8). "Interval" refers to the step numbers below and shows the range in which the contents of that area are live.

Steps of one block on the usual H3 int8 path (M5):

1. (Only for block 0 and at token reduction boundaries) AdaLN: `hidden` → `mod_attention`
2. QKV projection + normalisation + RoPE: `int8_activation` (width 5,376; quantised from `mod_attention` if not yet quantised) → `query`, `key`, `value`
3. SDPA: `query`, `key`, `value` → `attention_heads`
4. Attention output projection: `attention_heads` → `int8_activation` (width 7,168) → `attention_output`
5. attention gate + MLP AdaLN + quantisation: `hidden`, `attention_output` → `hidden` (in-place), `int8_activation` (width 5,376)
6. MLP: `int8_activation` (width 5,376) → FC1+SwiGLU → `activated` → quantisation → `int8_activation` (width 14,336) → FC2 → `mlp_output`
7. MLP gate + next block's AdaLN + quantisation: `hidden`, `mlp_output` → `hidden` (in-place), `int8_activation` (width 5,376; read by step 2 of the next block)

| Area | dtype | Width | KiB/token | Live interval (int8 path) | Aliases and sharing | Use on other paths |
|---|---|---|---|---|---|---|
| `hidden` | BF16 | 5,376 | 10.5 | always | none | the same |
| `mod_attention` | BF16 | 5,376 | 10.5 | 1→2 (only block 0 and boundaries) | none | 1→2 in every block for BF16, non-fused, ConvRot and HyperFlow |
| `query`, `key`, `value` | BF16 | 7,168×3 | 42.0 | 2→3 | none | the same |
| `qkv` | BF16 | 21,504 (14,336 on the int8 path from P0b) | 42.0 (28.0 likewise) | the first 7,168 widths 3→4 (as `attention_heads`) | `attention_heads` and `mod_mlp` use the same buffer | The BF16 QKV projection uses the full width in step 2. HyperFlow places the raw Q (width 7,168) and half of the FC1 gate (width 14,336) there. token reduction saves the original `hidden` behind it |
| `attention_output` | BF16 | 5,376 | 10.5 | 4→5, 6→7 (as `mlp_output`) | `mlp_output` uses the same buffer | the same |
| `activated` | BF16 | 14,336 | 28.0 | only inside 6 | from P0b, the same buffer as `qkv` on the int8 path (section 8.2) | HyperFlow places the raw K (width 7,168) there in step 2 |
| `int8_activation` | int8 | 14,336 | 14.0 (rounded up to 128-row units) | the contents are replaced at 2, 4, 5→6, 6 and 7→next 2 | shared by four uses | int8 path only |
| `int8_activation_scales` | F32 | 14 | 0.06 | as above | as above | as above |
| `fc1` | BF16 | 28,672 | 56.0 | only inside 6 | none | only the BF16 non-fused MLP (not allocated on the int8 path) |
| `lowrank_tmp` | BF16 | maximum rank | — | — | none | HyperFlow only |
| `core_input`, `core_residual` | BF16 | 5,376×2 | 21.0 | spans steps | none | only when core reuse is 2 or more |

All the activation areas are allocated at the start of generation and are not released until generation ends. "Lifetime" therefore only matters for deciding whether areas whose intervals do not overlap can be placed in the same memory. On the int8 path the following pairs do not overlap.

- `attention_heads` (3→4) and `activated` (6). The 14,336 width of `activated` fits in the 21,504 width of `qkv`.
- `query`, `key`, `value` (2→3) and `activated` (6).
- `mod_attention` (1→2) and `attention_output` (4→7).

### 8.2 Sharing `activated` with `qkv` (P0b, enabled by default)

The int8 MLP activation (`activated`, width 14,336) is placed in the `qkv` buffer instead of a dedicated buffer. The implementation is in `allocate_activations()` (`src/model/h3_dit_setup.c`). The kernels, shapes and binding offsets are unchanged.

- **Why it can be shared:** By the time FC1 writes `activated`, the other contents of the `qkv` buffer are no longer used. `attention_heads` has already been read by the attention output projection. The MLP input (`mod_mlp`; placed in `qkv` only on the path that does not fuse the input quantisation) is quantised into `int8_activation` on a separate path before FC1.
- **Size of `qkv`:** If the QKV projection is also int8, the projection writes directly to `query`, `key` and `value`, so `qkv` is shrunk from width 21,504 to 14,336. token reduction saves the original `hidden` behind `qkv` (behind the amount used when shrunk). If it does not fit, `qkv` is made larger by that amount.
- **Not covered (a dedicated buffer is allocated as before):** the BF16 MLP (M1–M4, SSD streaming; writes `activated` while reading `mod_mlp`), HyperFlow (places the raw Q in `qkv` and the raw K in `activated` at the same time), diagnostic configurations with activation aliasing disabled, and diagnostic configurations that keep BF16 weights.
- **Disabling:** `H3_DISABLE_DIT_ACTIVATED_IN_QKV=1` returns to a dedicated buffer.

| | Without sharing | With sharing (default) |
|---|---|---|
| Activation area (KiB/token) | 158.4 | 116.4 |
| A, 2 steps, DiT peak | 3.94GiB | 3.56GiB |
| B, 2 steps, DiT peak | 5.74GiB | 4.87GiB |
| C, 2 steps, DiT peak | 10.90GiB | 8.67GiB |
| A, 20 steps, DiT peak | 4.27GiB | 3.88GiB |
| With core reuse 2 (KiB/token) | 179.5 | 137.5 |

Output comparison. The same generation was run with sharing (default) and without sharing (`H3_DISABLE_DIT_ACTIVATED_IN_QKV=1`), and all bytes of the pre-encode RGB frames and the saved latent files were compared (`tools/perf/p0_pair.sh`). Unless noted, entries are 512×512, 49 frames (4,547 tokens), 2 steps, int8 cache, usual H3.

| Configuration | Result |
|---|---|
| Basic (T2V) | Match |
| A (512×512, 124 frames) with 20 steps | Match (done before it became the default) |
| Without fusing the input quantisation (`H3_DISABLE_FUSED_INT8_MLP_INPUT=1`) | Match |
| token reduction | Match |
| core reuse 2 (4 steps) | Match |
| token reduction + core reuse 2 (4 steps) | Match |
| LoRA (Turbo 4 steps, 4 steps) | Match |
| First-frame specification (5,067 tokens) | Match |
| Ref2VA, one reference image (5,067 tokens, Ref2VA cache) | Match |
| SDPA in chunked mode | Match |
| FC2 with row-wise scales (`H3SPIKE_INT8_ROW_FC2=1`) | Match |
| 256×256, 9 frames (531 tokens) | Match |
| 45 blocks (`H3SPIKE_LAYERS=45`) | Match |
| resident (no cache, all int8 weights resident) | Match |
| HyperFlow H3 Flash INT8 ConvRot (4 steps; outside the sharing) | Match (the activation area is 169.0 KiB/token in both and unchanged) |
| B (768×768, 124 frames, 21,735 tokens) | Match (total times 308.8 s and 302.1 s) |
| C (960×544, 362 frames, 55,785 tokens) | Match (total times 1,364.7 s and 1,362.6 s) |

Still-image model (`build/bin/h3_image_cli`, comparing PPM images and latents):

| Configuration | Result |
|---|---|
| P-H3-Image (the path that streams int8 ConvRot as it is), 1024×1024, 1,041 tokens | Match (activation area 160.0 → 118.0 KiB/token) |
| MiniMax H3 Image (the same path), 1024×1024, 1,037 tokens | Match |
| P-H3-Image + one reference image (editing), 768×768, 2,592 tokens | Match |
| P-H3-Image + LoRA, 768×768 (with LoRA it becomes BF16 SSD streaming and is outside the sharing) | Match (the activation area is 116.5 KiB/token in both and unchanged) |

Runs with token reduction, core reuse, LoRA, row-wise FC2 and 45 blocks were confirmed to produce output different from the basic run (the settings take effect). The non-fused path had 100 more GPU dispatches (50 blocks × 2 steps).

Not verified: the M1–M4 and SSD streaming paths (outside the sharing, and the allocation does not change. Not run on this Mac), lip sync (audio anchoring), clip continuation, reference video, and ccv attention (a build with `CCV_DIR`). In every case the processing inside the block is the same as the configurations that were verified.

### 8.3 Other candidates

| Candidate | Expected gain | Status |
|---|---|---|
| Share `mod_attention` with `attention_output` | 10.5 KiB/token | Not started. On the int8 fused path it is only used for block 0 and at boundaries. After checking how the BF16 and ConvRot paths use it |
| Make the `h3_plan.c` coefficients depend on the execution path | Memory does not fall, but the int8 path's excessive "tight" verdicts go away | Done (section 4.1) |
| Automatic selection of the SDPA mode | None | Withdrawn (section 6) |

## 9. Row-range support in the GPU API (item 5 of P0 in the plan)

- The int8 MLP, linear, quantisation and QKV kernels all bind buffers at offset 0 (56 places in `h3_gpu_linear.m`, 239 places in `h3_gpu_blocks.m`). There is no argument for specifying a row range.
- There are three precedents for handling row ranges. The BF16 TensorOps linear (`h3_gpu_linear.m`, split into row ranges and processed with binding offsets when above 2,048 rows and at most 3,072 rows), chunked SDPA (`h3_gpu_attention.m`, `MPSNDArray` byte offsets), and AdaLN, patch projection and copies with `_offset`.
- Alias tensors (`h3_gpu_tensor_alias_*`) require page-aligned offsets, and the order of overlapping aliases is not guaranteed. Sharing by using the same tensor under another name (`attention_heads` and `qkv`, and `activated` and `qkv` this time) does not have this constraint.

## 10. Reproduction steps

```bash
make h3_generate_cli
```

```bash
tools/perf/p0_run.sh a512_s2_full 512 512 124 2
```

To measure with the allocation from before P0b:

```bash
tools/perf/p0_run.sh a512_s2_base 512 512 124 2 H3_DISABLE_DIT_ACTIVATED_IN_QKV=1
```

To check whether the output matches bit for bit with and without a setting (runs twice and compares frames and latents. The sixth argument is a setting that applies only to the second run):

```bash
tools/perf/p0_pair.sh v_token 512 512 49 2 H3_DISABLE_DIT_ACTIVATED_IN_QKV=1 H3SPIKE_TOKEN_REDUCTION=1
```

To keep frames and latents from a standalone run, add `H3SPIKE_DUMP=<file>` and `H3SPIKE_SAVE_LATENT=<file>` to the arguments. To stop the process before memory runs out, the script sets `H3_MEMORY_LIMIT_GIB=22`.
