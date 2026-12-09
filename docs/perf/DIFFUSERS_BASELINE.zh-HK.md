# Diffusers 引入計劃 P0：基準測量與緩衝壽命

[English](DIFFUSERS_BASELINE.md) | 簡體中文 | [繁體中文](DIFFUSERS_BASELINE.zh-HK.md)

測量日期：2026 年 11 月 17 日  
物件：`DIFFUSERS_H3_ADOPTION_PLAN.md` 的 P0，以及根據其結果追加的 P0b（8.2 節、4.1 節）  
分支：`diffusers-p0`（在 `52372a9` 上加入測量用的改動和 P0b 的改動）

第 3~7 節的數值是引入 P0b 之前（`activated` 擁有專用緩衝的狀態）的測量。引入 P0b 之後，int8 路徑的活性區域從 158.4 變為 116.4 KiB/token。P0b 之前的狀態可以用 `H3_DISABLE_DIT_ACTIVATED_IN_QKV=1` 復現。

## 1. 結論

1. **在這臺 Mac（M5、24GB）的應用設定下，DiT 的記憶體並不構成制約。** DiT 階段的峰值為「固定部分＋158.3 KiB×token 數」，即使是 960×544、15 秒（55,785 token）也只有 10.4~10.9GiB。先到達極限的是時間。該條件下 20 步約需 2.9 小時，其中 87% 是 Attention（第 5 節）。
2. **活性區域全部是實記憶體。** GPU 只要寫過一部分的緩衝，所有頁面都會常駐。int8 路徑的 `qkv` 只用了三分之一，但整個緩衝都在消耗記憶體（第 7 節）。
3. **在不分割的情況下把活性區域減少了 26%（P0b，預設啟用）。** 讓 `activated` 與 `qkv` 緩衝共用，並把 `qkv` 縮小到該大小，就從 158.4 變為 116.4 KiB/token。輸出在影片的 17 種配置和靜態圖模型的 4 種配置上，幀（圖像）與 latent 都按位一致（8.2 節。其中 2 種配置不在共用範圍內，用於確認仍按原樣工作）。這比計劃書中 P1（FFN 分割）的紙面估算（35 KiB/token）更大，而且沒有核心改動。
4. **SDPA 的執行方式（full／chunked）不改變記憶體，時間差也在 6% 以內。** 「透過切換方式減少記憶體」的方案沒有效果（第 6 節）。
5. **記憶體預估（`h3_plan.c`）在 int8 路徑上高估了 2~4GiB。** 原因是把所有模式都用了 BF16 路徑的係數（199.5 KiB/token、固定 4GiB）（第 4 節）。P0b 把 int8 路徑的係數改為 126 KiB/token，並改為計入 LoRA 檔案的大小（4.1 節）。
6. **文字編碼器在 T2V 中約 6 秒，不到整體的 1%。** ClipProj（P3）在時間上的優勢在 T2V 中並不存在。另一方面，512×512、5 秒時文字編碼器（4.75GiB）是整個程序的峰值。
7. **時間測量必須在 AC 電源下進行。** 這臺 Mac 設定為電池供電時啟用低電力模式，DiT 會慢約 1.7 倍（第 5 節）。

## 2. 測量條件

| 項目 | 內容 |
|---|---|
| 硬體 | MacBook Pro（Mac17,2）、Apple M5、統一記憶體 24GB、macOS 27.0（26A428） |
| 模型 | 已匯入應用的「MiniMax-H3 GGUF」（DiT 為 `minimax_h3_fl2va_pruned-Q4_K.gguf`，文字編碼器為 `qwen3vl_32b_minimax_h3-Q4_K_M.gguf`）。公開版的 BF16 checkpoint 不在這臺 Mac 上 |
| 執行路徑 | int8 快取（`dit_int8_v2.cache`）。與應用「高速、int8 快取」相同的設定：`H3_ATTENTION_CACHE`、`H3_INT8_STREAM_MLP=1`、`H3_QWEN_PREFETCH_DEPTH=1` |
| 近似 | 全部禁用：whole-velocity reuse 1、core reuse 1、無 token reduction、無 fast attention（ccv） |
| prompt／seed | "A cat playing with a ball of yarn."／7 |
| 執行 | `tools/perf/p0_run.sh`（以上述設定啟動 `build/bin/h3_generate_cli`，並保留設定 JSON 和日誌） |
| 計測 | `H3_MEMORY_TRACE=1`（各階段的 footprint 最大值）、`H3_PROFILE=1`、`H3_SDPA_LOG=1`，以及本次新增的 `H3_DIT_ARENA_TRACE=1` |

日誌、設定 JSON、影片、用於比較的幀和 latent 都在 `~/H3MacPi-models/diffusers-p0/`（倉庫之外）。

用例：

| 用例 | 尺寸 | 幀數 | DiT 的 token 數 |
|---|---|---|---|
| A | 512×512 | 124（5 秒） | 9,895 |
| B | 768×768 | 124（5 秒） | 21,735 |
| C | 960×544 | 362（15 秒） | 55,785 |

`h3_generate_cli` 預設不設定 `H3_INT8_STREAM_MLP`。這種情況下 int8 的 MLP 權重約 10.8GiB 會為所有塊常駐，256×256、22 幀時 DiT 階段的 footprint 也會達到 11.3GiB。`docs/TECHNICAL.md` 中的「768×768、15 秒峰值 21.09GiB」是這個 CLI 預設值下的數值，不是應用的設定。與應用比較的測量必須設定上面三個變數。

## 3. 各階段的記憶體

footprint 的最大值（GiB）。2 步的執行。

| 階段 | A | B | C |
|---|---|---|---|
| 文字編碼器 | 4.75 | 4.75 | 4.75 |
| 載入 DiT 之後 | 2.08 | 2.11 | 2.14 |
| DiT 去噪 | 3.94 | 5.73~5.75 | 10.44~10.90 |
| 影片 VAE 解碼 | 3.84~4.49 | 4.10~4.70 | 5.31~5.41 |

- 整個程序的峰值在 A 中是文字編碼器，在 B、C 中是 DiT。
- 影片 VAE 的峰值即使相同條件的執行也會波動約 0.5GiB。

## 4. DiT 記憶體的構成

| | A | B | C |
|---|---|---|---|
| 活性區域（分配量＝常駐量） | 1.50GiB | 3.28GiB | 8.42GiB |
| 每 token | 158.4 KiB | 158.3 KiB | 158.3 KiB |
| DiT 峰值 − 活性區域 | 2.44GiB | 2.46GiB | 2.31GiB |
| `h3_plan.c` 的預估 | 5.9GiB | 8.1GiB | 14.6GiB |
| 實測的 DiT 峰值 | 3.94GiB | 5.74GiB | 10.73GiB（第 2 次為 10.90GiB） |

- 2 步的執行中，DiT 峰值 ≒ 2.4GiB ＋ 158.3 KiB × token 數。
- 步數增加時固定部分也會增加。A 的 20 步中，載入後為 2.41GiB，DiT 峰值為 4.27GiB，比 2 步大 0.33GiB（AdaLN 的排程與步數成正比）。20 步的固定部分約為 2.75GiB。**2 步的縮短執行的峰值比 20 步的峰值小約 0.33GiB**，所以對縮短執行的值要加上這個差。
- 按此公式達到已安裝記憶體 85%（`h3_plan.c` 判定為「緊張」的邊界）的是 24GB 約 11.7 萬 token，16GB 約 7.2 萬 token。這是外推，實測只到 5.6 萬 token。
- P0b 之後每 token 為 116.4 KiB，按同樣計算 24GB 約為 15.9 萬 token，16GB 約為 9.7 萬 token（外推）。記憶體預估開始判定為「緊張」的點，在 24GB 上從約 8.6 萬 token 變為約 13.6 萬 token（固定 4.0GiB，係數 199.5→126 KiB）。
- SDPA（full 方式）內部的分配為 0.2~0.3GiB，與序列長度無關，幾乎恆定。

### 4.1 記憶體預估的係數（P0b 中修改）

`h3_plan.c` 的 DiT 階段預估為「固定 4.0GiB＋每 token 的係數＋每個文字行 64 KiB＋常駐的權重」。改動有兩點。

- **把 int8 路徑的係數改為 126 KiB/token。** 物件是具有張量運算單元的 GPU（M5），且既不是 SSD streaming 也不是 HyperFlow 的情況（`h3_plan_input.dit_int8`）。構成為：寬度 5,376 的 BF16 有 4 個（`hidden`、`mod_attention`、`attention_output`、token reduction 的退避部分），寬度 7,168 的 3 個，寬度 14,336 的 1 個，int8 的寬度 14,336 的 1 個。實測為 116.4 KiB/token（無 token reduction）。其他路徑，以及靜態圖的預估（`h3_image.c`。直接流式處理 int8 ConvRot 的路徑也在共用範圍內，但預估沒有改），仍為原來的 199.5 KiB/token。
- **加入 LoRA 檔案大小的 1.3 倍。** 在按塊流式處理的方式下，LoRA 的係數在去噪期間會留在 GPU 上。1.29GiB 的 LoRA 使 DiT 階段的峰值增加了 1.61GiB（4,547 token、4 步時從 2.97 變為 4.58GiB）。此前沒有計入，被 BF16 係數的餘量掩蓋了。

固定部分的 4.0GiB 沒有改。實測的固定部分為 2.45GiB（2 步）~2.78GiB（20 步），差額約 1.2GiB 成為餘量。core reuse 會追加 2 個寬度 5,376 的緩衝（實測 137.5 KiB/token），但沒有計入係數。約 6 萬 token 以內可容納在固定部分的餘量中。

| 配置（有共用） | token | 實測的 DiT 峰值 | 新的預估 |
|---|---|---|---|
| A、2 步 | 9,895 | 3.56GiB | 5.2GiB |
| A、20 步 | 9,895 | 3.88GiB | 5.2GiB |
| B、2 步 | 21,735 | 4.86~4.87GiB | 6.6GiB |
| C、2 步 | 55,785 | 8.67GiB | 10.7GiB（原為 14.6GiB） |
| 512×512、2 秒、LoRA、4 步 | 4,547 | 4.58GiB | 6.2GiB |
| 512×512、2 秒、resident、2 步 | 4,547 | 20.82GiB | 22.5GiB |

## 5. 時間

AC 電源（無低電力模式）下的值。A 為 20 步的執行，B、C 為 2 步的執行。

| | A | B | C |
|---|---|---|---|
| 文字編碼器 | 6.2 秒 | 6.2 秒 | 6.2 秒 |
| 去噪 1 步（full 方式） | 28.2 秒 | 94~96 秒 | 528~531 秒 |
| 其中 Attention（推算） | 15.7 秒（56%） | 68 秒（71%） | 461 秒（87%） |
| 其中 Attention 以外（推算） | 12.5 秒 | 27 秒 | 68 秒 |
| 影片 VAE 解碼 | 62 秒 | 107 秒 | 301 秒 |
| 20 步的去噪 | 565 秒（實測） | 約 32 分（換算） | 約 2.9 小時（換算） |

- A 的 20 步整體為 635 秒。構成為去噪 89%、影片 VAE 解碼 10%、文字編碼器 1%。每步的時間穩定在 28.0~28.8 秒。
- Attention 的時間按序列長度約 2 次方增長（A→B 為 1.9 次方，B→C 為 2.0 次方），其餘約按 1 次方增長。序列越長 Attention 越佔主導。
- 「Attention」與「其以外」的劃分是推算。full 方式的 SDPA 不計入 profile 的 GPU 時間（`root-gpu`），而 chunked 方式會計入，因此把 full 方式下的「牆上時間 − `root-gpu`」作為 Attention 的時間。
- 在達到 24GB 的 85% 的約 11.7 萬 token 處，按這種增長方式 1 步需要 30 分鐘以上。在這臺 Mac 上，時間會比 DiT 記憶體更早成為實用上的極限。

**電源的影響：** 這臺 Mac 設定為「電池供電時低電力模式」（`pmset -g custom`）。電池供電時 A 的 1 步為 47.3 秒（AC 電源的 1.68 倍），C 約為 1,000 秒（1.89 倍）。記憶體值不隨電源變化。比較時間的測量在 AC 電源下進行，並在執行前後記錄電源（`tools/perf/p0_run.sh` 會寫入 JSON 和日誌）。本次測量中，09:08~10:30 的執行（`b768_s2_chunked`、`c960_s2_full`、`a512_s2_base`／`share1`／`share2`、`b768_s2_share2`、`a512_s20_full`）是電池供電，`b768_s2_full` 中途換了電源。這些時間不使用。在 AC 電源下重測的執行名稱以 `_ac` 結尾。

## 6. SDPA 的執行方式

M5 上的預設是 full（MPSGraph 的一次呼叫）。與 `H3_SDPA_MODE=chunked` 做了比較。AC 電源，各 1 次，2 步。

| | full（第 1／2 步） | chunked（第 1／2 步） | DiT 峰值 full／chunked |
|---|---|---|---|
| A | 30.6／31.9 秒 | 33.2／32.9 秒 | 3.94／3.94GiB |
| B | 95.9／94.3 秒 | 91.3／92.8 秒 | 5.73／5.75GiB |
| C | 531.0／527.7 秒 | 513.6／496.9 秒 | 10.90／10.44GiB |

- 記憶體沒有差別（C 的 0.3~0.5GiB 之差，與相同 full 方式兩次執行為 10.73 和 10.90GiB 的程度相當）。int8 路徑中 Q、K、V 從一開始就以 head-major 建立，所以 chunked 方式不需要 scratch，full 方式也沒有在內部實體化分數矩陣。
- 時間差在 6% 以內，A 中 full 略快，B、C 中 chunked 略快。各只測 1 次，無法確定優劣。
- 計劃書 P0 項目 9、10 中的「長序列下 SDPA 方式的自動選擇」，作為減少記憶體的手段沒有效果。

## 7. 分配量與常駐量

**GPU 只要寫過一部分的緩衝，所有頁面都會常駐。** 單獨探針（分配 1GiB 的 BF16 緩衝，用 GPU 複製只寫前四分之一）的結果：

| 時點 | 程序的 footprint | 1GiB 緩衝的常駐量 |
|---|---|---|
| 剛分配後 | 無變化 | 0 |
| GPU 寫入前四分之一後 | +1.03GiB | 1.00GiB |
| GPU 又寫入末四分之一後 | 無變化 | 1.00GiB |

只是分配的緩衝不消耗記憶體，但一旦繫結到 GPU 運算，包含未寫入的部分在內整體都會變成實記憶體。計劃書 2.3 節中保留的這一點，答案是「不是表面的分配量，而是實記憶體」。

`H3_DIT_ARENA_TRACE=1` 在釋放 DiT 時顯示各活性區域的分配量與常駐量。3 個用例中所有區域的分配量與常駐量都一致。

## 8. 不伴隨分割的削減

### 8.1 活性區域的生命週期表

`allocate_activations()`（`src/model/h3_dit_setup.c`）分配、`run_block()`（`src/model/h3_dit_block.c`）使用的區域。寬度是每 token 的元素數，KiB 是每 token 的位元組數（BF16 為 2 位元組，int8 為 1 位元組）。「區間」是下面步驟的編號，表示該區域內容存活的範圍。

通常 H3、int8 路徑（M5）中一個塊的步驟：

1. （僅塊 0 和 token reduction 的邊界）AdaLN：`hidden` → `mod_attention`
2. QKV 投影＋歸一化＋RoPE：`int8_activation`（寬度 5,376。若尚未量化則從 `mod_attention` 量化）→ `query`、`key`、`value`
3. SDPA：`query`、`key`、`value` → `attention_heads`
4. Attention 輸出投影：`attention_heads` → `int8_activation`（寬度 7,168）→ `attention_output`
5. attention gate＋MLP AdaLN＋量化：`hidden`、`attention_output` → `hidden`（就地）、`int8_activation`（寬度 5,376）
6. MLP：`int8_activation`（寬度 5,376）→ FC1+SwiGLU → `activated` → 量化 → `int8_activation`（寬度 14,336）→ FC2 → `mlp_output`
7. MLP gate＋下一塊的 AdaLN＋量化：`hidden`、`mlp_output` → `hidden`（就地）、`int8_activation`（寬度 5,376。由下一塊的步驟 2 讀取）

| 區域 | dtype | 寬度 | KiB／token | 存活區間（int8 路徑） | 別名、共用 | 其他路徑的用法 |
|---|---|---|---|---|---|---|
| `hidden` | BF16 | 5,376 | 10.5 | 始終 | 無 | 相同 |
| `mod_attention` | BF16 | 5,376 | 10.5 | 1→2（僅塊 0 與邊界） | 無 | BF16、非融合、ConvRot、HyperFlow 中每塊 1→2 |
| `query`、`key`、`value` | BF16 | 7,168×3 | 42.0 | 2→3 | 無 | 相同 |
| `qkv` | BF16 | 21,504（P0b 之後，int8 路徑為 14,336） | 42.0（同上 28.0） | 前 7,168 寬度用於 3→4（作為 `attention_heads`） | `attention_heads`、`mod_mlp` 使用同一緩衝 | BF16 的 QKV 投影在步驟 2 使用全寬。HyperFlow 放置原始 Q（寬度 7,168）和 FC1 門的一半（寬度 14,336）。token reduction 在其後方退避原來的 `hidden` |
| `attention_output` | BF16 | 5,376 | 10.5 | 4→5、6→7（作為 `mlp_output`） | `mlp_output` 使用同一緩衝 | 相同 |
| `activated` | BF16 | 14,336 | 28.0 | 僅在 6 之內 | P0b 之後，int8 路徑中與 `qkv` 同一緩衝（8.2 節） | HyperFlow 在步驟 2 放置原始 K（寬度 7,168） |
| `int8_activation` | int8 | 14,336 | 14.0（按 128 行單位向上取整） | 在 2、4、5→6、6、7→下一個 2 處內容被替換 | 4 種用途共用 | 僅 int8 路徑 |
| `int8_activation_scales` | F32 | 14 | 0.06 | 同上 | 同上 | 同上 |
| `fc1` | BF16 | 28,672 | 56.0 | 僅在 6 之內 | 無 | 僅 BF16 的非融合 MLP（int8 路徑不分配） |
| `lowrank_tmp` | BF16 | 最大 rank | — | — | 無 | 僅 HyperFlow |
| `core_input`、`core_residual` | BF16 | 5,376×2 | 21.0 | 跨步 | 無 | 僅當 core reuse 為 2 以上 |

活性區域全部在生成開始時分配，直到生成結束都不釋放。因此「生命週期」有意義的地方，只是判斷區間不重疊的區域能否放在同一記憶體中。int8 路徑中以下組合不重疊。

- `attention_heads`（3→4）與 `activated`（6）。`activated` 的 14,336 寬度可容納在 `qkv` 的 21,504 寬度中。
- `query`、`key`、`value`（2→3）與 `activated`（6）。
- `mod_attention`（1→2）與 `attention_output`（4→7）。

### 8.2 讓 `activated` 與 `qkv` 共用（P0b，預設啟用）

把 int8 MLP 的活性（`activated`，寬度 14,336）放在 `qkv` 緩衝中，而不是專用緩衝。實現在 `allocate_activations()`（`src/model/h3_dit_setup.c`）中。核心、形狀、繫結 offset 都沒有改。

- **可以共用的理由：** FC1 寫入 `activated` 的時點，`qkv` 緩衝中的其他內容已經不再使用。`attention_heads` 已被 Attention 輸出投影讀完。MLP 的輸入（`mod_mlp`。只有不融合輸入量化的路徑才會放在 `qkv` 中）在 FC1 之前由另一條路徑量化到 `int8_activation`。
- **`qkv` 的大小：** 如果 QKV 投影也是 int8，投影會直接寫入 `query`、`key`、`value`，因此把 `qkv` 從寬度 21,504 縮小到 14,336。token reduction 把原來的 `hidden` 退避到 `qkv` 後方（縮小時使用量之後）。容納不下時，把 `qkv` 按該大小擴大。
- **不在範圍內（仍分配專用緩衝）：** BF16 的 MLP（M1~M4、SSD streaming。一邊讀 `mod_mlp` 一邊寫 `activated`）、HyperFlow（原始 Q 放在 `qkv`、原始 K 放在 `activated`，同時存在）、禁用活性區域別名的診斷配置、保留 BF16 權重的診斷配置。
- **禁用：** `H3_DISABLE_DIT_ACTIVATED_IN_QKV=1` 可回到專用緩衝。

| | 無共用 | 有共用（預設） |
|---|---|---|
| 活性區域（KiB／token） | 158.4 | 116.4 |
| A、2 步的 DiT 峰值 | 3.94GiB | 3.56GiB |
| B、2 步的 DiT 峰值 | 5.74GiB | 4.87GiB |
| C、2 步的 DiT 峰值 | 10.90GiB | 8.67GiB |
| A、20 步的 DiT 峰值 | 4.27GiB | 3.88GiB |
| core reuse 2 時（KiB／token） | 179.5 | 137.5 |

輸出的比較。用有共用（預設）與無共用（`H3_DISABLE_DIT_ACTIVATED_IN_QKV=1`）執行相同的生成，比較編碼前 RGB 幀的全部位元組和儲存的 latent 檔案（`tools/perf/p0_pair.sh`）。未特別註明的為 512×512、49 幀（4,547 token）、2 步、int8 快取、通常 H3。

| 配置 | 結果 |
|---|---|
| 基本（T2V） | 一致 |
| A（512×512、124 幀）的 20 步 | 一致（在設為預設之前實施） |
| 不融合輸入量化（`H3_DISABLE_FUSED_INT8_MLP_INPUT=1`） | 一致 |
| token reduction | 一致 |
| core reuse 2（4 步） | 一致 |
| token reduction＋core reuse 2（4 步） | 一致 |
| LoRA（Turbo 4 步、4 步） | 一致 |
| 指定首幀（5,067 token） | 一致 |
| Ref2VA、參考圖 1 張（5,067 token、Ref2VA 用快取） | 一致 |
| SDPA 使用 chunked 方式 | 一致 |
| FC2 使用按行的 scale（`H3SPIKE_INT8_ROW_FC2=1`） | 一致 |
| 256×256、9 幀（531 token） | 一致 |
| 45 個塊（`H3SPIKE_LAYERS=45`） | 一致 |
| resident（無快取，int8 權重全部常駐） | 一致 |
| HyperFlow H3 Flash INT8 ConvRot（4 步。不在共用範圍內） | 一致（活性區域兩者均為 169.0 KiB/token，無變化） |
| B（768×768、124 幀、21,735 token） | 一致（整體時間為 308.8 秒和 302.1 秒） |
| C（960×544、362 幀、55,785 token） | 一致（整體時間為 1,364.7 秒和 1,362.6 秒） |

靜態圖模型（`build/bin/h3_image_cli`，比較 PPM 圖像與 latent）：

| 配置 | 結果 |
|---|---|
| P-H3-Image（直接流式處理 int8 ConvRot 的路徑）、1024×1024、1,041 token | 一致（活性區域 160.0→118.0 KiB/token） |
| MiniMax H3 Image（相同路徑）、1024×1024、1,037 token | 一致 |
| P-H3-Image＋參考圖 1 張（編輯）、768×768、2,592 token | 一致 |
| P-H3-Image＋LoRA、768×768（帶 LoRA 時變為 BF16 的 SSD streaming，不在共用範圍內） | 一致（活性區域兩者均為 116.5 KiB/token，無變化） |

token reduction、core reuse、LoRA、按行 FC2、45 個塊的執行，已確認輸出與基本執行不同（設定生效）。不融合的路徑 GPU 的 dispatch 數多了 100（50 塊×2 步）。

未驗證：M1~M4 與 SSD streaming 的路徑（不在共用範圍內，分配不變。未在這臺 Mac 上執行）、唇同步（音訊固定）、片段續接、參考影片、ccv 的 Attention（帶 `CCV_DIR` 的構建）。這些在塊內的處理都與已驗證的配置相同。

### 8.3 其他候補

| 候補 | 預計 | 狀態 |
|---|---|---|
| 讓 `mod_attention` 與 `attention_output` 共用 | 10.5 KiB／token | 未著手。在 int8 融合路徑中只在塊 0 和邊界使用。需先確認 BF16、ConvRot 路徑的用法 |
| 讓 `h3_plan.c` 的係數按執行路徑區分 | 記憶體不減少，但 int8 路徑過大的「緊張」判定會消失 | 已實施（4.1 節） |
| SDPA 方式的自動選擇 | 無 | 撤回（第 6 節） |

## 9. GPU API 的行範圍支援（計劃書 P0 的項目 5）

- int8 的 MLP、線性、量化、QKV 核心全部以 offset 0 繫結緩衝（`h3_gpu_linear.m` 中 56 處，`h3_gpu_blocks.m` 中 239 處）。沒有指定行範圍的引數。
- 處理行範圍的先例有 3 個。BF16 的 TensorOps 線性（`h3_gpu_linear.m`，超過 2,048 行且不超過 3,072 行時按行範圍分割並用繫結 offset 處理）、chunked 方式的 SDPA（`h3_gpu_attention.m`，`MPSNDArray` 的位元組 offset）、帶 `_offset` 的 AdaLN、patch 投影、複製。
- 別名張量（`h3_gpu_tensor_alias_*`）需要頁邊界的 offset，且重疊的別名之間順序無法保證。用同一張量的另一個名字共用（`attention_heads` 與 `qkv`、本次的 `activated` 與 `qkv`）沒有這個限制。

## 10. 復現步驟

```bash
make h3_generate_cli
```

```bash
tools/perf/p0_run.sh a512_s2_full 512 512 124 2
```

按 P0b 之前的分配測量時：

```bash
tools/perf/p0_run.sh a512_s2_base 512 512 124 2 H3_DISABLE_DIT_ACTIVATED_IN_QKV=1
```

要調查某個設定的有無是否使輸出按位一致時（執行 2 次，比較幀和 latent。第 6 個引數只加在第 2 次上）：

```bash
tools/perf/p0_pair.sh v_token 512 512 49 2 H3_DISABLE_DIT_ACTIVATED_IN_QKV=1 H3SPIKE_TOKEN_REDUCTION=1
```

單獨執行並保留幀和 latent 時，把 `H3SPIKE_DUMP=<檔案>` 和 `H3SPIKE_SAVE_LATENT=<檔案>` 加到引數中。為了在記憶體耗盡前停止程序，指令碼會設定 `H3_MEMORY_LIMIT_GIB=22`。
