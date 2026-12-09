# Placement of recomputed steps in core reuse: agreement with the baseline output

English | [简体中文](DIFFUSERS_REUSE_PLACEMENT.zh-Hans.md) | [繁體中文](DIFFUSERS_REUSE_PLACEMENT.zh-HK.md)

Measured: November 17–18, 2026  
Scope: the alternatives listed in P4 "Decision (recommendation)" of `DIFFUSERS_H3_ADOPTION_PLAN.md`  
Branch: `diffusers-p0`

The existing core reuse recomputes the core at fixed intervals. Without changing the number of reuses (= speed), we changed only **which steps are recomputed**, generated actual videos, and compared how close they are to the output without approximation. The defaults and presets are unchanged.

All numbers in this document are "agreement with the output without approximation (baseline output)". They do not measure whether image quality is good or bad (Section 9).

## 1. Conclusion

1. **With 9 reuses (20 steps, about 1.8× faster), the placement that reuses the second half is closer to the baseline output than fixed interval 2.** The placement was determined from the log of the first prompt and then fixed and applied to the second and third. In all three, it was closer than fixed interval 2 in PSNR, SSIM, video latent, and audio latent. We make this the first candidate.

   | 20 steps, 9 reuses | PSNR (fixed interval 2 → late 9) | Video latent error | Audio latent error |
   |---|---|---|---|
   | First (prompt used to determine the placement) | 15.8 → 20.8 dB | 0.622 → 0.309 | 0.214 → 0.117 |
   | Second (validation of the fixed placement) | 18.5 → 19.4 dB | 0.359 → 0.278 | 0.393 → 0.349 |
   | Third (unused prompt and seed) | 21.7 → 24.3 dB | 0.296 → 0.188 | 0.221 → 0.157 |

2. **At 30 steps, with the same number of reuses (14, about 1.9× faster), the late-leaning placement is closer for video. Audio got worse in one.** The placement was determined from the first run's 30-step log and fixed and applied to the second and third. PSNR was 19.6 → 23.4 dB and 21.1 → 22.7 dB. Audio latent error dropped from 0.392 → 0.308 in the second and rose from 0.104 → 0.170 in the third.

3. **14 reuses (20 steps, about 3.3× faster) is evaluated separately.** The placement that reuses the second half brings video much closer than fixed interval 4 (PSNR +1.8, +3.4, +7.4 dB). On the other hand, audio latent error increased in all three (0.292 → 0.360, 0.515 → 0.535, 0.393 → 0.404). Since video and audio point in opposite directions, a decision requires listening to the audio.

4. **Choosing the placement anew per prompt can bring it even closer in some cases. But it is not a basis for a common placement.** The placement re-chosen from the second run's log gave 22.6 dB on the second (the fixed placement gave 19.4 dB). This is recorded separately in Section 5 as a result different from the validation of the fixed placement. Applying this placement fixed to the first and third, which were not used to choose it, it was closer than fixed interval 2 in all metrics in both. Its superiority relative to late 9 switched depending on the prompt (first: late 9; third video: the re-chosen placement closer).

5. **Compared with the standard default (whole-velocity reuse 2), late 9 is also closer for video.** PSNR 15.7 → 20.8, 17.6 → 19.4, 23.0 → 24.3 dB. Audio latent error was smaller in 2, and in the third the default was smaller (0.142 and 0.157).

6. **We have not shown a general rule that "the second half may be skipped".** The conditions are 512×512, 5-second T2V, 3 prompt and seed pairs, one run each. What we confirmed is only that "the pattern of leaning reuses toward the second half is closer than fixed interval 2", and the best placement within that pattern is not decided (Section 5). Whether to change the defaults or presets is a decision to be made after seeing this result (Section 10).

7. **We made a rule that determines the placement from the step count and checked it with other step counts, sizes, and modes (Section 8).** The rule computes the core the same number of times as the fixed interval and places the computed steps on a power curve (exponent 1.3). For 20 steps and interval 2 it gives the same placement as late 9.

   | Interval | Number of conditions | PSNR higher than fixed interval | Video latent closer | Audio latent closer |
   |---|---|---|---|---|
   | 2 | 12 | 12 (+0.9 to +7.7 dB) | 12 | 11 (the remaining one is 0.104 and 0.109, nearly the same) |
   | 3, 4 | 11 | 10 (+0.1 to +7.1 dB, the remaining one −0.2 dB) | 11 | 5 (6 are farther) |

   **At interval 2, the rule's placement is consistently closer to the baseline output than fixed interval 2.** The same direction held for 12, 20, 25, and 30 steps, 768×448, 10 seconds, first-frame specification, reference image, and combination with token reduction. **At intervals 3 and 4, video is often closer, but audio can be closer or farther depending on the condition.** With first-frame specification, video was not superior either. Denoising time is the same as the fixed interval.

## 2. Method

### 2.1 Specifying the placement

We added the diagnostic setting `H3_DIT_CORE_REUSE_STEPS=<step,step,...>` (`src/model/h3_dit_block.c`). In a run with core reuse enabled (`H3SPIKE_CORE_REUSE=2` etc.), list the **steps that reuse the core** by 0-based numbers. Steps not listed compute the core.

- **The first step (0) is always computed.** Because there is no residual to reuse yet.
- **The final step is always computed even if listed.** Same treatment as the existing fixed interval.
- A reusing step uses the residual of the most recently computed step (the same computation as existing core reuse; only the decision of whether to compute was changed).
- When core reuse is disabled (interval 1), or when the format is wrong, it is an error.
- If not set, the previous fixed interval remains. We confirmed that a run listing the odd steps matches fixed interval 2 bit for bit (512×512, 49 frames, 8 steps).

### 2.2 Placements compared

20 steps (step numbers 0–19). "Longest consecutive reuse" is the maximum number of consecutive reuses, indicating how many steps back the basis residual can be.

**9 reuses (11 core computations)**

| Name | Reusing steps | Computed steps | Longest consecutive reuse | How determined |
|---|---|---|---|---|
| Fixed interval 2 | 1,3,5,7,9,11,13,15,17 | 0,2,4,6,8,10,12,14,16,18,19 | 1 | Existing (core reuse 2) |
| Late 9 | 3,5,7,9,11,13,15,16,18 | 0,1,2,4,6,8,10,12,14,17,19 | 2 | First run's log, minimum mean error |
| Early 9 | 1,2,3,5,6,7,9,11,13 | 0,4,8,10,12,14,15,16,17,18,19 | 3 | First run's log, minimum step-width-weighted error |
| 2nd-optimal 9 | 4,6,8,10,12,14,15,17,18 | 0,1,2,3,5,7,9,11,13,16,19 | 2 | Second run's log, minimum mean error (Section 5) |

**14 reuses (6 core computations)**

| Name | Reusing steps | Computed steps | Longest consecutive reuse | How determined |
|---|---|---|---|---|
| Fixed interval 4 | 1,2,3,5,6,7,9,10,11,13,14,15,17,18 | 0,4,8,12,16,19 | 3 | Existing (core reuse 4, "Fast") |
| Late 14 | 1,3,4,6,7,9,10,11,12,14,15,16,17,18 | 0,2,5,8,13,19 | 5 (steps 14–18) | First run's log, minimum mean error |
| Early 14 | 1,2,3,4,5,6,7,8,10,11,12,13,15,16 | 0,9,14,17,18,19 | 8 | First run's log, minimum weighted error |
| FBC14 | 1,2,4,5,6,8,9,10,11,13,14,15,17,18 | 0,3,7,12,16,19 | 4 | Steps chosen by FirstBlockCache's criterion (threshold 0.30) on the first run's log |

**30 steps, 14 reuses (16 core computations, step numbers 0–29)**

| Name | Reusing steps | Computed steps | Longest consecutive reuse | How determined |
|---|---|---|---|---|
| Fixed interval 2 | 1,3,5,…,27 (14 odd numbers) | 0,2,4,…,28,29 | 1 | Existing |
| Late-leaning 14 | 2,7,9,11,13,15,17,19,20,22,23,25,26,28 | 0,1,3,4,5,6,8,10,12,14,16,18,21,24,27,29 | 2 | First run's 30-step log, minimum mean error |

"Log" is the record of `H3_DIT_FBC_LOG`, the relative error (value at `hidden`) when the core residual of one step is replaced by that of another step in a run without approximation (`DIFFUSERS_FBC_LOG.md`). The placement with "minimum mean error" is found by `tools/perf/fbc_sim.py`.

The name "late" expresses a tendency. Late 9 computes the early steps 0–2 consecutively, then reuses every other one, and reuses twice consecutively at the end. The difference from fixed interval 2 is only in two places: it stops reusing step 1, and changes the final reuse from 17 to 16 and 18.

### 2.3 Agreement metrics

`tools/perf/clip_compare.py`. Compares the pre-encode frames (RGB) and the saved latent against a run without approximation with the same prompt, seed, and step count.

| Metric | Content | Closer when |
|---|---|---|
| PSNR | Value from the mean squared error of all frames. Also the value of the worst frame | Larger |
| SSIM | Luminance, 7×7 window, frame average. Also the value of the worst frame | Closer to 1 |
| Video latent error | Root mean square of the difference ÷ root mean square of the baseline | Smaller |
| Audio latent error | Same as above | Smaller |

Audio is compared by latent, not by waveform.

### 2.4 Run conditions

The same int8 cache settings as the app (`tools/perf/p0_run.sh`), 512×512, 124 frames (9,895 tokens), T2V, AC power, one run each.

| Label | prompt | seed | Role |
|---|---|---|---|
| First run | "A cat playing with a ball of yarn." | 7 | Determined the placement (20-step and 30-step logs) |
| Second run | "A woman walks along a rainy neon-lit street at night, the camera following her from behind." | 123 | Validation of the fixed placement. Logs were taken and used for the separate re-selection |
| Third run | "A wooden sailboat crosses a calm bay at sunset while seagulls circle overhead and waves lap against the hull." | 2024 | Unused prompt and seed. No logs taken |

Denoising time was determined by the number of reuses regardless of placement. At 20 steps, no approximation was 562–565 s, 9 reuses 308–312 s (about 1.8× faster), 14 reuses 168–169 s (about 3.3× faster), and whole-velocity reuse 2 308–309 s. At 30 steps, no approximation was 840–853 s and 14 reuses 447–452 s (about 1.9× faster). Memory is the same as existing core reuse.

## 3. 9 reuses (first candidate)

### 3.1 20 steps

The baseline is each prompt's output without approximation. "Default" is the standard preset's whole-velocity reuse 2 (same speed).

**First run (the prompt used to determine the placement)**

| Placement | PSNR | Worst frame | SSIM | Worst frame | Video latent | Audio latent |
|---|---|---|---|---|---|---|
| Fixed interval 2 | 15.79 | 14.75 | 0.499 | 0.482 | 0.622 | 0.214 |
| **Late 9** | **20.84** | 15.86 | **0.670** | 0.543 | **0.309** | **0.117** |
| Early 9 | 13.77 | 13.03 | 0.506 | 0.470 | 0.838 | 0.285 |
| Default (whole-velocity reuse 2) | 15.74 | 14.25 | 0.486 | 0.463 | 0.605 | 0.164 |

**Second run (the placement fixed from the first)**

| Placement | PSNR | Worst frame | SSIM | Worst frame | Video latent | Audio latent |
|---|---|---|---|---|---|---|
| Fixed interval 2 | 18.53 | 17.99 | 0.666 | 0.635 | 0.359 | 0.393 |
| **Late 9** | **19.40** | 18.87 | **0.733** | 0.713 | **0.278** | **0.349** |
| Default (whole-velocity reuse 2) | 17.63 | 16.77 | 0.627 | 0.586 | 0.394 | 0.400 |

**Third run (unused prompt and seed, placement fixed)**

| Placement | PSNR | Worst frame | SSIM | Worst frame | Video latent | Audio latent |
|---|---|---|---|---|---|---|
| Fixed interval 2 | 21.72 | 20.22 | 0.752 | 0.718 | 0.296 | 0.221 |
| **Late 9** | **24.33** | 21.47 | **0.844** | 0.813 | **0.188** | 0.157 |
| Default (whole-velocity reuse 2) | 22.95 | 21.20 | 0.756 | 0.720 | 0.272 | **0.142** |

- Late 9 is closer than fixed interval 2 in all metrics in all 3 runs. PSNR differences are +5.1, +0.9, +2.6 dB.
- Against the default, video metrics are closer with late 9 in all 3. Audio latent is smaller with late 9 in the first and second, and smaller with the default in the third.
- Early 9 (the placement that reuses the early part) was farther than fixed interval 2 in the first run. It was not measured from the second run onward.

### 3.2 30 steps

The placement was determined from the first run's 30-step log and fixed. It was not generated in the first run.

| prompt | Placement | PSNR | Worst frame | SSIM | Worst frame | Video latent | Audio latent |
|---|---|---|---|---|---|---|---|
| Second run | Fixed interval 2 | 19.58 | 18.91 | 0.768 | 0.748 | 0.269 | 0.392 |
| Second run | **Late-leaning 14** | **23.35** | 22.28 | **0.856** | 0.805 | **0.163** | **0.308** |
| Third run | Fixed interval 2 | 21.10 | 19.87 | 0.758 | 0.737 | 0.304 | **0.104** |
| Third run | **Late-leaning 14** | **22.69** | 21.89 | **0.779** | 0.739 | **0.248** | 0.170 |

- Video got closer in both.
- Audio latent got closer in the second and farther in the third (0.104 → 0.170). In the third, fixed interval 2's audio error was small to begin with.

## 4. 14 reuses (separate evaluation)

20 steps. The baseline is each prompt's output without approximation.

| prompt | Placement | PSNR | Worst frame | SSIM | Worst frame | Video latent | Audio latent |
|---|---|---|---|---|---|---|---|
| First run | Fixed interval 4 | 13.76 | 12.98 | 0.513 | 0.470 | 0.832 | **0.292** |
| First run | Late 14 | **15.52** | 14.29 | 0.489 | 0.453 | **0.628** | 0.360 |
| First run | Early 14 | 13.42 | 12.86 | 0.507 | 0.485 | 0.959 | 0.300 |
| First run | FBC14 | 14.41 | 13.33 | 0.502 | 0.464 | 0.763 | 0.296 |
| Second run | Fixed interval 4 | 13.96 | 13.73 | 0.462 | 0.439 | 0.612 | **0.515** |
| Second run | Late 14 | **17.34** | 17.07 | **0.617** | 0.603 | **0.396** | 0.535 |
| Third run | Fixed interval 4 | 14.04 | 13.64 | 0.651 | 0.622 | 0.568 | **0.393** |
| Third run | Late 14 | **21.42** | 20.10 | **0.761** | 0.737 | **0.320** | 0.404 |

- **Video:** Late 14 is closer than fixed interval 4 in all 3. In the third it got as close as fixed interval 2 with 9 reuses (21.7 dB).
- **Audio:** Late 14's audio latent error is larger than fixed interval 4 in all 3 (+0.068, +0.020, +0.011). Late 14 reuses steps 14–18 five times consecutively at the end. The audio rows change greatly near the end (`DIFFUSERS_FBC_LOG.md` Section 3), so this is a candidate cause. We have not confirmed it.
- **FBC14:** The placement chosen by FirstBlockCache's criterion is slightly closer than fixed interval 4 for video and farther than late 14. It is not a basis for adding a mechanism that computes the first block every step for the judgment.
- If 14 reuses is adopted, there is room to separately try a placement that keeps the video improvement while shortening the final consecutive reuse (for example, adding one computation at the end to make it 13). We have not tried it in the measurements in this section. The rule's placement, whose final consecutive reuse is 4, was measured in Section 8.

## 5. Placement re-chosen per prompt (separate from the validation of the fixed placement)

Sections 3 and 4 are results of applying the placement determined in the first run as is to other prompts. Here we deal with the placement "2nd-optimal 9" re-chosen from the second run's log. **The result on the second run is the result of a placement chosen by looking at that run's own log, and cannot be used as a basis for a common placement.**

| prompt | Placement | Status of this placement | PSNR | SSIM | Video latent | Audio latent |
|---|---|---|---|---|---|---|
| Second run | Late 9 | Fixed (determined in the first) | 19.40 | 0.733 | 0.278 | 0.349 |
| Second run | 2nd-optimal 9 | **Re-chosen (own log)** | 22.57 | 0.830 | 0.177 | 0.241 |
| First run | Fixed interval 2 | Existing | 15.79 | 0.499 | 0.622 | 0.214 |
| First run | Late 9 | Determined from own log | 20.84 | 0.670 | 0.309 | 0.117 |
| First run | 2nd-optimal 9 | Fixed (determined in the second) | 18.86 | 0.602 | 0.383 | 0.170 |
| Third run | Fixed interval 2 | Existing | 21.72 | 0.752 | 0.296 | 0.221 |
| Third run | Late 9 | Fixed (determined in the first) | 24.33 | 0.844 | 0.188 | 0.157 |
| Third run | 2nd-optimal 9 | Fixed (determined in the second) | 27.34 | 0.888 | 0.135 | 0.181 |

The two placements differ by only one step, and their error estimates from the logs are almost the same (on the second run's log, the mean video error is 0.236 and 0.232). Even so, the output agreement differed by 3 dB. The log estimate got the broad direction "reuse the second half rather than the early part" right, but cannot distinguish differences this fine.

We applied 2nd-optimal 9 to the first and third runs, which were not used to choose it (the "Fixed (determined in the second)" rows in the table above. These correspond to the validation of the fixed placement).

- **Both late-leaning placements are closer than fixed interval 2 on prompts not used to choose them.** 2nd-optimal 9 was closer than fixed interval 2 in PSNR, SSIM, video latent, and audio latent in both the first and third. Late 9 did the same in the second and third (Section 3).
- **The superiority between the two late-leaning placements is not decided.** In the first, late 9 is closer (20.8 and 18.9 dB); in the third, video is closer with 2nd-optimal 9 (27.3 and 24.3 dB) and audio is closer with late 9 (0.157 and 0.181). Either is best on the prompt whose own log was used to choose it.
- That is, what we confirmed is only that the pattern "compute the early steps consecutively and lean reuses toward the second half" is closer to the baseline than fixed interval 2. Which steps to choose within that pattern varies by 2–3 dB depending on the prompt and cannot be decided by this measurement.

These two runs were run at the same time as the comparison aggregation, so the denoising times (339 s, 326 s) cannot be used as speed values.

## 6. Visual check

Separately from the agreement numbers, we compared frames side by side (`tools/perf/clip_sheet.py`. Each row is one run, time advances from left to right). This is a subjective observation with one evaluator.

- **First run:** Late 9 has the cat's appearance and motion almost the same as the baseline. Fixed interval 2 changes the composition and has little motion. Fixed interval 4 and early 9 become a different cat.
- **Second run:** Late 9 keeps the placement of the person in the hat and the sign close to the baseline. Fixed interval 2 has a car appear, and the default has an umbrella appear. **Fixed interval 4 has dark bands at the top and bottom and the whole image became dark.** Late 14 has no bands, and the composition differs from the baseline but is not broken.
- **Third run:** In the baseline the boat approaches and grows larger. Late 9 preserves this motion. With fixed interval 2 and the default the boat size barely changes. Fixed interval 4 changes the sky color and the boat shape to something else.
- **30 steps:** None of the three is broken. Late-leaning 14 has shapes of the sign and sails closer to the baseline.

Every placement, viewed on its own, produced a coherent video (except fixed interval 4 in the second run). Being far from the baseline and having poor image quality are not the same thing.

## 7. Correspondence with the log estimates

In Section 5 of `DIFFUSERS_FBC_LOG.md`, there are two criteria for choosing a placement from log errors, and they chose opposite placements. The actual generation results are as follows.

| Placement | Mean log error (video, first run) | Actual PSNR (first run) |
|---|---|---|
| Late 9 | 0.274 | 20.84 |
| Fixed interval 2 | 0.297 | 15.79 |
| Early 9 | 0.439 | 13.77 |
| Late 14 | 0.381 | 15.52 |
| FBC14 | 0.407 | 14.41 |
| Fixed interval 4 | 0.401 | 13.76 |
| Early 14 | 0.552 | 13.42 |

- **The smaller the unweighted mean error, the closer the actual output was to the baseline.** Within the same number of reuses, the ranking mostly agrees (only fixed interval 4 and FBC14 are reversed).
- **The criterion weighted by step width chose the opposite result.** Early 9 and early 14 were the farthest within the same number of reuses. The idea that errors in the early part matter less because σ is narrow there did not hold. A speed error in the early part changes the input to all subsequent steps.
- The audio error in the log does not indicate the worsening of late 14's audio latent (in the log, fixed interval 4 is 0.199 and late 14 is 0.193). For audio, we have not been able to choose a placement from the log.

## 8. A rule that determines the placement from the step count, and its validation

The placements up to Section 7 were chosen from logs for each step count. Here we make a rule that determines the placement from only the step count and interval, and checked it with step counts, sizes, and modes that were not used to choose the placement.

### 8.1 Rule

Let N be the step count and k the core reuse interval.

1. **The number of core computations M is the same as the fixed interval.** M = quotient of (N−1)÷k + 1. If N−1 is not divisible by k, add 1 more (for the final step). Speed is the same as the fixed interval.
2. **The j-th (j = 0 to M−1) computed step is the number obtained by rounding (N−1)×(j÷(M−1))^e.** If it is the same as or before the previously computed step, use the number right after the previous one.
3. The first step (j = 0) and the final step (j = M−1) always fall on computations.

If the exponent e is 1 the spacing is even; if greater than 1, computations concentrate in the early part and reuses lean toward the second half.

**The exponent was set to 1.3.** It is the value at which this rule gives the same placement as late 9 (the first candidate in Section 3) for 20 steps and interval 2. It was not adjusted after seeing the run results in this section. The error estimated from the first run's log was almost unchanged over exponents 1.2–1.7.

We implemented it as the diagnostic setting `H3_DIT_CORE_REUSE_CURVE=<exponent>` (0.25–4). It can be used only when core reuse is enabled and cannot be specified together with `H3_DIT_CORE_REUSE_STEPS`. If not set, the previous fixed interval remains. We confirmed at a small size that a run with the same placement listed in `H3_DIT_CORE_REUSE_STEPS` matches bit for bit. The placement can be displayed with `tools/perf/reuse_curve.py <steps> <interval>`.

### 8.2 Placements the rule produces

| Steps and interval | Computed steps (0-based) | Reuse count | Longest consecutive reuse (fixed interval) |
|---|---|---|---|
| 12, interval 2 | 0,1,3,4,6,9,11 | 5 | 2 (1) |
| 20, interval 2 | 0,1,2,4,6,8,10,12,14,17,19 (same as late 9) | 9 | 2 (1) |
| 25, interval 2 | 0,1,2,4,6,8,10,12,14,17,19,21,24 | 12 | 2 (1) |
| 30, interval 2 | 0,1,2,4,5,7,9,11,13,15,17,19,22,24,27,29 | 14 | 2 (1) |
| 15, interval 3 | 0,2,4,7,10,14 | 9 | 3 (2) |
| 20, interval 4 | 0,2,6,10,14,19 | 14 | 4 (3) |
| 25, interval 4 | 0,2,6,10,14,19,24 | 18 | 4 (3) |
| 30, interval 4 | 0,2,5,8,12,16,20,24,29 | 21 | 4 (3) |

In every case, the longest consecutive reuse is one more than the fixed interval. The 20-step, interval-4 placement has a final consecutive reuse one shorter than late 14 in Section 4 (computations 0,2,5,8,13,19; longest 5).

### 8.3 Validation conditions

The first through third runs are the same as Section 2.4. The others are as follows, and none was used to determine the placement or exponent.

| Label | Size and length | prompt | seed | DiT tokens |
|---|---|---|---|---|
| Fourth run | 512×512, 5 s (12, 15, 25 steps) | "An elderly man plays an acoustic guitar on a wooden porch while rain falls in the background." | 99 | 9,904 |
| First frame specified | 512×512, 5 s | "The cat bats the ball of yarn across the floor and chases it." | 11 | 10,421 |
| Reference image (Ref2VA) | 512×512, 5 s | "The cat walks through a sunlit garden and looks around." | 21 | 10,418 |
| With token reduction | 512×512, 5 s | Same as the fourth run | 99 | 9,904 |
| 768×448 | 768×448, 5 s | "A red vintage tram climbs a steep cobblestone street as pedestrians cross behind it." | 555 | 12,863 |
| 10 seconds | 512×512, 243 frames | "A chef tosses vegetables in a flaming wok in a busy kitchen, steam rising around the stove." | 808 | 19,263 |

- The step count is 20 for all except the fourth run.
- The first-frame specification and the reference image used the same single image (cat and ball of yarn, 512×512). The reference image was run with the Ref2VA cache.
- For the token reduction combination, two baselines were taken: the output without approximation and the output with only token reduction enabled.
- AC power, low power mode off, one run each.
- **LoRA was not measured.** All LoRA on this Mac are for 4 or 8 steps, and the app does not use core reuse at those step counts (interval becomes 1).

### 8.4 Results at interval 2

The baseline is each condition's output without approximation (for the token reduction combination only, the output with token reduction only). Each cell is "fixed interval 2 → rule".

| Condition | PSNR (dB) | Worst frame (dB) | SSIM | Video latent | Audio latent |
|---|---|---|---|---|---|
| 20 steps, first run (the condition used to match the exponent) | 15.79 → 20.84 | 14.75 → 15.86 | 0.499 → 0.670 | 0.622 → 0.309 | 0.214 → 0.117 |
| 20 steps, second run | 18.53 → 19.40 | 17.99 → 18.87 | 0.666 → 0.733 | 0.359 → 0.278 | 0.393 → 0.349 |
| 20 steps, third run | 21.72 → 24.33 | 20.22 → 21.47 | 0.752 → 0.844 | 0.296 → 0.188 | 0.221 → 0.157 |
| 30 steps, second run | 19.58 → 24.14 | 18.91 → 23.57 | 0.768 → 0.881 | 0.269 → 0.134 | 0.392 → 0.153 |
| 30 steps, third run | 21.10 → 23.80 | 19.87 → 22.65 | 0.758 → 0.801 | 0.304 → 0.196 | 0.104 → 0.109 |
| 12 steps, fourth run | 16.13 → 21.75 | 15.86 → 21.06 | 0.523 → 0.746 | 0.551 → 0.319 | 0.650 → 0.568 |
| 25 steps, fourth run | 18.13 → 22.58 | 17.87 → 21.82 | 0.634 → 0.757 | 0.428 → 0.282 | 0.508 → 0.346 |
| First frame specified | 17.47 → 20.94 | 12.72 → 14.10 | 0.805 → 0.870 | 0.436 → 0.275 | 0.271 → 0.107 |
| Reference image (Ref2VA) | 14.29 → 21.34 | 13.10 → 19.10 | 0.389 → 0.739 | 0.709 → 0.281 | 0.487 → 0.142 |
| With token reduction | 14.04 → 21.72 | 13.78 → 20.42 | 0.400 → 0.697 | 0.741 → 0.355 | 0.294 → 0.275 |
| 768×448 | 15.99 → 17.69 | 15.07 → 16.01 | 0.311 → 0.424 | 0.549 → 0.422 | 0.124 → 0.113 |
| 10 seconds | 12.93 → 16.29 | 12.36 → 14.63 | 0.381 → 0.514 | 0.709 → 0.494 | 0.353 → 0.124 |

The three 20-step rows are the late 9 runs from Section 3 (not regenerated because the rule gives the same placement).

- **Video is closer with the rule's placement in all 12 conditions.** PSNR differences are +0.9 to +7.7 dB, and the worst-frame PSNR, SSIM, and video latent are also closer in all 12.
- **Audio latent is closer in 11 conditions.** The remaining one (30 steps, third run) is 0.104 and 0.109, nearly the same.
- Excluding the condition used to match the exponent (20 steps, first run), the same direction holds in 11 conditions.
- Comparing the token reduction combination against the output without approximation, token reduction only was 17.89 dB, fixed interval 2 was 13.85 dB, and the rule was 18.04 dB. The rule's placement stays at about the same position as the token-reduction-only output.

### 8.5 Results at intervals 3 and 4

Each cell is "fixed interval → rule". 15 steps uses interval 3, the others interval 4.

| Condition | PSNR (dB) | Worst frame (dB) | SSIM | Video latent | Audio latent |
|---|---|---|---|---|---|
| 20 steps, first run | 13.76 → 15.67 | 12.98 → 15.01 | 0.513 → 0.489 | 0.832 → 0.614 | 0.292 → **0.320** |
| 20 steps, second run | 13.96 → 16.96 | 13.73 → 16.69 | 0.462 → 0.580 | 0.612 → 0.424 | 0.515 → 0.498 |
| 20 steps, third run | 14.04 → 21.17 | 13.64 → 20.20 | 0.651 → 0.770 | 0.568 → 0.320 | 0.393 → 0.351 |
| 30 steps, second run | 15.53 → 19.39 | 15.15 → 18.67 | 0.560 → 0.704 | 0.480 → 0.294 | 0.550 → 0.482 |
| 15 steps, fourth run (interval 3) | 14.79 → 18.08 | 14.69 → 17.60 | 0.440 → 0.573 | 0.685 → 0.513 | 0.419 → **0.545** |
| 25 steps, fourth run | 14.22 → 16.91 | 14.13 → 16.63 | 0.431 → 0.565 | 0.697 → 0.517 | 0.459 → **0.499** |
| First frame specified | 16.09 → **15.89** | 12.15 → **10.83** | 0.759 → **0.745** | 0.530 → 0.495 | 0.300 → **0.367** |
| Reference image (Ref2VA) | 14.43 → 14.91 | 13.31 → 13.49 | 0.403 → 0.440 | 0.772 → 0.656 | 0.607 → 0.553 |
| With token reduction | 14.44 → 14.52 | 14.36 → 14.36 | 0.379 → 0.495 | 0.806 → 0.671 | 0.417 → 0.335 |
| 768×448 | 15.01 → 16.17 | 14.58 → 15.26 | 0.254 → 0.311 | 0.656 → 0.549 | 0.219 → **0.299** |
| 10 seconds | 11.69 → 12.93 | 10.93 → 11.78 | 0.340 → 0.390 | 0.858 → 0.724 | 0.355 → **0.372** |

Bold marks values where the rule's placement is farther from the baseline.

- **Video latent is closer with the rule's placement in all 11 conditions.** PSNR is higher in 10 conditions, and only the first-frame specification is 0.2 dB lower. SSIM is higher in 9 conditions and lower in 2 (20 steps, first run; first-frame specification).
- **Audio latent is closer in 5 conditions and farther in 6.** The direction is not decided.
- **With first-frame specification, the rule's placement has no advantage.** Only video latent is slightly closer; PSNR, worst frame, SSIM, and audio are closer with fixed interval 4.
- For the reference image and token reduction combination, the PSNR difference is 0.5 dB or less, within the spread in Section 9.
- At intervals 3 and 4, both placements are far from the baseline. The rule's placement PSNR is 12.9–21.2 dB, lower than the interval-2 rule's placement (16.3–24.3 dB).

### 8.6 Comparison with placements chosen from logs

| Condition | Placement chosen from the log (PSNR, audio latent) | Rule (PSNR, audio latent) |
|---|---|---|
| 20 steps, interval 4, first run | Late 14: 15.52 dB, 0.360 | 15.67 dB, 0.320 |
| 20 steps, interval 4, second run | Late 14: 17.34 dB, 0.535 | 16.96 dB, 0.498 |
| 20 steps, interval 4, third run | Late 14: 21.42 dB, 0.404 | 21.17 dB, 0.351 |
| 30 steps, interval 2, second run | Late-leaning 14: 23.35 dB, 0.308 | 24.14 dB, 0.153 |
| 30 steps, interval 2, third run | Late-leaning 14: 22.69 dB, 0.170 | 23.80 dB, 0.109 |

- **20 steps, interval 4:** The rule's placement video is about the same as late 14 (difference within 0.4 dB), and audio latent is smaller than late 14 in all 3. Late 14 had audio worse than fixed interval 4 in all 3, while the rule's placement is better than fixed interval 4 in 2 and worse in 1.
- **30 steps, interval 2:** The rule's placement is closer in both video and audio than the placement chosen from the first run's 30-step log. The audio worsening that appeared in the third run in Section 3.2 (0.104 → 0.170) does not appear with the rule's placement (0.109).
- Even without re-choosing from the log, the rule's placement gave equal or better agreement.

### 8.7 Comparison with the standard default (whole-velocity reuse 2)

Speed is the same. Each cell is "whole-velocity reuse 2 → rule, interval 2".

| Condition | PSNR (dB) | Video latent | Audio latent |
|---|---|---|---|
| 20 steps, first run | 15.74 → 20.84 | 0.605 → 0.309 | 0.164 → 0.117 |
| 20 steps, second run | 17.63 → 19.40 | 0.394 → 0.278 | 0.400 → 0.349 |
| 20 steps, third run | 22.95 → 24.33 | 0.272 → 0.188 | 0.142 → **0.157** |
| 12 steps, fourth run | 15.30 → 21.75 | 0.601 → 0.319 | 0.605 → 0.568 |
| First frame specified | 17.55 → 20.94 | 0.431 → 0.275 | 0.173 → 0.107 |
| Reference image (Ref2VA) | 14.44 → 21.34 | 0.687 → 0.281 | 0.614 → 0.142 |
| 768×448 | 15.75 → 17.69 | 0.562 → 0.422 | 0.066 → **0.113** |

Video is closer with the rule's placement in all 7 conditions (+1.4 to +6.9 dB). Audio latent is closer in 5, and the default is closer in 2 (20 steps, third run; 768×448).

### 8.8 Time

Denoising seconds. The difference by placement was within 3% of the fixed interval in every condition.

| Condition | No approximation | Fixed interval 2 | Rule, interval 2 | Fixed interval 3, 4 | Rule, interval 3, 4 |
|---|---|---|---|---|---|
| 12 steps | 337 | 197 | 195 | — | — |
| 15 steps (interval 3) | 419 | — | — | 168 | 168 |
| 20 steps (runs 1–3) | 562–565 | 308–312 | 308–312 | 168–169 | 170–171 |
| 25 steps | 700 | 363 | 364 | 195 | 197 |
| 30 steps | 840–853 | 447–452 | 447–448 | 253 | 252 |
| First frame specified | 600 | 335 | 333 | 182 | 180 |
| Reference image (Ref2VA) | 604 | 330 | 333 | 182 | 180 |
| With token reduction | 563 (token reduction only is 359) | 202 | 197 | 110 | 109 |
| 768×448 | 828 | 459 | 450 | 248 | 248 |
| 10 seconds | 1,535 | 857 | 856 | 474 | 464 |

### 8.9 Visual check

Same method as Section 6, one evaluator.

- **Interval 2:** The rule's placement kept the baseline composition and motion in every condition viewed. Fixed interval 2 changed the cat's orientation and composition with the reference image, had the ball of yarn disappear from the last frame with first-frame specification, did not let the tram approach in 768×448, and produced a different composition with a smaller person at 12 steps and with token reduction. At 25 steps, fixed interval 2 is also close to the baseline.
- **Interval 4, second run:** The dark bands at the top and bottom that appear with fixed interval 4 do not appear with the rule's placement.
- **Interval 4, reference image:** Fixed interval 4 broke down with a mesh-like pattern on all frames. The rule's placement has no pattern, but the composition differs from the baseline. The PSNR difference is only 0.5 dB, and this difference does not show in the numbers.
- **Interval 4, first frame specified:** With the rule's placement, the yarn pattern disappears early, and there is a frame with two balls of yarn in the middle. This does not happen with fixed interval 4.
- **Interval 4, others:** At 10 seconds, 25 steps, and with token reduction, fixed interval 4 turns the person into someone else, while the rule's placement stays close to the baseline person and composition. At 768×448, both become a different streetscape from the baseline.

### 8.10 What this validation shows

- **For interval 2, we confirmed that the rule's placement is closer to the baseline output than fixed interval 2 in 12 conditions (11 of which were not used to determine the rule).** The only exception is the 1 condition where audio latent was nearly the same.
- **For intervals 3 and 4, video is often closer, but the direction for audio is not decided, and with first-frame specification video is not superior either.** Breakdowns (dark bands, mesh-like patterns) were fewer with the rule's placement, but a different disturbance (duplicated balls of yarn) appeared in 1 condition.
- The exponent 1.3 is a value matched to one condition; other exponents were not generated and compared. It is not necessarily optimal.
- One run per condition, and the mode and size conditions are one each (Section 9).

## 9. Limitations

- **It is agreement, not image quality.** It is a distance treating the output without approximation as the correct answer. Being far does not rule out equivalent image quality. The subjective evaluation is only one person's observation in Section 6.
- **One run per condition.** We did not measure the spread from repeating the same settings. Two placements differing by only one step changed agreement by 2–3 dB, and superiority switched by prompt (Section 5). A difference of about 1 dB cannot be called a difference in placement superiority. The difference between late 9 and fixed interval 2 is +5.1, +0.9, +2.6 dB across the 3.
- **Narrow conditions.** Up to Section 7 it is 512×512, 5 seconds, T2V, 3 prompt and seed pairs. Section 8 measured 768×448, 10 seconds, first-frame specification, reference image (Ref2VA), and combination with token reduction, but one each. int8 cache path, one M5. LoRA and 4-step models were not measured (the app does not use core reuse at those step counts). Sizes larger than 768×448 and sequences longer than 10 seconds were also not measured.
- **Only one value of the rule's exponent was measured.** The rule in Section 8 set exponent 1.3 to match one condition, 20 steps and interval 2. Other exponents and other forms of rules were not generated and compared. The step counts measured are 12, 15, 20, 25, and 30, a part of the 10 and above where core reuse is enabled within the 3–40 the app can choose.
- **Audio is only latent error.** Waveforms and listening perception were not compared.
- **The 30-step validation is 2 runs.** It was not generated in the first run, where the placement was determined.

## 10. About reflecting this in the defaults

This time we changed neither the defaults nor the presets. The rule is included only as a diagnostic setting (`H3_DIT_CORE_REUSE_CURVE`), and if not set the output is the same as before. Since it is a change that alters the output, we will handle it after deciding the following.

The app's presets use core reuse in "Fast" and "Fastest" and determine the interval from the step count (2 for 10–14 steps, 3 for 15–19, 4 for 20 and above). "Standard" uses whole-velocity reuse 2. Therefore, **the interval-2 results apply only to "Fast" and "Fastest" at 10–14 steps in the current presets.** The default 20-step "Fast" corresponds to interval 4.

| Candidate | Current | Basis (Section 8) | Remaining confirmation |
|---|---|---|---|
| Replace the interval-2 core reuse placement with the rule (exponent 1.3) | Fixed interval 2 | Video is closer in all 12 conditions. Audio latent is closer in 11 and nearly the same in 1. Time is the same | Subjective evaluation and audio listening, spread from repetition |
| Replace the "Standard" default from whole-velocity reuse 2 to rule-based core reuse 2 | Whole-velocity reuse 2 | Video is closer in all 7 conditions. Audio latent is closer in 5 and farther in 2. Time is the same | In addition to the above, listening for the conditions where audio became farther. Core reuse adds 21 KiB/token to the activation region |
| Replace the interval-3 and 4 core reuse placement with the rule | Fixed interval 3, 4 (20-step "Fast" and "Fastest") | Video latent is closer in all 11 conditions. Dark bands and mesh-like patterns do not appear. Audio latent is closer in 5 and farther in 6. With first-frame specification video is not superior either | Audio listening, disturbances with first-frame specification, another exponent suited to intervals 3 and 4 |

- The first has the evidence in place. The affected range is limited to "Fast" and "Fastest" at 10–14 steps in the current presets.
- The second affects the default 20-step "Standard". Video agreement improves, but conditions where audio becomes farther remain.
- The third cannot be recommended as is because the direction for audio is not decided.
- In any case, the rule would be carried in the code, and the diagnostic `H3_DIT_CORE_REUSE_STEPS` and `H3_DIT_CORE_REUSE_CURVE` would remain for verification.

## 11. Reproduction steps

```bash
make h3_generate_cli
```

Baseline (no approximation):

```bash
tools/perf/p0_run.sh r20_exact 512 512 124 20 H3SPIKE_DUMP=$HOME/H3MacPi-models/diffusers-p0/r20_exact.rgb H3SPIKE_SAVE_LATENT=$HOME/H3MacPi-models/diffusers-p0/r20_exact.h3lt
```

Late 9:

```bash
tools/perf/p0_run.sh r20_late9 512 512 124 20 H3SPIKE_CORE_REUSE=2 H3_DIT_CORE_REUSE_STEPS=3,5,7,9,11,13,15,16,18 H3SPIKE_DUMP=$HOME/H3MacPi-models/diffusers-p0/r20_late9.rgb H3SPIKE_SAVE_LATENT=$HOME/H3MacPi-models/diffusers-p0/r20_late9.h3lt
```

The rule's placement (interval 2. For interval 4, use `H3SPIKE_CORE_REUSE=4`):

```bash
tools/perf/p0_run.sh r30_c2 512 512 124 30 H3SPIKE_CORE_REUSE=2 H3_DIT_CORE_REUSE_CURVE=1.3 H3SPIKE_DUMP=$HOME/H3MacPi-models/diffusers-p0/r30_c2.rgb H3SPIKE_SAVE_LATENT=$HOME/H3MacPi-models/diffusers-p0/r30_c2.h3lt
```

Displaying the placement the rule produces:

```bash
tools/perf/reuse_curve.py 30 2
```

Comparison and contact sheet:

```bash
tools/perf/clip_compare.py 512 512 ~/H3MacPi-models/diffusers-p0/r20_exact ~/H3MacPi-models/diffusers-p0/r20_late9
```

```bash
tools/perf/clip_sheet.py 512 512 ~/H3MacPi-models/diffusers-p0/sheet.png ~/H3MacPi-models/diffusers-p0/r20_exact ~/H3MacPi-models/diffusers-p0/r20_late9
```

The prompt and seed are changed with `P0_PROMPT` and `P0_SEED`. Run records, frames, latents, and contact sheets (`reuse_sheet.png`, `sheet_p2_s20.png`, `sheet_p3_s20.png`, `sheet_s30.png`) are in `~/H3MacPi-models/diffusers-p0/` (outside the repository). The first run's baseline is `a512_s20_full`; the second and later are `r20p2_*`, `r20p3_*`, `r30p2_*`, `r30p3_*`.

The runs in Section 8 have names ending in `_exact` (no approximation), `_u2`, `_u3`, `_u4` (fixed interval), `_c2`, `_c3`, `_c4` (rule), and `_velocity2` (whole-velocity reuse 2). The fourth run is `r12p4_*`, `r15p4_*`, `r25p4_*`; first-frame specification is `m_ff_*`; reference image is `m_ref_*`; token reduction combination is `m_tr_*` (`m_tr_only` is token reduction only); 768×448 is `s768_*`; 10 seconds is `l10_*`. The contact sheets are `sheet_p4.png`, `sheet_ff.png`, `sheet_ref.png`, `sheet_k4.png`, `sheet_768.png`, `sheet_10s.png`. First-frame specification is specified with `H3SPIKE_FIRST_FRAME`, reference image with `H3SPIKE_REF_IMAGE` and the Ref2VA cache (`P0_CACHE`), and token reduction with `H3SPIKE_TOKEN_REDUCTION=1`.
