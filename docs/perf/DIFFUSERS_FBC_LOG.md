# Diffusers adoption plan P4: the prospects for adaptive reuse (log without skipping)

English | [简体中文](DIFFUSERS_FBC_LOG.zh-Hans.md) | [繁體中文](DIFFUSERS_FBC_LOG.zh-HK.md)

Date measured: November 17, 2026  
Scope: P4 "checks before starting" in `DIFFUSERS_H3_ADOPTION_PLAN.md`  
Branch: `diffusers-p0`

Before building FirstBlockCache-style reuse (FBC below), a diagnostic that only records its decision metric was added, and on the usual H3 int8 path it was investigated "how many steps become eligible for reuse at each threshold" and "how much error remains when reuse is applied". Reuse itself has not been implemented.

## 1. Conclusions

1. **At the upstream threshold of 0.05, not a single step is reused in 20 steps.** Even with 30 steps it happens only twice. This matched the upstream record (0 skips on the int8+SDPA trajectory).
2. **Raising the threshold makes reuse happen, but the error is no different from fixed-interval core reuse.** When the same number of reuses is used, the mean error differed by at most 0.03 between FBC and fixed intervals. The maximum error is often smaller with FBC (e.g., 20 steps with 14 reuses: 0.63 and 0.72).
3. **The metric does not predict the error.** Between adjacent steps, the rank correlation between the metric (the change in the first block's residual) and the error from reusing the remaining blocks was 0.09–0.11. The metric is smallest in the middle, but the error is large at the start and falls towards the end.
4. **There is almost no advantage in computing the first block every step.** The first block's residual is about 1/3,000 the size of the remaining 49 blocks' residual. The error from reusing the rest was the same to three decimal places as reusing the whole core (the existing core reuse).
5. **Recommendation: do not implement FBC in the form given in the plan.** The prospects of showing an advantage over the existing core reuse are slim, and it adds a GPU→CPU read-back every step and the first block's computation. As a measure to reduce time, the idea of changing "which steps recompute the core" from fixed intervals is cheaper to try (section 5).

This conclusion is based on the error in the intermediate representation (`hidden`). It does not compare the image quality of the output (section 6).

## 2. Method

### 2.1 Diagnostic

`H3_DIT_FBC_LOG=<file>` (`src/model/h3_dit_fbc_log.c`). At each step it reads `hidden` back three times: before the first block, after the first block, and after the last block. At the end of generation it writes the values for all step pairs, tab-separated. The generation computation is unchanged.

For step t and an earlier step s, let R be the first block's residual (after the first block − before it), T the residual of the remaining blocks, and C = R + T the residual of the whole core.

| Name | Formula | Meaning |
|---|---|---|
| head (metric) | mean\|R_t − R_s\| ÷ mean\|R_s\| | The FBC decision value. If this is at or below the threshold, the remaining blocks are reused. s is the last step that was fully computed |
| tail (error) | mean\|T_t − T_s\| ÷ mean\|C_t\| | The relative error remaining in step t's core residual when the remaining blocks are reused from s |
| core (error) | mean\|C_t − C_s\| ÷ mean\|C_t\| | The relative error when the whole core is reused from s (the existing core reuse) |

The metric's formula is the same as `_should_compute_remaining_blocks` in Diffusers' `hooks/first_block_cache.py` (the local checkout `43e3002`) used upstream. Each value is reported for all rows and separately for text rows, reference rows, audio rows and video rows.

The values for all step pairs are computed on a sample of rows (at most 256 rows per interval, weighted by row count). The metric for adjacent steps was also computed on all rows, and the difference from the sample was confirmed to be within 0.002.

It cannot be used in runs with token reduction or core reuse enabled (because what is read moves or is omitted). Specifying it produces an error.

### 2.2 Checks

- Frames and latents matched bit for bit between a run with the log enabled and one with it disabled (512×512, 49 frames, 4 steps, `tools/perf/p0_pair.sh`).
- Cost of the log: 20-step denoise went from 565 s to 628 s (about 3 s per step; three read-backs and conversions).

### 2.3 Runs

The same int8 cache settings as the app, no approximation, 512×512, 124 frames (9,895 tokens: 9 text, 414 audio, 9,472 video), AC power.

| Name | Steps | prompt/seed |
|---|---|---|
| `fbc_a512_s20` | 20 | "A cat playing with a ball of yarn."/7 |
| `fbc_a512_s30` | 30 | same as above |
| `fbc_a512_s20_p2` | 20 | "A woman walks along a rainy neon-lit street at night, the camera following her from behind."/123 |

Aggregation is `tools/perf/fbc_sim.py <log>`. It follows the FBC procedure (decide relative to the last fully computed step, and do not update the reference at a step that was reused) for each threshold and reports the number of reuses and the error. The logs come from runs without approximation, so the effect of the changed inputs at steps after a reuse is not included.

## 3. Values of the metric

The metric for adjacent steps (all rows). All three have the same shape: large at the start, smallest in the middle, and large again at the end.

| Run | Step 1 | Minimum | Last step |
|---|---|---|---|
| 20 steps | 0.173 | 0.068 (step 10) | 0.236 |
| 30 steps | 0.121 | 0.049 (steps 12–15) | 0.239 |
| 20 steps, different prompt | 0.146 | 0.066 (step 10) | 0.232 |

All steps of the 20-step run (the first one):

| Step | σ (video) | Metric (all rows) | Video | Audio | Error from reusing the rest (video/audio) |
|---|---|---|---|---|---|
| 1 | 0.9956 | 0.173 | 0.188 | 0.124 | 0.494/0.239 |
| 2 | 0.9908 | 0.133 | 0.143 | 0.111 | 0.375/0.175 |
| 4 | 0.9796 | 0.101 | 0.108 | 0.086 | 0.391/0.168 |
| 6 | 0.9655 | 0.080 | 0.084 | 0.067 | 0.318/0.132 |
| 8 | 0.9474 | 0.070 | 0.073 | 0.060 | 0.332/0.134 |
| 10 | 0.9231 | 0.068 | 0.071 | 0.064 | 0.265/0.104 |
| 12 | 0.8889 | 0.073 | 0.076 | 0.072 | 0.230/0.105 |
| 14 | 0.8372 | 0.081 | 0.084 | 0.088 | 0.202/0.086 |
| 16 | 0.7500 | 0.108 | 0.112 | 0.125 | 0.198/0.098 |
| 18 | 0.5714 | 0.164 | 0.169 | 0.211 | 0.215/0.126 |
| 19 | 0.3871 | 0.236 | 0.243 | 0.265 | 0.261/0.197 |

- The error at steps where the metric is small (8–12) is larger than at steps where the metric is similar or larger (14–17). The size of the metric does not correspond to the size of the error.
- The audio-row metric becomes larger than the video-row metric late in the run (0.211 and 0.169 at step 18). The all-rows metric is determined by the video rows (96% of the total), so changes in audio hardly affect the decision.
- The magnitude of the residuals (mean absolute value over all rows) was 1.4–2.5 for R and 4,500–6,800 for T.

## 4. Number of reuses per threshold, and comparison with fixed intervals

The error is the mean and maximum of the video-row tail (FBC) or core (fixed intervals) at the steps that were reused. Fixed intervals follow the same rule as the existing core reuse (the last step is always computed).

**20 steps (first run)**

| Method | Number of reuses | Video error (mean/maximum) | Audio error (mean/maximum) |
|---|---|---|---|
| FBC 0.05 | 0 | — | — |
| FBC 0.08 | 4 | 0.266/0.333 | 0.105/0.135 |
| FBC 0.10 | 6 | 0.267/0.346 | 0.107/0.135 |
| FBC 0.15 | 10 | 0.311/0.462 | 0.139/0.212 |
| Fixed interval 2 | 9 | 0.297/0.494 | 0.126/0.239 |
| FBC 0.20 | 12 | 0.346/0.494 | 0.157/0.239 |
| Fixed interval 3 | 12 | 0.365/0.633 | 0.172/0.338 |
| FBC 0.30 | 14 | 0.407/0.633 | 0.200/0.338 |
| Fixed interval 4 | 14 | 0.401/0.717 | 0.199/0.404 |

**30 steps**

| Method | Number of reuses | Video error (mean/maximum) |
|---|---|---|
| FBC 0.05 | 2 | 0.241/0.261 |
| FBC 0.08 | 10 | 0.233/0.357 |
| FBC 0.10 | 14 | 0.261/0.376 |
| Fixed interval 2 | 14 | 0.242/0.371 |
| FBC 0.15 | 19 | 0.293/0.474 |
| Fixed interval 3 | 19 | 0.287/0.549 |
| FBC 0.30 | 24 | 0.394/0.643 |
| Fixed interval 6 | 24 | 0.393/0.763 |

**20 steps, different prompt**

| Method | Number of reuses | Video error (mean/maximum) |
|---|---|---|
| FBC 0.05 | 0 | — |
| FBC 0.15 | 10 | 0.289/0.496 |
| Fixed interval 2 | 9 | 0.263/0.496 |
| FBC 0.20 | 12 | 0.299/0.496 |
| Fixed interval 3 | 12 | 0.321/0.622 |
| FBC 0.30 | 14 | 0.358/0.622 |
| Fixed interval 4 | 14 | 0.361/0.680 |

- Compared at the same count, the mean error is almost the same for FBC and fixed intervals. What FBC chooses turns out to be roughly every other or every third step, a placement similar to fixed intervals.
- The maximum error is smaller with FBC when the count is high. This is because FBC avoids reusing from distant steps in the early and late phases, where the change is large.
- FBC computes the first block even at steps it reuses (1 block out of 50). The tail error obtained by doing so was the same to three decimal places as the core error with nothing computed.
- The rank correlation between the metric and the error was 0.09–0.11 for adjacent steps and 0.59–0.62 for pairs within 4 steps. The latter only reflects that both grow with distance; within the same interval, the metric cannot distinguish the error.

## 5. How to choose the steps to reuse (for reference)

From the error matrix in the log, it was determined "if the same number of reuses is used, which steps give the smallest error" (the first and last steps are computed).

| 20 steps (first run), 10 reuses | Chosen steps | Video error (mean) | Error weighted by step width |
|---|---|---|---|
| Fixed interval 2 (9 reuses) | odd-numbered steps | 0.297 | 0.056 |
| FBC 0.15 | 2,4,6,7,9,10,12,13,15,17 | 0.311 | 0.067 |
| Smallest mean error | 3,5,7,9,11,12,14,15,17,18 | 0.286 | 0.122 |
| Smallest weighted error | 1,2,3,5,6,7,9,10,12,14 | 0.429 | 0.044 |

The "error weighted by step width" multiplies each step's error by the width of σ that the step advances (as a fraction of the total) and sums them. In the Euler update, the latent shifts by the velocity error times the σ width. This schedule has small widths early on (σ goes from 1.00 to 0.94 over steps 1–9), so weighting favours reuse early on, while without weighting the smaller errors in the second half favour reuse there. The two criteria choose opposite placements.

Which criterion corresponds to image quality cannot be decided from this log. To check it, the quickest way is to replace the "steps that are computed" in the existing core reuse, actually generate, and compare the difference from the output without approximation. Neither the first block's computation nor read-backs are needed, and the change is in one place in the decision.

**Addendum:** This comparison was carried out. The results are in `DIFFUSERS_REUSE_PLACEMENT.md`. In the actual output, the placement chosen by the unweighted criterion (reuse in the second half) was closer to the output without approximation, and the placement chosen by the weighted criterion (reuse early on) was further than fixed intervals.

## 6. Limitations

- **The estimate is on the trajectory without approximation.** With actual reuse, the inputs at later steps change, and the metric and error change too.
- **The error is a value in `hidden`, not image quality.** The mean absolute value of `hidden` is in the thousands and may be dominated by a small number of large values. The error after passing the final AdaLN and output projection has not been measured. The comparison between FBC and fixed intervals holds because both use the same scale, but the absolute error values (0.2–0.5) cannot be read directly as the amount of image quality degradation.
- **The conditions are narrow.** One size (512×512, 5 seconds), T2V, two prompt and seed pairs, one run each. Runs with references, long sequences and LoRA were not measured.
- **Difference from upstream.** Upstream records 7 skips out of 30 steps on the reference path (threshold 0.05). H3MacPi's int8 path had 2. The upstream sequence's makeup (whether it includes text rows) and the quantisation difference have not been checked.

## 7. Reproduction steps

```bash
make h3_generate_cli
```

```bash
tools/perf/p0_run.sh fbc_a512_s20 512 512 124 20 H3_DIT_FBC_LOG=$HOME/H3MacPi-models/diffusers-p0/fbc_a512_s20.tsv
```

```bash
tools/perf/fbc_sim.py ~/H3MacPi-models/diffusers-p0/fbc_a512_s20.tsv 0.05 0.08 0.10 0.15 0.20 0.30
```

The logs (`.tsv`) and the run records are in `~/H3MacPi-models/diffusers-p0/` (outside the repository).
