# H3MacPi 技术参考

[English](TECHNICAL.md) | [简体中文](TECHNICAL.zh-Hans.md) | [繁體中文](TECHNICAL.zh-HK.md)

本文汇总了从 v0.6.4 版 README 中迁移过来的技术细节与测量数据。文中的耗时均为示例，不构成性能保证。初次使用请先从 [README](../README.md) 读起。

相关文档：[本地 API](API.md) · [构建与测试](BUILD.md) · [GGUF 模型](GGUF.md)

## 功能

- **GGUF（量化）模型**（v0.6.0）：可从 Hugging Face（unsloth、Qwen 等发布者，也可以是任意仓库或 URL）下载量化版 DiT 和文本编码器，也可以导入自己已有的 GGUF 文件，用法与官方模型完全相同——详见 [GGUF.md](GGUF.md)。
- **ComfyUI int8（ConvRot）DiT**：可直接读取专为 ComfyUI 制作的 int8 量化 DiT（单个 safetensors 文件：int8 权重、每行一个 scale，以及一段 `comfy_quant` JSON，其中也包括 ConvRot——列按每 256 个一组用 Hadamard 矩阵旋转）。加载文件时，先在 CPU 上还原成普通权重（`h3_weights.c` 里的 `load_comfy_int8`，相关算术在 `h3_quant.c` 中）；SSD 流式读取则按原样读取 int8 值，在 GPU 上还原（`h3_gpu_comfy_int8_expand`，结果与 CPU 路径逐位一致）——参见 [GGUF.md](GGUF.md#comfyui-int8-convrot-dits)。
- **文生视频+音频**（T2VA）：只给提示词，就能生成音画同步的 HEVC（或 H.264）+ AAC 片段。
- **首帧/尾帧条件控制**（FL2VA）：为单次生成指定开头和/或结尾帧（使用应用里的首帧/尾帧图像模式，或 API 的 `first_frame_path`/`last_frame_path`）。
- **参考条件控制**（Ref2VA），支持多个参考，顺序可调、类型可混用：图像、视频（可带内嵌音频，也可不带）以及独立音频文件，都可以作为风格或内容参考（使用应用里的参考图像/视频/音频模式，或 API 的 `reference_paths`）。音频文件不能单独作为参考——至少还要配一张图像或一段视频。参考会按顺序以 `<Picture N>`/`<Video N>` 的形式呈现给模型。所有参考的读取以及生成视频的写入都通过原生 AVFoundation/ImageIO 完成。
- **RefMods**：把参考保存为已编码 latent 的 `.safetensors` 文件，格式与 ComfyUI 节点包 ComfyUI-MiniMaxH3Mod 相同（图像、视频或音频；支持单文件和包）。它们会像其他参考一样进入 DiT 的参考集合，但不会展示给 Qwen，因此提示词里没有对应的 `<Picture N>`。应用可以从参考生成它们（Full，单张图像或多张堆叠），保存在 RefMods 文件夹中；用法见下文“RefMods：保存的参考 latent”以及 [REFMOD.md](REFMOD.md)。
- **对口型**（强制音频）：在面板里选一段人声或歌曲（Match a Voice or Song，可设置起始偏移），画面就会照着它生成——每一步都以干净状态把音频喂给模型，视频则携带文件本身的声音（API：`forced_audio_path`）。中等及以上尺寸效果最好；在 448x256 这种小尺寸下更容易出现彩色光斑。
- **续接视频**：Continue This Video（位于 Project Videos 中，也可对预览中的视频使用）会从项目视频接着生成一个新片段——原视频最后 22 帧（约 0.9 s）及其声音会被固定到新片段开头，做法与 ComfyUI 的 H3 Motion Context 节点相同（参见[接续生成的工作原理](#how-joined-generation-works)）；而 Join Up to Here 和 Export 能把这样串起来的一串片段交叉淡化成一个项目视频，并在列表中把各片段折叠到它下面。使用对口型时，每次续接都从上一段结束的位置继续音频，适合较长的对口型视频。每个生成的视频都会在旁边保留自己的 latent（`.h3lt`，中等尺寸 5 s 约 3.6 MB），以便实现这一功能。一次续接比新生成一个片段多花约 20%（24 GB M5、中等尺寸 5 s：446 s 对 364 s）；对口型几乎不增加时间，而拼接三个片段不到一秒。视频进入预览后，面板会提供 Continue（尚未归入任何项目的视频会先保存为一个项目）；如果该视频本身续接了另一个视频，则还会提供 Join 和 Export。
- **接续生成**：长度菜单既支持单次生成 1-15 s，也提供 15 s Joined 和 Custom Clips…。15 s Joined 由约 7 s 长的片段拼接而成（高级设置中可改为 5 s）；Custom Clips 则允许逐段设置长度、方向、图像和对口型音频。每个片段都接着前一个继续生成，并在重叠处自动拼接；最终合成视频就是项目列表里的那一个，各片段会折叠在它下面（保存在 `chains/<name>/` 中），并且它还能像其他视频一样继续续接。使用对口型时，音频会逐片段推进；如果某个片段的起始位置已超出上一段音频的结尾，就改用该片段自己的声音。中等尺寸下，这种方式生成 15 s 比一次性生成 362 帧（单次生成能达到的最长长度）少花约 23-25% 的时间；在 24 GB M5 上，中等尺寸下，每生成一秒视频约需 105 s。参见[接续生成：使用方法](GUIDE.md#joined-generation-how-to-use-it)。
- **按内存自动调整参考视频尺寸**：较大的参考视频在进入模型前，会根据机器的物理内存自动缩小（[h3_host.c](../src/core/h3_host.c) 中的 `h3_reference_max_pixels()`），而不是不管机器装不装得下都死守同一个固定上限。为什么这点很重要，见下文[参考条件控制的成本](#reference-conditioning-cost-why-a-bigger-reference-is-not-free)。
- **可叠加 LoRA**：模型管理器维护一个 LoRA 文件库，其中任意多个（最多 8 个）可以同时启用，每个都有自己的强度，效果叠加。各种已发布的 H3 布局都能按原样加载——diffusers/PEFT（`to_q`/`to_k`/`to_v`）、ComfyUI（`diffusion_model.blocks.N...`）、kohya（`lora_unet_...`）以及普通原生命名，BF16/F16/F32，任意 rank，全量或部分覆盖——管理器会显示每个文件涉及哪些部分（格式、块、rank）。适配器在三种计算模式下都可用，且不需要融合缓存文件：引擎在加载权重或流式读入时，在 GPU 上把叠加后的 delta 加到每个权重上（参见 [LoRA](#lora)）。一个 4 步 Turbo 蒸馏 LoRA（来自 [lightx2v/Minimax-h3-Turbo](https://huggingface.co/lightx2v/Minimax-h3-Turbo)）可以端到端工作；每个 LoRA 可以携带一个推荐步数（从 `..._4step_...` 之类的名称自动识别），启用这样的 Turbo LoRA 会把生成切换到该步数。每个 LoRA 还有一个**步进规则**（auto / Euler / re-noise）和一个**音频偏移**，用于使用其他采样器训练的少步适配器，例如 [DMAD](https://github.com/Yzmblog/DMAD)（参见[步进规则与音频偏移](#step-rule-and-audio-shift)）。
- **进度预览**（v0.6.2）：在 General Settings > Generation 中打开“Show progress previews while generating”后，去噪过程中每个视频大约会显示五次模型当前预测的成品帧。重量级的视频 VAE 不会运行：实际跑的是一个小型解码器（madebyollin/taehv 的 taeh3，MIT，22.7 MB，首次使用时下载），通过 MPSGraph 运行，因此生成耗时几乎不变。API：`GET /api/preview`（PNG）、`POST /api/preview/settings`（`{"enabled": true}`），以及 `/api/status` 里的 `denoise_preview`。
- **三种计算模式**，参见[计算模式](#compute-modes)：速度最快的 int8 注意力缓存、适合大内存 Mac 且无需缓存文件的常驻模式，以及速度较慢但省内存的 SSD 流式模式。
- **速度模式**：standard / fast / fastest，内置了引擎自身的近似优化——跨步复用 transformer 核心（`core_reuse`，按步数缩放）和 token 缩减——20 步时 DiT 阶段约快 2.7x / 2.9x；参见[速度模式](#speed-modes)。
- **快速模式（实验性，M5）**：DiT 的注意力改由 ccv 的 int8 注意力内核执行——20 步时 15 s 片段约快 1.44x，短片段几乎没有收益，甚至完全没有；默认关闭。参见[快速模式](#fast-mode-experimental)。
- **项目**：一个项目就是一个文件夹（默认 `~/Movies/H3MacPi/<name>`），其中包含 `project.json`（提示词和所有设置）、`references/`（用到的图像、视频和音频的副本），以及每个生成的视频——命名为 `<date>-<time>_seed<seed>.mp4`，旁边还有一份记录其精确请求的 `.json`。视频会一直保留到你手动删除（移到废纸篓）为止。打开项目会恢复其表单；对视频使用 Restore Settings 会固定它的 seed，方便重新生成。生成的视频可以作为参考使用；合成器的数量设置会用不同 seed 连续生成多个视频加入项目（使用固定 seed 时，只有第一个用它，其余随机）——如果没有打开项目，生成前会先问你要新建项目还是选择现有项目，并在覆盖现有项目中不同的提示词和设置之前再次确认；从第二个视频开始，每个都会复用已编码的提示词和参考（纯文本约省 8 s，带参考图像约省 14 s）。没有项目时，结果和以前一样是临时文件；Save as Project 会根据当前表单给项目命名，把该视频连同记录一起移入其中（输入文件也会复制过去）。相同的请求和 seed 会逐位生成相同的帧；MP4 文件本身仍可能有肉眼不可见的差异（PSNR 约 57-60 dB），因为硬件编码器并非逐位精确。
- **尺寸**：合成器提供三种形状（横向 / 方形 / 纵向）和 Small/Medium/Large 三档尺寸，每档都可以选择在生成后放大 2x（Accelerate 的高质量重采样；只多花几秒，而不是几分钟）。生成的画布为：方形 256 / 512 / 768，横向 448x256 / 672x384 / 960x544，纵向则把同样尺寸竖过来——因此放大后的最大输出为 1536x1536 和 1920x1088 / 1088x1920。高级设置还接受自定义的成品尺寸（32 的倍数；勾选 2x 时按该尺寸的一半生成，所以必须是 64 的倍数），生成尺寸必须控制在 600,000 像素以内（每边 256-1344）；它会根据这台 Mac 过去的运行记录，估算整个生成需要多久，超过一小时的会标出来。耗时大致随生成像素数增长：在 24 GB M5 上，20 步生成 1 s 视频时，512x512 下需要 107 s，960x544 下 207 s，768x768 下 234 s。
- **窗口**：全窗口预览，提示词放在预览上方的浮动面板里（Enter 生成，Shift+Enter 换行，Tab 采用建议的提示词；生成时面板会自动折叠，点一下提示词行又能展开），还有高级设置对话框（⌘,）、可命名的设置预设（启动时恢复上次使用的预设）、在预览中捏合或滚轮缩放，以及导出对话框——它从“下载”文件夹开始，并记住上次使用的文件夹。全屏时工具栏（项目菜单和标题）会隐藏，让预览铺满整个屏幕；指针移到顶部边缘时再显示。
- **M5 上的 int8 视频 VAE**：视频 VAE 解码器的 transformer 线性层跑在 int8 TensorOps 内核上，解码速度约为 F32 的 3x，PSNR 为 46 dB（`H3_VAE_INT8=0` 可恢复 F32）。
- **Patch 边缘平滑**：视频 VAE 解码器把每个 latent 单元直接变成自己的一块 16x16 像素 patch，因此跨越 patch 边缘的像素跳变会更大（是其他位置的 1.2-1.4x），形成一层淡淡的方格网，一经锐化就会变得明显。解码后，只把每条边缘处超出的那四分之一跳变柔化，网格就会淡很多，解码出的真实视频也会略微更接近原始视频（+0.13 dB）；强度由 `H3_VAE_DEBLOCK` 控制（0 表示关闭）。
- **参考 VAE 分块**：解码器按参考解码器的 256 像素分块运行（重叠 64 像素），因此在 F32 下与 MiniMax 的参考解码器（diffusers）吻合到约 85 dB。更大的分块（最高 320 像素，曾为把解码加快约 10% 而采用）会改变输出（800x544 下与参考相差约 37 dB），并让 16 像素 patch 在暗部边缘显出阶梯状块。`H3_VAE_TILE_PIXELS` 仍可指定其他尺寸。
- **长参考视频的分块编码**：视频 VAE 编码器对每个 256 像素分块会一次性处理该块的所有帧，约合每像素每帧 5.5 KiB，因此一段 243 帧的参考光是一个分块就要约 85 GiB；在 24 GB 的 Mac 上，这会让系统在 swap 中卡死，直到看门狗把它重启。现在，内存三分之一都放不下的片段（可用 `H3_VAE_ENCODE_BUDGET_BYTES` 另设预算）会按帧分块编码，24 GB 上每次 16 帧。该编码器在时间维度上是因果的，且逐帧独立归一化，所以每个卷积会把最后两帧输入带进下一个分块，得到的 latent 与一次通过逐位相同。放得下的片段仍然一次通过。
- **静止图像走视频 VAE 编码器**：参考图像（以及首帧或尾帧）只有一帧，而编码器每个因果 Conv3d 层都会在它前面补两帧零，也就是说三个时间抽头中有两个实际上在乘零。现在这些零帧既不填充，也不参与卷积（`h3_gpu_conv3d_zero_front_f32`）。latent 保持逐位相同（在 M5 上从 256x256 到 1344x768 都检查过，Conv3d 和 2D 卷积编码器均是如此），一张 1344x768 图像耗时 8.9 s 而非 21.2 s（960x544：4.8 s 而非 11.5 s）。一次使用六张 1344x768 参考图像的 Ref2VA 运行（1344x768 x 22 帧，2 步，SSD 流式）写出的帧逐字节一致；其参考编码从 125 s 降到 53 s，整个运行从 472 s 降到 392 s。`H3_ENCODER_STILL=0` 会恢复像以前那样对零做卷积。
- **视频压缩**：应用保存的每个视频（生成的、拼接的、放大的、导入的）都采用恒定质量 HEVC 编码：General Settings > Saved Quality、Quality of Saved Videos：Standard（0.85）、High（0.90，默认）或 Highest（0.95）。明亮、平滑的皮肤需要 High：在 0.85 下，一个 768x768 特写只有 2.2 Mbps，其 16 像素块清晰可见；在 0.90 下为 6.4 Mbps（与旧的 H.264 相当），块也比 H.264 少。文件会声明其色彩为 BT.709；如果不声明，采用 BT.601 的解码器会把红色和绿色偏移约 3/255 级。H.264 在平均码率下（每像素 5 bit，至少 9.5 Mbps）给暗场景的码率约为该平均码率的五分之一——一个暗的 1920x1088 片段为 2.0 Mbps——并且会碎成 8 像素块；HEVC 在那里用了 2.4 Mbps，与未压缩帧的差距缩小了 0.8 dB；在一个明亮的 1600x1088 片段上则是 5.7 Mbps 而不是 8.0，差距近 0.5 dB（在 0.85 下）。Export 可以为不支持 HEVC 的播放器制作 H.264 副本（“Export as H.264”），并按自己的 Export 质量重新编码它，或重新编码带 AI 标签的副本：同样以恒定质量写入（暗片段为 3.4 Mbps，比 HEVC 母版低 0.5 dB），因为 AVFoundation 的 H.264 预设又把它压得太低（1.7 Mbps）。在此之前的视频保持 H.264，并按原样导出。引擎对 `libh3.a` 调用者的默认值仍是 H.264（`h3_params.video_hevc`）。
- **模型管理器**：可以在多个 H3 checkpoint 目录和 LoRA 文件之间注册、切换，而不必只用一个固定路径；直接从 Hugging Face 下载 FL2VA/Ref2VA，不依赖外部组件（不需要 Python/huggingface_hub）——用的是普通的可续传 URLSession 下载器，首次启动时会自动提供。参见 [ModelDownloader.swift](../native/H3MacPi/Sources/H3MacPi/ModelDownloader.swift)。
- **内嵌本地 API**：`127.0.0.1` 上提供普通的 HTTP/JSON API，由应用自己通过原始 POSIX socket 提供（不使用 Network.framework，也没有第三方服务器），所驱动的任务/引擎状态与窗口完全一致。参见 [API](API.md#api)。

## 接续生成的工作原理

接续生成就是不断重复“续接上一个视频”，再在重叠处把结果拼接起来。续接逻辑位于引擎中（[h3_conditioning.c](../src/core/h3_conditioning.c)，由 [h3.c](../src/core/h3.c) 调用）；链式流程和拼接位于应用中（[Continuation.swift](../native/H3MacPi/Sources/H3MacPi/Continuation.swift)、[ChainGeneration.swift](../native/H3MacPi/Sources/H3MacPi/ChainGeneration.swift)）。

1. **保留 latent。** 每次生成都会把解码前的 latent 存进 `.h3lt` 文件（`h3_params.save_latent_path`）：一个由 9 个 int32 组成的头部（`H3LT`、版本、尺寸、帧数），后面是 F32 视频 latent `[24,T,H,W]` 和归一化音频 latent `[32,2,T]`（横向中等尺寸 5 s 约 3.6 MB）。拼接时不会从渲染好的视频里重新读取任何内容，因此不会损失画质。
2. **固定最后 22 帧。** 续接会取前一个片段的最后 22 帧（7 个 latent 步，约 0.9 s），逐帧作为条件放到新片段开头的 22 帧位置，并在整个生成过程中保持不变（`continue_latent_path` / `continue_frames`、`h3_continuation_plan`）。这就把 FL2VA 的首帧/尾帧条件控制扩展到了中间帧：每一步都锚定在自己那一帧的时间上（文本长度 + 帧 x 5/3）。最后一帧仍沿用原公式，因此没有续接的生成结果不变（用一个首帧视频检查过，画面和声音逐位相同）。续接本身就是一次 FL2VA 生成，所以只需要 FL2VA 及其缓存，不需要 Ref2VA（除非第一个片段用了参考）。
3. **带上声音。** 前一个片段在这 22 帧里的声音（37 个音频 latent 步，约 0.92 s）会被放到新片段的时间线上，使其结束位置与固定帧的结束位置对齐，同时对到新片段的 40 Hz 音频网格上。使用对口型时，声音就是音频文件本身，因此不固定任何声音。
4. **在重叠处拼接。** 续接片段的前 22 帧和前一个片段的最后 22 帧几乎一模一样。拼接时，AVFoundation 会把片段分到两条交替使用的视频轨和两条音频轨上，并在这 22 帧内把画面不透明度和音量从一段渐变到下一段（`JoinedVideoExporter`）。片段都对齐到整帧网格，并补偿携带声音对齐到音频网格时产生的偏移（最多 8.3 ms，取决于前一个片段的长度）；接续生成的片段长度（175 和 124 帧）指的是不含偏移的长度。
5. **跑链式流程。** 接续生成会根据长度决定片段数量（每个片段贡献其长度减去 22 帧，最后一个会缩短以适配剩余长度），然后重复步骤 2-4，每段的 seed 依次加一。使用对口型时，音频起点每段前进 (frames - 22) / 24 s。

在 24 GB M5 上以横向中等尺寸测量：

- 在 22 帧的重叠区间内，画面平均相差约 3/255；重叠部分的声音与生成声音的相关性为 0.86-0.93，使用对口型时高于 0.99。
- 由于条件被固定住，续接比新片段多花约 20%（5 s 为 446 s 对 364 s）。
- 由三个片段组成的 15 s 比一次 362 帧生成少花 23-25% 的时间。
- 每个片段只能看到其之前的最后约 0.9 s，因此在很多片段之后，场景可能会缓慢漂移（例如，日落逐渐进入视野）。

### 本文所遵循的实现

续接和拼接的做法借鉴了下面这些 ComfyUI 实现的思路。我们没有使用它们的任何代码：这些思路都已在本仓库的引擎（C）和应用（Swift）中独立实现。

- [ComfyUI-H3-Motion-Context](https://github.com/NikoDemon80/ComfyUI-H3-Motion-Context)（NikoDemon80，GPL-3.0）：把前一个片段的最后几帧逐帧固定为下一个片段开头的条件，并把其尾部声音放在相同的时间位置。据作者说，把声音放到时间线上之后，原本相似却不连贯的声音变得连贯了。
- [ComfyUI-noEmbryo](https://github.com/noembryo/ComfyUI-noEmbryo)（noembryo，MIT）中的“H3 Motion Context Clip Stitcher”：每次只解码一个片段保存的 latent，并对重叠部分（22 帧或其他整数个 latent 步）的画面和声音做交叉淡化。
- 把两者结合起来的工作流 [Endless MiniMax H3 (with Endless LipSync)](https://civitai.com/models/2909076)（NikoDemon80，Civitai）：长视频加对口型。

## 计算模式

DiT 约 37 GiB 的 BF16 权重，每次生成都必须想办法送到 GPU 上。共有三种互斥模式，都可以在应用的计算模式选择器（或 API 的 `compute_mode` 字段）中选：

| | Int8 注意力缓存 | 常驻 | SSD 流式 |
|---|---|---|---|
| 应用 / API 值 | Fast, int8 cache / `attentionCache` | Resident, no cache needed / `resident` | Memory-saving, SSD streaming / `ssdStreaming` |
| 设置 | 一次性构建缓存（需要时应用会在界面里提供该选项；每个 checkpoint 约 28s，写入约 18 GiB 的 int8 缓存文件） | 不写磁盘——而是在加载时原地量化（同样是 ~28s 的成本，每次启动/切换模型都要再付一次） | 无——按原样读取 checkpoint |
| 速度 | 实测最快的路径 | 与缓存路径相当（也没有每步的磁盘 I/O） | 较慢；一个 22 帧/512 方形片段测得 141s，而缓存路径约 78s（均为 20 步） |
| 内存 | int8 量化权重通过双缓冲槽流式传输 | 所有 DiT 块同时常驻——在支持 tensor 的 GPU 上约 18 GiB（int8 量化），否则是完整的约 37 GiB BF16 | 同一时间只有 2 个 DiT 块常驻（约 2 GiB 跟踪存储） |
| 要求 | M5 级 GPU（Metal 4 TensorOps / int8 路径） | 任意 Apple Silicon GPU（没有 tensor 硬件时回退到 BF16 常驻）——适合内存充裕的 Mac | 任意 Apple Silicon GPU |
| LoRA | 是 | 是 | 是 |

缓存格式的完整细节——版本管理、`model_kind`/`model_id` 不匹配防护——见 [h3_attention_cache.c](../src/model/h3_attention_cache.c)。也可以用 `build_attention_cache <FL2VA/transformer dir> <output file>`（`make build_attention_cache`）单独构建缓存，或指向模型根目录，一次性构建 FL2VA 和 Ref2VA 两种缓存。

#### 曲线形式 AdaLN（实验性，`H3_ADALN_CURVE`）

每个 DiT checkpoint 里约有 24 GiB 属于 AdaLN：每个块都有一个作用于 `silu(time embedding(t))` 的 [96768, 2688] 投影。它唯一的输入是标量时间步，所以输入落在一条平滑曲线上。`build_adaln_curve <transformer dir> <output file>`（`make build_adaln_curve`，约 7 s）会把这条曲线投影到 32 维基底上，每个投影存为 [96768, 32]，再加一张 4097 点的曲线坐标表——文件共 611 MiB，布局与 ComfyUI 的曲线形式（“pruned”）checkpoint 相同。设置 `H3_ADALN_CURVE=<file>` 后，引擎从中构建 AdaLN 调度只需约 0.01 s，而读取完整的密集投影要约 8.5 s。

在已发布的 FL2VA checkpoint 上，对于全部 51 个投影以及应用实际使用的调度，曲线形式的值与精确 float64 计算之间的偏差和密集 BF16 路径一样小（两者相对 L2 均为 1.5–1.7e-3，也就是 BF16 舍入误差）。两者并非逐位相同，所以相同 seed 会得到略有差异的视频。曲线文件会记录来源 transformer 的指纹，并拒绝用于其他 transformer（FL2VA 和 Ref2VA 各需构建一个）。目前这只省时间，不省磁盘空间：密集权重仍留在 checkpoint 里，直到计划中的导入包把它们去掉。

应用在所有计算模式下都默认启用它（General Settings > Generation：“Speed up the condition computation with an approximation”）。用某个模型生成时，会在该模型的 int8 缓存旁构建 `adaln_fl2va.curve` 或 `adaln_ref2va.curve`（约 7 s，界面显示“Preparing the computation (first time only)”）；权重有变化时会重建，构建失败则回退到密集投影。

不限长的生成时长*和*过大的参考视频，最终都会撞上同一个上限——参见下一节。

### 库级配置

引擎本身（`h3_dit.c`）会直接读取若干环境变量——`H3_ATTENTION_CACHE`、`H3_ATTENTION_CACHE_DIR`、`H3_INT8_STREAM_MLP`、`H3_QWEN_PREFETCH*`、`H3_ZERO_COPY_WEIGHTS`、`H3_VAE_TILE_PIXELS`、`H3_VAE_INT8`、`H3_DIT_COMMAND_BLOCKS`、`H3_PROFILE`，以及一长串 `H3_DISABLE_*`/`H3_USE_SLOWER_*` 风格的 A/B 诊断开关。这些开关对任何直接链接 `libh3.a` 的人都可用；应用本身正常使用时并不依赖它们，而是通过自己的 UI 和 `H3GenerationParams` 驱动同样的底层选项。它们在源码中的使用处都有说明（可从 [h3_dit.c](../src/model/h3_dit.c)、[h3_gpu.m](../src/gpu/h3_gpu.m) 和 [h3_attention_cache.c](../src/model/h3_attention_cache.c) 看起）。

### 完整注意力如何执行（issue #2）

DiT 的完整注意力（bf16，56 个头，片段中的每个 token 都是查询：960x544 下 5 s 约 17k 行，1344x768 下 37k 行）在本项目的开发机上（Apple10 GPU，macOS 26）是一次 MPSGraph `scaledDotProductAttention` 调用，并在那里验证到了 37k 行。一台运行 macOS 15.8.2 的 M2 Max 却在该操作的 encode 内部中止（`EXC_CRASH (SIGABRT)`，位置在 `h3_gpu_sdpa_bf16` 下的 `GPU::ScaledDotProductAttentionOpHandler::encodeNDArrayOp`），发生在 DiT 的第一个块上，而此前文本编码器的小型 bf16 SDPA 调用已经跑过。没有完整崩溃报告，就无从知道断言内容；这个现象符合那种会实际分配出 `[56, S, S]` 分数矩阵（数十 GB）、从而触发 MPSNDArray 大小限制的版本。因此 `h3_gpu` 会在第一次调用之前先决定执行方式（`h3_gpu_set_sdpa_mode`、`h3_gpu.h`）：

- **full**：上述单次调用。在运行 macOS 26 或更高版本的 Apple10 GPU 上自动选择。
- **chunked**：把同样的注意力拆成分块执行——一次处理一组头；如果单个头的分数矩阵仍超出预算（默认 1 GiB），就一次只处理一个头再加上一块查询行。每一块都对全部 key 做完整 softmax，因此不需要重新归一化，算出来的结果完全一样；各块通过 MPSNDArray 缓冲区偏移访问 Q/K/V 和输出中连续的 head-major 区间，每次调用时把行主序输入转置到 head-major 暂存区（单次调用图内部也是这么做的），需要时再把结果转置回来。其他情况下自动选它（任何 macOS 上的 M1 到 M4）。在 M5 上，18k 行时它和单次调用一样快（每次调用 0.84 s 对 0.93 s，56 个单头分块），占用更小（探测进程 2.3 GiB 对 4.7 GiB），结果在 bf16 舍入范围内一致（最大 0.001）。
- **explicit**：同样分块执行，但注意力改用 MPSGraph 的 matmul / f32 softmax / matmul 拼出来，而不是融合操作，适用于该操作本身行为异常的机器。约慢 3.5x，仅供诊断。

`H3_SDPA_MODE=full|chunked|explicit` 和 `H3_SDPA_SCORE_BYTES=<bytes>` 可以覆盖上述选择（用于诊断；应用本应能自行正确选择），`H3_SDPA_LOG=1` 则会为每种不同的调用打印一次操作系统、GPU、family、模式、dtype、batch、序列长度、头数、head_dim、布局、分块计划和缓冲区大小。批量 SDPA 调用（SwiftVR 的窗口）规模很小，仍沿用单次调用图。文本编码器的因果注意力（Qwen，64 个查询头对 8 个 KV 头）在最多 7,936 个 token 时使用自己的内核；超过之后，长参考提示词以前会落到同一个带 S x S 掩码的单次调用 MPSGraph 操作上。现在除了 **full**，该回退也分块运行（`h3_gpu_gqa_causal_graph_bf16`）：每块处理一个 KV 头对应的八个查询头加上一块查询行，key 只取到该块最后一行，因果掩码在图中按坐标构建。在强制分块的 M5 上，8,200 个 token 时每次调用 0.25 s（单次调用 0.20 s），16,384 个 token 时 0.50 s（单次调用 0.80 s），探测占用分别为 1.07 和 1.94 GiB，与单次调用吻合到 0.0005；`./h3_sdpa_tests --probe-gqa 9152` 会跑这样的形状。
在最多 7,936 个 token 时，这个内核以前把每条分数行放在线程组内存里，几千个 token 时每个 GPU 核心还能分到一个线程组的空间，而且每个查询头都要把所有 key 和 value 重新加载一遍。现在它把分数行放进 256 MiB 的设备暂存区（按查询行分批），并在一个线程里跑一个 KV 头对应的八个查询头，每个都沿用以前相同的 key、fma 顺序和 128 宽规约（`h3_gqa_causal_group_bf16`；其他头比例用 `h3_gqa_causal_rows_bf16`），因此输出与旧版逐位一致：`tests/test_sdpa.c` 会逐一比较每个值。在 M5 上、64/8 头时每次调用：64 个 token 快 2.1x，1,000 个快 2.7x，3,428 个快 4.0x，6,416 个快 6.8x（6.89 s 到 1.01 s），7,900 个快 8.8x。一次使用六张 1344x768 参考图像的 Ref2VA 运行（6,104 个 Qwen token，1344x768 x 22 帧，2 步，SSD 流式）写出的帧逐字节相同；其文本编码器从 333 s 降到 75 s，整个运行从 728 s 降到 469 s，峰值内存多 0.25 GiB（11.41 对 11.15 GiB）。`H3_GQA_ROWS=0` 可恢复旧内核以便比较。`tests/test_sdpa.c`（`make h3_sdpa_tests`）会对照 CPU 参考检查每种模式和布局，`./h3_sdpa_tests --probe 18432 56 128` 会在三种模式下运行真实形状，最后运行单次调用路径，这样在那里崩溃的机器会在打印完分块数据之后才崩溃。M5 上的完整生成（960x544，49 帧，4 个 Turbo 步，8887 个 token）：int8 缓存路径在两种模式下都耗时 169 s（DiT 114 s 对 110 s），非 M5 模拟（`H3_NAX=0`，SSD 流式，M2 所走的路径）为 313 s 对 314 s，DiT 峰值为 4.42 对 4.90 GiB（head-major 暂存区）；在该形状下，分块注意力输出在两种布局下都与单次调用匹配到 0.0005（一个 bf16 ulp）。最终视频仍然不同（模式之间的 PSNR 为 17 到 24 dB），因为 4 步 Turbo 运行会在 200 次注意力调用中放大 ulp 级差异——与 int8 缓存和 bf16 路径之间的差异幅度相同（21.7 dB）。**尚未在报告问题的机器上确认**（M2 Max，macOS 15.8.2）；参见该 issue。

## 速度模式

速度模式与计算模式独立，由高级设置（或 API 的 `speed_mode`）决定引擎采用多大程度的近似：

| 模式 | 引擎设置 | DiT 阶段，512x512 / 124 帧（5 s）/ 20 步，M5 |
|---|---|---|
| Standard（`quality`） | 精确；whole-velocity `reuse` 由设置决定（默认 2） | reuse 1 时 557 s |
| Fast（`fast`） | transformer 核心跨 4 步复用，`reuse` 1 | 204 s（约 2.7x） |
| Fastest（`fastest`） | fast + token 缩减 | 189 s（约 2.9x） |

两种更快的模式都会改变采样轨迹，所以相同 seed 得到的构图会与 standard 不同。核心复用会随步数缩放（steps / 5，最多 4），因此 4 步 Turbo LoRA 运行，实际上只剩下 token 缩减在起作用。引擎不会把核心复用和大于 1 的 whole-velocity `reuse` 一起用，所以这些预设以 `reuse` 1 运行；之前存储的 `reuse` 设置仍会保留，并在 standard 下重新生效。

所有模式都会用满全部 50 个 DiT 块。在 0.2.0 之前，更快的预设还会跳过 5 个按 gate 排名的块（50 个里用 45 个）；这会破坏音频（出现带音调频段的响亮宽带噪声），所以 0.3.0 放弃了这一做法。块数仍可作为单独的高级设置“层数”使用（35–50，默认 50，即 API 的 `dit_layers`），并会警告块数太少可能破坏音频。现在省略块时，用的是 HyperFlow H3 Flash（一个蒸馏版 H3）的顺序：先移除 6、21、22，再移除收缩得最多的那些（8、12、23、9、11、4、7、……），而不是 gate 最小的块：在 47 层时，常规模型上的音频保持得和 50 层一样好，pi-H3 也是如此，尽管按 gate 排名已经让它变噪；到 45 层时两者都破坏了音频，gate 排名则差得多（`H3_DIT_LAYER_POLICY=gate` 可恢复旧顺序；plans/PI_H3_PLAN.md 8.14）。

省略顺序也可以改用 H3-Tiny 的（高级设置中的“省略顺序”，API 的 `dit_layer_order`：`h3tiny`）。H3-Tiny 是 H3 的 17B 剪枝版本，它测量了每个块对视频和音频 token 的改变程度；这个顺序先省略影响最小的块，并保留音频最依赖的十二个块：10、7、9、11、8、13、15，在 42 层时是 6（H3-Tiny 17B 移除的八个块），接着是 16、14、12、21、19、20、24。在尝试过的场景中（一只猫、环境声、两个人说话、一把小提琴、参考图片；pi-H3 4 步和 2 步以及常规模型），HyperFlow 的顺序在 42-43 层时会破坏背景声音，而 H3-Tiny 的顺序能把音频保持到 42 层。到 42 层时，两种顺序都会在 pi-H3 2 步和常规模型中只显示出两张参考图中的第二张；43 层（6 还在）则能保留住。40 层时两种顺序都会破坏音频。42-43 层时去噪大约缩短 15%（plans/H3_TINY_PLAN.md 2-3）。

### 快速模式（实验性）

高级设置中 Attention (experimental) 下的 Fast (int8)（API 的 `fast_attention`）会让 DiT 的注意力改走 [ccv](https://github.com/liuliu/ccv) 的 int8 注意力内核，输入输出为 BF16，不再使用引擎自己的路径。它默认关闭，且只在可用时显示：应用必须以链接了 ccv 的方式构建（发布版 `.dmg` 已经链接了 ccv；参见[原生应用](BUILD.md#native-app)），同时 GPU 必须具备神经矩阵加速器（M5）。在其他环境请求它会直接报错，绝不会悄悄回退。

在 24 GB M5 上以 768x768、15 s、20 步、seed 7 测量（命令行驱动）：13727 s → 9506 s（1.44x，省 70 min），峰值内存占用 21.09 → 22.35 GiB。收益随画布尺寸和片段长度增长，在 256x256 下几乎为零；它还能叠加在速度预设之上（见下表）。相同 seed 会得到与 standard 不同的视频。对多个提示词和 seed 的并排对比没有发现一致的质量损失，但这并不能证明两者质量相同。

### Sol-Attn（实验性）

Attention (experimental) 下的 Sol-Attn (sparse)（API 的 `sol_attention`）会让 DiT 的注意力改走 ccv 的 int8 Sol（块稀疏）内核（`NAInt8SolAttentionKernel`）：以 64 个 token 为一块，通过摘要进行比较，距离远且影响小的块用摘要来近似。与 pi-H3 发布者的做法相同，前 2 个块仍走常规路径，视频之前的行（文本、条件、音频）从不做近似。稀疏度对应 ccv 的阈值 `tau`：Faster 为 0.5，Fastest 为 1.0（API 的 `sol_tau`）。它需要快速模式所要求的条件，但不能与快速模式同时启用。

在 24 GB M5 上测量，pi-H3 2 步，pixel head 864x480，124 帧（命令行驱动，沿用应用的设置，各跑一次）：137.3 s → 101.3 s（0.5）和 94.7 s（1.0），峰值内存多约 1 GB。两个场景的画面都保持住了，没有可见的块接缝，但构图与 standard 不同，音频大了 4 到 8 dB。

不使用 pi-H3 时（通过应用的 API，int8 注意力缓存，20 步，`reuse` 2，猫的提示词，seed 7，5 s，各跑一次），去噪耗时如下：

| 尺寸 | Standard | Fast (int8) | Sol 0.5 | Sol 1.0 |
|---|---|---|---|---|
| 512x512 | 307.4 s | 296.3 s (-4%) | 256.9 s (-16%) | 246.4 s (-20%) |
| 960x544 | 861.6 s | 749.8 s (-13%) | 654.0 s (-24%) | 541.6 s (-37%) |

在 960x544 下，峰值内存从 4.71 GiB 升到 6.89 GiB（交给 Sol 的 FP16 Q/K/V 和输出，再加上 ccv 的暂存区；这些都会随 token 数增长，而内存计划没有把它们算进去）。画面保持住了，没有接缝，与 standard 相比 PSNR 为 16 到 20 dB，和 fast 模式的差距大致相当。音频在 512x512 下轻了约 10 dB，在 960x544 下则基本相同，所以 pi-H3 中看到的音频变响并不是普遍现象。10 s 或更长的片段、图像输入、SSD 流式和速度预设都还没用它试过。细节见 [`plans/PI_H3_PLAN.md`](../plans/PI_H3_PLAN.md) 第 8.15 和 8.15.1 节。

### 实测生成时间

一组在 24 GB M5 上通过应用 API 运行的网格测试（2026-10-02/03）：方形，int8 注意力缓存，20 步，提示词“A cat playing with a ball of yarn.”，seed 7，各跑一次，计时为从请求到文件完成的墙钟时间。Standard 使用默认 `reuse` 2；fast 和 fastest 使用 `reuse` 1 加核心复用 4。每个单元格是快速模式关 / 开。

| 尺寸 | 长度 | Standard | Fast | Fastest |
|---|---|---|---|---|
| 256x256 | 5 s | 1:34 / 1:39 | 1:08 / 1:09 | 0:58 / 0:58 |
| 256x256 | 10 s | 2:54 / 2:54 | 1:48 / 1:48 | 1:28 / 1:28 |
| 256x256 | 15 s | 4:24 / 4:19 | 2:44 / 2:44 | 2:08 / 2:08 |
| 512x512 | 5 s | 5:59 / 5:39 | 3:44 / 3:29 | 2:44 / 2:38 |
| 512x512 | 10 s | 15:56 / 13:35 | 9:25 / 8:10 | 6:14 / 5:39 |
| 512x512 | 15 s | 30:08 / 24:27 | 17:16 / 14:10 | 11:05 / 9:25 |

- 片段越大、越长，预设带来的帮助越明显：相对 standard，fast 快 1.4–1.75x，fastest 快 1.6–2.7x。
- 快速模式在 256x256 下没有作用（5 s 时反而比 standard 慢 5%）。在 512x512 下，5 s 节省 3–7%，10 s 节省 9–15%，15 s 节省 15–19%，包括预设在内。15 s 512x512 片段的最快设置——fastest + 快速模式——耗时 9:25，而 standard 为 30:08。
- 在 256x256 下，时间大致与长度成正比（5/10/15 s 为 1 : 1.9 : 2.8），在 512x512 下增长更快（standard 为 1 : 2.7 : 5.0）。
- 36 次运行的 swap 都保持在 559 到 715 MiB 之间：512x512 15 s 能塞进 24 GB。

## LoRA

适配器从不会被融合进缓存文件。[h3_lora.c](../src/model/h3_lora.c) 在每次生成时把每个文件读取一次，把其中的张量映射到引擎自己的权重布局（ComfyUI 和 diffusers 以连续存储方式保存注意力的 q/k/v，官方 checkpoint 则按头交错存储；diffusers 还会交换 SwiGLU `fc1` 的两半），并沿 rank 方向拼接整个堆栈。每当一个块的权重到达 GPU——常驻权重在加载时一次，流式权重（int8 缓存、SSD）每一步——每个投影都会用一次原地 matmul 加上 `Σ strength_i · alpha_i/rank_i · B_i A_i`。这个 delta 远小于一个 int8 或 BF16 步长，因此用随机舍入加入（直接四舍五入会悄悄丢掉其中大部分）；舍入噪声是确定性的，所以相同 seed 能复现相同的视频。

覆盖范围：50 个 DiT 块和 2 个 token-refiner 块的 `qkv`、`out`、`fc1`、`fc2`。文件中的其他内容（`adaln_proj`、`final_layer`、……）会被忽略，模型管理器会显示这类张量有多少个。在 M5 上以 512x512 / 39 帧 / 4 步测量：lightx2v Turbo LoRA（rank 128，覆盖全部 50 个块）使用 int8 缓存时每步增加约 1.8 s（7.5 → 9.3 s），使用 SSD 流式时约增加 2 s（11.9 → 13.9 s）；再叠加一个 rank-16 LoRA 则没有可测量的开销。它的 diffusers 和 ComfyUI 发行版会生成逐位相同的视频。

### 步进规则与音频偏移

引擎通常按官方流水线的 Euler 规则步进。有些少步蒸馏模型改用 **re-noise** 规则来训练——也就是 ComfyUI `lcm` 采样器的规则，LCM/DMD 风格的适配器一般推荐用它：每一步都用模型给出的 velocity 算出干净 latent 预测 `x0 = x + σ·v`，下一步则从下一个 sigma 处的全新噪声开始，`x = (1 − σ_next)·x0 + σ_next·ε`。噪声由 seed、步数和元素位置哈希得到，所以相同 seed 仍能复现相同视频（`h3_params.sampler`；[h3_host.c](../src/core/h3_host.c)，以及 [h3_shaders_blocks.metal](../src/gpu/h3_shaders_blocks.metal) 中的 `h3_renoise_bf16`）。Re-noise 每一步都要重新求值，因此去噪器复用只能为 1。有些适配器训练时用的音频 sigma 偏移也不是引擎默认的 3（`h3_params.audio_sigma_shift`）。

模型管理器中的每个 LoRA 都有这两个设置：

- **步进规则**：Auto、Euler 或 re-noise。Auto 会采用文件元数据里声明的值，没有声明就用 Euler；绝不会根据文件名去猜。目前只有 DMAD 的文件会声明（其 `sampling` 元数据写着“re-noise step rule”和“audio shift 2”）；其他适配器请按发布者的说明设置。
- **音频偏移**：留空表示使用元数据中的值；元数据也没有时用默认值 3。

只要任一已启用的 LoRA 要求 re-noise，任务就会用 re-noise；音频偏移以堆栈顺序中第一个为准。设置摘要和每个项目视频的记录都会显示这两项。

pi-H3 适配器的音频偏移默认是 12，也就是视频的偏移，而不是 3。发布者的流水线（LakonLab）把音频放在偏移 3 上，但在那里，已发布适配器的音频预测在最后几个低音频 sigma 处（2 步时为 0.62，4 步时为 0.36）会变成 100 Hz 以下的响亮隆隆声，不管有没有 pixel head，也不管是 672x384 还是 1344x768，情况都一样。改用视频的 sigma 后，4 步时所有试过的场景噪声底都降低了 20-30 dB，接近 20 步的水平，构图和运动不变；2 步时，四个场景降低了 16-25 dB，但第五个场景（512x512，3 s）里隆隆声仍在。把该条目的音频偏移改成 3 就能恢复发布者的时序。细节见 [`plans/PI_H3_AUDIO.md`](../plans/PI_H3_AUDIO.md)。

在 M5 上以 448x256 和 672x384、5 s、4 步、3 个提示词 x 2 个 seed 做对比（DMAD 用 re-noise 和音频偏移 2，对照使用 Euler 的 lightx2v Turbo v1.2 LoRA）：两者耗时相同。Turbo 的细节明显更多；不过它在 12 个视频中有 4 个出现彩色光斑或乱码的硬字幕，DMAD 则没有，代价是 DMAD 的音乐轻了 6-11 dB。改用 Euler 规则运行时，DMAD 看起来平淡发虚——请使用适配器训练时所用的规则。Turbo 是 Euler 适配器，用 re-noise 时会出现重影。

## 参考条件控制的成本：为什么更大的参考并非没有代价

Ref2VA 的参考并不会编码一次就缓存起来——DiT 在每一层、每个去噪步都会把它和主视频/音频 latent 一起重新做注意力。注意力的成本至少随 token 总数呈二次增长，所以更大或更长的参考会让*整个*生成的成本成倍上升，而不只是多一次编码的开销。实测过的大型/长参考案例跑了 4 个多小时才完成（结果正确，但很慢）。上文说的按内存自动调整尺寸能降低极端情况的风险，但改变不了这种缩放关系。

**如果带参考的生成异常缓慢**：请换用更小/更短的参考、减少去噪步数，或调高 `reuse`。真正极端的情况会直接返回明确的错误（MPSGraph 回退路径有 512 MiB 的注意力掩码上限，见 [h3_gpu_attention.m](../src/gpu/h3_gpu_attention.m)），而不是冒险因内存不足而崩溃。

### 在运行前检查请求

`h3_plan_generation`（h3.h）不用加载权重、也不用解码媒体，就能在半秒左右算出一次生成需要什么：它读取每个参考的尺寸和长度，选出生成要用的画布和帧数，用同一套代码统计文本编码器和 DiT 的 token（如果实际生成时计数不同会给出警告），并估算各阶段的峰值内存。`h3_generate` 会先调用它，在加载任何内容之前就拒绝结论为“过大”的请求；`H3_PREFLIGHT=0` 可跳过这一步。应用会在参考列表下方显示计数，并根据结论禁用 Generate 按钮；`H3SPIKE_PLAN=1` 会让 CLI 把这些信息打印出来。

- **Token。** 参考视频每 4 帧会增加 `(W/32)*(H/32)` 个 DiT token，每 24 帧增加同样数量的 Qwen token；读取的长度最多与输出一致。曾让一台 24 GB Mac 重启的 243 帧 1120x640 参考，增加了 42,700 个 DiT token 和 7,700 个 Qwen token，使 256x256 输出的 DiT 序列从 5,522 个 token 涨到 55,922 个（Qwen 的输出也会变成 DiT 行，其中包含图像 token），DiT 计算量约为原来的 26 倍。
- **限制。** Qwen 自己的因果注意力内核最多接受 7,936 个 token（这个上限来自原内核把 F32 分数行放在 32 KiB 线程组内存里；保留它是为了让更长的提示词维持原有结果）；超过之后会走 MPSGraph 回退，超过 16,384 个 token 则直接拒绝。规划器会提前拦下这些情况——而不是等参考视频编码了好几分钟之后——并对回退给出警告。在运行 macOS 26 或更高版本的 M5 上，回退是一次调用，只多占其掩码和 0.25 GiB（9,261 个 token 时为 7.84 GiB）；在其他机器上它分块运行，按 1.1 GiB 加每 token 36 KiB 计算（在强制分块的 M5 上，16,384 个 token 时实测比输入多 1.3 GiB）。
- **内存。** 每个阶段的内存由固定部分加每 token 部分构成，用 `H3_MEMORY_TRACE=1` 在 24 GB M5 上测得（GGUF 导入、SSD 流式、应用的 `H3_QWEN_PREFETCH_DEPTH=1`），并与各阶段自己的分配核对：文本编码器 4.8 GiB（每多预读一层加 1.8 GiB，有图像或视频时再多 0.5 GiB），再加每 token 253 KiB（其中 176 KiB 是自己的缓冲区，其余是它注入的视觉输出和它的输出）；Qwen 视觉塔 1.5 GiB，加最大图像每 patch 39 KiB；DiT 4.0 GiB 加每 token 199.5 KiB（实测 190），当线性层以 int8 运行时则是每 token 126 KiB（带 tensor 单元的 GPU，且不使用 SSD 流式或 HyperFlow checkpoint；使用 int8 缓存时实测 116），另外每个文本行多 64 KiB；视频 VAE 编码器则是其分块估算，加上解码后的参考（F32）和 0.6 GiB。每次实测运行都低于估算值。超过 RAM 的 85% 判为“紧张”（预计会 swap），超过 125% 判为“过大”，因为把 swap 耗尽正是 Mac 重启的原因。
- **时间。** DiT 成本比是相对于同一项不带参考的生成算出来的，统计了每 token 的投影开销和每对 token 的注意力开销（在 26,880 个 token 时两者相等）。应用用它来缩放去噪时间的估算，再加上按每像素帧 14 µs（在 M5 上实测）计算的参考视频 VAE 编码。
- **测量。** `H3_MEMORY_TRACE=1` 会打印每个阶段的峰值占用，由进程内的一个线程每 20 ms 采样一次。`H3_MEMORY_LIMIT_GIB=n` 会在占用超过 n GiB 时终止进程：用来测量那些可能放不下的任务，因为一旦 Mac 开始大量 swap，另一个进程里的监视器（`ps`）也会卡住。
- **编码器使用自己的自动释放池。** 测量发现，每次 Qwen 视觉调用（它有自己的 GPU 和权重）都会留下约 1 GiB 的自动释放 Metal 对象，直到整个生成结束才释放；对于 243 帧参考的 11 个双帧块，累计约 11 GiB。现在 `h3_generate` 里的视觉、视频 VAE、音频 VAE 和文本编码器调用各自跑在一个池里（`h3_autorelease_push`）；连续三次视觉调用稳定在 1.2 GiB。

### RefMods：保存的参考 latent

RefMod（`h3_refmod.h`）是一种 `.safetensors` 文件，用来保存原本每次都要由参考路径重新计算的内容：Ref2VA 视频 VAE 对图像或视频的归一化 latent，F16 `[1,24,T,H,W]`，或音频 VAE 的 `[1,32,2,T]`；头部带有一段 `refmod_meta` JSON 字符串（名称、类型、模式、latent 尺寸、来源、格式版本）。格式与 ComfyUI 节点包 [ComfyUI-MiniMaxH3Mod](https://github.com/Luisacaotica/ComfyUI-MiniMaxH3Mod)（MIT）相同：可以读取格式 2-4 的单文件和格式 5 的包（`ref_0..ref_N-1` 成员），而这里写出的文件是格式 4，所以也能在那个节点包里加载。我们没有复制它的任何代码；算术逻辑是按它的定义重新实现的，并对照 PyTorch 校验过（`tests/test_refmod.c`、`tools/dump_refmod_fixture.py`）。

- **在生成中。** `H3_REFERENCE_REFMOD` 是一种参考类型，带有 `strength` 和包成员 `member`。规划器和 `h3_generate` 读取文件头部获取其布局条目（`h3_refmod_reference`），根据成员内容把它计入 9 个图像 / 3 个视频 / 3 个音频输入；参考行按请求顺序打包，RefMod 的 latent 会在原本放置编码结果的位置加载并 patchify，音频成员则进入音频行。该 latent 正是此引擎自己的编码器会产生的值（`h3_real_refmod_test` 会把 Full RefMod 的行和普通路径对照检查到 F16 舍入），因此一张图像的 Full RefMod 就等于把该图像作为参考、使用 RefMod 自己的画布，省去了编码，也不经过 Qwen 的查看。画布是唯一的区别：普通图像参考会调整到输出面积（或在“max”策略下限制为 2048 px），而 RefMod 保持其制作时的尺寸（默认短边 1024 px），所以它可能比同一张图像作为普通参考增加更多参考 token。Qwen 拿到的是一个隐藏呈现（`H3_PRESENTATION_HIDDEN`），没有标签也没有视觉跨度；如果没有其他视觉内容，提示词会单独在 Ref2VA 文本编码器上编码。仅以 RefMod 为参考的生成仍会运行 Ref2VA checkpoint。适用于每条 Ref2VA 参考行的噪声增强，在这里也同样生效。
- **强度。** 1 表示直接使用存储的 latent。小于 1 时，和上游的 Apply 节点一样，latent 会向其模糊副本混合：`s*z + (1-s)*blur(z)`，其中 `blur` 先把 latent 平均池化到 `(t, max(1,h/8), max(1,w/8))`，再以三线性插值还原（`align_corners=False`）；音频 latent 则把每条序列沿时间池化到 `max(1,t/8)`。这是模糊，不是注意力权重，而且这里用 F32 计算（上游为 F16）。
- **制作一个**（`h3_refmod_extract`，“Save as RefMod…”表单，`POST /api/refmods/extract`），遵循上游提取器的规则：源只会缩小、绝不放大，短边最多 1024 px 且为 32 的倍数（之后短边至少 320）；视频保留 `min(F,16)` 帧均匀分布，并向下对齐到 17k+5 帧（少于 5 帧时只用第一帧），然后由 Ref2VA VAE 编码。**Full** 会存储该 latent。应用和 API 只制作 Full RefMod：在 2026-11-05 的测试中，一个角色的压缩 RefMod 只保住了粗糙的颜色，因此这个选项被去掉（在别处制作的压缩文件仍可加载）。引擎保留了上游的压缩功能，供测试使用。**Compressed**（上游叫“training”）会把它平均池化到长边 16 个单元的均匀网格（token 更少：一张 1024 px 图像的 2048 个变成 256 个），舍入到 F16，再用 Adam（lr 0.02，默认 500 步）细化，使其三线性上采样结果在均方误差上逼近完整 latent。压缩就这么多：不训练模型，不会学到任何关于人的信息，但会损失细节和运动。音频 RefMod 始终为 Full（最多 15 s，即参考音频的上限）。与上游的差异：帧从引擎计数的 24 fps 帧中选取，调整尺寸使用 AVFoundation 而非 Lanczos。
- **堆叠图像**（“Stack Images into a RefMod…”，`h3_refmod_extract_params` 中的 `image_paths`，API 中的 `"paths"`）遵循上游的“stack”来源，也就是已发布身份 RefMod 的形态（20-22 张 512 px 照片，Full）：2 到 32 张静态图，每张单独编码，再沿 latent 的时间轴拼接，每张图像占一帧；因此文件类型为“video”，`latent_t` = 图像数量，来源为“stack”。Full 模式下，第一张图像决定画布（短边最多到上限，这里默认 512），其余图像缩放以覆盖画布并在中心裁剪；压缩模式会把每张图像池化到第一张图像的网格，再对照它自身的编码做细化。真实测试会检查每个堆叠帧是否等于该图像单独制作的 RefMod。
- **未实现：** 上游的 `copies`、保留预设、逐步强度曲线、实验性的“解码后展示给 Qwen”路径、堆叠视频，以及把多个来源合并并掩码到同一个文件。包按成员逐个读取；应用只写单文件。

## AI 视频超分辨率（SwiftVR）

“Enlarge Video”除了调整尺寸、MetalFX 和 Real-ESRGAN 放大器之外，还提供引擎自带的 SwiftVR 实现（arXiv 2606.09516）：一个基于 Wan2.2-TI2V-5B 的单步视频修复模型，配有一个小型因果自编码器（Restoration-aware Autoencoder，ReAE）。设计和全部测量都在 `plans/UPSCALE_PLAN.md` 里；简要版本如下：

- **权重。** 不随应用捆绑。应用会从 Hugging Face 下载 20 GB 的 float32 safetensors，固定使用 H-oliday/SwiftVR 中最后一个在模型卡里声明这些文件为 Apache License 2.0 的修订版（`5e89ae51d1`，2026-09-24；该仓库后来的 Research License 依据其第 14 条，让较早的 Apache-2.0 发布版继续按 Apache-2.0 适用，且文件是同一批对象），在展示许可声明后下载到 `~/Library/Application Support/H3MacPi/Upscalers/SwiftVR`。对象 id 与固定值不符的列表会被拒绝；每个下载文件都会按其 id 校验 SHA-256（不一致的文件会被删除）；权重旁边会写入 `H3VSR_PROVENANCE.json` 和 Apache License 2.0 文本（`SwiftVRModelSetup.swift` 中的 `SwiftVRModel`；UPSCALE_PLAN 附录 A.5），随后一次性转换成 `.h3vc` 缓存：有 tensor 硬件的 GPU（M5）上用 int8（每行一个 scale，4.6 GB），其他机器上用 BF16（8.9 GB）。常量条件（时间步 1000、固定提示词的交叉注意力 key 和 value）会预先算进缓存，因此文本或时间嵌入器都不会运行。转换完成后，20 GB 的原始文件（`transformer/diffusion_pytorch_model.safetensors`）可以删除：它的指纹会先写进 `transformer/H3VSR_REMOVED`，之后缓存会对照这条记录而不是文件来校验（`h3_vsr_remove_original_weights`）。运行时只读缓存和几个小文件（config.json、ReAE、提示词嵌入），所以输出逐字节一致。若再次转换，需要重新下载。
- **流水线。** 输入先双线性缩放到目标尺寸，填充到 32 的倍数，然后由 ReAE（空间 16x、时间 4x、48 通道）按先 28 帧、后 24 帧的方式分块编码，自编码器状态会跨块传递；接着由 30 块 DiT 在一次前向中完成修复（`z_hq = z_lq - v`），最后解码。DiT 的自注意力采用无掩码的移位窗口方案（16x16 token 窗口，覆盖完整时间范围，窗口交替偏移半个窗口）；每个窗口只用自己拥有的行作为查询。分块完全遵循参考协议（最后一块填充到 4k+1 帧，并在前面接上前一块的 latent），因此输出与官方实现一致：与作者代码的 float32 运行相比，修复后的 latent 为 51 dB，8 位帧为 48 dB（int8；BF16 上分别为 60 和 51 dB）。
- **内核。** DiT 跑在跟生成器相同的 int8/BF16 TensorOps 线性层上；FFN 中 14336 宽的规约拆成两个 K 方向连续的一半来跑，GELU 融合进量化里。ReAE 的 3x3 卷积和 MemBlock 在带填充的 BF16“网格”上以抽头累加的 `matmul2d` 乘积形式运行（`h3_vsr_tapconv_bf16_nax`），其余层跑在小网格内核上；没有 tensor 硬件的 Mac 会回退到 F32 MPSGraph。
- **输出匹配。** 每个分块解码后的帧会按通道做偏移，使其均值等于输入的均值（模型输出整体偏亮约 3/255；由 `h3_vsr_open_params` 里的 `color_match` 控制，在一致性测试中关闭）。“SwiftVR 4x then shrink”方式（API 中的 `swiftVRFourX`）先以 4x 修复，再用标准缩放缩小帧（`HalvingChunkScaler`）：在柔和源上，盲测中它比直接 2x 更受欢迎（`plans/UPSCALE_PLAN.md` 附录 A.3），耗时约为四倍。
- **分块。** 当一块的估算占用（权重 + 每 token 约 150 KB + 每输出像素约 1.5 KB + F32 帧）超过 GPU 建议工作集的 90% 时，引擎会在 32 px 网格上把每帧切成大小相等的分块（重叠至少 128 px），每块用独立的 ReAE 状态和 DiT 做一次修复，再在重叠处用线性斜坡融合（`h3_vsr_tile_plan`、`h3_vsr_tile_weights`，内核 `h3_vsr_tile_accumulate_f32`）。分块数量取估算值能放下的最小值。在 24 GB M5 上，544x960 放大到 4x（2176x3840）会变成 2 x 2 个 1152x1984 分块：第一块约 44 s，之后每块约 40 s，峰值常驻 16.0 GiB（约为直接 2x 的五倍）。`H3_VSR_TILES=CxR` 可强制指定网格，`H3_VSR_TILE_OVERLAP` 可强制指定重叠值，用于测量。
- **成本（M5，24 GB，int8）。** 960x544 -> 1920x1088：每个 24 帧分块约 8.2 s（ReAE 编码 0.5，DiT 6.2，ReAE 解码 1.7），5 s 片段约 40 s，常驻 GPU 内存约 10 GiB。384x272 -> 768x544：每块约 4 s。进度按 DiT 块汇报，Cancel 会在块边界生效。生成、缓存构建或导入正在进行时，SwiftVR 会被拒绝，因为它需要占用整个 GPU。
- **工具。** `build_vsr_cache` 可在命令行转换权重；`tests/test_real_vsr.c` 会用官方实现的转储来校验引擎（`tools/dump_swiftvr_fixture.py`）；`h3_vsr_bench` 为单个分块各阶段计时。

## 逐帧 AI 修复（SeedVR2）

Enlarge Video 的“SeedVR2”方法是引擎自己实现的 SeedVR2-3B（`h3_seedvr2.c`）——ByteDance Seed 的单步扩散修复器，参照 mflux 的 MLX 实现编写，并逐阶段做了对照检查。设计说明和测量在 `plans/UPSCALE_PLAN.md` 附录 A.7 中；简要版本如下：

- **权重。** 直接读取 MLX affine 8 位导出（`mlx-community/SeedVR2-3B-mlx-int8`，固定修订版，已校验 SHA-256，上游为 Apache License 2.0 并已声明）：引擎在加载时于 GPU 上把每个线性层反量化成 BF16（约 1.5 s，常驻 6.5 GB）；VAE 的 F16 权重在 MPSGraph 路径上变成 F32，在 TensorOps 路径上变成 tap-major BF16。没有缓存文件，也没有转换步骤。（曾测过把 transformer 再量化为每行 int8，但没有采用：每帧快 0.8 s，但质量只有 41.8 dB 而不是 52 dB；`H3_SV2_INT8=1` 可开启。）
- **一次一帧。** 视频模型按参考实现处理图像的方式运行（T = 1）：输入帧先用 PIL 的双三次插值缩放到输出尺寸，填充到 16 的倍数，再由因果 3D VAE 编码（因果卷积的每个时间抽头看到的都是同一帧，因此各自折叠成一个 2D 卷积）；32 块 transformer 在 t = 1000 时，根据 [noise, latent, mask] 和固定文本嵌入一次性预测 velocity；随后 `z = noise - v` 被解码、裁剪，并用参考实现的小波 + L*a*b* 直方图迁移与输入做颜色匹配。视频的每一帧使用相同的噪声（同一个 seed），因此重绘出的细节在帧间保持稳定。
- **注意力。** transformer 的窗口注意力（在调整为 45×80 的 token 网格上使用 3×3 窗口，奇数块偏移半个窗口，58 个文本 token 追加到每个窗口）每个视频布局只构建一次：长度相等的窗口分批处理，q/k 按头做 RMS 归一化，并由一个内核完成旋转（窗口相对 3D RoPE），文本 token 的输出在各个窗口上取平均。
- **tensor 硬件上的 VAE。** 在 M5 上，VAE 跑在 ReAE 的填充 BF16 网格上：每个卷积都是 `h3_gpu_vsr_tapconv_bf16`（3×3 为 9 个抽头，1×1 为 1 个，残差在内部相加；步幅为 2 的卷积按奇数位置上的步幅 1 结果来处理），GroupNorm + SiLU 在网格上分三遍执行（`h3_sv2_grid_gn_*`），Upsample3D shuffle 也在网格上完成；只有两个注意力块走 F32 路径。transformer 的文本流在 128 行上运行，MLP 是 SwiGLU 内核两侧的两个线性层，所以它的所有线性层都用直接的 TensorOps 内核。`H3_SV2_VAE_F32=1` 会保留 F32 MPSGraph 路径（所有没有 tensor 硬件的 Mac 都走这条）。
- **数据（M5 24 GB）。** 在 512×288 帧上与 MLX 参考对比：编码器 latent 40.6 dB（F32 路径上为 45.7），解码器 59.4 dB（67.6），整帧 51.5 dB（bf16 舍入；参考本身跑的是 fp16）。672×384 → 1344×768：每帧 4.1 s（编码 0.7 s，transformer 1.9 s（受 GPU 限制），解码 1.2 s），峰值活动 GPU 内存 9.5 GiB；960×544 → 1920×1088：每帧 10.3 s，12.7 GiB。同一块 GPU 上的 F32 路径：1344×768 下为 6.1 s 和 10.9 GiB。附录 A.6 中测量的 MLX-Swift 移植，在同一输入上每帧需要 19.6 s。
- **开关。** `H3_SV2_TRACE=1` 打印各阶段耗时，`H3_SV2_SYNC=1` 让这些计时与 GPU 同步，`H3_SV2_NO_NAX=1` 让 BF16 线性层留在 MPSGraph 上，`H3_SEEDVR2_MODEL_DIR` 可让应用指向另一个模型文件夹。`make h3_seedvr2_tests` 会把每个阶段与参考转储比较（`H3_SEEDVR2_FIXTURE`）；`h3_seedvr2_cli` 可修复 PNG 帧。

## 在 H3 自己的画布上重新生成（Open-H3 Regenerate）

Enlarge Video 的“Open-H3 Regenerate”方法并不是帧缩放器：它会用片段自己的 latent，在更大的画布上重新跑一遍生成流水线，也就是 NVIDIA 的 Open-H3-Regenerate-2K 配方去掉其中的 LMS Sharp 部分（`plans/UPSCALE_PLAN.md` 附录 A.4 有带门槛的实验，A.5 有版本和许可信息）。由 `OpenH3Regenerate.swift` 驱动：

- **步骤。** 片段的 `.h3lt`（每次生成都会写入，`h3_params.save_latent_path`）先由 LBH 的 3D 卷积 latent 放大器加宽到目标网格（`h3_latent_upscale_file`，F32 MPSGraph conv3d，960×544 → 1344×768 × 37 个 latent 帧耗时 19 s）；然后运行 `h3_generate`，把 `initial_latent_path` 指向该文件，`video_sigmas` 由重绘强度决定：light（默认）为 0.4、0.2、0，medium 为配方里的两步 0.7、0.494118、0，strong 为配方里的三步 0.909375、0.857143、0.666667、0（不同的倍数可能得到不同的画面，`plans/UPSCALE_PLAN.md` 附录 A.8）。起始状态为 `(1 − σ₀)·z_up + σ₀·ε`，使用片段的 seed，随后是 Euler 步（CFG 1）；音频 latent 保持干净并带入输出，帧照常解码写出。LoRA 是 Open-H3 refiner（rank 384，强度 1）和 LightX2V Turbo v1.2（强度 1；加载器会应用其 alpha/rank），由普通加载器叠加在用户当前的 checkpoint 上，并使用用户的计算模式（FL2VA int8 缓存或 SSD 流式；始终是 FL2VA transformer，因为画面由 latent 承载，而且不输入参考）。提示词就是片段的提示词。
- **尺寸。** DiT 画布就是已发布的上限（`H3_MAX_PIXELS`，768×1344），所以输出就是画布本身：用所选倍数乘以视频尺寸，舍入到 32 的倍数，再按宽高比缩小直到放得下（`OpenH3Plan`）；672×384 × 2 正好是 1344×768，960×544 在任何倍数下都会变成 1344×768（宽高比变化 0.8 %），1024×576 也一样。这里不用引擎的内部渲染加主机放大路径：那条路径要求渲染画布的宽高比与输出完全一致且为 32 的倍数，对于 1920×1088 只有 960×544 满足。×2 尺寸的视频（其 latent 是帧尺寸的一半）按帧尺寸规划，latent 按更大的比例加宽。尺寸相同时，如果 latent 网格已经匹配，就跳过放大器。
- **适用条件。** 项目视频必须有自己的 latent，且帧数与片段一致：`H3LatentFileInfo` 会读取 `.h3lt` 头（`h3_latent_file_info`），帧数必须与记录相符。拼接视频只保留最后一个片段的 latent，因此要通过其片段来重新生成；导入的视频没有 latent。放大副本和续接一样，指向原视频的 latent。
- **权重（附录 A.5，步骤 3）。** 设置表单会下载固定修订版的 `lora/open_h3_regenerate_2k_lora.safetensors`（FP32，rank 576 = refiner 0–383 | Turbo 384–511 | Sharp 512–575，alpha = rank，强度已折叠进 B），校验其 SHA-256，然后由 `h3_lora_extract_ranks`（`h3_lora_extract.c`）逐张量流式处理，把 lora_A 的行和 lora_B 的第 0–383 列保留为 BF16（4.15 GB；合并文件的 `__metadata__` 会扩展来源和范围）；随后会删除合并文件。加载器把结果当作普通的 diffusers 布局适配器来读（`make test` 会在合成的合并文件上运行 `h3_lora_extract_tests`，并检查 `h3_lora_inspect` 能否识别它）。latent 放大器的 BF16 文件（与 LBH 仓库中的是同一对象），以及仓库的 LICENSE、NOTICE、README 和合并记录，都保存在它旁边；Turbo v1.2 在名称和大小匹配时会使用 LoRA 文件夹里的副本（写记录时会检查其哈希），否则从固定的修订版下载。记录（`H3VSR_PROVENANCE.json`）包含每个哈希、提取范围和许可声明；表单会显示 MiniMax H3 Community License 的声明和链接。
- **成本（附录 A.4 和 A.8，M5 24 GB）。** int8 缓存模式下 1344×768 × 56 帧：318 s，峰值 14–15 GB；表单据此按帧数 × 像素数估算（在应用里：672×384 × 56 帧 → 1344×768 用时 4:19）。与同尺寸 SwiftVR 的质量对比见 A.4：符合许可的配置（refiner + Turbo）能以生成级质量重绘纹理，但在那里的无参考指标上低于 SwiftVR，因此仍标为“实验性”。
- **开关。** `H3_OPENH3_MODEL_DIR` 可让应用指向另一个模型文件夹（`latent_upsampler/…`、`open_h3_refiner_r384_bf16.safetensors`、可选的 `turbo/…`）。

## 许可证

MIT——参见 [LICENSE](../LICENSE)。第三方声明（一项改编自 ccv FlashAttention 实现的 Metal 内核设计）见 [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md)。推理引擎源自 Salvatore Sanfilippo 的 [antirez/h3.c](https://github.com/antirez/h3.c)。

**发布生成的视频。** MiniMax H3 的许可证（其 Acceptable Use Policy 第 12 条）要求明确披露视频由 AI 生成。应用的“Export Video…”可以在右下角加上“AI-generated with MiniMax H3”（默认开启）；如果不用它，请使用平台的 AI 标签或描述。应用写出的每个 MP4 也会在文件元数据里记录这一点。

**视频会记录哪些自身信息。** 生成、拼接和导出的视频都带有一个 XMP 包（MP4 `uuid` box），其中包含 IPTC 标准字段（Photo Metadata 2025.1 / Video Metadata Hub 1.7）：`Iptc4xmpExt:AIPromptInformation`（提示词；拼接视频还包括每个片段的方向）、`AISystemUsed`（MiniMax H3）、`AISystemVersionUsed`（FL2VA / Ref2VA）和 `DigitalSourceType`（trainedAlgorithmicMedia），另外还有 `xmp:CreatorTool`，以及能重现该视频的设置（与其 `.json` 记录相同，绝对路径截断为文件名），以 JSON 形式放在 `h3macpi:GenerationSettings` 里。如果关掉 Export Video… 里的“Record the prompt and generation settings in the file”，则只记录它是 AI 生成的、由哪个模型制作。`exiftool -XMP:all video.mp4` 之类的工具可以读到它。
