# Additional procedure 1 (2026-11-28): Align the dialogue tags and check with video

English | [简体中文](QWEN35_COMFY_CHECK_ADDENDUM1.zh-Hans.md) | [繁體中文](QWEN35_COMFY_CHECK_ADDENDUM1.zh-HK.md)

Based on the results of stages 0 and 1, please try the following.

## Interpreting the results

- Stage 0 passed. The published files and example implementation produce the same rows as H3MacPi on CUDA too.
- Stage 1 (the Plato's Key node) is usable for sentences without dialogue. All 3 could be read, the layer is as in the file, and no normalization is applied. Apart from the first row, the rows are the same as H3MacPi.
- The reason rows shift for sentences with dialogue is that the plain Qwen3-VL `tokenizer_config.json` lacks H3's tags. H3's `tokenizer_config.json` is just Qwen3-VL's with 7 tags (`<d>`, `</d>`, `<|cutoff|>`, `<|lyrics_start|>`, `<|lyrics_end|>`, `<|caption_start|>`, `<|caption_end|>`) added at the end in this order.
- The first row is replaced by the node with its own value. With the 1-layer matrix the direction is the same and only the norm differs by about 3%, but with the 4-layer matrix the direction is reversed (cosine −0.95). The impact can only be seen in video.

## Stage 1b: Add the tags to the source model's tokenizer

This package's `donor_tokenizer_h3/tokenizer_config.json` is Qwen3-VL-4B's (and 2B's; the same file) `tokenizer_config.json` with the above 7 added to the end of `additional_special_tokens`. As checked on the M5, with `tokenizer.json` unchanged, the transformers tokenizer using this file produced the same token IDs as H3MacPi for all 5 cases (`tstation` 177, `tstationk` 179, `tenl` 175. `<d>` is 151669).

1. Prepare Qwen3-VL-4B-Instruct as a local folder (copy the whole HF cache snapshot. Weights may be hard links or symbolic links). Do the same for 2B.
2. Replace that folder's `tokenizer_config.json` with `donor_tokenizer_h3/tokenizer_config.json`.
3. Specify that local folder as the source model of "Plato's Key Load Any HF Text Encoder (H3)". If the node does not accept a path, record that and skip this.
4. Recompute the 3 cases with dialogue (`tenl`, `tstation`, `tstationk`) with the 3 matrices, and compare with `compare_comfy.py`.

What to look at:

- Whether the number of rows and the position of `<d>` become the same as H3MacPi.
- Whether the median cosine excluding the first row becomes around 0.9999, the same as sentences without dialogue.

## Stage 2 (ClipProj) may be skipped if there is not enough free space

Since sentences without dialogue passed with the Plato's Key node, lower the priority. With 5.3 GB of free disk, there may not be room for the 4B for ComfyUI (fp8).

## Stage 3: Video and audio (priority)

Make videos with the MiniMax H3 ComfyUI workflow, with the same seeds. Size, frame count, and seed are as in the README's §2 table.

| Case | (a) 32B | (b) 4B, 1 layer, tokenizer from stage 1b | (c) 4B, 4 layers, tokenizer from stage 1b |
|---|---|---|---|
| `tstation` (kanji dialogue) | Make | Make | Make |
| `ten1` (English narration) | Make | Make | If there is time |
| `tja1` (Japanese narration) | Make | Make | If there is time |

- (b) can stay at the node default (`inject_token0_sink` on).
- (c) is to see the impact of the first row's direction being reversed. If the picture breaks or the audio is disturbed, record it.
- If stage 1b does not go well, make (b) and (c) with the plain tokenizer and record how the `tstation` dialogue sounds.

The results of making the same cases in H3MacPi (for reference; 4B, 1 layer) are as follows.

- The kanji dialogue differed only in the first word; the rest was correct.
- English narration followed the text.
- Japanese narration does not follow the text, the same as 32B (it should be the same with the node).

## What to return

- `report.md` with the results of stage 1b and stage 3 added.
- The row files dumped in stage 1b.
- The videos from stage 3 and the workflow JSON.
