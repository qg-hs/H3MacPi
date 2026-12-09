# H3MacPi / h3.c 加速路線圖

[English](SPEEDUP_ROADMAP.md) | 簡體中文 | [繁體中文](SPEEDUP_ROADMAP.zh-HK.md)

T2V/Ref2V 加速工作的待辦清單，於 2026-09-27 商定，附有每項工作背後的分析與測量。這是一份工程工作日誌，不是打磨過的檔案——它記錄了嘗試過什麼、什麼有效、什麼無效以及為什麼，這樣就不必把推理重做一遍。

2026-09-27 與使用者商定，此前審閱了 techno-edge 的 MiniMax-H3 加速文章（turbo 步數、int8 VAE、稀疏注意力 Sol-Attn/SLA/VSA）以及 Sol-Attn。第 3 項（int8 影片 VAE）最先實現（2026-09-27）：F32 transformer VAE 解碼器的 36 個 block linear 執行在 M5 int8 kernel 上，`H3_VAE_INT8=0` 可退出。實測 512x512/124 幀/4 步：VAE 解碼 108.0s → 37.0s，VAE GPU 峰值 9.45 → 2.83 GiB，端到端 250–270s → 186s；相對 F32 的 PSNR 為 46.4 dB（最差幀 44.9），視覺上完全一致。

第 1、2 項隨後完成（2026-09-27，面向 v0.2.0）：SpeedMode 的 quality/fast/fastest = 精確 / 45 層 + core reuse min(4, steps/5) / 再加 token reduction。實測 512x512/39fr/20 步：232.6s / 82.3s / 73.7s。疊加 40 層 + core 6 + token reduction + int8 行 FC2（61.0s）會把主體抹糊；僅 int8 行 FC2 沒有帶來加速，因此未採用。相對精確模式的 PSNR 對每種近似都約為 12 dB（軌跡改變構圖）——請以視覺判斷。LoRA 條目新增了 `recommendedSteps`（從 "4step" 名稱自動識別）來驅動步數。

剩餘待辦，按推薦順序排列：

## 1. 在 app/API 中暴露引擎已實現的加速開關

一個速度預設：`dit_layers` 45/40、`core_reuse` 4/6、`token_reduction`、`use_int8_row_fc2`（h3.h:77-92 稱這些為 "validated"）。`core_reuse>1` 與 `denoise_reuse>1` 互斥（h3.c 中有檢查）。在此之前 H3Engine.swift 根本沒有傳 `token_reduction`/`use_int8_row_fc2`。工作量小。

**狀態：已完成** — 見上文的條目總結（SpeedMode quality/fast/fastest）。

## 2. Turbo LoRA 步數預設

4/8 步——使用者在 `~/Documents/work/h3c/lora` 中有 FL2V turbo 4step v1.1/v1.2、8step v1.0 和 `minimax_h3_ref2v_turbo_4step_v0.1`。為每個 LoRA 條目新增 "recommended steps" 欄位。H3 本身已經無需 CFG。

**狀態：已完成** — 見上文的條目總結。

## 3. int8 影片 VAE

**狀態：已完成** — 見本檔案開頭。

## 4. 未融合 LoRA

**狀態：已完成** 2026-09-28，推送為 `fe0ad33`。GPU 權重重打補丁配隨機舍入，支援所有計算模式與疊加；不再有融合快取。參見另行記錄的多 LoRA 疊加工作（驗證過的 QKV/FC1 佈局事實、隨機舍入要求、成本、設計）。

## 5. Sol-Attn 風格塊稀疏注意力

arXiv 2607.24027。DiT 的聯合注意力使用 MPSGraph 內建的 SDPA（`h3_gpu.m` 的 `h3_gpu_sdpa`）——因此這首先需要一個自定義 Metal flash-attention kernel（參考：philipturner/metal-flash-attention，MIT，與 ccv/Draw Things 同源）。演算法：64 token 的 Q/KV 塊，代理分數 = mean(Q_blk)·mean(K_blk)，每個 query 塊閾值 tau = mu + beta·sigma，跳過的塊用零階項近似，前 20% 的步數和第一層使用稠密計算（在 NVIDIA 上約 85% 稀疏度，端到端 2-3x）。工作量大（從零編寫自定義 Metal flash-attention + 稀疏選擇 kernel，有真實的正確性風險）。

**狀態：進行中，已大量原型驗證，尚未整合。** 這一項是迄今為止調查最多的工作。下面總結每一輪。

### 微基準測試（2026-09-28）

路線圖本身要求的門檻檢查，在寫 kernel 之前進行：一個獨立工具連結 `libh3.a` 公開的 `h3_gpu.h`，在從真實 H3MacPiSpike 執行中讀到的真實序列長度下，單獨計時 `h3_gpu_sdpa_bf16` 與四個 block linear（qkv/out/fc1/fc2）（曾臨時在 `h3_dit.c` 中加入 `H3_DEBUG_ROWS`，隨後還原）。關鍵是，將 SDPA 與 int8 量化的 linear（`h3_gpu_linear_int8_bf16`，匹配真實 M5 預設 fast path——`dit->int8_qkv`/`int8_mlp`/`int8_attention_out`）比較，而不是與普通 BF16 linear 比較，因為量化加速了 linear 卻沒有加速 SDPA，從而提高了注意力在更快路徑中的*佔比*。

實測一個 DiT 塊中 attention_share（M5，int8 linear）：

| 解析度 / 幀數 | 序列長度 | 注意力佔比 |
|---|---|---|
| 512² / 39fr（app 的短/預設片段） | 3204 | 17.8% |
| 384² / 124fr | 5744 | 28.9% |
| 768² / 124fr | 21728 | 65.7% |

證實了 FLOPs 估算的方向（注意力佔比隨序列長度增長，在長/大片段中佔主導），但短片段的數字低於早先約 25% 的 FLOPs 估算。按 Sol-Attn 自身約 85% 稀疏度的上限：512²/39fr 時整塊加速約 15%，而 768²/124fr 時約 56%——因此這一項對 app 現在依賴的短 4 步 Turbo LoRA 片段收益很小，而對長/大 T2V 和 Ref2V 收益很大。

### 實際門檻比預期更高

使用者選擇針對長/大片段繼續推進 #5。隨即發現了一件大幅改變難度估計的事：`h3_gpu_sdpa`（`h3_gpu.m` 的 `h3_gpu_sdpa_graph`）**不是**樸素/手工的 MPSGraph 組合——它是 MPSGraph 自己的原生 `scaledDotProductAttentionWithQueryTensor:...` op，即 Apple 廠商最佳化的融合注意力 kernel。實測其吞吐與 BF16 稠密 linear 相比（相同 dtype、相同 GPU，來自上面的微基準）：SDPA 達到 10.1–12.7 TFLOP/s，而 `h3_gpu_linear_bf16` 為 13.6–14.2 TFLOP/s——即**在這臺 M5 上約為實際 BF16 matmul 上限的 75–90%**。那裡不存在一個"免費"的稠密 kernel 收益；在加入任何稀疏性之前，先達到廠商 SDPA 的水平才是真正的門檻。

### v1：樸素標量 kernel——慢 63 倍

構建並做了正確性測試的第一個自定義分塊線上 softmax Metal kernel（`h3_flash_attn_dense_bf16`，僅作實驗草稿），匹配 `h3_gpu_sdpa_bf16` 的行主序 `[seq, heads, head_dim]` 佈局：`TILE_Q=32`（每個 query 行一個執行緒，一個 simdgroup/threadgroup）、`TILE_KV=16`、用於 K/V tile 與輸出累加器的 threadgroup 記憶體（24 KiB）。在真實規模（seq=3204，heads=56）下與 CPU（Accelerate `cblas_sgemm`）雙 matmul softmax 參考實現對比驗證正確：`max_abs_err` 8e-6、`max_rel_err` 0.37%，與 BF16 舍入一致——分塊/索引計算是正確的。

但其**實測效能為 1477 ms，而同樣的 56 頭/seq=3204 注意力 MPSGraph 只需 23.3 ms——約慢 63 倍**，因為它是純粹的每執行緒標量點積（每 threadgroup 32 個執行緒，遠低於此 GPU 的 SIMD/矩陣單元寬度），沒有使用 `simdgroup_matrix` 或本程式碼庫中 NAX kernel 已在別處使用的 Metal 4 tensor 原語（`metal_tensor`/`MetalPerformancePrimitives`）。

**教訓：** 值得釋出的 kernel 需要基於矩陣單元的分塊（`simdgroup_matrix` 或 Metal 4 tensor ops），才能接近廠商的稠密度，之後稀疏性才可能有所幫助——即便 Sol-Attn 約 85% 的跳過率，也只有當*被計算*塊的每塊成本與廠商 SDPA 相差一個小倍數（而不是 63 倍）時才有收益。

### v2：矩陣單元稠密注意力——差距縮小到 2.1x

重建為 3-pass 設計，而不是 v1 融合的每執行緒標量迴圈，逐字複用 `h3_linear_bf16_nax_r128`（與本程式碼庫已用於 DiT 自身投影、以及 `h3_gpu_lora_delta_bf16` 已驗證的 `b[rows,K] @ at[cols,K]^T` GEMM 相同的 Metal 4 `matmul2d` TensorOps kernel）來做 QK^T 和 P@V，另加一個新的小型行 softmax kernel（`h3_softmax_rows_bf16`）和一個用於 V 的轉置 kernel。

經驗確認（`h3_linear_bf16_nax_r128` 沒有公開 API 檔案——`MetalPerformancePrimitives.h` 只是 12 行的樁）其緩衝區佈局為：`input`/`weight` 行主序、歸約維度（`input_dim`）連續，`output` 行主序且 `output_dim` 連續——即恰好是本項目自然的 `[rows, head_dim]` 連續 Q/K 佈局，QK^T 無需轉置；P@V 需要將 V 預先轉置為 `[head_dim, kv_seq]`。約束由 `h3_gpu_lora_delta_bf16` 自身的檢查確認：N/`output_dim` tile 必須是 64 的精確倍數（kv_seq 向上填充，填充在 softmax kernel 中透過 `valid_columns` 截斷遮蔽為 -inf 等效值，因此貢獻恰好為零）；M/`rows` tile 不需要填充（硬體處理不齊的最後一塊行 tile，與 kernel 自身註釋一致）。

**正確性：** 在真實規模下驗證（seq=3204，heads=56，抽頭 0 與 CPU 參考對比）——`mean_abs_err` 2.1e-6，`max_abs_err` 1.6e-5（BF16 精度下限，與 v1 同量級）；那個 8% 的 "max relative error" 讀數是接近零分母造成的偽影（發生在真實值為 0.000001 處），不是 bug。

**效能**，從 v1 的 63x 分兩步迭代下降：

- 樸素逐頭排程（56 頭 x 4 個 kernel，每頭 commit+wait）：78.1 ms（其中 13.8 ms 是純 CPU 重排複製，是測試框架的偽影，將每頭 Q/K/V 從模型的 `[seq,heads,head_dim]` 佈局解交錯到 kernel 需要的緊密打包緩衝區）。
- 將全部 56 頭分批到**一個**命令緩衝區（單次 commit+wait）而不是 56 次：**49.3 ms**——確認大部分逐頭成本是命令緩衝區提交/同步開銷，而非計算。
- 對比 MPSGraph 原生 SDPA：23.3 ms。**差距約 2.1x，從 63x 降下來。**

這大大改變了前景：Sol-Attn 自身約 85% 的塊跳過率在 2.1x 的每 tile 效率差距下已經能帶來真正收益（0.15 × 2.1 ≈ 廠商稠密時間的 0.32——仍然是注意力時間約 3x 的減少），而剩餘的差距還有具體、尚未嘗試的槓桿：(a) 一個小型 Metal 重排 kernel（或直接對交錯佈局做跨步 tensor 檢視，完全避免重排）來替代每頭的 CPU memcpy；(b) 更少/更大的排程（在一次 matmul 呼叫內批次處理各頭，而不是 4 次排程 x 56 頭）；(c) 將 softmax 融合進 QK^T 或 P@V pass，以減少一次 kernel 啟動以及 `scores` 的一次全域性記憶體往返。

### v3：QK^T 塊跳過——一個真實、已驗證的收益（1.19–1.26x）

在 v2 之上加入了 mean(Q_blk)·mean(K_blk) 代理評分、每行 tile 閾值 tau = mu + beta·sigma，以及一個對角±1 錨點（始終保留的區域性塊），完全跳過被遮蔽的 QK^T tile 的 `matmul2d.run()`（`h3_linear_bf16_nax_r128_masked` 在執行前檢查每個 (row_tile,col_tile) 位元組掩碼；`h3_softmax_rows_masked_bf16` 將被遮蔽的 64 列組視為排除，使用與 v2 中序列填充掩碼相同的零貢獻機制）。此原型中 PV 保持完全稠密。

第一次嘗試是一個真實的教訓，而不僅僅是實現 bug：在每個 (row_tile,col_tile) threadgroup 對內部重新計算 mean(Q_tile) 和 mean(K_tile)——複雜度為 O(row_tiles·col_tiles·tile_rows·head_dim)，而不是應有的 O(seq·head_dim)，因為每個 tile 的均值只依賴於一個軸。結果：稀疏反而*比*稠密更慢（94.6ms vs 77.7ms，批處理命令緩衝區後為 53.8ms vs 49.5ms），儘管跳過了約 72% 的 QK^T tile——樸素的標量代理評分 pass 花費的實際時間超過了它所門控的張量核心 matmul。

> **針對此硬體的通用教訓：** 由於稠密 matmul 現在確實很快（矩陣單元 tile，距廠商約 2x），任何門控/評分機制都必須同樣便宜（對 seq 線性、跨 tile 複用部分結果），否則它會吃掉全部收益甚至更多。

修復方法是拆分為 `h3_block_means_bf16`（每個軸的 tile 均值只歸約一次，O(seq·head_dim)）和 `h3_block_dot_means_bf16`（在小的均值緩衝區上做一次極小的 O(row_tiles·col_tiles·head_dim) 點積 pass，例如 26×51×128 ≈ 170k 次乘加——相對一個 QK^T tile 微不足道）。

修復之後，在結構化合成 Q/K 上測量（8 個隨機 "cluster" 方向分配給 64 行塊 + 噪聲，因為 iid 隨機資料沒有可利用的冗餘，無法公平測試稀疏性），M5，seq=3204/heads=56，兩個階段都批處理命令緩衝區：

| beta | 保留 tile 比例 | 加速（QK^T 稀疏，PV 仍稠密） |
|---|---|---|
| 0.0 | 29.1% | 1.20x |
| 0.3 | 27.6% | 1.20x |
| 0.6 | 27.5% | 1.22x |
| 0.9 | 27.5% | 1.20x |
| 1.5 | 18.1% | 1.26x |

加速在遠低於跳過率的水平上趨於平穩（例如跳過 82% → 只快 26%）——這是預期的 Amdahl 定律上限，因為 PV（約一半 FLOPs）保持完全稠密，而固定開銷（代理評分、softmax、排程）不隨跳過率縮小。**這是真實、經過驗證的證據，表明該機制有效，並且一旦評分 pass 本身足夠便宜，就能帶來真正的實際耗時收益**——不再是紙面估算。

這次執行的質量訊號**還**不可信，需要真實模型資料而非合成資料：`mean_abs_err`（0.0014）在 beta=0.6 時超過了 `mean|reference|`（0.00076），而合成生成器的 64 行 "cluster" 粒度與用於評分/遮蔽的 128 行 Q-tile 粒度不匹配（每個 Q tile 跨越兩個 cluster，稀釋了其均值）——可能至少解釋了部分糟糕數字，但在對真實影片質量影響得出任何結論之前，需要用真實 DiT 塊啟用來檢查。

### v4/v5：PV 稀疏性——負面結果

也嘗試對 PV 做稀疏化。按實現方式淨結果為負，這是一個真實且有價值的發現，但還不是收益。由於單次 `h3_linear_bf16_nax_r128` 呼叫總是在內部對完整宣告的 K 範圍做歸約（沒有檔案化/已知安全的部分 K 切片），為規避該風險，先**壓縮**每個行 tile 存活的 64 寬 KV 塊到緊密打包的緩衝區（兩個新的 gather kernel：`h3_gather_column_blocks_bf16` 用於 P/scores——KV 軸是連續的列軸——以及 `h3_gather_row_blocks_bf16` 用於 V——KV 軸是外層行軸），然後用真正更小的 K = kept_count×64 複用現有的稠密 `h3_linear_bf16_nax_r128`。

結果是正確的（與 v3 相同的 0.0014/0.009 誤差數字，因為 QK^T 一側的遮蔽主導了誤差訊號），但每個 (head, row_tile) 需要 4 次小型 encoder 呼叫（gather-P、gather-V、transpose、matmul），而稠密 PV 只需 2 次（transpose、matmul）——26 個 row_tile × 56 頭 × 4 = **5824 次微小排程**，而稠密為 112 次。

實測：僅 QK 稀疏仍為 1.20x（40.9ms，與之前一致）；在此基礎上加入 PV 稀疏後**比稠密更慢**——74.5ms（0.66x）vs 稠密的 49.1ms。差值（33.6ms 對應約 5700 次額外 encoder 呼叫 ≈ 5.9us/次）與 CPU 側 encode+launch 開銷完全吻合，確認這是排程數量問題，而不是邏輯 bug。

> **與 QK^T 評分 pass 最初遇到的教訓相同：** 在此硬體上，稠密張量核心 matmul 已經如此之快，稀疏性只有在每個被跳過或保留單元的開銷保持極低時才有收益——許多小排程會輸給少量大排程，即便它們確實做了更少的總體計算。

### v6：批處理 PV 稀疏——有改善，仍是淨虧損

嘗試了跨 row_tile 批處理的修復——排程數量按預期下降，但 PV 稀疏仍未擊敗稠密。新增了 `h3_gather_column_blocks_batched_bf16` / `h3_gather_row_blocks_batched_bf16`（網格現在透過第 3/第 2 個網格維度覆蓋一個頭的所有 row_tile，使用填充哨兵 `0xFFFF` → 精確零貢獻）、`h3_transpose_batched_bf16`（獨立轉置每個 row_tile 自己的子塊，row_tile 保留為外層跨步——對整個每頭緩衝區做一次扁平轉置會錯誤地交錯 row_tile）、以及 `h3_linear_bf16_nax_r128_batched_weight`（每個 `group.x`/row_tile 透過指標偏移讀取自己的權重子矩陣，因為普通 linear 層在所有行之間共享一個權重，而這裡每個 row_tile 壓縮後的 V^T 是不同的 KV 塊）。每個 row_tile 的保留塊數都向上填充到一個共享的每頭最大值（`kept_max`），因此每頭總共 4 次排程，與稠密 PV 的 2 次同一量級。

實測（相同 beta=0.6，相同結構化資料）：**55.4ms（0.88x）**——比 v5 的 74.5ms（0.66x）好很多，但仍慢於稠密的 48.6ms。

診斷剩餘差距：`kept_max`（用於填充的每頭最大值）平均為 19.8 塊（51 的 38.8%），而真實平均保留數為 14.0 塊（27.5%）——將每個 row_tile 填充到其頭的最壞情況 row_tile 帶來了真實但適度的 1.41x "浪費"。更大的成本在別處：`h3_transpose_batched_bf16` 是一個樸素的每元素一執行緒 kernel（沒有向量化/合併訪存），它加上兩個 gather pass 現在搬運/重排的資料量與更小 matmul 所節省的資料量相當——因此壓縮機制自身的開銷（不再是排程數量）吃掉了收益。

**淨結論：** 這種先 gather 再更小稠密 matmul 的 PV 稀疏策略，在此硬體上即使修復了排程數量也被驗證為**不會**帶來收益。需要以下之一：

- 對 `h3_linear_bf16_nax_r128` 做真正的部分 K 切片，且沒有任何單獨的 gather/transpose 物化步驟（需要驗證 `.slice()` 對非零、有界寬度 K 偏移的行為——未確認/有風險，此 API 在這臺機器上沒有檔案），或
- 一個真正的融合 kernel，在單次 matmul pass 中內聯跳過塊，而不是預先壓縮資料。

兩者的工作量和風險都顯著大於 v4–v6 中所嘗試的。**僅 QK^T 的稀疏仍然是這項工作已驗證的真實收益（1.19–1.26x）；PV 一側的稀疏目前透過壓縮方法是一條死路。**

### 外部評審（2026-09-28）——若干更正，均已驗證為真

另一個 AI 審閱了本檔案（透過一篇 shi3z 文章以及位於 `0ebbdbf` 的本倉庫），提出了一些實質性改變計劃的要點。對每一點都直接驗證，而不是盲目接受：

1. **"僅 QK 稀疏贏 1.2x" 的說法對比了錯誤的基線。** 那個 1.2x 是相對*此原型自身*的稠密 v2 基線（約 48–49ms），而不是 app 實際生產使用的 SDPA（23.3ms）。僅 QK 稀疏（40.9ms）仍比 app 今天使用的**慢約 1.76x**。現在將它接入 `h3_dit.c` 會是退步而非加速，除非矩陣單元實現本身先擊敗 23.3ms 的稠密版本，而這還沒有加入任何稀疏性。

2. **`MetalPerformancePrimitives` 是有檔案的——上文 "no documentation" 的說法是錯的。** 之前只檢查了 12 行的傘標頭檔案（`MetalPerformancePrimitives.h`）；真正的 API 檔案在同一框架下的兄弟標頭檔案中，例如 `MPPTensorOpsMatMul2d.h`（已驗證存在於本機的 Xcode 27 SDK 中，約 660 行）。它記錄了，並附有示例：
   - 一個 **K-tile 迴圈模式**（`matMulKLoop`）——選取一個 `tilek`，以塊為單位迴圈 K，重複呼叫 `matmul2d.run(tA, tB, tC)` 累加到*同一個*目標 tile。這正是 v4–v6 透過將資料 gather/壓縮到更小稠密緩衝區所迴避的真正部分 K 累加。`matmul2d_descriptor` 有顯式的 `mode::multiply_accumulate` 與 `mode::multiply`，確認跨呼叫累加是一個真實、有意的模式。
   - **`cooperative_tensor`**：一個儲存在每執行緒暫存器中的 GEMM 目標（不寫入 device/threadgroup 記憶體），因此後處理——例如 softmax 歸一化——在一次最終 `.store()` 之前於暫存器內完成。這是有檔案的機制，用於從不物化大的中間分數矩陣，而 v2–v6 的 3–4 pass 設計都這樣做了。

   一個真正的融合 kernel（K-tiled QK^T → 透過 `cooperative_tensor` 的暫存器內線上 softmax → K-tiled 累加到 PV 輸出，透過不對整個 K 塊呼叫 `.run()` 來跳過它們）在這裡是一個有檔案的、有意的用法模式——不是無檔案/有風險的領域。

3. **`liuliu/ccv` 有一個真實、經過驗證的 Metal Sol Attention 實現**（`NAInt8SolAttentionKernel`，`doc/na-int8-sol-attention.md`，透過直接獲取確認），使用的正是此硬體的 INT8 Neural Accelerator 路徑、塊路由（基於代理分數、tau 閾值、可配置的區域性塊半徑，以及一個精確的 "protected" token 範圍——可用於從不近似文字/音訊/參考條件 token），而且關鍵的是：**沒有中間 token 大小的 FP32 分子/softmax 狀態緩衝區，也沒有稠密的逐 token 分數矩陣**——它在一個 5 次啟動（B64）的流水線中於暫存器內共享 FP32 分子和 softmax 狀態。其自身釋出的數字（Apple M5 Max，合成資料，N=1/H=56/D=128，B64/Q64/tau=0.5/radius=1）：在 32768/65536/103982 token 時稀疏加速 2.82x/2.99x/2.85x——**對比的是 ccv 自己的稠密 INT8 注意力，而不是 MPSGraph SDPA**（檔案明確說明了這一點）。H3 質量未評估（僅合成基準）。**研究/移植這個設計現在是這裡任何進一步工作的推薦起點**，而不是繼續調優 v2–v6。

4. **49 GiB 記憶體佔用問題是真的——透過直接計算驗證，完全吻合。** v2–v6 的批處理設計為每個頭物化完整的 `[seq, kv_padded]` BF16 分數緩衝區，而帶來加速的 "將全部 56 頭批次放進一個命令緩衝區" 技巧會一次性分配所有緩衝區。在 seq=21728（768²/124fr——正是稀疏性最重要的地方）：0.88 GiB/頭 × 56 頭 = **49.3 GiB**。這是一個獨立於加速數字的嚴重缺陷：當前原型架構無法擴充套件到它本應幫助的長/大片段。流式的、按 KV 塊的設計（按第 2–3 點）完全繞開了這一點。

5. **`h3_cache_set_enabled`（`h3.h`/`h3.c`）是真實的、已實現的，且從未被 app 呼叫——透過 `grep` 驗證。** 見下面的新第 7 項。

6. **`core_reuse` 現有的歸約比 MotionCache 的標題數字所暗示的更大——透過直接呼叫 `h3_dit_reuse_schedule` 驗證。** 見下文重新表述的第 6 項。

7. Miowtion/Veda 自己的 README（2026-09-28 重新獲取）現在說它同時支援 FL2VA 和 Ref2VA checkpoint——下文 "僅 T2VA" 的說明在撰寫時是準確的，但已過時。其稀疏 kernel 仍然僅限 CUDA（FlashAttention-4 CuTe，內嵌 SM8x 補丁），因此對這個僅限 Mac 的 app 來說優先順序仍然較低。

**鑑於第 1–4 點，如果恢復 Sol-Attn 工作，推薦的下一步*不是* "繼續調優 v2–v6"，而是重新嘗試研究 `ccv` 的 `na-int8-sol-attention.md` 設計，並使用現已確認的 `matmul2d` K-loop + `cooperative_tensor` API 構建一個真正融合、從不物化分數矩陣的 kernel——並且在聲稱勝利之前，將任何候選方案與 app 實際的 23.3ms 生產 SDPA 基準比較，而不是與從零開始的稠密基線比較。**

### 可復現基準 vs 生產 SDPA（2026-09-28）

克隆了 `liuliu/ccv`（commit `6a611be`，`unstable` 分支），並讓它自己的官方基準工具構建成功。兩個真實發現，一個負面一個強烈正面：

**2026-09-28 同日更新——Sol/sparse 編譯障礙已修復。**
另一個審閱本檔案的 AI 提出了一個補丁（基於確切的錯誤文字以及 [ml-explore/mlx#4533](https://github.com/ml-explore/mlx/issues/4533) 上的匹配報告），將原因診斷為 Metal 地址空間限定符殘留到了用作 `get_destination_cooperative_tensor` 模板引數的 `decltype(...)` 中，透過給每個加上 `metal::remove_addrspace_t<...>` 修復（`NAInt8SolAttentionKernel.cpp` 執行時生成 shader 原始碼中的 7 處呼叫點，不改變數學/精度/佈局）。應用後，重新構建 `libccv.a` 和 `na_int8_sol_attention_bench`，它現在**能成功編譯並執行**——下面保留的原始診斷（為記錄而保留）結果過於悲觀；這畢竟可以在 Apple 編譯器之外修復。結果見下文 "Sol/sparse kernel, now working"。

原始（現已解決）的負面發現，保留作為記錄：
`bin/mfa/na_int8_sol_attention_bench` 已經做了所需的一切（透過 `raw-prefix` 引數接受真實捕獲的連續 FP16 `[1,T,H,128]` Q/K/V，比較 native/all-exact-sol/sparse-sol）。構建它需要在 `lib/` 中執行 `./configure --enable-mps`（一個需顯式啟用的標誌，不會自動檢測）以及 `wget`。但其執行時生成的 Metal shader 在這臺機器上**編譯失敗**：`error: no matching member function for call to 'get_destination_cooperative_tensor'`，發生在將 `cooperative_tensor` 作為後續 `matmul2d` 左運算元連結的 matmul 階段——正是使該設計有吸引力的 "無物化分數緩衝區" 融合。當時假定是 SDK/OS 版本不匹配（此機器報告 SDK 27.0；ccv 自己釋出的數字是在 "macOS 26.6.2" 上測得的）；該假設是錯的，或者至少不是全部原因——真正原因是上面的地址空間問題。

**強烈正面——ccv 的普通稠密 int8 注意力 kernel（無稀疏性、無 SDK 障礙）已經擊敗此 app 的生產 SDPA。** 第二個更簡單的 ccv 工具 `bin/mfa/na_int8_attention_bench`（僅 `NAInt8AttentionKernel`，無 Sol/路由階段）構建並順利執行。在此 app 的真實形狀（D=128，Hq=Hk=56）及其三個真實序列長度下執行：

| 序列長度 | ccv int8 NAX（量化+int8，平均） | 此 app 真實的 MPSGraph SDPA | 加速 |
|---|---|---|---|
| 3214（約 512²/39fr） | 18.9 ms | 23.3 ms | 1.23x |
| 5744（384²/124fr） | 54.0 ms | 75.0 ms | 1.39x |
| 21728（768²/124fr） | 840.8 ms | 1340.3 ms | 1.59x |

（合成隨機輸入——此工具沒有原始資料載入選項，但給定 dtype/形狀下的注意力吞吐不依賴資料內容，只有質量才依賴。同一輪中 ccv 自身的內部 FP16 "baseline" 噪聲較大且遠慢於兩列，不是有用的參考；真正重要的比較是 int8 列與 app 自己獨立測量的 MPSGraph 數字，相同形狀。ccv 自己針對 FP32 參考的抽樣驗證在所有三個形狀報告 `max_abs_o` ≈ 3.8e-4。）

**這是整個調查中最清晰、最具決定性的結果：** 一個真實、已可用、已由其作者驗證的 int8 kernel 擊敗此 app 實際生產注意力 1.2–1.6x，且隨序列長度增長——完全不需要任何稀疏性。這以一種比 "要麼塊稀疏要麼沒有" 更有前景的形式重新開啟了 Sol-Attn：整合一個普通的 int8 量化稠密注意力 kernel（`ccv` 的 `NAInt8AttentionKernel` 或用相同 `matmul2d`/`cooperative_tensor` 原語構建的等價物）本身可能就值得做，早於 Sol 的塊跳過邏輯（後者仍受上述 SDK 問題阻礙，並且只有在可用後才是在此稠密收益之上的額外增益）。

現在有一個捕獲鉤子可以從該引擎中取出真實（非合成）注意力資料用於後續質量檢查：`h3_dit.c` 新增了 `debug_dump_attention_qkv()`，在 QKV 投影/RoPE 之後立即呼叫（生產 SDPA 呼叫所消費的確切輸入），由三個預設關閉的環境變數控制（`H3_DUMP_ATTENTION_QKV=<prefix>`、`_BLOCK=<n>`、`_STEP=<n>`）——將 BF16 轉換為 FP16，並按 ccv 期望的格式寫入 `<prefix>.{q,k,v}.bin`。已針對真實的 512²/39fr/4 步生成驗證，並用於下面 Sol/sparse kernel 的真實資料執行（尚未餵給 `na_int8_attention_bench`，後者仍需一個小補丁來載入真實檔案——上面的稠密 kernel 只在合成形狀資料上檢查過）。

### Sol/sparse kernel 現已可用——快，但尚未證明是質量收益

應用地址空間補丁後，`na_int8_sol_attention_bench` 端到端執行，並報告其內部 `native_ms`（普通 int8，與上面僅稠密結果同一 kernel 家族）、`exact_ms`（Sol 的全塊精確路徑，無近似——用於正確性檢查，不追求速度）和 `sparse_ms`（真實路由/近似啟用），以及相對 FP32 參考的相對 L2 誤差。

合成隨機 Q/K/V，此 app 的真實形狀（H=56，head_dim=128）和三個真實序列長度，預設路由（`tau=0.5`、`local_block_radius=1`、`approximation_start=470`）：

| 序列長度 | native（稠密 int8） | sparse（Sol 路由） | 對比此 app 的 SDPA | sparse 相對 L2 |
|---|---|---|---|---|
| 3214 | 19.4 ms | 13.4 ms | 1.74x | 0.199 |
| 5744 | 54.8 ms | 38.5 ms | 1.95x | 0.217 |
| 21728 | 829.9 ms | 474.6 ms | 2.82x | 0.238 |

然後對來自 `debug_dump_attention_qkv()` 的**真實捕獲 Q/K/V**（真實 512²/39fr 生成的第 25 塊、第 2 步，seed 7——恰好 T=3214，H=56）執行同樣的基準：

```
native_ms=19.4265 exact_ms=27.2384 sparse_ms=12.6208
paired_sparse_speedup=1.5467  (i.e. 1.85x vs. this app's 23.3ms SDPA)
exact_block_fraction=0.512701
exact_relative_l2=5.94e-06        <- int8 quantization alone: negligible
protected_relative_l2=5.00e-06    <- protected/local region: negligible
sparse_relative_l2=0.1274         <- routed-approximate blocks: NOT negligible
```

**請仔細閱讀——這是一個真實的速度收益，同時帶著一個真實、未解決的質量問題，還不是無條件的勝利。** int8 量化本身在這裡基本上無損（約 6e-6 相對誤差，與僅稠密 kernel 從 ccv 自身驗證得到的約 3.8e-4 `max_abs_o` 數字一致）。代價完全在 Sol 的塊近似中：在真實注意力輸入上，它在完整輸出中產生 **12.7% 的相對 L2 誤差**，而僅量化路徑只有不到百分之一的零頭。這是在僅經過一個 DiT 塊的注意力之後、每次注意力呼叫、每個塊的數字——它是否可接受完全取決於它在 50 個 DiT 塊和一次 VAE 解碼中如何累積或消散，這尚未測試。13% 的相對 L2 差異在去噪平滑之後可能不可見，也可能表現為可見的漂移/偽影；本檔案不會在沒有實際渲染一幀的情況下猜測是哪種。合成資料誤差（0.199–0.238）更高，證實誤差如預期依賴資料——真實（相關、RoPE 結構化）注意力輸入的近似效果略好於 i.i.d. 隨機噪聲，但好得並不多。

淨：本節頂部要求的可復現基準現在存在，並給出了清晰、誠實的答案——**僅稠密 int8 就是一個安全的 1.2–1.6x 收益，質量代價可忽略；在其上加入 Sol 的稀疏性可提升到 1.7–2.8x，但質量代價尚未端到端驗證，絕不能當作免費。**

### 更正：上面的 "12.7% 誤差" 是對錯誤的參考測量的——現已完成真實基準對比，數字已修訂

**上面引用的 `sparse_relative_l2`/`exact_relative_l2` 數字是 ccv 自己的內部自洽檢查（其 Sol-exact 模式輸出對比其自身的普通稠密 kernel 輸出，兩者都由 ccv 從同一輸入計算）——不是與此 app 實際真實 SDPA 輸出的比較。** 當嘗試直接比較時，這一區別變得非常重要，因為它暴露了輸入捕獲方式中的一個真實 bug。

構建直接比較（一個小型新工具 `h3_real_attention_compare.cpp`，直接在此 app 捕獲的真實 Q/K/V 上呼叫 `ccv_nnc_mfa_encode_attention` 和 `ccv_nnc_mfa_encode_sol_attention`，然後將結果與此 app 自己捕獲的真實 SDPA 輸出做 diff）暴露了兩個真實 bug，現均已修復：

1. **QKV 捕獲本身就是錯的。** 此 app 的預設（M5，int8 QKV 投影）路徑將 `query`/`key`/`value` 留在 `[heads, rows, head_dim]` 佈局中，供緊隨其後的 SDPA 呼叫作為生產者/消費者最佳化消費（`h3_gpu.m` 的 `headMajorSDPAInputs` 標誌）——但 `debug_dump_attention_qkv()` 假設是普通的 `[rows, heads, head_dim]`，並將 head-major 緩衝區未置換地寫出。本檔案中所有早期的 "真實捕獲" 結果（上面的 1.85x/0.1274 數字）都是在這個靜默轉置、實際上被打亂的資料上計算的。修復方法是新增一個小訪問器 `h3_gpu_head_major_sdpa_inputs()`，並讓 dump 函式在它報告為真時，在寫入前轉置為行主序。第一個症狀——透過（同樣新修復的）下文真實 vs 真實比較工具執行時——是明確無誤的：相對此 app 的真實輸出 `relative_l2=1.37`——比不相關噪聲還差，這是佈局 bug 而非真正質量問題的直接訊號。
2. **用於捕獲的注意力快取有一個陳舊的權重指紋**（`h3: warning: attention cache ... model fingerprint does not match the loaded checkpoint`）——H3MacPiSpike 預設自動指向 `~/models/cache/dit_int8_v2.cache`，而它與當前載入的 checkpoint 已悄然不同步。警告不會阻止生成（它是非致命的），因此這可能一直在靜默地給出錯誤的 int8 量化權重而沒有硬失敗。修復方法是重新構建快取（`./build_attention_cache ~/models/MiniMax-H3/FL2VA/transformer ~/models/cache/dit_int8_v2.cache`）後再重新捕獲。

兩處都修復後，並且還在轉儲 Q/K/V 的同時轉儲此 app 自己的真實 SDPA 輸出（一個新的同級鉤子 `debug_dump_attention_output()`，由相同環境變數控制，只有在 `H3_DISABLE_HEAD_MAJOR_ATTENTION_OUTPUT=1` 時才有意義，因為注意力輸出 tensor 有自己獨立的 head-major 開關），對真實 512²/39fr/4 步生成（seed 7）的三個真實塊/步捕獲進行了直接比較——ccv 的 kernel 輸出對比此 app 自己的真實生產 SDPA 輸出，而不是與 ccv 內部計算的任何參考比較：

| 塊，步 | ccv 稠密 int8 vs 真實 SDPA | ccv Sol 稀疏 vs 真實 SDPA |
|---|---|---|
| 0，第 0 步 | 相對 L2 1.56%，PSNR 62.0 dB | 相對 L2 9.97%，PSNR 45.8 dB |
| 25，第 2 步 | 相對 L2 1.77%，PSNR 57.7 dB | 相對 L2 10.18%，PSNR 41.5 dB |
| 49，第 3 步 | 相對 L2 4.57%，PSNR 52.9 dB | 相對 L2 6.14%，PSNR 50.3 dB |

**這是一個比先前更強、更可信的結果，且兩個方向都是如此。** 相對真實基準（而非自洽檢查）確認，稠密 int8 在早期/中期/後期塊都能緊密復現此 app 的實際注意力輸出——52-62 dB 的 PSNR 大致處於本程式碼庫中其他影響質量的近似被認為可接受的範圍（對比 VAE int8 工作的 44.9 dB 最差幀 PSNR，被判定為視覺一致）。Sol 稀疏是真實的，但持續更差——42-50 dB PSNR，一個真實、不可忽視的質量代價，它有時比早先（有 bug 的資料）12.7%/41.5 dB 估計所暗示的更小，有時更大，但現在有真實參考而非內部檢查作為依據。每塊 42-50 dB 的 PSNR 能否在 50 個塊 + VAE 解碼後仍然不變得可見，仍是開放問題——這次更正使該問題所針對的數字更精確，並沒有回答它。

**對此程式碼庫未來任何真實資料驗證的教訓**：此引擎有幾個獨立的、可選啟用的 "head-major" 佈局最佳化（透過 QKV 投影的 SDPA 輸入、SDPA 自己透過 `h3_gpu_sdpa_bf16_head_major_output` 的輸出），它們純粹作為對數學不可見的 GPU 生產者/消費者最佳化，靜默地改變哪個軸是連續的——原始 tensor 轉儲只有在顯式檢查並糾正這些之後才有意義，而在得出任何關於質量的結論之前，與真實參考嚴重不相關（`relative_l2 > 1`）的比較是一個強有力、可檢查的訊號，表明佈局假設錯了。

### 端到端整合與 A/B 結果（2026-09-28）：在此片段長度下淨為負

按照上文計劃，構建了一個真實、可選啟用的 `H3_ATTENTION_BACKEND=ccv_dense` 路徑（不是 Sol——按指示僅稠密，Sol 推遲到其自己的評估），用 ccv 的稠密 int8 kernel 替換每個塊的生產 SDPA 呼叫，端到端執行，並執行了本節要求的實際分階段驗證。淨結果：**在此片段長度下，它明確淨為負——沒有可測量的加速，並且出現了上文每塊數字未能預測的真實、可見質量退化。**

**構建了什麼**（全部可選啟用；預設構建和預設執行時行為不受影響）：

- `h3_gpu_ccv_attention.mm`（新檔案，僅在設定了 `CCV_DIR` 時構建/連結——見 `Makefile`）：將 h3 自己的 `id<MTLDevice>`/`id<MTLCommandBuffer>`/`id<MTLBuffer>` 物件橋接到 metal-cpp 的 `MTL::Device*`/`MTL::CommandBuffer*`/`MTL::Buffer*`（metal-cpp 有檔案的互操作——相同指標值，無單獨分配），在 h3 *現有的*命令緩衝區內透過 `ccv_nnc_start_command_batch_from_command_buffer(..., commit_on_finish=0)` 呼叫 `ccv_nnc_mfa_encode_attention`（每個塊沒有額外的命令緩衝區提交/等待），並透過靜態建構函式自注冊，因此其他檔案無需 `#ifdef` 來啟用或禁用它。
- 兩個新的小型 Metal kernel（`h3_cast_bf16_to_f16_qkv`、`h3_cast_f16_to_bf16_flat`，在 `h3_shaders.metal` 中）用於 BF16↔FP16 轉換，其中 QKV 轉換還糾正了此引擎的 head-major/row-major 佈局分割（見上文更正），因此無論啟用的是哪種內部佈局，後端都是正確的——而不僅僅是在驗證捕獲所使用的強制行主序佈局中。
- `h3_gpu_head_major_sdpa_inputs()`/`h3_gpu_set_head_major_sdpa_inputs()` 以及少量其他小型原始訪問器（`h3_gpu.h`/`h3_gpu.m`），使橋接檔案永遠不需要自己複製 h3 的內部佈局狀態。
- 一個程序級排程計數器（`h3_gpu_ccv_attention_dispatch_count()`），用於正向確認後端對每個塊都執行了，而不是信任它確實執行了。
- `tools/ccv_eval/h3_generate_cli.c`（新檔案）：`native/H3MacPi` 生成驅動的純 C 等價物——參見下文 "一個真實、仍未解釋的 Swift 執行時/ccv 不相容問題" 瞭解其存在原因。

**構建設計說明**：`h3_gpu_ccv_attention.o` 被有意排除在 `libh3.a` 之外。靜態歸檔只會連結解析其他物件未定義符號的成員；由於沒有東西直接呼叫此檔案（它透過建構函式自注冊），歸檔後任何以 `-lh3` 連結 `libh3.a` 的消費者都會直接丟棄它——在切換到在所有需要的地方將其作為鬆散目標檔案連結（`Makefile` 的 `h3_generate_cli` 目標；`Package.swift` 在 `swift build` 時讀取相同的 `CCV_DIR` 變數，並將相同的 `.o` 路徑直接新增到連結器標誌）之前，正好遇到了這個問題（最終二進位制中零個 `ccv_nnc_mfa_*` 符號），由此確認。連結行上的鬆散目標檔案總會被包含，完全繞開歸檔成員選擇。更早的一次嘗試使用 `weak_import` "連結錨點" 技巧強制歸檔包含它，結果破壞了**預設**（非 `CCV_DIR`）構建——這是一個真實的迴歸，透過更改後測試實際可執行檔案連結（`build_attention_cache`）發現，而不僅僅是基於 `ar` 的 `libh3.a` 建立，後者根本不檢查未定義符號。

**已解決（Stage ⑨，2026-09-30）。** 在此環境中，記錄在可執行檔案中的 SDK 版本決定了在沒有顯式選項時編譯是否成功；在編譯選項中宣告所需的 Metal Shading Language 4.0 修復了普通 Swift 構建的問題。細節：ccv 用 `nil` 選項編譯其生成的 shader，因此執行時會從可執行檔案 `LC_BUILD_VERSION` 中記錄的 SDK 版本選擇預設語言版本。SwiftPM 以 `minos 13.0 / sdk 13.0` 連結 H3MacPiSpike；`clang` 構建的工具記錄 `sdk 27.0`。shader 需要 Metal 4.0（`MetalPerformancePrimitives`），因此只有 Swift 出現 `use of undeclared identifier 'mpp'`。兩個方向都確認了：用 `-Wl,-platform_version,macos,13.0,13.0` 連結的普通 C 二進位制以同樣方式失敗，而記錄 SDK 27.0 的 H3MacPiSpike 連結成功。在 ccv 中透過 `tools/ccv_eval/ccv-na-attention-msl4-options.patch` 修復（在 `NAInt8AttentionKernel`/`NAAttentionKernel` 中顯式指定 Metal 4.0，與 `h3_gpu.m` 已為 h3 shader 所做的一樣）；有了它，正常構建的 H3MacPiSpike（sdk 13.0）可以執行 direct 路徑。下面較早的註釋保留作為歷史——"並非 Swift/XPC 本身" 的謹慎結論最終證明是對的。

**（歷史）一個只在 H3MacPiSpike 中復現的未解釋 shader 編譯失敗——根因未確定，不要過度歸因。** 完全相同的 `ccv_nnc_mfa_encode_attention` 呼叫，形狀和引數與上面驗證的完全相同，從 `native/H3MacPi`（一個 Swift/SwiftPM 可執行檔案）呼叫時會確定性地失敗，報出看起來混亂的 Metal shader 編譯錯誤（`use of undeclared identifier 'mpp'`，或視執行而定的 `redefinition of 'dynamic_extent'`）——包括在儘可能最小的復現中（一個新的 `h3_gpu`，不載入模型，在 `h3_gpu_create()` 之後立即透過診斷入口 `h3_debug_ccv_warmup()`（在 `h3.c`/`h3.h` 中）從 `main.swift` 在 `H3_CCV_WARMUP_DIAG=1` 下呼叫）。完全相同的呼叫，完全相同的形狀/引數/暫存緩衝區設定，從直接用 `clang` 構建的普通 C 或 Objective-C++ 二進位制呼叫時每次都成功。

以下因素被排除，每個都透過直接隔離測試：GPU 記憶體壓力（測試至約 62GB，既有少量大緩衝區也有約 800 個小緩衝區）；h3 自己約 100 個 kernel 的 shader 庫先在同一個裝置上編譯；緩衝區陣列大小 bug（這是*確實*透過這種方式發現並修復的一個真實、獨立的 bug——`ccv_nnc_mfa_encode_attention` 內部讀取一個固定的 10 槽 tensor/偏移陣列，而 4 槽陣列會讀過其末尾；已修復，並確認在此 bug 消失後僅 Swift 的失敗仍然存在，所以它不是原因）；兩個二進位制之間匹配 `-mmacosx-version-min`；以及僅僅將 `libswiftXPC`/`libswiftCore` 連結到沒有實際 Swift 執行時的普通 C 二進位制中。

**這*沒有*確立的是：把 "Swift 執行時 / XPC 不相容" 當作已確認的原因。** 本節的早期草稿曾如此聲稱；對實際執行的測試來說，那是一個過強的結論，理由值得記錄，以免日後在沒有更好證據的情況下重新聲稱：一個呼叫從普通 C 驅動成功、從 Swift 失敗，同樣符合一個普通的記憶體 bug（未初始化讀取、釋放後使用或類似問題），它恰好因為呼叫方差異（記憶體佈局、分配順序、物件生命週期）在兩個二進位制中表現不同，而跟 Swift 或 XPC 本身無關——正是上面陣列大小 bug 在被發現之前所表現出的那類問題。ccv 的作者還提供了 `s4nnc`，一個針對同一底層庫的 Swift 介面；這不能證明這個確切的 kernel/SDK 組合在 Swift 下沒問題，但確實意味著 "Swift 和 ccv 天生不相容" 也不是一個安全的預設假設。對錯誤文字 "看起來混亂" 的描述本身只是一個描述，不是診斷——尚未確定*生成的 Metal 原始碼本身*在兩次執行之間是否不同（那將指向生成時的記憶體損壞），還是原始碼相同而編譯或報告它的某些方面不同（那將指向別處）。那個具體檢查——在 C 和 Swift 路徑中都在 `newLibraryWithSource` 之前轉儲確切的原始碼字串、位元組長度和編譯選項，並做 diff——是如果重新拾起此問題時的下一個具體步驟，先於對 XPC 或 Swift 執行時本身的任何進一步推測。

鑑於已經花費大量時間隔離此問題，它被擱置為一個真實、可復現但**因果未解釋**的發現，並按此記錄在案。**變通方案**：`tools/ccv_eval/h3_generate_cli.c`，一個使用相同公開 `h3.h` API 的 `H3MacPiSpike` 生成驅動的純 C 直接替代品，完全繞開了它，並被用於下文的一切。其結果不會因這個開放問題而削弱：它們來自已知 encode 呼叫可無錯執行的純 C 路徑，而且下文發現整合路徑幾乎完全復現了獨立驗證的獨立 kernel，這意味著純 C 驅動測量的是真實 kernel 的真實行為，而不是某種 CLI 特有的偽影。

**階段 ①（連通性檢查）：透過。** 相同的真實生成（512²/39fr/4 步，seed 7），`H3_ATTENTION_BACKEND=ccv_dense` 對每個塊都啟用：`h3_gpu_ccv_attention_dispatch_count()` 讀回 **200**——恰好 50 個 DiT 塊 × 4 個去噪步，確認後端對每一次注意力呼叫都執行了，零靜默回退到預設路徑。

**外部評審特別要求、並正確指出缺失的額外檢查：*整合*路徑是否在同一輸入上覆現了獨立驗證的*獨立* kernel，還是封裝層本身（佈局處理、轉換 kernel、命令緩衝區共享）可能是後來質量損失的來源？** 在 `ccv_dense` 執行的第 0 塊、第 0 步捕獲真實 Q/K/V（整個執行中唯一保證尚未從基線執行偏離的點，因為在此之前沒有任何與注意力相關的東西執行——已確認：兩次捕獲逐位相同，`relative_l2=0`），並將整合後端在該塊的實際輸出與 `h3_real_attention_compare` 早先對相同輸入的獨立驗證輸出比較：

```
integrated ccv output vs. standalone ccv output (same Q/K/V): relative_l2=0.17%, PSNR=81.3 dB
integrated ccv output vs. real baseline SDPA:                 relative_l2=1.57%, PSNR=61.9 dB
(reference) standalone ccv output vs. real baseline, from earlier validation: relative_l2=1.56%, PSNR=62.0 dB
```

**整合封裝層幾乎完全復現了獨立、獨立驗證的 kernel（81 dB——與兩個獨立編寫的 BF16→FP16 轉換之間普通 FP16 舍入模式差異一致，不是 bug），並且與早先的獨立 vs 基線數字相差在 0.1 dB 以內。** 這是真實證據，而不僅僅是假設，表明封裝層的佈局處理、BF16↔FP16 轉換和命令緩衝區共享是正確的——後來的質量損失不能由此檢查點的整合 bug 解釋。它本身並不能排除一個只在若干塊之後才顯現的 bug（例如快取的 FP16 暫存緩衝區在多次呼叫之間複用的微妙問題），但結合這些執行中 GPU API/shader 驗證平平無奇，它將證據權重轉向真正的累積近似誤差，而非接線 bug。還檢查並排除了作為促成因素的一項：真實捕獲資料上的 FP16 溢位/下溢（`max_abs` 12.7–120.5，`min_nonzero_abs` 約 6×10⁻⁵，零 inf/nan——完全在 FP16 可表示範圍內，遠未接近其約 65504 的上限）。

作為累積的佐證（而非定論）：`ccv_dense` 執行第 25 塊/第 2 步的同一 Q/K/V 捕獲——此時已有 25 個塊和 2 個步的 `ccv_dense` 注意力執行過——已經與基線執行的第 25 塊輸入顯著偏離（Q/K/V 的相對 L2 為 16–26%，而第 0 塊恰好為 0%）。這是累積偏離的預期形態（每塊的小誤差改變每個塊的輸出，而輸出又成為下一塊的輸入），但單箇中點不是完整軌跡；未收集逐步或逐塊的偏離曲線，而要更精確地說出它在何處或增長得多急劇，則需要這樣的曲線。

**階段 ②（生成 A/B，相同片段）：稠密 int8 在這裡淨為負。** 配置已對照日誌複核，以排除與本檔案自己早先、不相關的 20 步 "fastest" 預設基準混淆（後者碰巧為不同配置報告了相似的實際耗時數字）：本次執行的日誌恰好顯示 4 個去噪步（`enqueue 0/4` 到 `4/4`），`core_reuse`/`denoise_reuse` 為無歸約預設值 1，`dit_layers=50`，`token_reduction=0`——一次完整、未歸約的 4 步執行，不是意外混淆。各執行一次（不是重複/平均測量——見下面的注意事項）：

| | 基線（生產 SDPA） | `H3_ATTENTION_BACKEND=ccv_dense` |
|---|---|---|
| 實際耗時 | 73.7s | 74.2s（無可測量的加速——見注意事項） |
| 解碼幀 vs 基線 | — | 平均 PSNR 18.19 dB，最差 17.59 dB（第 4 幀） |

**計時注意事項**：這是每種各一次執行，不是分佈——73.7s vs 74.2s 本身並不能以任何比執行間噪聲更緊的精度確立 "沒有加速"。能說的是：在這次單一比較中，沒有觀察到大到能在該噪聲之上顯示的加速。然而，這恰恰是外部評審自己的數學在執行前預測的結果：早先測量的注意力佔比（在此短序列長度下約為一個 DiT 塊的 17.8%）結合稠密 int8 自身測得的每次操作 1.23x 加速，預測整塊改善僅 ≈1.03x——小到即使真實，也需要多次重複執行才能與噪聲區分，而這裡沒有這樣做。**無論哪種方式，實際結論都不變：此後端的速度理由一直是關於長/大序列的（約 65.7% 注意力佔比的 768²/124fr 情況，未測試），而不是這個短片段**，因此在這個特定數字上進一步追求精度不是優先事項。

**更正（同日，在向使用者展示兩個影片之後）：原先將其描述為 "條帶/條紋偽影" 是錯誤的。** 仔細複查——裁剪/放大區域和正確的並排對比，而不僅僅是快速看一眼縮圖——兩個影片中都沒有週期性的條帶或條紋。在 seed 7 實際可見的是相同構圖/相同姿態但*細節*不同的結果：`ccv_dense` 幀中貓的虎斑條紋圖案更明顯，整體調色略有偏移（更金黃 vs 更橙白），模糊背景顯示出比基線更平滑模糊更銳利/更明確的邊緣（門或架子邊框）。這是真實、可見的偏離，但它讀起來是 "相似但不同的生成"，而不是圖像質量缺陷——更接近本檔案別處所稱的軌跡/構圖變化（參見本檔案頂部附近 core_reuse/token_reduction 的 "約 12 dB PSNR，構圖變化" 註釋），而不是噪聲、損壞或渲染 bug。

**還檢查了第二個 seed（123）以確認可復現性，並確認了重要的細微差別：效果是真實的，但幅度依賴 seed，不是固定偽影。** 相同配置，`H3_ATTENTION_BACKEND=ccv_dense` vs 基線，透過 `ffmpeg` 的 PSNR 濾鏡在最終編碼影片上解碼（一種與上面 seed 7 使用的原始 RGB PSNR 不同的交叉驗證測量——這裡兩者都報告，因為測量方式不同）：seed 7 給出 Y=19.7 dB/avg=21.4 dB，seed 123 給出 Y=21.1 dB/avg=22.8 dB。兩者都是真實的，都遠超出本程式碼庫在其他地方視為安全的 "視覺一致" 範圍（VAE int8：44.9 dB 最差幀）——但並排看，seed 123 的兩個影片彼此看起來比 seed 7 的近得多，與數值差距一致。**實際含義：驅動這一現象的不是一個總是產生相同可見缺陷的固定幅度 bug——它隨特定輸入/軌跡變化，這更符合累積近似誤差（對具體被累積的值敏感），而不是確定性接線 bug（後者無論 seed 如何都應產生更一致的症狀）。**

**這仍直接證實了本次執行前提出的擔憂——相對真實基準的每塊 PSNR（52-62 dB）沒有預測最終質量——但更正後的視覺描述對下一步該做什麼很重要。** 注意力誤差在 50 個塊 × 4 個步中累積，這是每塊的、非替換性檢查無法顯示的。上面的整合 vs 獨立匹配（第 0 塊 81 dB）使得封裝層本身（佈局、轉換、命令緩衝區共享）不太可能是主要原因，這把權重轉向 ccv 的 int8 量化中真正的累積近似誤差作為更可能的解釋——但 "不太可能是封裝層" 不等於 "已證明是 kernel"：一個只在多次呼叫後才顯現的 bug（例如快取的 FP16 暫存緩衝區跨塊複用）沒有被第 0 塊檢查排除，也沒有單獨測試。鑑於更正後的描述（微妙的、依賴 seed 的細節/構圖漂移，而非固定的視覺缺陷），一個無論輸入如何總是產生相同錯誤症狀的 bug 似乎比這次更正前可能性略低，但仍未得到任何一方的確認。

**階段 ③（長序列，768²/124fr/4 步，seed 7）：第一個真實測得的加速，小於預測，同時給出了此規模下真實的記憶體和質量數字。** 這才是整個速度論證真正針對的情況（注意力佔比約 65.7%，而上面短片段約 17.8%），透過 `/usr/bin/time -l` 測量實際耗時和峰值記憶體：

| | 基線（生產 SDPA） | `H3_ATTENTION_BACKEND=ccv_dense` |
|---|---|---|
| 實際耗時 | 505.3s | 462.2s（**1.09x——一個真實、已測量的加速**） |
| 峰值記憶體 footprint | 15.6 GB | 17.4 GB（+1.8 GB） |
| 峰值 RSS | 7.63 GB | 7.93 GB（+0.3 GB） |
| 排程次數 | — | 200/200（同樣是恰好 50 塊 × 4 步） |
| 解碼影片 vs 基線（ffmpeg PSNR） | — | Y 21.3 dB，avg 23.0 dB |

**速度**：真實、正向，但小於樸素預測。將獨立僅注意力基準（此序列長度下 840.8 ms ccv vs 1340.3 ms 真實 SDPA，來自本節前面）與 65.7% 的注意力佔比測量結合，預測整塊改善 ≈1.32x（`1 / (0.657/1.59 + 0.343)`）；實際測得的整代改善只有 1.09x。差距可能是 BF16↔FP16 轉換 kernel、暫存緩衝區設定以及每塊命令批處理開銷（在孤立的僅注意力微基準中不存在）侵蝕了理論增益——這裡沒有單獨測量，所以這是一個合理的解釋，不是已確認的解釋。

**記憶體**：`ccv_dense` 使用**更多**記憶體，而不是更少——峰值 footprint 約 +1.8 GB，與此後端分配的四個額外 FP16 暫存緩衝區一致（`q_f16`/`k_f16`/`v_f16`/`out_f16`，每個 `rows×heads×head_dim×2` 位元組，在此序列長度下約 311 MB，×4 ≈ 1.25 GB，大致匹配觀察到的增長）。此機器總共有 24 GB 統一記憶體；兩次執行都遠低於該值（峰值 15.6–17.4 GB），但餘量並不大，較小記憶體的機器或更大的片段在這裡可能會產生影響，這在短片段規模下不會顯現。

**質量：這才是階段 ③ 實際與短片段分歧的地方，而且更糟，不是相同。** 此規模的 PSNR（Y 21.3 dB，avg 23.0 dB）在數值上接近兩個短片段 seed（seed 7：Y 19.7/avg 21.4；seed 123：Y 21.1/avg 22.8）——本節早期草稿僅憑這一點就推斷偏離的*性質*可能與短片段所見的 "相似但不同的生成" 相同。**那個推斷是錯的，而實際去看（對短片段所做的同樣放大/並排處理）來檢查它，比 PSNR 數字所暗示的更重要。** 在此規模下，兩個第 0 幀解碼顯示的是**不同的貓**——不同的毛色圖案（基線：棕/黑三花虎斑紋；`ccv_dense`：純橙色虎斑），不同的姿態（基線：貓低伏在毛線旁；`ccv_dense`：貓有一隻爪子抬在毛線附近），而不是短片段所見的 "同一只貓，略有不同的毛色/顏色/背景銳度"。這是構圖層面的偏離，更接近本檔案別處所稱的軌跡變化（參見 core_reuse/token_reduction 的 "約 12 dB PSNR，構圖變化" 註釋），而不是短片段更微妙的細節級漂移——儘管兩者落在相似的 PSNR 範圍內。**僅憑 PSNR 無法區分這兩種性質不同的結果；只有看實際幀才能做到**，這本身就是一個有用、可推廣的教訓，適用於未來僅憑數字判斷此處的任何近似。

**長序列情況的淨結果**：一個真實、正向但適度的速度收益（1.09x），代價是更多（而非更少）的峰值記憶體，以及一個經直接目視檢查在性質上*比*短片段更嚴重的質量偏離——完整的構圖/內容變化，而非微妙的細節偏移。這使得長序列情況——速度收益實際存在的地方——同時也成為質量問題看起來更清楚的地方。這究竟是真正的累積近似誤差（更多 DiT 塊 × 更多步數 × 更多時空內容供誤差累積），還是一個只在大規模下顯現的 bug，仍然和以前一樣開放——但視覺證據現在主張對長序列更加謹慎，而不是更少，這與 "和短片段 PSNR 相同" 單獨所暗示的相反。

**結論與建議**：不要按當前實現採用 `H3_ATTENTION_BACKEND=ccv_dense`——不是因為速度理由不成立（階段 ③ 表明它在這項工作一直針對的長序列規模下是真實的，儘管小於預測），而是因為其下的質量問題在所有測試過的規模下都仍然開放，無論短還是長，而且現在有一個已確認的真實速度激勵去實際回答它，而不是擱置它。如果重新拾起，按順序最有價值的下一步是：(1) 逐塊或逐步的偏離軌跡（每個塊的 Q/K/V 相對 L2，而不僅僅是第 0 塊和第 25 塊），以檢視誤差是逐漸增長還是在特定點急劇跳躍；(2) 僅佈局/轉換的往返實驗（透過此後端使用的相同 kernel 將 Q/K/V 從 BF16→FP16→BF16 轉換，然後在此引擎自己的生產 SDPA 上執行往返後的 tensor，與未觸碰的基線比較），以比上面的第 0 塊檢查更直接地將轉換路徑與 ccv 的 int8 計算隔離開；(3) 以與上面短片段並排相同的細緻程度對長序列輸出進行適當的視覺評審（本節的階段 ③ PSNR 數字已檢查，但沒有像短片段那樣用放大裁剪逐幀重新檢查，因此 "與短片段相同性質" 是從匹配 PSNR 推斷的，不是已確認的視覺匹配）。Sol 稀疏注意力按指示明確推遲到其自己的評估，而這個結果是那裡需要格外謹慎的理由，而不是更少——Sol 在一個端到端質量尚未完全理解的稠密 int8 路徑之上又增加了近似。

**階段 ④（生產長度，768²/362fr ≈ 15s @ 24fps/4 步，seed 7）：15s 時時間減少約 19%，但細節丟失、前景網圖案增強——暫緩採用，原因未查明。** `align_frames` 風格的取整（5 + 17k，匹配 GUI 的 `align_frames`）將 15s 片段定為 362 幀——是階段 ③ 124 幀的 2.92x。以相同方式測量（`/usr/bin/time -l`，`H3SPIKE_FRAMES=362`，其餘引數與階段 ③ 相同，`h3_generate_cli`）：

| | 基線（生產 SDPA） | `H3_ATTENTION_BACKEND=ccv_dense` |
|---|---|---|
| 實際耗時 | 2976.8s（49.6 分鐘） | 2412.6s（40.2 分鐘）（**1.23x——迄今最佳實測加速，並且如預期隨長度增長**） |
| 峰值記憶體 footprint | 20.78 GiB | 25.40 GiB（+4.6 GiB） |
| 峰值 RSS | 10.77 GiB | 11.09 GiB（+0.3 GiB） |
| 排程次數 | — | 200/200（同樣是恰好 50 塊 × 4 步） |
| 解碼影片 vs 基線（ffmpeg PSNR） | — | Y 23.3 dB，avg 25.0 dB |

**速度**：真實，並且如注意力佔比論證所預期，比階段 ③ 的 1.09x 更大——更長的序列在注意力上花費的時間佔比更大，因此 `ccv_dense` 在其中的每次操作加速會累積成更大的整代收益。這是第一個真正支援 "更長的影片收益更多" 這一整個努力所針對的論點的結果。

**記憶體**：峰值 footprint 在這裡增長 +4.6 GiB，而階段 ③ 為 +1.8 GiB——與四個 FP16 暫存緩衝區隨 `rows` 擴充套件一致（362 幀時大約大 2.92x），而不是固定開銷。兩次執行仍能放進此機器的 24 GiB 統一記憶體，但 ccv_dense 一側的峰值（25.40 GiB）現在按 `time -l` 使用的統計方式*高於*該標稱數字。僅峰值 RSS（約 11 GiB）也不能說明 GPU 側餘量，因此對 24 GB 目標，執行期間的記憶體壓縮/交換活動應成為任何採用標準的一部分。通俗地說：2976.8s → 2412.6s 是約 9.4 分鐘、約 19% 的時間減少——實際有意義——代價是 +4.62 GiB（約 22%）的 footprint 增加，這是真實成本，而且速度比在任何質量修復後都需要重新測量。

**質量——已更正。** 本段早先版本聲稱有 "重複的對角晶格圖案……基線完全不存在"，並以其規律性論證它是結構化的 kernel 偽影而非量化誤差。**兩個說法都錯了。** 使用者自己觀看，然後對基線幀做全尺寸複查，顯示基線*也*在整幀中有對角網：這是一個場景元素（模型放在相機與貓之間的失焦前景網/柵欄），在兩個輸出中都存在。實際不同的是：在 `ccv_dense` 中網渲染得更強/更清晰，而貓丟失了細節（眼睛、鬍鬚、毛髮紋理），調色更暗/更沉悶。所以觀察結果是 "細節丟失加上現有網圖案增強"，而不是 "新的晶格"。兩個假設仍未區分：模型以不同方式強調現有場景元素（內容/焦點變化），還是週期性的計算誤差疊加其上——區分它們需要全尺寸、編碼前的 RGB 幀（`H3SPIKE_DUMP`）以及超過四張的靜幀。"規則，因此不是 int8 量化" 的推理本身也不成立：舍入是確定性的，而每 tile 共享的 scale 可能產生遵循輸入/塊結構的誤差，因此僅憑規律性無法區分量化、佈局 bug 或 RoPE 互動。

PSNR：15s 片段的 Y 23.3/avg 25.0 dB 不能與階段 ③ 的 23.0 dB 作為 "更好" 比較——它們覆蓋不同的幀集，ffmpeg 的總體 PSNR 會在所比較的任何幀上聚合每幀 MSE，而且這些 YUV 數字也不能與本節中較早的原始 RGB PSNR 數字比較。

**"dense" int8 路徑實際量化了什麼（在本地 ccv 檢出 commit `6a611be` 中驗證）**：不只是 Q/K。`NAInt8AttentionKernel.cpp` 有 `quantize_q`/`quantize_k`/`quantize_v`（每 tile 最大絕對值 scale，鉗制到 ±127），而在前向傳播中，注意力權重 P（`exp(s − rowmax)`，在 (0, 1] 中）也乘以 127、舍入，並在 PV 乘積中作為 int8 使用（當 Hq == Hk 時 `P_QUANTIZATION_SCALE = 127.0f`，這是 h3 的情況；約第 1550 行）。"稠密" 意味著不跳過任何塊，而不是近似很溫和。這個橋接設定 `use_quantized_attention = 1`（`h3_gpu_ccv_attention.mm`）。一個合理——**未確認**——的長度依賴機制：每行有更多 key 時，更多注意力質量落在被 7 位 P 舍入清零的小權重上，這會隨著序列長度增長而更多削弱彌散/全域性貢獻。這是一個待檢驗的假設，不是發現。

**生產長度情況的淨結果**：觀察到長序列加速（15s 時時間減少約 19%）；觀察到細節丟失和網圖案增強；暫緩採用；原因未查明。

**結論與建議（階段 ④ 後更新）**：暫不要採用 `H3_ATTENTION_BACKEND=ccv_dense`。在重複 15s 生成之前，下一步是在短片段上做三方拆分（短片段已經顯現偏離）：

| 路徑 | 目的 |
|---|---|
| A：生產 MPSGraph SDPA | 參考 |
| B：相同橋接 + 佈局/轉換路徑，**非量化** ccv 注意力（`use_quantized_attention = 0`） | 檢查轉換、整合和 ccv 的浮點路徑 |
| C：當前 ccv 稠密 int8 注意力 | B→C 差異隔離 int8 路徑 |

- B 也嚴重退化 → 檢查橋接、佈局、轉換或 ccv 的浮點 kernel。
- B 正常，只有 C 退化 → 縮小到 int8 路徑（仍需區分 "此量化方案的固有限制" 與 "實現 bug"）。
- 整合 C 與獨立 C 在相同 Q/K/V 上不一致 → 先修復整合。

然後可以透過重放單個塊來便宜地檢查長度依賴行為，Q/K/V 從 15s 執行中捕獲，而不是完整的 50 分鐘生成。注意 `upcast=1` 不會反量化 P/V，因此不能替代 B。RoPE 互動的想法仍只是假設。

**關於階段 ②–④ 的注意事項**：以上每次執行都在**基礎模型上使用 4 步，未使用 Turbo LoRA**。預設是 20 步；4 步是 Turbo LoRA 的工作點。那些輸出去噪不足（整體偏軟，包括基線），因此階段 ②–④ 比較的是模糊輸出彼此之間，不代表生產質量。15s 片段中的前景 "網" 可能是有意的場景元素，也可能是去噪不足留下的半解析結構；尚未確定。

**階段 ⑤（A/B/C 拆分，512²/39fr/20 步，seed 7，`h3_generate_cli`）。** B = `H3_ATTENTION_BACKEND=ccv_fp16`（相同橋接、轉換和佈局處理如 C，但 `use_quantized_attention = 0`，即 ccv 的非量化 FP16 NAX kernel；`H3_CCV_UPCAST=1` 還會將其中間結果切換為 FP32，此處未使用）。C = 與之前相同的 `ccv_dense`。

先做塊級檢查（第 0 塊，第 0 步，此時 Q/K/V 在三條路徑中逐位相同——已確認，q/k/v 的相對 L2 = 0）：

| vs A（生產 SDPA） | 相對 L2 | PSNR |
|---|---|---|
| B（ccv FP16） | 0.15% | 82.2 dB |
| C（ccv int8） | 1.57% | 61.9 dB |

因此橋接、轉換和佈局處理加上 ccv 的浮點 kernel 緊密復現了生產結果，而 int8 量化在此基礎上每次呼叫誤差大約增加 10 倍——這就是 int8 路徑被隔離出來的成本。

整代生成（B 和 C 各 1000 次排程 = 50 塊 × 20 步）：

| | A | B（ccv fp16） | C（ccv int8） |
|---|---|---|---|
| 實際耗時 | 220.3s | 306.1s | 219.8s |
| 峰值 footprint | 12.03 GiB | 12.20 GiB | 12.32 GiB |
| RGB PSNR vs A（編碼前，39 幀） | — | 15.3 dB | 15.1 dB |
| RGB PSNR vs B | — | — | 20.4 dB |

發現：

- **在 20 步時，三個輸出都清晰且細節豐富**（鬍鬚、毛髮、毛線紋理）。第 19 幀面部的放大裁剪顯示三者細節相當；C 可能比 B 略軟，但這太微妙，沒有使用者自己觀看無法斷言。4 步時看到的嚴重細節丟失在這裡沒有復現。
- **相對 A 的生成級 PSNR 衡量的是軌跡偏離，不是質量。** B 的每次呼叫誤差只有 0.15%，但最終離 A 的距離（15.3 dB）與 C（15.1 dB）一樣遠。在 50 塊 × 20 步中，即便每次呼叫的微小差異也會把樣本移到另一個——同樣有效的——影片。B 和 C 彼此接近得多（20.4 dB；相同構圖：貓居中，毛線在中心左側），而它們與 A 的差距更大（貓更靠左、更大）。這意味著偏離 A 主要來自非 int8 部分（ccv 的浮點 kernel vs MPSGraph），int8 增加了較小的進一步漂移。
- **此長度下的速度**：C 與 A 相當（39 幀時沒有收益，與之前一樣）；B 慢約 39%，因此 ccv 的 FP16 kernel 在這裡不是速度選項。

中期解讀：在 20 步和短長度下，沒有可見的歸因於 int8 路徑的質量缺陷；每次呼叫的 int8 成本是真實且已測量的（相對 L2 約 1.6% vs 浮點路徑約 0.15%）。早期階段 ②–④ 的質量擔憂被 4 步去噪不足的設定所混雜。尚未測試：其他 seed，以及 20 步下的長序列（加速收益所在之處，也是 P 舍入假設預測損失更多之處——用 15s 長度捕獲的 Q/K/V 做單塊重放可以便宜地測試這一點）。

**階段 ⑥（20 步下的生產長度：768²/362fr ≈ 15s，seed 7，A vs C）。** `h3_generate_cli` 引數與階段 ④ 相同，只是 `H3SPIKE_STEPS=20`；透過 `H3SPIKE_DUMP` 轉儲編碼前 RGB。

| | A（生產 SDPA） | C（`ccv_dense`） |
|---|---|---|
| 總計（內部單調計時器） | 13727s（3.81 h）* | 10703s（2.97 h） |
| 每個去噪步的中位時間 | 671.2s | 520.2s |
| 解碼 + 編碼尾部 | 273.9s | 274.0s |
| 峰值記憶體 footprint | 21.09 GiB | 25.70 GiB（+4.6 GiB） |
| 峰值 RSS | 11.09 GiB | 10.40 GiB |
| 排程次數 | — | 1000/1000（50 塊 × 20 步） |
| RGB PSNR vs A（編碼前，362 幀） | — | 14.0 dB |
| 平均像素值 | 79.8 | 68.8 |

\* A 應要求在第 2 步和第 3 步之間暫停（SIGSTOP）了約 56.6 分鐘。原始總計為 17120.9s；第 2→3 步間隔為 4065.0s，而中位數為 671.2s，因此減去了 3393.8s。`/usr/bin/time -l` 為此暫停後恢復的程序報告了不合理的 1524s 實際耗時，已忽略；改用引擎自己的單調時間戳。

**速度：總體 1.28x，節省 50.4 分鐘（22.0%）**；每個去噪步 1.29x。解碼/編碼尾部相同，因此基本上所有收益都在 DiT 中，符合預期。在 20 步時，DiT 佔總時間比例比 4 步時更大，因此整輪收益大於階段 ④ 的約 19%。

**記憶體**：與階段 ④ 相同的 +4.6 GiB footprint 成本（它隨序列長度擴充套件，而非步數）。

**質量（0/120/240/361 的全尺寸編碼前幀，加上放大的面部裁剪）**：兩個輸出都清晰且細節豐富——毛髮、鬍鬚，C 中還有清晰的藍眼睛。兩者是**不同的影片**：A 是一隻虎斑貓在地板上，淺藍色毛線球，背景是明亮的窗戶；C 是一隻重點色（類似暹羅/布偶）的貓躺在有圖案的床罩上，深藍色毛線球，光照更低調。C 的平均像素值更低（68.8 vs 79.8）與更暗的場景一致，因此本身不是退化的證據，14 dB PSNR 反映的是不同內容，不是質量分數。**兩者都沒有顯示 4 步階段 ④ 執行中看到的前景網或細節丟失**，這支援了那些來自去噪不足的 4 步設定的解讀。需要注意一點：在 C 中約第 120 幀，毛線附近的爪子（灰色前腿帶白色爪子、帶粉色肉墊的白色爪子，以及邊緣處一隻黑白相間的爪子）難以辨認，解剖上可能有些奇怪；這無法從靜幀判斷，需要觀看動態。目前只有一個 seed。

**淨（20 步，15s，seed 7）**：快 1.28x（時間減少 22%），峰值 footprint +4.6 GiB，影片不同但清晰度相當，在這個樣本中沒有可見的系統性退化。塊級 int8 誤差（相對 L2 1.6%）是真實的，但在此設定下它表現為不同的樣本，而不是明顯更差的樣本。在採用之前：需要更多 seed 和提示詞（人物/面部、快速運動）、動態檢查爪子區域，以及 24 GB 機器上的記憶體餘量（壓縮/交換），因為 footprint 超過 24 GiB。

### 階段 ⑦ — 24 GiB 機器：15s 長度執行期間的壓縮/交換

設定：768x768，362 幀（15s 配置），**2 步**（DiT 記憶體峰值，不是完整的 20 步執行），seed 7，50 層，在 24 GiB 的 M5 上。`vm_stat`、`vm.swapusage` 和 `memory_pressure` 每 5 秒取樣一次（321 / 268 個樣本）。其他桌面 app 在執行；機器未靜默，開始時 swap 已佔用 1.70 GiB（基線執行）/ 2.70 GiB（ccv_dense 執行），因此下面的 swap 數字是**相對每次執行自身起點的增量**。所有值都是系統級，不是每程序。頁大小 16 KiB；下面每個 "GiB" 都是頁計數器增量 × 16 KiB。

| | 基線（A） | ccv_dense |
|---|---|---|
| 實際耗時（2 步） | 1613 s | 1345 s（1.20x） |
| DiT 時間（2 步） | 1314 s | 1047 s（1.25x） |
| 每步（第 1 步 / 第 2 步） | 653 s / 660 s | 522 s / 525 s |
| 峰值記憶體 footprint（`time -l`） | 20.74 GiB | 25.35 GiB（+4.62 GiB） |
| 峰值 RSS | 10.69 GiB | 10.35 GiB |
| 已用 swap：相對執行起點的最大增量（DiT） | +6.43 GiB | +9.42 GiB |
| 結束時已用 swap | 2.71 GiB | 2.76 GiB |
| 壓縮器，佔用頁（最大） | 10.80 GiB | 11.36 GiB |
| 壓縮器，儲存頁 / 未壓縮等效（最大） | 12.18 GiB | 11.87 GiB |
| 空閒記憶體 %（最小） | 17% | 2% |
| 換出，整輪執行 | 30.7 GiB | 32.5 GiB（+6%） |
| 換出，僅 DiT 階段 | 29.7 GiB | 29.7 GiB |
| 換入，整輪執行 | 25.2 GiB | 25.2 GiB |
| 壓縮量，DiT 階段 | 41.6 GiB | 60.8 GiB（+46%） |
| 解壓量，DiT 階段 | 39.6 GiB | 59.8 GiB（+51%） |
| `Pageouts` 計數器 | 0.010 GiB | 0.015 GiB |

解讀這些計數器：壓縮/解壓/換出/換入是*已處理頁*的累積計數器，轉換為 GiB，不是事件計數，也不是寫入 SSD 的位元組數；重新壓縮同一頁會再次計數。`Pageouts` 是一個單獨的（檔案支援）計數器，不能說明 swap 流量是否到達了 SSD。"Occupied" 是壓縮器的真實 footprint；"stored" 是它所持有內容的未壓縮等效量。

這說明：

- 20 步執行更早完成（階段 ⑥），而這個 2 步執行在相同條件下、在有其他 app 執行的機器上完成，且兩個後端都已經在大量交換：**基線本身**每步透過 swap 搬運約 8 GiB，並且在 DiT 期間有 17–19% 的空閒記憶體。
- ccv_dense 的加速在這種壓力下仍然成立：DiT 階段 1.25x，本輪短執行總體 1.20x，因為在 2 步時載入和 VAE（約 270 s，不變）佔比更大。兩個後端的步時間都沒有從第 1 步到第 2 步惡化。
- ccv_dense 的峰值 swap 使用更高（相對起點 +9.4 vs +6.4 GiB，相差 3.0 GiB——不是 4.6），空閒記憶體低點低得多（2%，在最初約 3 分鐘內觸及，即從載入到 DiT 開始，然後其餘時間約 11%），DiT 階段的壓縮工作量高約 46%。總換出量相似（DiT 階段相同，為 29.7 GiB），因此額外的 footprint 沒有（可測量地）成倍增加 swap 流量；它增加了壓縮工作量。
- **未顯示**：*哪些*資料被擠出以騰出空間。系統級計數器無法說明 ccv 的緩衝區是擠掉了本次生成的權重還是其他 app 的記憶體。早先將其解讀為 "額外的約 4 GiB 作為冷資料留在 swap 中" 是猜測，現已撤回。
- **未顯示**：機器離不可用有多近。僅空閒百分比不是壓力指標（Apple 會權衡 swap 速率、wired/committed 記憶體和檔案快取）；沒有做 UI 響應性檢查，`memory_pressure` 也只取樣了其空閒百分比。
- **未顯示**：關閉其他 app 時的行為（未測量），或超過 20 步的行為（只執行了 2 步；步節奏平穩），或在 16 GB 機器上的行為。

+4.62 GiB 從何而來（來自程式碼，尚未插樁——**已被階段 ⑧ 取代**：rows 是 62,847，不是約 86.4k，且 ccv 的內部 int8 scratch 也是總量的一部分）：`h3_gpu_ccv_attention.mm` 的 `ensure_scratch` 在第一次注意力呼叫時一次性分配**四個**私有 FP16 緩衝區（q、k、v、out），每個 `rows × 56 heads × 128 dim × 2 B`，直到裝置變化或程序退出才釋放——因此它們在 VAE 階段也常駐。四個約 1.15 GiB 的緩衝區 ⇒ 如果 `rows` ≈ 86.4k，約 4.6 GiB 與測得的 footprint 增量匹配；`rows` 值本身沒有被列印，因此這個匹配是反推的，不是確認的。bf16→fp16 轉換複製的元素數量與 `dit->query/key/value` 相同，而透過 grep，這三個只被注意力呼叫點（以及 QKV dump）讀取，這使得**原地轉換**（或複用注意力呼叫已消費緩衝區的轉換）成為削減 4.6 GiB 中約 3.5 GiB 的候選方案。在改動任何程式碼之前，需要對照啟用別名模式（`dit->qkv` 別名）和 dump 鉤子驗證。

狀態：**僅實驗性可選啟用**（`H3_ATTENTION_BACKEND=ccv_dense`）。不是預設：圖像質量驗證（更多 seed/提示詞、動態中的爪子）和記憶體削減都應先落地。記錄結論："在 24 GiB 機器上，此配置在其他 app 執行時於 swap/壓縮下執行完成，並保持了 1.20x（2 步）/ 1.28x（20 步）的加速；額外記憶體被逐出到哪裡以及更長執行的記憶體行為尚未查明。"

下一步，按順序：(1) 對 `rows` 和 scratch 大小/生命週期插樁（在分配時列印）；(2) 測試原地/共享緩衝區變體以削減 +4.6 GiB，並在 DiT 後釋放 scratch；(3) 在靜默機器上、用上面的分階段（載入/DiT/VAE）取樣重新測量。

*已被取代（2026-10-04）：* (1) 和 DiT 後釋放已在階段 ⑧ 完成；+4.6 GiB 的 FP16 轉換複製隨著階段 ⑨ 的 direct 路徑而消失，這正是 app 快速模式使用的路徑。剩下的是 DiT 期間 ccv 自己的 int8 scratch（約 1.26 GiB），以及 (3)，靜默機器上的重新測量。

### 階段 ⑧ — ccv 記憶體分解（實測）與 DiT 後釋放

`H3_CCV_MEMLOG=1`（診斷用，在 `h3_gpu_ccv_attention.mm` 中）在橋接層和 ccv 的 scratch 大小或 `MTLDevice.currentAllocatedSize` 任一增長時列印它們。15s 配置（768x768，362 幀），首次注意力呼叫：

| 項目 | 大小 |
|---|---|
| rows / heads / head_dim | 62,847 / 56 / 128 |
| 輸入佈局 | BF16，head-major `[heads, rows, dim]`（int8 QKV 路徑總是輸出 head-major） |
| 橋接 FP16 Q/K/V/out（4 × 900,974,592 B） | 3.356 GiB |
| ccv context scratch，int8 路徑（`request_scratch`） | 1.266 GiB（僅 int8 Q/K/V 就 1.259 GiB；其餘為 scales、V 均值、L） |
| ccv context scratch，fp16 路徑 | 0.016 GiB |
| 合計，int8 路徑 | **4.622 GiB** |

合計與測得的 footprint 增量（+4.62 GiB）匹配，一致但不能證明沒有其他差異。早先階段 ⑦ 的反推（4 個外層緩衝區，rows ≈ 86.4k）在兩點上都錯了。

生命週期（來自 ccv `6a611be`，正在使用的提交）：橋接緩衝區在首次注意力呼叫時分配，並一直保留到程序退出；ccv 的 `request_scratch` 只會增長（≥ 512 MiB 的大小精確分配，較小的向上舍入到 2 的冪），並由 context 持有直到銷燬。因此兩者在 VAE 期間都保持常駐。

同樣來自閱讀該提交：int8 路徑的 `data_type` switch 接受 `MTL::DataTypeBFloat`，且 `batched` + `batch_dims_q` 可以將 head-major 佈局描述為 batch = 56、Hq = Hk = 1，這也會使 ccv 輸出為 head-major，即預設 int8 head-major 輸出投影所消費的佈局。這將移除全部四個橋接緩衝區（以及兩次轉換）。**尚未嘗試**：BF16 I/O 和該形狀下 int8 kernel 的正確性/速度未經驗證。

原地轉換不是直接替代：橋接轉換既是 head-major → row-major 的重排，也是 BF16 → FP16 的轉換，因此輸入和輸出在當前 kernel 下不能共享緩衝區。

**DiT 後釋放**（已實現）：在 `h3.c` 中去噪返回後（無論是否快取）立即呼叫 `h3_dit_release_backend_scratch()` → `h3_gpu_ccv_release_scratch()`，後者僅在 DiT 的 `h3_gpu` 沒有開啟或進行中的命令緩衝區時執行（`h3_gpu_submit` 會等待並清除它們），即在 GPU 完成時而非 CPU 呼叫返回時執行。它丟棄四個橋接緩衝區，並將 ccv 的 scratch 縮回初始的 64 KiB（`request_scratch` 會解引用當前緩衝區，因此不能為 null）；context 和已編譯的 pipeline 保留。

檢查：

- 短片段（512x512，39 幀，20 步，seed 7）：RGB dump 與變更前的 ccv_dense 執行逐位元組相同；釋放釋放了 0.297 GiB。
- 15s 配置，2 步：解碼影片幀和音訊取樣與階段 ⑦ 的 ccv_dense 執行相同（md5）；釋放時裝置分配 27.590 → 22.967 GiB（−4.62 GiB）。實際耗時 1340 s（原為 1345 s）。
- VAE 階段（270 s，系統級，其他 app 執行）：壓縮器佔用最大值 2.51 → 0.52 GiB，儲存最大值 3.05 → 1.08 GiB，空閒記憶體 % 中位數 68 → 76。兩次執行在 VAE 期間 swap 使用幾乎未變。
- 如預期，DiT 不變：峰值 footprint 25.35 GiB，swap 相對起點最大 +9.46 GiB（原為 +9.42）。此更改對 DiT 峰值或早期的低空閒記憶體讀數沒有幫助。

下一步：上述 BF16 / batch = 56 head-major 路徑（從 DiT 本身移除最多 3.36 GiB），在任何生成執行之前先在塊級與當前 int8 路徑驗證；然後是靜默機器的 2 步重新測量。

### 階段 ⑨ — BF16 head-major direct 路徑（`H3_CCV_DIRECT=1`）

`H3_ATTENTION_BACKEND=ccv_dense H3_CCV_DIRECT=1`：當 Q/K/V 以 head-major 到達（預設 int8 QKV 路徑）且後續投影可以接受 head-major 輸出時，橋接層將 BF16 緩衝區直接傳給 ccv 的 int8 kernel，作為 batch = 56、Hq = Hk = 1，將 BF16 head-major 輸出寫入 `attention_heads`；隨後預設的 int8 head-major 輸出投影像生產中一樣執行。沒有橋接 FP16 緩衝區，也沒有轉換/重排 kernel。需要 ccv 補丁 `tools/ccv_eval/ccv-na-int8-bf16-lse-store.patch`（BF16 `L` store 編譯失敗）。注意力輸出 dump（`H3_DUMP_ATTENTION_QKV`）現在在 CPU 上重排 head-major 輸出而不是跳過它，因此路徑 A 不再需要 `H3_DISABLE_HEAD_MAJOR_ATTENTION_OUTPUT=1` 就能比較。

塊級（512x512，39 幀，第 0 塊第 0 步；Q/K/V 在三次執行中逐位元組相同，因此這是每次呼叫誤差）：

| vs | 相對 L2 | PSNR |
|---|---|---|
| ccv_dense（FP16 橋接）vs A | 1.5730% | 61.94 dB |
| direct vs A | 1.5725% | 61.94 dB |
| direct vs ccv_dense | 0.144% | 82.71 dB |

在該塊上，direct 相對生產保持與現有 int8 路徑相同的誤差；兩者之間的 0.144% 只在第 0 塊第 0 步測量（還不是每個塊的每次呼叫數字），大概是 BF16 vs FP16→BF16 輸出舍入（未驗證）。第 30 塊第 1 步也被轉儲，但其輸入在執行之間已經不同（Q 相差 12%），因此它只顯示累積偏離（direct 18.0%，ccv_dense 18.5% vs A），不能用於比較 kernel 精度；深層塊的每次呼叫檢查需要在相同輸入上重放。

15s 配置，2 步，取樣方式與階段 ⑦ 相同（其他 app 執行，系統級計數器，swap 為相對每次執行起點的增量）：

| | A | ccv_dense（階段 ⑧） | direct |
|---|---|---|---|
| DiT 時間（2 步） | 1314 s | 1042 s | **954 s** |
| 每步 | 653 / 660 s | 522 / 525 s | 479 / 474 s |
| DiT 相對 A 加速 | 1.00x | 1.26x | **1.38x** |
| 實際耗時 | 1613 s | 1340 s | 1253 s（1.29x） |
| 峰值 footprint（`time -l`） | 20.74 GiB | 25.35 GiB | **22.00 GiB**（+1.26） |
| 裝置分配，DiT | — | 27.59 GiB | 24.23 GiB |
| 已用 swap，最大增量（DiT） | +6.43 GiB | +9.46 GiB | +6.42 GiB |
| 壓縮器佔用，最大（DiT） | 10.80 GiB | 10.41 GiB | 6.66 GiB |
| 空閒記憶體 %，最小 / 中位（DiT） | 17 / 20 | 8 / 13 | 17 / 19 |
| 換出 / 壓縮量，DiT | 29.3 / 41.4 GiB | 30.8 / 55.9 GiB | 26.6 / 39.2 GiB |

剩餘的 +1.26 GiB 是 ccv 的 int8 scratch（int8 Q/K/V 1.259 GiB），在 DiT 後釋放（階段 ⑧）。整個更改使 DiT 比 FP16 橋接快約 9%；原因未隔離（去掉的轉換 pass、head-major 而非 row-major 輸出投影、批處理排程形狀，以及更少的壓縮工作，各自都可能有所貢獻）。基線本身在 24 GiB 上仍然大量交換。各執行一次，機器未靜默。

**在相同輸入上重放**（`tools/ccv_eval/h3_direct_replay.cpp`：將一次捕獲的呼叫分別透過 FP16 橋接設定和 direct 設定執行，將兩者與捕獲的 MPS 生產輸出做 diff；從 FP16 捕獲重建的 BF16 輸入在每種情況下都精確一致）：

| 捕獲 | 橋接 vs 生產 | direct vs 生產 | 最差頭（兩者） | 最後 128 行（橋接 / direct） | direct vs 橋接 |
|---|---|---|---|---|---|
| 短，第 0 塊第 0 步 | 1.565% | 1.573% | #49：3.67% / 3.68% | 1.35% / 1.35% | 0.169% |
| 短，第 30 塊第 1 步 | 2.767% | 2.772% | #42：9.62% / 9.63% | 2.55% / 2.56% | 0.169% |
| 短，第 49 塊第 1 步 | 3.531% | 3.534% | #3：12.80% / 12.80% | 3.25% / 3.25% | 0.168% |
| 15s（rows 62,847），第 0 塊第 0 步 | 1.673% | 1.680% | #49：4.83% / 4.83% | 1.29% / 1.30% | 0.169% |

direct 在所有地方都緊跟橋接（約 0.17%，相同的最差頭，無尾部效應），因此 direct 佈局本身增加的東西很少。另外，對**兩條** ccv int8 路徑而言，這裡較晚捕獲的相對 MPS 誤差更大（第 0 塊第 0 步 1.6%，第 30 塊第 1 步 2.8%，第 49 塊第 1 步 3.5%）——這些捕獲之間的塊和擴散步都不同，因此這不是乾淨的深度趨勢。12.8% 是最差單個頭的相對誤差（塊總計 3.53%）；參考範數小的頭會放大相對誤差，因此它本身不能說明該頭對圖像或運動重要。與 MPS 的共同差異不能僅歸因於 int8 量化：ccv 的其他算術也是兩條路徑共有的，隔離量化需要讓相同 Q/K/V 透過 ccv 的非 int8 路徑。

**短片段，20 步，seed 7**（512x512，39 幀）：direct 的影片與 ccv_dense 的非常接近（兩者之間 RGB PSNR 24.4 dB，相同構圖，非常相似的姿態變化）；兩者都與 A 在構圖上不同（15 dB），與之前一樣。三者中都沒有看到前景網、晶格或形狀破損。三者都抬頭；A 結束時臉部大幅向右轉，而 int8 執行沒有，它們顯示毛線被拉緊到嘴邊。平均幀間差異 10.1（A）vs 8.3（兩條 int8 路徑），但這也取決於構圖、紋理和亮度。在約 1.6 s 的片段中，這無法區分 "選擇了不同的動作" 與 "產生運動的能力較弱"；需要更多 seed。此處 DiT 時間：A 182 s，ccv_dense 182 s，direct 172 s（短序列收益很小）。

**另外三個 seed，短片段，20 步**（seed 11、23、42 預先固定；A vs direct；相同提示詞/模型/取樣器）。盲評：每個 seed 的一對以隨機順序作為 X/Y 展示（幀 0/8/16/24/31/38），評估在開啟金鑰之前寫入檔案。結果三個 seed 都是 Y = direct（每個 seed 洗牌的 1/4 結果；記錄下來是因為固定位置可能被學會，儘管評判時不知道金鑰）。

| seed | 盲評（Y = direct） | 平均 \|ΔF\| A / direct | RGB PSNR A vs direct |
|---|---|---|---|
| 11 | 兩者都蹭毛線、抬頭、轉向鏡頭；Y 的轉頭略充分 | 8.41 / 8.83 | 17.4 dB |
| 23 | 兩者都鼻子貼毛線、抬頭、線被拉動；Y 結束時線在嘴邊，抬頭略大 | 7.55 / 7.69 | 15.4 dB |
| 42 | 兩者都低運動（頭低在毛線上、嗅聞）；Y 嘴部動作稍多 | 6.95 / 6.40 | 17.5 dB |

在這三個 seed 中沒有持續較弱的一方（加上 seed 7，其中 A 的最終轉頭更大）；半尺寸下兩者都沒有可見的網/晶格或形狀破損。幀差均值指向兩個方向。因此：沒有跡象表明 direct 會系統性削弱提示的動作；繼續 15s、20 步的 direct 執行。

**15s，20 步，seed 7，direct**（設定與階段 ⑥ 相同；A 和 ccv_dense 來自階段 ⑥ 作為參考；引擎單調時間戳，A 按階段 ⑥ 的方式對其 56.6 分鐘暫停做了校正）：

| | A | ccv_dense | direct |
|---|---|---|---|
| 總計 | 13727 s（3.81 h） | 10703 s（2.97 h） | **9506 s（2.64 h）** |
| 每個去噪步中位時間 | 671.2 s | 520.2 s | **459.9 s** |
| 解碼 + 編碼尾部 | 273.9 s | 274.0 s | 273.0 s |
| 相對 A 加速（總計 / 每步） | — | 1.28x / 1.29x | **1.44x / 1.46x** |
| 相對 A 節省時間 | — | 50.4 分鐘（22.0%） | **70.4 分鐘（30.7%）** |
| 峰值 footprint（`time -l`） | 21.09 GiB | 25.70 GiB | 22.35 GiB |
| RGB PSNR vs A / vs ccv_dense | — | 14.0 dB / — | 14.1 dB / 19.5 dB |
| 平均 \|ΔF\| | 5.21 | 3.48 | 4.01 |

整輪執行在這臺 24 GiB 機器上，有其他 app 執行；可用磁碟空間很低（執行前 16–19 GiB，執行後 8.2 GiB），這很重要，因為 swap 位於同一捲上。

質量，來自全尺寸幀 0/120/240/361、第 120 和 240 幀爪子的裁剪，以及影片：direct 與 ccv_dense 是同一場景（重點色的貓躺在有圖案的床罩上，深藍色毛線球，咬著毛線，最後抬頭，清晰的藍眼睛），姿態變化非常相似；A 是不同場景（地板上的虎斑貓，最後走開）。Direct 清晰（毛髮、鬍鬚、眼睛）；沒有看到前景網或晶格。觀看影片後看爪子（約 4–6 s 和 9–11 s）：前景中露出肉墊的爪子與伸過毛線的白色爪子重疊；沒有明顯多餘的肢體，但白色腳趾像粗手指一樣分開，某些地方看起來有些不自然，尤其是 direct 約 10 s 處——ccv_dense 也有類似的描繪。記錄為：**爪子形狀疑似不自然，但未確認因改用 direct 而惡化**；A 的姿態和場景不同，因此這一比較也不能將它們歸因於 int8。Direct 也顯示了頭部運動、爪子運動、嘴接觸毛線以及最後的抬頭——運動沒有丟失。這不是暫緩 direct 的理由。int8 執行較低的平均幀差與躺著的貓 vs A 行走的貓一致；這不是同類的運動度量。

**目前的評估**：在這些比較中沒有發現會阻礙採用的持續退化（不是質量相等的證明）。此時不需要將後續塊路由回 MPS 或更改量化。Direct vs A，15s/20 步（單次執行，暫停校正）：1.44x，節省 70.4 分鐘（30.7%），footprint +1.26 GiB；vs ccv_dense：快 11.2%（約 20 分鐘），footprint 少 3.35 GiB。貓提示詞的 seed 數量檢查到此為止。

**下一步**（朝向 M5 上可選啟用的 "快速模式（實驗性）"，告知使用者相同 seed 會得到與標準模式不同的影片）：(1) 從 H3MacPiSpike / Swift app 做最小 direct 執行——先 kernel 構建和排程，然後短片段；如果之前的僅 Swift 問題仍在當前 direct 路徑上存在，則重新復現它；(2) 在同一 app 程序中連續兩次短生成——DiT 後釋放、scratch 重新分配、快取複用；(3) 一個人物運動提示詞和一個快速物體提示詞，短，20 步，相同 seed，A vs direct——提示詞遵循、形狀、時間穩定性。只有在真實使用後才更改預設後端。

**Swift app 檢查**（2026-09-30）：

- *僅 Swift 的 shader 失敗——根因找到*（見上文第 5 項的 Resolved 註釋）：Metal 的預設語言版本跟隨可執行檔案中記錄的 SDK（SwiftPM 構建為 `sdk 13.0`），該版本早於 `MetalPerformancePrimitives`。透過 `tools/ccv_eval/ccv-na-attention-msl4-options.patch` 修復（在 ccv 的兩個注意力 kernel 中顯式指定 Metal 4.0）。與 Swift 或 XPC 無關。
- *最小執行*：正常構建的 H3MacPiSpike 中 `H3_CCV_WARMUP_DIAG=1` 透過。*從 Swift 執行短片段*（direct，seed 7，20 步）：解碼影片與 CLI 的 direct 輸出 md5 相同。
- *在同一程序中連續執行*（`H3SPIKE_REPEAT=2`，新增）：未快取（app 的預設——除非設定，`cache_enabled` 關閉）以及使用 `H3SPIKE_CACHE=1`（準備好的 DiT 透過 `h3_dit_reset_run` 複用）：全部四個輸出與單次 CLI 執行 md5 相同；DiT 後釋放和下一次執行的 scratch 重新分配都發生（每次 0.125 GiB）。峰值 footprint 未快取 13.4 GiB，快取 18.7 GiB（條件化和 VAE 解碼器保留）。
- *與 ccv 無關，順帶發現*：沒有每輪執行的 `autoreleasepool`，H3MacPiSpike 的頂層迴圈會讓第 1 輪的 Metal 物件存活——第 2 輪時裝置分配 14.4 → 26.2 GiB（footprint 不變，與 mmap 支援的零複製權重緩衝區一致）。每輪使用 `autoreleasepool` 後保持在 14.4 GiB。H3Engine 從 `DispatchQueue.global().async` 呼叫 `h3_generate`；系統全域性佇列預設 `AutoreleaseFrequency.never`，且不設定每項池，因此也不能保證 app 會釋放每次生成的物件（此處早先的註釋假設它會——已撤回）。修復：在後臺閉包內為一次生成使用一個 `autoreleasepool`，覆蓋 `h3_generate` 及結果處理/清理，無論成功、錯誤還是取消都退出；池不能替代現有的 GPU 完成等待。應用後 app 是否真的增長相同幅度還有待檢查。

**人物和快速物體提示詞**（短，20 步，seed 7，A vs direct；幀條 0/8/16/24/31/38，原始尺寸上半身裁剪，以及影片）：

- *人物*（"A woman dancing in a sunlit studio, spinning around and raising both arms above her head."）：兩者給出相同的影棚和構圖；舞者在兩者中都後 → 前 → 後轉，雙臂抬起，頭髮飛揚。差異是服裝顏色（灰色 vs 米色長褲）和姿態細節。兩者中面部在轉身中途都有運動模糊；兩者中手都很小，手指細節很少。沒有看到 direct 更差的地方。平均 |ΔF| 6.12（A）/ 5.11（direct）。
- *快速物體*（"A red rubber ball bouncing quickly across a wooden floor and hitting a wall."）：兩者都顯示球在跟隨鏡頭下飛向牆角；兩者都沒有顯示清晰的彈跳，因此 "彈跳" 的遵循在兩者中都很弱。平均 |ΔF| 6.87 / 8.23。

每個提示詞一個 seed；沒有會阻礙可選啟用快速模式的差異。

**app 中的可選啟用快速模式**（2026-09-30，撰寫時未提交）：

- Engine：`h3_params.fast_attention`（追加在最後；預設 0）和 `h3_fast_attention_available()`（ccv 後端已連結**且** GPU 有神經矩陣加速器）。`h3_generate` 每次生成解析一次注意力路徑，並在 DiT 上設定（`h3_dit_set_attention_mode`，在複用的已準備 DiT 上也設定）；`run_block` 不再讀取環境。`H3_ATTENTION_BACKEND` / `H3_CCV_DIRECT` 仍有效，僅作為 `fast_attention` 為 0 時的診斷覆蓋。在不可用的地方請求快速模式會以顯式錯誤失敗，絕不靜默回退。`h3_result` 報告 `ccv_attention_calls` / `ccv_attention_direct_calls`——實際執行的路徑。
- H3Engine：後臺閉包內每次生成一個 `autoreleasepool`（呼叫 + 結果處理，所有退出路徑都保留）；`H3GenerationParams.fastAttention`；`H3Engine.fastAttentionAvailable`；每次生成一行 `NSLog`，包含請求/實際路徑以及池排空後的裝置分配。
- H3MacPi：速度選擇器下方的 "Fast mode (experimental)" 核取方塊，僅在可用時顯示，預設關閉，與速度預設分開（它們都不會開啟它），並註明相同 seed 會得到不同影片，且與速度預設的組合未經驗證。該值在開始時複製到引數中，因此執行期間切換無效。歷史顯示請求/使用；計時校準為快速模式保留單獨的歷史；HTTP API 接受 `"fast_attention": true|false`（預設 false；不可用時 400）。
- 檢查：帶引數的 CLI——`fast_attention=1` → 1000/1000 direct 呼叫，影片與早先環境變數選擇的 direct 執行 md5 相同；`fast_attention=0` → 0 次 ccv 呼叫，與早先標準執行 md5 相同。不帶 `CCV_DIR` 構建：available = false，快速請求報錯。**真實 app，一個程序，透過 HTTP API，標準 → 快速 → 標準**（512x512，56 幀，20 步，seed 7）：日誌路徑為標準（0 ccv）/ 快速（1000/1000 direct）/ 標準（0 ccv）；第 1 和第 3 次執行 md5 相同（快速執行沒有留下任何東西）；每次生成後的裝置分配 0.002 GiB。時間 238 / 244 / 242 s——在這個短長度下快速模式沒有收益（與早先短片段測量一致），因此 UI 說明稱收益隨片段長度增長。
- 後續：UI 說明現在說短片段收益很小，且在某些條件下可能更慢（一次短測量，不是 "總是更慢"）；生成期間它還說明更改從下一次生成生效（其他設定行為相同）。歷史和計時校準以實際執行的路徑（`ccv_attention_calls`）為鍵，因為診斷環境變數覆蓋可以在核取方塊關閉時路由到 ccv（記錄在 `tools/ccv_eval/README.md` 中）。
- UI 已在螢幕上檢查（僅視窗捕獲；一個僅捕獲構建將速度部分移到表單頂部，因為真實的部分位於 Advanced Settings 下方的摺疊線以下，且無法傳送滾動事件）：核取方塊可見，其完整註釋已換行，初始關閉；執行期間（透過 API 開啟快速模式，速度預設保持 Standard）顯示 "next generation" 註釋和草稿摘要中的 Fast mode (experimental)，日誌報告 150/150 direct 呼叫，之後 0.002 GiB。速度預設的獨立性是構造性的（`speedMode` 中沒有任何東西觸碰 `fastAttention`），不是透過點選驗證的。**此 UI 檢查的範圍**：僅控制元件的渲染——在真實佈局中到達它們（開啟 Advanced Settings、滾動）以及手動切換預設尚未檢查；在下次正常構建的手動使用中再做。
- 呼叫次數 vs 步數：API 請求 2 步，但 app 在構建引數之前將步數鉗制到 `stepsRange = 3 ... 20`（`GenerationViewModel.swift`），因此引擎執行了 3 步——3 × 50 塊 = 150，與計數器匹配（20 步執行：20 × 50 = 1000）。這是預先存在且與快速模式無關的：API 接受低於範圍的步數而不報錯，草稿摘要顯示未鉗制的 "Steps 2"。

**快速模式與其他加速組合**（短，20 步，seed 7，CLI）：引擎和 app 不禁止任何組合，兩個嘗試的組合都端到端走 direct 路徑——複用 2（app 的新預設）550/550 direct 呼叫（11 次模型評估 × 50 塊），以及 Fastest 預設（45 層、core reuse 4、token reduction）270/270（6 次核心評估 × 45 塊；token reduction 更短的行數仍走 direct 路徑）。四個片段都連貫，沒有看到破損；每個快速片段的構圖都接近其標準對應物。此短長度下的 DiT 時間：103.5 / 105.0 s（複用 2）和 35.4 / 36.9 s（Fastest）——如預期沒有收益，因為其他設定已經削減了注意力工作；長片段組合的收益未測量。

**App 預設值更改**：去噪複用現在預設為 2（也是 HTTP API 的預設值）；計算模式在有張量能力的 GPU 上已經是 int8 注意力快取，否則為 SSD 流式。選擇 Fast/Fastest 預設會將複用恢復為 1，因此預設保留其核心複用（引擎不會與複用 > 1 組合）及其測得的 2.8x/3.2x 數字；之後仍可手動提高複用。恢復過去的結果會在其儲存的複用之前設定預設，HTTP API 在 "speed_mode" 之後應用顯式的 "reuse"（沒有 "reuse" 的預設得到 1）。除構建外未做執行時測試。形狀和長度移到了提示框底部邊緣的工具欄（選單）；它們的獨立部分已移除。渲染已在螢幕上檢查；透過點選開啟選單未檢查。

**音訊——45 層預設會破壞它**（2026-10-01；以上比較都沒有檢查音訊）。使用者一次 15 s 生成使用速度預設 + 快速模式，產生了響亮的寬頻噪聲，頻譜上有音調帶。在 5 s 下隔離（512x512，124 幀，20 步，seed 7，相同提示詞），根據頻譜圖和 RMS / 頻譜平坦度判斷：

| 設定 | 音訊 |
|---|---|
| 標準 | 安靜噪聲，-49 dB |
| 僅 45 層 | 寬頻噪聲 + 音調帶，-24 dB（損壞的模式） |
| 僅 core reuse 4 | 類似標準，-49 dB |
| core reuse 4 + token reduction | 類似標準，-53 dB |
| 僅去噪器複用 2 | 類似標準，-44 dB |
| core reuse 4 + 快速注意力 | 類似標準，-52 dB |
| Fast / Fastest 預設（45 層） | 損壞模式，-33 / -27 dB；使用快速注意力時相同模式響 6–8 dB |

因此，在這些條件下（5 s，seed 7，此提示詞），僅減少到 45 層就復現了問題——按 gate 排序移除 5 個 DiT 塊，早先僅根據影片評判。它在沒有快速注意力時也會發生；加入快速注意力使損壞音訊變化 +6–8 dB，因此 "快速注意力對音訊沒有影響" 也沒有得到證明。排序（`h3_dit_schedule_gate_score`）對所有模態（影片和音訊）的 AdaLN gate 絕對值取平均，因此不是僅影片的；但平均 gate 小並不能證明某個塊對音訊不需要。能說的是：基於 gate 的排序可能無法捕捉丟棄塊對音訊的影響。
App 中的修復：預設保留全部 50 塊；Fast = core reuse 4（DiT 階段時間 204 s vs 標準 557 s，約 2.7x——僅 DiT，不是整代生成），Fastest = + token reduction（189 s，約 2.9x DiT）。那裡還測量到：core reuse 4 + 快速注意力 DiT 耗時 244 s，比單獨 core reuse 慢約 20%——因此預設和快速模式的收益不能相乘，仍是獨立選擇。這裡 "與標準相同" 的音訊僅意味著沒有新增響亮噪聲；想要的聲音（叫聲、語音）是否保留需要用帶明確聲音的提示詞試聽。引擎自己的 h3.h 註釋 "45 is the validated fast setting" 僅針對影片。標準路徑本身的音訊因 seed 而異（近乎無聲的噪聲或削波的響亮音訊）——這是一個單獨的、預先存在的問題。

**修復後在打包的 .app 中檢查**（2026-10-01；帶明確聲音的提示詞："A golden retriever sits on a wooden porch and barks loudly three times, while a gentle acoustic guitar melody plays in the background."，5 s，seed 7，透過 HTTP API）。H3Engine 現在記錄實際交給引擎的引數：
標準 → `dit_layers 50, denoise_reuse 1, core_reuse 1, token_reduction 0`；Fastest（請求中沒有 "reuse"）→ `dit_layers 50, denoise_reuse 1, core_reuse 4, token_reduction 1`——預設將複用重置為 1 並保留 50 層。整代生成時間 599 s vs 167 s。頻譜圖：兩者都有類似吠叫的寬頻瞬態，其間有音調（諧波）線，沒有寬頻噪聲/音調帶模式；標準中 4 聲吠叫，Fastest 中 5 聲（都不是要求的恰好 3 聲）；RMS -10.2 / -10.7 dB，兩者中約 2.8–2.9% 的樣本削波（響亮的吠叫；標準路徑也出現削波）。使用者透過耳朵確認修復後的音訊沒問題，並且打包的 .app 中提示詞輸入可用（早先的 "無法輸入" 來自啟動裸可執行檔案）。599 s vs 167 s 是對比複用 1 的參考執行，不是相對 app 預設標準設定（複用 2）的加速。去噪器複用 2 作為使用者的明確選擇保持 app 預設。

**層數作為獨立設定；預設不再覆蓋複用**（2026-10-01）：Advanced Settings 增加 Layer count（35–50，預設 50，低於 50 時有紅色警告稱 45 層破壞了音訊）；它獨立於速度預設應用，預設不再觸碰它。選擇 Fast/Fastest 不再重寫儲存的複用：引擎獲得 `effectiveDenoiseReuse`（預設下為 1，Standard 下為儲存值），預設啟用時複用選擇器被禁用並附有說明，回到 Standard 時再次使用儲存值（預設 2）。歷史記錄表單值、有效複用和層數；計時校準也以非 50 層數為鍵；HTTP API 接受 `"dit_layers"`（35–50 之外為 400）並按給定儲存 `"reuse"`。透過 API 在打包的 .app 中檢查（記錄引擎引數）：Fastest → 層 50，複用 1，core reuse 2（10 步），token reduction 1；Standard 無複用 → 層 50，複用 2；`dit_layers 45` → 45；`dit_layers 30` → 400。未做點選測試。

| app 設定 | 層數 | 有效複用 | core reuse | token reduction |
|---|---:|---:|---:|---|
| Standard（預設） | 50 | 2 | 1 | 否 |
| Fast | 50 | 1 | 4（steps/5，最大 4） | 否 |
| Fastest | 50 | 1 | 4（steps/5，最大 4） | 是 |

**API 拒絕越界值而不是鉗制**（2026-10-02，aeb3502；steps 在 28043d5）：POST /api/generate 過去會靜默鉗制或重寫若干欄位——`"steps": 2` 會執行 3 步（150 次 ccv 呼叫），`"reuse": true` 會執行復用 1，而 `"seed": "7a"` / `-1` 會執行 seed 7 / 1，因為非數字被剝離。現在對 3–40 之外的 `steps`、1–3 之外的 `reuse`（引擎的限制）、1–15 之外的 `seconds` 和 35–50 之外的 `dit_layers`，以及其中任何欄位的 JSON 布林值，都返回 400。`seed` 接受 0–UInt64.max 作為數字或十進位制字串（字串為 JSON 數字是 double 的客戶端保留大 seed）。對照執行中的 .app 檢查：每個被拒絕的值都返回 400 且未啟動作業；有效值透過與後續失敗欄位配對來檢查，因此沒有生成任何東西。然後四次真實執行（256×256，1 s，3 步，相同提示詞）：seed 最大值作為數字和作為字串給出相同的解碼影片和音訊（MD5），在 app 重啟後也是如此，引擎日誌顯示 `seed 18446744073709551615`；seed 42 給出不同的影片和音訊。

**網格：尺寸 × 長度 × 速度預設 × 快速模式**（2026-10-02/03，打包的 app 透過其 HTTP API 驅動，各執行一次，其他 app 執行）：方形，計算模式 int8 注意力快取，20 步，提示詞 "A cat playing with a ball of yarn."，seed 7（引擎日誌在全部 36 次執行中顯示 `seed 7` 和 `ssd_streaming 0`；之後用相同請求的一次執行在生成期間開啟了 `~/models/cache/dit_int8_v2.cache`）。Standard 以預設複用 2 執行，fast/fastest 以複用 1 和 core reuse 4 執行。從請求到完成檔案的實際耗時，快速模式關 / 開：

| 尺寸 | 長度 | standard | fast | fastest |
|---|---|---|---|---|
| 256×256 | 5 s | 94 / 99 s | 68 / 69 s | 58 / 58 s |
| 256×256 | 10 s | 174 / 174 s | 108 / 108 s | 88 / 88 s |
| 256×256 | 15 s | 264 / 259 s | 164 / 164 s | 128 / 128 s |
| 512×512 | 5 s | 359 / 339 s | 224 / 209 s | 164 / 158 s |
| 512×512 | 10 s | 956 / 815 s | 565 / 489 s | 374 / 339 s |
| 512×512 | 15 s | 1808 / 1467 s | 1036 / 851 s | 665 / 565 s |

- 快速模式在每次 "開" 的執行中都走 direct 路徑（複用 2 時 550/550 次 ccv 呼叫 = 11 次模型評估 × 50 塊；core reuse 4 時 300/300 = 6 × 50），"關" 的執行中為 0。在 256×256 沒有收益（5 s standard 時 -5%，其餘 0–2%）；在 512×512，5 s 時節省 3–7%，10 s 時 9–15%，15 s 時 15–19%。
- **更正**：早先單次執行 "core reuse 4 + 快速注意力 244 s vs 204 s DiT"（5 s，512×512，上面的音訊隔離）未得到證實：這裡帶快速模式的 fast 預設在每個 512×512 情況下都更快（5 s 時 209 vs 224 s）。兩次測量在構建和執行條件以及計時物件（DiT 階段 vs 整輪執行）上不同；早先變慢的原因未確定。README 不再說收益不能組合。
- 預設 vs 標準：fast 1.37–1.75x，fastest 1.60–2.72x，隨尺寸和長度增長。512×512 15 s 最佳：fastest + 快速模式，565 s vs 1808 s（3.2x）。
- 長度縮放（standard，關）：256×256 為 1 : 1.85 : 2.81，512×512 為 1 : 2.66 : 5.04，對應 5/10/15 s。
- 全部 36 次執行中已用 swap 保持在 559–715 MiB（在 24 GB 上 512×512 15 s 沒有分頁，與上面 768×768 15 s 的 CLI 執行不同）。
- 輸出：全部 36 個檔案都有請求的幀數（124/243/362）；中間幀都顯示連貫的貓和毛線（512×512 15 s fastest 執行中的一個紅色塊，在全尺寸下是一個纏結的毛線球）；構圖如預期隨設定不同。音訊平均電平 -36 到 -64 dB，都不接近損壞音訊的電平（-24 到 -33 dB）；未試聽。

影片、results.csv/json 和一張聯絡表：`~/Movies/H3MacPi-grid/2026-10-02/`（不在倉庫中）。

**相同請求和 seed 給出不同影片——已修復 / 在受支援的 app 條件下驗證**（2026-10-04，`feature/projects`；256×256，1 s，3 步，int8 快取，standard，快速模式關）。在測試項目時，固定請求和 seed 大約每 7 次執行有 1 次輸出不同影片（約 30 dB PSNR，不同樣本）。日誌記錄的引擎引數相同。

未能解釋它的步驟：H3Engine 在生成的自釋放池內結束了事件流，因此一個批次可能在上一次執行的 Metal 拆除期間啟動下一次執行——已修復（流現在在池排空後結束），並且每次生成和快取構建現在都在一個程序級序列佇列上執行，但之後的 50 次執行檢查仍給出 6 個不同 seed（FL2VA 單次：10 次執行，10 個不同影片）。int8 快取預取順序正確（`h3_gpu_submit` 等待，然後在槽位複用前 join 讀取執行緒；部分讀取會迴圈）。

用 `H3_DEBUG_HASHES=1`（新增，預設關閉）定位：文字嵌入、條件影片/音訊、視覺輸出、初始噪聲、每個 Qwen 層的輸出、去噪後的 latent 以及交給寫入器的每個 RGB 塊的 FNV 雜湊。視覺輸出、條件和噪聲始終匹配；Qwen 文字嵌入不匹配，層內的逐 op 雜湊（每個 op 後 GPU 等待）顯示 `h3_gqa_causal_bf16` 對逐位元組相同的 Q/K/V 返回不同輸出。原因：缺少 `threadgroup_barrier`——所有執行緒從 `reductions[0]` 讀取最大值，然後複用 `reductions` 求和，中間沒有屏障，因此快速的執行緒 0 可能在較慢執行緒讀取之前用其部分和覆蓋最大值。更長的序列（FL2VA/Ref2VA 增加視覺 token）和 GPU 負載使其更可能發生。`h3_vae_encoder_group_norm_silu_f32` 有相同的均值/方差風險；兩者現在都有屏障，並且掃描每個 threadgroup 陣列查詢 "廣播讀取，然後無屏障寫入" 未發現其他。

修復後：FL2VA 單次 10/10 相同（原為 10/10 不同）；兩個雜湊 T2V 批次各 20 個 seed：去噪 latent 20/20 和編碼前 RGB 幀 20/20 相同。MP4 仍有 20 個 seed 中的 2 個在 57-58 dB PSNR 下不同——硬體 H.264 編碼器（AVFoundation/VideoToolbox）不是位可復現的；給它的幀是相同的。因此項目影片可以精確重新生成，直到那個不可見的編碼器差異。早先快速模式的跨程序小差異（61 dB，0.3.0 釋出檢查）符合相同的編碼器解釋。

修復後的生產條件檢查（2026-10-04/05，app 透過其 API 並設定 `H3_DEBUG_HASHES=1`，int8 注意力快取，20 步，複用 2，seed 7，每個在一個程序中執行五次）：C1 Ref2VA 使用一張 512×512 參考圖，512×512，5 s（每次執行 421-456 s）和 C2 T2V 512×512，15 s（每次執行 1959-2094 s）。兩者中，每個階段的雜湊在全部五次執行中都相同——文字嵌入、條件和視覺輸出（C1）、噪聲、去噪後的影片/音訊 latent 以及交給編碼器的 RGB 幀。（RGB 雜湊現在還覆蓋單塊解碼路徑，當沒有快取解碼器時 512×512 會走該路徑；此前它只在流式路徑中。）狀態：已修復。在 app 的受支援條件下（512×512，Ref2VA 5 s 和 T2V 15 s，20 步，複用 2，int8 快取），相同 seed 的五次生成逐位匹配，直到交給編碼器的 RGB 幀。768×768 不是 app 解析度，不在此檢查範圍內。

今後規則：可復現性以交給編碼器的 RGB 幀為準（`H3_DEBUG_HASHES=1` 下的 `h3: hash rgb video`，按順序對所有幀一個雜湊，因此流式和單塊解碼可比；它在 2026-10-04 取代了每塊的 `rgb chunk` 行；噪聲、文字條件化和去噪 latent 雜湊用於定位偏離），絕不以 MP4 自身的雜湊為準，那只是參考值。在 Metal shader 中，每個 `threadgroup` 陣列必須遵循 寫 → 屏障 → 讀 → 屏障 → 複用/寫；對一個槽位的 "廣播讀取"（`x = shared[0]`）之後任何執行緒再次寫入該陣列，中間都需要屏障。GPU 競態檢測器很少能發現這一點，因此它是任何使用 threadgroup 記憶體的 kernel 的審查項。

迴歸檢查（2026-10-04 新增，`65c8d90`）：

- `h3_determinism_tests`，`make test` 的一部分（約 4 s，無需權重）：因果 GQA 和 VAE 編碼器 GroupNorm kernel，各在固定隨機輸入上執行 50 次；每個輸出必須與第一次逐位相等。移除兩個屏障後，它在 5 次呼叫中 5 次失敗（GQA 50 次執行中 14-49 次不同，GroupNorm 在測試形狀下 50 次中 10-49 次不同；3x64x64 的 GroupNorm 形狀只有約 1/150 能捕獲，因此使用 512 個 16x16 平面）。
- `h3_repro_check`（需要權重；約 4 分鐘；`make h3_repro_check`）：Ref2VA 使用生成的 512x512 參考圖，512x512，25 幀（交付 39），8 步，複用 2，按 app 設定的 int8 快取，生成快取關閉，一個程序中 3 次執行。透過 `on_frame` 交付的每一幀（編碼器獲得的相同緩衝區）單獨雜湊；執行失敗、缺幀或幀數不足也判定失敗。修復 shader：3/3 相同。移除屏障：5/5 執行不同，從文字編碼器雜湊開始。執行可以覆蓋請求（`--run 'seed=8;cache=1'`），第 7 項用它做快取開/關比較。

仍需完成：對每個新增或更改的 kernel 執行上面的 threadgroup 審查規則（kernel 測試只覆蓋了被修復的兩個 kernel）。

Ref2VA int8 快取指紋警告（2026-10-05）。每次 Ref2VA 執行都會記錄
`~/models/cache/dit_int8_v2_ref2va.cache` 的模型指紋不匹配——包括上面那次生產檢查，
所以必須將其作為原因或混淆因素排除。指紋（`h3_weight_store_fingerprint`）雜湊的是
每個分片的*路徑*、大小和 mtime，而不是其內容。該快取的 kind 為 Ref2VA，其儲存的 id
`9893f6f715fe5803` 等於今天 Ref2VA 各分片（名稱、大小、mtime 精確到秒都相同）在它們
先前位置 `~/Library/Application Support/h3c-analysis/MiniMax-H3/Ref2VA/transformer`
下的指紋；模型資料夾於 2026-09-26 被移動到 `~/models`（FL2VA 快取於 2026-09-28 重建，
已經匹配）。內容檢查：從應用所載入的模型執行 `build_attention_cache`，透過 FIFO
流式送入 `cmp` 與舊檔案比較（沒有空間再放一份 19.3 GB 的副本）：只有 8 個 id 位元組
（偏移 28-35）不同，因此每個量化權重都相同，早先的 Ref2VA 結果使用的是正確的權重。
隨後該快取就地重建（載荷 SHA-256 前後均為 `8b3d8945...29a5b1`，id 現為
`20c5298b23bef972` = 當前指紋）；id 不是手工打補丁的。

此後的複查，`de4d6a5` 的乾淨構建（shader SHA-256
`3329182726ff...e234`，應用包的副本相同；H3MacPi
`26999aa176a9...8c86`；h3_repro_check `0e1bffd40a8c...998a`；ccv-mfa
`6a611be` 加上三處 `tools/ccv_eval` 補丁），使用
`H3_ATTENTION_CACHE_STRICT=1` 和 `H3_PROFILE=1`：沒有指紋警告；
每次執行都從 int8 快取讀取 90.1 GiB（"attention int8 stream"）；
兩個 kernel 的 `h3_determinism_tests` 50 次中 0 次不同；
`h3_repro_check` 3/3 一致；生成快取關閉 / conditioning miss /
conditioning hit 3/3 一致。RGB 影片雜湊 `fe287b88aebec03b`，與重建前相同。

已結案：這是基於路徑的指紋的誤報，不是權重不匹配；先前的可復現性檢查仍然成立。
操作規程：日常使用保留該警告；迴歸和釋出驗證使用
`H3_ATTENTION_CACHE_STRICT=1` 執行，這樣過期快取會中止執行。

後續（較小，未排期）：移動或複製模型資料夾會使每個 int8 快取的指紋失效，儘管權重
未變，而重建意味著每個快取 19.3 GB。首先去掉絕對路徑：透過模型 kind + 分片檔名
（相對）+ 大小 + mtime 來識別。每次載入都對約 65 GB 的分片做雜湊並不現實。
*已完成（2026-10-05）：* `h3_weight_store_fingerprint()` 現在雜湊每個分片的檔名
（不含目錄）、大小和 mtime，並用 `"h3fp-v2"` 標記 `model_id` 的第 8-15 位元組，
這樣新 id 永遠不會等於舊 id（舊 id 在第 8 位元組之後為零）；模型 kind 仍保留在頭部的
獨立 `model_kind` 欄位中，像以前一樣檢查。來自 `build_attention_cache` 的新快取會
獲得新 id。`attention_cache_validate()` 接受新 id 或舊的基於路徑的 id
（`h3_weight_store_fingerprint_legacy()`，針對正在載入的目錄計算），因此兩個現有
快取無需重建即可透過驗證；頭部格式和版本不變。STRICT 仍然拒絕其他任何情況。
檢查：`tests/test_h3.c` 的 `test_weight_fingerprint`（臨時目錄中的兩個假分片：
重新命名父資料夾後 id 保持不變，而舊 id 改變；mtime、大小或分片名改變則 id 改變）；
兩個真實快取在 `H3_ATTENTION_CACHE_STRICT=1 H3_PROFILE=1 h3_repro_check --runs 2`
下（Ref2VA 和 `--ref none`）：無警告，90.1 GiB int8 流，各次執行一致；在臨時
`HOME` 下對 T2V 快取頭做稀疏副本（不佔磁碟）：STRICT 下翻轉一個 id 位元組會被拒絕
（非 STRICT 下僅警告），而用 Python 獨立計算出的新 id 在 STRICT 下透過驗證。
Python 重新實現還復現了 `dit_int8_v2.cache` 在磁碟上的舊 id `28118324f70bb4ae`。
隨後使用來自 `7900c86` 的 `build_attention_cache` 就地重建了兩個快取
（所有者批准；未手工打補丁）。載荷 SHA-256（64 位元組頭部之後的位元組）不變：
FL2VA `a4f4697ef75b...dee2d84`，Ref2VA `8b3d8945b30d...3129a5b1`。磁碟上的 id
位元組，前 -> 後：FL2VA `28118324f70bb4ae` -> `ee60019d04e52c70` + 標記，Ref2VA
`72f9be238b29c520`（= 上面的 `20c5298b23bef972`，以 little-endian uint64 列印）->
`f96a035117b504d3` + 標記。用 `H3_ATTENTION_CACHE_STRICT=1
H3_PROFILE=1 h3_repro_check --runs 2` 複查：無警告，90.1 GiB int8 流，
各次執行一致，影片雜湊與重建前相同（Ref2VA
`d55429d37cc8455b`，T2V `05e986d2cf5a8673`）。對別處快取的舊 id 接受保持不變。
不保留 mtime 的副本（不帶 `-p` 的普通 `cp`）會按設計改變 id。

未完成（來自本 issue 的評審）：將快取路徑和 MLP 流式傳輸作為生成引數傳入，而不是
程序級 `setenv`；並將 ccv 的 attention 狀態按 GPU 上下文儲存，而不是單一的全域性
`g_state`——兩者目前安全僅僅因為生成是序列的。

早先的計劃（留作記錄）：(1) 已完成——當 `libccv.a` 變化時 Makefile 重新連結
`h3_generate_cli`；(2) 已完成——上面的重放；(3) 對 seed 7 已完成——在短片上以 20 步
直接對比——細節、前景網路、時間閃爍、圖案穩定性、肢體形狀、提示詞遵循度，基於影片
評判，而非 PSNR；(4) 如果幹淨，15 s、20 步（現有的 A / ccv_dense 20 步影片在相同
模型、取樣器和設定下是有效參考）。在應用採納之前，還必須從 H3MacPiSpike/Swift 應用執行
direct：先前的 Swift 執行時/ccv 問題是另一個未解釋的獨立問題。
*全部完成（2026-10-04）：* direct 路徑已作為應用的 opt-in 快速模式釋出，並可從
Swift 應用執行（見"應用中的 opt-in 快速模式"和上面的實測表格）。

臨時原始檔，**未提交**（僅存在於某個會話暫存目錄下——如需繼續請根據此描述重寫）：

- `flash_attn.metal` / `flash_test.m` —— v1，樸素標量 kernel。
- `flash_v2.metal` / `flash_test2.m` —— v2，基於 nax 的稠密 3-pass。
  `flash_v2.metal` 還為 QK^T 稀疏性增加了 `h3_block_means_bf16` /
  `h3_block_dot_means_bf16` / `h3_linear_bf16_nax_r128_masked` /
  `h3_softmax_rows_masked_bf16`，以及用於 PV 壓縮嘗試的 per-row_tile 和
  跨 row_tiles 批處理的 gather/transpose/matmul kernel 對。
- `flash_test3.m` —— v3，僅 QK^T 稀疏，正確批處理（1.19–1.26x 的數字）。
- `flash_test4.m` —— per-row_tile 的 PV 壓縮，無效的 per-head-sync
  對比，已被取代。
- `flash_test5.m` —— 同樣的 per-row_tile PV 壓縮，正確批處理——
  有效的"PV 稀疏性損失慘重"測量，0.66x。
- `flash_test6.m` —— PV 壓縮也跨 row_tiles 批處理——
  當前有效的"PV 稀疏性仍然損失，但沒那麼嚴重"測量，0.88x
  （稠密 48.6ms / 僅 QK 40.9ms（1.19x）/ QK+PV 55.4ms（0.88x），`kept_max`
  填充浪費 1.41x）。

### 備選選擇器：Veda

一旦存在塊稀疏 kernel，就可以接入。arXiv 2605.30325，程式碼
`veda-sparse/Miowtion`，HF
`Veda-Sparse/Minimax-H3-T2VA-Veda-8NFE-600Step-Preview`——token 被置換為
128-token 的 3D tile，一個 275M fp8 預測器按層/頭選擇前 10% 的 tile 對；
在 RTX 4090 上 5/10/14s 端到端為 1.57x/2.21x/2.76x。12 種固定幾何，
僅 CUDA FA4（CuTe）kernel，無 Metal 路徑。將 kernel 設計為接受塊列表，
以便 Sol-Attn（免訓練，任意模式）先行，Veda 以後可以加入；3D tile 置換值得
為 Sol-Attn 借用。

*2026-09-28 更新：* Miowtion 自己的 README 現在說 FL2VA 和 Ref2VA
檢查點都受支援——上面"僅 T2VA"的說法在撰寫時是準確的，但已過時。
僅 CUDA 的稀疏 kernel 仍然是這個 Mac 應用的阻礙，因此優先順序不變
（低於 Sol-Attn）。

## 6. 自適應 DiT 複用排程

*2026-09-28 在將 MotionCache/TeaCache 與此程式碼庫對照檢查後，從"移植
MotionCache/TeaCache"重新表述——見上面第 5 項下的外部評審說明。*

`core_reuse` 現有的*固定*排程（`h3_dit.c` 的 `h3_dit_reuse_schedule`）
在 `core_reuse=4` 時，20 步中已經只評估 DiT 主體 6 次
（步驟 0,4,8,12,16,19——透過直接呼叫該函式確認），比 MotionCache 自己報告的
"20→14 次呼叫，約 1.43x"估計降幅更大——因此，在已完成的基礎上移植
MotionCache 的具體快取值沒有意義。

仍可能有幫助的是：將*何時*重新評估變為自適應（幀間變化小 → 複用更久，
變化大 → 更早重算），而不是固定間隔，建立在 `core_reuse` 自己的
殘差複用/速度外推機制之上，而不是匯入 MotionCache 的快取。
`H3_REUSE_STEPS` 環境變數已存在，用於自定義固定排程。未開始。中等工作量。

## 7. 啟用應用自身已有的生成快取

*新條目，2026-09-28 透過外部評審發現，用 `grep` 驗證。*

`h3_cache_set_enabled`（`h3.h`/`h3.c`）在共享相同準備鍵（模型、解析度等）的
`h3_generate` 呼叫之間複用 DiT/影片解碼器/conditioning 狀態——
`ctx->cache_enabled` 預設為 0，並且在
`native/H3MacPi/Sources/H3Engine/H3Engine.swift` 或應用其餘部分中從未被設為 1，
因此這條已構建好的複用路徑目前完全未被使用。

將免費加速互動式工作流（調整提示詞/seed，在相同模型+解析度上再次生成），
獨立於 Sol-Attn 或這裡的任何其他條目。需要大小感知的資格/驅逐策略，而不是
"始終開啟"——24GB 的 Mac 不能把一切都常駐記憶體（與現有"resident"計算模式相同的
限制）。未開始。小到中等工作量——複用機制本身已經存在並可用；工作是決定驅逐策略。

**狀態：2026-10-04 部分採納——僅 conditioning。** `h3_cache_set_
targets(ctx, H3_CACHE_*)` 現在分別啟用三個保留部分
（`h3_cache_set_enabled(ctx, 1)` = 全部三個，和以前一樣）；H3MacPi 的引擎
僅開啟 `H3_CACHE_CONDITIONING`。每個部分保留一個條目，當下一個請求的鍵不同時
丟棄。

用 `h3_repro_check` 測量（M5，24 GB，int8 快取，reuse 2，seed 7，
單程序；"held"是兩次生成之間的程序佔用，"peak"是一次生成期間取樣的佔用）：

| 請求 | 快取 | 首次執行 | 僅改 seed 重跑 | held | peak |
|---|---|---|---|---|---|
| Ref2VA 512, 25 fr, 8 st | 關閉 | 78-80 s | 78-80 s | ~0.5 GiB | 6.0-7.4 GiB |
| | conditioning | 78 s | 63.5 s | +2.9 MB | 6.6 GiB |
| | + decoder | 78 s | 60.8 s | ~3.2 GiB | 4.6 GiB |
| | + DiT（全部） | 78-81 s | 52-54 s | ~4.7 GiB | 5.0 GiB；其他部分保持時 miss 為 8.0-9.1 GiB |
| T2V 512, 25 fr, 8 st | conditioning | 66 s | 58 s | +92 KB | 6.6 GiB（關閉：6.1） |
| Ref2VA 512, 5 s, 20 st | 關閉 | 400 s | 400-402 s | - | 6.0-6.5 GiB |
| | conditioning | 400 s | 388 s | +2.9 MB | 6.6 GiB |
| | 全部 | 400 s（peak 8.9） | 376 s | ~5.8 GiB | 6.3 GiB；提示詞變化時為 8.6 GiB |
| T2V 512, 5 s, 20 st | 全部 | 372 s（peak 9.1，關閉 6.2） | 353 s | ~5.7 GiB | 6.2 GiB |

命中時各部分節省的量：conditioning 跳過 tokenizer、參考
VAE 編碼器、Qwen vision 和文字編碼器（Ref2VA 約 14.5 s，T2V 約 8 s）；
DiT 跳過 AdaLN 預計算和核心載入（約 8.5 s）；解碼器
跳過其載入（約 3 s）。提示詞變化會使 conditioning 和 DiT
miss（DiT 鍵包含提示詞），因此只有解碼器命中（約 3-4 s）。
相同執行之間佔用峰值波動約 ±0.7 GiB；上面 DiT 和解碼器的
held/peak 增量大於此。

正確性（交給編碼器的 RGB 上每次比較都逐位相同）：關閉 vs 開啟（開啟將解碼
從整體式切換為流式）；seed 7 -> 8 -> 7，每個部分都命中；提示詞 A -> B -> A；
以及在快速模式開啟、denoise reuse 1、steps 6、45 層、T2V、256x256 之後，
快取結果等於一次全新的關閉快取執行，並且回到第一個請求時復現了它。
快速模式和 denoise reuse 不在 DiT 鍵中，但它們每次執行都應用於複用的 DiT，
所以這是正確的。

未採納：DiT 和解碼器。它們在 400 s 的生成中增加約 13 s，但在兩次生成之間
保持約 5.8 GiB，並將首次/提示詞變化的峰值提高約 2.5-2.9 GiB，在這臺 24 GB 的
Mac 上，這就是更長的片段能否乾淨執行與發生交換的區別。在以任何形式啟用 DiT
之前，其鍵還必須覆蓋 int8 attention-cache 檔案和
`H3_INT8_STREAM_MLP`（在準備時從環境讀取，因此應用的
attentionCache <-> resident 切換今天會複用陳舊的 DiT），
以及 LoRA 檔案內容（現在鍵中只有路徑和強度）。未測量：開啟快取的
15 s 片段，以及參考影片/音訊輸入。

在打包應用中（T2V，512x512，1 s，8 步，一個包含 seed
7 和 8 的 2 項批處理進入項目）：第 1 項記錄 conditioning miss，耗時 66.5 s，
第 2 項命中，57.8 s——與上面的 CLI 測量相同。批處理
（seed 從固定 seed 遞增）和僅改 seed 的重跑可免費獲得此收益。

**Token refiner 輸出和 AdaLN 排程，用於批處理（2026-10-05）。** 另外兩個
只保留與 seed 無關的準備內容、而非 DiT 的目標：
`H3_CACHE_REFINED_TEXT`（token refiner 的 BF16 輸出加上其輸入嵌入的副本：
Ref2VA 測試提示詞為 5.5 MiB，T2V 為 0.2 MiB；鍵：
模型、精確輸入嵌入、行數、每個 LoRA 的路徑/強度/檔案
大小+mtime——LoRA 舍入按塊播種，而非按生成
seed）和 `H3_CACHE_ADALN`（未剪枝的 AdaLN 排程，宿主 BF16：6 / 8 / 20 步時為
111 / 148 / 370 MiB；鍵：模型、精確 sigma 排程、存在哪些
condition——不是提示詞、seed 或 LoRA，因為 `adaln_proj`
沒有 LoRA 補丁）。兩者都上傳到每個新 DiT 自己的 GPU
上下文；層剪枝在上傳的副本上執行。噪聲、condition
增強和所有步驟狀態仍然每次執行生成。H3MacPi 始終保留
refiner 輸出（連同 conditioning），AdaLN 排程僅
從批處理的第一項到最後一項保留。

正確性（`h3_repro_check`，現在還透過 `h3: hash audio waveform` 比較解碼後的音訊 PCM，
`H3_ATTENTION_CACHE_STRICT=1`）：快取關閉 vs
開啟，seed 7 -> 8 -> 7，以及在提示詞變化後（refiner 重算，AdaLN
複用）、步數變化（AdaLN 重算，refiner 複用）、45 層
（剪枝複用的排程）、T2V 再返回之後——每個快取結果在 RGB 和音訊上都等於
一次全新的關閉快取執行。

時間：兩個階段每項花費 0.7 s（refine text）+ 7.8-8.4 s（預計算
AdaLN，讀取約 25 GB 的 `adaln_proj` 權重）；命中時兩者都降到約 0.1 s。
短 Ref2VA（512，25 幀，8 步）：批處理項僅用 conditioning
為 63.5 s -> 55.7-56.6 s。Ref2VA 512，5 s，20 步，單程序：
僅 conditioning 項 391.8 s vs 全部命中 390.7 s——準備階段節省的 8.5 s
被 denoise 迴圈在會話中向上漂移所掩蓋
（341 -> 343 -> 346 -> 351 -> 348 s，最後一次關閉快取），所以在這個
長度上增益約 2%，在執行間噪聲範圍內。在應用中（相同
請求，`count` 3）：每項 404.2 / 384.2 / 385.5 s。

---

## 8. 自定義尺寸——在 0.4.1 中完成（未採納 X2 VAE）

在 v0.4.1 中釋出：每種形狀在 Small/Medium/Large 下的預設，每個可選在宿主上
放大 2 倍，以及高階設定中的自定義成品尺寸，附帶時間估計。X2 VAE 經過評估後
放棄。以下是測量結果和兩者背後的決定。

### 已釋出內容

| 形狀 | Small | Medium | Large |
|---|---|---|---|
| 方形 | 256 | 512 | 768 |
| 橫向 | 448x256 | 672x384 | 960x544 |
| 縱向 | 256x448 | 384x672 | 544x960 |

- 任何預設的 **2x 放大**（最高 1536x1536 和 1920x1088/1088x1920）
  按解碼塊使用 `h3_resize_rgb24_high_quality`（Accelerate `vImageScale_ARGB8888`，
  高質量重取樣，Lanczos 級）。5 s 片段約花費
  ~0.1 s；1 s、20 步在 1920x1088 下耗時 204.8 s，而
  960x544 不用它時為 206.6 s。無需許可證或署名
  （系統框架）。
- **引擎限制**：768*1344 像素上限現在適用於
  DiT 執行的畫布（設定時的渲染畫布）；放大後的輸出可能達到
  其 4 倍。超過 H.264 level 4.1 的 8192 宏塊（1536x1536）的輸出會讓
  編碼器自行選擇 level（此處為 5.0）。
- **自定義尺寸**：寬度/高度是*成品*尺寸（32 的倍數，
  使用 2x 放大時為 64，此時以一半生成）。生成的畫布
  必須保持在 600,000 像素以內且每邊 256-1344；超過時，
  高階設定顯示錯誤並阻止生成。
- **估計**：高階設定顯示由進度估計器根據這臺 Mac 的過往執行
  （TimingCalibration）預測的整次生成，
  超過一小時會標記。
- **小尺寸保留已釋出的 RoPE**：`h3.c` 僅在 256x256 應用的
  半尺度空間 RoPE，在 448x256 和 256x448 上做了嘗試
  （臨時 `H3_EXP_ROPE_SCALE`，未提交；T2V，39 幀，20 步，
  seed 7；貓、夜市、雪山；2026-10-07，
  `~/Movies/H3MacPi-grid/2026-10-07-small/`）。兩種設定都沒有破壞
  一幀，但 0.5 讓每個場景的構圖更廣——主體更小、遠景細節更多，
  市場上的女人在邊緣從背後看到，而不是朝鏡頭走來——這對小畫布更不利。
  每個影片比較了兩幀；這是構圖差異，不是可測量的質量
  優劣，因此保持預設。
- **幀網格**：影片 VAE 將 17 幀打包為 5 個 latent 幀，因此
  長度向上吸附到 5 + 17k 幀（`h3_align_frame_count`）。應用的
  "1 s"（24 幀）實際執行 39 幀 = 1.63 s，"5 s" 124 幀 = 5.17 s；
  下面的 "1 s" 行就是這 39 幀。

### X2 VAE——已評估，未採納

社群 MiniMax-H3-X2-Detail-VAE（MiniMax H3 Community License）：一個
微調的解碼器，其 `proj_out` 每像素輸出 12 個打包通道
（PixelShuffle x2），而不是已釋出的 3072x2048 `proj_out`；只有
`decoder.norm_out` 和 `proj_out` 不同，36 個 transformer 塊
相同。一個可工作的原型（打包通道 = c*4 + 2i + j，按
顏色通道統計，縮放瓦片/拼接）將 960x544 解碼到 1920x1088，
額外解碼時間約 5%（5 s 片段約 4.6 s，而 vImage 約 0.1 s）。
它測得的高頻能量約為 Lanczos 放大的 5 倍，但也有
更強的 32-px 網格（其作者記錄了這一點；他們還報告
真實細節恢復失敗），並且在 20 步的三個場景上並排對比，
使用者沒有看到與 Lanczos 的可見差異。放棄：對
許可證條款、權重下載（5.2 GB）和解碼器修改沒有收益。

### 測量

960x544（32 的倍數，522k 像素，在 768x1344 限制內；每個 latent 幀
510 個 DiT token，而 512x512 為 256），M5 24 GB，`h3_repro_check`
（T2V，int8 快取，seed 7）：

| 執行 | 每個評估步 | 影片 VAE | 峰值佔用 | 總計 |
|---|---|---|---|---|
| 512x512, 1 s, 2 步, reuse 1 | 6.7 s | 13.3 s | 6.2 GiB | 44.6 s |
| 960x544, 1 s, 2 步, reuse 1 | 14.9 s | 26.4 s | 7.2 GiB | 73.9 s |
| 512x512, 5 s, 2 步, reuse 1 | 27.2 s | 38.4 s | 6.5 GiB | 110.7 s |
| 960x544, 5 s, 2 步, reuse 1 | 79.9 s | 84.1 s | 7.1 GiB | 262.1 s |
| 960x544, 5 s, 20 步, reuse 2 | (denoise 822 s) | 83 s | 6.3 GiB | 15:23 |
| 960x544, 10 s, 20 步, reuse 2 | (denoise 2664 s) | 163 s | 7.0 GiB | 47:26 |
| 960x544, 15 s, 20 步, reuse 2 | (denoise 5822 s) | 241 s | 9.7 GiB | 1:41:23 |

所有這些執行中 Swap 保持在 1100 MiB（最低空閒記憶體 32%），因此
960x544 可支援到 15 s；denoise 在 2x / 3x 長度下增長 3.2x / 7.1x，
解碼約線性。早先"768x768 15 s 大量交換"的數字（Stage 7）來自 ccv 評估中的
較舊構建，誇大了這裡的風險。三個影片的中間幀看起來都
正常（每個檢查一幀；`~/Movies/H3MacPi-grid/2026-10-05-960x544/`）。
`h3_repro_check` 為這些執行增加了 `width`/`height` 鍵和 `H3_REPRO_KEEP_DIR`
（保留每次執行的影片）。

768x768 vs 960x544，在應用的標準設定下（T2V，1 s = 請求 25 幀 / 輸出 39 幀，
20 步，reuse 2，50 層，int8 快取，
`H3_ATTENTION_CACHE_STRICT=1`，seed 7，單程序，2026-10-06）：

| 尺寸 | 每個 latent 幀的 token | denoise | 影片 VAE | 總計 | 峰值佔用 |
|---|---|---|---|---|---|
| 512x512 | 256 | 76.6 s | 13.5 s | 107.4 s | 6.78 GiB |
| 960x544 | 510 | 162.9 s | 26.4 s | 206.6 s | 7.16 GiB |
| 768x768 | 576 | 188.2 s | 28.7 s | 234.3 s | 6.80 GiB |

768x768 的 token 比 960x544 多 13%，denoise 耗時是 1.16 倍
（總計 1.13 倍）——大致是 token 比例，遠低於 attention 的
二次方 1.27x。512x512 到 768x768 是 2.25 倍的 token，denoise 為 2.46 倍。
在這些尺寸下，時間接近 token 的線性，因此
自定義尺寸估計可以按 token 縮放；峰值記憶體幾乎不變。

## 較低優先順序，已記錄但未計劃

MATLOWAI 的融合模型將 Ref2VA 近似為 FL2VA + rank-1024 SVD 增量，使
一個約 21 GB 的模型/快取服務兩種模式（磁碟收益，不是速度）。
FastVideo-FastH3-8-Step-V2 是一個完整的 diffusers 佈局檢查點（扁平，不是
FL2VA/Ref2VA 子目錄）——在 Model Manager 能註冊它之前需要載入器檢查。

## 方法說明

每種近似技術都需要先做固定 seed 的質量比較：
H3MacPiSpike CLI 的 `H3SPIKE_DUMP=<path>` 會寫出原始 RGB24 幀，用於 PSNR
檢查。
