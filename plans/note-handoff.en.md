# Handoff for the note article (H3MacPi site)

English | [简体中文](note-handoff.zh-Hans.md) | [繁體中文](note-handoff.zh-HK.md)

This file is reference material for writing a note article based on the H3MacPi
information site. Sources for the numbers and UI names are collected in
`website-facts.md`. In the article, keep confirmed facts and proposed copy
separate.

## Status of the site

- Publication: **published** (October 10, 2026; the update for v0.4.7 was October 14, 2026). https://qg-hs.github.io/H3MacPi/
  (The URL is case-sensitive. /h3macpi/ and the old /H3MacPi/ do not open, so always write /H3MacPi/)
- Repository: https://github.com/qg-hs/H3MacPi (formerly H3MacPi; GitHub redirects the old URL)
- Local check: the `docs/` folder in the repository (see "Local preview" in `website-maintenance.md`)

## Version covered and check date

- Version described: H3MacPi **v0.4.7** (released October 14, 2026; tag commit 3b5a145)
- Checked: October 14, 2026
- Main changes since v0.4.4:
  - v0.4.5: when the seed is pinned and you make several videos, only the first one is pinned (the rest are random). Showing a video from the project's video list also restores that video's settings to the panel.
  - v0.4.6: among 4-step LoRAs, those trained with a "re-noise" step schedule such as DMAD can now run that way. In Model Manager you can choose, per LoRA, the "step schedule" (Auto / Euler / re-noise (LCM method)) and the "audio shift". "Auto" follows the method written in the LoRA file's metadata (it is not guessed from the file name).
  - v0.4.7: fixed the broken layout of the LoRA rows in Model Manager (generation is the same as 0.4.6).
  - The screens taken with 0.4.4 (app-window.jpg, app-composer.jpg) are still the same as the current screens.

## Pages and fixed anchors (URLs after publication)

| Content | URL |
|---|---|
| Top page | https://qg-hs.github.io/H3MacPi/ |
| Examples | https://qg-hs.github.io/H3MacPi/#examples |
| Requirements | https://qg-hs.github.io/H3MacPi/#requirements |
| Generation-time guide | https://qg-hs.github.io/H3MacPi/#performance |
| Download | https://qg-hs.github.io/H3MacPi/#download |
| Getting Started | https://qg-hs.github.io/H3MacPi/getting-started.html |
| Install | …/getting-started.html#install |
| Model setup | …/getting-started.html#models |
| Compute mode | …/getting-started.html#compute |
| First video | …/getting-started.html#first-video |
| Image to video | …/guide.html#images |
| Projects and multiple generations | …/guide.html#projects |
| The three speed settings | …/guide.html#speed |
| Size and 2x upscaling | …/guide.html#size |
| Additional models (LoRA) | …/guide.html#lora |
| Step schedule and audio shift | …/guide.html#lora-sampling |
| Advanced settings explained | …/settings.html |
| Troubleshooting | …/faq.html (#slow, #model-not-found, #license, etc.) |

## Paths to download and getting started

- Latest release: https://github.com/qg-hs/H3MacPi/releases/latest
  (choose H3MacPi-0.4.7.dmg under Assets. "Source code" is for developers)
- Getting started: getting-started.html above

## Value to convey to readers (draft wording without exaggeration)

The following is proposed copy. The factual parts are backed by "Confirmed
facts" below.

1. "It's a distributed app you download and use, so you can make videos with audio on your Mac without setting up a Python or ComfyUI environment."
2. "You can start not only from text but also from a first image, or use images, videos and audio as references (the reference features need an additional model)."
3. "If you keep them in a project, you can generate several videos in a row with the same settings and different seeds, then bring back the settings of a video you like later."

## Confirmed facts

- Requirements: an Apple Silicon Mac, macOS 15 Sequoia or later. Intel Macs and macOS 14 or earlier are not supported.
- Distribution: H3MacPi-0.4.7.dmg (18,996,098 bytes, about 19.0 MB). Signed and notarized.
- Model: MiniMaxAI/MiniMax-H3 on Hugging Face. It can be downloaded from inside the app.
  - FL2VA (from text, from the first/last image): about 144.1 GB (134.2 GiB). Needed first.
  - Ref2VA (reference images, video, audio): about 144.1 GB more. About 288.1 GB (268.3 GiB) in total.
  - The app displays "GB" but calculates in GiB, so FL2VA shows as about 134.2.
  - In addition, you need about 19.3 GB per int8 cache (when using an M5-class machine), plus space for generated videos and working room.
  - Downloading the model requires a network connection. Generation happens on the Mac itself.
- Features available only on M5-class GPUs: the "Fast (int8 cache)" compute mode and "Fast Mode (experimental)". Other Apple Silicon runs with "Low memory (SSD streaming)" and so on, but speed depends on the machine and conditions.
- Memory: only M5 with 24 GB has been checked (512×512, up to 15 s fit in 24 GB). Operation with less memory is unconfirmed.
- Output: MP4 with H.264 video and AAC audio. Length 1–15 s (actually slightly longer; 5 s gives about 5.2 s).
- Sizes: square 256/512/768; landscape 448×256/672×384/960×544; portrait swaps width and height. 2x upscaling is high-quality resampling after generation (not AI super-resolution). Landscape large at 2x is 1920×1088.

## Performance examples and measurement conditions

M5, 24 GB memory / square 512×512 / from text / 20 steps / "Fast (int8 cache)" compute mode / prompt "A cat playing with a ball of yarn.", seed 7 / one run per condition / measured October 2–3, 2026 / from the generate button to the finished file (model download time not included). The app version at measurement time was not recorded, so do not write "measured with v0.4.4".

| Length | Standard | Fastest + Fast Mode (experimental) |
|---|---|---|
| 5 s | 5 min 59 s | 2 min 38 s |
| 10 s | 15 min 56 s | 5 min 39 s |
| 15 s | 30 min 08 s | 9 min 25 s |

- "Standard" and "Fastest" skip work in different ways; this is not a comparison of identical output.
- "About 3.2×" compares these two settings at 15 s (on the same M5). It is not a comparison with other products.
- When writing "15 s in about 10 minutes", always add "M5, 24 GB, 512×512, Fastest + Fast Mode". Do not apply it to 1080p, generation with references, or other Macs.

With a 4-step LoRA (October 13, 2026; M5, 24 GB; 5 s; from text; int8 cache; speed "Standard"; reuse 1; a range of 3 prompts × seeds; DMAD with re-noise, measured on a development build whose generation part is the same as v0.4.6):

| Size | 20 steps (no LoRA) | 4 steps (Turbo) | 4 steps (DMAD) |
|---|---|---|---|
| Landscape small 448×256 | 3 min 46 s–3 min 53 s (3 runs) | 1 min 17 s–1 min 28 s (6 runs) | 1 min 26 s–1 min 28 s (6 runs) |
| Landscape medium 672×384 | 10 min 16 s–10 min 20 s (3 runs) | 2 min 57 s–3 min 05 s (6 runs) | 2 min 57 s–3 min 05 s (6 runs) |

- Landscape small DMAD was measured in a later time slot than Turbo (Turbo in the same slot was 1 min 27 s). The difference is not due to the LoRA.
- Sources: ~/Documents/work/h3c/dmad-test/REPORT.md and runs.log. REPORT.md also has a visual and audio comparison (Turbo has more detail, DMAD breaks down less, DMAD's music is 6–11 dB quieter. Audio was checked numerically only, not by ear).
- Draft article summarizing this: ~/Documents/work/h3c/note-article-H3MacPi-speed.md

Examples made this time with v0.4.4 (same M5, 24 GB, 20 steps, Standard, seed 7):
- 256×256, 5 s: 1 min 44 s (104 s)
- 512×512, 5 s: 5 min 59 s (359 s)
- Landscape medium at 2x (1344×768), 5 s: 6 min 09 s (369 s)

## Available media

| Asset | Content | Source/version | Draft caption |
|---|---|---|---|
| `docs/assets/video/ex2.mp4` | A cat playing with a ball of yarn on a wooden floor, 512×512, 5 s, with sound | Generated on the author's Mac with H3MacPi v0.4.4 (re-encoded for the web) | "Square medium (512×512), 5 s. From text, 20 steps, Standard" |
| `docs/assets/video/ex3.mp4` | A person playing guitar in a square at dusk, 672×384 upscaled 2x to 1344×768, 5 s, with sound | same as above | "Landscape medium upscaled 2x (1344×768), 5 s" |
| `docs/assets/video/ex1.mp4` | The same prompt as ex2 at 256×256 | same as above | "The square small (256×256) tried first in Getting Started" |
| `docs/assets/images/app-window.jpg` | The actual v0.4.4 window (same screen in v0.4.7) | Actual v0.4.4 screen | "The H3MacPi screen" |
| `docs/assets/images/app-lora.jpg` | The LoRA tab of Model Manager. Turbo and DMAD are registered, and "step schedule" is Auto (Euler) / Auto (re-noise) | Actual v0.4.7 screen (light mode) | "Step schedule and audio shift can be chosen per LoRA (v0.4.7)" |
| `docs/assets/images/app-advanced.jpg` | Advanced Settings (after resetting to defaults) | Actual v0.4.4 screen (same in v0.4.7) | "The Advanced Settings screen" |
| ~/Documents/work/h3c/note-figures/01_speed-chart.png | Graph of the time to make one 5 s video (20 steps / Turbo / DMAD, landscape small and medium) | Median of the October 13, 2026 measurements | "M5, 24 GB, 5 s, from text. From the generate button to the finished file (median)" |
| App icon | `native/H3MacPi/Packaging/AppIcon.icns` | Repository | — |
| YouTube "Running Girl 2" | https://youtu.be/PZrm470rGo0 | The author's channel (confirmed public; content not watched) | If used, the author should check the content |

The prompt for each video is in the examples on `docs/index.html`.

## Unconfirmed points

- Speed on Apple Silicon other than M5; operation with less than 24 GB of memory
- Results with Japanese prompts
- Time to build the int8 cache (the app says "tens of seconds to about a minute", but it has not been measured)
- Screenshots of the model download screen at first launch and the "H3 model" tab of Model Manager (not taken. The Model Manager "LoRA" tab and Advanced Settings have been shot)

## Wording not to carry over from the existing note article

- Old requirements such as "macOS 13 or later" → correct is macOS 15 or later
- "164 GB with FL2VA" → correct is about 144.1 GB (134.2 GiB)
- Calling 512×512 "Large" on the current screen → 512×512 is square "Medium". "Large" is 768×768
- "1980×1088" → correct is 1920×1088 (landscape large at 2x). It is not 1920×1080, nor exactly 16:9
- Wording implying "Fast Mode (experimental)" works on M4 or older chips → M5-class GPUs only
- Using "Fast Mode" to refer to the compute mode, the speed setting and the experimental fast mode together → these are three separate settings
- "DMAD is planned for the next version" / "supported in a development build" → supported in the distributed app since v0.4.6. In v0.4.5 and earlier it runs with the Euler method and comes out dark and blurry
- "v0.4.4 is the latest" / "H3MacPi-0.4.4.dmg" → the latest is v0.4.7 (October 14, 2026)
