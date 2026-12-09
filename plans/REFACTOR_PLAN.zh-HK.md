# 重構計劃 — 遷移到 src、分離放大、可切換的設計

[English](REFACTOR_PLAN.md) | 簡體中文 | [繁體中文](REFACTOR_PLAN.zh-HK.md)

2026-11-11 編寫（main e61cc28、v0.8.1 之後不久）。本檔案只是計劃，程式碼尚未改動。
[確認] 是調查倉庫後確認的事項，[估算] 是估算或未確認的預期。

## 1. 結論（先說）

- **可以遷移到 src。** 分為 5 個資料夾（core、io、model、gpu、upscale），公開標頭檔案放在 `include/`。`#include "h3_x.h"` 的寫法透過 `-I` 保持，因此原始碼內容不變，只需 `git mv`。
- **在此之前，先把構建產物從根目錄移出。** 現在根目錄除了 78 個原始碼檔案，還混有約 200 個 `.o`、`.d`、可執行檔案。雜亂的大部分是這些，處理起來比移動原始碼更安全。
- **放大作為“構建時編入的模組”分離。** 不做成執行時載入的外掛（dylib）（§5.3）。引擎分為 `libh3upscale.a`，應用改為 `Upscaler` 協議和登錄檔。
- **可切換的設計，按每個切換軸放置“描述符表”。** 有 6 個軸（§6）。不抽象到 GPU 核心內部。
- **合格條件所有階段共通：“輸出 1 個位元都不變”。** 改變行為的改動不納入本計劃。

## 2. 現狀 [確認]

- **根目錄直下**：C／Objective-C 原始碼 42 個、標頭檔案 36 個、`h3_shaders.metal`，合計約 55,000 行。Markdown 23 個、`Makefile`、構建產物（`.o`、`.d`、`libh3.a`、測試和工具的可執行檔案約 60 個）也在同一位置。
- **大檔案**：`h3_gpu.m` 8,243 行、`h3_shaders.metal` 7,075 行、`h3_dit.c` 5,313 行、`h3.c` 3,544 行。這 4 個佔全部的 44%。
- **放大的引擎側**（`h3_vsr*`、`h3_seedvr2*`、`h3_latent_upscale`，12 個檔案約 9,400 行）：
  - 來自 `h3.c`、`h3.h`、`h3_dit.c`、`h3_host.c`、`h3_plan.c`、`h3_weights.c` 的引用為 0。公開標頭檔案也是分開的（`h3_vsr.h`、`h3_seedvr2.h`、`h3_latent_upscale.h`）。在 C 層已經分開。
  - 剩下的聯絡在 GPU 層：`h3_gpu.m` 中有 VSR 函式 34 個、SeedVR2 函式 27 個（提及 264 行），`h3_gpu.h` 中 41 行，`h3_shaders.metal` 中 108 行。
  - 它們一起放在 `libh3.a` 中（`Makefile` 的 `LIB_C`）。
- **放大的應用側**：
  - `VideoUpscaler` 是持有 9 個 case 的 enum。按 case 的分支在 `VideoUpscale.swift`（1,523 行）中有 48 處，`ModelManagerView.swift` 中 9 處，`GenerationViewModel+API.swift` 中 4 處。
  - 模型準備在 `SwiftVRModelSetup.swift`（714 行）、`SeedVR2ModelSetup.swift`（480 行）、`OpenH3ModelSetup.swift`（588 行）3 個檔案中，形式幾乎相同。
- **切換的現狀**：
  - `getenv("H3_…")` 的名稱有 158 種，散落在原始碼中。
  - HyperFlow、GGUF、Ref2VA 的分支在 `h3.c` 中有 67 行，`h3_dit.c` 中有 42 行。
  - 註冊式有 1 個先例：ccv 的注意力計算（`h3_gpu_ccv_attention.mm`）在啟動時的建構函式中呼叫 `h3_gpu_register_ccv_*`，作為 `libh3.a` 之外的物件被連結。
- **依賴路徑的地方**：
  - `native/H3MacPi/Sources/CH3/include/` 中的 6 個符號連結（如 `../../../../../h3.h`）。
  - `Package.swift` 的 `-L<倉庫根> -lh3` 和 `h3_gpu_ccv_attention.o`。
  - `package_app.sh` 的 `cp "$repo_root/h3_shaders.metal"`。
  - 著色器在 CLI 和測試中按名稱讀取工作目錄的 `h3_shaders.metal`（`h3_gpu.m:401`）。
  - 測試中的 `#include "../h3_gpu.h"` 等 5 處。
  - 檔案中的檔名：`UPSCALE_PLAN.md` 56、`SPEEDUP_ROADMAP.md` 30、`HYPERFLOW_PLAN.md` 21、`TECHNICAL.md` 18、`BUILD.md` 6。
- **與上游的關係**：雖然是 antirez/h3.c 的 fork，但 remote 只有 origin，獨立提交有 524 個。沒有引入上游的運維，所以移動失去的東西很少。

## 3. 目標與不做的事

- **目標**
  - 讓根目錄只保留成為入口的東西（README、LICENSE、Makefile、主要檔案）。
  - 透過資料夾就能看出“哪個檔案屬於哪個部分”。
  - 即使去掉放大，生成引擎也能構建，測試也能透過。
  - 新增新的放大方式、模型系列時，只需觸碰 1 張表和 1 組檔案。
- **不做的事**
  - 計算的重寫、核心的合併、速度的改善（另行作業）。
  - 公開 C API（`h3.h` 等）的名稱和引數變更。
  - 應用的儲存格式、API 值的變更（`VideoUpscaler` 的 rawValue、項目檔案）。
  - 執行時載入的外掛。

## 4. 資料夾方案

```
include/            公開標頭檔案（Swift 讀取的 6 個）: h3.h h3_vsr.h h3_seedvr2.h
                    h3_latent_upscale.h h3_lora_extract.h h3_refmod.h
src/
  core/             h3.c h3_internal.h h3_host.* h3_memory.* h3_plan.* h3_json.h
  io/               h3_safetensors.* h3_gguf.c h3_weights.* h3_quant.*
                    h3_av_reader.* h3_av_writer.* h3_tokenizer.*
  model/            h3_dit.* h3_dit_schedule.* h3_adaln_curve.* h3_attention_cache.c
                    h3_hyperflow.* h3_lora.* h3_lora_extract.c h3_refmod.c
                    h3_text_encoder.* h3_vision_encoder.* h3_multimodal.*
                    h3_video_vae.* h3_video_encoder.* h3_audio_vae.*
  gpu/              h3_metal.* h3_gpu.* h3_gpu_ccv_attention.mm shaders/
  upscale/          h3_vsr*.c h3_vsr_internal.h h3_seedvr2*.c h3_seedvr2_internal.h
                    h3_latent_upscale.c
tools/              在當前 tools/ 上增加 3 個 h3_build_*.c
tests/              原樣保留
build/              .o .d libh3.a 和可執行檔案（不納入 git）
plans/              *_PLAN*.md SPEEDUP_ROADMAP.md website-*.md note-handoff.md
native/H3MacPi/     原樣保留（改名見 §9 的待定事項）
docs/               原樣保留（Pages 的釋出源）
```

- **分成 5 個的理由**：1 個資料夾容納 6~20 個檔案，依賴方向為單向（按 upscale → model → io、gpu → core 的順序使用下層。只有 `h3.c` 是統合整體的角色，使用 model）。
- **不再進一步拆分**：把 `model/` 再拆成 vae、encoder、dit 的方案，因為檔案數太少而不採用。
- **`#include` 不變**：把 `-Iinclude -Isrc/core -Isrc/io …` 加到 `CFLAGS`。禁止跨資料夾 include 的規則，如果需要，在階段 4 之後加入。
- **留在根目錄的檔案**：README、BUILD、GUIDE、API、GGUF、REFMOD、TECHNICAL、THIRD_PARTY_NOTICES（各 2 種語言）。因為站點和釋出說明連結到它們，所以不移動。

## 5. 放大的分離

### 5.1 引擎側

- **分出 `libh3upscale.a`。** 內容是 `src/upscale/` 的全部。讓 `libh3.a`（生成）能在沒有放大的情況下連結。
- **拆開 GPU 層。** 把 `h3_gpu.m` 中 VSR、SeedVR2 的部分（3 處：從 3635 行、從 3858 行、從 7148 行，以及 SeedVR2 的節）移到 `src/upscale/h3_gpu_vsr.m`、`h3_gpu_sv2.m`。
  - 前提：只在 `h3_gpu.m` 內部可見的結構體和輔助函式需要放到 `src/gpu/h3_gpu_internal.h`。需要暴露多少尚未調查 [估算：數十個]。在階段 4 開始時數。
- **拆開著色器。** 在 `src/gpu/shaders/` 中放置 `common.metal`、`dit.metal`、`vae.metal`、`vsr.metal`、`seedvr2.metal` 等，構建時拼接成 1 個 `h3_shaders.metal`。
  - 執行時的讀取（按名稱讀取 1 個檔案，只信任 bundle 的 Resources）不變。
  - 用測試確認拼接結果與當前檔案是相同的核心集合。
- **採用註冊式的範圍**：C 的放大本來透過別的 API（`h3_vsr_*`、`h3_seedvr2_*`）呼叫，所以引擎側不需要登錄檔。需要的是 GPU 啟動時的準備（管線生成），採用與 ccv 相同的 `h3_gpu_register_*` 形式。

### 5.2 應用側

- **建立 `Upscaler` 協議**，把 9 種方式各自做成 1 個型別。它持有：
  - id（與當前 rawValue 相同的字串）、顯示名、說明、是否為試驗性。
  - 可用條件（OS、GPU、模型有無）以及不可用時的理由。
  - 可選的倍率與大小上限、預計時間。
  - 所需模型（釋出源、檔案、雜湊、許可證）和準備介面。
  - 執行（幀輸入 → 輸出、進度、中止）。
- **在登錄檔**（`UpscalerRegistry`）中排列，選擇介面、模型管理、API、選單都遍歷這張表。把 60 多處的 case 分支移到型別內部。
- **共通化模型準備。** 把 3 個 `*ModelSetup.swift` 中相同的部分（下載、校驗、轉換、進度介面）合成 1 個，各方式的差異放在描述符中 [估算：1,800 行 → 900 行左右]。
- **Swift 目標**：從 `H3Engine` 中把 `H3VSR.swift`、`H3SeedVR2.swift`、`H3LatentUpscaler.swift` 分到 `H3Upscale` 目標。應用的放大程式碼集中到 `Sources/H3MacPi/Upscale/`。
- **Real-ESRGAN、MetalFX 和標準**作為不使用引擎的方式列在同一張表中。

### 5.3 不做成執行時外掛的理由

- **簽名與公證**：在 Hardened Runtime 下，沒有同一團隊簽名的 dylib 無法載入。外部人員製作的外掛，除非放寬限制，否則無法執行。
- **安全**：這個應用朝著不執行外部程式碼的方向構建，例如不讀取工作目錄中的著色器。外掛與此背道而馳。
- **內部邊界不穩定**：放大直接使用 GPU 的內部函式和著色器。把它固定為 ABI，會在每次改進速度時成為束縛。
- **需求**：分發只有 1 個 DMG，新增方式的人只有開發者。構建時切換就足夠了。
- **將來的選擇**：如果因為記憶體方面的考慮（在放大期間可靠地釋放生成模型）而想要分離，有改為獨立程序（XPC）的途徑。如果按協議分開，那時的改動只需限於執行部分。

## 6. 可切換的設計

切換的軸、現在的持有方式、提案：

| 軸 | 例子 | 現在 | 提案 |
|---|---|---|---|
| 模型系列 | 普通 H3、HyperFlow（FL2VA／Ref2VA） | `h3.c`、`h3_dit.c` 的分支 109 行 | 描述符 `h3_model_family`（塊數、低秩佈局、可用步數、不可用功能、取樣器）的表 |
| 權重格式 | safetensors、GGUF、int8 ConvRot | 已集中到 `h3_weights.c` | 只需把各格式的讀取器做成函式表（小改動） |
| 計算方式 | int8 快取、常駐、SSD 流式載入 | `h3_plan.c` 和 `h3.c` | 把方式描述符（所需記憶體、是否需要 TensorOps）集中到 `h3_plan` |
| 注意力計算 | MPSGraph、ccv | 註冊式（已完成） | 保持原樣 |
| 取樣器 | 普通、重新加噪（Turbo／DMAD）、HyperFlow | `h3_dit_schedule.c` 與按 LoRA 的自動設定 | 取樣器描述符表 |
| 放大 | 9 種方式 | 應用的 enum | §5.2 |

- **應用向引擎詢問能力。** 現在“HyperFlow 下不能使用 LoRA”等知識同時存在於引擎和應用中。讓描述符可以從 `h3.h` 讀取，應用介面遵循它。
- **把環境變數做成 1 張表。** 在 `src/core/h3_options.c` 中列出名稱、預設值、說明，原始碼用 `h3_option_int("…")` 讀取。新增列出清單的工具，以及查詢檔案中沒有的名稱的測試。158 個當中，實驗殘留而不再使用的在此次刪除。
- **不抽象的地方**：去噪的 1 個步驟內部、核心呼叫、VAE 瓦片。在這裡加入函式指標只會降低可讀性，也沒有切換的需求。
- **大檔案的拆分**（與切換無關，只是拆檔案）：
  - `h3_gpu.m` → 啟動與管線／張量／線性與注意力／卷積／量化／（放大見 §5.1）。
  - `h3_dit.c` → 權重載入／塊執行／流式載入／參考條件化。
  - `h3.c` → 載入與銷燬／生成流程／串聯生成／工具用 API。

## 7. 階段

各階段是 1 個分支，向 main 合併時每次 1 個階段。不要與功能新增混在一起。

| # | 內容 | 變化的部分 | 風險 | 規模 [估算] |
|---|---|---|---|---|
| 0 | 取基線：`make test`、HyperFlow 實權重比對、普通 H3、HyperFlow、放大 3 種方式的輸出雜湊、應用的構建與啟動 | 無（只有記錄工具包） | 無 | 半天 |
| 1 | 將產物輸出到 `build/` | `Makefile`、`.gitignore`、`Package.swift`（`-L`）、`BUILD.md` | 小 | 半天 |
| 2 | 將原始碼移到 `src/`、`include/`（只含 `git mv` 的提交），隨後修正路徑 | `Makefile`、6 個符號連結、`package_app.sh`、測試的 5 處 include、著色器位置 | 中（機械但範圍廣） | 1 天 |
| 3 | 將計劃檔案移到 `plans/`，修正檔案中的檔名 | 僅檔案 | 小 | 半天 |
| 4 | 放大引擎側的分離（§5.1）：拆分 GPU 層和著色器，建立 `libh3upscale.a` | `h3_gpu.m`、`h3_shaders.metal`、`Makefile`、`Package.swift` | 中~大（內部標頭檔案的抽出） | 2~3 天 |
| 5 | 放大應用側（§5.2）：協議、登錄檔、準備共通化 | 僅 Swift | 中（介面與 API 迴歸） | 3~4 天 |
| 6 | 描述符表（§6）：按模型系列 → 取樣器 → 計算方式的順序 | `h3.c`、`h3_dit.c`、`h3_plan.c`、應用的條件分支 | 中 | 3~4 天 |
| 7 | 環境變數表 | 整個引擎（機械） | 小 | 1 天 |
| 8 | 拆分大檔案 | `h3_gpu.m`、`h3_dit.c`、`h3.c` | 小~中 | 2 天 |

- **順序的理由**：1~3 不改變內容，所以先完成。4 放在 5 之前，是因為 Swift 目標的劃分方式跟隨庫的劃分方式。6 以後相互獨立，按需要的順序推進即可。
- **階段 2 的規則**：把只做移動的提交與修正路徑的提交分開。這樣 `git log --follow` 和 `git blame` 就能跨移動追蹤。
- **停止點**：只做 1~3 就達到“根目錄整理乾淨”的目的。4、5 是“放大分離”，6、7 是“可切換的設計”。階段被切分得無論停在哪裡都不會留下中間形態。

### 進展

- **階段 0（2026-11-11）**：基線在 `h3c/refactor-baseline/`。`check_engine.sh`（5 個小型生成、潛空間放大、SwiftVR、SeedVR2 的 1 張圖和影片）、`check_app.sh`（應用的放大 8 種方式和生成 1 條、`/api/upscalers` 的響應）、`compare.py`。
  - 瞭解到的事情：即使程式碼相同，轉成 H.264 後的影片大約每 3 次有 1 次會出現幾個級別的差異（只有連續的部分幀。編碼器抖動）。比對使用潛空間檔案、編碼前的幀、原始輸出，mp4 則看是否在抖動範圍內。
  - 應用無法讀取 `~/Documents` 下的檔案（會停在 macOS 的許可權對話方塊）。檢查的輸入輸出放在 `~/models/refactor-check/`。
- **階段 1（9eb052d）**：產物在 `build/`（`build/libh3.a`、`build/obj/`、`build/bin/`）。`make h3_tests` 等名稱可以照原樣使用。
- **階段 2（7662bf7 是僅移動，1411e82 是路徑修正）**：`make test`、引擎比對、應用比對（放大 8 種方式、生成 1 條）與基線一致。著色器複製到 `build/bin/h3_shaders.metal`（工具在工作目錄中找不到時讀取可執行檔案旁邊）。
- **階段 3**：把計劃檔案和站點維護筆記移到了 `plans/`。
- **階段 4（197f491）**：分為 `libh3.a`（生成）和 `libh3upscale.a`（放大）。
  - 從 `h3_gpu.m` 把約 1,450 行放大的 GPU 程式碼移到 `src/upscale/h3_gpu_vsr.m`、`h3_gpu_sv2.m`。共享的只有 `src/gpu/h3_gpu_internal.h`（GPU 和張量物件、11 個輔助函式）。
  - 核心名透過 `h3_gpu_register_kernels` 在載入時註冊。不連結放大的程式（如 `h3_generate_cli`）不建立放大的管線。
  - 著色器是 `h3_shaders_core.metal`、`h3_shaders_vsr.metal`、`h3_shaders_seedvr2.metal` 3 個。拼接後的 `build/h3_shaders.metal` 與拆分前的檔案 1 個位元組都不差（MD5 一致）。把主體進一步拆成 dit、vae 是階段 8。
  - `libh3.a` 中放大的符號為 0（用 `nm` 確認）。`make test`、引擎和應用比對與基線一致。
  - 瞭解到的事情：`tests/bench_dit.c`、`test_real_dit.c`、`test_semantic_dit.c` 在 main 版本時引數數量不匹配，無法編譯（不在 `make test` 中）。本計劃沒有修復。
- **階段 5**：把應用的放大集中到了 `Sources/H3MacPi/Upscale/`。
  - 方式為 `UpscalerMethod`（`Upscale/Methods/` 中 6 個檔案、9 種方式），下載的模型為 `UpscalerModel`（SwiftVR、SeedVR2、Open-H3 的 `…Kit`）。在 `UpscalerRegistry` 中排列。
  - `VideoUpscaler` 的 enum 作為 API 和記錄使用的名稱保留下來。各方式的 `switch` 變為 0 處，選擇介面、模型管理、`GET /api/upscalers` 都遍歷登錄檔。新方式只需 3 處：“enum 的 case、型別、登錄檔 1 行”。
  - Swift 包裝（`H3VSR.swift`、`H3SeedVR2.swift`、`H3LatentUpscaler.swift`）分到了 `H3Upscale` 目標。
  - **暫緩的事項**：3 個 `*ModelSetup.swift` 的下載與校驗的共通化。因為不重新進行 20GB 級的下載就無法確認，所以沒有著手。
  - **未確認的事項**：對選擇介面和模型管理介面的目視確認（“準備模型…”工作表的開啟/關閉、準備中顯示的更新）。編譯、API 響應、放大 8 種方式和生成的輸出與基線一致。
- **階段 6**：把描述符表放在 `src/model/h3_model_family.c`（公開側為 `h3.h`）。
  - **模型系列**（`h3_model_family`）：步數選項與預設值、可做的事（LoRA、重新加噪、步複用、層精簡、自定義 sigma、音訊偏移、注意力快取、曲線形 AdaLN）、排程表的生成方式。`h3_generate` 中“HyperFlow 下不可用”的判定變成了 `h3_model_family_problem`（文案和順序相同）。`h3_dit.c` 中詢問哪些可用的地方也讀取表。
  - **取樣器**（`h3_sampler`）和**計算方式**（`h3_compute_mode`）也做成了表。
  - 應用丟棄了 HyperFlow 步數的副本（`hyperflowSteps` 等），改為透過 `H3ModelFamily.stepChoices`、`defaultSteps`、`can(_:)`、`ComputeMode.needsTensorOps` 向引擎詢問。
  - **仍按名稱分支的地方**：HyperFlow 本身的說明文字、記憶體參考值、API 拒絕文案（`isHyperFlow` 有 7 處）。因子化線性層和 2 時間步 AdaLN 等塊形狀的差異仍是 `h3_dit.c` 中的 `dit->hyperflow`（這是結構，不是策略）。
  - **權重格式**表（§6 第 2 行）沒有製作。因為它已經集中在 `h3_weights.c` 中，即使做成表，讀取側也不會改變。
- **階段 7**：在 `src/core/h3_options.c` 中，把引擎讀取的 160 個環境變數全部列出，附上領域、取值、說明。
  - 原始碼用 `h3_option("H3_…")` 讀取（內容只是 `getenv`）。`tools/check_options.py`（已加入 `make test`）會讓表中沒有的名稱、未被讀取的行、直接呼叫 `getenv` 的情況報錯。用 `build/bin/h3_options` 檢視列表。
  - **沒有刪除任何變數。** 哪些不需要由使用者判斷，因此沒有著手。
- **階段 8**：拆分了大檔案（內容只是移動）。
  - `h3_gpu.m` → `h3_gpu.m`（裝置、張量、命令）、`h3_gpu_blocks.m`、`h3_gpu_linear.m`、`h3_gpu_attention.m`、`h3_gpu_conv.m`。共享的是 `h3_gpu_private.h`。
  - `h3_dit.c` → `h3_dit.c`（公開 API 與去噪流程）、`h3_dit_setup.c`、`h3_dit_weights.c`、`h3_dit_block.c`。共享的是 `h3_dit_private.h`。變成跨檔案的 40 個輔助函式加上了 `h3_dit_` 字首。
  - `h3.c` → `h3.c`（`h3_generate`）、`h3_params.c`、`h3_references.c`、`h3_conditioning.c`、`h3_plan_generation.c`。共享的是 `h3_private.h`。
  - 著色器主體 → `h3_shaders_core.metal`、`h3_shaders_tensorops.metal`、`h3_shaders_blocks.metal`。拼接結果與拆分前相同（MD5 一致）。
  - 最大的檔案約 2,000 行（拆分前為 8,243 行）。
  - **遺留事項**：`h3_generate` 是 1 個函式，約 1,350 行。拆分函式內部不能只靠移動完成，因此本計劃沒有觸碰。

## 8. 合格條件

- **所有階段**：`make test` 和翻譯鍵檢查透過。階段 0 的雜湊（生成 mp4 的解碼結果、放大的輸出幀）一致。應用能帶簽名構建、啟動並生成 1 條。
- **階段 2**：原始碼內容差異為 0（`git diff -M --stat` 會列出 100% rename。例外是測試的 5 處 include）。
- **階段 4**：只用 `libh3.a` 就能連結 `h3_generate_cli`，且不包含放大的符號（用 `nm` 確認）。拼接後著色器的核心名集合與拆分前相同。
- **階段 5**：對 `VideoUpscaler` 做 switch 的地方為 0。已儲存的項目和 API 的 `upscaler` 值原樣透過。
- **階段 6**：`h3.c`、`h3_dit.c` 中不再殘留按系列名稱的分支（改為讀取描述符）。

## 9. 需要決定的事項與待定

**2026-11-11 的決定**：資料夾按 §4 分為 5 個。計劃檔案移到 `plans/`（接受舊連結失效）。先推進到階段 5。上游（antirez/h3.c）沒有更新，也沒有引入的計劃。`native/H3MacPi` 的名稱不改。

以下是決定之前的問題（作為記錄保留）。

1. **資料夾的劃分方式**：§4 的 5 個是否可以。也有更扁平（只有 `src/` 和 `src/upscale/`）的方案。扁平方案更輕鬆，但 55,000 行會留在 1 個資料夾裡。
2. **計劃檔案的移動**（階段 3）：移到 `plans/` 後，過去的釋出說明和提交中的連結（例：`UPSCALE_PLAN.md`）仍指向舊位置。`blob/main/…` 的連結會失效。是否可以失效，還是留在根目錄。
3. **`native/H3MacPi` 的名稱**：是試作時期的名稱，內容是 H3MacPi。改成 `app/` 更容易理解，但構建快取、操作手冊、釋出步驟都會改變。本計劃採用不觸碰的方案。
4. **做到什麼程度**：只做階段 1~3／做到 5／全部。
5. **時機**：不要與下一個功能的工作重疊。如果有進行中的分支，移動後的合併會很麻煩。

## 10. 風險與未確認事項

- **`h3_gpu.m` 內部需要抽出的量**尚不清楚。如果太多，就只把放大的 GPU 程式碼放到單獨檔案，暫緩分離到 `libh3upscale.a`（在階段 4 內判斷）。
- **著色器的拆分**：尚未調查哪些核心使用公共函式和常量。拆分後順序錯誤會導致無法編譯（屬於立刻能發現的失敗）。
- **關閉 TensorOps 的構建**（相當於 M1~M4）也需要在相同條件下確認。
- **改變 `.o` 的放置位置會改變 ccv 的連結**（`Package.swift` 直接指向 `h3_gpu_ccv_attention.o`）。釋出構建帶 ccv，所以階段 1 必須確認。
- **如果今後有計劃引入上游（antirez/h3.c）**，移動後手工操作會增加。如果有計劃，請在階段 2 之前告知。
- 所有規模估算都是 [估算]。
