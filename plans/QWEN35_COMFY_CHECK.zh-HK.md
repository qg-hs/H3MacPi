# 在 CUDA 機器的 ComfyUI 中試用 Qwen3-VL 用 Plato's Key 的步驟（2026-11-28）

[English](QWEN35_COMFY_CHECK.md) | 簡體中文 | [繁體中文](QWEN35_COMFY_CHECK.zh-HK.md)

確認 `kamahara/Qwen3-VL-PK-MiniMax-H3`（Hugging Face，revision `7fd37b0104f3f8ed055de9b50946be33554a843a`）的矩陣能否在 ComfyUI 中使用。此前只在 Mac 專用的 H3MacPi 中試過。

本文寫得可以只靠它完成工作。可以人工手動進行，也可以交給這臺機器上的 Claude 會話。

## 1. 要確認什麼

H3 的影片模型把文字編碼器（Qwen3-VL-32B-Instruct 第 50 層的輸出）的行作為條件讀取。公開的矩陣把 Qwen3-VL-4B、2B 中間層的輸出對映到這些行。

要確認的有 3 點。

1. **能否用 ComfyUI 的節點讀取。** 讀不了時，卡在哪裡（錯誤文字）。
2. **能讀時，是否得到與 H3MacPi 相同的行。** 匯出相同提示詞的行，與本套件中的基準行（H3MacPi 引擎輸出的）比較。
3. **影片和聲音是否與 H3MacPi 呈現相同傾向。** 與用 32B 編碼器製作的影片並排比較。特別是車站提示詞中的日語臺詞（漢字）是否被正確說出。

根據節點不同，可能在以下幾點上不匹配。記錄遇到了哪一項。

- 原始模型是 Qwen3-VL（前人的矩陣是 Qwen3.5 或 Gemma 4）。
- 取中間層（4B 為第 28 層，2B 為第 20 層）時不施加最終歸一化。如果節點對隱藏狀態施加 RMSNorm，行就會不匹配。
- 把首行替換為矩陣檔案中的 `sink_out`（用 32B 測得的値）。節點有恢復自己值的設定（`inject_token0_sink`）。
- 4 層的矩陣用 `donor_layers` 寫層的排列。這種寫法在前人的格式中沒有。
- H3 的臺詞標籤 `<d>`、`</d>` 需要作為單個 token（ID 151669、151670）傳入。原生 Qwen3-VL 的 tokenizer 會把 `<d>` 當作字元切成 3 個 token。

## 2. 套件內容

| 位置 | 內容 |
|---|---|
| `prompts/` | 要試的 5 條提示詞（下表） |
| `reference/<件>_4b.safetensors`、`_2b`、`_4b4layer` | H3MacPi 引擎用公開的 3 個矩陣輸出的行（`embedding` BF16 [行, 5120]、`ids` I32） |
| `reference/<件>_32b.safetensors` | H3 自身 32B 的行（相同形狀） |
| `clipproj/h3macpi_qwen3vl_4b_tap28.safetensors`、`…_2b_tap20` | 相同矩陣的、接近 ClipProj 的形式（`W`、`mean_in`、`std_in`、`mean_out`、`std_out`、`sink_out`，後設資料 `tap`）。未公開。用於在 ClipProj 的節點中試用 |
| `custom_nodes/h3macpi_rows/` | 把 ComfyUI 的 CONDITIONING 匯出為檔案的節點（為本次確認編寫） |
| `tools/compare_comfy.py` | 將匯出的行與基準行、32B 的行對照 |
| `tools/rows_diff.py` | 比較兩個行檔案 |

| 件 | 內容 | 種子 |
|---|---|---|
| `ten1` | 英語敘述（棧橋上的街頭藝人） | 33 |
| `tenl` | 有英語臺詞的車站場景 | 20261128 |
| `tja1` | 日語敘述（打烊後的花店） | 28 |
| `tstation` | 有日語臺詞（漢字）的車站場景 | 20261128 |
| `tstationk` | 把相同臺詞用假名寫成的版本 | 20261128 |

- 車站的 3 件中，搬執行李的人說“我拿一半”。作為臺詞與說話者的組合有些奇怪，但比較編碼器沒有妨礙。
- 在 H3MacPi 中製作影片時的設定為 672×384、124 幀（車站 3 件為 141 幀）、20 步。

## 3. 準備

### 3.1 ComfyUI 與節點

- 使用最新的 ComfyUI。需要能讀取 MiniMax H3 的版本。
- 要安裝的節點有 3 個。

| 節點 | 獲取 | 許可證 | 用途 |
|---|---|---|---|
| ComfyUI-H3-Text-Encoders | `https://github.com/alisson-anjos/ComfyUI-H3-Text-Encoders` | GPL-3.0 | Plato's Key 格式的檔案。主要用“Plato's Key Load Any HF Text Encoder (H3)”試用 |
| ComfyUI-ClipProj | `https://github.com/nicolab28/ComfyUI-ClipProj` | MIT | `clipproj/` 的檔案 |
| h3macpi_rows | 把本套件的 `custom_nodes/h3macpi_rows` 複製到 `ComfyUI/custom_nodes/` | — | 匯出行 |

- 安裝方法按各自的 README（clone 到 `custom_nodes`，然後 `pip install -r requirements.txt`）。
- GPL 節點只使用，不復制或修改其程式碼。

### 3.2 模型

| 項目 | 獲取 | 放置位置 |
|---|---|---|
| 公開的 3 個矩陣 | `hf download kamahara/Qwen3-VL-PK-MiniMax-H3 --revision 7fd37b0104f3f8ed055de9b50946be33554a843a --local-dir <工作目錄>/pk` | 把 `qwen3-vl/*.safetensors` 放到 `ComfyUI/models/clip_projections/` |
| `clipproj/` 的 2 個 | 本套件 | `ComfyUI/models/clip_projections/` |
| Qwen3-VL-4B-Instruct、2B-Instruct（transformers 形式，BF16） | `hf download Qwen/Qwen3-VL-4B-Instruct`（8.9 GB）、`Qwen/Qwen3-VL-2B-Instruct`（4.3 GB） | HF 快取。用於讀取 HF 模型的節點，以及 §4 的比較 |
| ComfyUI 形式的 Qwen3-VL-4B | 根據 ClipProj 的 README，為 `Comfy-Org/Krea-2` 的 `text_encoders/qwen3vl_4b_fp8_scaled.safetensors`（fp8） | `ComfyUI/models/text_encoders/`。用於在 ClipProj 中試用 |
| MiniMax H3 的 ComfyUI 版（影片模型、VAE、32B 文字編碼器） | `Comfy-Org/MiniMax-H3` | 按 ComfyUI 的 README。用於 §7 的影片 |

- 公開矩陣的 SHA-256 要與倉庫的 `SHA256SUMS` 對照。
- 下載較大的項目（MiniMax H3 本體）只在進入 §7 時需要。

## 4. 階段 0：只用 transformers，在 CUDA 上是否得到相同的行

在 ComfyUI 之前，先看公開的實現示例在這臺機器上是否也能輸出與 H3MacPi 相同的行。如果這裡不一致，前提本身就崩了。

```sh
cd <工作目錄>
for c in ten1 tenl tja1 tstation tstationk; do
  for k in "4b qwen3vl_4b" "2b qwen3vl_2b" "4b4layer 4layer_qwen3vl_4b"; do
    set -- $k
    python pk/examples/encode_prompt.py pk/qwen3-vl/minimax_h3_32b_pk_ridge_$2.safetensors \
        "$(cat comfy_check/prompts/$c.txt)" out/${c}_$1_transformers.safetensors
    python comfy_check/tools/compare_comfy.py out/${c}_$1_transformers.safetensors comfy_check/reference $c $1
  done
done
```

- 注意檔名的組合。4 層矩陣是 `minimax_h3_32b_pk_ridge_4layer_qwen3vl_4b.safetensors`，`4layer` 緊跟在 `pk_ridge` 之後。上面迴圈中的 `$2` 已按這個名稱對齊。
- `encode_prompt.py` 如果有 CUDA，就在 CUDA 上計算。

**標準：** 關於“ComfyUI vs H3MacPi”的行（這裡是 transformers 與 H3MacPi 的比較），

- 行數相同，`<d>` 的位置也相同。
- 餘弦中位數為 0.999 以上，相對差的中位數為 2% 以下。Mac（MPS）與 CUDA 的 BF16 計算略有不同，所以不會完全一致。

## 5. 階段 1：Plato's Key 的節點（ComfyUI-H3-Text-Encoders）

1. 在“Plato's Key Load Any HF Text Encoder (H3)”中，原始模型選 `Qwen/Qwen3-VL-4B-Instruct`，矩陣選 `minimax_h3_32b_pk_ridge_qwen3vl_4b.safetensors`。
2. 連線提示詞生成 CONDITIONING，再連線到“H3MacPi: Save conditioning rows”。`name` 設為 `tstation_4b_pk` 之類。
3. 執行後會生成 `ComfyUI/output/h3macpi_rows/<name>.safetensors`。用下面的命令比較。

   ```sh
   python comfy_check/tools/compare_comfy.py ComfyUI/output/h3macpi_rows/tstation_4b_pk.safetensors comfy_check/reference tstation 4b
   ```

4. 改變節點設定，看哪個與 H3MacPi 一致。設定名稱可能因節點版本而異。用畫面上有的項目試。
   - 層的指定：28（或者交給檔案的後設資料）
   - 隱藏狀態的歸一化（`layer_norm_hidden_state` 等）：開、關
   - 恢復首行（`inject_token0_sink`）：開、關
5. 2B（`…_qwen3vl_2b`，第 20 層）和 4 層（`…_4layer_qwen3vl_4b`）也做同樣的操作。4 層矩陣可能在載入時被拒絕。那種情況下，原樣記錄錯誤文字。
6. 提示詞至少試 `tstation`（有 `<d>`）和 `ten1`（無 `<d>`）這 2 件。

**觀察點：**

- **行數：** 如果與 H3MacPi 不同，就是 token 切分或固定模板不同。如果 `<d>` 變成 3 個 token，只有 `tstation` 數量增加。
- **首行的範數：** 32B 的行約為 15,000。如果節點恢復了別的值就會變。
- **行的餘弦：** 施加歸一化後，應該會大幅下降。

## 6. 階段 2：ClipProj 的節點

1. 在 ComfyUI 的 CLIP 載入中讀取 `qwen3vl_4b_fp8_scaled.safetensors`。
2. 把 `clipproj/h3macpi_qwen3vl_4b_tap28.safetensors` 傳給 ClipProj 的節點。節點名稱和輸入連線方法見 ClipProj 的 README。
3. 像 §5 一樣匯出行，用 `compare_comfy.py … 4b` 比較。
4. 2B 用的 `…_2b_tap20` 只在有 ComfyUI 形式的 Qwen3-VL-2B 時才試。

- ComfyUI 的 4B 是 fp8，因此預計會與用 BF16 擬合的矩陣略有偏差。餘弦中位數在 0.99 左右時，影片中是否出現差異在 §7 中看。
- 這個檔案按 `tags: keep`（把 `<d>` 以 ID 151669 原樣傳入）擬合。ClipProj 的節點如何切分 `<d>`，也可以從行數看出。

## 7. 階段 3：影片與聲音

對在 §5 或 §6 中行與 H3MacPi 大致一致的路徑，用 MiniMax H3 的 ComfyUI 流程製作影片。

- 比較 2 條：
  - (a) 32B 文字編碼器（MiniMax H3 的標準配置）
  - (b) 矩陣路徑
- 件與設定：
  - `tstation`、`ten1`、`tja1` 3 件。如果有時間，也做 `tstationk` 和 `tenl`。
  - 尺寸、幀數、種子按 §2 的表。步數為 20，取樣器和 CFG 用各自流程的預設值。
- 觀察點：
  - 畫面是否符合文字。
  - `tstation` 的臺詞“……要是重的話我拿一半”（……要是重的話，我拿一半）的讀法。
  - 英語臺詞是否容易聽清。
- H3MacPi 中的結果（參考。用 4B、第 28 層矩陣製作）：
  - 漢字臺詞只有第一個詞不同，其他都正確。
  - 假名臺詞正確。
  - 英語臺詞語速偏快。
  - 日語敘述（`tja1`）與 32B 一樣，不符合文字。

## 8. 希望返回的內容

彙總到 `comfy_check_result/`，返回給 M5（NAS 的同一位置即可）。

- `report.md`。寫以下項目。
  - 機器（GPU、VRAM、OS）
  - ComfyUI 的 commit、各節點的 commit 或版本、PyTorch 和 transformers 的版本
  - 對每條試過的路徑：能否讀取（讀不了則寫錯誤文字）、使用的設定、`compare_comfy.py` 的輸出
  - 觀看和聆聽影片的結果
- 匯出的行檔案（`h3macpi_rows/*.safetensors`）。
- 階段 0 的輸出（`out/*_transformers.safetensors`）。
- 製作的影片和 ComfyUI 工作流的 JSON。

## 9. 判定標準

| 結果 | 含義 |
|---|---|
| 行數相同，與 H3MacPi 的餘弦中位數為 0.999 以上 | 在 ComfyUI 中也能得到與 H3MacPi 相同的條件。可以在模型卡中寫明該路徑和設定 |
| 行數相同，但為 0.99〜0.999 | fp8 或計算的差異。影片中看不出差異就可以使用 |
| 行數不同，或低於 0.99 | 層、歸一化、首行、`<d>` 中有一項不同。記錄用哪種設定能接近 |
| 無法讀取 | 記錄錯誤文字。應對（節點版本、檔案形式）由 M5 側考慮 |

- 不要向公開的倉庫上傳任何內容。結果先返回 M5。
