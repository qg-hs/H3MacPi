# H3MacPi site: facts and sources

English | [简体中文](website-facts.zh-Hans.md) | [繁體中文](website-facts.zh-HK.md)

The numbers and UI names the GitHub Pages site (`docs/`) relies on, with
where each came from. Update this file first when a new release changes any
of them, then the pages (see `website-maintenance.md`).

- Checked: 2026-10-14
- Version described: **v0.5.0** (latest release; published 2026-10-16).
  v0.5.0 added Joined Generation (length menu: 1-15 s in one generation, 15 s Joined,
  20/30/45/60/90 s, Custom 1-90 s; Advanced Settings > Clip length for joined generation: About 7 s
  (175 frames, default) / About 5 s (124); 22-frame overlap; joined video listed
  as “Joined video (n clips, x s)” with clips in chains/<name>/), Continue This Video,
  Match a Voice or Song (Lip Sync), whole-run progress (clip k of n, remaining for all / estimated finish),
  and the LoRA folder (Application Support/H3MacPi/LoRA). The site documents
  them in the guide: #lipsync (Match a Voice or Song…; s onward; audio shorter than the
  video -> silence, start past the end -> error; medium+ recommended),
  #continue (Continue / More → Continue This Video / Join and Export /
  Join Up to Here and Export; text mode, same size, seed not pinned, +~20%:
  364 vs 446 s), #chain; settings #chain; top page features 6 items. Timing: ~105 s per output second at landscape medium
  on the 24 GB M5 (README). Earlier:
  v0.4.6 (2026-10-14) added the re-noise step rule for few-step LoRAs such as
  DMAD and, in Model Manager, a per-LoRA Step rule (Auto / Euler /
  re-noise (LCM method)) and Audio shift; Auto follows the file's metadata only.
  It also reads LoRA headers in the background (no freeze while macOS asks
  for Documents-folder access). v0.4.7 moved those two controls onto their own line
  (0.4.6 pushed the row's menu to the sheet edge); generation is unchanged.
  Other screens are unchanged, so captions saying "the actual v0.4.4 screen" stay true.
- Tag commit: v0.5.0 `920203c` (v0.4.7 `3b5a145`, v0.4.6 `5b91b98`)
- Repository: renamed from `H3MacPi` to `H3MacPi` for the site URL
  `https://qg-hs.github.io/H3MacPi/` (decided 2026-10-10); the site
  links to `github.com/qg-hs/H3MacPi`. Old URLs redirect on GitHub.
- `main` at check time: the v0.5.0 tag plus site-only commits; nothing
  main-only is described.

## Languages

Japanese at `/H3MacPi/` (main, x-default) and English at `/H3MacPi/en/`
(added 2026-10-11). English UI names come from the v0.4.4
`en.lproj/Localizable.strings` (e.g. Export Video…, Fast (int8 cache),
Advanced Settings, Model Manager, Check Size…). The English
pages use English-UI screenshots (`app-window-en.jpg`,
`app-composer-en.jpg`): the v0.4.4 app from the DMG launched with
`-AppleLanguages (en)`, the same scratch project and example 3 regenerated
(seed 7, same settings; 5:58 this run), taken 2026-10-11 while macOS was in
light appearance (the Japanese ones are dark). In English the count chip
reads “×1”. `og-image-en.jpg` is the English share image.

## Distribution

| item | value | source |
|---|---|---|
| DMG | `H3MacPi-0.5.0.dmg`, 19,144,266 bytes (about 19.1 MB), sha256 c6d30216…3b022e7cad | local build, uploaded to v0.5.0 |
| Direct URL | https://github.com/qg-hs/H3MacPi/releases/download/v0.5.0/H3MacPi-0.5.0.dmg | same |
| Site link target | https://github.com/qg-hs/H3MacPi/releases/latest (no version-specific link on the buttons) | |
| Signing | Developer ID, notarized and stapled; `spctl` reports "Notarized Developer ID" for the DMG and for the app inside it | checked 2026-10-16 (v0.5.0: `stapler validate`, `spctl` on the DMG and the app, CFBundleShortVersionString 0.5.0 / build 12, minos 15.0) |
| Install | open the DMG, drag H3MacPi to Applications | |
| Minimum macOS | 15.0 (`LSMinimumSystemVersion` in the v0.4.4 Info.plist). Releases up to 0.4.3 said 13, which was wrong (engine uses macOS 15 MPSGraph SDPA, macOS 14 BF16) | `native/H3MacPi/Packaging/Info.plist` at v0.4.4, release notes |
| CPU | Apple Silicon only (arm64 build) | |
| No Python / PyTorch / FFmpeg / Xcode CLT needed to use the DMG | README requirements (CLT only for building from source) | `README.md` |

## Hardware and memory

- M5-class GPU (Metal 4 hardware tensor units): enables the
  "Fast (int8 cache)" compute mode and "Fast mode (experimental)"
  (`h3_fast_attention_available()`: ccv linked and the GPU has neural
  matrix accelerators). The DMG links ccv.
- Other Apple Silicon: the app selects "Low memory (SSD streaming)" by
  default (`defaultComputeMode`); "Resident" is available. Speed not measured
  here; the site says it differs and is not M5-equivalent.
- Memory: only the author's M5 / 24 GB was measured. 512x512 15 s fit in
  24 GB (swap 559-715 MiB across the 36-run grid, README). No minimum is
  claimed.
- The app warns about Resident when physical memory is below 32 GiB (int8-capable
  GPU) or 64 GiB (others) (`isLowMemoryForResident`).

## Models and disk

| item | value | source |
|---|---|---|
| Model | MiniMaxAI/MiniMax-H3 on Hugging Face | |
| FL2VA | 81 files, 144,051,182,625 bytes = 144.1 GB = 134.16 GiB | HF API tree, 2026-10-10, no pagination |
| Ref2VA | 81 files, 144,051,182,613 bytes | same |
| Both | about 288.1 GB = 268.32 GiB | |
| App's display | `formatGB` divides by 1,073,741,824 but prints "GB", so FL2VA shows about "134.2GB"; the idle text says "FL2VA alone is about 130GB, and about 260GB with Ref2VA" | `ModelDownloadWizardView.swift` |
| int8 cache | 19,279,769,664 bytes (about 19.3 GB, 17.96 GiB) per transformer; FL2VA and Ref2VA each need their own | `~/models/cache/*.cache` on the dev Mac |
| Cache location | `~/Library/Application Support/H3MacPi/cache/<model id>/` (always internal; legacy path for the first-ever model) | `attentionCacheDirectory` |
| Default download folder | `~/Library/Application Support/H3MacPi/MiniMax-H3`; "Change…" picks a folder and appends `/MiniMax-H3` | `defaultH3ModelDownloadPath`, wizard |
| Resume | a file whose size already matches is skipped; partial files continue with a Range request | `ModelDownloader.swift` |

Not used: the older note's "FL2VA 164GB".

## UI names (v0.4.4, English)

- Wizard title "Set Up the MiniMax-H3 Model"; buttons "Add Folder…",
  "Change…", toggle "Also include Ref2VA (reference images and videos; roughly doubles the size)",
  "Check Size…" → "…GB in total (… files). Press “Start Download”." →
  "Start Download" → "Cancel" / "Resume Download" → "Download complete." → "Done";
  "Later" closes it. Shown at first launch when no model loads.
- Toolbar: project menu (folder icon, left), "Model Manager" (stack icon),
  status icon: "Preparing the model" (hourglass) / "Ready" (checkmark) /
  "Model not found" (warning). Model Manager: "Add Folder…",
  "Download and Add…", LoRA "Add…".
- Composer: "From text" / "From images"; image modes "First/last image" /
  "Reference images, videos and audio"; "First image", "Also Set the Last Image…", "Choose Files…",
  "Remove"; chips Shape (Landscape/Square/Portrait), Size (Small/Medium/Large + "Enlarge 2x"),
  Length (1-15 s), Count (1,2,3,4,5,6,8,10,15,20); generate button ↑, Enter,
  ⌘Return; Shift+Enter new line. Default: From text, Square, Medium 512, 5 s, 1 clip,
  20 steps.
- Advanced Settings (⌘,): Size (a custom size with Custom…, Generate at Half Size and Upscale 2x,
  estimate "Estimate on this Mac"), Steps, Compute mode (Fast (int8 cache) /
  Resident (for plenty of memory, no cache) / Low memory (SSD streaming),
  "Build Cache…"), Speed (Standard (best quality) / Fast / Fastest), Fast mode (experimental)
  (shown only when available), Denoiser reuse (reuse), Layer count (DiT blocks),
  Randomness (Random each time / Fixed), Add-on models (LoRA).
- Missing cache message: "There is no int8 cache yet. Build one with “Build Cache…” under
  Compute mode in Advanced Settings, or switch to SSD streaming".
- Result: "Export Video…" (⌘S, starts in Downloads), "Settings Used…"
  ("Back to the Form", "Save as Preset…", "Copy Settings as Text",
  "Use the Same Seed"), "Use as Reference", "Show in Finder".
- Projects: "New Project…", "Save as Project…", "Open Project…",
  "Recent Projects", "Project Videos and Images…" (rows: "Show", "Restore Settings",
  "Use as Reference", "Delete…" → "Move to Trash"), "Close Project". Default
  folder `~/Movies/H3MacPi/<name>`. Batch without a project: sheet
  "Choose a Project to Generate" with "New Project" / "Existing Project",
  "Create and Generate" / "Open and Generate", overwrite alert "Overwrite and Generate".
- Without a project the result is a temp file deleted by the next
  generation (`deleteTemporaryPreview`).
- Sizes: square 256/512/768; landscape 448x256/672x384/960x544; portrait
  swapped; 2x = host high-quality resampling (vImage), e.g. landscape Large x2
  = 1920x1088. Custom finished size, generated canvas <= 600,000 pixels.
- Lengths snap to 5 + 17k frames at 24 fps (5 s → 124 frames ≈ 5.17 s).
- Ref2VA: up to 12 references (engine); audio cannot be the only reference.
- LoRA (guide `#lora`): Model Manager → tab "LoRA" → "Add…" (.safetensors);
  row shows format / "N/50 blocks" / rank or "Can't be loaded for MiniMax-H3";
  per-row "Strength" (blank = 1) and "Steps" (Turbo step count, auto-read from
  `\d+step` in the file name); up to 8 on (`maxStackedLoRAs`); "Delete" only
  drops the list entry. Advanced Settings "Add-on models (LoRA)" toggles + "Manage…".
  Turning a Turbo LoRA on sets steps to its count; off restores 20 only if
  untouched (`followTurboLoRASteps`); note turns red when steps differ; warns
  when more than one Turbo LoRA is on. LoRAs are recorded in a video's
  settings and in projects; unregistered ones are reported on open. The app
  can't tell FL2V vs Ref2V files apart; lightx2v/Minimax-h3-Turbo names them
  `fl2v`/`ref2v` and `4step`/`8step` (HF file list, 2026-10-11, Apache-2.0).
  Works with all three compute modes; formats per README "LoRA".

## Performance shown on the site

From the README grid (M5, 24 GB, square 512x512, T2V, 20 steps, int8
cache, prompt "A cat playing with a ball of yarn.", seed 7, one run each,
request to finished file, measured 2026-10-02/03 through the app API; app
version at the time not recorded, so not presented as a v0.4.4 measurement):

| length | Standard (reuse 2) | Fastest + Fast mode (reuse 1, core reuse 4) |
|---|---|---|
| 5 s | 5:59 | 2:38 |
| 10 s | 15:56 | 5:39 |
| 15 s | 30:08 | 9:25 |

"3.2x" (15 s) compares those two settings on the same M5 only.

## Media

| file | what | made with |
|---|---|---|
| `docs/assets/video/ex1.mp4` | 256x256, 5 s, sound; getting-started prompt; 104 s (1:44) on M5 24 GB | H3MacPi v0.4.4 (notarized app run from the DMG), API, seed 7, 20 steps, Standard, int8 cache, no project; re-encoded for the web |
| `docs/assets/video/ex2.mp4` | 512x512, 5 s, same prompt; 359 s (5:59) | same |
| `docs/assets/video/ex3.mp4` | landscape Medium x2 (672x384 → 1344x768), 5 s, guitar prompt; 369 s (6:09) | same |
| `docs/assets/images/app-window.jpg` | real v0.4.4 window (760x652 pt) right after ex3 finished via the API (panel collapsed, summary line shown) | `screencapture -l` of the v0.4.4 app run from the DMG |
| `docs/assets/images/app-composer.jpg` | real v0.4.4 window relaunched with a scratch project (panel expanded, empty preview), resized to 1600 px | same; the window frame default was enlarged for the shot and restored afterwards |
| `docs/assets/images/app-lora.jpg`, `app-lora-en.jpg` | Model Manager → LoRA tab (sheet only, 1100x900 px, light), the lightx2v Turbo fl2v 4step v1.2 LoRA (unchecked, Step rule Auto (Euler)) and DMAD full_critic (checked, Auto (re-noise), Audio shift placeholder 2) | `screencapture -l` of the signed v0.4.7 build, ja and `-AppleLanguages (en)`, taken 2026-10-14 while macOS was in light appearance (the old v0.4.4 shots were dark), cropped to the sheet and scaled from 1119 px to 1100 px wide |
| `docs/assets/images/app-advanced.jpg`, `app-advanced-en.jpg` | Advanced Settings sheet right after Restore Defaults (scrolled to the top, 1064x1268 px, light; the dark appearance could not be forced), no project open | `screencapture -l` of the dev build (AdvancedSettingsView unchanged since v0.4.4); the ja shot's estimate reflects a 1 s length, the en shot's 5 s |
| `docs/assets/images/og-image.jpg`, `og-image-en.jpg` | 1200x630 share image: app icon, title, and a frame of ex2. Since 2026-11-16 (v0.10.0 site) the Japanese catchphrase means “Draw it. Move it. Make it sound. / All inside your Mac.” and the English one reads "Picture it. Move it. / Hear it. All on your Mac.", with a subtitle naming still images | composed with Pillow (Hiragino W6/W3, Helvetica); the 2026-11-16 versions repaint the text panel of the previous English image, which has no text over the photo |
| `docs/assets/image/teapot.jpg` | P-H3-Image, from text, 1024x1024, seed 1, 8 steps, teapot prompt (`misc/image-phase0/prompts.json`); 35.1 s on M5 24 GB | `build/bin/h3_image_cli` on the all-int8 P-H3-Image folder, 2026-11-15, image phase 8 (the same libh3 path as v0.10.0, run from the command line, not the app); JPEG q84 |
| `docs/assets/image/teapot-edit.jpg` | P-H3-Image edit of teapot (1024x1024 PNG as `<Picture 1>`), 1024x1024, seed 5, prompt `Edit <Picture 1>. Replace the white cup with a small green ceramic bird. Keep the teapot, the sign and the table.`; 137.3 s | same tool and day |
| `docs/assets/image/fisherman.jpg`, `fisherman-crop.jpg` | P-H3-Image, from text, 2496x3360 (about 8.4 MP), seed 7, fisherman prompt (on `image.html`); 237.6 s. Shown at 960x1292; the crop is 800x800 at full resolution, x 1100-1900, y 1200-2000 | same tool and day |
| `docs/assets/image-compare/models/<subject>/<model>.jpg` | four subjects (portrait seed 11, sign 12, anime 13, cat 14; prompts on `image-compare.html` #how), 1024x1024, with P-H3-Image (all-int8 folder), MiniMax H3 Image (`~/H3MacPi-models/H3Image-test`) and P-H3-Image as video DiT + LoRA (`model_lora`). Wall-clock times including the model load: P-H3-Image 34-36 s, MiniMax 32 s, LoRA 66-76 s | `build/bin/h3_image_cli`, 2026-11-16 (scripts and outputs in `~/H3MacPi-models/image-compare/`, `gen.sh`); JPEG q84 |
| `docs/assets/image-compare/upscale/<subject>/<method>.jpg`, `where.jpg` | the four P-H3-Image pictures enlarged 2x to 2048x2048; 640x640 details of the 1024 picture's 320x320 at portrait (40,130), sign (240,340), anime (330,280), cat (560,330); `source` is that 320x320 doubled with nearest neighbour. Redraws (gentle 0.6, standard 0.7, strong 0.85; same prompt and seed; P-H3-Image all-int8) 77-97 s; standard and MetalFX 1 s, Real-ESRGAN 1-2 s, SwiftVR 19-21 s, SwiftVR 4x 41-45 s. SeedVR2 refuses 2x of 1024x1024 on 24 GB (engine size check); 1.5x took 17 s | redraws: `h3_image_cli ... init= strength=` (`redraw.sh`); the others: a test instance of the dev build through `POST /api/project/upscale-image` (`app_upscale.sh`), project `~/H3MacPi-models/image-compare/app/site-image-compare`; crops by `export_upscale.py`, JPEG q90. Released in v0.10.0 (2026-11-16) |
| icons | from `native/H3MacPi/Packaging/AppIcon.icns` | `iconutil`, `sips` |

Web encoding: H.264 High, CRF 24 (preset slow), yuv420p, AAC 128 kbps,
`+faststart`; PSNR against the app's output 43.2 dB (ex2) and 45.9 dB (ex3);
posters are the frame at 2.5 s. The three files total about 1.1 MB.

The still images are AI-generated and labeled so on `index.html`
#examples-images and `image.html` #examples ("Powered by MiniMax H3"; P-H3-Image
comes under the MiniMax H3 Community License). Generation times are the
command line's wall-clock times. To redo them from the released app, generate
with the same prompt, size and seed through the API (`"kind": "image"`).

External: author's YouTube video https://youtu.be/PZrm470rGo0 ("Running Girl 2",
channel OSU-DS-kamahara; public per oEmbed 2026-10-10; content not viewed,
so it is only linked, not described as an H3MacPi output). The note
screenshot (assets.st-note.com, older UI) is not used.

## Licenses

- App: MIT (`LICENSE`, copyright Salvatore Sanfilippo); based on antirez/h3.c.
  Third-party notices in `THIRD_PARTY_NOTICES.md` (ccv, BSD-3-Clause).
- Model: MiniMax H3 Community License
  (https://huggingface.co/MiniMaxAI/MiniMax-H3/blob/main/LICENSE, Q&A at
  docs/QA-about-License.md). The site does not judge commercial use. It
  calls the license "somewhat unusual" (per the author) and summarizes,
  from the license text read 2026-10-11: Applicable Territory excludes the
  EU, UK, Republic of Korea and USA (I.3, I.5, V.4); Acceptable Use Policy
  (Exhibit A); MiniMax H3 Works and Outputs may not improve other AI models
  (V.3); commercial terms - written authorization above USD 20M yearly
  revenue, "MiniMax H3" shown in the UI of commercial products (IV). Shown
  on index (#model-license warning), getting-started #models, faq #license,
  and every footer, in both languages.

## Open points for the editor

- Published 2026-10-10 at `https://qg-hs.github.io/H3MacPi/` (Pages
  from main `/docs`, repository renamed to H3MacPi, About → Website set).
  The path is case-sensitive: `/h3macpi/` and the old `/H3MacPi/` return
  404, so always link `/H3MacPi/`. canonical,
  og:url, og:image, robots.txt and sitemap.xml use it; recheck after Pages
  is enabled.
- Speed on non-M5 Apple Silicon and with less than 24 GB is not measured.
- Japanese prompts are not evaluated; the site says so.
- Time to build the int8 cache is not stated (the app's own text says
  "several tens of seconds to about a minute", not re-measured here).
- Adding Ref2VA later: the Model Manager's "Download and Add…" opens the
  wizard at the default download path and, on completion, *adds* a model
  entry (`addModel` does not dedupe paths), so downloading Ref2VA into the
  existing folder leaves two entries for the same folder. Both point at the
  same files (Ref2VA is read from `<model>/Ref2VA` at generation time), but
  each entry has its own int8 cache directory (by id). Described from the
  code; not exercised in the UI.
- Screenshots of the download wizard, model manager and advanced settings
  were not taken (the agent could not operate the UI); see
  `website-maintenance.md` for the list.
