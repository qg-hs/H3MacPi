# 重构计划 — 迁移到 src、分离放大、可切换的设计

[English](REFACTOR_PLAN.md) | 简体中文 | [繁體中文](REFACTOR_PLAN.zh-HK.md)

2026-11-11 编写（main e61cc28、v0.8.1 之后不久）。本文档只是计划，代码尚未改动。
[确认] 是调查仓库后确认的事项，[估算] 是估算或未确认的预期。

## 1. 结论（先说）

- **可以迁移到 src。** 分为 5 个文件夹（core、io、model、gpu、upscale），公开头文件放在 `include/`。`#include "h3_x.h"` 的写法通过 `-I` 保持，因此源码内容不变，只需 `git mv`。
- **在此之前，先把构建产物从根目录移出。** 现在根目录除了 78 个源码文件，还混有约 200 个 `.o`、`.d`、可执行文件。杂乱的大部分是这些，处理起来比移动源码更安全。
- **放大作为“构建时编入的模块”分离。** 不做成运行时加载的插件（dylib）（§5.3）。引擎分为 `libh3upscale.a`，应用改为 `Upscaler` 协议和注册表。
- **可切换的设计，按每个切换轴放置“描述符表”。** 有 6 个轴（§6）。不抽象到 GPU 内核内部。
- **合格条件所有阶段共通：“输出 1 个比特都不变”。** 改变行为的改动不纳入本计划。

## 2. 现状 [确认]

- **根目录直下**：C／Objective-C 源码 42 个、头文件 36 个、`h3_shaders.metal`，合计约 55,000 行。Markdown 23 个、`Makefile`、构建产物（`.o`、`.d`、`libh3.a`、测试和工具的可执行文件约 60 个）也在同一位置。
- **大文件**：`h3_gpu.m` 8,243 行、`h3_shaders.metal` 7,075 行、`h3_dit.c` 5,313 行、`h3.c` 3,544 行。这 4 个占全部的 44%。
- **放大的引擎侧**（`h3_vsr*`、`h3_seedvr2*`、`h3_latent_upscale`，12 个文件约 9,400 行）：
  - 来自 `h3.c`、`h3.h`、`h3_dit.c`、`h3_host.c`、`h3_plan.c`、`h3_weights.c` 的引用为 0。公开头文件也是分开的（`h3_vsr.h`、`h3_seedvr2.h`、`h3_latent_upscale.h`）。在 C 层已经分开。
  - 剩下的联系在 GPU 层：`h3_gpu.m` 中有 VSR 函数 34 个、SeedVR2 函数 27 个（提及 264 行），`h3_gpu.h` 中 41 行，`h3_shaders.metal` 中 108 行。
  - 它们一起放在 `libh3.a` 中（`Makefile` 的 `LIB_C`）。
- **放大的应用侧**：
  - `VideoUpscaler` 是持有 9 个 case 的 enum。按 case 的分支在 `VideoUpscale.swift`（1,523 行）中有 48 处，`ModelManagerView.swift` 中 9 处，`GenerationViewModel+API.swift` 中 4 处。
  - 模型准备在 `SwiftVRModelSetup.swift`（714 行）、`SeedVR2ModelSetup.swift`（480 行）、`OpenH3ModelSetup.swift`（588 行）3 个文件中，形式几乎相同。
- **切换的现状**：
  - `getenv("H3_…")` 的名称有 158 种，散落在源码中。
  - HyperFlow、GGUF、Ref2VA 的分支在 `h3.c` 中有 67 行，`h3_dit.c` 中有 42 行。
  - 注册式有 1 个先例：ccv 的注意力计算（`h3_gpu_ccv_attention.mm`）在启动时的构造函数中调用 `h3_gpu_register_ccv_*`，作为 `libh3.a` 之外的对象被链接。
- **依赖路径的地方**：
  - `native/H3MacPi/Sources/CH3/include/` 中的 6 个符号链接（如 `../../../../../h3.h`）。
  - `Package.swift` 的 `-L<仓库根> -lh3` 和 `h3_gpu_ccv_attention.o`。
  - `package_app.sh` 的 `cp "$repo_root/h3_shaders.metal"`。
  - 着色器在 CLI 和测试中按名称读取工作目录的 `h3_shaders.metal`（`h3_gpu.m:401`）。
  - 测试中的 `#include "../h3_gpu.h"` 等 5 处。
  - 文档中的文件名：`UPSCALE_PLAN.md` 56、`SPEEDUP_ROADMAP.md` 30、`HYPERFLOW_PLAN.md` 21、`TECHNICAL.md` 18、`BUILD.md` 6。
- **与上游的关系**：虽然是 antirez/h3.c 的 fork，但 remote 只有 origin，独立提交有 524 个。没有引入上游的运维，所以移动失去的东西很少。

## 3. 目标与不做的事

- **目标**
  - 让根目录只保留成为入口的东西（README、LICENSE、Makefile、主要文档）。
  - 通过文件夹就能看出“哪个文件属于哪个部分”。
  - 即使去掉放大，生成引擎也能构建，测试也能通过。
  - 添加新的放大方式、模型系列时，只需触碰 1 张表和 1 组文件。
- **不做的事**
  - 计算的重写、内核的合并、速度的改善（另行作业）。
  - 公开 C API（`h3.h` 等）的名称和参数变更。
  - 应用的保存格式、API 值的变更（`VideoUpscaler` 的 rawValue、项目文件）。
  - 运行时加载的插件。

## 4. 文件夹方案

```
include/            公开头文件（Swift 读取的 6 个）: h3.h h3_vsr.h h3_seedvr2.h
                    h3_latent_upscale.h h3_lora_extract.h h3_refmod.h
src/
  core/             h3.c h3_internal.h h3_host.* h3_memory.* h3_plan.* h3_json.h
  io/               h3_safetensors.* h3_gguf.c h3_weights.* h3_quant.*
                    h3_av_reader.* h3_av_writer.* h3_tokenizer.*
  model/            h3_dit.* h3_dit_schedule.* h3_adaln_curve.* h3_attention_cache.c
                    h3_hyperflow.* h3_lora.* h3_lora_extract.c h3_refmod.c
                    h3_text_encoder.* h3_vision_encoder.* h3_multimodal.*
                    h3_video_vae.* h3_video_encoder.* h3_audio_vae.*
  gpu/              h3_metal.* h3_gpu.* h3_gpu_ccv_attention.mm shaders/
  upscale/          h3_vsr*.c h3_vsr_internal.h h3_seedvr2*.c h3_seedvr2_internal.h
                    h3_latent_upscale.c
tools/              在当前 tools/ 上增加 3 个 h3_build_*.c
tests/              原样保留
build/              .o .d libh3.a 和可执行文件（不纳入 git）
plans/              *_PLAN*.md SPEEDUP_ROADMAP.md website-*.md note-handoff.md
native/H3MacPi/     原样保留（改名见 §9 的待定事项）
docs/               原样保留（Pages 的发布源）
```

- **分成 5 个的理由**：1 个文件夹容纳 6~20 个文件，依赖方向为单向（按 upscale → model → io、gpu → core 的顺序使用下层。只有 `h3.c` 是统合整体的角色，使用 model）。
- **不再进一步拆分**：把 `model/` 再拆成 vae、encoder、dit 的方案，因为文件数太少而不采用。
- **`#include` 不变**：把 `-Iinclude -Isrc/core -Isrc/io …` 加到 `CFLAGS`。禁止跨文件夹 include 的规则，如果需要，在阶段 4 之后加入。
- **留在根目录的文档**：README、BUILD、GUIDE、API、GGUF、REFMOD、TECHNICAL、THIRD_PARTY_NOTICES（各 2 种语言）。因为站点和发布说明链接到它们，所以不移动。

## 5. 放大的分离

### 5.1 引擎侧

- **分出 `libh3upscale.a`。** 内容是 `src/upscale/` 的全部。让 `libh3.a`（生成）能在没有放大的情况下链接。
- **拆开 GPU 层。** 把 `h3_gpu.m` 中 VSR、SeedVR2 的部分（3 处：从 3635 行、从 3858 行、从 7148 行，以及 SeedVR2 的节）移到 `src/upscale/h3_gpu_vsr.m`、`h3_gpu_sv2.m`。
  - 前提：只在 `h3_gpu.m` 内部可见的结构体和辅助函数需要放到 `src/gpu/h3_gpu_internal.h`。需要暴露多少尚未调查 [估算：数十个]。在阶段 4 开始时数。
- **拆开着色器。** 在 `src/gpu/shaders/` 中放置 `common.metal`、`dit.metal`、`vae.metal`、`vsr.metal`、`seedvr2.metal` 等，构建时拼接成 1 个 `h3_shaders.metal`。
  - 运行时的读取（按名称读取 1 个文件，只信任 bundle 的 Resources）不变。
  - 用测试确认拼接结果与当前文件是相同的内核集合。
- **采用注册式的范围**：C 的放大本来通过别的 API（`h3_vsr_*`、`h3_seedvr2_*`）调用，所以引擎侧不需要注册表。需要的是 GPU 启动时的准备（管线生成），采用与 ccv 相同的 `h3_gpu_register_*` 形式。

### 5.2 应用侧

- **创建 `Upscaler` 协议**，把 9 种方式各自做成 1 个类型。它持有：
  - id（与当前 rawValue 相同的字符串）、显示名、说明、是否为试验性。
  - 可用条件（OS、GPU、模型有无）以及不可用时的理由。
  - 可选的倍率与大小上限、预计时间。
  - 所需模型（发布源、文件、哈希、许可证）和准备界面。
  - 执行（帧输入 → 输出、进度、中止）。
- **在注册表**（`UpscalerRegistry`）中排列，选择界面、模型管理、API、菜单都遍历这张表。把 60 多处的 case 分支移到类型内部。
- **共通化模型准备。** 把 3 个 `*ModelSetup.swift` 中相同的部分（下载、校验、转换、进度界面）合成 1 个，各方式的差异放在描述符中 [估算：1,800 行 → 900 行左右]。
- **Swift 目标**：从 `H3Engine` 中把 `H3VSR.swift`、`H3SeedVR2.swift`、`H3LatentUpscaler.swift` 分到 `H3Upscale` 目标。应用的放大代码集中到 `Sources/H3MacPi/Upscale/`。
- **Real-ESRGAN、MetalFX 和标准**作为不使用引擎的方式列在同一张表中。

### 5.3 不做成运行时插件的理由

- **签名与公证**：在 Hardened Runtime 下，没有同一团队签名的 dylib 无法加载。外部人员制作的插件，除非放宽限制，否则无法运行。
- **安全**：这个应用朝着不执行外部代码的方向构建，例如不读取工作目录中的着色器。插件与此背道而驰。
- **内部边界不稳定**：放大直接使用 GPU 的内部函数和着色器。把它固定为 ABI，会在每次改进速度时成为束缚。
- **需求**：分发只有 1 个 DMG，添加方式的人只有开发者。构建时切换就足够了。
- **将来的选择**：如果因为内存方面的考虑（在放大期间可靠地释放生成模型）而想要分离，有改为独立进程（XPC）的途径。如果按协议分开，那时的改动只需限于执行部分。

## 6. 可切换的设计

切换的轴、现在的持有方式、提案：

| 轴 | 例子 | 现在 | 提案 |
|---|---|---|---|
| 模型系列 | 普通 H3、HyperFlow（FL2VA／Ref2VA） | `h3.c`、`h3_dit.c` 的分支 109 行 | 描述符 `h3_model_family`（块数、低秩布局、可用步数、不可用功能、采样器）的表 |
| 权重格式 | safetensors、GGUF、int8 ConvRot | 已集中到 `h3_weights.c` | 只需把各格式的读取器做成函数表（小改动） |
| 计算方式 | int8 缓存、常驻、SSD 流式加载 | `h3_plan.c` 和 `h3.c` | 把方式描述符（所需内存、是否需要 TensorOps）集中到 `h3_plan` |
| 注意力计算 | MPSGraph、ccv | 注册式（已完成） | 保持原样 |
| 采样器 | 普通、重新加噪（Turbo／DMAD）、HyperFlow | `h3_dit_schedule.c` 与按 LoRA 的自动设置 | 采样器描述符表 |
| 放大 | 9 种方式 | 应用的 enum | §5.2 |

- **应用向引擎询问能力。** 现在“HyperFlow 下不能使用 LoRA”等知识同时存在于引擎和应用中。让描述符可以从 `h3.h` 读取，应用界面遵循它。
- **把环境变量做成 1 张表。** 在 `src/core/h3_options.c` 中列出名称、默认值、说明，源码用 `h3_option_int("…")` 读取。添加列出清单的工具，以及查找文档中没有的名称的测试。158 个当中，实验残留而不再使用的在此次删除。
- **不抽象的地方**：去噪的 1 个步骤内部、内核调用、VAE 瓦片。在这里加入函数指针只会降低可读性，也没有切换的需求。
- **大文件的拆分**（与切换无关，只是拆文件）：
  - `h3_gpu.m` → 启动与管线／张量／线性与注意力／卷积／量化／（放大见 §5.1）。
  - `h3_dit.c` → 权重加载／块执行／流式加载／参考条件化。
  - `h3.c` → 加载与销毁／生成流程／串联生成／工具用 API。

## 7. 阶段

各阶段是 1 个分支，向 main 合并时每次 1 个阶段。不要与功能添加混在一起。

| # | 内容 | 变化的部分 | 风险 | 规模 [估算] |
|---|---|---|---|---|
| 0 | 取基线：`make test`、HyperFlow 实权重比对、普通 H3、HyperFlow、放大 3 种方式的输出哈希、应用的构建与启动 | 无（只有记录工具包） | 无 | 半天 |
| 1 | 将产物输出到 `build/` | `Makefile`、`.gitignore`、`Package.swift`（`-L`）、`BUILD.md` | 小 | 半天 |
| 2 | 将源码移到 `src/`、`include/`（只含 `git mv` 的提交），随后修正路径 | `Makefile`、6 个符号链接、`package_app.sh`、测试的 5 处 include、着色器位置 | 中（机械但范围广） | 1 天 |
| 3 | 将计划文档移到 `plans/`，修正文档中的文件名 | 仅文档 | 小 | 半天 |
| 4 | 放大引擎侧的分离（§5.1）：拆分 GPU 层和着色器，创建 `libh3upscale.a` | `h3_gpu.m`、`h3_shaders.metal`、`Makefile`、`Package.swift` | 中~大（内部头文件的抽出） | 2~3 天 |
| 5 | 放大应用侧（§5.2）：协议、注册表、准备共通化 | 仅 Swift | 中（界面与 API 回归） | 3~4 天 |
| 6 | 描述符表（§6）：按模型系列 → 采样器 → 计算方式的顺序 | `h3.c`、`h3_dit.c`、`h3_plan.c`、应用的条件分支 | 中 | 3~4 天 |
| 7 | 环境变量表 | 整个引擎（机械） | 小 | 1 天 |
| 8 | 拆分大文件 | `h3_gpu.m`、`h3_dit.c`、`h3.c` | 小~中 | 2 天 |

- **顺序的理由**：1~3 不改变内容，所以先完成。4 放在 5 之前，是因为 Swift 目标的划分方式跟随库的划分方式。6 以后相互独立，按需要的顺序推进即可。
- **阶段 2 的规则**：把只做移动的提交与修正路径的提交分开。这样 `git log --follow` 和 `git blame` 就能跨移动追踪。
- **停止点**：只做 1~3 就达到“根目录整理干净”的目的。4、5 是“放大分离”，6、7 是“可切换的设计”。阶段被切分得无论停在哪里都不会留下中间形态。

### 进展

- **阶段 0（2026-11-11）**：基线在 `h3c/refactor-baseline/`。`check_engine.sh`（5 个小型生成、潜空间放大、SwiftVR、SeedVR2 的 1 张图和视频）、`check_app.sh`（应用的放大 8 种方式和生成 1 条、`/api/upscalers` 的响应）、`compare.py`。
  - 了解到的事情：即使代码相同，转成 H.264 后的视频大约每 3 次有 1 次会出现几个级别的差异（只有连续的部分帧。编码器抖动）。比对使用潜空间文件、编码前的帧、原始输出，mp4 则看是否在抖动范围内。
  - 应用无法读取 `~/Documents` 下的文件（会停在 macOS 的权限对话框）。检查的输入输出放在 `~/models/refactor-check/`。
- **阶段 1（9eb052d）**：产物在 `build/`（`build/libh3.a`、`build/obj/`、`build/bin/`）。`make h3_tests` 等名称可以照原样使用。
- **阶段 2（7662bf7 是仅移动，1411e82 是路径修正）**：`make test`、引擎比对、应用比对（放大 8 种方式、生成 1 条）与基线一致。着色器复制到 `build/bin/h3_shaders.metal`（工具在工作目录中找不到时读取可执行文件旁边）。
- **阶段 3**：把计划文档和站点维护笔记移到了 `plans/`。
- **阶段 4（197f491）**：分为 `libh3.a`（生成）和 `libh3upscale.a`（放大）。
  - 从 `h3_gpu.m` 把约 1,450 行放大的 GPU 代码移到 `src/upscale/h3_gpu_vsr.m`、`h3_gpu_sv2.m`。共享的只有 `src/gpu/h3_gpu_internal.h`（GPU 和张量对象、11 个辅助函数）。
  - 内核名通过 `h3_gpu_register_kernels` 在加载时注册。不链接放大的程序（如 `h3_generate_cli`）不创建放大的管线。
  - 着色器是 `h3_shaders_core.metal`、`h3_shaders_vsr.metal`、`h3_shaders_seedvr2.metal` 3 个。拼接后的 `build/h3_shaders.metal` 与拆分前的文件 1 个字节都不差（MD5 一致）。把主体进一步拆成 dit、vae 是阶段 8。
  - `libh3.a` 中放大的符号为 0（用 `nm` 确认）。`make test`、引擎和应用比对与基线一致。
  - 了解到的事情：`tests/bench_dit.c`、`test_real_dit.c`、`test_semantic_dit.c` 在 main 版本时参数数量不匹配，无法编译（不在 `make test` 中）。本计划没有修复。
- **阶段 5**：把应用的放大集中到了 `Sources/H3MacPi/Upscale/`。
  - 方式为 `UpscalerMethod`（`Upscale/Methods/` 中 6 个文件、9 种方式），下载的模型为 `UpscalerModel`（SwiftVR、SeedVR2、Open-H3 的 `…Kit`）。在 `UpscalerRegistry` 中排列。
  - `VideoUpscaler` 的 enum 作为 API 和记录使用的名称保留下来。各方式的 `switch` 变为 0 处，选择界面、模型管理、`GET /api/upscalers` 都遍历注册表。新方式只需 3 处：“enum 的 case、类型、注册表 1 行”。
  - Swift 包装（`H3VSR.swift`、`H3SeedVR2.swift`、`H3LatentUpscaler.swift`）分到了 `H3Upscale` 目标。
  - **暂缓的事项**：3 个 `*ModelSetup.swift` 的下载与校验的共通化。因为不重新进行 20GB 级的下载就无法确认，所以没有着手。
  - **未确认的事项**：对选择界面和模型管理界面的目视确认（“准备模型…”工作表的打开/关闭、准备中显示的更新）。编译、API 响应、放大 8 种方式和生成的输出与基线一致。
- **阶段 6**：把描述符表放在 `src/model/h3_model_family.c`（公开侧为 `h3.h`）。
  - **模型系列**（`h3_model_family`）：步数选项与默认值、可做的事（LoRA、重新加噪、步复用、层精简、自定义 sigma、音频偏移、注意力缓存、曲线形 AdaLN）、调度表的生成方式。`h3_generate` 中“HyperFlow 下不可用”的判定变成了 `h3_model_family_problem`（文案和顺序相同）。`h3_dit.c` 中询问哪些可用的地方也读取表。
  - **采样器**（`h3_sampler`）和**计算方式**（`h3_compute_mode`）也做成了表。
  - 应用丢弃了 HyperFlow 步数的副本（`hyperflowSteps` 等），改为通过 `H3ModelFamily.stepChoices`、`defaultSteps`、`can(_:)`、`ComputeMode.needsTensorOps` 向引擎询问。
  - **仍按名称分支的地方**：HyperFlow 本身的说明文字、内存参考值、API 拒绝文案（`isHyperFlow` 有 7 处）。因子化线性层和 2 时间步 AdaLN 等块形状的差异仍是 `h3_dit.c` 中的 `dit->hyperflow`（这是结构，不是策略）。
  - **权重格式**表（§6 第 2 行）没有制作。因为它已经集中在 `h3_weights.c` 中，即使做成表，读取侧也不会改变。
- **阶段 7**：在 `src/core/h3_options.c` 中，把引擎读取的 160 个环境变量全部列出，附上领域、取值、说明。
  - 源码用 `h3_option("H3_…")` 读取（内容只是 `getenv`）。`tools/check_options.py`（已加入 `make test`）会让表中没有的名称、未被读取的行、直接调用 `getenv` 的情况报错。用 `build/bin/h3_options` 查看列表。
  - **没有删除任何变量。** 哪些不需要由使用者判断，因此没有着手。
- **阶段 8**：拆分了大文件（内容只是移动）。
  - `h3_gpu.m` → `h3_gpu.m`（设备、张量、命令）、`h3_gpu_blocks.m`、`h3_gpu_linear.m`、`h3_gpu_attention.m`、`h3_gpu_conv.m`。共享的是 `h3_gpu_private.h`。
  - `h3_dit.c` → `h3_dit.c`（公开 API 与去噪流程）、`h3_dit_setup.c`、`h3_dit_weights.c`、`h3_dit_block.c`。共享的是 `h3_dit_private.h`。变成跨文件的 40 个辅助函数加上了 `h3_dit_` 前缀。
  - `h3.c` → `h3.c`（`h3_generate`）、`h3_params.c`、`h3_references.c`、`h3_conditioning.c`、`h3_plan_generation.c`。共享的是 `h3_private.h`。
  - 着色器主体 → `h3_shaders_core.metal`、`h3_shaders_tensorops.metal`、`h3_shaders_blocks.metal`。拼接结果与拆分前相同（MD5 一致）。
  - 最大的文件约 2,000 行（拆分前为 8,243 行）。
  - **遗留事项**：`h3_generate` 是 1 个函数，约 1,350 行。拆分函数内部不能只靠移动完成，因此本计划没有触碰。

## 8. 合格条件

- **所有阶段**：`make test` 和翻译键检查通过。阶段 0 的哈希（生成 mp4 的解码结果、放大的输出帧）一致。应用能带签名构建、启动并生成 1 条。
- **阶段 2**：源码内容差异为 0（`git diff -M --stat` 会列出 100% rename。例外是测试的 5 处 include）。
- **阶段 4**：只用 `libh3.a` 就能链接 `h3_generate_cli`，且不包含放大的符号（用 `nm` 确认）。拼接后着色器的内核名集合与拆分前相同。
- **阶段 5**：对 `VideoUpscaler` 做 switch 的地方为 0。已保存的项目和 API 的 `upscaler` 值原样通过。
- **阶段 6**：`h3.c`、`h3_dit.c` 中不再残留按系列名称的分支（改为读取描述符）。

## 9. 需要决定的事项与待定

**2026-11-11 的决定**：文件夹按 §4 分为 5 个。计划文档移到 `plans/`（接受旧链接失效）。先推进到阶段 5。上游（antirez/h3.c）没有更新，也没有引入的计划。`native/H3MacPi` 的名称不改。

以下是决定之前的问题（作为记录保留）。

1. **文件夹的划分方式**：§4 的 5 个是否可以。也有更扁平（只有 `src/` 和 `src/upscale/`）的方案。扁平方案更轻松，但 55,000 行会留在 1 个文件夹里。
2. **计划文档的移动**（阶段 3）：移到 `plans/` 后，过去的发布说明和提交中的链接（例：`UPSCALE_PLAN.md`）仍指向旧位置。`blob/main/…` 的链接会失效。是否可以失效，还是留在根目录。
3. **`native/H3MacPi` 的名称**：是试作时期的名称，内容是 H3MacPi。改成 `app/` 更容易理解，但构建缓存、操作手册、发布步骤都会改变。本计划采用不触碰的方案。
4. **做到什么程度**：只做阶段 1~3／做到 5／全部。
5. **时机**：不要与下一个功能的工作重叠。如果有进行中的分支，移动后的合并会很麻烦。

## 10. 风险与未确认事项

- **`h3_gpu.m` 内部需要抽出的量**尚不清楚。如果太多，就只把放大的 GPU 代码放到单独文件，暂缓分离到 `libh3upscale.a`（在阶段 4 内判断）。
- **着色器的拆分**：尚未调查哪些内核使用公共函数和常量。拆分后顺序错误会导致无法编译（属于立刻能发现的失败）。
- **关闭 TensorOps 的构建**（相当于 M1~M4）也需要在相同条件下确认。
- **改变 `.o` 的放置位置会改变 ccv 的链接**（`Package.swift` 直接指向 `h3_gpu_ccv_attention.o`）。发布构建带 ccv，所以阶段 1 必须确认。
- **如果今后有计划引入上游（antirez/h3.c）**，移动后手工操作会增加。如果有计划，请在阶段 2 之前告知。
- 所有规模估算都是 [估算]。
