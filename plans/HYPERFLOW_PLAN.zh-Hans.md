# HyperFlow H3 Flash（13.7B、4/6/8 步）支持 — 计划

[English](HYPERFLOW_PLAN.md) | 简体中文 | [繁體中文](HYPERFLOW_PLAN.zh-HK.md)

2026-11-08 编写（基准提交 main ba59ec7）。本计划让 H3MacPi 的 C/Metal 引擎能够生成 HyperFlow H3 Flash（Video Rebirth 出品的 MiniMax-H3 派生 Transformer）的 **GGUF 版**。不使用 Python。

- 模型：https://huggingface.co/VideoRebirthAI/hyperflow-h3-flash （`fl2va_gguf/`、`ref2va_gguf/`）
- 代码：https://github.com/Video-Rebirth/hyperflow-h3-flash （Apache-2.0。`integrations/stable-diffusion.cpp/hyperflow-two-time.patch` 为 MIT，ComfyUI 节点 `Video-Rebirth/ComfyUI-HyperFlow-Flash` 为 GPL-3.0）
- 权重许可：MiniMax H3 Community License Agreement 的派生物（地域限制、“MiniMax H3”标识、明示 AI 生成，均与原模型相同）

## 1. 目的与预期

- HyperFlow 将 MiniMax-H3 的 Transformer 压缩到 13.7B（fl2va）/ 13.9B（ref2va），无需 CFG，以 4/6/8 步输出视频＋音频。文本编码器与视频、音频 VAE 使用与原 H3 相同的文件。
- H3MacPi 已有 Turbo（4 步 LoRA）和 DMAD。**在 M5 上速度优势较小**：注意力计算仍是隐藏维度 5376、56 头，在 1344×768 下注意力占计算的大部分。按每步为原 H3 的 8~9 成估算，6 步比 Turbo 的 4 步慢，4 步只快 1~2 成。
- 预期有两个优点。
  1. **M1~M4 的 SSD 流式加载**：每步读取量约为一半（Transformer Q4_K_M 9.05 GB 对约 17 GB）。
  2. **少步数下的质量**（蒸馏模型对 Turbo LoRA。测过之前未知）。
- M5 的常驻内存预计约 15 GiB，相对现在的 int8 常驻（约 18 GiB）差别不大。
- 是否采用由第 5 阶段的实测决定。若质量不能与 Turbo/DMAD/标准 20 步相当，则停留在“试验性”或不采用，结果留在本文档的附录中。

## 2. 已确认的事实

### 2.1 HyperFlow 的 GGUF（实物头部，2026-11-08，Q4_K_M）

fl2va `minimax_h3_fl2va_hyperflow_flash_14b-Q4_K_M.gguf`（9.05 GB，647 个张量），ref2va 同为 `ref2va`（9.22 GB，683 个张量）。两者均为 GGUF v3，**元数据为 0 条**（无 `general.architecture`，alignment 默认 32）。

- **张量名采用 ComfyUI 的 MiniMax-H3 布局**（`blocks.N.attn.*`、`blocks.N.mlp.*`，无前缀）。dense 块使用融合的 `attn.qkv_proj.weight` [21504, 5376]、`attn.out_proj.weight`、`mlp.fc1.weight` [28672, 5376]、`mlp.fc2.weight`（Q4_K 或 Q6_K）。
- **被删除的块已压实并重新编号。** fl2va 为 `blocks.0`~`blocks.46` 共 47 个（按 config 去掉 6、21、22 后的顺序），ref2va 为 `blocks.0`~`blocks.48` 共 49 个。缺号只在末尾（47~49 / 49），中间没有空洞。
- **低秩层**：`blocks.N.attn.{q,k,v}_proj.{down,up}.weight`、`attn.out_proj.{down,up}.weight`、`mlp.fc{1,2}.{down,up}.weight`。`down` 为 [rank, in]，`up` 为 [out, rank]，无 bias，`y = up(down(x))`。**秩被补齐到 256 的倍数，全部按 Q4_K/Q6_K 量化**（与 K 量化的 256 块对齐）。Q、K、V 各自独立，秩也各自独立（例：fl2va block 1 为 q 768 / k 768 / v 1024 / out 1792 / fc1 1792 / fc2 2560，最小 256，最大 3328）。
  - fl2va 的低秩块（GGUF 编号）：1、2（fc2 为 dense）、4、6~17、19、20，以及 46 的 fc2。其余 29 块为 dense。
  - ref2va：大致为 1、4~8、10~18、20~23 为低秩（在头部前 32 MB 可确认的范围。实现时列出全部）。
- **时间条件**：`time_embedder.proj_in` [5376, 256] + bias、`proj_out` [**16**, 5376] + bias、`endpoint_time_embedder.*` 同形，全部 F32。`blocks.N.adaln_proj.linear.weight` 为 **[96768, 16]** BF16 + bias [96768]，`final_layer.adaln_proj.linear.weight` 为 [10752, 16]。没有曲线表 `adaln_t_table`。`hyperflow_gate` F32[1] = **0.25**。
- `hyperflow_sigmas` F32[7] = 1, 0.982655942, 0.914642572, 0.674755692, 0.385223746, 0.159055322, 0（6 步的视频侧，应用 shift 12 后）。
- 其余与原 H3 相同：`video_patch_proj`、`audio_patch_proj`、`condition_proj`、`token_refiner.blocks.{0,1}`（融合 QKV、Q4_K/Q6_K）、`final_layer.{video_out,audio_out,norm}`、`rope.inv_freq`。

### 2.2 HyperFlow 的算法（阅读公开代码 transformer.py / schedule.py / sd.cpp 补丁 / ComfyUI 节点）

- 2 时刻条件：每个 token 有 (t, r)。`temb = E_t(t) + gate × (E_r(r) − E_t(t))`（gate 0.25）。t = 1 − σ_i，r = 1 − σ_{i+1}（该步的到达时刻）。最后一步 r = 1。条件 token（关键帧、参考图像/视频/音频）为 r = t。文本行使用视频的 (t, r)。
- 视频与音频在同一基准网格上使用不同 shift（视频 12、音频 3）：`σ' = shift·s / (1 + (shift−1)·s)`。基准网格为 4：(1, .681872, .205019, .036496, 0)，6：(1, .825217, .471725, .147401, .049626, .015517, 0)，8：(1, .931506, .839236, .703462, .5, .296538, .160764, .068494, 0)。其他步数拒绝。CFG = 1，Euler。第一步视频和音频都是 t = 0，但 r 不同。
- AdaLN 投影前是否插 SiLU，从公开代码无法确定（直接调用基本模型的 `adaln_proj`）。**由第 0 阶段的参考转储确定。**
- INT8 convrot 版（safetensors，带 Hadamard 旋转的 W8A8）不在 GGUF 中。不在范围内。

### 2.3 H3MacPi 侧（main ba59ec7）

- 采样器：无 CFG、Euler（`h3_host.c:706`，GPU `h3_euler_bf16`），视频与音频在同一步使用不同的 Δσ。与 HyperFlow 的更新规则相同，**采样器主体无需修改**。
- 调度：`h3_serving_schedule_build_shifted(evaluations, audio_shift)`（`h3_host.c:184`）对等间隔基准网格乘 shift 12/3。`params->video_sigmas` 只覆盖视频（`h3.c:2967`）。
- AdaLN：`prepare_rows`（`h3_dit_schedule.c:81`）只按 t 分配行，视频与音频的 t 相等时共用 1 行。`time_embeddings`（`:173`）为 proj_in → SiLU → proj_out → SiLU，输出宽度固定为 `H3_DIT_TIME_DIM` 2688。曲线形式的 `curve_projection`（`:397`）以 F32 计算任意系数 [rows, rank] × [out, rank]ᵀ + b。**可直接用于 HyperFlow 的 rank 16 投影。**
- 块：`h3_dit_block`（`h3_dit.c:38`）包含融合 QKV [INNER×3, HIDDEN]（每个头 [q;k;v]）、out、fc1、fc2 及 int8 版。`run_block`（`:3090`）。int8 QKV 路径将 query/key/value 输出到单独缓冲区。token 精炼器 `run_refiner_block`（`:1301`）是非融合的直白序列，可作为低秩版的雏形。
- 加载：常驻 `load_block`（`:673`）、SSD 流式加载 `prepare_stream_layer`（`:829`，固定 4 个矩阵，2 组槽位，staging 为第一个块的大小）、注意力缓存（固定 50 条记录）。`h3_gpu_tensor_read_file_mode`（`h3_gpu.m:870`）要求元素数完全一致。权重存储的 `qkv_split` 判定（`h3_weights.c:140`）由“GGUF 中有 `video_patch_proj.weight`”触发，因此 HyperFlow 的融合 QKV 也按同样方式处理。
- 跳过块：`block_active[50]`、`configure_active_blocks`（`:1719`）、`configure_gate_ranked_blocks`（`:1743`，对象为 2~48，调度中的块缺失时提前返回）。调度、注意力缓存、LoRA 表都以全部 50 块为前提。
- 矩阵乘：`h3_gpu_linear_bf16` 使用 MPSGraph（rows≥32, in≥256, out≥256）、16×16 标量内核（任意形状）、M5 tensor-op 内核（in%32, out%64。默认仅 qkv/attn 形状，通过 `h3_gpu_set_nax_linear_generic` 泛化）。int8 线性要求 in/out 为 128 的倍数。**由于秩是 256 的倍数，满足所有路径的条件。**
- LoRA 是给 dense 权重加差分的方式（`h3_lora.c:811`）。不能用于低秩层。Turbo/DMAD/用户的 LoRA 不能用于 HyperFlow。
- 应用：模型是文件夹（`FL2VA/transformer/model.gguf`，可选 `Ref2VA/`）。`h3_gguf_inspect`（`h3_gguf.c:438`）以 `video_patch_proj.weight` 判定 DiT，`dense_adaln` 以 `blocks.0.adaln_proj.linear.weight` 的 shape[1]==2688 判定。Ref2VA 以文件名中的 `ref2v` 判定。`h3_params` 没有模型标识、CFG 项。`SpeedMode {quality, fast, fastest}`、`ComputeMode {attentionCache, resident, ssdStreaming}`。记录 `ProjectDraft` 没有模型标识。常驻内存的估算为常数（`h3.c:2061`）。
- 参考环境：CUDA 机器（RTX PRO 4000，用于 LTX 评估）无法通过 SSH 访问，由用户带入脚本执行，结果经 NAS 返回。

## 3. 设计

### 3.1 方针
- **将 HyperFlow 作为“模型的性质”处理，而不是速度预设。** 在权重存储的检测中置 `hyperflow`，只有此时才启用 (a) 2 时刻 AdaLN、(b) 固定网格调度、(c) 低秩支持与 47/49 块加载器、(d) 拒绝不支持的功能。通常 H3 的路径保持逐位一致（由现有测试锁定）。
- 使用现有部件：采样器、`curve_projection`、`block_active`、`run_refiner_block` 式的非融合序列、`h3_gpu_linear_bf16`、`h3_gguf_inspect`、`LoRAProvenance` 的出处显示类型。
- 顺序为 **常驻（M5）→ SSD 流式加载（M1~M4）**。注意力缓存、LoRA、重新加噪、denoise/core reuse、token reduction、层数削减在 HyperFlow 中无效（带理由报错）。

### 3.2 检测与参数（h3_weights.c / h3_gguf.c / h3.c / h3.h / h3_dit.c）
- `h3_hyperflow_info`（新）：`two_time`（存在 `endpoint_time_embedder.proj_in.weight`）、`gate`（`hyperflow_gate`）、`time_dim`（`time_embedder.proj_out.weight` 的 shape[0]）、`block_count`（连续存在的 `blocks.N.norm1.weight` 数量：47 / 49）、每块的 dense/低秩及各秩（`down` 的 shape[0]）、`model_sigmas`。在 `h3_gguf_inspect` 中也加上 `hyperflow`、`time_dim`、`block_count`，供应用的导入判定使用。
- 混合形式（仅 q 为低秩等）、同时存在融合 `qkv_proj` 与分离 `q_proj` 的形式、秩不是 256 的倍数的形式，均以明确错误拒绝（实物中不存在）。
- 不给 `h3_params` 加新项。HyperFlow 时，在验证中拒绝 `steps ∉ {4, 6, 8}`、`loras`、`sampler=RENOISE`、`denoise_reuse>1`、`core_reuse>1`、`token_reduction`、`dit_layers` 的修改、`video_sigmas`，并在 `h3_model_info` 中输出模型种类（`hyperflow`、`hyperflow_steps`）。允许 `forced_audio_clean`（口型同步、续写生成），音频行为 t = r = 1。
- 在 `h3_dit_prep` 与 prepared-DiT 的键中包含 `hyperflow`。

### 3.3 调度（h3_host.c / h3.c）
- `h3_hyperflow_schedule(steps, h3_sigma_schedule *out)`（新）：在基准网格常数表上应用视频 shift 12、音频 shift 3。在 `h3.c:2961` 处，HyperFlow 时使用它。GGUF 的 `hyperflow_sigmas` 在 6 步时进行核对，偏差达到 1e-5 以上则警告。
- 测试：将 3 个网格 shift 后的值与官方 README 的 `--sigmas` 值按 1e-6 核对（6：1, .982655942, .914642572, .674755692, .385223746, .159055322, 0。已确认与实物的 `hyperflow_sigmas` 一致）。

### 3.4 2 时刻 AdaLN（h3_dit_schedule.c/.h）
- `h3_dit_schedule_precompute_two_time(weights, gpu, sigmas, visual_condition, audio_condition, gate, block_count, …)`（新）。
  - 将行的同一性改为 **(t, r)**。视频 i：(1−σv_i, 1−σv_{i+1})，音频 i：(1−σa_i, 1−σa_{i+1})，视觉条件行 (0.999, 0.999)，音频条件行 (1, 1)。将 `prepare_rows` 泛化为 (t, r) 对应，并保持通常路径（r = t）与现在相同的行分配（`test_real_dit_schedule` 的 40 行配置）。条件行的别名化仅在 (t, r) 一致时进行。
  - 将 `time_embeddings` 泛化为接受前缀与输出宽度参数，以 F32 计算 E_t(t)、E_r(r) → 混合 → （SiLU：由第 0 阶段确定）→ 通过 `curve_projection` 乘以 [96768, 16] 与 bias（F32 计算，BF16 存储）。最终层同样。
  - 块数为 `block_count`。`h3_dit_schedule_gate_score`、`configure_gate_ranked_blocks`、`h3_dit_schedule_prune` 以 `block_count` 为上限。
- 行映射、最终层映射、消费侧（`run_block`）不变。

### 3.5 块的加载与执行（h3_dit.c / h3_gpu.m / h3_shaders.metal）
- 为 `h3_dit_block` 增加低秩用可选字段：`qkv_down`（将 q/k/v 的 `down` 纵向堆叠的 [rq+rk+rv, HIDDEN]）、`q_up/k_up/v_up` [INNER, r]、`out_down/out_up`、`fc1_down/fc1_up`、`fc2_down/fc2_up`、各秩。为 NULL 时使用 dense（当前路径）。
- 块数 47/49：在 `configure_active_blocks` 之前反映 `block_count`，之后所有路径（加载、流式、预取、排序）都以 `block_count` 为上限。`H3_DIT_BLOCKS` 50 仍为数组上限。
- `run_block` 的低秩分支（以 `run_refiner_block` 的序列为范本）：
  1. `linear_bf16(lr_tmp, mod_attention, qkv_down, rows, HIDDEN, rq+rk+rv)`
  2. `linear_bf16(query, lr_tmp 的 q 部分, q_up)`，k、v 同样（与其取列范围，不如将 `down` 分 3 次输出到 `lr_tmp_q/k/v` 更简单）
  3. **新内核** `h3_gpu_qk_norm_rope_split_bf16(query, key, q_norm, k_norm, rope_cos, rope_sin, rows, HEADS, HEAD_DIM, ROPE_HALF)`（将现有 `grouped_qkv_rope` 的同一公式应用到分离缓冲区，以与 int8 路径相同的形式传给 SDPA）
  4. 现有 SDPA（query/key/value 版）→ out：`linear_bf16(lr_tmp, attention, out_down)` → `linear_bf16(attention_output, lr_tmp, out_up)`
  5. gate/norm2/AdaLN 沿用现有 → fc1：down → up 写入 `fc1` 缓冲区 [seq, FFN×2] → `swiglu_bf16` → fc2：down → up。HyperFlow 中始终分配非融合 MLP 用的 `fc1` 缓冲区。
  - 工作缓冲区 `lr_tmp`：seq × 最大秩（BF16）。
  - 矩阵乘使用 `h3_gpu_linear_bf16`（秩 ≥ 256，因此至少走 MPSGraph）。第 2 阶段测量后决定是否对低秩形状启用 tensor-op 泛化路径。
- dense 块与现在相同（M5 上为 int8 量化、融合 MLP，流式时为 BF16）。
- 在 HyperFlow 中不创建、不使用注意力缓存。拒绝 LoRA。

### 3.6 SSD 流式加载（h3_dit.c，第 3 阶段）
- 将 `h3_dit_stream_layer` 的 sources 改为可变长（最大 12），每个 source 带有 field 种类与秩。
- 槽位除 dense 4 个外，还持有为低秩**按模型内最大秩分配**的 down/up 张量。加载从元素数“完全一致”放宽为“前 n 个元素”（给 `h3_gpu_tensor_stream_file_*` 增加长度参数。dense 路径仍要求一致）。staging 按各 field 的模型内最大字节数分配（Q4_K/Q6_K 混用，按第一个块的大小不够）。
- `expand_streamed` 使用现有的 `h3_gpu_dequantize`。预取、槽位交替沿用现有流程。

### 3.7 应用（Swift，第 4 阶段）
- 导入：在 `HFRepoProbe` 的已知仓库中加入 `VideoRebirthAI/hyperflow-h3-flash`（`fl2va_gguf/`、`ref2va_gguf/`）。以 `h3_gguf_inspect` 的 `hyperflow` 判定，在 `ModelImportManifest` 中记录 `family: "hyperflow"`、`steps: [4, 6, 8]`、`defaultSteps: 6`。Ref2VA 判定用现有的 `ref2v` 名称规则即可。从基本模型（`ImportBase`）复制 tokenizer/VAE/config 与现在相同。
- 生成 UI：模型为 HyperFlow 时，步数为 4/6/8 三选一（默认 6），禁用速度预设、LoRA、重新加噪、denoise reuse、层数并显示理由。API 只有 `steps`。
- 记录：在 `ProjectDraft`/`ResolvedResult`/XMP 中增加可选项目 `modelFamily`（"hyperflow"）。未指定时与以往相同。也包含在进度的校准键中。
- 显示：在 Model Manager 的详情中显示“HyperFlow H3 Flash（13.7B、4/6/8 步）”及出处、许可。在 `ModelLicenseNotice` 中加 1 行。
- 内存估算：从块构成（dense/低秩、秩）计算 `dit_resident_bytes`（系数在第 2 阶段实测后设定）。
- API：在 `GET /api/models/detail` 中返回 family 与允许的步数，在 `POST /api/generate` 的 `steps` 验证中反映 family。
- 文档：GGUF.ja/.md（新章节“HyperFlow H3 Flash”）、README、TECHNICAL、API、THIRD_PARTY_NOTICES（模型出处）、站点 gguf.html/guide.html（日英，锚点相同）。

## 4. 阶段与完成条件（分支各自从 main 拉出，ff-merge，删除）

| # | 分支 | 工作 | 完成条件 |
|---|---|---|---|
| 0 | （仅调查） | 确保磁盘空间（将不需要的文件移到 Google Drive 等。移动、删除由用户选择后执行）。获取 GGUF（fl2va，必要时 ref2va）。制作**参考转储套件**：在 CUDA 机器上以“工具”方式运行 ComfyUI + ComfyUI-GGUF + HyperFlow 节点，使用相同 GGUF、相同输入，将小配置（256×256 级、5 帧、6 步）第 0 步的各块输出与最终速度、所有步的潜在、temb（SiLU 前后）以 F32 保存的脚本与 README。由用户在 CUDA 机器上执行并经 NAS 返回。清单（提交、GGUF SHA-256、输入、容差） | 确定 SiLU 的有无，fixture 齐备 |
| 1 | `hyperflow-schedule` | 3.2 的检测、3.3 的网格、3.4 的 2 时刻 AdaLN、参数验证、`h3_gguf_inspect` 扩展。`tests/test_hyperflow.c`（无权重：网格、(t, r) 行分配与去重、混合式、通常路径行配置不变）。有 fixture 时比较 temb 与 AdaLN 行 | `make test` 通过，`test_real_dit_schedule` 行配置不变，fixture 的 temb/AdaLN 行在 BF16 舍入以内一致 |
| 2 | `hyperflow-blocks` | 3.5 的加载器与低秩执行、新内核、47/49 块、用 `h3_generate_cli` 生成。与 fixture 的块输出、最终速度比较（以现有 MLX 一致性阈值 rel 2.5% 起）。在 M5 上测 512×512、3 秒与 672×384、5 秒的时间、峰值内存（int8 常驻） | fixture 一致、通常 H3 生成输出在改动前后逐位一致、HyperFlow 的 6 步生成在 M5 上跑完 |
| 3 | `hyperflow-streaming` | 3.6。在 M5 上强制非 TensorOps（2026-11-02 的方法）测 M1~M4 相当的动作与内存 | 流式与常驻输出相同（逐位一致或 BF16 舍入以内），每步读取量约一半 |
| 4 | `hyperflow-app` | 3.7（导入、UI、记录、API、文档、日英）。`check_localizations.sh` | 从向导导入 fl2va GGUF，以 6 步生成，记录中保留 family。ref2va 同样流程 |
| 5 | （仅测量） | 相同提示词、seed 下 HyperFlow 4/6/8 对 Turbo 4、DMAD、标准 20：时间、峰值内存、质量（现有 eval kit）。M5 与非 TensorOps 强制两种 | 若有 1 个以上配置在质量上与 Turbo 相当或更好，则作为“试验性”采用；否则将结果留在附录并停止 |

## 5. 验证
- `make test`（含新测试）。有权重与 fixture 时的比较用 `H3_HYPERFLOW_STRICT=1` 将 skip 视为失败。
- 回归：通常 H3 的生成（672×384、3 秒、固定 seed）与 `test_real_dit_schedule` 在改动前后逐位一致。
- 实机：将第 2、3、5 阶段的测量表（时间、峰值 footprint、质量）留在附录。合盖时间用 pmset 排除。
- 应用：导入 → 生成 → 重新读取记录 → API 的 `steps` 拒绝。

## 6. 风险、未确认
- ~~AdaLN 投影前是否有 SiLU~~ → 由 2026-11-09 的参考转储确定（附录 A.2）。
- M5 上的速度预计与 Turbo 相当或更低。优点在流式机器与质量上，测过之前不做承诺。
- 磁盘空闲约 9 GiB。GGUF 与导入副本约需 18 GB。
- 参考转储使用 GPL 的 ComfyUI 节点，但不读、不抄代码，只使用输出。
- 16 GB Mac 上能否运行取决于流式时的活动峰值（第 3 阶段测量）。

## 7. 不在范围内
INT8 convrot（safetensors）版、7B、将 LoRA 应用于低秩层、HyperFlow 用的注意力缓存、更改默认模型、挪用 ComfyUI 节点的代码。

## 附录 A. 进展

### A.1 2026-11-08 第 1 阶段与第 2 阶段中无需权重即可编写的部分（分支 hyperflow-schedule）

GGUF 本体（9.05 GB）在腾出磁盘空间之前不获取。在此期间，实现了仅凭实物头部与小张量即可验证的部分。

已实现的内容：
- `h3_hyperflow.c/.h`：检测（`h3_hyperflow_inspect`）。从张量头部读取 2 时刻嵌入、`hyperflow_gate`、`hyperflow_sigmas`、压实后的块数、每块的 dense/因子分解与秩。不一致的形状（仅 Q/K/V 的一部分因子化、同时存在 dense 与因子化、编号有空洞）拒绝。
- `h3_host.c`：`h3_hyperflow_schedule_build`（4/6/8 基准网格，视频 shift 12、音频 shift 3）。
- `h3_dit_schedule.c`：`h3_dit_schedule_precompute_two_time` 与 `h3_dit_two_time_rows`。行按 (t, r) 组合去重。以 F32 计算 E_t 与 E_r，混合 → SiLU → [96768, 16] 投影（共用与曲线形式相同的 F32 投影函数）。按块数生成，其余为 NULL。写出、读回（AdaLN 缓存）允许 NULL 块。
- `h3_dit.c`：因子化块的常驻加载（`load_hyperflow_block`）与执行。Q/K/V 分别 down → up，Q 与 K 用新内核做 RMS norm + RoPE，V 直接进入 value。输出投影与 MLP 也是 down → up。FC1 的 up 分开持有为 SwiGLU 的 gate/up 两半，不使用 [seq, 2·FFN] 缓冲区。dense 部分照旧 int8 化。下一个块是因子化 QKV 时，不做前一块的 int8 量化融合。47/49 块用 `block_active` 表示，不做 gate 排序的层削减。注意力缓存忽略（警告），层削减、核心复用、token 削减、LoRA 拒绝，因子化块的 SSD 流式加载以“未实现”拒绝。
- `h3.c`：若为 GGUF 的 Transformer 则检测，对 4/6/8 以外的步数、LoRA、重新加噪、各种复用、层数更改、自定义 σ、音频 shift 更改带理由拒绝。使用 HyperFlow 的网格。
- `h3_gguf.c`：在 `h3_gguf_info` 中增加 `hyperflow`、`dit_blocks`、`factored_blocks`（供导入画面使用）。
- `h3_shaders.metal` / `h3_gpu.m`：`h3_qk_rope_split_bf16_coop`（从现有协作内核仅分离输入机械派生）与 `h3_swiglu_split_bf16`。

已确认的内容：
- `tests/test_hyperflow.c`（已加入 `make test`）：网格与官方 README 的 `--sigmas` 在 1e-6 内一致。(t, r) 行的配置（6 步、有条件时 14 行，音频固定时 7 行）。两个新内核与现有融合内核逐位一致。秩 768/256 的 down → up 与 CPU 参考一致。
- 用实物 GGUF 的“稀疏副本”（按字节范围获取整个头部与时间嵌入、AdaLN、gate、sigmas 的 173 MB，其余为空洞），对 FL2VA 与 Ref2VA 两者：检测（47/49 块、因子化 18/19 块、最大秩 3328、gate 0.25、16 维）、`hyperflow_sigmas` 与自有的 6 步网格在 1e-6 内一致、2 时刻 AdaLN 与双精度 CPU 参考在 rel-L2 1.65e-3（BF16 舍入范围）内一致、AdaLN 缓存的写出、读回。用 `H3_HYPERFLOW_DIR` 执行。
- 对通常 H3 无影响：用已导入的 GGUF（曲线形式 AdaLN）将 256×256、25 帧、4 步与 main 比较，注意力缓存、SSD 流式加载、常驻 int8 三条路径的输出帧均逐位一致。

尚未确认的内容：
- **包含因子化块的 DiT 前向传播尚未用实物权重运行。** 部件（内核、矩阵乘、加载形状的检查）已确认，但接线的正确性需要 GGUF 本体与参考转储（第 0 阶段）。
- 在 AdaLN 投影前乘 SiLU（与原 H3 相同）这一点仍是推定。由参考转储确定。
- 常驻时的内存（dense 30 块的 int8 与因子化部分的 BF16，预计约 15 GiB）未测量。

### A.2 2026-11-09 参考转储（第 0 阶段）的结果

在 RTX PRO 4000 Blackwell（24 GB）的 ComfyUI 上取得的记录。
- 环境：ComfyUI v0.43.0-18-gb5a43215、ComfyUI-GGUF 6ea2651、ComfyUI-HyperFlow-Flash 20a22ab、torch 2.15.0+cu132。
- GGUF：FL2VA Q4_K_M。SHA-256 与公开值 `ee251661…` 一致。
- 记录：t2v 两次、i2v 一次、4 步的 t2v 一次。全部 256×256、39 帧、seed 42。
- 存放位置：NAS 的 `work/h3c-dump`（约 11 GB）。
- 工具：自制的记录套件 `h3c/hyperflow-ref-kit`。未阅读 HyperFlow 节点的代码。

已确定的内容：
- **AdaLN 投影的输入是 SiLU(混合)。** 混合为 E_t + 0.25·(E_r − E_t)。
  - 记录的 `time_embedder` 输出是已混合的值，与用记录的 E_t、E_r 构造的混合在 rel 4.6e-7 内一致。
  - AdaLN 投影的输入与该 SiLU 在 rel 1.6e-3（BF16 舍入）内一致。
  - 从稀疏 GGUF 的权重以双精度计算的值也与记录一致：时间嵌入 rel ≤ 5.9e-5、块 0 的 AdaLN 输出 rel ≤ 1.5e-3、最终层的 AdaLN 输出 rel ≤ 1.3e-3（t2v、i2v，第 0/3/5 步）。
  - 第 1 阶段的公式（正弦排列 cos→sin、角度为 t × 频率、频率首项为 1）原样正确。
- **(t, r) 的分配与实现一致。**
  - 生成的视频行为 (1−σv_i, 1−σv_{i+1})，音频行为 shift 3 的同样形式。
  - i2v 的首帧（条件行）为 t = r = 0.999。
  - 文本行与视频行相同。
  - 4 步也是同样形式（第 0 步的 r 为视频 0.037424、音频 0.134586）。
  - ComfyUI 将第 0 步音频的 t 设为 1.0e-6（从视频 σ 到音频 σ 的 float32 换算误差）。自有实现为 0。影响可忽略。
- **采样器等价于各自独立的 Euler。** ComfyUI 只有视频的一条 σ。
  - 音频潜在保持在 X = (σv/σa)·y（数据侧放大 4 倍，`audio_scale` 4.0）的空间中。
  - 输出在模型内换算为 −3y − (1+3σa)·f 返回（f 为最终层的音频输出）。
  - 以此形式与全部 6 步的输出在 rel ≤ 6.8e-3 内一致。
  - 换算回 y 后，每一步都与“以音频 σ（shift 3）单独推进的 Euler”在 rel ≤ 3.4e-3 内一致。
  - 因此，使用自有视频 Δσ、音频 Δσ 分别推进的 Euler 是正确的。
  - 视频速度为最终层输出的符号反转，Euler 的符号为 +1。
  - 时刻以 σ×1000 传给模型。
- **块构成。**
  - 47 块的编号没有空洞。因子化为 18 块（1、2、4、6~17、19、20、46）。秩与 GGUF 头部的值相同（例：块 1 的 q 768 / k 768 / v 1024 / out 1792 / fc1 1792 / fc2 2560）。
  - dense 块的 QKV 在 GGUF 上为已融合的 `qkv_proj`（[21504, 5376]）。
- **序列的排列与大小（t2v）。**
  - 视频 768 行（24×12×16×16 按 2×2 patch）、音频 130 行（[32, 2, 65]）、文本 24 行，共 922 行。
  - i2v 加上条件帧 64 行（经过 `video_patch_proj`）与文本 96 行，共 1058 行。
  - 文本在进入块时已是 5376 维（精炼后）。精炼在前向传播之外进行，因此不在记录中。
- **可复现性。** 相同设置的两次运行所有张量完全一致（rel 0）。输出的 mp4 也逐字节一致。比较容差无需考虑 GPU 的非确定性。
- 输出的视频 3 条均无破绽（风筝、山丘、草）。

第 2 阶段使用的材料：
- 第 0 步的所有块输出，以及块 0、1 的内部（norm、qkv/q,k,v、注意力输出、MLP 的各阶段）。
- 所有步的模型输入输出（潜在、时刻）与最终层的视频、音频输出。
- 将其从 `blocks.0` 的输入流入自有块比较。文本精炼另行确认（Qwen 的隐藏状态不在记录中）。

### A.3 2026-11-09 第 2 阶段：用实权重做前向传播（分支 hyperflow-blocks）

- **Fixture。** 用参考套件的 `make_fixture.py` 从 t2v 的记录中提取了 114 MiB（仓库外 `h3c/hyperflow-fixtures/t2v_fixture.safetensors`）。内容为第 0、1 步的模型输入、精炼后的文本、patch 投影的输入、块 0~5、18、23、46 的输出、最终层的视频、音频输出。
- **测试。** `tests/test_hyperflow_real.c`（已加入 `make test`。没有 `H3_HYPERFLOW_DIR` 与 `H3_HYPERFLOW_FIXTURE` 时 skip）。
  - 文本精炼在 ComfyUI 中不在记录内，因此用 `h3_dit_debug_set_refined_text` 插入记录中的精炼文本。精炼器本身的核对仍在。
  - 块输出用 `H3_DUMP_BLOCK_HIDDEN`（第 0 步，仅常驻）写出并比较。
- **结果（int8 常驻，M5）。** BF16 常驻约 27 GB，无法装入 24 GB 机器，因此用与量产相同的 int8 路径比较。
  - patch 的排列（视频、音频）与参考的投影输入完全一致。视频 σ 网格的差为 1.5e-8。
  - 块输出的 rel-L2：块 0 为 0.98%，1~5 为 0.58~0.67%，18 为 0.85%，23 为 1.9%，46 为 8.9%（cos 0.996）。因子化块（1、2、4）与 dense 块（0、3、5）的误差大小相同。后段的增大视为 int8 误差累积（BF16 路径未确认）。
  - 最终层的输出：第 0 步视频 4.7%、音频 3.4%，第 1 步视频 4.0%、音频 7.9%（cos ≥ 0.997）。
  - 引擎的速度就是最终层的输出本身。反转符号与改变尺度在 ComfyUI 的包装侧（A.2）。
- **生成（`h3_generate_cli`，6 步，seed 42，风筝提示词）。** 3 条均无破绽。音频平均 −41 dB，与 CUDA 输出的 −47 dB 相当。

| 大小 | 模型 | 第 1 步 | 第 2 步以后 | 整体 | 峰值 footprint |
|---|---|---|---|---|---|
| 512×512、73 帧 | HyperFlow（MPSGraph 线性） | 50.6 s | 14.4 s | 178.6 s | 16.0 GiB |
| 512×512、73 帧 | HyperFlow（TensorOps 线性） | 14.5 s | 14.5 s | 140.4 s | 17.2 GiB |
| 672×384、121 帧 | HyperFlow（TensorOps 线性） | 28.1 s | 28.0 s | 244.7 s | 17.0 GiB |
| 672×384、121 帧 | 通常 H3 GGUF（注意力缓存，6 步 Euler） | 32.9 s | 43.7 s | 326.9 s | 15.7 GiB |

- **第一步的缓慢。** 因子化线性按秩的组合约有 200 种形状。MPSGraph 按形状在首次使用时构建图，因此第一步多花了 36 s。M5 上将因子化线性交给 TensorOps 内核（秩是 256 的倍数，满足条件。用 `H3_HYPERFLOW_MPSGRAPH=1` 可恢复原状）。最初将 DiT 的所有线性都交给它，第 3 阶段缩小到仅因子化部分（A.4。速度相同）。
- **M5 的速度。** 相对通常 H3 的默认（注意力缓存），每步为 64%。比计划的预期（8~9 成）更快。但比较对象是注意力缓存路径，不是 int8 常驻的通常 H3。
- **回归。** 通常 H3 GGUF 的生成（384×384、25 帧、4 步、seed 7）与 main 的视频、音频解码结果完全一致（mp4 的差仅为 21 字节的时刻信息）。`make test` 全部通过。
- **转到第 4 阶段的事项。**
  - 生成前的估算仍为通常 H3 的常数，显示 23.1~23.9 GiB 并警告“可能使用交换”。实测为 16~17 GiB。改为从块构成计算。
  - `h3_load_dir` 要求 `FL2VA/transformer/config.json` 存在。HyperFlow 的 GGUF 未附带，因此导入时写入（内容不被读取。这次放置了通常 H3 的）。
  - 同一文件夹中有 2 个 `.gguf` 时，权重存储会尝试读取两者。导入目标应为单个 `model.gguf`。

### A.4 2026-11-09 第 3 阶段：SSD 流式加载（分支 hyperflow-streaming）

- **构造。**
  - 将一个块的加载来源改为可变长（最大 13 个：q/k/v、out、FC1、FC2 的因子，或 dense FC1 的 SwiGLU 两半）。FC1 的一半作为检查点中同一张量的行范围读取（行对齐到量化块边界）。
  - 两个槽位改为“1 个 BF16 区域 + 1 个保持量化状态的加载区域”。大小为最大块的一份。各块的矩阵作为其中从页边界开始的别名（`h3_gpu_tensor_alias_*`、`newBufferWithBytesNoCopy`）。按种类分别持有缓冲区的形式会同时容纳 dense 与因子化，多出 1.2 GiB。
  - 矩阵构成相同的块共享别名。每块单独创建别名会使通常 H3 的流式加载慢 6%（缓冲区数 8 → 376）。共享后恢复原速。
  - 增加了允许“前 n 个元素”而非元素数完全一致的函数（`h3_gpu_tensor_stream_file_prefix_*`）。
- **核对。** 在 fixture 测试中追加 `H3_HYPERFLOW_SSD=1`。流式加载用 BF16 矩阵计算，因此这是在 24 GB 机器上能将 BF16 路径与参考比较的唯一形式。
  - 块 0~5 为 0.38~0.56%，23 为 1.0%，46 为 5.2%（cos 0.9986）。
  - 最终层的输出：第 0 步视频 2.3%、音频 1.9%，第 1 步视频 3.9%、音频 5.4%。
  - 比 int8 常驻（块 46 为 8.9%）更接近参考。BF16 路径在后段也会增大到数 %，因此增大方式的大部分是 BF16 舍入的累积。容差设为 BF16 8%、int8 15%（公开版 H3 的核对测试为 25%）。
- **回归。** 通常 H3 GGUF 的流式加载（384×384、25 帧、4 步）与 main 的视频、音频解码结果完全一致。去噪 36.44 s 对 36.45 s，峰值 7.82 GB，相同。

| 672×384、121 帧、6 步 | 每步读取量 | 第 2 步以后 | 整体 | 峰值 footprint |
|---|---|---|---|---|
| HyperFlow，流式（M5） | 7.8 GiB | 39.0 s | 303 s | 8.5 GiB |
| HyperFlow，流式（M1~M4 相当的模拟） | 7.8 GiB | 36.1 s | 415 s | 10.9 GiB |
| 通常 H3 GGUF，流式（M5） | 10.1 GiB | 51.9 s | 378 s | 8.9 GiB |
| HyperFlow，int8 常驻（M5） | — | 30.3 s | 256 s | 16.5 GiB |

- 读取量为通常 H3 GGUF（Q4_K_M，11.4 GB）的 77%。计划的“约一半”是设想 17 GB 级 H3 的预估。
- M1~M4 相当的模拟采用与 2026-11-02 相同的方法（在工作用副本中关闭 TensorOps，将 GPU 家族限制为 8，用 MSL 3.2 构建着色器）。时间是 M5 的 GPU 的，不是实机 M1~M4 的时间。整体较长是因为 VAE 解码在没有 TensorOps 时较慢。10.9 GiB 的峰值也是 VAE 解码时的。视频与 M5 的输出几乎相同，无破绽。
- **测量的波动。** 由于向 NAS 的移动（rsync）在后台读取 SSD，单次测量波动约 ±2 s/步。在 512×512、4 步下将“仅因子化走 TensorOps”“全部 TensorOps”“模拟”各交替测 2 次，流式为 19.0~20.8 s，常驻为 13.7~14.0 s，差在波动范围内（常驻有 1 次为 20.3 s 的异常值）。表中的时间也应按同样幅度理解。
- **剩余。** 16 GB 机器上能否流式运行，从峰值（M5 为 8.5 GiB，模拟在 VAE 解码时 10.9 GiB）看预计可以容纳。实机未确认。

### A.5 2026-11-09 第 4 阶段：应用（分支 hyperflow-app）

- **引擎。** 生成前的估算从块构成（int8 的 dense 与 BF16 的低秩）计算 HyperFlow 的常驻内存。672×384、5 秒从 23.9 → 19.6 GiB（实测 16.5 GiB），交换警告不再出现。不以注意力缓存为前提。
- **判定。** `H3ModelFamily.detect` 从 FL2VA 的 DiT 的 GGUF 头部读取 `hyperflow`（在 `H3GGUFInfo` 中增加 `hyperflow`、`ditBlocks`、`factoredBlocks`）。
- **生成画面。** HyperFlow 时：
  - 步数为 4/6/8（默认 6）。切回通常模型时恢复原来的步数。
  - 隐藏速度、复用、层数、LoRA 栏，并显示理由。
  - 计算方式“int8 缓存”在 24 GB 以上的 M5 上以常驻（int8）运行，其余以 SSD 流式加载运行。
  - 不使用 AdaLN 曲线与 Open-H3 重新生成。
  - 发送的值用 `effective*` 替换为 HyperFlow 用。表单的值保留给通常模型。项目草稿、预设、结果读取也不会带入 20 步或 LoRA。
- **API。** `POST /api/generate` 对 4/6/8 以外的步数、LoRA、速度预设、reuse、层数、重新加噪、3 以外的 audio shift 返回带理由的 400。默认 6 步、reuse 1。`GET /api/models/detail` 返回 `family` 与 `steps`。
- **记录。**
  - `ProjectDraft.modelFamily`、结果的摘要（“模型：HyperFlow H3 Flash”。不显示层数、速度、复用的行）。
  - XMP 的 `AISystemUsed`、进度的校准键 `.hyperflow`（初始值为 M5 的实测）。
- **导入。**
  - 在向导、Hugging Face 预览中显示种类。停止 FL2VA 与 Ref2VA 种类的混用。
  - 在 `h3c-import.json` 中保留 `family`。
  - 在已知发布源中加入 VideoRebirthAI/hyperflow-h3-flash，并将 FL2VA Q4_K_M 标为已确认可运行。增加 1 行许可说明。
  - `transformer/config.json` 照常从基本模型复制（内容不被读取）。
- **确认（经 API，M5）。** 按以下顺序确认。
  1. 导入的 dry run 与实际导入（manifest 中有 `family`）。
  2. 详情显示。
  3. 5 种拒绝。
  4. 672×384、5 秒默认设置的生成：6 步、常驻、309 s。视频无破绽，音频 −41 dB，记录与 XMP 也正确。
  5. 切回通常模型（步数规则也恢复为 3~40）。
  - 详细设置画面本身未用目视确认。
- **文档。** 更新了 GGUF.ja/.md 的“HyperFlow H3 Flash”章节、README、API、THIRD_PARTY_NOTICES。站点（docs/）在发布时更新。
- **剩余（第 5 阶段）。** 与 Turbo 4、DMAD、标准 20 步的画质比较。Ref2VA 的 HyperFlow（49 块）导入、生成均未确认。

### A.6 2026-11-09 第 5 阶段：画质与时间的比较（仅测量）

- **方法。**
  - 通过应用的 API 生成了 27 条（M5 24GB、672×384、5 秒、项目 HyperFlow-eval-20261109）。
  - 提示词与 DMAD 评估相同，为 3 个（猫与毛线、广场的吉他、在走廊说话的学生）。
  - 以 seed 42 生成全部 6 种配置。T4、D4、HF6 还用 seed 314 生成了。
  - 6 种配置：
    - R20：通常 H3 GGUF 的 20 步（int8 缓存）。
    - T4：Turbo v1.2 LoRA 4 步。
    - D4：DMAD LoRA 4 步（按 LoRA 的自动采样器：重新加噪、音频 shift 2）。
    - HF4、HF6、HF8：HyperFlow FL2VA Q4_K_M，常驻 int8。
  - 评分每 8 帧：MUSIQ、MANIQA（pyiqa）、CLIPScore（与提示词的一致度）、闪烁（相邻帧亮度差的平均）、音量。
  - 比较图像将第 0/40/80/最后帧按原尺寸并排。
  - 套件为 `h3c/hyperflow-eval/`（`run_all.sh`、`score.py`、`scores.md`、`sheet_*.png`）。
- **结果（seed 42 的 3 个提示词平均）。**

| 配置 | 生成时间 | MUSIQ | MANIQA | CLIPScore | 闪烁 |
|---|---|---|---|---|---|
| R20 | 645 s | 64.6 | 0.382 | 0.914 | 0.82 |
| T4 | 182 s | 68.1 | 0.402 | 0.858 | 1.97 |
| D4 | 182 s | 64.3 | 0.372 | 0.831 | 1.40 |
| HF4 | 170 s | 65.9 | 0.369 | 0.866 | 0.96 |
| HF6 | 216 s | 67.5 | 0.365 | 0.877 | 1.13 |
| HF8 | 264 s | 68.7 | 0.388 | 0.853 | 1.22 |

  - seed 42 与 314 的 6 条平均中，T4 为 MUSIQ 68.7、MANIQA 0.397、CLIP 0.862、闪烁 2.18，HF6 为 67.3、0.366、0.890、1.17，D4 为 64.6、0.377、0.852、1.34。
  - 每条的值在 `scores.md` 中。提示词之间的差异大于配置之间的差异。
- **目视比较（原尺寸）。**
  - HyperFlow 在 4、6、8 步均无破绽。与通常侧（T4、D4、R20）一样，构图、人物、乐器、毛线得以保持。
  - T4 最清晰，对比度强。相应地在帧间的闪烁也最大。
  - HF4、HF6 的猫（seed 42）毛发比 T4 或 HF8 更柔软，略显模糊。最后一帧中 HF6 的前爪与毛线模糊混杂。HF8 的毛色条纹看起来与 T4 相当。
  - 吉他与说话的学生中，HF 与 T4 相当。D4 在吉他（seed 314）中，远处的脸与麦克风混在一起糊掉。
  - 没有听音频。HyperFlow 的音量接近 R20。T4 在说话的学生、吉他上大 10~15 dB。
- **时间（M5，常驻）。**
  - HF4 与 T4 几乎同样快（170 对 182 s。通常侧的 15 条与向 NAS 的复制重叠，可能各慢数秒）。
  - HF6 约为 T4 的 1.2 倍，HF8 约为 1.45 倍的时间。
  - HyperFlow 的峰值 footprint 为 17~18 GiB（常驻）。通常侧 mmap int8 缓存，因此 footprint（5~7 GiB）无法比较。
  - 非 TensorOps（M1~M4 相当）的时间与内存使用第 3 阶段的测量（SSD 流式加载每步 36 s，峰值 10.9 GiB）。画质不随计算路径变化，权重与公式相同，因此未重新测量。
- **判定。** HF6、HF8 在画质上与 Turbo（T4）相当。
  - MUSIQ 的差在 1 点以内，MANIQA 略低。
  - CLIPScore（与提示词的一致度）更高，闪烁约为一半。目视也同等。
  - 满足计划的标准（有 1 个以上配置与 Turbo 相当或更好），因此**作为“试验性”采用**。不更改默认模型。
  - M5 上没有速度优势（HF4 与 T4 相当）。优点在于闪烁更少、与提示词的一致度更高，以及 M1~M4 的 SSD 流式加载（每步读取 7.8 对 10.1 GiB）。
- **剩余。**
  - Ref2VA 的 HyperFlow（49 块）的导入与生成。→ 在 A.7 中确认。
  - 应用中的“试验性”显示。
  - 站点（docs/）的更新在发布时进行。

### A.7 2026-11-10 Ref2VA 的 HyperFlow（49 块）的导入与生成（仅测量）

- **方法。**
  - 获取 HyperFlow 的 Ref2VA Q4_K_M（`ref2va_gguf/`，9,220,352,512 字节，SHA-256 为 a6b30182…ec2d），通过应用的 API（`/api/models/add_ref2va`）作为 Ref2VA 加入已导入的模型“HyperFlow H3 Flash Q4_K_M”。
  - 通过应用的 API 生成了 8 条（M5 24GB、672×384、5 秒、seed 42、项目 HyperFlow-ref2va-20261109）。
  - 参照为 3 种，提示词每种 1 个：
    - 图像：脸部图像 1 张。“参照图像中的女性在大学走廊对着镜头说话”。
    - 视频：说话人物的视频 1 条。“参照视频中的女性在咖啡馆座位上拿着咖啡说话”。
    - 图像＋音频：脸部图像与 8 秒声音。“用参照音频的声音说话”。
  - 配置：
    - R20：通常 H3 GGUF 的 Ref2VA，20 步（int8 缓存）。3 种都有。
    - HF4、HF6、HF8：HyperFlow Ref2VA，常驻 int8。图像 3 种都有，视频与图像＋音频只有 HF6。
  - 评分与第 5 阶段相同（每 8 帧的 MUSIQ、MANIQA、CLIPScore、闪烁、音量）。
  - 声音转为 16 kHz 单声道，测量基频中位数（自相关）与 32 频带长时频谱相对参照音频的 RMS 距离。
  - 比较图像将第 0/60/120 帧按原尺寸并排。图像＋音频还制作了每 10 帧的条带。
  - 套件为 `h3c/hyperflow-ref2va-eval/`（`run_all.sh`、`score.py`、`audio_stats.py`、`scores.md`、`frames/`）。
- **结果。**

| 参照 | 配置 | 生成时间 | 峰值 | MUSIQ | MANIQA | CLIPScore | 闪烁 | 音量（平均 / 最大） |
|---|---|---|---|---|---|---|---|---|
| 图像 | R20 | 638 s | 4.4 GiB | 74.8 | 0.490 | 0.793 | 1.59 | −22.1 / −1.5 dB |
| 图像 | HF4 | 184 s | 17.0 GiB | 70.4 | 0.457 | 0.711 | 1.42 | −16.7 / 0.0 dB |
| 图像 | HF6 | 225 s | 18.0 GiB | 73.4 | 0.451 | 0.703 | 1.30 | −17.2 / 0.0 dB |
| 图像 | HF8 | 280 s | 18.0 GiB | 75.7 | 0.516 | 0.680 | 1.43 | −17.0 / 0.0 dB |
| 图像＋音频 | R20 | 698 s | 5.8 GiB | 75.1 | 0.486 | 0.715 | 1.05 | −17.6 / −1.8 dB |
| 图像＋音频 | HF6 | 249 s | 17.0 GiB | 75.2 | 0.422 | 0.789 | 1.26 | −13.9 / 0.0 dB |
| 视频 | R20 | 2,285 s | 8.5 GiB | 71.6 | 0.393 | 0.745 | 1.38 | −30.3 / −14.1 dB |
| 视频 | HF6 | 1,180 s | 19.0 GiB | 70.4 | 0.382 | 0.818 | 1.60 | −23.1 / −2.5 dB |

  - R20 的峰值因 mmap int8 缓存而无法比较（与第 5 阶段相同）。
  - 各 1 条（1 提示词、1 seed），因此数值差异仅供参考。
- **导入与动作。**
  - 49 块（其中 19 块为低秩分解）的 Ref2VA 无需修改代码即可导入，图像、视频、图像＋音频任一参照都能无错误生成。
  - 发布源的 README 说 GGUF 的 Ref2VA 只支持图像参照（关于发布源运行环境的记述）。在本引擎中，视频与音频参照也与通常的 Ref2VA 走同一路径运行。
- **目视比较（原尺寸）。**
  - 图像参照：HF4、HF6、HF8 都保持了参照的女性（头发、脸、项链），并遵循走廊的提示词。衣服在包括 R20 的 4 条中都不同于参照。无破绽。
  - 视频参照：R20 与 HF6 都显示同一女性在咖啡馆座位拿着杯子。HF6 反映了参照视频中的人物这一点，用户也目视确认了（2026-11-10）。
  - 图像＋音频：R20 与 HF6 的嘴都在动（第 0/60/120 帧碰巧闭着嘴，因此用每 10 帧的条带确认）。
  - 人物同一性未用数值测量。
- **声音。**
  - 参照音频的基频中位数为 172 Hz。
  - 无参照音频的 4 条为 225~239 Hz。有参照音频时 R20 为 174 Hz，HF6 为 182 Hz。
  - 与参照音频的频谱距离，无音频为 5.3~6.3，有音频时 R20 2.57、HF6 2.65。
  - 参照音频在通常模型与 HyperFlow 两者中都生效。
  - 视频参照中，与参照视频声音的距离较大，R20 9.30、HF6 8.87，不能说两个模型都继承了声音。
  - HyperFlow 的 Ref2VA 音量比 R20 大约 5 dB，最大值达到满刻度。331,648 个样本中 0.999 以上的有 2~14 个（HF4 14、HF6 10、HF8 3、HF6 图像＋音频 2）。R20 的图像参照最大 0.837，未达到。
  - 用户听了 HF6 的图像＋音频（20261110-062818_seed42.mp4）（2026-11-10）。声音略有失真，但勉强在容许范围内。失真是否与达到满刻度的音量有关，尚未确认（假说）。
  - 其余 7 条用户也听过了（2026-11-10）。参照视频的 2 条（R20、HF6）都语速较快但没有问题。
- **时间（M5，常驻）。**
  - 图像参照：HF4 184 s、HF6 225 s、HF8 280 s。相对 R20 的 638 s 为 0.29~0.44 倍。比从文本生成（A.6 的平均）长 9~16 s。
  - 视频参照在两个模型中都较重（R20 2,285 s、HF6 1,180 s）。HF6 的峰值为 19.0 GiB，在 24GB 的 Mac 上余量较小。
  - 未与 Turbo LoRA 的 Ref2VA 比较。
- **测量中的问题（应用侧）。**
  - 第一次执行停了 7 小时。参照文件放在 `~/Documents` 下并通过 API 传入，因此出现了 macOS 的“访问文档文件夹”确认，在回答之前文件读取一直等待。
  - 将输入移到 `~/models` 后重新执行。若项目草稿中残留旧路径，下次启动也会出现同样的确认。
  - 通过 API 传入的文件应放在 `~/Documents`、桌面、下载之外。API 文档中的注意事项尚未添加。
- **判定。** HyperFlow 的 Ref2VA 在图像、视频、音频参照下均可运行。将 Ref2VA 纳入“试验性”范围。不更改默认模型。
- **未确认的事项。**
  - 其他提示词、seed。参照图像为多个时。
  - SSD 流式加载下的 Ref2VA。→ 在 A.8 中确认。
  - HyperFlow 下从首帧与末帧图像生成。
  - 续写生成（带参照）与 HyperFlow 的组合。
- **剩余。**
  - 应用中的“试验性”显示。
  - 站点（docs/）的发布在下一个版本进行。
  - 确认 HyperFlow 的 Ref2VA 的声音失真（略有，勉强容许）在降低音量后是否减轻。

### A.8 2026-11-10 用 SSD 流式加载生成 Ref2VA 的 HyperFlow（仅测量）

- **方法。**
  - 将 A.7 的 HF6 的 3 条（图像、图像＋音频、视频参照）在相同请求上只加 `compute_mode: ssdStreaming`，通过应用的 API 重新生成（M5 24GB、同一项目）。
  - 确认了记录的 `computeMode` 为 `ssdStreaming`、生成中没有睡眠（pmset）。
  - 由于在 M5 上执行，使用 TensorOps。未在实机 M1~M4 或强制非 TensorOps 下测量。
  - 评分、声音测量、比较图像与 A.7 相同方法。比较图像为 `frames/sheet-ssd-*.png`。
- **结果（HF6）。**

| 参照 | 计算方式 | 生成时间 | 峰值 | MUSIQ | MANIQA | CLIPScore | 闪烁 | 音量（平均 / 最大） |
|---|---|---|---|---|---|---|---|---|
| 图像 | 常驻 | 225 s | 18.0 GiB | 73.4 | 0.451 | 0.703 | 1.30 | −17.2 / 0.0 dB |
| 图像 | SSD | 305 s | 6.8 GiB | 71.8 | 0.459 | 0.700 | 1.29 | −17.8 / 0.0 dB |
| 图像＋音频 | 常驻 | 249 s | 17.0 GiB | 75.2 | 0.422 | 0.789 | 1.26 | −13.9 / 0.0 dB |
| 图像＋音频 | SSD | 324 s | 7.0 GiB | 74.9 | 0.424 | 0.759 | 1.36 | −14.1 / 0.0 dB |
| 视频 | 常驻 | 1,180 s | 19.0 GiB | 70.4 | 0.382 | 0.818 | 1.60 | −23.1 / −2.5 dB |
| 视频 | SSD | 1,426 s | 9.3 GiB | 70.5 | 0.363 | 0.840 | 1.70 | −22.4 / −2.2 dB |

- **动作。** 3 条均无错误生成。SSD 流式加载比常驻慢 1.2~1.35 倍，峰值 footprint 为 6.8~9.3 GiB，约为常驻的 4~5 成。
- **与常驻的差异。**
  - 输出并不相同。常驻用 int8，SSD 流式加载用 BF16 计算，因此随着步数累积差异扩大。每帧的 PSNR 为图像 20.5 dB、图像＋音频 17.7 dB、视频 14.8 dB（平均）。
  - 按原尺寸看第 0/60/120 帧，人物（脸、头发、衣服、项链）、构图、表情的流动相同。不同的是背景细节（走廊的告示、窗户，咖啡馆外的树与椅子，是否有遮阳篷）。无破绽。
  - 哪个更接近参照，目视无法区分。评分差异与 A.7 配置之间的差异相同或更小。
- **声音。**
  - 有参照音频时的基频中位数，常驻 181.8 Hz、SSD 177.8 Hz（参照 172 Hz）。与参照音频的频谱距离为 2.65 与 2.61。参照音频在 SSD 流式加载中也生效。
  - 无参照音频的 2 条，常驻与 SSD 的值也几乎相同（图像：230 / 235 Hz，视频：200 / 200 Hz）。
  - 音量也与常驻几乎相同，最大值达到满刻度。SSD 的 3 条没有听。
- **判定。** HyperFlow 的 Ref2VA 在 SSD 流式加载下也能以图像、视频、音频参照运行。
- **未确认的事项。**
  - 实机 M1~M4（或强制非 TensorOps）下 Ref2VA 的时间与内存。→ 强制非 TensorOps 在 A.9 中测量了。
  - 听 SSD 流式加载的 3 条音频。
- **剩余。**
  - 应用中的“试验性”显示。
  - 站点（docs/）的发布在下一个版本进行。

### A.9 2026-11-10 以 M1~M4 相当的 SSD 流式加载生成 Ref2VA 的 HyperFlow（模拟，仅测量）

- **方法。**
  - M1~M4 相当的模拟与 2026-11-02、第 3 阶段相同。在 main（5ad69ce）的工作用副本（scratchpad 的 `emu-wt`，不改变仓库）中，有环境变量 `H3_EMULATE_PRE_M5` 时不使用 TensorOps，将 GPU 家族限制为 8，用 MSL 3.2 构建着色器。没有 int8 也没有 TensorOps，因此 DiT 为 SSD 流式加载（BF16），注意力为分割（分块）执行。
  - 应用正在运行无法重建，因此用引擎的 CLI（`h3_generate_cli`）生成。仅在副本中增加了传多个参照的 `H3SPIKE_REFS="image:…;audio:…;video:…"`。
  - 模型直接读取应用导入的“HyperFlow H3 Flash Q4_K_M”文件夹（在日志中确认选择了 49 块的 Ref2VA）。
  - 条件与 A.8 的 HF6 相同（672×384、124 帧、6 步、seed 42，相同提示词与参照）。峰值每 3 秒测量 CLI 的 footprint。
  - 作为基准，用同一 CLI 在无模拟（M5 的 SSD 流式加载）下为图像参照制作了 1 条。与应用 A.8 的输出的 PSNR 为 42.3 dB，声音统计也相同，CLI 与应用进行相同的生成。
  - 时间是 M5 的 GPU 的，不是实机 M1~M4 的时间。
  - 套件为 `h3c/hyperflow-ref2va-eval/`（`run_emu.sh`、`run_m5cli.sh`、`runs-emu.log`、`emu/`、`frames/sheet-emu-*.png`）。
- **结果（HF6，SSD 流式加载）。**

| 参照 | 执行 | 整体 | 其中去噪 | 其中 VAE 解码 | 峰值 |
|---|---|---|---|---|---|
| 图像 | M5（CLI） | 308 s | 235 s | 58 s | 8.1 GiB |
| 图像 | M1~M4 相当 | 425 s | 222 s | 189 s | 10.0 GiB |
| 图像＋音频 | M5（应用） | 324 s | — | — | 7.0 GiB |
| 图像＋音频 | M1~M4 相当 | 440 s | 237 s | 188 s | 11.0 GiB |
| 视频 | M5（应用） | 1,426 s | — | — | 9.3 GiB |
| 视频 | M1~M4 相当 | 1,502 s | 580 s | 185 s | 10.0 GiB |

  - M5 的应用测量与 CLI 测量的 footprint 获取方式不同（应用为整个应用）。峰值为参考值。
  - 视频参照的 M1~M4 相当中，参照视频的 VAE 编码花了 634 s（79~713 s）。参照视频单独就占整体生成的 4 成。
- **动作。** 3 条均无错误生成。去噪时间与 M5 几乎相同，变慢的是没有 TensorOps 的 VAE 解码（约 3.2 倍）。峰值为 10~11 GiB，预计可装入 16GB 的 Mac（实机未确认）。
- **与 M5 的 SSD 流式加载的差异。**
  - 图像＋音频与 M5 几乎相同的输出（PSNR 41.6 dB）。
  - 图像与视频在中途分岔（PSNR 21.5 dB、20.0 dB）。认为是因为矩阵计算的内核改变导致舍入改变，在 6 步中差异扩大（假说。为何只有图像＋音频没有分岔未调查）。
  - 按原尺寸看第 0/60/120 帧，人物（脸、头发、项链）、构图、动作相同。不同的是图像参照中毛衣花纹的布置与左后方的告示板，视频参照中咖啡馆外的景象与最后一帧杯子的位置。无破绽。
  - 声音：有参照音频时的基频中位数为 177.8 Hz，与 M5 相同。无参照音频的图像为 229 Hz（M5 235 Hz），视频为 200 Hz（与 M5 相同）。音量也与 M5 相同，最大值达到满刻度。
- **判定。** HyperFlow 的 Ref2VA 在 M1~M4 相当的 SSD 流式加载下，也能以图像、视频、音频参照运行。
- **未确认的事项。**
  - 实机 M1~M4 的时间与内存（包括 16GB 的 Mac）。
  - 听模拟的 3 条音频。
- **剩余。**
  - 应用中的“试验性”显示。
  - 站点（docs/）的发布在下一个版本进行。

### A.10 2026-11-11 读取 int8 ConvRot 版（ComfyUI 用 safetensors）（分支 hyperflow-int8）

第 7 节中列为范围外的 int8 ConvRot 版，使用 ComfyUI 的 int8 格式 DiT 读取（GGUF.md）使其可读。默认仍为 GGUF 版。

- **文件。** `fl2va_int8_convrot_comfyui/minimax_h3_fl2va_hyperflow_flash_14b-int8_convrot.safetensors`（16,005,009,056 B，revision `61f1311b`，SHA-256 `d38f0c0c…50710604` 与发布源的值核对）。使用 ComfyUI 的张量名，删除块压实后的 47 块，含 `hyperflow_gate`、`hyperflow_sigmas`。int8 仅适用于通常的 120 个线性层（`{"format": "int8_tensorwise", "convrot": true, "convrot_groupsize": 256}`，scale 按行）。低秩的 down / up、token 精炼器、AdaLN（[96768, 16]）为 BF16。秩补齐到 64 的倍数（GGUF 为 256 的倍数。例：块 1 的 FC1 为 1664 对 1792）。Ref2VA 版（16.4 GB）为 49 块，int8 同样是 120 个，没有 int8 与低秩混合的 MLP。
- **修改。**
  - `h3_weights.c`：带有 `<layer>.comfy_quant` 的 DiT 按 ComfyUI 的排列（QKV 为 [Q; K; V]）读取（此文件没有曲线形式 AdaLN 表而有时间嵌入，因此按以往的判定会成为官方排列）。
  - `h3_weight_comfy_int8_scales` 与 SSD 流式加载接受行范围。FL2VA 的块 46 是 int8 的 FC1 与低秩 FC2 的组合，FC1 按 SwiGLU 的两半读取。每行的 scale 与旋转独立，因此不作为块 46 专用的分支，而作为行范围读取处理。
  - `h3_gguf_inspect`：不拒绝 safetensors 的 HyperFlow，返回 `hyperflow`、块数、低秩块数。应用在导入、发布源列表、模型详情、家族判定（`H3ModelFamily.detect`）中将其作为 HyperFlow 处理。
- **核对。**
  - 单元测试（`h3_quant_tests`）：在 GPU 上还原行范围的结果，与还原全部后分割的结果逐位一致。
  - 权重（`h3_weight_compare`，GGUF Q4_K_M 对 int8 版）：未量化的张量全部差为 0。int8 矩阵在 QKV 8.0%、OUT 7.2%、FC1 7.5%、FC2 2.1% 以内（与 BF16 token 精炼器和 Q4_K 的差 7.1% 同一量级）。低秩为 up×down 的乘积 2.5~7.5%，补齐的行 0（在 A.11 重测时，秩较小的层为 10~14%。2.5~7.5% 的范围过窄）。
  - 参考记录（A.2 的 fixture，用 Q4_K_M 权重创建）：int8 版在块 0 为 0.64%、1~5 为 2.3~3.0%、18 为 7.1%、23 为 9.0%、46 为 19.7%、最终层为 12~29%（Q4_K_M 为 0.38%、0.54~0.56%、0.66%、1.0%、5.2%、2~5%）。参考是 Q4_K_M 的权重，因此 int8 版超出容差（8%）是权重差异所致。该测试不能用于判定 int8 版的正确性。
- **生成（M5、24 GB，应用，672×384、5 秒、6 步、seed 42）。**

| 模型、计算方式 | 准备 | 去噪 | 解码 | 整体 | 峰值 |
|---|---|---|---|---|---|
| int8 版，常驻（talk / cat / talk 重跑） | 16 s | 162 / 158 / 162 s | 58 s | 235 / 230 / 233 s | 15~16 GiB |
| Q4_K_M，常驻（talk / cat） | 13 s | 184 / 173 s | 58 s | 254 / 243 s | 18 GiB |
| int8 版，SSD 流式加载（talk） | 9 s | 248 s | 60 s | 314 s | 6.9 GiB |
| Q4_K_M，SSD 流式加载（talk） | 9 s | 218 s | 60 s | 285 s | 6.7 GiB |

  - 常驻时 int8 版短 10~20 s，峰值少 2~3 GiB。认为是因为低秩矩阵较小（64 的倍数补齐）（假说）。流式加载因读取量多（约 16 GB 对约 8 GB）而长 29 s。
  - int8 版与 Q4_K_M 的输出在同一 seed 下 PSNR 19~23 dB。人物、构图的种类相同，细节不同。两者都未见破绽。未判定优劣。
  - 记录在 `h3c/hyperflow-int8-study/`，视频在 `~/Movies/H3MacPi/HyperFlow-int8-20261111/`。
- **未确认。** Ref2VA 的 int8 版（未下载，生成未确认）→ 在 A.11 中确认。M1~M4（实机、模拟）、4、8 步 → 在 A.13 中确认。从首帧图像生成、听音频、与 Q8_0 的比较。

### A.11 2026-11-11 用 Ref2VA 的 int8 ConvRot 版生成（仅测量，无代码修改）

获取了 A.10 中未确认的 Ref2VA 的 int8 版，在应用中确认了带参照的生成。引擎与应用仍为 A.10 的构建（2376784）。

- **文件。** `ref2va_int8_convrot_comfyui/minimax_h3_ref2va_hyperflow_flash_14b-int8_convrot.safetensors`（16,433,000,936 B，revision `61f1311b`，SHA-256 `38782037…a83bcead` 与发布源的值核对）。`~/models/hyperflow-int8/download-ref2va/`。
- **导入。**
  - 在“HyperFlow H3 Flash INT8 ConvRot”文件夹中手动加入 `Ref2VA/`（复制 GGUF 版的 Ref2VA 文件夹，将 `transformer/model.gguf` 替换为 int8 的 `model.safetensors`，在 `h3c-import.json` 中加入 `ref2va` 的部件）。未执行从应用画面的导入。
  - 将 FL2VA 与 Ref2VA 两个文件以 `dry_run` 传给应用的导入（`POST /api/models/import`），Ref2VA 被判定为“DiT（Ref2VA）、INT8 ConvRot、16.43 GB、49 块，其中 19 块为低秩”，`can_import` 为 true，`problems` 为空。
  - 模型详情变为“从参照图像、视频、音频：可用（Ref2VA）”。
- **权重（`h3_weight_compare`，GGUF Q4_K_M 的 Ref2VA 对 int8 版）。** 513 个张量。未量化的张量全部差为 0。int8 矩阵在 QKV 8.1%、OUT 7.2%、FC1 7.5%、FC2 2.3% 以内。秩相同的低秩矩阵为 1.7~9.8%。秩不同的 170 个（形状不同，工具计为失败）抽取 15 层用 up×down 的乘积比较，为 2.5~14.3%，补齐的行 0。用同一工具测 FL2VA 的 6 层为 2.7~14.1%，并非只有 Ref2VA 的差异。GGUF 的 up 与 down 都是 Q4_K，因此乘积的差被认为大于单个矩阵的差（7~8%）（假说）。
- **生成（M5、24 GB，应用，672×384、5 秒、6 步、seed 42，参照与提示词与 A.7 相同）。**

| 参照、计算方式 | 准备 | 去噪 | 解码 | 整体 | 峰值 | GGUF Q4_K_M（整体、峰值） |
|---|---|---|---|---|---|---|
| 图像，常驻 | 16 s | 156 s | 56 s | 230 s | 16 GiB | 234 s、17 GiB（同日）、225 s、18 GiB（A.7） |
| 图像＋音频，常驻 | 16 s | 172 s | 56 s | 244 s | 17 GiB | 249 s、17 GiB（A.7） |
| 视频，常驻 | 682 s | 449 s | 56 s | 1,187 s | 18 GiB | 1,180 s、19 GiB（A.7） |
| 图像，SSD 流式加载 | 7 s | 241 s | 56 s | 305 s | 7.0 GiB | 305 s、6.8 GiB（A.8） |

  - 4 条中应用打开的 DiT 都是 `Ref2VA/transformer/model.safetensors`（用 `lsof` 确认）。
  - 同日的 Q4_K_M（图像，常驻）与 A.7 的输出完全一致（PSNR 无穷大）。A.7、A.8 的值是前一个构建（0.8.0）的。
  - 时间与峰值与 Q4_K_M 几乎相同。FL2VA 中看到的 int8 版的速度优势（10~20 s）在 Ref2VA 中不明显（同日图像差 4 s，各 1 条）。
- **输出。**
  - 4 条均无错误。按原尺寸看第 10、60、110 帧，参照的人物（脸、头发、项链）得到继承，未见破绽。
  - 与 Q4_K_M 的 PSNR 为图像 15.6 dB、图像＋音频 17.2 dB、图像（SSD）15.0 dB、视频 18.5 dB。衣服与背景改变，人物与构图的种类相同。int8 版的常驻与 SSD 流式加载之间为 18.8 dB。未判定优劣。
  - 声音的基频中位数（降到 16 kHz 测量）：图像 225 Hz（Q4_K_M 230 Hz）、图像＋音频 177.8 Hz（181.8 Hz，参照 172 Hz）、视频 197.5 Hz（200 Hz）。与参照声音的长时频谱距离，图像＋音频为 2.55（Q4_K_M 2.65），无参照音频时为 5.4~6.1。遵循了参照音频。
  - 音量（平均 / 最大）：图像 −16.8 / 0.0 dB（Q4_K_M −17.2 / 0.0）、图像＋音频 −14.5 / 0.0（−13.9 / 0.0）、图像（SSD）−17.0 / 0.0（−17.8 / 0.0）、视频 −17.6 / −0.1（−23.1 / −2.5）。只有视频参照时 int8 版大约 6 dB。原因未调查。
- **判定。** Ref2VA 的 int8 版在图像、视频、音频参照下，常驻与 SSD 流式加载均可运行。删除 A.10 的“不能说已支持”。默认仍为 GGUF 版。
- **未确认的事项。** 从应用画面执行导入（判定仅为 dry_run）、M1~M4（实机、模拟）→ 模拟在 A.12 中确认。4、8 步 → 在 A.13 中确认。视频、图像＋音频的 SSD 流式加载、听音频、多个 seed。
- **记录。** `h3c/hyperflow-int8-ref2va-study/`（`runs.log`、`stages.log`、`weight_compare.txt`、`factor_check.txt`、`audio_stats.txt`、`compare_ref2va_int8_vs_q4km.jpg`），视频在 `~/Movies/H3MacPi/HyperFlow-int8-ref2va-20261111/`。

### A.12 2026-11-11 以 M1~M4 相当的 SSD 流式加载生成 int8 ConvRot 版（模拟，仅测量）

- **方法。**
  - 与 A.9 相同的模拟。对 main（8430803）的工作用副本应用与 A.9 相同的修改，有环境变量 `H3_EMULATE_PRE_M5` 时不使用 TensorOps，将 GPU 家族限制为 8，用 MSL 3.2 构建着色器。DiT 为 SSD 流式加载（BF16），注意力为分割执行。未改变仓库（修改在 `h3c/hyperflow-int8-ref2va-study/emu.patch`）。
  - 用引擎的 CLI（`h3_generate_cli`）直接读取应用使用的“HyperFlow H3 Flash INT8 ConvRot”文件夹。在日志中确认了带参照时选择 49 块（其中 19 为低秩），无参照时选择 47 块（其中 18 为低秩）。
  - 条件与 A.11、A.10 相同（672×384、124 帧、6 步、seed 42，相同提示词与参照）。峰值每 3 秒测量 CLI 的 footprint。
  - 作为基准，用同一 CLI 在无模拟（M5 的 SSD 流式加载）下为 Ref2VA 的图像参照制作了 1 条。与应用 A.11 的输出的 PSNR 为 47.3 dB，CLI 与应用进行相同的生成。
  - 时间是 M5 的 GPU 的，不是实机 M1~M4 的时间。
- **单元测试。** 在模拟状态下 `h3_quant_tests` 通过（346,882 项。含行范围读取的核对）。
- **结果（int8 版，6 步，SSD 流式加载）。**

| 模型、参照 | 执行 | 整体 | 其中去噪 | 其中 VAE 解码 | 峰值 | GGUF Q4_K_M 的模拟（A.9） |
|---|---|---|---|---|---|---|
| Ref2VA、图像 | M5（CLI） | 315 s | 249 s | 54 s | 8.3 GiB | 308 s、8.1 GiB（M5 的 CLI） |
| Ref2VA、图像 | M1~M4 相当 | 426 s | 232 s | 179 s | 10.0 GiB | 425 s、10.0 GiB |
| Ref2VA、图像＋音频 | M1~M4 相当 | 448 s | 258 s | 175 s | 10.0 GiB | 440 s、11.0 GiB |
| Ref2VA、视频 | M1~M4 相当 | 1,395 s | 569 s | 171 s | 11.0 GiB | 1,502 s、10.0 GiB |
| FL2VA、文本 | M1~M4 相当 | 417 s | 228 s | 176 s | 11.0 GiB | — |

  - 视频参照中，参照视频的 VAE 编码花了 563 s（71~634 s）。
  - 时间与峰值与 GGUF 版的模拟几乎相同。变慢的是没有 TensorOps 的 VAE 解码（约 M5 的 3.3 倍），去噪与 M5 几乎相同。
- **动作。** 4 条均无错误生成了 124 帧。峰值为 10~11 GiB，预计可装入 16GB 的 Mac（实机未确认）。
- **与 M5 的差异。**
  - FL2VA 的文本与应用的 SSD 流式加载（A.10）PSNR 34.0 dB，几乎相同的画面。音量也相同（平均 −29.8 dB）。
  - Ref2VA 的图像与 M5 的 CLI（SSD 流式加载）PSNR 21.8 dB。人物、衣服、构图相同，背景的窗框与告示板不同。
  - 图像＋音频与视频未制作 int8 版的 M5 SSD 流式加载，因此与常驻（A.11）比较：22.0 dB、16.5 dB。图像＋音频人物、构图相同但衣服不同。视频人物与场所的种类相同，杯子的颜色与窗外不同。这是计算精度（常驻 int8，流式 BF16）与内核都不同的比较。
  - 与 GGUF 版的模拟（A.9）为 15.4~18.3 dB。
  - 按原尺寸看第 10、60、110 帧，4 条均无破绽。
  - 声音的基频中位数：图像 237 Hz、图像＋音频 177.8 Hz（参照 172 Hz，与 M5 相同）、视频 197.5 Hz（与 M5 相同）。音量（平均 / 最大）：图像 −16.8 / 0.0 dB、图像＋音频 −14.7 / 0.0 dB、视频 −18.6 / −0.5 dB，与 M5 在 1 dB 以内。
- **判定。** int8 版在 M1~M4 相当的 SSD 流式加载下，也能以 FL2VA 的文本生成，以及 Ref2VA 的图像、视频、音频参照运行。
- **未确认的事项。** 实机 M1~M4 的时间与内存（包括 16GB 的 Mac）、4、8 步（M5 的常驻在 A.13 中确认。模拟中未确认）、听模拟的音频、int8 版的 M5 SSD 流式加载下的图像＋音频、视频。
- **记录。** `h3c/hyperflow-int8-ref2va-study/`（`run_emu.sh`、`runs-emu.log`、`emu/`、`audio_stats_emu.txt`、`compare_int8_emu_vs_m5.jpg`）。

### A.13 2026-11-11 int8 版的 4、8 步（仅测量）

- **方法。** 通过 H3MacPi 0.8.1（已公证的发布版）的 API 生成了 6 条（M5 24GB，常驻，672×384、5 秒、seed 42，项目 HyperFlow-int8-steps-20261111）。请求与 GGUF Q4_K_M 的 4、8 步（A.6 的 HF4、HF8 的 talk-42、cat-42，Ref2VA 评估的 HF4-img、HF8-img）相同。GGUF 侧使用 11 月 9、10 日的输出。
- **时间与峰值（int8 版 / GGUF 版）。**

| | 4 步 | 8 步 |
|---|---|---|
| FL2VA 说话的学生 | 180 s、15 GiB / 168 s、18 GiB | 275 s、16 GiB / 267 s、17 GiB |
| FL2VA 猫 | 183 s、16 GiB / 176 s、17 GiB | 312 s、15 GiB / 261 s、17 GiB |
| Ref2VA 图像参照 | 189 s、17 GiB / 184 s、17 GiB | 291 s、16 GiB / 280 s、18 GiB |

  - 时间比 GGUF 版长 5~12 s（不同日期的比较）。只有猫的 8 步长 51 s，仅一次，原因未调查。
- **动作。** 6 条均无错误生成了 124 帧。打开的 DiT 是 int8 版的 FL2VA、Ref2VA。看第 10、60、110 帧，人物、猫、毛线无破绽。
- **与 GGUF 版的差异。**
  - 即使同一 seed 也会成为不同的画面（PSNR 12.6~18.9 dB）。与 6 步相同。
  - 闪烁（相邻帧亮度差的平均）int8 版更大。按说话的学生、猫、Ref2VA 的顺序，4 步为 1.83、2.16、2.44（GGUF 1.03、1.12、1.42），8 步为 1.54、1.87、1.95（GGUF 1.24、1.63、1.43）。6 步（A.10、A.11 的输出）也是 1.58、1.84、2.07 对 1.25、1.36、1.30。由于画面（被摄体大小与动作）不同，不能断定是量化的原因。
  - 音量（平均）在说话的学生上比 GGUF 小 2~7 dB，猫（仅环境音）大 8~21 dB。Ref2VA 在 1 dB 以内。
- **判定。** int8 版在 4、8 步也能运行。闪烁值比 GGUF 版大这一点，需要用多个 seed 与完整播放来确认。
- **未确认的事项。** 听音频、完整观看视频、MUSIQ 等画质指标、多个 seed、SSD 流式加载与 M1~M4 模拟下的 4、8 步、视频、音频参照下的 4、8 步。
- **记录。** `h3c/hyperflow-int8-steps-study/`（`runs.log`、`compare.py`、`compare.md`、`compare_steps.jpg`、`README.md`）。
