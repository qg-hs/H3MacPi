# H3MacPi 網站：事實與出處

[English](website-facts.en.md) | 簡體中文 | [繁體中文](website-facts.zh-HK.md)

GitHub Pages 網站（`docs/`）所依賴的數值與介面名稱，以及各自的出處。
新版本一旦改動其中任何一項，請先更新本檔案，再更新頁面（參見
`website-maintenance.md`）。

- 確認日期：2026-10-14
- 介紹的版本：**v0.5.0**（最新發行版；釋出於 2026-10-16）。
  v0.5.0 新增了連線生成（長度選單：單次生成 1-15 秒、連線 15 秒、
  20/30/45/60/90 秒、自定義 1-90 秒；高階設定中的“連線生成的單段長度”
  約 7 秒（175 幀，預設）／約 5 秒（124）；22 幀重疊；連線後的影片以
  “連線後的影片（n 段、x 秒）”列出，片段位於 chains/<name>/）、
  繼續此影片、配合音訊（口型同步）、整批進度（共 n 段中的第 k 段、
  整體剩餘/預計完成），以及 LoRA 資料夾（Application Support/H3MacPi/LoRA）。
  網站已在指南中記錄這些內容：#lipsync（配合音訊…；從第幾秒開始；音訊短於
  影片 → 靜音，起點超過結尾 → 報錯；建議中及以上）、#continue（繼續 /
  更多 → 繼續此影片 / 連線並匯出 /
  連線至此並匯出；文字模式、相同尺寸、種子不固定、約 +20%：
  364 對 446 秒）、#chain；設定 #chain；首頁功能 6 項。耗時：在 24 GB 的 M5 上，
  橫版中等尺寸每輸出一秒約 105 秒（README）。更早的：
  v0.4.6（2026-10-14）為 DMAD 等少步 LoRA 增加了 re-noise 步進規則，並在
  模型管理器中為每個 LoRA 提供步進規則（自動 / Euler /
  re-noise（LCM 方式））和音訊偏移；自動僅遵循檔案後設資料。
  它還會在後臺讀取 LoRA 頭資訊（macOS 請求“文稿”資料夾訪問許可權時不會卡住）。
  v0.4.7 把這兩個控制元件移到單獨一行（0.4.6 會把該行的選單擠到表單邊緣）；
  生成部分不變。其他畫面未變，因此標註“v0.4.4 的實際畫面”的說明仍然成立。
- 標籤提交：v0.5.0 `920203c`（v0.4.7 `3b5a145`，v0.4.6 `5b91b98`）
- 倉庫：為使用站點 URL `https://qg-hs.github.io/H3MacPi/`，已從
  `H3MacPi` 更名為 `H3MacPi`（2026-10-10 決定）；站點連結到
  `github.com/qg-hs/H3MacPi`。舊 URL 由 GitHub 重定向。
- 確認時的 `main`：v0.5.0 標籤加上僅與站點相關的提交；未描述任何僅存在於
  main 的內容。

## 語言

日語位於 `/H3MacPi/`（主語言，x-default），英語位於 `/H3MacPi/en/`
（2026-10-11 新增）。英語介面名稱取自 v0.4.4 的
`en.lproj/Localizable.strings`（例如 Export Video…、Fast (int8 cache)、
Advanced Settings、Model Manager、Check Size…）。英語頁面使用
英語介面截圖（`app-window-en.jpg`、`app-composer-en.jpg`）：從 DMG 啟動
v0.4.4 應用並加上 `-AppleLanguages (en)`，重新生成同一個臨時項目和示例 3
（種子 7，相同設定；本次執行 5:58），於 2026-10-11 拍攝，當時 macOS 處於
淺色外觀（日語截圖是深色）。英語下計數標籤顯示為“×1”。`og-image-en.jpg`
是英語分享圖。

## 分發

| 項目 | 值 | 出處 |
|---|---|---|
| DMG | `H3MacPi-0.5.0.dmg`，19,144,266 位元組（約 19.1 MB），sha256 c6d30216…3b022e7cad | 本地構建，已上傳至 v0.5.0 |
| 直接 URL | https://github.com/qg-hs/H3MacPi/releases/download/v0.5.0/H3MacPi-0.5.0.dmg | 同上 |
| 站點連結目標 | https://github.com/qg-hs/H3MacPi/releases/latest（按鈕上不使用特定版本的連結） | |
| 簽名 | Developer ID，已公證並附加公證票據；`spctl` 對 DMG 及其內部的應用報告“Notarized Developer ID” | 2026-10-16 確認（v0.5.0：`stapler validate`、對 DMG 和應用執行 `spctl`，CFBundleShortVersionString 0.5.0 / build 12，minos 15.0） |
| 安裝 | 開啟 DMG，將 H3MacPi 拖入“應用程式” | |
| 最低 macOS | 15.0（v0.4.4 的 Info.plist 中的 `LSMinimumSystemVersion`）。0.4.3 及更早版本的發行說明寫的是 13，這是錯誤的（引擎使用 macOS 15 的 MPSGraph SDPA、macOS 14 的 BF16） | v0.4.4 的 `native/H3MacPi/Packaging/Info.plist`、發行說明 |
| CPU | 僅 Apple Silicon（arm64 構建） | |
| 使用 DMG 不需要 Python / PyTorch / FFmpeg / Xcode CLT | README 的執行要求（CLT 僅用於從原始碼構建） | `README.md` |

## 硬體與記憶體

- M5 級別 GPU（Metal 4 硬體張量單元）：啟用“高速（int8 快取）”計算方式和
  “高速模式（實驗性）”（`h3_fast_attention_available()`：已連結 ccv，且
  GPU 具備神經矩陣加速器）。DMG 連結了 ccv。
- 其他 Apple Silicon：應用預設選擇“省記憶體（SSD 流式載入）”
  （`defaultComputeMode`）；“常駐”可用。此處未測量速度；網站說明速度會有
  差異，不等同於 M5。
- 記憶體：僅測量了作者的 M5 / 24 GB。512x512 15 秒可容納於
  24 GB（在 36 次執行的測試矩陣中，交換空間為 559-715 MiB，README）。未聲稱
  任何最低記憶體要求。
- 當實體記憶體低於 32 GiB（支援 int8 的 GPU）或 64 GiB（其他）時，應用會針對
  “常駐”發出警告（`isLowMemoryForResident`）。

## 模型與磁碟

| 項目 | 值 | 出處 |
|---|---|---|
| 模型 | Hugging Face 上的 MiniMaxAI/MiniMax-H3 | |
| FL2VA | 81 個檔案，144,051,182,625 位元組 = 144.1 GB = 134.16 GiB | HF API tree，2026-10-10，無分頁 |
| Ref2VA | 81 個檔案，144,051,182,613 位元組 | 同上 |
| 兩者 | 約 288.1 GB = 268.32 GiB | |
| 應用顯示 | `formatGB` 除以 1,073,741,824，但顯示為“GB”，因此 FL2VA 顯示約“134.2GB”；空閒文字寫著“僅 FL2VA 約 130GB，包含 Ref2VA 約 260GB” | `ModelDownloadWizardView.swift` |
| int8 快取 | 每個 transformer 19,279,769,664 位元組（約 19.3 GB，17.96 GiB）；FL2VA 和 Ref2VA 各自需要獨立快取 | 開發 Mac 上的 `~/models/cache/*.cache` |
| 快取位置 | `~/Library/Application Support/H3MacPi/cache/<model id>/`（始終位於內部磁碟；首個模型的舊路徑） | `attentionCacheDirectory` |
| 預設下載資料夾 | `~/Library/Application Support/H3MacPi/MiniMax-H3`；“更改…”選擇資料夾並追加 `/MiniMax-H3` | `defaultH3ModelDownloadPath`、嚮導 |
| 續傳 | 大小已匹配的檔案會跳過；未完成的檔案用 Range 請求續傳 | `ModelDownloader.swift` |

未使用：舊 note 中的“FL2VA 164GB”。

## 介面名稱（v0.4.4，中文）

- 嚮導標題“設定 MiniMax-H3 模型”；按鈕“新增資料夾…”、
  “更改…”，開關“同時包含 Ref2VA（參考圖像和影片；大小約翻倍）”，
  “檢查大小…” → “共 …GB（… 個檔案）。請按‘開始下載’。” →
  “開始下載” → “取消” / “繼續下載” → “下載完成。” → “完成”；
  “稍後”關閉嚮導。在沒有模型載入的首次啟動時顯示。
- 工具欄：項目選單（資料夾圖示，左側）、“模型管理器”（層疊圖示）、
  狀態圖示：“正在準備模型”（沙漏）/“就緒”（對勾）/
  “未找到模型”（警告）。模型管理器：“新增資料夾…”、
  “下載並新增…”，LoRA“新增…”。
- 編輯器：“從文字” / “從圖像”；圖片模式“首幀和末幀圖像” /
  “參考圖像、影片和音訊”；“首幀圖像”、“同時指定末幀圖像…”、“選擇檔案…”、
  “移除”；標籤 形狀（橫向/方形/豎向）、大小（小/中/大 + “放大 2 倍”）、
  時長（1-15 秒）、數量（1,2,3,4,5,6,8,10,15,20）；生成按鈕 ↑、Enter、
  ⌘Return；Shift+Enter 換行。預設：從文字、方形、中 512、5 秒、1 段、
  20 步。
- 高階設定（⌘,）：尺寸（使用自定義尺寸、以一半尺寸生成並放大 2 倍，
  估算“在此 Mac 上的預計時間”）、步數、計算方式（高速（int8 快取）/
  常駐（大容量記憶體，無需快取）/ 省記憶體（SSD 流式載入），
  “構建快取…”）、速度（標準（最佳質量）/ 快速 / 最快）、高速模式（實驗性）
  （僅在可用時顯示）、降噪器複用（reuse）、層數（DiT 塊）、
  隨機性（每次隨機 / 固定）、附加模型（LoRA）。
- 缺少快取的訊息：“尚無 int8 快取。請在高階設定的‘計算方式’中用
  ‘構建快取…’建立，或切換到 SSD 流式載入”。
- 結果：“匯出影片…”（⌘S，預設位置為“下載”）、“已用設定…”
  （“返回表單”、“儲存為預設…”、“以文字形式複製設定”、
  “使用相同種子”）、“用作參考”、“在 Finder 中顯示”。
- 項目：“新建項目…”、“儲存為項目…”、“開啟項目…”、
  “最近項目”、“項目影片和圖像…”（行：“顯示”、“恢復設定”、
  “用作參考”、“刪除…” → “移到廢紙簍”）、“關閉項目”。預設
  資料夾 `~/Movies/H3MacPi/<name>`。無項目批次生成：表單
  “選擇要生成的項目”，含“新建項目” / “現有項目”，
  “建立並生成” / “開啟並生成”，覆蓋警告“覆蓋並生成”。
- 沒有項目時，結果是臨時檔案，會在下次生成時刪除
  （`deleteTemporaryPreview`）。
- 尺寸：正方形 256/512/768；橫版 448x256/672x384/960x544；豎版寬高互換；
  2 倍 = 宿主高質量重取樣（vImage），例如橫版、大 x2 = 1920x1088。自定義成品
  尺寸，生成畫布 ≤ 600,000 像素。
- 長度按 24 fps 對齊到 5 + 17k 幀（5 秒 → 124 幀 ≈ 5.17 秒）。
- Ref2VA：最多 12 個參考（引擎）；音訊不能作為唯一參考。
- LoRA（指南 `#lora`）：模型管理器 → 標籤頁“LoRA” → “新增…”（.safetensors）；
  行顯示格式 / “N/50 塊” / 秩或“無法作為 MiniMax-H3 載入”；
  每行的“強度”（留空 = 1）和“步數”（Turbo 步數，從檔名中的
  `\d+step` 自動讀取）；最多同時啟用 8 個（`maxStackedLoRAs`）；“刪除”只刪除
  列表條目。高階設定中的“附加模型（LoRA）”開關 + “管理…”。
  啟用 Turbo LoRA 會把步數設為其步數；關閉時僅在未被改動的情況下恢復 20
  （`followTurboLoRASteps`）；步數不同時註釋變紅；啟用多個 Turbo LoRA 時
  發出警告。LoRA 會記錄在影片設定和項目中；開啟時會報告未註冊的 LoRA。應用
  無法區分 FL2V 與 Ref2V 檔案；lightx2v/Minimax-h3-Turbo 將它們命名為
  `fl2v`/`ref2v` 和 `4step`/`8step`（HF 檔案列表，2026-10-11，Apache-2.0）。
  三種計算方式均可用；格式見 README 的“LoRA”。

## 網站上展示的效能

來自 README 的表格（M5，24 GB，正方形 512x512，T2V，20 步，int8
快取，提示詞“A cat playing with a ball of yarn.”，種子 7，每種各執行一次，
從發起請求到檔案完成，於 2026-10-02/03 透過應用 API 測量；當時的應用
版本未記錄，因此不作為 v0.4.4 的測量結果展示）：

| 長度 | 標準（複用 2） | 最快 + 高速模式（複用 1，核心複用 4） |
|---|---|---|
| 5 秒 | 5:59 | 2:38 |
| 10 秒 | 15:56 | 5:39 |
| 15 秒 | 30:08 | 9:25 |

“3.2x”（15 秒）僅比較同一臺 M5 上的這兩種設定。

## 媒體

| 檔案 | 內容 | 製作方式 |
|---|---|---|
| `docs/assets/video/ex1.mp4` | 256x256，5 秒，有聲；入門提示詞；在 M5 24 GB 上 104 秒（1:44） | H3MacPi v0.4.4（從 DMG 執行已公證的應用），API，種子 7，20 步，標準，int8 快取，無項目；為網頁重新編碼 |
| `docs/assets/video/ex2.mp4` | 512x512，5 秒，相同提示詞；359 秒（5:59） | 同上 |
| `docs/assets/video/ex3.mp4` | 橫版中 x2（672x384 → 1344x768），5 秒，吉他提示詞；369 秒（6:09） | 同上 |
| `docs/assets/images/app-window.jpg` | 真實的 v0.4.4 視窗（760x652 pt），在透過 API 完成 ex3 後立即拍攝（面板摺疊，顯示摘要行） | 對從 DMG 執行的 v0.4.4 應用執行 `screencapture -l` |
| `docs/assets/images/app-composer.jpg` | 真實的 v0.4.4 視窗，用臨時項目重新啟動（面板展開，預覽為空），調整為 1600 px | 同上；為拍攝放大了視窗邊框預設值，之後恢復 |
| `docs/assets/images/app-lora.jpg`、`app-lora-en.jpg` | 模型管理器 → LoRA 標籤頁（僅表單，1100x900 px，淺色），lightx2v Turbo fl2v 4step v1.2 LoRA（未勾選，步進規則 自動（Euler））和 DMAD full_critic（已勾選，自動（re-noise），音訊偏移 佔位符 2） | 對已簽名的 v0.4.7 構建執行 `screencapture -l`，ja 和 `-AppleLanguages (en)`，於 2026-10-14 拍攝，當時 macOS 處於淺色外觀（舊的 v0.4.4 截圖是深色），裁剪到表單並從 1119 px 縮放到 1100 px 寬 |
| `docs/assets/images/app-advanced.jpg`、`app-advanced-en.jpg` | 高階設定表單，在“恢復預設設定”之後（滾動到頂部，1064x1268 px，淺色；無法強制深色外觀），未開啟項目 | 對開發構建執行 `screencapture -l`（AdvancedSettingsView 自 v0.4.4 起未變）；ja 截圖的估算反映 1 秒長度，en 截圖為 5 秒 |
| `docs/assets/images/og-image.jpg`、`og-image-en.jpg` | 1200x630 分享圖：應用圖示、標題和 ex2 的一幀。自 2026-11-16（v0.10.0 網站）起，日語宣傳語意為“描繪。移動。發聲。／一切都在 Mac 中。”，英語為“Picture it. Move it. / Hear it. All on your Mac.”，副標題標明靜態圖像 | 用 Pillow 合成（Hiragino W6/W3、Helvetica）；2026-11-16 版本重新繪製了上一張英語圖片的文字面板，該圖片照片上沒有文字 |
| `docs/assets/image/teapot.jpg` | P-H3-Image，從文字，1024x1024，種子 1，8 步，茶壺提示詞（`misc/image-phase0/prompts.json`）；在 M5 24 GB 上 35.1 秒 | 在全 int8 的 P-H3-Image 資料夾上執行 `build/bin/h3_image_cli`，2026-11-15，圖像階段 8（與 v0.10.0 相同的 libh3 路徑，從命令列執行，不是應用）；JPEG q84 |
| `docs/assets/image/teapot-edit.jpg` | P-H3-Image 對 teapot 的編輯（1024x1024 PNG 作為 `<Picture 1>`），1024x1024，種子 5，提示詞 `Edit <Picture 1>. Replace the white cup with a small green ceramic bird. Keep the teapot, the sign and the table.`；137.3 秒 | 同一工具與日期 |
| `docs/assets/image/fisherman.jpg`、`fisherman-crop.jpg` | P-H3-Image，從文字，2496x3360（約 8.4 MP），種子 7，漁夫提示詞（在 `image.html` 上）；237.6 秒。以 960x1292 展示；裁剪為全解析度 800x800，x 1100-1900，y 1200-2000 | 同一工具與日期 |
| `docs/assets/image-compare/models/<subject>/<model>.jpg` | 四個主題（肖像種子 11、標牌 12、動漫 13、貓 14；提示詞在 `image-compare.html` #how），1024x1024，分別用 P-H3-Image（全 int8 資料夾）、MiniMax H3 Image（`~/H3MacPi-models/H3Image-test`）和作為影片 DiT + LoRA 的 P-H3-Image（`model_lora`）。包含模型載入的掛鐘時間：P-H3-Image 34-36 秒，MiniMax 32 秒，LoRA 66-76 秒 | `build/bin/h3_image_cli`，2026-11-16（指令碼和輸出在 `~/H3MacPi-models/image-compare/`、`gen.sh`）；JPEG q84 |
| `docs/assets/image-compare/upscale/<subject>/<method>.jpg`、`where.jpg` | 四張 P-H3-Image 圖片放大 2 倍至 2048x2048；1024 圖片中 320x320 區域的 640x640 細節，肖像 (40,130)、標牌 (240,340)、動漫 (330,280)、貓 (560,330)；`source` 是該 320x320 用最近鄰放大兩倍。重繪（gentle 0.6、standard 0.7、strong 0.85；相同提示詞和種子；P-H3-Image 全 int8）77-97 秒；standard 和 MetalFX 1 秒，Real-ESRGAN 1-2 秒，SwiftVR 19-21 秒，SwiftVR 4x 41-45 秒。SeedVR2 在 24 GB 上拒絕 1024x1024 的 2 倍（引擎尺寸檢查）；1.5 倍耗時 17 秒 | 重繪：`h3_image_cli ... init= strength=`（`redraw.sh`）；其他：透過 `POST /api/project/upscale-image`（`app_upscale.sh`）使用開發構建的測試例項，項目 `~/H3MacPi-models/image-compare/app/site-image-compare`；裁剪由 `export_upscale.py` 完成，JPEG q90。隨 v0.10.0（2026-11-16）釋出 |
| 圖示 | 來自 `native/H3MacPi/Packaging/AppIcon.icns` | `iconutil`、`sips` |

網頁編碼：H.264 High、CRF 24（preset slow）、yuv420p、AAC 128 kbps、
`+faststart`；與應用輸出相比的 PSNR 為 43.2 dB（ex2）和 45.9 dB（ex3）；
封面圖是 2.5 秒處的幀。三個檔案合計約 1.1 MB。

靜態圖像為 AI 生成，並在 `index.html`
#examples-images 和 `image.html` #examples 上如此標註（“Powered by MiniMax H3”；P-H3-Image
依據 MiniMax H3 Community License 提供）。生成時間為命令列的掛鐘時間。若要
從發行版應用重做，請透過 API（`"kind": "image"`）以相同提示詞、尺寸和種子
生成。

外部：作者的 YouTube 影片 https://youtu.be/PZrm470rGo0（《奔跑的少女 2》，
頻道 OSU-DS-kamahara；根據 oEmbed 於 2026-10-10 為公開；未觀看內容，
因此僅作連結，不描述為 H3MacPi 的輸出）。note 的
截圖（assets.st-note.com，較舊的介面）未使用。

## 許可證

- 應用：MIT（`LICENSE`，版權 Salvatore Sanfilippo）；基於 antirez/h3.c。
  第三方宣告見 `THIRD_PARTY_NOTICES.md`（ccv，BSD-3-Clause）。
- 模型：MiniMax H3 Community License
  （https://huggingface.co/MiniMaxAI/MiniMax-H3/blob/main/LICENSE，問答見
  docs/QA-about-License.md）。網站不判斷商業用途。它稱該許可證“有些特殊”
  （據作者），並依據 2026-10-11 閱讀的許可證文字概述：適用地域排除
  EU、英國、韓國和美國（I.3、I.5、V.4）；可接受使用政策
  （附件 A）；MiniMax H3 Works and Outputs 不得用於改進其他 AI 模型
  （V.3）；商業條款——年收入超過 USD 20M（2000 萬美元）需書面授權，商業產品介面中
  須顯示“MiniMax H3”（IV）。展示於 index（#model-license 警告）、
  getting-started #models、faq #license，以及每個頁尾，兩種語言均有。

## 編輯者待確認事項

- 於 2026-10-10 釋出於 `https://qg-hs.github.io/H3MacPi/`（Pages
  來自 main 的 `/docs`，倉庫更名為 H3MacPi，About → Website 已設定）。
  路徑區分大小寫：`/h3macpi/` 和舊的 `/H3MacPi/` 返回
  404，因此始終連結 `/H3MacPi/`。canonical、
  og:url、og:image、robots.txt 和 sitemap.xml 都使用它；啟用 Pages 後
  請重新檢查。
- 非 M5 的 Apple Silicon 以及低於 24 GB 記憶體時的速度未測量。
- 日語提示詞未評估；網站已說明這一點。
- 未說明建立 int8 快取所需時間（應用自己的文字寫的是
  “數十秒到約一分鐘”，此處未重新測量）。
- 之後新增 Ref2VA：模型管理器的“下載並新增…”會在預設下載路徑
  開啟向導，完成後會*新增*一個模型條目（`addModel` 不去重路徑），
  因此將 Ref2VA 下載到現有資料夾會留下指向同一資料夾的兩個條目。兩者指向
  相同檔案（生成時從 `<model>/Ref2VA` 讀取 Ref2VA），但
  每個條目都有自己的 int8 快取目錄（按 id）。根據程式碼描述；未在
  介面中實際驗證。
- 未拍攝下載嚮導、模型管理器和高階設定的截圖
  （智慧體無法操作介面）；列表見
  `website-maintenance.md`。
