# HyperFlow H3 Flash（13.7B、4/6/8 步）支援 — 計劃

[English](HYPERFLOW_PLAN.md) | 簡體中文 | [繁體中文](HYPERFLOW_PLAN.zh-HK.md)

2026-11-08 編寫（基準提交 main ba59ec7）。本計劃讓 H3MacPi 的 C/Metal 引擎能夠生成 HyperFlow H3 Flash（Video Rebirth 出品的 MiniMax-H3 派生 Transformer）的 **GGUF 版**。不使用 Python。

- 模型：https://huggingface.co/VideoRebirthAI/hyperflow-h3-flash （`fl2va_gguf/`、`ref2va_gguf/`）
- 程式碼：https://github.com/Video-Rebirth/hyperflow-h3-flash （Apache-2.0。`integrations/stable-diffusion.cpp/hyperflow-two-time.patch` 為 MIT，ComfyUI 節點 `Video-Rebirth/ComfyUI-HyperFlow-Flash` 為 GPL-3.0）
- 權重許可：MiniMax H3 Community License Agreement 的派生物（地域限制、“MiniMax H3”標識、明示 AI 生成，均與原模型相同）

## 1. 目的與預期

- HyperFlow 將 MiniMax-H3 的 Transformer 壓縮到 13.7B（fl2va）/ 13.9B（ref2va），無需 CFG，以 4/6/8 步輸出影片＋音訊。文字編碼器與影片、音訊 VAE 使用與原 H3 相同的檔案。
- H3MacPi 已有 Turbo（4 步 LoRA）和 DMAD。**在 M5 上速度優勢較小**：注意力計算仍是隱藏維度 5376、56 頭，在 1344×768 下注意力佔計算的大部分。按每步為原 H3 的 8~9 成估算，6 步比 Turbo 的 4 步慢，4 步只快 1~2 成。
- 預期有兩個優點。
  1. **M1~M4 的 SSD 流式載入**：每步讀取量約為一半（Transformer Q4_K_M 9.05 GB 對約 17 GB）。
  2. **少步數下的質量**（蒸餾模型對 Turbo LoRA。測過之前未知）。
- M5 的常駐記憶體預計約 15 GiB，相對現在的 int8 常駐（約 18 GiB）差別不大。
- 是否採用由第 5 階段的實測決定。若質量不能與 Turbo/DMAD/標準 20 步相當，則停留在“試驗性”或不採用，結果留在本檔案的附錄中。

## 2. 已確認的事實

### 2.1 HyperFlow 的 GGUF（實物頭部，2026-11-08，Q4_K_M）

fl2va `minimax_h3_fl2va_hyperflow_flash_14b-Q4_K_M.gguf`（9.05 GB，647 個張量），ref2va 同為 `ref2va`（9.22 GB，683 個張量）。兩者均為 GGUF v3，**後設資料為 0 條**（無 `general.architecture`，alignment 預設 32）。

- **張量名採用 ComfyUI 的 MiniMax-H3 佈局**（`blocks.N.attn.*`、`blocks.N.mlp.*`，無字首）。dense 塊使用融合的 `attn.qkv_proj.weight` [21504, 5376]、`attn.out_proj.weight`、`mlp.fc1.weight` [28672, 5376]、`mlp.fc2.weight`（Q4_K 或 Q6_K）。
- **被刪除的塊已壓實並重新編號。** fl2va 為 `blocks.0`~`blocks.46` 共 47 個（按 config 去掉 6、21、22 後的順序），ref2va 為 `blocks.0`~`blocks.48` 共 49 個。缺號只在末尾（47~49 / 49），中間沒有空洞。
- **低秩層**：`blocks.N.attn.{q,k,v}_proj.{down,up}.weight`、`attn.out_proj.{down,up}.weight`、`mlp.fc{1,2}.{down,up}.weight`。`down` 為 [rank, in]，`up` 為 [out, rank]，無 bias，`y = up(down(x))`。**秩被補齊到 256 的倍數，全部按 Q4_K/Q6_K 量化**（與 K 量化的 256 塊對齊）。Q、K、V 各自獨立，秩也各自獨立（例：fl2va block 1 為 q 768 / k 768 / v 1024 / out 1792 / fc1 1792 / fc2 2560，最小 256，最大 3328）。
  - fl2va 的低秩塊（GGUF 編號）：1、2（fc2 為 dense）、4、6~17、19、20，以及 46 的 fc2。其餘 29 塊為 dense。
  - ref2va：大致為 1、4~8、10~18、20~23 為低秩（在頭部前 32 MB 可確認的範圍。實現時列出全部）。
- **時間條件**：`time_embedder.proj_in` [5376, 256] + bias、`proj_out` [**16**, 5376] + bias、`endpoint_time_embedder.*` 同形，全部 F32。`blocks.N.adaln_proj.linear.weight` 為 **[96768, 16]** BF16 + bias [96768]，`final_layer.adaln_proj.linear.weight` 為 [10752, 16]。沒有曲線表 `adaln_t_table`。`hyperflow_gate` F32[1] = **0.25**。
- `hyperflow_sigmas` F32[7] = 1, 0.982655942, 0.914642572, 0.674755692, 0.385223746, 0.159055322, 0（6 步的影片側，應用 shift 12 後）。
- 其餘與原 H3 相同：`video_patch_proj`、`audio_patch_proj`、`condition_proj`、`token_refiner.blocks.{0,1}`（融合 QKV、Q4_K/Q6_K）、`final_layer.{video_out,audio_out,norm}`、`rope.inv_freq`。

### 2.2 HyperFlow 的演算法（閱讀公開程式碼 transformer.py / schedule.py / sd.cpp 補丁 / ComfyUI 節點）

- 2 時刻條件：每個 token 有 (t, r)。`temb = E_t(t) + gate × (E_r(r) − E_t(t))`（gate 0.25）。t = 1 − σ_i，r = 1 − σ_{i+1}（該步的到達時刻）。最後一步 r = 1。條件 token（關鍵幀、參考圖像/影片/音訊）為 r = t。文字行使用影片的 (t, r)。
- 影片與音訊在同一基準網格上使用不同 shift（影片 12、音訊 3）：`σ' = shift·s / (1 + (shift−1)·s)`。基準網格為 4：(1, .681872, .205019, .036496, 0)，6：(1, .825217, .471725, .147401, .049626, .015517, 0)，8：(1, .931506, .839236, .703462, .5, .296538, .160764, .068494, 0)。其他步數拒絕。CFG = 1，Euler。第一步影片和音訊都是 t = 0，但 r 不同。
- AdaLN 投影前是否插 SiLU，從公開程式碼無法確定（直接呼叫基本模型的 `adaln_proj`）。**由第 0 階段的參考轉儲確定。**
- INT8 convrot 版（safetensors，帶 Hadamard 旋轉的 W8A8）不在 GGUF 中。不在範圍內。

### 2.3 H3MacPi 側（main ba59ec7）

- 取樣器：無 CFG、Euler（`h3_host.c:706`，GPU `h3_euler_bf16`），影片與音訊在同一步使用不同的 Δσ。與 HyperFlow 的更新規則相同，**取樣器主體無需修改**。
- 排程：`h3_serving_schedule_build_shifted(evaluations, audio_shift)`（`h3_host.c:184`）對等間隔基準網格乘 shift 12/3。`params->video_sigmas` 只覆蓋影片（`h3.c:2967`）。
- AdaLN：`prepare_rows`（`h3_dit_schedule.c:81`）只按 t 分配行，影片與音訊的 t 相等時共用 1 行。`time_embeddings`（`:173`）為 proj_in → SiLU → proj_out → SiLU，輸出寬度固定為 `H3_DIT_TIME_DIM` 2688。曲線形式的 `curve_projection`（`:397`）以 F32 計算任意係數 [rows, rank] × [out, rank]ᵀ + b。**可直接用於 HyperFlow 的 rank 16 投影。**
- 塊：`h3_dit_block`（`h3_dit.c:38`）包含融合 QKV [INNER×3, HIDDEN]（每個頭 [q;k;v]）、out、fc1、fc2 及 int8 版。`run_block`（`:3090`）。int8 QKV 路徑將 query/key/value 輸出到單獨緩衝區。token 精煉器 `run_refiner_block`（`:1301`）是非融合的直白序列，可作為低秩版的雛形。
- 載入：常駐 `load_block`（`:673`）、SSD 流式載入 `prepare_stream_layer`（`:829`，固定 4 個矩陣，2 組槽位，staging 為第一個塊的大小）、注意力快取（固定 50 條記錄）。`h3_gpu_tensor_read_file_mode`（`h3_gpu.m:870`）要求元素數完全一致。權重儲存的 `qkv_split` 判定（`h3_weights.c:140`）由“GGUF 中有 `video_patch_proj.weight`”觸發，因此 HyperFlow 的融合 QKV 也按同樣方式處理。
- 跳過塊：`block_active[50]`、`configure_active_blocks`（`:1719`）、`configure_gate_ranked_blocks`（`:1743`，物件為 2~48，排程中的塊缺失時提前返回）。排程、注意力快取、LoRA 表都以全部 50 塊為前提。
- 矩陣乘：`h3_gpu_linear_bf16` 使用 MPSGraph（rows≥32, in≥256, out≥256）、16×16 標量核心（任意形狀）、M5 tensor-op 核心（in%32, out%64。預設僅 qkv/attn 形狀，透過 `h3_gpu_set_nax_linear_generic` 泛化）。int8 線性要求 in/out 為 128 的倍數。**由於秩是 256 的倍數，滿足所有路徑的條件。**
- LoRA 是給 dense 權重加差分的方式（`h3_lora.c:811`）。不能用於低秩層。Turbo/DMAD/使用者的 LoRA 不能用於 HyperFlow。
- 應用：模型是資料夾（`FL2VA/transformer/model.gguf`，可選 `Ref2VA/`）。`h3_gguf_inspect`（`h3_gguf.c:438`）以 `video_patch_proj.weight` 判定 DiT，`dense_adaln` 以 `blocks.0.adaln_proj.linear.weight` 的 shape[1]==2688 判定。Ref2VA 以檔名中的 `ref2v` 判定。`h3_params` 沒有模型標識、CFG 項。`SpeedMode {quality, fast, fastest}`、`ComputeMode {attentionCache, resident, ssdStreaming}`。記錄 `ProjectDraft` 沒有模型標識。常駐記憶體的估算為常數（`h3.c:2061`）。
- 參考環境：CUDA 機器（RTX PRO 4000，用於 LTX 評估）無法透過 SSH 訪問，由使用者帶入指令碼執行，結果經 NAS 返回。

## 3. 設計

### 3.1 方針
- **將 HyperFlow 作為“模型的性質”處理，而不是速度預設。** 在權重儲存的檢測中置 `hyperflow`，只有此時才啟用 (a) 2 時刻 AdaLN、(b) 固定網格排程、(c) 低秩支援與 47/49 塊載入器、(d) 拒絕不支援的功能。通常 H3 的路徑保持逐位一致（由現有測試鎖定）。
- 使用現有部件：取樣器、`curve_projection`、`block_active`、`run_refiner_block` 式的非融合序列、`h3_gpu_linear_bf16`、`h3_gguf_inspect`、`LoRAProvenance` 的出處顯示型別。
- 順序為 **常駐（M5）→ SSD 流式載入（M1~M4）**。注意力快取、LoRA、重新加噪、denoise/core reuse、token reduction、層數削減在 HyperFlow 中無效（帶理由報錯）。

### 3.2 檢測與引數（h3_weights.c / h3_gguf.c / h3.c / h3.h / h3_dit.c）
- `h3_hyperflow_info`（新）：`two_time`（存在 `endpoint_time_embedder.proj_in.weight`）、`gate`（`hyperflow_gate`）、`time_dim`（`time_embedder.proj_out.weight` 的 shape[0]）、`block_count`（連續存在的 `blocks.N.norm1.weight` 數量：47 / 49）、每塊的 dense/低秩及各秩（`down` 的 shape[0]）、`model_sigmas`。在 `h3_gguf_inspect` 中也加上 `hyperflow`、`time_dim`、`block_count`，供應用的匯入判定使用。
- 混合形式（僅 q 為低秩等）、同時存在融合 `qkv_proj` 與分離 `q_proj` 的形式、秩不是 256 的倍數的形式，均以明確錯誤拒絕（實物中不存在）。
- 不給 `h3_params` 加新項。HyperFlow 時，在驗證中拒絕 `steps ∉ {4, 6, 8}`、`loras`、`sampler=RENOISE`、`denoise_reuse>1`、`core_reuse>1`、`token_reduction`、`dit_layers` 的修改、`video_sigmas`，並在 `h3_model_info` 中輸出模型種類（`hyperflow`、`hyperflow_steps`）。允許 `forced_audio_clean`（口型同步、續寫生成），音訊行為 t = r = 1。
- 在 `h3_dit_prep` 與 prepared-DiT 的鍵中包含 `hyperflow`。

### 3.3 排程（h3_host.c / h3.c）
- `h3_hyperflow_schedule(steps, h3_sigma_schedule *out)`（新）：在基準網格常數表上應用影片 shift 12、音訊 shift 3。在 `h3.c:2961` 處，HyperFlow 時使用它。GGUF 的 `hyperflow_sigmas` 在 6 步時進行核對，偏差達到 1e-5 以上則警告。
- 測試：將 3 個網格 shift 後的值與官方 README 的 `--sigmas` 值按 1e-6 核對（6：1, .982655942, .914642572, .674755692, .385223746, .159055322, 0。已確認與實物的 `hyperflow_sigmas` 一致）。

### 3.4 2 時刻 AdaLN（h3_dit_schedule.c/.h）
- `h3_dit_schedule_precompute_two_time(weights, gpu, sigmas, visual_condition, audio_condition, gate, block_count, …)`（新）。
  - 將行的同一性改為 **(t, r)**。影片 i：(1−σv_i, 1−σv_{i+1})，音訊 i：(1−σa_i, 1−σa_{i+1})，視覺條件行 (0.999, 0.999)，音訊條件行 (1, 1)。將 `prepare_rows` 泛化為 (t, r) 對應，並保持通常路徑（r = t）與現在相同的行分配（`test_real_dit_schedule` 的 40 行配置）。條件行的別名化僅在 (t, r) 一致時進行。
  - 將 `time_embeddings` 泛化為接受字首與輸出寬度引數，以 F32 計算 E_t(t)、E_r(r) → 混合 → （SiLU：由第 0 階段確定）→ 透過 `curve_projection` 乘以 [96768, 16] 與 bias（F32 計算，BF16 儲存）。最終層同樣。
  - 塊數為 `block_count`。`h3_dit_schedule_gate_score`、`configure_gate_ranked_blocks`、`h3_dit_schedule_prune` 以 `block_count` 為上限。
- 行對映、最終層對映、消費側（`run_block`）不變。

### 3.5 塊的載入與執行（h3_dit.c / h3_gpu.m / h3_shaders.metal）
- 為 `h3_dit_block` 增加低秩用可選欄位：`qkv_down`（將 q/k/v 的 `down` 縱向堆疊的 [rq+rk+rv, HIDDEN]）、`q_up/k_up/v_up` [INNER, r]、`out_down/out_up`、`fc1_down/fc1_up`、`fc2_down/fc2_up`、各秩。為 NULL 時使用 dense（當前路徑）。
- 塊數 47/49：在 `configure_active_blocks` 之前反映 `block_count`，之後所有路徑（載入、流式、預取、排序）都以 `block_count` 為上限。`H3_DIT_BLOCKS` 50 仍為陣列上限。
- `run_block` 的低秩分支（以 `run_refiner_block` 的序列為範本）：
  1. `linear_bf16(lr_tmp, mod_attention, qkv_down, rows, HIDDEN, rq+rk+rv)`
  2. `linear_bf16(query, lr_tmp 的 q 部分, q_up)`，k、v 同樣（與其取列範圍，不如將 `down` 分 3 次輸出到 `lr_tmp_q/k/v` 更簡單）
  3. **新核心** `h3_gpu_qk_norm_rope_split_bf16(query, key, q_norm, k_norm, rope_cos, rope_sin, rows, HEADS, HEAD_DIM, ROPE_HALF)`（將現有 `grouped_qkv_rope` 的同一公式應用到分離緩衝區，以與 int8 路徑相同的形式傳給 SDPA）
  4. 現有 SDPA（query/key/value 版）→ out：`linear_bf16(lr_tmp, attention, out_down)` → `linear_bf16(attention_output, lr_tmp, out_up)`
  5. gate/norm2/AdaLN 沿用現有 → fc1：down → up 寫入 `fc1` 緩衝區 [seq, FFN×2] → `swiglu_bf16` → fc2：down → up。HyperFlow 中始終分配非融合 MLP 用的 `fc1` 緩衝區。
  - 工作緩衝區 `lr_tmp`：seq × 最大秩（BF16）。
  - 矩陣乘使用 `h3_gpu_linear_bf16`（秩 ≥ 256，因此至少走 MPSGraph）。第 2 階段測量後決定是否對低秩形狀啟用 tensor-op 泛化路徑。
- dense 塊與現在相同（M5 上為 int8 量化、融合 MLP，流式時為 BF16）。
- 在 HyperFlow 中不建立、不使用注意力快取。拒絕 LoRA。

### 3.6 SSD 流式載入（h3_dit.c，第 3 階段）
- 將 `h3_dit_stream_layer` 的 sources 改為可變長（最大 12），每個 source 帶有 field 種類與秩。
- 槽位除 dense 4 個外，還持有為低秩**按模型內最大秩分配**的 down/up 張量。載入從元素數“完全一致”放寬為“前 n 個元素”（給 `h3_gpu_tensor_stream_file_*` 增加長度引數。dense 路徑仍要求一致）。staging 按各 field 的模型內最大位元組數分配（Q4_K/Q6_K 混用，按第一個塊的大小不夠）。
- `expand_streamed` 使用現有的 `h3_gpu_dequantize`。預取、槽位交替沿用現有流程。

### 3.7 應用（Swift，第 4 階段）
- 匯入：在 `HFRepoProbe` 的已知倉庫中加入 `VideoRebirthAI/hyperflow-h3-flash`（`fl2va_gguf/`、`ref2va_gguf/`）。以 `h3_gguf_inspect` 的 `hyperflow` 判定，在 `ModelImportManifest` 中記錄 `family: "hyperflow"`、`steps: [4, 6, 8]`、`defaultSteps: 6`。Ref2VA 判定用現有的 `ref2v` 名稱規則即可。從基本模型（`ImportBase`）複製 tokenizer/VAE/config 與現在相同。
- 生成 UI：模型為 HyperFlow 時，步數為 4/6/8 三選一（預設 6），禁用速度預設、LoRA、重新加噪、denoise reuse、層數並顯示理由。API 只有 `steps`。
- 記錄：在 `ProjectDraft`/`ResolvedResult`/XMP 中增加可選項目 `modelFamily`（"hyperflow"）。未指定時與以往相同。也包含在進度的校準鍵中。
- 顯示：在 Model Manager 的詳情中顯示“HyperFlow H3 Flash（13.7B、4/6/8 步）”及出處、許可。在 `ModelLicenseNotice` 中加 1 行。
- 記憶體估算：從塊構成（dense/低秩、秩）計算 `dit_resident_bytes`（係數在第 2 階段實測後設定）。
- API：在 `GET /api/models/detail` 中返回 family 與允許的步數，在 `POST /api/generate` 的 `steps` 驗證中反映 family。
- 檔案：GGUF.ja/.md（新章節“HyperFlow H3 Flash”）、README、TECHNICAL、API、THIRD_PARTY_NOTICES（模型出處）、站點 gguf.html/guide.html（日英，錨點相同）。

## 4. 階段與完成條件（分支各自從 main 拉出，ff-merge，刪除）

| # | 分支 | 工作 | 完成條件 |
|---|---|---|---|
| 0 | （僅調查） | 確保磁碟空間（將不需要的檔案移到 Google Drive 等。移動、刪除由使用者選擇後執行）。獲取 GGUF（fl2va，必要時 ref2va）。製作**參考轉儲套件**：在 CUDA 機器上以“工具”方式執行 ComfyUI + ComfyUI-GGUF + HyperFlow 節點，使用相同 GGUF、相同輸入，將小配置（256×256 級、5 幀、6 步）第 0 步的各塊輸出與最終速度、所有步的潛在、temb（SiLU 前後）以 F32 儲存的指令碼與 README。由使用者在 CUDA 機器上執行並經 NAS 返回。清單（提交、GGUF SHA-256、輸入、容差） | 確定 SiLU 的有無，fixture 齊備 |
| 1 | `hyperflow-schedule` | 3.2 的檢測、3.3 的網格、3.4 的 2 時刻 AdaLN、引數驗證、`h3_gguf_inspect` 擴充套件。`tests/test_hyperflow.c`（無權重：網格、(t, r) 行分配與去重、混合式、通常路徑行配置不變）。有 fixture 時比較 temb 與 AdaLN 行 | `make test` 透過，`test_real_dit_schedule` 行配置不變，fixture 的 temb/AdaLN 行在 BF16 舍入以內一致 |
| 2 | `hyperflow-blocks` | 3.5 的載入器與低秩執行、新核心、47/49 塊、用 `h3_generate_cli` 生成。與 fixture 的塊輸出、最終速度比較（以現有 MLX 一致性閾值 rel 2.5% 起）。在 M5 上測 512×512、3 秒與 672×384、5 秒的時間、峰值記憶體（int8 常駐） | fixture 一致、通常 H3 生成輸出在改動前後逐位一致、HyperFlow 的 6 步生成在 M5 上跑完 |
| 3 | `hyperflow-streaming` | 3.6。在 M5 上強制非 TensorOps（2026-11-02 的方法）測 M1~M4 相當的動作與記憶體 | 流式與常駐輸出相同（逐位一致或 BF16 舍入以內），每步讀取量約一半 |
| 4 | `hyperflow-app` | 3.7（匯入、UI、記錄、API、檔案、日英）。`check_localizations.sh` | 從嚮導匯入 fl2va GGUF，以 6 步生成，記錄中保留 family。ref2va 同樣流程 |
| 5 | （僅測量） | 相同提示詞、seed 下 HyperFlow 4/6/8 對 Turbo 4、DMAD、標準 20：時間、峰值記憶體、質量（現有 eval kit）。M5 與非 TensorOps 強制兩種 | 若有 1 個以上配置在質量上與 Turbo 相當或更好，則作為“試驗性”採用；否則將結果留在附錄並停止 |

## 5. 驗證
- `make test`（含新測試）。有權重與 fixture 時的比較用 `H3_HYPERFLOW_STRICT=1` 將 skip 視為失敗。
- 迴歸：通常 H3 的生成（672×384、3 秒、固定 seed）與 `test_real_dit_schedule` 在改動前後逐位一致。
- 實機：將第 2、3、5 階段的測量表（時間、峰值 footprint、質量）留在附錄。合蓋時間用 pmset 排除。
- 應用：匯入 → 生成 → 重新讀取記錄 → API 的 `steps` 拒絕。

## 6. 風險、未確認
- ~~AdaLN 投影前是否有 SiLU~~ → 由 2026-11-09 的參考轉儲確定（附錄 A.2）。
- M5 上的速度預計與 Turbo 相當或更低。優點在流式機器與質量上，測過之前不做承諾。
- 磁碟空閒約 9 GiB。GGUF 與匯入副本約需 18 GB。
- 參考轉儲使用 GPL 的 ComfyUI 節點，但不讀、不抄程式碼，只使用輸出。
- 16 GB Mac 上能否執行取決於流式時的活動峰值（第 3 階段測量）。

## 7. 不在範圍內
INT8 convrot（safetensors）版、7B、將 LoRA 應用於低秩層、HyperFlow 用的注意力快取、更改預設模型、挪用 ComfyUI 節點的程式碼。

## 附錄 A. 進展

### A.1 2026-11-08 第 1 階段與第 2 階段中無需權重即可編寫的部分（分支 hyperflow-schedule）

GGUF 本體（9.05 GB）在騰出磁碟空間之前不獲取。在此期間，實現了僅憑實物頭部與小張量即可驗證的部分。

已實現的內容：
- `h3_hyperflow.c/.h`：檢測（`h3_hyperflow_inspect`）。從張量頭部讀取 2 時刻嵌入、`hyperflow_gate`、`hyperflow_sigmas`、壓實後的塊數、每塊的 dense/因子分解與秩。不一致的形狀（僅 Q/K/V 的一部分因子化、同時存在 dense 與因子化、編號有空洞）拒絕。
- `h3_host.c`：`h3_hyperflow_schedule_build`（4/6/8 基準網格，影片 shift 12、音訊 shift 3）。
- `h3_dit_schedule.c`：`h3_dit_schedule_precompute_two_time` 與 `h3_dit_two_time_rows`。行按 (t, r) 組合去重。以 F32 計算 E_t 與 E_r，混合 → SiLU → [96768, 16] 投影（共用與曲線形式相同的 F32 投影函式）。按塊數生成，其餘為 NULL。寫出、讀回（AdaLN 快取）允許 NULL 塊。
- `h3_dit.c`：因子化塊的常駐載入（`load_hyperflow_block`）與執行。Q/K/V 分別 down → up，Q 與 K 用新核心做 RMS norm + RoPE，V 直接進入 value。輸出投影與 MLP 也是 down → up。FC1 的 up 分開持有為 SwiGLU 的 gate/up 兩半，不使用 [seq, 2·FFN] 緩衝區。dense 部分照舊 int8 化。下一個塊是因子化 QKV 時，不做前一塊的 int8 量化融合。47/49 塊用 `block_active` 表示，不做 gate 排序的層削減。注意力快取忽略（警告），層削減、核心複用、token 削減、LoRA 拒絕，因子化塊的 SSD 流式載入以“未實現”拒絕。
- `h3.c`：若為 GGUF 的 Transformer 則檢測，對 4/6/8 以外的步數、LoRA、重新加噪、各種複用、層數更改、自定義 σ、音訊 shift 更改帶理由拒絕。使用 HyperFlow 的網格。
- `h3_gguf.c`：在 `h3_gguf_info` 中增加 `hyperflow`、`dit_blocks`、`factored_blocks`（供匯入畫面使用）。
- `h3_shaders.metal` / `h3_gpu.m`：`h3_qk_rope_split_bf16_coop`（從現有協作核心僅分離輸入機械派生）與 `h3_swiglu_split_bf16`。

已確認的內容：
- `tests/test_hyperflow.c`（已加入 `make test`）：網格與官方 README 的 `--sigmas` 在 1e-6 內一致。(t, r) 行的配置（6 步、有條件時 14 行，音訊固定時 7 行）。兩個新核心與現有融合核心逐位一致。秩 768/256 的 down → up 與 CPU 參考一致。
- 用實物 GGUF 的“稀疏副本”（按位元組範圍獲取整個頭部與時間嵌入、AdaLN、gate、sigmas 的 173 MB，其餘為空洞），對 FL2VA 與 Ref2VA 兩者：檢測（47/49 塊、因子化 18/19 塊、最大秩 3328、gate 0.25、16 維）、`hyperflow_sigmas` 與自有的 6 步網格在 1e-6 內一致、2 時刻 AdaLN 與雙精度 CPU 參考在 rel-L2 1.65e-3（BF16 舍入範圍）內一致、AdaLN 快取的寫出、讀回。用 `H3_HYPERFLOW_DIR` 執行。
- 對通常 H3 無影響：用已匯入的 GGUF（曲線形式 AdaLN）將 256×256、25 幀、4 步與 main 比較，注意力快取、SSD 流式載入、常駐 int8 三條路徑的輸出幀均逐位一致。

尚未確認的內容：
- **包含因子化塊的 DiT 前向傳播尚未用實物權重執行。** 部件（核心、矩陣乘、載入形狀的檢查）已確認，但接線的正確性需要 GGUF 本體與參考轉儲（第 0 階段）。
- 在 AdaLN 投影前乘 SiLU（與原 H3 相同）這一點仍是推定。由參考轉儲確定。
- 常駐時的記憶體（dense 30 塊的 int8 與因子化部分的 BF16，預計約 15 GiB）未測量。

### A.2 2026-11-09 參考轉儲（第 0 階段）的結果

在 RTX PRO 4000 Blackwell（24 GB）的 ComfyUI 上取得的記錄。
- 環境：ComfyUI v0.43.0-18-gb5a43215、ComfyUI-GGUF 6ea2651、ComfyUI-HyperFlow-Flash 20a22ab、torch 2.15.0+cu132。
- GGUF：FL2VA Q4_K_M。SHA-256 與公開值 `ee251661…` 一致。
- 記錄：t2v 兩次、i2v 一次、4 步的 t2v 一次。全部 256×256、39 幀、seed 42。
- 存放位置：NAS 的 `work/h3c-dump`（約 11 GB）。
- 工具：自制的記錄套件 `h3c/hyperflow-ref-kit`。未閱讀 HyperFlow 節點的程式碼。

已確定的內容：
- **AdaLN 投影的輸入是 SiLU(混合)。** 混合為 E_t + 0.25·(E_r − E_t)。
  - 記錄的 `time_embedder` 輸出是已混合的值，與用記錄的 E_t、E_r 構造的混合在 rel 4.6e-7 內一致。
  - AdaLN 投影的輸入與該 SiLU 在 rel 1.6e-3（BF16 舍入）內一致。
  - 從稀疏 GGUF 的權重以雙精度計算的值也與記錄一致：時間嵌入 rel ≤ 5.9e-5、塊 0 的 AdaLN 輸出 rel ≤ 1.5e-3、最終層的 AdaLN 輸出 rel ≤ 1.3e-3（t2v、i2v，第 0/3/5 步）。
  - 第 1 階段的公式（正弦排列 cos→sin、角度為 t × 頻率、頻率首項為 1）原樣正確。
- **(t, r) 的分配與實現一致。**
  - 生成的影片行為 (1−σv_i, 1−σv_{i+1})，音訊行為 shift 3 的同樣形式。
  - i2v 的首幀（條件行）為 t = r = 0.999。
  - 文字行與影片行相同。
  - 4 步也是同樣形式（第 0 步的 r 為影片 0.037424、音訊 0.134586）。
  - ComfyUI 將第 0 步音訊的 t 設為 1.0e-6（從影片 σ 到音訊 σ 的 float32 換算誤差）。自有實現為 0。影響可忽略。
- **取樣器等價於各自獨立的 Euler。** ComfyUI 只有影片的一條 σ。
  - 音訊潛在保持在 X = (σv/σa)·y（資料側放大 4 倍，`audio_scale` 4.0）的空間中。
  - 輸出在模型內換算為 −3y − (1+3σa)·f 返回（f 為最終層的音訊輸出）。
  - 以此形式與全部 6 步的輸出在 rel ≤ 6.8e-3 內一致。
  - 換算回 y 後，每一步都與“以音訊 σ（shift 3）單獨推進的 Euler”在 rel ≤ 3.4e-3 內一致。
  - 因此，使用自有影片 Δσ、音訊 Δσ 分別推進的 Euler 是正確的。
  - 影片速度為最終層輸出的符號反轉，Euler 的符號為 +1。
  - 時刻以 σ×1000 傳給模型。
- **塊構成。**
  - 47 塊的編號沒有空洞。因子化為 18 塊（1、2、4、6~17、19、20、46）。秩與 GGUF 頭部的值相同（例：塊 1 的 q 768 / k 768 / v 1024 / out 1792 / fc1 1792 / fc2 2560）。
  - dense 塊的 QKV 在 GGUF 上為已融合的 `qkv_proj`（[21504, 5376]）。
- **序列的排列與大小（t2v）。**
  - 影片 768 行（24×12×16×16 按 2×2 patch）、音訊 130 行（[32, 2, 65]）、文字 24 行，共 922 行。
  - i2v 加上條件幀 64 行（經過 `video_patch_proj`）與文字 96 行，共 1058 行。
  - 文字在進入塊時已是 5376 維（精煉後）。精煉在前向傳播之外進行，因此不在記錄中。
- **可復現性。** 相同設定的兩次執行所有張量完全一致（rel 0）。輸出的 mp4 也逐位元組一致。比較容差無需考慮 GPU 的非確定性。
- 輸出的影片 3 條均無破綻（風箏、山丘、草）。

第 2 階段使用的材料：
- 第 0 步的所有塊輸出，以及塊 0、1 的內部（norm、qkv/q,k,v、注意力輸出、MLP 的各階段）。
- 所有步的模型輸入輸出（潛在、時刻）與最終層的影片、音訊輸出。
- 將其從 `blocks.0` 的輸入流入自有塊比較。文字精煉另行確認（Qwen 的隱藏狀態不在記錄中）。

### A.3 2026-11-09 第 2 階段：用實權重做前向傳播（分支 hyperflow-blocks）

- **Fixture。** 用參考套件的 `make_fixture.py` 從 t2v 的記錄中提取了 114 MiB（倉庫外 `h3c/hyperflow-fixtures/t2v_fixture.safetensors`）。內容為第 0、1 步的模型輸入、精煉後的文字、patch 投影的輸入、塊 0~5、18、23、46 的輸出、最終層的影片、音訊輸出。
- **測試。** `tests/test_hyperflow_real.c`（已加入 `make test`。沒有 `H3_HYPERFLOW_DIR` 與 `H3_HYPERFLOW_FIXTURE` 時 skip）。
  - 文字精煉在 ComfyUI 中不在記錄內，因此用 `h3_dit_debug_set_refined_text` 插入記錄中的精煉文字。精煉器本身的核對仍在。
  - 塊輸出用 `H3_DUMP_BLOCK_HIDDEN`（第 0 步，僅常駐）寫出並比較。
- **結果（int8 常駐，M5）。** BF16 常駐約 27 GB，無法裝入 24 GB 機器，因此用與量產相同的 int8 路徑比較。
  - patch 的排列（影片、音訊）與參考的投影輸入完全一致。影片 σ 網格的差為 1.5e-8。
  - 塊輸出的 rel-L2：塊 0 為 0.98%，1~5 為 0.58~0.67%，18 為 0.85%，23 為 1.9%，46 為 8.9%（cos 0.996）。因子化塊（1、2、4）與 dense 塊（0、3、5）的誤差大小相同。後段的增大視為 int8 誤差累積（BF16 路徑未確認）。
  - 最終層的輸出：第 0 步影片 4.7%、音訊 3.4%，第 1 步影片 4.0%、音訊 7.9%（cos ≥ 0.997）。
  - 引擎的速度就是最終層的輸出本身。反轉符號與改變尺度在 ComfyUI 的包裝側（A.2）。
- **生成（`h3_generate_cli`，6 步，seed 42，風箏提示詞）。** 3 條均無破綻。音訊平均 −41 dB，與 CUDA 輸出的 −47 dB 相當。

| 大小 | 模型 | 第 1 步 | 第 2 步以後 | 整體 | 峰值 footprint |
|---|---|---|---|---|---|
| 512×512、73 幀 | HyperFlow（MPSGraph 線性） | 50.6 s | 14.4 s | 178.6 s | 16.0 GiB |
| 512×512、73 幀 | HyperFlow（TensorOps 線性） | 14.5 s | 14.5 s | 140.4 s | 17.2 GiB |
| 672×384、121 幀 | HyperFlow（TensorOps 線性） | 28.1 s | 28.0 s | 244.7 s | 17.0 GiB |
| 672×384、121 幀 | 通常 H3 GGUF（注意力快取，6 步 Euler） | 32.9 s | 43.7 s | 326.9 s | 15.7 GiB |

- **第一步的緩慢。** 因子化線性按秩的組合約有 200 種形狀。MPSGraph 按形狀在首次使用時構建圖，因此第一步多花了 36 s。M5 上將因子化線性交給 TensorOps 核心（秩是 256 的倍數，滿足條件。用 `H3_HYPERFLOW_MPSGRAPH=1` 可恢復原狀）。最初將 DiT 的所有線性都交給它，第 3 階段縮小到僅因子化部分（A.4。速度相同）。
- **M5 的速度。** 相對通常 H3 的預設（注意力快取），每步為 64%。比計劃的預期（8~9 成）更快。但比較物件是注意力快取路徑，不是 int8 常駐的通常 H3。
- **迴歸。** 通常 H3 GGUF 的生成（384×384、25 幀、4 步、seed 7）與 main 的影片、音訊解碼結果完全一致（mp4 的差僅為 21 位元組的時刻資訊）。`make test` 全部透過。
- **轉到第 4 階段的事項。**
  - 生成前的估算仍為通常 H3 的常數，顯示 23.1~23.9 GiB 並警告“可能使用交換”。實測為 16~17 GiB。改為從塊構成計算。
  - `h3_load_dir` 要求 `FL2VA/transformer/config.json` 存在。HyperFlow 的 GGUF 未附帶，因此匯入時寫入（內容不被讀取。這次放置了通常 H3 的）。
  - 同一資料夾中有 2 個 `.gguf` 時，權重儲存會嘗試讀取兩者。匯入目標應為單個 `model.gguf`。

### A.4 2026-11-09 第 3 階段：SSD 流式載入（分支 hyperflow-streaming）

- **構造。**
  - 將一個塊的載入來源改為可變長（最大 13 個：q/k/v、out、FC1、FC2 的因子，或 dense FC1 的 SwiGLU 兩半）。FC1 的一半作為檢查點中同一張量的行範圍讀取（行對齊到量化塊邊界）。
  - 兩個槽位改為“1 個 BF16 區域 + 1 個保持量化狀態的載入區域”。大小為最大塊的一份。各塊的矩陣作為其中從頁邊界開始的別名（`h3_gpu_tensor_alias_*`、`newBufferWithBytesNoCopy`）。按種類分別持有緩衝區的形式會同時容納 dense 與因子化，多出 1.2 GiB。
  - 矩陣構成相同的塊共享別名。每塊單獨建立別名會使通常 H3 的流式載入慢 6%（緩衝區數 8 → 376）。共享後恢復原速。
  - 增加了允許“前 n 個元素”而非元素數完全一致的函式（`h3_gpu_tensor_stream_file_prefix_*`）。
- **核對。** 在 fixture 測試中追加 `H3_HYPERFLOW_SSD=1`。流式載入用 BF16 矩陣計算，因此這是在 24 GB 機器上能將 BF16 路徑與參考比較的唯一形式。
  - 塊 0~5 為 0.38~0.56%，23 為 1.0%，46 為 5.2%（cos 0.9986）。
  - 最終層的輸出：第 0 步影片 2.3%、音訊 1.9%，第 1 步影片 3.9%、音訊 5.4%。
  - 比 int8 常駐（塊 46 為 8.9%）更接近參考。BF16 路徑在後段也會增大到數 %，因此增大方式的大部分是 BF16 舍入的累積。容差設為 BF16 8%、int8 15%（公開版 H3 的核對測試為 25%）。
- **迴歸。** 通常 H3 GGUF 的流式載入（384×384、25 幀、4 步）與 main 的影片、音訊解碼結果完全一致。去噪 36.44 s 對 36.45 s，峰值 7.82 GB，相同。

| 672×384、121 幀、6 步 | 每步讀取量 | 第 2 步以後 | 整體 | 峰值 footprint |
|---|---|---|---|---|
| HyperFlow，流式（M5） | 7.8 GiB | 39.0 s | 303 s | 8.5 GiB |
| HyperFlow，流式（M1~M4 相當的模擬） | 7.8 GiB | 36.1 s | 415 s | 10.9 GiB |
| 通常 H3 GGUF，流式（M5） | 10.1 GiB | 51.9 s | 378 s | 8.9 GiB |
| HyperFlow，int8 常駐（M5） | — | 30.3 s | 256 s | 16.5 GiB |

- 讀取量為通常 H3 GGUF（Q4_K_M，11.4 GB）的 77%。計劃的“約一半”是設想 17 GB 級 H3 的預估。
- M1~M4 相當的模擬採用與 2026-11-02 相同的方法（在工作用副本中關閉 TensorOps，將 GPU 家族限制為 8，用 MSL 3.2 構建著色器）。時間是 M5 的 GPU 的，不是實機 M1~M4 的時間。整體較長是因為 VAE 解碼在沒有 TensorOps 時較慢。10.9 GiB 的峰值也是 VAE 解碼時的。影片與 M5 的輸出幾乎相同，無破綻。
- **測量的波動。** 由於向 NAS 的移動（rsync）在後臺讀取 SSD，單次測量波動約 ±2 s/步。在 512×512、4 步下將“僅因子化走 TensorOps”“全部 TensorOps”“模擬”各交替測 2 次，流式為 19.0~20.8 s，常駐為 13.7~14.0 s，差在波動範圍內（常駐有 1 次為 20.3 s 的異常值）。表中的時間也應按同樣幅度理解。
- **剩餘。** 16 GB 機器上能否流式執行，從峰值（M5 為 8.5 GiB，模擬在 VAE 解碼時 10.9 GiB）看預計可以容納。實機未確認。

### A.5 2026-11-09 第 4 階段：應用（分支 hyperflow-app）

- **引擎。** 生成前的估算從塊構成（int8 的 dense 與 BF16 的低秩）計算 HyperFlow 的常駐記憶體。672×384、5 秒從 23.9 → 19.6 GiB（實測 16.5 GiB），交換警告不再出現。不以注意力快取為前提。
- **判定。** `H3ModelFamily.detect` 從 FL2VA 的 DiT 的 GGUF 頭部讀取 `hyperflow`（在 `H3GGUFInfo` 中增加 `hyperflow`、`ditBlocks`、`factoredBlocks`）。
- **生成畫面。** HyperFlow 時：
  - 步數為 4/6/8（預設 6）。切回通常模型時恢復原來的步數。
  - 隱藏速度、複用、層數、LoRA 欄，並顯示理由。
  - 計算方式“int8 快取”在 24 GB 以上的 M5 上以常駐（int8）執行，其餘以 SSD 流式載入執行。
  - 不使用 AdaLN 曲線與 Open-H3 重新生成。
  - 傳送的值用 `effective*` 替換為 HyperFlow 用。表單的值保留給通常模型。項目草稿、預設、結果讀取也不會帶入 20 步或 LoRA。
- **API。** `POST /api/generate` 對 4/6/8 以外的步數、LoRA、速度預設、reuse、層數、重新加噪、3 以外的 audio shift 返回帶理由的 400。預設 6 步、reuse 1。`GET /api/models/detail` 返回 `family` 與 `steps`。
- **記錄。**
  - `ProjectDraft.modelFamily`、結果的摘要（“模型：HyperFlow H3 Flash”。不顯示層數、速度、複用的行）。
  - XMP 的 `AISystemUsed`、進度的校準鍵 `.hyperflow`（初始值為 M5 的實測）。
- **匯入。**
  - 在嚮導、Hugging Face 預覽中顯示種類。停止 FL2VA 與 Ref2VA 種類的混用。
  - 在 `h3c-import.json` 中保留 `family`。
  - 在已知釋出源中加入 VideoRebirthAI/hyperflow-h3-flash，並將 FL2VA Q4_K_M 標為已確認可執行。增加 1 行許可說明。
  - `transformer/config.json` 照常從基本模型複製（內容不被讀取）。
- **確認（經 API，M5）。** 按以下順序確認。
  1. 匯入的 dry run 與實際匯入（manifest 中有 `family`）。
  2. 詳情顯示。
  3. 5 種拒絕。
  4. 672×384、5 秒預設設定的生成：6 步、常駐、309 s。影片無破綻，音訊 −41 dB，記錄與 XMP 也正確。
  5. 切回通常模型（步數規則也恢復為 3~40）。
  - 詳細設定畫面本身未用目視確認。
- **檔案。** 更新了 GGUF.ja/.md 的“HyperFlow H3 Flash”章節、README、API、THIRD_PARTY_NOTICES。站點（docs/）在釋出時更新。
- **剩餘（第 5 階段）。** 與 Turbo 4、DMAD、標準 20 步的畫質比較。Ref2VA 的 HyperFlow（49 塊）匯入、生成均未確認。

### A.6 2026-11-09 第 5 階段：畫質與時間的比較（僅測量）

- **方法。**
  - 透過應用的 API 生成了 27 條（M5 24GB、672×384、5 秒、項目 HyperFlow-eval-20261109）。
  - 提示詞與 DMAD 評估相同，為 3 個（貓與毛線、廣場的吉他、在走廊說話的學生）。
  - 以 seed 42 生成全部 6 種配置。T4、D4、HF6 還用 seed 314 生成了。
  - 6 種配置：
    - R20：通常 H3 GGUF 的 20 步（int8 快取）。
    - T4：Turbo v1.2 LoRA 4 步。
    - D4：DMAD LoRA 4 步（按 LoRA 的自動取樣器：重新加噪、音訊 shift 2）。
    - HF4、HF6、HF8：HyperFlow FL2VA Q4_K_M，常駐 int8。
  - 評分每 8 幀：MUSIQ、MANIQA（pyiqa）、CLIPScore（與提示詞的一致度）、閃爍（相鄰幀亮度差的平均）、音量。
  - 比較圖像將第 0/40/80/最後幀按原尺寸並排。
  - 套件為 `h3c/hyperflow-eval/`（`run_all.sh`、`score.py`、`scores.md`、`sheet_*.png`）。
- **結果（seed 42 的 3 個提示詞平均）。**

| 配置 | 生成時間 | MUSIQ | MANIQA | CLIPScore | 閃爍 |
|---|---|---|---|---|---|
| R20 | 645 s | 64.6 | 0.382 | 0.914 | 0.82 |
| T4 | 182 s | 68.1 | 0.402 | 0.858 | 1.97 |
| D4 | 182 s | 64.3 | 0.372 | 0.831 | 1.40 |
| HF4 | 170 s | 65.9 | 0.369 | 0.866 | 0.96 |
| HF6 | 216 s | 67.5 | 0.365 | 0.877 | 1.13 |
| HF8 | 264 s | 68.7 | 0.388 | 0.853 | 1.22 |

  - seed 42 與 314 的 6 條平均中，T4 為 MUSIQ 68.7、MANIQA 0.397、CLIP 0.862、閃爍 2.18，HF6 為 67.3、0.366、0.890、1.17，D4 為 64.6、0.377、0.852、1.34。
  - 每條的值在 `scores.md` 中。提示詞之間的差異大於配置之間的差異。
- **目視比較（原尺寸）。**
  - HyperFlow 在 4、6、8 步均無破綻。與通常側（T4、D4、R20）一樣，構圖、人物、樂器、毛線得以保持。
  - T4 最清晰，對比度強。相應地在幀間的閃爍也最大。
  - HF4、HF6 的貓（seed 42）毛髮比 T4 或 HF8 更柔軟，略顯模糊。最後一幀中 HF6 的前爪與毛線模糊混雜。HF8 的毛色條紋看起來與 T4 相當。
  - 吉他與說話的學生中，HF 與 T4 相當。D4 在吉他（seed 314）中，遠處的臉與麥克風混在一起糊掉。
  - 沒有聽音訊。HyperFlow 的音量接近 R20。T4 在說話的學生、吉他上大 10~15 dB。
- **時間（M5，常駐）。**
  - HF4 與 T4 幾乎同樣快（170 對 182 s。通常側的 15 條與向 NAS 的複製重疊，可能各慢數秒）。
  - HF6 約為 T4 的 1.2 倍，HF8 約為 1.45 倍的時間。
  - HyperFlow 的峰值 footprint 為 17~18 GiB（常駐）。通常側 mmap int8 快取，因此 footprint（5~7 GiB）無法比較。
  - 非 TensorOps（M1~M4 相當）的時間與記憶體使用第 3 階段的測量（SSD 流式載入每步 36 s，峰值 10.9 GiB）。畫質不隨計算路徑變化，權重與公式相同，因此未重新測量。
- **判定。** HF6、HF8 在畫質上與 Turbo（T4）相當。
  - MUSIQ 的差在 1 點以內，MANIQA 略低。
  - CLIPScore（與提示詞的一致度）更高，閃爍約為一半。目視也同等。
  - 滿足計劃的標準（有 1 個以上配置與 Turbo 相當或更好），因此**作為“試驗性”採用**。不更改預設模型。
  - M5 上沒有速度優勢（HF4 與 T4 相當）。優點在於閃爍更少、與提示詞的一致度更高，以及 M1~M4 的 SSD 流式載入（每步讀取 7.8 對 10.1 GiB）。
- **剩餘。**
  - Ref2VA 的 HyperFlow（49 塊）的匯入與生成。→ 在 A.7 中確認。
  - 應用中的“試驗性”顯示。
  - 站點（docs/）的更新在釋出時進行。

### A.7 2026-11-10 Ref2VA 的 HyperFlow（49 塊）的匯入與生成（僅測量）

- **方法。**
  - 獲取 HyperFlow 的 Ref2VA Q4_K_M（`ref2va_gguf/`，9,220,352,512 位元組，SHA-256 為 a6b30182…ec2d），透過應用的 API（`/api/models/add_ref2va`）作為 Ref2VA 加入已匯入的模型“HyperFlow H3 Flash Q4_K_M”。
  - 透過應用的 API 生成了 8 條（M5 24GB、672×384、5 秒、seed 42、項目 HyperFlow-ref2va-20261109）。
  - 參照為 3 種，提示詞每種 1 個：
    - 圖像：臉部圖像 1 張。“參照圖像中的女性在大學走廊對著鏡頭說話”。
    - 影片：說話人物的影片 1 條。“參照影片中的女性在咖啡館座位上拿著咖啡說話”。
    - 圖像＋音訊：臉部圖像與 8 秒聲音。“用參照音訊的聲音說話”。
  - 配置：
    - R20：通常 H3 GGUF 的 Ref2VA，20 步（int8 快取）。3 種都有。
    - HF4、HF6、HF8：HyperFlow Ref2VA，常駐 int8。圖像 3 種都有，影片與圖像＋音訊只有 HF6。
  - 評分與第 5 階段相同（每 8 幀的 MUSIQ、MANIQA、CLIPScore、閃爍、音量）。
  - 聲音轉為 16 kHz 單聲道，測量基頻中位數（自相關）與 32 頻帶長時頻譜相對參照音訊的 RMS 距離。
  - 比較圖像將第 0/60/120 幀按原尺寸並排。圖像＋音訊還製作了每 10 幀的條帶。
  - 套件為 `h3c/hyperflow-ref2va-eval/`（`run_all.sh`、`score.py`、`audio_stats.py`、`scores.md`、`frames/`）。
- **結果。**

| 參照 | 配置 | 生成時間 | 峰值 | MUSIQ | MANIQA | CLIPScore | 閃爍 | 音量（平均 / 最大） |
|---|---|---|---|---|---|---|---|---|
| 圖像 | R20 | 638 s | 4.4 GiB | 74.8 | 0.490 | 0.793 | 1.59 | −22.1 / −1.5 dB |
| 圖像 | HF4 | 184 s | 17.0 GiB | 70.4 | 0.457 | 0.711 | 1.42 | −16.7 / 0.0 dB |
| 圖像 | HF6 | 225 s | 18.0 GiB | 73.4 | 0.451 | 0.703 | 1.30 | −17.2 / 0.0 dB |
| 圖像 | HF8 | 280 s | 18.0 GiB | 75.7 | 0.516 | 0.680 | 1.43 | −17.0 / 0.0 dB |
| 圖像＋音訊 | R20 | 698 s | 5.8 GiB | 75.1 | 0.486 | 0.715 | 1.05 | −17.6 / −1.8 dB |
| 圖像＋音訊 | HF6 | 249 s | 17.0 GiB | 75.2 | 0.422 | 0.789 | 1.26 | −13.9 / 0.0 dB |
| 影片 | R20 | 2,285 s | 8.5 GiB | 71.6 | 0.393 | 0.745 | 1.38 | −30.3 / −14.1 dB |
| 影片 | HF6 | 1,180 s | 19.0 GiB | 70.4 | 0.382 | 0.818 | 1.60 | −23.1 / −2.5 dB |

  - R20 的峰值因 mmap int8 快取而無法比較（與第 5 階段相同）。
  - 各 1 條（1 提示詞、1 seed），因此數值差異僅供參考。
- **匯入與動作。**
  - 49 塊（其中 19 塊為低秩分解）的 Ref2VA 無需修改程式碼即可匯入，圖像、影片、圖像＋音訊任一參照都能無錯誤生成。
  - 釋出源的 README 說 GGUF 的 Ref2VA 只支援圖像參照（關於釋出源執行環境的記述）。在本引擎中，影片與音訊參照也與通常的 Ref2VA 走同一路徑執行。
- **目視比較（原尺寸）。**
  - 圖像參照：HF4、HF6、HF8 都保持了參照的女性（頭髮、臉、項鍊），並遵循走廊的提示詞。衣服在包括 R20 的 4 條中都不同於參照。無破綻。
  - 影片參照：R20 與 HF6 都顯示同一女性在咖啡館座位拿著杯子。HF6 反映了參照影片中的人物這一點，使用者也目視確認了（2026-11-10）。
  - 圖像＋音訊：R20 與 HF6 的嘴都在動（第 0/60/120 幀碰巧閉著嘴，因此用每 10 幀的條帶確認）。
  - 人物同一性未用數值測量。
- **聲音。**
  - 參照音訊的基頻中位數為 172 Hz。
  - 無參照音訊的 4 條為 225~239 Hz。有參照音訊時 R20 為 174 Hz，HF6 為 182 Hz。
  - 與參照音訊的頻譜距離，無音訊為 5.3~6.3，有音訊時 R20 2.57、HF6 2.65。
  - 參照音訊在通常模型與 HyperFlow 兩者中都生效。
  - 影片參照中，與參照影片聲音的距離較大，R20 9.30、HF6 8.87，不能說兩個模型都繼承了聲音。
  - HyperFlow 的 Ref2VA 音量比 R20 大約 5 dB，最大值達到滿刻度。331,648 個樣本中 0.999 以上的有 2~14 個（HF4 14、HF6 10、HF8 3、HF6 圖像＋音訊 2）。R20 的圖像參照最大 0.837，未達到。
  - 使用者聽了 HF6 的圖像＋音訊（20261110-062818_seed42.mp4）（2026-11-10）。聲音略有失真，但勉強在容許範圍內。失真是否與達到滿刻度的音量有關，尚未確認（假說）。
  - 其餘 7 條使用者也聽過了（2026-11-10）。參照影片的 2 條（R20、HF6）都語速較快但沒有問題。
- **時間（M5，常駐）。**
  - 圖像參照：HF4 184 s、HF6 225 s、HF8 280 s。相對 R20 的 638 s 為 0.29~0.44 倍。比從文字生成（A.6 的平均）長 9~16 s。
  - 影片參照在兩個模型中都較重（R20 2,285 s、HF6 1,180 s）。HF6 的峰值為 19.0 GiB，在 24GB 的 Mac 上餘量較小。
  - 未與 Turbo LoRA 的 Ref2VA 比較。
- **測量中的問題（應用側）。**
  - 第一次執行停了 7 小時。參照檔案放在 `~/Documents` 下並透過 API 傳入，因此出現了 macOS 的“訪問檔案資料夾”確認，在回答之前檔案讀取一直等待。
  - 將輸入移到 `~/models` 後重新執行。若項目草稿中殘留舊路徑，下次啟動也會出現同樣的確認。
  - 透過 API 傳入的檔案應放在 `~/Documents`、桌面、下載之外。API 檔案中的注意事項尚未新增。
- **判定。** HyperFlow 的 Ref2VA 在圖像、影片、音訊參照下均可執行。將 Ref2VA 納入“試驗性”範圍。不更改預設模型。
- **未確認的事項。**
  - 其他提示詞、seed。參照圖像為多個時。
  - SSD 流式載入下的 Ref2VA。→ 在 A.8 中確認。
  - HyperFlow 下從首幀與末幀圖像生成。
  - 續寫生成（帶參照）與 HyperFlow 的組合。
- **剩餘。**
  - 應用中的“試驗性”顯示。
  - 站點（docs/）的釋出在下一個版本進行。
  - 確認 HyperFlow 的 Ref2VA 的聲音失真（略有，勉強容許）在降低音量後是否減輕。

### A.8 2026-11-10 用 SSD 流式載入生成 Ref2VA 的 HyperFlow（僅測量）

- **方法。**
  - 將 A.7 的 HF6 的 3 條（圖像、圖像＋音訊、影片參照）在相同請求上只加 `compute_mode: ssdStreaming`，透過應用的 API 重新生成（M5 24GB、同一項目）。
  - 確認了記錄的 `computeMode` 為 `ssdStreaming`、生成中沒有睡眠（pmset）。
  - 由於在 M5 上執行，使用 TensorOps。未在實機 M1~M4 或強制非 TensorOps 下測量。
  - 評分、聲音測量、比較圖像與 A.7 相同方法。比較圖像為 `frames/sheet-ssd-*.png`。
- **結果（HF6）。**

| 參照 | 計算方式 | 生成時間 | 峰值 | MUSIQ | MANIQA | CLIPScore | 閃爍 | 音量（平均 / 最大） |
|---|---|---|---|---|---|---|---|---|
| 圖像 | 常駐 | 225 s | 18.0 GiB | 73.4 | 0.451 | 0.703 | 1.30 | −17.2 / 0.0 dB |
| 圖像 | SSD | 305 s | 6.8 GiB | 71.8 | 0.459 | 0.700 | 1.29 | −17.8 / 0.0 dB |
| 圖像＋音訊 | 常駐 | 249 s | 17.0 GiB | 75.2 | 0.422 | 0.789 | 1.26 | −13.9 / 0.0 dB |
| 圖像＋音訊 | SSD | 324 s | 7.0 GiB | 74.9 | 0.424 | 0.759 | 1.36 | −14.1 / 0.0 dB |
| 影片 | 常駐 | 1,180 s | 19.0 GiB | 70.4 | 0.382 | 0.818 | 1.60 | −23.1 / −2.5 dB |
| 影片 | SSD | 1,426 s | 9.3 GiB | 70.5 | 0.363 | 0.840 | 1.70 | −22.4 / −2.2 dB |

- **動作。** 3 條均無錯誤生成。SSD 流式載入比常駐慢 1.2~1.35 倍，峰值 footprint 為 6.8~9.3 GiB，約為常駐的 4~5 成。
- **與常駐的差異。**
  - 輸出並不相同。常駐用 int8，SSD 流式載入用 BF16 計算，因此隨著步數累積差異擴大。每幀的 PSNR 為圖像 20.5 dB、圖像＋音訊 17.7 dB、影片 14.8 dB（平均）。
  - 按原尺寸看第 0/60/120 幀，人物（臉、頭髮、衣服、項鍊）、構圖、表情的流動相同。不同的是背景細節（走廊的告示、窗戶，咖啡館外的樹與椅子，是否有遮陽篷）。無破綻。
  - 哪個更接近參照，目視無法區分。評分差異與 A.7 配置之間的差異相同或更小。
- **聲音。**
  - 有參照音訊時的基頻中位數，常駐 181.8 Hz、SSD 177.8 Hz（參照 172 Hz）。與參照音訊的頻譜距離為 2.65 與 2.61。參照音訊在 SSD 流式載入中也生效。
  - 無參照音訊的 2 條，常駐與 SSD 的值也幾乎相同（圖像：230 / 235 Hz，影片：200 / 200 Hz）。
  - 音量也與常駐幾乎相同，最大值達到滿刻度。SSD 的 3 條沒有聽。
- **判定。** HyperFlow 的 Ref2VA 在 SSD 流式載入下也能以圖像、影片、音訊參照執行。
- **未確認的事項。**
  - 實機 M1~M4（或強制非 TensorOps）下 Ref2VA 的時間與記憶體。→ 強制非 TensorOps 在 A.9 中測量了。
  - 聽 SSD 流式載入的 3 條音訊。
- **剩餘。**
  - 應用中的“試驗性”顯示。
  - 站點（docs/）的釋出在下一個版本進行。

### A.9 2026-11-10 以 M1~M4 相當的 SSD 流式載入生成 Ref2VA 的 HyperFlow（模擬，僅測量）

- **方法。**
  - M1~M4 相當的模擬與 2026-11-02、第 3 階段相同。在 main（5ad69ce）的工作用副本（scratchpad 的 `emu-wt`，不改變倉庫）中，有環境變數 `H3_EMULATE_PRE_M5` 時不使用 TensorOps，將 GPU 家族限制為 8，用 MSL 3.2 構建著色器。沒有 int8 也沒有 TensorOps，因此 DiT 為 SSD 流式載入（BF16），注意力為分割（分塊）執行。
  - 應用正在執行無法重建，因此用引擎的 CLI（`h3_generate_cli`）生成。僅在副本中增加了傳多個參照的 `H3SPIKE_REFS="image:…;audio:…;video:…"`。
  - 模型直接讀取應用匯入的“HyperFlow H3 Flash Q4_K_M”資料夾（在日誌中確認選擇了 49 塊的 Ref2VA）。
  - 條件與 A.8 的 HF6 相同（672×384、124 幀、6 步、seed 42，相同提示詞與參照）。峰值每 3 秒測量 CLI 的 footprint。
  - 作為基準，用同一 CLI 在無模擬（M5 的 SSD 流式載入）下為圖像參照製作了 1 條。與應用 A.8 的輸出的 PSNR 為 42.3 dB，聲音統計也相同，CLI 與應用進行相同的生成。
  - 時間是 M5 的 GPU 的，不是實機 M1~M4 的時間。
  - 套件為 `h3c/hyperflow-ref2va-eval/`（`run_emu.sh`、`run_m5cli.sh`、`runs-emu.log`、`emu/`、`frames/sheet-emu-*.png`）。
- **結果（HF6，SSD 流式載入）。**

| 參照 | 執行 | 整體 | 其中去噪 | 其中 VAE 解碼 | 峰值 |
|---|---|---|---|---|---|
| 圖像 | M5（CLI） | 308 s | 235 s | 58 s | 8.1 GiB |
| 圖像 | M1~M4 相當 | 425 s | 222 s | 189 s | 10.0 GiB |
| 圖像＋音訊 | M5（應用） | 324 s | — | — | 7.0 GiB |
| 圖像＋音訊 | M1~M4 相當 | 440 s | 237 s | 188 s | 11.0 GiB |
| 影片 | M5（應用） | 1,426 s | — | — | 9.3 GiB |
| 影片 | M1~M4 相當 | 1,502 s | 580 s | 185 s | 10.0 GiB |

  - M5 的應用測量與 CLI 測量的 footprint 獲取方式不同（應用為整個應用）。峰值為參考值。
  - 影片參照的 M1~M4 相當中，參照影片的 VAE 編碼花了 634 s（79~713 s）。參照影片單獨就佔整體生成的 4 成。
- **動作。** 3 條均無錯誤生成。去噪時間與 M5 幾乎相同，變慢的是沒有 TensorOps 的 VAE 解碼（約 3.2 倍）。峰值為 10~11 GiB，預計可裝入 16GB 的 Mac（實機未確認）。
- **與 M5 的 SSD 流式載入的差異。**
  - 圖像＋音訊與 M5 幾乎相同的輸出（PSNR 41.6 dB）。
  - 圖像與影片在中途分岔（PSNR 21.5 dB、20.0 dB）。認為是因為矩陣計算的核心改變導致舍入改變，在 6 步中差異擴大（假說。為何只有圖像＋音訊沒有分岔未調查）。
  - 按原尺寸看第 0/60/120 幀，人物（臉、頭髮、項鍊）、構圖、動作相同。不同的是圖像參照中毛衣花紋的佈置與左後方的告示板，影片參照中咖啡館外的景象與最後一幀杯子的位置。無破綻。
  - 聲音：有參照音訊時的基頻中位數為 177.8 Hz，與 M5 相同。無參照音訊的圖像為 229 Hz（M5 235 Hz），影片為 200 Hz（與 M5 相同）。音量也與 M5 相同，最大值達到滿刻度。
- **判定。** HyperFlow 的 Ref2VA 在 M1~M4 相當的 SSD 流式載入下，也能以圖像、影片、音訊參照執行。
- **未確認的事項。**
  - 實機 M1~M4 的時間與記憶體（包括 16GB 的 Mac）。
  - 聽模擬的 3 條音訊。
- **剩餘。**
  - 應用中的“試驗性”顯示。
  - 站點（docs/）的釋出在下一個版本進行。

### A.10 2026-11-11 讀取 int8 ConvRot 版（ComfyUI 用 safetensors）（分支 hyperflow-int8）

第 7 節中列為範圍外的 int8 ConvRot 版，使用 ComfyUI 的 int8 格式 DiT 讀取（GGUF.md）使其可讀。預設仍為 GGUF 版。

- **檔案。** `fl2va_int8_convrot_comfyui/minimax_h3_fl2va_hyperflow_flash_14b-int8_convrot.safetensors`（16,005,009,056 B，revision `61f1311b`，SHA-256 `d38f0c0c…50710604` 與釋出源的值核對）。使用 ComfyUI 的張量名，刪除塊壓實後的 47 塊，含 `hyperflow_gate`、`hyperflow_sigmas`。int8 僅適用於通常的 120 個線性層（`{"format": "int8_tensorwise", "convrot": true, "convrot_groupsize": 256}`，scale 按行）。低秩的 down / up、token 精煉器、AdaLN（[96768, 16]）為 BF16。秩補齊到 64 的倍數（GGUF 為 256 的倍數。例：塊 1 的 FC1 為 1664 對 1792）。Ref2VA 版（16.4 GB）為 49 塊，int8 同樣是 120 個，沒有 int8 與低秩混合的 MLP。
- **修改。**
  - `h3_weights.c`：帶有 `<layer>.comfy_quant` 的 DiT 按 ComfyUI 的排列（QKV 為 [Q; K; V]）讀取（此檔案沒有曲線形式 AdaLN 表而有時間嵌入，因此按以往的判定會成為官方排列）。
  - `h3_weight_comfy_int8_scales` 與 SSD 流式載入接受行範圍。FL2VA 的塊 46 是 int8 的 FC1 與低秩 FC2 的組合，FC1 按 SwiGLU 的兩半讀取。每行的 scale 與旋轉獨立，因此不作為塊 46 專用的分支，而作為行範圍讀取處理。
  - `h3_gguf_inspect`：不拒絕 safetensors 的 HyperFlow，返回 `hyperflow`、塊數、低秩塊數。應用在匯入、釋出源列表、模型詳情、家族判定（`H3ModelFamily.detect`）中將其作為 HyperFlow 處理。
- **核對。**
  - 單元測試（`h3_quant_tests`）：在 GPU 上還原行範圍的結果，與還原全部後分割的結果逐位一致。
  - 權重（`h3_weight_compare`，GGUF Q4_K_M 對 int8 版）：未量化的張量全部差為 0。int8 矩陣在 QKV 8.0%、OUT 7.2%、FC1 7.5%、FC2 2.1% 以內（與 BF16 token 精煉器和 Q4_K 的差 7.1% 同一量級）。低秩為 up×down 的乘積 2.5~7.5%，補齊的行 0（在 A.11 重測時，秩較小的層為 10~14%。2.5~7.5% 的範圍過窄）。
  - 參考記錄（A.2 的 fixture，用 Q4_K_M 權重建立）：int8 版在塊 0 為 0.64%、1~5 為 2.3~3.0%、18 為 7.1%、23 為 9.0%、46 為 19.7%、最終層為 12~29%（Q4_K_M 為 0.38%、0.54~0.56%、0.66%、1.0%、5.2%、2~5%）。參考是 Q4_K_M 的權重，因此 int8 版超出容差（8%）是權重差異所致。該測試不能用於判定 int8 版的正確性。
- **生成（M5、24 GB，應用，672×384、5 秒、6 步、seed 42）。**

| 模型、計算方式 | 準備 | 去噪 | 解碼 | 整體 | 峰值 |
|---|---|---|---|---|---|
| int8 版，常駐（talk / cat / talk 重跑） | 16 s | 162 / 158 / 162 s | 58 s | 235 / 230 / 233 s | 15~16 GiB |
| Q4_K_M，常駐（talk / cat） | 13 s | 184 / 173 s | 58 s | 254 / 243 s | 18 GiB |
| int8 版，SSD 流式載入（talk） | 9 s | 248 s | 60 s | 314 s | 6.9 GiB |
| Q4_K_M，SSD 流式載入（talk） | 9 s | 218 s | 60 s | 285 s | 6.7 GiB |

  - 常駐時 int8 版短 10~20 s，峰值少 2~3 GiB。認為是因為低秩矩陣較小（64 的倍數補齊）（假說）。流式載入因讀取量多（約 16 GB 對約 8 GB）而長 29 s。
  - int8 版與 Q4_K_M 的輸出在同一 seed 下 PSNR 19~23 dB。人物、構圖的種類相同，細節不同。兩者都未見破綻。未判定優劣。
  - 記錄在 `h3c/hyperflow-int8-study/`，影片在 `~/Movies/H3MacPi/HyperFlow-int8-20261111/`。
- **未確認。** Ref2VA 的 int8 版（未下載，生成未確認）→ 在 A.11 中確認。M1~M4（實機、模擬）、4、8 步 → 在 A.13 中確認。從首幀圖像生成、聽音訊、與 Q8_0 的比較。

### A.11 2026-11-11 用 Ref2VA 的 int8 ConvRot 版生成（僅測量，無程式碼修改）

獲取了 A.10 中未確認的 Ref2VA 的 int8 版，在應用中確認了帶參照的生成。引擎與應用仍為 A.10 的構建（2376784）。

- **檔案。** `ref2va_int8_convrot_comfyui/minimax_h3_ref2va_hyperflow_flash_14b-int8_convrot.safetensors`（16,433,000,936 B，revision `61f1311b`，SHA-256 `38782037…a83bcead` 與釋出源的值核對）。`~/models/hyperflow-int8/download-ref2va/`。
- **匯入。**
  - 在“HyperFlow H3 Flash INT8 ConvRot”資料夾中手動加入 `Ref2VA/`（複製 GGUF 版的 Ref2VA 資料夾，將 `transformer/model.gguf` 替換為 int8 的 `model.safetensors`，在 `h3c-import.json` 中加入 `ref2va` 的部件）。未執行從應用畫面的匯入。
  - 將 FL2VA 與 Ref2VA 兩個檔案以 `dry_run` 傳給應用的匯入（`POST /api/models/import`），Ref2VA 被判定為“DiT（Ref2VA）、INT8 ConvRot、16.43 GB、49 塊，其中 19 塊為低秩”，`can_import` 為 true，`problems` 為空。
  - 模型詳情變為“從參照圖像、影片、音訊：可用（Ref2VA）”。
- **權重（`h3_weight_compare`，GGUF Q4_K_M 的 Ref2VA 對 int8 版）。** 513 個張量。未量化的張量全部差為 0。int8 矩陣在 QKV 8.1%、OUT 7.2%、FC1 7.5%、FC2 2.3% 以內。秩相同的低秩矩陣為 1.7~9.8%。秩不同的 170 個（形狀不同，工具計為失敗）抽取 15 層用 up×down 的乘積比較，為 2.5~14.3%，補齊的行 0。用同一工具測 FL2VA 的 6 層為 2.7~14.1%，並非只有 Ref2VA 的差異。GGUF 的 up 與 down 都是 Q4_K，因此乘積的差被認為大於單個矩陣的差（7~8%）（假說）。
- **生成（M5、24 GB，應用，672×384、5 秒、6 步、seed 42，參照與提示詞與 A.7 相同）。**

| 參照、計算方式 | 準備 | 去噪 | 解碼 | 整體 | 峰值 | GGUF Q4_K_M（整體、峰值） |
|---|---|---|---|---|---|---|
| 圖像，常駐 | 16 s | 156 s | 56 s | 230 s | 16 GiB | 234 s、17 GiB（同日）、225 s、18 GiB（A.7） |
| 圖像＋音訊，常駐 | 16 s | 172 s | 56 s | 244 s | 17 GiB | 249 s、17 GiB（A.7） |
| 影片，常駐 | 682 s | 449 s | 56 s | 1,187 s | 18 GiB | 1,180 s、19 GiB（A.7） |
| 圖像，SSD 流式載入 | 7 s | 241 s | 56 s | 305 s | 7.0 GiB | 305 s、6.8 GiB（A.8） |

  - 4 條中應用開啟的 DiT 都是 `Ref2VA/transformer/model.safetensors`（用 `lsof` 確認）。
  - 同日的 Q4_K_M（圖像，常駐）與 A.7 的輸出完全一致（PSNR 無窮大）。A.7、A.8 的值是前一個構建（0.8.0）的。
  - 時間與峰值與 Q4_K_M 幾乎相同。FL2VA 中看到的 int8 版的速度優勢（10~20 s）在 Ref2VA 中不明顯（同日圖像差 4 s，各 1 條）。
- **輸出。**
  - 4 條均無錯誤。按原尺寸看第 10、60、110 幀，參照的人物（臉、頭髮、項鍊）得到繼承，未見破綻。
  - 與 Q4_K_M 的 PSNR 為圖像 15.6 dB、圖像＋音訊 17.2 dB、圖像（SSD）15.0 dB、影片 18.5 dB。衣服與背景改變，人物與構圖的種類相同。int8 版的常駐與 SSD 流式載入之間為 18.8 dB。未判定優劣。
  - 聲音的基頻中位數（降到 16 kHz 測量）：圖像 225 Hz（Q4_K_M 230 Hz）、圖像＋音訊 177.8 Hz（181.8 Hz，參照 172 Hz）、影片 197.5 Hz（200 Hz）。與參照聲音的長時頻譜距離，圖像＋音訊為 2.55（Q4_K_M 2.65），無參照音訊時為 5.4~6.1。遵循了參照音訊。
  - 音量（平均 / 最大）：圖像 −16.8 / 0.0 dB（Q4_K_M −17.2 / 0.0）、圖像＋音訊 −14.5 / 0.0（−13.9 / 0.0）、圖像（SSD）−17.0 / 0.0（−17.8 / 0.0）、影片 −17.6 / −0.1（−23.1 / −2.5）。只有影片參照時 int8 版大約 6 dB。原因未調查。
- **判定。** Ref2VA 的 int8 版在圖像、影片、音訊參照下，常駐與 SSD 流式載入均可執行。刪除 A.10 的“不能說已支援”。預設仍為 GGUF 版。
- **未確認的事項。** 從應用畫面執行匯入（判定僅為 dry_run）、M1~M4（實機、模擬）→ 模擬在 A.12 中確認。4、8 步 → 在 A.13 中確認。影片、圖像＋音訊的 SSD 流式載入、聽音訊、多個 seed。
- **記錄。** `h3c/hyperflow-int8-ref2va-study/`（`runs.log`、`stages.log`、`weight_compare.txt`、`factor_check.txt`、`audio_stats.txt`、`compare_ref2va_int8_vs_q4km.jpg`），影片在 `~/Movies/H3MacPi/HyperFlow-int8-ref2va-20261111/`。

### A.12 2026-11-11 以 M1~M4 相當的 SSD 流式載入生成 int8 ConvRot 版（模擬，僅測量）

- **方法。**
  - 與 A.9 相同的模擬。對 main（8430803）的工作用副本應用與 A.9 相同的修改，有環境變數 `H3_EMULATE_PRE_M5` 時不使用 TensorOps，將 GPU 家族限制為 8，用 MSL 3.2 構建著色器。DiT 為 SSD 流式載入（BF16），注意力為分割執行。未改變倉庫（修改在 `h3c/hyperflow-int8-ref2va-study/emu.patch`）。
  - 用引擎的 CLI（`h3_generate_cli`）直接讀取應用使用的“HyperFlow H3 Flash INT8 ConvRot”資料夾。在日誌中確認了帶參照時選擇 49 塊（其中 19 為低秩），無參照時選擇 47 塊（其中 18 為低秩）。
  - 條件與 A.11、A.10 相同（672×384、124 幀、6 步、seed 42，相同提示詞與參照）。峰值每 3 秒測量 CLI 的 footprint。
  - 作為基準，用同一 CLI 在無模擬（M5 的 SSD 流式載入）下為 Ref2VA 的圖像參照製作了 1 條。與應用 A.11 的輸出的 PSNR 為 47.3 dB，CLI 與應用進行相同的生成。
  - 時間是 M5 的 GPU 的，不是實機 M1~M4 的時間。
- **單元測試。** 在模擬狀態下 `h3_quant_tests` 透過（346,882 項。含行範圍讀取的核對）。
- **結果（int8 版，6 步，SSD 流式載入）。**

| 模型、參照 | 執行 | 整體 | 其中去噪 | 其中 VAE 解碼 | 峰值 | GGUF Q4_K_M 的模擬（A.9） |
|---|---|---|---|---|---|---|
| Ref2VA、圖像 | M5（CLI） | 315 s | 249 s | 54 s | 8.3 GiB | 308 s、8.1 GiB（M5 的 CLI） |
| Ref2VA、圖像 | M1~M4 相當 | 426 s | 232 s | 179 s | 10.0 GiB | 425 s、10.0 GiB |
| Ref2VA、圖像＋音訊 | M1~M4 相當 | 448 s | 258 s | 175 s | 10.0 GiB | 440 s、11.0 GiB |
| Ref2VA、影片 | M1~M4 相當 | 1,395 s | 569 s | 171 s | 11.0 GiB | 1,502 s、10.0 GiB |
| FL2VA、文字 | M1~M4 相當 | 417 s | 228 s | 176 s | 11.0 GiB | — |

  - 影片參照中，參照影片的 VAE 編碼花了 563 s（71~634 s）。
  - 時間與峰值與 GGUF 版的模擬幾乎相同。變慢的是沒有 TensorOps 的 VAE 解碼（約 M5 的 3.3 倍），去噪與 M5 幾乎相同。
- **動作。** 4 條均無錯誤生成了 124 幀。峰值為 10~11 GiB，預計可裝入 16GB 的 Mac（實機未確認）。
- **與 M5 的差異。**
  - FL2VA 的文字與應用的 SSD 流式載入（A.10）PSNR 34.0 dB，幾乎相同的畫面。音量也相同（平均 −29.8 dB）。
  - Ref2VA 的圖像與 M5 的 CLI（SSD 流式載入）PSNR 21.8 dB。人物、衣服、構圖相同，背景的窗框與告示板不同。
  - 圖像＋音訊與影片未製作 int8 版的 M5 SSD 流式載入，因此與常駐（A.11）比較：22.0 dB、16.5 dB。圖像＋音訊人物、構圖相同但衣服不同。影片人物與場所的種類相同，杯子的顏色與窗外不同。這是計算精度（常駐 int8，流式 BF16）與核心都不同的比較。
  - 與 GGUF 版的模擬（A.9）為 15.4~18.3 dB。
  - 按原尺寸看第 10、60、110 幀，4 條均無破綻。
  - 聲音的基頻中位數：圖像 237 Hz、圖像＋音訊 177.8 Hz（參照 172 Hz，與 M5 相同）、影片 197.5 Hz（與 M5 相同）。音量（平均 / 最大）：圖像 −16.8 / 0.0 dB、圖像＋音訊 −14.7 / 0.0 dB、影片 −18.6 / −0.5 dB，與 M5 在 1 dB 以內。
- **判定。** int8 版在 M1~M4 相當的 SSD 流式載入下，也能以 FL2VA 的文字生成，以及 Ref2VA 的圖像、影片、音訊參照執行。
- **未確認的事項。** 實機 M1~M4 的時間與記憶體（包括 16GB 的 Mac）、4、8 步（M5 的常駐在 A.13 中確認。模擬中未確認）、聽模擬的音訊、int8 版的 M5 SSD 流式載入下的圖像＋音訊、影片。
- **記錄。** `h3c/hyperflow-int8-ref2va-study/`（`run_emu.sh`、`runs-emu.log`、`emu/`、`audio_stats_emu.txt`、`compare_int8_emu_vs_m5.jpg`）。

### A.13 2026-11-11 int8 版的 4、8 步（僅測量）

- **方法。** 透過 H3MacPi 0.8.1（已公證的釋出版）的 API 生成了 6 條（M5 24GB，常駐，672×384、5 秒、seed 42，項目 HyperFlow-int8-steps-20261111）。請求與 GGUF Q4_K_M 的 4、8 步（A.6 的 HF4、HF8 的 talk-42、cat-42，Ref2VA 評估的 HF4-img、HF8-img）相同。GGUF 側使用 11 月 9、10 日的輸出。
- **時間與峰值（int8 版 / GGUF 版）。**

| | 4 步 | 8 步 |
|---|---|---|
| FL2VA 說話的學生 | 180 s、15 GiB / 168 s、18 GiB | 275 s、16 GiB / 267 s、17 GiB |
| FL2VA 貓 | 183 s、16 GiB / 176 s、17 GiB | 312 s、15 GiB / 261 s、17 GiB |
| Ref2VA 圖像參照 | 189 s、17 GiB / 184 s、17 GiB | 291 s、16 GiB / 280 s、18 GiB |

  - 時間比 GGUF 版長 5~12 s（不同日期的比較）。只有貓的 8 步長 51 s，僅一次，原因未調查。
- **動作。** 6 條均無錯誤生成了 124 幀。開啟的 DiT 是 int8 版的 FL2VA、Ref2VA。看第 10、60、110 幀，人物、貓、毛線無破綻。
- **與 GGUF 版的差異。**
  - 即使同一 seed 也會成為不同的畫面（PSNR 12.6~18.9 dB）。與 6 步相同。
  - 閃爍（相鄰幀亮度差的平均）int8 版更大。按說話的學生、貓、Ref2VA 的順序，4 步為 1.83、2.16、2.44（GGUF 1.03、1.12、1.42），8 步為 1.54、1.87、1.95（GGUF 1.24、1.63、1.43）。6 步（A.10、A.11 的輸出）也是 1.58、1.84、2.07 對 1.25、1.36、1.30。由於畫面（被攝體大小與動作）不同，不能斷定是量化的原因。
  - 音量（平均）在說話的學生上比 GGUF 小 2~7 dB，貓（僅環境音）大 8~21 dB。Ref2VA 在 1 dB 以內。
- **判定。** int8 版在 4、8 步也能執行。閃爍值比 GGUF 版大這一點，需要用多個 seed 與完整播放來確認。
- **未確認的事項。** 聽音訊、完整觀看影片、MUSIQ 等畫質指標、多個 seed、SSD 流式載入與 M1~M4 模擬下的 4、8 步、影片、音訊參照下的 4、8 步。
- **記錄。** `h3c/hyperflow-int8-steps-study/`（`runs.log`、`compare.py`、`compare.md`、`compare_steps.jpg`、`README.md`）。
