# The low hum in pi-H3 audio (2026-11-29)

English | [简体中文](PI_H3_AUDIO.zh-Hans.md) | [繁體中文](PI_H3_AUDIO.zh-HK.md)

User report: background noise in pi-H3 is bothersome. This document summarizes the investigation into the cause and the fixes that were tried.

- Diagnostic switch in the engine: branch `pi-h3-audio` (`e6c1d90`, on top of `qwen35-q4`. Worktree `~/H3MacPi-models/qwen35/src`)
- Experimental tools and results: `~/H3MacPi-models/pi-h3/audio-noise/`
  - `decode_audio`, `encode_audio`: move between audio latents and files with the engine's audio VAE.
  - `spec.py`: draw spectrograms.
  - `exp1.py`–`exp5.py`: generation for the experiments.
- Videos: `~/H3MacPi-models/qwen35/q0/<件>/`; comparison videos are `q0/review/pih3_audio_<件>.mp4`

## 1. Conclusion

- The noise is a large hum centered below 100 Hz, and overall volume also rises by 20–40 dB.
- It is unrelated to the lightweight text encoder. It appears the same way with 32B.
- It is unrelated to the pixel head or the int8 weights. It appears at the same magnitude with the adapter without the pixel head (diffusers version).
- It happens at the final evaluation of audio. pi-H3's audio prediction is normal while the audio σ is high (0.87 and above), and breaks at low σ (0.62 at 2 steps; 0.69 and 0.36 at 4 steps). The broken prediction has shifted per-channel means in the latent and 2–2.5× the temporal fluctuation. The audio VAE renders that as a low hum.
- The engine does the same thing as the reference implementation (LakonLab v0.3.0) (chapter 3). It is therefore considered a property of the published pi-H3 weights themselves. However, the CUDA reference implementation has not been run, so whether it sounds the same in the author's environment has not been confirmed.
- Candidate fix: put audio on the same schedule as video (change the audio shift from 3 to 12). The noise floor drops by 20–30 dB and approaches 20 steps. The picture is almost the same. Decide by listening (chapter 4).

## 2. What was measured (672×384, 124 frames, 32B, same seed)

Audio was converted to 32 kHz mono, and the following values were measured.

- Noise floor: the lower 10% of RMS over 4096-sample frames.
- Energy per band.

### 2.1 Which few-step configurations show it

e3 (the prompt says "the potter's wheel hums") and r2 ("a distant ship's engine") ask for low sounds in the prompt itself. So e1 ("a cat plays with a ball of yarn"), which has no sound specification, and r3 and f1 were added.

| Case | 20 steps | HyperFlow 6 | Turbo 4 | PDMD 4 | pi-H3 2 | pi-H3 4 | pi-H3 2 (no pixel head) |
|---|---|---|---|---|---|---|---|
| e1 overall | -58.6 | -51.7 | — | — | -14.3 | -17.4 | — |
| e3 noise floor | -46.0 | -43.3 | -46.4 | -41.9 | -17.2 | -20.9 | -16.0 |
| r2 noise floor | -49.7 | -42.1 | -53.1 | -44.7 | -31.3 | -22.6 | -31.2 |
| f1 noise floor | -48.8 | -51.5 | — | — | -21.3 | -17.7 | — |

Units are dB.

- For e1 with pi-H3, 56–70% of the energy is below 100 Hz (1% at 20 steps).
- Even among few-step distillations, it does not appear in Turbo, PDMD, or HyperFlow. It appears only in pi-H3.

### 2.2 Looking at the latents

The audio latent ([32, 2, T]) was dumped (`H3_DUMP_AUDIO_LATENT`).

- pi-H3's latent has 2.4× the temporal fluctuation of 8 steps (1.8× at 4 steps). Turbo is 1.0×.
- The per-channel means are also shifted. For example, in e1 at 2 steps, channel 1 is -1.1 and channel 5 is +0.8.
- For e1's pi-H3 latent, matching only the per-channel mean and fluctuation magnitude to 8 steps changes the overall from -17 dB → -67 dB, and the band distribution also becomes the same as 8 steps (-66 dB). The hum can be explained by these two shifts.
- The mean shift has the same direction regardless of case. The audio of 118 existing videos was converted back to latents with the engine's audio VAE and compared. The converted latents correlate 0.99 with the dumped latents.
  - The mean difference between pi-H3 and 20 steps is 0.17–0.18 (variation across cases is 0.12–0.15).
  - For HyperFlow, Turbo, and PDMD, the difference is 0.06.
- A correction that simply subtracts a fixed difference (the difference computed excluding that case) lowers the noise floor by 17–22 dB. But the dialogue band also drops by 13–20 dB. It did not become a fix that removes only the hum.

### 2.3 At which step it breaks

The audio latent and velocity at each step were dumped (`H3_DUMP_AUDIO_STEPS`, `H3_CPU_SAMPLER=1`).

- With the dumped values, the direction of the engine's velocity was checked. Final latent = last-step latent + σ × velocity, with an error of 1e-7.
- The clean-audio prediction at each step (x + σ v) was rendered to sound with the audio VAE. The overall volume for e1 is as follows (the final latent at 8 steps is -65.9 dB).

| | 1st | 2nd | 3rd | 4th |
|---|---|---|---|---|
| pi-H3 2 (audio σ 0.98, 0.62) | -61.6 | **-17.3** | | |
| pi-H3 4 (0.99, 0.87, 0.69, 0.36) | -58.6 | -58.0 | -41.3 | **-20.4** |
| Turbo 4 (1.0, 0.9, 0.75, 0.5) | -62.8 | -62.2 | -50.6 | -49.3 |

pi-H3's prediction is normal when the audio σ is 0.87 or above, and starts to break at 0.69.

## 3. Verification of the engine against the reference implementation

- **Times**: `h3_pi_h3_schedule_build` produces the same values as the reference `FlowEulerODEScheduler`.
  - Raw times are linspace(max_raw_t, …, final_step_size_scale 0.6).
  - Video uses shift 12, audio uses shift 3.
  - Both samplers are Euler (not re-noise. re-noise is only DMAD).
- **AdaLN**: The adapter's `adaln_proj.linear.weight` ([96768, 8]) was split into 18 sections (3 modalities × 6) and compared with the same sections of the base. In every block, each section's closest match is the same-numbered section of the base. The read order is not shifted.
- **Audio output layer**: `final_layer.audio_out` is the same with and without the pixel head. The difference from the base is 6.6% in weights and about 0.01 in bias. The mean shift (~1) cannot be explained.
- **Audio decoding**: The same as diffusers' `MiniMaxH3AudioDecodeStep` (restore with `latents_std` and `latents_mean`, then VAE). This path sounds normal with Turbo and others.

## 4. Candidate fix: put audio on the same schedule as video

The diagnostic switch `H3_PI_H3_AUDIO_SHIFT=<shift>` changes the audio shift applied to the same raw times. Setting it to 12 makes the audio σ the same as video, and the final evaluation becomes 0.87 at 2 steps and 0.70 at 4 steps.

Noise floor (dB):

| Case | 20 steps | 4 steps current | 4 steps shift 12 | 2 steps current | 2 steps shift 12 |
|---|---|---|---|---|---|
| e1 | -70.2 | -19.6 | -49.5 | -18.1 | -34.3 |
| d2 (dialogue) | -57.0 | -27.4 | -54.0 | -43.7 | -66.3 |
| r2 | -49.4 | -21.9 | -42.1 | -30.7 | -46.6 |
| e3 | -46.1 | -20.9 | -42.2 | -16.2 | -40.5 |

- The dynamic range of the dialogue band in d2 (ratio of the top 10% to the bottom 10% of frames): 33 dB at 20 steps, 12 dB at 4 steps current, 25 dB with shift 12.
- shift 6 has little effect (-26 dB for e1 and -32 dB for d2 at 4 steps).
- Picture: audio and video are generated together, so the picture changes slightly (PSNR 20–24 dB). Composition, motion, and people are the same; it is not broken.
- Not confirmed:
  - Voice clarity cannot be told from numbers. Stopping at a higher σ may blur the sound. Comparison videos are `q0/review/pih3_audio_{d2,e1,r2,e3}.mp4`.
  - It deviates from the author's assumption (audio shift 3).
  - 1 seed, 672×384 only.

## 5. The author's samples and larger sizes (2026-11-29 afternoon)

### 5.1 The author's samples

From the samples on the blog (hanshengchen.com/blog/pi-h3/), 6 videos with no music and mainly ambient sound were downloaded with the user's permission (`~/H3MacPi-models/pi-h3/author-samples/`).

| Sample | Steps | Size | Overall | Noise floor | Share below 100 Hz |
|---|---|---|---|---|---|
| Korean convenience store | 2 | 1344×768 | -16.5 | -36.1 | 0.2% |
| Selfie vlog | 2 | 1344×768 | -18.9 | -45.0 | 0.6% |
| Waking up | 2 | 768×1344 | -19.2 | -39.6 | 1.2% |
| Distracted boyfriend | 2 | 1344×768 | -16.0 | -25.9 | 3.4% |
| Best man's toast | 2 | 1536×672 | -19.1 | -30.1 | 3.3% |
| Figure skating | 4 | 1536×672 | -15.2 | -17.2 | 2.6% |

- The author's samples have no low hum. Overall volume is high (-15 to -19 dB).
- The prompts of the samples all have detailed sound descriptions (`overall_soundscape` and music).
- The hum is large on our side for short sentences without sound descriptions (e1, e3, r2). For d2, which has dialogue and a sound description, at 4 steps, the share below 100 Hz is 2–3%, about the same as the samples.
- The published samples are selected, and whether there was post-processing is unknown. The hum with prompts that have little sound description cannot be confirmed from the samples.

### 5.2 Does it appear at other sizes?

The author's samples are 1344×768 or larger, so videos were made at 1344×768, 124 frames, with audio shift 3 (the same as the author).

| Case | 672×384 | 1344×768 |
|---|---|---|
| e1 2 steps (share below 100 Hz / noise floor) | 55.6% / -18.1 dB | 66.9% / -14.6 dB |
| e1 4 steps | 70.6% / -19.6 dB | 28.8% / -21.2 dB |
| d2 2 steps | 22.2% / -43.7 dB | 7.3% / -42.3 dB |
| d2 4 steps | 3.4% / -27.4 dB | 2.1% / -28.6 dB |

The hum remains at other sizes (clear with e1). It is not only a problem of small resolutions.

### 5.3 Changing the default (user's decision)

By the user's decision, putting pi-H3 audio on the same schedule as video was made the default (branch `pi-h3-audio`, `4d38bb9`).

- `h3_pi_h3_schedule_build(steps, audio_shift, …)`: if `audio_shift` is 0 or less, `H3_PI_H3_AUDIO_SIGMA_SHIFT` (12, same as video).
- When an audio shift is given in the request (the LoRA item's audio shift, the API's `audio_shift`) and `H3_PI_H3_AUDIO_SHIFT`, they take precedence over the default. 3 returns to the author's procedure.
- For e1 at 2 steps, the video with the new default is byte-for-byte identical in audio and picture to the video made specifying audio shift 12.
- `make test` passes. A test was added to `tests/test_hyperflow.c` that checks pi-H3's time values (the author's values and the default audio).
- An explanation was added to "Step rule and audio shift" in `docs/TECHNICAL{,.ja}.md`.

## 6. What remains

- Confirmation in the app (generate pi-H3 with the development build and look at the audio shift display in the record).
- Compare audio shift 12 and 3 by ear with prompts that have detailed sound descriptions (whether 12 loses anything in usage close to the author's samples).

## 7. Pre-release check (v0.13.0, 2026-11-29)

- In the release build (pre-signing) check, pi-H3 was made at 512×512, 3 seconds, seed 7, with "A cat playing with a ball of yarn.".
  - 4 steps: noise floor -35.0 → -68.6 dB (compared with the v0.12.3 check video). Overall volume is -41.5 dB, and most of the remaining sound is below 100 Hz.
  - 2 steps: noise floor -22.3 dB, 35% below 100 Hz. Comparing audio shift 3 and 12 under the same conditions with the CLI, 3 is -25.6 dB (39%) and 12 is -22.3 dB (35%), **no improvement**. For 2 steps, 4 scenes dropped by 16–25 dB, and this one did not.
- Site sample (672×384, 5 seconds, seed 42, 4 steps, cat): noise floor -18.9 → -34.7 dB, below 100 Hz 9.4% → 0.4%. On the pi-H3 page, the two videos, up to v0.13.0 and v0.12.3, were placed side by side.
- Remaining: the cause when the 2-step hum remains (differences by scene and size).
