# 下载并导入 GGUF（量化）模型

[English](GGUF.md) | [简体中文](GGUF.zh-Hans.md) | [繁體中文](GGUF.zh-HK.md)

从 H3MacPi v0.6.0 起，可以用量化模型（GGUF）替代官方 BF16 checkpoint（仅 FL2VA 就约 134 GiB）。如果选用推荐文件，下载和存储的总量可降至约 45 GB，最少约 35 GB。

本文介绍如何下载 GGUF 文件并将其添加为模型、如何导入已有的 GGUF 文件，以及相关的工作原理和注意事项。

- [哪些部分提供 GGUF、哪些不提供](#哪些部分提供-gguf哪些不提供)
- [方式 1：下载向导（推荐）](#方式-1下载向导推荐)
- [方式 2：导入已有的 GGUF 文件](#方式-2导入已有的-gguf-文件)
- [导入之后](#导入之后)
- [来源与支持的格式](#来源与支持的格式)
- [已检查的组合](#已检查的组合)
- [HyperFlow H3 Flash](#hyperflow-h3-flash)
- [ComfyUI int8（ConvRot）DiT](#comfyui-int8convrotdit)
- [删除模型与磁盘空间](#删除模型与磁盘空间)
- [工作原理](#工作原理)
- [API](#api)
- [许可](#许可)

## 哪些部分提供 GGUF、哪些不提供

MiniMax H3 模型由若干部分组成。只有权重较大的部分提供 GGUF 版本，其余部分仍来自官方模型。

| 部分 | 来源 | 典型大小 |
|---|---|---|
| DiT（FL2VA：从文本、首帧和末帧图像生成） | GGUF | Q8_0 为 21.4 GB，Q4_K 为 11.4 GB |
| DiT（Ref2VA：从参考图像、视频、音频生成） | GGUF（可选） | 与 FL2VA 大致相同 |
| 文本编码器（Qwen3-VL-32B） | GGUF | H3 专用 Q4_K_M 为 18.2 GB，Qwen 的 Q8_0 为 34.8 GB |
| 视觉部分（vision tower、mmproj） | GGUF（文本编码器文件已包含时不需要） | F16 为 1.2 GB |
| Tokenizer 与配置 | 官方模型（无 GGUF） | 数十 MB |
| 视频与音频 VAE | 官方模型，或 unsloth 的 safetensors（无 GGUF） | 官方 11 GB，unsloth 5.9 GB |

Tokenizer 只是几 MB 的词表，并不是权重，所以没有对应的 GGUF。VAE 也没有以 GGUF 形式发布，但 unsloth 和 Comfy-Org 将其作为单个 safetensors 文件提供（视频 VAE 为 FP16，体积减半），H3MacPi 同样可以读取。

## 方式 1：下载向导（推荐）

1. 使用首次启动时显示的“Set Up the MiniMax-H3 Model”向导完成设置。模型管理器中的“Download and Add…”也会打开该向导。
2. 在“What to download”下选择“GGUF (quantized) and needed parts”。
3. 分别为每个部分选择来源和文件。

   | 部分 | 推荐 | 更小 |
   |---|---|---|
   | DiT（FL2VA） | unsloth 的 Q8_0（21.4 GB，已测试） | Q4_K（11.4 GB） |
   | 文本编码器 | unsloth 的 H3 专用 Q4_K_M（18.2 GB，50 层，含图像部分） | — |
   | VAE | unsloth 的 VAE（5.9 GB，已测试） | — |

   - 如果最看重文本编码器的质量，可以改选 Qwen 自己的 Q8_0（34.8 GB，已测试）。导入时会将其裁剪为实际使用的 50 层（约写入 27 GB），因此需要额外预留这部分空间；它不含图像部分，所以导入时会自动补上 mmproj（F16，1.2 GB）。
   - 如果还要使用参考图像、视频或音频生成，请打开“Include Ref2VA”。
4. 选择“Location”和“Folder name”。它们会决定导入后模型文件夹的位置和名称，下载的文件在导入前也保存在其中（`.downloads`）。即使模型文件夹位于外置磁盘，导入也只在同一磁盘内克隆，因此不会占用双倍空间。
5. 阅读许可说明，然后点击“Download and Import (… GB)”。下载、导入和在模型管理器中的注册都会自动完成。中断的下载会在下次接着进行。

点击按钮前，向导会显示下载大小、导入需要写入的数据量以及目标磁盘的可用空间；如果空间不足（会预留 2 GB 余量），按钮会处于禁用状态。

### 更改来源

每个部分的来源（Hugging Face 仓库）都可以更改。

- 列表按钮会列出已知提供该部分的发布者。
- 下载箭头按钮（或在输入框中按 Return）会读取来源中每个文件的前几个字节，根据文件内容而非文件名列出该部分的文件，因此发布者的命名方式无关紧要。读取结果会被缓存，下次读取可立即完成。
- 列表按钮 →“Custom…”可接受仓库名或 Hugging Face URL：仓库（`https://huggingface.co/owner/name`）、文件夹（`…/tree/main/vae`）、单个文件（`…/blob/main/xxx.gguf`、`…/resolve/main/xxx.gguf`），可以位于 `main` 或其他分支。自定义位置会保留在该部分的列表中，并可通过“Remove Custom”删除。
- 应用会按部分分别记住所选的来源。

应用无法使用的文件仍会列出，并标注“(unsupported: reason)”，但无法选择；参见[支持的格式](#支持的格式)。

## 方式 2：导入已有的 GGUF 文件

如果磁盘上已有 GGUF 文件，请使用模型管理器的“Import GGUF…”功能。

1. **选择文件**：“Add Model Files…”用于添加文件；“Add from Folder…”用于添加文件夹中的文件（会向下查找三层，并跟随链接的文件夹）。应用会检查每个文件，并将其归类为 DiT、文本编码器或视觉部分。FL2VA 与 Ref2VA 的 DiT 张量相同，因此文件名包含 `ref2va` 的文件会按 Ref2VA 处理，你也可以手动切换。“Parts needed”/“Missing parts”会列出其余部分的获取位置，并附带链接和“Download…”按钮。
2. **核对**：查看每个部分由哪个文件提供，以及还缺少什么。
   - 某个部分有多个文件时，请选择要使用的一个。应用会标出指向同一文件的链接，以及大小和类型相同的文件。
   - 对于不会使用的文件，界面会注明原因。
   - “Clone parts from”用于选择 tokenizer、VAE 和配置的来源：模型管理器中的模型、通过“Register Folder…”选取的文件夹，或通过“Download Shared Parts…”获取的官方共享部分（约 6–11 GB）。
   - 界面会显示导入需要写入的内容（例如裁剪后的文本编码器）以及可用空间。
3. **导入**：在 `~/Library/Application Support/H3MacPi/Imported/` 中创建模型文件夹并注册。

## 导入之后

- 模型管理器的信息按钮会显示模型包含的内容（每个部分的格式和大小、AdaLN 形式、层数、缓存、导入记录），以及模型支持哪些功能。
- 要使用 M5 的快速模式，请在 Advanced Settings 中通过“Build Cache…”构建 int8 缓存（约 19 GB）；GGUF 模型同样可以构建缓存。M1–M4 使用 SSD streaming 运行，它会读取仍处于量化状态的 GGUF 权重，并在 GPU 上展开，因此读取量更少。
- 采用曲线形式 AdaLN 的 GGUF DiT 自带条件近似，无需单独的 curve 文件。
- 从 v0.6.1 起，导入时未包含 Ref2VA 的模型可以之后再添加：模型管理器的“…”→“Add Ref2VA…”会从 Hugging Face 下载 Ref2VA DiT GGUF，也可以使用你已有的文件。文本编码器、VAE 和配置会从该模型的 FL2VA 克隆，因此只有 DiT 占用空间。

## 来源与支持的格式

### 已知来源

| 来源 | 部分 | 备注 |
|---|---|---|
| [unsloth/MiniMax-H3-GGUF](https://huggingface.co/unsloth/MiniMax-H3-GGUF) | DiT（FL2VA、Ref2VA）、H3 专用文本编码器、VAE | 默认来源；DiT 采用曲线形式 AdaLN |
| [Qwen/Qwen3-VL-32B-Instruct-GGUF](https://huggingface.co/Qwen/Qwen3-VL-32B-Instruct-GGUF) | 文本编码器（64 层）、mmproj | 官方；导入时裁剪为 50 层 |
| [Abiray/MiniMax-H3-Pruned-GGUF](https://huggingface.co/Abiray/MiniMax-H3-Pruned-GGUF) | DiT | 曲线形式 AdaLN |
| [Abiray/MiniMax-H3-GGUF](https://huggingface.co/Abiray/MiniMax-H3-GGUF) | DiT、文本编码器 | DiT 采用稠密 AdaLN |
| [leejet/MiniMax-H3-GGUF](https://huggingface.co/leejet/MiniMax-H3-GGUF) | DiT、文本编码器 | 曲线形式和稠密形式都有 |
| [molbal/MiniMax-H3-GGUF](https://huggingface.co/molbal/MiniMax-H3-GGUF) | DiT | Q8_CR 和 U16G 不受支持 |
| [realrebelai/MiniMax-H3_GGUFs](https://huggingface.co/realrebelai/MiniMax-H3_GGUFs) | DiT、文本编码器 | DiT 采用稠密 AdaLN（权重与 Abiray 的相同） |
| [joeygambino/MiniMax-H3-x-Z-Image-GGUF](https://huggingface.co/joeygambino/MiniMax-H3-x-Z-Image-GGUF) | DiT | 与 Z-Image 的合并模型；`curve` 文件为曲线形式 |
| [nif0/Qwen3-VL-32B-Instruct-MiniMax-H3-GGUF](https://huggingface.co/nif0/Qwen3-VL-32B-Instruct-MiniMax-H3-GGUF) | 文本编码器（50 层）、mmproj | IQ 类型不受支持 |
| [Comfy-Org/MiniMax-H3](https://huggingface.co/Comfy-Org/MiniMax-H3) | VAE | int8 版本不受支持 |
| [VideoRebirthAI/hyperflow-h3-flash](https://huggingface.co/VideoRebirthAI/hyperflow-h3-flash) | DiT（`fl2va_gguf/`、`ref2va_gguf/`、`fl2va_int8_convrot_comfyui/`、`ref2va_int8_convrot_comfyui/`） | HyperFlow H3 Flash（见下文）；为 ComfyUI 制作的单文件 int8 版本也可以导入。拆分式 diffusers 格式的 int8 版本（`fl2va_int8_convrot/`、`ref2va_int8_convrot/`）不受支持 |

这些来源是通过在下载界面读取文件头整理出来的。每个来源都用大约 Q4 的典型文件测试过，确认能生成一段短视频（见下文“已检查的组合”）。

### 支持的格式

- **量化**：Q8_0、Q4_0、Q4_1、Q5_0、Q5_1、Q2_K–Q6_K、F16、BF16、F32。unsloth 的“UD-…_XL”等混合类型，只要完全由这些类型组成即可使用。
- **不支持**（会列出原因）：
  - 使用 IQ 类型（IQ4_XS、IQ3_XXS 等）、I8 之类的文件
  - 拆分的 GGUF 文件（`-00001-of-00002` 等）
  - safetensors 格式的 DiT 和文本编码器（只能导入 GGUF 和 [ComfyUI int8 格式的 DiT](#comfyui-int8convrotdit)）
  - 采用应用无法读取的数值格式的 VAE（F8、int8 等）
  - 少于 50 层的文本编码器
- **AdaLN 形式**：DiT GGUF 采用曲线形式 AdaLN（即 ComfyUI 的“pruned”形式，约 24 GiB 的权重由一条小曲线代替）或稠密 AdaLN。两种都可用；稠密文件大约大 8 GB。ComfyUI-GGUF 为适配完整量化块而重塑的张量（`comfy.gguf.orig_shape`）会按原始形状读回。
- **文本编码器**：引擎使用 Qwen3-VL-32B 的前 50 层。64 层的文件在导入时会裁剪为这 50 层；H3 专用（50 层）文件则按原样使用。

## 已检查的组合

| 组合 | 检查内容 |
|---|---|
| DiT unsloth Q8_0 + 文本编码器 Qwen Q8_0（裁剪为 50 层）+ mmproj F16 | 数值与官方权重比对（误差在量化误差范围内）、生成 |
| DiT unsloth Q4_K + unsloth H3 专用文本编码器 Q4_K_M + unsloth VAE | 下载、导入、生成 |
| unsloth 的 VAE（视频 FP16、音频） | 用官方 VAE 解码相同的 latent：视频平均 PSNR 51.7 dB，音频 SNR 72 dB（无法区分） |
| unsloth 的 H3 专用文本编码器 | 张量名称和形状与官方权重一致；语言部分在 Q4_K 下相对误差 7%，图像部分逐位一致 |

对于每个已知来源，都使用该来源的 DiT 和文本编码器（尽量采用相同的量化版本），以相同的提示词和种子，通过 SSD streaming 生成一段 3 秒的 512×512 视频，并检查画面和音频（语音）（2026 年 10 月 19 日，Apple M5，24 GB）。对于没有文本编码器的来源，则搭配 unsloth 的 Q4_K_M；对于只有文本编码器的来源，则搭配 unsloth 的 Q4_K DiT。

| 来源 | DiT | 文本编码器 |
|---|---|---|
| unsloth | `minimax_h3_fl2va_pruned-Q4_K`（曲线形式） | `qwen3vl_32b_minimax_h3-Q4_K_M` |
| leejet（pruned） | 与 unsloth 相同的文件 | 与 unsloth 相同的文件 |
| leejet | `minimax_h3_fl2va-Q4_K_M`（稠密） | 与 unsloth 相同的文件 |
| Abiray | `MiniMax-H3-FL2VA-Q4_K_M`（稠密） | `qwen3vl_32b_minimax_h3-Q4_K_M` |
| Abiray（Pruned） | `MiniMax-H3-FL2VA-Pruned-Q4_K_M`（曲线形式） | Abiray 的 `Q4_K_M` |
| realrebelai | `MiniMax-H3-FL2VA-Q4_K_M`（稠密） | `qwen3vl-32B-MiniMax-H3-Q4_K_M` |
| molbal | `minimax_h3_fl2va_pruned_fp8_Q4_0`（曲线形式） | unsloth 的 `Q4_K_M` |
| joeygambino | `MiniMax-H3-fl2va-curve-zs05-Q4_0`（曲线形式） | unsloth 的 `Q4_K_M` |
| Qwen | unsloth 的 `Q4_K` | `Qwen3VL-32B-Instruct-Q4_K_M`（裁剪为 50 层）+ mmproj F16 |
| nif0 | unsloth 的 `Q4_K` | `…-L0-49-Q4_K_M` + mmproj BF16 |

图像部分（mmproj）仅在使用参考图像生成时用到，因此这项检查也覆盖了它的加载。

纯 Q2_K 的 DiT（unsloth 的 `minimax_h3_fl2va_pruned-Q2_K`）生成的视频会出现损坏（人物像融化了一样、背景呈网格状、伴有嗡嗡声）：它的块矩阵全部是 Q2_K，相对 Q8_0 的误差为 27.7%（Q3_K 为 15.6%，Q4_K 为 7.4%）。请使用 Q3_K_M 或更高的量化；H3MacPi 会对这类文件显示警告。Q2_K 文本编码器可以正常使用，但“UD-Q2_K_XL”等混合类型尚未测试。

## HyperFlow H3 Flash

[HyperFlow H3 Flash](https://huggingface.co/VideoRebirthAI/hyperflow-h3-flash)（Video Rebirth）是 MiniMax H3 的衍生模型，其 DiT 经过蒸馏和压缩，以支持少步生成：FL2VA 有 13.7B 参数（47 个 block，其中 18 个使用低秩分解的 linear），Ref2VA 有 13.9B 参数（49 个 block）。文本编码器和 VAE 沿用 MiniMax H3 自带的版本。H3MacPi 支持其 GGUF 文件（`fl2va_gguf/`、`ref2va_gguf/`）；为 ComfyUI 制作的 int8 文件也[可以导入](#int8-文件comfyui-safetensors)（已用 FL2VA 和 Ref2VA 检查）。

- **导入**：与其他 DiT 一样，既可以通过向导导入，也可以从已有的 GGUF 文件导入。共享部分和文本编码器会从已导入的 MiniMax-H3 模型克隆（DiT 本身在 Q4_K_M 下约 9 GB）。FL2VA 和 Ref2VA 都必须使用 HyperFlow（混用会导致导入中止）。
- **生成**：仅支持 4、6 或 8 步（默认 6 步），使用模型自带的 sigma schedule 和 Euler，不使用 CFG。速度预设、denoiser 重用、层数、附加模型（LoRA）、re-noise 和 Open-H3 再生成都不适用（高级设置中会隐藏这些选项；API 会返回 `400` 并说明原因）。切换到常规 MiniMax-H3 模型后，这些功能会恢复。
- **计算模式**：不支持 int8 缓存。选择“int8 cache”时，在至少 24 GB 内存的 M5 上会以常驻（int8）方式运行；其他情况则使用 SSD streaming。
- **记录**：视频的记录文件（`.json`）包含 `modelFamily: "hyperflow"`，其 XMP `AISystemUsed` 为“HyperFlow H3 Flash (MiniMax H3 derivative)”。

在 M5（24 GB）上按 672x384、5 秒、6 步测得（2026-11-09）：

| 模式 | 每步 | 整个运行 | 峰值内存 |
|---|---|---|---|
| HyperFlow，常驻（int8） | 约 30 秒 | 256 秒（应用内 309 秒） | 16.5 GiB |
| HyperFlow，SSD streaming | 约 39 秒（每步读取 7.8 GiB） | 303 秒 | 8.5 GiB |
| 常规 H3 GGUF（Q4_K_M），int8 缓存 | 约 44 秒 | 327 秒 | 15.7 GiB |
| 常规 H3 GGUF（Q4_K_M），SSD streaming | 约 52 秒（10.1 GiB） | 378 秒 | 8.9 GiB |

与参考实现（CUDA 上的 ComfyUI）逐块对比，最终输出与参考实现的差异在常驻（int8）下为 3-8%，在 SSD streaming（BF16）下为 2-5%。

画质（实验性支持）：用同样的三个提示词和种子，与 Turbo LoRA（4 步）、DMAD 和常规 20 步运行进行对比（M5，672x384，5 秒，2026-11-09）。HyperFlow 在 6 步和 8 步下与 4 步的 Turbo 相当，对提示词的遵循程度略好（CLIPScore），帧间闪烁约为其一半。6 步时，细密的毛发可能比 Turbo 略柔和。耗时与 4 步的 Turbo 大致相同，6 步约为其 1.2 倍，8 步约为其 1.45 倍。

| 配置（3 个提示词的平均值） | 时间 | MUSIQ | CLIPScore | Flicker |
|---|---|---|---|---|
| 常规，20 步 | 645 s | 64.6 | 0.914 | 0.82 |
| Turbo LoRA，4 步 | 182 s | 68.1 | 0.858 | 1.97 |
| DMAD LoRA，4 步 | 182 s | 64.3 | 0.831 | 1.40 |
| HyperFlow，4 步 | 170 s | 65.9 | 0.866 | 0.96 |
| HyperFlow，6 步 | 216 s | 67.5 | 0.877 | 1.13 |
| HyperFlow，8 步 | 264 s | 68.7 | 0.853 | 1.22 |

MUSIQ 用于估计画质（越高越好）；flicker 是相邻帧之间的平均亮度变化。不同提示词之间的差异大于不同配置之间的差异，因此这些数据只能作为粗略参考。

Ref2VA（Q4_K_M，9.22 GB）也经过了检查：它可以基于参考图像、参考视频，以及参考图像加参考音频生成（2026-11-10，24 GB 的 M5，672x384，5 秒，每种参考类型各一个片段）。

| 参考 | 常规模型，20 步 | HyperFlow，6 步 | HyperFlow 峰值内存 |
|---|---|---|---|
| 一张图像 | 638 秒 | 225 秒（4 步 184 秒，8 步 280 秒） | 17-18 GiB |
| 一张图像 + 音频 | 698 秒 | 249 秒 | 17 GiB |
| 一段视频 | 2,285 秒 | 1,180 秒 | 19 GiB |

肉眼看上去，两个模型都保留了参考中的人物，也都跟上了参考声音的音高。HyperFlow 的 Ref2VA 声音比常规模型大约响 5 dB；听完全部片段后，带参考音频的那段里，人声略有失真（勉强可以接受）。使用参考视频时，两个模型生成的语速都偏快，但还不至于影响使用。Ref2VA 在三种参考类型下也都能使用 SSD streaming（在 M5 上测得，计算模式设为 SSD streaming，6 步）：一张图像 305 秒，一张图像加音频 324 秒，一段视频 1,426 秒（为常驻模式的 1.2-1.35 倍），峰值内存为 6.8-9.3 GiB。常驻（int8）与 SSD streaming（BF16）的计算精度不同，因此相同种子下背景细节会发生变化，但人物和构图保持不变。在 M5 上模拟 M1-M4（关闭 TensorOps 和较新的 GPU 特性）时，三种类型也都能运行，峰值内存为 10-11 GiB；去噪耗时与 M5 大致相同，VAE 解码耗时约为其三倍（带图像参考时共 425 秒；这些是 M5 GPU 的耗时，并非真实 M1-M4 的）。实际的 M1-M4 Mac 尚未测试。

### int8 文件（ComfyUI safetensors）

来源仓库中 `fl2va_int8_convrot_comfyui/`（16.0 GB）和 `ref2va_int8_convrot_comfyui/`（16.4 GB）目录下的单文件版本也可以导入。它的 120 个普通 linear 采用带 ConvRot 的 int8；低秩分解的 linear 保持 BF16。读取方式与任何 [ComfyUI int8 DiT](#comfyui-int8convrotdit) 相同：加载文件时恢复普通权重，生成时走与 GGUF 相同的路径（4、6 或 8 步、模型自带的 sigmas、低秩运算）。这并不是 ComfyUI 的旋转 int8 运算，因此无法获得 ComfyUI 那样的速度优势。GGUF 仍是标准选择；int8 文件只是一种替代方案。

在 M5（24 GB）上，与 Q4_K_M GGUF 在相同条件下测得（672×384，5 秒，6 步，seed 42，2026-11-11；“setup”指从开始生成到开始去噪的时间）：

| 模型，计算模式 | 准备 | 去噪 | 总计 | 峰值内存 |
|---|---|---|---|---|
| int8 文件，常驻（int8） | 16 秒 | 158-162 秒 | 230-235 秒 | 15-16 GiB |
| GGUF Q4_K_M，常驻（int8） | 13 秒 | 173-184 秒 | 243-254 秒 | 18 GiB |
| int8 文件，SSD streaming | 9 秒 | 248 秒 | 314 秒 | 6.9 GiB |
| GGUF Q4_K_M，SSD streaming | 9 秒 | 218 秒 | 285 秒 | 6.7 GiB |

- 在常驻模式下，int8 文件的耗时短 10-20 秒，峰值内存占用低 2-3 GiB（在 GGUF 运行之后再次测量时为 233 秒）。低秩 linear 在 GGUF 中补齐到 256 的倍数，在 int8 文件中补齐到 64 的倍数，因此矩阵更小（block 1 的 FC1：1792 对 1664）——这是我们对这一差异的理解。使用 SSD streaming 时，int8 文件每步读取的数据更多（约 16 GB 对约 8 GB），耗时多 29 秒。每种各运行了一两次。
- 相同种子下，int8 文件和 Q4_K_M 生成的画面细节不同（PSNR 19-23 dB）：人物类型与构图相同，两者都没有出现损坏。目前尚未判断哪个更好。
- 权重：所有未量化的张量都与 GGUF 的对应张量相同，int8 矩阵的差异在 2-8% 以内，低秩乘积的差异在 2.5-14% 以内（GGUF 的 up 和 down 都是 Q4_K，因此乘积的差异比单个矩阵更大；在 6 个 FL2VA 层和 15 个 Ref2VA 层上测得）。SSD streaming 会把 FL2VA 最后一个 block 的 int8 FC1 分两半读取；单元测试确认，分别恢复两半与先恢复整体再拆分得到的比特完全相同。
- 与 ComfyUI 的参考 dump 相比，int8 文件的差异更大（最后一个 block 为 20%，Q4_K_M 为 5%）。该 dump 是用 Q4_K_M 权重生成的，因此这并不意味着 int8 文件精度更低。两者与 BF16 输出的接近程度尚未在 H3MacPi 中测量。
- FL2VA 只检查了文生视频，音频尚未经过试听检查。

Ref2VA 的 int8 文件（`ref2va_int8_convrot_comfyui/`，16.4 GB，49 个 block）在相同条件下进行了检查（2026 年 11 月 11 日，24 GB 的 M5；参考素材和提示词与 GGUF Ref2VA 检查相同）：

| 参考，计算模式 | int8 文件，总计 | 其中去噪 | 峰值内存 | GGUF Q4_K_M 总计，峰值 |
|---|---|---|---|---|
| 图像，常驻（int8） | 230 秒 | 156 秒 | 16 GiB | 234 秒，17 GiB（同日）；225 秒，18 GiB（前一天） |
| 图像 + 音频，常驻（int8） | 244 秒 | 172 秒 | 17 GiB | 249 秒，17 GiB（前一天） |
| 视频，常驻（int8） | 1,187 秒 | 449 秒 | 18 GiB | 1,180 秒，19 GiB（前一天） |
| 图像，SSD streaming | 305 秒 | 241 秒 | 7.0 GiB | 305 秒，6.8 GiB（前一天） |

- 四种情况均未出现生成错误，与 GGUF 一样保留了参考中的人物（面部、头发、项链）。全尺寸帧中未发现损坏。使用参考声音时，音高中位数为 177.8 Hz（参考 172 Hz，GGUF 181.8 Hz），说明音高跟上了参考。
- 耗时和内存占用与 GGUF 大致相同。int8 文件在 FL2VA 中表现出的优势（10-20 秒）在 Ref2VA 中并不明显（同日图像运行仅相差 4 秒，各运行一次）。
- 相同种子下，画面细节与 GGUF 不同（PSNR 15-19 dB：衣服和背景有变化，人物相同）。目前尚未判断哪个更好。
- 使用视频参考时，int8 文件的声音比 GGUF 大约响 6 dB（平均 -17.6 dB 对 -23.1 dB）。其余三种情况的差异在 1 dB 以内。音频尚未经过试听检查。
- 权重对比与 FL2VA 相同（未量化张量一致，int8 矩阵差异在 8.1% 以内）。
- 4 步和 8 步（在 M5 上以常驻模式运行；两个 FL2VA 文本提示词和 Ref2VA 图像参考，各运行一次）也未出现生成错误，而且没有发现可见损坏。它们比 GGUF 多花 5-12 秒（其中一次多 51 秒），峰值内存为 15-17 GiB。int8 文件在 4、6、8 步下的帧间闪烁数值更高（1.8-2.4，4 步时为 1.0-1.4）；不过画面本身不同，因此不能归因于格式。

模拟 M1-M4（关闭 M5 的 TensorOps 和较新的 GPU 特性，使用 SSD streaming）时，int8 文件的四种情况也都没有出现生成错误：FL2VA 文生视频，以及 Ref2VA 使用图像、图像加音频和视频参考。总耗时分别为 417 秒、426 秒、448 秒和 1,395 秒，峰值内存为 10-11 GiB，与相同模拟条件下的 GGUF 大致相同（这些是 M5 GPU 的耗时，并非真实 M1-M4 的）。全尺寸帧中未见损坏，音高也跟上了参考。尚未在真实的 M1-M4 上检查。

## ComfyUI int8（ConvRot）DiT

面向 ComfyUI 分发的 int8 量化 DiT 同样可以导入：单个 `.safetensors` 文件，为每个 linear 层保存一个 int8 权重（`…weight`）、每行的 scale（`…weight_scale`）以及描述格式的 JSON（`…comfy_quant`）。带“ConvRot”的文件也可读取——这类文件会在量化前用 Hadamard 矩阵按每 256 列一组旋转权重的列。这是导入功能唯一接受的 safetensors 布局，而且仅适用于 DiT。

- **导入**：步骤与 GGUF 相同。可通过“Add Model Files…”或“Add from Folder…”选择文件，也可以把向导的来源指向该仓库。格式会显示为“INT8 ConvRot”（无旋转时为“INT8”）。文本编码器、VAE 和配置来自其他文件或基础模型，这一点和 GGUF 一样。
- **FL2VA 和 Ref2VA 共用一个文件**：如果元数据（`merge_strategy`）同时标明 FL2VA 和 Ref2VA，该合并文件会分别作为两个 transformer 放置（在同一磁盘上克隆，因此不占用额外空间）。如果单独为 Ref2VA 选择了文件，则以该文件为准。
- **读取方式**：加载时，引擎会对 int8 值进行反旋转，并将每一行乘以其 scale，恢复为普通权重。此后完全按普通 MiniMax H3 的方式计算：int8 缓存（M5）和 SSD streaming 都已检查；附加模型（LoRA）和速度设置走相同的代码路径，但尚未用这种格式尝试。SSD streaming 按原样读取 int8 值，并在 GPU 上恢复，因此每步读取量只有 BF16 的一半（约 19 GB）。
- **步数不会自动改变。** 对于合并了少步蒸馏的模型，请在 Advanced Settings 中设置其制作时所用的步数。

**已检查**（M5，24 GB，672×384，5 秒）：[OliviaRossi/Minimax-H3-Hybrid-DMAD-PDMD](https://huggingface.co/OliviaRossi/Minimax-H3-Hybrid-DMAD-PDMD) 的 int8 文件（`Minimax-H3-Hybrid-DMAD-PDMD_int8.safetensors`，20.3 GB，revision `474da26c`）——这是一个融合了 FL2VA 和 Ref2VA 的 AdaLN，并把 DMAD（8 步）和 PDMD LoRA 折叠进权重的合并模型。生成时未使用额外 LoRA，采用 6 步、Euler 和 audio shift 3。

| 计算模式 | 文生视频 | 参考图像（Ref2VA） | 峰值内存 |
|---|---|---|---|
| int8 缓存（M5） | 251 秒 | 261 秒 | 4.5-6.1 GiB |
| SSD streaming | 400 秒 | 418 秒 | 6.7 GiB |

- 解码：引擎结果与单独编写的 numpy 计算一致（四个矩阵均无差异），SSD streaming 使用的 GPU 解码与 CPU 解码逐位一致（单元测试）。全部 208 个矩阵与 FL2VA Q4_K 权重的差异在 7-8.4% 以内（如果旋转错误，差异会约为 140%）。
- 在一个暗色 Ref2VA 场景中，用两个种子将合并模型与 20 步的普通模型以及堆叠 DMAD 和 PDMD LoRA 的 6 步普通模型进行了比较。合并模型渲染的面部更亮、光照更均匀，最接近参考图像中的人物；但它对提示词“dim room lit only by a small lamp”的遵循程度也最差（背景会向参考照片中的房间漂移）。差异的成因尚未查明。用该合并模型生成的片段音频经过试听，没有问题。
- SSD streaming 也在 M1-M4 模拟中运行过（关闭 M5 的 TensorOps 和较新的 GPU 特性）：文生视频 527 秒，参考图像 543 秒，峰值内存 10.8 GiB。去噪耗时与 M5 大致相同，VAE 解码耗时约为其三倍。人物和构图与 M5 在相同种子下的结果一致（PSNR 35 dB 和 29 dB），GPU 解码测试在模拟中也通过了。这些是 M5 GPU 的耗时，并非真实机器的耗时；真实的 M1-M4 Mac 尚未检查。
- 限制：W6A8 等其他量化格式和 safetensors 文本编码器不受支持。HyperFlow H3 Flash 的 int8 文件见[上一节](#int8-文件comfyui-safetensors)。ConvRot 的分组大小必须是 4 的幂（SSD streaming 最高支持 256）。尚未在高分辨率（1344×768）或 8 步下检查。

## 删除模型与磁盘空间

GGUF 导入会在同一磁盘上以 APFS 克隆的方式放置文件，因此导入几乎不占空间；也正因如此，模型之间以及模型与下载的原始文件之间可以共享数据。

模型管理器的“…”→“Delete…”：

- 即使只是取消注册，模型的生成缓存（int8 缓存等）也会立即删除（之后可以重建）。
- 勾选“Also delete the model files”并再次确认后，模型文件夹会被移到废纸篓。清空废纸篓能释放多少空间，会根据 APFS 的克隆跟踪来计算；与其他模型或原始文件共享的数据仍会保留，因为它们仍在使用。
- 删除最后一个模型时，还会一并删除已下载的共享部分和 GGUF 文件，以及没有模型使用的缓存。

## 工作原理

- **下载**：直接从 Hugging Face 下载，支持按文件断点续传。来源列表通过 HTTP range 请求读取每个文件的头部（GGUF 的键/值和张量表，safetensors 文件的 JSON），并调用引擎自身的检查功能为文件分类。
- **导入**：使用 DiT、文本编码器和视觉部分的 GGUF，再加上基础模型的 tokenizer、VAE 和配置，构建一个布局与官方模型相同的模型文件夹（`FL2VA/`，如有 Ref2VA 则还有 `Ref2VA/`），并将文本编码器裁剪为实际使用的 50 层。导入记录保存在 `h3c-import.json` 中。
- **生成**：量化后的 GGUF 权重会在使用时于 GPU（Metal）上展开为 BF16，再用现有的矩阵 kernel 计算；矩阵不会以量化形式直接相乘。SSD streaming 则按量化形式读取，因此读取量更少。ComfyUI int8 DiT 会在加载时恢复为普通权重，这一步在 CPU 上完成（SSD streaming 时为 GPU）。

引擎侧的细节参见[技术参考中的曲线形式 AdaLN](TECHNICAL.md#curve-form-adaln-experimental-h3_adaln_curve) 以及 `h3_gguf.c`、`h3_quant.c`、`h3_shaders.metal`。

## API

应用的 JSON API（`127.0.0.1:8420`）提供同样的功能；每个请求都需要 API token（见 [API](API.md#api)）。

| 端点 | 作用 |
|---|---|
| `GET /api/models/import/downloads?kind=dit&repo=…` | 获取某个部分的下载选项（`dit`、`ref2va`、`textEncoder`、`vision`、`shared`）；`repo` 可接受名称或 URL。如果请求由其他站点的网页发出，则返回 `403`（外部 `Origin`，或 `Sec-Fetch-Site: cross-site` / `same-site`）；脚本和 `curl` 不受影响 |
| `POST /api/models/import` | 导入 GGUF 文件（以及 ComfyUI int8 格式的 DiT）：`files` 或 `folder`、`base_model` 或 `base_path`、`name`、`dry_run` |
| `GET /api/models/detail?id=…` | 模型包含的内容（详情界面），以及模型的 `family`（`h3` 或 `hyperflow`）和所需 `steps` |
| `POST /api/models/remove` | 取消注册（缓存会被删除）；`delete_files` 还会把文件移到废纸篓，仅适用于直接位于 `Imported/` 下的文件夹、默认下载文件夹，或在应用内注册过的文件夹（模型管理、向导、导入）；其他文件夹（仅通过 `POST /api/models/add` 注册的，或在应用开始记录注册方式之前注册的）会保留，并列入 `refused`，可在模型管理窗口中删除；`dry_run` 只计算 |
| `POST /api/models/add` | 将文件夹注册为模型 |
| `POST /api/models/add_ref2va` | 为没有 Ref2VA 的模型添加 Ref2VA：GGUF 模型用 `file` 指定 Ref2VA DiT 文件，`dry_run` 只生成计划（官方模型只能生成计划） |

## 许可

- MiniMax H3 模型（官方模型以及 unsloth 等提供的 GGUF 转换版本）依照 [MiniMax H3 Community License Agreement](https://huggingface.co/MiniMaxAI/MiniMax-H3/blob/main/LICENSE) 发布。
- HyperFlow H3 Flash（Video Rebirth）作为 MiniMax H3 的 Model Derivative，在同一 MiniMax H3 Community License Agreement 下分发。它并非 MiniMax 的官方产品。
- 基于 MiniMax H3 权重制作的合并模型和量化转换版本（包括 ComfyUI int8 格式的）同样是 MiniMax H3 的 Model Derivatives。请查看其来源声明的许可，以及合并进来的任何内容（如 LoRA）所适用的许可。
- Qwen 的文本和图像部分（Qwen3-VL-32B-Instruct）依照 [Apache License 2.0](https://huggingface.co/Qwen/Qwen3-VL-32B-Instruct-GGUF) 发布。
- 也请查看每个来源自身的许可。下载和使用前请阅读每份许可，并遵守其条款。
