# H3MacPi

[English](README.en.md) | [简体中文](README.md) | 繁體中文

**在你的 Mac 上直接生成帶聲音的 AI 影片和靜態影象。** H3MacPi 使用 [MiniMax H3](https://huggingface.co/MiniMaxAI/MiniMax-H3) 及其影象模型，根據文字繪製圖片，並把文字、圖片和其他素材變成短影片（從 v0.10.0 起支援靜態影象）。下載模型後，生成完全在你的 Mac 上進行——不需要雲端生成服務、Python 或複雜的環境配置。

**由 MiniMax H3 驅動**——這是一個獨立應用，不是 MiniMax 官方產品。

![H3MacPi 應用視窗](docs/assets/images/app-window-en.jpg)

## 你可以做什麼

- **文生影片：** 描述一個場景，生成帶同步聲音的影片。
- **圖生影片：** 選擇起始影象、結束影象或兩者。
- **靜態影象：** 根據文字繪製圖片，也可以用“把杯子換成小鳥”這樣的指令修改自己的圖片或生成的圖片。圖片最高約 800 萬畫素，並可放大；滿意的圖片可以作為影片的第一幀。
- **參考式影片：** 使用圖片、影片或音訊引導結果（可選 Ref2VA 模型），或使用 RefMod：把參考素材編碼一次並儲存為小檔案，相容 ComfyUI-MiniMaxH3Mod。
- **對口型：** 生成與錄音或歌曲匹配的影片。
- **更長影片：** 續寫之前的片段並自動拼接。
- **其他功能：** 進度預覽、項目管理（新視窗開啟未命名項目，之後可以命名；影片可在項目之間移動），以及相容的 LoRA。

## Mac 要求

| 項目 | 要求 |
|---|---|
| Mac | MacBook Air、MacBook Pro、Mac mini、iMac、Mac Studio 或 Mac Pro，**必須使用 Apple Silicon** |
| 晶片 | Apple M 系列（M1 或更新）；**推薦 M5**，處理更快 |
| 記憶體 | **推薦 24 GB 或更多** |
| macOS | macOS 15（Sequoia）或更新 |
| 其他軟體 | 預構建應用無需其他軟體 |

**記憶體相容性：** 已在 24 GB 統一記憶體的 M5 Mac 上測試。**16 GB 尚未測試**，不保證可用。**低於 16 GB 的 Mac 也未測試**。不支援 Intel Mac。

M1–M4 Mac 也可以使用常駐記憶體或 SSD 流式載入的計算方式，但處理速度取決於硬體和設定。

## 模型與磁碟空間

你需要從應用之外單獨下載 MiniMax H3 模型。不確定選哪個？請參閱[選擇哪個模型](https://qg-hs.github.io/H3MacPi/en/choose-model.html)。

| 模型配置 | 大致模型佔用 | 適合 |
|---|---:|---|
| **GGUF 標準（推薦）** | **45 GB** | 質量與儲存的平衡 |
| GGUF 精簡 | 35 GB | 更低磁碟佔用 |
| 官方 BF16（FL2VA） | 145 GB | 原始未量化模型 |
| 官方 BF16（FL2VA + Ref2VA） | 290 GB | 原始模型 + 參考式生成 |

這些數字是**模型儲存大小，不是記憶體需求**。GGUF 配置支援文生影片和首/尾幀生成。參考圖片、影片或音訊需要額外的 **Ref2VA 模型（約 11–21 GB）**。

靜態影象使用**影象模型**，與影片模型分開安裝。

| 影象模型 | 大致模型佔用 | 說明 |
|---|---:|---|
| MiniMax H3 Image | 22 GB | 使用影片模型的文字編碼器，因此請先安裝影片模型 |
| P-H3-Image（Pruna AI） | 29 GB | 不需要影片模型；在約 800 萬畫素時效果最佳 |
| P-H3-Image（使用影片模型） | 10 GB | 使用已安裝影片模型的 DiT；影象生成時間約為兩倍 |

**輕量文字編碼器**（實驗性，自 v0.13.0 起）可以替代模型自帶的 Qwen3-VL-32B 文字編碼器（約 18 GB）：帶 key 的 Qwen3-VL-4B 或 2B，或帶投影和 LoRA 的 Qwen3.5-9B（下載約 4.6 至 19.9 GB）。可在高階設定的“基礎”中選擇並下載，也可以在沒有 32B 的情況下匯入模型。它適用於文生影片、首/尾幀、參考圖片和 RefMod，以及 MiniMax H3 Image，但不適用於參考影片或音訊、續寫或指定音訊；相同種子會生成不同的影片。請參閱[設定指南](https://qg-hs.github.io/H3MacPi/en/settings.html#text-encoder)。

在支援的 M5 Mac 上，可選的加速快取每個模型額外佔用約 **19 GB** 磁碟空間；同時使用 Ref2VA 還會為它增加約 19 GB 快取。請為下載、臨時檔案和生成的影片預留額外空間。模型可以存放在外接 SSD 上（影象模型可在其下載面板的“位置”中選擇；自 v0.10.1 起）。

有關可用的模型組合，請參閱 [GGUF 模型詳情](docs/GGUF.zh-HK.md)。[HyperFlow H3 Flash](docs/GGUF.zh-HK.md#hyperflow-h3-flash) 是 MiniMax H3 的 4/6/8 步蒸餾版本，也可以匯入（其 DiT 在 Q4_K_M 下約 9 GB）。ComfyUI 的 int8 量化 DiT（無論是否帶 ConvRot）[也可以匯入](docs/GGUF.zh-HK.md#comfyui-int8-convrot-dits)。

## 安裝並建立第一個影片

1. 從 [Releases](https://github.com/qg-hs/H3MacPi/releases/latest) 下載最新的 **H3MacPi .dmg**。
2. 開啟 .dmg，把 **H3MacPi** 拖到“應用程式”資料夾。
3. 開啟 H3MacPi。設定嚮導會幫助你下載模型。**GGUF 標準**是一個不錯的起點。
4. 輸入提示詞，例如“夕陽下的安靜海灘，輕柔的海浪和溫暖的光線”。選擇長度和尺寸，然後點選**生成**。
5. 預覽結果，並使用 **匯出影片…** 儲存。

如需靜態影象，請用面板左上角的開關選擇**影象**，然後從模型選單下載影象模型。

生成可能需要幾分鐘或更久，具體取決於 Mac 和設定。下載版應用無需 Xcode 或命令列設定。

有關截圖和分步說明，請訪問[入門指南](https://qg-hs.github.io/H3MacPi/en/getting-started.html)和[製作和編輯靜態影象](https://qg-hs.github.io/H3MacPi/en/image.html)。

## 指南與開發者檔案

- [使用者指南：項目、靜態影象、續寫和拼接影片](docs/GUIDE.zh-HK.md)
- [製作和編輯靜態影象](https://qg-hs.github.io/H3MacPi/en/image.html) · [比較靜態影象（模型和放大方式）](https://qg-hs.github.io/H3MacPi/en/image-compare.html)
- [模型下載與 GGUF 匯入](docs/GGUF.zh-HK.md)
- [製作和使用 RefMod（儲存的參考素材）](docs/REFMOD.zh-HK.md)
- [使用者指南與高階設定](https://qg-hs.github.io/H3MacPi/en/guide.html)
- [技術參考](docs/TECHNICAL.zh-HK.md) · [本地 API](docs/API.zh-HK.md) · [從原始碼構建](docs/BUILD.zh-HK.md)
- [常見問題](https://qg-hs.github.io/H3MacPi/en/faq.html) · [報告問題](https://github.com/qg-hs/H3MacPi/issues)

## 釋出影片和影象，以及許可證

釋出生成的影片或影象時，請**明確說明它是 AI 生成的**，這是 MiniMax H3 使用政策的要求。**匯出影片…** 可以給影片新增“AI-generated with MiniMax H3”（預設開啟）。你也可以使用平臺的 AI 標籤或在描述中說明。應用會在影片檔案和影象（PNG）的後設資料中包含 AI 生成資訊。

H3MacPi 採用 [MIT License](LICENSE)，基於 [antirez/h3.c](https://github.com/antirez/h3.c)。**模型有單獨的許可條款**；使用前請閱讀 [MiniMax H3 Community License](https://huggingface.co/MiniMaxAI/MiniMax-H3/blob/main/LICENSE)。在影象模型中，MiniMax H3 Image 採用 [MiniMax-H3-Image Community License Agreement](https://huggingface.co/MiniMaxAI/MiniMax-H3-Image/blob/5f90473023975e6271b0ed1dd84c4e88e4bbc6d3/LICENSE)，這是與影片模型不同的協議（在歐盟、英國、韓國和美國，不得使用該模型及其生成的圖片）；P-H3-Image 與影片模型採用相同許可。請參閱[第三方宣告](THIRD_PARTY_NOTICES.md)和[技術後設資料/許可證說明](docs/TECHNICAL.zh-HK.md#license)。
