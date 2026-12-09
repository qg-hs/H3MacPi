# H3 Prompt Studio（暫定名）—— 獨立應用方案：提示詞增強與片段編排

[English](PROMPT_PLAN.md) | 簡體中文 | [繁體中文](PROMPT_PLAN.zh-HK.md)

建立於 2026-11-20，修訂於 2026-11-21、2026-11-25（改為獨立應用；基線為 H3MacPi v0.12.2 標籤，分支 prompt-p0）、2026-11-26（計劃使用與應用的輕量編碼器相同的 Qwen3.5-9B；本地 LLM 既不使用 llama.cpp 也不使用 MLX，而是執行在與應用引擎相同的自研實現上。§9.1、§9.5）、2026-11-30（基線為 H3MacPi v0.13.1 標籤；本地 LLM 的首個評估候選為 Qwen3-VL-4B，由 v0.13.1 輕量編碼器安裝，最輕候選為 2B，自研生成驗證 L0–L2 提前到 H0 之後立即進行。寫文字的 LLM 與 H3 生成所用的文字編碼器分別選擇。§2.7、§9.6、§11）。本方案針對一項功能：把簡短請求改寫為 H3 學過的格式的提示詞，以及從故事組裝片段的功能。**它不內建於 H3MacPi 主體，而是一個獨立的 macOS 輔助應用。** 輔助應用請求 H3MacPi 的本地 API 生成。第一版不改變應用的推理引擎、項目格式或生成介面。

本版本按使用者提供的《H3 Prompt Studio（暫定名）實現方案》（2026-11-25）重寫。該方案中關於 API 的說明已對照 v0.12.2 標籤的原始碼核對（§2.4）。與先前方針（2026-11-21 關於在引擎內執行 32B 全部層的方案）的差異見附錄 D；更早的變更見附錄 B 和 C。

2026-11-30 的修訂遵循使用者提供的《H3 Prompt Studio（暫定名）實現方案 —— PK 相容修訂版》（基線 v0.13.1）。該方案中關於 v0.13.1 的說明已對照標籤原始碼和本地模型檔案核對（§2.4、§2.7）。變更清單見附錄 E。

- 官方影片規範：https://huggingface.co/MiniMaxAI/MiniMax-H3（`docs/VIDEO_PROMPT_WRITING_GUIDE_base_en.md`、`docs/VIDEO_PROMPT_WRITING_GUIDE_ref_en.md`）
- 內容相同的 LLM 技能：https://github.com/MiniMax-AI/MiniMax-H3/tree/main/skills/h3-prompt-writing
- 官方圖像 PE：https://huggingface.co/MiniMaxAI/MiniMax-H3-Image-PE
- H3MacPi v0.13.1：https://github.com/qg-hs/H3MacPi/tree/v0.13.1（API 為 `docs/API.md`。輕量編碼器方案為 `plans/QWEN35_ENCODER_PLAN.md`）
- Qwen3-VL 對映鍵：https://huggingface.co/kamahara/Qwen3-VL-PK-MiniMax-H3

## 1. 目的與方針

### 1.1 目的

- 把簡短的中文請求改寫為 H3 能讀的格式的提示詞。影片使用 Context-IR 格式（§2.1）；圖像使用詳細描述（§2.2）。
- 從簡短故事出發，製作包含角色、場景、視覺風格、音訊方針和逐片段指令的製作計劃，然後編輯並交給 H3MacPi 生成。
- 比較和評估增強後的候選，並儲存為可復現條件的形式。
- H3MacPi 把提示詞原樣傳給模型（§2.4）。按官方格式手寫的提示詞已經能得到相同結果。**本功能的價值在於省去按格式書寫的功夫。** 在 Phase 0 中，擴充套件後的英文 Context-IR 生成的影片比簡短中文原文更接近請求（§2.6）。不過，語言、格式、細節三者中哪一項起作用，尚未分離。

### 1.2 設計決策

1. H3MacPi 主體繼續負責圖像/影片生成、生成模型、LoRA、RefMod，以及輸出和 latent 檔案的管理。
2. 輔助應用負責提示詞增強、製作計劃、素材對映、生成條件準備、透過 API 的生成請求，以及比較評估。
3. 第一版與 H3 的整合只建立在 v0.13.1 現有 API 上。應用的推理引擎、項目檔案格式和生成介面不變。生成文字的 LLM 作為**獨立工作程序**加入，由與應用引擎共享的 C 和 Metal 程式碼構建（§9.6），H3 生成路徑由迴歸測試保護。
4. 製作計劃使用輔助應用自己的儲存格式。不直接改寫 H3MacPi 的 `project.json`、記錄和 latent 檔案。
5. 鎖定使用者採用的提示詞；不要在傳送前用 LLM 重新擴充套件。生成始終從明確的使用者操作開始。
6. LLM 端點可替換。開發期間使用現有外部 LLM 環境；釋出版以不需要 Python 的本地推理為目標。本地 LLM **只讀取並共享**應用的輕量編碼器放置的 Qwen 權重，不做修改，也不把 H3 對映鍵（矩陣）或 LoRA 用於文字生成（§9.6）。自研生成的驗證不等到 H6，而是在 H0 之後立即開始（§11 的 L0–L2）。
7. 在同一臺 Mac 上，記憶體和 GPU 由兩個應用共享。**不要以為改成獨立應用就解決了記憶體問題**（§9.2）。
8. 名稱暫定為 H3 Prompt Studio。應用名稱、釋出倉庫、標準 LLM 和預設級別將在評估後決定。
9. **寫文字的 LLM 與 H3 生成所用的文字編碼器分別選擇**（2026-11-30）。例如，4B LLM 可以編排片段，而對接的生成可以使用標準（32B）編碼器。v0.13.1 的輕量編碼器不能用於續寫、鏈式生成、自定義片段或音訊指定（§2.7）。

### 1.3 範圍

| 功能 | 輸入 | 輸出 |
|---|---|---|
| 圖像增強 | 短文字、參考圖像、編輯指令 | 圖像生成/編輯提示詞、寬高比建議 |
| 影片增強 | 短文字、首/尾圖像、參考素材、現有影片 | 包含運動、時間流程、鏡頭和音訊的影片提示詞 |
| 片段組裝 | 故事、目標長度、共享設定、素材 | 可編輯的片段結構及每個片段的生成條件 |
| 生成請求 | 採用的提示詞和生成條件 | 發往 H3MacPi 的請求、進度、結果對映 |
| 評估與歷史 | 多個增強候選、比較條件 | 評估記錄、結果列表、可復現的實驗條件 |

第一版不包含的內容見 §14。

## 2. 已確認事實

### 2.1 影片：H3-Context-IR 與官方指南（MiniMaxAI/MiniMax-H3 `1cc7549f`，2026-11-20 獲取）

- H3 系統由三部分組成：Context-IR（輸入解釋與改寫）、H3-Base（768p 生成）和 Regenerate-2K。Context-IR 是使用多個託管模型的處理，**未公開**。取而代之的是 API 和指南，建議按指南構建自己的預處理。
- 指南有兩份。`base_en`（15,773 位元組，sha256 `2cfebc09…`）覆蓋 T2VA / I2VA / FL2VA / L2VA，`ref_en`（23,553 位元組，sha256 `1e574f35…`）覆蓋 Ref2VA。GitHub 技能中的 `references/base-en.txt` 和 `ref-en.txt`（提交 `a107547f`）大小相同。
- **基本模式形狀**：第一行是圖像對齊指令（T2VA 沒有），一個空行，然後是三個欄位。

  ```text
  integrated_multimodal_description: [Shot 1] ...

  overall_soundscape: ...

  non_diegetic_music: ...
  ```

- **對齊指令是固定文字**（`N` 是最後一個鏡頭編號，`S.SS` 是保留兩位小數的影片長度）：
  - I2VA：`For the target video, at 0.00 seconds into the target video, <Picture 1> (from [Shot 1]) is fully referenced.`
  - FL2VA：`How the reference pictures align with the target video — Picture 1 (from Shot 1) aligns with the 0.00-second mark of the target video; Picture 2 (from Shot N) aligns with the S.SS-second mark of the target video.`
  - L2VA：`How the reference pictures align with the target video — <Picture 1> (from [Shot N]) aligns with the S.SS-second mark of the target video.`
- **正文規則**（摘錄）：
  - `[Shot 1]` 開頭寫風格和第一個構圖（`Live-action, cinematic, a medium-wide shot frames...`）。
  - 第二個及之後的鏡頭以切點時間開頭：`[Shot 2] At 00:03.500, the camera cuts to...`。時間單調遞增，且不超過影片長度。
  - 鏡頭寫"運動型別 + 幅度 + 速度"，放在句子中（`The camera pushes in with small amplitude at slow speed toward...`）。型別有 Zoom / Push / Pan / Truck / Tilt / Pedestal / Arc / Tracking / Static / Shake / POV / Roll。
  - 說話人為 `(S1)`、`(S2)`。對白放在 `<d>[English] ...</d>` 中，**逐字**（不翻譯、不改寫）。旁白為 `says in an off-screen voiceover`。跨切點的對白用 `<scenetrans>`；末尾被截斷的對白用 `<cutoff>`。
  - 畫面上可見的文字逐字放在英文雙引號內。
  - `overall_soundscape` 為 1–4 句，`non_diegetic_music` 為 1–3 句。沒有則寫 `N/A`。
  - FL2VA 基本上是一個鏡頭。
  - 描述用英文。只有對白、歌詞和畫面文字保留原語言。
- **Ref2VA 形狀**有六個欄位：`subject_definitions`、`summary`、`retention_analysis`、`detailed_description`、`overall_soundscape`、`non_diegetic_music`。標籤為 `<Subject N>`、`<Picture N>`、`<Video N>`、`<Audio N>`。`summary` 以任務型別開頭，例如 `[reference generation]` 或 `[video continuation + keyframe completion]`。
- 輸出長度為 4–15 秒。對白支援包括中文在內的 11 種語言。
- **提示詞中寫的時間是編排指令，不是嚴格控制 H3 的訊號。** 在 Phase 0 中，Creative 的切點會偏離所寫時間（附錄 A.4），但不保證準確。

### 2.2 圖像：官方 PE（MiniMaxAI/MiniMax-H3-Image-PE `35603d4b`）

- T2I PE 是 Qwen3.8-27B 的微調（結構 `qwen3_5`，FP4，約 19 GiB GPU 記憶體）。第一版不捆綁。它作為質量基線候選從外部端點使用（§9.1）。
- 發行包包含 `prompt/t2i/system_prompt.txt`、`prompt/t2i/task_prompt.txt`、`prompt/t2i/request_params.json`、`prompt/edit/task_prompt.txt` 和 `prompt/manifest.json`（各檔案的 sha256）。
- T2I 輸出有兩項：`expanded_caption` 和 `aspect_ratio`（1:1、5:4、4:3、3:2、16:9、21:9、4:5、3:4、2:3、9:16 之一）。使用者已決定比例時，不使用返回的比例。
- 編輯 PE 以**僅提示詞**形式釋出，並說明"可與任何能讀圖像的模型一起使用"（開發中）。輸出為 `expanded_caption` 和 `target_aspect_ratio`。
- 採用時將重新核對確切版本、輸出規範、使用條款和再分發條款。

### 2.3 許可證

- Qwen3-VL-32B-Instruct、Qwen3-VL-8B-Instruct 及其 GGUF（官方 Qwen）為 Apache-2.0。
- MiniMax-H3-Image 社群許可證（2026-11-10）在 Materials 中包含"提示詞增強模型"和 Documentation。分發需要協議副本和 NOTICE，且歐盟、英國、韓國和美國不在授權區域內。
- 影片指南位於 MiniMaxAI/MiniMax-H3 倉庫（MiniMax H3 社群許可證）。應用是否可以獲取並儲存指南文字，**尚未透過閱讀確認**（§13）。
- GitHub 的 MiniMax-AI/MiniMax-H3 沒有 GitHub 能識別的許可證檔案。

### 2.4 H3MacPi 的 API 與生成側（2026-11-25 用 v0.12.2 核對，2026-11-30 用 v0.13.1 複核。行號為 v0.13.1）

- 從 v0.11.0 到 v0.12.2 有 29 個提交，從 v0.12.2 到 v0.13.1 有 73 個提交。截至 2026-11-30，main（`22d7642`）比 v0.13.1 標籤（`e5d7f5a`）早一個提交，差異僅為版本號提交（`Info.plist`）。本節各項在 v0.13.1 中未變。v0.13.1 新增的輕量文字編碼器見 §2.7。
- **提示詞直接透傳。** 影片被 tokenize 後原樣傳給文字編碼器。既不新增對齊指令，也不新增欄位名。只有圖像編輯時，對不以 `Edit <Picture 1>.` 或 `subject_definitions:` 開頭的指令，前面加上 `Edit <Picture 1>. `（`src/core/h3_image.c:371`）。
- **API**（`GenerationViewModel+API.swift`、`docs/API.md`）：
  - 埠預設為 8420。可用環境變數 `H3_API_PORT` 修改（以便在已安裝版本旁邊執行另一個測試構建。`GenerationViewModel+API.swift:19`）。
  - 有 `POST /api/window/show`（詳細設定、模型管理及其分割槽，從 v0.13.1 起還有輕量編碼器設定 `text_encoder_setup` 和為選中輕量編碼器的模型下載 `model_download`，以及關閉面板。`GenerationViewModel+API.swift:53`）、`GET /api/preview`、`GET /api/models/detail`、`POST /api/models/select`。
  - **沒有 job ID，也沒有請求方 ID。** 結果只能從"當前結果"（`/api/result/video`）和項目中的影片列表判斷。
  - **`POST /api/generate` 可能在驗證途中改變表單，然後返回 `400`**（它在步數等檢查前設定 `generationKind = .video`。`GenerationViewModel+API.swift:1402`）。即使被拒絕，表單也不一定保持原樣。
  - 省略 `loras` 會讓該任務不帶 LoRA 執行。寫入 LoRA 強度等會作為設定儲存在應用側。
- **步數**：普通模型為 2–40（`stepsRange`，`GenerationViewModel.swift:9`。v0.11.0 為 3–40）。HyperFlow H3 Flash 只允許 4、6、8，並拒絕 LoRA、`quality` 以外的速度、1 以外的 `reuse`、50 以外的 `dit_layers`、`renoise` 等。pi-H3 根據介面卡為 2 或 4（`PiH3Rules.steps`，`PiH3Rules.swift:8`），不匹配則返回 `409`。
- **自定義片段**（`CustomClips.swift`。與 v0.11.0 相同。不能與輕量編碼器一起使用。§2.7）：
  - 每個片段為 3 到 15 秒的整數。圖像為 `same` / `references` / `frames`，音訊為 `carry_on` / `file` / `none`。
  - 第二個及之後的片段繼承前一片段最後 22 幀（約 0.9 秒，`continuationFrames`，`Continuation.swift:34`）。**只有帶自己首圖的片段（`images` 為 `frames` 且存在 `first_frame_path`）才作為切點連線**（`startsFresh`）。只設定 `references` 仍為續寫。
  - 音訊 `none` 表示"不口型同步；片段產生自己的聲音"，不是靜音（`CustomClips.swift:28`）。
  - 幀數把 24 fps 時長向上取整為 `5 + 17k`（`h3AlignedFrameCount`，`H3Engine.swift:341`）。
  - 片段提示詞由 `chainClipPrompt`（`ChainGeneration.swift:66`）按"共享 + `\n\n` + 片段"連線。共享為空則只有片段；片段為空則只有共享。
  - `POST /api/project/join` 連線續寫鏈；它不連線任意影片序列。
- **分鏡檔案**（`StoryboardFile`、`ClipPrompts.swift:14`，版本 2）：共享 `prompt` 和 `clips`。自定義片段編輯介面可以載入和匯出，且據說"手寫或用任何工具寫"都可以。未知鍵被忽略。**如果輔助應用按此格式匯出，就可以不新增 API 而送入應用的表單**（不會開始生成）。
- 續寫生成是 latent 鎖定；文字側不新增任何內容。
- 開發機為 M5，24 GB。M5 使用 int8 DiT 時的常駐記憶體約 18 GiB（HYPERFLOW_PLAN §1）。
- 應用是 `native/H3MacPi` 下的單個 Swift 包（`CH3`、`H3Engine`、`H3Upscale`、`H3MacPiSpike`、`H3MacPi`、`H3MacPiTests`），`package_app.sh` 只用 `swift build --package-path` 構建該包。

### 2.5 文字編碼器權重與引擎現狀（2026-11-21 在真機上確認）

**本節是 2026-11-21 方案（在引擎內執行 32B 全部層）的依據。本版本暫緩該方案（§9.3）。** 作為事實保留。

- **Qwen3-VL-32B-Instruct 有 64 層**（不是 62）。寬度 5120，中間層 25600，64 個注意力頭，8 個 KV 頭，詞表 151,936。輸出層（`lm_head`）與嵌入權重分離（`tie_word_embeddings` 為 false）。
- **官方發行版（MiniMaxAI/MiniMax-H3 的 `text_encoder/`）就是 Qwen3-VL-32B-Instruct（`0cfaf481`）本身。** 23 個檔案中，除 `tokenizer_config.json` 外 22 個檔案的 SHA-256 一致。權重為 14 個分片，62.13 GiB（BF16），包含全部 64 層、最終 norm 和 `lm_head`。
- 引擎只讀前 50 層（`TEXT_RELEASED_LAYERS = 50`，`src/model/h3_text_encoder.c:20`）。H3 使用第 50 層的輸出（最終 norm 之前）。
- **以 GGUF 安裝的環境只有 50 層。** H3 專用 GGUF 只有 50 層和圖像部分。官方 Qwen GGUF（64 層）在匯入時被截斷為 50 層（`ModelImport.swift:257`）。輸出層也被丟棄（`src/io/h3_gguf.c:433`）。ComfyUI 格式的 int8 也是 50 層。
- 缺少的是第 51–64 層、最終 norm 和輸出層。Q4_K_M 下約 4.50 GiB。
- **引擎一次讀一層權重，展開為 BF16，計算後丟棄**（`src/io/h3_quant.h:6`）。以這種方式逐 token 生成約需每 token 10 秒。生成需要保持權重常駐的路徑，而 24 GB 只能容納 4-bit（約 17.4 GiB）。
- 引擎缺少：第 51 層及之後的載入、最終 norm、輸出層；KV cache；逐 token 注意力；在量化狀態下計算的線性核；取樣器。
- H3 的分詞器新增 7 個 H3 標籤（ID 151,669–151,675）（`src/io/h3_tokenizer.m:298`）。自 v0.11.0 起，經過文字投影的路徑拒絕這些 ID（`TEXT_STOCK_VOCAB`）。
- 小型候選 Qwen3-VL-8B-Instruct（36 層。GGUF Q4_K_M 4.68 GiB）與 32B 結構相同。

### 2.6 Phase 0 發現的內容（附錄 A.2–A.4）

- **文字階段**：Claude API（`claude-opus-5-5`）寫 20 個案例 × 3 個級別 × 2 種指令型別，120 箇中 119 個透過全部格式檢查。每個案例的對白和畫面文字都逐字包含。
- **生成階段**：使用 H3MacPi 0.11.0（41）、MiniMax-H3 GGUF、672×384、20 步、無 LoRA、seed 20261121，製作了 40 個影片：10 個 T2VA 案例 × 4 種條件（原文、Minimal、Standard、Creative。增強使用完整官方指南作為指令）（總生成時間約 6.1 小時）。

  | 條件 | 符合請求 | 未命中 |
  |---|---:|---|
  | 中文原文 | 2 / 10 | 地點/人物互換、數量、未要求的動漫風格 |
  | Minimal | 9 / 10 | 氣球數量 |
  | Standard | 9 / 10 | 宇航員與窗戶的空間關係不明確 |
  | Creative | 10 / 10 | （僅限這 10 個案例和 1 個 seed） |

- 判定基於從每個影片提取的 5 幀。**影片全程的運動和音訊未檢查。** 每影片平均值（原文 531 秒，增強 550–560 秒）是 H3 生成時間，不含 LLM 時間、模型載入和關閉。
- **解釋限制**：由於中文原文與英文 Context-IR 比較，語言、結構和細節的效應未分離。只有一個 seed，且不清楚是否能推廣到其他模型或提示詞。**Standard 是臨時的介面預設值，正式選擇將在 §12.2 的追加評估後決定。**

### 2.7 v0.13.1 的輕量文字編碼器（2026-11-30 用標籤和本地檔案確認。行號為 v0.13.1）

應用方案 `plans/QWEN35_ENCODER_PLAN.md` 的成果。代替 H3 的文字編碼器（Qwen3-VL-32B），可以使用一個小型 Qwen 和一個小檔案，把其特徵對映到 H3 的句子條件。

- **選項**（`TextEncoderChoice`、`TextEncoderSetup.swift:81`）。API 使用的 ID 和引擎讀取的模型資料夾：

  | API ID | 模型（按發行版） | 如何對映到 H3 | 模型權重 |
  |---|---|---|---:|
  | `standard` | 影片模型資料夾中的 Qwen3-VL-32B | 與 H3 相同 | — |
  | `qwen3vl-4b` | Qwen/Qwen3-VL-4B-Instruct（`ebb281ec`） | 對映鍵（1 層，52.5 MB） | 8.88 GB |
  | `qwen3vl-4b-4layer` | 同一個 4B | 對映鍵（4 層的特徵，209.8 MB） | 同上 |
  | `qwen3vl-2b` | Qwen/Qwen3-VL-2B-Instruct（`89644892`） | 對映鍵（42.0 MB） | 4.26 GB |
  | `qwen3.5-9b` | Qwen/Qwen3.5-9B（`c2022362`） | 投影 + LoRA（合計 0.53 GB） | 19.31 GB |
  | `qwen3.5-9b-mlx4` | mlx-community/Qwen3.5-9B-MLX-4bit（`938d8919`） | 同一投影 + LoRA | 5.95 GB |

  權重大小是 `TextEncoderCatalog.swift` 中 safetensors 之和（十進位制 GB），不是記憶體佔用。三個對映鍵合計 0.30 GB，來自 kamahara/Qwen3-VL-PK-MiniMax-H3（`7fd37b01`）。**兩個 4B 選項讀取同一個 4B 資料夾**（`encoderComponentID`）。"4 層"指使用 4B 的 4 層特徵，不是隻有 4 層的模型。
- **位置與清單**：`~/Library/Application Support/H3MacPi/TextEncoders/<repository name>/`（可用 `H3_TEXT_ENCODER_DIR` 修改。`TextEncoderSetup.swift:34`）。模型以原始檔名放置，`H3_TEXT_ENCODER_PROVENANCE.json`（`:54`）記錄每個檔案的來源、修訂、SHA-256 和位元組數。`verified`（`:64`）表示"清單的修訂和雜湊與固定值一致，且每個檔案大小與清單一致"；它不會在每次呼叫時重新讀取並雜湊每個檔案。
- **API**：
  - `GET /api/text-encoders`（`GenerationViewModel+API.swift:323`）：對每個選項返回 `id`、`label`、`ready`、`selected`、`takes_images`。輕量選項還有 `download_bytes`、`missing_bytes`，以及 `components` 每個元素的 `repo`、`revision`、`directory`、`present`、`verified`、`bytes`（`TextEncoderSetup.swift:399`）。還有整體 `directory`、設定狀態 `setup`，以及是否已同意許可證。**不再需要讓輔助應用獲知權重位置的新 API**（§9.6）。
  - `POST /api/text-encoders/setup`（`GenerationViewModel+API.swift:334`）：用 `id` 和 `confirm_license: true` 啟動設定（下載和驗證）。
  - `POST /api/generate`：影片和圖像都接受 `text_encoder`。**省略即 `standard`**（影片 `GenerationViewModel+API.swift:1642`，圖像 `:894`）。它不是表單中選擇的值。
  - `GET /api/status`：影片表單的 `text_encoder`（`GenerationViewModel+API.swift:684`）和圖像表單的 `text_encoder`（`:712`）。
- **輕量編碼器不能做的事**（`requestProblem`，`TextEncoderSetup.swift:213`。`textEncoderValidationMessage`，`:629`）：文字、首/尾圖像、圖像參考和 RefMod 可用（`takes_images` 對全部為 true）。**參考影片/音訊、續寫、鏈式生成、自定義片段和音訊指定（口型同步）不可用**（`continuation != nil || isChained || usesCustomClips`，`:643`）。
- **圖像**：MiniMax H3 Image 可以使用輕量編碼器。P-H3-Image 僅 `standard`（`GenerationViewModel+Images.swift:185`）。
- **`standard` 的 `ready` 始終為 true。** 影片模型資料夾中可能沒有 32B（模型可以在沒有標準編碼器的情況下安裝。`without_text_encoder`，`GenerationViewModel+API.swift:569`）。此時生成介面要求使用者選擇輕量編碼器。僅憑 API 的 `ready` 無法判斷 32B 是否存在。
- **本地 4B 和 2B 檔案**（2026-11-30 確認。它們不在應用的預設位置；驗證使用 `~/H3MacPi-models/release-0.13.1-te/` 中的 2B 和 NAS 備份中的 4B（`/Volumes/home/H3MacPi-archive/2026-11-30/qwen35/textencoders_test/`））：

  | | 4B | 2B |
  |---|---:|---:|
  | 語言模型層數 | 36 | 28 |
  | 寬度 | 2560 | 2048 |
  | 注意力頭 / KV 頭 / 頭寬 | 32 / 8 / 128 | 16 / 8 / 128 |
  | 詞表 | 151,936 | 151,936 |
  | 張量 | 713 | 625 |

  兩者 `tie_word_embeddings` 為 true，沒有 `lm_head` 張量，但有最終 norm（`model.language_model.norm.weight`）和輸入嵌入。**到詞表的投影可以使用輸入嵌入；不需要額外新增並獲取輸出層。** 聊天模板在 `tokenizer_config.json` 中，結束 token 為 `<|im_end|>`。目錄中缺少的是 `generation_config.json`（取樣預設值）和圖像預處理設定（`preprocessor_config.json` 等）。
- **引擎現狀**：`h3_text_encode_projected_bf16`（`src/model/h3_text_encoder.h:48`）等把小型 Qwen3-VL 的層透過對映鍵讀取的層並返回特徵。圖像由小模型自己的視覺塔讀取（`h3_text_encode_multimodal_projected_bf16`）。沒有最終 norm、詞表投影、KV cache 或逐 token 生成。**它不是文字生成 API。**

## 3. 總體結構

```mermaid
flowchart TD
  subgraph Studio[H3 Prompt Studio.app]
    UI[SwiftUI: enhancement / production plan / evaluation]
    PS[PlanStore: production plans and version history]
    PO[PromptOrchestrator / TemplateRegistry]
    VAL[Validation: schema and locked constraints]
    HC[H3APIClient / GenerationCoordinator]
    UI --> PO
    UI <--> PS
    PO --> VAL --> PS
    PS --> HC
  end
  subgraph Providers[LLM endpoints]
    EXT[External OpenAI-compatible server / Claude API]
    WORKER[Local LLM worker that runs only when needed]
  end
  PO <--> EXT
  PO <--> WORKER
  subgraph H3[H3MacPi]
    API[Local API]
    ENGINE[Image/video generation engine]
    ASSETS[Projects, outputs, latent files]
    API --> ENGINE --> ASSETS
  end
  HC <--> API
  HC --> PS
```

### 3.1 元件

| 元件（暫定名） | 職責 |
|---|---|
| PromptStudioApp | 圖像/影片/片段編輯、增強候選比較、生成前確認、進度顯示 |
| StudioCore | Codable 資料型別、鎖定約束、版本、schema 校驗、時長計算 |
| PromptOrchestrator | 輸入整理、模板選擇、LLM 響應校驗、可採用的候選生成 |
| TemplateRegistry | Context-IR 和 PE 等模板及其版本、來源、雜湊 |
| LLMProviders | 端點抽象（文字和圖像輸入、結構化輸出支援、取消、釋放） |
| H3APIClient | 認證、API 型別、狀態獲取、錯誤分類 |
| H3RequestCompiler | 把製作計劃轉換為具體的 v0.13.1 生成請求 |
| SharedModelResolver | 使用 `GET /api/text-encoders`、固定目錄和清單，以只讀方式找到應用放置的 Qwen 權重（§9.6）。應用未執行時，重新驗證先前確認的位置 |
| NativeLLMWorker | 由與應用引擎共享的 C 和 Metal 構建的獨立程序。載入 Qwen3-VL、prefill/decode、KV cache、取樣、關閉（§9.6） |
| EncoderCompatibilityPolicy | 根據生成所用的 `text_encoder`、模型和任務型別，判斷可行性、對白寫法（是否標註讀音）和警告（§2.7、§7.4） |
| GenerationCoordinator | 一次傳送一個、結果匹配、重連、依賴、執行記錄 |
| PlanStore | 儲存製作計劃、素材引用、評估和執行記錄 |
| EvaluationKit | 載入 Phase 0 案例、比較任務、結果和指標輸出 |

### 3.2 位置

```text
native/PromptStudio/          # Separate Swift package. Does not import H3MacPi components
  Package.swift
  Sources/StudioCore/ PromptStudioApp/ H3APIClient/ LLMProviders/
          SharedModelResolver/ NativeLLMWorkerClient/
  Resources/Prompts/image/ video/ project/
  Tests/StudioCoreTests/ H3APIClientTests/ PromptOrchestratorTests/
plans/PROMPT_PLAN.md       # This plan
tools/prompt_phase0/          # Phase 0 evaluation tools (kept)
```

- LLM 工作程序的位置（暫定 `h3_llm_worker`）在 L1 決定。它由與應用相同的 C 和 Metal 原始碼構建為獨立可執行檔案，應用不依賴它。先建立 LLM 專用入口點，並小步提取共享元件（§9.6）。

- 由於 `package_app.sh` 只構建 `native/H3MacPi` 包，使用獨立包不會給 H3MacPi 和簽名 DMG 構建增加依賴（§2.4）。
- 與應用共享的計算（幀數取整、片段提示詞拼接）在輔助應用中重新實現，單元測試確認其產生與 v0.13.1 相同的值。
- 構建把 `--scratch-path` 放在 Google Drive 之外（此資料夾會同步）。

### 3.3 共享權重，分離計算路徑（2026-11-30）

```mermaid
flowchart TD
  M[Original Qwen3-VL-4B / 2B weights] --> W[LLM worker: all layers, final norm, vocabulary projection]
  W --> T[Text of the adopted prompt]
  T --> U[H3 Prompt Studio]
  U --> A[H3MacPi local API]
  A --> E[H3 sentence conditioning: intermediate layer features]
  M --> E
  K[Mapping keys: 4B 1 layer, 4B 4 layers, 2B] --> E
  E --> D[DiT: image/video]
```

- 對映鍵不會把小模型變成用於 H3 的小 LLM。**它們是把 Qwen3-VL-Instruct 的中間層特徵對映到 H3 的 5120 維句子條件的矩陣。** 不用於文字生成。
- 工作程序跑完最後一層，用最終 norm 和詞表投影選擇下一個 token。H3 側使用選定的中間層和對映鍵（9B 為投影和 LoRA）。兩者不共享 KV cache、輸出或 GPU 物件。**只共享磁碟上的權重檔案**（記憶體不共享）。
- 9B 同理。文字生成不應用 H3 投影或 LoRA（§9.5）。


## 4. 提示詞增強

### 4.1 通用流程

1. 接收請求、生成型別、素材、長度和鎖定約束。
2. 把請求分為**鎖定約束**（人數、數量、顏色、專有名詞、畫面文字、對白、不得改變的內容）和可以補充的內容。
3. 選擇與型別匹配的模板，要求 LLM 輸出結構化結果。
4. 把輸出讀作 JSON，校驗必填項、型別、長度、列舉值、引用 ID 以及與鎖定約束的衝突。
5. 失敗時顯示原因並讓其修正一次。仍失敗則保留原文並報錯。不開始生成。
6. 顯示增強候選與原文的差異及警告。使用者可以採納、編輯或重做增強。
7. 鎖定並儲存採用的提示詞和生成條件。

- 對支援結構化輸出的端點使用 JSON schema（OpenAI 相容使用 `response_format`，Claude API 使用 `output_config.format`）。不支援時，把"只返回 JSON"的指令與輔助應用側的嚴格校驗結合。
- LLM 返回的檔案路徑、模型名、URL 和數字不原樣傳送到 API。它們會與現有素材 ID 和允許的設定核對。LLM 不直接操作 API。

### 4.2 級別

| 級別 | 方針 |
|---|---|
| Original | 原樣使用 |
| Translation only | 把原文忠實翻譯為英文。不新增資訊。也用於評估（§12.2 的 E2） |
| Minimal | 只符合格式。不新增原文中沒有的人物、物體或事件。一個鏡頭 |
| Standard | 補充外觀、運動順序、鏡頭和音訊。基本為一個鏡頭。**臨時預設值** |
| Creative | 在不與請求衝突的範圍內，還提出鏡頭拆分和音樂 |

- 任何級別都不改變明確指定的條件、對白和畫面文字。如果認為修改更好，作為單獨候選提出，請使用者採納。
- 提示詞正文的語言與畫面文字和對白的語言分別儲存。

### 4.3 影片

- **LLM 寫四個字串**：`integrated_multimodal_description`、`overall_soundscape`、`non_diegetic_music` 的內容，以及供確認的中文摘要（不包含在提示詞中）。對齊指令、欄位名和空行由輔助應用新增（與 Phase 0 的 `enhance.py` 相同的組裝）。
- 模式由輸入決定。

  | 輸入 | 模式 | 對齊指令 |
  |---|---|---|
  | 無圖像 | T2VA | 無 |
  | 僅首圖 | I2VA | I2VA 固定文字 |
  | 首圖和尾圖 | FL2VA | FL2VA 固定文字（`N` 為正文鏡頭數，`S.SS` 來自 §5.3 的幀數） |
  | 僅尾圖 | L2VA | L2VA 固定文字 |
  | 參考素材 | Ref2VA | 六欄位形式。區分參考的作用和要保留的內容。檢查所用模型是否支援 Ref2VA |
  | 續寫 | 未定 | §13。透過評估決定如何寫從前一片段繼承的狀態、下一步變化和結束狀態 |

- 寫主體特徵、起始狀態、主要運動、結束狀態、速度、鏡頭、環境聲/對白/音樂。不要把過多運動塞進 5 秒這樣的短片段。
- 在 I2VA 和 FL2VA 中，未見圖像的 LLM 不斷言其外觀。它寫運動、鏡頭和音訊（Phase 0 中不展示圖像也可行）。
- 口型同步時，把固定音訊檔案、起始位置、對白和面部表情/動作放在不同項中，LLM 不改變指定音訊的內容。
- **校驗**：正文以 `[Shot 1]` 開頭且編號連續，切點時間單調遞增且不超過長度，原對白出現在 `<d>` 內且一字不改並有語言標籤，畫面文字逐字出現在雙引號內，欄位名不混入內容，描述為英文，各欄位句子數，中文摘要不為空（JSON schema 無法約束。Phase 0 有一例），token 數在限制內（應用的專用文字編碼器核心支援最多 7,936）。

### 4.4 圖像

- T2I：整理主體、構圖、環境、光照、風格、畫面文字和要保留的條件。
- 編輯：區分變化的內容和保留的內容，並保持參考圖像順序。提示詞中的 `<Picture 1>` 等與 API 中 `references` 的順序一致。參考數量、token 限制以及模型能否編輯取決於模型；不要依賴固定值。
- 提供接收官方 PE 形狀（`expanded_caption`、寬高比建議）的槽位。是讓通用 LLM 原樣使用官方 T2I 指令，還是自己寫指令，將由評估決定。
- 僅當 LLM 能讀圖像時，讀取參考圖像內容。不能讀時，使用使用者的描述，不斷言未見圖像的內容。
- 寬高比只是建議。實際尺寸遵循使用者選擇、應用的尺寸範圍和記憶體限制。

### 4.5 官方指南和提示詞的處理

- 兩份影片指南和圖像 PE 提示詞不捆綁。它們從固定修訂獲取，驗證 SHA-256，並同時儲存許可證文字。是否允許獲取將在閱讀許可證後決定（§13）。不允許時，只用我們自己的指令編寫。
- 我們自己的指令（級別說明、短版本、故事使用）放在倉庫中。不復制官方文字。
- 模板有 ID、版本和雜湊，並記錄在增強記錄中（§6）。

## 5. 片段組裝

### 5.1 階段

1. 決定故事、目標長度、畫面寬高比和角色。
2. 建立設定（Project Bible：角色外觀/服裝、場景、視覺風格、音訊方針、鎖定約束）。
3. 劃分為場景，提出每個場景的目的、前後狀態、連線方式和長度。
4. 確定每個片段所需的首圖和參考素材。把缺失素材標為"未解決"。
5. 建立共享文字和每個片段的提示詞（§5.4）。
6. 校驗衝突、長度、連線條件和未解決素材，讓使用者編輯並批准。
7. 把批准的計劃轉換為 H3MacPi 的 `clips` 和其他 API 請求。

- 最初，編輯以基於文字的構成為主。用能讀圖像的 LLM 檢視已生成影片並用於下一片段的處理屬於後續階段（H7）。
- 角色一致性由圖像保證。切點需要首圖（§5.2）。用 H3 Image 建立角色和場景圖像並傳入屬於後續階段。

### 5.2 分離連線方式和生成方式

| 項目 | 示例值 | 含義 |
|---|---|---|
| connection | independent / continuation / cut | 與前一片段的關係 |
| conditioning | text / frames / references | 該片段的生成條件 |
| audioMode | generated / carryForced / forcedFile / muteRequested | 音訊意圖 |

- 在 v0.13.1 的自定義片段中（與 v0.12.2 相同），第二個及之後的片段預設為續寫。只有指定 `images: "frames"` 和存在的 `first_frame_path` 時，才重新開始並作為切點連線。只設定 `references` 不會成為獨立切點（§2.4）。
- 第一版不在介面上顯示獨立 T2V 鏡頭透過切點連線。把獨立鏡頭視為單獨的生成請求，把任意順序的連線留給未來的編輯功能。
- `audio: "none"` 表示不口型同步，不是靜音。靜音意圖（`muteRequested`）要麼以後處理，要麼顯示為不支援。
- **使用輕量編碼器時，不能使用自定義片段、鏈式生成（`chained`）、續寫（`continue_from`）和音訊指定（`forced_audio_path`）**（§2.7）。思考計劃的 LLM 可以使用 4B、2B 或 9B，但連線生成需要 `text_encoder: "standard"`，缺少 32B 的影片模型無法做到。此時提供三個選項：(a) 讓使用者選擇帶標準編碼器的模型；(b) 用輕量編碼器逐個生成獨立鏡頭（結果是彼此沒有連線或續寫的單獨影片）；(c) 儲存製作計劃。**不要自動切換編碼器。不要靜默下載 32B。**

### 5.3 時長計算

自定義片段每個為 3 到 15 秒的整數，24 fps。幀數向上取整為 `5 + 17k`。續寫重疊 22 幀，透過首圖的切點不重疊（§2.4）。

```text
F(s) = 5 + 17 * ceil((24*s - 5) / 17)        # s is an integer from 3 to 15
joinedFrames = sum(F(s_i)) - 22 * (number of boundaries joined by continuation)
estimatedSeconds = joinedFrames / 24
```

- 此公式用於介面顯示和測試。實際長度用應用的生成記錄和影片檔案時長確認。
- 區分自動鏈式生成（16–90 秒）和自定義片段，不要推測性地擴大自定義片段的總上限。先從短計劃開始確認。

### 5.4 共享文字和片段文字

- 應用把"共享 + `\n\n` + 片段"作為每個片段的提示詞（`chainClipPrompt`）。**輔助應用儲存並顯示為每個片段採用版本的就是這段拼接文字。**
- 簡單拼接完整 Context-IR 塊會破壞形狀，例如 `integrated_multimodal_description` 出現兩次。有兩個候選，採用哪個將在 H3 階段透過評估決定。
  - (a) 共享留空，為每個片段寫完整 Context-IR。把設定作為輸入傳給 LLM。截至 2026-11-21 的方案。
  - (b) 在共享中放簡短的自然語言文字（風格和角色），在每個片段中寫非 Context-IR 的短指令。所附方案示例的形式。
- 設定變化時，用 LLM 重新生成受影響的片段（不是文字替換）。顯示前後差異，不覆蓋手動編輯過的片段。

### 5.5 變更與重新生成

- 給每個片段穩定的 UUID，並保留提示詞、素材、設定和結果的版本。上游變化時，把透過續寫連線的後繼片段和使用相同素材的片段標為 `stale`。不自動刪除或覆蓋採用的片段。
- 第一版涵蓋自定義片段的批次生成和獨立片段的單次重新生成。不要假設現有 API 能替換連線影片中間的某個片段並自動重新連線其餘部分。

## 6. 資料與儲存

製作計劃使用輔助應用自己的格式，與 H3 的 API 形狀分離。用 Swift Codable 儲存，並有 `schemaVersion`。儲存使用原子檔案替換，未知的更新版本檔案不寫回。

| 型別 | 主要欄位 |
|---|---|
| PromptRevision | 原文、增強候選、採用版本、級別、模板 ID 和雜湊、LLM 標識/修訂/量化、取樣值、建立日期、警告 |
| StudioProject / ClipSpec | 共享設定、素材、穩定 ID、片段順序、依賴、長度、提示詞、連線方式和條件、音訊 |
| GenerationProfile | H3 模型 ID、**用於生成的 `text_encoder`（始終顯式）**、LoRA 名稱和強度、尺寸、步數、seed、`reuse`、`compute_mode`、`speed_mode`、`sampler` 等 |
| SharedLLMModelRef | 寫文字的 LLM 端點、源倉庫/修訂/清單雜湊、權重格式、本地資料夾（不寫入記錄）、驗證狀態 |
| PromptRenderRevision | 目標編碼器、改寫規則版本、原對白和讀音（讀音標註）、最終傳送文字及差異 |
| AssetRef | 輔助應用內 ID、圖像 `asset_id`（如有）、相對項目的路徑、影片檔名、大小和指紋（如需要） |
| JobRecord | 本地 UUID、計劃版本、傳送 JSON 的雜湊、生成目標路徑、傳送日期/時間、狀態、結果對映、實際條件 |
| ResultRef | 輸出檔名、相對路徑、生成日期/時間、seed、實際長度、應用生成記錄的引用 |

```json
{
  "schemaVersion": 1,
  "projectID": "studio-project-uuid",
  "title": "From the forest to the ruins",
  "originalBrief": "A leopard-headed warrior awakens in a forest and heads for ruins",
  "targetDurationSeconds": 15,
  "aspectRatio": "16:9",
  "bible": {"visualStyle": "cinematic realistic fantasy",
            "characters": [{"id": "warrior", "appearance": "leopard-headed warrior",
                            "costume": "ancient Greek armor", "lockedTraits": ["leopard head"]}],
            "audioPolicy": "ambient sound, no music"},
  "h3Project": {"path": null},
  "assets": [{"id": "ruins-start", "kind": "image", "h3AssetID": null, "relativePath": null, "state": "missing"}],
  "clips": [{"id": "clip-001", "seconds": 5, "connection": "independent",
             "conditioning": {"mode": "text"},
             "prompt": {"original": "stands up in the forest", "accepted": "...", "revision": 1,
                        "templateID": "video-context-ir", "templateVersion": "1", "level": "standard",
                        "enhancerModel": "qwen3vl-4b", "enhancerRevision": "ebb281ec...",
                        "targetEncoder": "standard", "rendererVersion": "1"},
             "constraints": {"lockedTraits": ["leopard head"], "literalText": [], "dialogue": []},
             "audio": {"mode": "generated"}, "status": "planned"}]
}
```

- 這是輔助應用內部的形狀；不會原樣傳送到 `/api/generate`。
- H3MacPi 的未命名項目在儲存時會改變資料夾。透過 API 生成時，建議使用命名項目，並在外部移動時重新連線。圖像 `asset_id` 可用，但不要假設影片有類似的穩定 ID。找不到的檔案顯示為"未解決"。
- 儲存位置在 `~/Library/Application Support` 內或使用者選擇的資料夾。不寫入應用的 `project.json` 等。
- 應用的 API token 和 LLM 金鑰不儲存在計劃或評估記錄中。
- **匯出為分鏡檔案（版本 2）**是"Export JSON"選項之一。應用的自定義片段編輯介面可以載入它，因此可以不開始生成而送入應用的表單（§2.4）。

## 7. 與 H3MacPi v0.13.1 的整合

最舊支援版本為 v0.13.1。應用版本或模型未知時，在生成前檢查，不要猜測相容性。

### 7.1 連線與認證

- 用 `URLSession` 連線 `http://127.0.0.1:8420`。應用的 API 由使用者啟用（預設關閉）。
- 讀取 `~/Library/Application Support/H3MacPi/api-token`，並在每個請求中新增 `Authorization: Bearer <token>`。在啟動、重連和收到 `401` 時重新讀取。不要把 token 放在 URL、命令列、日誌或匯出檔案中。
- 把 `401` 視為認證失敗，`403` 視為拒絕。必要時重試 `GET`，但不要重發接受狀態未知的生成 `POST`。
- 第一版只連線本機（迴環）。其他裝置的使用必須單獨設計，考慮 token、路徑和提示詞透過明文 HTTP 洩露的風險，以及路徑屬於另一臺 Mac 的差異。
- 開發時可以更改埠。但更改埠不會分離 token 檔案、儲存位置或 GPU。同時執行兩個例項的測試另行驗證分離（2026-11-25，另一個會話的測量在 8421 上做同樣的事）。
- 是否使用 App Sandbox，以及如何讀取 token 和素材（檔案選擇、安全作用域書籤等）將按釋出方式核對。無法讀取時如實說明。
- 即使應用未執行、API 關閉或認證失敗，製作計劃的編輯、儲存、複製和 JSON 匯出仍可用。

### 7.2 使用的 API

| 方法和路徑 | 用途與注意事項 |
|---|---|
| `GET /api/status` | 主視窗引擎的狀態、是否正在生成、進度、`batch`、錯誤、當前表單。不表示所有視窗的 GPU 使用情況 |
| `GET /api/project` | 開啟項目的路徑、影片和圖像列表、圖像 `asset_id`、能否續寫 |
| `POST /api/project/new` / `/open` | 用明確的生成目標建立/開啟。不要靜默切換使用者當前項目 |
| `POST /api/project/save` | 命名未命名項目並移動。移動後重新連線 |
| `GET /api/models` / `/api/models/detail` | 影片模型和正在使用的模型、其詳情和步數選項 |
| `POST /api/models/select` | 切換影片模型。會改變應用設定，僅在使用者批准時 |
| `GET /api/text-encoders` | 輕量編碼器選項、設定和驗證狀態、權重位置（§2.7）。既用於選擇生成的 `text_encoder`，也用於共享本地 LLM 權重（§9.6） |
| `POST /api/text-encoders/setup` | 啟動輕量編碼器設定。僅在使用者同意許可證時（`confirm_license: true`）。之後輪詢狀態 |
| `GET /api/image-models` | 圖像模型和正在使用的模型。第一版使用應用中選擇的模型 |
| `GET /api/loras` / `/api/refmods` | 已註冊的 LoRA 和 RefMod、推薦設定、參考素材選擇 |
| `POST /api/generate` | 圖像、影片、自定義片段的生成。`202` 表示已接受，不是完成 |
| `POST /api/cancel` | 停止當前生成。由於無法指定任務，僅在能確認是輔助應用請求的任務時使用 |
| `GET /api/result/video` / `/image` | 當前結果。不是逐任務的結果歷史 |
| `GET /api/preview` | 中間預覽（功能開啟且就緒時）。獲取失敗不視為失敗 |
| `POST /api/project/use-image` | 把現有圖像傳入應用的表單。僅限使用者選擇的素材 |
| `POST /api/project/join` | 連線續寫鏈。不是編輯任意序列 |
| `POST /api/window/show` | 顯示應用的設定面板（詳細設定、模型管理、輕量編碼器設定、下載）。不要假設它會從另一個應用來到前臺 |

### 7.3 組裝生成請求

不要把製作計劃原樣傳送；`H3RequestCompiler` 只使用現有 API 欄位組裝。不要傳送 LLM 寫的自由形式 JSON。

```json
{"kind": "video", "text_encoder": "qwen3vl-4b", "prompt": "...", "size_profile": "custom-672x384",
 "seconds": 5, "steps": 20, "seed": "20261121", "speed_mode": "quality", "reuse": 2, "loras": [], "count": 1}
```

- **始終寫 `text_encoder`。** 省略會得到 `standard`，而不是表單中選擇的值（§2.7）。

- 圖像使用 `kind: "image"`、`image_size`、`seed`、`count`。編輯時，把現有圖像的絕對路徑或開啟項目中圖像的名稱按順序放入 `references`。`reference_short_edge` 和 `reference_latents` 僅在需要時使用。不要把影片的步數或 LoRA 混入圖像請求。
- I2V 使用 `first_frame_path`/`last_frame_path`；Ref2VA 使用 `reference_paths`。兩者不能同時使用。續寫使用 `continue_from`，要求相同尺寸，且不能與首/尾圖像或已連線長度組合。口型同步使用 `forced_audio_path` 和 `forced_audio_offset`。參考素材和 RefMod 的 `member`/`strength` 要核對註冊資訊和存在性。
- 自定義片段時，開啟命名項目，把第一個片段的素材和音訊放在頂層請求欄位，第二個及之後的片段放在 `clips` 的每個元素中。`count` 為 1。切點片段在確定其現有首圖後傳送。`text_encoder` 為 `standard`（§5.2）。

### 7.4 各模型約束

- 生成前重新獲取正在使用的模型和已註冊的 LoRA，確認與使用者確認的條件一致。
- 普通 H3 為 2–40 步。HyperFlow 為 4、6 或 8，並有自己的約束。pi-H3 根據介面卡為 2 或 4，並顯式指定 `quality` 和 `reuse` 1。`/api/loras` 的推薦步數和名稱僅作參考；不要只憑名稱判斷 pi-H3。有歧義時請使用者核對應用設定。
- API 接受的範圍與該 Mac 上能安全執行的設定不同。不要僅因數值在範圍內就斷定可以生成。
- `POST /api/generate` 用請求替換影片表單，省略的欄位取預設值。不要依賴當前介面值；寫入所有要使用的條件。
- 即使返回 `400` 或 `409`，表單也不一定未變（§2.4）。不要開始生成；顯示原因並重新獲取應用當前狀態。
- **文字編碼器**（2026-11-30）：把寫文字的 LLM 和生成的 `text_encoder` 作為單獨項。`qwen3vl-4b` 和 `qwen3vl-4b-4layer` 讀取同一個 4B，但對 H3 的條件不同。即使 `takes_images` 為 true，也不能用於所有功能。輕量選項先校驗任務約束（§2.7）。不要僅憑 `standard` 的 `ready` 判斷 32B 存在。用模型詳情、使用者選擇和真機確認，未知的事就說明未知。P-H3-Image 使用 `standard`。
- **對白寫法**：把原對白、讀音（讀音標註）和傳送文字分開儲存。目標為 9B 系時，評估只標註對白的方案（§9.5）。對 Qwen3-VL 系模型（32B、4B、2B），先按原字元使用，並用實際音訊確認。不改變招牌和字幕等畫面文字。不要把 H3 的自定義標籤強行作為 Qwen 聊天 token。更換目標編碼器時，確認傳送文字並重新採用。

### 7.5 執行狀態與結果匹配

```text
planned -> approved -> submitting -> accepted -> running -> completed
                            |            |           |
                            v            v           v
                   acceptanceUnknown   failed    cancelled
```

- 傳送前確認目標項目路徑、正在使用的模型和狀態，把批准的請求寫入本地臺賬，然後傳送。
- 傳送前獲取項目的輸出列表；完成後按差異和後設資料匹配（與 Phase 0 的 `generate.py` 相同）。項目中途變化時停止並檢查。
- `202` 表示已接受。如果因連線斷開、超時或應用退出而未知，設為 `acceptanceUnknown`，不自動重發。
- `409` 在擁塞時返回，也在 pi-H3 設定不匹配時返回。按原因區分，不要對每個 `409` 都重試。
- 不要僅憑 `is_generating` 變為 false 就判定完成。檢查錯誤、輸出、項目和條件。如果有兩個或更多差異或不匹配，請人選擇。
- 在傳送下一個請求前把結果對映到項目檔案。
- 由於沒有 job ID，如果另一個客戶端或應用介面介入，無法保證嚴格繫結結果。第一版在專用命名項目、一次一個執行、生成期間不操作應用的假設下確認。無人值守的長佇列等到應用加入任務管理後（§10）。
- 僅在能確認程序是輔助應用請求的程序時，才能按取消按鈕。

## 8. 介面

| 介面 | 主要功能 |
|---|---|
| 提示詞編輯 | 圖像/影片、原文、級別、鎖定約束、參考素材、候選與採用版本比較、中文摘要 |
| 片段組裝 | 故事、設定、片段列表和順序、長度/連線/音訊/素材、未解決條件 |
| 生成前確認 | 目標項目、正在使用的模型、生成所用 `text_encoder`、LoRA、設定、各片段實際提示詞、警告、要傳送的 JSON |
| 執行與結果 | 狀態、進度、結果檔案、重連、採用/保留/重新生成、比較 |
| 設定 | 分別選擇寫文字的 LLM 和生成所用編碼器、共享模型驗證狀態、LLM 連線、模板、與 H3MacPi 的連線、模型位置、語言、本地推理管理 |

區分操作名稱。

- **建立增強候選**：只用 LLM 建立候選。不開始生成。
- **採用並複製**：確定用於生成的提示詞並放入剪貼簿。
- **匯出 JSON**：匯出製作計劃、校驗後的 API 請求和分鏡檔案，彼此區分。
- **用 H3MacPi 生成**：確認後呼叫 API。
- **回填到 H3MacPi**：在存在不涉及生成的回填 API（§10 的 `draft`）之後。在此之前，用匯出分鏡檔案代替。

即使在增強中或通訊失敗時，也保留原文和採用版本。重新增強不覆蓋採用版本；它建立新版本。介面語言和提示詞語言可以分別選擇（中文和英文）。

## 9. LLM 與記憶體

### 9.1 端點

| 方式 | 定位 |
|---|---|
| 現有 OpenAI 相容 LLM 伺服器 | MVP 和評估。可使用現有 MLX 或 vLLM 環境。在另一臺機器上時，不與 H3 爭搶 GPU 記憶體 |
| Claude API | 開發和評估用寫入方（Phase 0 使用）。由於是需要金鑰的外部服務，僅在顯示目標並獲得使用者同意後使用（§9.4） |
| 自研實現（與應用引擎相同程式碼） | **釋出版的本地 LLM。** 共享應用輕量編碼器放置的權重，無需外部執行時即可執行。自 2026-11-30 起，**Qwen3-VL-4B 為首個評估候選，2B 為最輕候選，Qwen3.5-9B（包括 MLX 4-bit 格式）為高質量候選**，先構建 4B/2B 生成（§9.6）。9B 參考 `mlx-swift-lm` 中的 Qwen3.5 實現編寫（2026-11-26 使用者指示，§9.5）。做成僅在需要時執行的工作程序 |
| llama.cpp / GGUF 工作程序 | **不採用**（2026-11-26 使用者指示）。在 2026-11-25 版本中是釋出版工作程序的候選 |
| 嵌入 MLX 系本地推理 | **不採用**（同上）。實現僅作參考 |
| 官方 MiniMax-H3-Image-PE | 圖像 PE 質量基線候選。在格式、轉換、許可證和記憶體確認前不作為必需 |

- 不要從一開始就捆綁或常駐專用 27B PE。按 4B → 2B → 9B 的順序嘗試本地候選（可根據質量差異和測量結果調換），並把官方 27B PE 和 Claude 等作為比較基線。"2B 用於簡單增強，4B 用於細節和構圖，9B 用於複雜故事"的劃分是假設，將由評估選擇（§12.4）。尺寸、量化、上下文長度和讀圖能力由比較結果決定。
- 外部 LLM 和 transformers 用於評估和可選端點。不要把 llama.cpp、MLX 執行時或 Ollama 加入釋出版。
- `LLMProvider` 抽象文字和圖像輸入、結構化輸出支援、可用模型、取消和釋放。
- 不要自動把原文或參考圖像傳送到外部雲。不使用 Ollama（2026-11-21 指示）。

### 9.2 24 GB Mac 上的方針

- 把輔助應用設計為其 UI 和本地 LLM 可以是不同程序。工作程序在需要時啟動，批次建立增強候選後可以結束。

  ```text
  Edit plan -> start worker -> enhance/compose -> save
            -> confirm worker exit -> generate with H3MacPi -> save results
  ```

- 結束工作程序通常能歸還記憶體，但不能解決應用、其他應用或 OS 記憶體壓力留下的快取。在同一臺 Mac 上使用外部 LLM 且無法控制模型解除安裝時，請使用者停止它。開發期間的安全配置是把 LLM 放在另一臺機器上。
- 應用引擎的序列佇列（`H3Engine.workQueue`）不保護另一個程序。`GET /api/status` 也不顯示所有視窗的 GPU 狀態，因此看到空閒並不構成互斥。如果產品版在同一臺 Mac 的 GPU 上推理，加入應用所有 GPU 工作都遵守的預留/釋放機制（§10）。決定預留期間的生成處理、模型轉換、放大、RefMod 建立以及崩潰或超時後的恢復。
- **僅當 H3 未生成時才進行本地增強。** 在跨所有視窗的互斥實現並透過測量之前，不要把同時執行作為產品功能。即使應用空閒，也不保證 LLM 能先啟動。首次獨立測量在應用退出時進行；與 H3 組合時，確認工作程序已退出後再生成。
- **KV cache**（BF16，1 項，K 和 V，8 個 KV 頭，頭寬 128）：4B 為 36 層 × 2 × 8 × 128 × 2 位元組 = 每 token 144 KiB，2B 為 28 層 = 112 KiB。4,096 token 時分別為 0.5625 GiB 和 0.4375 GiB；8,192 token 時翻倍。不含權重、視覺塔、中間值、logits、Metal 工作區和 OS。**以 4,096 token（輸入 + 輸出 + 圖像）為暫定上限**，把模板納入其中，並用測量修正。不要按模型官方長限制原樣分配。
- 保持權重常駐時，4B BF16 使用 8.88 GB，2B 使用 4.26 GB（4B BF16 比 9B 4-bit 的 5.95 GB 更大）。在 24 GB 的 M5 上，不能與 H3 DiT（int8 約 18 GiB，§2.4）同時載入，因此順序遵循上述流程。
- 測量內容：兩個程序的 `phys_footprint`、Metal 分配、記憶體壓力、swap 變化、模型載入時間、推理時間、完成後的殘留、H3 生成峰值和總時間。透過條件是在 24 GB 上的代表性連續測試無失敗或強制終止，且 swap 不嚴重增加。數值標準在基線測量後決定。

### 9.3 關於在引擎內執行 32B 的方案的處理（2026-11-21）

- **暫緩。** 第一版不改變應用引擎，因此該方案不在 H0–H5 中。
- 支援事實（§2.5）保留。H3 的文字編碼器在官方模型環境中擁有全部層，因此無需下載的 32B 很有吸引力。另一方面，引擎需要 KV cache、量化狀態下計算的核、取樣器以及全部層的載入，且能否在 24 GB 常駐尚未測量。
- 在 H6 選擇本地工作程序時，將其作為一個候選再次比較（如果工作程序讀取 H3 權重，則需要與應用共享權重檔案和 GPU 預留）。
- 2026-11-26：同一目標（不增加額外下載的本地增強）也可以透過使用與應用輕量編碼器相同的 Qwen3.5-9B 的方案實現（§9.5）。§9.5 還會向引擎程式碼加入生成機制（狀態快取、權重常駐的量化計算、取樣器、全部層載入）。新增種類與該方案相同；區別在於目標是更小的 9B，且與編碼器實現共享元件。H6 中先推進 §9.5。執行 32B 全部層的方案可在這些元件存在後再比較。
- 2026-11-30：自研生成從 4B/2B 開始（§9.6）。執行 32B 全部層的方案不優先。H3 專用 GGUF 被截斷為 50 層，不能原樣用於文字生成（§2.5）。

### 9.4 金鑰處理

- 產品中，需要金鑰的外部服務金鑰放在鑰匙串中，使用前在介面顯示目標並取得同意。
- **測試用 Claude API 金鑰**：放在開發機的鑰匙串項 "H3MacPi Claude API test"（賬戶 `claude-api-test`），指令碼和測試從那裡讀取。不要寫入倉庫、配置檔案、日誌、生成記錄、評估記錄或提交資訊。由於此資料夾同步到 Google Drive，也不要放入加入 `.gitignore` 的檔案。此克隆的 `pre-commit` 鉤子阻止包含以 `sk-ant-` 開頭的金鑰的提交。

### 9.5 使用與應用輕量編碼器相同的 Qwen3.5-9B（2026-11-26）

應用側現在有一項方案：用小型 Qwen3.5-9B 替換 H3 的文字/圖像編碼器（Qwen3-VL-32B）（`plans/QWEN35_ENCODER_PLAN.md`。給 9B 新增 H3 投影和 LoRA 的方法）。不做修改時，該 9B 是普通 LLM，也能讀圖像。**輔助應用使用相同的權重檔案進行文字生成。**

- **角色**：影片生成時，只把 9B 的前 20 層和視覺塔傳一次，並帶 H3 LoRA 和投影。文字生成時，使用同一檔案的全部 32 層和輸出層，不帶 LoRA。權重檔案和層計算程式碼都共享。
- **執行時為自研。** 不嵌入 llama.cpp 或 MLX（2026-11-26 使用者指示）。參考 `mlx-swift-lm`（MIT）中的 Qwen3.5 實現，嚮應用引擎程式碼（C 和 Metal）加入文字生成所需元件（同方案 §5.4：剩餘層和輸出層、逐 token 步進狀態、權重常駐計算、取樣器、聊天模板、thinking 處理、圖像輸入）。對輔助應用而言，僅在需要時啟動由該程式碼構建的工作程序的形式符合 §9.2（也有嵌入形式和請求應用 API 的形式。在 H6 決定）。
- **權重格式未定。** 可能使用 MLX 格式權重檔案（2026-11-27 使用者回答。不使用 MLX 執行時）。由於不再需要匹配外部執行時，根據應用方案中的 Q0 測量和生成時的計算便利性，在引擎可讀的格式（GGUF、MLX 量化、int8）中選擇（同方案 §2.4）。4-bit 約為 6 GB。
- **應用必須遵守**（同方案 §5.2）：不截斷 9B，不把 LoRA 合並進去，把 H3 投影和 LoRA 放在單獨資料夾，放置含來源、修訂和 SHA-256 的清單，並透過 API 返回位置和清單。
- **輔助應用必須遵守**：只讀權重資料夾，絕不寫入。用清單確認是預期的模型。不讀取 H3 LoRA（該 LoRA 用於模仿 32B 特徵，v2 會改變幾乎全部前 20 層和視覺塔。不要讓它帶著 LoRA 寫文字）。
- **定位**：2026-11-26 時是 H6 中釋出版本地 LLM 的首個候選。**自 2026-11-30 起為高質量候選**，首個評估候選是 Qwen3-VL-4B（§9.6）。由於 9B 有 Gated DeltaNet 狀態，4B/2B 的逐 token 生成不能原樣使用，會成為單獨的實現單元。9B 能讀圖像，因此同一模型可用於檢視參考圖像後的增強以及 H7 的"讀取最後一幀"。
- **假設與未確認項**：
  - 應用方案的 Q0（用 9B 建立的條件確認影片質量）透過。如果不透過，應用不會安裝 9B，"同一下載"的優勢消失，9B 回到輕量 LLM 的一個候選。（2026-11-30：v0.13.0 引入了 9B 和 4B/2B 輕量編碼器。§2.7）
  - 9B 能否穩定寫 Context-IR（§13）。Phase 0 的寫入方是 Claude API。讓裸 9B 寫同樣的 20 個案例並執行格式校驗。
  - 自研生成的速度和記憶體（未測量。初始線為 1 分鐘內完成一次增強）。結構化輸出先"寫、校驗、失敗則重寫"。僅在發現必要時才用語法約束選詞。
  - 在自研生成可用之前，可以透過讓相同權重在參考環境（transformers）中寫來檢查 9B 能力。
- **為使用 9B 作為編碼器的生成寫對白時，避免中文對白中的歧義字元**（2026-11-27。在應用方案的 Q0 中發現。同方案 §4.4 和附錄 A.4）。9B 編碼器會誤讀對白中的生僻字元（`<d>[Chinese]`…`</d>`）（"小心燙，別碰鍋"被說成"小心湯，別碰鍋"。改寫為"小心燙手，別碰鍋"就能正確說出。32B 按原字元使用是正確的）。目標編碼器為 9B 時，輔助應用只把對白改寫為無歧義形式。對白之外的描述不改變。目標編碼器型別從應用 API 獲取。
  - 記憶體：共享檔案不共享記憶體。工作程序載入 9B 時，4-bit 預計使用 6–7 GB，int8 約 10 GB（未測量），在 24 GB Mac 上不能與生成同時載入。順序方針仍為 §9.2。

### 9.6 用應用的輕量編碼器 Qwen3-VL-4B/2B 寫文字（2026-11-30）

v0.13.1 應用把 Qwen3-VL-4B/2B **按原發行版**放置用於輕量編碼器，並把對映鍵放在單獨資料夾（§2.7）。不做修改時，這些 4B/2B 是普通 Qwen3-VL-Instruct，可以原樣用於文字生成。**把 4B 作為首個評估候選，2B 作為最輕候選，並保留 9B（§9.5）作為高質量候選。** 標準 LLM 尚未決定，將由評估選擇（§12.4）。**2026-12-03（H6）：第一版的標準定為 4B**（附錄 A.18。基於 R1 文字校驗、速度和記憶體。基於影片的比較 R2–R6 仍待進行，9B 的自研實現尚未完成）。

| 候選 | 應用 ID | 權重（GB） | 在文字生成中的定位 |
|---|---|---|---:|---|
| Qwen3-VL-4B-Instruct BF16 | `qwen3vl-4b`、`qwen3vl-4b-4layer` | 8.88 | 首個評估候選。36 層，普通 GQA，共享輸入/輸出嵌入 |
| Qwen3-VL-2B-Instruct BF16 | `qwen3vl-2b` | 4.26 | 最輕候選。28 層，普通 GQA，共享嵌入 |
| Qwen3.5-9B BF16 | `qwen3.5-9b` | 19.31 | 高質量候選。Gated DeltaNet 與全注意力的混合。BF16 在 24 GB 上需謹慎 |
| Qwen3.5-9B MLX 格式 4-bit | `qwen3.5-9b-mlx4` | 5.95 | 高質量、小型候選。自研實現，不是 MLX 執行時 |
| Qwen3-VL-32B | `standard` | 依配置而定 | 需要全部層和輸出層；H3 專用截斷 GGUF 不可用。不優先（§9.3） |

**為何先做 4B/2B**：不僅因為小，引擎已經能使用 Qwen3-VL 的層計算（§2.7），而且注意力是普通的，逐 token 生成（KV cache）可以直接編寫。首批 4B/2B 實現不需要處理 Qwen3.5 的 Gated DeltaNet 狀態。

**權重共享步驟**：

1. 從 `GET /api/text-encoders` 獲取目標模型的 `repo`、`revision`、`directory`、`present`、`verified`。與固定目錄比較，不要把對映鍵、投影或 LoRA 誤認為原模型。
2. 驗證清單（`H3_TEXT_ENCODER_PROVENANCE.json`）、檔案列表、大小、預期修訂和雜湊。API 的 `verified` 是清單和大小檢查（§2.7），因此在首次使用、檢測到變化以及使用者要求時重新計算所需檔案的 SHA-256。
3. 優先使用 API 返回的位置。應用未執行時，重新驗證並使用先前確認的位置。不要猜測位置而讀取另一個模型。
4. **共享檔案只讀。** 不修改、刪除或覆蓋原始權重。不向應用模型資料夾新增檔案或轉換快取。聊天模板在 `tokenizer_config.json` 中，但如果需要 `generation_config.json` 或圖像預處理設定，把它們作為同一修訂的小檔案獲取到輔助應用區域（與重新獲取權重分開）。
5. 未準備好時，引導使用者使用應用的設定功能（`POST /api/window/show` 的 `text_encoder_setup`）。**不要自動下載。不要代替使用者同意許可證。** 在設定期間、驗證不匹配、移動、刪除或使用中衝突時安全停止。即使應用未執行，如果設定完成且位置已確認，離線增強仍可用。
6. 需要自定義量化時，放在輔助應用專用快取中，並記錄源修訂和雜湊、轉換方法和大小。**先用 BF16 且不增加額外權重進行評估，不要要求量化副本。**

**自研生成新增的內容**（引擎的 `h3_text_encoder.c` 返回中間特徵，不是生成 API）：

| 元件 | 現有程式碼複用與新增 |
|---|---|
| 載入 | 複用 safetensors 和 GPU 載入。透過配置和張量形狀區分 2B 和 4B。不要把 H3 的固定寬度、50 層或對映鍵假設帶入 LLM 行為 |
| prefill | 提取並共享 Qwen3-VL 的 RMSNorm、Q/K norm、GQA、mRoPE、SwiGLU、視覺塔和 deepstack。跑完最後一層 |
| decode | 一次一個 token 新增 K/V，推進位置，計算因果注意力、殘差和 MLP。不要每個 token 重新計算整個提示詞 |
| 權重常駐 | 不要重複當前編碼器那種每個 token"讀一層丟一層"。保持語言權重常駐，必要時加速矩陣-向量積。由測量決定 |
| 詞表投影 | 在最終 RMSNorm 後，用輸入嵌入（共享）產生 logits。詞表、特殊 token 和結束 token 從原模型設定決定 |
| 分詞器 | 原模型的聊天模板、BPE 編碼和解碼、按塊流式 UTF-8、停止 token、輸出限制。不要插入 H3 的特殊 ID。確認當前分詞器的解碼支援並補齊缺失 |
| 取樣 | 先用貪心驗證與參考實現一致。然後加入 temperature、top-p 等，並記錄 seed 和停止條件 |
| 結構化輸出 | 在應用側組裝固定欄位，讓模型按短的分解指令寫，校驗並最多修正一次。不要假設小模型能一次寫長 JSON |
| 圖像輸入 | 先完成文字生成。然後與參考實現比較 Qwen 官方聊天格式圖像、mRoPE、視覺塔和 deepstack、解析度限制。與 H3 的圖像標籤和投影分開 |
| 9B | 單獨建立 Gated DeltaNet 迴圈狀態和卷積狀態、全注意力 KV cache 和量化狀態。4B 的 GQA decode 不能原樣使用 |

- 工作程序是獨立程序：`load → prefill → decode → finish / cancel → unload → exit`。透過標準輸入/輸出等明確交換與 UI 連線（不要常駐自定義 HTTP 伺服器）。建議把 token、進度、結果和錯誤作為 JSON Lines 等型別化訊息返回。日誌寫到標準錯誤，不要隨意寫入秘密或素材。
- 為避免應用 H3 生成迴歸，先建立 LLM 專用入口點，並小步提取共享元件。不改變當前編碼器路徑（返回中間特徵）。
- **4B/2B 的模板**：不要預設每次都插入完整官方指南。基於 Phase 0 的完整版和短版，縮短指令、按任務切分，並在應用側固定由原文決定的欄位。圖像為構圖、光照和要保留的條件；影片為場景、運動、鏡頭、音訊；片段為設定 → 場景劃分 → 每場景簡要細節 → 校驗的順序。與其讓 LLM 一次寫長文字，不如讓它寫必填欄位並組裝成固定形狀。保留招牌文字、對白和數量的原文，把改變視為錯誤。生成前不要用 LLM 改寫採用版本。
- **L0 結果**（2026-12-01，附錄 A.8）：4B/2B 與應用的目錄一致，無需額外權重即可寫文字。在參考環境中，**4B 使用短指令在 60 個案例中的 55 個透過全部 Phase 0 檢查**（JSON 在全部 60 箇中首次正確）。完整官方指南不適合 4B/2B（僅輸入約 4,360 token，超過 4,096 上下文，且 4B 在圖像模式中自己寫對齊行）。2B 使用短指令透過 49 個，在 17 個案例中新增未請求的對白，有時無法停止重複同一句。此時支援把 4B 作為首個評估候選。
- **L1 結果**（2026-12-01，附錄 A.9）：自研 C/Metal 生成（`src/llm/`，命令 `h3_llm`）在 4B/2B 上可用。數值與 transformers BF16 一樣接近 F32，聊天格式 token 也一致。但速度慢（4B decode 4.6 token/秒，4,377 token 的 prefill 需 39 秒）。速度在 L2 處理。
- **L2 結果**（2026-12-01，附錄 A.10）：建立了獨立程序工作程序（`h3_llm_worker`）。4B 以 12–15 token/秒解碼，0.95 秒 prefill 1,330 token，平均 16.9 秒、最長 29.3 秒寫完一個 Phase 0 案例（全部 60 個在 60 秒內）。工作程序載入權重後的峰值記憶體為 9.4 GB。速度和準確度與 transformers 相當。
- **H1 結果**（2026-12-01，附錄 A.11）：獨立應用骨架（`native/PromptStudio`）可以在不啟動應用的情況下，用共享 4B 讓 L2 工作程序寫、校驗、採用、手動編輯、儲存和複製。
- **H2 結果**（2026-12-01，附錄 A.13）：輔助應用可以透過 H3MacPi v0.13.1 API 一次生成一個圖像和影片，並把結果繫結到項目檔案。在真機上執行到使用 standard 和 4B 文字編碼器由 4B 寫的生成。
- **H3 結果**（2026-12-01，附錄 A.14）：4B 從故事寫片段製作計劃，輔助應用編輯並儲存，使用標準編碼器的生成連線續寫和切點；使用 4B 編碼器可以把每個片段生成為單獨影片。連線影片的長度與輔助應用的計算精確到幀一致。
- **H4 結果**（2026-12-03，附錄 A.16）：向 H3MacPi 新增 `GET /api/capabilities`、`POST /api/validate` 和 `POST /api/draft`，輔助應用可以在傳送前校驗，並把請求放入表單而不生成。真機確認 `validate` 不改變任何內容，`draft` 在被拒絕或表單版本不同時也不改變任何內容。
- **H5 結果**（2026-12-03，附錄 A.17）：H3MacPi 的 `POST /api/generate` 返回 job ID，重發相同請求方 ID（`client_request_id`）返回同一 job。可以用 `GET /api/jobs/{id}` 跟蹤，按 job 取消只停止該 job，重啟後記錄保留（執行中的變為 `interrupted`）。輔助應用附加 ID，回覆丟失時按 ID 搜尋，跟蹤 job，按 job 取消，並能"重連"到已儲存的 job。真機確認。
- **H6 結果**（2026-12-03，附錄 A.18）：輔助應用成為 `H3 Prompt Studio.app`（4.0 MB，僅連結系統庫，無 Python 或外部執行時），帶內建工作程序簽名並公證。工作程序和 H3MacPi 用 `flock` 爭用 `gpu.lock`，一方使用 GPU 時另一方不啟動（崩潰時核心釋放）。工作程序在最後一次使用 5 分鐘後退出。在 24 GB M5 上，"4B 寫 → 停止 → 用標準編碼器生成 5 秒影片"執行 3 次無失敗，swap 從 0.92 增至 1.27 GiB 且未持續增長。第一版的標準 LLM 定為 4B。
- **尚未確認**：4B/2B 的增強質量（在生成影片上比較）、是否量化、分發許可證。把 4B 作為首個候選、提前 L0–L2、4,096 上下文、每案例 60 秒、90% 格式透過率是提案，不是已定規格。

## 10. 要加入應用的 API（未來提案）

v0.13.1 中也沒有。在單獨的 PR 和釋出中逐步加入，以免阻塞第一版。權重位置和清單現在可從 v0.13.1 的 `GET /api/text-encoders` 獲得（§2.7），因此不需要為此新增 API。

| 提案 API | 職責和設計條件 |
|---|---|
| `GET /api/capabilities` | 以機器可判定的形式返回 API 版本、應用版本、可用端點、各模型約束和可用功能。**還返回各編碼器的任務約束（§2.7）以及影片模型是否實際擁有標準編碼器（32B）**（2026-11-26 版本還包括權重位置和清單，但 v0.13.1 的 `GET /api/text-encoders` 返回它們） |
| `POST /api/validate` | 無副作用地校驗生成請求，返回規範化設定、警告和記憶體估算。不生成、不選擇模型、不改變 LoRA |
| `POST /api/draft` | 把校驗後的請求回填到表單。不開始生成。按版本檢測衝突，失敗時不改變任何內容 |
| `POST /api/generate` 和 `GET /api/jobs/{id}` 的擴充套件 | 記錄請求方 ID、job ID、狀態、目標和結果。保持與當前客戶端的相容性 |
| 按 job 取消 | 只停止該 job，不影響其他 |
| GPU 預留與釋放 | 跨程序互斥，隨後是所有視窗和 GPU 工作。決定所有者、過期、失效和崩潰恢復 |

- 先做 `capabilities`、`validate`、`draft`。當前實現混合了讀取、表單改變和生成啟動（§2.4），因此按型別化讀取、無副作用校驗、原子回填、生成啟動的順序分離。用迴歸測試保護當前 `/api/generate` 的預設值、錯誤和生成行為。
- 任務管理把請求方 ID 繫結到項目和請求雜湊，對相同 ID 和相同請求的重發返回同一 job。拒絕相同 ID 的不同請求。決定重啟後的狀態、保留期以及接受和記錄的原子性。不要假設僅新增 ID 就能防止重複生成。
- 2026-12-03：`capabilities`、`validate` 和 `draft` 在 H4 加入，jobs（`POST /api/generate` 擴充套件、`GET /api/jobs`、按 job 取消）在 H5 加入（附錄 A.16 和 A.17）。GPU 預留和釋放在 H6 不是作為 API，而是作為檔案鎖（`flock`）加入（附錄 A.18）。所有者從工作程序的寫入可知，不設過期，崩潰時核心釋放。

## 11. 階段與完成標準（分支為 prompt-hN）

不決定日期或釋出號。按完成標準推進。保留 H0–H7 編號，2026-11-30 在 H0 之後立即加入本地 LLM 驗證 L0–L2（分支為 prompt-lN）。L0–L2 可以與 H1 和 H2 並行推進，但不要把自研推理是否可行推遲到 H6。在透過質量和記憶體門之前，不決定釋出版的標準模型。

| 階段 | 內容 | 完成標準 |
|---|---|---|
| H0 | **保留現有結果。** 保留 Phase 0 工具、記錄和模板，並把本方案作為當前方針。2026-11-30：把基線改為 v0.13.1，並確認 prompt-p0（包括 `f0b707d`）、main 和 v0.13.1 的關係 | 能復現已評估的條件（不要求重建 40 個影片）。本方案顯示當前方針。不改變無關差異 |
| L0 | **確認共享和能力。** 檢查 4B/2B 張量列表、配置、聊天模板和清單。在參考環境（transformers）中讓 4B/2B/9B 寫普通文字並比較增強質量 | 確認無需獲取額外模型即可使用的權重，並找出缺失的小檔案。記錄 2B/4B/9B 的格式透過率和忠實度 |
| L1 | **自研 4B/2B 生成。** C/Metal 中全部層、最終 norm、共享嵌入投影、prefill/decode、KV cache、貪心 | 透過 logits 和貪心輸出與參考實現的比較。不同輸入長度的 prefill 和逐 token decode 一致。應用的 H3 迴歸測試透過 |
| L2 | **工作程序和測量。** 載入、取消、退出、權重常駐、短結構化輸出、24 GB 獨立測量、token/秒 | 代表性文字增強成功，並記錄記憶體釋放和時間。以每案例 60 秒為暫定目標；未達到則考慮最佳化、2B 或與外部端點比較 |
| H1 | **獨立應用骨架。** 獨立 Swift 包、StudioCore、PlanStore、模板、共享模型發現、模擬 LLM、外部 LLM 連線、原文/採用/傳送版本。在 L2 後連線自研端點 | 不啟動應用即可進行圖像/影片增強、編輯、儲存、恢復和複製。損壞的 JSON 不會丟失原文。L2 後把用已準備模型的本地增強加入驗收 |
| H2 | **一次一個生成。** H3 API 客戶端、認證、生成 `text_encoder` 的分別選擇、模型和編碼器約束、生成前確認、結果匹配、錯誤處理 | 用 v0.13.1，分別用標準編碼器和輕量編碼器至少各執行一次 T2I 和 T2V，並匹配採用版本、傳送內容和結果。能透過 4B/2B LLM 增強。遵守 P-H3-Image 等約束。不改變應用 |
| H3 | **片段製作計劃。** 設定、場景、片段編輯、時長計算、素材解析、轉換為自定義片段、分鏡檔案匯出、各編碼器約束 | 建立並編輯約 3 個混合續寫和切點的片段計劃，素材可用時用標準編碼器透過 API 生成。使用輕量編碼器時不傳送相同請求；顯示獨立鏡頭或儲存。能儲存並恢復 |
| H4 | **改進應用整合。** 嚮應用加入 `capabilities`、`validate` 和 `draft`，並讓輔助應用使用它們 | 校驗無副作用。回填不啟動生成，失敗時表單不變。能判斷標準編碼器是否存在以及各任務約束 |
| H5 | **長執行和歷史。** Job ID、請求方 ID、重連、按 job 取消、依賴、比較佇列 | 即使連線斷開或應用重啟，也保留 job 對映，防止重複生成和錯誤取消 |
| H6 | **本地執行的釋出版。** 僅在需要時執行的 LLM 工作程序（在與應用引擎相同的自研實現上執行與應用共享的 Qwen。不使用 llama.cpp 或 MLX。4B/2B 已由 L1/L2 實現。需要時加入 9B 和圖像輸入。§9.5、§9.6）、跨程序互斥、24 GB 端到端測量、簽名和公證、模型管理 | 無需 Python 或外部推理執行時即可啟動，模型準備後無需網路即可執行。確認模型共享、順序生成和恢復。按質量和效能決定第一版標準模型 |
| H7 | **進階。** 用能讀圖像的 LLM 讀取最後一幀、角色素材一致性、編輯獨立鏡頭、任意重連、強化 9B | 用實際生成結果逐項評估，不要與現有鏈式生成混淆。影片合併和續寫的輕量編碼器支援是單獨問題 |

- **第一個單元是 H0+L0，然後 L1（自研 4B/2B）和 H1 骨架並行。**（2026-11-25 版本為 H0–H2。）保留用外部 LLM 復現 Phase 0 的狀態。從 H1 起準備 H3 及以後所需的資料型別（片段、素材、共享設定、版本），但不要先構建介面或複雜執行功能。把 H2 作為不改變應用的 MVP，把 H3 作為片段組裝的下一個里程碑。在引入 GPU 協調的 H6 之前，不要聲稱同時執行安全。
- 評估（§12.2、§12.4）與階段並行推進。

**工作順序**（2026-11-30 重寫。加入 L0–L2，基線改為 v0.13.1）：

1. 在 Git 中確認 prompt-p0 的 `f0b707d`、v0.13.1 和 main 的關係，保留 Phase 0 和附錄。不要觸碰無關的 `promo/` 等。不要混入金鑰（H0）。
2. 把本方案作為當前方針。不刪除 Phase 0 記錄（H0）。
3. 基於 v0.13.1 的 `TextEncoderCatalog.swift`、`TextEncoderSetup.swift`、`GenerationViewModel+API.swift` 和 `GenerationViewModel+Images.swift`，為共享權重發現和編碼器約束建立測試。用現有 API 構建第一版生成整合。
4. L0：比較 safetensors 頭與配置，完全不改變本地 4B/2B 檔案。列出聊天模板和預處理設定中缺失的內容。在參考環境中讓 4B/2B/9B 寫相同評估案例，並評估標準候選（§12.4 的 R1）。
5. L1：加入專用 C/Metal LLM 命令（暫定 `h3_llm_worker`）。從純文字 Qwen3-VL 4B/2B 開始：全部層、最終 norm、共享嵌入投影、貪心、KV cache。比較參考 logits 和 token，不改變返回中間特徵的當前編碼器路徑。提取程式碼後執行迴歸測試。9B decode 和圖像輸入是單獨單元。
6. L2：在 24 GB Mac 上測量長 prefill、decode token/秒、記憶體、取消、程序退出和首次/後續載入。縮短並切分 LLM 模板。不要把"把編碼器模型當作讀取方時的效能"與"逐 token LLM 生成的效能"混在一起。
7. H1：構建獨立 SwiftUI 應用、資料型別、計劃儲存、模擬/外部端點、共享模型發現，並連線 L2 工作程序。分離原文、採用和傳送版本。
8. H2：構建 v0.13.1 的型別化 API 客戶端、生成 `text_encoder`、圖像和影片約束、傳送前確認、結果匹配。在專用命名測試項目中分別用標準編碼器和輕量編碼器確認 T2I 和 T2V。不要觸碰日常使用的項目。
9. H3：構建片段規劃、共享和片段文字、時長、素材以及使用標準編碼器的自定義片段。僅輕量模型時，不要自動切換；顯示獨立鏡頭建立或儲存。之後遵循階段表。
10. 每個階段記錄變更檔案、提交和分支、執行的測試、未確認項、測量值和迴歸。未經許可不要在使用者的 Mac 上開始生成測試，並確認不與其他生成或測量競爭。不要把未執行的測試標記為成功。

**L0–L2 驗收標準**（2026-11-30）：

- 能確認本地 4B/2B 的正確權重位置、修訂和所需檔案。不讀取或修改 H3 對映鍵或 LoRA。
- 能用全部層生成 4B/2B 的普通聊天輸出。用相同分詞器、聊天模板和設定，與參考實現比較 logits 和貪心輸出。允許誤差由基線測量決定。decode 在長上下文和多 token 下工作。
- 執行應用 H3 條件路徑（對映鍵、standard、9B）的迴歸測試。選擇 4B 4 層鍵不會增加 LLM 模型型別。
- 在 24 GB 上確認應用停止時的獨立測量、完成後的記憶體釋放和異常終止。與 H3 組合時遵循順序，在沒有 GPU 互斥的階段不要聲稱同時執行安全。
- 不要求外部雲，儲存並復現增強結果。文字質量不足時，重新選擇模型或模板。

**H2/H3 驗收標準**：

- 獨立應用啟動，即使應用未執行也能增強、儲存和複製。
- 處理外部 LLM 的正確響應、損壞響應和取消，不破壞採用版本。
- 使用中文輸入時，確認招牌文字、數量和對白保留。
- 連線 H3MacPi v0.13.1，區分 API 開啟/關閉和認證錯誤。在圖像和影片請求中顯式指定 `text_encoder`，並獲取 4B/2B/9B 的設定狀態。
- 確認目標項目和要使用的條件後，執行 T2I 和 T2V，並把所用模型、項目和結果繫結到正確的製作計劃。
- 使用輕量編碼器時，不傳送續寫、鏈式生成、參考影片/音訊、音訊指定或 P-H3-Image 請求。還要測試標準編碼器缺失時的引導。
- 建立並編輯約 3 個片段的計劃，並在有標準編碼器的環境中生成連線影片。與輕量編碼器可建立的獨立鏡頭區分。
- 不自動重發未知的生成請求，未經許可不停止他人或其他視窗的工作。
- 不在日誌、製作計劃或同步資料夾中寫入 token 或雲 API 金鑰。
- 不改變 H3MacPi 的生成引擎、項目格式、生成介面或釋出構建。新增應用 API 是後續 PR。

## 12. 測試與評估

### 12.1 軟體測試

| 型別 | 必須包含 |
|---|---|
| 資料 | Codable 往返、`schemaVersion`、未知版本、儲存失敗、採用版本與候選的獨立性、穩定 ID |
| LLM 輸出 | 有效 JSON、損壞 JSON、缺失欄位、型別差異、過長、未知素材、固定文字被改寫、取消 |
| 提示詞轉換 | 原文和鎖定約束保留、共享與片段的實際拼接、圖像參考順序 |
| API 客戶端（模擬） | 200、202、400、401、403、404、409、連線拒絕、超時、token 重讀、損壞響應、日誌中無秘密 |
| 模型約束 | 普通 H3、HyperFlow 4/6/8、pi-H3 2/4、LoRA 相容性、切換正在使用的模型、能否圖像編輯。所有輕量編碼器拒絕續寫、鏈式生成、音訊指定和參考影片/音訊。P-H3-Image 僅 `standard` |
| 模型共享 | 兩個 4B 選項指向同一倉庫和修訂。不把對映鍵當作 LLM 讀取。清單不匹配、移動、設定進行中。`standard` 的 `ready` 不保證 32B 存在。只讀 |
| 自研推理 | 4B/2B 全部層和共享投影、聊天模板、分詞器往返、prefill 與 decode 比較、貪心一致、結束 token、輸出限制、KV 限制、取消、退出、應用 H3 無迴歸 |
| 片段 | 3–15 秒、幀取整、22 幀重疊、切點、未解決首圖、參考和音訊條件、重排和 `stale` |
| 執行安全 | `202` 後斷開、不重發接受狀態未知的 `POST`、項目切換、併發操作、多個結果候選、防止錯誤取消 |
| 真機 | 圖像生成、影片生成、I2V、圖像編輯和 Ref2VA（如果模型存在）、續寫、自定義片段和結果匹配 |
| 記憶體 | 結束工作程序後的資源、多視窗競爭、取消/崩潰後釋放、連續生成 |
| 釋出 | 簽名應用啟動、初始許可權、模型準備後離線、模型和模板許可證顯示 |

- 把不執行應用的單元測試與真機整合測試分開。不要透過 MVP 不支援的功能。改變應用的階段，按通常程式執行當前 Swift 測試、引擎迴歸測試和本地化檢查。
- **真機測試和生成評估在不與其他測量爭搶 GPU 時進行。** 開始前廣泛檢查執行中的程序（`generate.py`、`caffeinate`、`app_status.sh`、H3MacPi）。

### 12.2 Phase 0 追加評估

對因素排序，以便在限制追加生成的同時分離有效因素。

| 編號 | 內容 | 大致規模 |
|---|---|---|
| E1 | 透過帶音訊的完整影片評估現有 40 個影片。特別是 t03、t06、t10 的對白、運動連續性、環境聲和未請求的音樂。人工觀看 | 無生成 |
| E2 | 對同樣的 10 個案例加入"僅翻譯"。相同 20 步、尺寸、seed、模型。記錄應用版本差異是否重要，必要時用同一版本重建對照 | 10 個影片，約 1.5 小時 |
| E3 | 比較只符合格式而不新增資訊的版本，以及內容相同的自然語言文字，與 Context-IR 對照，儘可能分離英文翻譯、細節和格式的效應 | 未定 |
| E4 | 比較完整官方指南與短版本。保留模板雜湊、LLM、量化、輸入/輸出 token 和增強時間 | 30 個影片（Minimal、Standard、Creative） |
| E5 | I2V 和續寫生成各約 10 個案例。片段另行評估共享與片段文字的組合 | 未定（需要輸入圖像） |
| E6 | 增加 seed 和主體。不要把 pi-H3（2/4 步）或 HyperFlow 與 20 步 H3 混在一起；按模型和介面卡分別評估 | 未定 |
| E7 | 圖像使用官方 PE 可作為基線候選的配置，確認通用 LLM 與模板的差異。分離編輯和 T2I | 未定 |

- 用相同輸入和相同生成設定比較，儘可能隱藏條件名判定。完整播放短影片，不要僅憑幀判定運動和音訊。
- 不要把生成的影片放入 Git。保留程式碼、模板、案例、條件和檔案對映表，把影片作為 `~/H3MacPi-models/prompt-p0/` 下的本地素材（不要把路徑寫死在程式碼中）。

### 12.3 指標

| 指標 | 關注點 |
|---|---|
| 符合指令 | 主體、數量、顏色、地點、畫面文字和對白是否保留 |
| 圖像質量 | 圖像質量、構圖、崩壞、未請求的發明 |
| 影片質量 | 運動是否完成、自然度、時間一致性、鏡頭轉換、音訊和口型同步 |
| 計劃質量 | 故事情節、角色/服裝/風格一致性、連線自然度、總時長 |
| 可用性 | 增強候選的採用率、手動編輯量、重新生成次數、操作負擔 |
| 效能 | LLM 載入/增強/退出、H3 生成、總時間、峰值記憶體、失敗率 |

是否把 Standard 作為正式預設值，將綜合符合指令、不過度發明、影片和音訊以及耗時決定。對沒有改善的任務型別，允許選擇原文或僅翻譯。

### 12.4 分離寫入方和讀取方的評估（2026-11-30）

使用輕量編碼器後，生成結果會同時隨寫提示詞的 LLM（寫入方）和讀提示詞的文字編碼器（讀取方）變化。分別比較兩者。所附方案中稱為 A–F 的部分（為避免與附錄 A、B 混淆，重新命名為 R1–R6）。

- 保留先前的 40 個影片（10 個案例 × 4 種條件，原文 2/10，Minimal 9/10，Standard 9/10，Creative 10/10，5 幀判定，1 個 seed，音訊未確認）。在 v0.13.1 中比較其他條件時，不要把應用版本差異與編碼器差異混在一起（必要時用同一版本重建對照）。

| 編號 | 條件 | 目的 |
|---|---|---|
| R1 僅文字 | 複用 Phase 0 的 20 個案例。儲存的 Claude 結果、4B、2B、9B、忠實翻譯。還比較完整文字和短指令 | 無需生成，成本低；校驗格式、原文、畫面文字、對白、數量、過度發明。不要把傾向於丟失明確指定條件的候選推進到生成測試 |
| R2 讀取方效應 | 相同採用提示詞、相同 v0.13.1、DiT、seed、尺寸和步數，比較 `standard`、4B（1 層）、4B（4 層）、2B 和 9B 系 | 分離讀取方效應。把 9B 的字元版和讀音標註版對白作為單獨條件，並用實際音訊確認 |
| R3 寫入方效應 | 固定生成編碼器，比較原文、翻譯、儲存的 Claude 結果和 4B/2B/9B 的採用候選 | 分離語言、寫入方和格式效應。記錄固定模板和資訊量 |
| R4 組合 | 把 R2/R3 中 2–3 個有希望的條件與少量案例和多個 seed 交叉 | 確認"使用與讀取方相同的 LLM 特別有利"的假設（不要僅因權重相同就假定有利） |
| R5 圖像與參考 | T2I、I2V 和圖像編輯，每任務少量進行。是否忠實於圖像參考、人數、編輯目標是否保留 | 對映鍵主要在文字上匹配，因此單獨測量圖像側質量 |
| R6 片段 | 用 4B/2B/9B 建立 3–5 個場景計劃，並用標準編碼器生成連線影片 | 確認小 LLM 的長情節一致性、共享和片段文字、音訊和長度、與參考素材的對應 |

- 初始選擇以 R1（文字）為中心。**暫定透過條件**：保留明確指定的文字、數字和對白，以及匹配 API schema，是強制要求。目標首次嘗試 90% 以上匹配模板格式，並只接受修正一次後匹配的（否則回退原文）。此數字是新提案，尚未測量。
- 採用 4B/2B/9B 中的哪個，由圖像質量、忠實度、影片通看評估、實際音訊和 24 GB 上的效能決定。**不要先把 4B 定為標準。**
- **R2 結果**（2026-12-03，附錄 A.19）：用 5 個讀取方生成相同的 10 個採用提示詞（52 個影片）。10 個案例中視覺情節、主體、數量和鏡頭拆分均不隨讀取方變化，**唯一差異是畫面上的字元**（t04 的招牌"咖啡 月光"：只有 standard 能讀，所有輕量選項都弄壞"咖啡"，9B 也弄壞"月光"）。生成時間也不隨讀取方變化。使用者聽了對白（2026-12-04）：音色隨讀取方變化，沒有聽不懂的對白。9B 的誤讀在 t03 透過讀音標註修復，但 t06 沒有。2B 在 t06 中誤讀最少。能正確用法語發音說 t10 的 "Bon appétit!" 的是 4B（4 層）。

## 13. 風險與未確認項

| 風險 | 緩解 |
|---|---|
| LLM 改變明確指定的條件 | 把鎖定約束放在單獨項中，校驗並檢查差異 |
| 過度擴充套件短文字並破壞運動 | 與長度和級別匹配的模板，在生成結果上比較 |
| 針對錯誤的 API 對端或覆蓋 | 確認項目路徑和模型，生成前顯示。不直接編輯應用內部檔案 |
| 重複生成、結果不匹配 | MVP 一次傳送一個並匹配；未知則停止。在 job ID 和冪等性之後正式自動化 |
| 24 GB 記憶體不足 | 序列處理、工作程序退出、另一臺機器、測量、GPU 工作互斥協調 |
| API 變更 | 把測試固定到 v0.13.1、型別化客戶端、後續 `capabilities` |
| 修改或破壞共享權重 | 只讀、用清單驗證、自定義快取放在單獨位置。不要把 H3 對映鍵、投影或 LoRA 用於文字生成 |
| 輕量編碼器無法生成連線影片 | 分離寫入 LLM 和生成編碼器。standard 缺失時說明，讓使用者選擇獨立鏡頭或儲存 |
| 2B/4B 缺乏指令理解和結構化能力 | 分解為小任務、在應用中組裝固定欄位、格式校驗、與 9B 和外部端點比較 |
| 自研 decode 慢 | 測量 KV cache、權重常駐和矩陣-向量積。不要每個 token 重讀所有層 |
| 模型和模板使用條款 | 釋出前確認許可證、再分發條款、商標宣告和地區限制。不要無條件捆綁官方 PE 等 |
| 檔案訪問和秘密洩露 | 僅使用者選擇的素材、路徑校驗、預設本地、隱藏 token 和金鑰 |
| 構圖與實際影片不符 | 分離計劃狀態和實際生成狀態，顯示下游依賴。用能讀圖像的 LLM 確認屬於後續階段 |

未確認項：

- **輔助應用是否可以獲取並儲存影片指南**（MiniMax H3 社群許可證下 Documentation 的處理）。在 H1 新增模板前閱讀許可證文字。
- **續寫片段沒有官方寫法。** H3MacPi 的續寫是 latent 鎖定，與 Ref2VA 的 `video continuation` 機制不同（E5）。
- **中文摘要和英文正文可能不一致。** 在介面說明摘要只是確認輔助，生成使用英文正文。
- 輕量 LLM（7B–14B 級）能否穩定寫 Context-IR。Phase 0 使用 Claude API，因此那些結果不能說明輕量模型的能力。先用釋出版中的 Qwen3.5-9B 確認（§9.5）。即使在自研生成可用之前，也可以在參考環境（transformers）中檢查相同權重。2026-11-30：確認順序為 4B → 2B → 9B（L0、§12.4 的 R1）。更小的 4B/2B 能否遵循格式更不確定。
- 可用於開發的現有 OpenAI 相容 LLM 環境（MLX/vLLM、另一臺機器）。與使用者確認使用哪個。

## 14. 第一版不包含的內容

- 專有圖像/影片推理引擎、任意影片編輯時間線、語音合成、跨多個 GPU 的自動分發。
- 直接編輯 H3MacPi 內部資料（`project.json`、記錄、latent 檔案）。
- 再分發官方 PE 模型。
- 改變應用引擎（在引擎內執行 32B 的方案在 §9.3 暫緩）。LLM 工作程序是由與應用共享的原始碼構建的獨立可執行檔案，不改變應用的 H3 生成路徑（§9.6）。
- 自動把原文或參考圖像傳送到外部雲。Ollama。
- 對輸入或增強結果進行內容稽核。

必要性和可行性將在後續階段評估。

## 附錄 A. 進展

附錄內的章節號和行號指撰寫時的版本。

### A.0 2026-11-20 方案建立

對照官方發行版和 H3MacPi 的當前狀態審查了原始提案。未改變程式碼。

### A.1 2026-11-21 方針變更與權重確認

按使用者指示（附錄 C），重寫為在引擎內執行 LLM 的方案。從 main（7addaf8）建立分支 prompt-p0。未改變程式碼。確認（§2.5 的依據）：

- 比較了 MiniMaxAI/MiniMax-H3 的 `text_encoder/` 與 Hugging Face 列表中 Qwen/Qwen3-VL-32B-Instruct 的 23 個檔案 SHA-256。只有 `tokenizer_config.json` 不同。`FL2VA/text_encoder/` 和 `Ref2VA/text_encoder/` 相同。
- 兩個 `config.json` 中的 `num_hidden_layers` 均為 64。
- 開發機 `FL2VA/text_encoder/model.gguf`（18,218,065,024 位元組，從 `qwen3vl_32b_minimax_h3-Q4_K_M.gguf` 匯入）的張量表：語言層 0–49，其餘只有 `model.embed_tokens.weight` 和視覺塔。沒有最終 norm 或輸出層。
- `qwen3vl_32b_minimax_h3_int8_convrot.safetensors` 的後設資料：`{"num_hidden_layers": 50, "output": "unnormalized_hidden_after_layer_50"}`。
- 從 64 層 Q4_K_M 的張量表（19,762,150,208 位元組）計算的大小：層 0–49 13.494 GiB，層 50–63 3.904 GiB，`output.weight` 0.594 GiB（Q6_K），`token_embd.weight` 0.408 GiB。此檔案的 SHA-256 為 `8994ad7a…`，與 Qwen 官方 `Qwen3VL-32B-Instruct-Q4_K_M.gguf`（19,762,150,432 位元組，`5cf0136e…`）不同。
- P-H3-Image 的 BF16 文字編碼器：有 36 層和 `model.language_model.norm.weight`，但沒有 `lm_head`。

### A.2 2026-11-21 Phase 0（文字階段）：讓 Claude API 寫並校驗格式

用 `tools/prompt_phase0/enhance.py`，讓 Claude API（`claude-opus-5-5`，effort medium，以 JSON schema 輸出 4 項）寫 120 個案例：20 個案例 × 3 個級別 × 2 種指令型別（full：官方指南 + 附錄，short：我們的短指令 + 附錄）。組裝和校驗按 §3.5 由指令碼完成。結果在 `~/H3MacPi-models/prompt-p0/text/`。**尚未進行影片生成。**

| 指令 | 級別 | 透過全部檢查 | 鏡頭數 | 音樂 N/A | 平均提示詞字元數 | 每案例平均時間 |
|---|---|---:|---|---:|---:|---:|
| full | Minimal | 20 / 20 | 全部 1 | 20 / 20 | 726 | 4.5 秒 |
| full | Standard | 20 / 20 | 19 個 1，1 個 2 | 4 / 20 | 1,336 | 7.1 秒 |
| full | Creative | 19 / 20 | 5 個 1，12 個 2，3 個 3 | 0 / 20 | 1,574 | 8.7 秒 |
| short | Minimal | 20 / 20 | 全部 1 | 20 / 20 | 601 | 4.1 秒 |
| short | Standard | 20 / 20 | 全部 1 | 20 / 20 | 1,260 | 7.6 秒 |
| short | Creative | 20 / 20 | 9 個 1，9 個 2，2 個 3 | 0 / 20 | 1,647 | 11.0 秒 |

- 唯一失敗（full、t01、Creative）是中文摘要為空。三個提示詞欄位正確。JSON schema 無法約束"非空"，因此需要應用側校驗。
- 有對白的 4 個案例（5 行對白）和有畫面文字的 1 個案例在每個條件下都逐字包含原文。切點時間均為單調遞增且在秒數內。
- 級別按預期分離。Minimal 為一個鏡頭且無音樂；Creative 有鏡頭拆分和音樂。
- **指令差異**：full 寫了說話人聲音的描述（`the teenage boy with a soft, slightly hesitant voice (S1)`），並在 Standard 中也新增音樂，共 16 個案例。short 在 Standard 中不新增音樂。格式透過率沒有差異。
- 對 I2VA 和 FL2VA，即使不展示圖像，也只寫運動、鏡頭和音訊，不描述外觀（`the person shown in <Picture 1> remains in the same position and setting`）。
- 指令長度（Claude 分詞器）：full 6,760 token，short 2,024 token。使用 Qwen 分詞器的長度另行測量。
- 成本：指令從快取讀取（full 135,200 token × 3 個級別）。輸出合計約 68,000 token。總計不到 2 美元。
- 讀取並檢查了 5 個案例（t09、t06、i01、f01、t04）。數量、顏色、對白、招牌文字和構圖規格均保留。尚未確認所有案例都保留。
- **此結果表明的是：如果寫入方是強模型，§3.5 的組裝和校驗成立**。它不表明 32B 能以同樣方式寫（Phase 3）。

### A.3 2026-11-21 變基到 v0.11.0 並開始 Phase 0（生成階段）

- 把分支 prompt-p0 變基到 main（f54a9f8，v0.11.0）（只有方案的 2 個提交在其上）。對照 v0.11.0 檢查正文行號，修正了 3 個偏移（`H3Engine.swift:509`、`src/core/h3_plan.h:56`、`src/model/h3_text_encoder.c:20`）。其餘保持同一行。
- v0.11.0 的文字編碼器有 `TEXT_STOCK_VOCAB = 151669`，經過文字投影的路徑拒絕 H3 標籤 ID。與 §3.4 的"不要讓它產生 151,669 及以上的 ID"是同一界限。
- 生成時，`tools/prompt_phase0/generate.py` 用 `POST /api/generate` 請求執行中的 H3MacPi（release 0.11.0 (41)，`/Applications/H3MacPi.app`）。固定條件：模型 "MiniMax-H3 GGUF"、`landscape-medium`（672×384）、20 步、`speed_mode` 為 `quality`、無 LoRA、seed 20261121。增強提示詞為 A.2 的 full（官方指南 + 附錄）。
- 影片建立在比較項目 `~/H3MacPi-models/prompt-p0/project/prompt-p0`，`<case>_<condition>.mp4`、記錄 JSON 和用於並排檢視的 `index.html` 放在 `~/H3MacPi-models/prompt-p0/gen/full/`。
- 第一個影片（t01，原文，5 秒）耗時 388 秒。10 個 T2VA 案例 × 4 種條件（原文、Minimal、Standard、Creative）的 40 個影片按總時長預計需 5–6 小時（比最初估計的約 3 小時更長）。
- 結果見 A.4。10 個 I2VA 和 FL2VA 案例需要輸入圖像，因此稍後進行。

### A.4 2026-11-22 Phase 0（生成階段）：10 個 T2VA 案例 × 4 種條件的結果

在 A.3 的條件下生成 40 個影片（20:31–02:40，總生成時間 6.1 小時，無失敗）。影片和記錄在 `~/H3MacPi-models/prompt-p0/gen/full/`，並排頁面為同一位置的 `index.html`。

**下表透過檢視從每個影片等間隔提取的 5 幀填寫。** 影片未完整觀看。**音訊（對白、環境聲、音樂）未檢查。** 只有一個 seed。

| 案例 | 請求 | 原文 | Minimal | Standard | Creative |
|---|---|---|---|---|---|
| t01 | 一個豹頭戰士在森林中站起 | × 只有面部特寫。沒有森林，動漫風格 | ○ | ○ | ○（3 個鏡頭） |
| t02 | 雨夜路口，一個拿紅傘的女人回頭 | △ 一個拿紅傘的女孩。沒有路口，動漫風格 | ○ | ○ | ○（2 個鏡頭） |
| t03 | 祖母在廚房端上餃子湯（對白） | × 兩個年輕女子在傳統房間的低桌旁 | ○（寫了實拍，但圖像是動漫風格） | ○ | ○ |
| t04 | 招牌"咖啡 月光"，店主從門裡出現 | × 紙招牌上的字元崩壞。沒有門或店主 | ○ | ○ | ○ |
| t05 | 從低角度跟隨一隻在海灘上奔跑的柴犬 | × 室內的一人和一隻狗 | ○ | ○ | ○ |
| t06 | 兩個高中生在屋頂談話（對白） | × 像會議室的地方里的成年人 | ○ | ○ | ○ |
| t07 | 宇航員從窗戶俯視地球，緩慢拉遠 | △ 窗戶、地球和拉遠都有。沒有宇航員 | ○ | △ 宇航員似乎在窗外 | ○（新增了切到外景的鏡頭） |
| t08 | 動漫風格，一個女孩騎著腳踏車沿櫻花樹列前行 | ○ | ○ | ○ | ○ |
| t09 | 三個藍氣球和一個黃氣球升入灰色天空 | × 一個藍、一個黃稍後出現 | × 兩個藍、一個黃 | ○ | ○ |
| t10 | 烹飪節目風格，廚師翻炒米飯（對白） | ○ | ○ | ○ | ○ |
| | 符合請求（○） | 2 / 10 | 9 / 10 | 9 / 10 | 10 / 10 |

- **用中文原文（1–2 句）原樣時，10 個案例中有 6 個生成的圖像與請求不同。** 地點和人物互換（t03、t05、t06），數量不匹配（t09），出現未要求的動漫風格（t01、t02、t04）。三個增強條件基本符合請求。
- 招牌文字（t04）：三個增強條件都讓"月光"可讀。"咖啡"在 Standard 和 Creative 中可讀，在 Minimal 中較小且不確定（672×384）。原文有"喝月光"這樣的崩壞字元。
- Minimal 丟失了數量規格（t09。提示詞寫 `Three blue balloons and one yellow balloon`）。Standard 和 Creative 匹配。只有一個 seed，不能斷言 Minimal 不擅長數量。
- Creative 的鏡頭拆分（2–3 個鏡頭）實際偏離了所寫時間。
- **時間**：每影片平均原文 531 秒、Minimal 550 秒、Standard 560 秒、Creative 557 秒。提示詞從 30 字元增長到約 1,400 字元，使生成延長 4–5%。
- **此比較未分離的內容**：原文是中文，增強是英文 Context-IR。**這 4 種條件無法判斷效應來自英文還是格式。** 加入只把原文翻譯為英文的條件即可分離（10 個影片，約 1.5 小時）。
- **尚未決定**（§4 的 Phase 0 完成標準）：採用和預設級別將在使用者檢視影片和音訊後決定。生成中指令長度（full vs short）的比較、10 個 I2VA/FL2VA 案例以及續寫片段的寫法尚未開始。


### A.5 2026-11-25 重寫為獨立應用

- 按使用者提供的《H3 Prompt Studio（暫定名）實現方案》（2026-11-25）重寫正文（§1–§14）。保留進展（附錄 A）和先前方針變更（附錄 B、C），未刪除。主要變更見附錄 D。
- 對照 v0.12.2 標籤原始碼和 `docs/API.md` 檢查了該方案關於 API 的說明（§2.4）。以下一致：步數 2–40、HyperFlow 和 pi-H3 約束、`H3_API_PORT`、`/api/window/show`、`/api/preview`、`/api/models/detail`、`/api/models/select` 的存在、沒有 job ID、自定義片段與 v0.11.0 相同、續寫和切點條件、音訊 `none` 的含義、向上取整到 `5 + 17k`、`chainClipPrompt` 中的 `\n\n`，以及 `/api/generate` 可能在返回 `400` 前改變表單。此外，確認應用的編輯介面能載入分鏡檔案，並把它作為不生成而交接的手段（§6）。
- 未改變程式碼。分支 prompt-p0 在 main（f54a9f8，v0.11.0）之上，尚未變基到 v0.12.2。除方案的 2 個提交外，此分支還帶有其他工作的應用修復（75c371d，預覽的 "Show in Finder" 按鈕）。
- 生成評估（§12.2 的 E2 等）將在另一個會話的測量（`app_status.sh`，埠 8421）完成後進行。

### A.6 2026-11-26 計劃使用與應用輕量編碼器相同的 Qwen3.5-9B

- 按使用者提供的兩項調查（關於給 Qwen3.5-9B 新增 H3 投影和 LoRA 以替換 32B 編碼器的發行版），建立應用側方案 `plans/QWEN35_ENCODER_PLAN.md`。條件是該 9B 的權重可供輔助應用用於文字生成。
- 使用者決定（同日）：不把共享格式做成 MLX 版本。本方案也體現此點。推進應用方案的 Q0。
- 加入本方案：§9.5（新增）、§9.1 的 llama.cpp 和 MLX 行、§9.3 的一項、§10 的 `capabilities` 行、§11 的 H6 行、§13 的一項。H0–H5 的內容和順序不變。
- 2026-11-20 版本是"捆綁 llama.cpp 的 `llama-server` 作為子程序並預設使用 Qwen3.5-9B"的方案（附錄 C）。本方案接近它，但不同在於與應用共享權重，以及應用引擎把同一 9B 作為編碼器讀取。
- **同日使用者更正。** "不要做成 MLX 版本"意思是"參考 `mlx-swift-lm` 實現獨立實現"，並且也不要讓輔助應用使用 llama.cpp。據此修訂 §9.1 的表（加入自研實現行，把嵌入 llama.cpp 和 MLX 改為"不採用"）、§9.3 的 2026-11-26 項、§9.5 的角色/執行時/格式/未確認項、§11 的 H6 和 §13。2026-11-25 版本的"llama.cpp/MLX 作為釋出版工作程序候選"（附錄 D）在此撤回。外部端點（OpenAI 相容伺服器、Claude API）的處理不變。
- 未改變程式碼。輔助應用尚未實現。

### A.7 2026-11-30 為 v0.13.1 和對映鍵修訂

- 基於使用者提供的《H3 Prompt Studio（暫定名）實現方案 —— PK 相容修訂版》（基線 v0.13.1，2026-11-30）。該方案是在閱讀本方案的 v0.13.1 版本（blob `3c8b54c9`）和 `f0b707d` 版本（blob `d85a3f1f`）後寫的。本地確認本方案當前 blob 為 `3c8b54c9`，在 main、v0.13.1 和 prompt-p0 上相同。
- **分支**：prompt-p0 位於 `df9e6c2`（記錄輕量編碼器方案的提交），是 main（`22d7642`）的祖先，落後 main 77 個提交。prompt-p0 沒有獨有提交（`f0b707d` 和 `75c371d` 都在 main 中）。main 比 v0.13.1 標籤（`e5d7f5a`）早一個提交，差異僅為版本號提交。按使用者指示，把 prompt-p0 快進到 v0.13.1 標籤，並在其上提交此修訂（H0 基線變更）。
- **確認**（§2.4、§2.7）：從 v0.12.2 到 v0.13.1 有 73 個提交。輕量編碼器選項和 ID、權重大小（4B 8.88 GB、2B 4.26 GB、9B 19.31 GB、9B 4-bit 5.95 GB、鍵合計 0.30 GB、9B 投影和 LoRA 0.53 GB）、位置和清單、`GET /api/text-encoders` 和 `POST /api/text-encoders/setup`、省略 `text_encoder` 即 `standard`、輕量編碼器禁止續寫/鏈式生成/自定義片段/音訊指定、P-H3-Image 僅 standard、`standard` 的 `ready` 始終為 true。§2.4 的 v0.12.2 各項在 v0.13.1 中未變，行號更新為 v0.13.1（`h3_image.c` 363→371，`GenerationViewModel+API.swift` 1349→1402，`H3Engine.swift` 326→341）。
- **用本地檔案確認**：4B（NAS 備份）和 2B（`~/H3MacPi-models/release-0.13.1-te/`）的配置（36 層/2560，28 層/2048，8 個 KV 頭，頭寬 128）、`tie_word_embeddings` 為 true 且無 `lm_head`、最終 norm 存在、聊天模板在 `tokenizer_config.json` 中。應用預設位置（`~/Library/Application Support/H3MacPi/TextEncoders/`）目前沒有輕量編碼器。L0 的其餘部分是如何處理 `generation_config.json` 和圖像預處理設定。
- **本方案新增/修正**：開頭、§1.2（新增 3、6、9）、§2.4（基線和行號）、§2.7（新增）、§3.1、§3.2、§3.3（新增）、§5.2、§6、§7（基線、§7.2、§7.3、§7.4）、§8、§9.1、§9.2、§9.3、§9.5、§9.6（新增）、§10、§11（L0–L2、H0–H4、H6、H7、工作順序、驗收標準）、§12.1、§12.4（新增）、§13、§14、附錄 E。Phase 0 記錄（A.2–A.4）和附錄 B–D 未變。
- 未生成或測試。未改變程式碼。

### A.8 2026-12-01 L0：確認共享權重並讓 4B/2B 寫 R1（僅文字）

分支 prompt-l0（在 v0.13.1 之上）。工具在 `tools/prompt_l0/`（`check_shared.py`、`local_write.py`、`compare.py`），輸出在 `~/H3MacPi-models/prompt-l0/`。在確認應用的生成和其他 GPU 工作均未執行後執行。

**共享權重**（`check_shared.py`。與 v0.13.1 目錄比較，不向資料夾寫入任何內容）：

- 4B（從 NAS 備份複製）和 2B（`release-0.13.1-te`）在全部固定檔案的大小和 SHA-256 上與 `TextEncoderCatalog.swift` 一致，清單修訂也一致。
- 權重有全部層（4B 36，2B 28）、最終 norm 和輸入嵌入（BF16，[151936, 2560] 和 [151936, 2048]），沒有 `lm_head`，`tie_word_embeddings` 為 true。**無需額外權重即可寫文字。**
- 應用不下載的小檔案（與同一修訂的 Hub 列表比較）：`chat_template.json`（內容與 `tokenizer_config.json` 中的模板相同，因此不需要）、`generation_config.json`（269 位元組。取樣預設值 temperature 0.7、top_p 0.8、top_k 20；結束 token 151645 `<|im_end|>` 和 151643）、`preprocessor_config.json` 和 `video_preprocessor_config.json`（圖像/影片輸入需要）、`merges.txt` 和 `vocab.json`（`tokenizer.json` 足夠）。3 個所需檔案已獲取到輔助應用區域 `~/H3MacPi-models/prompt-l0/aux/<model>/<revision>/`（§9.6 步驟 4）。

**R1（僅文字）**：讓 4B/2B 作為普通 LLM 寫 Phase 0 的 20 個案例 × 3 個級別 × 2 種指令型別（完整官方指南 `full`，短版本 `short`）。指令、使用者文字、組裝和校驗與 `enhance.py` 相同，僅增加一段要求只返回 JSON。transformers 5.23、torch 2.15、MPS、BF16、取樣預設值來自 `generation_config.json`，seed 固定，輸出限制 1,536 token，若不是 JSON 則修正一次。

| 寫入方 | 指令 | 非 JSON（修復後） | 透過全部檢查 | 排除對齊行後透過 | 未請求對白 | 每案例平均（秒） |
|---|---|---:|---:|---:|---:|---:|
| Claude（Phase 0） | full | 0 | 59 / 60 | 59 | 0 | 6.8 |
| Claude（Phase 0） | short | 0 | 60 / 60 | 60 | 0 | 7.6 |
| 2B | full | 1 | 50 / 60 | 50 | 1 | 13.3 |
| 2B | short | 4 | 49 / 60 | 49 | 17 | 16.7 |
| 4B | full | 1 | 32 / 60 | 46 | 4 | 38.1 |
| 4B | short | 0 | **55 / 60** | 55 | 3 | 16.4 |

- "排除對齊行"是僅移除應用自己寫的固定單行（`enhance.alignment_line`）出現在描述開頭時重新校驗的數量。對 t09（三個藍氣球和一個黃氣球），三個寫入方都保留了數量。
- **4B，短指令**：JSON 在全部 60 個案例中首次正確，且沒有在限制處被截斷。5 個失敗是 2 個對白語言標籤損壞 `<d>中文]` 和 3 個描述中混入中文。它在 3 個 Creative 案例中新增未請求的對白（"哎呀"等）。在 i2va 中，它有時新增未見圖象的外觀，並丟掉請求動作的後半（i06 的 "put it on the shelf"）（未被校驗捕獲。透過閱讀發現）。
- **4B，完整指南**：在 20 個 i2va/fl2va 案例的大部分中，它自己寫了對齊行（因為指南有示例）。Creative 有時超過每案例 60 秒（最長 302 秒），2 個案例一直寫到限制。
- **2B**：使用短指令時，它在 17 個沒有對白的案例中新增了"早上好"等對白。它有時缺少 JSON 逗號，無法停止重複同一句直到限制（f01、f04），改寫招牌文字（"咖啡" → "咖斐"），並把對白移入 `overall_soundscape`。
- **輸入長度**（Qwen 分詞器）：完整指南指令約 4,360 token，僅自身就超過 4,096 的暫定上下文。短指令約 1,320 token。加上輸出，短指令最多 1,650 token（4B）。
- **速度**（transformers MPS 參考值，不是自研實現值）：4B 為 9–13 token/秒，2B 為 20–28 token/秒。4B 使用短指令平均每案例 16.4 秒，最長 24.8 秒，在暫定目標（每案例 60 秒）內。載入為 2–5 秒（檔案在頁快取中時）。記憶體未測量。

**由此可以說**（R1 僅文字；做成影片後的好壞見 R3）：

- 把 4B 作為首個評估候選（§9.6）在文字階段得到支援。2B 在現有指令下作為最輕候選仍不足，原因是未請求的對白和重複。
- 不要對 4B/2B 使用完整官方指南；以短指令為基線（如 §9.6 的"4B/2B 的模板"）。
- 要加入的應用側校驗：拒絕請求中沒有的對白（`<d>`），檢查對白語言標籤的形狀，移除固定對齊行，檢測並停止重複。2B 將在這些和指令調整後重新測量。
- 未做：9B（BF16 為 19.3 GB，在 24 GB Mac 的參考環境中放不下。與使用者確認是否使用 MLX 4-bit 作為參考）、忠實翻譯條件，以及 R3 及以後（生成）。

### A.9 2026-12-01 L1：用自研 C/Metal 讓 4B/2B 寫文字

分支 prompt-l1（在 prompt-l0 之上）。按使用者指示（"推進到 L1"）。

**構建內容**：

- `src/llm/h3_llm.{h,c}`：Qwen3-VL 語言模型。把權重常駐在 GPU（4B 為 8.04 GB；不讀視覺塔），有逐層 KV cache（token 順序，容量 4,096，4B 為 576 MiB），並用全部層、最終 norm 和輸入嵌入（`tie_word_embeddings`）的詞表投影產生 logits。輸入按 512 行塊流式處理（prefill 和 decode 同一路徑）。層計算原樣呼叫與當前文字編碼器相同的引擎函式（RMSNorm、linear、Q/K norm、RoPE、SwiGLU、embeddings）。RoPE 表像 transformers 一樣舍入到 BF16。不讀 H3 對映鍵、投影或 LoRA。不寫模型資料夾。
- `src/llm/h3_llm_gpu.{h,m}`：唯一缺失的核。新行因果地注意包括快取中過去行的 GQA。內容是與當前 `h3_gqa_causal_bf16` 相同的計算和順序，只是鍵數設為"過去數 + 行數"。**它從自己的原始碼編譯到自己的庫**，因此引擎的 shader 檔案和 `libh3.a` 不變。
- `tools/h3_llm_cli.c`（`make h3_llm`）：聊天格式（`<|im_start|>`…）、tokenize（引擎的 `h3_tokenizer`、`tokenizer.json`）、貪心和取樣（temperature、top-k、top-p、seed）、結束 token、解碼、teacher forcing、logits 匯出，以及"全部一次"與"最後一個稍後"的比較。結果為一個 JSON。
- `Makefile`：把 `src/llm` 加入搜尋路徑，並加入構建 `h3_llm` 的規則。`libh3.a` 的內容不變。
- `tools/prompt_l1/`：`reference.py`（用 transformers 建立同一提示詞的 token、貪心 64 token 和逐階段 logits）、`compare_native.py`（與 `h3_llm` 比較）、`noise_floor.py`（BF16 執行之間差異的基線）。輸出在 `~/H3MacPi-models/prompt-l1/`。

**正確性**（6 個案例：一段短對話、4 個短指令案例、1 個完整指南案例（4,377 token）。每個 64 token）：

| | 2B | 4B |
|---|---|---|
| 聊天格式 token | 6 個全部與 transformers 一致 | 6 個全部一致 |
| teacher forcing 下 top-1 token 一致 | 325 / 328 | 324 / 328 |
| 不一致階段參考 top-1 與 top-2 的差距 | 0–0.125 | 0–0.25 |
| logit 差異（平均絕對） | 0.058–0.082 | 0.060–0.077 |
| 全部一次與最後一個稍後的差異（最大） | 0.28–0.50 | 0.22–0.29（top-1 全部相同） |
| 自由貪心與參考一致的長度 | 8/8，3 個案例 64/64，38/64，27/64 | 8/8，2 個案例 64/64，61/64，55/64，28/64 |

- 所有不一致都發生在參考 top-1 和 top-2 幾乎並列的階段（1–2 個 BF16 步）。自由貪心一旦在那裡選了不同的詞就會發散。
- **基線**（`noise_floor.py`，用 2B CPU F32 單次透過作為"精確值"）：與 F32 的平均差異自研為 0.043–0.058，transformers BF16 為 0.042–0.065。與 F32 的 top-1 一致自研為 326/328，transformers BF16 為 325/328。**自研實現的準確度與 transformers BF16 相當**。transformers 自身在生成與單次透過之間也平均相差 0.041–0.065（4B 為 0.044–0.053）。
- 讓自研 4B 用短指令和取樣（預設 0.7、0.8、20）寫 t03（standard），它在 217 token 停止，可作為 JSON 讀取，並透過全部 Phase 0 檢查。

**速度和記憶體**（M5，24 GB。transformers 值為 L0 參考）：

| | 2B | 4B |
|---|---:|---:|
| decode（token/秒） | 10.1 | 4.6 |
| prefill 約 1,330 token（秒） | 1.2 | 2.8 |
| prefill 4,377 token（秒） | 15.6 | 38.9 |
| 參考：transformers MPS decode | 約 25 | 約 11 |

- 4B 峰值記憶體（`phys_footprint`）為 8.81 GB。權重載入為 0.7 秒（檔案在頁快取中時）。
- 4B 寫 t03 約需 51 秒：prefill 2.8 秒 + 217 token。勉強符合暫定 60 秒目標。**decode 不到 transformers 的一半**；據認為（未測量）是因為每 token 約 600 條命令在一個 command buffer 中發出並等待，以及單行線性用引擎的矩陣積（為多行設計）計算。長 prefill 慢是因為注意力核每行和頭用一個 threadgroup 讀取所有鍵。兩者將在 L2 測量並修復。

**迴歸**：引擎的 C、Objective-C 和 shader 原始碼未變（只加了 Makefile 規則）。`make test` 透過（需要真實權重或固定材料的測試照常跳過）。途中，用 `getenv` 讀取環境變數被 `tools/check_options.py` 阻止，因此移除了該開關（RoPE 表始終舍入到 BF16）。

### A.10 2026-12-01 L2：速度、工作程序、測量

分支 prompt-l2（在 prompt-l1 之上）。按使用者指示（"推進到 L2"）。引擎原始碼未變（只加入 `src/llm/`、`tools/` 和 Makefile 規則）。

**加速**（全部在 `src/llm/` 內。測量並確認原因後修復）：

1. **單行線性**：decode 只有一行，但引擎的通用線性（16×16 塊）讓 16 個行執行緒中的 15 個空閒，並稀疏讀取權重行。加入為少行（最多 8）專用的核（每個輸出列一個 SIMD 組，順序讀取權重行，F32 累加，最後一次性舍入到 BF16）。4B decode 從 4.6 提升到 12.4 token/秒。CPU 命令建立時間 64 token 為 0.02 秒，因此時間幾乎全在 GPU。短上下文時，4B 每 token 66 ms，8.04 GB 權重約 122 GB/s，相當接近記憶體頻寬。
2. **提示詞注意力**：每行和頭用一個 threadgroup 讀取所有鍵的核很慢。提示詞一次處理，沒有過去時使用引擎的 MPSGraph 路徑（`h3_gpu_gqa_causal_graph_bf16`）。4B prefill 從 1,329 token 的 2.8 秒降到 0.95 秒，從 4,377 token 的 38.9 秒降到 3.7 秒。
3. **Decode 注意力**：以 256 個鍵為單位並行塊計算單行注意力，最後合併（split-k）。4B 在 4,377 token 上下文中的 decode 從 9.4 提升到 12.4 token/秒。

| | 2B | 4B |
|---|---:|---:|
| decode（上下文約 70 / 1,330 / 4,400 token） | 32.8 / 30.8 / 27.5 | 14.7 / 13.6 / 12.4 |
| prefill 1,329 / 4,377 token（秒） | 0.40 / 1.45 | 0.95 / 3.73 |
| 參考：L1 decode（1,330） | 10.1 | 4.6 |
| 參考：transformers MPS decode | 約 25 | 約 11 |

**再次正確性**（`compare_native.py`、`noise_floor.py`）：teacher forcing 下 top-1 一致 2B 為 328/328，4B 為 327/328（唯一不一致的參考 top-1 和 top-2 並列）。2B 與 F32 的平均差異為 0.037–0.053（transformers BF16 0.042–0.065），與 F32 的 top-1 一致為 325/328（transformers BF16 也為 325）。加速未降低準確度；與 L1 相同或更好。

**工作程序**（`tools/h3_llm_worker.c`，`make h3_llm_worker`）：載入一次模型的獨立程序，對標準輸入的每行 JSON 回答一個案例。`generate`（system、user、輸出限制、temperature、top-p、top-k、seed）、`cancel`（在 token 之間停止）、`exit` 和輸入結束（退出並歸還記憶體）。向標準輸出逐行寫 `ready`、`started`、`progress`（每 32 token）、`result`、`error` 和 `bye`。不向標準錯誤寫提示詞或答案。聊天格式和取樣拆分為 `src/llm/h3_llm_text.{h,c}`，與 `h3_llm` 共享。

**使用工作程序的 R1**（`tools/prompt_l2/worker_run.py`。與 L0 相同的 20 個案例 × 3 個級別，短指令，預設取樣。無第二次修正）：

| | 4B | 2B |
|---|---:|---:|
| 透過全部檢查 | 53 / 60 | 43 / 60 |
| 非 JSON | 0 | 9（全部重複到 1,536 限制） |
| 未請求對白 | 4 | 22 |
| 每案例時間（平均 / 最大，秒） | 16.9 / 29.3 | 16.6 / 58.5 |
| 啟動到就緒（秒） | 0.7 | 0.7 |
| 取消（直到第 32 個 token 停止，秒） | 3.5 | 1.6 |
| 退出時間（秒） | 0.22 | 0.10 |
| 峰值記憶體（`phys_footprint`） | 9.42 GB | 4.48 GB |

- 4B 的 7 個失敗是 5 個描述中混入中文（t05 "柴犬"、t08）和 2 個對白語言標籤（t06）。與 L0 的 transformers 4B（55/60）種類相同，數量略有不同，原因是取樣隨機性。
- 2B 與 L0 一樣，即使自研也有許多重複和未請求對白。以現有指令不可用。
- **記憶體略有增長**：4B 在 61 個案例中從 9.13 增至 9.42 GB。約每個 17 種提示詞長度 18 MB，因為 MPSGraph 按長度保留圖和因果掩碼。工作程序是"批次寫完後結束"（§9.2），因此正常使用有界。長時間連續執行時，在一定案例數後重啟或對齊長度。
- 0.7 秒啟動是模型檔案在 OS 頁快取中時。H3 生成等之後，被逐出快取時從磁碟讀取 8 GB 需要時間（未測量）。

**24 GB 上的組合**：4B 工作程序使用 9.4 GB，因此不能與 H3 DiT（M5 上 int8 約 18 GiB）同時載入。遵循 §9.2 的順序："用工作程序寫 → 確認退出 → 用 H3 生成"。應用執行時的端到端測量（應用快取殘留、swap）尚未進行。

**對照 L0–L2 驗收標準**（§11）：已滿足權重位置和修訂確認（L0）、全部層生成和與參考比較、長上下文和多 token decode、迴歸測試（L1）、應用停止時的獨立測量、退出後釋放（程序終止）、每案例 60 秒內（L2）。剩餘的是與應用一起的端到端順序執行，以及無外部雲的儲存/復現（輔助應用側工作，H1）。

### A.11 2026-12-01 H1：獨立應用骨架

分支 prompt-h1（在 prompt-l2 之上）。按使用者指示（"推進到 H1"）。H3MacPi 主體（`native/H3MacPi`、引擎）未變。

**位置與構建**：`native/PromptStudio/`（獨立 Swift 包。tools 5.9，macOS 15.0。應用包和簽名構建不依賴它）。用 `swift build|test --package-path native/PromptStudio --scratch-path ~/H3MacPi-models/prompt-h1/build` 構建和測試（在同步資料夾之外）。`swift run` 或開啟構建出的 `PromptStudio` 會作為普通視窗應用啟動（包裝成 `.app`、簽名和捆綁工作程序是 H6）。

**元件**（對應 §3.1 名稱）：

- `StudioCore`：資料型別（`PromptItem`、`PromptCandidate`、`AcceptedPrompt`、`WriterRecord`、`TargetEncoder` 等）、模板、響應解析、校驗、組裝、`Enhancer`（增強流程）、`PlanStore`（儲存）。
  - **分離原文、候選、採用版本和傳送版本**（§6）。增強不改變原文；重新增強只新增候選；採用版本只在使用者按"採用"或手動編輯時改變。傳送版本目前與採用版本相同（9B 的讀音標註尚未實現；實現時在介面顯示提示）。
  - **模板**：影片使用 Phase 0 的短指令和附錄，加上與 L0 相同的"只返回 JSON"段落。測試確認**文字和 SHA-256 與 L0/L2 測量的一致**（`28c43e62…`）。還加入了圖像（我們自己的短指令，匹配 MiniMax-H3-Image-PE 輸出形狀 `expanded_caption` 和 `aspect_ratio`）和僅翻譯指令。不包含官方指南文字（直到 §13 的許可證確認）。
  - **校驗**：把 `enhance.py` 的檢查移植到 Swift（相同名稱、相同順序）。測試確認在 L0/L2 寫的記錄（100 多個案例）上**所有結果與 Python 一致**（透過 `H3_PROMPT_RECORDS` 傳入記錄資料夾時）。加入應用專用檢查：使用者在「」或引號中寫的字元是否逐字保留（`quoted_text_not_verbatim`），以及未請求的對白（`dialogue_added`，A.8）。小模型寫的對齊行僅在為固定單行時移除。
  - **響應無法讀取時**：對能繼續對話的寫入方，讓其修正一次；對工作程序（一次往返），用不同 seed 重寫一次。仍失敗則在候選中保留錯誤和響應原樣，不改變原文或採用版本。
  - **儲存**：`~/Library/Application Support/H3 Prompt Studio/Prompts/<UUID>.json`（每案例一個檔案，原子替換）。讀取更新格式檔案但不寫回。報告無法讀取的檔案並保留。刪除進入廢紙簍。`H3_PROMPT_STUDIO_FOLDER` 改變位置（用於測試）。
- `LLMProviders`：三種寫入方型別。`WorkerProvider`（在需要時啟動 L2 的 `h3_llm_worker`，交換 JSON 行，可取消和退出）、`OpenAICompatibleProvider`（`/v1/chat/completions`。在設定中需要同意把請求文字傳送到目標，金鑰在鑰匙串）、`MockProvider`（固定響應）。Claude API 尚未加入。
- `SharedModels`：儲存與 v0.13.1 目錄相同的固定 4B/2B 值（修訂、每個檔案的大小和 SHA-256），搜尋應用資料夾（包括 `H3_TEXT_ENCODER_DIR`）、應用 API（`GET /api/text-encoders`，如果執行中）和設定中新增的資料夾，**只讀**。根據大小和應用清單判斷"已準備"，全檔案重雜湊為單獨操作。不查詢對映鍵。
- `PromptStudioApp`（SwiftUI）：左側列表，右側編輯器（標題、影片/圖像、起始模式、長度、級別、生成所用文字編碼器、原文、建立/取消增強候選、候選及校驗結果和中文摘要、採用、編輯採用版本、傳送版本、複製、JSON 匯出）。設定（寫入方型別、工作程序位置、共享模型選擇和搜尋位置、OpenAI 相容伺服器、temperature）。手動終止本地 LLM 的按鈕（§9.2），以及應用退出時終止工作程序。

**測試**（`swift test`）：23 個。響應解析、校驗（透過示例和各種失敗）、引用文字提取、對齊行處理、模板文字和雜湊、增強流程（良好響應、一次修復、一次往返寫入方重試、兩次嘗試都損壞時保留原文、原文原樣）、儲存（往返、更新版本、損壞檔案）、OpenAI 相容請求和響應（模擬通訊）、共享模型發現。以下 3 個僅在環境變數存在時執行：與 Python 匹配（`H3_PROMPT_RECORDS`）、本地 4B/2B 變為"已準備"（`H3_SHARED_MODELS`）、**真實工作程序和 4B**（`H3_LLM_WORKER`、`H3_LLM_MODEL`）。全部透過。

**使用真實 4B**（透過工作程序，預設取樣）：

- 影片（咖啡店招牌）：22.3 秒透過全部檢查的候選。取消（3 秒內停止長生成）和退出也由測試確認。擷取了包含此候選的應用截圖，看到列表、原文、候選、採用版本和傳送版本顯示（使用 `H3_PROMPT_STUDIO_FOLDER` 指定臨時資料夾，未觸碰通常儲存位置）。
- 圖像（雨夜路口和招牌"深夜食堂"）：產生了可讀候選，但招牌文字寫在單引號而不是英文雙引號中，因此校驗報告 `quoted_text_not_verbatim` 和 `not_english_outside_quotes`。
- 僅翻譯（"小心燙，別碰鍋。"）：它把對白也翻譯成了英文，校驗報告 `quoted_text_not_verbatim`。
- 兩種情況下校驗都正確捕獲，候選顯示"帶警告"。修復 4B 的圖像和翻譯指令是下一任務（§9.6 的"4B/2B 的模板"）。

**對照 H1 完成標準**（§11）：不啟動應用即可進行圖像/影片增強、編輯、儲存、恢復和複製。損壞 JSON 不丟失原文（測試）。用已準備模型可進行本地增強（用真實 4B 確認）。剩餘：介面操作本身沒有自動化測試；介面只拍照檢視過。Claude API 寫入方、圖像和翻譯指令修復、9B 的讀音標註。

### A.12 2026-12-01 為 4B 修復圖像和翻譯指令

分支 prompt-h1-templates（在 prompt-h1 之上）。H1 中，4B 把圖像招牌文字寫在單引號中，並在僅翻譯模式中翻譯對白（A.11），因此按使用者指示（"先修指令"）修復。

**測量方法**（`tools/prompt_h1/template_eval.py`）：讓工作程序和 4B 把 Phase 0 的 20 個請求文字作為圖像寫，3 個級別（60 個案例）和僅翻譯（20 個案例）。使用與應用相同的組裝（指令檔案 + JSON 段落）和相同校驗，seed 按案例固定以比較版本。指令版本為 `tools/prompt_h1/templates/v1`–`v3`，輸出在 `~/H3MacPi-models/prompt-h1/templates/`。所用版本中的示例使用不在 20 個評估案例中的請求文字（初稿用 t03/t04 作示例，因此在測量前替換）。

| | 透過全部檢查 | 應用引號清理後 | 保留「」字元 |
|---|---:|---:|---:|
| 圖像 v1（H1 指令） | 42 / 60 | 51 / 60 | 9 / 15 |
| 圖像 v2 | 45 / 60 | **52 / 60** | **11 / 15** |
| 圖像 v3 | 46 / 60 | 50 / 60 | 8 / 15 |
| 翻譯 v1 | 15 / 20 | 15 / 20 | 1 / 5 |
| 翻譯 v2 | **19 / 20** | 19 / 20 | **4 / 5** |

- **v2 改了什麼**：把引用規則移到頂部，加入"用英文雙引號，不改一字"，並加入正確和錯誤示例（單引號、翻譯）。翻譯加入保留「」包括括號不翻譯的示例。圖像中對白用雙引號寫為對話氣泡或字幕。
- **v3**（v2 加一個翻譯句首名詞的示例"A samurai, not A武士"）沒有改善。60 個案例中隨機變化大，與 v2 的差異在誤差內。**採用 v2**（應用模板版本 2）。
- **剩餘失敗**（v2）：句首主語寫成中文（"A柴犬"、"A少女"、"A宇航員"，60 箇中 3–4 個），圖像請求中丟掉對白（t03、t06）。兩者都被校驗捕獲並在候選中警告。無法機械修復，因此如需要，以後加入"校驗失敗則用不同 seed 重寫一次"。
- **應用側**：如果使用者在「」或引號中寫的字元仍被單引號、彎引號或「」包圍，轉換為英文雙引號（圖像描述和影片描述。只針對使用者字元本身）。上表"清理後"列即此。翻譯校驗加入"引號外是否為英文"。在候選中記錄應用改了什麼（移除對齊行、修正引號）（`cleanups`）。
- **使用真實 4B，H1 中失敗的 2 個案例**：圖像（雨夜路口和"深夜食堂"）把招牌文字寫在雙引號中，翻譯保留"小心燙，別碰鍋。"，**兩者都透過全部檢查**。`swift test` 全部透過，包括與 Python 匹配、本地模型和真實工作程序。
- 影片指令未變（L0/L2 測量的文字。4B 的失敗是描述中混入中文和對白語言標籤，A.10）。

### A.13 2026-12-01 H2：用 H3MacPi API 一次生成一個

分支 prompt-h2（在 prompt-h1-templates 之上）。按使用者指示（"開始 H2"）。H3MacPi 主體未變。

**構建內容**（`native/PromptStudio`）：

- `StudioCore/Generation.swift`：`GenerationProfile`（尺寸、步數、seed、reuse）、`H3Environment`（H3MacPi 報告的內容）、`JobRecord`（傳送 JSON 及其 SHA-256、目標、狀態、結果檔案）、`H3RequestCompiler`。
  - **傳送前校驗**（§7.4）：是否存在採用版本、引擎就緒、是否有其他生成執行、命名項目、輕量編碼器是否已準備、影片模型是否真有標準編碼器（32B）（模型資料夾中的 `FL2VA/text_encoder`。不要依賴 API 的 `ready`，§2.7）、HyperFlow 4/6/8 或普通 2–40、尺寸格式，以及圖像僅 P-H3-Image 的 `standard`。H2 尚不傳送由首/尾圖像生成的影片。
  - **請求體**：**始終寫** `text_encoder`、seed（字串）、`loras: []`、`speed_mode`、`reuse`、`count: 1`（因為省略會讓應用回退到預設值而不是表單，§2.4）。鍵按順序寫，使相同請求有相同雜湊。
- `H3APIClient`（新 target）：`H3API`（僅 127.0.0.1，token 每次從檔案讀取且從不寫到任何地方。區分不可達、401、403、400、404、409 等；傳送中斷開的 POST 視為"接受狀態未知"）和 `GenerationCoordinator`。
  - `environment()`：狀態、正在使用的影片模型及其詳情（家族、步數選項）、32B 是否存在、圖像模型、已準備的文字編碼器、開啟的項目。
  - `openProject()`：開啟輔助應用專用的命名項目（不存在則建立）。不觸碰其他項目的檔案（應用視窗會切換到該項目。在確認介面說明此點）。
  - `run()`（§7.5）：確認沒有生成執行且開啟項目是目標，記錄影片和圖像列表，**傳送一次**（即使接受狀態未知也不重發），每 2 秒輪詢狀態，完成後檢查錯誤，僅當**同一項目中恰好有一個新檔案**時接受為結果。如果項目中途變化，或有 0 個或 2 個以上新檔案，停止並記錄原因。
- 介面：採用版本下方的"用 H3MacPi 生成"（正在使用的模型、尺寸、步數、seed 鎖定、阻塞原因列表、**顯示要傳送 JSON 的確認單**、進度和取消、生成記錄和"Show in Finder"）。H3MacPi 埠、目標項目位置和名稱的設定。生成前停止本地 LLM 工作程序（§9.2）。

**測試**：用模擬 H3MacPi（用 URLProtocol 模擬 API），讀取狀態、繫結完成和結果、409 時不重發、項目變化時停止、有 2 個新檔案時不判定、引擎錯誤、不為另一個項目傳送、401（不洩露 token）。請求組裝規則和請求體。整個包 36 個（31 透過，5 個需要環境變數的跳過。帶環境變數的真實工作程序和真實 H3MacPi 測試也透過）。

**真機**（M5，24 GB。通常安裝的 H3MacPi 是 0.12.1，沒有 `text_encoder`，因此直接在 release 工作資料夾啟動 v0.13.1 構建，未替換。用 `H3_TEXT_ENCODER_DIR` 把輕量編碼器位置設為 `~/H3MacPi-models/prompt-l0/TextEncoders`（從 NAS 備份複製的 4B/2B 和對映鍵）。API 已在全域性設定中開啟。確認沒有其他 GPU 工作）：

- 測試 `EndToEndTests`：工作程序和 4B 為影片（咖啡店招牌"咖啡 月光"，3 秒）和圖像（雨夜路口和"深夜食堂"）寫提示詞（都透過校驗）→ 停止工作程序 → 建立專用項目 `~/H3MacPi-models/prompt-h2/project/H3 Prompt Studio test` → 生成。尺寸 672×384，8 步，seed 20261201。

| | Standard（32B） | 4B（1 層鍵） |
|---|---|---|
| 圖像（768×768） | 完成，47 秒 | **未傳送**（正在使用的圖像模型是 P-H3-Image，僅支援 standard。傳送前校驗停止） |
| 影片（3 秒） | 完成，110 秒 | 完成，107 秒 |

- 三個都正確繫結到項目中的新檔案（影片直接在項目下，圖像在 `images/`。原樣使用 API 返回的路徑）。檢視圖像，圖像有拿紅傘的女人、雨夜路口和招牌（字元崩壞為"深夜餐線"，由圖像模型繪製），兩個影片都有舊店的"咖啡 月光"招牌和店主出現在門口。8 步較粗糙。
- 測試後終止啟動的 v0.13.1 構建（用 SIGTERM 終止，正常退出會消失的 token 檔案因此保留。下次 H3MacPi 啟動時會重建）。
- 測試項目有 `references/bike.png`。輔助應用沒有傳送參考（圖像請求沒有 `references`）。認為是應用表單持有的參考圖像被複制到新項目（未確認）。
- **對照 H2 驗收標準**（§11）：已滿足不啟動應用即可編輯/儲存/複製（H1）、連線 v0.13.1 並區分認證錯誤（測試）、顯式 `text_encoder`、獲取 4B/2B 設定狀態、確認目標和條件並執行 T2I 和 T2V 且把結果繫結到計劃、不用輕量編碼器傳送 P-H3-Image 請求、不重發未知請求、不暴露 token、不改變應用。**用 4B 鍵建立圖像除非使用 MiniMax H3 Image 否則無法嘗試**（當前圖像模型是 P-H3-Image）。輕量編碼器不傳送續寫、鏈式生成或音訊指定的規則屬於 H3 範圍（H2 僅覆蓋從文字生成）。介面的"用 H3MacPi 生成"部分構建成功但未拍照。

### A.14 2026-12-01 H3：片段製作計劃

分支 prompt-h3（在 prompt-h2 之上）。按使用者指示（"推進到 H3"）。H3MacPi 主體未變。

**構建內容**（`native/PromptStudio`）：

- `StudioCore/ClipPlan.swift`：`ClipProject`（故事、目標長度、設定 `ClipBible`（視覺風格、角色、場景、音訊）、共享提示詞、片段、生成編碼器、生成設定、記錄）、`ClipSpec`（標題、3–15 秒、`continuation`/`cut`、切點首圖、片段提示詞、`stale`）。
  - **長度**（§5.3）：`ClipMath`。每個片段向上取整到 5+17k 幀，續寫重疊 22 幀，切點不重疊。每個片段的起始幀和總計。
  - **H3MacPi 讀取的文字**（§5.4）：在介面顯示"共享 + 空行 + 片段"（與 `chainClipPrompt` 相同）。採用 §5.4 的 (b)（共享是風格和角色的簡短自然語言文字，片段是短指令）。
  - **重新生成標記**（§5.5）：改變一個片段會把它和透過續寫連線的後繼片段標為"已改變"。改變共享提示詞或設定會標記全部。生成成功時清除。
  - `ClipRequest`：**傳送前校驗**（片段長度、提示詞、切點首圖是否確定且存在、引擎、命名項目、32B 是否存在、步數、尺寸。**不要用輕量編碼器傳送鏈式生成**）。**請求體**（共享放在頂層 `prompt`，每個片段放在 `clips`。從第二個片段起，續寫為 `images: "same"`，或切點為 `images: "frames"` 和 `first_frame_path`，`audio: "none"`（不口型同步；片段產生自己的聲音）。不寫頂層 `seconds`）。**使用輕量編碼器時**，`independentItems` 讓每個片段成為單獨影片（從文字，無續寫、切點或連線）。**分鏡檔案**（版本 2。與 H3MacPi 的 `StoryboardFile` 相同鍵和相同寫入方法（`JSONEncoder`）；`start` 和 `seconds` 為從幀得到的 2 位小數秒）。
- `StudioCore/ClipPlanner.swift` 和指令 `clip_plan_instruction.md`：讓寫入方把設定、共享提示詞、2–6 個片段（標題、秒數、連線方式、簡短英文指令）和中文摘要寫為 JSON。無法讀取則修正一次（一次往返的工作程序用不同 seed 重寫一次）。第一個片段必須是續寫，秒數在 3–15 內。**警告**（非阻塞）：片段數、與目標長度的偏差、是否為英文、使用者的「」字元是否保留、中文摘要。
- `ClipStore`：每案例一個檔案儲存片段製作計劃（`…/H3 Prompt Studio/ClipProjects/`）。規則與 `PlanStore` 相同。
- `GenerationCoordinator`：鏈式生成會建立多個新影片，因此如果恰好一個帶 `joined_clips`，用它作為結果。
- 介面：左側列表頂部在"提示詞"和"片段製作計劃"之間切換。製作計劃介面：故事和目標長度、"建立計劃"、摘要、無法讀取的響應、設定、共享提示詞、片段（標題、秒數、續寫/切點、切點首圖選擇（未解決時提示）、提示詞、H3MacPi 讀取的文字、上移/下移、刪除、已改變標記）、總幀數和秒數、生成編碼器/尺寸/步數、阻塞原因、"匯出為分鏡"，以及 standard 的"鏈式生成…"（帶 JSON 確認）、輕量的"每個片段作為單獨影片生成"。

**測試**：時長計算（3、5、7、15 秒 = 73、124、175、362 幀，續寫和切點起始）、傳送文字、校驗（未解決切點、缺失圖像、輕量、沒有 32B 的模型）、請求體、分鏡（鍵、起始秒、`firstFrame`）、重新生成標記、計劃讀取和警告、一次修復、儲存、選擇連線影片。整個包 47 個（41 透過，6 個需要環境變數的跳過）。

**真機**（與 H2 一樣，直接啟動 v0.13.1 構建，並用 `H3_TEXT_ENCODER_DIR` 指定輕量編碼器位置。專用項目。確認沒有其他 GPU 工作。672×384，8 步，seed 20261201）：

- 故事"一個豹頭戰士在霧濛濛的森林中醒來並慢慢站起。他向森林深處走去。場景變化，戰士站在一座古老石制廢墟的入口。"，目標 13 秒。
- **4B（工作程序）寫了計劃**：34 秒，無警告。5 秒（續寫）、4 秒（續寫）、4 秒（**切點**。在場景變化處，它自己做了切點）。
- **切點首圖**：從該片段的"共享 + 片段"文字，用 H3MacPi 的圖像模型（P-H3-Image，standard）建立 672×384 圖像，並作為 `first_frame_path` 使用。
- **鏈式生成（standard）**：580 秒完成並繫結到 `…_joined.mp4`。**長度為 13.167 秒 = 316 幀，與輔助應用的計算一致（124+107+107−22=316）**。檢視每個片段的幀：在霧濛濛的森林中起身 → 站立 → 切到森林中長滿苔蘚的石門 → 戰士站在其入口。
- **4B 編碼器**：鏈式生成被校驗停止，3 個片段作為單獨影片生成（193、162、160 秒，全部完成）。
- 分鏡檔案匯出也在測試中完成（未嘗試在 H3MacPi 介面載入）。

**觀察**：

- 4B 的共享提示詞包含"stands in the misty forest"和"No movement"。指令說"不要寫動作或事件"，因此共享部分混入了場景和動作（這可能是第三個片段變成森林中的門而不是廢墟的原因之一）。計劃校驗應捕獲"共享中的運動詞"，或應用從設定（風格和角色）以固定形式組裝共享（下一項改進）。
- 角色外觀在 3 個片段中基本保留（豹頭、金邊盔甲）。切點後從圖像開始，因此角色在圖像側是否對齊很重要。

**對照 H3 完成標準**（§11）：已滿足建立、編輯和儲存混合續寫和切點的 3 片段計劃；素材（切點圖像）可用時用標準編碼器透過 API 生成；不用輕量編碼器傳送相同請求，而是一次一個地生成單獨影片；儲存和恢復（測試）。介面操作沒有自動化測試，製作計劃介面未拍照。

### A.15 2026-12-01 應用組裝共享提示詞

分支 prompt-h3-common（在 prompt-h3 之上）。H3 真機執行中，4B 的共享提示詞包含"stands in the misty forest"和"No movement"（A.14），因此按使用者指示（"Improve common prompt"）修復。

**變更**：停止讓寫入方寫共享提示詞，**由應用從"視覺風格"和"角色外觀"組裝**（§5.4 的 (b)）。指令中，風格僅為外觀（實拍或動漫、顏色、光線、鏡頭），角色僅為外觀（臉、頭髮、服裝和顏色），地點和動作寫在每個片段中。應用把句子開頭大寫，末尾加句號（4B 寫風格句沒有句號，與角色句連在一起），並移除"wearing none"。如果共享文字包含運動或鏡頭運動詞，或出現在 `setting` 中的地點詞，發出警告。介面加入"從設定重建"。

**測量方法**（`tools/prompt_h3/plan_eval.py`）：讓工作程序和 4B 為 8 個不與評估案例重疊的故事（有場景變化的、包含「」對白或招牌的）寫計劃，每個 2 個 seed。指令版本為 `tools/prompt_h3/templates/v1`–`v3`，輸出在 `~/H3MacPi-models/prompt-h3/plan-eval/`。用最終校驗規則重新評分已儲存響應（`--rescore`）。

| | v1（H3 指令） | v2 | **v3（採用）** |
|---|---:|---:|---:|
| 共享中的運動/鏡頭運動詞 | 10 / 16 | 0 | **0** |
| 共享中的地點詞 | 16 / 16 | 1 | **0** |
| 「」字元未保留 | 2 | 4 | 3 |
| 引號外的中文 | 1 | 2 | 0 |
| 風格逐字複製指令示例 | — | 12 / 16 | 0 |

- **v2**（停止共享併為風格和角色加入正確和錯誤示例）導致 4B 逐字複製示例（12 個風格案例是同一句，武士角色變成示例的"a tall warrior"，月球宇航員變得沒有角色特徵）。
- **v3** 停止具體示例，寫形狀（`<live-action or anime>, <color>, <light>, <lens>`）、"選擇適合此故事的詞"，以及"把宇航服宇航員、動物和機器計為角色"。對「」文字，說明"放在聽到或看到它的片段的提示詞中"。
- **剩餘失敗**（v3）：一個武士案例把角色寫成"none"，一個咖啡店沒有把店主計為角色，「」對白/招牌文字被丟棄（3 個案例。廚房對白、咖啡店招牌）。全部是警告或可見。
- 修正 2 個校驗錯誤：顏色詞（gray 等）不被視為地點，風格中單獨的"camera"（如 handheld camera）不被視為運動（保留 pan 和 zoom 等運動詞）。
- **在影片上重新比較**（2026-12-01，按使用者指示"Regenerate it"）：相同故事、相同 seed（計劃 3、生成 20261201）、與 A.14 相同設定；讓 v3 寫計劃，建立切點圖像，並用標準編碼器生成連線影片（計劃 31 秒，生成 583 秒，13.167 秒 = 316 幀）。共享為"Live-action, muted greens and grays, soft diffused light, shallow depth of field. A warrior with a fierce face, short black hair, wearing a dark leather armor with gold trim."，沒有地點或動作。**第三個片段變成長滿苔蘚的石拱廢墟，而不是森林中的門**（地點汙染已修復）。
- **然而，豹頭消失了**。角色變成有"fierce face, short black hair"的人類戰士，3 個影片都是人臉。檢視計劃記錄，v3 在兩個戰士案例中都丟掉了豹頭（v1 在 2 箇中保留 1 個，v2 兩個都保留但只複製了示例的"head of a leopard"）。因為角色形狀給的是 `<who> with <face, hair or body>`，4B 寫了人臉和頭髮。**v3 會丟掉使用者指定的角色特徵**。修復方法：讓角色句"從逐字翻譯使用者寫的特徵開始"，並加入不與評估案例重疊的示例（戴狐狸面具的女孩、獨眼海盜等）。校驗無法輕易機械地看出使用者特徵是否保留，因此在介面突出角色句以供確認。
- **修正角色指令**（2026-12-01，按使用者指示"Fix it"）：在測量方法中加入"故事角色（豹頭戰士、女孩、祖母和孫子、黑貓和店主、宇航員、男孩、武士、小機器人）是否保留在共享文字中"，並重新評分已儲存響應。

  | | v1 | v3 | v4 | v5 | **v6（採用）** | v7 |
  |---|---:|---:|---:|---:|---:|---:|
  | 角色特徵丟失 | 1 | 6 | 2 | 16 | **2** | 2 |
  | 共享中的運動詞 | 10 | 0 | 2 | 4 | **1** | 7 |
  | 共享中的地點詞 | 16 | 0 | 2 | 2 | **1** | 3 |
  | 指令示例混入 | — | — | 2 | — | **1** | 0 |

  - v4：角色"從翻譯使用者寫的特徵開始"，並加入示例（戴狐狸面具的女孩、獨眼海盜）。豹頭回來了，但"fox mask"混入 2 個火車站女孩案例。
  - v5：停止示例。4B 把"word for word"理解為"保留中文"，在全部 16 個案例中用中文寫"豹頭戰士"和"少女"。
  - **v6**：明確說"translate into English"，並讓示例人為化，不像真實故事（三眼貓、角巨人）。示例沒有混入，但特徵型別列表中的"a missing eye"混入 1 個武士案例。v7 把列表改為抽象措辭，但共享中的運動詞增至 7 個案例，因此採用 v6。
  - 剩餘失敗是 16 箇中 2 個把宇航員寫成"A宇航員"（中文）。4B 的習慣，被英文校驗捕獲。
  - 應用：如果指令示例或列出的特徵（三眼、角、獨眼、面具）出現在角色文字中但故事中沒有，發出警告（`trait_not_in_story`）。把 4B 寫的"A black cat A shopkeeper"按句號拆成兩個人。如果響應欄位以句子陣列形式返回，連線後讀取。在介面加粗角色欄位並顯示"請確認故事中指定的特徵保留"。
- **在影片上確認**（相同故事、seed、設定）：角色為"A leopard-headed warrior, with a rugged face, dark fur, and a worn leather cloak."。第一個和第二個片段有豹頭戰士在霧濛濛的森林中起身，第三個是石制廢墟拱門的入口（地點也保留）。長度為 13.167 秒 = 316 幀。然而，切點後的頭部不如第一、二片段像豹，盔甲消失（故事沒有盔甲，4B 只寫了斗篷）。切點首圖由圖像模型單獨建立，因此跨切點的外觀一致性取決於該圖像（後續階段問題，§5.1 的"角色和場景圖像"）。

### A.16 2026-12-03 H4：嚮應用加入校驗、回填和能力 API

按使用者指示（"合併到 main 並推進到 H4"）。先把 L0–H3 的 11 個提交合併到 main（本地 main 落後 origin 2 個，因此快進，然後用 `--no-ff` 合併為 `27efe30`。未推送）。H4 為分支 prompt-h4（在 main 之上）。**這是首次改變 H3MacPi 主體**（引擎未變）。

**應用變更**（`native/H3MacPi/Sources/H3MacPi`）：

- `GenerationViewModel+API.swift`：把 `POST /api/generate` 中讀取請求體到表單和 LoRA 設定的部分原樣提取到 `applyVideoGenerateBody`（程式碼內容未變）。`generate` 行為相同（讀取期間拒絕時表單可能部分改變，和以前一樣）。向 `GET /api/status` 加入 `form_revision`。新增三個路由。
- `GenerationViewModel+APIForm.swift`（新檔案）：
  - `GenerateFormSnapshot`：原樣儲存和恢復 `generate` 觸及的表單欄位（提示詞、尺寸、長度和連線、自定義片段、速度、層、文字編碼器、seed、方法、首/尾圖像、參考、續寫、音訊指定、輸入記錄、步數、取樣覆蓋、預設）和 LoRA 列表（包括強度、取樣器、音訊偏移）。恢復順序為先 LoRA（因為 Turbo LoRA 步數跟隨它），最後步數，seed 鎖定在 seed 文字之前。
  - `POST /api/validate`：儲存 → 用與 `generate` 相同的程式碼讀取 → 透過 `generate` 接下來做的檢查（引擎、生成中、鏈式生成項目和數量）和表單校驗（`validationMessage`）→ 恢復。始終 200，帶 `valid`、`problems`、（讀取期間拒絕時）`status` 和 `error`、`normalized`（讀取後的表單）、`memory`（如做估算）和 `form_revision`。僅影片（圖像和 `from_form` 尚未）。
  - `POST /api/draft`：生成中則 409。如果 `expected_form_revision` 與當前版本不同，409 且不改變任何內容。讀取期間拒絕則恢復並 400。接受則保持表單不變並返回 `problems`（警告。不阻止插入）和新的 `form_revision`。不開始生成。
  - `formRevision`：項目儲存的表單和 LoRA 列表 SHA-256 的前 8 位元組。
  - `GET /api/capabilities`：`api_version` 2、版本、主要端點、秒/步/數量範圍、正在使用的影片模型（家族、步數、**是否真有標準編碼器**）、圖像模型（是否為 P-H3-Image），以及每個文字編碼器的 `ready`、`available`、`can`（能否續寫、鏈式生成、自定義片段、音訊指定等）。這回答了 §2.7 中 API 未知的"32B 是否真的存在"。
- `ModelLibrary.swift`：`restoreLoRAs`（恢復 LoRA 列表）。
- 向 `docs/API.md` 和 `docs/API.md` 加入 3 個路由和 `form_revision`。

**輔助應用變更**：`GenerationCoordinator` 在傳送影片前呼叫 `validate`，有問題則不傳送並停止（較早沒有 `validate` 的 H3MacPi 會得到 404 並照常傳送）。`draft`（帶剛剛讀取的 `form_revision`）和 `capabilities`。介面加入"放入 H3MacPi 的表單"（單個提示詞和片段製作計劃都支援。替換當前開啟視窗的表單，不開始生成）。向模擬 H3MacPi 加入 `validate`、`draft` 和 `form_revision`，並加入 3 個測試（50 箇中 44 透過，6 個需要環境變數）。

**真機**（用 `make libh3.a CCV_DIR=…` 和 `package_app.sh`（TMPDIR `~/H3MacPi-models/prompt-h4/tmp`）構建此分支的應用，並直接啟動未替換。開啟測試項目後）：

- `tools/prompt_h4/api_check.py`：全部 22 項檢查透過。對 `validate`，良好請求體、讀取期間拒絕的請求體（步數 99）、表單校驗拒絕的請求體（4B 編碼器的自定義片段）和改變 LoRA 強度的請求體，**表單版本、提示詞和 LoRA 列表均未改變**。對 `draft`，過期版本返回 409，讀取期間拒絕返回 400 且不改變任何內容，接受時表單與請求體匹配、版本改變且未開始生成。`capabilities` 返回正在使用的模型（MiniMax-H3 GGUF）有標準編碼器，以及輕量編碼器不能鏈式生成。
- `POST /api/generate` 迴歸：讀取期間拒絕的請求體照常返回 400；良好請求體返回 202 並在 114 秒內生成一個影片，繫結到項目中的新檔案。
- 輔助應用測試（`LiveH4Tests`）：真機 `capabilities`、`validate`（良好請求體有效，4B 自定義片段被拒絕並帶應用的文字原因）和 `draft`（表單被替換，未開始生成）透過。
- 應用的 `swift test` 也透過（24 個，19 個需要固定材料的跳過）。
- 測試後終止啟動的構建。

**剩餘**：圖像 `validate`/`draft`；`draft` 插入後在應用介面顯示明顯提示（目前表單靜默改變）；job ID 和請求方 ID（H5）。由於應用改變，釋出前需要通常程式（檢查簽名和公證構建、本地化檢查等）。

### A.17 2026-12-03 H5：Job ID 和請求方 ID

按使用者指示（"推進到 H5"）。分支 prompt-h5（在合併了 H4 的 main `84fbdc8` 之上）。改變了應用（引擎除外）和輔助應用。

**應用變更**（`native/H3MacPi/Sources/H3MacPi`）：

- `GenerationViewModel+APIJobs.swift`（新檔案）：
  - `APIJob`：ID（UUID）、請求方 ID、請求雜湊（移除 `client_request_id` 並排序鍵後的 JSON SHA-256 前 16 位元組）、型別、項目、狀態（`accepted`、`running`、`completed`、`failed`、`cancelled`、`interrupted`）、文字、時間、取消請求、接受時的項目檔案列表、結果檔案。
  - `APIJobStore`：在 `Application Support/H3MacPi/api-jobs.json` 保留最近 200 個 job（每次變化原子寫入）。載入時，未完成的變為 `interrupted`（"H3MacPi 在此 job 完成前退出"）。
  - `POST /api/generate`：如果存在 `client_request_id`，查詢相同 ID 的 job。請求雜湊相同則返回該 job 為 200 並帶 `"duplicate": true`，不開始生成。不同則 409。不存在則從請求體移除 ID 並傳給現有 `generate`；僅在 202 時建立並記錄 job，並在響應中加入 `job_id` 和 `state`。接受和記錄在一次主執行緒操作內完成。
  - Job 觀察：`isGenerating`、`isJoiningChain`（新增。鏈式生成連線期間）或 `isUpscalingVideo` 任一為真時 `running`。三者都降為 false 持續 2 秒後結束（多影片生成在下一個影片前會短暫下降）。未開始的 job 等待 60 秒（複製參考圖像期間）。完成時：請求取消則 `cancelled`，有錯誤文字則 `failed`，項目中有新檔案（連線影片用 `joined_clips`）則 `completed`，否則 `failed`。接受下一個 job 時，如果前一個未完成，先關閉它。
  - `GET /api/jobs`（最新在前，`limit`、`?client_request_id=`）和 `GET /api/jobs/{id}`。
  - `POST /api/cancel`：如果存在 `job_id`，僅當它是執行中的 job 時停止。未知 ID 為 404；已完成或其他 job 為 409 且不停止任何內容。沒有 `job_id` 時同以前（在執行中的 job 記錄取消請求）。
- 向 `GET /api/status` 加入 `job_id`。`GET /api/capabilities` 為 `api_version` 3 和 `jobs`。
- `ChainGeneration.swift` 中的 `finishChain` 設定 `isJoiningChain`。
- 向 `docs/API.md` 和 `docs/API.md` 加入 `client_request_id`、`job_id`、2 個路由和按 job 取消。

**輔助應用變更**（`native/PromptStudio`）：

- `JobRecord` 增加 `clientRequestID`（`studio-<UUID>`，建立時決定）、`appJobID`、狀態 `interrupted` 和 `canReconnect`。列表 `upserting`（替換同一 job。不要用延遲通知把已完成 job 回退為 `running`）。
- `GenerationCoordinator`：如果 `capabilities` 的 `api_version` 為 3 或更高，附加 ID 併傳送。如果無回覆（`unknownOutcome`），按 ID 搜尋 job，僅當 H3MacPi 回答"未找到"（404）時才用相同 ID 重發（應用防止重複，因此不會雙重生成）。兩者都未知則 `acceptanceUnknown`。用 `GET /api/jobs/{id}` 跟蹤 job（僅當 `status` 的 `job_id` 相同時使用進度），從 job 的 `result` 取結果檔案，seed 和時間從項目列表取。斷開 1 分鐘則仍為 `running` 時返回。`reconnect`（按 ID 找到已儲存 job 並跟蹤到結束。如果 H3MacPi 未收到，說明並標為 `failed`）。`cancel(jobID:)`。較早的 H3MacPi（2 或更低）同以前（檔案列表差異）。
- 介面：傳送前和 H3MacPi 返回 ID 時儲存 job（即使輔助應用中途終止也保留）。取消指定 job。未完成 job 行顯示"重連"（不重發）。
- 向模擬 H3MacPi 加入 jobs（API 3、丟失回覆、接受前斷開、強制狀態、取消請求體）並加入 8 個測試。真機測試 `LiveH5Tests`（`H3_LIVE_H5=1`）。60 箇中 52 透過，8 個需要環境變數。

**真機**（構建此分支的應用並直接啟動未替換。測試項目。4B 編碼器，672×384）：

- `tools/prompt_h5/job_check.py run`：全部 19 項檢查透過。帶 ID 的生成返回 202 和 `job_id`。相同 ID 和相同請求體（鍵順序反轉）返回同一 job 並帶 `duplicate`，且沒有額外生成。相同 ID 不同請求體返回 409。按 ID 和請求方 ID 都能找到，位於列表頭部。取消未知 ID 返回 404，執行中的 job 繼續。job 隨影片變為 `completed`。取消已完成 job 返回 409。第二個 job 執行時，用第一個 job 的 ID 取消返回 409（第二個未停止），用第二個 job 的 ID 取消使其 `cancelled`。第一個保持 `completed`。
- 重啟：用 `start-for-restart` 執行 5 秒生成，用 `kill -TERM` 殺死應用並重啟；該 job 為 `interrupted`。相同請求方 ID 拒絕不同請求體（409），相同請求體返回 `interrupted` job（無新生成）。沒有生成在執行。
- H4 的 `tools/prompt_h4/api_check.py`（修改為接受 `api_version` 2 或更高）：全部 22 項檢查透過。
- 應用的 `swift test` 也透過（24 個，19 個需要固定材料的跳過）。
- 輔助應用的 `LiveH5Tests`：用輔助應用程式碼傳送 1 秒影片，收到 job ID，55 秒 `completed`，檔案存在。刪除 job ID 並執行 `reconnect`；按請求方 ID 找到同一 job 並得到相同結果。
- 測試後終止啟動的構建。

**剩餘**：H5 表中的依賴（用前一個 job 的結果做下一個）和比較佇列仍待完成。Job 觀察看應用狀態（生成、連線、放大），因此如果 API job 執行時在視窗啟動放大，job 會持續到放大結束。`count` 為 2 或更多的 job，`outputs` 包含所有建立的檔案，`result` 是最後一個。圖像 job 由同一機制記錄，但真機只測試了影片。輔助應用的"重連"介面未手動嘗試。由於應用改變，釋出前需要通常程式（檢查簽名和公證構建、本地化檢查等）。

### A.18 2026-12-03 H6：本地執行的釋出版

按使用者指示（"推進到 H6"）。分支 prompt-h6（在合併了 H5 的 main `49a2c3f` 之上）。

**GPU 互斥**（§9.2 和 §10 的"GPU 預留與釋放"）：

- 用 `flock(2)` 爭用 `~/Library/Application Support/H3MacPi/gpu.lock`。工作程序（`tools/h3_llm_worker.c`）在讀權重前獨佔獲取鎖並持有到退出。無法獲取則不載入退出，輸出 `{"event": "error", "code": "gpu_busy"}`（退出碼 3）。持有期間向檔案寫 `{"holder", "pid", "since"}`（僅用於說明誰持有）。`--gpu-lock PATH|none`。
- H3MacPi（`GPULease.swift`，新檔案）：在生成、片段連線、放大和 RefMod 建立期間共享持有（視窗之間不互相阻塞）。工作程序持有時，影片和圖像生成校驗（`validationMessage`、`imageValidationMessage`）、放大校驗（`upscaleBlockedReason`、`imageUpscaleBlockedReason`）和 RefMod 建立被拒絕，提示"H3 Prompt Studio 的本地 LLM 正在使用 GPU。請先退出 LLM 再開始"（API 中為 409）。文字已加入 ja/en `Localizable.strings`。
- 崩潰時：程序結束時核心釋放鎖（即使 `SIGKILL`）。不設過期（停止但仍持鎖的程序可透過所有者的 pid 識別）。模型匯入和轉換尚未加鎖。
- 向 `docs/API.md` 和 `docs/API.md` 加入"GPU sharing"。

**輔助應用**：

- 設定欄位為空時，工作程序使用應用內的（`Contents/MacOS/h3_llm_worker`）。Shader 原始碼在 `Contents/Resources`（`h3_gpu.m` 只從 .app 內的 Resources 讀取）。
- 把 `gpu_busy` 翻譯為"H3MacPi 正在使用 GPU（生成、放大等）。請等待其完成"。
- 5 分鐘無使用後終止工作程序（設定中 0–60，0 表示不終止）以釋放記憶體。寫入和片段規劃都計數。
- 工作程序崩潰時，該請求失敗，下次請求時重啟（確認了現有機制）。
- 模型管理：預設模型優先選擇 4B。未準備的模型顯示"在 H3MacPi 中準備"（`POST /api/window/show` 的 `text_encoder_setup`）。輔助應用不下載也不代替同意許可證（§9.6）。
- `package_app.sh`（新增）：在同步資料夾外（`H3PS_BUILD_DIR`，預設 `~/H3MacPi-models/prompt-studio-build`）構建工作程序（`make`）和應用（`swift build -c release`），並捆綁到 `H3 Prompt Studio.app`（2 個可執行檔案、shader 原始碼、模板包、LICENSE、THIRD_PARTY_NOTICES）。簽名和公證使用與 H3MacPi 相同的環境變數（先工作程序，hardened runtime，timestamp）。`Packaging/Info.plist`（`io.github.qghs.H3PromptStudio`，0.1.0，macOS 15 或更高）。尚無圖示。
- 測試：`LiveH6Tests`（`H3_LIVE_H6`、`H3_LIVE_H6_FLOW`）。記憶體每 0.5 秒取樣程序的 `phys_footprint`（`proc_pid_rusage`）、swap（`vm.swapusage`）和記憶體壓力（`kern.memorystatus_vm_pressure_level`）。62 箇中 52 透過，10 個需要環境變數。應用的 `swift test` 也透過（24 個，19 個跳過）。

**真機**（M5，24 GB。H3MacPi 為此分支的構建，直接啟動未替換）：

- 兩個工作程序：第一個持有時，第二個得到 `gpu_busy`（"another LLM worker (pid …)"）。殺死第一個後，下一個工作程序正常載入（鎖空閒時不讀取檔案中的殘留內容）。
- `testGPULockBothWaysAndRecovery`（應用內工作程序，2B）：工作程序執行時，H3MacPi 的 `validate` 因 GPU 原因拒絕，`generate` 返回 409，且不開始生成。對正在回答的工作程序 `SIGKILL` 使該請求失敗並提示"the worker exited"，`validate` 立即透過（鎖已釋放）。H3MacPi 生成時，工作程序不載入，提示"H3MacPi is using the GPU"。生成完成後，工作程序重啟並可寫。
- 網路：工作程序不開啟套接字（`lsof -i`）。輔助應用只使用 H3MacPi 的 127.0.0.1 API（等待時無套接字）。兩個可執行檔案只連結系統庫和框架（`otool -L`）。如果權重和模板在本地，不需要網路（未做實際斷網測試）。
- 端到端測量（`testWholeFlowOn24GB`，4B，標準編碼器，5 秒，672×384，20 步，`caffeinate -i`）：3 次執行，無失敗。

  | 執行 | 4B 啟動 | 寫 | 格式校驗 | 工作程序峰值 | 停止 | 生成 |
  |---|---:|---:|---|---:|---:|---:|
  | 1 | 1.9 秒 | 24.5 秒 | 全部透過 | 8.50 GiB | 0.18 秒 | 377 秒 |
  | 2 | 1.6 秒 | 16.7 秒 | 全部透過 | 8.50 GiB | 0.25 秒 | 362 秒 |
  | 3 | 1.6 秒 | 21.2 秒 | 全部透過 | 8.50 GiB | 0.24 秒 | 360 秒 |

  總計 1,163 秒。停止後沒有工作程序（記憶體歸還），H3MacPi 的 `phys_footprint` 在非生成時為 0.4–0.6 GiB，峰值為 5.27 GiB。Swap 從 0.92 GiB 開始，第一次執行期間變為 1.26 GiB，之後保持 1.26–1.27 GiB 未增長。記憶體壓力達到"warning"（2）但未到"critical"（4）。**注意**：`phys_footprint` 不計入從檔案對映的未修改頁，因此 H3MacPi 的峰值很可能不包含大部分模型權重。整機記憶體使用未測量。透過標準（§9.2）將基於此測量決定。
- 簽名和公證：用 `H3C_SIGN_IDENTITY`（Developer ID）和 `H3C_NOTARY_PROFILE=h3c-notary` 構建；Apple 公證為 Accepted，並已完成 stapling。`spctl` 接受為"Notarized Developer ID"。簽名應用內的工作程序在 hardened runtime 下載入 Metal 原始碼並能寫文字。應用在 `~/H3MacPi-models/prompt-studio-release/H3 Prompt Studio.app`，尚未分發（未製作 DMG）。
- 測試後終止啟動的構建。

**第一版標準 LLM：4B**（§11 的 H6 完成標準"按質量和效能決定"）。依據：R1 文字校驗中，4B 使用短指令在 60 箇中透過 55 個；2B 透過 49 個，在 17 個案例中新增未請求對白，有時無法停止重複（A.8）。4B 每案例 16–25 秒，工作程序峰值 8.5 GiB，並在 24 GB 上與生成順序執行無失敗（本附錄）。9B 的自研實現尚未完成。**基於影片的比較 R2–R6 仍待進行**，因此可能據此替換。2B 可選但不是預設。

**剩餘**：輔助應用的介面（無使用時退出、"在 H3MacPi 中準備"、"重連"、選擇應用內工作程序）未手動嘗試。模型匯入和轉換不持有 GPU 鎖。H3MacPi v0.13.1 及更早沒有鎖，因此與它們一起時工作程序可能與生成重疊（輔助應用照常在生成前停止工作程序）。圖像輸入和 9B 仍待完成。Qwen 權重許可證顯示、圖示、DMG 和輔助應用版本管理仍待完成。H3MacPi 變更釋出前需要通常程式（檢查簽名和公證構建、本地化檢查等）。

### A.19 2026-12-03 R2：讀取方（文字編碼器）效應

按使用者指示（"先做 R2 比較"）。分支 prompt-r2（在合併了 H6 的 main `af4fbc2` 之上）。工具為 `tools/prompt_r2/reader_compare.py`，影片和記錄在 `~/H3MacPi-models/prompt-r2/gen/`（並排 `index.html`、盲聽 `listen.html`、對映表 `listen-key.json`）。

**條件**：為固定寫入方，原樣使用 Phase 0 的 Claude Standard（完整官方指南，透過全部檢查）T2VA 10 個案例。v0.13.1（從 main `af4fbc2` 構建的 0.13.1 (47)，MiniMax-H3 GGUF），seed 20261121，`landscape-medium`（672×384），20 步，`quality`，無 LoRA。讀取方為 5 個：`standard`（Qwen3-VL-32B）、`qwen3vl-4b`、`qwen3vl-4b-4layer`、`qwen3vl-2b` 和 `qwen3.5-9b-mlx4`。對帶中文對白的 t03 和 t06，加入把對白改寫為讀音標註後傳給 9B 的條件（§12.4）。BF16 `qwen3.5-9b` 不在本 Mac 上，未比較。編碼器方面，把指向本地 4B/2B/對映鍵（`prompt-l0`）和 9B（`release-0.13.1-te`）的連結收集到一個資料夾，透過 `H3_TEXT_ENCODER_DIR` 傳入（檔案只讀）。生成前，全部 52 個透過 `POST /api/validate`，全部透過。按案例連續生成所有條件（14:30–21:51，無失敗）。確認每個影片的記錄（`draft.textEncoder` 和提示詞）與請求條件一致，全部 52 個。

**結果**（每個影片 5 個等間隔幀。t04 的招牌放大第一幀讀取。影片未完整觀看）：

| 案例 | 請求 | Standard | 4B | 4B（4 層） | 2B | 9B（MLX 4-bit） |
|---|---|---|---|---|---|---|
| t01 | 一個豹頭戰士在森林中站起 | ○ | ○ | ○ | ○ | ○ |
| t02 | 雨夜路口，一個拿紅傘的女人回頭 | ○ | ○ | ○ | ○ | ○ |
| t03 | 祖母端上餃子湯（對白） | ○ | ○ | ○ | ○ | ○（標註版也 ○） |
| t04 | 招牌"咖啡 月光"，店主出現 | ○ "咖啡 月光" | △ "月光"正確，"咖啡"崩壞 | △ 相同（"加"和崩壞字元） | △ "茄啡 月光" | × "加卟 晃片" |
| t05 | 從低角度拍攝在海灘上奔跑的柴犬 | ○ | ○ | ○ | ○ | ○ |
| t06 | 兩個高中生在屋頂（對白，2 個鏡頭） | ○ | ○ | ○ | ○ | ○（標註版也 ○） |
| t07 | 宇航員從窗戶俯視地球 | △ 似乎在窗外 | △ 相同 | △ 相同 | △ 相同 | △ 相同 |
| t08 | 動漫風格，一個女孩騎著腳踏車沿櫻花樹列前行 | ○ | ○ | ○ | ○ | ○ |
| t09 | 三個藍氣球和一個黃氣球 | ○ | ○ | ○ | ○ | ○ |
| t10 | 烹飪節目，廚師翻炒米飯（對白） | ○ | ○ | ○ | ○ | ○ |

- **不隨讀取方變化的內容**：主體、地點、人數、顏色和數量（t09）、視覺風格（t08 的動漫風格）、鏡頭轉換（t06 的 2 個鏡頭）、運動流程。相同 seed 下構圖也相似，差異限於服裝和背景細節。t07 中宇航員出現在窗外對 5 個讀取方都相同，也與 Phase 0 的 Standard（v0.11.0）相同，因此認為是提示詞或 DiT 問題，不是讀取方問題。
- **隨讀取方變化的內容：畫在螢幕上的字元。** 只有 standard 能畫"咖啡 月光"。4B、4B（4 層）和 2B 能畫簡單的"月光"，但弄壞複雜的"咖啡"。9B（MLX 4-bit）也弄壞"月光"。一個案例和一個 seed，但差異明確。這支援在介面顯示：請求招牌和字幕等畫面文字時推薦 standard 讀取方。
- **時間**：不隨讀取方變化（5 秒 354–367 秒，6 秒 496–506 秒，8 秒 667–675 秒，10 秒 941–950 秒）。輕量編碼器不會縮短生成時間（DiT 主導）。Swap 逐漸增加：第 16 個後 1.36 GiB，第 38 個後 1.48 GiB，最後 1.56 GiB（H3MacPi 持續執行 7.5 小時。開始前的值未取）。
- **對白**（2026-12-04，使用者聽音。提供了 `gen/by_case/tNN_readers.mp4`，按案例連續播放讀取方，左上角顯示讀取方名稱。本 Mac 沒有語音識別工具或模型，我未檢查音訊）：
  - 音色隨讀取方變化。
  - 沒有聽不懂的對白。但有些部分沒有意義。
  - 9B（MLX 4-bit）的誤讀在 t03 透過傳入帶讀音標註的對白修復，但 t06 沒有。
  - 2B 在 t06 中誤讀最少。
  - 能正確用法語發音說 t10 的 "Bon appétit!" 的是 4B（4 層）。
  - 與圖像不同，對白隨讀取方變化。但哪個讀取方好因案例而異，一個 seed 無法決定。讀音標註可能減少 9B 誤讀，但不總是足夠。
- **未做**：只有一個 seed。對白判定由一人聽音。不包含圖像（R5）或 BF16 9B。

## 附錄 B. 與原始提案的差異（2026-11-20 版本）

2026-11-20 版本與原始提案（《H3MacPi 整合提示詞增強功能實現方案》，2026-11-17）的差異。在 2026-11-25 版本中，一些內容迴歸接近原始提案，例如獨立應用、結構化 JSON 校驗、7B–14B 級比較和 MLX/llama.cpp 候選（附錄 D）。

| 原始提案 | 本方案 | 理由 |
|---|---|---|
| 用 H3MacPi 自己的設計進行影片增強 | 遵循官方 Context-IR 形狀和指南 | 有官方規範（§2.1） |
| 用 start/action/end 等結構化 JSON 作為內部表示並轉換為自然語言 | 讓它直接寫 H3 讀取的格式。只單獨保留中文摘要 | 少一次轉換步驟，且格式可校驗 |
| 把整體/場景/連續性三層作為字串組合 | 每個片段完整提示詞。設定作為 LLM 輸入 | 拼接會破壞 Context-IR 形狀（§3.7） |
| 建立新的 `storyboard.json` | 向現有 `StoryboardFile` 新增鍵 | 讀寫和 API 已存在（§2.4） |
| 切點連線放到後續版本 | 帶首圖的片段已作為切點連線。準備圖像才是問題 | §2.4 |
| 應用內使用 MLX / llama.cpp / 專用 PE | 在引擎內執行 Qwen3-VL。不使用外部執行時 | 無需額外軟體即可完成。可原樣使用 H3 權重（附錄 C） |
| 透過 schema 校驗和重新生成處理無效 JSON | 應用插入欄位名，讓它只寫內容 | 不會產生畸形輸出。不需要語法機制 |
| 比較 7B–14B 級 | 標準為 32B（H3 的文字編碼器）。小型為 Qwen3-VL-8B | 結構相同，可共享引擎程式碼 |
| 圖像 PE 優先，從一開始同時三種用途 | 按測量、引擎、影片、選項、官方模型、故事、圖像的順序 | 影片有官方規範且收益大。先在 24 GB 上決定採用和可行性 |
| "圖像/影片/項目"切換和"保留"核取方塊 | 不包含 | 由面板和表單決定。保留是始終遵循的規則 |
| 官方提示詞處理需要確認 | 不捆綁；首次使用時獲取固定版本 | 與圖像模型引入相同的方法（§3.10） |

## 附錄 C. 2026-11-21 的方針變更

2026-11-20 版本不改變引擎，並捆綁 llama.cpp 的 `llama-server` 作為子程序，預設使用 Qwen3.5-9B。按使用者指示變更如下。

| 指示 | 本方案的處理 | 備註 |
|---|---|---|
| 不要把文字編碼器停在 50 層；使用全部層 | 向引擎加入全部層、最終 norm、輸出層、KV cache 和取樣器（§3.4） | 全部層是 64，不是 62（§2.5） |
| 把 32B 作為標準，不增加新下載 | 標準為 H3 的文字編碼器權重（§3.2） | **僅在官方模型（BF16）環境中無需下載。** GGUF 環境缺少最後 14 層和輸出層，需要約 4.5 GiB。能否在 24 GB 上執行未測量（§3.3） |
| 9B 是可選項 | 小型為 Qwen3-VL-8B-Instruct（§3.6） | Qwen3.5-9B 結構不同，需要在引擎中單獨實現，因此排除。替換為同結構的 8B |
| 不使用 llama.cpp 等；在應用內完成 | 不加入外部程序或庫（§3.1） | 測量也不使用 Ollama（下面追加指示） |
| 外部 OpenAI 相容 API 可選指定 | 在設定中輸入 URL、模型名和金鑰。預設關閉（§3.6） | 在介面說明提示詞和圖像會傳送到目標 |
| （追加）不使用 Ollama。測試中從應用使用 Claude API。不要在 GitHub 暴露金鑰 | 把 Claude API 作為 Phase 0 寫入方。加入 Claude API 作為外部 API 型別，先構建應用的增強介面（Phase 1），並用 Claude API 測試。金鑰在鑰匙串（§3.6） | Claude API 結果既不顯示 32B 能力，也不顯示 24 GB 上的可行性。那在 Phase 3 測量 |

## 附錄 D. 2026-11-25 的方針變更（獨立應用）

基於使用者提供的《H3 Prompt Studio（暫定名）實現方案》（2026-11-25）。與 2026-11-21 版本（附錄 C）的差異如下。

| 2026-11-21 版本 | 本版本 | 備註 |
|---|---|---|
| H3MacPi 內功能（增強面板、從故事組裝） | 獨立 macOS 輔助應用。透過本地 API 連線應用（§1.2、§7） | 第一版不改變應用介面、項目格式和引擎 |
| 在引擎內執行 H3 的文字編碼器（Qwen3-VL-32B）全部 64 層並作為標準 | **暫緩**（§9.3）。讓 LLM 端點可替換，由評估決定標準 | 保留支援事實（§2.5） |
| 不使用 llama.cpp 等外部執行時 | 把 llama.cpp 和 MLX 作為釋出版工作程序候選。條件是不使用 Python | 與 2026-11-21 的"不使用 llama.cpp 等；在應用內完成"相反。遵循本方案 |
| 小型為 Qwen3-VL-8B | 按評估比較現有 7B–14B 級和 27B 級端點 | 8B 回到一個候選 |
| 外部 API（OpenAI 相容、Claude API）是可選 | MVP 使用外部 OpenAI 相容伺服器。Claude API 是開發和評估寫入方 | 測試中的金鑰處理（§9.4）和不使用 Ollama 不變 |
| 向 `StoryboardFile` 新增鍵並儲存 | 輔助應用專用製作計劃（§6）。不寫應用檔案。僅匯出到分鏡檔案 | |
| 共享提示詞為空，每個片段完整 Context-IR | 由評估在空與簡短自然語言共享文字之間決定（§5.4） | |
| 階段 0–7（prompt-pN） | 階段 H0–H7（prompt-hN）和評估 E1–E7 | 原樣使用 Phase 0 結果（附錄 A.2–A.4） |
| 應用中的 `POST /api/enhance` 等 | 要加入應用的內容：`capabilities`、`validate`、`draft`、任務管理、GPU 預留（§10） | 單獨的 PR 和釋出 |

## 附錄 E. 2026-11-30 的方針變更（v0.13.1 和對映鍵）

基於使用者提供的《H3 Prompt Studio（暫定名）實現方案 —— PK 相容修訂版》。與 2026-11-26 版本（附錄 A.6）的差異如下。

| 2026-11-26 版本 | 本版本 | 備註 |
|---|---|---|
| 基線為 v0.12.2 | 基線為 v0.13.1，最舊支援版本也是 v0.13.1（§2.4、§7） | 確認 v0.12.2 各項在 v0.13.1 中未變 |
| 本地 LLM 的首個候選是與應用共享的 Qwen3.5-9B | 首個評估候選為 Qwen3-VL-4B，最輕候選為 2B，9B（包括 MLX 4-bit）為高質量候選（§9.1、§9.6） | 採用哪個由評估決定（§12.4）。不要先把 4B 定為標準 |
| 自研生成元件為 H6（應用方案 Q5/Q6） | 把驗證 L0–L2 移到 H0 之後立即（§11） | L0–L2 可與 H1 和 H2 並行 |
| 嚮應用加入返回權重位置的 API（`capabilities` 的一部分） | 不需要，因為 v0.13.1 的 `GET /api/text-encoders` 返回位置和清單（§2.7、§10） | 在 `capabilities` 中保留各編碼器約束和 32B 是否存在 |
| 未考慮生成編碼器 | 分別選擇寫文字的 LLM 和生成 `text_encoder`（§1.2 的 9、§6、§7.4、§8） | 輕量編碼器不能用於續寫、鏈式生成、自定義片段或音訊指定（§2.7、§5.2）。不要自動切換 |
| 對白：目標為 9B 時只對白做讀音標註 | 分開保留原對白、讀音和傳送文字。9B 評估讀音標註；Qwen3-VL 系模型先按原字元使用（§7.4） | 用實際音訊確認 |
| 評估為 E1–E7 | 保留 E1–E7，並加入分離寫入方和讀取方的 R1–R6（§12.4） | 把所附方案的 A–F 重新命名為 R1–R6 |
| 不使用 llama.cpp、MLX 執行時或 Ollama | 不變。可使用 MLX 格式權重檔案 | 按 2026-11-26 使用者指示 |
