# H3MacPi 網站：釋出與更新

[English](website-maintenance.en.md) | 簡體中文 | [繁體中文](website-maintenance.zh-HK.md)

GitHub Pages 網站位於 `docs/`：四個靜態 HTML 頁面、一個 CSS 檔案、一個
小指令碼和媒體資源。沒有構建步驟，沒有分析統計，頁面載入時不發出外部請求
（YouTube 及其他外部頁面只是普通連結）。

```
docs/
  index.html              top page (#examples #features #requirements #flow #performance #download)
  getting-started.html    #install #models #compute #first-video
  guide.html              #images #projects #speed #size #prompts #lora #advanced
  image.html              still images (v0.10.0): #examples #models #setup #make
                          #edit #video #time #license
  image-compare.html      side-by-side comparisons (not in the top nav; linked from
                          image.html #models): #models #upscale #choose #how;
                          panels driven by assets/js/image-compare.js
  settings.html           高階設定說明, in dialog order: #overview #size #steps
                          #compute #speed #reuse #layers #seed #lora #presets
                          (not in the top nav; linked from the guide TOC and #speed)
  faq.html                #model-not-found #slow #download #fast-mode #saved
                          #project-required #old-mac #gatekeeper #update #report #license
  en/                     English versions of the five pages, same file names and
                          the same anchors; assets are shared via ../assets/
  assets/css/style.css
  assets/js/main.js       copy buttons only
  assets/images/          app-window.jpg, app-composer.jpg, app-lora.jpg, app-advanced.jpg, og-image.jpg, icons
  assets/video/           ex1-3.mp4 and posters
  assets/image/           still-image examples (teapot, teapot-edit, fisherman, crop)
  .nojekyll  robots.txt  sitemap.xml
plans/website-facts.md    sources for every number and UI name (not published)
plans/note-handoff.md     brief for the note article (not published)
```

站點內所有連結都是相對連結，因此在項目路徑 `/H3MacPi/` 下和本地資料夾中
都能工作。

日語是主語言（`/H3MacPi/`，x-default）；英語位於
`/H3MacPi/en/`。每個頁面都在頁首和頁尾連結對應版本（日語 / English 切換），
並用 `hreflang` 宣告兩者。保持兩者同步：相同的章節、相同的錨點、相同的
數值。英語介面名稱是應用自帶的英文字串（發行版的
`en.lproj/Localizable.strings`），例如 Export Video…、Fast (int8 cache)、
Advanced Settings。`main.js` 根據 `<html lang>` 選擇複製按鈕的提示訊息。

語言重定向（`assets/js/lang.js`，在每個 `<head>` 中最先載入）：瀏覽器首選
語言為日語的訪客會看到日語頁面，其他人看到英語頁面；對應版本來自
`<html>` 上的 `data-alt-href`，並保留 `#anchor`。點選 日語 / English 切換
（連結帶有 `?lang=ja` / `?lang=en`）會把選擇存入 `localStorage`
（`h3c-site-lang`），此後始終優先；僅 `?lang=` 引數本身也會阻止重定向，
因此無需儲存也能切換。爬蟲（user agent 含 bot/crawl/spider/…）不會被
重定向。新增頁面時，請為兩個版本都加上 `data-alt-href`、指令碼標籤，並在
切換連結上加上 `?lang=`。測試時，用無頭 Chrome 加上
`--accept-lang=en-US` / `--accept-lang=ja` 執行（macOS 上 `--lang` 會被忽略）。

## 釋出（首次）

0. 網站 URL 是 `https://qg-hs.github.io/H3MacPi/`，這要求倉庫名為
   **H3MacPi**（Settings → General → Repository name；已從 H3MacPi 更名）。
   GitHub 會重定向舊倉庫 URL（網頁、克隆、發行版下載）；用
   `git remote set-url origin https://github.com/qg-hs/H3MacPi.git`
   更新本地克隆。絕不要再建立名為 H3MacPi 的倉庫，否則重定向會失效。
1. 將站點分支合併到 `main`（站點必須位於 Pages 服務的分支上）。
2. GitHub → 倉庫 **Settings → Pages** → **Build and deployment** →
   Source: **Deploy from a branch** → Branch: **main**，資料夾 **/docs** →
   Save。（靜態站點不需要 Actions 工作流；參見
   https://docs.github.com/en/pages/getting-started-with-github-pages/creating-a-github-pages-site）
3. 首次部署完成後（Settings → Pages 會顯示 URL），開啟
   `https://qg-hs.github.io/H3MacPi/`，檢查四個頁面、影片和複製按鈕。
4. 如果 URL 不同（自定義域名、倉庫更名），請在每個頁面中更新：
   `<link rel="canonical">`、`og:url`、`og:image`；以及
   `robots.txt`、`sitemap.xml`、`website-facts.md`、`note-handoff.md`。
5. 可選：將倉庫的 **About → Website** 設定為站點 URL。

## 本地預覽

站點也必須能在 `/H3MacPi/` 下工作，因此請在該路徑下預覽：

```bash
mkdir -p /tmp/h3c-site && ln -sfn "$PWD/docs" /tmp/h3c-site/H3MacPi
python3 -m http.server 8765 --directory /tmp/h3c-site
```

然後開啟 http://localhost:8765/H3MacPi/。檢查 1440、768
和 390 px 左右的寬度（無橫向滾動）、目錄中的錨點、
帶聲音的影片播放，以及複製按鈕（它需要安全上下文
——localhost 算作安全上下文——否則會回退為選中文字）。

## 新版本釋出時

1. 重新收集事實並更新 `website-facts.md`：發行標籤、
   提交、日期、DMG 名稱和大小（`gh release view --json assets`）、
   `LSMinimumSystemVersion`、發生變化的介面字串（比較
   發行版的 `ja.lproj/Localizable.strings` 與
   `website-facts.md` 中列出的檢視）、若 Hugging Face 倉庫
   有變化則更新模型大小。
2. 只描述發行版包含的內容，不要描述 `main`。
3. 更新版本文字：index.html（#download 段落和帶 DMG 名稱的說明）、
   getting-started.html（#install 第 2 步），以及
   “v0.4.4”的提及（在頁面中搜尋 `0.4.4`）。
4. 如果介面有變化，從發行版應用重新擷取 `app-window.jpg`，
   並替換不再匹配的措辭。
5. 重新執行本地預覽檢查，更新 `sitemap.xml` 中的 `<lastmod>`，
   提交併合併到 `main`。

## 媒體準則

- 生成的示例必須來自 H3MacPi 本身，提示詞、尺寸、長度、
  設定和版本記錄在 `website-facts.md`。
- 影片為網頁重新編碼（H.264 + AAC、`+faststart`），帶控制元件顯示，
  絕不自動播放，帶封面圖並設定 `preload="none"`。
- 截圖是真實視窗（`screencapture -l <window id>`）；絕不偽造
  介面。

### 仍然缺少的截圖

構建網站的智慧體無法操作應用的介面（只能使用
HTTP API），因此未能拍攝這些真實畫面。可用時請新增到
相關章節：

- 首次啟動的下載嚮導（“設定 MiniMax-H3 模型”），空閒和
  下載中 → getting-started.html#models
- 模型管理器 → getting-started.html#models / faq.html#model-not-found
- 高階設定中的“計算方式”和“尺寸”部分 → getting-started.html#compute、
  guide.html#speed、settings.html
- “從圖像”下的“首幀和末幀圖像”和“參考圖像、影片和音訊” → guide.html#images
（en/ 頁面有自己的英語介面截圖 `*-en.jpg`；重拍時請拍兩種語言。用
`open -n H3MacPi.app --args -AppleLanguages "(en)"` 啟動發行版應用以獲得英語介面。）
- “選擇要生成的項目”表單和項目影片列表 → guide.html#projects
