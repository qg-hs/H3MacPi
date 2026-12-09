# P3: implementation and verification of a lightweight text encoder for video (Qwen3-VL-4B + ClipProj)

English | [简体中文](DIFFUSERS_CLIPPROJ.zh-Hans.md) | [繁體中文](DIFFUSERS_CLIPPROJ.zh-HK.md)

Date measured: November 18, 2026  
Scope: section 4, "P3: Qwen3-VL-4B + ClipProj for video", of `DIFFUSERS_H3_ADOPTION_PLAN.md`  
Branch: `diffusers-p0` (uncommitted)

H3's video model reads the output of the first 50 layers of Qwen3-VL-32B (width 5,120) as its text conditioning. ClipProj is a projection that maps the output of an intermediate layer of the smaller Qwen3-VL-4B (width 2,560) to this width 5,120 with a single matrix. If the 32B can be replaced by the 4B, the text encoder's size and memory fall.

Here, this approach was implemented in the engine as a diagnostic setting, and agreement with the reference implementation, the difference from the 32B, the generation results, and memory and time were checked. The default remains the 32B, and the app's UI and presets are unchanged.

## 1. Conclusions

1. **The implementation matched the reference implementation.** With the same 4B, the same projection and the same token sequence, the difference between the engine's output and PyTorch's output (computed in F32) was a per-row relative difference with a median of 0.65–0.71%, and cosine similarity was 0.9996 or above. This is the same size as the difference between PyTorch computed in BF16 and the F32 result (median 0.68–0.80%), so the remaining difference is BF16 arithmetic rounding.

2. **Memory at the text encoder stage went from 4.75 GiB to 1.60 GiB, and time from 6–10 s to 0.8–0.9 s.** At 512×512, 5 seconds the whole-process peak also fell from 4.75 GiB to 3.8–4.4 GiB (the peak stage moves from the text encoder to loading the video VAE). For long videos the peak is in the DiT, so it does not change. The total generation time does not change (a few seconds out of about 10 minutes).

3. **The generated video is a different thing from the 32B's.** Even with the same seed the composition and colours change, and PSNR against the 32B output was 12–18 dB. This does not mean the quality is bad; it is because the conditioning changes and the generation trajectory diverges.

4. **All six English prompts produced video that followed the content.** For the short sentence, the scene description and the 116-token long description (a pottery workshop), the main instructions (subject, place, the colours and arrangement of the three vessels on the shelf, the black cat in the right corner, the camera movement) were reproduced. What drifted were details such as an umbrella not in the prompt being added (rainy street), and "blue apron" becoming "blue shirt and grey apron" (workshop).

5. **For the Japanese prompt (one video), the result was further from the instructions than the 32B.** For "the camera follows from behind" it became a close shot of the face from the front, and mouth movements for speech that were not in the prompt appeared. The 32B output was from behind and to the side, closer to the instruction. This is a single video's result.

6. **Dialogue tags (`<d>`…`</d>`) cannot be used.** Because they are not in the 4B's vocabulary, a prompt containing them is refused with a reason shown. The inability to specify speech, which is an H3 feature, is the biggest limitation of this approach.

7. **The difference from quantising the 4B is much smaller than the difference from replacing the 32B with the 4B.** Between the int8 4B and the BF16 4B, the text conditioning differed by a median of 1.2–1.6%, and the generation result had the same composition with slightly different colours (PSNR 20.3 dB). The text conditioning of the 4B and the 32B has a median cosine similarity of 0.81–0.95.

8. **The existing 4B for P-H3-Image should not be used as a substitute.** The P-H3-Image 4B has weights further-trained by the distributor and is a different thing from the 4B used when the projection was made. It does run, but with the same projection and the same seed it produced a different composition from the standard 4B (PSNR 12.5 dB). The plan's "use the existing 4B execution infrastructure" applies to the code that runs it, but not to the weights.

9. **The disk saving has not been achieved yet.** In principle the 32B text encoder (18.2 GB on this Mac) could be replaced by the 4B (4.86 GB in int8, of which 2.81 GB is used for the first 24 layers) plus the projection (26 MB), but model loading still assumes the 32B is present. Handling a configuration without the 32B requires changes to model registration, import and the memory plan (the scope of P5 in the plan).

10. **The existing paths are unchanged.** The video text conditioning from the 32B and the text conditioning of P-H3-Image (BF16 and int8) matched byte for byte before and after the change. `make test` all passed.

## 2. Checking the distributed files

### 2.1 The projection (ClipProj)

Source: Hugging Face's `NicoLab28/ClipProj-MiniMax-H3` (MIT licence), revision `2ebdbcdc27a29a9607efdb221a9afcb9a0cdd808`.

| Item | `mmh3-4b-ClipProj.safetensors` (first version) | `mmh3-4b-ClipProj-v3.1.safetensors` |
|---|---|---|
| Size | 52,511,480 bytes | 26,256,128 bytes |
| SHA-256 | `5ea46bbd99b6bb350e8b1246fa2aaf8ee8fed53e3f7048df582a829160034a20` | `0184e5c8d666a131962506d21949c2d8a8c6f33445b7b5e347e9a7e0a5baa819` |
| dtype | F32 | F16 |
| `W` | [2560, 5120] | [2560, 5120] |
| `mean_in`, `std_in` | [2560] | [2560] |
| `mean_out`, `std_out`, `sink_out` | [5120] | [5120] |
| Metadata `tap` | 24 | 24 |
| Source 4B (`source_model`) | `qwen3vl_4b_bf16.safetensors` | `qwen3vl_4b_int8_convrot.safetensors` |
| Target 32B (`target_model`) | `qwen3vl_32b_heretic_minimax_h3_nvfp4.safetensors` | `qwen3vl_32b_minimax_h3_nvfp4_awq.safetensors` |
| Goodness of fit recorded by the distributor (`cos_test`) | 0.717 | 0.687 |

- The plan specified the first version. The distributor has later versions (v3, v3.1), and the current recommendation is v3.1 (it claims improved speech in languages other than English). Both were checked.
- The matrix orientation is [input 2,560, output 5,120], and it is applied as `hidden @ W`. This was as described in the plan.
- Files with `-mlp` in the name are a different approach that has a small network (`mlp.0`, `mlp.2`) in addition to the matrix. The `-mlp` files for v3 and v3.1 have neither `W` nor `sink_out`. This is not supported here, and loading refuses them.

### 2.2 The standard Qwen3-VL-4B

The file named in the projection's metadata was used. Source: `Comfy-Org/Krea-2`, revision `588feaf955b08b9ac4723eeb751752ab045dba71`, `text_encoders/`.

| File | Size | SHA-256 | First 24 layers and embedding |
|---|---|---|---|
| `qwen3vl_4b_bf16.safetensors` | 8,875,719,384 bytes | `36f3ff447ef59201722e8f9ce6020c9819fdcfba6aa2608c4e09b1c0ce114e34` | 5.62 GB |
| `qwen3vl_4b_int8_convrot.safetensors` | 4,858,559,240 bytes | `32de113cbf8282b02cbff0794b637b9d6676da09314a1db5a30bcea9bf4ee01c` | 2.81 GB |

- The tensor names and shapes are the same as `Qwen/Qwen3-VL-4B-Instruct` (Apache-2.0), and also the same as the P-H3-Image text encoder with `text_connector.*` removed (36 layers, width 2,560, vocabulary 151,936). This meant the engine's existing 4B loading and execution could be used as they were.
- The P-H3-Image 4B has the same shape but different weights (1.7–3.6% away from the standard 4B; the distributor's further training).
- The terms for redistributing under `Comfy-Org/Krea-2` must be checked before being used for distribution (this time it was used only for local verification).

### 2.3 Reference implementations

- ComfyUI-ClipProj (commit `c01ba8fb8f41b4f2094dbd0b185cdc238fb6134c`): tokenises the prompt as it is (it does not add chat boilerplate or special tokens). It takes `hidden_states[tap]` and does not apply the final normalisation. It projects in F32.
- Diffusers_minimax-h3 (`941d0dc`): requires `sink_out` and refuses token IDs of 151669 and above.

## 3. Implementation

The settings are two environment variables, and it only works when both are specified.

| Setting | Details |
|---|---|
| `H3_TEXT_PROJECTION` | The projection file (safetensors) |
| `H3_TEXT_PROJECTION_ENCODER` | The folder of the Qwen3-VL the projection came from (place `model.safetensors` there) |

- **Identifying the method:** the projection is used only when the specified file is present. It is not inferred from the file name or width. It is a separate path from the P-H3-Image connector (`text_connector.*`, which concatenates features from five places), and the connector code has not been touched.
- **Running up to an intermediate layer:** with `tap`=24, only the first 24 layers of the 4B are read and run. Layer 25 onwards and the final normalisation are not read.
- **Projection:** in F32 it does "standardise → multiply by the matrix → return to the original scale", then rounds to BF16 at the end. F16 files are read by widening to F32.
- **First row:** only the first row of the sequence is replaced with `sink_out`.
- **Cache:** the conditioning cache key includes the projection file (path, size, modification time) and the 4B folder. If the projection or the 4B is changed, old conditioning is not used.
- **Scope:** limited to generation from text alone (T2V).

Files changed:

| File | Details |
|---|---|
| `src/model/h3_text_projection.c`, `.h` (new) | Loading, checking and applying the projection |
| `src/model/h3_text_encoder.c`, `.h` | `h3_text_encode_projected_bf16`. Stops at an intermediate layer and projects |
| `src/core/h3.c` | Reading the settings, refusing conditions outside the scope, calling on the T2V path |
| `src/core/h3_conditioning.c` | The cache key |
| `src/core/h3_options.c` | Registration of the two settings |
| `tests/test_h3.c`, `tests/test_frame_latent.c` | Projection computation and refusal conditions, the cache key |
| `tests/text_projection_embed.c` (new) | A tool that writes out the text conditioning for one prompt |
| `tools/perf/ref_text_projection.py` (new) | Reference computation in PyTorch |

## 4. Comparison with the reference implementation

The same token sequence (the IDs the engine produced) was computed with transformers' Qwen3-VL and `qwen3vl_4b_bf16.safetensors`, and compared with the result projected with the same formula. The values are per-row relative differences (L2 norm of the difference ÷ L2 norm of the reference), with the first row examined separately. The projection is v3.1.

| prompt | Tokens | Engine (BF16) vs. F32 reference | PyTorch (BF16) vs. F32 reference | Engine (BF16) vs. PyTorch (BF16) |
|---|---|---|---|---|
| Cat and ball of yarn (English) | 9 | median 0.70%, max 0.94% | 0.80%, 1.06% | 0.98%, 1.72% |
| Rainy neon street (English) | 20 | 0.67%, 0.89% | 0.68%, 1.18% | 0.81%, 1.57% |
| Alley after the rain (Japanese) | 29 | 0.71%, 1.22% | 0.73%, 1.06% | 0.95%, 1.60% |
| Pottery workshop (English, long text) | 116 | 0.65%, 3.23% | 0.68%, 2.08% | 0.87%, 5.07% |

- **The engine is about as close to the F32 result as PyTorch's BF16.** The remaining difference is the rounding from computing 24 layers in BF16, not a difference in implementation. The minimum cosine similarity is 0.9996 (one row of the long text).
- The first row (`sink_out`) matched bit for bit in all four.
- The token IDs were the same as the transformers tokeniser's result in all four.
- The first version of the projection showed the same tendency (the difference between the engine and PyTorch's BF16 was a median of 0.74–0.98% and a maximum of 4.58%).
- The projection does not increase the error (a 0.6% difference at the intermediate layer output becomes about 0.5% after projection).
- For reference: PyTorch's BF16 computation gives the same result on repetition with the same procedure, but computing with layer 25 onwards removed and computing with all 36 layers loaded differed by 0.8% (mathematically the same computation). The cause has not been investigated. It is noted as circumstantial evidence that BF16 computation has a spread of this magnitude.

An exact check with a small synthetic projection (3→5,120) was added to `make test` (F32 and F16, matrix orientation, first row, rounding).

## 5. Difference from quantising the 4B

The int8 4B and the BF16 4B were compared in the engine.

| Comparison | Result |
|---|---|
| Text conditioning (int8 vs. BF16, four prompts, two kinds of projection) | The per-row relative difference has a median of 1.2–1.6% and a maximum of 1.8–2.6% (4.1–5.9% for one row of the long text). The minimum cosine similarity is 0.9983 |
| Text conditioning (int8 vs. the F32 reference) | median 1.33–1.61%, maximum 1.88–2.07% (6.8% for one row of the long text) |
| Generation result (cat and ball of yarn, v3.1, int8 vs. BF16) | PSNR 20.3 dB, SSIM 0.686, video latent relative difference 0.35, audio latent relative difference 0.06. Same cat and same composition, with the ball of yarn differing between brown and green |

Whichever of int8 and BF16 was used, the distance from the 32B output was the same (PSNR 14.69 dB and 14.74 dB).

## 6. Difference from the 32B (text conditioning)

The engine's 32B output (this Mac's `FL2VA/text_encoder/model.gguf`) and the output of the 4B (int8) plus projection were compared row by row. The first row is excluded.

| prompt | Projection | Median cosine similarity | Minimum | Norm ratio (projection ÷ 32B) |
|---|---|---|---|---|
| Cat and ball of yarn | v3.1 | 0.813 | 0.787 | 0.89 |
| Cat and ball of yarn | first version | 0.848 | 0.802 | 0.83 |
| Rainy neon street | v3.1 | 0.930 | 0.585 | 0.94 |
| Rainy neon street | first version | 0.937 | 0.615 | 0.91 |
| Alley after the rain (Japanese) | v3.1 | 0.905 | 0.629 | 0.90 |
| Alley after the rain (Japanese) | first version | 0.894 | 0.620 | 0.92 |
| Pottery workshop (long text) | v3.1 | 0.941 | 0.680 | 0.85 |
| Pottery workshop (long text) | first version | 0.948 | 0.670 | 0.92 |

- The projection's output roughly agrees in direction with the 32B's output, but is not the same. It is lower for short prompts, and for some rows falls to around 0.6.
- The projection's output has a 6–17% smaller norm (because a linear fit pulls unexplained components towards the mean).
- The first row (`sink_out`) has a cosine similarity of 0.99996 with the 32B's first row, with norms of 16,398 and 15,180 (other rows are about 310–325).
- The 32B that the projection was fitted to uses a different quantisation method (nvfp4) from this Mac's 32B (GGUF). The first version's target is a different version with `heretic` in the name. How much this difference matters has not been measured separately.

## 7. Generation results

Conditions: 512×512, 124 frames (5 seconds), 20 steps, no approximation, int8 cache (the same settings as the app's "fast"). Compared against the 32B output with the same prompt and the same seed. The metrics measure closeness to the 32B output, not image quality.

| prompt (seed) | Text conditioning | PSNR | Worst frame | SSIM | Video latent | Audio latent |
|---|---|---|---|---|---|---|
| Cat and ball of yarn (7) | 4B int8 + v3.1 | 14.69 dB | 13.31 dB | 0.480 | 0.710 | 0.212 |
| 〃 | 4B int8 + first version | 14.65 dB | 13.43 dB | 0.471 | 0.705 | 0.204 |
| 〃 | 4B BF16 + v3.1 | 14.74 dB | 13.13 dB | 0.486 | 0.705 | 0.212 |
| 〃 | P-H3-Image's 4B + v3.1 | 12.21 dB | 11.84 dB | 0.428 | 0.884 | 0.482 |
| Rainy neon street (123) | 4B int8 + v3.1 | 15.79 dB | 15.51 dB | 0.530 | 0.435 | 0.511 |
| 〃 | 4B int8 + first version | 15.49 dB | 15.09 dB | 0.521 | 0.441 | 0.488 |
| Sailing ship (2024) | 4B int8 + v3.1 | 17.75 dB | 16.51 dB | 0.688 | 0.462 | 1.026 |
| 〃 | 4B int8 + first version | 16.93 dB | 15.67 dB | 0.686 | 0.482 | 0.764 |
| Alley after the rain, Japanese (31) | 4B int8 + v3.1 | 13.86 dB | 12.61 dB | 0.490 | 0.811 | 0.463 |
| Pottery workshop, long text (47) | 4B int8 + v3.1 | 15.56 dB | 15.08 dB | 0.548 | 0.600 | 0.316 |

Visual check (confirmed with a sheet of six frames side by side. The videos were not played back):

| prompt | 32B | 4B + projection |
|---|---|---|
| Cat and ball of yarn | A brown tabby cat, a teal ball of yarn | A brown tabby with white, a brown (v3.1) or green (first version) ball of yarn. As prompted |
| A woman walking along a rainy neon street seen from behind | As prompted | As prompted. However, an umbrella not in the prompt is added (with both projections) |
| A sailing ship crossing a bay at dusk with seagulls | A ship with furled sails from behind. Few seagulls | A sailing ship with sails set, sunset, seagulls. Closer to the prompt |
| An alley after the rain, a woman with a red umbrella, following from behind (Japanese) | A woman with a red umbrella from behind and to the side | A woman with a red checked umbrella from the front. Her mouth is moving (not in the prompt). Does not match the camera instruction |
| Pottery workshop (long text) | Almost all the instructions reproduced | The main instructions reproduced. The apron colour differs (blue shirt with a grey apron), and a vase is added by the window |
| Cat and ball of yarn (P-H3-Image's 4B) | — | A different composition with a wooden floor and a teal ball of yarn. It is as prompted |

- The difference between the two projections (first version and v3.1) is small. The metrics and the appearance are close.
- The audio has not been checked by listening. Measuring the average volume of the audio track, the sailing ship differed greatly: 32B at −38.8 dB and the projection (v3.1) at −14.8 dB (the sound content has changed). The other four differed by 1–5 dB.
- The distributor records a same-seed comparison against the 32B at PSNR 22.4 dB. This round's 12–18 dB is further off, but the resolution, step count and 32B quantisation differ, so they cannot be compared directly.

## 8. Memory, time and size

512×512, 5 seconds, 20 steps. Memory is the maximum process footprint.

| Item | 32B | 4B int8 + projection | 4B BF16 + projection |
|---|---|---|---|
| Peak at the text encoder stage | 4.75–4.78 GiB | 1.60–1.63 GiB | 1.44 GiB |
| Text encoder time | 6.1–10.2 s | 0.81–0.88 s | 0.91 s |
| Whole-process peak | 4.75–4.78 GiB (text encoder) | 3.8–4.4 GiB (loading the video VAE) | 4.40 GiB |
| Files on the text side | 18.2 GB | 4.86 GB (2.81 GB used) + 26 MB | 8.88 GB (5.62 GB used) + 26 MB |

- The total generation time does not change. For pairs run back to back on the same day, Japanese was 646 s and 617 s, and the long text 632 s and 626 s (the text encoder difference is about 5 s; the rest is run-to-run variation).
- The DiT peak is determined by the token count and does not change with the kind of text encoder. The range of long videos that can be generated does not expand.
- The memory plan (`h3_plan.c`) estimates the 32B text encoder stage even when the projection is used. Being on the larger side than reality it is safe, but it is not accurate.

## 9. Refusal conditions

In every case a reason is shown and generation does not start.

| Condition | Display | How it was checked |
|---|---|---|
| `H3_TEXT_PROJECTION_ENCODER` is missing | The folder of the Qwen3-VL the projection came from is required | Running a generation |
| The prompt contains `<d>` or `</d>` | Dialogue tags cannot be used. Remove the tags or use H3's text encoder | Running a generation |
| Any of a first or last frame, a reference, an audio specification, continuation, or an initial latent | Limited to generation from text alone | Running a generation (5 ways) |
| The projection metadata has no `tap`, it is not an integer, or it is outside 1–64 | Displays that `tap` is missing (or the value) | Running a generation (no `tap`) and `make test` |
| `tap` is at or above the 4B's layer count (`tap`=36 for a 36-layer 4B) | The layer the projection reads and the text encoder's layer count | Running a generation |
| The projection's width differs from the text encoder's width (a 4B projection with a 32B folder) | The projection is for width 2,560, this text encoder is width 5,120 | Running a generation |
| An `-mlp` file | Not supported. Use a matrix-only file | `make test` (synthetic file) |
| `W` in the wrong orientation, no `sink_out`, a value of 0 or below in `std_in`, a non-finite value | Each respective message | `make test` (for non-finite values, code only) |
| A token ID of 151669 or above (outside the 4B's vocabulary) | It is the ID of an H3-specific tag | Code only. The current tokeniser does not produce this ID (end of section 11) |

## 10. Regression check of the existing paths

- Before the change (commit `9955561`) and after, the following three text conditionings matched byte for byte: P-H3-Image BF16, P-H3-Image int8, and the video 32B.
- `make test` (with `CCV_DIR` specified) all passed. `tests/test_h3.c` has 406,742 cases, and the settings checks have 168.
- Generation with the 32B and no settings was confirmed to work after the rebuild (512×512, 2 steps). The byte-for-byte comparison with the pre-change generation result was replaced by the match of the text conditioning.

## 11. Limitations

- **It cannot be used from the app.** It is only a diagnostic via environment variables. Model registration, import, the UI and the generation record (metadata) have not been touched.
- **It does not work without the 32B.** Model loading requires the 32B text encoder. The disk and download savings are only obtained after a change that removes this assumption.
- **T2V only.** A first frame, references (Ref2VA), RefMod, an audio specification and continuation are refused. The distributor also states that use with references is unverified.
- **Dialogue tags cannot be used.** Prompts that specify speech need the 32B.
- **The number of videos checked is small.** Only 5 prompts (4 English, 1 Japanese), 1 seed each, at 512×512, 5 seconds, 20 steps. The Japanese result is a single video and cannot be called a tendency. Combinations with LoRA (4 and 8 steps), token reduction and core reuse, and other resolutions were not run.
- **The visual check is only a sheet of images.** Motion and audio have not been checked.
- **The difference in the 32B quantisation has not been separated.** The projection was made to fit an nvfp4 32B, and this Mac's 32B is GGUF.
- **The `-mlp` projections are not supported.** The distributor states that they fit better than the matrix-only versions.
- **The 4B file also includes the last 12 layers that are not used.** No tool has been made to create a file trimmed to the first 24 layers.
- **The cache key was checked in unit tests.** Generating repeatedly while switching projections in the app has not been checked.

Incidentally, during verification a fact unrelated to P3 was found. H3MacPi's tokeniser does not read H3-specific tags (7 of them such as `<d>` and `</d>`, IDs 151669–151675) as special tokens, and even on the 32B path it splits them as ordinary strings ("He says `<d>`Hello`</d>`" becomes 6 tokens in the reference implementation and 8 tokens in H3MacPi). This is the behaviour of the current 32B path and was not changed this time.

## 12. Material for a decision

| Aspect | Details |
|---|---|
| What is gained | The files on the text side go from 18.2 GB to about 2.8–4.9 GB (predicated on a change to loading). Memory at the text encoder stage falls by about 3.1 GiB |
| What is not gained | Generation time (unchanged), the range of long videos that can be generated (unchanged) |
| What is lost | The same images as the 32B (they become different images). Dialogue tags. Modes other than T2V (for now) |
| Remaining work | The model configuration without the 32B (registration, import, memory plan), the UI, the generation record, the 4B distribution form (including checking redistribution terms), and individual verification of the other modes |

- In terms of memory, the effect only appears for short videos where the text encoder is the peak, and that value (4.75 GiB) is not a problem even on a 16GB Mac.
- Therefore the only reason that could justify putting it into the product is download and disk size.
- Keeping it as a diagnostic setting has no effect on the default path (if it is not set, nothing changes).

## 13. Reproduction steps

The files are in `~/H3MacPi-models/ClipProj/` (the four downloaded files in `dl/`, links named `model.safetensors` in `4b_int8/` and `4b_bf16/`, generation results and sheets in `out/`, and text conditioning in `cmp/`).

Generation:

```bash
P0_OUT=~/H3MacPi-models/ClipProj/out P0_SEED=7 tools/perf/p0_run.sh p1_v31_int8 512 512 124 20 H3_TEXT_PROJECTION=$HOME/H3MacPi-models/ClipProj/dl/mmh3-4b-ClipProj-v3.1.safetensors H3_TEXT_PROJECTION_ENCODER=$HOME/H3MacPi-models/ClipProj/4b_int8
```

Writing out the text conditioning and comparing with the reference (`ref_4b/` is a folder with the 4B's `config.json` and `qwen3vl_4b_bf16.safetensors` placed as `model.safetensors`):

```bash
build/bin/h3_text_projection_embed <tokenizer.json> ~/H3MacPi-models/ClipProj/4b_bf16 <projection> "<prompt>" engine.safetensors build/bin/h3_shaders.metal
```

```bash
~/H3MacPi-models/ph3-venv/bin/python -I tools/perf/ref_text_projection.py ~/H3MacPi-models/ClipProj/ref_4b <projection> engine.safetensors reference.safetensors --float32
```

The `--float32` reference computation uses about 17 GB of memory.
