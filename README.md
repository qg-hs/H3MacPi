# H3MacPi

[English](README.en.md) | 简体中文 | [繁體中文](README.zh-HK.md)

**在你的 Mac 上直接生成带声音的 AI 视频和静态图像。** H3MacPi 使用 [MiniMax H3](https://huggingface.co/MiniMaxAI/MiniMax-H3) 及其图像模型，根据文字绘制图片，并把文字、图片和其他素材变成短视频（从 v0.10.0 起支持静态图像）。下载模型后，生成完全在你的 Mac 上进行——不需要云端生成服务、Python 或复杂的环境配置。

**由 MiniMax H3 驱动**——这是一个独立应用，不是 MiniMax 官方产品。

![H3MacPi 应用窗口](docs/assets/images/app-window-en.jpg)

## 你可以做什么

- **文生视频：** 描述一个场景，生成带同步声音的视频。
- **图生视频：** 选择起始图像、结束图像或两者。
- **静态图像：** 根据文字绘制图片，也可以用“把杯子换成小鸟”这样的指令修改自己的图片或生成的图片。图片最高约 800 万像素，并可放大；满意的图片可以作为视频的第一帧。
- **参考式视频：** 使用图片、视频或音频引导结果（可选 Ref2VA 模型），或使用 RefMod：把参考素材编码一次并保存为小文件，兼容 ComfyUI-MiniMaxH3Mod。
- **对口型：** 生成与录音或歌曲匹配的视频。
- **更长视频：** 续写之前的片段并自动拼接。
- **其他功能：** 进度预览、项目管理（新窗口打开未命名项目，之后可以命名；视频可在项目之间移动），以及兼容的 LoRA。

## Mac 要求

| 项目 | 要求 |
|---|---|
| Mac | MacBook Air、MacBook Pro、Mac mini、iMac、Mac Studio 或 Mac Pro，**必须使用 Apple Silicon** |
| 芯片 | Apple M 系列（M1 或更新）；**推荐 M5**，处理更快 |
| 内存 | **推荐 24 GB 或更多** |
| macOS | macOS 15（Sequoia）或更新 |
| 其他软件 | 预构建应用无需其他软件 |

**内存兼容性：** 已在 24 GB 统一内存的 M5 Mac 上测试。**16 GB 尚未测试**，不保证可用。**低于 16 GB 的 Mac 也未测试**。不支持 Intel Mac。

M1–M4 Mac 也可以使用常驻内存或 SSD 流式加载的计算方式，但处理速度取决于硬件和设置。

## 模型与磁盘空间

你需要从应用之外单独下载 MiniMax H3 模型。不确定选哪个？请参阅[选择哪个模型](https://qg-hs.github.io/H3MacPi/en/choose-model.html)。

| 模型配置 | 大致模型占用 | 适合 |
|---|---:|---|
| **GGUF 标准（推荐）** | **45 GB** | 质量与存储的平衡 |
| GGUF 精简 | 35 GB | 更低磁盘占用 |
| 官方 BF16（FL2VA） | 145 GB | 原始未量化模型 |
| 官方 BF16（FL2VA + Ref2VA） | 290 GB | 原始模型 + 参考式生成 |

这些数字是**模型存储大小，不是内存需求**。GGUF 配置支持文生视频和首/尾帧生成。参考图片、视频或音频需要额外的 **Ref2VA 模型（约 11–21 GB）**。

静态图像使用**图像模型**，与视频模型分开安装。

| 图像模型 | 大致模型占用 | 说明 |
|---|---:|---|
| MiniMax H3 Image | 22 GB | 使用视频模型的文本编码器，因此请先安装视频模型 |
| P-H3-Image（Pruna AI） | 29 GB | 不需要视频模型；在约 800 万像素时效果最佳 |
| P-H3-Image（使用视频模型） | 10 GB | 使用已安装视频模型的 DiT；图像生成时间约为两倍 |

**轻量文本编码器**（实验性，自 v0.13.0 起）可以替代模型自带的 Qwen3-VL-32B 文本编码器（约 18 GB）：带 key 的 Qwen3-VL-4B 或 2B，或带投影和 LoRA 的 Qwen3.5-9B（下载约 4.6 至 19.9 GB）。可在高级设置的“基础”中选择并下载，也可以在没有 32B 的情况下导入模型。它适用于文生视频、首/尾帧、参考图片和 RefMod，以及 MiniMax H3 Image，但不适用于参考视频或音频、续写或指定音频；相同种子会生成不同的视频。请参阅[设置指南](https://qg-hs.github.io/H3MacPi/en/settings.html#text-encoder)。

在支持的 M5 Mac 上，可选的加速缓存每个模型额外占用约 **19 GB** 磁盘空间；同时使用 Ref2VA 还会为它增加约 19 GB 缓存。请为下载、临时文件和生成的视频预留额外空间。模型可以存放在外置 SSD 上（图像模型可在其下载面板的“位置”中选择；自 v0.10.1 起）。

有关可用的模型组合，请参阅 [GGUF 模型详情](docs/GGUF.zh-Hans.md)。[HyperFlow H3 Flash](docs/GGUF.zh-Hans.md#hyperflow-h3-flash) 是 MiniMax H3 的 4/6/8 步蒸馏版本，也可以导入（其 DiT 在 Q4_K_M 下约 9 GB）。ComfyUI 的 int8 量化 DiT（无论是否带 ConvRot）[也可以导入](docs/GGUF.zh-Hans.md#comfyui-int8-convrot-dits)。

## 安装并创建第一个视频

1. 从 [Releases](https://github.com/qg-hs/H3MacPi/releases/latest) 下载最新的 **H3MacPi .dmg**。
2. 打开 .dmg，把 **H3MacPi** 拖到“应用程序”文件夹。
3. 打开 H3MacPi。设置向导会帮助你下载模型。**GGUF 标准**是一个不错的起点。
4. 输入提示词，例如“夕阳下的安静海滩，轻柔的海浪和温暖的光线”。选择长度和尺寸，然后点击**生成**。
5. 预览结果，并使用 **导出视频…** 保存。

如需静态图像，请用面板左上角的开关选择**图像**，然后从模型菜单下载图像模型。

生成可能需要几分钟或更久，具体取决于 Mac 和设置。下载版应用无需 Xcode 或命令行设置。

有关截图和分步说明，请访问[入门指南](https://qg-hs.github.io/H3MacPi/en/getting-started.html)和[制作和编辑静态图像](https://qg-hs.github.io/H3MacPi/en/image.html)。

## 指南与开发者文档

- [用户指南：项目、静态图像、续写和拼接视频](docs/GUIDE.zh-Hans.md)
- [制作和编辑静态图像](https://qg-hs.github.io/H3MacPi/en/image.html) · [比较静态图像（模型和放大方式）](https://qg-hs.github.io/H3MacPi/en/image-compare.html)
- [模型下载与 GGUF 导入](docs/GGUF.zh-Hans.md)
- [制作和使用 RefMod（保存的参考素材）](docs/REFMOD.zh-Hans.md)
- [用户指南与高级设置](https://qg-hs.github.io/H3MacPi/en/guide.html)
- [技术参考](docs/TECHNICAL.zh-Hans.md) · [本地 API](docs/API.zh-Hans.md) · [从源码构建](docs/BUILD.zh-Hans.md)
- [常见问题](https://qg-hs.github.io/H3MacPi/en/faq.html) · [报告问题](https://github.com/qg-hs/H3MacPi/issues)

## 发布视频和图像，以及许可证

发布生成的视频或图像时，请**明确说明它是 AI 生成的**，这是 MiniMax H3 使用政策的要求。**导出视频…** 可以给视频添加“AI-generated with MiniMax H3”（默认开启）。你也可以使用平台的 AI 标签或在描述中说明。应用会在视频文件和图像（PNG）的元数据中包含 AI 生成信息。

H3MacPi 采用 [MIT License](LICENSE)，基于 [antirez/h3.c](https://github.com/antirez/h3.c)。**模型有单独的许可条款**；使用前请阅读 [MiniMax H3 Community License](https://huggingface.co/MiniMaxAI/MiniMax-H3/blob/main/LICENSE)。在图像模型中，MiniMax H3 Image 采用 [MiniMax-H3-Image Community License Agreement](https://huggingface.co/MiniMaxAI/MiniMax-H3-Image/blob/5f90473023975e6271b0ed1dd84c4e88e4bbc6d3/LICENSE)，这是与视频模型不同的协议（在欧盟、英国、韩国和美国，不得使用该模型及其生成的图片）；P-H3-Image 与视频模型采用相同许可。请参阅[第三方声明](THIRD_PARTY_NOTICES.md)和[技术元数据/许可证说明](docs/TECHNICAL.zh-Hans.md#license)。
