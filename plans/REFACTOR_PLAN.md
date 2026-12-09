# Refactoring Plan — Move to src, Separate Upscaling, Switchable Design

English | [简体中文](REFACTOR_PLAN.zh-Hans.md) | [繁體中文](REFACTOR_PLAN.zh-HK.md)

Created 2026-11-11 (main e61cc28, immediately after v0.8.1). This document is only a plan; the code has not been changed yet.
[Confirmed] indicates something verified by investigating the repository; [Estimated] indicates an estimate or an unconfirmed expectation.

## 1. Conclusion (first)

- **Moving to src is possible.** Split into 5 folders (core, io, model, gpu, upscale) and put public headers in `include/`. The `#include "h3_x.h"` style is preserved with `-I`, so the source contents stay the same and only `git mv` is needed.
- **Before that, move build artifacts out of the root.** Right now the root has 78 source files mixed with about 200 `.o`, `.d`, and executable files. Most of the clutter is these, and they can be cleaned up more safely than moving sources.
- **Separate upscaling as a "module built in at build time".** Do not make it a runtime-loaded plugin (dylib) (§5.3). Split the engine into `libh3upscale.a`, and make the app an `Upscaler` protocol plus a registry.
- **For the switchable design, place a "table of descriptors" for each axis of switching.** There are 6 axes (§6). Do not abstract down into GPU kernels.
- **The pass condition is the same for all phases: "output does not change by 1 bit".** Changes that alter behavior are not included in this plan.

## 2. Current state [Confirmed]

- **Directly under the root**: 42 C/Objective-C sources, 36 headers, `h3_shaders.metal`, about 55,000 lines in total. There are also 23 Markdown files, `Makefile`, and build artifacts (`.o`, `.d`, `libh3.a`, about 60 test and tool executables) in the same place.
- **Large files**: `h3_gpu.m` 8,243 lines, `h3_shaders.metal` 7,075 lines, `h3_dit.c` 5,313 lines, `h3.c` 3,544 lines. These 4 account for 44% of the whole.
- **Upscale engine side** (`h3_vsr*`, `h3_seedvr2*`, `h3_latent_upscale`; 12 files, about 9,400 lines):
  - References from `h3.c`, `h3.h`, `h3_dit.c`, `h3_host.c`, `h3_plan.c`, and `h3_weights.c`: 0. The public headers are also separate (`h3_vsr.h`, `h3_seedvr2.h`, `h3_latent_upscale.h`). At the C layer it is already separated.
  - The remaining coupling is at the GPU layer: 34 VSR functions and 27 SeedVR2 functions in `h3_gpu.m` (264 lines of mentions), 41 lines in `h3_gpu.h`, 108 lines in `h3_shaders.metal`.
  - They are bundled together in `libh3.a` (`LIB_C` in `Makefile`).
- **Upscale app side**:
  - `VideoUpscaler` is an enum with 9 cases. Case branching appears in 48 places in `VideoUpscale.swift` (1,523 lines), 9 in `ModelManagerView.swift`, and 4 in `GenerationViewModel+API.swift`.
  - Model setup is in 3 files — `SwiftVRModelSetup.swift` (714 lines), `SeedVR2ModelSetup.swift` (480 lines), `OpenH3ModelSetup.swift` (588 lines) — and their shapes are almost identical.
- **Current switching**:
  - 158 distinct `getenv("H3_…")` names, scattered across the source.
  - HyperFlow, GGUF, and Ref2VA branching is 67 lines in `h3.c` and 42 lines in `h3_dit.c`.
  - There is 1 precedent for the registration style: ccv attention (`h3_gpu_ccv_attention.mm`) calls `h3_gpu_register_ccv_*` from a constructor at startup and is linked as an object outside `libh3.a`.
- **Path-dependent places**:
  - 6 symlinks in `native/H3MacPi/Sources/CH3/include/` (e.g. `../../../../../h3.h`).
  - `-L<repository root> -lh3` and `h3_gpu_ccv_attention.o` in `Package.swift`.
  - `cp "$repo_root/h3_shaders.metal"` in `package_app.sh`.
  - Shaders are read by name from `h3_shaders.metal` in the working folder by the CLI and tests (`h3_gpu.m:401`).
  - 5 places in tests such as `#include "../h3_gpu.h"`.
  - File names in documents: `UPSCALE_PLAN.md` 56, `SPEEDUP_ROADMAP.md` 30, `HYPERFLOW_PLAN.md` 21, `TECHNICAL.md` 18, `BUILD.md` 6.
- **Relationship with upstream**: It is a fork of antirez/h3.c, but the only remote is origin and it has 524 commits of its own. Since there is no practice of pulling in upstream, little is lost by moving.

## 3. Goals and non-goals

- **Goals**
  - Make the root contain only entry-point things (README, LICENSE, Makefile, main documents).
  - Make it possible to tell from folders "which file is which part".
  - The generation engine can build and tests pass even without upscaling.
  - When adding a new upscale method or model family, only 1 table and 1 file group need to be touched.
- **Non-goals**
  - Rewriting computation, merging kernels, improving speed (separate work).
  - Changing names and arguments of the public C API (e.g. `h3.h`).
  - Changing the app's save format or API values (`VideoUpscaler` rawValue, project files).
  - Runtime-loaded plugins.

## 4. Folder proposal

```
include/            Public headers (the 6 read by Swift): h3.h h3_vsr.h h3_seedvr2.h
                    h3_latent_upscale.h h3_lora_extract.h h3_refmod.h
src/
  core/             h3.c h3_internal.h h3_host.* h3_memory.* h3_plan.* h3_json.h
  io/               h3_safetensors.* h3_gguf.c h3_weights.* h3_quant.*
                    h3_av_reader.* h3_av_writer.* h3_tokenizer.*
  model/            h3_dit.* h3_dit_schedule.* h3_adaln_curve.* h3_attention_cache.c
                    h3_hyperflow.* h3_lora.* h3_lora_extract.c h3_refmod.c
                    h3_text_encoder.* h3_vision_encoder.* h3_multimodal.*
                    h3_video_vae.* h3_video_encoder.* h3_audio_vae.*
  gpu/              h3_metal.* h3_gpu.* h3_gpu_ccv_attention.mm shaders/
  upscale/          h3_vsr*.c h3_vsr_internal.h h3_seedvr2*.c h3_seedvr2_internal.h
                    h3_latent_upscale.c
tools/              current tools/ plus the 3 h3_build_*.c files
tests/              as is
build/              .o .d libh3.a and executables (not tracked in git)
plans/              *_PLAN*.md SPEEDUP_ROADMAP.md website-*.md note-handoff.md
native/H3MacPi/     as is (renaming pending in §9)
docs/               as is (Pages publishing source)
```

- **Why 5 folders**: Each folder holds 6–20 files, and dependencies flow in one direction (upscale → model → io/gpu → core, using the lower layers in that order. Only `h3.c` is the coordinator and uses model).
- **Don't split further**: The idea of splitting `model/` further into vae, encoder, and dit is rejected because there are too few files.
- **Don't change `#include`**: Add `-Iinclude -Isrc/core -Isrc/io …` to `CFLAGS`. Prohibiting cross-folder includes can be added after phase 4 if needed.
- **Documents kept in the root**: README, BUILD, GUIDE, API, GGUF, REFMOD, TECHNICAL, THIRD_PARTY_NOTICES (each in 2 languages). Don't move them because the site and release notes link to them.

## 5. Separating upscaling

### 5.1 Engine side

- **Split out `libh3upscale.a`.** Its contents are all of `src/upscale/`. Make it possible to link `libh3.a` (generation) without upscaling.
- **Split the GPU layer.** Move the VSR and SeedVR2 parts of `h3_gpu.m` (3 places: from line 3635, from 3858, from 7148, and the SeedVR2 section) into `src/upscale/h3_gpu_vsr.m` and `h3_gpu_sv2.m`.
  - Prerequisite: structs and helper functions visible only inside `h3_gpu.m` need to be exposed in `src/gpu/h3_gpu_internal.h`. How much will need to be exposed is not yet investigated [Estimated: several dozen]. Count at the start of phase 4.
- **Split the shaders.** Put `common.metal`, `dit.metal`, `vae.metal`, `vsr.metal`, `seedvr2.metal`, etc. in `src/gpu/shaders/`, and concatenate them at build time into 1 `h3_shaders.metal`.
  - Runtime loading (reading 1 file by name, trusting only the bundle's Resources) is unchanged.
  - Verify by test that the concatenated result is the same set of kernels as the current file.
- **Scope of the registration style**: C upscaling is already called through separate APIs (`h3_vsr_*`, `h3_seedvr2_*`), so no registry is needed on the engine side. What is needed is only GPU startup preparation (pipeline creation), in the same `h3_gpu_register_*` form as ccv.

### 5.2 App side

- **Create an `Upscaler` protocol**, with each of the 9 methods as 1 type. It holds:
  - id (the same string as the current rawValue), display name, description, whether it is experimental.
  - Conditions for use (OS, GPU, model presence) and the reason when unusable.
  - Selectable scale factors and size limits, estimated time.
  - Required models (distribution source, files, hash, license) and the setup screen.
  - Execution (frame input → output, progress, cancel).
- **Arrange them in a registry** (`UpscalerRegistry`), and the selection screen, model management, API, and menus iterate this table. Move the 60 or so case branches into the types.
- **Commonize model setup.** Unify the identical parts of the 3 `*ModelSetup.swift` files (download, verification, conversion, progress screen), and put per-method differences in descriptors [Estimated: 1,800 lines → around 900 lines].
- **Swift targets**: Split `H3VSR.swift`, `H3SeedVR2.swift`, and `H3LatentUpscaler.swift` out of `H3Engine` into an `H3Upscale` target. Gather the app's upscale code in `Sources/H3MacPi/Upscale/`.
- **Real-ESRGAN, MetalFX, and Standard** are listed in the same table as methods that don't use the engine.

### 5.3 Why not a runtime plugin

- **Signing and notarization**: Under Hardened Runtime, dylibs not signed by the same team cannot be loaded. Plugins made by outsiders won't work unless restrictions are relaxed.
- **Safety**: This app is built in the direction of not executing externally supplied code, for example by not reading shaders from the working folder. Plugins run counter to this.
- **Internal boundaries are not stable**: Upscaling directly uses GPU internal functions and shaders. Fixing this as an ABI would become a constraint every time speed is improved.
- **Demand**: The distribution is 1 DMG, and only developers add methods. Build-time switching is enough.
- **Future options**: If memory concerns (reliably releasing generation models during upscaling) make separation desirable, there is a path to a separate process (XPC). If separated by protocol, the change then would be limited to the execution part.

## 6. Switchable design

The axes of switching, how they are currently held, and the proposal:

| Axis | Example | Current | Proposal |
|---|---|---|---|
| Model family | Normal H3, HyperFlow (FL2VA/Ref2VA) | 109 lines of branching in `h3.c`/`h3_dit.c` | Table of descriptors `h3_model_family` (block count, low-rank placement, usable step counts, unusable features, sampler) |
| Weight format | safetensors, GGUF, int8 ConvRot | Already consolidated in `h3_weights.c` | Just make per-format readers a table of functions (small change) |
| Compute method | int8 cache, resident, SSD streaming | `h3_plan.c` and `h3.c` | Collect method descriptors (required memory, whether TensorOps is needed) in `h3_plan` |
| Attention computation | MPSGraph, ccv | Registration style (done) | As is |
| Sampler | Normal, re-noise (Turbo/DMAD), HyperFlow | `h3_dit_schedule.c` and automatic settings per LoRA | Table of sampler descriptors |
| Upscaling | 9 methods | App enum | §5.2 |

- **The app asks the engine for capabilities.** Currently knowledge such as "LoRA can't be used with HyperFlow" exists in both the engine and the app. Make descriptors readable from `h3.h`, and app screens follow them.
- **Put environment variables in 1 table.** List names, defaults, and descriptions in `src/core/h3_options.c`, and source reads them with `h3_option_int("…")`. Add a tool to list them and a test to find names not in the documents. Of the 158, remove ones left over from experiments and unused at this time.
- **Places not to abstract**: Inside 1 denoising step, kernel calls, VAE tiles. Adding function pointers here only makes them harder to read, and there is no need for switching.
- **Splitting large files** (separate from switching; just splitting files):
  - `h3_gpu.m` → startup and pipelines / tensors / linear and attention / convolution / quantization / (upscaling is §5.1).
  - `h3_dit.c` → weight loading / block execution / streaming / reference conditioning.
  - `h3.c` → load and teardown / generation flow / chained generation / tool APIs.

## 7. Phases

Each phase is 1 branch, merged to main 1 phase at a time. Do not mix with feature additions.

| # | Content | What changes | Risk | Size [Estimated] |
|---|---|---|---|---|
| 0 | Take a baseline: `make test`, verification of HyperFlow real weights, hashes of outputs for normal H3, HyperFlow, and 3 upscale methods, app build and launch | None (only the recording kit) | None | Half a day |
| 1 | Emit artifacts into `build/` | `Makefile`, `.gitignore`, `Package.swift` (`-L`), `BUILD.md` | Small | Half a day |
| 2 | Move sources to `src/` and `include/` (a commit with only `git mv`), then fix paths | `Makefile`, 6 symlinks, `package_app.sh`, 5 test includes, shader location | Medium (mechanical but broad) | 1 day |
| 3 | Move plan documents to `plans/` and fix file names in documents | Documents only | Small | Half a day |
| 4 | Separate the upscale engine side (§5.1): split the GPU layer and shaders, create `libh3upscale.a` | `h3_gpu.m`, `h3_shaders.metal`, `Makefile`, `Package.swift` | Medium–large (extracting internal headers) | 2–3 days |
| 5 | Upscale app side (§5.2): protocol, registry, common setup | Swift only | Medium (screen and API regressions) | 3–4 days |
| 6 | Descriptor tables (§6): model family → sampler → compute method, in that order | `h3.c`, `h3_dit.c`, `h3_plan.c`, app conditionals | Medium | 3–4 days |
| 7 | Environment variable table | Entire engine (mechanical) | Small | 1 day |
| 8 | Split large files | `h3_gpu.m`, `h3_dit.c`, `h3.c` | Small–medium | 2 days |

- **Reason for the order**: 1–3 don't change contents, so do them first. Doing 4 before 5 is because how Swift targets are split follows how the library is split. 6 onward are independent; proceed with whatever is needed.
- **Phase 2 rule**: Separate the move-only commit from the commit that fixes paths. This way `git log --follow` and `git blame` can trace across the move.
- **Stopping points**: 1–3 alone achieve the goal "the root is tidied". 4 and 5 are "separating upscaling", 6 and 7 are "switchable design". Phases are cut so that stopping anywhere doesn't leave an intermediate state.

### Progress

- **Phase 0 (2026-11-11)**: The baseline is in `h3c/refactor-baseline/`. `check_engine.sh` (5 small generations, latent upscale, SwiftVR, SeedVR2 1 image and video), `check_app.sh` (8 app upscale methods and 1 generation, response of `/api/upscalers`), `compare.py`.
  - What was learned: Even with the same code, video after H.264 differs by a few levels about 1 in 3 times (only some consecutive frames; encoder jitter). Verification should use latent files, pre-encode frames, and raw output, and check whether mp4 is within the jitter range.
  - The app cannot read files under `~/Documents` (it stops at the macOS permission dialog). Put test I/O in `~/models/refactor-check/`.
- **Phase 1 (9eb052d)**: Artifacts are in `build/` (`build/libh3.a`, `build/obj/`, `build/bin/`). Names like `make h3_tests` still work.
- **Phase 2 (7662bf7 is move-only, 1411e82 fixes paths)**: `make test`, engine verification, and app verification (8 upscale methods, 1 generation) match the baseline. Shaders are copied to `build/bin/h3_shaders.metal` (tools read the executable's neighbor if not in the working folder).
- **Phase 3**: Moved plan documents and site maintenance notes to `plans/`.
- **Phase 4 (197f491)**: Split into `libh3.a` (generation) and `libh3upscale.a` (upscaling).
  - Moved about 1,450 lines of upscale GPU code from `h3_gpu.m` into `src/upscale/h3_gpu_vsr.m` and `h3_gpu_sv2.m`. Shared is only `src/gpu/h3_gpu_internal.h` (GPU and tensor objects, 11 helper functions).
  - Kernel names are registered at load time with `h3_gpu_register_kernels`. Programs that don't link upscaling (e.g. `h3_generate_cli`) don't build upscale pipelines.
  - Shaders are 3 files: `h3_shaders_core.metal`, `h3_shaders_vsr.metal`, `h3_shaders_seedvr2.metal`. The concatenated `build/h3_shaders.metal` does not differ by even 1 byte from the pre-split file (MD5 match). Splitting the core further into dit and vae is phase 8.
  - Upscale symbols in `libh3.a` are 0 (confirmed with `nm`). `make test`, engine and app verification match the baseline.
  - What was learned: `tests/bench_dit.c`, `test_real_dit.c`, `test_semantic_dit.c` have mismatched argument counts as of main and don't compile (not included in `make test`). Not fixed in this plan.
- **Phase 5**: Gathered app upscaling into `Sources/H3MacPi/Upscale/`.
  - Methods are `UpscalerMethod` (6 files, 9 methods in `Upscale/Methods/`), downloadable models are `UpscalerModel` (SwiftVR, SeedVR2, Open-H3 `…Kit`). Arrange them in `UpscalerRegistry`.
  - The `VideoUpscaler` enum was kept as names used by the API and recording. Per-method `switch` is now 0 places, and the selection screen, model management, and `GET /api/upscalers` iterate the registry. A new method takes 3 places: "enum case, type, 1 row in the registry".
  - Swift wrappers (`H3VSR.swift`, `H3SeedVR2.swift`, `H3LatentUpscaler.swift`) were split into the `H3Upscale` target.
  - **Deferred**: Commonizing download and verification of the 3 `*ModelSetup.swift` files. Not touched because it can't be verified without redoing a 20GB-class download.
  - **Not verified**: Visual confirmation of the selection screen and model management screen (opening/closing the "Prepare model…" sheet, updating the preparation display). Compilation, API responses, and outputs for 8 upscale methods and generation match the baseline.
- **Phase 6**: Put descriptor tables in `src/model/h3_model_family.c` (public side is `h3.h`).
  - **Model family** (`h3_model_family`): step count choices and default, what is possible (LoRA, re-noise, step reuse, layer thinning, custom sigma, audio shift, attention cache, curve-shaped AdaLN), how the schedule is built. The "not available with HyperFlow" check in `h3_generate` became `h3_model_family_problem` (same wording and order). `h3_dit.c` also reads the table where it asks what is available.
  - **Sampler** (`h3_sampler`) and **compute method** (`h3_compute_mode`) were also made tables.
  - The app dropped duplicates of HyperFlow step counts (e.g. `hyperflowSteps`) and asks the engine via `H3ModelFamily.stepChoices`, `defaultSteps`, `can(_:)`, and `ComputeMode.needsTensorOps`.
  - **Places still branching on names**: HyperFlow's own description text, memory estimates, API refusal wording (7 places use `isHyperFlow`). Block shape differences such as factorized linear layers and 2-time AdaLN remain as `dit->hyperflow` in `h3_dit.c` (this is structure, not policy).
  - The **weight format** table (second row of §6) was not made. It is already consolidated in `h3_weights.c`, and a table wouldn't change the reading side.
- **Phase 7**: Listed all 160 environment variables the engine reads in `src/core/h3_options.c`, with field, accepted values, and description.
  - Source reads with `h3_option("H3_…")` (contents are just `getenv`). `tools/check_options.py` (included in `make test`) fails on names not in the table, rows not read, and direct `getenv` calls. List with `build/bin/h3_options`.
  - **No variables were removed.** Which are unnecessary is the user's judgment, so not touched.
- **Phase 8**: Split large files (contents are moves only).
  - `h3_gpu.m` → `h3_gpu.m` (device, tensors, commands), `h3_gpu_blocks.m`, `h3_gpu_linear.m`, `h3_gpu_attention.m`, `h3_gpu_conv.m`. Shared is `h3_gpu_private.h`.
  - `h3_dit.c` → `h3_dit.c` (public API and denoising flow), `h3_dit_setup.c`, `h3_dit_weights.c`, `h3_dit_block.c`. Shared is `h3_dit_private.h`. The 40 helper functions that became cross-file were prefixed with `h3_dit_`.
  - `h3.c` → `h3.c` (`h3_generate`), `h3_params.c`, `h3_references.c`, `h3_conditioning.c`, `h3_plan_generation.c`. Shared is `h3_private.h`.
  - Shader core → `h3_shaders_core.metal`, `h3_shaders_tensorops.metal`, `h3_shaders_blocks.metal`. The concatenated result is the same as before splitting (MD5 match).
  - The largest file is about 2,000 lines (8,243 before splitting).
  - **Remaining**: `h3_generate` is 1 function of about 1,350 lines. Splitting inside the function isn't just a move, so this plan doesn't touch it.

## 8. Pass conditions

- **All phases**: `make test` and the translation key check pass. The phase 0 hashes (decoded result of the generated mp4, upscale output frames) match. The app builds with signing, launches, and can generate 1 video.
- **Phase 2**: The source content diff is 0 (`git diff -M --stat` shows 100% renames. The exceptions are the 5 test includes).
- **Phase 4**: `h3_generate_cli` can link with only `libh3.a` and contains no upscale symbols (confirm with `nm`). The set of kernel names in the concatenated shaders is the same as before splitting.
- **Phase 5**: 0 places switch on `VideoUpscaler`. Saved projects and API `upscaler` values pass through as is.
- **Phase 6**: No branching on family names remains in `h3.c` and `h3_dit.c` (it reads descriptors).

## 9. Decisions needed / pending items

**2026-11-11 decision**: Split folders into the 5 in §4. Move plan documents to `plans/` (accepting that old links break). First, proceed through phase 5. Upstream (antirez/h3.c) has no updates and there are no plans to pull it in. Do not rename `native/H3MacPi`.

The following are questions from before the decision (kept as a record).

1. **Folder split**: Are the 5 in §4 fine? There is also a flatter idea (just `src/` and `src/upscale/`). Flat is easier but leaves 55,000 lines in 1 folder.
2. **Moving plan documents** (phase 3): Moving to `plans/` leaves links in past release notes and commits (e.g. `UPSCALE_PLAN.md`) pointing to old locations. `blob/main/…` links break. Is breaking acceptable, or should they stay in the root?
3. **`native/H3MacPi` name**: A name from the prototype days; the contents are H3MacPi. Changing it to `app/` would be easier to understand, but build caches, the instructions, and the release procedure would all change. This plan leaves it untouched.
4. **How far to go**: Only phases 1–3 / through 5 / all.
5. **Timing**: Don't overlap with the next feature work. If there is a branch in progress, merging after the move becomes troublesome.

## 10. Risks and unconfirmed things

- **The amount to extract from inside `h3_gpu.m`** is unknown. If it is too much, stop at just putting the upscale GPU code in separate files and defer separation into `libh3upscale.a` (decide within phase 4).
- **Shader splitting**: It has not been investigated which kernels use common functions and constants. If the order after splitting is wrong, it won't compile (a failure that is immediately obvious).
- **Builds with TensorOps disabled** (M1–M4 equivalent) also need to be verified under the same conditions.
- **Changing where `.o` files are placed changes ccv linking** (`Package.swift` points directly at `h3_gpu_ccv_attention.o`). Release builds include ccv, so be sure to check in phase 1.
- **If there are plans to pull in upstream (antirez/h3.c) in the future**, manual work increases after the move. If there are such plans, please say so before phase 2.
- All size estimates are [Estimated].
