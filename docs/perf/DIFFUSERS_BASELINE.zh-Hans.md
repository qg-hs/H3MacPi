# Diffusers 引入计划 P0：基准测量与缓冲寿命

[English](DIFFUSERS_BASELINE.md) | 简体中文 | [繁體中文](DIFFUSERS_BASELINE.zh-HK.md)

测量日期：2026 年 11 月 17 日  
对象：`DIFFUSERS_H3_ADOPTION_PLAN.md` 的 P0，以及根据其结果追加的 P0b（8.2 节、4.1 节）  
分支：`diffusers-p0`（在 `52372a9` 上加入测量用的改动和 P0b 的改动）

第 3~7 节的数值是引入 P0b 之前（`activated` 拥有专用缓冲的状态）的测量。引入 P0b 之后，int8 路径的活性区域从 158.4 变为 116.4 KiB/token。P0b 之前的状态可以用 `H3_DISABLE_DIT_ACTIVATED_IN_QKV=1` 复现。

## 1. 结论

1. **在这台 Mac（M5、24GB）的应用设置下，DiT 的内存并不构成制约。** DiT 阶段的峰值为「固定部分＋158.3 KiB×token 数」，即使是 960×544、15 秒（55,785 token）也只有 10.4~10.9GiB。先到达极限的是时间。该条件下 20 步约需 2.9 小时，其中 87% 是 Attention（第 5 节）。
2. **活性区域全部是实内存。** GPU 只要写过一部分的缓冲，所有页面都会常驻。int8 路径的 `qkv` 只用了三分之一，但整个缓冲都在消耗内存（第 7 节）。
3. **在不分割的情况下把活性区域减少了 26%（P0b，默认启用）。** 让 `activated` 与 `qkv` 缓冲共用，并把 `qkv` 缩小到该大小，就从 158.4 变为 116.4 KiB/token。输出在视频的 17 种配置和静态图模型的 4 种配置上，帧（图像）与 latent 都按位一致（8.2 节。其中 2 种配置不在共用范围内，用于确认仍按原样工作）。这比计划书中 P1（FFN 分割）的纸面估算（35 KiB/token）更大，而且没有内核改动。
4. **SDPA 的执行方式（full／chunked）不改变内存，时间差也在 6% 以内。** 「通过切换方式减少内存」的方案没有效果（第 6 节）。
5. **内存预估（`h3_plan.c`）在 int8 路径上高估了 2~4GiB。** 原因是把所有模式都用了 BF16 路径的系数（199.5 KiB/token、固定 4GiB）（第 4 节）。P0b 把 int8 路径的系数改为 126 KiB/token，并改为计入 LoRA 文件的大小（4.1 节）。
6. **文本编码器在 T2V 中约 6 秒，不到整体的 1%。** ClipProj（P3）在时间上的优势在 T2V 中并不存在。另一方面，512×512、5 秒时文本编码器（4.75GiB）是整个进程的峰值。
7. **时间测量必须在 AC 电源下进行。** 这台 Mac 设置为电池供电时启用低电力模式，DiT 会慢约 1.7 倍（第 5 节）。

## 2. 测量条件

| 项目 | 内容 |
|---|---|
| 硬件 | MacBook Pro（Mac17,2）、Apple M5、统一内存 24GB、macOS 27.0（26A428） |
| 模型 | 已导入应用的「MiniMax-H3 GGUF」（DiT 为 `minimax_h3_fl2va_pruned-Q4_K.gguf`，文本编码器为 `qwen3vl_32b_minimax_h3-Q4_K_M.gguf`）。公开版的 BF16 checkpoint 不在这台 Mac 上 |
| 执行路径 | int8 缓存（`dit_int8_v2.cache`）。与应用「高速、int8 缓存」相同的设置：`H3_ATTENTION_CACHE`、`H3_INT8_STREAM_MLP=1`、`H3_QWEN_PREFETCH_DEPTH=1` |
| 近似 | 全部禁用：whole-velocity reuse 1、core reuse 1、无 token reduction、无 fast attention（ccv） |
| prompt／seed | "A cat playing with a ball of yarn."／7 |
| 执行 | `tools/perf/p0_run.sh`（以上述设置启动 `build/bin/h3_generate_cli`，并保留设置 JSON 和日志） |
| 计测 | `H3_MEMORY_TRACE=1`（各阶段的 footprint 最大值）、`H3_PROFILE=1`、`H3_SDPA_LOG=1`，以及本次新增的 `H3_DIT_ARENA_TRACE=1` |

日志、设置 JSON、视频、用于比较的帧和 latent 都在 `~/H3MacPi-models/diffusers-p0/`（仓库之外）。

用例：

| 用例 | 尺寸 | 帧数 | DiT 的 token 数 |
|---|---|---|---|
| A | 512×512 | 124（5 秒） | 9,895 |
| B | 768×768 | 124（5 秒） | 21,735 |
| C | 960×544 | 362（15 秒） | 55,785 |

`h3_generate_cli` 默认不设置 `H3_INT8_STREAM_MLP`。这种情况下 int8 的 MLP 权重约 10.8GiB 会为所有块常驻，256×256、22 帧时 DiT 阶段的 footprint 也会达到 11.3GiB。`docs/TECHNICAL.md` 中的「768×768、15 秒峰值 21.09GiB」是这个 CLI 默认值下的数值，不是应用的设置。与应用比较的测量必须设置上面三个变量。

## 3. 各阶段的内存

footprint 的最大值（GiB）。2 步的执行。

| 阶段 | A | B | C |
|---|---|---|---|
| 文本编码器 | 4.75 | 4.75 | 4.75 |
| 加载 DiT 之后 | 2.08 | 2.11 | 2.14 |
| DiT 去噪 | 3.94 | 5.73~5.75 | 10.44~10.90 |
| 视频 VAE 解码 | 3.84~4.49 | 4.10~4.70 | 5.31~5.41 |

- 整个进程的峰值在 A 中是文本编码器，在 B、C 中是 DiT。
- 视频 VAE 的峰值即使相同条件的执行也会波动约 0.5GiB。

## 4. DiT 内存的构成

| | A | B | C |
|---|---|---|---|
| 活性区域（分配量＝常驻量） | 1.50GiB | 3.28GiB | 8.42GiB |
| 每 token | 158.4 KiB | 158.3 KiB | 158.3 KiB |
| DiT 峰值 − 活性区域 | 2.44GiB | 2.46GiB | 2.31GiB |
| `h3_plan.c` 的预估 | 5.9GiB | 8.1GiB | 14.6GiB |
| 实测的 DiT 峰值 | 3.94GiB | 5.74GiB | 10.73GiB（第 2 次为 10.90GiB） |

- 2 步的执行中，DiT 峰值 ≒ 2.4GiB ＋ 158.3 KiB × token 数。
- 步数增加时固定部分也会增加。A 的 20 步中，加载后为 2.41GiB，DiT 峰值为 4.27GiB，比 2 步大 0.33GiB（AdaLN 的调度与步数成正比）。20 步的固定部分约为 2.75GiB。**2 步的缩短执行的峰值比 20 步的峰值小约 0.33GiB**，所以对缩短执行的值要加上这个差。
- 按此公式达到已安装内存 85%（`h3_plan.c` 判定为「紧张」的边界）的是 24GB 约 11.7 万 token，16GB 约 7.2 万 token。这是外推，实测只到 5.6 万 token。
- P0b 之后每 token 为 116.4 KiB，按同样计算 24GB 约为 15.9 万 token，16GB 约为 9.7 万 token（外推）。内存预估开始判定为「紧张」的点，在 24GB 上从约 8.6 万 token 变为约 13.6 万 token（固定 4.0GiB，系数 199.5→126 KiB）。
- SDPA（full 方式）内部的分配为 0.2~0.3GiB，与序列长度无关，几乎恒定。

### 4.1 内存预估的系数（P0b 中修改）

`h3_plan.c` 的 DiT 阶段预估为「固定 4.0GiB＋每 token 的系数＋每个文本行 64 KiB＋常驻的权重」。改动有两点。

- **把 int8 路径的系数改为 126 KiB/token。** 对象是具有张量运算单元的 GPU（M5），且既不是 SSD streaming 也不是 HyperFlow 的情况（`h3_plan_input.dit_int8`）。构成为：宽度 5,376 的 BF16 有 4 个（`hidden`、`mod_attention`、`attention_output`、token reduction 的退避部分），宽度 7,168 的 3 个，宽度 14,336 的 1 个，int8 的宽度 14,336 的 1 个。实测为 116.4 KiB/token（无 token reduction）。其他路径，以及静态图的预估（`h3_image.c`。直接流式处理 int8 ConvRot 的路径也在共用范围内，但预估没有改），仍为原来的 199.5 KiB/token。
- **加入 LoRA 文件大小的 1.3 倍。** 在按块流式处理的方式下，LoRA 的系数在去噪期间会留在 GPU 上。1.29GiB 的 LoRA 使 DiT 阶段的峰值增加了 1.61GiB（4,547 token、4 步时从 2.97 变为 4.58GiB）。此前没有计入，被 BF16 系数的余量掩盖了。

固定部分的 4.0GiB 没有改。实测的固定部分为 2.45GiB（2 步）~2.78GiB（20 步），差额约 1.2GiB 成为余量。core reuse 会追加 2 个宽度 5,376 的缓冲（实测 137.5 KiB/token），但没有计入系数。约 6 万 token 以内可容纳在固定部分的余量中。

| 配置（有共用） | token | 实测的 DiT 峰值 | 新的预估 |
|---|---|---|---|
| A、2 步 | 9,895 | 3.56GiB | 5.2GiB |
| A、20 步 | 9,895 | 3.88GiB | 5.2GiB |
| B、2 步 | 21,735 | 4.86~4.87GiB | 6.6GiB |
| C、2 步 | 55,785 | 8.67GiB | 10.7GiB（原为 14.6GiB） |
| 512×512、2 秒、LoRA、4 步 | 4,547 | 4.58GiB | 6.2GiB |
| 512×512、2 秒、resident、2 步 | 4,547 | 20.82GiB | 22.5GiB |

## 5. 时间

AC 电源（无低电力模式）下的值。A 为 20 步的执行，B、C 为 2 步的执行。

| | A | B | C |
|---|---|---|---|
| 文本编码器 | 6.2 秒 | 6.2 秒 | 6.2 秒 |
| 去噪 1 步（full 方式） | 28.2 秒 | 94~96 秒 | 528~531 秒 |
| 其中 Attention（推算） | 15.7 秒（56%） | 68 秒（71%） | 461 秒（87%） |
| 其中 Attention 以外（推算） | 12.5 秒 | 27 秒 | 68 秒 |
| 视频 VAE 解码 | 62 秒 | 107 秒 | 301 秒 |
| 20 步的去噪 | 565 秒（实测） | 约 32 分（换算） | 约 2.9 小时（换算） |

- A 的 20 步整体为 635 秒。构成为去噪 89%、视频 VAE 解码 10%、文本编码器 1%。每步的时间稳定在 28.0~28.8 秒。
- Attention 的时间按序列长度约 2 次方增长（A→B 为 1.9 次方，B→C 为 2.0 次方），其余约按 1 次方增长。序列越长 Attention 越占主导。
- 「Attention」与「其以外」的划分是推算。full 方式的 SDPA 不计入 profile 的 GPU 时间（`root-gpu`），而 chunked 方式会计入，因此把 full 方式下的「墙上时间 − `root-gpu`」作为 Attention 的时间。
- 在达到 24GB 的 85% 的约 11.7 万 token 处，按这种增长方式 1 步需要 30 分钟以上。在这台 Mac 上，时间会比 DiT 内存更早成为实用上的极限。

**电源的影响：** 这台 Mac 设置为「电池供电时低电力模式」（`pmset -g custom`）。电池供电时 A 的 1 步为 47.3 秒（AC 电源的 1.68 倍），C 约为 1,000 秒（1.89 倍）。内存值不随电源变化。比较时间的测量在 AC 电源下进行，并在执行前后记录电源（`tools/perf/p0_run.sh` 会写入 JSON 和日志）。本次测量中，09:08~10:30 的执行（`b768_s2_chunked`、`c960_s2_full`、`a512_s2_base`／`share1`／`share2`、`b768_s2_share2`、`a512_s20_full`）是电池供电，`b768_s2_full` 中途换了电源。这些时间不使用。在 AC 电源下重测的执行名称以 `_ac` 结尾。

## 6. SDPA 的执行方式

M5 上的默认是 full（MPSGraph 的一次调用）。与 `H3_SDPA_MODE=chunked` 做了比较。AC 电源，各 1 次，2 步。

| | full（第 1／2 步） | chunked（第 1／2 步） | DiT 峰值 full／chunked |
|---|---|---|---|
| A | 30.6／31.9 秒 | 33.2／32.9 秒 | 3.94／3.94GiB |
| B | 95.9／94.3 秒 | 91.3／92.8 秒 | 5.73／5.75GiB |
| C | 531.0／527.7 秒 | 513.6／496.9 秒 | 10.90／10.44GiB |

- 内存没有差别（C 的 0.3~0.5GiB 之差，与相同 full 方式两次执行为 10.73 和 10.90GiB 的程度相当）。int8 路径中 Q、K、V 从一开始就以 head-major 创建，所以 chunked 方式不需要 scratch，full 方式也没有在内部实体化分数矩阵。
- 时间差在 6% 以内，A 中 full 略快，B、C 中 chunked 略快。各只测 1 次，无法确定优劣。
- 计划书 P0 项目 9、10 中的「长序列下 SDPA 方式的自动选择」，作为减少内存的手段没有效果。

## 7. 分配量与常驻量

**GPU 只要写过一部分的缓冲，所有页面都会常驻。** 单独探针（分配 1GiB 的 BF16 缓冲，用 GPU 拷贝只写前四分之一）的结果：

| 时点 | 进程的 footprint | 1GiB 缓冲的常驻量 |
|---|---|---|
| 刚分配后 | 无变化 | 0 |
| GPU 写入前四分之一后 | +1.03GiB | 1.00GiB |
| GPU 又写入末四分之一后 | 无变化 | 1.00GiB |

只是分配的缓冲不消耗内存，但一旦绑定到 GPU 运算，包含未写入的部分在内整体都会变成实内存。计划书 2.3 节中保留的这一点，答案是「不是表面的分配量，而是实内存」。

`H3_DIT_ARENA_TRACE=1` 在释放 DiT 时显示各活性区域的分配量与常驻量。3 个用例中所有区域的分配量与常驻量都一致。

## 8. 不伴随分割的削减

### 8.1 活性区域的生命周期表

`allocate_activations()`（`src/model/h3_dit_setup.c`）分配、`run_block()`（`src/model/h3_dit_block.c`）使用的区域。宽度是每 token 的元素数，KiB 是每 token 的字节数（BF16 为 2 字节，int8 为 1 字节）。「区间」是下面步骤的编号，表示该区域内容存活的范围。

通常 H3、int8 路径（M5）中一个块的步骤：

1. （仅块 0 和 token reduction 的边界）AdaLN：`hidden` → `mod_attention`
2. QKV 投影＋归一化＋RoPE：`int8_activation`（宽度 5,376。若尚未量化则从 `mod_attention` 量化）→ `query`、`key`、`value`
3. SDPA：`query`、`key`、`value` → `attention_heads`
4. Attention 输出投影：`attention_heads` → `int8_activation`（宽度 7,168）→ `attention_output`
5. attention gate＋MLP AdaLN＋量化：`hidden`、`attention_output` → `hidden`（就地）、`int8_activation`（宽度 5,376）
6. MLP：`int8_activation`（宽度 5,376）→ FC1+SwiGLU → `activated` → 量化 → `int8_activation`（宽度 14,336）→ FC2 → `mlp_output`
7. MLP gate＋下一块的 AdaLN＋量化：`hidden`、`mlp_output` → `hidden`（就地）、`int8_activation`（宽度 5,376。由下一块的步骤 2 读取）

| 区域 | dtype | 宽度 | KiB／token | 存活区间（int8 路径） | 别名、共用 | 其他路径的用法 |
|---|---|---|---|---|---|---|
| `hidden` | BF16 | 5,376 | 10.5 | 始终 | 无 | 相同 |
| `mod_attention` | BF16 | 5,376 | 10.5 | 1→2（仅块 0 与边界） | 无 | BF16、非融合、ConvRot、HyperFlow 中每块 1→2 |
| `query`、`key`、`value` | BF16 | 7,168×3 | 42.0 | 2→3 | 无 | 相同 |
| `qkv` | BF16 | 21,504（P0b 之后，int8 路径为 14,336） | 42.0（同上 28.0） | 前 7,168 宽度用于 3→4（作为 `attention_heads`） | `attention_heads`、`mod_mlp` 使用同一缓冲 | BF16 的 QKV 投影在步骤 2 使用全宽。HyperFlow 放置原始 Q（宽度 7,168）和 FC1 门的一半（宽度 14,336）。token reduction 在其后方退避原来的 `hidden` |
| `attention_output` | BF16 | 5,376 | 10.5 | 4→5、6→7（作为 `mlp_output`） | `mlp_output` 使用同一缓冲 | 相同 |
| `activated` | BF16 | 14,336 | 28.0 | 仅在 6 之内 | P0b 之后，int8 路径中与 `qkv` 同一缓冲（8.2 节） | HyperFlow 在步骤 2 放置原始 K（宽度 7,168） |
| `int8_activation` | int8 | 14,336 | 14.0（按 128 行单位向上取整） | 在 2、4、5→6、6、7→下一个 2 处内容被替换 | 4 种用途共用 | 仅 int8 路径 |
| `int8_activation_scales` | F32 | 14 | 0.06 | 同上 | 同上 | 同上 |
| `fc1` | BF16 | 28,672 | 56.0 | 仅在 6 之内 | 无 | 仅 BF16 的非融合 MLP（int8 路径不分配） |
| `lowrank_tmp` | BF16 | 最大 rank | — | — | 无 | 仅 HyperFlow |
| `core_input`、`core_residual` | BF16 | 5,376×2 | 21.0 | 跨步 | 无 | 仅当 core reuse 为 2 以上 |

活性区域全部在生成开始时分配，直到生成结束都不释放。因此「生命周期」有意义的地方，只是判断区间不重叠的区域能否放在同一内存中。int8 路径中以下组合不重叠。

- `attention_heads`（3→4）与 `activated`（6）。`activated` 的 14,336 宽度可容纳在 `qkv` 的 21,504 宽度中。
- `query`、`key`、`value`（2→3）与 `activated`（6）。
- `mod_attention`（1→2）与 `attention_output`（4→7）。

### 8.2 让 `activated` 与 `qkv` 共用（P0b，默认启用）

把 int8 MLP 的活性（`activated`，宽度 14,336）放在 `qkv` 缓冲中，而不是专用缓冲。实现在 `allocate_activations()`（`src/model/h3_dit_setup.c`）中。内核、形状、绑定 offset 都没有改。

- **可以共用的理由：** FC1 写入 `activated` 的时点，`qkv` 缓冲中的其他内容已经不再使用。`attention_heads` 已被 Attention 输出投影读完。MLP 的输入（`mod_mlp`。只有不融合输入量化的路径才会放在 `qkv` 中）在 FC1 之前由另一条路径量化到 `int8_activation`。
- **`qkv` 的大小：** 如果 QKV 投影也是 int8，投影会直接写入 `query`、`key`、`value`，因此把 `qkv` 从宽度 21,504 缩小到 14,336。token reduction 把原来的 `hidden` 退避到 `qkv` 后方（缩小时使用量之后）。容纳不下时，把 `qkv` 按该大小扩大。
- **不在范围内（仍分配专用缓冲）：** BF16 的 MLP（M1~M4、SSD streaming。一边读 `mod_mlp` 一边写 `activated`）、HyperFlow（原始 Q 放在 `qkv`、原始 K 放在 `activated`，同时存在）、禁用活性区域别名的诊断配置、保留 BF16 权重的诊断配置。
- **禁用：** `H3_DISABLE_DIT_ACTIVATED_IN_QKV=1` 可回到专用缓冲。

| | 无共用 | 有共用（默认） |
|---|---|---|
| 活性区域（KiB／token） | 158.4 | 116.4 |
| A、2 步的 DiT 峰值 | 3.94GiB | 3.56GiB |
| B、2 步的 DiT 峰值 | 5.74GiB | 4.87GiB |
| C、2 步的 DiT 峰值 | 10.90GiB | 8.67GiB |
| A、20 步的 DiT 峰值 | 4.27GiB | 3.88GiB |
| core reuse 2 时（KiB／token） | 179.5 | 137.5 |

输出的比较。用有共用（默认）与无共用（`H3_DISABLE_DIT_ACTIVATED_IN_QKV=1`）执行相同的生成，比较编码前 RGB 帧的全部字节和保存的 latent 文件（`tools/perf/p0_pair.sh`）。未特别注明的为 512×512、49 帧（4,547 token）、2 步、int8 缓存、通常 H3。

| 配置 | 结果 |
|---|---|
| 基本（T2V） | 一致 |
| A（512×512、124 帧）的 20 步 | 一致（在设为默认之前实施） |
| 不融合输入量化（`H3_DISABLE_FUSED_INT8_MLP_INPUT=1`） | 一致 |
| token reduction | 一致 |
| core reuse 2（4 步） | 一致 |
| token reduction＋core reuse 2（4 步） | 一致 |
| LoRA（Turbo 4 步、4 步） | 一致 |
| 指定首帧（5,067 token） | 一致 |
| Ref2VA、参考图 1 张（5,067 token、Ref2VA 用缓存） | 一致 |
| SDPA 使用 chunked 方式 | 一致 |
| FC2 使用按行的 scale（`H3SPIKE_INT8_ROW_FC2=1`） | 一致 |
| 256×256、9 帧（531 token） | 一致 |
| 45 个块（`H3SPIKE_LAYERS=45`） | 一致 |
| resident（无缓存，int8 权重全部常驻） | 一致 |
| HyperFlow H3 Flash INT8 ConvRot（4 步。不在共用范围内） | 一致（活性区域两者均为 169.0 KiB/token，无变化） |
| B（768×768、124 帧、21,735 token） | 一致（整体时间为 308.8 秒和 302.1 秒） |
| C（960×544、362 帧、55,785 token） | 一致（整体时间为 1,364.7 秒和 1,362.6 秒） |

静态图模型（`build/bin/h3_image_cli`，比较 PPM 图像与 latent）：

| 配置 | 结果 |
|---|---|
| P-H3-Image（直接流式处理 int8 ConvRot 的路径）、1024×1024、1,041 token | 一致（活性区域 160.0→118.0 KiB/token） |
| MiniMax H3 Image（相同路径）、1024×1024、1,037 token | 一致 |
| P-H3-Image＋参考图 1 张（编辑）、768×768、2,592 token | 一致 |
| P-H3-Image＋LoRA、768×768（带 LoRA 时变为 BF16 的 SSD streaming，不在共用范围内） | 一致（活性区域两者均为 116.5 KiB/token，无变化） |

token reduction、core reuse、LoRA、按行 FC2、45 个块的执行，已确认输出与基本执行不同（设置生效）。不融合的路径 GPU 的 dispatch 数多了 100（50 块×2 步）。

未验证：M1~M4 与 SSD streaming 的路径（不在共用范围内，分配不变。未在这台 Mac 上执行）、唇同步（音频固定）、片段续接、参考视频、ccv 的 Attention（带 `CCV_DIR` 的构建）。这些在块内的处理都与已验证的配置相同。

### 8.3 其他候补

| 候补 | 预计 | 状态 |
|---|---|---|
| 让 `mod_attention` 与 `attention_output` 共用 | 10.5 KiB／token | 未着手。在 int8 融合路径中只在块 0 和边界使用。需先确认 BF16、ConvRot 路径的用法 |
| 让 `h3_plan.c` 的系数按执行路径区分 | 内存不减少，但 int8 路径过大的「紧张」判定会消失 | 已实施（4.1 节） |
| SDPA 方式的自动选择 | 无 | 撤回（第 6 节） |

## 9. GPU API 的行范围支持（计划书 P0 的项目 5）

- int8 的 MLP、线性、量化、QKV 内核全部以 offset 0 绑定缓冲（`h3_gpu_linear.m` 中 56 处，`h3_gpu_blocks.m` 中 239 处）。没有指定行范围的参数。
- 处理行范围的先例有 3 个。BF16 的 TensorOps 线性（`h3_gpu_linear.m`，超过 2,048 行且不超过 3,072 行时按行范围分割并用绑定 offset 处理）、chunked 方式的 SDPA（`h3_gpu_attention.m`，`MPSNDArray` 的字节 offset）、带 `_offset` 的 AdaLN、patch 投影、拷贝。
- 别名张量（`h3_gpu_tensor_alias_*`）需要页边界的 offset，且重叠的别名之间顺序无法保证。用同一张量的另一个名字共用（`attention_heads` 与 `qkv`、本次的 `activated` 与 `qkv`）没有这个限制。

## 10. 复现步骤

```bash
make h3_generate_cli
```

```bash
tools/perf/p0_run.sh a512_s2_full 512 512 124 2
```

按 P0b 之前的分配测量时：

```bash
tools/perf/p0_run.sh a512_s2_base 512 512 124 2 H3_DISABLE_DIT_ACTIVATED_IN_QKV=1
```

要调查某个设置的有无是否使输出按位一致时（执行 2 次，比较帧和 latent。第 6 个参数只加在第 2 次上）：

```bash
tools/perf/p0_pair.sh v_token 512 512 49 2 H3_DISABLE_DIT_ACTIVATED_IN_QKV=1 H3SPIKE_TOKEN_REDUCTION=1
```

单独执行并保留帧和 latent 时，把 `H3SPIKE_DUMP=<文件>` 和 `H3SPIKE_SAVE_LATENT=<文件>` 加到参数中。为了在内存耗尽前停止进程，脚本会设置 `H3_MEMORY_LIMIT_GIB=22`。
