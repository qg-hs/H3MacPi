# note 文章寫作交接（H3MacPi 介紹網站）

[English](note-handoff.en.md) | 簡體中文 | [繁體中文](note-handoff.zh-HK.md)

本檔案是依據 H3MacPi 介紹網站撰寫 note 文章時的資料。數值與介面名稱的
出處彙總在 `website-facts.md`。文章中請把已確認的事實與提案中的文案分開
處理。

## 網站狀態

- 釋出狀態：**已釋出**（2026年10月10日；配合 v0.4.7 的更新為 2026年10月14日）。https://qg-hs.github.io/H3MacPi/
  （URL 區分大小寫。/h3macpi/ 和舊的 /H3MacPi/ 無法開啟，請務必寫作 /H3MacPi/）
- 倉庫：https://github.com/qg-hs/H3MacPi（舊名 H3MacPi。舊 URL 由 GitHub 轉發）
- 本地確認：倉庫中的 `docs/` 資料夾（參見 `website-maintenance.md` 的“Local preview”）

## 目標版本與確認日期

- 介紹的版本：H3MacPi **v0.4.7**（2026年10月14日釋出，標籤提交 3b5a145）
- 確認日期：2026年10月14日
- 自 v0.4.4 以來的主要變化：
  - v0.4.5：固定種子並生成多條時，只有第 1 條被固定（其餘為隨機）。在項目的影片列表中點選顯示某條影片時，該影片的設定也會回到面板。
  - v0.4.6：在使用 4 步 LoRA 時，像 DMAD 這樣以“re-noise”步進方式訓練的 LoRA 現在可以按該方式執行。在模型管理器中可按 LoRA 選擇“步進方式”（自動／Euler／re-noise（LCM 方式））和“音訊偏移”。“自動”會遵循 LoRA 檔案說明中寫明的方式（不從檔名推測）。
  - v0.4.7：修復了模型管理器中 LoRA 行的顯示錯亂（生成部分與 0.4.6 相同）。
  - 0.4.4 時拍攝的畫面（app-window.jpg、app-composer.jpg）與現在的畫面相同。

## 頁面與固定錨點（釋出後的 URL）

| 內容 | URL |
|---|---|
| 首頁 | https://qg-hs.github.io/H3MacPi/ |
| 生成示例 | https://qg-hs.github.io/H3MacPi/#examples |
| 執行條件 | https://qg-hs.github.io/H3MacPi/#requirements |
| 生成時間參考 | https://qg-hs.github.io/H3MacPi/#performance |
| 下載 | https://qg-hs.github.io/H3MacPi/#download |
| 入門 | https://qg-hs.github.io/H3MacPi/getting-started.html |
| 安裝 | …/getting-started.html#install |
| 模型準備 | …/getting-started.html#models |
| 計算方式 | …/getting-started.html#compute |
| 第一個影片 | …/getting-started.html#first-video |
| 從圖片生成影片 | …/guide.html#images |
| 項目與多次生成 | …/guide.html#projects |
| 速度的三種設定 | …/guide.html#speed |
| 尺寸與 2 倍放大 | …/guide.html#size |
| 附加模型（LoRA） | …/guide.html#lora |
| 步進方式與音訊偏移 | …/guide.html#lora-sampling |
| 高階設定說明 | …/settings.html |
| 遇到問題時 | …/faq.html（#slow、#model-not-found、#license 等） |

## 下載與入門引導

- 最新版：https://github.com/qg-hs/H3MacPi/releases/latest
  （在 Assets 中選擇 H3MacPi-0.4.7.dmg。“Source code”面向開發者）
- 入門：上面的 getting-started.html

## 向讀者傳達的價值（不誇張的表述方案）

以下為提案中的文案。事實部分由下面的“已確認的事實”佐證。

1. “這是一個下載後即可使用的分發版應用，無需搭建 Python 或 ComfyUI 環境，就能在 Mac 上製作帶音訊的影片。”
2. “不僅可以從文字生成，還可以從首幀圖片開始驅動，或參考圖片、影片、音訊（參考功能需要額外的模型）。”
3. “只要整理進項目，就可以用相同設定更換種子連續生成多條，之後再調出喜歡影片的設定。”

## 已確認的事實

- 執行條件：Apple Silicon 的 Mac，macOS 15 Sequoia 或更高版本。Intel Mac、macOS 14 及更早版本不可用。
- 分發包：H3MacPi-0.4.7.dmg（18,996,098 位元組，約 19.0MB）。已簽名並公證。
- 模型：Hugging Face 的 MiniMaxAI/MiniMax-H3。可從應用內下載。
  - FL2VA（從文字、從首幀/尾幀圖片）：約 144.1GB（134.2GiB）。首先需要。
  - Ref2VA（參考圖片、影片、音訊）：再需約 144.1GB。合計約 288.1GB（268.3GiB）。
  - 應用顯示為“GB”，但實際按 GiB 計算，因此 FL2VA 顯示約 134.2。
  - 此外，每個 int8 快取（使用 M5 級別時）約需 19.3GB，還需要生成影片和工作用的可用空間。
  - 獲取模型需要網路。生成在 Mac 內進行。
- 僅 M5 級別 GPU 可用的功能：計算方式“高速（int8 快取）”和“高速模式（實驗性）”。其他 Apple Silicon 可用“省記憶體（SSD 流式載入）”等方式執行，但速度取決於機型和條件。
- 記憶體：僅確認過 M5、24GB（512×512、最長 15 秒可容納於 24GB）。更小記憶體下的執行尚未確認。
- 輸出：H.264 影片＋AAC 音訊的 MP4。長度 1〜15 秒（實際稍長。5 秒約 5.2 秒）。
- 尺寸：正方形 256／512／768；橫版 448×256／672×384／960×544；豎版則寬高互換。2 倍放大是生成後的高質量重取樣（並非 AI 超解析度）。橫版、大的 2 倍為 1920×1088。

## 效能示例與測量條件

M5、記憶體 24GB／正方形 512×512／從文字／20 步／計算方式“高速（int8 快取）”／提示詞“A cat playing with a ball of yarn.”、種子 7／每種條件 1 次／2026年10月2〜3日測量／從生成按鈕到檔案完成（不含模型下載時間）。測量時的應用版本沒有記錄，因此不要寫“以 v0.4.4 測量”。

| 長度 | 標準 | 最快＋高速模式（實驗性） |
|---|---|---|
| 5 秒 | 5 分 59 秒 | 2 分 38 秒 |
| 10 秒 | 15 分 56 秒 | 5 分 39 秒 |
| 15 秒 | 30 分 08 秒 | 9 分 25 秒 |

- “標準”與“最快”省略處理的方式不同，並非相同成品的比較。
- “約 3.2 倍”是在 15 秒下這兩種設定的比較（同一臺 M5 內）。不是與其他產品的比較。
- 寫“15 秒約 10 分鐘”時，務必附上“M5、24GB、512×512、最快＋高速模式”。不要套用到 1080p、帶參考的生成或其他 Mac。

使用 4 步 LoRA 的情況（2026年10月13日，M5、24GB，5 秒，從文字，int8 快取，速度“標準”，複用 1。3 種提示詞×種子的範圍。DMAD 使用 re-noise，在與 v0.4.6 相同生成部分的開發版上測量）：

| 尺寸 | 20 步（無 LoRA） | 4 步（Turbo） | 4 步（DMAD） |
|---|---|---|---|
| 橫版、小 448×256 | 3 分 46 秒〜3 分 53 秒（3 條） | 1 分 17 秒〜1 分 28 秒（6 條） | 1 分 26 秒〜1 分 28 秒（6 條） |
| 橫版、中 672×384 | 10 分 16 秒〜10 分 20 秒（3 條） | 2 分 57 秒〜3 分 05 秒（6 條） | 2 分 57 秒〜3 分 05 秒（6 條） |

- 橫版、小的 DMAD 是在比 Turbo 更晚的時間段測量的（同一時間段的 Turbo 為 1 分 27 秒）。差異並非 LoRA 不同所致。
- 出處：~/Documents/work/h3c/dmad-test/REPORT.md 與 runs.log。外觀與聲音的比較也在 REPORT.md 中（細節 Turbo 更好，破綻更少的是 DMAD，DMAD 的音樂小 6〜11dB。聲音僅為數值，未用耳確認）。
- 彙總此內容的文章原稿：~/Documents/work/h3c/note-article-H3MacPi-speed.md

v0.4.4 這次製作的生成示例（同一 M5、24GB、20 步、標準、種子 7）：
- 256×256、5 秒：1 分 44 秒（104 秒）
- 512×512、5 秒：5 分 59 秒（359 秒）
- 橫版、中 2 倍（1344×768）、5 秒：6 分 09 秒（369 秒）

## 可用素材

| 素材 | 內容 | 出處、版本 | 圖注方案 |
|---|---|---|---|
| `docs/assets/video/ex2.mp4` | 木地板上與毛線球玩耍的貓，512×512，5 秒，有音訊 | 在作者 Mac 上用 H3MacPi v0.4.4 生成（為網頁重新壓縮） | “正方形、中（512×512）、5 秒。從文字，20 步，標準” |
| `docs/assets/video/ex3.mp4` | 黃昏廣場上彈吉他的人，672×384 放大 2 倍至 1344×768，5 秒，有音訊 | 同上 | “橫版、中放大 2 倍（1344×768）、5 秒” |
| `docs/assets/video/ex1.mp4` | 與 ex2 相同提示詞，256×256 | 同上 | “入門中最初嘗試的正方形、小（256×256）” |
| `docs/assets/images/app-window.jpg` | v0.4.4 的實際視窗（v0.4.7 也是同一畫面） | v0.4.4 實機畫面 | “H3MacPi 的畫面” |
| `docs/assets/images/app-lora.jpg` | 模型管理器的 LoRA 標籤頁。已註冊 Turbo 和 DMAD，“步進方式”為自動（Euler）／自動（re-noise） | v0.4.7 實機畫面（淺色模式） | “可按 LoRA 選擇步進方式和音訊偏移（v0.4.7）” |
| `docs/assets/images/app-advanced.jpg` | 高階設定（已恢復預設狀態） | v0.4.4 實機畫面（v0.4.7 也相同） | “高階設定畫面” |
| ~/Documents/work/h3c/note-figures/01_speed-chart.png | 製作 1 條 5 秒影片所需時間的圖表（20 步／Turbo／DMAD，橫版、小和中） | 2026年10月13日實測的中位數 | “M5、24GB、5 秒、從文字。從生成按鈕到完成（中位數）” |
| 應用圖示 | `native/H3MacPi/Packaging/AppIcon.icns` | 倉庫 | — |
| YouTube“奔跑的少女2” | https://youtu.be/PZrm470rGo0 | 作者的頻道（已確認公開。內容未觀看） | 使用時請作者確認內容 |

各影片的提示詞在 `docs/index.html` 的生成示例中。

## 未確認的點

- 除 M5 以外的 Apple Silicon 上的速度、記憶體不足 24GB 時的執行
- 日語提示詞的效果
- 建立 int8 快取所需時間（應用顯示為“數十秒到約一分鐘”，但未實測）
- 首次啟動的模型下載畫面、模型管理器“H3 模型”標籤頁的截圖（未拍攝。模型管理器的“LoRA”標籤頁和高階設定已拍攝）

## 不可從既有 note 文章沿用的表述

- “macOS 13 及以上”等舊的執行條件 → 正確為 macOS 15 及以上
- “FL2VA 為 164GB” → 正確為約 144.1GB（134.2GiB）
- 把 512×512 稱為當前畫面的“大” → 512×512 是正方形的“中”。“大”是 768×768
- “1980×1088” → 正確為 1920×1088（橫版、大的 2 倍放大）。也不是 1920×1080 或正 16:9
- 暗示 M4 及以下晶片可用“高速模式（實驗性）”的表述 → 僅 M5 級別 GPU
- 用“高速模式”統稱計算方式、速度設定、實驗性高速模式 → 三者是不同的設定
- “DMAD 計劃在下一版支援”“在開發中的版本支援” → 自 v0.4.6 起發行版已支援。v0.4.5 及更早版本以 Euler 法執行，成品會偏暗模糊
- “v0.4.4 是最新版”“H3MacPi-0.4.4.dmg” → 最新版是 v0.4.7（2026年10月14日）
