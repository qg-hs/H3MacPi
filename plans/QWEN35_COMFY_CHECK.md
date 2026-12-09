# Procedure for trying Plato's Key for Qwen3-VL in ComfyUI on a CUDA machine (2026-11-28)

English | [简体中文](QWEN35_COMFY_CHECK.zh-Hans.md) | [繁體中文](QWEN35_COMFY_CHECK.zh-HK.md)

Check whether the matrices from `kamahara/Qwen3-VL-PK-MiniMax-H3` (Hugging Face, revision `7fd37b0104f3f8ed055de9b50946be33554a843a`) can be used in ComfyUI. Until now they have only been tried in H3MacPi, which is Mac-only.

This document is written so the work can be done with it alone. A person may proceed by hand, or it may be handed to a Claude session on this machine.

## 1. What to check

The H3 video model reads rows from a text encoder (the output of layer 50 of Qwen3-VL-32B-Instruct) as conditioning. The published matrices map the outputs of intermediate layers of Qwen3-VL-4B/2B to these rows.

There are 3 things to check.

1. **Can it be read with ComfyUI nodes?** If not, where it stops (the error text).
2. **If it can be read, does it produce the same rows as H3MacPi?** Dump the rows for the same prompt and compare with the reference rows in this package (produced by the H3MacPi engine).
3. **Do the video and audio show the same tendencies as H3MacPi?** Place them next to a video made with the 32B encoder. In particular, whether the Japanese dialogue (kanji) in the station prompt is spoken correctly.

Depending on the node, it may not match in the following points. Record which one was hit.

- The source model is Qwen3-VL (the predecessor's matrices are Qwen3.5 or Gemma 4).
- Taking an intermediate layer (layer 28 for 4B, layer 20 for 2B) without the final normalization. If the node applies RMSNorm to the hidden state, the rows will not match.
- Replacing the first row with `sink_out` in the matrix file (the value measured with 32B). The node has a setting to restore its own value (`inject_token0_sink`).
- The 4-layer matrix writes the layer order in `donor_layers`. This notation does not exist in the predecessor's format.
- H3's dialogue tags `<d>` and `</d>` must be passed as single tokens (IDs 151669 and 151670). The plain Qwen3-VL tokenizer splits `<d>` into 3 tokens as characters.

## 2. Contents of the package

| Location | Contents |
|---|---|
| `prompts/` | 5 prompts to try (table below) |
| `reference/<件>_4b.safetensors`, `_2b`, `_4b4layer` | Rows produced by the H3MacPi engine with the 3 published matrices (`embedding` BF16 [rows, 5120], `ids` I32) |
| `reference/<件>_32b.safetensors` | H3's own 32B rows (same shape) |
| `clipproj/h3macpi_qwen3vl_4b_tap28.safetensors`, `…_2b_tap20` | The same matrices in a form closer to ClipProj (`W`, `mean_in`, `std_in`, `mean_out`, `std_out`, `sink_out`, metadata `tap`). Not published. For trying with the ClipProj node |
| `custom_nodes/h3macpi_rows/` | A node that dumps ComfyUI CONDITIONING to a file (written for this check) |
| `tools/compare_comfy.py` | Compare dumped rows against the reference rows and the 32B rows |
| `tools/rows_diff.py` | Compare two row files |

| Case | Contents | Seed |
|---|---|---|
| `ten1` | English narration (a street performer on a pier) | 33 |
| `tenl` | Station scene with English dialogue | 20261128 |
| `tja1` | Japanese narration (a flower shop after closing) | 28 |
| `tstation` | Station scene with Japanese dialogue (kanji) | 20261128 |
| `tstationk` | The same dialogue written in kana | 20261128 |

- In the 3 station cases, a person carrying luggage says the line "I'll carry half". The combination of dialogue and speaker is odd, but it does not hinder comparing encoders.
- The settings used when making videos in H3MacPi are 672×384, 124 frames (141 frames for the 3 station cases), 20 steps.

## 3. Preparation

### 3.1 ComfyUI and nodes

- Use the latest ComfyUI. A version that can read MiniMax H3 is needed.
- The 3 nodes to install are as follows.

| Node | Source | License | Use |
|---|---|---|---|
| ComfyUI-H3-Text-Encoders | `https://github.com/alisson-anjos/ComfyUI-H3-Text-Encoders` | GPL-3.0 | Files in Plato's Key format. Mainly try with "Plato's Key Load Any HF Text Encoder (H3)" |
| ComfyUI-ClipProj | `https://github.com/nicolab28/ComfyUI-ClipProj` | MIT | The files in `clipproj/` |
| h3macpi_rows | Copy this package's `custom_nodes/h3macpi_rows` into `ComfyUI/custom_nodes/` | — | Dumping rows |

- Install each as described in its README (clone into `custom_nodes` and `pip install -r requirements.txt`).
- Only use the GPL node. Do not copy or modify its code.

### 3.2 Models

| Item | Source | Location |
|---|---|---|
| The 3 published matrices | `hf download kamahara/Qwen3-VL-PK-MiniMax-H3 --revision 7fd37b0104f3f8ed055de9b50946be33554a843a --local-dir <work dir>/pk` | `qwen3-vl/*.safetensors` into `ComfyUI/models/clip_projections/` |
| The 2 in `clipproj/` | This package | `ComfyUI/models/clip_projections/` |
| Qwen3-VL-4B-Instruct, 2B-Instruct (transformers form, BF16) | `hf download Qwen/Qwen3-VL-4B-Instruct` (8.9 GB), `Qwen/Qwen3-VL-2B-Instruct` (4.3 GB) | HF cache. Used by nodes that read HF models and by the comparison in §4 |
| Qwen3-VL-4B in ComfyUI form | According to the ClipProj README, `text_encoders/qwen3vl_4b_fp8_scaled.safetensors` from `Comfy-Org/Krea-2` (fp8) | `ComfyUI/models/text_encoders/`. For trying with ClipProj |
| MiniMax H3 ComfyUI version (video model, VAE, 32B text encoder) | `Comfy-Org/MiniMax-H3` | As in the ComfyUI README. Used for the videos in §7 |

- Check the SHA-256 of the published matrices against `SHA256SUMS` in the repository.
- Large downloads (the MiniMax H3 body) are only needed when proceeding to §7.

## 4. Stage 0: With transformers alone, do we get the same rows on CUDA?

Before ComfyUI, see whether the published example implementation produces the same rows as H3MacPi on this machine. If this does not match, the premise itself collapses.

```sh
cd <work directory>
for c in ten1 tenl tja1 tstation tstationk; do
  for k in "4b qwen3vl_4b" "2b qwen3vl_2b" "4b4layer 4layer_qwen3vl_4b"; do
    set -- $k
    python pk/examples/encode_prompt.py pk/qwen3-vl/minimax_h3_32b_pk_ridge_$2.safetensors \
        "$(cat comfy_check/prompts/$c.txt)" out/${c}_$1_transformers.safetensors
    python comfy_check/tools/compare_comfy.py out/${c}_$1_transformers.safetensors comfy_check/reference $c $1
  done
done
```

- Pay attention to the filename combinations. The 4-layer matrix is `minimax_h3_32b_pk_ridge_4layer_qwen3vl_4b.safetensors`, with `4layer` inserted right after `pk_ridge`. `$2` in the loop above is matched to this name.
- `encode_prompt.py` computes on CUDA if CUDA is available.

**Criteria:** For the "ComfyUI vs H3MacPi" rows (here, comparing transformers and H3MacPi),

- The number of rows is the same, and the position of `<d>` is also the same.
- The median cosine is 0.999 or above, and the median relative difference is less than 2%. BF16 computation differs slightly between Mac (MPS) and CUDA, so they will not match exactly.

## 5. Stage 1: The Plato's Key node (ComfyUI-H3-Text-Encoders)

1. In "Plato's Key Load Any HF Text Encoder (H3)", choose `Qwen/Qwen3-VL-4B-Instruct` as the source model and `minimax_h3_32b_pk_ridge_qwen3vl_4b.safetensors` as the matrix.
2. Connect the prompt to make CONDITIONING, and connect it to "H3MacPi: Save conditioning rows". Set `name` to something like `tstation_4b_pk`.
3. Running creates `ComfyUI/output/h3macpi_rows/<name>.safetensors`. Compare with the following.

   ```sh
   python comfy_check/tools/compare_comfy.py ComfyUI/output/h3macpi_rows/tstation_4b_pk.safetensors comfy_check/reference tstation 4b
   ```

4. Change the node settings and see which matches H3MacPi. Setting names may differ by node version. Try what is on screen.
   - Layer specification: 28 (or leave it to the file metadata)
   - Hidden state normalization (`layer_norm_hidden_state`, etc.): on/off
   - Restore the first row (`inject_token0_sink`): on/off
5. Do the same with 2B (`…_qwen3vl_2b`, layer 20) and 4 layers (`…_4layer_qwen3vl_4b`). The 4-layer matrix may be rejected on load. In that case, record the error text as-is.
6. Try at least 2 prompts, `tstation` (with `<d>`) and `ten1` (without `<d>`).

**What to look at:**

- **Number of rows:** If it differs from H3MacPi, the tokenization or the fixed template differs. If `<d>` becomes 3 tokens, only `tstation` increases in count.
- **Norm of the first row:** About 15,000 for the 32B rows. It changes if the node restores a different value.
- **Row cosine:** Should drop significantly when normalization is applied.

## 6. Stage 2: The ClipProj node

1. In ComfyUI's CLIP loader, load `qwen3vl_4b_fp8_scaled.safetensors`.
2. Pass `clipproj/h3macpi_qwen3vl_4b_tap28.safetensors` to the ClipProj node. See the ClipProj README for the node name and how to connect the inputs.
3. Dump rows as in §5 and compare with `compare_comfy.py … 4b`.
4. Try `…_2b_tap20` for 2B only if a Qwen3-VL-2B in ComfyUI form is available.

- ComfyUI's 4B is fp8, so it will likely deviate slightly from matrices fitted in BF16. Even if the median cosine is around 0.99, whether it shows in the video is checked in §7.
- This file was fitted with `tags: keep` (passing `<d>` through as ID 151669). How the ClipProj node splits `<d>` can also be told from the number of rows.

## 7. Stage 3: Video and audio

For the path whose rows roughly matched H3MacPi in §5 or §6, make videos with the MiniMax H3 ComfyUI workflow.

- The 2 to compare:
  - (a) The 32B text encoder (the standard MiniMax H3 configuration)
  - (b) The matrix path
- Cases and settings:
  - The 3 cases `tstation`, `ten1`, `tja1`. If there is time, `tstationk` and `tenl` too.
  - Size, frame count, and seed are as in the §2 table. Steps are 20; sampler and CFG are the defaults of each workflow.
- What to look at:
  - Whether the picture follows the text.
  - How the `tstation` line the line about carrying half if it is heavy is read.
  - How easy the English dialogue is to hear.
- Results in H3MacPi (for reference; made with the 4B, layer-28 matrix):
  - The kanji dialogue differed only in the first word; the rest was correct.
  - The kana dialogue was correct.
  - The English dialogue was fast.
  - Japanese narration (`tja1`) does not follow the text, the same as 32B.

## 8. What to return

Collect everything in `comfy_check_result/` and return it to the M5 (the same NAS location is fine).

- `report.md`. Write the following items.
  - Machine (GPU, VRAM, OS)
  - ComfyUI commit, each node's commit or version, PyTorch and transformers versions
  - For each path tried: whether it could be read (if not, the error text), the settings used, and the output of `compare_comfy.py`
  - Results of watching and listening to the videos
- The dumped row files (`h3macpi_rows/*.safetensors`).
- Stage 0 outputs (`out/*_transformers.safetensors`).
- The videos made and the ComfyUI workflow JSON.

## 9. Criteria for judgment

| Result | Meaning |
|---|---|
| Same number of rows, median cosine with H3MacPi 0.999 or above | The same conditions as H3MacPi are achieved in ComfyUI too. The path and settings can be written in the model card |
| Same number of rows, but 0.99–0.999 | Differences from fp8 or computation. Usable if no difference is visible in the video |
| Different number of rows, or below 0.99 | One of the layer, normalization, first row, or `<d>` differs. Record which setting brings it closer |
| Cannot be loaded | Record the error text. Countermeasures (node version, file form) are considered on the M5 side |

- Do not upload anything to the published repository. Return the results to the M5 first.
