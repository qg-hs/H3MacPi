# Study of H3-Tiny and P0 (How to Skip Blocks)

English | [简体中文](H3_TINY_PLAN.zh-Hans.md) | [繁體中文](H3_TINY_PLAN.zh-HK.md)

H3-Tiny (fuyi25/MiniMax-H3-Tiny, released 2026-11-19) turns the 33B DiT of MiniMax H3 into 17B and 14B through structural pruning. The code is Apache 2.0, the weights are under the MiniMax H3 Community License. This note covers a study of a plan to bring it into H3MacPi (chapter 1), and experiment P0, which applies only that method to the existing H3 and pi-H3 (chapter 2).

## 1. Study (2026-11-30, from the published code, the beginning of the Hugging Face files, and this repository. The weights were not downloaded)

- **Distributed artifacts** (`H3-Tiny/MiniMax-H3-Tiny-ComfyUI`): 17B Ref2VA, 17B FL2VA/T2VA, 17B FewStep Ref2VA, 14B OKD Ref2VA. Each in BF16 (28–34 GB) and INT8 ConvRot (group 256, 15–18 GB). The 14B FewStep is unreleased. FewStep is Ref2VA only.
- **How it was made**: AdaLN approximated at rank 8, 8 of the 50 blocks (**6–11, 13, 15**, 0-based) removed (no training). The 14B narrows the FFN to 9792 and is distilled from the 33B. The impact of each block (90th percentile of 1 − cos(input, output)) was measured separately for video and audio tokens, and the 12 blocks that audio relies on (0, 2, 3, 5, 17, 39, 40, 45–49) are kept (`assets/blocks.png`).
- **File layout**: Blocks are renumbered compactly to 0–41 (original numbers: 0–5 → 0–5, 6 → 12, 7 → 14, 8–41 → 16–49). There is `h3tiny` metadata (JSON: source, adaln, fewstep).
  - 17B (50 steps): curve-type AdaLN (`adaln_t_table` F32 [1025, 16], projection [96768, 16]). Within the range of the current curve-type loading.
  - 17B FewStep: `blocks.N.adaln_proj.linear_1` [8, 2688] and `linear_2` [96768, 8] (no activation in between), `r_time_embedder`, and the final layer's AdaLN is dense [10752, 2688]. The time is `E_t(t) + E_r(r − t)` (unlike HyperFlow's `E_t(t) + gate·(E_r(r) − E_t(t))`, `E_r(0)` is added even when the conditioning row is r = t). The steps are `linspace(1, 0, N+1)`, video shift 12 and audio shift 3 (same as `h3_serving_schedule_build_shifted`), Euler, no CFG, 4 steps or more (default 6).
  - 14B INT8: The FFN is zero-padded to 9984 (a multiple of 256). The Token Refiner FFN remains 14336.
- **Where the current engine stops**: Without the two-time keys it hard-codes 50 blocks (`h3_hyperflow_inspect`). LoRA, the layer-count setting, and `H3_DIT_SKIP_BLOCKS` all assume the original 50 numbering. The FFN is a constant (`h3_dit_private.h`, 6 DiT files, about 80 places).
- **Assessment**: The 17B (50 steps) is almost the same as "H3 with 8 blocks skipped", and what you gain by adopting it is smaller files. What is new is FewStep (redistilled). For speed, 42 blocks × 6 steps = 252 passes, more than pi-H3's 4 steps (200). With the int8 cache the DiT weights are not resident, so reducing blocks barely changes peak memory (8.13 and the measurements below).

## 2. P0: Skipping H3-Tiny's 8 blocks in the existing H3 and pi-H3 (2026-11-30)

**Conditions**: 24 GB M5, development build from `tools/perf/app_status.sh` (`--port=8421`, pi-H3 int8 ConvRot adapter as `--lora`). Model MiniMax-H3 GGUF, int8 cache, reuse 1. The prompt is the same as 8.13/8.14: "A small orange cat plays with a ball of yarn on a wooden floor in soft afternoon light. Static camera, gentle movement. Soft room ambience, no speech, no music.". pi-H3 is 672×384, 5 seconds, seed 42; regular H3 is 256×256, 5 seconds, 20 steps, seed 7.

- Configurations: 50 layers / 43 and 42 layers in HyperFlow order (layer-count setting, `hyperflow_drop_order`) / H3-Tiny's 8 (`H3_DIT_SKIP_BLOCKS=6,7,8,9,10,11,13,15`).
- Engines: **fef7ab2** (same as 8.13/8.14; pi-H3 audio uses audio shift 3), and for confirmation **v0.13.0** (the default that puts pi-H3 audio on the video schedule; only 2 pi-H3 scenes).
- Reproducibility: With fef7ab2, the latent hashes for 50 layers and HyperFlow 43 layers match the 11/22 records (cat4 1b9745297c3c7a3e, 1c62d12d382616b9; cat2 70d742486c29b0eb, 1a8f8be544d7fdcf; regular H3 50 layers 3824f0c09fa8d4e9).
- Records are in `~/H3MacPi-models/h3tiny-p0/` (`run*/results.jsonl`, measurements `analysis*/measures.json`, sheets of spectrograms and frames `analysis/sheet_spec.jpg`, `sheet_spec_depth.jpg`, `sheet_frames_*.jpg`, `analysis13/sheet_*_v13.jpg`).

### 2.1 Audio (RMS, clipping = share of |x| ≥ 0.999, share of energy above 4 kHz, spectrogram shape)

| Scene | 50 | HyperFlow 43 | HyperFlow 42 | **H3-Tiny 42** |
|---|---|---|---|---|
| pi-H3 cat 4 steps (fef7ab2) | -16.3 dB, 0% | -5.3 dB, 6.2%. Band-like sound | -5.1 dB, 7.1%. Band-like sound | **-12.4 dB, 0%. Same shape as 50** |
| pi-H3 cat 2 steps (fef7ab2) | -11.5 dB, 0% | -8.1 dB, 0.7%. Band-like | -8.0 dB, 0.7%. Band-like | **-11.4 dB, 0%. Same shape as 50** |
| regular H3 cat 20 steps (fef7ab2) | -46.2 dB, above 4 kHz 11% | -18.5 dB. Broadband noise and bands | -24.0 dB. Also broken | **-41.7 dB, above 4 kHz 23%. Same shape as 50 (slightly louder)** |
| pi-H3 cat 4 steps (v0.13.0) | -23.8 dB, 0% | — | -7.1 dB, 1.6%. Noise and bands | **-14.8 dB, 0%. Same shape as 50 (even the pause positions match)** |
| pi-H3 cat 2 steps (v0.13.0) | -22.1 dB, 0% | — | -9.3 dB, 0.2%. Band-like | **-19.5 dB, 0%. Not broken, but the 2 prominent sounds present in 50 are missing** |

- The HyperFlow order breaks in every scene at 42 and 43 layers (consistent with 8.14's "breaks at 45 layers"). H3-Tiny's 8 show no broken shape in any of the 5 scenes at the same 42 layers.
- However, H3-Tiny 42 is louder than 50 layers (2.6–9 dB; v0.13.0 4 steps is the largest). In regular H3, above 4 kHz increased from 11% to 23%.

### 2.2 Picture (frames at 3.5 s and 1 s, PSNR / SSIM against 50 layers. Closeness, not quality)

| Scene | HyperFlow 43 | HyperFlow 42 | H3-Tiny 42 |
|---|---|---|---|
| pi-H3 4 (fef7ab2) | 15.5 dB / 0.68 | 14.5 / 0.66 | **18.6 / 0.74** |
| pi-H3 2 (fef7ab2) | 17.3 / 0.64 | 17.0 / 0.63 | **18.3 / 0.64** |
| regular H3 (fef7ab2) | 17.0 / 0.69 | 17.2 / 0.71 | **18.8 / 0.69** |
| pi-H3 4 (v0.13.0) | — | 14.6 / 0.65 | **19.0 / 0.74** |
| pi-H3 2 (v0.13.0) | — | 16.9 / 0.64 | **18.4 / 0.66** |

- None of them break down. Cat, yarn, floor, afternoon light, as the prompt says. In pi-H3, the HyperFlow order swaps the cat's orientation and the yarn position left to right. H3-Tiny 42 keeps the 50-layer composition (cat facing left, yarn on the left) (the yarn color sometimes changes). Regular H3 is 256×256, and every 42/43-layer version makes the cat smaller and drifts away from 50 layers.

### 2.3 Speed and memory (fef7ab2, same time window. Denoise stage = DiT / total)

| Scene | 50 | HyperFlow 43 | HyperFlow 42 | H3-Tiny 42 |
|---|---|---|---|---|
| pi-H3 4 | 119.6 / 128.0 s | 102.6 / 110.3 | 99.5 / 107.7 | 102.1 / 109.8 (DiT -14.6%, total -14.2%) |
| pi-H3 2 | 59.3 / 67.5 | 51.3 / 59.0 | 50.1 / 57.8 | 50.4 / 58.6 (-15.0%, -13.2%) |
| regular H3 | 126.6 / 138.7 | 109.0 / 120.6 | 106.3 / 117.9 | 107.4 / 119.5 (-15.2%, -13.8%) |

- At 42 layers, speed is the same whichever blocks you skip (differences of 1–3%, and H3-Tiny was a different app launch). Close to the theoretical -16%. With v0.13.0 too, pi-H3 4 steps 121.3 → 103.2 s (DiT -14.9%), 2 steps 58.9 → 50.5 s (-14.3%).
- The audio VAE (about 1.1 s), the pixel head (3.8–4.4 s), and loading the regular H3 video VAE (about 9.8 s) are unchanged.
- Peak memory (phys_footprint) is 3.8–4.8 GiB with no trend by layer count (with the int8 cache the DiT weights are not resident; same as 8.13).

### 2.4 40 layers and 38 layers (adding the next least impactful blocks from the H3-Tiny chart)

- 40 layers = 6–15 (adding 12 and 14): pi-H3 4 steps -7.1 dB with 3.4% clipping; 2 steps has the same volume but band-like sound; regular H3 has 68% noise above 4 kHz. **All 3 scenes break.**
- 38 layers = 6–16 and 21: breaks further (regular H3 -11.1 dB, 1.4% clipping).
- Speed: DiT -18–22% at 40 layers, -24–25% at 38 layers. With this way of adding, no path was found to go below 42 layers while keeping audio. 12 and 14 are small by 1 − cos but they do affect audio. 41 layers (one of 12 or 14) has not been tried.

### 2.5 What we learned

- **At the same 42 layers, H3-Tiny's 8 are clearly better than the HyperFlow order.** Audio shows no broken shape in any of the 5 scenes (the HyperFlow order breaks in all of them), and the picture is closer to the 50-layer composition. Speed is the same.
- This is grounds for changing the drop order of the layer-count setting. Currently it is "holds up to 47 layers, noise at 45", so the usable range should extend to 42 layers. Below 42, however, it breaks down.
- Not confirmed: the only scene is the cat (1 run each, 1 seed). Not listened to by ear (numbers and spectrograms only). Human speech, mouth movement (Whisper transcription, lip sync), music, reference images, SSD streaming and residency, and M1–M4 have not been tried. We do not know why the sound is louder than 50 layers. The order in which to drop the 8 at 43–49 layers has not been decided.

### 2.6 Next candidates

1. Compare 50 / H3-Tiny 42 / HyperFlow 42 the same way for scenes with people talking, music, and reference images. Compare speech by transcribing with Whisper. → Done in chapter 3.
2. If good, change the drop order of the layer-count setting to H3-Tiny's 8 (at 43–49 layers, in order of least impact among the 8. Decide the order from H3-Tiny's measurements and confirm at 47 and 45 layers). Also fix the app's warning wording and the site's explanation of the setting.
3. Whether to adopt the H3-Tiny model itself (17B FewStep) is decided after that (chapter 1).

## 3. Scenes with talking people, music, ambient sound, and reference images (2026-11-30, v0.13.0)

### 3.1 Conditions

- Engine is v0.13.0 (6529012, pi-H3 audio shift 12). int8 cache, attentionCache, reuse 1, 5 seconds.
- The 3 usage modes are the same as chapter 2. pi-H3 4 steps and 2 steps are 960×544; regular H3 20 steps is 512×512.
- 3 layer configurations: 50 layers, HyperFlow method 42 layers (`dit_layers` 42), H3-Tiny method 42 layers (`H3_DIT_SKIP_BLOCKS=6,7,8,9,10,11,13,15`).
  - HyperFlow method 43 layers broke the same way as 42 layers in all 5 cat scenes, so it was omitted.
- 5 scenes. Prompts and seeds were taken from `tools/qwen35_phase0/cases.json`.
  - talk: d1. A barista speaking English. Seed 11.
  - talkja: tstation. A station platform where Japanese is spoken. Seed 20261128.
  - music: newly written, a violin played in a plaza. Seed 101.
  - ambient: e2. A sailing ship, seagulls, and waves. Seed 2024.
  - ref: r2. Two reference images, a fisherman and an old woman. Seed 42001.
- 45 videos in total. Records are in `~/H3MacPi-models/h3tiny-p1/`.
  - Generation records: `runS_plain` (50 layers and HyperFlow method 42 layers), `runS_tiny`, `runS_retry`
  - Measurements: `analysisS/measures.json`
  - Transcriptions: `whisper_talk.json`
  - Comparison sheets: `analysisS/sheet_*.jpg`, `lip_*.jpg`
- Partway through, the disk filled up and 3 H3-Tiny method videos failed. After making space, those 3 and the slowed-down regular H3 for music were redone. The regular H3 for music had the same latent hash after the redo (36ac2992…).
- Speech transcription was done with faster-whisper 1.2.1's base model. It was what was on hand; nothing was downloaded. It is weak at Japanese.

### 3.2 Audio (RMS dB. Shape in the spectrogram `analysisS/sheet_spec.jpg`)

| Scene | Usage | 50 layers | HyperFlow method 42 layers | H3-Tiny method 42 layers |
|---|---|---|---|---|
| talk | 4 steps | −16.5 | −13.1. Low band noise before speech starts | −17.6. Voice has the same shape. The espresso sound before speech starts is weak |
| talk | 2 steps | −17.4 | −16.6 | −17.5 |
| talk | regular | −15.9 | −15.3. Horizontal stripes appear | −18.2 |
| talkja | 4 steps | −32.6 | −33.9 | −30.3 |
| talkja | 2 steps | −29.8 | −26.9 | −26.3 |
| talkja | regular | −32.2 | −28.2. Horizontal stripes appear | −27.9 |
| music | 4 steps | −23.9 | −28.9. Harmonics are weak | −22.7. Harmonic spacing same as 50 layers |
| music | 2 steps | −23.5 | −23.3 | −17.1. Same shape, 6 dB louder |
| music | regular | −23.6 | −24.8. Harmonic lines up to 10 kHz, timbre differs | −28.5. Same shape, quieter |
| ambient | 4 steps | −43.4 | **−10.6. Breaks (loud band-like sound)** | −47.4. Same shape as 50 layers |
| ambient | 2 steps | −16.1 | **−12.1. Dropouts and bands** | −28.9. Shape is close, but quieter and with fewer sound events |
| ambient | regular | −48.4 | **−18.4. Breaks (bands)** | −49.1. Same shape as 50 layers |
| ref | 4 steps | −17.6 | −17.1. Voice and laughter at the start | −22.0. No voice at the start. Laughter in the second half is there |
| ref | 2 steps | −22.2 | −17.7 | −22.8 |
| ref | regular | −39.4. Nearly silent | −24.6. Laughter in the second half | −32.1. Laughter in the second half |

- Clipping (|x| ≥ 0.999) was 0.3% or less in every scene.

**Transcription (Whisper base)**

- talk: All 9 were "Good morning, your coffee is ready." The voice is at 2.3–4.9 s, with a shift within 0.1 s.
- talkja: The correct line means "If the luggage is heavy, I'll carry half".
  - 50 layers: all 3 mishear the first word ("luggage") as "2 carry".
  - HyperFlow method: almost the same.
  - H3-Tiny method, 4 and 2 steps: the first word is further garbled.
  - H3-Tiny method, regular H3: the most degraded transcription.
  - base is weak at Japanese, so whether pronunciation got worse needs to be checked by ear.

**Lip sync (`lip_talk_p4.jpg`, `lip_talkja_p4.jpg`, `lip_talk_base.jpg`, frames every 0.5 s)**

- At every layer count, the mouth opens and moves during voiced stretches and closes during unvoiced stretches.
- This is only from still frames, so fine synchronization (phonemes and mouth shapes) has not been checked.

### 3.3 Picture (frames at 3.5 s and 1 s, PSNR against 50 layers)

- talk, talkja, music, and ambient did not break down at any layer count and matched the prompt.
- H3-Tiny method PSNR was higher than the HyperFlow method in 11 of 15 videos.
  - music: 22.3／21.0／23.3 dB (HyperFlow method 20.0／19.4／20.8)
  - ambient 4 steps: 20.8 dB (HyperFlow method 15.5. In the HyperFlow method the ship's sails are furled and the sun comes out)
  - talkja 4 and 2 steps and ref are either about the same, or the HyperFlow method is slightly higher.
- **With the reference images (ref), both 42-layer versions do not follow the prompt at 2 steps and regular H3.**
  - From the 1-second mark, it becomes a kitchen scene almost identical to the second reference image (the old woman in the kitchen). The fisherman, the harbor, and the bench do not appear (`analysisS/ref_1s.jpg`). At 50 layers, the two people sit on a bench at the harbor.
  - At 4 steps, both 42-layer versions show the two people sitting on the bench (the H3-Tiny method swaps left and right).
  - This looks like a problem with reducing to 42 layers itself, not with the drop order.

### 3.4 Speed and memory (denoise stage = DiT)

| Scene | Usage | 50 layers DiT s | HyperFlow method 42 layers | H3-Tiny method 42 layers | H3-Tiny method reduction |
|---|---|---|---|---|---|
| talk | 4/2/regular | 112.8/56.9/120.4 | 96.7/47.8/103.3 | 95.5/47.1/100.7 | 15–17% |
| talkja | 4/2/regular | 116.6/56.1/128.3 | 94.8/47.8/105.4 | 94.5/46.9/104.6 | 16–19% |
| music | 4/2/regular | 110.6/55.0/121.4 | 93.1/47.1/101.2 | 95.0/47.4/101.4 | 14–17% |
| ambient | 4/2/regular | 111.6/56.1/116.9 | 95.9/47.4/97.4 | 100.0/48.4/95.8 | 10–18% |
| ref | 4/2/regular | 127.6/63.5/132.2 | 106.9/53.5/110.7 | 108.0/53.5/111.8 | 15–16% |

- DiT is about 15% shorter (same as chapter 2). The difference between the two methods is within error.
- Total time reduction is 7–17%. The text encoder time differs from run to run, so total time varies a lot.
- Peak memory is 3.98–7.13 GiB. There is no consistent difference by layer count. 50 layers with reference images was the largest (7.13 GiB).

### 3.5 What we learned

- **What breaks with the HyperFlow method is mainly sound other than speech (ambient and background sound).**
  - Speech itself does not change in transcription even with HyperFlow method 42 layers.
  - In the ambient scene, all 3 broke.
- **The H3-Tiny method did not break even with ambient sound.**
  - In the 3 scenes of speech, music, and ambient sound, the spectrogram shape is close to 50 layers.
  - Volume varies from −6 to +6 dB relative to 50 layers.
  - Small background sounds (the espresso sound, the voice at the start) are sometimes lost.
  - Japanese dialogue was heard slightly degraded by Whisper base. Especially regular H3.
- **With reference images, at 2 steps and regular H3, both 42-layer versions showed the second reference image as-is.**
  - The layer-reduction feature is dangerous when used with reference images, regardless of the drop order.
  - How far down you can go and still keep it (46 layers, 44 layers, etc.) has not been measured yet.
- There is an audio reason to change the drop order to H3-Tiny's 8. However, the breakdown with reference images is not fixed by changing the order.

### 3.6 Next candidates

1. Measure where the breakdown with reference images begins (H3-Tiny method at 46 and 44 layers. 2 steps and regular H3). Depending on the result, either disable the layer-count setting when using reference images or show a warning. → Done in 3.7.
2. Compare the Japanese dialogue by ear (the 9 talkja videos). Whisper medium is not on hand (only base).
3. Chapter 2, 2.6 item 2 (change the drop order. The order for 43–49 layers, and the warning wording).

### 3.7 Where the breakdown with reference images begins (2026-11-30, v0.13.0)

- Conditions are the same as chapter 3. The scene is ref (2 reference images), with pi-H3 2 steps and regular H3 20 steps.
- The blocks to drop were chosen in ascending order of the impact values (video plus audio) on the H3-Tiny page (`BI` in `docs/index.html`).
  - Ascending: 10 → 7 → 9 → 11, 8, 13 → 6 → 15
- In addition, r1 with 1 reference image (fisherman, seed 42000) was made with 50 layers and H3-Tiny method 42 layers.
- Records: `runR46`, `runR44`, `runRs49`, `runRt43`, `runR1_50`, `runR1_t42`; comparison sheets `analysisR/sheet_ref_layers.jpg`, `sheet_r1.jpg`.

| Layers | Blocks dropped | 2 steps | Regular H3 |
|---|---|---|---|
| 50 | none | 2 people on a harbor bench | 2 people on a harbor bench |
| 49 | 6 | 2 people (composition almost the same as 50 layers, PSNR 17.9 dB) | 2 people |
| 46 | 7, 9, 10, 11 | 2 people | 2 people |
| 44 | 7–11, 13 | 2 people (left and right swapped) | 2 people |
| 43 | 7–11, 13, 15 (6 kept) | 2 people (left and right swapped) | 2 people |
| 42 (H3-Tiny method) | 6–11, 13, 15 | **Only the old woman in the kitchen** | **Only the old woman in the kitchen** |
| 42 (HyperFlow method) | 6, 21, 22, 8, 12, 23, 9, 11 | **Only the old woman in the kitchen** | **Only the old woman in the kitchen** |

- Dropping only 6, or dropping the 7 other than 6, does not break. It broke only when all 8 including 6 were dropped. The cause looks like not a single block but reducing all the way to 42 layers (in combination with 6).
  - HyperFlow method 43 layers (dropping 7 including 6) has not been tried with reference images, so whether "43 layers including 6" breaks is unknown.
- r1 with 1 reference image became a fisherman mending nets on a pier even with H3-Tiny method 42 layers, at both 2 steps and regular H3 (PSNR 16.7, 18.4 dB). The breakdown happens in this scene with 2 reference images, and does not necessarily happen whenever there are reference images.
- Audio did not take a broken shape at any of 49–43 layers (RMS −20.1 to −32.2 dB, clipping 0.1% or less).
- DiT time (2 steps / regular): 50 layers 63.5/132.2 s, 46 layers 57.7/120.3, 44 layers 56.9/116.8, 43 layers 55.1/112.7, 42 layers 53.5/111.8. 43 layers (keeping 6) is 13–15% shorter.

**What we learned**

- With this seed and scene, H3-Tiny method's 7 (7–11, 13, 15; 6 kept) at 43 layers kept the reference images while making the DiT 13–15% shorter. The difference from 42 layers is less than 2%.
- If changing the order of the layer-count setting, it seems good to move 6 last (49–43 layers in the order 10, 7, 9, 11, 8, 13, 15; 6 at 42 layers). However, whether audio can be kept needs to be checked at 43 layers (keeping 6) in the scenes of chapters 2 and 3.
- Not confirmed: there is 1 scene with reference images and 1 seed. Whether the 42-layer breakdown happens with other seeds or reference images is unknown.

### 3.8 Audio at 43 layers keeping 6 (2026-11-30, v0.13.0)

- The blocks to drop are the 7 of 7–11, 13, 15 (the 43 layers that kept the reference images in 3.7).
- 2 scenes: cat (pi-H3 4 and 2 steps, regular H3) and ambient (the same 3 usage modes).
  - What they are compared against (v0.13.0):
    - pi-H3 cat at 50 layers, HyperFlow method 42 layers, H3-Tiny method 42 layers: `runV13a`, `runV13b` in chapter 2. Now `h3tiny-p0` on the NAS.
    - ambient: chapter 3.
    - Regular H3 cat at 50 layers and H3-Tiny method 42 layers: redone this time. RMS is the same as chapter 2 with fef7ab2 (−46.2, −41.7 dB).
- Records: `runC43`, `runCB50`, `runCBt42`. Measurements are `analysisC43/measures.json`, comparison sheet `analysisC43/sheet_spec_t43.jpg`.

| Scene | 50 layers | HyperFlow method 42 layers | H3-Tiny method 42 layers | 43 layers (6 kept) |
|---|---|---|---|---|
| cat 4 steps | −23.8 | −7.1, 1.6% clipping (breaks) | −14.8 | **−21.2** (shape same as 50 layers) |
| cat 2 steps | −22.1 | −9.3 (bands) | −19.5 | −19.1 (same as 42 layers, the 2 sounds from 50 layers do not appear) |
| cat regular | −46.2, above 4 kHz 11% | (fef7ab2: −24.0, breaks) | −41.7, above 4 kHz 23% | **−46.2**, above 4 kHz 22% |
| ambient 4 steps | −43.4 | −10.6 (breaks) | −47.4 | −46.6 |
| ambient 2 steps | −16.1 | −12.1 (dropouts and bands) | −28.9 | −30.5 |
| ambient regular | −48.4 | −18.4 (breaks) | −49.1 | −48.4 |

- **Audio at 43 layers (keeping 6) did not take a broken shape in any of the 6 cases.** The spectrogram shape is almost the same as H3-Tiny method 42 layers. Volume is often closer to 50 layers than 42 layers (cat 4 steps, regular H3).
- As with 42 layers, the 2 sounds from 50 layers do not appear in cat 2 steps, and the sound is quieter in ambient 2 steps. These two are not fixed at 43 layers either.
- Picture PSNR against 50 layers is almost the same as H3-Tiny method 42 layers (cat 18.8, 18.8, 19.3 dB; ambient 20.9, 15.5, 23.7 dB).
- DiT (ratio to 50 layers in the same time window): ambient 95.9/48.1/98.8 s, 14–16% shorter. Regular H3 cat is 103.2 s, 14% shorter (42 layers is 15%).

**What we learned (together with 3.7)**

- 43 layers keeping 6 (dropping 7–11, 13, 15) did not break audio in any scene tried so far. It also kept the scene with 2 reference images. It is only 1–2% slower than 42 layers.
- Draft drop order for the layer-count setting:
  - At 49–43 layers, drop in the order 10, 7, 9, 11, 8, 13, 15.
  - At 42 layers, drop 6. 42 layers has an example of breaking with 2 reference images.
  - At 41 layers and below, it breaks as before (2.4).
- Not confirmed:
  - Audio at 47, 45, and 44 layers has only been observed in the reference-image scene (3.7).
  - Each scene has 1 seed.
  - Not listened to by ear.
