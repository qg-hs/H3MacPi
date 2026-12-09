# 製作和使用 RefMod（已儲存的參考）

[English](REFMOD.md) | [簡體中文](REFMOD.zh-Hans.md) | [繁體中文](REFMOD.zh-HK.md)

RefMod 是一種小檔案（`.safetensors`）：把參考圖像、影片或音訊編碼一次後
儲存而成。儲存好的 RefMod 可以在任何一次生成中作為參考使用。
它不會被再次編碼，文字編碼器（Qwen）也看不到它，因此提示詞裡無需寫
`<Picture 1>` 之類的編號。

它的格式與 ComfyUI 節點包
[ComfyUI-MiniMaxH3Mod](https://github.com/Luisacaotica/ComfyUI-MiniMaxH3Mod) 的 RefMod 格式一致。
在 H3MacPi 中製作的 RefMod 可以在 ComfyUI 中載入，在 ComfyUI 中製作的 RefMod
（包括由多個成員組成的捆綁包）也可以在 H3MacPi 中使用。

- [RefMod 是什麼](#what-a-refmod-is)
- [需要準備什麼](#what-you-need)
- [製作 RefMod](#making-a-refmod)
- [在生成中使用 RefMod](#using-one-in-a-generation)
- [管理 RefMod](#managing-refmods)
- [在別處製作的 RefMod](#refmods-made-elsewhere)
- [項目、續寫與銜接](#projects-continuing-and-joining)
- [限制與注意事項](#limits-and-cautions)
- [API](#api)
- [工作原理](#how-it-works)
- [許可](#license)

## RefMod 是什麼

普通參考（即「Reference images, videos and audio」中的檔案）每次生成都要
經過兩個步驟：

1. 先用影片或音訊 VAE 編碼，然後作為參考交給 DiT（負責繪製影片的部分）。
2. 圖像和影片還會展示給 Qwen，這樣提示詞中的 `<Picture 1>` 或
   `<Video 1>` 才能指向它們。

RefMod 就是把第 1 步的結果儲存下來的檔案。生成時會跳過第 1 步，
直接把儲存好的內容交給 DiT，第 2 步則不再執行。

| | 普通參考 | RefMod |
|---|---|---|
| 每次生成時是否編碼 | 是 | 否（讀取已儲存的內容） |
| 是否展示給 Qwen | 是（帶編號的 `<Picture n>` 等） | 否（沒有編號） |
| 檔案 | 圖像、影片或音訊本身 | `.safetensors`（幾 KB 到幾百 KB） |

由於 Qwen 看不到 RefMod，它不適合在提示詞中用編號指代「這個人」或
「這個物體」。它會把參考的整體觀感，連同提示詞中的文字，一起帶入生成。

## 需要準備什麼

- **Ref2VA 模型。** 和參考功能一樣，製作和使用 RefMod 都離不開 Ref2VA。
  如果還沒有，可以在模型管理器中用「Add Ref2VA…」新增。
- 使用「Fast (int8 cache)」生成時，也會像普通參考一樣使用 Ref2VA 快取。

## 製作 RefMod

1. 在面板中選擇「**From images**」，再選擇
   「**Reference images, videos and audio**」。
2. 用「**Choose Files…**」新增作為起點的圖像、影片或音訊。
3. 在對應行上點「**Save as RefMod…**」。
4. 在表單中填寫名稱，然後點「**Create**」。

RefMod 會儲存到 RefMod 資料夾
（`~/Library/Application Support/H3MacPi/RefMods/`），並顯示在模型管理器的
「RefMod」列表中。開啟「Replace the original reference with the RefMod」
（預設開啟）時，RefMod 會佔據參考列表中原始檔案所在的那一行，位置不變；
關閉時，原始行會保留，RefMod 新增到末尾（兩者都保留會讓同一參考被計算
兩次）。如果影片參考還使用其聲音，該行會保留，RefMod 新增到末尾，
因為 RefMod 只儲存畫面。

製作 RefMod 和生成一樣是 GPU 任務，所以如果在生成途中發起製作，會等這次
生成結束後才開始。表單中的「Stop」可以停止製作。

### 表單

| 欄位 | 預設值 | 含義 |
|---|---|---|
| Name | 檔名 | 列表中的名稱，同時也是檔名 |
| Resolution cap | 1024 px | 短邊超過該值的圖像或影片會在編碼前縮小。不會放大任何內容（短邊不足 320 px 的會放大到 320 px） |
| Frames to keep | 16 | 僅限影片。從整個影片中均勻抽幀，幀數會向下取整到 5、22、39……（16 會得到 5）。不足 5 幀的影片只使用第一幀 |
| Max seconds | 15 | 僅限音訊。從開頭起最多使用這麼多秒 |

### 關於壓縮 RefMod

H3MacPi 製作的每個 RefMod 都是 Full。它會原樣儲存編碼後的內容，
與同尺寸下編碼的普通參考一致。

ComfyUI-MiniMaxH3Mod 還提供「Compressed」，會把內容平均分攤到一個小網格中。
這樣參考 token 更少，但細節和運動會丟失。用角色設計圖製作的壓縮 RefMod
只保留了粗略的顏色，結果畫出來的是另一個人。因此，H3MacPi 不再提供製作
壓縮 RefMod 的功能。在 ComfyUI 或其他地方製作的壓縮 RefMod 仍可載入和
使用，列表會將它們顯示為「Compressed」。

以下示例是在這臺 Mac（M5，24 GB）上，用一張 768×512 的圖像和 3 秒音訊
製作的。時間為首次執行的耗時，包含載入 VAE。

| 製作內容 | 參考 token | 檔案 | 時間 |
|---|---|---|---|
| 圖像，Full | 384 | 74 KB | 6 秒 |
| 音訊，3 秒 | 240 | 16 KB | 2 秒 |

作為對比，同一張圖像在 Landscape、Small 設定下生成時作為普通參考只佔 117 個
token。普通參考會縮小以適配輸出尺寸，而 RefMod 會按製作時的尺寸使用
（預設短邊最大 1024 px）。因此，Full RefMod 的 token 數可能比同一張圖像
作為普通參考時更多。想減輕負擔，可以用較低的解析度上限來製作。

### 將多張圖像堆疊成一個 RefMod

同一角色或物體的多張圖片可以放進一個 RefMod。這就是
ComfyUI-MiniMaxH3Mod 的「stack」形式，網上公開的 RefMod
（20 到 22 張 512 px 的照片，Full）就是這樣製作的。

1. 將兩張或更多圖像新增到參考列表。
2. 點列表下方的「**Stack Images into a RefMod…**」。
3. 在表單中勾選要堆疊的圖像，然後點「**Create**」。

圖像會逐張編碼，並按順序沿時間軸排列，每張佔一個潛空間幀。列表會顯示為
「4 images」之類。尺寸由第一張圖像決定：其餘圖像會縮放以覆蓋它，再從
中心裁剪。解析度上限預設為 512 px。參考 token 會隨每張圖像增加。開啟
「Replace the stacked references with the RefMod」時，所選圖像所在的行會
被移除，RefMod 佔據第一張的位置。一個堆疊最多包含 32 張圖像，影片不能堆疊。

從角色設計圖裁出的四個檢視（正面、側面、背面和臉部，尺寸 512×864）做成了
一個 1,728 token、325 KB 的堆疊，耗時 20 秒。用相同的提示詞和種子生成，
頭髮和衣服效果不錯。但裁剪圖中的網格、標籤和並排人物也一併帶了進來，
而且為夜間戶外舞臺寫的提示詞仍然生成了類似設計圖的畫面。同樣四張圖像
作為普通參考時也是如此。請只堆疊展示角色本身的圖片：不要文字或邊框，
背景儘量接近純色。

## 在生成中使用 RefMod

1. 選擇「**From images**」，再選擇「**Reference images, videos and audio**」。
2. 點「**Add RefMod…**」，從選單中選擇一個 RefMod。如果檔案不在列表中，
   可以用選單裡的「Choose Files…」選擇（旁邊的「Choose Files…」也能接受
   `.safetensors`）。
3. 如有需要，可以和普通參考（圖像、影片、音訊）組合使用。順序就是列表
   中的順序。
4. 寫好提示詞，然後生成。

RefMod 所在行會顯示名稱、內容（種類、尺寸、token 數、Full 或壓縮）以及
強度滑塊。列表下方的「Tokens the references add」和「Memory needed」會把
RefMod 也計算在內。

### 強度

強度範圍為 0.05 到 1，預設為 1。

- **1**：按原樣使用儲存的內容。
- **低於 1**：內容會與自身的模糊副本混合。值越低，參考丟失的細節越多，
  效果也越弱。

這是 ComfyUI-MiniMaxH3Mod 中 Apply 節點的演算法。它表示模糊的程度，而不是
「按百分之多少復現」之類的權重。取 0.3 時，參考的形狀和顏色仍在，
但細節已經相當模糊。

### 捆綁包

選擇捆綁包（即包含多個 RefMod 的檔案）會開啟
「Choose the bundle's members」視窗。勾選要使用的成員，然後點「Add」：
每個成員都會成為參考中獨立的一行，並有自己的強度設定。

### 音訊 RefMod

用音訊製作的 RefMod 同樣可用。與普通音訊參考不同，它不會把 `<Audio 1>`
放進提示詞。普通音訊參考旁邊需要有圖像或影片參考；音訊 RefMod 則可以
單獨使用。

### 編寫提示詞

RefMod 沒有 `<Picture n>` 之類的編號。編號只分配給普通參考，並按種類
分別從 1 開始計數。例如，按「圖像、RefMod、圖像」的順序，兩張圖像分別是
`<Picture 1>` 和 `<Picture 2>`。RefMod 的內容請用文字描述，
例如「a red ball…」。

## 管理 RefMod

從工具欄開啟「**Model Manager**」，然後在列表中選擇「**RefMod**」。

- 每行顯示名稱、檔案位置及其內容（如果是捆綁包，則按成員分別顯示）。
- 每行的「…」選單包含「Rename」、「Show in Finder」、「Move the file to the
  Trash and remove」（對於 RefMod 資料夾之外的檔案，則顯示「Remove from the
  list」）。
- 「**Open Folder**」會在 Finder 中開啟 RefMod 資料夾。放進去的
  `.safetensors` 會在下次開啟時列出。
- 用「**Add…**」選取的檔案會被複制到 RefMod 資料夾，並顯示在列表中。
- 拖動行可以重新排序；「Add RefMod…」選單會遵循這個順序。

## 在別處製作的 RefMod

用 ComfyUI-MiniMaxH3Mod 的「Extract H3 RefMod」製作的檔案，以及其他人
公開的 RefMod，都可以直接使用。可以在模型管理器的「RefMod」下用「Add…」
匯入，也可以放進 RefMod 資料夾。

- 可讀取的格式：單檔案（格式 2 到 4）和捆綁包（格式 5），內容可以是
  圖像、影片或音訊。
- 損壞或形狀錯誤的檔案（例如有兩幀的圖像）會在列表中顯示原因，
  且無法在生成中使用。
- H3MacPi 製作的是格式 4 的單檔案，不製作捆綁包。

公開的 RefMod 附帶釋出者自己的許可和說明；使用前請先檢視。對於基於
真實人物的 RefMod，請留意肖像權和名譽權問題。

## 項目、續寫與銜接

- **項目。** 開啟項目後生成時，所用到的 RefMod 檔案會被複制到項目的
  `references` 資料夾中，與其他參考相同。強度和捆綁包成員也會被記錄，
  「Restore Settings」會將它們恢復。刪除原始 RefMod 不會破壞項目中影片的
  設定。
- **續寫影片和銜接生成。** RefMod 會像普通參考一樣沿用。
- **Custom Clips。** 關閉了「Use the same reference images」的片段，可以在其
  參考中用「Add RefMod…」新增 RefMod。與面板中一樣，每行有自己的強度，
  遇到捆綁包時會詢問要新增哪些成員。將片段匯出到檔案時，強度和捆綁包
  成員也會一併記錄。

## 限制與注意事項

- RefMod 按其內容計入參考限制（9 張圖像、3 個影片、3 個音訊，共 12 個）。
  參考音訊（包括 RefMod）總計最多 15 秒。
- 影片 RefMod 只儲存製作時抽取的幀（預設為 5 幀），不會記住整段長影片的
  運動。
- 在別處製作的壓縮 RefMod 已經丟失了細節和運動，不適合用於人物或角色。
- 由於 Qwen 看不到 RefMod，圖像的背景、文字和佈局往往會隨角色一起被
  帶入。要將角色放入另一個場景，請只用角色本身的圖片製作 RefMod，
  或改用普通參考。
- RefMod 會保持儲存時的狀態。編輯原始圖像後，請重新制作。
- RefMod 沒有 `<Picture n>`，因此若要按編號區分多個人物，請使用普通參考。

## API

[本地 API](API.md) 可以完成上述所有操作（需要 `Authorization: Bearer <token>`）。
與 [API.md](API.md) 中一樣，示例透過標準輸入傳入該請求頭：
Mac 上的其他賬戶可以用 `ps` 讀取命令列。

- 列出：`GET /api/refmods`
- 製作：`POST /api/refmods/extract`（製作期間，`GET /api/status` 中的
  `refmod_extracting` 為 true）。用 `POST /api/refmods/extract/cancel` 停止
- 生成：在 `POST /api/generate` 的
  `reference_paths` 中放入路徑或 `{"path", "strength", "member"}`。

```bash
TOKEN_FILE="$HOME/Library/Application Support/H3MacPi/api-token"
printf 'Authorization: Bearer %s\n' "$(cat "$TOKEN_FILE")" |
curl -X POST http://127.0.0.1:8420/api/refmods/extract \
  -H @- -H "Content-Type: application/json" \
  -d '{"path": "/Users/me/Pictures/cat.png", "name": "cat"}'
```

```bash
TOKEN_FILE="$HOME/Library/Application Support/H3MacPi/api-token"
printf 'Authorization: Bearer %s\n' "$(cat "$TOKEN_FILE")" |
curl -X POST http://127.0.0.1:8420/api/generate \
  -H @- -H "Content-Type: application/json" \
  -d '{"prompt": "a cat walks through a garden",
       "reference_paths": [{"path": "/Users/me/Library/Application Support/H3MacPi/RefMods/cat.safetensors", "strength": 0.8}]}'
```

`strength` 大於 0 且不超過 1，`member` 是捆綁包成員的編號（從 0 開始）。
每個欄位的說明見 [API.md](API.md)。

## 工作原理

RefMod 會原樣儲存 Ref2VA 影片 VAE（圖像、影片）或音訊 VAE（音訊）生成的
歸一化潛空間。ComfyUI 的 VAE 會產生相同的值，因此兩邊的 RefMod 無需轉換
即可通用。生成時，這個潛空間會被放到普通參考潛空間所在的位置，並且不會
向 Qwen 展示任何內容。強度所涉及的模糊處理遵循上游定義，並已對照 PyTorch 校驗。
詳情請參見[技術參考](TECHNICAL.md)中的「RefMods: saved reference latents」。

H3MacPi 不包含以下 ComfyUI-MiniMaxH3Mod 功能：`copies`（將同一 RefMod
堆疊多次）、保留預設、逐步改變強度的曲線、把 RefMod 還原成圖像再展示給
Qwen 的實驗性路徑、堆疊影片、將多個來源合併或遮罩成一個 RefMod，
以及製作捆綁包。

## 許可

RefMod 的格式和演算法遵循 ComfyUI-MiniMaxH3Mod（MIT License，作者 Luisa），
但不包含其任何程式碼
（[THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md)）。在 H3MacPi 中製作的
RefMod 由 MiniMax H3 模型的 VAE 編碼（MiniMax H3 Community License）。
製作所用的圖像、影片和音訊，其權利仍歸各自所有者所有。分享或使用
RefMod 時適用哪些條件，需要你根據模型許可和源材料的權利自行判斷。
