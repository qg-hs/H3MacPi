# H3 Prompt Studio（暂定名）—— 独立应用方案：提示词增强与片段编排

[English](PROMPT_PLAN.md) | 简体中文 | [繁體中文](PROMPT_PLAN.zh-HK.md)

创建于 2026-11-20，修订于 2026-11-21、2026-11-25（改为独立应用；基线为 H3MacPi v0.12.2 标签，分支 prompt-p0）、2026-11-26（计划使用与应用的轻量编码器相同的 Qwen3.5-9B；本地 LLM 既不使用 llama.cpp 也不使用 MLX，而是运行在与应用引擎相同的自研实现上。§9.1、§9.5）、2026-11-30（基线为 H3MacPi v0.13.1 标签；本地 LLM 的首个评估候选为 Qwen3-VL-4B，由 v0.13.1 轻量编码器安装，最轻候选为 2B，自研生成验证 L0–L2 提前到 H0 之后立即进行。写文本的 LLM 与 H3 生成所用的文本编码器分别选择。§2.7、§9.6、§11）。本方案针对一项功能：把简短请求改写为 H3 学过的格式的提示词，以及从故事组装片段的功能。**它不内置于 H3MacPi 主体，而是一个独立的 macOS 辅助应用。** 辅助应用请求 H3MacPi 的本地 API 生成。第一版不改变应用的推理引擎、项目格式或生成界面。

本版本按用户提供的《H3 Prompt Studio（暂定名）实现方案》（2026-11-25）重写。该方案中关于 API 的说明已对照 v0.12.2 标签的源码核对（§2.4）。与先前方针（2026-11-21 关于在引擎内运行 32B 全部层的方案）的差异见附录 D；更早的变更见附录 B 和 C。

2026-11-30 的修订遵循用户提供的《H3 Prompt Studio（暂定名）实现方案 —— PK 兼容修订版》（基线 v0.13.1）。该方案中关于 v0.13.1 的说明已对照标签源码和本地模型文件核对（§2.4、§2.7）。变更清单见附录 E。

- 官方视频规范：https://huggingface.co/MiniMaxAI/MiniMax-H3（`docs/VIDEO_PROMPT_WRITING_GUIDE_base_en.md`、`docs/VIDEO_PROMPT_WRITING_GUIDE_ref_en.md`）
- 内容相同的 LLM 技能：https://github.com/MiniMax-AI/MiniMax-H3/tree/main/skills/h3-prompt-writing
- 官方图像 PE：https://huggingface.co/MiniMaxAI/MiniMax-H3-Image-PE
- H3MacPi v0.13.1：https://github.com/qg-hs/H3MacPi/tree/v0.13.1（API 为 `docs/API.md`。轻量编码器方案为 `plans/QWEN35_ENCODER_PLAN.md`）
- Qwen3-VL 映射键：https://huggingface.co/kamahara/Qwen3-VL-PK-MiniMax-H3

## 1. 目的与方针

### 1.1 目的

- 把简短的中文请求改写为 H3 能读的格式的提示词。视频使用 Context-IR 格式（§2.1）；图像使用详细描述（§2.2）。
- 从简短故事出发，制作包含角色、场景、视觉风格、音频方针和逐片段指令的制作计划，然后编辑并交给 H3MacPi 生成。
- 比较和评估增强后的候选，并保存为可复现条件的形式。
- H3MacPi 把提示词原样传给模型（§2.4）。按官方格式手写的提示词已经能得到相同结果。**本功能的价值在于省去按格式书写的功夫。** 在 Phase 0 中，扩展后的英文 Context-IR 生成的视频比简短中文原文更接近请求（§2.6）。不过，语言、格式、细节三者中哪一项起作用，尚未分离。

### 1.2 设计决策

1. H3MacPi 主体继续负责图像/视频生成、生成模型、LoRA、RefMod，以及输出和 latent 文件的管理。
2. 辅助应用负责提示词增强、制作计划、素材映射、生成条件准备、通过 API 的生成请求，以及比较评估。
3. 第一版与 H3 的集成只建立在 v0.13.1 现有 API 上。应用的推理引擎、项目文件格式和生成界面不变。生成文本的 LLM 作为**独立工作进程**加入，由与应用引擎共享的 C 和 Metal 代码构建（§9.6），H3 生成路径由回归测试保护。
4. 制作计划使用辅助应用自己的保存格式。不直接改写 H3MacPi 的 `project.json`、记录和 latent 文件。
5. 锁定用户采用的提示词；不要在发送前用 LLM 重新扩展。生成始终从明确的用户操作开始。
6. LLM 端点可替换。开发期间使用现有外部 LLM 环境；发布版以不需要 Python 的本地推理为目标。本地 LLM **只读取并共享**应用的轻量编码器放置的 Qwen 权重，不做修改，也不把 H3 映射键（矩阵）或 LoRA 用于文本生成（§9.6）。自研生成的验证不等到 H6，而是在 H0 之后立即开始（§11 的 L0–L2）。
7. 在同一台 Mac 上，内存和 GPU 由两个应用共享。**不要以为改成独立应用就解决了内存问题**（§9.2）。
8. 名称暂定为 H3 Prompt Studio。应用名称、发布仓库、标准 LLM 和默认级别将在评估后决定。
9. **写文本的 LLM 与 H3 生成所用的文本编码器分别选择**（2026-11-30）。例如，4B LLM 可以编排片段，而对接的生成可以使用标准（32B）编码器。v0.13.1 的轻量编码器不能用于续写、链式生成、自定义片段或音频指定（§2.7）。

### 1.3 范围

| 功能 | 输入 | 输出 |
|---|---|---|
| 图像增强 | 短文本、参考图像、编辑指令 | 图像生成/编辑提示词、宽高比建议 |
| 视频增强 | 短文本、首/尾图像、参考素材、现有视频 | 包含运动、时间流程、镜头和音频的视频提示词 |
| 片段组装 | 故事、目标长度、共享设置、素材 | 可编辑的片段结构及每个片段的生成条件 |
| 生成请求 | 采用的提示词和生成条件 | 发往 H3MacPi 的请求、进度、结果映射 |
| 评估与历史 | 多个增强候选、比较条件 | 评估记录、结果列表、可复现的实验条件 |

第一版不包含的内容见 §14。

## 2. 已确认事实

### 2.1 视频：H3-Context-IR 与官方指南（MiniMaxAI/MiniMax-H3 `1cc7549f`，2026-11-20 获取）

- H3 系统由三部分组成：Context-IR（输入解释与改写）、H3-Base（768p 生成）和 Regenerate-2K。Context-IR 是使用多个托管模型的处理，**未公开**。取而代之的是 API 和指南，建议按指南构建自己的预处理。
- 指南有两份。`base_en`（15,773 字节，sha256 `2cfebc09…`）覆盖 T2VA / I2VA / FL2VA / L2VA，`ref_en`（23,553 字节，sha256 `1e574f35…`）覆盖 Ref2VA。GitHub 技能中的 `references/base-en.txt` 和 `ref-en.txt`（提交 `a107547f`）大小相同。
- **基本模式形状**：第一行是图像对齐指令（T2VA 没有），一个空行，然后是三个字段。

  ```text
  integrated_multimodal_description: [Shot 1] ...

  overall_soundscape: ...

  non_diegetic_music: ...
  ```

- **对齐指令是固定文本**（`N` 是最后一个镜头编号，`S.SS` 是保留两位小数的视频长度）：
  - I2VA：`For the target video, at 0.00 seconds into the target video, <Picture 1> (from [Shot 1]) is fully referenced.`
  - FL2VA：`How the reference pictures align with the target video — Picture 1 (from Shot 1) aligns with the 0.00-second mark of the target video; Picture 2 (from Shot N) aligns with the S.SS-second mark of the target video.`
  - L2VA：`How the reference pictures align with the target video — <Picture 1> (from [Shot N]) aligns with the S.SS-second mark of the target video.`
- **正文规则**（摘录）：
  - `[Shot 1]` 开头写风格和第一个构图（`Live-action, cinematic, a medium-wide shot frames...`）。
  - 第二个及之后的镜头以切点时间开头：`[Shot 2] At 00:03.500, the camera cuts to...`。时间单调递增，且不超过视频长度。
  - 镜头写"运动类型 + 幅度 + 速度"，放在句子中（`The camera pushes in with small amplitude at slow speed toward...`）。类型有 Zoom / Push / Pan / Truck / Tilt / Pedestal / Arc / Tracking / Static / Shake / POV / Roll。
  - 说话人为 `(S1)`、`(S2)`。对白放在 `<d>[English] ...</d>` 中，**逐字**（不翻译、不改写）。旁白为 `says in an off-screen voiceover`。跨切点的对白用 `<scenetrans>`；末尾被截断的对白用 `<cutoff>`。
  - 画面上可见的文字逐字放在英文双引号内。
  - `overall_soundscape` 为 1–4 句，`non_diegetic_music` 为 1–3 句。没有则写 `N/A`。
  - FL2VA 基本上是一个镜头。
  - 描述用英文。只有对白、歌词和画面文字保留原语言。
- **Ref2VA 形状**有六个字段：`subject_definitions`、`summary`、`retention_analysis`、`detailed_description`、`overall_soundscape`、`non_diegetic_music`。标签为 `<Subject N>`、`<Picture N>`、`<Video N>`、`<Audio N>`。`summary` 以任务类型开头，例如 `[reference generation]` 或 `[video continuation + keyframe completion]`。
- 输出长度为 4–15 秒。对白支持包括中文在内的 11 种语言。
- **提示词中写的时间是编排指令，不是严格控制 H3 的信号。** 在 Phase 0 中，Creative 的切点会偏离所写时间（附录 A.4），但不保证准确。

### 2.2 图像：官方 PE（MiniMaxAI/MiniMax-H3-Image-PE `35603d4b`）

- T2I PE 是 Qwen3.8-27B 的微调（结构 `qwen3_5`，FP4，约 19 GiB GPU 内存）。第一版不捆绑。它作为质量基线候选从外部端点使用（§9.1）。
- 发行包包含 `prompt/t2i/system_prompt.txt`、`prompt/t2i/task_prompt.txt`、`prompt/t2i/request_params.json`、`prompt/edit/task_prompt.txt` 和 `prompt/manifest.json`（各文件的 sha256）。
- T2I 输出有两项：`expanded_caption` 和 `aspect_ratio`（1:1、5:4、4:3、3:2、16:9、21:9、4:5、3:4、2:3、9:16 之一）。用户已决定比例时，不使用返回的比例。
- 编辑 PE 以**仅提示词**形式发布，并说明"可与任何能读图像的模型一起使用"（开发中）。输出为 `expanded_caption` 和 `target_aspect_ratio`。
- 采用时将重新核对确切版本、输出规范、使用条款和再分发条款。

### 2.3 许可证

- Qwen3-VL-32B-Instruct、Qwen3-VL-8B-Instruct 及其 GGUF（官方 Qwen）为 Apache-2.0。
- MiniMax-H3-Image 社区许可证（2026-11-10）在 Materials 中包含"提示词增强模型"和 Documentation。分发需要协议副本和 NOTICE，且欧盟、英国、韩国和美国不在授权区域内。
- 视频指南位于 MiniMaxAI/MiniMax-H3 仓库（MiniMax H3 社区许可证）。应用是否可以获取并保存指南文本，**尚未通过阅读确认**（§13）。
- GitHub 的 MiniMax-AI/MiniMax-H3 没有 GitHub 能识别的许可证文件。

### 2.4 H3MacPi 的 API 与生成侧（2026-11-25 用 v0.12.2 核对，2026-11-30 用 v0.13.1 复核。行号为 v0.13.1）

- 从 v0.11.0 到 v0.12.2 有 29 个提交，从 v0.12.2 到 v0.13.1 有 73 个提交。截至 2026-11-30，main（`22d7642`）比 v0.13.1 标签（`e5d7f5a`）早一个提交，差异仅为版本号提交（`Info.plist`）。本节各项在 v0.13.1 中未变。v0.13.1 新增的轻量文本编码器见 §2.7。
- **提示词直接透传。** 视频被 tokenize 后原样传给文本编码器。既不添加对齐指令，也不添加字段名。只有图像编辑时，对不以 `Edit <Picture 1>.` 或 `subject_definitions:` 开头的指令，前面加上 `Edit <Picture 1>. `（`src/core/h3_image.c:371`）。
- **API**（`GenerationViewModel+API.swift`、`docs/API.md`）：
  - 端口默认为 8420。可用环境变量 `H3_API_PORT` 修改（以便在已安装版本旁边运行另一个测试构建。`GenerationViewModel+API.swift:19`）。
  - 有 `POST /api/window/show`（详细设置、模型管理及其分区，从 v0.13.1 起还有轻量编码器设置 `text_encoder_setup` 和为选中轻量编码器的模型下载 `model_download`，以及关闭面板。`GenerationViewModel+API.swift:53`）、`GET /api/preview`、`GET /api/models/detail`、`POST /api/models/select`。
  - **没有 job ID，也没有请求方 ID。** 结果只能从"当前结果"（`/api/result/video`）和项目中的视频列表判断。
  - **`POST /api/generate` 可能在验证途中改变表单，然后返回 `400`**（它在步数等检查前设置 `generationKind = .video`。`GenerationViewModel+API.swift:1402`）。即使被拒绝，表单也不一定保持原样。
  - 省略 `loras` 会让该任务不带 LoRA 运行。写入 LoRA 强度等会作为设置保存在应用侧。
- **步数**：普通模型为 2–40（`stepsRange`，`GenerationViewModel.swift:9`。v0.11.0 为 3–40）。HyperFlow H3 Flash 只允许 4、6、8，并拒绝 LoRA、`quality` 以外的速度、1 以外的 `reuse`、50 以外的 `dit_layers`、`renoise` 等。pi-H3 根据适配器为 2 或 4（`PiH3Rules.steps`，`PiH3Rules.swift:8`），不匹配则返回 `409`。
- **自定义片段**（`CustomClips.swift`。与 v0.11.0 相同。不能与轻量编码器一起使用。§2.7）：
  - 每个片段为 3 到 15 秒的整数。图像为 `same` / `references` / `frames`，音频为 `carry_on` / `file` / `none`。
  - 第二个及之后的片段继承前一片段最后 22 帧（约 0.9 秒，`continuationFrames`，`Continuation.swift:34`）。**只有带自己首图的片段（`images` 为 `frames` 且存在 `first_frame_path`）才作为切点连接**（`startsFresh`）。只设置 `references` 仍为续写。
  - 音频 `none` 表示"不口型同步；片段产生自己的声音"，不是静音（`CustomClips.swift:28`）。
  - 帧数把 24 fps 时长向上取整为 `5 + 17k`（`h3AlignedFrameCount`，`H3Engine.swift:341`）。
  - 片段提示词由 `chainClipPrompt`（`ChainGeneration.swift:66`）按"共享 + `\n\n` + 片段"连接。共享为空则只有片段；片段为空则只有共享。
  - `POST /api/project/join` 连接续写链；它不连接任意视频序列。
- **分镜文件**（`StoryboardFile`、`ClipPrompts.swift:14`，版本 2）：共享 `prompt` 和 `clips`。自定义片段编辑界面可以加载和导出，且据说"手写或用任何工具写"都可以。未知键被忽略。**如果辅助应用按此格式导出，就可以不新增 API 而送入应用的表单**（不会开始生成）。
- 续写生成是 latent 锁定；文本侧不添加任何内容。
- 开发机为 M5，24 GB。M5 使用 int8 DiT 时的常驻内存约 18 GiB（HYPERFLOW_PLAN §1）。
- 应用是 `native/H3MacPi` 下的单个 Swift 包（`CH3`、`H3Engine`、`H3Upscale`、`H3MacPiSpike`、`H3MacPi`、`H3MacPiTests`），`package_app.sh` 只用 `swift build --package-path` 构建该包。

### 2.5 文本编码器权重与引擎现状（2026-11-21 在真机上确认）

**本节是 2026-11-21 方案（在引擎内运行 32B 全部层）的依据。本版本暂缓该方案（§9.3）。** 作为事实保留。

- **Qwen3-VL-32B-Instruct 有 64 层**（不是 62）。宽度 5120，中间层 25600，64 个注意力头，8 个 KV 头，词表 151,936。输出层（`lm_head`）与嵌入权重分离（`tie_word_embeddings` 为 false）。
- **官方发行版（MiniMaxAI/MiniMax-H3 的 `text_encoder/`）就是 Qwen3-VL-32B-Instruct（`0cfaf481`）本身。** 23 个文件中，除 `tokenizer_config.json` 外 22 个文件的 SHA-256 一致。权重为 14 个分片，62.13 GiB（BF16），包含全部 64 层、最终 norm 和 `lm_head`。
- 引擎只读前 50 层（`TEXT_RELEASED_LAYERS = 50`，`src/model/h3_text_encoder.c:20`）。H3 使用第 50 层的输出（最终 norm 之前）。
- **以 GGUF 安装的环境只有 50 层。** H3 专用 GGUF 只有 50 层和图像部分。官方 Qwen GGUF（64 层）在导入时被截断为 50 层（`ModelImport.swift:257`）。输出层也被丢弃（`src/io/h3_gguf.c:433`）。ComfyUI 格式的 int8 也是 50 层。
- 缺少的是第 51–64 层、最终 norm 和输出层。Q4_K_M 下约 4.50 GiB。
- **引擎一次读一层权重，展开为 BF16，计算后丢弃**（`src/io/h3_quant.h:6`）。以这种方式逐 token 生成约需每 token 10 秒。生成需要保持权重常驻的路径，而 24 GB 只能容纳 4-bit（约 17.4 GiB）。
- 引擎缺少：第 51 层及之后的加载、最终 norm、输出层；KV cache；逐 token 注意力；在量化状态下计算的线性核；采样器。
- H3 的分词器添加 7 个 H3 标签（ID 151,669–151,675）（`src/io/h3_tokenizer.m:298`）。自 v0.11.0 起，经过文本投影的路径拒绝这些 ID（`TEXT_STOCK_VOCAB`）。
- 小型候选 Qwen3-VL-8B-Instruct（36 层。GGUF Q4_K_M 4.68 GiB）与 32B 结构相同。

### 2.6 Phase 0 发现的内容（附录 A.2–A.4）

- **文本阶段**：Claude API（`claude-opus-5-5`）写 20 个案例 × 3 个级别 × 2 种指令类型，120 个中 119 个通过全部格式检查。每个案例的对白和画面文字都逐字包含。
- **生成阶段**：使用 H3MacPi 0.11.0（41）、MiniMax-H3 GGUF、672×384、20 步、无 LoRA、seed 20261121，制作了 40 个视频：10 个 T2VA 案例 × 4 种条件（原文、Minimal、Standard、Creative。增强使用完整官方指南作为指令）（总生成时间约 6.1 小时）。

  | 条件 | 符合请求 | 未命中 |
  |---|---:|---|
  | 中文原文 | 2 / 10 | 地点/人物互换、数量、未要求的动漫风格 |
  | Minimal | 9 / 10 | 气球数量 |
  | Standard | 9 / 10 | 宇航员与窗户的空间关系不明确 |
  | Creative | 10 / 10 | （仅限这 10 个案例和 1 个 seed） |

- 判定基于从每个视频提取的 5 帧。**视频全程的运动和音频未检查。** 每视频平均值（原文 531 秒，增强 550–560 秒）是 H3 生成时间，不含 LLM 时间、模型加载和关闭。
- **解释限制**：由于中文原文与英文 Context-IR 比较，语言、结构和细节的效应未分离。只有一个 seed，且不清楚是否能推广到其他模型或提示词。**Standard 是临时的界面默认值，正式选择将在 §12.2 的追加评估后决定。**

### 2.7 v0.13.1 的轻量文本编码器（2026-11-30 用标签和本地文件确认。行号为 v0.13.1）

应用方案 `plans/QWEN35_ENCODER_PLAN.md` 的成果。代替 H3 的文本编码器（Qwen3-VL-32B），可以使用一个小型 Qwen 和一个小文件，把其特征映射到 H3 的句子条件。

- **选项**（`TextEncoderChoice`、`TextEncoderSetup.swift:81`）。API 使用的 ID 和引擎读取的模型文件夹：

  | API ID | 模型（按发行版） | 如何映射到 H3 | 模型权重 |
  |---|---|---|---:|
  | `standard` | 视频模型文件夹中的 Qwen3-VL-32B | 与 H3 相同 | — |
  | `qwen3vl-4b` | Qwen/Qwen3-VL-4B-Instruct（`ebb281ec`） | 映射键（1 层，52.5 MB） | 8.88 GB |
  | `qwen3vl-4b-4layer` | 同一个 4B | 映射键（4 层的特征，209.8 MB） | 同上 |
  | `qwen3vl-2b` | Qwen/Qwen3-VL-2B-Instruct（`89644892`） | 映射键（42.0 MB） | 4.26 GB |
  | `qwen3.5-9b` | Qwen/Qwen3.5-9B（`c2022362`） | 投影 + LoRA（合计 0.53 GB） | 19.31 GB |
  | `qwen3.5-9b-mlx4` | mlx-community/Qwen3.5-9B-MLX-4bit（`938d8919`） | 同一投影 + LoRA | 5.95 GB |

  权重大小是 `TextEncoderCatalog.swift` 中 safetensors 之和（十进制 GB），不是内存占用。三个映射键合计 0.30 GB，来自 kamahara/Qwen3-VL-PK-MiniMax-H3（`7fd37b01`）。**两个 4B 选项读取同一个 4B 文件夹**（`encoderComponentID`）。"4 层"指使用 4B 的 4 层特征，不是只有 4 层的模型。
- **位置与清单**：`~/Library/Application Support/H3MacPi/TextEncoders/<repository name>/`（可用 `H3_TEXT_ENCODER_DIR` 修改。`TextEncoderSetup.swift:34`）。模型以原始文件名放置，`H3_TEXT_ENCODER_PROVENANCE.json`（`:54`）记录每个文件的来源、修订、SHA-256 和字节数。`verified`（`:64`）表示"清单的修订和哈希与固定值一致，且每个文件大小与清单一致"；它不会在每次调用时重新读取并哈希每个文件。
- **API**：
  - `GET /api/text-encoders`（`GenerationViewModel+API.swift:323`）：对每个选项返回 `id`、`label`、`ready`、`selected`、`takes_images`。轻量选项还有 `download_bytes`、`missing_bytes`，以及 `components` 每个元素的 `repo`、`revision`、`directory`、`present`、`verified`、`bytes`（`TextEncoderSetup.swift:399`）。还有整体 `directory`、设置状态 `setup`，以及是否已同意许可证。**不再需要让辅助应用获知权重位置的新 API**（§9.6）。
  - `POST /api/text-encoders/setup`（`GenerationViewModel+API.swift:334`）：用 `id` 和 `confirm_license: true` 启动设置（下载和验证）。
  - `POST /api/generate`：视频和图像都接受 `text_encoder`。**省略即 `standard`**（视频 `GenerationViewModel+API.swift:1642`，图像 `:894`）。它不是表单中选择的值。
  - `GET /api/status`：视频表单的 `text_encoder`（`GenerationViewModel+API.swift:684`）和图像表单的 `text_encoder`（`:712`）。
- **轻量编码器不能做的事**（`requestProblem`，`TextEncoderSetup.swift:213`。`textEncoderValidationMessage`，`:629`）：文本、首/尾图像、图像参考和 RefMod 可用（`takes_images` 对全部为 true）。**参考视频/音频、续写、链式生成、自定义片段和音频指定（口型同步）不可用**（`continuation != nil || isChained || usesCustomClips`，`:643`）。
- **图像**：MiniMax H3 Image 可以使用轻量编码器。P-H3-Image 仅 `standard`（`GenerationViewModel+Images.swift:185`）。
- **`standard` 的 `ready` 始终为 true。** 视频模型文件夹中可能没有 32B（模型可以在没有标准编码器的情况下安装。`without_text_encoder`，`GenerationViewModel+API.swift:569`）。此时生成界面要求用户选择轻量编码器。仅凭 API 的 `ready` 无法判断 32B 是否存在。
- **本地 4B 和 2B 文件**（2026-11-30 确认。它们不在应用的默认位置；验证使用 `~/H3MacPi-models/release-0.13.1-te/` 中的 2B 和 NAS 备份中的 4B（`/Volumes/home/H3MacPi-archive/2026-11-30/qwen35/textencoders_test/`））：

  | | 4B | 2B |
  |---|---:|---:|
  | 语言模型层数 | 36 | 28 |
  | 宽度 | 2560 | 2048 |
  | 注意力头 / KV 头 / 头宽 | 32 / 8 / 128 | 16 / 8 / 128 |
  | 词表 | 151,936 | 151,936 |
  | 张量 | 713 | 625 |

  两者 `tie_word_embeddings` 为 true，没有 `lm_head` 张量，但有最终 norm（`model.language_model.norm.weight`）和输入嵌入。**到词表的投影可以使用输入嵌入；不需要额外添加并获取输出层。** 聊天模板在 `tokenizer_config.json` 中，结束 token 为 `<|im_end|>`。目录中缺少的是 `generation_config.json`（采样默认值）和图像预处理设置（`preprocessor_config.json` 等）。
- **引擎现状**：`h3_text_encode_projected_bf16`（`src/model/h3_text_encoder.h:48`）等把小型 Qwen3-VL 的层通过映射键读取的层并返回特征。图像由小模型自己的视觉塔读取（`h3_text_encode_multimodal_projected_bf16`）。没有最终 norm、词表投影、KV cache 或逐 token 生成。**它不是文本生成 API。**

## 3. 总体结构

```mermaid
flowchart TD
  subgraph Studio[H3 Prompt Studio.app]
    UI[SwiftUI: enhancement / production plan / evaluation]
    PS[PlanStore: production plans and version history]
    PO[PromptOrchestrator / TemplateRegistry]
    VAL[Validation: schema and locked constraints]
    HC[H3APIClient / GenerationCoordinator]
    UI --> PO
    UI <--> PS
    PO --> VAL --> PS
    PS --> HC
  end
  subgraph Providers[LLM endpoints]
    EXT[External OpenAI-compatible server / Claude API]
    WORKER[Local LLM worker that runs only when needed]
  end
  PO <--> EXT
  PO <--> WORKER
  subgraph H3[H3MacPi]
    API[Local API]
    ENGINE[Image/video generation engine]
    ASSETS[Projects, outputs, latent files]
    API --> ENGINE --> ASSETS
  end
  HC <--> API
  HC --> PS
```

### 3.1 组件

| 组件（暂定名） | 职责 |
|---|---|
| PromptStudioApp | 图像/视频/片段编辑、增强候选比较、生成前确认、进度显示 |
| StudioCore | Codable 数据类型、锁定约束、版本、schema 校验、时长计算 |
| PromptOrchestrator | 输入整理、模板选择、LLM 响应校验、可采用的候选生成 |
| TemplateRegistry | Context-IR 和 PE 等模板及其版本、来源、哈希 |
| LLMProviders | 端点抽象（文本和图像输入、结构化输出支持、取消、释放） |
| H3APIClient | 认证、API 类型、状态获取、错误分类 |
| H3RequestCompiler | 把制作计划转换为具体的 v0.13.1 生成请求 |
| SharedModelResolver | 使用 `GET /api/text-encoders`、固定目录和清单，以只读方式找到应用放置的 Qwen 权重（§9.6）。应用未运行时，重新验证先前确认的位置 |
| NativeLLMWorker | 由与应用引擎共享的 C 和 Metal 构建的独立进程。加载 Qwen3-VL、prefill/decode、KV cache、采样、关闭（§9.6） |
| EncoderCompatibilityPolicy | 根据生成所用的 `text_encoder`、模型和任务类型，判断可行性、对白写法（是否标注读音）和警告（§2.7、§7.4） |
| GenerationCoordinator | 一次发送一个、结果匹配、重连、依赖、执行记录 |
| PlanStore | 保存制作计划、素材引用、评估和执行记录 |
| EvaluationKit | 加载 Phase 0 案例、比较任务、结果和指标输出 |

### 3.2 位置

```text
native/PromptStudio/          # Separate Swift package. Does not import H3MacPi components
  Package.swift
  Sources/StudioCore/ PromptStudioApp/ H3APIClient/ LLMProviders/
          SharedModelResolver/ NativeLLMWorkerClient/
  Resources/Prompts/image/ video/ project/
  Tests/StudioCoreTests/ H3APIClientTests/ PromptOrchestratorTests/
plans/PROMPT_PLAN.md       # This plan
tools/prompt_phase0/          # Phase 0 evaluation tools (kept)
```

- LLM 工作进程的位置（暂定 `h3_llm_worker`）在 L1 决定。它由与应用相同的 C 和 Metal 源码构建为独立可执行文件，应用不依赖它。先创建 LLM 专用入口点，并小步提取共享组件（§9.6）。

- 由于 `package_app.sh` 只构建 `native/H3MacPi` 包，使用独立包不会给 H3MacPi 和签名 DMG 构建增加依赖（§2.4）。
- 与应用共享的计算（帧数取整、片段提示词拼接）在辅助应用中重新实现，单元测试确认其产生与 v0.13.1 相同的值。
- 构建把 `--scratch-path` 放在 Google Drive 之外（此文件夹会同步）。

### 3.3 共享权重，分离计算路径（2026-11-30）

```mermaid
flowchart TD
  M[Original Qwen3-VL-4B / 2B weights] --> W[LLM worker: all layers, final norm, vocabulary projection]
  W --> T[Text of the adopted prompt]
  T --> U[H3 Prompt Studio]
  U --> A[H3MacPi local API]
  A --> E[H3 sentence conditioning: intermediate layer features]
  M --> E
  K[Mapping keys: 4B 1 layer, 4B 4 layers, 2B] --> E
  E --> D[DiT: image/video]
```

- 映射键不会把小模型变成用于 H3 的小 LLM。**它们是把 Qwen3-VL-Instruct 的中间层特征映射到 H3 的 5120 维句子条件的矩阵。** 不用于文本生成。
- 工作进程跑完最后一层，用最终 norm 和词表投影选择下一个 token。H3 侧使用选定的中间层和映射键（9B 为投影和 LoRA）。两者不共享 KV cache、输出或 GPU 对象。**只共享磁盘上的权重文件**（内存不共享）。
- 9B 同理。文本生成不应用 H3 投影或 LoRA（§9.5）。


## 4. 提示词增强

### 4.1 通用流程

1. 接收请求、生成类型、素材、长度和锁定约束。
2. 把请求分为**锁定约束**（人数、数量、颜色、专有名词、画面文字、对白、不得改变的内容）和可以补充的内容。
3. 选择与类型匹配的模板，要求 LLM 输出结构化结果。
4. 把输出读作 JSON，校验必填项、类型、长度、枚举值、引用 ID 以及与锁定约束的冲突。
5. 失败时显示原因并让其修正一次。仍失败则保留原文并报错。不开始生成。
6. 显示增强候选与原文的差异及警告。用户可以采纳、编辑或重做增强。
7. 锁定并保存采用的提示词和生成条件。

- 对支持结构化输出的端点使用 JSON schema（OpenAI 兼容使用 `response_format`，Claude API 使用 `output_config.format`）。不支持时，把"只返回 JSON"的指令与辅助应用侧的严格校验结合。
- LLM 返回的文件路径、模型名、URL 和数字不原样发送到 API。它们会与现有素材 ID 和允许的设置核对。LLM 不直接操作 API。

### 4.2 级别

| 级别 | 方针 |
|---|---|
| Original | 原样使用 |
| Translation only | 把原文忠实翻译为英文。不添加信息。也用于评估（§12.2 的 E2） |
| Minimal | 只符合格式。不添加原文中没有的人物、物体或事件。一个镜头 |
| Standard | 补充外观、运动顺序、镜头和音频。基本为一个镜头。**临时默认值** |
| Creative | 在不与请求冲突的范围内，还提出镜头拆分和音乐 |

- 任何级别都不改变明确指定的条件、对白和画面文字。如果认为修改更好，作为单独候选提出，请用户采纳。
- 提示词正文的语言与画面文字和对白的语言分别保存。

### 4.3 视频

- **LLM 写四个字符串**：`integrated_multimodal_description`、`overall_soundscape`、`non_diegetic_music` 的内容，以及供确认的中文摘要（不包含在提示词中）。对齐指令、字段名和空行由辅助应用添加（与 Phase 0 的 `enhance.py` 相同的组装）。
- 模式由输入决定。

  | 输入 | 模式 | 对齐指令 |
  |---|---|---|
  | 无图像 | T2VA | 无 |
  | 仅首图 | I2VA | I2VA 固定文本 |
  | 首图和尾图 | FL2VA | FL2VA 固定文本（`N` 为正文镜头数，`S.SS` 来自 §5.3 的帧数） |
  | 仅尾图 | L2VA | L2VA 固定文本 |
  | 参考素材 | Ref2VA | 六字段形式。区分参考的作用和要保留的内容。检查所用模型是否支持 Ref2VA |
  | 续写 | 未定 | §13。通过评估决定如何写从前一片段继承的状态、下一步变化和结束状态 |

- 写主体特征、起始状态、主要运动、结束状态、速度、镜头、环境声/对白/音乐。不要把过多运动塞进 5 秒这样的短片段。
- 在 I2VA 和 FL2VA 中，未见图像的 LLM 不断言其外观。它写运动、镜头和音频（Phase 0 中不展示图像也可行）。
- 口型同步时，把固定音频文件、起始位置、对白和面部表情/动作放在不同项中，LLM 不改变指定音频的内容。
- **校验**：正文以 `[Shot 1]` 开头且编号连续，切点时间单调递增且不超过长度，原对白出现在 `<d>` 内且一字不改并有语言标签，画面文字逐字出现在双引号内，字段名不混入内容，描述为英文，各字段句子数，中文摘要不为空（JSON schema 无法约束。Phase 0 有一例），token 数在限制内（应用的专用文本编码器内核支持最多 7,936）。

### 4.4 图像

- T2I：整理主体、构图、环境、光照、风格、画面文字和要保留的条件。
- 编辑：区分变化的内容和保留的内容，并保持参考图像顺序。提示词中的 `<Picture 1>` 等与 API 中 `references` 的顺序一致。参考数量、token 限制以及模型能否编辑取决于模型；不要依赖固定值。
- 提供接收官方 PE 形状（`expanded_caption`、宽高比建议）的槽位。是让通用 LLM 原样使用官方 T2I 指令，还是自己写指令，将由评估决定。
- 仅当 LLM 能读图像时，读取参考图像内容。不能读时，使用用户的描述，不断言未见图像的内容。
- 宽高比只是建议。实际尺寸遵循用户选择、应用的尺寸范围和内存限制。

### 4.5 官方指南和提示词的处理

- 两份视频指南和图像 PE 提示词不捆绑。它们从固定修订获取，验证 SHA-256，并同时保存许可证文本。是否允许获取将在阅读许可证后决定（§13）。不允许时，只用我们自己的指令编写。
- 我们自己的指令（级别说明、短版本、故事使用）放在仓库中。不复制官方文本。
- 模板有 ID、版本和哈希，并记录在增强记录中（§6）。

## 5. 片段组装

### 5.1 阶段

1. 决定故事、目标长度、画面宽高比和角色。
2. 创建设置（Project Bible：角色外观/服装、场景、视觉风格、音频方针、锁定约束）。
3. 划分为场景，提出每个场景的目的、前后状态、连接方式和长度。
4. 确定每个片段所需的首图和参考素材。把缺失素材标为"未解决"。
5. 创建共享文本和每个片段的提示词（§5.4）。
6. 校验冲突、长度、连接条件和未解决素材，让用户编辑并批准。
7. 把批准的计划转换为 H3MacPi 的 `clips` 和其他 API 请求。

- 最初，编辑以基于文本的构成为主。用能读图像的 LLM 查看已生成视频并用于下一片段的处理属于后续阶段（H7）。
- 角色一致性由图像保证。切点需要首图（§5.2）。用 H3 Image 创建角色和场景图像并传入属于后续阶段。

### 5.2 分离连接方式和生成方式

| 项目 | 示例值 | 含义 |
|---|---|---|
| connection | independent / continuation / cut | 与前一片段的关系 |
| conditioning | text / frames / references | 该片段的生成条件 |
| audioMode | generated / carryForced / forcedFile / muteRequested | 音频意图 |

- 在 v0.13.1 的自定义片段中（与 v0.12.2 相同），第二个及之后的片段默认为续写。只有指定 `images: "frames"` 和存在的 `first_frame_path` 时，才重新开始并作为切点连接。只设置 `references` 不会成为独立切点（§2.4）。
- 第一版不在界面上显示独立 T2V 镜头通过切点连接。把独立镜头视为单独的生成请求，把任意顺序的连接留给未来的编辑功能。
- `audio: "none"` 表示不口型同步，不是静音。静音意图（`muteRequested`）要么以后处理，要么显示为不支持。
- **使用轻量编码器时，不能使用自定义片段、链式生成（`chained`）、续写（`continue_from`）和音频指定（`forced_audio_path`）**（§2.7）。思考计划的 LLM 可以使用 4B、2B 或 9B，但连接生成需要 `text_encoder: "standard"`，缺少 32B 的视频模型无法做到。此时提供三个选项：(a) 让用户选择带标准编码器的模型；(b) 用轻量编码器逐个生成独立镜头（结果是彼此没有连接或续写的单独视频）；(c) 保存制作计划。**不要自动切换编码器。不要静默下载 32B。**

### 5.3 时长计算

自定义片段每个为 3 到 15 秒的整数，24 fps。帧数向上取整为 `5 + 17k`。续写重叠 22 帧，通过首图的切点不重叠（§2.4）。

```text
F(s) = 5 + 17 * ceil((24*s - 5) / 17)        # s is an integer from 3 to 15
joinedFrames = sum(F(s_i)) - 22 * (number of boundaries joined by continuation)
estimatedSeconds = joinedFrames / 24
```

- 此公式用于界面显示和测试。实际长度用应用的生成记录和视频文件时长确认。
- 区分自动链式生成（16–90 秒）和自定义片段，不要推测性地扩大自定义片段的总上限。先从短计划开始确认。

### 5.4 共享文本和片段文本

- 应用把"共享 + `\n\n` + 片段"作为每个片段的提示词（`chainClipPrompt`）。**辅助应用保存并显示为每个片段采用版本的就是这段拼接文本。**
- 简单拼接完整 Context-IR 块会破坏形状，例如 `integrated_multimodal_description` 出现两次。有两个候选，采用哪个将在 H3 阶段通过评估决定。
  - (a) 共享留空，为每个片段写完整 Context-IR。把设置作为输入传给 LLM。截至 2026-11-21 的方案。
  - (b) 在共享中放简短的自然语言文本（风格和角色），在每个片段中写非 Context-IR 的短指令。所附方案示例的形式。
- 设置变化时，用 LLM 重新生成受影响的片段（不是文本替换）。显示前后差异，不覆盖手动编辑过的片段。

### 5.5 变更与重新生成

- 给每个片段稳定的 UUID，并保留提示词、素材、设置和结果的版本。上游变化时，把通过续写连接的后继片段和使用相同素材的片段标为 `stale`。不自动删除或覆盖采用的片段。
- 第一版涵盖自定义片段的批量生成和独立片段的单次重新生成。不要假设现有 API 能替换连接视频中间的某个片段并自动重新连接其余部分。

## 6. 数据与存储

制作计划使用辅助应用自己的格式，与 H3 的 API 形状分离。用 Swift Codable 保存，并有 `schemaVersion`。保存使用原子文件替换，未知的更新版本文件不写回。

| 类型 | 主要字段 |
|---|---|
| PromptRevision | 原文、增强候选、采用版本、级别、模板 ID 和哈希、LLM 标识/修订/量化、采样值、创建日期、警告 |
| StudioProject / ClipSpec | 共享设置、素材、稳定 ID、片段顺序、依赖、长度、提示词、连接方式和条件、音频 |
| GenerationProfile | H3 模型 ID、**用于生成的 `text_encoder`（始终显式）**、LoRA 名称和强度、尺寸、步数、seed、`reuse`、`compute_mode`、`speed_mode`、`sampler` 等 |
| SharedLLMModelRef | 写文本的 LLM 端点、源仓库/修订/清单哈希、权重格式、本地文件夹（不写入记录）、验证状态 |
| PromptRenderRevision | 目标编码器、改写规则版本、原对白和读音（读音标注）、最终发送文本及差异 |
| AssetRef | 辅助应用内 ID、图像 `asset_id`（如有）、相对项目的路径、视频文件名、大小和指纹（如需要） |
| JobRecord | 本地 UUID、计划版本、发送 JSON 的哈希、生成目标路径、发送日期/时间、状态、结果映射、实际条件 |
| ResultRef | 输出文件名、相对路径、生成日期/时间、seed、实际长度、应用生成记录的引用 |

```json
{
  "schemaVersion": 1,
  "projectID": "studio-project-uuid",
  "title": "From the forest to the ruins",
  "originalBrief": "A leopard-headed warrior awakens in a forest and heads for ruins",
  "targetDurationSeconds": 15,
  "aspectRatio": "16:9",
  "bible": {"visualStyle": "cinematic realistic fantasy",
            "characters": [{"id": "warrior", "appearance": "leopard-headed warrior",
                            "costume": "ancient Greek armor", "lockedTraits": ["leopard head"]}],
            "audioPolicy": "ambient sound, no music"},
  "h3Project": {"path": null},
  "assets": [{"id": "ruins-start", "kind": "image", "h3AssetID": null, "relativePath": null, "state": "missing"}],
  "clips": [{"id": "clip-001", "seconds": 5, "connection": "independent",
             "conditioning": {"mode": "text"},
             "prompt": {"original": "stands up in the forest", "accepted": "...", "revision": 1,
                        "templateID": "video-context-ir", "templateVersion": "1", "level": "standard",
                        "enhancerModel": "qwen3vl-4b", "enhancerRevision": "ebb281ec...",
                        "targetEncoder": "standard", "rendererVersion": "1"},
             "constraints": {"lockedTraits": ["leopard head"], "literalText": [], "dialogue": []},
             "audio": {"mode": "generated"}, "status": "planned"}]
}
```

- 这是辅助应用内部的形状；不会原样发送到 `/api/generate`。
- H3MacPi 的未命名项目在保存时会改变文件夹。通过 API 生成时，建议使用命名项目，并在外部移动时重新连接。图像 `asset_id` 可用，但不要假设视频有类似的稳定 ID。找不到的文件显示为"未解决"。
- 保存位置在 `~/Library/Application Support` 内或用户选择的文件夹。不写入应用的 `project.json` 等。
- 应用的 API token 和 LLM 密钥不保存在计划或评估记录中。
- **导出为分镜文件（版本 2）**是"Export JSON"选项之一。应用的自定义片段编辑界面可以加载它，因此可以不开始生成而送入应用的表单（§2.4）。

## 7. 与 H3MacPi v0.13.1 的集成

最旧支持版本为 v0.13.1。应用版本或模型未知时，在生成前检查，不要猜测兼容性。

### 7.1 连接与认证

- 用 `URLSession` 连接 `http://127.0.0.1:8420`。应用的 API 由用户启用（默认关闭）。
- 读取 `~/Library/Application Support/H3MacPi/api-token`，并在每个请求中添加 `Authorization: Bearer <token>`。在启动、重连和收到 `401` 时重新读取。不要把 token 放在 URL、命令行、日志或导出文件中。
- 把 `401` 视为认证失败，`403` 视为拒绝。必要时重试 `GET`，但不要重发接受状态未知的生成 `POST`。
- 第一版只连接本机（回环）。其他设备的使用必须单独设计，考虑 token、路径和提示词通过明文 HTTP 泄露的风险，以及路径属于另一台 Mac 的差异。
- 开发时可以更改端口。但更改端口不会分离 token 文件、保存位置或 GPU。同时运行两个实例的测试另行验证分离（2026-11-25，另一个会话的测量在 8421 上做同样的事）。
- 是否使用 App Sandbox，以及如何读取 token 和素材（文件选择、安全作用域书签等）将按发布方式核对。无法读取时如实说明。
- 即使应用未运行、API 关闭或认证失败，制作计划的编辑、保存、复制和 JSON 导出仍可用。

### 7.2 使用的 API

| 方法和路径 | 用途与注意事项 |
|---|---|
| `GET /api/status` | 主窗口引擎的状态、是否正在生成、进度、`batch`、错误、当前表单。不表示所有窗口的 GPU 使用情况 |
| `GET /api/project` | 打开项目的路径、视频和图像列表、图像 `asset_id`、能否续写 |
| `POST /api/project/new` / `/open` | 用明确的生成目标创建/打开。不要静默切换用户当前项目 |
| `POST /api/project/save` | 命名未命名项目并移动。移动后重新连接 |
| `GET /api/models` / `/api/models/detail` | 视频模型和正在使用的模型、其详情和步数选项 |
| `POST /api/models/select` | 切换视频模型。会改变应用设置，仅在用户批准时 |
| `GET /api/text-encoders` | 轻量编码器选项、设置和验证状态、权重位置（§2.7）。既用于选择生成的 `text_encoder`，也用于共享本地 LLM 权重（§9.6） |
| `POST /api/text-encoders/setup` | 启动轻量编码器设置。仅在用户同意许可证时（`confirm_license: true`）。之后轮询状态 |
| `GET /api/image-models` | 图像模型和正在使用的模型。第一版使用应用中选择的模型 |
| `GET /api/loras` / `/api/refmods` | 已注册的 LoRA 和 RefMod、推荐设置、参考素材选择 |
| `POST /api/generate` | 图像、视频、自定义片段的生成。`202` 表示已接受，不是完成 |
| `POST /api/cancel` | 停止当前生成。由于无法指定任务，仅在能确认是辅助应用请求的任务时使用 |
| `GET /api/result/video` / `/image` | 当前结果。不是逐任务的结果历史 |
| `GET /api/preview` | 中间预览（功能开启且就绪时）。获取失败不视为失败 |
| `POST /api/project/use-image` | 把现有图像传入应用的表单。仅限用户选择的素材 |
| `POST /api/project/join` | 连接续写链。不是编辑任意序列 |
| `POST /api/window/show` | 显示应用的设置面板（详细设置、模型管理、轻量编码器设置、下载）。不要假设它会从另一个应用来到前台 |

### 7.3 组装生成请求

不要把制作计划原样发送；`H3RequestCompiler` 只使用现有 API 字段组装。不要发送 LLM 写的自由形式 JSON。

```json
{"kind": "video", "text_encoder": "qwen3vl-4b", "prompt": "...", "size_profile": "custom-672x384",
 "seconds": 5, "steps": 20, "seed": "20261121", "speed_mode": "quality", "reuse": 2, "loras": [], "count": 1}
```

- **始终写 `text_encoder`。** 省略会得到 `standard`，而不是表单中选择的值（§2.7）。

- 图像使用 `kind: "image"`、`image_size`、`seed`、`count`。编辑时，把现有图像的绝对路径或打开项目中图像的名称按顺序放入 `references`。`reference_short_edge` 和 `reference_latents` 仅在需要时使用。不要把视频的步数或 LoRA 混入图像请求。
- I2V 使用 `first_frame_path`/`last_frame_path`；Ref2VA 使用 `reference_paths`。两者不能同时使用。续写使用 `continue_from`，要求相同尺寸，且不能与首/尾图像或已连接长度组合。口型同步使用 `forced_audio_path` 和 `forced_audio_offset`。参考素材和 RefMod 的 `member`/`strength` 要核对注册信息和存在性。
- 自定义片段时，打开命名项目，把第一个片段的素材和音频放在顶层请求字段，第二个及之后的片段放在 `clips` 的每个元素中。`count` 为 1。切点片段在确定其现有首图后发送。`text_encoder` 为 `standard`（§5.2）。

### 7.4 各模型约束

- 生成前重新获取正在使用的模型和已注册的 LoRA，确认与用户确认的条件一致。
- 普通 H3 为 2–40 步。HyperFlow 为 4、6 或 8，并有自己的约束。pi-H3 根据适配器为 2 或 4，并显式指定 `quality` 和 `reuse` 1。`/api/loras` 的推荐步数和名称仅作参考；不要只凭名称判断 pi-H3。有歧义时请用户核对应用设置。
- API 接受的范围与该 Mac 上能安全运行的设置不同。不要仅因数值在范围内就断定可以生成。
- `POST /api/generate` 用请求替换视频表单，省略的字段取默认值。不要依赖当前界面值；写入所有要使用的条件。
- 即使返回 `400` 或 `409`，表单也不一定未变（§2.4）。不要开始生成；显示原因并重新获取应用当前状态。
- **文本编码器**（2026-11-30）：把写文本的 LLM 和生成的 `text_encoder` 作为单独项。`qwen3vl-4b` 和 `qwen3vl-4b-4layer` 读取同一个 4B，但对 H3 的条件不同。即使 `takes_images` 为 true，也不能用于所有功能。轻量选项先校验任务约束（§2.7）。不要仅凭 `standard` 的 `ready` 判断 32B 存在。用模型详情、用户选择和真机确认，未知的事就说明未知。P-H3-Image 使用 `standard`。
- **对白写法**：把原对白、读音（读音标注）和发送文本分开保存。目标为 9B 系时，评估只标注对白的方案（§9.5）。对 Qwen3-VL 系模型（32B、4B、2B），先按原字符使用，并用实际音频确认。不改变招牌和字幕等画面文字。不要把 H3 的自定义标签强行作为 Qwen 聊天 token。更换目标编码器时，确认发送文本并重新采用。

### 7.5 执行状态与结果匹配

```text
planned -> approved -> submitting -> accepted -> running -> completed
                            |            |           |
                            v            v           v
                   acceptanceUnknown   failed    cancelled
```

- 发送前确认目标项目路径、正在使用的模型和状态，把批准的请求写入本地台账，然后发送。
- 发送前获取项目的输出列表；完成后按差异和元数据匹配（与 Phase 0 的 `generate.py` 相同）。项目中途变化时停止并检查。
- `202` 表示已接受。如果因连接断开、超时或应用退出而未知，设为 `acceptanceUnknown`，不自动重发。
- `409` 在拥塞时返回，也在 pi-H3 设置不匹配时返回。按原因区分，不要对每个 `409` 都重试。
- 不要仅凭 `is_generating` 变为 false 就判定完成。检查错误、输出、项目和条件。如果有两个或更多差异或不匹配，请人选择。
- 在发送下一个请求前把结果映射到项目文件。
- 由于没有 job ID，如果另一个客户端或应用界面介入，无法保证严格绑定结果。第一版在专用命名项目、一次一个执行、生成期间不操作应用的假设下确认。无人值守的长队列等到应用加入任务管理后（§10）。
- 仅在能确认进程是辅助应用请求的进程时，才能按取消按钮。

## 8. 界面

| 界面 | 主要功能 |
|---|---|
| 提示词编辑 | 图像/视频、原文、级别、锁定约束、参考素材、候选与采用版本比较、中文摘要 |
| 片段组装 | 故事、设置、片段列表和顺序、长度/连接/音频/素材、未解决条件 |
| 生成前确认 | 目标项目、正在使用的模型、生成所用 `text_encoder`、LoRA、设置、各片段实际提示词、警告、要发送的 JSON |
| 执行与结果 | 状态、进度、结果文件、重连、采用/保留/重新生成、比较 |
| 设置 | 分别选择写文本的 LLM 和生成所用编码器、共享模型验证状态、LLM 连接、模板、与 H3MacPi 的连接、模型位置、语言、本地推理管理 |

区分操作名称。

- **创建增强候选**：只用 LLM 创建候选。不开始生成。
- **采用并复制**：确定用于生成的提示词并放入剪贴板。
- **导出 JSON**：导出制作计划、校验后的 API 请求和分镜文件，彼此区分。
- **用 H3MacPi 生成**：确认后调用 API。
- **回填到 H3MacPi**：在存在不涉及生成的回填 API（§10 的 `draft`）之后。在此之前，用导出分镜文件代替。

即使在增强中或通信失败时，也保留原文和采用版本。重新增强不覆盖采用版本；它创建新版本。界面语言和提示词语言可以分别选择（中文和英文）。

## 9. LLM 与内存

### 9.1 端点

| 方式 | 定位 |
|---|---|
| 现有 OpenAI 兼容 LLM 服务器 | MVP 和评估。可使用现有 MLX 或 vLLM 环境。在另一台机器上时，不与 H3 争抢 GPU 内存 |
| Claude API | 开发和评估用写入方（Phase 0 使用）。由于是需要密钥的外部服务，仅在显示目标并获得用户同意后使用（§9.4） |
| 自研实现（与应用引擎相同代码） | **发布版的本地 LLM。** 共享应用轻量编码器放置的权重，无需外部运行时即可运行。自 2026-11-30 起，**Qwen3-VL-4B 为首个评估候选，2B 为最轻候选，Qwen3.5-9B（包括 MLX 4-bit 格式）为高质量候选**，先构建 4B/2B 生成（§9.6）。9B 参考 `mlx-swift-lm` 中的 Qwen3.5 实现编写（2026-11-26 用户指示，§9.5）。做成仅在需要时运行的工作进程 |
| llama.cpp / GGUF 工作进程 | **不采用**（2026-11-26 用户指示）。在 2026-11-25 版本中是发布版工作进程的候选 |
| 嵌入 MLX 系本地推理 | **不采用**（同上）。实现仅作参考 |
| 官方 MiniMax-H3-Image-PE | 图像 PE 质量基线候选。在格式、转换、许可证和内存确认前不作为必需 |

- 不要从一开始就捆绑或常驻专用 27B PE。按 4B → 2B → 9B 的顺序尝试本地候选（可根据质量差异和测量结果调换），并把官方 27B PE 和 Claude 等作为比较基线。"2B 用于简单增强，4B 用于细节和构图，9B 用于复杂故事"的划分是假设，将由评估选择（§12.4）。尺寸、量化、上下文长度和读图能力由比较结果决定。
- 外部 LLM 和 transformers 用于评估和可选端点。不要把 llama.cpp、MLX 运行时或 Ollama 加入发布版。
- `LLMProvider` 抽象文本和图像输入、结构化输出支持、可用模型、取消和释放。
- 不要自动把原文或参考图像发送到外部云。不使用 Ollama（2026-11-21 指示）。

### 9.2 24 GB Mac 上的方针

- 把辅助应用设计为其 UI 和本地 LLM 可以是不同进程。工作进程在需要时启动，批量创建增强候选后可以结束。

  ```text
  Edit plan -> start worker -> enhance/compose -> save
            -> confirm worker exit -> generate with H3MacPi -> save results
  ```

- 结束工作进程通常能归还内存，但不能解决应用、其他应用或 OS 内存压力留下的缓存。在同一台 Mac 上使用外部 LLM 且无法控制模型卸载时，请用户停止它。开发期间的安全配置是把 LLM 放在另一台机器上。
- 应用引擎的串行队列（`H3Engine.workQueue`）不保护另一个进程。`GET /api/status` 也不显示所有窗口的 GPU 状态，因此看到空闲并不构成互斥。如果产品版在同一台 Mac 的 GPU 上推理，加入应用所有 GPU 工作都遵守的预留/释放机制（§10）。决定预留期间的生成处理、模型转换、放大、RefMod 创建以及崩溃或超时后的恢复。
- **仅当 H3 未生成时才进行本地增强。** 在跨所有窗口的互斥实现并通过测量之前，不要把同时运行作为产品功能。即使应用空闲，也不保证 LLM 能先启动。首次独立测量在应用退出时进行；与 H3 组合时，确认工作进程已退出后再生成。
- **KV cache**（BF16，1 项，K 和 V，8 个 KV 头，头宽 128）：4B 为 36 层 × 2 × 8 × 128 × 2 字节 = 每 token 144 KiB，2B 为 28 层 = 112 KiB。4,096 token 时分别为 0.5625 GiB 和 0.4375 GiB；8,192 token 时翻倍。不含权重、视觉塔、中间值、logits、Metal 工作区和 OS。**以 4,096 token（输入 + 输出 + 图像）为暂定上限**，把模板纳入其中，并用测量修正。不要按模型官方长限制原样分配。
- 保持权重常驻时，4B BF16 使用 8.88 GB，2B 使用 4.26 GB（4B BF16 比 9B 4-bit 的 5.95 GB 更大）。在 24 GB 的 M5 上，不能与 H3 DiT（int8 约 18 GiB，§2.4）同时加载，因此顺序遵循上述流程。
- 测量内容：两个进程的 `phys_footprint`、Metal 分配、内存压力、swap 变化、模型加载时间、推理时间、完成后的残留、H3 生成峰值和总时间。通过条件是在 24 GB 上的代表性连续测试无失败或强制终止，且 swap 不严重增加。数值标准在基线测量后决定。

### 9.3 关于在引擎内运行 32B 的方案的处理（2026-11-21）

- **暂缓。** 第一版不改变应用引擎，因此该方案不在 H0–H5 中。
- 支持事实（§2.5）保留。H3 的文本编码器在官方模型环境中拥有全部层，因此无需下载的 32B 很有吸引力。另一方面，引擎需要 KV cache、量化状态下计算的核、采样器以及全部层的加载，且能否在 24 GB 常驻尚未测量。
- 在 H6 选择本地工作进程时，将其作为一个候选再次比较（如果工作进程读取 H3 权重，则需要与应用共享权重文件和 GPU 预留）。
- 2026-11-26：同一目标（不增加额外下载的本地增强）也可以通过使用与应用轻量编码器相同的 Qwen3.5-9B 的方案实现（§9.5）。§9.5 还会向引擎代码加入生成机制（状态缓存、权重常驻的量化计算、采样器、全部层加载）。新增种类与该方案相同；区别在于目标是更小的 9B，且与编码器实现共享组件。H6 中先推进 §9.5。运行 32B 全部层的方案可在这些组件存在后再比较。
- 2026-11-30：自研生成从 4B/2B 开始（§9.6）。运行 32B 全部层的方案不优先。H3 专用 GGUF 被截断为 50 层，不能原样用于文本生成（§2.5）。

### 9.4 密钥处理

- 产品中，需要密钥的外部服务密钥放在钥匙串中，使用前在界面显示目标并取得同意。
- **测试用 Claude API 密钥**：放在开发机的钥匙串项 "H3MacPi Claude API test"（账户 `claude-api-test`），脚本和测试从那里读取。不要写入仓库、配置文件、日志、生成记录、评估记录或提交信息。由于此文件夹同步到 Google Drive，也不要放入加入 `.gitignore` 的文件。此克隆的 `pre-commit` 钩子阻止包含以 `sk-ant-` 开头的密钥的提交。

### 9.5 使用与应用轻量编码器相同的 Qwen3.5-9B（2026-11-26）

应用侧现在有一项方案：用小型 Qwen3.5-9B 替换 H3 的文本/图像编码器（Qwen3-VL-32B）（`plans/QWEN35_ENCODER_PLAN.md`。给 9B 添加 H3 投影和 LoRA 的方法）。不做修改时，该 9B 是普通 LLM，也能读图像。**辅助应用使用相同的权重文件进行文本生成。**

- **角色**：视频生成时，只把 9B 的前 20 层和视觉塔传一次，并带 H3 LoRA 和投影。文本生成时，使用同一文件的全部 32 层和输出层，不带 LoRA。权重文件和层计算代码都共享。
- **运行时为自研。** 不嵌入 llama.cpp 或 MLX（2026-11-26 用户指示）。参考 `mlx-swift-lm`（MIT）中的 Qwen3.5 实现，向应用引擎代码（C 和 Metal）加入文本生成所需组件（同方案 §5.4：剩余层和输出层、逐 token 步进状态、权重常驻计算、采样器、聊天模板、thinking 处理、图像输入）。对辅助应用而言，仅在需要时启动由该代码构建的工作进程的形式符合 §9.2（也有嵌入形式和请求应用 API 的形式。在 H6 决定）。
- **权重格式未定。** 可能使用 MLX 格式权重文件（2026-11-27 用户回答。不使用 MLX 运行时）。由于不再需要匹配外部运行时，根据应用方案中的 Q0 测量和生成时的计算便利性，在引擎可读的格式（GGUF、MLX 量化、int8）中选择（同方案 §2.4）。4-bit 约为 6 GB。
- **应用必须遵守**（同方案 §5.2）：不截断 9B，不把 LoRA 合并进去，把 H3 投影和 LoRA 放在单独文件夹，放置含来源、修订和 SHA-256 的清单，并通过 API 返回位置和清单。
- **辅助应用必须遵守**：只读权重文件夹，绝不写入。用清单确认是预期的模型。不读取 H3 LoRA（该 LoRA 用于模仿 32B 特征，v2 会改变几乎全部前 20 层和视觉塔。不要让它带着 LoRA 写文本）。
- **定位**：2026-11-26 时是 H6 中发布版本地 LLM 的首个候选。**自 2026-11-30 起为高质量候选**，首个评估候选是 Qwen3-VL-4B（§9.6）。由于 9B 有 Gated DeltaNet 状态，4B/2B 的逐 token 生成不能原样使用，会成为单独的实现单元。9B 能读图像，因此同一模型可用于查看参考图像后的增强以及 H7 的"读取最后一帧"。
- **假设与未确认项**：
  - 应用方案的 Q0（用 9B 创建的条件确认视频质量）通过。如果不通过，应用不会安装 9B，"同一下载"的优势消失，9B 回到轻量 LLM 的一个候选。（2026-11-30：v0.13.0 引入了 9B 和 4B/2B 轻量编码器。§2.7）
  - 9B 能否稳定写 Context-IR（§13）。Phase 0 的写入方是 Claude API。让裸 9B 写同样的 20 个案例并运行格式校验。
  - 自研生成的速度和内存（未测量。初始线为 1 分钟内完成一次增强）。结构化输出先"写、校验、失败则重写"。仅在发现必要时才用语法约束选词。
  - 在自研生成可用之前，可以通过让相同权重在参考环境（transformers）中写来检查 9B 能力。
- **为使用 9B 作为编码器的生成写对白时，避免中文对白中的歧义字符**（2026-11-27。在应用方案的 Q0 中发现。同方案 §4.4 和附录 A.4）。9B 编码器会误读对白中的生僻字符（`<d>[Chinese]`…`</d>`）（"小心烫，别碰锅"被说成"小心汤，别碰锅"。改写为"小心烫手，别碰锅"就能正确说出。32B 按原字符使用是正确的）。目标编码器为 9B 时，辅助应用只把对白改写为无歧义形式。对白之外的描述不改变。目标编码器类型从应用 API 获取。
  - 内存：共享文件不共享内存。工作进程加载 9B 时，4-bit 预计使用 6–7 GB，int8 约 10 GB（未测量），在 24 GB Mac 上不能与生成同时加载。顺序方针仍为 §9.2。

### 9.6 用应用的轻量编码器 Qwen3-VL-4B/2B 写文本（2026-11-30）

v0.13.1 应用把 Qwen3-VL-4B/2B **按原发行版**放置用于轻量编码器，并把映射键放在单独文件夹（§2.7）。不做修改时，这些 4B/2B 是普通 Qwen3-VL-Instruct，可以原样用于文本生成。**把 4B 作为首个评估候选，2B 作为最轻候选，并保留 9B（§9.5）作为高质量候选。** 标准 LLM 尚未决定，将由评估选择（§12.4）。**2026-12-03（H6）：第一版的标准定为 4B**（附录 A.18。基于 R1 文本校验、速度和内存。基于视频的比较 R2–R6 仍待进行，9B 的自研实现尚未完成）。

| 候选 | 应用 ID | 权重（GB） | 在文本生成中的定位 |
|---|---|---|---:|---|
| Qwen3-VL-4B-Instruct BF16 | `qwen3vl-4b`、`qwen3vl-4b-4layer` | 8.88 | 首个评估候选。36 层，普通 GQA，共享输入/输出嵌入 |
| Qwen3-VL-2B-Instruct BF16 | `qwen3vl-2b` | 4.26 | 最轻候选。28 层，普通 GQA，共享嵌入 |
| Qwen3.5-9B BF16 | `qwen3.5-9b` | 19.31 | 高质量候选。Gated DeltaNet 与全注意力的混合。BF16 在 24 GB 上需谨慎 |
| Qwen3.5-9B MLX 格式 4-bit | `qwen3.5-9b-mlx4` | 5.95 | 高质量、小型候选。自研实现，不是 MLX 运行时 |
| Qwen3-VL-32B | `standard` | 依配置而定 | 需要全部层和输出层；H3 专用截断 GGUF 不可用。不优先（§9.3） |

**为何先做 4B/2B**：不仅因为小，引擎已经能使用 Qwen3-VL 的层计算（§2.7），而且注意力是普通的，逐 token 生成（KV cache）可以直接编写。首批 4B/2B 实现不需要处理 Qwen3.5 的 Gated DeltaNet 状态。

**权重共享步骤**：

1. 从 `GET /api/text-encoders` 获取目标模型的 `repo`、`revision`、`directory`、`present`、`verified`。与固定目录比较，不要把映射键、投影或 LoRA 误认为原模型。
2. 验证清单（`H3_TEXT_ENCODER_PROVENANCE.json`）、文件列表、大小、预期修订和哈希。API 的 `verified` 是清单和大小检查（§2.7），因此在首次使用、检测到变化以及用户要求时重新计算所需文件的 SHA-256。
3. 优先使用 API 返回的位置。应用未运行时，重新验证并使用先前确认的位置。不要猜测位置而读取另一个模型。
4. **共享文件只读。** 不修改、删除或覆盖原始权重。不向应用模型文件夹添加文件或转换缓存。聊天模板在 `tokenizer_config.json` 中，但如果需要 `generation_config.json` 或图像预处理设置，把它们作为同一修订的小文件获取到辅助应用区域（与重新获取权重分开）。
5. 未准备好时，引导用户使用应用的设置功能（`POST /api/window/show` 的 `text_encoder_setup`）。**不要自动下载。不要代替用户同意许可证。** 在设置期间、验证不匹配、移动、删除或使用中冲突时安全停止。即使应用未运行，如果设置完成且位置已确认，离线增强仍可用。
6. 需要自定义量化时，放在辅助应用专用缓存中，并记录源修订和哈希、转换方法和大小。**先用 BF16 且不增加额外权重进行评估，不要要求量化副本。**

**自研生成新增的内容**（引擎的 `h3_text_encoder.c` 返回中间特征，不是生成 API）：

| 组件 | 现有代码复用与新增 |
|---|---|
| 加载 | 复用 safetensors 和 GPU 加载。通过配置和张量形状区分 2B 和 4B。不要把 H3 的固定宽度、50 层或映射键假设带入 LLM 行为 |
| prefill | 提取并共享 Qwen3-VL 的 RMSNorm、Q/K norm、GQA、mRoPE、SwiGLU、视觉塔和 deepstack。跑完最后一层 |
| decode | 一次一个 token 添加 K/V，推进位置，计算因果注意力、残差和 MLP。不要每个 token 重新计算整个提示词 |
| 权重常驻 | 不要重复当前编码器那种每个 token"读一层丢一层"。保持语言权重常驻，必要时加速矩阵-向量积。由测量决定 |
| 词表投影 | 在最终 RMSNorm 后，用输入嵌入（共享）产生 logits。词表、特殊 token 和结束 token 从原模型设置决定 |
| 分词器 | 原模型的聊天模板、BPE 编码和解码、按块流式 UTF-8、停止 token、输出限制。不要插入 H3 的特殊 ID。确认当前分词器的解码支持并补齐缺失 |
| 采样 | 先用贪心验证与参考实现一致。然后加入 temperature、top-p 等，并记录 seed 和停止条件 |
| 结构化输出 | 在应用侧组装固定字段，让模型按短的分解指令写，校验并最多修正一次。不要假设小模型能一次写长 JSON |
| 图像输入 | 先完成文本生成。然后与参考实现比较 Qwen 官方聊天格式图像、mRoPE、视觉塔和 deepstack、分辨率限制。与 H3 的图像标签和投影分开 |
| 9B | 单独创建 Gated DeltaNet 循环状态和卷积状态、全注意力 KV cache 和量化状态。4B 的 GQA decode 不能原样使用 |

- 工作进程是独立进程：`load → prefill → decode → finish / cancel → unload → exit`。通过标准输入/输出等明确交换与 UI 连接（不要常驻自定义 HTTP 服务器）。建议把 token、进度、结果和错误作为 JSON Lines 等类型化消息返回。日志写到标准错误，不要随意写入秘密或素材。
- 为避免应用 H3 生成回归，先创建 LLM 专用入口点，并小步提取共享组件。不改变当前编码器路径（返回中间特征）。
- **4B/2B 的模板**：不要默认每次都插入完整官方指南。基于 Phase 0 的完整版和短版，缩短指令、按任务切分，并在应用侧固定由原文决定的字段。图像为构图、光照和要保留的条件；视频为场景、运动、镜头、音频；片段为设置 → 场景划分 → 每场景简要细节 → 校验的顺序。与其让 LLM 一次写长文本，不如让它写必填字段并组装成固定形状。保留招牌文字、对白和数量的原文，把改变视为错误。生成前不要用 LLM 改写采用版本。
- **L0 结果**（2026-12-01，附录 A.8）：4B/2B 与应用的目录一致，无需额外权重即可写文本。在参考环境中，**4B 使用短指令在 60 个案例中的 55 个通过全部 Phase 0 检查**（JSON 在全部 60 个中首次正确）。完整官方指南不适合 4B/2B（仅输入约 4,360 token，超过 4,096 上下文，且 4B 在图像模式中自己写对齐行）。2B 使用短指令通过 49 个，在 17 个案例中添加未请求的对白，有时无法停止重复同一句。此时支持把 4B 作为首个评估候选。
- **L1 结果**（2026-12-01，附录 A.9）：自研 C/Metal 生成（`src/llm/`，命令 `h3_llm`）在 4B/2B 上可用。数值与 transformers BF16 一样接近 F32，聊天格式 token 也一致。但速度慢（4B decode 4.6 token/秒，4,377 token 的 prefill 需 39 秒）。速度在 L2 处理。
- **L2 结果**（2026-12-01，附录 A.10）：创建了独立进程工作进程（`h3_llm_worker`）。4B 以 12–15 token/秒解码，0.95 秒 prefill 1,330 token，平均 16.9 秒、最长 29.3 秒写完一个 Phase 0 案例（全部 60 个在 60 秒内）。工作进程加载权重后的峰值内存为 9.4 GB。速度和准确度与 transformers 相当。
- **H1 结果**（2026-12-01，附录 A.11）：独立应用骨架（`native/PromptStudio`）可以在不启动应用的情况下，用共享 4B 让 L2 工作进程写、校验、采用、手动编辑、保存和复制。
- **H2 结果**（2026-12-01，附录 A.13）：辅助应用可以通过 H3MacPi v0.13.1 API 一次生成一个图像和视频，并把结果绑定到项目文件。在真机上运行到使用 standard 和 4B 文本编码器由 4B 写的生成。
- **H3 结果**（2026-12-01，附录 A.14）：4B 从故事写片段制作计划，辅助应用编辑并保存，使用标准编码器的生成连接续写和切点；使用 4B 编码器可以把每个片段生成为单独视频。连接视频的长度与辅助应用的计算精确到帧一致。
- **H4 结果**（2026-12-03，附录 A.16）：向 H3MacPi 添加 `GET /api/capabilities`、`POST /api/validate` 和 `POST /api/draft`，辅助应用可以在发送前校验，并把请求放入表单而不生成。真机确认 `validate` 不改变任何内容，`draft` 在被拒绝或表单版本不同时也不改变任何内容。
- **H5 结果**（2026-12-03，附录 A.17）：H3MacPi 的 `POST /api/generate` 返回 job ID，重发相同请求方 ID（`client_request_id`）返回同一 job。可以用 `GET /api/jobs/{id}` 跟踪，按 job 取消只停止该 job，重启后记录保留（运行中的变为 `interrupted`）。辅助应用附加 ID，回复丢失时按 ID 搜索，跟踪 job，按 job 取消，并能"重连"到已保存的 job。真机确认。
- **H6 结果**（2026-12-03，附录 A.18）：辅助应用成为 `H3 Prompt Studio.app`（4.0 MB，仅链接系统库，无 Python 或外部运行时），带内置工作进程签名并公证。工作进程和 H3MacPi 用 `flock` 争用 `gpu.lock`，一方使用 GPU 时另一方不启动（崩溃时内核释放）。工作进程在最后一次使用 5 分钟后退出。在 24 GB M5 上，"4B 写 → 停止 → 用标准编码器生成 5 秒视频"运行 3 次无失败，swap 从 0.92 增至 1.27 GiB 且未持续增长。第一版的标准 LLM 定为 4B。
- **尚未确认**：4B/2B 的增强质量（在生成视频上比较）、是否量化、分发许可证。把 4B 作为首个候选、提前 L0–L2、4,096 上下文、每案例 60 秒、90% 格式通过率是提案，不是已定规格。

## 10. 要加入应用的 API（未来提案）

v0.13.1 中也没有。在单独的 PR 和发布中逐步加入，以免阻塞第一版。权重位置和清单现在可从 v0.13.1 的 `GET /api/text-encoders` 获得（§2.7），因此不需要为此新增 API。

| 提案 API | 职责和设计条件 |
|---|---|
| `GET /api/capabilities` | 以机器可判定的形式返回 API 版本、应用版本、可用端点、各模型约束和可用功能。**还返回各编码器的任务约束（§2.7）以及视频模型是否实际拥有标准编码器（32B）**（2026-11-26 版本还包括权重位置和清单，但 v0.13.1 的 `GET /api/text-encoders` 返回它们） |
| `POST /api/validate` | 无副作用地校验生成请求，返回规范化设置、警告和内存估算。不生成、不选择模型、不改变 LoRA |
| `POST /api/draft` | 把校验后的请求回填到表单。不开始生成。按版本检测冲突，失败时不改变任何内容 |
| `POST /api/generate` 和 `GET /api/jobs/{id}` 的扩展 | 记录请求方 ID、job ID、状态、目标和结果。保持与当前客户端的兼容性 |
| 按 job 取消 | 只停止该 job，不影响其他 |
| GPU 预留与释放 | 跨进程互斥，随后是所有窗口和 GPU 工作。决定所有者、过期、失效和崩溃恢复 |

- 先做 `capabilities`、`validate`、`draft`。当前实现混合了读取、表单改变和生成启动（§2.4），因此按类型化读取、无副作用校验、原子回填、生成启动的顺序分离。用回归测试保护当前 `/api/generate` 的默认值、错误和生成行为。
- 任务管理把请求方 ID 绑定到项目和请求哈希，对相同 ID 和相同请求的重发返回同一 job。拒绝相同 ID 的不同请求。决定重启后的状态、保留期以及接受和记录的原子性。不要假设仅添加 ID 就能防止重复生成。
- 2026-12-03：`capabilities`、`validate` 和 `draft` 在 H4 加入，jobs（`POST /api/generate` 扩展、`GET /api/jobs`、按 job 取消）在 H5 加入（附录 A.16 和 A.17）。GPU 预留和释放在 H6 不是作为 API，而是作为文件锁（`flock`）加入（附录 A.18）。所有者从工作进程的写入可知，不设过期，崩溃时内核释放。

## 11. 阶段与完成标准（分支为 prompt-hN）

不决定日期或发布号。按完成标准推进。保留 H0–H7 编号，2026-11-30 在 H0 之后立即加入本地 LLM 验证 L0–L2（分支为 prompt-lN）。L0–L2 可以与 H1 和 H2 并行推进，但不要把自研推理是否可行推迟到 H6。在通过质量和内存门之前，不决定发布版的标准模型。

| 阶段 | 内容 | 完成标准 |
|---|---|---|
| H0 | **保留现有结果。** 保留 Phase 0 工具、记录和模板，并把本方案作为当前方针。2026-11-30：把基线改为 v0.13.1，并确认 prompt-p0（包括 `f0b707d`）、main 和 v0.13.1 的关系 | 能复现已评估的条件（不要求重建 40 个视频）。本方案显示当前方针。不改变无关差异 |
| L0 | **确认共享和能力。** 检查 4B/2B 张量列表、配置、聊天模板和清单。在参考环境（transformers）中让 4B/2B/9B 写普通文本并比较增强质量 | 确认无需获取额外模型即可使用的权重，并找出缺失的小文件。记录 2B/4B/9B 的格式通过率和忠实度 |
| L1 | **自研 4B/2B 生成。** C/Metal 中全部层、最终 norm、共享嵌入投影、prefill/decode、KV cache、贪心 | 通过 logits 和贪心输出与参考实现的比较。不同输入长度的 prefill 和逐 token decode 一致。应用的 H3 回归测试通过 |
| L2 | **工作进程和测量。** 加载、取消、退出、权重常驻、短结构化输出、24 GB 独立测量、token/秒 | 代表性文本增强成功，并记录内存释放和时间。以每案例 60 秒为暂定目标；未达到则考虑优化、2B 或与外部端点比较 |
| H1 | **独立应用骨架。** 独立 Swift 包、StudioCore、PlanStore、模板、共享模型发现、模拟 LLM、外部 LLM 连接、原文/采用/发送版本。在 L2 后连接自研端点 | 不启动应用即可进行图像/视频增强、编辑、保存、恢复和复制。损坏的 JSON 不会丢失原文。L2 后把用已准备模型的本地增强加入验收 |
| H2 | **一次一个生成。** H3 API 客户端、认证、生成 `text_encoder` 的分别选择、模型和编码器约束、生成前确认、结果匹配、错误处理 | 用 v0.13.1，分别用标准编码器和轻量编码器至少各执行一次 T2I 和 T2V，并匹配采用版本、发送内容和结果。能通过 4B/2B LLM 增强。遵守 P-H3-Image 等约束。不改变应用 |
| H3 | **片段制作计划。** 设置、场景、片段编辑、时长计算、素材解析、转换为自定义片段、分镜文件导出、各编码器约束 | 创建并编辑约 3 个混合续写和切点的片段计划，素材可用时用标准编码器通过 API 生成。使用轻量编码器时不发送相同请求；显示独立镜头或保存。能保存并恢复 |
| H4 | **改进应用集成。** 向应用加入 `capabilities`、`validate` 和 `draft`，并让辅助应用使用它们 | 校验无副作用。回填不启动生成，失败时表单不变。能判断标准编码器是否存在以及各任务约束 |
| H5 | **长执行和历史。** Job ID、请求方 ID、重连、按 job 取消、依赖、比较队列 | 即使连接断开或应用重启，也保留 job 映射，防止重复生成和错误取消 |
| H6 | **本地运行的发布版。** 仅在需要时运行的 LLM 工作进程（在与应用引擎相同的自研实现上运行与应用共享的 Qwen。不使用 llama.cpp 或 MLX。4B/2B 已由 L1/L2 实现。需要时加入 9B 和图像输入。§9.5、§9.6）、跨进程互斥、24 GB 端到端测量、签名和公证、模型管理 | 无需 Python 或外部推理运行时即可启动，模型准备后无需网络即可运行。确认模型共享、顺序生成和恢复。按质量和性能决定第一版标准模型 |
| H7 | **进阶。** 用能读图像的 LLM 读取最后一帧、角色素材一致性、编辑独立镜头、任意重连、强化 9B | 用实际生成结果逐项评估，不要与现有链式生成混淆。视频合并和续写的轻量编码器支持是单独问题 |

- **第一个单元是 H0+L0，然后 L1（自研 4B/2B）和 H1 骨架并行。**（2026-11-25 版本为 H0–H2。）保留用外部 LLM 复现 Phase 0 的状态。从 H1 起准备 H3 及以后所需的数据类型（片段、素材、共享设置、版本），但不要先构建界面或复杂执行功能。把 H2 作为不改变应用的 MVP，把 H3 作为片段组装的下一个里程碑。在引入 GPU 协调的 H6 之前，不要声称同时运行安全。
- 评估（§12.2、§12.4）与阶段并行推进。

**工作顺序**（2026-11-30 重写。加入 L0–L2，基线改为 v0.13.1）：

1. 在 Git 中确认 prompt-p0 的 `f0b707d`、v0.13.1 和 main 的关系，保留 Phase 0 和附录。不要触碰无关的 `promo/` 等。不要混入密钥（H0）。
2. 把本方案作为当前方针。不删除 Phase 0 记录（H0）。
3. 基于 v0.13.1 的 `TextEncoderCatalog.swift`、`TextEncoderSetup.swift`、`GenerationViewModel+API.swift` 和 `GenerationViewModel+Images.swift`，为共享权重发现和编码器约束创建测试。用现有 API 构建第一版生成集成。
4. L0：比较 safetensors 头与配置，完全不改变本地 4B/2B 文件。列出聊天模板和预处理设置中缺失的内容。在参考环境中让 4B/2B/9B 写相同评估案例，并评估标准候选（§12.4 的 R1）。
5. L1：加入专用 C/Metal LLM 命令（暂定 `h3_llm_worker`）。从纯文本 Qwen3-VL 4B/2B 开始：全部层、最终 norm、共享嵌入投影、贪心、KV cache。比较参考 logits 和 token，不改变返回中间特征的当前编码器路径。提取代码后运行回归测试。9B decode 和图像输入是单独单元。
6. L2：在 24 GB Mac 上测量长 prefill、decode token/秒、内存、取消、进程退出和首次/后续加载。缩短并切分 LLM 模板。不要把"把编码器模型当作读取方时的性能"与"逐 token LLM 生成的性能"混在一起。
7. H1：构建独立 SwiftUI 应用、数据类型、计划保存、模拟/外部端点、共享模型发现，并连接 L2 工作进程。分离原文、采用和发送版本。
8. H2：构建 v0.13.1 的类型化 API 客户端、生成 `text_encoder`、图像和视频约束、发送前确认、结果匹配。在专用命名测试项目中分别用标准编码器和轻量编码器确认 T2I 和 T2V。不要触碰日常使用的项目。
9. H3：构建片段规划、共享和片段文本、时长、素材以及使用标准编码器的自定义片段。仅轻量模型时，不要自动切换；显示独立镜头创建或保存。之后遵循阶段表。
10. 每个阶段记录变更文件、提交和分支、执行的测试、未确认项、测量值和回归。未经许可不要在用户的 Mac 上开始生成测试，并确认不与其他生成或测量竞争。不要把未执行的测试标记为成功。

**L0–L2 验收标准**（2026-11-30）：

- 能确认本地 4B/2B 的正确权重位置、修订和所需文件。不读取或修改 H3 映射键或 LoRA。
- 能用全部层生成 4B/2B 的普通聊天输出。用相同分词器、聊天模板和设置，与参考实现比较 logits 和贪心输出。允许误差由基线测量决定。decode 在长上下文和多 token 下工作。
- 运行应用 H3 条件路径（映射键、standard、9B）的回归测试。选择 4B 4 层键不会增加 LLM 模型类型。
- 在 24 GB 上确认应用停止时的独立测量、完成后的内存释放和异常终止。与 H3 组合时遵循顺序，在没有 GPU 互斥的阶段不要声称同时运行安全。
- 不要求外部云，保存并复现增强结果。文本质量不足时，重新选择模型或模板。

**H2/H3 验收标准**：

- 独立应用启动，即使应用未运行也能增强、保存和复制。
- 处理外部 LLM 的正确响应、损坏响应和取消，不破坏采用版本。
- 使用中文输入时，确认招牌文字、数量和对白保留。
- 连接 H3MacPi v0.13.1，区分 API 开启/关闭和认证错误。在图像和视频请求中显式指定 `text_encoder`，并获取 4B/2B/9B 的设置状态。
- 确认目标项目和要使用的条件后，执行 T2I 和 T2V，并把所用模型、项目和结果绑定到正确的制作计划。
- 使用轻量编码器时，不发送续写、链式生成、参考视频/音频、音频指定或 P-H3-Image 请求。还要测试标准编码器缺失时的引导。
- 创建并编辑约 3 个片段的计划，并在有标准编码器的环境中生成连接视频。与轻量编码器可创建的独立镜头区分。
- 不自动重发未知的生成请求，未经许可不停止他人或其他窗口的工作。
- 不在日志、制作计划或同步文件夹中写入 token 或云 API 密钥。
- 不改变 H3MacPi 的生成引擎、项目格式、生成界面或发布构建。新增应用 API 是后续 PR。

## 12. 测试与评估

### 12.1 软件测试

| 类型 | 必须包含 |
|---|---|
| 数据 | Codable 往返、`schemaVersion`、未知版本、保存失败、采用版本与候选的独立性、稳定 ID |
| LLM 输出 | 有效 JSON、损坏 JSON、缺失字段、类型差异、过长、未知素材、固定文本被改写、取消 |
| 提示词转换 | 原文和锁定约束保留、共享与片段的实际拼接、图像参考顺序 |
| API 客户端（模拟） | 200、202、400、401、403、404、409、连接拒绝、超时、token 重读、损坏响应、日志中无秘密 |
| 模型约束 | 普通 H3、HyperFlow 4/6/8、pi-H3 2/4、LoRA 兼容性、切换正在使用的模型、能否图像编辑。所有轻量编码器拒绝续写、链式生成、音频指定和参考视频/音频。P-H3-Image 仅 `standard` |
| 模型共享 | 两个 4B 选项指向同一仓库和修订。不把映射键当作 LLM 读取。清单不匹配、移动、设置进行中。`standard` 的 `ready` 不保证 32B 存在。只读 |
| 自研推理 | 4B/2B 全部层和共享投影、聊天模板、分词器往返、prefill 与 decode 比较、贪心一致、结束 token、输出限制、KV 限制、取消、退出、应用 H3 无回归 |
| 片段 | 3–15 秒、帧取整、22 帧重叠、切点、未解决首图、参考和音频条件、重排和 `stale` |
| 执行安全 | `202` 后断开、不重发接受状态未知的 `POST`、项目切换、并发操作、多个结果候选、防止错误取消 |
| 真机 | 图像生成、视频生成、I2V、图像编辑和 Ref2VA（如果模型存在）、续写、自定义片段和结果匹配 |
| 内存 | 结束工作进程后的资源、多窗口竞争、取消/崩溃后释放、连续生成 |
| 发布 | 签名应用启动、初始权限、模型准备后离线、模型和模板许可证显示 |

- 把不运行应用的单元测试与真机集成测试分开。不要通过 MVP 不支持的功能。改变应用的阶段，按通常程序运行当前 Swift 测试、引擎回归测试和本地化检查。
- **真机测试和生成评估在不与其他测量争抢 GPU 时进行。** 开始前广泛检查运行中的进程（`generate.py`、`caffeinate`、`app_status.sh`、H3MacPi）。

### 12.2 Phase 0 追加评估

对因素排序，以便在限制追加生成的同时分离有效因素。

| 编号 | 内容 | 大致规模 |
|---|---|---|
| E1 | 通过带音频的完整视频评估现有 40 个视频。特别是 t03、t06、t10 的对白、运动连续性、环境声和未请求的音乐。人工观看 | 无生成 |
| E2 | 对同样的 10 个案例加入"仅翻译"。相同 20 步、尺寸、seed、模型。记录应用版本差异是否重要，必要时用同一版本重建对照 | 10 个视频，约 1.5 小时 |
| E3 | 比较只符合格式而不添加信息的版本，以及内容相同的自然语言文本，与 Context-IR 对照，尽可能分离英文翻译、细节和格式的效应 | 未定 |
| E4 | 比较完整官方指南与短版本。保留模板哈希、LLM、量化、输入/输出 token 和增强时间 | 30 个视频（Minimal、Standard、Creative） |
| E5 | I2V 和续写生成各约 10 个案例。片段另行评估共享与片段文本的组合 | 未定（需要输入图像） |
| E6 | 增加 seed 和主体。不要把 pi-H3（2/4 步）或 HyperFlow 与 20 步 H3 混在一起；按模型和适配器分别评估 | 未定 |
| E7 | 图像使用官方 PE 可作为基线候选的配置，确认通用 LLM 与模板的差异。分离编辑和 T2I | 未定 |

- 用相同输入和相同生成设置比较，尽可能隐藏条件名判定。完整播放短视频，不要仅凭帧判定运动和音频。
- 不要把生成的视频放入 Git。保留代码、模板、案例、条件和文件映射表，把视频作为 `~/H3MacPi-models/prompt-p0/` 下的本地素材（不要把路径写死在代码中）。

### 12.3 指标

| 指标 | 关注点 |
|---|---|
| 符合指令 | 主体、数量、颜色、地点、画面文字和对白是否保留 |
| 图像质量 | 图像质量、构图、崩坏、未请求的发明 |
| 视频质量 | 运动是否完成、自然度、时间一致性、镜头转换、音频和口型同步 |
| 计划质量 | 故事情节、角色/服装/风格一致性、连接自然度、总时长 |
| 可用性 | 增强候选的采用率、手动编辑量、重新生成次数、操作负担 |
| 性能 | LLM 加载/增强/退出、H3 生成、总时间、峰值内存、失败率 |

是否把 Standard 作为正式默认值，将综合符合指令、不过度发明、视频和音频以及耗时决定。对没有改善的任务类型，允许选择原文或仅翻译。

### 12.4 分离写入方和读取方的评估（2026-11-30）

使用轻量编码器后，生成结果会同时随写提示词的 LLM（写入方）和读提示词的文本编码器（读取方）变化。分别比较两者。所附方案中称为 A–F 的部分（为避免与附录 A、B 混淆，重命名为 R1–R6）。

- 保留先前的 40 个视频（10 个案例 × 4 种条件，原文 2/10，Minimal 9/10，Standard 9/10，Creative 10/10，5 帧判定，1 个 seed，音频未确认）。在 v0.13.1 中比较其他条件时，不要把应用版本差异与编码器差异混在一起（必要时用同一版本重建对照）。

| 编号 | 条件 | 目的 |
|---|---|---|
| R1 仅文本 | 复用 Phase 0 的 20 个案例。保存的 Claude 结果、4B、2B、9B、忠实翻译。还比较完整文本和短指令 | 无需生成，成本低；校验格式、原文、画面文字、对白、数量、过度发明。不要把倾向于丢失明确指定条件的候选推进到生成测试 |
| R2 读取方效应 | 相同采用提示词、相同 v0.13.1、DiT、seed、尺寸和步数，比较 `standard`、4B（1 层）、4B（4 层）、2B 和 9B 系 | 分离读取方效应。把 9B 的字符版和读音标注版对白作为单独条件，并用实际音频确认 |
| R3 写入方效应 | 固定生成编码器，比较原文、翻译、保存的 Claude 结果和 4B/2B/9B 的采用候选 | 分离语言、写入方和格式效应。记录固定模板和信息量 |
| R4 组合 | 把 R2/R3 中 2–3 个有希望的条件与少量案例和多个 seed 交叉 | 确认"使用与读取方相同的 LLM 特别有利"的假设（不要仅因权重相同就假定有利） |
| R5 图像与参考 | T2I、I2V 和图像编辑，每任务少量进行。是否忠实于图像参考、人数、编辑目标是否保留 | 映射键主要在文本上匹配，因此单独测量图像侧质量 |
| R6 片段 | 用 4B/2B/9B 创建 3–5 个场景计划，并用标准编码器生成连接视频 | 确认小 LLM 的长情节一致性、共享和片段文本、音频和长度、与参考素材的对应 |

- 初始选择以 R1（文本）为中心。**暂定通过条件**：保留明确指定的文本、数字和对白，以及匹配 API schema，是强制要求。目标首次尝试 90% 以上匹配模板格式，并只接受修正一次后匹配的（否则回退原文）。此数字是新提案，尚未测量。
- 采用 4B/2B/9B 中的哪个，由图像质量、忠实度、视频通看评估、实际音频和 24 GB 上的性能决定。**不要先把 4B 定为标准。**
- **R2 结果**（2026-12-03，附录 A.19）：用 5 个读取方生成相同的 10 个采用提示词（52 个视频）。10 个案例中视觉情节、主体、数量和镜头拆分均不随读取方变化，**唯一差异是画面上的字符**（t04 的招牌"咖啡 月光"：只有 standard 能读，所有轻量选项都弄坏"咖啡"，9B 也弄坏"月光"）。生成时间也不随读取方变化。用户听了对白（2026-12-04）：音色随读取方变化，没有听不懂的对白。9B 的误读在 t03 通过读音标注修复，但 t06 没有。2B 在 t06 中误读最少。能正确用法语发音说 t10 的 "Bon appétit!" 的是 4B（4 层）。

## 13. 风险与未确认项

| 风险 | 缓解 |
|---|---|
| LLM 改变明确指定的条件 | 把锁定约束放在单独项中，校验并检查差异 |
| 过度扩展短文本并破坏运动 | 与长度和级别匹配的模板，在生成结果上比较 |
| 针对错误的 API 对端或覆盖 | 确认项目路径和模型，生成前显示。不直接编辑应用内部文件 |
| 重复生成、结果不匹配 | MVP 一次发送一个并匹配；未知则停止。在 job ID 和幂等性之后正式自动化 |
| 24 GB 内存不足 | 串行处理、工作进程退出、另一台机器、测量、GPU 工作互斥协调 |
| API 变更 | 把测试固定到 v0.13.1、类型化客户端、后续 `capabilities` |
| 修改或破坏共享权重 | 只读、用清单验证、自定义缓存放在单独位置。不要把 H3 映射键、投影或 LoRA 用于文本生成 |
| 轻量编码器无法生成连接视频 | 分离写入 LLM 和生成编码器。standard 缺失时说明，让用户选择独立镜头或保存 |
| 2B/4B 缺乏指令理解和结构化能力 | 分解为小任务、在应用中组装固定字段、格式校验、与 9B 和外部端点比较 |
| 自研 decode 慢 | 测量 KV cache、权重常驻和矩阵-向量积。不要每个 token 重读所有层 |
| 模型和模板使用条款 | 发布前确认许可证、再分发条款、商标声明和地区限制。不要无条件捆绑官方 PE 等 |
| 文件访问和秘密泄露 | 仅用户选择的素材、路径校验、默认本地、隐藏 token 和密钥 |
| 构图与实际视频不符 | 分离计划状态和实际生成状态，显示下游依赖。用能读图像的 LLM 确认属于后续阶段 |

未确认项：

- **辅助应用是否可以获取并保存视频指南**（MiniMax H3 社区许可证下 Documentation 的处理）。在 H1 添加模板前阅读许可证文本。
- **续写片段没有官方写法。** H3MacPi 的续写是 latent 锁定，与 Ref2VA 的 `video continuation` 机制不同（E5）。
- **中文摘要和英文正文可能不一致。** 在界面说明摘要只是确认辅助，生成使用英文正文。
- 轻量 LLM（7B–14B 级）能否稳定写 Context-IR。Phase 0 使用 Claude API，因此那些结果不能说明轻量模型的能力。先用发布版中的 Qwen3.5-9B 确认（§9.5）。即使在自研生成可用之前，也可以在参考环境（transformers）中检查相同权重。2026-11-30：确认顺序为 4B → 2B → 9B（L0、§12.4 的 R1）。更小的 4B/2B 能否遵循格式更不确定。
- 可用于开发的现有 OpenAI 兼容 LLM 环境（MLX/vLLM、另一台机器）。与用户确认使用哪个。

## 14. 第一版不包含的内容

- 专有图像/视频推理引擎、任意视频编辑时间线、语音合成、跨多个 GPU 的自动分发。
- 直接编辑 H3MacPi 内部数据（`project.json`、记录、latent 文件）。
- 再分发官方 PE 模型。
- 改变应用引擎（在引擎内运行 32B 的方案在 §9.3 暂缓）。LLM 工作进程是由与应用共享的源码构建的独立可执行文件，不改变应用的 H3 生成路径（§9.6）。
- 自动把原文或参考图像发送到外部云。Ollama。
- 对输入或增强结果进行内容审核。

必要性和可行性将在后续阶段评估。

## 附录 A. 进展

附录内的章节号和行号指撰写时的版本。

### A.0 2026-11-20 方案创建

对照官方发行版和 H3MacPi 的当前状态审查了原始提案。未改变代码。

### A.1 2026-11-21 方针变更与权重确认

按用户指示（附录 C），重写为在引擎内运行 LLM 的方案。从 main（7addaf8）创建分支 prompt-p0。未改变代码。确认（§2.5 的依据）：

- 比较了 MiniMaxAI/MiniMax-H3 的 `text_encoder/` 与 Hugging Face 列表中 Qwen/Qwen3-VL-32B-Instruct 的 23 个文件 SHA-256。只有 `tokenizer_config.json` 不同。`FL2VA/text_encoder/` 和 `Ref2VA/text_encoder/` 相同。
- 两个 `config.json` 中的 `num_hidden_layers` 均为 64。
- 开发机 `FL2VA/text_encoder/model.gguf`（18,218,065,024 字节，从 `qwen3vl_32b_minimax_h3-Q4_K_M.gguf` 导入）的张量表：语言层 0–49，其余只有 `model.embed_tokens.weight` 和视觉塔。没有最终 norm 或输出层。
- `qwen3vl_32b_minimax_h3_int8_convrot.safetensors` 的元数据：`{"num_hidden_layers": 50, "output": "unnormalized_hidden_after_layer_50"}`。
- 从 64 层 Q4_K_M 的张量表（19,762,150,208 字节）计算的大小：层 0–49 13.494 GiB，层 50–63 3.904 GiB，`output.weight` 0.594 GiB（Q6_K），`token_embd.weight` 0.408 GiB。此文件的 SHA-256 为 `8994ad7a…`，与 Qwen 官方 `Qwen3VL-32B-Instruct-Q4_K_M.gguf`（19,762,150,432 字节，`5cf0136e…`）不同。
- P-H3-Image 的 BF16 文本编码器：有 36 层和 `model.language_model.norm.weight`，但没有 `lm_head`。

### A.2 2026-11-21 Phase 0（文本阶段）：让 Claude API 写并校验格式

用 `tools/prompt_phase0/enhance.py`，让 Claude API（`claude-opus-5-5`，effort medium，以 JSON schema 输出 4 项）写 120 个案例：20 个案例 × 3 个级别 × 2 种指令类型（full：官方指南 + 附录，short：我们的短指令 + 附录）。组装和校验按 §3.5 由脚本完成。结果在 `~/H3MacPi-models/prompt-p0/text/`。**尚未进行视频生成。**

| 指令 | 级别 | 通过全部检查 | 镜头数 | 音乐 N/A | 平均提示词字符数 | 每案例平均时间 |
|---|---|---:|---|---:|---:|---:|
| full | Minimal | 20 / 20 | 全部 1 | 20 / 20 | 726 | 4.5 秒 |
| full | Standard | 20 / 20 | 19 个 1，1 个 2 | 4 / 20 | 1,336 | 7.1 秒 |
| full | Creative | 19 / 20 | 5 个 1，12 个 2，3 个 3 | 0 / 20 | 1,574 | 8.7 秒 |
| short | Minimal | 20 / 20 | 全部 1 | 20 / 20 | 601 | 4.1 秒 |
| short | Standard | 20 / 20 | 全部 1 | 20 / 20 | 1,260 | 7.6 秒 |
| short | Creative | 20 / 20 | 9 个 1，9 个 2，2 个 3 | 0 / 20 | 1,647 | 11.0 秒 |

- 唯一失败（full、t01、Creative）是中文摘要为空。三个提示词字段正确。JSON schema 无法约束"非空"，因此需要应用侧校验。
- 有对白的 4 个案例（5 行对白）和有画面文字的 1 个案例在每个条件下都逐字包含原文。切点时间均为单调递增且在秒数内。
- 级别按预期分离。Minimal 为一个镜头且无音乐；Creative 有镜头拆分和音乐。
- **指令差异**：full 写了说话人声音的描述（`the teenage boy with a soft, slightly hesitant voice (S1)`），并在 Standard 中也添加音乐，共 16 个案例。short 在 Standard 中不添加音乐。格式通过率没有差异。
- 对 I2VA 和 FL2VA，即使不展示图像，也只写运动、镜头和音频，不描述外观（`the person shown in <Picture 1> remains in the same position and setting`）。
- 指令长度（Claude 分词器）：full 6,760 token，short 2,024 token。使用 Qwen 分词器的长度另行测量。
- 成本：指令从缓存读取（full 135,200 token × 3 个级别）。输出合计约 68,000 token。总计不到 2 美元。
- 读取并检查了 5 个案例（t09、t06、i01、f01、t04）。数量、颜色、对白、招牌文字和构图规格均保留。尚未确认所有案例都保留。
- **此结果表明的是：如果写入方是强模型，§3.5 的组装和校验成立**。它不表明 32B 能以同样方式写（Phase 3）。

### A.3 2026-11-21 变基到 v0.11.0 并开始 Phase 0（生成阶段）

- 把分支 prompt-p0 变基到 main（f54a9f8，v0.11.0）（只有方案的 2 个提交在其上）。对照 v0.11.0 检查正文行号，修正了 3 个偏移（`H3Engine.swift:509`、`src/core/h3_plan.h:56`、`src/model/h3_text_encoder.c:20`）。其余保持同一行。
- v0.11.0 的文本编码器有 `TEXT_STOCK_VOCAB = 151669`，经过文本投影的路径拒绝 H3 标签 ID。与 §3.4 的"不要让它产生 151,669 及以上的 ID"是同一界限。
- 生成时，`tools/prompt_phase0/generate.py` 用 `POST /api/generate` 请求运行中的 H3MacPi（release 0.11.0 (41)，`/Applications/H3MacPi.app`）。固定条件：模型 "MiniMax-H3 GGUF"、`landscape-medium`（672×384）、20 步、`speed_mode` 为 `quality`、无 LoRA、seed 20261121。增强提示词为 A.2 的 full（官方指南 + 附录）。
- 视频创建在比较项目 `~/H3MacPi-models/prompt-p0/project/prompt-p0`，`<case>_<condition>.mp4`、记录 JSON 和用于并排查看的 `index.html` 放在 `~/H3MacPi-models/prompt-p0/gen/full/`。
- 第一个视频（t01，原文，5 秒）耗时 388 秒。10 个 T2VA 案例 × 4 种条件（原文、Minimal、Standard、Creative）的 40 个视频按总时长预计需 5–6 小时（比最初估计的约 3 小时更长）。
- 结果见 A.4。10 个 I2VA 和 FL2VA 案例需要输入图像，因此稍后进行。

### A.4 2026-11-22 Phase 0（生成阶段）：10 个 T2VA 案例 × 4 种条件的结果

在 A.3 的条件下生成 40 个视频（20:31–02:40，总生成时间 6.1 小时，无失败）。视频和记录在 `~/H3MacPi-models/prompt-p0/gen/full/`，并排页面为同一位置的 `index.html`。

**下表通过查看从每个视频等间隔提取的 5 帧填写。** 视频未完整观看。**音频（对白、环境声、音乐）未检查。** 只有一个 seed。

| 案例 | 请求 | 原文 | Minimal | Standard | Creative |
|---|---|---|---|---|---|
| t01 | 一个豹头战士在森林中站起 | × 只有面部特写。没有森林，动漫风格 | ○ | ○ | ○（3 个镜头） |
| t02 | 雨夜路口，一个拿红伞的女人回头 | △ 一个拿红伞的女孩。没有路口，动漫风格 | ○ | ○ | ○（2 个镜头） |
| t03 | 祖母在厨房端上饺子汤（对白） | × 两个年轻女子在传统房间的低桌旁 | ○（写了实拍，但图像是动漫风格） | ○ | ○ |
| t04 | 招牌"咖啡 月光"，店主从门里出现 | × 纸招牌上的字符崩坏。没有门或店主 | ○ | ○ | ○ |
| t05 | 从低角度跟随一只在海滩上奔跑的柴犬 | × 室内的一人和一只狗 | ○ | ○ | ○ |
| t06 | 两个高中生在屋顶谈话（对白） | × 像会议室的地方里的成年人 | ○ | ○ | ○ |
| t07 | 宇航员从窗户俯视地球，缓慢拉远 | △ 窗户、地球和拉远都有。没有宇航员 | ○ | △ 宇航员似乎在窗外 | ○（添加了切到外景的镜头） |
| t08 | 动漫风格，一个女孩骑着自行车沿樱花树列前行 | ○ | ○ | ○ | ○ |
| t09 | 三个蓝气球和一个黄气球升入灰色天空 | × 一个蓝、一个黄稍后出现 | × 两个蓝、一个黄 | ○ | ○ |
| t10 | 烹饪节目风格，厨师翻炒米饭（对白） | ○ | ○ | ○ | ○ |
| | 符合请求（○） | 2 / 10 | 9 / 10 | 9 / 10 | 10 / 10 |

- **用中文原文（1–2 句）原样时，10 个案例中有 6 个生成的图像与请求不同。** 地点和人物互换（t03、t05、t06），数量不匹配（t09），出现未要求的动漫风格（t01、t02、t04）。三个增强条件基本符合请求。
- 招牌文字（t04）：三个增强条件都让"月光"可读。"咖啡"在 Standard 和 Creative 中可读，在 Minimal 中较小且不确定（672×384）。原文有"喝月光"这样的崩坏字符。
- Minimal 丢失了数量规格（t09。提示词写 `Three blue balloons and one yellow balloon`）。Standard 和 Creative 匹配。只有一个 seed，不能断言 Minimal 不擅长数量。
- Creative 的镜头拆分（2–3 个镜头）实际偏离了所写时间。
- **时间**：每视频平均原文 531 秒、Minimal 550 秒、Standard 560 秒、Creative 557 秒。提示词从 30 字符增长到约 1,400 字符，使生成延长 4–5%。
- **此比较未分离的内容**：原文是中文，增强是英文 Context-IR。**这 4 种条件无法判断效应来自英文还是格式。** 加入只把原文翻译为英文的条件即可分离（10 个视频，约 1.5 小时）。
- **尚未决定**（§4 的 Phase 0 完成标准）：采用和默认级别将在用户查看视频和音频后决定。生成中指令长度（full vs short）的比较、10 个 I2VA/FL2VA 案例以及续写片段的写法尚未开始。


### A.5 2026-11-25 重写为独立应用

- 按用户提供的《H3 Prompt Studio（暂定名）实现方案》（2026-11-25）重写正文（§1–§14）。保留进展（附录 A）和先前方针变更（附录 B、C），未删除。主要变更见附录 D。
- 对照 v0.12.2 标签源码和 `docs/API.md` 检查了该方案关于 API 的说明（§2.4）。以下一致：步数 2–40、HyperFlow 和 pi-H3 约束、`H3_API_PORT`、`/api/window/show`、`/api/preview`、`/api/models/detail`、`/api/models/select` 的存在、没有 job ID、自定义片段与 v0.11.0 相同、续写和切点条件、音频 `none` 的含义、向上取整到 `5 + 17k`、`chainClipPrompt` 中的 `\n\n`，以及 `/api/generate` 可能在返回 `400` 前改变表单。此外，确认应用的编辑界面能加载分镜文件，并把它作为不生成而交接的手段（§6）。
- 未改变代码。分支 prompt-p0 在 main（f54a9f8，v0.11.0）之上，尚未变基到 v0.12.2。除方案的 2 个提交外，此分支还带有其他工作的应用修复（75c371d，预览的 "Show in Finder" 按钮）。
- 生成评估（§12.2 的 E2 等）将在另一个会话的测量（`app_status.sh`，端口 8421）完成后进行。

### A.6 2026-11-26 计划使用与应用轻量编码器相同的 Qwen3.5-9B

- 按用户提供的两项调查（关于给 Qwen3.5-9B 添加 H3 投影和 LoRA 以替换 32B 编码器的发行版），创建应用侧方案 `plans/QWEN35_ENCODER_PLAN.md`。条件是该 9B 的权重可供辅助应用用于文本生成。
- 用户决定（同日）：不把共享格式做成 MLX 版本。本方案也体现此点。推进应用方案的 Q0。
- 加入本方案：§9.5（新增）、§9.1 的 llama.cpp 和 MLX 行、§9.3 的一项、§10 的 `capabilities` 行、§11 的 H6 行、§13 的一项。H0–H5 的内容和顺序不变。
- 2026-11-20 版本是"捆绑 llama.cpp 的 `llama-server` 作为子进程并默认使用 Qwen3.5-9B"的方案（附录 C）。本方案接近它，但不同在于与应用共享权重，以及应用引擎把同一 9B 作为编码器读取。
- **同日用户更正。** "不要做成 MLX 版本"意思是"参考 `mlx-swift-lm` 实现独立实现"，并且也不要让辅助应用使用 llama.cpp。据此修订 §9.1 的表（加入自研实现行，把嵌入 llama.cpp 和 MLX 改为"不采用"）、§9.3 的 2026-11-26 项、§9.5 的角色/运行时/格式/未确认项、§11 的 H6 和 §13。2026-11-25 版本的"llama.cpp/MLX 作为发布版工作进程候选"（附录 D）在此撤回。外部端点（OpenAI 兼容服务器、Claude API）的处理不变。
- 未改变代码。辅助应用尚未实现。

### A.7 2026-11-30 为 v0.13.1 和映射键修订

- 基于用户提供的《H3 Prompt Studio（暂定名）实现方案 —— PK 兼容修订版》（基线 v0.13.1，2026-11-30）。该方案是在阅读本方案的 v0.13.1 版本（blob `3c8b54c9`）和 `f0b707d` 版本（blob `d85a3f1f`）后写的。本地确认本方案当前 blob 为 `3c8b54c9`，在 main、v0.13.1 和 prompt-p0 上相同。
- **分支**：prompt-p0 位于 `df9e6c2`（记录轻量编码器方案的提交），是 main（`22d7642`）的祖先，落后 main 77 个提交。prompt-p0 没有独有提交（`f0b707d` 和 `75c371d` 都在 main 中）。main 比 v0.13.1 标签（`e5d7f5a`）早一个提交，差异仅为版本号提交。按用户指示，把 prompt-p0 快进到 v0.13.1 标签，并在其上提交此修订（H0 基线变更）。
- **确认**（§2.4、§2.7）：从 v0.12.2 到 v0.13.1 有 73 个提交。轻量编码器选项和 ID、权重大小（4B 8.88 GB、2B 4.26 GB、9B 19.31 GB、9B 4-bit 5.95 GB、键合计 0.30 GB、9B 投影和 LoRA 0.53 GB）、位置和清单、`GET /api/text-encoders` 和 `POST /api/text-encoders/setup`、省略 `text_encoder` 即 `standard`、轻量编码器禁止续写/链式生成/自定义片段/音频指定、P-H3-Image 仅 standard、`standard` 的 `ready` 始终为 true。§2.4 的 v0.12.2 各项在 v0.13.1 中未变，行号更新为 v0.13.1（`h3_image.c` 363→371，`GenerationViewModel+API.swift` 1349→1402，`H3Engine.swift` 326→341）。
- **用本地文件确认**：4B（NAS 备份）和 2B（`~/H3MacPi-models/release-0.13.1-te/`）的配置（36 层/2560，28 层/2048，8 个 KV 头，头宽 128）、`tie_word_embeddings` 为 true 且无 `lm_head`、最终 norm 存在、聊天模板在 `tokenizer_config.json` 中。应用默认位置（`~/Library/Application Support/H3MacPi/TextEncoders/`）目前没有轻量编码器。L0 的其余部分是如何处理 `generation_config.json` 和图像预处理设置。
- **本方案新增/修正**：开头、§1.2（新增 3、6、9）、§2.4（基线和行号）、§2.7（新增）、§3.1、§3.2、§3.3（新增）、§5.2、§6、§7（基线、§7.2、§7.3、§7.4）、§8、§9.1、§9.2、§9.3、§9.5、§9.6（新增）、§10、§11（L0–L2、H0–H4、H6、H7、工作顺序、验收标准）、§12.1、§12.4（新增）、§13、§14、附录 E。Phase 0 记录（A.2–A.4）和附录 B–D 未变。
- 未生成或测试。未改变代码。

### A.8 2026-12-01 L0：确认共享权重并让 4B/2B 写 R1（仅文本）

分支 prompt-l0（在 v0.13.1 之上）。工具在 `tools/prompt_l0/`（`check_shared.py`、`local_write.py`、`compare.py`），输出在 `~/H3MacPi-models/prompt-l0/`。在确认应用的生成和其他 GPU 工作均未运行后执行。

**共享权重**（`check_shared.py`。与 v0.13.1 目录比较，不向文件夹写入任何内容）：

- 4B（从 NAS 备份复制）和 2B（`release-0.13.1-te`）在全部固定文件的大小和 SHA-256 上与 `TextEncoderCatalog.swift` 一致，清单修订也一致。
- 权重有全部层（4B 36，2B 28）、最终 norm 和输入嵌入（BF16，[151936, 2560] 和 [151936, 2048]），没有 `lm_head`，`tie_word_embeddings` 为 true。**无需额外权重即可写文本。**
- 应用不下载的小文件（与同一修订的 Hub 列表比较）：`chat_template.json`（内容与 `tokenizer_config.json` 中的模板相同，因此不需要）、`generation_config.json`（269 字节。采样默认值 temperature 0.7、top_p 0.8、top_k 20；结束 token 151645 `<|im_end|>` 和 151643）、`preprocessor_config.json` 和 `video_preprocessor_config.json`（图像/视频输入需要）、`merges.txt` 和 `vocab.json`（`tokenizer.json` 足够）。3 个所需文件已获取到辅助应用区域 `~/H3MacPi-models/prompt-l0/aux/<model>/<revision>/`（§9.6 步骤 4）。

**R1（仅文本）**：让 4B/2B 作为普通 LLM 写 Phase 0 的 20 个案例 × 3 个级别 × 2 种指令类型（完整官方指南 `full`，短版本 `short`）。指令、用户文本、组装和校验与 `enhance.py` 相同，仅增加一段要求只返回 JSON。transformers 5.23、torch 2.15、MPS、BF16、采样默认值来自 `generation_config.json`，seed 固定，输出限制 1,536 token，若不是 JSON 则修正一次。

| 写入方 | 指令 | 非 JSON（修复后） | 通过全部检查 | 排除对齐行后通过 | 未请求对白 | 每案例平均（秒） |
|---|---|---:|---:|---:|---:|---:|
| Claude（Phase 0） | full | 0 | 59 / 60 | 59 | 0 | 6.8 |
| Claude（Phase 0） | short | 0 | 60 / 60 | 60 | 0 | 7.6 |
| 2B | full | 1 | 50 / 60 | 50 | 1 | 13.3 |
| 2B | short | 4 | 49 / 60 | 49 | 17 | 16.7 |
| 4B | full | 1 | 32 / 60 | 46 | 4 | 38.1 |
| 4B | short | 0 | **55 / 60** | 55 | 3 | 16.4 |

- "排除对齐行"是仅移除应用自己写的固定单行（`enhance.alignment_line`）出现在描述开头时重新校验的数量。对 t09（三个蓝气球和一个黄气球），三个写入方都保留了数量。
- **4B，短指令**：JSON 在全部 60 个案例中首次正确，且没有在限制处被截断。5 个失败是 2 个对白语言标签损坏 `<d>中文]` 和 3 个描述中混入中文。它在 3 个 Creative 案例中添加未请求的对白（"哎呀"等）。在 i2va 中，它有时添加未见图象的外观，并丢掉请求动作的后半（i06 的 "put it on the shelf"）（未被校验捕获。通过阅读发现）。
- **4B，完整指南**：在 20 个 i2va/fl2va 案例的大部分中，它自己写了对齐行（因为指南有示例）。Creative 有时超过每案例 60 秒（最长 302 秒），2 个案例一直写到限制。
- **2B**：使用短指令时，它在 17 个没有对白的案例中添加了"早上好"等对白。它有时缺少 JSON 逗号，无法停止重复同一句直到限制（f01、f04），改写招牌文字（"咖啡" → "咖斐"），并把对白移入 `overall_soundscape`。
- **输入长度**（Qwen 分词器）：完整指南指令约 4,360 token，仅自身就超过 4,096 的暂定上下文。短指令约 1,320 token。加上输出，短指令最多 1,650 token（4B）。
- **速度**（transformers MPS 参考值，不是自研实现值）：4B 为 9–13 token/秒，2B 为 20–28 token/秒。4B 使用短指令平均每案例 16.4 秒，最长 24.8 秒，在暂定目标（每案例 60 秒）内。加载为 2–5 秒（文件在页缓存中时）。内存未测量。

**由此可以说**（R1 仅文本；做成视频后的好坏见 R3）：

- 把 4B 作为首个评估候选（§9.6）在文本阶段得到支持。2B 在现有指令下作为最轻候选仍不足，原因是未请求的对白和重复。
- 不要对 4B/2B 使用完整官方指南；以短指令为基线（如 §9.6 的"4B/2B 的模板"）。
- 要加入的应用侧校验：拒绝请求中没有的对白（`<d>`），检查对白语言标签的形状，移除固定对齐行，检测并停止重复。2B 将在这些和指令调整后重新测量。
- 未做：9B（BF16 为 19.3 GB，在 24 GB Mac 的参考环境中放不下。与用户确认是否使用 MLX 4-bit 作为参考）、忠实翻译条件，以及 R3 及以后（生成）。

### A.9 2026-12-01 L1：用自研 C/Metal 让 4B/2B 写文本

分支 prompt-l1（在 prompt-l0 之上）。按用户指示（"推进到 L1"）。

**构建内容**：

- `src/llm/h3_llm.{h,c}`：Qwen3-VL 语言模型。把权重常驻在 GPU（4B 为 8.04 GB；不读视觉塔），有逐层 KV cache（token 顺序，容量 4,096，4B 为 576 MiB），并用全部层、最终 norm 和输入嵌入（`tie_word_embeddings`）的词表投影产生 logits。输入按 512 行块流式处理（prefill 和 decode 同一路径）。层计算原样调用与当前文本编码器相同的引擎函数（RMSNorm、linear、Q/K norm、RoPE、SwiGLU、embeddings）。RoPE 表像 transformers 一样舍入到 BF16。不读 H3 映射键、投影或 LoRA。不写模型文件夹。
- `src/llm/h3_llm_gpu.{h,m}`：唯一缺失的核。新行因果地注意包括缓存中过去行的 GQA。内容是与当前 `h3_gqa_causal_bf16` 相同的计算和顺序，只是键数设为"过去数 + 行数"。**它从自己的源码编译到自己的库**，因此引擎的 shader 文件和 `libh3.a` 不变。
- `tools/h3_llm_cli.c`（`make h3_llm`）：聊天格式（`<|im_start|>`…）、tokenize（引擎的 `h3_tokenizer`、`tokenizer.json`）、贪心和采样（temperature、top-k、top-p、seed）、结束 token、解码、teacher forcing、logits 导出，以及"全部一次"与"最后一个稍后"的比较。结果为一个 JSON。
- `Makefile`：把 `src/llm` 加入搜索路径，并加入构建 `h3_llm` 的规则。`libh3.a` 的内容不变。
- `tools/prompt_l1/`：`reference.py`（用 transformers 创建同一提示词的 token、贪心 64 token 和逐阶段 logits）、`compare_native.py`（与 `h3_llm` 比较）、`noise_floor.py`（BF16 运行之间差异的基线）。输出在 `~/H3MacPi-models/prompt-l1/`。

**正确性**（6 个案例：一段短对话、4 个短指令案例、1 个完整指南案例（4,377 token）。每个 64 token）：

| | 2B | 4B |
|---|---|---|
| 聊天格式 token | 6 个全部与 transformers 一致 | 6 个全部一致 |
| teacher forcing 下 top-1 token 一致 | 325 / 328 | 324 / 328 |
| 不一致阶段参考 top-1 与 top-2 的差距 | 0–0.125 | 0–0.25 |
| logit 差异（平均绝对） | 0.058–0.082 | 0.060–0.077 |
| 全部一次与最后一个稍后的差异（最大） | 0.28–0.50 | 0.22–0.29（top-1 全部相同） |
| 自由贪心与参考一致的长度 | 8/8，3 个案例 64/64，38/64，27/64 | 8/8，2 个案例 64/64，61/64，55/64，28/64 |

- 所有不一致都发生在参考 top-1 和 top-2 几乎并列的阶段（1–2 个 BF16 步）。自由贪心一旦在那里选了不同的词就会发散。
- **基线**（`noise_floor.py`，用 2B CPU F32 单次通过作为"精确值"）：与 F32 的平均差异自研为 0.043–0.058，transformers BF16 为 0.042–0.065。与 F32 的 top-1 一致自研为 326/328，transformers BF16 为 325/328。**自研实现的准确度与 transformers BF16 相当**。transformers 自身在生成与单次通过之间也平均相差 0.041–0.065（4B 为 0.044–0.053）。
- 让自研 4B 用短指令和采样（默认 0.7、0.8、20）写 t03（standard），它在 217 token 停止，可作为 JSON 读取，并通过全部 Phase 0 检查。

**速度和内存**（M5，24 GB。transformers 值为 L0 参考）：

| | 2B | 4B |
|---|---:|---:|
| decode（token/秒） | 10.1 | 4.6 |
| prefill 约 1,330 token（秒） | 1.2 | 2.8 |
| prefill 4,377 token（秒） | 15.6 | 38.9 |
| 参考：transformers MPS decode | 约 25 | 约 11 |

- 4B 峰值内存（`phys_footprint`）为 8.81 GB。权重加载为 0.7 秒（文件在页缓存中时）。
- 4B 写 t03 约需 51 秒：prefill 2.8 秒 + 217 token。勉强符合暂定 60 秒目标。**decode 不到 transformers 的一半**；据认为（未测量）是因为每 token 约 600 条命令在一个 command buffer 中发出并等待，以及单行线性用引擎的矩阵积（为多行设计）计算。长 prefill 慢是因为注意力核每行和头用一个 threadgroup 读取所有键。两者将在 L2 测量并修复。

**回归**：引擎的 C、Objective-C 和 shader 源码未变（只加了 Makefile 规则）。`make test` 通过（需要真实权重或固定材料的测试照常跳过）。途中，用 `getenv` 读取环境变量被 `tools/check_options.py` 阻止，因此移除了该开关（RoPE 表始终舍入到 BF16）。

### A.10 2026-12-01 L2：速度、工作进程、测量

分支 prompt-l2（在 prompt-l1 之上）。按用户指示（"推进到 L2"）。引擎源码未变（只加入 `src/llm/`、`tools/` 和 Makefile 规则）。

**加速**（全部在 `src/llm/` 内。测量并确认原因后修复）：

1. **单行线性**：decode 只有一行，但引擎的通用线性（16×16 块）让 16 个行线程中的 15 个空闲，并稀疏读取权重行。加入为少行（最多 8）专用的核（每个输出列一个 SIMD 组，顺序读取权重行，F32 累加，最后一次性舍入到 BF16）。4B decode 从 4.6 提升到 12.4 token/秒。CPU 命令创建时间 64 token 为 0.02 秒，因此时间几乎全在 GPU。短上下文时，4B 每 token 66 ms，8.04 GB 权重约 122 GB/s，相当接近内存带宽。
2. **提示词注意力**：每行和头用一个 threadgroup 读取所有键的核很慢。提示词一次处理，没有过去时使用引擎的 MPSGraph 路径（`h3_gpu_gqa_causal_graph_bf16`）。4B prefill 从 1,329 token 的 2.8 秒降到 0.95 秒，从 4,377 token 的 38.9 秒降到 3.7 秒。
3. **Decode 注意力**：以 256 个键为单位并行块计算单行注意力，最后合并（split-k）。4B 在 4,377 token 上下文中的 decode 从 9.4 提升到 12.4 token/秒。

| | 2B | 4B |
|---|---:|---:|
| decode（上下文约 70 / 1,330 / 4,400 token） | 32.8 / 30.8 / 27.5 | 14.7 / 13.6 / 12.4 |
| prefill 1,329 / 4,377 token（秒） | 0.40 / 1.45 | 0.95 / 3.73 |
| 参考：L1 decode（1,330） | 10.1 | 4.6 |
| 参考：transformers MPS decode | 约 25 | 约 11 |

**再次正确性**（`compare_native.py`、`noise_floor.py`）：teacher forcing 下 top-1 一致 2B 为 328/328，4B 为 327/328（唯一不一致的参考 top-1 和 top-2 并列）。2B 与 F32 的平均差异为 0.037–0.053（transformers BF16 0.042–0.065），与 F32 的 top-1 一致为 325/328（transformers BF16 也为 325）。加速未降低准确度；与 L1 相同或更好。

**工作进程**（`tools/h3_llm_worker.c`，`make h3_llm_worker`）：加载一次模型的独立进程，对标准输入的每行 JSON 回答一个案例。`generate`（system、user、输出限制、temperature、top-p、top-k、seed）、`cancel`（在 token 之间停止）、`exit` 和输入结束（退出并归还内存）。向标准输出逐行写 `ready`、`started`、`progress`（每 32 token）、`result`、`error` 和 `bye`。不向标准错误写提示词或答案。聊天格式和采样拆分为 `src/llm/h3_llm_text.{h,c}`，与 `h3_llm` 共享。

**使用工作进程的 R1**（`tools/prompt_l2/worker_run.py`。与 L0 相同的 20 个案例 × 3 个级别，短指令，默认采样。无第二次修正）：

| | 4B | 2B |
|---|---:|---:|
| 通过全部检查 | 53 / 60 | 43 / 60 |
| 非 JSON | 0 | 9（全部重复到 1,536 限制） |
| 未请求对白 | 4 | 22 |
| 每案例时间（平均 / 最大，秒） | 16.9 / 29.3 | 16.6 / 58.5 |
| 启动到就绪（秒） | 0.7 | 0.7 |
| 取消（直到第 32 个 token 停止，秒） | 3.5 | 1.6 |
| 退出时间（秒） | 0.22 | 0.10 |
| 峰值内存（`phys_footprint`） | 9.42 GB | 4.48 GB |

- 4B 的 7 个失败是 5 个描述中混入中文（t05 "柴犬"、t08）和 2 个对白语言标签（t06）。与 L0 的 transformers 4B（55/60）种类相同，数量略有不同，原因是采样随机性。
- 2B 与 L0 一样，即使自研也有许多重复和未请求对白。以现有指令不可用。
- **内存略有增长**：4B 在 61 个案例中从 9.13 增至 9.42 GB。约每个 17 种提示词长度 18 MB，因为 MPSGraph 按长度保留图和因果掩码。工作进程是"批量写完后结束"（§9.2），因此正常使用有界。长时间连续运行时，在一定案例数后重启或对齐长度。
- 0.7 秒启动是模型文件在 OS 页缓存中时。H3 生成等之后，被逐出缓存时从磁盘读取 8 GB 需要时间（未测量）。

**24 GB 上的组合**：4B 工作进程使用 9.4 GB，因此不能与 H3 DiT（M5 上 int8 约 18 GiB）同时加载。遵循 §9.2 的顺序："用工作进程写 → 确认退出 → 用 H3 生成"。应用运行时的端到端测量（应用缓存残留、swap）尚未进行。

**对照 L0–L2 验收标准**（§11）：已满足权重位置和修订确认（L0）、全部层生成和与参考比较、长上下文和多 token decode、回归测试（L1）、应用停止时的独立测量、退出后释放（进程终止）、每案例 60 秒内（L2）。剩余的是与应用一起的端到端顺序运行，以及无外部云的保存/复现（辅助应用侧工作，H1）。

### A.11 2026-12-01 H1：独立应用骨架

分支 prompt-h1（在 prompt-l2 之上）。按用户指示（"推进到 H1"）。H3MacPi 主体（`native/H3MacPi`、引擎）未变。

**位置与构建**：`native/PromptStudio/`（独立 Swift 包。tools 5.9，macOS 15.0。应用包和签名构建不依赖它）。用 `swift build|test --package-path native/PromptStudio --scratch-path ~/H3MacPi-models/prompt-h1/build` 构建和测试（在同步文件夹之外）。`swift run` 或打开构建出的 `PromptStudio` 会作为普通窗口应用启动（包装成 `.app`、签名和捆绑工作进程是 H6）。

**组件**（对应 §3.1 名称）：

- `StudioCore`：数据类型（`PromptItem`、`PromptCandidate`、`AcceptedPrompt`、`WriterRecord`、`TargetEncoder` 等）、模板、响应解析、校验、组装、`Enhancer`（增强流程）、`PlanStore`（保存）。
  - **分离原文、候选、采用版本和发送版本**（§6）。增强不改变原文；重新增强只添加候选；采用版本只在用户按"采用"或手动编辑时改变。发送版本目前与采用版本相同（9B 的读音标注尚未实现；实现时在界面显示提示）。
  - **模板**：视频使用 Phase 0 的短指令和附录，加上与 L0 相同的"只返回 JSON"段落。测试确认**文本和 SHA-256 与 L0/L2 测量的一致**（`28c43e62…`）。还加入了图像（我们自己的短指令，匹配 MiniMax-H3-Image-PE 输出形状 `expanded_caption` 和 `aspect_ratio`）和仅翻译指令。不包含官方指南文本（直到 §13 的许可证确认）。
  - **校验**：把 `enhance.py` 的检查移植到 Swift（相同名称、相同顺序）。测试确认在 L0/L2 写的记录（100 多个案例）上**所有结果与 Python 一致**（通过 `H3_PROMPT_RECORDS` 传入记录文件夹时）。加入应用专用检查：用户在「」或引号中写的字符是否逐字保留（`quoted_text_not_verbatim`），以及未请求的对白（`dialogue_added`，A.8）。小模型写的对齐行仅在为固定单行时移除。
  - **响应无法读取时**：对能继续对话的写入方，让其修正一次；对工作进程（一次往返），用不同 seed 重写一次。仍失败则在候选中保留错误和响应原样，不改变原文或采用版本。
  - **保存**：`~/Library/Application Support/H3 Prompt Studio/Prompts/<UUID>.json`（每案例一个文件，原子替换）。读取更新格式文件但不写回。报告无法读取的文件并保留。删除进入废纸篓。`H3_PROMPT_STUDIO_FOLDER` 改变位置（用于测试）。
- `LLMProviders`：三种写入方类型。`WorkerProvider`（在需要时启动 L2 的 `h3_llm_worker`，交换 JSON 行，可取消和退出）、`OpenAICompatibleProvider`（`/v1/chat/completions`。在设置中需要同意把请求文本发送到目标，密钥在钥匙串）、`MockProvider`（固定响应）。Claude API 尚未加入。
- `SharedModels`：保存与 v0.13.1 目录相同的固定 4B/2B 值（修订、每个文件的大小和 SHA-256），搜索应用文件夹（包括 `H3_TEXT_ENCODER_DIR`）、应用 API（`GET /api/text-encoders`，如果运行中）和设置中添加的文件夹，**只读**。根据大小和应用清单判断"已准备"，全文件重哈希为单独操作。不查找映射键。
- `PromptStudioApp`（SwiftUI）：左侧列表，右侧编辑器（标题、视频/图像、起始模式、长度、级别、生成所用文本编码器、原文、创建/取消增强候选、候选及校验结果和中文摘要、采用、编辑采用版本、发送版本、复制、JSON 导出）。设置（写入方类型、工作进程位置、共享模型选择和搜索位置、OpenAI 兼容服务器、temperature）。手动终止本地 LLM 的按钮（§9.2），以及应用退出时终止工作进程。

**测试**（`swift test`）：23 个。响应解析、校验（通过示例和各种失败）、引用文本提取、对齐行处理、模板文本和哈希、增强流程（良好响应、一次修复、一次往返写入方重试、两次尝试都损坏时保留原文、原文原样）、保存（往返、更新版本、损坏文件）、OpenAI 兼容请求和响应（模拟通信）、共享模型发现。以下 3 个仅在环境变量存在时运行：与 Python 匹配（`H3_PROMPT_RECORDS`）、本地 4B/2B 变为"已准备"（`H3_SHARED_MODELS`）、**真实工作进程和 4B**（`H3_LLM_WORKER`、`H3_LLM_MODEL`）。全部通过。

**使用真实 4B**（通过工作进程，默认采样）：

- 视频（咖啡店招牌）：22.3 秒通过全部检查的候选。取消（3 秒内停止长生成）和退出也由测试确认。截取了包含此候选的应用截图，看到列表、原文、候选、采用版本和发送版本显示（使用 `H3_PROMPT_STUDIO_FOLDER` 指定临时文件夹，未触碰通常保存位置）。
- 图像（雨夜路口和招牌"深夜食堂"）：产生了可读候选，但招牌文字写在单引号而不是英文双引号中，因此校验报告 `quoted_text_not_verbatim` 和 `not_english_outside_quotes`。
- 仅翻译（"小心烫，别碰锅。"）：它把对白也翻译成了英文，校验报告 `quoted_text_not_verbatim`。
- 两种情况下校验都正确捕获，候选显示"带警告"。修复 4B 的图像和翻译指令是下一任务（§9.6 的"4B/2B 的模板"）。

**对照 H1 完成标准**（§11）：不启动应用即可进行图像/视频增强、编辑、保存、恢复和复制。损坏 JSON 不丢失原文（测试）。用已准备模型可进行本地增强（用真实 4B 确认）。剩余：界面操作本身没有自动化测试；界面只拍照查看过。Claude API 写入方、图像和翻译指令修复、9B 的读音标注。

### A.12 2026-12-01 为 4B 修复图像和翻译指令

分支 prompt-h1-templates（在 prompt-h1 之上）。H1 中，4B 把图像招牌文字写在单引号中，并在仅翻译模式中翻译对白（A.11），因此按用户指示（"先修指令"）修复。

**测量方法**（`tools/prompt_h1/template_eval.py`）：让工作进程和 4B 把 Phase 0 的 20 个请求文本作为图像写，3 个级别（60 个案例）和仅翻译（20 个案例）。使用与应用相同的组装（指令文件 + JSON 段落）和相同校验，seed 按案例固定以比较版本。指令版本为 `tools/prompt_h1/templates/v1`–`v3`，输出在 `~/H3MacPi-models/prompt-h1/templates/`。所用版本中的示例使用不在 20 个评估案例中的请求文本（初稿用 t03/t04 作示例，因此在测量前替换）。

| | 通过全部检查 | 应用引号清理后 | 保留「」字符 |
|---|---:|---:|---:|
| 图像 v1（H1 指令） | 42 / 60 | 51 / 60 | 9 / 15 |
| 图像 v2 | 45 / 60 | **52 / 60** | **11 / 15** |
| 图像 v3 | 46 / 60 | 50 / 60 | 8 / 15 |
| 翻译 v1 | 15 / 20 | 15 / 20 | 1 / 5 |
| 翻译 v2 | **19 / 20** | 19 / 20 | **4 / 5** |

- **v2 改了什么**：把引用规则移到顶部，加入"用英文双引号，不改一字"，并加入正确和错误示例（单引号、翻译）。翻译加入保留「」包括括号不翻译的示例。图像中对白用双引号写为对话气泡或字幕。
- **v3**（v2 加一个翻译句首名词的示例"A samurai, not A武士"）没有改善。60 个案例中随机变化大，与 v2 的差异在误差内。**采用 v2**（应用模板版本 2）。
- **剩余失败**（v2）：句首主语写成中文（"A柴犬"、"A少女"、"A宇航员"，60 个中 3–4 个），图像请求中丢掉对白（t03、t06）。两者都被校验捕获并在候选中警告。无法机械修复，因此如需要，以后加入"校验失败则用不同 seed 重写一次"。
- **应用侧**：如果用户在「」或引号中写的字符仍被单引号、弯引号或「」包围，转换为英文双引号（图像描述和视频描述。只针对用户字符本身）。上表"清理后"列即此。翻译校验加入"引号外是否为英文"。在候选中记录应用改了什么（移除对齐行、修正引号）（`cleanups`）。
- **使用真实 4B，H1 中失败的 2 个案例**：图像（雨夜路口和"深夜食堂"）把招牌文字写在双引号中，翻译保留"小心烫，别碰锅。"，**两者都通过全部检查**。`swift test` 全部通过，包括与 Python 匹配、本地模型和真实工作进程。
- 视频指令未变（L0/L2 测量的文本。4B 的失败是描述中混入中文和对白语言标签，A.10）。

### A.13 2026-12-01 H2：用 H3MacPi API 一次生成一个

分支 prompt-h2（在 prompt-h1-templates 之上）。按用户指示（"开始 H2"）。H3MacPi 主体未变。

**构建内容**（`native/PromptStudio`）：

- `StudioCore/Generation.swift`：`GenerationProfile`（尺寸、步数、seed、reuse）、`H3Environment`（H3MacPi 报告的内容）、`JobRecord`（发送 JSON 及其 SHA-256、目标、状态、结果文件）、`H3RequestCompiler`。
  - **发送前校验**（§7.4）：是否存在采用版本、引擎就绪、是否有其他生成运行、命名项目、轻量编码器是否已准备、视频模型是否真有标准编码器（32B）（模型文件夹中的 `FL2VA/text_encoder`。不要依赖 API 的 `ready`，§2.7）、HyperFlow 4/6/8 或普通 2–40、尺寸格式，以及图像仅 P-H3-Image 的 `standard`。H2 尚不发送由首/尾图像生成的视频。
  - **请求体**：**始终写** `text_encoder`、seed（字符串）、`loras: []`、`speed_mode`、`reuse`、`count: 1`（因为省略会让应用回退到默认值而不是表单，§2.4）。键按顺序写，使相同请求有相同哈希。
- `H3APIClient`（新 target）：`H3API`（仅 127.0.0.1，token 每次从文件读取且从不写到任何地方。区分不可达、401、403、400、404、409 等；发送中断开的 POST 视为"接受状态未知"）和 `GenerationCoordinator`。
  - `environment()`：状态、正在使用的视频模型及其详情（家族、步数选项）、32B 是否存在、图像模型、已准备的文本编码器、打开的项目。
  - `openProject()`：打开辅助应用专用的命名项目（不存在则创建）。不触碰其他项目的文件（应用窗口会切换到该项目。在确认界面说明此点）。
  - `run()`（§7.5）：确认没有生成运行且打开项目是目标，记录视频和图像列表，**发送一次**（即使接受状态未知也不重发），每 2 秒轮询状态，完成后检查错误，仅当**同一项目中恰好有一个新文件**时接受为结果。如果项目中途变化，或有 0 个或 2 个以上新文件，停止并记录原因。
- 界面：采用版本下方的"用 H3MacPi 生成"（正在使用的模型、尺寸、步数、seed 锁定、阻塞原因列表、**显示要发送 JSON 的确认单**、进度和取消、生成记录和"Show in Finder"）。H3MacPi 端口、目标项目位置和名称的设置。生成前停止本地 LLM 工作进程（§9.2）。

**测试**：用模拟 H3MacPi（用 URLProtocol 模拟 API），读取状态、绑定完成和结果、409 时不重发、项目变化时停止、有 2 个新文件时不判定、引擎错误、不为另一个项目发送、401（不泄露 token）。请求组装规则和请求体。整个包 36 个（31 通过，5 个需要环境变量的跳过。带环境变量的真实工作进程和真实 H3MacPi 测试也通过）。

**真机**（M5，24 GB。通常安装的 H3MacPi 是 0.12.1，没有 `text_encoder`，因此直接在 release 工作文件夹启动 v0.13.1 构建，未替换。用 `H3_TEXT_ENCODER_DIR` 把轻量编码器位置设为 `~/H3MacPi-models/prompt-l0/TextEncoders`（从 NAS 备份复制的 4B/2B 和映射键）。API 已在全局设置中开启。确认没有其他 GPU 工作）：

- 测试 `EndToEndTests`：工作进程和 4B 为视频（咖啡店招牌"咖啡 月光"，3 秒）和图像（雨夜路口和"深夜食堂"）写提示词（都通过校验）→ 停止工作进程 → 创建专用项目 `~/H3MacPi-models/prompt-h2/project/H3 Prompt Studio test` → 生成。尺寸 672×384，8 步，seed 20261201。

| | Standard（32B） | 4B（1 层键） |
|---|---|---|
| 图像（768×768） | 完成，47 秒 | **未发送**（正在使用的图像模型是 P-H3-Image，仅支持 standard。发送前校验停止） |
| 视频（3 秒） | 完成，110 秒 | 完成，107 秒 |

- 三个都正确绑定到项目中的新文件（视频直接在项目下，图像在 `images/`。原样使用 API 返回的路径）。查看图像，图像有拿红伞的女人、雨夜路口和招牌（字符崩坏为"深夜餐线"，由图像模型绘制），两个视频都有旧店的"咖啡 月光"招牌和店主出现在门口。8 步较粗糙。
- 测试后终止启动的 v0.13.1 构建（用 SIGTERM 终止，正常退出会消失的 token 文件因此保留。下次 H3MacPi 启动时会重建）。
- 测试项目有 `references/bike.png`。辅助应用没有发送参考（图像请求没有 `references`）。认为是应用表单持有的参考图像被复制到新项目（未确认）。
- **对照 H2 验收标准**（§11）：已满足不启动应用即可编辑/保存/复制（H1）、连接 v0.13.1 并区分认证错误（测试）、显式 `text_encoder`、获取 4B/2B 设置状态、确认目标和条件并执行 T2I 和 T2V 且把结果绑定到计划、不用轻量编码器发送 P-H3-Image 请求、不重发未知请求、不暴露 token、不改变应用。**用 4B 键创建图像除非使用 MiniMax H3 Image 否则无法尝试**（当前图像模型是 P-H3-Image）。轻量编码器不发送续写、链式生成或音频指定的规则属于 H3 范围（H2 仅覆盖从文本生成）。界面的"用 H3MacPi 生成"部分构建成功但未拍照。

### A.14 2026-12-01 H3：片段制作计划

分支 prompt-h3（在 prompt-h2 之上）。按用户指示（"推进到 H3"）。H3MacPi 主体未变。

**构建内容**（`native/PromptStudio`）：

- `StudioCore/ClipPlan.swift`：`ClipProject`（故事、目标长度、设置 `ClipBible`（视觉风格、角色、场景、音频）、共享提示词、片段、生成编码器、生成设置、记录）、`ClipSpec`（标题、3–15 秒、`continuation`/`cut`、切点首图、片段提示词、`stale`）。
  - **长度**（§5.3）：`ClipMath`。每个片段向上取整到 5+17k 帧，续写重叠 22 帧，切点不重叠。每个片段的起始帧和总计。
  - **H3MacPi 读取的文本**（§5.4）：在界面显示"共享 + 空行 + 片段"（与 `chainClipPrompt` 相同）。采用 §5.4 的 (b)（共享是风格和角色的简短自然语言文本，片段是短指令）。
  - **重新生成标记**（§5.5）：改变一个片段会把它和通过续写连接的后继片段标为"已改变"。改变共享提示词或设置会标记全部。生成成功时清除。
  - `ClipRequest`：**发送前校验**（片段长度、提示词、切点首图是否确定且存在、引擎、命名项目、32B 是否存在、步数、尺寸。**不要用轻量编码器发送链式生成**）。**请求体**（共享放在顶层 `prompt`，每个片段放在 `clips`。从第二个片段起，续写为 `images: "same"`，或切点为 `images: "frames"` 和 `first_frame_path`，`audio: "none"`（不口型同步；片段产生自己的声音）。不写顶层 `seconds`）。**使用轻量编码器时**，`independentItems` 让每个片段成为单独视频（从文本，无续写、切点或连接）。**分镜文件**（版本 2。与 H3MacPi 的 `StoryboardFile` 相同键和相同写入方法（`JSONEncoder`）；`start` 和 `seconds` 为从帧得到的 2 位小数秒）。
- `StudioCore/ClipPlanner.swift` 和指令 `clip_plan_instruction.md`：让写入方把设置、共享提示词、2–6 个片段（标题、秒数、连接方式、简短英文指令）和中文摘要写为 JSON。无法读取则修正一次（一次往返的工作进程用不同 seed 重写一次）。第一个片段必须是续写，秒数在 3–15 内。**警告**（非阻塞）：片段数、与目标长度的偏差、是否为英文、用户的「」字符是否保留、中文摘要。
- `ClipStore`：每案例一个文件保存片段制作计划（`…/H3 Prompt Studio/ClipProjects/`）。规则与 `PlanStore` 相同。
- `GenerationCoordinator`：链式生成会创建多个新视频，因此如果恰好一个带 `joined_clips`，用它作为结果。
- 界面：左侧列表顶部在"提示词"和"片段制作计划"之间切换。制作计划界面：故事和目标长度、"创建计划"、摘要、无法读取的响应、设置、共享提示词、片段（标题、秒数、续写/切点、切点首图选择（未解决时提示）、提示词、H3MacPi 读取的文本、上移/下移、删除、已改变标记）、总帧数和秒数、生成编码器/尺寸/步数、阻塞原因、"导出为分镜"，以及 standard 的"链式生成…"（带 JSON 确认）、轻量的"每个片段作为单独视频生成"。

**测试**：时长计算（3、5、7、15 秒 = 73、124、175、362 帧，续写和切点起始）、发送文本、校验（未解决切点、缺失图像、轻量、没有 32B 的模型）、请求体、分镜（键、起始秒、`firstFrame`）、重新生成标记、计划读取和警告、一次修复、保存、选择连接视频。整个包 47 个（41 通过，6 个需要环境变量的跳过）。

**真机**（与 H2 一样，直接启动 v0.13.1 构建，并用 `H3_TEXT_ENCODER_DIR` 指定轻量编码器位置。专用项目。确认没有其他 GPU 工作。672×384，8 步，seed 20261201）：

- 故事"一个豹头战士在雾蒙蒙的森林中醒来并慢慢站起。他向森林深处走去。场景变化，战士站在一座古老石制废墟的入口。"，目标 13 秒。
- **4B（工作进程）写了计划**：34 秒，无警告。5 秒（续写）、4 秒（续写）、4 秒（**切点**。在场景变化处，它自己做了切点）。
- **切点首图**：从该片段的"共享 + 片段"文本，用 H3MacPi 的图像模型（P-H3-Image，standard）创建 672×384 图像，并作为 `first_frame_path` 使用。
- **链式生成（standard）**：580 秒完成并绑定到 `…_joined.mp4`。**长度为 13.167 秒 = 316 帧，与辅助应用的计算一致（124+107+107−22=316）**。查看每个片段的帧：在雾蒙蒙的森林中起身 → 站立 → 切到森林中长满苔藓的石门 → 战士站在其入口。
- **4B 编码器**：链式生成被校验停止，3 个片段作为单独视频生成（193、162、160 秒，全部完成）。
- 分镜文件导出也在测试中完成（未尝试在 H3MacPi 界面加载）。

**观察**：

- 4B 的共享提示词包含"stands in the misty forest"和"No movement"。指令说"不要写动作或事件"，因此共享部分混入了场景和动作（这可能是第三个片段变成森林中的门而不是废墟的原因之一）。计划校验应捕获"共享中的运动词"，或应用从设置（风格和角色）以固定形式组装共享（下一项改进）。
- 角色外观在 3 个片段中基本保留（豹头、金边盔甲）。切点后从图像开始，因此角色在图像侧是否对齐很重要。

**对照 H3 完成标准**（§11）：已满足创建、编辑和保存混合续写和切点的 3 片段计划；素材（切点图像）可用时用标准编码器通过 API 生成；不用轻量编码器发送相同请求，而是一次一个地生成单独视频；保存和恢复（测试）。界面操作没有自动化测试，制作计划界面未拍照。

### A.15 2026-12-01 应用组装共享提示词

分支 prompt-h3-common（在 prompt-h3 之上）。H3 真机运行中，4B 的共享提示词包含"stands in the misty forest"和"No movement"（A.14），因此按用户指示（"Improve common prompt"）修复。

**变更**：停止让写入方写共享提示词，**由应用从"视觉风格"和"角色外观"组装**（§5.4 的 (b)）。指令中，风格仅为外观（实拍或动漫、颜色、光线、镜头），角色仅为外观（脸、头发、服装和颜色），地点和动作写在每个片段中。应用把句子开头大写，末尾加句号（4B 写风格句没有句号，与角色句连在一起），并移除"wearing none"。如果共享文本包含运动或镜头运动词，或出现在 `setting` 中的地点词，发出警告。界面加入"从设置重建"。

**测量方法**（`tools/prompt_h3/plan_eval.py`）：让工作进程和 4B 为 8 个不与评估案例重叠的故事（有场景变化的、包含「」对白或招牌的）写计划，每个 2 个 seed。指令版本为 `tools/prompt_h3/templates/v1`–`v3`，输出在 `~/H3MacPi-models/prompt-h3/plan-eval/`。用最终校验规则重新评分已保存响应（`--rescore`）。

| | v1（H3 指令） | v2 | **v3（采用）** |
|---|---:|---:|---:|
| 共享中的运动/镜头运动词 | 10 / 16 | 0 | **0** |
| 共享中的地点词 | 16 / 16 | 1 | **0** |
| 「」字符未保留 | 2 | 4 | 3 |
| 引号外的中文 | 1 | 2 | 0 |
| 风格逐字复制指令示例 | — | 12 / 16 | 0 |

- **v2**（停止共享并为风格和角色加入正确和错误示例）导致 4B 逐字复制示例（12 个风格案例是同一句，武士角色变成示例的"a tall warrior"，月球宇航员变得没有角色特征）。
- **v3** 停止具体示例，写形状（`<live-action or anime>, <color>, <light>, <lens>`）、"选择适合此故事的词"，以及"把宇航服宇航员、动物和机器计为角色"。对「」文字，说明"放在听到或看到它的片段的提示词中"。
- **剩余失败**（v3）：一个武士案例把角色写成"none"，一个咖啡店没有把店主计为角色，「」对白/招牌文字被丢弃（3 个案例。厨房对白、咖啡店招牌）。全部是警告或可见。
- 修正 2 个校验错误：颜色词（gray 等）不被视为地点，风格中单独的"camera"（如 handheld camera）不被视为运动（保留 pan 和 zoom 等运动词）。
- **在视频上重新比较**（2026-12-01，按用户指示"Regenerate it"）：相同故事、相同 seed（计划 3、生成 20261201）、与 A.14 相同设置；让 v3 写计划，创建切点图像，并用标准编码器生成连接视频（计划 31 秒，生成 583 秒，13.167 秒 = 316 帧）。共享为"Live-action, muted greens and grays, soft diffused light, shallow depth of field. A warrior with a fierce face, short black hair, wearing a dark leather armor with gold trim."，没有地点或动作。**第三个片段变成长满苔藓的石拱废墟，而不是森林中的门**（地点污染已修复）。
- **然而，豹头消失了**。角色变成有"fierce face, short black hair"的人类战士，3 个视频都是人脸。查看计划记录，v3 在两个战士案例中都丢掉了豹头（v1 在 2 个中保留 1 个，v2 两个都保留但只复制了示例的"head of a leopard"）。因为角色形状给的是 `<who> with <face, hair or body>`，4B 写了人脸和头发。**v3 会丢掉用户指定的角色特征**。修复方法：让角色句"从逐字翻译用户写的特征开始"，并加入不与评估案例重叠的示例（戴狐狸面具的女孩、独眼海盗等）。校验无法轻易机械地看出用户特征是否保留，因此在界面突出角色句以供确认。
- **修正角色指令**（2026-12-01，按用户指示"Fix it"）：在测量方法中加入"故事角色（豹头战士、女孩、祖母和孙子、黑猫和店主、宇航员、男孩、武士、小机器人）是否保留在共享文本中"，并重新评分已保存响应。

  | | v1 | v3 | v4 | v5 | **v6（采用）** | v7 |
  |---|---:|---:|---:|---:|---:|---:|
  | 角色特征丢失 | 1 | 6 | 2 | 16 | **2** | 2 |
  | 共享中的运动词 | 10 | 0 | 2 | 4 | **1** | 7 |
  | 共享中的地点词 | 16 | 0 | 2 | 2 | **1** | 3 |
  | 指令示例混入 | — | — | 2 | — | **1** | 0 |

  - v4：角色"从翻译用户写的特征开始"，并加入示例（戴狐狸面具的女孩、独眼海盗）。豹头回来了，但"fox mask"混入 2 个火车站女孩案例。
  - v5：停止示例。4B 把"word for word"理解为"保留中文"，在全部 16 个案例中用中文写"豹头战士"和"少女"。
  - **v6**：明确说"translate into English"，并让示例人为化，不像真实故事（三眼猫、角巨人）。示例没有混入，但特征类型列表中的"a missing eye"混入 1 个武士案例。v7 把列表改为抽象措辞，但共享中的运动词增至 7 个案例，因此采用 v6。
  - 剩余失败是 16 个中 2 个把宇航员写成"A宇航员"（中文）。4B 的习惯，被英文校验捕获。
  - 应用：如果指令示例或列出的特征（三眼、角、独眼、面具）出现在角色文本中但故事中没有，发出警告（`trait_not_in_story`）。把 4B 写的"A black cat A shopkeeper"按句号拆成两个人。如果响应字段以句子数组形式返回，连接后读取。在界面加粗角色字段并显示"请确认故事中指定的特征保留"。
- **在视频上确认**（相同故事、seed、设置）：角色为"A leopard-headed warrior, with a rugged face, dark fur, and a worn leather cloak."。第一个和第二个片段有豹头战士在雾蒙蒙的森林中起身，第三个是石制废墟拱门的入口（地点也保留）。长度为 13.167 秒 = 316 帧。然而，切点后的头部不如第一、二片段像豹，盔甲消失（故事没有盔甲，4B 只写了斗篷）。切点首图由图像模型单独创建，因此跨切点的外观一致性取决于该图像（后续阶段问题，§5.1 的"角色和场景图像"）。

### A.16 2026-12-03 H4：向应用加入校验、回填和能力 API

按用户指示（"合并到 main 并推进到 H4"）。先把 L0–H3 的 11 个提交合并到 main（本地 main 落后 origin 2 个，因此快进，然后用 `--no-ff` 合并为 `27efe30`。未推送）。H4 为分支 prompt-h4（在 main 之上）。**这是首次改变 H3MacPi 主体**（引擎未变）。

**应用变更**（`native/H3MacPi/Sources/H3MacPi`）：

- `GenerationViewModel+API.swift`：把 `POST /api/generate` 中读取请求体到表单和 LoRA 设置的部分原样提取到 `applyVideoGenerateBody`（代码内容未变）。`generate` 行为相同（读取期间拒绝时表单可能部分改变，和以前一样）。向 `GET /api/status` 加入 `form_revision`。新增三个路由。
- `GenerationViewModel+APIForm.swift`（新文件）：
  - `GenerateFormSnapshot`：原样保存和恢复 `generate` 触及的表单字段（提示词、尺寸、长度和连接、自定义片段、速度、层、文本编码器、seed、方法、首/尾图像、参考、续写、音频指定、输入记录、步数、采样覆盖、预设）和 LoRA 列表（包括强度、采样器、音频偏移）。恢复顺序为先 LoRA（因为 Turbo LoRA 步数跟随它），最后步数，seed 锁定在 seed 文本之前。
  - `POST /api/validate`：保存 → 用与 `generate` 相同的代码读取 → 通过 `generate` 接下来做的检查（引擎、生成中、链式生成项目和数量）和表单校验（`validationMessage`）→ 恢复。始终 200，带 `valid`、`problems`、（读取期间拒绝时）`status` 和 `error`、`normalized`（读取后的表单）、`memory`（如做估算）和 `form_revision`。仅视频（图像和 `from_form` 尚未）。
  - `POST /api/draft`：生成中则 409。如果 `expected_form_revision` 与当前版本不同，409 且不改变任何内容。读取期间拒绝则恢复并 400。接受则保持表单不变并返回 `problems`（警告。不阻止插入）和新的 `form_revision`。不开始生成。
  - `formRevision`：项目保存的表单和 LoRA 列表 SHA-256 的前 8 字节。
  - `GET /api/capabilities`：`api_version` 2、版本、主要端点、秒/步/数量范围、正在使用的视频模型（家族、步数、**是否真有标准编码器**）、图像模型（是否为 P-H3-Image），以及每个文本编码器的 `ready`、`available`、`can`（能否续写、链式生成、自定义片段、音频指定等）。这回答了 §2.7 中 API 未知的"32B 是否真的存在"。
- `ModelLibrary.swift`：`restoreLoRAs`（恢复 LoRA 列表）。
- 向 `docs/API.md` 和 `docs/API.md` 加入 3 个路由和 `form_revision`。

**辅助应用变更**：`GenerationCoordinator` 在发送视频前调用 `validate`，有问题则不发送并停止（较早没有 `validate` 的 H3MacPi 会得到 404 并照常发送）。`draft`（带刚刚读取的 `form_revision`）和 `capabilities`。界面加入"放入 H3MacPi 的表单"（单个提示词和片段制作计划都支持。替换当前打开窗口的表单，不开始生成）。向模拟 H3MacPi 加入 `validate`、`draft` 和 `form_revision`，并加入 3 个测试（50 个中 44 通过，6 个需要环境变量）。

**真机**（用 `make libh3.a CCV_DIR=…` 和 `package_app.sh`（TMPDIR `~/H3MacPi-models/prompt-h4/tmp`）构建此分支的应用，并直接启动未替换。打开测试项目后）：

- `tools/prompt_h4/api_check.py`：全部 22 项检查通过。对 `validate`，良好请求体、读取期间拒绝的请求体（步数 99）、表单校验拒绝的请求体（4B 编码器的自定义片段）和改变 LoRA 强度的请求体，**表单版本、提示词和 LoRA 列表均未改变**。对 `draft`，过期版本返回 409，读取期间拒绝返回 400 且不改变任何内容，接受时表单与请求体匹配、版本改变且未开始生成。`capabilities` 返回正在使用的模型（MiniMax-H3 GGUF）有标准编码器，以及轻量编码器不能链式生成。
- `POST /api/generate` 回归：读取期间拒绝的请求体照常返回 400；良好请求体返回 202 并在 114 秒内生成一个视频，绑定到项目中的新文件。
- 辅助应用测试（`LiveH4Tests`）：真机 `capabilities`、`validate`（良好请求体有效，4B 自定义片段被拒绝并带应用的文本原因）和 `draft`（表单被替换，未开始生成）通过。
- 应用的 `swift test` 也通过（24 个，19 个需要固定材料的跳过）。
- 测试后终止启动的构建。

**剩余**：图像 `validate`/`draft`；`draft` 插入后在应用界面显示明显提示（目前表单静默改变）；job ID 和请求方 ID（H5）。由于应用改变，发布前需要通常程序（检查签名和公证构建、本地化检查等）。

### A.17 2026-12-03 H5：Job ID 和请求方 ID

按用户指示（"推进到 H5"）。分支 prompt-h5（在合并了 H4 的 main `84fbdc8` 之上）。改变了应用（引擎除外）和辅助应用。

**应用变更**（`native/H3MacPi/Sources/H3MacPi`）：

- `GenerationViewModel+APIJobs.swift`（新文件）：
  - `APIJob`：ID（UUID）、请求方 ID、请求哈希（移除 `client_request_id` 并排序键后的 JSON SHA-256 前 16 字节）、类型、项目、状态（`accepted`、`running`、`completed`、`failed`、`cancelled`、`interrupted`）、文本、时间、取消请求、接受时的项目文件列表、结果文件。
  - `APIJobStore`：在 `Application Support/H3MacPi/api-jobs.json` 保留最近 200 个 job（每次变化原子写入）。加载时，未完成的变为 `interrupted`（"H3MacPi 在此 job 完成前退出"）。
  - `POST /api/generate`：如果存在 `client_request_id`，查找相同 ID 的 job。请求哈希相同则返回该 job 为 200 并带 `"duplicate": true`，不开始生成。不同则 409。不存在则从请求体移除 ID 并传给现有 `generate`；仅在 202 时创建并记录 job，并在响应中加入 `job_id` 和 `state`。接受和记录在一次主线程操作内完成。
  - Job 观察：`isGenerating`、`isJoiningChain`（新增。链式生成连接期间）或 `isUpscalingVideo` 任一为真时 `running`。三者都降为 false 持续 2 秒后结束（多视频生成在下一个视频前会短暂下降）。未开始的 job 等待 60 秒（复制参考图像期间）。完成时：请求取消则 `cancelled`，有错误文本则 `failed`，项目中有新文件（连接视频用 `joined_clips`）则 `completed`，否则 `failed`。接受下一个 job 时，如果前一个未完成，先关闭它。
  - `GET /api/jobs`（最新在前，`limit`、`?client_request_id=`）和 `GET /api/jobs/{id}`。
  - `POST /api/cancel`：如果存在 `job_id`，仅当它是运行中的 job 时停止。未知 ID 为 404；已完成或其他 job 为 409 且不停止任何内容。没有 `job_id` 时同以前（在运行中的 job 记录取消请求）。
- 向 `GET /api/status` 加入 `job_id`。`GET /api/capabilities` 为 `api_version` 3 和 `jobs`。
- `ChainGeneration.swift` 中的 `finishChain` 设置 `isJoiningChain`。
- 向 `docs/API.md` 和 `docs/API.md` 加入 `client_request_id`、`job_id`、2 个路由和按 job 取消。

**辅助应用变更**（`native/PromptStudio`）：

- `JobRecord` 增加 `clientRequestID`（`studio-<UUID>`，创建时决定）、`appJobID`、状态 `interrupted` 和 `canReconnect`。列表 `upserting`（替换同一 job。不要用延迟通知把已完成 job 回退为 `running`）。
- `GenerationCoordinator`：如果 `capabilities` 的 `api_version` 为 3 或更高，附加 ID 并发送。如果无回复（`unknownOutcome`），按 ID 搜索 job，仅当 H3MacPi 回答"未找到"（404）时才用相同 ID 重发（应用防止重复，因此不会双重生成）。两者都未知则 `acceptanceUnknown`。用 `GET /api/jobs/{id}` 跟踪 job（仅当 `status` 的 `job_id` 相同时使用进度），从 job 的 `result` 取结果文件，seed 和时间从项目列表取。断开 1 分钟则仍为 `running` 时返回。`reconnect`（按 ID 找到已保存 job 并跟踪到结束。如果 H3MacPi 未收到，说明并标为 `failed`）。`cancel(jobID:)`。较早的 H3MacPi（2 或更低）同以前（文件列表差异）。
- 界面：发送前和 H3MacPi 返回 ID 时保存 job（即使辅助应用中途终止也保留）。取消指定 job。未完成 job 行显示"重连"（不重发）。
- 向模拟 H3MacPi 加入 jobs（API 3、丢失回复、接受前断开、强制状态、取消请求体）并加入 8 个测试。真机测试 `LiveH5Tests`（`H3_LIVE_H5=1`）。60 个中 52 通过，8 个需要环境变量。

**真机**（构建此分支的应用并直接启动未替换。测试项目。4B 编码器，672×384）：

- `tools/prompt_h5/job_check.py run`：全部 19 项检查通过。带 ID 的生成返回 202 和 `job_id`。相同 ID 和相同请求体（键顺序反转）返回同一 job 并带 `duplicate`，且没有额外生成。相同 ID 不同请求体返回 409。按 ID 和请求方 ID 都能找到，位于列表头部。取消未知 ID 返回 404，运行中的 job 继续。job 随视频变为 `completed`。取消已完成 job 返回 409。第二个 job 运行时，用第一个 job 的 ID 取消返回 409（第二个未停止），用第二个 job 的 ID 取消使其 `cancelled`。第一个保持 `completed`。
- 重启：用 `start-for-restart` 运行 5 秒生成，用 `kill -TERM` 杀死应用并重启；该 job 为 `interrupted`。相同请求方 ID 拒绝不同请求体（409），相同请求体返回 `interrupted` job（无新生成）。没有生成在运行。
- H4 的 `tools/prompt_h4/api_check.py`（修改为接受 `api_version` 2 或更高）：全部 22 项检查通过。
- 应用的 `swift test` 也通过（24 个，19 个需要固定材料的跳过）。
- 辅助应用的 `LiveH5Tests`：用辅助应用代码发送 1 秒视频，收到 job ID，55 秒 `completed`，文件存在。删除 job ID 并运行 `reconnect`；按请求方 ID 找到同一 job 并得到相同结果。
- 测试后终止启动的构建。

**剩余**：H5 表中的依赖（用前一个 job 的结果做下一个）和比较队列仍待完成。Job 观察看应用状态（生成、连接、放大），因此如果 API job 运行时在窗口启动放大，job 会持续到放大结束。`count` 为 2 或更多的 job，`outputs` 包含所有创建的文件，`result` 是最后一个。图像 job 由同一机制记录，但真机只测试了视频。辅助应用的"重连"界面未手动尝试。由于应用改变，发布前需要通常程序（检查签名和公证构建、本地化检查等）。

### A.18 2026-12-03 H6：本地运行的发布版

按用户指示（"推进到 H6"）。分支 prompt-h6（在合并了 H5 的 main `49a2c3f` 之上）。

**GPU 互斥**（§9.2 和 §10 的"GPU 预留与释放"）：

- 用 `flock(2)` 争用 `~/Library/Application Support/H3MacPi/gpu.lock`。工作进程（`tools/h3_llm_worker.c`）在读权重前独占获取锁并持有到退出。无法获取则不加载退出，输出 `{"event": "error", "code": "gpu_busy"}`（退出码 3）。持有期间向文件写 `{"holder", "pid", "since"}`（仅用于说明谁持有）。`--gpu-lock PATH|none`。
- H3MacPi（`GPULease.swift`，新文件）：在生成、片段连接、放大和 RefMod 创建期间共享持有（窗口之间不互相阻塞）。工作进程持有时，视频和图像生成校验（`validationMessage`、`imageValidationMessage`）、放大校验（`upscaleBlockedReason`、`imageUpscaleBlockedReason`）和 RefMod 创建被拒绝，提示"H3 Prompt Studio 的本地 LLM 正在使用 GPU。请先退出 LLM 再开始"（API 中为 409）。文本已加入 ja/en `Localizable.strings`。
- 崩溃时：进程结束时内核释放锁（即使 `SIGKILL`）。不设过期（停止但仍持锁的进程可通过所有者的 pid 识别）。模型导入和转换尚未加锁。
- 向 `docs/API.md` 和 `docs/API.md` 加入"GPU sharing"。

**辅助应用**：

- 设置字段为空时，工作进程使用应用内的（`Contents/MacOS/h3_llm_worker`）。Shader 源码在 `Contents/Resources`（`h3_gpu.m` 只从 .app 内的 Resources 读取）。
- 把 `gpu_busy` 翻译为"H3MacPi 正在使用 GPU（生成、放大等）。请等待其完成"。
- 5 分钟无使用后终止工作进程（设置中 0–60，0 表示不终止）以释放内存。写入和片段规划都计数。
- 工作进程崩溃时，该请求失败，下次请求时重启（确认了现有机制）。
- 模型管理：默认模型优先选择 4B。未准备的模型显示"在 H3MacPi 中准备"（`POST /api/window/show` 的 `text_encoder_setup`）。辅助应用不下载也不代替同意许可证（§9.6）。
- `package_app.sh`（新增）：在同步文件夹外（`H3PS_BUILD_DIR`，默认 `~/H3MacPi-models/prompt-studio-build`）构建工作进程（`make`）和应用（`swift build -c release`），并捆绑到 `H3 Prompt Studio.app`（2 个可执行文件、shader 源码、模板包、LICENSE、THIRD_PARTY_NOTICES）。签名和公证使用与 H3MacPi 相同的环境变量（先工作进程，hardened runtime，timestamp）。`Packaging/Info.plist`（`io.github.qghs.H3PromptStudio`，0.1.0，macOS 15 或更高）。尚无图标。
- 测试：`LiveH6Tests`（`H3_LIVE_H6`、`H3_LIVE_H6_FLOW`）。内存每 0.5 秒采样进程的 `phys_footprint`（`proc_pid_rusage`）、swap（`vm.swapusage`）和内存压力（`kern.memorystatus_vm_pressure_level`）。62 个中 52 通过，10 个需要环境变量。应用的 `swift test` 也通过（24 个，19 个跳过）。

**真机**（M5，24 GB。H3MacPi 为此分支的构建，直接启动未替换）：

- 两个工作进程：第一个持有时，第二个得到 `gpu_busy`（"another LLM worker (pid …)"）。杀死第一个后，下一个工作进程正常加载（锁空闲时不读取文件中的残留内容）。
- `testGPULockBothWaysAndRecovery`（应用内工作进程，2B）：工作进程运行时，H3MacPi 的 `validate` 因 GPU 原因拒绝，`generate` 返回 409，且不开始生成。对正在回答的工作进程 `SIGKILL` 使该请求失败并提示"the worker exited"，`validate` 立即通过（锁已释放）。H3MacPi 生成时，工作进程不加载，提示"H3MacPi is using the GPU"。生成完成后，工作进程重启并可写。
- 网络：工作进程不打开套接字（`lsof -i`）。辅助应用只使用 H3MacPi 的 127.0.0.1 API（等待时无套接字）。两个可执行文件只链接系统库和框架（`otool -L`）。如果权重和模板在本地，不需要网络（未做实际断网测试）。
- 端到端测量（`testWholeFlowOn24GB`，4B，标准编码器，5 秒，672×384，20 步，`caffeinate -i`）：3 次运行，无失败。

  | 运行 | 4B 启动 | 写 | 格式校验 | 工作进程峰值 | 停止 | 生成 |
  |---|---:|---:|---|---:|---:|---:|
  | 1 | 1.9 秒 | 24.5 秒 | 全部通过 | 8.50 GiB | 0.18 秒 | 377 秒 |
  | 2 | 1.6 秒 | 16.7 秒 | 全部通过 | 8.50 GiB | 0.25 秒 | 362 秒 |
  | 3 | 1.6 秒 | 21.2 秒 | 全部通过 | 8.50 GiB | 0.24 秒 | 360 秒 |

  总计 1,163 秒。停止后没有工作进程（内存归还），H3MacPi 的 `phys_footprint` 在非生成时为 0.4–0.6 GiB，峰值为 5.27 GiB。Swap 从 0.92 GiB 开始，第一次运行期间变为 1.26 GiB，之后保持 1.26–1.27 GiB 未增长。内存压力达到"warning"（2）但未到"critical"（4）。**注意**：`phys_footprint` 不计入从文件映射的未修改页，因此 H3MacPi 的峰值很可能不包含大部分模型权重。整机内存使用未测量。通过标准（§9.2）将基于此测量决定。
- 签名和公证：用 `H3C_SIGN_IDENTITY`（Developer ID）和 `H3C_NOTARY_PROFILE=h3c-notary` 构建；Apple 公证为 Accepted，并已完成 stapling。`spctl` 接受为"Notarized Developer ID"。签名应用内的工作进程在 hardened runtime 下加载 Metal 源码并能写文本。应用在 `~/H3MacPi-models/prompt-studio-release/H3 Prompt Studio.app`，尚未分发（未制作 DMG）。
- 测试后终止启动的构建。

**第一版标准 LLM：4B**（§11 的 H6 完成标准"按质量和性能决定"）。依据：R1 文本校验中，4B 使用短指令在 60 个中通过 55 个；2B 通过 49 个，在 17 个案例中添加未请求对白，有时无法停止重复（A.8）。4B 每案例 16–25 秒，工作进程峰值 8.5 GiB，并在 24 GB 上与生成顺序运行无失败（本附录）。9B 的自研实现尚未完成。**基于视频的比较 R2–R6 仍待进行**，因此可能据此替换。2B 可选但不是默认。

**剩余**：辅助应用的界面（无使用时退出、"在 H3MacPi 中准备"、"重连"、选择应用内工作进程）未手动尝试。模型导入和转换不持有 GPU 锁。H3MacPi v0.13.1 及更早没有锁，因此与它们一起时工作进程可能与生成重叠（辅助应用照常在生成前停止工作进程）。图像输入和 9B 仍待完成。Qwen 权重许可证显示、图标、DMG 和辅助应用版本管理仍待完成。H3MacPi 变更发布前需要通常程序（检查签名和公证构建、本地化检查等）。

### A.19 2026-12-03 R2：读取方（文本编码器）效应

按用户指示（"先做 R2 比较"）。分支 prompt-r2（在合并了 H6 的 main `af4fbc2` 之上）。工具为 `tools/prompt_r2/reader_compare.py`，视频和记录在 `~/H3MacPi-models/prompt-r2/gen/`（并排 `index.html`、盲听 `listen.html`、映射表 `listen-key.json`）。

**条件**：为固定写入方，原样使用 Phase 0 的 Claude Standard（完整官方指南，通过全部检查）T2VA 10 个案例。v0.13.1（从 main `af4fbc2` 构建的 0.13.1 (47)，MiniMax-H3 GGUF），seed 20261121，`landscape-medium`（672×384），20 步，`quality`，无 LoRA。读取方为 5 个：`standard`（Qwen3-VL-32B）、`qwen3vl-4b`、`qwen3vl-4b-4layer`、`qwen3vl-2b` 和 `qwen3.5-9b-mlx4`。对带中文对白的 t03 和 t06，加入把对白改写为读音标注后传给 9B 的条件（§12.4）。BF16 `qwen3.5-9b` 不在本 Mac 上，未比较。编码器方面，把指向本地 4B/2B/映射键（`prompt-l0`）和 9B（`release-0.13.1-te`）的链接收集到一个文件夹，通过 `H3_TEXT_ENCODER_DIR` 传入（文件只读）。生成前，全部 52 个通过 `POST /api/validate`，全部通过。按案例连续生成所有条件（14:30–21:51，无失败）。确认每个视频的记录（`draft.textEncoder` 和提示词）与请求条件一致，全部 52 个。

**结果**（每个视频 5 个等间隔帧。t04 的招牌放大第一帧读取。视频未完整观看）：

| 案例 | 请求 | Standard | 4B | 4B（4 层） | 2B | 9B（MLX 4-bit） |
|---|---|---|---|---|---|---|
| t01 | 一个豹头战士在森林中站起 | ○ | ○ | ○ | ○ | ○ |
| t02 | 雨夜路口，一个拿红伞的女人回头 | ○ | ○ | ○ | ○ | ○ |
| t03 | 祖母端上饺子汤（对白） | ○ | ○ | ○ | ○ | ○（标注版也 ○） |
| t04 | 招牌"咖啡 月光"，店主出现 | ○ "咖啡 月光" | △ "月光"正确，"咖啡"崩坏 | △ 相同（"加"和崩坏字符） | △ "茄啡 月光" | × "加卟 晃片" |
| t05 | 从低角度拍摄在海滩上奔跑的柴犬 | ○ | ○ | ○ | ○ | ○ |
| t06 | 两个高中生在屋顶（对白，2 个镜头） | ○ | ○ | ○ | ○ | ○（标注版也 ○） |
| t07 | 宇航员从窗户俯视地球 | △ 似乎在窗外 | △ 相同 | △ 相同 | △ 相同 | △ 相同 |
| t08 | 动漫风格，一个女孩骑着自行车沿樱花树列前行 | ○ | ○ | ○ | ○ | ○ |
| t09 | 三个蓝气球和一个黄气球 | ○ | ○ | ○ | ○ | ○ |
| t10 | 烹饪节目，厨师翻炒米饭（对白） | ○ | ○ | ○ | ○ | ○ |

- **不随读取方变化的内容**：主体、地点、人数、颜色和数量（t09）、视觉风格（t08 的动漫风格）、镜头转换（t06 的 2 个镜头）、运动流程。相同 seed 下构图也相似，差异限于服装和背景细节。t07 中宇航员出现在窗外对 5 个读取方都相同，也与 Phase 0 的 Standard（v0.11.0）相同，因此认为是提示词或 DiT 问题，不是读取方问题。
- **随读取方变化的内容：画在屏幕上的字符。** 只有 standard 能画"咖啡 月光"。4B、4B（4 层）和 2B 能画简单的"月光"，但弄坏复杂的"咖啡"。9B（MLX 4-bit）也弄坏"月光"。一个案例和一个 seed，但差异明确。这支持在界面显示：请求招牌和字幕等画面文字时推荐 standard 读取方。
- **时间**：不随读取方变化（5 秒 354–367 秒，6 秒 496–506 秒，8 秒 667–675 秒，10 秒 941–950 秒）。轻量编码器不会缩短生成时间（DiT 主导）。Swap 逐渐增加：第 16 个后 1.36 GiB，第 38 个后 1.48 GiB，最后 1.56 GiB（H3MacPi 持续运行 7.5 小时。开始前的值未取）。
- **对白**（2026-12-04，用户听音。提供了 `gen/by_case/tNN_readers.mp4`，按案例连续播放读取方，左上角显示读取方名称。本 Mac 没有语音识别工具或模型，我未检查音频）：
  - 音色随读取方变化。
  - 没有听不懂的对白。但有些部分没有意义。
  - 9B（MLX 4-bit）的误读在 t03 通过传入带读音标注的对白修复，但 t06 没有。
  - 2B 在 t06 中误读最少。
  - 能正确用法语发音说 t10 的 "Bon appétit!" 的是 4B（4 层）。
  - 与图像不同，对白随读取方变化。但哪个读取方好因案例而异，一个 seed 无法决定。读音标注可能减少 9B 误读，但不总是足够。
- **未做**：只有一个 seed。对白判定由一人听音。不包含图像（R5）或 BF16 9B。

## 附录 B. 与原始提案的差异（2026-11-20 版本）

2026-11-20 版本与原始提案（《H3MacPi 集成提示词增强功能实现方案》，2026-11-17）的差异。在 2026-11-25 版本中，一些内容回归接近原始提案，例如独立应用、结构化 JSON 校验、7B–14B 级比较和 MLX/llama.cpp 候选（附录 D）。

| 原始提案 | 本方案 | 理由 |
|---|---|---|
| 用 H3MacPi 自己的设计进行视频增强 | 遵循官方 Context-IR 形状和指南 | 有官方规范（§2.1） |
| 用 start/action/end 等结构化 JSON 作为内部表示并转换为自然语言 | 让它直接写 H3 读取的格式。只单独保留中文摘要 | 少一次转换步骤，且格式可校验 |
| 把整体/场景/连续性三层作为字符串组合 | 每个片段完整提示词。设置作为 LLM 输入 | 拼接会破坏 Context-IR 形状（§3.7） |
| 创建新的 `storyboard.json` | 向现有 `StoryboardFile` 添加键 | 读写和 API 已存在（§2.4） |
| 切点连接放到后续版本 | 带首图的片段已作为切点连接。准备图像才是问题 | §2.4 |
| 应用内使用 MLX / llama.cpp / 专用 PE | 在引擎内运行 Qwen3-VL。不使用外部运行时 | 无需额外软件即可完成。可原样使用 H3 权重（附录 C） |
| 通过 schema 校验和重新生成处理无效 JSON | 应用插入字段名，让它只写内容 | 不会产生畸形输出。不需要语法机制 |
| 比较 7B–14B 级 | 标准为 32B（H3 的文本编码器）。小型为 Qwen3-VL-8B | 结构相同，可共享引擎代码 |
| 图像 PE 优先，从一开始同时三种用途 | 按测量、引擎、视频、选项、官方模型、故事、图像的顺序 | 视频有官方规范且收益大。先在 24 GB 上决定采用和可行性 |
| "图像/视频/项目"切换和"保留"复选框 | 不包含 | 由面板和表单决定。保留是始终遵循的规则 |
| 官方提示词处理需要确认 | 不捆绑；首次使用时获取固定版本 | 与图像模型引入相同的方法（§3.10） |

## 附录 C. 2026-11-21 的方针变更

2026-11-20 版本不改变引擎，并捆绑 llama.cpp 的 `llama-server` 作为子进程，默认使用 Qwen3.5-9B。按用户指示变更如下。

| 指示 | 本方案的处理 | 备注 |
|---|---|---|
| 不要把文本编码器停在 50 层；使用全部层 | 向引擎加入全部层、最终 norm、输出层、KV cache 和采样器（§3.4） | 全部层是 64，不是 62（§2.5） |
| 把 32B 作为标准，不增加新下载 | 标准为 H3 的文本编码器权重（§3.2） | **仅在官方模型（BF16）环境中无需下载。** GGUF 环境缺少最后 14 层和输出层，需要约 4.5 GiB。能否在 24 GB 上运行未测量（§3.3） |
| 9B 是可选项 | 小型为 Qwen3-VL-8B-Instruct（§3.6） | Qwen3.5-9B 结构不同，需要在引擎中单独实现，因此排除。替换为同结构的 8B |
| 不使用 llama.cpp 等；在应用内完成 | 不加入外部进程或库（§3.1） | 测量也不使用 Ollama（下面追加指示） |
| 外部 OpenAI 兼容 API 可选指定 | 在设置中输入 URL、模型名和密钥。默认关闭（§3.6） | 在界面说明提示词和图像会发送到目标 |
| （追加）不使用 Ollama。测试中从应用使用 Claude API。不要在 GitHub 暴露密钥 | 把 Claude API 作为 Phase 0 写入方。加入 Claude API 作为外部 API 类型，先构建应用的增强界面（Phase 1），并用 Claude API 测试。密钥在钥匙串（§3.6） | Claude API 结果既不显示 32B 能力，也不显示 24 GB 上的可行性。那在 Phase 3 测量 |

## 附录 D. 2026-11-25 的方针变更（独立应用）

基于用户提供的《H3 Prompt Studio（暂定名）实现方案》（2026-11-25）。与 2026-11-21 版本（附录 C）的差异如下。

| 2026-11-21 版本 | 本版本 | 备注 |
|---|---|---|
| H3MacPi 内功能（增强面板、从故事组装） | 独立 macOS 辅助应用。通过本地 API 连接应用（§1.2、§7） | 第一版不改变应用界面、项目格式和引擎 |
| 在引擎内运行 H3 的文本编码器（Qwen3-VL-32B）全部 64 层并作为标准 | **暂缓**（§9.3）。让 LLM 端点可替换，由评估决定标准 | 保留支持事实（§2.5） |
| 不使用 llama.cpp 等外部运行时 | 把 llama.cpp 和 MLX 作为发布版工作进程候选。条件是不使用 Python | 与 2026-11-21 的"不使用 llama.cpp 等；在应用内完成"相反。遵循本方案 |
| 小型为 Qwen3-VL-8B | 按评估比较现有 7B–14B 级和 27B 级端点 | 8B 回到一个候选 |
| 外部 API（OpenAI 兼容、Claude API）是可选 | MVP 使用外部 OpenAI 兼容服务器。Claude API 是开发和评估写入方 | 测试中的密钥处理（§9.4）和不使用 Ollama 不变 |
| 向 `StoryboardFile` 添加键并保存 | 辅助应用专用制作计划（§6）。不写应用文件。仅导出到分镜文件 | |
| 共享提示词为空，每个片段完整 Context-IR | 由评估在空与简短自然语言共享文本之间决定（§5.4） | |
| 阶段 0–7（prompt-pN） | 阶段 H0–H7（prompt-hN）和评估 E1–E7 | 原样使用 Phase 0 结果（附录 A.2–A.4） |
| 应用中的 `POST /api/enhance` 等 | 要加入应用的内容：`capabilities`、`validate`、`draft`、任务管理、GPU 预留（§10） | 单独的 PR 和发布 |

## 附录 E. 2026-11-30 的方针变更（v0.13.1 和映射键）

基于用户提供的《H3 Prompt Studio（暂定名）实现方案 —— PK 兼容修订版》。与 2026-11-26 版本（附录 A.6）的差异如下。

| 2026-11-26 版本 | 本版本 | 备注 |
|---|---|---|
| 基线为 v0.12.2 | 基线为 v0.13.1，最旧支持版本也是 v0.13.1（§2.4、§7） | 确认 v0.12.2 各项在 v0.13.1 中未变 |
| 本地 LLM 的首个候选是与应用共享的 Qwen3.5-9B | 首个评估候选为 Qwen3-VL-4B，最轻候选为 2B，9B（包括 MLX 4-bit）为高质量候选（§9.1、§9.6） | 采用哪个由评估决定（§12.4）。不要先把 4B 定为标准 |
| 自研生成组件为 H6（应用方案 Q5/Q6） | 把验证 L0–L2 移到 H0 之后立即（§11） | L0–L2 可与 H1 和 H2 并行 |
| 向应用加入返回权重位置的 API（`capabilities` 的一部分） | 不需要，因为 v0.13.1 的 `GET /api/text-encoders` 返回位置和清单（§2.7、§10） | 在 `capabilities` 中保留各编码器约束和 32B 是否存在 |
| 未考虑生成编码器 | 分别选择写文本的 LLM 和生成 `text_encoder`（§1.2 的 9、§6、§7.4、§8） | 轻量编码器不能用于续写、链式生成、自定义片段或音频指定（§2.7、§5.2）。不要自动切换 |
| 对白：目标为 9B 时只对白做读音标注 | 分开保留原对白、读音和发送文本。9B 评估读音标注；Qwen3-VL 系模型先按原字符使用（§7.4） | 用实际音频确认 |
| 评估为 E1–E7 | 保留 E1–E7，并加入分离写入方和读取方的 R1–R6（§12.4） | 把所附方案的 A–F 重命名为 R1–R6 |
| 不使用 llama.cpp、MLX 运行时或 Ollama | 不变。可使用 MLX 格式权重文件 | 按 2026-11-26 用户指示 |
