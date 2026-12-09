# 追加步驟 1（2026-11-28）：統一臺詞標籤、用影片確認

[English](QWEN35_COMFY_CHECK_ADDENDUM1.md) | 簡體中文 | [繁體中文](QWEN35_COMFY_CHECK_ADDENDUM1.zh-HK.md)

根據階段 0、1 的結果，希望嘗試以下內容。

## 對結果的理解

- 階段 0 合格。公開的檔案和實現示例在 CUDA 上也能輸出與 H3MacPi 相同的行。
- 階段 1（Plato's Key 的節點）在沒有臺詞的句子中可用。3 條都能讀取，層也與檔案一致，不施加歸一化。除去首行後，與 H3MacPi 的行相同。
- 有臺詞的句子中行發生偏移的原因，是原生 Qwen3-VL 的 `tokenizer_config.json` 中沒有 H3 的標籤。H3 的 `tokenizer_config.json` 只是在 Qwen3-VL 的版本末尾按此順序加了 7 個標籤（`<d>`、`</d>`、`<|cutoff|>`、`<|lyrics_start|>`、`<|lyrics_end|>`、`<|caption_start|>`、`<|caption_end|>`）。
- 首行會被節點替換為自己的值。1 層矩陣方向相同，只是範數相差約 3%，但 4 層矩陣方向相反（餘弦 −0.95）。影響只能透過影片觀察。

## 階段 1b：給原始模型的 tokenizer 加標籤

本套件的 `donor_tokenizer_h3/tokenizer_config.json`，是在 Qwen3-VL-4B（以及 2B。同一檔案）的 `tokenizer_config.json` 的 `additional_special_tokens` 末尾加上上述 7 個標籤。在 M5 上確認的結果是，`tokenizer.json` 保持不變，替換為此檔案的 transformers tokenizer 在 5 件中都輸出了與 H3MacPi 相同的 token ID（`tstation` 177、`tstationk` 179、`tenl` 175。`<d>` 為 151669）。

1. 把 Qwen3-VL-4B-Instruct 準備為本地資料夾（把 HF 快取的快照整體複製。權重可以用硬連結或符號連結）。2B 也同樣處理。
2. 把該資料夾的 `tokenizer_config.json` 替換為 `donor_tokenizer_h3/tokenizer_config.json`。
3. 在“Plato's Key Load Any HF Text Encoder (H3)”的原始模型中指定該本地資料夾。如果節點不接受路徑，記錄該情況並跳過此處。
4. 用 3 個矩陣重新計算有臺詞的 3 件（`tenl`、`tstation`、`tstationk`），用 `compare_comfy.py` 比較。

觀察點：

- 行數和 `<d>` 的位置是否與 H3MacPi 相同。
- 除去首行後的餘弦中位數，是否與沒有臺詞的句子一樣在 0.9999 左右。

## 階段 2（ClipProj）如果空間不足可以跳過

由於 Plato's Key 的節點已經透過了沒有臺詞的句子，降低優先順序。磁碟剩餘 5.3 GB 時，可能沒有餘量放置 ComfyUI 用的 4B（fp8）。

## 階段 3：影片與聲音（優先）

用 MiniMax H3 的 ComfyUI 流程，以相同的種子製作。尺寸、幀數、種子按 README 的 §2 表。

| 件 | (a) 32B | (b) 4B、1 層、階段 1b 的 tokenizer | (c) 4B、4 層、階段 1b 的 tokenizer |
|---|---|---|---|
| `tstation`（漢字臺詞） | 製作 | 製作 | 製作 |
| `ten1`（英語敘述） | 製作 | 製作 | 有時間的話 |
| `tja1`（日語敘述） | 製作 | 製作 | 有時間的話 |

- (b) 保持節點的預設值（`inject_token0_sink` 開）即可。
- (c) 是為了觀察首行方向相反這一情況的影響。如果畫面崩壞或聲音紊亂，記錄下來。
- 如果階段 1b 不順利，就用原生 tokenizer 製作 (b)(c)，記錄 `tstation` 的臺詞聽起來如何。

在 H3MacPi 中製作相同件的結果（參考。4B、1 層）如下。

- 漢字臺詞只有第一個詞不同，其他都正確。
- 英語敘述符合文字。
- 日語敘述與 32B 一樣不符合文字（節點中應該也相同）。

## 希望返回的內容

- 在 `report.md` 中加上階段 1b 和階段 3 的結果。
- 階段 1b 中匯出的行檔案。
- 階段 3 的影片和工作流的 JSON。
