# H3MacPi 技術參考

[English](TECHNICAL.md) | [簡體中文](TECHNICAL.zh-Hans.md) | [繁體中文](TECHNICAL.zh-HK.md)

本文彙總了從 v0.6.4 版 README 中遷移過來的技術細節與測量資料。文中的耗時均為示例，不構成效能保證。初次使用請先從 [README](../README.md) 讀起。

相關檔案：[本地 API](API.md) · [構建與測試](BUILD.md) · [GGUF 模型](GGUF.md)

## 功能

- **GGUF（量化）模型**（v0.6.0）：可從 Hugging Face（unsloth、Qwen 等釋出者，也可以是任意倉庫或 URL）下載量化版 DiT 和文字編碼器，也可以匯入自己已有的 GGUF 檔案，用法與官方模型完全相同——詳見 [GGUF.md](GGUF.md)。
- **ComfyUI int8（ConvRot）DiT**：可直接讀取專為 ComfyUI 製作的 int8 量化 DiT（單個 safetensors 檔案：int8 權重、每行一個 scale，以及一段 `comfy_quant` JSON，其中也包括 ConvRot——列按每 256 個一組用 Hadamard 矩陣旋轉）。載入檔案時，先在 CPU 上還原成普通權重（`h3_weights.c` 裡的 `load_comfy_int8`，相關算術在 `h3_quant.c` 中）；SSD 流式讀取則按原樣讀取 int8 值，在 GPU 上還原（`h3_gpu_comfy_int8_expand`，結果與 CPU 路徑逐位一致）——參見 [GGUF.md](GGUF.md#comfyui-int8-convrot-dits)。
- **文生影片+音訊**（T2VA）：只給提示詞，就能生成音畫同步的 HEVC（或 H.264）+ AAC 片段。
- **首幀/尾幀條件控制**（FL2VA）：為單次生成指定開頭和/或結尾幀（使用應用裡的首幀/尾幀圖像模式，或 API 的 `first_frame_path`/`last_frame_path`）。
- **參考條件控制**（Ref2VA），支援多個參考，順序可調、型別可混用：圖像、影片（可帶內嵌音訊，也可不帶）以及獨立音訊檔案，都可以作為風格或內容參考（使用應用裡的參考圖像/影片/音訊模式，或 API 的 `reference_paths`）。音訊檔案不能單獨作為參考——至少還要配一張圖像或一段影片。參考會按順序以 `<Picture N>`/`<Video N>` 的形式呈現給模型。所有參考的讀取以及生成影片的寫入都透過原生 AVFoundation/ImageIO 完成。
- **RefMods**：把參考儲存為已編碼 latent 的 `.safetensors` 檔案，格式與 ComfyUI 節點包 ComfyUI-MiniMaxH3Mod 相同（圖像、影片或音訊；支援單檔案和包）。它們會像其他參考一樣進入 DiT 的參考集合，但不會展示給 Qwen，因此提示詞裡沒有對應的 `<Picture N>`。應用可以從參考生成它們（Full，單張圖像或多張堆疊），儲存在 RefMods 資料夾中；用法見下文“RefMods：儲存的參考 latent”以及 [REFMOD.md](REFMOD.md)。
- **對口型**（強制音訊）：在面板裡選一段人聲或歌曲（Match a Voice or Song，可設定起始偏移），畫面就會照著它生成——每一步都以乾淨狀態把音訊餵給模型，影片則攜帶檔案本身的聲音（API：`forced_audio_path`）。中等及以上尺寸效果最好；在 448x256 這種小尺寸下更容易出現彩色光斑。
- **續接影片**：Continue This Video（位於 Project Videos 中，也可對預覽中的影片使用）會從項目影片接著生成一個新片段——原影片最後 22 幀（約 0.9 s）及其聲音會被固定到新片段開頭，做法與 ComfyUI 的 H3 Motion Context 節點相同（參見[接續生成的工作原理](#how-joined-generation-works)）；而 Join Up to Here 和 Export 能把這樣串起來的一串片段交叉淡化成一個項目影片，並在列表中把各片段摺疊到它下面。使用對口型時，每次續接都從上一段結束的位置繼續音訊，適合較長的對口型影片。每個生成的影片都會在旁邊保留自己的 latent（`.h3lt`，中等尺寸 5 s 約 3.6 MB），以便實現這一功能。一次續接比新生成一個片段多花約 20%（24 GB M5、中等尺寸 5 s：446 s 對 364 s）；對口型幾乎不增加時間，而拼接三個片段不到一秒。影片進入預覽後，面板會提供 Continue（尚未歸入任何項目的影片會先儲存為一個項目）；如果該影片本身續接了另一個影片，則還會提供 Join 和 Export。
- **接續生成**：長度選單既支援單次生成 1-15 s，也提供 15 s Joined 和 Custom Clips…。15 s Joined 由約 7 s 長的片段拼接而成（高階設定中可改為 5 s）；Custom Clips 則允許逐段設定長度、方向、圖像和對口型音訊。每個片段都接著前一個繼續生成，並在重疊處自動拼接；最終合成影片就是項目列表裡的那一個，各片段會摺疊在它下面（儲存在 `chains/<name>/` 中），並且它還能像其他影片一樣繼續續接。使用對口型時，音訊會逐片段推進；如果某個片段的起始位置已超出上一段音訊的結尾，就改用該片段自己的聲音。中等尺寸下，這種方式生成 15 s 比一次性生成 362 幀（單次生成能達到的最長長度）少花約 23-25% 的時間；在 24 GB M5 上，中等尺寸下，每生成一秒影片約需 105 s。參見[接續生成：使用方法](GUIDE.md#joined-generation-how-to-use-it)。
- **按記憶體自動調整參考影片尺寸**：較大的參考影片在進入模型前，會根據機器的實體記憶體自動縮小（[h3_host.c](../src/core/h3_host.c) 中的 `h3_reference_max_pixels()`），而不是不管機器裝不裝得下都死守同一個固定上限。為什麼這點很重要，見下文[參考條件控制的成本](#reference-conditioning-cost-why-a-bigger-reference-is-not-free)。
- **可疊加 LoRA**：模型管理器維護一個 LoRA 檔案庫，其中任意多個（最多 8 個）可以同時啟用，每個都有自己的強度，效果疊加。各種已釋出的 H3 佈局都能按原樣載入——diffusers/PEFT（`to_q`/`to_k`/`to_v`）、ComfyUI（`diffusion_model.blocks.N...`）、kohya（`lora_unet_...`）以及普通原生命名，BF16/F16/F32，任意 rank，全量或部分覆蓋——管理器會顯示每個檔案涉及哪些部分（格式、塊、rank）。介面卡在三種計算模式下都可用，且不需要融合快取檔案：引擎在載入權重或流式讀入時，在 GPU 上把疊加後的 delta 加到每個權重上（參見 [LoRA](#lora)）。一個 4 步 Turbo 蒸餾 LoRA（來自 [lightx2v/Minimax-h3-Turbo](https://huggingface.co/lightx2v/Minimax-h3-Turbo)）可以端到端工作；每個 LoRA 可以攜帶一個推薦步數（從 `..._4step_...` 之類的名稱自動識別），啟用這樣的 Turbo LoRA 會把生成切換到該步數。每個 LoRA 還有一個**步進規則**（auto / Euler / re-noise）和一個**音訊偏移**，用於使用其他取樣器訓練的少步介面卡，例如 [DMAD](https://github.com/Yzmblog/DMAD)（參見[步進規則與音訊偏移](#step-rule-and-audio-shift)）。
- **進度預覽**（v0.6.2）：在 General Settings > Generation 中開啟“Show progress previews while generating”後，去噪過程中每個影片大約會顯示五次模型當前預測的成品幀。重量級的影片 VAE 不會執行：實際跑的是一個小型解碼器（madebyollin/taehv 的 taeh3，MIT，22.7 MB，首次使用時下載），透過 MPSGraph 執行，因此生成耗時幾乎不變。API：`GET /api/preview`（PNG）、`POST /api/preview/settings`（`{"enabled": true}`），以及 `/api/status` 裡的 `denoise_preview`。
- **三種計算模式**，參見[計算模式](#compute-modes)：速度最快的 int8 注意力快取、適合大記憶體 Mac 且無需快取檔案的常駐模式，以及速度較慢但省記憶體的 SSD 流式模式。
- **速度模式**：standard / fast / fastest，內建了引擎自身的近似最佳化——跨步複用 transformer 核心（`core_reuse`，按步數縮放）和 token 縮減——20 步時 DiT 階段約快 2.7x / 2.9x；參見[速度模式](#speed-modes)。
- **快速模式（實驗性，M5）**：DiT 的注意力改由 ccv 的 int8 注意力核心執行——20 步時 15 s 片段約快 1.44x，短片段幾乎沒有收益，甚至完全沒有；預設關閉。參見[快速模式](#fast-mode-experimental)。
- **項目**：一個項目就是一個資料夾（預設 `~/Movies/H3MacPi/<name>`），其中包含 `project.json`（提示詞和所有設定）、`references/`（用到的圖像、影片和音訊的副本），以及每個生成的影片——命名為 `<date>-<time>_seed<seed>.mp4`，旁邊還有一份記錄其精確請求的 `.json`。影片會一直保留到你手動刪除（移到廢紙簍）為止。開啟項目會恢復其表單；對影片使用 Restore Settings 會固定它的 seed，方便重新生成。生成的影片可以作為參考使用；合成器的數量設定會用不同 seed 連續生成多個影片加入項目（使用固定 seed 時，只有第一個用它，其餘隨機）——如果沒有開啟項目，生成前會先問你要新建項目還是選擇現有項目，並在覆蓋現有項目中不同的提示詞和設定之前再次確認；從第二個影片開始，每個都會複用已編碼的提示詞和參考（純文字約省 8 s，帶參考圖像約省 14 s）。沒有項目時，結果和以前一樣是臨時檔案；Save as Project 會根據當前表單給項目命名，把該影片連同記錄一起移入其中（輸入檔案也會複製過去）。相同的請求和 seed 會逐位生成相同的幀；MP4 檔案本身仍可能有肉眼不可見的差異（PSNR 約 57-60 dB），因為硬體編碼器並非逐位精確。
- **尺寸**：合成器提供三種形狀（橫向 / 方形 / 縱向）和 Small/Medium/Large 三檔尺寸，每檔都可以選擇在生成後放大 2x（Accelerate 的高質量重取樣；只多花幾秒，而不是幾分鐘）。生成的畫布為：方形 256 / 512 / 768，橫向 448x256 / 672x384 / 960x544，縱向則把同樣尺寸豎過來——因此放大後的最大輸出為 1536x1536 和 1920x1088 / 1088x1920。高階設定還接受自定義的成品尺寸（32 的倍數；勾選 2x 時按該尺寸的一半生成，所以必須是 64 的倍數），生成尺寸必須控制在 600,000 像素以內（每邊 256-1344）；它會根據這臺 Mac 過去的執行記錄，估算整個生成需要多久，超過一小時的會標出來。耗時大致隨生成像素數增長：在 24 GB M5 上，20 步生成 1 s 影片時，512x512 下需要 107 s，960x544 下 207 s，768x768 下 234 s。
- **視窗**：全視窗預覽，提示詞放在預覽上方的浮動面板裡（Enter 生成，Shift+Enter 換行，Tab 採用建議的提示詞；生成時面板會自動摺疊，點一下提示詞行又能展開），還有高階設定對話方塊（⌘,）、可命名的設定預設（啟動時恢復上次使用的預設）、在預覽中捏合或滾輪縮放，以及匯出對話方塊——它從“下載”資料夾開始，並記住上次使用的資料夾。全屏時工具欄（項目選單和標題）會隱藏，讓預覽鋪滿整個螢幕；指標移到頂部邊緣時再顯示。
- **M5 上的 int8 影片 VAE**：影片 VAE 解碼器的 transformer 線性層跑在 int8 TensorOps 核心上，解碼速度約為 F32 的 3x，PSNR 為 46 dB（`H3_VAE_INT8=0` 可恢復 F32）。
- **Patch 邊緣平滑**：影片 VAE 解碼器把每個 latent 單元直接變成自己的一塊 16x16 像素 patch，因此跨越 patch 邊緣的像素跳變會更大（是其他位置的 1.2-1.4x），形成一層淡淡的方格網，一經銳化就會變得明顯。解碼後，只把每個邊緣處超出部分（四分之一）的跳變柔化，網格就會淡很多，解碼出的真實影片也會略微更接近原始影片（+0.13 dB）；強度由 `H3_VAE_DEBLOCK` 控制（0 表示關閉）。
- **參考 VAE 分塊**：解碼器按參考解碼器的 256 像素分塊執行（重疊 64 像素），因此在 F32 下與 MiniMax 的參考解碼器（diffusers）吻合到約 85 dB。更大的分塊（最高 320 像素，曾為把解碼加快約 10% 而採用）會改變輸出（800x544 下與參考相差約 37 dB），並讓 16 像素 patch 在暗部邊緣顯出階梯狀塊。`H3_VAE_TILE_PIXELS` 仍可指定其他尺寸。
- **長參考影片的分塊編碼**：影片 VAE 編碼器對每個 256 像素分塊會一次性處理該塊的所有幀，約合每像素每幀 5.5 KiB，因此一段 243 幀的參考光是一個分塊就要約 85 GiB；在 24 GB 的 Mac 上，這會讓系統在 swap 中卡死，直到看門狗把它重啟。現在，記憶體三分之一都放不下的片段（可用 `H3_VAE_ENCODE_BUDGET_BYTES` 另設預算）會按幀分塊編碼，24 GB 上每次 16 幀。該編碼器在時間維度上是因果的，且逐幀獨立歸一化，所以每個卷積會把最後兩幀輸入帶進下一個分塊，得到的 latent 與一次透過逐位相同。放得下的片段仍然一次透過。
- **靜止圖像走影片 VAE 編碼器**：參考圖像（以及首幀或尾幀）只有一幀，而編碼器每個因果 Conv3d 層都會在它前面補兩幀零，也就是說三個時間抽頭中有兩個實際上在乘零。現在這些零幀既不填充，也不參與卷積（`h3_gpu_conv3d_zero_front_f32`）。latent 保持逐位相同（在 M5 上從 256x256 到 1344x768 都檢查過，Conv3d 和 2D 卷積編碼器均是如此），一張 1344x768 圖像耗時 8.9 s 而非 21.2 s（960x544：4.8 s 而非 11.5 s）。一次使用六張 1344x768 參考圖像的 Ref2VA 執行（1344x768 x 22 幀，2 步，SSD 流式）寫出的幀逐位元組一致；其參考編碼從 125 s 降到 53 s，整個執行從 472 s 降到 392 s。`H3_ENCODER_STILL=0` 會恢復像以前那樣對零做卷積。
- **影片壓縮**：應用儲存的每個影片（生成的、拼接的、放大的、匯入的）都採用恆定質量 HEVC 編碼：General Settings > Saved Quality、Quality of Saved Videos：Standard（0.85）、High（0.90，預設）或 Highest（0.95）。明亮、平滑的皮膚需要 High：在 0.85 下，一個 768x768 特寫只有 2.2 Mbps，其 16 像素塊清晰可見；在 0.90 下為 6.4 Mbps（與舊的 H.264 相當），塊也比 H.264 少。檔案會宣告其色彩為 BT.709；如果不宣告，採用 BT.601 的解碼器會把紅色和綠色偏移約 3/255 級。H.264 在平均位元速率下（每像素 5 bit，至少 9.5 Mbps）給暗場景的位元速率約為該平均位元速率的五分之一——一個暗的 1920x1088 片段為 2.0 Mbps——並且會碎成 8 像素塊；HEVC 在那裡用了 2.4 Mbps，與未壓縮幀的差距縮小了 0.8 dB；在一個明亮的 1600x1088 片段上則是 5.7 Mbps 而不是 8.0，差距近 0.5 dB（在 0.85 下）。Export 可以為不支援 HEVC 的播放器製作 H.264 副本（“Export as H.264”），並按自己的 Export 質量重新編碼它，或重新編碼帶 AI 標籤的副本：同樣以恆定質量寫入（暗片段為 3.4 Mbps，比 HEVC 母版低 0.5 dB），因為 AVFoundation 的 H.264 預設又把它壓得太低（1.7 Mbps）。在此之前的影片保持 H.264，並按原樣匯出。引擎對 `libh3.a` 呼叫者的預設值仍是 H.264（`h3_params.video_hevc`）。
- **模型管理器**：可以在多個 H3 checkpoint 目錄和 LoRA 檔案之間註冊、切換，而不必只用一個固定路徑；直接從 Hugging Face 下載 FL2VA/Ref2VA，不依賴外部元件（不需要 Python/huggingface_hub）——用的是普通的可續傳 URLSession 下載器，首次啟動時會自動提供。參見 [ModelDownloader.swift](../native/H3MacPi/Sources/H3MacPi/ModelDownloader.swift)。
- **內嵌本地 API**：`127.0.0.1` 上提供普通的 HTTP/JSON API，由應用自己透過原始 POSIX socket 提供（不使用 Network.framework，也沒有第三方伺服器），驅動的任務/引擎狀態與視窗完全一致。參見 [API](API.md#api)。

## 接續生成的工作原理

接續生成就是不斷重複“續接上一個影片”，再在重疊處把結果拼接起來。續接邏輯位於引擎中（[h3_conditioning.c](../src/core/h3_conditioning.c)，由 [h3.c](../src/core/h3.c) 呼叫）；鏈式流程和拼接位於應用中（[Continuation.swift](../native/H3MacPi/Sources/H3MacPi/Continuation.swift)、[ChainGeneration.swift](../native/H3MacPi/Sources/H3MacPi/ChainGeneration.swift)）。

1. **保留 latent。** 每次生成都會把解碼前的 latent 存進 `.h3lt` 檔案（`h3_params.save_latent_path`）：一個由 9 個 int32 組成的頭部（`H3LT`、版本、尺寸、幀數），後面是 F32 影片 latent `[24,T,H,W]` 和歸一化音訊 latent `[32,2,T]`（橫向中等尺寸 5 s 約 3.6 MB）。拼接時不會從渲染好的影片裡重新讀取任何內容，因此不會損失畫質。
2. **固定最後 22 幀。** 續接會取前一個片段的最後 22 幀（7 個 latent 步，約 0.9 s），逐幀作為條件放到新片段開頭的 22 幀位置，並在整個生成過程中保持不變（`continue_latent_path` / `continue_frames`、`h3_continuation_plan`）。這就把 FL2VA 的首幀/尾幀條件控制擴充套件到了中間幀：每一步都錨定在自己那一幀的時間上（文字長度 + 幀 x 5/3）。最後一幀仍沿用原公式，因此沒有續接的生成結果不變（用一個首幀影片檢查過，畫面和聲音逐位相同）。續接本身就是一次 FL2VA 生成，所以只需要 FL2VA 及其快取，不需要 Ref2VA（除非第一個片段用了參考）。
3. **帶上聲音。** 前一個片段在這 22 幀裡的聲音（37 個音訊 latent 步，約 0.92 s）會被放到新片段的時間線上，使其結束位置與固定幀的結束位置對齊，同時對到新片段的 40 Hz 音訊網格上。使用對口型時，聲音就是音訊檔案本身，因此不固定任何聲音。
4. **在重疊處拼接。** 續接片段的前 22 幀和前一個片段的最後 22 幀幾乎一模一樣。拼接時，AVFoundation 會把片段分到兩條交替使用的影片軌和兩條音訊軌上，並在這 22 幀內把畫面不透明度和音量從一段漸變到下一段（`JoinedVideoExporter`）。片段都對齊到整幀網格，並補償攜帶聲音對齊到音訊網格時產生的偏移（最多 8.3 ms，取決於前一個片段的長度）；接續生成的片段長度（175 和 124 幀）指的是不含偏移的長度。
5. **跑鏈式流程。** 接續生成會根據長度決定片段數量（每個片段貢獻其長度減去 22 幀，最後一個會縮短以適配剩餘長度），然後重複步驟 2-4，每段的 seed 依次加一。使用對口型時，音訊起點每段前進 (frames - 22) / 24 s。

在 24 GB M5 上以橫向中等尺寸測量：

- 在 22 幀的重疊區間內，畫面平均相差約 3/255；重疊部分的聲音與生成聲音的相關性為 0.86-0.93，使用對口型時高於 0.99。
- 由於條件被固定住，續接比新片段多花約 20%（5 s 為 446 s 對 364 s）。
- 由三個片段組成的 15 s 比一次 362 幀生成少花 23-25% 的時間。
- 每個片段只能看到其之前的最後約 0.9 s，因此在很多片段之後，場景可能會緩慢漂移（例如，日落逐漸進入視野）。

### 本文所遵循的實現

續接和拼接的做法借鑑了下面這些 ComfyUI 實現的思路。我們沒有使用它們的任何程式碼：這些思路都已在本倉庫的引擎（C）和應用（Swift）中獨立實現。

- [ComfyUI-H3-Motion-Context](https://github.com/NikoDemon80/ComfyUI-H3-Motion-Context)（NikoDemon80，GPL-3.0）：把前一個片段的最後幾幀逐幀固定為下一個片段開頭的條件，並把其尾部聲音放在相同的時間位置。據作者說，把聲音放到時間線上之後，原本相似卻不連貫的聲音變得連貫了。
- [ComfyUI-noEmbryo](https://github.com/noembryo/ComfyUI-noEmbryo)（noembryo，MIT）中的“H3 Motion Context Clip Stitcher”：每次只解碼一個片段儲存的 latent，並對重疊部分（22 幀或其他整數個 latent 步）的畫面和聲音做交叉淡化。
- 把兩者結合起來的工作流 [Endless MiniMax H3 (with Endless LipSync)](https://civitai.com/models/2909076)（NikoDemon80，Civitai）：長影片加對口型。

## 計算模式

DiT 約 37 GiB 的 BF16 權重，每次生成都必須想辦法送到 GPU 上。共有三種互斥模式，都可以在應用的計算模式選擇器（或 API 的 `compute_mode` 欄位）中選：

| | Int8 注意力快取 | 常駐 | SSD 流式 |
|---|---|---|---|
| 應用 / API 值 | Fast, int8 cache / `attentionCache` | Resident, no cache needed / `resident` | Memory-saving, SSD streaming / `ssdStreaming` |
| 設定 | 一次性構建快取（需要時應用會在介面裡提供該選項；每個 checkpoint 約 28s，寫入約 18 GiB 的 int8 快取檔案） | 不寫磁碟——而是在載入時原地量化（同樣是 ~28s 的成本，每次啟動/切換模型都要再付一次） | 無——按原樣讀取 checkpoint |
| 速度 | 實測最快的路徑 | 與快取路徑相當（也沒有每步的磁碟 I/O） | 較慢；一個 22 幀/512 方形片段測得 141s，而快取路徑約 78s（均為 20 步） |
| 記憶體 | int8 量化權重透過雙緩衝槽流式傳輸 | 所有 DiT 塊同時常駐——支援 tensor 的 GPU 上約 18 GiB（int8 量化），否則是完整的約 37 GiB BF16 | 同一時間只有 2 個 DiT 塊常駐（約 2 GiB 跟蹤儲存） |
| 要求 | M5 級 GPU（Metal 4 TensorOps / int8 路徑） | 任意 Apple Silicon GPU（沒有 tensor 硬體時回退到 BF16 常駐）——適合記憶體充裕的 Mac | 任意 Apple Silicon GPU |
| LoRA | 是 | 是 | 是 |

快取格式的完整細節——版本管理、`model_kind`/`model_id` 不匹配防護——見 [h3_attention_cache.c](../src/model/h3_attention_cache.c)。也可以用 `build_attention_cache <FL2VA/transformer dir> <output file>`（`make build_attention_cache`）單獨構建快取，或指向模型根目錄，一次性構建 FL2VA 和 Ref2VA 兩種快取。

#### 曲線形式 AdaLN（實驗性，`H3_ADALN_CURVE`）

每個 DiT checkpoint 里約有 24 GiB 屬於 AdaLN：每個塊都有一個作用於 `silu(time embedding(t))` 的 [96768, 2688] 投影。它唯一的輸入是標量時間步，所以輸入落在一條平滑曲線上。`build_adaln_curve <transformer dir> <output file>`（`make build_adaln_curve`，約 7 s）會把這條曲線投影到 32 維基底上，每個投影存為 [96768, 32]，再加一張 4097 點的曲線座標表——檔案共 611 MiB，佈局與 ComfyUI 的曲線形式（“pruned”）checkpoint 相同。設定 `H3_ADALN_CURVE=<file>` 後，引擎從中構建 AdaLN 排程只需約 0.01 s，而讀取完整的密集投影要約 8.5 s。

在已釋出的 FL2VA checkpoint 上，對於全部 51 個投影以及應用實際使用的排程，曲線形式的值與精確 float64 計算之間的偏差和密集 BF16 路徑一樣小（兩者相對 L2 均為 1.5–1.7e-3，也就是 BF16 舍入誤差）。兩者並非逐位相同，所以相同 seed 會得到略有差異的影片。曲線檔案會記錄來源 transformer 的指紋，並拒絕用於其他 transformer（FL2VA 和 Ref2VA 各需構建一個）。目前這隻省時間，不省磁碟空間：密集權重仍留在 checkpoint 裡，直到計劃中的匯入包把它們去掉。

應用在所有計算模式下都預設啟用它（General Settings > Generation：“Speed up the condition computation with an approximation”）。用某個模型生成時，會在該模型的 int8 快取旁構建 `adaln_fl2va.curve` 或 `adaln_ref2va.curve`（約 7 s，介面顯示“Preparing the computation (first time only)”）；權重有變化時會重建，構建失敗則回退到密集投影。

不限長的生成時長*和*過大的參考影片，最終都會撞上同一個上限——參見下一節。

### 庫級配置

引擎本身（`h3_dit.c`）會直接讀取若干環境變數——`H3_ATTENTION_CACHE`、`H3_ATTENTION_CACHE_DIR`、`H3_INT8_STREAM_MLP`、`H3_QWEN_PREFETCH*`、`H3_ZERO_COPY_WEIGHTS`、`H3_VAE_TILE_PIXELS`、`H3_VAE_INT8`、`H3_DIT_COMMAND_BLOCKS`、`H3_PROFILE`，以及一長串 `H3_DISABLE_*`/`H3_USE_SLOWER_*` 風格的 A/B 診斷開關。這些開關對任何直接連結 `libh3.a` 的人都可用；應用本身正常使用時並不依賴它們，而是透過自己的 UI 和 `H3GenerationParams` 驅動同樣的底層選項。它們在原始碼中的使用處都有說明（可從 [h3_dit.c](../src/model/h3_dit.c)、[h3_gpu.m](../src/gpu/h3_gpu.m) 和 [h3_attention_cache.c](../src/model/h3_attention_cache.c) 看起）。

### 完整注意力如何執行（issue #2）

DiT 的完整注意力（bf16，56 個頭，片段中的每個 token 都是查詢：960x544 下 5 s 約 17k 行，1344x768 下 37k 行）在本項目的開發機上（Apple10 GPU，macOS 26）是一次 MPSGraph `scaledDotProductAttention` 呼叫，並在那裡驗證到了 37k 行。一臺執行 macOS 15.8.2 的 M2 Max 卻在該操作的 encode 內部中止（`EXC_CRASH (SIGABRT)`，位置在 `h3_gpu_sdpa_bf16` 下的 `GPU::ScaledDotProductAttentionOpHandler::encodeNDArrayOp`），發生在 DiT 的第一個塊上，而此前文字編碼器的小型 bf16 SDPA 呼叫已經跑過。沒有完整崩潰報告，就無從知道斷言內容；這個現象符合那種會實際分配出 `[56, S, S]` 分數矩陣（數十 GB）、從而觸發 MPSNDArray 大小限制的版本。因此 `h3_gpu` 會在第一次呼叫之前先決定執行方式（`h3_gpu_set_sdpa_mode`、`h3_gpu.h`）：

- **full**：上述單次呼叫。在執行 macOS 26 或更高版本的 Apple10 GPU 上自動選擇。
- **chunked**：把同樣的注意力拆成分塊執行——一次處理一組頭；如果單個頭的分數矩陣仍超出預算（預設 1 GiB），就一次只處理一個頭再加上一塊查詢行。每一塊都對全部 key 做完整 softmax，因此不需要重新歸一化，算出來的結果完全一樣；各塊透過 MPSNDArray 緩衝區偏移訪問 Q/K/V 和輸出中連續的 head-major 區間，每次呼叫時把行主序輸入轉置到 head-major 暫存區（單次呼叫圖內部也是這麼做的），需要時再把結果轉置回來。其他情況下自動選它（任何 macOS 上的 M1 到 M4）。在 M5 上，18k 行時它和單次呼叫一樣快（每次呼叫 0.84 s 對 0.93 s，56 個單頭分塊），佔用更小（探測程序 2.3 GiB 對 4.7 GiB），結果在 bf16 舍入範圍內一致（最大 0.001）。
- **explicit**：同樣分塊執行，但注意力改用 MPSGraph 的 matmul / f32 softmax / matmul 拼出來，而不是融合操作，適用於該操作本身行為異常的機器。約慢 3.5x，僅供診斷。

`H3_SDPA_MODE=full|chunked|explicit` 和 `H3_SDPA_SCORE_BYTES=<bytes>` 可以覆蓋上述選擇（用於診斷；應用本應能自行正確選擇），`H3_SDPA_LOG=1` 則會為每種不同的呼叫列印一次作業系統、GPU、family、模式、dtype、batch、序列長度、頭數、head_dim、佈局、分塊計劃和緩衝區大小。批次 SDPA 呼叫（SwiftVR 的視窗）規模很小，仍沿用單次呼叫圖。文字編碼器的因果注意力（Qwen，64 個查詢頭對 8 個 KV 頭）在最多 7,936 個 token 時使用自己的核心；超過之後，長參考提示詞以前會落到同一個帶 S x S 掩碼的單次呼叫 MPSGraph 操作上。現在除了 **full**，該回退也分塊執行（`h3_gpu_gqa_causal_graph_bf16`）：每塊處理一個 KV 頭對應的八個查詢頭加上一塊查詢行，key 只取到該塊最後一行，因果掩碼在圖中按座標構建。在強制分塊的 M5 上，8,200 個 token 時每次呼叫 0.25 s（單次呼叫 0.20 s），16,384 個 token 時 0.50 s（單次呼叫 0.80 s），探測佔用分別為 1.07 和 1.94 GiB，與單次呼叫吻合到 0.0005；`./h3_sdpa_tests --probe-gqa 9152` 會跑這樣的形狀。
在最多 7,936 個 token 時，這個核心以前把每條分數行放線上程組記憶體裡，幾千個 token 時每個 GPU 核心還能分到一個執行緒組的空間，而且每個查詢頭都要把所有 key 和 value 重新載入一遍。現在它把分數行放進 256 MiB 的裝置暫存區（按查詢行分批），並在一個執行緒裡跑一個 KV 頭對應的八個查詢頭，每個都沿用以前相同的 key、fma 順序和 128 寬規約（`h3_gqa_causal_group_bf16`；其他頭比例用 `h3_gqa_causal_rows_bf16`），因此輸出與舊版逐位一致：`tests/test_sdpa.c` 會逐一比較每個值。在 M5 上、64/8 頭時每次呼叫：64 個 token 快 2.1x，1,000 個快 2.7x，3,428 個快 4.0x，6,416 個快 6.8x（6.89 s 到 1.01 s），7,900 個快 8.8x。一次使用六張 1344x768 參考圖像的 Ref2VA 執行（6,104 個 Qwen token，1344x768 x 22 幀，2 步，SSD 流式）寫出的幀逐位元組相同；其文字編碼器從 333 s 降到 75 s，整個執行從 728 s 降到 469 s，峰值記憶體多 0.25 GiB（11.41 對 11.15 GiB）。`H3_GQA_ROWS=0` 可恢復舊核心以便比較。`tests/test_sdpa.c`（`make h3_sdpa_tests`）會對照 CPU 參考檢查每種模式和佈局，`./h3_sdpa_tests --probe 18432 56 128` 會在三種模式下執行真實形狀，最後執行單次呼叫路徑，這樣在那裡崩潰的機器會在列印完分塊資料之後才崩潰。M5 上的完整生成（960x544，49 幀，4 個 Turbo 步，8887 個 token）：int8 快取路徑在兩種模式下都耗時 169 s（DiT 114 s 對 110 s），非 M5 模擬（`H3_NAX=0`，SSD 流式，M2 所走的路徑）為 313 s 對 314 s，DiT 峰值為 4.42 對 4.90 GiB（head-major 暫存區）；在該形狀下，分塊注意力輸出在兩種佈局下都與單次呼叫匹配到 0.0005（一個 bf16 ulp）。最終影片仍然不同（模式之間的 PSNR 為 17 到 24 dB），因為 4 步 Turbo 執行會在 200 次注意力呼叫中放大 ulp 級差異——與 int8 快取和 bf16 路徑之間的差異幅度相同（21.7 dB）。**尚未在報告問題的機器上確認**（M2 Max，macOS 15.8.2）；參見該 issue。

## 速度模式

速度模式與計算模式獨立，由高階設定（或 API 的 `speed_mode`）決定引擎採用多大程度的近似：

| 模式 | 引擎設定 | DiT 階段，512x512 / 124 幀（5 s）/ 20 步，M5 |
|---|---|---|
| Standard（`quality`） | 精確；whole-velocity `reuse` 由設定決定（預設 2） | reuse 1 時 557 s |
| Fast（`fast`） | transformer 核心跨 4 步複用，`reuse` 1 | 204 s（約 2.7x） |
| Fastest（`fastest`） | fast + token 縮減 | 189 s（約 2.9x） |

兩種更快的模式都會改變取樣軌跡，所以相同 seed 得到的構圖會與 standard 不同。核心複用會隨步數縮放（steps / 5，最多 4），因此 4 步 Turbo LoRA 執行，實際上只剩下 token 縮減在起作用。引擎不會把核心複用和大於 1 的 whole-velocity `reuse` 一起用，所以這些預設以 `reuse` 1 執行；之前儲存的 `reuse` 設定仍會保留，並在 standard 下重新生效。

所有模式都會用滿全部 50 個 DiT 塊。在 0.2.0 之前，更快的預設還會跳過 5 個按 gate 排名的塊（50 個裡用 45 個）；這會破壞音訊（出現帶音調頻段的響亮寬頻噪聲），所以 0.3.0 放棄了這一做法。塊數仍可作為單獨的高階設定“層數”使用（35–50，預設 50，即 API 的 `dit_layers`），並會警告塊數太少可能破壞音訊。現在省略塊時，用的是 HyperFlow H3 Flash（一個蒸餾版 H3）的順序：先移除 6、21、22，再移除收縮得最多的那些（8、12、23、9、11、4、7、……），而不是 gate 最小的塊：在 47 層時，常規模型上的音訊保持得和 50 層一樣好，pi-H3 也是如此，儘管按 gate 排名已經讓它變噪；到 45 層時兩者都破壞了音訊，gate 排名則差得多（`H3_DIT_LAYER_POLICY=gate` 可恢復舊順序；plans/PI_H3_PLAN.md 8.14）。

省略順序也可以改用 H3-Tiny 的（高階設定中的“省略順序”，API 的 `dit_layer_order`：`h3tiny`）。H3-Tiny 是 H3 的 17B 剪枝版本，它測量了每個塊對影片和音訊 token 的改變程度；這個順序先省略影響最小的塊，並保留音訊最依賴的十二個塊：10、7、9、11、8、13、15，在 42 層時是 6（H3-Tiny 17B 移除的八個塊），接著是 16、14、12、21、19、20、24。在嘗試過的場景中（一隻貓、環境聲、兩個人說話、一把小提琴、參考圖片；pi-H3 4 步和 2 步以及常規模型），HyperFlow 的順序在 42-43 層時會破壞背景聲音，而 H3-Tiny 的順序能把音訊保持到 42 層。到 42 層時，兩種順序都會在 pi-H3 2 步和常規模型中只顯示出兩張參考圖中的第二張；43 層（6 還在）則能保留住。40 層時兩種順序都會破壞音訊。42-43 層時去噪大約縮短 15%（plans/H3_TINY_PLAN.md 2-3）。

### 快速模式（實驗性）

高階設定中 Attention (experimental) 下的 Fast (int8)（API 的 `fast_attention`）會讓 DiT 的注意力改走 [ccv](https://github.com/liuliu/ccv) 的 int8 注意力核心，輸入輸出為 BF16，不再使用引擎自己的路徑。它預設關閉，且只在可用時顯示：應用必須以連結了 ccv 的方式構建（釋出版 `.dmg` 已經連結了 ccv；參見[原生應用](BUILD.md#native-app)），同時 GPU 必須具備神經矩陣加速器（M5）。在其他環境請求它會直接報錯，絕不會悄悄回退。

在 24 GB M5 上以 768x768、15 s、20 步、seed 7 測量（命令列驅動）：13727 s → 9506 s（1.44x，省 70 min），峰值記憶體佔用 21.09 → 22.35 GiB。收益隨畫布尺寸和片段長度增長，在 256x256 下幾乎為零；它還能疊加在速度預設之上（見下表）。相同 seed 會得到與 standard 不同的影片。對多個提示詞和 seed 的並排對比沒有發現一致的質量損失，但這並不能證明兩者質量相同。

### Sol-Attn（實驗性）

Attention (experimental) 下的 Sol-Attn (sparse)（API 的 `sol_attention`）會讓 DiT 的注意力改走 ccv 的 int8 Sol（塊稀疏）核心（`NAInt8SolAttentionKernel`）：以 64 個 token 為一塊，透過摘要進行比較，距離遠且影響小的塊用摘要來近似。與 pi-H3 釋出者的做法相同，前 2 個塊仍走常規路徑，影片之前的行（文字、條件、音訊）從不做近似。稀疏度對應 ccv 的閾值 `tau`：Faster 為 0.5，Fastest 為 1.0（API 的 `sol_tau`）。它需要快速模式所要求的條件，但不能與快速模式同時啟用。

在 24 GB M5 上測量，pi-H3 2 步，pixel head 864x480，124 幀（命令列驅動，沿用應用的設定，各跑一次）：137.3 s → 101.3 s（0.5）和 94.7 s（1.0），峰值記憶體多約 1 GB。兩個場景的畫面都保持住了，沒有可見的塊接縫，但構圖與 standard 不同，音訊大了 4 到 8 dB。

不使用 pi-H3 時（透過應用的 API，int8 注意力快取，20 步，`reuse` 2，貓的提示詞，seed 7，5 s，各跑一次），去噪耗時如下：

| 尺寸 | Standard | Fast (int8) | Sol 0.5 | Sol 1.0 |
|---|---|---|---|---|
| 512x512 | 307.4 s | 296.3 s (-4%) | 256.9 s (-16%) | 246.4 s (-20%) |
| 960x544 | 861.6 s | 749.8 s (-13%) | 654.0 s (-24%) | 541.6 s (-37%) |

在 960x544 下，峰值記憶體從 4.71 GiB 升到 6.89 GiB（交給 Sol 的 FP16 Q/K/V 和輸出，再加上 ccv 的暫存區；這些都會隨 token 數增長，而記憶體計劃沒有把它們算進去）。畫面保持住了，沒有接縫，與 standard 相比 PSNR 為 16 到 20 dB，和 fast 模式的差距大致相當。音訊在 512x512 下輕了約 10 dB，在 960x544 下則基本相同，所以 pi-H3 中看到的音訊變響並不是普遍現象。10 s 或更長的片段、圖像輸入、SSD 流式和速度預設都還沒用它試過。細節見 [`plans/PI_H3_PLAN.md`](../plans/PI_H3_PLAN.md) 第 8.15 和 8.15.1 節。

### 實測生成時間

一組在 24 GB M5 上透過應用 API 執行的網格測試（2026-10-02/03）：方形，int8 注意力快取，20 步，提示詞“A cat playing with a ball of yarn.”，seed 7，各跑一次，計時為從請求到檔案完成的牆鍾時間。Standard 使用預設 `reuse` 2；fast 和 fastest 使用 `reuse` 1 加核心複用 4。每個單元格是快速模式關 / 開。

| 尺寸 | 長度 | Standard | Fast | Fastest |
|---|---|---|---|---|
| 256x256 | 5 s | 1:34 / 1:39 | 1:08 / 1:09 | 0:58 / 0:58 |
| 256x256 | 10 s | 2:54 / 2:54 | 1:48 / 1:48 | 1:28 / 1:28 |
| 256x256 | 15 s | 4:24 / 4:19 | 2:44 / 2:44 | 2:08 / 2:08 |
| 512x512 | 5 s | 5:59 / 5:39 | 3:44 / 3:29 | 2:44 / 2:38 |
| 512x512 | 10 s | 15:56 / 13:35 | 9:25 / 8:10 | 6:14 / 5:39 |
| 512x512 | 15 s | 30:08 / 24:27 | 17:16 / 14:10 | 11:05 / 9:25 |

- 片段越大、越長，預設帶來的幫助越明顯：相對 standard，fast 快 1.4–1.75x，fastest 快 1.6–2.7x。
- 快速模式在 256x256 下沒有作用（5 s 時反而比 standard 慢 5%）。在 512x512 下，5 s 節省 3–7%，10 s 節省 9–15%，15 s 節省 15–19%，包括預設在內。15 s 512x512 片段的最快設定——fastest + 快速模式——耗時 9:25，而 standard 為 30:08。
- 在 256x256 下，時間大致與長度成正比（5/10/15 s 為 1 : 1.9 : 2.8），在 512x512 下增長更快（standard 為 1 : 2.7 : 5.0）。
- 36 次執行的 swap 都保持在 559 到 715 MiB 之間：512x512 15 s 能塞進 24 GB。

## LoRA

介面卡從不會被融合進快取檔案。[h3_lora.c](../src/model/h3_lora.c) 在每次生成時把每個檔案讀取一次，把其中的張量對映到引擎自己的權重佈局（ComfyUI 和 diffusers 以連續儲存方式儲存注意力的 q/k/v，官方 checkpoint 則按頭交錯儲存；diffusers 還會交換 SwiGLU `fc1` 的兩半），並沿 rank 方向拼接整個堆疊。每當一個塊的權重到達 GPU——常駐權重在載入時一次，流式權重（int8 快取、SSD）每一步——每個投影都會用一次原地 matmul 加上 `Σ strength_i · alpha_i/rank_i · B_i A_i`。這個 delta 遠小於一個 int8 或 BF16 步長，因此用隨機舍入加入（直接四捨五入會悄悄丟掉其中大部分）；舍入噪聲是確定性的，所以相同 seed 能復現相同的影片。

覆蓋範圍：50 個 DiT 塊和 2 個 token-refiner 塊的 `qkv`、`out`、`fc1`、`fc2`。檔案中的其他內容（`adaln_proj`、`final_layer`、……）會被忽略，模型管理器會顯示這類張量有多少個。在 M5 上以 512x512 / 39 幀 / 4 步測量：lightx2v Turbo LoRA（rank 128，覆蓋全部 50 個塊）使用 int8 快取時每步增加約 1.8 s（7.5 → 9.3 s），使用 SSD 流式時約增加 2 s（11.9 → 13.9 s）；再疊加一個 rank-16 LoRA 則沒有可測量的開銷。它的 diffusers 和 ComfyUI 發行版會生成逐位相同的影片。

### 步進規則與音訊偏移

引擎通常按官方流水線的 Euler 規則步進。有些少步蒸餾模型改用了 **re-noise** 規則訓練——也就是 ComfyUI `lcm` 取樣器的規則，LCM/DMD 風格的介面卡一般推薦用它：每一步由模型的 velocity 得到乾淨 latent 預測 `x0 = x + σ·v`，下一步則從下一個 sigma 處的全新噪聲開始，`x = (1 − σ_next)·x0 + σ_next·ε`。噪聲由 seed、步數和元素位置雜湊得到，所以相同 seed 仍能復現相同影片（`h3_params.sampler`；[h3_host.c](../src/core/h3_host.c)，以及 [h3_shaders_blocks.metal](../src/gpu/h3_shaders_blocks.metal) 中的 `h3_renoise_bf16`）。Re-noise 每一步都要重新求值，因此去噪器複用只能為 1。有些介面卡訓練時用的音訊 sigma 偏移也不是引擎預設的 3（`h3_params.audio_sigma_shift`）。

模型管理器中的每個 LoRA 都有這兩個設定：

- **步進規則**：Auto、Euler 或 re-noise。Auto 會採用檔案後設資料裡宣告的值，沒有宣告就用 Euler；絕不會根據檔名去猜。目前只有 DMAD 的檔案會宣告（其 `sampling` 後設資料寫著“re-noise step rule”和“audio shift 2”）；其他介面卡請按釋出者的說明設定。
- **音訊偏移**：留空表示使用後設資料中的值；後設資料也沒有時用預設值 3。

只要任一已啟用的 LoRA 要求 re-noise，任務就會用 re-noise；音訊偏移以堆疊順序中第一個為準。設定摘要和每個項目影片的記錄都會顯示這兩項。

pi-H3 介面卡的音訊偏移預設是 12，也就是影片的偏移，而不是 3。釋出者的流水線（LakonLab）把音訊放在偏移 3 上，但在那裡，已釋出介面卡的音訊預測在最後幾個低音訊 sigma 處（2 步時為 0.62，4 步時為 0.36）會變成 100 Hz 以下的響亮隆隆聲，不管有沒有 pixel head，也不管是 672x384 還是 1344x768，情況都一樣。改用影片的 sigma 後，4 步時所有試過的場景噪聲底都降低了 20-30 dB，接近 20 步的水平，構圖和運動不變；2 步時，四個場景降低了 16-25 dB，但第五個場景（512x512，3 s）裡隆隆聲仍在。把該條目的音訊偏移改成 3 就能恢復釋出者的時序。細節見 [`plans/PI_H3_AUDIO.md`](../plans/PI_H3_AUDIO.md)。

在 M5 上以 448x256 和 672x384、5 s、4 步、3 個提示詞 x 2 個 seed 做對比（DMAD 用 re-noise 和音訊偏移 2，對照使用 Euler 的 lightx2v Turbo v1.2 LoRA）：兩者耗時相同。Turbo 的細節明顯更多；不過它在 12 個影片中有 4 個出現彩色光斑或亂碼的燒錄字幕，DMAD 則沒有，代價是 DMAD 的音樂輕了 6-11 dB。改用 Euler 執行時，DMAD 看起來平淡發虛——請使用介面卡訓練時所用的規則。Turbo 是 Euler 介面卡，用 re-noise 時會出現重影。

## 參考條件控制的成本：為什麼更大的參考並非沒有代價

Ref2VA 的參考並不會編碼一次就快取起來——DiT 在每一層、每個去噪步都會把它和主影片/音訊 latent 一起重新做注意力。注意力的成本至少隨 token 總數呈二次增長，所以更大或更長的參考會讓*整個*生成的成本成倍上升，而不只是多一次編碼的開銷。實測過的大型/長參考案例跑了 4 個多小時才完成（結果正確，但很慢）。上文說的按記憶體自動調整尺寸能降低極端情況的風險，但改變不了這種縮放關係。

**如果帶參考的生成異常緩慢**：請換用更小/更短的參考、減少去噪步數，或調高 `reuse`。真正極端的情況會直接返回明確的錯誤（MPSGraph 回退路徑有 512 MiB 的注意力掩碼上限，見 [h3_gpu_attention.m](../src/gpu/h3_gpu_attention.m)），而不是冒險因記憶體不足而崩潰。

### 在執行前檢查請求

`h3_plan_generation`（h3.h）不用載入權重、也不用解碼媒體，就能在半秒左右算出一次生成需要什麼：它讀取每個參考的尺寸和長度，選出生成要用的畫布和幀數，用同一套程式碼統計文字編碼器和 DiT 的 token（如果實際生成時計數不同會給出警告），並估算各階段的峰值記憶體。`h3_generate` 會先呼叫它，在載入任何內容之前就拒絕結論為“過大”的請求；`H3_PREFLIGHT=0` 可跳過這一步。應用會在參考列表下方顯示計數，並根據結論禁用 Generate 按鈕；`H3SPIKE_PLAN=1` 會讓 CLI 把這些資訊列印出來。

- **Token。** 參考影片每 4 幀會增加 `(W/32)*(H/32)` 個 DiT token，每 24 幀增加同樣數量的 Qwen token；讀取的長度最多與輸出一致。曾讓一臺 24 GB Mac 重啟的 243 幀 1120x640 參考，增加了 42,700 個 DiT token 和 7,700 個 Qwen token，使 256x256 輸出的 DiT 序列從 5,522 個 token 漲到 55,922 個（Qwen 的輸出也會變成 DiT 行，其中包含圖像 token），DiT 計算量約為原來的 26 倍。
- **限制。** Qwen 自己的因果注意力核心最多接受 7,936 個 token（這個上限來自原核心把 F32 分數行放在 32 KiB 執行緒組記憶體裡；保留它是為了讓更長的提示詞維持原有結果）；超過之後會走 MPSGraph 回退，超過 16,384 個 token 則直接拒絕。規劃器會提前攔下這些情況——而不是等參考影片編碼了好幾分鐘之後——並對回退給出警告。在執行 macOS 26 或更高版本的 M5 上，回退是一次呼叫，只多佔其掩碼和 0.25 GiB（9,261 個 token 時為 7.84 GiB）；在其他機器上它分塊執行，按 1.1 GiB 加每 token 36 KiB 計算（在強制分塊的 M5 上，16,384 個 token 時實測比輸入多 1.3 GiB）。
- **記憶體。** 每個階段的記憶體由固定部分加每 token 部分構成，用 `H3_MEMORY_TRACE=1` 在 24 GB M5 上測得（GGUF 匯入、SSD 流式、應用的 `H3_QWEN_PREFETCH_DEPTH=1`），並與各階段自己的分配核對：文字編碼器 4.8 GiB（每多預讀一層加 1.8 GiB，有圖像或影片時再多 0.5 GiB），再加每 token 253 KiB（其中 176 KiB 是自己的緩衝區，其餘是它注入的視覺輸出和它的輸出）；Qwen 視覺塔 1.5 GiB，加最大圖像每 patch 39 KiB；DiT 4.0 GiB 加每 token 199.5 KiB（實測 190），當線性層以 int8 執行時則是每 token 126 KiB（帶 tensor 單元的 GPU，且不使用 SSD 流式或 HyperFlow checkpoint；使用 int8 快取時實測 116），另外每個文字行多 64 KiB；影片 VAE 編碼器則是其分塊估算，加上解碼後的參考（F32）和 0.6 GiB。每次實測執行都低於估算值。超過 RAM 的 85% 判為“緊張”（預計會 swap），超過 125% 判為“過大”，因為把 swap 耗盡正是 Mac 重啟的原因。
- **時間。** DiT 成本比是相對於同一項不帶參考的生成算出來的，統計了每 token 的投影開銷和每對 token 的注意力開銷（在 26,880 個 token 時兩者相等）。應用用它來縮放去噪時間的估算，再加上按每像素幀 14 µs（在 M5 上實測）計算的參考影片 VAE 編碼。
- **測量。** `H3_MEMORY_TRACE=1` 會列印每個階段的峰值佔用，由程序內的一個執行緒每 20 ms 取樣一次。`H3_MEMORY_LIMIT_GIB=n` 會在佔用超過 n GiB 時終止程序：用來測量那些可能放不下的任務，因為一旦 Mac 開始大量 swap，另一個程序裡的監視器（`ps`）也會卡住。
- **編碼器使用自己的自動釋放池。** 測量發現，每次 Qwen 視覺呼叫（它有自己的 GPU 和權重）都會留下約 1 GiB 的自動釋放 Metal 物件，直到整個生成結束才釋放；對於 243 幀參考的 11 個雙幀塊，累計約 11 GiB。現在 `h3_generate` 裡的視覺、影片 VAE、音訊 VAE 和文字編碼器呼叫各自跑在一個池裡（`h3_autorelease_push`）；連續三次視覺呼叫穩定在 1.2 GiB。

### RefMods：儲存的參考 latent

RefMod（`h3_refmod.h`）是一種 `.safetensors` 檔案，用來儲存原本每次都要由參考路徑重新計算的內容：Ref2VA 影片 VAE 對圖像或影片的歸一化 latent，F16 `[1,24,T,H,W]`，或音訊 VAE 的 `[1,32,2,T]`；頭部帶有一段 `refmod_meta` JSON 字串（名稱、型別、模式、latent 尺寸、來源、格式版本）。格式與 ComfyUI 節點包 [ComfyUI-MiniMaxH3Mod](https://github.com/Luisacaotica/ComfyUI-MiniMaxH3Mod)（MIT）相同：可以讀取格式 2-4 的單檔案和格式 5 的包（`ref_0..ref_N-1` 成員），而這裡寫出的檔案是格式 4，所以也能在那個節點包里載入。我們沒有複製它的任何程式碼；算術邏輯是按它的定義重新實現的，並對照 PyTorch 校驗過（`tests/test_refmod.c`、`tools/dump_refmod_fixture.py`）。

- **在生成中。** `H3_REFERENCE_REFMOD` 是一種參考型別，帶有 `strength` 和包成員 `member`。規劃器和 `h3_generate` 讀取檔案頭部獲取其佈局條目（`h3_refmod_reference`），根據成員內容把它計入 9 個圖像 / 3 個影片 / 3 個音訊輸入；參考行按請求順序打包，RefMod 的 latent 會在原本放置編碼結果的位置載入並 patchify，音訊成員則進入音訊行。該 latent 正是此引擎自己的編碼器會產生的值（`h3_real_refmod_test` 會把 Full RefMod 的行和普通路徑對照檢查到 F16 舍入），因此一張圖像的 Full RefMod 就等於把該圖像作為參考、使用 RefMod 自己的畫布，省去了編碼，也不經過 Qwen 的檢視。畫布是唯一的區別：普通圖像參考會調整到輸出面積（或在“max”策略下限制為 2048 px），而 RefMod 保持其製作時的尺寸（預設短邊 1024 px），所以它可能比同一張圖像作為普通參考增加更多參考 token。Qwen 拿到的是一個隱藏呈現（`H3_PRESENTATION_HIDDEN`），沒有標籤也沒有視覺跨度；如果沒有其他視覺內容，提示詞會單獨在 Ref2VA 文字編碼器上編碼。僅以 RefMod 為參考的生成仍會執行 Ref2VA checkpoint。適用於每條 Ref2VA 參考行的噪聲增強，在這裡也同樣生效。
- **強度。** 1 表示直接使用儲存的 latent。小於 1 時，和上游的 Apply 節點一樣，latent 會向其模糊副本混合：`s*z + (1-s)*blur(z)`，其中 `blur` 先把 latent 平均池化到 `(t, max(1,h/8), max(1,w/8))`，再以三線性插值還原（`align_corners=False`）；音訊 latent 則把每條序列沿時間池化到 `max(1,t/8)`。這是模糊，不是注意力權重，而且這裡用 F32 計算（上游為 F16）。
- **製作一個**（`h3_refmod_extract`，“Save as RefMod…”表單，`POST /api/refmods/extract`），遵循上游提取器的規則：源只會縮小、絕不放大，短邊最多 1024 px 且為 32 的倍數（之後短邊至少 320）；影片保留 `min(F,16)` 幀均勻分佈，並向下對齊到 17k+5 幀（少於 5 幀時只用第一幀），然後由 Ref2VA VAE 編碼。**Full** 會儲存該 latent。應用和 API 只製作 Full RefMod：在 2026-11-05 的測試中，一個角色的壓縮 RefMod 只保住了粗糙的顏色，因此這個選項被去掉（在別處製作的壓縮檔案仍可載入）。引擎保留了上游的壓縮功能，供測試使用。**Compressed**（上游叫“training”）會把它平均池化到長邊 16 個單元的均勻網格（token 更少：一張 1024 px 圖像的 2048 個變成 256 個），舍入到 F16，再用 Adam（lr 0.02，預設 500 步）細化，使其三線性上取樣結果在均方誤差上逼近完整 latent。壓縮就這麼多：不訓練模型，不會學到任何關於人的資訊，但會損失細節和運動。音訊 RefMod 始終為 Full（最多 15 s，即參考音訊的上限）。與上游的差異：幀從引擎計數的 24 fps 幀中選取，調整尺寸使用 AVFoundation 而非 Lanczos。
- **堆疊圖像**（“Stack Images into a RefMod…”，`h3_refmod_extract_params` 中的 `image_paths`，API 中的 `"paths"`）遵循上游的“stack”來源，也就是已釋出身份 RefMod 的形態（20-22 張 512 px 照片，Full）：2 到 32 張靜態圖，每張單獨編碼，再沿 latent 的時間軸拼接，每張圖像佔一幀；因此檔案型別為“video”，`latent_t` = 圖像數量，來源為“stack”。Full 模式下，第一張圖像決定畫布（短邊最多到上限，這裡預設 512），其餘圖像縮放以覆蓋畫布並在中心裁剪；壓縮模式會把每張圖像池化到第一張圖像的網格，再對照它自身的編碼做細化。真實測試會檢查每個堆疊幀是否等於該圖像單獨製作的 RefMod。
- **未實現：** 上游的 `copies`、保留預設、逐步強度曲線、實驗性的“解碼後展示給 Qwen”路徑、堆疊影片，以及把多個來源合併並掩碼到同一個檔案。包按成員逐個讀取；應用只寫單檔案。

## AI 影片超解析度（SwiftVR）

“Enlarge Video”除了調整尺寸、MetalFX 和 Real-ESRGAN 放大器之外，還提供引擎自帶的 SwiftVR 實現（arXiv 2606.09516）：一個基於 Wan2.2-TI2V-5B 的單步影片修復模型，配有一個小型因果自編碼器（Restoration-aware Autoencoder，ReAE）。設計和全部測量都在 `plans/UPSCALE_PLAN.md` 裡；簡要版本如下：

- **權重。** 不隨應用捆綁。應用會從 Hugging Face 下載 20 GB 的 float32 safetensors，固定使用 H-oliday/SwiftVR 中最後一個在模型卡里宣告這些檔案為 Apache License 2.0 的修訂版（`5e89ae51d1`，2026-09-24；該倉庫後來的 Research License 依據其第 14 條，讓較早的 Apache-2.0 釋出版繼續按 Apache-2.0 適用，且檔案是同一批物件），在展示許可宣告後下載到 `~/Library/Application Support/H3MacPi/Upscalers/SwiftVR`。物件 id 與固定值不符的列表會被拒絕；每個下載檔案都會按其 id 校驗 SHA-256（不一致的檔案會被刪除）；權重旁邊會寫入 `H3VSR_PROVENANCE.json` 和 Apache License 2.0 文字（`SwiftVRModelSetup.swift` 中的 `SwiftVRModel`；UPSCALE_PLAN 附錄 A.5），隨後一次性轉換成 `.h3vc` 快取：有 tensor 硬體的 GPU（M5）上用 int8（每行一個 scale，4.6 GB），其他機器上用 BF16（8.9 GB）。常量條件（時間步 1000、固定提示詞的交叉注意力 key 和 value）會預先算進快取，因此文字或時間嵌入器都不會執行。轉換完成後，20 GB 的原始檔案（`transformer/diffusion_pytorch_model.safetensors`）可以刪除：它的指紋會先寫進 `transformer/H3VSR_REMOVED`，之後快取會對照這條記錄而不是檔案來校驗（`h3_vsr_remove_original_weights`）。執行時只讀快取和幾個小檔案（config.json、ReAE、提示詞嵌入），所以輸出逐位元組一致。若再次轉換，需要重新下載。
- **流水線。** 輸入先雙線性縮放到目標尺寸，填充到 32 的倍數，然後由 ReAE（空間 16x、時間 4x、48 通道）按先 28 幀、後 24 幀的方式分塊編碼，自編碼器狀態會跨塊傳遞；接著由 30 塊 DiT 在一次前向中完成修復（`z_hq = z_lq - v`），最後解碼。DiT 的自注意力採用無掩碼的移位視窗方案（16x16 token 視窗，覆蓋完整時間範圍，視窗交替偏移半個視窗）；每個視窗只用自己擁有的行作為查詢。分塊完全遵循參考協議（最後一塊填充到 4k+1 幀，並在前面接上前一塊的 latent），因此輸出與官方實現一致：與作者程式碼的 float32 執行相比，修復後的 latent 為 51 dB，8 位幀為 48 dB（int8；BF16 上分別為 60 和 51 dB）。
- **核心。** DiT 跑在跟生成器相同的 int8/BF16 TensorOps 線性層上；FFN 中 14336 寬的規約拆成兩個 K 方向連續的一半來跑，GELU 融合進量化裡。ReAE 的 3x3 卷積和 MemBlock 在帶填充的 BF16“網格”上以抽頭累加的 `matmul2d` 乘積形式執行（`h3_vsr_tapconv_bf16_nax`），其餘層跑在小網格核心上；沒有 tensor 硬體的 Mac 會回退到 F32 MPSGraph。
- **輸出匹配。** 每個分塊解碼後的幀會按通道做偏移，使其均值等於輸入的均值（模型輸出整體偏亮約 3/255；由 `h3_vsr_open_params` 裡的 `color_match` 控制，在一致性測試中關閉）。“SwiftVR 4x then shrink”方式（API 中的 `swiftVRFourX`）先以 4x 修復，再用標準縮放縮小幀（`HalvingChunkScaler`）：在柔和源上，盲測中它比直接 2x 更受歡迎（`plans/UPSCALE_PLAN.md` 附錄 A.3），耗時約為四倍。
- **分塊。** 當一塊的估算佔用（權重 + 每 token 約 150 KB + 每輸出像素約 1.5 KB + F32 幀）超過 GPU 建議工作集的 90% 時，引擎會在 32 px 網格上把每幀切成大小相等的分塊（重疊至少 128 px），每塊用獨立的 ReAE 狀態和 DiT 做一次修復，再在重疊處用線性斜坡融合（`h3_vsr_tile_plan`、`h3_vsr_tile_weights`，核心 `h3_vsr_tile_accumulate_f32`）。分塊數量取估算值能放下的最小值。在 24 GB M5 上，544x960 放大到 4x（2176x3840）會變成 2 x 2 個 1152x1984 分塊：第一塊約 44 s，之後每塊約 40 s，峰值常駐 16.0 GiB（約為直接 2x 的五倍）。`H3_VSR_TILES=CxR` 可強制指定網格，`H3_VSR_TILE_OVERLAP` 可強制指定重疊值，用於測量。
- **成本（M5，24 GB，int8）。** 960x544 -> 1920x1088：每個 24 幀分塊約 8.2 s（ReAE 編碼 0.5，DiT 6.2，ReAE 解碼 1.7），5 s 片段約 40 s，常駐 GPU 記憶體約 10 GiB。384x272 -> 768x544：每塊約 4 s。進度按 DiT 塊彙報，Cancel 會在塊邊界生效。生成、快取構建或匯入正在進行時，SwiftVR 會被拒絕，因為它需要佔用整個 GPU。
- **工具。** `build_vsr_cache` 可在命令列轉換權重；`tests/test_real_vsr.c` 會用官方實現的轉儲來校驗引擎（`tools/dump_swiftvr_fixture.py`）；`h3_vsr_bench` 為單個分塊各階段計時。

## 逐幀 AI 修復（SeedVR2）

Enlarge Video 的“SeedVR2”方法是引擎自己實現的 SeedVR2-3B（`h3_seedvr2.c`）——ByteDance Seed 的單步擴散修復器，參照 mflux 的 MLX 實現編寫，並逐階段做了對照檢查。設計說明和測量在 `plans/UPSCALE_PLAN.md` 附錄 A.7 中；簡要版本如下：

- **權重。** 直接讀取 MLX affine 8 位匯出（`mlx-community/SeedVR2-3B-mlx-int8`，固定修訂版，已校驗 SHA-256，上游為 Apache License 2.0 並已宣告）：引擎在載入時於 GPU 上把每個線性層反量化成 BF16（約 1.5 s，常駐 6.5 GB）；VAE 的 F16 權重在 MPSGraph 路徑上變成 F32，在 TensorOps 路徑上變成 tap-major BF16。沒有快取檔案，也沒有轉換步驟。（曾測過把 transformer 再量化為每行 int8，但沒有采用：每幀快 0.8 s，但質量只有 41.8 dB 而不是 52 dB；`H3_SV2_INT8=1` 可開啟。）
- **一次一幀。** 影片模型按參考實現處理圖像的方式執行（T = 1）：輸入幀先用 PIL 的雙三次插值縮放到輸出尺寸，填充到 16 的倍數，再由因果 3D VAE 編碼（因果卷積的每個時間抽頭看到的都是同一幀，因此各自摺疊成一個 2D 卷積）；32 塊 transformer 在 t = 1000 時，根據 [noise, latent, mask] 和固定文字嵌入一次性預測 velocity；隨後 `z = noise - v` 被解碼、裁剪，並用參考實現的小波 + L*a*b* 直方圖遷移與輸入做顏色匹配。影片的每一幀使用相同的噪聲（同一個 seed），因此重繪出的細節在幀間保持穩定。
- **注意力。** transformer 的視窗注意力（在調整為 45×80 的 token 網格上使用 3×3 視窗，奇數塊偏移半個視窗，58 個文字 token 追加到每個視窗）每個影片佈局只構建一次：長度相等的視窗分批處理，q/k 按頭做 RMS 歸一化，並由一個核心完成旋轉（視窗相對 3D RoPE），文字 token 的輸出在各個視窗上取平均。
- **tensor 硬體上的 VAE。** 在 M5 上，VAE 跑在 ReAE 的填充 BF16 網格上：每個卷積都是 `h3_gpu_vsr_tapconv_bf16`（3×3 為 9 個抽頭，1×1 為 1 個，殘差在內部相加；步幅 2 的卷積按奇數位置上的步幅 1 結果處理），GroupNorm + SiLU 在網格上分三遍執行（`h3_sv2_grid_gn_*`），Upsample3D shuffle 也在網格上完成；只有兩個注意力塊走 F32 路徑。transformer 的文字流在 128 行上執行，MLP 是 SwiGLU 核心兩側的兩個線性層，所以它的所有線性層都用直接的 TensorOps 核心。`H3_SV2_VAE_F32=1` 會保留 F32 MPSGraph 路徑（所有沒有 tensor 硬體的 Mac 都走這條）。
- **資料（M5 24 GB）。** 在 512×288 幀上與 MLX 參考對比：編碼器 latent 40.6 dB（F32 路徑上為 45.7），解碼器 59.4 dB（67.6），整幀 51.5 dB（bf16 舍入；參考本身跑的是 fp16）。672×384 → 1344×768：每幀 4.1 s（編碼 0.7 s，transformer 1.9 s（受 GPU 限制），解碼 1.2 s），峰值活動 GPU 記憶體 9.5 GiB；960×544 → 1920×1088：每幀 10.3 s，12.7 GiB。同一塊 GPU 上的 F32 路徑：1344×768 下為 6.1 s 和 10.9 GiB。附錄 A.6 中測量的 MLX-Swift 移植，在同一輸入上每幀需要 19.6 s。
- **開關。** `H3_SV2_TRACE=1` 列印各階段耗時，`H3_SV2_SYNC=1` 讓這些計時與 GPU 同步，`H3_SV2_NO_NAX=1` 讓 BF16 線性層留在 MPSGraph 上，`H3_SEEDVR2_MODEL_DIR` 可讓應用指向另一個模型資料夾。`make h3_seedvr2_tests` 會把每個階段與參考轉儲比較（`H3_SEEDVR2_FIXTURE`）；`h3_seedvr2_cli` 可修復 PNG 幀。

## 在 H3 自己的畫布上重新生成（Open-H3 Regenerate）

Enlarge Video 的“Open-H3 Regenerate”方法並不是幀縮放器：它會用片段自己的 latent，在更大的畫布上重新跑一遍生成流水線，也就是 NVIDIA 的 Open-H3-Regenerate-2K 配方去掉其中的 LMS Sharp 部分（`plans/UPSCALE_PLAN.md` 附錄 A.4 記錄了各項門檻實驗，A.5 有版本和許可資訊）。由 `OpenH3Regenerate.swift` 驅動：

- **步驟。** 片段的 `.h3lt`（每次生成都會寫入，`h3_params.save_latent_path`）先由 LBH 的 3D 卷積 latent 放大器加寬到目標網格（`h3_latent_upscale_file`，F32 MPSGraph conv3d，960×544 → 1344×768 × 37 個 latent 幀耗時 19 s）；然後執行 `h3_generate`，把 `initial_latent_path` 指向該檔案，`video_sigmas` 由重繪強度決定：light（預設）為 0.4、0.2、0，medium 為配方里的兩步 0.7、0.494118、0，strong 為配方里的三步 0.909375、0.857143、0.666667、0（不同的倍數可能得到不同的畫面，`plans/UPSCALE_PLAN.md` 附錄 A.8）。起始狀態為 `(1 − σ₀)·z_up + σ₀·ε`，使用片段的 seed，隨後是 Euler 步（CFG 1）；音訊 latent 保持乾淨並帶入輸出，幀照常解碼寫出。LoRA 是 Open-H3 refiner（rank 384，強度 1）和 LightX2V Turbo v1.2（強度 1；載入器會應用其 alpha/rank），由普通載入器疊加在使用者當前的 checkpoint 上，並使用使用者的計算模式（FL2VA int8 快取或 SSD 流式；始終是 FL2VA transformer，因為畫面由 latent 承載，而且不輸入參考）。提示詞就是片段的提示詞。
- **尺寸。** DiT 畫布就是已釋出的上限（`H3_MAX_PIXELS`，768×1344），所以輸出就是畫布本身：用所選倍數乘以影片尺寸，舍入到 32 的倍數，再按寬高比縮小直到放得下（`OpenH3Plan`）；672×384 × 2 正好是 1344×768，960×544 在任何倍數下都會變成 1344×768（寬高比變化 0.8 %），1024×576 也一樣。這裡不用引擎的內部渲染加主機放大路徑：那條路徑要求渲染畫布的寬高比與輸出完全一致且為 32 的倍數，對於 1920×1088 只有 960×544 滿足。×2 尺寸的影片（其 latent 是幀尺寸的一半）按幀尺寸規劃，latent 按更大的比例加寬。尺寸相同時，如果 latent 網格已經匹配，就跳過放大器。
- **適用條件。** 項目影片必須有自己的 latent，且幀數與片段一致：`H3LatentFileInfo` 會讀取 `.h3lt` 頭（`h3_latent_file_info`），幀數必須與記錄相符。拼接影片只保留最後一個片段的 latent，因此要透過其片段來重新生成；匯入的影片沒有 latent。放大副本和續接一樣，指向原影片的 latent。
- **權重（附錄 A.5，步驟 3）。** 設定表單會下載固定修訂版的 `lora/open_h3_regenerate_2k_lora.safetensors`（FP32，rank 576 = refiner 0–383 | Turbo 384–511 | Sharp 512–575，alpha = rank，強度已摺疊進 B），校驗其 SHA-256，然後由 `h3_lora_extract_ranks`（`h3_lora_extract.c`）逐張量流式處理，把 lora_A 的行和 lora_B 的第 0–383 列保留為 BF16（4.15 GB；合併檔案的 `__metadata__` 會擴充套件來源和範圍）；隨後會刪除合併檔案。載入器把結果當作普通的 diffusers 佈局介面卡來讀（`make test` 會在合成的合併檔案上執行 `h3_lora_extract_tests`，並檢查 `h3_lora_inspect` 能否識別它）。latent 放大器的 BF16 檔案（與 LBH 倉庫中的是同一物件），以及倉庫的 LICENSE、NOTICE、README 和合並記錄，都儲存在它旁邊；Turbo v1.2 在名稱和大小匹配時會使用 LoRA 資料夾裡的副本（寫記錄時會檢查其雜湊），否則從固定的修訂版下載。記錄（`H3VSR_PROVENANCE.json`）包含每個雜湊、提取範圍和許可宣告；表單會顯示 MiniMax H3 Community License 的宣告和連結。
- **成本（附錄 A.4 和 A.8，M5 24 GB）。** int8 快取模式下 1344×768 × 56 幀：318 s，峰值 14–15 GB；表單據此按幀數 × 像素數估算（在應用裡：672×384 × 56 幀 → 1344×768 用時 4:19）。與同尺寸 SwiftVR 的質量對比見 A.4：符合許可的配置（refiner + Turbo）能以生成級質量重繪紋理，但在那裡的無參考指標上低於 SwiftVR，因此仍標為“實驗性”。
- **開關。** `H3_OPENH3_MODEL_DIR` 可讓應用指向另一個模型資料夾（`latent_upsampler/…`、`open_h3_refiner_r384_bf16.safetensors`、可選的 `turbo/…`）。

## 許可證

MIT——參見 [LICENSE](../LICENSE)。第三方宣告（一項改編自 ccv FlashAttention 實現的 Metal 核心設計）見 [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md)。推理引擎源自 Salvatore Sanfilippo 的 [antirez/h3.c](https://github.com/antirez/h3.c)。

**釋出生成的影片。** MiniMax H3 的許可證（其 Acceptable Use Policy 第 12 條）要求明確披露影片由 AI 生成。應用的“Export Video…”可以在右下角加上“AI-generated with MiniMax H3”（預設開啟）；如果不用它，請使用平臺的 AI 標籤或描述。應用寫出的每個 MP4 也會在檔案後設資料裡記錄這一點。

**影片會記錄哪些自身資訊。** 生成、拼接和匯出的影片都帶有一個 XMP 包（MP4 `uuid` box），其中包含 IPTC 標準欄位（Photo Metadata 2025.1 / Video Metadata Hub 1.7）：`Iptc4xmpExt:AIPromptInformation`（提示詞；拼接影片還包括每個片段的方向）、`AISystemUsed`（MiniMax H3）、`AISystemVersionUsed`（FL2VA / Ref2VA）和 `DigitalSourceType`（trainedAlgorithmicMedia），另外還有 `xmp:CreatorTool`，以及能重現該影片的設定（與其 `.json` 記錄相同，絕對路徑截斷為檔名），以 JSON 形式放在 `h3macpi:GenerationSettings` 裡。如果關掉 Export Video… 裡的“Record the prompt and generation settings in the file”，則只記錄它是 AI 生成的、由哪個模型製作。`exiftool -XMP:all video.mp4` 之類的工具可以讀到它。
