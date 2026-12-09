# Lightweight Text and Image Encoder (Projection and LoRA for Qwen3.5-9B + H3) Plan

English | [简体中文](QWEN35_ENCODER_PLAN.zh-Hans.md) | [繁體中文](QWEN35_ENCODER_PLAN.zh-HK.md)

Created 2026-11-26 (studied on branch prompt-p0). Revised the same day: began Q0 (branch qwen35-q0). 2026-11-27: the 60 generations for Q0 were completed, and the verdict was "proceed with conditions" (Appendix A.3, A.4. The 9B does not speak Japanese dialogue as instructed. For quantization, the difference in conditioning with Q4_K_M is about 4%). We also decided to implement the helper's text generation in-house without using an external runtime (MLX, llama.cpp) (user instruction; use the `mlx-swift-lm` implementation as a reference). The history is in Appendix A.

The H3 video model reads the output of the first 50 layers of Qwen3-VL-32B (width 5,120) as conditioning for text and reference images. `Alissonerdx/Qwen3.5-9B-Minimax-H3` is a set of weights that replaces this with the output of layer 20 of the smaller Qwen3.5-9B (width 4,096). It consists of two parts: a **projection** that maps the 9B output to width 5,120, and a **LoRA** that brings the 9B output closer to the 32B. The DiT and VAE are unchanged.

This plan covers (1) the implementation that makes this usable in H3MacPi, and (2) the design that makes the same 9B weights usable for text generation by the prompt-expansion helper app (H3 Prompt Studio in `PROMPT_PLAN.md`). The helper implementation is not done here.

The basis for the study is two research documents provided by the user (ChatGPT answers, 2026-11-26). Their content was re-verified against the release and the source (§2). **There is one discrepancy, and it affects the design** (the scope of LoRA in §2.1).

## 1. Conclusion

1. **Implement a Qwen3.5 encode-only path in the engine ourselves.** Do not bring another inference library such as MLX into the main app. Extend the path built in the earlier verification (4B + ClipProj, `docs/perf/DIFFUSERS_CLIPPROJ.md`; hereafter "P3") that stops at an intermediate layer and projects, the projection loading, and the cache key. The newly required computations are the Gated DeltaNet layers and the attention with output gate, both small (§4.2).
2. **The text generation used by the helper is also implemented ourselves.** Neither MLX (`mlx-swift-lm`) nor llama.cpp is embedded (user instruction of 2026-11-26). The Qwen3.5 implementation in `mlx-swift-lm` (MIT) is used as a reference for the computation content and the generation procedure (§2.6). The generation components (all 32 layers, the output layer, the state cache, the sampler, the chat template) are added to the same engine code as the encoder (§5.4). The main app does not use the generation path, and its behavior does not change. The helper's screens and features are not built here.
3. **What is shared is one folder of unmodified 9B weights.** Since there is no longer a need to match an external runtime, the format is chosen from among "what the engine can read", based on the closeness of conditioning (the Q0 quantization measurement) and the ease of computation during generation (§2.4). **The format is not yet decided.** The working provisional first candidate is Q4_K_M (5.68 GB) from `unsloth/Qwen3.5-9B-GGUF` and the vision tower's `mmproj-BF16.gguf` (0.92 GB). The H3 projection and LoRA are placed in a separate folder and used only during encoding.
4. **LoRA is not merged into the weights.** The engine expands each layer to BF16 as it reads it and then computes, so the LoRA delta is added immediately after expansion. There is no need to requantize or to keep a separate merged copy of the weights. The text generation path does not read LoRA, so it works with the plain 9B.
5. **First verify quality without building the engine (Q0).** Pass the conditioning produced by the reference computation (PyTorch) to the engine, generate videos, and look at dialogue, reference images, and results with few-step models before deciding whether to proceed with implementation. P3 found that "the picture differs from 32B", "dialogue tags cannot be used", and "it does not get faster"; the same points are central to the decision this time.
6. **What is gained: download and disk size, text encoder time, a path to iPad, and weight sharing with the helper.** Total generation time and peak memory for long videos are expected to change little (from P3 measurements).

## 2. Verified facts (2026-11-26)

### 2.1 Distributed artifacts (`Alissonerdx/Qwen3.5-9B-Minimax-H3`, revision `d47830a2`, last updated 2026-11-25, Apache-2.0)

Verified by reading only the safetensors headers (the weights were not downloaded).

| Item | v2 (current default) | v1 |
|---|---|---|
| Projection | `minimax_h3_qwen3.5_9b_projection_v2.safetensors`, 386,004,256 bytes, F32 | `…_projection_v1.safetensors`, 386,004,240 bytes |
| LoRA | `minimax_h3_qwen3.5_9b_lora_v2.safetensors`, 140,207,656 bytes, BF16, rank 32 | `…_lora_v1.safetensors`, 15,261,928 bytes, rank 16 |
| Where LoRA changes | **All linear layers of language layers 0–19, all 27 vision blocks, merger. 265 places** | Merger and some of language layers 12–19. 34 places (model card description) |
| Publisher's metric (cosine similarity with 32B) | text 0.9562, image 0.9021 | text 0.9507, image 0.8879 |
| Comparison in video | **Not published** (the projection metadata says `status: experimental; generation validation pending`) | 4 cases. Frame correlation 0.84 and 0.82 with 1 and 2 reference images, 0.39 and 0.48 with 3 and 4 |

- Files with no version in the name (`…_projection.safetensors`, `…_lora.safetensors`) are the same size as v2 and are copies for the old reference implementation.
- **Discrepancy with the provided research**: the research says "LoRA is the merger and layers 12–19", but that is v1. v2 changes almost the entire path used for encoding (the vision tower and the first 20 layers). Therefore, a configuration that generates text with LoRA attached differs greatly from the plain 9B in v2. **The reason for designing text generation without LoRA is stronger than it was for v1.**
- The body of the model card is still v1 (rank 16, 34 places, layers 12–19). The v2 numbers appear only in the notice at the top and in the metadata.
- `experimental/README.md` says another rank-32 prototype was worse than v1 in video comparisons (average PSNR 9.98 dB vs. 14.86 dB). It is a different file from v2, but it is an example that "higher feature similarity does not necessarily make better video". Both v1 and v2 are checked.
- Projection tensors: `W` [4096, 5120], `mean_in`, `std_in` [4096], `mean_out`, `std_out` [5120], `mlp.0.weight` [8192, 4096], `mlp.0.bias`, `mlp.2.weight` [5120, 8192], `mlp.2.bias`. Metadata `tap` = 20. **There is no `sink_out`** (ClipProj had one).
- LoRA has no `alpha`. The reference implementation treats a missing value as equal to the rank (scale 1).
- The training target (`target_model`) is "MiniMax-H3 Ref2VA INT8 encoder". The alignment method (`alignment`) is "text by character range, images on the same patch grid". Because the 9B and 32B use different tokenizers, the number of rows does not match that of 32B.

### 2.2 Reference implementation (`alisson-anjos/ComfyUI-Qwen3.5-H3`, GPL-3.0, `nodes.py`)

Read and verified the specification. **The code is not copied** (H3MacPi is MIT). The specification found is as follows.

- Formula: `z = (h − mean_in) / std_in`, `y = z @ W + MLP(z)` (the MLP is linear → GELU → linear), `rows = y * std_out + mean_out`. The projection is computed in F32.
- `h` is the output of the 20th layer (index 19), with no final normalization applied. It uses the same counting as P3's `tap` (`hidden_states[20]`), so **only the first 20 layers need to be run**.
- Input layout: no chat template. `<Picture i>: <|vision_start|>` image rows `<|vision_end|>` are arranged for each reference, followed by the prompt. Same shape as H3MacPi's Ref2VA/FL2VA layout (`src/model/h3_multimodal.c`).
- Images are passed without resizing (at the size determined on the H3 side). The row tags (`minimax_token_tags`) are 0 for the image range (including the boundary tokens before and after) and 1 elsewhere. Same as the engine's `h3_text_embedding.tags`.
- **Only image references are handled.** Audio references are skipped, and there is no video reference layout (`<Video n>: <x.x seconds>`…).
- LoRA is added to the weights at load time (`W += B @ A`). The strength can be varied from 0 to 2.

### 2.3 Qwen3.5-9B (`Qwen/Qwen3.5-9B`, revision `c2022362`, Apache-2.0)

Verified with `config.json`, the weight listing, and the transformers implementation (`modeling_qwen3_5.py`, Apache-2.0).

| Item | Qwen3.5-9B | H3's Qwen3-VL-32B (the form the engine reads) |
|---|---|---|
| Layers | 32. **A repetition of 3 Gated DeltaNet layers and 1 attention layer** | 64 (H3 uses the first 50) |
| Width / MLP | 4,096 / 12,288 (SiLU) | 5,120 / 25,600 |
| Vocabulary | 248,320 (no H3 tags) | 151,936 + 7 H3 tags |
| Attention layers | 16 heads × 256, KV 4 heads. `q_proj` outputs twice the width, and half is a gate multiplied into the output. RoPE only on 1/4 of each head (64 dimensions), θ = 10^7, sections [11, 11, 10] | 64 heads × 128, KV 8 heads. RoPE on the whole, θ = 5×10^6 |
| Gated DeltaNet layers | Keys 16 heads × 128, values 32 heads × 128. Causal convolution of width 4, a 128×128 state per head updated in F32 | None |
| Vision tower | 27 blocks, width 1,152, MLP 4,304, positions 48×48, output 4,096. **No deepstack** | 27 blocks, width 1,152, output 5,120. deepstack in 3 places |
| Weights | 19.31 GB in BF16 (including `lm_head` and MTP) | 17.0–18.2 GB in GGUF |

- Encoding uses about 5.8 billion parameters: the embeddings (1.02 billion), the first 20 layers (4.32 billion), and the vision tower (0.46 billion). That is 60% of the total (about 9.65 billion).
- The Gated DeltaNet update proceeds one token at a time in order. It becomes a recurrence of length-128 vectors, independent for each value head (32) and value dimension (128) (4,096 of them).

### 2.4 Available forms of the 9B weights

| Publisher | Format | Size | Can the engine read it now | At generation (compute with the weights resident) | Treatment |
|---|---|---|---|---|---|
| `unsloth/Qwen3.5-9B-GGUF` (`3885219b`, Apache-2.0)'s `Qwen3.5-9B-Q4_K_M.gguf` and `mmproj-BF16.gguf` | GGUF. Includes 32 layers and the output layer (`output.weight`). The vision tower is a separate file | 5.68 GB + 0.92 GB | Quantization is implemented. The Qwen3.5 name and order remapping (table in Appendix A.4) is not supported | Four types (Q4_K, Q5_K, Q6_K, Q8_0) are mixed. There is no kernel to compute them as-is. There is a proposal to convert to another form at load time | Sharing candidate (provisional first candidate) |
| Same `Qwen3.5-9B-Q8_0.gguf` | Same, 8-bit | 9.53 GB | Same as above | One type | Choice for those who prioritize quality |
| `mlx-community/Qwen3.5-9B-MLX-4bit` (`938d8919`) and `-8bit` | MLX quantization (per-group scale and bias). Includes the vision tower, `tokenizer.json`, and the template. Names are the same as the publisher's BF16 | 5.95 GB / 10.43 GB | Quantization is implemented | One type, and the formula is simple. It is exactly the form read by the referenced `mlx-swift-lm` | Sharing candidate. MLX-format weight files may be used (user's answer of 2026-11-27; what is not used is the MLX runtime). The quantization effect is not measured (not downloaded) |
| `Comfy-Org/Qwen3.5`'s `qwen3.5_9b_int8_convrot.safetensors` | ComfyUI int8 (ConvRot) | 9.75 GB | Quantization is implemented | Same method as the DiT int8 kernel. Whether it includes all 32 layers and the output layer is unconfirmed | Sharing candidate (large) |
| Same `qwen3.5_9b_w4a8_gptq.safetensors` | 4-bit (another method) | 7.34 GB | Cannot read | — | Not used |
| `Qwen/Qwen3.5-9B` | BF16 safetensors | 19.31 GB | Can read | No room in 24 GB while resident | Q0 reference computation and verification baseline |

- **How to choose.** Encoding expands each layer to BF16 and computes, so any format can be read with the same code. The differences are (1) how much the conditioning changes with quantization (measured in Q0), (2) whether it can be computed while resident during generation (§5.4), and (3) the size of the files placed and how they are handled from the user's perspective (the 32B is placed as GGUF).
- Verified by reading the GGUF header (the weights were not downloaded). `general.architecture` is `qwen35`, there are 427 tensors, and the types are F32 177, Q4_K 132, Q5_K 48, Q8_0 48, Q6_K 22. All are types the engine can read (`src/io/h3_quant.h`). IQ-family quantization (`IQ4_XS` etc.) cannot be read, so supported versions are restricted in the UI.
- The GGUF contains the tokenizer (`tokenizer.ggml.tokens` 248,320 entries, `merges`, chat template). It does not contain `tokenizer.json`. The engine currently reads `tokenizer.json`, so Q1 decides whether to add processing that reads from the GGUF contents or to place `Qwen/Qwen3.5-9B`'s `tokenizer.json` alongside.
- The Gated DeltaNet layer names are `blk.N.ssm_conv1d.weight` ([4, 8192], F32), `ssm_dt.bias`, `ssm_a`, `ssm_alpha`, `ssm_beta`, `ssm_norm`, `ssm_out`, `attn_qkv`, `attn_gate`. The attention layers are `attn_q` (outputs width 8,192), `attn_k`, `attn_v`, `attn_output`, and per-head normalization.
- **GGUF differs from the publisher's BF16 not only in names but also in values and order** (the weights were downloaded and compared. Appendix A.4). Normalization weights are values with 1 added, `ssm_a` is −exp(A_log), and the Gated DeltaNet value heads are arranged in a different order. LoRA is built in the publisher's order, so the order must be matched when adding it to GGUF. The vision tower GGUF is exactly the publisher's values (no quantization).
- The reference environment on the development machine (`~/H3MacPi-models/ph3-venv`) has transformers 5.23.0, which includes `qwen3_5`. Free disk is 71 GB.

### 2.5 The H3MacPi side (verified on this branch)

- The P3 path: `H3_TEXT_PROJECTION` and `H3_TEXT_PROJECTION_ENCODER` (diagnostic settings). It is limited to text only, matrix-only projections, and small models in the Qwen3-VL shape. Projections with `mlp.*` and projections without `sink_out` are rejected at load (`src/model/h3_text_projection.c`).
- The text encoder (`src/model/h3_text_encoder.c`) is fixed to the Qwen3-VL shape (vocabulary 151,936, head width 128, all layers are attention).
- The engine reads the weights one layer at a time, expands them to BF16, computes, and discards. There is no path that computes while quantized.
- The vision tower (`src/model/h3_vision_encoder.c`) reads its size from the weights. 27 blocks and width 1,152 are the same as 32B. It assumes deepstack is present.
- The tokenizer (`src/io/h3_tokenizer.m`) reads the vocabulary and merge rules from `tokenizer.json`.
- Model loading assumes that the video model folder contains the 32B text encoder (`FL2VA/text_encoder`). H3 Image shares the video model's one (`ImageTextEncoderSharing.swift`).
- The text encoder stage of the memory plan (`src/core/h3_plan.c`) is estimated with 32B values (fixed 4.8 GiB, etc.).

### 2.6 Reference implementation (`ml-explore/mlx-swift-lm`, commit `6759555f`, MIT)

The Qwen3.5 implementation exists in both a text-only version and a version with images. It is read as a reference, not embedded (user instruction of 2026-11-26).

| File | What to reference |
|---|---|
| `Libraries/MLXLLM/Models/Qwen35.swift` | The Gated DeltaNet layers (4 projections, width-4 convolution, key and query normalization, state update, gated normalization). Attention with output gate. Layer order. **The state held when advancing one token at a time** (the 3 rows just before the convolution, and the per-head state matrix. The state is F32). The output layer (`lm_head`. The default is not to share it with the embedding) |
| `Libraries/MLXVLM/Models/Qwen35.swift` | The vision tower, image preprocessing, 3-axis position IDs, and the layout of input with images |
| `Libraries/MLXLMCommon/` (generation loop, sampler, cache) | The generation procedure, temperature, top-p, repetition suppression, and stop conditions |
| `Libraries/MLXLMCommon/QwenReasoningProtocol.swift`, `Qwen35Checkpoint.swift` | Handling of thinking (`<think>`) and the mechanism for rewinding the state partway |
| `Tests/MLXLMTests/Qwen35*` | What is verified (agreement between one-token-at-a-time results and results from a single batch pass, etc.) |

- What was verified: the presence of the files, the license, and the Gated DeltaNet part of the text-only version. It is the same computation as the transformers implementation (the source of §2.3), and the placement of ε in key and query normalization is also the same.
- When code is copied and ported, the MIT copyright notice and permission text are written in `THIRD_PARTY_NOTICES.md` (§7).

## 3. What is gained and what is not yet known

Expectations from the P3 (4B + ClipProj) measurements. Values for the 9B have not been measured.

| Item | Expectation | Basis |
|---|---|---|
| Text-side files | 17.0–18.2 GB → around 7.1 GB (Q4_K_M 9B 5.68 GB + vision tower 0.92 GB + projection 0.39 GB + LoRA 0.14 GB) | §2.4. After the configuration without 32B (Q3) is possible |
| Text encoder time | Shorter (in P3, 6–10 s → 0.8–0.9 s). The 9B is larger than the 4B, so somewhere in between | Not measured |
| Memory of the text encoder stage | Lower (in P3, 4.75 → 1.6 GiB) | Not measured |
| Total generation time | Almost unchanged. In models with a short DiT such as pi-H3 and HyperFlow, it matters as a proportion | P3 §8 |
| Peak memory for long videos | Unchanged (the peak is the DiT) | P3 §8 |
| iPad | Advantageous (the files placed are smaller. The part used for encoding is about 4.2 GB with Q4_K_M) | Rough estimate from §2.3 and §2.4 |

What is not yet known (verified in Q0. Results are in Appendices A.2–A.4):

- **What the videos made with v2 look like.** The publisher's video comparison is for v1 only.
- **Whether dialogue (`<d>`…`</d>`) works.** The 9B vocabulary has no H3 tags, and they are split as ordinary characters. Training aligned by character range, so it may work, but there is no record of verification. It could not be used in P3. Since it is an H3 feature, it cannot be made the default if this does not work.
- **Japanese prompts.** The language column of the model card is English only. In P3, Japanese drifted from the instructions more than 32B (1 video).
- **The first row.** The 32B first row is a special row where attention concentrates, with a norm about 50 times that of the others (P3 §6). This projection has no `sink_out`. Measure whether the projection reproduces this row.
- **Three or more references, first/last images, RefMod, H3 Image, pi-H3, HyperFlow.** Each is examined separately.
- **How much the conditioning changes with 9B quantization (Q4_K_M, Q8_0).** The projection is trained on the BF16 9B.

## 4. H3MacPi implementation

### 4.1 Comparison of approaches

| Approach | Advantages | Disadvantages | Decision |
|---|---|---|---|
| A. Implement in the engine ourselves (C, Metal) | No new dependencies. The memory plan, per-layer loading, cache, and distribution procedure can be used as-is. The same code on iPad | Write the computation of new layers. Verification against the reference is needed | **Adopt** |
| B. Bring in an external runtime (MLX Swift, llama.cpp) | A Qwen3.5 implementation already exists | Another GPU runtime and memory owner is added to the main app, outside the memory plan. Extracting intermediate layers, input without a template, and passing images without resizing still have to be written. Dependencies increase for the signed DMG build | Do not adopt. Also not adopted on the helper side (user instruction of 2026-11-26) |
| C. Have the helper produce conditioning and pass it to the main app | Small changes to the main app | The helper is required for every generation. Cache of conditioning, records, and generation without going through the API cannot work | Do not adopt (a similar form is used for Q0 verification) |

Encoding is just "one pass through the first 20 layers" and does not need the machinery required for text generation. Most of it can be assembled from components the engine already has. What is needed for text generation is described separately in §5.4. The layer computation (Gated DeltaNet, gated attention) is written so that state can be passed in and received from outside, and the same functions are used for encoding and generation.

### 4.2 What to add to the engine

| Component | Content | What already exists |
|---|---|---|
| Qwen3.5 encoder (new `src/model/h3_qwen35_encoder.c`) | Read the shape from the weights and run the first `tap` layers. The layer type is determined by the weight name (`linear_attn.*` or `self_attn.*`). Do not add branches to the file for 32B | Per-layer loading and prefetch, RMSNorm, linear, SwiGLU |
| Gated DeltaNet layers | 4 projections (`in_proj_qkv`, `z`, `a`, `b`), width-4 causal convolution and SiLU, L2 normalization of keys and queries, state update, gated RMSNorm, `out_proj`. **The state update is F32** (the reference implementation also promotes to F32). First write it on the CPU (Accelerate) and match the reference, then make it a Metal kernel as 4,096 independent recurrences | Linear |
| Attention with output gate | Split the `q_proj` output into queries and a gate. Head width 256, RoPE only on 64 dimensions, θ = 10^7, sections [11, 11, 10]. Multiply the attention output by sigmoid(gate) | Per-head RMSNorm, causal GQA, RoPE (fixed to head width 128 and the whole range, so make width and range arguments) |
| Vision tower | Add the shape with output 4,096 and no deepstack. Remap the names of the GGUF `mmproj` | The 27-block, width-1,152 tower itself. Loading of the 32B `mmproj` |
| Projection | Read the form with `mlp.*` in addition to `W` (add linear → GELU → linear), and the form without `sink_out`. Determine the form from the file contents, not by guessing from the name. The matrix-only ClipProj stays as-is | `h3_text_projection.c` |
| LoRA | Add `B @ A` immediately after expanding a layer's weights to BF16. Strength defaults to 1. Layers not present in the LoRA file stay plain. The key shape differs from the DiT LoRA (`h3_lora.c`), so write a separate loader | Per-layer expansion |
| Tokenizer | Read the 9B vocabulary and merge rules (from inside the GGUF, or from a `tokenizer.json` placed alongside. §2.4). Do not add H3 tags. Read IDs such as `<|vision_start|>` from the weights side, not as constants | `h3_tokenizer.m` |
| Input layout | The layout with images is the same as the current Ref2VA/FL2VA. Position IDs (3 axes) are built the same way. Refuse video references and audio references (§4.4) | `h3_multimodal.c` |
| Weight loading | GGUF Qwen3.5 names (`blk.N.ssm_*`, `attn_qkv`, `attn_gate`), value remapping (normalization +1, `ssm_a`), value-head order, convolution weight axes, and the form where the vision tower is a separate file (table in Appendix A.4. After reading, restore the publisher's order before adding LoRA). Also read BF16 safetensors (the verification baseline) and ComfyUI int8 | GGUF quantization, llama.cpp name remapping (for 32B) |
| Cache key | Encoder folder, projection, LoRA (path, size, modification time), and LoRA strength | Keys added in P3 |
| Memory plan | Replace the text encoder stage values with measurements for the 9B | `h3_plan.c` |

For settings, extend the two from P3 and add one. All default to off, and if not specified, the behavior is not changed by a single byte from the current one.

| Setting | Content |
|---|---|
| `H3_TEXT_PROJECTION` | Projection file (also reads the forms used this time) |
| `H3_TEXT_PROJECTION_ENCODER` | Folder of the model that the projection was derived from (whether Qwen3-VL or Qwen3.5 is determined from the weights) |
| `H3_TEXT_PROJECTION_LORA` (new) | LoRA added to the encoder. If absent, projection only |

**Do not hard-code the approach (2026-11-27. Appendices A.5, A.6).** For the small encoder approach, besides projection + LoRA there is "last layer + matrix", and a matrix computed by ourselves is also expected to be added later. The engine makes the Qwen3.5 layer computation common and reads the following from the weights and settings. Do not write numbers for a specific model or approach into the code.

| What to read | From where | Example |
|---|---|---|
| Width, number of layers, layer type, number of heads, vision tower shape | Weight folder of the 9B, 2B, etc. (`config.json`, GGUF header) | 4,096 / 32 layers, 2,048 / 24 layers |
| Layers to extract (**not necessarily one. An arbitrary sequence of indices**) and whether to apply the final normalization | Metadata of the mapping file | Layer 20 / no normalization, last layer / normalization, layers 4–6 including layer 0 (embedding) |
| Type and content of the mapping | Mapping file | Standardize + matrix + MLP (projection), subtract mean + matrix (ridge). Later, separate matrices for text and images, multiple layers |
| LoRA | Add if present. Do not add if absent | Projection + LoRA only |
| Treatment of the first row | Metadata of the mapping file | Map it as-is with the matrix, write a fixed row (A.8 item 4) |
| Precision of the weights at fitting, version of the approach | Metadata of the mapping file. Put it in the generation record and the cache key | BF16, `platos_key_v3_streaming_ridge` |

**For a mapping that uses multiple layers, multiply and add per layer (2026-11-27. Appendix A.8).** Concatenating the outputs of multiple layers and multiplying by one matrix is the same computation as multiplying per-layer matrices and adding (`[X1 X2 …] W = X1 W1 + X2 W2 + …`. Subtracting the mean is also per layer). Each time the engine passes an extraction layer, it multiplies that layer's output by the matrix and adds into a single row-count × 5,120 sheet. It does not accumulate layer outputs. The matrix file is kept split per layer (a file distributed in concatenated form is split at read time). The addition is one multiplication of "row count × width × 5,120" per layer, small compared with the layer computation itself (time is measured in Q1).

### 4.3 What to add to the app (Q3)

- **Model configuration**: Make the text and image encoders registerable separately from the video model (the 9B folder and the H3 projection/LoRA pair). Make the video model loadable even without the 32B text encoder. This is the part P3 called "remaining work", and the space saving is realized here for the first time.
- **Import and download**: Place the 9B in the distributed form without truncation (§5.2). Fetch the projection and LoRA with the revision and SHA-256 fixed.
- **UI**: Add a "Text and image encoder" choice in settings. "Standard (Qwen3-VL-32B)" and "Lightweight (Qwen3.5-9B, experimental)". For conditions that cannot be used (§4.4), show the reason at the time of selection.
- **Generation record**: Keep the encoder type, the 9B revision and quantization, the projection and LoRA versions and SHA-256, and the LoRA strength. Because even with the same seed, results change if the encoder differs.
- **API**: Add encoder fields to `POST /api/generate` and `GET /api/status`. When omitted, it is the same as now (32B).
- **H3 Image**: Since it shares the video model's text encoder, it cannot be used in a configuration with only the lightweight encoder. Until evaluation is complete, indicate that the 32B is required.
- Adding UI strings requires localization checks and additions to `THIRD_PARTY_NOTICES.md` (Qwen3.5-9B, projection, and LoRA).

### 4.4 Conditions to refuse (first version)

Show the reason and do not start generation.

| Condition | Reason |
|---|---|
| Video references (Ref2VA's `<Video n>`) | The reference implementation does not handle them, and they are not in training |
| Audio references (`<Audio n>`) | Same as above. Decide after comparing with 32B in Q0 |
| The projection width differs from the encoder width, `tap` is greater than or equal to the encoder's number of layers, or `tap` is absent | Same as P3 |
| The 9B folder lacks the first `tap` layers or the vision tower | Cannot read |

Unlike P3, dialogue tags are not refused from the start. If Q0 shows they do not work, add them to the refusal conditions.

**Q0 result (Appendix A.4): dialogue is not refused. However, the 9B misreads kanji in Japanese dialogue** (the line meaning "It's hot, be careful" is read as "hei kara, kiwakete ne". If written in kana, it speaks correctly. The 32B speaks correctly with kanji). Candidate treatments when using the 9B (undecided. The user chooses):

| Option | Content | Pros and cons |
|---|---|---|
| A. Just inform | When the 9B is selected and `<d>[Japanese]` dialogue contains kanji, show "It will speak correctly if written in kana" in the UI. Do not stop generation | Little work. The user decides the reading, so it is not wrong. The effort remains with the user |
| B. The app expands it | Expand kanji in dialogue into kana using the OS Japanese analysis (`CFStringTokenizer` readings) before passing to the encoder. Show the expanded result in the UI so it can be corrected. Keep both the original and expanded text in the record | No effort. No external runtime needed. Misreadings (personal names, words with multiple readings for the same character) can occur, so it must be shown and correctable |
| C. Expand on the prompt side | When H3 Prompt Studio writes dialogue, write it in kana for the 9B (`PROMPT_PLAN.md` §9.5) | Only affects helper users. Combine with A or B |

The target is only inside dialogue (`<d>`…`</d>`). Japanese outside dialogue (scene description) is not expanded, because in Q0 the 9B matched the instructions better.

## 5. Design for using the same weights as the helper

The helper's screens and features are not implemented. What is handled here is (1) keeping things in a form that will not cause trouble later on the main app side, and (2) preparing the components the helper uses for text generation in the same code as the encoder, in-house (§5.4).

### 5.1 Division of roles

```text
                    Qwen3.5-9B folder (in the distributed form, including 32 layers and the output layer)
                          |                                   |
            Encoding (main app generation)          Text generation (used by the helper)
            First 20 layers and the vision tower    All 32 layers and the output layer, vision tower
            + LoRA (added at expansion)             No LoRA
            + projection 4096 → 5120                Chat template, state cache, sampler
            → conditioning to the DiT               → expanded prompt
            Read one layer at a time and discard    Keep the weights resident, advance one token at a time
                          \                                   /
                  The same in-house code (engine. C, Metal. Neither MLX nor llama.cpp)
```

- One weight file and one layer computation code. The differences are the number of layers passed, the presence of LoRA and projection, and how the weights are held (read and discard, or resident).
- The provided research framed the task as "dynamically switching LoRA on one runtime". In this division, the switching itself does not occur. Encoding always adds LoRA, and text generation never adds it. The weights themselves are not rewritten.
- Encoding does not compute while quantized, so the concern in the research that "repeated merging and unmerging accumulates quantization error" does not arise.

### 5.2 What the main app must preserve

1. **Do not modify the 9B weights.** Do not merge LoRA. Do not drop layers 21 and above, the final normalization, or `lm_head` (the 32B import is truncated to 50 layers, but the 9B is not truncated). This way, text can be generated from the same folder. A smaller encode-only version (about 4.2 GB at 4 bits) is a separate choice for those who do not use the helper and for iPad.
2. **Place files as distributed, and do not rename them.** Read the tokenizer and chat template from those included in the release (inside the file for GGUF, alongside for the MLX version or BF16). The format is decided from the candidates in §2.4.
3. **Place H3 weights in a separate folder.** Do not put the projection and LoRA in the 9B folder. Replacing the 9B or switching the projection between v1 and v2 does not touch the other.
4. **Place a manifest describing the contents.** In the 9B folder, place a JSON with the publisher, revision, format, quantization, size and SHA-256 of each file, and license (the same idea as H3 Image's `H3IMAGE_TEXT_ENCODER.json`). The helper uses the manifest to check "is this the same model I expect?". If the helper fetched the same release first, the main app can import it when the manifests match.
5. **Tell the location via API.** Include the location and manifest of registered encoders in `GET /api/capabilities` from `PROMPT_PLAN.md` §10 (or `GET /api/text-encoders`). The helper only reads, never writes. While the API is absent, ask the user to choose the folder.
6. **Do not assume concurrent use.** Sharing files does not share memory. Loading the 9B for text generation is expected to use 6–7 GB at 4 bits and about 10 GB at int8 (not measured). On an M5 with 24 GB, the DiT is resident at about 18 GiB, so it cannot be loaded at the same time as video generation. The mechanism for ordering (finish generation and unload the weights before requesting video, GPU reservation) remains as in `PROMPT_PLAN.md` §9.2 and §10, and is not solved in this plan.

### 5.3 Implications for the helper side (reflected in `PROMPT_PLAN.md`. 2026-11-26)

Written in `PROMPT_PLAN.md` §9.1, §9.3, §9.5 and Appendix A.6. The main points are as follows.

- The local LLM of the distributed version (H6) is "the Qwen3.5-9B shared with the main app, run by the same in-house code as the main app's engine". The llama.cpp and MLX workers are not adopted. Since the 9B can read images, it can also be used for expansion that looks at reference images and for H7's "reading the final frame".
- The types of additions are the same as §9.3 (the proposal to run all layers of the 32B inside the engine) (state cache, resident computation, sampler, loading all layers). The differences are that the counterpart is the smaller 9B and that the components are shared with the encoder implementation.
- There are three ways for the helper to use this code: (a) embed the engine library in the helper, (b) launch a small executable built from the same code only when needed, (c) ask the main app's API. (b) fits the "worker that runs only when needed" of `PROMPT_PLAN.md` §9.2. H6 decides.
- Whether the 9B can stably write Context-IR is unconfirmed (ibid. §13). Evaluate with the plain 9B. Even before in-house generation is available, it can be checked by having the reference environment (transformers) write with the same weights.
- **This plan assumes Q0 passes.** If it does not, the main app will not place the 9B, and the sharing benefits (same download, same code) become small. In that case, decide anew whether to implement the 9B in-house solely for text generation.

### 5.4 What is needed for text generation (in-house. Q5, Q6)

If the encoder (§4.2) is done, the layer computation, vision tower, tokenizer, and weight loading can be shared. The additions are as follows.

| Component | Content | Reference (§2.6) |
|---|---|---|
| Remaining layers and output | Layers 21–32, the final normalization, the output layer (4,096 → 248,320). Compute only the last row of the output | `Qwen35TextModel` |
| State for advancing one token at a time | Gated DeltaNet layers (24 layers): the 3 rows just before the convolution (width 8,192) and the state matrix (32 heads × 128 × 128, F32. 2 MB per layer). Attention layers (8 layers): key and value caches. Pass the prompt in one batch, then advance one token at a time | `Qwen35GatedDeltaNet.forward`, `MambaCache`, `KVCache` |
| Computation with weights resident | The current engine reads layers, expands them to BF16, computes, and discards. Generation passes through all layers for every token, so keep them resident. BF16 would be about 18 GB, so compute while quantized. Candidates are to use the DiT int8 kernel (read an int8 release, or convert to int8 at load time), or to write a kernel that multiplies 4-bit weights while dequantizing on the fly. **This is the largest task, and it ties into the choice of format (§2.4)** | MLX quantized matrix multiplication (formula only) |
| Sampler | Greedy, temperature, top-p, top-k, repetition suppression, seed. Stop conditions (end token, length) | `MLXLMCommon` |
| Chat template | The distributed template is written in Jinja. Do not embed an interpreter; build only the forms the helper uses (system, user, image, thinking on/off) in code, and verify in tests that it matches strings produced by the distributed template | `QwenReasoningProtocol` |
| Thinking and structured output | Separate the thinking (`<think>`…`</think>`) part from the result. `PROMPT_PLAN.md` assumes validation of structured JSON, so first "let it write, validate, and rewrite if it fails". Constrain word choice by grammar only after it is found necessary | — |
| Input with images | The same vision tower and position IDs as encoding. Only the placement within the template differs | `MLXVLM/Models/Qwen35.swift` |
| Cancellation and release | Stop midway, unload the weights when finished. Add a "text generation" stage to the memory plan | Existing cancellation and memory plan |
| Entry point | A library function (pass a prompt and images, receive tokens in order) and a CLI for tests. Do not expose it in the main app's UI or API | — |

- The speed guideline is not measured. One expansion by the helper is a few hundred tokens, so first set "one case within 1 minute" as the passing line and revise it based on measurements.
- Verification compares the output token sequence and the last row's values with transformers' BF16 9B under the same input and greedy decoding. For quantized weights, compare with a reference that reads the same weights (the values restored with `gguf` for GGUF, `mlx-lm` for the MLX version).

## 6. Stages and completion criteria (branches are qwen35-qN)

Dates are not fixed. Proceed by completion criteria.

| Stage | Content | Completion criteria |
|---|---|---|
| Q0 | **Go/no-go decision.** Create the 9B + LoRA + projection conditioning with a PyTorch reference computation (written by ourselves from the published specification. `tools/qwen35_phase0/`). Add only a diagnostic setting to the engine that "reads conditioning from a file". Comparison with 32B conditioning (per-row cosine similarity, norms, first row) and video generation. v1 and v2, with and without LoRA, BF16, Q8_0, Q4_K_M | Produce the cases in the table below and have a person watch them with sound. Write whether to proceed, proceed with conditions, or stop |
| Q1 | **Engine, text only.** Gated DeltaNet, gated attention, the new projection forms, LoRA, tokenizer, GGUF Qwen3.5 loading. Three settings | Difference from the reference at the same level as P3 (median per-row relative difference below 1%, cosine similarity 0.999 or above). The conditioning of 32B and P-H3-Image without settings matches byte-for-byte before and after the change. `make test` passes |
| Q2 | **Engine, with images.** Vision tower, the image part of LoRA, first/last images, Ref2VA images, RefMod. Refusal conditions | Verification against the reference (1–4 images). Measure memory and time. Replace the memory plan values |
| Q3 | **App.** Configuration without 32B, registration, import, download, UI, records, API, manifest, localization | In an environment without 32B, generate video with only the lightweight encoder. The encoder conditioning can be understood from the record. Existing model behavior does not change |
| Q4 | **Broaden evaluation and decide treatment.** pi-H3 (2 and 4 steps), HyperFlow, H3 Image, 3 or more references, Japanese, dialogue | Decide whether to remove the "experimental" label or limit the scope. Decide the treatment of the encode-only small version and iPad |
| Q5 | **Text generation, text only (in-house).** All 32 layers and the output layer, state for one-token-at-a-time advancement, computation with weights resident, sampler, template, test CLI (§5.4) | With the same input and greedy decoding as the reference, the token sequence matches. Results from one-token-at-a-time advancement agree with results from a single batch pass. Measure speed and memory. Video generation without settings matches byte-for-byte before and after the change |
| Q6 | **Generation with images and handoff to the helper.** Input with images, handling of thinking, cancellation and release, return location and manifest via API. Align with H4 and H6 of `PROMPT_PLAN.md` | A test tool can read the 9B from the location obtained via API, write 20 Context-IR cases, and run format validation. The helper's UI is not built |

Cases to create in Q0 (all are compared with 32B at the same seed. Standard H3 is 20 steps):

| Case | What to look at |
|---|---|
| 3 English T2V (short, scene, long) | Whether it follows the instructions. Same prompts as P3, so it can be compared with the 4B |
| 2 Japanese T2V | Whether it drifts from the instructions |
| 2 with dialogue (English, Japanese. `<d>[Japanese] …</d>`) | Content of the speech and lip movement |
| 1 with the first image, 1 with first and last | Image reproduction and motion |
| Ref2VA images 1, 2, 3, 4 | Identity of the people. Whether it breaks down with 3 or more |
| pi-H3 4 steps and HyperFlow 6 steps (the app default. Changed from the original 4), 3 each | How few-step models react to differences in conditioning |
| 3 from v2 also with v1, without LoRA, and with the Q4_K_M 9B | The effect of version and quantization |

- The reference computation loads only the first 20 layers and the vision tower (about 11.6 GB in BF16). F32 does not fit in 24 GB.
- Q0 requires downloading the 9B BF16 (19.31 GB) and the projection and LoRA (about 0.93 GB for v1 and v2). At the stage of examining the quantization effect, add GGUF Q4_K_M (5.68 GB), `mmproj-BF16.gguf` (0.92 GB), and Q8_0 (9.53 GB) if needed. The location is `~/H3MacPi-models/qwen35/`.
- Perform generation when not competing for the GPU with other measurements. Before starting, check broadly for running processes.

**Guideline for stopping or limiting scope in Q0**: If any of the following applies—dialogue does not work, Japanese is clearly worse than 32B, or people cannot be preserved with up to 2 references—do not make it the default; keep it as an experimental option with a limited scope, or stop. The publisher continues training (v2 and intermediate versions were added by 2026-11-25), so even if stopping, keep the diagnostic setting that reads conditioning from a file and the reference computation so that new versions can be measured again.

## 7. Licenses

| Target | License | Treatment |
|---|---|---|
| Qwen3.5-9B and its quantized versions (unsloth GGUF, mlx-community, Comfy-Org) | Apache-2.0 (for quantized versions, check each publisher's notice when choosing) | Not bundled. The user obtains it. Write it in `THIRD_PARTY_NOTICES.md` |
| Projection and LoRA (Alissonerdx) | Apache-2.0 | Same as above |
| ComfyUI-Qwen3.5-H3 code | GPL-3.0 | **Do not copy.** Use only the specification (formulas, input layout, tags) and write it ourselves. The same for the reference computation tools |
| transformers' Qwen3.5 implementation | Apache-2.0 | Used to confirm the computation content |
| `mlx-swift-lm` (Qwen3.5 implementation) | MIT | Not embedded. Read as a reference. If any code is copied and ported, write the copyright notice and permission text in `THIRD_PARTY_NOTICES.md` |
| llama.cpp | MIT | Not used (neither in the main app nor the helper) |
| MiniMax H3 itself | MiniMax H3 Community License | Unchanged |

## 8. Risks

| Risk | Mitigation |
|---|---|
| The release is "experimental", and video validation is not published | Do Q0 first. Measure both v1 and v2 |
| The publisher updates quickly, and the projection and LoRA forms change | Fix the revision and SHA-256. Determine the form from the file contents and refuse unknown forms |
| Pictures differ from 32B, and past seeds cannot be reproduced | Keep 32B as the default. Keep the encoder in the generation record |
| Quality drops with dialogue, Japanese, or many references | Refusal conditions and the "experimental" label. Decide treatment in Q4 |
| Gated DeltaNet computation error (the state breaks down in BF16) | The state update is F32. Build tools that can verify against the reference layer by layer |
| Misreading GGUF weights (Qwen3.5 names, convolution axes, head order) | Verify against the BF16 release by the difference in per-layer conditioning |
| There are many quantized types of distributed GGUF, including unreadable types (IQ family) | Determine readable types from the weight header and refuse unreadable files with a reason |
| Text generation and video generation load the 9B and DiT at the same time | Not solved in this plan (§5.2 item 6). GPU reservation in `PROMPT_PLAN.md` §10 |
| Text generation is a new kind of processing for the engine and is a large task (quantized computation while resident, state, sampler). Speed may be insufficient | Finish the encoder (Q1–Q4) first, and start generation at Q5. Write the layer computation so state can be passed in and out from the start. At the beginning of Q5, estimate speed with a kernel for one layer |
| Misreading the template or the handling of thinking, so the plain 9B's ability does not show | Test agreement with strings produced by the distributed template. Compare output with the reference (transformers) under the same input |

## 9. Out of scope

- Implementation of the helper app (UI, plan editing, requests to the main app). The text generation components (§5.4) are included in Q5 and Q6 of this plan.
- Embedding an external runtime (MLX, llama.cpp, Ollama).
- Abolishing the 32B text encoder. The standard remains 32B.
- Training the projection or LoRA ourselves.
- Support for video and audio references (until the publisher supports them).

## Appendix A. History

### A.0 2026-11-26 Creation of the plan and the user's decisions

- Created the plan and asked the user three points. The answers were as follows.
  1. **Do not make the shared format the MLX version.** In response, the shared format was made GGUF, and the first candidate for the helper's runtime was made llama.cpp (§1 items 2 and 3, §2.4, §5). Choosing GGUF and llama.cpp was the plan's own proposal, for three reasons: "it is a quantization the engine can read now", "the 32B is also placed as GGUF", and "`PROMPT_PLAN.md` lists llama.cpp as a candidate for the distributed version's worker". ComfyUI int8 was kept as a format only the engine can read.
  2. **Reflect it in `PROMPT_PLAN.md` as well.** Added §9.5 and Appendix A.6.
  3. **Proceed to Q0.** Created branch qwen35-q0.
- **Correction by the user the same day.** "Do not make it the MLX version" meant "implement it ourselves while referring to the `mlx-swift-lm` implementation", and the helper was not to be based on llama.cpp either. The reading of item 1 above (GGUF and llama.cpp) was wrong. In response, the policy was corrected to implement text generation in-house as well (§1 items 2 and 3, §2.4, §2.6, §5, §6 Q5 and Q6, §7–§9). Confirmed that `mlx-swift-lm` (commit `6759555f`, MIT) has Qwen3.5 implementations in both a text-only version and a version with images.
- **Remaining confirmation.** The format of the shared weights (§2.4). Since there is no longer a need to match an external runtime, GGUF, MLX quantization, and int8 are all readable by the engine. Decide by comparison with the Q0 quantization measurement.

### A.1 2026-11-26 Q0 preparation

- **Location.** The code was placed in the worktree `~/H3MacPi-models/qwen35/src` (branch qwen35-q0). The base is origin/main (v0.12.3). prompt-p0 is on top of v0.11.0 and lacks pi-H3, so the branch was not cut from it. The changes to this plan and `PROMPT_PLAN.md` are in the prompt-p0 worktree (uncommitted).
- **What was obtained** (`~/H3MacPi-models/qwen35/`): `Qwen/Qwen3.5-9B` (`c2022362`, BF16) and the projection/LoRA v1 and v2 (`d47830a2`). GGUF was not obtained (needed at the stage of examining the quantization effect. §6).
- **Diagnostic settings added to the engine** (`src/core/h3_text_rows.c`. Default off):
  - `H3_TEXT_INPUT_DUMP=<folder>`: Write out what is passed to the text encoder (prompt, pixels passed to the vision tower) and the conditioning produced by 32B.
  - `H3_TEXT_ROWS_FILE=<file>`: Read conditioning from a file and do not run the text encoder or vision tower.
  - For both, references are images only (video references are refused).
  - **What was verified**: Writing out 32B conditioning and reading it back as-is to generate produced frames identical byte-for-byte with normal generation (one text-only case and one with 2 reference images. 672×384, 9 frames, 2 steps).
- **Reference computation** (`tools/qwen35_phase0/encode.py`): Written from the published specification (§2.2. The ComfyUI node code was not used). Assemble only the first 20 layers. The image splitting matched the result of the image preprocessing included with the model (difference 0). A sequence tokenizing labels, images, and prompt separately was the same as tokenizing one string.
- **Cases** (`tools/qwen35_phase0/cases.json`, 13 cases. 672×384, 20 steps, 5–6 s): English 3, Japanese 2, dialogue 2 (English, Japanese), first image 1, first and last 1, reference images 1, 2, 3, 4. The 3 English and 1 Japanese cases use the same prompts and seeds as P3. The reference images used images and video frames made in earlier verification.
- 32B row sizes: the norm of the first row is about 16,000, and the median of the other text rows is about 280 (the case with 2 reference images). Same as the "first row is about 50 times" seen in P3.

### A.2 2026-11-26 Q0: Comparison of 9B conditioning with 32B conditioning (before generation)

For 13 cases, computed conditioning with the 9B (BF16) and compared it with 32B conditioning (this Mac's GGUF, Q4_K_M). The downloaded weights matched the publisher's SHA-256. The reference computation loaded only the first 20 layers, with peak memory 21.9 GB, and took about 1 minute for 13 cases.

| What was examined | v2 (projection + LoRA) | v1 (projection + LoRA) | v2 projection only (no LoRA) |
|---|---|---|---|
| Cosine similarity of the first row | 0.9999–1.0 | −0.70–0.92 | 0.97–0.99 |
| Norm of the first row (32B is 15,200–17,200) | 12,000–15,500 | 200–530 | 780–1,320 |
| Text rows (per row, median. Long English e3, Japanese dialogue d2) | 0.957, 0.957 | 0.931, 0.923 | 0.902, 0.892 |
| Text rows (short English e1: 9 rows, e2: 23 rows) | 0.795, 0.886 | 0.736, 0.833 | 0.758, 0.843 |
| Image rows (median per image, 9 images) | 0.867–0.903 | 0.840–0.866 | 0.778–0.810 |
| Image rows of the 3rd and 4th references (teapot, bicycle) | 0.867, 0.873 | 0.840, 0.842 | 0.788, 0.791 |

- **v2 reproduces the first row.** The 32B first row is a special row with about 50 times the norm of the other rows, and ClipProj replaced it with a separate value (`sink_out`). v2's projection and LoRA produce a row close in both direction and norm without replacement (the answer to the "first row" question in §3). **v1 does not reproduce it** (the norm is 1/30–1/70, and the direction also differs). With v2, removing LoRA makes the direction match but the norm 1/10 or less.
- The image rows of v2 are almost the same as the publisher's value (0.9021). Text matches the publisher's value (0.9562) for long prompts and is lower for short prompts.
- English text and one case with Japanese dialogue (d2) had the same number of tokens in the 9B and 32B (per-row comparison was possible only in this case). The two short Japanese cases and one English dialogue case had different counts (26 vs. 29, 14 vs. 15, 147 vs. 144). Even when the counts are the same, the boundaries were not verified to be the same.
- The `<Picture 1>: ` label rows (5 rows) are around 0.80, lower than the other text rows.
- So far this is feature closeness, not video quality (as noted in §2.1). Generation results are in A.3.

### A.3 2026-11-26–27 Q0: Generation and verdict

672×384, 20 steps, same seed. Outputs are `~/H3MacPi-models/qwen35/q0/<case>/32b.mp4` and `v2.mp4`, and frame sheets are `q0/sheets/<case>.png`. **The audio was not listened to** (only frames and volume were examined). The content of the dialogue and lip movement are judged by a person watching with sound.

| Case | 32B | 9B (v2) | What was seen |
|---|---|---|---|
| e3 long English (pottery) | 618 s | 623 s | Both as instructed: potter, blue apron, light from the left window, green, white, and red vessels on the shelf in that order from the left, black cat. Composition differs, content is at the same level |
| d2 Japanese dialogue (miso soup, 141 frames) | 754 s | 747 s | Both: ladle from the pot into a bowl, turn toward the viewer and speak. Clothes and kitchen also as instructed. Average volume −34.5 dB and −33.6 dB |
| r2 2 references (fisherman and grandmother) | 708 s | 702 s | Both: the two hand tea to each other on a bench at the harbor and smile. The fisherman is close to the reference in both. For the grandmother's clothes, the reference is a beige cardigan; the 9B is beige, the 32B became dark red. Average volume −29.3 dB and −29.5 dB |
| d1 English dialogue (cafe) | 637 s | 618 s | Both: a clerk with short black hair and a green apron slides a paper cup toward the viewer and looks up to speak. Almost the same picture. Average volume −19.2 dB and −19.6 dB |
| e1 short English (cat and yarn ball, 9 tokens) | 628 s | 609 s | Both: the cat puts its nose to the ball. The 32B has a blue-green yarn ball, the 9B looks like a brown ball with string wound around it. The case with the lowest text-row similarity (A.2), and the largest difference |
| j1 Japanese short sentence (following a woman with a red umbrella from behind) | 617 s | 611 s | The case with the largest difference. The 9B follows a woman with a red umbrella walking down a wet alley from behind (as instructed). The 32B shoots a woman with a red Japanese umbrella from the front, and she is speaking (it is not "following from behind"). Average volume −36.5 dB and −44.2 dB |
| r3 3 references (fisherman, grandmother, teapot) | 758 s | 748 s | Both: at a blue table in a garden, pour tea from a yellow teapot into a white bowl held by the fisherman. The teapot, the "OPEN" sign in the reference, the fisherman's hat and face, and the grandmother's beige clothes appear in both. The 32B shows the grandmother's upper body, the 9B only her arms and hands. Average volume −38.6 dB and −47.7 dB |
| f1 first image (Shiba Inu on a sandy beach) | 678 s | 666 s | Almost the same picture. The dog runs across the beach toward the sea. The dog's size in the latter half differs slightly. Average volume −46.5 dB and −40.6 dB |
| f2 first and last images (night intersection, red umbrella) | 727 s | 718 s | Almost the same picture. A woman with her back turned looks back. Indistinguishable in the frames. Average volume −20.8 dB and −21.3 dB |
| j2 Japanese short sentence (following a Shiba Inu on a sandy beach from a low position) | 623 s | 609 s | The 9B follows a Shiba Inu running on the beach from the side (as instructed). **The 32B drifted from the instruction**: in a Japanese-style room, a man in a suit and a Shiba Inu stand side by side. Average volume −20.7 dB and −10.9 dB |
| r4 4 references (fisherman, grandmother, teapot, bicycle) | 801 s | 794 s | Almost the same picture. Beside a white brick wall, the fisherman pushes a red bicycle and the grandmother holds a yellow teapot, walking toward the viewer and speaking. All four references appear in both. Average volume −26.7 dB and −26.6 dB |
| r1 1 reference (fisherman) | 663 s | 657 s | Both: the fisherman mends a net on a pier in the morning sun, looks up and smiles. Composition differs. Face and hat are close to the reference in both. Average volume −23.5 dB and −34.0 dB |
| e2 short English (sailboat at sunset) | 616 s | 617 s | Both: a sailboat moves across a bay at sunset, seagulls fly. The boat's shape and composition differ. Average volume −48.7 dB and −48.3 dB |

- Generation time does not change (differences of a few seconds). As seen in P3, most of the time is in the DiT.
- Of the 13 cases, none of the 9B (v2) drifted from the instructions. The "different picture, drifting from the instructions" seen in P3 (4B + ClipProj) did not occur.
- It was the 32B side that drifted, in the two Japanese short sentences (j1 in orientation and motion, j2 in the entire scene). Both are a single seed, so verify with different seeds (see "Different seeds" below).
- Cases constrained by images (first image, first and last images, references) produce almost the same picture. Text-only cases differ about as much as different seeds. Shorter text produces larger differences (e1, j1, j2).
- Average volume agrees for cases with dialogue and music (d1, d2, r2, r4, f2), while cases with only ambient sound (j1, j2, r1, r3, f1) show differences of 6 to 10 dB in both directions. The content of the audio was not listened to.

**Variant comparison** (e3, d2, r2. Images are `q0/sheets/<case>_variants.png`, from top: 32B, v2, v2 without LoRA, v1):

| Case | v2 (projection v2 + LoRA v2) | v2 without LoRA | v1 (projection v1 + LoRA v1) |
|---|---|---|---|
| e3 long English | As instructed | As instructed (one more shelf level) | As instructed |
| d2 Japanese dialogue | Same flow as 32B (ladle, turn toward the viewer, speak) | **Does not turn toward the viewer**. Leans toward the bowl, and the face is cut off from the frame | **Does not turn toward the viewer**. Likewise leans toward the bowl |
| r2 2 references | Both people close to the reference | The two swap positions, the fisherman is seen from behind, and the grandmother's clothes are dark green. Drifts from the reference | Same level as v2 |

- Generation time does not change across variants (613–749 s, a few seconds' difference from v2).
- Use v2 (both projection and LoRA). Removing LoRA degrades the flow of the dialogue scene and reference reproduction, and v1 degrades the flow of the dialogue scene. The same direction as the feature comparison in A.2 (only v2 reproduces the first row).

**Different seeds** (seed 101, two short-text cases. Images are `q0/sheets/<case>_s101.png`):

| Case | 32B | 9B (v2) |
|---|---|---|
| j1 Japanese short sentence (following a woman with a red umbrella from behind) | Becomes anime-style, shows the red umbrella large from behind. The alley is barely visible | Live action, follows a woman with a red umbrella walking down a wet alley from behind (as instructed) |
| e1 short English (cat and yarn ball) | The cat puts its nose to a blue-green yarn ball | The cat puts its nose to a small navy yarn ball. Same level |

- For j1, with both seeds, the 9B follows the instructions and the 32B either drifts from them or changes style. Together with j2, for Japanese short sentences the 9B matches the instructions better (3 of 3. The 32B is 0–1 of 3). The reason was not investigated.

**Few steps** (e3, d2, r2. Images are `q0/sheets/<case>_few.png`, from top: pi-H3 32B/9B, HyperFlow 32B/9B):

| Case | pi-H3 4 steps (32B / 9B v2) | HyperFlow H3 Flash int8 6 steps, SSD streaming (32B / 9B v2) |
|---|---|---|
| e3 long English | 137 s / 124 s. Almost the same picture. Both as instructed | 296 s / 292 s. Similar picture. Both as instructed |
| d2 Japanese dialogue | 157 s / 150 s. The 32B turns toward the viewer and speaks. **The 9B does not turn toward the viewer, leans toward the bowl, and the face is cut off** (the same failure as v1/no LoRA at 20 steps) | 358 s / 349 s. Both ladle, turn toward the viewer, and speak |
| r2 2 references | 153 s / 146 s. Both have the two people close to the reference (the grandmother's beige clothes and apron also appear). The left-right arrangement is reversed | 346 s / 338 s. In both, the fisherman is seen from behind, and the grandmother's clothes differ from the reference. Reference reproduction is weak at the same level |

- Few-step distillation (pi-H3, HyperFlow) does not break down with 9B conditioning. Picture quality and time are the same as 32B.
- The concern is one pi-H3 d2 video (does not turn toward the viewer). Added dialogue cases with pi-H3 to verify (images are `q0/sheets/d1_pi.png`, `d2_pi_seeds.png`):

| Case | 32B | 9B (v2) |
|---|---|---|
| d1 English dialogue, pi-H3 4 steps | 135 s. Slides a paper cup and looks up smiling | 126 s. Same flow. Almost the same picture |
| d2 Japanese dialogue, pi-H3 4 steps, seed 101 | 160 s. Ladles, turns toward the viewer, and speaks | 152 s. Same flow |
| d2 same, seed 102 | 158 s. Same flow | 151 s. Same flow |

- In pi-H3 d2, "does not turn toward the viewer" occurred in 1 of 3 seeds for the 9B and 0 of 3 for the 32B. The number is small and the difference cannot be called significant, but it is the only sign of 9B conditioning being weaker than 32B, so examine pi-H3 dialogue more in Q4.

**Number of videos made**: 36 at 20 steps (13 cases × 2, 6 variants, 4 different seeds), 12 pi-H3, and 6 HyperFlow, 54 in total. No failures.

**Videos for a person to watch with sound** (`q0/review/`. A title follows, then clips. Made with `tools/qwen35_phase0/reel.py`):

| File | Content |
|---|---|
| `dialogue_20steps.mp4` (28 s) | English and Japanese dialogue, 32B and 9B, 20 steps |
| `dialogue_fewstep.mp4` (58 s) | pi-H3 dialogue (including the one that did not turn toward the viewer) and HyperFlow |
| `others_20steps.mp4` (67 s) | Two Japanese short sentences, 2 and 4 references, first and last images |

**Verdict (from frames and volume. The audio was not listened to): Proceed. However, provisional until the following two points are done.**

Against the "guideline for stopping or limiting scope" in §6:

| Guideline | Result |
|---|---|
| Dialogue does not work | It appears to work. Both dialogue cases follow the same scene flow as 32B, have frames with open mouths, and have average volume matching 32B (at 20 steps, −19.6 / −19.2 dB, −33.6 / −34.5 dB). **The content of the speech and lip sync are unconfirmed because the audio was not listened to** |
| Japanese is clearly worse than 32B | Not worse. In the three Japanese short sentences, the 9B matched the instructions better. Japanese dialogue follows the same flow as 32B |
| People cannot be preserved with up to 2 references | They can. With any of 1–4 references, people and objects appear at the same level as 32B |

- **Two remaining points.** (1) The user watches the dialogue videos with sound (`dialogue_20steps.mp4` above). If the speech differs from the instructed sentence or does not match the lips, lower the verdict to "conditional" (add dialogue to the refusal conditions). (2) The quantization effect. The 9B so far is BF16 and has not been measured in the distributed form (4-bit or 8-bit). Measure after the weight format (§2.4) is decided and approval for downloading is obtained. It may be done at the beginning of Q1 (once loading is written, it can be compared with the same diagnostic settings).
- **Use v2 (both projection and LoRA).** Do not adopt v1 or no LoRA.
- **Differences from P3 (4B + ClipProj).** P3 was "a different picture, drifting from the instructions" and "dialogue tags cannot be used". This time, no video drifted from the instructions, and cases constrained by images produce almost the same picture.
- **What was not examined.** The content of the audio, 1344×768, videos longer than 5 seconds, reference video and audio, RefMod, H3 Image, pi-H3 2 steps, GGUF H3 (Q4_K_M DiT). Examine in Q4.
- **Time and memory.** Total generation time does not change (as expected in §3). Encoder-only time and memory will be measured after the engine implementation (Q1, Q2) is done.

### A.4 2026-11-27 Q0: The user's audio confirmation and the quantization measurement

**Result of the user watching with sound** (`dialogue_20steps.mp4`. As reported by the user):

- The 9B English dialogue (d1) can be heard as-is.
- The 9B Japanese dialogue (d2) sounds like "hei kara, kiwakete ne". The instruction means "It's hot, be careful".
- The 32B Japanese dialogue (d2) sounds correct (answer obtained by asking later).

This settled (1) of the two remaining points in A.3. **English dialogue works. Japanese dialogue is not spoken as instructed by the 9B.** As agreed in A.3, the verdict is lowered to "proceed with conditions" (the conditions are in "Update of the verdict" below).

**User instruction**: Download GGUF and measure quantization.

**What was obtained** (`~/H3MacPi-models/qwen35/gguf/`. `3885219b` of `unsloth/Qwen3.5-9B-GGUF`. SHA-256 matches the publisher's display):

| File | Size | SHA-256 |
|---|---|---|
| `Qwen3.5-9B-Q4_K_M.gguf` | 5,680,522,464 | `03b74727…daf52b7e8` |
| `mmproj-BF16.gguf` | 921,705,024 | `853698ce…3903a83383` |

Q4_K_M is an importance-matrix (imatrix) quantization (the header's `quantize.imatrix.*`). Q8_0 (9.53 GB) was not obtained.

**How to read GGUF** (`tools/qwen35_phase0/gguf_state.py`). Expand the GGUF weights with the engine's dequantization (`src/io/h3_quant.c` used as-is), give them the same names as the publisher's BF16 weights, and pass them to the same reference computation (`encode.py --weights`). Without trusting the name table, for each GGUF tensor, among "publisher tensors in the same layer with the same number of values", the closest one by value was selected, and it was confirmed that all layers had the same correspondence. The remapping found (used as-is by Q1 loading):

| GGUF | Publisher (`model.language_model.layers.N.`) | Difference in value/order |
|---|---|---|
| `token_embd.weight` | `embed_tokens.weight` (outside the layers) | None |
| `blk.N.attn_norm.weight`, `post_attention_norm.weight` | `input_layernorm.weight`, `post_attention_layernorm.weight` | GGUF has values with 1 added |
| `blk.N.ffn_gate`, `ffn_up`, `ffn_down` | `mlp.gate_proj`, `up_proj`, `down_proj` | None |
| `blk.N.attn_q`, `attn_k`, `attn_v`, `attn_output` | `self_attn.q_proj`, `k_proj`, `v_proj`, `o_proj` | None |
| `blk.N.attn_q_norm`, `attn_k_norm` | `self_attn.q_norm`, `k_norm` | GGUF has values with 1 added |
| `blk.N.ssm_norm.weight` | `linear_attn.norm.weight` | None (1 is not added) |
| `blk.N.ssm_a` | `linear_attn.A_log` | GGUF has −exp(A_log). Value-head order |
| `blk.N.ssm_dt.bias` | `linear_attn.dt_bias` | Value-head order |
| `blk.N.ssm_alpha`, `ssm_beta` | `linear_attn.in_proj_a`, `in_proj_b` | Rows in value-head order |
| `blk.N.attn_gate` | `linear_attn.in_proj_z` | Rows in value-head order |
| `blk.N.attn_qkv` | `linear_attn.in_proj_qkv` | The latter half (value rows) is in value-head order |
| `blk.N.ssm_conv1d.weight` ([8192, 4]) | `linear_attn.conv1d.weight` ([8192, 1, 4]) | One axis missing. The latter half is in value-head order |
| `blk.N.ssm_out` | `linear_attn.out_proj` | Columns in value-head order |

- **Value-head order.** Gated DeltaNet has 16 key heads and 32 value heads (2 value heads per key head). The publisher places the two attached to the same key head next to each other (head 2k+r), and GGUF places them one round apart (head r×16+k). Head width is 128. **LoRA is built in the publisher's order, so restore the order before adding it to the GGUF weights** (if added without restoring, the delta of a different head enters half of the value heads).
- **The vision tower** (`mmproj-BF16.gguf`, 334 tensors) matched the publisher's `model.visual.*` 333 values exactly (no quantization). The names are `v.blk.N.attn_qkv`, `attn_out`, `ffn_up`, `ffn_down`, `ln1`, `ln2` for `blocks.N.attn.qkv`, `attn.proj`, `mlp.linear_fc1`, `linear_fc2`, `norm1`, `norm2`; `mm.0`, `mm.2`, `v.post_ln` for `merger.linear_fc1`, `linear_fc2`, `norm`; and `v.position_embd` for `pos_embed`. The patch embedding is split into two, one per frame (`v.patch_embd.weight`, `.weight.1`). The image-side conditioning does not change with quantization.
- The unused `output.weight` (Q6_K) and `output_norm.weight` were not compared (same above layer 20).

**Weight differences** (first 20 layers and embeddings. |GGUF − BF16| / |BF16|, per tensor):

| Type | Number of tensors | Min | Median | Max | Weights used |
|---|---|---|---|---|---|
| Q4_K | 83 | 7.2% | 7.4% | 8.0% | Embeddings, `ffn_gate`, `ffn_up`, `ffn_down` (11 of 20 layers), `attn_gate`, attention `q`, `k`, `output` (`v` in 1 of 5 layers) |
| Q5_K | 30 | 3.6% | 3.7% | 3.8% | `attn_qkv`, `ssm_out` |
| Q6_K | 13 | 1.8% | 1.8% | 2.0% | `ffn_down` (9 of 20 layers), attention `v` (4 of 5 layers) |
| Q8_0 | 30 | 0.5% | 0.6% | 0.7% | `ssm_alpha`, `ssm_beta` |
| F32 | 110 | 0 | 0 | 0 | Normalization, `ssm_a`, `ssm_dt`, convolution (after remapping, matches BF16) |

**Conditioning differences** (13 cases. Projection v2 + LoRA v2. Conditioning computed with LoRA added to the Q4_K_M weights was compared per row with BF16 conditioning. Token order is the same):

| | Cosine similarity (median / min) | Relative difference (median / max) |
|---|---|---|
| Text rows (13 cases) | 0.9991–0.9995 / 0.9917 | 3.4–4.9% / 21% |
| Image rows (6 cases with images) | 0.9995–0.9996 / 0.9828 | 3.0–3.5% / 25% |
| Comparison guideline: without LoRA (text rows) | 0.94–0.98 / 0.24 | 35–50% / 179% |
| Comparison guideline: v1 (text rows) | 0.94–0.98 / −0.70 | 19–71% / 174% |

- The change in conditioning from Q4_K_M is about 4% median. It is 1/5–1/10 of the change when changing versions or removing LoRA.
- Q1's completion criterion (median relative difference below 1% against the reference) is a comparison with "a reference that reads the same weights", so it is a different matter from the 4% quantization.

**Generation with Q4_K_M conditioning** (20 steps, same seed. `<case>/v2_q4km.mp4`, frames `sheets/<case>_q4km.png`):

| Case | Time (BF16 9B → Q4_K_M) | Picture (compared with BF16 9B) | Average volume (32B / BF16 / Q4_K_M) |
|---|---|---|---|
| e3 long English | 623 → 618 s | Same composition, people, and motion. Only details differ | −44.8 / −42.5 / −42.6 dB |
| d1 English dialogue | 618 → 622 s | Same person and flow. The arm extension at the beginning and background props differ slightly | −19.2 / −19.6 / −19.8 dB |
| d2 Japanese dialogue | 747 → 756 s | Same kitchen, person, and flow (ladle, turn toward the viewer and speak, offer the bowl). Shelf props differ | −34.5 / −33.6 / −34.0 dB |
| r2 2 references | 702 → 710 s | Almost the same picture | −29.3 / −29.5 / −28.0 dB |

- In all 4 cases, the Q4_K_M picture is at the "almost the same picture" level as the BF16 9B, much smaller than the difference between 32B and 9B. This is consistent with the conditioning difference of about 4% (table above).
- **Quantization verdict: may proceed with Q4_K_M** (from picture and volume. The speech content was not listened to. The user listens to `review/q4km_20steps.mp4`). Q8_0 was neither obtained nor measured. Since Q4_K_M is sufficient, it is expected to be unnecessary.
- The expanded weights (`state/q4km.safetensors`, 11.6 GB) were deleted after the measurement. They can be recreated in 3 minutes with `gguf_state.py`. The correspondence record is `state/q4km.json`.

**Japanese dialogue written in kana** (case `d2k`. Only d2's dialogue was replaced with its kana spelling, read "atsui kara ki o tsukete ne". Same seed, 141 frames. `review/japanese_line_kana.mp4`):

| | Time | Picture | Average volume |
|---|---|---|---|
| 32B | 753 s | Same flow as the kanji version (ladle, turn toward the viewer and speak, offer the bowl) | −35.4 dB |
| 9B (v2, BF16) | 745 s | Same flow. Almost the same picture as the 9B kanji version | −34.0 dB |

- The addition was the plan's own decision (in response to the user's report, to isolate the cause). If the 9B misreads kanji, kana should be spoken correctly.
- It cannot be determined from picture and volume. **The user listens to the speech content.**

**Update of the verdict (2026-11-27): Proceed with conditions.**

| Item | Result |
|---|---|
| English dialogue | Works (confirmed by the user listening) |
| Japanese dialogue (with kanji) | The 9B does not speak as instructed. The 32B speaks correctly (confirmed by the user listening) |
| Japanese dialogue (kana) | The 9B also speaks correctly (confirmed by the user listening) |
| Quantization (Q4_K_M) | Conditioning difference about 4%, picture almost the same as BF16. English dialogue is audible even with Q4_K_M (confirmed by the user listening) |

- **The condition was decided (same day, after the user listened to the kana version): when using the 9B, expand kanji in Japanese dialogue into kana.** Kana dialogue is spoken correctly even by the 9B, so what breaks down is the reading of kanji. Japanese dialogue is not refused (§4.4). Expansion methods are listed under §4.4.
- Kanji in Japanese dialogue is read correctly by the 32B. Whether the 9B conditioning cannot carry the "reading" of kanji, or the projection and LoRA training had little Japanese dialogue, is unknown (the model card's language column is English only). What was verified is one sentence (meaning "It's hot, be careful") and one seed. Other sentences, katakana, numbers, and dialogue mixed with Latin letters will be examined in Q4.

**Additional videos made**: 4 Q4_K_M, 2 kana versions. 60 in total, no failures (one was stopped midway for the user to move, and remade later).

**Same day, the user's answer: MLX-format weight files may be used.** "Do not make it the MLX version" refers to the runtime, not the file format. Thus all three candidates in §2.4 remain (GGUF, MLX quantization, ComfyUI int8). Only GGUF Q4_K_M was measured; MLX 4-bit (`mlx-community/Qwen3.5-9B-MLX-4bit`, 5.95 GB) was neither obtained nor measured. To decide the format, measure the MLX 4-bit conditioning difference in the same way and compare the following two:

| | GGUF Q4_K_M (measured) | MLX 4-bit (not measured) |
|---|---|---|
| Conditioning difference (relative difference from BF16, median) | About 4% | Not measured (not an importance-matrix quantization, so it is expected to be larger) |
| Loading effort | Name, value, and value-head order remapping are needed. Four types. The vision tower and tokenizer are held separately | Names and order are the same as the publisher. One type. The vision tower and `tokenizer.json` are in the same folder |
| Computation at generation (§5.4) | Four types are mixed, and there is no kernel to compute them as-is | The formula is simple, and it is exactly the form read by the referenced `mlx-swift-lm` |

### A.5 2026-11-27 Study of another approach: Plato's Key (replacing it with only a ridge-regression transformation matrix)

The user asked for a study of a ChatGPT research document (a PDF and pasted text of the same content). The research's conclusion was "put the projection + LoRA plan on hold for now and verify the Plato's Key approach first". Here I verified primary sources and evaluated it in light of what was found in Q0. The weights were not obtained (only the model card, the metrics JSON, and the transformation matrix headers were read).

**Verified facts** (`Alissonerdx/TE-PK-Minimax-H3`, `1356335f`, updated 2026-11-27. Same author as projection + LoRA):

| Item | Content |
|---|---|
| Approach | Multiply the **last layer output (after final normalization)** of the unmodified LLM by one matrix. rows = (h − `donor_mean`) × `R` × `scale` + `target_mean`. No LoRA or MLP. The matrix is obtained by a ridge-regression formula without gradients |
| Files | `R` (F32, [width, 5120]), `donor_mean`, `target_mean`, `scale`. 84 MB for 9B, 52 MB for 4B, 42 MB for 2B, 21 MB for 0.8B. There is no special treatment of the first row (the attention sink row) in the Qwen version |
| Alignment | 20,029 **text-only** prompts (max 256 tokens). 1,001 of them were split for validation. Aligned token-by-token to layer 50 of the 32B (unnormalized). **Inputs with images are not included in the alignment**. The language breakdown of the prompts is not stated |
| Publisher's metric (validation. Mean / bottom 10% cosine similarity with 32B) | 9B 0.930 / 0.867, 2B 0.926 / 0.865, 4B 0.918 / 0.847, 0.8B 0.911 / 0.844 |
| Meaning of R² 0.99 | The relative difference (`val_rel_l2`) is 0.09, yet the per-row cosine similarity is 0.93. R² and relative difference are determined by large-magnitude components (the first row, channels with outlier values) and do not represent the closeness of ordinary rows. To see closeness, cosine similarity is better |
| Dialogue | The card says "Qwen models have clear English speech". There is no Japanese description. It says other families such as Gemma break down speech |
| License | The transformation matrices (Hugging Face) are Apache-2.0. **The LICENSE of the code (`alisson-anjos/ComfyUI-H3-Text-Encoders`) is GPL-3.0**, which conflicts with the card's "Apache 2.0" display. As with the previous approach, do not copy the code; write from the published formula |

**Comparison with projection + LoRA (the approach measured in Q0)**:

| | Projection + LoRA (v2, 9B) | Plato's Key (ridge) |
|---|---|---|
| Closeness to 32B (publisher's value, text) | 0.956 | 9B 0.930, 2B 0.926 (whether the measurement methods are aligned is unconfirmed) |
| Image rows | Aligned (0.90). In Q0, references 1–4 and the first/last images were at the same level as 32B | Not aligned. The publisher shows Ref2VA videos, but there are no numbers |
| Layers passed | The first 20 layers of the 9B | All layers (9B 32 layers, 2B 24 layers) and the final normalization |
| Models usable | 9B only | 0.8B, 2B, 4B, 9B (and another family) |
| Files placed (rough estimate at 4 bits) | 9B 5.7 GB + vision tower 0.9 GB + projection and LoRA 0.5 GB | For 2B about 1.5 GB (unconfirmed) + matrix 0.04 GB. For 9B 5.7 + 0.9 + 0.08 GB |
| Modification to the LLM | Add LoRA (the design does not merge, so the helper is unaffected) | Add nothing |
| Quality in H3MacPi | 60 videos examined in Q0. Proceed with conditions (kanji in Japanese dialogue) | **Unconfirmed** |

**Evaluation**:

1. **Worth verifying.** If the 2B suffices, the text-side files go from 17–18 GB to around 2 GB, and encoding gets faster. The effect is one step larger than the 9B + LoRA plan (around 7 GB), and it also benefits iPad. Since LoRA and the MLP are unnecessary, the engine implementation is also slightly smaller.
2. **However, there is not yet enough basis to "put it on hold and switch".** What is known is only feature closeness, and the value is lower than projection + LoRA (0.930 vs. 0.956). In Q0, with "no LoRA", where closeness dropped to 0.90, the flow of the dialogue scene and reference reproduction degraded (this comparison removes only LoRA from a projection trained together with LoRA, so it does not directly represent the ridge prospect). P3 (4B + ClipProj) had decent closeness yet the picture drifted from the instructions. **You do not know until you look at the video** is the lesson from both P3 and Q0.
3. **There are three points that are risky for H3MacPi.** (a) Inputs with images (first/last images, references) are not included in the alignment. (b) Japanese dialogue. Even the 9B + LoRA misread kanji. It is unknown what happens with a smaller model. (c) The first row. In 32B it is a special row with about 50 times the norm, and v2 reproduced the norm only with LoRA (A.2). Ridge maps all rows with one matrix.
4. **The engine work is mostly common.** Both approaches need the Qwen3.5 layers (Gated DeltaNet, gated attention), the tokenizer, and weight loading. The differences are only "at which layer to extract", "whether to apply the final normalization", "how to map after extraction (with an MLP, or a single matrix)", and "whether to add LoRA". **If Q1 is written so that width and number of layers are read from the model configuration and the extraction layers and mapping can be selected, it can serve both.** Therefore, there is no need to put one on hold; the only thing to decide is "which combination to make the default".
5. **Sharing with the helper.** The research cites "no need to switch LoRA" as the main advantage, but our design does not merge LoRA, so there was never any switching. The advantage is limited to "since all layers are passed, encoding and the helper use the same computation". Conversely, if the 2B is made the encoder, whether the 2B is sufficient as the helper's writer is a separate question (§5.3 Context-IR); if not, the 9B must be placed separately.
6. **The idea of computing the matrix ourselves** (research §7) is promising as a later-stage candidate. It can include H3MacPi's quantized weights, Japanese dialogue, and inputs with images in the alignment. The formula can be accumulated sequentially, so it can be done on this Mac (about one night to create several thousand 32B conditioning cases). However, the matrix can only extract information linearly present in the 9B/2B output, so it is not certain that kanji readings will be fixed.
7. **What is not adopted in the research.** "Extract features with MLX" does not fit the user's policy (do not use the MLX runtime). The reference computation is PyTorch as in Q0, and the product is the engine's in-house code. Application to DiT pruning or low-rank approximation (research §8) is a different research topic and is not included in this plan.

**Proposal (not started. Requires user approval): Insert one "Q0b" before Q1.** The Q0 tools (the setting to read conditioning from a file, 14 cases, videos with frames and sound) can be used as-is, so it can be verified cheaply.

- Download: 2 transformation matrices (84 MB for 9B, 42 MB for 2B) and `Qwen/Qwen3.5-2B` (BF16, 4.57 GB). For the 9B, use the local BF16 (since all 32 layers are passed, on a 24 GB Mac load and compute half at a time).
- What to make: reference computation (add the "last layer + matrix" form to `encode.py`). Conditioning comparison (closeness to 32B measured the same way as projection + LoRA. First row, image rows, Japanese).
- Generation: 8 cases where differences are likely (long English, English dialogue, Japanese dialogue in kanji and kana, Japanese short sentence, 2 and 4 references, first and last images), with 9B and 2B. 16 videos at 20 steps, about 3 hours.
- Verdict: if the 2B is at the same level as the 9B with projection + LoRA, change the default candidate to 2B + matrix. If it does not reach that, proceed with 9B + projection + LoRA as the default and keep the matrix approach as "an option for smaller configurations". Either way, the Q1 work is not wasted (item 4 above).

### A.6 2026-11-27 Q0b: Comparing the "last layer + matrix" approach on the same cases

**User instruction** (a pasted ChatGPT review. Agrees with the evaluation in A.5 and requests additions): Proceed to Q0b. Approves the three downloads. Keep projection + LoRA and decide the default after seeing the Q0b results. The additions are the following five.

1. Compare the 4 conditions 32B, 9B + projection + LoRA, 9B + matrix, and 2B + matrix using the Q0 results.
2. For inputs with images, add a test that separates VAE image conditioning from the encoder's understanding of the image.
3. Separately from generation, briefly compare the ordinary language responses (prompt-expansion ability) of the 2B and 9B.
4. Q1 should be able to change not only width and number of layers but also the extraction layers, normalization position, and mapping from settings.
5. Add to the plan the idea of computing the matrix ourselves as the next candidate when the public matrix is insufficient.

The policy of PyTorch for reference computation and the in-house engine for the product is unchanged.

**What was obtained** (SHA-256 matches the publisher's display):

| File | Size | Location |
|---|---|---|
| `minimax_h3_32b_pk_ridge_qwen3.5_9b.safetensors` (`1356335f`) | 83,923,972 | `~/H3MacPi-models/qwen35/pk/qwen3.5/` |
| `minimax_h3_32b_pk_ridge_qwen3.5_2b.safetensors` (same) | 41,972,740 | Same |
| `Qwen/Qwen3.5-2B` (`15852e8c`, BF16) | 4.57 GB | `~/H3MacPi-models/qwen35/Qwen3.5-2B/` |

The 2B has width 2,048, 24 layers, and a vision tower of width 1,024, 24 blocks, and output 2,048. The vocabulary and image marker IDs are the same as the 9B.

**Reference computation** (`encode.py --key`. Written from the model card formula and the matrix file metadata. The publisher's code is GPL-3.0, so it was not read):

- rows = (h − `donor_mean`) × `R` × `scale` + `target_mean`. h is the last layer's output multiplied by the final normalization. Input layout is the same as projection + LoRA (no chat template, `<Picture n>: ` and image markers).
- **That h is "after normalization" was verified numerically.** Comparing the mean of text rows with the matrix's `donor_mean`: after normalization, cosine similarity 0.944–0.947 (norms 69/76, 87/96); before normalization, 0.897–0.902 (norms 126/76, 20/96). When compared with 32B after forming rows, after normalization is closer (0.875 vs. 0.823, 0.872 vs. 0.734).
- All 32 layers of the 9B (17 GB) do not fit on a 24 GB Mac, so the layer weights are read one layer at a time from the file for computation (`--stream`). With the 2B, confirmed exact agreement with normal loading. A few weights that the publisher holds in F32 (`A_log`, Gated DeltaNet normalization) are also aligned to BF16. Without alignment, they differ by 1–2%.

**Conditioning closeness** (median per-row cosine similarity with 32B conditioning. 15 cases):

| What was examined | 9B + projection + LoRA (v2) | 9B + matrix | 2B + matrix |
|---|---|---|---|
| First row (direction / norm. 32B is 15,200–17,200) | 0.9999–1.0 / 12,000–15,500 | 0.9999–1.0 / 14,700–17,200 | 0.9999–1.0 / 14,300–16,900 |
| Text rows, long prompts (e3, d2, d2k) | 0.957, 0.957, 0.958 | 0.926, 0.924, 0.924 | 0.914, 0.912, 0.912 |
| Text rows, short English (e1: 9 rows, e2: 23 rows) | 0.795, 0.886 | 0.809, 0.864 | 0.789, 0.826 |
| Text rows, with references (body of r1–r4) | 0.931–0.948 | 0.831–0.900 | 0.866–0.904 |
| **Image rows** (median per image) | **0.867–0.903** | **0.607–0.699** | **0.495–0.582** |
| Norm of image rows (32B is 274–290) | 255–258 | 275–311 | 246–264 |

- **Text is as the publisher's values** (for 9B 0.93 and 2B 0.93, 0.925 and 0.913 on long prompts). 0.03–0.04 lower than projection + LoRA.
- **The first row is reproduced by the matrix alone.** The concern (A.5 item 3c) did not materialize. The norm is closer to 32B than projection + LoRA.
- **Image rows diverge greatly.** Against 0.87–0.90 for projection + LoRA, 9B + matrix is 0.61–0.70 and 2B + matrix is 0.50–0.58. The fact that the matrix was aligned on text only shows directly (A.5 item 3a). How this appears in video is examined in the generation below and the test of the role of image rows.
- The difference between 9B and 2B is small for text (0.01). For images, the 2B is lower.

**Generation** (20 steps, same seed. `logs/batch7.sh`. In progress. Results will be written below this):

| What | Cases × conditions | Number of videos |
|---|---|---|
| 8 cases where differences are likely, with 9B + matrix and 2B + matrix | e3, d1, d2, d2k, j1, r2, r4, f2 × 2 | 16 |
| The case that refers to people only by number (`r2g`) under 4 conditions | r2g × 32B, v2, 9B + matrix, 2B + matrix | 4 |
| Role of image rows (replace only the image rows of 32B conditioning with those of another image) | r2 × 2 | 2 |

- **`r2g`**: Removed the descriptions "old fisherman" and "elderly woman" from r2's text, and wrote only "<Picture 1> 的人把茶递给 <Picture 2> 的人" (the direction of handing is opposite to r2). Who hands to whom cannot be determined without knowing the correspondence between numbers and images.
- **Role of image rows**: Reference images enter through two paths: VAE latents (entering the DiT directly) and the encoder's image rows. For r2, keep the VAE side as-is (fisherman, grandmother) and replace only the conditioning image rows with ones made by 32B from (a) images in swapped order (grandmother, fisherman) and (b) unrelated images (teapot, bicycle). If the picture hardly changes, person reproduction is carried by the VAE path, and the harm of low image-row closeness is small. If the people swap or break down, the image rows are effective.

**Results for the 3 dialogue cases** (d1, d2, d2k. The user listened to the audio to confirm. 2026-11-27. `review/q0b_{d1,d2,d2k}.mp4`, frames `sheets/{d1,d2,d2k}_q0b.png`):

| Case | 32B | 9B + projection + LoRA | 9B + matrix | 2B + matrix |
|---|---|---|---|---|
| English dialogue (d1) | No problem | No problem | No problem | Audible, but the manner of speech changes considerably |
| Japanese, kanji (d2), meaning "It's hot, be careful" | Correct | "hei kara, kiwakete ne" | The projection + LoRA misreading feels even worse | The rhythm matches, but the meaning is incomprehensible |
| Japanese, kana (d2k) "atsui kara ki o tsukete ne" | Correct | Correct | "atsui kara, ...tsukete ne" (part is missing) | "atsui kara, ...te ne" (more is missing) |
| Picture (frames) | Follows | Follows | Follows | In d2 and d2k, instead of pouring miso soup, the motion becomes putting it into the pot (user). The camera also does not face the viewer |
| Average volume (d1 / d2 / d2k, dB) | −19.2 / −34.5 / −35.4 | −19.6 / −33.6 / −34.0 | −19.6 / −33.0 / −36.2 | −29.8 / −40.4 / −41.4 |

- **For Japanese dialogue, the matrix approach is worse.** Projection + LoRA speaks correctly if written in kana. The matrix, with both 9B and 2B, loses sound even in kana. Kanji misreading is also larger with the matrix.
- **2B + matrix deviates in other ways besides dialogue.** English speech, volume (6–10 dB lower), motion (fidelity to the prompt).
- The order of text-row closeness (0.957, 0.925, 0.913) became exactly the order of how the dialogue sounded. A difference of 0.03 is audible in Japanese dialogue.

**Results for the remaining cases** (all 22 succeeded. Frames `sheets/<case>_q0b.png`, `sheets/r2_rows.png`. Audio was only average volume. I looked at frames; motion and audio were not verified):

| Case | 32B | 9B + projection + LoRA | 9B + matrix | 2B + matrix |
|---|---|---|---|---|
| e3 (long English description. Pottery) | Follows | Follows | Follows (composition changes) | The vessel becomes a pot, and the composition becomes frontal. The color order matches |
| j1 (Japanese sentence. A woman with a red umbrella from behind) | Close-up of the face from the front (does not follow "from behind") | **Follows from behind. Follows** | Only a small person in the distance. No red umbrella | Only a tree-lined path, no people |
| r2 (2 references) | Both preserved. The jacket color changes | Both preserved | Becomes a composition from behind, and left and right swap. The woman's clothes change | Both preserved (even the apron is close to the reference) |
| r2g (refers to people only by number) | The fisherman hands, the woman receives (as the text says) | Looks like the woman is handing (reversed) | Looks like fisherman → woman | Looks like fisherman → woman |
| r4 (4 references) | All 4 appear | All 4 appear | All 4 appear, but the woman looks different from the reference | All 4 appear |
| f2 (first and last images) | Connects the 2 images | Same picture | Same picture | Same picture. Only the volume is 10 dB lower |
| Cases where average volume is 10 dB or more lower than 32B | — | j1 | r2, r2g | d1, r4, f2 |

- **Japanese sentences (j1) do not pass with the public matrix.** Neither 9B nor 2B produces the subject (woman with a red umbrella). It matches the Japanese row closeness (A.8 item 3. 0.635, 0.721). Projection + LoRA follows.
- **Reference images are surprisingly preserved by 2B + matrix.** Even though image-row closeness is the lowest (0.50–0.58), the people were preserved. 9B + matrix (0.61–0.70) deviated more in composition and people. The image-row closeness number does not directly represent how well references are preserved.
- The handing direction in r2g is an assessment from one seed and small frames. Even by chance, half would be right, so the superiority of number reading cannot be judged from this alone.

**Results for the role of image rows** (r2. The VAE-side references are unchanged; only the image rows of 32B conditioning were replaced):

| Image rows | Result |
|---|---|
| Correct images (fisherman, grandmother) | Both preserved |
| Swapped images (grandmother, fisherman) | Both preserved. Composition and clothes colors change slightly |
| Unrelated images (teapot, bicycle) | Becomes a composition from behind, and the woman becomes a different person (short white hair, green clothes). The fisherman's hat and jacket remain |

- **Image rows affect the picture.** People are not preserved by the VAE path alone. Inserting image rows from unrelated images breaks down one of the people.
- **Order does not matter much.** Whichever image row was in which position, the two people were preserved.
- For a small encoder, the image rows need to be "like that image". This is the reason to include inputs with images in the alignment when computing the matrix ourselves (A.7).

**Q0b verdict (as far as generation was examined)**

| What was examined | 9B + projection + LoRA | 9B + matrix (public) | 2B + matrix (public) |
|---|---|---|---|
| English description | ○ | ○ | △ (details diverge) |
| English dialogue | ○ | ○ | △ (manner of speech changes) |
| Japanese dialogue (kana) | ○ | × (sound missing) | × (more missing) |
| Japanese dialogue (kanji) | × (misread) | × | × |
| Japanese sentences | ○ | × | × |
| Reference images | ○ | △ | ○ |

- **Do not make the public matrix the default as-is.** Japanese (both sentences and dialogue) does not pass. H3MacPi users write in Japanese, so this cannot be omitted.
- **The default candidate is still 9B + projection + LoRA.** Only kanji in Japanese dialogue is a weakness (expand into kana. §4.4).
- **Place hope in recomputing the matrix ourselves** (A.9). Including Japanese and dialogue in the alignment, and using a model with the same segmentation as 32B (a small Qwen3-VL), are the two points absent from the public matrix.

**Language response comparison** (instruction 3. A rough look at the prompt-assistance ability. `tools/qwen35_phase0/lang.py`, 7 fixed tasks, one run each, no randomness, transformers reference implementation. Answers are in `q0/lang/<name>.json`. Qwen3-VL 2B and 4B, which were tokenizer candidates, are also included)

| Task | Qwen3.5-2B | Qwen3-VL-2B | Qwen3-VL-4B | Qwen3.5-9B |
|---|---|---|---|---|
| Japanese instruction into an English prompt | ○ (the phrase "after the rain" becomes "of the rain") | × (answers in Japanese) | ○ | ○ (preserves "after the rain" and "from behind". The original text is unnecessarily appended at the end) |
| Expand a short English | ○ | ○ (adds an unnecessary `<d>`) | ○ (adds an unnecessary `<d>Meow</d>`) | ○ (adds an unnecessary `<d>Meow</d>`) |
| Preserve 6 detailed specifications | ○ (all 6) | × (answers in Chinese. The content preserves all 6) | ○ (all 6) | ○ (all 6) |
| Keep Japanese dialogue in `<d>[Japanese] …</d>` | × (translates into English) | × (translates into English) | △ (keeps it in Japanese inside `<d>`, but lacks `[Japanese]` and leaves the quotation marks) | △ (puts the original into `<d>`, but writes `Japanese:` instead of `[Japanese]`) |
| Answer in JSON | ○ (dialogue also as original) | ○ | ○ | ○ (dialogue also as original) |
| Expand dialogue into hiragana (4) | × (returns kanji as-is) | × (misreads all 4) | △ (only 1 correct. "atsui kara ki o tsukete ne") | **○ (all 4 correct)** |
| Describe 2 reference images in one sentence each | ○ | ○ | ○ | Could not run (out of memory with 2 images) |
| Time per answer (M5, BF16) | 1–3 s | 1–5 s | 3–7 s | 7–62 s (insufficient in 24 GB, uses swap) |

- **Small models are weak at handling dialogue.** The two 2B models could not follow "put the original inside `<d>`" and translated into English. When placed in a JSON field, all three preserved the original. The helper should have dialogue received in separate fields rather than written within prose.
- **Only the 9B could expand into kana.** The 9B was correct on all 4, the 4B only 1, and the 2B 0 of 2. Option C in §4.4 (Prompt Studio writes in kana) is promising with the 9B and does not hold at the 2B–4B level. If a small model is used as the helper, option B (expand with OS analysis) is more reliable (only 4 trials).
- **Qwen3-VL-2B does not follow the instruction language.** It answered Japanese instructions in Japanese or Chinese. The 4B followed. Qwen3.5-2B followed at the same size (generational difference).
- Image descriptions are all correct.
- **The 9B barely runs on a 24 GB Mac with the reference implementation (BF16, about 19 GB).** It loaded and answered the 6 text tasks, but used about 6 GB of swap, and the 2-image task failed with out of memory (the answer remains in `logs/lang_9b.log`. It was not written to `q0/lang`). The product will require quantization.
- This is a one-run rough look, not a score.

### A.7 2026-11-27 The idea of computing the matrix ourselves (candidate after Q0b. Not started)

As the next candidate when the public matrix was insufficient in Q0b, and as an improvement if it was sufficient, compute the matrix ourselves (user instruction 5. The second paste of the same day contained 3 related papers and ideas from them). None use gradients; collect 32B conditioning and small-model outputs and solve with a formula. If the collected features are saved, there is no need to run the 32B every time the solution method changes. 32B conditioning takes 30–40 s per case with the engine's `H3_TEXT_INPUT_DUMP` (including model loading. It becomes shorter if a tool to create them in batches is written).

| Option | Content | Expectation from the Q0b numbers |
|---|---|---|
| Include inputs with images in the alignment | Add inputs with reference images and first/last images. Includes the option of separate matrices for text and images | **Likely the most effective.** Image rows are low at 0.5–0.7 because they are not included in the alignment. Computing a matrix only for image rows is cheap (about 250 rows per image) |
| Include Japanese and dialogue in the alignment | Add Japanese sentences and `<d>[Japanese]` dialogue | Whether kanji readings are fixed is unknown (the matrix can only extract information linearly present in the small model's output). Verify with kana dialogue first |
| Align with quantized weights | Compute directly from the output of Q4_K_M etc. | In the A.4 measurement, the conditioning change from quantization was about 4%, and the picture was almost the same. The effect is expected to be small |
| Regression with per-channel standardization | Solve after normalizing to mean 0 and variance 1, then restore. The formula can be folded into a matrix and intercept, so product computation does not increase | The public matrix is pulled by large-magnitude components (the first row, outlier channels) (R² 0.99 vs. per-row closeness 0.93). Worth seeing whether ordinary row closeness improves. Compare together with the option of treating the first row separately |
| Intermediate layers / multiple layers | Use intermediate layer outputs instead of, or in addition to, the last layer. **Centered on the 2B, compare 1, 2, and 4 layers (and combinations including layer 0)** (A.8) | In the publisher's measurements, Qwen models do best at the last layer, and one layer before drops greatly (0.93 vs. 0.83). In another family, connecting 5–6 layers raised it greatly (A.8). No one has measured how much it rises with Qwen3.5. If intermediate layers alone suffice, the later layers need not be computed. Check whether the larger matrix overfits the alignment data on separately held cases |
| Match the Japanese segmentation to 32B | Before feeding the small model, split the sentence at 32B's boundaries and re-tokenize the boundaries with the small model's vocabulary (A.8 item 3) | In Japanese the number of rows differs from 32B. No matter how the matrix is computed, the row count cannot match. A candidate cause of missing dialogue sound. Characters that 32B splits into bytes (such as the kanji for "atsu") cannot be aligned |
| Add a small MLP | Add a residual MLP to the matrix (the same form as the projection in projection + LoRA) | Requires gradients. After trying the formula-solvable options |
| Weight the directions the DiT uses more heavily | Weight the error by the DiT conditioning input weights | Research stage. Can first be used as an evaluation metric (the difference in the DiT output after conditioning) |
| Create a common space from multiple models | The method of the third paper | In H3 the destination is only the 32B, so the need is weak. Later stage |

- The 3 papers (arXiv 2209.15430, 2311.00664, 2602.06205) were read only in the summaries in the paste; the bodies were not verified.
- **Target numbers** (from the dialogue results in A.6): text row closeness should be 0.957 or above (projection + LoRA) on long English prompts. Japanese rows are measured separately (A.8 item 3).
- Gemma 4 (E2B, E4B) remains only a candidate to try with the PyTorch reference computation. Do not start the engine implementation (A.8 item 5).
- Application to DiT low-rank approximation or pruning is outside this plan (separate research).
- For evaluation, narrow candidates by closeness numbers and turn the remaining ones into videos with the Q0 cases. **Whether closeness numbers agree with video quality is verified with the Q0b results** (if references are preserved even when image rows are 0.5–0.7, then closeness is unreliable).

### A.8 2026-11-27 The publisher's "multi-layer matrix" and what was verified

The user sent a third ChatGPT study (the publisher's post "Multi-Layer Plato's Key" and its commentary). The instructions were: continue Q0b; add the following to the plan: (1) Q1 should be able to extract from any number of layers, (2) consider the form of multiplying and adding per layer, (3) verify the publisher's treatment of the first row, BOS, normalization position, and token correspondence, (4) for the original alignment (Q0c), compare 1, 2, and 4 layers centered on the 2B, (5) Japanese, image, and quantization alignment remain candidates, (6) Gemma 4 is a candidate for the PyTorch reference, and do not start the engine. (1)(2) are written in §4.2, (4)(5)(6) in A.7. (3) and what was found by verification are written below.

**1. The publisher's current state** (read the node README and the file list on the distribution page. `Alissonerdx/TE-PK-Minimax-H3` is b7d7cfe6. The code was not read)

| Item | What was verified |
|---|---|
| Matrix for Qwen3.5 | **Unchanged.** Still 1 layer (the last layer). The local 9B and 2B files have the same SHA-256 as the current distribution |
| Multi-layer matrices | Only Gemma 4 (E2B, E4B, 12B, 26B-A4B, 31B) and Inkling-2-Mini. For a different series and models with a different tokenizer |
| Version | The pasted v4 (4 layers) is already old. It is now "v5c", with **5–6 layers including layer 0 (embedding)** (e.g. `[0, -1, -2, -8, -16, -24]`), alignment by matching words at character positions, and data with dialogue added |
| Publisher's numbers (v5c, cosine) | Inkling-2-Mini 0.962, Gemma 4 31B 0.960, 26B-A4B 0.954, E4B 0.949, E2B 0.945, 12B 0.937. R² is 0.88–0.93 (Qwen3.5 1 layer is 0.99) |
| Publisher's note on dialogue | "For clear dialogue, use Qwen3.5. Other families still do not match Qwen3.5 for word-by-word dialogue". Only English dialogue is claimed |
| Procrustes | R² 0.04 in the publisher's measurement. In H3's space, rotation-only mapping cannot be used (may be removed from the A.7 candidates) |
| License | The README says Apache 2.0, while the `LICENSE` file remains GPL-3.0. Do not copy the code (as in §7) |

**2. About the content of the paste**

- **The formula is correct.** Concatenating and multiplying is the same as multiplying per layer and adding. The matrix size calculation (4 layers of 2B, F32, 168 MB) is also correct.
- **No one has measured whether it works for Qwen3.5.** The large improvement with multiple layers was in another family (1 layer R² 0.61 → 0.88–0.93). Qwen3.5 already reaches R² 0.99 with 1 layer, so the same gain cannot be expected. How far per-row closeness (0.93) rises will be decided by measurement.
- **Gemma 4 E2B's 0.945 and Qwen3.5-2B's 0.926 cannot be compared directly.** The alignment method (per word, with dialogue) and the measured cases differ. Gemma 4 E2B has larger weights (BF16 10.3 GB vs. 4.6 GB).
- **The first-row countermeasure is about the alignment method of another family.** The publisher excluded the first row when using the method of aligning rows in bulk (another family). The Qwen3.5 matrix maps the first row as-is (A.6 table. Direction 0.9999 or above, norm also in the 32B range).
- **Where the publisher's numbers and local numbers disagree**: The README says the first token is "RMS about 18, max over 3,000", but the local 32B conditioning's first row has RMS 213 and max component 15,104 (17 cases. Norm 15,180–17,188). The measurement location or units are thought to differ. When aligning ourselves, use local values.

**3. Japanese has different segmentation from 32B** (verified locally. The 32B tokenizer file and the Qwen3.5 tokenizer)

The publisher says "Qwen3.5 has the same tokenizer as 32B, one-to-one per token", but **the vocabularies are different** (151,643 words and 248,044 words. Only 281 words have the same number and the same word). English sentences segment almost the same, but Japanese differs.

| Sentence | 32B segmentation | Qwen3.5 segmentation |
|---|---|---|
| the kanji sentence (read "atsui kara ki o tsukete ne") | the kanji for "atsu" (3 bytes) / i / kara / ki / o / tsu / kete / ne (10 rows) | atsu / i / kara / ki / **o tsukete** / ne (6 rows) |
| atsui kara ki o tsukete ne (kana) | a / tsui / kara / ki / o / tsu / kete / ne (8 rows) | a / tsui / kara / ki / **o tsukete** / ne (6 rows) |
| ameagari no josei ga ushiro o furikaeru | ame / agari / no / josei / ga / ushi / ro / o / furi / kae / ru (11 rows) | ame / aga / rino / joseiga / ushiro / o / furikae / ru (8 rows) |
| Good morning! Your coffee is ready. | Same | Same |

- **The number of rows the DiT receives differs from 32B in Japanese.** Where 32B would have 3 rows "o" "tsu" "kete", the small model has one row "o tsukete". This is the same for projection + LoRA and for the matrix, and does not change no matter how the matrix is computed.
- **This is a candidate cause of missing dialogue sound (A.6).** In the matrix approach, the part around "ki" and "o" became inaudible, exactly where segmentation differs. Projection + LoRA speaks correctly with kana dialogue, so training compensates. It has not been determined to be the cause.
- **Closeness also drops greatly in Japanese.** For the Japanese short sentence (j1), closeness (median) comparing only rows with the same segmentation is 0.858 for projection + LoRA, 0.635 for 9B + matrix, 0.721 for 2B + matrix. The long English sentence (e3) is 0.957, 0.926, 0.914. The public matrix was aligned only on English data.
- Closeness for dialogue rows alone has not been measured because rows do not line up one-to-one. A tool to align by character position is needed (the same idea the publisher uses for another family).
- The number of 32B rows written by the engine is 1–2 fewer than the number cut by the tokenizer file in some cases (d1: 144 vs. 145, d2: 280 vs. 282). The reason was not investigated. Verify when writing the measurement tool.

**4. Treatment of the first row when aligning ourselves**

The 32B first row has almost the same direction in every case (in 17 cases, cosine with the mean row 0.99996 or above), and norm 15,180–17,188. It is about 55 times the other rows (norm 250–300), and including it in the alignment pulls the matrix toward this one row. Option: compute the matrix excluding the first row, and create the first row either from the small model's first row with another small formula, or write a fixed row. The latter discards the per-case difference in norm (about 12%), so see in generation whether the picture changes. Do not remove the first token from the input (the DiT is trained on conditioning with this row).

**5. About Gemma 4**

- Adding another family to the engine (Gemma 4 layer computation, tokenizer, vision tower) is a large task separate from Qwen3.5.
- The publisher itself writes that Qwen3.5 is better for dialogue. Japanese dialogue has not been verified for either.
- For now, keep it only as a candidate to try with the PyTorch reference computation (downloading requires the user's permission).

**6. A model with the same tokenizer as 32B** (user question. 2026-11-27. Verified with the hashes of the files on the distribution page and `config.json`. Not downloaded)

| Model | Tokenizer | Width / layers | Vision tower | Weights (BF16) |
|---|---|---|---|---|
| Qwen3-VL-2B-Instruct | **Completely the same as 32B** (`tokenizer.json`, `vocab.json`, `merges.txt` hashes match those attached to H3) | 2,048 / 28 layers | Width 1,024 / 24 layers | 4.26 GB |
| Qwen3-VL-4B-Instruct | Same as above | 2,560 / 36 layers | Width 1,024 / 24 layers | 8.88 GB |
| Qwen3-VL-8B-Instruct | Same as above | 4,096 / 36 layers | Width 1,152 / 27 layers | 17.53 GB |
| Qwen3 (text only. 0.6B–8B), Qwen2.5, Qwen2.5-VL | Vocabulary (`vocab.json`) is the same. Special token definitions differ | — | Qwen3 and Qwen2.5 do not have one | — |
| Qwen3.5 (2B, 9B) | Different vocabulary | — | — | — |

- All Apache-2.0. Qwen3-VL 2B, 4B, and 8B are the same family as 32B (`Qwen3VLForConditionalGeneration`) and have the same layer types. **The engine already has the 32B computation**, so the new layers for Qwen3.5 (Gated DeltaNet) can likely be avoided (whether the engine has places that hard-code the 32B size has not yet been checked).
- In both Japanese and English, rows line up one-to-one with 32B. The segmentation problem in item 3 does not occur. When aligning, tokens can be paired as-is.
- **There is no public mapping (matrix, LoRA).** Computing it ourselves is a prerequisite (A.7). How close it can get has not been measured by anyone.
- Language ability (prompt expansion) is one generation older than Qwen3.5. Whether it is inferior in the design that shares weights with the helper (§5) needs separate comparison.
- Add Qwen3-VL-2B and 4B alongside Qwen3.5-2B in the A.7 original-alignment candidates.

### A.9 2026-11-27 Computing the matrix ourselves: small Qwen3-VL versions (started)

On the user's instruction ("start downloading the weights and computing the matrix"), align the matrix ourselves for Qwen3-VL-2B and 4B, which have the same tokenizer as 32B. This is the first step of "Q0c" in A.7. Continue the Q0b generation (A.6) without stopping, and collect conditioning after the GPU is free.

**Download** (`~/H3MacPi-models/qwen35/`)

| Item | Version | Size |
|---|---|---|
| `Qwen/Qwen3-VL-2B-Instruct` → `Qwen3-VL-2B/` | 89644892 | 4.0 GB |
| `Qwen/Qwen3-VL-4B-Instruct` → `Qwen3-VL-4B/` | ebb281ec | 8.3 GB |

**What was found first**

1. **The engine already has a path to create conditioning with a small Qwen3-VL and a matrix.** The diagnostic `H3_TEXT_PROJECTION` and `H3_TEXT_PROJECTION_ENCODER` added in P3 on 2026-11-18 (`docs/perf/DIFFUSERS_CLIPPROJ.md`). It computes up to an intermediate layer (`tap`) of Qwen3-VL-4B and maps with "standardize → matrix → restore, first row is a fixed row". It is limited to text-only generation and refuses sentences with `<d>`. Agreement with the reference implementation, memory (4.75 → 1.60 GiB at the text encoder stage), and time (6–10 s → 0.8–0.9 s) were measured at that time.
   - The public matrix at that time (ClipProj) was low in closeness at 0.69–0.72 by the publisher's values, Japanese drifted from the instructions, and dialogue could not be used. **This time, the matrix is recomputed ourselves**. The formula is the same shape, so a 1-layer, no-normalization matrix can be read as-is by the current engine (`fit.py` writes `tap`).
   - Multiple layers, layers after final normalization, and dialogue/images require additions on the engine side (Q1). Until then, create conditioning in PyTorch and pass it with `H3_TEXT_ROWS_FILE`.
2. **H3's `<d>` and `</d>` are special tokens (151669, 151670).** They are added by H3's tokenizer configuration (`tokenizer_config.json`). This was the reason for the "engine's row count is 1–2 fewer" in A.8 item 3 (`<d>` is 1 row, `</d>` is 1 row).
3. **Plain Qwen3-VL cannot distinguish these two.** In the embedding table, 151669 and 151670 are unused rows with identical content (norm 0.36. Ordinary rows are 1.49). So two treatments are tried when feeding the small model: (a) feed as-is, (b) replace with the opening quote "“" and closing quote "”" (both are 1 token, so rows stay one-to-one). (b) aims to let the small model read "this is spoken language".

**Tools** (`qwen35-q0` worktree. Uncommitted)

| Tool | What it does |
|---|---|
| `tests/text_rows_batch.c` → `build/bin/h3_text_rows_batch` | Continuously writes conditioning and token numbers for many prompts with the engine's 32B. Skips ones already done |
| `tools/qwen35_phase0/corpus.py` | Creates prompts for alignment from word tables with a fixed random seed |
| `tools/qwen35_phase0/collect.py` | Collects the outputs of selected layers of the small Qwen3-VL (PyTorch. Numbers follow the engine's) |
| `tools/qwen35_phase0/fit.py` | Solves ridge regression with a formula. One layer or multiple layers stacked. λ is chosen with prompts not used for alignment. Prints closeness by category |
| `tools/qwen35_phase0/apply.py` | Creates conditioning for the Q0 cases with the computed matrix and writes it in the form read by `run.py` |

**Prompts for alignment** (first round. 479 prompts, about 56,000 rows. `~/H3MacPi-models/qwen35/fit/prompts`)

| Type | Count |
|---|---|
| 3-part English descriptions (no dialogue) | 115 |
| Same, with English dialogue | 86 |
| Same, with Japanese dialogue (kanji) | 67 |
| Same, with Japanese dialogue (kana) | 48 |
| Japanese sentences | 67 |
| Japanese sentences + Japanese dialogue | 38 |
| Short English | 58 |

- The sentences were made by combining tables of people, places, actions, camera, light, sound, and dialogue. Some combinations are meaningless (the purpose is alignment, so they were left as-is). It is fewer than the publisher's 20,000 and the range of phrasing is narrower. Whether it is sufficient is checked with the 10% not used for alignment and the Q0 cases (different sentences written by hand. Not included in the alignment). If insufficient, increase.
- Inputs with images have not been added yet (text only).

**Alignment method**: The formula is `rows = ((hidden − mean_in) / std_in) @ W × std_out + mean_out`, and the first row is the mean of the 32B first row. The first row is excluded from the alignment (A.8 item 4). What is compared: 2B and 4B, layers (1 layer each, 2 layers, 4 layers), with and without per-channel standardization, and `<d>` treatment (a)(b). The target is 0.957 or above for English text rows, and the closeness of rows in Japanese and dialogue (which could not be measured with Qwen3.5; it can be measured for the first time with this set, which has the same segmentation as 32B).

**Work location** (user instruction the same day): The matrix work (collecting 32B conditioning, collecting small-model features, solving) is done in a separate session on the M4 Max. The handoff package is `~/H3MacPi-models/qwen35/handoff/` (patch, procedure document, copy of the plan, conditioning for verification), and the procedure is `plans/QWEN35_FIT_HANDOFF.md`. Added `fit_all.sh` to run all stages in order, and `compare_rows.py` to compare conditioning between the two Macs. The conditioning collection reserved on this Mac (M5) was canceled. The M5 handles the rest of Q0b and generation and listening with the matrices brought back.

The tools were run on small data of 8 test cases (895 rows) (CPU. The numbers are meaningless). The engine's tokenizer and transformers reading the H3 tokenizer folder matched in token count for all 8 cases.

`h3_text_rows_batch` was run on 17 test cases after Q0b generation. The 8 text-only cases were identical bit-for-bit with the existing dump (`H3_TEXT_INPUT_DUMP`). Time was about 5.6 s per prompt alone (around 125 tokens), and collecting 496 on the M5 would take 45–50 minutes. The conditioning collection (`fit1.sh`) that was supposed to be canceled had not stopped and ran at the same time as the 17 test cases, so during that time it dropped to 27 s per prompt. It was noticed and stopped (29 prompts remain in `fit/rows32`. It can resume from there).

**32B handoff** (user notice the same day): The 32B on this Mac has been handed over to the M4 Max Mac Studio. Everything from conditioning collection to solving the matrix is done over there. The 29 prompts of conditioning remaining on this Mac (`fit/rows32`) are not used.

**Verification that the engine can read it** (same day. A trial 1-layer matrix was made from the 29 prompts remaining on this Mac. The closeness numbers are meaningless): The matrix written by `fit.py` (layer 24, with `tap`) was passed as-is to the engine's `H3_TEXT_PROJECTION` path (`build/bin/h3_text_projection_embed`).

| What was verified | Result |
|---|---|
| Can the matrix file be read? | Yes (tensor names, F32, `tap`). No conversion needed |
| Can the Qwen3-VL-2B (width 2,048 / 28 layers) folder be read? | Yes. In the Hugging Face distribution form as-is |
| Can the Qwen3-VL-4B (width 2,560 / 36 layers. Weights split in two) folder be read? | Yes |
| Token numbers | Same as when 32B conditioning was written |
| Difference between engine and PyTorch (`apply.py`) conditioning (e3, j1, 2B and 4B) | Median per-row relative difference 0.75–0.84%, max 1.3–4.0%, minimum cosine 0.9992. Same magnitude as the November 18 measurement (BF16 rounding difference) |
| First row | Identical bit-for-bit |

- **A 1-layer, no-normalization matrix can be used for generation with either 2B or 4B without engine additions** (text-only generation. Sentences with `<d>` are currently refused by the setting).
- The trial matrix and features were deleted.

**Comparison baseline** (same day. `tools/qwen35_phase0/baseline.py`. Same definition as the `fit.py` report: per-row cosine, excluding the first row and `<d>`/`</d>` rows, with dialogue inside measured separately. Qwen3.5 has different segmentation from 32B, so only rows with matching character positions are compared. The proportion of paired rows is also written)

| Case | Paired rows | 9B + projection + LoRA | 9B + matrix | 2B + matrix | How it sounds (user) |
|---|---|---|---|---|---|
| e3 (long English description) text rows | 115/115 | 0.957 | 0.926 | 0.914 | — |
| e1 (English, 9 tokens) | 8/8 | 0.795 | 0.809 | 0.789 | — |
| e2 (English, 23 tokens) | 22/22 | 0.886 | 0.864 | 0.826 | — |
| j1 (Japanese sentence) | 21/28 | 0.858 | 0.635 | 0.721 | — |
| j2 (Japanese short sentence) | 12/14 | 0.813 | 0.619 | 0.712 | — |
| Inside d1's dialogue (English) | 9/11 | 0.935 | 0.869 | 0.859 | All 3 audible (the 2B changes the manner of speech) |
| Inside d2's dialogue (kanji) | 7/13 | 0.866 | 0.783 | 0.725 | All 3 differ |
| Inside d2k's dialogue (kana) | 6/12 | 0.853 | 0.789 | 0.720 | LoRA correct, 9B + matrix partly missing, 2B more missing |
| Outside d1/d2 dialogue | 127/130, 259/264 | 0.970, 0.965 | 0.945, 0.935 | 0.939, 0.925 | — |

- **Closeness inside dialogue agrees with the order of how kana dialogue sounds** (0.853 correct, 0.789 partly missing, 0.720 more missing). **The guideline for a self-computed matrix is 0.85 or above inside kana dialogue**. However, with kanji dialogue, 0.866 still misread. Closeness inside dialogue is measured only on about half the rows where segmentation matches (kanji has many characters split into bytes and does not pair).
- The small Qwen3-VL has the same segmentation as 32B, so `fit.py` can measure all rows inside dialogue. The values above are to be seen as comparing a subset.

**Expanding kanji dialogue into kana: prototype of option B** (same day. `tools/qwen35_phase0/kana.swift`. Convert the OS `CFStringTokenizer` romanized reading to hiragana with `CFStringTransform`. Expand only words containing kanji; leave kana and punctuation as-is)

With 30 dialogue prompts for alignment and j1's sentence (the kana I wrote), 27 of 31 matched.

| Differences | OS result | Kana I wrote | Assessment |
|---|---|---|---|
| ashita no asa, eki de matte imasu | asu no asa | ashita no asa | Both are correct readings. In spoken language, "ashita" |
| daijoubu, ashita made ni naoshimasu | asu made | ashita made | Same as above |
| bangohan, ato juppun de dekiru yo | juufun | juppun | Misreading ("juppun" can also be read "juubun", so context decides) |
| otanjoubi omedetou | otanjouhi | otanjoubi | Misreading (dropped rendaku) |

- **Clear misreadings were 2 of 31.** The remaining 2 pass as speech with either reading.
- When the 9B was asked to do the same, all 4 tried were correct (language response comparison). In the OS results, 1 of those 4, "ashita", became "asu".
- Option B assumes showing the expanded result to the user so it can be corrected (§4.4). Differences like the 4 above are corrected there. It has no dictionary, needs no model, and finishes instantly.

**Running the brought-back matrix through generation**: `tools/qwen35_phase0/keys_gen.sh <matrix> <name> <Qwen3-VL folder>` does conditioning creation (PyTorch. Also with dialogue), 5 generations (d1, d2, d2k, e3, j1, about 1 hour), frames, and videos with sound (32B, 9B + projection + LoRA, and that matrix side by side).

**Mac Studio results** (arrived in the shared folder on 2026-11-28. Copied to `~/H3MacPi-models/qwen35/m4/`. Their explanation is `m4/README.md`)

- The first round followed the procedure document (496 prompts, 55,948 rows). The second round added the format of MiniMax H3's official writing guidelines and narrative prose like what one types in the app, expanding to 1,996 prompts and 276,368 rows (`m4/tools/corpus2.py`).
- The 32B is the same file as on the M5 (SHA-256 match). The 14.58 GB version imported by the app on the M4 Max is different, and conditioning differs by about 6% median, they said.
- Their first candidate is round 2's **Qwen3-VL-4B, layer 28 (1 layer, no normalization)**. It can be read as-is by the current engine's `H3_TEXT_PROJECTION`.
- **The test cases were not a clean test.** My word table (`corpus.py`) included parts of j1's sentence, d2's dialogue (meaning "It's hot, be careful") and its kana version, and e3's pottery workshop. Round 2 also includes round 1's 496 prompts. Their report's `q0_j1`, `q0_d2`, and `q0_d2k` come out high.
- The 10% not used for alignment (`held …`) are sentences made from the same templates, so they come out 0.03–0.05 higher than the hand-written test cases (English narrative 0.966 vs. `q0_e3` 0.919). Measuring with hand-written sentences is correct.

**Comparison on new sentences that contain no words used for alignment** (M5. `fresh/`. 15: 4 Japanese dialogue in kanji and kana, 4 Japanese sentences, 2 English sentences, 1 English dialogue. Verified that no word appears in `corpus.py` or `corpus2.py`. `tools/qwen35_phase0/fresh_compare.py`. Values are the median cosine with 32B rows. 9B + projection + LoRA is measured only on rows with matching segmentation, so the matrix values on the same rows are listed)

| What rows | 9B + projection + LoRA | 4B layer 28 (round 2) | 4B 4 layers (round 2) | 4B layer 28 (round 1) | 2B layer 20 (round 2) |
|---|---|---|---|---|---|
| English narrative (outside dialogue in 5 descriptions with dialogue) | **0.964–0.967** | 0.936–0.946 | 0.941–0.951 | 0.926–0.944 | 0.923–0.938 |
| 2 short English sentences | **0.897, 0.922** | 0.889, 0.865 | 0.894, 0.890 | 0.877, 0.866 | 0.891, 0.882 |
| 4 Japanese sentences | 0.844–0.870 | **0.892–0.916** | **0.893–0.916** | 0.885–0.918 | 0.882–0.907 |
| Inside Japanese dialogue, 4 kanji | 0.831–0.894 | 0.820–0.906 | 0.633–0.913 | 0.809–0.907 | 0.791–0.888 |
| Inside Japanese dialogue, 4 kana | 0.839–0.856 | 0.833–0.866 | 0.802–0.886 | 0.803–0.874 | 0.820–0.850 |
| Inside English dialogue | **0.893** | 0.829 | 0.823 | 0.778 | 0.800 |

- **Japanese sentences are closer with the matrix** (0.03–0.06 higher). With the same segmentation as 32B, this is seen as the effect of including Japanese in the alignment.
- **English is closer with 9B + projection + LoRA** (0.02–0.03 in narrative, 0.06 inside dialogue). This agrees with the Mac Studio's assessment that it is near the limit of linear mapping.
- **Inside Japanese dialogue, they are roughly even.** It goes up and down by case, and the 4-layer version deviates greatly in some cases (0.633). Since only about half the rows pair (7–11 rows), do not decide from numbers alone.
- Round 2 is better than round 1 (effect of expanding prompts). The 2B is slightly lower than the 4B.
- Generate and listen: new dialogue (kanji, kana), English dialogue, and Japanese sentences with 32B, 9B + projection + LoRA, and 4B layer 28 (`logs/batch8.sh`. 14 videos).

Results will be written below this.

#### Videos made with the 4B layer 28 matrix (2026-11-28, batch8)

Made 4 new sentences and d2/d2k in 3 ways: 32B, 9B + projection + LoRA (v2), and the 4B layer 28 matrix (round 2) (20 steps, no images). Videos are `q0/review/vl4b28_<case>.mp4`, and 6-frame sheets are `q0/sheets/<case>_vl4b28.png`. The results of listening to the audio have not been written yet. What was found from the pictures is as follows.

| Case | Picture with the 4B layer 28 matrix |
|---|---|
| tstation / tstationk / tenl (handing a box at the station, dialogue in kanji, kana, English) | All 3 preserve the motion (stop and turn around, hold the edge of the box). In some cases the camera direction is opposite to 32B. The duffle coat becomes a jacket with a fur-trimmed hood (tstationk, tenl). |
| d2 / d2k (miso soup) | Ladle from the pot into a bowl and offer it toward the viewer. The "put miso soup into the pot" motion that occurred with the 2B matrix does not appear. |
| tja1 (Japanese sentence, flower shop after closing) | **Deviates.** Only a boy stands in front of the shop at night; there is no apron, bucket, rain, or flowers. Meaningless katakana appears on the signboard. v2 is closest (young man in an apron, bucket, rainy window). 32B is also a woman, shot from inside the shop. |

tja1, in closeness to 32B (median of rows), was 0.916 for the matrix and 0.870 for v2, so the matrix was higher. Even so, the picture with v2 is closer to the sentence. Per-row closeness numbers alone cannot decide which follows the sentence.

Listening results (user, 2026-11-28):

| Case | 32B | 9B + projection + LoRA | 4B layer 28 matrix |
|---|---|---|---|
| tstationk (kana) | Correct | Correct (intonation changes) | Correct (intonation changes) |
| tstation (kanji) | — | "mousu, omokattara, hanbumosu yo", the latter part fast | "ramoko, omokattara, hanbun motsu yo", only the first word wrong |
| tenl (English) | Clear | Fast, no audible errors | Fast, no audible errors |
| d2k (kana) | Correct | Correct (manner of speech changes) | Correct (manner of speech changes) |
| d2 (kanji) | — | Same error as before | "ai kara ki o tsukete ne", more correct than the projection |
| tja1 (no dialogue) | Cannot understand what is being said | Same | Same |

- **Kanji dialogue is read more correctly by the matrix in both cases than by projection + LoRA.** With the same tokenizer as 32B, this is seen as the effect of including Japanese in the alignment. Kana dialogue is correct in both.
- English dialogue is faster than 32B in both. There is no difference in this respect.
- The dialogue I wrote for the 3 station cases is odd. The person holding the box says "I'll carry half". All 3 compared ways use the same sentence, so it does not affect the comparison, but when writing dialogue cases next time, match the speaker and the content.
- tja1 has no dialogue. The voice produced is meaningless in all 3 ways, and is not a difference between encoders.

#### Sentences without dialogue, with the matrix alone (2026-11-28, batch9)

Made 5 new sentences with only the 4B layer 28 matrix (`logs/batch9.sh`, `q0/review/vl4b28_sentences.mp4`). Not made with 32B or v2.

| Case | Closeness to 32B (median) | Picture |
|---|---|---|
| tja2 music room, schoolgirl with glasses plays trumpet, afternoon sun and music stand shadows | 0.900 | Deviates. Only afternoon sun on the floor and the shadow of a long-haired person. No room, trumpet, or glasses. |
| tja3 morning market, fisherman with twisted headband lifts a sea bream, applause | 0.881 | Deviates. Four children in yukata stand by the water. No fisherman or sea bream. |
| tja4 on a bench at a wooden station building, grandfather and grandchild with mandarin oranges | 0.892 | Half. A boy eats a mandarin orange on a bench in front of a wooden wall. The grandfather is absent. |
| ten1 juggler in a striped vest, 5 glowing clubs, crowded pier, seagulls | 0.889 | Mostly matches. A street performer in striped clothes throws glowing objects, with a large crowd and seagulls by the sea. The vest becomes a striped top and bottom, and the camera does not rotate. |
| ten2 in a dark observatory, an astronomer turns a brass focus handle and leans back | 0.865 | Matches. In a dark dome, a woman turns the knob of a large telescope and leans back. |

- **Japanese sentences: together with tja1, only 1 of 4 is half right.** Both English sentences match. All Japanese sentences become anime-style (tja1's 32B is the same, so it may be an H3-side tendency).
- The median closeness is higher for Japanese sentences than English. This number does not indicate whether the picture follows the sentence. Even in deviating cases, p10 is 0.77–0.80, and only the rows for content words (people, belongings) are thought to deviate greatly.
- To verify, make tja2–4 with 32B and v2 as well (about 10 minutes each × 6).
- If prompt assistance (PROMPT_PLAN) writes the sentence in English and leaves only dialogue in the original language, it does not conflict with the matrix's strengths (English narrative is mostly followed, kanji dialogue is read more correctly than projection + LoRA).

#### Japanese sentences in 3 ways (2026-11-28, batch10)

Also made tja2–4 with 32B and v2 (`logs/batch10.sh`, `q0/review/vl4b28_tja{2,3,4}.mp4`).

| Case | 32B | 9B + projection + LoRA (v2) | 4B layer 28 matrix |
|---|---|---|---|
| tja2 music room trumpet | Deviates. Only afternoon sun on sheet music on a desk | **Matches.** Schoolgirl with glasses plays trumpet, music stand, sunset window | Deviates. Afternoon sun on the floor and a person's shadow |
| tja3 morning market sea bream | Deviates. Only the wall and sign of a fishery cooperative-like building | **Matches.** A fisherman with a headband lifts a large fish, people around laugh (not a sea bream) | Deviates. Four children in yukata by the water |
| tja4 bench at station with mandarin oranges | Half. 3 people on a bench at a wooden station building, no grandfather or mandarin oranges | **Matches.** A grandfather and a boy sit side by side, peel and eat mandarin oranges | Half. Only the boy eats a mandarin orange |

- **32B itself cannot follow Japanese narrative prose.** Including tja1, 32B follows none of the 4 sentences. The matrix was computed to be close to 32B's rows, so it reproduces 32B's weakness as-is.
- **v2 is closer to the sentences than 32B in all 4.** It is thought that Qwen3.5-9B reads Japanese and the projection + LoRA maps it into the shape of English rows.
- Therefore, "closeness to 32B" is not a target for Japanese narrative prose. v2, which produces better pictures than 32B, comes out lower in closeness.
- If the assistance writes narrative prose in English (PROMPT_PLAN), this weakness does not surface with either 32B or the matrix. v2 is advantageous only when receiving prompts written in Japanese.

#### With unquantized 32B (2026-11-28, batch11)

Is 32B's inability to follow Japanese narrative prose due to Q4_K_M? Computed layer 50 rows from the official BF16 32B (`/Volumes/home/MinMax-H3/Ref2VA/text_encoder`, NAS) in PyTorch (`rows_bf16.py`. Read one layer at a time; the NAS is 8.5 MB/s, so 50 layers took 108 minutes), and generated the same with `H3_TEXT_ROWS_FILE` (`logs/batch11.sh`, `q0/review/bf16_japanese.mp4`, `q0/sheets/<case>_bf16.png`).

- **BF16 and Q4_K_M rows are almost the same.** Median 0.9987–0.9988, min 0.979–0.998, first row 1.0000 (tja1–4, ten2). The engine's Q4_K_M 32B reproduces the official weights well.
- **The pictures are also almost the same.** The music room (sheet music on a desk and afternoon sun), morning market (wall of the fishery cooperative building), and station building (3 people on a bench, no mandarin oranges or grandfather) are almost the same down to composition, with only the signboard text differing. Only the flower shop changed composition, becoming a shot from outside the shop on a rainy night, but there is no young man in an apron or bucket.
- **32B's inability to follow Japanese narrative prose is not due to quantization.** H3's 32B (and its training) is weak at Japanese narrative prose. The reason v2 produces pictures closer to the sentence than 32B is thought to be that Qwen3.5-9B reads Japanese and projection + LoRA maps it into a shape close to English rows.

### A.10 2026-11-28 The user's decisions and starting Q1

User instruction (2026-11-28): "Commit and implement so that both A and B can be used. You may download MLX 4bit. Proceed to Q1. The 2B and 4B matrices I made are probably not published yet, so consider uploading them to HF and publishing them."

- Here, A is "4B + self-computed matrix (assuming the assistance writes narrative prose in English)", and B is "9B + projection + LoRA (receives Japanese as-is)". Make both usable in the engine.
- Commits: Q0 tools to the worktree `qwen35-q0` (`e3bc335`), and the plan to `prompt-p0` (`6322f04`). Q1 is the worktree `qwen35-q1` (cut from `qwen35-q0`).
- MLX 4-bit: obtained `mlx-community/Qwen3.5-9B-MLX-4bit` (`938d8919`, 2 files, 5.95 GB) to `~/H3MacPi-models/qwen35/mlx4`.

#### What was added in Q1 (text only)

| Component | Content |
|---|---|
| Mapping file (`h3_text_projection.c`) | Distinguish 3 forms by content. ClipProj (as before), fit.py's `h3macpi_text_ridge_v1` (`layers` sequence, `depth`, `tags` = keep / quotes. Multiply and add per layer. `depth` numbers are after final normalization), Qwen3.5's H3 projection (matrix + Linear/GELU/Linear MLP, no fixed first row) |
| Qwen3-VL path (`h3_text_encoder.c`) | Add up each time through multiple layers. If `tags` is keep, pass `<d>`/`</d>` IDs as-is; if quotes, replace with 4B's own “ ” and pass. ClipProj is refused as before |
| Qwen3.5 encoder (new `h3_qwen35_encoder.c`) | Read the shape from `config.json` and verify with the weight shapes and names (layer type is `linear_attn.*` or `self_attn.*`). Large matrix products on GPU; Gated DeltaNet (short convolution, L2 normalization, state update, gated normalization) and attention with output gate (per-head normalization, RoPE on the first 64 dimensions, causal GQA) on the host in F32 (Accelerate). Round in the same places where the reference (transformers) rounds to BF16. LoRA is added as `B @ A` in F32 immediately after reading a layer, then rounded to BF16. Embeddings read only the prompt rows |
| RMSNorm (F32 weights) | Qwen3.5 normalization multiplies by (1 + w), so added the kernel `h3_rms_norm_f32w_bf16` that accepts F32 weights |
| Tokenizer (`h3_tokenizer.m`) | Distinguish Qwen3.5's segmentation (include combining marks `\p{M}` in the character sequence) by the regular expression in `tokenizer.json` |
| MLX weights | Restore affine quantization (4-bit, groups of 64) row by row. Files converted with mlx-lm hold RMSNorm as 1 + w and convolution as [C, K, 1] (the BF16 version has w and [C, 1, K]). Distinguish by the convolution shape |
| Settings | If `H3_TEXT_PROJECTION_ENCODER` is a Qwen3.5 folder, the B path. Added `H3_TEXT_PROJECTION_LORA`, `H3_TEXT_PROJECTION_LORA_STRENGTH` (also added to the cache key). Stopped refusing dialogue tags in h3.c and moved the refusal to the encoder side (ClipProj only) |
| Tools | `h3_qwen35_embed` (rows for one case), `h3_tokenize` (token IDs), `tools/qwen35_phase0/rows_diff.py`, `tokens_check.py`. Added versions `ev2`, `ev2mlx4`, `evl4b28` to `run.py` for the engine to compute rows |

#### Verification against the reference

| Path | Cases | Result |
|---|---|---|
| A: 4B layer 28 (with `<d>`) | tstation | Median cosine 0.99996, min 0.99962, median relative difference 0.98% |
| A: 4B 0/16/24/36 layers | tstation, tja1 | 0.99996, median relative difference 1.05%, 1.15% |
| B: 9B BF16 + projection v2 + LoRA v2 | e1–e3, j1, j2, d1, d2, d2k, tja1–4, tstation, tstationk, tenl (15 cases) | Token IDs all match. Minimum cosine 0.99989, median relative difference 0.56–0.71%, first row 1.0000 |
| Qwen3.5 tokenizer | Training prompts, new prompts, decomposed combining characters, Hindi, Thai, Arabic, emoji, etc. 520 prompts | All match transformers. The 32B tokenizer also matches all 520 |

- B is about 5 s per case (BF16, reading 20 layers from SSD), and the process's maximum resident is about 7 GB.
- Added reading and refusal of the fit.py format to the unit tests (`h3_tests`).

#### About publishing the computed matrices (2026-11-28, study. Not uploaded)

Read the MiniMax H3 Community License (`LICENSE` of `MiniMaxAI/MiniMax-H3`, revision `6818f6c3`). This is not a legal judgment.

- **I.11 "Model Derivatives" (iii)**: A model made by transferring the patterns of MiniMax H3's weights, behavior, or Outputs to another model, which behaves similarly to H3. Examples given are distillation, methods using intermediate representations, and training on synthesized Outputs. A matrix aligned to 32B rows can be read as falling under this.
- **V.3**: MiniMax H3's Works and their Outputs must not be used to improve AI models other than MiniMax H3 and its derivatives. The matrix brings Qwen3-VL-4B closer to the H3 encoder, and may touch this clause. Whether the derivative exception extends to this form cannot be determined from the text.
- **I.3, I.5, V.4**: Use and distribution only within the "Applicable Territory". The EU, UK, South Korea, and US are excluded. Public Hugging Face repositories can be obtained from excluded regions as well.
- **If distributing**: A copy of the license (III.1), `NOTICE` (the standard text in III.4), and conditions binding recipients to Chapter V and Appendix A (usage restrictions) (V.2). Do not add other conditions (Apache-2.0 etc.) (end of III).
- The publisher's `Alissonerdx/TE-PK-Minimax-H3` etc. are published under Apache-2.0, but that is not grounds for it being permitted.
- Options: (1) ask MiniMax for permission and then publish, (2) publish under the H3 license with a copy of the license and NOTICE, as a limited release requiring agreement to the conditions (territory restrictions cannot be technically enforced on Hugging Face), (3) do not publish the matrices, and publish only the method (`corpus.py`, `collect.py`, `fit.py`. My own code that does not contain H3 outputs), with each person computing it in their own environment. The decision is left to the user.

#### Publication format (2026-11-28, user instruction "Match the already published format, also consider whether it can be used in ComfyUI. Of course, assuming it will be downloaded and used in H3MacPi")

- **Match the format to Plato's Key v3** (same as the Qwen3.5 one in `Alissonerdx/TE-PK-Minimax-H3`. `R`, `donor_mean`, `target_mean`, `scale`, metadata `format: platos_key_v3_streaming_ridge`, `method: ridge`, `donor_model`, `donor_layer`, `donor_num_layers`, `target_layer: 50_unnormalized`, etc.). fit.py's standardization can be folded into `R`, so the computation is the same (`tools/qwen35_phase0/to_pk.py`. Compared the written file with the original matrix, relative difference 5e-8). What was added is only the 32B first row `sink_out` (an extra tensor), `h3macpi_tags: keep`, `standardized_folded`, and other metadata.
- **The engine reads Plato's Key v3** (`h3_text_projection.c`). `donor_layer` is the transformers `hidden_states` index (negative counts from the end. -1 is after final normalization). The publisher's Qwen3.5 matrix can also be read as-is. From the 4B matrix converted to PK form, the engine produced the same rows as the original matrix (tstation, max relative difference 0.04%).
- **Placement and names** follow the publisher: in the family folder (`qwen3-vl/`), `minimax_h3_32b_pk_ridge_qwen3vl_4b.safetensors`, `…_2b.safetensors` (52 MB, 42 MB). Draft is in `~/H3MacPi-models/qwen35/publish/draft/` (README.md, NOTICE, SHA256SUMS. A copy of LICENSE is not placed yet).
- **Whether it can be used in ComfyUI has not been verified.** What was found from the README and documentation of the node (`alisson-anjos/ComfyUI-H3-Text-Encoders`): keys are placed manually in `ComfyUI/models/clip_projections/` (no automatic fetching). The donor is ComfyUI's CLIPLoader (Qwen3.5, Gemma 4, etc.) or a loader that reads transformers models. Prompts are used as-is without a template. The first row is by default replaced by the node's own value (`inject_token0_sink`). What is unknown: whether Qwen3-VL can be a donor, whether intermediate layers (`donor_layer` 28, 20) can be taken without final normalization (the node says it applies RMSNorm to hidden states), whether an extra `sink_out` is allowed, and how `<d>` is split (transformers' Qwen3-VL tokenizer has no `<d>`, so it splits into 3 tokens as characters. The matrix was aligned with special token IDs). Since the policy is not to read the node's code (GPL-3.0), verifying requires installing ComfyUI and the node and actually running it (downloading requires permission).
- **Fetching in H3MacPi** (Q3): Fetch the matrix from the published repository with fixed revision and SHA-256, and fetch the donor as Qwen's official `Qwen/Qwen3-VL-4B-Instruct` (BF16, 8.88 GB) as-is. To make it smaller, add MLX affine quantization loading to the Qwen3-VL path (already added to the Qwen3.5 path). Quantized donors change hidden states, so compatibility with the matrix must be measured again.
- **The license issue remains** (section above). Matching the format does not change the I.11, V.3, V.4 problems. Upload after the user decides how to handle the license.

#### MLX 4-bit 9B (2026-11-28)

- The engine's reading is correct. Relative to the computation restoring the same MLX weights in PyTorch (`mlx_state.py` → `encode.py --weights`), median relative difference 0.63–0.76% (e3, j1, d2).
- The quantization difference itself is large. Weights differ from the BF16 version by 9.3% (median). Rows have median cosine 0.995–0.997 with the BF16 version and median relative difference 8–10%. GGUF Q4_K_M 9B was 0.9993, 4.1% (d2).
- Video (`q0/review/q1_mlx4.mp4`, `q0/sheets/{d2,tja2}_mlx4.png`): the sentence content is preserved. d2 has the grandmother ladling miso soup and offering it in the same kitchen. In the music room too, the schoolgirl with glasses plays the trumpet. Composition and light differ from the BF16 version. The dialogue audio awaits the user's confirmation.
- History record: the first 2 videos deviated in scene. The cause was my build error: the regular expression of `make … | grep` errored and make stopped partway, so only `h3_generate_cli` remained before the normalization fix (it added another 1 to MLX's 1 + w). After rebuilding, the rows in generation matched the standalone tool's rows exactly. The old 2 videos were kept as `ev2mlx4_stalebinary.*`.
- The tokens counted by the generation plan remain H3's tokenizer (a warning appears that the count differs for Qwen3.5). As the rest of Q1, align the plan's counting with the encoder.

#### H3's text encoder is Qwen3-VL-32B-Instruct itself (2026-11-28)

User question: "In the adjustment to match H3's input, aren't you only matching the output of the text encoder, and using H3's output only for confirmation? License-wise, shouldn't it be matched to Qwen?"

- Verified (Hugging Face API file list. Weights not obtained): the 14 safetensors in `MiniMaxAI/MiniMax-H3`'s `Ref2VA/text_encoder` and `FL2VA/text_encoder` are all identical in size and SHA-256 to those of `Qwen/Qwen3-VL-32B-Instruct`. `model.safetensors.index.json`, `config.json`, `tokenizer.json`, etc. are also the same. Only `tokenizer_config.json` differs (MiniMax added tags such as `<d>`). MiniMax's model card also says "use the pretrained Qwen3-VL-32B weights as-is and pass the output of layer 50" and "added special tokens such as `<d>` to the tokenizer configuration". In the local GGUF embeddings too, the `<d>` and `</d>` rows are the same size as other unused rows (norm 0.50–0.51), with no trace of training.
- Therefore, what the matrix aligns to is the output of layer 50 of Apache-2.0 Qwen3-VL-32B-Instruct, and the sources are Apache-2.0 Qwen3-VL-2B/4B. The output of the H3 video model (DiT) is used only to look at and listen to the resulting matrix for confirmation, and is not in the matrix values. As the user sees it, aligning to Qwen's side (Apache-2.0) is the right approach. The reading of I.11 and V.3 in the previous section was a concern based on thinking that the 32B had been modified by MiniMax, and is withdrawn.
- Remaining details: (1) the `<d>`/`</d>` IDs (151669, 151670) come from MiniMax's tokenizer configuration. They are only a numbering convention, not values, and the matrix was aligned with the 4B output passed through those IDs. (2) The prompts used for alignment followed the format of MiniMax H3's writing guidelines (field names, shot separators, dialogue notation), but the sentences were made from my own word tables (`corpus2.py`). (3) This is not a legal judgment.
- The draft README was changed to Apache-2.0, `base_model` was added as Qwen3-VL-32B-Instruct, and it was written that the H3 encoder is the same as Qwen's release and that there is no relationship. MiniMax's NOTICE was removed.

#### Published (2026-11-28)

User instruction: the 4B and 2B matrices and the multi-layer matrix, account kamahara, repository name as recommended (`Qwen3-VL-PK-MiniMax-H3`). Write in the model card that Plato's Key was made with a model having the same vocabulary and tokenizer as the H3 text encoder, an implementation example using multiple layers, that it has not been tried in ComfyUI, and that it has been tried only in the Mac-only H3MacPi.

- **`kamahara/Qwen3-VL-PK-MiniMax-H3`**, revision `7fd37b0104f3f8ed055de9b50946be33554a843a`, public, Apache-2.0.
- Files: `qwen3-vl/minimax_h3_32b_pk_ridge_qwen3vl_4b.safetensors` (52 MB, SHA-256 `ae622995…`), `…_qwen3vl_2b.safetensors` (42 MB, `0d2120d3…`), `…_pk_ridge_4layer_qwen3vl_4b.safetensors` (210 MB, `6d450d2c…`), `examples/encode_prompt.py`, `SHA256SUMS`, README. After uploading, confirmed that the LFS SHA-256 on the distribution page matches local.
- The multi-layer matrix adds `donor_layers` (a JSON array) to the Plato's Key v3 notation. The engine reads it.
- `examples/encode_prompt.py` (transformers. Adds H3 tags to the Qwen3-VL tokenizer in H3's order) was verified to produce the same token IDs and median row cosine 0.99996 as the engine (1-layer and 4-layer 4B, tstation).
- Confirmation in ComfyUI will be done by the user on another CUDA machine.
- H3MacPi fetching (Q3) is fixed to this revision and SHA-256.

#### Completion of Q1 (2026-11-28)

Q1 completion criteria in §6:

| Criterion | Result |
|---|---|
| Difference from reference (median per-row relative difference below 1%, cosine 0.999 or above) | B (9B BF16 + projection + LoRA): 0.56–0.71% over 15 cases, min 0.99989. B (MLX 4-bit): 0.63–0.76% against a reference with the same weights. A (4B 1 layer): 0.98%, 0.99996. A (4B 4 layers) is 1.05–1.15% (because it passes 36 layers. Cosine 0.99996). The publisher's Qwen3.5-2B matrix is also 1.1%, 0.99995 |
| The conditioning of 32B and P-H3-Image without settings matches byte-for-byte before and after the change | Matches (compared `tstation`, `ten1`, `tja1`, `h3_image_text_embed` built at `e3bc335` and this version) |
| `make test` | Passes (exit code 0. The 4 new settings are also included in the test that they have descriptions and are read) |

- The tokens counted by the generation plan are now counted with Qwen3.5's own tokenizer for Qwen3.5 (d2: 280. With H3's tokenizer, 282).
- Remaining (Q2 onward): images (B's vision tower and the image part of LoRA; A is text only, and image rows are outside the matrix), memory plan text encoder stage values (currently the 32B formula. For the 9B, estimated 8.5 GiB, measured process resident about 7 GB), layer prefetch (currently read one layer at a time in order. About 5 s per case with the BF16 9B), MLX weights in the Qwen3-VL path.
- Branch: `qwen35-q1` (worktree), last commit.

### A.11 2026-11-28 Q3 (app, text-only A and B)

User instruction: "Do Q3 first, proceed with A and B text-only" "As text encoder options, besides Qwen3.5, make the created Qwen3-VL-2B/4B matrices usable". Branch `qwen35-q3` (worktree).

- **Engine** (`1b8f2a1`): Receive the lightweight encoder through `h3_params` fields (`text_projection`, `text_encoder_directory`, `text_encoder_lora`, `text_encoder_lora_strength`). When absent, read the `H3_TEXT_PROJECTION*` environment settings (diagnostic). Generation, plan token count, and conditioning cache key see the same selection (`h3_text_projection_choose`). A model folder without `FL2VA/text_encoder` can be opened; generation is possible with a lightweight encoder, and if absent, it is refused with a reason (verified with a folder excluding 32B). Also reads Plato's Key multiple layers (`donor_layers`) (`bfa278f`).
- **Fixed table** (`TextEncoderCatalog.swift`, generated by `tools/qwen35_phase0/encoder_catalog.py`): revisions, sizes, and SHA-256 for 30 files in 6 repositories. Computed from local files and compared with Hugging Face's listing for that version (SHA-256 for LFS, size for small files).
- **App** (`e5373e3`): In the "Basic" section of advanced settings, "Text encoder" (Standard / 4B + matrix / 4B + matrix (4 layers) / 2B + matrix / 9B + projection + LoRA / 9B 4-bit + projection + LoRA). "Prepare…" shows the license, downloads the fixed version, verifies it, and writes `H3_TEXT_ENCODER_PROVENANCE.json` (location `Application Support/H3MacPi/TextEncoders/<repository name>/`. Can be changed with `H3_TEXT_ENCODER_DIR`). The selection is kept in the project, preset, and video record. Before preparation, or when images, references, continuation, chained generation, or audio specification are present, generation is not started and the reason is shown. The API is `GET /api/text-encoders`, `POST /api/text-encoders/setup`, `text_encoder`. Japanese and English strings, API documentation, `THIRD_PARTY_NOTICES`.
- **Verification in the app** (launched pointing at a test folder):
  - Preparation: For the main models (4B, 9B), only verification against local copies; the matrices (`kamahara/Qwen3-VL-PK-MiniMax-H3`, 0.3 GB, 40 s) and projection/LoRA (`Alissonerdx/Qwen3.5-9B-Minimax-H3`, 0.5 GB, 64 s) were actually downloaded, and verification and recording completed.
  - Generation: the station case with 4B + matrix, and the flower shop case (Japanese narrative) with 9B + projection + LoRA. The 9B follows the sentence (young man in an apron, bucket, rainy glass).
  - Refusal: with the first image, and 2B before preparation.
  - Not yet: looking at the app UI by eye, preparation of 2B and MLX 4-bit (downloading the main model), and model import in a configuration without 32B (currently the import UI requires 32B).
- **English comparison** (user request. d1 "Good morning! Your coffee is ready."): 32B, Qwen3.5-9B + publisher's matrix (`pk9`, made earlier), and Qwen3-VL-4B + matrix (newly made with the engine, `evl4b28`) side by side at the same seed (`q0/review/english_coffee_3encoders.mp4`, captions in English). All 3 are the same scene (a barista offers a paper cup and smiles). For the publisher's 9B matrix too, the engine's rows match PyTorch (median cosine 0.99993, relative difference 1.4%).

#### Results of verification in ComfyUI (stages 0 and 1, 2026-11-28, CUDA machine)

- Stage 0 (transformers only): all 15 ways (5 cases × 3 matrices) passed. Token IDs match, median cosine 0.99994–0.99996, relative difference 1.0–1.3%.
- Stage 1 (ComfyUI-H3-Text-Encoders' "Load Any HF Text Encoder"): all 3 can be read. Layers are as the file values, no normalization. Sentences without dialogue match H3MacPi rows except for the first row (0.99994–0.99996). For sentences with dialogue, the plain Qwen3-VL tokenizer splits `<d>` into characters, so rows shift by 2 (0.77–0.85). The first row is replaced by the node's own value (1 layer: same direction, norm 16,021 vs. 15,567. 4 layers: direction reversed, cosine −0.95).
- Candidate remedy: H3's `tokenizer_config.json` is just Qwen3-VL's with 7 tags added. With a file adding the 7 to Qwen3-VL's configuration (`comfy_check/donor_tokenizer_h3/`), it was verified on the M5 that all 5 cases produce the same token IDs as H3MacPi. Asked the CUDA side for stage 1b (run the node with this file) and stage 3 (video) (`plans/QWEN35_COMFY_CHECK_ADDENDUM1.md`).

#### ComfyUI stage 1b and model card update (2026-11-28)

- Stage 1b (CUDA machine): Replacing the original model folder's `tokenizer_config.json` with the replacement file and specifying that folder in "Load Any HF Text Encoder"'s `hf_repo_id_override` made the row count for dialogue sentences the same as H3MacPi, with median cosine 0.99994–0.99996 for rows excluding the first (4B 1-layer and 4-layer, 4 cases). The only remaining difference is the first row (1 layer: norm 16,021 vs. 15,567; 4 layers: direction reversed, −0.948). The 2B was only the first run without replacement. Video (stage 3) was not performed because the CUDA machine lacks H3 itself.
- On the user's instruction "Update the HF model card based on this", updated `kamahara/Qwen3-VL-PK-MiniMax-H3` (revision `f82b6cb3d2e6a3f57b05dbd4020a36685e425954`). Added the ComfyUI section (procedure, results table, deviation without replacement, first row, that it cannot be read with Patch CLIP or ClipProj, video unconfirmed), and added `tokenizer/tokenizer_config.json` (Qwen's configuration with H3's 7 tags added in H3's order). The 3 matrices are unchanged, so the app's fixed `7fd37b01` can remain.

#### Import without the standard text encoder (2026-11-28)

User instruction "Proceed with import and UI verification without placing 32B".

- Added "Do not include the standard text encoder (Qwen3-VL-32B)" to the import UI (created from GGUF), the download UI (fetch GGUF parts and create), and the API (`POST /api/models/import`'s `without_text_encoder`). When selected, it does not request the 32B GGUF or the image part, does not copy from the base model, and does not create `FL2VA/text_encoder` (or `Ref2VA/text_encoder`). It also does not require the base model to have 32B. Model details show "Not included (with a lightweight text encoder…)".
- In response to the user's question "What does the 'do not include text encoder' option mean?", changed the display to "Do not include the standard text encoder (Qwen3-VL-32B)".
- Verified in the app: imported a model without 32B via API (`FL2VA` has no `text_encoder`), and selecting that model stops at the guidance text with the standard setting.

#### Remaining Q3 work (2026-11-28)

- **Memory plan** (`15cd6db`): Measured the maximum resident of lightweight encoders (with the engine's tools). Qwen3-VL-4B + matrix 1.9 GB (4 layers 2.2 GB), 2B 1.2 GB, Qwen3.5-9B + LoRA 4.2–7.1 GB (both BF16 and MLX 4-bit. Varies with token count and overlap of allocations). The plan uses these (small Qwen3-VL: 0.75 GiB from weight size + 1/7; Qwen3.5: 7.5 GiB; matrix: 1.5×). Peaks of the small generation plan: 4B and 2B are the video decoder (5.2 GiB), 9B is 8.0 GiB, 32B remains 8.5 GiB (prefetch 3 layers).
- **Large main model download**: Actually fetched Qwen3-VL-2B-Instruct (4.26 GB) from the app, and verification and recording completed (485 s).
- **H3 Image**: Sharing candidates are only video models that have files in `FL2VA/text_encoder` (`SharedTextEncoder.candidates`). Models without 32B are not candidates, and no change is needed.
- **Existing behavior**: The conditioning of 32B and P-H3-Image without settings matches byte-for-byte before Q1 (`e3bc335`) and the current Q3 version (`tstation`, `ten1`, `tja1`). `make test` passes.
- **Q3 completion criteria in §6**: In an environment without 32B, video can be generated with only the lightweight encoder (verified). The encoder can be understood from the record (`draft.textEncoder`, verified). Existing model behavior does not change (as above). Remaining is actually fetching the 9B BF16 (19.3 GB) and 4B (8.9 GB) main models (not done due to insufficient free space. The mechanism is the same as 2B).

### A.12 2026-11-29 Q2 (with images, B's BF16)

- **Engine** (`qwen35-q2`, `22dcf9c`): Made the existing 32B vision tower implementation read Qwen3.5's vision tower (27 blocks, width 1152, no deepstack, output 4096) (distinguish deepstack by weight names, and add a hook that adds LoRA each time a linear layer is read). The layout follows H3 projection training: for each image, "`<Picture n>: `", `<|vision_start|>`, image rows, `<|vision_end|>`, then the sentence. Positions follow Qwen3.5's `get_rope_index` (image rows on the grid, mrope sections [11,11,10] alternating).
- **Generation path** (`h3.c`): For B (Qwen3.5 BF16), read the first/last images (FL2VA) and reference images (Ref2VA) with Qwen3.5's tower instead of the 32B tower. Image order is the same as 32B. Refused: reference video/audio/RefMod, audio specification, continuation generation, initial latent. MLX 4-bit has a different vision tower weight layout, so images are refused (text only works). A (Qwen3-VL + matrix) remains text only.
- **Verification against the reference** (6 cases, 672×384, wrote out rows during generation and compared): f1 (first image), f2 (first and last), r1–r4 (1–4 reference images); row counts, tokens, and tags match the reference. Median cosine 0.99997–0.99998, median relative difference 0.78–0.87% (same level as text-only Q1).
- **Plan**: The number of sentence rows is counted up to the image rows with Qwen3.5's tokenizer (`h3_qwen35_row_count`). All 6 cases match the actual row counts (392, 785, 314, 592, 852, 1134). The lightweight encoder uses its own vision tower, so the 32B vision tower stage is not counted.
- **Memory and time** (M5, 2 steps before 20 steps, 9 frames): maximum process resident 4.7–5.3 GB (1–4 images. Within the plan's 7.5 GiB). The vision tower takes about 0.5 s per image (reads 0.9 GiB each time), and the language model 5.4–6.6 s (about 5 s text only).
- **Video** (672×384, 124 frames, 20 steps, same seed as the reference-row video `v2.mp4`): f1 (first image) is almost the same as the reference-row video (PSNR 29.3 dB. 32B and the reference-row video are 23.9 dB). r2 (2 reference images) has the same composition and two people, but only the woman's jacket changed (the reference image and reference-row video are beige, the engine's video is the same dark red as 32B. PSNR 22.4 dB, 17.9 dB with 32B).
  - Cause isolation: A video with the engine's rows read from a file matched the engine's video frame by frame (the other row paths are the same). The two videos with only image rows from the engine and only text rows from the engine were both beige and close to the reference-row video (27.3 dB, 29.7 dB). It is not an error in either one alone; the small differences in both (median 0.84%) combined to split the jacket color at this seed. Q4_K_M (row difference about 4%) stayed beige, so the magnitude of the difference alone does not decide it.
- **Verification in the app**: With a model that has 32B (MiniMax-H3 GGUF), generated 9B with 2 reference images via API from a test working project (448×256, 2 s, 8 steps, 66 s). The two people and beige jackets appeared, and `textEncoder: qwen3.5-9b` and 2 references remained in the record. 4B with images and 9B with reference video were both refused with a 409 and reason. Confirmed in the advanced settings UI that no warning appears for the 9B + reference images combination, and checked the explanatory text. Images with a model without 32B (including Ref2VA) have not been tried yet.
- **Existing behavior**: With 32B, rows, tags, and images for images (f2, r2) match the Q0 dump byte-for-byte. `make test` passes.
- **App**: When Qwen3.5-9B (BF16) is selected, first/last images and reference images can be used (reference video/audio/RefMod, continuation generation, chained generation, and audio specification are refused). Other lightweight encoders are text only. Added explanatory text (advanced settings, preparation UI, import without 32B, model details) and the API's `takes_images`.
- **Remaining** (then as below): MLX 4-bit images, and reading the vision tower once per image instead of per image (0.5 s per image).

#### Q2 continued (2026-11-29)

- **Model without 32B**: In a model folder without a text encoder (links except weights), first and last images (f2) and 2 reference images (r2) passed, and rows were byte-identical to the folder with 32B. With the standard encoder, it refuses with "no text encoder".
- **MLX 4-bit images** (`9ad6f82`): The MLX conversion does not quantize the vision tower, and the 333 tensors had the same values as the BF16 version (names are `vision_tower.`, patch embedding in [output, T, H, W, C] order). The tower loading distinguishes both names, reorders only the patch embedding, and passes PyTorch names to LoRA. In 4 cases (f1, f2, r2, r4), it matched the reference computation restoring the same MLX weights (median cosine 0.99997, median relative difference 0.75–0.84%). Maximum process resident 4.85–4.98 GB. r2 at full length preserved the two people, tea, and harbor, but the composition changed (the same tendency as 4-bit text only). In the app too, prepared 4-bit with verification of the fixed version (files linked, no download), and generated with 2 reference images and the first image. The 32B path is byte-identical with images as well, and `make test` passes.
- **Read the vision tower once**: Deferred. Even with 4 images the saving is about 1.5 s, small against a generation of several minutes. It would require restructuring the tower from per-image to per-layer processing, and would also touch the 32B path.

### A.13 2026-11-29 Start of Q4 (broadening evaluation)

User decision (same day): The scope centers on few steps (pi-H3 2 and 4 steps, HyperFlow 6 steps. Dialogue d2, English narrative e3, 2 reference images r2). Make the lightweight encoder usable in H3 Image too. Verify the 4-layer matrix with video and audio as well. Want to be able to attach reference images to 4B + matrix too (do not compute a matrix for image rows; verify with the current matrix in video).

- **RefMod** (`2a0e749`): Made RefMod usable with Qwen3.5. As with the 32B path, do not tag RefMod and count only images. In the app, generated with RefMod placed between 2 reference images, and the RefMod objects (yellow pot, OPEN sign, cup) appeared.
- **Few steps**: Added pi-H3 2 steps (32B, 9B, 4B 1 layer, 4B 4 layers), 4 steps, and HyperFlow's 4B. The videos compared are `q0/review/q4_fewstep_<case>.mp4`. The 9B 4-step and HyperFlow are the Q0 videos (reference rows. Match the engine's rows).
- **4-layer matrix** (20 steps, `q0/review/q4_4layer_<case>.mp4`): In the 3 station cases, the 4-layer version preserved the same composition as 32B (boy on the left, girl holding the box on the right) in all 3 (the 1-layer version had the camera reversed in tstationk). The duffle coat becoming a hooded jacket is the same as 1 layer. Miso soup has the same motion as 1 layer. Japanese narrative (tja1) deviates with 4 layers too.
- **User listening results**: With pi-H3, background noise is noticeable. The error in the station dialogue "omoi kara hanbun motsu yo" (meaning "it's heavy, so I'll carry half") where the person holding the box says it (written in A.9) has not been fixed. → Added cases `tstation2`, `tstationk2`, `tenl2` with the speaker changed to the younger brother (same seed), and remade in 4 ways.
- **4B + matrix image rows** (written out by the engine, median cosine with 32B rows. Image rows are the tag-0 range): In 6 cases, image rows 0.752–0.768, norm larger than 32B (median about 340 vs. 280). The 9B is 0.871–0.903. Text rows for the same cases are 4B 0.868–0.911, 9B 0.925–0.946. A matrix computed on text does not map image rows well. By the user's decision, do not compute a matrix for image rows and verify in video (f1, r1, r2).
- **H3 Image** (`qwen35-q4`, `35bcfec`): Made it possible to select a lightweight encoder in MiniMax H3 Image too (engine, CLI, app's image model selection, API's `text_encoder`). Also allow importing an image model without 32B. English sentences are good in all 3 ways. For Japanese sentences, 32B writes the characters of the sentence into the picture in a broken form, 9B follows the sentence, and 4B becomes an illustration with broken kanji. Reference image editing (make the pot blue) works with 32B, 9B, and 9B 4-bit. When a reference image is attached to 4B, the app shows the reason in red and refuses. Time 21–69 s, memory 32B 8.2–9.3 GB, 9B 3.7–3.9 GB, 4B 2.7 GB. The compared pictures are `~/H3MacPi-models/qwen35/q4image/sheet.png`.
- **Videos that had not been made** (same seed, `q0/review/`): HyperFlow 6-step 4B 4-layer (e3, d2), r2's 4B 1-layer/4-layer pi-H3 2/4 steps and HyperFlow 6 steps (with the matrix's image rows as-is), and the corrected station 3 cases × 32B, 9B, 4B 1 layer, 4B 4 layers (20 steps, about 12 minutes each). Remade `q4_fewstep_<case>.mp4` as a 4-way sequence and added `q4_station2_<case>.mp4`.
- **Pictures of the 3 station cases (speaker corrected)**: In all 4 ways, the younger brother catches up from behind and reaches for one side of the older sister's box. The composition (younger brother on the left) is also the same in all 4. Only 32B preserves the duffle coat; all lightweight encoders have a navy hooded jacket (both 1 layer and 4 layers). The user will listen to the voices.
- **pi-H3 background noise** (audio numerically. RMS of the bottom 10% of frames as the noise floor, proportion of energy by band): It is not due to the lightweight encoder but pi-H3 itself. It appears the same way with 32B.
  - e3 (English narrative): The noise floor is -46 dB at 20 steps and -43 dB with HyperFlow 6, versus -17 dB at pi-H3 2 steps and -21 dB at 4 steps (32B). With 9B and 4B it is also -15 to -18 dB. Overall volume is also 25–30 dB higher.
  - r2: -50 dB at 20 steps, pi-H3 -21 to -32 dB (all 4 ways). d2 (dialogue) differs less (2 steps -46 to -53 dB, 4 steps -29 to -33 dB).
  - The noise is low-frequency: the proportion below 250 Hz is around 10% at 20 steps versus 30–55% at pi-H3 2 steps (e3). Above 8 kHz it is rather less. Unlike the broadband broken form (45 layers in PI_H3 plan 8.14), it is a low hum and an overall volume increase.
  - The volume increase itself in pi-H3 is also recorded in the PI_H3 plan (Sol caution section). Fixing it is outside this plan (the audio stage of pi-H3).
- **4B + matrix images (user decision, 2026-11-29)**: Enabled first/last images, reference images, and RefMod with 4B + matrix (1 layer and 4 layers) (`qwen35-q4`, `f29b7d4`). 2B had not been tried with images, so it remains text only. The "experimental" label remains.
  - App: `takesPictures` is everything except 2B. The API's `takes_images` is the same. Fixed explanatory text (advanced settings, import, model details, download guidance, 4-layer matrix description).
  - H3 Image: Read reference images with 4B's vision tower and map with the matrix (`h3_multimodal_encode_image_edit_projected_bf16`). Editing the pot to blue in the CLI worked the same as 32B and 9B with both 1 layer and 4 layers (1024×1024, 61 s, max 2.7 GB).
  - Plan: The small Qwen3-VL vision tower is counted with the 32B tower estimate (4B tower is at most 0.1 GiB of GPU at 672×384).
  - Verification in the app (development build, working project): A video with 4B and 2 reference images (448×256, 2 s, 8 steps, 46 s) showed the two people, harbor, and cups, and `textEncoder: qwen3vl-4b` and 2 references remained in the record. H3 Image (temporarily registered a test import without 32B) applied the 4B pot edit (60 s). Attaching a reference image to 2B gives a 409 with a reason for both video and image. After the test, restored the user's project and image model registration.
- **pi-H3 audio**: Separate record `plans/PI_H3_AUDIO.md`. By the user's decision, made it the default to align audio to the same time as video (branch `pi-h3-audio`).
- **2B + matrix images (user decision, same day)**: Verified with 2B too and made images usable (`qwen35-q4`, `f665c0a`). Now all lightweight encoders can use first/last images, reference images, RefMod, and H3 Image reference images.
  - Image rows (6 cases, median cosine with 32B): 2B 0.735–0.757, 4B 0.752–0.768. The norm is 434–460 for 2B, larger than 4B (319–368) and 32B (275–283). Text rows are 2B 0.843–0.904 (4B 0.868–0.911).
  - Video (672×384, 20 steps, `q0/<case>/epk2b.mp4`): f1, r1, and r2 have the same shape as 4B. r1, like 4B, starts with a close-up composition where the face is cut off. r2 has two people and beige jackets.
  - H3 Image: The edit making the pot blue worked the same as 32B and 4B (60 s, max 2.7 GB).
  - App (development build, working project): Made a video with 2B and 2 reference images (448×256, 2 s, 8 steps) and an H3 Image edit with 2B, and the record kept 2B and the reference images. The video with this small configuration is blurrier than the same configuration with 4B, and the cup shape tends to break down. After the test, restored the user's project and image model registration.
  - Removed the text-only branch and its explanatory text.
