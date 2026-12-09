# P1: Executing the FFN of the SSD streaming path in row ranges (implementation and verification)

English | [简体中文](DIFFUSERS_FFN_SPLIT.zh-Hans.md) | [繁體中文](DIFFUSERS_FFN_SPLIT.zh-HK.md)

Measured: November 18–19, 2026  
Scope: Section 4 "P1: FFN token splitting" of `DIFFUSERS_H3_ADOPTION_PLAN.md`  
Branch: `diffusers-p0` (uncommitted)

In the SSD streaming path (the path that executes while reading BF16 weights from the model file; the default on M1–M4), the FFN (FC1→SwiGLU→FC2) is executed for all rows together in a single MPSGraph graph. The previous investigation (`DIFFUSERS_P1_NEED.md`) found that the intermediate results of this graph occupy about 84 KiB per token.

Here we implemented a setting that executes the same graph in row ranges, and checked that the output does not change and how memory and time change. At first it was a diagnostic setting disabled by default, but on November 19 a split at 4,096 rows or fewer became the default (Section 12.7). Sections 1–11 describe the state before it became the default, where "no split" was the default at the time. The app's screens, presets, and memory-plan coefficients are unchanged.

All measurements were made on a single M5 with 24GB. We did not measure on a 16GB Mac or on M1–M4 hardware (Section 9).

**Correction (November 19):** The "M1–M4 equivalent" in Sections 1–11 is a configuration in which TensorOps (operations exclusive to M5) were left enabled and only three settings were switched. It was not a configuration that does not compile TensorOps (`H3_NAX=0`). The results of re-measuring with `H3_NAX=0` and others are given in Section 12. The DiT peak agrees with the values in Sections 1–11 within 0.03 GiB, and the output agreement, the times, and the 16GB fit in Section 8 are unchanged. Two things were newly found. Without TensorOps, video VAE decoding has a peak of about 11–12 GiB (Section 12.3), and all of the DiT peaks in this document include about 1.1 GiB that malloc keeps holding even after the text encoder is freed (Section 12.4). The latter was fixed (Section 12.6). The DiT peaks and formulas in Sections 1–12.5 are the values before the fix; after the fix they are about 1.1 GiB lower.

## 1. Conclusion

1. **The output does not change.** We ran the same generation 16 ways with and without the split, and compared all bytes of the pre-encode frames and the latents; all matched. The cases were T2V basic, the M1–M4 equivalent configuration, token reduction + core reuse, LoRA, first-frame specification, reference image, 20 steps, and 531–55,785 tokens (Section 4).

2. **The DiT peak dropped by about 20% for long sequences.** At 960×544, 15 seconds (55,785 tokens) it went from 13.41→10.72 GiB, and for the M1–M4 equivalent configuration at 960×544, 10 seconds (37,539 tokens) from 12.28→9.88 GiB. It meets the adoption criterion in the plan (10% or more, or 0.5 GiB or more) at about 10,000 tokens and above (Section 5).

3. **The reduction was often smaller than the paper estimate.** The estimate was 84 KiB per row excluded from the split; the measured values are 54–83 KiB (54 KiB at the longest, 55,785 tokens). MPSGraph does not let go of its temporary area when it is done with it; it holds it for the whole denoising. When the FFN portion becomes smaller through the split, the temporary areas of other processing (about 25 KiB per token) remain visible (Section 6).

4. **Changing the split width between 2,048 and 8,192 rows barely changed the peak.** At 19,293 tokens the peak was 5.81–6.11 GiB (7.04 GiB without the split), and the values do not line up in order of width. We recommend 4,096 rows (Section 5.2).

5. **Time does not change.** Measuring no split and the 4,096-row split alternately three times each, the denoising average was 225.8 seconds and 227.7 seconds (+0.9%), which falls within the spread of the three no-split runs (221–234 seconds). In the other four pairs run consecutively, the difference is −6% to +1% (Section 7).

6. **The M1–M4 equivalent configuration uses more memory than the formula from the previous investigation.** The previous investigation measured with the M5 default (Attention executed in one go). Switching to the "split Attention execution" method that M1–M4 use, the no-split peak becomes about 3.1 GiB + 257 KiB × token count, 50 KiB per token larger than the previous formula (207 KiB). This method keeps rearranged copies of Q, K, V and the output in head order (Section 6.3).

7. **Fitting to a 16GB Mac, without P1 the app's "Large" size long videos exceed installed memory, and with P1 the whole range fits in installed memory.** In the M1–M4 equivalent formula, without the split, it exceeds 85% from about 42,000 tokens (768×768 10 seconds, 960×544 12 seconds), reaches 100% at about 51,000 tokens (768×768 12 seconds, 960×544 13 seconds), and the app maximum (768×768 15 seconds) is 18.8 GiB (118%). With the split, only 768×768 14–15 seconds exceeds 85%, and the maximum is 14.4 GiB (90%). This is a fit of the formula measured on M5, not actual hardware values (Section 8).

8. **After P1, the largest item remaining outside the engine's activation region (116 KiB/token) is the Attention rearrangement copies.** In the M1–M4 equivalent configuration it occupies about 30–50 KiB per token. If Q, K, V were written in head order from the start also in the BF16 path (the int8 path already does so), this portion could be eliminated. It is a separate measure from P2a/P2b in the plan, not yet started (Section 10).

## 2. Implementation

| Item | Content |
|---|---|
| Setting | `H3_DIT_MLP_CHUNK_ROWS=<rows>`. 32 or more. 0 means the previous behavior (all rows in one go). When unset, 4,096 (Section 12.7. Before it became the default, unset also meant all rows in one go) |
| Scope | Paths using the MPSGraph fused FFN (`h3_gpu_mlp_bf16`): SSD streaming, BF16 on M1–M4 |
| Out of scope | int8 FFN (M5 fast mode), TensorOps FFN, non-fused FFN, HyperFlow. Setting it changes nothing, and a message says so |
| GPU layer | `h3_gpu_mlp_rows_bf16` (`src/gpu/h3_gpu_linear.m`). The input and output row ranges are specified as byte offsets into the same buffer (the `MPSNDArray` offset; the same mechanism as the split SDPA) |
| DiT | Replaced the fused FFN call in `run_block()`. The surrounding fused operations (gate, AdaLN) and buffer allocation are unchanged |
| Tests | Added to `tests/test_sdpa.c` (run 2 times by `make test`) |

**How rows are divided:** The row count is divided evenly into "the smallest number of parts that is at most the specified number of rows" (the remainder makes the last part shorter). For example, dividing 9,895 rows into parts of at most 2,048 rows gives five parts of 1,979 rows. We did not choose the method of cutting exactly at the specified value and leaving a short remainder, because that keeps the number of graph shapes at two and avoids extremely short calls.

**Why it is safe:** The FFN is an independent computation per row, and each row's output depends only on that row's input. The input (`mod_mlp`) and output (`mlp_output`) are different buffers, so no part reads a result written by another part. Calls that pass the same buffer as input and output are rejected. Position IDs, RoPE, and the AdaLN row correspondence lie outside the FFN and are unchanged.

**Changes from the plan:** The plan said "start with the int8 path", but following the results of the previous investigation we targeted the BF16/MPSGraph path. The int8 path is unchanged. The activation region the engine allocates (116.2 KiB/token) is also unchanged. What decreases is the temporary area inside MPSGraph.

## 3. Measurement conditions

| Item | Content |
|---|---|
| Machine | MacBook Pro (Apple M5, 24GB), macOS 27.0, AC power |
| Model | "MiniMax-H3 GGUF" already imported into the app |
| Run | `P0_SSD=1` with `tools/perf/p0_run.sh` / `p0_pair.sh` (the same setting as the app's "Low memory (SSD streaming)") |
| Approximations | None unless noted. T2V, 2 steps, seed 7 |
| Memory | Maximum process footprint (`H3_MEMORY_TRACE`). Some were recorded externally at 0.1-second intervals (`footprint_trace.py`) |
| M1–M4 equivalent | `H3_DISABLE_NAX_MLP=1 H3_DISABLE_NAX_LINEAR=1 H3_SDPA_MODE=chunked`. Does not use the TensorOps kernels of the DiT linear layers, and runs Attention with the same split method as M1–M4. TensorOps itself remains enabled, and the sampler, weight reading, video VAE, and text encoder prefetch are M5 behavior (Section 12) |

**Concurrent processes:** Some of the measurements overlapped with times when another generation (tokenizer verification) was running on the same Mac. Times of overlapping runs are excluded from the tables or noted. Output agreement and memory peaks are unaffected.

## 4. Output agreement

We ran the same generations with and without the split and compared all bytes of the pre-encode RGB frames and the saved latent files.

| Configuration | Tokens | Steps | Split (specified → rows per part × parts) | Result |
|---|---|---|---|---|
| T2V, 256×256, 9 frames | 531 | 2 | 128 → 107×5 | Match |
| T2V, 512×512, 49 frames | 4,547 | 2 | 1,024 → 910×5 | Match |
| Same, M1–M4 equivalent | 4,547 | 2 | 1,024 → 910×5 | Match |
| Same, token reduction + core reuse 2 | 4,547 | 4 | 1,024 → 910×5 | Match |
| Same, LoRA (Turbo 4 steps) | 4,547 | 4 | 1,024 → 910×5 | Match |
| Same, no activation region aliasing (`H3_DISABLE_DIT_ACTIVATION_ALIAS=1`) | 4,547 | 2 | 1,024 → 910×5 | Match |
| First frame specified | 5,067 | 2 | 1,024 → 1,014×5 | Match |
| One reference image (Ref2VA) | 5,067 | 2 | 1,024 → 1,014×5 | Match |
| T2V, 512×512, 124 frames | 9,895 | 2 | 2,048 → 1,979×5 | Match |
| Same | 9,895 | 20 | 4,096 → 3,299×3 | Match |
| T2V, 960×544, 124 frames | 19,293 | 2 | 2,048 → 1,930×10 | Match |
| Same | 19,293 | 2 | 4,096 → 3,859×5 | Match |
| Same | 19,293 | 2 | 8,192 → 6,431×3 | Match |
| Same, M1–M4 equivalent | 19,293 | 2 | 4,096 → 3,859×5 | Match |
| T2V, 960×544, 243 frames, M1–M4 equivalent | 37,539 | 2 | 4,096 → 3,754×10 | Match |
| T2V, 960×544, 362 frames | 55,785 | 2 | 4,096 → 3,985×14 | Match |

- In runs that use token reduction, the same rule is applied to the reduced row count.
- In the unit tests (`tests/test_sdpa.c`), with 301 rows (widths 256-384-256) and 150 rows (the same widths as DiT, 5,376-14,336-5,376), the outputs of 7 split variants matched the all-rows-at-once output in every value. The inputs include zero rows and rows with 100× the amplitude of the others. We also confirmed that nothing is written after the last row.
- The plan said "rounding differences due to GEMM shapes are possible". On this Mac (Apple10 GPU, macOS 27.0) no difference appeared. We have not confirmed whether other GPU generations match. The unit test's pass condition is not exact matching but staying within BF16 rounding.

## 5. Memory

### 5.1 Peak

M5 default (Attention executed in one go), 2 steps.

| Size and length | Tokens | No split | With split (rows per part) | Difference |
|---|---|---|---|---|
| 512×512, 5 s | 9,895 | 5.12 GiB | 4.49 GiB (1,979) | −0.63 GiB (12%) |
| 960×544, 5 s | 19,293 | 7.04 GiB | 5.81–6.11 GiB (1,930–6,431) | −0.93 to −1.23 GiB (13–17%) |
| 960×544, 15 s | 55,785 | 13.41 GiB | 10.72 GiB (3,985) | −2.69 GiB (20%) |

M1–M4 equivalent (split Attention execution), 2 steps.

| Size and length | Tokens | No split | With split (rows per part) | Difference |
|---|---|---|---|---|
| 960×544, 5 s | 19,293 | 7.81 GiB | 6.89 GiB (3,859) | −0.92 GiB (12%) |
| 960×544, 10 s | 37,539 | 12.28 GiB | 9.88 GiB (3,754) | −2.40 GiB (20%) |
| 960×544, 15 s | 55,785 | not run | 12.94 GiB (3,985) | — |

20 steps (512×512, 5 s, M5 default): 5.45 → 5.27 GiB (3,299 rows × 3).

- The no-split 960×544, 15 s case was 14.23 GiB in the previous investigation. This time it was 13.41 GiB, a 0.8 GiB difference under the same conditions. We do not know the cause (at 19,293 tokens, the previous and current runs agree at 7.04 GiB). The "difference" in the table above is between the pairs run consecutively this time.
- For small sequences the effect is not clear. In 6 pairs at 4,547–5,067 tokens, the difference with and without the split was −0.24 to +0.05 GiB (excluding one pair that overlapped another generation). The no-split peak was 4.43–4.68 GiB depending on configuration, and the difference is about the same as that spread. At this size the peak is determined by fixed portions (weights, AdaLN, delayed release of the text encoder) rather than the FFN intermediate results.

### 5.2 Split width

960×544, 5 s (19,293 tokens), M5 default.

| Specified | Rows per part × parts | Peak | Denoising (2 steps) |
|---|---|---|---|
| None | 19,293×1 | 7.04 GiB | 225 s |
| 8,192 | 6,431×3 | 6.01 GiB | 245 s |
| 4,096 | 3,859×5 | 6.11 GiB | 224 s |
| 2,048 | 1,930×10 | 5.81 GiB | 248 s |

Neither the peak nor the time lines up in order of width. The intermediate results of one part are 84 KiB × rows, which should be 0.52 GiB for 6,431 rows and 0.15 GiB for 1,930 rows, but it did not follow that difference (0.36 GiB). Times are given in Section 7.

**The recommended value is 4,096 rows.** The intermediate results of one part are about 0.33 GiB; going smaller than this does not reduce further because other regions determine the peak. Going larger reduces the effect at around 10,000 tokens.

### 5.3 Formulas

Peaks for 2 steps. With 20 steps the fixed portion increases by about 0.33 GiB (the AdaLN schedule).

| Configuration | No split | With split (4,096 rows) | Basis |
|---|---|---|---|
| M5 default | 3.26 GiB + 207 KiB × token count | 3.15 GiB + 142 KiB × token count | No split: the previous 4 points. With split: the line through the 2 points 9,895 and 55,785; 5.77 against the 5.81–6.11 measured at 19,293 |
| M1–M4 equivalent | 3.08 GiB + 257 KiB × token count | 3.69 GiB + 174 KiB × token count | No split: the line through the 2 points 19,293 and 37,539. With split: the line through the 2 points 19,293 and 55,785; 9.91 against the 9.88 measured at 37,539 |

The fixed portion with the split includes the intermediate results of one part (about 0.3 GiB). A line through only 2 points carries the points' error directly into the slope. The M1–M4 equivalent with the split predicts 12.87 GiB for 55,785 tokens from the 2 points 19,293 and 37,539; the measured value was 12.94 GiB. The no-split line has not been checked beyond 37,539 tokens.

## 6. Why the reduction is smaller than the estimate

### 6.1 MPSGraph keeps holding its temporary area

We recorded the process footprint at 0.1-second intervals. During denoising the value was constant (13.38–13.40 GiB without the split and 10.68–10.71 GiB with it at 960×544, 15 s). It does not rise and fall even though FFN and Attention run alternately per block.

That is, MPSGraph does not release the temporary area used to execute the graph when execution ends; it keeps it for the next execution. What appears in the footprint is closer to "the amount secured so far" than "the maximum needed at one time".

### 6.2 What the split removes and what remains

960×544, 15 s (55,785 tokens), M5 default.

| | No split | With split |
|---|---|---|
| Peak | 13.41 GiB | 10.72 GiB |
| Engine activation region (116.2 KiB × token count) | 6.18 GiB | 6.18 GiB |
| Remainder | 7.23 GiB | 4.54 GiB |
| Of which, after subtracting the fixed portion (about 3.2 GiB from the formula intercept) | about 4.0 GiB (75 KiB/token) | about 1.4 GiB (25 KiB/token) |

The 75 KiB/token without the split is close to the FFN intermediate results (84 KiB). The about 25 KiB/token remaining with the split is one FFN part (0.33 GiB, about 6 KiB/token overall) plus the temporary area that other processing holds inside MPSGraph. We have not identified the breakdown of the latter (whether it is QKV projection, Attention, or output projection).

The previous investigation estimated "about 123 KiB per token once the FFN intermediate results are gone". The measured value is about 142 KiB, and the about 19 KiB difference is this "other".

### 6.3 Why the M1–M4 equivalent configuration is 50 KiB larger

The split Attention execution method makes rearranged copies of Q, K, V arranged in row order (row→head) into head order (head→row), then executes per head group. The copies are a work area allocated by the engine: 14 KiB/token each for Q, K, V and 42 KiB/token for the output (the `buffers q=… out=…` in the run logs). Not all of the output one is used.

The measured slope differences were 257−207 = 50 KiB/token without the split and 174−142 = 32 KiB/token with it. The previous investigation measured only the M5 default method, so it did not count this. **The previous conclusion "on 16GB, 85% is exceeded from about 51,000 tokens" was optimistic for M1–M4** (revised in Section 8).

In the int8 path (M5 fast mode), Q, K, V are written in head order from the start, so there is no such copy.

### 6.4 Runs where the footprint dropped midway

With the M1–M4 equivalent and no split, there were 2 runs where the footprint dropped during denoising.

| Run | Elapsed | Situation |
|---|---|---|
| 19,293 tokens (1st) | 7.81 GiB for about 10 s, then constant at 6.72 GiB | Another generation was running on the same Mac |
| 19,293 tokens (re-measured) | stays at 7.81 GiB | No other generation |
| 37,539 tokens | 12.28 GiB for about 80 s, then constant at 11.44 GiB | No other generation |

All the runs with the split were constant from start to finish (6.89 GiB, 9.88 GiB). It seems that when memory is tight MPSGraph lets go of part of the temporary area it holds, but we have not confirmed it. What decides whether memory is sufficient is the peak, so the tables in Section 5 compare peaks.

## 7. Time

960×544, 5 s (19,293 tokens), 2 steps, M5 default. We ran no split and the 4,096-row split alternately three times each. This was during a period when no other generation was running.

| | 1st | 2nd | 3rd | Average | Peak (all 3) |
|---|---|---|---|---|---|
| No split | 233.8 s | 221.3 s | 222.2 s | 225.8 s | 7.04 GiB |
| With split (3,859 rows × 5) | 226.9 s | 229.7 s | 226.6 s | 227.7 s | 6.12 GiB |

The average difference is +1.9 s (+0.9%), smaller than the spread of the three no-split runs (12.5 s). The time to submit commands (encode) is 0.19–0.25 s, and no increase from the split is visible.

Denoising times of the pairs run consecutively:

| Configuration | No split | With split |
|---|---|---|
| 512×512, 5 s, 20 steps | 936.6 s | 927.0 s |
| 960×544, 15 s, 2 steps | 1,348.9 s | 1,300.2 s |
| M1–M4 equivalent, 960×544, 5 s, 2 steps | 226.7 s | 228.2 s |
| M1–M4 equivalent, 960×544, 10 s, 2 steps | 636.6 s | 599.0 s |
| M1–M4 equivalent, 960×544, 15 s, 2 steps | not run | 1,180.0 s |

- In the table in Section 5.2, 2,048 rows was 248 s and 8,192 rows 245 s. They are longer than the three 4,096-row runs (227–230 s), but each is a single value, and we have not isolated whether the spread is the cause.
- For the M1–M4 equivalent 960×544, 5 s, the first no-split run (534.6 s) overlapped another generation, and the first with-split run (250.7 s) may also have overlapped another session's test, so both entries are re-measured values.
- The peak reproduced to 0.01 GiB under the same conditions (7.04 GiB four times without the split at 19,293 tokens; 6.11–6.12 GiB four times with it). The failure to line up in order of width in Section 5.2 is probably not run-to-run variation but the unit in which MPSGraph secures its temporary area.

## 8. Fit to a 16GB Mac

Values computed from the formulas in Section 5.3 plus the 20-step fixed portion (0.33 GiB). "Percentage" is relative to 16 GiB. The memory plan judges above 85% as "tight" and above 125% as "too large".

| Size | Length | Tokens | M5 default, no split | M5 default, with split | M1–M4 equivalent, no split | M1–M4 equivalent, with split |
|---|---|---|---|---|---|---|
| 512×512 (Medium) | 15 s | 28,607 | 9.2 (58%) | 7.4 (46%) | 10.4 (65%) | 8.8 (55%) |
| 960×544 (Large) | 10 s | 37,539 | 11.0 (69%) | 8.6 (54%) | 12.6 (79%) | 10.2 (64%) |
| 960×544 (Large) | 12 s | 45,359 | 12.6 (78%) | 9.6 (60%) | **14.5 (91%)** | 11.5 (72%) |
| 960×544 (Large) | 13 s | 50,572 | **13.6 (85%)** | 10.3 (65%) | **15.8 (99%)** | 12.4 (78%) |
| 960×544 (Large) | 15 s | 55,785 | **14.6 (91%)** | 11.1 (69%) | **17.1 (107%)** | 13.3 (83%) |
| 768×768 (Large) | 10 s | 42,291 | 11.9 (75%) | 9.2 (58%) | **13.8 (86%)** | 11.0 (69%) |
| 768×768 (Large) | 12 s | 51,101 | **13.7 (86%)** | 10.4 (65%) | **15.9 (100%)** | 12.5 (78%) |
| 768×768 (Large) | 15 s | 62,847 | **16.0 (100%)** | 12.0 (75%) | **18.8 (118%)** | **14.4 (90%)** |

| | Token count reaching 85% (13.6 GiB) | 100% (16 GiB) |
|---|---|---|
| M5 default, no split | about 51,000 | about 63,000 |
| M5 default, with split | about 75,000 (outside the app's range) | about 92,000 |
| M1–M4 equivalent, no split | about 42,000 | about 51,000 |
| M1–M4 equivalent, with split | about 58,000 | about 72,000 (outside the app's range) |

- What a 16GB M1–M4 actually goes through is the "M1–M4 equivalent" column. The "M5 default" column corresponds to choosing SSD streaming on a 16GB M5 (the M5 default is fast mode, which is at most 61%).
- For the M1–M4 equivalent without the split, the range beyond 37,539 tokens is extrapolation. With the split there are measurements up to 55,785 tokens, and the 13.3 GiB for 960×544, 15 s is the measured 2-step 12.94 GiB plus the 20-step fixed portion.
- Using a reference image or reference video increases the token count and the text rows. LoRA adds about 1.3× the file size. Neither is included in the table.
- Generations in this range take several hours (Section 5 of the previous investigation).

## 9. Limitations

- **Not measured on a 16GB Mac.** It is a calculation fitting the requirement measured on a 24GB Mac. We do not know how compression or swapping behaves when memory is short.
- **Not measured on M1–M4 hardware.** "M1–M4 equivalent" is the same path run on M5 with settings switched. If MPSGraph's handling of temporary areas differs by GPU generation or macOS version, the reduction will differ too. We have not confirmed on hardware whether outputs match byte for byte either.
- **It depends on MPSGraph's internal behavior.** That the temporary area is reused across parts is not documented behavior but a result measured on this Mac.
- **Few data points.** Every formula was derived from 2–4 points. There is an example where repeated runs under the same conditions differed by 0.8 GiB (Section 5.1).
- **Mostly 2-step runs.** 20 steps is only one pair at 512×512, 5 s; the rest are calculations adding the fixed-portion difference (0.33 GiB).
- **Combinations not tried:** HyperFlow (out of scope), reference video, lip sync, clip continuation, CCV Attention, still-image model with LoRA (which becomes BF16 SSD streaming).
- **The memory plan is unchanged.** The SSD streaming estimate in `h3_plan.c` is "5.0 GiB + 199.5 KiB × token count" for the split Attention execution (excluding text rows). Compared with the measured M1–M4 equivalent formula (3.4 GiB + 257 KiB × token count at 20 steps), the estimate is smaller for sequences longer than about 29,000 tokens, and at the app maximum it is 17.0 GiB against 18.8 GiB. Against the with-split formula (4.0 GiB + 174 KiB), the estimate is larger over the whole range.

## 10. Basis for a decision

**Comparison with the adoption criteria (Section 7 of the plan):**

| Criterion | Result |
|---|---|
| Reduce the DiT peak by 10% or more, or 0.5 GiB or more, in representative memory-tight cases | Met (12–20%, 0.6–2.7 GiB at 9,895 tokens and above) |
| Time increase of 10% or less for existing working cases | Met (+0.9% in the alternating measurement. Other pairs −6% to +1%) |
| Reverts to the previous path when disabled | Met (when unset, the same function is called once. Confirmed with `make test` and existing outputs) |
| Conditions for deferring: allocation does not decrease, anomalies, row contamination | None apply |

**What is needed to make it the default (1 done, 2 deferred, 3 not done. Section 12.7):**

1. Make the 4,096-row split the default for SSD streaming (allow disabling it with a setting). Since the output does not change, there is no compatibility issue with existing results.
2. Match the coefficients in `h3_plan.c` to the measured values with the split and per Attention method. Currently it underestimates the M1–M4 equivalent without the split by up to 1.9 GiB for long sequences (Section 9). If the split becomes the default, the current estimate becomes safe over the whole range.
3. Confirm output agreement and peak on 16GB M1–M4 hardware.

**What remains after P1:**

| Item | Size (M1–M4 equivalent) | How to reduce |
|---|---|---|
| Engine activation region | 116 KiB/token | P2a/P2b (plan). Of this, the 42 KiB for `qkv` is fully used as the projection destination in the BF16 path |
| Attention rearrangement copies | about 30–50 KiB/token | Write Q, K, V in head order also in the BF16 path. Eliminate the output copy |
| The rest inside MPSGraph | about 25 KiB/token | Start from identifying the breakdown |

On 16GB M1–M4, after P1 the only thing exceeding 85% is 768×768 14–15 seconds. Generating in this range takes several hours.

## 11. Reproduction steps

```bash
P0_SSD=1 P0_OUT=$HOME/H3MacPi-models/diffusers-p1 tools/perf/p0_pair.sh m_960_124 960 544 124 2 H3_DIT_MLP_CHUNK_ROWS=4096
```

To make it M1–M4 equivalent, append `H3_DISABLE_NAX_MLP=1 H3_DISABLE_NAX_LINEAR=1 H3_SDPA_MODE=chunked` (it affects both runs). Records are in `~/H3MacPi-models/diffusers-p1/`: `id_*` and `mlp2048_512` for the agreement checks, `m_960_124*` and `m_960_362` by size, `s20_512` for 20 steps, `m14_*` for M1–M4 equivalent, `t_*` for times, the footprint records `footprint_trace.tsv`, and the scripts run `chain_p1*.sh`.

## 12. Addendum: re-measurement with TensorOps disabled (November 19)

### 12.1 M5 behavior left in the previous emulation

The logs for the "M1–M4 equivalent" in Sections 1–11 show `tensorops=1`. TensorOps was enabled, and only three settings were switched. Reading the code, there are other differences from M1–M4.

| Item | M5 (the previous emulation too) | M1–M4 | Setting to switch |
|---|---|---|---|
| TensorOps kernels | Compiled and used | Not compiled | `H3_NAX=0` |
| Attention | Executed in one go | Executed split | `H3_SDPA_MODE=chunked` (also set in the previous emulation) |
| Denoising sampler | GPU | CPU | `H3_GPU_SAMPLER=0` |
| Transformer weights | Map the file | Read in | `H3_ZERO_COPY_WEIGHTS=0` |
| Video VAE linear layers | int8 | F32 | switched by `H3_NAX=0` |
| LoRA composition | TensorOps | MPSGraph | switched by `H3_NAX=0` |
| Text encoder prefetch | Engine standalone 3 layers, app 1 layer | Engine standalone 2 layers, app 1 layer | The app sets `H3_QWEN_PREFETCH_DEPTH=1` on all models (`H3Engine.swift`). `p0_run.sh` does the same |

The TensorOps kernels for the DiT linear layers are used only at 2,048 rows or fewer (some up to 3,072 rows). At 9,895 tokens and above, where memory was measured, even the M5 default runs on MPSGraph. The command buffer boundaries (30 blocks out of 50) are the same for both.

Below, the following configuration is called "without TensorOps": `H3_NAX=0 H3_SDPA_MODE=chunked H3_GPU_SAMPLER=0 H3_ZERO_COPY_WEIGHTS=0`, with 1-layer prefetch. We confirmed `tensorops=0` in the logs.

In the first re-measurement, we had added `H3_QWEN_PREFETCH_DEPTH=2` (the engine standalone default for M1–M4) to this. Since the app fixes 1 layer, this is wrong as an emulation of the app's M1–M4. With this setting the DiT peak came out about 1.1 GiB larger (8.94→8.02 GiB, 12.72→11.01 GiB). The reason is Section 12.4. The tables below are values re-measured with 1 layer.

### 12.2 Results (T2V, 960×544, 2 steps, split at 4,096 rows or fewer, 1-layer prefetch)

| Item | 5 s, no split | 5 s, with split | 10 s, no split | 10 s, with split | 15 s, with split |
|---|---|---|---|---|---|
| Tokens | 19,293 | 19,293 | 37,539 | 37,539 | 55,785 |
| Output | — | all bytes match | — | all bytes match | — |
| DiT peak (emulation in Sections 1–11) | 7.81 GiB | 6.89 GiB | 12.28 GiB | 9.88 GiB | 12.94 GiB |
| DiT peak (without TensorOps) | 7.84 GiB | 6.92 GiB | 12.29 GiB | 9.91 GiB | 12.29 GiB |
| Video VAE peak (emulation in Sections 1–11) | 4.63 GiB | 4.59 GiB | 4.74 GiB | 4.81 GiB | 5.44 GiB |
| Video VAE peak (without TensorOps) | 10.70 GiB | 10.70 GiB | 11.41 GiB | 11.40 GiB | 12.11 GiB |

- **Output:** With and without the split, all bytes matched also without TensorOps. Together with the 2 pairs at 2-layer prefetch that makes 4 pairs, and together with the 16 pairs in Section 4, 20 pairs.
- **DiT peak:** 5 s and 10 s agree within 0.03 GiB with the emulation in Sections 1–11. The reduction from the split is the same (0.92 GiB, 2.38 GiB). This is because the DiT's own linear layers run on MPSGraph even on M5 at this length (Section 12.1).
- **15 s, with split:** 12.29 GiB, 0.65 GiB lower than the emulation in Sections 1–11 (12.94 GiB). It is about the same variation as the 0.8 GiB difference in repeated runs under the same conditions (Section 5.1), and we do not know which is representative. We do not change the formula in Section 5.3 (which passes through the higher point).
- **Time:** In this measurement the two 5 s runs and the 10 s no-split run overlapped battery operation (low power mode), so times cannot be compared. The 10 s with split on AC power was 584.8 s, and 15 s with split 1,153.3 s, similar to the emulation in Sections 1–11 (599.0 s, 1,180.0 s). The 2-layer prefetch pairs were all on AC power, and denoising was 216.3→221.5 s at 5 s and 589.3→580.0 s at 10 s. The split does not make it slower.

### 12.3 Video VAE decoding

Without TensorOps, the video VAE linear layers go from int8 to F32 (`h3: video VAE block linears: F32`). The peak in the decoding stage rises from about 4.6–5.4 GiB to 10.7–12.1 GiB, and the time for a 5-second video grows from about 105 s to about 335 s. Even at 512×512, 49 frames it is 11.1–11.4 GiB, with little dependence on resolution or length (about 0.7 GiB per 5 seconds at 960×544).

The peak of the whole generation is the larger of DiT and video VAE.

| Length (960×544) | No split | With split | Stage that determines the overall peak |
|---|---|---|---|
| 5 s | 10.70 GiB | 10.70 GiB | Both video VAE |
| 10 s | 12.29 GiB | 11.40 GiB | No split: DiT; with split: video VAE |
| 15 s | not run | 12.29 GiB | DiT (video VAE is 12.11 GiB) |

- On M1–M4, P1 lowers the overall generation peak only in the range where the no-split DiT exceeds the video VAE (about 30,000 tokens and above). The floor it can drop to is the video VAE peak.
- The memory plan (`h3_plan.c`) had no video VAE decoding stage (added in Section 13). Even the logs for this condition displayed "peak is DiT, about 8.7 GiB", but the actual maximum was the video VAE's 10.70 GiB.
- On a 16GB Mac, video VAE decoding alone amounts to 67–76% of installed memory. These are not hardware values.

### 12.4 About 1.1 GiB left after the text encoder

When the number of prefetch layers is changed, the footprint after the text encoder finishes increases by 1.13 GiB for each additional layer and remains until the end of denoising (256×256, 9 frames, value immediately after reading the weights).

| Prefetch | Text encoder peak | Immediately after reading weights | DiT peak |
|---|---|---|---|
| 1 layer (app) | 4.79 GiB | 1.93 GiB | 3.68 GiB |
| 2 layers | 5.53–6.92 | 3.06 | 4.81 |
| 3 layers | 7.24 | 4.19 | 5.94 |
| 4 layers | 9.29 | 5.32 | 7.07 |
| 6 layers | 13.19 | 7.38 | 9.13 |
| 1 layer, `MallocLargeCache=0` | 4.32 | 0.79 | 2.54 |
| 3 layers, `MallocLargeCache=0` | 6.05 | 0.79 | 2.54 |

The cause is that macOS malloc keeps holding freed large blocks.

- Inspecting the process during denoising with `footprint` and `vmmap`, the GPU memory (IOAccelerator) was the same 2.87 GiB for 1-layer and 3-layer prefetch. The entire difference was "Malloc Large": 1.17 GiB (17 regions) for 1 layer and 3.48 GiB (49 regions) for 3 layers. In `vmmap` these appear as "Malloc Large (empty)", i.e. freed, and in-use malloc is only about 40 MB.
- This model's text encoder is GGUF (quantized), and the prefetch thread `malloc`s two buffers per weight, one for reading and one for expanding to BF16, writes them to the GPU buffer, and then `free`s them (`read_weight_bf16`). One layer's worth is about 1.1 GiB. This temporary buffer is lined up for as many layers as are read at the same time.
- malloc keeps freed large blocks for reuse. They stay counted in the process footprint. Stopping this retention with the environment variable `MallocLargeCache=0` eliminated the remainder, giving the same value regardless of prefetch depth. Text encoder time grew from 6.5 s to 7.4 s.
- It is not a leak in the code. The GPU buffers the engine allocated are released per layer.

Effects:

1. **All the DiT peaks in this document include this about 1.1 GiB.** That is because one layer's worth remains even with the app's setting (1-layer prefetch). Of the fixed portion in the formulas in Section 5.3 (3.1–3.7 GiB), about 1.1 GiB is not memory that DiT is using.
2. **We have not confirmed whether this portion is returned automatically when memory runs short.** On the 24GB Mac it remained until denoising ended.
3. **We made the engine return it (Section 12.6).** A non-quantized text encoder (reading directly from the file into GPU buffers) does not have this temporary buffer.
4. Running with the engine standalone defaults (3 layers on M5, 2 on others) leaves an additional 1–2 layers' worth (1.1–2.3 GiB). This does not apply to the app, which fixes 1 layer.

### 12.5 Summary

1. That P1 does not change the output, does not increase time, and lowers the DiT peak is the same without TensorOps. The numbers are also almost the same as Sections 1–11, and the fit in Section 8 (with split, app maximum 14.4 GiB, 90%) is unchanged.
2. On M1–M4, video VAE decoding has a peak of 10.7–12.1 GiB, and P1's effect saturates there. The memory plan does not look at this stage.
3. The DiT peaks included about 1.1 GiB held by malloc. We fixed the engine to return it, and the peak dropped by 1.11 GiB (Section 12.6).

All of these are results of switching settings on M5, not M1–M4 hardware values. MPSGraph behavior per GPU generation, older macOS, and compression/swap on 16GB cannot be reproduced with settings.

Records: `nax1_*` (Section 12.2), `nax0_*` (2-layer prefetch), `attr_*` (isolation by adding settings one at a time), `pf_*` and `mz_*` (Section 12.4), `probe2_pf*` (`footprint` and `vmmap` output), `rel_*`, `scr_*`, `scr2_*` (Section 12.6), `chain_p1g.sh`, `chain_p1h.sh` in `~/H3MacPi-models/diffusers-p1/`.

### 12.6 Fix: returning the text encoder's temporary buffers

**Implementation:** The temporary buffers used when the text encoder reads weights (for reading and for expansion) are taken not from `malloc` but from a dedicated allocation (`h3_memory_scratch`, `mmap`). Freed buffers are reused for the next request of the same size, and returned to the system all at once at the end of the text encoder (`h3_memory_scratch_drain`, `munmap`). `H3_KEEP_FREED_MEMORY=1` reverts to the previous `malloc`. The changes are in `src/core/h3_memory.c`, `.h`, and `read_weight_bf16` in `src/model/h3_text_encoder.c`. A non-quantized text encoder did not use this buffer in the first place, so it is unchanged.

Methods tried and not adopted:

| Method | Result |
|---|---|
| Calling `malloc_zone_pressure_relief` at the end of the stage | No effect (remainder stays at 1.93 GiB) |
| `mmap` on each use and `munmap` on each free | The remainder disappears, but the text encoder grew from 6.7 s to 8.5 s (average of 3) |
| Reuse within the stage and return at the end (adopted) | The remainder disappears and time is unchanged (6.83 s vs 6.86 s before; average of 3) |

**Results (with the fix / `H3_KEEP_FREED_MEMORY=1`):**

| Condition | DiT peak (previous) | DiT peak (after fix) | Output |
|---|---|---|---|
| int8 path (M5 default), 512×512, 49 frames | 2.95 GiB | 1.84 GiB | All bytes match |
| SSD streaming, 960×544, 5 s (19,293 tokens) | 7.04 GiB | 5.93 GiB | All bytes match |
| Same, split at 4,096 rows or fewer | 6.11–6.12 GiB | 5.01 GiB | — |
| Without TensorOps, same, with split | 6.92 GiB | 5.80 GiB | — |
| SSD streaming, 256×256, 9 frames, 3-layer prefetch | 5.94 GiB | 2.56 GiB | — |

- The reduction is 1.11–1.12 GiB and does not depend on sequence length. It drops by the same amount not only for SSD streaming but also for the int8 path.
- The peak of the text encoder stage (about 4.8 GiB) is unchanged. That is because within the stage it holds the same amount of buffers as before.
- Denoising time is unchanged (234.2 s and 234.9 s).
- Combined with the P1 split, SSD streaming 960×544, 5 s goes from 7.04→5.01 GiB.
- `make test` passed (exit code 0).

**Reading of the 16GB fit (Section 8):** The fixed portion of the formula drops by 1.11 GiB. With split, the app maximum (768×768, 15 s) goes 14.4→13.3 GiB (83%); without split, 18.8→17.7 GiB (111%). These are calculations based on the measurement at 19,293 tokens; we have not measured long sequences. The video VAE decoding peak (about 11 GiB without TensorOps) is unchanged.

What we have not confirmed: the effect on the still-image model (which goes through the same text encoder reading), ComfyUI's int8 text encoder (it has the same fix but has not been run), running from the app, and M1–M4 hardware. There are other `malloc` temporary buffers in weight loading (`h3_weights.c`). Since the `MallocLargeCache=0` value (0.79 GiB) and the after-fix value (0.81 GiB) are almost the same, the remainder is small.

### 12.7 Making the split the default (November 19)

**Change:** On paths that use the fused BF16 FFN (SSD streaming; the default on M1–M4), when `H3_DIT_MLP_CHUNK_ROWS` is unset, execute split at 4,096 rows or fewer. `H3_DIT_MLP_CHUNK_ROWS=0` returns to all rows in one go. Sequences of 4,096 rows or fewer become one part, which is the same call as before. The int8, TensorOps, non-fused, and HyperFlow paths are unchanged. The part-count display appears only when `H3_PROFILE` is set or the setting is specified explicitly.

**Confirmation (default / `H3_DIT_MLP_CHUNK_ROWS=0`):**

| Condition | Split | DiT peak (default) | DiT peak (0) | Output |
|---|---|---|---|---|
| int8 path (M5 default), 512×512, 49 frames | out of scope | 1.84 GiB | 1.84 GiB | All bytes match |
| SSD streaming, 512×512, 49 frames (4,547 tokens) | 2,274 rows × 2 | 3.38 GiB | 3.39 GiB | All bytes match |
| SSD streaming, 960×544, 5 s (19,293 tokens) | 3,859 rows × 5 | 5.01 GiB | 5.93 GiB | All bytes match |
| Without TensorOps, 512×512, 49 frames | 2,274 rows × 2 | 3.63 GiB | 3.62 GiB | All bytes match |

- Denoising times were 227.3 s and 221.8 s at 960×544, 5 s (one each). They are within the spread of the alternating measurement in Section 7 (+0.9%).
- `make test` passed (exit code 0).
- Together with the fix in Section 12.6, the SSD streaming 960×544, 5 s DiT peak went from 7.04 GiB before this work to 5.01 GiB.

**Memory plan (`h3_plan.c`):** The coefficients are unchanged. With the split made the default and the fix in Section 12.6, every run measured with the default settings comes in below the estimate (for the split Attention execution, against the estimate 5.0 GiB + 199.5 KiB × token count, the measurement is about 2.9 GiB + 174 KiB in 20-step terms). Lowering the estimate to the measured value would widen the range the app allows on a 16GB Mac, but the basis is only emulation on M5, so we left it. The new measured values are noted in comments in `h3_plan.c`. With `H3_DIT_MLP_CHUNK_ROWS=0`, the measurement exceeds the estimate by up to 0.8 GiB for sequences longer than about 49,000 tokens.

Remaining: confirmation on 16GB Macs and M1–M4 hardware, and the decision on whether to bring the estimate closer to measurement. Adding the video VAE decoding stage to the memory plan was done in Section 13.

Records: `def_*`, `chain_p1k.sh` in `~/H3MacPi-models/diffusers-p1/`.

## 13. Adding the video VAE decoding stage to the memory plan (November 19)

A change separate from P1. It fixes the point found in Section 12.3 that "the plan has no video VAE decoding, and without TensorOps the actual maximum is there".

### 13.1 What decoding holds

Confirmed in the code (`h3_video_vae.c`, `h3.c`).

- It starts after DiT is freed. With all 36 blocks' weights still loaded, it decodes 256-pixel-square, 17-frame tiles one at a time. Since the tile size is fixed, activation memory does not depend on resolution.
- The weights are int8 (about 2.7 GiB) on GPUs with TensorOps (M5) and F32 (about 9.7 GiB) on GPUs without.
- On the path the app and CLI take (the setting that does not keep the decoder between generations), decoded frames are held for the whole video as F32 RGB (12 bytes per pixel) and written out at the end.
- At the end of loading there is a temporary rise.

Run with the footprint sampled every 0.15 s (512×512, 49 frames):

| Linear layers | End of loading | During decoding |
|---|---|---|
| F32 (without TensorOps) | 10.88 GiB | 9.55 → 9.84 GiB |
| int8 | 4.58 GiB | 2.89 → 3.20 GiB |

### 13.2 Past records

We picked the peak of this stage from the 250 logs left by P0 and P1.

| Linear layers | Condition | Count | Peak |
|---|---|---|---|
| int8 | 256×256, 9 frames | 33 | 2.31–2.48 GiB |
| int8 | 512×512, 49 frames | 63 | 3.24–4.69 GiB (4.99–5.13 for the 4 runs with the resident DiT method and HyperFlow) |
| int8 | 512×512, 124 frames | 84 | 3.84–4.68 GiB |
| int8 | 512×512, 243 frames | 5 | 4.44–4.53 GiB |
| int8 | 768×448, 124 frames | 6 | 4.38–4.52 GiB |
| int8 | 768×768, 124 frames | 7 | 4.10–4.70 GiB |
| int8 | 960×544, 124 frames | 23 | 4.05–4.87 GiB |
| int8 | 960×544, 243 frames | 3 | 4.74–4.81 GiB |
| int8 | 960×544, 362 frames | 9 | 5.28–5.44 GiB |
| F32 | 512×512, 49 frames | 7 | 10.88–11.76 GiB |
| F32 | 960×544, 124 frames | 5 | 10.70–11.09 GiB |
| F32 | 960×544, 243 frames | 4 | 11.40–11.43 GiB |
| F32 | 960×544, 362 frames | 1 | 12.11 GiB |

In short videos the temporary load peak becomes the peak; in long videos "weights + 1 tile + frames" exceeds it. At 960×544, the portion excluding frames was 3.3–3.4 GiB for int8 and 10.0 GiB for F32.

### 13.3 Formulas

Stage estimate = max (load peak, retained portion + 12 bytes × pixel count × frame count)

| Linear layers | Load peak | Retained portion |
|---|---|---|
| int8 | 5.2 GiB | 3.6 GiB |
| F32 | 12.0 GiB | 10.4 GiB |

Which linear layers are used is decided by the same conditions as `h3_video_vae.c` (on a GPU with TensorOps, and neither `H3_NAX=0` nor `H3_VAE_INT8=0`). As with other stages, we rounded up so that all measured runs come in below the estimate.

| Condition | Estimate | Measured maximum |
|---|---|---|
| int8, 512×512, 49 frames | 5.2 GiB | 4.69 GiB (resident/HyperFlow 5.13) |
| int8, 960×544, 243 frames | 5.2 GiB | 4.81 GiB |
| int8, 960×544, 362 frames | 5.7 GiB | 5.44 GiB |
| int8, 768×768, 362 frames (app maximum) | 6.0 GiB | not measured |
| F32, 512×512, 49 frames | 12.0 GiB | 11.76 GiB |
| F32, 960×544, 243 frames | 12.0 GiB | 11.43 GiB |
| F32, 960×544, 362 frames | 12.5 GiB | 12.11 GiB |
| F32, 768×768, 362 frames (app maximum) | 12.8 GiB | not measured |

Other paths:

- With the setting that keeps the decoder between generations (`H3_CACHE_DECODER`; the app does not use it) and the setting that decodes intermediates during denoising (`preview_denoise`; neither the app nor the CLI uses it), frames are passed one chunk at a time, so only 22 frames are counted.
- With `preview_denoise`, the decoder is loaded before denoising, so its weights (2.7 GiB for int8, 9.7 GiB for F32) are added to the DiT stage. This is a calculation from the code, not measured.

### 13.4 Changes in plan display and judgment

| Configuration | Condition | Before | After | Measured maximum |
|---|---|---|---|---|
| SSD streaming, without TensorOps | 512×512, 49 frames | 5.9 GiB (DiT) | 12.0 GiB (video decoder) | 10.99 GiB (video VAE) |
| SSD streaming (M5) | Same | 4.9 GiB (DiT) | 5.2 GiB (video decoder) | 4.82 GiB (text encoder. Video VAE is 4.54) |
| int8 cache (M5 default) | Same | 4.8 GiB (text encoder) | 5.2 GiB (video decoder) | 4.84 GiB (text encoder. Video VAE is 4.50) |

- **24GB M5:** The peak displayed for small generations rises by about 0.3–0.4 GiB. The judgment does not change.
- **16GB M1–M4:** The video decoder is 12.0–12.8 GiB, 75–80% of installed memory. It is below the "no headroom" threshold (85%, 13.6 GiB), so the judgment does not change. The peak displayed for small generations goes from about 5.9 GiB to 12.0 GiB.
- **8GB M1–M4:** 12.0 GiB is 150% of installed memory, exceeding the "too large" threshold (125%, 10 GiB). **Regardless of video size, it now refuses before starting generation** (previously it went through). The message says "The video decoder would need about 12.0 GiB. It is the same for any video size", and does not suggest lowering resolution or length. `H3_PREFLIGHT=0` skips the plan check itself.

Refusing on 8GB is the result of applying the rule the plan already has (above 125% there is a risk of exhausting swap) as is. We have not confirmed what actually happens on an 8GB Mac.

### 13.5 Verification

- Plan tests (`h3_plan_tests`): 41 items passed. For the video decoder, we added that the estimate exceeds the measured values, that int8 is less than half of F32, that frames are counted, and that 16GB passes and 8GB refuses.
- `make test`: passed (exit code 0).
- Runs: with the 3 runs above, we compared the plan display and the measurements.
- Swift side: since an item (`video_decoder_bytes`) was added to `h3_plan`, we rebuilt the library with `make libh3.a`, then built `H3MacPiSpike`, and confirmed that a video decoder row appears in the plan display. **Building only the Swift side without rebuilding the library misaligns the struct and corrupts the plan values** (this actually happened during verification).

### 13.6 Not confirmed

- The app itself (`H3MacPi`) was neither built nor run at this point. We did it in Section 14 and found and fixed a bug where the video decoder stage entered the still-image plan.
- M1–M4 hardware and 16GB/8GB Macs. The F32 values are an emulation with TensorOps turned off on M5.
- 768×768, 15 s, and lengths beyond 362 frames.
- Only one F32 run at 362 frames was measured.
- The portion where a decoder retained from the previous generation overlaps the first half of the next generation (`H3_CACHE_DECODER`; the app does not use it) is not counted.
- In the 3 runs this time, the text encoder measurement (4.82–4.84 GiB) exceeded the estimate (4.8 GiB) by 0.02–0.04 GiB. This is a pre-existing difference; we did not change it this time.

Why this stage is heavy on M1–M4 is that the weights stay in F32 (9.7 GiB). Converting the weights to BF16 is expected to halve it, but we have not tried it.

Records: `vae_*` (footprint sampling), `plan_*`, `chain_p1l.sh`, `chain_p1m.sh`, and `make_test_l.log` in `~/H3MacPi-models/diffusers-p1/`.

## 14. Verification in the app itself (November 19)

We ran the app itself (`H3MacPi` release build, with CCV, unsigned) with an engine that includes Section 12.6 (temporary buffers), Section 12.7 (split default), and Section 13 (video decoder stage).

### 14.1 Method

We ran it detached from the installed app (the same way as `tools/image_phase1/roundtrip_check.py`).

- Copy the binary under the name `H3MacPiDevCheck` and launch with `CFFIXED_USER_HOME` pointed at a working folder. Application Support, projects, and settings go to the working folder side and do not touch those of the installed app. The settings area (`H3MacPiDevCheck`) is deleted before and after launch.
- Enable the local API in settings, and register the model, generate, and fetch results via the API.
- Register the model by path to the folder the installed app has, and make it read-only. The int8 cache was a symbolic link to existing files (not rebuilt).
- Enable engine logging (`H3_MEMORY_TRACE`, `H3_PROFILE`) via environment variables. The last run was without environment variables.
- "Previous" means launching with `H3_DIT_MLP_CHUNK_ROWS=0` and `H3_KEEP_FREED_MEMORY=1`.

### 14.2 Video (512×512, 2 s = 56 frames, 4 steps, seed 7, T2V)

| Run | FFN split | Text encoder | Denoising | Video VAE | Plan display |
|---|---|---|---|---|---|
| SSD streaming, default | 2,274 rows × 2 | 4.90 GiB | 3.49 GiB | 4.52 GiB | 5.2 GiB (video decoder) |
| SSD streaming, previous | one | 4.83 GiB | 4.59 GiB | 4.42 GiB | Same |
| int8 cache, default | out of scope | 4.90 GiB | 1.94 GiB | 4.30 GiB | 5.2 GiB (video decoder) |
| int8 cache, previous | out of scope | 4.79 GiB | 3.06 GiB | 4.31 GiB | Same |

- **Output:** The latents (`.h3lt`) saved in the project matched all bytes across the three SSD streaming runs (default, previous, no env vars) and one run of the fixed build. The int8 cache also matched all bytes between default and previous. The MP4 files differ as files due to write timestamps etc., but the decoded video and audio matched.
- **Memory:** The denoising stage dropped from 4.59→3.49 GiB for SSD streaming and 3.06→1.94 GiB for the int8 cache.
- The text encoder stage was 0.07–0.11 GiB higher in the default (3 default runs 4.89–4.90, 2 previous runs 4.79–4.83). For videos of this size the text encoder is the overall process maximum, so the overall peak does not drop. The effect appears in long videos where the DiT stage is the maximum.
- The app process is about 0.05 GiB higher overall than the CLI. The text encoder measurement (4.9 GiB) exceeds the plan estimate (4.8 GiB) by 0.1 GiB.
- Elapsed times were 115–120 s for SSD streaming and 91 s for the int8 cache (including model loading, one each).

### 14.3 Still images (P-H3-Image, seed 7)

| Run | DiT sequence | FFN split | Output |
|---|---|---|---|
| 512×512, default / `H3_KEEP_FREED_MEMORY=1` | 271 | one | latent matches all bytes, PNG pixels match |
| 1024×1024, default / previous | 1,039 | one | Same as above |
| 2048×2048, default / previous | 4,111 | 2,056 rows × 2 / one | latent matches all bytes |

- The still-image model also goes through the fused BF16 FFN (same on M5). The split applies at sizes above 4,096 tokens (2048×2048 and above). P1 verification had been video only, so this was the first time we confirmed the conditions under which the split applies to still images.
- The 2048×2048 DiT time was 164.5 s for the default and 158.6 s for the previous (one each; we do not know whether the difference is due to the split).
- Still-image runs do not emit per-stage memory records. We did not compare memory.

### 14.4 Bug found and fixed

**The still-image plan included the video decoder stage (12.0 GiB).** The still-image plan (`h3_image.c`) uses the same calculation as video (`h3_plan_compute`), and the change in Section 13 added the stage even for still images, which have no video to decode. The log showed "peak about 12.0 GiB in the video decoder". On 24GB the judgment does not change, but the "estimated memory required" shown on the edit (with reference image) screen became 12.0 GB, and on an 8GB Mac it would have refused even still images.

Fix: when there is no video to decode (frame count 0), do not create the video decoder stage. We added an item to the plan tests (42 items). After the fix it returned to "peak about 4.8 GiB in the text encoder". `make test` passed (exit code 0).

### 14.5 What we confirmed in the code (app display when refusing on 8GB M1–M4)

There is no hardware, so we checked by reading the code.

- The app shows the plan on screen only for generation using a reference image (excluding joined generation). For others (T2V, first/last image), the engine checks the plan at the start of generation. When refusing, the engine's English message ("The video decoder would need about 12.0 GiB…") appears as an error.
- For generation using a reference image, the app's own text "This size cannot be generated with this Mac's memory. Shorten the reference video or lower the size or seconds" appears. When the video decoder is the cause, lowering size or seconds will not help, so this guidance does not fit. We did not change the text.

### 14.6 Not confirmed

- Screen operations and display (everything was driven via the API).
- Generation using a reference image (Ref2VA), first/last image, LoRA, fast/fastest speed modes, fast mode (CCV), joined generation, upscaling. Agreement with and without the split has been confirmed in the CLI for reference image, LoRA, token reduction, and core reuse (Section 3).
- Long videos and large sizes. In the app only 512×512, 2 s.
- Creating the int8 cache (we used existing files).
- A signed app and a launch that inherits the installed app's settings.
- M1–M4 hardware and 16GB/8GB Macs.

Records: `driver.py` (launch and generation), `chain_app.sh`, `chain_app2.sh`, `runs/` (logs and results of each run), `home/` (the detached home. Projects and latents) in `~/H3MacPi-models/appcheck/`. `make_test_m.log` is in `~/H3MacPi-models/diffusers-p1/`.
