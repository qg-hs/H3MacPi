# 在 M4 Max 上擬合矩陣的交接（2026-11-27）

[English](QWEN35_FIT_HANDOFF.md) | 簡體中文 | [繁體中文](QWEN35_FIT_HANDOFF.zh-HK.md)

為在 M4 Max 的另一個會話中完成 `QWEN35_ENCODER_PLAN.md` 附錄 A.9 的工作（自行擬合從小 Qwen3-VL 對映到 H3 的 32B 條件的矩陣）而準備的軟體包和步驟。M5（24 GB）側負責 Q0b 的其餘部分，以及使用所得矩陣生成和試聽。

## 1. 要做什麼

- H3 的影片模型將 Qwen3-VL-32B 第 50 層的輸出（每個 token 一行 5,120 個值）作為條件讀取。
- 小 Qwen3-VL（2B/4B）與 32B 共享相同的 tokenizer，因此同一句話會產生相同的行數。用嶺迴歸（按公式求解，不訓練）擬合將小模型的行對映到 32B 行的矩陣。
- 測量擬合出的矩陣是否比公開矩陣更接近 32B（對 Qwen3.5，英文散文行的接近度為 0.91–0.93，投影 + LoRA 為 0.957），尤其是在日文和臺詞行上。

## 2. 交接內容

放在 M5 的 `~/H3MacPi-models/qwen35/handoff/`。

| 檔案 | 內容 | 大小 |
|---|---|---|
| `qwen35-q0.patch` | 引擎和工具的全部改動（22 個檔案）。應用到 `main` 的 `c28a678` | 140 KB |
| `QWEN35_FIT_HANDOFF.md` | 本檔案 | — |
| `QWEN35_ENCODER_PLAN.md` | 計劃書的副本（未提交版本。歷史見附錄 A.5–A.9） | — |
| `q0_rows32/` | 用於驗證。由 M5 引擎寫出的 17 個測試用例的 32B 條件（用於 §5） | 17 MB |

此外，M4 Max 側還需要以下內容：

| 項目 | 來源 | 大小 |
|---|---|---|
| H3 的 32B 文字編碼器和 tokenizer | **M5 的已交付到 Mac Studio**（2026-11-27 使用者的通知）。確認 `text_encoder/` 和 `tokenizer/` 兩個資料夾都存在。將包含它們的所在位置傳給 `fit_all.sh` 中的 `H3` | 18.2 GB |
| `Qwen/Qwen3-VL-2B-Instruct`、`Qwen/Qwen3-VL-4B-Instruct` | 從 Hugging Face 下載（可以從 M5 複製） | 4.0 GB、8.3 GB |

- **使用與 M5 相同的 32B 檔案。** 這樣矩陣才能與“應用實際使用的 32B 條件”一致。M5 的是 `qwen3vl_32b_minimax_h3-Q4_K_M.gguf`（18,218,065,024 位元組，SHA-256 `11e6efe70a57ce7f4838c47bdbd1a1c4b8ce10e2b7747f1b065990b70f4b05fc`）。
- tokenizer 資料夾需要同時包含 `tokenizer.json` 和 `tokenizer_config.json`（後者使 `<d>` 和 `</d>` 成為特殊 token）。
- 除了補丁，也可以選擇提交到分支 `qwen35-q0` 並推送（在 M4 Max 上就只需 fetch）。如有指示，M5 側會執行。

## 3. M4 Max 側的準備工作

```sh
# 1) 引擎。從 H3MacPi 倉庫的 c28a678 建立工作樹，並應用補丁
cd <H3MacPi 倉庫>
git fetch origin
git worktree add -b qwen35-q0 ~/H3MacPi-models/qwen35/src c28a678
cd ~/H3MacPi-models/qwen35/src
git apply <收到的>/qwen35-q0.patch
make build/bin/h3_text_rows_batch        # 不需要 CCV_DIR（只使用文字編碼器）

# 2) Python（M5 上使用的版本：Python 3.12、torch 2.15.0、transformers 5.23.0、
#    safetensors 0.8.0、numpy 2.5.4、tokenizers 0.23.3、huggingface_hub 2.4.0）
python3.12 -m venv ~/H3MacPi-models/fit-venv
~/H3MacPi-models/fit-venv/bin/pip install torch==2.15.0 transformers==5.23.0 safetensors numpy tokenizers huggingface_hub

# 3) 小模型
~/H3MacPi-models/fit-venv/bin/hf download Qwen/Qwen3-VL-2B-Instruct --local-dir ~/H3MacPi-models/qwen35/Qwen3-VL-2B
~/H3MacPi-models/fit-venv/bin/hf download Qwen/Qwen3-VL-4B-Instruct --local-dir ~/H3MacPi-models/qwen35/Qwen3-VL-4B
```

- `~/Documents` 會同步到 Google Drive，因此請把權重、特徵和輸出放在 `~/H3MacPi-models` 下。
- 預留約 40 GB 可用空間（32B 18.2 GB、小模型 12.3 GB、特徵 9.4 GB、條件 0.6 GB）。

## 4. 步驟

`tools/qwen35_phase0/fit_all.sh` 會逐階段執行。當位置與預設值不同時，透過環境變數傳入。

```sh
cd ~/H3MacPi-models/qwen35/src/tools/qwen35_phase0
export PY=~/H3MacPi-models/fit-venv/bin/python
export H3="$HOME/Library/Application Support/H3MacPi/Imported/MiniMax-H3 GGUF/Ref2VA"   # text_encoder/ 和 tokenizer/ 所在的位置
# FIT（輸出，預設 ~/H3MacPi-models/qwen35/fit）、VL2B、VL4B、COUNT（預設 480）也可以用同樣方式修改

./fit_all.sh prompts    # 寫出用於擬合的提示詞
./fit_all.sh rows32     # 收集 32B 的條件（引擎，GPU）
./fit_all.sh collect    # 收集 2B/4B 的層輸出（PyTorch，GPU）
./fit_all.sh sweep      # 求解矩陣並比較接近程度（CPU）
```

| 階段 | 做什麼 | 輸出 | 耗時 |
|---|---|---|---|
| `prompts` | 用固定隨機種子從詞表生成提示。在任何 Mac 上都會得到相同的檔案 | `fit/prompts/` 中的 496 條提示（479 條用於擬合 + 17 個測試用例）。按名稱順序拼接所有檔案後，SHA-256 的開頭為 `dcf3f8b08ae54e9a` | 數秒 |
| `rows32` | 使用引擎的 32B，逐條寫出條件和 token ID。已完成的會跳過，因此中斷後可以繼續 | `fit/rows32/<name>.safetensors`（約 56,000 行，0.6 GB） | **在 M5 上，每條提示約 5.6 秒**（約 125 token 的句子，且沒有其他程式佔用 GPU 時）。496 條約需 45–50 分鐘。同時執行 2 條會降到每條 27 秒，所以不要與其他 GPU 工作重疊。根據前 10 條顯示的時間（`10 of 496 done … s`）估算 M4 Max 的耗時 |
| `collect` | 收集 2B/4B 的 9 層輸出，對 `<d>` 做 2 種處理 | `fit/x_2b_keep`、`x_2b_quotes`、`x_4b_keep`、`x_4b_quotes`（合計 9.4 GB） | 在 M5 CPU 上每條提示 5 秒。在 GPU 上快得多 |
| `sweep` | 求解下表中的組合。不寫出矩陣，只寫接近度報告 | `fit/reports/<name>.txt`、`.json` | 每個需數十秒到幾分鐘 |

`sweep` 比較的內容：

| 內容 | 組合 |
|---|---|
| 單層 | 2B：0、8、12、16、20、24、26、27、28。4B：0、8、16、20、24、28、32、35、36（最後一個數字是經過最終歸一化的輸出） |
| 多層 | 2B：16+28、0+28、0+16+28、0+12+20+28、0+8+16+24+28。4B 同理 |
| `<d>` 的處理 | 原樣輸入（keep）或替換為引號（quotes） |
| 有/無標準化 | 與 `--plain` 比較（與公開矩陣相同的公式） |
| 提示數量 | `--part 0.5`（用一半資料擬合）。如果從一半到全部接近度仍有提升，就值得增加提示 |

單次額外執行：`./fit_all.sh one <features> <layer> [fit.py options]`。

**寫出矩陣**（在決定要帶回的候選之後）：

```sh
mkdir -p $FIT/keys
$PY fit.py --features $FIT/x_2b_keep --index $FIT/prompts/index.json --layers 28 \
    --out $FIT/keys/vl2b_L28.safetensors --report $FIT/keys/vl2b_L28.json
```

## 5. 與 M5 的驗證（`rows32` 之後執行一次）

由於使用相同的 32B 和相同的引擎，17 個測試用例的條件應與 M5 幾乎相同。

```sh
$PY compare_rows.py $FIT/rows32 <收到的>/q0_rows32
```

- token ID 必須全部相同。如果不同，說明 tokenizer 資料夾不同（例如缺少 `tokenizer_config.json`）。
- 由於 GPU 不同，行可能無法逐位一致。如果最小余弦低於 0.999，就要懷疑 32B 檔案不同。

## 6. 如何閱讀報告和判斷標準

`fit.py` 對每個 λ 報告“未用於擬合的 10% 提示”上的接近度，選擇最佳 λ，並按類別報告接近度。

| 值 | 含義 |
|---|---|
| `cos median`、`p10`、`min` | 與 32B 行的餘弦相似度（逐行）的中位數、第 10 百分位和最小值 |
| `scaled` | 對每個通道縮放後測得的餘弦。用於觀察是否被少數大值通道拖累 |
| `norm` | 行範數的比值（越接近 1 越好） |
| `held <category>` | 未用於擬合的提示按類別的值。`inside <d>` 是臺詞內的行，`tags` 是 `<d>` 和 `</d>` 的行 |
| `q0_<case>` | 測試用例（單獨寫出的句子。不包括在擬閤中） |

應關注的點：

1. **英文散文行**（`held en`、`q0_e3`）達到 0.957 或以上。這是投影 + LoRA（Qwen3.5-9B）的值，也是日文臺詞能夠用假名正確說出的水平。公開矩陣為 0.91–0.93，連假名都會丟失聲音。
2. **日文行和臺詞內的行**（`held ja`、`held ja_line inside <d>`、`held kana_line inside <d>`、`q0_d2 inside <d>`、`q0_d2k inside <d>`、`q0_j1`）。由於分隔符不同，Qwen3.5 無法測量這些，這次是主要關注點。
3. **2B 是否足夠，還是需要 4B？**
4. **使用多層是否能改善？** 如果改善很小，1 層更好（1 層、無歸一化的矩陣可以直接被當前引擎的 `H3_TEXT_PROJECTION` 讀取）。
5. **是否過擬合？** 如果 `fitted`（用於擬合的行）與 `held out` 的差異很大、與 `--part 0.5` 的差異很大，或只有測試用例偏低，說明提示太少或措辭範圍太窄。增加 `COUNT` 或擴充套件 `corpus.py` 中的詞表。

**對比參考**（在 M5 上用相同定義測得的 Qwen3.5 值。由於 Qwen3.5 的分隔符不同，只比較了字元位置匹配的行。計劃書附錄 A.9）：

| 報告行 | 9B + 投影 + LoRA | 9B + 矩陣（公開） | 2B + 矩陣（公開） |
|---|---|---|---|
| `q0_e3` | 0.957 | 0.926 | 0.914 |
| `q0_e1`、`q0_e2` | 0.795、0.886 | 0.809、0.864 | 0.789、0.826 |
| `q0_j1`、`q0_j2` | 0.858、0.813 | 0.635、0.619 | 0.721、0.712 |
| `q0_d1 inside <d>`（英文） | 0.935 | 0.869 | 0.859 |
| `q0_d2 inside <d>`（漢字） | 0.866 | 0.783 | 0.725 |
| `q0_d2k inside <d>`（假名） | 0.853（發音正確） | 0.789（部分缺失） | 0.720（缺失更多） |
| `q0_d1`、`q0_d2`（臺詞外） | 0.970、0.965 | 0.945、0.935 | 0.939、0.925 |

- Qwen3.5 只能在大約一半的行上測量臺詞內的值。小 Qwen3-VL 可以在所有行上測量，因此略有不同。
- **目標**：英文散文行 0.957 或以上，假名臺詞內 0.85 或以上，日文句子（`q0_j1`）0.86 或以上。

不要僅憑接近度數字做決定。把好的候選帶回 M5，生成臺詞用例並試聽（在 M5 上，`keys_gen.sh` 從構建條件一直到帶音訊的影片）。

## 7. 要帶回的內容

| 項目 | 大小 |
|---|---|
| `fit/reports/` 的全部 | 小 |
| `fit/keys/` 中的候選矩陣和報告（2B 的 1 層為 42 MB，4B 的 1 層為 52 MB，與層數成正比） | 數十到數百 MB |
| 如果改動了工具或詞表，其 diff（`git diff`） | 小 |

在 M5 側，用 `apply.py` 為測試用例構建條件，並用 `run.py gen <name>` 生成。若要在 M4 Max 上一直做到生成，需要 `CCV_DIR=<ccv-mfa location> make build/bin/h3_generate_cli` 以及應用的注意力快取（`run.py` 頂部的 `CACHE`）。

## 8. 需要遵守的規則

- ComfyUI 節點（`ComfyUI-Qwen3.5-H3`、`ComfyUI-H3-Text-Encoders`）的程式碼是 GPL-3.0，因此不要複製。只使用公式和公開說明。
- 不要使用 llama.cpp、MLX 執行時或 Ollama。參考計算使用 PyTorch；產品是我們自己的引擎。
- 僅在該會話中獲得使用者許可後才下載。僅在使用者要求時提交和推送。
- 本次擬合不包括圖像輸入（參考圖像、首尾圖像）。僅文字。
- 在純 Qwen3-VL 嵌入表中，`<d>`（151669）和 `</d>`（151670）是內容相同的未使用行。`quotes` 則改為放入左雙引號“和右雙引號”。

## 9. 給另一個會話的首次指示示例

> 閱讀 `plans/QWEN35_FIT_HANDOFF.md` 和 `plans/QWEN35_ENCODER_PLAN.md` 的附錄 A.5–A.9，按照交接步驟擬合從 Qwen3-VL-2B/4B 對映到 H3 的 32B 條件的矩陣。按以下順序進行：準備（§3）、4 個階段（§4）、與 M5 的驗證（§5），然後根據 §6 的要點總結結果，並列出一批要帶回的候選矩陣。允許下載 Qwen3-VL-2B 和 4B。不要提交。

## 10. 當前狀態（M5 側）

| 項目 | 狀態 |
|---|---|
| `h3_text_rows_batch` | 已在 17 個測試用例上執行。8 個純文字用例與現有轉儲（`H3_TEXT_INPUT_DUMP`）逐位一致。token ID 與用 transformers 讀取 H3 的 tokenizer 資料夾相同。這就是 `q0_rows32/` |
| `corpus.py` | 已執行（496 條提示。確認不同 Python 也會產生相同檔案） |
| `collect.py`、`fit.py`、`apply.py`、`fit_all.sh`、`compare_rows.py` | 用 8 個測試用例的小資料（895 行）在 CPU 上完整執行過。尚未在數字有意義的規模上執行 |
| 補丁 | 已確認可以應用到乾淨的 `c28a678` |
| 引擎中的載入 | 透過將 `fit.py` 生成的 1 層矩陣（帶 `tap`）直接傳入引擎的 `H3_TEXT_PROJECTION` 路徑進行了驗證。2B 和 4B 都能載入，與 PyTorch（`apply.py`）的差異為每行中位數 0.75–0.84%（BF16 舍入的量級），首行逐位一致。**1 層、無歸一化的矩陣（最後一個編號以外的層）可以原樣在引擎中使用** |
