# note 文章写作交接（H3MacPi 介绍网站）

[English](note-handoff.en.md) | 简体中文 | [繁體中文](note-handoff.zh-HK.md)

本文件是依据 H3MacPi 介绍网站撰写 note 文章时的资料。数值与界面名称的
出处汇总在 `website-facts.md`。文章中请把已确认的事实与提案中的文案分开
处理。

## 网站状态

- 发布状态：**已发布**（2026年10月10日；配合 v0.4.7 的更新为 2026年10月14日）。https://qg-hs.github.io/H3MacPi/
  （URL 区分大小写。/h3macpi/ 和旧的 /H3MacPi/ 无法打开，请务必写作 /H3MacPi/）
- 仓库：https://github.com/qg-hs/H3MacPi（旧名 H3MacPi。旧 URL 由 GitHub 转发）
- 本地确认：仓库中的 `docs/` 文件夹（参见 `website-maintenance.md` 的“Local preview”）

## 目标版本与确认日期

- 介绍的版本：H3MacPi **v0.4.7**（2026年10月14日发布，标签提交 3b5a145）
- 确认日期：2026年10月14日
- 自 v0.4.4 以来的主要变化：
  - v0.4.5：固定种子并生成多条时，只有第 1 条被固定（其余为随机）。在项目的视频列表中点击显示某条视频时，该视频的设置也会回到面板。
  - v0.4.6：在使用 4 步 LoRA 时，像 DMAD 这样以“re-noise”步进方式训练的 LoRA 现在可以按该方式运行。在模型管理器中可按 LoRA 选择“步进方式”（自动／Euler／re-noise（LCM 方式））和“音频偏移”。“自动”会遵循 LoRA 文件说明中写明的方式（不从文件名推测）。
  - v0.4.7：修复了模型管理器中 LoRA 行的显示错乱（生成部分与 0.4.6 相同）。
  - 0.4.4 时拍摄的画面（app-window.jpg、app-composer.jpg）与现在的画面相同。

## 页面与固定锚点（发布后的 URL）

| 内容 | URL |
|---|---|
| 首页 | https://qg-hs.github.io/H3MacPi/ |
| 生成示例 | https://qg-hs.github.io/H3MacPi/#examples |
| 运行条件 | https://qg-hs.github.io/H3MacPi/#requirements |
| 生成时间参考 | https://qg-hs.github.io/H3MacPi/#performance |
| 下载 | https://qg-hs.github.io/H3MacPi/#download |
| 入门 | https://qg-hs.github.io/H3MacPi/getting-started.html |
| 安装 | …/getting-started.html#install |
| 模型准备 | …/getting-started.html#models |
| 计算方式 | …/getting-started.html#compute |
| 第一个视频 | …/getting-started.html#first-video |
| 从图片生成视频 | …/guide.html#images |
| 项目与多次生成 | …/guide.html#projects |
| 速度的三种设置 | …/guide.html#speed |
| 尺寸与 2 倍放大 | …/guide.html#size |
| 附加模型（LoRA） | …/guide.html#lora |
| 步进方式与音频偏移 | …/guide.html#lora-sampling |
| 高级设置说明 | …/settings.html |
| 遇到问题时 | …/faq.html（#slow、#model-not-found、#license 等） |

## 下载与入门引导

- 最新版：https://github.com/qg-hs/H3MacPi/releases/latest
  （在 Assets 中选择 H3MacPi-0.4.7.dmg。“Source code”面向开发者）
- 入门：上面的 getting-started.html

## 向读者传达的价值（不夸张的表述方案）

以下为提案中的文案。事实部分由下面的“已确认的事实”佐证。

1. “这是一个下载后即可使用的分发版应用，无需搭建 Python 或 ComfyUI 环境，就能在 Mac 上制作带音频的视频。”
2. “不仅可以从文字生成，还可以从首帧图片开始驱动，或参考图片、视频、音频（参考功能需要额外的模型）。”
3. “只要整理进项目，就可以用相同设置更换种子连续生成多条，之后再调出喜欢视频的设置。”

## 已确认的事实

- 运行条件：Apple Silicon 的 Mac，macOS 15 Sequoia 或更高版本。Intel Mac、macOS 14 及更早版本不可用。
- 分发包：H3MacPi-0.4.7.dmg（18,996,098 字节，约 19.0MB）。已签名并公证。
- 模型：Hugging Face 的 MiniMaxAI/MiniMax-H3。可从应用内下载。
  - FL2VA（从文字、从首帧/尾帧图片）：约 144.1GB（134.2GiB）。首先需要。
  - Ref2VA（参考图片、视频、音频）：再需约 144.1GB。合计约 288.1GB（268.3GiB）。
  - 应用显示为“GB”，但实际按 GiB 计算，因此 FL2VA 显示约 134.2。
  - 此外，每个 int8 缓存（使用 M5 级别时）约需 19.3GB，还需要生成视频和工作用的可用空间。
  - 获取模型需要网络。生成在 Mac 内进行。
- 仅 M5 级别 GPU 可用的功能：计算方式“高速（int8 缓存）”和“高速模式（实验性）”。其他 Apple Silicon 可用“省内存（SSD 流式加载）”等方式运行，但速度取决于机型和条件。
- 内存：仅确认过 M5、24GB（512×512、最长 15 秒可容纳于 24GB）。更小内存下的运行尚未确认。
- 输出：H.264 视频＋AAC 音频的 MP4。长度 1〜15 秒（实际稍长。5 秒约 5.2 秒）。
- 尺寸：正方形 256／512／768；横版 448×256／672×384／960×544；竖版则宽高互换。2 倍放大是生成后的高质量重采样（并非 AI 超分辨率）。横版、大的 2 倍为 1920×1088。

## 性能示例与测量条件

M5、内存 24GB／正方形 512×512／从文字／20 步／计算方式“高速（int8 缓存）”／提示词“A cat playing with a ball of yarn.”、种子 7／每种条件 1 次／2026年10月2〜3日测量／从生成按钮到文件完成（不含模型下载时间）。测量时的应用版本没有记录，因此不要写“以 v0.4.4 测量”。

| 长度 | 标准 | 最快＋高速模式（实验性） |
|---|---|---|
| 5 秒 | 5 分 59 秒 | 2 分 38 秒 |
| 10 秒 | 15 分 56 秒 | 5 分 39 秒 |
| 15 秒 | 30 分 08 秒 | 9 分 25 秒 |

- “标准”与“最快”省略处理的方式不同，并非相同成品的比较。
- “约 3.2 倍”是在 15 秒下这两种设置的比较（同一台 M5 内）。不是与其他产品的比较。
- 写“15 秒约 10 分钟”时，务必附上“M5、24GB、512×512、最快＋高速模式”。不要套用到 1080p、带参考的生成或其他 Mac。

使用 4 步 LoRA 的情况（2026年10月13日，M5、24GB，5 秒，从文字，int8 缓存，速度“标准”，复用 1。3 种提示词×种子的范围。DMAD 使用 re-noise，在与 v0.4.6 相同生成部分的开发版上测量）：

| 尺寸 | 20 步（无 LoRA） | 4 步（Turbo） | 4 步（DMAD） |
|---|---|---|---|
| 横版、小 448×256 | 3 分 46 秒〜3 分 53 秒（3 条） | 1 分 17 秒〜1 分 28 秒（6 条） | 1 分 26 秒〜1 分 28 秒（6 条） |
| 横版、中 672×384 | 10 分 16 秒〜10 分 20 秒（3 条） | 2 分 57 秒〜3 分 05 秒（6 条） | 2 分 57 秒〜3 分 05 秒（6 条） |

- 横版、小的 DMAD 是在比 Turbo 更晚的时间段测量的（同一时间段的 Turbo 为 1 分 27 秒）。差异并非 LoRA 不同所致。
- 出处：~/Documents/work/h3c/dmad-test/REPORT.md 与 runs.log。外观与声音的比较也在 REPORT.md 中（细节 Turbo 更好，破绽更少的是 DMAD，DMAD 的音乐小 6〜11dB。声音仅为数值，未用耳确认）。
- 汇总此内容的文章原稿：~/Documents/work/h3c/note-article-H3MacPi-speed.md

v0.4.4 这次制作的生成示例（同一 M5、24GB、20 步、标准、种子 7）：
- 256×256、5 秒：1 分 44 秒（104 秒）
- 512×512、5 秒：5 分 59 秒（359 秒）
- 横版、中 2 倍（1344×768）、5 秒：6 分 09 秒（369 秒）

## 可用素材

| 素材 | 内容 | 出处、版本 | 图注方案 |
|---|---|---|---|
| `docs/assets/video/ex2.mp4` | 木地板上与毛线球玩耍的猫，512×512，5 秒，有音频 | 在作者 Mac 上用 H3MacPi v0.4.4 生成（为网页重新压缩） | “正方形、中（512×512）、5 秒。从文字，20 步，标准” |
| `docs/assets/video/ex3.mp4` | 黄昏广场上弹吉他的人，672×384 放大 2 倍至 1344×768，5 秒，有音频 | 同上 | “横版、中放大 2 倍（1344×768）、5 秒” |
| `docs/assets/video/ex1.mp4` | 与 ex2 相同提示词，256×256 | 同上 | “入门中最初尝试的正方形、小（256×256）” |
| `docs/assets/images/app-window.jpg` | v0.4.4 的实际窗口（v0.4.7 也是同一画面） | v0.4.4 实机画面 | “H3MacPi 的画面” |
| `docs/assets/images/app-lora.jpg` | 模型管理器的 LoRA 标签页。已注册 Turbo 和 DMAD，“步进方式”为自动（Euler）／自动（re-noise） | v0.4.7 实机画面（浅色模式） | “可按 LoRA 选择步进方式和音频偏移（v0.4.7）” |
| `docs/assets/images/app-advanced.jpg` | 高级设置（已恢复默认状态） | v0.4.4 实机画面（v0.4.7 也相同） | “高级设置画面” |
| ~/Documents/work/h3c/note-figures/01_speed-chart.png | 制作 1 条 5 秒视频所需时间的图表（20 步／Turbo／DMAD，横版、小和中） | 2026年10月13日实测的中位数 | “M5、24GB、5 秒、从文字。从生成按钮到完成（中位数）” |
| 应用图标 | `native/H3MacPi/Packaging/AppIcon.icns` | 仓库 | — |
| YouTube“奔跑的少女2” | https://youtu.be/PZrm470rGo0 | 作者的频道（已确认公开。内容未观看） | 使用时请作者确认内容 |

各视频的提示词在 `docs/index.html` 的生成示例中。

## 未确认的点

- 除 M5 以外的 Apple Silicon 上的速度、内存不足 24GB 时的运行
- 日语提示词的效果
- 创建 int8 缓存所需时间（应用显示为“数十秒到约一分钟”，但未实测）
- 首次启动的模型下载画面、模型管理器“H3 模型”标签页的截图（未拍摄。模型管理器的“LoRA”标签页和高级设置已拍摄）

## 不可从既有 note 文章沿用的表述

- “macOS 13 及以上”等旧的运行条件 → 正确为 macOS 15 及以上
- “FL2VA 为 164GB” → 正确为约 144.1GB（134.2GiB）
- 把 512×512 称为当前画面的“大” → 512×512 是正方形的“中”。“大”是 768×768
- “1980×1088” → 正确为 1920×1088（横版、大的 2 倍放大）。也不是 1920×1080 或正 16:9
- 暗示 M4 及以下芯片可用“高速模式（实验性）”的表述 → 仅 M5 级别 GPU
- 用“高速模式”统称计算方式、速度设置、实验性高速模式 → 三者是不同的设置
- “DMAD 计划在下一版支持”“在开发中的版本支持” → 自 v0.4.6 起发行版已支持。v0.4.5 及更早版本以 Euler 法运行，成品会偏暗模糊
- “v0.4.4 是最新版”“H3MacPi-0.4.4.dmg” → 最新版是 v0.4.7（2026年10月14日）
