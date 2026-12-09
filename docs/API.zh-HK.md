# H3MacPi 本地 API 參考

[English](API.md) | [簡體中文](API.zh-Hans.md) | [繁體中文](API.zh-HK.md)

本檔案面向開發者，介紹如何在本地透過指令碼操作 H3MacPi。使用前應用必須正在執行。安裝方法請參閱 [README](../README.zh-HK.md)。

## API

**API 預設關閉，需要手動開啟**（自 v0.10.0 起）：開啟 **H3MacPi > 常規設定…**（⌥⌘,），在 API 標籤頁中勾選 **使用 API**。開啟後立即開始監聽，該設定會被記住，下次啟動時依然有效。關閉後伺服器隨即停止並刪除 token 檔案；關閉期間不會監聽任何埠，也不會響應任何請求。

只要 `H3MacPi.app` 正在執行且 API 已開啟，它就會在 `http://127.0.0.1:8420` 上提供純 JSON API。該 API 直接基於 POSIX socket 實現（見 [HTTPServer.swift](../native/H3MacPi/Sources/H3MacPi/HTTPServer.swift)），不依賴 Network.framework 或任何第三方伺服器，也無需另行啟動或停止程序。它驅動應用的主 `GenerationViewModel`／引擎例項，也就是第一個視窗所顯示的那個（見 [AppModels.swift](../native/H3MacPi/Sources/H3MacPi/AppModels.swift) 和 [GenerationViewModel+API.swift](../native/H3MacPi/Sources/H3MacPi/GenerationViewModel+API.swift)）。應用執行期間，即使所有視窗都已關閉，API 仍會繼續響應；關閉視窗會一併關閉其中的項目，因此需要時可用 `POST /api/project/open` 重新開啟。任何時刻都只有一個任務，且與顯示該例項的視窗共用——在視窗中點選生成按鈕和呼叫 `POST /api/generate` 會爭搶同一個槽位，沒搶到的一方會收到明確的 `409`。

由其他源（origin）的網頁發起的 POST 請求會收到 `403`：只要 `Origin` 頭不是 `http://127.0.0.1:8420` 或 `http://localhost:8420`，或者帶有瀏覽器自動新增的 `Sec-Fetch-Site: cross-site` / `same-site`，請求都會被拒絕，因此你訪問的網站無法操縱本應用。指令碼和 `curl` 不會傳送這兩個頭，不受影響；`GET` 請求仍照常響應。

如果請求的 `Host` 頭中的主機名既不是 `localhost` 也不是 IP 地址（埠不限），請求會收到 `403`。這可以阻止網頁透過 DNS 重繫結訪問本機：頁面把自己的域名解析到 127.0.0.1 後，發出的 `Host` 仍然是該域名。curl 和各類指令碼庫會根據 URL 自動設定 `Host`，所以 `http://127.0.0.1:8420`、`http://[::1]:8420` 或 `http://localhost:8420` 都可以直接使用。

每個請求都必須透過 `Authorization: Bearer <token>` 攜帶應用的 API token；缺少 token 或 token 錯誤時，包括 `GET` 在內的所有端點都會返回 `401`。Mac 上的每個賬戶和每個程序都能訪問 `127.0.0.1`，並不限於你自己；API 會讀取你的提示詞、路徑和結果，並以你的身份寫入檔案，因此 token 是確保只有你能使用它的手段。應用每次啟動都會生成新 token，寫入 `~/Library/Application Support/H3MacPi/api-token`；該檔案只有你的賬戶可讀（許可權模式 `0600`），正常退出時會被刪除。每次啟動指令碼時都應讀取該檔案，不要另存 token 副本。**H3MacPi > 常規設定…**（⌥⌘,）會顯示地址和 token，並提供複製按鈕（以及一個 curl 示例），點選 **重新生成…** 會立即更換 token。不要把 token 放在命令列或 URL 中：Mac 上的其他賬戶可以用 `ps` 讀取每個程序的命令列。使用 curl 時，請按下面的示例透過標準輸入傳入該頭（`printf` 是 shell 內建命令，不會出現在 `ps` 中）；其他語言的指令碼應讀取檔案，並在自己的程式碼中設定該頭。

| 方法 | 路徑 | 作用 |
|---|---|---|
| `POST` | `/api/generate` | 啟動一個任務。JSON 請求體會完全替換當前草稿（見下文）；啟動成功返回 `202`，請求有誤返回 `400`，已有任務在執行時返回 `409`（H3 Prompt Studio 的本地 LLM 佔用 GPU 時也一樣；見下文“共享 GPU”）。`202` 響應包含 `job_id`（可用 `GET /api/jobs/{id}` 跟蹤）和 `state`。如果請求體帶有 `client_request_id`（客戶端自定的 ID，1 到 128 個字元），再次傳送相同的 ID 和相同的請求體（鍵順序無關）不會啟動新任務，而是返回同一個任務，狀態碼為 `200` 且 `"duplicate": true`，因此響應丟失的請求可以安全重發；相同的 ID 搭配不同的請求體則返回 `409`。 |
| `GET` | `/api/status` | 引擎／任務狀態、進度比例、階段及階段說明、錯誤訊息，以及結果是否就緒。同時執行多個影片或拼接生成時，`batch` 給出 `index`/`total`/`chained`，以及整個執行的 `elapsed_seconds` 和 `estimated_remaining_seconds`（當前影片的實時估計加上後續影片，並按目前觀察到的速度折算）；頂層的 `estimated_remaining_seconds` 仍只針對當前影片。`generation_kind` 表示創作面板要生成的內容（`video` 或 `image`）；`generating_image` 表示當前執行中的生成是否產出圖像；`form` 是表單當前儲存的輸入：影片側包括 `prompt`、`creation_method`、`image_input_mode`、`first_frame`、`last_frame` 和 `references`（路徑）；`image` 下的圖像側包括 `prompt`、`size`、`width`、`height`、`count`、`references`（編輯所用的圖片，以路徑表示，順序與提示詞中一致；僅憑提示詞生成圖像時為空）和 `plan`（表單完成計算後，編輯將佔用的資源——在此之前以及沒有參考圖時為 `null`：`verdict` 為 `ok` / `tight` / `too_large`，另有 `text_tokens`、`vision_tokens`、`text_token_limit`、`dit_tokens`、`dit_reference_tokens`、`peak_bytes`、`memory_bytes`、`peak_stage`）。`form_revision` 是表單的修訂號（用於 `POST /api/draft` 的 `expected_form_revision`）。`job_id` 是當前執行的 API 任務（沒有則為 `null`）。 |
| `POST` | `/api/cancel` | 取消正在執行的任務（如果有）。傳入 `{"job_id": "…"}` 時，只取消**該任務，且僅當它正在執行**（未知 ID 返回 `404`；任務已完成，或另一個生成正在執行，則返回 `409`，並且不取消任何任務）。 |
| `GET` | `/api/jobs` | 記錄 `POST /api/generate` 已接受的任務（最新的在前；支援 `limit`，預設 50），以及 `active_job`。`?client_request_id=…` 返回該 ID 對應的任務（沒有則 `404`）。最近 200 條記錄儲存在 `~/Library/Application Support/H3MacPi/api-jobs.json`，重啟後仍然存在。 |
| `GET` | `/api/jobs/{id}` | 單個任務：`job_id`、`client_request_id`、`kind`、`state`（`accepted`、`running`、`completed`、`failed`、`cancelled`、`interrupted`）、`message`、`project_path`、時間戳（`created_at`、`started_at`、`finished_at`）、`cancel_requested`、`outputs`（任務新增到項目中的檔案：`file`、`path`、`joined_clips`）和 `result`（用於展示的結果：鏈式生成時為拼接後的影片，否則為最後一個）。應用退出時仍在執行的任務會變為 `interrupted`（用它的 `client_request_id` 仍能查到；請換一個新 ID 重新生成）。 |
| `POST` | `/api/validate` | 檢查用於 `POST /api/generate` 的影片請求體（帶 `count`），但不進行生成。請求體由與 `generate` 相同的程式碼讀取，表單自身的檢查也會執行（提示詞、輸入、文字編碼器、續接、自定義片段、LoRA 檔案、pi-H3 步數……），隨後**表單和 LoRA 設定會被恢復**：不會有任何改變，也不會啟動任何任務。始終返回 `200`，包含 `valid`、`problems`、`status`，以及讀取請求體被拒時的 `error`、`normalized`（讀取後的表單，結構同項目儲存時）、`memory`（`verdict`、`peak_bytes`、`memory_bytes`，尚未估算時為 `"unchecked"`）和 `form_revision`。尚不支援 `"kind": "image"` 或 `from_form`。 |
| `POST` | `/api/draft` | 把相同的影片請求體填入表單，但不啟動生成（便於在視窗中檢查，再在那裡點選“生成”）。如果同時傳入 `expected_form_revision`（`GET /api/status` 返回的 `form_revision`），而表單在那之後已發生更改，則返回 `409`，並且不做任何修改。請求體在讀取階段被拒時，表單和 LoRA 設定保持原樣（`400`）。生成期間返回 `409`。接受時返回：`{"ok": true, "problems", "form", "form_revision"}`（`problems` 是表單的警告，不會阻止草稿）。 |
| `GET` | `/api/capabilities` | 本應用及其模型可以接受哪些請求：`api_version`（3）、`jobs`（`client_request_id`、重複請求、按任務取消、各狀態）、應用版本和構建號、主要端點、`validate` 和 `draft` 接受的內容、秒數、自定義片段秒數、步數和數量的範圍、當前影片模型（名稱、`family`、步數，以及**它是否實際具備標準文字編碼器 Qwen3-VL-32B**）、圖像模型（是否為 P-H3-Image、是否允許輕量文字編碼器），以及每個文字編碼器的 `ready`、`available`（對標準編碼器而言：當前模型是否具備）和 `can`（文字、首幀/尾幀、圖像參考、RefMod、影片/音訊參考、續接、鏈式生成、自定義片段、強制音訊）。 |
| `GET` | `/api/result/video` | 以 `video/mp4` 流式傳輸當前結果；沒有結果時返回 `404`，結果被下一個任務的 `generate()` 呼叫刪除後同樣返回 `404`。 |
| `GET` | `/api/result/image` | 以 `image/png` 返回預覽中顯示的項目圖像；沒有顯示圖像時返回 `404`。 |
| `GET` | `/api/models` | 已註冊的 H3 模型目錄（id、名稱、路徑、是否處於活動狀態）。 |
| `GET` | `/api/image-models` | 已註冊的靜態圖像模型資料夾（id、名稱、路徑、是否處於活動狀態）。圖像模型資料夾包含 `transformer/`（MiniMax H3 Image DiT）、`vae/`（圖像 VAE 及其 `config.json`）、`tokenizer/`；如果沒有自己的 `text_encoder/`（與影片模型的相同），則讀取已註冊影片模型的 `FL2VA/text_encoder`。`setup` 描述應用自己下載的模型：`phase`（`idle`、`listing`、`downloading`、`copying the text encoder`、`verifying`、`done` 或 `failed: ...`）、`location`（用於建立該模型專屬資料夾的目錄）、`directory`（該資料夾）、`installed`、`verified`（每個權重的 SHA-256 都與固定修訂版本一致）、`repo`、`revision`、`license`、`license_url`、`download_bytes`，下載期間還有 `downloaded_bytes` / `total_bytes`、`text_encoder`（`own`：位於模型資料夾中；`shared`：使用影片模型的，在原位置讀取；`needs_choice`：所選影片模型的文字編碼器未找到，且已註冊影片模型的文字編碼器是否內容相同（每個完整檔案的 SHA-256 相同）尚不可知，因此在選定之前不會讀取任何一個；`missing`：沒有可讀取的）、`text_encoder_directory`（讀取的資料夾，或 `null`）和 `text_encoder_video_model`（為其選定的影片模型資料夾，記錄在模型資料夾中的 `H3IMAGE_TEXT_ENCODER.json` 裡，包含每個檔案的大小、前 1 MiB 的 SHA-256 和完整檔案的 SHA-256；在找不到它時，只讀取另一個已註冊影片模型，且其檔案已知具有相同的完整檔案 SHA-256；未選擇時為 `null`）。`phase` 還可以是 `comparing the text encoder`（放棄複製前的檢查）和 `reading the text encoder`（正在讀取所選影片模型的文字編碼器以計算其 SHA-256）。 |
| `POST` | `/api/image-models/add` | `{"path", "name"?}` 註冊一個圖像模型資料夾，並將其設為當前使用的模型；資料夾不符合要求時（缺少某個部分，或其 transformer 實為影片模型）返回 `400` 並說明原因。返回列表。 |
| `POST` | `/api/image-models/setup` | `{"confirm_license": true}` 啟動與設定面板按鈕相同的流程：從 Comfy-Org/MiniMax-H3-Image 的固定修訂版本下載 MiniMax H3 Image DiT 和 VAE（約 22 GB，支援斷點續傳），從 MiniMaxAI/MiniMax-H3-Image 獲取 VAE 配置、tokenizer 和許可證文字，讓已安裝影片模型的文字編碼器可供使用（影片模型在同一捲上時建立克隆；在另一卷上則不復制：記錄該影片模型，並直接在原位置讀取其文字編碼器），檢查每個檔案的 SHA-256（不一致的檔案會被刪除並列出檔名），將記錄寫在權重旁，並註冊模型。未確認時返回 `400`——適用 MiniMax-H3-Image Community License Agreement，該協議與影片模型的協議不同，禁止在歐盟、英國、韓國和美國使用該模型及生成的圖像；已在執行時返回 `409`。必須先安裝一個影片模型。`"location"`（可選）是用於建立該模型專屬資料夾的目錄，例如放在另一塊磁碟上——即面板中的“位置”；`null` 表示使用應用自己的位置。如果模型在當前所在位置已有檔案（請先在面板中刪除），或資料夾不存在、無法寫入，則返回 `400` 並說明原因。返回列表；輪詢 `GET /api/image-models` 獲取 `setup.phase`。 |
| `POST` | `/api/image-models/setup/cancel` | 停止設定流程（沒有在執行時返回 `409`）。下載會從斷點繼續。 |
| `POST` | `/api/image-models/share-text-encoder` | `{"video_model"?}` 讓 MiniMax H3 Image 共用某個影片模型的文字編碼器（設定面板中的“與影片模型共用…”）：在後臺讀取模型資料夾中的副本，以及持有相同檔案（名稱、大小、前 1 MiB）的已註冊影片模型的文字編碼器，並比較它們的 SHA-256（此時 `phase` 為 `comparing the text encoder`）；匹配時刪除副本，改為在原位置讀取影片模型的文字編碼器；不匹配時不做任何改變，`phase` 變為 `failed: ...`。完成後 `phase` 為 `idle`。如果副本不佔用自己的空間（是克隆），或沒有影片模型持有相同的文字編碼器，返回 `409`。如果之前切換留下的 `text_encoder.removing` 存在，且與該次切換的記錄不匹配，也返回 `409`（應用只會刪除或恢復記錄所涵蓋的內容）。對於已經在讀取影片模型文字編碼器（或處於 `needs_choice`）的模型，`video_model`（已註冊影片模型的資料夾）用於選擇使用哪一個（未註冊或沒有文字編碼器時 `400`）；其檔案會先在後臺完整讀取並校驗，然後才寫入記錄（`phase` 為 `reading the text encoder`；之前讀取過的檔案則立即完成）；內容不同的模型在相同種子下會生成不同的圖像。設定期間或任何視窗正在生成圖像時返回 `409`。比較或讀取執行期間無法生成圖像。返回列表。 |
| `GET` | `/api/refmods` | RefMod 庫（模型管理 > RefMod）：每個檔案的 `id`、`name`、`path`，以及從檔案頭部讀取的 `format_version`、`bundle`、`file_name` 和 `members`（`index`、`kind` 為 image/video/audio、`mode` 為 full/compressed、`latent_t`/`latent_h`/`latent_w`、`tokens`、`name`、`source`、`pool`、`optimize_steps`、`supported`）——檔案仍在讀取時為 `null`，無法讀取時則帶有 `error`。 |
| `POST` | `/api/refmods/extract` | `{"path", "name"?, "mode"?, "resolution_cap"?, "latent_frames"?, "max_seconds"?}` 從圖像、影片或音訊檔案製作 Full RefMod，存入 RefMods 資料夾：`mode` 只能是 `full`（`compressed` 返回 `400`：H3MacPi 不再製作壓縮 RefMod，但仍會載入它們），`resolution_cap` 是短邊上限（單位為像素，預設 1024），`latent_frames` 是影片保留的幀數（預設 16），`max_seconds` 是音訊保留的秒數（預設 15）。用 `"paths": [...]` 代替 `"path"` 時，可將 2 到 32 張靜態圖像按順序各取一個 latent 幀，堆疊成一個 RefMod（即上游所說的“stack”；此時 `resolution_cap` 預設 512；第一張圖像確定畫布，其餘圖像按 cover 方式裁剪到該畫布）。返回 `202` 和 `{"output"}`，也就是即將寫入的檔案；已有另一個 RefMod 正在製作時返回 `409`。它會在生成任務之後於引擎佇列中執行；`GET /api/status` 會報告 `refmod_extracting`、`refmod_extract_phase`、`refmod_extract_progress`（該階段自身的 0-1）和 `refmod_extract_name`，完成時 `message` 會說明。 |
| `POST` | `/api/refmods/extract/cancel` | 停止正在製作的 RefMod（沒有正在製作的任務時返回 `409`）。 |
| `GET` | `/api/loras` | 已註冊的 LoRA 檔案（id、名稱、路徑、強度、推薦步數、是否啟用、在模型管理器中設定的步數規則 `sampler` 和 `audio_shift`，以及來自檔案後設資料的 `recommended_sampling`——檔案仍在讀取時為 `null`）。 |
| `GET` | `/api/upscalers` | 放大方法：`id`、`label`、`available`、`min_scale` 和 `max_scale`（`scale` 接受的範圍；給定影片可能提前停止），以及無法選擇時的 `reason`（此 Mac 不支援，或其模型未安裝）；如果因生成、快取構建或匯入而需要等待，則給出 `busy_reason`。對於 `swiftVR`，還提供 `model_directory`、`model_installed`（原始權重在此）、`original_removed`（轉換後已刪除）、`cache`（執行時使用的已轉換 `.h3vc`，或 null）、`license_accepted`、`setup`（`idle`、`listing`、`downloading`、`verifying`、`converting n/30`、`failed: …`、`done`），以及固定來源資訊：`revision`（下載鎖定到的 H-oliday/SwiftVR 修訂版本，即最後一個在其模型卡中宣告權重採用 Apache License 2.0 的修訂版本）、`declared_license`、`verified`（此處的檔案已按該修訂版本透過 SHA-256 校驗）和 `verified_at`。下載（約 20 GB）和轉換可在應用中啟動（放大影片 → 準備模型…，或 模型管理 → 放大模型），也可透過 `POST /api/upscalers/swiftVR/setup` 啟動。 |
| `POST` | `/api/upscalers/swiftVR/setup` | `{"confirm_license": true}` 啟動與面板按鈕相同的流程：列出固定修訂版本，下載缺失內容，按該修訂版本校驗每個檔案的 SHA-256（不一致的檔案會被刪除並在 `setup` 中列出檔名），將許可證文字和記錄儲存在權重旁，並針對此 Mac 進行轉換。返回 `{"ok", "setup"}`；未確認時 `400`（確認表示已閱讀應用顯示的許可宣告）；已在執行時，或在首次轉換之前有生成、快取構建或匯入佔用 GPU 時，返回 `409`。可在 `GET /api/upscalers` 中跟蹤 `setup`。 |
| `POST` | `/api/upscalers/swiftVR/remove-original` | 刪除已轉換的原始下載權重（約 20 GB）。轉換後的快取會保留，SwiftVR 仍可繼續使用。返回 `{"ok", "freed_bytes", "cache"}`；原始權重不在此處、尚未針對此 Mac 轉換，或模型正在設定時返回 `409`。再次轉換需要重新下載。 |
| `POST` | `/api/upscalers/seedVR2/setup` | `{"confirm_license": true}` 列出 mlx-community/SeedVR2-3B-mlx-int8 的固定修訂版本，下載缺失內容（約 4.7 GB，支援斷點續傳），按該修訂版本校驗每個檔案的 SHA-256（不一致的檔案會被刪除並在 `setup` 中列出檔名），並將 Apache License 2.0 文字和記錄儲存在權重旁。無需轉換：引擎直接讀取檔案。返回 `{"ok", "setup"}`；未確認時 `400`，已在執行時 `409`。對於 `seedVR2` 和 `seedVR2Video`，`GET /api/upscalers` 會報告 `model_directory`、`model_installed`、`license_accepted`、`setup`、`revision`、`declared_license`、`verified` 和 `verified_at`；`seedVR2Video` 還會報告 `window_frames`（17）、`overlap_frames`（5）和 `blend`（`hann`），說明它如何切分影片。 |
| `POST` | `/api/upscalers/openH3/setup` | `{"confirm_license": true}` 列出 Efficient-Large-Model/Open-H3-Regenerate-2K 的固定修訂版本，下載缺失內容（合併後的 FP32 LoRA，約 12.5 GB；latent 放大器，691 MB；許可證檔案；支援斷點續傳；如果 LoRA 資料夾中沒有記錄修訂版本的副本，還包括 LightX2V Turbo v1.2，1.4 GB），按該修訂版本校驗每個檔案的 SHA-256（不一致的檔案會被刪除並在 `setup` 中列出檔名），從合併 LoRA 中單獨提取精修部分（rank 0–383）為 BF16（`extracting`，約 4.2 GB），刪除合併檔案並寫入記錄。返回 `{"ok", "setup"}`；未確認時 `400`，已在執行時 `409`。對於 `openH3`，`GET /api/upscalers` 會報告 `model_directory`、`model_installed`、`license_accepted`、`setup`（包括 `extracting`）、`revision`、`declared_license`（MiniMax H3 Community License）、`verified`、`verified_at`、`turbo`（它使用的 Turbo 檔案）和 `max_pixels`。在 `GET /api/upscalers` 中，`openH3` 還會以 `strengths`（`id`、`label`、`sigmas`）和 `default_strength` 列出它支援的強度。 |
| `GET` | `/api/text-encoders` | 可用於生成影片的文字編碼器：`standard`（H3 自帶的 Qwen3-VL-32B，位於模型資料夾中）以及輕量編碼器 `qwen3vl-4b`、`qwen3vl-4b-4layer`、`qwen3vl-2b`、`qwen3.5-9b`、`qwen3.5-9b-mlx4`。輕量編碼器不支援續接、拼接片段或強制音訊；它們支援首幀和尾幀、圖像參考和 RefMod（不支援參考影片或音訊），並能為 MiniMax H3 Image 提供圖像參考。每項包含 `id`、`label`、`ready`、`selected`、`takes_images` 和 `text_to_video_only`（即 `takes_images` 的反面）；輕量編碼器還包含 `download_bytes`、`missing_bytes` 和 `components`（`repo`、`revision`、`directory`、`present`、`verified`、`bytes`：它下載的倉庫及其固定修訂版本）。頂層：`selected`、`directory`（存放位置）、`setup`（`idle`、`listing`、`downloading`、`verifying`、`failed: …`、`done`）、`setup_id`、`license_accepted` 和 `license_notice`。 |
| `POST` | `/api/text-encoders/setup` | `{"id", "confirm_license": true}` 啟動該輕量編碼器對應的面板按鈕操作：列出固定修訂版本，下載缺失內容（支援斷點續傳），按應用的記錄校驗每個檔案的 SHA-256（不一致的檔案會被刪除並在 `setup` 中列出檔名），並在檔案旁寫入記錄。返回 `{"ok", "setup"}`；`id` 不是上述之一或未確認時 `400`，另一個設定正在進行時 `409`。可在 `GET /api/text-encoders` 中跟蹤 `setup`。 |
| `GET` | `/api/project` | 開啟的項目：名稱、路徑、`untitled`（視窗的未命名項目，儲存前存放於 Application Support/H3MacPi/UntitledProjects；0.9 及更早版本的項目仍留在 Untitled）、數量，以及其中的影片（file、seed、完成時間、生成時間、`continued_from`、`can_continue`，拼接影片還有 `joined_clips` / `planned_clips`；`source_image` 是影片首幀所對應項目圖像的 `asset_id`）。靜態圖像位於 `images` 下（file、path、`asset_id`、`width`、`height`、完成時間、從檔案匯入時的 `imported_from`、`has_latent`；生成的圖像還有 `seed`、`prompt` 和生成時間；由編輯生成的圖像還有 `references`，即按順序構成它的圖片：`file`、`source_image`（該圖片對應的項目圖像的 `asset_id`）、編碼時的 `width` 和 `height`，以及 `used_latent`），並帶有 `importing_images` 和 `displayed_image`（預覽中的那張）。 |
| `POST` | `/api/project/new` | `{"name", "directory"?}` 按當前表單建立項目（預設目錄 `~/Movies/H3MacPi`）並開啟它。 |
| `POST` | `/api/project/open` | `{"path"}` 開啟項目資料夾；表單會載入其儲存的狀態。 |
| `POST` | `/api/project/close` | 關閉項目。視窗會繼續使用一個新的未命名項目（`{"ok": true, "untitled": true}`）；不含任何影片或圖像的未命名項目會被刪除。 |
| `POST` | `/api/project/save` | `{"name", "directory"?}` 為開啟的未命名項目命名：其資料夾（包含所有影片、記錄和 latent）會移動到 `directory/name`（預設目錄 `~/Movies/H3MacPi`），項目隨後採用該名稱。移動完成後返回項目；項目已有名稱或資料夾已存在時 `400`，生成、放大、匯入、匯出或另一次移動正在執行時 `409`。 |
| `POST` | `/api/project/move-video` | `{"video", "project"}` 將該影片移動到項目資料夾 `project`：其記錄和 latent 隨之移動，拼接生成時其片段資料夾（`chains/<name>`）也一起移動；記錄所用的輸入檔案會被複制到該項目的 `references` 中，已佔用的名稱會得到 `-2`、`-3`…… 移動完成後返回 `{"ok", "project", "video"}`（它在該項目中的名稱）；如果目標不是項目，或與當前項目相同，返回 `400` 並說明原因，正在寫入檔案時 `409`。 |
| `POST` | `/api/project/restore` | `{"video"}` 將該影片的請求放入表單，並固定其種子。 |
| `POST` | `/api/project/use-as-reference` | `{"video"}` 將該影片作為參考影片新增到表單。 |
| `POST` | `/api/project/delete-video` | `{"video"}` 將該影片及其記錄移到廢紙簍。 |
| `POST` | `/api/project/join` | `{"video"}` 將以該影片結尾的續接鏈拼接為項目中的 `<name>_joined.mp4`，並附帶記錄（對每段承接部分做交叉淡化），完成後返回 `{"path", "clips"}`。 |
| `POST` | `/api/project/upscale-video` | `{"video", "upscaler"?, "scale"?, "strength"?}` 為該項目的影片製作放大副本（2x 時為 `<name>_x2.mp4`，聲音和後設資料保持原樣）；`scale` 是最多兩位小數的數字（預設 2）。AI 放大器從 1 開始（尺寸不變，重新繪製），`standard` 和 `metalFX` 從 1.1 開始，後兩者最大到 8，其他最大到 4，影片某一邊達到 4096 像素、GPU 記憶體上限或 Open-H3 的 1344x768 限制時會更早停止；超過時返回 `400` 並說明範圍。`upscaler` 為 `standard`（預設：高質量縮放，輸出尺寸與 ×2 相同）、`metalFX`（MetalFX 空間縮放）、`realESRGANGeneral` 或 `realESRGANAnime`（Real-ESRGAN AI 放大，已內建）、`swiftVR`（SwiftVR 單步 AI 影片超解析度；僅在權重已安裝並轉換後可用，見 plans/UPSCALE_PLAN.md），或 `swiftVRFourX`（同一模型以 4x 修復，幀較大時採用重疊分塊，再將幀縮小到所選 scale：更柔和、更忠實於源，耗時約為五倍）。`seedVR2` 使用 SeedVR2-3B 逐幀處理（細節最多，但速度也慢得多；僅在權重安裝後可用；實驗性）；`seedVR2Video` 是同一模型以 17 幀為視窗、視窗間共享 5 個交叉淡化幀（閃爍更少，耗時約兩倍，24 GB Mac 上最高 1920×1088；實驗性）。`openH3` 是 Open-H3 重生成：影片的 latent 會被加寬，再由 H3 自身分兩到三步重新繪製；`strength` 選擇重繪程度：`light`（預設，σ 0.4）、`medium`（σ 0.7）或 `strong`（σ 0.909，源方案），對其他放大器則返回 `400`；尺寸會取整到 H3 的 1344×768 限制以內，只有帶 latent 檔案的生成影片才符合條件，僅在 `GET /api/upscalers` 報告 `model_installed` 時可用，無法處理的影片或倍數會返回 `400` 及原因（實驗性）。立即返回 `{"video"}`，即新影片將要使用的名稱；如果某一邊會超過 4096 像素則 `400`，另一個放大正在執行，或對於 `swiftVR`、`seedVR2` 和 `seedVR2Video`，生成、快取構建或匯入正在執行（它們需要獨佔 GPU）時 `409`。`GET /api/status`（以及 `GET /api/project`）會報告 `upscaling_video`、`upscale_progress`（0-1）和 `message`。 |
| `POST` | `/api/upscale-file` | `{"path", "output", "upscaler"?, "scale"?}` 將任意影片檔案放大後寫入 `output`（一個 `.mp4` 路徑），使用相同的放大器和縮放範圍。影片會先寫入 `output` 旁的隱藏檔案，完成後再替換，因此放大失敗或被取消時，現有 `output` 保持不變；`output` 指向輸入檔案本身（包括透過 `..`、符號連結或硬連結）時返回 `400`。其他站點的網頁傳送該請求時返回 `403`（外部 `Origin`，或 `Sec-Fetch-Site: cross-site` / `same-site`）；指令碼和 `curl` 不受影響。`409` 情況同上。立即返回；進度和結果同上。 |
| `POST` | `/api/upscale/cancel` | 停止當前正在執行的放大；未完成的檔案會被刪除。沒有在執行時 `409`。 |
| `POST` | `/api/project/import-video` | `{"path", "size_profile"?, "carry_frames"?, "crop_position"?}` 把在別處製作的影片匯入開啟的項目，以便續接：將其轉換為最接近原始尺寸的解析度（`"size_profile": "current"` 保持表單的尺寸，給出尺寸名稱則採用該尺寸）和 24 fps，並把表單設定為從它續接；`carry_frames`（22、39 或 56；預設 22）是承接其結尾的長度；`crop_position`（`[x, y]`，各 0-1；預設 `[0.5, 0.5]`）指定寬高比不同而需要裁掉一部分時，保留部分所在的位置（`[0, 0.5]` 表示保留左側）。立即返回 `{"video"}`，即新影片將要使用的名稱；轉換完成後會由 `GET /api/project` 列出，並可作為 `continue_from` 使用。 |
| `POST` | `/api/kind` | `{"kind": "video" \| "image"}` 切換創作面板生成的內容。兩側各自保留自己的提示詞和設定。 |
| `POST` | `/api/project/import-image` | `{"path"}` 或 `{"paths": [...]}` 將圖像檔案作為靜態圖像匯入開啟的項目（項目資料夾中的 `images/`；沒有開啟項目時會新建一個未命名項目）。PNG 檔案原樣保留；其他格式會轉換為 PNG 並校正方向，同時保留其攜帶的後設資料。每張圖像都會獲得一條記錄，註明其來原始檔，且不會被標記為 AI 生成。立即返回 `{"ok", "count"}`；匯入完成後 `GET /api/project` 會列出這些圖像（執行中為 `importing_images`，某個檔案無法讀取時在 `message` 中說明）。 |
| `POST` | `/api/project/show-image` | `{"image"}` 在預覽中顯示該圖像（`GET /api/project` 中 `images` 下的檔名）。 |
| `POST` | `/api/window/show` | `{"panel"}` 在視窗中彈出一個面板——`"advanced_settings"`（配合 `"section"`：標籤頁，`"basic"`、`"speed"` 或 `"lora"`），或 `"model_manager"`（配合 `"section"`：`"models"`、`"images"`、`"loras"`、`"refmods"` 或 `"upscalers"`）——或 `"text_encoder_setup"`（配合 `"section"`：`GET /api/text-encoders` 中的某個輕量文字編碼器），或 `"model_download"`（模型下載嚮導；配合 `"section"`：`GET /api/text-encoders` 中的某個輕量文字編碼器時，開啟時不帶標準文字編碼器，並選中該編碼器）——或收起這些面板（`"none"`）。供需要擷取視窗畫面的指令碼使用。 |
| `POST` | `/api/project/use-image` | `{"image", "as"}` 將該圖像交給影片表單而不生成：`"as": "first_frame"` 以它為起點生成影片（如果影片提示詞為空，會改用圖像的提示詞），`"last_frame"` 以它結尾，`"reference"` 將其新增為參考圖像（當前模型沒有 Ref2VA 時，回覆會帶有 `warning`）。創作面板會切換到影片；圖像會像其他輸入一樣被複制到項目的 `references`，並附帶其記錄。若要改為圖像編輯：`"edit"` 使該圖像成為圖像表單的唯一參考，尺寸使用圖像自身的尺寸（空白的圖像提示詞會以 `Edit <Picture 1>. ` 開頭），`"edit_reference"` 將其新增到圖像表單的參考中；創作面板會切換到圖像。 |
| `POST` | `/api/project/delete-image` | `{"image"}` 將該圖像、其記錄和 latent 移到廢紙簍。 |
| `POST` | `/api/project/upscale-image` | `{"image", "method"?, "factor"?, "strength"?}` 放大：為該圖像製作更大的副本，作為新的項目圖像。`method` 為 `redraw`（預設：由正在使用的圖像模型重新繪製；它作為圖像生成執行，可透過 `GET /api/status` 的 `generating_image` 和進度預覽檢視），或 `standard`、`metalFX`、`realESRGANGeneral`、`realESRGANAnime`、`swiftVR`、`swiftVRFourX`、`seedVR2`（作為放大執行，可透過 `GET /api/project` 的 `upscaling_video` 和 `upscale_progress` 檢視；`POST /api/upscale/cancel` 可停止它）。`factor` 為 1 到 8（預設 2；重繪最高約 800 萬像素，其他方法最高為單邊 4096 像素）；`strength` 是重繪的 `gentle`、`standard`（預設）或 `strong`。啟動後返回 `202`；無法啟動時返回 `400` 或 `409` 及原因。新圖像的記錄帶有 `upscaledFrom`、`upscaler` 和 `upscaleFactor`（重繪還帶 `upscaleStrength`）。 |
| `POST` | `/api/project/move-image` | `{"image", "project"}` 將該圖像連同其記錄和 latent 移動到項目資料夾 `project`（已佔用的名稱會得到 `-2`、`-3`……）。移動完成後返回 `{"ok", "project", "image"}`；否則返回 `400` 並說明原因，正在寫入檔案時 `409`。 |

`POST /api/generate` 的請求體欄位，除 `prompt` 外均為可選：

| 欄位 | 預設值 | 說明 |
|---|---|---|
| `prompt` | — | 必填。 |
| `size_profile` | `"square"` | 一個預設 `<shape>-<size>`，其中 shape 為 `square`、`landscape` 或 `portrait`，size 為 `small`、`medium` 或 `large`；再加 `-x2` 表示輸出放大 2 倍（例如 `landscape-large-x2`：960x544 放大到 1920x1088）；也可以用 `custom-<W>x<H>` / `custom-<W>x<H>-x2` 指定最終尺寸為 W x H（32 的倍數，帶 `-x2` 時為 64 的倍數，此時以一半尺寸生成）；生成尺寸最多 600,000 像素，每邊 256-1344。舊名稱 `smallSquare`、`square`、`landscapeNative`、`landscapeUpscaled`、`portraitNative` 和 `portraitUpscaled` 仍然可用，分別對應小/中預設（參見 [GenerationModels.swift](../native/H3MacPi/Sources/H3MacPi/GenerationModels.swift) 中的 `SizeProfile`）。 |
| `seconds` | `5` | 1–15。 |
| `steps` | `20`，或第一個啟用的 Turbo LoRA 的推薦步數；使用 HyperFlow H3 Flash 模型時為 `6` | 2–40；當前模型為 HyperFlow H3 Flash（[GGUF](GGUF.md#hyperflow-h3-flash)）時為 4、6 或 8。該模型還會在以下情況返回 `400` 並說明原因：使用 LoRA、選擇 `quality` 以外的速度預設、`reuse` 不為 1、`dit_layers` 不為 50、`sampler: "renoise"`，或 `audio_shift` 不為 3。 |
| `reuse` | `2` | 1–3。更快的速度模式無論此值為何都以 1 執行。 |
| `compute_mode` | 應用針對此 GPU 的預設值 | `attentionCache`、`resident` 或 `ssdStreaming`。 |
| `speed_mode` | `"quality"` | `quality`、`fast` 或 `fastest`（見[速度模式](TECHNICAL.md#speed-modes)）。 |
| `dit_layers` | `50` | 35–50。較少的塊可能破壞音訊。 |
| `dit_layer_order` | `"hyperflow"` | 層數低於 50 時優先省略哪些塊：`hyperflow` 或 `h3tiny`（見[速度模式](TECHNICAL.md#speed-modes)）。僅 HyperFlow H3 Flash 模型支援 `hyperflow`。 |
| `fast_attention` | `false` | `true` 時啟用[快速模式](TECHNICAL.md#fast-mode-experimental)（高階設定中 Attention 下的 Fast (int8)）；不可用時返回 `400`。 |
| `sol_attention` | `false` | `true` 時啟用 [Sol-Attn](TECHNICAL.md#sol-attn-experimental)（Attention 下的 Sol-Attn (sparse)）；不能與 `fast_attention` 同時使用（會返回 `400`）；不可用時返回 `400`。 |
| `sol_tau` | `0.5` | Sol-Attn 的稀疏度：`0.5`（Faster）或 `1.0`（Fastest）。 |
| `text_encoder` | `"standard"` | `standard`（H3 自帶）或 `GET /api/text-encoders` 中的輕量文字編碼器（`qwen3vl-4b`、`qwen3vl-4b-4layer`、`qwen3vl-2b`、`qwen3.5-9b`、`qwen3.5-9b-mlx4`），前提是它已設定好並支援所需功能（`takes_images`）——否則返回 `409` 並說明原因。會隨影片一起記錄。 |
| `seed` | 隨機 | 0–18446744073709551615，可以是數字或十進位制字串（對於 JSON 數字為 double 的客戶端，字串能保持大種子精確）。 |
| `first_frame_path` / `last_frame_path` | 無 | FL2VA 錨點；不能與 `reference_paths` 同時使用。 |
| `frame_latents` | `false` | `true` 時，對於生成時使用首幀/尾幀圖像的片段，直接使用這些圖像的 latent 作為條件，而不是重新編碼圖像——僅適用於在此生成的圖像（或其在項目 `references` 中的副本），且尺寸必須正好是片段生成的畫布；其他幀照常編碼。這樣可跳過 VAE 編碼（768x768 時約 6 秒），但不會讓首幀更貼近原圖；實驗性功能。 |
| `seconds` / `chained` / `chain_clip_seconds` | `5` / `false` / `7` | 1-15 秒可在一次生成中完成；16-90 秒（或帶 `"chained": true` 的 15 秒）透過拼接生成，由 5 或 7 秒的片段合成一個拼接影片。拼接長度需要開啟的項目，且 `count` 為 1。 |
| `clip_prompts` | 無 | 僅用於拼接生成：字串陣列，按順序每個片段一項，每項追加在該片段的 `prompt` 之後（空字串或缺少對應條目時只使用 `prompt`）。 |
| `clip_references` | 無 | 僅用於帶參考圖像的拼接生成：一個 true/false 陣列，按順序每個片段一項，表示該片段是否使用參考圖像（缺少的條目表示使用）。 |
| `clips` | 無 | 自定義片段：物件陣列，每個片段一項：`seconds`（3-15；預設 7）、`prompt`（追加在 `prompt` 之後），從第二個片段起還有 `images`（`same` / `references` / `frames`）、`reference_paths`、`first_frame_path`（片段從它開始，以硬切拼接）、`last_frame_path`、`audio`（`carry_on` / `file` / `none`）、`audio_path`、`audio_offset`。第一個片段使用請求自身的圖像和口型同步。需要開啟的項目。 |
| `continue_from` | 無 | 開啟項目中的某個影片（`GET /api/project` 中的檔名），用於續接：承接其最後 22 幀及聲音。需要相同尺寸；不能與首幀/尾幀同時使用（參考可以）。放大副本會按原始影片的尺寸續接，隨後新片段也會以同樣方式放大為續接它的副本（該過程執行時，`GET /api/status` 中會出現 `upscaling_video`）；不能與拼接長度同時使用。 |
| `forced_audio_path` / `forced_audio_offset` | 無 / `0` | 口型同步：從 `forced_audio_offset` 秒開始，將該檔案的音訊（音訊檔案或影片的音軌）作為音軌保留，畫面按此生成以匹配，輸出本身攜帶這段音訊。適用於所有創作方式。 |
| `reference_paths` | `[]` | 有序的 Ref2VA 參考；每個路徑會自動識別圖像/影片/音訊，`.safetensors` 路徑為 RefMod（儲存的參考 latent，見 `GET /api/refmods`）。條目也可以是物件 `{"path", "strength"?, "member"?}`，用於 RefMod：`strength` 大於 0 且至多 1（預設 1），`member` 是 bundle 中從 0 開始的成員（必須指定 bundle；單 latent 檔案預設為 `-1`）。如果包含任何音訊路徑，則至少需要一個圖像、影片或 RefMod。 |
| `loras` | `[]` | 此任務的 LoRA 棧：`GET /api/loras` 中的名稱，或 `{"name": ..., "strength": 0.8}` 物件（`strength` 會乘以介面卡訓練時的縮放係數；省略則保留條目儲存的強度）。物件還可以設定 `"sampler"`（`"auto"`、`"euler"`、`"renoise"`）和 `"audio_shift"`（0 = auto）；與 `strength` 一樣，這些值會儲存到條目。省略 `loras` 表示不使用 LoRA，即使視窗中已開啟一些。棧中有 pi-H3 介面卡時（Lakonik/pi-H3：`pi_h3_*_dwd_adapter_int8_convrot.safetensors`，或 `pi_h3_*_adapter/diffusion_pytorch_model.safetensors`，按其資料夾名稱列出），`steps` 必須是介面卡自己的步數，2 或 4（其條目中的推薦步數，由檔名給出）——其他值會在生成開始前返回 `409` 並說明原因——並且不使用 `speed_mode` 和 `reuse`：每一步都完整計算，影片記錄中為 `quality` 和 reuse 1。 |
| `sampler` / `audio_shift` | 來自 LoRA | 僅為此任務覆蓋[步數規則和音訊偏移](TECHNICAL.md#step-rule-and-audio-shift)（`"auto"`、`"euler"`、`"renoise"`；0 = auto），例如用於 A/B 測試。 |
| `lora_name` / `lora_scale` | 無 | `loras` 的舊版單 LoRA 形式；給出 `loras` 時忽略。 |
| `count` | `1` | 連續生成 1–20 個不同種子的影片；大於 1 需要開啟的項目。 |
| `from_form` | `false` | `true` 表示按表單當前狀態生成（例如在 `/api/project/restore` 之後）；只能同時提供 `count`（和 `kind`）。 |
| `kind` | `"video"` | 要生成的內容。`"image"` 使用當前圖像模型生成靜態圖像，並接受自己更小的請求體：`prompt`（必填）、`image_size`（`<width>x<height>`，每邊為 256 到 4096 之間 32 的倍數——與應用中“自定義…”的尺寸相同——或預設名稱，如 `square-standard`、`landscape-large`、`portrait-standard` 或 `square-xl`；預設使用表單的）、`seed` 和 `count`（1–20；第一張圖像使用 `seed`，其餘自行抽取）。`references` 使其成為編輯：最多 16 張圖片的陣列——可以是完整路徑的圖像檔案，也可以是開啟項目中的圖像（用 `GET /api/project` 列出的檔名）——提示詞按該順序稱它們為 `<Picture 1>`、`<Picture 2>`、……（例如 `Edit <Picture 1>. Replace the cup with the bird from <Picture 2>. Keep everything else.`）；外部檔案會先複製到項目的 `references`。一張圖片的長邊最多是其短邊的 12.25 倍，文字編碼器總共接受 16384 個 token——一張正方形圖片約 1024 個，因此大約能放十五張；放不下的編輯（受上述 token 限制，或受此 Mac 的記憶體限制）會在啟動時被拒絕並說明原因。沒有 `references` 時，圖像僅根據提示詞生成，無論表單中有什麼。`reference_short_edge`（512–2048；預設 1024）是圖像模型編碼參考圖時使用的短邊尺寸——較小的圖片會放大到 1024，2048 可保留大圖片的細節，但耗時數倍。`reference_latents`（`true`/`false`；預設 `true`）讓在此生成的參考圖使用其 latent——按自身尺寸使用，前提是檔案自那以後未變——而不是重新編碼圖片；`false` 會編碼每個參考。`text_encoder`（預設 `standard`，即從影片模型共享的 Qwen3-VL-32B）為 MiniMax H3 Image 選擇 `GET /api/text-encoders` 中的輕量文字編碼器（不適用於 P-H3-Image）；帶 `references` 時只能使用 `qwen3.5-9b` 和 `qwen3.5-9b-mlx4`，它們能讀取圖片。它會作為表單設定保留（`GET /api/status`、`form.image.text_encoder`），並儲存在每張圖像的記錄中。圖像會進入開啟的項目（沒有開啟項目時會新建一個未命名項目），每張都有記錄和 latent，並由 `GET /api/project` 列出；沒有註冊圖像模型時返回 `409` 並說明原因。不帶 `kind` 的請求生成影片，並將創作面板切換到影片。 |

超出範圍的值或型別錯誤的值（例如需要整數時傳入 `true`、`"5"` 或 `2.5`）會返回 `400` 並說明允許範圍；不會靜默鉗制或取整。

```sh
TOKEN_FILE="$HOME/Library/Application Support/H3MacPi/api-token"

printf 'Authorization: Bearer %s\n' "$(cat "$TOKEN_FILE")" |
  curl -X POST http://127.0.0.1:8420/api/generate -H @- -H "Content-Type: application/json" -d '{
  "prompt": "A red fox walks through fresh snow in a pine forest.",
  "size_profile": "square", "seconds": 5, "steps": 20
}'

printf 'Authorization: Bearer %s\n' "$(cat "$TOKEN_FILE")" | curl -H @- http://127.0.0.1:8420/api/status
printf 'Authorization: Bearer %s\n' "$(cat "$TOKEN_FILE")" | curl -H @- http://127.0.0.1:8420/api/result/video -o fox.mp4
```

這樣標準輸入就會攜帶該頭，因此儲存在檔案中的請求體可以用 `-d @file` 傳送：

```sh
TOKEN_FILE="$HOME/Library/Application Support/H3MacPi/api-token"
printf 'Authorization: Bearer %s\n' "$(cat "$TOKEN_FILE")" |
  curl -X POST http://127.0.0.1:8420/api/generate -H @- -H "Content-Type: application/json" -d @request.json
```

### 從其他裝置訪問

除非開啟 **常規設定 > 允許同一網路中的其他裝置使用 API**，否則 API 只監聽 `127.0.0.1`。開啟後，它也會在 Mac 的網路地址上響應——設定中會列出這些地址，例如 `http://192.168.1.5:8420` 和 `http://<name>.local:8420`——因此同一網路上的其他 Mac 或手機可以用相同的 token 訪問。開啟期間，token 會跨啟動保留（其他裝置無法讀取 token 檔案）；關閉時會更換 token，之前交給其他裝置的 token 隨即失效。macOS 可能會詢問一次是否允許 H3MacPi 接受傳入連線。

流量是未加密的明文 HTTP：同一網路上的任何裝置都能在傳輸過程中讀取 token、提示詞和影片。請僅在可信的網路上使用，例如家庭網路；在其他環境中，應透過 SSH 隧道訪問 Mac（`ssh -L 8420:127.0.0.1:8420 <user>@<mac>.local`，並開啟遠端登入），這樣 API 仍只監聽 `127.0.0.1`。請求中的路徑指的是執行 H3MacPi 的那臺 Mac 上的路徑。單個連線傳送請求最長可能耗時 30 秒，請求體最大 1 MB，伺服器最多同時處理 32 個連線。

## 共享 GPU（H3 Prompt Studio 的本地 LLM）

H3MacPi 與 H3 Prompt Studio 的本地 LLM（`h3_llm_worker`）透過 `~/Library/Application Support/H3MacPi/gpu.lock` 上的 `flock(2)` 共享 GPU。worker 在載入權重前以獨佔方式獲取該鎖，並一直持有到退出；H3MacPi 在生成、拼接片段、放大或製作 RefMod 時以共享方式持有該鎖（其視窗之間不會互相阻塞）。worker 持有鎖時，H3MacPi 不會啟動生成、放大或 RefMod，並會說明原因（透過 API 返回 `409`，`POST /api/validate` 返回 `problems`）；H3MacPi 持有鎖時，worker 不會載入，並以 `gpu_busy` 退出。如果任一程序死亡，核心會釋放鎖。檔案內容（worker 的 `pid` 等）只說明誰持有它。
