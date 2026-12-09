# H3MacPi 放大（AI 视频超分辨率）方案

[English](UPSCALE_PLAN.md) | 简体中文 | [繁體中文](UPSCALE_PLAN.zh-HK.md)

本文档是“AI 视频超分辨率”功能的设计与实现方案，该功能用生成的细节放大成品视频。
它把决策、已核实的事实、估算和未决点分开，使实现者（人或 AI）无需猜测即可开始。
2026-10-28 针对 H3MacPi v0.7.1 的 main 编写。

## 背景（本文档为何存在）

- 下一个任务是放大。LightX2V 评审备忘录（2026-10-28）的结论是：
  “不要替换 H3 引擎；在质量方面，构建**一个独立的放大器，采用 SwiftVR 的内存高效 ReAE**；
  在 H3 一侧，单独计算 LoRA 修正，并在需要处改进内存管理。”
- 现有的放大（v0.6.8–0.6.9）止步于 Lanczos / MetalFX / Real-ESRGAN（CNN），无法给出
  “SeedVR2 的生成式纹理”。SeedVR2 本身在 24 GB Mac 上不实用（34 GB 内存，320x240 的 149 帧需 539 s）。
- 本文档的写法使实现者（人或 AI）**可以毫不犹豫地开始实现**，
  并把决策、已核实的事实、估算和未决点分开。

## 决策（2026-10-28）

| 问题 | 决策 |
|---|---|
| 模型 | **两者都设计。** 构建一个“一步式 Wan 家族 VSR 引擎”；先做 SwiftVR，结构上让 FlashVSR-1.1 Tiny 之后可以加入 |
| 文档 | **新的双语对**（`UPSCALE_PLAN.md` / `UPSCALE_PLAN.md`） |
| 备选（用 H3 自身做 re-noise “hires-fix”） | **作为实验阶段纳入** |

---

## §0 如何阅读本文档、前提假设

- 目标仓库：`~/Documents/work/H3MacPi`（MIT）。工作按**每个任务从 main 开一个分支**进行，
  合并后删除（本仓库的工作规则）。提交前检查 `git branch --show-current`。
- 记号：**[已验证]** = 在源码或官方材料中确认，**[估算]** = 计算或推断，**[待定]** = 实现中测量或确认。
- 目标机器：24 GB 的 Apple Silicon 为基线。**M5（MTLGPUFamilyApple10，Metal 4 TensorOps）**走 int8 NAX 路径；
  其他所有（M1–M4）**必须**在 BF16 MPSGraph 路径上工作（较慢）。
- 不使用外部程序（不用 ffmpeg 等）。一切都在应用内运行（与现有放大的约束相同）。
- 权重**不随包分发**。用户在首次使用时从 Hugging Face 获取（显示许可证），应用将其转换为设备端缓存。

## §1 背景、目的、目标

- 目标：在 24 GB Mac 上以实用时间，用生成式细节把成品视频（例如 960x544、24 fps、5–90 s）**放大 2 倍（之后 4 倍）**。
  用户关注的是“SeedVR2 级别的皮肤、头发和纹理”。
- 非目标：替换 H3 生成引擎、训练、移植 SeedVR2。
- **质量目标（首要）：尽可能接近 SeedVR2（3B）的输出。** SeedVR2 本身无法在 24 GB Mac 上运行，因此目标定义为
  “以 SeedVR2 作为质量的黄金参考，把本实现的输出与其对比，缩小差距”（如何测量：§9.5）。
  目标：在同一输入集上，无参考质量指标（MUSIQ / MANIQA / CLIP-IQA，视频用 DOVER）的均值**至少为 SeedVR2-3B 的 95%**，
  闪烁指标不差于 SeedVR2，且在用户的盲测 A/B 中，多数案例“与 SeedVR2 无法区分或相当” [目标值]。
  本 Metal 移植与官方 PyTorch SwiftVR 的差异必须保持在 §9 的一致性容差内（移植不得损失质量）。
- 成功标准（验收；§8 中重复）：
  - 用 §9.5 流程测量质量目标，并把结果（达成／未达成，附带差距分解）记录在文档中。
  - 960x544→1920x1088，124 帧（5.17 s）在 **24 GB M5 上 2 分钟以内 [估算目标]**，峰值 ≤ 10 GiB。
  - 在 24 GB M4 上也能完成（目标 ≤ 6 分钟，峰值 ≤ 14 GiB）。
  - 与 PyTorch 参考的数值一致（容差见 §9）。
  - 加入现有“Enlarge”（放大）UI 作为一个选项；现有四种方法不变。
- 质量与速度的优先级：**始终保留质量优先模式（full attention、BF16、overlap 开启）；只有在测量质量差异后，才把速度模式（MFSWA、int8）设为默认。**

## §2 候选模型调研（2026-10-28）

| 项目 | SwiftVR（首选） | FlashVSR-1.1 Tiny（次选） | （参考）SeedVR2 |
|---|---|---|---|
| 官方 | github H-oliday/SwiftVR、HF H-oliday/SwiftVR、arXiv 2606.09516 | github OpenImagingLab/FlashVSR、HF JunhaoZhuang/FlashVSR-v1.1 | ByteDance-Seed |
| 骨干 | Wan2.2-TI2V-5B（30 层，dim 3072，24 头×128，FFN 14336，输入/输出 48 ch，patch (1,2,2)）**[已验证：transformer/config.json]** | Wan2.1-T2V-1.3B 形状（30 层，dim 1536，12 头×128，FFN 8960，输入/输出 16 ch）**[已验证：Wan2.1-1.3B config；DMD 权重 5.68 GB = 1.42B F32]** | 3B/7B DiT |
| 推理 | **1 步**，t=1000 固定，z_HQ = z_LQ − v **[已验证]** | 1 步，t=1000，流式 KV cache，噪声输入 + LQ 特征相加 **[已验证]** | 多步 |
| 注意力 | MFSWA：16x16 窗口（latent-token 网格），完整时间范围，偶数层不移位／奇数层半窗口移位，窗口钳制，无 mask 的稠密 SDPA **[已验证：官方 transformer.py / LightX2V attention.py]** | 3D 窗口（2,8,8），因果块 mask，**LCSA = 从 Q/K 窗口均值做 top-k 块选择**（局部范围 9/11），需要块稀疏 kernel **[已验证]** | full attention |
| AE | **ReAE** 40.95M 参数，16x 空间，4x 时间，48 ch，TAEHV 家族（带 MemBlock 状态的因果流式）**[已验证：官方 reae.py]** | TCDecoder（TAEHV 家族 [512,256,128,128]，latent 16+768，LQ 像素作为条件拼接）+ LQ_proj_in（Causal_LQ4x_Proj，576 MB） | 3D VAE |
| 权重 | F32 20.0 GB + reae 164 MB + prompt_emb 4.2 MB | 5.68 GB + 0.58 GB + 0.19 GB（Tiny 不需要 Wan2.1_VAE 0.5 GB） | — |
| 许可证 | **SwiftVR Research License（非商业，仅限研究／个人使用；商业使用需书面许可）**。代码为 Apache-2.0。较早的 HF 页面写的是 Apache-2.0，但当前 README 写的是 Research License **[已验证]**。2026-11-01：如附录 A.5 所记录，应用把下载固定到声明为 Apache-2.0 的修订并校验 SHA-256 | **Apache-2.0**（代码与 HF tag） | Apache-2.0 |
| 公开性能 | H100 bf16 1920x1080：Enc 26 ms / DiT 328 ms / Dec 85 ms，24 帧，峰值 29 GB（ReAE 未批处理）**[已验证：论文 Table 5]** | A100 768x1408 ≈17 fps **[已验证]** | H100 1440p 24 帧 17.3 s |
| 4x 之外 | 论文只展示 4x。输入在复原前双线性缩放到目标尺寸，因此**任何倍率（含 2x）在机制上都可能；质量待测 [待定]** | “仅 4x”，输入中心裁剪到 128 的倍数 | — |
| Apple 实现 | 无（MPS 未测试） | WaifuFinder 的 Swift/MLX 转换（BF16 3.5 GB，ROI 在 16 GB Mac 上验证） | mlx-gen（需要 ffmpeg） |

额外候选 **[未调研]**：FlashVSR+（2026-10 发布，github OpenImagingLab/FlashVSR_Plus，arXiv 2610.17552，声称以“Hybrid Attention + RY-DMD”获得更好质量，已发布预训练模型）。在 P1 中检查其许可证、骨干和注意力方案，并决定它是否取代 FlashVSR Tiny 成为第二个后端候选。

**判断**：SwiftVR 在质量、速度和实现简单性上是最强候选（常量条件、无 mask 注意力、小 AE）。
唯一的障碍是许可证 → **不随包分发；用户下载并附非商业声明**（与现有 MiniMax H3 Community License 声明相同的风格）。
FlashVSR Tiny 在许可证上安全，但需要数据相关的块稀疏注意力和 KV cache，因此工作量更大 → 第二阶段。
关于与 SeedVR2 的质量差距，SwiftVR 论文声称“强”无参考质量，但**本调研未获得具体对比数字 [待定]** → 我们自己在 §9.5 测量。

## §3 现有代码地图（实现者先读什么）

| 角色 | 位置 | 要点 |
|---|---|---|
| 放大入口、帧 I/O | `native/H3MacPi/Sources/H3MacPi/VideoUpscale.swift` | `VideoUpscaler` 枚举（rawValue = API 名称与记录值）、`UpscaleFactor` 1.5/2/3/4、**私有 `FrameScaler`**（一帧 BGRA8 → 一帧，同步，无时间状态）、AVAssetReader（32BGRA，Metal 兼容）→ 缩放 → AVAssetWriter（HEVC，质量值），音频和元数据透传，写入隐藏文件并在完成时替换，每 4 帧报告进度，帧间可取消 |
| CNN 超分辨率 | `RealESRGAN.swift` | MPSGraph F16，每个瓦片 `graph.run`（无 executable），瓦片 = 1024 核心 + 上下文，F16 safetensors 加载器 |
| 现有 TAEHV 家族解码器 | `TinyPreviewDecoder.swift` | **与 ReAE 相同的层结构**（Clamp、conv、MemBlock、最近邻 2x、TGrow、pixel shuffle）在 MPSGraph 中。`MPSGraphExecutable` 按形状缓存，仅 GPU 放置（ANE 拒绝 F32） |
| UI | `UpscaleSheet.swift`、`H3MacPi.swift`（Video 菜单）、`ProjectViews.swift`、`ContentView.swift`（进度横幅） | 枚举 `VideoUpscaler.allCases`；通过 `isAvailable` 禁用 |
| HTTP API | `GenerationViewModel+API.swift` | `/api/project/upscale-video`、`/api/upscale-file`、`/api/upscale/cancel`；校验 `upscaler`/`scale` |
| 记录 | `Projects.swift`（`upscaledFrom`、`upscaler`、`upscaledSize`、`upscaleFactor`）、`Continuation.swift`（放大） | 未知 rawValue 回退为 nil／标准 |
| 现有按需下载 | `DenoisePreview.swift`（taeh3 22.7 MB，URLSession）、`ModelDownloader.swift`（可续传、分块，用于超大检查点）、`ModelImportDownload.swift`（`ModelLicenseNotice`） | 大文件下载复用 `ModelDownloader` |
| 引擎 GPU 基础 | `h3_gpu.h/.m`、`h3_shaders.metal`（运行时编译；新 kernel 必须加入 `h3_gpu_create` 的名称列表）、`h3_metal.m` | BF16/int8 linear（NAX `matmul2d`）、MPSGraph SDPA（带 batch 维）、LayerNorm/RMSNorm/GELU、conv3d（channels-last，padding 分开）、`stream_file_*`（F_NOCACHE）、mmap 零拷贝 |
| 驱动 transformer 的示例 | `h3_dit.c` | QKV→SDPA→out、int8 路径、SSD 双缓冲预取 pthread、带指纹的 `h3_attention_cache.c` int8 缓存 |
| 视频写出 | `h3_av_writer.m`（HEVC/H.264，BT.709） | 用于从引擎直接写出 |
| 转换工具 | `tools/convert_realesrgan.py`（仅 numpy，受限 unpickler）、`h3_gguf.c`/`h3_quant.c` | 方针：转换**在设备上用 C 完成**（无法随包分发 Python） |
| 构建 | `Makefile`（`LIB_C`/`LIB_M`）、`native/H3MacPi/Package.swift`、`package_app.sh`、`BUILD.md`（`make test`，无 fixture 时跳过） | |
| 文档 | `TECHNICAL(.ja).md`、`GUIDE(.ja).md`、`API(.ja).md`、`THIRD_PARTY_NOTICES.md`、`SPEEDUP_ROADMAP.md`、`docs/`（站点） | 双语对、标题数匹配、测量状态机、设置与种子 |

## §4 模型规格（实现所需的一切）

### §4.1 SwiftVR DiT（Wan2.2-TI2V-5B 形状）[已验证：diffusers transformer_wan.py、LightX2V swiftvr/model.py、官方 streaming/dit.py]

- 输入潜变量 z：[48, T, H/16, W/16]（ReAE 输出，不缩放）。Patch (1,2,2) → token 数 N = T·(H/32)·(W/32)；
  一个 token 是 192 维线性（Conv3d(48→3072, k=s=(1,2,2)) 即 Linear 192→3072）。
- 条件（**全部为常量**）：timestep = 1000.0。
  `temb = Linear(SiLU(Linear(sinusoidal_256(1000))))`，`block_mod = Linear(SiLU(temb))` → 6×3072。
  文本：`prompt_emb[1,512,4096]` → Linear(4096→3072) → GELU(tanh) → Linear(3072→3072) = context[512,3072]。
- Block（30 层，每层带 `scale_shift_table[1,6,3072]`）：
  1. `shift,scale,gate,c_shift,c_scale,c_gate = scale_shift_table + block_mod`（F32）
  2. `h = LN_noaffine(x)·(1+scale)+shift` → self-attention：q=RMSNorm_h(Wq h)，k=RMSNorm_h(Wk h)，v=Wv h（RMSNorm 是跨头的单个 3072 宽 norm = “rms_norm_across_heads”），3D RoPE（t:44、h:42、w:42 维，θ=10000，交错实数格式），MFSWA，Wo → `x += attn·gate`
  3. `h = LN_affine(x)`（norm2，cross_attn_norm=true）→ cross-attention：q=RMSNorm(Wq h)，k=RMSNorm(Wk ctx)，v=Wv ctx（**K、V 为常量 → 预计算**），Wo → `x += attn`
  4. `h = LN_noaffine(x)·(1+c_scale)+c_shift` → FFN Linear(3072→14336) GELU(tanh) Linear(14336→3072) → `x += ff·c_gate`
- 输出：`LN_noaffine(x)·(1+scale_out)+shift_out`（`scale_shift_table[1,2,3072]+temb`）→ `proj_out` Linear(3072→192) → unpatchify → v [48,T,H/16,W/16]。
- 一步推理：**z_HQ = z_LQ − v**（论文 Eq. 5；LightX2V `latents = model_input - predict(...)`）。无随机性，无种子（确定性）。
- 输入预处理：LQ 视频**双线性缩放到目标尺寸（align_corners=False，无 antialias）** → [0,1] → **右侧和底部零填充到 32 的倍数** → ReAE。输出裁剪到目标尺寸（取偶）。
- MFSWA（潜变量 token 中的窗口 (16,16)，完整时间范围）：
  - 每轴的窗口起点（LightX2V `axis_window_starts`）：若 `size ≤ window` 则为 `{0}`。否则对 k=0..ceil(size/window)+1 取 `starts = clamp(k·window − shift, 0, size−window)`，去重，
    仅当 `starts[i+1] > starts[i−1] + window` 时保留内部起点。shift = 0（偶数层）/ window/2（奇数层）。
  - 例：1920x1088 → 网格 34x60：不移位 H:{0,16,18} W:{0,16,32,44} → 12 个窗口；移位 H:{0,8,18} W:{0,8,24,40,44} → 15 个窗口。窗口长度 = T·256（T=6 时为 1536）。
  - 归属：每个 token 的输出只取自一个窗口。LightX2V 按顺序遍历窗口并覆盖 `owner[idx] = window*len+local`（不移位层为降序，移位层为升序）。
    等价于官方实现（`WanShiftWindow2DInferProcessor`，`prefer_front = not do_shift`）。**在校验框架中确认两种实现一致 [待定]**。
  - 论文 Table 3（1440p）：full attention PSNR 25.86 / MFSWA 25.58 / masked SWA 25.34。**MFSWA 是推理时近似**，因此在内存允许处保留 full attention（稠密 SDPA）作为“高质量”选项。
- RoPE 位置：时间偏移 = `chunk.start // 4`（位置跨分段延续），空间从 0 开始。表按需扩展（LightX2V `ROPE_EXTENSION=256`）。

### §4.2 ReAE [已验证：官方 swiftvr/models/reae.py = LightX2V reae.py]

- 编码器（输入 RGB [0,1]，NTCHW）：`pixel_unshuffle(2)`→12 ch；conv3x3(12→64)+ReLU；TPool(64,2)［对 2 个堆叠帧做 1x1 conv］；conv3x3 s2（无 bias）；MemBlock×3；TPool(64,2)；conv s2；MemBlock×3；TPool(64,1)；conv s2；MemBlock×3；conv3x3(64→48)。16x 空间，4x 时间。
  最后一个分段追加其最后一帧的 3 份拷贝以达到 4k+1（`is_last`）。
- MemBlock(x, past)：`ReLU(conv3(ReLU(conv3(ReLU(conv3(cat_ch[x, past]))))) + skip(x))`，通道匹配时 skip 为恒等。past = **同一块在上一帧的输入**（首帧为零；跨分段作为状态携带）。
- 解码器：Clamp(`tanh(x/3)·3`)；conv(48→512)+ReLU；MemBlock×3(512)；Upsample2x；TGrow(512,1)=1x1 conv；conv(512→256，无 bias)；MemBlock×3(256)；Upsample2x；TGrow(256,2)；conv(256→128)；MemBlock×3(128)；Upsample2x；TGrow(128,2)；conv(128→64)；ReLU；conv(64→12)；`pixel_shuffle(2)`；clamp[0,1]。
  **TGrow(stride 2) = 时间最近邻 ×2 → Conv3d(C→C, kernel (3,1,1), pad (1,0,0), 无 bias)**（与原版 TAEHV 的 1x1 conv 不同；照搬 `TinyPreviewDecoder` 的 `taeh3` TGrow 会出错）。
- `frames_to_trim = 3`：第一个分段的前 3 个输出帧被丢弃。
- 内存节省（LightX2V，精确变换）：(a) TGrow 在空间上逐点，因此**在最近邻空间上采样之前**运行（1/4 的像素）。
  (b) MemBlock/TPool 之外的一切都与帧无关 → 连续层按 `reae_frame_batch_size` 帧批处理，绝不持有所有帧的中间结果。
  (c) 解码器在最后一个 TGrow 之后的层（两个全分辨率 conv + pixel shuffle）拆为“输出层”，按 `output_batch_size` 帧流式处理。
- 分段规则（LightX2V streaming.py）：`clip_len=24`（4 的倍数）；若 frame_count ≤ clip_len+4 则一个分段；
  否则第一个分段为 clip_len+4，之后每段 clip_len，最后一段取剩余。`latent_count=(frames−1)//4+1`。
  输出范围 `[max(0,start−3), start+frames−(last?0:3))`。最后一段缺失的潜变量用上一分段的潜变量前置填充。

### §4.3 FlashVSR-1.1 Tiny（第二阶段，要点）[已验证：diffsynth/pipelines/flashvsr_tiny.py、models/wan_video_dit.py、examples/WanVSR/utils]
- DiT：Wan2.1-1.3B 形状。输入是**噪声**（带种子）；LQ 通过 `Causal_LQ4x_Proj`（PixelShuffle3d(4,8,8)→CausalConv3d(4,3,3) s(2,1,1)×2→Linear(→1536)×layer_num=1）进入，其输出在 block 0 之前相加。
  Cross-attention 的 K/V 由固定提示词预计算（`posi_prompt.pth`、`init_cross_kv`）。timestep 1000，1 步，`x − v`。
- 流式：第一次 6 个潜变量帧，之后每次 2 个；每个块缓存 `kv_ratio=3` 个窗口块的 K/V。
- 注意力：(2,8,8) 窗口划分，带 `local_range` 9/11 的局部块 mask，外加**数据相关的 top-k**（`topk_ratio = sparse_ratio·768·1280/(H·W)`，对 Q/K 窗口均值做 softmax）→ 块稀疏注意力。在 Metal 上可精确实现为“gather 选中的块 → 稠密 SDPA”，但选择因窗口和头而异，gather 量很大 [估算]。
- 解码器：TCDecoder = TAEHV [512,256,128,128]，每个 ReLU 后接“3x3 恒等初始化 conv”，latent 16+768（LQ 像素 PixelShuffle3d(4,8,8) 拼接）。解码后做小波／AdaIN 颜色校正。
- 约束：4x，中心裁剪到 128 的倍数，帧数 8n+1。
- **设计含义**：共享引擎分离 (i) Wan 块（dim/heads/ffn/in_ch 参数化），(ii) TAEHV 家族解码器（由层列表驱动），(iii) 分段流式器（状态携带），(iv) 注意力后端（稠密／窗口 gather／块选择 gather）。

## §5 数学与算法手段（效果及其依据）

1. **一步代数**：`z_HQ = z_LQ − v_θ(z_LQ, t=1)`。无调度器、无随机性，每个分段一次 DiT 前向。
2. **折叠常量条件（提前计算）** [已验证：条件是常量]：
   - 预计算 30 个块 × 6 个调制向量，并把 `(1+scale)`、`shift`、`gate` 保存为 F32 常量（Wan2.2 的时间嵌入 MLP 和文本 MLP 在推理时不再运行）。
   - 预计算每层 cross-attention 的 K、V（已应用 RMSNorm）：30×512×3072×2×2 B ≈ **189 MB BF16**。Cross-attention 只剩下 Q 投影 + 512-key SDPA + Wo（相当于两个 linear，不到总量的 1/8）。
   - LayerNorm → 调制融合进一个 kernel（沿用现有 `adaln*_bf16` 的风格）。
3. **MFSWA 开销**（1920x1088，T=6，N=12,240 token，24 头）[估算：由公式得出]：
   - Full attention：QKᵀ+PV = 2·N²·128·24 MAC ≈ 0.92 TFLOP/层 → 27.6 TFLOP/分段。朴素地物化分数矩阵需要 N²·24·2 B ≈ 7.2 GB。
   - MFSWA：窗口长度 1536，12/15 个窗口 → 0.35/0.43 TFLOP/层 → 约 11.7 TFLOP/分段（**约少 2.4 倍**，内存以窗口长度² 为界）。
     gather 会各复制 Q/K/V 1.5–1.9 倍（≤ 3×23,040×3072×2 B ≈ 425 MB）。
   - Linears：QKV+O 4·3072² + FFN 2·3072·14336 + cross Q,O 2·3072² = 144.7 M MAC/token → **3.54 TFLOP/层，106 TFLOP/分段**。注意力约为 linear 的 1/9（用 MFSWA 时）。
     → 速度的主战场是 **linear（int8 NAX）**；注意力方面，把窗口并行送入 MPSGraph SDPA 的 batch 维就足够了。
4. **按行 int8 量化（NAX 路径）**：现有 `h3_gpu_quantize_weight_int8` / `linear_int8_bf16`（激活在运行中按行量化）。
   形状约束 in%128、out%128：3072 ✓，14336=112·128 ✓，`proj_out` 的 192 ✗ 和 patch_embed 的 in=192 ✗ → 这两个保持 BF16（NAX BF16 需要 in%32、out%64，所以 192 ✓）。
   现有测量：DiT 中的 int8 linear 约为 BF16 的 2 倍；ccv int8 注意力每块 PSNR 52–62 dB。对 SwiftVR，合格线是 **每块 PSNR ≥ 40 dB，最终 RGB 相对 BF16 ≥ 45 dB** [待定：待测量]。
5. **ReAE 的精确省内存变换**：TGrow（逐点）与最近邻空间上采样可交换（严格精确），与帧无关的层按帧批处理，只携带 MemBlock 状态（每个块的最后一帧输入）→ 内存与视频长度无关 O(1)。
6. **预处理的数值一致性**：在 GPU 上重新实现双线性（align_corners=False，无 antialias）。MPSGraph `resize(bilinear, centerResult=YES, alignCorners=NO)` 使用与 OpenCV/TF2 相同的半像素中心 [已验证：SDK 头文件]，因此是候选；若不匹配，则写自定义 Metal kernel。右侧和底部零填充。
7. **RoPE**：按 (t_off, T, H', W') 以 F32 计算 `freqs_cos/sin` 存入 BF16 表，并以交错形式应用（相邻对上的 `x1·cos − x2·sin`、`x1·sin + x2·cos`）。若格式与 H3 的 `rope_text_bf16` 不同，则新 kernel。
8. **零拷贝与 SSD**：权重缓存复用 `h3_gpu_load_bf16`（mmap，M5）/ `stream_file_*`（F_NOCACHE）。int8 常驻约 5 GB，不再重读（在 §6 决定）。
9. **确定性**：SwiftVR 不使用随机性，因此相同输入给出相同输出（可按 `h3_determinism_tests` 的风格测试）。

## §6 引擎设计（C / Metal / NAX / ANE）

### §6.0 设计所依赖的现有引擎事实 [已验证：文件:行]

| 事实 | 位置 |
|---|---|
| 每个 `h3_gpu_create` 都有自己的 `MTLCommandQueue` 和 MPSGraph 缓存 → **两个上下文可以在两个线程上运行** | `h3_gpu.m:344-357` |
| kernel 必须列入 `names` 数组（TensorOps 的在 `tensorOpsEnabled` 分支内） | `h3_gpu.m:437-512` |
| **`h3_gpu_linear_bf16` 只在 `tensorOpsMode==1` 或 H3 形状（7168/5376/21504）时走 NAX 路径** → 3072/9216/14336 会静默落到 MPSGraph。需要新的 setter | `h3_gpu.m:408-413, 3146-3160` |
| NAX BF16 linear：无 bias，rows≥128，in%32，out%64，权重 `[out,in]` | `h3_gpu.m:3161-3163`、`h3_shaders.metal:1165-1195` |
| int8 linear：rows≥128，in%128，out%128，按行 F32 scale，按行动态激活量化（行补齐到 128），BF16 输出，无 bias。K 循环用 `multiply_accumulate` 累加 128 宽瓦片 | `h3_gpu.m:3643-3706`、`h3_shaders.metal:2597-2650` |
| MPSGraph SDPA 图有 `batch` 维，但 BF16 封装固定 batch=1 且要求 q/k/v 元素数相等 | `h3_gpu.m:1623-1700, 1704-1718, 1770-1776` |
| `h3_gpu_layer_norm_bf16` 以 F32 计算 `fma(norm, weight, bias)` → **与 weight=(1+scale)、bias=shift 的调制 LayerNorm 相同** | `h3_shaders.metal:3159-3203` |
| `h3_gelu_bf16` 有 tanh 近似标志（无 bias） | `h3_shaders.metal:3219-3243` |
| 现有 RoPE 是半分割（d 与 d+half 配对）；Wan 是交错（2i, 2i+1）→ **新 kernel** | `h3_shaders.metal:3769-3836` |
| 现有 `mlp_*` 是 SwiGLU 专用 → 不能用于 GELU FFN | `h3_gpu.m:3297-3435` |
| conv3d 是 F32、channels-last、padding 分开、MPSGraph | `h3_gpu.m:2380-2480` |
| `h3_gpu_dequantize` 把原始 F32/F16/BF16/GGUF 字节展开为 BF16/F32（构建器使用） | `h3_gpu.h:169-173` |
| 指纹 = 对分片名称、大小和 mtime 的 FNV-1a，32 B | `h3_weights.c h3_weight_store_fingerprint` |
| 注意力缓存：64 B 头 `H3AC` v3，`.partial` → rename，失败时 unlink | `h3_attention_cache.c:7-23, 54-64, 135-220` |
| `h3_av_reader` 只解码整段视频（无增量读取器）→ 读取使用 Swift 的 AVAssetReader | `h3_av_reader.h` |
| 生成中放大的守卫缺失（反向有）→ VSR 也守卫 `isGenerating` | `GenerationViewModel.swift:785`、`VideoUpscale.swift:546,600,745` |

### §6.1 文件布局

引擎（加入 `Makefile` 的 `LIB_C`/`LIB_M`）：

| 文件 | 角色 |
|---|---|
| `h3_vsr.h` | 公开 C API（§6.2）。在 `h3.h` 末尾 `#include "h3_vsr.h"`（CH3 模块是到 `h3.h` 的单个符号链接，所以其他不变） |
| `h3_vsr.c` | 与模型无关的驱动：`h3_vsr`（权重，DiT 和 ReAE 的两个 `h3_gpu` 上下文）、`h3_vsr_session`（分段计划、携带状态、滞后一分段的流水线、进度／取消）、requirements、`h3_vsr_model_ops` vtable |
| `h3_vsr_chunk.c` | 分段协议（28 / 24 / 4b+1 填充 / trim 3 / overlap）。纯 C，单元测试 |
| `h3_vsr_window.c` | MFSWA 几何（轴起点、窗口列表、gather 索引 `[Nw][Lw]`、归属映射、**仅归属查询类**）、RoPE 表（用 double 计算）、patchify 索引。纯 C，单元测试 |
| `h3_vsr_wan.c` | Wan 块运行器（`h3_vsr_wan_config` 参数化 dim/heads/ffn/text 长度）。SwiftVR=MFSWA，FlashVSR=LCSA（第二阶段）通过相同的 gather/scatter kernel |
| `h3_vsr_reae.c` | TAEHV 家族 CNN 解释器（表驱动层列表：CONV3x3、CONV3x3_S2、MEMBLOCK、TPOOL、TGROW、UP2_FOLDED_CONV、CLAMP、RELU、PIXEL_(UN)SHUFFLE）、MemBlock/TPool 状态携带、按帧批处理。ReAE 编码／解码和（第二阶段）TCDecoder / LQ_proj_in 的表 |
| `h3_vsr_weights.c` | 设备端缓存构建器（`.h3vc`）、加载器、指纹、常量预计算 |
| `h3_vsr_swiftvr.c` / `h3_vsr_flashvsr.c` | 按模型（文件名、config.json、权重名映射、前／后处理、FlashVSR 颜色校正） |
| `h3_gpu.m/.h` 新增 | `h3_gpu_set_nax_generic`、`h3_gpu_sdpa_batched_bf16`、`h3_gpu_conv2d_bf16_mps`（M4）、新 kernel 的分发 |
| `h3_shaders.metal` 新增 | §6.5 的 `h3_vsr_*` kernel（NAX 的在 tensorOps 分支内注册） |
| `tests/test_vsr.c`（始终）、`tests/test_real_vsr.c`（需要权重和 fixture，跳过守卫）、`tests/bench_vsr.c` | §9。Makefile 目标 `h3_vsr_tests`、`h3_real_vsr_test`、`h3_vsr_bench`，以现有 `@if test -f` 跳过模式加入 `test:` |
| `tools/dump_swiftvr_fixture.py` | 仅开发用的 fixture 导出器（torch + 官方仓库） |

Swift：

| 文件 | 变更 |
|---|---|
| `Sources/H3Engine/H3VSR.swift`（新） | `H3VideoSuperResolver`：open/close、`requirements`、`processChunk`、`buildCache`（`H3Engine.swift:710-745` 处 `buildAttentionCache` 桥的副本），复用 `CancelFlag` |
| `VideoUpscale.swift` | 在 `FrameScaler` 旁加入 `private protocol ChunkedFrameScaler`。`PerFrameChunkAdapter`（以分段大小 1 包装现有缩放器）和 `VSRChunkScaler`。`upscale()` 变成 3 阶段流水线（§6.6），**所有方法都经过**（现有的通过适配器，输出逐字节相同）。`VideoUpscaler` 增加 `.swiftVR`（第二阶段 `.flashVSRTiny`）。`UpscaleFactor.fits` 增加来自 `h3_vsr_requirements` 的像素预算 |
| `UpscaleSheet.swift` | 预计时间（`estimated_seconds_per_chunk × chunks`）、“研究／非商业”徽章、权重或缓存缺失时的“准备模型”按钮 |
| `ModelManagerView.swift` / `ModelLibrary.swift` / `ModelDownloader.swift` | 新的“放大模型”区：从 HF 下载（`ModelDownloader`，可续传）、许可证接受（日期存入 `ModelLibrary`）、缓存构建进度、精度选择（M5 = int8 默认／其他 = BF16） |
| `GenerationViewModel+API.swift:68-107` | 仅在可用且已接受时接受 `"upscaler":"swiftVR"`；生成中返回 409 |
| `GenerationViewModel.swift` | VSR 方法也守卫 `isGenerating` |
| `Packaging/{en,ja}.lproj/Localizable.strings` | 新字符串（`check_localizations.sh`） |
| `THIRD_PARTY_NOTICES.md`、`.gitignore`（`*.h3vc`） | SwiftVR（代码 Apache-2.0／权重 Research License，不随包分发）、TAEHV MIT、FlashVSR Apache-2.0 |

### §6.2 公开 C API（`h3_vsr.h`）

```c
typedef struct h3_vsr h3_vsr;                  /* loaded model; reused across videos */
typedef struct h3_vsr_session h3_vsr_session;  /* one video: carries causal state */

typedef enum { H3_VSR_SWIFTVR = 1, H3_VSR_FLASHVSR_TINY = 2 } h3_vsr_kind;
typedef enum { H3_VSR_PRECISION_AUTO = 0, H3_VSR_PRECISION_BF16 = 1, H3_VSR_PRECISION_INT8 = 2 } h3_vsr_precision;
typedef enum { H3_VSR_BGRA8 = 0, H3_VSR_RGB24 = 1 } h3_vsr_pixel_format;

typedef struct {
    h3_vsr_kind kind; char name[64];
    int fixed_factor_x100;            /* 0 = any output size (SwiftVR), 400 = 4x only (FlashVSR) */
    int output_multiple;              /* 32 (SwiftVR: internal pad+crop), 128 (FlashVSR: crop) */
    int min_output_side, max_output_side;
    int first_chunk_frames, chunk_frames;   /* 28, 24 */
    uint64_t weight_bytes_bf16, weight_bytes_int8;
    int int8_supported;               /* h3_gpu_is_m5() */
    char license_id[64];              /* "see H3VSR_PROVENANCE.json": the app records the fetched revision and its declared license */
} h3_vsr_info;
int  h3_vsr_inspect_dir(const char *model_dir, h3_vsr_info *info, char *error, size_t error_size);

/* weight cache */
int  h3_vsr_cache_path(const char *model_dir, h3_vsr_precision p, char *path, size_t size);
int  h3_vsr_cache_matches(const char *cache_path, const char *model_dir);  /* header + fingerprint only */
int  h3_vsr_build_cache(const char *model_dir, const char *cache_path, h3_vsr_precision p,
                        const char *shader_source_path, h3_progress_callback on_progress,
                        void *opaque, char *error, size_t error_size);     /* phase "vsr cache", n/30 */

typedef struct {
    h3_vsr_precision precision;   /* AUTO: INT8 on tensor hardware, BF16 elsewhere */
    const char *cache_path;       /* required; raw F32 safetensors are never run directly */
    const char *shader_source_path;
    int dit_overlap;              /* latents prepended from the previous chunk; 0 = the official restore_video */
    int reae_frame_batch;         /* 0 = auto from memory */
    int reae_separate_queue;      /* 1: ReAE on a second h3_gpu + thread (default 1) */
    int keep_fc2_bf16;            /* quality fallback if int8 FC2 fails parity */
} h3_vsr_open_params;
h3_vsr *h3_vsr_open(const char *model_dir, const h3_vsr_open_params *params,
                    h3_progress_callback on_progress, void *opaque, char *error, size_t error_size);
void    h3_vsr_close(h3_vsr *vsr);

typedef struct {
    int supported; char reason[256];
    uint64_t gpu_bytes, host_bytes;
    double estimated_seconds_per_chunk;   /* bench calibration scaled by token count */
    int tokens_per_chunk, windows_even, windows_odd;
} h3_vsr_requirements;
int h3_vsr_check_requirements(const h3_vsr *vsr, int in_w, int in_h, int out_w, int out_h, h3_vsr_requirements *out);

h3_vsr_session *h3_vsr_session_open(h3_vsr *vsr, int in_w, int in_h, int out_w, int out_h,
                                    int total_frames /* 0 = unknown */, char *error, size_t error_size);
int  h3_vsr_session_next_chunk_frames(const h3_vsr_session *s);   /* 28, then 24 */

typedef struct { const uint8_t *pixels; int width, height, stride_bytes; h3_vsr_pixel_format format; } h3_vsr_image;
typedef struct { uint8_t *pixels; int width, height, stride_bytes; h3_vsr_pixel_format format; } h3_vsr_image_out;

/* Feeds one input chunk and writes 0..N finished output frames (in order, one-chunk lag;
 * is_last flushes everything so total out == total in). Progress phases: "vsr encode",
 * "vsr dit" (block/30), "vsr decode". A non-zero callback return or *cancel stops at the next
 * block/phase boundary (error "vsr cancelled"). */
int  h3_vsr_session_process(h3_vsr_session *s, const h3_vsr_image *in, int in_frames, int is_last,
                            h3_vsr_image_out *out, int out_capacity, int *out_frames,
                            h3_progress_callback on_progress, void *opaque,
                            const volatile int *cancel_requested, char *error, size_t error_size);
int  h3_vsr_session_pending_frames(const h3_vsr_session *s);
void h3_vsr_session_close(h3_vsr_session *s);
int  h3_vsr_get_stats(const h3_vsr *vsr, double *dit_seconds, double *reae_seconds, uint64_t *peak_live_bytes);
```

输出计数规则（SwiftVR）：第 1 次调用（输入 28 帧）→ 输出 0；第 2 次调用（输入 24）→ 分段 1 的 25 帧；之后每次 24；`is_last` → 上一分段的剩余部分加最后一个分段（内部填充到 4b+1，3 份编码器拷贝，解码 4b+4，裁剪到真实数量）。

### §6.3 权重流水线（设备端转换与缓存）

- 输入：`reae.safetensors`（**F32，128 个张量** [已验证：头部]）、`prompt_embedding.safetensors`（`prompt_emb` **BF16 [1,512,4096]** [已验证]）、`transformer/diffusion_pytorch_model.safetensors`（**F32，825 个张量，每个 linear 都有 bias，存在 `attn1/attn2.norm_q/norm_k.weight [3072]`** [已验证：头部]）、`transformer/config.json`。
- `h3_vsr_build_cache` 的形状与 `h3_build_attention_cache` 相同（自己的 `h3_gpu`、`h3_weight_store`、按块进度、`.partial`→rename、失败时 unlink）。每个张量：`stream_file_i8`（原始 F32 配 F_NOCACHE）→ `h3_gpu_dequantize(F32→BF16)`（Q、K、V 读入连续行范围并融合为 `[9216,3072]`）→ int8 时 `quantize_weight_int8` → 读回并 `fwrite`。读 20 GB 占主导 → **1–2 分钟 [估算]**，峰值 RSS 几百 MB。
- 每个张量的精度：

| 张量 | 存储为 | 原因 |
|---|---|---|
| `attn1.to_{q,k,v}` 融合 `[9216,3072]`、`attn1.to_out.0`、`attn2.to_q`、`attn2.to_out.0`、`ffn.net.0.proj [14336,3072]`、`ffn.net.2 [3072,14336]` | int8 按行 + F32 scale（M5）／BF16（M4、质量模式） | 3072=24·128、9216=72·128、14336=112·128 满足 int8 约束 |
| 所有 linear bias | F32 | 在 F32 epilogue 中相加 |
| `attn1/attn2.norm_q/norm_k.weight` | F32 | 跨头 RMSNorm |
| `norm2.weight/bias` | F32（+BF16 副本） | cross-attention 前的 affine LN |
| `blocks.b.mod` = `scale_shift_table[6,3072] + time_proj` [6,D]（原始 shift、scale、gate、c_shift、c_scale、c_gate；`(1+scale)` 在加载时构成） | F32 | t=1000 固定 |
| `attn2.to_k/to_v` 不存储；改为 **`K2_b = RMSNorm_k(ctx·Wk+bk)`、`V2_b = ctx·Wv+bv` `[512,3072]`** | BF16 | 固定提示词。每层 6.3 MB，共 189 MB |
| `patch_embedding [3072,48,1,2,2]` → `[3072,192]` + bias | BF16 + F32 | |
| `norm_out` 调制（`scale_shift_table[2,3072]+temb`） | F32 | |
| `proj_out [192,3072]` + bias | BF16 + F32（bias 折入 unpatchify） | |
| 条件嵌入器（time 256→3072→3072，time_proj 3072→18432，text 4096→3072→3072） | **不存储**；构建时在 CPU 上用 double/F32 求值一次 | 其输出即上述常量 |
| ReAE 40.95M | **不在缓存中**：加载时从 `reae.safetensors`（F32，164 MB）读取并转换为所需精度；头部只记录其指纹 | 小到可以跳过转换；F32 质量模式仍可能 |

- 常量求值（CPU，构建时）：`temb = L2(SiLU(L1(sinusoidal_256(1000.0))))`（diffusers `get_timestep_embedding(flip_sin_to_cos=True, downscale_freq_shift=0)`），`time_proj = L(SiLU(temb))`→6×3072，`mod_b = scale_shift_table_b + time_proj`，`ctx = L(GELU_tanh(L(prompt_emb)))`，`K2_b/V2_b`。**在校验框架中匹配 block 0 来确定 attn2 是否应用 norm_q/norm_k。**
- 缓存格式 `swiftvr-dit-{int8|bf16}.h3vc`（在模型目录旁，像 `.h3ac` 一样被 gitignore）：128 B 头 `{magic "H3VC", version, model_kind, precision, blocks, dim, ffn, heads, head_dim, text_tokens, patch_in, latent_channels, fingerprint[32] (transformer/), reae_fingerprint[32] (reae+prompt), table_offset, table_count}`，名称表 `{name[96], dtype, rows, cols, offset, bytes}`（64 B 对齐，使 `stream_file_*` 可直接 pread），然后按块顺序的负载。名称表让同一格式容纳两个模型。
- 大小：每块 144.7M 参数 → int8 ≈ 30×(144.7+0.13+6.3+0.3) MB ≈ **4.55 GB**，BF16 ≈ **8.9 GB**，ReAE 82 MB。成功构建后可删除 20.2 GB 下载（“删除原始文件”，默认：保留）。
- 常驻与 SSD：**在所有目标上默认常驻**。M5 int8：4.6 GB + DiT 激活 ≈1.8 GB + ReAE ≈2 GB + host 0.6 GB + MPS scratch ≈1 GB ≈ **10 GB**。M4 BF16 ≈ **14.3 GB**。SSD 双槽（`h3_dit.c:894-980`）是之后为 16 GB 机器增加的（API 留有空间）。用 pread 读 4.6 GB ≈ 2–3 s。

### §6.4 每分段计算（960×544 → 1920×1088，24 帧，T=6）[估算：由公式得出]

- 几何：输出 1920×1088（32 的倍数，无填充）→ 潜变量 120×68×48 → token 网格 W=60、H=34 → 每个潜变量帧 2040 → **N = 12,240**（第一个分段 T=7 → 14,280）。
- 窗口：H=34 偶数层 `{0,16,18}`，奇数层 `{0,8,18}`；W=60 偶数层 `{0,16,32,44}`，奇数层 `{0,8,24,40,44}` → **Nw = 12 / 15，Lw = 1536**。gather 行数 18,432（1.51N）/ 23,040（1.88N）。归属宽度：偶数层 h 16/16/2，w 16/16/16/12；奇数层 h 8/10/16，w 8/16/16/4/16。
- 每块 FLOPs：QKV 0.693 T，out 0.231 T，attn2 q 0.231 T，attn2 out 0.231 T，FFN 2.156 T → **linear 3.54 TFLOP**。Self-attention：完整窗口 0.348/0.435 T，**仅归属查询（精确）0.231 T**，稠密则为 1.84 T。Cross-attention 0.077 T。Gather/scatter ≈0.65 GB，逐元素 ≈0.8 GB。块 ≈3.85 TFLOP，**分段 ≈116 TFLOP**（与 H100 的 328 ms ⇔ 353 TFLOP/s 一致）。
- ReAE 每分段：编码器 ≈1.9 T，解码器朴素 15.0 T → **上采样折叠后 12.4 T**。总计 ≈**14.5 TFLOP**（DiT 的 12.5%）。
- 时间（假设：NAX BF16 实测 14 TFLOP/s，int8 ≈ 2× [需 benchmark]，MPSGraph SDPA 11 TFLOP/s，NAX tapconv ≈10 TFLOP/s，M4 Pro MPSGraph ≈6 TFLOP/s 且 F16 conv ≈5 TFLOP/s **[未测量]**）：

| | 块 | DiT×30 | ReAE | **中间分段** | 5 s / 124 帧（6 个分段：28+4×24+1） | 60 s / 1440 帧（60 个分段） |
|---|---|---|---|---|---|---|
| M5 int8 | 127 lin + 21 attn + 7 cross + 10 ≈ 165 ms | 5.0 s | 1.45 s | **≈6.5 s** | ≈34 s | ≈6.5 min |
| M5 BF16 | ≈291 ms | 8.7 s | 1.45 s | ≈10.2 s | ≈53 s | ≈10 min |
| M4 Pro BF16 | ≈670 ms | 20 s | 2.9 s | ≈23 s | ≈2 min | ≈23 min |
| M4 基础款 BF16 | ≈1.1 s | 34 s | 4.8 s | ≈39 s | ≈3.3 min | ≈40 min |

- 峰值内存：权重 4.6/8.9 GB，DiT 激活 ≈1.8 GB（hidden 75 MB，qkv 226 MB，gather 3×142 MB，FFN 中间 351 MB，int8 scratch 176 MB），ReAE ≈1.5–2 GB，host 0.6 GB，MPS scratch ≈1 GB → **≈10 GB（int8）/ ≈14.3 GB（BF16）**。`h3_vsr_requirements` 的系数：每 token ≈150 KB + 每输出像素 ≈1 KB + 权重（由 `h3_gpu_stats.peak_live_bytes` 校准）。在 24 GB 机器上拒绝超过 ≈4.5 M 像素的输出（UI 把倍率置灰）。

### §6.5 kernel 计划

**原样复用**：`h3_gpu_linear_int8_bf16`（块的 5 个 linear）、`h3_gpu_linear_bf16`（BF16 路径；patch_embed 192→3072 有 bias 且 in<256，因此走 16×16 瓦片 kernel，14 GFLOP，可接受；`proj_out` 走 NAX）、`h3_gpu_quantize_weight_int8`、`h3_gpu_layer_norm_bf16`（norm1/norm3 用 weight=(1+scale)、bias=shift；norm2 为 affine）、`h3_gpu_copy_bf16`（MemBlock 状态）、`h3_gpu_dequantize`、`stream_file_*`、`h3_weight_store_*`、`begin/continue/submit`、`h3_gpu_stats`。

**小幅泛化**：
- `void h3_gpu_set_nax_generic(h3_gpu*, int on)` —— 对任何满足 in%32/out%64/rows≥128/无 bias 的形状令 `naxShape` 为真（`h3_gpu.m:3151`）。
- `int h3_gpu_sdpa_batched_bf16(gpu, out, q, k, v, batch, q_len, kv_len, heads, head_dim, scale)` —— 在现有 `h3_gpu_sdpa_graph` 中加入 `kv_sequence`（K/V 占位符 `[batch, kv_len, heads, head_dim]`，kv_len 进入缓存键）。由 MFSWA（batch=Nw 或归属类）、cross-attention（batch 1，kv 512）和 FlashVSR 的 top-k gather 共享。
- `h3_gpu_conv2d_bf16_mps(...)` NHWC MPSGraph conv，显式 padding（M4 路径）。若 MPSGraph 拒绝 BF16 卷积，在图内转换为 F16（在 `h3_gpu_create` 中探测一次）。

**新 kernel**（全部为 `h3_vsr_*`，F32 数学，BF16 存储；每个都在 `tests/test_vsr.c` 中有 CPU double 参考）：
1. `h3_vsr_bilinear_up_to_unshuffled_bf16`（BGRA8 → 双线性 `src=(dst+0.5)·scale−0.5` 钳制，无 antialias → /255 → 右侧／底部零填充到 32 的倍数 → pixel_unshuffle(2) 通道顺序 (c,ph,pw) → `[T, Hp/2, Wp/2, 12]`）。MPSGraph `resize(bilinear, centerResult=YES, alignCorners=NO)` 使用与 OpenCV/TF2 相同的半像素中心 [已验证：SDK 头文件]，是一个替代方案，但把整个预处理融合进一个 kernel 更快。
2. `h3_vsr_shuffle_to_pixels`（clamp[0,1] → ×255 → 截断（参考）或舍入（选项）→ BGRA8/RGB24，裁剪）。
3. **`h3_vsr_tapconv_bf16_nax`（M5）—— 通用的 tap 累加 matmul2d kernel**：`out[rows,Cout] = epi(Σ_tap X[row+off_tap,:]·W_tapᵀ (+ Σ Past[...]·W2_tapᵀ) + bias)`，参数 `{rows, Cin, Cout, taps, offsets[16], relu, residual_ptr, k_split}`。与 `h3_linear_int8_nax_r128`（`h3_shaders.metal:2597-2650`）相同的 `multiply_accumulate`，但作用于 bfloat。输入位于零填充的 channels-last `[(T), H+2, W+2, C]` 布局（一个 tap = 一个常量行偏移）。用途：3×3 conv（9 个 tap）、MemBlock 的第一个 conv 而无需物化 `cat[x,past]`（K 拆分：对 x 的 9 个 tap 用 `W[:, :C]`，对 past 的 9 个 tap 用 `W[:, C:]`）、1×1、TPool（帧对上的 2 个 tap，权重 `[C,2C]` 拆分）、TGrow conv3d(3,1,1)（±1 帧处的 3 个 tap）、stride-2 3×3 作为 space-to-depth(2) + 2×2 tap（K=16C，+0.2 T/分段）、**Upsample2×→conv3×3 折叠**（4 个相位 kernel = 2×2 tap，带 `4·Cout` 输出 + depth-to-space；精确，因为最近邻上采样可交换；相位权重是加载时以 F32 形成的 tap 和）。通道补齐 Cin 12→32，Cout 12/48→64。
4. `h3_vsr_s2d_bf16`/`h3_vsr_d2s_bf16`、`h3_vsr_clamp_tanh_bf16`、`h3_vsr_pad_copy_bf16`。
5. `h3_vsr_patchify_bf16`（`[T,68,120,48] → [N,192]`，顺序 (c,ph,pw)）、`h3_vsr_unpatchify_sub_f32`（`z_hq = z_lq − (v + b_proj_out)` 到 F32 潜变量）。
6. `h3_vsr_qk_rms_inverse_bf16`（`qkv [N,9216]`，bq、bk → `inv[N,2]`）和 `h3_vsr_window_gather_qkv_bf16`（融合 bias + 跨头 RMSNorm + **交错 RoPE**（22 个 t 对、21 个 h、21 个 w）+ gather → `Qg[rows_q,24,128]`、`Kg/Vg[rows_kv,24,128]`）。
7. `h3_vsr_window_scatter_bf16`（`Og[rows,3072]` → `O[N,3072]`，归属／置换）。
8. `h3_vsr_bias_gate_add_bf16`（`x += (y+b)⊙g`，g 为 NULL 表示 1）、`h3_vsr_gelu_bias_bf16`、`h3_vsr_bias_rms_bf16`（attn2 q）。
9. 第二阶段融合：`h3_vsr_gelu_bias_quantize_int8`、`h3_vsr_layer_norm_mod_quantize_int8`（各节省一次 351 MB / 75 MB 的读写）。

**精确算法手段——仅归属查询**：每个输出 token 只从一个窗口读取，因此非归属位置上的查询会被丢弃。每窗口只 gather 归属的查询行（K/V 仍为完整窗口）使 Σowned = N，两种奇偶性的注意力 FLOPs 均为 0.231 T/块（相对完整窗口 −33%/−47%），且输出已经连续（scatter 变成置换）。窗口按归属行数分组（偶数层 4 类 {1536,1152,192,144}，奇数层 7 类），每类一次 `h3_gpu_sdpa_batched_bf16` 调用。**先做完整窗口版本以保证一致性，再做仅归属版本。**

**RoPE 偏移手段**：当 `dit_overlap=0` 时，self-attention 局限于分段内，RoPE 只依赖相对位置，因此时间偏移抵消 → 每个分段 `t_off=0`（每个形状类一张 6.3 MB 表）。长视频的 `rope_max_seq_len=1024` 顾虑也随之消失。在校验框架中验证 t_off 0 与 6 的 block 0 一致到 ≥60 dB。

**每块算子序列（SwiftVR）**：LN(norm1-mod) → int8 QKV → rms_inverse → gather(bias, norm, RoPE) → 批量 SDPA → scatter → int8 out → bias_gate_add(gate_msa) → LN(norm2 affine) → int8 q2 → bias_rms → cross SDPA(K2,V2) → int8 out2 → bias_gate_add(gate NULL) → LN(norm3-mod) → int8 fc1 → gelu_bias → int8 fc2 → bias_gate_add(c_gate)。最后：LN(norm_out-mod) → NAX BF16 proj_out → unpatchify_sub。每隔几个块 `h3_gpu_continue`，块间检查取消。

### §6.6 流水线与取消

Swift（`VideoUpscale.upscale` 变成 3 个阶段；现有方法经 `PerFrameChunkAdapter`（分段 1）走同一路径）：
1. **读取器**（`h3c.vsr.read`）：AVAssetReader BGRA8 帧，按 `h3_vsr_session_next_chunk_frames` 分组并附带 PTS，放入深度 2 的有界队列。
2. **引擎**（`h3c.vsr.engine`，串行）：锁定输入 `CVPixelBuffer` 并调用 `h3_vsr_session_process`；输出是适配器池中的 `CVPixelBuffer`。输出 + PTS 按 FIFO（与输入 1:1）进入写出队列。
3. **写出器**：现有 `pump(videoInput)` 取出完成的帧并追加。音频泵、暂存、替换、元数据和变换不变。

引擎内部，线程 A 拥有 DiT 的 `h3_gpu`，线程 B 拥有 ReAE 的（`reae_separate_queue`）。`process(k)`：B 编码 k → A 运行 DiT k，同时 B 解码 k−1 → 返回分段 k−1 的帧（滞后一分段，`is_last` 冲刷）。MemBlock/TPool 状态在 B 上，因此因果性自然保持。**诚实的预期**：GPU 是单一共享资源，因此跑两个队列隐藏的是 CPU 侧编码／上传延迟，并让 ReAE 的小 kernel 填补 DiT 的空泡（ReAE 时间的 10–30% [估算]）；每分段的下限是 GPU 时间之和。
取消：`cancel_requested` 在 DiT 块和阶段之间检查（`h3_dit.c` 的 `stop_if_cancelled` 风格），两个线程读同一标志，`process` 返回 0 并附“vsr cancelled”。Swift 停止写出器并删除暂存文件（同今天）。进度 = (frames_done + chunk_frames·block/30)/expected。

### §6.7 Neural Engine（Core ML）上的 ReAE —— go/no-go 规则

- 预期效果：把 ReAE 的 GPU 时间（M5 int8 下每分段 6.5 s 中的 ≈1.45 s ⇒ 最多 −22%，M4 Pro 上 −13%）移到 ANE，与 DiT 并行。
- 机制（若 GO）：权重不能重新分发，因此按分辨率类发布一个**无权重 `.mlpackage` 模板**（开发时用 coremltools 从 Apache-2.0 架构构建，权重以 `BLOBFILE` 引用），在设备上从 `reae.safetensors` 写出 `weights/weight.bin`（coremltools `blob_writer` 格式），并用 `MLModel.compileModel(at:)` 编译 [已验证：SDK]。MemBlock/TPool 状态作为模型输入／输出（或 `MLState` [已验证：macOS 15 SDK]），F16，静态形状。
- 决策（承诺前测量）：在开发机上用 coremltools 构建一个 stage-3 MemBlock（480×272×128，12 帧，F16）并在 M5 上测量。**GO 当且仅当**外推的完整 ReAE ANE 每分段耗时 ≤ 0.8 × DiT 时间（完全隐藏）**且**其输出相对 F32 的 PSNR ≥ 45 dB **且**输入／输出拷贝不超过其运行时的 20%。
- v1 默认：**NO-GO**（以 GPU NAX tapconv（M5）／MPSGraph（M4）发布；ANE 是 P7 实验）。

## §7 应用集成

- 给 `VideoUpscaler` 加入 **`.swiftVR`**（显示名建议：“AI 超分辨率（SwiftVR，非商业）”）。`isAvailable` = 转换后的缓存存在 ∧ Metal 可用。
  为 FlashVSR Tiny 保留 `.flashVSRTiny`（第二阶段）。
- **新协议 `ChunkedFrameScaler`**（与 `FrameScaler` 并列，§6.1/§6.6）：`func chunkFrames() -> Int`、
  `func process(_ frames: [CVPixelBuffer], isLast: Bool, into pool: CVPixelBufferPool) throws -> [CVPixelBuffer]`。
  现有四种方法经 `PerFrameChunkAdapter`（分段 1）走同一 3 阶段流水线，输出保持逐字节相同。
  输出按 PTS 顺序，每个输入一个输出（滞后一分段，由 `isLast` 冲刷）。进度来自引擎回调的每块报告；在块边界加 `cancel_requested` 处取消。
- 倍率：保留当前 1.5/2/3/4 约定。SwiftVR 在任何倍率下都能工作，因为它在复原前把输入双线性缩放到目标尺寸，但**首个版本只推荐 2x**（4x 及以上先测量时间和质量；给 `UpscaleSheet` 增加禁用不支持倍率的方式）。
- 权重获取 UI：Enlarge 面板中的 SwiftVR 行获得“下载模型（约 20.2 GB → 转换后约 5.3 GB [int8] / 10.3 GB [BF16]）”按钮，
  以及 `ModelLicenseNotice` 风格的声明（Research License、非商业、HF 链接）。通过 `ModelDownloader` 下载（可续传）。
  转换在引擎的 C 代码中逐张量运行（峰值 RSS < 2 GiB [目标]）；F32 原始文件之后删除（若设置要求则保留）。位置 `~/Library/Application Support/H3MacPi/Upscalers/SwiftVR/`。
- 记录：`upscaler="swiftVR"`、`upscaledSize`、新的 `upscalerModelVersion`（缓存指纹）。
- API：把 `swiftVR` 加入 `upscaler`（更新 `API(.ja).md`）。未下载时返回 400 并附原因。
- 文档：`GUIDE(.ja).md` 中“事后放大”一项、`TECHNICAL(.ja).md` 中“AI 超分辨率”一节、`THIRD_PARTY_NOTICES.md` 中的 SwiftVR（Apache-2.0 代码的署名；权重不随包分发，因此许可证在下载时显示）、站点 `guide.html` 表格中的一行、更新 `website-facts.md`。
- 放大副本的续作保持可用（只是记录的 `upscaler` 字符串多一个值）。

## §8 实现阶段与验收标准

| 阶段 | 内容 | 完成条件（测量并记录） |
|---|---|---|
| P0 文档 | 把本方案作为 `UPSCALE_PLAN(.ja).md` 加入（分支 `upscale-plan`） | 已合并 |
| P1 参考数据 | 在临时 venv 中于 CPU/MPS 上用小输入（8 帧 256x256 → 512x512）运行官方 SwiftVR，并把 §9 的检查点和常量导出为 safetensors（`tools/dump_swiftvr_fixture.py`；Python 仅开发用）。同一脚本还写出窗口起点和归属规则 | dump 集与 README |
| P2 权重转换 | `h3_vsr_weights.c` + CLI `build_vsr_cache`：F32 safetensors → `.h3vc`（BF16 / int8 按行、F32 常量、cross K/V、融合 QKV、指纹）。`h3_gpu_set_nax_generic` 也在此 | 记录转换时间与大小，重新加载匹配，`test_vsr` 的 host 部分 |
| P3 ReAE | `h3_vsr_reae.c` + tapconv NAX kernel + MPSGraph 路径（状态携带、按帧批处理、TGrow 提前、上采样折叠） | ReAE 潜变量相对参考 ≥ 40 dB（BF16），解码 RGB ≥ 38 dB；两条路径一致 |
| P4 DiT | `h3_vsr_wan.c` + `h3_vsr_window.c`：完整窗口 MFSWA → 仅归属，BF16 → int8，常量条件，cross-attention，RoPE（验证 t_off=0） | block 0 ≥ 40 dB，最终潜变量 ≥ 36/33 dB，RGB ≥ 38/35 dB（BF16/int8）；记录与稠密注意力的差异。真实权重（附录 A.1）：v 相对官方 float32 运行 60.0 dB bf16 / 51.3 dB int8（MFSWA），60.4 / 51.7 dB 稠密 |
| P5 流式器 | `h3_vsr_chunk.c`/`h3_vsr.c`：分段、状态、最后分段前置填充、预处理与裁剪、两个上下文并行、取消 | 124 帧端到端相对参考的完整输出 ≥ 35 dB；M5/M4 上的时间与峰值内存表（`bench_vsr`）。真实权重：57 帧 384x272 -> 768x544 的 8 位输出与官方运行一致于 51.2 dB bf16 / 49.3 dB int8，计数匹配 |
| P5.5 质量评估 | §9.5：评估集、SeedVR2 参考输出（≥64 GB Mac 或云）、指标脚本、为本实现的每个变体填表、盲测 A/B | 记录相对 SeedVR2 的达成比例（§1 的 95%），并选择“质量”和“速度”模式的默认值 |
| P6 应用 | `ChunkedFrameScaler` 与 3 阶段流水线、**质量／速度模式切换（full attention、精度、overlap）**、`.swiftVR`、下载／接受／转换 UI、API、记录、文档、本地化、`isGenerating` 守卫 | 现有四种方法逐字节相同且不变；新方法从项目和文件两个入口以及续作都能工作。真实权重：重建的应用于 2026-10-29 通过 `POST /api/upscale-file`（swiftVR，2x）在约 30 s 内把 512x512、39 帧的片段放大为 1024x1024 HEVC（声音保留）；SwiftVR 设置面板本身未逐项点击 |
| P7 优化 | 进行中（附录 A.2：ReAE 卷积移到 TensorOps，1080p 中间分段 17.6 s -> 9.6 s） | `h3_vsr_tapconv_bf16_nax`、`h3_vsr_reae.c`、`tests/bench_vsr.c` | `tests/test_vsr_tapconv.c`、`tests/test_vsr_reae.c` 的 TensorOps 部分、真实权重 56 到 60 dB |
| P8 FlashVSR Tiny | 共享引擎上的第二个后端（LQ_proj_in、KV cache、块选择注意力、TCDecoder、颜色校正） | 相同的一致性与速度表 |
| PX 门控实验 | 用 H3 自身重新生成（Open-H3-Regenerate-2K，§11：起始潜变量 API → 潜变量放大器 → 现有 LoRA 叠加 → 在 1344×768 上与 SwiftVR 做 A/B） | §11.3 的 A/B 表与记录的决策 |

各阶段可以是独立分支（P2/P3/P4 依赖 P1 的 dump）。

## §9 验证方案

- **Fixture**（本地，在 `misc/fixtures/` 下被 gitignore；源自受许可的权重，因此绝不分发）：`tools/dump_swiftvr_fixture.py` 对 8 帧 256×256（bf16 和 f32）运行官方流水线，并保存
  `x.lq_rgb`、`reae.z_lq`、`dit.block0_out`（还有 t_off=6 变体）、`dit.final_latent`、`z_hq`、`rgb_out`，以及常量（`temb`、`mod[30,6,3072]`、`context`、`K2_0`、`V2_0`）为 safetensors。
- **`tests/test_real_vsr.c`**（跳过守卫）：每个检查点的 PSNR / 相对 RMS。合格线 [目标，测量后修订]：常量相对 f32 ≥ 60 dB；ReAE 潜变量 ≥ 40 dB（BF16）；block 0 ≥ 40 dB（BF16 和 int8）；最终潜变量 BF16 ≥ 36 dB / int8 ≥ 33 dB；解码 RGB BF16 ≥ 38 dB / int8 ≥ 35 dB（相对 bf16 参考），每通道平均偏差 < 0.5/255；t_off 0 与 6 ≥ 60 dB。若 int8 FC2 不达标，`keep_fc2_bf16` 成为默认。
- **`tests/test_vsr.c`**（始终在 `make test` 中）：host —— 轴起点复现 `{0,16,18} {0,8,18} {0,16,32,44} {0,8,24,40,44}`，每个 token 恰好被一个包含它的窗口归属一次，归属类之和等于 N，1…200 帧的分段计划之和等于总数，RoPE 表相对 double，patchify 往返，折叠权重等价；GPU —— §6.5 的每个 kernel 相对 CPU double，批量 SDPA 相对循环 `h3_gpu_sdpa_bf16`（相对 1e-2），cross SDPA 相对 CPU，确定性（两次运行逐位相同）。
- **`tests/bench_vsr.c`**：真实形状的合成权重，打印 ms/块和 ms/分段，替换 §6.4 的估算和 UI 的 `estimated_seconds_per_chunk`。
  原则：绝不只看数字判断；把两个输出的全分辨率帧并排比较。
- **质量（保真度）**：在现有对比中加入 SwiftVR 列（半尺寸副本 → 2x → 与原片比较；PSNR/SSIM/细节／闪烁）。在 3 个生成场景（类实拍、类动画、人物）上目视检查。

### §9.5 接近 SeedVR2 的质量方案

1. **评估集**（`misc/quality/set-v1/`，gitignore）：6 个 H3MacPi 视频（960x544 和 672x384；类实拍人物／类动画／风景／暗场景／毛皮／文字，每个 2–5 s）+ 2 个真实视频（1080p 缩小到 540p，因此原片即真值）。把种子、提示词和设置记录在清单中。
2. **SeedVR2 参考输出**（开发期间一次）：它无法在 24 GB 机器上运行，因此要么 **(a) 在 ≥64 GB 的 Mac 上用 mlx-gen（SeedVR2-3B，Apache-2.0）**，要么 **(b) 在租用的云 GPU（A100/H100 数小时）上运行官方 SeedVR2-3B**，对整个集合以 2x 生成，保存在 `misc/quality/seedvr2/`。记录设置（分辨率、步数、种子、tiling、颜色校正）。
   若两者都不可行，用 SwiftVR 和 FlashVSR 论文中的 SeedVR2 对比值作为临时基线，标记为 **[待定]**。
3. **对比系统**：SeedVR2-3B（基线）／官方 SwiftVR（PyTorch，bf16）／本实现（BF16 full attention、BF16 MFSWA、int8 MFSWA、overlap 0/1、直接 2x vs 4x→Lanczos 1/2）／Real-ESRGAN General／Lanczos。
4. **指标**（仅开发用 Python，`tools/quality/`）：无参考 MUSIQ、MANIQA、CLIP-IQA（pyiqa），视频用 DOVER；时间一致性 = 相邻帧形变误差（RAFT 光流）和现有闪烁指标；2 个真实视频相对真值的 PSNR/SSIM/LPIPS；**与 SeedVR2 输出的距离** = LPIPS / DISTS（两者都是生成式，因此 PSNR 仅供参考）。
5. **目视**：3 张全分辨率静帧和一个 2 秒循环并排，由用户盲测 A/B（SeedVR2 vs 本实现），按 5 项评分：皮肤、头发、毛皮、文字、暗部。
6. **质量杠杆，按评估顺序**（出现差距时该动什么）：
   1. **Full attention（稠密 SDPA）**：论文 Table 3 显示 full attention 比 MFSWA 高 +0.28 dB PSNR 且 LPIPS 更好。M5 上每分段 +≈4.4 s（每层 1.84 vs 0.23 TFLOP）；MPSGraph 的融合 SDPA 不物化分数矩阵 [已验证：现有 h3_gpu_sdpa 的用法]。“质量”模式的默认候选。
   2. **精度**：int8 → 仅 FC2 用 BF16 → 全部 BF16。用每块 PSNR 和最终指标共同判断。
   3. **`dit_overlap=1`**（官方流的默认）：分段边界处闪烁更少。
   4. **2x 怎么做**：直接在 2x 目标上生成 vs 在接近训练的 4x 上生成再用 Lanczos 缩 1/2（Real-ESRGAN 在此已用的方法）。比较纹理和时间。
   5. ReAE 用 F32 运行（解码器色调精度）。
   6. 输入预处理：谨慎尝试 bicubic / Lanczos 替代双线性，因为它偏离训练分布。
   7. 为第二后端（FlashVSR Tiny 或 FlashVSR+）填同一张表，把最接近 SeedVR2 的设为默认。
7. **记录**：结果表放入 `UPSCALE_PLAN(.ja).md` 的附录，风格同 `SPEEDUP_ROADMAP.md`（机器、设置、种子、日期）。

## §10 性能与内存估算（摘要）[估算]

细节见 §6.4。简言之：960x544→1920x1088、24 帧分段时 **M5 int8 每分段 ≈6.5 s，峰值 ≈10 GB**（5 s 片段 ≈34 s，60 s 视频 ≈6.5 min），
**M5 BF16 ≈10 s / ≈14.3 GB**，**M4 Pro BF16 ≈23 s**（5 s 片段 ≈2 min，60 s ≈23 min），M4 基础款每分段 ≈39 s。
假设（int8 = 2× BF16、M4 的有效 MPSGraph TFLOP/s）未测量，将由 `tests/bench_vsr.c` 取代。§1 的目标（5 s 片段 M5 2 分钟以内／M4 6 分钟以内）在此估算范围内。

## §11 门控实验：用 H3 自身重新生成（hires-fix → Open-H3-Regenerate-2K）

2026-10-31 修订。早期想法（对完成的潜变量临时 re-noise，“hires-fix”）已由 **Open-H3-Regenerate-2K**（NVlabs，2026-10-27 发布）取代，这是为同一想法训练的公开权重。目标是**一个决策**，不是功能移植，且只有一个决策点：

> **如果在人脸、皮肤、头发和文字上，即使 1344×768 也不能明显优于 SwiftVR 2x，就不要继续做 1080p / 2K。**

### §11.1 关于目标的事实 [已验证 2026-10-31：HF model card、NVlabs README / 项目页、两个 ComfyUI 移植]

- 组件：在冻结的 H3 DiT 和 VAE 上，(a) 一个合并 LoRA（FP32，秩 576 = refiner 384 + LightX2V FL2VA Turbo v1.2 128 + LMS Sharp v1.0 64 沿秩轴拼接，12.5 GB，**312 个 linear** = 50 块 × 6 + 2 个 token-refiner 块 × 6），(b) LMS Sharp 的 AdaLN 曲线分支（50 个，FP32 1.24 GB；`B·A·curve8(t)` 加到每个块的 AdaLN 投影上，其中 8 维曲线从 Comfy-Org 剪枝检查点的 1025×8 `adaln_t_table` 读取），(c) 一个社区 3D-conv 潜变量放大器（LBH-123-AI，BF16 691 MB，**345.3M 参数，322 个张量**），(d) 一个快速 VAE 解码器（StreamRender-H3，36 层解码器剪枝到 24 层并蒸馏，非因果，1.62B，FP32 6.47 GB，需要 FlashAttention-4）。
- 流程：把潜变量直接放大到目标网格（不解码、不重编码）→ `x = (1−σ₀)·z_up + σ₀·ε`，σ₀ = 0.909375 → 3 步 Euler（σ = 0.909375, 0.857143, 0.666667, 0；CFG 1；模型时间 = 1−σ）→ 解码。2 步变体用 σ = 0.7, 0.494118, 0（README：“约快 30%，但细纹理（毛皮、苔藓）明显更软”）。`--start-sigma` 改变起始噪声。音频为“固定编码的静音”。**每一步都是对输出分辨率上全部 token 的一次 DiT 调用**；没有 tiling 或窗口化（sol_engine 使用 Sol-Attn 稀疏注意力）。
- 输出：768p（仅 refine，不放大）/ 1080p / 2K（默认）/ 4K（通过 2K 做两次 2x）。README 记录两种输入，1344×768 和 1024×576（384P/512P 仅出现在博客中）。5 s（121 帧，37 个潜变量帧）是标准，单次最多 15 s。
- 性能（一块 B200，5 s，768P → 2K，热态，中位数）：稠密 BF16 + 发布版 VAE 87.26 s（refine 71.27 s，解码 14.99 s，放大 1.01 s）；sol_engine_fast + 快速 VAE 22.45 s（3.9x —— **相对他们自己的稠密实现**；标题“比官方 API 快 5 倍”在页面上没有计时支撑）。CUDA 图引擎需要“单 GPU 约 150 GB”。72 GB 卡上的移植（int8 基础）：refine 122 s（稀疏）/ 474 s（稠密）；仅快速解码器在 2K 5 s 时峰值 21 GB，15 s 时 45 GB。
- 质量主张：200 次判断（50 个案例）的盲测研究中，**相对官方 H3-Regenerate-2K API** 有 87% 偏好它。VBench 平均 0.814 vs 0.802，UniPercept 60.0 vs 53.4。没有与其他放大器（SwiftVR、SeedVR2）的对比。README 自己说“同种子 PSNR 不是可用指标”。快速解码器与发布版解码器相差 30.0 dB（移植者称 37.8 dB）。
- 已知弱点：σ₀ 0.909 重画很多；移植者报告狐狸的脸漂向狼（关闭曲线分支和通过解码都一样，所以是方法本身）。起始 σ 0.8 可缓解。
- 许可证：合并 LoRA、快速 VAE 和 base_model 在 MiniMax H3 Community License 下。潜变量放大器在 NVIDIA 的包中附带 Apache-2.0 的 `latent_upsampler/LICENSE`，而**原始 LBH 仓库是 MIT**（NVIDIA 的封装也写“MIT”）。LightX2V 和 LMS 部分未声明。模型卡本身说该包没有一揽子许可证。未提及 Ref2VA。
- 与 H3MacPi 的对应：应用的 LoRA 加载器读取 diffusers 布局，已经交换 FC1 [value; gate] → [gate; value]（所谓的 SwiGLU 转换）并处理两个 token-refiner 块（`h3_lora.c`）。它读取 F32/F16/BF16 并从形状取秩。生成的视频把潜变量保存在 `.h3lt` 中，因此应用产出的草稿无需重编码。

### §11.2 在 24 GB Mac 上的展望 [估算：由测量外推]

使用的测量：在 768²/124 帧（21,728 token）时 **一个 DiT 块的 65.7% 是注意力**（`SPEEDUP_ROADMAP.md` 中的微基准，int8 linear）。在 768²/362 帧（约 63k token）时，一步带 swap 用了 657 s（Stage ⑦）。在 1344×768/15 s（约 110k token）时**一步 2.5 小时未完成**（`GenerationViewModel.swift` 中的注记）。仅计视频 token，5 s = 37 个潜变量帧：

| 输出 | 视频 token | 展望（M5 24 GB，int8） |
|---|---:|---|
| 仅 768p refine（1344×768） | 37,296 | 3 步 + VAE 需 **10–15 min**。内存预计能容纳。测量前是假设 |
| 1080p（1920×1088） | 75,480 | 超过已经 swap 的 63k。每步 15–20 min 或更多，3 步超过一小时。需要 token 分段 FFN 和注意力 |
| 2K（2560×1440） | 133,200 | 大于单步 2.5 h 未完成的配置。没有 Sol-Attn 级削减则不在范围内 |

FLOPs 相符：2K、5 s、3 步 ≈ 7×10¹⁶ FLOP（linear 29 GFLOP/token，注意力每块 4·N²·5376）。B200 的稠密 71 s 约合 1 PFLOP/s 有效；在 M5 的有效 10–25 TFLOP/s 下是 1.5 小时。**2K 在 24 GB 上不可能，不是因为装不进内存，而是因为即使分段装下，计算时间也不实用。** 所以核心问题是注意力，不是 VAE。应用中的 VAE 解码已是 int8 且分瓦片，占总量的 15–20%；24 层解码器只缩小其中约三分之一（整体 5–7%），且是有损的。**24 层 VAE 放在最后**（在 Regenerate 被采纳且 DiT 用稀疏注意力提速之后）。

### §11.3 实现顺序（门控实验所需的最小集）

1. **通用的起始潜变量 API**（非 Open-H3 专用）：在 `h3_params` 中加入 `initial_video_latent`（`.h3lt` 或数组）、`video_sigmas[]`（任意 σ 列表）、`audio_sigmas[]` 或“音频固定为干净”。按原样使用 `h3_forced_trajectory_start` 公式。使用项目的提示词（README 的推理会加载文本编码器，因此条件有效）。1344×768 在引擎上限内（`h3.c`，“released 768*1344”）。同一 API 服务于 hires-fix、2/3 步 refiner 以及从中间潜变量重新生成。
2. **把潜变量放大器移植到 Metal**（作为实验的一部分，而非独立功能）：结构为作者节点 `upscaler_node.py`（MIT），`LatentResizer3D(in_channels=24, in_blocks=12, out_blocks=12, channels=512, temporal_every=2, temporal_kernel=5, attn=False)`。`conv_in` Conv3d(24→512, 3³) → 12 个 in_blocks → **三线性插值（align_corners=False）到目标网格** → 12 个 out_blocks → GroupNorm(32)+SiLU → `conv_out` Conv3d(512→24, 3³)。一个块是 ResBlockEmb3D（GroupNorm(32) → SiLU → Conv3d 3³ → 来自嵌入的 FiLM (scale, shift) → SiLU → Conv3d 3³，残差），每个偶数编号块之后接 TemporalConv（depthwise Conv3d (5,1,1) → 1×1×1，残差）。嵌入是 `Linear(1→64) → SiLU → Linear(64→64)`，输入 `scale − 1`。输入是**归一化潜变量**（除以 24 通道 mean/std；与应用 VAE 的 `latents_mean/std` 角色相同，数值来自作者节点常量），输出反归一化。**用参考对归一化做数值比较**：把作者节点的 24 个 `LATENTS_MEAN/STD` 与应用 VAE 配置的 `latents_mean/std` 对比，并在同一输入潜变量上逐阶段（归一化 → 放大 → 反归一化）与参考（作者节点，fp32）比较，以 dB 记录差异（若常量不同，取作者节点的值并记录该事实）。目标对齐到 32 px。作者节点在超过 32 个潜变量帧时按时间分块（重叠 5），但 NVIDIA 的封装禁用了它，所以也整体运行。GPU 侧 `h3_gpu` 的 conv3d（F32 MPSGraph）和现有 GroupNorm+SiLU kernel 足够。按 `h3_vsr_reae.c` 的风格对双精度参考校验。
3. **无需新代码的 LoRA**：通过现有叠加（最多 8 个）应用 Kijai 的仅 refiner LoRA（秩 384，NVIDIA 合并的秩 0–383）+ 用户的 LightX2V FL2VA Turbo v1.2 + LMS Sharp v1.0 r64。若直接读取 NVIDIA 合并的 FP32 12.5 GB 文件，检查加载器内存（秩 576 的 B·A 以 F32 持有）。**起初不加 Sharp 曲线分支**（决策后实现；加载时预计算 3 个时间步 × 50 块 × 96768 F32 增量是 58 MB；用字节范围获取 Comfy-Org 的 32 KB `adaln_t_table` 以得到 8 维曲线）。
4. **归一化的 A/B 对比**：把输入固定为应用生成的 **1024×576、5 s** 潜变量（以及 672×384）。A：重新生成 → 1344×768（3 步标准／保守 2 步 σ 0.7, 0.494118, 0 / 起始 σ 0.8）。B：SwiftVR 2x → 2048×1152 → **高质量缩小到 1344×768**。C：普通缩放 → 1344×768。D（可选）：临时 hires-fix（旧 §11，σ₀ 0.3–0.5）。指标是 `ltx-refine-eval` 工具（`tools/quality_metrics.py`：LPIPS / face LPIPS / 闪烁 / MUSIQ / MANIQA，带人脸裁剪；以 1:1 查看 `frames-sheet.png`）。**分别记录“对源的保真度”和“感知质量”**（它会重新生成，所以 LPIPS 可能变差而观感变好）。同时列表记录构图／身份变化、墙钟时间和峰值占用（`/usr/bin/time -l`）。
5. **决策**：只有当 A 在人脸、皮肤、头发和文字上明显优于 B（盲测目视多数，且人脸 LPIPS 和无参考指标都更好）才继续：Sharp 曲线分支 → 精确的查询分段注意力（内存）→ Sol-Attn 风格的块稀疏注意力（时间；NVIDIA 自己第 0 步稠密、第 1–2 步稀疏，接受 5–12% 相对误差）→ 1080p。即使那时 2K 仍不在范围内。否则记录“不采纳”，如旧 §11 所为，并回到普通生成的提速（VDN-H3 之类）。**但绝不要凭没有 Sharp AdaLN 曲线分支的变体的质量整体否定 Open-H3**：公开权重是带着它们训练和评估的，因此如果无分支变体达不到 SwiftVR，就实现分支并重新测量再决定（只有当无分支变体明显胜出时才可以推迟分支）。

### §11.4 许可证显示

按组件，**显示实际获取的权重／源码所附的许可证**（绝不一揽子“Apache-2.0”）：refiner LoRA 在 MiniMax H3 Community License 下（与基础模型的现有声明相同），潜变量放大器视来源为 MIT（LBH GitHub）或 Apache-2.0（NVIDIA 包），LightX2V / LMS 作为用户自行添加的 LoRA，用库自身的显示。一切不随包分发；与 SwiftVR 相同的下载并同意流程。

### §11.5 风险与未决点

- σ₀ 0.909 时的身份漂移（人脸）。同时测量起始 σ 0.8 和 2 步变体。
- 音频：README 固定为编码静音。应用替换为其强制干净音频路径，并透传原始音频。
- 模型卡未提及 Ref2VA。LoRA 是针对 base（= FL2VA DiT）训练的。将其应用于 Ref2VA 未经验证。
- 即使 768p 也要在 37k token 上运行 DiT 三次。M1–M4（BF16 路径）慢 2–3 倍；先在 M5 上决定。
- 作者节点的 `precision` 代码默认为 fp16，而非 README 所说的 fp32（以代码为准）。以 F32 评估 BF16 权重，并从作者节点的 fp32 取参考。
- 与 VDN-H3 的关系：VDN-H3 是用混合架构训练的检查点，增加一个逐帧线性注意力分支（+ 两个 LoRA，8 步蒸馏，约 82 GB）。把 refiner LoRA 机械地应用到它在结构上可行，但训练分布不同，因此意义不大。作为单独的开发分支处理。

## §12 范围外、独立任务（LightX2V 评审备忘录的其他事项）

- 单独计算 LoRA 修正的诊断模式（`y = D(W_q)x + sB(Ax)`）：`h3_gpu_lora_delta_bf16` 已存在，因此是小改动。独立分支。
- 为 M4 做的查询分段注意力：本方案不需要，因为 MFSWA 以窗口长度为界。是 H3 生成侧长序列的独立任务。
- 带预算的部分常驻：用于 H3 生成的 SSD 路径。独立任务。

## §13 风险与未决点

1. SwiftVR 许可证（非商业）。应用不分发权重，只下载，但法律判断属于用户。声明措辞沿用现有 MiniMax 文本。
2. 2x 时的质量（训练可能假设 4x）。在 P5 测量。
3. 20 GB 下载（由 `ModelDownloader` 的续传处理）和转换暂存空间（20 GB 原始 + 5–10 GB 缓存）。
4. 两种 MFSWA 归属规则实现（官方 / LightX2V）之间的差异。在 P1 中同时 dump 并检查。
5. MPSGraph 的双线性与 `F.interpolate` 的一致性。若不同则写自定义 kernel。
6. M4 性能（无硬件测量）。
7. ANE：权重不能重新分发，因此 Core ML 模型必须在设备上生成（标准见 §6.7）。
8. **生成 SeedVR2 参考输出需要 ≥64 GB Mac 或云 GPU**（24 GB 机器上不可能）。若不可用，用论文值作为临时基线，并记录合格判断的置信度较低。
9. SwiftVR 可能是为 4x 训练的，因此直接 2x 时纹理可能偏弱（在 §9.5-6-4 中比较 4x→1/2）。
10. 尺寸不是 32 倍数的视频（例如 1920x1080 → 填充到 1088 再裁剪；没问题）、竖屏、极端宽高比。

## §14 参考资料

- LightX2V 评审备忘录（LightX2V 543cff4 vs H3MacPi v0.7.0 489ddc3）。
- SwiftVR：https://github.com/H-oliday/SwiftVR ，https://huggingface.co/H-oliday/SwiftVR ，https://arxiv.org/abs/2606.09516
- LightX2V 的 SwiftVR 实现：`lightx2v/models/networks/swiftvr/{reae,attention,model,streaming}.py`、`lightx2v/models/runners/swiftvr/swiftvr_runner.py`
- FlashVSR：https://github.com/OpenImagingLab/FlashVSR ，https://huggingface.co/JunhaoZhuang/FlashVSR-v1.1
- TAEHV：https://github.com/madebyollin/taehv（MIT）
- diffusers `transformer_wan.py`（WanTransformer3DModel）
- H3MacPi：`SPEEDUP_ROADMAP.md`（NAX/ccv/内存测量）、`TECHNICAL.md`、`VideoUpscale.swift`、`TinyPreviewDecoder.swift`、`h3_gpu.h`
- Open-H3-Regenerate-2K：https://huggingface.co/Efficient-Large-Model/Open-H3-Regenerate-2K ，https://github.com/NVlabs/Sana/tree/sol-engine/models/Open-H3-Regenerate-2K ，https://nvlabs.github.io/Sana/Open-H3-Regenerate-2K/ （2026-10-31 检查）
- 潜变量放大器：https://github.com/LBH-123-AI/Comfyui_Minimax_h3_latent_Upscaler （MIT），https://huggingface.co/LBH-123-AI/Minimax_h3_latent_Upscaler
- ComfyUI 移植：https://github.com/rdh9616/ComfyUI-Open-H3-Regenerate （Apache-2.0），https://github.com/1038lab/ComfyUI-Open-H3-Regenerate-2K （GPL-3.0）
- VDN-H3：https://huggingface.co/OpenVDN/vdn-minimax-h3

## 附录 A：实现状态（2026-10-28，分支 vsr-engine）

| 阶段 | 状态 | 位置 | 验证 |
|---|---|---|---|
| P0 文档 | 完成（main） | `UPSCALE_PLAN(.ja).md` | — |
| P1 参考 dump | 完成（2026-10-29；用户接受了 20 GB 下载；附录 A.1） | `tools/dump_swiftvr_fixture.py` -> `misc/fixtures/swiftvr-768x544/`（git 忽略） | `tests/test_real_vsr.c`（仅在有权重和 fixture 时运行，否则跳过） |
| P2 权重缓存 | 完成 | `h3_vsr_weights.c`、`h3_vsr_internal.h`、`h3_build_vsr_cache.c` | `tests/test_vsr_cache.c`（合成模型，bf16 + int8） |
| P3 ReAE | 完成（F32 conv3d 路径） | `h3_vsr_reae.c` | `tests/test_vsr_reae.c`：相对 double 转写 2e-7；分段／帧批状态携带逐位精确 |
| P4 DiT | 完成（BF16 / int8，完整窗口 MFSWA 和 full attention） | `h3_vsr_wan.c`、`h3_shaders.metal` 中的 `h3_vsr_*` kernel、`h3_gpu_sdpa_batched/cross_bf16` | `tests/test_vsr_wan.c`：相对 double 参考 61 dB（bf16）/ 60.8 dB（int8） |
| P5 流式器 | 完成（一个上下文，串行；只有解码器的 3 帧延迟） | `h3_vsr.c` | `tests/test_vsr_session.c`：7/29/52/70 帧，计数匹配，确定性，取消 |
| P5.5 质量 | 部分（附录 A.3：5 个片段的集合、保真度、无参考指标、闪烁、人脸 A/B 表；SeedVR2 参考和用户盲评仍缺） | `tools/quality_metrics.py`、`tools/quality_report.py`、`tests/vsr_run.c`、`misc/quality/set-v1/` | 附录 A.3 的表 |
| P6 应用 | 完成（真实权重上的运行等待 P1） | `H3VSR.swift`、`VideoUpscale.swift`（`ChunkedFrameScaler`、`.swiftVR`、生成守卫 `upscaleBlockedReason`）、`UpscaleSheet.swift`、`SwiftVRModelSetup.swift`（许可证协议、下载、转换；`SwiftVRSetup.shared`）、`ModelManagerView.swift`（Upscaler Models 区）、API `GET /api/upscalers`、Localizable | 现有四种方法（standard / metalFX / Real-ESRGAN General / Anime，2x，39 帧 512²）解码后与改动前的应用输出逐帧相同（2026-10-28 测量，`compare_frames`）。进度按 DiT 块（`h3_vsr_wan_predict` 的 `on_block`），取消落在块边界。下载经 `ModelDownloader`（可续传），转换经 `h3_vsr_build_cache`。计划中的 UI 质量／速度模式切换（full attention、精度、overlap）未实现（引擎的 `full_attention` 只到达 Swift 桥；`dit_overlap` 未接线）。“转换后删除原始文件”不支持：ReAE 从 `reae.safetensors` 读取，且缓存指纹要求 `transformer/` 文件存在（要支持它，缓存需携带 ReAE 和指纹副本） |
| P7 优化 | 未开始（仅归属查询、任意形状 NAX、tapconv、ReAE F16、两个上下文、ANE） | — | — |
| P8 FlashVSR | 未开始 | — | — |

实现迫使对文本做出的更正：124 帧是 6 个分段（§6.4）；偶数层归属宽度是 16/16/16/12（§6.4）；
patch 输入顺序是 (c, ph, pw)，输出顺序是 (ph, pw, c)（`h3_vsr.h` 中的 `h3_vsr_patch_in_index` / `h3_vsr_patch_out_index`）；
int8 linear 至少需要 128 行，因此 token 行补齐到 128（`h3_vsr_wan.c`）。

### 附录 A.1：真实权重上的验证（2026-10-29，M5 24 GB）

引擎与官方实现（github H-oliday/SwiftVR）在 float32 下逐阶段比较（`tools/dump_swiftvr_fixture.py`；DiT 一次评估一个块，因此 20 GB 从不需要常驻）。片段：GUIN 生成的 57 帧，裁剪到 768x544 并缩小到 384x272（2x，24x17 token 网格，三个分段 FIRST 28 / MIDDLE 24 / LAST 5）。`tests/test_real_vsr.c`（`H3_VSR_STAGES=host,reae,dit,session`，`H3_VSR_PRECISION=bf16|int8|both`）。

| 阶段 | bf16 | int8 | 备注 |
|---|---|---|---|
| 窗口索引表和归属（两种奇偶性，T=6,7） | 相同 | — | `h3_vsr_window.c` 等于官方 `_WindowRuntimeMetaCache` |
| RoPE 表 | 最大 6.5e-7 | — | 官方代码在 MPS 上用 float32 频率 |
| 预处理（双线性，align_corners=False） | 相同（最大 0） | — | |
| ReAE 编码器（3 个分段，携带状态） | 139.6 到 140.9 dB | — | float32 舍入水平 |
| ReAE 解码器（分段 0） | 140.8 dB | — | |
| 缓存常量 `mod` / `k2` / `v2` | 153 / 73.8 / 76.5 dB | 相同 | k2/v2 以 BF16 存储 |
| 仅 DiT，v（分段 0，MFSWA / 稠密） | 60.0 / 60.4 dB | 51.3 / 51.7 dB | block 0 和 1 之后的 token：87.8 / 85.3 dB |
| Session z_hq（分段 0/1/2） | 63.4 / 62.9 / 61.9 dB | 54.7 / 51.6 / 52.3 dB | |
| 8 位输出 vs 官方运行（57 帧） | 51.2 dB（最大 18/255，超过 4 的占 0.002%） | 49.3 dB（最大 31/255，超过 4 的占 0.16%） | 相对源：引擎 27.4 dB，官方 27.6 dB（双线性 39.3 dB；官方输出比源更亮、对比度更高，且明显更锐利） |
| 分段耗时（28/24/5 帧） | 5.8 / 4.6 / 3.9 s | 4.5 / 3.7 / 2.6 s | GPU DiT 三个分段共 4.6 s bf16；报告的 int8 7.9 s 与仅 DiT 的 3.9/2.4 s 矛盾，需重测 |
| 峰值活跃 GPU 字节（`peak_live_bytes`） | 12.3 GiB | 8.3 GiB | 进程峰值占用约 20 GB（含 MPSGraph 工作区）；P7 会分解 |

只有真实权重暴露的两个缺陷（均已修复；合成模型测试从未触发）：

1. FFN 的 tanh 近似 GELU 中，Metal 的 `tanh` 对大参数返回 NaN；16 个 token 变为 NaN 并扩散到一切。现在参数钳制到 ±20（`h3_geglu_f32` 和 ReAE 的 clamp 也以同样方式保护）。
2. ReAE 解码器的 MemBlock 状态按帧网格而非潜变量网格分配：768x544 下无谓分配约 17 GB，峰值占用 29 GB，swap，操作系统杀死进程。`h3_vsr_reae_state_new` 已修复；现在 int8 下会话启动时常驻集为 4.7 GiB。

应用本身也检查了：重建的 bundle 运行时，`GET /api/upscalers` 报告 SwiftVR 可用（int8 缓存），`POST /api/upscale-file` 把 512x512、39 帧的生成片段 2x 放大为 1024x1024 HEVC 文件（声音保持原样），约 30 s。与双线性相比，头发、牙齿和裙子图案明显更锐利，亮度与输入一致。

速度低于方案估算（§6.4：int8 下 1920x1088 每分段 6.5 s）。在 768x544（2,856 token）int8 每分段需 3.7 到 4.5 s，因此 1920x1088（12,240 token）线性外推为每分段 16 到 19 s。P7 从此开始。

### 附录 A.2：P7 提速工作（2026-10-29，M5 24 GB，int8）

用 `tests/bench_vsr.c` 测量（`make h3_vsr_bench`；`./h3_vsr_bench [in_w in_h out_w out_h] [chunks] [int8|bf16|auto] [full]`；`H3_VSR_TRACE_STAGES=1` 在等待 GPU 后打印各阶段时间，`H3_VSR_TRACE_DIT=1` 打印 block 1 每个算子的时间），在 960x544 -> 1920x1088（MIDDLE 分段为 12,240 token）。注意进度回调在 CPU 编码时就会触发，所以从回调读出的“DiT 2.2 s”是错的：等待后 DiT 需 7.4 s。

| 版本 | MIDDLE 分段 | 预处理 + ReAE 编码 | DiT（GPU 完成） | ReAE 解码 | 峰值活跃 GPU |
|---|---|---|---|---|---|
| 起始（ReAE 在 F32 MPSGraph，整段一次） | 17.6 s | 1.7 s | — | 13.6 s（含 DiT 的 GPU 时间） | 23.7 GiB（29 GB 占用，被操作系统杀死） |
| ReAE 每层都在 TensorOps“网格”上 | **9.6 s** | 0.47 s | 7.4 s | 1.65 s | 9.9 GiB |

- ReAE：新 kernel `h3_vsr_tapconv_bf16_nax`（`h3_shaders.metal`）把激活保存在“带填充的网格”中（channels-last BF16，带零边界行，通道补齐到 64 的倍数），把九个 3x3 tap 计算为行偏移的 `matmul2d` 累加；MemBlock 的 `cat[x, past]` 是第二个输入，bias、残差和 ReLU 是 epilogue。TPool 是帧偏移处的两个 tap，TGrow 是 1x1 tap（TGrow(2) 再拆帧），stride-2 conv 在各处计算后下采样，Upsample、pixel (un)shuffle 和 Clamp 是小网格 kernel。解码器的 128 通道 MemBlock（272x480，2 帧）耗时 22 ms（13.8 TFLOP/s），同样三个 conv 在 F32 MPSGraph 上需 52 ms（旧运行器中 205 ms）。ReAE 现在占中间分段 2.1 s（编码 0.47，解码 1.65），不再占主导。
- 精度：ReAE 编码器相对官方 float32 运行 56 到 57 dB，解码器 59 dB（F32 路径为 140 dB）。由 `tests/test_vsr_tapconv.c`（相对 double 参考 65 dB）、`tests/test_vsr_reae.c`（相对 F32 路径 55 到 60 dB）和 `tests/test_real_vsr.c` 的 reae 阶段检查。`H3_VSR_REAE_F32=1` 选择旧路径。通行宽度（4/8/12 帧）不改变时间，因此内存最小的 4 是默认（`reae_frame_batch` 0 = 4）。
- DiT 每算子 GPU 时间（block 1，15 个窗口，14,280 token）：qkv 32 ms，out 12，norm2+q2 15，out2 15，fc1 53，**fc2 100**（linear 共 227 ms，约 65%），窗口 SDPA 67，cross SDPA 9，gather/scatter 11（注意力 87 ms，约 27%），LN/GELU/残差 25 ms。int8 linear 除 fc2（K=14336）为 13 外都接近 25 TFLOP/s。为 SwiftVR 形状做的静态 K kernel（`h3_linear_int8_local_scales_nax_r128_k3072_n*`、`..._k14336_n3072`，一个全 K 变体）提升 5 到 10%，fc2 不变（原因未找到；`H3_VSR_INT8_GENERIC=1` / `H3_VSR_FC2_LOOP=1` 可对比）。
- 仅归属查询（§6.5）已加入：只有每个窗口的归属行作为查询；归属数相近的窗口合并为至多三个桶（窗口的行通过重复其第一个归属 token 补齐到桶长度：重复项计算相同的值并写回同一 token），每桶一次 `h3_gpu_sdpa_batched_kv_bf16`，`h3_vsr_scatter_rows_bf16` 把行写回其 token。Block 1 的注意力（gather + SDPA + scatter）从 84 降到 64 ms，中间分段的 DiT 从 7.3 降到 6.9 s（每分段 9.4 到 9.0 s）。精确类（7 个桶）代价相同但分发更多；一个桶（所有行）为 82 ms。`H3_VSR_QUERY_BUCKETS` 设置桶数，`H3_VSR_ALL_QUERIES=1` 恢复完整窗口 SDPA。精度不变（真实权重，v 51.4 dB）。
- 两个上下文（§6.6）已实现并测量：解码器在第二个 `h3_gpu` 上异步运行（自己的命令队列；`h3_vsr_reae_decode_begin` / `h3_vsr_reae_finish`），并在下一分段的 DiT 之后收集（输出滞后一分段；`is_last` 冲刷）。1080p 中间分段从 9.19 s 变为 9.08 到 9.33 s，无收益，而编码和输出阶段在争用下从 0.5 延长到 1.2 s：DiT 已使 GPU 饱和，没有空间重叠 ReAE（如 §6.6 所警告，下限是 GPU 总量）。代码保留，默认关闭（`reae_separate_queue` 1 或 `H3_VSR_OVERLAP=1` 启用；`tests/test_vsr_session.c` 检查两条路径给出相同帧）。
- fc2 在 K=14336 的低效率用 `tests/bench_int8.c` 研究（`make h3_int8_bench`；`H3_BENCH_SKIP_QUANT=1` 跳过量化，`H3_BENCH_K_SWEEP=1` 扫描 K）。行量化耗 6 ms，不是原因。在 N=3072 时吞吐随 K 下降：K=8192 以下 25 到 26 TFLOP/s，12288 为 22.8，14336 为 16.8，20480 为 14.7，步长也有影响（K=14464 时 19.3）。没有帮助的：静态 K kernel（5 到 10%）、一次全 K `matmul2d`（相同）、128x256 瓦片（fc2 更差，114 ms）、朴素 split-K（无 Morton 排序线程组时 16 TFLOP/s；有则 67 ms，但仍在 14336 步长上）。有帮助的：**FFN 拆成两个 K 连续的一半**（加载时重排 fc1 的输出行和 fc2 的输入列；每半经 `h3_linear_int8_split_k_nax_r128` 得到 F32 部分和，`h3_linear_sum_partials_bf16` 相加）。Block 1 的 FFN 从 166 降到 139 ms，中间分段的 DiT 从 6.95 降到 6.53 s（`H3_VSR_FFN_WHOLE=1` 恢复单次）。
- GELU 融合：`h3_vsr_gelu_quantize_int8_rows` 在一次遍历中应用 fc1 的 bias 和 GELU 并把行量化为 int8（值在 max 与量化之间留在寄存器中），fc2 的部分和直接取量化输入。Block 1 的 FFN 从 139 降到 129 ms，中间分段的 DiT 从 6.42 降到 6.28 s（`H3_VSR_GELU_SEPARATE=1` 恢复分开的 kernel）。精度不变。
- 也测量了四个 FFN 切片（`H3_VSR_FFN_SPLITS=4`）：block 1 的 FFN 用两片 127 ms，四片 131 ms，中间分段的 DiT 6.20 s 对 6.27 s；每片开销（量化、部分和写出）吃掉了更短 K 的收益。两片保持默认。
- P7 的现状：1080p 中间分段 17.6 -> 约 8.2 s（编码 0.46，DiT 6.0 到 6.3，解码 1.66）。再往上，时间取决于 int8 linear 本身（约 25 TFLOP/s）和 MPSGraph 的 SDPA。
- 5 秒片段（124 帧，约 5 个分段）应需 50 到 55 s，在 §1 目标内（M5 上 2 分钟）。LAST 分段运行 7 个潜变量的 DiT 并前置上一分段的潜变量，如参考协议所做，因此即使只剩一帧也要花一个分段。

### 附录 A.3：P5.5 质量评估（2026-10-29，M5，int8）

本 Mac 能运行的 §9.5 质量方案部分。**未制作 SeedVR2 参考**（需要 64 GB Mac 或云 GPU），因此 §1 的标准（“SeedVR2-3B 的 95%”）仍未判定。这里有：对源的保真度（PSNR/SSIM/LPIPS）、无参考质量（MUSIQ、MANIQA（经 pyiqa），8 帧）、闪烁（相邻帧平均绝对差）、人脸裁剪上的同样指标，以及目视记录。评估集为 `misc/quality/set-v1/`（git 忽略）：四个生成片段和一个真实片段，各 33 帧，源缩小 2 倍（bicubic）作为输入，源作为真值。变体来自 `h3_vsr_run`（`make h3_vsr_run`；精度和注意力可选）和应用 API；指标来自 `tools/quality_metrics.py`；表格和人脸 A/B 表来自 `tools/quality_report.py`。人脸框在 `crops.txt`。

| 片段 | 源 | 输入 | 内容 |
|---|---|---|---|
| face-photo-tall | 1024x1792 | 512x896 | 生成（写实女孩，教室） |
| face-photo-square | 512x512 | 256x256（4x 对比用 128x128） | 生成（写实女性，室内） |
| face-real-webcam | 1600x1088 | 800x544 | 真实（网络摄像头，一名男子） |
| leopard-man | 1920x1088 | 960x544 | 生成（豹头男子，毛皮与皮肤） |
| anime-face | 672x384 | 336x192 | 生成（动漫女孩） |

### anime-face

| 变体 | PSNR | SSIM | LPIPS↓ | MUSIQ | MANIQA | 闪烁 | 人脸 PSNR | 人脸 LPIPS↓ | 人脸 MUSIQ | 人脸 MANIQA |
|---|---|---|---|---|---|---|---|---|---|---|
| 真值 | — | — | — | 70.8 | 0.3943 | 4.698 | — | — | — | — |
| 双线性 | 32.56 | 0.9479 | 0.1282 | 46.1 | 0.2609 | 3.550 | 29.10 | 0.1709 | 26.2 | 0.2116 |
| SwiftVR int8 稠密 | 25.68 | 0.8533 | 0.1020 | 73.4 | 0.4306 | 5.602 | 22.26 | 0.1128 | 50.2 | 0.3563 |
| SwiftVR int8 窗口 | 25.65 | 0.8530 | 0.1028 | 73.4 | 0.4320 | 5.594 | 22.20 | 0.1134 | 50.2 | 0.3550 |
| Real-ESRGAN Anime | 31.45 | 0.9280 | 0.0937 | 70.9 | 0.3715 | 4.586 | 28.50 | 0.0638 | 46.8 | 0.3231 |
| Real-ESRGAN General | 29.15 | 0.9235 | 0.0886 | 74.5 | 0.4552 | 5.306 | 26.13 | 0.0764 | 54.3 | 0.3842 |
| 标准 | 34.04 | 0.9510 | 0.0802 | 53.4 | 0.2675 | 4.176 | 30.77 | 0.1219 | 32.3 | 0.2405 |

### face-photo-square

| 变体 | PSNR | SSIM | LPIPS↓ | MUSIQ | MANIQA | 闪烁 | 人脸 PSNR | 人脸 LPIPS↓ | 人脸 MUSIQ | 人脸 MANIQA |
|---|---|---|---|---|---|---|---|---|---|---|
| 真值 | — | — | — | 77.4 | 0.5439 | 1.403 | — | — | — | — |
| 双线性 | 34.16 | 0.9496 | 0.1243 | 60.9 | 0.3134 | 1.030 | 32.72 | 0.1110 | 34.7 | 0.3130 |
| SwiftVR int8 稠密 | 29.29 | 0.8980 | 0.0794 | 78.4 | 0.5477 | 1.333 | 26.63 | 0.0771 | 57.7 | 0.5076 |
| SwiftVR int8 4x→1/2 | 29.47 | 0.8838 | 0.0775 | 77.9 | 0.5143 | 1.162 | 27.38 | 0.0578 | 52.2 | 0.4874 |
| SwiftVR int8 窗口 | 29.29 | 0.8980 | 0.0794 | 78.4 | 0.5477 | 1.333 | 26.63 | 0.0771 | 57.7 | 0.5076 |
| Real-ESRGAN General | 32.53 | 0.9401 | 0.0654 | 78.0 | 0.5140 | 1.073 | 30.33 | 0.0698 | 54.3 | 0.4513 |
| 标准 | 34.85 | 0.9486 | 0.0998 | 69.0 | 0.3473 | 1.098 | 33.77 | 0.0734 | 39.5 | 0.3419 |

### face-photo-tall

| 变体 | PSNR | SSIM | LPIPS↓ | MUSIQ | MANIQA | 闪烁 | 人脸 PSNR | 人脸 LPIPS↓ | 人脸 MUSIQ | 人脸 MANIQA |
|---|---|---|---|---|---|---|---|---|---|---|
| 真值 | — | — | — | 45.9 | 0.3051 | 6.021 | — | — | — | — |
| 双线性 | 44.09 | 0.9906 | 0.0289 | 35.7 | 0.3031 | 5.759 | 39.85 | 0.0482 | 38.9 | 0.3313 |
| SwiftVR int8 稠密 | 30.45 | 0.9227 | 0.1042 | 63.5 | 0.3614 | 5.773 | 27.05 | 0.1678 | 63.3 | 0.4354 |
| SwiftVR int8 窗口 | 30.09 | 0.9206 | 0.1054 | 64.3 | 0.3611 | 5.908 | 26.89 | 0.1724 | 63.1 | 0.4288 |
| Real-ESRGAN General | 33.93 | 0.9635 | 0.0889 | 71.5 | 0.4092 | 6.312 | 30.66 | 0.1373 | 66.8 | 0.4843 |
| 标准 | 38.30 | 0.9859 | 0.0217 | 40.8 | 0.3118 | 5.926 | 38.00 | 0.0215 | 42.1 | 0.3330 |

### face-real-webcam

| 变体 | PSNR | SSIM | LPIPS↓ | MUSIQ | MANIQA | 闪烁 | 人脸 PSNR | 人脸 LPIPS↓ | 人脸 MUSIQ | 人脸 MANIQA |
|---|---|---|---|---|---|---|---|---|---|---|
| 真值 | — | — | — | 37.0 | 0.2083 | 0.991 | — | — | — | — |
| 双线性 | 44.76 | 0.9917 | 0.0308 | 30.1 | 0.2107 | 0.917 | 45.15 | 0.0328 | 36.6 | 0.2041 |
| SwiftVR int8 稠密 | 30.19 | 0.9280 | 0.1472 | 67.0 | 0.3572 | 1.407 | 30.51 | 0.1363 | 59.9 | 0.3172 |
| SwiftVR int8 窗口 | 29.59 | 0.9233 | 0.1580 | 64.8 | 0.3667 | 1.423 | 30.30 | 0.1296 | 59.3 | 0.3094 |
| Real-ESRGAN General | 33.30 | 0.9575 | 0.1075 | 54.3 | 0.3536 | 1.065 | 35.87 | 0.0765 | 51.8 | 0.2762 |
| 标准 | 40.12 | 0.9835 | 0.0237 | 32.9 | 0.2090 | 1.031 | 41.52 | 0.0292 | 38.0 | 0.1958 |

### leopard-man

| 变体 | PSNR | SSIM | LPIPS↓ | MUSIQ | MANIQA | 闪烁 | 人脸 PSNR | 人脸 LPIPS↓ | 人脸 MUSIQ | 人脸 MANIQA |
|---|---|---|---|---|---|---|---|---|---|---|
| 真值 | — | — | — | 46.2 | 0.1896 | 4.319 | — | — | — | — |
| 双线性 | 43.53 | 0.9880 | 0.0455 | 38.0 | 0.1950 | 3.896 | 38.28 | 0.0459 | 48.2 | 0.3571 |
| SwiftVR int8 稠密 | 28.96 | 0.8471 | 0.2781 | 71.6 | 0.3053 | 5.324 | 25.06 | 0.2727 | 75.7 | 0.5133 |
| SwiftVR int8 窗口 | 28.81 | 0.8498 | 0.2647 | 70.9 | 0.2956 | 5.454 | 25.11 | 0.2632 | 75.6 | 0.5073 |
| Real-ESRGAN General | 35.51 | 0.9534 | 0.1099 | 58.0 | 0.2418 | 4.359 | 31.34 | 0.1008 | 67.3 | 0.4101 |
| 标准 | 41.21 | 0.9773 | 0.0285 | 42.1 | 0.1938 | 4.176 | 39.62 | 0.0187 | 51.3 | 0.3586 |

观察（第 16 帧人脸裁剪并排：`misc/quality/set-v1/*/ab-crops.png`）：

- **SwiftVR 是画入细节，因此其对源的保真度（PSNR/SSIM/LPIPS）在 5 个片段中的 4 个上最低**，而其无参考分数（MUSIQ、MANIQA）在写实和真实人脸上最好或持平。生成的源本身偏软（MUSIQ 37 到 46），所以输出“比原片更锐利”。
- **皮肤**：在真实片段（face-real-webcam）上，SwiftVR 画出带毛孔和明暗的皮肤，Real-ESRGAN 平滑蜡感，标准模糊。在生成的女孩（face-photo-tall）上，SwiftVR 的皮肤略显平坦且更亮，Real-ESRGAN 有绘画感。在女性（face-photo-square）上，SwiftVR 略加深皮肤的红。同一片段上 4x 再 1/2 更温和、更接近源（人脸 LPIPS 0.077 -> 0.058，闪烁 1.33 -> 1.16），无参考分数略低。
- **系统性提亮**：SwiftVR 的人脸一致地比源亮 +2.9 到 +3.7（以 255 计），对比度（标准差）x1.01 到 x1.07；其他方法在 ±0.3 内（Real-ESRGAN -1.5 到 -2.5）。与内容无关，因此对输入做平均亮度匹配后应消失（FlashVSR 颜色校正背后的想法）。未实现。
- **闪烁**：在真实片段和豹子上，SwiftVR 是源的 1.2 到 1.4 倍（新增纹理在帧间移动）；4x 再 1/2 低于源。
- **动漫**：SwiftVR 在平坦区域加入噪声状纹理；Real-ESRGAN Anime 的人脸 LPIPS（0.064）好得多。动漫风格视频应使用 Real-ESRGAN Anime。
- **稠密 vs 窗口（MFSWA）注意力**：差别很小（+0.1 到 0.6 dB PSNR，人脸指标相同）；更快的窗口模式足够。在 256x256 输入（一个窗口）上两者相同。
- bf16 与 int8 因磁盘不足未做同样对比；按附录 A.1 与官方实现的一致性（8 位帧上 51 dB bf16 / 48 dB int8），两者相差约 48 dB，低于肉眼可见。

遗留：SeedVR2 对比、用户的盲测 A/B（皮肤、头发、毛皮、文字、暗部）、集合中更多真实素材、DOVER、overlap=1，以及预处理（bicubic / Lanczos）对比。

**盲评（2026-10-29，用户；第 16 帧人脸裁剪，打乱，源也在候选中）**

| 片段 | 最佳 | 次佳 | 与指标的关系 |
|---|---|---|---|
| face-photo-tall（生成女孩） | **标准**（缩放） | — | 保真度最好的方法（PSNR 38.3，人脸 LPIPS 0.022）；在柔和的生成源上，画入的细节（SwiftVR 人脸 LPIPS 0.17，Real-ESRGAN 0.14）未被偏好 |
| face-photo-square（生成女性） | **SwiftVR 4x 再 1/2** | — | 人脸 LPIPS 最好（0.058），闪烁最少（1.16）；比直接 2x（0.077）更温和并被选中 |
| face-real-webcam（真实） | **SwiftVR 窗口** | SwiftVR 稠密 | 无参考分数最好（人脸 MUSIQ 59）；保真度最低，但在真实素材上画入的皮肤被偏好 |
| leopard-man（生成毛皮与皮肤） | **Real-ESRGAN General** | — | 介于保真度与无参考之间（PSNR 35.5，人脸 MUSIQ 67）；SwiftVR（人脸 MUSIQ 76）大概因提亮和闪烁而落败 |
| anime-face（动漫） | **Real-ESRGAN Anime** | Real-ESRGAN General | 人脸 LPIPS 最好（0.064）；与指标顺序一致 |

解读：在真实人脸上 SwiftVR 画入的皮肤胜出；在柔和的生成人脸上更温和的方法胜出（标准，或 SwiftVR 的 4x 再 1/2）；在毛皮和动漫上 Real-ESRGAN 胜出。直接 2x 的 SwiftVR 在任何片段上都不是最佳。含义：(1) “在 4x 生成、再缩小 1/2”的路径值得作为 SwiftVR 的默认候选（LPIPS、闪烁和分数都优于直接 2x），(2) 系统的 +3/255 提亮应被校正，(3) 默认方法应随内容而定（动漫：Real-ESRGAN Anime；真实素材：SwiftVR；柔和的生成人脸：标准或 4x 再 1/2）。SeedVR2 对比仍缺。

**颜色匹配与 4x 再减半路径后重测（2026-10-29，同一集合，int8 窗口；`int8-window` = 不校正，`int8-match` = 颜色匹配（默认），`int8-4x-half` = 从同一输入以 4x 复原并用 Lanczos 减半（颜色匹配开启），`standard` = Lanczos 缩放，应用的标准方法，无压缩）**

| 片段 | 变体 | PSNR | LPIPS↓ | MUSIQ | 闪烁 | 人脸 PSNR | 人脸 LPIPS↓ | 人脸 MUSIQ |
|---|---|---|---|---|---|---|---|---|
| face-photo-tall | 不校正 / 校正 | 30.09 / 31.43 | 0.105 / 0.105 | 64.3 / 64.7 | 5.91 / 5.90 | 26.89 / 27.40 | 0.172 / 0.172 | 63.1 / 63.5 |
| face-photo-square | 不校正 / 校正 / 4x-half | 29.29 / 30.08 / **33.85** | 0.079 / 0.077 / **0.042** | 78.4 / 78.4 / 78.3 | 1.33 / 1.33 / **1.03** | 26.63 / 26.97 / **30.91** | 0.077 / 0.075 / **0.039** | 57.7 / 57.7 / **64.1** |
| face-real-webcam | 不校正 / 校正 | 29.59 / 30.51 | 0.158 / 0.156 | 64.8 / 65.6 | 1.42 / 1.43 | 30.30 / 31.41 | 0.130 / 0.128 | 59.3 / 59.2 |
| leopard-man | 不校正 / 校正 | 28.81 / 29.43 | 0.265 / 0.262 | 70.9 / 70.7 | 5.45 / 5.39 | 25.11 / 25.27 | 0.263 / 0.260 | 75.6 / 75.6 |
| anime-face | 不校正 / 校正 / 4x-half | 25.65 / 25.90 / **29.59** | 0.103 / 0.102 / **0.079** | 73.4 / 73.1 / 74.8 | 5.59 / 5.59 / **5.19** | 22.20 / 22.32 / **26.65** | 0.113 / 0.114 / **0.063** | 50.2 / 50.7 / **57.2** |

- 颜色匹配（把每个通道的均值平移到输入的均值；偏移为 -0.8 到 -4.7/255，蓝色最大）把 PSNR 提高 0.3 到 1.3 dB，无参考分数和闪烁不变。默认开启（`h3_vsr_open_params.color_match`；`H3_VSR_NO_COLOR_MATCH=1` 禁用）。
- 4x 再减半在它能运行的两个片段（256x256 和 336x192 输入）上每项指标都优于直接 2x，在动漫上把人脸 LPIPS 拉到与 Real-ESRGAN Anime 同级（0.064）。但 4x 中间结果消耗 GPU 内存：对放大到 1024x1792、1600x1088 和 1920x1088 的三个片段，`h3_vsr_check_requirements` 拒绝了它（估算 45 到 53 GB；估算已按 ReAE 的 4 帧通行修订为每像素 1.5 KB，3840x2176 仍需约 33 GB）。在 24 GB Mac 上该路径可容纳约 250 万像素的 4x 中间结果（例如 448x256 输入 -> 1792x1024）。用 `H3_VSR_IGNORE_BUDGET=1` 强制时，672x384 -> 2688x1536 以 20.3 GB 占用运行、发生 swap，中间分段每段 26 s（其 18.2 GB 估算超过 19.1 GB 预算的 90%，因此默认被拒）。应用中“以 4x 复原再缩小”开关（仅 2x 时显示，默认关闭）选择它，放不下时静默回退到直接 2x。时间约四倍（动漫 2.1 -> 8.8 s，方形 2.2 -> 9.2 s）。

**湿皮肤人脸特写（2026-10-29，为匹配用户样图而生成的片段，M5，int8 窗口）**

为匹配用户展示的对比图（湿润后梳的金发、带水珠的闪光皮肤、暖光、微笑与四分之三侧转），在应用中以相同提示词和种子（20261029）生成了 5 秒片段，尺寸 544x960（portrait-large，964 s）和 256x448（portrait-small，140 s）。集合：`~/Movies/H3MacPi/skin-eval-2026-10-29/`（片段、裁剪表、脚本）。用两种方式测量。

(a) 真实工作流：每个生成片段经应用 API 用五种方法放大 2x，对第 46 帧的人脸裁剪做无参考评分（544x960：脸颊、鼻子和嘴，600x700；256x448：眼到嘴，400x460）；没有真值。544x960 时 4x 路径的 2176x3840 中间结果超出内存预算，静默回退到直接 2x（输出逐帧相同，46 s）；256x448 时它运行了（11 -> 39 s）。

| 输入 | 方法 | 时间 | 人脸 MUSIQ↑ | 人脸 MANIQA↑ | 人脸闪烁↓ |
|---|---|---|---|---|---|
| 544x960 | 标准 / MetalFX | 1 s / 1 s | 56.3 / 57.9 | 0.247 / 0.228 | 5.33 / 5.66 |
| 544x960 | Real-ESRGAN General | 13 s | 62.5 | 0.268 | 5.19 |
| 544x960 | SwiftVR 2x | 47 s | **70.1** | **0.331** | 6.23 |
| 256x448 | 标准 / MetalFX | 1 s / 1 s | 56.7 / 59.2 | 0.391 / 0.385 | 4.87 / 5.25 |
| 256x448 | Real-ESRGAN General | 3 s | 65.8 | 0.419 | 4.85 |
| 256x448 | SwiftVR 2x / 4x 再 1/2 | 11 s / 39 s | **72.4** / 72.2 | 0.526 / **0.608** | 5.81 / 5.54 |

(b) 有真值：生成片段的第 30 到 62 帧即真值，输入是其 bicubic 一半，每种方法复原它（`h3_vsr_run`；Real-ESRGAN 通过应用，从输入的 x264 crf 6 编码）。这里 4x 再 1/2 在 544x960 也放得下（1088x1920 中间结果）。

| 真值 | 变体 | PSNR | LPIPS↓ | 闪烁 | 人脸 PSNR | 人脸 LPIPS↓ | 人脸 MUSIQ | 人脸 MANIQA |
|---|---|---|---|---|---|---|---|---|
| 544x960 | Lanczos / Real-ESRGAN | 43.09 / 37.01 | **0.052** / 0.080 | 3.31 / 3.46 | 40.86 / 35.21 | **0.070** / 0.090 | 52.9 / 65.5 | 0.408 / 0.445 |
| 544x960 | SwiftVR 窗口 / 稠密 | 31.55 / 31.70 | 0.119 / 0.115 | 4.13 / 4.07 | 30.25 / 30.39 | 0.143 / 0.141 | 71.0 / 70.4 | 0.513 / 0.518 |
| 544x960 | SwiftVR 4x 再 1/2 | 33.98 | 0.107 | 3.98 | 32.51 | 0.110 | **71.7** | **0.604** |
| 256x448 | Lanczos / Real-ESRGAN | 39.25 / 34.13 | 0.084 / 0.094 | 3.21 / 3.49 | 37.60 / 32.97 | 0.100 / 0.100 | 49.5 / 59.8 | 0.446 / 0.469 |
| 256x448 | SwiftVR 2x（窗口 = 稠密） | 30.01 | 0.102 | 4.21 | 28.79 | 0.095 | 69.8 | 0.564 |
| 256x448 | SwiftVR 4x 再 1/2 | 33.28 | **0.057** | 3.81 | 31.92 | **0.060** | **72.3** | **0.602** |

在 1:1 裁剪上检查（结果是否达到用户样图中 SeedVR2 列的“毛孔可见”观感）：
- **皮肤纹理**：SwiftVR 最清晰地画出毛孔和水珠，并领先每一项无参考分数（人脸 MUSIQ 70 到 72；Real-ESRGAN 60 到 66；标准 50 到 57）。Real-ESRGAN 略微收紧现有形状，不添加毛孔。标准和 MetalFX 保持柔和。
- **重画**：544x960 时直接 2x SwiftVR 重画了眼部区域：睫毛改变形状，源没有的泪沟线出现，眼下的皮肤出现同心波纹（在真实工作流 (a) 和 (b) 中都可见，稠密注意力下也一样）。4x 再 1/2 保持眼睛形状接近真值并消除波纹，残留淡淡的泪沟线。Real-ESRGAN 和 Lanczos 不改变形状。
- **4x 再 1/2 换来什么**：544x960 时人脸 LPIPS 0.143 -> 0.110，PSNR +2.3 dB，闪烁 -4%；256x448 时人脸 LPIPS 0.095 -> 0.060；无参考分数不下降。对样图这样的皮肤特写，4x 再 1/2 胜过直接 2x。但在 544x960 时应用的 4x 路径装不进内存（8.4 Mpx 中间结果）；(b) 能装下只是因为它的输入是一半。
- **保真度**：对真值 Lanczos 最好，SwiftVR 的 PSNR 低 8 到 12 dB。选择取决于目的：标准用来按原样放大生成帧，SwiftVR 用来展示毛孔和水珠。

结论：最接近样图 SeedVR2 列的纹理来自 SwiftVR，最好是 4x 再 1/2。为了让该路径在 544x960 及更大的生成视频上工作，实现了下面的分瓦片。

**空间瓦片（2026-10-29，M5 24 GB，int8）。** 当分段的估算超过 GPU 建议工作集的 90%（本机 19.07 GB）时，引擎把每帧在 32 px 网格上分成相等的瓦片（至少重叠 128 px），用各自的 ReAE 状态和 DiT 前向复原每个瓦片，并用线性斜坡混合（按轴归一化使权重和为 1；`h3_vsr_tile_plan_build` / `h3_vsr_tile_weights`，kernel `h3_vsr_tile_accumulate_f32`；`h3_vsr_check_requirements` 报告网格）。估算加入了每个瓦片的 ReAE 状态（约每像素 210 B）和 F32 合成帧。顺带修复了一个泄漏：`decoded` 每个分段被分配两次（1920x1088 时每分段约 0.7 GB；一次运行中常驻集从 10.6 增长到 12.1 GiB）。

| 情况 | 网格 | 估算 | 峰值活跃 | 第一个分段 | 之后 | 备注 |
|---|---|---|---|---|---|---|
| 544x960 -> 2176x3840（4x） | 自动 = 2 x 2 个 1152x1984 | 16.4 GB | 16.0 GiB | 44 s | 约 40 s | 1 x 3（2176x1376）估算 18.6 GB 并被跳过；强制时峰值 17.4 GiB，速度相同 |
| 272x480 -> 1088x1920 | 一个 | 11.5 GB | 11.7 GiB | 9.7 s | 8.2 s | 修复泄漏后三个分段峰值相同 |

质量（gt-large，272x480 -> 1088x1920 -> 1/2 对真值）：一个瓦片 PSNR 33.98 / 人脸 LPIPS 0.110 / 人脸 MUSIQ 71.7；强制 2 x 2 为 33.88 / 0.108 / 71.2。分瓦片与单瓦片输出相差 40.9 dB（2 x 2）到 44.7 dB（2 x 1），差异均匀分布在每条带 1-2/255，而非集中在重叠处。544x960 的 4x 帧（上述自动网格）在全尺寸下检查：重叠带（脸颊、嘴角）没有线条或台阶。应用的路径（分瓦片 4x 再 Lanczos 1/2）与直接 2x 对比，无真值，同一人脸裁剪：人脸 MUSIQ 55.4 -> 57.3，MANIQA 0.389 -> 0.448，人脸闪烁 6.09 -> 5.69；直接 2x 的眉毛重画（多出的深色毛发）经 4x 后更接近源。

通过应用 API（方法“SwiftVR 4x 再缩小” = `swiftVRFourX`，它取代了早先的开关；`HalvingChunkScaler`：分瓦片 4x，然后标准缩放），这个 544x960、121 帧的片段用了 243 s（直接 2x 为 42 s：约 5.5 倍）。第一次运行与一个重型分析脚本共享机器，用了 15 分钟，因此应把 GPU 和 RAM 留给它。合成测试：`tests/test_vsr_session.c`（强制 2 x 2 运行确定性地返回每一帧，与单瓦片运行相差 26 dB，放不下的网格被拒绝）和 `tests/test_vsr.c`（布局与权重和）。

### 附录 A.4：Open-H3 重新生成的门控实验（2026-10-31，M5 24 GB，分支 regen-api）

§11.3 的门控实验已运行。实现（从 main 开出的分支 `regen-api`）：(1) `h3_params.initial_latent_path` 和 `video_sigmas[]`（起始潜变量和任意 σ 列表；潜变量文件的音频固定为干净并透传），(2) `h3_latent_upscale.c`（LBH 3D-conv 潜变量放大器，与作者节点在 fp32 下一致到 122–126 dB，相对 L2 2e-6；960×544 × 37 个潜变量帧 → 1344×768 用 19 s，峰值 5.8 GB），(3) LoRA 加载器中的 AdaLN 曲线分支支持（`adaln_proj.linear` 的 `lora_A/B` 和 NVIDIA 的 `curve_A/B` 作为 `B·A` 加到曲线型检查点的 [96768, 8] 投影上；`H3_LORA_NO_ADALN=1` 禁用它），(4) CLI 的 `H3SPIKE_INITIAL_LATENT` / `H3SPIKE_SIGMAS` / `H3SPIKE_LORAS`、`h3_latent_upscale` 和 `tools/dump_latent_upscaler_fixture.py`。

**已验证的事实**

- 潜变量归一化：作者节点的 24 个 `LATENTS_MEAN/STD` 值与 VAE 配置的 `latents_mean/std` **完全相同**（差 0）。ComfyUI 的 H3 潜变量（`samples`）是经 VAE 封装归一化的 DiT 空间潜变量；节点在送入网络前再次应用同样的常量，并对输出反归一化。NVIDIA 的流水线也把归一化潜变量交给节点，因此行为相同。本移植对 `.h3lt` 潜变量做同样的事。
- **Sharp AdaLN 曲线分支是空的。** 在 LMS Sharp v1.0 LoRA 文件和 NVIDIA 的 `sharp_curve_branches.safetensors` 中，所有 50 个块的 `B` 都恰好为零（`A` 非零，最大 0.354）。因此有无它们输出相同（此处确认逐位相同），在已发布的流水线中它们也是恒等。§11.3-5 的条件（“绝不要凭无分支变体否定”）因分支无效果而满足。
- Kijai 的 refiner LoRA（秩 384，BF16，ComfyUI 布局，QKV 融合，FC1 对半交换）、LightX2V Turbo v1.2 和 LMS Sharp r64 通过现有加载器落到 312 个 linear 上。
- H3 在 1344×768 × 124 帧（37 个潜变量帧，约 37k token）、int8 缓存模式：**每 DiT 步 282 s**，VAE 解码 181 s。3 步重新生成需 1027–1087 s，三个 LoRA 时峰值占用 14.3–15.4 GB，不带时 8.9 GB。

**条件**：应用的活动模型（MiniMax-H3 GGUF，Q4_K 剪枝，曲线型 AdaLN），int8 缓存模式，种子 1。两个草稿：“osaka”（960×544 × 124 帧，抽象数字动态图形，既有生成的潜变量）和“face”（1024×576 × 124 帧，皮肤评估中的女性湿发特写，Turbo 4 步，503 s）。目标 1344×768。A = 潜变量放大 → 在 σ 0.909375/0.857143/0.666667/0 处 3 步，LoRA = refiner r384 + Turbo v1.2 + LMS Sharp r64。B = SwiftVR 2x（int8，窗口注意力）→ Lanczos 到 1344×768（69 s）。C = 草稿用 Lanczos 缩放到 1344×768。指标来自 `tools/quality_metrics.py`（保真度是“与缩放后草稿的接近度”，以 C 为参考，MUSIQ/MANIQA 为无参考，闪烁是相邻帧平均绝对差，人脸为裁剪 380,220,560,320）。

| osaka | 相对 C 的 PSNR | LPIPS | 闪烁 | MUSIQ | MANIQA | 时间 |
|---|---:|---:|---:|---:|---:|---:|
| C 普通缩放 | — | — | 7.04 | 44.6 | 0.282 | — |
| B SwiftVR | 29.9 dB | 0.22 | 5.58 | 51.3 | 0.359 | 163 s（与 A2 同时运行） |
| A0 无 LoRA，3 步 | 22.6 dB | 0.42 | 8.9 | 44.2 | 0.248 | 1036 s |
| A1 refiner+Turbo+Sharp | 20.0 dB | 0.51 | 14.1 | 51.2 | 0.281 | 1032 s |

| face | 相对 C 的 PSNR | LPIPS | 闪烁 | MUSIQ | MANIQA | 人脸 LPIPS | 人脸 MUSIQ | 人脸 MANIQA | 时间 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| C 普通缩放 | — | — | 6.26 | 68.5 | 0.262 | — | 65.3 | 0.394 | — |
| B SwiftVR | 30.8 dB | 0.126 | 6.52 | 76.6 | 0.361 | 0.162 | 70.8 | 0.489 | 69 s |
| A1 refiner+Turbo+Sharp（3 步） | 21.5 dB | 0.275 | 7.05 | 74.0 | 0.328 | 0.291 | 69.1 | 0.501 | 1027 s |
| A1 无分支 | 与 A1 逐位相同 | | | | | | | | 1087 s |
| A2 同样 LoRA，从 σ 0.7 起 2 步 | 24.9 dB | 0.167 | 6.83 | 71.7 | 0.299 | 0.201 | 65.8 | 0.462 | 894 s（与 B 同时运行） |
| A3 refiner + Turbo（无 LMS，3 步） | 22.3 dB | 0.251 | 6.52 | 72.3 | 0.318 | 0.276 | 66.5 | 0.485 | 986 s |
| A4 仅 refiner（3 步） | 22.6 dB | 0.283 | 5.36 | 68.3 | 0.335 | 0.333 | 63.8 | 0.492 | 1060 s |

**目视**：A 重画细节而保持构图和运动（osaka 中的接线图与文字串；face 中的睫毛、毛孔和皮肤颗粒）。原本存在的细节在过程中被替换（左眼下的水珠消失）。B 在保持原细节的同时锐化，皮肤颗粒充足。osaka 中 A 的闪烁翻倍：σ 0.909 的重画表现为闪烁。

**决策（§11.3-5 的标准）**：在 1344×768 上，A 在人脸和皮肤上没有明显优于 B（SwiftVR）。B 领先无参考指标（MUSIQ 76.6 vs 74.0，MANIQA 0.361 vs 0.328，人脸 MUSIQ 70.8 vs 69.1），A 仅在人脸 MANIQA 上略胜（0.501 vs 0.489），B 在保真度和闪烁上明显更好，时间相差 15 倍。A2（从 σ 0.7 起 2 步）更接近草稿（LPIPS 0.167），但无参考指标进一步下降（MUSIQ 71.7，人脸 65.8），仍低于 B。osaka 上 B 的 MUSIQ 与 A1 相当（51.3 vs 51.2），并在 MANIQA、保真度和闪烁上领先。Sharp 分支是恒等，因此条件 2 成立。**所以不推进 1080p / 2K 工作（查询分段和稀疏注意力）。** 重新生成作为独立的“重画同一构图的细节”功能（完成 768p 草稿）可能仍有价值，而非作为放大器；是否产品化是另一个决策。

**许可证干净的配置（2026-11-01 重跑，附录 A.5 第 1 步）**：不带 LMS Sharp 时，A3（refiner + Turbo）比 A1 更软（MUSIQ 74.0 → 72.3，人脸 69.1 → 66.5），闪烁更少（7.05 → 6.52）。仅 refiner（A4）在 3 步内不产生细节（MUSIQ 68.3 = C，人脸 63.8 低于 C），这读作“少步设置依赖 Turbo”，而非“refiner 没有价值”。已发布配置的锐度一部分来自 LMS 的 linear 层 LoRA（非零）。因此在权限可追溯的配置（refiner + Turbo）中，与 SwiftVR 的差距扩大（MUSIQ 72.3 vs 76.6，人脸 66.5 vs 70.8）。把 SwiftVR 固定到 Apache-2.0 时代的修订（附录 A.5）是优先级更高的产品工作。

**未验证／未决**：起始 σ 0.8、4x 等价对比、其他主体（毛皮、文字）、与 NVIDIA 合并 FP32 LoRA（秩 576）的差异、用户的盲看、M1–M4 在 1344×768 的时间（在 M1–M4 等价路径上，`H3_NAX=0` 配 SSD 流式，潜变量放大器与 M5 路径逐位相同，带三个 LoRA 和曲线分支的重新生成 API 在 256² 运行；两者都已检查）。未为潜变量放大器加入合成权重的 `make test` 用例（只有真实权重参考对比）。

**作为选项发布（2026-11-01，分支 seedvr2-tier）**：尽管有上述决策，重新生成仍在 Enlarge Video 中作为“Open-H3 重新生成（由 H3 重画，最高 1344×768；非常慢，实验性）”提供，用于决策留下的“重画同一构图的细节”用途，采用许可证干净的配置（refiner + Turbo v1.2，无 Sharp）。已构建：`h3_lora_extract.c`（附录 A.5 第 3 步：在设备上把 NVIDIA 合并 FP32 文件的秩 0–383 切成 BF16，4.15 GB，在 `make test` 中用合成合并测试）、`h3_latent_file_info`、`initial_latent_path` / `video_sigmas` 的 Swift 桥接、`H3LatentUpscaler` / `H3LoRAExtract`、`OpenH3Regenerate.swift`（尺寸：倍率尺寸取整到 32 的倍数，并沿宽高比降到 768×1344 画布，输出即画布；引擎的渲染加宿主放大路径需要精确宽高比的渲染画布，而 1920×1088 只能从 960×544 得到，因此不使用）、带 MiniMax H3 Community License 声明的设置面板、固定修订的 SHA-256 校验、合并文件的提取与删除、存在时从 LoRA 文件夹取 Turbo。只有拥有完整长度自身潜变量的项目片段才符合条件。`TECHNICAL.md` 的“Regeneration on H3's own canvas”有细节。在应用中测量（M5 24 GB，int8 缓存模式）：256×256 × 39 帧 → 512×512 用 1:25，672×384 × 56 帧 → 1344×768 用 5:36（面板按本附录的帧 × 像素估算，后者为 7:43）。小尺寸时重画可能改变物体（红球变成苹果）；1344×768 时构图如本附录所述保持。

### 附录 A.5：哪些版本、在哪些许可证下（2026-11-01 检查）

为了把 Open-H3 视为“也可以商业选择”的选项，§11.4 的方针（显示实际获取版本所附的许可证）已从一手来源确定下来。判断属于用户和律师；这里记录已核实的事实及其隐含的实现方针。

| 资产 | 版本 | 声明的许可证 | 与本地文件的关系 |
|---|---|---|---|
| SwiftVR 权重（transformer 20.0 GB、reae、prompt_embedding） | HF `H-oliday/SwiftVR`。权重上传于 2026-06-02/06-08。README 在修订 `5e89ae51d1`（2026-09-24）之前声明 `license: apache-2.0`；在 `a0b09461bd`（2026-10-10）改为 Research License | 现在：SwiftVR Research License 1.0（2026-10-10 生效；商业使用需事先书面授权）。**第 14 条“Historical Releases”**：“先前以 Apache License 2.0 发布的模型版本仍受 Apache License 2.0 约束。本许可证中的任何内容都不会追溯撤销先前许可证有效授予的权利。” README 也这样说 | 三个文件的 SHA-256 在 `5e89ae51d1`（Apache-2.0 时代）和当前 main 上是**相同的 LFS 对象**（transformer `f7ade5b8…`、reae `c915205d…`、prompt `cc4cf7b9…`）。2026-10-29 获取的本地副本具有相同哈希，即与 Apache-2.0 下发布的版本逐字节相同 |
| LightX2V Turbo v1.2（`minimax_h3_fl2v_turbo_4step_v1.2_768p_bf16.safetensors`） | HF `lightx2v/Minimax-h3-Turbo`。文件上传于 2026-09-04。README 从 `3ec17a324c`（2026-09-10，Open-H3 固定的修订）到 `a29e57d195`（2026-10-16）声明 `license: apache-2.0`；从 `9bc1f3c040`（2026-10-19）起无声明，无 LICENSE 文件 | Apache-2.0（该修订的声明）。当前 main 无声明 | 本地文件的 SHA-256 `c3d4a2cf…` 等于该修订的 LFS 对象和 Open-H3 `lora_config.json` 中记录的哈希 |
| Open-H3 refiner LoRA（合并 FP32 12.5 GB；refiner 源 8.30 GB） | HF `Efficient-Large-Model/Open-H3-Regenerate-2K` | MiniMax H3 Community License（与基础模型相同）。合并的 Turbo 和 LMS 部分“遵循各自的许可证” | 未获取合并文件。实验使用 Kijai 的秩 384 提取（无声明） |
| 潜变量放大器 | HF `LBH-123-AI/Minimax_h3_latent_Upscaler` / GitHub | Apache-2.0（HF 和 NVIDIA 的捆绑副本）/ MIT（GitHub） | 已获取（NVIDIA 的副本，691 MB） |
| LMS Sharp r64 | HF `Alissonerdx/Minimax-H3-ComfyUI` | `LICENSES.md` 只涵盖 Character Swap / Motion Transfer 许可证，未提及 Sharp → 未确认 | 排除在默认配置之外 |
| MiniMax H3 本身 | HF `MiniMaxAI/MiniMax-H3` | MiniMax H3 Community License：地域为全球但不含欧盟、英国、韩国和美国；年收入超过 2000 万美元需单独授权；商业 UI 上显示“MiniMax H3”和“Powered by MiniMax H3”声明；不得在地域外使用或展示，包括 Outputs（V.4）；对让他人生成 Outputs 的服务有保障义务（V.5） | 应用现有声明适用于此 |

**实现方针**

1. 从**固定的 Apache-2.0 时代修订（`5e89ae51d1`）**下载 SwiftVR，而非当前 main；获取时校验并记录三个文件的 SHA-256，并显示该版本的 Apache-2.0 许可证和 NOTICE（Apache-2.0 的声明和变更标注条件仍然适用）。没有理由切换到 Research-License 副本：对象完全相同。
2. 以同样方式记录 Turbo v1.2 的依据（修订 `3ec17a324c` 和 SHA-256）。应用使用用户添加的 LoRA，因此把该依据附到库的显示中。
3. 若 Open-H3 成为选项，通过**在设备上从 NVIDIA 的合并 FP32 文件提取秩 0–383** 获得 refiner 部分（Kijai 的元数据命名相同范围）。提取不产生权限，因此保留清单，记录源修订、SHA-256、提取范围、缩放和许可证文本，并显示 MiniMax H3 Community License（及其条件）。大小：BF16 约 4.15 GB（8.30 GB FP32 的一半；早先 3.4 GB 的估算有误）。
4. 绝不显示“可商业使用”。显示每个资产的许可证名称和条件（地域、收入、声明），并同时保留生成源片段的模型和 LoRA 记录。

**实现（2026-11-01，分支 `swiftvr-apache-pin`）**：方针 1 和 2 已进入应用。`SwiftVRModel`（`SwiftVRModelSetup.swift`）把下载固定到修订 `5e89ae51d17b564b40cb14029002b48a83c2ff50`，拒绝 `lfs.oid` 与固定值不同的 Hugging Face 列表，下载后对每个文件做哈希并与固定 SHA-256 比较（不同的文件会被删除：基于大小的续传否则永远无法修复它），并在权重旁写入 `H3VSR_PROVENANCE.json`（仓库、修订、声明、每个文件的 SHA-256 和大小、检查时间）和 Apache License 2.0 文本（该修订 README 指向的 GitHub LICENSE，提交 `6f54009b`，SHA-256 `3c4b0667…`；Hugging Face 修订没有 LICENSE 文件）。设置面板链接声明 README、Apache-2.0 文本和当前 Research License（第 14 条），显示来源和检查行，并为从未检查过的已转换安装提供“对照源检查”。`GET /api/upscalers` 返回 `revision`、`declared_license`、`verified` 和 `verified_at`；`POST /api/upscalers/swiftVR/setup` 启动同一链路。`commercial_use_allowed` 已从引擎的 `h3_vsr_info` 移除（引擎不判断许可证）。Turbo v1.2 由 LoRA 库按 SHA-256 `c3d4a2cf…` 识别（只对大小匹配的文件做哈希），并显示“记录来源：lightx2v/Minimax-h3-Turbo 修订 3ec17a32（2026-09-10）……该修订的 README 声明 Apache-2.0……当前版本无声明”（`ModelLibrary.knownLoRAProvenance`；`GET /api/loras` 中的 `sha256` 和 `provenance`）。UI 中方法名里的“research”已去掉。

### 附录 A.6：SeedVR2-3B（MLX-Swift 移植，INT8）门控实验（2026-11-01，M5 24 GB）

**原因。** 一个提案：提供两个层级，SwiftVR（标准、快）和 SeedVR2-3B INT8（高质量、慢），后者通过 `xocialize/seedvr2-mlx-swift`（MLX-Swift，无 Python，INT8 约 4 GB，Apache-2.0）引入，而无需完整移植。用附录 A.4 的人脸片段评估：先看一手来源，再在本 Mac 上测量。

**一手来源。**

| 项目 | 已确认的内容 |
|---|---|
| SeedVR2 本身 | `ByteDance-Seed/SeedVR2-3B`：HF tag `license:apache-2.0`；GitHub README 说“SeedVR and SeedVR2 are licensed under the Apache 2.0”。其 Limitations：对轻度退化的输入（例如 720p AIGC 视频）倾向于过度生成细节和过度锐化，尤其是在小分辨率（480p）下。官方推理：一块 H100-80G 上 100×720×1280 |
| INT8 权重 | `mlx-community/SeedVR2-3B-mlx-int8`（2026-06-06，tag apache-2.0，`pipeline_tag: image-to-image`）：transformer 4.22 GB + VAE 0.50 GB + pos_emb，int8 组 64。三个文件的 SHA-256 与 HF LFS id 匹配（`4f0d2b37…`、`a2efbfb3…`、`d2e06cad…`）。保存在 `~/models/seedvr2/` |
| MLX-Swift 移植 | `xocialize/seedvr2-mlx-swift`：1 星，最后推送 2026-06-15，**无 LICENSE 文件**（README 和 SPDX 头写 MIT），固定到 mlx-swift 0.31.x。其 oracle 是 mflux 的 SeedVR2，一个**静图**放大器。API 是 `upscale(processedImage: [B,3,H,W])`（一帧），条件 mask 也是一帧，VAE 解码不分瓦片，预处理、分瓦片和颜色校正留给宿主。仅对 T=1 在 CPU 上验证过一致性。捆绑的 CLI 只检查权重能否加载。构建需要 Xcode 的 Metal Toolchain（839 MB 组件，本 Mac 没有） |
| 提案引用的测量 | `lpalbou/mlx-gen` 的报告（Python、MLX、MIT、需要 ffmpeg）。M4 Max 128 GB、384×288、121 帧、1x：SwiftVR 11.5 s，3B 471 s（MLX 峰值 57.9 GB），7B 459 s。M5 Max 128 GB、320×240、149 帧：3B 1x 71 s / MLX 峰值 14.6 GB；**3B 2x（640×480 输出）539 s / MLX 峰值 34.4 GB / 最大 RSS 27.4 GB**。提案的“2x 时 34.4 GB”是 640×480 输出；本方案的 1344×768 有 3.4 倍像素。mlx-gen 拒绝小于 29 帧的分段，并自报 480×360 的 1x 每分段约需 70 GB |

所以不存在“原生 Swift 视频 SeedVR2”。只有一个仅静图路径被验证过的 Swift 移植，以及一个内存数字假设 128 GB 机器的 Python 视频实现。

**本 Mac 上的测量（M5 24 GB，INT8，为移植加入评估驱动 `seedvr2-frames`）。**

| 实验 | 结果 |
|---|---|
| 一次一帧（T=1，移植验证过的路径），1344×768，124 帧，种子 42 | **每帧 19.6 s**（编码 4.7 + DiT 4.1 + 解码 10.8），124 帧共 **40.7 分钟**。GPU 峰值 13.7 GB，进程峰值占用 16.8 GB（MLX 缓存限制为 2 GB；不限制的试验中为 18.8 GB）。同一输入上 SwiftVR 用 69 s，Open-H3（A1）1027 s |
| 5 帧分段（T=5），672×384 | 机械上能跑，但解码 2 个潜变量帧返回 **8 帧**（应为 4(T'−1)+1 = 5）：移植的 VAE 时间轴（因果首帧）未验证，哪个输出帧对应哪个输入也未定义。GPU 峰值 18.0 GB，每 5 帧 25 s（解码 17.5 s）。1344×768 有 4 倍像素，所以**即使 5 帧分段也装不进 24 GB** |
| 颜色校正 | 输出比输入更暗更红（平均亮度 85 vs 92）。也测量了带移植的 LAB 小波颜色迁移（mflux 的默认后处理）、以输入为风格的版本 |

指标（附录 A.4 的人脸集；保真度相对普通缩放 C，人脸为 380,220,560×320 裁剪）：

| 变体 | PSNR | LPIPS↓ | MUSIQ | MANIQA | 闪烁 | 人脸 PSNR | 人脸 LPIPS↓ | 人脸 MUSIQ | 人脸 MANIQA | 时间 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| C 普通缩放 | — | — | 68.5 | 0.262 | 6.26 | — | — | 65.3 | 0.394 | — |
| B SwiftVR | 30.8 | 0.126 | **76.6** | 0.361 | 6.52 | 29.3 | **0.162** | 70.8 | 0.489 | 69 s |
| A1 Open-H3（3 个 LoRA） | 21.5 | 0.275 | 74.0 | 0.328 | 7.05 | 22.4 | 0.291 | 69.1 | 0.501 | 1027 s |
| D SeedVR2-3B int8，逐帧 | 22.5 | 0.171 | 75.4 | **0.377** | 6.92 | 21.6 | 0.217 | 70.7 | **0.571** | 2443 s |
| D + LAB 颜色迁移 | 25.8 | 0.157 | 75.3 | 0.373 | 6.69 | 25.4 | 0.203 | 71.5 | 0.565 | +24 s |

目视（第 60 帧，`seedvr2-eval/cmp4_*.png`；从左到右 C、SwiftVR、SeedVR2、SeedVR2 + 颜色迁移）：SeedVR2 **把眼睛画得更大**（更大的虹膜、像化妆一样浓密的长睫毛），**在眼下凭空造出源没有的皱纹纹理**，擦掉脸颊的雀斑换成油光皮肤，并把肤色推向橙色和红色（颜色迁移恢复了色调，而非纹理）。水珠保留，甚至被强调。这正是官方 README 警告的行为：对轻度退化的输入过度生成细节，而本方案的输入（干净的 AI 渲染，被放大）正是这种情况。SwiftVR 在相同位置锐化，同时保持源的形状（眼睛大小、雀斑）。

**决策。** **暂不采纳**，理由有三。(1) 提案所依赖的“原生 Swift SeedVR2”只有静图：没有视频路径（时间 VAE、分段、分瓦片），无论验证与否。写一个并与官方实现核对，工作量相当于 SwiftVR 移植（§6）。(2) 在 24 GB 上，即使验证过的逐帧路径在 1344×768 也需要 16.8 到 18.8 GB 占用和 40 分钟（SwiftVR 的 35 倍），多帧分段装不下。(3) 质量并未成为“比 SwiftVR 更保持素材自然的高质量模式”。无参考分数相当（MUSIQ 75.4 vs 76.6，MANIQA 更高），但它改变人脸身份（眼睛大小、雀斑、皱纹），在保真度上远落后于 SwiftVR。提案所希望的特性——保留源的纹理——出现在退化的真实素材上，而非本方案的输入上。

重新考虑的条件：在 Apple Silicon 上**作为视频**验证过的实现（5 帧或更多分段在 1344×768 下装进 24 GB，时间 VAE 与官方一致），或目标变为复原退化的真实素材。即使那时，采用 `seedvr2-mlx-swift` 也意味着解决其缺失的 LICENSE 文件和 mlx-swift 依赖（构建需要 Metal Toolchain；偏离应用的 C/Metal 设计）。权重的 Apache-2.0 已确认；许可证不是障碍。

遗留：`~/models/seedvr2/SeedVR2-3B-mlx-int8` 中的 INT8 权重（4.7 GB，已记录 SHA-256）、移植的克隆和评估驱动（临时），`~/Documents/work/h3c/seedvr2-eval/` 中的输出和对比图（人脸片段留在本地）。本 Mac 上安装了 Xcode 的 Metal Toolchain（839 MB）。

### 附录 A.7：引擎中的 SeedVR2-3B（2026-11-01，M5 24 GB，分支 seedvr2-tier）

**原因。** 看了附录 A.6 的帧后，用户认为 SeedVR2 对细节（睫毛、虹膜、毛孔）的渲染优于 SwiftVR。障碍是时间、内存和缺失的视频路径，而非质量，因此 SeedVR2-3B 在引擎中（`h3_seedvr2.c`）实现为逐帧、细节优先的方法，标记为实验性：“SeedVR2（AI 超分辨率，细节优先；非常慢，实验性）”。

**已构建的内容。**

| 部分 | 方式 |
|---|---|
| 权重 | 按原样读取 MLX affine 8 位导出（`mlx-community/SeedVR2-3B-mlx-int8`，修订 `9dbcb304`，2026-06-06，模型卡 `apache-2.0`；上游 ByteDance-Seed Apache-2.0）：每 64 组 `w = scale * q + bias`（每个 uint32 四个值，F16 scale 和 bias），加载时在 GPU 上反量化为 BF16（`h3_sv2_dequant_q8_bf16`，1.5 s，6.5 GB 常驻）。无缓存文件。共享块的文本副本不加载。VAE 的 F16 权重转为 F32 |
| 常量 | t = 1000 的时间嵌入（正弦 → 两个 SiLU linear → 15360）在宿主上运行一次；每个块的六个调制向量（emb + 其 `ada.params_*`）和输出调制是 F32 向量。`txt_in(pos_emb)` 在 GPU 上运行一次 |
| Transformer | 32 个块（10 个双流、22 个共享，最后一个不处理文本），BF16 行：`rms_mod`（RMSNorm × scale + shift）、融合 QKV linear、一个 kernel gather 每个窗口的行、按头对 q/k 做 RMS 归一化并旋转（窗口相对 3D RoPE：21 个频率 × 3 轴，文本位置 = token 索引，视频时间位置 = 58）、按等窗口长度类批量 SDPA（窗口最多 15×27 token 加 58 个文本 token）、文本 token 的输出跨窗口平均、SwiGLU 6912 经现有融合 MLP 图。patch 顺序 (ph, pw, c) 和 unpatch 顺序在宿主上打包（潜变量很小） |
| 窗口划分 | mflux 的规则（token 网格缩放到 45×80，3×3 窗口，奇数块半窗口移位，Python 的截断 `int()`），由 `tests/test_seedvr2.c` 对从参考代码生成的列表检查：512×288 4/4 窗口，672×384 4/9，1344×768 16/16，1920×1088 25/30 |
| VAE | 一帧（T = 1）：每个因果 3D 卷积的时间 tap 看到同一帧，因此 (O, kt, kh, kw, I) kernel 在加载时对 kt 求和为 2D OIHW kernel；下采样器的 stride-2 tap 和 Upsample3D 的 1×1 扩展（保留时间切片 0）同样处理。F32 channels-last，padding 在 MPSGraph 卷积内（`h3_gpu_conv2d_padded_f32`），GroupNorm + SiLU 在输入不再需要处原地，最佳适配缓冲池 |
| 流水线 | GPU 上的 PIL bicubic（a = −0.5，半像素中心）到输出尺寸，黑色填充到 16 的倍数，编码（× 0.9152），`[noise, latent, mask]`，t = 1000 处一个速度，`z = noise − v`，解码，裁剪，以及参考的小波（5 级）+ 从输入做 L*a*b* 直方图迁移（宿主上 4096 桶 CDF 匹配，LUT 在 GPU 上应用）。噪声每个视频一个种子，每帧相同 |
| 应用 | `VideoUpscaler.seedVR2`、`SeedVR2ModelSetup.swift`（固定修订、列表检查和下载后 SHA-256、`H3VSR_PROVENANCE.json`、上游 LICENSE 文本）、模型管理器行、`GET /api/upscalers` 字段、`POST /api/upscalers/seedVR2/setup`、字符串、指南、声明 |

**一致性**（`tests/test_seedvr2.c` 对 MLX-Swift 移植在 512×288 帧上的 dump，移植本身与 mflux 一致性锁定）：

| 阶段 | 结果 |
|---|---|
| 编码器 stage 0–6 | conv_in 73 dB，然后在原始块输出上 43.5 / 32.6 / 20.6 / 19.5 / 16.2 dB（相对 RMS 0.2–0.4 %；参考在每个 GroupNorm 后转为 bf16，本引擎保持 F32），潜变量 45.7 dB |
| Transformer | block 0 51 dB；32 个 BF16 块后预测相对 RMS 1.3 %（33.9 dB） |
| 解码器（在参考潜变量上） | 67.6 dB |
| 颜色迁移 | 67.5 dB |
| 从本引擎自身各阶段得到的整帧 | 颜色迁移前 52.4 dB，后 53.1 dB |

途中发现的 bug，值得记住：张量在 `h3_gpu_submit` 之前释放会被 GPU 读成零（编码器的输入）；`h3_gpu_linear_bf16` 需要 BF16 bias（F32 bias 改由 `bias_gate_add` 相加）；MLX 在 safetensors 中写 `"__metadata__": null`（解析器现在接受）；`h3_gpu_tensor_write_bf16` 拒绝 I8 张量（帧用 `from_i8` 上传）。

**速度与内存（M5 24 GB，672×384 → 1344×768，附录 A.4 的人脸片段）。**

| 指标 | 值 |
|---|---|
| 每帧，稳态 | **6.1 s**：编码 1.3–1.4 s，transformer 1.9 s，解码 2.8 s（GPU 同步的阶段时间；transformer 受每帧约 800 次 MPSGraph 操作的编码限制，而非 GPU；VAE 的 MPSGraph F32 卷积运行在 3–4 TFLOP/s） |
| 124 帧 | 888 s（`make test` 共享 GPU 时每帧 7.2 s）；A.6 的 MLX-Swift 移植用了 2443 s |
| 峰值活跃 GPU 内存 | 10.9 GiB（权重 6.5 GB；解码器在 768×1344 的 256 通道阶段约持有三个 1.06 GB 的 F32 平面） |
| 模型加载 | 从页缓存 1.5 s（4.2 GB transformer 文件逐块读取并反量化） |

人脸集上的指标（保真度相对普通缩放 C，人脸为 380,220,560×320 裁剪；重复 A.6 的行）：

| 变体 | PSNR | LPIPS↓ | MUSIQ | MANIQA | 闪烁 | 人脸 PSNR | 人脸 LPIPS↓ | 人脸 MUSIQ | 人脸 MANIQA | 时间 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| C 普通缩放 | — | — | 68.5 | 0.262 | 6.26 | — | — | 65.3 | 0.394 | — |
| B SwiftVR | 30.8 | 0.126 | 76.6 | 0.361 | 6.52 | 29.3 | 0.162 | 70.8 | 0.489 | 69 s |
| D 移植 + LAB 迁移（A.6） | 25.8 | 0.157 | 75.3 | 0.373 | 6.69 | 25.4 | 0.203 | 71.5 | 0.565 | 2467 s |
| **E 本引擎** | 26.0 | 0.151 | 76.1 | **0.378** | 6.87 | 25.7 | 0.202 | **72.3** | **0.569** | 888 s |

E 复现了移植的输出（第 60 帧，`seedvr2-eval/cmp_engine_f60.png`：相同的睫毛、虹膜、毛孔和眼下纹理；颜色迁移到眼睛看也相同），无参考分数略好；与 SwiftVR 的保真度差距和 A.6 描述的身份变化不变，因为它们是模型本身的。闪烁略高于移植（6.87 vs 6.69）：逐帧方法，整个视频一个噪声。

**决策。** 作为实验性方法与 SwiftVR 并列发布在分支上，面板中写明时间和漂移。任何地方都不是默认。后续工作按预期收益排序：(1) M5 上 VAE 用 TensorOps tap 卷积（`h3_gpu_vsr_tapconv_bf16`，BF16 激活）——编码 + 解码的 4.2 s 应降到约 1 s；(2) transformer 中更少的图启动（1.9 s 是 CPU 编码）；(3) M5 上按行 int8 的 linear（质量待测：导出已是 8 位）；(4) 人脸之外的片段（动漫、风景、暗部）再决定“细节优先”是否应成为默认；(5) 1920×1088 的内存（约 2 倍激活，加权重 15 GB）和 16 GB Mac，目前 `h3_seedvr2_check_requirements` 会拒绝。

遗留：`~/Documents/work/h3c/seedvr2-eval/` 增加了 `cmp_engine_f60.png`、`metrics-E_engine_seedvr2.json`、`E_engine_seedvr2_1344x768.mp4` 和 512×288 参考输入；移植的 dump 工具（`Sources/DumpRun`，带 VAE 阶段钩子）在本会话的临时克隆中，不属于仓库。

**速度工作（同一天，M5 24 GB，672×384 → 1344×768）。**

| 步骤 | 每帧 | 相对参考（512×288，整帧） | 峰值活动内存 |
|---|---:|---:|---:|
| 最初测量：F32 MPSGraph VAE、BF16 transformer | 6.1 s（编码 1.4、DiT 1.9、解码 2.8） | 52.4 dB | 10.9 GiB |
| VAE 使用 TensorOps BF16 网格（`h3_gpu_vsr_tapconv_bf16`、网格 GroupNorm、网格 shuffle；注意力块仍为 F32） | 4.0 s（编码 0.7、DiT 1.9、解码 1.2） | 51.5 dB（编码器 latent 40.6，而非 45.7 dB：BF16 激活） | 9.5 GiB |
| 文本流 128 行，MLP 为两个 linear + SwiGLU（每个 transformer linear 都走 direct TensorOps 内核；MPSGraph 启动消失） | 4.0–4.15 s：DiT 受 GPU 限制为 1.9 s，而不是最初以为的编码限制（现在每帧编码 7 ms） | 51.7 dB | 9.5 GiB |
| Transformer linear 逐行 int8（`h3_gpu_quantize_weight_int8` 处理导出的按组 8 位） | 3.2 s（DiT 1.2 s），常驻 3.3 GB | **41.8 dB**（DiT 预测相对误差 5.1%；MLP 贡献最大：保持 fc1/fc2 为 BF16 可得 47.6 dB，除注意力投影外全部保持可得 52 dB） | 6.5 GiB |

保留：网格 VAE 和 direct linear；int8 保持**关闭**（`H3_SV2_INT8=1` 或 `params.int8`），因为此方法存在的意义就是细节，而第二次量化会用 10 dB 换 0.8 s。NAX BF16 linear 的行拆分和 Morton 变体在 4032 行时没有差别。池化网格缓冲区在 GroupNorm 后必须清零边框行（归一化只写内部；第一次运行在新鲜的零缓冲区上侥幸通过，第二次读到了垃圾填充，在 512 通道阶段为 7%）。960×544 → 1920×1088：每帧 10.3 s（编码 2.5、DiT 4.2、解码 3.4），12.7 GiB。`h3_seedvr2_check_requirements` 现在按张量硬件估算每百万像素 4.8 s 和 3 GB（无张量硬件为 15 s 和 4.5 GB），不含常驻权重。

**其他片段（附录 A.3 的集合，每段 33 帧，从半尺寸输入 2 倍放大，相同裁剪；standard = Lanczos，SwiftVR = int8 窗口注意力；保真度对照全尺寸源）。**

| 片段 | 变体 | PSNR | SSIM | LPIPS↓ | MUSIQ | MANIQA | 闪烁 | 人脸 PSNR | 人脸 LPIPS↓ | 人脸 MUSIQ | 人脸 MANIQA | 秒/帧 |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| anime-face 336×192→672×384 | standard | 34.9 | 0.965 | 0.087 | 52.7 | 0.284 | 4.10 | 31.2 | 0.131 | 31.1 | 0.245 | — |
| | SwiftVR | 25.6 | 0.853 | 0.103 | 73.4 | 0.432 | 5.59 | 22.2 | 0.113 | 50.2 | 0.355 | — |
| | SeedVR2 | 26.3 | 0.852 | 0.129 | **74.5** | **0.533** | 5.84 | 22.4 | 0.120 | **58.7** | **0.442** | 0.96 |
| face-photo-square 256→512 | standard | 35.8 | 0.962 | 0.105 | 69.2 | 0.351 | 1.21 | 34.5 | 0.081 | 39.9 | 0.351 | — |
| | SwiftVR | 29.3 | 0.898 | 0.079 | **78.4** | 0.548 | 1.33 | 26.6 | 0.077 | 57.7 | 0.508 | — |
| | SeedVR2 | 30.0 | 0.884 | **0.070** | 77.6 | **0.613** | 1.76 | 27.2 | **0.064** | 58.8 | 0.514 | 0.95 |
| face-photo-tall 512×896→1024×1792 | standard | 48.6 | 0.995 | 0.012 | 42.1 | 0.311 | 5.96 | 44.6 | 0.021 | 44.7 | 0.351 | — |
| | SwiftVR | 30.1 | 0.921 | 0.105 | 64.3 | 0.361 | 5.91 | 26.9 | 0.172 | 63.1 | 0.429 | — |
| | SeedVR2 | **34.3** | **0.935** | 0.108 | **69.4** | 0.361 | 6.51 | **30.3** | **0.142** | **68.3** | **0.471** | 8.5 |
| leopard-man 960×544→1920×1088 | standard | 48.4 | 0.993 | 0.014 | 42.5 | 0.193 | 4.23 | 44.2 | 0.012 | 51.4 | 0.366 | — |
| | SwiftVR | 28.8 | 0.850 | 0.265 | **70.9** | 0.296 | 5.45 | 25.1 | 0.263 | **75.6** | 0.507 | — |
| | SeedVR2 | **31.3** | **0.896** | **0.223** | 69.0 | 0.265 | 5.57 | **26.0** | **0.226** | 74.6 | **0.534** | 10.1 |
| face-real-webcam 800×544→1600×1088（真实） | standard | 48.3 | 0.994 | 0.015 | 33.5 | 0.220 | 0.99 | 48.5 | 0.015 | 40.1 | 0.208 | — |
| | SwiftVR | 29.6 | 0.923 | 0.158 | **64.8** | **0.367** | 1.42 | 30.3 | **0.130** | 59.3 | **0.309** | — |
| | SeedVR2 | **33.3** | **0.926** | 0.172 | 58.6 | 0.291 | 1.78 | **33.5** | 0.171 | 59.0 | 0.244 | 8.1 |

（三个大片段是把生成或拍摄的视频缩小一半得到的，因此普通缩放在那里对源得到 48 dB：两种 AI 方法都会重绘，按这个指标都会损失保真度，重要的是它们之间的差距。时间是本引擎在 M5 上的每帧时间；SwiftVR 对 124 帧 1344×768 片段为 69 s。）

第 16 帧裁剪并排（`seedvr2-eval/set-v1/cmp_*.png`：左上为源，右上为 standard，左下为 SwiftVR，右下为 SeedVR2）：

- **face-photo-tall** 和 **leopard-man**：SeedVR2 在所有重要方面都是更好的复原，更接近源（PSNR +4.2 / +2.5 dB，人脸 LPIPS 0.142 vs 0.172 和 0.226 vs 0.263），更锐利（分开的发丝、眼睛的高光；豹子毛发的每一根），而没有 SwiftVR 裁剪的轻微涂抹。
- **anime-face**：大致相当。SeedVR2 保持线稿干净，眼睛高光更清晰（人脸 MUSIQ 58.7 vs 50.2）；其 LPIPS 略差（0.129 vs 0.103）。
- **face-photo-square**：再次是附录 A.6 的情况。SeedVR2 的数值略好（人脸 LPIPS 0.064 vs 0.077），但它把眉毛和睫毛变暗变粗，形成源没有的化妆感；SwiftVR 更柔和、更接近人脸。
- **face-real-webcam**（唯一真实的柔和拍摄）：SeedVR2 是两者中更保守的，最接近源（33.3 vs 29.6 dB），凭空增加的锐度更少（MUSIQ 58.6 vs 64.8）；头发和皮肤看起来自然，SwiftVR 更锐利。
- 每个片段的闪烁都高于 SwiftVR（逐帧复原，一个噪声；平均帧差 +0.2 到 +0.6），在运动中的细纹理上可见为轻微闪烁。

因此，这种方法的性格是一致的：在细节丰富、光线良好的人脸和毛发上最强，在特写人脸上有风险（容易强化化妆或眉毛），在柔和的真实素材上保守。“实验性、细节优先”仍是正确的标签；SwiftVR 仍是默认。

### 附录 A.8：同尺寸增强（2026-11-01，M5 24 GB，分支 seedvr2-tier）

应要求，六个 AI 放大器增加了同尺寸选项（`UpscaleFactor.same`；Standard 和 MetalFX 几乎不会改变，因此未列入）。它们都在六个生成片段上以相同尺寸运行。测量了相对源的 LPIPS（六帧，越低越接近）和闪烁（相邻帧平均绝对差），并以全尺寸查看了中间帧。没有真值，因此这些数字是相对源的距离，而不是质量本身。

| 片段 | 源闪烁 | SwiftVR 4x→1/4 | SwiftVR direct | SeedVR2 | Open-H3 σ0.4 | Real-ESRGAN 通用 |
|---|---|---|---|---|---|---|
| face256 256×448 | 2.90 | 0.040 / 2.85 | 0.159 / 3.89 | 0.104 / 3.31 | 0.057 / 3.33 | 0.042 / 2.86 |
| anime 448×256 | 3.87 | 0.044 / 3.52 | 0.150 / 5.33 | 0.156 / 4.93 | 0.087 / 4.10 | 0.055 / 4.54 |
| portrait 672×384 | 2.50 | 0.027 / 2.54 | 0.084 / 2.94 | 0.077 / 3.31 | 0.047 / 2.46 | 0.042 / 2.71 |
| cat 672×384 | 2.35 | 0.121 / 1.51 | 0.272 / 2.86 | 0.248 / 1.98 | 0.214 / 2.85 | 0.137 / 1.76 |
| dog768 768×768 | 14.37 | 0.162 / 13.06 | 0.246 / 13.91 | 0.240 / 15.02 | 0.229 / 16.58 | 0.095 / 14.06 |
| campus 1344×768 | 3.14 | 0.299 / 2.90 | 0.351 / 4.39 | 0.364 / 4.47 | 0.340 / 4.63 | 0.147 / 3.48 |

时间（672×384，56 帧 / 1344×768，56 帧）：Real-ESRGAN 4 s / 16 s，SwiftVR 6 s / 14 s，4x→1/4 56 s / 135 s（经过 3x），SeedVR2 54 s / 227 s，Open-H3 78 s / 318 s。

- **Open-H3 的标准 σ 0.909 在同尺寸下不可用。** 它会生成一张新画面：女人的头发变了，动漫女孩变成了另一个真人，背景也变了（LPIPS 0.53）。σ 0.7 时人脸和姿态仍会改变。σ 0.4、0.2、0 保持构图和人物，重绘毛线、猫的毛和树叶效果良好。σ 0.3 改变更少，增加也更少。同尺寸默认是 σ 0.4。动漫人脸的表情仍会略有变化，真实树叶仍是同一棵树但叶子不同，闪烁高于源（4.63 vs 3.14）。
- **其他倍率也有同样问题。** 如下面的补充所述，所有倍率的默认都改为 σ 0.4。
- **SwiftVR 4x→1/4 最忠实于源。** 它的 LPIPS 在每个片段上都最低或远低于直接 SwiftVR，六个片段中有五个的闪烁低于源（另一个为 2.54 vs 2.50），无参考分数明显上升。它是同尺寸下的首选。
- **直接 SwiftVR** 增加最多，并沿轮廓画线（猫的胡须、毛线周围）。**SeedVR2** 在人脸上最锐利，但抹掉了毛线的纹理，并在毛发中留下摩尔纹；六个片段中有五个的闪烁高于源。
- **发现并修复了一个既有 bug。** 当视频长度正好分成块（28 + 24n，包括默认 5 秒的 124 帧）时，SwiftVR 的输出会丢失最后三帧：读取结束时没有告诉缩放器这是最后一块，因此引擎从未刷新持有的内容。一帧预读修复了它，124 帧现在输出 124 帧。
- `swiftVRFourX` 在 4x 超过每边 4096 像素（宽于 1024 的视频）时会悄悄回退到直接复原。现在会降到 3x，然后 2x。1344×768 时走 3x：LPIPS 0.351 到 0.299，闪烁 4.39 到 2.90。

自然运动无法从这张表和单帧判断。该比较留给用户看视频。

**应用到所有倍率（同一天）**：三个片段在 1.25x 和 2x 下，比较了 σ 0.909（源配方，三步）、σ 0.7（两步）和 σ 0.4（两步）。表中给出相对 Lanczos 缩放源的 LPIPS，以及闪烁。

| 片段 | 源闪烁 | σ 0.909 | σ 0.7 | σ 0.4 |
|---|---|---|---|---|
| portrait 672×384 x1.25 | 2.50 | 0.171 / 2.47 | 0.100 / 2.49 | 0.087 / 2.38 |
| portrait 672×384 x2 | 2.50 | 0.169 / 3.04 | 0.108 / 2.89 | 0.081 / 2.76 |
| cat 672×384 x1.25 | 2.35 | 0.438 / 3.87 | 0.280 / 2.92 | 0.223 / 2.35 |
| cat 672×384 x2 | 2.35 | 0.416 / 4.20 | 0.273 / 2.95 | 0.210 / 2.27 |
| anime 448×256 x1.25 | 3.87 | 0.457 / 5.01 | 0.216 / 3.79 | 0.193 / 3.32 |
| anime 448×256 x2 | 3.87 | 0.405 / 4.16 | 0.172 / 3.80 | 0.140 / 3.54 |

- **σ 0.909** 在每个倍率下都生成了不同的画面。动漫女孩在 1.25x 和 2x 下都变成了真人陌生人，女人的头发在 1.25x 下变成辫子，在 2x 下她偏绿的眼睛也变成棕色，猫在 1.25x 下变成了花纹不同的猫。首版“保持构图”的说法只建立在 2x 的这一张人像上。
- **σ 0.7** 保持构图，但改变表情（动漫女孩闭着的眼睛和嘴张开）。它比 σ 0.4 增加更多。
- **σ 0.4** 最好地保持人物和构图，其 LPIPS 和闪烁在全部六个条件中都是三者最好的（猫和动漫在 2x 时闪烁等于或低于源）。2x 时的细节（Laplacian）是 Lanczos 的 1.3 到 1.7 倍，但在 1.25x 的猫和动漫上略低于它，其无参考 MUSIQ 常常是三者中最低的。画面平静，失焦部分保持柔和。

**决定**：现在所有倍率的默认是 σ 0.4、0.2、0。它比三步快：672×384 到 1344×768、56 帧从 5:29 降到 4:19。女人的眼睛在 σ 0.4 和 2x 下仍偏棕。自然运动未评判，用户评价很高的 2x 结果是在 σ 0.909 下生成的。

**选择强度（2026-11-02）**：用户对 σ 0.909 的输出评价很高，尽管它是另一张细节更多的画面，因此面板和 API 现在选择重绘程度：Light（σ 0.4、0.2、0，默认）、Medium（σ 0.7、0.494118、0）或 Strong（σ 0.909375、0.857143、0.666667、0），正是上面比较过的调度。在 448×256 到 896×512、73 帧下，三者都与本次比较的视频逐帧一致（相同种子，PSNR 无穷）。Strong 用了 185 s，Medium 和 Light 145 s。强度写入记录（`upscaleStrength`），放大副本的续写也以相同强度放大。

### 附录 A.9：LTX-2.5 Refine Details 门控实验（2026-11-04，在 RTX PRO 4000 Blackwell 24 GB 上生成，在 M5 24 GB 上比较）

**触发。** 一份分析提出，LTX-2.5 的 Refine Details IC-LoRA 值得作为“高质量收尾”放大器做原型。其 22B DiT 放不进 24 GB Mac，因此先在另一台机器（用户的 RTX PRO 4000 Blackwell，24 GB 显存）上检查质量，再决定是否移植。移植的内存策略将是生成器的 SSD 流式读取（按层读取权重），而不是 4 位量化。

**已核对的主要来源。**

| 项目 | 已核实的事实 |
|---|---|
| 模型 | `Lightricks/LTX-2.5`：22B DiT（蒸馏版；ComfyUI int8 文件 21.5 GB）、1.5 GB 视频 VAE、0.4 GB 音频 VAE，以及作为文本编码器的 Gemma-4 12B（int8 15.4 GB）。`Lightricks/LTX-2.5-22b-IC-LoRA-Refine-Details`：rank-128 LoRA，1.31 GB。两者都在 Hugging Face 上受 LTX-2.x Community License 门控 |
| 推荐用法（模型卡） | 输入视频作为条件，1024×576 瓦片，97 帧窗口，重叠 0.5 或更多，8 步，guidance 1.0，LoRA 强度 1.0；输出尺寸对齐到 32 的倍数 |
| 运行器 | `Bambushu/redetail`，驱动 ComfyUI + ComfyUI-LTXVideo 的 CLI。`--cached-cond` 使用 Refine 自带的预计算提示条件，因此无需安装 Gemma。公布数字：97 帧到 1216×2112 在 32 GB 卡上 526 s（约每帧百万像素 2.1 s） |
| Apple Silicon 实现 | `ltx-video-swift-mlx`（MIT）只生成，没有 Refine 路径（视频作为条件），即使 INT4 加 Gemma 也需要约 38 GB |
| 移植估计 | 每步从 SSD 读取 DiT 的 21.5 GB int8 权重（约每步 4 s，可隐藏在计算下），条件预计算。临时磁盘：原始加缓存约 65 GB |

**方法。** 与附录 A.3 相同的三个片段（face-real-webcam、leopard-man、anime-face）缩小一半为 33 帧输入（重新编码为 H.264 crf 8，因此本表中的 SwiftVR 数字与 A.3 略有不同；表中每种方法共享相同输入）。应用的六种方法在 M5 上运行；LTX 通过 redetail 在 RTX 机器上运行（`--cached-cond --scale 2.0 --guide-strength 1.0`），全部 2x。指标为 A.3 的（`tools/quality_metrics.py`：相对源的 PSNR / LPIPS、无参考 MUSIQ / MANIQA、帧间差、人脸裁剪）。比较套件位于 `~/Documents/work/h3c/ltx-refine-eval/`（`README.md`、`compare.sh`、`report.md`；人脸片段保留在本地）。

**结果。**

| 片段 | 方法 | PSNR | LPIPS↓ | MUSIQ | MANIQA | 帧差 | 人脸 LPIPS↓ | 人脸 MUSIQ | 人脸 MANIQA |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| face-real-webcam | 源 | — | — | 37.0 | 0.208 | 0.99 | — | — | — |
| | LTX Refine | 34.4 | **0.066** | 41.2 | 0.251 | **0.78** | **0.054** | 44.8 | 0.224 |
| | SwiftVR | 30.5 | 0.155 | **64.3** | 0.365 | 1.38 | 0.122 | 56.3 | 0.290 |
| | SwiftVR 4x 再缩小 | 32.2 | 0.160 | 67.2 | **0.429** | 1.24 | 0.133 | **59.5** | **0.323** |
| leopard-man | 源 | — | — | 46.2 | 0.190 | 4.32 | — | — | — |
| | LTX Refine | 31.8 | **0.122** | 55.6 | 0.212 | **4.25** | **0.124** | 63.2 | 0.436 |
| | SwiftVR | 29.5 | 0.256 | 70.4 | 0.299 | 5.33 | 0.252 | 75.3 | 0.510 |
| | SwiftVR 4x 再缩小 | 30.3 | 0.318 | **72.8** | **0.393** | 5.50 | 0.251 | **75.5** | **0.563** |
| anime-face | 源 | — | — | 70.8 | 0.394 | 4.70 | — | — | — |
| | LTX Refine | 28.1 | **0.076** | 64.0 | 0.343 | **3.92** | 0.068 | 43.8 | 0.292 |
| | SwiftVR | 26.0 | 0.102 | 73.3 | 0.428 | 5.62 | 0.117 | 50.4 | 0.354 |
| | SwiftVR 4x 再缩小 | 29.5 | 0.076 | **74.9** | **0.531** | 5.36 | **0.063** | **59.2** | **0.432** |

肉眼（1:1 的第 16 帧，`ltx-refine-eval/set/<clip>/ab-crops.png` 和 `frames-sheet.png`）：在三个片段上，LTX 都保持眼睛、眉毛和嘴原样，1024×576 瓦片边界没有图案，动漫的平坦区域没有增加噪声。皮肤、毛发、疤痕和皮革呈现为“源，稍微更清晰”；没有 SwiftVR 那种画回去的毛发或皮肤纹理。其帧间差低于源，因此在时间上更平滑。SwiftVR 在相同位置画回纹理，代价是人脸 LPIPS 差两倍以上。

时间和内存：两个 1080p 片段在 RTX 机器上用了 2026 s 和 2086 s，但 15.7 GB 主机内存使它不得不使用 `--cpu-vae` 和 16 GB 交换，因此这些不是有效计时。anime-face 无交换（8.5 帧百万像素用 16 s）与 redetail 公布的约每帧百万像素 2 s 一致。按这个速度，5 秒 1920×1088（124 帧，260 帧百万像素）在 RTX 级 GPU 上约 9 分钟，而在 M5 的 SSD 流式读取数倍到 10 倍下，**45 到 90 分钟**，会错过 §1 的时间目标（5 秒不超过一小时）。

**判断。****不移植。** LTX Refine Details 是生成方法中最忠实的（最佳 LPIPS、不重绘人脸、无接缝、闪烁低于源），但它不会画回纹理，无参考分数也接近源。这个角色已由“SwiftVR 4x 再缩小”（A.3）和 Open-H3 再生成的轻强度（A.4、A.8）承担，不值得移植 22B 模型（约 65 GB 临时磁盘、每 5 秒约一小时、门控下载流程）。

重新考虑的条件：发布小型（5B 级）LTX 家族 Refine 模型，或目标改为复原退化的真实素材，此时 LTX 的保真度最重要。

遗留：`~/Documents/work/h3c/ltx-refine-eval/` 中的比较套件（三个输入、应用的六个输出、三个 RTX 输出及日志、`report.md`、`README.md` 中的结果节）和指标 venv（python3.12、torch 2.15、pyiqa 0.1.16，在会话暂存区）。

### 附录 A.10：多帧 SeedVR2（时间 VAE 和 DiT），第 5 阶段质量比较（2026-11-07，M5 24 GB，main 44b219f）

**目的。** `SEEDVR2_TEMPORAL_PLAN.md` 的第 5 阶段。测量第 0–4 阶段构建的窗口流水线（4n+1 帧上的因果 VAE 加 3D 窗口注意力，`h3_seedvr2_video.c`，CLI `--video-frames`）在相同输入、输出尺寸、颜色迁移和种子下，是否比当前逐帧 SeedVR2（A.7）在时间上更稳定。计划 9.3 提出的标准：在 4 个或更多主片段中至少 3 个，warp 误差相对逐帧路径下降 10% 或更多，没有主片段恶化超过 10%，并且必须进行视觉检查。

**方法。** 8 个 41 帧片段（场景切换：豹人 10 帧后接校园 23 帧，33 帧，在第 10 帧切换）。2x 输出尺寸的源视频是真值（gt）；输入是 ffmpeg bicubic 1/2 缩小，再 2x 放大。主片段：campus（平移背景，1344x768）、leopard-man（毛发，1344x768）、face-real-webcam（真实人脸，1344x768，仅本地）、face-photo-tall（生成人脸，768x1344）。次要：skin-face（544x960）、dog（快速运动，768x768）、anime-runner（672x384）、scene-cut。条件：SwiftVR（int8）、逐帧（`--frames`，每帧一个噪声）、窗口 5 / 17 / 29（`--window N --overlap 1 --blend 0`，后一个窗口获胜），以及带 5 帧 Hann 交叉淡化的窗口 17（`--window 17 --overlap 5 --blend 1`，下文“17+overlap”）。种子 42。

指标（`tools/quality_temporal.py`，仅开发用）：真值的光流（RAFT large，torchvision 0.29.2，1 MP 片段在半尺寸估计，前后向一致性掩码），第 t+1 帧 warped 回 t，平均绝对差 = **warp 误差**（所有条件使用相同光流和掩码；真值自身的值是下限）。跨窗口边界的帧对（所属窗口改变；交叉淡化时，触及重叠的帧对）与内部帧对分开。在人脸/毛发裁剪上同样处理（`crops.txt`）。还测量相邻帧差（闪烁）、PSNR/SSIM/LPIPS、MUSIQ/MANIQA、时间（`/usr/bin/time -l`，检查无睡眠和其他任务）、峰值活动 GPU 内存（`H3_SV2_TRACE=1`）和 footprint。完整表格：`~/Documents/work/h3c/seedvr2-temporal-eval/report-tables.md`，由 `tools/quality_temporal_report.py` 收集。

**结果（warp 误差，越低越稳定）。**

| 片段 | gt | SwiftVR | 逐帧 | w5 | w17 | w29 | 17+overlap | 17+overlap 相对逐帧 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| campus 1344x768 | 1.76 | 3.39 | 3.99 | 3.64 | 2.62 | 拒绝 | **2.53** | **-36%** |
| leopard-man 1344x768 | 1.74 | 2.74 | 3.25 | 2.66 | 2.03 | 拒绝 | **1.96** | **-40%** |
| face-real-webcam 1344x768 | 0.80 | 1.19 | 1.56 | 1.64 | 1.47 | 拒绝 | 1.42 | -9% |
| face-photo-tall 768x1344 | 1.63 | 2.35 | 2.31 | 2.32 | 2.07 | 拒绝 | **2.02** | **-12%** |
| skin-face 544x960 | 1.54 | 3.02 | 4.15 | 3.82 | 2.28 | 2.21 | **2.24** | **-46%** |
| dog 768x768（快速运动） | 4.87 | 8.62 | 6.54 | 8.00 | 6.45 | 6.42 | 6.35 | -3% |
| anime-runner 672x384 | 1.82 | 2.89 | 2.51 | 3.08 | 2.60 | 2.54 | 2.52 | +0.3% |
| scene-cut 1344x768 | 1.68 | 3.03 | 3.65 | 3.34 | 2.43 | 拒绝 | **2.24** | **-39%** |

- **17+overlap 达到标准**：4 个主片段中 3 个改善 10% 或更多（campus -36%、leopard-man -40%、face-photo-tall -12%），face-real-webcam 为 -9%，包括次要片段在内没有任何片段恶化超过 10%（anime-runner +0.3%）。在人脸/毛发裁剪上收益更大（campus 6.18 -> 3.54，leopard-man 5.96 -> 3.31，skin-face 6.83 -> 3.39，face-photo-tall 3.79 -> 3.31，webcam 2.01 -> 1.71）。
- **窗口 5 被拒绝**：在 anime-runner（+23%）、dog（+22%）和 webcam（+5%）上更差，在它能改善的地方也远落后于窗口 17。每个窗口两个 latent 帧，每 4 帧一个边界。
- **连接窗口**：取后一个窗口（blend 0）使边界帧对明显比内部差（campus 5.80 vs 2.45，leopard-man 3.59 vs 1.95，比逐帧的 3.99 / 3.25 更差）。5 帧 Hann 交叉淡化把边界降到内部水平（campus 2.57，leopard-man 1.95，webcam 1.49，face-photo-tall 1.99）。在 3 帧裁剪表（`set-v2/<clip>/sheet-17.png`）上两者都看不到接缝。
- **窗口 29** 在三个小片段上仅比 17 好 1–3%，在 1344x768 被拒绝（需要 17.2 GB，预算 19.1 GB）。
- **场景切换**：每个条件中切换点的帧对约为 36（必然如此）。在其 ±2 范围内的帧对：逐帧 3.67，w5 3.38，w17 2.39，17+overlap 2.40（gt 1.82）。视觉上，w5 把前一个场景涂抹到第 10–11 帧（建筑物拖影、窗框弯曲）；窗口 17 也把切换包含在一个窗口内，但没有破坏。
- **静态图像质量的代价**：窗口使 MANIQA 相对逐帧下降 4–12%（campus 0.381 -> 0.355，skin-face 0.615 -> 0.537，anime 0.618 -> 0.544；在人脸裁剪上 campus 0.338 -> 0.295，leopard-man 0.581 -> 0.526）。MUSIQ -0.5 到 -1.5。LPIPS 和 PSNR 大致相等（campus 更好，face-photo-tall 略差）。视觉上（1:1 放大）：毛发斑点、发丝和窗框比逐帧略柔，SwiftVR 最锐利。没有身份漂移，窗口之间没有颜色跳变。相邻帧差在 campus 和 skin-face 上下降，在 leopard-man 和 face-photo-tall 上略升（原因未确定）。
- **在 face-real-webcam 上 SwiftVR 仍更稳定**（warp 1.19 vs 1.42，闪烁 1.42 vs 1.86）：在真实网络摄像头素材上，SeedVR2 的重绘即使有窗口仍会摇摆。

**时间和内存（M5 24 GB，2x，41 帧；窗口条件处理 51 帧，包括重叠）。**

| 条件 | 1344x768 墙钟时间 | 峰值活动 GPU | footprint | 小片段（anime / skin-face / dog） |
|---|---:|---:|---:|---:|
| SwiftVR int8 | 0.2 s/帧 | — | 10.4 GB | 0.06 / 0.12 / 0.12 s/帧 |
| 逐帧 | 4.1-4.3 s/帧 | 9.5 GiB | 10.9 GB | 0.98 / 2.35 / 2.53 |
| 窗口 5 | 9.7-10.1 | 9.2 GiB | 12.6 GB | 1.64 / 4.35 / 5.21 |
| 窗口 17 | 10.2-11.1 | 15.6 GiB | 18.3-18.6 GB | 1.62 / 4.64 / 5.23 |
| 17+overlap | 10.3-10.7 | 15.6 GiB | 18.3-18.6 GB | 2.15 / 4.64 / 5.26 |
| 窗口 29 | 拒绝（需要 17.2 GB） | — | — | 2.46 / 5.17 / 5.89（8.8-10.6 GiB） |

在 1 MP 下，窗口 17 约为逐帧时间的 2.5 倍（124 帧 5 秒约 22 分钟）。5 帧重叠意味着长视频的窗口数为 16/12（本次 41 帧比较中窗口数相同）。1344x768 的窗口 17 处于 18.6 GB footprint，接近 24 GB Mac 的极限；16 GB Mac 不可用。

**决定。** 时间改善是真实的并达到标准，因此**第 6 阶段（UI、记录、API、文档）继续**，配置为“窗口 17、重叠 5、Hann 交叉淡化”（满足质量条件的最轻配置；窗口 5 被拒绝，窗口 29 只在约 960x544 以下适合 24 GB 且增加很少）。**它不会成为默认**（逐帧路径仍是默认）：时间 2.5 倍、内存接近 24 GB 极限、细节略柔，而且在真实网络摄像头素材上 SwiftVR 更稳定。显示名称类似“SeedVR2 视频（减少闪烁，实验性）”，支持尺寸限制为实测的 1344x768。

未决：相对 10% 线的测量噪声（每个片段一个种子、一次运行）未检查。5 以外的重叠（9、13）、1920x1088（48 GB Mac）和 M2 级 Mac（F32 路径）的时间未测量。某些片段相邻帧差更高的原因未确定。

遗留：`~/Documents/work/h3c/seedvr2-temporal-eval/`（`make_set.sh`、`run_all.sh`、`run_metrics.py`、`make_videos.py`、`report-tables.md`、`report.md`、`set-v2/<clip>/`{gt.raw, in/, out/<condition>/, metrics-*.json, sheet-*.png, crops.txt}、`videos/<clip>-crop{,-slow}.mp4` = gt | SwiftVR | 逐帧 | w17 | 17+overlap 并排裁剪，正常和 1/4 速度；face-real-webcam 保留在本地）。指标：`tools/quality_temporal.py` 和 `tools/quality_temporal_report.py`（仅开发用，venv 在暂存区）。

**实现（第 6 阶段，2026-11-07，分支 seedvr2-video-app）。** 放大器中加入了“SeedVR2 视频（减少闪烁；非常慢，实验性）”（`VideoUpscaler.seedVR2Video`）。配置固定为窗口 17、重叠 5、Hann 交叉淡化（`SeedVR2VideoWindow.standard`；开发环境变量 `H3_SV2_VIDEO_WINDOW` / `H3_SV2_VIDEO_OVERLAP` / `H3_SV2_VIDEO_BLEND` 可尝试另一个有效配置），种子是逐帧路径的 42，默认放大器不变。面板的尺寸检查通过 `h3_seedvr2_video_output_fits` 在不加载模型的情况下运行（`h3_seedvr2_inspect_dir` 现在返回 `block_bytes`，块的 BF16 参数，6.66 GB 对实测 6.67 GB），因此 24 GB Mac 最高提供 1344×768。视频长度不传给会话（0）；结尾由把最后一个窗口移回最终帧的规则处理。记录保存 `upscaleWindowFrames` / `upscaleOverlapFrames` / `upscaleBlend`（显示为“SeedVR2 视频窗口：17 帧（5 帧共享，交叉淡化）”），`GET /api/upscalers` 报告 `window_frames` / `overlap_frames` / `blend`，`upscaler` 值为 `seedVR2Video`。续写以相同方式放大。时间估计现在是每处理帧每百万像素 8.0 s（网格路径；F32 为 18）。指南、API.md、THIRD_PARTY_NOTICES 和 ja/en 本地化已更新。

**内存工作 M1（2026-11-07，分支 seedvr2-video-memory）。** 网格路径的因果卷积不再从每个激活前复制的两个头部槽读取前几帧（状态）：状态住在自己的小网格中，同一个内核通过 `h3_gpu_vsr_tapconv_state_bf16` 直接读取（`tap_mask` 按 tap 选择 x0 或状态）；`gconv_t` 对前 kt−1 帧各启动一次，其余一次，没有头部的切片通过偏移再次读取第 0 帧。时间 stride-2 卷积不再计算被 stride 丢弃的帧。切片 = 整体在每个 fixture 上保持逐位相同，与参考的距离不变，PNG 与 M1 前输出逐位相同。实测（1344×768，一个 17 帧窗口）：峰值活动 15.57 → **12.63 GiB**，footprint 18.6 → **15.1 GB**，时间 122.6 → **110.9 s**（解码 83.0 → 72.6，编码 25.3 → 24.3）；一个完整 5 帧窗口峰值为 7.76 GiB 而不是 9.21（现在由 transformer 阶段决定）；960×544 ×17 8.74 → 8.02 GiB；**1344×768 的 29 帧窗口现在可以运行**（29 帧 184 s = 6.36 s/帧，峰值 12.80 GiB，footprint 15.7 GB；应用保留窗口 17）。内存模型：切片解码 15.5 → 12.3 GB/MP（其中 7.3 是状态），切片编码 12 → 8.3，整窗口 T 槽而不是 T+2；时间估计每处理帧每百万像素 6.3 s。1920×768 ×17 仍需约 19 GB，而模型预算为 17.2 GB（1920×1088 约 27 GB）：下一步是为流式尾部每帧保留块 1 的输出（约 1 GB/MP）和 int8 状态（M2，7.3 → 3.7 GB/MP）。

**内存工作 M2（2026-11-07，分支 seedvr2-video-int8-state）。** 网格路径把因果状态保存在**逐行对称 int8** 中（每网格行一个 F32 scale = 像素位置；现有的行量化器，由新的 `h3_sv2_dequant_rows_int8_bf16` 读回 BF16 瘦网格），用于 BF16 下放不进预算的窗口（`h3_seedvr2_clip_params.state_mode` / `h3_seedvr2_video_params.state_mode`：0 自动，1 仅 BF16，2 始终 int8；CLI `--state-mode`，测试用 `H3_SV2_STATE_INT8`）。需求检查按 whole、sliced、sliced 加 int8 状态的顺序取第一个适合的形式（`video_cheapest`）。
数字：在 fixture 上切片 = 整体相对误差 0.0018-0.0032（BF16 为 0），参考距离 0.0025 -> 0.0031。在 1344×768、窗口 17 下，输出与 BF16 状态输出保持在 **50.7 dB PSNR** 以内（平均误差 0.34/255，最大 27/255），相邻帧差 3.068 -> 3.073。A.10 指标：skin-face warp 2.235 -> 2.239（+0.2%），campus 2.534 -> 2.537（+0.1%），PSNR / LPIPS / MUSIQ / MANIQA 到 2-3 位小数相等。它更快，不是更慢（一个 1344×768 窗口 110.9 -> 104.1 s；campus 41 帧、窗口 17 带重叠 427 -> 320 s；skin-face 190 -> 162 s），1344×768 峰值下降 12.63 -> 10.01 GiB。
**1920×768 的 17 帧窗口现在可以在 24 GB 上运行**：17 帧 155.6 s（9.15 s/帧），峰值 14.07 GiB，footprint 17.2 GB（自动选择 int8 状态）。**1920×1088 仍放不下**（模型约 21.6 GB：状态 3.7 + 块 1 输出 1.2 + 工作集约 3 GB/MP × 2.09 MP 加基础；需要空间分块 M3）。内存模型的 int8 系数来自 1920×768 测量（解码 9.6 GB/MP，编码 7.0）。默认不变（BF16 能放下时）；只有超过 1344×768 的尺寸才使用 int8 状态。指南、字符串和 API 文档已更新。

**速度工作 S1/S2（2026-11-07，分支 seedvr2-tapconv-speed）。** `tests/bench_tapconv.c`（`make h3_bench_tapconv`）显示 tap 卷积单独在 SeedVR2 形状上达到 **13-14 TFLOP/s**，9 和 27 taps 一样（1344×768×128 通道的一个 27-tap 卷积：68 ms）；窗口内看到的每次卷积 0.2 s 不是内核：clip 路径等待 GPU 并释放每个超过 128 MB 的激活（`sv2_pool_give` 的 pool_bypass），然后为下一层付出全新 266 MB 缓冲区的缺页。**为下一层复用 clip 的大缓冲区**（512 MB 上限，每个 resnet 后的 drain 不变）把 17 帧 1344×768 窗口从 110.9 降到 **约 92 s**（-17%；编码 24.3 -> 21，解码 72.6 -> 58），峰值仍为 12.63 GiB，输出逐位相同；1920×768 153.6 s，14.07 GiB。1 GB 上限给出 88 s / 13.1 GiB，2 GB 87 s / 13.9 GiB（未采用）。内核的瓦片形状（128×128、256×64、64×128、K=128、调度顺序）单独相差几个百分点，在窗口内属于噪声，因此默认不变（`H3_TAPCONV_KERNEL` / `H3_TAPCONV_ORDER` 为基准测试选择；通道瓦片优先的顺序在 512 通道 × 27 taps 时慢 1.5 倍）。时间估计每处理帧每百万像素 5.3 s。速度方面剩余：每层更少的同步（S2 本体，内存代价）和重构内核（S1b，taps 折叠进一次归约）。

**S2（2026-11-07，分支 seedvr2-clip-pool）。** 统计一个 clip 的缓冲区流量（1344×768 ×17，BF16 状态）：1,002 次新分配（319 GB）、359 次池复用、414 次超过上限的释放、626 次 GPU 等待。保存状态每次新分配两帧缓冲区并带着 GPU 等待释放旧的，因此**状态现在是一个环**（两个槽；新帧覆盖最旧的；int8 通过行偏移量化器直接写入槽），池**保留任意大小的两个缓冲区**而不是 512 MB，每个 resnet 的 drain 取消（块在尺寸变化处 drain）。结果（1344×768 ×17）：580 次分配（175 GB）、453 次等待，**88.9 s，峰值 12.47 GiB**（M1 后立即为 110.9 s / 12.63 GiB），输出逐位相同；int8 状态 100.1 s / 9.51 GiB；1920×768 141.4 s / 13.36 GiB（16.4 GB footprint）。保留四个缓冲区：90.2 s / 13.60 GiB，未采用。等待总时间（73 s）基本上是 GPU 自身工作；剩下的是新缓冲区的缺页和内核之间的间隙。
**1920×1088 仍需要什么**：使用 int8 状态、环和池，解码阶段实测约 9.0 GB/MP 加基础，因此 2.09 MP 约 20 GB，而预算 17.2 GB，**差约 3 GB**（大致：状态 3.7 GB/MP、块 1 输出 1.2、工作集 2.5、池 0.5）。候选：（R）重新计算块 2-3 的前两帧而不是保存状态（精确，-2.6 GB/MP，解码约 1.7 倍），（Q4）int4 状态（-1.85 GB/MP，质量未验证），（T）空间分块（每块 GroupNorm 统计，可能有接缝，+15-25% 时间）。

**Q4：int4 状态（2026-11-07，分支 seedvr2-int4-state）。** 为了补上 1920×1088 仍缺的 3 GB，因果状态有第三种形式：**64 通道组的仿射 4 位**（每组一个 scale 和一个最小值，每字节两个值）。`state_mode` 0 按 BF16、int8、int4 的顺序取第一个适合的形式（3 强制 int4）。只有解码器的状态使用 int4；编码器保持 int8（其 int4 误差在 fixture 上是 3 倍，而且峰值由解码阶段决定）。
**1920×1088 的 17 帧窗口现在可以在 24 GB 上运行**：17 帧 204 s（12.0 s/帧），峰值活动 15.35 GiB，footprint 18.1 GB（编码阶段 13.6 GiB）。
质量（int4 解码对比 BF16 状态）：fixture 切片 = 整体相对 0.015（int8 0.003），1344×768 下 PSNR 42.7 dB 或更好，相邻帧差 3.07 -> 3.23。A.10 指标：skin-face warp 2.235 -> 2.349（+5%），campus 2.534 -> 2.676（+5.6%），人脸裁剪 +3-6%，闪烁 +2-5%，PSNR -0.1 dB，MANIQA -0.5 到 -1%；相对逐帧的收益约 90% 保留（4.15 / 3.99）。1344×768 及以下从不使用（BF16 能放下）。
内存模型：int4 解码系数 7.4 GB/MP（实测 16.48 GB / 2.09 MP），编码 int8 7.0。字符串、指南和 API 文档现在说“24 GB 上最高 1920×1088；超过 1344×768 使用 8 位状态，1920×1088 使用 4 位”。剩余空间：32 组，或只在块 3 使用 int4（1920×1088 内存不够）。

**人脸特写比较（2026-11-07，AI 人像生成视频 20261101-173649_seed1，672×384 -> 1344×768，56 帧）。** 同一片段由 SwiftVR、Real-ESRGAN 和 Open-H3 再生成放大 2x（应用 2026-11-01 的输出）、SeedVR2 逐帧和 SeedVR2 视频（窗口 17 + 重叠 5；今天的应用输出），使用 A.10 指标对照源的 bicubic 2x（光流来自源；没有真值，因此 PSNR/LPIPS 表示接近源的程度；人脸裁剪是 448×448 的眼睛到嘴区域）。今天的逐帧输出与 2026-11-01 的逐位相同（静态图像路径未变）。

| 方法 | warp | 人脸 warp | PSNR（相对源） | LPIPS | MANIQA | 人脸 MANIQA |
|---|---:|---:|---:|---:|---:|---:|
| 源（bicubic） | 1.18 | — | — | — | 0.370 | — |
| SwiftVR | 1.82 | 2.77 | 34.4 | 0.114 | 0.473 | 0.558 |
| Real-ESRGAN | 1.17 | 1.58 | 37.6 | 0.067 | 0.412 | 0.399 |
| Open-H3 再生成 | 1.91 | 3.00 | 23.7 | 0.179 | 0.443 | 0.498 |
| SeedVR2 逐帧 | 2.09 | 3.26 | 36.1 | 0.131 | 0.487 | **0.647** |
| **SeedVR2 视频** | **1.73** | **2.69** | 34.5 | 0.128 | 0.452 | 0.549 |

视觉上（`seedvr2-temporal-eval/set-v2/face-wet/sheet-*-app.png`、`face-crop-slow-app.mp4`）：SeedVR2 视频给出平滑自然的皮肤，眼睛和睫毛比逐帧略柔，牙齿和嘴唇与源一致。逐帧的毛孔和睫毛最锐利（人脸 MANIQA 最好），帧间摇摆最大。SwiftVR 把边缘和睫毛画成清晰的笔画，时间稳定性第二。Open-H3 的皮肤和眼睛高光最有照片感，但改变眼睛颜色、嘴唇和牙齿形状以及亮度（PSNR 23.7），摇摆比 SeedVR2 视频多。Real-ESRGAN 保持源的柔和（不增加纹理）。简而言之：要保持人脸原样、减少闪烁并增加一些纹理，用 SeedVR2 视频；要最锐利的细节，用逐帧或 SwiftVR；要照片感但接受不同画面，用 Open-H3。
时间（同片段，56 帧，M5 24 GB，在应用中测量，含模型加载和写入）：Real-ESRGAN 3 s，SwiftVR 15 s，SeedVR2 逐帧 3:54（4.2 s/帧），Open-H3 再生成 4:35，SeedVR2 视频 9:05（56 帧上五个 17 帧窗口 = 处理 85 帧，每处理帧 6.4 s；124 帧 5 秒片段的重叠占比更小，约每输出帧 8 s）。
注意：CLI 的 PNG 路径（ffmpeg 展开帧）和应用的 mp4 路径（AVFoundation）对源颜色的处理不同，因此同一引擎的输出在两者之间亮度相差约 5/255；应用输出与应用输出比，CLI 输出与 CLI 输出比（A.10 的第 5 阶段全部是 CLI 路径）。
