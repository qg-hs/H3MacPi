# H3MacPi 网站：发布与更新

[English](website-maintenance.en.md) | 简体中文 | [繁體中文](website-maintenance.zh-HK.md)

GitHub Pages 网站位于 `docs/`：四个静态 HTML 页面、一个 CSS 文件、一个
小脚本和媒体资源。没有构建步骤，没有分析统计，页面加载时不发出外部请求
（YouTube 及其他外部页面只是普通链接）。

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
  settings.html           高级设置说明, in dialog order: #overview #size #steps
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

站点内所有链接都是相对链接，因此在项目路径 `/H3MacPi/` 下和本地文件夹中
都能工作。

日语是主语言（`/H3MacPi/`，x-default）；英语位于
`/H3MacPi/en/`。每个页面都在页眉和页脚链接对应版本（日语 / English 切换），
并用 `hreflang` 声明两者。保持两者同步：相同的章节、相同的锚点、相同的
数值。英语界面名称是应用自带的英文字符串（发行版的
`en.lproj/Localizable.strings`），例如 Export Video…、Fast (int8 cache)、
Advanced Settings。`main.js` 根据 `<html lang>` 选择复制按钮的提示消息。

语言重定向（`assets/js/lang.js`，在每个 `<head>` 中最先加载）：浏览器首选
语言为日语的访客会看到日语页面，其他人看到英语页面；对应版本来自
`<html>` 上的 `data-alt-href`，并保留 `#anchor`。点击 日语 / English 切换
（链接带有 `?lang=ja` / `?lang=en`）会把选择存入 `localStorage`
（`h3c-site-lang`），此后始终优先；仅 `?lang=` 参数本身也会阻止重定向，
因此无需存储也能切换。爬虫（user agent 含 bot/crawl/spider/…）不会被
重定向。添加页面时，请为两个版本都加上 `data-alt-href`、脚本标签，并在
切换链接上加上 `?lang=`。测试时，用无头 Chrome 加上
`--accept-lang=en-US` / `--accept-lang=ja` 运行（macOS 上 `--lang` 会被忽略）。

## 发布（首次）

0. 网站 URL 是 `https://qg-hs.github.io/H3MacPi/`，这要求仓库名为
   **H3MacPi**（Settings → General → Repository name；已从 H3MacPi 更名）。
   GitHub 会重定向旧仓库 URL（网页、克隆、发行版下载）；用
   `git remote set-url origin https://github.com/qg-hs/H3MacPi.git`
   更新本地克隆。绝不要再创建名为 H3MacPi 的仓库，否则重定向会失效。
1. 将站点分支合并到 `main`（站点必须位于 Pages 服务的分支上）。
2. GitHub → 仓库 **Settings → Pages** → **Build and deployment** →
   Source: **Deploy from a branch** → Branch: **main**，文件夹 **/docs** →
   Save。（静态站点不需要 Actions 工作流；参见
   https://docs.github.com/en/pages/getting-started-with-github-pages/creating-a-github-pages-site）
3. 首次部署完成后（Settings → Pages 会显示 URL），打开
   `https://qg-hs.github.io/H3MacPi/`，检查四个页面、视频和复制按钮。
4. 如果 URL 不同（自定义域名、仓库更名），请在每个页面中更新：
   `<link rel="canonical">`、`og:url`、`og:image`；以及
   `robots.txt`、`sitemap.xml`、`website-facts.md`、`note-handoff.md`。
5. 可选：将仓库的 **About → Website** 设置为站点 URL。

## 本地预览

站点也必须能在 `/H3MacPi/` 下工作，因此请在该路径下预览：

```bash
mkdir -p /tmp/h3c-site && ln -sfn "$PWD/docs" /tmp/h3c-site/H3MacPi
python3 -m http.server 8765 --directory /tmp/h3c-site
```

然后打开 http://localhost:8765/H3MacPi/。检查 1440、768
和 390 px 左右的宽度（无横向滚动）、目录中的锚点、
带声音的视频播放，以及复制按钮（它需要安全上下文
——localhost 算作安全上下文——否则会回退为选中文本）。

## 新版本发布时

1. 重新收集事实并更新 `website-facts.md`：发行标签、
   提交、日期、DMG 名称和大小（`gh release view --json assets`）、
   `LSMinimumSystemVersion`、发生变化的界面字符串（比较
   发行版的 `ja.lproj/Localizable.strings` 与
   `website-facts.md` 中列出的视图）、若 Hugging Face 仓库
   有变化则更新模型大小。
2. 只描述发行版包含的内容，不要描述 `main`。
3. 更新版本文本：index.html（#download 段落和带 DMG 名称的说明）、
   getting-started.html（#install 第 2 步），以及
   “v0.4.4”的提及（在页面中搜索 `0.4.4`）。
4. 如果界面有变化，从发行版应用重新截取 `app-window.jpg`，
   并替换不再匹配的措辞。
5. 重新运行本地预览检查，更新 `sitemap.xml` 中的 `<lastmod>`，
   提交并合并到 `main`。

## 媒体准则

- 生成的示例必须来自 H3MacPi 本身，提示词、尺寸、长度、
  设置和版本记录在 `website-facts.md`。
- 视频为网页重新编码（H.264 + AAC、`+faststart`），带控件显示，
  绝不自动播放，带封面图并设置 `preload="none"`。
- 截图是真实窗口（`screencapture -l <window id>`）；绝不伪造
  界面。

### 仍然缺少的截图

构建网站的智能体无法操作应用的界面（只能使用
HTTP API），因此未能拍摄这些真实画面。可用时请添加到
相关章节：

- 首次启动的下载向导（“设置 MiniMax-H3 模型”），空闲和
  下载中 → getting-started.html#models
- 模型管理器 → getting-started.html#models / faq.html#model-not-found
- 高级设置中的“计算方式”和“尺寸”部分 → getting-started.html#compute、
  guide.html#speed、settings.html
- “从图像”下的“首帧和末帧图像”和“参考图像、视频和音频” → guide.html#images
（en/ 页面有自己的英语界面截图 `*-en.jpg`；重拍时请拍两种语言。用
`open -n H3MacPi.app --args -AppleLanguages "(en)"` 启动发行版应用以获得英语界面。）
- “选择要生成的项目”表单和项目视频列表 → guide.html#projects
