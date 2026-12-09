# H3 Prompt Studio (working title) — Plan for a Standalone App for Prompt Enhancement and Clip Composition

English | [简体中文](PROMPT_PLAN.zh-Hans.md) | [繁體中文](PROMPT_PLAN.zh-HK.md)

Created 2026-11-20, revised 2026-11-21, 2026-11-25 (change to a standalone app; baseline is the H3MacPi v0.12.2 tag, branch prompt-p0), 2026-11-26 (plan to use the same Qwen3.5-9B as the app's lightweight encoder; the local LLM uses neither llama.cpp nor MLX, but runs on the same in-house implementation as the app's engine. §9.1, §9.5), 2026-11-30 (baseline is the H3MacPi v0.13.1 tag; the first evaluation candidate for the local LLM is Qwen3-VL-4B, which the v0.13.1 lightweight encoder installs, the lightest candidate is 2B, and in-house generation validation L0–L2 moved up to immediately after H0. The LLM that writes text and the text encoder used for H3 generation are chosen separately. §2.7, §9.6, §11). A plan for a feature that rewrites short requests into prompts in the format H3 learned, and a feature that assembles clips from a story. **It is not built into the H3MacPi body; it is a separate macOS helper app.** The helper asks H3MacPi's local API to generate. The first version does not change the app's inference engine, project format, or generation screens.

This version was rewritten to match the "H3 Prompt Studio (working title) Implementation Plan" (2026-11-25) provided by the user. What that plan says about the API was checked against the source of the v0.12.2 tag (§2.4). Changes from the previous policy (the 2026-11-21 plan to run 32B through all layers inside the engine) are in Appendix D; earlier changes are in Appendices B and C.

The 2026-11-30 revision follows the "H3 Prompt Studio (working title) Implementation Plan — PK-compatible revision" (baseline v0.13.1) provided by the user. What that plan says about v0.13.1 was checked against the tag source and the local model files (§2.4, §2.7). The list of changes is in Appendix E.

- Official video specification: https://huggingface.co/MiniMaxAI/MiniMax-H3 (`docs/VIDEO_PROMPT_WRITING_GUIDE_base_en.md`, `docs/VIDEO_PROMPT_WRITING_GUIDE_ref_en.md`)
- LLM skill with the same content: https://github.com/MiniMax-AI/MiniMax-H3/tree/main/skills/h3-prompt-writing
- Official image PE: https://huggingface.co/MiniMaxAI/MiniMax-H3-Image-PE
- H3MacPi v0.13.1: https://github.com/qg-hs/H3MacPi/tree/v0.13.1 (API is `docs/API.md`. Lightweight encoder plan is `plans/QWEN35_ENCODER_PLAN.md`)
- Qwen3-VL mapping keys: https://huggingface.co/kamahara/Qwen3-VL-PK-MiniMax-H3

## 1. Purpose and policy

### 1.1 Purpose

- Rewrite short Chinese requests into prompts in the format H3 reads. For video, the Context-IR format (§2.1); for images, a detailed caption (§2.2).
- From a short story, create a production plan with characters, setting, visual style, audio policy, and per-clip instructions, then edit it and generate with H3MacPi.
- Compare and evaluate enhanced candidates, and keep them in a form that reproduces the conditions.
- H3MacPi passes prompts to the model as-is (§2.4). Handwritten prompts in the official format already give the same result. **The advantage of this feature is eliminating the effort of writing while following the format.** In Phase 0, expanded English Context-IR produced videos closer to the request than short Chinese originals (§2.6). However, it is not separated out which of language, format, or detail had the effect.

### 1.2 Design decisions

1. The H3MacPi body continues to handle image/video generation, generation models, LoRA, RefMod, and management of outputs and latent files.
2. The helper handles prompt enhancement, production plans, asset mapping, preparation of generation conditions, generation requests through the API, and comparison evaluation.
3. First-version integration with H3 is built only on the existing API of v0.13.1. The app's inference engine, project file format, and generation screens are not changed. The LLM that generates text is added as a **separate worker** built from the C and Metal code shared with the app's engine (§9.6), and the H3 generation path is protected by regression tests.
4. Production plans use the helper's own save format. H3MacPi's `project.json`, records, and latent files are not directly rewritten.
5. Lock the prompt the user adopted; do not re-expand it with an LLM just before sending. Generation always starts from an explicit user action.
6. Make the LLM endpoint replaceable. During development, use an existing external LLM environment; for the distributed version, aim for local inference that does not require Python. The local LLM **only reads and shares** the Qwen weights placed by the app's lightweight encoder without modification, and does not use the H3 mapping keys (matrices) or LoRA for text generation (§9.6). Validation of in-house generation does not wait until H6; it starts right after H0 (L0–L2 in §11).
7. On the same Mac, memory and GPU are shared by both apps. **Do not assume that making it a separate app solves the memory problem** (§9.2).
8. The name is provisionally H3 Prompt Studio. The app name, distribution repository, standard LLM, and default level will be decided after evaluation.
9. **The LLM that writes text and the text encoder used for H3 generation are chosen separately** (2026-11-30). For example, a 4B LLM can compose clips, and the connected generation can use the standard (32B) encoder. The v0.13.1 lightweight encoder cannot be used for continuation, chained generation, custom clips, or audio specification (§2.7).

### 1.3 Scope

| Feature | Input | Output |
|---|---|---|
| Image enhancement | Short text, reference images, editing instructions | Prompt for image generation/editing, aspect ratio suggestion |
| Video enhancement | Short text, first/last images, reference assets, existing video | Video prompt including motion, temporal flow, camera, and audio |
| Clip assembly | Story, target length, shared settings, assets | Editable clip structure and generation conditions for each clip |
| Generation request | Adopted prompt and generation conditions | Request to H3MacPi, progress, mapping to results |
| Evaluation and history | Multiple enhancement candidates, comparison conditions | Evaluation records, result lists, reproducible experiment conditions |

Out of scope for the first version is §14.

## 2. Established facts

### 2.1 Video: H3-Context-IR and the official guide (MiniMaxAI/MiniMax-H3 `1cc7549f`, retrieved 2026-11-20)

- The H3 system has three parts: Context-IR (input interpretation and rewriting), H3-Base (768p generation), and Regenerate-2K. Context-IR is a process using multiple hosted models and is **not public**. Instead there is an API and a guide, and building your own preprocessing according to the guide is recommended.
- There are two guides. `base_en` (15,773 bytes, sha256 `2cfebc09…`) covers T2VA / I2VA / FL2VA / L2VA, and `ref_en` (23,553 bytes, sha256 `1e574f35…`) covers Ref2VA. `references/base-en.txt` and `ref-en.txt` in the GitHub skill (commit `a107547f`) are the same size.
- **Basic mode shape**: the first line is the image alignment instruction (absent for T2VA), a blank line, then three fields.

  ```text
  integrated_multimodal_description: [Shot 1] ...

  overall_soundscape: ...

  non_diegetic_music: ...
  ```

- **The alignment instruction is fixed text** (`N` is the last shot number, `S.SS` is the video length with two decimals):
  - I2VA: `For the target video, at 0.00 seconds into the target video, <Picture 1> (from [Shot 1]) is fully referenced.`
  - FL2VA: `How the reference pictures align with the target video — Picture 1 (from Shot 1) aligns with the 0.00-second mark of the target video; Picture 2 (from Shot N) aligns with the S.SS-second mark of the target video.`
  - L2VA: `How the reference pictures align with the target video — <Picture 1> (from [Shot N]) aligns with the S.SS-second mark of the target video.`
- **Rules for the body** (excerpt):
  - At the start of `[Shot 1]`, the style and the first composition (`Live-action, cinematic, a medium-wide shot frames...`).
  - The second and later shots start with the cut time: `[Shot 2] At 00:03.500, the camera cuts to...`. Times increase monotonically and stay within the video length.
  - For the camera, write "movement type + amplitude + speed" inside the sentence (`The camera pushes in with small amplitude at slow speed toward...`). Types are Zoom / Push / Pan / Truck / Tilt / Pedestal / Arc / Tracking / Static / Shake / POV / Roll.
  - Speakers are `(S1)`, `(S2)`. Dialogue goes inside `<d>[English] ...</d>` **verbatim** (no translation or paraphrase). Narration is `says in an off-screen voiceover`. Dialogue spanning a cut uses `<scenetrans>`; dialogue cut off at the end uses `<cutoff>`.
  - Text visible on screen goes verbatim inside English double quotes.
  - `overall_soundscape` is 1–4 sentences, `non_diegetic_music` is 1–3 sentences. If none, `N/A`.
  - FL2VA is basically one shot.
  - Descriptions are in English. Only dialogue, lyrics, and on-screen text remain in the original language.
- **Ref2VA shape** has six fields: `subject_definitions`, `summary`, `retention_analysis`, `detailed_description`, `overall_soundscape`, `non_diegetic_music`. Labels are `<Subject N>`, `<Picture N>`, `<Video N>`, `<Audio N>`. `summary` starts with the task type, such as `[reference generation]` or `[video continuation + keyframe completion]`.
- Output length is 4–15 seconds. Dialogue supports 11 languages including Chinese.
- **Times written in the prompt are staging instructions, not signals that strictly control H3.** In Phase 0, Creative cuts switched around the written times (Appendix A.4), but accuracy is not guaranteed.

### 2.2 Image: official PE (MiniMaxAI/MiniMax-H3-Image-PE `35603d4b`)

- The T2I PE is a fine-tune of Qwen3.8-27B (structure `qwen3_5`, FP4, about 19 GiB GPU memory). It is not bundled in the first version. It is used from an external endpoint as a quality baseline candidate (§9.1).
- The distribution contains `prompt/t2i/system_prompt.txt`, `prompt/t2i/task_prompt.txt`, `prompt/t2i/request_params.json`, `prompt/edit/task_prompt.txt`, and `prompt/manifest.json` (sha256 of each file).
- T2I output has two items: `expanded_caption` and `aspect_ratio` (one of 1:1, 5:4, 4:3, 3:2, 16:9, 21:9, 4:5, 3:4, 2:3, 9:16). When the user has decided the ratio, the returned ratio is not used.
- The editing PE is published as **prompt only**, and is described as "use it with any model that can read images" (in development). Output is `expanded_caption` and `target_aspect_ratio`.
- The exact version, output specification, and terms of use and redistribution will be rechecked when adopting it.

### 2.3 Licenses

- Qwen3-VL-32B-Instruct, Qwen3-VL-8B-Instruct, and their GGUF (official Qwen) are Apache-2.0.
- The MiniMax-H3-Image Community License (2026-11-10) includes "prompt-enhancement models" and Documentation in Materials. Distribution requires a copy of the agreement and NOTICE, and the EU, UK, South Korea, and the United States are outside the territory.
- The video guides are in the MiniMaxAI/MiniMax-H3 repository (MiniMax H3 Community License). Whether the app may fetch and store the guide text **has not been confirmed by reading** (§13).
- GitHub's MiniMax-AI/MiniMax-H3 has no license file that GitHub recognizes.

### 2.4 H3MacPi's API and the generation side (checked with v0.12.2 on 2026-11-25, rechecked with v0.13.1 on 2026-11-30. Line numbers are for v0.13.1)

- From v0.11.0 to v0.12.2 there are 29 commits, and from v0.12.2 to v0.13.1 there are 73 commits. As of 2026-11-30, main (`22d7642`) is one commit before the v0.13.1 tag (`e5d7f5a`), and the difference is only the version-number commit (`Info.plist`). The items in this section are unchanged in v0.13.1. The lightweight text encoder added in v0.13.1 is §2.7.
- **Prompts pass straight through.** Video is tokenized and passed as-is to the text encoder. Neither alignment instructions nor field names are added. Only for image editing, `Edit <Picture 1>. ` is prepended to instructions that do not start with `Edit <Picture 1>.` or `subject_definitions:` (`src/core/h3_image.c:371`).
- **API** (`GenerationViewModel+API.swift`, `docs/API.md`):
  - The port defaults to 8420. It can be changed with the environment variable `H3_API_PORT` (to run another build under test next to the installed one. `GenerationViewModel+API.swift:19`).
  - There are `POST /api/window/show` (detailed settings, model management and its sections, from v0.13.1 the lightweight encoder setup `text_encoder_setup` and model download for models with a lightweight encoder selected `model_download`, and closing sheets. `GenerationViewModel+API.swift:53`), `GET /api/preview`, `GET /api/models/detail`, and `POST /api/models/select`.
  - **There is no job ID and no requester-side ID.** Results can only be determined from "the current result" (`/api/result/video`) and the list of videos in the project.
  - **`POST /api/generate` may change the form partway through validation and then return `400`** (it sets `generationKind = .video` before checks such as step count. `GenerationViewModel+API.swift:1402`). Even when rejected, the form is not necessarily left as it was.
  - Omitting `loras` makes that job run without LoRA. Writing LoRA strength etc. saves them as settings on the app side.
- **Step count**: normal models take 2–40 (`stepsRange`, `GenerationViewModel.swift:9`. v0.11.0 was 3–40). HyperFlow H3 Flash allows only 4, 6, and 8, and rejects LoRA, speeds other than `quality`, `reuse` other than 1, `dit_layers` other than 50, `renoise`, etc. pi-H3 is 2 or 4 according to the adapter (`PiH3Rules.steps`, `PiH3Rules.swift:8`), and returns `409` if it does not match.
- **Custom clips** (`CustomClips.swift`. Unchanged from v0.11.0. Not usable with the lightweight encoder. §2.7):
  - Each clip is an integer from 3 to 15 seconds. Images are `same` / `references` / `frames`, and audio is `carry_on` / `file` / `none`.
  - The second and later clips inherit the last 22 frames of the previous clip (about 0.9 seconds, `continuationFrames`, `Continuation.swift:34`). **Only a clip with its own first image (`images` is `frames` and `first_frame_path` exists) connects as a cut** (`startsFresh`). Setting `references` alone leaves it as a continuation.
  - Audio `none` means "no lip sync; the clip produces its own sound", not silence (`CustomClips.swift:28`).
  - The frame count rounds a 24 fps duration up to `5 + 17k` (`h3AlignedFrameCount`, `H3Engine.swift:341`).
  - The clip prompt is joined by `chainClipPrompt` (`ChainGeneration.swift:66`) as "shared + `\n\n` + clip". If shared is empty, only the clip; if the clip is empty, only shared.
  - `POST /api/project/join` joins a chain of continuations; it does not join an arbitrary sequence of videos.
- **Storyboard file** (`StoryboardFile`, `ClipPrompts.swift:14`, version 2): shared `prompt` and `clips`. The custom clip editing screen can load and export it, and it is said to be fine to "write by hand or with any tool". Unknown keys are ignored. **If the helper exports in this format, it can be passed to the app's form without a new API** (generation does not start).
- Continuation generation is latent locking; nothing is added on the text side.
- The development machine is an M5 with 24 GB. The resident memory of the M5 is about 18 GiB with the int8 DiT (HYPERFLOW_PLAN §1).
- The app is a single Swift package at `native/H3MacPi` (`CH3`, `H3Engine`, `H3Upscale`, `H3MacPiSpike`, `H3MacPi`, `H3MacPiTests`), and `package_app.sh` builds only this package with `swift build --package-path`.

### 2.5 Text encoder weights and what the engine can do now (confirmed on real hardware on 2026-11-21)

**This section is the basis for the 2026-11-21 plan (run 32B through all layers inside the engine). This version puts that plan on hold (§9.3).** It is kept as fact.

- **Qwen3-VL-32B-Instruct has 64 layers** (not 62). Width 5120, intermediate 25600, 64 attention heads, 8 KV heads, vocabulary 151,936. The output layer (`lm_head`) has separate weights from the embeddings (`tie_word_embeddings` is false).
- **The official distribution (MiniMaxAI/MiniMax-H3's `text_encoder/`) is Qwen3-VL-32B-Instruct (`0cfaf481`) itself.** Of 23 files, the SHA-256 of 22 files except `tokenizer_config.json` match. The weights are 14 shards, 62.13 GiB (BF16), and include all 64 layers, the final norm, and `lm_head`.
- The engine reads only the first 50 layers (`TEXT_RELEASED_LAYERS = 50`, `src/model/h3_text_encoder.c:20`). H3 uses the output of layer 50 (before the final norm).
- **Environments installed as GGUF have only 50 layers.** The H3-specific GGUF has only 50 layers and the image part. Official Qwen GGUF (64 layers) is truncated to 50 layers on import (`ModelImport.swift:257`). The output layer is also dropped (`src/io/h3_gguf.c:433`). The ComfyUI-format int8 also has 50 layers.
- What is missing is layers 51–64, the final norm, and the output layer. About 4.50 GiB in Q4_K_M.
- **The engine reads weights one layer at a time, expands them to BF16, computes, and discards them** (`src/io/h3_quant.h:6`). Generating one token at a time this way takes about 10 seconds per token. Generation needs a path that keeps weights loaded, and only 4-bit (about 17.4 GiB) fits in 24 GB.
- What the engine lacks: loading of layers 51 and later, the final norm, and the output layer; KV cache; per-token attention; linear kernels that compute while quantized; a sampler.
- H3's tokenizer adds 7 H3 tags (IDs 151,669–151,675) (`src/io/h3_tokenizer.m:298`). Since v0.11.0, the path through the text projection rejects these IDs (`TEXT_STOCK_VOCAB`).
- The small candidate Qwen3-VL-8B-Instruct (36 layers. GGUF Q4_K_M 4.68 GiB) has the same structure as 32B.

### 2.6 What Phase 0 found (Appendices A.2–A.4)

- **Text stage**: Claude API (`claude-opus-5-5`) wrote 20 cases × 3 levels × 2 instruction types, and 119 of 120 passed all format checks. Dialogue and on-screen text were included verbatim in every case.
- **Generation stage**: With H3MacPi 0.11.0 (41), MiniMax-H3 GGUF, 672×384, 20 steps, no LoRA, seed 20261121, we made 40 videos: 10 T2VA cases × 4 conditions (original, Minimal, Standard, Creative. Enhancement used the full official guide as the instruction) (total generation time about 6.1 hours).

  | Condition | As requested | Misses |
  |---|---:|---|
  | Chinese original | 2 / 10 | Swapped places/people, counts, unrequested anime style |
  | Minimal | 9 / 10 | Number of balloons |
  | Standard | 9 / 10 | Ambiguous spatial relation between astronaut and window |
  | Creative | 10 / 10 | (Limited to these 10 cases and 1 seed) |

- Judgments are based on 5 frames extracted from each video. **Motion and audio throughout the video have not been checked.** The average per video (original 531 seconds, enhanced 550–560 seconds) is H3 generation time and excludes LLM time, model loading, and shutdown.
- **Interpretation constraints**: Because Chinese originals were compared with English Context-IR, the effects of language, structure, and detail are not separated. There is only one seed, and it is unknown whether this generalizes to other models or prompts. **Standard is the temporary on-screen default, and the official choice will be decided after the additional evaluation in §12.2.**

### 2.7 The v0.13.1 lightweight text encoder (confirmed on 2026-11-30 with the tag and local files. Line numbers are for v0.13.1)

An outcome of the app's plan `plans/QWEN35_ENCODER_PLAN.md`. Instead of H3's text encoder (Qwen3-VL-32B), a small Qwen and a small file that maps its features to H3's sentence conditioning can be used.

- **Choices** (`TextEncoderChoice`, `TextEncoderSetup.swift:81`). The ID used by the API and the model folder read by the engine:

  | API ID | Model (as distributed) | How it maps to H3 | Model weights |
  |---|---|---|---:|
  | `standard` | Qwen3-VL-32B in the video model folder | As H3 | — |
  | `qwen3vl-4b` | Qwen/Qwen3-VL-4B-Instruct (`ebb281ec`) | Mapping keys (1 layer, 52.5 MB) | 8.88 GB |
  | `qwen3vl-4b-4layer` | The same 4B | Mapping keys (features of 4 layers, 209.8 MB) | Same as above |
  | `qwen3vl-2b` | Qwen/Qwen3-VL-2B-Instruct (`89644892`) | Mapping keys (42.0 MB) | 4.26 GB |
  | `qwen3.5-9b` | Qwen/Qwen3.5-9B (`c2022362`) | Projection + LoRA (0.53 GB total) | 19.31 GB |
  | `qwen3.5-9b-mlx4` | mlx-community/Qwen3.5-9B-MLX-4bit (`938d8919`) | Same projection + LoRA | 5.95 GB |

  Weight sizes are the sum of safetensors in `TextEncoderCatalog.swift` (decimal GB), not memory usage. The three mapping keys total 0.30 GB from kamahara/Qwen3-VL-PK-MiniMax-H3 (`7fd37b01`). **The two 4B choices read the same 4B folder** (`encoderComponentID`). "4 layers" means using the features of 4 layers of the 4B, not a model with only 4 layers.
- **Location and manifest**: `~/Library/Application Support/H3MacPi/TextEncoders/<repository name>/` (can be changed with `H3_TEXT_ENCODER_DIR`. `TextEncoderSetup.swift:34`). Models are placed with the original file names, and `H3_TEXT_ENCODER_PROVENANCE.json` (`:54`) records the source, revision, SHA-256, and byte count of each file. `verified` (`:64`) means "the manifest's revision and hashes match the fixed values, and each file has the manifest's size"; it does not re-read and hash every file on each call.
- **API**:
  - `GET /api/text-encoders` (`GenerationViewModel+API.swift:323`): for each choice, `id`, `label`, `ready`, `selected`, `takes_images`. For lightweight ones, `download_bytes`, `missing_bytes`, and for each element of `components`, `repo`, `revision`, `directory`, `present`, `verified`, `bytes` (`TextEncoderSetup.swift:399`). Also the overall `directory`, setup state `setup`, and whether the license has been agreed to. **A new API for the helper to learn the weight location is no longer needed** (§9.6).
  - `POST /api/text-encoders/setup` (`GenerationViewModel+API.swift:334`): starts setup (download and verification) with `id` and `confirm_license: true`.
  - `POST /api/generate`: both video and image accept `text_encoder`. **Omitting it means `standard`** (video `GenerationViewModel+API.swift:1642`, image `:894`). It is not the value selected in the form.
  - `GET /api/status`: the video form's `text_encoder` (`GenerationViewModel+API.swift:684`) and the image form's `text_encoder` (`:712`).
- **What the lightweight encoder cannot do** (`requestProblem`, `TextEncoderSetup.swift:213`. `textEncoderValidationMessage`, `:629`): text, first/last images, image references, and RefMod are usable (`takes_images` is true for all). **Reference video/audio, continuation, chained generation, custom clips, and audio specification (lip sync) are not usable** (`continuation != nil || isChained || usesCustomClips`, `:643`).
- **Images**: MiniMax H3 Image can use the lightweight encoder. P-H3-Image is `standard` only (`GenerationViewModel+Images.swift:185`).
- **`ready` for `standard` is always true.** The video model folder may not have the 32B (models can be installed without the standard encoder. `without_text_encoder`, `GenerationViewModel+API.swift:569`). In that case the generation screen asks the user to select a lightweight encoder. The API's `ready` alone cannot tell whether the 32B is present.
- **Local 4B and 2B files** (confirmed 2026-11-30. They are not in the app's default location; verification was done with the 2B in `~/H3MacPi-models/release-0.13.1-te/` and the 4B in the NAS backup (`/Volumes/home/H3MacPi-archive/2026-11-30/qwen35/textencoders_test/`)):

  | | 4B | 2B |
  |---|---:|---:|
  | Language model layers | 36 | 28 |
  | Width | 2560 | 2048 |
  | Attention heads / KV heads / head width | 32 / 8 / 128 | 16 / 8 / 128 |
  | Vocabulary | 151,936 | 151,936 |
  | Tensors | 713 | 625 |

  Both have `tie_word_embeddings` true, no `lm_head` tensor, and do have the final norm (`model.language_model.norm.weight`) and input embeddings. **The projection to the vocabulary can use the input embeddings; there is no need to add and fetch an output layer.** The chat template is in `tokenizer_config.json`, and the end token is `<|im_end|>`. What is missing from the catalog is `generation_config.json` (sampling defaults) and image preprocessing settings (`preprocessor_config.json` etc.).
- **What the engine can do now**: `h3_text_encode_projected_bf16` (`src/model/h3_text_encoder.h:48`) and others pass the layers of the small Qwen3-VL through the layers read by the mapping keys and return features. Images are read by the small model's own vision tower (`h3_text_encode_multimodal_projected_bf16`). There is no final norm, vocabulary projection, KV cache, or per-token generation. **It is not a text generation API.**

## 3. Overall structure

```mermaid
flowchart TD
  subgraph Studio[H3 Prompt Studio.app]
    UI[SwiftUI: enhancement / production plan / evaluation]
    PS[PlanStore: production plans and version history]
    PO[PromptOrchestrator / TemplateRegistry]
    VAL[Validation: schema and locked constraints]
    HC[H3APIClient / GenerationCoordinator]
    UI --> PO
    UI <--> PS
    PO --> VAL --> PS
    PS --> HC
  end
  subgraph Providers[LLM endpoints]
    EXT[External OpenAI-compatible server / Claude API]
    WORKER[Local LLM worker that runs only when needed]
  end
  PO <--> EXT
  PO <--> WORKER
  subgraph H3[H3MacPi]
    API[Local API]
    ENGINE[Image/video generation engine]
    ASSETS[Projects, outputs, latent files]
    API --> ENGINE --> ASSETS
  end
  HC <--> API
  HC --> PS
```

### 3.1 Components

| Component (provisional name) | Responsibility |
|---|---|
| PromptStudioApp | Image/video/clip editing, comparison of enhancement candidates, pre-generation confirmation, progress display |
| StudioCore | Codable data types, locked constraints, versions, schema validation, duration calculation |
| PromptOrchestrator | Input organization, template selection, LLM response validation, creation of adoptable candidates |
| TemplateRegistry | Templates such as Context-IR and PE, with their versions, sources, and hashes |
| LLMProviders | Endpoint abstraction (text and image input, structured output support, cancellation, release) |
| H3APIClient | Authentication, API types, state retrieval, error classification |
| H3RequestCompiler | Turns a production plan into concrete v0.13.1 generation requests |
| SharedModelResolver | Uses `GET /api/text-encoders`, the fixed catalog, and the manifest to find the Qwen weights placed by the app by reading only (§9.6). When the app is not running, re-verifies a previously confirmed location |
| NativeLLMWorker | A separate process built from the C and Metal shared with the app's engine. Loading Qwen3-VL, prefill/decode, KV cache, sampling, shutdown (§9.6) |
| EncoderCompatibilityPolicy | From the `text_encoder`, model, and task type used for generation, decides feasibility, how to write dialogue (whether to annotate its pronunciation), and warnings (§2.7, §7.4) |
| GenerationCoordinator | Sends one at a time, matches results, reconnects, dependencies, execution records |
| PlanStore | Saves production plans, asset references, evaluations, and execution records |
| EvaluationKit | Loads Phase 0 cases, comparison jobs, output of results and metrics |

### 3.2 Locations

```text
native/PromptStudio/          # Separate Swift package. Does not import H3MacPi components
  Package.swift
  Sources/StudioCore/ PromptStudioApp/ H3APIClient/ LLMProviders/
          SharedModelResolver/ NativeLLMWorkerClient/
  Resources/Prompts/image/ video/ project/
  Tests/StudioCoreTests/ H3APIClientTests/ PromptOrchestratorTests/
plans/PROMPT_PLAN.md       # This plan
tools/prompt_phase0/          # Phase 0 evaluation tools (kept)
```

- The location of the LLM worker (provisional `h3_llm_worker`) is decided in L1. It is built from the same C and Metal sources as the app as a separate executable, and the app does not depend on it. First create an LLM-specific entry point and extract shared components in small pieces (§9.6).

- Since `package_app.sh` builds only the `native/H3MacPi` package, using a separate package adds no dependency to the H3MacPi and signed DMG builds (§2.4).
- Calculations shared with the app (frame count rounding, clip prompt concatenation) are reimplemented in the helper, and unit tests confirm they produce the same values as v0.13.1.
- Builds put `--scratch-path` outside Google Drive (this folder is synced).

### 3.3 Share weights, separate compute paths (2026-11-30)

```mermaid
flowchart TD
  M[Original Qwen3-VL-4B / 2B weights] --> W[LLM worker: all layers, final norm, vocabulary projection]
  W --> T[Text of the adopted prompt]
  T --> U[H3 Prompt Studio]
  U --> A[H3MacPi local API]
  A --> E[H3 sentence conditioning: intermediate layer features]
  M --> E
  K[Mapping keys: 4B 1 layer, 4B 4 layers, 2B] --> E
  E --> D[DiT: image/video]
```

- The mapping keys do not turn the small model into a small LLM for H3. **They are matrices that map intermediate-layer features of Qwen3-VL-Instruct to H3's 5120-dimensional sentence conditioning.** They are not used for text generation.
- The worker runs through the final layer and chooses the next token with the final norm and vocabulary projection. The H3 side uses the selected intermediate layer and the mapping keys (for 9B, the projection and LoRA). The two do not share KV caches, outputs, or GPU objects. **Only the weight files on disk are shared** (memory is not shared).
- The same applies to 9B. Text generation does not apply the H3 projection or LoRA (§9.5).


## 4. Prompt enhancement

### 4.1 Common flow

1. Receive the request, generation type, assets, length, and locked constraints.
2. Separate the request into **locked constraints** (number of people, counts, colors, proper nouns, on-screen text, dialogue, things that must not change) and things that may be supplemented.
3. Select a template matching the type and ask the LLM for structured output.
4. Read the output as JSON and validate required items, types, lengths, enum values, reference IDs, and conflicts with locked constraints.
5. If it fails, show the reason and have it corrected once. If it still fails, keep the original text and report an error. Do not start generation.
6. Show the differences between the enhanced candidate and the original, along with warnings. The user can adopt, edit, or redo the enhancement.
7. Lock and save the adopted prompt and generation conditions.

- For endpoints with structured output, use a JSON schema (OpenAI-compatible uses `response_format`, Claude API uses `output_config.format`). For endpoints without it, combine a "return only JSON" instruction with strict validation on the helper side.
- File paths, model names, URLs, and numbers returned by the LLM are not sent to the API as-is. They are checked against existing asset IDs and allowed settings. The LLM does not operate the API directly.

### 4.2 Levels

| Level | Policy |
|---|---|
| Original | Use unchanged |
| Translation only | Faithfully translate the original into English. Add no information. Also used for evaluation (E2 in §12.2) |
| Minimal | Only conform to the format. Add no people, objects, or events not in the original. One shot |
| Standard | Supplement appearance, order of motion, camera, and audio. Basically one shot. **Temporary default** |
| Creative | Also propose shot breakdown and music, within a range that does not conflict with the request |

- At any level, explicitly specified conditions, dialogue, and on-screen text are not changed. If a change seems better, present it as a separate candidate and ask the user to adopt it.
- The language of the prompt body and the language of on-screen text and dialogue are saved separately.

### 4.3 Video

- **The LLM writes four strings**: the contents of `integrated_multimodal_description`, `overall_soundscape`, and `non_diegetic_music`, plus a Chinese summary for confirmation (not included in the prompt). Alignment instructions, field names, and blank lines are added by the helper (the same assembly as Phase 0's `enhance.py`).
- The mode is determined by the input.

  | Input | Mode | Alignment instruction |
  |---|---|---|
  | No image | T2VA | None |
  | First image only | I2VA | I2VA fixed text |
  | First and last images | FL2VA | FL2VA fixed text (`N` counts the shots in the body, `S.SS` comes from the frame count in §5.3) |
  | Last image only | L2VA | L2VA fixed text |
  | Reference assets | Ref2VA | Six-field form. Separate the role of references and what to preserve. Check whether the model used supports Ref2VA |
  | Continuation | Undecided | §13. Decide by evaluation the form for writing the state inherited from the previous clip, the next change, and the ending state |

- Write subject traits, starting state, main motion, ending state, speed, camera, ambient sound/dialogue/music. Do not cram too much motion into a short clip such as 5 seconds.
- In I2VA and FL2VA, an LLM that has not seen the image does not assert its appearance. It writes motion, camera, and audio (in Phase 0 this was possible without showing the image).
- For lip sync, put the fixed audio file, start position, dialogue, and facial expression/movement in separate items, and the LLM does not change the content of the specified audio.
- **Validation**: the body starts with `[Shot 1]` and numbers are sequential, cut times increase monotonically and stay within the length, the original dialogue appears inside `<d>` with not a single character changed and has a language tag, on-screen text appears verbatim inside double quotes, field names are not mixed into the content, the description is in English, the sentence counts of the fields, the Chinese summary is not empty (cannot be constrained by JSON schema. There was one case in Phase 0), token count is within the limit (the app's dedicated text encoder kernel supports up to 7,936).

### 4.4 Image

- T2I: organize subject, composition, environment, lighting, style, on-screen text, and conditions to preserve.
- Editing: separate what changes from what is preserved, and keep the order of reference images. Match `<Picture 1>` etc. in the prompt with the order of `references` in the API. The number of references, token limit, and whether the model can edit depend on the model; do not rely on fixed values.
- Provide a slot for receiving the official PE shape (`expanded_caption`, aspect ratio suggestion). Whether to use the official T2I instructions as-is with a general LLM or to write our own instructions will be decided by evaluation.
- Only when the LLM can read images, read the contents of reference images. When it cannot, use the user's description and do not assert the contents of images it has not seen.
- Aspect ratio is only a suggestion. The actual size follows the user's choice, the app's size range, and memory constraints.

### 4.5 Handling of the official guides and prompts

- The two video guides and the image PE prompts are not bundled. They are fetched from fixed revisions, SHA-256 is verified, and the license text is saved alongside. Whether fetching is allowed will be decided after reading the license (§13). If not allowed, write with our own instructions only.
- Our own instructions (level descriptions, short versions, story use) are placed in the repository. Do not copy official text.
- Templates have IDs, versions, and hashes, and are recorded in the enhancement record (§6).

## 5. Clip assembly

### 5.1 Stages

1. Decide the story, target length, screen aspect ratio, and characters.
2. Create the settings (Project Bible: character appearance/clothing, setting, visual style, audio policy, locked constraints).
3. Divide into scenes, and propose each scene's purpose, before/after state, connection method, and length.
4. Identify the first images and reference assets needed for each clip. Mark missing assets as "unresolved".
5. Create the shared text and each clip's prompt (§5.4).
6. Validate conflicts, length, connection conditions, and unresolved assets, and have the user edit and approve.
7. Convert the approved plan into H3MacPi's `clips` and other API requests.

- Initially, the editing focuses on text-based composition. Processing that views generated videos with an image-capable LLM and reflects them in the next clip is a later stage (H7).
- Character consistency is ensured by images. Cuts require a first image (§5.2). Creating character and setting images with H3 Image and passing them is a later stage.

### 5.2 Separate connection method and generation method

| Item | Example values | Meaning |
|---|---|---|
| connection | independent / continuation / cut | Relation to the previous clip |
| conditioning | text / frames / references | Generation conditions for that clip |
| audioMode | generated / carryForced / forcedFile / muteRequested | Audio intent |

- In v0.13.1 custom clips (same as v0.12.2), the second and later clips are continuations by default. They start fresh and connect as a cut only when `images: "frames"` and an existing `first_frame_path` are specified. Setting only `references` does not make an independent cut (§2.4).
- In the first version, do not show on screen that independent T2V shots are joined by cuts. Treat independent shots as separate generation requests, and leave joining them in any order to a future editing feature.
- `audio: "none"` means no lip sync, not silence. The intent to be silent (`muteRequested`) is either handled later or shown as unsupported.
- **With the lightweight encoder, custom clips, chained generation (`chained`), continuation (`continue_from`), and audio specification (`forced_audio_path`) cannot be used** (§2.7). The LLM that thinks about the plan may use 4B, 2B, or 9B, but connected generation requires `text_encoder: "standard"` and is impossible with a video model that omits the 32B. In that case, offer three options: (a) have the user select a model with the standard encoder, (b) generate independent shots one at a time with the lightweight encoder (resulting in separate videos with no joins or continuations), (c) save the production plan. **Do not switch encoders automatically. Do not silently download the 32B.**

### 5.3 Duration calculation

Custom clips are integers from 3 to 15 seconds each at 24 fps. Frame count rounds up to `5 + 17k`. Continuations overlap by 22 frames, and cuts via first image do not overlap (§2.4).

```text
F(s) = 5 + 17 * ceil((24*s - 5) / 17)        # s is an integer from 3 to 15
joinedFrames = sum(F(s_i)) - 22 * (number of boundaries joined by continuation)
estimatedSeconds = joinedFrames / 24
```

- This formula is used for on-screen display and tests. The actual length is confirmed with the app's generation records and the video file duration.
- Distinguish automatic chained generation (16–90 seconds) from custom clips, and do not speculatively expand the total upper limit of custom clips. Start by confirming with short plans.

### 5.4 Shared text and clip text

- The app makes "shared + `\n\n` + clip" the prompt for each clip (`chainClipPrompt`). **What the helper saves and displays as the adopted version of each clip is this concatenated text.**
- Simply concatenating complete Context-IR blocks breaks the shape, for example `integrated_multimodal_description` appears twice. There are two candidates, and which to use will be decided by evaluation at the H3 stage.
  - (a) Make shared empty and write a complete Context-IR for each clip. Pass the settings as input to the LLM. The plan up to 2026-11-21.
  - (b) Put a short natural-language text (style and characters) in shared, and write short instructions that are not Context-IR in each clip. The form of the example in the attached plan.
- When settings change, regenerate affected clips with the LLM (not text replacement). Show the before/after differences, and do not overwrite clips that were manually edited.

### 5.5 Changes and regeneration

- Give each clip a stable UUID, and keep versions of prompt, assets, settings, and results. When upstream changes, mark later clips connected by continuation and clips using the same assets as `stale`. Do not automatically delete or overwrite adopted files.
- The first version covers batch generation of custom clips and single regeneration of independent clips. Do not assume the existing API can replace one clip in the middle of a connected video and automatically reconnect the rest.

## 6. Data and storage

Production plans use the helper's own format, separate from H3's API shape. They are saved with Swift Codable and have a `schemaVersion`. Saving uses atomic file replacement, and files of unknown newer versions are not written back.

| Type | Main fields |
|---|---|
| PromptRevision | Original, enhanced candidates, adopted version, level, template ID and hash, LLM identifier/revision/quantization, sampling values, creation date, warnings |
| StudioProject / ClipSpec | Shared settings, assets, stable IDs, clip order, dependencies, length, prompts, connection method and conditions, audio |
| GenerationProfile | H3 model ID, **`text_encoder` used for generation (always explicit)**, LoRA names and strengths, size, steps, seed, `reuse`, `compute_mode`, `speed_mode`, `sampler`, etc. |
| SharedLLMModelRef | Endpoint of the LLM that writes text, source repository/revision/manifest hash, weight format, local folder (not written in records), verified state |
| PromptRenderRevision | Target encoder, rewrite rule version, original dialogue and reading (pronunciation annotation), final text to send, and the differences |
| AssetRef | ID within the helper, image `asset_id` (if any), path relative to the project, video file name, size and fingerprint if needed |
| JobRecord | Local UUID, plan version, hash of sent JSON, generation destination path, sent date/time, state, mapping to results, actual conditions |
| ResultRef | Output file name, relative path, generation date/time, seed, actual length, reference to the app's generation record |

```json
{
  "schemaVersion": 1,
  "projectID": "studio-project-uuid",
  "title": "From the forest to the ruins",
  "originalBrief": "A leopard-headed warrior awakens in a forest and heads for ruins",
  "targetDurationSeconds": 15,
  "aspectRatio": "16:9",
  "bible": {"visualStyle": "cinematic realistic fantasy",
            "characters": [{"id": "warrior", "appearance": "leopard-headed warrior",
                            "costume": "ancient Greek armor", "lockedTraits": ["leopard head"]}],
            "audioPolicy": "ambient sound, no music"},
  "h3Project": {"path": null},
  "assets": [{"id": "ruins-start", "kind": "image", "h3AssetID": null, "relativePath": null, "state": "missing"}],
  "clips": [{"id": "clip-001", "seconds": 5, "connection": "independent",
             "conditioning": {"mode": "text"},
             "prompt": {"original": "stands up in the forest", "accepted": "...", "revision": 1,
                        "templateID": "video-context-ir", "templateVersion": "1", "level": "standard",
                        "enhancerModel": "qwen3vl-4b", "enhancerRevision": "ebb281ec...",
                        "targetEncoder": "standard", "rendererVersion": "1"},
             "constraints": {"lockedTraits": ["leopard head"], "literalText": [], "dialogue": []},
             "audio": {"mode": "generated"}, "status": "planned"}]
}
```

- This is the shape inside the helper; it is not sent to `/api/generate` as-is.
- H3MacPi's untitled project changes folders when saved. When generating through the API, recommend a named project, and reconnect if it is moved externally. Image `asset_id` can be used, but do not assume videos have a similar stable ID. Show files that cannot be found as "unresolved".
- The save location is inside `~/Library/Application Support` or a folder chosen by the user. Do not write to the app's `project.json` etc.
- The app's API token and LLM keys are not saved in plans or evaluation records.
- **Export to the storyboard file (version 2)** is one of the "Export JSON" options. The app's custom clip editing screen can load it, so it can be passed to the app's form without starting generation (§2.4).

## 7. Integration with H3MacPi v0.13.1

The oldest supported version is v0.13.1. If the app version or model is unknown, check before generation and do not guess compatibility.

### 7.1 Connection and authentication

- Connect to `http://127.0.0.1:8420` with `URLSession`. The app's API is enabled by the user (off by default).
- Read `~/Library/Application Support/H3MacPi/api-token` and add `Authorization: Bearer <token>` to each request. Re-read at startup, reconnection, and on `401`. Do not put the token in URLs, command lines, logs, or exported files.
- Treat `401` as authentication failure and `403` as denial. Repeat `GET` if needed, but do not resend a generation `POST` whose acceptance is unknown.
- The first version connects only to this Mac (loopback). Use from other devices must be designed separately, considering the risk of leaking tokens, paths, and prompts over plain HTTP and the difference that paths belong to the other Mac.
- The port may be changed for development. However, changing the port does not separate the token file, save location, or GPU. Tests running two instances at once verify separation separately (on 2026-11-25, another session's measurement was doing the same on 8421).
- Whether to use App Sandbox and how to read tokens and assets (file selection, security-scoped bookmarks, etc.) will be checked according to the distribution method. If something cannot be read, say so.
- Even when the app is not running, the API is off, or authentication fails, editing, saving, copying, and JSON export of production plans are possible.

### 7.2 APIs used

| Method and path | Usage and cautions |
|---|---|
| `GET /api/status` | State of the main window's engine, whether generating, progress, `batch`, errors, current form. Not an indication of GPU usage of all windows |
| `GET /api/project` | Path of the open project, lists of videos and images, image `asset_id`, whether continuations can be made |
| `POST /api/project/new` / `/open` | Create/open with an explicit generation destination. Do not silently switch the user's current project |
| `POST /api/project/save` | Name an untitled project and move it. Reconnect after the move |
| `GET /api/models` / `/api/models/detail` | Video models and the one in use, its details and step choices |
| `POST /api/models/select` | Switch video model. Changes the app's settings, so only when the user approves |
| `GET /api/text-encoders` | Lightweight encoder choices, setup and verification state, weight locations (§2.7). Used both for selecting the generation `text_encoder` and for sharing local LLM weights (§9.6) |
| `POST /api/text-encoders/setup` | Start lightweight encoder setup. Only when the user agrees to the license (`confirm_license: true`). Then poll the state |
| `GET /api/image-models` | Image models and the one in use. The first version uses what is selected in the app |
| `GET /api/loras` / `/api/refmods` | Registered LoRA and RefMod, recommended settings, reference asset selection |
| `POST /api/generate` | Generation of images, videos, custom clips. `202` means accepted, not complete |
| `POST /api/cancel` | Stop the current generation. Since a job cannot be specified, only when it can be confirmed that it is the one the helper requested |
| `GET /api/result/video` / `/image` | The current result. Not a per-job result history |
| `GET /api/preview` | Intermediate view (when the feature is on and ready). Failure to get it is not treated as a failure |
| `POST /api/project/use-image` | Pass an existing image to the app's form. Only assets chosen by the user |
| `POST /api/project/join` | Join a chain of continuations. Not editing an arbitrary sequence |
| `POST /api/window/show` | Show the app's settings sheets (detailed settings, model management, lightweight encoder setup, downloads). Do not assume it comes to the front from another app |

### 7.3 Assembling generation requests

Do not send the production plan as-is; `H3RequestCompiler` assembles it using only existing API fields. Do not send free-form JSON written by an LLM.

```json
{"kind": "video", "text_encoder": "qwen3vl-4b", "prompt": "...", "size_profile": "custom-672x384",
 "seconds": 5, "steps": 20, "seed": "20261121", "speed_mode": "quality", "reuse": 2, "loras": [], "count": 1}
```

- **Always write `text_encoder`.** Omitting it results in `standard`, not the value selected in the form (§2.7).

- Images use `kind: "image"`, `image_size`, `seed`, `count`. For editing, put existing image absolute paths or the names of images in the open project into `references` in order. `reference_short_edge` and `reference_latents` only when needed. Do not mix video steps or LoRA into image requests.
- I2V uses `first_frame_path`/`last_frame_path`; Ref2VA uses `reference_paths`. These two cannot be used together. Continuation uses `continue_from` and requires the same size, and cannot be combined with first/last images or with a joined length. Lip sync uses `forced_audio_path` and `forced_audio_offset`. For reference assets and RefMod `member`/`strength`, verify the registration information and existence.
- For custom clips, open a named project, put the first clip's assets and audio in the top-level request fields, and the second and later clips in each element of `clips`. `count` is 1. Send a cut clip after its existing first image is determined. `text_encoder` is `standard` (§5.2).

### 7.4 Per-model constraints

- Before generation, re-fetch the model in use and registered LoRA, and confirm they match the conditions the user confirmed.
- Normal H3 takes 2–40 steps. HyperFlow takes 4, 6, or 8 and its own constraints. pi-H3 takes 2 or 4 according to the adapter and explicitly specifies `quality` and `reuse` 1. Treat recommended steps and names from `/api/loras` as reference only; do not decide pi-H3 from the name alone. If ambiguous, have the user check the app's settings.
- The range the API accepts and the settings that run safely on that Mac are different. Do not decide that generation is possible merely because values are within range.
- `POST /api/generate` replaces the video form with the request, and omitted fields take default values. Do not rely on the current on-screen values; write all conditions to be used.
- Even with `400` or `409`, the form is not necessarily unchanged (§2.4). Do not start generation; show the reason and re-fetch the app's current state.
- **Text encoder** (2026-11-30): make the LLM that writes text and the generation `text_encoder` separate items. `qwen3vl-4b` and `qwen3vl-4b-4layer` read the same 4B, but the conditioning for H3 differs. Even if `takes_images` is true, it cannot be used for all features. For lightweight ones, validate task constraints first (§2.7). Do not judge that the 32B exists from `standard`'s `ready` alone. Confirm with model details, the user's choice, and real hardware, and state unknown things as unknown. P-H3-Image uses `standard`.
- **How to write dialogue**: keep the original dialogue, the reading (pronunciation annotation), and the text to send separately. If the target is 9B-based, evaluate the option of annotating only the dialogue (§9.5). For Qwen3-VL-based models (32B, 4B, 2B), start with the characters as-is and confirm with actual audio. Do not change on-screen text such as signs and subtitles. Do not force H3's custom tags in as Qwen chat tokens. When changing the target encoder, confirm the text to send and adopt it again.

### 7.5 Execution state and result matching

```text
planned -> approved -> submitting -> accepted -> running -> completed
                            |            |           |
                            v            v           v
                   acceptanceUnknown   failed    cancelled
```

- Just before sending, confirm the destination project path, the model in use, and the state, write the approved request to the local ledger, and then send.
- Before sending, fetch the project's output list; when done, match by difference and metadata (the same method as Phase 0's `generate.py`). If the project changes midway, stop and check.
- `202` means accepted. If it is unknown because the connection dropped, timed out, or the app quit, set `acceptanceUnknown` and do not resend automatically.
- `409` is returned for congestion and also when pi-H3 settings do not match. Separate by reason and do not retry every `409`.
- Do not decide completion merely from `is_generating` becoming false. Check for errors, outputs, project, and conditions. If there are two or more differences or they do not match, have a human choose.
- Map results to files in the project before sending the next request.
- Since there is no job ID, if another client or the app's screen intervenes, there is no guarantee of strictly binding results. The first version confirms under the assumptions of a dedicated named project, one-at-a-time execution, and not operating the app during generation. Unattended long queues wait until job management is added to the app (§10).
- The cancel button can be pressed only when it can be confirmed that the process is the one the helper requested.

## 8. Screens

| Screen | Main features |
|---|---|
| Prompt editing | Image/video, original, level, locked constraints, reference assets, comparison of candidates and adopted version, Chinese summary |
| Clip assembly | Story, settings, clip list and order, length/connection/audio/assets, unresolved conditions |
| Pre-generation confirmation | Destination project, model in use, `text_encoder` used for generation, LoRA, settings, actual prompt of each clip, warnings, JSON to send |
| Execution and results | State, progress, result files, reconnection, adopt/hold/regenerate, comparison |
| Settings | Separate selection of the LLM that writes text and the encoder used for generation, shared model verification state, LLM connection, templates, connection with H3MacPi, model locations, language, local inference management |

Separate the names of operations.

- **Create enhancement candidates**: only create candidates with the LLM. Do not start generation.
- **Adopt and copy**: finalize the prompt used for generation and put it on the clipboard.
- **Export JSON**: export the production plan, the validated API request, and the storyboard file, distinguished from each other.
- **Generate with H3MacPi**: call the API after confirmation.
- **Reflect in H3MacPi**: after a reflection API that does not involve generation (§10's `draft`) exists. Until then, substitute by exporting the storyboard file.

Even during enhancement or on communication failure, keep the original text and the adopted version. Re-enhancing does not overwrite the adopted version; it creates a new version. The screen language and the prompt language can be selected separately (Chinese and English).

## 9. LLM and memory

### 9.1 Endpoints

| Method | Positioning |
|---|---|
| Existing OpenAI-compatible LLM server | MVP and evaluation. Can use an existing MLX or vLLM environment. If on another machine, it does not compete with H3 for GPU memory |
| Claude API | Writer for development and evaluation (used in Phase 0). Since it is an external service requiring a key, use it only after showing the destination and obtaining the user's consent (§9.4) |
| In-house implementation (same code as the app's engine) | **The local LLM of the distributed version.** Shares the weights placed by the app's lightweight encoder and runs without an external runtime. From 2026-11-30, **Qwen3-VL-4B is the first evaluation candidate, 2B the lightest candidate, and Qwen3.5-9B (including the MLX 4-bit format) the high-quality candidate**, and 4B/2B generation is built first (§9.6). 9B is written by referring to the Qwen3.5 implementation in `mlx-swift-lm` (user instruction of 2026-11-26, §9.5). Make it a worker that runs only when needed |
| llama.cpp / GGUF worker | **Not adopted** (user instruction of 2026-11-26). In the 2026-11-25 version it was a candidate for the distribution worker |
| Embedding MLX-based local inference | **Not adopted** (same as above). Use the implementation as reference |
| Official MiniMax-H3-Image-PE | Candidate baseline for image PE quality. Do not make it mandatory until format, conversion, license, and memory are confirmed |

- Do not bundle or keep resident the dedicated 27B PE from the start. Try local candidates in the order 4B → 2B → 9B (they may be swapped based on quality differences and measurements), and use the official 27B PE and Claude etc. as comparison baselines. The division "2B for simple enhancement, 4B for detail and composition, 9B for intricate stories" is a hypothesis and will be chosen by evaluation (§12.4). Size, quantization, context length, and image-reading capability will be decided by comparison results.
- External LLMs and transformers are used for evaluation and optional endpoints. Do not add llama.cpp, MLX runtimes, or Ollama to the distributed version.
- `LLMProvider` abstracts text and image input, structured output support, available models, cancellation, and release.
- Do not automatically send originals or reference images to external clouds. Do not use Ollama (instruction of 2026-11-21).

### 9.2 Policy on a 24 GB Mac

- Structure the helper so that its UI and the local LLM can be separate processes. The worker starts when needed and can finish after creating enhancement candidates in a batch.

  ```text
  Edit plan -> start worker -> enhance/compose -> save
            -> confirm worker exit -> generate with H3MacPi -> save results
  ```

- Ending the worker tends to return memory, but it does not solve caches left in the app, other apps, or OS memory pressure. When using an external LLM on the same Mac and the model's unload cannot be controlled, have the user stop it. The safe configuration during development is an LLM on another machine.
- The app engine's serial queue (`H3Engine.workQueue`) does not protect another process. `GET /api/status` also does not show the GPU state of all windows, so seeing it idle does not provide exclusion. If the product version performs inference on the same Mac's GPU, add a reservation/release mechanism that all of the app's GPU work follows (§10). Decide the handling of generation during reservation, model conversion, upscaling, RefMod creation, and recovery on crash or timeout.
- **Local enhancement only when H3 is not generating.** Until exclusion across all windows is implemented and measurements pass, do not make simultaneous operation a product feature. Even if the app is idle, that is not a guarantee that the LLM can start first. The first standalone measurements are done with the app quit, and when combining with H3, confirm the worker has exited before generating.
- **KV cache** (BF16, 1 item, K and V, 8 KV heads, head width 128): 4B is 36 layers × 2 × 8 × 128 × 2 bytes = 144 KiB per token, 2B is 28 layers = 112 KiB. At 4,096 tokens, 0.5625 GiB and 0.4375 GiB respectively; at 8,192 tokens, double. Excludes weights, vision tower, intermediate values, logits, Metal work areas, and OS. **Use 4,096 tokens (input + output + images) as the tentative limit**, fit templates within it, and correct by measurement. Do not allocate the model's official long limit as-is.
- Keeping weights loaded uses 8.88 GB for 4B BF16 and 4.26 GB for 2B (4B BF16 is larger than 9B 4-bit at 5.95 GB). On an M5 with 24 GB it cannot be loaded at the same time as the H3 DiT (about 18 GiB in int8, §2.4), so the order follows the flow above.
- What to measure: `phys_footprint` of both processes, Metal allocations, memory pressure, swap changes, model load time, inference time, residual after completion, H3 generation peak, and total time. The pass condition is that representative consecutive tests on 24 GB have no failures or forced terminations and swap does not increase severely. Numeric criteria will be decided after baseline measurements.

### 9.3 Handling of the plan to run 32B inside the engine (2026-11-21)

- **Put it on hold.** The first version does not change the app's engine, so this plan is not in H0–H5.
- The supporting facts (§2.5) are kept. H3's text encoder has all layers in the official model environment, so a 32B with no download is attractive. On the other hand, the engine would need a KV cache, kernels that compute while quantized, a sampler, and loading of all layers, and whether it can be resident in 24 GB has not been measured.
- When choosing the local worker in H6, compare it again as one candidate (if the worker reads H3's weights, sharing weight files and GPU reservation with the app are needed).
- 2026-11-26: The same goal (local enhancement that does not add extra downloads) can also be achieved with the plan to use the same Qwen3.5-9B as the app's lightweight encoder (§9.5). §9.5 also adds generation mechanisms to the engine code (state cache, quantized computation with weights loaded, sampler, loading of all layers). The kinds of additions are the same as this plan; the differences are that the target is the smaller 9B and that it shares components with the encoder implementation. In H6, proceed with §9.5 first. The plan to run 32B through all layers can be compared again after those components exist.
- 2026-11-30: In-house generation starts with 4B/2B (§9.6). The plan to run 32B through all layers is not prioritized. The H3-specific GGUF is truncated to 50 layers and cannot be used as-is for text generation (§2.5).

### 9.4 Key handling

- In the product, keys for external services that require them are placed in the keychain, and the destination is shown on screen and consent obtained before use.
- **Claude API key for testing**: placed in the development machine's keychain item "H3MacPi Claude API test" (account `claude-api-test`), and scripts and tests read it from there. Do not write it in the repository, configuration files, logs, generation records, evaluation records, or commit messages. Since this folder is synced to Google Drive, do not put it in files added to `.gitignore` either. This clone's `pre-commit` hook blocks commits containing keys starting with `sk-ant-`.

### 9.5 Using the same Qwen3.5-9B as the app's lightweight encoder (2026-11-26)

The app side now has a plan to replace H3's text/image encoder (Qwen3-VL-32B) with a small Qwen3.5-9B (`plans/QWEN35_ENCODER_PLAN.md`. A method of adding the H3 projection and LoRA to the 9B). Without modification, that 9B is an ordinary LLM and can also read images. **The helper uses the same weight files for text generation.**

- **Roles**: For video generation, pass only the first 20 layers of the 9B and the vision tower once, with the H3 LoRA and projection. For text generation, use all 32 layers and the output layer of the same file, without LoRA. Share both the weight files and the layer computation code.
- **The runtime is in-house.** Do not embed llama.cpp or MLX (user instruction of 2026-11-26). Referring to the Qwen3.5 implementation in `mlx-swift-lm` (MIT), add the components needed for text generation to the app engine code (C and Metal) (same plan §5.4: remaining layers and output layer, per-token stepping state, computation with weights loaded, sampler, chat template, handling of thinking, image input). For the helper, the form of starting a worker built from that code only when needed fits §9.2 (there are also an embedded form and a form that asks the app's API. Decided in H6).
- **The weight format is undecided.** MLX-format weight files may be used (user's answer of 2026-11-27. What is not used is the MLX runtime). Since there is no longer a need to match an external runtime, decide among formats the engine can read (GGUF, MLX quantization, int8) based on the Q0 measurements in the app's plan and ease of computation during generation (same plan §2.4). 4-bit would be around 6 GB.
- **What the app must uphold** (same plan §5.2): do not truncate the 9B, do not merge LoRA into it, place the H3 projection and LoRA in a separate folder, place a manifest with source, revision, and SHA-256, and return the location and manifest via the API.
- **What the helper must uphold**: only read the weight folder, never write it. Use the manifest to confirm it is the model it expects. Do not read the H3 LoRA (that LoRA is for imitating 32B features, and v2 changes almost all of the first 20 layers and the vision tower. Do not let it write text while attached).
- **Positioning**: On 2026-11-26 it was the first candidate for the distributed local LLM in H6. **From 2026-11-30 it is the high-quality candidate**, and the first evaluation candidate is Qwen3-VL-4B (§9.6). Because 9B has Gated DeltaNet state, the per-token generation of 4B/2B cannot be used as-is, and it becomes a separate implementation unit. Since 9B can read images, the same model can be used for enhancement after viewing reference images and for H7's "reading the final frame".
- **Assumptions and unconfirmed items**:
  - The app plan's Q0 (confirmation of video quality under conditions created with 9B) passes. If it does not pass, the app will not install the 9B, the "same download" advantage disappears, and 9B returns to being one candidate for a light LLM. (2026-11-30: v0.13.0 introduced 9B and 4B/2B lightweight encoders. §2.7)
  - Whether 9B can write Context-IR stably (§13). The Phase 0 writer was Claude API. Have the bare 9B write the same 20 cases and run format validation.
  - In-house generation speed and memory (not measured. The initial line is one enhancement within 1 minute). For structured output, first "write, validate, and if it fails, rewrite". Constraining word choice by grammar only after it is found necessary.
  - Until in-house generation is possible, 9B's capability can be checked by having the same weights write in the reference environment (transformers).
- **When writing for generation that uses 9B as the encoder, avoid ambiguous characters in Chinese dialogue** (2026-11-27. Found in the app plan's Q0. Same plan §4.4 and Appendix A.4). The 9B encoder misreads uncommon characters in dialogue (`<d>[Chinese]`…`</d>`) ("小心烫，别碰锅" was spoken as "小心汤，别碰锅". Rewriting it as "小心烫手，别碰锅" speaks correctly. 32B is correct with the characters as-is). When the target encoder is 9B, the helper rewrites only the dialogue into an unambiguous form. Descriptions outside dialogue are not changed. The target encoder type is obtained from the app's API.
  - Memory: sharing files does not share memory. While the worker has the 9B loaded, it is expected to use 6–7 GB in 4-bit or about 10 GB in int8 (not measured), and on a 24 GB Mac it cannot be loaded at the same time as generation. The ordering policy remains §9.2.

### 9.6 Writing text with the app's lightweight encoder Qwen3-VL-4B/2B (2026-11-30)

The v0.13.1 app places Qwen3-VL-4B/2B **as distributed** for the lightweight encoder and puts the mapping keys in a separate folder (§2.7). Without modification, these 4B/2B are ordinary Qwen3-VL-Instruct and can be used as-is for text generation. **Make 4B the first evaluation candidate, 2B the lightest candidate, and keep 9B (§9.5) as the high-quality candidate.** The standard LLM is not yet decided and will be chosen by evaluation (§12.4). **2026-12-03 (H6): the first version's standard was decided as 4B** (Appendix A.18. Based on R1 text validation, speed, and memory. Video-based comparisons R2–R6 are still pending, and 9B's in-house implementation is not yet done).

| Candidate | App ID | Weights (GB) | Position in text generation |
|---|---|---:|---|
| Qwen3-VL-4B-Instruct BF16 | `qwen3vl-4b`, `qwen3vl-4b-4layer` | 8.88 | First evaluation candidate. 36 layers, ordinary GQA, shared input/output embeddings |
| Qwen3-VL-2B-Instruct BF16 | `qwen3vl-2b` | 4.26 | Lightest candidate. 28 layers, ordinary GQA, shared embeddings |
| Qwen3.5-9B BF16 | `qwen3.5-9b` | 19.31 | High-quality candidate. Mixture of Gated DeltaNet and full attention. BF16 requires care on 24 GB |
| Qwen3.5-9B MLX format 4-bit | `qwen3.5-9b-mlx4` | 5.95 | High-quality, small candidate. In-house implementation, not the MLX runtime |
| Qwen3-VL-32B | `standard` | Depends on configuration | Requires all layers and the output layer; the H3-specific truncated GGUF cannot be used. Not prioritized (§9.3) |

**Why 4B/2B first**: More than being small, the engine can already use Qwen3-VL layer computations (§2.7), and because attention is ordinary, per-token generation (KV cache) can be written straightforwardly. Handling Qwen3.5's Gated DeltaNet state is not needed for the first 4B/2B implementation.

**Weight sharing procedure**:

1. From `GET /api/text-encoders`, get the target model's `repo`, `revision`, `directory`, `present`, `verified`. Compare with the fixed catalog and do not mistake the mapping keys, projection, or LoRA for the original model.
2. Verify the manifest (`H3_TEXT_ENCODER_PROVENANCE.json`), file list, sizes, expected revision, and hashes. The API's `verified` is a check of manifest and sizes (§2.7), so recompute SHA-256 of needed files on first use, when a change is detected, and when the user requests it.
3. Prefer the location returned by the API. When the app is not running, re-verify and use a previously confirmed location. Do not guess a location and read a different model.
4. **Shared files are read-only.** Do not modify, delete, or overwrite the original weights. Do not add files or conversion caches to the app's model folder. The chat template is in `tokenizer_config.json`, but if `generation_config.json` or image preprocessing settings are needed, fetch them into the helper's area as small files of the same revision (separate from re-fetching weights).
5. If not prepared, guide the user to the app's setup feature (`text_encoder_setup` of `POST /api/window/show`). **Do not download automatically. Do not agree to the license on the user's behalf.** Stop safely during setup, on verification mismatch, on move, deletion, or conflict during use. Even if the app is not running, offline enhancement is possible if setup is complete and the location has been confirmed.
6. When a custom quantization is needed, place it in a helper-specific cache and record the source revision and hash, conversion method, and size. **First evaluate with BF16 with no additional weights, and do not require a quantized copy.**

**What in-house generation adds** (the engine's `h3_text_encoder.c` returns intermediate features and is not a generation API):

| Component | Reuse of existing code and additions |
|---|---|
| Loading | Reuse safetensors and GPU loading. Distinguish 2B and 4B by config and tensor shapes. Do not carry H3's fixed width, 50 layers, or mapping-key assumptions into LLM behavior |
| prefill | Extract and share Qwen3-VL's RMSNorm, Q/K norm, GQA, mRoPE, SwiGLU, vision tower, and deepstack. Run through the final layer |
| decode | Add K/V one token at a time, advance position, and compute causal attention, residual, and MLP. Do not recompute the entire prompt every token |
| Weight residency | Do not repeat the current encoder's "read one layer and discard" for every token. Keep language weights loaded, and if needed speed up matrix-vector products. Decide by measurement |
| Vocabulary projection | After the final RMSNorm, produce logits with the input embeddings (shared). Decide vocabulary, special tokens, and end token from the original model's settings |
| Tokenizer | The original model's chat template, BPE encoding and decoding, streaming UTF-8 by chunks, stop tokens, output limit. Do not insert H3's special IDs. Confirm the current tokenizer's decoding support and add what is missing |
| Sampling | First verify agreement with the reference implementation using greedy. Then add temperature, top-p, etc., and record the seed and stop conditions |
| Structured output | Assemble fixed fields on the app side, have the model write in short divided instructions, validate, and correct at most once. Do not assume a small model writes long JSON in one pass |
| Image input | Finish text generation first. Then compare Qwen's official chat-format images, mRoPE, vision tower and deepstack, and resolution limits with the reference implementation. Separate from H3's image labels and projection |
| 9B | Create Gated DeltaNet recurrent state and convolution state, full-attention KV cache, and quantized state separately. The 4B GQA decode cannot be used as-is |

- The worker is a separate process: `load → prefill → decode → finish / cancel → unload → exit`. Connect to the UI through explicit exchanges such as standard input/output (do not keep a custom HTTP server resident). A proposal of returning token, progress, result, and error as typed messages such as JSON Lines. Write logs to standard error, and do not carelessly write secrets or assets.
- To avoid regressions in the app's H3 generation, first create an LLM-specific entry point and extract shared components in small pieces. Do not change the current encoder path (which returns intermediate features).
- **Templates for 4B/2B**: Do not default to inserting the full official guide every time. Based on Phase 0's full and short versions, shorten instructions, divide by task, and fix original-determined fields on the app side. For images, composition, lighting, and conditions to preserve; for video, scene, motion, camera, audio; for clips, the order settings → scene division → brief detail for each scene → validation. Rather than having the LLM write a long text at once, have it write required fields and assemble them into a fixed shape. Preserve the original text of sign text, dialogue, and counts, and treat changes as errors. Do not rewrite adopted versions with an LLM before generation.
- **L0 results** (2026-12-01, Appendix A.8): 4B/2B match the app's catalog and can write text without additional weights. In the reference environment, **4B with short instructions passed all Phase 0 checks in 55 of 60 cases** (JSON was correct on the first try in all 60). The full official guide does not suit 4B/2B (the input alone is about 4,360 tokens, exceeding the 4,096 context, and 4B writes the alignment line itself in image modes). 2B passed 49 with short instructions, added unrequested dialogue in 17 cases, and sometimes fails to stop repeating the same sentence. Making 4B the first evaluation candidate was supported at this stage.
- **L1 results** (2026-12-01, Appendix A.9): In-house C/Metal generation (`src/llm/`, command `h3_llm`) works with 4B/2B. It is as close to F32 values as transformers BF16, and chat-format tokens also match. However, it is slow (4B decode is 4.6 tokens/sec, prefill of 4,377 tokens takes 39 seconds). Speed is addressed in L2.
- **L2 results** (2026-12-01, Appendix A.10): A separate-process worker (`h3_llm_worker`) was created. 4B decodes at 12–15 tokens/sec, prefills 1,330 tokens in 0.95 seconds, and writes one Phase 0 case in 16.9 seconds on average and 29.3 seconds maximum (all 60 within 60 seconds). Peak memory of the worker with weights loaded is 9.4 GB. Speed and accuracy are comparable to transformers.
- **H1 results** (2026-12-01, Appendix A.11): The skeleton of the standalone app (`native/PromptStudio`) can, without launching the app, have the L2 worker write with the shared 4B, validate, adopt, manually edit, save, and copy.
- **H2 results** (2026-12-01, Appendix A.13): The helper can generate images and videos one at a time through the H3MacPi v0.13.1 API and bind results to project files. It worked on real hardware up to generation written by 4B with the standard and 4B text encoders.
- **H3 results** (2026-12-01, Appendix A.14): 4B writes a clip production plan from a story, the helper edits and saves it, and generation with the standard encoder joins continuations and cuts; with the 4B encoder it can generate each as a separate video. The length of the joined video matched the helper's calculation to the frame.
- **H4 results** (2026-12-03, Appendix A.16): Added `GET /api/capabilities`, `POST /api/validate`, and `POST /api/draft` to H3MacPi, so the helper can validate before sending and put requests into the form without generating. It was confirmed on real hardware that `validate` changes nothing, and that `draft` changes nothing when rejected or when the form version differs.
- **H5 results** (2026-12-03, Appendix A.17): H3MacPi's `POST /api/generate` returns a job ID, and resending the same requester ID (`client_request_id`) returns the same job. It can be followed with `GET /api/jobs/{id}`, a job-specific cancel stops only that job, and records remain after restart (running ones become `interrupted`). The helper attaches an ID, searches by ID if the reply is lost, follows the job, cancels by job, and can "reconnect" to a saved job. Confirmed on real hardware.
- **H6 results** (2026-12-03, Appendix A.18): The helper became `H3 Prompt Studio.app` (4.0 MB, linked only to system libraries, no Python or external runtime), signed and notarized with the worker inside. The worker and H3MacPi contend for `gpu.lock` with `flock` and do not start while the other is using the GPU (the kernel releases it on crash). The worker exits 5 minutes after last use. On a 24 GB M5, "4B writes → stop → 5-second video with the standard encoder" ran 3 times without failure, and swap went from 0.92 to 1.27 GiB and did not keep growing. The first version's standard LLM was decided as 4B.
- **Not yet confirmed**: enhancement quality of 4B/2B (comparison on generated videos), whether to quantize, distribution license. Making 4B the first candidate, moving L0–L2 earlier, 4,096 context, 60 seconds per case, and 90% format pass rate are proposals, not decided specifications.

## 10. APIs to add to the app (future proposal)

Not in v0.13.1 either. Add them incrementally in separate PRs and releases so as not to block the first version. Weight locations and manifests are now available from v0.13.1's `GET /api/text-encoders` (§2.7), so an API for that is not needed.

| Proposed API | Responsibility and design conditions |
|---|---|
| `GET /api/capabilities` | Return the API version, app version, available endpoints, per-model constraints, and available features in a machine-decidable form. **Also return per-encoder task constraints (§2.7) and whether the video model actually has the standard encoder (32B)** (the 2026-11-26 version also included weight locations and manifests, but v0.13.1's `GET /api/text-encoders` returns them) |
| `POST /api/validate` | Validate a generation request without side effects and return normalized settings, warnings, and a memory estimate. Do not generate, select models, or change LoRA |
| `POST /api/draft` | Reflect the validated request in the form. Do not start generation. Detect conflicts by version, and change nothing on failure |
| Extension of `POST /api/generate` and `GET /api/jobs/{id}` | Record the requester ID, job ID, state, destination, and results. Maintain compatibility with current clients |
| Job-specific cancel | Stop only that job, not others |
| GPU reservation and release | Cross-process exclusion followed by all windows and GPU work. Decide owner, expiry, invalidation, and recovery on crash |

- First `capabilities`, `validate`, `draft`. The current implementation mixes reads, form changes, and generation starts (§2.4), so separate them in the order of typed reads, side-effect-free validation, atomic reflection, and generation start. Protect the current `/api/generate` default values, errors, and generation behavior with regression tests.
- For job management, bind the requester ID to the project and request hash, and return the same job for a resend of the same ID and same request. Reject a different request with the same ID. Decide state after restart, retention period, and atomicity of acceptance and recording. Do not assume that adding an ID alone prevents duplicate generation.
- 2026-12-03: `capabilities`, `validate`, and `draft` were added in H4, and jobs (extension of `POST /api/generate`, `GET /api/jobs`, job-specific cancel) in H5 (Appendices A.16 and A.17). GPU reservation and release were added in H6 not as an API but as a file lock (`flock`) (Appendix A.18). The owner is known from the worker's write, no expiry is set, and the kernel releases it on crash.

## 11. Stages and completion criteria (branches are prompt-hN)

No dates or release numbers are decided. Proceed by completion criteria. Keep the numbering H0–H7, and on 2026-11-30 added local LLM validation L0–L2 immediately after H0 (branches are prompt-lN). L0–L2 can proceed in parallel with H1 and H2, but do not postpone whether in-house inference is possible until H6. Do not decide the distributed version's standard model until it passes quality and memory gates.

| Stage | Content | Completion criteria |
|---|---|---|
| H0 | **Preserve existing results.** Keep the Phase 0 tools, records, and templates, and make this plan the current policy. 2026-11-30: change the baseline to v0.13.1 and confirm the relationship among prompt-p0 (including `f0b707d`), main, and v0.13.1 | The evaluated conditions can be reproduced (recreating the 40 videos is not required). This plan shows the current policy. Unrelated differences are not changed |
| L0 | **Confirm sharing and capability.** Check the 4B/2B tensor list, config, chat template, and manifest. In the reference environment (transformers), have 4B/2B/9B write ordinary text and compare enhancement quality | Confirm usable weights without fetching additional models, and identify missing small files. Record format pass rate and faithfulness for 2B/4B/9B |
| L1 | **In-house 4B/2B generation.** All layers in C/Metal, final norm, projection with shared embeddings, prefill/decode, KV cache, greedy | Pass comparison of logits and greedy output with the reference implementation. Prefill and per-token decode agree for different input lengths. The app's H3 regression tests pass |
| L2 | **Worker and measurements.** Loading, cancellation, exit, weight residency, short structured output, standalone measurement on 24 GB, tokens/sec | Representative text enhancements succeed, and memory release and time are recorded. Use 60 seconds per case as a tentative goal; if not reached, consider optimization, 2B, or comparison with external endpoints |
| H1 | **Skeleton of the standalone app.** Separate Swift package, StudioCore, PlanStore, templates, shared model discovery, mock LLM, external LLM connection, original/adopted/send versions. Connect the in-house endpoint after L2 | Without launching the app, image/video enhancement, editing, saving, restoration, and copying are possible. Broken JSON does not lose the original. Local enhancement with a prepared model is added to acceptance after L2 |
| H2 | **One-at-a-time generation.** H3 API client, authentication, separate selection of the generation `text_encoder`, model and encoder constraints, pre-generation confirmation, result matching, error handling | With v0.13.1, execute T2I and T2V at least once each with standard and lightweight encoders, and match adopted version, sent content, and results. Can pass 4B/2B LLM enhancements. Respect constraints such as P-H3-Image. Do not change the app |
| H3 | **Clip production plan.** Settings, scenes, clip editing, duration calculation, asset resolution, conversion to custom clips, storyboard file export, per-encoder constraints | Create and edit a plan of about 3 clips mixing continuations and cuts, and if assets are available, generate through the API with the standard encoder. With a lightweight encoder, do not send the same request; show independent shots or save. Can save and resume |
| H4 | **Improve app integration.** Add `capabilities`, `validate`, and `draft` to the app, and have the helper use them | Validation has no side effects. Reflection does not start generation, and on failure the form does not change. Can tell whether the standard encoder exists and per-task constraints |
| H5 | **Long executions and history.** Job IDs, requester IDs, reconnection, job-specific cancel, dependencies, comparison queue | Even if the connection drops or the app restarts, preserve the mapping to jobs and prevent duplicate generation and incorrect cancellation |
| H6 | **Distributed version that runs locally.** LLM worker that runs only when needed (run the Qwen shared with the app on the same in-house implementation as the app engine. Do not use llama.cpp or MLX. 4B/2B are possible with L1/L2. Add 9B and image input if needed. §9.5, §9.6), cross-process exclusion, end-to-end measurement on 24 GB, signing and notarization, model management | Launch without Python or an external inference runtime, and run without network after models are prepared. Confirm model sharing, sequential generation, and recovery. Decide the first version's standard model by quality and performance |
| H7 | **Advancement.** Reading the final frame with an image-capable LLM, character asset consistency, editing independent shots, arbitrary reconnection, strengthening 9B | Evaluate one at a time with actual generation results, and do not confuse with existing chained generation. Video merging and lightweight encoder support for continuations are separate issues |

- **The first unit is H0+L0, then L1 (in-house 4B/2B) and the H1 skeleton in parallel.** (The 2026-11-25 version was H0–H2.) Keep the state where Phase 0 can be reproduced with an external LLM. Prepare data types needed from H3 onward (clips, assets, shared settings, versions) from H1, but do not build screens or complex execution features first. Make H2 the MVP that does not change the app, and H3 the next milestone for clip assembly. Until H6, which introduces GPU coordination, do not claim that simultaneous operation is safe.
- Evaluation (§12.2, §12.4) proceeds in parallel with the stages.

**Order of work** (rewritten 2026-11-30. Added L0–L2 and changed the baseline to v0.13.1):

1. Confirm the relationship among prompt-p0's `f0b707d`, v0.13.1, and main in Git, and preserve Phase 0 and the appendices. Do not touch unrelated `promo/` etc. Do not mix in keys (H0).
2. Make this plan the current policy. Do not delete Phase 0 records (H0).
3. Based on v0.13.1's `TextEncoderCatalog.swift`, `TextEncoderSetup.swift`, `GenerationViewModel+API.swift`, and `GenerationViewModel+Images.swift`, create tests for shared weight discovery and encoder constraints. Build first-version generation integration with the existing API.
4. L0: Compare safetensors headers and configs without changing the local 4B/2B files at all. List what is missing in chat templates and preprocessing settings. In the reference environment, have 4B/2B/9B write the same evaluation cases and evaluate the standard candidate (R1 in §12.4).
5. L1: Add a dedicated C/Metal LLM command (provisional `h3_llm_worker`). Start with text-only Qwen3-VL 4B/2B: all layers, final norm, projection with shared embeddings, greedy, KV cache. Compare reference logits and tokens, and do not change the current encoder path that returns intermediate features. Run regression tests after extracting code. 9B decode and image input are separate units.
6. L2: Measure long prefill, decode tokens/sec, memory, cancellation, process exit, and first/subsequent loads on a 24 GB Mac. Shorten and divide LLM templates. Do not mix "performance when using the encoder model as a reader" with "performance of per-token LLM generation".
7. H1: Build the standalone SwiftUI app, data types, plan saving, mock/external endpoints, and shared model discovery, and connect the L2 worker. Separate original, adopted, and send versions.
8. H2: Build the typed API client for v0.13.1, generation `text_encoder`, image and video constraints, pre-send confirmation, and result matching. In a dedicated named test project, confirm T2I and T2V with standard and lightweight encoders respectively. Do not touch the project used every day.
9. H3: Build clip planning, shared and clip text, duration, assets, and custom clips with the standard encoder. With lightweight-only models, do not switch automatically; show independent shot creation or saving. Thereafter follow the stage table.
10. At each stage, record changed files, commits and branches, tests performed, unconfirmed items, measurement values, and regressions. Do not start generation tests on the user's Mac without permission, and confirm that they do not compete with other generation or measurements. Do not mark unexecuted tests as successful.

**L0–L2 acceptance criteria** (2026-11-30):

- Can confirm the correct weight location, revision, and required files of the local 4B/2B. Do not read or modify the H3 mapping keys or LoRA.
- Can generate ordinary chat output of 4B/2B with all layers. Compare logits and greedy output with the reference implementation using the same tokenizer, chat template, and settings. Allowed error is decided from baseline measurements. Decode works with long contexts and multiple tokens.
- Run regression tests of the app's H3 conditioning paths (mapping keys, standard, 9B). Selecting the 4B 4-layer keys does not increase the LLM model types.
- On 24 GB, confirm standalone measurement with the app stopped, memory release after completion, and abnormal termination. When combining with H3, follow the order and do not claim safety in simultaneous operation at a stage without GPU exclusion.
- Do not require external clouds, and save and reproduce enhancement results. If text quality is insufficient, reselect the model or template.

**H2/H3 acceptance criteria**:

- The standalone app launches and can enhance, save, and copy even when the app is not running.
- Handle correct responses, broken responses, and cancellation of external LLMs, without breaking the adopted version.
- With Chinese input, confirm that sign text, counts, and dialogue remain.
- Connect to H3MacPi v0.13.1 and distinguish API on/off and authentication errors. Explicitly specify `text_encoder` in image and video requests and obtain the setup state of 4B/2B/9B.
- After confirming the destination project and conditions to use, execute T2I and T2V, and bind the used model, project, and results to the correct production plan.
- With lightweight encoders, do not send continuation, chained generation, reference video/audio, audio specification, or P-H3-Image requests. Also test guidance when the standard encoder is absent.
- Create and edit a plan of about 3 clips, and generate connected videos in an environment with the standard encoder. Distinguish from independent shots creatable with lightweight encoders.
- Do not automatically resend unknown generation requests, and do not stop other people's or other windows' work without permission.
- Do not write tokens or cloud API keys in logs, production plans, or synced folders.
- Do not change H3MacPi's generation engine, project format, generation screens, or distribution build. New app APIs are later PRs.

## 12. Tests and evaluation

### 12.1 Software tests

| Type | Must include |
|---|---|
| Data | Codable round trip, `schemaVersion`, unknown versions, save failures, independence of adopted versions and candidates, stable IDs |
| LLM output | Valid JSON, broken JSON, missing fields, type differences, too long, unknown assets, rewriting of fixed text, cancellation |
| Prompt conversion | Original and locked constraints remain, actual concatenation of shared and clip, order of image references |
| API client (mock) | 200, 202, 400, 401, 403, 404, 409, connection refused, timeout, token re-read, broken responses, secrets not in logs |
| Model constraints | Normal H3, HyperFlow 4/6/8, pi-H3 2/4, LoRA compatibility, changing the model in use, whether image editing is possible. All lightweight encoders reject continuation, chained generation, audio specification, and reference video/audio. P-H3-Image is `standard` only |
| Model sharing | The two 4B choices point to the same repository and revision. Do not read mapping keys as an LLM. Manifest mismatch, move, setup in progress. `standard`'s `ready` does not guarantee the presence of 32B. Read-only |
| In-house inference | All layers of 4B/2B and shared projection, chat template, tokenizer round trip, prefill vs decode comparison, greedy agreement, end token, output limit, KV limit, cancellation, exit, no regression in the app's H3 |
| Clips | 3–15 seconds, frame rounding, 22-frame overlap, cuts, unresolved first image, reference and audio conditions, reordering and `stale` |
| Execution safety | Disconnection after `202`, not resending a `POST` whose acceptance is unknown, project switching, concurrent operations, multiple result candidates, prevention of incorrect cancellation |
| Real hardware | Image generation, video generation, I2V, image editing and Ref2VA (if the model exists), continuation, custom clips and result matching |
| Memory | Resources after ending the worker, competition among multiple windows, release after cancellation/crash, consecutive generation |
| Distribution | Launch of the signed app, initial permissions, offline after models are prepared, display of model and template licenses |

- Separate unit tests that do not run the app from integration tests on real hardware. Do not pass features not supported in the MVP. At stages that change the app, run the current Swift tests, engine regression tests, and localization checks by the usual procedure.
- **Real-hardware tests and generation evaluations are performed when they do not compete with other measurements for the GPU.** Before starting, broadly check running processes (`generate.py`, `caffeinate`, `app_status.sh`, H3MacPi).

### 12.2 Additional Phase 0 evaluation

Order the factors so that the effective ones can be separated while limiting additional generation.

| Number | Content | Rough volume |
|---|---|---|
| E1 | Evaluate the existing 40 videos through the whole video with audio. Especially dialogue, motion continuity, ambient sound, and unrequested music in t03, t06, and t10. Human viewing | No generation |
| E2 | Add "translation only" to the same 10 cases. Same 20 steps, size, seed, model. Record if the app version difference matters, and if needed recreate the control with the same version | 10 videos, about 1.5 hours |
| E3 | Compare a version that only conforms to the format without adding information, and a natural-language text with the same content, against Context-IR, separating the effects of English translation, detail, and format as much as possible | Undecided |
| E4 | Compare the full official guide with the short version. Keep template hashes, LLM, quantization, input/output tokens, and enhancement time | 30 videos (Minimal, Standard, Creative) |
| E5 | About 10 cases each for I2V and continuation generation. For clips, separately evaluate the combination of shared and clip text | Undecided (input images required) |
| E6 | Increase seeds and subjects. Do not mix pi-H3 (2/4 steps) or HyperFlow with 20-step H3; evaluate separately per model and adapter | Undecided |
| E7 | For images, use a configuration where the official PE can be used as the baseline candidate, and confirm the difference between a general LLM and templates. Separate editing and T2I | Undecided |

- Compare with the same input and same generation settings, and if possible judge with condition names hidden. Play short videos through, and do not judge motion and audio from frames alone.
- Do not put generated videos in Git. Keep code, templates, cases, conditions, and file mapping tables, and make videos local assets under `~/H3MacPi-models/prompt-p0/` (do not embed paths in code).

### 12.3 Metrics

| Metric | What to look at |
|---|---|
| As instructed | Whether subject, count, color, place, on-screen text, and dialogue remain |
| Image quality | Image quality, composition, breakdown, unrequested invention |
| Video quality | Whether motion finishes, naturalness, temporal consistency, shot transitions, audio and lip sync |
| Project quality | Story plot, consistency of characters/clothing/style, naturalness of joins, total length |
| Usability | Adoption rate of enhancement candidates, amount of manual editing, number of regenerations, operation effort |
| Performance | LLM load/enhance/exit, H3 generation, total time, peak memory, failure rate |

Whether to make Standard the official default is decided by combining as-instructed, not over-inventing, video and audio, and timing. For task types that do not improve, allow selecting original or translation only.

### 12.4 Evaluation separating writer and reader (2026-11-30)

With the lightweight encoder, generation results now change with both the LLM that writes the prompt (writer) and the text encoder that reads the prompt (reader). Compare the two separately. What the attached plan called A–F (renamed R1–R6 to avoid confusion with Appendices A and B).

- Keep the previous 40 videos (10 cases × 4 conditions, original 2/10, Minimal 9/10, Standard 9/10, Creative 10/10, 5-frame judgment, 1 seed, audio unconfirmed). When comparing other conditions in v0.13.1, do not mix app version differences with encoder differences (if needed, recreate the control with the same version).

| Number | Condition | Purpose |
|---|---|---|
| R1 Text only | Reuse Phase 0's 20 cases. Saved Claude results, 4B, 2B, 9B, faithful translation. Also compare full text and short instructions | Cheap without generation; validate format, original, on-screen text, dialogue, counts, over-invention. Do not advance candidates that tend to drop explicitly specified conditions to generation tests |
| R2 Reader effect | With the same adopted prompt, same v0.13.1, DiT, seed, size, and steps, compare `standard`, 4B (1 layer), 4B (4 layers), 2B, and 9B-based | Separate the reader-side effect. Make 9B character and pronunciation-annotated dialogue separate conditions and confirm with actual audio |
| R3 Writer effect | Fix the generation encoder and compare original, translation, saved Claude results, and adopted candidates from 4B/2B/9B | Separate language, writer, and format effects. Record the fixed template and amount of information |
| R4 Combinations | Cross the 2–3 promising conditions from R2/R3 with a small number of cases and multiple seeds | Confirm the hypothesis "using the same LLM as the reader is especially advantageous" (do not assume it is advantageous just because weights are the same) |
| R5 Images and references | T2I, I2V, and image editing, a little at a time per task. Whether faithful to image references, number of people, whether the editing target remains | Mapping keys are mainly matched on text, so measure image-side quality separately |
| R6 Clips | Create 3–5 scene plans with 4B/2B/9B and generate connected videos with the standard encoder | Confirm long-plot consistency of small LLMs, shared and clip text, audio and length, and correspondence with reference assets |

- Center the initial selection on R1 (text). **Tentative pass conditions**: preserving explicitly specified text, numbers, and dialogue, and matching the API schema, are mandatory. Target 90% or more matching the template format on the first try, and accept only those that match after one correction (if not, revert to the original). This number is a new proposal and has not been measured yet.
- Which of 4B/2B/9B to adopt is decided by image quality, faithfulness, video-through evaluation, actual audio, and performance on 24 GB. **Do not decide 4B as the standard first.**
- **R2 results** (2026-12-03, Appendix A.19): Generated the same 10 adopted prompts with 5 readers (52 videos). The visual plot, subject, count, and shot breakdown did not change with the reader in any of the 10 cases, and **the only difference was on-screen characters** (t04's sign "咖啡 月光": only standard could read it, all lightweight ones broke "咖啡", and 9B also broke "月光"). Generation time also did not change with the reader. The user listened to the dialogue (2026-12-04): voice characteristics changed with the reader, and there was no unintelligible dialogue. 9B's misreading was fixed by pronunciation annotation in t03 but not in t06, and 2B had the fewest misreadings in t06. The one that could properly say t10's "Bon appétit!" with a French pronunciation was 4B (4 layers).

## 13. Risks and unconfirmed items

| Risk | Mitigation |
|---|---|
| The LLM changes explicitly specified conditions | Keep locked constraints in a separate item, and validate and check differences |
| Over-expanding short text and breaking motion | Templates matched to length and level, comparison on generation results |
| Targeting the wrong API peer or overwriting | Confirm project path and model, and show before generation. Do not directly edit the app's internal files |
| Duplicate generation, mismatched results | MVP sends one at a time and matches; stop if unknown. Formal automation after job IDs and idempotency |
| Insufficient memory on 24 GB | Serial processing, worker exit, another machine, measurement, GPU work exclusion coordination |
| API changes | Fix tests to v0.13.1, typed client, later `capabilities` |
| Modifying or breaking shared weights | Read-only, verify with manifest, custom cache in a separate location. Do not apply H3 mapping keys, projection, or LoRA to text generation |
| Cannot generate connected videos with lightweight encoders | Separate the writing LLM and the generation encoder. If standard is absent, say so and let the user choose independent shots or saving |
| 2B/4B lack instruction understanding and structured capability | Divide into small tasks, assemble fixed fields in the app, format validation, comparison with 9B and external endpoints |
| In-house decode is slow | Measure KV cache, weight residency, and matrix-vector products. Do not re-read all layers every token |
| Model and template usage terms | Before distribution, confirm licenses, redistribution terms, trademark notices, and regional restrictions. Do not bundle official PE etc. unconditionally |
| File access and secret leakage | Only user-selected assets, path validation, local by default, hide tokens and keys |
| Composition and actual video do not match | Separate plan state from actual generation state and show downstream dependencies. Confirmation with an image-capable LLM is a later stage |

Unconfirmed items:

- **Whether the helper may fetch and store the video guides** (treatment of Documentation under the MiniMax H3 Community License). Read the license text before adding templates in H1.
- **There is no official way to write for continuation clips.** H3MacPi's continuation is latent locking, which differs from Ref2VA's `video continuation` mechanism (E5).
- **The Chinese summary and the English body may disagree.** State on screen that the summary is an aid for confirmation and that generation uses the English body.
- Whether a light LLM (7B–14B class) can write Context-IR stably. Phase 0 used Claude API, so those results do not show the capability of light models. First confirm with the Qwen3.5-9B used in the distributed version (§9.5). Even before in-house generation is possible, the same weights can be checked in the reference environment (transformers). 2026-11-30: the confirmation order is 4B → 2B → 9B (L0, R1 in §12.4). With the even smaller 4B/2B, whether they can follow the format is even less certain.
- An existing OpenAI-compatible LLM environment usable for development (MLX/vLLM, another machine). Confirm with the user which one to use.

## 14. Out of scope (first version)

- A proprietary image/video inference engine, an arbitrary video editing timeline, speech synthesis, automatic distribution across multiple GPUs.
- Direct editing of H3MacPi's internal data (`project.json`, records, latent files).
- Redistribution of official PE models.
- Changes to the app's engine (the plan to run 32B inside the engine is on hold in §9.3). The LLM worker is a separate executable built from source shared with the app, and does not change the app's H3 generation path (§9.6).
- Automatically sending originals or reference images to external clouds. Ollama.
- Content moderation of inputs or enhancement results.

Necessity and feasibility will be evaluated at later stages.

## Appendix A. Progress

Section numbers and line numbers inside appendices refer to the version at the time they were written.

### A.0 2026-11-20 Creation of the plan

Reviewed the original proposal against the official distributions and the current state of H3MacPi. No code was changed.

### A.1 2026-11-21 Policy change and weight confirmation

Following the user's instruction (Appendix C), rewrote the plan to run the LLM inside the engine. Created branch prompt-p0 from main (7addaf8). No code was changed. Confirmed (basis for §2.5):

- Compared SHA-256 of 23 files between MiniMaxAI/MiniMax-H3's `text_encoder/` and Qwen/Qwen3-VL-32B-Instruct in the Hugging Face listing. Only `tokenizer_config.json` differs. `FL2VA/text_encoder/` and `Ref2VA/text_encoder/` are the same.
- `num_hidden_layers` is 64 in both `config.json` files.
- Tensor table of the development machine's `FL2VA/text_encoder/model.gguf` (18,218,065,024 bytes, imported from `qwen3vl_32b_minimax_h3-Q4_K_M.gguf`): language layers 0–49, otherwise only `model.embed_tokens.weight` and the vision tower. No final norm or output layer.
- Metadata of `qwen3vl_32b_minimax_h3_int8_convrot.safetensors`: `{"num_hidden_layers": 50, "output": "unnormalized_hidden_after_layer_50"}`.
- Sizes counted from the tensor table of the 64-layer Q4_K_M (19,762,150,208 bytes): layers 0–49 13.494 GiB, layers 50–63 3.904 GiB, `output.weight` 0.594 GiB (Q6_K), `token_embd.weight` 0.408 GiB. The SHA-256 of this file is `8994ad7a…`, different from Qwen's official `Qwen3VL-32B-Instruct-Q4_K_M.gguf` (19,762,150,432 bytes, `5cf0136e…`).
- P-H3-Image's BF16 text encoder: has 36 layers and `model.language_model.norm.weight`, but no `lm_head`.

### A.2 2026-11-21 Phase 0 (text stage): have Claude API write and validate format

With `tools/prompt_phase0/enhance.py`, had Claude API (`claude-opus-5-5`, effort medium, output 4 items as JSON schema) write 120 cases: 20 cases × 3 levels × 2 instruction types (full: official guide + addendum, short: our short instruction + addendum). Assembly and validation were done by script as in §3.5. Results are in `~/H3MacPi-models/prompt-p0/text/`. **Video generation has not been performed yet.**

| Instruction | Level | Passed all checks | Shots | Music N/A | Average prompt characters | Average time per case |
|---|---|---:|---|---:|---:|---:|
| full | Minimal | 20 / 20 | All 1 | 20 / 20 | 726 | 4.5 sec |
| full | Standard | 20 / 20 | 1 for 19, 2 for 1 | 4 / 20 | 1,336 | 7.1 sec |
| full | Creative | 19 / 20 | 1 for 5, 2 for 12, 3 for 3 | 0 / 20 | 1,574 | 8.7 sec |
| short | Minimal | 20 / 20 | All 1 | 20 / 20 | 601 | 4.1 sec |
| short | Standard | 20 / 20 | All 1 | 20 / 20 | 1,260 | 7.6 sec |
| short | Creative | 20 / 20 | 1 for 9, 2 for 9, 3 for 2 | 0 / 20 | 1,647 | 11.0 sec |

- The one failure (full, t01, Creative) had an empty Chinese summary. The three prompt fields were correct. JSON schema cannot constrain "not empty", so app-side validation is needed.
- The 4 cases with dialogue (5 dialogue lines) and the 1 case with on-screen text included the original verbatim under every condition. Cut times were all monotonically increasing and within the seconds.
- Levels separated as intended. Minimal was one shot with no music; Creative had shot breakdown and music.
- **Instruction differences**: full wrote descriptions of the speaker's voice (`the teenage boy with a soft, slightly hesitant voice (S1)`) and added music even in Standard for 16 cases. short added no music in Standard. There was no difference in format pass rate.
- For I2VA and FL2VA, even without showing images, it wrote only motion, camera, and audio without describing appearance (`the person shown in <Picture 1> remains in the same position and setting`).
- Instruction lengths (Claude tokenizer): full 6,760 tokens, short 2,024 tokens. Lengths with the Qwen tokenizer will be measured separately.
- Cost: instructions were read from cache (full 135,200 tokens × 3 levels). Output totaled about 68,000 tokens. Under 2 dollars overall.
- 5 cases were read and checked (t09, t06, i01, f01, t04). Counts and colors, dialogue, sign text, and composition specifications were preserved. Preservation in all cases is not yet confirmed.
- **What this result shows is that, if the writer is a strong model, the assembly and validation of §3.5 hold**. It does not show that 32B can write the same way (Phase 3).

### A.3 2026-11-21 Rebase onto v0.11.0 and start of Phase 0 (generation stage)

- Rebased branch prompt-p0 onto main (f54a9f8, v0.11.0) (only the plan's 2 commits sit on top). Checked body line numbers against v0.11.0 and fixed 3 that had shifted (`H3Engine.swift:509`, `src/core/h3_plan.h:56`, `src/model/h3_text_encoder.c:20`). The rest stayed on the same lines.
- v0.11.0's text encoder has `TEXT_STOCK_VOCAB = 151669`, and the path through the text projection rejects H3 tag IDs. The same boundary as §3.4's "do not let it produce IDs 151,669 and above".
- For generation, `tools/prompt_phase0/generate.py` asks the running H3MacPi (release 0.11.0 (41), `/Applications/H3MacPi.app`) with `POST /api/generate`. Fixed conditions: model "MiniMax-H3 GGUF", `landscape-medium` (672×384), 20 steps, `speed_mode` is `quality`, no LoRA, seed 20261121. Enhanced prompts are the full ones from A.2 (official guide + addendum).
- Videos are created in the comparison project `~/H3MacPi-models/prompt-p0/project/prompt-p0`, and `<case>_<condition>.mp4`, record JSON, and an `index.html` for side-by-side viewing are placed in `~/H3MacPi-models/prompt-p0/gen/full/`.
- The first video (t01, original, 5 seconds) took 388 seconds. The 40 videos of 10 T2VA cases × 4 conditions (original, Minimal, Standard, Creative) were expected to take 5–6 hours from the sum of durations (longer than the initial estimate of about 3 hours).
- Results are in A.4. The 10 I2VA and FL2VA cases require input images, so they come later.

### A.4 2026-11-22 Phase 0 (generation stage): results of 10 T2VA cases × 4 conditions

Generated 40 videos under the conditions of A.3 (20:31–02:40, total generation time 6.1 hours, no failures). Videos and records are in `~/H3MacPi-models/prompt-p0/gen/full/`, and the side-by-side page is `index.html` in the same place.

**The table below was filled by viewing 5 frames extracted at equal intervals from each video.** Videos were not watched all the way through. **Audio (dialogue, ambient sound, music) has not been checked.** Only one seed.

| Case | Request | Original | Minimal | Standard | Creative |
|---|---|---|---|---|---|
| t01 | A leopard-headed warrior stands up in a forest | × Only a close-up of the face. No forest, anime style | ○ | ○ | ○ (3 shots) |
| t02 | A rainy night intersection, a woman with a red umbrella turns around | △ A girl with a red umbrella. No intersection, anime style | ○ | ○ | ○ (2 shots) |
| t03 | A grandmother serves dumpling soup in a kitchen (dialogue) | × Two young women at a low table in a traditional room | ○ (wrote live-action but the image is anime style) | ○ | ○ |
| t04 | Sign "咖啡 月光", a shopkeeper from the door | × Broken characters on a paper sign. No door or shopkeeper | ○ | ○ | ○ |
| t05 | Follow a Shiba Inu running on a beach from a low position | × A man and a dog indoors | ○ | ○ | ○ |
| t06 | Two high school students talk on a rooftop (dialogue) | × Adults in a place like a meeting room | ○ | ○ | ○ |
| t07 | An astronaut looking down at Earth from a window, slow pull-back | △ Window, Earth, and pull-back are there. No astronaut | ○ | △ The astronaut appears to be outside the window | ○ (a cut to the exterior was added) |
| t08 | Anime style, a girl riding a bicycle along a row of cherry trees | ○ | ○ | ○ | ○ |
| t09 | Three blue balloons and one yellow one into a gray sky | × One blue, one yellow later | × Two blue, one yellow | ○ | ○ |
| t10 | Cooking-show style, a chef tossing fried rice (dialogue) | ○ | ○ | ○ | ○ |
| | As requested (○) | 2 / 10 | 9 / 10 | 9 / 10 | 10 / 10 |

- **With the Chinese original (1–2 sentences) as-is, 6 of 10 cases produced images different from the request.** Places and people swapped (t03, t05, t06), counts did not match (t09), and unrequested anime style appeared (t01, t02, t04). The three enhanced conditions were mostly as requested.
- Sign text (t04): all three enhanced conditions made "月光" readable. "咖啡" was readable in Standard and Creative, and small and uncertain in Minimal (672×384). The original had broken characters like "喝月光".
- Minimal dropped the count specification (t09. The prompt says `Three blue balloons and one yellow balloon`). Standard and Creative matched. With one seed, it cannot be said that Minimal is weak at counts.
- Creative's shot breakdown (2–3 shots) actually switched around the written times.
- **Time**: average per video was 531 seconds for original, 550 for Minimal, 560 for Standard, and 557 for Creative. Prompts grew from 30 characters to about 1,400 characters, making generation 4–5% longer.
- **What this comparison does not separate**: the original was Chinese and the enhancements were English Context-IR. **These 4 conditions cannot tell whether the effect came from English or from the format.** Adding a condition that only translates the original into English would separate them (10 videos, about 1.5 hours).
- **Not yet decided** (Phase 0 completion criteria in §4): adoption and the default level will be decided after the user views videos and audio. Comparison of instruction length (full vs short) in generation, the 10 I2VA/FL2VA cases, and how to write continuation clips are not started.


### A.5 2026-11-25 Rewrite as a standalone app

- Rewrote the body (§1–§14) to match the "H3 Prompt Studio (working title) Implementation Plan" (2026-11-25) provided by the user. Kept progress (Appendix A) and previous policy changes (Appendices B and C) without deleting them. Key changes are in Appendix D.
- Checked what that plan says about the API against the v0.12.2 tag source and `docs/API.md` (§2.4). These matched: step count 2–40, HyperFlow and pi-H3 constraints, `H3_API_PORT`, the existence of `/api/window/show`, `/api/preview`, `/api/models/detail`, `/api/models/select`, the absence of job IDs, custom clips unchanged from v0.11.0, continuation and cut conditions, the meaning of audio `none`, rounding up to `5 + 17k`, `\n\n` in `chainClipPrompt`, and that `/api/generate` may change the form before returning `400`. In addition, confirmed that the app's editing screen can load the storyboard file, and made it a means of handoff without generation (§6).
- No code was changed. Branch prompt-p0 is on top of main (f54a9f8, v0.11.0) and has not been rebased onto v0.12.2. Besides the plan's 2 commits, this branch carries an app fix from other work (75c371d, the preview's "Show in Finder" button).
- Generation evaluation (E2 etc. in §12.2) will be done after another session's measurement (`app_status.sh`, port 8421) finishes.

### A.6 2026-11-26 Plan to use the same Qwen3.5-9B as the app's lightweight encoder

- Following two investigations provided by the user (about a distribution that adds H3 projection and LoRA to Qwen3.5-9B to replace the 32B encoder), created the app-side plan `plans/QWEN35_ENCODER_PLAN.md`. The condition was to make that 9B's weights usable by the helper for text generation.
- User's decision (same day): do not make the shared format the MLX version. Reflect this in this plan too. Proceed to the app plan's Q0.
- Added to this plan: §9.5 (new), the llama.cpp and MLX rows in §9.1, one item in §9.3, the `capabilities` row in §10, the H6 row in §11, and one item in §13. The content and order of H0–H5 are unchanged.
- The 2026-11-20 version was the plan to "bundle llama.cpp's `llama-server` as a child process and default to Qwen3.5-9B" (Appendix C). This plan is close to that, but differs in sharing weights with the app and in the app engine reading the same 9B as an encoder.
- **Same day, user correction.** "Do not make it the MLX version" means "implement independently while referring to the `mlx-swift-lm` implementation", and also not to make the helper use llama.cpp. Accordingly, revised §9.1's table (added the in-house implementation row and made embedding llama.cpp and MLX "not adopted"), §9.3's 2026-11-26 item, §9.5's roles/runtime/format/unconfirmed items, §11's H6, and §13. The 2026-11-25 version's "llama.cpp/MLX as distribution worker candidates" (Appendix D) was withdrawn here. The handling of external endpoints (OpenAI-compatible servers, Claude API) is unchanged.
- No code was changed. The helper has not been implemented.

### A.7 2026-11-30 Revision for v0.13.1 and mapping keys

- Based on the "H3 Prompt Studio (working title) Implementation Plan — PK-compatible revision" (baseline v0.13.1, 2026-11-30) provided by the user. That plan was written after reading this plan's v0.13.1 version (blob `3c8b54c9`) and the `f0b707d` version (blob `d85a3f1f`). Confirmed locally that this plan's current blob is `3c8b54c9`, the same on main, v0.13.1, and prompt-p0.
- **Branch**: prompt-p0 was at `df9e6c2` (the commit recording the lightweight encoder plan), an ancestor of main (`22d7642`), and 77 commits behind main. prompt-p0 had no unique commits (`f0b707d` and `75c371d` are both in main). main is one commit before the v0.13.1 tag (`e5d7f5a`), and the difference is only the version-number commit. Per the user's instruction, fast-forwarded prompt-p0 to the v0.13.1 tag and committed this revision on top (H0 baseline change).
- **Confirmed** (§2.4, §2.7): 73 commits from v0.12.2 to v0.13.1. Lightweight encoder choices and IDs, weight sizes (4B 8.88 GB, 2B 4.26 GB, 9B 19.31 GB, 9B 4-bit 5.95 GB, keys 0.30 GB total, 9B projection and LoRA 0.53 GB), location and manifest, `GET /api/text-encoders` and `POST /api/text-encoders/setup`, omitting `text_encoder` means `standard`, prohibition of continuation/chained generation/custom clips/audio specification with lightweight encoders, P-H3-Image is standard only, and `standard`'s `ready` is always true. The v0.12.2 items in §2.4 are unchanged in v0.13.1, and line numbers were updated to v0.13.1 (`h3_image.c` 363→371, `GenerationViewModel+API.swift` 1349→1402, `H3Engine.swift` 326→341).
- **Confirmed with local files**: configs of 4B (NAS backup) and 2B (`~/H3MacPi-models/release-0.13.1-te/`) (36 layers/2560, 28 layers/2048, 8 KV heads, head width 128), `tie_word_embeddings` true and no `lm_head`, presence of the final norm, and the chat template in `tokenizer_config.json`. The app's default location (`~/Library/Application Support/H3MacPi/TextEncoders/`) currently has no lightweight encoder. The rest of L0 is how to handle `generation_config.json` and image preprocessing settings.
- **Added/fixed in this plan**: the opening, §1.2 (new 3, 6, 9), §2.4 (baseline and line numbers), §2.7 (new), §3.1, §3.2, §3.3 (new), §5.2, §6, §7 (baseline, §7.2, §7.3, §7.4), §8, §9.1, §9.2, §9.3, §9.5, §9.6 (new), §10, §11 (L0–L2, H0–H4, H6, H7, order of work, acceptance criteria), §12.1, §12.4 (new), §13, §14, Appendix E. Phase 0 records (A.2–A.4) and Appendices B–D are unchanged.
- No generation or tests were performed. No code was changed.

### A.8 2026-12-01 L0: Confirming shared weights and having 4B/2B write R1 (text only)

Branch prompt-l0 (on top of v0.13.1). Tools are in `tools/prompt_l0/` (`check_shared.py`, `local_write.py`, `compare.py`), output in `~/H3MacPi-models/prompt-l0/`. Performed after confirming that neither the app's generation nor other GPU work was running.

**Shared weights** (`check_shared.py`. Compared against the v0.13.1 catalog and writes nothing to the folder):

- 4B (copy from the NAS backup) and 2B (`release-0.13.1-te`) match `TextEncoderCatalog.swift` in the size and SHA-256 of all fixed files, and the manifest revision also matches.
- The weights have all layers (4B 36, 2B 28), the final norm, and input embeddings (BF16, [151936, 2560] and [151936, 2048]), with no `lm_head` and `tie_word_embeddings` true. **Text can be written without additional weights.**
- Small files the app does not download (compared with the Hub listing of the same revision): `chat_template.json` (same content as the template in `tokenizer_config.json`, so unnecessary), `generation_config.json` (269 bytes. Sampling defaults temperature 0.7, top_p 0.8, top_k 20; end tokens 151645 `<|im_end|>` and 151643), `preprocessor_config.json` and `video_preprocessor_config.json` (needed for image/video input), `merges.txt` and `vocab.json` (`tokenizer.json` is sufficient). The 3 needed files were fetched into the helper's area `~/H3MacPi-models/prompt-l0/aux/<model>/<revision>/` (step 4 of §9.6).

**R1 (text only)**: Had 4B/2B as ordinary LLMs write Phase 0's 20 cases × 3 levels × 2 instruction types (full official guide `full`, short version `short`). Instructions, user text, assembly, and validation were the same as `enhance.py`, with one paragraph added to return only JSON. transformers 5.23, torch 2.15, MPS, BF16, sampling defaults from `generation_config.json` with fixed seed, output limit 1,536 tokens, and one correction if it is not JSON.

| Writer | Instruction | No JSON (after repair) | Passed all checks | Passed excluding alignment line | Unrequested dialogue | Average per case (sec) |
|---|---|---:|---:|---:|---:|---:|
| Claude (Phase 0) | full | 0 | 59 / 60 | 59 | 0 | 6.8 |
| Claude (Phase 0) | short | 0 | 60 / 60 | 60 | 0 | 7.6 |
| 2B | full | 1 | 50 / 60 | 50 | 1 | 13.3 |
| 2B | short | 4 | 49 / 60 | 49 | 17 | 16.7 |
| 4B | full | 1 | 32 / 60 | 46 | 4 | 38.1 |
| 4B | short | 0 | **55 / 60** | 55 | 3 | 16.4 |

- "Excluding alignment line" is the number revalidated after removing only the fixed single line the app writes itself (`enhance.alignment_line`) when it appears at the start of the description. For t09 (three blue balloons and one yellow), all three writers preserved the count.
- **4B, short instruction**: JSON was correct on the first try in all 60 cases, and none was cut off at the limit. The 5 failures were 2 cases with a broken dialogue language tag `<d>中文]` and 3 cases with Chinese mixed into the description. It added unrequested dialogue in 3 Creative cases ("哎呀" etc.). In i2va, it sometimes added the appearance of an unseen image and dropped the latter half of the requested action (i06's "put it on the shelf") (not caught by validation. Found by reading).
- **4B, full guide**: In most of the 20 i2va/fl2va cases, it wrote the alignment line itself (because the guide has an example). Creative sometimes exceeded 60 seconds per case (maximum 302 seconds), and 2 cases kept writing to the limit.
- **2B**: With short instructions, it added dialogue such as "早上好" in 17 cases that had no dialogue. It sometimes had missing JSON commas, failed to stop repeating the same sentence until the limit (f01, f04), rewrote sign text ("咖啡" → "咖斐"), and moved dialogue into `overall_soundscape`.
- **Input length** (Qwen tokenizer): The full-guide instruction is about 4,360 tokens, exceeding the tentative context of 4,096 by itself. The short instruction is about 1,320 tokens. With output added, the short instruction is at most 1,650 tokens (4B).
- **Speed** (reference values from transformers MPS, not in-house implementation values): 4B is 9–13 tokens/sec, 2B is 20–28 tokens/sec. 4B with short instructions averaged 16.4 seconds per case and 24.8 seconds maximum, within the tentative goal (60 seconds per case). Loading is 2–5 seconds (when in the page cache). Memory was not measured.

**What can be said from this** (R1 is text only; good or bad when made into video is seen in R3):

- Making 4B the first evaluation candidate (§9.6) was supported at the text stage. 2B is still insufficient as the lightest candidate with the current instructions, due to unrequested dialogue and repetition.
- Do not use the full official guide for 4B/2B; use short instructions as the baseline (as in §9.6's "Templates for 4B/2B").
- App-side validation to add: reject dialogue (`<d>`) not in the request, check the shape of dialogue language tags, remove the fixed alignment line, and detect and stop repetition. 2B will be measured again after these and instruction adjustments.
- Not done: 9B (BF16 is 19.3 GB and does not fit in the reference environment on a 24 GB Mac. Confirm with the user whether to use MLX 4-bit as reference), the faithful translation condition, and R3 onward (generation).

### A.9 2026-12-01 L1: Have 4B/2B write text with in-house C/Metal

Branch prompt-l1 (on top of prompt-l0). Per the user's instruction ("proceed to L1").

**What was built**:

- `src/llm/h3_llm.{h,c}`: Qwen3-VL language model. Keeps weights loaded on the GPU (8.04 GB for 4B; the vision tower is not read), has a per-layer KV cache (token order, capacity 4,096, 576 MiB for 4B), and produces logits with all layers, the final norm, and vocabulary projection using input embeddings (`tie_word_embeddings`). Input is streamed in 512-row chunks (the same path for prefill and decode). Layer computations call the same engine functions as the current text encoder (RMSNorm, linear, Q/K norm, RoPE, SwiGLU, embeddings) as-is. The RoPE table is rounded to BF16 like transformers. It does not read H3 mapping keys, projection, or LoRA. It does not write to the model folder.
- `src/llm/h3_llm_gpu.{h,m}`: The one missing kernel. GQA where new rows attend causally, including past rows in the cache. The contents are the same computation and same order as the current `h3_gqa_causal_bf16`, only with the number of keys set to "past count + rows". **It compiles from its own source into its own library**, so the engine's shader files and `libh3.a` are unchanged.
- `tools/h3_llm_cli.c` (`make h3_llm`): Chat format (`<|im_start|>`…), tokenization (engine's `h3_tokenizer`, `tokenizer.json`), greedy and sampling (temperature, top-k, top-p, seed), end token, decoding, teacher forcing, logits export, and comparison of "all at once" vs "last one later". Result is one JSON.
- `Makefile`: Added `src/llm` to the search paths and added a rule to build `h3_llm`. The contents of `libh3.a` are unchanged.
- `tools/prompt_l1/`: `reference.py` (creates the same prompt's tokens, greedy 64 tokens, and per-stage logits with transformers), `compare_native.py` (comparison with `h3_llm`), `noise_floor.py` (baseline for differences between BF16 runs). Output is in `~/H3MacPi-models/prompt-l1/`.

**Correctness** (6 cases: a short conversation, 4 short-instruction cases, 1 full-guide case (4,377 tokens). 64 tokens each):

| | 2B | 4B |
|---|---|---|
| Chat-format tokens | Match transformers in all 6 | Match in all 6 |
| Top-1 token matches under teacher forcing | 325 / 328 | 324 / 328 |
| Reference top-1 vs top-2 gap at mismatched stages | 0–0.125 | 0–0.25 |
| Logit difference (mean absolute) | 0.058–0.082 | 0.060–0.077 |
| All-at-once vs last-later difference (max) | 0.28–0.50 | 0.22–0.29 (top-1 same in all) |
| Length where free greedy matched reference | 8/8, 64/64 for 3 cases, 38/64, 27/64 | 8/8, 64/64 for 2 cases, 61/64, 55/64, 28/64 |

- All mismatches occurred at stages where the reference top-1 and top-2 were nearly tied (1–2 BF16 steps). Free greedy diverges once it picks a different word there.
- **Baseline** (`noise_floor.py`, using a 2B CPU F32 single pass as the "exact value"): mean difference from F32 was 0.043–0.058 for in-house and 0.042–0.065 for transformers BF16. Top-1 agreement with F32 was 326/328 for in-house and 325/328 for transformers BF16. **The in-house implementation is about as accurate as transformers BF16**. transformers itself also differs by 0.041–0.065 on average between generation and a single pass (0.044–0.053 for 4B).
- Having the in-house 4B write t03 (standard) with the short instruction and sampling (defaults 0.7, 0.8, 20), it stopped at 217 tokens, was readable as JSON, and passed all Phase 0 checks.

**Speed and memory** (M5, 24 GB. transformers values are L0 reference):

| | 2B | 4B |
|---|---:|---:|
| decode (tokens/sec) | 10.1 | 4.6 |
| prefill about 1,330 tokens (sec) | 1.2 | 2.8 |
| prefill 4,377 tokens (sec) | 15.6 | 38.9 |
| Reference: transformers MPS decode | about 25 | about 11 |

- 4B peak memory (`phys_footprint`) is 8.81 GB. Weight loading is 0.7 seconds (when files are in the page cache).
- 4B t03 takes about 51 seconds: prefill 2.8 seconds + 217 tokens. It barely fits the tentative 60-second goal. **Decode is less than half of transformers**; this is thought (not measured) to be because about 600 commands per token are issued in one command buffer and waited on, and a single-row linear is computed with the engine's matrix product (intended for many rows). Slow long prefill is because the attention kernel reads all keys with one threadgroup per row and head. Both will be measured and fixed in L2.

**Regression**: Engine C, Objective-C, and shader sources were not changed (only the Makefile rule was added). `make test` passed (tests requiring real weights or fixed materials were skipped as usual). Along the way, reading an environment variable with `getenv` was stopped by `tools/check_options.py`, so that switch was removed (the RoPE table is always rounded to BF16).

### A.10 2026-12-01 L2: Speed, worker, measurements

Branch prompt-l2 (on top of prompt-l1). Per the user's instruction ("proceed to L2"). Engine sources were not changed (only `src/llm/`, `tools/`, and Makefile rules were added).

**Speedups** (all inside `src/llm/`. Fixed after measuring and confirming causes):

1. **Single-row linear**: In decode there is only one row, but the engine's general linear (16×16 tiles) left 15 of 16 row threads idle and read weight rows sparsely. Added a kernel specialized for few rows (up to 8) (one SIMD group per output column, sequential weight row reads, accumulate in F32 and round to BF16 once at the end). 4B decode went from 4.6 to 12.4 tokens/sec. CPU command creation time is 0.02 seconds for 64 tokens, so time is almost entirely on the GPU. For short contexts, 4B takes 66 ms per token, about 122 GB/s for 8.04 GB of weights, fairly close to memory bandwidth.
2. **Prompt attention**: The kernel that read all keys with one threadgroup per row and head was slow. Prompts are processed in one pass, and when there is no past, use the engine's MPSGraph path (`h3_gpu_gqa_causal_graph_bf16`). 4B prefill went from 2.8 to 0.95 seconds for 1,329 tokens, and from 38.9 to 3.7 seconds for 4,377 tokens.
3. **Decode attention**: Compute single-row attention in parallel blocks of 256 keys and combine at the end (split-k). 4B decode in a 4,377-token context went from 9.4 to 12.4 tokens/sec.

| | 2B | 4B |
|---|---:|---:|
| decode (context about 70 / 1,330 / 4,400 tokens) | 32.8 / 30.8 / 27.5 | 14.7 / 13.6 / 12.4 |
| prefill 1,329 / 4,377 tokens (sec) | 0.40 / 1.45 | 0.95 / 3.73 |
| Reference: L1 decode (1,330) | 10.1 | 4.6 |
| Reference: transformers MPS decode | about 25 | about 11 |

**Correctness again** (`compare_native.py`, `noise_floor.py`): Top-1 agreement under teacher forcing was 328/328 for 2B and 327/328 for 4B (the one mismatch had tied reference top-1 and top-2). 2B's mean difference from F32 was 0.037–0.053 (transformers BF16 0.042–0.065), and top-1 agreement with F32 was 325/328 (transformers BF16 also 325). Speedups did not reduce accuracy; it is the same or better than L1.

**Worker** (`tools/h3_llm_worker.c`, `make h3_llm_worker`): A separate process that loads the model once and answers one case per line of JSON on standard input. `generate` (system, user, output limit, temperature, top-p, top-k, seed), `cancel` (stops between tokens), `exit` and end of input (exit and return memory). Writes `ready`, `started`, `progress` (every 32 tokens), `result`, `error`, and `bye` one line at a time to standard output. Does not write prompts or answers to standard error. Chat format and sampling were split into `src/llm/h3_llm_text.{h,c}` and shared with `h3_llm`.

**R1 with the worker** (`tools/prompt_l2/worker_run.py`. Same 20 cases × 3 levels as L0, short instructions, default sampling. No second correction pass):

| | 4B | 2B |
|---|---:|---:|
| Passed all checks | 53 / 60 | 43 / 60 |
| Not JSON | 0 | 9 (all repeated to the 1,536 limit) |
| Unrequested dialogue | 4 | 22 |
| Time per case (avg / max, sec) | 16.9 / 29.3 | 16.6 / 58.5 |
| Launch to ready (sec) | 0.7 | 0.7 |
| Cancel (until stop at token 32, sec) | 3.5 | 1.6 |
| Exit time (sec) | 0.22 | 0.10 |
| Peak memory (`phys_footprint`) | 9.42 GB | 4.48 GB |

- 4B's 7 failures were 5 cases with Chinese mixed into the description (t05 "柴犬", t08) and 2 dialogue language tags (t06). The same kinds as L0's transformers 4B (55/60), with slightly different counts due to sampling randomness.
- 2B, like L0, has many repetitions and unrequested dialogue even in-house. It is not usable with the current instructions.
- **Memory grows slightly**: 4B went from 9.13 to 9.42 GB over 61 cases. About 18 MB per each of 17 prompt lengths, because MPSGraph keeps graphs and causal masks per length. The worker is "finish after writing in a batch" (§9.2), so normal use has a bound. For long continuous operation, restart after a certain number of cases or align lengths.
- The 0.7-second launch is when model files are in the OS page cache. After H3 generation etc., when evicted from cache, reading 8 GB from disk takes time (not measured).

**Combination on 24 GB**: The 4B worker uses 9.4 GB, so it cannot be loaded at the same time as the H3 DiT (about 18 GiB int8 on M5). Follow §9.2's order: "write with the worker → confirm it exits → generate with H3". End-to-end measurement with the app running (app cache residue, swap) has not been done yet.

**Against L0–L2 acceptance criteria** (§11): satisfied were weight location and revision confirmation (L0), generation with all layers and comparison with reference, long-context and multi-token decode, regression tests (L1), standalone measurement with the app stopped, release after exit (process termination), and within 60 seconds per case (L2). Remaining are end-to-end sequential operation with the app and saving/reproducing without external clouds (helper-side work, H1).

### A.11 2026-12-01 H1: Skeleton of the standalone app

Branch prompt-h1 (on top of prompt-l2). Per the user's instruction ("proceed to H1"). The H3MacPi body (`native/H3MacPi`, engine) was not changed.

**Location and build**: `native/PromptStudio/` (separate Swift package. tools 5.9, macOS 15.0. The app package and signed build do not depend on it). Build and test with `swift build|test --package-path native/PromptStudio --scratch-path ~/H3MacPi-models/prompt-h1/build` (outside synced folders). `swift run` or opening the built `PromptStudio` launches it as an ordinary windowed app (wrapping in `.app`, signing, and bundling the worker are H6).

**Components** (corresponding to §3.1 names):

- `StudioCore`: Data types (`PromptItem`, `PromptCandidate`, `AcceptedPrompt`, `WriterRecord`, `TargetEncoder`, etc.), templates, response parsing, validation, assembly, `Enhancer` (enhancement flow), `PlanStore` (saving).
  - **Separated original, candidates, adopted version, and send version** (§6). Enhancement does not change the original; re-enhancing only adds candidates; the adopted version changes only when the user presses "Adopt" or edits manually. The send version is currently the same as the adopted version (pronunciation annotation for 9B is not yet present; when it is, show a notice on screen).
  - **Templates**: Video uses Phase 0's short instruction and addendum plus the same "return only JSON" paragraph as L0. Tests confirm **the text and SHA-256 match those measured in L0/L2** (`28c43e62…`). Also added images (our own short instruction matching the MiniMax-H3-Image-PE output shape `expanded_caption` and `aspect_ratio`) and a translation-only instruction. Official guide text is not included (until license confirmation in §13).
  - **Validation**: Ported `enhance.py`'s checks to Swift (same names, same order). Tests confirm **all results match Python** on records written by L0/L2 (over 100 cases) (when the record folder is passed via `H3_PROMPT_RECORDS`). Added app-specific checks: whether characters the user wrote in 「」 or quotes remain verbatim (`quoted_text_not_verbatim`), and unrequested dialogue (`dialogue_added`, A.8). Alignment lines that small models write are removed only when they are the fixed single line.
  - **When the response cannot be read**: For writers that can continue a conversation, have them correct once; for the worker (one round trip), rewrite once with a different seed. If it still fails, keep the error and response as-is in the candidate, and do not change the original or adopted version.
  - **Saving**: `~/Library/Application Support/H3 Prompt Studio/Prompts/<UUID>.json` (one file per case, atomic replacement). Reads newer-format files but does not write them back. Reports unreadable files and leaves them. Deletion goes to the trash. `H3_PROMPT_STUDIO_FOLDER` changes the location (for testing).
- `LLMProviders`: Three writer types. `WorkerProvider` (starts L2's `h3_llm_worker` when needed, exchanges JSON lines, can cancel and exit), `OpenAICompatibleProvider` (`/v1/chat/completions`. Requires consent in settings for sending the request text to the destination, key in keychain), `MockProvider` (fixed responses). Claude API is not yet added.
- `SharedModels`: Holds the same fixed 4B/2B values as the v0.13.1 catalog (revision, size and SHA-256 of each file), and searches the app's folder (including `H3_TEXT_ENCODER_DIR`), the app's API (`GET /api/text-encoders`, if running), and folders added in settings, **read-only**. Decides "prepared" from sizes and the app's manifest, with full-file rehashing as a separate operation. Does not look for mapping keys.
- `PromptStudioApp` (SwiftUI): List on the left, editor on the right (title, video/image, starting mode, length, level, text encoder to use for generation, original, create/cancel enhancement candidates, candidates and validation results and Chinese summary, adopt, edit adopted version, send version, copy, JSON export). Settings (writer type, worker location, shared model selection and search locations, OpenAI-compatible server, temperature). A button to manually terminate the local LLM (§9.2), and worker termination on app quit.

**Tests** (`swift test`): 23. Response parsing, validation (passing examples and various failures), quoted text extraction, alignment line handling, template text and hashes, enhancement flow (good response, one repair, one-round-trip writer retry, preserving the original when both attempts are broken, original as-is), saving (round trip, newer version, broken files), OpenAI-compatible request and response (mock communication), shared model discovery. The following 3 run only when environment variables are present: matching with Python (`H3_PROMPT_RECORDS`), local 4B/2B becoming "prepared" (`H3_SHARED_MODELS`), and **the real worker and 4B** (`H3_LLM_WORKER`, `H3_LLM_MODEL`). All passed.

**With the real 4B** (via the worker, default sampling):

- Video (coffee shop sign): a candidate that passed all checks in 22.3 seconds. Cancellation (stopping a long generation in 3 seconds) and exit were also confirmed by tests. Took a screenshot of the app containing this candidate and saw the list, original, candidate, adopted version, and send version displayed (used a temporary folder via `H3_PROMPT_STUDIO_FOLDER`, without touching the usual save location).
- Image (rainy intersection and sign "深夜食堂"): a readable candidate was produced, but the sign text was written in single quotes instead of English double quotes, so validation reported `quoted_text_not_verbatim` and `not_english_outside_quotes`.
- Translation only ("小心烫，别碰锅。"): it translated even the dialogue into English, and validation reported `quoted_text_not_verbatim`.
- In both cases validation caught it correctly, and the candidate is shown "with warnings". Fixing the image and translation instructions for 4B is the next task (§9.6's "Templates for 4B/2B").

**Against H1 completion criteria** (§11): Without launching the app, image/video enhancement, editing, saving, restoration, and copying are possible. Broken JSON does not lose the original (tests). Local enhancement with a prepared model is possible (confirmed with the real 4B). Remaining: there are no automated tests of screen operations themselves; the screen was only photographed and viewed. Claude API writer, image and translation instruction fixes, and pronunciation annotation for 9B.

### A.12 2026-12-01 Fixing image and translation instructions for 4B

Branch prompt-h1-templates (on top of prompt-h1). In H1, 4B wrote image sign text in single quotes and translated dialogue in translation-only mode (A.11), so fixed per the user's instruction ("fix the instructions first").

**Measurement method** (`tools/prompt_h1/template_eval.py`): Had the worker and 4B write Phase 0's 20 request texts as images at 3 levels (60 cases) and translation only (20 cases). Used the same assembly as the app (instruction file + JSON paragraph) and the same validation, with seeds fixed per case to compare versions. Instruction versions are `tools/prompt_h1/templates/v1`–`v3`, output in `~/H3MacPi-models/prompt-h1/templates/`. Examples in versions used request texts not among the 20 evaluation cases (the first draft used t03/t04 as examples, so they were replaced before measurement).

| | Passed all checks | After app quote cleanup | Preserved 「」 characters |
|---|---:|---:|---:|
| Image v1 (H1 instruction) | 42 / 60 | 51 / 60 | 9 / 15 |
| Image v2 | 45 / 60 | **52 / 60** | **11 / 15** |
| Image v3 | 46 / 60 | 50 / 60 | 8 / 15 |
| Translation v1 | 15 / 20 | 15 / 20 | 1 / 5 |
| Translation v2 | **19 / 20** | 19 / 20 | **4 / 5** |

- **What v2 changed**: Moved the quoting rule to the top, added "in English double quotes, without changing a single character", and added correct and incorrect examples (single quotes, translating). For translation, added an example of keeping 「」 including the brackets without translating. For images, dialogue is written in double quotes as speech bubbles or subtitles.
- **v3** (v2 plus an example of translating a sentence-initial noun, "A samurai, not A武士") did not improve. With 60 cases, random variation is large, and the difference from v2 is within error. **Adopted v2** (app template version 2).
- **Remaining failures** (v2): Writing sentence-initial subjects in Chinese ("A柴犬", "A少女", "A宇航员", 3–4 of 60), dropping dialogue in image requests (t03, t06). Both are caught by validation and warned in the candidate. They cannot be fixed mechanically, so if needed, add "rewrite once with a different seed if validation fails" later.
- **App side**: If characters the user wrote in 「」 or quotes remain enclosed in single quotes, curly quotes, or 「」, convert them to English double quotes (image descriptions and video descriptions. Only the user's characters themselves are targeted). The "after cleanup" column above is this. Added "is the outside of quotes English" to translation validation. Record in the candidate what the app changed (removed alignment line, fixed quotes) (`cleanups`).
- **With the real 4B, the 2 cases that failed in H1**: Image (rainy intersection and "深夜食堂") wrote the sign text in double quotes, and translation preserved "小心烫，别碰锅。", and **both passed all checks**. `swift test` passed all cases, including matching with Python, local models, and the real worker.
- Video instructions were not changed (the text measured in L0/L2. 4B's failures are Chinese mixed into descriptions and dialogue language tags, A.10).

### A.13 2026-12-01 H2: Generate one at a time with the H3MacPi API

Branch prompt-h2 (on top of prompt-h1-templates). Per the user's instruction ("Start H2"). The H3MacPi body was not changed.

**What was built** (`native/PromptStudio`):

- `StudioCore/Generation.swift`: `GenerationProfile` (size, steps, seed, reuse), `H3Environment` (what H3MacPi reports), `JobRecord` (sent JSON and its SHA-256, destination, state, result files), `H3RequestCompiler`.
  - **Pre-send validation** (§7.4): Whether an adopted version exists, engine readiness, whether another generation is running, a named project, whether the lightweight encoder is prepared, whether the video model really has the standard encoder (32B) (`FL2VA/text_encoder` in the model folder. Do not rely on the API's `ready`, §2.7), HyperFlow 4/6/8 or normal 2–40, size format, and for images `standard` only for P-H3-Image. Videos made from first/last images are not sent yet in H2.
  - **Request body**: **Always write** `text_encoder`, seed (string), `loras: []`, `speed_mode`, `reuse`, `count: 1` (because omitting them makes the app revert to defaults instead of the form, §2.4). Keys are written in order so the same request has the same hash.
- `H3APIClient` (new target): `H3API` (127.0.0.1 only, token read from file every time and never written anywhere. Distinguishes unreachable, 401, 403, 400, 404, 409, and others; a POST disconnected while sending is treated as "acceptance unknown") and `GenerationCoordinator`.
  - `environment()`: State, video model in use and its details (family, step choices), presence of 32B, image model, prepared text encoders, open project.
  - `openProject()`: Open a named project dedicated to the helper (create if absent). Does not touch other projects' files (the app's window switches to that project. State this on the confirmation screen).
  - `run()` (§7.5): Confirm that generation is not running and that the open project is the destination, record the video and image lists, **send once** (do not resend even when acceptance is unknown), poll state every 2 seconds, check for errors when done, and accept as the result only when there is **exactly one new file in the same project**. If the project changed midway, or there are 0 or 2+ new files, stop and record the reason.
- Screen: "Generate with H3MacPi" below the adopted version (model in use, size, steps, seed lock, list of blocking reasons, **confirmation sheet showing the JSON to send**, progress and cancel, generation record and "Show in Finder"). Settings for H3MacPi port, destination project location and name. Stop the local LLM worker before generation (§9.2).

**Tests**: With a fake H3MacPi (mimicking the API with URLProtocol), reading state, binding completion and results, not resending on 409, stopping when the project changes, not deciding when there are 2 new files, engine errors, not sending for another project, 401 (not leaking the token). Request assembly rules and body. 36 in the whole package (31 passed, 5 requiring environment variables were skipped. The real worker and real H3MacPi tests with environment variables also passed).

**Real hardware** (M5, 24 GB. The usually installed H3MacPi is 0.12.1 without `text_encoder`, so launched the v0.13.1 build in the release work folder directly without replacing it. Set the lightweight encoder location with `H3_TEXT_ENCODER_DIR` to `~/H3MacPi-models/prompt-l0/TextEncoders` (4B/2B and mapping keys copied from the NAS backup). The API was already on in global settings. Confirmed no other GPU work):

- Test `EndToEndTests`: The worker and 4B write prompts for a video (coffee shop sign "咖啡 月光", 3 seconds) and an image (rainy intersection and "深夜食堂") (both pass validation) → stop the worker → create the dedicated project `~/H3MacPi-models/prompt-h2/project/H3 Prompt Studio test` → generate. Size 672×384, 8 steps, seed 20261201.

| | Standard (32B) | 4B (1-layer keys) |
|---|---|---|
| Image (768×768) | Completed, 47 sec | **Not sent** (the image model in use was P-H3-Image, which only supports standard. Pre-send validation stopped it) |
| Video (3 sec) | Completed, 110 sec | Completed, 107 sec |

- All three were correctly bound to new files in the project (videos directly under the project, images in `images/`. Used the paths returned by the API as-is). Looking at the images, the image had a woman with a red umbrella, the rainy intersection, and a sign (characters broken as "深夜餐线", drawn by the image model), and the videos both had the old shop's "咖啡 月光" sign and the shopkeeper appearing at the doorway. At 8 steps it is coarse.
- After the test, terminated the launched v0.13.1 build (terminated with SIGTERM, so the token file that would disappear on normal exit remains. It will be recreated the next time H3MacPi starts).
- The test project had `references/bike.png`. The helper did not send a reference (the image request has no `references`). Considered to be a reference image held by the app's form copied into the new project (unconfirmed).
- **Against H2 acceptance criteria** (§11): satisfied were editing/saving/copying without launching the app (H1), connecting to v0.13.1 and distinguishing authentication errors (tests), explicit `text_encoder`, obtaining 4B/2B setup state, confirming destination and conditions and executing T2I and T2V and binding results to the plan, not sending P-H3-Image requests with lightweight encoders, not resending unknown requests, not exposing tokens, and not changing the app. **Creating an image with 4B keys cannot be tried unless MiniMax H3 Image is in use** (the current image model is P-H3-Image). The rule against sending continuation, chained generation, or audio specification with lightweight encoders is within H3's scope (H2 covers generation from text only). The "Generate with H3MacPi" part of the screen built successfully but was not photographed.

### A.14 2026-12-01 H3: Clip production plan

Branch prompt-h3 (on top of prompt-h2). Per the user's instruction ("proceed to H3"). The H3MacPi body was not changed.

**What was built** (`native/PromptStudio`):

- `StudioCore/ClipPlan.swift`: `ClipProject` (story, target length, settings `ClipBible` (visual style, characters, setting, audio), shared prompt, clips, generation encoder, generation settings, records), `ClipSpec` (title, 3–15 seconds, `continuation`/`cut`, first image for cuts, clip prompt, `stale`).
  - **Length** (§5.3): `ClipMath`. Each clip rounds up to 5+17k frames, continuations overlap by 22 frames, cuts do not overlap. Start frame of each clip and the total.
  - **Text H3MacPi reads** (§5.4): Display "shared + blank line + clip" on screen (same as `chainClipPrompt`). Adopted §5.4's (b) (shared is a short natural-language text of style and characters, clip is a short instruction).
  - **Regeneration marks** (§5.5): Changing a clip marks it and later clips connected by continuation as "changed". Changing shared prompt or settings marks all. Cleared when generation succeeds.
  - `ClipRequest`: **Pre-send validation** (clip length, prompt, whether the cut's first image is determined and exists, engine, named project, presence of 32B, step count, size. **Do not send chained generation with a lightweight encoder**). **Request body** (shared goes in the top-level `prompt`, each clip in `clips`. From the second clip, `images: "same"` for continuation, or `images: "frames"` and `first_frame_path` for a cut, `audio: "none"` (no lip sync; the clip creates its own sound). Do not write top-level `seconds`). **With a lightweight encoder**, `independentItems` makes each clip a separate video (from text, with no continuation, cut, or join). **Storyboard file** (version 2. Same keys and same writing method (`JSONEncoder`) as H3MacPi's `StoryboardFile`; `start` and `seconds` are 2-decimal seconds from frames).
- `StudioCore/ClipPlanner.swift` and instruction `clip_plan_instruction.md`: Have the writer write settings, shared prompt, 2–6 clips (title, seconds, connection method, short English instruction), and a Chinese summary as JSON. If unreadable, correct once (one-round-trip worker rewrites once with a different seed). The first clip must be a continuation, seconds within 3–15. **Warnings** (non-blocking): number of clips, deviation from target length, whether English, whether the user's 「」 characters remain, Chinese summary.
- `ClipStore`: Saves clip production plans one file per case (`…/H3 Prompt Studio/ClipProjects/`). Rules same as `PlanStore`.
- `GenerationCoordinator`: Chained generation creates multiple new videos, so if exactly one has `joined_clips`, use it as the result.
- Screen: Switch between "Prompts" and "Clip production plans" at the top of the left list. On the production plan screen: story and target length, "Create plan", summary, unreadable responses, settings, shared prompt, clips (title, seconds, continuation/cut, cut first image selection (notice if unresolved), prompt, text H3MacPi reads, move up/down, delete, changed mark), total frames and seconds, generation encoder/size/steps, blocking reasons, "Export as storyboard", and for standard "Chained generation…" (with JSON confirmation), for lightweight "Generate each as a separate video".

**Tests**: Duration calculation (3, 5, 7, 15 seconds = 73, 124, 175, 362 frames, continuation and cut starts), text to send, validation (unresolved cut, missing image, lightweight, model without 32B), body, storyboard (keys, start seconds, `firstFrame`), regeneration marks, plan reading and warnings, one repair, saving, selecting the joined video. 47 in the whole package (41 passed, 6 requiring environment variables were skipped).

**Real hardware** (as in H2, launched the v0.13.1 build directly and specified the lightweight encoder location with `H3_TEXT_ENCODER_DIR`. Dedicated project. Confirmed no other GPU work. 672×384, 8 steps, seed 20261201):

- Story "A leopard-headed warrior awakens in a misty forest and slowly stands up. He walks deeper into the forest. The scene changes, and the warrior stands at the entrance of an old stone ruin.", target 13 seconds.
- **4B (worker) wrote the plan**: 34 seconds, no warnings. 5 seconds (continuation), 4 seconds (continuation), 4 seconds (**cut**. Where the scene changes, it made a cut on its own).
- **Cut first image**: From that clip's "shared + clip" text, created a 672×384 image with H3MacPi's image model (P-H3-Image, standard), and used it as `first_frame_path`.
- **Chained generation (standard)**: Completed in 580 seconds and bound to `…_joined.mp4`. **Length was 13.167 seconds = 316 frames, matching the helper's calculation (124+107+107−22=316)**. Looking at frames from each clip: rising in the misty forest → standing → cut to a mossy stone gate in the forest → the warrior standing at its entrance.
- **4B encoder**: Chained generation was stopped by validation, and the 3 clips were generated as separate videos (193, 162, 160 seconds, all completed).
- Storyboard file export was also done within the tests (loading it on the H3MacPi screen was not tried).

**Observations**:

- 4B's shared prompt included "stands in the misty forest" and "No movement". The instruction says "do not write actions or events", so the shared part mixed in setting and action (this may be one reason the third clip became a gate in the forest instead of ruins). The plan validation should catch "motion words in shared", or the app should assemble shared in a fixed form from settings (style and characters) (next improvement).
- Character appearance was mostly preserved across the 3 clips (leopard head, gold-trimmed armor). After a cut, it starts from an image, so whether characters align on the image side matters.

**Against H3 completion criteria** (§11): satisfied were creating, editing, and saving a 3-clip plan mixing continuations and cuts; generating through the API with the standard encoder when assets (cut image) are available; not sending the same request with a lightweight encoder but making separate videos one at a time; and saving and resuming (tests). There are no automated tests of screen operations, and the production plan screen was not photographed.

### A.15 2026-12-01 The app assembles the shared prompt

Branch prompt-h3-common (on top of prompt-h3). In H3's real-hardware run, 4B's shared prompt included "stands in the misty forest" and "No movement" (A.14), so fixed per the user's instruction ("Improve common prompt").

**What changed**: Stopped having the writer write the shared prompt and **have the app assemble it from "visual style" and "character appearance"** (§5.4's (b)). In the instruction, style is appearance only (live-action or anime, color, light, lens) and characters are appearance only (face, hair, clothing and color), with place and action written in each clip. The app capitalizes the start of sentences, adds a period at the end (4B ended style sentences without a period and they ran into character sentences), and removes "wearing none". Warn if the shared text contains motion or camera movement words, or place words that appear in `setting`. Added "Rebuild from settings" on screen.

**Measurement method** (`tools/prompt_h3/plan_eval.py`): Had the worker and 4B write plans for 8 stories that do not overlap with the evaluation cases (ones with scene changes, ones containing 「」 dialogue or signs), with 2 seeds each. Instruction versions are `tools/prompt_h3/templates/v1`–`v3`, output in `~/H3MacPi-models/prompt-h3/plan-eval/`. Rescored saved responses with the final validation rules (`--rescore`).

| | v1 (H3 instruction) | v2 | **v3 (adopted)** |
|---|---:|---:|---:|
| Motion/camera movement words in shared | 10 / 16 | 0 | **0** |
| Place words in shared | 16 / 16 | 1 | **0** |
| 「」 characters not preserved | 2 | 4 | 3 |
| Chinese outside quotes | 1 | 2 | 0 |
| Style copied verbatim from instruction example | — | 12 / 16 | 0 |

- **v2** (stopped shared and added correct and incorrect examples for style and characters) caused 4B to copy the examples verbatim (12 style cases were the same sentence, the samurai character became the example's "a tall warrior", and the lunar astronaut was made characterless).
- **v3** stopped concrete examples and wrote the shape (`<live-action or anime>, <color>, <light>, <lens>`), "choose words that fit this story", and "count spacesuit astronauts, animals, and machines as characters". For 「」 text, it said "put it in the prompt of the clip where it is heard or seen".
- **Remaining failures** (v3): One samurai case made the character "none", a coffee shop did not include the shopkeeper as a character, and 「」 dialogue/sign text was dropped (3 cases. Kitchen dialogue, coffee shop sign). All are warnings or visible.
- Fixed 2 validation errors: color words (gray etc.) are not treated as places, and the word "camera" alone in style (such as handheld camera) is not treated as motion (keep motion words like pan and zoom).
- **Recompared on video** (2026-12-01, per the user's instruction "Regenerate it"): Same story, same seeds (plan 3, generation 20261201), same settings as A.14; had v3 write the plan, created the cut image, and generated connected video with the standard encoder (plan 31 seconds, generation 583 seconds, 13.167 seconds = 316 frames). Shared was "Live-action, muted greens and grays, soft diffused light, shallow depth of field. A warrior with a fierce face, short black hair, wearing a dark leather armor with gold trim.", with no place or action. **The third clip became a mossy stone arch ruin instead of a gate in the forest** (place contamination was fixed).
- **However, the leopard head disappeared**. The character became a human warrior with a "fierce face, short black hair", and all 3 videos had human faces. Reviewing the plan records, v3 dropped the leopard head in both warrior cases (v1 kept it in 1 of 2, v2 kept both but only copied the example's "head of a leopard"). Because the character shape was given as `<who> with <face, hair or body>`, 4B wrote a human face and hair. **v3 can drop character traits specified by the user**. To fix, make the character sentence "start by translating the traits the user wrote as-is", and add examples that do not overlap with evaluation cases (a girl with a fox mask, a one-eyed pirate, etc.). Validation cannot easily see mechanically whether the user's traits remain, so make the character sentence prominent on screen for confirmation.
- **Fixed the character instruction** (2026-12-01, per the user's instruction "Fix it"): Added to the measurement method "whether the story's characters (leopard-headed warrior, girl, grandmother and grandchild, black cat and shopkeeper, astronaut, boy, samurai, small robot) remained in the shared text", and rescored saved responses.

  | | v1 | v3 | v4 | v5 | **v6 (adopted)** | v7 |
  |---|---:|---:|---:|---:|---:|---:|
  | Character traits dropped | 1 | 6 | 2 | 16 | **2** | 2 |
  | Motion words in shared | 10 | 0 | 2 | 4 | **1** | 7 |
  | Place words in shared | 16 | 0 | 2 | 2 | **1** | 3 |
  | Instruction examples mixed in | — | — | 2 | — | **1** | 0 |

  - v4: Character "starts by translating the traits the user wrote" and added examples (girl with a fox mask, one-eyed pirate). The leopard head returned, but "fox mask" was mixed into 2 train station girl cases.
  - v5: Stopped examples. 4B took "word for word" as "keep in Chinese" and wrote "豹头战士" and "少女" in Chinese in all 16 cases.
  - **v6**: Explicitly said "translate into English" and made examples artificial, unlike real stories (three-eyed cat, horned giant). Examples were not mixed in, but "a missing eye" from the list of trait types was mixed into 1 samurai case. v7 changed the list to abstract wording, but motion words in shared increased to 7 cases, so adopted v6.
  - Remaining failures are 2 cases writing the astronaut as "A宇航员" (Chinese) out of 16. A 4B habit, caught by English validation.
  - App: Warn if instruction examples or listed traits (three eyes, horns, one eye, mask) appear in the character text even though they are not in the story (`trait_not_in_story`). Split 4B writing "A black cat A shopkeeper" as two people with a period. If a response field comes as an array of sentences, join and read. Bold the character field on screen and show "Please confirm that the traits specified in the story remain".
- **Confirmed on video** (same story, seed, settings): Character was "A leopard-headed warrior, with a rugged face, dark fur, and a worn leather cloak.". The first and second clips had a leopard-like-headed warrior rising in the misty forest, and the third was the entrance of a stone ruin arch (place was also preserved). Length was 13.167 seconds = 316 frames. However, the head after the cut was less leopard-like than in the first and second clips, and the armor disappeared (the story had no armor, so 4B wrote only a cloak). The cut's first image is created separately by the image model, so appearance consistency across cuts depends on that image (a later-stage issue, §5.1's "character and setting images").

### A.16 2026-12-03 H4: Add validation, reflection, and capability APIs to the app

Per the user's instruction ("merge into main and proceed to H4"). First merged the 11 commits of L0–H3 into main (local main was 2 behind origin, so fast-forwarded, then merged with `--no-ff` as `27efe30`. Not pushed). H4 is branch prompt-h4 (on top of main). **This is the first time the H3MacPi body was changed** (the engine was not).

**App changes** (`native/H3MacPi/Sources/H3MacPi`):

- `GenerationViewModel+API.swift`: Extracted the part of `POST /api/generate` that reads the body into the form and LoRA settings into `applyVideoGenerateBody` as-is (the code contents were not changed). `generate` behaves the same (the form may be partially changed when rejecting during reading, as before). Added `form_revision` to `GET /api/status`. Three new routes.
- `GenerationViewModel+APIForm.swift` (new file):
  - `GenerateFormSnapshot`: Saves and restores as-is the form fields `generate` touches (prompt, size, length and joining, custom clips, speed, layers, text encoder, seed, method, first/last images, references, continuation, audio specification, input record, steps, sampling overrides, presets) and the LoRA list (including strength, sampler, audio shift). Restore order is LoRA first (because Turbo LoRA steps follow it), steps last, and seed locking before seed text.
  - `POST /api/validate`: Save → read with the same code as `generate` → pass the checks `generate` does next (engine, generating, chained generation project and count) and form validation (`validationMessage`) → restore. Always 200, with `valid`, `problems`, (if rejected during reading) `status` and `error`, `normalized` (form after reading), `memory` (if estimation is done), and `form_revision`. Video only (images and `from_form` not yet).
  - `POST /api/draft`: 409 if generating. If `expected_form_revision` differs from the current version, 409 and change nothing. If rejected during reading, restore and 400. If accepted, leave the form as-is and return `problems` (warnings. Do not prevent insertion) and the new `form_revision`. Do not start generation.
  - `formRevision`: First 8 bytes of the SHA-256 of the project-saved form and LoRA list.
  - `GET /api/capabilities`: `api_version` 2, versions, main endpoints, ranges of seconds/steps/count, video model in use (family, steps, **whether it actually has the standard encoder**), image model (whether P-H3-Image), and per-text-encoder `ready`, `available`, `can` (whether continuation, chained generation, custom clips, audio specification, etc. are possible). This answers "is the 32B really there", which was not known from the API in §2.7.
- `ModelLibrary.swift`: `restoreLoRAs` (restore the LoRA list).
- Added the 3 routes and `form_revision` to `docs/API.md` and `docs/API.md`.

**Helper changes**: `GenerationCoordinator` calls `validate` before sending video and stops without sending if there are problems (with an earlier H3MacPi without `validate` it gets 404 and sends as before). `draft` (with the `form_revision` read just before) and `capabilities`. On screen, "Put into H3MacPi's form" (both a single prompt and a clip production plan. Replaces the form of the currently open window, does not start generation). Added `validate`, `draft`, and `form_revision` to the fake H3MacPi, and added 3 tests (44 of 50 passed, 6 require environment variables).

**Real hardware** (built this branch's app with `make libh3.a CCV_DIR=…` and `package_app.sh` (TMPDIR `~/H3MacPi-models/prompt-h4/tmp`) and launched it directly without replacing. After opening a test project):

- `tools/prompt_h4/api_check.py`: All 22 checks passed. For `validate`, with a good body, a body rejected during reading (step 99), a body rejected by form validation (custom clips with the 4B encoder), and a body changing LoRA strength, **the form version, prompt, and LoRA list did not change**. For `draft`, a stale version returned 409, rejection during reading returned 400 and changed nothing, and when accepted the form matched the body, the version changed, and generation did not start. `capabilities` returned that the model in use (MiniMax-H3 GGUF) has the standard encoder, and that lightweight encoders cannot do chained generation.
- Regression of `POST /api/generate`: A body rejected during reading returned 400 as before; a good body returned 202 and produced one video in 114 seconds, bound to a new file in the project.
- Helper test (`LiveH4Tests`): Real-hardware `capabilities`, `validate` (good body valid, 4B custom clips rejected with the app's textual reason), and `draft` (form replaced, generation not started) passed.
- The app's `swift test` also passed (24, 19 requiring fixed materials skipped).
- After testing, terminated the launched build.

**Remaining**: Image `validate`/`draft`, showing a noticeable notice in the app's screen after `draft` inserts (currently the form changes silently), job IDs and requester IDs (H5). Since the app changed, the usual procedures (checking the signed and notarized build, localization checks, etc.) are needed before release.

### A.17 2026-12-03 H5: Job IDs and requester IDs

Per the user's instruction ("proceed to H5"). Branch prompt-h5 (on top of main `84fbdc8` with H4 merged). Changed both the app (except the engine) and the helper.

**App changes** (`native/H3MacPi/Sources/H3MacPi`):

- `GenerationViewModel+APIJobs.swift` (new file):
  - `APIJob`: ID (UUID), requester ID, request hash (first 16 bytes of SHA-256 of the JSON with `client_request_id` removed and keys sorted), type, project, state (`accepted`, `running`, `completed`, `failed`, `cancelled`, `interrupted`), text, times, cancel request, list of project files at acceptance, result files.
  - `APIJobStore`: Keeps the last 200 jobs in `Application Support/H3MacPi/api-jobs.json` (atomically written on each change). On load, unfinished ones become `interrupted` ("H3MacPi quit before this job finished").
  - `POST /api/generate`: If `client_request_id` is present, look for a job with the same ID. If the request hash is the same, return that job as 200 with `"duplicate": true` without starting generation. If different, 409. If absent, remove the ID from the body and pass it to the existing `generate`; only on 202 create and record a job and add `job_id` and `state` to the response. Acceptance and recording happen within one main-thread operation.
  - Job observation: `running` while any of `isGenerating`, `isJoiningChain` (new. During joining of chained generation), or `isUpscalingVideo` is set. Ends when all have been down for 2 seconds (multiple generation briefly goes down before the next video). Jobs that have not started wait 60 seconds (while copying reference images). When done: `cancelled` if cancel was requested, `failed` if there is error text, `completed` if there are new files in the project (joined video uses `joined_clips`), otherwise `failed`. When the next job is accepted, if the previous one is unfinished, close it first.
  - `GET /api/jobs` (newest first, `limit`, `?client_request_id=`) and `GET /api/jobs/{id}`.
  - `POST /api/cancel`: If `job_id` is present, stop only if it is the running job. Unknown ID is 404; finished or other jobs are 409 and nothing is stopped. Without `job_id`, as before (record a cancel request on the running job).
- Added `job_id` to `GET /api/status`. `GET /api/capabilities` is `api_version` 3 and `jobs`.
- `finishChain` in `ChainGeneration.swift` sets `isJoiningChain`.
- Added `client_request_id`, `job_id`, the 2 routes, and job-specific cancel to `docs/API.md` and `docs/API.md`.

**Helper changes** (`native/PromptStudio`):

- `JobRecord` gains `clientRequestID` (`studio-<UUID>`, decided at creation), `appJobID`, state `interrupted`, and `canReconnect`. List `upserting` (replaces the same job. Do not revert a finished job to `running` with a delayed notification).
- `GenerationCoordinator`: If `capabilities`' `api_version` is 3 or higher, attach an ID and send. If no reply arrives (`unknownOutcome`), search for the job by ID, and resend with the same ID only when H3MacPi answers "not found" (404) (duplicates are prevented by the app, so no double generation). If both are unknown, `acceptanceUnknown`. Follow the job with `GET /api/jobs/{id}` (use progress only when `status`'s `job_id` is the same), take result files from the job's `result`, and seed and time from the project list. If disconnected for 1 minute, return while still `running`. `reconnect` (find a saved job by ID and follow to the end. If H3MacPi did not receive it, say so and mark `failed`). `cancel(jobID:)`. With earlier H3MacPi (2 or lower), as before (file list difference).
- Screen: Save the job before sending and when H3MacPi returns an ID (remains even if the helper terminates midway). Cancel specifies the job. Show "Reconnect" on unfinished job rows (do not resend).
- Added jobs to the fake H3MacPi (API 3, lost replies, disconnect before acceptance, forced states, cancel body) and added 8 tests. Real-hardware test `LiveH5Tests` (`H3_LIVE_H5=1`). 52 of 60 passed, 8 require environment variables.

**Real hardware** (built this branch's app and launched directly without replacing. Test project. 4B encoder, 672×384):

- `tools/prompt_h5/job_check.py run`: All 19 checks passed. Generation with an ID returned 202 and a `job_id`. Same ID and same body (keys reversed) returned the same job with `duplicate`, and no additional generation. Same ID with a different body returned 409. Found by both ID and requester ID, at the head of the list. Cancelling an unknown ID returned 404 and the running job continued. The job became `completed` with the video. Cancelling a finished job returned 409. While a second job was running, cancelling with the first job's ID returned 409 (the second was not stopped), and cancelling with the second job's ID made it `cancelled`. The first remained `completed`.
- Restart: Ran a 5-second generation with `start-for-restart`, killed the app with `kill -TERM`, and restarted; that job was `interrupted`. The same requester ID rejected a different body with 409 and returned the `interrupted` job for the same body (no new generation). No generation was running.
- H4's `tools/prompt_h4/api_check.py` (modified to accept `api_version` 2 or higher): All 22 checks passed.
- The app's `swift test` also passed (24, 19 requiring fixed materials skipped).
- Helper's `LiveH5Tests`: Sent a 1-second video with the helper code, received a job ID, `completed` in 55 seconds, and the file exists. Deleted the job ID and ran `reconnect`; the same job was found by requester ID and the same result was obtained.
- After testing, terminated the launched build.

**Remaining**: Of the H5 table, dependencies (using the previous job's result for the next) and the comparison queue are still pending. Job observation looks at app state (generating, joining, upscaling), so if upscaling is started in a window while an API job is running, the job continues until that finishes. For jobs with `count` 2 or more, `outputs` includes all created files and `result` is the last one. Image jobs are recorded by the same mechanism, but only video was tested on real hardware. The helper's "Reconnect" screen has not been tried manually. Since the app changed, the usual procedures (checking the signed and notarized build, localization checks, etc.) are needed before release.

### A.18 2026-12-03 H6: Distributed version that runs locally

Per the user's instruction ("proceed to H6"). Branch prompt-h6 (on top of main `49a2c3f` with H5 merged).

**GPU exclusion** (§9.2 and §10's "GPU reservation and release"):

- Contend for `~/Library/Application Support/H3MacPi/gpu.lock` with `flock(2)`. The worker (`tools/h3_llm_worker.c`) acquires the lock exclusively before reading weights and holds it until exit. If it cannot acquire it, it exits without loading with `{"event": "error", "code": "gpu_busy"}` (exit code 3). While holding it, writes `{"holder", "pid", "since"}` to the file (only to say who holds it). `--gpu-lock PATH|none`.
- H3MacPi (`GPULease.swift`, new file): Holds it shared during generation, clip joining, upscaling, and RefMod creation (windows do not block each other). While the worker holds it, video and image generation validation (`validationMessage`, `imageValidationMessage`), upscale validation (`upscaleBlockedReason`, `imageUpscaleBlockedReason`), and RefMod creation are rejected with "H3 Prompt Studio's local LLM is using the GPU. Quit the LLM before starting" (409 in the API). Added the text to ja/en `Localizable.strings`.
- On crash: The kernel releases the lock when the process ends (even with `SIGKILL`). No expiry is set (a process that keeps holding it while stopped can be identified by the owner's pid). Model import and conversion do not yet take the lock.
- Added "GPU sharing" to `docs/API.md` and `docs/API.md`.

**Helper**:

- The worker uses the one inside the app (`Contents/MacOS/h3_llm_worker`) when the settings field is empty. Shader sources are in `Contents/Resources` (`h3_gpu.m` reads only from Resources inside the .app).
- Translate `gpu_busy` to "H3MacPi is using the GPU (generating, upscaling, etc.). Please wait until it finishes".
- Terminate the worker after 5 minutes of no use (0–60 in settings, 0 means do not terminate) to free memory. Counted for both writing and clip planning.
- If the worker crashes, that request fails and it restarts on the next request (confirmed the existing mechanism).
- Model management: The default model selects 4B first. "Prepare in H3MacPi" for models not prepared (`text_encoder_setup` of `POST /api/window/show`). The helper does not download or agree to licenses (§9.6).
- `package_app.sh` (new): Builds the worker (`make`) and the app (`swift build -c release`) outside synced folders (`H3PS_BUILD_DIR`, default `~/H3MacPi-models/prompt-studio-build`) and bundles them into `H3 Prompt Studio.app` (2 executables, shader sources, template bundle, LICENSE, THIRD_PARTY_NOTICES). Signing and notarization use the same environment variables as H3MacPi (worker first, hardened runtime, timestamp). `Packaging/Info.plist` (`io.github.qghs.H3PromptStudio`, 0.1.0, macOS 15 or later). No icon yet.
- Tests: `LiveH6Tests` (`H3_LIVE_H6`, `H3_LIVE_H6_FLOW`). Memory samples the process's `phys_footprint` (`proc_pid_rusage`), swap (`vm.swapusage`), and memory pressure (`kern.memorystatus_vm_pressure_level`) every 0.5 seconds. 52 of 62 passed, 10 require environment variables. The app's `swift test` also passed (24, 19 skipped).

**Real hardware** (M5, 24 GB. H3MacPi is this branch's build launched directly without replacing):

- Two workers: While the first holds it, the second gets `gpu_busy` ("another LLM worker (pid …)"). Killing the first let the next worker load normally (stale contents left in the file are not read when the lock is free).
- `testGPULockBothWaysAndRecovery` (worker inside the app, 2B): While the worker is running, H3MacPi's `validate` rejects for GPU reasons, `generate` returns 409, and generation does not start. `SIGKILL` on a worker that is answering makes that request fail with "the worker exited", and `validate` immediately passes (the lock was released). While H3MacPi is generating, the worker does not load, saying "H3MacPi is using the GPU". When generation finished, the worker restarted and could write.
- Network: The worker opens no sockets (`lsof -i`). The helper only uses H3MacPi's 127.0.0.1 API (no sockets while waiting). Both executables link only to system libraries and frameworks (`otool -L`). If weights and templates are local, no network is needed (no test with the network actually disconnected).
- End-to-end measurement (`testWholeFlowOn24GB`, 4B, standard encoder, 5 seconds, 672×384, 20 steps, `caffeinate -i`): 3 runs, no failures.

  | Run | 4B launch | Writing | Format validation | Worker peak | Stop | Generation |
  |---|---:|---:|---|---:|---:|---:|
  | 1 | 1.9 sec | 24.5 sec | All pass | 8.50 GiB | 0.18 sec | 377 sec |
  | 2 | 1.6 sec | 16.7 sec | All pass | 8.50 GiB | 0.25 sec | 362 sec |
  | 3 | 1.6 sec | 21.2 sec | All pass | 8.50 GiB | 0.24 sec | 360 sec |

  1,163 seconds in total. After stopping there was no worker process (memory returned), and H3MacPi's `phys_footprint` was 0.4–0.6 GiB when not generating and 5.27 GiB peak. Swap started at 0.92 GiB, became 1.26 GiB during the first run, then stayed at 1.26–1.27 GiB without increasing. Memory pressure reached "warning" (2) but not "critical" (4). **Note**: `phys_footprint` does not count unmodified pages mapped from files, so H3MacPi's peak likely does not include much of the model weights. Whole-machine memory usage was not measured. The pass criteria (§9.2) will be decided based on this measurement.
- Signing and notarization: Built with `H3C_SIGN_IDENTITY` (Developer ID) and `H3C_NOTARY_PROFILE=h3c-notary`; Apple notarization was Accepted, and stapling was done. `spctl` accepted it as "Notarized Developer ID". The worker inside the signed app loaded Metal sources with the hardened runtime and could write text. The app is at `~/H3MacPi-models/prompt-studio-release/H3 Prompt Studio.app` and has not been distributed (no DMG made).
- After testing, terminated the launched build.

**First version's standard LLM: 4B** (H6 completion criterion in §11, "decide by quality and performance"). Basis: In R1 text validation, 4B passed all 55 of 60 with short instructions; 2B passed 49, added unrequested dialogue in 17 cases, and sometimes fails to stop repeating (A.8). 4B takes 16–25 seconds per case, worker peak 8.5 GiB, and ran sequentially with generation on 24 GB without failure (this appendix). 9B's in-house implementation is not yet done. **Video-based comparisons R2–R6 are still pending**, so it may be replaced based on them. 2B is selectable but not the default.

**Remaining**: The helper's screens (exit when unused, "Prepare in H3MacPi", "Reconnect", selecting the worker inside the app) have not been tried manually. Model import and conversion do not hold the GPU lock. H3MacPi v0.13.1 and earlier do not have the lock, so with those the worker can overlap generation (the helper stops the worker before generation as before). Image input and 9B are still pending. Qwen weight license display, icon, DMG, and helper versioning are still pending. H3MacPi changes need the usual procedures (checking the signed and notarized build, localization checks, etc.) before release.

### A.19 2026-12-03 R2: Reader (text encoder) effect

Per the user's instruction ("R2 comparison first"). Branch prompt-r2 (on top of main `af4fbc2` with H6 merged). Tools are `tools/prompt_r2/reader_compare.py`, videos and records in `~/H3MacPi-models/prompt-r2/gen/` (side-by-side `index.html`, blind listening `listen.html`, and mapping table `listen-key.json`).

**Conditions**: To fix the writer, used Phase 0's Claude Standard (full official guide, passed all checks) T2VA 10 cases as-is. v0.13.1 (0.13.1 (47) built from main `af4fbc2`, MiniMax-H3 GGUF), seed 20261121, `landscape-medium` (672×384), 20 steps, `quality`, no LoRA. Readers were 5: `standard` (Qwen3-VL-32B), `qwen3vl-4b`, `qwen3vl-4b-4layer`, `qwen3vl-2b`, and `qwen3.5-9b-mlx4`. For t03 and t06 with Chinese dialogue, added a condition passing dialogue rewritten with pronunciation annotations to 9B (§12.4). BF16 `qwen3.5-9b` is not on this Mac and was not compared. For encoders, collected links pointing to local 4B/2B/mapping keys (`prompt-l0`) and 9B (`release-0.13.1-te`) into one folder and passed it via `H3_TEXT_ENCODER_DIR` (files read-only). Before generation, all 52 were passed through `POST /api/validate`, and all passed. Generated all conditions consecutively per case (14:30–21:51, no failures). Confirmed that each video's record (`draft.textEncoder` and prompt) matched the requested condition for all 52.

**Results** (5 equally spaced frames from each video. For t04's sign, the first frame was enlarged and read. Videos were not watched through):

| Case | Request | Standard | 4B | 4B (4 layers) | 2B | 9B (MLX 4-bit) |
|---|---|---|---|---|---|---|
| t01 | A leopard-headed warrior stands up in a forest | ○ | ○ | ○ | ○ | ○ |
| t02 | A rainy night intersection, a woman with a red umbrella turns around | ○ | ○ | ○ | ○ | ○ |
| t03 | A grandmother serves dumpling soup (dialogue) | ○ | ○ | ○ | ○ | ○ (annotated also ○) |
| t04 | Sign "咖啡 月光", the shopkeeper appears | ○ "咖啡 月光" | △ "月光" correct, "咖啡" broken | △ Same ("加" and broken characters) | △ "茄啡 月光" | × "加卟 晃片" |
| t05 | A Shiba Inu running on a beach from a low position | ○ | ○ | ○ | ○ | ○ |
| t06 | Two high school students on a rooftop (dialogue, 2 shots) | ○ | ○ | ○ | ○ | ○ (annotated also ○) |
| t07 | An astronaut looking down at Earth from a window | △ Appears to be outside the window | △ Same | △ Same | △ Same | △ Same |
| t08 | Anime style, a girl riding a bicycle along a row of cherry trees | ○ | ○ | ○ | ○ | ○ |
| t09 | Three blue balloons and one yellow one | ○ | ○ | ○ | ○ | ○ |
| t10 | Cooking show, a chef tossing fried rice (dialogue) | ○ | ○ | ○ | ○ | ○ |

- **What did not change with the reader**: Subject, place, number of people, color and count (t09), visual style (t08's anime style), shot transitions (t06's 2 shots), motion flow. With the same seed, composition was also similar, with differences limited to costume and background details. The astronaut appearing outside the window in t07 was the same for all 5 readers and also the same as Phase 0's Standard (v0.11.0), so it is considered a prompt or DiT issue, not a reader issue.
- **What changed with the reader: characters drawn on screen.** Only standard could draw "咖啡 月光". 4B, 4B (4 layers), and 2B could draw the simple "月光" but broke the complex "咖啡". 9B (MLX 4-bit) also broke "月光". One case and one seed, but the difference is clear. This supports showing on screen that the standard reader is recommended for cases requesting on-screen text such as signs and subtitles.
- **Time**: No difference by reader (5 seconds 354–367 seconds, 6 seconds 496–506 seconds, 8 seconds 667–675 seconds, 10 seconds 941–950 seconds). Lightweight encoders do not shorten generation time (DiT dominates). Swap increased gradually: 1.36 GiB after the 16th, 1.48 GiB after the 38th, 1.56 GiB at the end (H3MacPi was left running for 7.5 hours. The value before starting was not taken).
- **Dialogue** (2026-12-04, listened to by the user. Provided videos `gen/by_case/tNN_readers.mp4` that play readers consecutively per case with the reader name in the upper left. This Mac has no speech recognition tools or models, and I did not check the audio):
  - Voice characteristics changed with the reader.
  - There was no unintelligible dialogue. However, some parts were meaningless.
  - 9B (MLX 4-bit) misreadings were fixed in t03 by passing dialogue with pronunciation annotations, but not in t06.
  - 2B had the fewest misreadings in t06.
  - The one that could properly say t10's "Bon appétit!" with a French pronunciation was 4B (4 layers).
  - Unlike images, dialogue differs by reader. However, which reader is good differs by case and cannot be decided with one seed. Pronunciation annotation may reduce 9B misreadings, but is not always sufficient.
- **Not done**: Only one seed. Dialogue judgments were by one person listening. Does not include images (R5) or BF16 9B.

## Appendix B. Changes from the original proposal (2026-11-20 version)

Changes in the 2026-11-20 version from the original proposal ("H3MacPi Integrated Prompt Enhancement Feature Implementation Plan", 2026-11-17). In the 2026-11-25 version, some things returned closer to the original proposal, such as the standalone app, structured JSON validation, 7B–14B class comparison, and MLX/llama.cpp candidates (Appendix D).

| Original proposal | This plan | Reason |
|---|---|---|
| Video enhancement with H3MacPi's own design | Follow the official Context-IR shape and guide | There is an official specification (§2.1) |
| Use structured JSON such as start/action/end as internal representation and convert to natural language | Have it write the format H3 reads directly. Keep only the Chinese summary separately | One fewer conversion step, and format can be validated |
| Compose overall/scene/continuity three layers as strings | Complete prompt per clip. Settings as LLM input | Concatenation breaks the Context-IR shape (§3.7) |
| Create a new `storyboard.json` | Add keys to the existing `StoryboardFile` | Reading/writing and API already exist (§2.4) |
| Cut connections in a later version | Clips with a first image already connect as cuts. Preparing images is the issue | §2.4 |
| MLX / llama.cpp / dedicated PE inside the app | Run Qwen3-VL inside the engine. Do not use external runtimes | Complete without additional software. Can use H3 weights as-is (Appendix C) |
| Invalid JSON via schema validation and regeneration | The app inserts field names and has it write only contents | No malformed output. No grammar machinery needed |
| Compare 7B–14B class | Standard is 32B (H3's text encoder). Small is Qwen3-VL-8B | Same structure, can share engine code |
| Image PE first, three uses simultaneously from the start | Measurement, engine, video, choices, official model, story, images in that order | Video has an official spec and large benefit. Decide adoption and feasibility on 24 GB first |
| "Image/video/project" switching and "preserve" checkboxes | Do not include | Determined by panels and forms. Preservation is an always-followed rule |
| Official prompt handling needs confirmation | Do not bundle; fetch a fixed version on first use | Same approach as image model introduction (§3.10) |

## Appendix C. Policy change of 2026-11-21

The 2026-11-20 version did not change the engine and bundled llama.cpp's `llama-server` as a child process, defaulting to Qwen3.5-9B. Changed as follows per the user's instruction.

| Instruction | Handling in this plan | Note |
|---|---|---|
| Do not stop the text encoder at 50 layers; use all layers | Add all layers, final norm, output layer, KV cache, and sampler to the engine (§3.4) | All layers is 64, not 62 (§2.5) |
| Make 32B standard and do not add new downloads | Standard is H3's text encoder weights (§3.2) | **No download only in the official model (BF16) environment.** The GGUF environment lacks the last 14 layers and output layer, requiring about 4.5 GiB. Whether it runs on 24 GB is unmeasured (§3.3) |
| 9B is an optional choice | Small is Qwen3-VL-8B-Instruct (§3.6) | Qwen3.5-9B has a different structure and needs a separate implementation in the engine, so excluded. Replaced with the same-structure 8B |
| Do not use llama.cpp etc.; complete inside the app | Add no external processes or libraries (§3.1) | Do not use Ollama for measurement either (additional instruction below) |
| External OpenAI-compatible API can be optionally specified | Enter URL, model name, and key in settings. Off by default (§3.6) | State on screen that prompts and images are sent to the destination |
| (Additional) Do not use Ollama. Use Claude API from the app in tests. Do not expose keys on GitHub | Made Claude API the Phase 0 writer. Added Claude API as an external API type, built the app's enhancement screen first (Phase 1), and test with Claude API. Keys in keychain (§3.6) | Claude API results show neither 32B capability nor feasibility on 24 GB. That is measured in Phase 3 |

## Appendix D. Policy change of 2026-11-25 (standalone app)

Based on the "H3 Prompt Studio (working title) Implementation Plan" (2026-11-25) provided by the user. Changes from the 2026-11-21 version (Appendix C) are as follows.

| 2026-11-21 version | This version | Note |
|---|---|---|
| Feature inside H3MacPi (enhancement sheet, assembly from story) | Standalone macOS helper app. Connect to the app via local API (§1.2, §7) | App screens, project format, and engine are not changed in the first version |
| Run H3's text encoder (Qwen3-VL-32B) through all 64 layers inside the engine and make it standard | **On hold** (§9.3). Make the LLM endpoint replaceable, and decide the standard by evaluation | Kept the supporting facts (§2.5) |
| Do not use external runtimes such as llama.cpp | Include llama.cpp and MLX as candidates for the distribution worker. No Python is a condition | Opposite to 2026-11-21's "no llama.cpp etc.; complete inside the app". Followed this plan |
| Small is Qwen3-VL-8B | Compare existing 7B–14B class and 27B class endpoints by evaluation | 8B returns to being one candidate |
| External APIs (OpenAI-compatible, Claude API) are optional choices | MVP uses an external OpenAI-compatible server. Claude API is the development and evaluation writer | Key handling in tests (§9.4) and not using Ollama are unchanged |
| Add keys to `StoryboardFile` and save | Helper-specific production plan (§6). Do not write app files. Export only to the storyboard file | |
| Shared prompt empty, complete Context-IR per clip | Decide by evaluation between empty and a short natural-language shared text (§5.4) | |
| Phases 0–7 (prompt-pN) | Stages H0–H7 (prompt-hN) and evaluations E1–E7 | Use Phase 0 results (Appendices A.2–A.4) as-is |
| `POST /api/enhance` etc. in the app | What to add to the app: `capabilities`, `validate`, `draft`, job management, GPU reservation (§10) | Separate PRs and releases |

## Appendix E. Policy change of 2026-11-30 (v0.13.1 and mapping keys)

Based on the "H3 Prompt Studio (working title) Implementation Plan — PK-compatible revision" provided by the user. Changes from the 2026-11-26 version (Appendix A.6) are as follows.

| 2026-11-26 version | This version | Note |
|---|---|---|
| Baseline is v0.12.2 | Baseline is v0.13.1, and the oldest supported version is also v0.13.1 (§2.4, §7) | Confirmed that v0.12.2 items are unchanged in v0.13.1 |
| First candidate for the local LLM is Qwen3.5-9B shared with the app | First evaluation candidate is Qwen3-VL-4B, lightest candidate is 2B, and 9B (including MLX 4-bit) is the high-quality candidate (§9.1, §9.6) | Which to adopt is decided by evaluation (§12.4). Do not make 4B standard first |
| In-house generation components are H6 (app plan Q5/Q6) | Move validation L0–L2 to immediately after H0 (§11) | L0–L2 can proceed in parallel with H1 and H2 |
| Add an API to the app that returns weight locations (part of `capabilities`) | Not needed because v0.13.1's `GET /api/text-encoders` returns locations and manifests (§2.7, §10) | Kept per-encoder constraints and whether 32B exists in `capabilities` |
| Generation encoder was not considered | Choose the LLM that writes text and the generation `text_encoder` separately (§1.2's 9, §6, §7.4, §8) | Lightweight encoders cannot be used for continuation, chained generation, custom clips, or audio specification (§2.7, §5.2). Do not switch automatically |
| Dialogue: annotate only dialogue when the target is 9B | Keep original dialogue, reading, and text to send separately. For 9B, evaluate pronunciation annotation; for Qwen3-VL-based models, start with characters as-is (§7.4) | Confirm with actual audio |
| Evaluations are E1–E7 | Keep E1–E7 and add R1–R6 separating writer and reader (§12.4) | Renamed the attached plan's A–F to R1–R6 |
| Do not use llama.cpp, MLX runtime, or Ollama | Unchanged. MLX-format weight files may be used | As per the user's instruction of 2026-11-26 |
