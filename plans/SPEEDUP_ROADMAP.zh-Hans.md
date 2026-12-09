# H3MacPi / h3.c 加速路线图

[English](SPEEDUP_ROADMAP.md) | 简体中文 | [繁體中文](SPEEDUP_ROADMAP.zh-HK.md)

T2V/Ref2V 加速工作的待办清单，于 2026-09-27 商定，附有每项工作背后的分析与测量。这是一份工程工作日志，不是打磨过的文档——它记录了尝试过什么、什么有效、什么无效以及为什么，这样就不必把推理重做一遍。

2026-09-27 与用户商定，此前审阅了 techno-edge 的 MiniMax-H3 加速文章（turbo 步数、int8 VAE、稀疏注意力 Sol-Attn/SLA/VSA）以及 Sol-Attn。第 3 项（int8 视频 VAE）最先实现（2026-09-27）：F32 transformer VAE 解码器的 36 个 block linear 运行在 M5 int8 kernel 上，`H3_VAE_INT8=0` 可退出。实测 512x512/124 帧/4 步：VAE 解码 108.0s → 37.0s，VAE GPU 峰值 9.45 → 2.83 GiB，端到端 250–270s → 186s；相对 F32 的 PSNR 为 46.4 dB（最差帧 44.9），视觉上完全一致。

第 1、2 项随后完成（2026-09-27，面向 v0.2.0）：SpeedMode 的 quality/fast/fastest = 精确 / 45 层 + core reuse min(4, steps/5) / 再加 token reduction。实测 512x512/39fr/20 步：232.6s / 82.3s / 73.7s。叠加 40 层 + core 6 + token reduction + int8 行 FC2（61.0s）会把主体抹糊；仅 int8 行 FC2 没有带来加速，因此未采用。相对精确模式的 PSNR 对每种近似都约为 12 dB（轨迹改变构图）——请以视觉判断。LoRA 条目新增了 `recommendedSteps`（从 "4step" 名称自动识别）来驱动步数。

剩余待办，按推荐顺序排列：

## 1. 在 app/API 中暴露引擎已实现的加速开关

一个速度预设：`dit_layers` 45/40、`core_reuse` 4/6、`token_reduction`、`use_int8_row_fc2`（h3.h:77-92 称这些为 "validated"）。`core_reuse>1` 与 `denoise_reuse>1` 互斥（h3.c 中有检查）。在此之前 H3Engine.swift 根本没有传 `token_reduction`/`use_int8_row_fc2`。工作量小。

**状态：已完成** — 见上文的条目总结（SpeedMode quality/fast/fastest）。

## 2. Turbo LoRA 步数预设

4/8 步——用户在 `~/Documents/work/h3c/lora` 中有 FL2V turbo 4step v1.1/v1.2、8step v1.0 和 `minimax_h3_ref2v_turbo_4step_v0.1`。为每个 LoRA 条目添加 "recommended steps" 字段。H3 本身已经无需 CFG。

**状态：已完成** — 见上文的条目总结。

## 3. int8 视频 VAE

**状态：已完成** — 见本文档开头。

## 4. 未融合 LoRA

**状态：已完成** 2026-09-28，推送为 `fe0ad33`。GPU 权重重打补丁配随机舍入，支持所有计算模式与叠加；不再有融合缓存。参见另行记录的多 LoRA 叠加工作（验证过的 QKV/FC1 布局事实、随机舍入要求、成本、设计）。

## 5. Sol-Attn 风格块稀疏注意力

arXiv 2607.24027。DiT 的联合注意力使用 MPSGraph 内置的 SDPA（`h3_gpu.m` 的 `h3_gpu_sdpa`）——因此这首先需要一个自定义 Metal flash-attention kernel（参考：philipturner/metal-flash-attention，MIT，与 ccv/Draw Things 同源）。算法：64 token 的 Q/KV 块，代理分数 = mean(Q_blk)·mean(K_blk)，每个 query 块阈值 tau = mu + beta·sigma，跳过的块用零阶项近似，前 20% 的步数和第一层使用稠密计算（在 NVIDIA 上约 85% 稀疏度，端到端 2-3x）。工作量大（从零编写自定义 Metal flash-attention + 稀疏选择 kernel，有真实的正确性风险）。

**状态：进行中，已大量原型验证，尚未集成。** 这一项是迄今为止调查最多的工作。下面总结每一轮。

### 微基准测试（2026-09-28）

路线图本身要求的门槛检查，在写 kernel 之前进行：一个独立工具链接 `libh3.a` 公开的 `h3_gpu.h`，在从真实 H3MacPiSpike 运行中读到的真实序列长度下，单独计时 `h3_gpu_sdpa_bf16` 与四个 block linear（qkv/out/fc1/fc2）（曾临时在 `h3_dit.c` 中加入 `H3_DEBUG_ROWS`，随后还原）。关键是，将 SDPA 与 int8 量化的 linear（`h3_gpu_linear_int8_bf16`，匹配真实 M5 默认 fast path——`dit->int8_qkv`/`int8_mlp`/`int8_attention_out`）比较，而不是与普通 BF16 linear 比较，因为量化加速了 linear 却没有加速 SDPA，从而提高了注意力在更快路径中的*占比*。

实测一个 DiT 块中 attention_share（M5，int8 linear）：

| 分辨率 / 帧数 | 序列长度 | 注意力占比 |
|---|---|---|
| 512² / 39fr（app 的短/默认片段） | 3204 | 17.8% |
| 384² / 124fr | 5744 | 28.9% |
| 768² / 124fr | 21728 | 65.7% |

证实了 FLOPs 估算的方向（注意力占比随序列长度增长，在长/大片段中占主导），但短片段的数字低于早先约 25% 的 FLOPs 估算。按 Sol-Attn 自身约 85% 稀疏度的上限：512²/39fr 时整块加速约 15%，而 768²/124fr 时约 56%——因此这一项对 app 现在依赖的短 4 步 Turbo LoRA 片段收益很小，而对长/大 T2V 和 Ref2V 收益很大。

### 实际门槛比预期更高

用户选择针对长/大片段继续推进 #5。随即发现了一件大幅改变难度估计的事：`h3_gpu_sdpa`（`h3_gpu.m` 的 `h3_gpu_sdpa_graph`）**不是**朴素/手工的 MPSGraph 组合——它是 MPSGraph 自己的原生 `scaledDotProductAttentionWithQueryTensor:...` op，即 Apple 厂商优化的融合注意力 kernel。实测其吞吐与 BF16 稠密 linear 相比（相同 dtype、相同 GPU，来自上面的微基准）：SDPA 达到 10.1–12.7 TFLOP/s，而 `h3_gpu_linear_bf16` 为 13.6–14.2 TFLOP/s——即**在这台 M5 上约为实际 BF16 matmul 上限的 75–90%**。那里不存在一个"免费"的稠密 kernel 收益；在加入任何稀疏性之前，先达到厂商 SDPA 的水平才是真正的门槛。

### v1：朴素标量 kernel——慢 63 倍

构建并做了正确性测试的第一个自定义分块在线 softmax Metal kernel（`h3_flash_attn_dense_bf16`，仅作实验草稿），匹配 `h3_gpu_sdpa_bf16` 的行主序 `[seq, heads, head_dim]` 布局：`TILE_Q=32`（每个 query 行一个线程，一个 simdgroup/threadgroup）、`TILE_KV=16`、用于 K/V tile 与输出累加器的 threadgroup 内存（24 KiB）。在真实规模（seq=3204，heads=56）下与 CPU（Accelerate `cblas_sgemm`）双 matmul softmax 参考实现对比验证正确：`max_abs_err` 8e-6、`max_rel_err` 0.37%，与 BF16 舍入一致——分块/索引计算是正确的。

但其**实测性能为 1477 ms，而同样的 56 头/seq=3204 注意力 MPSGraph 只需 23.3 ms——约慢 63 倍**，因为它是纯粹的每线程标量点积（每 threadgroup 32 个线程，远低于此 GPU 的 SIMD/矩阵单元宽度），没有使用 `simdgroup_matrix` 或本代码库中 NAX kernel 已在别处使用的 Metal 4 tensor 原语（`metal_tensor`/`MetalPerformancePrimitives`）。

**教训：** 值得发布的 kernel 需要基于矩阵单元的分块（`simdgroup_matrix` 或 Metal 4 tensor ops），才能接近厂商的稠密度，之后稀疏性才可能有所帮助——即便 Sol-Attn 约 85% 的跳过率，也只有当*被计算*块的每块成本与厂商 SDPA 相差一个小倍数（而不是 63 倍）时才有收益。

### v2：矩阵单元稠密注意力——差距缩小到 2.1x

重建为 3-pass 设计，而不是 v1 融合的每线程标量循环，逐字复用 `h3_linear_bf16_nax_r128`（与本代码库已用于 DiT 自身投影、以及 `h3_gpu_lora_delta_bf16` 已验证的 `b[rows,K] @ at[cols,K]^T` GEMM 相同的 Metal 4 `matmul2d` TensorOps kernel）来做 QK^T 和 P@V，另加一个新的小型行 softmax kernel（`h3_softmax_rows_bf16`）和一个用于 V 的转置 kernel。

经验确认（`h3_linear_bf16_nax_r128` 没有公开 API 文档——`MetalPerformancePrimitives.h` 只是 12 行的桩）其缓冲区布局为：`input`/`weight` 行主序、归约维度（`input_dim`）连续，`output` 行主序且 `output_dim` 连续——即恰好是本项目自然的 `[rows, head_dim]` 连续 Q/K 布局，QK^T 无需转置；P@V 需要将 V 预先转置为 `[head_dim, kv_seq]`。约束由 `h3_gpu_lora_delta_bf16` 自身的检查确认：N/`output_dim` tile 必须是 64 的精确倍数（kv_seq 向上填充，填充在 softmax kernel 中通过 `valid_columns` 截断屏蔽为 -inf 等效值，因此贡献恰好为零）；M/`rows` tile 不需要填充（硬件处理不齐的最后一块行 tile，与 kernel 自身注释一致）。

**正确性：** 在真实规模下验证（seq=3204，heads=56，抽头 0 与 CPU 参考对比）——`mean_abs_err` 2.1e-6，`max_abs_err` 1.6e-5（BF16 精度下限，与 v1 同量级）；那个 8% 的 "max relative error" 读数是接近零分母造成的伪影（发生在真实值为 0.000001 处），不是 bug。

**性能**，从 v1 的 63x 分两步迭代下降：

- 朴素逐头调度（56 头 x 4 个 kernel，每头 commit+wait）：78.1 ms（其中 13.8 ms 是纯 CPU 重排拷贝，是测试框架的伪影，将每头 Q/K/V 从模型的 `[seq,heads,head_dim]` 布局解交错到 kernel 需要的紧密打包缓冲区）。
- 将全部 56 头分批到**一个**命令缓冲区（单次 commit+wait）而不是 56 次：**49.3 ms**——确认大部分逐头成本是命令缓冲区提交/同步开销，而非计算。
- 对比 MPSGraph 原生 SDPA：23.3 ms。**差距约 2.1x，从 63x 降下来。**

这大大改变了前景：Sol-Attn 自身约 85% 的块跳过率在 2.1x 的每 tile 效率差距下已经能带来真正收益（0.15 × 2.1 ≈ 厂商稠密时间的 0.32——仍然是注意力时间约 3x 的减少），而剩余的差距还有具体、尚未尝试的杠杆：(a) 一个小型 Metal 重排 kernel（或直接对交错布局做跨步 tensor 视图，完全避免重排）来替代每头的 CPU memcpy；(b) 更少/更大的调度（在一次 matmul 调用内批量处理各头，而不是 4 次调度 x 56 头）；(c) 将 softmax 融合进 QK^T 或 P@V pass，以减少一次 kernel 启动以及 `scores` 的一次全局内存往返。

### v3：QK^T 块跳过——一个真实、已验证的收益（1.19–1.26x）

在 v2 之上加入了 mean(Q_blk)·mean(K_blk) 代理评分、每行 tile 阈值 tau = mu + beta·sigma，以及一个对角±1 锚点（始终保留的局部块），完全跳过被屏蔽的 QK^T tile 的 `matmul2d.run()`（`h3_linear_bf16_nax_r128_masked` 在运行前检查每个 (row_tile,col_tile) 字节掩码；`h3_softmax_rows_masked_bf16` 将被屏蔽的 64 列组视为排除，使用与 v2 中序列填充掩码相同的零贡献机制）。此原型中 PV 保持完全稠密。

第一次尝试是一个真实的教训，而不仅仅是实现 bug：在每个 (row_tile,col_tile) threadgroup 对内部重新计算 mean(Q_tile) 和 mean(K_tile)——复杂度为 O(row_tiles·col_tiles·tile_rows·head_dim)，而不是应有的 O(seq·head_dim)，因为每个 tile 的均值只依赖于一个轴。结果：稀疏反而*比*稠密更慢（94.6ms vs 77.7ms，批处理命令缓冲区后为 53.8ms vs 49.5ms），尽管跳过了约 72% 的 QK^T tile——朴素的标量代理评分 pass 花费的实际时间超过了它所门控的张量核心 matmul。

> **针对此硬件的通用教训：** 由于稠密 matmul 现在确实很快（矩阵单元 tile，距厂商约 2x），任何门控/评分机制都必须同样便宜（对 seq 线性、跨 tile 复用部分结果），否则它会吃掉全部收益甚至更多。

修复方法是拆分为 `h3_block_means_bf16`（每个轴的 tile 均值只归约一次，O(seq·head_dim)）和 `h3_block_dot_means_bf16`（在小的均值缓冲区上做一次极小的 O(row_tiles·col_tiles·head_dim) 点积 pass，例如 26×51×128 ≈ 170k 次乘加——相对一个 QK^T tile 微不足道）。

修复之后，在结构化合成 Q/K 上测量（8 个随机 "cluster" 方向分配给 64 行块 + 噪声，因为 iid 随机数据没有可利用的冗余，无法公平测试稀疏性），M5，seq=3204/heads=56，两个阶段都批处理命令缓冲区：

| beta | 保留 tile 比例 | 加速（QK^T 稀疏，PV 仍稠密） |
|---|---|---|
| 0.0 | 29.1% | 1.20x |
| 0.3 | 27.6% | 1.20x |
| 0.6 | 27.5% | 1.22x |
| 0.9 | 27.5% | 1.20x |
| 1.5 | 18.1% | 1.26x |

加速在远低于跳过率的水平上趋于平稳（例如跳过 82% → 只快 26%）——这是预期的 Amdahl 定律上限，因为 PV（约一半 FLOPs）保持完全稠密，而固定开销（代理评分、softmax、调度）不随跳过率缩小。**这是真实、经过验证的证据，表明该机制有效，并且一旦评分 pass 本身足够便宜，就能带来真正的实际耗时收益**——不再是纸面估算。

这次运行的质量信号**还**不可信，需要真实模型数据而非合成数据：`mean_abs_err`（0.0014）在 beta=0.6 时超过了 `mean|reference|`（0.00076），而合成生成器的 64 行 "cluster" 粒度与用于评分/屏蔽的 128 行 Q-tile 粒度不匹配（每个 Q tile 跨越两个 cluster，稀释了其均值）——可能至少解释了部分糟糕数字，但在对真实视频质量影响得出任何结论之前，需要用真实 DiT 块激活来检查。

### v4/v5：PV 稀疏性——负面结果

也尝试对 PV 做稀疏化。按实现方式净结果为负，这是一个真实且有价值的发现，但还不是收益。由于单次 `h3_linear_bf16_nax_r128` 调用总是在内部对完整声明的 K 范围做归约（没有文档化/已知安全的部分 K 切片），为规避该风险，先**压缩**每个行 tile 存活的 64 宽 KV 块到紧密打包的缓冲区（两个新的 gather kernel：`h3_gather_column_blocks_bf16` 用于 P/scores——KV 轴是连续的列轴——以及 `h3_gather_row_blocks_bf16` 用于 V——KV 轴是外层行轴），然后用真正更小的 K = kept_count×64 复用现有的稠密 `h3_linear_bf16_nax_r128`。

结果是正确的（与 v3 相同的 0.0014/0.009 误差数字，因为 QK^T 一侧的屏蔽主导了误差信号），但每个 (head, row_tile) 需要 4 次小型 encoder 调用（gather-P、gather-V、transpose、matmul），而稠密 PV 只需 2 次（transpose、matmul）——26 个 row_tile × 56 头 × 4 = **5824 次微小调度**，而稠密为 112 次。

实测：仅 QK 稀疏仍为 1.20x（40.9ms，与之前一致）；在此基础上加入 PV 稀疏后**比稠密更慢**——74.5ms（0.66x）vs 稠密的 49.1ms。差值（33.6ms 对应约 5700 次额外 encoder 调用 ≈ 5.9us/次）与 CPU 侧 encode+launch 开销完全吻合，确认这是调度数量问题，而不是逻辑 bug。

> **与 QK^T 评分 pass 最初遇到的教训相同：** 在此硬件上，稠密张量核心 matmul 已经如此之快，稀疏性只有在每个被跳过或保留单元的开销保持极低时才有收益——许多小调度会输给少量大调度，即便它们确实做了更少的总体计算。

### v6：批处理 PV 稀疏——有改善，仍是净亏损

尝试了跨 row_tile 批处理的修复——调度数量按预期下降，但 PV 稀疏仍未击败稠密。新增了 `h3_gather_column_blocks_batched_bf16` / `h3_gather_row_blocks_batched_bf16`（网格现在通过第 3/第 2 个网格维度覆盖一个头的所有 row_tile，使用填充哨兵 `0xFFFF` → 精确零贡献）、`h3_transpose_batched_bf16`（独立转置每个 row_tile 自己的子块，row_tile 保留为外层跨步——对整个每头缓冲区做一次扁平转置会错误地交错 row_tile）、以及 `h3_linear_bf16_nax_r128_batched_weight`（每个 `group.x`/row_tile 通过指针偏移读取自己的权重子矩阵，因为普通 linear 层在所有行之间共享一个权重，而这里每个 row_tile 压缩后的 V^T 是不同的 KV 块）。每个 row_tile 的保留块数都向上填充到一个共享的每头最大值（`kept_max`），因此每头总共 4 次调度，与稠密 PV 的 2 次同一量级。

实测（相同 beta=0.6，相同结构化数据）：**55.4ms（0.88x）**——比 v5 的 74.5ms（0.66x）好很多，但仍慢于稠密的 48.6ms。

诊断剩余差距：`kept_max`（用于填充的每头最大值）平均为 19.8 块（51 的 38.8%），而真实平均保留数为 14.0 块（27.5%）——将每个 row_tile 填充到其头的最坏情况 row_tile 带来了真实但适度的 1.41x "浪费"。更大的成本在别处：`h3_transpose_batched_bf16` 是一个朴素的每元素一线程 kernel（没有向量化/合并访存），它加上两个 gather pass 现在搬运/重排的数据量与更小 matmul 所节省的数据量相当——因此压缩机制自身的开销（不再是调度数量）吃掉了收益。

**净结论：** 这种先 gather 再更小稠密 matmul 的 PV 稀疏策略，在此硬件上即使修复了调度数量也被验证为**不会**带来收益。需要以下之一：

- 对 `h3_linear_bf16_nax_r128` 做真正的部分 K 切片，且没有任何单独的 gather/transpose 物化步骤（需要验证 `.slice()` 对非零、有界宽度 K 偏移的行为——未确认/有风险，此 API 在这台机器上没有文档），或
- 一个真正的融合 kernel，在单次 matmul pass 中内联跳过块，而不是预先压缩数据。

两者的工作量和风险都显著大于 v4–v6 中所尝试的。**仅 QK^T 的稀疏仍然是这项工作已验证的真实收益（1.19–1.26x）；PV 一侧的稀疏目前通过压缩方法是一条死路。**

### 外部评审（2026-09-28）——若干更正，均已验证为真

另一个 AI 审阅了本文档（通过一篇 shi3z 文章以及位于 `0ebbdbf` 的本仓库），提出了一些实质性改变计划的要点。对每一点都直接验证，而不是盲目接受：

1. **"仅 QK 稀疏赢 1.2x" 的说法对比了错误的基线。** 那个 1.2x 是相对*此原型自身*的稠密 v2 基线（约 48–49ms），而不是 app 实际生产使用的 SDPA（23.3ms）。仅 QK 稀疏（40.9ms）仍比 app 今天使用的**慢约 1.76x**。现在将它接入 `h3_dit.c` 会是退步而非加速，除非矩阵单元实现本身先击败 23.3ms 的稠密版本，而这还没有加入任何稀疏性。

2. **`MetalPerformancePrimitives` 是有文档的——上文 "no documentation" 的说法是错的。** 之前只检查了 12 行的伞头文件（`MetalPerformancePrimitives.h`）；真正的 API 文档在同一框架下的兄弟头文件中，例如 `MPPTensorOpsMatMul2d.h`（已验证存在于本机的 Xcode 27 SDK 中，约 660 行）。它记录了，并附有示例：
   - 一个 **K-tile 循环模式**（`matMulKLoop`）——选取一个 `tilek`，以块为单位循环 K，重复调用 `matmul2d.run(tA, tB, tC)` 累加到*同一个*目标 tile。这正是 v4–v6 通过将数据 gather/压缩到更小稠密缓冲区所回避的真正部分 K 累加。`matmul2d_descriptor` 有显式的 `mode::multiply_accumulate` 与 `mode::multiply`，确认跨调用累加是一个真实、有意的模式。
   - **`cooperative_tensor`**：一个保存在每线程寄存器中的 GEMM 目标（不写入 device/threadgroup 内存），因此后处理——例如 softmax 归一化——在一次最终 `.store()` 之前于寄存器内完成。这是有文档的机制，用于从不物化大的中间分数矩阵，而 v2–v6 的 3–4 pass 设计都这样做了。

   一个真正的融合 kernel（K-tiled QK^T → 通过 `cooperative_tensor` 的寄存器内在线 softmax → K-tiled 累加到 PV 输出，通过不对整个 K 块调用 `.run()` 来跳过它们）在这里是一个有文档的、有意的用法模式——不是无文档/有风险的领域。

3. **`liuliu/ccv` 有一个真实、经过验证的 Metal Sol Attention 实现**（`NAInt8SolAttentionKernel`，`doc/na-int8-sol-attention.md`，通过直接获取确认），使用的正是此硬件的 INT8 Neural Accelerator 路径、块路由（基于代理分数、tau 阈值、可配置的局部块半径，以及一个精确的 "protected" token 范围——可用于从不近似文本/音频/参考条件 token），而且关键的是：**没有中间 token 大小的 FP32 分子/softmax 状态缓冲区，也没有稠密的逐 token 分数矩阵**——它在一个 5 次启动（B64）的流水线中于寄存器内共享 FP32 分子和 softmax 状态。其自身发布的数字（Apple M5 Max，合成数据，N=1/H=56/D=128，B64/Q64/tau=0.5/radius=1）：在 32768/65536/103982 token 时稀疏加速 2.82x/2.99x/2.85x——**对比的是 ccv 自己的稠密 INT8 注意力，而不是 MPSGraph SDPA**（文档明确说明了这一点）。H3 质量未评估（仅合成基准）。**研究/移植这个设计现在是这里任何进一步工作的推荐起点**，而不是继续调优 v2–v6。

4. **49 GiB 内存占用问题是真的——通过直接计算验证，完全吻合。** v2–v6 的批处理设计为每个头物化完整的 `[seq, kv_padded]` BF16 分数缓冲区，而带来加速的 "将全部 56 头批量放进一个命令缓冲区" 技巧会一次性分配所有缓冲区。在 seq=21728（768²/124fr——正是稀疏性最重要的地方）：0.88 GiB/头 × 56 头 = **49.3 GiB**。这是一个独立于加速数字的严重缺陷：当前原型架构无法扩展到它本应帮助的长/大片段。流式的、按 KV 块的设计（按第 2–3 点）完全绕开了这一点。

5. **`h3_cache_set_enabled`（`h3.h`/`h3.c`）是真实的、已实现的，且从未被 app 调用——通过 `grep` 验证。** 见下面的新第 7 项。

6. **`core_reuse` 现有的归约比 MotionCache 的标题数字所暗示的更大——通过直接调用 `h3_dit_reuse_schedule` 验证。** 见下文重新表述的第 6 项。

7. Miowtion/Veda 自己的 README（2026-09-28 重新获取）现在说它同时支持 FL2VA 和 Ref2VA checkpoint——下文 "仅 T2VA" 的说明在撰写时是准确的，但已过时。其稀疏 kernel 仍然仅限 CUDA（FlashAttention-4 CuTe，内嵌 SM8x 补丁），因此对这个仅限 Mac 的 app 来说优先级仍然较低。

**鉴于第 1–4 点，如果恢复 Sol-Attn 工作，推荐的下一步*不是* "继续调优 v2–v6"，而是重新尝试研究 `ccv` 的 `na-int8-sol-attention.md` 设计，并使用现已确认的 `matmul2d` K-loop + `cooperative_tensor` API 构建一个真正融合、从不物化分数矩阵的 kernel——并且在声称胜利之前，将任何候选方案与 app 实际的 23.3ms 生产 SDPA 基准比较，而不是与从零开始的稠密基线比较。**

### 可复现基准 vs 生产 SDPA（2026-09-28）

克隆了 `liuliu/ccv`（commit `6a611be`，`unstable` 分支），并让它自己的官方基准工具构建成功。两个真实发现，一个负面一个强烈正面：

**2026-09-28 同日更新——Sol/sparse 编译障碍已修复。**
另一个审阅本文档的 AI 提出了一个补丁（基于确切的错误文本以及 [ml-explore/mlx#4533](https://github.com/ml-explore/mlx/issues/4533) 上的匹配报告），将原因诊断为 Metal 地址空间限定符残留到了用作 `get_destination_cooperative_tensor` 模板参数的 `decltype(...)` 中，通过给每个加上 `metal::remove_addrspace_t<...>` 修复（`NAInt8SolAttentionKernel.cpp` 运行时生成 shader 源码中的 7 处调用点，不改变数学/精度/布局）。应用后，重新构建 `libccv.a` 和 `na_int8_sol_attention_bench`，它现在**能成功编译并运行**——下面保留的原始诊断（为记录而保留）结果过于悲观；这毕竟可以在 Apple 编译器之外修复。结果见下文 "Sol/sparse kernel, now working"。

原始（现已解决）的负面发现，保留作为记录：
`bin/mfa/na_int8_sol_attention_bench` 已经做了所需的一切（通过 `raw-prefix` 参数接受真实捕获的连续 FP16 `[1,T,H,128]` Q/K/V，比较 native/all-exact-sol/sparse-sol）。构建它需要在 `lib/` 中运行 `./configure --enable-mps`（一个需显式启用的标志，不会自动检测）以及 `wget`。但其运行时生成的 Metal shader 在这台机器上**编译失败**：`error: no matching member function for call to 'get_destination_cooperative_tensor'`，发生在将 `cooperative_tensor` 作为后续 `matmul2d` 左操作数链接的 matmul 阶段——正是使该设计有吸引力的 "无物化分数缓冲区" 融合。当时假定是 SDK/OS 版本不匹配（此机器报告 SDK 27.0；ccv 自己发布的数字是在 "macOS 26.6.2" 上测得的）；该假设是错的，或者至少不是全部原因——真正原因是上面的地址空间问题。

**强烈正面——ccv 的普通稠密 int8 注意力 kernel（无稀疏性、无 SDK 障碍）已经击败此 app 的生产 SDPA。** 第二个更简单的 ccv 工具 `bin/mfa/na_int8_attention_bench`（仅 `NAInt8AttentionKernel`，无 Sol/路由阶段）构建并顺利运行。在此 app 的真实形状（D=128，Hq=Hk=56）及其三个真实序列长度下运行：

| 序列长度 | ccv int8 NAX（量化+int8，平均） | 此 app 真实的 MPSGraph SDPA | 加速 |
|---|---|---|---|
| 3214（约 512²/39fr） | 18.9 ms | 23.3 ms | 1.23x |
| 5744（384²/124fr） | 54.0 ms | 75.0 ms | 1.39x |
| 21728（768²/124fr） | 840.8 ms | 1340.3 ms | 1.59x |

（合成随机输入——此工具没有原始数据加载选项，但给定 dtype/形状下的注意力吞吐不依赖数据内容，只有质量才依赖。同一轮中 ccv 自身的内部 FP16 "baseline" 噪声较大且远慢于两列，不是有用的参考；真正重要的比较是 int8 列与 app 自己独立测量的 MPSGraph 数字，相同形状。ccv 自己针对 FP32 参考的抽样验证在所有三个形状报告 `max_abs_o` ≈ 3.8e-4。）

**这是整个调查中最清晰、最具决定性的结果：** 一个真实、已可用、已由其作者验证的 int8 kernel 击败此 app 实际生产注意力 1.2–1.6x，且随序列长度增长——完全不需要任何稀疏性。这以一种比 "要么块稀疏要么没有" 更有前景的形式重新打开了 Sol-Attn：集成一个普通的 int8 量化稠密注意力 kernel（`ccv` 的 `NAInt8AttentionKernel` 或用相同 `matmul2d`/`cooperative_tensor` 原语构建的等价物）本身可能就值得做，早于 Sol 的块跳过逻辑（后者仍受上述 SDK 问题阻碍，并且只有在可用后才是在此稠密收益之上的额外增益）。

现在有一个捕获钩子可以从该引擎中取出真实（非合成）注意力数据用于后续质量检查：`h3_dit.c` 新增了 `debug_dump_attention_qkv()`，在 QKV 投影/RoPE 之后立即调用（生产 SDPA 调用所消费的确切输入），由三个默认关闭的环境变量控制（`H3_DUMP_ATTENTION_QKV=<prefix>`、`_BLOCK=<n>`、`_STEP=<n>`）——将 BF16 转换为 FP16，并按 ccv 期望的格式写入 `<prefix>.{q,k,v}.bin`。已针对真实的 512²/39fr/4 步生成验证，并用于下面 Sol/sparse kernel 的真实数据运行（尚未喂给 `na_int8_attention_bench`，后者仍需一个小补丁来加载真实文件——上面的稠密 kernel 只在合成形状数据上检查过）。

### Sol/sparse kernel 现已可用——快，但尚未证明是质量收益

应用地址空间补丁后，`na_int8_sol_attention_bench` 端到端运行，并报告其内部 `native_ms`（普通 int8，与上面仅稠密结果同一 kernel 家族）、`exact_ms`（Sol 的全块精确路径，无近似——用于正确性检查，不追求速度）和 `sparse_ms`（真实路由/近似启用），以及相对 FP32 参考的相对 L2 误差。

合成随机 Q/K/V，此 app 的真实形状（H=56，head_dim=128）和三个真实序列长度，默认路由（`tau=0.5`、`local_block_radius=1`、`approximation_start=470`）：

| 序列长度 | native（稠密 int8） | sparse（Sol 路由） | 对比此 app 的 SDPA | sparse 相对 L2 |
|---|---|---|---|---|
| 3214 | 19.4 ms | 13.4 ms | 1.74x | 0.199 |
| 5744 | 54.8 ms | 38.5 ms | 1.95x | 0.217 |
| 21728 | 829.9 ms | 474.6 ms | 2.82x | 0.238 |

然后对来自 `debug_dump_attention_qkv()` 的**真实捕获 Q/K/V**（真实 512²/39fr 生成的第 25 块、第 2 步，seed 7——恰好 T=3214，H=56）运行同样的基准：

```
native_ms=19.4265 exact_ms=27.2384 sparse_ms=12.6208
paired_sparse_speedup=1.5467  (i.e. 1.85x vs. this app's 23.3ms SDPA)
exact_block_fraction=0.512701
exact_relative_l2=5.94e-06        <- int8 quantization alone: negligible
protected_relative_l2=5.00e-06    <- protected/local region: negligible
sparse_relative_l2=0.1274         <- routed-approximate blocks: NOT negligible
```

**请仔细阅读——这是一个真实的速度收益，同时带着一个真实、未解决的质量问题，还不是无条件的胜利。** int8 量化本身在这里基本上无损（约 6e-6 相对误差，与仅稠密 kernel 从 ccv 自身验证得到的约 3.8e-4 `max_abs_o` 数字一致）。代价完全在 Sol 的块近似中：在真实注意力输入上，它在完整输出中产生 **12.7% 的相对 L2 误差**，而仅量化路径只有不到百分之一的零头。这是在仅经过一个 DiT 块的注意力之后、每次注意力调用、每个块的数字——它是否可接受完全取决于它在 50 个 DiT 块和一次 VAE 解码中如何累积或消散，这尚未测试。13% 的相对 L2 差异在去噪平滑之后可能不可见，也可能表现为可见的漂移/伪影；本文档不会在没有实际渲染一帧的情况下猜测是哪种。合成数据误差（0.199–0.238）更高，证实误差如预期依赖数据——真实（相关、RoPE 结构化）注意力输入的近似效果略好于 i.i.d. 随机噪声，但好得并不多。

净：本节顶部要求的可复现基准现在存在，并给出了清晰、诚实的答案——**仅稠密 int8 就是一个安全的 1.2–1.6x 收益，质量代价可忽略；在其上加入 Sol 的稀疏性可提升到 1.7–2.8x，但质量代价尚未端到端验证，绝不能当作免费。**

### 更正：上面的 "12.7% 误差" 是对错误的参考测量的——现已完成真实基准对比，数字已修订

**上面引用的 `sparse_relative_l2`/`exact_relative_l2` 数字是 ccv 自己的内部自洽检查（其 Sol-exact 模式输出对比其自身的普通稠密 kernel 输出，两者都由 ccv 从同一输入计算）——不是与此 app 实际真实 SDPA 输出的比较。** 当尝试直接比较时，这一区别变得非常重要，因为它暴露了输入捕获方式中的一个真实 bug。

构建直接比较（一个小型新工具 `h3_real_attention_compare.cpp`，直接在此 app 捕获的真实 Q/K/V 上调用 `ccv_nnc_mfa_encode_attention` 和 `ccv_nnc_mfa_encode_sol_attention`，然后将结果与此 app 自己捕获的真实 SDPA 输出做 diff）暴露了两个真实 bug，现均已修复：

1. **QKV 捕获本身就是错的。** 此 app 的默认（M5，int8 QKV 投影）路径将 `query`/`key`/`value` 留在 `[heads, rows, head_dim]` 布局中，供紧随其后的 SDPA 调用作为生产者/消费者优化消费（`h3_gpu.m` 的 `headMajorSDPAInputs` 标志）——但 `debug_dump_attention_qkv()` 假设是普通的 `[rows, heads, head_dim]`，并将 head-major 缓冲区未置换地写出。本文档中所有早期的 "真实捕获" 结果（上面的 1.85x/0.1274 数字）都是在这个静默转置、实际上被打乱的数据上计算的。修复方法是添加一个小访问器 `h3_gpu_head_major_sdpa_inputs()`，并让 dump 函数在它报告为真时，在写入前转置为行主序。第一个症状——通过（同样新修复的）下文真实 vs 真实比较工具运行时——是明确无误的：相对此 app 的真实输出 `relative_l2=1.37`——比不相关噪声还差，这是布局 bug 而非真正质量问题的直接信号。
2. **用于捕获的注意力缓存有一个陈旧的权重指纹**（`h3: warning: attention cache ... model fingerprint does not match the loaded checkpoint`）——H3MacPiSpike 默认自动指向 `~/models/cache/dit_int8_v2.cache`，而它与当前加载的 checkpoint 已悄然不同步。警告不会阻止生成（它是非致命的），因此这可能一直在静默地给出错误的 int8 量化权重而没有硬失败。修复方法是重新构建缓存（`./build_attention_cache ~/models/MiniMax-H3/FL2VA/transformer ~/models/cache/dit_int8_v2.cache`）后再重新捕获。

两处都修复后，并且还在转储 Q/K/V 的同时转储此 app 自己的真实 SDPA 输出（一个新的同级钩子 `debug_dump_attention_output()`，由相同环境变量控制，只有在 `H3_DISABLE_HEAD_MAJOR_ATTENTION_OUTPUT=1` 时才有意义，因为注意力输出 tensor 有自己独立的 head-major 开关），对真实 512²/39fr/4 步生成（seed 7）的三个真实块/步捕获进行了直接比较——ccv 的 kernel 输出对比此 app 自己的真实生产 SDPA 输出，而不是与 ccv 内部计算的任何参考比较：

| 块，步 | ccv 稠密 int8 vs 真实 SDPA | ccv Sol 稀疏 vs 真实 SDPA |
|---|---|---|
| 0，第 0 步 | 相对 L2 1.56%，PSNR 62.0 dB | 相对 L2 9.97%，PSNR 45.8 dB |
| 25，第 2 步 | 相对 L2 1.77%，PSNR 57.7 dB | 相对 L2 10.18%，PSNR 41.5 dB |
| 49，第 3 步 | 相对 L2 4.57%，PSNR 52.9 dB | 相对 L2 6.14%，PSNR 50.3 dB |

**这是一个比先前更强、更可信的结果，且两个方向都是如此。** 相对真实基准（而非自洽检查）确认，稠密 int8 在早期/中期/后期块都能紧密复现此 app 的实际注意力输出——52-62 dB 的 PSNR 大致处于本代码库中其他影响质量的近似被认为可接受的范围（对比 VAE int8 工作的 44.9 dB 最差帧 PSNR，被判定为视觉一致）。Sol 稀疏是真实的，但持续更差——42-50 dB PSNR，一个真实、不可忽视的质量代价，它有时比早先（有 bug 的数据）12.7%/41.5 dB 估计所暗示的更小，有时更大，但现在有真实参考而非内部检查作为依据。每块 42-50 dB 的 PSNR 能否在 50 个块 + VAE 解码后仍然不变得可见，仍是开放问题——这次更正使该问题所针对的数字更精确，并没有回答它。

**对此代码库未来任何真实数据验证的教训**：此引擎有几个独立的、可选启用的 "head-major" 布局优化（通过 QKV 投影的 SDPA 输入、SDPA 自己通过 `h3_gpu_sdpa_bf16_head_major_output` 的输出），它们纯粹作为对数学不可见的 GPU 生产者/消费者优化，静默地改变哪个轴是连续的——原始 tensor 转储只有在显式检查并纠正这些之后才有意义，而在得出任何关于质量的结论之前，与真实参考严重不相关（`relative_l2 > 1`）的比较是一个强有力、可检查的信号，表明布局假设错了。

### 端到端集成与 A/B 结果（2026-09-28）：在此片段长度下净为负

按照上文计划，构建了一个真实、可选启用的 `H3_ATTENTION_BACKEND=ccv_dense` 路径（不是 Sol——按指示仅稠密，Sol 推迟到其自己的评估），用 ccv 的稠密 int8 kernel 替换每个块的生产 SDPA 调用，端到端运行，并执行了本节要求的实际分阶段验证。净结果：**在此片段长度下，它明确净为负——没有可测量的加速，并且出现了上文每块数字未能预测的真实、可见质量退化。**

**构建了什么**（全部可选启用；默认构建和默认运行时行为不受影响）：

- `h3_gpu_ccv_attention.mm`（新文件，仅在设置了 `CCV_DIR` 时构建/链接——见 `Makefile`）：将 h3 自己的 `id<MTLDevice>`/`id<MTLCommandBuffer>`/`id<MTLBuffer>` 对象桥接到 metal-cpp 的 `MTL::Device*`/`MTL::CommandBuffer*`/`MTL::Buffer*`（metal-cpp 有文档的互操作——相同指针值，无单独分配），在 h3 *现有的*命令缓冲区内通过 `ccv_nnc_start_command_batch_from_command_buffer(..., commit_on_finish=0)` 调用 `ccv_nnc_mfa_encode_attention`（每个块没有额外的命令缓冲区提交/等待），并通过静态构造函数自注册，因此其他文件无需 `#ifdef` 来启用或禁用它。
- 两个新的小型 Metal kernel（`h3_cast_bf16_to_f16_qkv`、`h3_cast_f16_to_bf16_flat`，在 `h3_shaders.metal` 中）用于 BF16↔FP16 转换，其中 QKV 转换还纠正了此引擎的 head-major/row-major 布局分割（见上文更正），因此无论激活的是哪种内部布局，后端都是正确的——而不仅仅是在验证捕获所使用的强制行主序布局中。
- `h3_gpu_head_major_sdpa_inputs()`/`h3_gpu_set_head_major_sdpa_inputs()` 以及少量其他小型原始访问器（`h3_gpu.h`/`h3_gpu.m`），使桥接文件永远不需要自己复制 h3 的内部布局状态。
- 一个进程级调度计数器（`h3_gpu_ccv_attention_dispatch_count()`），用于正向确认后端对每个块都运行了，而不是信任它确实运行了。
- `tools/ccv_eval/h3_generate_cli.c`（新文件）：`native/H3MacPi` 生成驱动的纯 C 等价物——参见下文 "一个真实、仍未解释的 Swift 运行时/ccv 不兼容问题" 了解其存在原因。

**构建设计说明**：`h3_gpu_ccv_attention.o` 被有意排除在 `libh3.a` 之外。静态归档只会链接解析其他对象未定义符号的成员；由于没有东西直接调用此文件（它通过构造函数自注册），归档后任何以 `-lh3` 链接 `libh3.a` 的消费者都会直接丢弃它——在切换到在所有需要的地方将其作为松散目标文件链接（`Makefile` 的 `h3_generate_cli` 目标；`Package.swift` 在 `swift build` 时读取相同的 `CCV_DIR` 变量，并将相同的 `.o` 路径直接添加到链接器标志）之前，正好遇到了这个问题（最终二进制中零个 `ccv_nnc_mfa_*` 符号），由此确认。链接行上的松散目标文件总会被包含，完全绕开归档成员选择。更早的一次尝试使用 `weak_import` "链接锚点" 技巧强制归档包含它，结果破坏了**默认**（非 `CCV_DIR`）构建——这是一个真实的回归，通过更改后测试实际可执行文件链接（`build_attention_cache`）发现，而不仅仅是基于 `ar` 的 `libh3.a` 创建，后者根本不检查未定义符号。

**已解决（Stage ⑨，2026-09-30）。** 在此环境中，记录在可执行文件中的 SDK 版本决定了在没有显式选项时编译是否成功；在编译选项中声明所需的 Metal Shading Language 4.0 修复了普通 Swift 构建的问题。细节：ccv 用 `nil` 选项编译其生成的 shader，因此运行时会从可执行文件 `LC_BUILD_VERSION` 中记录的 SDK 版本选择默认语言版本。SwiftPM 以 `minos 13.0 / sdk 13.0` 链接 H3MacPiSpike；`clang` 构建的工具记录 `sdk 27.0`。shader 需要 Metal 4.0（`MetalPerformancePrimitives`），因此只有 Swift 出现 `use of undeclared identifier 'mpp'`。两个方向都确认了：用 `-Wl,-platform_version,macos,13.0,13.0` 链接的普通 C 二进制以同样方式失败，而记录 SDK 27.0 的 H3MacPiSpike 链接成功。在 ccv 中通过 `tools/ccv_eval/ccv-na-attention-msl4-options.patch` 修复（在 `NAInt8AttentionKernel`/`NAAttentionKernel` 中显式指定 Metal 4.0，与 `h3_gpu.m` 已为 h3 shader 所做的一样）；有了它，正常构建的 H3MacPiSpike（sdk 13.0）可以运行 direct 路径。下面较早的注释保留作为历史——"并非 Swift/XPC 本身" 的谨慎结论最终证明是对的。

**（历史）一个只在 H3MacPiSpike 中复现的未解释 shader 编译失败——根因未确定，不要过度归因。** 完全相同的 `ccv_nnc_mfa_encode_attention` 调用，形状和参数与上面验证的完全相同，从 `native/H3MacPi`（一个 Swift/SwiftPM 可执行文件）调用时会确定性地失败，报出看起来混乱的 Metal shader 编译错误（`use of undeclared identifier 'mpp'`，或视运行而定的 `redefinition of 'dynamic_extent'`）——包括在尽可能最小的复现中（一个新的 `h3_gpu`，不加载模型，在 `h3_gpu_create()` 之后立即通过诊断入口 `h3_debug_ccv_warmup()`（在 `h3.c`/`h3.h` 中）从 `main.swift` 在 `H3_CCV_WARMUP_DIAG=1` 下调用）。完全相同的调用，完全相同的形状/参数/暂存缓冲区设置，从直接用 `clang` 构建的普通 C 或 Objective-C++ 二进制调用时每次都成功。

以下因素被排除，每个都通过直接隔离测试：GPU 内存压力（测试至约 62GB，既有少量大缓冲区也有约 800 个小缓冲区）；h3 自己约 100 个 kernel 的 shader 库先在同一个设备上编译；缓冲区数组大小 bug（这是*确实*通过这种方式发现并修复的一个真实、独立的 bug——`ccv_nnc_mfa_encode_attention` 内部读取一个固定的 10 槽 tensor/偏移数组，而 4 槽数组会读过其末尾；已修复，并确认在此 bug 消失后仅 Swift 的失败仍然存在，所以它不是原因）；两个二进制之间匹配 `-mmacosx-version-min`；以及仅仅将 `libswiftXPC`/`libswiftCore` 链接到没有实际 Swift 运行时的普通 C 二进制中。

**这*没有*确立的是：把 "Swift 运行时 / XPC 不兼容" 当作已确认的原因。** 本节的早期草稿曾如此声称；对实际运行的测试来说，那是一个过强的结论，理由值得记录，以免日后在没有更好证据的情况下重新声称：一个调用从普通 C 驱动成功、从 Swift 失败，同样符合一个普通的内存 bug（未初始化读取、释放后使用或类似问题），它恰好因为调用方差异（内存布局、分配顺序、对象生命周期）在两个二进制中表现不同，而跟 Swift 或 XPC 本身无关——正是上面数组大小 bug 在被发现之前所表现出的那类问题。ccv 的作者还提供了 `s4nnc`，一个针对同一底层库的 Swift 接口；这不能证明这个确切的 kernel/SDK 组合在 Swift 下没问题，但确实意味着 "Swift 和 ccv 天生不兼容" 也不是一个安全的默认假设。对错误文本 "看起来混乱" 的描述本身只是一个描述，不是诊断——尚未确定*生成的 Metal 源码本身*在两次运行之间是否不同（那将指向生成时的内存损坏），还是源码相同而编译或报告它的某些方面不同（那将指向别处）。那个具体检查——在 C 和 Swift 路径中都在 `newLibraryWithSource` 之前转储确切的源码字符串、字节长度和编译选项，并做 diff——是如果重新拾起此问题时的下一个具体步骤，先于对 XPC 或 Swift 运行时本身的任何进一步推测。

鉴于已经花费大量时间隔离此问题，它被搁置为一个真实、可复现但**因果未解释**的发现，并按此记录在案。**变通方案**：`tools/ccv_eval/h3_generate_cli.c`，一个使用相同公开 `h3.h` API 的 `H3MacPiSpike` 生成驱动的纯 C 直接替代品，完全绕开了它，并被用于下文的一切。其结果不会因这个开放问题而削弱：它们来自已知 encode 调用可无错运行的纯 C 路径，而且下文发现集成路径几乎完全复现了独立验证的独立 kernel，这意味着纯 C 驱动测量的是真实 kernel 的真实行为，而不是某种 CLI 特有的伪影。

**阶段 ①（连通性检查）：通过。** 相同的真实生成（512²/39fr/4 步，seed 7），`H3_ATTENTION_BACKEND=ccv_dense` 对每个块都激活：`h3_gpu_ccv_attention_dispatch_count()` 读回 **200**——恰好 50 个 DiT 块 × 4 个去噪步，确认后端对每一次注意力调用都运行了，零静默回退到默认路径。

**外部评审特别要求、并正确指出缺失的额外检查：*集成*路径是否在同一输入上复现了独立验证的*独立* kernel，还是封装层本身（布局处理、转换 kernel、命令缓冲区共享）可能是后来质量损失的来源？** 在 `ccv_dense` 运行的第 0 块、第 0 步捕获真实 Q/K/V（整个运行中唯一保证尚未从基线运行偏离的点，因为在此之前没有任何与注意力相关的东西执行——已确认：两次捕获逐位相同，`relative_l2=0`），并将集成后端在该块的实际输出与 `h3_real_attention_compare` 早先对相同输入的独立验证输出比较：

```
integrated ccv output vs. standalone ccv output (same Q/K/V): relative_l2=0.17%, PSNR=81.3 dB
integrated ccv output vs. real baseline SDPA:                 relative_l2=1.57%, PSNR=61.9 dB
(reference) standalone ccv output vs. real baseline, from earlier validation: relative_l2=1.56%, PSNR=62.0 dB
```

**集成封装层几乎完全复现了独立、独立验证的 kernel（81 dB——与两个独立编写的 BF16→FP16 转换之间普通 FP16 舍入模式差异一致，不是 bug），并且与早先的独立 vs 基线数字相差在 0.1 dB 以内。** 这是真实证据，而不仅仅是假设，表明封装层的布局处理、BF16↔FP16 转换和命令缓冲区共享是正确的——后来的质量损失不能由此检查点的集成 bug 解释。它本身并不能排除一个只在若干块之后才显现的 bug（例如缓存的 FP16 暂存缓冲区在多次调用之间复用的微妙问题），但结合这些运行中 GPU API/shader 验证平平无奇，它将证据权重转向真正的累积近似误差，而非接线 bug。还检查并排除了作为促成因素的一项：真实捕获数据上的 FP16 溢出/下溢（`max_abs` 12.7–120.5，`min_nonzero_abs` 约 6×10⁻⁵，零 inf/nan——完全在 FP16 可表示范围内，远未接近其约 65504 的上限）。

作为累积的佐证（而非定论）：`ccv_dense` 运行第 25 块/第 2 步的同一 Q/K/V 捕获——此时已有 25 个块和 2 个步的 `ccv_dense` 注意力运行过——已经与基线运行的第 25 块输入显著偏离（Q/K/V 的相对 L2 为 16–26%，而第 0 块恰好为 0%）。这是累积偏离的预期形态（每块的小误差改变每个块的输出，而输出又成为下一块的输入），但单个中点不是完整轨迹；未收集逐步或逐块的偏离曲线，而要更精确地说出它在何处或增长得多急剧，则需要这样的曲线。

**阶段 ②（生成 A/B，相同片段）：稠密 int8 在这里净为负。** 配置已对照日志复核，以排除与本文档自己早先、不相关的 20 步 "fastest" 预设基准混淆（后者碰巧为不同配置报告了相似的实际耗时数字）：本次运行的日志恰好显示 4 个去噪步（`enqueue 0/4` 到 `4/4`），`core_reuse`/`denoise_reuse` 为无归约默认值 1，`dit_layers=50`，`token_reduction=0`——一次完整、未归约的 4 步运行，不是意外混淆。各运行一次（不是重复/平均测量——见下面的注意事项）：

| | 基线（生产 SDPA） | `H3_ATTENTION_BACKEND=ccv_dense` |
|---|---|---|
| 实际耗时 | 73.7s | 74.2s（无可测量的加速——见注意事项） |
| 解码帧 vs 基线 | — | 平均 PSNR 18.19 dB，最差 17.59 dB（第 4 帧） |

**计时注意事项**：这是每种各一次运行，不是分布——73.7s vs 74.2s 本身并不能以任何比运行间噪声更紧的精度确立 "没有加速"。能说的是：在这次单一比较中，没有观察到大到能在该噪声之上显示的加速。然而，这恰恰是外部评审自己的数学在运行前预测的结果：早先测量的注意力占比（在此短序列长度下约为一个 DiT 块的 17.8%）结合稠密 int8 自身测得的每次操作 1.23x 加速，预测整块改善仅 ≈1.03x——小到即使真实，也需要多次重复运行才能与噪声区分，而这里没有这样做。**无论哪种方式，实际结论都不变：此后端的速度理由一直是关于长/大序列的（约 65.7% 注意力占比的 768²/124fr 情况，未测试），而不是这个短片段**，因此在这个特定数字上进一步追求精度不是优先事项。

**更正（同日，在向用户展示两个视频之后）：原先将其描述为 "条带/条纹伪影" 是错误的。** 仔细复查——裁剪/放大区域和正确的并排对比，而不仅仅是快速看一眼缩略图——两个视频中都没有周期性的条带或条纹。在 seed 7 实际可见的是相同构图/相同姿态但*细节*不同的结果：`ccv_dense` 帧中猫的虎斑条纹图案更明显，整体调色略有偏移（更金黄 vs 更橙白），模糊背景显示出比基线更平滑模糊更锐利/更明确的边缘（门或架子边框）。这是真实、可见的偏离，但它读起来是 "相似但不同的生成"，而不是图像质量缺陷——更接近本文档别处所称的轨迹/构图变化（参见本文件顶部附近 core_reuse/token_reduction 的 "约 12 dB PSNR，构图变化" 注释），而不是噪声、损坏或渲染 bug。

**还检查了第二个 seed（123）以确认可复现性，并确认了重要的细微差别：效果是真实的，但幅度依赖 seed，不是固定伪影。** 相同配置，`H3_ATTENTION_BACKEND=ccv_dense` vs 基线，通过 `ffmpeg` 的 PSNR 滤镜在最终编码视频上解码（一种与上面 seed 7 使用的原始 RGB PSNR 不同的交叉验证测量——这里两者都报告，因为测量方式不同）：seed 7 给出 Y=19.7 dB/avg=21.4 dB，seed 123 给出 Y=21.1 dB/avg=22.8 dB。两者都是真实的，都远超出本代码库在其他地方视为安全的 "视觉一致" 范围（VAE int8：44.9 dB 最差帧）——但并排看，seed 123 的两个视频彼此看起来比 seed 7 的近得多，与数值差距一致。**实际含义：驱动这一现象的不是一个总是产生相同可见缺陷的固定幅度 bug——它随特定输入/轨迹变化，这更符合累积近似误差（对具体被累积的值敏感），而不是确定性接线 bug（后者无论 seed 如何都应产生更一致的症状）。**

**这仍直接证实了本次运行前提出的担忧——相对真实基准的每块 PSNR（52-62 dB）没有预测最终质量——但更正后的视觉描述对下一步该做什么很重要。** 注意力误差在 50 个块 × 4 个步中累积，这是每块的、非替换性检查无法显示的。上面的集成 vs 独立匹配（第 0 块 81 dB）使得封装层本身（布局、转换、命令缓冲区共享）不太可能是主要原因，这把权重转向 ccv 的 int8 量化中真正的累积近似误差作为更可能的解释——但 "不太可能是封装层" 不等于 "已证明是 kernel"：一个只在多次调用后才显现的 bug（例如缓存的 FP16 暂存缓冲区跨块复用）没有被第 0 块检查排除，也没有单独测试。鉴于更正后的描述（微妙的、依赖 seed 的细节/构图漂移，而非固定的视觉缺陷），一个无论输入如何总是产生相同错误症状的 bug 似乎比这次更正前可能性略低，但仍未得到任何一方的确认。

**阶段 ③（长序列，768²/124fr/4 步，seed 7）：第一个真实测得的加速，小于预测，同时给出了此规模下真实的内存和质量数字。** 这才是整个速度论证真正针对的情况（注意力占比约 65.7%，而上面短片段约 17.8%），通过 `/usr/bin/time -l` 测量实际耗时和峰值内存：

| | 基线（生产 SDPA） | `H3_ATTENTION_BACKEND=ccv_dense` |
|---|---|---|
| 实际耗时 | 505.3s | 462.2s（**1.09x——一个真实、已测量的加速**） |
| 峰值内存 footprint | 15.6 GB | 17.4 GB（+1.8 GB） |
| 峰值 RSS | 7.63 GB | 7.93 GB（+0.3 GB） |
| 调度次数 | — | 200/200（同样是恰好 50 块 × 4 步） |
| 解码视频 vs 基线（ffmpeg PSNR） | — | Y 21.3 dB，avg 23.0 dB |

**速度**：真实、正向，但小于朴素预测。将独立仅注意力基准（此序列长度下 840.8 ms ccv vs 1340.3 ms 真实 SDPA，来自本节前面）与 65.7% 的注意力占比测量结合，预测整块改善 ≈1.32x（`1 / (0.657/1.59 + 0.343)`）；实际测得的整代改善只有 1.09x。差距可能是 BF16↔FP16 转换 kernel、暂存缓冲区设置以及每块命令批处理开销（在孤立的仅注意力微基准中不存在）侵蚀了理论增益——这里没有单独测量，所以这是一个合理的解释，不是已确认的解释。

**内存**：`ccv_dense` 使用**更多**内存，而不是更少——峰值 footprint 约 +1.8 GB，与此后端分配的四个额外 FP16 暂存缓冲区一致（`q_f16`/`k_f16`/`v_f16`/`out_f16`，每个 `rows×heads×head_dim×2` 字节，在此序列长度下约 311 MB，×4 ≈ 1.25 GB，大致匹配观察到的增长）。此机器总共有 24 GB 统一内存；两次运行都远低于该值（峰值 15.6–17.4 GB），但余量并不大，较小内存的机器或更大的片段在这里可能会产生影响，这在短片段规模下不会显现。

**质量：这才是阶段 ③ 实际与短片段分歧的地方，而且更糟，不是相同。** 此规模的 PSNR（Y 21.3 dB，avg 23.0 dB）在数值上接近两个短片段 seed（seed 7：Y 19.7/avg 21.4；seed 123：Y 21.1/avg 22.8）——本节早期草稿仅凭这一点就推断偏离的*性质*可能与短片段所见的 "相似但不同的生成" 相同。**那个推断是错的，而实际去看（对短片段所做的同样放大/并排处理）来检查它，比 PSNR 数字所暗示的更重要。** 在此规模下，两个第 0 帧解码显示的是**不同的猫**——不同的毛色图案（基线：棕/黑三花虎斑纹；`ccv_dense`：纯橙色虎斑），不同的姿态（基线：猫低伏在毛线旁；`ccv_dense`：猫有一只爪子抬在毛线附近），而不是短片段所见的 "同一只猫，略有不同的毛色/颜色/背景锐度"。这是构图层面的偏离，更接近本文档别处所称的轨迹变化（参见 core_reuse/token_reduction 的 "约 12 dB PSNR，构图变化" 注释），而不是短片段更微妙的细节级漂移——尽管两者落在相似的 PSNR 范围内。**仅凭 PSNR 无法区分这两种性质不同的结果；只有看实际帧才能做到**，这本身就是一个有用、可推广的教训，适用于未来仅凭数字判断此处的任何近似。

**长序列情况的净结果**：一个真实、正向但适度的速度收益（1.09x），代价是更多（而非更少）的峰值内存，以及一个经直接目视检查在性质上*比*短片段更严重的质量偏离——完整的构图/内容变化，而非微妙的细节偏移。这使得长序列情况——速度收益实际存在的地方——同时也成为质量问题看起来更清楚的地方。这究竟是真正的累积近似误差（更多 DiT 块 × 更多步数 × 更多时空内容供误差累积），还是一个只在大规模下显现的 bug，仍然和以前一样开放——但视觉证据现在主张对长序列更加谨慎，而不是更少，这与 "和短片段 PSNR 相同" 单独所暗示的相反。

**结论与建议**：不要按当前实现采用 `H3_ATTENTION_BACKEND=ccv_dense`——不是因为速度理由不成立（阶段 ③ 表明它在这项工作一直针对的长序列规模下是真实的，尽管小于预测），而是因为其下的质量问题在所有测试过的规模下都仍然开放，无论短还是长，而且现在有一个已确认的真实速度激励去实际回答它，而不是搁置它。如果重新拾起，按顺序最有价值的下一步是：(1) 逐块或逐步的偏离轨迹（每个块的 Q/K/V 相对 L2，而不仅仅是第 0 块和第 25 块），以查看误差是逐渐增长还是在特定点急剧跳跃；(2) 仅布局/转换的往返实验（通过此后端使用的相同 kernel 将 Q/K/V 从 BF16→FP16→BF16 转换，然后在此引擎自己的生产 SDPA 上运行往返后的 tensor，与未触碰的基线比较），以比上面的第 0 块检查更直接地将转换路径与 ccv 的 int8 计算隔离开；(3) 以与上面短片段并排相同的细致程度对长序列输出进行适当的视觉评审（本节的阶段 ③ PSNR 数字已检查，但没有像短片段那样用放大裁剪逐帧重新检查，因此 "与短片段相同性质" 是从匹配 PSNR 推断的，不是已确认的视觉匹配）。Sol 稀疏注意力按指示明确推迟到其自己的评估，而这个结果是那里需要格外谨慎的理由，而不是更少——Sol 在一个端到端质量尚未完全理解的稠密 int8 路径之上又增加了近似。

**阶段 ④（生产长度，768²/362fr ≈ 15s @ 24fps/4 步，seed 7）：15s 时时间减少约 19%，但细节丢失、前景网图案增强——暂缓采用，原因未查明。** `align_frames` 风格的取整（5 + 17k，匹配 GUI 的 `align_frames`）将 15s 片段定为 362 帧——是阶段 ③ 124 帧的 2.92x。以相同方式测量（`/usr/bin/time -l`，`H3SPIKE_FRAMES=362`，其余参数与阶段 ③ 相同，`h3_generate_cli`）：

| | 基线（生产 SDPA） | `H3_ATTENTION_BACKEND=ccv_dense` |
|---|---|---|
| 实际耗时 | 2976.8s（49.6 分钟） | 2412.6s（40.2 分钟）（**1.23x——迄今最佳实测加速，并且如预期随长度增长**） |
| 峰值内存 footprint | 20.78 GiB | 25.40 GiB（+4.6 GiB） |
| 峰值 RSS | 10.77 GiB | 11.09 GiB（+0.3 GiB） |
| 调度次数 | — | 200/200（同样是恰好 50 块 × 4 步） |
| 解码视频 vs 基线（ffmpeg PSNR） | — | Y 23.3 dB，avg 25.0 dB |

**速度**：真实，并且如注意力占比论证所预期，比阶段 ③ 的 1.09x 更大——更长的序列在注意力上花费的时间占比更大，因此 `ccv_dense` 在其中的每次操作加速会累积成更大的整代收益。这是第一个真正支持 "更长的视频收益更多" 这一整个努力所针对的论点的结果。

**内存**：峰值 footprint 在这里增长 +4.6 GiB，而阶段 ③ 为 +1.8 GiB——与四个 FP16 暂存缓冲区随 `rows` 扩展一致（362 帧时大约大 2.92x），而不是固定开销。两次运行仍能放进此机器的 24 GiB 统一内存，但 ccv_dense 一侧的峰值（25.40 GiB）现在按 `time -l` 使用的统计方式*高于*该标称数字。仅峰值 RSS（约 11 GiB）也不能说明 GPU 侧余量，因此对 24 GB 目标，运行期间的内存压缩/交换活动应成为任何采用标准的一部分。通俗地说：2976.8s → 2412.6s 是约 9.4 分钟、约 19% 的时间减少——实际有意义——代价是 +4.62 GiB（约 22%）的 footprint 增加，这是真实成本，而且速度比在任何质量修复后都需要重新测量。

**质量——已更正。** 本段早先版本声称有 "重复的对角晶格图案……基线完全不存在"，并以其规律性论证它是结构化的 kernel 伪影而非量化误差。**两个说法都错了。** 用户自己观看，然后对基线帧做全尺寸复查，显示基线*也*在整帧中有对角网：这是一个场景元素（模型放在相机与猫之间的失焦前景网/栅栏），在两个输出中都存在。实际不同的是：在 `ccv_dense` 中网渲染得更强/更清晰，而猫丢失了细节（眼睛、胡须、毛发纹理），调色更暗/更沉闷。所以观察结果是 "细节丢失加上现有网图案增强"，而不是 "新的晶格"。两个假设仍未区分：模型以不同方式强调现有场景元素（内容/焦点变化），还是周期性的计算误差叠加其上——区分它们需要全尺寸、编码前的 RGB 帧（`H3SPIKE_DUMP`）以及超过四张的静帧。"规则，因此不是 int8 量化" 的推理本身也不成立：舍入是确定性的，而每 tile 共享的 scale 可能产生遵循输入/块结构的误差，因此仅凭规律性无法区分量化、布局 bug 或 RoPE 交互。

PSNR：15s 片段的 Y 23.3/avg 25.0 dB 不能与阶段 ③ 的 23.0 dB 作为 "更好" 比较——它们覆盖不同的帧集，ffmpeg 的总体 PSNR 会在所比较的任何帧上聚合每帧 MSE，而且这些 YUV 数字也不能与本节中较早的原始 RGB PSNR 数字比较。

**"dense" int8 路径实际量化了什么（在本地 ccv 检出 commit `6a611be` 中验证）**：不只是 Q/K。`NAInt8AttentionKernel.cpp` 有 `quantize_q`/`quantize_k`/`quantize_v`（每 tile 最大绝对值 scale，钳制到 ±127），而在前向传播中，注意力权重 P（`exp(s − rowmax)`，在 (0, 1] 中）也乘以 127、舍入，并在 PV 乘积中作为 int8 使用（当 Hq == Hk 时 `P_QUANTIZATION_SCALE = 127.0f`，这是 h3 的情况；约第 1550 行）。"稠密" 意味着不跳过任何块，而不是近似很温和。这个桥接设置 `use_quantized_attention = 1`（`h3_gpu_ccv_attention.mm`）。一个合理——**未确认**——的长度依赖机制：每行有更多 key 时，更多注意力质量落在被 7 位 P 舍入清零的小权重上，这会随着序列长度增长而更多削弱弥散/全局贡献。这是一个待检验的假设，不是发现。

**生产长度情况的净结果**：观察到长序列加速（15s 时时间减少约 19%）；观察到细节丢失和网图案增强；暂缓采用；原因未查明。

**结论与建议（阶段 ④ 后更新）**：暂不要采用 `H3_ATTENTION_BACKEND=ccv_dense`。在重复 15s 生成之前，下一步是在短片段上做三方拆分（短片段已经显现偏离）：

| 路径 | 目的 |
|---|---|
| A：生产 MPSGraph SDPA | 参考 |
| B：相同桥接 + 布局/转换路径，**非量化** ccv 注意力（`use_quantized_attention = 0`） | 检查转换、集成和 ccv 的浮点路径 |
| C：当前 ccv 稠密 int8 注意力 | B→C 差异隔离 int8 路径 |

- B 也严重退化 → 检查桥接、布局、转换或 ccv 的浮点 kernel。
- B 正常，只有 C 退化 → 缩小到 int8 路径（仍需区分 "此量化方案的固有限制" 与 "实现 bug"）。
- 集成 C 与独立 C 在相同 Q/K/V 上不一致 → 先修复集成。

然后可以通过重放单个块来便宜地检查长度依赖行为，Q/K/V 从 15s 运行中捕获，而不是完整的 50 分钟生成。注意 `upcast=1` 不会反量化 P/V，因此不能替代 B。RoPE 交互的想法仍只是假设。

**关于阶段 ②–④ 的注意事项**：以上每次运行都在**基础模型上使用 4 步，未使用 Turbo LoRA**。默认是 20 步；4 步是 Turbo LoRA 的工作点。那些输出去噪不足（整体偏软，包括基线），因此阶段 ②–④ 比较的是模糊输出彼此之间，不代表生产质量。15s 片段中的前景 "网" 可能是有意的场景元素，也可能是去噪不足留下的半解析结构；尚未确定。

**阶段 ⑤（A/B/C 拆分，512²/39fr/20 步，seed 7，`h3_generate_cli`）。** B = `H3_ATTENTION_BACKEND=ccv_fp16`（相同桥接、转换和布局处理如 C，但 `use_quantized_attention = 0`，即 ccv 的非量化 FP16 NAX kernel；`H3_CCV_UPCAST=1` 还会将其中间结果切换为 FP32，此处未使用）。C = 与之前相同的 `ccv_dense`。

先做块级检查（第 0 块，第 0 步，此时 Q/K/V 在三条路径中逐位相同——已确认，q/k/v 的相对 L2 = 0）：

| vs A（生产 SDPA） | 相对 L2 | PSNR |
|---|---|---|
| B（ccv FP16） | 0.15% | 82.2 dB |
| C（ccv int8） | 1.57% | 61.9 dB |

因此桥接、转换和布局处理加上 ccv 的浮点 kernel 紧密复现了生产结果，而 int8 量化在此基础上每次调用误差大约增加 10 倍——这就是 int8 路径被隔离出来的成本。

整代生成（B 和 C 各 1000 次调度 = 50 块 × 20 步）：

| | A | B（ccv fp16） | C（ccv int8） |
|---|---|---|---|
| 实际耗时 | 220.3s | 306.1s | 219.8s |
| 峰值 footprint | 12.03 GiB | 12.20 GiB | 12.32 GiB |
| RGB PSNR vs A（编码前，39 帧） | — | 15.3 dB | 15.1 dB |
| RGB PSNR vs B | — | — | 20.4 dB |

发现：

- **在 20 步时，三个输出都清晰且细节丰富**（胡须、毛发、毛线纹理）。第 19 帧面部的放大裁剪显示三者细节相当；C 可能比 B 略软，但这太微妙，没有用户自己观看无法断言。4 步时看到的严重细节丢失在这里没有复现。
- **相对 A 的生成级 PSNR 衡量的是轨迹偏离，不是质量。** B 的每次调用误差只有 0.15%，但最终离 A 的距离（15.3 dB）与 C（15.1 dB）一样远。在 50 块 × 20 步中，即便每次调用的微小差异也会把样本移到另一个——同样有效的——视频。B 和 C 彼此接近得多（20.4 dB；相同构图：猫居中，毛线在中心左侧），而它们与 A 的差距更大（猫更靠左、更大）。这意味着偏离 A 主要来自非 int8 部分（ccv 的浮点 kernel vs MPSGraph），int8 增加了较小的进一步漂移。
- **此长度下的速度**：C 与 A 相当（39 帧时没有收益，与之前一样）；B 慢约 39%，因此 ccv 的 FP16 kernel 在这里不是速度选项。

中期解读：在 20 步和短长度下，没有可见的归因于 int8 路径的质量缺陷；每次调用的 int8 成本是真实且已测量的（相对 L2 约 1.6% vs 浮点路径约 0.15%）。早期阶段 ②–④ 的质量担忧被 4 步去噪不足的设置所混杂。尚未测试：其他 seed，以及 20 步下的长序列（加速收益所在之处，也是 P 舍入假设预测损失更多之处——用 15s 长度捕获的 Q/K/V 做单块重放可以便宜地测试这一点）。

**阶段 ⑥（20 步下的生产长度：768²/362fr ≈ 15s，seed 7，A vs C）。** `h3_generate_cli` 参数与阶段 ④ 相同，只是 `H3SPIKE_STEPS=20`；通过 `H3SPIKE_DUMP` 转储编码前 RGB。

| | A（生产 SDPA） | C（`ccv_dense`） |
|---|---|---|
| 总计（内部单调计时器） | 13727s（3.81 h）* | 10703s（2.97 h） |
| 每个去噪步的中位时间 | 671.2s | 520.2s |
| 解码 + 编码尾部 | 273.9s | 274.0s |
| 峰值内存 footprint | 21.09 GiB | 25.70 GiB（+4.6 GiB） |
| 峰值 RSS | 11.09 GiB | 10.40 GiB |
| 调度次数 | — | 1000/1000（50 块 × 20 步） |
| RGB PSNR vs A（编码前，362 帧） | — | 14.0 dB |
| 平均像素值 | 79.8 | 68.8 |

\* A 应要求在第 2 步和第 3 步之间暂停（SIGSTOP）了约 56.6 分钟。原始总计为 17120.9s；第 2→3 步间隔为 4065.0s，而中位数为 671.2s，因此减去了 3393.8s。`/usr/bin/time -l` 为此暂停后恢复的进程报告了不合理的 1524s 实际耗时，已忽略；改用引擎自己的单调时间戳。

**速度：总体 1.28x，节省 50.4 分钟（22.0%）**；每个去噪步 1.29x。解码/编码尾部相同，因此基本上所有收益都在 DiT 中，符合预期。在 20 步时，DiT 占总时间比例比 4 步时更大，因此整轮收益大于阶段 ④ 的约 19%。

**内存**：与阶段 ④ 相同的 +4.6 GiB footprint 成本（它随序列长度扩展，而非步数）。

**质量（0/120/240/361 的全尺寸编码前帧，加上放大的面部裁剪）**：两个输出都清晰且细节丰富——毛发、胡须，C 中还有清晰的蓝眼睛。两者是**不同的视频**：A 是一只虎斑猫在地板上，浅蓝色毛线球，背景是明亮的窗户；C 是一只重点色（类似暹罗/布偶）的猫躺在有图案的床罩上，深蓝色毛线球，光照更低调。C 的平均像素值更低（68.8 vs 79.8）与更暗的场景一致，因此本身不是退化的证据，14 dB PSNR 反映的是不同内容，不是质量分数。**两者都没有显示 4 步阶段 ④ 运行中看到的前景网或细节丢失**，这支持了那些来自去噪不足的 4 步设置的解读。需要注意一点：在 C 中约第 120 帧，毛线附近的爪子（灰色前腿带白色爪子、带粉色肉垫的白色爪子，以及边缘处一只黑白相间的爪子）难以辨认，解剖上可能有些奇怪；这无法从静帧判断，需要观看动态。目前只有一个 seed。

**净（20 步，15s，seed 7）**：快 1.28x（时间减少 22%），峰值 footprint +4.6 GiB，视频不同但清晰度相当，在这个样本中没有可见的系统性退化。块级 int8 误差（相对 L2 1.6%）是真实的，但在此设置下它表现为不同的样本，而不是明显更差的样本。在采用之前：需要更多 seed 和提示词（人物/面部、快速运动）、动态检查爪子区域，以及 24 GB 机器上的内存余量（压缩/交换），因为 footprint 超过 24 GiB。

### 阶段 ⑦ — 24 GiB 机器：15s 长度运行期间的压缩/交换

设置：768x768，362 帧（15s 配置），**2 步**（DiT 内存峰值，不是完整的 20 步运行），seed 7，50 层，在 24 GiB 的 M5 上。`vm_stat`、`vm.swapusage` 和 `memory_pressure` 每 5 秒采样一次（321 / 268 个样本）。其他桌面 app 在运行；机器未静默，开始时 swap 已占用 1.70 GiB（基线运行）/ 2.70 GiB（ccv_dense 运行），因此下面的 swap 数字是**相对每次运行自身起点的增量**。所有值都是系统级，不是每进程。页大小 16 KiB；下面每个 "GiB" 都是页计数器增量 × 16 KiB。

| | 基线（A） | ccv_dense |
|---|---|---|
| 实际耗时（2 步） | 1613 s | 1345 s（1.20x） |
| DiT 时间（2 步） | 1314 s | 1047 s（1.25x） |
| 每步（第 1 步 / 第 2 步） | 653 s / 660 s | 522 s / 525 s |
| 峰值内存 footprint（`time -l`） | 20.74 GiB | 25.35 GiB（+4.62 GiB） |
| 峰值 RSS | 10.69 GiB | 10.35 GiB |
| 已用 swap：相对运行起点的最大增量（DiT） | +6.43 GiB | +9.42 GiB |
| 结束时已用 swap | 2.71 GiB | 2.76 GiB |
| 压缩器，占用页（最大） | 10.80 GiB | 11.36 GiB |
| 压缩器，存储页 / 未压缩等效（最大） | 12.18 GiB | 11.87 GiB |
| 空闲内存 %（最小） | 17% | 2% |
| 换出，整轮运行 | 30.7 GiB | 32.5 GiB（+6%） |
| 换出，仅 DiT 阶段 | 29.7 GiB | 29.7 GiB |
| 换入，整轮运行 | 25.2 GiB | 25.2 GiB |
| 压缩量，DiT 阶段 | 41.6 GiB | 60.8 GiB（+46%） |
| 解压量，DiT 阶段 | 39.6 GiB | 59.8 GiB（+51%） |
| `Pageouts` 计数器 | 0.010 GiB | 0.015 GiB |

解读这些计数器：压缩/解压/换出/换入是*已处理页*的累积计数器，转换为 GiB，不是事件计数，也不是写入 SSD 的字节数；重新压缩同一页会再次计数。`Pageouts` 是一个单独的（文件支持）计数器，不能说明 swap 流量是否到达了 SSD。"Occupied" 是压缩器的真实 footprint；"stored" 是它所持有内容的未压缩等效量。

这说明：

- 20 步运行更早完成（阶段 ⑥），而这个 2 步运行在相同条件下、在有其他 app 运行的机器上完成，且两个后端都已经在大量交换：**基线本身**每步通过 swap 搬运约 8 GiB，并且在 DiT 期间有 17–19% 的空闲内存。
- ccv_dense 的加速在这种压力下仍然成立：DiT 阶段 1.25x，本轮短运行总体 1.20x，因为在 2 步时加载和 VAE（约 270 s，不变）占比更大。两个后端的步时间都没有从第 1 步到第 2 步恶化。
- ccv_dense 的峰值 swap 使用更高（相对起点 +9.4 vs +6.4 GiB，相差 3.0 GiB——不是 4.6），空闲内存低点低得多（2%，在最初约 3 分钟内触及，即从加载到 DiT 开始，然后其余时间约 11%），DiT 阶段的压缩工作量高约 46%。总换出量相似（DiT 阶段相同，为 29.7 GiB），因此额外的 footprint 没有（可测量地）成倍增加 swap 流量；它增加了压缩工作量。
- **未显示**：*哪些*数据被挤出以腾出空间。系统级计数器无法说明 ccv 的缓冲区是挤掉了本次生成的权重还是其他 app 的内存。早先将其解读为 "额外的约 4 GiB 作为冷数据留在 swap 中" 是猜测，现已撤回。
- **未显示**：机器离不可用有多近。仅空闲百分比不是压力指标（Apple 会权衡 swap 速率、wired/committed 内存和文件缓存）；没有做 UI 响应性检查，`memory_pressure` 也只采样了其空闲百分比。
- **未显示**：关闭其他 app 时的行为（未测量），或超过 20 步的行为（只运行了 2 步；步节奏平稳），或在 16 GB 机器上的行为。

+4.62 GiB 从何而来（来自代码，尚未插桩——**已被阶段 ⑧ 取代**：rows 是 62,847，不是约 86.4k，且 ccv 的内部 int8 scratch 也是总量的一部分）：`h3_gpu_ccv_attention.mm` 的 `ensure_scratch` 在第一次注意力调用时一次性分配**四个**私有 FP16 缓冲区（q、k、v、out），每个 `rows × 56 heads × 128 dim × 2 B`，直到设备变化或进程退出才释放——因此它们在 VAE 阶段也常驻。四个约 1.15 GiB 的缓冲区 ⇒ 如果 `rows` ≈ 86.4k，约 4.6 GiB 与测得的 footprint 增量匹配；`rows` 值本身没有被打印，因此这个匹配是反推的，不是确认的。bf16→fp16 转换拷贝的元素数量与 `dit->query/key/value` 相同，而通过 grep，这三个只被注意力调用点（以及 QKV dump）读取，这使得**原地转换**（或复用注意力调用已消费缓冲区的转换）成为削减 4.6 GiB 中约 3.5 GiB 的候选方案。在改动任何代码之前，需要对照激活别名模式（`dit->qkv` 别名）和 dump 钩子验证。

状态：**仅实验性可选启用**（`H3_ATTENTION_BACKEND=ccv_dense`）。不是默认：图像质量验证（更多 seed/提示词、动态中的爪子）和内存削减都应先落地。记录结论："在 24 GiB 机器上，此配置在其他 app 运行时于 swap/压缩下运行完成，并保持了 1.20x（2 步）/ 1.28x（20 步）的加速；额外内存被逐出到哪里以及更长运行的内存行为尚未查明。"

下一步，按顺序：(1) 对 `rows` 和 scratch 大小/生命周期插桩（在分配时打印）；(2) 测试原地/共享缓冲区变体以削减 +4.6 GiB，并在 DiT 后释放 scratch；(3) 在静默机器上、用上面的分阶段（加载/DiT/VAE）采样重新测量。

*已被取代（2026-10-04）：* (1) 和 DiT 后释放已在阶段 ⑧ 完成；+4.6 GiB 的 FP16 转换拷贝随着阶段 ⑨ 的 direct 路径而消失，这正是 app 快速模式使用的路径。剩下的是 DiT 期间 ccv 自己的 int8 scratch（约 1.26 GiB），以及 (3)，静默机器上的重新测量。

### 阶段 ⑧ — ccv 内存分解（实测）与 DiT 后释放

`H3_CCV_MEMLOG=1`（诊断用，在 `h3_gpu_ccv_attention.mm` 中）在桥接层和 ccv 的 scratch 大小或 `MTLDevice.currentAllocatedSize` 任一增长时打印它们。15s 配置（768x768，362 帧），首次注意力调用：

| 项目 | 大小 |
|---|---|
| rows / heads / head_dim | 62,847 / 56 / 128 |
| 输入布局 | BF16，head-major `[heads, rows, dim]`（int8 QKV 路径总是输出 head-major） |
| 桥接 FP16 Q/K/V/out（4 × 900,974,592 B） | 3.356 GiB |
| ccv context scratch，int8 路径（`request_scratch`） | 1.266 GiB（仅 int8 Q/K/V 就 1.259 GiB；其余为 scales、V 均值、L） |
| ccv context scratch，fp16 路径 | 0.016 GiB |
| 合计，int8 路径 | **4.622 GiB** |

合计与测得的 footprint 增量（+4.62 GiB）匹配，一致但不能证明没有其他差异。早先阶段 ⑦ 的反推（4 个外层缓冲区，rows ≈ 86.4k）在两点上都错了。

生命周期（来自 ccv `6a611be`，正在使用的提交）：桥接缓冲区在首次注意力调用时分配，并一直保留到进程退出；ccv 的 `request_scratch` 只会增长（≥ 512 MiB 的大小精确分配，较小的向上舍入到 2 的幂），并由 context 持有直到销毁。因此两者在 VAE 期间都保持常驻。

同样来自阅读该提交：int8 路径的 `data_type` switch 接受 `MTL::DataTypeBFloat`，且 `batched` + `batch_dims_q` 可以将 head-major 布局描述为 batch = 56、Hq = Hk = 1，这也会使 ccv 输出为 head-major，即默认 int8 head-major 输出投影所消费的布局。这将移除全部四个桥接缓冲区（以及两次转换）。**尚未尝试**：BF16 I/O 和该形状下 int8 kernel 的正确性/速度未经验证。

原地转换不是直接替代：桥接转换既是 head-major → row-major 的重排，也是 BF16 → FP16 的转换，因此输入和输出在当前 kernel 下不能共享缓冲区。

**DiT 后释放**（已实现）：在 `h3.c` 中去噪返回后（无论是否缓存）立即调用 `h3_dit_release_backend_scratch()` → `h3_gpu_ccv_release_scratch()`，后者仅在 DiT 的 `h3_gpu` 没有打开或进行中的命令缓冲区时执行（`h3_gpu_submit` 会等待并清除它们），即在 GPU 完成时而非 CPU 调用返回时执行。它丢弃四个桥接缓冲区，并将 ccv 的 scratch 缩回初始的 64 KiB（`request_scratch` 会解引用当前缓冲区，因此不能为 null）；context 和已编译的 pipeline 保留。

检查：

- 短片段（512x512，39 帧，20 步，seed 7）：RGB dump 与变更前的 ccv_dense 运行逐字节相同；释放释放了 0.297 GiB。
- 15s 配置，2 步：解码视频帧和音频采样与阶段 ⑦ 的 ccv_dense 运行相同（md5）；释放时设备分配 27.590 → 22.967 GiB（−4.62 GiB）。实际耗时 1340 s（原为 1345 s）。
- VAE 阶段（270 s，系统级，其他 app 运行）：压缩器占用最大值 2.51 → 0.52 GiB，存储最大值 3.05 → 1.08 GiB，空闲内存 % 中位数 68 → 76。两次运行在 VAE 期间 swap 使用几乎未变。
- 如预期，DiT 不变：峰值 footprint 25.35 GiB，swap 相对起点最大 +9.46 GiB（原为 +9.42）。此更改对 DiT 峰值或早期的低空闲内存读数没有帮助。

下一步：上述 BF16 / batch = 56 head-major 路径（从 DiT 本身移除最多 3.36 GiB），在任何生成运行之前先在块级与当前 int8 路径验证；然后是静默机器的 2 步重新测量。

### 阶段 ⑨ — BF16 head-major direct 路径（`H3_CCV_DIRECT=1`）

`H3_ATTENTION_BACKEND=ccv_dense H3_CCV_DIRECT=1`：当 Q/K/V 以 head-major 到达（默认 int8 QKV 路径）且后续投影可以接受 head-major 输出时，桥接层将 BF16 缓冲区直接传给 ccv 的 int8 kernel，作为 batch = 56、Hq = Hk = 1，将 BF16 head-major 输出写入 `attention_heads`；随后默认的 int8 head-major 输出投影像生产中一样运行。没有桥接 FP16 缓冲区，也没有转换/重排 kernel。需要 ccv 补丁 `tools/ccv_eval/ccv-na-int8-bf16-lse-store.patch`（BF16 `L` store 编译失败）。注意力输出 dump（`H3_DUMP_ATTENTION_QKV`）现在在 CPU 上重排 head-major 输出而不是跳过它，因此路径 A 不再需要 `H3_DISABLE_HEAD_MAJOR_ATTENTION_OUTPUT=1` 就能比较。

块级（512x512，39 帧，第 0 块第 0 步；Q/K/V 在三次运行中逐字节相同，因此这是每次调用误差）：

| vs | 相对 L2 | PSNR |
|---|---|---|
| ccv_dense（FP16 桥接）vs A | 1.5730% | 61.94 dB |
| direct vs A | 1.5725% | 61.94 dB |
| direct vs ccv_dense | 0.144% | 82.71 dB |

在该块上，direct 相对生产保持与现有 int8 路径相同的误差；两者之间的 0.144% 只在第 0 块第 0 步测量（还不是每个块的每次调用数字），大概是 BF16 vs FP16→BF16 输出舍入（未验证）。第 30 块第 1 步也被转储，但其输入在运行之间已经不同（Q 相差 12%），因此它只显示累积偏离（direct 18.0%，ccv_dense 18.5% vs A），不能用于比较 kernel 精度；深层块的每次调用检查需要在相同输入上重放。

15s 配置，2 步，采样方式与阶段 ⑦ 相同（其他 app 运行，系统级计数器，swap 为相对每次运行起点的增量）：

| | A | ccv_dense（阶段 ⑧） | direct |
|---|---|---|---|
| DiT 时间（2 步） | 1314 s | 1042 s | **954 s** |
| 每步 | 653 / 660 s | 522 / 525 s | 479 / 474 s |
| DiT 相对 A 加速 | 1.00x | 1.26x | **1.38x** |
| 实际耗时 | 1613 s | 1340 s | 1253 s（1.29x） |
| 峰值 footprint（`time -l`） | 20.74 GiB | 25.35 GiB | **22.00 GiB**（+1.26） |
| 设备分配，DiT | — | 27.59 GiB | 24.23 GiB |
| 已用 swap，最大增量（DiT） | +6.43 GiB | +9.46 GiB | +6.42 GiB |
| 压缩器占用，最大（DiT） | 10.80 GiB | 10.41 GiB | 6.66 GiB |
| 空闲内存 %，最小 / 中位（DiT） | 17 / 20 | 8 / 13 | 17 / 19 |
| 换出 / 压缩量，DiT | 29.3 / 41.4 GiB | 30.8 / 55.9 GiB | 26.6 / 39.2 GiB |

剩余的 +1.26 GiB 是 ccv 的 int8 scratch（int8 Q/K/V 1.259 GiB），在 DiT 后释放（阶段 ⑧）。整个更改使 DiT 比 FP16 桥接快约 9%；原因未隔离（去掉的转换 pass、head-major 而非 row-major 输出投影、批处理调度形状，以及更少的压缩工作，各自都可能有所贡献）。基线本身在 24 GiB 上仍然大量交换。各运行一次，机器未静默。

**在相同输入上重放**（`tools/ccv_eval/h3_direct_replay.cpp`：将一次捕获的调用分别通过 FP16 桥接设置和 direct 设置运行，将两者与捕获的 MPS 生产输出做 diff；从 FP16 捕获重建的 BF16 输入在每种情况下都精确一致）：

| 捕获 | 桥接 vs 生产 | direct vs 生产 | 最差头（两者） | 最后 128 行（桥接 / direct） | direct vs 桥接 |
|---|---|---|---|---|---|
| 短，第 0 块第 0 步 | 1.565% | 1.573% | #49：3.67% / 3.68% | 1.35% / 1.35% | 0.169% |
| 短，第 30 块第 1 步 | 2.767% | 2.772% | #42：9.62% / 9.63% | 2.55% / 2.56% | 0.169% |
| 短，第 49 块第 1 步 | 3.531% | 3.534% | #3：12.80% / 12.80% | 3.25% / 3.25% | 0.168% |
| 15s（rows 62,847），第 0 块第 0 步 | 1.673% | 1.680% | #49：4.83% / 4.83% | 1.29% / 1.30% | 0.169% |

direct 在所有地方都紧跟桥接（约 0.17%，相同的最差头，无尾部效应），因此 direct 布局本身增加的东西很少。另外，对**两条** ccv int8 路径而言，这里较晚捕获的相对 MPS 误差更大（第 0 块第 0 步 1.6%，第 30 块第 1 步 2.8%，第 49 块第 1 步 3.5%）——这些捕获之间的块和扩散步都不同，因此这不是干净的深度趋势。12.8% 是最差单个头的相对误差（块总计 3.53%）；参考范数小的头会放大相对误差，因此它本身不能说明该头对图像或运动重要。与 MPS 的共同差异不能仅归因于 int8 量化：ccv 的其他算术也是两条路径共有的，隔离量化需要让相同 Q/K/V 通过 ccv 的非 int8 路径。

**短片段，20 步，seed 7**（512x512，39 帧）：direct 的视频与 ccv_dense 的非常接近（两者之间 RGB PSNR 24.4 dB，相同构图，非常相似的姿态变化）；两者都与 A 在构图上不同（15 dB），与之前一样。三者中都没有看到前景网、晶格或形状破损。三者都抬头；A 结束时脸部大幅向右转，而 int8 运行没有，它们显示毛线被拉紧到嘴边。平均帧间差异 10.1（A）vs 8.3（两条 int8 路径），但这也取决于构图、纹理和亮度。在约 1.6 s 的片段中，这无法区分 "选择了不同的动作" 与 "产生运动的能力较弱"；需要更多 seed。此处 DiT 时间：A 182 s，ccv_dense 182 s，direct 172 s（短序列收益很小）。

**另外三个 seed，短片段，20 步**（seed 11、23、42 预先固定；A vs direct；相同提示词/模型/采样器）。盲评：每个 seed 的一对以随机顺序作为 X/Y 展示（帧 0/8/16/24/31/38），评估在打开密钥之前写入文件。结果三个 seed 都是 Y = direct（每个 seed 洗牌的 1/4 结果；记录下来是因为固定位置可能被学会，尽管评判时不知道密钥）。

| seed | 盲评（Y = direct） | 平均 \|ΔF\| A / direct | RGB PSNR A vs direct |
|---|---|---|---|
| 11 | 两者都蹭毛线、抬头、转向镜头；Y 的转头略充分 | 8.41 / 8.83 | 17.4 dB |
| 23 | 两者都鼻子贴毛线、抬头、线被拉动；Y 结束时线在嘴边，抬头略大 | 7.55 / 7.69 | 15.4 dB |
| 42 | 两者都低运动（头低在毛线上、嗅闻）；Y 嘴部动作稍多 | 6.95 / 6.40 | 17.5 dB |

在这三个 seed 中没有持续较弱的一方（加上 seed 7，其中 A 的最终转头更大）；半尺寸下两者都没有可见的网/晶格或形状破损。帧差均值指向两个方向。因此：没有迹象表明 direct 会系统性削弱提示的动作；继续 15s、20 步的 direct 运行。

**15s，20 步，seed 7，direct**（设置与阶段 ⑥ 相同；A 和 ccv_dense 来自阶段 ⑥ 作为参考；引擎单调时间戳，A 按阶段 ⑥ 的方式对其 56.6 分钟暂停做了校正）：

| | A | ccv_dense | direct |
|---|---|---|---|
| 总计 | 13727 s（3.81 h） | 10703 s（2.97 h） | **9506 s（2.64 h）** |
| 每个去噪步中位时间 | 671.2 s | 520.2 s | **459.9 s** |
| 解码 + 编码尾部 | 273.9 s | 274.0 s | 273.0 s |
| 相对 A 加速（总计 / 每步） | — | 1.28x / 1.29x | **1.44x / 1.46x** |
| 相对 A 节省时间 | — | 50.4 分钟（22.0%） | **70.4 分钟（30.7%）** |
| 峰值 footprint（`time -l`） | 21.09 GiB | 25.70 GiB | 22.35 GiB |
| RGB PSNR vs A / vs ccv_dense | — | 14.0 dB / — | 14.1 dB / 19.5 dB |
| 平均 \|ΔF\| | 5.21 | 3.48 | 4.01 |

整轮运行在这台 24 GiB 机器上，有其他 app 运行；可用磁盘空间很低（运行前 16–19 GiB，运行后 8.2 GiB），这很重要，因为 swap 位于同一卷上。

质量，来自全尺寸帧 0/120/240/361、第 120 和 240 帧爪子的裁剪，以及视频：direct 与 ccv_dense 是同一场景（重点色的猫躺在有图案的床罩上，深蓝色毛线球，咬着毛线，最后抬头，清晰的蓝眼睛），姿态变化非常相似；A 是不同场景（地板上的虎斑猫，最后走开）。Direct 清晰（毛发、胡须、眼睛）；没有看到前景网或晶格。观看视频后看爪子（约 4–6 s 和 9–11 s）：前景中露出肉垫的爪子与伸过毛线的白色爪子重叠；没有明显多余的肢体，但白色脚趾像粗手指一样分开，某些地方看起来有些不自然，尤其是 direct 约 10 s 处——ccv_dense 也有类似的描绘。记录为：**爪子形状疑似不自然，但未确认因改用 direct 而恶化**；A 的姿态和场景不同，因此这一比较也不能将它们归因于 int8。Direct 也显示了头部运动、爪子运动、嘴接触毛线以及最后的抬头——运动没有丢失。这不是暂缓 direct 的理由。int8 运行较低的平均帧差与躺着的猫 vs A 行走的猫一致；这不是同类的运动度量。

**目前的评估**：在这些比较中没有发现会阻碍采用的持续退化（不是质量相等的证明）。此时不需要将后续块路由回 MPS 或更改量化。Direct vs A，15s/20 步（单次运行，暂停校正）：1.44x，节省 70.4 分钟（30.7%），footprint +1.26 GiB；vs ccv_dense：快 11.2%（约 20 分钟），footprint 少 3.35 GiB。猫提示词的 seed 数量检查到此为止。

**下一步**（朝向 M5 上可选启用的 "快速模式（实验性）"，告知用户相同 seed 会得到与标准模式不同的视频）：(1) 从 H3MacPiSpike / Swift app 做最小 direct 运行——先 kernel 构建和调度，然后短片段；如果之前的仅 Swift 问题仍在当前 direct 路径上存在，则重新复现它；(2) 在同一 app 进程中连续两次短生成——DiT 后释放、scratch 重新分配、缓存复用；(3) 一个人物运动提示词和一个快速物体提示词，短，20 步，相同 seed，A vs direct——提示词遵循、形状、时间稳定性。只有在真实使用后才更改默认后端。

**Swift app 检查**（2026-09-30）：

- *仅 Swift 的 shader 失败——根因找到*（见上文第 5 项的 Resolved 注释）：Metal 的默认语言版本跟随可执行文件中记录的 SDK（SwiftPM 构建为 `sdk 13.0`），该版本早于 `MetalPerformancePrimitives`。通过 `tools/ccv_eval/ccv-na-attention-msl4-options.patch` 修复（在 ccv 的两个注意力 kernel 中显式指定 Metal 4.0）。与 Swift 或 XPC 无关。
- *最小运行*：正常构建的 H3MacPiSpike 中 `H3_CCV_WARMUP_DIAG=1` 通过。*从 Swift 运行短片段*（direct，seed 7，20 步）：解码视频与 CLI 的 direct 输出 md5 相同。
- *在同一进程中连续运行*（`H3SPIKE_REPEAT=2`，新增）：未缓存（app 的默认——除非设置，`cache_enabled` 关闭）以及使用 `H3SPIKE_CACHE=1`（准备好的 DiT 通过 `h3_dit_reset_run` 复用）：全部四个输出与单次 CLI 运行 md5 相同；DiT 后释放和下一次运行的 scratch 重新分配都发生（每次 0.125 GiB）。峰值 footprint 未缓存 13.4 GiB，缓存 18.7 GiB（条件化和 VAE 解码器保留）。
- *与 ccv 无关，顺带发现*：没有每轮运行的 `autoreleasepool`，H3MacPiSpike 的顶层循环会让第 1 轮的 Metal 对象存活——第 2 轮时设备分配 14.4 → 26.2 GiB（footprint 不变，与 mmap 支持的零拷贝权重缓冲区一致）。每轮使用 `autoreleasepool` 后保持在 14.4 GiB。H3Engine 从 `DispatchQueue.global().async` 调用 `h3_generate`；系统全局队列默认 `AutoreleaseFrequency.never`，且不设置每项池，因此也不能保证 app 会释放每次生成的对象（此处早先的注释假设它会——已撤回）。修复：在后台闭包内为一次生成使用一个 `autoreleasepool`，覆盖 `h3_generate` 及结果处理/清理，无论成功、错误还是取消都退出；池不能替代现有的 GPU 完成等待。应用后 app 是否真的增长相同幅度还有待检查。

**人物和快速物体提示词**（短，20 步，seed 7，A vs direct；帧条 0/8/16/24/31/38，原始尺寸上半身裁剪，以及视频）：

- *人物*（"A woman dancing in a sunlit studio, spinning around and raising both arms above her head."）：两者给出相同的影棚和构图；舞者在两者中都后 → 前 → 后转，双臂抬起，头发飞扬。差异是服装颜色（灰色 vs 米色长裤）和姿态细节。两者中面部在转身中途都有运动模糊；两者中手都很小，手指细节很少。没有看到 direct 更差的地方。平均 |ΔF| 6.12（A）/ 5.11（direct）。
- *快速物体*（"A red rubber ball bouncing quickly across a wooden floor and hitting a wall."）：两者都显示球在跟随镜头下飞向墙角；两者都没有显示清晰的弹跳，因此 "弹跳" 的遵循在两者中都很弱。平均 |ΔF| 6.87 / 8.23。

每个提示词一个 seed；没有会阻碍可选启用快速模式的差异。

**app 中的可选启用快速模式**（2026-09-30，撰写时未提交）：

- Engine：`h3_params.fast_attention`（追加在最后；默认 0）和 `h3_fast_attention_available()`（ccv 后端已链接**且** GPU 有神经矩阵加速器）。`h3_generate` 每次生成解析一次注意力路径，并在 DiT 上设置（`h3_dit_set_attention_mode`，在复用的已准备 DiT 上也设置）；`run_block` 不再读取环境。`H3_ATTENTION_BACKEND` / `H3_CCV_DIRECT` 仍有效，仅作为 `fast_attention` 为 0 时的诊断覆盖。在不可用的地方请求快速模式会以显式错误失败，绝不静默回退。`h3_result` 报告 `ccv_attention_calls` / `ccv_attention_direct_calls`——实际运行的路径。
- H3Engine：后台闭包内每次生成一个 `autoreleasepool`（调用 + 结果处理，所有退出路径都保留）；`H3GenerationParams.fastAttention`；`H3Engine.fastAttentionAvailable`；每次生成一行 `NSLog`，包含请求/实际路径以及池排空后的设备分配。
- H3MacPi：速度选择器下方的 "Fast mode (experimental)" 复选框，仅在可用时显示，默认关闭，与速度预设分开（它们都不会开启它），并注明相同 seed 会得到不同视频，且与速度预设的组合未经验证。该值在开始时复制到参数中，因此运行期间切换无效。历史显示请求/使用；计时校准为快速模式保留单独的历史；HTTP API 接受 `"fast_attention": true|false`（默认 false；不可用时 400）。
- 检查：带参数的 CLI——`fast_attention=1` → 1000/1000 direct 调用，视频与早先环境变量选择的 direct 运行 md5 相同；`fast_attention=0` → 0 次 ccv 调用，与早先标准运行 md5 相同。不带 `CCV_DIR` 构建：available = false，快速请求报错。**真实 app，一个进程，通过 HTTP API，标准 → 快速 → 标准**（512x512，56 帧，20 步，seed 7）：日志路径为标准（0 ccv）/ 快速（1000/1000 direct）/ 标准（0 ccv）；第 1 和第 3 次运行 md5 相同（快速运行没有留下任何东西）；每次生成后的设备分配 0.002 GiB。时间 238 / 244 / 242 s——在这个短长度下快速模式没有收益（与早先短片段测量一致），因此 UI 说明称收益随片段长度增长。
- 后续：UI 说明现在说短片段收益很小，且在某些条件下可能更慢（一次短测量，不是 "总是更慢"）；生成期间它还说明更改从下一次生成生效（其他设置行为相同）。历史和计时校准以实际运行的路径（`ccv_attention_calls`）为键，因为诊断环境变量覆盖可以在复选框关闭时路由到 ccv（记录在 `tools/ccv_eval/README.md` 中）。
- UI 已在屏幕上检查（仅窗口捕获；一个仅捕获构建将速度部分移到表单顶部，因为真实的部分位于 Advanced Settings 下方的折叠线以下，且无法发送滚动事件）：复选框可见，其完整注释已换行，初始关闭；运行期间（通过 API 开启快速模式，速度预设保持 Standard）显示 "next generation" 注释和草稿摘要中的 Fast mode (experimental)，日志报告 150/150 direct 调用，之后 0.002 GiB。速度预设的独立性是构造性的（`speedMode` 中没有任何东西触碰 `fastAttention`），不是通过点击验证的。**此 UI 检查的范围**：仅控件的渲染——在真实布局中到达它们（打开 Advanced Settings、滚动）以及手动切换预设尚未检查；在下次正常构建的手动使用中再做。
- 调用次数 vs 步数：API 请求 2 步，但 app 在构建参数之前将步数钳制到 `stepsRange = 3 ... 20`（`GenerationViewModel.swift`），因此引擎运行了 3 步——3 × 50 块 = 150，与计数器匹配（20 步运行：20 × 50 = 1000）。这是预先存在且与快速模式无关的：API 接受低于范围的步数而不报错，草稿摘要显示未钳制的 "Steps 2"。

**快速模式与其他加速组合**（短，20 步，seed 7，CLI）：引擎和 app 不禁止任何组合，两个尝试的组合都端到端走 direct 路径——复用 2（app 的新默认）550/550 direct 调用（11 次模型评估 × 50 块），以及 Fastest 预设（45 层、core reuse 4、token reduction）270/270（6 次核心评估 × 45 块；token reduction 更短的行数仍走 direct 路径）。四个片段都连贯，没有看到破损；每个快速片段的构图都接近其标准对应物。此短长度下的 DiT 时间：103.5 / 105.0 s（复用 2）和 35.4 / 36.9 s（Fastest）——如预期没有收益，因为其他设置已经削减了注意力工作；长片段组合的收益未测量。

**App 默认值更改**：去噪复用现在默认为 2（也是 HTTP API 的默认值）；计算模式在有张量能力的 GPU 上已经是 int8 注意力缓存，否则为 SSD 流式。选择 Fast/Fastest 预设会将复用恢复为 1，因此预设保留其核心复用（引擎不会与复用 > 1 组合）及其测得的 2.8x/3.2x 数字；之后仍可手动提高复用。恢复过去的结果会在其保存的复用之前设置预设，HTTP API 在 "speed_mode" 之后应用显式的 "reuse"（没有 "reuse" 的预设得到 1）。除构建外未做运行时测试。形状和长度移到了提示框底部边缘的工具栏（菜单）；它们的独立部分已移除。渲染已在屏幕上检查；通过点击打开菜单未检查。

**音频——45 层预设会破坏它**（2026-10-01；以上比较都没有检查音频）。用户一次 15 s 生成使用速度预设 + 快速模式，产生了响亮的宽带噪声，频谱上有音调带。在 5 s 下隔离（512x512，124 帧，20 步，seed 7，相同提示词），根据频谱图和 RMS / 频谱平坦度判断：

| 设置 | 音频 |
|---|---|
| 标准 | 安静噪声，-49 dB |
| 仅 45 层 | 宽带噪声 + 音调带，-24 dB（损坏的模式） |
| 仅 core reuse 4 | 类似标准，-49 dB |
| core reuse 4 + token reduction | 类似标准，-53 dB |
| 仅去噪器复用 2 | 类似标准，-44 dB |
| core reuse 4 + 快速注意力 | 类似标准，-52 dB |
| Fast / Fastest 预设（45 层） | 损坏模式，-33 / -27 dB；使用快速注意力时相同模式响 6–8 dB |

因此，在这些条件下（5 s，seed 7，此提示词），仅减少到 45 层就复现了问题——按 gate 排序移除 5 个 DiT 块，早先仅根据视频评判。它在没有快速注意力时也会发生；加入快速注意力使损坏音频变化 +6–8 dB，因此 "快速注意力对音频没有影响" 也没有得到证明。排序（`h3_dit_schedule_gate_score`）对所有模态（视频和音频）的 AdaLN gate 绝对值取平均，因此不是仅视频的；但平均 gate 小并不能证明某个块对音频不需要。能说的是：基于 gate 的排序可能无法捕捉丢弃块对音频的影响。
App 中的修复：预设保留全部 50 块；Fast = core reuse 4（DiT 阶段时间 204 s vs 标准 557 s，约 2.7x——仅 DiT，不是整代生成），Fastest = + token reduction（189 s，约 2.9x DiT）。那里还测量到：core reuse 4 + 快速注意力 DiT 耗时 244 s，比单独 core reuse 慢约 20%——因此预设和快速模式的收益不能相乘，仍是独立选择。这里 "与标准相同" 的音频仅意味着没有添加响亮噪声；想要的声音（叫声、语音）是否保留需要用带明确声音的提示词试听。引擎自己的 h3.h 注释 "45 is the validated fast setting" 仅针对视频。标准路径本身的音频因 seed 而异（近乎无声的噪声或削波的响亮音频）——这是一个单独的、预先存在的问题。

**修复后在打包的 .app 中检查**（2026-10-01；带明确声音的提示词："A golden retriever sits on a wooden porch and barks loudly three times, while a gentle acoustic guitar melody plays in the background."，5 s，seed 7，通过 HTTP API）。H3Engine 现在记录实际交给引擎的参数：
标准 → `dit_layers 50, denoise_reuse 1, core_reuse 1, token_reduction 0`；Fastest（请求中没有 "reuse"）→ `dit_layers 50, denoise_reuse 1, core_reuse 4, token_reduction 1`——预设将复用重置为 1 并保留 50 层。整代生成时间 599 s vs 167 s。频谱图：两者都有类似吠叫的宽带瞬态，其间有音调（谐波）线，没有宽带噪声/音调带模式；标准中 4 声吠叫，Fastest 中 5 声（都不是要求的恰好 3 声）；RMS -10.2 / -10.7 dB，两者中约 2.8–2.9% 的样本削波（响亮的吠叫；标准路径也出现削波）。用户通过耳朵确认修复后的音频没问题，并且打包的 .app 中提示词输入可用（早先的 "无法输入" 来自启动裸可执行文件）。599 s vs 167 s 是对比复用 1 的参考运行，不是相对 app 默认标准设置（复用 2）的加速。去噪器复用 2 作为用户的明确选择保持 app 默认。

**层数作为独立设置；预设不再覆盖复用**（2026-10-01）：Advanced Settings 增加 Layer count（35–50，默认 50，低于 50 时有红色警告称 45 层破坏了音频）；它独立于速度预设应用，预设不再触碰它。选择 Fast/Fastest 不再重写存储的复用：引擎获得 `effectiveDenoiseReuse`（预设下为 1，Standard 下为存储值），预设激活时复用选择器被禁用并附有说明，回到 Standard 时再次使用存储值（默认 2）。历史记录表单值、有效复用和层数；计时校准也以非 50 层数为键；HTTP API 接受 `"dit_layers"`（35–50 之外为 400）并按给定存储 `"reuse"`。通过 API 在打包的 .app 中检查（记录引擎参数）：Fastest → 层 50，复用 1，core reuse 2（10 步），token reduction 1；Standard 无复用 → 层 50，复用 2；`dit_layers 45` → 45；`dit_layers 30` → 400。未做点击测试。

| app 设置 | 层数 | 有效复用 | core reuse | token reduction |
|---|---:|---:|---:|---|
| Standard（默认） | 50 | 2 | 1 | 否 |
| Fast | 50 | 1 | 4（steps/5，最大 4） | 否 |
| Fastest | 50 | 1 | 4（steps/5，最大 4） | 是 |

**API 拒绝越界值而不是钳制**（2026-10-02，aeb3502；steps 在 28043d5）：POST /api/generate 过去会静默钳制或重写若干字段——`"steps": 2` 会运行 3 步（150 次 ccv 调用），`"reuse": true` 会运行复用 1，而 `"seed": "7a"` / `-1` 会运行 seed 7 / 1，因为非数字被剥离。现在对 3–40 之外的 `steps`、1–3 之外的 `reuse`（引擎的限制）、1–15 之外的 `seconds` 和 35–50 之外的 `dit_layers`，以及其中任何字段的 JSON 布尔值，都返回 400。`seed` 接受 0–UInt64.max 作为数字或十进制字符串（字符串为 JSON 数字是 double 的客户端保留大 seed）。对照运行中的 .app 检查：每个被拒绝的值都返回 400 且未启动作业；有效值通过与后续失败字段配对来检查，因此没有生成任何东西。然后四次真实运行（256×256，1 s，3 步，相同提示词）：seed 最大值作为数字和作为字符串给出相同的解码视频和音频（MD5），在 app 重启后也是如此，引擎日志显示 `seed 18446744073709551615`；seed 42 给出不同的视频和音频。

**网格：尺寸 × 长度 × 速度预设 × 快速模式**（2026-10-02/03，打包的 app 通过其 HTTP API 驱动，各运行一次，其他 app 运行）：方形，计算模式 int8 注意力缓存，20 步，提示词 "A cat playing with a ball of yarn."，seed 7（引擎日志在全部 36 次运行中显示 `seed 7` 和 `ssd_streaming 0`；之后用相同请求的一次运行在生成期间打开了 `~/models/cache/dit_int8_v2.cache`）。Standard 以默认复用 2 运行，fast/fastest 以复用 1 和 core reuse 4 运行。从请求到完成文件的实际耗时，快速模式关 / 开：

| 尺寸 | 长度 | standard | fast | fastest |
|---|---|---|---|---|
| 256×256 | 5 s | 94 / 99 s | 68 / 69 s | 58 / 58 s |
| 256×256 | 10 s | 174 / 174 s | 108 / 108 s | 88 / 88 s |
| 256×256 | 15 s | 264 / 259 s | 164 / 164 s | 128 / 128 s |
| 512×512 | 5 s | 359 / 339 s | 224 / 209 s | 164 / 158 s |
| 512×512 | 10 s | 956 / 815 s | 565 / 489 s | 374 / 339 s |
| 512×512 | 15 s | 1808 / 1467 s | 1036 / 851 s | 665 / 565 s |

- 快速模式在每次 "开" 的运行中都走 direct 路径（复用 2 时 550/550 次 ccv 调用 = 11 次模型评估 × 50 块；core reuse 4 时 300/300 = 6 × 50），"关" 的运行中为 0。在 256×256 没有收益（5 s standard 时 -5%，其余 0–2%）；在 512×512，5 s 时节省 3–7%，10 s 时 9–15%，15 s 时 15–19%。
- **更正**：早先单次运行 "core reuse 4 + 快速注意力 244 s vs 204 s DiT"（5 s，512×512，上面的音频隔离）未得到证实：这里带快速模式的 fast 预设在每个 512×512 情况下都更快（5 s 时 209 vs 224 s）。两次测量在构建和运行条件以及计时对象（DiT 阶段 vs 整轮运行）上不同；早先变慢的原因未确定。README 不再说收益不能组合。
- 预设 vs 标准：fast 1.37–1.75x，fastest 1.60–2.72x，随尺寸和长度增长。512×512 15 s 最佳：fastest + 快速模式，565 s vs 1808 s（3.2x）。
- 长度缩放（standard，关）：256×256 为 1 : 1.85 : 2.81，512×512 为 1 : 2.66 : 5.04，对应 5/10/15 s。
- 全部 36 次运行中已用 swap 保持在 559–715 MiB（在 24 GB 上 512×512 15 s 没有分页，与上面 768×768 15 s 的 CLI 运行不同）。
- 输出：全部 36 个文件都有请求的帧数（124/243/362）；中间帧都显示连贯的猫和毛线（512×512 15 s fastest 运行中的一个红色块，在全尺寸下是一个缠结的毛线球）；构图如预期随设置不同。音频平均电平 -36 到 -64 dB，都不接近损坏音频的电平（-24 到 -33 dB）；未试听。

视频、results.csv/json 和一张联系表：`~/Movies/H3MacPi-grid/2026-10-02/`（不在仓库中）。

**相同请求和 seed 给出不同视频——已修复 / 在受支持的 app 条件下验证**（2026-10-04，`feature/projects`；256×256，1 s，3 步，int8 缓存，standard，快速模式关）。在测试项目时，固定请求和 seed 大约每 7 次运行有 1 次输出不同视频（约 30 dB PSNR，不同样本）。日志记录的引擎参数相同。

未能解释它的步骤：H3Engine 在生成的自释放池内结束了事件流，因此一个批次可能在上一次运行的 Metal 拆除期间启动下一次运行——已修复（流现在在池排空后结束），并且每次生成和缓存构建现在都在一个进程级串行队列上运行，但之后的 50 次运行检查仍给出 6 个不同 seed（FL2VA 单次：10 次运行，10 个不同视频）。int8 缓存预取顺序正确（`h3_gpu_submit` 等待，然后在槽位复用前 join 读取线程；部分读取会循环）。

用 `H3_DEBUG_HASHES=1`（新增，默认关闭）定位：文本嵌入、条件视频/音频、视觉输出、初始噪声、每个 Qwen 层的输出、去噪后的 latent 以及交给写入器的每个 RGB 块的 FNV 哈希。视觉输出、条件和噪声始终匹配；Qwen 文本嵌入不匹配，层内的逐 op 哈希（每个 op 后 GPU 等待）显示 `h3_gqa_causal_bf16` 对逐字节相同的 Q/K/V 返回不同输出。原因：缺少 `threadgroup_barrier`——所有线程从 `reductions[0]` 读取最大值，然后复用 `reductions` 求和，中间没有屏障，因此快速的线程 0 可能在较慢线程读取之前用其部分和覆盖最大值。更长的序列（FL2VA/Ref2VA 增加视觉 token）和 GPU 负载使其更可能发生。`h3_vae_encoder_group_norm_silu_f32` 有相同的均值/方差风险；两者现在都有屏障，并且扫描每个 threadgroup 数组查找 "广播读取，然后无屏障写入" 未发现其他。

修复后：FL2VA 单次 10/10 相同（原为 10/10 不同）；两个哈希 T2V 批次各 20 个 seed：去噪 latent 20/20 和编码前 RGB 帧 20/20 相同。MP4 仍有 20 个 seed 中的 2 个在 57-58 dB PSNR 下不同——硬件 H.264 编码器（AVFoundation/VideoToolbox）不是位可复现的；给它的帧是相同的。因此项目视频可以精确重新生成，直到那个不可见的编码器差异。早先快速模式的跨进程小差异（61 dB，0.3.0 发布检查）符合相同的编码器解释。

修复后的生产条件检查（2026-10-04/05，app 通过其 API 并设置 `H3_DEBUG_HASHES=1`，int8 注意力缓存，20 步，复用 2，seed 7，每个在一个进程中运行五次）：C1 Ref2VA 使用一张 512×512 参考图，512×512，5 s（每次运行 421-456 s）和 C2 T2V 512×512，15 s（每次运行 1959-2094 s）。两者中，每个阶段的哈希在全部五次运行中都相同——文本嵌入、条件和视觉输出（C1）、噪声、去噪后的视频/音频 latent 以及交给编码器的 RGB 帧。（RGB 哈希现在还覆盖单块解码路径，当没有缓存解码器时 512×512 会走该路径；此前它只在流式路径中。）状态：已修复。在 app 的受支持条件下（512×512，Ref2VA 5 s 和 T2V 15 s，20 步，复用 2，int8 缓存），相同 seed 的五次生成逐位匹配，直到交给编码器的 RGB 帧。768×768 不是 app 分辨率，不在此检查范围内。

今后规则：可复现性以交给编码器的 RGB 帧为准（`H3_DEBUG_HASHES=1` 下的 `h3: hash rgb video`，按顺序对所有帧一个哈希，因此流式和单块解码可比；它在 2026-10-04 取代了每块的 `rgb chunk` 行；噪声、文本条件化和去噪 latent 哈希用于定位偏离），绝不以 MP4 自身的哈希为准，那只是参考值。在 Metal shader 中，每个 `threadgroup` 数组必须遵循 写 → 屏障 → 读 → 屏障 → 复用/写；对一个槽位的 "广播读取"（`x = shared[0]`）之后任何线程再次写入该数组，中间都需要屏障。GPU 竞态检测器很少能发现这一点，因此它是任何使用 threadgroup 内存的 kernel 的审查项。

回归检查（2026-10-04 添加，`65c8d90`）：

- `h3_determinism_tests`，`make test` 的一部分（约 4 s，无需权重）：因果 GQA 和 VAE 编码器 GroupNorm kernel，各在固定随机输入上运行 50 次；每个输出必须与第一次逐位相等。移除两个屏障后，它在 5 次调用中 5 次失败（GQA 50 次运行中 14-49 次不同，GroupNorm 在测试形状下 50 次中 10-49 次不同；3x64x64 的 GroupNorm 形状只有约 1/150 能捕获，因此使用 512 个 16x16 平面）。
- `h3_repro_check`（需要权重；约 4 分钟；`make h3_repro_check`）：Ref2VA 使用生成的 512x512 参考图，512x512，25 帧（交付 39），8 步，复用 2，按 app 设置的 int8 缓存，生成缓存关闭，一个进程中 3 次运行。通过 `on_frame` 交付的每一帧（编码器获得的相同缓冲区）单独哈希；运行失败、缺帧或帧数不足也判定失败。修复 shader：3/3 相同。移除屏障：5/5 运行不同，从文本编码器哈希开始。运行可以覆盖请求（`--run 'seed=8;cache=1'`），第 7 项用它做缓存开/关比较。

仍需完成：对每个新增或更改的 kernel 执行上面的 threadgroup 审查规则（kernel 测试只覆盖了被修复的两个 kernel）。

Ref2VA int8 缓存指纹警告（2026-10-05）。每次 Ref2VA 运行都会记录
`~/models/cache/dit_int8_v2_ref2va.cache` 的模型指纹不匹配——包括上面那次生产检查，
所以必须将其作为原因或混淆因素排除。指纹（`h3_weight_store_fingerprint`）哈希的是
每个分片的*路径*、大小和 mtime，而不是其内容。该缓存的 kind 为 Ref2VA，其存储的 id
`9893f6f715fe5803` 等于今天 Ref2VA 各分片（名称、大小、mtime 精确到秒都相同）在它们
先前位置 `~/Library/Application Support/h3c-analysis/MiniMax-H3/Ref2VA/transformer`
下的指纹；模型文件夹于 2026-09-26 被移动到 `~/models`（FL2VA 缓存于 2026-09-28 重建，
已经匹配）。内容检查：从应用所加载的模型执行 `build_attention_cache`，通过 FIFO
流式送入 `cmp` 与旧文件比较（没有空间再放一份 19.3 GB 的副本）：只有 8 个 id 字节
（偏移 28-35）不同，因此每个量化权重都相同，早先的 Ref2VA 结果使用的是正确的权重。
随后该缓存就地重建（载荷 SHA-256 前后均为 `8b3d8945...29a5b1`，id 现为
`20c5298b23bef972` = 当前指纹）；id 不是手工打补丁的。

此后的复查，`de4d6a5` 的干净构建（shader SHA-256
`3329182726ff...e234`，应用包的副本相同；H3MacPi
`26999aa176a9...8c86`；h3_repro_check `0e1bffd40a8c...998a`；ccv-mfa
`6a611be` 加上三处 `tools/ccv_eval` 补丁），使用
`H3_ATTENTION_CACHE_STRICT=1` 和 `H3_PROFILE=1`：没有指纹警告；
每次运行都从 int8 缓存读取 90.1 GiB（"attention int8 stream"）；
两个 kernel 的 `h3_determinism_tests` 50 次中 0 次不同；
`h3_repro_check` 3/3 一致；生成缓存关闭 / conditioning miss /
conditioning hit 3/3 一致。RGB 视频哈希 `fe287b88aebec03b`，与重建前相同。

已结案：这是基于路径的指纹的误报，不是权重不匹配；先前的可复现性检查仍然成立。
操作规程：日常使用保留该警告；回归和发布验证使用
`H3_ATTENTION_CACHE_STRICT=1` 运行，这样过期缓存会中止运行。

后续（较小，未排期）：移动或复制模型文件夹会使每个 int8 缓存的指纹失效，尽管权重
未变，而重建意味着每个缓存 19.3 GB。首先去掉绝对路径：通过模型 kind + 分片文件名
（相对）+ 大小 + mtime 来识别。每次加载都对约 65 GB 的分片做哈希并不现实。
*已完成（2026-10-05）：* `h3_weight_store_fingerprint()` 现在哈希每个分片的文件名
（不含目录）、大小和 mtime，并用 `"h3fp-v2"` 标记 `model_id` 的第 8-15 字节，
这样新 id 永远不会等于旧 id（旧 id 在第 8 字节之后为零）；模型 kind 仍保留在头部的
独立 `model_kind` 字段中，像以前一样检查。来自 `build_attention_cache` 的新缓存会
获得新 id。`attention_cache_validate()` 接受新 id 或旧的基于路径的 id
（`h3_weight_store_fingerprint_legacy()`，针对正在加载的目录计算），因此两个现有
缓存无需重建即可通过验证；头部格式和版本不变。STRICT 仍然拒绝其他任何情况。
检查：`tests/test_h3.c` 的 `test_weight_fingerprint`（临时目录中的两个假分片：
重命名父文件夹后 id 保持不变，而旧 id 改变；mtime、大小或分片名改变则 id 改变）；
两个真实缓存在 `H3_ATTENTION_CACHE_STRICT=1 H3_PROFILE=1 h3_repro_check --runs 2`
下（Ref2VA 和 `--ref none`）：无警告，90.1 GiB int8 流，各次运行一致；在临时
`HOME` 下对 T2V 缓存头做稀疏副本（不占磁盘）：STRICT 下翻转一个 id 字节会被拒绝
（非 STRICT 下仅警告），而用 Python 独立计算出的新 id 在 STRICT 下通过验证。
Python 重新实现还复现了 `dit_int8_v2.cache` 在磁盘上的旧 id `28118324f70bb4ae`。
随后使用来自 `7900c86` 的 `build_attention_cache` 就地重建了两个缓存
（所有者批准；未手工打补丁）。载荷 SHA-256（64 字节头部之后的字节）不变：
FL2VA `a4f4697ef75b...dee2d84`，Ref2VA `8b3d8945b30d...3129a5b1`。磁盘上的 id
字节，前 -> 后：FL2VA `28118324f70bb4ae` -> `ee60019d04e52c70` + 标记，Ref2VA
`72f9be238b29c520`（= 上面的 `20c5298b23bef972`，以 little-endian uint64 打印）->
`f96a035117b504d3` + 标记。用 `H3_ATTENTION_CACHE_STRICT=1
H3_PROFILE=1 h3_repro_check --runs 2` 复查：无警告，90.1 GiB int8 流，
各次运行一致，视频哈希与重建前相同（Ref2VA
`d55429d37cc8455b`，T2V `05e986d2cf5a8673`）。对别处缓存的旧 id 接受保持不变。
不保留 mtime 的副本（不带 `-p` 的普通 `cp`）会按设计改变 id。

未完成（来自本 issue 的评审）：将缓存路径和 MLP 流式传输作为生成参数传入，而不是
进程级 `setenv`；并将 ccv 的 attention 状态按 GPU 上下文保存，而不是单一的全局
`g_state`——两者目前安全仅仅因为生成是串行的。

早先的计划（留作记录）：(1) 已完成——当 `libccv.a` 变化时 Makefile 重新链接
`h3_generate_cli`；(2) 已完成——上面的重放；(3) 对 seed 7 已完成——在短片上以 20 步
直接对比——细节、前景网络、时间闪烁、图案稳定性、肢体形状、提示词遵循度，基于视频
评判，而非 PSNR；(4) 如果干净，15 s、20 步（现有的 A / ccv_dense 20 步视频在相同
模型、采样器和设置下是有效参考）。在应用采纳之前，还必须从 H3MacPiSpike/Swift 应用运行
direct：先前的 Swift 运行时/ccv 问题是另一个未解释的独立问题。
*全部完成（2026-10-04）：* direct 路径已作为应用的 opt-in 快速模式发布，并可从
Swift 应用运行（见"应用中的 opt-in 快速模式"和上面的实测表格）。

临时源文件，**未提交**（仅存在于某个会话暂存目录下——如需继续请根据此描述重写）：

- `flash_attn.metal` / `flash_test.m` —— v1，朴素标量 kernel。
- `flash_v2.metal` / `flash_test2.m` —— v2，基于 nax 的稠密 3-pass。
  `flash_v2.metal` 还为 QK^T 稀疏性增加了 `h3_block_means_bf16` /
  `h3_block_dot_means_bf16` / `h3_linear_bf16_nax_r128_masked` /
  `h3_softmax_rows_masked_bf16`，以及用于 PV 压缩尝试的 per-row_tile 和
  跨 row_tiles 批处理的 gather/transpose/matmul kernel 对。
- `flash_test3.m` —— v3，仅 QK^T 稀疏，正确批处理（1.19–1.26x 的数字）。
- `flash_test4.m` —— per-row_tile 的 PV 压缩，无效的 per-head-sync
  对比，已被取代。
- `flash_test5.m` —— 同样的 per-row_tile PV 压缩，正确批处理——
  有效的"PV 稀疏性损失惨重"测量，0.66x。
- `flash_test6.m` —— PV 压缩也跨 row_tiles 批处理——
  当前有效的"PV 稀疏性仍然损失，但没那么严重"测量，0.88x
  （稠密 48.6ms / 仅 QK 40.9ms（1.19x）/ QK+PV 55.4ms（0.88x），`kept_max`
  填充浪费 1.41x）。

### 备选选择器：Veda

一旦存在块稀疏 kernel，就可以接入。arXiv 2605.30325，代码
`veda-sparse/Miowtion`，HF
`Veda-Sparse/Minimax-H3-T2VA-Veda-8NFE-600Step-Preview`——token 被置换为
128-token 的 3D tile，一个 275M fp8 预测器按层/头选择前 10% 的 tile 对；
在 RTX 4090 上 5/10/14s 端到端为 1.57x/2.21x/2.76x。12 种固定几何，
仅 CUDA FA4（CuTe）kernel，无 Metal 路径。将 kernel 设计为接受块列表，
以便 Sol-Attn（免训练，任意模式）先行，Veda 以后可以加入；3D tile 置换值得
为 Sol-Attn 借用。

*2026-09-28 更新：* Miowtion 自己的 README 现在说 FL2VA 和 Ref2VA
检查点都受支持——上面"仅 T2VA"的说法在撰写时是准确的，但已过时。
仅 CUDA 的稀疏 kernel 仍然是这个 Mac 应用的阻碍，因此优先级不变
（低于 Sol-Attn）。

## 6. 自适应 DiT 复用调度

*2026-09-28 在将 MotionCache/TeaCache 与此代码库对照检查后，从"移植
MotionCache/TeaCache"重新表述——见上面第 5 项下的外部评审说明。*

`core_reuse` 现有的*固定*调度（`h3_dit.c` 的 `h3_dit_reuse_schedule`）
在 `core_reuse=4` 时，20 步中已经只评估 DiT 主体 6 次
（步骤 0,4,8,12,16,19——通过直接调用该函数确认），比 MotionCache 自己报告的
"20→14 次调用，约 1.43x"估计降幅更大——因此，在已完成的基础上移植
MotionCache 的具体缓存值没有意义。

仍可能有帮助的是：将*何时*重新评估变为自适应（帧间变化小 → 复用更久，
变化大 → 更早重算），而不是固定间隔，建立在 `core_reuse` 自己的
残差复用/速度外推机制之上，而不是导入 MotionCache 的缓存。
`H3_REUSE_STEPS` 环境变量已存在，用于自定义固定调度。未开始。中等工作量。

## 7. 启用应用自身已有的生成缓存

*新条目，2026-09-28 通过外部评审发现，用 `grep` 验证。*

`h3_cache_set_enabled`（`h3.h`/`h3.c`）在共享相同准备键（模型、分辨率等）的
`h3_generate` 调用之间复用 DiT/视频解码器/conditioning 状态——
`ctx->cache_enabled` 默认为 0，并且在
`native/H3MacPi/Sources/H3Engine/H3Engine.swift` 或应用其余部分中从未被设为 1，
因此这条已构建好的复用路径目前完全未被使用。

将免费加速交互式工作流（调整提示词/seed，在相同模型+分辨率上再次生成），
独立于 Sol-Attn 或这里的任何其他条目。需要大小感知的资格/驱逐策略，而不是
"始终开启"——24GB 的 Mac 不能把一切都常驻内存（与现有"resident"计算模式相同的
限制）。未开始。小到中等工作量——复用机制本身已经存在并可用；工作是决定驱逐策略。

**状态：2026-10-04 部分采纳——仅 conditioning。** `h3_cache_set_
targets(ctx, H3_CACHE_*)` 现在分别启用三个保留部分
（`h3_cache_set_enabled(ctx, 1)` = 全部三个，和以前一样）；H3MacPi 的引擎
仅开启 `H3_CACHE_CONDITIONING`。每个部分保留一个条目，当下一个请求的键不同时
丢弃。

用 `h3_repro_check` 测量（M5，24 GB，int8 缓存，reuse 2，seed 7，
单进程；"held"是两次生成之间的进程占用，"peak"是一次生成期间采样的占用）：

| 请求 | 缓存 | 首次运行 | 仅改 seed 重跑 | held | peak |
|---|---|---|---|---|---|
| Ref2VA 512, 25 fr, 8 st | 关闭 | 78-80 s | 78-80 s | ~0.5 GiB | 6.0-7.4 GiB |
| | conditioning | 78 s | 63.5 s | +2.9 MB | 6.6 GiB |
| | + decoder | 78 s | 60.8 s | ~3.2 GiB | 4.6 GiB |
| | + DiT（全部） | 78-81 s | 52-54 s | ~4.7 GiB | 5.0 GiB；其他部分保持时 miss 为 8.0-9.1 GiB |
| T2V 512, 25 fr, 8 st | conditioning | 66 s | 58 s | +92 KB | 6.6 GiB（关闭：6.1） |
| Ref2VA 512, 5 s, 20 st | 关闭 | 400 s | 400-402 s | - | 6.0-6.5 GiB |
| | conditioning | 400 s | 388 s | +2.9 MB | 6.6 GiB |
| | 全部 | 400 s（peak 8.9） | 376 s | ~5.8 GiB | 6.3 GiB；提示词变化时为 8.6 GiB |
| T2V 512, 5 s, 20 st | 全部 | 372 s（peak 9.1，关闭 6.2） | 353 s | ~5.7 GiB | 6.2 GiB |

命中时各部分节省的量：conditioning 跳过 tokenizer、参考
VAE 编码器、Qwen vision 和文本编码器（Ref2VA 约 14.5 s，T2V 约 8 s）；
DiT 跳过 AdaLN 预计算和核心加载（约 8.5 s）；解码器
跳过其加载（约 3 s）。提示词变化会使 conditioning 和 DiT
miss（DiT 键包含提示词），因此只有解码器命中（约 3-4 s）。
相同运行之间占用峰值波动约 ±0.7 GiB；上面 DiT 和解码器的
held/peak 增量大于此。

正确性（交给编码器的 RGB 上每次比较都逐位相同）：关闭 vs 开启（开启将解码
从整体式切换为流式）；seed 7 -> 8 -> 7，每个部分都命中；提示词 A -> B -> A；
以及在快速模式开启、denoise reuse 1、steps 6、45 层、T2V、256x256 之后，
缓存结果等于一次全新的关闭缓存运行，并且回到第一个请求时复现了它。
快速模式和 denoise reuse 不在 DiT 键中，但它们每次运行都应用于复用的 DiT，
所以这是正确的。

未采纳：DiT 和解码器。它们在 400 s 的生成中增加约 13 s，但在两次生成之间
保持约 5.8 GiB，并将首次/提示词变化的峰值提高约 2.5-2.9 GiB，在这台 24 GB 的
Mac 上，这就是更长的片段能否干净运行与发生交换的区别。在以任何形式启用 DiT
之前，其键还必须覆盖 int8 attention-cache 文件和
`H3_INT8_STREAM_MLP`（在准备时从环境读取，因此应用的
attentionCache <-> resident 切换今天会复用陈旧的 DiT），
以及 LoRA 文件内容（现在键中只有路径和强度）。未测量：开启缓存的
15 s 片段，以及参考视频/音频输入。

在打包应用中（T2V，512x512，1 s，8 步，一个包含 seed
7 和 8 的 2 项批处理进入项目）：第 1 项记录 conditioning miss，耗时 66.5 s，
第 2 项命中，57.8 s——与上面的 CLI 测量相同。批处理
（seed 从固定 seed 递增）和仅改 seed 的重跑可免费获得此收益。

**Token refiner 输出和 AdaLN 调度，用于批处理（2026-10-05）。** 另外两个
只保留与 seed 无关的准备内容、而非 DiT 的目标：
`H3_CACHE_REFINED_TEXT`（token refiner 的 BF16 输出加上其输入嵌入的副本：
Ref2VA 测试提示词为 5.5 MiB，T2V 为 0.2 MiB；键：
模型、精确输入嵌入、行数、每个 LoRA 的路径/强度/文件
大小+mtime——LoRA 舍入按块播种，而非按生成
seed）和 `H3_CACHE_ADALN`（未剪枝的 AdaLN 调度，宿主 BF16：6 / 8 / 20 步时为
111 / 148 / 370 MiB；键：模型、精确 sigma 调度、存在哪些
condition——不是提示词、seed 或 LoRA，因为 `adaln_proj`
没有 LoRA 补丁）。两者都上传到每个新 DiT 自己的 GPU
上下文；层剪枝在上传的副本上运行。噪声、condition
增强和所有步骤状态仍然每次运行生成。H3MacPi 始终保留
refiner 输出（连同 conditioning），AdaLN 调度仅
从批处理的第一项到最后一项保留。

正确性（`h3_repro_check`，现在还通过 `h3: hash audio waveform` 比较解码后的音频 PCM，
`H3_ATTENTION_CACHE_STRICT=1`）：缓存关闭 vs
开启，seed 7 -> 8 -> 7，以及在提示词变化后（refiner 重算，AdaLN
复用）、步数变化（AdaLN 重算，refiner 复用）、45 层
（剪枝复用的调度）、T2V 再返回之后——每个缓存结果在 RGB 和音频上都等于
一次全新的关闭缓存运行。

时间：两个阶段每项花费 0.7 s（refine text）+ 7.8-8.4 s（预计算
AdaLN，读取约 25 GB 的 `adaln_proj` 权重）；命中时两者都降到约 0.1 s。
短 Ref2VA（512，25 帧，8 步）：批处理项仅用 conditioning
为 63.5 s -> 55.7-56.6 s。Ref2VA 512，5 s，20 步，单进程：
仅 conditioning 项 391.8 s vs 全部命中 390.7 s——准备阶段节省的 8.5 s
被 denoise 循环在会话中向上漂移所掩盖
（341 -> 343 -> 346 -> 351 -> 348 s，最后一次关闭缓存），所以在这个
长度上增益约 2%，在运行间噪声范围内。在应用中（相同
请求，`count` 3）：每项 404.2 / 384.2 / 385.5 s。

---

## 8. 自定义尺寸——在 0.4.1 中完成（未采纳 X2 VAE）

在 v0.4.1 中发布：每种形状在 Small/Medium/Large 下的预设，每个可选在宿主上
放大 2 倍，以及高级设置中的自定义成品尺寸，附带时间估计。X2 VAE 经过评估后
放弃。以下是测量结果和两者背后的决定。

### 已发布内容

| 形状 | Small | Medium | Large |
|---|---|---|---|
| 方形 | 256 | 512 | 768 |
| 横向 | 448x256 | 672x384 | 960x544 |
| 纵向 | 256x448 | 384x672 | 544x960 |

- 任何预设的 **2x 放大**（最高 1536x1536 和 1920x1088/1088x1920）
  按解码块使用 `h3_resize_rgb24_high_quality`（Accelerate `vImageScale_ARGB8888`，
  高质量重采样，Lanczos 级）。5 s 片段约花费
  ~0.1 s；1 s、20 步在 1920x1088 下耗时 204.8 s，而
  960x544 不用它时为 206.6 s。无需许可证或署名
  （系统框架）。
- **引擎限制**：768*1344 像素上限现在适用于
  DiT 运行的画布（设置时的渲染画布）；放大后的输出可能达到
  其 4 倍。超过 H.264 level 4.1 的 8192 宏块（1536x1536）的输出会让
  编码器自行选择 level（此处为 5.0）。
- **自定义尺寸**：宽度/高度是*成品*尺寸（32 的倍数，
  使用 2x 放大时为 64，此时以一半生成）。生成的画布
  必须保持在 600,000 像素以内且每边 256-1344；超过时，
  高级设置显示错误并阻止生成。
- **估计**：高级设置显示由进度估计器根据这台 Mac 的过往运行
  （TimingCalibration）预测的整次生成，
  超过一小时会标记。
- **小尺寸保留已发布的 RoPE**：`h3.c` 仅在 256x256 应用的
  半尺度空间 RoPE，在 448x256 和 256x448 上做了尝试
  （临时 `H3_EXP_ROPE_SCALE`，未提交；T2V，39 帧，20 步，
  seed 7；猫、夜市、雪山；2026-10-07，
  `~/Movies/H3MacPi-grid/2026-10-07-small/`）。两种设置都没有破坏
  一帧，但 0.5 让每个场景的构图更广——主体更小、远景细节更多，
  市场上的女人在边缘从背后看到，而不是朝镜头走来——这对小画布更不利。
  每个视频比较了两帧；这是构图差异，不是可测量的质量
  优劣，因此保持默认。
- **帧网格**：视频 VAE 将 17 帧打包为 5 个 latent 帧，因此
  长度向上吸附到 5 + 17k 帧（`h3_align_frame_count`）。应用的
  "1 s"（24 帧）实际运行 39 帧 = 1.63 s，"5 s" 124 帧 = 5.17 s；
  下面的 "1 s" 行就是这 39 帧。

### X2 VAE——已评估，未采纳

社区 MiniMax-H3-X2-Detail-VAE（MiniMax H3 Community License）：一个
微调的解码器，其 `proj_out` 每像素输出 12 个打包通道
（PixelShuffle x2），而不是已发布的 3072x2048 `proj_out`；只有
`decoder.norm_out` 和 `proj_out` 不同，36 个 transformer 块
相同。一个可工作的原型（打包通道 = c*4 + 2i + j，按
颜色通道统计，缩放瓦片/拼接）将 960x544 解码到 1920x1088，
额外解码时间约 5%（5 s 片段约 4.6 s，而 vImage 约 0.1 s）。
它测得的高频能量约为 Lanczos 放大的 5 倍，但也有
更强的 32-px 网格（其作者记录了这一点；他们还报告
真实细节恢复失败），并且在 20 步的三个场景上并排对比，
用户没有看到与 Lanczos 的可见差异。放弃：对
许可证条款、权重下载（5.2 GB）和解码器修改没有收益。

### 测量

960x544（32 的倍数，522k 像素，在 768x1344 限制内；每个 latent 帧
510 个 DiT token，而 512x512 为 256），M5 24 GB，`h3_repro_check`
（T2V，int8 缓存，seed 7）：

| 运行 | 每个评估步 | 视频 VAE | 峰值占用 | 总计 |
|---|---|---|---|---|
| 512x512, 1 s, 2 步, reuse 1 | 6.7 s | 13.3 s | 6.2 GiB | 44.6 s |
| 960x544, 1 s, 2 步, reuse 1 | 14.9 s | 26.4 s | 7.2 GiB | 73.9 s |
| 512x512, 5 s, 2 步, reuse 1 | 27.2 s | 38.4 s | 6.5 GiB | 110.7 s |
| 960x544, 5 s, 2 步, reuse 1 | 79.9 s | 84.1 s | 7.1 GiB | 262.1 s |
| 960x544, 5 s, 20 步, reuse 2 | (denoise 822 s) | 83 s | 6.3 GiB | 15:23 |
| 960x544, 10 s, 20 步, reuse 2 | (denoise 2664 s) | 163 s | 7.0 GiB | 47:26 |
| 960x544, 15 s, 20 步, reuse 2 | (denoise 5822 s) | 241 s | 9.7 GiB | 1:41:23 |

所有这些运行中 Swap 保持在 1100 MiB（最低空闲内存 32%），因此
960x544 可支持到 15 s；denoise 在 2x / 3x 长度下增长 3.2x / 7.1x，
解码约线性。早先"768x768 15 s 大量交换"的数字（Stage 7）来自 ccv 评估中的
较旧构建，夸大了这里的风险。三个视频的中间帧看起来都
正常（每个检查一帧；`~/Movies/H3MacPi-grid/2026-10-05-960x544/`）。
`h3_repro_check` 为这些运行增加了 `width`/`height` 键和 `H3_REPRO_KEEP_DIR`
（保留每次运行的视频）。

768x768 vs 960x544，在应用的标准设置下（T2V，1 s = 请求 25 帧 / 输出 39 帧，
20 步，reuse 2，50 层，int8 缓存，
`H3_ATTENTION_CACHE_STRICT=1`，seed 7，单进程，2026-10-06）：

| 尺寸 | 每个 latent 帧的 token | denoise | 视频 VAE | 总计 | 峰值占用 |
|---|---|---|---|---|---|
| 512x512 | 256 | 76.6 s | 13.5 s | 107.4 s | 6.78 GiB |
| 960x544 | 510 | 162.9 s | 26.4 s | 206.6 s | 7.16 GiB |
| 768x768 | 576 | 188.2 s | 28.7 s | 234.3 s | 6.80 GiB |

768x768 的 token 比 960x544 多 13%，denoise 耗时是 1.16 倍
（总计 1.13 倍）——大致是 token 比例，远低于 attention 的
二次方 1.27x。512x512 到 768x768 是 2.25 倍的 token，denoise 为 2.46 倍。
在这些尺寸下，时间接近 token 的线性，因此
自定义尺寸估计可以按 token 缩放；峰值内存几乎不变。

## 较低优先级，已记录但未计划

MATLOWAI 的融合模型将 Ref2VA 近似为 FL2VA + rank-1024 SVD 增量，使
一个约 21 GB 的模型/缓存服务两种模式（磁盘收益，不是速度）。
FastVideo-FastH3-8-Step-V2 是一个完整的 diffusers 布局检查点（扁平，不是
FL2VA/Ref2VA 子目录）——在 Model Manager 能注册它之前需要加载器检查。

## 方法说明

每种近似技术都需要先做固定 seed 的质量比较：
H3MacPiSpike CLI 的 `H3SPIKE_DUMP=<path>` 会写出原始 RGB24 帧，用于 PSNR
检查。
