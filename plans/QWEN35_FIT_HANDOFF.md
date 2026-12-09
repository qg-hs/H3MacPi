# Handoff for fitting the matrices on an M4 Max (2026-11-27)

English | [简体中文](QWEN35_FIT_HANDOFF.zh-Hans.md) | [繁體中文](QWEN35_FIT_HANDOFF.zh-HK.md)

A package and procedure for doing the work in appendix A.9 of `QWEN35_ENCODER_PLAN.md` (fitting the matrices that map from the small Qwen3-VL to H3's 32B conditioning yourself) in a separate session on an M4 Max. The M5 (24 GB) side handles the rest of Q0b and generation/listening with the resulting matrices.

## 1. What to do

- The H3 video model reads the output of layer 50 of Qwen3-VL-32B (a row of 5,120 values per token) as conditioning.
- The small Qwen3-VL (2B/4B) has the same tokenizer as 32B, so the same sentence produces the same number of rows. Fit the matrix that maps the small model's rows to the 32B rows by ridge regression (solve by formula; no training).
- Measure whether the fitted matrices are closer to 32B than the published ones (for Qwen3.5; closeness 0.91–0.93 on English prose rows, 0.957 for projection + LoRA), especially on Japanese and dialogue rows.

## 2. What is handed over

It is placed in the M5's `~/H3MacPi-models/qwen35/handoff/`.

| File | Contents | Size |
|---|---|---|
| `qwen35-q0.patch` | All engine and tool changes (22 files). Apply to `main`'s `c28a678` | 140 KB |
| `QWEN35_FIT_HANDOFF.md` | This document | — |
| `QWEN35_ENCODER_PLAN.md` | Copy of the plan (uncommitted version. History in appendices A.5–A.9) | — |
| `q0_rows32/` | For verification. The 32B conditioning for the 17 test cases written by the M5 engine (used in §5) | 17 MB |

In addition, the M4 Max side needs the following:

| Item | Source | Size |
|---|---|---|
| H3's 32B text encoder and tokenizer | **The M5's have already been delivered to the Mac Studio** (user's notice on 2026-11-27). Check that the 2 folders `text_encoder/` and `tokenizer/` are both present. Pass the location containing them to `H3` in `fit_all.sh` | 18.2 GB |
| `Qwen/Qwen3-VL-2B-Instruct`, `Qwen/Qwen3-VL-4B-Instruct` | Download from Hugging Face (may be copied from the M5) | 4.0 GB, 8.3 GB |

- **Use the same 32B file as the M5.** This is so the matrices match "the 32B conditioning the app actually uses". The M5's is `qwen3vl_32b_minimax_h3-Q4_K_M.gguf` (18,218,065,024 bytes, SHA-256 `11e6efe70a57ce7f4838c47bdbd1a1c4b8ce10e2b7747f1b065990b70f4b05fc`).
- The tokenizer folder needs both `tokenizer.json` and `tokenizer_config.json` (the latter makes `<d>` and `</d>` special tokens).
- Instead of a patch, there is also the option of committing to branch `qwen35-q0` and pushing (on the M4 Max it becomes just a fetch). The M5 side will do it if instructed.

## 3. Preparation on the M4 Max side

```sh
# 1) Engine. Make a worktree from c28a678 of the H3MacPi repository and apply the patch
cd <H3MacPi repository>
git fetch origin
git worktree add -b qwen35-q0 ~/H3MacPi-models/qwen35/src c28a678
cd ~/H3MacPi-models/qwen35/src
git apply <received>/qwen35-q0.patch
make build/bin/h3_text_rows_batch        # CCV_DIR is not needed (only the text encoder is used)

# 2) Python (versions used on the M5: Python 3.12, torch 2.15.0, transformers 5.23.0,
#    safetensors 0.8.0, numpy 2.5.4, tokenizers 0.23.3, huggingface_hub 2.4.0)
python3.12 -m venv ~/H3MacPi-models/fit-venv
~/H3MacPi-models/fit-venv/bin/pip install torch==2.15.0 transformers==5.23.0 safetensors numpy tokenizers huggingface_hub

# 3) Small models
~/H3MacPi-models/fit-venv/bin/hf download Qwen/Qwen3-VL-2B-Instruct --local-dir ~/H3MacPi-models/qwen35/Qwen3-VL-2B
~/H3MacPi-models/fit-venv/bin/hf download Qwen/Qwen3-VL-4B-Instruct --local-dir ~/H3MacPi-models/qwen35/Qwen3-VL-4B
```

- `~/Documents` is synced to Google Drive, so put weights, features, and outputs under `~/H3MacPi-models`.
- Allow about 40 GB free (32B 18.2 GB, small models 12.3 GB, features 9.4 GB, conditioning 0.6 GB).

## 4. Procedure

`tools/qwen35_phase0/fit_all.sh` performs the stages one at a time. When locations differ from the defaults, pass them with environment variables.

```sh
cd ~/H3MacPi-models/qwen35/src/tools/qwen35_phase0
export PY=~/H3MacPi-models/fit-venv/bin/python
export H3="$HOME/Library/Application Support/H3MacPi/Imported/MiniMax-H3 GGUF/Ref2VA"   # where text_encoder/ and tokenizer/ are
# FIT (output, default ~/H3MacPi-models/qwen35/fit), VL2B, VL4B and COUNT (default 480) can be changed the same way

./fit_all.sh prompts    # write prompts for fitting
./fit_all.sh rows32     # collect 32B conditioning (engine, GPU)
./fit_all.sh collect    # collect layer outputs of 2B/4B (PyTorch, GPU)
./fit_all.sh sweep      # solve the matrices and compare closeness (CPU)
```

| Stage | What it does | Output | Guide |
|---|---|---|---|
| `prompts` | Make prompts from a word table with a fixed random seed. The same files result on any Mac | 496 prompts in `fit/prompts/` (479 for fitting + 17 test cases). The start of the SHA-256 of all files concatenated in name order is `dcf3f8b08ae54e9a` | Seconds |
| `rows32` | With the engine's 32B, write the conditioning and token IDs one at a time. Finished ones are skipped, so it can resume after stopping | `fit/rows32/<name>.safetensors` (about 56,000 rows, 0.6 GB) | **On the M5, about 5.6 s per prompt** (sentences of around 125 tokens, when nothing else uses the GPU). 45–50 minutes for 496. Running 2 at once dropped to 27 s each, so do not overlap with other GPU work. Estimate the M4 Max time from the first 10 shown (`10 of 496 done … s`) |
| `collect` | Collect the outputs of 9 layers of 2B/4B, with 2 treatments of `<d>` | `fit/x_2b_keep`, `x_2b_quotes`, `x_4b_keep`, `x_4b_quotes` (total 9.4 GB) | 5 s per prompt on the M5 CPU. Much faster on GPU |
| `sweep` | Solve the combinations in the table below. Do not write matrices; write only closeness reports | `fit/reports/<name>.txt`, `.json` | Tens of seconds to a few minutes each |

What `sweep` compares:

| What | Combinations |
|---|---|
| One layer at a time | 2B: 0, 8, 12, 16, 20, 24, 26, 27, 28. 4B: 0, 8, 16, 20, 24, 28, 32, 35, 36 (the last number is the output through the final normalization) |
| Multiple layers | 2B: 16+28, 0+28, 0+16+28, 0+12+20+28, 0+8+16+24+28. The same idea for 4B |
| Treatment of `<d>` | Enter as-is (keep) or replace with quotation marks (quotes) |
| With/without standardization | Comparison with `--plain` (the same formula as the published matrices) |
| Number of prompts | `--part 0.5` (fit on half). If closeness still improves from half to all, it is worth increasing prompts |

For a single additional run: `./fit_all.sh one <features> <layer> [fit.py options]`.

**Write out matrices** (once the candidates to bring back are decided):

```sh
mkdir -p $FIT/keys
$PY fit.py --features $FIT/x_2b_keep --index $FIT/prompts/index.json --layers 28 \
    --out $FIT/keys/vl2b_L28.safetensors --report $FIT/keys/vl2b_L28.json
```

## 5. Verification against the M5 (once, after `rows32`)

Since it is the same 32B and the same engine, the conditioning for the 17 test cases should be almost the same as the M5's.

```sh
$PY compare_rows.py $FIT/rows32 <received>/q0_rows32
```

- The token IDs must all be the same. If they differ, the tokenizer folder differs (e.g. `tokenizer_config.json` is missing).
- Rows may not match to the last bit because the GPU differs. If the minimum cosine is below 0.999, suspect that the 32B file is different.

## 6. How to read the report and criteria for judgment

`fit.py` reports closeness on "the 10% of prompts not used for fitting" for each λ, chooses the best λ, and reports closeness by category.

| Value | Meaning |
|---|---|
| `cos median`, `p10`, `min` | Median, 10th percentile, and minimum of the cosine similarity (per row) with the 32B rows |
| `scaled` | Cosine measured after scaling each channel. A view not pulled by a few channels with large values |
| `norm` | Ratio of row norms (closer to 1 is better) |
| `held <category>` | Values by category for prompts not used in fitting. `inside <d>` is rows inside dialogue, `tags` is rows of `<d>` and `</d>` |
| `q0_<case>` | Test cases (separately written sentences. Not included in fitting) |

What to look at:

1. **English prose rows** (`held en`, `q0_e3`) at 0.957 or above. This is the value for projection + LoRA (Qwen3.5-9B), the level at which Japanese dialogue could be spoken correctly in kana. The published matrices are 0.91–0.93, and even kana lost sounds.
2. **Japanese rows and rows inside dialogue** (`held ja`, `held ja_line inside <d>`, `held kana_line inside <d>`, `q0_d2 inside <d>`, `q0_d2k inside <d>`, `q0_j1`). These could not be measured for Qwen3.5 because the delimiters differ; they are the main interest this time.
3. **Is 2B enough, or is 4B needed?**
4. **Does using multiple layers improve it?** If the improvement is small, 1 layer is better (a 1-layer, no-normalization matrix can be read directly by the current engine's `H3_TEXT_PROJECTION`).
5. **Is it overfit?** If the difference between `fitted` (rows used for fitting) and `held out` is large, the difference from `--part 0.5` is large, or only the test cases are low, then there are too few prompts or the phrasing is narrow. Increase `COUNT` or broaden the word table in `corpus.py`.

**Reference for comparison** (Qwen3.5 values measured on the M5 with the same definitions. Because Qwen3.5 has different delimiters, only rows whose character positions matched were compared. Appendix A.9 of the plan):

| Report row | 9B + projection + LoRA | 9B + matrix (published) | 2B + matrix (published) |
|---|---|---|---|
| `q0_e3` | 0.957 | 0.926 | 0.914 |
| `q0_e1`, `q0_e2` | 0.795, 0.886 | 0.809, 0.864 | 0.789, 0.826 |
| `q0_j1`, `q0_j2` | 0.858, 0.813 | 0.635, 0.619 | 0.721, 0.712 |
| `q0_d1 inside <d>` (English) | 0.935 | 0.869 | 0.859 |
| `q0_d2 inside <d>` (kanji) | 0.866 | 0.783 | 0.725 |
| `q0_d2k inside <d>` (kana) | 0.853 (sounds correct) | 0.789 (partly missing) | 0.720 (more missing) |
| `q0_d1`, `q0_d2` (outside dialogue) | 0.970, 0.965 | 0.945, 0.935 | 0.939, 0.925 |

- Values inside dialogue could only be measured on about half the rows for Qwen3.5. The small Qwen3-VL can be measured on all rows, so they differ slightly.
- **Targets**: 0.957 or above on English prose rows, 0.85 or above inside kana dialogue, and 0.86 or above on Japanese sentences (`q0_j1`).

Do not decide on closeness numbers alone. Bring good candidates back to the M5, generate the dialogue cases, and listen (on the M5, `keys_gen.sh` goes from building conditioning to video with audio).

## 7. What to bring back

| Item | Size |
|---|---|
| All of `fit/reports/` | Small |
| Candidate matrices and reports in `fit/keys/` (42 MB for 1 layer of 2B, 52 MB for 1 layer of 4B, proportional to the number of layers) | Tens to hundreds of MB |
| If tools or the word table were changed, their diff (`git diff`) | Small |

On the M5 side, build the conditioning for the test cases with `apply.py` and generate with `run.py gen <name>`. To go as far as generation on the M4 Max, `CCV_DIR=<ccv-mfa location> make build/bin/h3_generate_cli` and the app's attention cache (`CACHE` at the top of `run.py`) are needed.

## 8. Rules to follow

- The code of the ComfyUI nodes (`ComfyUI-Qwen3.5-H3`, `ComfyUI-H3-Text-Encoders`) is GPL-3.0, so do not copy it. Use only the formulas and public explanations.
- Do not use llama.cpp, MLX runtimes, or Ollama. Reference computation is PyTorch; the product is our own engine.
- Download only after getting the user's permission in that session. Commit and push only when the user says so.
- Image inputs (reference images, first and last images) are not included in this fitting. Text only.
- In the plain Qwen3-VL embedding table, `<d>` (151669) and `</d>` (151670) are unused rows with identical contents. `quotes` uses “ and ” instead.

## 9. Example first instruction to another session

> Read `plans/QWEN35_FIT_HANDOFF.md` and appendices A.5–A.9 of `plans/QWEN35_ENCODER_PLAN.md`, and follow the handoff procedure to fit matrices that map from Qwen3-VL-2B/4B to H3's 32B conditioning. Proceed in the order: preparation (§3), the 4 stages (§4), and verification against the M5 (§5), then summarize the results according to the points in §6 and list candidate matrices to bring back. Downloads of Qwen3-VL-2B and 4B are permitted. Do not commit.

## 10. Current state (M5 side)

| Item | State |
|---|---|
| `h3_text_rows_batch` | Ran on the 17 test cases. The 8 text-only cases are identical to the last bit with the existing dump (`H3_TEXT_INPUT_DUMP`). The token IDs are the same as reading H3's tokenizer folder with transformers. This is `q0_rows32/` |
| `corpus.py` | Ran it (496 prompts. Confirmed that a different Python produces the same files) |
| `collect.py`, `fit.py`, `apply.py`, `fit_all.sh`, `compare_rows.py` | Run through on CPU with small data of 8 test cases (895 rows). Not yet run at a scale where the numbers are meaningful |
| Patch | Confirmed it applies to a clean `c28a678` |
| Loading in the engine | Verified by passing a 1-layer matrix from `fit.py` (with `tap`) directly to the engine's `H3_TEXT_PROJECTION` path. Both 2B and 4B load, the difference from PyTorch (`apply.py`) is 0.75–0.84% median per row (the size of BF16 rounding), and the first row is identical to the last bit. **A 1-layer, no-normalization matrix (layers other than the last number) can be used in the engine as-is** |
