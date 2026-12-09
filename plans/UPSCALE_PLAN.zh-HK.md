# H3MacPi 放大（AI 影片超解析度）方案

[English](UPSCALE_PLAN.md) | 簡體中文 | [繁體中文](UPSCALE_PLAN.zh-HK.md)

本檔案是“AI 影片超解析度”功能的設計與實現方案，該功能用生成的細節放大成品影片。
它把決策、已核實的事實、估算和未決點分開，使實現者（人或 AI）無需猜測即可開始。
2026-10-28 針對 H3MacPi v0.7.1 的 main 編寫。

## 背景（本檔案為何存在）

- 下一個任務是放大。LightX2V 評審備忘錄（2026-10-28）的結論是：
  “不要替換 H3 引擎；在質量方面，構建**一個獨立的放大器，採用 SwiftVR 的記憶體高效 ReAE**；
  在 H3 一側，單獨計算 LoRA 修正，並在需要處改進記憶體管理。”
- 現有的放大（v0.6.8–0.6.9）止步於 Lanczos / MetalFX / Real-ESRGAN（CNN），無法給出
  “SeedVR2 的生成式紋理”。SeedVR2 本身在 24 GB Mac 上不實用（34 GB 記憶體，320x240 的 149 幀需 539 s）。
- 本檔案的寫法使實現者（人或 AI）**可以毫不猶豫地開始實現**，
  並把決策、已核實的事實、估算和未決點分開。

## 決策（2026-10-28）

| 問題 | 決策 |
|---|---|
| 模型 | **兩者都設計。** 構建一個“一步式 Wan 家族 VSR 引擎”；先做 SwiftVR，結構上讓 FlashVSR-1.1 Tiny 之後可以加入 |
| 檔案 | **新的雙語對**（`UPSCALE_PLAN.md` / `UPSCALE_PLAN.md`） |
| 備選（用 H3 自身做 re-noise “hires-fix”） | **作為實驗階段納入** |

---

## §0 如何閱讀本檔案、前提假設

- 目標倉庫：`~/Documents/work/H3MacPi`（MIT）。工作按**每個任務從 main 開一個分支**進行，
  合併後刪除（本倉庫的工作規則）。提交前檢查 `git branch --show-current`。
- 記號：**[已驗證]** = 在原始碼或官方材料中確認，**[估算]** = 計算或推斷，**[待定]** = 實現中測量或確認。
- 目標機器：24 GB 的 Apple Silicon 為基線。**M5（MTLGPUFamilyApple10，Metal 4 TensorOps）**走 int8 NAX 路徑；
  其他所有（M1–M4）**必須**在 BF16 MPSGraph 路徑上工作（較慢）。
- 不使用外部程式（不用 ffmpeg 等）。一切都在應用內執行（與現有放大的約束相同）。
- 權重**不隨包分發**。使用者在首次使用時從 Hugging Face 獲取（顯示許可證），應用將其轉換為裝置端快取。

## §1 背景、目的、目標

- 目標：在 24 GB Mac 上以實用時間，用生成式細節把成品影片（例如 960x544、24 fps、5–90 s）**放大 2 倍（之後 4 倍）**。
  使用者關注的是“SeedVR2 級別的皮膚、頭髮和紋理”。
- 非目標：替換 H3 生成引擎、訓練、移植 SeedVR2。
- **質量目標（首要）：儘可能接近 SeedVR2（3B）的輸出。** SeedVR2 本身無法在 24 GB Mac 上執行，因此目標定義為
  “以 SeedVR2 作為質量的黃金參考，把本實現的輸出與其對比，縮小差距”（如何測量：§9.5）。
  目標：在同一輸入集上，無參考質量指標（MUSIQ / MANIQA / CLIP-IQA，影片用 DOVER）的均值**至少為 SeedVR2-3B 的 95%**，
  閃爍指標不差於 SeedVR2，且在使用者的盲測 A/B 中，多數案例“與 SeedVR2 無法區分或相當” [目標值]。
  本 Metal 移植與官方 PyTorch SwiftVR 的差異必須保持在 §9 的一致性容差內（移植不得損失質量）。
- 成功標準（驗收；§8 中重複）：
  - 用 §9.5 流程測量質量目標，並把結果（達成／未達成，附帶差距分解）記錄在檔案中。
  - 960x544→1920x1088，124 幀（5.17 s）在 **24 GB M5 上 2 分鐘以內 [估算目標]**，峰值 ≤ 10 GiB。
  - 在 24 GB M4 上也能完成（目標 ≤ 6 分鐘，峰值 ≤ 14 GiB）。
  - 與 PyTorch 參考的數值一致（容差見 §9）。
  - 加入現有“Enlarge”（放大）UI 作為一個選項；現有四種方法不變。
- 質量與速度的優先順序：**始終保留質量優先模式（full attention、BF16、overlap 開啟）；只有在測量質量差異後，才把速度模式（MFSWA、int8）設為預設。**

## §2 候選模型調研（2026-10-28）

| 項目 | SwiftVR（首選） | FlashVSR-1.1 Tiny（次選） | （參考）SeedVR2 |
|---|---|---|---|
| 官方 | github H-oliday/SwiftVR、HF H-oliday/SwiftVR、arXiv 2606.09516 | github OpenImagingLab/FlashVSR、HF JunhaoZhuang/FlashVSR-v1.1 | ByteDance-Seed |
| 骨幹 | Wan2.2-TI2V-5B（30 層，dim 3072，24 頭×128，FFN 14336，輸入/輸出 48 ch，patch (1,2,2)）**[已驗證：transformer/config.json]** | Wan2.1-T2V-1.3B 形狀（30 層，dim 1536，12 頭×128，FFN 8960，輸入/輸出 16 ch）**[已驗證：Wan2.1-1.3B config；DMD 權重 5.68 GB = 1.42B F32]** | 3B/7B DiT |
| 推理 | **1 步**，t=1000 固定，z_HQ = z_LQ − v **[已驗證]** | 1 步，t=1000，流式 KV cache，噪聲輸入 + LQ 特徵相加 **[已驗證]** | 多步 |
| 注意力 | MFSWA：16x16 視窗（latent-token 網格），完整時間範圍，偶數層不移位／奇數層半視窗移位，視窗鉗制，無 mask 的稠密 SDPA **[已驗證：官方 transformer.py / LightX2V attention.py]** | 3D 視窗（2,8,8），因果塊 mask，**LCSA = 從 Q/K 視窗均值做 top-k 塊選擇**（區域性範圍 9/11），需要塊稀疏 kernel **[已驗證]** | full attention |
| AE | **ReAE** 40.95M 引數，16x 空間，4x 時間，48 ch，TAEHV 家族（帶 MemBlock 狀態的因果流式）**[已驗證：官方 reae.py]** | TCDecoder（TAEHV 家族 [512,256,128,128]，latent 16+768，LQ 像素作為條件拼接）+ LQ_proj_in（Causal_LQ4x_Proj，576 MB） | 3D VAE |
| 權重 | F32 20.0 GB + reae 164 MB + prompt_emb 4.2 MB | 5.68 GB + 0.58 GB + 0.19 GB（Tiny 不需要 Wan2.1_VAE 0.5 GB） | — |
| 許可證 | **SwiftVR Research License（非商業，僅限研究／個人使用；商業使用需書面許可）**。程式碼為 Apache-2.0。較早的 HF 頁面寫的是 Apache-2.0，但當前 README 寫的是 Research License **[已驗證]**。2026-11-01：如附錄 A.5 所記錄，應用把下載固定到宣告為 Apache-2.0 的修訂並校驗 SHA-256 | **Apache-2.0**（程式碼與 HF tag） | Apache-2.0 |
| 公開效能 | H100 bf16 1920x1080：Enc 26 ms / DiT 328 ms / Dec 85 ms，24 幀，峰值 29 GB（ReAE 未批處理）**[已驗證：論文 Table 5]** | A100 768x1408 ≈17 fps **[已驗證]** | H100 1440p 24 幀 17.3 s |
| 4x 之外 | 論文只展示 4x。輸入在復原前雙線性縮放到目標尺寸，因此**任何倍率（含 2x）在機制上都可能；質量待測 [待定]** | “僅 4x”，輸入中心裁剪到 128 的倍數 | — |
| Apple 實現 | 無（MPS 未測試） | WaifuFinder 的 Swift/MLX 轉換（BF16 3.5 GB，ROI 在 16 GB Mac 上驗證） | mlx-gen（需要 ffmpeg） |

額外候選 **[未調研]**：FlashVSR+（2026-10 釋出，github OpenImagingLab/FlashVSR_Plus，arXiv 2610.17552，聲稱以“Hybrid Attention + RY-DMD”獲得更好質量，已釋出預訓練模型）。在 P1 中檢查其許可證、骨幹和注意力方案，並決定它是否取代 FlashVSR Tiny 成為第二個後端候選。

**判斷**：SwiftVR 在質量、速度和實現簡單性上是最強候選（常量條件、無 mask 注意力、小 AE）。
唯一的障礙是許可證 → **不隨包分發；使用者下載並附非商業宣告**（與現有 MiniMax H3 Community License 宣告相同的風格）。
FlashVSR Tiny 在許可證上安全，但需要資料相關的塊稀疏注意力和 KV cache，因此工作量更大 → 第二階段。
關於與 SeedVR2 的質量差距，SwiftVR 論文聲稱“強”無參考質量，但**本調研未獲得具體對比數字 [待定]** → 我們自己在 §9.5 測量。

## §3 現有程式碼地圖（實現者先讀什麼）

| 角色 | 位置 | 要點 |
|---|---|---|
| 放大入口、幀 I/O | `native/H3MacPi/Sources/H3MacPi/VideoUpscale.swift` | `VideoUpscaler` 列舉（rawValue = API 名稱與記錄值）、`UpscaleFactor` 1.5/2/3/4、**私有 `FrameScaler`**（一幀 BGRA8 → 一幀，同步，無時間狀態）、AVAssetReader（32BGRA，Metal 相容）→ 縮放 → AVAssetWriter（HEVC，質量值），音訊和後設資料透傳，寫入隱藏檔案並在完成時替換，每 4 幀報告進度，幀間可取消 |
| CNN 超解析度 | `RealESRGAN.swift` | MPSGraph F16，每個瓦片 `graph.run`（無 executable），瓦片 = 1024 核心 + 上下文，F16 safetensors 載入器 |
| 現有 TAEHV 家族解碼器 | `TinyPreviewDecoder.swift` | **與 ReAE 相同的層結構**（Clamp、conv、MemBlock、最近鄰 2x、TGrow、pixel shuffle）在 MPSGraph 中。`MPSGraphExecutable` 按形狀快取，僅 GPU 放置（ANE 拒絕 F32） |
| UI | `UpscaleSheet.swift`、`H3MacPi.swift`（Video 選單）、`ProjectViews.swift`、`ContentView.swift`（進度橫幅） | 列舉 `VideoUpscaler.allCases`；透過 `isAvailable` 禁用 |
| HTTP API | `GenerationViewModel+API.swift` | `/api/project/upscale-video`、`/api/upscale-file`、`/api/upscale/cancel`；校驗 `upscaler`/`scale` |
| 記錄 | `Projects.swift`（`upscaledFrom`、`upscaler`、`upscaledSize`、`upscaleFactor`）、`Continuation.swift`（放大） | 未知 rawValue 回退為 nil／標準 |
| 現有按需下載 | `DenoisePreview.swift`（taeh3 22.7 MB，URLSession）、`ModelDownloader.swift`（可續傳、分塊，用於超大檢查點）、`ModelImportDownload.swift`（`ModelLicenseNotice`） | 大檔案下載複用 `ModelDownloader` |
| 引擎 GPU 基礎 | `h3_gpu.h/.m`、`h3_shaders.metal`（執行時編譯；新 kernel 必須加入 `h3_gpu_create` 的名稱列表）、`h3_metal.m` | BF16/int8 linear（NAX `matmul2d`）、MPSGraph SDPA（帶 batch 維）、LayerNorm/RMSNorm/GELU、conv3d（channels-last，padding 分開）、`stream_file_*`（F_NOCACHE）、mmap 零複製 |
| 驅動 transformer 的示例 | `h3_dit.c` | QKV→SDPA→out、int8 路徑、SSD 雙緩衝預取 pthread、帶指紋的 `h3_attention_cache.c` int8 快取 |
| 影片寫出 | `h3_av_writer.m`（HEVC/H.264，BT.709） | 用於從引擎直接寫出 |
| 轉換工具 | `tools/convert_realesrgan.py`（僅 numpy，受限 unpickler）、`h3_gguf.c`/`h3_quant.c` | 方針：轉換**在裝置上用 C 完成**（無法隨包分發 Python） |
| 構建 | `Makefile`（`LIB_C`/`LIB_M`）、`native/H3MacPi/Package.swift`、`package_app.sh`、`BUILD.md`（`make test`，無 fixture 時跳過） | |
| 檔案 | `TECHNICAL(.ja).md`、`GUIDE(.ja).md`、`API(.ja).md`、`THIRD_PARTY_NOTICES.md`、`SPEEDUP_ROADMAP.md`、`docs/`（站點） | 雙語對、標題數匹配、測量狀態機、設定與種子 |

## §4 模型規格（實現所需的一切）

### §4.1 SwiftVR DiT（Wan2.2-TI2V-5B 形狀）[已驗證：diffusers transformer_wan.py、LightX2V swiftvr/model.py、官方 streaming/dit.py]

- 輸入潛變數 z：[48, T, H/16, W/16]（ReAE 輸出，不縮放）。Patch (1,2,2) → token 數 N = T·(H/32)·(W/32)；
  一個 token 是 192 維線性（Conv3d(48→3072, k=s=(1,2,2)) 即 Linear 192→3072）。
- 條件（**全部為常量**）：timestep = 1000.0。
  `temb = Linear(SiLU(Linear(sinusoidal_256(1000))))`，`block_mod = Linear(SiLU(temb))` → 6×3072。
  文字：`prompt_emb[1,512,4096]` → Linear(4096→3072) → GELU(tanh) → Linear(3072→3072) = context[512,3072]。
- Block（30 層，每層帶 `scale_shift_table[1,6,3072]`）：
  1. `shift,scale,gate,c_shift,c_scale,c_gate = scale_shift_table + block_mod`（F32）
  2. `h = LN_noaffine(x)·(1+scale)+shift` → self-attention：q=RMSNorm_h(Wq h)，k=RMSNorm_h(Wk h)，v=Wv h（RMSNorm 是跨頭的單個 3072 寬 norm = “rms_norm_across_heads”），3D RoPE（t:44、h:42、w:42 維，θ=10000，交錯實數格式），MFSWA，Wo → `x += attn·gate`
  3. `h = LN_affine(x)`（norm2，cross_attn_norm=true）→ cross-attention：q=RMSNorm(Wq h)，k=RMSNorm(Wk ctx)，v=Wv ctx（**K、V 為常量 → 預計算**），Wo → `x += attn`
  4. `h = LN_noaffine(x)·(1+c_scale)+c_shift` → FFN Linear(3072→14336) GELU(tanh) Linear(14336→3072) → `x += ff·c_gate`
- 輸出：`LN_noaffine(x)·(1+scale_out)+shift_out`（`scale_shift_table[1,2,3072]+temb`）→ `proj_out` Linear(3072→192) → unpatchify → v [48,T,H/16,W/16]。
- 一步推理：**z_HQ = z_LQ − v**（論文 Eq. 5；LightX2V `latents = model_input - predict(...)`）。無隨機性，無種子（確定性）。
- 輸入預處理：LQ 影片**雙線性縮放到目標尺寸（align_corners=False，無 antialias）** → [0,1] → **右側和底部零填充到 32 的倍數** → ReAE。輸出裁剪到目標尺寸（取偶）。
- MFSWA（潛變數 token 中的視窗 (16,16)，完整時間範圍）：
  - 每軸的視窗起點（LightX2V `axis_window_starts`）：若 `size ≤ window` 則為 `{0}`。否則對 k=0..ceil(size/window)+1 取 `starts = clamp(k·window − shift, 0, size−window)`，去重，
    僅當 `starts[i+1] > starts[i−1] + window` 時保留內部起點。shift = 0（偶數層）/ window/2（奇數層）。
  - 例：1920x1088 → 網格 34x60：不移位 H:{0,16,18} W:{0,16,32,44} → 12 個視窗；移位 H:{0,8,18} W:{0,8,24,40,44} → 15 個視窗。視窗長度 = T·256（T=6 時為 1536）。
  - 歸屬：每個 token 的輸出只取自一個視窗。LightX2V 按順序遍歷視窗並覆蓋 `owner[idx] = window*len+local`（不移位層為降序，移位層為升序）。
    等價於官方實現（`WanShiftWindow2DInferProcessor`，`prefer_front = not do_shift`）。**在校驗框架中確認兩種實現一致 [待定]**。
  - 論文 Table 3（1440p）：full attention PSNR 25.86 / MFSWA 25.58 / masked SWA 25.34。**MFSWA 是推理時近似**，因此在記憶體允許處保留 full attention（稠密 SDPA）作為“高質量”選項。
- RoPE 位置：時間偏移 = `chunk.start // 4`（位置跨分段延續），空間從 0 開始。表按需擴充套件（LightX2V `ROPE_EXTENSION=256`）。

### §4.2 ReAE [已驗證：官方 swiftvr/models/reae.py = LightX2V reae.py]

- 編碼器（輸入 RGB [0,1]，NTCHW）：`pixel_unshuffle(2)`→12 ch；conv3x3(12→64)+ReLU；TPool(64,2)［對 2 個堆疊幀做 1x1 conv］；conv3x3 s2（無 bias）；MemBlock×3；TPool(64,2)；conv s2；MemBlock×3；TPool(64,1)；conv s2；MemBlock×3；conv3x3(64→48)。16x 空間，4x 時間。
  最後一個分段追加其最後一幀的 3 份複製以達到 4k+1（`is_last`）。
- MemBlock(x, past)：`ReLU(conv3(ReLU(conv3(ReLU(conv3(cat_ch[x, past]))))) + skip(x))`，通道匹配時 skip 為恆等。past = **同一塊在上一幀的輸入**（首幀為零；跨分段作為狀態攜帶）。
- 解碼器：Clamp(`tanh(x/3)·3`)；conv(48→512)+ReLU；MemBlock×3(512)；Upsample2x；TGrow(512,1)=1x1 conv；conv(512→256，無 bias)；MemBlock×3(256)；Upsample2x；TGrow(256,2)；conv(256→128)；MemBlock×3(128)；Upsample2x；TGrow(128,2)；conv(128→64)；ReLU；conv(64→12)；`pixel_shuffle(2)`；clamp[0,1]。
  **TGrow(stride 2) = 時間最近鄰 ×2 → Conv3d(C→C, kernel (3,1,1), pad (1,0,0), 無 bias)**（與原版 TAEHV 的 1x1 conv 不同；照搬 `TinyPreviewDecoder` 的 `taeh3` TGrow 會出錯）。
- `frames_to_trim = 3`：第一個分段的前 3 個輸出幀被丟棄。
- 記憶體節省（LightX2V，精確變換）：(a) TGrow 在空間上逐點，因此**在最近鄰空間上取樣之前**執行（1/4 的像素）。
  (b) MemBlock/TPool 之外的一切都與幀無關 → 連續層按 `reae_frame_batch_size` 幀批處理，絕不持有所有幀的中間結果。
  (c) 解碼器在最後一個 TGrow 之後的層（兩個全解析度 conv + pixel shuffle）拆為“輸出層”，按 `output_batch_size` 幀流式處理。
- 分段規則（LightX2V streaming.py）：`clip_len=24`（4 的倍數）；若 frame_count ≤ clip_len+4 則一個分段；
  否則第一個分段為 clip_len+4，之後每段 clip_len，最後一段取剩餘。`latent_count=(frames−1)//4+1`。
  輸出範圍 `[max(0,start−3), start+frames−(last?0:3))`。最後一段缺失的潛變數用上一分段的潛變數前置填充。

### §4.3 FlashVSR-1.1 Tiny（第二階段，要點）[已驗證：diffsynth/pipelines/flashvsr_tiny.py、models/wan_video_dit.py、examples/WanVSR/utils]
- DiT：Wan2.1-1.3B 形狀。輸入是**噪聲**（帶種子）；LQ 透過 `Causal_LQ4x_Proj`（PixelShuffle3d(4,8,8)→CausalConv3d(4,3,3) s(2,1,1)×2→Linear(→1536)×layer_num=1）進入，其輸出在 block 0 之前相加。
  Cross-attention 的 K/V 由固定提示詞預計算（`posi_prompt.pth`、`init_cross_kv`）。timestep 1000，1 步，`x − v`。
- 流式：第一次 6 個潛變數幀，之後每次 2 個；每個塊快取 `kv_ratio=3` 個視窗塊的 K/V。
- 注意力：(2,8,8) 視窗劃分，帶 `local_range` 9/11 的區域性塊 mask，外加**資料相關的 top-k**（`topk_ratio = sparse_ratio·768·1280/(H·W)`，對 Q/K 視窗均值做 softmax）→ 塊稀疏注意力。在 Metal 上可精確實現為“gather 選中的塊 → 稠密 SDPA”，但選擇因視窗和頭而異，gather 量很大 [估算]。
- 解碼器：TCDecoder = TAEHV [512,256,128,128]，每個 ReLU 後接“3x3 恆等初始化 conv”，latent 16+768（LQ 像素 PixelShuffle3d(4,8,8) 拼接）。解碼後做小波／AdaIN 顏色校正。
- 約束：4x，中心裁剪到 128 的倍數，幀數 8n+1。
- **設計含義**：共享引擎分離 (i) Wan 塊（dim/heads/ffn/in_ch 引數化），(ii) TAEHV 家族解碼器（由層列表驅動），(iii) 分段流式器（狀態攜帶），(iv) 注意力後端（稠密／視窗 gather／塊選擇 gather）。

## §5 數學與演算法手段（效果及其依據）

1. **一步代數**：`z_HQ = z_LQ − v_θ(z_LQ, t=1)`。無排程器、無隨機性，每個分段一次 DiT 前向。
2. **摺疊常量條件（提前計算）** [已驗證：條件是常量]：
   - 預計算 30 個塊 × 6 個調製向量，並把 `(1+scale)`、`shift`、`gate` 儲存為 F32 常量（Wan2.2 的時間嵌入 MLP 和文字 MLP 在推理時不再執行）。
   - 預計算每層 cross-attention 的 K、V（已應用 RMSNorm）：30×512×3072×2×2 B ≈ **189 MB BF16**。Cross-attention 只剩下 Q 投影 + 512-key SDPA + Wo（相當於兩個 linear，不到總量的 1/8）。
   - LayerNorm → 調製融合進一個 kernel（沿用現有 `adaln*_bf16` 的風格）。
3. **MFSWA 開銷**（1920x1088，T=6，N=12,240 token，24 頭）[估算：由公式得出]：
   - Full attention：QKᵀ+PV = 2·N²·128·24 MAC ≈ 0.92 TFLOP/層 → 27.6 TFLOP/分段。樸素地物化分數矩陣需要 N²·24·2 B ≈ 7.2 GB。
   - MFSWA：視窗長度 1536，12/15 個視窗 → 0.35/0.43 TFLOP/層 → 約 11.7 TFLOP/分段（**約少 2.4 倍**，記憶體以視窗長度² 為界）。
     gather 會各複製 Q/K/V 1.5–1.9 倍（≤ 3×23,040×3072×2 B ≈ 425 MB）。
   - Linears：QKV+O 4·3072² + FFN 2·3072·14336 + cross Q,O 2·3072² = 144.7 M MAC/token → **3.54 TFLOP/層，106 TFLOP/分段**。注意力約為 linear 的 1/9（用 MFSWA 時）。
     → 速度的主戰場是 **linear（int8 NAX）**；注意力方面，把視窗並行送入 MPSGraph SDPA 的 batch 維就足夠了。
4. **按行 int8 量化（NAX 路徑）**：現有 `h3_gpu_quantize_weight_int8` / `linear_int8_bf16`（啟用在執行中按行量化）。
   形狀約束 in%128、out%128：3072 ✓，14336=112·128 ✓，`proj_out` 的 192 ✗ 和 patch_embed 的 in=192 ✗ → 這兩個保持 BF16（NAX BF16 需要 in%32、out%64，所以 192 ✓）。
   現有測量：DiT 中的 int8 linear 約為 BF16 的 2 倍；ccv int8 注意力每塊 PSNR 52–62 dB。對 SwiftVR，合格線是 **每塊 PSNR ≥ 40 dB，最終 RGB 相對 BF16 ≥ 45 dB** [待定：待測量]。
5. **ReAE 的精確省記憶體變換**：TGrow（逐點）與最近鄰空間上取樣可交換（嚴格精確），與幀無關的層按幀批處理，只攜帶 MemBlock 狀態（每個塊的最後一幀輸入）→ 記憶體與影片長度無關 O(1)。
6. **預處理的數值一致性**：在 GPU 上重新實現雙線性（align_corners=False，無 antialias）。MPSGraph `resize(bilinear, centerResult=YES, alignCorners=NO)` 使用與 OpenCV/TF2 相同的半像素中心 [已驗證：SDK 標頭檔案]，因此是候選；若不匹配，則寫自定義 Metal kernel。右側和底部零填充。
7. **RoPE**：按 (t_off, T, H', W') 以 F32 計算 `freqs_cos/sin` 存入 BF16 表，並以交錯形式應用（相鄰對上的 `x1·cos − x2·sin`、`x1·sin + x2·cos`）。若格式與 H3 的 `rope_text_bf16` 不同，則新 kernel。
8. **零複製與 SSD**：權重快取複用 `h3_gpu_load_bf16`（mmap，M5）/ `stream_file_*`（F_NOCACHE）。int8 常駐約 5 GB，不再重讀（在 §6 決定）。
9. **確定性**：SwiftVR 不使用隨機性，因此相同輸入給出相同輸出（可按 `h3_determinism_tests` 的風格測試）。

## §6 引擎設計（C / Metal / NAX / ANE）

### §6.0 設計所依賴的現有引擎事實 [已驗證：檔案:行]

| 事實 | 位置 |
|---|---|
| 每個 `h3_gpu_create` 都有自己的 `MTLCommandQueue` 和 MPSGraph 快取 → **兩個上下文可以在兩個執行緒上執行** | `h3_gpu.m:344-357` |
| kernel 必須列入 `names` 陣列（TensorOps 的在 `tensorOpsEnabled` 分支內） | `h3_gpu.m:437-512` |
| **`h3_gpu_linear_bf16` 只在 `tensorOpsMode==1` 或 H3 形狀（7168/5376/21504）時走 NAX 路徑** → 3072/9216/14336 會靜默落到 MPSGraph。需要新的 setter | `h3_gpu.m:408-413, 3146-3160` |
| NAX BF16 linear：無 bias，rows≥128，in%32，out%64，權重 `[out,in]` | `h3_gpu.m:3161-3163`、`h3_shaders.metal:1165-1195` |
| int8 linear：rows≥128，in%128，out%128，按行 F32 scale，按行動態啟用量化（行補齊到 128），BF16 輸出，無 bias。K 迴圈用 `multiply_accumulate` 累加 128 寬瓦片 | `h3_gpu.m:3643-3706`、`h3_shaders.metal:2597-2650` |
| MPSGraph SDPA 圖有 `batch` 維，但 BF16 封裝固定 batch=1 且要求 q/k/v 元素數相等 | `h3_gpu.m:1623-1700, 1704-1718, 1770-1776` |
| `h3_gpu_layer_norm_bf16` 以 F32 計算 `fma(norm, weight, bias)` → **與 weight=(1+scale)、bias=shift 的調製 LayerNorm 相同** | `h3_shaders.metal:3159-3203` |
| `h3_gelu_bf16` 有 tanh 近似標誌（無 bias） | `h3_shaders.metal:3219-3243` |
| 現有 RoPE 是半分割（d 與 d+half 配對）；Wan 是交錯（2i, 2i+1）→ **新 kernel** | `h3_shaders.metal:3769-3836` |
| 現有 `mlp_*` 是 SwiGLU 專用 → 不能用於 GELU FFN | `h3_gpu.m:3297-3435` |
| conv3d 是 F32、channels-last、padding 分開、MPSGraph | `h3_gpu.m:2380-2480` |
| `h3_gpu_dequantize` 把原始 F32/F16/BF16/GGUF 位元組展開為 BF16/F32（構建器使用） | `h3_gpu.h:169-173` |
| 指紋 = 對分片名稱、大小和 mtime 的 FNV-1a，32 B | `h3_weights.c h3_weight_store_fingerprint` |
| 注意力快取：64 B 頭 `H3AC` v3，`.partial` → rename，失敗時 unlink | `h3_attention_cache.c:7-23, 54-64, 135-220` |
| `h3_av_reader` 只解碼整段影片（無增量讀取器）→ 讀取使用 Swift 的 AVAssetReader | `h3_av_reader.h` |
| 生成中放大的守衛缺失（反向有）→ VSR 也守衛 `isGenerating` | `GenerationViewModel.swift:785`、`VideoUpscale.swift:546,600,745` |

### §6.1 檔案佈局

引擎（加入 `Makefile` 的 `LIB_C`/`LIB_M`）：

| 檔案 | 角色 |
|---|---|
| `h3_vsr.h` | 公開 C API（§6.2）。在 `h3.h` 末尾 `#include "h3_vsr.h"`（CH3 模組是到 `h3.h` 的單個符號連結，所以其他不變） |
| `h3_vsr.c` | 與模型無關的驅動：`h3_vsr`（權重，DiT 和 ReAE 的兩個 `h3_gpu` 上下文）、`h3_vsr_session`（分段計劃、攜帶狀態、滯後一分段的流水線、進度／取消）、requirements、`h3_vsr_model_ops` vtable |
| `h3_vsr_chunk.c` | 分段協議（28 / 24 / 4b+1 填充 / trim 3 / overlap）。純 C，單元測試 |
| `h3_vsr_window.c` | MFSWA 幾何（軸起點、視窗列表、gather 索引 `[Nw][Lw]`、歸屬對映、**僅歸屬查詢類**）、RoPE 表（用 double 計算）、patchify 索引。純 C，單元測試 |
| `h3_vsr_wan.c` | Wan 塊執行器（`h3_vsr_wan_config` 引數化 dim/heads/ffn/text 長度）。SwiftVR=MFSWA，FlashVSR=LCSA（第二階段）透過相同的 gather/scatter kernel |
| `h3_vsr_reae.c` | TAEHV 家族 CNN 直譯器（表驅動層列表：CONV3x3、CONV3x3_S2、MEMBLOCK、TPOOL、TGROW、UP2_FOLDED_CONV、CLAMP、RELU、PIXEL_(UN)SHUFFLE）、MemBlock/TPool 狀態攜帶、按幀批處理。ReAE 編碼／解碼和（第二階段）TCDecoder / LQ_proj_in 的表 |
| `h3_vsr_weights.c` | 裝置端快取構建器（`.h3vc`）、載入器、指紋、常量預計算 |
| `h3_vsr_swiftvr.c` / `h3_vsr_flashvsr.c` | 按模型（檔名、config.json、權重名對映、前／後處理、FlashVSR 顏色校正） |
| `h3_gpu.m/.h` 新增 | `h3_gpu_set_nax_generic`、`h3_gpu_sdpa_batched_bf16`、`h3_gpu_conv2d_bf16_mps`（M4）、新 kernel 的分發 |
| `h3_shaders.metal` 新增 | §6.5 的 `h3_vsr_*` kernel（NAX 的在 tensorOps 分支內註冊） |
| `tests/test_vsr.c`（始終）、`tests/test_real_vsr.c`（需要權重和 fixture，跳過守衛）、`tests/bench_vsr.c` | §9。Makefile 目標 `h3_vsr_tests`、`h3_real_vsr_test`、`h3_vsr_bench`，以現有 `@if test -f` 跳過模式加入 `test:` |
| `tools/dump_swiftvr_fixture.py` | 僅開發用的 fixture 匯出器（torch + 官方倉庫） |

Swift：

| 檔案 | 變更 |
|---|---|
| `Sources/H3Engine/H3VSR.swift`（新） | `H3VideoSuperResolver`：open/close、`requirements`、`processChunk`、`buildCache`（`H3Engine.swift:710-745` 處 `buildAttentionCache` 橋的副本），複用 `CancelFlag` |
| `VideoUpscale.swift` | 在 `FrameScaler` 旁加入 `private protocol ChunkedFrameScaler`。`PerFrameChunkAdapter`（以分段大小 1 包裝現有縮放器）和 `VSRChunkScaler`。`upscale()` 變成 3 階段流水線（§6.6），**所有方法都經過**（現有的透過介面卡，輸出逐位元組相同）。`VideoUpscaler` 增加 `.swiftVR`（第二階段 `.flashVSRTiny`）。`UpscaleFactor.fits` 增加來自 `h3_vsr_requirements` 的像素預算 |
| `UpscaleSheet.swift` | 預計時間（`estimated_seconds_per_chunk × chunks`）、“研究／非商業”徽章、權重或快取缺失時的“準備模型”按鈕 |
| `ModelManagerView.swift` / `ModelLibrary.swift` / `ModelDownloader.swift` | 新的“放大模型”區：從 HF 下載（`ModelDownloader`，可續傳）、許可證接受（日期存入 `ModelLibrary`）、快取構建進度、精度選擇（M5 = int8 預設／其他 = BF16） |
| `GenerationViewModel+API.swift:68-107` | 僅在可用且已接受時接受 `"upscaler":"swiftVR"`；生成中返回 409 |
| `GenerationViewModel.swift` | VSR 方法也守衛 `isGenerating` |
| `Packaging/{en,ja}.lproj/Localizable.strings` | 新字串（`check_localizations.sh`） |
| `THIRD_PARTY_NOTICES.md`、`.gitignore`（`*.h3vc`） | SwiftVR（程式碼 Apache-2.0／權重 Research License，不隨包分發）、TAEHV MIT、FlashVSR Apache-2.0 |

### §6.2 公開 C API（`h3_vsr.h`）

```c
typedef struct h3_vsr h3_vsr;                  /* loaded model; reused across videos */
typedef struct h3_vsr_session h3_vsr_session;  /* one video: carries causal state */

typedef enum { H3_VSR_SWIFTVR = 1, H3_VSR_FLASHVSR_TINY = 2 } h3_vsr_kind;
typedef enum { H3_VSR_PRECISION_AUTO = 0, H3_VSR_PRECISION_BF16 = 1, H3_VSR_PRECISION_INT8 = 2 } h3_vsr_precision;
typedef enum { H3_VSR_BGRA8 = 0, H3_VSR_RGB24 = 1 } h3_vsr_pixel_format;

typedef struct {
    h3_vsr_kind kind; char name[64];
    int fixed_factor_x100;            /* 0 = any output size (SwiftVR), 400 = 4x only (FlashVSR) */
    int output_multiple;              /* 32 (SwiftVR: internal pad+crop), 128 (FlashVSR: crop) */
    int min_output_side, max_output_side;
    int first_chunk_frames, chunk_frames;   /* 28, 24 */
    uint64_t weight_bytes_bf16, weight_bytes_int8;
    int int8_supported;               /* h3_gpu_is_m5() */
    char license_id[64];              /* "see H3VSR_PROVENANCE.json": the app records the fetched revision and its declared license */
} h3_vsr_info;
int  h3_vsr_inspect_dir(const char *model_dir, h3_vsr_info *info, char *error, size_t error_size);

/* weight cache */
int  h3_vsr_cache_path(const char *model_dir, h3_vsr_precision p, char *path, size_t size);
int  h3_vsr_cache_matches(const char *cache_path, const char *model_dir);  /* header + fingerprint only */
int  h3_vsr_build_cache(const char *model_dir, const char *cache_path, h3_vsr_precision p,
                        const char *shader_source_path, h3_progress_callback on_progress,
                        void *opaque, char *error, size_t error_size);     /* phase "vsr cache", n/30 */

typedef struct {
    h3_vsr_precision precision;   /* AUTO: INT8 on tensor hardware, BF16 elsewhere */
    const char *cache_path;       /* required; raw F32 safetensors are never run directly */
    const char *shader_source_path;
    int dit_overlap;              /* latents prepended from the previous chunk; 0 = the official restore_video */
    int reae_frame_batch;         /* 0 = auto from memory */
    int reae_separate_queue;      /* 1: ReAE on a second h3_gpu + thread (default 1) */
    int keep_fc2_bf16;            /* quality fallback if int8 FC2 fails parity */
} h3_vsr_open_params;
h3_vsr *h3_vsr_open(const char *model_dir, const h3_vsr_open_params *params,
                    h3_progress_callback on_progress, void *opaque, char *error, size_t error_size);
void    h3_vsr_close(h3_vsr *vsr);

typedef struct {
    int supported; char reason[256];
    uint64_t gpu_bytes, host_bytes;
    double estimated_seconds_per_chunk;   /* bench calibration scaled by token count */
    int tokens_per_chunk, windows_even, windows_odd;
} h3_vsr_requirements;
int h3_vsr_check_requirements(const h3_vsr *vsr, int in_w, int in_h, int out_w, int out_h, h3_vsr_requirements *out);

h3_vsr_session *h3_vsr_session_open(h3_vsr *vsr, int in_w, int in_h, int out_w, int out_h,
                                    int total_frames /* 0 = unknown */, char *error, size_t error_size);
int  h3_vsr_session_next_chunk_frames(const h3_vsr_session *s);   /* 28, then 24 */

typedef struct { const uint8_t *pixels; int width, height, stride_bytes; h3_vsr_pixel_format format; } h3_vsr_image;
typedef struct { uint8_t *pixels; int width, height, stride_bytes; h3_vsr_pixel_format format; } h3_vsr_image_out;

/* Feeds one input chunk and writes 0..N finished output frames (in order, one-chunk lag;
 * is_last flushes everything so total out == total in). Progress phases: "vsr encode",
 * "vsr dit" (block/30), "vsr decode". A non-zero callback return or *cancel stops at the next
 * block/phase boundary (error "vsr cancelled"). */
int  h3_vsr_session_process(h3_vsr_session *s, const h3_vsr_image *in, int in_frames, int is_last,
                            h3_vsr_image_out *out, int out_capacity, int *out_frames,
                            h3_progress_callback on_progress, void *opaque,
                            const volatile int *cancel_requested, char *error, size_t error_size);
int  h3_vsr_session_pending_frames(const h3_vsr_session *s);
void h3_vsr_session_close(h3_vsr_session *s);
int  h3_vsr_get_stats(const h3_vsr *vsr, double *dit_seconds, double *reae_seconds, uint64_t *peak_live_bytes);
```

輸出計數規則（SwiftVR）：第 1 次呼叫（輸入 28 幀）→ 輸出 0；第 2 次呼叫（輸入 24）→ 分段 1 的 25 幀；之後每次 24；`is_last` → 上一分段的剩餘部分加最後一個分段（內部填充到 4b+1，3 份編碼器複製，解碼 4b+4，裁剪到真實數量）。

### §6.3 權重流水線（裝置端轉換與快取）

- 輸入：`reae.safetensors`（**F32，128 個張量** [已驗證：頭部]）、`prompt_embedding.safetensors`（`prompt_emb` **BF16 [1,512,4096]** [已驗證]）、`transformer/diffusion_pytorch_model.safetensors`（**F32，825 個張量，每個 linear 都有 bias，存在 `attn1/attn2.norm_q/norm_k.weight [3072]`** [已驗證：頭部]）、`transformer/config.json`。
- `h3_vsr_build_cache` 的形狀與 `h3_build_attention_cache` 相同（自己的 `h3_gpu`、`h3_weight_store`、按塊進度、`.partial`→rename、失敗時 unlink）。每個張量：`stream_file_i8`（原始 F32 配 F_NOCACHE）→ `h3_gpu_dequantize(F32→BF16)`（Q、K、V 讀入連續行範圍並融合為 `[9216,3072]`）→ int8 時 `quantize_weight_int8` → 讀回並 `fwrite`。讀 20 GB 佔主導 → **1–2 分鐘 [估算]**，峰值 RSS 幾百 MB。
- 每個張量的精度：

| 張量 | 儲存為 | 原因 |
|---|---|---|
| `attn1.to_{q,k,v}` 融合 `[9216,3072]`、`attn1.to_out.0`、`attn2.to_q`、`attn2.to_out.0`、`ffn.net.0.proj [14336,3072]`、`ffn.net.2 [3072,14336]` | int8 按行 + F32 scale（M5）／BF16（M4、質量模式） | 3072=24·128、9216=72·128、14336=112·128 滿足 int8 約束 |
| 所有 linear bias | F32 | 在 F32 epilogue 中相加 |
| `attn1/attn2.norm_q/norm_k.weight` | F32 | 跨頭 RMSNorm |
| `norm2.weight/bias` | F32（+BF16 副本） | cross-attention 前的 affine LN |
| `blocks.b.mod` = `scale_shift_table[6,3072] + time_proj` [6,D]（原始 shift、scale、gate、c_shift、c_scale、c_gate；`(1+scale)` 在載入時構成） | F32 | t=1000 固定 |
| `attn2.to_k/to_v` 不儲存；改為 **`K2_b = RMSNorm_k(ctx·Wk+bk)`、`V2_b = ctx·Wv+bv` `[512,3072]`** | BF16 | 固定提示詞。每層 6.3 MB，共 189 MB |
| `patch_embedding [3072,48,1,2,2]` → `[3072,192]` + bias | BF16 + F32 | |
| `norm_out` 調製（`scale_shift_table[2,3072]+temb`） | F32 | |
| `proj_out [192,3072]` + bias | BF16 + F32（bias 折入 unpatchify） | |
| 條件嵌入器（time 256→3072→3072，time_proj 3072→18432，text 4096→3072→3072） | **不儲存**；構建時在 CPU 上用 double/F32 求值一次 | 其輸出即上述常量 |
| ReAE 40.95M | **不在快取中**：載入時從 `reae.safetensors`（F32，164 MB）讀取並轉換為所需精度；頭部只記錄其指紋 | 小到可以跳過轉換；F32 質量模式仍可能 |

- 常量求值（CPU，構建時）：`temb = L2(SiLU(L1(sinusoidal_256(1000.0))))`（diffusers `get_timestep_embedding(flip_sin_to_cos=True, downscale_freq_shift=0)`），`time_proj = L(SiLU(temb))`→6×3072，`mod_b = scale_shift_table_b + time_proj`，`ctx = L(GELU_tanh(L(prompt_emb)))`，`K2_b/V2_b`。**在校驗框架中匹配 block 0 來確定 attn2 是否應用 norm_q/norm_k。**
- 快取格式 `swiftvr-dit-{int8|bf16}.h3vc`（在模型目錄旁，像 `.h3ac` 一樣被 gitignore）：128 B 頭 `{magic "H3VC", version, model_kind, precision, blocks, dim, ffn, heads, head_dim, text_tokens, patch_in, latent_channels, fingerprint[32] (transformer/), reae_fingerprint[32] (reae+prompt), table_offset, table_count}`，名稱表 `{name[96], dtype, rows, cols, offset, bytes}`（64 B 對齊，使 `stream_file_*` 可直接 pread），然後按塊順序的負載。名稱表讓同一格式容納兩個模型。
- 大小：每塊 144.7M 引數 → int8 ≈ 30×(144.7+0.13+6.3+0.3) MB ≈ **4.55 GB**，BF16 ≈ **8.9 GB**，ReAE 82 MB。成功構建後可刪除 20.2 GB 下載（“刪除原始檔案”，預設：保留）。
- 常駐與 SSD：**在所有目標上預設常駐**。M5 int8：4.6 GB + DiT 啟用 ≈1.8 GB + ReAE ≈2 GB + host 0.6 GB + MPS scratch ≈1 GB ≈ **10 GB**。M4 BF16 ≈ **14.3 GB**。SSD 雙槽（`h3_dit.c:894-980`）是之後為 16 GB 機器增加的（API 留有空間）。用 pread 讀 4.6 GB ≈ 2–3 s。

### §6.4 每分段計算（960×544 → 1920×1088，24 幀，T=6）[估算：由公式得出]

- 幾何：輸出 1920×1088（32 的倍數，無填充）→ 潛變數 120×68×48 → token 網格 W=60、H=34 → 每個潛變數幀 2040 → **N = 12,240**（第一個分段 T=7 → 14,280）。
- 視窗：H=34 偶數層 `{0,16,18}`，奇數層 `{0,8,18}`；W=60 偶數層 `{0,16,32,44}`，奇數層 `{0,8,24,40,44}` → **Nw = 12 / 15，Lw = 1536**。gather 行數 18,432（1.51N）/ 23,040（1.88N）。歸屬寬度：偶數層 h 16/16/2，w 16/16/16/12；奇數層 h 8/10/16，w 8/16/16/4/16。
- 每塊 FLOPs：QKV 0.693 T，out 0.231 T，attn2 q 0.231 T，attn2 out 0.231 T，FFN 2.156 T → **linear 3.54 TFLOP**。Self-attention：完整視窗 0.348/0.435 T，**僅歸屬查詢（精確）0.231 T**，稠密則為 1.84 T。Cross-attention 0.077 T。Gather/scatter ≈0.65 GB，逐元素 ≈0.8 GB。塊 ≈3.85 TFLOP，**分段 ≈116 TFLOP**（與 H100 的 328 ms ⇔ 353 TFLOP/s 一致）。
- ReAE 每分段：編碼器 ≈1.9 T，解碼器樸素 15.0 T → **上取樣摺疊後 12.4 T**。總計 ≈**14.5 TFLOP**（DiT 的 12.5%）。
- 時間（假設：NAX BF16 實測 14 TFLOP/s，int8 ≈ 2× [需 benchmark]，MPSGraph SDPA 11 TFLOP/s，NAX tapconv ≈10 TFLOP/s，M4 Pro MPSGraph ≈6 TFLOP/s 且 F16 conv ≈5 TFLOP/s **[未測量]**）：

| | 塊 | DiT×30 | ReAE | **中間分段** | 5 s / 124 幀（6 個分段：28+4×24+1） | 60 s / 1440 幀（60 個分段） |
|---|---|---|---|---|---|---|
| M5 int8 | 127 lin + 21 attn + 7 cross + 10 ≈ 165 ms | 5.0 s | 1.45 s | **≈6.5 s** | ≈34 s | ≈6.5 min |
| M5 BF16 | ≈291 ms | 8.7 s | 1.45 s | ≈10.2 s | ≈53 s | ≈10 min |
| M4 Pro BF16 | ≈670 ms | 20 s | 2.9 s | ≈23 s | ≈2 min | ≈23 min |
| M4 基礎款 BF16 | ≈1.1 s | 34 s | 4.8 s | ≈39 s | ≈3.3 min | ≈40 min |

- 峰值記憶體：權重 4.6/8.9 GB，DiT 啟用 ≈1.8 GB（hidden 75 MB，qkv 226 MB，gather 3×142 MB，FFN 中間 351 MB，int8 scratch 176 MB），ReAE ≈1.5–2 GB，host 0.6 GB，MPS scratch ≈1 GB → **≈10 GB（int8）/ ≈14.3 GB（BF16）**。`h3_vsr_requirements` 的係數：每 token ≈150 KB + 每輸出像素 ≈1 KB + 權重（由 `h3_gpu_stats.peak_live_bytes` 校準）。在 24 GB 機器上拒絕超過 ≈4.5 M 像素的輸出（UI 把倍率置灰）。

### §6.5 kernel 計劃

**原樣複用**：`h3_gpu_linear_int8_bf16`（塊的 5 個 linear）、`h3_gpu_linear_bf16`（BF16 路徑；patch_embed 192→3072 有 bias 且 in<256，因此走 16×16 瓦片 kernel，14 GFLOP，可接受；`proj_out` 走 NAX）、`h3_gpu_quantize_weight_int8`、`h3_gpu_layer_norm_bf16`（norm1/norm3 用 weight=(1+scale)、bias=shift；norm2 為 affine）、`h3_gpu_copy_bf16`（MemBlock 狀態）、`h3_gpu_dequantize`、`stream_file_*`、`h3_weight_store_*`、`begin/continue/submit`、`h3_gpu_stats`。

**小幅泛化**：
- `void h3_gpu_set_nax_generic(h3_gpu*, int on)` —— 對任何滿足 in%32/out%64/rows≥128/無 bias 的形狀令 `naxShape` 為真（`h3_gpu.m:3151`）。
- `int h3_gpu_sdpa_batched_bf16(gpu, out, q, k, v, batch, q_len, kv_len, heads, head_dim, scale)` —— 在現有 `h3_gpu_sdpa_graph` 中加入 `kv_sequence`（K/V 佔位符 `[batch, kv_len, heads, head_dim]`，kv_len 進入快取鍵）。由 MFSWA（batch=Nw 或歸屬類）、cross-attention（batch 1，kv 512）和 FlashVSR 的 top-k gather 共享。
- `h3_gpu_conv2d_bf16_mps(...)` NHWC MPSGraph conv，顯式 padding（M4 路徑）。若 MPSGraph 拒絕 BF16 卷積，在圖內轉換為 F16（在 `h3_gpu_create` 中探測一次）。

**新 kernel**（全部為 `h3_vsr_*`，F32 數學，BF16 儲存；每個都在 `tests/test_vsr.c` 中有 CPU double 參考）：
1. `h3_vsr_bilinear_up_to_unshuffled_bf16`（BGRA8 → 雙線性 `src=(dst+0.5)·scale−0.5` 鉗制，無 antialias → /255 → 右側／底部零填充到 32 的倍數 → pixel_unshuffle(2) 通道順序 (c,ph,pw) → `[T, Hp/2, Wp/2, 12]`）。MPSGraph `resize(bilinear, centerResult=YES, alignCorners=NO)` 使用與 OpenCV/TF2 相同的半像素中心 [已驗證：SDK 標頭檔案]，是一個替代方案，但把整個預處理融合進一個 kernel 更快。
2. `h3_vsr_shuffle_to_pixels`（clamp[0,1] → ×255 → 截斷（參考）或舍入（選項）→ BGRA8/RGB24，裁剪）。
3. **`h3_vsr_tapconv_bf16_nax`（M5）—— 通用的 tap 累加 matmul2d kernel**：`out[rows,Cout] = epi(Σ_tap X[row+off_tap,:]·W_tapᵀ (+ Σ Past[...]·W2_tapᵀ) + bias)`，引數 `{rows, Cin, Cout, taps, offsets[16], relu, residual_ptr, k_split}`。與 `h3_linear_int8_nax_r128`（`h3_shaders.metal:2597-2650`）相同的 `multiply_accumulate`，但作用於 bfloat。輸入位於零填充的 channels-last `[(T), H+2, W+2, C]` 佈局（一個 tap = 一個常量行偏移）。用途：3×3 conv（9 個 tap）、MemBlock 的第一個 conv 而無需物化 `cat[x,past]`（K 拆分：對 x 的 9 個 tap 用 `W[:, :C]`，對 past 的 9 個 tap 用 `W[:, C:]`）、1×1、TPool（幀對上的 2 個 tap，權重 `[C,2C]` 拆分）、TGrow conv3d(3,1,1)（±1 幀處的 3 個 tap）、stride-2 3×3 作為 space-to-depth(2) + 2×2 tap（K=16C，+0.2 T/分段）、**Upsample2×→conv3×3 摺疊**（4 個相位 kernel = 2×2 tap，帶 `4·Cout` 輸出 + depth-to-space；精確，因為最近鄰上取樣可交換；相位權重是載入時以 F32 形成的 tap 和）。通道補齊 Cin 12→32，Cout 12/48→64。
4. `h3_vsr_s2d_bf16`/`h3_vsr_d2s_bf16`、`h3_vsr_clamp_tanh_bf16`、`h3_vsr_pad_copy_bf16`。
5. `h3_vsr_patchify_bf16`（`[T,68,120,48] → [N,192]`，順序 (c,ph,pw)）、`h3_vsr_unpatchify_sub_f32`（`z_hq = z_lq − (v + b_proj_out)` 到 F32 潛變數）。
6. `h3_vsr_qk_rms_inverse_bf16`（`qkv [N,9216]`，bq、bk → `inv[N,2]`）和 `h3_vsr_window_gather_qkv_bf16`（融合 bias + 跨頭 RMSNorm + **交錯 RoPE**（22 個 t 對、21 個 h、21 個 w）+ gather → `Qg[rows_q,24,128]`、`Kg/Vg[rows_kv,24,128]`）。
7. `h3_vsr_window_scatter_bf16`（`Og[rows,3072]` → `O[N,3072]`，歸屬／置換）。
8. `h3_vsr_bias_gate_add_bf16`（`x += (y+b)⊙g`，g 為 NULL 表示 1）、`h3_vsr_gelu_bias_bf16`、`h3_vsr_bias_rms_bf16`（attn2 q）。
9. 第二階段融合：`h3_vsr_gelu_bias_quantize_int8`、`h3_vsr_layer_norm_mod_quantize_int8`（各節省一次 351 MB / 75 MB 的讀寫）。

**精確演算法手段——僅歸屬查詢**：每個輸出 token 只從一個視窗讀取，因此非歸屬位置上的查詢會被丟棄。每視窗只 gather 歸屬的查詢行（K/V 仍為完整視窗）使 Σowned = N，兩種奇偶性的注意力 FLOPs 均為 0.231 T/塊（相對完整視窗 −33%/−47%），且輸出已經連續（scatter 變成置換）。視窗按歸屬行數分組（偶數層 4 類 {1536,1152,192,144}，奇數層 7 類），每類一次 `h3_gpu_sdpa_batched_bf16` 呼叫。**先做完整視窗版本以保證一致性，再做僅歸屬版本。**

**RoPE 偏移手段**：當 `dit_overlap=0` 時，self-attention 侷限於分段內，RoPE 只依賴相對位置，因此時間偏移抵消 → 每個分段 `t_off=0`（每個形狀類一張 6.3 MB 表）。長影片的 `rope_max_seq_len=1024` 顧慮也隨之消失。在校驗框架中驗證 t_off 0 與 6 的 block 0 一致到 ≥60 dB。

**每塊運算元序列（SwiftVR）**：LN(norm1-mod) → int8 QKV → rms_inverse → gather(bias, norm, RoPE) → 批次 SDPA → scatter → int8 out → bias_gate_add(gate_msa) → LN(norm2 affine) → int8 q2 → bias_rms → cross SDPA(K2,V2) → int8 out2 → bias_gate_add(gate NULL) → LN(norm3-mod) → int8 fc1 → gelu_bias → int8 fc2 → bias_gate_add(c_gate)。最後：LN(norm_out-mod) → NAX BF16 proj_out → unpatchify_sub。每隔幾個塊 `h3_gpu_continue`，塊間檢查取消。

### §6.6 流水線與取消

Swift（`VideoUpscale.upscale` 變成 3 個階段；現有方法經 `PerFrameChunkAdapter`（分段 1）走同一路徑）：
1. **讀取器**（`h3c.vsr.read`）：AVAssetReader BGRA8 幀，按 `h3_vsr_session_next_chunk_frames` 分組並附帶 PTS，放入深度 2 的有界佇列。
2. **引擎**（`h3c.vsr.engine`，序列）：鎖定輸入 `CVPixelBuffer` 並呼叫 `h3_vsr_session_process`；輸出是介面卡池中的 `CVPixelBuffer`。輸出 + PTS 按 FIFO（與輸入 1:1）進入寫出佇列。
3. **寫出器**：現有 `pump(videoInput)` 取出完成的幀並追加。音訊泵、暫存、替換、後設資料和變換不變。

引擎內部，執行緒 A 擁有 DiT 的 `h3_gpu`，執行緒 B 擁有 ReAE 的（`reae_separate_queue`）。`process(k)`：B 編碼 k → A 執行 DiT k，同時 B 解碼 k−1 → 返回分段 k−1 的幀（滯後一分段，`is_last` 沖刷）。MemBlock/TPool 狀態在 B 上，因此因果性自然保持。**誠實的預期**：GPU 是單一共享資源，因此跑兩個佇列隱藏的是 CPU 側編碼／上傳延遲，並讓 ReAE 的小 kernel 填補 DiT 的空泡（ReAE 時間的 10–30% [估算]）；每分段的下限是 GPU 時間之和。
取消：`cancel_requested` 在 DiT 塊和階段之間檢查（`h3_dit.c` 的 `stop_if_cancelled` 風格），兩個執行緒讀同一標誌，`process` 返回 0 並附“vsr cancelled”。Swift 停止寫出器並刪除暫存檔案（同今天）。進度 = (frames_done + chunk_frames·block/30)/expected。

### §6.7 Neural Engine（Core ML）上的 ReAE —— go/no-go 規則

- 預期效果：把 ReAE 的 GPU 時間（M5 int8 下每分段 6.5 s 中的 ≈1.45 s ⇒ 最多 −22%，M4 Pro 上 −13%）移到 ANE，與 DiT 並行。
- 機制（若 GO）：權重不能重新分發，因此按解析度類釋出一個**無權重 `.mlpackage` 模板**（開發時用 coremltools 從 Apache-2.0 架構構建，權重以 `BLOBFILE` 引用），在裝置上從 `reae.safetensors` 寫出 `weights/weight.bin`（coremltools `blob_writer` 格式），並用 `MLModel.compileModel(at:)` 編譯 [已驗證：SDK]。MemBlock/TPool 狀態作為模型輸入／輸出（或 `MLState` [已驗證：macOS 15 SDK]），F16，靜態形狀。
- 決策（承諾前測量）：在開發機上用 coremltools 構建一個 stage-3 MemBlock（480×272×128，12 幀，F16）並在 M5 上測量。**GO 當且僅當**外推的完整 ReAE ANE 每分段耗時 ≤ 0.8 × DiT 時間（完全隱藏）**且**其輸出相對 F32 的 PSNR ≥ 45 dB **且**輸入／輸出複製不超過其執行時的 20%。
- v1 預設：**NO-GO**（以 GPU NAX tapconv（M5）／MPSGraph（M4）釋出；ANE 是 P7 實驗）。

## §7 應用整合

- 給 `VideoUpscaler` 加入 **`.swiftVR`**（顯示名建議：“AI 超解析度（SwiftVR，非商業）”）。`isAvailable` = 轉換後的快取存在 ∧ Metal 可用。
  為 FlashVSR Tiny 保留 `.flashVSRTiny`（第二階段）。
- **新協議 `ChunkedFrameScaler`**（與 `FrameScaler` 並列，§6.1/§6.6）：`func chunkFrames() -> Int`、
  `func process(_ frames: [CVPixelBuffer], isLast: Bool, into pool: CVPixelBufferPool) throws -> [CVPixelBuffer]`。
  現有四種方法經 `PerFrameChunkAdapter`（分段 1）走同一 3 階段流水線，輸出保持逐位元組相同。
  輸出按 PTS 順序，每個輸入一個輸出（滯後一分段，由 `isLast` 沖刷）。進度來自引擎回撥的每塊報告；在塊邊界加 `cancel_requested` 處取消。
- 倍率：保留當前 1.5/2/3/4 約定。SwiftVR 在任何倍率下都能工作，因為它在復原前把輸入雙線性縮放到目標尺寸，但**首個版本只推薦 2x**（4x 及以上先測量時間和質量；給 `UpscaleSheet` 增加禁用不支援倍率的方式）。
- 權重獲取 UI：Enlarge 面板中的 SwiftVR 行獲得“下載模型（約 20.2 GB → 轉換後約 5.3 GB [int8] / 10.3 GB [BF16]）”按鈕，
  以及 `ModelLicenseNotice` 風格的宣告（Research License、非商業、HF 連結）。透過 `ModelDownloader` 下載（可續傳）。
  轉換在引擎的 C 程式碼中逐張量執行（峰值 RSS < 2 GiB [目標]）；F32 原始檔案之後刪除（若設定要求則保留）。位置 `~/Library/Application Support/H3MacPi/Upscalers/SwiftVR/`。
- 記錄：`upscaler="swiftVR"`、`upscaledSize`、新的 `upscalerModelVersion`（快取指紋）。
- API：把 `swiftVR` 加入 `upscaler`（更新 `API(.ja).md`）。未下載時返回 400 並附原因。
- 檔案：`GUIDE(.ja).md` 中“事後放大”一項、`TECHNICAL(.ja).md` 中“AI 超解析度”一節、`THIRD_PARTY_NOTICES.md` 中的 SwiftVR（Apache-2.0 程式碼的署名；權重不隨包分發，因此許可證在下載時顯示）、站點 `guide.html` 表格中的一行、更新 `website-facts.md`。
- 放大副本的續作保持可用（只是記錄的 `upscaler` 字串多一個值）。

## §8 實現階段與驗收標準

| 階段 | 內容 | 完成條件（測量並記錄） |
|---|---|---|
| P0 檔案 | 把本方案作為 `UPSCALE_PLAN(.ja).md` 加入（分支 `upscale-plan`） | 已合併 |
| P1 參考資料 | 在臨時 venv 中於 CPU/MPS 上用小輸入（8 幀 256x256 → 512x512）執行官方 SwiftVR，並把 §9 的檢查點和常量匯出為 safetensors（`tools/dump_swiftvr_fixture.py`；Python 僅開發用）。同一指令碼還寫出視窗起點和歸屬規則 | dump 集與 README |
| P2 權重轉換 | `h3_vsr_weights.c` + CLI `build_vsr_cache`：F32 safetensors → `.h3vc`（BF16 / int8 按行、F32 常量、cross K/V、融合 QKV、指紋）。`h3_gpu_set_nax_generic` 也在此 | 記錄轉換時間與大小，重新載入匹配，`test_vsr` 的 host 部分 |
| P3 ReAE | `h3_vsr_reae.c` + tapconv NAX kernel + MPSGraph 路徑（狀態攜帶、按幀批處理、TGrow 提前、上取樣摺疊） | ReAE 潛變數相對參考 ≥ 40 dB（BF16），解碼 RGB ≥ 38 dB；兩條路徑一致 |
| P4 DiT | `h3_vsr_wan.c` + `h3_vsr_window.c`：完整視窗 MFSWA → 僅歸屬，BF16 → int8，常量條件，cross-attention，RoPE（驗證 t_off=0） | block 0 ≥ 40 dB，最終潛變數 ≥ 36/33 dB，RGB ≥ 38/35 dB（BF16/int8）；記錄與稠密注意力的差異。真實權重（附錄 A.1）：v 相對官方 float32 執行 60.0 dB bf16 / 51.3 dB int8（MFSWA），60.4 / 51.7 dB 稠密 |
| P5 流式器 | `h3_vsr_chunk.c`/`h3_vsr.c`：分段、狀態、最後分段前置填充、預處理與裁剪、兩個上下文並行、取消 | 124 幀端到端相對參考的完整輸出 ≥ 35 dB；M5/M4 上的時間與峰值記憶體表（`bench_vsr`）。真實權重：57 幀 384x272 -> 768x544 的 8 位輸出與官方執行一致於 51.2 dB bf16 / 49.3 dB int8，計數匹配 |
| P5.5 質量評估 | §9.5：評估集、SeedVR2 參考輸出（≥64 GB Mac 或雲）、指標指令碼、為本實現的每個變體填表、盲測 A/B | 記錄相對 SeedVR2 的達成比例（§1 的 95%），並選擇“質量”和“速度”模式的預設值 |
| P6 應用 | `ChunkedFrameScaler` 與 3 階段流水線、**質量／速度模式切換（full attention、精度、overlap）**、`.swiftVR`、下載／接受／轉換 UI、API、記錄、檔案、本地化、`isGenerating` 守衛 | 現有四種方法逐位元組相同且不變；新方法從項目和檔案兩個入口以及續作都能工作。真實權重：重建的應用於 2026-10-29 透過 `POST /api/upscale-file`（swiftVR，2x）在約 30 s 內把 512x512、39 幀的片段放大為 1024x1024 HEVC（聲音保留）；SwiftVR 設定面板本身未逐項點選 |
| P7 最佳化 | 進行中（附錄 A.2：ReAE 卷積移到 TensorOps，1080p 中間分段 17.6 s -> 9.6 s） | `h3_vsr_tapconv_bf16_nax`、`h3_vsr_reae.c`、`tests/bench_vsr.c` | `tests/test_vsr_tapconv.c`、`tests/test_vsr_reae.c` 的 TensorOps 部分、真實權重 56 到 60 dB |
| P8 FlashVSR Tiny | 共享引擎上的第二個後端（LQ_proj_in、KV cache、塊選擇注意力、TCDecoder、顏色校正） | 相同的一致性與速度表 |
| PX 門控實驗 | 用 H3 自身重新生成（Open-H3-Regenerate-2K，§11：起始潛變數 API → 潛變數放大器 → 現有 LoRA 疊加 → 在 1344×768 上與 SwiftVR 做 A/B） | §11.3 的 A/B 表與記錄的決策 |

各階段可以是獨立分支（P2/P3/P4 依賴 P1 的 dump）。

## §9 驗證方案

- **Fixture**（本地，在 `misc/fixtures/` 下被 gitignore；源自受許可的權重，因此絕不分發）：`tools/dump_swiftvr_fixture.py` 對 8 幀 256×256（bf16 和 f32）執行官方流水線，並儲存
  `x.lq_rgb`、`reae.z_lq`、`dit.block0_out`（還有 t_off=6 變體）、`dit.final_latent`、`z_hq`、`rgb_out`，以及常量（`temb`、`mod[30,6,3072]`、`context`、`K2_0`、`V2_0`）為 safetensors。
- **`tests/test_real_vsr.c`**（跳過守衛）：每個檢查點的 PSNR / 相對 RMS。合格線 [目標，測量後修訂]：常量相對 f32 ≥ 60 dB；ReAE 潛變數 ≥ 40 dB（BF16）；block 0 ≥ 40 dB（BF16 和 int8）；最終潛變數 BF16 ≥ 36 dB / int8 ≥ 33 dB；解碼 RGB BF16 ≥ 38 dB / int8 ≥ 35 dB（相對 bf16 參考），每通道平均偏差 < 0.5/255；t_off 0 與 6 ≥ 60 dB。若 int8 FC2 不達標，`keep_fc2_bf16` 成為預設。
- **`tests/test_vsr.c`**（始終在 `make test` 中）：host —— 軸起點復現 `{0,16,18} {0,8,18} {0,16,32,44} {0,8,24,40,44}`，每個 token 恰好被一個包含它的視窗歸屬一次，歸屬類之和等於 N，1…200 幀的分段計劃之和等於總數，RoPE 表相對 double，patchify 往返，摺疊權重等價；GPU —— §6.5 的每個 kernel 相對 CPU double，批次 SDPA 相對迴圈 `h3_gpu_sdpa_bf16`（相對 1e-2），cross SDPA 相對 CPU，確定性（兩次執行逐位相同）。
- **`tests/bench_vsr.c`**：真實形狀的合成權重，列印 ms/塊和 ms/分段，替換 §6.4 的估算和 UI 的 `estimated_seconds_per_chunk`。
  原則：絕不只看數字判斷；把兩個輸出的全解析度幀並排比較。
- **質量（保真度）**：在現有對比中加入 SwiftVR 列（半尺寸副本 → 2x → 與原片比較；PSNR/SSIM/細節／閃爍）。在 3 個生成場景（類實拍、類動畫、人物）上目視檢查。

### §9.5 接近 SeedVR2 的質量方案

1. **評估集**（`misc/quality/set-v1/`，gitignore）：6 個 H3MacPi 影片（960x544 和 672x384；類實拍人物／類動畫／風景／暗場景／毛皮／文字，每個 2–5 s）+ 2 個真實影片（1080p 縮小到 540p，因此原片即真值）。把種子、提示詞和設定記錄在清單中。
2. **SeedVR2 參考輸出**（開發期間一次）：它無法在 24 GB 機器上執行，因此要麼 **(a) 在 ≥64 GB 的 Mac 上用 mlx-gen（SeedVR2-3B，Apache-2.0）**，要麼 **(b) 在租用的雲 GPU（A100/H100 數小時）上執行官方 SeedVR2-3B**，對整個集合以 2x 生成，儲存在 `misc/quality/seedvr2/`。記錄設定（解析度、步數、種子、tiling、顏色校正）。
   若兩者都不可行，用 SwiftVR 和 FlashVSR 論文中的 SeedVR2 對比值作為臨時基線，標記為 **[待定]**。
3. **對比系統**：SeedVR2-3B（基線）／官方 SwiftVR（PyTorch，bf16）／本實現（BF16 full attention、BF16 MFSWA、int8 MFSWA、overlap 0/1、直接 2x vs 4x→Lanczos 1/2）／Real-ESRGAN General／Lanczos。
4. **指標**（僅開發用 Python，`tools/quality/`）：無參考 MUSIQ、MANIQA、CLIP-IQA（pyiqa），影片用 DOVER；時間一致性 = 相鄰幀形變誤差（RAFT 光流）和現有閃爍指標；2 個真實影片相對真值的 PSNR/SSIM/LPIPS；**與 SeedVR2 輸出的距離** = LPIPS / DISTS（兩者都是生成式，因此 PSNR 僅供參考）。
5. **目視**：3 張全解析度靜幀和一個 2 秒迴圈並排，由使用者盲測 A/B（SeedVR2 vs 本實現），按 5 項評分：皮膚、頭髮、毛皮、文字、暗部。
6. **質量槓桿，按評估順序**（出現差距時該動什麼）：
   1. **Full attention（稠密 SDPA）**：論文 Table 3 顯示 full attention 比 MFSWA 高 +0.28 dB PSNR 且 LPIPS 更好。M5 上每分段 +≈4.4 s（每層 1.84 vs 0.23 TFLOP）；MPSGraph 的融合 SDPA 不物化分數矩陣 [已驗證：現有 h3_gpu_sdpa 的用法]。“質量”模式的預設候選。
   2. **精度**：int8 → 僅 FC2 用 BF16 → 全部 BF16。用每塊 PSNR 和最終指標共同判斷。
   3. **`dit_overlap=1`**（官方流的預設）：分段邊界處閃爍更少。
   4. **2x 怎麼做**：直接在 2x 目標上生成 vs 在接近訓練的 4x 上生成再用 Lanczos 縮 1/2（Real-ESRGAN 在此已用的方法）。比較紋理和時間。
   5. ReAE 用 F32 執行（解碼器色調精度）。
   6. 輸入預處理：謹慎嘗試 bicubic / Lanczos 替代雙線性，因為它偏離訓練分佈。
   7. 為第二後端（FlashVSR Tiny 或 FlashVSR+）填同一張表，把最接近 SeedVR2 的設為預設。
7. **記錄**：結果表放入 `UPSCALE_PLAN(.ja).md` 的附錄，風格同 `SPEEDUP_ROADMAP.md`（機器、設定、種子、日期）。

## §10 效能與記憶體估算（摘要）[估算]

細節見 §6.4。簡言之：960x544→1920x1088、24 幀分段時 **M5 int8 每分段 ≈6.5 s，峰值 ≈10 GB**（5 s 片段 ≈34 s，60 s 影片 ≈6.5 min），
**M5 BF16 ≈10 s / ≈14.3 GB**，**M4 Pro BF16 ≈23 s**（5 s 片段 ≈2 min，60 s ≈23 min），M4 基礎款每分段 ≈39 s。
假設（int8 = 2× BF16、M4 的有效 MPSGraph TFLOP/s）未測量，將由 `tests/bench_vsr.c` 取代。§1 的目標（5 s 片段 M5 2 分鐘以內／M4 6 分鐘以內）在此估算範圍內。

## §11 門控實驗：用 H3 自身重新生成（hires-fix → Open-H3-Regenerate-2K）

2026-10-31 修訂。早期想法（對完成的潛變數臨時 re-noise，“hires-fix”）已由 **Open-H3-Regenerate-2K**（NVlabs，2026-10-27 釋出）取代，這是為同一想法訓練的公開權重。目標是**一個決策**，不是功能移植，且只有一個決策點：

> **如果在人臉、皮膚、頭髮和文字上，即使 1344×768 也不能明顯優於 SwiftVR 2x，就不要繼續做 1080p / 2K。**

### §11.1 關於目標的事實 [已驗證 2026-10-31：HF model card、NVlabs README / 項目頁、兩個 ComfyUI 移植]

- 元件：在凍結的 H3 DiT 和 VAE 上，(a) 一個合併 LoRA（FP32，秩 576 = refiner 384 + LightX2V FL2VA Turbo v1.2 128 + LMS Sharp v1.0 64 沿秩軸拼接，12.5 GB，**312 個 linear** = 50 塊 × 6 + 2 個 token-refiner 塊 × 6），(b) LMS Sharp 的 AdaLN 曲線分支（50 個，FP32 1.24 GB；`B·A·curve8(t)` 加到每個塊的 AdaLN 投影上，其中 8 維曲線從 Comfy-Org 剪枝檢查點的 1025×8 `adaln_t_table` 讀取），(c) 一個社群 3D-conv 潛變數放大器（LBH-123-AI，BF16 691 MB，**345.3M 引數，322 個張量**），(d) 一個快速 VAE 解碼器（StreamRender-H3，36 層解碼器剪枝到 24 層並蒸餾，非因果，1.62B，FP32 6.47 GB，需要 FlashAttention-4）。
- 流程：把潛變數直接放大到目標網格（不解碼、不重編碼）→ `x = (1−σ₀)·z_up + σ₀·ε`，σ₀ = 0.909375 → 3 步 Euler（σ = 0.909375, 0.857143, 0.666667, 0；CFG 1；模型時間 = 1−σ）→ 解碼。2 步變體用 σ = 0.7, 0.494118, 0（README：“約快 30%，但細紋理（毛皮、苔蘚）明顯更軟”）。`--start-sigma` 改變起始噪聲。音訊為“固定編碼的靜音”。**每一步都是對輸出解析度上全部 token 的一次 DiT 呼叫**；沒有 tiling 或視窗化（sol_engine 使用 Sol-Attn 稀疏注意力）。
- 輸出：768p（僅 refine，不放大）/ 1080p / 2K（預設）/ 4K（透過 2K 做兩次 2x）。README 記錄兩種輸入，1344×768 和 1024×576（384P/512P 僅出現在部落格中）。5 s（121 幀，37 個潛變數幀）是標準，單次最多 15 s。
- 效能（一塊 B200，5 s，768P → 2K，熱態，中位數）：稠密 BF16 + 釋出版 VAE 87.26 s（refine 71.27 s，解碼 14.99 s，放大 1.01 s）；sol_engine_fast + 快速 VAE 22.45 s（3.9x —— **相對他們自己的稠密實現**；標題“比官方 API 快 5 倍”在頁面上沒有計時支撐）。CUDA 圖引擎需要“單 GPU 約 150 GB”。72 GB 卡上的移植（int8 基礎）：refine 122 s（稀疏）/ 474 s（稠密）；僅快速解碼器在 2K 5 s 時峰值 21 GB，15 s 時 45 GB。
- 質量主張：200 次判斷（50 個案例）的盲測研究中，**相對官方 H3-Regenerate-2K API** 有 87% 偏好它。VBench 平均 0.814 vs 0.802，UniPercept 60.0 vs 53.4。沒有與其他放大器（SwiftVR、SeedVR2）的對比。README 自己說“同種子 PSNR 不是可用指標”。快速解碼器與釋出版解碼器相差 30.0 dB（移植者稱 37.8 dB）。
- 已知弱點：σ₀ 0.909 重畫很多；移植者報告狐狸的臉漂向狼（關閉曲線分支和透過解碼都一樣，所以是方法本身）。起始 σ 0.8 可緩解。
- 許可證：合併 LoRA、快速 VAE 和 base_model 在 MiniMax H3 Community License 下。潛變數放大器在 NVIDIA 的包中附帶 Apache-2.0 的 `latent_upsampler/LICENSE`，而**原始 LBH 倉庫是 MIT**（NVIDIA 的封裝也寫“MIT”）。LightX2V 和 LMS 部分未宣告。模型卡本身說該包沒有一攬子許可證。未提及 Ref2VA。
- 與 H3MacPi 的對應：應用的 LoRA 載入器讀取 diffusers 佈局，已經交換 FC1 [value; gate] → [gate; value]（所謂的 SwiGLU 轉換）並處理兩個 token-refiner 塊（`h3_lora.c`）。它讀取 F32/F16/BF16 並從形狀取秩。生成的影片把潛變數儲存在 `.h3lt` 中，因此應用產出的草稿無需重編碼。

### §11.2 在 24 GB Mac 上的展望 [估算：由測量外推]

使用的測量：在 768²/124 幀（21,728 token）時 **一個 DiT 塊的 65.7% 是注意力**（`SPEEDUP_ROADMAP.md` 中的微基準，int8 linear）。在 768²/362 幀（約 63k token）時，一步帶 swap 用了 657 s（Stage ⑦）。在 1344×768/15 s（約 110k token）時**一步 2.5 小時未完成**（`GenerationViewModel.swift` 中的註記）。僅計影片 token，5 s = 37 個潛變數幀：

| 輸出 | 影片 token | 展望（M5 24 GB，int8） |
|---|---:|---|
| 僅 768p refine（1344×768） | 37,296 | 3 步 + VAE 需 **10–15 min**。記憶體預計能容納。測量前是假設 |
| 1080p（1920×1088） | 75,480 | 超過已經 swap 的 63k。每步 15–20 min 或更多，3 步超過一小時。需要 token 分段 FFN 和注意力 |
| 2K（2560×1440） | 133,200 | 大於單步 2.5 h 未完成的配置。沒有 Sol-Attn 級削減則不在範圍內 |

FLOPs 相符：2K、5 s、3 步 ≈ 7×10¹⁶ FLOP（linear 29 GFLOP/token，注意力每塊 4·N²·5376）。B200 的稠密 71 s 約合 1 PFLOP/s 有效；在 M5 的有效 10–25 TFLOP/s 下是 1.5 小時。**2K 在 24 GB 上不可能，不是因為裝不進記憶體，而是因為即使分段裝下，計算時間也不實用。** 所以核心問題是注意力，不是 VAE。應用中的 VAE 解碼已是 int8 且分瓦片，佔總量的 15–20%；24 層解碼器只縮小其中約三分之一（整體 5–7%），且是有損的。**24 層 VAE 放在最後**（在 Regenerate 被採納且 DiT 用稀疏注意力提速之後）。

### §11.3 實現順序（門控實驗所需的最小集）

1. **通用的起始潛變數 API**（非 Open-H3 專用）：在 `h3_params` 中加入 `initial_video_latent`（`.h3lt` 或陣列）、`video_sigmas[]`（任意 σ 列表）、`audio_sigmas[]` 或“音訊固定為乾淨”。按原樣使用 `h3_forced_trajectory_start` 公式。使用項目的提示詞（README 的推理會載入文字編碼器，因此條件有效）。1344×768 在引擎上限內（`h3.c`，“released 768*1344”）。同一 API 服務於 hires-fix、2/3 步 refiner 以及從中間潛變數重新生成。
2. **把潛變數放大器移植到 Metal**（作為實驗的一部分，而非獨立功能）：結構為作者節點 `upscaler_node.py`（MIT），`LatentResizer3D(in_channels=24, in_blocks=12, out_blocks=12, channels=512, temporal_every=2, temporal_kernel=5, attn=False)`。`conv_in` Conv3d(24→512, 3³) → 12 個 in_blocks → **三線性插值（align_corners=False）到目標網格** → 12 個 out_blocks → GroupNorm(32)+SiLU → `conv_out` Conv3d(512→24, 3³)。一個塊是 ResBlockEmb3D（GroupNorm(32) → SiLU → Conv3d 3³ → 來自嵌入的 FiLM (scale, shift) → SiLU → Conv3d 3³，殘差），每個偶數編號塊之後接 TemporalConv（depthwise Conv3d (5,1,1) → 1×1×1，殘差）。嵌入是 `Linear(1→64) → SiLU → Linear(64→64)`，輸入 `scale − 1`。輸入是**歸一化潛變數**（除以 24 通道 mean/std；與應用 VAE 的 `latents_mean/std` 角色相同，數值來自作者節點常量），輸出反歸一化。**用參考對歸一化做數值比較**：把作者節點的 24 個 `LATENTS_MEAN/STD` 與應用 VAE 配置的 `latents_mean/std` 對比，並在同一輸入潛變數上逐階段（歸一化 → 放大 → 反歸一化）與參考（作者節點，fp32）比較，以 dB 記錄差異（若常量不同，取作者節點的值並記錄該事實）。目標對齊到 32 px。作者節點在超過 32 個潛變數幀時按時間分塊（重疊 5），但 NVIDIA 的封裝禁用了它，所以也整體執行。GPU 側 `h3_gpu` 的 conv3d（F32 MPSGraph）和現有 GroupNorm+SiLU kernel 足夠。按 `h3_vsr_reae.c` 的風格對雙精度參考校驗。
3. **無需新程式碼的 LoRA**：透過現有疊加（最多 8 個）應用 Kijai 的僅 refiner LoRA（秩 384，NVIDIA 合併的秩 0–383）+ 使用者的 LightX2V FL2VA Turbo v1.2 + LMS Sharp v1.0 r64。若直接讀取 NVIDIA 合併的 FP32 12.5 GB 檔案，檢查載入器記憶體（秩 576 的 B·A 以 F32 持有）。**起初不加 Sharp 曲線分支**（決策後實現；載入時預計算 3 個時間步 × 50 塊 × 96768 F32 增量是 58 MB；用位元組範圍獲取 Comfy-Org 的 32 KB `adaln_t_table` 以得到 8 維曲線）。
4. **歸一化的 A/B 對比**：把輸入固定為應用生成的 **1024×576、5 s** 潛變數（以及 672×384）。A：重新生成 → 1344×768（3 步標準／保守 2 步 σ 0.7, 0.494118, 0 / 起始 σ 0.8）。B：SwiftVR 2x → 2048×1152 → **高質量縮小到 1344×768**。C：普通縮放 → 1344×768。D（可選）：臨時 hires-fix（舊 §11，σ₀ 0.3–0.5）。指標是 `ltx-refine-eval` 工具（`tools/quality_metrics.py`：LPIPS / face LPIPS / 閃爍 / MUSIQ / MANIQA，帶人臉裁剪；以 1:1 檢視 `frames-sheet.png`）。**分別記錄“對源的保真度”和“感知質量”**（它會重新生成，所以 LPIPS 可能變差而觀感變好）。同時列表記錄構圖／身份變化、牆鍾時間和峰值佔用（`/usr/bin/time -l`）。
5. **決策**：只有當 A 在人臉、皮膚、頭髮和文字上明顯優於 B（盲測目視多數，且人臉 LPIPS 和無參考指標都更好）才繼續：Sharp 曲線分支 → 精確的查詢分段注意力（記憶體）→ Sol-Attn 風格的塊稀疏注意力（時間；NVIDIA 自己第 0 步稠密、第 1–2 步稀疏，接受 5–12% 相對誤差）→ 1080p。即使那時 2K 仍不在範圍內。否則記錄“不採納”，如舊 §11 所為，並回到普通生成的提速（VDN-H3 之類）。**但絕不要憑沒有 Sharp AdaLN 曲線分支的變體的質量整體否定 Open-H3**：公開權重是帶著它們訓練和評估的，因此如果無分支變體達不到 SwiftVR，就實現分支並重新測量再決定（只有當無分支變體明顯勝出時才可以推遲分支）。

### §11.4 許可證顯示

按元件，**顯示實際獲取的權重／原始碼所附的許可證**（絕不一攬子“Apache-2.0”）：refiner LoRA 在 MiniMax H3 Community License 下（與基礎模型的現有宣告相同），潛變數放大器視來源為 MIT（LBH GitHub）或 Apache-2.0（NVIDIA 包），LightX2V / LMS 作為使用者自行新增的 LoRA，用庫自身的顯示。一切不隨包分發；與 SwiftVR 相同的下載並同意流程。

### §11.5 風險與未決點

- σ₀ 0.909 時的身份漂移（人臉）。同時測量起始 σ 0.8 和 2 步變體。
- 音訊：README 固定為編碼靜音。應用替換為其強制乾淨音訊路徑，並透傳原始音訊。
- 模型卡未提及 Ref2VA。LoRA 是針對 base（= FL2VA DiT）訓練的。將其應用於 Ref2VA 未經驗證。
- 即使 768p 也要在 37k token 上執行 DiT 三次。M1–M4（BF16 路徑）慢 2–3 倍；先在 M5 上決定。
- 作者節點的 `precision` 程式碼預設為 fp16，而非 README 所說的 fp32（以程式碼為準）。以 F32 評估 BF16 權重，並從作者節點的 fp32 取參考。
- 與 VDN-H3 的關係：VDN-H3 是用混合架構訓練的檢查點，增加一個逐幀線性注意力分支（+ 兩個 LoRA，8 步蒸餾，約 82 GB）。把 refiner LoRA 機械地應用到它在結構上可行，但訓練分佈不同，因此意義不大。作為單獨的開發分支處理。

## §12 範圍外、獨立任務（LightX2V 評審備忘錄的其他事項）

- 單獨計算 LoRA 修正的診斷模式（`y = D(W_q)x + sB(Ax)`）：`h3_gpu_lora_delta_bf16` 已存在，因此是小改動。獨立分支。
- 為 M4 做的查詢分段注意力：本方案不需要，因為 MFSWA 以視窗長度為界。是 H3 生成側長序列的獨立任務。
- 帶預算的部分常駐：用於 H3 生成的 SSD 路徑。獨立任務。

## §13 風險與未決點

1. SwiftVR 許可證（非商業）。應用不分發權重，只下載，但法律判斷屬於使用者。宣告措辭沿用現有 MiniMax 文字。
2. 2x 時的質量（訓練可能假設 4x）。在 P5 測量。
3. 20 GB 下載（由 `ModelDownloader` 的續傳處理）和轉換暫存空間（20 GB 原始 + 5–10 GB 快取）。
4. 兩種 MFSWA 歸屬規則實現（官方 / LightX2V）之間的差異。在 P1 中同時 dump 並檢查。
5. MPSGraph 的雙線性與 `F.interpolate` 的一致性。若不同則寫自定義 kernel。
6. M4 效能（無硬體測量）。
7. ANE：權重不能重新分發，因此 Core ML 模型必須在裝置上生成（標準見 §6.7）。
8. **生成 SeedVR2 參考輸出需要 ≥64 GB Mac 或雲 GPU**（24 GB 機器上不可能）。若不可用，用論文值作為臨時基線，並記錄合格判斷的置信度較低。
9. SwiftVR 可能是為 4x 訓練的，因此直接 2x 時紋理可能偏弱（在 §9.5-6-4 中比較 4x→1/2）。
10. 尺寸不是 32 倍數的影片（例如 1920x1080 → 填充到 1088 再裁剪；沒問題）、豎屏、極端寬高比。

## §14 參考資料

- LightX2V 評審備忘錄（LightX2V 543cff4 vs H3MacPi v0.7.0 489ddc3）。
- SwiftVR：https://github.com/H-oliday/SwiftVR ，https://huggingface.co/H-oliday/SwiftVR ，https://arxiv.org/abs/2606.09516
- LightX2V 的 SwiftVR 實現：`lightx2v/models/networks/swiftvr/{reae,attention,model,streaming}.py`、`lightx2v/models/runners/swiftvr/swiftvr_runner.py`
- FlashVSR：https://github.com/OpenImagingLab/FlashVSR ，https://huggingface.co/JunhaoZhuang/FlashVSR-v1.1
- TAEHV：https://github.com/madebyollin/taehv（MIT）
- diffusers `transformer_wan.py`（WanTransformer3DModel）
- H3MacPi：`SPEEDUP_ROADMAP.md`（NAX/ccv/記憶體測量）、`TECHNICAL.md`、`VideoUpscale.swift`、`TinyPreviewDecoder.swift`、`h3_gpu.h`
- Open-H3-Regenerate-2K：https://huggingface.co/Efficient-Large-Model/Open-H3-Regenerate-2K ，https://github.com/NVlabs/Sana/tree/sol-engine/models/Open-H3-Regenerate-2K ，https://nvlabs.github.io/Sana/Open-H3-Regenerate-2K/ （2026-10-31 檢查）
- 潛變數放大器：https://github.com/LBH-123-AI/Comfyui_Minimax_h3_latent_Upscaler （MIT），https://huggingface.co/LBH-123-AI/Minimax_h3_latent_Upscaler
- ComfyUI 移植：https://github.com/rdh9616/ComfyUI-Open-H3-Regenerate （Apache-2.0），https://github.com/1038lab/ComfyUI-Open-H3-Regenerate-2K （GPL-3.0）
- VDN-H3：https://huggingface.co/OpenVDN/vdn-minimax-h3

## 附錄 A：實現狀態（2026-10-28，分支 vsr-engine）

| 階段 | 狀態 | 位置 | 驗證 |
|---|---|---|---|
| P0 檔案 | 完成（main） | `UPSCALE_PLAN(.ja).md` | — |
| P1 參考 dump | 完成（2026-10-29；使用者接受了 20 GB 下載；附錄 A.1） | `tools/dump_swiftvr_fixture.py` -> `misc/fixtures/swiftvr-768x544/`（git 忽略） | `tests/test_real_vsr.c`（僅在有權重和 fixture 時執行，否則跳過） |
| P2 權重快取 | 完成 | `h3_vsr_weights.c`、`h3_vsr_internal.h`、`h3_build_vsr_cache.c` | `tests/test_vsr_cache.c`（合成模型，bf16 + int8） |
| P3 ReAE | 完成（F32 conv3d 路徑） | `h3_vsr_reae.c` | `tests/test_vsr_reae.c`：相對 double 轉寫 2e-7；分段／幀批狀態攜帶逐位精確 |
| P4 DiT | 完成（BF16 / int8，完整視窗 MFSWA 和 full attention） | `h3_vsr_wan.c`、`h3_shaders.metal` 中的 `h3_vsr_*` kernel、`h3_gpu_sdpa_batched/cross_bf16` | `tests/test_vsr_wan.c`：相對 double 參考 61 dB（bf16）/ 60.8 dB（int8） |
| P5 流式器 | 完成（一個上下文，序列；只有解碼器的 3 幀延遲） | `h3_vsr.c` | `tests/test_vsr_session.c`：7/29/52/70 幀，計數匹配，確定性，取消 |
| P5.5 質量 | 部分（附錄 A.3：5 個片段的集合、保真度、無參考指標、閃爍、人臉 A/B 表；SeedVR2 參考和使用者盲評仍缺） | `tools/quality_metrics.py`、`tools/quality_report.py`、`tests/vsr_run.c`、`misc/quality/set-v1/` | 附錄 A.3 的表 |
| P6 應用 | 完成（真實權重上的執行等待 P1） | `H3VSR.swift`、`VideoUpscale.swift`（`ChunkedFrameScaler`、`.swiftVR`、生成守衛 `upscaleBlockedReason`）、`UpscaleSheet.swift`、`SwiftVRModelSetup.swift`（許可證協議、下載、轉換；`SwiftVRSetup.shared`）、`ModelManagerView.swift`（Upscaler Models 區）、API `GET /api/upscalers`、Localizable | 現有四種方法（standard / metalFX / Real-ESRGAN General / Anime，2x，39 幀 512²）解碼後與改動前的應用輸出逐幀相同（2026-10-28 測量，`compare_frames`）。進度按 DiT 塊（`h3_vsr_wan_predict` 的 `on_block`），取消落在塊邊界。下載經 `ModelDownloader`（可續傳），轉換經 `h3_vsr_build_cache`。計劃中的 UI 質量／速度模式切換（full attention、精度、overlap）未實現（引擎的 `full_attention` 只到達 Swift 橋；`dit_overlap` 未接線）。“轉換後刪除原始檔案”不支援：ReAE 從 `reae.safetensors` 讀取，且快取指紋要求 `transformer/` 檔案存在（要支援它，快取需攜帶 ReAE 和指紋副本） |
| P7 最佳化 | 未開始（僅歸屬查詢、任意形狀 NAX、tapconv、ReAE F16、兩個上下文、ANE） | — | — |
| P8 FlashVSR | 未開始 | — | — |

實現迫使對文字做出的更正：124 幀是 6 個分段（§6.4）；偶數層歸屬寬度是 16/16/16/12（§6.4）；
patch 輸入順序是 (c, ph, pw)，輸出順序是 (ph, pw, c)（`h3_vsr.h` 中的 `h3_vsr_patch_in_index` / `h3_vsr_patch_out_index`）；
int8 linear 至少需要 128 行，因此 token 行補齊到 128（`h3_vsr_wan.c`）。

### 附錄 A.1：真實權重上的驗證（2026-10-29，M5 24 GB）

引擎與官方實現（github H-oliday/SwiftVR）在 float32 下逐階段比較（`tools/dump_swiftvr_fixture.py`；DiT 一次評估一個塊，因此 20 GB 從不需要常駐）。片段：GUIN 生成的 57 幀，裁剪到 768x544 並縮小到 384x272（2x，24x17 token 網格，三個分段 FIRST 28 / MIDDLE 24 / LAST 5）。`tests/test_real_vsr.c`（`H3_VSR_STAGES=host,reae,dit,session`，`H3_VSR_PRECISION=bf16|int8|both`）。

| 階段 | bf16 | int8 | 備註 |
|---|---|---|---|
| 視窗索引表和歸屬（兩種奇偶性，T=6,7） | 相同 | — | `h3_vsr_window.c` 等於官方 `_WindowRuntimeMetaCache` |
| RoPE 表 | 最大 6.5e-7 | — | 官方程式碼在 MPS 上用 float32 頻率 |
| 預處理（雙線性，align_corners=False） | 相同（最大 0） | — | |
| ReAE 編碼器（3 個分段，攜帶狀態） | 139.6 到 140.9 dB | — | float32 舍入水平 |
| ReAE 解碼器（分段 0） | 140.8 dB | — | |
| 快取常量 `mod` / `k2` / `v2` | 153 / 73.8 / 76.5 dB | 相同 | k2/v2 以 BF16 儲存 |
| 僅 DiT，v（分段 0，MFSWA / 稠密） | 60.0 / 60.4 dB | 51.3 / 51.7 dB | block 0 和 1 之後的 token：87.8 / 85.3 dB |
| Session z_hq（分段 0/1/2） | 63.4 / 62.9 / 61.9 dB | 54.7 / 51.6 / 52.3 dB | |
| 8 位輸出 vs 官方執行（57 幀） | 51.2 dB（最大 18/255，超過 4 的佔 0.002%） | 49.3 dB（最大 31/255，超過 4 的佔 0.16%） | 相對源：引擎 27.4 dB，官方 27.6 dB（雙線性 39.3 dB；官方輸出比源更亮、對比度更高，且明顯更銳利） |
| 分段耗時（28/24/5 幀） | 5.8 / 4.6 / 3.9 s | 4.5 / 3.7 / 2.6 s | GPU DiT 三個分段共 4.6 s bf16；報告的 int8 7.9 s 與僅 DiT 的 3.9/2.4 s 矛盾，需重測 |
| 峰值活躍 GPU 位元組（`peak_live_bytes`） | 12.3 GiB | 8.3 GiB | 程序峰值佔用約 20 GB（含 MPSGraph 工作區）；P7 會分解 |

只有真實權重暴露的兩個缺陷（均已修復；合成模型測試從未觸發）：

1. FFN 的 tanh 近似 GELU 中，Metal 的 `tanh` 對大引數返回 NaN；16 個 token 變為 NaN 並擴散到一切。現在引數鉗制到 ±20（`h3_geglu_f32` 和 ReAE 的 clamp 也以同樣方式保護）。
2. ReAE 解碼器的 MemBlock 狀態按幀網格而非潛變數網格分配：768x544 下無謂分配約 17 GB，峰值佔用 29 GB，swap，作業系統殺死程序。`h3_vsr_reae_state_new` 已修復；現在 int8 下會話啟動時常駐集為 4.7 GiB。

應用本身也檢查了：重建的 bundle 執行時，`GET /api/upscalers` 報告 SwiftVR 可用（int8 快取），`POST /api/upscale-file` 把 512x512、39 幀的生成片段 2x 放大為 1024x1024 HEVC 檔案（聲音保持原樣），約 30 s。與雙線性相比，頭髮、牙齒和裙子圖案明顯更銳利，亮度與輸入一致。

速度低於方案估算（§6.4：int8 下 1920x1088 每分段 6.5 s）。在 768x544（2,856 token）int8 每分段需 3.7 到 4.5 s，因此 1920x1088（12,240 token）線性外推為每分段 16 到 19 s。P7 從此開始。

### 附錄 A.2：P7 提速工作（2026-10-29，M5 24 GB，int8）

用 `tests/bench_vsr.c` 測量（`make h3_vsr_bench`；`./h3_vsr_bench [in_w in_h out_w out_h] [chunks] [int8|bf16|auto] [full]`；`H3_VSR_TRACE_STAGES=1` 在等待 GPU 後列印各階段時間，`H3_VSR_TRACE_DIT=1` 列印 block 1 每個運算元的時間），在 960x544 -> 1920x1088（MIDDLE 分段為 12,240 token）。注意進度回撥在 CPU 編碼時就會觸發，所以從回撥讀出的“DiT 2.2 s”是錯的：等待後 DiT 需 7.4 s。

| 版本 | MIDDLE 分段 | 預處理 + ReAE 編碼 | DiT（GPU 完成） | ReAE 解碼 | 峰值活躍 GPU |
|---|---|---|---|---|---|
| 起始（ReAE 在 F32 MPSGraph，整段一次） | 17.6 s | 1.7 s | — | 13.6 s（含 DiT 的 GPU 時間） | 23.7 GiB（29 GB 佔用，被作業系統殺死） |
| ReAE 每層都在 TensorOps“網格”上 | **9.6 s** | 0.47 s | 7.4 s | 1.65 s | 9.9 GiB |

- ReAE：新 kernel `h3_vsr_tapconv_bf16_nax`（`h3_shaders.metal`）把啟用儲存在“帶填充的網格”中（channels-last BF16，帶零邊界行，通道補齊到 64 的倍數），把九個 3x3 tap 計算為行偏移的 `matmul2d` 累加；MemBlock 的 `cat[x, past]` 是第二個輸入，bias、殘差和 ReLU 是 epilogue。TPool 是幀偏移處的兩個 tap，TGrow 是 1x1 tap（TGrow(2) 再拆幀），stride-2 conv 在各處計算後下取樣，Upsample、pixel (un)shuffle 和 Clamp 是小網格 kernel。解碼器的 128 通道 MemBlock（272x480，2 幀）耗時 22 ms（13.8 TFLOP/s），同樣三個 conv 在 F32 MPSGraph 上需 52 ms（舊執行器中 205 ms）。ReAE 現在佔中間分段 2.1 s（編碼 0.47，解碼 1.65），不再佔主導。
- 精度：ReAE 編碼器相對官方 float32 執行 56 到 57 dB，解碼器 59 dB（F32 路徑為 140 dB）。由 `tests/test_vsr_tapconv.c`（相對 double 參考 65 dB）、`tests/test_vsr_reae.c`（相對 F32 路徑 55 到 60 dB）和 `tests/test_real_vsr.c` 的 reae 階段檢查。`H3_VSR_REAE_F32=1` 選擇舊路徑。通行寬度（4/8/12 幀）不改變時間，因此記憶體最小的 4 是預設（`reae_frame_batch` 0 = 4）。
- DiT 每運算元 GPU 時間（block 1，15 個視窗，14,280 token）：qkv 32 ms，out 12，norm2+q2 15，out2 15，fc1 53，**fc2 100**（linear 共 227 ms，約 65%），視窗 SDPA 67，cross SDPA 9，gather/scatter 11（注意力 87 ms，約 27%），LN/GELU/殘差 25 ms。int8 linear 除 fc2（K=14336）為 13 外都接近 25 TFLOP/s。為 SwiftVR 形狀做的靜態 K kernel（`h3_linear_int8_local_scales_nax_r128_k3072_n*`、`..._k14336_n3072`，一個全 K 變體）提升 5 到 10%，fc2 不變（原因未找到；`H3_VSR_INT8_GENERIC=1` / `H3_VSR_FC2_LOOP=1` 可對比）。
- 僅歸屬查詢（§6.5）已加入：只有每個視窗的歸屬行作為查詢；歸屬數相近的視窗合併為至多三個桶（視窗的行透過重複其第一個歸屬 token 補齊到桶長度：重複項計算相同的值並寫回同一 token），每桶一次 `h3_gpu_sdpa_batched_kv_bf16`，`h3_vsr_scatter_rows_bf16` 把行寫回其 token。Block 1 的注意力（gather + SDPA + scatter）從 84 降到 64 ms，中間分段的 DiT 從 7.3 降到 6.9 s（每分段 9.4 到 9.0 s）。精確類（7 個桶）代價相同但分發更多；一個桶（所有行）為 82 ms。`H3_VSR_QUERY_BUCKETS` 設定桶數，`H3_VSR_ALL_QUERIES=1` 恢復完整視窗 SDPA。精度不變（真實權重，v 51.4 dB）。
- 兩個上下文（§6.6）已實現並測量：解碼器在第二個 `h3_gpu` 上非同步執行（自己的命令佇列；`h3_vsr_reae_decode_begin` / `h3_vsr_reae_finish`），並在下一分段的 DiT 之後收集（輸出滯後一分段；`is_last` 沖刷）。1080p 中間分段從 9.19 s 變為 9.08 到 9.33 s，無收益，而編碼和輸出階段在爭用下從 0.5 延長到 1.2 s：DiT 已使 GPU 飽和，沒有空間重疊 ReAE（如 §6.6 所警告，下限是 GPU 總量）。程式碼保留，預設關閉（`reae_separate_queue` 1 或 `H3_VSR_OVERLAP=1` 啟用；`tests/test_vsr_session.c` 檢查兩條路徑給出相同幀）。
- fc2 在 K=14336 的低效率用 `tests/bench_int8.c` 研究（`make h3_int8_bench`；`H3_BENCH_SKIP_QUANT=1` 跳過量化，`H3_BENCH_K_SWEEP=1` 掃描 K）。行量化耗 6 ms，不是原因。在 N=3072 時吞吐隨 K 下降：K=8192 以下 25 到 26 TFLOP/s，12288 為 22.8，14336 為 16.8，20480 為 14.7，步長也有影響（K=14464 時 19.3）。沒有幫助的：靜態 K kernel（5 到 10%）、一次全 K `matmul2d`（相同）、128x256 瓦片（fc2 更差，114 ms）、樸素 split-K（無 Morton 排序執行緒組時 16 TFLOP/s；有則 67 ms，但仍在 14336 步長上）。有幫助的：**FFN 拆成兩個 K 連續的一半**（載入時重排 fc1 的輸出行和 fc2 的輸入列；每半經 `h3_linear_int8_split_k_nax_r128` 得到 F32 部分和，`h3_linear_sum_partials_bf16` 相加）。Block 1 的 FFN 從 166 降到 139 ms，中間分段的 DiT 從 6.95 降到 6.53 s（`H3_VSR_FFN_WHOLE=1` 恢復單次）。
- GELU 融合：`h3_vsr_gelu_quantize_int8_rows` 在一次遍歷中應用 fc1 的 bias 和 GELU 並把行量化為 int8（值在 max 與量化之間留在暫存器中），fc2 的部分和直接取量化輸入。Block 1 的 FFN 從 139 降到 129 ms，中間分段的 DiT 從 6.42 降到 6.28 s（`H3_VSR_GELU_SEPARATE=1` 恢復分開的 kernel）。精度不變。
- 也測量了四個 FFN 切片（`H3_VSR_FFN_SPLITS=4`）：block 1 的 FFN 用兩片 127 ms，四片 131 ms，中間分段的 DiT 6.20 s 對 6.27 s；每片開銷（量化、部分和寫出）吃掉了更短 K 的收益。兩片保持預設。
- P7 的現狀：1080p 中間分段 17.6 -> 約 8.2 s（編碼 0.46，DiT 6.0 到 6.3，解碼 1.66）。再往上，時間取決於 int8 linear 本身（約 25 TFLOP/s）和 MPSGraph 的 SDPA。
- 5 秒片段（124 幀，約 5 個分段）應需 50 到 55 s，在 §1 目標內（M5 上 2 分鐘）。LAST 分段執行 7 個潛變數的 DiT 並前置上一分段的潛變數，如參考協議所做，因此即使只剩一幀也要花一個分段。

### 附錄 A.3：P5.5 質量評估（2026-10-29，M5，int8）

本 Mac 能執行的 §9.5 質量方案部分。**未製作 SeedVR2 參考**（需要 64 GB Mac 或雲 GPU），因此 §1 的標準（“SeedVR2-3B 的 95%”）仍未判定。這裡有：對源的保真度（PSNR/SSIM/LPIPS）、無參考質量（MUSIQ、MANIQA（經 pyiqa），8 幀）、閃爍（相鄰幀平均絕對差）、人臉裁剪上的同樣指標，以及目視記錄。評估集為 `misc/quality/set-v1/`（git 忽略）：四個生成片段和一個真實片段，各 33 幀，源縮小 2 倍（bicubic）作為輸入，源作為真值。變體來自 `h3_vsr_run`（`make h3_vsr_run`；精度和注意力可選）和應用 API；指標來自 `tools/quality_metrics.py`；表格和人臉 A/B 表來自 `tools/quality_report.py`。人臉框在 `crops.txt`。

| 片段 | 源 | 輸入 | 內容 |
|---|---|---|---|
| face-photo-tall | 1024x1792 | 512x896 | 生成（寫實女孩，教室） |
| face-photo-square | 512x512 | 256x256（4x 對比用 128x128） | 生成（寫實女性，室內） |
| face-real-webcam | 1600x1088 | 800x544 | 真實（網路攝像頭，一名男子） |
| leopard-man | 1920x1088 | 960x544 | 生成（豹頭男子，毛皮與皮膚） |
| anime-face | 672x384 | 336x192 | 生成（動漫女孩） |

### anime-face

| 變體 | PSNR | SSIM | LPIPS↓ | MUSIQ | MANIQA | 閃爍 | 人臉 PSNR | 人臉 LPIPS↓ | 人臉 MUSIQ | 人臉 MANIQA |
|---|---|---|---|---|---|---|---|---|---|---|
| 真值 | — | — | — | 70.8 | 0.3943 | 4.698 | — | — | — | — |
| 雙線性 | 32.56 | 0.9479 | 0.1282 | 46.1 | 0.2609 | 3.550 | 29.10 | 0.1709 | 26.2 | 0.2116 |
| SwiftVR int8 稠密 | 25.68 | 0.8533 | 0.1020 | 73.4 | 0.4306 | 5.602 | 22.26 | 0.1128 | 50.2 | 0.3563 |
| SwiftVR int8 視窗 | 25.65 | 0.8530 | 0.1028 | 73.4 | 0.4320 | 5.594 | 22.20 | 0.1134 | 50.2 | 0.3550 |
| Real-ESRGAN Anime | 31.45 | 0.9280 | 0.0937 | 70.9 | 0.3715 | 4.586 | 28.50 | 0.0638 | 46.8 | 0.3231 |
| Real-ESRGAN General | 29.15 | 0.9235 | 0.0886 | 74.5 | 0.4552 | 5.306 | 26.13 | 0.0764 | 54.3 | 0.3842 |
| 標準 | 34.04 | 0.9510 | 0.0802 | 53.4 | 0.2675 | 4.176 | 30.77 | 0.1219 | 32.3 | 0.2405 |

### face-photo-square

| 變體 | PSNR | SSIM | LPIPS↓ | MUSIQ | MANIQA | 閃爍 | 人臉 PSNR | 人臉 LPIPS↓ | 人臉 MUSIQ | 人臉 MANIQA |
|---|---|---|---|---|---|---|---|---|---|---|
| 真值 | — | — | — | 77.4 | 0.5439 | 1.403 | — | — | — | — |
| 雙線性 | 34.16 | 0.9496 | 0.1243 | 60.9 | 0.3134 | 1.030 | 32.72 | 0.1110 | 34.7 | 0.3130 |
| SwiftVR int8 稠密 | 29.29 | 0.8980 | 0.0794 | 78.4 | 0.5477 | 1.333 | 26.63 | 0.0771 | 57.7 | 0.5076 |
| SwiftVR int8 4x→1/2 | 29.47 | 0.8838 | 0.0775 | 77.9 | 0.5143 | 1.162 | 27.38 | 0.0578 | 52.2 | 0.4874 |
| SwiftVR int8 視窗 | 29.29 | 0.8980 | 0.0794 | 78.4 | 0.5477 | 1.333 | 26.63 | 0.0771 | 57.7 | 0.5076 |
| Real-ESRGAN General | 32.53 | 0.9401 | 0.0654 | 78.0 | 0.5140 | 1.073 | 30.33 | 0.0698 | 54.3 | 0.4513 |
| 標準 | 34.85 | 0.9486 | 0.0998 | 69.0 | 0.3473 | 1.098 | 33.77 | 0.0734 | 39.5 | 0.3419 |

### face-photo-tall

| 變體 | PSNR | SSIM | LPIPS↓ | MUSIQ | MANIQA | 閃爍 | 人臉 PSNR | 人臉 LPIPS↓ | 人臉 MUSIQ | 人臉 MANIQA |
|---|---|---|---|---|---|---|---|---|---|---|
| 真值 | — | — | — | 45.9 | 0.3051 | 6.021 | — | — | — | — |
| 雙線性 | 44.09 | 0.9906 | 0.0289 | 35.7 | 0.3031 | 5.759 | 39.85 | 0.0482 | 38.9 | 0.3313 |
| SwiftVR int8 稠密 | 30.45 | 0.9227 | 0.1042 | 63.5 | 0.3614 | 5.773 | 27.05 | 0.1678 | 63.3 | 0.4354 |
| SwiftVR int8 視窗 | 30.09 | 0.9206 | 0.1054 | 64.3 | 0.3611 | 5.908 | 26.89 | 0.1724 | 63.1 | 0.4288 |
| Real-ESRGAN General | 33.93 | 0.9635 | 0.0889 | 71.5 | 0.4092 | 6.312 | 30.66 | 0.1373 | 66.8 | 0.4843 |
| 標準 | 38.30 | 0.9859 | 0.0217 | 40.8 | 0.3118 | 5.926 | 38.00 | 0.0215 | 42.1 | 0.3330 |

### face-real-webcam

| 變體 | PSNR | SSIM | LPIPS↓ | MUSIQ | MANIQA | 閃爍 | 人臉 PSNR | 人臉 LPIPS↓ | 人臉 MUSIQ | 人臉 MANIQA |
|---|---|---|---|---|---|---|---|---|---|---|
| 真值 | — | — | — | 37.0 | 0.2083 | 0.991 | — | — | — | — |
| 雙線性 | 44.76 | 0.9917 | 0.0308 | 30.1 | 0.2107 | 0.917 | 45.15 | 0.0328 | 36.6 | 0.2041 |
| SwiftVR int8 稠密 | 30.19 | 0.9280 | 0.1472 | 67.0 | 0.3572 | 1.407 | 30.51 | 0.1363 | 59.9 | 0.3172 |
| SwiftVR int8 視窗 | 29.59 | 0.9233 | 0.1580 | 64.8 | 0.3667 | 1.423 | 30.30 | 0.1296 | 59.3 | 0.3094 |
| Real-ESRGAN General | 33.30 | 0.9575 | 0.1075 | 54.3 | 0.3536 | 1.065 | 35.87 | 0.0765 | 51.8 | 0.2762 |
| 標準 | 40.12 | 0.9835 | 0.0237 | 32.9 | 0.2090 | 1.031 | 41.52 | 0.0292 | 38.0 | 0.1958 |

### leopard-man

| 變體 | PSNR | SSIM | LPIPS↓ | MUSIQ | MANIQA | 閃爍 | 人臉 PSNR | 人臉 LPIPS↓ | 人臉 MUSIQ | 人臉 MANIQA |
|---|---|---|---|---|---|---|---|---|---|---|
| 真值 | — | — | — | 46.2 | 0.1896 | 4.319 | — | — | — | — |
| 雙線性 | 43.53 | 0.9880 | 0.0455 | 38.0 | 0.1950 | 3.896 | 38.28 | 0.0459 | 48.2 | 0.3571 |
| SwiftVR int8 稠密 | 28.96 | 0.8471 | 0.2781 | 71.6 | 0.3053 | 5.324 | 25.06 | 0.2727 | 75.7 | 0.5133 |
| SwiftVR int8 視窗 | 28.81 | 0.8498 | 0.2647 | 70.9 | 0.2956 | 5.454 | 25.11 | 0.2632 | 75.6 | 0.5073 |
| Real-ESRGAN General | 35.51 | 0.9534 | 0.1099 | 58.0 | 0.2418 | 4.359 | 31.34 | 0.1008 | 67.3 | 0.4101 |
| 標準 | 41.21 | 0.9773 | 0.0285 | 42.1 | 0.1938 | 4.176 | 39.62 | 0.0187 | 51.3 | 0.3586 |

觀察（第 16 幀人臉裁剪並排：`misc/quality/set-v1/*/ab-crops.png`）：

- **SwiftVR 是畫入細節，因此其對源的保真度（PSNR/SSIM/LPIPS）在 5 個片段中的 4 個上最低**，而其無參考分數（MUSIQ、MANIQA）在寫實和真實人臉上最好或持平。生成的源本身偏軟（MUSIQ 37 到 46），所以輸出“比原片更銳利”。
- **皮膚**：在真實片段（face-real-webcam）上，SwiftVR 畫出帶毛孔和明暗的皮膚，Real-ESRGAN 平滑蠟感，標準模糊。在生成的女孩（face-photo-tall）上，SwiftVR 的皮膚略顯平坦且更亮，Real-ESRGAN 有繪畫感。在女性（face-photo-square）上，SwiftVR 略加深皮膚的紅。同一片段上 4x 再 1/2 更溫和、更接近源（人臉 LPIPS 0.077 -> 0.058，閃爍 1.33 -> 1.16），無參考分數略低。
- **系統性提亮**：SwiftVR 的人臉一致地比源亮 +2.9 到 +3.7（以 255 計），對比度（標準差）x1.01 到 x1.07；其他方法在 ±0.3 內（Real-ESRGAN -1.5 到 -2.5）。與內容無關，因此對輸入做平均亮度匹配後應消失（FlashVSR 顏色校正背後的想法）。未實現。
- **閃爍**：在真實片段和豹子上，SwiftVR 是源的 1.2 到 1.4 倍（新增紋理在幀間移動）；4x 再 1/2 低於源。
- **動漫**：SwiftVR 在平坦區域加入噪聲狀紋理；Real-ESRGAN Anime 的人臉 LPIPS（0.064）好得多。動漫風格影片應使用 Real-ESRGAN Anime。
- **稠密 vs 視窗（MFSWA）注意力**：差別很小（+0.1 到 0.6 dB PSNR，人臉指標相同）；更快的視窗模式足夠。在 256x256 輸入（一個視窗）上兩者相同。
- bf16 與 int8 因磁碟不足未做同樣對比；按附錄 A.1 與官方實現的一致性（8 位幀上 51 dB bf16 / 48 dB int8），兩者相差約 48 dB，低於肉眼可見。

遺留：SeedVR2 對比、使用者的盲測 A/B（皮膚、頭髮、毛皮、文字、暗部）、集合中更多真實素材、DOVER、overlap=1，以及預處理（bicubic / Lanczos）對比。

**盲評（2026-10-29，使用者；第 16 幀人臉裁剪，打亂，源也在候選中）**

| 片段 | 最佳 | 次佳 | 與指標的關係 |
|---|---|---|---|
| face-photo-tall（生成女孩） | **標準**（縮放） | — | 保真度最好的方法（PSNR 38.3，人臉 LPIPS 0.022）；在柔和的生成源上，畫入的細節（SwiftVR 人臉 LPIPS 0.17，Real-ESRGAN 0.14）未被偏好 |
| face-photo-square（生成女性） | **SwiftVR 4x 再 1/2** | — | 人臉 LPIPS 最好（0.058），閃爍最少（1.16）；比直接 2x（0.077）更溫和並被選中 |
| face-real-webcam（真實） | **SwiftVR 視窗** | SwiftVR 稠密 | 無參考分數最好（人臉 MUSIQ 59）；保真度最低，但在真實素材上畫入的皮膚被偏好 |
| leopard-man（生成毛皮與皮膚） | **Real-ESRGAN General** | — | 介於保真度與無參考之間（PSNR 35.5，人臉 MUSIQ 67）；SwiftVR（人臉 MUSIQ 76）大概因提亮和閃爍而落敗 |
| anime-face（動漫） | **Real-ESRGAN Anime** | Real-ESRGAN General | 人臉 LPIPS 最好（0.064）；與指標順序一致 |

解讀：在真實人臉上 SwiftVR 畫入的皮膚勝出；在柔和的生成人臉上更溫和的方法勝出（標準，或 SwiftVR 的 4x 再 1/2）；在毛皮和動漫上 Real-ESRGAN 勝出。直接 2x 的 SwiftVR 在任何片段上都不是最佳。含義：(1) “在 4x 生成、再縮小 1/2”的路徑值得作為 SwiftVR 的預設候選（LPIPS、閃爍和分數都優於直接 2x），(2) 系統的 +3/255 提亮應被校正，(3) 預設方法應隨內容而定（動漫：Real-ESRGAN Anime；真實素材：SwiftVR；柔和的生成人臉：標準或 4x 再 1/2）。SeedVR2 對比仍缺。

**顏色匹配與 4x 再減半路徑後重測（2026-10-29，同一集合，int8 視窗；`int8-window` = 不校正，`int8-match` = 顏色匹配（預設），`int8-4x-half` = 從同一輸入以 4x 復原並用 Lanczos 減半（顏色匹配開啟），`standard` = Lanczos 縮放，應用的標準方法，無壓縮）**

| 片段 | 變體 | PSNR | LPIPS↓ | MUSIQ | 閃爍 | 人臉 PSNR | 人臉 LPIPS↓ | 人臉 MUSIQ |
|---|---|---|---|---|---|---|---|---|
| face-photo-tall | 不校正 / 校正 | 30.09 / 31.43 | 0.105 / 0.105 | 64.3 / 64.7 | 5.91 / 5.90 | 26.89 / 27.40 | 0.172 / 0.172 | 63.1 / 63.5 |
| face-photo-square | 不校正 / 校正 / 4x-half | 29.29 / 30.08 / **33.85** | 0.079 / 0.077 / **0.042** | 78.4 / 78.4 / 78.3 | 1.33 / 1.33 / **1.03** | 26.63 / 26.97 / **30.91** | 0.077 / 0.075 / **0.039** | 57.7 / 57.7 / **64.1** |
| face-real-webcam | 不校正 / 校正 | 29.59 / 30.51 | 0.158 / 0.156 | 64.8 / 65.6 | 1.42 / 1.43 | 30.30 / 31.41 | 0.130 / 0.128 | 59.3 / 59.2 |
| leopard-man | 不校正 / 校正 | 28.81 / 29.43 | 0.265 / 0.262 | 70.9 / 70.7 | 5.45 / 5.39 | 25.11 / 25.27 | 0.263 / 0.260 | 75.6 / 75.6 |
| anime-face | 不校正 / 校正 / 4x-half | 25.65 / 25.90 / **29.59** | 0.103 / 0.102 / **0.079** | 73.4 / 73.1 / 74.8 | 5.59 / 5.59 / **5.19** | 22.20 / 22.32 / **26.65** | 0.113 / 0.114 / **0.063** | 50.2 / 50.7 / **57.2** |

- 顏色匹配（把每個通道的均值平移到輸入的均值；偏移為 -0.8 到 -4.7/255，藍色最大）把 PSNR 提高 0.3 到 1.3 dB，無參考分數和閃爍不變。預設開啟（`h3_vsr_open_params.color_match`；`H3_VSR_NO_COLOR_MATCH=1` 禁用）。
- 4x 再減半在它能執行的兩個片段（256x256 和 336x192 輸入）上每項指標都優於直接 2x，在動漫上把人臉 LPIPS 拉到與 Real-ESRGAN Anime 同級（0.064）。但 4x 中間結果消耗 GPU 記憶體：對放大到 1024x1792、1600x1088 和 1920x1088 的三個片段，`h3_vsr_check_requirements` 拒絕了它（估算 45 到 53 GB；估算已按 ReAE 的 4 幀通行修訂為每像素 1.5 KB，3840x2176 仍需約 33 GB）。在 24 GB Mac 上該路徑可容納約 250 萬像素的 4x 中間結果（例如 448x256 輸入 -> 1792x1024）。用 `H3_VSR_IGNORE_BUDGET=1` 強制時，672x384 -> 2688x1536 以 20.3 GB 佔用執行、發生 swap，中間分段每段 26 s（其 18.2 GB 估算超過 19.1 GB 預算的 90%，因此預設被拒）。應用中“以 4x 復原再縮小”開關（僅 2x 時顯示，預設關閉）選擇它，放不下時靜默回退到直接 2x。時間約四倍（動漫 2.1 -> 8.8 s，方形 2.2 -> 9.2 s）。

**溼皮膚人臉特寫（2026-10-29，為匹配使用者樣圖而生成的片段，M5，int8 視窗）**

為匹配使用者展示的對比圖（溼潤後梳的金髮、帶水珠的閃光皮膚、暖光、微笑與四分之三側轉），在應用中以相同提示詞和種子（20261029）生成了 5 秒片段，尺寸 544x960（portrait-large，964 s）和 256x448（portrait-small，140 s）。集合：`~/Movies/H3MacPi/skin-eval-2026-10-29/`（片段、裁剪表、指令碼）。用兩種方式測量。

(a) 真實工作流：每個生成片段經應用 API 用五種方法放大 2x，對第 46 幀的人臉裁剪做無參考評分（544x960：臉頰、鼻子和嘴，600x700；256x448：眼到嘴，400x460）；沒有真值。544x960 時 4x 路徑的 2176x3840 中間結果超出記憶體預算，靜默回退到直接 2x（輸出逐幀相同，46 s）；256x448 時它執行了（11 -> 39 s）。

| 輸入 | 方法 | 時間 | 人臉 MUSIQ↑ | 人臉 MANIQA↑ | 人臉閃爍↓ |
|---|---|---|---|---|---|
| 544x960 | 標準 / MetalFX | 1 s / 1 s | 56.3 / 57.9 | 0.247 / 0.228 | 5.33 / 5.66 |
| 544x960 | Real-ESRGAN General | 13 s | 62.5 | 0.268 | 5.19 |
| 544x960 | SwiftVR 2x | 47 s | **70.1** | **0.331** | 6.23 |
| 256x448 | 標準 / MetalFX | 1 s / 1 s | 56.7 / 59.2 | 0.391 / 0.385 | 4.87 / 5.25 |
| 256x448 | Real-ESRGAN General | 3 s | 65.8 | 0.419 | 4.85 |
| 256x448 | SwiftVR 2x / 4x 再 1/2 | 11 s / 39 s | **72.4** / 72.2 | 0.526 / **0.608** | 5.81 / 5.54 |

(b) 有真值：生成片段的第 30 到 62 幀即真值，輸入是其 bicubic 一半，每種方法復原它（`h3_vsr_run`；Real-ESRGAN 透過應用，從輸入的 x264 crf 6 編碼）。這裡 4x 再 1/2 在 544x960 也放得下（1088x1920 中間結果）。

| 真值 | 變體 | PSNR | LPIPS↓ | 閃爍 | 人臉 PSNR | 人臉 LPIPS↓ | 人臉 MUSIQ | 人臉 MANIQA |
|---|---|---|---|---|---|---|---|---|
| 544x960 | Lanczos / Real-ESRGAN | 43.09 / 37.01 | **0.052** / 0.080 | 3.31 / 3.46 | 40.86 / 35.21 | **0.070** / 0.090 | 52.9 / 65.5 | 0.408 / 0.445 |
| 544x960 | SwiftVR 視窗 / 稠密 | 31.55 / 31.70 | 0.119 / 0.115 | 4.13 / 4.07 | 30.25 / 30.39 | 0.143 / 0.141 | 71.0 / 70.4 | 0.513 / 0.518 |
| 544x960 | SwiftVR 4x 再 1/2 | 33.98 | 0.107 | 3.98 | 32.51 | 0.110 | **71.7** | **0.604** |
| 256x448 | Lanczos / Real-ESRGAN | 39.25 / 34.13 | 0.084 / 0.094 | 3.21 / 3.49 | 37.60 / 32.97 | 0.100 / 0.100 | 49.5 / 59.8 | 0.446 / 0.469 |
| 256x448 | SwiftVR 2x（視窗 = 稠密） | 30.01 | 0.102 | 4.21 | 28.79 | 0.095 | 69.8 | 0.564 |
| 256x448 | SwiftVR 4x 再 1/2 | 33.28 | **0.057** | 3.81 | 31.92 | **0.060** | **72.3** | **0.602** |

在 1:1 裁剪上檢查（結果是否達到使用者樣圖中 SeedVR2 列的“毛孔可見”觀感）：
- **皮膚紋理**：SwiftVR 最清晰地畫出毛孔和水珠，並領先每一項無參考分數（人臉 MUSIQ 70 到 72；Real-ESRGAN 60 到 66；標準 50 到 57）。Real-ESRGAN 略微收緊現有形狀，不新增毛孔。標準和 MetalFX 保持柔和。
- **重畫**：544x960 時直接 2x SwiftVR 重畫了眼部區域：睫毛改變形狀，源沒有的淚溝線出現，眼下的皮膚出現同心波紋（在真實工作流 (a) 和 (b) 中都可見，稠密注意力下也一樣）。4x 再 1/2 保持眼睛形狀接近真值並消除波紋，殘留淡淡的淚溝線。Real-ESRGAN 和 Lanczos 不改變形狀。
- **4x 再 1/2 換來什麼**：544x960 時人臉 LPIPS 0.143 -> 0.110，PSNR +2.3 dB，閃爍 -4%；256x448 時人臉 LPIPS 0.095 -> 0.060；無參考分數不下降。對樣圖這樣的皮膚特寫，4x 再 1/2 勝過直接 2x。但在 544x960 時應用的 4x 路徑裝不進記憶體（8.4 Mpx 中間結果）；(b) 能裝下只是因為它的輸入是一半。
- **保真度**：對真值 Lanczos 最好，SwiftVR 的 PSNR 低 8 到 12 dB。選擇取決於目的：標準用來按原樣放大生成幀，SwiftVR 用來展示毛孔和水珠。

結論：最接近樣圖 SeedVR2 列的紋理來自 SwiftVR，最好是 4x 再 1/2。為了讓該路徑在 544x960 及更大的生成影片上工作，實現了下面的分瓦片。

**空間瓦片（2026-10-29，M5 24 GB，int8）。** 當分段的估算超過 GPU 建議工作集的 90%（本機 19.07 GB）時，引擎把每幀在 32 px 網格上分成相等的瓦片（至少重疊 128 px），用各自的 ReAE 狀態和 DiT 前向復原每個瓦片，並用線性斜坡混合（按軸歸一化使權重和為 1；`h3_vsr_tile_plan_build` / `h3_vsr_tile_weights`，kernel `h3_vsr_tile_accumulate_f32`；`h3_vsr_check_requirements` 報告網格）。估算加入了每個瓦片的 ReAE 狀態（約每像素 210 B）和 F32 合成幀。順帶修復了一個洩漏：`decoded` 每個分段被分配兩次（1920x1088 時每分段約 0.7 GB；一次執行中常駐集從 10.6 增長到 12.1 GiB）。

| 情況 | 網格 | 估算 | 峰值活躍 | 第一個分段 | 之後 | 備註 |
|---|---|---|---|---|---|---|
| 544x960 -> 2176x3840（4x） | 自動 = 2 x 2 個 1152x1984 | 16.4 GB | 16.0 GiB | 44 s | 約 40 s | 1 x 3（2176x1376）估算 18.6 GB 並被跳過；強制時峰值 17.4 GiB，速度相同 |
| 272x480 -> 1088x1920 | 一個 | 11.5 GB | 11.7 GiB | 9.7 s | 8.2 s | 修復洩漏後三個分段峰值相同 |

質量（gt-large，272x480 -> 1088x1920 -> 1/2 對真值）：一個瓦片 PSNR 33.98 / 人臉 LPIPS 0.110 / 人臉 MUSIQ 71.7；強制 2 x 2 為 33.88 / 0.108 / 71.2。分瓦片與單瓦片輸出相差 40.9 dB（2 x 2）到 44.7 dB（2 x 1），差異均勻分佈在每條帶 1-2/255，而非集中在重疊處。544x960 的 4x 幀（上述自動網格）在全尺寸下檢查：重疊帶（臉頰、嘴角）沒有線條或臺階。應用的路徑（分瓦片 4x 再 Lanczos 1/2）與直接 2x 對比，無真值，同一人臉裁剪：人臉 MUSIQ 55.4 -> 57.3，MANIQA 0.389 -> 0.448，人臉閃爍 6.09 -> 5.69；直接 2x 的眉毛重畫（多出的深色毛髮）經 4x 後更接近源。

透過應用 API（方法“SwiftVR 4x 再縮小” = `swiftVRFourX`，它取代了早先的開關；`HalvingChunkScaler`：分瓦片 4x，然後標準縮放），這個 544x960、121 幀的片段用了 243 s（直接 2x 為 42 s：約 5.5 倍）。第一次執行與一個重型分析指令碼共享機器，用了 15 分鐘，因此應把 GPU 和 RAM 留給它。合成測試：`tests/test_vsr_session.c`（強制 2 x 2 執行確定性地返回每一幀，與單瓦片執行相差 26 dB，放不下的網格被拒絕）和 `tests/test_vsr.c`（佈局與權重和）。

### 附錄 A.4：Open-H3 重新生成的門控實驗（2026-10-31，M5 24 GB，分支 regen-api）

§11.3 的門控實驗已執行。實現（從 main 開出的分支 `regen-api`）：(1) `h3_params.initial_latent_path` 和 `video_sigmas[]`（起始潛變數和任意 σ 列表；潛變數檔案的音訊固定為乾淨並透傳），(2) `h3_latent_upscale.c`（LBH 3D-conv 潛變數放大器，與作者節點在 fp32 下一致到 122–126 dB，相對 L2 2e-6；960×544 × 37 個潛變數幀 → 1344×768 用 19 s，峰值 5.8 GB），(3) LoRA 載入器中的 AdaLN 曲線分支支援（`adaln_proj.linear` 的 `lora_A/B` 和 NVIDIA 的 `curve_A/B` 作為 `B·A` 加到曲線型檢查點的 [96768, 8] 投影上；`H3_LORA_NO_ADALN=1` 禁用它），(4) CLI 的 `H3SPIKE_INITIAL_LATENT` / `H3SPIKE_SIGMAS` / `H3SPIKE_LORAS`、`h3_latent_upscale` 和 `tools/dump_latent_upscaler_fixture.py`。

**已驗證的事實**

- 潛變數歸一化：作者節點的 24 個 `LATENTS_MEAN/STD` 值與 VAE 配置的 `latents_mean/std` **完全相同**（差 0）。ComfyUI 的 H3 潛變數（`samples`）是經 VAE 封裝歸一化的 DiT 空間潛變數；節點在送入網路前再次應用同樣的常量，並對輸出反歸一化。NVIDIA 的流水線也把歸一化潛變數交給節點，因此行為相同。本移植對 `.h3lt` 潛變數做同樣的事。
- **Sharp AdaLN 曲線分支是空的。** 在 LMS Sharp v1.0 LoRA 檔案和 NVIDIA 的 `sharp_curve_branches.safetensors` 中，所有 50 個塊的 `B` 都恰好為零（`A` 非零，最大 0.354）。因此有無它們輸出相同（此處確認逐位相同），在已釋出的流水線中它們也是恆等。§11.3-5 的條件（“絕不要憑無分支變體否定”）因分支無效果而滿足。
- Kijai 的 refiner LoRA（秩 384，BF16，ComfyUI 佈局，QKV 融合，FC1 對半交換）、LightX2V Turbo v1.2 和 LMS Sharp r64 透過現有載入器落到 312 個 linear 上。
- H3 在 1344×768 × 124 幀（37 個潛變數幀，約 37k token）、int8 快取模式：**每 DiT 步 282 s**，VAE 解碼 181 s。3 步重新生成需 1027–1087 s，三個 LoRA 時峰值佔用 14.3–15.4 GB，不帶時 8.9 GB。

**條件**：應用的活動模型（MiniMax-H3 GGUF，Q4_K 剪枝，曲線型 AdaLN），int8 快取模式，種子 1。兩個草稿：“osaka”（960×544 × 124 幀，抽象數字動態圖形，既有生成的潛變數）和“face”（1024×576 × 124 幀，皮膚評估中的女性溼發特寫，Turbo 4 步，503 s）。目標 1344×768。A = 潛變數放大 → 在 σ 0.909375/0.857143/0.666667/0 處 3 步，LoRA = refiner r384 + Turbo v1.2 + LMS Sharp r64。B = SwiftVR 2x（int8，視窗注意力）→ Lanczos 到 1344×768（69 s）。C = 草稿用 Lanczos 縮放到 1344×768。指標來自 `tools/quality_metrics.py`（保真度是“與縮放後草稿的接近度”，以 C 為參考，MUSIQ/MANIQA 為無參考，閃爍是相鄰幀平均絕對差，人臉為裁剪 380,220,560,320）。

| osaka | 相對 C 的 PSNR | LPIPS | 閃爍 | MUSIQ | MANIQA | 時間 |
|---|---:|---:|---:|---:|---:|---:|
| C 普通縮放 | — | — | 7.04 | 44.6 | 0.282 | — |
| B SwiftVR | 29.9 dB | 0.22 | 5.58 | 51.3 | 0.359 | 163 s（與 A2 同時執行） |
| A0 無 LoRA，3 步 | 22.6 dB | 0.42 | 8.9 | 44.2 | 0.248 | 1036 s |
| A1 refiner+Turbo+Sharp | 20.0 dB | 0.51 | 14.1 | 51.2 | 0.281 | 1032 s |

| face | 相對 C 的 PSNR | LPIPS | 閃爍 | MUSIQ | MANIQA | 人臉 LPIPS | 人臉 MUSIQ | 人臉 MANIQA | 時間 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| C 普通縮放 | — | — | 6.26 | 68.5 | 0.262 | — | 65.3 | 0.394 | — |
| B SwiftVR | 30.8 dB | 0.126 | 6.52 | 76.6 | 0.361 | 0.162 | 70.8 | 0.489 | 69 s |
| A1 refiner+Turbo+Sharp（3 步） | 21.5 dB | 0.275 | 7.05 | 74.0 | 0.328 | 0.291 | 69.1 | 0.501 | 1027 s |
| A1 無分支 | 與 A1 逐位相同 | | | | | | | | 1087 s |
| A2 同樣 LoRA，從 σ 0.7 起 2 步 | 24.9 dB | 0.167 | 6.83 | 71.7 | 0.299 | 0.201 | 65.8 | 0.462 | 894 s（與 B 同時執行） |
| A3 refiner + Turbo（無 LMS，3 步） | 22.3 dB | 0.251 | 6.52 | 72.3 | 0.318 | 0.276 | 66.5 | 0.485 | 986 s |
| A4 僅 refiner（3 步） | 22.6 dB | 0.283 | 5.36 | 68.3 | 0.335 | 0.333 | 63.8 | 0.492 | 1060 s |

**目視**：A 重畫細節而保持構圖和運動（osaka 中的接線圖與文字串；face 中的睫毛、毛孔和皮膚顆粒）。原本存在的細節在過程中被替換（左眼下的水珠消失）。B 在保持原細節的同時銳化，皮膚顆粒充足。osaka 中 A 的閃爍翻倍：σ 0.909 的重畫表現為閃爍。

**決策（§11.3-5 的標準）**：在 1344×768 上，A 在人臉和皮膚上沒有明顯優於 B（SwiftVR）。B 領先無參考指標（MUSIQ 76.6 vs 74.0，MANIQA 0.361 vs 0.328，人臉 MUSIQ 70.8 vs 69.1），A 僅在人臉 MANIQA 上略勝（0.501 vs 0.489），B 在保真度和閃爍上明顯更好，時間相差 15 倍。A2（從 σ 0.7 起 2 步）更接近草稿（LPIPS 0.167），但無參考指標進一步下降（MUSIQ 71.7，人臉 65.8），仍低於 B。osaka 上 B 的 MUSIQ 與 A1 相當（51.3 vs 51.2），並在 MANIQA、保真度和閃爍上領先。Sharp 分支是恆等，因此條件 2 成立。**所以不推進 1080p / 2K 工作（查詢分段和稀疏注意力）。** 重新生成作為獨立的“重畫同一構圖的細節”功能（完成 768p 草稿）可能仍有價值，而非作為放大器；是否產品化是另一個決策。

**許可證乾淨的配置（2026-11-01 重跑，附錄 A.5 第 1 步）**：不帶 LMS Sharp 時，A3（refiner + Turbo）比 A1 更軟（MUSIQ 74.0 → 72.3，人臉 69.1 → 66.5），閃爍更少（7.05 → 6.52）。僅 refiner（A4）在 3 步內不產生細節（MUSIQ 68.3 = C，人臉 63.8 低於 C），這讀作“少步設定依賴 Turbo”，而非“refiner 沒有價值”。已釋出配置的銳度一部分來自 LMS 的 linear 層 LoRA（非零）。因此在許可權可追溯的配置（refiner + Turbo）中，與 SwiftVR 的差距擴大（MUSIQ 72.3 vs 76.6，人臉 66.5 vs 70.8）。把 SwiftVR 固定到 Apache-2.0 時代的修訂（附錄 A.5）是優先順序更高的產品工作。

**未驗證／未決**：起始 σ 0.8、4x 等價對比、其他主體（毛皮、文字）、與 NVIDIA 合併 FP32 LoRA（秩 576）的差異、使用者的盲看、M1–M4 在 1344×768 的時間（在 M1–M4 等價路徑上，`H3_NAX=0` 配 SSD 流式，潛變數放大器與 M5 路徑逐位相同，帶三個 LoRA 和曲線分支的重新生成 API 在 256² 執行；兩者都已檢查）。未為潛變數放大器加入合成權重的 `make test` 用例（只有真實權重參考對比）。

**作為選項釋出（2026-11-01，分支 seedvr2-tier）**：儘管有上述決策，重新生成仍在 Enlarge Video 中作為“Open-H3 重新生成（由 H3 重畫，最高 1344×768；非常慢，實驗性）”提供，用於決策留下的“重畫同一構圖的細節”用途，採用許可證乾淨的配置（refiner + Turbo v1.2，無 Sharp）。已構建：`h3_lora_extract.c`（附錄 A.5 第 3 步：在裝置上把 NVIDIA 合併 FP32 檔案的秩 0–383 切成 BF16，4.15 GB，在 `make test` 中用合成合併測試）、`h3_latent_file_info`、`initial_latent_path` / `video_sigmas` 的 Swift 橋接、`H3LatentUpscaler` / `H3LoRAExtract`、`OpenH3Regenerate.swift`（尺寸：倍率尺寸取整到 32 的倍數，並沿寬高比降到 768×1344 畫布，輸出即畫布；引擎的渲染加宿主放大路徑需要精確寬高比的渲染畫布，而 1920×1088 只能從 960×544 得到，因此不使用）、帶 MiniMax H3 Community License 宣告的設定面板、固定修訂的 SHA-256 校驗、合併檔案的提取與刪除、存在時從 LoRA 資料夾取 Turbo。只有擁有完整長度自身潛變數的項目片段才符合條件。`TECHNICAL.md` 的“Regeneration on H3's own canvas”有細節。在應用中測量（M5 24 GB，int8 快取模式）：256×256 × 39 幀 → 512×512 用 1:25，672×384 × 56 幀 → 1344×768 用 5:36（面板按本附錄的幀 × 像素估算，後者為 7:43）。小尺寸時重畫可能改變物體（紅球變成蘋果）；1344×768 時構圖如本附錄所述保持。

### 附錄 A.5：哪些版本、在哪些許可證下（2026-11-01 檢查）

為了把 Open-H3 視為“也可以商業選擇”的選項，§11.4 的方針（顯示實際獲取版本所附的許可證）已從一手來源確定下來。判斷屬於使用者和律師；這裡記錄已核實的事實及其隱含的實現方針。

| 資產 | 版本 | 宣告的許可證 | 與本地檔案的關係 |
|---|---|---|---|
| SwiftVR 權重（transformer 20.0 GB、reae、prompt_embedding） | HF `H-oliday/SwiftVR`。權重上傳於 2026-06-02/06-08。README 在修訂 `5e89ae51d1`（2026-09-24）之前宣告 `license: apache-2.0`；在 `a0b09461bd`（2026-10-10）改為 Research License | 現在：SwiftVR Research License 1.0（2026-10-10 生效；商業使用需事先書面授權）。**第 14 條“Historical Releases”**：“先前以 Apache License 2.0 釋出的模型版本仍受 Apache License 2.0 約束。本許可證中的任何內容都不會追溯撤銷先前許可證有效授予的權利。” README 也這樣說 | 三個檔案的 SHA-256 在 `5e89ae51d1`（Apache-2.0 時代）和當前 main 上是**相同的 LFS 物件**（transformer `f7ade5b8…`、reae `c915205d…`、prompt `cc4cf7b9…`）。2026-10-29 獲取的本地副本具有相同雜湊，即與 Apache-2.0 下發布的版本逐位元組相同 |
| LightX2V Turbo v1.2（`minimax_h3_fl2v_turbo_4step_v1.2_768p_bf16.safetensors`） | HF `lightx2v/Minimax-h3-Turbo`。檔案上傳於 2026-09-04。README 從 `3ec17a324c`（2026-09-10，Open-H3 固定的修訂）到 `a29e57d195`（2026-10-16）宣告 `license: apache-2.0`；從 `9bc1f3c040`（2026-10-19）起無宣告，無 LICENSE 檔案 | Apache-2.0（該修訂的宣告）。當前 main 無宣告 | 本地檔案的 SHA-256 `c3d4a2cf…` 等於該修訂的 LFS 物件和 Open-H3 `lora_config.json` 中記錄的雜湊 |
| Open-H3 refiner LoRA（合併 FP32 12.5 GB；refiner 源 8.30 GB） | HF `Efficient-Large-Model/Open-H3-Regenerate-2K` | MiniMax H3 Community License（與基礎模型相同）。合併的 Turbo 和 LMS 部分“遵循各自的許可證” | 未獲取合併檔案。實驗使用 Kijai 的秩 384 提取（無宣告） |
| 潛變數放大器 | HF `LBH-123-AI/Minimax_h3_latent_Upscaler` / GitHub | Apache-2.0（HF 和 NVIDIA 的捆綁副本）/ MIT（GitHub） | 已獲取（NVIDIA 的副本，691 MB） |
| LMS Sharp r64 | HF `Alissonerdx/Minimax-H3-ComfyUI` | `LICENSES.md` 只涵蓋 Character Swap / Motion Transfer 許可證，未提及 Sharp → 未確認 | 排除在預設配置之外 |
| MiniMax H3 本身 | HF `MiniMaxAI/MiniMax-H3` | MiniMax H3 Community License：地域為全球但不含歐盟、英國、韓國和美國；年收入超過 2000 萬美元需單獨授權；商業 UI 上顯示“MiniMax H3”和“Powered by MiniMax H3”宣告；不得在地域外使用或展示，包括 Outputs（V.4）；對讓他人生成 Outputs 的服務有保障義務（V.5） | 應用現有宣告適用於此 |

**實現方針**

1. 從**固定的 Apache-2.0 時代修訂（`5e89ae51d1`）**下載 SwiftVR，而非當前 main；獲取時校驗並記錄三個檔案的 SHA-256，並顯示該版本的 Apache-2.0 許可證和 NOTICE（Apache-2.0 的宣告和變更標註條件仍然適用）。沒有理由切換到 Research-License 副本：物件完全相同。
2. 以同樣方式記錄 Turbo v1.2 的依據（修訂 `3ec17a324c` 和 SHA-256）。應用使用使用者新增的 LoRA，因此把該依據附到庫的顯示中。
3. 若 Open-H3 成為選項，透過**在裝置上從 NVIDIA 的合併 FP32 檔案提取秩 0–383** 獲得 refiner 部分（Kijai 的後設資料命名相同範圍）。提取不產生許可權，因此保留清單，記錄源修訂、SHA-256、提取範圍、縮放和許可證文字，並顯示 MiniMax H3 Community License（及其條件）。大小：BF16 約 4.15 GB（8.30 GB FP32 的一半；早先 3.4 GB 的估算有誤）。
4. 絕不顯示“可商業使用”。顯示每個資產的許可證名稱和條件（地域、收入、宣告），並同時保留生成源片段的模型和 LoRA 記錄。

**實現（2026-11-01，分支 `swiftvr-apache-pin`）**：方針 1 和 2 已進入應用。`SwiftVRModel`（`SwiftVRModelSetup.swift`）把下載固定到修訂 `5e89ae51d17b564b40cb14029002b48a83c2ff50`，拒絕 `lfs.oid` 與固定值不同的 Hugging Face 列表，下載後對每個檔案做雜湊並與固定 SHA-256 比較（不同的檔案會被刪除：基於大小的續傳否則永遠無法修復它），並在權重旁寫入 `H3VSR_PROVENANCE.json`（倉庫、修訂、宣告、每個檔案的 SHA-256 和大小、檢查時間）和 Apache License 2.0 文字（該修訂 README 指向的 GitHub LICENSE，提交 `6f54009b`，SHA-256 `3c4b0667…`；Hugging Face 修訂沒有 LICENSE 檔案）。設定面板連結宣告 README、Apache-2.0 文字和當前 Research License（第 14 條），顯示來源和檢查行，併為從未檢查過的已轉換安裝提供“對照源檢查”。`GET /api/upscalers` 返回 `revision`、`declared_license`、`verified` 和 `verified_at`；`POST /api/upscalers/swiftVR/setup` 啟動同一鏈路。`commercial_use_allowed` 已從引擎的 `h3_vsr_info` 移除（引擎不判斷許可證）。Turbo v1.2 由 LoRA 庫按 SHA-256 `c3d4a2cf…` 識別（只對大小匹配的檔案做雜湊），並顯示“記錄來源：lightx2v/Minimax-h3-Turbo 修訂 3ec17a32（2026-09-10）……該修訂的 README 宣告 Apache-2.0……當前版本無宣告”（`ModelLibrary.knownLoRAProvenance`；`GET /api/loras` 中的 `sha256` 和 `provenance`）。UI 中方法名裡的“research”已去掉。

### 附錄 A.6：SeedVR2-3B（MLX-Swift 移植，INT8）門控實驗（2026-11-01，M5 24 GB）

**原因。** 一個提案：提供兩個層級，SwiftVR（標準、快）和 SeedVR2-3B INT8（高質量、慢），後者透過 `xocialize/seedvr2-mlx-swift`（MLX-Swift，無 Python，INT8 約 4 GB，Apache-2.0）引入，而無需完整移植。用附錄 A.4 的人臉片段評估：先看一手來源，再在本 Mac 上測量。

**一手來源。**

| 項目 | 已確認的內容 |
|---|---|
| SeedVR2 本身 | `ByteDance-Seed/SeedVR2-3B`：HF tag `license:apache-2.0`；GitHub README 說“SeedVR and SeedVR2 are licensed under the Apache 2.0”。其 Limitations：對輕度退化的輸入（例如 720p AIGC 影片）傾向於過度生成細節和過度銳化，尤其是在小解析度（480p）下。官方推理：一塊 H100-80G 上 100×720×1280 |
| INT8 權重 | `mlx-community/SeedVR2-3B-mlx-int8`（2026-06-06，tag apache-2.0，`pipeline_tag: image-to-image`）：transformer 4.22 GB + VAE 0.50 GB + pos_emb，int8 組 64。三個檔案的 SHA-256 與 HF LFS id 匹配（`4f0d2b37…`、`a2efbfb3…`、`d2e06cad…`）。儲存在 `~/models/seedvr2/` |
| MLX-Swift 移植 | `xocialize/seedvr2-mlx-swift`：1 星，最後推送 2026-06-15，**無 LICENSE 檔案**（README 和 SPDX 頭寫 MIT），固定到 mlx-swift 0.31.x。其 oracle 是 mflux 的 SeedVR2，一個**靜圖**放大器。API 是 `upscale(processedImage: [B,3,H,W])`（一幀），條件 mask 也是一幀，VAE 解碼不分瓦片，預處理、分瓦片和顏色校正留給宿主。僅對 T=1 在 CPU 上驗證過一致性。捆綁的 CLI 只檢查權重能否載入。構建需要 Xcode 的 Metal Toolchain（839 MB 元件，本 Mac 沒有） |
| 提案引用的測量 | `lpalbou/mlx-gen` 的報告（Python、MLX、MIT、需要 ffmpeg）。M4 Max 128 GB、384×288、121 幀、1x：SwiftVR 11.5 s，3B 471 s（MLX 峰值 57.9 GB），7B 459 s。M5 Max 128 GB、320×240、149 幀：3B 1x 71 s / MLX 峰值 14.6 GB；**3B 2x（640×480 輸出）539 s / MLX 峰值 34.4 GB / 最大 RSS 27.4 GB**。提案的“2x 時 34.4 GB”是 640×480 輸出；本方案的 1344×768 有 3.4 倍像素。mlx-gen 拒絕小於 29 幀的分段，並自報 480×360 的 1x 每分段約需 70 GB |

所以不存在“原生 Swift 影片 SeedVR2”。只有一個僅靜圖路徑被驗證過的 Swift 移植，以及一個記憶體數字假設 128 GB 機器的 Python 影片實現。

**本 Mac 上的測量（M5 24 GB，INT8，為移植加入評估驅動 `seedvr2-frames`）。**

| 實驗 | 結果 |
|---|---|
| 一次一幀（T=1，移植驗證過的路徑），1344×768，124 幀，種子 42 | **每幀 19.6 s**（編碼 4.7 + DiT 4.1 + 解碼 10.8），124 幀共 **40.7 分鐘**。GPU 峰值 13.7 GB，程序峰值佔用 16.8 GB（MLX 快取限制為 2 GB；不限制的試驗中為 18.8 GB）。同一輸入上 SwiftVR 用 69 s，Open-H3（A1）1027 s |
| 5 幀分段（T=5），672×384 | 機械上能跑，但解碼 2 個潛變數幀返回 **8 幀**（應為 4(T'−1)+1 = 5）：移植的 VAE 時間軸（因果首幀）未驗證，哪個輸出幀對應哪個輸入也未定義。GPU 峰值 18.0 GB，每 5 幀 25 s（解碼 17.5 s）。1344×768 有 4 倍像素，所以**即使 5 幀分段也裝不進 24 GB** |
| 顏色校正 | 輸出比輸入更暗更紅（平均亮度 85 vs 92）。也測量了帶移植的 LAB 小波顏色遷移（mflux 的預設後處理）、以輸入為風格的版本 |

指標（附錄 A.4 的人臉集；保真度相對普通縮放 C，人臉為 380,220,560×320 裁剪）：

| 變體 | PSNR | LPIPS↓ | MUSIQ | MANIQA | 閃爍 | 人臉 PSNR | 人臉 LPIPS↓ | 人臉 MUSIQ | 人臉 MANIQA | 時間 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| C 普通縮放 | — | — | 68.5 | 0.262 | 6.26 | — | — | 65.3 | 0.394 | — |
| B SwiftVR | 30.8 | 0.126 | **76.6** | 0.361 | 6.52 | 29.3 | **0.162** | 70.8 | 0.489 | 69 s |
| A1 Open-H3（3 個 LoRA） | 21.5 | 0.275 | 74.0 | 0.328 | 7.05 | 22.4 | 0.291 | 69.1 | 0.501 | 1027 s |
| D SeedVR2-3B int8，逐幀 | 22.5 | 0.171 | 75.4 | **0.377** | 6.92 | 21.6 | 0.217 | 70.7 | **0.571** | 2443 s |
| D + LAB 顏色遷移 | 25.8 | 0.157 | 75.3 | 0.373 | 6.69 | 25.4 | 0.203 | 71.5 | 0.565 | +24 s |

目視（第 60 幀，`seedvr2-eval/cmp4_*.png`；從左到右 C、SwiftVR、SeedVR2、SeedVR2 + 顏色遷移）：SeedVR2 **把眼睛畫得更大**（更大的虹膜、像化妝一樣濃密的長睫毛），**在眼下憑空造出源沒有的皺紋紋理**，擦掉臉頰的雀斑換成油光皮膚，並把膚色推向橙色和紅色（顏色遷移恢復了色調，而非紋理）。水珠保留，甚至被強調。這正是官方 README 警告的行為：對輕度退化的輸入過度生成細節，而本方案的輸入（乾淨的 AI 渲染，被放大）正是這種情況。SwiftVR 在相同位置銳化，同時保持源的形狀（眼睛大小、雀斑）。

**決策。** **暫不採納**，理由有三。(1) 提案所依賴的“原生 Swift SeedVR2”只有靜圖：沒有影片路徑（時間 VAE、分段、分瓦片），無論驗證與否。寫一個並與官方實現核對，工作量相當於 SwiftVR 移植（§6）。(2) 在 24 GB 上，即使驗證過的逐幀路徑在 1344×768 也需要 16.8 到 18.8 GB 佔用和 40 分鐘（SwiftVR 的 35 倍），多幀分段裝不下。(3) 質量並未成為“比 SwiftVR 更保持素材自然的高質量模式”。無參考分數相當（MUSIQ 75.4 vs 76.6，MANIQA 更高），但它改變人臉身份（眼睛大小、雀斑、皺紋），在保真度上遠落後於 SwiftVR。提案所希望的特性——保留源的紋理——出現在退化的真實素材上，而非本方案的輸入上。

重新考慮的條件：在 Apple Silicon 上**作為影片**驗證過的實現（5 幀或更多分段在 1344×768 下裝進 24 GB，時間 VAE 與官方一致），或目標變為復原退化的真實素材。即使那時，採用 `seedvr2-mlx-swift` 也意味著解決其缺失的 LICENSE 檔案和 mlx-swift 依賴（構建需要 Metal Toolchain；偏離應用的 C/Metal 設計）。權重的 Apache-2.0 已確認；許可證不是障礙。

遺留：`~/models/seedvr2/SeedVR2-3B-mlx-int8` 中的 INT8 權重（4.7 GB，已記錄 SHA-256）、移植的克隆和評估驅動（臨時），`~/Documents/work/h3c/seedvr2-eval/` 中的輸出和對比圖（人臉片段留在本地）。本 Mac 上安裝了 Xcode 的 Metal Toolchain（839 MB）。

### 附錄 A.7：引擎中的 SeedVR2-3B（2026-11-01，M5 24 GB，分支 seedvr2-tier）

**原因。** 看了附錄 A.6 的幀後，使用者認為 SeedVR2 對細節（睫毛、虹膜、毛孔）的渲染優於 SwiftVR。障礙是時間、記憶體和缺失的影片路徑，而非質量，因此 SeedVR2-3B 在引擎中（`h3_seedvr2.c`）實現為逐幀、細節優先的方法，標記為實驗性：“SeedVR2（AI 超解析度，細節優先；非常慢，實驗性）”。

**已構建的內容。**

| 部分 | 方式 |
|---|---|
| 權重 | 按原樣讀取 MLX affine 8 位匯出（`mlx-community/SeedVR2-3B-mlx-int8`，修訂 `9dbcb304`，2026-06-06，模型卡 `apache-2.0`；上游 ByteDance-Seed Apache-2.0）：每 64 組 `w = scale * q + bias`（每個 uint32 四個值，F16 scale 和 bias），載入時在 GPU 上反量化為 BF16（`h3_sv2_dequant_q8_bf16`，1.5 s，6.5 GB 常駐）。無快取檔案。共享塊的文字副本不載入。VAE 的 F16 權重轉為 F32 |
| 常量 | t = 1000 的時間嵌入（正弦 → 兩個 SiLU linear → 15360）在宿主上執行一次；每個塊的六個調製向量（emb + 其 `ada.params_*`）和輸出調製是 F32 向量。`txt_in(pos_emb)` 在 GPU 上執行一次 |
| Transformer | 32 個塊（10 個雙流、22 個共享，最後一個不處理文字），BF16 行：`rms_mod`（RMSNorm × scale + shift）、融合 QKV linear、一個 kernel gather 每個視窗的行、按頭對 q/k 做 RMS 歸一化並旋轉（視窗相對 3D RoPE：21 個頻率 × 3 軸，文字位置 = token 索引，影片時間位置 = 58）、按等視窗長度類批次 SDPA（視窗最多 15×27 token 加 58 個文字 token）、文字 token 的輸出跨視窗平均、SwiGLU 6912 經現有融合 MLP 圖。patch 順序 (ph, pw, c) 和 unpatch 順序在宿主上打包（潛變數很小） |
| 視窗劃分 | mflux 的規則（token 網格縮放到 45×80，3×3 視窗，奇數塊半視窗移位，Python 的截斷 `int()`），由 `tests/test_seedvr2.c` 對從參考程式碼生成的列表檢查：512×288 4/4 視窗，672×384 4/9，1344×768 16/16，1920×1088 25/30 |
| VAE | 一幀（T = 1）：每個因果 3D 卷積的時間 tap 看到同一幀，因此 (O, kt, kh, kw, I) kernel 在載入時對 kt 求和為 2D OIHW kernel；下采樣器的 stride-2 tap 和 Upsample3D 的 1×1 擴充套件（保留時間切片 0）同樣處理。F32 channels-last，padding 在 MPSGraph 卷積內（`h3_gpu_conv2d_padded_f32`），GroupNorm + SiLU 在輸入不再需要處原地，最佳適配緩衝池 |
| 流水線 | GPU 上的 PIL bicubic（a = −0.5，半像素中心）到輸出尺寸，黑色填充到 16 的倍數，編碼（× 0.9152），`[noise, latent, mask]`，t = 1000 處一個速度，`z = noise − v`，解碼，裁剪，以及參考的小波（5 級）+ 從輸入做 L*a*b* 直方圖遷移（宿主上 4096 桶 CDF 匹配，LUT 在 GPU 上應用）。噪聲每個影片一個種子，每幀相同 |
| 應用 | `VideoUpscaler.seedVR2`、`SeedVR2ModelSetup.swift`（固定修訂、列表檢查和下載後 SHA-256、`H3VSR_PROVENANCE.json`、上游 LICENSE 文字）、模型管理器行、`GET /api/upscalers` 欄位、`POST /api/upscalers/seedVR2/setup`、字串、指南、宣告 |

**一致性**（`tests/test_seedvr2.c` 對 MLX-Swift 移植在 512×288 幀上的 dump，移植本身與 mflux 一致性鎖定）：

| 階段 | 結果 |
|---|---|
| 編碼器 stage 0–6 | conv_in 73 dB，然後在原始塊輸出上 43.5 / 32.6 / 20.6 / 19.5 / 16.2 dB（相對 RMS 0.2–0.4 %；參考在每個 GroupNorm 後轉為 bf16，本引擎保持 F32），潛變數 45.7 dB |
| Transformer | block 0 51 dB；32 個 BF16 塊後預測相對 RMS 1.3 %（33.9 dB） |
| 解碼器（在參考潛變數上） | 67.6 dB |
| 顏色遷移 | 67.5 dB |
| 從本引擎自身各階段得到的整幀 | 顏色遷移前 52.4 dB，後 53.1 dB |

途中發現的 bug，值得記住：張量在 `h3_gpu_submit` 之前釋放會被 GPU 讀成零（編碼器的輸入）；`h3_gpu_linear_bf16` 需要 BF16 bias（F32 bias 改由 `bias_gate_add` 相加）；MLX 在 safetensors 中寫 `"__metadata__": null`（解析器現在接受）；`h3_gpu_tensor_write_bf16` 拒絕 I8 張量（幀用 `from_i8` 上傳）。

**速度與記憶體（M5 24 GB，672×384 → 1344×768，附錄 A.4 的人臉片段）。**

| 指標 | 值 |
|---|---|
| 每幀，穩態 | **6.1 s**：編碼 1.3–1.4 s，transformer 1.9 s，解碼 2.8 s（GPU 同步的階段時間；transformer 受每幀約 800 次 MPSGraph 操作的編碼限制，而非 GPU；VAE 的 MPSGraph F32 卷積執行在 3–4 TFLOP/s） |
| 124 幀 | 888 s（`make test` 共享 GPU 時每幀 7.2 s）；A.6 的 MLX-Swift 移植用了 2443 s |
| 峰值活躍 GPU 記憶體 | 10.9 GiB（權重 6.5 GB；解碼器在 768×1344 的 256 通道階段約持有三個 1.06 GB 的 F32 平面） |
| 模型載入 | 從頁快取 1.5 s（4.2 GB transformer 檔案逐塊讀取並反量化） |

人臉集上的指標（保真度相對普通縮放 C，人臉為 380,220,560×320 裁剪；重複 A.6 的行）：

| 變體 | PSNR | LPIPS↓ | MUSIQ | MANIQA | 閃爍 | 人臉 PSNR | 人臉 LPIPS↓ | 人臉 MUSIQ | 人臉 MANIQA | 時間 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| C 普通縮放 | — | — | 68.5 | 0.262 | 6.26 | — | — | 65.3 | 0.394 | — |
| B SwiftVR | 30.8 | 0.126 | 76.6 | 0.361 | 6.52 | 29.3 | 0.162 | 70.8 | 0.489 | 69 s |
| D 移植 + LAB 遷移（A.6） | 25.8 | 0.157 | 75.3 | 0.373 | 6.69 | 25.4 | 0.203 | 71.5 | 0.565 | 2467 s |
| **E 本引擎** | 26.0 | 0.151 | 76.1 | **0.378** | 6.87 | 25.7 | 0.202 | **72.3** | **0.569** | 888 s |

E 復現了移植的輸出（第 60 幀，`seedvr2-eval/cmp_engine_f60.png`：相同的睫毛、虹膜、毛孔和眼下紋理；顏色遷移到眼睛看也相同），無參考分數略好；與 SwiftVR 的保真度差距和 A.6 描述的身份變化不變，因為它們是模型本身的。閃爍略高於移植（6.87 vs 6.69）：逐幀方法，整個影片一個噪聲。

**決策。** 作為實驗性方法與 SwiftVR 並列釋出在分支上，面板中寫明時間和漂移。任何地方都不是預設。後續工作按預期收益排序：(1) M5 上 VAE 用 TensorOps tap 卷積（`h3_gpu_vsr_tapconv_bf16`，BF16 啟用）——編碼 + 解碼的 4.2 s 應降到約 1 s；(2) transformer 中更少的圖啟動（1.9 s 是 CPU 編碼）；(3) M5 上按行 int8 的 linear（質量待測：匯出已是 8 位）；(4) 人臉之外的片段（動漫、風景、暗部）再決定“細節優先”是否應成為預設；(5) 1920×1088 的記憶體（約 2 倍啟用，加權重 15 GB）和 16 GB Mac，目前 `h3_seedvr2_check_requirements` 會拒絕。

遺留：`~/Documents/work/h3c/seedvr2-eval/` 增加了 `cmp_engine_f60.png`、`metrics-E_engine_seedvr2.json`、`E_engine_seedvr2_1344x768.mp4` 和 512×288 參考輸入；移植的 dump 工具（`Sources/DumpRun`，帶 VAE 階段鉤子）在本會話的臨時克隆中，不屬於倉庫。

**速度工作（同一天，M5 24 GB，672×384 → 1344×768）。**

| 步驟 | 每幀 | 相對參考（512×288，整幀） | 峰值活動記憶體 |
|---|---:|---:|---:|
| 最初測量：F32 MPSGraph VAE、BF16 transformer | 6.1 s（編碼 1.4、DiT 1.9、解碼 2.8） | 52.4 dB | 10.9 GiB |
| VAE 使用 TensorOps BF16 網格（`h3_gpu_vsr_tapconv_bf16`、網格 GroupNorm、網格 shuffle；注意力塊仍為 F32） | 4.0 s（編碼 0.7、DiT 1.9、解碼 1.2） | 51.5 dB（編碼器 latent 40.6，而非 45.7 dB：BF16 啟用） | 9.5 GiB |
| 文字流 128 行，MLP 為兩個 linear + SwiGLU（每個 transformer linear 都走 direct TensorOps 核心；MPSGraph 啟動消失） | 4.0–4.15 s：DiT 受 GPU 限制為 1.9 s，而不是最初以為的編碼限制（現在每幀編碼 7 ms） | 51.7 dB | 9.5 GiB |
| Transformer linear 逐行 int8（`h3_gpu_quantize_weight_int8` 處理匯出的按組 8 位） | 3.2 s（DiT 1.2 s），常駐 3.3 GB | **41.8 dB**（DiT 預測相對誤差 5.1%；MLP 貢獻最大：保持 fc1/fc2 為 BF16 可得 47.6 dB，除注意力投影外全部保持可得 52 dB） | 6.5 GiB |

保留：網格 VAE 和 direct linear；int8 保持**關閉**（`H3_SV2_INT8=1` 或 `params.int8`），因為此方法存在的意義就是細節，而第二次量化會用 10 dB 換 0.8 s。NAX BF16 linear 的行拆分和 Morton 變體在 4032 行時沒有差別。池化網格緩衝區在 GroupNorm 後必須清零邊框行（歸一化只寫內部；第一次執行在新鮮的零緩衝區上僥倖透過，第二次讀到了垃圾填充，在 512 通道階段為 7%）。960×544 → 1920×1088：每幀 10.3 s（編碼 2.5、DiT 4.2、解碼 3.4），12.7 GiB。`h3_seedvr2_check_requirements` 現在按張量硬體估算每百萬像素 4.8 s 和 3 GB（無張量硬體為 15 s 和 4.5 GB），不含常駐權重。

**其他片段（附錄 A.3 的集合，每段 33 幀，從半尺寸輸入 2 倍放大，相同裁剪；standard = Lanczos，SwiftVR = int8 視窗注意力；保真度對照全尺寸源）。**

| 片段 | 變體 | PSNR | SSIM | LPIPS↓ | MUSIQ | MANIQA | 閃爍 | 人臉 PSNR | 人臉 LPIPS↓ | 人臉 MUSIQ | 人臉 MANIQA | 秒/幀 |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| anime-face 336×192→672×384 | standard | 34.9 | 0.965 | 0.087 | 52.7 | 0.284 | 4.10 | 31.2 | 0.131 | 31.1 | 0.245 | — |
| | SwiftVR | 25.6 | 0.853 | 0.103 | 73.4 | 0.432 | 5.59 | 22.2 | 0.113 | 50.2 | 0.355 | — |
| | SeedVR2 | 26.3 | 0.852 | 0.129 | **74.5** | **0.533** | 5.84 | 22.4 | 0.120 | **58.7** | **0.442** | 0.96 |
| face-photo-square 256→512 | standard | 35.8 | 0.962 | 0.105 | 69.2 | 0.351 | 1.21 | 34.5 | 0.081 | 39.9 | 0.351 | — |
| | SwiftVR | 29.3 | 0.898 | 0.079 | **78.4** | 0.548 | 1.33 | 26.6 | 0.077 | 57.7 | 0.508 | — |
| | SeedVR2 | 30.0 | 0.884 | **0.070** | 77.6 | **0.613** | 1.76 | 27.2 | **0.064** | 58.8 | 0.514 | 0.95 |
| face-photo-tall 512×896→1024×1792 | standard | 48.6 | 0.995 | 0.012 | 42.1 | 0.311 | 5.96 | 44.6 | 0.021 | 44.7 | 0.351 | — |
| | SwiftVR | 30.1 | 0.921 | 0.105 | 64.3 | 0.361 | 5.91 | 26.9 | 0.172 | 63.1 | 0.429 | — |
| | SeedVR2 | **34.3** | **0.935** | 0.108 | **69.4** | 0.361 | 6.51 | **30.3** | **0.142** | **68.3** | **0.471** | 8.5 |
| leopard-man 960×544→1920×1088 | standard | 48.4 | 0.993 | 0.014 | 42.5 | 0.193 | 4.23 | 44.2 | 0.012 | 51.4 | 0.366 | — |
| | SwiftVR | 28.8 | 0.850 | 0.265 | **70.9** | 0.296 | 5.45 | 25.1 | 0.263 | **75.6** | 0.507 | — |
| | SeedVR2 | **31.3** | **0.896** | **0.223** | 69.0 | 0.265 | 5.57 | **26.0** | **0.226** | 74.6 | **0.534** | 10.1 |
| face-real-webcam 800×544→1600×1088（真實） | standard | 48.3 | 0.994 | 0.015 | 33.5 | 0.220 | 0.99 | 48.5 | 0.015 | 40.1 | 0.208 | — |
| | SwiftVR | 29.6 | 0.923 | 0.158 | **64.8** | **0.367** | 1.42 | 30.3 | **0.130** | 59.3 | **0.309** | — |
| | SeedVR2 | **33.3** | **0.926** | 0.172 | 58.6 | 0.291 | 1.78 | **33.5** | 0.171 | 59.0 | 0.244 | 8.1 |

（三個大片段是把生成或拍攝的影片縮小一半得到的，因此普通縮放在那裡對源得到 48 dB：兩種 AI 方法都會重繪，按這個指標都會損失保真度，重要的是它們之間的差距。時間是本引擎在 M5 上的每幀時間；SwiftVR 對 124 幀 1344×768 片段為 69 s。）

第 16 幀裁剪並排（`seedvr2-eval/set-v1/cmp_*.png`：左上為源，右上為 standard，左下為 SwiftVR，右下為 SeedVR2）：

- **face-photo-tall** 和 **leopard-man**：SeedVR2 在所有重要方面都是更好的復原，更接近源（PSNR +4.2 / +2.5 dB，人臉 LPIPS 0.142 vs 0.172 和 0.226 vs 0.263），更銳利（分開的髮絲、眼睛的高光；豹子毛髮的每一根），而沒有 SwiftVR 裁剪的輕微塗抹。
- **anime-face**：大致相當。SeedVR2 保持線稿乾淨，眼睛高光更清晰（人臉 MUSIQ 58.7 vs 50.2）；其 LPIPS 略差（0.129 vs 0.103）。
- **face-photo-square**：再次是附錄 A.6 的情況。SeedVR2 的數值略好（人臉 LPIPS 0.064 vs 0.077），但它把眉毛和睫毛變暗變粗，形成源沒有的化妝感；SwiftVR 更柔和、更接近人臉。
- **face-real-webcam**（唯一真實的柔和拍攝）：SeedVR2 是兩者中更保守的，最接近源（33.3 vs 29.6 dB），憑空增加的銳度更少（MUSIQ 58.6 vs 64.8）；頭髮和皮膚看起來自然，SwiftVR 更銳利。
- 每個片段的閃爍都高於 SwiftVR（逐幀復原，一個噪聲；平均幀差 +0.2 到 +0.6），在運動中的細紋理上可見為輕微閃爍。

因此，這種方法的性格是一致的：在細節豐富、光線良好的人臉和毛髮上最強，在特寫人臉上有風險（容易強化化妝或眉毛），在柔和的真實素材上保守。“實驗性、細節優先”仍是正確的標籤；SwiftVR 仍是預設。

### 附錄 A.8：同尺寸增強（2026-11-01，M5 24 GB，分支 seedvr2-tier）

應要求，六個 AI 放大器增加了同尺寸選項（`UpscaleFactor.same`；Standard 和 MetalFX 幾乎不會改變，因此未列入）。它們都在六個生成片段上以相同尺寸執行。測量了相對源的 LPIPS（六幀，越低越接近）和閃爍（相鄰幀平均絕對差），並以全尺寸檢視了中間幀。沒有真值，因此這些數字是相對源的距離，而不是質量本身。

| 片段 | 源閃爍 | SwiftVR 4x→1/4 | SwiftVR direct | SeedVR2 | Open-H3 σ0.4 | Real-ESRGAN 通用 |
|---|---|---|---|---|---|---|
| face256 256×448 | 2.90 | 0.040 / 2.85 | 0.159 / 3.89 | 0.104 / 3.31 | 0.057 / 3.33 | 0.042 / 2.86 |
| anime 448×256 | 3.87 | 0.044 / 3.52 | 0.150 / 5.33 | 0.156 / 4.93 | 0.087 / 4.10 | 0.055 / 4.54 |
| portrait 672×384 | 2.50 | 0.027 / 2.54 | 0.084 / 2.94 | 0.077 / 3.31 | 0.047 / 2.46 | 0.042 / 2.71 |
| cat 672×384 | 2.35 | 0.121 / 1.51 | 0.272 / 2.86 | 0.248 / 1.98 | 0.214 / 2.85 | 0.137 / 1.76 |
| dog768 768×768 | 14.37 | 0.162 / 13.06 | 0.246 / 13.91 | 0.240 / 15.02 | 0.229 / 16.58 | 0.095 / 14.06 |
| campus 1344×768 | 3.14 | 0.299 / 2.90 | 0.351 / 4.39 | 0.364 / 4.47 | 0.340 / 4.63 | 0.147 / 3.48 |

時間（672×384，56 幀 / 1344×768，56 幀）：Real-ESRGAN 4 s / 16 s，SwiftVR 6 s / 14 s，4x→1/4 56 s / 135 s（經過 3x），SeedVR2 54 s / 227 s，Open-H3 78 s / 318 s。

- **Open-H3 的標準 σ 0.909 在同尺寸下不可用。** 它會生成一張新畫面：女人的頭髮變了，動漫女孩變成了另一個真人，背景也變了（LPIPS 0.53）。σ 0.7 時人臉和姿態仍會改變。σ 0.4、0.2、0 保持構圖和人物，重繪毛線、貓的毛和樹葉效果良好。σ 0.3 改變更少，增加也更少。同尺寸預設是 σ 0.4。動漫人臉的表情仍會略有變化，真實樹葉仍是同一棵樹但葉子不同，閃爍高於源（4.63 vs 3.14）。
- **其他倍率也有同樣問題。** 如下面的補充所述，所有倍率的預設都改為 σ 0.4。
- **SwiftVR 4x→1/4 最忠實於源。** 它的 LPIPS 在每個片段上都最低或遠低於直接 SwiftVR，六個片段中有五個的閃爍低於源（另一個為 2.54 vs 2.50），無參考分數明顯上升。它是同尺寸下的首選。
- **直接 SwiftVR** 增加最多，並沿輪廓畫線（貓的鬍鬚、毛線周圍）。**SeedVR2** 在人臉上最銳利，但抹掉了毛線的紋理，並在毛髮中留下摩爾紋；六個片段中有五個的閃爍高於源。
- **發現並修復了一個既有 bug。** 當影片長度正好分成塊（28 + 24n，包括預設 5 秒的 124 幀）時，SwiftVR 的輸出會丟失最後三幀：讀取結束時沒有告訴縮放器這是最後一塊，因此引擎從未重新整理持有的內容。一幀預讀修復了它，124 幀現在輸出 124 幀。
- `swiftVRFourX` 在 4x 超過每邊 4096 像素（寬於 1024 的影片）時會悄悄回退到直接復原。現在會降到 3x，然後 2x。1344×768 時走 3x：LPIPS 0.351 到 0.299，閃爍 4.39 到 2.90。

自然運動無法從這張表和單幀判斷。該比較留給使用者看影片。

**應用到所有倍率（同一天）**：三個片段在 1.25x 和 2x 下，比較了 σ 0.909（源配方，三步）、σ 0.7（兩步）和 σ 0.4（兩步）。表中給出相對 Lanczos 縮放源的 LPIPS，以及閃爍。

| 片段 | 源閃爍 | σ 0.909 | σ 0.7 | σ 0.4 |
|---|---|---|---|---|
| portrait 672×384 x1.25 | 2.50 | 0.171 / 2.47 | 0.100 / 2.49 | 0.087 / 2.38 |
| portrait 672×384 x2 | 2.50 | 0.169 / 3.04 | 0.108 / 2.89 | 0.081 / 2.76 |
| cat 672×384 x1.25 | 2.35 | 0.438 / 3.87 | 0.280 / 2.92 | 0.223 / 2.35 |
| cat 672×384 x2 | 2.35 | 0.416 / 4.20 | 0.273 / 2.95 | 0.210 / 2.27 |
| anime 448×256 x1.25 | 3.87 | 0.457 / 5.01 | 0.216 / 3.79 | 0.193 / 3.32 |
| anime 448×256 x2 | 3.87 | 0.405 / 4.16 | 0.172 / 3.80 | 0.140 / 3.54 |

- **σ 0.909** 在每個倍率下都生成了不同的畫面。動漫女孩在 1.25x 和 2x 下都變成了真人陌生人，女人的頭髮在 1.25x 下變成辮子，在 2x 下她偏綠的眼睛也變成棕色，貓在 1.25x 下變成了花紋不同的貓。首版“保持構圖”的說法只建立在 2x 的這一張人像上。
- **σ 0.7** 保持構圖，但改變表情（動漫女孩閉著的眼睛和嘴張開）。它比 σ 0.4 增加更多。
- **σ 0.4** 最好地保持人物和構圖，其 LPIPS 和閃爍在全部六個條件中都是三者最好的（貓和動漫在 2x 時閃爍等於或低於源）。2x 時的細節（Laplacian）是 Lanczos 的 1.3 到 1.7 倍，但在 1.25x 的貓和動漫上略低於它，其無參考 MUSIQ 常常是三者中最低的。畫面平靜，失焦部分保持柔和。

**決定**：現在所有倍率的預設是 σ 0.4、0.2、0。它比三步快：672×384 到 1344×768、56 幀從 5:29 降到 4:19。女人的眼睛在 σ 0.4 和 2x 下仍偏棕。自然運動未評判，使用者評價很高的 2x 結果是在 σ 0.909 下生成的。

**選擇強度（2026-11-02）**：使用者對 σ 0.909 的輸出評價很高，儘管它是另一張細節更多的畫面，因此面板和 API 現在選擇重繪程度：Light（σ 0.4、0.2、0，預設）、Medium（σ 0.7、0.494118、0）或 Strong（σ 0.909375、0.857143、0.666667、0），正是上面比較過的排程。在 448×256 到 896×512、73 幀下，三者都與本次比較的影片逐幀一致（相同種子，PSNR 無窮）。Strong 用了 185 s，Medium 和 Light 145 s。強度寫入記錄（`upscaleStrength`），放大副本的續寫也以相同強度放大。

### 附錄 A.9：LTX-2.5 Refine Details 門控實驗（2026-11-04，在 RTX PRO 4000 Blackwell 24 GB 上生成，在 M5 24 GB 上比較）

**觸發。** 一份分析提出，LTX-2.5 的 Refine Details IC-LoRA 值得作為“高質量收尾”放大器做原型。其 22B DiT 放不進 24 GB Mac，因此先在另一臺機器（使用者的 RTX PRO 4000 Blackwell，24 GB 視訊記憶體）上檢查質量，再決定是否移植。移植的記憶體策略將是生成器的 SSD 流式讀取（按層讀取權重），而不是 4 位量化。

**已核對的主要來源。**

| 項目 | 已核實的事實 |
|---|---|
| 模型 | `Lightricks/LTX-2.5`：22B DiT（蒸餾版；ComfyUI int8 檔案 21.5 GB）、1.5 GB 影片 VAE、0.4 GB 音訊 VAE，以及作為文字編碼器的 Gemma-4 12B（int8 15.4 GB）。`Lightricks/LTX-2.5-22b-IC-LoRA-Refine-Details`：rank-128 LoRA，1.31 GB。兩者都在 Hugging Face 上受 LTX-2.x Community License 門控 |
| 推薦用法（模型卡） | 輸入影片作為條件，1024×576 瓦片，97 幀視窗，重疊 0.5 或更多，8 步，guidance 1.0，LoRA 強度 1.0；輸出尺寸對齊到 32 的倍數 |
| 執行器 | `Bambushu/redetail`，驅動 ComfyUI + ComfyUI-LTXVideo 的 CLI。`--cached-cond` 使用 Refine 自帶的預計算提示條件，因此無需安裝 Gemma。公佈數字：97 幀到 1216×2112 在 32 GB 卡上 526 s（約每幀百萬像素 2.1 s） |
| Apple Silicon 實現 | `ltx-video-swift-mlx`（MIT）只生成，沒有 Refine 路徑（影片作為條件），即使 INT4 加 Gemma 也需要約 38 GB |
| 移植估計 | 每步從 SSD 讀取 DiT 的 21.5 GB int8 權重（約每步 4 s，可隱藏在計算下），條件預計算。臨時磁碟：原始加快取約 65 GB |

**方法。** 與附錄 A.3 相同的三個片段（face-real-webcam、leopard-man、anime-face）縮小一半為 33 幀輸入（重新編碼為 H.264 crf 8，因此本表中的 SwiftVR 數字與 A.3 略有不同；表中每種方法共享相同輸入）。應用的六種方法在 M5 上執行；LTX 透過 redetail 在 RTX 機器上執行（`--cached-cond --scale 2.0 --guide-strength 1.0`），全部 2x。指標為 A.3 的（`tools/quality_metrics.py`：相對源的 PSNR / LPIPS、無參考 MUSIQ / MANIQA、幀間差、人臉裁剪）。比較套件位於 `~/Documents/work/h3c/ltx-refine-eval/`（`README.md`、`compare.sh`、`report.md`；人臉片段保留在本地）。

**結果。**

| 片段 | 方法 | PSNR | LPIPS↓ | MUSIQ | MANIQA | 幀差 | 人臉 LPIPS↓ | 人臉 MUSIQ | 人臉 MANIQA |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| face-real-webcam | 源 | — | — | 37.0 | 0.208 | 0.99 | — | — | — |
| | LTX Refine | 34.4 | **0.066** | 41.2 | 0.251 | **0.78** | **0.054** | 44.8 | 0.224 |
| | SwiftVR | 30.5 | 0.155 | **64.3** | 0.365 | 1.38 | 0.122 | 56.3 | 0.290 |
| | SwiftVR 4x 再縮小 | 32.2 | 0.160 | 67.2 | **0.429** | 1.24 | 0.133 | **59.5** | **0.323** |
| leopard-man | 源 | — | — | 46.2 | 0.190 | 4.32 | — | — | — |
| | LTX Refine | 31.8 | **0.122** | 55.6 | 0.212 | **4.25** | **0.124** | 63.2 | 0.436 |
| | SwiftVR | 29.5 | 0.256 | 70.4 | 0.299 | 5.33 | 0.252 | 75.3 | 0.510 |
| | SwiftVR 4x 再縮小 | 30.3 | 0.318 | **72.8** | **0.393** | 5.50 | 0.251 | **75.5** | **0.563** |
| anime-face | 源 | — | — | 70.8 | 0.394 | 4.70 | — | — | — |
| | LTX Refine | 28.1 | **0.076** | 64.0 | 0.343 | **3.92** | 0.068 | 43.8 | 0.292 |
| | SwiftVR | 26.0 | 0.102 | 73.3 | 0.428 | 5.62 | 0.117 | 50.4 | 0.354 |
| | SwiftVR 4x 再縮小 | 29.5 | 0.076 | **74.9** | **0.531** | 5.36 | **0.063** | **59.2** | **0.432** |

肉眼（1:1 的第 16 幀，`ltx-refine-eval/set/<clip>/ab-crops.png` 和 `frames-sheet.png`）：在三個片段上，LTX 都保持眼睛、眉毛和嘴原樣，1024×576 瓦片邊界沒有圖案，動漫的平坦區域沒有增加噪聲。皮膚、毛髮、疤痕和皮革呈現為“源，稍微更清晰”；沒有 SwiftVR 那種畫回去的毛髮或皮膚紋理。其幀間差低於源，因此在時間上更平滑。SwiftVR 在相同位置畫回紋理，代價是人臉 LPIPS 差兩倍以上。

時間和記憶體：兩個 1080p 片段在 RTX 機器上用了 2026 s 和 2086 s，但 15.7 GB 主機記憶體使它不得不使用 `--cpu-vae` 和 16 GB 交換，因此這些不是有效計時。anime-face 無交換（8.5 幀百萬像素用 16 s）與 redetail 公佈的約每幀百萬像素 2 s 一致。按這個速度，5 秒 1920×1088（124 幀，260 幀百萬像素）在 RTX 級 GPU 上約 9 分鐘，而在 M5 的 SSD 流式讀取數倍到 10 倍下，**45 到 90 分鐘**，會錯過 §1 的時間目標（5 秒不超過一小時）。

**判斷。****不移植。** LTX Refine Details 是生成方法中最忠實的（最佳 LPIPS、不重繪人臉、無接縫、閃爍低於源），但它不會畫回紋理，無參考分數也接近源。這個角色已由“SwiftVR 4x 再縮小”（A.3）和 Open-H3 再生成的輕強度（A.4、A.8）承擔，不值得移植 22B 模型（約 65 GB 臨時磁碟、每 5 秒約一小時、門控下載流程）。

重新考慮的條件：釋出小型（5B 級）LTX 家族 Refine 模型，或目標改為復原退化的真實素材，此時 LTX 的保真度最重要。

遺留：`~/Documents/work/h3c/ltx-refine-eval/` 中的比較套件（三個輸入、應用的六個輸出、三個 RTX 輸出及日誌、`report.md`、`README.md` 中的結果節）和指標 venv（python3.12、torch 2.15、pyiqa 0.1.16，在會話暫存區）。

### 附錄 A.10：多幀 SeedVR2（時間 VAE 和 DiT），第 5 階段質量比較（2026-11-07，M5 24 GB，main 44b219f）

**目的。** `SEEDVR2_TEMPORAL_PLAN.md` 的第 5 階段。測量第 0–4 階段構建的視窗流水線（4n+1 幀上的因果 VAE 加 3D 視窗注意力，`h3_seedvr2_video.c`，CLI `--video-frames`）在相同輸入、輸出尺寸、顏色遷移和種子下，是否比當前逐幀 SeedVR2（A.7）在時間上更穩定。計劃 9.3 提出的標準：在 4 個或更多主片段中至少 3 個，warp 誤差相對逐幀路徑下降 10% 或更多，沒有主片段惡化超過 10%，並且必須進行視覺檢查。

**方法。** 8 個 41 幀片段（場景切換：豹人 10 幀後接校園 23 幀，33 幀，在第 10 幀切換）。2x 輸出尺寸的源影片是真值（gt）；輸入是 ffmpeg bicubic 1/2 縮小，再 2x 放大。主片段：campus（平移背景，1344x768）、leopard-man（毛髮，1344x768）、face-real-webcam（真實人臉，1344x768，僅本地）、face-photo-tall（生成人臉，768x1344）。次要：skin-face（544x960）、dog（快速運動，768x768）、anime-runner（672x384）、scene-cut。條件：SwiftVR（int8）、逐幀（`--frames`，每幀一個噪聲）、視窗 5 / 17 / 29（`--window N --overlap 1 --blend 0`，後一個視窗獲勝），以及帶 5 幀 Hann 交叉淡化的視窗 17（`--window 17 --overlap 5 --blend 1`，下文“17+overlap”）。種子 42。

指標（`tools/quality_temporal.py`，僅開發用）：真值的光流（RAFT large，torchvision 0.29.2，1 MP 片段在半尺寸估計，前後向一致性掩碼），第 t+1 幀 warped 回 t，平均絕對差 = **warp 誤差**（所有條件使用相同光流和掩碼；真值自身的值是下限）。跨視窗邊界的幀對（所屬視窗改變；交叉淡化時，觸及重疊的幀對）與內部幀對分開。在人臉/毛髮裁剪上同樣處理（`crops.txt`）。還測量相鄰幀差（閃爍）、PSNR/SSIM/LPIPS、MUSIQ/MANIQA、時間（`/usr/bin/time -l`，檢查無睡眠和其他任務）、峰值活動 GPU 記憶體（`H3_SV2_TRACE=1`）和 footprint。完整表格：`~/Documents/work/h3c/seedvr2-temporal-eval/report-tables.md`，由 `tools/quality_temporal_report.py` 收集。

**結果（warp 誤差，越低越穩定）。**

| 片段 | gt | SwiftVR | 逐幀 | w5 | w17 | w29 | 17+overlap | 17+overlap 相對逐幀 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| campus 1344x768 | 1.76 | 3.39 | 3.99 | 3.64 | 2.62 | 拒絕 | **2.53** | **-36%** |
| leopard-man 1344x768 | 1.74 | 2.74 | 3.25 | 2.66 | 2.03 | 拒絕 | **1.96** | **-40%** |
| face-real-webcam 1344x768 | 0.80 | 1.19 | 1.56 | 1.64 | 1.47 | 拒絕 | 1.42 | -9% |
| face-photo-tall 768x1344 | 1.63 | 2.35 | 2.31 | 2.32 | 2.07 | 拒絕 | **2.02** | **-12%** |
| skin-face 544x960 | 1.54 | 3.02 | 4.15 | 3.82 | 2.28 | 2.21 | **2.24** | **-46%** |
| dog 768x768（快速運動） | 4.87 | 8.62 | 6.54 | 8.00 | 6.45 | 6.42 | 6.35 | -3% |
| anime-runner 672x384 | 1.82 | 2.89 | 2.51 | 3.08 | 2.60 | 2.54 | 2.52 | +0.3% |
| scene-cut 1344x768 | 1.68 | 3.03 | 3.65 | 3.34 | 2.43 | 拒絕 | **2.24** | **-39%** |

- **17+overlap 達到標準**：4 個主片段中 3 個改善 10% 或更多（campus -36%、leopard-man -40%、face-photo-tall -12%），face-real-webcam 為 -9%，包括次要片段在內沒有任何片段惡化超過 10%（anime-runner +0.3%）。在人臉/毛髮裁剪上收益更大（campus 6.18 -> 3.54，leopard-man 5.96 -> 3.31，skin-face 6.83 -> 3.39，face-photo-tall 3.79 -> 3.31，webcam 2.01 -> 1.71）。
- **視窗 5 被拒絕**：在 anime-runner（+23%）、dog（+22%）和 webcam（+5%）上更差，在它能改善的地方也遠落後於視窗 17。每個視窗兩個 latent 幀，每 4 幀一個邊界。
- **連線視窗**：取後一個視窗（blend 0）使邊界幀對明顯比內部差（campus 5.80 vs 2.45，leopard-man 3.59 vs 1.95，比逐幀的 3.99 / 3.25 更差）。5 幀 Hann 交叉淡化把邊界降到內部水平（campus 2.57，leopard-man 1.95，webcam 1.49，face-photo-tall 1.99）。在 3 幀裁剪表（`set-v2/<clip>/sheet-17.png`）上兩者都看不到接縫。
- **視窗 29** 在三個小片段上僅比 17 好 1–3%，在 1344x768 被拒絕（需要 17.2 GB，預算 19.1 GB）。
- **場景切換**：每個條件中切換點的幀對約為 36（必然如此）。在其 ±2 範圍內的幀對：逐幀 3.67，w5 3.38，w17 2.39，17+overlap 2.40（gt 1.82）。視覺上，w5 把前一個場景塗抹到第 10–11 幀（建築物拖影、窗框彎曲）；視窗 17 也把切換包含在一個視窗內，但沒有破壞。
- **靜態圖像質量的代價**：視窗使 MANIQA 相對逐幀下降 4–12%（campus 0.381 -> 0.355，skin-face 0.615 -> 0.537，anime 0.618 -> 0.544；在人臉裁剪上 campus 0.338 -> 0.295，leopard-man 0.581 -> 0.526）。MUSIQ -0.5 到 -1.5。LPIPS 和 PSNR 大致相等（campus 更好，face-photo-tall 略差）。視覺上（1:1 放大）：毛髮斑點、髮絲和窗框比逐幀略柔，SwiftVR 最銳利。沒有身份漂移，視窗之間沒有顏色跳變。相鄰幀差在 campus 和 skin-face 上下降，在 leopard-man 和 face-photo-tall 上略升（原因未確定）。
- **在 face-real-webcam 上 SwiftVR 仍更穩定**（warp 1.19 vs 1.42，閃爍 1.42 vs 1.86）：在真實網路攝像頭素材上，SeedVR2 的重繪即使有視窗仍會搖擺。

**時間和記憶體（M5 24 GB，2x，41 幀；視窗條件處理 51 幀，包括重疊）。**

| 條件 | 1344x768 牆鍾時間 | 峰值活動 GPU | footprint | 小片段（anime / skin-face / dog） |
|---|---:|---:|---:|---:|
| SwiftVR int8 | 0.2 s/幀 | — | 10.4 GB | 0.06 / 0.12 / 0.12 s/幀 |
| 逐幀 | 4.1-4.3 s/幀 | 9.5 GiB | 10.9 GB | 0.98 / 2.35 / 2.53 |
| 視窗 5 | 9.7-10.1 | 9.2 GiB | 12.6 GB | 1.64 / 4.35 / 5.21 |
| 視窗 17 | 10.2-11.1 | 15.6 GiB | 18.3-18.6 GB | 1.62 / 4.64 / 5.23 |
| 17+overlap | 10.3-10.7 | 15.6 GiB | 18.3-18.6 GB | 2.15 / 4.64 / 5.26 |
| 視窗 29 | 拒絕（需要 17.2 GB） | — | — | 2.46 / 5.17 / 5.89（8.8-10.6 GiB） |

在 1 MP 下，視窗 17 約為逐幀時間的 2.5 倍（124 幀 5 秒約 22 分鐘）。5 幀重疊意味著長影片的視窗數為 16/12（本次 41 幀比較中視窗數相同）。1344x768 的視窗 17 處於 18.6 GB footprint，接近 24 GB Mac 的極限；16 GB Mac 不可用。

**決定。** 時間改善是真實的並達到標準，因此**第 6 階段（UI、記錄、API、檔案）繼續**，配置為“視窗 17、重疊 5、Hann 交叉淡化”（滿足質量條件的最輕配置；視窗 5 被拒絕，視窗 29 只在約 960x544 以下適合 24 GB 且增加很少）。**它不會成為預設**（逐幀路徑仍是預設）：時間 2.5 倍、記憶體接近 24 GB 極限、細節略柔，而且在真實網路攝像頭素材上 SwiftVR 更穩定。顯示名稱類似“SeedVR2 影片（減少閃爍，實驗性）”，支援尺寸限制為實測的 1344x768。

未決：相對 10% 線的測量噪聲（每個片段一個種子、一次執行）未檢查。5 以外的重疊（9、13）、1920x1088（48 GB Mac）和 M2 級 Mac（F32 路徑）的時間未測量。某些片段相鄰幀差更高的原因未確定。

遺留：`~/Documents/work/h3c/seedvr2-temporal-eval/`（`make_set.sh`、`run_all.sh`、`run_metrics.py`、`make_videos.py`、`report-tables.md`、`report.md`、`set-v2/<clip>/`{gt.raw, in/, out/<condition>/, metrics-*.json, sheet-*.png, crops.txt}、`videos/<clip>-crop{,-slow}.mp4` = gt | SwiftVR | 逐幀 | w17 | 17+overlap 並排裁剪，正常和 1/4 速度；face-real-webcam 保留在本地）。指標：`tools/quality_temporal.py` 和 `tools/quality_temporal_report.py`（僅開發用，venv 在暫存區）。

**實現（第 6 階段，2026-11-07，分支 seedvr2-video-app）。** 放大器中加入了“SeedVR2 影片（減少閃爍；非常慢，實驗性）”（`VideoUpscaler.seedVR2Video`）。配置固定為視窗 17、重疊 5、Hann 交叉淡化（`SeedVR2VideoWindow.standard`；開發環境變數 `H3_SV2_VIDEO_WINDOW` / `H3_SV2_VIDEO_OVERLAP` / `H3_SV2_VIDEO_BLEND` 可嘗試另一個有效配置），種子是逐幀路徑的 42，預設放大器不變。面板的尺寸檢查透過 `h3_seedvr2_video_output_fits` 在不載入模型的情況下執行（`h3_seedvr2_inspect_dir` 現在返回 `block_bytes`，塊的 BF16 引數，6.66 GB 對實測 6.67 GB），因此 24 GB Mac 最高提供 1344×768。影片長度不傳給會話（0）；結尾由把最後一個視窗移回最終幀的規則處理。記錄儲存 `upscaleWindowFrames` / `upscaleOverlapFrames` / `upscaleBlend`（顯示為“SeedVR2 影片視窗：17 幀（5 幀共享，交叉淡化）”），`GET /api/upscalers` 報告 `window_frames` / `overlap_frames` / `blend`，`upscaler` 值為 `seedVR2Video`。續寫以相同方式放大。時間估計現在是每處理幀每百萬像素 8.0 s（網格路徑；F32 為 18）。指南、API.md、THIRD_PARTY_NOTICES 和 ja/en 本地化已更新。

**記憶體工作 M1（2026-11-07，分支 seedvr2-video-memory）。** 網格路徑的因果卷積不再從每個啟用前複製的兩個頭部槽讀取前幾幀（狀態）：狀態住在自己的小網格中，同一個核心透過 `h3_gpu_vsr_tapconv_state_bf16` 直接讀取（`tap_mask` 按 tap 選擇 x0 或狀態）；`gconv_t` 對前 kt−1 幀各啟動一次，其餘一次，沒有頭部的切片透過偏移再次讀取第 0 幀。時間 stride-2 卷積不再計算被 stride 丟棄的幀。切片 = 整體在每個 fixture 上保持逐位相同，與參考的距離不變，PNG 與 M1 前輸出逐位相同。實測（1344×768，一個 17 幀視窗）：峰值活動 15.57 → **12.63 GiB**，footprint 18.6 → **15.1 GB**，時間 122.6 → **110.9 s**（解碼 83.0 → 72.6，編碼 25.3 → 24.3）；一個完整 5 幀視窗峰值為 7.76 GiB 而不是 9.21（現在由 transformer 階段決定）；960×544 ×17 8.74 → 8.02 GiB；**1344×768 的 29 幀視窗現在可以執行**（29 幀 184 s = 6.36 s/幀，峰值 12.80 GiB，footprint 15.7 GB；應用保留視窗 17）。記憶體模型：切片解碼 15.5 → 12.3 GB/MP（其中 7.3 是狀態），切片編碼 12 → 8.3，整視窗 T 槽而不是 T+2；時間估計每處理幀每百萬像素 6.3 s。1920×768 ×17 仍需約 19 GB，而模型預算為 17.2 GB（1920×1088 約 27 GB）：下一步是為流式尾部每幀保留塊 1 的輸出（約 1 GB/MP）和 int8 狀態（M2，7.3 → 3.7 GB/MP）。

**記憶體工作 M2（2026-11-07，分支 seedvr2-video-int8-state）。** 網格路徑把因果狀態儲存在**逐行對稱 int8** 中（每網格行一個 F32 scale = 像素位置；現有的行量化器，由新的 `h3_sv2_dequant_rows_int8_bf16` 讀回 BF16 瘦網格），用於 BF16 下放不進預算的視窗（`h3_seedvr2_clip_params.state_mode` / `h3_seedvr2_video_params.state_mode`：0 自動，1 僅 BF16，2 始終 int8；CLI `--state-mode`，測試用 `H3_SV2_STATE_INT8`）。需求檢查按 whole、sliced、sliced 加 int8 狀態的順序取第一個適合的形式（`video_cheapest`）。
數字：在 fixture 上切片 = 整體相對誤差 0.0018-0.0032（BF16 為 0），參考距離 0.0025 -> 0.0031。在 1344×768、視窗 17 下，輸出與 BF16 狀態輸出保持在 **50.7 dB PSNR** 以內（平均誤差 0.34/255，最大 27/255），相鄰幀差 3.068 -> 3.073。A.10 指標：skin-face warp 2.235 -> 2.239（+0.2%），campus 2.534 -> 2.537（+0.1%），PSNR / LPIPS / MUSIQ / MANIQA 到 2-3 位小數相等。它更快，不是更慢（一個 1344×768 視窗 110.9 -> 104.1 s；campus 41 幀、視窗 17 帶重疊 427 -> 320 s；skin-face 190 -> 162 s），1344×768 峰值下降 12.63 -> 10.01 GiB。
**1920×768 的 17 幀視窗現在可以在 24 GB 上執行**：17 幀 155.6 s（9.15 s/幀），峰值 14.07 GiB，footprint 17.2 GB（自動選擇 int8 狀態）。**1920×1088 仍放不下**（模型約 21.6 GB：狀態 3.7 + 塊 1 輸出 1.2 + 工作集約 3 GB/MP × 2.09 MP 加基礎；需要空間分塊 M3）。記憶體模型的 int8 係數來自 1920×768 測量（解碼 9.6 GB/MP，編碼 7.0）。預設不變（BF16 能放下時）；只有超過 1344×768 的尺寸才使用 int8 狀態。指南、字串和 API 檔案已更新。

**速度工作 S1/S2（2026-11-07，分支 seedvr2-tapconv-speed）。** `tests/bench_tapconv.c`（`make h3_bench_tapconv`）顯示 tap 卷積單獨在 SeedVR2 形狀上達到 **13-14 TFLOP/s**，9 和 27 taps 一樣（1344×768×128 通道的一個 27-tap 卷積：68 ms）；視窗內看到的每次卷積 0.2 s 不是核心：clip 路徑等待 GPU 並釋放每個超過 128 MB 的啟用（`sv2_pool_give` 的 pool_bypass），然後為下一層付出全新 266 MB 緩衝區的缺頁。**為下一層複用 clip 的大緩衝區**（512 MB 上限，每個 resnet 後的 drain 不變）把 17 幀 1344×768 視窗從 110.9 降到 **約 92 s**（-17%；編碼 24.3 -> 21，解碼 72.6 -> 58），峰值仍為 12.63 GiB，輸出逐位相同；1920×768 153.6 s，14.07 GiB。1 GB 上限給出 88 s / 13.1 GiB，2 GB 87 s / 13.9 GiB（未採用）。核心的瓦片形狀（128×128、256×64、64×128、K=128、排程順序）單獨相差幾個百分點，在視窗內屬於噪聲，因此預設不變（`H3_TAPCONV_KERNEL` / `H3_TAPCONV_ORDER` 為基準測試選擇；通道瓦片優先的順序在 512 通道 × 27 taps 時慢 1.5 倍）。時間估計每處理幀每百萬像素 5.3 s。速度方面剩餘：每層更少的同步（S2 本體，記憶體代價）和重構核心（S1b，taps 摺疊進一次歸約）。

**S2（2026-11-07，分支 seedvr2-clip-pool）。** 統計一個 clip 的緩衝區流量（1344×768 ×17，BF16 狀態）：1,002 次新分配（319 GB）、359 次池複用、414 次超過上限的釋放、626 次 GPU 等待。儲存狀態每次新分配兩幀緩衝區並帶著 GPU 等待釋放舊的，因此**狀態現在是一個環**（兩個槽；新幀覆蓋最舊的；int8 透過行偏移量化器直接寫入槽），池**保留任意大小的兩個緩衝區**而不是 512 MB，每個 resnet 的 drain 取消（塊在尺寸變化處 drain）。結果（1344×768 ×17）：580 次分配（175 GB）、453 次等待，**88.9 s，峰值 12.47 GiB**（M1 後立即為 110.9 s / 12.63 GiB），輸出逐位相同；int8 狀態 100.1 s / 9.51 GiB；1920×768 141.4 s / 13.36 GiB（16.4 GB footprint）。保留四個緩衝區：90.2 s / 13.60 GiB，未採用。等待總時間（73 s）基本上是 GPU 自身工作；剩下的是新緩衝區的缺頁和核心之間的間隙。
**1920×1088 仍需要什麼**：使用 int8 狀態、環和池，解碼階段實測約 9.0 GB/MP 加基礎，因此 2.09 MP 約 20 GB，而預算 17.2 GB，**差約 3 GB**（大致：狀態 3.7 GB/MP、塊 1 輸出 1.2、工作集 2.5、池 0.5）。候選：（R）重新計算塊 2-3 的前兩幀而不是儲存狀態（精確，-2.6 GB/MP，解碼約 1.7 倍），（Q4）int4 狀態（-1.85 GB/MP，質量未驗證），（T）空間分塊（每塊 GroupNorm 統計，可能有接縫，+15-25% 時間）。

**Q4：int4 狀態（2026-11-07，分支 seedvr2-int4-state）。** 為了補上 1920×1088 仍缺的 3 GB，因果狀態有第三種形式：**64 通道組的仿射 4 位**（每組一個 scale 和一個最小值，每位元組兩個值）。`state_mode` 0 按 BF16、int8、int4 的順序取第一個適合的形式（3 強制 int4）。只有解碼器的狀態使用 int4；編碼器保持 int8（其 int4 誤差在 fixture 上是 3 倍，而且峰值由解碼階段決定）。
**1920×1088 的 17 幀視窗現在可以在 24 GB 上執行**：17 幀 204 s（12.0 s/幀），峰值活動 15.35 GiB，footprint 18.1 GB（編碼階段 13.6 GiB）。
質量（int4 解碼對比 BF16 狀態）：fixture 切片 = 整體相對 0.015（int8 0.003），1344×768 下 PSNR 42.7 dB 或更好，相鄰幀差 3.07 -> 3.23。A.10 指標：skin-face warp 2.235 -> 2.349（+5%），campus 2.534 -> 2.676（+5.6%），人臉裁剪 +3-6%，閃爍 +2-5%，PSNR -0.1 dB，MANIQA -0.5 到 -1%；相對逐幀的收益約 90% 保留（4.15 / 3.99）。1344×768 及以下從不使用（BF16 能放下）。
記憶體模型：int4 解碼係數 7.4 GB/MP（實測 16.48 GB / 2.09 MP），編碼 int8 7.0。字串、指南和 API 檔案現在說“24 GB 上最高 1920×1088；超過 1344×768 使用 8 位狀態，1920×1088 使用 4 位”。剩餘空間：32 組，或只在塊 3 使用 int4（1920×1088 記憶體不夠）。

**人臉特寫比較（2026-11-07，AI 人像生成影片 20261101-173649_seed1，672×384 -> 1344×768，56 幀）。** 同一片段由 SwiftVR、Real-ESRGAN 和 Open-H3 再生成放大 2x（應用 2026-11-01 的輸出）、SeedVR2 逐幀和 SeedVR2 影片（視窗 17 + 重疊 5；今天的應用輸出），使用 A.10 指標對照源的 bicubic 2x（光流來自源；沒有真值，因此 PSNR/LPIPS 表示接近源的程度；人臉裁剪是 448×448 的眼睛到嘴區域）。今天的逐幀輸出與 2026-11-01 的逐位相同（靜態圖像路徑未變）。

| 方法 | warp | 人臉 warp | PSNR（相對源） | LPIPS | MANIQA | 人臉 MANIQA |
|---|---:|---:|---:|---:|---:|---:|
| 源（bicubic） | 1.18 | — | — | — | 0.370 | — |
| SwiftVR | 1.82 | 2.77 | 34.4 | 0.114 | 0.473 | 0.558 |
| Real-ESRGAN | 1.17 | 1.58 | 37.6 | 0.067 | 0.412 | 0.399 |
| Open-H3 再生成 | 1.91 | 3.00 | 23.7 | 0.179 | 0.443 | 0.498 |
| SeedVR2 逐幀 | 2.09 | 3.26 | 36.1 | 0.131 | 0.487 | **0.647** |
| **SeedVR2 影片** | **1.73** | **2.69** | 34.5 | 0.128 | 0.452 | 0.549 |

視覺上（`seedvr2-temporal-eval/set-v2/face-wet/sheet-*-app.png`、`face-crop-slow-app.mp4`）：SeedVR2 影片給出平滑自然的皮膚，眼睛和睫毛比逐幀略柔，牙齒和嘴唇與源一致。逐幀的毛孔和睫毛最銳利（人臉 MANIQA 最好），幀間搖擺最大。SwiftVR 把邊緣和睫毛畫成清晰的筆畫，時間穩定性第二。Open-H3 的皮膚和眼睛高光最有照片感，但改變眼睛顏色、嘴唇和牙齒形狀以及亮度（PSNR 23.7），搖擺比 SeedVR2 影片多。Real-ESRGAN 保持源的柔和（不增加紋理）。簡而言之：要保持人臉原樣、減少閃爍並增加一些紋理，用 SeedVR2 影片；要最銳利的細節，用逐幀或 SwiftVR；要照片感但接受不同畫面，用 Open-H3。
時間（同片段，56 幀，M5 24 GB，在應用中測量，含模型載入和寫入）：Real-ESRGAN 3 s，SwiftVR 15 s，SeedVR2 逐幀 3:54（4.2 s/幀），Open-H3 再生成 4:35，SeedVR2 影片 9:05（56 幀上五個 17 幀視窗 = 處理 85 幀，每處理幀 6.4 s；124 幀 5 秒片段的重疊佔比更小，約每輸出幀 8 s）。
注意：CLI 的 PNG 路徑（ffmpeg 展開幀）和應用的 mp4 路徑（AVFoundation）對源顏色的處理不同，因此同一引擎的輸出在兩者之間亮度相差約 5/255；應用輸出與應用輸出比，CLI 輸出與 CLI 輸出比（A.10 的第 5 階段全部是 CLI 路徑）。
