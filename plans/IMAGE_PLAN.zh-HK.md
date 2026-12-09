# 靜態圖像生成（MiniMax H3 Image）與畫廊 — 實現計劃

[English](IMAGE_PLAN.md) | 簡體中文 | [繁體中文](IMAGE_PLAN.zh-HK.md)

建立於 2026-11-14（基準提交 main 04ceaec）。本文把設計書《H3MacPi 靜態圖像生成與畫廊的實現計劃》（設計版 1.0，同日）對照 H3MacPi 的現行程式碼和上游分發包進行了具體化。設計書的方針（影片為初始模式、按用途明確模型名、圖像與潛在成對儲存、產品版不需要 Python）不變。改變的是推理側的工作範圍、VAE 的處理、圖像尺寸、潛在直接利用的定位。

- 官方程式碼：https://github.com/MiniMax-AI/MiniMax-H3-Image （sha `40850901`。沒有模型程式碼，只有 README 和 HTTP 客戶端示例）
- 官方權重：https://huggingface.co/MiniMaxAI/MiniMax-H3-Image （sha `5f904730`，合計 204 GB）
- ComfyUI 格式的權重：https://huggingface.co/Comfy-Org/MiniMax-H3-Image （sha `0bb149f5`）
- 基準實現：https://github.com/Anionex/h3-image-mlx （`eccdf321`，Apache-2.0。3 個 Metal 核心為 MIT）
- P-H3-Image：https://huggingface.co/PrunaAI/P-H3-Image-Comfy （sha `44a0fb73`），diffusers 版 https://huggingface.co/PrunaAI/P-H3-Image （sha `7f98acef`）
- 為確認演算法而閱讀的實現：diffusers main `43e30028`、ComfyUI master `eee59185`

本文中的“確定”是指：H3MacPi 的程式碼是直接閱讀的，上游是閱讀了相應提交的原始碼、配置和 safetensors 頭。程式碼未執行，權重本體未獲取。未驗證的點彙總在第 9 章。

## 1. 結論

1. **圖像 DiT 不需要移植，擴充套件現有 `h3_dit` 即可。** 官方 H3 Image 的 DiT 與影片版同形（50 層、hidden 5376、56 頭 × 128、張量名也相同），現有引擎已經能讀取曲線形式 AdaLN 和 ComfyUI INT8 + ConvRot。需要新增的只有“無音訊路徑”和“按步的 PDD 頭”。
2. **圖像 VAE 解碼器不是卷積而是 ViT 型**，與現有影片解碼器同系。把常量改為可變即可。
3. **文字編碼器與影片版是同一檔案**（sha256 一致）。共用的驗證已完成。
4. **官方模型是按 4MP 以上生成來設計的**，影片畫布上限（600,000 px）在該支援範圍之下。設計書的“1024 級初始尺寸”和“尺寸一致時直接利用潛在”，兩者都要由階段 0 的實測決定成敗。
5. **潛在直接利用放到最後。** 能省的只有 1 幀的 VAE 編碼，像素仍然需要供 Qwen 視覺編碼器使用。只有潛在的儲存從一開始就加入。

## 2. 已確定的事實

### 2.1 官方 H3 Image 的構成

**DiT**（`transformer/config.json`、diffusers `transformer_minimax_h3_image.py`）

- 50 層、hidden 5376、56 頭 × 128（內部 7168）、SwiGLU FFN 14336、token refiner 2 層、patch (1,2,2)、輸入輸出 24ch（行 96 維）、文字 5120 維、33.1B。`audio_enabled: false`，沒有音訊投影和輸出。
- 單流自注意力。列為 `[text | 參考圖像 | 生成圖像]`。
- 時間為 t = 1 − σ。沒有 guidance 嵌入。AdaLN 為 6 部分 × 5376 × 3 模態 = 96768 行，模態為圖像 0、文字 1。文字行使用與生成行相同的 t。參考圖像的行固定為 σ = 0.001。
- RoPE 為 3 軸。t 軸上文字為 0..N−1，參考為 N, N+1, …，生成圖像緊隨其後。h/w 按面積歸一化為 `(i/√(h·w) + (1 − n/√(h·w))/2)·32`。
- 輸出經過共享的 `final_layer.norm` 後，進入步 i 專用的頭 i。

**取樣器（PDD）**

- 固定 6 步，σ = 1.0, 0.9675236940383911, 0.8875485062599182, 0.75, 0.5327739119529724, 0.23200887441635132, 0.0。不乘 shift。沒有 CFG 和 negative prompt。
- 更新為 `x += (σ − σ_next)·v`（v 指向資料，F32）。初始噪聲為 F32 的 [1,24,1,H/16,W/16]。
- 頭的儲存在分發包中不同。官方 `pdd_fused_heads.safetensors` 為 `video_out.weight` F32 [6,96,5376] 和 `bias` [6,96]，是 6 個完整的頭。Comfy-Org 版為 `final_layer.video_out` [576,5376]，前 96 行是完整的頭，其餘 5 個是與第一個的差分（step k ≥ 1 為 head[0] + head[k]）。已與官方 6 個進行數值核對（附錄 A.1）。後設資料中有 `pdd_steps` 和 `pdd_sigmas`。

**文字編碼器**

- Qwen3-VL 32B 的 `hidden_states[50]`（無最終 norm），hidden 5120。不加聊天模板也不加特殊 token，直接對提示詞分詞，並在 4096 token 處截斷。
- 編輯時，為每個參考前置 `"Picture i: "`（無尖括號）和視覺塊。P-H3 和現有 H3MacPi 使用 `"<Picture i>: "`，格式不同。

**VAE**

- 編碼器與影片相同，是因果 3D CNN（[128,256,256,512,512,1024]，每段 2 層），使用 1 幀。潛在 24ch、空間 1/16，用 `latents_mean/std`（各 24 個值）歸一化。
- 解碼器是 2D ViT。24 層、16 頭 × 64 = 1024 維、4 個 register token + 1 個零 token、2 軸 RoPE（theta 100、rope_dim_ratio 0.5）、LayerScale、`proj_out` 768 = 3·16·16。輸出用 ImageNet 的 mean/std 反歸一化。
- 分塊解碼（256 px、重疊 64 px 以上）預設啟用。禁用後輸出會變化。

**解析度**

- 兩邊都是 32 的倍數。diffusers 預設為 2048×2048。低於 4MP 的指定，會先以相同縱橫比的 4MP 畫布生成再縮小。有效範圍約 4〜20MP，推薦 16MP。API 下限為 655,360 px，縱橫比 1:3〜3:1。
- h3-image-mlx 為 256〜4096，預設 1024²。

### 2.2 分發包

| 釋出方 | DiT | AdaLN | PDD 頭 | VAE | 文字 |
| - | - | - | - | - | - |
| MiniMaxAI/MiniMax-H3-Image | BF16 12 分片 66.28 GB、原格式鍵 | 稠密（`time_embedder` + 50 個投影） | 單獨檔案，完整 6 個 | F32 2.34 GB | BF16 14 分片 66.73 GB |
| Comfy-Org/MiniMax-H3-Image | 單檔案。bf16 40.2 GB / int8_convrot 21.0 GB / w4a8 12.5 GB | 曲線形式 `adaln_t_table` [1025,8] | DiT 內，開頭 + 差分 | fp16 1.17 GB | 與 `Comfy-Org/MiniMax-H3` 同一檔案 |

- 官方圖像版和影片版（`MiniMaxAI/MiniMax-H3`，sha `0919fb68`）中，`text_encoder/` 23 個、`tokenizer/` 4 個、`processor/` 7 個的大小和 sha256 全部一致。
- VAE 的 `latent_channels`、`latents_mean/std`、編碼器構成一致。編碼器權重已確認到 4 個張量（`encoder.conv_in.bias`、`conv_out.bias`、`norm_out.weight`、`quant_conv.weight`）的位元組一致。
- INT8 的物件是 50 個塊 × 4 個線性層（`qkv_proj`、`out_proj`、`fc1`、`fc2`）。格式為 `X.weight`（I8）、`X.weight_scale`（F32）、`X.comfy_quant`（`{"format":"int8_tensorwise","convrot":true,"convrot_groupsize":256}`）。token refiner 仍為 BF16。
- h3-image-mlx 預設使用 Comfy-Org 的 int8_convrot 版和 fp16 VAE，並把 sha256 和 revision 固定到 `weights.json` 中。

### 2.3 H3MacPi 的現狀（04ceaec）

**可以直接使用的部分**

- DiT 的常量和張量名相同：`H3_DIT_BLOCKS 50`、`H3_DIT_HIDDEN 5376`（`src/model/h3_dit_schedule.h`）、`condition_proj`、`token_refiner.blocks.{0,1}`、`rope.inv_freq`、`video_patch_proj`、`final_layer.{norm,video_out}`（`src/model/h3_dit_setup.c:48-63, 124, 584-596`）。
- RoPE 的空間位置公式相同：`h3_frame_grid`（`src/core/h3_host.c:298`）。
- 曲線形式 AdaLN：讀取 `adaln_t_table` 和 `blocks.N.adaln_proj.linear`（`src/model/h3_adaln_curve.c:31, 314`）。還有判斷來自 ComfyUI 的檢查點是否內建曲線的邏輯（`h3_adaln_curve_in_dir`）。
- ComfyUI INT8 + ConvRot：`src/io/h3_weights.c:571` 以後、`src/io/h3_quant.c:417` 以後。SSD 流式也能讀取（`src/model/h3_dit_weights.c:255`）。
- 純文字路徑：`h3_tokenizer_encode` → `h3_text_encode_bf16`（Qwen3-VL 的前 50 層，`src/core/h3.c:1185-1193`）。
- 自定義 sigma 序列：`h3_params.video_sigmas`（`include/h3.h:277`）和 Euler 更新。
- 參考條件的 `0.999·x + 0.001·noise`：`h3_augment_span`（`src/core/h3_conditioning.c:596`）。與上游的參考處理公式相同。
- 影片 VAE 解碼器是 ViT 型，分塊 256 px、重疊 64 px（`src/model/h3_video_vae.c:14-32`）。與圖像解碼器同系。
- 模型族表（`src/model/h3_model_family.c:14`）。在引擎側固定步數、驗證能力的現有機制。
- 參考素材的複製：`ProjectFiles.importReference`（`Projects.swift:494`）。表單輸入在儲存和生成時會自動匯入到 `references/`，失敗會留在 `failedReferenceImports`（`Projects.swift:1250-1274`）。
- 把生成物作為輸入的先例：`useVideoAsReference`（`Projects.swift:1404`）和 API `/api/project/use-as-reference`。
- 在不增加容量的情況下共享檔案的先例：新增 Ref2VA 時從 FL2VA 複製（`ModelAddRef2VA.swift:76`，APFS 克隆）。

**阻礙圖像生成的前提**

- `h3_load_dir` 要求 `FL2VA/transformer`、`FL2VA/video_vae/source`、`FL2VA/audio_vae`（`src/core/h3.c:104-109`）。
- `h3_generate` 拒絕少於 22 幀（`src/core/h3.c:466`）。`h3_layout_build` 拒絕 `frame_count < 5`（`src/core/h3_host.c`）。設計書的“不採用傳入幀數 1 的方法”根本通不過。
- DiT 以音訊為前提。無條件讀取 `final_layer.audio_out`（`src/model/h3_dit_setup.c:598`），並拒絕音訊行為零（`src/model/h3_dit.c:628`）。`h3_dit_forward` 和各 denoise 函式都把音訊潛在作為引數。
- 影片 VAE 解碼器的形狀由 `enum` 常量固定（`HIDDEN 2048`、`LAYERS 36`、`HEADS 32`、`ROPE_HALF 24`、`OUTPUT_PATCH 3·4·16·16`）。
- C 側沒有圖像寫出（`src/io` 中只有 `h3_av_read_image_f32` 和 MP4 寫出）。
- 應用的模型選擇只有一個：`activeModelID`（`ModelLibrary.swift:228, 234`）。每個視窗持有一個 `H3Engine`（`GenerationViewModel.swift:791`）。
- `ProjectDraft` 是秒數、步數、計算方式等為必填鍵的影片專用結構（`Projects.swift:67-83`）。
- 項目的生成物列表是根目錄下的 `*.mp4` 和同名 `.json`（`ProjectFiles.videos`、`Projects.swift:635`）。空的無題項目判斷是 `containsVideo`（`Projects.swift:620`），呼叫方是啟動時的清理（`Projects.swift:397`）和關閉時（`Projects.swift:1020`）。
- 影片畫布上限為 600,000 px，邊為 256〜1344（`GenerationModels.swift:54-56`）。預設最大為 960×544 和 768×768。
- 項目登記簿只有“最近項目”10 條（`ProjectStore.maxRecents`、`Projects.swift:256`）。

## 3. 從設計書改變的點

| 設計書 | 變更 | 理由 |
| - | - | - |
| §3 從 h3-image-mlx 移植圖像固有處理 | 在現有 `h3_dit` 中加入無音訊路徑和 PDD 頭。h3-image-mlx 只作為數值比較的基準使用 | DiT 同形，載入器也已支援（2.3） |
| §3 官方圖像用 2D 解碼器做專用實現 | 把影片解碼器（`h3_video_vae.c`）的形狀改為可變並共用。不經過時間方向的分塊處理 | 兩者都是 ViT 型。差異只有層數、維度、RoPE 比、輸出 patch |
| §8 在 `src/model` 中新增圖像 DiT | 新檔案僅限於 PDD、佈局、圖像用入口 | 同上 |
| §11 驗證編碼器檔案共用 | 官方分發包已由 sha256 一致確定。匯入時確認一致後複製 | 2.2 |
| §4 初始圖像尺寸為 1024 級 | 在階段 0 比較 1024² 和 2048² 後決定。預設候選是 2048²（官方預設）和 1024²（h3-image-mlx 預設） | 官方對低於 4MP 的尺寸以 4MP 生成後縮小 |
| §6、§10.1 尺寸一致時直接利用潛在（512×512、672×384） | 在階段 0 確認“以影片尺寸生成的圖像是否可用”後再決定是否著手。階段順序放在整合之後 | 影片畫布在官方支援域（655,360 px 以上）之下 |
| §9 階段 3（潛在傳遞）→ 階段 4（整合） | 先整合，後做潛在傳遞 | 效果小，前提未確定 |
| §2 P-H3-Image 是 H3 派生的圖像模型 | 作為影片 FL2VA 的派生處理。DiT 使用帶音訊分支的現有路徑 | 5.6 |
| §7 與舊應用的相容是另一個問題 | 追加鍵設為可省略，舊版也能開啟。不過舊版啟動時清理會刪除資料的問題要加入對策 | 第 7 章 |

## 4. 最初支援的分發包

**把 Comfy-Org 的 int8_convrot 版 DiT（21.0 GB）+ fp16 VAE（1.17 GB）+ 現有影片模型的文字編碼器**作為最初物件。

- 直接對應現有載入器的格式（單一 safetensors、INT8 + ConvRot、曲線形式 AdaLN）。
- 基準實現的 h3-image-mlx 使用相同檔案，因此可以直接比較各階段輸出。
- 官方 BF16（66 GB、稠密 AdaLN、按頭分檔案）在此之後。應該能套用現有稠密 AdaLN 路徑和 int8 注意力快取生成，但 PDD 頭的讀取方式不同。
- w4a8（`asym_w4a8_int8`、16 值碼本）現有載入器沒有，因此不在範圍內。

模型資料夾採用與影片模型不同的佈局（例如 `image/transformer/`、`image/vae/`、`text_encoder/`、`tokenizer/`）。不偽裝成 `FL2VA/`。`ModelDetailView.swift` 和 `ModelManagerView.swift` 根據有無 `FL2VA`/`Ref2VA` 決定顯示，因此要拆成按用途的檢查。

## 5. 實現階段

### 階段 0：固定基準與早期確認

先完成決定是否著手以及範圍的確認。

1. **載入器**（已完成，附錄 A.1）：用 `h3_gguf_inspect`（`include/h3.h:637`）和權重儲存開啟 Comfy-Org int8_convrot 版 DiT 的頭。記錄現有曲線讀取是否接受 `adaln_t_table` [1025,8]，以及 `final_layer.video_out` [576,5376] 和 `audio_patch_proj` 缺失會在哪裡停止。
2. **尺寸與質量**（已完成，附錄 A.2）：用 h3-image-mlx 以相同提示詞和 seed 生成 768×768、960×544、1024²、2048² 並比較。要決定的事：圖像模式的預設尺寸、預設、是否把以影片尺寸生成作為“影片起始圖像用”提供。
3. **基準輸出**（已完成，附錄 A.3）：為比較儲存 token 序列、初始噪聲（用檔案共享。numpy PCG64 的 F32 正態隨機數與 `h3_rng` 不一致）、文字嵌入、refiner 輸出、各步潛在、最終潛在、解碼圖像。h3-image-mlx 會按階段寫 `embedding.safetensors`、`latent.safetensors`，就用它們。
4. **許可證**（已完成，附錄 A.4）：閱讀圖像版的 LICENSE 和 NOTICE，確定物件地區、標示義務、再發布條件（第 8 章）。

完成條件：1〜4 的結果進入本文附錄，預設尺寸和潛在直接利用的處理已決定。

### 階段 1：應用的基礎

不必等待推理即可著手。把現有圖像檔案作為“已生成圖像”匯入，走通一輪。

狀態：已實現（分支 `image-phase1`，2026-11-15）。結果以及相對下述記述的變更點在附錄 B。

**模式與草稿**

- 在 `GenerationModels.swift` 中新增 `GenerationKind { video, image }`。`CreationMethod.image`（`GenerationModels.swift:275`，“輸入圖像製作影片”）的名稱和含義都不變。
- 圖像用的尺寸型別與 `SizeProfile` 分開建立（`ImageSizeProfile`）。`AspectShape` 共用。不引入 2 倍放大和 `customMaxPixels`。
- 在 `ProjectFile`（`Projects.swift:126`）中新增可省略的 `generationKind: String?` 和 `imageDraft: ImageDraft?`。`ImageDraft` 是提示詞、模型 ID、尺寸、seed、張數。不改 `ProjectDraft`。`version` 仍為 1。
- 在 `GenerationViewModel` 中新增 `generationKind` 和圖像用的公開狀態（`imagePrompt` 等），並編寫 `currentDraft`/`applyDraft`（`Projects.swift:677, 714`）的圖像版。把 `requestGenerate`（`Projects.swift:824`）和 Enter、生成按鈕（`CreationFormView.swift:473, 767`）按當前模式分流。

**模型選擇**

- 在 `H3ModelEntry`（`ModelLibrary.swift:67`）中新增可省略的 `kind: String?`（nil 為影片）。已儲存的列表可以原樣讀取。
- 在 `ModelLibrary` 中新增 `activeImageModelID`（UserDefaults 的另一個鍵）。`activeModel` 仍用於影片。
- 影片用和圖像用分別持有引擎。`loadModel`（`GenerationViewModel.swift:791`）仍用於影片，圖像用引擎在圖像模式首次需要時建立。

**提示詞欄**

- 在 `CreationFormView.swift` 的 `promptSection`（465 行）工具欄開頭放置 `video`/`photo` 選單和模型名 chip。使用 `composerChip`（684 行）。
- 圖像模式下不顯示 `topRow` 的“製作方法”、`imageInputSection`、`continuationSection`、`lipSyncSection`、`durationMenu`、`sizeMenu` 的 2 倍放大、`continueButtons`。`batchMenu` 改為張數（初始為 1）。
- `statusText` 的估算和 `validationMessage`（`GenerationViewModel.swift:994`）增加圖像分支。未匯入模型時顯示“新增圖像模型”。
- 預設（`SettingsPresets.swift`）仍只針對影片設定。

**儲存**

- 放置 `images/<yyyyMMdd-HHmmss_seedN>.png`、同名 `.json`（`ProjectImageRecord`）、`.latent.safetensors`。命名規則與 `videoBaseName`（`Projects.swift:604`）一致。
- 寫入使用臨時名，PNG 和記錄都齊全後再移到最終名。只有潛在儲存失敗時保留圖像，並在記錄中寫 `latent: nil` 和理由。
- `ProjectImageRecord` 的項目：assetID、PNG 的雜湊、模型（顯示名、釋出方、revision、權重指紋）、提示詞、seed、步數、sigma 序列、生成時的像素尺寸、潛在尺寸、latentSpaceID、歸一化的標識、dtype、佈局、生成時間、應用版本。
- 把 `containsVideo` 替換為“是否有生成物”（mp4，或 `images/` 中的 PNG），並修正兩個呼叫方。排除 `references/` 的處理保持不變。
- AI 生成標示：影片用 `GenerationMetadata.tag` 新增（`GenerationViewModel.swift:1467`）。在 `GenerationMetadata.swift` 和 `AIDisclosure.swift` 中新增 PNG 用的嵌入。

**畫廊與傳遞**

- 把 `ProjectVideosSheet`（`ProjectViews.swift:333`）、`VideoThumbnail`（682 行）、`VideoNode`（727 行）擴充套件為並排顯示圖像和影片的 `GalleryAsset`。影片的父子關係（拼接片段）保持 `VideoNode` 的處理。
- 縮圖延遲生成縮小圖像，作為可再生成的快取放在 `images/.thumbnails/`。
- 在 `PreviewPane.swift` 中新增圖像顯示。`resultURL` 以影片為前提，因此把顯示物件按圖像和影片分開。
- 傳遞與 `useVideoAsReference` 同形，有 3 種。
  - 從此圖像製作影片：`generationKind = .video`、`creationMethod = .image`、`imageInputMode = .firstLastFrame`、`firstFramePath = 圖像`。影片提示詞為空時填入圖像提示詞。不開始生成。
  - 用作最後一張圖像：`lastFramePath = 圖像`。
  - 新增為參考圖像：`imageInputMode = .referenceImage`，新增到 `referenceImages`。沒有 Ref2VA 時引導到 `ModelAddRef2VA`。
- 其他項目的圖像也一樣，複製到 `references/` 由現有自動匯入完成。為使用潛在的情況，讓 `importReference` 也一起復制同名的 `.latent.safetensors` 和記錄。
- 在影片記錄（`ProjectVideoRecord`、`Projects.swift:139`）中新增可省略的 `sourceImage`（原圖像的 assetID）。
- “所有項目”在初始版中限於最近項目和 `~/Movies/H3MacPi` 直下。新設登記簿是第 9 章的未確定事項。

**API 與本地化**

- 在 `/api/generate` 中新增 `kind`，或新設 `/api/generate-image`，並在 `/api/result/image`、`/api/project` 的列表中新增圖像（`GenerationViewModel+API.swift`）。更新 `docs/API.md` 和 `docs/API.md`。
- 文案新增到 `Packaging/ja.lproj` 和 `Packaging/en.lproj` 的 `Localizable.strings`。

完成條件：用現有圖像，模式往返、儲存、畫廊、向影片的傳遞走通一輪。舊項目作為影片開啟。只有圖像的無題項目在重啟後仍保留。（已滿足。附錄 B.2）

### 階段 2：官方圖像推理

按能小步確認的順序推進。各階段與 h3-image-mlx 的階段輸出比較。

狀態：從文字到圖像已實現（分支 `image-phase2`，2026-11-15）。結果、相對下述記述的變更點、留下的內容在附錄 C。

**2a. 圖像 VAE 解碼器**

- 把 `h3_video_vae.c` 的 `enum` 常量（`HIDDEN`、`LAYERS`、`HEADS`、`FFN`、`ROPE_HALF`、`OUTPUT_PATCH`）改為由讀取的配置決定的結構體值。影片為 36 層、2048、32 頭、輸出 3·4·16·16，圖像為 24 層、1024、16 頭、輸出 3·16·16，RoPE 比 0.5。
- 圖像用入口（`h3_image_vae_decode`）接收潛在 [24,H/16,W/16]，不經過時間方向的分塊（`CHUNK_LATENT_TIME`、`FIRST_CHUNK_FRAMES`）而直接跑分塊。
- 確認：放入上游的 `latent.safetensors` 輸出 PNG，與上游的解碼比較。影片側用 `tests/test_real_video_vae.c` 和 `tests/test_semantic_vae.c` 看回歸。
- 確認 fp16 的 VAE 檔案能否展開為 F32 讀取（現有為 F32 的 `video_vae/source`）。

**2b. 文字**

- 現有純文字路徑直接使用。已確認不加特殊 token，以及用該路徑的嵌入圖像 DiT 能正確工作（附錄 A.3）。`h3_tokenizer_encode` 不截斷，因此在圖像用入口加入 4096 token 的上限。
- 已與上游的 `embedding.safetensors`（BF16、[tokens,5120]）核對（附錄 A.3）。逐 token 的相對誤差中位數略低於 5%，餘弦相似度中位數 0.999，差異大半來自權重量化形式（Q4_K_M 與 int8）。DiT 以後的比較直接把基準嵌入作為輸入使用。

**2c. 圖像 DiT**

- **佈局**：在 `h3_layout_spec` 中新增圖像用的構建方式（text、參考圖像、生成圖像 1 張、無音訊）。位置使用 `h3_frame_grid`，t 軸從 text_len 開始。以與 `tests/test_plan.c` 相同的形式編寫主機側單元測試。
- **無音訊路徑**：按 profile 關閉 `audio_patch_proj` 和 `final_layer.audio_out` 的讀取、音訊行的分配、`h3_dit_forward` 的音訊輸入輸出。`h3_dit.c` 中有 227 處、`h3_dit_setup.c` 中有 85 處 `audio`，這裡是階段 2 最大的工作。先只加入“允許音訊行為零”的變更，確認影片迴歸（`tests/test_real_dit.c`、`tests/test_determinism.c`、`tests/repro_check.c`）不變後再載入圖像。
- **AdaLN**：以圖像條件（`visual_condition` 僅在存在參考圖像時，`audio_condition` 為 0）呼叫 `h3_dit_schedule_precompute_curve`。用 `h3_dit_schedule_row_map` 確認文字行使用與生成行相同的 t、參考行使用 σ = 0.001 的行。
- **匯入時的判別**：`h3_gguf_inspect` 會把圖像 DiT 報告得與影片 H3 DiT 相同（附錄 A.1）。根據沒有 `audio_patch_proj.weight`、`final_layer.video_out.weight` 的行數是 96 的倍數（96 × 步數）、`config` 後設資料的 `pdd_steps` 來判別為圖像用，並放入 `h3_gguf_info`。影片模型的匯入入口拒絕圖像 DiT。
- **PDD 頭**：把 `final_layer.video_out` 作為 [steps,96,5376] 讀取，按步選擇。Comfy-Org 形式在持有時展開為 head[0] + head[k]。官方 `pdd_fused_heads.safetensors` 作為完整的頭讀取。新檔案 `src/model/h3_pdd.c`。
- **sigma 序列**：使用檢查點的 `pdd_sigmas` 後設資料。沒有則用 2.1 的固定值。
- **族**：在 `h3_model_family.c` 中新增 `H3_FAMILY_H3_IMAGE`（步數只有 6，能力為 `H3_CAN_ATTENTION_CACHE | H3_CAN_ADALN_CURVE`），並在引擎側拒絕 reuse、層跳過、re-noise、音訊 shift、自定義 sigma。LoRA 後續再做。

**2d. 入口與 Swift 側**

- 在 `include/h3_image.h` 中放置 `h3_image_ctx`、`h3_image_load_dir`、`h3_image_params`（寬、高、seed、進度、中止標誌、潛在儲存目標、初始噪聲替換）、`h3_image_generate`。結果為 RGB8 緩衝和歸一化後的潛在。不加入 `h3_params`。
- 為圖像編寫記憶體預判（相當於 `h3_plan_generation`）。2048² 時 token 數為圖像 4096 + 文字。
- 在 `H3Engine` 模組中新增 `H3ImageEngine.swift`。在模組內共享 `H3Engine.workQueue`（`H3Engine.swift:470`，現為 `private static`），避免與影片、快取生成、RefMod 提取重疊。App Nap 抑制、autorelease pool、“GPU 清理完成後再關閉流”的順序（`H3Engine.swift:667-792`）保持一致。
- 決定進度的階段名，並在 `ProgressEstimator.swift:50` 的表和 `TimingCalibration` 的鍵中新增圖像用項。
- PNG 在 Swift 側用 ImageIO 寫出。

完成條件：以基準輸入各階段與基準一致（在區分 BF16 舍入和 INT8 量化差異之後）。M5 24GB 上生成、中止、再生成透過，中止後不殘留 GPU 分配。影片迴歸不變。

### 階段 3：整合

狀態：已實現（分支 `image-phase3`，2026-11-15）。結果和留下的內容在附錄 D。

- 多視窗、API、影片生成、圖像生成、放大不同時執行。
- 模型管理：圖像用的匯入嚮導（`ModelDownloadWizardView.swift`、`ModelDownloader.swift`）。影片模型已匯入時，確認文字編碼器和分詞器的 sha256 後複製，並從容量估算中扣除。刪除（`ModelRemoval.swift`）確認來自其他 profile 的引用。
- 生成中的圖像模型權重在切換到影片時不殘留。
- 項目移動（`ProjectMove.swift`）和刪除時，`images/`、潛在、縮圖一起移動。
- 在 `THIRD_PARTY_NOTICES.md` 和模型匯入畫面中新增模型、權重、實現的出處和許可證。
- 透過設計書 §10.3 的迴歸項目。

### 階段 4：潛在傳遞（有條件）

狀態：實現入口並比較後，決定預設不使用（分支 `image-phase4`，2026-11-15）。結果在附錄 E。

在階段 0 的第 2 項確認“以影片尺寸生成的圖像可用”時著手。

- 能省的只有起始、結束圖像的 VAE 編碼（`h3_pooled_video_encode`、`src/core/h3.c:1068`）。估算為 768×768 約 8 秒（參照影片的實測係數 14.2 µs/pixel-frame，`GenerationViewModel.swift:583`。單幀另行測量）。Qwen 視覺編碼器需要相同像素（`src/core/h3.c:1104-1113`），因此圖像讀取仍保留。相同輸入的第二次以後，現有條件快取（`H3_CACHE_CONDITIONING`）生效。
- 入口：在 `h3_params` 中新增 `first_frame_latent`/`last_frame_latent`（safetensors 的路徑），代替 `h3_pooled_video_encode` 讀取後傳給 `h3_dit_patchify_video`。潛在網格與 `h3_latent_canvas(render_width, render_height)` 不一致時落回像素路徑。條件鍵中加入潛在檔案（`h3_conditioning_key`、`src/core/h3_conditioning.c:376`）。
- 讀取參考 RefMods 的 safetensors 檢查（`src/model/h3_refmod.c`），但路徑分開。不放入 `.h3lt`。
- Ref2VA 的參考，因為參考用畫布（`h3_reference_image_canvas`）與影片尺寸不同，從一開始就不在範圍內。
- 上游的參考編碼是從 posterior 取樣（seed 42 固定），不會與 H3MacPi 的編碼器得到相同值。按設計書 §10.1 的步驟記錄生成潛在與重新編碼潛在的差。

即使不採用，也保留階段 1 的潛在儲存（可用於圖像編輯和再解碼）。

### 階段 5：圖像編輯（參考圖像與提示詞）

狀態：已實現（分支 `image-phase5`，2026-11-15）。結果以及相對下述設計變更的點在附錄 F。按使用者指示，先於 P-H3-Image 進行。

傳入 1 張以上參考圖像，並在提示詞中寫明修改方法，就會生成 1 張修改後的圖像。H3 Image 的同一 DiT 直接執行編輯（不需要單獨模型或 LoRA）。

**模型側的動作**（閱讀 h3-image-mlx `eccdf32` 的 `vision.py`、`ref_vae.py`、`dit.py`。數值在 5a 確認）

- 參考圖像透過兩條路徑進入。
  - **文字側**：對每個參考排列 `"Picture i: "`、視覺開始 token、Qwen3-VL 的視覺 token、視覺結束 token，最後放置提示詞（在 4096 token 處截斷）並透過文字編碼器。視覺 token 由短邊對齊到 1024 的圖像（邊為 32 的倍數）生成。正方形為 1024 個。DeepStack 的 3 層追加到語言層 0、1、2 之後。視覺區間（含邊界 token）使用 DiT 的模態標籤 0，文字使用 1。
  - **DiT 側**：把參考圖像經 VAE 編碼得到的潛在，按與生成圖像相同的形式 patch 化後排列到列中。短邊限制在 1024〜2048（小圖像放大到 1024，大圖像縮小到 2048，邊為 32 的倍數）。行加上 `r·0.999 + noise·0.001` 的噪聲，AdaLN 使用 t = 0.999 的行（模態 0）。位置的時間軸為 `text_len + i`，生成圖像為 `text_len + 參考數`。
- 列為 `[text（含視覺 token）| 參考 1 | … | 參考 n | 生成圖像]`。最終層只讀取生成圖像的行。
- 上游最多接受 16 張參考（PNG、JPEG、WebP，縱橫比約到 12.25）。在提示詞中像 `<Picture 1>` 這樣引用（例：`Edit <Picture 1>. Replace the white cup with the bird from <Picture 2>. Keep the teapot and table.`）。

**與引擎現有部件的對應**

| 上游 | H3MacPi | 差異 |
| - | - | - |
| `vision.visual_features` | `h3_vision_encode_bf16`（1 幀） | 同一視覺塔。影片 Ref2VA 在使用 |
| `vision.prepare_prompt` | `h3_multimodal.c` 的 Ref2VA 用組裝 | 標籤為 `"<Picture n>: "`。為圖像新增 `"Picture n: "` 的入口。位置和標籤的新增方式相同 |
| `ref_vae.encode_reference` | `h3_video_vae_encode`。圖像 VAE 的檔案中包含編碼器，118 個張量全部與影片 VAE 位元組一致（2026-11-15 確認） | 上游從 posterior 取樣（seed 42 固定）。引擎使用平均值。分塊切法也比較 |
| 參考行的噪聲 | 為圖像編寫與 `h3_augment_conditions` 相同的公式 | 隨機數用 `h3_rng`。0.1%，不要求與上游相同的值 |
| 列與位置 | `h3_layout_build` 的 `H3_LAYOUT_REF_IMAGE` | 相同（每個參考時間軸前進 1） |
| 條件的 AdaLN 行 | `h3_dit_schedule` 的 visual condition（0.999） | 相同 |
| DiT | `h3_dit_load_conditioned` 和 `h3_dit_forward_image` | 首次讓圖像模型透過帶條件的讀取 |

**階段**

- **5a 基準**：在上游執行編輯，儲存文字嵌入和標籤、參考潛在、各步潛在（1024×1024、seed 固定、參考 1 張和 2 張）。讓 `tools/image_phase0/` 的工具能傳入參考。
- **5b 引擎**：在 `h3_image_params` 中新增參考（路徑陣列）。在 `h3_image.c` 中連線視覺編碼、`"Picture n: "` 組裝、參考 VAE 編碼、噪聲、帶條件的 DiT。進度中加入“視覺”“參考編碼”。參考短邊上限作為引數（預設與上游相同為 2048）。
- **5c 比較**：比較文字嵌入（含視覺）、參考潛在、DiT 每步輸出與基準。合格判定與階段 2 一樣按步（第 6 章）。在 M5 24 GB 上測量時間和記憶體，決定參考大小的預設值。
- **5d 應用**：圖像模式中加入參考圖像列表（新增、排序、移除）。畫廊和預覽的圖像加“編輯”（把該圖像作為參考 1 進入圖像模式）。有參考時輸出尺寸給出與參考 1 縱橫比一致的候選。提示詞欄加插入 `<Picture n>` 的按鈕。記錄（`ProjectImageRecord`）中保留參考列表（項目內檔案、SHA-256、原圖像 ID）。API 為 `/api/generate` 的 `kind: "image"` 加 `references`，`/api/project/use-image` 加 `as: "edit"`。
- **5e 潛在直接利用（測量後決定）**：參考是應用生成的圖像，且潛在網格與參考畫布一致時，可以用儲存的潛在代替 VAE 編碼（使用階段 4 的讀取）。階段 4 中生成時的潛在與重新編碼的潛在相差 17〜21%。編輯中“保持參考原樣”很有效，因此比較結果後決定預設值。

**預先決定的事**

- 有 1 張以上參考就編輯，沒有則從文字生成。不增加製作方法的切換。
- 參考檔案複製到項目中持有（與影片參考相同處理）。使同樣的編輯能從記錄重做。
- 上限與上游一樣為 16 張，但時間和記憶體隨張數和大小增加。根據 5c 的實測，給出在這臺 Mac 上推薦的張數和大小。
- 編輯結果也加入與生成圖像相同的 AI 生成標識。即使原圖是照片，輸出也是生成物。

### 階段 6：收尾

狀態：已實施（分支 `image-phase6`，2026-11-15）。結果在附錄 G。按使用者指示先於 P-H3-Image 進行，本次省略了畫面操作確認。

處理階段 5 之前留下的項目中釋出前需要的部分。

- **記憶體與 token 數的預判**：生成前估算文字和 DiT 的 token 數、各階段記憶體，拒絕放不下的請求。影片用的估算（`h3_plan_compute`）也用於圖像。
- **圖像模式的 seed 輸入欄**。
- **編輯的追加驗證**：參考 3 張、非正方形參考、小於 1024 的參考。
- **面向使用者的指南**（`docs/GUIDE*.md`）中加入靜態圖像和編輯的說明。
- **英文顯示和釋出構建**的確認。
- 不進行畫面操作（按鈕、右鍵、檔案選擇）的確認。

### 階段 7：速度

狀態：已實施（分支 `image-phase7`，2026-11-15）。結果在附錄 H。按使用者指示先於 P-H3-Image 進行。

圖像 DiT 僅靠 SSD 流式，1024×1024 的 1 張約需 60 秒（其中去噪 49 秒）。上游 README 稱，給流式加入預讀和非同步執行後，1024×1024 為 23.6 秒（M5 Pro）。

- 先測量明細，找出時間花在哪裡。
- 如果權重展開（把 ComfyUI 的 int8 + ConvRot 按塊、按步恢復為 BF16 的處理）成為固定成本，就加入與上游一樣保持 int8 計算的路徑。
- 用與階段 2 相同的逐步比較，確認輸出落在與基準相同的範圍。
- 不改變影片路徑。

### 階段 8：P-H3-Image

狀態：從文字生成和編輯（最多 8 張參考圖像）已實現（分支 `image-phase8`，2026-11-15）。結果在附錄 I。提示詞上取樣器未支援。

- **由來**：不是 H3 Image（2026-11-10 釋出），而是影片 FL2VA 的派生（10-28 釋出）。README 稱，把附帶的 LoRA（rank 128、qkv 為 384、2.0 GB）以強度 1.0 作用於影片 FL2VA 的 DiT 就得到 P-H3-Image。本體是否就是 FL2VA 與 LoRA 的合併尚未確認。
- **DiT**：有音訊分支（`audio_patch_proj`、`final_layer.audio_out`），頭為單一 [96,5376]，曲線形式 AdaLN `adaln_t_table` [4097,16]。列為 `[text | refs | audio | image]`，音訊潛在 2 個 × 2ch 同時去噪後丟棄。接近現有影片路徑。
- **取樣**：8 步，無 CFG，σ = 1.0, 0.984753, 0.967905, 0.951688, 0.925372, 0.881923, 0.810083, 0.528718, 0.0。
- **文字**：Qwen3-VL-4B（36 層、hidden 2560）。連線 `hidden_states[13,19,25,31,36]`（12800），標準化，Linear 到 5120，反標準化，並把開頭 token 替換為 `sink_embedding`。這裡是新實現。
- **VAE**：編碼器與影片相同。解碼器為 36 層、2048 維的 2D（`proj_out` [768,2048]），維度與現有影片解碼器相同。
- **分發**：單一 safetensors。bf16 / int8_convrot / w4a8。int8_convrot 為 DiT 21.2 GB、文字 5.1 GB、VAE 3.1 GB。
- **許可證**：影片版的 MiniMax H3 Community License。
- **解析度**：預設 2912²，推薦 8MP。

在官方模型完成後，比較 4B 編碼器帶來的負載差異和質量，決定優先順序。

### 階段 9：以更小的形式匯入 P-H3-Image

狀態：已實施（分支 `image-phase9`，2026-11-15）。結果在附錄 J。

- 把文字編碼器和 VAE 改為 int8 版（ComfyUI 的 int8 + ConvRot），把匯入量從約 36 GB 降到約 29 GB。
- 面向已安裝影片模型的使用者，新增把附帶的 LoRA（2 GB）作用於該 FL2VA DiT 的匯入（約 10 GB）。

## 6. 驗證

遵循設計書 §10。按程式碼補充的點：

- 單元測試按現有排列放在 `tests/`：`test_image_layout.c`（位置和段）、`test_pdd.c`（頭的展開和 sigma）、`test_real_image_vae.c`、`test_real_image_dit.c`（與基準潛在比較）。加入 `Makefile`。
- 初始噪聲用檔案共享。應用的 seed 使用 `h3_rng`，不要求與上游得到相同圖像。
- 最終圖像的一致不用於合格判定。文字嵌入不到 2% 的差，會讓 6 步後的潛在偏差 25〜37%，變成不同構圖（附錄 A.3）。DiT 放入基準嵌入和初始噪聲，用第 1 步輸出比較；第 2 步以後放入基準的“前一步潛在”，逐步比較。
- 影片迴歸在加入無音訊路徑和 VAE 可變化的每個時點執行 `tests/repro_check.c` 和 `tests/test_determinism.c`。
- 速度和記憶體按模型讀取、文字、DiT、VAE 解碼、儲存分開測量，使用 M5 24GB。VAE 解碼在 2048² 時分塊數增加，因此另行觀察。

## 7. 風險

- **與舊版並用會導致資料消失。** 舊版啟動時會刪除不含 mp4 的無題項目（`sweepEmptyUntitledProjects`、`Projects.swift:397`）。新版建立的只有圖像的無題項目，只要啟動一次舊版就會消失。對策：新版把無題項目的存放位置放到另一個資料夾。僅改資料夾不夠，還改了 `project.json` 的標記（附錄 B.1）。
- **用舊版開啟新格式並儲存會丟失圖像草稿。** 追加鍵可省略，舊版也能開啟，但舊版重寫 `project.json` 時 `imageDraft` 會消失。`images/` 中的檔案保留。
- **無音訊路徑的變更波及影片。** 變更僅限於“允許音訊行為零”，不分支影片程式碼路徑。
- **低解析度下的質量。** 會在官方支援域之外使用。在階段 0 決定。
- **許可證差異**（第 8 章）。

## 8. 許可證

- **程式碼**：h3-image-mlx 為 Apache-2.0。3 個 Metal 核心為 MIT（Copyright (c) 2026 David Dalcu，來自 ddalcu/mlx-serve）。作為數值比較基準使用的範圍內沒有引入。遷移公式或常量時，把相應檔案的標示加入 `THIRD_PARTY_NOTICES.md`。
- **官方圖像模型**：MiniMax-H3-Image Community License。與影片版是不同的契約。閱讀正文後確定的內容在附錄 A.4。要點是：在物件外地區（EU、英國、韓國、美國）權重和輸出都不能使用；年收入超過 100 萬美元或提供託管服務需要事先許可（影片版為 2,000 萬美元）；分發權重時要附上契約副本和 NOTICE；商用 UI 中顯示“MiniMax-H3-Image”；向第三方提供生成功能的產品需要通知使用限制並採取防濫用措施。
- **P-H3-Image**：影片版的 MiniMax H3 Community License。Qwen 來源的部分為 Apache-2.0。
- 應用的連結只有影片模型的（`AppMenus.swift:10-11`）。新增圖像模型許可證的連結和匯入時的顯示。
- **V 章第 5 項（對策與舉報視窗）的處理**：2026-11-15 確認了公開資訊（附錄 A.5）。沒有找到官方見解要求本地執行的釋出應用強制加入過濾器或遠端監控。也沒有明言不適用的內容。H3MacPi 的方針是做到匯入時的同意、使用條件的顯示、聯絡方式的明示，不加入過濾和監控。聯絡方式放在哪裡由使用者（釋出者）決定。

## 9. 未驗證、未確定

| 項目 | 確認方法 |
| - | - |
| DiT 音訊依賴的深度（`h3_dit.c`、`h3_dit_block.c` 整體未讀） | 在階段 2c 開頭估算“允許音訊行為零”變更的差異 |
| 4096 token 的截斷。`h3_tokenizer_encode` 不截斷（不加特殊 token 已在附錄 A.3 確認） | 在階段 2b 的圖像用入口加入上限 |
| 相同權重下 H3MacPi 與上游文字路徑的比較。附錄 A.3 的比較權重格式不同（H3MacPi 為 Q4_K_M 的 GGUF，上游為 int8_convrot），因此不能斷言差異只來自量化形式。引擎的文字編碼器不讀取 int8_convrot | 需要時，用 Python 製作以浮點計算 Q4_K_M 權重的參照，或給引擎加入 int8_convrot 文字編碼器的讀取後比較 |
| 圖像模型使用的文字編碼器分發。若按共用影片模型 GGUF 的前提（階段 3），嵌入與上游相差約 5%，相同 seed 也會得到與上游不同的畫面。質量差異目視看不出（附錄 A.3） | 在設計匯入嚮導時決定。也一併決定對沒有影片模型的使用者獲取什麼 |
| 預設圖像尺寸、上限、預設。附錄 A.2 的提案（預設 1024²、上限 2048 級）基於 2 提示詞 × 1 seed 的目視 | 追加豎長、極端縱橫比、全身人物、細小文字來看。4096 級在 M5 24GB 上實測 |
| 是否啟用潛在直接利用。前提（影片尺寸的圖像可用）已在附錄 A.2 滿足 | 階段 4 的質量比較 |
| 潛在的 F16 儲存 | 以 F32 為基準比較誤差和容量。2048² 的 F32 約 1.5 MB，因此不急 |
| 所有項目索引的持有方式 | 初始版為最近項目和預設資料夾。新設登記簿需另行設計，包括外部磁碟斷開和移動後的恢復 |
| 啟用量化的舍入（上游為 `mx.round`，是否 half-even 未確認） | INT8 路徑的數值比較出現差異時確認 |
| P-H3 本體是否與 FL2VA + LoRA 的合併一致、最大 token 長 | 已完成（附錄 I.1）。與合併在 bf16 的 1 個刻度以內一致。上游不截斷 |

## 附錄 A. 階段 0 的結果

### A.1 載入器（2026-11-14，分支 `image-phase0`）

**物件與方法**

- `Comfy-Org/MiniMax-H3-Image` `0bb149f5` 的 `diffusion_models/minimax_h3_image_pruned_int8_convrot.safetensors`（20,979,314,802 位元組、978 個張量）。
- 本體 21.0 GB 未獲取。只取回頭（102,800 位元組）以及除塊和 refiner 的大矩陣之外的全部張量（170 MB、205 個區間），其餘作為空洞，用同樣大小的稀疏檔案試驗。**沒有讀取 INT8 塊權重和 refiner 矩陣的內容。**
- 檢查程式為 `tests/image_dit_probe.c`（`make h3_image_dit_probe`，未加入 `make test`）。`build/bin/h3_image_dit_probe <transformer dir> build/bin/h3_shaders.metal [load]`。
- 為比較，獲取了影片版 `Comfy-Org/MiniMax-H3` `54472221` 的 `minimax_h3_fl2va_pruned_int8_convrot.safetensors` 的頭，以及官方 `MiniMaxAI/MiniMax-H3-Image` `5f904730` 的 `pdd_fused_heads.safetensors`（12.4 MB）。

**原樣透過的部分**

| 階段 | 結果 |
| - | - |
| `h3_weight_store_open` | 1 個分片、978 個張量。可從 `config` 後設資料讀取 `pdd_steps` 6 和 `pdd_sigmas` |
| `h3_gguf_inspect` | DiT、`INT8 ConvRot`、50 個塊、有曲線 AdaLN。無錯誤 |
| `h3_hyperflow_inspect` | two_time 0、50 個塊 |
| 塊和 refiner 的張量名、形狀 | `condition_proj`、`token_refiner.blocks.{0,1}`、`token_refiner.final_norm`、`blocks.{0,49}` 的 8 種、`rope.inv_freq` [16]、`video_patch_proj` [5376,96]、`final_layer.norm` 全部符合影片載入器的預期 |
| INT8 + ConvRot | `blocks.0` 的 4 個線性層在 `h3_weight_is_comfy_int8` 中為 1，ConvRot 組 256，`weight_scale` 可讀。`qkv_proj` 作為 ComfyUI 的 [Q;K;V] 行順序成為重排物件（refiner 的 BF16 也一樣） |
| 曲線 AdaLN | `h3_adaln_curve_in_store` 為 1，`h3_adaln_curve_from_store` 接受 grid 1025、rank 8。`blocks.{0,49}.adaln_proj.linear` [96768,8] 和 `final_layer.adaln_proj.linear` [10752,8] 的權重（F16）和 bias（BF16）可展開為 F32 讀取。無非有限值 |
| 以 PDD sigma 序列的 AdaLN | `h3_dit_schedule_precompute_curve` 接受 6 步。無條件時時刻行 6，有參考條件時 7（條件行增加 1） |
| 影片載入器 `h3_dit_load_t2va`（SSD 流式） | 進行到文字 refine、曲線 AdaLN 的預計算（50/50）、50 個塊的流準備 |

**停止的位置**

影片載入器在 `load_core` 的最後（`src/model/h3_dit_setup.c:584-601`）停止。報告的錯誤是最後寫入的 `required weight is absent: final_layer.audio_out.bias`。實際缺少的是以下 6 個，除此之外沒有差異。

| 張量 | 圖像版 | 影片載入器的預期 |
| - | - | - |
| `audio_patch_proj.weight` / `.bias` | 沒有 | [5376,32] / [5376] |
| `final_layer.audio_out.weight` / `.bias` | 沒有 | [32,5376] / [32] |
| `final_layer.video_out.weight` / `.bias` | [576,5376] / [576] | [96,5376] / [96] |

與影片版的 pruned int8_convrot 比較頭時的差異也只有這 6 個和以下 2 點。

- AdaLN 的 bias 為 BF16（影片版為 F16）。讀取透過。
- `blocks.N.attn.comfy_attention.config`（U8 [37]，內容為 `[{"attention": "comfy_kitchen_int8"}]`）有 50 個。引擎不讀取，因此被忽略。

**PDD 頭的排列**

把官方的 6 個（[6,96,5376]）與 Comfy-Org 版的 576 行進行了核對。

- 前 96 行與官方 head[0] 位一致（相對誤差 0）。
- k = 1..5 的 96 行與 head[k] − head[0] 一致（相對誤差 1e-8）。bias 也相同。
- 各頭的 L2 為開頭 58.85，差分為 1.15〜1.51。

因此 step k 的頭可以用“開頭 + 第 k 個”恢復。與 h3-image-mlx 的讀取相同。

**發現的問題**

- `h3_gguf_inspect` 不區分圖像 DiT 與影片 H3 DiT（role DiT、族為 MiniMax H3）。交給現在的匯入口會被當作影片模型接受，生成時以上述錯誤停止。判別已在 2c 新增。
- `tests/test_real_dit.c` 在 04ceaec 時點無法編譯（`h3_dit_load_t2va` 的引數為 28 個而呼叫為 25 個。是 LoRA 和 prep 引數加入之前的呼叫方式）。2c 把它列為迴歸確認，因此在改動無音訊路徑之前修正。

**對計劃的影響**

- 第 4 章的“直接對應現有載入器的格式”，在頭和小張量的範圍內已確認。權重讀取中新需要的只有不讀取音訊 4 個張量的路徑，以及 6 個頭的讀取方式。
- AdaLN、INT8 + ConvRot、refiner、RoPE、patch 投影的載入器不改。
- INT8 本體的恢復值在下面的追試中確認。

**本體的追試（同日）**

獲取本體（sha256 `83eb140f…6ee622`，與 h3-image-mlx 的 `weights.json` 值一致）（存放位置為 `~/H3MacPi-models/MiniMax-H3-Image/`。`~/Documents` 會同步到雲端，因此放在外面），並用本體重複了相同檢查。結果與稀疏檔案時相同。

此外，把引擎恢復的權重（`h3_weight_load_bf16`：INT8 × 每行 scale、ConvRot 逆旋轉、QKV 行重排）與用上游公式（h3-image-mlx `core.py`：`(int8 × scale)` 按輸入側每 256 個元素與 H256 相乘）恢復的值進行了比較。用 `h3_image_dit_probe … dump <tensor> <out>` 寫出後用 numpy 比較。

| 張量 | 相對 L2 誤差 | 與舍入到 BF16 的基準一致的要素 |
| - | - | - |
| `blocks.0.attn.qkv_proj.weight` [21504,5376] | 1.66e-3 | 99.91% |
| `blocks.0.attn.out_proj.weight` [5376,7168] | 1.66e-3 | 99.86% |
| `blocks.0.mlp.fc1.weight` [28672,5376] | 1.66e-3 | 99.91% |
| `blocks.0.mlp.fc2.weight` [5376,14336] | 1.66e-3 | 99.88% |
| `blocks.27.attn.qkv_proj.weight` | 1.66e-3 | 99.91% |
| `blocks.49.mlp.fc2.weight` | 1.65e-3 | 99.89% |
| `token_refiner.blocks.1.attn.qkv_proj.weight`（BF16） | 0 | 100% |

相對 L2 的 1.66e-3 正是把 F32 舍入到 BF16 的誤差，剩餘 0.1% 的要素是 1 ulp 的差異（舍入前運算順序的差）。QKV 的重排（ComfyUI 的 [全部 Q; 全部 K; 全部 V] → 每個頭的 [q; k; v]）也與上游的讀取一致。

**作為與上游的差異留下的點**：h3-image-mlx 不恢復權重，而是把啟用也旋轉後量化為 INT8 的 W8A8 取積（`rotate_quantize`）。H3MacPi 把權重恢復為 BF16 後用自己的路徑（BF16 或自己的 int8 量化）計算。因此輸出不會位一致。階段 2c 的比較按考慮該差異的容差進行。

### A.2 尺寸與質量（2026-11-14）

**條件**

- M5（24 GB）。h3-image-mlx `eccdf321`（0.1.0a5）、mlx 0.32.4、`stream` 模式、backend 自動選擇（M5 因此為 W8A8 TensorOps）、prefetch 和 async 關閉。
- DiT 為 Comfy-Org int8_convrot、VAE 為 fp16。seed 42、6 步。
- 文字嵌入不是用上游的文字階段，而是用 H3MacPi 自身的路徑（`h3_image_text_embed`、手頭的 Qwen3-VL Q4_K_M、前 50 層）製作後傳給 DiT 階段。第二天用上游的嵌入重新制作了同樣的 8 組（附錄 A.3）。時間、記憶體和下面的觀察不變。
- 提示詞有 2 個（`misc/image-phase0/prompts.json`）：陶藝家的人像（`potter`）、帶文字的靜物（`teapot`、手寫的“OPEN”牌子）。

**時間與記憶體**（2 個提示詞幾乎相同。數值為 `teapot`）

| 尺寸 | 像素數 | 序列長度 | DiT 階段 | 1 步 | DiT 階段峰值 | VAE 階段 | VAE 階段峰值 |
| - | - | - | - | - | - | - | - |
| 768×768 | 0.59 MP | 607 | 41.7 s | 6.8 s | 2.48 GB | 0.8 s | 1.02 GB |
| 960×544 | 0.52 MP | 541 | 40.8 s | 6.7 s | 2.48 GB | 0.9 s | 1.02 GB |
| 1024×1024 | 1.05 MP | 1055 | 50.5 s | 8.3 s | 2.48 GB | 1.2 s | 1.04 GB |
| 2048×2048 | 4.19 MP | 4127 | 133.0 s | 22.1 s | 3.35 GB | 4.0 s | 1.25 GB |

- 小尺寸時間不縮短，是因為 `stream` 模式每步都重新讀取全部塊（6 步讀取 117 GB，讀取 18 秒 + 轉換 7 秒）。若採用權重常駐的構成則會下降。
- 這是 h3-image-mlx 的值，不是 H3MacPi 的速度。記憶體是各階段在單獨程序中執行時的值。

**外觀**（`misc/image-phase0/<prompt>/sheet_full.jpg`、`sheet_crop.jpg`）

- 4 個尺寸都無破綻地生成了構圖、人物、手、文字。`teapot` 在所有尺寸都正確寫著“OPEN”，黃色琺琅壺、白色杯子、藍色木桌齊全。`potter` 的臉、手、陶輪、架子上的器皿都自然。
- 768×768 和 960×544（官方支援域 655,360 px 之下）也看不到破綻或崩壞。細節稍硬（輪廓較強），但作為影片的起始圖像可用。
- 2048² 的皮膚和釉面質感細膩。1024² 比 2048² 細節柔和，但縮小顯示時差異小。
- 判斷基於 2 提示詞 × 1 seed 的目視，未做指標評價。未嘗試豎長、極端縱橫比、人物全身、細小文字。

**已決定的事（提案）**

| 項目 | 提案 | 根據 |
| - | - | - |
| 圖像模式的預設尺寸 | 1024×1024 | 以 2048² 不到 4 成的時間得到無破綻的圖像 |
| 預設 | 1024 級和 2048 級按縱橫比。上限暫為 2048 級 | 使官方預設（2048²）可選。4096 級在 M5 24 GB 上無實測 |
| 以影片尺寸生成 | 作為“影片起始圖像用”，可選與影片畫布相同的尺寸 | 768×768 和 960×544 出了可用的圖像 |
| 潛在直接利用（階段 4） | 前提已滿足。是否著手由階段 4 的質量比較（潛在直接利用與重新編碼的差）決定 | 同上 |

設計書的“1024 級初始尺寸”可以原樣採用。

### A.3 基準輸出與文字路徑（2026-11-14、15）

**文字路徑**

- token ID：上游的分詞器（`tokenizers`、`add_special_tokens=False`）與 `h3_tokenizer_encode` 的結果在 2 個提示詞（39 token 和 31 token）上完全一致。不加特殊 token。手頭 `tokenizer.json` 的 sha256 與 h3-image-mlx 固定的值（`a5d85b6d…`）相同。
- 上游的文字編碼器（`qwen3vl_32b_minimax_h3_int8_convrot.safetensors`、27,141,342,152 位元組、sha256 `bc2ced0f…` 與 h3-image-mlx 的固定值一致）：語言層為 50 層，後設資料為 `{"num_hidden_layers": 50, "output": "unnormalized_hidden_after_layer_50"}`。與 H3MacPi 的 `h3_text_encode_bf16`（前 50 層、無最終 norm）是相同位置的輸出。嵌入表和 norm 為 BF16，投影 7 種 × 50 層為 int8 + ConvRot。視覺塔（`visual.*`、BF16）也在同一檔案中。
- 上游的文字階段在 31〜39 token 時為 6.2〜6.7 秒，峰值 1.1〜1.2 GB。

**嵌入的數值比較**（[tokens,5120]、BF16。開頭 token 的行範數約 15,100，其餘 240〜370，因此看逐行的值）

比較了 3 個嵌入。上游原樣（int8 權重、啟用也量化為 int8 的 W8A8）、相同 int8 權重但不量化啟用的計算（`stage_trace.py` 的 `H3_FLOAT_ACTIVATIONS=1`。表示權重本身的值）、H3MacPi（Q4_K_M 的 GGUF）。

| 基準 | 比較物件 | 逐 token 相對 L2（中位 / 最大） | 逐 token 餘弦（中位 / 最小） | 行範數比 |
| - | - | - | - | - |
| int8 權重、啟用不量化 | 上游原樣（W8A8） | 1.4% / 3.0〜4.6% | 0.99990 / 0.9990 | 0.987〜1.010 |
| int8 權重、啟用不量化 | H3MacPi（Q4_K_M） | 4.5〜4.7% / 16〜21% | 0.9990 / 0.977〜0.987 | 0.966〜1.010 |
| 上游原樣（W8A8） | H3MacPi（Q4_K_M） | 4.6〜4.9% / 19〜21% | 0.9989 / 0.978〜0.983 | 0.956〜1.013 |

- H3MacPi 與上游的差，比上游的啟用量化（1.4%）更大的是權重量化形式的差異（Q4_K_M 與 int8，約 4.5%）。與 H3MacPi 比較時誤差最大的行是句末附近的詞（`teapot` 第二次的“ te”、`potter` 的“ of”），序列後 1/4 稍大。
- 這不是把相同權重透過兩種實現比較。引擎的文字編碼器不讀取 int8_convrot，因此未能證明“差異只來自量化形式”（第 9 章）。已確認的範圍是位置、層數、形式一致，差異大小可由量化解釋。

**嵌入差異對圖像的影響**（相同 seed 42、相同初始噪聲，以用上游原樣嵌入製作的結果為基準的相對 L2）

| 比較 | 尺寸 | refiner 輸出 | 1 步後 | 3 步後 | 最終潛在 | 圖像 PSNR |
| - | - | - | - | - | - | - |
| 相同輸入的再執行（`teapot`） | 768×768 | 0 | 0 | 0 | 0 | 一致 |
| 不量化啟用的嵌入（`teapot` / `potter`） | 1024×1024 | 1.8% / 1.7% | 0.12% / 0.12% | 9.7% / 5.2% | 37% / 25% | 17.6 / 19.8 dB |
| H3MacPi 的嵌入（`teapot`） | 4 個尺寸 | 6.7% | 0.19〜0.66% | 3.7〜12% | 15〜46% | 15.3〜24.6 dB |
| H3MacPi 的嵌入（`potter`） | 4 個尺寸 | 8.8% | 0.23〜0.43% | 4.9〜12% | 24〜52% | 13.4〜20.4 dB |

- 上游的 DiT 階段用相同輸入再執行時位一致。基準輸出可以復現。
- 6 步取樣器會放大小小的嵌入差異。refiner 輸出 1.7% 的差，最終潛在也會偏差 25〜37%，構圖改變。H3MacPi 嵌入造成的偏差（15〜52%）是相同量級，並不特別大。
- 任何嵌入下圖像都符合提示詞，質量優劣目視看不出（即使用上游嵌入，4 個尺寸的“OPEN”牌子都正確寫著，人物臉和手也自然）。
- 對階段 2 的結論：最終圖像的一致不能用於合格判定。每階段放入基準輸入比較（第 6 章）。第 1 步輸出對 refiner 輸出 7〜9% 的差也保持在 0.7% 以內，因此這裡是觀察 DiT 實現差異的地方。

**VAE**

- 圖像 VAE（Comfy-Org fp16）的編碼器 116 個張量和 `quant_conv` 2 個張量，與手頭的影片 VAE（`video_vae/source/model.safetensors`、F16）全部位一致。解碼器的 296 個張量形狀全部不同，`post_quant_conv` 也是另一個。
- 手頭的影片 VAE 為 F16，現有讀取在讀它。2a 的“能否讀取 fp16”在影片側已經成立。

**儲存的內容**（`misc/image-phase0/<prompt>/`、已 gitignore、合計約 290 MB）

嵌入有 3 種：`embedding.upstream.safetensors`（上游原樣。基準）、`embedding.upstream-float.safetensors`（不量化啟用的計算）、`embedding.h3c.safetensors`（H3MacPi。`ids` 也包含）。

執行結果放在 `<嵌入種類>/<WxH>/`。`upstream/` 為基準，是 2 提示詞 × 4 尺寸的 8 組。`h3c/` 是 11 月 14 日製作的相同 8 組，`upstream-float/` 是 1024×1024 的 2 組，`upstream-repeat/` 是用於確認再現性的 `teapot` 768×768 的 1 組。

| 檔案 | 內容 |
| - | - |
| `request.json` | 提示詞、尺寸、seed |
| `embedding.safetensors` | `embedding` BF16 [tokens,5120]、`tags` |
| `trace.safetensors` | `noise` F32 [24,H/16,W/16]、`sigmas`、`angles`（RoPE 的角度 [序列長度,48]）、`refined_text` BF16 [tokens,5376]、`block0_mod`、`block49_mod` [6,3,6,5376]、`final_mod` [6,1,2,5376]、`patches_after_step_1..6` 和 `head_out_step_1..6` F32 [行數,96] |
| `latent.safetensors` | 最終潛在 F32 [24,H/16,W/16]（已歸一化） |
| `image.png` | 解碼結果 |
| `profile.dit.json`、`time.*.txt` | 各階段時間和峰值記憶體 |

製作方法在 `tools/image_phase0/README.md`。不修改上游程式碼，而是在執行時把儲存行注入 DiT 階段的原始碼（`stage_trace.py`）。

**還沒有的內容**

- 帶參考圖像（編輯）的基準輸出。涉及參考的 VAE 編碼和視覺編碼器，因此在階段 2 後半製作。
- 與 H3MacPi 側 DiT、VAE 輸出的數值比較。在階段 2 的各階段以該基準為輸入進行。

### A.4 許可證（2026-11-14）

閱讀的內容：`MiniMaxAI/MiniMax-H3-Image` `5f904730` 的 `LICENSE`（18,208 位元組，2026-11-11 更新）。與 GitHub `MiniMax-AI/MiniMax-H3-Image` `40850901` 的 `LICENSE` 位元組一致。h3-image-mlx 附帶的 `MODEL_LICENSE.txt` 是僅申請 URL 一行不同的舊版。**官方倉庫中沒有 `NOTICE` 檔案。** 文案由契約 III.4 指定。

這不是法律判斷，而是條文的閱讀。釋出前請確認條文字身。

| 項目 | 條文 | 內容 |
| - | - | - |
| 物件外地區 | I.5、V.4、附件 A 的 1 | EU、英國、韓國、美國。在這些地區權重和**輸出**都不能使用、複製、釋出、顯示。日本屬於物件地區 |
| 量化版的處理 | I.11 | 修改和派生為 Model Derivative，適用相同契約。Comfy-Org 的 int8 版也屬於此 |
| 分發權重時 | III.1、III.2、III.4 | 交付契約副本。修改過的檔案要醒目標註已修改。在 `NOTICE` 文字中加入“MiniMax-H3-Image is licensed under the MiniMax-H3-Image Community License Agreement, Copyright © 2026 MiniMax. All Rights Reserved.” |
| 推薦（非義務） | III.3 | 顯示“Powered by MiniMax-H3-Image”、在生成檔案中加入 AI 生成標識、公開使用體驗 |
| 事先許可 | IV.1 | 公司及關聯公司年收入超過 100 萬美元，或向第三方提供 Hosted Service 時 |
| UI 顯示 | IV.2 | 商用產品和服務在 UI 中醒目顯示“MiniMax-H3-Image” |
| 約束使用者 | V.2 | 在讓使用者使用權重或內建它的產品前，把使用者約束到與 V 章和附件 A 同等以上的條件，並告知該限制適用 |
| 改進其他模型 | V.3 | 不能把權重和輸出用於改進其他 AI 模型 |
| 提供生成功能的產品 | V.5 | 向第三方提供生成功能的產品，要實施、維持、檢查防止違規使用的合理對策，擁有違規舉報視窗，收到舉報後調查並停止 |
| 輸出的權利 | VI.4 | MiniMax 不對輸出主張權利。責任在使用者 |
| 公開時的顯示 | 附件 A 的 12 | 把輸出放到公開場合時，明示是機器生成 |
| 準據法 | IX | 香港法、香港法院專屬管轄 |

**對 H3MacPi 的影響**

- 與影片版一樣，不附帶權重，由使用者獲取。即使如此，V.2（使用條件的通知）和 V.5（提供生成功能的產品的對策）會根據是否相當於“讓使用者使用內建權重的產品”“提供生成功能”而有不同解讀。預設做法是在匯入嚮導中顯示契約全文連結和物件外地區，取得同意後才開始獲取。
- 物件外地區也涉及輸出的使用。在匯入嚮導開頭顯示地區限制。
- 在圖像模式 UI 中顯示模型名“MiniMax-H3-Image”（模型名 chip 即可滿足）。
- 在 PNG 中加入 AI 生成標識是推薦的。為應對附件 A 的 12，值得在階段 1 中加入把標識放入後設資料（tEXt/iTXt 或 XMP）的方針。
- 作為釋出應用如何滿足 V.5 的“舉報視窗”尚未決定。與影片版的處理（`THIRD_PARTY_NOTICES.md`）一起決定。公開資訊的確認在 A.5。

### A.5 關於 V 章第 5 項的公開資訊（2026-11-15 確認）

對從使用者處收到的調查結果（由另一個 AI 完成）中的出處逐一獲取並閱讀。不是法律判斷。

| 出處 | 確認的內容 |
| - | - |
| GitHub `Comfy-Org/ComfyUI` Discussion #15959“Guidance for downstream tools on MiniMax H3 Community License Section V.5?” | 2026-08-29 發帖，未回答（評論 1 條）。提問者的條件是 MIT、免費、日語、透過 ComfyUI 本地執行、不附帶權重。與 H3MacPi 幾乎相同立場的提問，沒有答案 |
| Hugging Face `MiniMaxAI/MiniMax-H3` Discussion #12“Any License Question Ask here!” | 對 2026-08-14 的提問（無法對本地權重施加主動過濾器。希望在下載頁面把下游使用者約束到附件 A），MiniMax 組織成員（ryanlee-dev）在 08-18 回答“All the arrangements you mentioned are allowed after you sign the license”，並給出申請 URL `https://platform.minimax.io/h3-license` |
| MiniMax 的 FAQ（`https://design.minimaxi.com/h3`、中文） | 安全對策是作為“為了讓他人使用 H3 而託管的情況”來寫的 |
| Hugging Face `MiniMaxAI/MiniMax-H3-Image` Discussion #3“Q&A About the License” | 2026-11-10 開始。沒有涉及 V.5 的提問。有地區限制理由的說明和關於申請（`https://platform.minimax.io/console/license`）的回答：本地執行並把輸出用於商用的個人也“申請即可獲得 waiver。年收入低於 100 萬美元免費”，申請後約 1 分鐘透過郵件到達，即使擁有影片版 H3 的許可，H3 Image 也需要另行申請 |
| Reddit 的 AMA | 未閱讀。收到的調查稱這一點尚未解決 |

**解讀**

- 沒有官方明言“本地執行的釋出應用不屬於 V.5”。相反，也沒有官方發言要求這類應用強制加入過濾器或遠端監控。#12 的回答對無法施加過濾器的本地分發，把約束到條件的形式表述為“辦理許可手續即可認可”。
- 因此目前沒有根據給 H3MacPi 加入強制過濾器或使用監控。做的範圍如下：匯入時顯示契約和物件外地區並取得同意（階段 3 已實現）、顯示使用條件（同）、明示接收違規聯絡的聯絡視窗（未定。釋出頁面或倉庫的聯絡方式是否足夠由釋出者決定）、收到聯絡後在釋出者可管理的範圍（釋出物、指引）內應對。
- 從 #3 的回答可知，MiniMax 也建議個人使用者申請（免費 waiver）。匯入畫面的許可連結已有（`ImageModelSetup.swift` 的 `authorizationURL`）。條文是否要求必須申請無法從契約讀出（IV.1 是年收入超過 100 萬美元或託管的情況），因此應用只做引導。
- 若想確認，向 MiniMax 提問時縮小範圍：“在日本釋出的、不附帶權重的本地應用是否適用 V 章第 5 項。若適用，舉報視窗、對使用條件的同意、釋出者可管理範圍內的應對是否足夠”。諮詢和發帖由使用者進行。

## 附錄 B. 階段 1 的結果

### B.1 實現的內容與相對計劃的變更點（2026-11-15、分支 `image-phase1`）

新檔案為 `ImageModels.swift`（種類、尺寸、草稿、記錄、`images/` 的讀寫）、`ImageMetadata.swift`（PNG 的讀寫和 AI 生成標示）、`GenerationViewModel+Images.swift`（匯入、顯示、傳遞）。現有變更為 `Projects.swift`、`GenerationViewModel.swift`、`GenerationViewModel+API.swift`、`ModelLibrary.swift`、`CreationFormView.swift`、`PreviewPane.swift`、`ProjectViews.swift`、`SettingsPresets.swift`、兩種語言的 `Localizable.strings`、`docs/API.md`、`docs/API.md`。

按計劃加入的內容：`GenerationKind`、`ImageSizeProfile`（標準 1024 級、大 2048 級、影片用）、`ProjectFile` 的 `generationKind` 和 `imageDraft`、`ProjectImageRecord`、儲存到 `images/`（先用隱藏名寫入再改名）、並排影片和圖像的列表、縮圖快取（`images/.thumbnails/`）、預覽的圖像顯示、3 種傳遞、`ProjectVideoRecord.sourceImage`、跟隨 `importReference` 的記錄和潛在複製、“所有項目”（最近項目、`~/Movies/H3MacPi` 直下、無題項目）。

相對計劃的變更點：

| 計劃 | 實際 | 理由 |
| - | - | - |
| 把種類選單和模型名 chip 放在提示詞欄工具欄開頭 | 種類選單放在面板上段（`topRow`）開頭。模型 chip 只放在圖像模式的工具欄 | 工具欄增加 2 個時，影片側的 chip 和“繼續生成”放不進面板寬度（640 pt）。實測超出約 20 pt，出現繼續按鈕時進一步超出。影片模型在視窗工具欄中 |
| 在 `H3ModelEntry` 中新增 `kind` 並放在同一列表 | 新增了 `kind`。圖像模型放在另一個列表（`H3ModelLibrary.imageModels`、`activeImageModelID`） | 舊版會把 `models` 的全部項目作為影片模型讀取 |
| 把無題項目的存放位置放到另一個資料夾 | 資料夾改為 `UntitledProjects/`，`project.json` 的標記也改為 `untitledProject`。舊資料夾 `Untitled/` 的舊項目照常處理 | 舊版啟動時會重新開啟最後開啟的項目，關閉時若“`untitled` 且無影片”則刪除。只改資料夾的話，只有圖像的無題項目會經此路徑消失 |
| 在 `GenerationMetadata.swift` 和 `AIDisclosure.swift` 中新增 PNG 的 AI 生成標示 | 寫在 `ImageMetadata.swift`。把 IPTC 的 AI 項目放入 XMP（iTXt） | 與 MP4 的 box 操作沒有共享部分 |
| 在 `/api/generate` 中新增 `kind` 或新設 `/api/generate-image` | 在 `/api/generate` 中新增 `kind`（`image` 為 501）。另有 `/api/kind`、`/api/project/import-image`、`show-image`、`use-image`、`delete-image`、`/api/result/image`、`GET /api/status` 的 `form` | 使匯入和傳遞也能透過 API 進行。也用於確認的自動化 |

匯入的處理：PNG 按位元組原樣放置。其他格式修正方向後轉為 PNG，並繼承原後設資料（不丟失原圖像具有的出處資訊）。匯入的圖像不加 AI 生成標記。記錄中寫 `importedFrom`。

### B.2 確認的內容

`tools/image_phase1/roundtrip_check.py`（不需要模型、經 API、42 項）全部透過。應用以別名副本、把主目錄指向工作資料夾執行，因此不觸碰已安裝應用的項目和設定。確認的內容：

- 新視窗為影片模式，無題項目建立在 `UntitledProjects/`，`project.json` 中沒有舊版會反應的標記。
- 舊版的無題項目有影片則保留，空則被清理。
- 可以匯入圖像檔案（PNG，以及橫倒儲存的 JPEG）。PNG 位元組一致，JPEG 變為正確方向。記錄中加入雜湊、ID、像素尺寸。非圖像檔案返回理由且不新增任何內容。
- 預覽顯示和 `GET /api/result/image`。
- 3 種傳遞會切換影片表單，圖像連同記錄複製到 `references/`，`project.json` 以相對路徑儲存。不開始生成。
- 強制退出應用並重啟後，只有圖像的無題項目仍保留、被重新開啟，圖像模式和已傳遞的表單恢復。
- 舊格式項目作為影片項目開啟，`project.json` 不增加圖像用的鍵。

另外手工確認的內容：

- 把匯入的圖像作為第一張圖像，用手頭的影片模型（GGUF、SSD 流式、256×256、1 秒、4 步）生成影片。影片記錄的 `sourceImage` 中有圖像 ID，並出現在 `GET /api/project` 的 `source_image` 中。預覽從圖像切換為影片。
- `ImageMetadata` 的 AI 生成標示用單獨程式寫入 PNG 再讀回（IPTC 的 `DigitalSourceType`、`AISystemUsed`、`AISystemVersionUsed`、`AIPromptInformation`、`dc:description`、`xmp:CreatorTool`）。生成路徑還沒有，因此尚未從應用呼叫。
- 畫面（圖像模式、影片模式、列表、所有項目）用截圖確認。
- `native/H3MacPi/check_localizations.sh`：1229 鍵，缺失 0。

### B.3 還沒有的內容、未確認的內容

- 圖像生成（階段 2）。圖像模式的生成按鈕始終禁用，從“新增圖像模型”開啟的模型管理中還沒有圖像模型的匯入口（階段 3）。
- 圖像模式的 seed 輸入欄。草稿和記錄中有該項目。
- 圖像刪除寫了操作和 API，但未執行（因為檔案會進廢紙簍）。
- 把圖像移到其他項目的操作。在無題項目的儲存（按資料夾移動）中會一起移動。
- “所有項目”中其他項目的影片，只能用於參考和用 Finder 顯示。
- 釋出構建（`package_app.sh`）中的顯示和英文顯示。確認是直接啟動除錯構建進行的，因此文案仍以日語鍵顯示。
- 實際啟動舊版（0.9.0）的並用測試。舊版動作是閱讀程式碼得知的。

## 附錄 C. 階段 2 的結果

### C.1 實現的內容（2026-11-15、分支 `image-phase2`）

| 部分 | 檔案 | 內容 |
| - | - | - |
| 圖像 VAE 解碼器 | `src/model/h3_image_vae.{h,c}` | 2D ViT 的分塊解碼。層數和寬度從權重形狀讀取。16×16 潛在的分塊重疊 4 以上併線性混合 |
| 圖像 DiT | `src/model/h3_dit_setup.c`、`h3_dit_block.c`、`h3_dit.c`、`h3_dit_private.h` | 允許無音訊行的佈局。把 `final_layer.video_out` 展開為按步的頭（head[0] + 差分）。最終層為 F32。入口為 `h3_dit_forward_image` |
| 族 | `src/model/h3_model_family.c`、`include/h3.h` | `H3_FAMILY_H3_IMAGE`（只有 6 步、無能力） |
| 入口 | `include/h3_image.h`、`src/core/h3_image.c` | `h3_image_load_dir`、`h3_image_generate`。文字（在 4096 token 處截斷）→ DiT 6 步 → VAE。sigma 序列從檢查點後設資料讀取 |
| 匯入時的判別 | `src/io/h3_gguf.c`、`ModelImport.swift` | `h3_gguf_info.still_image`。影片模型的匯入以理由排除靜態圖像用 DiT |
| Swift | `H3ImageEngine.swift`、`GenerationViewModel+Images.swift` 等 | 生成、進度、中止、PNG（帶 AI 生成標示）、記錄、潛在的儲存、圖像模型資料夾登記 |
| API | `GenerationViewModel+API.swift`、`docs/API*.md` | `/api/generate` 的 `kind: "image"`、`/api/image-models`、`/api/image-models/add` |
| 檢查 | `tests/image_vae_check.c`、`tests/image_dit_check.c`、`tools/h3_image_cli.c`、`tools/image_phase2/` | 與基準輸出的逐階段比較和端到端執行 |

模型資料夾為 `transformer/`、`vae/`（含 `config.json`）、`text_encoder/`、`tokenizer/`。DiT 只靠 SSD 流式（2 個塊常駐）執行。

相對計劃的變更點：

| 計劃 | 實際 | 理由 |
| - | - | - |
| 把 `h3_video_vae.c` 的常量改為配置值並共用 | 改為圖像用的單獨檔案（`h3_image_vae.c`）。GPU 運算使用與影片解碼器相同的 | 不碰影片解碼器，因此不會發生影片迴歸。P-H3（階段 8）用的可變化在這個檔案中足夠 |
| 把 PDD 頭放在 `src/model/h3_pdd.c` | 放入 DiT 的讀取（`load_step_heads`） | 約 40 行，是寫入 DiT 內部狀態的處理 |
| 族能力為 `H3_CAN_ATTENTION_CACHE \| H3_CAN_ADALN_CURVE` | 無能力 | 未支援 int8 快取。AdaLN 的曲線由檢查點自身持有，不使用外部曲線檔案 |
| 在 `make test` 中加入 4 個圖像單元測試 | 加入了 3 個使用真實權重的檢查程式（`make test` 之外）。`make test` 更新族表測試 | 佈局和位置由現有 `h3_layout_build` 原樣輸出圖像配置，因此幾乎沒有新的主機側邏輯 |

### C.2 發現並修正的缺陷

在 M5 上，路徑中含 `/transformer/` 的權重會從檔案直接對映為 GPU 緩衝（`h3_gpu.m`）。Comfy-Org 的圖像 DiT 中夾著長度為 37 位元組的後設資料用張量（`comfy_attention.config`），因此 BF16、F16、F32 的 307 個張量位於未對齊到元素大小邊界的位置。原樣對映會破壞值，DiT 的輸出全部變成非有限值。從別名的資料夾（`diffusion_models/`）開啟同一檔案則不會被對映，因此檢查程式中沒有出現，只在經模型資料夾的端到端執行中首次出現。

修正：只對映對齊到元素大小邊界位置的張量，其餘按原樣讀取。影片模型檔案（手頭的 INT8 ConvRot 版）沒有未對齊的張量，動作不變。

### C.3 與基準的比較（M5 24 GB）

**VAE**：解碼上游的最終潛在 8 組（2 提示詞 × 4 尺寸），與上游的 PNG 比較。PSNR 61.1〜62.7 dB、8 位值最大差 3、95〜96% 完全一致。差異來自上游用半精度計算。時間為 768² 1.9 秒、1024² 2.8 秒、2048² 12.1 秒（上游 4.0 秒。沒有把分塊 4 張一組處理因此較慢）。

**DiT、逐步**（以基準的“該步之前的潛在”為輸入的速度比較）：

| 基準 | 尺寸 | 相對 L2（6 步） | 餘弦（最小） |
| - | - | - | - |
| 上游原樣（`teapot`） | 768×768 | 1.4〜4.3% | 0.9991 |
| 上游、啟用不量化（`teapot`） | 768×768 | 1.0〜4.2% | 0.9991 |
| 上游原樣（`potter`） | 1024×1024 | 1.2〜6.2% | 0.9981 |

- 與不量化啟用的上游比較，差異也不縮小。差異的主因不是上游的 W8A8，而是引擎側的計算（從 int8 恢復的權重和啟用以 BF16 持有）。在影片 DiT 的現有容差（`tests/test_semantic_dit.c` 的相對 L2 小於 10%）之內。
- 位置、AdaLN 的行、按步的頭中任何一個不對，都不會有這個一致。

**DiT、6 步端到端**（從基準的初始噪聲）：最終潛在的相對 L2 為 20〜40%。與 A.3 看到的放大同量級，成為同一場景的另一幅畫。目視與上游分不出優劣。

**時間與記憶體**（`h3_image_cli`、文字為 Q4_K_M）：

| 尺寸 | 文字 | DiT 6 步 | VAE | 峰值記憶體 |
| - | - | - | - | - |
| 768×768 | 7.5 s | 34.9 s（上游 41.7 s） | 2.1 s | — |
| 1024×1024 | 9.8 s | 48.1 s（上游 50.5 s） | 2.9 s | 7.7 GB |
| 1344×768（應用內） | — | 整體約 60 s | — | — |

峰值是文字編碼器階段。DiT 階段為 2.3 GB。

### C.4 應用中的確認

在隔離的主目錄中執行測試用副本，透過 API 操作。

- 圖像模型資料夾的登記。影片模型資料夾和不存在的資料夾返回理由且不登記。
- 生成（768×768、44.5 秒）：PNG、記錄（提示詞、seed、sigma 序列、模型名、潛在的記述）、潛在檔案（safetensors、F32 [24,48,48]）進入 `images/` 並出現在預覽中。PNG 的 XMP 中有 AI 生成標示和提示詞。
- 生成中的中止：2 秒停止，圖像不儲存，狀態恢復。連續生成 2 張（第 1 張固定 seed、第 2 張隨機）透過。
- 生成後的 GPU 分配為 0.63 → 0.65 → 0.67 → 0.67 GiB，不會持續增加（已載入影片模型狀態下的值）。
- 影片迴歸：用相同 seed 重新制作階段 1 確認中生成的影片（GGUF、SSD 流式、256×256、4 步、帶第一張圖像），潛在檔案（`.h3lt`）位元組一致。`make test` 也透過。

### C.5 留下的內容、未確認的內容

- **帶參考圖像的生成（編輯）**。佈局和 AdaLN 的行預計現有即可，但參考的 VAE 編碼（從 posterior 取樣）和 `"Picture i: "` 形式的視覺塊未實現。→ 階段 5 已實現（附錄 F）。
- **速度**。DiT 只有 SSD 流式。未支援 int8 快取和常駐，也未加入能力表。VAE 的分塊沒有成組。
- **記憶體的預判**。大小上限只有邊 4096 的檢查，沒有判斷在這臺 Mac 上能否執行。2048² 只確認了檢查程式的 VAE，DiT 未跑。
- **官方 BF16 分發**（稠密 AdaLN、`pdd_fused_heads.safetensors`）。只執行了 Comfy-Org 的 int8_convrot 版。GGUF 圖像 DiT 的判別也未加入。
- **圖像模式的 seed 輸入欄**和基於實測的進度估算（`ProgressEstimator`、`TimingCalibration`）。剩餘時間是從經過時間簡單外推。
- **模型匯入嚮導**（階段 3）。現在選擇資料夾登記。模型管理畫面不顯示圖像模型。
- **圖像刪除的執行**（與附錄 B.3 相同理由）、**釋出構建中的確認**、**英文顯示的確認**。
- **權重指紋**。記錄的 `model` 只有名字。
- 文字嵌入使用影片模型的 GGUF，因此相同 seed 也會與上游得到不同的畫（A.3）。初始噪聲也用 `h3_rng`，與上游（numpy）不同。

## 附錄 D. 階段 3 的結果

### D.1 實現的內容（2026-11-15、分支 `image-phase3`）

**圖像模型的匯入**（`ImageModelSetup.swift`）

- 獲取的內容和固定的版本：

| 檔案 | 獲取源和版本 | SHA-256 |
| - | - | - |
| DiT（int8 + ConvRot、20,979,314,802 位元組） | Comfy-Org/MiniMax-H3-Image `892de7cb…`（2026-11-10） | `83eb140f…6ee622` |
| VAE（fp16、1,168,505,312 位元組） | 同上 | `d80e9c2e…8721af` |
| `vae/config.json`、`tokenizer/tokenizer.json` | MiniMaxAI/MiniMax-H3-Image `492fd8c4…` | `7fcc21be…e3e4bb`、`a5d85b6d…173c7` |
| `LICENSE` | MiniMaxAI/MiniMax-H3-Image `5f904730…` | `0ec3bb5e…6d423b` |

- 許可證正文在 11 月 11 日有一處變化（許可申請 URL 從 `platform.minimax.io/license` 變為 `/console/license`）。固定為附錄 A.4 閱讀的最新版。
- 文字編碼器複製已匯入影片模型的 `FL2VA/text_encoder`。同一捲上會成為克隆，容量不增加（確認：18.2 GB 的複製前後可用容量不變）。一個影片模型都沒有時，在開始下載前說明理由並停止。
- 存放位置為 `Application Support/H3MacPi/ImageModels/MiniMax-H3-Image/`。在權重旁寫 `LICENSE` 和 `H3IMAGE_PROVENANCE.json`（版本、各檔案的雜湊、核對時間）。
- 匯入畫面列出契約與影片模型不同、物件外地區（EU、英國、韓國、美國）也涉及圖像、年收入超過 100 萬美元和託管需要事先許可、商用顯示“MiniMax-H3-Image”、公開時明示機器生成、禁止訓練、改進其他模型，並附正文連結。沒有確認勾選則不能下載。
- 完成後登記到所有視窗的列表（`ModelLibrary.registerImageModel`）。記錄的 `model` 中加入獲取源和版本。

**模型管理**：新增了“圖像模型”分類。列表、切換使用的模型、新增資料夾（帶檢查）、管理並刪除已下載模型。刪除只刪除圖像模型資料夾。文字編碼器是複製，因此與影片模型之間沒有引用關係。

**項目**：把圖像移到其他項目的操作（連同記錄和潛在。移動目標重名時加編號）。列表中圖像的“其他”和 `/api/project/move-image`。

**許可證標示**：`THIRD_PARTY_NOTICES.md` 中加入 MiniMax H3 Image 一節。“關於 H3MacPi”和幫助選單中加入圖像模型許可證的連結。

**API**：`/api/image-models/setup`、`/api/image-models/setup/cancel`、`GET /api/image-models` 的 `setup`、`/api/project/move-image`。

### D.2 執行的排他

- 影片生成、圖像生成、int8 快取建立、RefMod 提取在程序中用 1 條序列佇列（`H3Engine.workQueue`）執行。圖像引擎也使用同一佇列，因此從其他視窗或 API 重疊開始也不會同時執行。
- 同一視窗共用 `isGenerating`。圖像生成中不會開始影片生成和佔用 GPU 的放大（SwiftVR、SeedVR2 等），放大、匯入、快取建立過程中不會開始圖像生成。
- 圖像生成讀取的內容（文字編碼器、DiT、VAE）每次生成都會釋放。切換到影片時不會殘留圖像模型的權重（生成後 GPU 分配不增加見附錄 C.4）。
- 現有約束仍然存在：在其他視窗執行中的放大與本視窗的生成沒有序列化（影片也一樣）。

### D.3 設計書 §10.3 的項目

| 項目 | 狀況 |
| - | - |
| 新視窗從影片開始，舊項目也能作為影片開啟 | 檢查確認 |
| 模式往返後各草稿和模型選擇保持 | 檢查確認（草稿）。模型選擇按影片、圖像分別儲存 |
| 只有圖像的無題項目在重啟時不消失 | 檢查確認（強制退出後啟動） |
| 從畫廊傳到開始、結束、參考的內容與模型顯示一致 | 檢查確認（表單內容）。實際生成影片並確認了 `sourceImage` |
| 刪除原圖像或生成源項目後，接收方影片的輸入不丟失 | 傳入的圖像連同記錄複製到 `references/`（檢查確認）。移動原圖像後副本仍保留 |
| 潛在缺失、損壞、圖像編輯、尺寸不一致、未支援 VAE 時的回退 | 潛在直接利用（階段 4）未著手，因此現在總是從像素輸入 |
| 取消、失敗、容量不足後能再生成，中途檔案不作為成品殘留 | 確認中止後再生成。圖像先用隱藏名寫入再改名。容量不足未試 |
| 多視窗、API、影片生成、圖像生成、其他重 GPU 處理遵守執行約束 | D.2。未進行多視窗的實際執行（序列佇列共用已在程式碼中確認） |
| 不破壞現有影片、拼接、唇形同步、RefMods、放大、模型管理 | 影片生成的潛在位元組一致（附錄 C.4）。`make test` 透過。拼接、唇形同步、RefMods、放大未實際執行 |
| 從生成記錄能識別並恢復生成時的模型和設定 | 記錄中有提示詞、seed、sigma 序列、尺寸、模型名、獲取源、版本。“恢復設定”回到圖像表單 |

### D.4 確認的內容

- 匯入的端到端：放置已獲取的 DiT，實際下載 VAE（1.17 GB）。列表確認、下載、3 個小檔案的獲取、文字編碼器的複製、22 GB 的 SHA-256 核對、記錄的寫入、登記全部透過，並用匯入的模型生成了圖像（768×768、45.6 秒）。DiT 21 GB 的下載本身走現有下載器路徑，本次確認未跑。
- 沒有確認勾選的 API 呼叫返回 400。
- 圖像移動：圖像、記錄、潛在移到移動目標的 `images/`，並從原項目消失。不是項目的資料夾會被拒絕。
- `tools/image_phase1/roundtrip_check.py`：47 項全部透過。`make test`、本地化檢查也透過。

### D.5 留下的內容、未確認的內容

- **沒有影片模型的使用者**無法匯入圖像模型（沒有單獨獲取文字編碼器的路徑）。
- **獲取源只有 Hugging Face**。未使用上游預設的 ModelScope。
- **許可證 V.5**（向第三方提供生成功能的產品所需的、使用限制的通知和舉報機制）作為釋出應用如何滿足仍未定。只做到在匯入畫面和幫助中顯示條件。
- 拼接、唇形同步、RefMods、放大的迴歸未實際執行。多視窗的同時操作也未實際執行。
- 圖像刪除的執行、釋出構建和英文顯示中的確認，與附錄 B.3、C.5 一樣未確認。
- 階段 2 留下的內容（帶參考圖像的生成、記憶體預判、seed 輸入欄、官方 BF16 分發、速度）原樣保留。帶參考圖像的生成在階段 5 實現（附錄 F）。

## 附錄 E. 階段 4 的結果

### E.1 前提的確認（2026-11-15、分支 `image-phase4`）

- 圖像 VAE 和影片 VAE 的 `latents_mean`、`latents_std` 24 個值都相同。編碼器權重也相同（附錄 A.3），因此圖像模型輸出的歸一化潛在 [24, H/16, W/16] 與影片起始、結束圖像的條件潛在處於同一空間。
- 影片側把起始、結束圖像作為 1 幀透過 `h3_video_vae_encode`，得到 [24,1,h,w] 後 patch 化（`src/core/h3.c`）。

### E.2 生成時的潛在與重新編碼潛在的差

`tests/image_latent_reencode.c`：把生成圖像的 PNG 透過影片 VAE 的編碼器，與生成時儲存的潛在比較。

| 圖像 | 相對 L2 | 餘弦 | 差異最大的通道 | 編碼時間 |
| - | - | - | - | - |
| 768×768 | 20.9% | 0.9784 | 20（74%） | 5.7 s |
| 1344×768（其 1） | 17.2% | 0.9856 | 17（50%） | 9.9 s |
| 1344×768（其 2） | 16.6% | 0.9863 | 18（36%） | 10.1 s |

解碼器和編碼器不是彼此的逆，因此生成時的潛在距離“編碼器輸出的潛在”約 2 成。差異偏向後部通道（16 以後）。

### E.3 入口

- `h3_params.first_frame_latent`、`last_frame_latent`（safetensors 的路徑）。只有潛在網格與影片畫布相同、且後設資料表明是 H3 VAE 的歸一化潛在時，才代替 `h3_pooled_video_encode` 使用。尺寸不同、後設資料沒有或不同、型別不同、有非有限值、無法讀取時，把理由寫入日誌並編碼圖像（`h3_frame_latent_load`、`tests/test_frame_latent.c` 的 12 項）。
- 圖像本身仍然需要（Qwen 的視覺編碼器讀取像素）。條件快取的鍵中加入了潛在檔案。
- Swift 側：`H3GenerationParams.firstFrameLatent`、`lastFrameLatent`。起始、結束圖像是生成圖像（或 `references/` 的副本），且記錄的潛在網格與畫布一致時，傳入相鄰的 `.latent.safetensors`（`ProjectFiles.frameLatent`）。設定 `useImageLatents`（預設關閉）和 API 的 `frame_latents`（按請求指定）。

### E.4 影片中的比較（M5 24 GB、GGUF、SSD 流式、768×768、1 秒、6 步）

把 768×768 的生成圖像作為第一張圖像，用相同 seed 比較兩條路徑。

| seed | 路徑 | 第一幀與原圖像的 PSNR | 生成時間 |
| - | - | - | - |
| 777 | 直接使用潛在 | 27.52 dB | 232.1 s（啟動後第 1 次） |
| 777 | 編碼圖像 | 28.12 dB | 224.1 s |
| 778 | 直接使用潛在 | 27.46 dB | 210.6 s |
| 778 | 直接使用潛在（再執行、有條件快取） | 27.46 dB（與第 1 次潛在位元組一致） | 202.9 s |
| 778 | 編碼圖像 | 28.08 dB | 214.3 s |

- **第一幀是編碼圖像的傳統路徑更接近原圖像**（2 個 seed 都約 0.6 dB）。影片模型是以“編碼器輸出的潛在”為條件訓練的，因此距離它 2 成的生成時潛在作為條件稍有偏離。
- 目視看，兩條路徑的影片看不出質量差異（並排確認第一、中間、最後一幀）。
- **時間差測不出來。** 能省的是編碼的 5.7 秒，但相同設定下每次執行也有約 8 秒波動。相同輸入的第二次以後，現有條件快取會省去編碼。
- 相同輸入、相同路徑的再執行，潛在檔案位元組一致。

### E.5 判斷

- **潛在直接利用預設不使用。** 再現性不提高（略有下降），時間收益小於每次執行的波動。計劃第 6 章寫的效果預期（768×768 約 8 秒）與編碼實測 5.7 秒吻合，但在整體中沒有成為有意義的差。
- 保留入口。已確認帶回退的動作，可透過 API 的 `frame_latents: true` 嘗試。應用畫面不顯示切換。
- 保留階段 1 加入的潛在儲存（可用於再解碼和帶參考圖像的生成）。

### E.6 未確認的內容

- 最後一張圖像（`last_frame_latent`）的實際執行、960×544 等非正方形的比較、長影片或步數較多的設定下的比較。
- 引擎回退的實際執行（傳入尺寸不同的潛在而落回圖像編碼）。已確認到讀取函式的單元測試和應用側的事前判斷（僅網格一致時傳入）。
- 比較是 1 張圖像、2 個 seed、1 個設定，指標只有第一幀的 PSNR。

## 附錄 F. 階段 5 的結果（圖像編輯）

### F.1 實現的內容（2026-11-15、分支 `image-phase5`）

**引擎**

- `include/h3_image.h`：`h3_image_params` 中加入 `references`（`h3_image_reference` 的陣列。`path` 和可選的 `latent_path`）、`reference_count`（最多 16）、`reference_max_short_edge`（0 為 2048）。結果中加入每個參考的編碼尺寸、是否使用了潛在、文字行數、參考花費的時間。公開了 `h3_image_reference_canvas`（使用參考時的尺寸）。
- `src/core/h3_image.c`：有參考時，視覺塔（`h3_vision_encode_bf16`）→ 文字（`h3_multimodal_encode_image_edit_bf16`）→ 參考的 VAE 編碼（`h3_video_vae_encode`。傳入圖像模型的 `vae/`）→ 行加 0.1% 噪聲 → `h3_dit_load_conditioned`。各階段用自己的 autorelease pool 包裹。進度的階段中加入 `vision` 和 `reference`。
- `src/model/h3_multimodal.c`：`"Picture n: "` 形式的組裝（`build_pictures`）。提示詞自身的 token 在 4096 處截斷。位置和標籤使用與影片相同的函式。影片用的組裝不變。
- `src/model/h3_video_encoder.c`：在 `<dir>/../config.json` 找不到 `config.json` 時檢視 `<dir>/config.json`（圖像模型放在權重旁）。影片模型的查詢方式不變。
- 檢查與工具：`tests/test_image_reference.c`（參考尺寸規則、24 項、加入 `make test`）、`tests/image_reference_encode.c`、`tests/image_text_embed.c`（帶參考）、`tests/image_dit_check.c`（帶參考）、`tools/h3_image_cli.c`（參考、`latent=`、`short=`）、`tools/image_phase5/`（按階段執行上游編輯並儲存中間值的工具，以及比較指令碼）。

**應用**

- 圖像模式面板中加入“新增參考圖像…”。有參考時顯示帶編號的縮小圖像列表。按縮小圖像下方的 `<Picture n>` 會插入到提示詞末尾。右鍵可前後交換和移除。
- 預覽和列表的圖像加入“編輯此圖像”（把該圖像作為唯一參考進入圖像模式。尺寸與圖像一致。提示詞為空時填入 `Edit <Picture 1>. `），“其他”中加入“新增到圖像編輯的參考”。
- 參考檔案用與影片輸入相同的機制複製到項目的 `references/`（圖像記錄和潛在也一起）。`project.json` 的 `imageDraft.references` 為相對路徑。生成會等待複製完成後開始。
- 記錄（`ProjectImageRecord`）中加入 `references`（檔案、SHA-256、原圖像的 `assetID`、編碼尺寸、是否使用了潛在）和 `referenceSeconds`。編輯結果也加入 AI 生成標識（與生成圖像相同的路徑儲存）。
- API：`/api/generate` 的 `kind: "image"` 加 `references`、`reference_short_edge`、`reference_latents`。`/api/project/use-image` 的 `as` 加 `edit`、`edit_reference`。`GET /api/status` 的 `form.image.references`、`GET /api/project` 的圖像的 `references`。寫入 `docs/API.md`、`docs/API.md`。
- 本地化：日英各新增 18 條文案（檢查為 1305 鍵，無缺失）。

**相對設計（第 5 章）的變更點**

| 設計 | 實現 | 理由 |
| - | - | - |
| 參考檔案作為“項目內檔案”持有 | 原樣使用現有的複製到 `references/`。不建立新位置 | 可與影片輸入相同處理，記錄和潛在的攜帶（階段 4 製作的）也能共用 |
| 輸出尺寸“給出”與參考 1 縱橫比一致的候選 | 加入第一個參考時對齊尺寸（圖像模型接受的尺寸則原樣，否則相同形狀約 1 兆像素）。之後使用者可以修改 | 不增加讓使用者選候選的畫面 |
| 參考短邊上限預設與上游相同為 2048 | 引擎預設 2048，應用預設 1024 | F.4 實測中 2048 時間約 2 倍 |
| 潛在直接利用“測量後決定” | 編輯中預設使用（F.5） | 不變的部分更接近原圖像，時間也更短 |
| （設計中無） | 加入參考編碼像素數的上限（相當於 2048×2048） | 防止橫長的大圖像讓參考行數無限增加。上游沒有的限制 |

### F.2 上游基準（M5 24 GB、1024×1024、seed 42、int8 + W8A8、流式）

參考為用階段 0 基準製作的 1024×1024 的 2 張（茶壺、陶藝家）。輸出在 `~/H3MacPi-models/image-phase5/`（倉庫外）。

| | 文字行（其中視覺） | 參考行 | 生成圖像行 | text | references | DiT | VAE |
| - | - | - | - | - | - | - | - |
| 參考 1 張 | 1059（1026） | 1024 | 1024 | 13.5 s | 3.9 s | 113.0 s | 1.2 s |
| 參考 2 張 | 2098（2052） | 2048 | 1024 | 18.4 s | 6.0 s | 171.9 s | 1.2 s |

最大記憶體為 DiT 階段 3.0 GB（1 張）、3.6 GB（2 張）。無參考的 DiT 為 50.5 秒（附錄 C.3）。

### F.3 引擎與基準的比較

**參考的潛在**（茶壺、64×64）

| 比較物件 | 相對 L2 | cos |
| - | - | - |
| 引擎（平均）與上游 posterior 的平均 | 0.0050 | 0.999988 |
| 引擎（平均）與上游取樣的潛在 | 0.0290 | 0.999591 |
| 上游的取樣與上游自身的平均 | 0.0288 | 0.999602 |

編碼器輸出相同的值。差異大半來自上游的取樣（歸一化後標準差平均 0.024），引擎使用平均。誤差不偏向分塊接縫。

**文字嵌入（含視覺、參考 1 張）**

- 行數（1059）、標籤（視覺 1026 行、語言 33 行）一致。
- 語言行：相對 L2 0.010（逐行中位 0.054）。與階段 0 純文字比較相同水平。
- 視覺行：逐行中位 0.098。整體相對 L2 為 0.76，但被範數超過中位 5 倍的少數行支配。上游這樣的行在第 0、45、80、151、259 個，引擎只有第 0 和 80 個。去掉它們後為 0.21。
- 視覺塔的輸出本身（進入語言層之前）：合併後 0.0895（逐行中位 0.048）、DeepStack 第 1 段 0.0217。上游的視覺塔不量化啟用（W8A8 和浮點執行輸出一致），因此這個差異來自引擎權重（GGUF 的 Q4_K_M）與上游權重（int8）的不同。輸入像素相同（1024×1024、無縮放）。
- 上游之間（W8A8 與不量化啟用的執行）最終嵌入也整體差 0.086、逐行中位差 0.021。

視覺行的差比文字行大。DiT 的比較放入上游嵌入進行，用引擎自身嵌入的結果在實際編輯中確認（F.4）。

**DiT**（上游嵌入、標籤、加了噪聲的參考行、初始噪聲，逐步）

| | 速度的相對 L2（6 步） | cos | 1 步 | 6 步 |
| - | - | - | - | - |
| 參考 1 張 | 0.0127〜0.0230 | 0.99974 以上 | 15.1〜16.2 s | 94.6 s |
| 參考 2 張 | 0.0111〜0.0234 | 0.99973 以上 | 23.8〜25.6 s | 約 148 s |

參考 1 張時，連續跑 6 步後的最終潛在也以相對 L2 0.0226（cos 0.99975）與基準一致。無參考的生成在 6 步後會變成別的構圖（附錄 A.3），但編輯中參考決定結果，因此差異不會擴大。

### F.4 端到端執行（M5 24 GB）

- **引擎單體（CLI）**、1024×1024、參考 1 張（1024×1024）、seed 42：文字 12.2 秒、參考 9.5 秒（視覺塔和 VAE 編碼）、去噪 93.0 秒、解碼 2.9 秒、整體 117.8 秒。程序最大記憶體 8.40 GB（無參考為 7.7 GB）。
- 生成的圖像中，白杯子被綠色陶器鳥替換，茶壺、牌子、桌子保持原樣。上游相同輸入的結果保留了杯子並在上面放鳥。seed 和文字編碼器不同，因此不是判斷哪個正確的比較。
- **應用**（經 API，指定項目外的 PNG 為參考）：參考複製到 `references/`，整體 118.8 秒生成了圖像和記錄。記錄中有參考檔案、雜湊、尺寸。
- **再編輯編輯過的圖像**（把茶壺變紅）：保持鳥、牌子、桌子，只變了顏色。
- **GPU 分配**：編輯後剩餘為 0.812 GiB，連續 3 次也不增加（無參考生成後為 0.626 GiB）。
- **參考的尺寸**（2048×2048 的參考、生成為 1024×1024）：

| 編碼參考的短邊 | 參考行 | 參考 | 去噪 | 整體 | 最大記憶體 |
| - | - | - | - | - | - |
| 2048（上游規則） | 4096 | 45.0 s | 182.8 s | 244.4 s | 8.23 GB |
| 1024 | 1024 | 10.3 s | 95.3 s | 121.9 s | 8.39 GB |

應用預設設為 1024。2048 可透過 API 的 `reference_short_edge` 指定。畫面不顯示切換。

### F.5 潛在直接利用（5e）

把應用生成的 1024×1024 圖像作為參考，用相同提示詞和 seed 編輯 2 次（把茶壺變紅）。

| | 參考花費的時間 | 整體 | 與原圖像的 PSNR：64 像素塊中位 | 同：上位 1/4 的塊 |
| - | - | - | - | - |
| 編碼圖像 | 9.6 s | 119.2 s | 32.19 dB | 37.67 dB |
| 使用儲存的潛在 | 1.2 s | 116.3 s | 32.97 dB | 40.41 dB |

兩張之間的 PSNR 為 36.38 dB，看不出外觀差異。編輯中不變的部分（上位塊），使用潛在時更接近原圖約 2.7 dB。這與影片第一幀（附錄 E）相反，估計是因為編輯中參考的潛在直接決定輸出的大部分。

**判斷**：編輯中預設使用（`useImageLatentsForEdits`、預設開啟）。僅在參考是應用生成的圖像（或其 `references/` 副本）、作為參考使用的尺寸與圖像相同、且 **PNG 的雜湊與記錄一致** 時使用。外部修改過的圖像從像素編碼。可透過 API 的 `reference_latents: false` 關閉。比較只有 1 組。

### F.6 與上游不同的點

- 參考的潛在為 posterior 的平均（上游為 seed 42 的取樣）。
- 加到參考行的噪聲和初始噪聲用 `h3_rng`（上游為 numpy）。
- 文字編碼器和視覺塔為影片模型的 GGUF（上游為 int8 + W8A8）。視覺行的嵌入如 F.3 與上游不同。
- 編碼參考的像素數上限（相當於 2048×2048）。應用的預設短邊上限為 1024。
- 圖像縮放用 ImageIO／CoreGraphics（上游為 Pillow 的 Lanczos）。本次比較只有 1024×1024 的參考，未經過縮放。

### F.7 確認的內容

- `make test` 透過（含參考尺寸規則 24 項）。
- `tools/image_phase1/roundtrip_check.py`：62 項全部透過（其中編輯相關 15 項：參考的設定、順序、重複、複製到 `references/`、`project.json` 的相對路徑、非法請求的拒絕、重啟後的恢復）。
- 本地化檢查：1305 鍵，無缺失。
- 畫面：目視確認了排列 3 張參考的面板、編輯中的進度、編輯後的預覽。
- 預設設定（不帶 `reference_latents`）下，把生成的圖像作為參考會使用潛在（引擎日誌）。編輯中途中止會停止，圖像不儲存。
- 確認用的應用以別名副本和不同主目錄執行，退出後刪除了設定區域。沒有寫入已安裝應用的設定。

### F.8 留下的內容、未確認的內容

- **畫面操作本身**（按按鈕、右鍵交換、檔案選擇）。確認到經 API 和畫面外觀為止。未實現拖放新增。
- **參考 3 張以上的生成**、16 張、非正方形參考、小於 1024 的參考（會被放大）、接近縱橫比上限。生成只有 1 張和 2 張，都是 1024×1024 的參考。
- **大輸出與參考組合**（例如給 2048×2048 輸出加參考）的記憶體。事前判斷仍然沒有。
- **未閱讀 MiniMax 官方管線的程式碼。** 參考尺寸、標籤、噪聲、posterior 的處理依據 h3-image-mlx 的實現。
- **影片迴歸的實際執行。** 影片側碰到的只有 VAE 配置檔案查詢位置的追加（傳統位置優先）和 `h3_multimodal.c` 的函式追加。`make test` 透過，但未重新生成影片比較。
- 用“恢復設定”從編輯記錄恢復參考、引擎回退（傳入尺寸不同的潛在時落回像素）的實際執行、空提示詞中填入 `Edit <Picture 1>. `。
- 編輯質量的評價。只看了 3 個編輯（替換 1、顏色變更 2）。人物、文字、多參考合成未看。
- 英文顯示和釋出構建中的確認、面向使用者的指南（`docs/` 的指引）與之前的階段一樣未著手。

## 附錄 G. 階段 6 的結果（收尾）

### G.1 實現的內容（2026-11-15、分支 `image-phase6`）

- **事前判斷**（`h3_image_plan`、`include/h3_image.h`）：不讀取權重，估算文字和 DiT 的 token 數、各階段的記憶體。計算直接使用影片用的 `h3_plan_compute`。`h3_image_generate` 首先執行它，對放不下的請求（判定 `H3_PLAN_TOO_LARGE`）附理由拒絕。可用 `H3_PREFLIGHT=0` 省去。文字 token 數透過實際組裝編輯的排列（`"Picture n: "`、視覺 token、提示詞）來計數（`h3_multimodal_image_edit_token_count`）。
- **文字編碼器的預讀**：應用的圖像生成也像影片一樣設為 1 層（未設定 `H3_QWEN_PREFETCH_DEPTH` 時）。M5 的預設是 3 層，文字階段多用約 3.7 GiB。
- **應用**：有參考時，在參考列表下方顯示“參考增加的 token”和“所需記憶體的參考值”。餘量不足和無法生成時顯示理由，無法生成時也禁用生成按鈕。`GET /api/status` 的 `form.image.plan` 也顯示。
- **seed 輸入欄**：圖像模式面板上部的“seed”。每次變化／固定、輸入值、使用顯示中圖像的 seed。
- **指南**：在 `docs/GUIDE.md`、`docs/GUIDE.md` 中加入“製作和編輯靜態圖像”。無題項目存放位置的記述也改為當前實現（`UntitledProjects`）。
- **工具**：`h3_image_cli … plan`（只顯示估算）。
- 本地化：日英各新增 8 條文案（1313 鍵，無缺失）。

### G.2 估算與實測（M5 24 GB、預讀 1 層）

| 請求 | 文字 token | DiT token | 估算（最大階段） | 實測最大 | 整體時間 |
| - | - | - | - | - | - |
| 從文字 1024×1024 | 15 | 1039 | 4.8 GiB（文字） | 4.76 GiB | 60 s |
| 編輯、參考 1 張（1024×1024） | 1048 | 3096 | 5.8 GiB（文字） | 5.30 GiB | 122 s |
| 編輯、參考 960×544（以 1792×1024 讀取）、輸出 1344×768 | 1816 | 4616 | 6.0 GiB（文字） | 5.51 GiB | 175 s |
| 編輯、參考 3 張（1024×1024 兩張和 960×544） | 3915 | 8779 | 6.5 GiB（文字） | 6.05 GiB | 401 s |

4 個實測都在估算之內。文字 token 數與執行時計數的行數一致。把預讀設為 1 層後，參考 1 張編輯的最大記憶體從 8.4 GB（附錄 F.4、預讀 3 層）降到 5.7 GB，時間不變。

只確認了估算的內容：

- 正方形參考 8 張：文字 8265 token，超過快速處理的上限（7936）。判定為“用慢的方法處理”。DiT 為 7.8 GiB。
- 正方形參考 16 張：文字 16509 token，超過文字編碼器的上限（16384）。引擎在 0.3 秒內拒絕。**正方形參考的實際上限是 15 張。**
- 從文字 2688×1536：DiT 4.8 GiB。未實際執行（2048×2048 在 G.6 實際執行）。

### G.3 編輯的追加驗證（引擎單體）

- **非正方形、小參考**（把 960×544 放大到 1792×1024 讀取。輸出 1344×768）：構圖和文字保持，茶壺變紅。不過提示詞寫了“其餘保持原樣”，杯子也變紅了。
- **參考 3 張**（“把 <Picture 2> 的器皿放到桌上，背景改為 <Picture 3> 的工房。保留茶壺、杯子、牌子。”）：

| | 器皿 | 背景 | 茶壺、杯子、牌子 |
| - | - | - | - |
| 引擎、seed 5 | 未放置 | Picture 2 的工房 | 保留 |
| 引擎、seed 6 | 放置 | Picture 3 的工房 | 保留 |
| 引擎、seed 42 | 放置 | 工房的架子（無人物） | 保留 |
| 上游、seed 5 | 放置 | Picture 2 的工房 | 保留 |
| 把引擎的文字嵌入放入上游 DiT | 放置（與上游幾乎相同的畫） | Picture 2 的工房 | 保留 |

  只有引擎的 seed 5 沒有放置器皿。把引擎的嵌入放入上游 DiT 後得到與上游相同的結果，因此原因不是引擎的文字、視覺嵌入（附錄 F.3 中與上游有差異的部分），而是初始噪聲（seed）的不同。使用多個參考的指示有時會因 seed 只能部分反映。
- 這 3 張的嵌入，視覺行與上游的逐行中位差 0.136，語言行差 0.069（參考 1 張時為 0.098 和 0.054）。

### G.4 確認的內容

- `make test` 透過。`tools/image_phase1/roundtrip_check.py` 62 項全部透過。本地化檢查 1313 鍵，無缺失。
- 釋出配置的構建透過。把該可執行檔案做成確認用 bundle（別名、不同設定區域、不同主目錄）並以英文啟動，目視確認圖像模式面板（參考 2 張、seed、記憶體參考值）以英文顯示。
- 應用狀態（API）中顯示參考 1 張和 2 張的估算。

### G.5 留下的內容、未確認的內容

- **畫面操作**（按鈕、右鍵、檔案選擇、開啟 seed 輸入欄）。按使用者指示本次省略。seed 只看到了按鈕顯示。
- 在畫面上顯示“餘量不足”“無法生成”（需要排列 8 張以上參考）。引擎判定與文案的對應已確認。
- 引擎拒絕請求時的文案仍為英文（應用會事先做相同判定並用日語停止，因此通常不出現）。
- 參考 4 張以上的實際執行、2688×1536（橫長、豎長的“大”）的實際執行。2048×2048 在 G.6 確認。
- 編輯指示的遵循程度僅限這裡看到的數例。有顏色變更波及相鄰物體的例子，以及因 seed 導致部分指示丟失的例子。
- 公開站點的頁面（`docs/*.html`）未更新。釋出時進行。
- 影片迴歸的實際執行與階段 5 一樣未進行（影片側程式碼本次未碰。`H3Engine.swift` 只是把估算的轉換提取為函式）。

### G.6 2048×2048 的確認（2026-11-15、按使用者指示追加）

**引擎單體**（M5 24 GB、預讀 1 層、seed 7）

| 請求 | DiT token | 估算（最大階段） | 實測最大 | 文字 | 參考 | 去噪 | 解碼 | 整體 |
| - | - | - | - | - | - | - | - | - |
| 從文字 2048×2048 | 4127 | 4.81 GiB（文字） | 4.80 GiB | 8.0 s | - | 131.5 s | 11.9 s | 151.7 s |
| 編輯、以 1024 讀取 2048×2048 的參考 | 6179 | 5.81 GiB（文字） | 5.30 GiB | 11.5 s | 10.1 s | 212.9 s | 12.1 s | 247.0 s |
| 編輯、以 2048 讀取 2048×2048 的參考 | 9251 | 5.82 GiB（DiT） | 5.63 GiB | 11.7 s | 43.7 s | 345.8 s | 11.9 s | 413.5 s |

- 3 個都生成了正常圖像，實測在估算之內。從文字生成與估算的差只有 0.01 GiB（文字階段的固定 4.8 GiB 原樣出現）。
- 從文字生成的圖像，1:1 看也看不到分塊接縫（VAE 解碼為 121 個分塊、12 秒）。
- 兩個編輯都替換了杯子為鳥，其餘保持原樣。1:1 裁切下細節（直到表面小傷痕的位置）也保持。參考以 2048 或 1024 讀取，不變部分與原圖像的接近程度都不變（64 像素塊 PSNR 中位 28.08 dB 和 27.75 dB，上位 1/4 的塊 33.09 dB 和 33.47 dB）。時間多 1.7 倍。**應用預設（以 1024 讀取）即使對 2048×2048 輸出也不需要改變。**

**應用**（經 API、“大”正方形）

- 從文字 2048×2048：141.5 秒。PNG 6.3 MB、潛在 1.6 MB（128×128）、記錄儲存。
- 把該圖像作為參考以 2048×2048 編輯（夕景改為雪夜）：217.6 秒。保持燈塔和岩石的形狀，天空、雪、燈光變化。記錄中加入參考，參考以 1024×1024 讀取（與圖像尺寸不同，因此不是潛在而是從像素讀取）。
- 生成後的 GPU 分配兩次都是 0.005 GiB（預讀設為 1 層前殘留 0.6〜0.8 GiB）。

**人物特寫**（引擎單體、2048×2048、從文字。圖像在 `misc/image-phase6/skin/`）

- 年邁漁夫的臉（seed 21、文字、去噪、解碼合計 141 秒）和帶雀斑的女性的臉（seed 22、同 144 秒）。兩者都無破綻地生成。
- 1:1 看時，毛孔、皺紋、斑點、胡茬、睫毛、雀斑都一一描繪。分塊邊界未發現臺階（按列、行的相鄰像素差，最大也在中位 5σ 以內。位置也不是分塊邊界）。
- 1:1 下，皮膚有稍像蠟的光澤和輪廓強調。是模型的畫法、int8 權重還是此引擎造成的尚未區分（與上游初始噪聲不同，因此無法在同圖畫上比較）。
- 對指示的忠實度：女性寫了“30 多歲”，但看起來更年長。漁夫的臉近到超出畫面。

**未確認的內容**：連續製作多張 2048×2048、給 2048×2048 輸出加 2 張以上參考、在小於 24 GB 的 Mac 上實際執行（估算中文字階段的 4.8〜5.8 GiB 最大，因此 16 GB 按計算可以容納）。

## 附錄 H. 階段 7 的結果（速度）

### H.1 明細（M5 24 GB、1024×1024、從文字、變更前）

- 整體 60 秒中，去噪 49 秒。權重讀取為 108 GiB 用 21 秒（5.1 GiB/s），與計算重疊，等待只有 0.01 秒。讀取不是瓶頸。
- 相同條件下改為 256×256，去噪也要 24 秒。與圖像大小（token 數）無關的固定成本每步約 4 秒。
- 固定成本的真身是把 ComfyUI 的 int8 + ConvRot 權重按塊、按步恢復為 BF16 的處理（`h3_gpu_comfy_int8_expand`）。把每塊 341 MB 的 int8 寫成 682 MB 的 BF16 後再做 BF16 計算，6 步共 300 次，合計使用約 17 秒 GPU 時間（用計量用臨時程式碼在展開後立即等待 GPU 測得）。

### H.2 變更的內容

加入了與上游（h3-image-mlx）一樣不恢復 int8 權重而直接計算的路徑。

- ConvRot 的旋轉（疊加每次 4 列的 Hadamard 變換）是自身的逆，也等於轉置。因此“旋轉後的權重 × 旋轉後的輸入 ＝ 原權重 × 原輸入”。代替恢復權重，把各線性層的輸入同樣旋轉（`h3_gpu_hadamard_rows_bf16`，輸入每步數 MB）。
- 量化旋轉後的輸入，用影片常駐模式使用的 M5 int8 核心（QKV、注意力輸出、MLP 的 FC1、FC2）計算。把檢查點的 int8 值直接讀入為影片製作的 int8 替換槽（注意力快取的槽）。每行 scale 常駐。QKV 在讀取時從 ComfyUI 的 `[全部 Q; 全部 K; 全部 V]` 重排為每個頭的 `[q; k; v]`。
- 讀取把 1 個塊分給 10 個執行緒同時讀（4 個執行緒時 3.9 GiB/s，出現 8.6 秒等待。10 個執行緒 5.4 GiB/s，等待 1.3 秒）。
- 條件：圖像模型、指定 SSD 流式、ComfyUI 的 int8 檢查點、有 M5 的 int8 核心、無 LoRA。缺任何一個則保持傳統路徑。`H3_IMAGE_INT8_DIRECT=0` 可回到傳統路徑。
- 不改變影片路徑。int8 的 MLP 函式保留不旋轉呼叫的傳統入口，共用內部實現。

### H.3 正確性

- `tests/test_quant.c`：旋轉後的輸入與 CPU 參照實現（`h3_convrot_rotate`）一致（BF16 舍入範圍、3.8e-3），int8 值 × 旋轉輸入與恢復權重 × 原輸入一致（相對 1.7e-4）。加入 `make test`。
- 與基準（上游）的逐步比較（`h3_image_dit_check … forced`），速度的相對 L2：

| | 變更前（恢復為 BF16） | 變更後（保持 int8） |
| - | - | - |
| 從文字（茶壺、1024×1024） | 1.0〜4.5% | 1.2〜6.4% |
| 編輯、參考 1 張 | 1.3〜2.3%（附錄 F.3） | 1.4〜2.6% |

  只有第 2 步差異稍大（4.5% → 6.4%，cos 0.998）。上游自身也把啟用量化為 int8 計算（W8A8），其他步與變更前相同範圍。
- 相同 seed 的圖像在構圖、顏色、質感上都接近到與變更前難以區分的程度（杯子把手的方向等細節不同）。
- 影片迴歸：用相同 seed 重新制作階段 1 確認中生成的影片（GGUF、SSD 流式、1 秒、4 步、帶第一張圖像），潛在檔案（`.h3lt`）位元組一致。

### H.4 時間與記憶體（M5 24 GB、引擎單體、預讀 1 層）

| 請求 | 變更前 整體（去噪） | 變更後 整體（去噪） | 最大記憶體 前 → 後 |
| - | - | - | - |
| 從文字 1024×1024 | 60.3 s（49.4 s） | 35.1 s（22.4 s） | 5.11 → 4.34 GB |
| 編輯、參考 1 張、1024×1024 | 122.2 s（97.0 s） | 81.3 s（56.5 s） | 5.69 → 5.70 GB |
| 從文字 2048×2048 | 151.7 s（131.5 s） | 99.2 s（78.1 s） | 5.15 → 4.59 GB |
| 編輯、2048×2048（參考以 1024 讀取） | 247.0 s（212.9 s） | 159.0 s（125.3 s） | 5.69 → 5.69 GB |
| 編輯、參考 3 張、1024×1024 | 400.9 s（319.7 s） | 278.6 s（197.4 s） | 6.50 → 6.47 GB |

- 參考 3 張的 seed 不同（前 5、後 6），但 token 數相同。
- 1024×1024 的去噪變為 22.4 秒。變更前與在同一機器上執行的上游 DiT（無預讀、50.5 秒、附錄 C.3）程度相同。與上游 README 的 23.6 秒（M5 Pro、帶預讀和非同步執行）並列的水平，但包含什麼時間未確認。現在 GPU 計算（19 秒）是瓶頸，讀取等待 1.3 秒。
- 編輯中 token 數增加，計算成為瓶頸，縮短只停留在 3〜4 成。
- 事前判斷的估算（附錄 G）未變。實測全部在估算之內。

### H.5 應用中的確認

- 經 API，從文字 1024×1024 為 32.5 秒，該圖像的編輯（參考來自儲存的潛在）為 72.4 秒。確認日誌中出現新路徑（`int8 blocks streamed as stored`）、生成後 GPU 分配回到 0.009 GiB。
- 把進度分配調整為新的時間（去噪開始為 29%，編輯為 28%）。
- **發現並修正的缺陷**：影片留在預覽中時生成圖像，會顯示該影片而不是圖像進度，影片匯出按鈕也可按。改為生成圖像期間先顯示進度（`PreviewPane.swift`）。

### H.6 未確認的內容

- 在 M5 以外（沒有 int8 核心的 GPU）切換到傳統路徑的實際執行。條件判定只在程式碼中確認。
- 連續製作 2 張以上時的時間（第 2 張以後也做相同讀取。24 GB 上沒有讓權重常駐的餘地）。
- 官方 BF16 分發下的速度（該路徑只針對 ComfyUI 的 int8 版）。
- 影片迴歸只有 1 個。int8 的 MLP 以外的 GPU 函式未變。

## 附錄 I. 階段 8 的結果（P-H3-Image）

### I.1 分發包的內容（2026-11-15、取回頭和部分張量比較）

物件：`PrunaAI/P-H3-Image-Comfy`（`44a0fb73`）和 diffusers 版 `PrunaAI/P-H3-Image`（`7f98acef`）。比較工具為 `tools/image_phase8/fetch_tensor.py`（用範圍指定逐個獲取張量）。

- **DiT 就是“影片 FL2VA ＋ 附帶 LoRA（強度 1.0）”。** 與 `Comfy-Org/MiniMax-H3` 的 `minimax_h3_fl2va_bf16` 比較，norm、patch 投影、`condition_proj`、最終層（`video_out` 為單頭 [96,5376]、`audio_out` 也是）位元組一致。塊的線性層差 0.1〜0.2%，該差與加上 `B·A·(alpha/rank)`（alpha 128、rank 128，倍率 1.0）並舍入到 bf16 的值在全部要素 1 個刻度以內一致（最小二乘倍率 0.9996、1.0000）。LoRA 觸碰的只有 50 個塊和 token refiner 2 層的 4 個線性層。AdaLN 為曲線形式，表為 [4097,16]（FL2VA 的 pruned 版為 [1025,8]）。
- **文字編碼器是重新訓練的 Qwen3-VL-4B。** 與市售的 `Qwen/Qwen3-VL-4B-Instruct` 比較，語言層和視覺部都差 1.7〜3.6%（只有最終 norm 一致）。同一檔案中有 `text_connector.*`（F32）。
- **VAE：編碼器與影片 VAE 相同，解碼器是把影片解碼器重做為 1 幀輸出的。** 名稱集合與影片 VAE 相同（只缺 `mask_token`）。編碼器在 fp16 舍入範圍內一致。解碼器形狀相同（36 層、32 頭 × 64、RoPE 0.75），權重差約 8%，`proj_out` 為 [768,2048]（影片為 [3072,2048]）。
- **許可證**：`LICENSE` 與影片的 MiniMax H3 Community License Agreement 位元組一致。Qwen3-VL-4B 來源的部分為 Apache-2.0（`NOTICE`）。
- **最大 token 長**：diffusers 和 ComfyUI 都不截斷提示詞。引擎按圖像共通的 4096 token 截斷（只有超過它的提示詞與上游不同）。
- **提示詞上取樣器**（Qwen3.5-9B、預設啟用）不處理。它是把短請求改寫為長提示詞的生成用 LLM，具有引擎沒有的結構（Qwen3.5）。在指南中寫了提示詞的寫法。

### I.2 上游的處理（閱讀 diffusers `43e30028` 和 ComfyUI `157db2e`）

- **文字**：直接對提示詞分詞（無特殊 token）。把 `hidden_states[13,19,25,31,36]`（13〜31 是該層的輸入，36 是最終 norm 之後）按 token 連線（12800），`(x − input_mean)/input_std`、`proj`（F32 [5120,12800]、無 bias）、`× output_std + output_mean`，把開頭行替換為 `sink_embedding`。標籤全部為文字（1）。
- **DiT**：保持影片模型，`[text | 音訊 | 圖像]`。圖像為 1 個潛在幀，音訊為 2 個潛在 × 2 通道（32 維）。位置為文字 0..N−1，音訊和圖像的時刻從 N 開始（音訊為 N, N+1，通道 0 和 1 在圖像 w 網格的兩端；圖像為 N）。編輯時參考取 N, N+1, …，生成側在其後。音訊也直接使用與圖像相同的 8 步 σ 序列（無 shift）。參考的時刻為 max(t, 0.999)。
- **取樣**：8 步，σ = 1.0, 0.984753, 0.967905, 0.951688, 0.925372, 0.881923, 0.810083, 0.528718, 0。無 CFG。音訊丟棄。
- **VAE 解碼器**：與影片解碼器相同的塊。RoPE 為 (t, h, w) 3 軸，t 對所有 token 為 `2·(0.5/7) − 1`（影片 7 幀中最初的位置）。輸出為 1 幀 3×16×16。分塊 256 px、重疊 64 px 以上（與圖像 VAE 相同規則）。
- **編輯**（未實現）：對每個參考 `"<Picture i>: "`（帶尖括號）和視覺 token，在提示詞前加 `"Edit <Picture 1>. "`（已經這樣開頭的保持原樣）。視覺約 1 MP，VAE 的參考 1〜8 MP，編輯畫面讓 Picture 1 為 4 MP 以上。

### I.3 實現的內容

- `src/model/h3_text_encoder.c`：語言模型的尺寸（層數、寬度、中間層、頭數）改為從權重形狀讀取。同一資料夾中有 `text_connector.proj.weight` 時作為 P-H3-Image 執行全部 36 層和最終 norm，取出上述 5 處，並用 CPU（Accelerate 的 sgemm）計算聯結器。32B 路徑仍為 50 層。
- `src/model/h3_image_vae.c`：`post_quant_conv` 為 3D（5 維）時作為 P-H3-Image 的解碼器，把 RoPE 改為 3 軸（t 固定）。塊的線性層在 M5 上與影片 VAE 一樣用 int8（`H3_VAE_INT8=0` 為 F32）。H3 Image 的解碼器保持 F32。
- `src/core/h3_image.c`：DiT 有音訊分支、文字編碼器有聯結器時作為 P-H3-Image，處理音訊 2 個潛在的排列、8 步 σ 序列，並用影片用的 `h3_dit_forward` 同時推進圖像和音訊。編輯為 I.7。新增了 `h3_image_get_info`（模型名、步數、是否可編輯、參考上限）。
- `src/model/h3_dit_setup.c`：把 1 個潛在幀的影片檢查點也作為靜態圖像處理，最終層設為 F32，使用階段 7 的保持 int8 計算的路徑（影片潛在幀為 2 以上，因此不變）。
- 應用：圖像模型的匯入改為按“模型描述”切換，並加入 P-H3-Image 的匯入（3 個檔案約 36 GB、`vae/config.json`、`tokenizer.json`、`LICENSE`、`LICENSE-APACHE`、`NOTICE`、SHA-256 核對和記錄）。可從模型管理和麵板選單選擇。對不能編輯的模型禁用參考圖像的新增和“編輯此圖像”，並在 API 也拒絕（最初用於 P-H3-Image，I.7 支援編輯後，現在兩個模型都能編輯）。圖像尺寸中加入“特大”（約 8MP：2912×2912、3808×2176）。PNG 的 AI 生成標示和記錄中加入使用的模型名（P-H3-Image）。
- 指南（日英）、`THIRD_PARTY_NOTICES.md`、翻譯（1327 鍵，缺失 0）。

### I.4 正確性

- **文字**：比較 `tools/image_phase8/ref_text.py`（以 bf16 執行 transformers 的 Qwen3VL，聯結器與 diffusers 相同公式）和引擎的輸出。token 序列一致。逐 token 的相對差中位 0.60%（茶壺、31 token）和 0.64%（陶藝家、39 token），最大 0.9% 和 1.7%，cos 最小 0.99996 和 0.99987。bf16 舍入的大小。
- **VAE 解碼器**：與 `tools/image_phase8/ref_vae.py`（把 diffusers 的解碼器用 PyTorch 重寫、F32）在 768×768（16 個分塊）比較。引擎 F32 為 PSNR 51.8 dB，int8 為 48.4 dB（引擎側為舍入到 8 位的 PPM）。差超過 0.02 的像素為 0.4%，只在縱橫分塊重疊相交的角（引擎與接合後的行混合，diffusers 與接合前的分塊混合。與 H3 Image 相同的接合方式，因此未改）。
- **排列**：在 `tests/test_image_reference.c` 中加入與按 diffusers 公式計算的位置（文字 7、參考 1 張、音訊 2、圖像 6×8）的一致檢查（`make test`）。
- **DiT**：沒有能在 Mac 上執行的上游實現，因此未做逐步比較。DiT 本身與影片 FL2VA 相同權重、相同程式碼，改變的只有排列（上述測試）和 1 幀的處理。比較了保持 int8 的路徑和恢復 BF16 的路徑在相同 seed 下的圖像，PSNR 28.8 dB（構圖相同、細節不同）。任何尺寸都能生成文字（“OPEN”）和人物皮膚細節無破綻的圖像。
- **迴歸**：H3 Image 的文字嵌入（32B）和 VAE 解碼輸出與變更前位元組一致。未執行影片生成（DiT 的變更只在潛在幀為 1 時，文字編碼器 32B 的路徑已確認位元組一致）。

### I.5 時間與記憶體（M5 24 GB、引擎單體、從文字）

| 大小 | 整體 | 文字 | 去噪 | VAE | 最大記憶體 |
| - | - | - | - | - | - |
| 1024×1024 | 35.1 s | 1.5 s | 26.7 s | 6.2 s | 5.05 GB |
| 2048×2048 | 109.0 s | 1.5 s | 89.0 s | 18.2 s | 5.02 GB |
| 2912×2912（8MP） | 235.0 s | 1.4 s | 203.3 s | 30.0 s | 5.09 GB |
| 2496×3360（8MP、人物） | 237.6 s | 1.8 s | 204.3 s | 31.2 s | 5.10 GB |

- 文字編碼器為 4B，因此 1.5 秒（H3 Image 的 32B 在短提示詞時約 8 秒）。VAE 解碼比 H3 Image（1024×1024 為 2.9 秒）更重（6.2 秒，2.4B 的權重以 int8 使用）。
- 1024×1024 的整體與 H3 Image 幾乎相同（步數為 8 對 6，但文字更快）。
- 恢復 BF16 的傳統路徑中，1024×1024 的去噪為 62.0 秒（保持 int8 的 2.3 倍）。
- 事前判斷的文字編碼器估算仍為 32B（8.5 GiB），對 4B 過多但偏安全。DiT 的估算加入了音訊的 4 行。

### I.6 應用中的確認（隔離環境、API）

- 複製已獲取的檔案放置，走通匯入流程（與釋出源列表核對、小檔案獲取、36 GB 的 SHA-256 核對、記錄、登記到列表）。在沒有影片模型的環境中也能執行。
- 1024×1024 為 34.5 秒，“特大”（2912×2912）為 245 秒。記錄中有模型名、釋出源、版本、8 步的 σ 序列，PNG 的 `AISystemUsed` 和說明變為 P-H3-Image。
- 在支援編輯之前的版本，確認了帶參考圖像的生成和 API 的 `use-image as edit / edit_reference` 會被拒絕。支援編輯後的應用確認在 I.7。

### I.7 編輯（參考圖像、按使用者指示在同一階段追加）

- **視覺部**：`src/model/h3_vision_encoder.c` 的尺寸改為從權重讀取（4B 為 24 個塊、1024 寬、頭 64 維、輸出 2560。DeepStack 的塊按公開配置 32B 為 [8,16,24]、4B 為 [5,11,17]）。輸出寬度放在 `h3_vision_output.width`，與語言模型的寬度不同則拒絕。32B 的編輯嵌入與變更前位元組一致。
- **排列**：標籤為 `<Picture n>: `（H3 Image 為 `Picture n: `）。指示不以 `Edit <Picture 1>.` 或 `subject_definitions:` 開頭時，在前面加 `Edit <Picture 1>. `（與 diffusers 相同）。
- **大小**（`h3_image_reference_canvas_ph3`、在 `make test` 確認）：VAE 用原始大小，面積在 1〜8MP 之外時縮小、放大到接近的端。視覺部約 100 萬像素（在 20% 以內則用原始大小）。兩者都保持縱橫比並為 32 的倍數。最多 8 張。參考的潛在使用編碼器平均，並加 0.1% 的噪聲（與 H3 Image 相同。diffusers 從 seed 42 的 posterior 取樣並舍入到 fp16）。
- **正確性**：以 1024×1024 的參考 1 張和指示，token 序列（1062）一致。逐行相對差為視覺部的行中位 0.79%（最大 5.6%）、提示詞的行中位 0.61%（`ref_text.py --image`、transformers 的 Qwen3VL 和處理器）。
- **端到端執行**（M5 24 GB）：

| 編輯 | 整體 | 文字 | 參考 | 去噪 | 最大記憶體 |
| - | - | - | - | - | - |
| 參考 1 張（1024²）→ 1024² | 137.3 s | 4.1 s | 12.5 s | 110.5 s | 4.53 GB |
| 參考 2 張（1024² ×2）→ 1024² | 250.0 s | 10.9 s | 24.9 s | 204.0 s | 4.72 GB |
| 應用：參考 1 張（儲存的潛在）→ 2048² | 294.2 s | | | | |

  任何一個都只有指示的部分變化，寫明保留的內容（茶壺、牌子、背景、人物、工房）原樣保留。把第 2 張參考的器皿放到第 1 張圖像中的指示也透過了。
- **應用**：參考上限從模型獲取（P-H3-Image 為 8 張）。加入第一個參考時的尺寸，P-H3-Image 對齊到 4〜8MP（1024² 的參考則為 2048²）。儲存潛在的再利用按 P-H3-Image 的尺寸規則判斷，在上面的 2048² 編輯中被使用。

### I.8 留下的內容、未確認的內容

- **提示詞上取樣器**：不支援（I.1）。
- **只用 LoRA 的路徑**：把手頭的影片 FL2VA 加上附帶 LoRA（2 GB），就不需要取 21 GB 的 DiT。引擎能給影片 DiT 加 LoRA，但圖像路徑沒有使用。
- int8 版的文字編碼器（5.1 GB）和 VAE（3.1 GB）：尚未確認能否讀取，因此匯入使用 bf16 版（合計多約 6.5 GB）。
- 畫面操作（匯入 sheet 的按鈕、選單、編輯欄）未確認。
- 8MP 的參考或 8MP 畫面的編輯（token 數超過 1 萬，耗時較長。事前判斷會用估算拒絕）、3 張以上參考。沒有影片模型的環境中，啟動時會顯示影片模型的引導（以往的動作）。
- 連續製作 2 張以上時的時間、M5 以外的 Mac。

## 附錄 J. 階段 9 的結果（以更小的形式匯入 P-H3-Image）

### J.1 int8 版文字編碼器和 VAE（2026-11-15）

- **讀取**：VAE，以及文字編碼器的第一層、嵌入、視覺部，權重儲存能恢復 ComfyUI 的 int8 讀取。只有文字編碼器層的預讀（`read_weight_bf16`）拒絕 int8，因此加入在 CPU 上恢復 BF16 的 `h3_weight_comfy_int8_read_bf16` 並使用。
- **文字**：與 PyTorch 基準（bf16 權重）的逐行相對差為從文字中位 1.05%（bf16 版 0.60%）、編輯 1.14%（同 0.79%）。cos 最小 0.99989 和 0.99831。
- **VAE**：與基準的 PSNR 為 48.4 dB，與把 bf16 版的權重改為 int8 時相同（兩者在 M5 上都以 int8 計算）。
- **圖像**：相同 seed 下，與 bf16 一套在構圖、質感上都難以區分（茶壺在背景花的有無等細節上不同。PSNR 23.5 dB）。人物皮膚細節也同等。
- **時間與記憶體**（1024×1024、從文字）：整體 37.6 秒（bf16 一套 34.6 秒。在 CPU 恢復 int8 的部分使 VAE 階段長 2.4 秒），最大記憶體 6.19 GB（同 5.06 GB）。把恢復 int8 時的臨時緩衝從 malloc 改為 mmap，從 9.0 GB 降下（malloc 一直持有釋放的大塊）。仍然多約 1 GB 的原因未查明。
- 匯入量從 35.9 GB 變為 29.5 GB。應用的“P-H3-Image”使用這一套。

### J.2 影片模型＋LoRA

- 圖像模型的資料夾中有 `lora/` 時，把其中的 1 個 .safetensors 以強度 1.0 作用於 DiT（`h3_image.c`）。引擎的 LoRA 讀取已支援 ComfyUI 形式（alpha、token refiner、QKV 排列）。DiT 與影片路徑一樣從 SSD 讀取，不使用保持 int8 的路徑（階段 7）。
- **確認**（使用者的影片模型、FL2VA 的 Q4_K GGUF、10.6 GiB、AdaLN 為曲線形式 [1025,8]）：
  - 加上 LoRA 後，得到與 P-H3-Image 本體相同構圖、皺紋、皮膚質感的人物。去掉後，相同 seed 也會變成皮膚光滑的另一種畫風（FL2VA 本身）。
  - 從文字 1024×1024：73.4 秒（去噪 64.1 秒。無 LoRA 的 FL2VA 為 46.8 秒，本體的 int8 為 27 秒），最大記憶體 5.96 GB。
  - 參考 1 張的編輯、1024×1024：143.2 秒（本體 137.3 秒），最大記憶體 6.13 GB。把杯子換成鳥的編輯與本體幾乎相同的結果。
- **應用**：作為“P-H3-Image LoRA”（資料夾 `P-H3-Image-LoRA`），獲取 LoRA、int8 的文字編碼器和 VAE（約 10.2 GB），並複製已匯入影片模型的 `FL2VA/transformer`（已確認同一捲上為克隆，可用容量不變）。沒有影片模型時，在獲取前說明理由並停止。記錄（`H3IMAGE_PROVENANCE.json`）中寫複製來源。
- 在隔離環境中，經 API 確認了 2 種匯入（核對、登記）和各自的生成（本體 36.7 秒、LoRA 73.9 秒）。PNG 的 AI 生成標示兩者都是 P-H3-Image。

### J.3 未確認的內容

- 影片模型為 FL2VA 以外（HyperFlow 等）時 LoRA 的匯入。HyperFlow 不接受 LoRA，生成時應被拒絕，但匯入階段不會停止。
- 影片模型為 bf16 或 int8 的 FL2VA 時的速度與畫質（只確認了 Q4_K 的 GGUF）。
- int8 版讀取時最大記憶體多約 1 GB 的原因。
- 畫面操作（匯入 sheet 的切換、選單）。
