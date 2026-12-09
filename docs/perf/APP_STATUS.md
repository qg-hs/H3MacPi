# H3MacPi: the state of video generation in the app

English | [简体中文](APP_STATUS.zh-Hans.md) | [繁體中文](APP_STATUS.zh-HK.md)

This is a record taken by driving the app from the local API with the previous version of `tools/perf/app_status.sh` (the Python-written `app_status.py`; the record format is the same). The tables hold only measured values; the interpretation is collected in "Findings".

| Item | Value |
|---|---|
| Date and time | 2026-11-19 20:01:09 – 2026-11-19 22:56:35 |
| App | Development build, commit 3707fa0 |
| Mac | Apple M5, 24 GB memory, macOS 27.0 |
| Power | AC Power, low power 0 |
| Result | Of 31 runs, 31 succeeded and 0 failed |

## Findings

**All 31 succeeded** (30 generations plus 1 mid-run cancellation). The middle frame of each video was laid out in a grid and checked by eye; no broken video was found. Every value is from a single run, and power was AC. Even before starting, the system was using 4.5 GiB of swap (left over from earlier work).

### Generation time

At 512×512, 5 seconds, 20 steps (the app's standard), the results are as follows.

| Setting | Generation time |
|---|---|
| int8 cache (the method when no compute method is specified) | 7 min 07 s |
| SSD streaming | 10 min 14 s |
| Resident | 14 min 35 s |
| Speed mode: fast | 4 min 39 s |
| Speed mode: fastest | 3 min 26 s |
| Fast mode (CCV) | 7 min 01 s |

- **Resident took twice as long as the int8 cache on this Mac (24GB).** The peak was 20.2 GiB, and swap grew from 4.5 to 6.4 GiB during generation. The latents for resident and the int8 cache matched byte for byte, so the output is the same and it is only slower. The plan estimates 23.2 GiB (97% of installed memory).
- Fast mode (CCV) made no difference at this size compared with the int8 cache (7 min 01 s and 7 min 07 s). There were 550 CCV calls, so the path is being used.
- Size and length: 256×256 took 1 min 30 s, 672×384 and 384×672 about 6 min 50 s, 960×544 17 min 48 s, and 512×512 at 10 seconds 18 min 14 s.
- 3-second videos (baseline 3 min 41 s): reuse 1 took 6 min 06 s, reuse 3 2 min 52 s, DiT 40 layers 3 min 06 s, 4-step Turbo LoRA 1 min 57 s, 8-step DMAD LoRA 3 min 16 s, and 6-step HyperFlow 2 min 54 s.
- Video VAE decode and export take about 40 s for 512×512 at 3 seconds, about 70 s at 5 seconds, 2 min 15 s at 10 seconds, and 1 min 52 s for 960×544 at 5 seconds (256×256 at 5 seconds is 12 s). The more the step count is reduced, the larger its share of the total (for Turbo LoRA, 46 s of 1 min 57 s).

### Speed comparison with the release build v0.10.0 (November 20)

**Generation time is unchanged from the release build.** Apart from the measurements in the table below, the release build (v0.10.0, a copy of the installed app) and the development build (`3707fa0`) were measured alternately three times each with the same settings. The settings were 512×512, 3 seconds, 20 steps, int8 cache (the same as "3 seconds (baseline for the comparisons below)" in the table), and the app was restarted every time. Power was AC.

| Item | Release build v0.10.0 | Development build |
|---|---|---|
| Generation time (3 runs) | 217.2 / 231.0 / 220.9 s | 220.4 / 220.2 / 220.3 s |
| Mean generation time | 223.0 s | 220.3 s |
| Of which denoise (3 runs) | 168.7 / 183.1 / 173.5 s | 171.4 / 172.6 / 172.9 s |
| Of which video VAE and export | 38.9–39.5 s | 38.9–40.0 s |
| Memory at the denoise stage | 3.69–3.71 GiB | 2.34 GiB |
| Memory at the text encoder stage | 4.78–4.82 GiB | 4.86–4.87 GiB |
| Memory at the video VAE stage | 4.43–4.47 GiB | 4.43–4.57 GiB |

- The difference in the means is 2.7 s (about 1%), smaller than the spread of the release build's three runs (13.8 s). A difference cannot be claimed.
- The latents matched byte for byte in all six runs (`a037ef72c0e475b2`; they also match the same setting in the table).
- Memory at the denoise stage fell by 1.4 GiB. At this size the text encoder stage is the largest, so the whole-process peak is unchanged.
- Because each run was the first video right after launch, every run includes the text encoder (6.5–7.0 s).
- **The times varied greatly with the time of day when they were measured.** When the same settings were measured with the release build late that night (1:30–2:00 a.m.), they were 289.2 s and 290.1 s. Most of the increase was in the video VAE and export (87–89 s), and denoise was 196–199 s. The cause is unknown. For comparisons between versions, only the alternately measured values are used.
- Only this one setting was compared. SSD streaming, resident, videos of 5 seconds or more and large sizes were not compared in the app (SSD streaming with and without splitting was measured alternately three times each in the CLI at 960×544, 5 seconds, and the denoise difference was +0.9%. `DIFFUSERS_FFN_SPLIT.md` section 7).

Records: `~/H3MacPi-models/appstatus-speed/` (`chain.sh`, `chain.log`, the `results.jsonl` of `inst1`–`inst3` and `dev1`–`dev3`). The late-night measurements are in `~/H3MacPi-models/appstatus-check/quick/`.

### Check with an M1–M4-equivalent configuration (no TensorOps) (November 21)

**Even without TensorOps, all six runs succeeded. Both the slowdown and the extra memory are in the video VAE decode stage.** These were measured separately from the table below, with the development build (`f5dbabc`; the engine and app code are the same as `3707fa0`).

How it was simulated: the app was launched with `H3_NAX=0 H3_SDPA_MODE=chunked H3_GPU_SAMPLER=0 H3_ZERO_COPY_WEIGHTS=0` (the same "no TensorOps" as section 12.1 of `DIFFUSERS_FFN_SPLIT.md`; the MetalPerformancePrimitives kernels are not compiled). The log confirmed `tensorops=0` and split execution of attention (`mode=chunked`). The compute method was SSD streaming for every setting (M1–M4 cannot use the int8 cache, and the app chooses SSD streaming). The comparison values are the same six runs measured back to back with SSD streaming and no environment variables (`tensorops=1`, `mode=full`). Each was run once, power was AC, and the 3-second setting was 512×512 with 20 steps.

| Setting | Generation time (with → without) | Of which denoise | Of which video VAE and export | Memory at the video VAE stage |
|---|---|---|---|---|
| 256×256, 5 seconds | 176.3 → 150.2 s | 158.0 → 115.6 s | 9.9 → 25.1 s | 4.53 → 10.83 GiB |
| 3 seconds | 291.0 → 369.1 s | 252.7 → 251.8 s | 36.5 → 116.2 s | 4.79 → 11.87 GiB |
| First image, 3 seconds | 330.5 → 409.7 s | 282.2 → 282.2 s | 36.6 → 116.4 s | 5.21 → 12.12 GiB |
| Reference image, 3 seconds | 330.8 → 409.9 s | 282.6 → 282.3 s | 37.1 → 115.9 s | 5.05 → 11.78 GiB |
| Cancelled mid-run | 23.1 → 23.1 s | 15.7 → 15.7 s | — | — |
| Generation after the cancellation, 3 seconds | 290.9 → 367.7 s | 252.6 → 251.3 s | 36.6 → 115.2 s | 5.15 → 12.15 GiB |

- **Time:** 1.24–1.27× at 512×512, 3 seconds. Nearly all of the extra 77–79 s is video VAE decode and export (about 3.2×). Denoise is unchanged.
- **Memory:** the video VAE stage became 10.8–12.2 GiB (4.5–5.2 GiB with TensorOps). This is because the linear layers go from int8 to F32, and it matches the CLI measurement (section 12.3 of `DIFFUSERS_FFN_SPLIT.md`). The denoise stage was 3.6–5.1 GiB (2.9–4.7 GiB with it).
- **Plan display:** every setting showed 12.0 GiB (video decoder) (5.2–5.4 GiB with it). The largest measured value, 12.15 GiB, exceeded this by 0.15 GiB. It is a value after repeated generations (the "Memory" section).
- **Output (text-to-video):** the latents matched byte for byte with TensorOps on (256×256 is `664127a57cf9509c`, 512×512 is `e80f0bd5a91e721b`, and the generation after the cancellation is the same).
- **Output (first image, reference image):** the latents did not match. The middle frames look like the same content. We believe this is because the linear layers of the video VAE that encode the input images become F32, but it has not been confirmed.
- **At 256×256, the result was faster without TensorOps** (denoise 115.6 s against 158.0 s). These are single-run values, and whether the difference is real is unknown.
- During the measurements, system swap grew from 1.2 to 4.1 GiB (a 24GB Mac).
- Both cancellations stopped about 16 s after entering denoise, and the next generation went through normally.

What was not simulated:

- **GPU speed.** The times are values on the M5 GPU, not times on real M1–M4 machines (real M3 Pro and M4 Max values are in the next section).
- **Installed memory.** Whether about 12 GiB of decoding fits on a 16GB Mac, and what is displayed when an 8GB Mac refuses, have not been confirmed.
- **The app's UI.** The app itself still recognises the machine as an M5, and the screen and defaults for the state where the int8 cache cannot be selected have not been seen. SSD streaming was specified from the API.
- **The parts of the plan estimate that differ by chip.** The linear layers of the video decoder and the way attention is executed follow `H3_NAX` and `H3_SDPA_MODE`, but the size of resident weights and so on remain M5 values.
- 512×512 at 5 seconds or more, large sizes, LoRA, speed modes, HyperFlow.

Records: `results.jsonl` and `app.log` in `m14/` (no TensorOps) and `m5ssd/` (with it) under `~/H3MacPi-models/diffusers-p0-run/`, the script that was run, `app_status_ssd.sh` (a copy of `app_status.sh` with `compute_mode: ssdStreaming` added to every setting), and the frame sheets `m14_sheet.jpg` and `m5ssd_sheet.jpg`.

### Check on real M3 Pro and M4 Max machines (November 20)

**On the two real machines without TensorOps, every generation that could be run succeeded. The M4 Max is only 1–17% slower than this M5's int8 cache, and the M3 Pro took 2.6–3.1× as long as the M4 Max. The peak on both was 10–12 GiB at the video VAE stage, matching the simulation in the previous section.** This is a record of running the 31 cases of `app_status.sh` on two Macs with the release build v0.10.2 (40). Each was run once.

| Item | M4 Max | M3 Pro |
|---|---|---|
| Mac | Mac16,9, 128 GB memory, macOS 26.6.2 | Mac15,7, 18 GB memory, macOS 27.2.1 |
| GPU | applegpu_g16s | applegpu_g15s |
| Date and time | 2026-11-20 11:48–14:30 | 2026-11-20 11:41–19:06 |
| Power | AC Power, low power 0 | AC Power, low power 0 |

How they were compared:

- The M5 values are from the "Results by setting" table in this document (development build `3707fa0`, November 19). Where not stated, the M5 compute method is the int8 cache. On the M3 Pro and M4 Max the int8 cache cannot be used, and the app chooses SSD streaming.
- The engine version differs. The v0.10.2 engine is the same as v0.10.0 for video generation (the only changes from v0.10.0 are how the still-image text encoder is read and skipping hidden files on exFAT and NTFS). `3707fa0` includes returning the text encoder's scratch buffer, splitting the FFN in SSD streaming, and adding the video decoder to the plan. Generation time has been confirmed not to change between v0.10.0 and `3707fa0` (the "Speed comparison with the release build v0.10.0" section). For memory, only the denoise stage is lower in `3707fa0`.
- The times are the same values as "Generation time" in the table (the value the app recorded in the video; for multiple videos and cancellations it is the total elapsed time). Memory is the maximum at the video VAE stage recorded by the engine.

| Setting | M5 (24GB) | M4 Max (128GB) | M3 Pro (18GB) | M4 Max ÷ M5 | M3 Pro ÷ M4 Max | Memory at the video VAE stage (M4 Max / M3 Pro) |
|---|---|---|---|---|---|---|
| Standard settings, resident | 14 min 35 s | 8 min 08 s | Refused (plan 43.9 GiB) | 0.56 | — | 10.32 GiB / — |
| Standard settings, int8 cache | 7 min 07 s | Not available | Not available | — | — | — |
| Standard settings, SSD streaming | 10 min 14 s | 7 min 57 s | 23 min 51 s | 0.78 | 3.00 | 11.00 / 10.25 GiB |
| Speed mode: fast | 4 min 39 s | 4 min 46 s | 13 min 38 s | 1.02 | 2.86 | 11.04 / 10.40 GiB |
| Speed mode: fastest | 3 min 26 s | 3 min 28 s | 9 min 51 s | 1.01 | 2.84 | 10.77 / 10.41 GiB |
| Fast mode (CCV) | 7 min 01 s | Not available | Not available | — | — | — |
| Square, small (256×256) | 1 min 30 s | 1 min 43 s | 4 min 27 s | 1.14 | 2.60 | 10.80 / 10.42 GiB |
| Landscape, medium (672×384) | 6 min 50 s | 7 min 42 s | 21 min 57 s | 1.13 | 2.85 | 10.82 / 10.46 GiB |
| Portrait, medium (384×672) | 6 min 52 s | 7 min 42 s | 21 min 54 s | 1.12 | 2.84 | 11.08 / 10.46 GiB |
| Landscape, large (960×544) | 17 min 48 s | 18 min 52 s | 53 min 11 s | 1.06 | 2.82 | 11.51 / 11.46 GiB |
| 10 seconds | 18 min 14 s | 19 min 10 s | 53 min 47 s | 1.05 | 2.81 | 10.68 / 10.76 GiB |
| Upscale 2× (512→1024), 3 seconds | 3 min 43 s | 4 min 11 s | 12 min 46 s | 1.12 | 3.05 | 11.08 / 10.95 GiB |
| 3 seconds (baseline) | 3 min 41 s | 4 min 10 s | 12 min 50 s | 1.13 | 3.07 | 11.76 / 11.08 GiB |
| SSD streaming, 3 seconds | (not measured) | 4 min 10 s | 12 min 50 s | — | 3.07 | 11.96 / 10.41 GiB |
| No reuse (reuse 1), 3 seconds | 6 min 06 s | 7 min 08 s | 22 min 15 s | 1.17 | 3.11 | 11.77 / 10.42 GiB |
| reuse 3, 3 seconds | 2 min 52 s | 3 min 11 s | 9 min 43 s | 1.11 | 3.04 | 12.06 / 10.41 GiB |
| DiT 40 layers, 3 seconds | 3 min 06 s | 3 min 27 s | 10 min 38 s | 1.11 | 3.08 | 11.61 / 10.42 GiB |
| First image, 3 seconds | 4 min 15 s | 4 min 43 s | 14 min 01 s | 1.11 | 2.97 | 10.63 / 11.48 GiB |
| First and last image, 3 seconds | 4 min 39 s | 5 min 10 s | 14 min 55 s | 1.11 | 2.88 | 11.70 / 10.11 GiB |
| Reference image (Ref2VA), 3 seconds | 4 min 15 s | 4 min 43 s | 13 min 59 s | 1.11 | 2.96 | 11.39 / 11.38 GiB |
| Making a RefMod | 4 s | 2 s | 3 s | — | — | — |
| Using a RefMod as reference, 3 seconds | 4 min 00 s | 4 min 27 s | 13 min 20 s | 1.11 | 2.99 | 11.84 / 11.36 GiB |
| Matching audio, 3 seconds | 3 min 49 s | 4 min 17 s | 12 min 55 s | 1.13 | 3.01 | 11.40 / 11.33 GiB |
| Continuing a video, 3 seconds | 5 min 06 s | 5 min 46 s | 17 min 05 s | 1.13 | 2.96 | 11.71 / 11.42 GiB |
| Chained generation (256×256, 16 seconds, 5 seconds each) | 6 min 46 s | 7 min 35 s | 19 min 42 s | 1.12 | 2.59 | 12.08 / 12.01 GiB |
| Two videos in a row, 3 seconds | 7 min 28 s | 8 min 26 s | 25 min 47 s | 1.13 | 3.05 | 11.66 / 11.38 GiB |
| Turbo LoRA (4 steps) + first image, 3 seconds | 1 min 57 s | Not registered | Not registered | — | — | — |
| DMAD LoRA (8 steps), 3 seconds | 3 min 16 s | Not registered | Not registered | — | — | — |
| HyperFlow H3 Flash, 3 seconds | 2 min 54 s | Not registered | Not registered | — | — | — |
| Showing intermediate previews, 3 seconds | 3 min 54 s | 4 min 11 s | 12 min 48 s | 1.07 | 3.06 | 10.87 / 10.57 GiB |
| Cancelled mid-generation | 17 s | 17 s | 18 s | — | — | — |
| Generating again after the cancellation, 3 seconds | 3 min 47 s | 4 min 11 s | 12 min 53 s | 1.10 | 3.08 | 10.92 / 10.56 GiB |

- **Time:** With each machine's default method (int8 cache on the M5, SSD streaming on the M4 Max), the M4 Max was 1.01–1.17×. For the standard setting with SSD streaming on both, the M4 Max was faster (0.78×). The M3 Pro was 2.59–3.11× the M4 Max for every setting; the standard 5-second setting took 23 min 51 s, and 960×544 at 5 seconds and 512×512 at 10 seconds took about 54 min.
- **Resident:** On the M4 Max it was not faster than SSD streaming (8 min 08 s and 7 min 57 s). The peak was 39.77 GiB (denoise; 38.19 GiB when loading the DiT), and the plan estimated 43.9 GiB. On the M3 Pro (18GB) the planned 43.9 GiB exceeds installed memory, so it refused before generating (as intended).
- **Video VAE time:** The video VAE stage was 40.1 s on the M5, 32.7 s on the M4 Max and 87.5 s on the M3 Pro at 512×512, 3 seconds, and 72.8 s, 56.6 s and 151.9 s for the standard setting with SSD streaming (5 seconds). Even with F32 weights, the M4 Max is faster than the M5 with int8. The simulation in the previous section (about 3.2× when TensorOps is turned off on the M5) is a value on the M5 GPU and did not apply to the M4 Max.
- **Memory:** The video VAE stage was 10.32–12.08 GiB on the M4 Max and 10.11–12.01 GiB on the M3 Pro, and was the whole-process peak for every setting (except resident on the M4 Max). For the first video after launch, usage just before entering the video VAE was 0.38 GiB (M3 Pro) and 0.49 GiB (M4 Max), and the peaks were 10.25 GiB and 10.32 GiB. From the second video on, usage just before was 0.96–3.29 GiB and the peaks rose too. We believe this is the same phenomenon as the "Memory" section above, where freed regions remain after repeated generations, but it has not been confirmed on the two machines. The v0.11.0 plan estimates this at 12.0 GiB (video decoder). The first video after launch fits with 1.7 GiB to spare, and the largest value after repeated generations, 12.08 GiB (M4 Max, chained generation), exceeded this by 0.08 GiB. The v0.10.2 plan did not count the video decoder and estimated 5.5–8.7 GiB.
- **Swap:** On the M3 Pro it grew from 0.8 GiB to a maximum of 3.1 GiB, but generation did not stop. On the M4 Max it was 9.2 GiB before the resident generation and 26.5 GiB after, and stayed there afterwards. With a peak of 39.77 GiB on a 128GB Mac, it would not normally grow this far. Whether other apps were using memory at the same time cannot be told from the records.
- **Output:** Within the same Mac, the latents matched byte for byte. The 3-second baseline, SSD streaming at 3 seconds, 2× upscale, the first of two videos in a row, showing intermediate previews and the generation after the cancellation are `3a2d500632e9627c` on the M4 Max and `379e21415fb6a5b8` on the M3 Pro. On the M4 Max, the resident and SSD streaming standard settings also matched (`a4b02729b8f86248`). Between Macs they did not match even for the same setting (including between the M3 Pro and M4 Max, which go through the same path). We believe this is because the GPU generation changes the order of computation and rounding, but it has not been confirmed.
- **What was not available:** The int8 cache and fast mode (CCV) were not available on either Mac. The int8 cache requires TensorOps (`MTLGPUFamilyApple10`) and CCV requires the Neural Accelerator (`ccv_attention_supported`), and both behaved as intended. LoRA and HyperFlow were not registered on either Mac, so they were not tried.
- **M3 Pro log:** "Failed to import MPS module" appeared 92 times (macOS 27.2.1; it does not appear on the M4 Max or this M5). It is not emitted by the app or engine code. All generations succeeded.
- Both cancellations stopped about 16 s after entering denoise, and the next generation went through normally.

What has not been confirmed:

- **The video.** Only the records and logs were received; the video files were not viewed.
- **Versions after v0.11.0.** Only v0.10.2 was run on the two machines.
- **M1 and M2, and 16GB and 8GB Macs.**
- **Repeated runs of the same setting.** The times are single-run values.

Records: `~/H3MacPi-result/m4max-128g/` (`results-m4max.jsonl`, `app-m4max.log`), `~/H3MacPi-result/m3-18g/` (`results.jsonl`, `app.log`).

### Memory

- **Shortly after launch, the peak is about 5.0–5.4 GiB and is at the video VAE stage** (int8 cache, SSD streaming, speed modes, sizes up to medium). The plan display is 5.2 GiB.
- **Resident is 20.2 GiB and HyperFlow (which runs resident) is 15.8 GiB**, larger by the amount of loading all the DiT weights. The plan estimates 23.2 GiB and 18.9 GiB respectively.
- **When generations are repeated with the app left running, memory while not generating increased.** Right after launch it was 0.08 GiB, after one video 0.84–0.95 GiB, after making a 960×544 video 2.11 GiB, and afterwards it stayed at 2.33–2.39 GiB. When checked partway through, 2.1 GiB was macOS malloc holding on to large freed regions ("Malloc Large (empty)" in `vmmap`; the contents are compressed or in swap). It is the same phenomenon as the text encoder scratch buffer fixed in section 12.6, and it is happening in a different area, such as the decoded frames.
- The peaks of later generations rose by that amount. Even for the same 512×512, 3 seconds, the video VAE stage became 6.4–7.0 GiB and the text encoder stage 7.2–7.5 GiB (shortly after launch they are about 5.2 GiB and about 4.9 GiB).
- It does not keep growing. After chained generation it returned to 0.83 GiB, and afterwards it was 1.0–1.4 GiB.
- **The plan estimate does not count this.** The estimate is a value for a newly launched process, and the measurements after repeated generations exceeded the estimate by up to about 2 GiB (video VAE: 7.0 against a plan of 5.2; text encoder: 7.5 against a plan of 5.4). On a 24GB Mac the verdict does not change, but on a 16GB Mac the margin shrinks by that amount.

### Features

- Every input type (first image, first and last image, reference image, RefMod, matching audio, continuing a video) worked. For RefMod, making it from a reference image (3.5 s) was also checked.
- Chained generation (256×256, 16 seconds, 5 seconds each) produced one joined video (396 frames, 16.5 s). Two videos in a row produced two videos, and the second video's seed was random.
- 2× upscale produced a video with 512×512 turned into 1024×1024.
- For intermediate previews, images could be obtained during denoise.
- Cancellation stopped 16 s after entering denoise, no video was left behind, and the next generation went through normally.
- HyperFlow is only accepted when reuse is 1. Specifying 2 made the API refuse with a reason (this was a mistake in the initial specification; it was rerun with 1 and succeeded. The rerun was the first video right after restarting the app).
- Because the same prompt was used throughout, the text encoder was skipped for generations with the same input (conditioning cache). It ran for settings with changed input and took about 6.6 s.

### What has not been confirmed

- UI operation and display. Everything was driven from the API.
- 15-second videos, 768×768, and 960×544 at 10 seconds or more. They are not included because they take too long.
- AI upscaling (SwiftVR, SeedVR2, Open-H3), still images (still images were checked separately. `DIFFUSERS_FFN_SPLIT.md` section 14), creating the int8 cache, importing models.
- Stacking multiple LoRAs, generations that use video or audio as references, custom clips.
- The signed app, and launching with settings inherited from the installed app. It was run from a detached copy.
- Real M1 and M2 machines, and 16GB and 8GB Macs (the no-TensorOps configuration was simulated on this M5. Real M3 Pro (18GB) and M4 Max (128GB) machines were checked with v0.10.2. Previous section).
- Repeated runs of the same setting. The times are single-run values and vary with temperature and other load.

### Candidates for next changes

1. Return large temporary areas such as decoded frames to the system as well (the same method as section 12.6). The 2.3 GiB while not generating is expected to fall to about 0.9 GiB, and the peak after repeated generations by about 1.5 GiB. The effect is unmeasured.
2. Revisit the plan estimate to match measurements in the app process. If 1 is done first, the difference becomes smaller.
3. Decide whether to keep resident selectable on 24GB Macs. On this Mac it is slower than the int8 cache and uses swap.

## Results by setting

Unless otherwise stated, the settings are 512×512, 5 seconds, 20 steps, reuse 2, quality first (the form and API defaults). Where not stated, the compute method is the Mac's default (the int8 cache on Macs where it can be used), and the method actually used is in the "Settings actually used" table. The prompt and seed (7) are the same for all.

- **Generation time**: the value the app recorded in the video (from the start of generation to export). For multiple videos it is the total elapsed time.
- **Peak**: the maximum memory usage of the app during generation (phys_footprint) and the stage it occurred in.
- **Plan**: the peak the engine estimated before generation.

| Setting | Result | Generation time | Of which text | Of which denoise | Of which VAE and export | Peak | Plan | Output |
|---|---|---|---|---|---|---|---|---|
| Standard settings, resident | Success | 14 min 35 s | 6 s | 13 min 17 s | 1 min 11 s | 20.23 GiB (DiT load) | 23.2 GiB (DiT) | 512×512, 124 frames (5.2 s), with audio |
| Standard settings, int8 cache (API default) | Success | 7 min 07 s | 0 s | 5 min 57 s | 1 min 09 s | 5.18 GiB (video VAE) | 5.2 GiB (video decoder) | 512×512, 124 frames (5.2 s), with audio |
| Standard settings, SSD streaming | Success | 10 min 14 s | 0 s | 9 min 00 s | 1 min 13 s | 5.22 GiB (video VAE) | 5.9 GiB (DiT) | 512×512, 124 frames (5.2 s), with audio |
| Speed mode: fast | Success | 4 min 39 s | 0 s | 3 min 26 s | 1 min 13 s | 5.04 GiB (video VAE) | 5.2 GiB (video decoder) | 512×512, 124 frames (5.2 s), with audio |
| Speed mode: fastest | Success | 3 min 26 s | 0 s | 2 min 14 s | 1 min 12 s | 5.15 GiB (video VAE) | 5.2 GiB (video decoder) | 512×512, 124 frames (5.2 s), with audio |
| Fast mode (CCV) | Success | 7 min 01 s | 0 s | 5 min 51 s | 1 min 09 s | 5.08 GiB (video VAE) | 5.2 GiB (video decoder) | 512×512, 124 frames (5.2 s), with audio |
| Square, small (256×256) | Success | 1 min 30 s | 0 s | 1 min 18 s | 12 s | 5.39 GiB (video VAE) | 5.2 GiB (video decoder) | 256×256, 124 frames (5.2 s), with audio |
| Landscape, medium (672×384) | Success | 6 min 50 s | 0 s | 5 min 49 s | 1 min 01 s | 5.22 GiB (video VAE) | 5.2 GiB (video decoder) | 672×384, 124 frames (5.2 s), with audio |
| Portrait, medium (384×672) | Success | 6 min 52 s | 0 s | 5 min 50 s | 1 min 01 s | 5.13 GiB (video VAE) | 5.2 GiB (video decoder) | 384×672, 124 frames (5.2 s), with audio |
| Landscape, large (960×544) | Success | 17 min 48 s | 0 s | 15 min 56 s | 1 min 52 s | 5.30 GiB (video VAE) | 6.3 GiB (DiT) | 960×544, 124 frames (5.2 s), with audio |
| 10 seconds | Success | 18 min 14 s | 0 s | 15 min 58 s | 2 min 15 s | 6.45 GiB (video VAE) | 6.3 GiB (DiT) | 512×512, 243 frames (10.1 s), with audio |
| Upscale 2× (512→1024), 3 seconds | Success | 3 min 43 s | 0 s | 3 min 02 s | 41 s | 6.40 GiB (video VAE) | 5.2 GiB (video decoder) | 1024×1024, 73 frames (3.0 s), with audio |
| 3 seconds (baseline for the comparisons below) | Success | 3 min 41 s | 0 s | 3 min 00 s | 41 s | 6.61 GiB (video VAE) | 5.2 GiB (video decoder) | 512×512, 73 frames (3.0 s), with audio |
| No reuse (reuse 1), 3 seconds | Success | 6 min 06 s | 0 s | 5 min 24 s | 41 s | 6.62 GiB (video VAE) | 5.2 GiB (video decoder) | 512×512, 73 frames (3.0 s), with audio |
| reuse 3, 3 seconds | Success | 2 min 52 s | 0 s | 2 min 11 s | 41 s | 6.73 GiB (video VAE) | 5.2 GiB (video decoder) | 512×512, 73 frames (3.0 s), with audio |
| DiT 40 layers, 3 seconds | Success | 3 min 06 s | 0 s | 2 min 25 s | 41 s | 6.65 GiB (video VAE) | 5.2 GiB (video decoder) | 512×512, 73 frames (3.0 s), with audio |
| First image, 3 seconds | Success | 4 min 15 s | 8 s | 3 min 24 s | 43 s | 7.22 GiB (text encoder) | 5.4 GiB (text encoder) | 512×512, 73 frames (3.0 s), with audio |
| First and last image, 3 seconds | Success | 4 min 39 s | 8 s | 3 min 44 s | 46 s | 7.34 GiB (text encoder) | 5.5 GiB (text encoder) | 512×512, 73 frames (3.0 s), with audio |
| Reference image (Ref2VA), 3 seconds | Success | 4 min 15 s | 8 s | 3 min 23 s | 43 s | 7.25 GiB (text encoder) | 5.4 GiB (text encoder) | 512×512, 73 frames (3.0 s), with audio |
| Making a RefMod (from a reference image) | Success | 4 s | — | — | — | 3.63 GiB (sampled value) | — | — |
| Using a RefMod as reference, 3 seconds | Success | 4 min 00 s | 7 s | 3 min 11 s | 41 s | 7.18 GiB (text encoder) | 5.2 GiB (video decoder) | 512×512, 73 frames (3.0 s), with audio |
| Matching audio, 3 seconds | Success | 3 min 49 s | 7 s | 3 min 01 s | 41 s | 7.18 GiB (text encoder) | 5.2 GiB (video decoder) | 512×512, 73 frames (3.0 s), with audio |
| Continuing a video (continuation of base_3s), 3 seconds | Success | 5 min 06 s | 7 s | 4 min 18 s | 41 s | 7.17 GiB (text encoder) | 5.2 GiB (video decoder) | 512×512, 73 frames (3.0 s), with audio |
| Chained generation (256×256, 16 seconds, 5 seconds each) | Success | 6 min 46 s | 27 s | 5 min 34 s | 45 s | 7.54 GiB (text encoder) | 5.2 GiB (video decoder) | 256×256, 396 frames (16.5 s), with audio |
| Two videos in a row, 3 seconds | Success | 7 min 28 s | 7 s | 5 min 58 s | 1 min 22 s | 5.61 GiB (text encoder) | 5.2 GiB (video decoder) | 512×512, 73 frames (3.0 s), with audio, plus 1 more |
| Turbo LoRA (4 steps) + first image, 3 seconds | Success | 1 min 57 s | 10 s | 1 min 01 s | 46 s | 5.95 GiB (text encoder) | 6.5 GiB (DiT) | 512×512, 73 frames (3.0 s), with audio |
| DMAD LoRA (8 steps), 3 seconds | Success | 3 min 16 s | 9 s | 2 min 25 s | 41 s | 5.85 GiB (text encoder) | 6.4 GiB (DiT) | 512×512, 73 frames (3.0 s), with audio |
| HyperFlow H3 Flash (a different model, 6 steps, reuse 1), 3 seconds | Success | 2 min 54 s | 6 s | 2 min 05 s | 42 s | 15.76 GiB (DiT load) | 18.9 GiB (DiT) | 512×512, 73 frames (3.0 s), with audio |
| Showing intermediate previews, 3 seconds | Success | 3 min 54 s | 7 s | 3 min 06 s | 41 s | 5.81 GiB (text encoder) | 5.2 GiB (video decoder) | 512×512, 73 frames (3.0 s), with audio |
| Cancelled mid-generation | Could be cancelled | 17 s | 0 s | 16 s | 0 s | 3.20 GiB (denoise) | 5.2 GiB (video decoder) | — |
| Generating again after the cancellation, 3 seconds | Success | 3 min 47 s | 0 s | 3 min 05 s | 42 s | 5.56 GiB (video VAE) | 5.2 GiB (video decoder) | 512×512, 73 frames (3.0 s), with audio |

## Memory by stage

The maximum recorded by the engine for each stage (GiB). For settings that make multiple videos, the maximum for each stage. "Before generation" and "After generation" are the app's usage while not generating (5 seconds after generation).

| Setting | Text encoder | Denoise | Video VAE | Export | Before generation | After generation | Swap (before → after) |
|---|---|---|---|---|---|---|---|
| Standard settings, resident | 4.87 | 19.99 | 4.91 | 1.10 | 0.08 | 0.84 | 4.5→6.4 |
| Standard settings, int8 cache (API default) | — | 3.15 | 5.18 | 0.94 | 0.84 | 0.90 | 6.4→5.8 |
| Standard settings, SSD streaming | — | 4.91 | 5.22 | 0.95 | 0.90 | 0.91 | 5.8→5.3 |
| Speed mode: fast | — | 3.31 | 5.04 | 0.95 | 0.91 | 0.91 | 5.3→5.2 |
| Speed mode: fastest | — | 3.32 | 5.15 | 0.96 | 0.91 | 0.92 | 5.2→5.2 |
| Fast mode (CCV) | — | 3.47 | 5.08 | 0.96 | 0.92 | 0.92 | 5.2→5.9 |
| Square, small (256×256) | — | 2.42 | 5.39 | 2.54 | 0.92 | 0.94 | 5.9→5.9 |
| Landscape, medium (672×384) | — | 3.22 | 5.22 | 0.98 | 0.94 | 0.95 | 5.9→5.6 |
| Portrait, medium (384×672) | — | 3.22 | 5.13 | 0.98 | 0.95 | 0.95 | 5.6→5.4 |
| Landscape, large (960×544) | — | 4.30 | 5.30 | 2.15 | 0.95 | 2.11 | 5.4→5.1 |
| 10 seconds | — | 5.46 | 6.45 | 2.16 | 2.11 | 2.12 | 5.1→5.0 |
| Upscale 2× (512→1024), 3 seconds | — | 3.98 | 6.40 | 2.39 | 2.12 | 2.33 | 5.0→5.0 |
| 3 seconds (baseline for the comparisons below) | — | 4.19 | 6.61 | 3.59 | 2.33 | 2.33 | 5.0→5.7 |
| No reuse (reuse 1), 3 seconds | — | 4.19 | 6.62 | 3.32 | 2.33 | 2.33 | 5.7→5.6 |
| reuse 3, 3 seconds | — | 4.19 | 6.73 | 3.59 | 2.33 | 2.33 | 5.6→5.6 |
| DiT 40 layers, 3 seconds | — | 4.20 | 6.65 | 3.46 | 2.33 | 2.34 | 5.6→5.5 |
| First image, 3 seconds | 7.22 | 4.69 | 6.69 | 3.64 | 2.34 | 2.37 | 5.5→5.5 |
| First and last image, 3 seconds | 7.34 | 4.77 | 6.75 | 3.53 | 2.37 | 2.38 | 5.5→5.4 |
| Reference image (Ref2VA), 3 seconds | 7.25 | 4.72 | 6.66 | 3.49 | 2.38 | 2.38 | 5.4→5.4 |
| Making a RefMod (from a reference image) | — | — | — | — | 2.38 | — | 5.4→0.0 |
| Using a RefMod as reference, 3 seconds | 7.18 | 4.69 | 6.70 | 3.66 | 2.38 | 2.39 | 5.4→5.4 |
| Matching audio, 3 seconds | 7.18 | 4.79 | 6.61 | 3.39 | 2.39 | 2.39 | 5.4→5.3 |
| Continuing a video (continuation of base_3s), 3 seconds | 7.17 | 4.46 | 6.68 | 3.57 | 2.39 | 2.39 | 5.3→5.2 |
| Chained generation (256×256, 16 seconds, 5 seconds each) | 7.54 | 4.24 | 7.00 | 3.24 | 2.39 | 0.83 | 5.2→5.1 |
| Two videos in a row, 3 seconds | 5.61 | 2.91 | 5.40 | 2.28 | 0.83 | 1.09 | 5.1→5.1 |
| Turbo LoRA (4 steps) + first image, 3 seconds | 5.95 | 4.61 | 5.30 | 2.27 | 1.09 | 1.06 | 5.1→5.0 |
| DMAD LoRA (8 steps), 3 seconds | 5.85 | 4.65 | 5.33 | 2.12 | 1.06 | 1.03 | 5.0→5.1 |
| HyperFlow H3 Flash (a different model, 6 steps, reuse 1), 3 seconds | 4.82 | 15.68 | 4.96 | 0.63 | 0.08 | 0.59 | 4.8→6.6 |
| Showing intermediate previews, 3 seconds | 5.81 | 3.28 | 5.77 | 2.45 | 1.03 | 1.35 | 5.1→5.1 |
| Cancelled mid-generation | — | 3.20 | — | — | 1.35 | 1.35 | 5.1→5.1 |
| Generating again after the cancellation, 3 seconds | — | 3.19 | 5.56 | 1.42 | 1.35 | 1.35 | 5.1→4.8 |

## Settings actually used

The values the app recorded in the video.

| Setting | Compute method | Speed mode | reuse | Steps | Frames | CCV calls | Latent SHA-256 (first 16 digits) |
|---|---|---|---|---|---|---|---|
| Standard settings, resident | resident | quality | 2 | 20 | 124 | 0 | `d4585310a58be227` |
| Standard settings, int8 cache (API default) | attentionCache | quality | 2 | 20 | 124 | 0 | `d4585310a58be227` |
| Standard settings, SSD streaming | ssdStreaming | quality | 2 | 20 | 124 | 0 | `1165f1094f19be97` |
| Speed mode: fast | attentionCache | fast | 1 | 20 | 124 | 0 | `51c1a83cfab483f6` |
| Speed mode: fastest | attentionCache | fastest | 1 | 20 | 124 | 0 | `6208df38141f047a` |
| Fast mode (CCV) | attentionCache | quality | 2 | 20 | 124 | 550 | `82b40c45a24238d6` |
| Square, small (256×256) | attentionCache | quality | 2 | 20 | 124 | 0 | `d7f5d5d59c896d79` |
| Landscape, medium (672×384) | attentionCache | quality | 2 | 20 | 124 | 0 | `07e6dde7832778b6` |
| Portrait, medium (384×672) | attentionCache | quality | 2 | 20 | 124 | 0 | `e8bfedfb4c904d34` |
| Landscape, large (960×544) | attentionCache | quality | 2 | 20 | 124 | 0 | `b67c13ff51d3a4fc` |
| 10 seconds | attentionCache | quality | 2 | 20 | 243 | 0 | `74b26aa545194fd1` |
| Upscale 2× (512→1024), 3 seconds | attentionCache | quality | 2 | 20 | 73 | 0 | `a037ef72c0e475b2` |
| 3 seconds (baseline for the comparisons below) | attentionCache | quality | 2 | 20 | 73 | 0 | `a037ef72c0e475b2` |
| No reuse (reuse 1), 3 seconds | attentionCache | quality | 1 | 20 | 73 | 0 | `385564a0b42e6bed` |
| reuse 3, 3 seconds | attentionCache | quality | 3 | 20 | 73 | 0 | `5123cd55ca3161f7` |
| DiT 40 layers, 3 seconds | attentionCache | quality | 2 | 20 | 73 | 0 | `9a9b1c4c66506cd7` |
| First image, 3 seconds | attentionCache | quality | 2 | 20 | 73 | 0 | `7649df40abbc2b5e` |
| First and last image, 3 seconds | attentionCache | quality | 2 | 20 | 73 | 0 | `9be595168961b177` |
| Reference image (Ref2VA), 3 seconds | attentionCache | quality | 2 | 20 | 73 | 0 | `db4610c81ef131bb` |
| Using a RefMod as reference, 3 seconds | attentionCache | quality | 2 | 20 | 73 | 0 | `c7db7d7312479409` |
| Matching audio, 3 seconds | attentionCache | quality | 2 | 20 | 73 | 0 | `7a12355457f979e1` |
| Continuing a video (continuation of base_3s), 3 seconds | attentionCache | quality | 2 | 20 | 73 | 0 | `c4e69d8d7ba980dc` |
| Chained generation (256×256, 16 seconds, 5 seconds each) | attentionCache | quality | 2 | 20 | 396 | 0 | `6ace3ac4128e13e7` |
| Two videos in a row, 3 seconds | attentionCache | quality | 2 | 20 | 73 | 0 | `a037ef72c0e475b2` |
| Turbo LoRA (4 steps) + first image, 3 seconds | attentionCache | quality | 2 | 4 | 73 | 0 | `071de0b8684a5797` |
| DMAD LoRA (8 steps), 3 seconds | attentionCache | quality | 1 | 8 | 73 | 0 | `359bff2d706de2f4` |
| HyperFlow H3 Flash (a different model, 6 steps, reuse 1), 3 seconds | resident | quality | 1 | 6 | 73 | 0 | `b154427fb7a38851` |
| Showing intermediate previews, 3 seconds | attentionCache | quality | 2 | 20 | 73 | 0 | `a037ef72c0e475b2` |
| Generating again after the cancellation, 3 seconds | attentionCache | quality | 2 | 20 | 73 | 0 | `a037ef72c0e475b2` |

## Video check

A sheet with the middle frame of each video, arranged from top left to right in the following order (`~/H3MacPi-models/appstatus/contact_sheet.jpg`).

1. Standard settings, resident
2. Standard settings, int8 cache (API default)
3. Standard settings, SSD streaming
4. Speed mode: fast
5. Speed mode: fastest
6. Fast mode (CCV)
7. Square, small (256×256)
8. Landscape, medium (672×384)
9. Portrait, medium (384×672)
10. Landscape, large (960×544)
11. 10 seconds
12. Upscale 2× (512→1024), 3 seconds
13. 3 seconds (baseline for the comparisons below)
14. No reuse (reuse 1), 3 seconds
15. reuse 3, 3 seconds
16. DiT 40 layers, 3 seconds
17. First image, 3 seconds
18. First and last image, 3 seconds
19. Reference image (Ref2VA), 3 seconds
20. Using a RefMod as reference, 3 seconds
21. Matching audio, 3 seconds
22. Continuing a video (continuation of base_3s), 3 seconds
23. Chained generation (256×256, 16 seconds, 5 seconds each)
24. Two videos in a row, 3 seconds
25. Turbo LoRA (4 steps) + first image, 3 seconds
26. DMAD LoRA (8 steps), 3 seconds
27. HyperFlow H3 Flash (a different model, 6 steps, reuse 1), 3 seconds
28. Showing intermediate previews, 3 seconds
29. Generating again after the cancellation, 3 seconds

## Where the records are

`~/H3MacPi-models/appstatus`: `results.jsonl` (one line per record), `app.log` (app and engine output), `home/` (the detached home; projects, videos, latents).

The M3 Pro and M4 Max records are in `m3-18g/` and `m4max-128g/` under `~/H3MacPi-result/` (`results.jsonl` and `app.log` respectively; the videos are not included).
