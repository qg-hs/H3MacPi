# 下載並匯入 GGUF（量化）模型

[English](GGUF.md) | [簡體中文](GGUF.zh-Hans.md) | [繁體中文](GGUF.zh-HK.md)

從 H3MacPi v0.6.0 起，可以用量化模型（GGUF）替代官方 BF16 checkpoint（僅 FL2VA 就約 134 GiB）。如果選用推薦檔案，下載和儲存的總量可降至約 45 GB，最少約 35 GB。

本文介紹如何下載 GGUF 檔案並將其新增為模型、如何匯入已有的 GGUF 檔案，以及相關的工作原理和注意事項。

- [哪些部分提供 GGUF、哪些不提供](#哪些部分提供-gguf哪些不提供)
- [方式 1：下載嚮導（推薦）](#方式-1下載嚮導推薦)
- [方式 2：匯入已有的 GGUF 檔案](#方式-2匯入已有的-gguf-檔案)
- [匯入之後](#匯入之後)
- [來源與支援的格式](#來源與支援的格式)
- [已檢查的組合](#已檢查的組合)
- [HyperFlow H3 Flash](#hyperflow-h3-flash)
- [ComfyUI int8（ConvRot）DiT](#comfyui-int8convrotdit)
- [刪除模型與磁碟空間](#刪除模型與磁碟空間)
- [工作原理](#工作原理)
- [API](#api)
- [許可](#許可)

## 哪些部分提供 GGUF、哪些不提供

MiniMax H3 模型由若干部分組成。只有權重較大的部分提供 GGUF 版本，其餘部分仍來自官方模型。

| 部分 | 來源 | 典型大小 |
|---|---|---|
| DiT（FL2VA：從文字、首幀和末幀圖像生成） | GGUF | Q8_0 為 21.4 GB，Q4_K 為 11.4 GB |
| DiT（Ref2VA：從參考圖像、影片、音訊生成） | GGUF（可選） | 與 FL2VA 大致相同 |
| 文字編碼器（Qwen3-VL-32B） | GGUF | H3 專用 Q4_K_M 為 18.2 GB，Qwen 的 Q8_0 為 34.8 GB |
| 視覺部分（vision tower、mmproj） | GGUF（文字編碼器檔案已包含時不需要） | F16 為 1.2 GB |
| Tokenizer 與配置 | 官方模型（無 GGUF） | 數十 MB |
| 影片與音訊 VAE | 官方模型，或 unsloth 的 safetensors（無 GGUF） | 官方 11 GB，unsloth 5.9 GB |

Tokenizer 只是幾 MB 的詞表，並不是權重，所以沒有對應的 GGUF。VAE 也沒有以 GGUF 形式釋出，但 unsloth 和 Comfy-Org 將其作為單個 safetensors 檔案提供（影片 VAE 為 FP16，體積減半），H3MacPi 同樣可以讀取。

## 方式 1：下載嚮導（推薦）

1. 使用首次啟動時顯示的“Set Up the MiniMax-H3 Model”嚮導完成設定。模型管理器中的“Download and Add…”也會開啟該向導。
2. 在“What to download”下選擇“GGUF (quantized) and needed parts”。
3. 分別為每個部分選擇來源和檔案。

   | 部分 | 推薦 | 更小 |
   |---|---|---|
   | DiT（FL2VA） | unsloth 的 Q8_0（21.4 GB，已測試） | Q4_K（11.4 GB） |
   | 文字編碼器 | unsloth 的 H3 專用 Q4_K_M（18.2 GB，50 層，含圖像部分） | — |
   | VAE | unsloth 的 VAE（5.9 GB，已測試） | — |

   - 如果最看重文字編碼器的質量，可以改選 Qwen 自己的 Q8_0（34.8 GB，已測試）。匯入時會將其裁剪為實際使用的 50 層（約寫入 27 GB），因此需要額外預留這部分空間；它不含圖像部分，所以匯入時會自動補上 mmproj（F16，1.2 GB）。
   - 如果還要使用參考圖像、影片或音訊生成，請開啟“Include Ref2VA”。
4. 選擇“Location”和“Folder name”。它們會決定匯入後模型資料夾的位置和名稱，下載的檔案在匯入前也儲存在其中（`.downloads`）。即使模型資料夾位於外接磁碟，匯入也只在同一磁碟內克隆，因此不會佔用雙倍空間。
5. 閱讀許可說明，然後點選“Download and Import (… GB)”。下載、匯入和在模型管理器中的註冊都會自動完成。中斷的下載會在下次接著進行。

點選按鈕前，嚮導會顯示下載大小、匯入需要寫入的資料量以及目標磁碟的可用空間；如果空間不足（會預留 2 GB 餘量），按鈕會處於禁用狀態。

### 更改來源

每個部分的來源（Hugging Face 倉庫）都可以更改。

- 列表按鈕會列出已知提供該部分的釋出者。
- 下載箭頭按鈕（或在輸入框中按 Return）會讀取來源中每個檔案的前幾個位元組，根據檔案內容而非檔名列出該部分的檔案，因此釋出者的命名方式無關緊要。讀取結果會被快取，下次讀取可立即完成。
- 列表按鈕 →“Custom…”可接受倉庫名或 Hugging Face URL：倉庫（`https://huggingface.co/owner/name`）、資料夾（`…/tree/main/vae`）、單個檔案（`…/blob/main/xxx.gguf`、`…/resolve/main/xxx.gguf`），可以位於 `main` 或其他分支。自定義位置會保留在該部分的列表中，並可透過“Remove Custom”刪除。
- 應用會按部分分別記住所選的來源。

應用無法使用的檔案仍會列出，並標註“(unsupported: reason)”，但無法選擇；參見[支援的格式](#支援的格式)。

## 方式 2：匯入已有的 GGUF 檔案

如果磁碟上已有 GGUF 檔案，請使用模型管理器的“Import GGUF…”功能。

1. **選擇檔案**：“Add Model Files…”用於新增檔案；“Add from Folder…”用於新增資料夾中的檔案（會向下查詢三層，並跟隨連結的資料夾）。應用會檢查每個檔案，並將其歸類為 DiT、文字編碼器或視覺部分。FL2VA 與 Ref2VA 的 DiT 張量相同，因此檔名包含 `ref2va` 的檔案會按 Ref2VA 處理，你也可以手動切換。“Parts needed”/“Missing parts”會列出其餘部分的獲取位置，並附帶連結和“Download…”按鈕。
2. **核對**：檢視每個部分由哪個檔案提供，以及還缺少什麼。
   - 某個部分有多個檔案時，請選擇要使用的一個。應用會標出指向同一檔案的連結，以及大小和型別相同的檔案。
   - 對於不會使用的檔案，介面會註明原因。
   - “Clone parts from”用於選擇 tokenizer、VAE 和配置的來源：模型管理器中的模型、透過“Register Folder…”選取的資料夾，或透過“Download Shared Parts…”獲取的官方共享部分（約 6–11 GB）。
   - 介面會顯示匯入需要寫入的內容（例如裁剪後的文字編碼器）以及可用空間。
3. **匯入**：在 `~/Library/Application Support/H3MacPi/Imported/` 中建立模型資料夾並註冊。

## 匯入之後

- 模型管理器的資訊按鈕會顯示模型包含的內容（每個部分的格式和大小、AdaLN 形式、層數、快取、匯入記錄），以及模型支援哪些功能。
- 要使用 M5 的快速模式，請在 Advanced Settings 中透過“Build Cache…”構建 int8 快取（約 19 GB）；GGUF 模型同樣可以構建快取。M1–M4 使用 SSD streaming 執行，它會讀取仍處於量化狀態的 GGUF 權重，並在 GPU 上展開，因此讀取量更少。
- 採用曲線形式 AdaLN 的 GGUF DiT 自帶條件近似，無需單獨的 curve 檔案。
- 從 v0.6.1 起，匯入時未包含 Ref2VA 的模型可以之後再新增：模型管理器的“…”→“Add Ref2VA…”會從 Hugging Face 下載 Ref2VA DiT GGUF，也可以使用你已有的檔案。文字編碼器、VAE 和配置會從該模型的 FL2VA 克隆，因此只有 DiT 佔用空間。

## 來源與支援的格式

### 已知來源

| 來源 | 部分 | 備註 |
|---|---|---|
| [unsloth/MiniMax-H3-GGUF](https://huggingface.co/unsloth/MiniMax-H3-GGUF) | DiT（FL2VA、Ref2VA）、H3 專用文字編碼器、VAE | 預設來源；DiT 採用曲線形式 AdaLN |
| [Qwen/Qwen3-VL-32B-Instruct-GGUF](https://huggingface.co/Qwen/Qwen3-VL-32B-Instruct-GGUF) | 文字編碼器（64 層）、mmproj | 官方；匯入時裁剪為 50 層 |
| [Abiray/MiniMax-H3-Pruned-GGUF](https://huggingface.co/Abiray/MiniMax-H3-Pruned-GGUF) | DiT | 曲線形式 AdaLN |
| [Abiray/MiniMax-H3-GGUF](https://huggingface.co/Abiray/MiniMax-H3-GGUF) | DiT、文字編碼器 | DiT 採用稠密 AdaLN |
| [leejet/MiniMax-H3-GGUF](https://huggingface.co/leejet/MiniMax-H3-GGUF) | DiT、文字編碼器 | 曲線形式和稠密形式都有 |
| [molbal/MiniMax-H3-GGUF](https://huggingface.co/molbal/MiniMax-H3-GGUF) | DiT | Q8_CR 和 U16G 不受支援 |
| [realrebelai/MiniMax-H3_GGUFs](https://huggingface.co/realrebelai/MiniMax-H3_GGUFs) | DiT、文字編碼器 | DiT 採用稠密 AdaLN（權重與 Abiray 的相同） |
| [joeygambino/MiniMax-H3-x-Z-Image-GGUF](https://huggingface.co/joeygambino/MiniMax-H3-x-Z-Image-GGUF) | DiT | 與 Z-Image 的合併模型；`curve` 檔案為曲線形式 |
| [nif0/Qwen3-VL-32B-Instruct-MiniMax-H3-GGUF](https://huggingface.co/nif0/Qwen3-VL-32B-Instruct-MiniMax-H3-GGUF) | 文字編碼器（50 層）、mmproj | IQ 型別不受支援 |
| [Comfy-Org/MiniMax-H3](https://huggingface.co/Comfy-Org/MiniMax-H3) | VAE | int8 版本不受支援 |
| [VideoRebirthAI/hyperflow-h3-flash](https://huggingface.co/VideoRebirthAI/hyperflow-h3-flash) | DiT（`fl2va_gguf/`、`ref2va_gguf/`、`fl2va_int8_convrot_comfyui/`、`ref2va_int8_convrot_comfyui/`） | HyperFlow H3 Flash（見下文）；為 ComfyUI 製作的單檔案 int8 版本也可以匯入。拆分式 diffusers 格式的 int8 版本（`fl2va_int8_convrot/`、`ref2va_int8_convrot/`）不受支援 |

這些來源是透過在下載介面讀取檔案頭整理出來的。每個來源都用大約 Q4 的典型檔案測試過，確認能生成一段短影片（見下文“已檢查的組合”）。

### 支援的格式

- **量化**：Q8_0、Q4_0、Q4_1、Q5_0、Q5_1、Q2_K–Q6_K、F16、BF16、F32。unsloth 的“UD-…_XL”等混合型別，只要完全由這些型別組成即可使用。
- **不支援**（會列出原因）：
  - 使用 IQ 型別（IQ4_XS、IQ3_XXS 等）、I8 之類的檔案
  - 拆分的 GGUF 檔案（`-00001-of-00002` 等）
  - safetensors 格式的 DiT 和文字編碼器（只能匯入 GGUF 和 [ComfyUI int8 格式的 DiT](#comfyui-int8convrotdit)）
  - 採用應用無法讀取的數值格式的 VAE（F8、int8 等）
  - 少於 50 層的文字編碼器
- **AdaLN 形式**：DiT GGUF 採用曲線形式 AdaLN（即 ComfyUI 的“pruned”形式，約 24 GiB 的權重由一條小曲線代替）或稠密 AdaLN。兩種都可用；稠密檔案大約大 8 GB。ComfyUI-GGUF 為適配完整量化塊而重塑的張量（`comfy.gguf.orig_shape`）會按原始形狀讀回。
- **文字編碼器**：引擎使用 Qwen3-VL-32B 的前 50 層。64 層的檔案在匯入時會裁剪為這 50 層；H3 專用（50 層）檔案則按原樣使用。

## 已檢查的組合

| 組合 | 檢查內容 |
|---|---|
| DiT unsloth Q8_0 + 文字編碼器 Qwen Q8_0（裁剪為 50 層）+ mmproj F16 | 數值與官方權重比對（誤差在量化誤差範圍內）、生成 |
| DiT unsloth Q4_K + unsloth H3 專用文字編碼器 Q4_K_M + unsloth VAE | 下載、匯入、生成 |
| unsloth 的 VAE（影片 FP16、音訊） | 用官方 VAE 解碼相同的 latent：影片平均 PSNR 51.7 dB，音訊 SNR 72 dB（無法區分） |
| unsloth 的 H3 專用文字編碼器 | 張量名稱和形狀與官方權重一致；語言部分在 Q4_K 下相對誤差 7%，圖像部分逐位一致 |

對於每個已知來源，都使用該來源的 DiT 和文字編碼器（儘量採用相同的量化版本），以相同的提示詞和種子，透過 SSD streaming 生成一段 3 秒的 512×512 影片，並檢查畫面和音訊（語音）（2026 年 10 月 19 日，Apple M5，24 GB）。對於沒有文字編碼器的來源，則搭配 unsloth 的 Q4_K_M；對於只有文字編碼器的來源，則搭配 unsloth 的 Q4_K DiT。

| 來源 | DiT | 文字編碼器 |
|---|---|---|
| unsloth | `minimax_h3_fl2va_pruned-Q4_K`（曲線形式） | `qwen3vl_32b_minimax_h3-Q4_K_M` |
| leejet（pruned） | 與 unsloth 相同的檔案 | 與 unsloth 相同的檔案 |
| leejet | `minimax_h3_fl2va-Q4_K_M`（稠密） | 與 unsloth 相同的檔案 |
| Abiray | `MiniMax-H3-FL2VA-Q4_K_M`（稠密） | `qwen3vl_32b_minimax_h3-Q4_K_M` |
| Abiray（Pruned） | `MiniMax-H3-FL2VA-Pruned-Q4_K_M`（曲線形式） | Abiray 的 `Q4_K_M` |
| realrebelai | `MiniMax-H3-FL2VA-Q4_K_M`（稠密） | `qwen3vl-32B-MiniMax-H3-Q4_K_M` |
| molbal | `minimax_h3_fl2va_pruned_fp8_Q4_0`（曲線形式） | unsloth 的 `Q4_K_M` |
| joeygambino | `MiniMax-H3-fl2va-curve-zs05-Q4_0`（曲線形式） | unsloth 的 `Q4_K_M` |
| Qwen | unsloth 的 `Q4_K` | `Qwen3VL-32B-Instruct-Q4_K_M`（裁剪為 50 層）+ mmproj F16 |
| nif0 | unsloth 的 `Q4_K` | `…-L0-49-Q4_K_M` + mmproj BF16 |

圖像部分（mmproj）僅在使用參考圖像生成時用到，因此這項檢查也覆蓋了它的載入。

純 Q2_K 的 DiT（unsloth 的 `minimax_h3_fl2va_pruned-Q2_K`）生成的影片會出現損壞（人物像融化了一樣、背景呈網格狀、伴有嗡嗡聲）：它的塊矩陣全部是 Q2_K，相對 Q8_0 的誤差為 27.7%（Q3_K 為 15.6%，Q4_K 為 7.4%）。請使用 Q3_K_M 或更高的量化；H3MacPi 會對這類檔案顯示警告。Q2_K 文字編碼器可以正常使用，但“UD-Q2_K_XL”等混合型別尚未測試。

## HyperFlow H3 Flash

[HyperFlow H3 Flash](https://huggingface.co/VideoRebirthAI/hyperflow-h3-flash)（Video Rebirth）是 MiniMax H3 的衍生模型，其 DiT 經過蒸餾和壓縮，以支援少步生成：FL2VA 有 13.7B 引數（47 個 block，其中 18 個使用低秩分解的 linear），Ref2VA 有 13.9B 引數（49 個 block）。文字編碼器和 VAE 沿用 MiniMax H3 自帶的版本。H3MacPi 支援其 GGUF 檔案（`fl2va_gguf/`、`ref2va_gguf/`）；為 ComfyUI 製作的 int8 檔案也[可以匯入](#int8-檔案comfyui-safetensors)（已用 FL2VA 和 Ref2VA 檢查）。

- **匯入**：與其他 DiT 一樣，既可以透過嚮導匯入，也可以從已有的 GGUF 檔案匯入。共享部分和文字編碼器會從已匯入的 MiniMax-H3 模型克隆（DiT 本身在 Q4_K_M 下約 9 GB）。FL2VA 和 Ref2VA 都必須使用 HyperFlow（混用會導致匯入中止）。
- **生成**：僅支援 4、6 或 8 步（預設 6 步），使用模型自帶的 sigma schedule 和 Euler，不使用 CFG。速度預設、denoiser 重用、層數、附加模型（LoRA）、re-noise 和 Open-H3 再生成都不適用（高階設定中會隱藏這些選項；API 會返回 `400` 並說明原因）。切換到常規 MiniMax-H3 模型後，這些功能會恢復。
- **計算模式**：不支援 int8 快取。選擇“int8 cache”時，在至少 24 GB 記憶體的 M5 上會以常駐（int8）方式執行；其他情況則使用 SSD streaming。
- **記錄**：影片的記錄檔案（`.json`）包含 `modelFamily: "hyperflow"`，其 XMP `AISystemUsed` 為“HyperFlow H3 Flash (MiniMax H3 derivative)”。

在 M5（24 GB）上按 672x384、5 秒、6 步測得（2026-11-09）：

| 模式 | 每步 | 整個執行 | 峰值記憶體 |
|---|---|---|---|
| HyperFlow，常駐（int8） | 約 30 秒 | 256 秒（應用內 309 秒） | 16.5 GiB |
| HyperFlow，SSD streaming | 約 39 秒（每步讀取 7.8 GiB） | 303 秒 | 8.5 GiB |
| 常規 H3 GGUF（Q4_K_M），int8 快取 | 約 44 秒 | 327 秒 | 15.7 GiB |
| 常規 H3 GGUF（Q4_K_M），SSD streaming | 約 52 秒（10.1 GiB） | 378 秒 | 8.9 GiB |

與參考實現（CUDA 上的 ComfyUI）逐塊對比，最終輸出與參考實現的差異在常駐（int8）下為 3-8%，在 SSD streaming（BF16）下為 2-5%。

畫質（實驗性支援）：用同樣的三個提示詞和種子，與 Turbo LoRA（4 步）、DMAD 和常規 20 步執行進行對比（M5，672x384，5 秒，2026-11-09）。HyperFlow 在 6 步和 8 步下與 4 步的 Turbo 相當，對提示詞的遵循程度略好（CLIPScore），幀間閃爍約為其一半。6 步時，細密的毛髮可能比 Turbo 略柔和。耗時與 4 步的 Turbo 大致相同，6 步約為其 1.2 倍，8 步約為其 1.45 倍。

| 配置（3 個提示詞的平均值） | 時間 | MUSIQ | CLIPScore | Flicker |
|---|---|---|---|---|
| 常規，20 步 | 645 s | 64.6 | 0.914 | 0.82 |
| Turbo LoRA，4 步 | 182 s | 68.1 | 0.858 | 1.97 |
| DMAD LoRA，4 步 | 182 s | 64.3 | 0.831 | 1.40 |
| HyperFlow，4 步 | 170 s | 65.9 | 0.866 | 0.96 |
| HyperFlow，6 步 | 216 s | 67.5 | 0.877 | 1.13 |
| HyperFlow，8 步 | 264 s | 68.7 | 0.853 | 1.22 |

MUSIQ 用於估計畫質（越高越好）；flicker 是相鄰幀之間的平均亮度變化。不同提示詞之間的差異大於不同配置之間的差異，因此這些資料只能作為粗略參考。

Ref2VA（Q4_K_M，9.22 GB）也經過了檢查：它可以基於參考圖像、參考影片，以及參考圖像加參考音訊生成（2026-11-10，24 GB 的 M5，672x384，5 秒，每種參考型別各一個片段）。

| 參考 | 常規模型，20 步 | HyperFlow，6 步 | HyperFlow 峰值記憶體 |
|---|---|---|---|
| 一張圖像 | 638 秒 | 225 秒（4 步 184 秒，8 步 280 秒） | 17-18 GiB |
| 一張圖像 + 音訊 | 698 秒 | 249 秒 | 17 GiB |
| 一段影片 | 2,285 秒 | 1,180 秒 | 19 GiB |

肉眼看上去，兩個模型都保留了參考中的人物，也都跟上了參考聲音的音高。HyperFlow 的 Ref2VA 聲音比常規模型大約響 5 dB；聽完全部片段後，帶參考音訊的那段裡，人聲略有失真（勉強可以接受）。使用參考影片時，兩個模型生成的語速都偏快，但還不至於影響使用。Ref2VA 在三種參考型別下也都能使用 SSD streaming（在 M5 上測得，計算模式設為 SSD streaming，6 步）：一張圖像 305 秒，一張圖像加音訊 324 秒，一段影片 1,426 秒（為常駐模式的 1.2-1.35 倍），峰值記憶體為 6.8-9.3 GiB。常駐（int8）與 SSD streaming（BF16）的計算精度不同，因此相同種子下背景細節會發生變化，但人物和構圖保持不變。在 M5 上模擬 M1-M4（關閉 TensorOps 和較新的 GPU 特性）時，三種型別也都能執行，峰值記憶體為 10-11 GiB；去噪耗時與 M5 大致相同，VAE 解碼耗時約為其三倍（帶圖像參考時共 425 秒；這些是 M5 GPU 的耗時，並非真實 M1-M4 的）。實際的 M1-M4 Mac 尚未測試。

### int8 檔案（ComfyUI safetensors）

來源倉庫中 `fl2va_int8_convrot_comfyui/`（16.0 GB）和 `ref2va_int8_convrot_comfyui/`（16.4 GB）目錄下的單檔案版本也可以匯入。它的 120 個普通 linear 採用帶 ConvRot 的 int8；低秩分解的 linear 保持 BF16。讀取方式與任何 [ComfyUI int8 DiT](#comfyui-int8convrotdit) 相同：載入檔案時恢復普通權重，生成時走與 GGUF 相同的路徑（4、6 或 8 步、模型自帶的 sigmas、低秩運算）。這並不是 ComfyUI 的旋轉 int8 運算，因此無法獲得 ComfyUI 那樣的速度優勢。GGUF 仍是標準選擇；int8 檔案只是一種替代方案。

在 M5（24 GB）上，與 Q4_K_M GGUF 在相同條件下測得（672×384，5 秒，6 步，seed 42，2026-11-11；“setup”指從開始生成到開始去噪的時間）：

| 模型，計算模式 | 準備 | 去噪 | 總計 | 峰值記憶體 |
|---|---|---|---|---|
| int8 檔案，常駐（int8） | 16 秒 | 158-162 秒 | 230-235 秒 | 15-16 GiB |
| GGUF Q4_K_M，常駐（int8） | 13 秒 | 173-184 秒 | 243-254 秒 | 18 GiB |
| int8 檔案，SSD streaming | 9 秒 | 248 秒 | 314 秒 | 6.9 GiB |
| GGUF Q4_K_M，SSD streaming | 9 秒 | 218 秒 | 285 秒 | 6.7 GiB |

- 在常駐模式下，int8 檔案的耗時短 10-20 秒，峰值記憶體佔用低 2-3 GiB（在 GGUF 執行之後再次測量時為 233 秒）。低秩 linear 在 GGUF 中補齊到 256 的倍數，在 int8 檔案中補齊到 64 的倍數，因此矩陣更小（block 1 的 FC1：1792 對 1664）——這是我們對這一差異的理解。使用 SSD streaming 時，int8 檔案每步讀取的資料更多（約 16 GB 對約 8 GB），耗時多 29 秒。每種各執行了一兩次。
- 相同種子下，int8 檔案和 Q4_K_M 生成的畫面細節不同（PSNR 19-23 dB）：人物型別與構圖相同，兩者都沒有出現損壞。目前尚未判斷哪個更好。
- 權重：所有未量化的張量都與 GGUF 的對應張量相同，int8 矩陣的差異在 2-8% 以內，低秩乘積的差異在 2.5-14% 以內（GGUF 的 up 和 down 都是 Q4_K，因此乘積的差異比單個矩陣更大；在 6 個 FL2VA 層和 15 個 Ref2VA 層上測得）。SSD streaming 會把 FL2VA 最後一個 block 的 int8 FC1 分兩半讀取；單元測試確認，分別恢復兩半與先恢復整體再拆分得到的位元完全相同。
- 與 ComfyUI 的參考 dump 相比，int8 檔案的差異更大（最後一個 block 為 20%，Q4_K_M 為 5%）。該 dump 是用 Q4_K_M 權重生成的，因此這並不意味著 int8 檔案精度更低。兩者與 BF16 輸出的接近程度尚未在 H3MacPi 中測量。
- FL2VA 只檢查了文生影片，音訊尚未經過試聽檢查。

Ref2VA 的 int8 檔案（`ref2va_int8_convrot_comfyui/`，16.4 GB，49 個 block）在相同條件下進行了檢查（2026 年 11 月 11 日，24 GB 的 M5；參考素材和提示詞與 GGUF Ref2VA 檢查相同）：

| 參考，計算模式 | int8 檔案，總計 | 其中去噪 | 峰值記憶體 | GGUF Q4_K_M 總計，峰值 |
|---|---|---|---|---|
| 圖像，常駐（int8） | 230 秒 | 156 秒 | 16 GiB | 234 秒，17 GiB（同日）；225 秒，18 GiB（前一天） |
| 圖像 + 音訊，常駐（int8） | 244 秒 | 172 秒 | 17 GiB | 249 秒，17 GiB（前一天） |
| 影片，常駐（int8） | 1,187 秒 | 449 秒 | 18 GiB | 1,180 秒，19 GiB（前一天） |
| 圖像，SSD streaming | 305 秒 | 241 秒 | 7.0 GiB | 305 秒，6.8 GiB（前一天） |

- 四種情況均未出現生成錯誤，與 GGUF 一樣保留了參考中的人物（面部、頭髮、項鍊）。全尺寸幀中未發現損壞。使用參考聲音時，音高中位數為 177.8 Hz（參考 172 Hz，GGUF 181.8 Hz），說明音高跟上了參考。
- 耗時和記憶體佔用與 GGUF 大致相同。int8 檔案在 FL2VA 中表現出的優勢（10-20 秒）在 Ref2VA 中並不明顯（同日圖像執行僅相差 4 秒，各執行一次）。
- 相同種子下，畫面細節與 GGUF 不同（PSNR 15-19 dB：衣服和背景有變化，人物相同）。目前尚未判斷哪個更好。
- 使用影片參考時，int8 檔案的聲音比 GGUF 大約響 6 dB（平均 -17.6 dB 對 -23.1 dB）。其餘三種情況的差異在 1 dB 以內。音訊尚未經過試聽檢查。
- 權重對比與 FL2VA 相同（未量化張量一致，int8 矩陣差異在 8.1% 以內）。
- 4 步和 8 步（在 M5 上以常駐模式執行；兩個 FL2VA 文字提示詞和 Ref2VA 圖像參考，各執行一次）也未出現生成錯誤，而且沒有發現可見損壞。它們比 GGUF 多花 5-12 秒（其中一次多 51 秒），峰值記憶體為 15-17 GiB。int8 檔案在 4、6、8 步下的幀間閃爍數值更高（1.8-2.4，4 步時為 1.0-1.4）；不過畫面本身不同，因此不能歸因於格式。

模擬 M1-M4（關閉 M5 的 TensorOps 和較新的 GPU 特性，使用 SSD streaming）時，int8 檔案的四種情況也都沒有出現生成錯誤：FL2VA 文生影片，以及 Ref2VA 使用圖像、圖像加音訊和影片參考。總耗時分別為 417 秒、426 秒、448 秒和 1,395 秒，峰值記憶體為 10-11 GiB，與相同模擬條件下的 GGUF 大致相同（這些是 M5 GPU 的耗時，並非真實 M1-M4 的）。全尺寸幀中未見損壞，音高也跟上了參考。尚未在真實的 M1-M4 上檢查。

## ComfyUI int8（ConvRot）DiT

面向 ComfyUI 分發的 int8 量化 DiT 同樣可以匯入：單個 `.safetensors` 檔案，為每個 linear 層儲存一個 int8 權重（`…weight`）、每行的 scale（`…weight_scale`）以及描述格式的 JSON（`…comfy_quant`）。帶“ConvRot”的檔案也可讀取——這類檔案會在量化前用 Hadamard 矩陣按每 256 列一組旋轉權重的列。這是匯入功能唯一接受的 safetensors 佈局，而且僅適用於 DiT。

- **匯入**：步驟與 GGUF 相同。可透過“Add Model Files…”或“Add from Folder…”選擇檔案，也可以把嚮導的來源指向該倉庫。格式會顯示為“INT8 ConvRot”（無旋轉時為“INT8”）。文字編碼器、VAE 和配置來自其他檔案或基礎模型，這一點和 GGUF 一樣。
- **FL2VA 和 Ref2VA 共用一個檔案**：如果後設資料（`merge_strategy`）同時標明 FL2VA 和 Ref2VA，該合併檔案會分別作為兩個 transformer 放置（在同一磁碟上克隆，因此不佔用額外空間）。如果單獨為 Ref2VA 選擇了檔案，則以該檔案為準。
- **讀取方式**：載入時，引擎會對 int8 值進行反旋轉，並將每一行乘以其 scale，恢復為普通權重。此後完全按普通 MiniMax H3 的方式計算：int8 快取（M5）和 SSD streaming 都已檢查；附加模型（LoRA）和速度設定走相同的程式碼路徑，但尚未用這種格式嘗試。SSD streaming 按原樣讀取 int8 值，並在 GPU 上恢復，因此每步讀取量只有 BF16 的一半（約 19 GB）。
- **步數不會自動改變。** 對於合併了少步蒸餾的模型，請在 Advanced Settings 中設定其製作時所用的步數。

**已檢查**（M5，24 GB，672×384，5 秒）：[OliviaRossi/Minimax-H3-Hybrid-DMAD-PDMD](https://huggingface.co/OliviaRossi/Minimax-H3-Hybrid-DMAD-PDMD) 的 int8 檔案（`Minimax-H3-Hybrid-DMAD-PDMD_int8.safetensors`，20.3 GB，revision `474da26c`）——這是一個融合了 FL2VA 和 Ref2VA 的 AdaLN，並把 DMAD（8 步）和 PDMD LoRA 摺疊進權重的合併模型。生成時未使用額外 LoRA，採用 6 步、Euler 和 audio shift 3。

| 計算模式 | 文生影片 | 參考圖像（Ref2VA） | 峰值記憶體 |
|---|---|---|---|
| int8 快取（M5） | 251 秒 | 261 秒 | 4.5-6.1 GiB |
| SSD streaming | 400 秒 | 418 秒 | 6.7 GiB |

- 解碼：引擎結果與單獨編寫的 numpy 計算一致（四個矩陣均無差異），SSD streaming 使用的 GPU 解碼與 CPU 解碼逐位一致（單元測試）。全部 208 個矩陣與 FL2VA Q4_K 權重的差異在 7-8.4% 以內（如果旋轉錯誤，差異會約為 140%）。
- 在一個暗色 Ref2VA 場景中，用兩個種子將合併模型與 20 步的普通模型以及堆疊 DMAD 和 PDMD LoRA 的 6 步普通模型進行了比較。合併模型渲染的面部更亮、光照更均勻，最接近參考圖像中的人物；但它對提示詞“dim room lit only by a small lamp”的遵循程度也最差（背景會向參考照片中的房間漂移）。差異的成因尚未查明。用該合併模型生成的片段音訊經過試聽，沒有問題。
- SSD streaming 也在 M1-M4 模擬中執行過（關閉 M5 的 TensorOps 和較新的 GPU 特性）：文生影片 527 秒，參考圖像 543 秒，峰值記憶體 10.8 GiB。去噪耗時與 M5 大致相同，VAE 解碼耗時約為其三倍。人物和構圖與 M5 在相同種子下的結果一致（PSNR 35 dB 和 29 dB），GPU 解碼測試在模擬中也透過了。這些是 M5 GPU 的耗時，並非真實機器的耗時；真實的 M1-M4 Mac 尚未檢查。
- 限制：W6A8 等其他量化格式和 safetensors 文字編碼器不受支援。HyperFlow H3 Flash 的 int8 檔案見[上一節](#int8-檔案comfyui-safetensors)。ConvRot 的分組大小必須是 4 的冪（SSD streaming 最高支援 256）。尚未在高解析度（1344×768）或 8 步下檢查。

## 刪除模型與磁碟空間

GGUF 匯入會在同一磁碟上以 APFS 克隆的方式放置檔案，因此匯入幾乎不佔空間；也正因如此，模型之間以及模型與下載的原始檔案之間可以共享資料。

模型管理器的“…”→“Delete…”：

- 即使只是取消註冊，模型的生成快取（int8 快取等）也會立即刪除（之後可以重建）。
- 勾選“Also delete the model files”並再次確認後，模型資料夾會被移到廢紙簍。清空廢紙簍能釋放多少空間，會根據 APFS 的克隆跟蹤來計算；與其他模型或原始檔案共享的資料仍會保留，因為它們仍在使用。
- 刪除最後一個模型時，還會一併刪除已下載的共享部分和 GGUF 檔案，以及沒有模型使用的快取。

## 工作原理

- **下載**：直接從 Hugging Face 下載，支援按檔案斷點續傳。來源列表透過 HTTP range 請求讀取每個檔案的頭部（GGUF 的鍵/值和張量表，safetensors 檔案的 JSON），並呼叫引擎自身的檢查功能為檔案分類。
- **匯入**：使用 DiT、文字編碼器和視覺部分的 GGUF，再加上基礎模型的 tokenizer、VAE 和配置，構建一個佈局與官方模型相同的模型資料夾（`FL2VA/`，如有 Ref2VA 則還有 `Ref2VA/`），並將文字編碼器裁剪為實際使用的 50 層。匯入記錄儲存在 `h3c-import.json` 中。
- **生成**：量化後的 GGUF 權重會在使用時於 GPU（Metal）上展開為 BF16，再用現有的矩陣 kernel 計算；矩陣不會以量化形式直接相乘。SSD streaming 則按量化形式讀取，因此讀取量更少。ComfyUI int8 DiT 會在載入時恢復為普通權重，這一步在 CPU 上完成（SSD streaming 時為 GPU）。

引擎側的細節參見[技術參考中的曲線形式 AdaLN](TECHNICAL.md#curve-form-adaln-experimental-h3_adaln_curve) 以及 `h3_gguf.c`、`h3_quant.c`、`h3_shaders.metal`。

## API

應用的 JSON API（`127.0.0.1:8420`）提供同樣的功能；每個請求都需要 API token（見 [API](API.md#api)）。

| 端點 | 作用 |
|---|---|
| `GET /api/models/import/downloads?kind=dit&repo=…` | 獲取某個部分的下載選項（`dit`、`ref2va`、`textEncoder`、`vision`、`shared`）；`repo` 可接受名稱或 URL。如果請求由其他站點的網頁發出，則返回 `403`（外部 `Origin`，或 `Sec-Fetch-Site: cross-site` / `same-site`）；指令碼和 `curl` 不受影響 |
| `POST /api/models/import` | 匯入 GGUF 檔案（以及 ComfyUI int8 格式的 DiT）：`files` 或 `folder`、`base_model` 或 `base_path`、`name`、`dry_run` |
| `GET /api/models/detail?id=…` | 模型包含的內容（詳情介面），以及模型的 `family`（`h3` 或 `hyperflow`）和所需 `steps` |
| `POST /api/models/remove` | 取消註冊（快取會被刪除）；`delete_files` 還會把檔案移到廢紙簍，僅適用於直接位於 `Imported/` 下的資料夾、預設下載資料夾，或在應用內註冊過的資料夾（模型管理、嚮導、匯入）；其他資料夾（僅透過 `POST /api/models/add` 註冊的，或在應用開始記錄註冊方式之前註冊的）會保留，並列入 `refused`，可在模型管理視窗中刪除；`dry_run` 只計算 |
| `POST /api/models/add` | 將資料夾註冊為模型 |
| `POST /api/models/add_ref2va` | 為沒有 Ref2VA 的模型新增 Ref2VA：GGUF 模型用 `file` 指定 Ref2VA DiT 檔案，`dry_run` 只生成計劃（官方模型只能生成計劃） |

## 許可

- MiniMax H3 模型（官方模型以及 unsloth 等提供的 GGUF 轉換版本）依照 [MiniMax H3 Community License Agreement](https://huggingface.co/MiniMaxAI/MiniMax-H3/blob/main/LICENSE) 釋出。
- HyperFlow H3 Flash（Video Rebirth）作為 MiniMax H3 的 Model Derivative，在同一 MiniMax H3 Community License Agreement 下分發。它並非 MiniMax 的官方產品。
- 基於 MiniMax H3 權重製作的合併模型和量化轉換版本（包括 ComfyUI int8 格式的）同樣是 MiniMax H3 的 Model Derivatives。請檢視其來源宣告的許可，以及合並進來的任何內容（如 LoRA）所適用的許可。
- Qwen 的文字和圖像部分（Qwen3-VL-32B-Instruct）依照 [Apache License 2.0](https://huggingface.co/Qwen/Qwen3-VL-32B-Instruct-GGUF) 釋出。
- 也請檢視每個來源自身的許可。下載和使用前請閱讀每份許可，並遵守其條款。
