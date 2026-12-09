# H3MacPi 网站：事实与出处

[English](website-facts.en.md) | 简体中文 | [繁體中文](website-facts.zh-HK.md)

GitHub Pages 网站（`docs/`）所依赖的数值与界面名称，以及各自的出处。
新版本一旦改动其中任何一项，请先更新本文件，再更新页面（参见
`website-maintenance.md`）。

- 确认日期：2026-10-14
- 介绍的版本：**v0.5.0**（最新发行版；发布于 2026-10-16）。
  v0.5.0 新增了连接生成（长度菜单：单次生成 1-15 秒、连接 15 秒、
  20/30/45/60/90 秒、自定义 1-90 秒；高级设置中的“连接生成的单段长度”
  约 7 秒（175 帧，默认）／约 5 秒（124）；22 帧重叠；连接后的视频以
  “连接后的视频（n 段、x 秒）”列出，片段位于 chains/<name>/）、
  继续此视频、配合音频（口型同步）、整批进度（共 n 段中的第 k 段、
  整体剩余/预计完成），以及 LoRA 文件夹（Application Support/H3MacPi/LoRA）。
  网站已在指南中记录这些内容：#lipsync（配合音频…；从第几秒开始；音频短于
  视频 → 静音，起点超过结尾 → 报错；建议中及以上）、#continue（继续 /
  更多 → 继续此视频 / 连接并导出 /
  连接至此并导出；文字模式、相同尺寸、种子不固定、约 +20%：
  364 对 446 秒）、#chain；设置 #chain；首页功能 6 项。耗时：在 24 GB 的 M5 上，
  横版中等尺寸每输出一秒约 105 秒（README）。更早的：
  v0.4.6（2026-10-14）为 DMAD 等少步 LoRA 增加了 re-noise 步进规则，并在
  模型管理器中为每个 LoRA 提供步进规则（自动 / Euler /
  re-noise（LCM 方式））和音频偏移；自动仅遵循文件元数据。
  它还会在后台读取 LoRA 头信息（macOS 请求“文稿”文件夹访问权限时不会卡住）。
  v0.4.7 把这两个控件移到单独一行（0.4.6 会把该行的菜单挤到表单边缘）；
  生成部分不变。其他画面未变，因此标注“v0.4.4 的实际画面”的说明仍然成立。
- 标签提交：v0.5.0 `920203c`（v0.4.7 `3b5a145`，v0.4.6 `5b91b98`）
- 仓库：为使用站点 URL `https://qg-hs.github.io/H3MacPi/`，已从
  `H3MacPi` 更名为 `H3MacPi`（2026-10-10 决定）；站点链接到
  `github.com/qg-hs/H3MacPi`。旧 URL 由 GitHub 重定向。
- 确认时的 `main`：v0.5.0 标签加上仅与站点相关的提交；未描述任何仅存在于
  main 的内容。

## 语言

日语位于 `/H3MacPi/`（主语言，x-default），英语位于 `/H3MacPi/en/`
（2026-10-11 添加）。英语界面名称取自 v0.4.4 的
`en.lproj/Localizable.strings`（例如 Export Video…、Fast (int8 cache)、
Advanced Settings、Model Manager、Check Size…）。英语页面使用
英语界面截图（`app-window-en.jpg`、`app-composer-en.jpg`）：从 DMG 启动
v0.4.4 应用并加上 `-AppleLanguages (en)`，重新生成同一个临时项目和示例 3
（种子 7，相同设置；本次运行 5:58），于 2026-10-11 拍摄，当时 macOS 处于
浅色外观（日语截图是深色）。英语下计数标签显示为“×1”。`og-image-en.jpg`
是英语分享图。

## 分发

| 项目 | 值 | 出处 |
|---|---|---|
| DMG | `H3MacPi-0.5.0.dmg`，19,144,266 字节（约 19.1 MB），sha256 c6d30216…3b022e7cad | 本地构建，已上传至 v0.5.0 |
| 直接 URL | https://github.com/qg-hs/H3MacPi/releases/download/v0.5.0/H3MacPi-0.5.0.dmg | 同上 |
| 站点链接目标 | https://github.com/qg-hs/H3MacPi/releases/latest（按钮上不使用特定版本的链接） | |
| 签名 | Developer ID，已公证并附加公证票据；`spctl` 对 DMG 及其内部的应用报告“Notarized Developer ID” | 2026-10-16 确认（v0.5.0：`stapler validate`、对 DMG 和应用执行 `spctl`，CFBundleShortVersionString 0.5.0 / build 12，minos 15.0） |
| 安装 | 打开 DMG，将 H3MacPi 拖入“应用程序” | |
| 最低 macOS | 15.0（v0.4.4 的 Info.plist 中的 `LSMinimumSystemVersion`）。0.4.3 及更早版本的发行说明写的是 13，这是错误的（引擎使用 macOS 15 的 MPSGraph SDPA、macOS 14 的 BF16） | v0.4.4 的 `native/H3MacPi/Packaging/Info.plist`、发行说明 |
| CPU | 仅 Apple Silicon（arm64 构建） | |
| 使用 DMG 不需要 Python / PyTorch / FFmpeg / Xcode CLT | README 的运行要求（CLT 仅用于从源码构建） | `README.md` |

## 硬件与内存

- M5 级别 GPU（Metal 4 硬件张量单元）：启用“高速（int8 缓存）”计算方式和
  “高速模式（实验性）”（`h3_fast_attention_available()`：已链接 ccv，且
  GPU 具备神经矩阵加速器）。DMG 链接了 ccv。
- 其他 Apple Silicon：应用默认选择“省内存（SSD 流式加载）”
  （`defaultComputeMode`）；“常驻”可用。此处未测量速度；网站说明速度会有
  差异，不等同于 M5。
- 内存：仅测量了作者的 M5 / 24 GB。512x512 15 秒可容纳于
  24 GB（在 36 次运行的测试矩阵中，交换空间为 559-715 MiB，README）。未声称
  任何最低内存要求。
- 当物理内存低于 32 GiB（支持 int8 的 GPU）或 64 GiB（其他）时，应用会针对
  “常驻”发出警告（`isLowMemoryForResident`）。

## 模型与磁盘

| 项目 | 值 | 出处 |
|---|---|---|
| 模型 | Hugging Face 上的 MiniMaxAI/MiniMax-H3 | |
| FL2VA | 81 个文件，144,051,182,625 字节 = 144.1 GB = 134.16 GiB | HF API tree，2026-10-10，无分页 |
| Ref2VA | 81 个文件，144,051,182,613 字节 | 同上 |
| 两者 | 约 288.1 GB = 268.32 GiB | |
| 应用显示 | `formatGB` 除以 1,073,741,824，但显示为“GB”，因此 FL2VA 显示约“134.2GB”；空闲文本写着“仅 FL2VA 约 130GB，包含 Ref2VA 约 260GB” | `ModelDownloadWizardView.swift` |
| int8 缓存 | 每个 transformer 19,279,769,664 字节（约 19.3 GB，17.96 GiB）；FL2VA 和 Ref2VA 各自需要独立缓存 | 开发 Mac 上的 `~/models/cache/*.cache` |
| 缓存位置 | `~/Library/Application Support/H3MacPi/cache/<model id>/`（始终位于内部磁盘；首个模型的旧路径） | `attentionCacheDirectory` |
| 默认下载文件夹 | `~/Library/Application Support/H3MacPi/MiniMax-H3`；“更改…”选择文件夹并追加 `/MiniMax-H3` | `defaultH3ModelDownloadPath`、向导 |
| 续传 | 大小已匹配的文件会跳过；未完成的文件用 Range 请求续传 | `ModelDownloader.swift` |

未使用：旧 note 中的“FL2VA 164GB”。

## 界面名称（v0.4.4，中文）

- 向导标题“设置 MiniMax-H3 模型”；按钮“添加文件夹…”、
  “更改…”，开关“同时包含 Ref2VA（参考图像和视频；大小约翻倍）”，
  “检查大小…” → “共 …GB（… 个文件）。请按‘开始下载’。” →
  “开始下载” → “取消” / “继续下载” → “下载完成。” → “完成”；
  “稍后”关闭向导。在没有模型加载的首次启动时显示。
- 工具栏：项目菜单（文件夹图标，左侧）、“模型管理器”（层叠图标）、
  状态图标：“正在准备模型”（沙漏）/“就绪”（对勾）/
  “未找到模型”（警告）。模型管理器：“添加文件夹…”、
  “下载并添加…”，LoRA“添加…”。
- 编辑器：“从文字” / “从图像”；图片模式“首帧和末帧图像” /
  “参考图像、视频和音频”；“首帧图像”、“同时指定末帧图像…”、“选择文件…”、
  “移除”；标签 形状（横向/方形/竖向）、大小（小/中/大 + “放大 2 倍”）、
  时长（1-15 秒）、数量（1,2,3,4,5,6,8,10,15,20）；生成按钮 ↑、Enter、
  ⌘Return；Shift+Enter 换行。默认：从文字、方形、中 512、5 秒、1 段、
  20 步。
- 高级设置（⌘,）：尺寸（使用自定义尺寸、以一半尺寸生成并放大 2 倍，
  估算“在此 Mac 上的预计时间”）、步数、计算方式（高速（int8 缓存）/
  常驻（大容量内存，无需缓存）/ 省内存（SSD 流式加载），
  “构建缓存…”）、速度（标准（最佳质量）/ 快速 / 最快）、高速模式（实验性）
  （仅在可用时显示）、降噪器复用（reuse）、层数（DiT 块）、
  随机性（每次随机 / 固定）、附加模型（LoRA）。
- 缺少缓存的消息：“尚无 int8 缓存。请在高级设置的‘计算方式’中用
  ‘构建缓存…’创建，或切换到 SSD 流式加载”。
- 结果：“导出视频…”（⌘S，默认位置为“下载”）、“已用设置…”
  （“返回表单”、“保存为预设…”、“以文本形式复制设置”、
  “使用相同种子”）、“用作参考”、“在 Finder 中显示”。
- 项目：“新建项目…”、“保存为项目…”、“打开项目…”、
  “最近项目”、“项目视频和图像…”（行：“显示”、“恢复设置”、
  “用作参考”、“删除…” → “移到废纸篓”）、“关闭项目”。默认
  文件夹 `~/Movies/H3MacPi/<name>`。无项目批量生成：表单
  “选择要生成的项目”，含“新建项目” / “现有项目”，
  “创建并生成” / “打开并生成”，覆盖警告“覆盖并生成”。
- 没有项目时，结果是临时文件，会在下次生成时删除
  （`deleteTemporaryPreview`）。
- 尺寸：正方形 256/512/768；横版 448x256/672x384/960x544；竖版宽高互换；
  2 倍 = 宿主高质量重采样（vImage），例如横版、大 x2 = 1920x1088。自定义成品
  尺寸，生成画布 ≤ 600,000 像素。
- 长度按 24 fps 对齐到 5 + 17k 帧（5 秒 → 124 帧 ≈ 5.17 秒）。
- Ref2VA：最多 12 个参考（引擎）；音频不能作为唯一参考。
- LoRA（指南 `#lora`）：模型管理器 → 标签页“LoRA” → “添加…”（.safetensors）；
  行显示格式 / “N/50 块” / 秩或“无法作为 MiniMax-H3 加载”；
  每行的“强度”（留空 = 1）和“步数”（Turbo 步数，从文件名中的
  `\d+step` 自动读取）；最多同时启用 8 个（`maxStackedLoRAs`）；“删除”只删除
  列表条目。高级设置中的“附加模型（LoRA）”开关 + “管理…”。
  启用 Turbo LoRA 会把步数设为其步数；关闭时仅在未被改动的情况下恢复 20
  （`followTurboLoRASteps`）；步数不同时注释变红；启用多个 Turbo LoRA 时
  发出警告。LoRA 会记录在视频设置和项目中；打开时会报告未注册的 LoRA。应用
  无法区分 FL2V 与 Ref2V 文件；lightx2v/Minimax-h3-Turbo 将它们命名为
  `fl2v`/`ref2v` 和 `4step`/`8step`（HF 文件列表，2026-10-11，Apache-2.0）。
  三种计算方式均可用；格式见 README 的“LoRA”。

## 网站上展示的性能

来自 README 的表格（M5，24 GB，正方形 512x512，T2V，20 步，int8
缓存，提示词“A cat playing with a ball of yarn.”，种子 7，每种各运行一次，
从发起请求到文件完成，于 2026-10-02/03 通过应用 API 测量；当时的应用
版本未记录，因此不作为 v0.4.4 的测量结果展示）：

| 长度 | 标准（复用 2） | 最快 + 高速模式（复用 1，核心复用 4） |
|---|---|---|
| 5 秒 | 5:59 | 2:38 |
| 10 秒 | 15:56 | 5:39 |
| 15 秒 | 30:08 | 9:25 |

“3.2x”（15 秒）仅比较同一台 M5 上的这两种设置。

## 媒体

| 文件 | 内容 | 制作方式 |
|---|---|---|
| `docs/assets/video/ex1.mp4` | 256x256，5 秒，有声；入门提示词；在 M5 24 GB 上 104 秒（1:44） | H3MacPi v0.4.4（从 DMG 运行已公证的应用），API，种子 7，20 步，标准，int8 缓存，无项目；为网页重新编码 |
| `docs/assets/video/ex2.mp4` | 512x512，5 秒，相同提示词；359 秒（5:59） | 同上 |
| `docs/assets/video/ex3.mp4` | 横版中 x2（672x384 → 1344x768），5 秒，吉他提示词；369 秒（6:09） | 同上 |
| `docs/assets/images/app-window.jpg` | 真实的 v0.4.4 窗口（760x652 pt），在通过 API 完成 ex3 后立即拍摄（面板折叠，显示摘要行） | 对从 DMG 运行的 v0.4.4 应用执行 `screencapture -l` |
| `docs/assets/images/app-composer.jpg` | 真实的 v0.4.4 窗口，用临时项目重新启动（面板展开，预览为空），调整为 1600 px | 同上；为拍摄放大了窗口边框默认值，之后恢复 |
| `docs/assets/images/app-lora.jpg`、`app-lora-en.jpg` | 模型管理器 → LoRA 标签页（仅表单，1100x900 px，浅色），lightx2v Turbo fl2v 4step v1.2 LoRA（未勾选，步进规则 自动（Euler））和 DMAD full_critic（已勾选，自动（re-noise），音频偏移 占位符 2） | 对已签名的 v0.4.7 构建执行 `screencapture -l`，ja 和 `-AppleLanguages (en)`，于 2026-10-14 拍摄，当时 macOS 处于浅色外观（旧的 v0.4.4 截图是深色），裁剪到表单并从 1119 px 缩放到 1100 px 宽 |
| `docs/assets/images/app-advanced.jpg`、`app-advanced-en.jpg` | 高级设置表单，在“恢复默认设置”之后（滚动到顶部，1064x1268 px，浅色；无法强制深色外观），未打开项目 | 对开发构建执行 `screencapture -l`（AdvancedSettingsView 自 v0.4.4 起未变）；ja 截图的估算反映 1 秒长度，en 截图为 5 秒 |
| `docs/assets/images/og-image.jpg`、`og-image-en.jpg` | 1200x630 分享图：应用图标、标题和 ex2 的一帧。自 2026-11-16（v0.10.0 网站）起，日语宣传语意为“描绘。移动。发声。／一切都在 Mac 中。”，英语为“Picture it. Move it. / Hear it. All on your Mac.”，副标题标明静态图像 | 用 Pillow 合成（Hiragino W6/W3、Helvetica）；2026-11-16 版本重新绘制了上一张英语图片的文字面板，该图片照片上没有文字 |
| `docs/assets/image/teapot.jpg` | P-H3-Image，从文字，1024x1024，种子 1，8 步，茶壶提示词（`misc/image-phase0/prompts.json`）；在 M5 24 GB 上 35.1 秒 | 在全 int8 的 P-H3-Image 文件夹上运行 `build/bin/h3_image_cli`，2026-11-15，图像阶段 8（与 v0.10.0 相同的 libh3 路径，从命令行运行，不是应用）；JPEG q84 |
| `docs/assets/image/teapot-edit.jpg` | P-H3-Image 对 teapot 的编辑（1024x1024 PNG 作为 `<Picture 1>`），1024x1024，种子 5，提示词 `Edit <Picture 1>. Replace the white cup with a small green ceramic bird. Keep the teapot, the sign and the table.`；137.3 秒 | 同一工具与日期 |
| `docs/assets/image/fisherman.jpg`、`fisherman-crop.jpg` | P-H3-Image，从文字，2496x3360（约 8.4 MP），种子 7，渔夫提示词（在 `image.html` 上）；237.6 秒。以 960x1292 展示；裁剪为全分辨率 800x800，x 1100-1900，y 1200-2000 | 同一工具与日期 |
| `docs/assets/image-compare/models/<subject>/<model>.jpg` | 四个主题（肖像种子 11、标牌 12、动漫 13、猫 14；提示词在 `image-compare.html` #how），1024x1024，分别用 P-H3-Image（全 int8 文件夹）、MiniMax H3 Image（`~/H3MacPi-models/H3Image-test`）和作为视频 DiT + LoRA 的 P-H3-Image（`model_lora`）。包含模型加载的挂钟时间：P-H3-Image 34-36 秒，MiniMax 32 秒，LoRA 66-76 秒 | `build/bin/h3_image_cli`，2026-11-16（脚本和输出在 `~/H3MacPi-models/image-compare/`、`gen.sh`）；JPEG q84 |
| `docs/assets/image-compare/upscale/<subject>/<method>.jpg`、`where.jpg` | 四张 P-H3-Image 图片放大 2 倍至 2048x2048；1024 图片中 320x320 区域的 640x640 细节，肖像 (40,130)、标牌 (240,340)、动漫 (330,280)、猫 (560,330)；`source` 是该 320x320 用最近邻放大两倍。重绘（gentle 0.6、standard 0.7、strong 0.85；相同提示词和种子；P-H3-Image 全 int8）77-97 秒；standard 和 MetalFX 1 秒，Real-ESRGAN 1-2 秒，SwiftVR 19-21 秒，SwiftVR 4x 41-45 秒。SeedVR2 在 24 GB 上拒绝 1024x1024 的 2 倍（引擎尺寸检查）；1.5 倍耗时 17 秒 | 重绘：`h3_image_cli ... init= strength=`（`redraw.sh`）；其他：通过 `POST /api/project/upscale-image`（`app_upscale.sh`）使用开发构建的测试实例，项目 `~/H3MacPi-models/image-compare/app/site-image-compare`；裁剪由 `export_upscale.py` 完成，JPEG q90。随 v0.10.0（2026-11-16）发布 |
| 图标 | 来自 `native/H3MacPi/Packaging/AppIcon.icns` | `iconutil`、`sips` |

网页编码：H.264 High、CRF 24（preset slow）、yuv420p、AAC 128 kbps、
`+faststart`；与应用输出相比的 PSNR 为 43.2 dB（ex2）和 45.9 dB（ex3）；
封面图是 2.5 秒处的帧。三个文件合计约 1.1 MB。

静态图像为 AI 生成，并在 `index.html`
#examples-images 和 `image.html` #examples 上如此标注（“Powered by MiniMax H3”；P-H3-Image
依据 MiniMax H3 Community License 提供）。生成时间为命令行的挂钟时间。若要
从发行版应用重做，请通过 API（`"kind": "image"`）以相同提示词、尺寸和种子
生成。

外部：作者的 YouTube 视频 https://youtu.be/PZrm470rGo0（《奔跑的少女 2》，
频道 OSU-DS-kamahara；根据 oEmbed 于 2026-10-10 为公开；未观看内容，
因此仅作链接，不描述为 H3MacPi 的输出）。note 的
截图（assets.st-note.com，较旧的界面）未使用。

## 许可证

- 应用：MIT（`LICENSE`，版权 Salvatore Sanfilippo）；基于 antirez/h3.c。
  第三方声明见 `THIRD_PARTY_NOTICES.md`（ccv，BSD-3-Clause）。
- 模型：MiniMax H3 Community License
  （https://huggingface.co/MiniMaxAI/MiniMax-H3/blob/main/LICENSE，问答见
  docs/QA-about-License.md）。网站不判断商业用途。它称该许可证“有些特殊”
  （据作者），并依据 2026-10-11 阅读的许可证文本概述：适用地域排除
  EU、英国、韩国和美国（I.3、I.5、V.4）；可接受使用政策
  （附件 A）；MiniMax H3 Works and Outputs 不得用于改进其他 AI 模型
  （V.3）；商业条款——年收入超过 USD 20M（2000 万美元）需书面授权，商业产品界面中
  须显示“MiniMax H3”（IV）。展示于 index（#model-license 警告）、
  getting-started #models、faq #license，以及每个页脚，两种语言均有。

## 编辑者待确认事项

- 于 2026-10-10 发布于 `https://qg-hs.github.io/H3MacPi/`（Pages
  来自 main 的 `/docs`，仓库更名为 H3MacPi，About → Website 已设置）。
  路径区分大小写：`/h3macpi/` 和旧的 `/H3MacPi/` 返回
  404，因此始终链接 `/H3MacPi/`。canonical、
  og:url、og:image、robots.txt 和 sitemap.xml 都使用它；启用 Pages 后
  请重新检查。
- 非 M5 的 Apple Silicon 以及低于 24 GB 内存时的速度未测量。
- 日语提示词未评估；网站已说明这一点。
- 未说明创建 int8 缓存所需时间（应用自己的文字写的是
  “数十秒到约一分钟”，此处未重新测量）。
- 之后添加 Ref2VA：模型管理器的“下载并添加…”会在默认下载路径
  打开向导，完成后会*添加*一个模型条目（`addModel` 不去重路径），
  因此将 Ref2VA 下载到现有文件夹会留下指向同一文件夹的两个条目。两者指向
  相同文件（生成时从 `<model>/Ref2VA` 读取 Ref2VA），但
  每个条目都有自己的 int8 缓存目录（按 id）。根据代码描述；未在
  界面中实际验证。
- 未拍摄下载向导、模型管理器和高级设置的截图
  （智能体无法操作界面）；列表见
  `website-maintenance.md`。
