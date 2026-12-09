# Confirming the need for P1 and P2: SSD streaming path memory and a 16GB Mac

English | [简体中文](DIFFUSERS_P1_NEED.zh-Hans.md) | [繁體中文](DIFFUSERS_P1_NEED.zh-HK.md)

Measured: November 18, 2026  
Scope: Section 1, priority 3 "P1/P2: confirm the need in configurations where memory is actually tight before starting" of `DIFFUSERS_H3_ADOPTION_PLAN.md`  
Branch: `diffusers-p0`

P1 (FFN token splitting) and P2 (Attention splitting) are measures that reduce memory. With the app settings on an M5 24GB, DiT memory was not a constraint (`DIFFUSERS_BASELINE.md`). Here we checked whether memory actually becomes tight in the two remaining configurations: a 16GB Mac, and the SSD streaming (BF16) path that M1–M4 use by default.

All measurements were made on a single M5 with 24GB. We did not measure on a 16GB Mac or on M1–M4 hardware (Section 6).

**Addendum (November 19, 2026):** The formula in this document (about 3.6 GiB + 207 KiB × token count) is a value measured with the M5 default method (Attention executed in one go). When we implemented P1 and re-measured, with the method M1–M4 use (split Attention execution) it became about 257 KiB per token. On a 16GB Mac, 85% is exceeded not "from about 51,000 tokens" as below but from about 42,000 tokens, and the app maximum is calculated to be 18.8 GiB rather than 16.0 GiB. P1's effect was also 54–83 KiB rather than the paper 84 KiB/token. The revised values are in `DIFFUSERS_FFN_SPLIT.md` (Sections 5 and 8). The body below is left as it was at the time.

## 1. Conclusion

1. **The DiT peak of the SSD streaming path is about 3.6 GiB + 207 KiB × token count (20 steps).** It is about 1.8× larger per token than the int8 cache path (about 2.8 GiB + 116 KiB × token count). We measured up to 56,000 tokens (960×544, 15 seconds).

2. **Most of the difference is the FFN intermediate results.** The activation region the engine allocates is the same 116 KiB/token on both paths. In SSD streaming, the FFN (FC1→SwiGLU→FC2) is executed in a single MPSGraph graph, and its internal temporary area occupies about 90 KiB/token. It is close to the 84 KiB total of the FC1 output (56 KiB) and the activation result (28 KiB).

3. **Using SSD streaming on a 16GB Mac makes memory tight for the app's "Large" size long videos.** It exceeds 85% of installed memory (the boundary at which the memory plan judges "tight", 13.6 GiB) from about 51,000 tokens, which corresponds to 768×768 12 seconds and above and 960×544 13 seconds and above. At the app maximum (768×768, 15 seconds, about 63,000 tokens) it is 16.0 GiB, equal to installed memory. Sizes "Medium" and below are 58% or less even at 15 seconds.

4. **On a 16GB M5 (int8 cache path), the entire range selectable in the app stays at 61% or less.** On this path P1/P2 are not needed.

5. **P1 has a large effect if limited to the SSD streaming path.** If the FFN intermediate results (84 KiB/token) can be made proportional to the token split width, it becomes about 123 KiB per token, and even the app maximum fits in 11.0 GiB (69% of 16GB) by calculation. This is 4× the effect of P1 on the int8 path (21 KiB/token). This is a paper calculation, not something implemented and measured.

6. **However, the range where memory becomes tight also takes a long time.** SSD streaming denoising on M5 takes about 11 minutes per step at 56,000 tokens, and about 3.6 hours for 20 steps. M1–M4 are slower than this (no measurements). With 4-step or 8-step LoRA, the same range takes around 1 hour.

7. **P2 (Attention splitting) cannot be shown to be necessary from this result.** In the per-token breakdown after P1, Q, K, V and `qkv` occupy 84 KiB, but even the app maximum is expected to stay below 85%, so there is no situation where additional reduction is needed.

8. **The SSD streaming coefficients in the memory plan (`h3_plan.c`) match the measurements.** The estimate is 0.0–0.4 GiB larger than the measurements, and no change is needed.

## 2. Measurement conditions

| Item | Content |
|---|---|
| Machine | MacBook Pro (Apple M5, 24GB), macOS 27.0, AC power |
| Model | "MiniMax-H3 GGUF" already imported into the app |
| Run | `P0_SSD=1` in `tools/perf/p0_run.sh` (the same setting as the app's "Low memory (SSD streaming)": no int8 cache, `ssd_streaming`) |
| Approximations | None. T2V, 2 steps |
| Memory | Maximum process footprint (`H3_MEMORY_TRACE`) |

**Correspondence with the M1–M4 path:** In SSD streaming, even on M5 the MLP and linear operations go through MPSGraph (neither TensorOps kernels nor int8 kernels are used). Adding settings that turn off M5-only operations (`H3_DISABLE_NAX_MLP=1` and `H3_DISABLE_NAX_LINEAR=1`) did not change memory, activation region, or time (at 512×512, 5 s, peaks were 5.20 GiB and 5.13 GiB, denoising 84.7 s and 87.9 s). Therefore, for memory we treat this Mac's measurements as values for the M1–M4 path. Since the Attention execution method can differ by GPU generation, we have not confirmed the difference for that.

## 3. Results

### 3.1 Token count and peak

| Size and length | Tokens | DiT peak | Activation region | Memory plan estimate | Denoising (2 steps) |
|---|---|---|---|---|---|
| 512×512, 5 s | 9,895 | 5.20 GiB | 1.10 GiB | 5.9 GiB | 85 s |
| 960×544, 5 s | 19,293 | 7.04 GiB | 2.14 GiB | 7.7 GiB | 226 s |
| 960×544, 10 s | 37,539 | 10.77 GiB | 4.16 GiB | 11.1 GiB | 640 s |
| 960×544, 15 s | 55,785 | 14.23 GiB | 6.18 GiB | 14.6 GiB | 1,295 s |

- The fit to the 4 points is **3.26 GiB + 207.2 KiB × token count**, and the difference from each point is within 0.1 GiB.
- With 20 steps the fixed portion increases by about 0.33 GiB (the AdaLN schedule is proportional to the step count. `DIFFUSERS_BASELINE.md` Section 4). The 20-step formula becomes **about 3.6 GiB + 207 KiB × token count**.
- Comparing with the memory plan estimate (fixed 4.0 GiB, 199.5 KiB/token) plus a 0.33 GiB correction, the difference is 0.0–0.4 GiB, with the estimate on the larger side.
- After the 15-second run, swap usage increased by about 0.5 GiB (3.1 → 3.6 GiB). Even on a 24GB Mac, headroom is small at this size.

### 3.2 Other stages

| Stage | 512×512, 5 s | 960×544, 5 s | 960×544, 10 s | 960×544, 15 s |
|---|---|---|---|---|
| Text encoder | 4.77 GiB | 4.77 GiB | 4.77 GiB | 4.68 GiB |
| DiT denoising | 5.20 GiB | 7.04 GiB | 10.77 GiB | 14.23 GiB |
| Video VAE decoding | 4.53 GiB | 4.66 GiB | 4.77 GiB | 5.31 GiB |

The peak of the whole process is DiT at every size.

### 3.3 Per-token breakdown

| Category | KiB/token | Content |
|---|---|---|
| Engine activation region | 116.2 | `hidden`, `mod_attention`, `attention_output` (10.5 each), `qkv` (42.0), `query`, `key`, `value` (14.0 each) |
| Other | about 91 | Region not allocated by the engine. Inside MPSGraph |
| Total | about 207 | |

We confirmed that "Other" is the FFN intermediate results with the following run. With the setting that turns off fusion (`H3_DISABLE_FUSED_MLP=1`), the FC1 output (56 KiB) and the activation result (28 KiB) are placed in engine-side regions. At 512×512, 5 s, the activation region increased from 116.2 to 200.2 KiB/token, but the overall peak was almost the same (5.20 GiB and 5.51 GiB), and the portion outside the engine decreased by 0.48 GiB (2.23 → 1.75 GiB). That is, in the fused execution, the same amount of intermediate results is inside MPSGraph.

The internal area of Attention fits within the split execution budget (1 GiB) and does not scale with token count.

## 4. Conditions where a 16GB Mac becomes tight

Calculated values for the 20-step peak. "Percentage" is relative to 16 GiB. The memory plan judges above 85% as "tight" and above 125% as "too large".

| Size | Length | Tokens | SSD streaming | int8 cache | SSD streaming + P1 (paper) |
|---|---|---|---|---|---|
| 512×512 (Medium) | 15 s | 28,607 | 9.2 GiB (58%) | 6.0 GiB (37%) | 6.9 GiB (43%) |
| 672×384 (Medium) | 15 s | 28,179 | 9.2 GiB (57%) | 5.9 GiB (37%) | 6.9 GiB (43%) |
| 960×544 (Large) | 10 s | 37,539 | 11.0 GiB (69%) | 6.9 GiB (43%) | 8.0 GiB (50%) |
| 960×544 (Large) | 12 s | 45,359 | 12.6 GiB (78%) | 7.8 GiB (49%) | 8.9 GiB (56%) |
| 960×544 (Large) | 13 s | 50,572 | **13.6 GiB (85%)** | 8.4 GiB (52%) | 9.5 GiB (60%) |
| 960×544 (Large) | 15 s | 55,785 | **14.6 GiB (91%)** | 9.0 GiB (56%) | 10.1 GiB (63%) |
| 768×768 (Large) | 10 s | 42,291 | 11.9 GiB (75%) | 7.5 GiB (47%) | 8.6 GiB (53%) |
| 768×768 (Large) | 12 s | 51,101 | **13.7 GiB (86%)** | 8.5 GiB (53%) | 9.6 GiB (60%) |
| 768×768 (Large) | 15 s | 62,847 | **16.0 GiB (100%)** | 9.8 GiB (61%) | 11.0 GiB (69%) |

- Token counts were obtained from a formula fitting the 6 measured values (9,895, 12,855, 19,293, 21,735, 37,539, 55,785). T2V, with short prompts.
- The int8 cache column uses the formula in `DIFFUSERS_BASELINE.md` (2.78 GiB + 116.4 KiB × token count, after P0b).
- "SSD streaming + P1" assumes the FFN intermediate results of 84 KiB/token disappear (about 3.6 GiB + 123 KiB × token count). The dedicated area for the split width (about 0.3 GiB at 4,096 tokens) is not included.
- The token counts reaching 85% are about 51,000 for SSD streaming, about 63,000 for 100%, and about 83,000 for 125%. Within the range selectable in the app (custom sizes up to 600,000 pixels, up to 15 seconds) there is no condition exceeding 125%.
- Using a reference image or reference video increases the token count and the text rows. That portion is not included in the table above.

## 5. Time

SSD streaming denoising (M5, no approximations).

| Tokens | 1 step | 20 steps | 8 steps |
|---|---|---|---|
| 9,895 | 42 s | 14 min | 6 min |
| 19,293 | 113 s | 38 min | 15 min |
| 37,539 | 320 s | 1.8 hours | 43 min |
| 55,785 | 648 s | 3.6 hours | 1.4 hours |

- The 20-step and 8-step values are the 1-step value multiplied by the number of steps.
- The range that becomes tight on 16GB (51,000 tokens and above) takes 3 hours or more for 20 steps even on M5. We have not measured M1–M4 speeds.
- The app shows a warning when SSD streaming is used with a size larger than 512×512 and 10 seconds or more (`isHeavySsdStreamingConfig`). The range that becomes tight is included in this warning range.

## 6. Limitations

- **Not measured on a 16GB Mac.** It is a calculation applying the requirement measured on a 24GB Mac to 16GB. We do not know how compression or swapping behaves when memory is short, or how speed degrades.
- **Not measured on M1–M4.** Memory is a value measured on M5 on the same path, and speed is unknown. We also have not confirmed the difference when the Attention execution method changes by GPU generation.
- **2-step runs.** The 20-step values were obtained by adding the fixed-portion difference (0.33 GiB) measured on the int8 path. SSD streaming with 20 steps was not run.
- **T2V only.** We did not measure with references, LoRA, token reduction, or core reuse (which adds 21 KiB/token).
- **P1's effect is a paper calculation.** We confirmed that the FFN intermediate results are inside MPSGraph, but how much they actually decrease when executed in row ranges needs to be implemented and measured.

## 7. Basis for a decision

| Configuration | Range where memory becomes tight | P1's effect | Need for P2 |
|---|---|---|---|
| M5 24GB (int8 cache) | Not within the app's range | 21 KiB/token. No situation where it is noticeable | None |
| M5 16GB (int8 cache) | Not within the app's range (61% at maximum) | Same as above | None |
| M1–M4 16GB (SSD streaming) | "Large" size 12–13 seconds and above | About 84 KiB/token (paper). At the app maximum 16.0 → 11.0 GiB | Not expected after P1 |
| M1–M4 24GB or more (SSD streaming) | Not within the app's range (16.0 GiB at maximum, 67% of 24GB) | Only increases headroom | None |

- If starting P1, the target is not the int8 path but the SSD streaming (BF16/MPSGraph) path. The plan's P1 says "start with the int8 path", but this result reverses the order.
- P1 for the SSD streaming path can be implemented and measured on this Mac (the same path runs). Confirmation on 16GB hardware is needed separately.
- The effect appears only when generating "Large" size 12 seconds or more on a 16GB M1–M4. That range takes several hours to generate.

## 8. Reproduction steps

```bash
P0_SSD=1 tools/perf/p0_run.sh ssd_960_362 960 544 362 2
```

To turn off M5-only operations, append `H3_DISABLE_NAX_MLP=1 H3_DISABLE_NAX_LINEAR=1`; to turn off FFN fusion, append `H3_DISABLE_FUSED_MLP=1`. Records are in `~/H3MacPi-models/diffusers-p0/`: `ssd_m5_512`, `ssd_mps_512`, `ssd_unfused_512`, `ssd_960_124`, `ssd_960_243`, `ssd_960_362`.
