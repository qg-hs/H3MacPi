# 静态图像生成（MiniMax H3 Image）与画廊 — 实现计划

[English](IMAGE_PLAN.md) | 简体中文 | [繁體中文](IMAGE_PLAN.zh-HK.md)

创建于 2026-11-14（基准提交 main 04ceaec）。本文把设计书《H3MacPi 静态图像生成与画廊的实现计划》（设计版 1.0，同日）对照 H3MacPi 的现行代码和上游分发包进行了具体化。设计书的方针（视频为初始模式、按用途明确模型名、图像与潜在成对保存、产品版不需要 Python）不变。改变的是推理侧的工作范围、VAE 的处理、图像尺寸、潜在直接利用的定位。

- 官方代码：https://github.com/MiniMax-AI/MiniMax-H3-Image （sha `40850901`。没有模型代码，只有 README 和 HTTP 客户端示例）
- 官方权重：https://huggingface.co/MiniMaxAI/MiniMax-H3-Image （sha `5f904730`，合计 204 GB）
- ComfyUI 格式的权重：https://huggingface.co/Comfy-Org/MiniMax-H3-Image （sha `0bb149f5`）
- 基准实现：https://github.com/Anionex/h3-image-mlx （`eccdf321`，Apache-2.0。3 个 Metal 内核为 MIT）
- P-H3-Image：https://huggingface.co/PrunaAI/P-H3-Image-Comfy （sha `44a0fb73`），diffusers 版 https://huggingface.co/PrunaAI/P-H3-Image （sha `7f98acef`）
- 为确认算法而阅读的实现：diffusers main `43e30028`、ComfyUI master `eee59185`

本文中的“确定”是指：H3MacPi 的代码是直接阅读的，上游是阅读了相应提交的源码、配置和 safetensors 头。代码未运行，权重本体未获取。未验证的点汇总在第 9 章。

## 1. 结论

1. **图像 DiT 不需要移植，扩展现有 `h3_dit` 即可。** 官方 H3 Image 的 DiT 与视频版同形（50 层、hidden 5376、56 头 × 128、张量名也相同），现有引擎已经能读取曲线形式 AdaLN 和 ComfyUI INT8 + ConvRot。需要添加的只有“无音频路径”和“按步的 PDD 头”。
2. **图像 VAE 解码器不是卷积而是 ViT 型**，与现有视频解码器同系。把常量改为可变即可。
3. **文本编码器与视频版是同一文件**（sha256 一致）。共用的验证已完成。
4. **官方模型是按 4MP 以上生成来设计的**，视频画布上限（600,000 px）在该支持范围之下。设计书的“1024 级初始尺寸”和“尺寸一致时直接利用潜在”，两者都要由阶段 0 的实测决定成败。
5. **潜在直接利用放到最后。** 能省的只有 1 帧的 VAE 编码，像素仍然需要供 Qwen 视觉编码器使用。只有潜在的保存从一开始就加入。

## 2. 已确定的事实

### 2.1 官方 H3 Image 的构成

**DiT**（`transformer/config.json`、diffusers `transformer_minimax_h3_image.py`）

- 50 层、hidden 5376、56 头 × 128（内部 7168）、SwiGLU FFN 14336、token refiner 2 层、patch (1,2,2)、输入输出 24ch（行 96 维）、文本 5120 维、33.1B。`audio_enabled: false`，没有音频投影和输出。
- 单流自注意力。列为 `[text | 参考图像 | 生成图像]`。
- 时间为 t = 1 − σ。没有 guidance 嵌入。AdaLN 为 6 部分 × 5376 × 3 模态 = 96768 行，模态为图像 0、文本 1。文本行使用与生成行相同的 t。参考图像的行固定为 σ = 0.001。
- RoPE 为 3 轴。t 轴上文本为 0..N−1，参考为 N, N+1, …，生成图像紧随其后。h/w 按面积归一化为 `(i/√(h·w) + (1 − n/√(h·w))/2)·32`。
- 输出经过共享的 `final_layer.norm` 后，进入步 i 专用的头 i。

**采样器（PDD）**

- 固定 6 步，σ = 1.0, 0.9675236940383911, 0.8875485062599182, 0.75, 0.5327739119529724, 0.23200887441635132, 0.0。不乘 shift。没有 CFG 和 negative prompt。
- 更新为 `x += (σ − σ_next)·v`（v 指向数据，F32）。初始噪声为 F32 的 [1,24,1,H/16,W/16]。
- 头的存储在分发包中不同。官方 `pdd_fused_heads.safetensors` 为 `video_out.weight` F32 [6,96,5376] 和 `bias` [6,96]，是 6 个完整的头。Comfy-Org 版为 `final_layer.video_out` [576,5376]，前 96 行是完整的头，其余 5 个是与第一个的差分（step k ≥ 1 为 head[0] + head[k]）。已与官方 6 个进行数值核对（附录 A.1）。元数据中有 `pdd_steps` 和 `pdd_sigmas`。

**文本编码器**

- Qwen3-VL 32B 的 `hidden_states[50]`（无最终 norm），hidden 5120。不加聊天模板也不加特殊 token，直接对提示词分词，并在 4096 token 处截断。
- 编辑时，为每个参考前置 `"Picture i: "`（无尖括号）和视觉块。P-H3 和现有 H3MacPi 使用 `"<Picture i>: "`，格式不同。

**VAE**

- 编码器与视频相同，是因果 3D CNN（[128,256,256,512,512,1024]，每段 2 层），使用 1 帧。潜在 24ch、空间 1/16，用 `latents_mean/std`（各 24 个值）归一化。
- 解码器是 2D ViT。24 层、16 头 × 64 = 1024 维、4 个 register token + 1 个零 token、2 轴 RoPE（theta 100、rope_dim_ratio 0.5）、LayerScale、`proj_out` 768 = 3·16·16。输出用 ImageNet 的 mean/std 反归一化。
- 分块解码（256 px、重叠 64 px 以上）默认启用。禁用后输出会变化。

**分辨率**

- 两边都是 32 的倍数。diffusers 默认为 2048×2048。低于 4MP 的指定，会先以相同纵横比的 4MP 画布生成再缩小。有效范围约 4〜20MP，推荐 16MP。API 下限为 655,360 px，纵横比 1:3〜3:1。
- h3-image-mlx 为 256〜4096，默认 1024²。

### 2.2 分发包

| 发布方 | DiT | AdaLN | PDD 头 | VAE | 文本 |
| - | - | - | - | - | - |
| MiniMaxAI/MiniMax-H3-Image | BF16 12 分片 66.28 GB、原格式键 | 稠密（`time_embedder` + 50 个投影） | 单独文件，完整 6 个 | F32 2.34 GB | BF16 14 分片 66.73 GB |
| Comfy-Org/MiniMax-H3-Image | 单文件。bf16 40.2 GB / int8_convrot 21.0 GB / w4a8 12.5 GB | 曲线形式 `adaln_t_table` [1025,8] | DiT 内，开头 + 差分 | fp16 1.17 GB | 与 `Comfy-Org/MiniMax-H3` 同一文件 |

- 官方图像版和视频版（`MiniMaxAI/MiniMax-H3`，sha `0919fb68`）中，`text_encoder/` 23 个、`tokenizer/` 4 个、`processor/` 7 个的大小和 sha256 全部一致。
- VAE 的 `latent_channels`、`latents_mean/std`、编码器构成一致。编码器权重已确认到 4 个张量（`encoder.conv_in.bias`、`conv_out.bias`、`norm_out.weight`、`quant_conv.weight`）的字节一致。
- INT8 的对象是 50 个块 × 4 个线性层（`qkv_proj`、`out_proj`、`fc1`、`fc2`）。格式为 `X.weight`（I8）、`X.weight_scale`（F32）、`X.comfy_quant`（`{"format":"int8_tensorwise","convrot":true,"convrot_groupsize":256}`）。token refiner 仍为 BF16。
- h3-image-mlx 默认使用 Comfy-Org 的 int8_convrot 版和 fp16 VAE，并把 sha256 和 revision 固定到 `weights.json` 中。

### 2.3 H3MacPi 的现状（04ceaec）

**可以直接使用的部分**

- DiT 的常量和张量名相同：`H3_DIT_BLOCKS 50`、`H3_DIT_HIDDEN 5376`（`src/model/h3_dit_schedule.h`）、`condition_proj`、`token_refiner.blocks.{0,1}`、`rope.inv_freq`、`video_patch_proj`、`final_layer.{norm,video_out}`（`src/model/h3_dit_setup.c:48-63, 124, 584-596`）。
- RoPE 的空间位置公式相同：`h3_frame_grid`（`src/core/h3_host.c:298`）。
- 曲线形式 AdaLN：读取 `adaln_t_table` 和 `blocks.N.adaln_proj.linear`（`src/model/h3_adaln_curve.c:31, 314`）。还有判断来自 ComfyUI 的检查点是否内置曲线的逻辑（`h3_adaln_curve_in_dir`）。
- ComfyUI INT8 + ConvRot：`src/io/h3_weights.c:571` 以后、`src/io/h3_quant.c:417` 以后。SSD 流式也能读取（`src/model/h3_dit_weights.c:255`）。
- 纯文本路径：`h3_tokenizer_encode` → `h3_text_encode_bf16`（Qwen3-VL 的前 50 层，`src/core/h3.c:1185-1193`）。
- 自定义 sigma 序列：`h3_params.video_sigmas`（`include/h3.h:277`）和 Euler 更新。
- 参考条件的 `0.999·x + 0.001·noise`：`h3_augment_span`（`src/core/h3_conditioning.c:596`）。与上游的参考处理公式相同。
- 视频 VAE 解码器是 ViT 型，分块 256 px、重叠 64 px（`src/model/h3_video_vae.c:14-32`）。与图像解码器同系。
- 模型族表（`src/model/h3_model_family.c:14`）。在引擎侧固定步数、验证能力的现有机制。
- 参考素材的复制：`ProjectFiles.importReference`（`Projects.swift:494`）。表单输入在保存和生成时会自动导入到 `references/`，失败会留在 `failedReferenceImports`（`Projects.swift:1250-1274`）。
- 把生成物作为输入的先例：`useVideoAsReference`（`Projects.swift:1404`）和 API `/api/project/use-as-reference`。
- 在不增加容量的情况下共享文件的先例：添加 Ref2VA 时从 FL2VA 复制（`ModelAddRef2VA.swift:76`，APFS 克隆）。

**阻碍图像生成的前提**

- `h3_load_dir` 要求 `FL2VA/transformer`、`FL2VA/video_vae/source`、`FL2VA/audio_vae`（`src/core/h3.c:104-109`）。
- `h3_generate` 拒绝少于 22 帧（`src/core/h3.c:466`）。`h3_layout_build` 拒绝 `frame_count < 5`（`src/core/h3_host.c`）。设计书的“不采用传入帧数 1 的方法”根本通不过。
- DiT 以音频为前提。无条件读取 `final_layer.audio_out`（`src/model/h3_dit_setup.c:598`），并拒绝音频行为零（`src/model/h3_dit.c:628`）。`h3_dit_forward` 和各 denoise 函数都把音频潜在作为参数。
- 视频 VAE 解码器的形状由 `enum` 常量固定（`HIDDEN 2048`、`LAYERS 36`、`HEADS 32`、`ROPE_HALF 24`、`OUTPUT_PATCH 3·4·16·16`）。
- C 侧没有图像写出（`src/io` 中只有 `h3_av_read_image_f32` 和 MP4 写出）。
- 应用的模型选择只有一个：`activeModelID`（`ModelLibrary.swift:228, 234`）。每个窗口持有一个 `H3Engine`（`GenerationViewModel.swift:791`）。
- `ProjectDraft` 是秒数、步数、计算方式等为必填键的视频专用结构（`Projects.swift:67-83`）。
- 项目的生成物列表是根目录下的 `*.mp4` 和同名 `.json`（`ProjectFiles.videos`、`Projects.swift:635`）。空的无题项目判断是 `containsVideo`（`Projects.swift:620`），调用方是启动时的清理（`Projects.swift:397`）和关闭时（`Projects.swift:1020`）。
- 视频画布上限为 600,000 px，边为 256〜1344（`GenerationModels.swift:54-56`）。预设最大为 960×544 和 768×768。
- 项目登记簿只有“最近项目”10 条（`ProjectStore.maxRecents`、`Projects.swift:256`）。

## 3. 从设计书改变的点

| 设计书 | 变更 | 理由 |
| - | - | - |
| §3 从 h3-image-mlx 移植图像固有处理 | 在现有 `h3_dit` 中加入无音频路径和 PDD 头。h3-image-mlx 只作为数值比较的基准使用 | DiT 同形，加载器也已支持（2.3） |
| §3 官方图像用 2D 解码器做专用实现 | 把视频解码器（`h3_video_vae.c`）的形状改为可变并共用。不经过时间方向的分块处理 | 两者都是 ViT 型。差异只有层数、维度、RoPE 比、输出 patch |
| §8 在 `src/model` 中添加图像 DiT | 新文件仅限于 PDD、布局、图像用入口 | 同上 |
| §11 验证编码器文件共用 | 官方分发包已由 sha256 一致确定。导入时确认一致后复制 | 2.2 |
| §4 初始图像尺寸为 1024 级 | 在阶段 0 比较 1024² 和 2048² 后决定。默认候选是 2048²（官方默认）和 1024²（h3-image-mlx 默认） | 官方对低于 4MP 的尺寸以 4MP 生成后缩小 |
| §6、§10.1 尺寸一致时直接利用潜在（512×512、672×384） | 在阶段 0 确认“以视频尺寸生成的图像是否可用”后再决定是否着手。阶段顺序放在集成之后 | 视频画布在官方支持域（655,360 px 以上）之下 |
| §9 阶段 3（潜在传递）→ 阶段 4（集成） | 先集成，后做潜在传递 | 效果小，前提未确定 |
| §2 P-H3-Image 是 H3 派生的图像模型 | 作为视频 FL2VA 的派生处理。DiT 使用带音频分支的现有路径 | 5.6 |
| §7 与旧应用的兼容是另一个问题 | 追加键设为可省略，旧版也能打开。不过旧版启动时清理会删除数据的问题要加入对策 | 第 7 章 |

## 4. 最初支持的分发包

**把 Comfy-Org 的 int8_convrot 版 DiT（21.0 GB）+ fp16 VAE（1.17 GB）+ 现有视频模型的文本编码器**作为最初对象。

- 直接对应现有加载器的格式（单一 safetensors、INT8 + ConvRot、曲线形式 AdaLN）。
- 基准实现的 h3-image-mlx 使用相同文件，因此可以直接比较各阶段输出。
- 官方 BF16（66 GB、稠密 AdaLN、按头分文件）在此之后。应该能套用现有稠密 AdaLN 路径和 int8 注意力缓存生成，但 PDD 头的读取方式不同。
- w4a8（`asym_w4a8_int8`、16 值码本）现有加载器没有，因此不在范围内。

模型文件夹采用与视频模型不同的布局（例如 `image/transformer/`、`image/vae/`、`text_encoder/`、`tokenizer/`）。不伪装成 `FL2VA/`。`ModelDetailView.swift` 和 `ModelManagerView.swift` 根据有无 `FL2VA`/`Ref2VA` 决定显示，因此要拆成按用途的检查。

## 5. 实现阶段

### 阶段 0：固定基准与早期确认

先完成决定是否着手以及范围的确认。

1. **加载器**（已完成，附录 A.1）：用 `h3_gguf_inspect`（`include/h3.h:637`）和权重存储打开 Comfy-Org int8_convrot 版 DiT 的头。记录现有曲线读取是否接受 `adaln_t_table` [1025,8]，以及 `final_layer.video_out` [576,5376] 和 `audio_patch_proj` 缺失会在哪里停止。
2. **尺寸与质量**（已完成，附录 A.2）：用 h3-image-mlx 以相同提示词和 seed 生成 768×768、960×544、1024²、2048² 并比较。要决定的事：图像模式的默认尺寸、预设、是否把以视频尺寸生成作为“视频起始图像用”提供。
3. **基准输出**（已完成，附录 A.3）：为比较保存 token 序列、初始噪声（用文件共享。numpy PCG64 的 F32 正态随机数与 `h3_rng` 不一致）、文本嵌入、refiner 输出、各步潜在、最终潜在、解码图像。h3-image-mlx 会按阶段写 `embedding.safetensors`、`latent.safetensors`，就用它们。
4. **许可证**（已完成，附录 A.4）：阅读图像版的 LICENSE 和 NOTICE，确定对象地区、标示义务、再发布条件（第 8 章）。

完成条件：1〜4 的结果进入本文附录，默认尺寸和潜在直接利用的处理已决定。

### 阶段 1：应用的基础

不必等待推理即可着手。把现有图像文件作为“已生成图像”导入，走通一轮。

状态：已实现（分支 `image-phase1`，2026-11-15）。结果以及相对下述记述的变更点在附录 B。

**模式与草稿**

- 在 `GenerationModels.swift` 中添加 `GenerationKind { video, image }`。`CreationMethod.image`（`GenerationModels.swift:275`，“输入图像制作视频”）的名称和含义都不变。
- 图像用的尺寸类型与 `SizeProfile` 分开创建（`ImageSizeProfile`）。`AspectShape` 共用。不引入 2 倍放大和 `customMaxPixels`。
- 在 `ProjectFile`（`Projects.swift:126`）中添加可省略的 `generationKind: String?` 和 `imageDraft: ImageDraft?`。`ImageDraft` 是提示词、模型 ID、尺寸、seed、张数。不改 `ProjectDraft`。`version` 仍为 1。
- 在 `GenerationViewModel` 中添加 `generationKind` 和图像用的公开状态（`imagePrompt` 等），并编写 `currentDraft`/`applyDraft`（`Projects.swift:677, 714`）的图像版。把 `requestGenerate`（`Projects.swift:824`）和 Enter、生成按钮（`CreationFormView.swift:473, 767`）按当前模式分流。

**模型选择**

- 在 `H3ModelEntry`（`ModelLibrary.swift:67`）中添加可省略的 `kind: String?`（nil 为视频）。已保存的列表可以原样读取。
- 在 `ModelLibrary` 中添加 `activeImageModelID`（UserDefaults 的另一个键）。`activeModel` 仍用于视频。
- 视频用和图像用分别持有引擎。`loadModel`（`GenerationViewModel.swift:791`）仍用于视频，图像用引擎在图像模式首次需要时创建。

**提示词栏**

- 在 `CreationFormView.swift` 的 `promptSection`（465 行）工具栏开头放置 `video`/`photo` 菜单和模型名 chip。使用 `composerChip`（684 行）。
- 图像模式下不显示 `topRow` 的“制作方法”、`imageInputSection`、`continuationSection`、`lipSyncSection`、`durationMenu`、`sizeMenu` 的 2 倍放大、`continueButtons`。`batchMenu` 改为张数（初始为 1）。
- `statusText` 的估算和 `validationMessage`（`GenerationViewModel.swift:994`）增加图像分支。未导入模型时显示“添加图像模型”。
- 预设（`SettingsPresets.swift`）仍只针对视频设置。

**保存**

- 放置 `images/<yyyyMMdd-HHmmss_seedN>.png`、同名 `.json`（`ProjectImageRecord`）、`.latent.safetensors`。命名规则与 `videoBaseName`（`Projects.swift:604`）一致。
- 写入使用临时名，PNG 和记录都齐全后再移到最终名。只有潜在保存失败时保留图像，并在记录中写 `latent: nil` 和理由。
- `ProjectImageRecord` 的项目：assetID、PNG 的哈希、模型（显示名、发布方、revision、权重指纹）、提示词、seed、步数、sigma 序列、生成时的像素尺寸、潜在尺寸、latentSpaceID、归一化的标识、dtype、布局、生成时间、应用版本。
- 把 `containsVideo` 替换为“是否有生成物”（mp4，或 `images/` 中的 PNG），并修正两个调用方。排除 `references/` 的处理保持不变。
- AI 生成标示：视频用 `GenerationMetadata.tag` 添加（`GenerationViewModel.swift:1467`）。在 `GenerationMetadata.swift` 和 `AIDisclosure.swift` 中添加 PNG 用的嵌入。

**画廊与传递**

- 把 `ProjectVideosSheet`（`ProjectViews.swift:333`）、`VideoThumbnail`（682 行）、`VideoNode`（727 行）扩展为并排显示图像和视频的 `GalleryAsset`。视频的父子关系（拼接片段）保持 `VideoNode` 的处理。
- 缩略图延迟生成缩小图像，作为可再生成的缓存放在 `images/.thumbnails/`。
- 在 `PreviewPane.swift` 中添加图像显示。`resultURL` 以视频为前提，因此把显示对象按图像和视频分开。
- 传递与 `useVideoAsReference` 同形，有 3 种。
  - 从此图像制作视频：`generationKind = .video`、`creationMethod = .image`、`imageInputMode = .firstLastFrame`、`firstFramePath = 图像`。视频提示词为空时填入图像提示词。不开始生成。
  - 用作最后一张图像：`lastFramePath = 图像`。
  - 添加为参考图像：`imageInputMode = .referenceImage`，添加到 `referenceImages`。没有 Ref2VA 时引导到 `ModelAddRef2VA`。
- 其他项目的图像也一样，复制到 `references/` 由现有自动导入完成。为使用潜在的情况，让 `importReference` 也一起复制同名的 `.latent.safetensors` 和记录。
- 在视频记录（`ProjectVideoRecord`、`Projects.swift:139`）中添加可省略的 `sourceImage`（原图像的 assetID）。
- “所有项目”在初始版中限于最近项目和 `~/Movies/H3MacPi` 直下。新设登记簿是第 9 章的未确定事项。

**API 与本地化**

- 在 `/api/generate` 中添加 `kind`，或新设 `/api/generate-image`，并在 `/api/result/image`、`/api/project` 的列表中添加图像（`GenerationViewModel+API.swift`）。更新 `docs/API.md` 和 `docs/API.md`。
- 文案添加到 `Packaging/ja.lproj` 和 `Packaging/en.lproj` 的 `Localizable.strings`。

完成条件：用现有图像，模式往返、保存、画廊、向视频的传递走通一轮。旧项目作为视频打开。只有图像的无题项目在重启后仍保留。（已满足。附录 B.2）

### 阶段 2：官方图像推理

按能小步确认的顺序推进。各阶段与 h3-image-mlx 的阶段输出比较。

状态：从文本到图像已实现（分支 `image-phase2`，2026-11-15）。结果、相对下述记述的变更点、留下的内容在附录 C。

**2a. 图像 VAE 解码器**

- 把 `h3_video_vae.c` 的 `enum` 常量（`HIDDEN`、`LAYERS`、`HEADS`、`FFN`、`ROPE_HALF`、`OUTPUT_PATCH`）改为由读取的配置决定的结构体值。视频为 36 层、2048、32 头、输出 3·4·16·16，图像为 24 层、1024、16 头、输出 3·16·16，RoPE 比 0.5。
- 图像用入口（`h3_image_vae_decode`）接收潜在 [24,H/16,W/16]，不经过时间方向的分块（`CHUNK_LATENT_TIME`、`FIRST_CHUNK_FRAMES`）而直接跑分块。
- 确认：放入上游的 `latent.safetensors` 输出 PNG，与上游的解码比较。视频侧用 `tests/test_real_video_vae.c` 和 `tests/test_semantic_vae.c` 看回归。
- 确认 fp16 的 VAE 文件能否展开为 F32 读取（现有为 F32 的 `video_vae/source`）。

**2b. 文本**

- 现有纯文本路径直接使用。已确认不加特殊 token，以及用该路径的嵌入图像 DiT 能正确工作（附录 A.3）。`h3_tokenizer_encode` 不截断，因此在图像用入口加入 4096 token 的上限。
- 已与上游的 `embedding.safetensors`（BF16、[tokens,5120]）核对（附录 A.3）。逐 token 的相对误差中位数略低于 5%，余弦相似度中位数 0.999，差异大半来自权重量化形式（Q4_K_M 与 int8）。DiT 以后的比较直接把基准嵌入作为输入使用。

**2c. 图像 DiT**

- **布局**：在 `h3_layout_spec` 中添加图像用的构建方式（text、参考图像、生成图像 1 张、无音频）。位置使用 `h3_frame_grid`，t 轴从 text_len 开始。以与 `tests/test_plan.c` 相同的形式编写主机侧单元测试。
- **无音频路径**：按 profile 关闭 `audio_patch_proj` 和 `final_layer.audio_out` 的读取、音频行的分配、`h3_dit_forward` 的音频输入输出。`h3_dit.c` 中有 227 处、`h3_dit_setup.c` 中有 85 处 `audio`，这里是阶段 2 最大的工作。先只加入“允许音频行为零”的变更，确认视频回归（`tests/test_real_dit.c`、`tests/test_determinism.c`、`tests/repro_check.c`）不变后再载入图像。
- **AdaLN**：以图像条件（`visual_condition` 仅在存在参考图像时，`audio_condition` 为 0）调用 `h3_dit_schedule_precompute_curve`。用 `h3_dit_schedule_row_map` 确认文本行使用与生成行相同的 t、参考行使用 σ = 0.001 的行。
- **导入时的判别**：`h3_gguf_inspect` 会把图像 DiT 报告得与视频 H3 DiT 相同（附录 A.1）。根据没有 `audio_patch_proj.weight`、`final_layer.video_out.weight` 的行数是 96 的倍数（96 × 步数）、`config` 元数据的 `pdd_steps` 来判别为图像用，并放入 `h3_gguf_info`。视频模型的导入入口拒绝图像 DiT。
- **PDD 头**：把 `final_layer.video_out` 作为 [steps,96,5376] 读取，按步选择。Comfy-Org 形式在持有时展开为 head[0] + head[k]。官方 `pdd_fused_heads.safetensors` 作为完整的头读取。新文件 `src/model/h3_pdd.c`。
- **sigma 序列**：使用检查点的 `pdd_sigmas` 元数据。没有则用 2.1 的固定值。
- **族**：在 `h3_model_family.c` 中添加 `H3_FAMILY_H3_IMAGE`（步数只有 6，能力为 `H3_CAN_ATTENTION_CACHE | H3_CAN_ADALN_CURVE`），并在引擎侧拒绝 reuse、层跳过、re-noise、音频 shift、自定义 sigma。LoRA 后续再做。

**2d. 入口与 Swift 侧**

- 在 `include/h3_image.h` 中放置 `h3_image_ctx`、`h3_image_load_dir`、`h3_image_params`（宽、高、seed、进度、中止标志、潜在保存目标、初始噪声替换）、`h3_image_generate`。结果为 RGB8 缓冲和归一化后的潜在。不加入 `h3_params`。
- 为图像编写内存预判（相当于 `h3_plan_generation`）。2048² 时 token 数为图像 4096 + 文本。
- 在 `H3Engine` 模块中添加 `H3ImageEngine.swift`。在模块内共享 `H3Engine.workQueue`（`H3Engine.swift:470`，现为 `private static`），避免与视频、缓存生成、RefMod 提取重叠。App Nap 抑制、autorelease pool、“GPU 清理完成后再关闭流”的顺序（`H3Engine.swift:667-792`）保持一致。
- 决定进度的阶段名，并在 `ProgressEstimator.swift:50` 的表和 `TimingCalibration` 的键中添加图像用项。
- PNG 在 Swift 侧用 ImageIO 写出。

完成条件：以基准输入各阶段与基准一致（在区分 BF16 舍入和 INT8 量化差异之后）。M5 24GB 上生成、中止、再生成通过，中止后不残留 GPU 分配。视频回归不变。

### 阶段 3：集成

状态：已实现（分支 `image-phase3`，2026-11-15）。结果和留下的内容在附录 D。

- 多窗口、API、视频生成、图像生成、放大不同时运行。
- 模型管理：图像用的导入向导（`ModelDownloadWizardView.swift`、`ModelDownloader.swift`）。视频模型已导入时，确认文本编码器和分词器的 sha256 后复制，并从容量估算中扣除。删除（`ModelRemoval.swift`）确认来自其他 profile 的引用。
- 生成中的图像模型权重在切换到视频时不残留。
- 项目移动（`ProjectMove.swift`）和删除时，`images/`、潜在、缩略图一起移动。
- 在 `THIRD_PARTY_NOTICES.md` 和模型导入画面中添加模型、权重、实现的出处和许可证。
- 通过设计书 §10.3 的回归项目。

### 阶段 4：潜在传递（有条件）

状态：实现入口并比较后，决定默认不使用（分支 `image-phase4`，2026-11-15）。结果在附录 E。

在阶段 0 的第 2 项确认“以视频尺寸生成的图像可用”时着手。

- 能省的只有起始、结束图像的 VAE 编码（`h3_pooled_video_encode`、`src/core/h3.c:1068`）。估算为 768×768 约 8 秒（参照视频的实测系数 14.2 µs/pixel-frame，`GenerationViewModel.swift:583`。单帧另行测量）。Qwen 视觉编码器需要相同像素（`src/core/h3.c:1104-1113`），因此图像读取仍保留。相同输入的第二次以后，现有条件缓存（`H3_CACHE_CONDITIONING`）生效。
- 入口：在 `h3_params` 中添加 `first_frame_latent`/`last_frame_latent`（safetensors 的路径），代替 `h3_pooled_video_encode` 读取后传给 `h3_dit_patchify_video`。潜在网格与 `h3_latent_canvas(render_width, render_height)` 不一致时落回像素路径。条件键中加入潜在文件（`h3_conditioning_key`、`src/core/h3_conditioning.c:376`）。
- 读取参考 RefMods 的 safetensors 检查（`src/model/h3_refmod.c`），但路径分开。不放入 `.h3lt`。
- Ref2VA 的参考，因为参考用画布（`h3_reference_image_canvas`）与视频尺寸不同，从一开始就不在范围内。
- 上游的参考编码是从 posterior 采样（seed 42 固定），不会与 H3MacPi 的编码器得到相同值。按设计书 §10.1 的步骤记录生成潜在与重新编码潜在的差。

即使不采用，也保留阶段 1 的潜在保存（可用于图像编辑和再解码）。

### 阶段 5：图像编辑（参考图像与提示词）

状态：已实现（分支 `image-phase5`，2026-11-15）。结果以及相对下述设计变更的点在附录 F。按用户指示，先于 P-H3-Image 进行。

传入 1 张以上参考图像，并在提示词中写明修改方法，就会生成 1 张修改后的图像。H3 Image 的同一 DiT 直接执行编辑（不需要单独模型或 LoRA）。

**模型侧的动作**（阅读 h3-image-mlx `eccdf32` 的 `vision.py`、`ref_vae.py`、`dit.py`。数值在 5a 确认）

- 参考图像通过两条路径进入。
  - **文本侧**：对每个参考排列 `"Picture i: "`、视觉开始 token、Qwen3-VL 的视觉 token、视觉结束 token，最后放置提示词（在 4096 token 处截断）并通过文本编码器。视觉 token 由短边对齐到 1024 的图像（边为 32 的倍数）生成。正方形为 1024 个。DeepStack 的 3 层追加到语言层 0、1、2 之后。视觉区间（含边界 token）使用 DiT 的模态标签 0，文本使用 1。
  - **DiT 侧**：把参考图像经 VAE 编码得到的潜在，按与生成图像相同的形式 patch 化后排列到列中。短边限制在 1024〜2048（小图像放大到 1024，大图像缩小到 2048，边为 32 的倍数）。行加上 `r·0.999 + noise·0.001` 的噪声，AdaLN 使用 t = 0.999 的行（模态 0）。位置的时间轴为 `text_len + i`，生成图像为 `text_len + 参考数`。
- 列为 `[text（含视觉 token）| 参考 1 | … | 参考 n | 生成图像]`。最终层只读取生成图像的行。
- 上游最多接受 16 张参考（PNG、JPEG、WebP，纵横比约到 12.25）。在提示词中像 `<Picture 1>` 这样引用（例：`Edit <Picture 1>. Replace the white cup with the bird from <Picture 2>. Keep the teapot and table.`）。

**与引擎现有部件的对应**

| 上游 | H3MacPi | 差异 |
| - | - | - |
| `vision.visual_features` | `h3_vision_encode_bf16`（1 帧） | 同一视觉塔。视频 Ref2VA 在使用 |
| `vision.prepare_prompt` | `h3_multimodal.c` 的 Ref2VA 用组装 | 标签为 `"<Picture n>: "`。为图像添加 `"Picture n: "` 的入口。位置和标签的添加方式相同 |
| `ref_vae.encode_reference` | `h3_video_vae_encode`。图像 VAE 的文件中包含编码器，118 个张量全部与视频 VAE 字节一致（2026-11-15 确认） | 上游从 posterior 采样（seed 42 固定）。引擎使用平均值。分块切法也比较 |
| 参考行的噪声 | 为图像编写与 `h3_augment_conditions` 相同的公式 | 随机数用 `h3_rng`。0.1%，不要求与上游相同的值 |
| 列与位置 | `h3_layout_build` 的 `H3_LAYOUT_REF_IMAGE` | 相同（每个参考时间轴前进 1） |
| 条件的 AdaLN 行 | `h3_dit_schedule` 的 visual condition（0.999） | 相同 |
| DiT | `h3_dit_load_conditioned` 和 `h3_dit_forward_image` | 首次让图像模型通过带条件的读取 |

**阶段**

- **5a 基准**：在上游运行编辑，保存文本嵌入和标签、参考潜在、各步潜在（1024×1024、seed 固定、参考 1 张和 2 张）。让 `tools/image_phase0/` 的工具能传入参考。
- **5b 引擎**：在 `h3_image_params` 中添加参考（路径数组）。在 `h3_image.c` 中连接视觉编码、`"Picture n: "` 组装、参考 VAE 编码、噪声、带条件的 DiT。进度中加入“视觉”“参考编码”。参考短边上限作为参数（默认与上游相同为 2048）。
- **5c 比较**：比较文本嵌入（含视觉）、参考潜在、DiT 每步输出与基准。合格判定与阶段 2 一样按步（第 6 章）。在 M5 24 GB 上测量时间和内存，决定参考大小的默认值。
- **5d 应用**：图像模式中加入参考图像列表（添加、排序、移除）。画廊和预览的图像加“编辑”（把该图像作为参考 1 进入图像模式）。有参考时输出尺寸给出与参考 1 纵横比一致的候选。提示词栏加插入 `<Picture n>` 的按钮。记录（`ProjectImageRecord`）中保留参考列表（项目内文件、SHA-256、原图像 ID）。API 为 `/api/generate` 的 `kind: "image"` 加 `references`，`/api/project/use-image` 加 `as: "edit"`。
- **5e 潜在直接利用（测量后决定）**：参考是应用生成的图像，且潜在网格与参考画布一致时，可以用保存的潜在代替 VAE 编码（使用阶段 4 的读取）。阶段 4 中生成时的潜在与重新编码的潜在相差 17〜21%。编辑中“保持参考原样”很有效，因此比较结果后决定默认值。

**预先决定的事**

- 有 1 张以上参考就编辑，没有则从文本生成。不增加制作方法的切换。
- 参考文件复制到项目中持有（与视频参考相同处理）。使同样的编辑能从记录重做。
- 上限与上游一样为 16 张，但时间和内存随张数和大小增加。根据 5c 的实测，给出在这台 Mac 上推荐的张数和大小。
- 编辑结果也加入与生成图像相同的 AI 生成标识。即使原图是照片，输出也是生成物。

### 阶段 6：收尾

状态：已实施（分支 `image-phase6`，2026-11-15）。结果在附录 G。按用户指示先于 P-H3-Image 进行，本次省略了画面操作确认。

处理阶段 5 之前留下的项目中发布前需要的部分。

- **内存与 token 数的预判**：生成前估算文本和 DiT 的 token 数、各阶段内存，拒绝放不下的请求。视频用的估算（`h3_plan_compute`）也用于图像。
- **图像模式的 seed 输入栏**。
- **编辑的追加验证**：参考 3 张、非正方形参考、小于 1024 的参考。
- **面向用户的指南**（`docs/GUIDE*.md`）中加入静态图像和编辑的说明。
- **英文显示和发布构建**的确认。
- 不进行画面操作（按钮、右键、文件选择）的确认。

### 阶段 7：速度

状态：已实施（分支 `image-phase7`，2026-11-15）。结果在附录 H。按用户指示先于 P-H3-Image 进行。

图像 DiT 仅靠 SSD 流式，1024×1024 的 1 张约需 60 秒（其中去噪 49 秒）。上游 README 称，给流式加入预读和异步执行后，1024×1024 为 23.6 秒（M5 Pro）。

- 先测量明细，找出时间花在哪里。
- 如果权重展开（把 ComfyUI 的 int8 + ConvRot 按块、按步恢复为 BF16 的处理）成为固定成本，就加入与上游一样保持 int8 计算的路径。
- 用与阶段 2 相同的逐步比较，确认输出落在与基准相同的范围。
- 不改变视频路径。

### 阶段 8：P-H3-Image

状态：从文本生成和编辑（最多 8 张参考图像）已实现（分支 `image-phase8`，2026-11-15）。结果在附录 I。提示词上采样器未支持。

- **由来**：不是 H3 Image（2026-11-10 发布），而是视频 FL2VA 的派生（10-28 发布）。README 称，把附带的 LoRA（rank 128、qkv 为 384、2.0 GB）以强度 1.0 作用于视频 FL2VA 的 DiT 就得到 P-H3-Image。本体是否就是 FL2VA 与 LoRA 的合并尚未确认。
- **DiT**：有音频分支（`audio_patch_proj`、`final_layer.audio_out`），头为单一 [96,5376]，曲线形式 AdaLN `adaln_t_table` [4097,16]。列为 `[text | refs | audio | image]`，音频潜在 2 个 × 2ch 同时去噪后丢弃。接近现有视频路径。
- **采样**：8 步，无 CFG，σ = 1.0, 0.984753, 0.967905, 0.951688, 0.925372, 0.881923, 0.810083, 0.528718, 0.0。
- **文本**：Qwen3-VL-4B（36 层、hidden 2560）。连接 `hidden_states[13,19,25,31,36]`（12800），标准化，Linear 到 5120，反标准化，并把开头 token 替换为 `sink_embedding`。这里是新实现。
- **VAE**：编码器与视频相同。解码器为 36 层、2048 维的 2D（`proj_out` [768,2048]），维度与现有视频解码器相同。
- **分发**：单一 safetensors。bf16 / int8_convrot / w4a8。int8_convrot 为 DiT 21.2 GB、文本 5.1 GB、VAE 3.1 GB。
- **许可证**：视频版的 MiniMax H3 Community License。
- **分辨率**：默认 2912²，推荐 8MP。

在官方模型完成后，比较 4B 编码器带来的负载差异和质量，决定优先级。

### 阶段 9：以更小的形式导入 P-H3-Image

状态：已实施（分支 `image-phase9`，2026-11-15）。结果在附录 J。

- 把文本编码器和 VAE 改为 int8 版（ComfyUI 的 int8 + ConvRot），把导入量从约 36 GB 降到约 29 GB。
- 面向已安装视频模型的用户，添加把附带的 LoRA（2 GB）作用于该 FL2VA DiT 的导入（约 10 GB）。

## 6. 验证

遵循设计书 §10。按代码补充的点：

- 单元测试按现有排列放在 `tests/`：`test_image_layout.c`（位置和段）、`test_pdd.c`（头的展开和 sigma）、`test_real_image_vae.c`、`test_real_image_dit.c`（与基准潜在比较）。加入 `Makefile`。
- 初始噪声用文件共享。应用的 seed 使用 `h3_rng`，不要求与上游得到相同图像。
- 最终图像的一致不用于合格判定。文本嵌入不到 2% 的差，会让 6 步后的潜在偏差 25〜37%，变成不同构图（附录 A.3）。DiT 放入基准嵌入和初始噪声，用第 1 步输出比较；第 2 步以后放入基准的“前一步潜在”，逐步比较。
- 视频回归在加入无音频路径和 VAE 可变化的每个时点运行 `tests/repro_check.c` 和 `tests/test_determinism.c`。
- 速度和内存按模型读取、文本、DiT、VAE 解码、保存分开测量，使用 M5 24GB。VAE 解码在 2048² 时分块数增加，因此另行观察。

## 7. 风险

- **与旧版并用会导致数据消失。** 旧版启动时会删除不含 mp4 的无题项目（`sweepEmptyUntitledProjects`、`Projects.swift:397`）。新版创建的只有图像的无题项目，只要启动一次旧版就会消失。对策：新版把无题项目的存放位置放到另一个文件夹。仅改文件夹不够，还改了 `project.json` 的标记（附录 B.1）。
- **用旧版打开新格式并保存会丢失图像草稿。** 追加键可省略，旧版也能打开，但旧版重写 `project.json` 时 `imageDraft` 会消失。`images/` 中的文件保留。
- **无音频路径的变更波及视频。** 变更仅限于“允许音频行为零”，不分支视频代码路径。
- **低分辨率下的质量。** 会在官方支持域之外使用。在阶段 0 决定。
- **许可证差异**（第 8 章）。

## 8. 许可证

- **代码**：h3-image-mlx 为 Apache-2.0。3 个 Metal 内核为 MIT（Copyright (c) 2026 David Dalcu，来自 ddalcu/mlx-serve）。作为数值比较基准使用的范围内没有引入。迁移公式或常量时，把相应文件的标示加入 `THIRD_PARTY_NOTICES.md`。
- **官方图像模型**：MiniMax-H3-Image Community License。与视频版是不同的契约。阅读正文后确定的内容在附录 A.4。要点是：在对象外地区（EU、英国、韩国、美国）权重和输出都不能使用；年收入超过 100 万美元或提供托管服务需要事先许可（视频版为 2,000 万美元）；分发权重时要附上契约副本和 NOTICE；商用 UI 中显示“MiniMax-H3-Image”；向第三方提供生成功能的产品需要通知使用限制并采取防滥用措施。
- **P-H3-Image**：视频版的 MiniMax H3 Community License。Qwen 来源的部分为 Apache-2.0。
- 应用的链接只有视频模型的（`AppMenus.swift:10-11`）。添加图像模型许可证的链接和导入时的显示。
- **V 章第 5 项（对策与举报窗口）的处理**：2026-11-15 确认了公开信息（附录 A.5）。没有找到官方见解要求本地运行的发布应用强制加入过滤器或远程监控。也没有明言不适用的内容。H3MacPi 的方针是做到导入时的同意、使用条件的显示、联系方式的明示，不加入过滤和监控。联系方式放在哪里由用户（发布者）决定。

## 9. 未验证、未确定

| 项目 | 确认方法 |
| - | - |
| DiT 音频依赖的深度（`h3_dit.c`、`h3_dit_block.c` 整体未读） | 在阶段 2c 开头估算“允许音频行为零”变更的差异 |
| 4096 token 的截断。`h3_tokenizer_encode` 不截断（不加特殊 token 已在附录 A.3 确认） | 在阶段 2b 的图像用入口加入上限 |
| 相同权重下 H3MacPi 与上游文本路径的比较。附录 A.3 的比较权重格式不同（H3MacPi 为 Q4_K_M 的 GGUF，上游为 int8_convrot），因此不能断言差异只来自量化形式。引擎的文本编码器不读取 int8_convrot | 需要时，用 Python 制作以浮点计算 Q4_K_M 权重的参照，或给引擎加入 int8_convrot 文本编码器的读取后比较 |
| 图像模型使用的文本编码器分发。若按共用视频模型 GGUF 的前提（阶段 3），嵌入与上游相差约 5%，相同 seed 也会得到与上游不同的画面。质量差异目视看不出（附录 A.3） | 在设计导入向导时决定。也一并决定对没有视频模型的用户获取什么 |
| 默认图像尺寸、上限、预设。附录 A.2 的提案（默认 1024²、上限 2048 级）基于 2 提示词 × 1 seed 的目视 | 追加竖长、极端纵横比、全身人物、细小文字来看。4096 级在 M5 24GB 上实测 |
| 是否启用潜在直接利用。前提（视频尺寸的图像可用）已在附录 A.2 满足 | 阶段 4 的质量比较 |
| 潜在的 F16 保存 | 以 F32 为基准比较误差和容量。2048² 的 F32 约 1.5 MB，因此不急 |
| 所有项目索引的持有方式 | 初始版为最近项目和默认文件夹。新设登记簿需另行设计，包括外部磁盘断开和移动后的恢复 |
| 激活量化的舍入（上游为 `mx.round`，是否 half-even 未确认） | INT8 路径的数值比较出现差异时确认 |
| P-H3 本体是否与 FL2VA + LoRA 的合并一致、最大 token 长 | 已完成（附录 I.1）。与合并在 bf16 的 1 个刻度以内一致。上游不截断 |

## 附录 A. 阶段 0 的结果

### A.1 加载器（2026-11-14，分支 `image-phase0`）

**对象与方法**

- `Comfy-Org/MiniMax-H3-Image` `0bb149f5` 的 `diffusion_models/minimax_h3_image_pruned_int8_convrot.safetensors`（20,979,314,802 字节、978 个张量）。
- 本体 21.0 GB 未获取。只取回头（102,800 字节）以及除块和 refiner 的大矩阵之外的全部张量（170 MB、205 个区间），其余作为空洞，用同样大小的稀疏文件试验。**没有读取 INT8 块权重和 refiner 矩阵的内容。**
- 检查程序为 `tests/image_dit_probe.c`（`make h3_image_dit_probe`，未加入 `make test`）。`build/bin/h3_image_dit_probe <transformer dir> build/bin/h3_shaders.metal [load]`。
- 为比较，获取了视频版 `Comfy-Org/MiniMax-H3` `54472221` 的 `minimax_h3_fl2va_pruned_int8_convrot.safetensors` 的头，以及官方 `MiniMaxAI/MiniMax-H3-Image` `5f904730` 的 `pdd_fused_heads.safetensors`（12.4 MB）。

**原样通过的部分**

| 阶段 | 结果 |
| - | - |
| `h3_weight_store_open` | 1 个分片、978 个张量。可从 `config` 元数据读取 `pdd_steps` 6 和 `pdd_sigmas` |
| `h3_gguf_inspect` | DiT、`INT8 ConvRot`、50 个块、有曲线 AdaLN。无错误 |
| `h3_hyperflow_inspect` | two_time 0、50 个块 |
| 块和 refiner 的张量名、形状 | `condition_proj`、`token_refiner.blocks.{0,1}`、`token_refiner.final_norm`、`blocks.{0,49}` 的 8 种、`rope.inv_freq` [16]、`video_patch_proj` [5376,96]、`final_layer.norm` 全部符合视频加载器的预期 |
| INT8 + ConvRot | `blocks.0` 的 4 个线性层在 `h3_weight_is_comfy_int8` 中为 1，ConvRot 组 256，`weight_scale` 可读。`qkv_proj` 作为 ComfyUI 的 [Q;K;V] 行顺序成为重排对象（refiner 的 BF16 也一样） |
| 曲线 AdaLN | `h3_adaln_curve_in_store` 为 1，`h3_adaln_curve_from_store` 接受 grid 1025、rank 8。`blocks.{0,49}.adaln_proj.linear` [96768,8] 和 `final_layer.adaln_proj.linear` [10752,8] 的权重（F16）和 bias（BF16）可展开为 F32 读取。无非有限值 |
| 以 PDD sigma 序列的 AdaLN | `h3_dit_schedule_precompute_curve` 接受 6 步。无条件时时刻行 6，有参考条件时 7（条件行增加 1） |
| 视频加载器 `h3_dit_load_t2va`（SSD 流式） | 进行到文本 refine、曲线 AdaLN 的预计算（50/50）、50 个块的流准备 |

**停止的位置**

视频加载器在 `load_core` 的最后（`src/model/h3_dit_setup.c:584-601`）停止。报告的错误是最后写入的 `required weight is absent: final_layer.audio_out.bias`。实际缺少的是以下 6 个，除此之外没有差异。

| 张量 | 图像版 | 视频加载器的预期 |
| - | - | - |
| `audio_patch_proj.weight` / `.bias` | 没有 | [5376,32] / [5376] |
| `final_layer.audio_out.weight` / `.bias` | 没有 | [32,5376] / [32] |
| `final_layer.video_out.weight` / `.bias` | [576,5376] / [576] | [96,5376] / [96] |

与视频版的 pruned int8_convrot 比较头时的差异也只有这 6 个和以下 2 点。

- AdaLN 的 bias 为 BF16（视频版为 F16）。读取通过。
- `blocks.N.attn.comfy_attention.config`（U8 [37]，内容为 `[{"attention": "comfy_kitchen_int8"}]`）有 50 个。引擎不读取，因此被忽略。

**PDD 头的排列**

把官方的 6 个（[6,96,5376]）与 Comfy-Org 版的 576 行进行了核对。

- 前 96 行与官方 head[0] 位一致（相对误差 0）。
- k = 1..5 的 96 行与 head[k] − head[0] 一致（相对误差 1e-8）。bias 也相同。
- 各头的 L2 为开头 58.85，差分为 1.15〜1.51。

因此 step k 的头可以用“开头 + 第 k 个”恢复。与 h3-image-mlx 的读取相同。

**发现的问题**

- `h3_gguf_inspect` 不区分图像 DiT 与视频 H3 DiT（role DiT、族为 MiniMax H3）。交给现在的导入口会被当作视频模型接受，生成时以上述错误停止。判别已在 2c 添加。
- `tests/test_real_dit.c` 在 04ceaec 时点无法编译（`h3_dit_load_t2va` 的参数为 28 个而调用为 25 个。是 LoRA 和 prep 参数加入之前的调用方式）。2c 把它列为回归确认，因此在改动无音频路径之前修正。

**对计划的影响**

- 第 4 章的“直接对应现有加载器的格式”，在头和小张量的范围内已确认。权重读取中新需要的只有不读取音频 4 个张量的路径，以及 6 个头的读取方式。
- AdaLN、INT8 + ConvRot、refiner、RoPE、patch 投影的加载器不改。
- INT8 本体的恢复值在下面的追试中确认。

**本体的追试（同日）**

获取本体（sha256 `83eb140f…6ee622`，与 h3-image-mlx 的 `weights.json` 值一致）（存放位置为 `~/H3MacPi-models/MiniMax-H3-Image/`。`~/Documents` 会同步到云端，因此放在外面），并用本体重复了相同检查。结果与稀疏文件时相同。

此外，把引擎恢复的权重（`h3_weight_load_bf16`：INT8 × 每行 scale、ConvRot 逆旋转、QKV 行重排）与用上游公式（h3-image-mlx `core.py`：`(int8 × scale)` 按输入侧每 256 个元素与 H256 相乘）恢复的值进行了比较。用 `h3_image_dit_probe … dump <tensor> <out>` 写出后用 numpy 比较。

| 张量 | 相对 L2 误差 | 与舍入到 BF16 的基准一致的要素 |
| - | - | - |
| `blocks.0.attn.qkv_proj.weight` [21504,5376] | 1.66e-3 | 99.91% |
| `blocks.0.attn.out_proj.weight` [5376,7168] | 1.66e-3 | 99.86% |
| `blocks.0.mlp.fc1.weight` [28672,5376] | 1.66e-3 | 99.91% |
| `blocks.0.mlp.fc2.weight` [5376,14336] | 1.66e-3 | 99.88% |
| `blocks.27.attn.qkv_proj.weight` | 1.66e-3 | 99.91% |
| `blocks.49.mlp.fc2.weight` | 1.65e-3 | 99.89% |
| `token_refiner.blocks.1.attn.qkv_proj.weight`（BF16） | 0 | 100% |

相对 L2 的 1.66e-3 正是把 F32 舍入到 BF16 的误差，剩余 0.1% 的要素是 1 ulp 的差异（舍入前运算顺序的差）。QKV 的重排（ComfyUI 的 [全部 Q; 全部 K; 全部 V] → 每个头的 [q; k; v]）也与上游的读取一致。

**作为与上游的差异留下的点**：h3-image-mlx 不恢复权重，而是把激活也旋转后量化为 INT8 的 W8A8 取积（`rotate_quantize`）。H3MacPi 把权重恢复为 BF16 后用自己的路径（BF16 或自己的 int8 量化）计算。因此输出不会位一致。阶段 2c 的比较按考虑该差异的容差进行。

### A.2 尺寸与质量（2026-11-14）

**条件**

- M5（24 GB）。h3-image-mlx `eccdf321`（0.1.0a5）、mlx 0.32.4、`stream` 模式、backend 自动选择（M5 因此为 W8A8 TensorOps）、prefetch 和 async 关闭。
- DiT 为 Comfy-Org int8_convrot、VAE 为 fp16。seed 42、6 步。
- 文本嵌入不是用上游的文本阶段，而是用 H3MacPi 自身的路径（`h3_image_text_embed`、手头的 Qwen3-VL Q4_K_M、前 50 层）制作后传给 DiT 阶段。第二天用上游的嵌入重新制作了同样的 8 组（附录 A.3）。时间、内存和下面的观察不变。
- 提示词有 2 个（`misc/image-phase0/prompts.json`）：陶艺家的人像（`potter`）、带文字的静物（`teapot`、手写的“OPEN”牌子）。

**时间与内存**（2 个提示词几乎相同。数值为 `teapot`）

| 尺寸 | 像素数 | 序列长度 | DiT 阶段 | 1 步 | DiT 阶段峰值 | VAE 阶段 | VAE 阶段峰值 |
| - | - | - | - | - | - | - | - |
| 768×768 | 0.59 MP | 607 | 41.7 s | 6.8 s | 2.48 GB | 0.8 s | 1.02 GB |
| 960×544 | 0.52 MP | 541 | 40.8 s | 6.7 s | 2.48 GB | 0.9 s | 1.02 GB |
| 1024×1024 | 1.05 MP | 1055 | 50.5 s | 8.3 s | 2.48 GB | 1.2 s | 1.04 GB |
| 2048×2048 | 4.19 MP | 4127 | 133.0 s | 22.1 s | 3.35 GB | 4.0 s | 1.25 GB |

- 小尺寸时间不缩短，是因为 `stream` 模式每步都重新读取全部块（6 步读取 117 GB，读取 18 秒 + 转换 7 秒）。若采用权重常驻的构成则会下降。
- 这是 h3-image-mlx 的值，不是 H3MacPi 的速度。内存是各阶段在单独进程中运行时的值。

**外观**（`misc/image-phase0/<prompt>/sheet_full.jpg`、`sheet_crop.jpg`）

- 4 个尺寸都无破绽地生成了构图、人物、手、文字。`teapot` 在所有尺寸都正确写着“OPEN”，黄色珐琅壶、白色杯子、蓝色木桌齐全。`potter` 的脸、手、陶轮、架子上的器皿都自然。
- 768×768 和 960×544（官方支持域 655,360 px 之下）也看不到破绽或崩坏。细节稍硬（轮廓较强），但作为视频的起始图像可用。
- 2048² 的皮肤和釉面质感细腻。1024² 比 2048² 细节柔和，但缩小显示时差异小。
- 判断基于 2 提示词 × 1 seed 的目视，未做指标评价。未尝试竖长、极端纵横比、人物全身、细小文字。

**已决定的事（提案）**

| 项目 | 提案 | 根据 |
| - | - | - |
| 图像模式的默认尺寸 | 1024×1024 | 以 2048² 不到 4 成的时间得到无破绽的图像 |
| 预设 | 1024 级和 2048 级按纵横比。上限暂为 2048 级 | 使官方默认（2048²）可选。4096 级在 M5 24 GB 上无实测 |
| 以视频尺寸生成 | 作为“视频起始图像用”，可选与视频画布相同的尺寸 | 768×768 和 960×544 出了可用的图像 |
| 潜在直接利用（阶段 4） | 前提已满足。是否着手由阶段 4 的质量比较（潜在直接利用与重新编码的差）决定 | 同上 |

设计书的“1024 级初始尺寸”可以原样采用。

### A.3 基准输出与文本路径（2026-11-14、15）

**文本路径**

- token ID：上游的分词器（`tokenizers`、`add_special_tokens=False`）与 `h3_tokenizer_encode` 的结果在 2 个提示词（39 token 和 31 token）上完全一致。不加特殊 token。手头 `tokenizer.json` 的 sha256 与 h3-image-mlx 固定的值（`a5d85b6d…`）相同。
- 上游的文本编码器（`qwen3vl_32b_minimax_h3_int8_convrot.safetensors`、27,141,342,152 字节、sha256 `bc2ced0f…` 与 h3-image-mlx 的固定值一致）：语言层为 50 层，元数据为 `{"num_hidden_layers": 50, "output": "unnormalized_hidden_after_layer_50"}`。与 H3MacPi 的 `h3_text_encode_bf16`（前 50 层、无最终 norm）是相同位置的输出。嵌入表和 norm 为 BF16，投影 7 种 × 50 层为 int8 + ConvRot。视觉塔（`visual.*`、BF16）也在同一文件中。
- 上游的文本阶段在 31〜39 token 时为 6.2〜6.7 秒，峰值 1.1〜1.2 GB。

**嵌入的数值比较**（[tokens,5120]、BF16。开头 token 的行范数约 15,100，其余 240〜370，因此看逐行的值）

比较了 3 个嵌入。上游原样（int8 权重、激活也量化为 int8 的 W8A8）、相同 int8 权重但不量化激活的计算（`stage_trace.py` 的 `H3_FLOAT_ACTIVATIONS=1`。表示权重本身的值）、H3MacPi（Q4_K_M 的 GGUF）。

| 基准 | 比较对象 | 逐 token 相对 L2（中位 / 最大） | 逐 token 余弦（中位 / 最小） | 行范数比 |
| - | - | - | - | - |
| int8 权重、激活不量化 | 上游原样（W8A8） | 1.4% / 3.0〜4.6% | 0.99990 / 0.9990 | 0.987〜1.010 |
| int8 权重、激活不量化 | H3MacPi（Q4_K_M） | 4.5〜4.7% / 16〜21% | 0.9990 / 0.977〜0.987 | 0.966〜1.010 |
| 上游原样（W8A8） | H3MacPi（Q4_K_M） | 4.6〜4.9% / 19〜21% | 0.9989 / 0.978〜0.983 | 0.956〜1.013 |

- H3MacPi 与上游的差，比上游的激活量化（1.4%）更大的是权重量化形式的差异（Q4_K_M 与 int8，约 4.5%）。与 H3MacPi 比较时误差最大的行是句末附近的词（`teapot` 第二次的“ te”、`potter` 的“ of”），序列后 1/4 稍大。
- 这不是把相同权重通过两种实现比较。引擎的文本编码器不读取 int8_convrot，因此未能证明“差异只来自量化形式”（第 9 章）。已确认的范围是位置、层数、形式一致，差异大小可由量化解释。

**嵌入差异对图像的影响**（相同 seed 42、相同初始噪声，以用上游原样嵌入制作的结果为基准的相对 L2）

| 比较 | 尺寸 | refiner 输出 | 1 步后 | 3 步后 | 最终潜在 | 图像 PSNR |
| - | - | - | - | - | - | - |
| 相同输入的再执行（`teapot`） | 768×768 | 0 | 0 | 0 | 0 | 一致 |
| 不量化激活的嵌入（`teapot` / `potter`） | 1024×1024 | 1.8% / 1.7% | 0.12% / 0.12% | 9.7% / 5.2% | 37% / 25% | 17.6 / 19.8 dB |
| H3MacPi 的嵌入（`teapot`） | 4 个尺寸 | 6.7% | 0.19〜0.66% | 3.7〜12% | 15〜46% | 15.3〜24.6 dB |
| H3MacPi 的嵌入（`potter`） | 4 个尺寸 | 8.8% | 0.23〜0.43% | 4.9〜12% | 24〜52% | 13.4〜20.4 dB |

- 上游的 DiT 阶段用相同输入再执行时位一致。基准输出可以复现。
- 6 步采样器会放大小小的嵌入差异。refiner 输出 1.7% 的差，最终潜在也会偏差 25〜37%，构图改变。H3MacPi 嵌入造成的偏差（15〜52%）是相同量级，并不特别大。
- 任何嵌入下图像都符合提示词，质量优劣目视看不出（即使用上游嵌入，4 个尺寸的“OPEN”牌子都正确写着，人物脸和手也自然）。
- 对阶段 2 的结论：最终图像的一致不能用于合格判定。每阶段放入基准输入比较（第 6 章）。第 1 步输出对 refiner 输出 7〜9% 的差也保持在 0.7% 以内，因此这里是观察 DiT 实现差异的地方。

**VAE**

- 图像 VAE（Comfy-Org fp16）的编码器 116 个张量和 `quant_conv` 2 个张量，与手头的视频 VAE（`video_vae/source/model.safetensors`、F16）全部位一致。解码器的 296 个张量形状全部不同，`post_quant_conv` 也是另一个。
- 手头的视频 VAE 为 F16，现有读取在读它。2a 的“能否读取 fp16”在视频侧已经成立。

**保存的内容**（`misc/image-phase0/<prompt>/`、已 gitignore、合计约 290 MB）

嵌入有 3 种：`embedding.upstream.safetensors`（上游原样。基准）、`embedding.upstream-float.safetensors`（不量化激活的计算）、`embedding.h3c.safetensors`（H3MacPi。`ids` 也包含）。

执行结果放在 `<嵌入种类>/<WxH>/`。`upstream/` 为基准，是 2 提示词 × 4 尺寸的 8 组。`h3c/` 是 11 月 14 日制作的相同 8 组，`upstream-float/` 是 1024×1024 的 2 组，`upstream-repeat/` 是用于确认再现性的 `teapot` 768×768 的 1 组。

| 文件 | 内容 |
| - | - |
| `request.json` | 提示词、尺寸、seed |
| `embedding.safetensors` | `embedding` BF16 [tokens,5120]、`tags` |
| `trace.safetensors` | `noise` F32 [24,H/16,W/16]、`sigmas`、`angles`（RoPE 的角度 [序列长度,48]）、`refined_text` BF16 [tokens,5376]、`block0_mod`、`block49_mod` [6,3,6,5376]、`final_mod` [6,1,2,5376]、`patches_after_step_1..6` 和 `head_out_step_1..6` F32 [行数,96] |
| `latent.safetensors` | 最终潜在 F32 [24,H/16,W/16]（已归一化） |
| `image.png` | 解码结果 |
| `profile.dit.json`、`time.*.txt` | 各阶段时间和峰值内存 |

制作方法在 `tools/image_phase0/README.md`。不修改上游代码，而是在运行时把保存行注入 DiT 阶段的源码（`stage_trace.py`）。

**还没有的内容**

- 带参考图像（编辑）的基准输出。涉及参考的 VAE 编码和视觉编码器，因此在阶段 2 后半制作。
- 与 H3MacPi 侧 DiT、VAE 输出的数值比较。在阶段 2 的各阶段以该基准为输入进行。

### A.4 许可证（2026-11-14）

阅读的内容：`MiniMaxAI/MiniMax-H3-Image` `5f904730` 的 `LICENSE`（18,208 字节，2026-11-11 更新）。与 GitHub `MiniMax-AI/MiniMax-H3-Image` `40850901` 的 `LICENSE` 字节一致。h3-image-mlx 附带的 `MODEL_LICENSE.txt` 是仅申请 URL 一行不同的旧版。**官方仓库中没有 `NOTICE` 文件。** 文案由契约 III.4 指定。

这不是法律判断，而是条文的阅读。发布前请确认条文本身。

| 项目 | 条文 | 内容 |
| - | - | - |
| 对象外地区 | I.5、V.4、附件 A 的 1 | EU、英国、韩国、美国。在这些地区权重和**输出**都不能使用、复制、发布、显示。日本属于对象地区 |
| 量化版的处理 | I.11 | 修改和派生为 Model Derivative，适用相同契约。Comfy-Org 的 int8 版也属于此 |
| 分发权重时 | III.1、III.2、III.4 | 交付契约副本。修改过的文件要醒目标注已修改。在 `NOTICE` 文本中加入“MiniMax-H3-Image is licensed under the MiniMax-H3-Image Community License Agreement, Copyright © 2026 MiniMax. All Rights Reserved.” |
| 推荐（非义务） | III.3 | 显示“Powered by MiniMax-H3-Image”、在生成文件中加入 AI 生成标识、公开使用体验 |
| 事先许可 | IV.1 | 公司及关联公司年收入超过 100 万美元，或向第三方提供 Hosted Service 时 |
| UI 显示 | IV.2 | 商用产品和服务在 UI 中醒目显示“MiniMax-H3-Image” |
| 约束用户 | V.2 | 在让用户使用权重或内置它的产品前，把用户约束到与 V 章和附件 A 同等以上的条件，并告知该限制适用 |
| 改进其他模型 | V.3 | 不能把权重和输出用于改进其他 AI 模型 |
| 提供生成功能的产品 | V.5 | 向第三方提供生成功能的产品，要实施、维持、检查防止违规使用的合理对策，拥有违规举报窗口，收到举报后调查并停止 |
| 输出的权利 | VI.4 | MiniMax 不对输出主张权利。责任在用户 |
| 公开时的显示 | 附件 A 的 12 | 把输出放到公开场合时，明示是机器生成 |
| 准据法 | IX | 香港法、香港法院专属管辖 |

**对 H3MacPi 的影响**

- 与视频版一样，不附带权重，由用户获取。即使如此，V.2（使用条件的通知）和 V.5（提供生成功能的产品的对策）会根据是否相当于“让用户使用内置权重的产品”“提供生成功能”而有不同解读。默认做法是在导入向导中显示契约全文链接和对象外地区，取得同意后才开始获取。
- 对象外地区也涉及输出的使用。在导入向导开头显示地区限制。
- 在图像模式 UI 中显示模型名“MiniMax-H3-Image”（模型名 chip 即可满足）。
- 在 PNG 中加入 AI 生成标识是推荐的。为应对附件 A 的 12，值得在阶段 1 中加入把标识放入元数据（tEXt/iTXt 或 XMP）的方针。
- 作为发布应用如何满足 V.5 的“举报窗口”尚未决定。与视频版的处理（`THIRD_PARTY_NOTICES.md`）一起决定。公开信息的确认在 A.5。

### A.5 关于 V 章第 5 项的公开信息（2026-11-15 确认）

对从用户处收到的调查结果（由另一个 AI 完成）中的出处逐一获取并阅读。不是法律判断。

| 出处 | 确认的内容 |
| - | - |
| GitHub `Comfy-Org/ComfyUI` Discussion #15959“Guidance for downstream tools on MiniMax H3 Community License Section V.5?” | 2026-08-29 发帖，未回答（评论 1 条）。提问者的条件是 MIT、免费、日语、通过 ComfyUI 本地执行、不附带权重。与 H3MacPi 几乎相同立场的提问，没有答案 |
| Hugging Face `MiniMaxAI/MiniMax-H3` Discussion #12“Any License Question Ask here!” | 对 2026-08-14 的提问（无法对本地权重施加主动过滤器。希望在下载页面把下游用户约束到附件 A），MiniMax 组织成员（ryanlee-dev）在 08-18 回答“All the arrangements you mentioned are allowed after you sign the license”，并给出申请 URL `https://platform.minimax.io/h3-license` |
| MiniMax 的 FAQ（`https://design.minimaxi.com/h3`、中文） | 安全对策是作为“为了让他人使用 H3 而托管的情况”来写的 |
| Hugging Face `MiniMaxAI/MiniMax-H3-Image` Discussion #3“Q&A About the License” | 2026-11-10 开始。没有涉及 V.5 的提问。有地区限制理由的说明和关于申请（`https://platform.minimax.io/console/license`）的回答：本地运行并把输出用于商用的个人也“申请即可获得 waiver。年收入低于 100 万美元免费”，申请后约 1 分钟通过邮件到达，即使拥有视频版 H3 的许可，H3 Image 也需要另行申请 |
| Reddit 的 AMA | 未阅读。收到的调查称这一点尚未解决 |

**解读**

- 没有官方明言“本地运行的发布应用不属于 V.5”。相反，也没有官方发言要求这类应用强制加入过滤器或远程监控。#12 的回答对无法施加过滤器的本地分发，把约束到条件的形式表述为“办理许可手续即可认可”。
- 因此目前没有根据给 H3MacPi 加入强制过滤器或使用监控。做的范围如下：导入时显示契约和对象外地区并取得同意（阶段 3 已实现）、显示使用条件（同）、明示接收违规联系的联系窗口（未定。发布页面或仓库的联系方式是否足够由发布者决定）、收到联系后在发布者可管理的范围（发布物、指引）内应对。
- 从 #3 的回答可知，MiniMax 也建议个人用户申请（免费 waiver）。导入画面的许可链接已有（`ImageModelSetup.swift` 的 `authorizationURL`）。条文是否要求必须申请无法从契约读出（IV.1 是年收入超过 100 万美元或托管的情况），因此应用只做引导。
- 若想确认，向 MiniMax 提问时缩小范围：“在日本发布的、不附带权重的本地应用是否适用 V 章第 5 项。若适用，举报窗口、对使用条件的同意、发布者可管理范围内的应对是否足够”。咨询和发帖由用户进行。

## 附录 B. 阶段 1 的结果

### B.1 实现的内容与相对计划的变更点（2026-11-15、分支 `image-phase1`）

新文件为 `ImageModels.swift`（种类、尺寸、草稿、记录、`images/` 的读写）、`ImageMetadata.swift`（PNG 的读写和 AI 生成标示）、`GenerationViewModel+Images.swift`（导入、显示、传递）。现有变更为 `Projects.swift`、`GenerationViewModel.swift`、`GenerationViewModel+API.swift`、`ModelLibrary.swift`、`CreationFormView.swift`、`PreviewPane.swift`、`ProjectViews.swift`、`SettingsPresets.swift`、两种语言的 `Localizable.strings`、`docs/API.md`、`docs/API.md`。

按计划加入的内容：`GenerationKind`、`ImageSizeProfile`（标准 1024 级、大 2048 级、视频用）、`ProjectFile` 的 `generationKind` 和 `imageDraft`、`ProjectImageRecord`、保存到 `images/`（先用隐藏名写入再改名）、并排视频和图像的列表、缩略图缓存（`images/.thumbnails/`）、预览的图像显示、3 种传递、`ProjectVideoRecord.sourceImage`、跟随 `importReference` 的记录和潜在复制、“所有项目”（最近项目、`~/Movies/H3MacPi` 直下、无题项目）。

相对计划的变更点：

| 计划 | 实际 | 理由 |
| - | - | - |
| 把种类菜单和模型名 chip 放在提示词栏工具栏开头 | 种类菜单放在面板上段（`topRow`）开头。模型 chip 只放在图像模式的工具栏 | 工具栏增加 2 个时，视频侧的 chip 和“继续生成”放不进面板宽度（640 pt）。实测超出约 20 pt，出现继续按钮时进一步超出。视频模型在窗口工具栏中 |
| 在 `H3ModelEntry` 中添加 `kind` 并放在同一列表 | 添加了 `kind`。图像模型放在另一个列表（`H3ModelLibrary.imageModels`、`activeImageModelID`） | 旧版会把 `models` 的全部项目作为视频模型读取 |
| 把无题项目的存放位置放到另一个文件夹 | 文件夹改为 `UntitledProjects/`，`project.json` 的标记也改为 `untitledProject`。旧文件夹 `Untitled/` 的旧项目照常处理 | 旧版启动时会重新打开最后打开的项目，关闭时若“`untitled` 且无视频”则删除。只改文件夹的话，只有图像的无题项目会经此路径消失 |
| 在 `GenerationMetadata.swift` 和 `AIDisclosure.swift` 中添加 PNG 的 AI 生成标示 | 写在 `ImageMetadata.swift`。把 IPTC 的 AI 项目放入 XMP（iTXt） | 与 MP4 的 box 操作没有共享部分 |
| 在 `/api/generate` 中添加 `kind` 或新设 `/api/generate-image` | 在 `/api/generate` 中添加 `kind`（`image` 为 501）。另有 `/api/kind`、`/api/project/import-image`、`show-image`、`use-image`、`delete-image`、`/api/result/image`、`GET /api/status` 的 `form` | 使导入和传递也能通过 API 进行。也用于确认的自动化 |

导入的处理：PNG 按字节原样放置。其他格式修正方向后转为 PNG，并继承原元数据（不丢失原图像具有的出处信息）。导入的图像不加 AI 生成标记。记录中写 `importedFrom`。

### B.2 确认的内容

`tools/image_phase1/roundtrip_check.py`（不需要模型、经 API、42 项）全部通过。应用以别名副本、把主目录指向工作文件夹运行，因此不触碰已安装应用的项目和设置。确认的内容：

- 新窗口为视频模式，无题项目创建在 `UntitledProjects/`，`project.json` 中没有旧版会反应的标记。
- 旧版的无题项目有视频则保留，空则被清理。
- 可以导入图像文件（PNG，以及横倒保存的 JPEG）。PNG 字节一致，JPEG 变为正确方向。记录中加入哈希、ID、像素尺寸。非图像文件返回理由且不添加任何内容。
- 预览显示和 `GET /api/result/image`。
- 3 种传递会切换视频表单，图像连同记录复制到 `references/`，`project.json` 以相对路径保存。不开始生成。
- 强制退出应用并重启后，只有图像的无题项目仍保留、被重新打开，图像模式和已传递的表单恢复。
- 旧格式项目作为视频项目打开，`project.json` 不增加图像用的键。

另外手工确认的内容：

- 把导入的图像作为第一张图像，用手头的视频模型（GGUF、SSD 流式、256×256、1 秒、4 步）生成视频。视频记录的 `sourceImage` 中有图像 ID，并出现在 `GET /api/project` 的 `source_image` 中。预览从图像切换为视频。
- `ImageMetadata` 的 AI 生成标示用单独程序写入 PNG 再读回（IPTC 的 `DigitalSourceType`、`AISystemUsed`、`AISystemVersionUsed`、`AIPromptInformation`、`dc:description`、`xmp:CreatorTool`）。生成路径还没有，因此尚未从应用调用。
- 画面（图像模式、视频模式、列表、所有项目）用截图确认。
- `native/H3MacPi/check_localizations.sh`：1229 键，缺失 0。

### B.3 还没有的内容、未确认的内容

- 图像生成（阶段 2）。图像模式的生成按钮始终禁用，从“添加图像模型”打开的模型管理中还没有图像模型的导入口（阶段 3）。
- 图像模式的 seed 输入栏。草稿和记录中有该项目。
- 图像删除写了操作和 API，但未执行（因为文件会进废纸篓）。
- 把图像移到其他项目的操作。在无题项目的保存（按文件夹移动）中会一起移动。
- “所有项目”中其他项目的视频，只能用于参考和用 Finder 显示。
- 发布构建（`package_app.sh`）中的显示和英文显示。确认是直接启动调试构建进行的，因此文案仍以日语键显示。
- 实际启动旧版（0.9.0）的并用测试。旧版动作是阅读代码得知的。

## 附录 C. 阶段 2 的结果

### C.1 实现的内容（2026-11-15、分支 `image-phase2`）

| 部分 | 文件 | 内容 |
| - | - | - |
| 图像 VAE 解码器 | `src/model/h3_image_vae.{h,c}` | 2D ViT 的分块解码。层数和宽度从权重形状读取。16×16 潜在的分块重叠 4 以上并线性混合 |
| 图像 DiT | `src/model/h3_dit_setup.c`、`h3_dit_block.c`、`h3_dit.c`、`h3_dit_private.h` | 允许无音频行的布局。把 `final_layer.video_out` 展开为按步的头（head[0] + 差分）。最终层为 F32。入口为 `h3_dit_forward_image` |
| 族 | `src/model/h3_model_family.c`、`include/h3.h` | `H3_FAMILY_H3_IMAGE`（只有 6 步、无能力） |
| 入口 | `include/h3_image.h`、`src/core/h3_image.c` | `h3_image_load_dir`、`h3_image_generate`。文本（在 4096 token 处截断）→ DiT 6 步 → VAE。sigma 序列从检查点元数据读取 |
| 导入时的判别 | `src/io/h3_gguf.c`、`ModelImport.swift` | `h3_gguf_info.still_image`。视频模型的导入以理由排除静态图像用 DiT |
| Swift | `H3ImageEngine.swift`、`GenerationViewModel+Images.swift` 等 | 生成、进度、中止、PNG（带 AI 生成标示）、记录、潜在的保存、图像模型文件夹登记 |
| API | `GenerationViewModel+API.swift`、`docs/API*.md` | `/api/generate` 的 `kind: "image"`、`/api/image-models`、`/api/image-models/add` |
| 检查 | `tests/image_vae_check.c`、`tests/image_dit_check.c`、`tools/h3_image_cli.c`、`tools/image_phase2/` | 与基准输出的逐阶段比较和端到端执行 |

模型文件夹为 `transformer/`、`vae/`（含 `config.json`）、`text_encoder/`、`tokenizer/`。DiT 只靠 SSD 流式（2 个块常驻）运行。

相对计划的变更点：

| 计划 | 实际 | 理由 |
| - | - | - |
| 把 `h3_video_vae.c` 的常量改为配置值并共用 | 改为图像用的单独文件（`h3_image_vae.c`）。GPU 运算使用与视频解码器相同的 | 不碰视频解码器，因此不会发生视频回归。P-H3（阶段 8）用的可变化在这个文件中足够 |
| 把 PDD 头放在 `src/model/h3_pdd.c` | 放入 DiT 的读取（`load_step_heads`） | 约 40 行，是写入 DiT 内部状态的处理 |
| 族能力为 `H3_CAN_ATTENTION_CACHE \| H3_CAN_ADALN_CURVE` | 无能力 | 未支持 int8 缓存。AdaLN 的曲线由检查点自身持有，不使用外部曲线文件 |
| 在 `make test` 中加入 4 个图像单元测试 | 加入了 3 个使用真实权重的检查程序（`make test` 之外）。`make test` 更新族表测试 | 布局和位置由现有 `h3_layout_build` 原样输出图像配置，因此几乎没有新的主机侧逻辑 |

### C.2 发现并修正的缺陷

在 M5 上，路径中含 `/transformer/` 的权重会从文件直接映射为 GPU 缓冲（`h3_gpu.m`）。Comfy-Org 的图像 DiT 中夹着长度为 37 字节的元数据用张量（`comfy_attention.config`），因此 BF16、F16、F32 的 307 个张量位于未对齐到元素大小边界的位置。原样映射会破坏值，DiT 的输出全部变成非有限值。从别名的文件夹（`diffusion_models/`）打开同一文件则不会被映射，因此检查程序中没有出现，只在经模型文件夹的端到端执行中首次出现。

修正：只映射对齐到元素大小边界位置的张量，其余按原样读取。视频模型文件（手头的 INT8 ConvRot 版）没有未对齐的张量，动作不变。

### C.3 与基准的比较（M5 24 GB）

**VAE**：解码上游的最终潜在 8 组（2 提示词 × 4 尺寸），与上游的 PNG 比较。PSNR 61.1〜62.7 dB、8 位值最大差 3、95〜96% 完全一致。差异来自上游用半精度计算。时间为 768² 1.9 秒、1024² 2.8 秒、2048² 12.1 秒（上游 4.0 秒。没有把分块 4 张一组处理因此较慢）。

**DiT、逐步**（以基准的“该步之前的潜在”为输入的速度比较）：

| 基准 | 尺寸 | 相对 L2（6 步） | 余弦（最小） |
| - | - | - | - |
| 上游原样（`teapot`） | 768×768 | 1.4〜4.3% | 0.9991 |
| 上游、激活不量化（`teapot`） | 768×768 | 1.0〜4.2% | 0.9991 |
| 上游原样（`potter`） | 1024×1024 | 1.2〜6.2% | 0.9981 |

- 与不量化激活的上游比较，差异也不缩小。差异的主因不是上游的 W8A8，而是引擎侧的计算（从 int8 恢复的权重和激活以 BF16 持有）。在视频 DiT 的现有容差（`tests/test_semantic_dit.c` 的相对 L2 小于 10%）之内。
- 位置、AdaLN 的行、按步的头中任何一个不对，都不会有这个一致。

**DiT、6 步端到端**（从基准的初始噪声）：最终潜在的相对 L2 为 20〜40%。与 A.3 看到的放大同量级，成为同一场景的另一幅画。目视与上游分不出优劣。

**时间与内存**（`h3_image_cli`、文本为 Q4_K_M）：

| 尺寸 | 文本 | DiT 6 步 | VAE | 峰值内存 |
| - | - | - | - | - |
| 768×768 | 7.5 s | 34.9 s（上游 41.7 s） | 2.1 s | — |
| 1024×1024 | 9.8 s | 48.1 s（上游 50.5 s） | 2.9 s | 7.7 GB |
| 1344×768（应用内） | — | 整体约 60 s | — | — |

峰值是文本编码器阶段。DiT 阶段为 2.3 GB。

### C.4 应用中的确认

在隔离的主目录中运行测试用副本，通过 API 操作。

- 图像模型文件夹的登记。视频模型文件夹和不存在的文件夹返回理由且不登记。
- 生成（768×768、44.5 秒）：PNG、记录（提示词、seed、sigma 序列、模型名、潜在的记述）、潜在文件（safetensors、F32 [24,48,48]）进入 `images/` 并出现在预览中。PNG 的 XMP 中有 AI 生成标示和提示词。
- 生成中的中止：2 秒停止，图像不保存，状态恢复。连续生成 2 张（第 1 张固定 seed、第 2 张随机）通过。
- 生成后的 GPU 分配为 0.63 → 0.65 → 0.67 → 0.67 GiB，不会持续增加（已加载视频模型状态下的值）。
- 视频回归：用相同 seed 重新制作阶段 1 确认中生成的视频（GGUF、SSD 流式、256×256、4 步、带第一张图像），潜在文件（`.h3lt`）字节一致。`make test` 也通过。

### C.5 留下的内容、未确认的内容

- **带参考图像的生成（编辑）**。布局和 AdaLN 的行预计现有即可，但参考的 VAE 编码（从 posterior 采样）和 `"Picture i: "` 形式的视觉块未实现。→ 阶段 5 已实现（附录 F）。
- **速度**。DiT 只有 SSD 流式。未支持 int8 缓存和常驻，也未加入能力表。VAE 的分块没有成组。
- **内存的预判**。大小上限只有边 4096 的检查，没有判断在这台 Mac 上能否运行。2048² 只确认了检查程序的 VAE，DiT 未跑。
- **官方 BF16 分发**（稠密 AdaLN、`pdd_fused_heads.safetensors`）。只运行了 Comfy-Org 的 int8_convrot 版。GGUF 图像 DiT 的判别也未加入。
- **图像模式的 seed 输入栏**和基于实测的进度估算（`ProgressEstimator`、`TimingCalibration`）。剩余时间是从经过时间简单外推。
- **模型导入向导**（阶段 3）。现在选择文件夹登记。模型管理画面不显示图像模型。
- **图像删除的执行**（与附录 B.3 相同理由）、**发布构建中的确认**、**英文显示的确认**。
- **权重指纹**。记录的 `model` 只有名字。
- 文本嵌入使用视频模型的 GGUF，因此相同 seed 也会与上游得到不同的画（A.3）。初始噪声也用 `h3_rng`，与上游（numpy）不同。

## 附录 D. 阶段 3 的结果

### D.1 实现的内容（2026-11-15、分支 `image-phase3`）

**图像模型的导入**（`ImageModelSetup.swift`）

- 获取的内容和固定的版本：

| 文件 | 获取源和版本 | SHA-256 |
| - | - | - |
| DiT（int8 + ConvRot、20,979,314,802 字节） | Comfy-Org/MiniMax-H3-Image `892de7cb…`（2026-11-10） | `83eb140f…6ee622` |
| VAE（fp16、1,168,505,312 字节） | 同上 | `d80e9c2e…8721af` |
| `vae/config.json`、`tokenizer/tokenizer.json` | MiniMaxAI/MiniMax-H3-Image `492fd8c4…` | `7fcc21be…e3e4bb`、`a5d85b6d…173c7` |
| `LICENSE` | MiniMaxAI/MiniMax-H3-Image `5f904730…` | `0ec3bb5e…6d423b` |

- 许可证正文在 11 月 11 日有一处变化（许可申请 URL 从 `platform.minimax.io/license` 变为 `/console/license`）。固定为附录 A.4 阅读的最新版。
- 文本编码器复制已导入视频模型的 `FL2VA/text_encoder`。同一卷上会成为克隆，容量不增加（确认：18.2 GB 的复制前后可用容量不变）。一个视频模型都没有时，在开始下载前说明理由并停止。
- 存放位置为 `Application Support/H3MacPi/ImageModels/MiniMax-H3-Image/`。在权重旁写 `LICENSE` 和 `H3IMAGE_PROVENANCE.json`（版本、各文件的哈希、核对时间）。
- 导入画面列出契约与视频模型不同、对象外地区（EU、英国、韩国、美国）也涉及图像、年收入超过 100 万美元和托管需要事先许可、商用显示“MiniMax-H3-Image”、公开时明示机器生成、禁止训练、改进其他模型，并附正文链接。没有确认勾选则不能下载。
- 完成后登记到所有窗口的列表（`ModelLibrary.registerImageModel`）。记录的 `model` 中加入获取源和版本。

**模型管理**：添加了“图像模型”分类。列表、切换使用的模型、添加文件夹（带检查）、管理并删除已下载模型。删除只删除图像模型文件夹。文本编码器是复制，因此与视频模型之间没有引用关系。

**项目**：把图像移到其他项目的操作（连同记录和潜在。移动目标重名时加编号）。列表中图像的“其他”和 `/api/project/move-image`。

**许可证标示**：`THIRD_PARTY_NOTICES.md` 中加入 MiniMax H3 Image 一节。“关于 H3MacPi”和帮助菜单中加入图像模型许可证的链接。

**API**：`/api/image-models/setup`、`/api/image-models/setup/cancel`、`GET /api/image-models` 的 `setup`、`/api/project/move-image`。

### D.2 执行的排他

- 视频生成、图像生成、int8 缓存创建、RefMod 提取在进程中用 1 条串行队列（`H3Engine.workQueue`）运行。图像引擎也使用同一队列，因此从其他窗口或 API 重叠开始也不会同时运行。
- 同一窗口共用 `isGenerating`。图像生成中不会开始视频生成和占用 GPU 的放大（SwiftVR、SeedVR2 等），放大、导入、缓存创建过程中不会开始图像生成。
- 图像生成读取的内容（文本编码器、DiT、VAE）每次生成都会释放。切换到视频时不会残留图像模型的权重（生成后 GPU 分配不增加见附录 C.4）。
- 现有约束仍然存在：在其他窗口运行中的放大与本窗口的生成没有串行化（视频也一样）。

### D.3 设计书 §10.3 的项目

| 项目 | 状况 |
| - | - |
| 新窗口从视频开始，旧项目也能作为视频打开 | 检查确认 |
| 模式往返后各草稿和模型选择保持 | 检查确认（草稿）。模型选择按视频、图像分别保存 |
| 只有图像的无题项目在重启时不消失 | 检查确认（强制退出后启动） |
| 从画廊传到开始、结束、参考的内容与模型显示一致 | 检查确认（表单内容）。实际生成视频并确认了 `sourceImage` |
| 删除原图像或生成源项目后，接收方视频的输入不丢失 | 传入的图像连同记录复制到 `references/`（检查确认）。移动原图像后副本仍保留 |
| 潜在缺失、损坏、图像编辑、尺寸不一致、未支持 VAE 时的回退 | 潜在直接利用（阶段 4）未着手，因此现在总是从像素输入 |
| 取消、失败、容量不足后能再生成，中途文件不作为成品残留 | 确认中止后再生成。图像先用隐藏名写入再改名。容量不足未试 |
| 多窗口、API、视频生成、图像生成、其他重 GPU 处理遵守执行约束 | D.2。未进行多窗口的实际运行（串行队列共用已在代码中确认） |
| 不破坏现有视频、拼接、唇形同步、RefMods、放大、模型管理 | 视频生成的潜在字节一致（附录 C.4）。`make test` 通过。拼接、唇形同步、RefMods、放大未实际运行 |
| 从生成记录能识别并恢复生成时的模型和设置 | 记录中有提示词、seed、sigma 序列、尺寸、模型名、获取源、版本。“恢复设置”回到图像表单 |

### D.4 确认的内容

- 导入的端到端：放置已获取的 DiT，实际下载 VAE（1.17 GB）。列表确认、下载、3 个小文件的获取、文本编码器的复制、22 GB 的 SHA-256 核对、记录的写入、登记全部通过，并用导入的模型生成了图像（768×768、45.6 秒）。DiT 21 GB 的下载本身走现有下载器路径，本次确认未跑。
- 没有确认勾选的 API 调用返回 400。
- 图像移动：图像、记录、潜在移到移动目标的 `images/`，并从原项目消失。不是项目的文件夹会被拒绝。
- `tools/image_phase1/roundtrip_check.py`：47 项全部通过。`make test`、本地化检查也通过。

### D.5 留下的内容、未确认的内容

- **没有视频模型的用户**无法导入图像模型（没有单独获取文本编码器的路径）。
- **获取源只有 Hugging Face**。未使用上游默认的 ModelScope。
- **许可证 V.5**（向第三方提供生成功能的产品所需的、使用限制的通知和举报机制）作为发布应用如何满足仍未定。只做到在导入画面和帮助中显示条件。
- 拼接、唇形同步、RefMods、放大的回归未实际运行。多窗口的同时操作也未实际运行。
- 图像删除的执行、发布构建和英文显示中的确认，与附录 B.3、C.5 一样未确认。
- 阶段 2 留下的内容（带参考图像的生成、内存预判、seed 输入栏、官方 BF16 分发、速度）原样保留。带参考图像的生成在阶段 5 实现（附录 F）。

## 附录 E. 阶段 4 的结果

### E.1 前提的确认（2026-11-15、分支 `image-phase4`）

- 图像 VAE 和视频 VAE 的 `latents_mean`、`latents_std` 24 个值都相同。编码器权重也相同（附录 A.3），因此图像模型输出的归一化潜在 [24, H/16, W/16] 与视频起始、结束图像的条件潜在处于同一空间。
- 视频侧把起始、结束图像作为 1 帧通过 `h3_video_vae_encode`，得到 [24,1,h,w] 后 patch 化（`src/core/h3.c`）。

### E.2 生成时的潜在与重新编码潜在的差

`tests/image_latent_reencode.c`：把生成图像的 PNG 通过视频 VAE 的编码器，与生成时保存的潜在比较。

| 图像 | 相对 L2 | 余弦 | 差异最大的通道 | 编码时间 |
| - | - | - | - | - |
| 768×768 | 20.9% | 0.9784 | 20（74%） | 5.7 s |
| 1344×768（其 1） | 17.2% | 0.9856 | 17（50%） | 9.9 s |
| 1344×768（其 2） | 16.6% | 0.9863 | 18（36%） | 10.1 s |

解码器和编码器不是彼此的逆，因此生成时的潜在距离“编码器输出的潜在”约 2 成。差异偏向后部通道（16 以后）。

### E.3 入口

- `h3_params.first_frame_latent`、`last_frame_latent`（safetensors 的路径）。只有潜在网格与视频画布相同、且元数据表明是 H3 VAE 的归一化潜在时，才代替 `h3_pooled_video_encode` 使用。尺寸不同、元数据没有或不同、类型不同、有非有限值、无法读取时，把理由写入日志并编码图像（`h3_frame_latent_load`、`tests/test_frame_latent.c` 的 12 项）。
- 图像本身仍然需要（Qwen 的视觉编码器读取像素）。条件缓存的键中加入了潜在文件。
- Swift 侧：`H3GenerationParams.firstFrameLatent`、`lastFrameLatent`。起始、结束图像是生成图像（或 `references/` 的副本），且记录的潜在网格与画布一致时，传入相邻的 `.latent.safetensors`（`ProjectFiles.frameLatent`）。设置 `useImageLatents`（默认关闭）和 API 的 `frame_latents`（按请求指定）。

### E.4 视频中的比较（M5 24 GB、GGUF、SSD 流式、768×768、1 秒、6 步）

把 768×768 的生成图像作为第一张图像，用相同 seed 比较两条路径。

| seed | 路径 | 第一帧与原图像的 PSNR | 生成时间 |
| - | - | - | - |
| 777 | 直接使用潜在 | 27.52 dB | 232.1 s（启动后第 1 次） |
| 777 | 编码图像 | 28.12 dB | 224.1 s |
| 778 | 直接使用潜在 | 27.46 dB | 210.6 s |
| 778 | 直接使用潜在（再执行、有条件缓存） | 27.46 dB（与第 1 次潜在字节一致） | 202.9 s |
| 778 | 编码图像 | 28.08 dB | 214.3 s |

- **第一帧是编码图像的传统路径更接近原图像**（2 个 seed 都约 0.6 dB）。视频模型是以“编码器输出的潜在”为条件训练的，因此距离它 2 成的生成时潜在作为条件稍有偏离。
- 目视看，两条路径的视频看不出质量差异（并排确认第一、中间、最后一帧）。
- **时间差测不出来。** 能省的是编码的 5.7 秒，但相同设置下每次执行也有约 8 秒波动。相同输入的第二次以后，现有条件缓存会省去编码。
- 相同输入、相同路径的再执行，潜在文件字节一致。

### E.5 判断

- **潜在直接利用默认不使用。** 再现性不提高（略有下降），时间收益小于每次执行的波动。计划第 6 章写的效果预期（768×768 约 8 秒）与编码实测 5.7 秒吻合，但在整体中没有成为有意义的差。
- 保留入口。已确认带回退的动作，可通过 API 的 `frame_latents: true` 尝试。应用画面不显示切换。
- 保留阶段 1 加入的潜在保存（可用于再解码和带参考图像的生成）。

### E.6 未确认的内容

- 最后一张图像（`last_frame_latent`）的实际运行、960×544 等非正方形的比较、长视频或步数较多的设置下的比较。
- 引擎回退的实际运行（传入尺寸不同的潜在而落回图像编码）。已确认到读取函数的单元测试和应用侧的事前判断（仅网格一致时传入）。
- 比较是 1 张图像、2 个 seed、1 个设置，指标只有第一帧的 PSNR。

## 附录 F. 阶段 5 的结果（图像编辑）

### F.1 实现的内容（2026-11-15、分支 `image-phase5`）

**引擎**

- `include/h3_image.h`：`h3_image_params` 中加入 `references`（`h3_image_reference` 的数组。`path` 和可选的 `latent_path`）、`reference_count`（最多 16）、`reference_max_short_edge`（0 为 2048）。结果中加入每个参考的编码尺寸、是否使用了潜在、文本行数、参考花费的时间。公开了 `h3_image_reference_canvas`（使用参考时的尺寸）。
- `src/core/h3_image.c`：有参考时，视觉塔（`h3_vision_encode_bf16`）→ 文本（`h3_multimodal_encode_image_edit_bf16`）→ 参考的 VAE 编码（`h3_video_vae_encode`。传入图像模型的 `vae/`）→ 行加 0.1% 噪声 → `h3_dit_load_conditioned`。各阶段用自己的 autorelease pool 包裹。进度的阶段中加入 `vision` 和 `reference`。
- `src/model/h3_multimodal.c`：`"Picture n: "` 形式的组装（`build_pictures`）。提示词自身的 token 在 4096 处截断。位置和标签使用与视频相同的函数。视频用的组装不变。
- `src/model/h3_video_encoder.c`：在 `<dir>/../config.json` 找不到 `config.json` 时查看 `<dir>/config.json`（图像模型放在权重旁）。视频模型的查找方式不变。
- 检查与工具：`tests/test_image_reference.c`（参考尺寸规则、24 项、加入 `make test`）、`tests/image_reference_encode.c`、`tests/image_text_embed.c`（带参考）、`tests/image_dit_check.c`（带参考）、`tools/h3_image_cli.c`（参考、`latent=`、`short=`）、`tools/image_phase5/`（按阶段运行上游编辑并保存中间值的工具，以及比较脚本）。

**应用**

- 图像模式面板中加入“添加参考图像…”。有参考时显示带编号的缩小图像列表。按缩小图像下方的 `<Picture n>` 会插入到提示词末尾。右键可前后交换和移除。
- 预览和列表的图像加入“编辑此图像”（把该图像作为唯一参考进入图像模式。尺寸与图像一致。提示词为空时填入 `Edit <Picture 1>. `），“其他”中加入“添加到图像编辑的参考”。
- 参考文件用与视频输入相同的机制复制到项目的 `references/`（图像记录和潜在也一起）。`project.json` 的 `imageDraft.references` 为相对路径。生成会等待复制完成后开始。
- 记录（`ProjectImageRecord`）中加入 `references`（文件、SHA-256、原图像的 `assetID`、编码尺寸、是否使用了潜在）和 `referenceSeconds`。编辑结果也加入 AI 生成标识（与生成图像相同的路径保存）。
- API：`/api/generate` 的 `kind: "image"` 加 `references`、`reference_short_edge`、`reference_latents`。`/api/project/use-image` 的 `as` 加 `edit`、`edit_reference`。`GET /api/status` 的 `form.image.references`、`GET /api/project` 的图像的 `references`。写入 `docs/API.md`、`docs/API.md`。
- 本地化：日英各添加 18 条文案（检查为 1305 键，无缺失）。

**相对设计（第 5 章）的变更点**

| 设计 | 实现 | 理由 |
| - | - | - |
| 参考文件作为“项目内文件”持有 | 原样使用现有的复制到 `references/`。不创建新位置 | 可与视频输入相同处理，记录和潜在的携带（阶段 4 制作的）也能共用 |
| 输出尺寸“给出”与参考 1 纵横比一致的候选 | 加入第一个参考时对齐尺寸（图像模型接受的尺寸则原样，否则相同形状约 1 兆像素）。之后用户可以修改 | 不增加让用户选候选的画面 |
| 参考短边上限默认与上游相同为 2048 | 引擎默认 2048，应用默认 1024 | F.4 实测中 2048 时间约 2 倍 |
| 潜在直接利用“测量后决定” | 编辑中默认使用（F.5） | 不变的部分更接近原图像，时间也更短 |
| （设计中无） | 加入参考编码像素数的上限（相当于 2048×2048） | 防止横长的大图像让参考行数无限增加。上游没有的限制 |

### F.2 上游基准（M5 24 GB、1024×1024、seed 42、int8 + W8A8、流式）

参考为用阶段 0 基准制作的 1024×1024 的 2 张（茶壶、陶艺家）。输出在 `~/H3MacPi-models/image-phase5/`（仓库外）。

| | 文本行（其中视觉） | 参考行 | 生成图像行 | text | references | DiT | VAE |
| - | - | - | - | - | - | - | - |
| 参考 1 张 | 1059（1026） | 1024 | 1024 | 13.5 s | 3.9 s | 113.0 s | 1.2 s |
| 参考 2 张 | 2098（2052） | 2048 | 1024 | 18.4 s | 6.0 s | 171.9 s | 1.2 s |

最大内存为 DiT 阶段 3.0 GB（1 张）、3.6 GB（2 张）。无参考的 DiT 为 50.5 秒（附录 C.3）。

### F.3 引擎与基准的比较

**参考的潜在**（茶壶、64×64）

| 比较对象 | 相对 L2 | cos |
| - | - | - |
| 引擎（平均）与上游 posterior 的平均 | 0.0050 | 0.999988 |
| 引擎（平均）与上游采样的潜在 | 0.0290 | 0.999591 |
| 上游的采样与上游自身的平均 | 0.0288 | 0.999602 |

编码器输出相同的值。差异大半来自上游的采样（归一化后标准差平均 0.024），引擎使用平均。误差不偏向分块接缝。

**文本嵌入（含视觉、参考 1 张）**

- 行数（1059）、标签（视觉 1026 行、语言 33 行）一致。
- 语言行：相对 L2 0.010（逐行中位 0.054）。与阶段 0 纯文本比较相同水平。
- 视觉行：逐行中位 0.098。整体相对 L2 为 0.76，但被范数超过中位 5 倍的少数行支配。上游这样的行在第 0、45、80、151、259 个，引擎只有第 0 和 80 个。去掉它们后为 0.21。
- 视觉塔的输出本身（进入语言层之前）：合并后 0.0895（逐行中位 0.048）、DeepStack 第 1 段 0.0217。上游的视觉塔不量化激活（W8A8 和浮点执行输出一致），因此这个差异来自引擎权重（GGUF 的 Q4_K_M）与上游权重（int8）的不同。输入像素相同（1024×1024、无缩放）。
- 上游之间（W8A8 与不量化激活的执行）最终嵌入也整体差 0.086、逐行中位差 0.021。

视觉行的差比文本行大。DiT 的比较放入上游嵌入进行，用引擎自身嵌入的结果在实际编辑中确认（F.4）。

**DiT**（上游嵌入、标签、加了噪声的参考行、初始噪声，逐步）

| | 速度的相对 L2（6 步） | cos | 1 步 | 6 步 |
| - | - | - | - | - |
| 参考 1 张 | 0.0127〜0.0230 | 0.99974 以上 | 15.1〜16.2 s | 94.6 s |
| 参考 2 张 | 0.0111〜0.0234 | 0.99973 以上 | 23.8〜25.6 s | 约 148 s |

参考 1 张时，连续跑 6 步后的最终潜在也以相对 L2 0.0226（cos 0.99975）与基准一致。无参考的生成在 6 步后会变成别的构图（附录 A.3），但编辑中参考决定结果，因此差异不会扩大。

### F.4 端到端执行（M5 24 GB）

- **引擎单体（CLI）**、1024×1024、参考 1 张（1024×1024）、seed 42：文本 12.2 秒、参考 9.5 秒（视觉塔和 VAE 编码）、去噪 93.0 秒、解码 2.9 秒、整体 117.8 秒。进程最大内存 8.40 GB（无参考为 7.7 GB）。
- 生成的图像中，白杯子被绿色陶器鸟替换，茶壶、牌子、桌子保持原样。上游相同输入的结果保留了杯子并在上面放鸟。seed 和文本编码器不同，因此不是判断哪个正确的比较。
- **应用**（经 API，指定项目外的 PNG 为参考）：参考复制到 `references/`，整体 118.8 秒生成了图像和记录。记录中有参考文件、哈希、尺寸。
- **再编辑编辑过的图像**（把茶壶变红）：保持鸟、牌子、桌子，只变了颜色。
- **GPU 分配**：编辑后剩余为 0.812 GiB，连续 3 次也不增加（无参考生成后为 0.626 GiB）。
- **参考的尺寸**（2048×2048 的参考、生成为 1024×1024）：

| 编码参考的短边 | 参考行 | 参考 | 去噪 | 整体 | 最大内存 |
| - | - | - | - | - | - |
| 2048（上游规则） | 4096 | 45.0 s | 182.8 s | 244.4 s | 8.23 GB |
| 1024 | 1024 | 10.3 s | 95.3 s | 121.9 s | 8.39 GB |

应用默认设为 1024。2048 可通过 API 的 `reference_short_edge` 指定。画面不显示切换。

### F.5 潜在直接利用（5e）

把应用生成的 1024×1024 图像作为参考，用相同提示词和 seed 编辑 2 次（把茶壶变红）。

| | 参考花费的时间 | 整体 | 与原图像的 PSNR：64 像素块中位 | 同：上位 1/4 的块 |
| - | - | - | - | - |
| 编码图像 | 9.6 s | 119.2 s | 32.19 dB | 37.67 dB |
| 使用保存的潜在 | 1.2 s | 116.3 s | 32.97 dB | 40.41 dB |

两张之间的 PSNR 为 36.38 dB，看不出外观差异。编辑中不变的部分（上位块），使用潜在时更接近原图约 2.7 dB。这与视频第一帧（附录 E）相反，估计是因为编辑中参考的潜在直接决定输出的大部分。

**判断**：编辑中默认使用（`useImageLatentsForEdits`、默认开启）。仅在参考是应用生成的图像（或其 `references/` 副本）、作为参考使用的尺寸与图像相同、且 **PNG 的哈希与记录一致** 时使用。外部修改过的图像从像素编码。可通过 API 的 `reference_latents: false` 关闭。比较只有 1 组。

### F.6 与上游不同的点

- 参考的潜在为 posterior 的平均（上游为 seed 42 的采样）。
- 加到参考行的噪声和初始噪声用 `h3_rng`（上游为 numpy）。
- 文本编码器和视觉塔为视频模型的 GGUF（上游为 int8 + W8A8）。视觉行的嵌入如 F.3 与上游不同。
- 编码参考的像素数上限（相当于 2048×2048）。应用的默认短边上限为 1024。
- 图像缩放用 ImageIO／CoreGraphics（上游为 Pillow 的 Lanczos）。本次比较只有 1024×1024 的参考，未经过缩放。

### F.7 确认的内容

- `make test` 通过（含参考尺寸规则 24 项）。
- `tools/image_phase1/roundtrip_check.py`：62 项全部通过（其中编辑相关 15 项：参考的设置、顺序、重复、复制到 `references/`、`project.json` 的相对路径、非法请求的拒绝、重启后的恢复）。
- 本地化检查：1305 键，无缺失。
- 画面：目视确认了排列 3 张参考的面板、编辑中的进度、编辑后的预览。
- 默认设置（不带 `reference_latents`）下，把生成的图像作为参考会使用潜在（引擎日志）。编辑中途中止会停止，图像不保存。
- 确认用的应用以别名副本和不同主目录运行，退出后删除了设置区域。没有写入已安装应用的设置。

### F.8 留下的内容、未确认的内容

- **画面操作本身**（按按钮、右键交换、文件选择）。确认到经 API 和画面外观为止。未实现拖放添加。
- **参考 3 张以上的生成**、16 张、非正方形参考、小于 1024 的参考（会被放大）、接近纵横比上限。生成只有 1 张和 2 张，都是 1024×1024 的参考。
- **大输出与参考组合**（例如给 2048×2048 输出加参考）的内存。事前判断仍然没有。
- **未阅读 MiniMax 官方管线的代码。** 参考尺寸、标签、噪声、posterior 的处理依据 h3-image-mlx 的实现。
- **视频回归的实际运行。** 视频侧碰到的只有 VAE 配置文件查找位置的追加（传统位置优先）和 `h3_multimodal.c` 的函数追加。`make test` 通过，但未重新生成视频比较。
- 用“恢复设置”从编辑记录恢复参考、引擎回退（传入尺寸不同的潜在时落回像素）的实际运行、空提示词中填入 `Edit <Picture 1>. `。
- 编辑质量的评价。只看了 3 个编辑（替换 1、颜色变更 2）。人物、文字、多参考合成未看。
- 英文显示和发布构建中的确认、面向用户的指南（`docs/` 的指引）与之前的阶段一样未着手。

## 附录 G. 阶段 6 的结果（收尾）

### G.1 实现的内容（2026-11-15、分支 `image-phase6`）

- **事前判断**（`h3_image_plan`、`include/h3_image.h`）：不读取权重，估算文本和 DiT 的 token 数、各阶段的内存。计算直接使用视频用的 `h3_plan_compute`。`h3_image_generate` 首先运行它，对放不下的请求（判定 `H3_PLAN_TOO_LARGE`）附理由拒绝。可用 `H3_PREFLIGHT=0` 省去。文本 token 数通过实际组装编辑的排列（`"Picture n: "`、视觉 token、提示词）来计数（`h3_multimodal_image_edit_token_count`）。
- **文本编码器的预读**：应用的图像生成也像视频一样设为 1 层（未设置 `H3_QWEN_PREFETCH_DEPTH` 时）。M5 的默认是 3 层，文本阶段多用约 3.7 GiB。
- **应用**：有参考时，在参考列表下方显示“参考增加的 token”和“所需内存的参考值”。余量不足和无法生成时显示理由，无法生成时也禁用生成按钮。`GET /api/status` 的 `form.image.plan` 也显示。
- **seed 输入栏**：图像模式面板上部的“seed”。每次变化／固定、输入值、使用显示中图像的 seed。
- **指南**：在 `docs/GUIDE.md`、`docs/GUIDE.md` 中加入“制作和编辑静态图像”。无题项目存放位置的记述也改为当前实现（`UntitledProjects`）。
- **工具**：`h3_image_cli … plan`（只显示估算）。
- 本地化：日英各添加 8 条文案（1313 键，无缺失）。

### G.2 估算与实测（M5 24 GB、预读 1 层）

| 请求 | 文本 token | DiT token | 估算（最大阶段） | 实测最大 | 整体时间 |
| - | - | - | - | - | - |
| 从文本 1024×1024 | 15 | 1039 | 4.8 GiB（文本） | 4.76 GiB | 60 s |
| 编辑、参考 1 张（1024×1024） | 1048 | 3096 | 5.8 GiB（文本） | 5.30 GiB | 122 s |
| 编辑、参考 960×544（以 1792×1024 读取）、输出 1344×768 | 1816 | 4616 | 6.0 GiB（文本） | 5.51 GiB | 175 s |
| 编辑、参考 3 张（1024×1024 两张和 960×544） | 3915 | 8779 | 6.5 GiB（文本） | 6.05 GiB | 401 s |

4 个实测都在估算之内。文本 token 数与运行时计数的行数一致。把预读设为 1 层后，参考 1 张编辑的最大内存从 8.4 GB（附录 F.4、预读 3 层）降到 5.7 GB，时间不变。

只确认了估算的内容：

- 正方形参考 8 张：文本 8265 token，超过快速处理的上限（7936）。判定为“用慢的方法处理”。DiT 为 7.8 GiB。
- 正方形参考 16 张：文本 16509 token，超过文本编码器的上限（16384）。引擎在 0.3 秒内拒绝。**正方形参考的实际上限是 15 张。**
- 从文本 2688×1536：DiT 4.8 GiB。未实际运行（2048×2048 在 G.6 实际运行）。

### G.3 编辑的追加验证（引擎单体）

- **非正方形、小参考**（把 960×544 放大到 1792×1024 读取。输出 1344×768）：构图和文字保持，茶壶变红。不过提示词写了“其余保持原样”，杯子也变红了。
- **参考 3 张**（“把 <Picture 2> 的器皿放到桌上，背景改为 <Picture 3> 的工房。保留茶壶、杯子、牌子。”）：

| | 器皿 | 背景 | 茶壶、杯子、牌子 |
| - | - | - | - |
| 引擎、seed 5 | 未放置 | Picture 2 的工房 | 保留 |
| 引擎、seed 6 | 放置 | Picture 3 的工房 | 保留 |
| 引擎、seed 42 | 放置 | 工房的架子（无人物） | 保留 |
| 上游、seed 5 | 放置 | Picture 2 的工房 | 保留 |
| 把引擎的文本嵌入放入上游 DiT | 放置（与上游几乎相同的画） | Picture 2 的工房 | 保留 |

  只有引擎的 seed 5 没有放置器皿。把引擎的嵌入放入上游 DiT 后得到与上游相同的结果，因此原因不是引擎的文本、视觉嵌入（附录 F.3 中与上游有差异的部分），而是初始噪声（seed）的不同。使用多个参考的指示有时会因 seed 只能部分反映。
- 这 3 张的嵌入，视觉行与上游的逐行中位差 0.136，语言行差 0.069（参考 1 张时为 0.098 和 0.054）。

### G.4 确认的内容

- `make test` 通过。`tools/image_phase1/roundtrip_check.py` 62 项全部通过。本地化检查 1313 键，无缺失。
- 发布配置的构建通过。把该可执行文件做成确认用 bundle（别名、不同设置区域、不同主目录）并以英文启动，目视确认图像模式面板（参考 2 张、seed、内存参考值）以英文显示。
- 应用状态（API）中显示参考 1 张和 2 张的估算。

### G.5 留下的内容、未确认的内容

- **画面操作**（按钮、右键、文件选择、打开 seed 输入栏）。按用户指示本次省略。seed 只看到了按钮显示。
- 在画面上显示“余量不足”“无法生成”（需要排列 8 张以上参考）。引擎判定与文案的对应已确认。
- 引擎拒绝请求时的文案仍为英文（应用会事先做相同判定并用日语停止，因此通常不出现）。
- 参考 4 张以上的实际运行、2688×1536（横长、竖长的“大”）的实际运行。2048×2048 在 G.6 确认。
- 编辑指示的遵循程度仅限这里看到的数例。有颜色变更波及相邻物体的例子，以及因 seed 导致部分指示丢失的例子。
- 公开站点的页面（`docs/*.html`）未更新。发布时进行。
- 视频回归的实际运行与阶段 5 一样未进行（视频侧代码本次未碰。`H3Engine.swift` 只是把估算的转换提取为函数）。

### G.6 2048×2048 的确认（2026-11-15、按用户指示追加）

**引擎单体**（M5 24 GB、预读 1 层、seed 7）

| 请求 | DiT token | 估算（最大阶段） | 实测最大 | 文本 | 参考 | 去噪 | 解码 | 整体 |
| - | - | - | - | - | - | - | - | - |
| 从文本 2048×2048 | 4127 | 4.81 GiB（文本） | 4.80 GiB | 8.0 s | - | 131.5 s | 11.9 s | 151.7 s |
| 编辑、以 1024 读取 2048×2048 的参考 | 6179 | 5.81 GiB（文本） | 5.30 GiB | 11.5 s | 10.1 s | 212.9 s | 12.1 s | 247.0 s |
| 编辑、以 2048 读取 2048×2048 的参考 | 9251 | 5.82 GiB（DiT） | 5.63 GiB | 11.7 s | 43.7 s | 345.8 s | 11.9 s | 413.5 s |

- 3 个都生成了正常图像，实测在估算之内。从文本生成与估算的差只有 0.01 GiB（文本阶段的固定 4.8 GiB 原样出现）。
- 从文本生成的图像，1:1 看也看不到分块接缝（VAE 解码为 121 个分块、12 秒）。
- 两个编辑都替换了杯子为鸟，其余保持原样。1:1 裁切下细节（直到表面小伤痕的位置）也保持。参考以 2048 或 1024 读取，不变部分与原图像的接近程度都不变（64 像素块 PSNR 中位 28.08 dB 和 27.75 dB，上位 1/4 的块 33.09 dB 和 33.47 dB）。时间多 1.7 倍。**应用默认（以 1024 读取）即使对 2048×2048 输出也不需要改变。**

**应用**（经 API、“大”正方形）

- 从文本 2048×2048：141.5 秒。PNG 6.3 MB、潜在 1.6 MB（128×128）、记录保存。
- 把该图像作为参考以 2048×2048 编辑（夕景改为雪夜）：217.6 秒。保持灯塔和岩石的形状，天空、雪、灯光变化。记录中加入参考，参考以 1024×1024 读取（与图像尺寸不同，因此不是潜在而是从像素读取）。
- 生成后的 GPU 分配两次都是 0.005 GiB（预读设为 1 层前残留 0.6〜0.8 GiB）。

**人物特写**（引擎单体、2048×2048、从文本。图像在 `misc/image-phase6/skin/`）

- 年迈渔夫的脸（seed 21、文本、去噪、解码合计 141 秒）和带雀斑的女性的脸（seed 22、同 144 秒）。两者都无破绽地生成。
- 1:1 看时，毛孔、皱纹、斑点、胡茬、睫毛、雀斑都一一描绘。分块边界未发现台阶（按列、行的相邻像素差，最大也在中位 5σ 以内。位置也不是分块边界）。
- 1:1 下，皮肤有稍像蜡的光泽和轮廓强调。是模型的画法、int8 权重还是此引擎造成的尚未区分（与上游初始噪声不同，因此无法在同图画上比较）。
- 对指示的忠实度：女性写了“30 多岁”，但看起来更年长。渔夫的脸近到超出画面。

**未确认的内容**：连续制作多张 2048×2048、给 2048×2048 输出加 2 张以上参考、在小于 24 GB 的 Mac 上实际运行（估算中文本阶段的 4.8〜5.8 GiB 最大，因此 16 GB 按计算可以容纳）。

## 附录 H. 阶段 7 的结果（速度）

### H.1 明细（M5 24 GB、1024×1024、从文本、变更前）

- 整体 60 秒中，去噪 49 秒。权重读取为 108 GiB 用 21 秒（5.1 GiB/s），与计算重叠，等待只有 0.01 秒。读取不是瓶颈。
- 相同条件下改为 256×256，去噪也要 24 秒。与图像大小（token 数）无关的固定成本每步约 4 秒。
- 固定成本的真身是把 ComfyUI 的 int8 + ConvRot 权重按块、按步恢复为 BF16 的处理（`h3_gpu_comfy_int8_expand`）。把每块 341 MB 的 int8 写成 682 MB 的 BF16 后再做 BF16 计算，6 步共 300 次，合计使用约 17 秒 GPU 时间（用计量用临时代码在展开后立即等待 GPU 测得）。

### H.2 变更的内容

加入了与上游（h3-image-mlx）一样不恢复 int8 权重而直接计算的路径。

- ConvRot 的旋转（叠加每次 4 列的 Hadamard 变换）是自身的逆，也等于转置。因此“旋转后的权重 × 旋转后的输入 ＝ 原权重 × 原输入”。代替恢复权重，把各线性层的输入同样旋转（`h3_gpu_hadamard_rows_bf16`，输入每步数 MB）。
- 量化旋转后的输入，用视频常驻模式使用的 M5 int8 内核（QKV、注意力输出、MLP 的 FC1、FC2）计算。把检查点的 int8 值直接读入为视频制作的 int8 替换槽（注意力缓存的槽）。每行 scale 常驻。QKV 在读取时从 ComfyUI 的 `[全部 Q; 全部 K; 全部 V]` 重排为每个头的 `[q; k; v]`。
- 读取把 1 个块分给 10 个线程同时读（4 个线程时 3.9 GiB/s，出现 8.6 秒等待。10 个线程 5.4 GiB/s，等待 1.3 秒）。
- 条件：图像模型、指定 SSD 流式、ComfyUI 的 int8 检查点、有 M5 的 int8 内核、无 LoRA。缺任何一个则保持传统路径。`H3_IMAGE_INT8_DIRECT=0` 可回到传统路径。
- 不改变视频路径。int8 的 MLP 函数保留不旋转调用的传统入口，共用内部实现。

### H.3 正确性

- `tests/test_quant.c`：旋转后的输入与 CPU 参照实现（`h3_convrot_rotate`）一致（BF16 舍入范围、3.8e-3），int8 值 × 旋转输入与恢复权重 × 原输入一致（相对 1.7e-4）。加入 `make test`。
- 与基准（上游）的逐步比较（`h3_image_dit_check … forced`），速度的相对 L2：

| | 变更前（恢复为 BF16） | 变更后（保持 int8） |
| - | - | - |
| 从文本（茶壶、1024×1024） | 1.0〜4.5% | 1.2〜6.4% |
| 编辑、参考 1 张 | 1.3〜2.3%（附录 F.3） | 1.4〜2.6% |

  只有第 2 步差异稍大（4.5% → 6.4%，cos 0.998）。上游自身也把激活量化为 int8 计算（W8A8），其他步与变更前相同范围。
- 相同 seed 的图像在构图、颜色、质感上都接近到与变更前难以区分的程度（杯子把手的方向等细节不同）。
- 视频回归：用相同 seed 重新制作阶段 1 确认中生成的视频（GGUF、SSD 流式、1 秒、4 步、带第一张图像），潜在文件（`.h3lt`）字节一致。

### H.4 时间与内存（M5 24 GB、引擎单体、预读 1 层）

| 请求 | 变更前 整体（去噪） | 变更后 整体（去噪） | 最大内存 前 → 后 |
| - | - | - | - |
| 从文本 1024×1024 | 60.3 s（49.4 s） | 35.1 s（22.4 s） | 5.11 → 4.34 GB |
| 编辑、参考 1 张、1024×1024 | 122.2 s（97.0 s） | 81.3 s（56.5 s） | 5.69 → 5.70 GB |
| 从文本 2048×2048 | 151.7 s（131.5 s） | 99.2 s（78.1 s） | 5.15 → 4.59 GB |
| 编辑、2048×2048（参考以 1024 读取） | 247.0 s（212.9 s） | 159.0 s（125.3 s） | 5.69 → 5.69 GB |
| 编辑、参考 3 张、1024×1024 | 400.9 s（319.7 s） | 278.6 s（197.4 s） | 6.50 → 6.47 GB |

- 参考 3 张的 seed 不同（前 5、后 6），但 token 数相同。
- 1024×1024 的去噪变为 22.4 秒。变更前与在同一机器上运行的上游 DiT（无预读、50.5 秒、附录 C.3）程度相同。与上游 README 的 23.6 秒（M5 Pro、带预读和异步执行）并列的水平，但包含什么时间未确认。现在 GPU 计算（19 秒）是瓶颈，读取等待 1.3 秒。
- 编辑中 token 数增加，计算成为瓶颈，缩短只停留在 3〜4 成。
- 事前判断的估算（附录 G）未变。实测全部在估算之内。

### H.5 应用中的确认

- 经 API，从文本 1024×1024 为 32.5 秒，该图像的编辑（参考来自保存的潜在）为 72.4 秒。确认日志中出现新路径（`int8 blocks streamed as stored`）、生成后 GPU 分配回到 0.009 GiB。
- 把进度分配调整为新的时间（去噪开始为 29%，编辑为 28%）。
- **发现并修正的缺陷**：视频留在预览中时生成图像，会显示该视频而不是图像进度，视频导出按钮也可按。改为生成图像期间先显示进度（`PreviewPane.swift`）。

### H.6 未确认的内容

- 在 M5 以外（没有 int8 内核的 GPU）切换到传统路径的实际运行。条件判定只在代码中确认。
- 连续制作 2 张以上时的时间（第 2 张以后也做相同读取。24 GB 上没有让权重常驻的余地）。
- 官方 BF16 分发下的速度（该路径只针对 ComfyUI 的 int8 版）。
- 视频回归只有 1 个。int8 的 MLP 以外的 GPU 函数未变。

## 附录 I. 阶段 8 的结果（P-H3-Image）

### I.1 分发包的内容（2026-11-15、取回头和部分张量比较）

对象：`PrunaAI/P-H3-Image-Comfy`（`44a0fb73`）和 diffusers 版 `PrunaAI/P-H3-Image`（`7f98acef`）。比较工具为 `tools/image_phase8/fetch_tensor.py`（用范围指定逐个获取张量）。

- **DiT 就是“视频 FL2VA ＋ 附带 LoRA（强度 1.0）”。** 与 `Comfy-Org/MiniMax-H3` 的 `minimax_h3_fl2va_bf16` 比较，norm、patch 投影、`condition_proj`、最终层（`video_out` 为单头 [96,5376]、`audio_out` 也是）字节一致。块的线性层差 0.1〜0.2%，该差与加上 `B·A·(alpha/rank)`（alpha 128、rank 128，倍率 1.0）并舍入到 bf16 的值在全部要素 1 个刻度以内一致（最小二乘倍率 0.9996、1.0000）。LoRA 触碰的只有 50 个块和 token refiner 2 层的 4 个线性层。AdaLN 为曲线形式，表为 [4097,16]（FL2VA 的 pruned 版为 [1025,8]）。
- **文本编码器是重新训练的 Qwen3-VL-4B。** 与市售的 `Qwen/Qwen3-VL-4B-Instruct` 比较，语言层和视觉部都差 1.7〜3.6%（只有最终 norm 一致）。同一文件中有 `text_connector.*`（F32）。
- **VAE：编码器与视频 VAE 相同，解码器是把视频解码器重做为 1 帧输出的。** 名称集合与视频 VAE 相同（只缺 `mask_token`）。编码器在 fp16 舍入范围内一致。解码器形状相同（36 层、32 头 × 64、RoPE 0.75），权重差约 8%，`proj_out` 为 [768,2048]（视频为 [3072,2048]）。
- **许可证**：`LICENSE` 与视频的 MiniMax H3 Community License Agreement 字节一致。Qwen3-VL-4B 来源的部分为 Apache-2.0（`NOTICE`）。
- **最大 token 长**：diffusers 和 ComfyUI 都不截断提示词。引擎按图像共通的 4096 token 截断（只有超过它的提示词与上游不同）。
- **提示词上采样器**（Qwen3.5-9B、默认启用）不处理。它是把短请求改写为长提示词的生成用 LLM，具有引擎没有的结构（Qwen3.5）。在指南中写了提示词的写法。

### I.2 上游的处理（阅读 diffusers `43e30028` 和 ComfyUI `157db2e`）

- **文本**：直接对提示词分词（无特殊 token）。把 `hidden_states[13,19,25,31,36]`（13〜31 是该层的输入，36 是最终 norm 之后）按 token 连接（12800），`(x − input_mean)/input_std`、`proj`（F32 [5120,12800]、无 bias）、`× output_std + output_mean`，把开头行替换为 `sink_embedding`。标签全部为文本（1）。
- **DiT**：保持视频模型，`[text | 音频 | 图像]`。图像为 1 个潜在帧，音频为 2 个潜在 × 2 通道（32 维）。位置为文本 0..N−1，音频和图像的时刻从 N 开始（音频为 N, N+1，通道 0 和 1 在图像 w 网格的两端；图像为 N）。编辑时参考取 N, N+1, …，生成侧在其后。音频也直接使用与图像相同的 8 步 σ 序列（无 shift）。参考的时刻为 max(t, 0.999)。
- **采样**：8 步，σ = 1.0, 0.984753, 0.967905, 0.951688, 0.925372, 0.881923, 0.810083, 0.528718, 0。无 CFG。音频丢弃。
- **VAE 解码器**：与视频解码器相同的块。RoPE 为 (t, h, w) 3 轴，t 对所有 token 为 `2·(0.5/7) − 1`（视频 7 帧中最初的位置）。输出为 1 帧 3×16×16。分块 256 px、重叠 64 px 以上（与图像 VAE 相同规则）。
- **编辑**（未实现）：对每个参考 `"<Picture i>: "`（带尖括号）和视觉 token，在提示词前加 `"Edit <Picture 1>. "`（已经这样开头的保持原样）。视觉约 1 MP，VAE 的参考 1〜8 MP，编辑画面让 Picture 1 为 4 MP 以上。

### I.3 实现的内容

- `src/model/h3_text_encoder.c`：语言模型的尺寸（层数、宽度、中间层、头数）改为从权重形状读取。同一文件夹中有 `text_connector.proj.weight` 时作为 P-H3-Image 运行全部 36 层和最终 norm，取出上述 5 处，并用 CPU（Accelerate 的 sgemm）计算连接器。32B 路径仍为 50 层。
- `src/model/h3_image_vae.c`：`post_quant_conv` 为 3D（5 维）时作为 P-H3-Image 的解码器，把 RoPE 改为 3 轴（t 固定）。块的线性层在 M5 上与视频 VAE 一样用 int8（`H3_VAE_INT8=0` 为 F32）。H3 Image 的解码器保持 F32。
- `src/core/h3_image.c`：DiT 有音频分支、文本编码器有连接器时作为 P-H3-Image，处理音频 2 个潜在的排列、8 步 σ 序列，并用视频用的 `h3_dit_forward` 同时推进图像和音频。编辑为 I.7。添加了 `h3_image_get_info`（模型名、步数、是否可编辑、参考上限）。
- `src/model/h3_dit_setup.c`：把 1 个潜在帧的视频检查点也作为静态图像处理，最终层设为 F32，使用阶段 7 的保持 int8 计算的路径（视频潜在帧为 2 以上，因此不变）。
- 应用：图像模型的导入改为按“模型描述”切换，并加入 P-H3-Image 的导入（3 个文件约 36 GB、`vae/config.json`、`tokenizer.json`、`LICENSE`、`LICENSE-APACHE`、`NOTICE`、SHA-256 核对和记录）。可从模型管理和面板菜单选择。对不能编辑的模型禁用参考图像的添加和“编辑此图像”，并在 API 也拒绝（最初用于 P-H3-Image，I.7 支持编辑后，现在两个模型都能编辑）。图像尺寸中加入“特大”（约 8MP：2912×2912、3808×2176）。PNG 的 AI 生成标示和记录中加入使用的模型名（P-H3-Image）。
- 指南（日英）、`THIRD_PARTY_NOTICES.md`、翻译（1327 键，缺失 0）。

### I.4 正确性

- **文本**：比较 `tools/image_phase8/ref_text.py`（以 bf16 运行 transformers 的 Qwen3VL，连接器与 diffusers 相同公式）和引擎的输出。token 序列一致。逐 token 的相对差中位 0.60%（茶壶、31 token）和 0.64%（陶艺家、39 token），最大 0.9% 和 1.7%，cos 最小 0.99996 和 0.99987。bf16 舍入的大小。
- **VAE 解码器**：与 `tools/image_phase8/ref_vae.py`（把 diffusers 的解码器用 PyTorch 重写、F32）在 768×768（16 个分块）比较。引擎 F32 为 PSNR 51.8 dB，int8 为 48.4 dB（引擎侧为舍入到 8 位的 PPM）。差超过 0.02 的像素为 0.4%，只在纵横分块重叠相交的角（引擎与接合后的行混合，diffusers 与接合前的分块混合。与 H3 Image 相同的接合方式，因此未改）。
- **排列**：在 `tests/test_image_reference.c` 中加入与按 diffusers 公式计算的位置（文本 7、参考 1 张、音频 2、图像 6×8）的一致检查（`make test`）。
- **DiT**：没有能在 Mac 上运行的上游实现，因此未做逐步比较。DiT 本身与视频 FL2VA 相同权重、相同代码，改变的只有排列（上述测试）和 1 帧的处理。比较了保持 int8 的路径和恢复 BF16 的路径在相同 seed 下的图像，PSNR 28.8 dB（构图相同、细节不同）。任何尺寸都能生成文字（“OPEN”）和人物皮肤细节无破绽的图像。
- **回归**：H3 Image 的文本嵌入（32B）和 VAE 解码输出与变更前字节一致。未运行视频生成（DiT 的变更只在潜在帧为 1 时，文本编码器 32B 的路径已确认字节一致）。

### I.5 时间与内存（M5 24 GB、引擎单体、从文本）

| 大小 | 整体 | 文本 | 去噪 | VAE | 最大内存 |
| - | - | - | - | - | - |
| 1024×1024 | 35.1 s | 1.5 s | 26.7 s | 6.2 s | 5.05 GB |
| 2048×2048 | 109.0 s | 1.5 s | 89.0 s | 18.2 s | 5.02 GB |
| 2912×2912（8MP） | 235.0 s | 1.4 s | 203.3 s | 30.0 s | 5.09 GB |
| 2496×3360（8MP、人物） | 237.6 s | 1.8 s | 204.3 s | 31.2 s | 5.10 GB |

- 文本编码器为 4B，因此 1.5 秒（H3 Image 的 32B 在短提示词时约 8 秒）。VAE 解码比 H3 Image（1024×1024 为 2.9 秒）更重（6.2 秒，2.4B 的权重以 int8 使用）。
- 1024×1024 的整体与 H3 Image 几乎相同（步数为 8 对 6，但文本更快）。
- 恢复 BF16 的传统路径中，1024×1024 的去噪为 62.0 秒（保持 int8 的 2.3 倍）。
- 事前判断的文本编码器估算仍为 32B（8.5 GiB），对 4B 过多但偏安全。DiT 的估算加入了音频的 4 行。

### I.6 应用中的确认（隔离环境、API）

- 复制已获取的文件放置，走通导入流程（与发布源列表核对、小文件获取、36 GB 的 SHA-256 核对、记录、登记到列表）。在没有视频模型的环境中也能运行。
- 1024×1024 为 34.5 秒，“特大”（2912×2912）为 245 秒。记录中有模型名、发布源、版本、8 步的 σ 序列，PNG 的 `AISystemUsed` 和说明变为 P-H3-Image。
- 在支持编辑之前的版本，确认了带参考图像的生成和 API 的 `use-image as edit / edit_reference` 会被拒绝。支持编辑后的应用确认在 I.7。

### I.7 编辑（参考图像、按用户指示在同一阶段追加）

- **视觉部**：`src/model/h3_vision_encoder.c` 的尺寸改为从权重读取（4B 为 24 个块、1024 宽、头 64 维、输出 2560。DeepStack 的块按公开配置 32B 为 [8,16,24]、4B 为 [5,11,17]）。输出宽度放在 `h3_vision_output.width`，与语言模型的宽度不同则拒绝。32B 的编辑嵌入与变更前字节一致。
- **排列**：标签为 `<Picture n>: `（H3 Image 为 `Picture n: `）。指示不以 `Edit <Picture 1>.` 或 `subject_definitions:` 开头时，在前面加 `Edit <Picture 1>. `（与 diffusers 相同）。
- **大小**（`h3_image_reference_canvas_ph3`、在 `make test` 确认）：VAE 用原始大小，面积在 1〜8MP 之外时缩小、放大到接近的端。视觉部约 100 万像素（在 20% 以内则用原始大小）。两者都保持纵横比并为 32 的倍数。最多 8 张。参考的潜在使用编码器平均，并加 0.1% 的噪声（与 H3 Image 相同。diffusers 从 seed 42 的 posterior 采样并舍入到 fp16）。
- **正确性**：以 1024×1024 的参考 1 张和指示，token 序列（1062）一致。逐行相对差为视觉部的行中位 0.79%（最大 5.6%）、提示词的行中位 0.61%（`ref_text.py --image`、transformers 的 Qwen3VL 和处理器）。
- **端到端执行**（M5 24 GB）：

| 编辑 | 整体 | 文本 | 参考 | 去噪 | 最大内存 |
| - | - | - | - | - | - |
| 参考 1 张（1024²）→ 1024² | 137.3 s | 4.1 s | 12.5 s | 110.5 s | 4.53 GB |
| 参考 2 张（1024² ×2）→ 1024² | 250.0 s | 10.9 s | 24.9 s | 204.0 s | 4.72 GB |
| 应用：参考 1 张（保存的潜在）→ 2048² | 294.2 s | | | | |

  任何一个都只有指示的部分变化，写明保留的内容（茶壶、牌子、背景、人物、工房）原样保留。把第 2 张参考的器皿放到第 1 张图像中的指示也通过了。
- **应用**：参考上限从模型获取（P-H3-Image 为 8 张）。加入第一个参考时的尺寸，P-H3-Image 对齐到 4〜8MP（1024² 的参考则为 2048²）。保存潜在的再利用按 P-H3-Image 的尺寸规则判断，在上面的 2048² 编辑中被使用。

### I.8 留下的内容、未确认的内容

- **提示词上采样器**：不支持（I.1）。
- **只用 LoRA 的路径**：把手头的视频 FL2VA 加上附带 LoRA（2 GB），就不需要取 21 GB 的 DiT。引擎能给视频 DiT 加 LoRA，但图像路径没有使用。
- int8 版的文本编码器（5.1 GB）和 VAE（3.1 GB）：尚未确认能否读取，因此导入使用 bf16 版（合计多约 6.5 GB）。
- 画面操作（导入 sheet 的按钮、菜单、编辑栏）未确认。
- 8MP 的参考或 8MP 画面的编辑（token 数超过 1 万，耗时较长。事前判断会用估算拒绝）、3 张以上参考。没有视频模型的环境中，启动时会显示视频模型的引导（以往的动作）。
- 连续制作 2 张以上时的时间、M5 以外的 Mac。

## 附录 J. 阶段 9 的结果（以更小的形式导入 P-H3-Image）

### J.1 int8 版文本编码器和 VAE（2026-11-15）

- **读取**：VAE，以及文本编码器的第一层、嵌入、视觉部，权重存储能恢复 ComfyUI 的 int8 读取。只有文本编码器层的预读（`read_weight_bf16`）拒绝 int8，因此加入在 CPU 上恢复 BF16 的 `h3_weight_comfy_int8_read_bf16` 并使用。
- **文本**：与 PyTorch 基准（bf16 权重）的逐行相对差为从文本中位 1.05%（bf16 版 0.60%）、编辑 1.14%（同 0.79%）。cos 最小 0.99989 和 0.99831。
- **VAE**：与基准的 PSNR 为 48.4 dB，与把 bf16 版的权重改为 int8 时相同（两者在 M5 上都以 int8 计算）。
- **图像**：相同 seed 下，与 bf16 一套在构图、质感上都难以区分（茶壶在背景花的有无等细节上不同。PSNR 23.5 dB）。人物皮肤细节也同等。
- **时间与内存**（1024×1024、从文本）：整体 37.6 秒（bf16 一套 34.6 秒。在 CPU 恢复 int8 的部分使 VAE 阶段长 2.4 秒），最大内存 6.19 GB（同 5.06 GB）。把恢复 int8 时的临时缓冲从 malloc 改为 mmap，从 9.0 GB 降下（malloc 一直持有释放的大块）。仍然多约 1 GB 的原因未查明。
- 导入量从 35.9 GB 变为 29.5 GB。应用的“P-H3-Image”使用这一套。

### J.2 视频模型＋LoRA

- 图像模型的文件夹中有 `lora/` 时，把其中的 1 个 .safetensors 以强度 1.0 作用于 DiT（`h3_image.c`）。引擎的 LoRA 读取已支持 ComfyUI 形式（alpha、token refiner、QKV 排列）。DiT 与视频路径一样从 SSD 读取，不使用保持 int8 的路径（阶段 7）。
- **确认**（用户的视频模型、FL2VA 的 Q4_K GGUF、10.6 GiB、AdaLN 为曲线形式 [1025,8]）：
  - 加上 LoRA 后，得到与 P-H3-Image 本体相同构图、皱纹、皮肤质感的人物。去掉后，相同 seed 也会变成皮肤光滑的另一种画风（FL2VA 本身）。
  - 从文本 1024×1024：73.4 秒（去噪 64.1 秒。无 LoRA 的 FL2VA 为 46.8 秒，本体的 int8 为 27 秒），最大内存 5.96 GB。
  - 参考 1 张的编辑、1024×1024：143.2 秒（本体 137.3 秒），最大内存 6.13 GB。把杯子换成鸟的编辑与本体几乎相同的结果。
- **应用**：作为“P-H3-Image LoRA”（文件夹 `P-H3-Image-LoRA`），获取 LoRA、int8 的文本编码器和 VAE（约 10.2 GB），并复制已导入视频模型的 `FL2VA/transformer`（已确认同一卷上为克隆，可用容量不变）。没有视频模型时，在获取前说明理由并停止。记录（`H3IMAGE_PROVENANCE.json`）中写复制来源。
- 在隔离环境中，经 API 确认了 2 种导入（核对、登记）和各自的生成（本体 36.7 秒、LoRA 73.9 秒）。PNG 的 AI 生成标示两者都是 P-H3-Image。

### J.3 未确认的内容

- 视频模型为 FL2VA 以外（HyperFlow 等）时 LoRA 的导入。HyperFlow 不接受 LoRA，生成时应被拒绝，但导入阶段不会停止。
- 视频模型为 bf16 或 int8 的 FL2VA 时的速度与画质（只确认了 Q4_K 的 GGUF）。
- int8 版读取时最大内存多约 1 GB 的原因。
- 画面操作（导入 sheet 的切换、菜单）。
