# 在 CUDA 机器的 ComfyUI 中试用 Qwen3-VL 用 Plato's Key 的步骤（2026-11-28）

[English](QWEN35_COMFY_CHECK.md) | 简体中文 | [繁體中文](QWEN35_COMFY_CHECK.zh-HK.md)

确认 `kamahara/Qwen3-VL-PK-MiniMax-H3`（Hugging Face，revision `7fd37b0104f3f8ed055de9b50946be33554a843a`）的矩阵能否在 ComfyUI 中使用。此前只在 Mac 专用的 H3MacPi 中试过。

本文写得可以只靠它完成工作。可以人工手动进行，也可以交给这台机器上的 Claude 会话。

## 1. 要确认什么

H3 的视频模型把文本编码器（Qwen3-VL-32B-Instruct 第 50 层的输出）的行作为条件读取。公开的矩阵把 Qwen3-VL-4B、2B 中间层的输出映射到这些行。

要确认的有 3 点。

1. **能否用 ComfyUI 的节点读取。** 读不了时，卡在哪里（错误文本）。
2. **能读时，是否得到与 H3MacPi 相同的行。** 导出相同提示词的行，与本套件中的基准行（H3MacPi 引擎输出的）比较。
3. **视频和声音是否与 H3MacPi 呈现相同倾向。** 与用 32B 编码器制作的视频并排比较。特别是车站提示词中的日语台词（汉字）是否被正确说出。

根据节点不同，可能在以下几点上不匹配。记录遇到了哪一项。

- 原始模型是 Qwen3-VL（前人的矩阵是 Qwen3.5 或 Gemma 4）。
- 取中间层（4B 为第 28 层，2B 为第 20 层）时不施加最终归一化。如果节点对隐藏状态施加 RMSNorm，行就会不匹配。
- 把首行替换为矩阵文件中的 `sink_out`（用 32B 测得的値）。节点有恢复自己值的设置（`inject_token0_sink`）。
- 4 层的矩阵用 `donor_layers` 写层的排列。这种写法在前人的格式中没有。
- H3 的台词标签 `<d>`、`</d>` 需要作为单个 token（ID 151669、151670）传入。原生 Qwen3-VL 的 tokenizer 会把 `<d>` 当作字符切成 3 个 token。

## 2. 套件内容

| 位置 | 内容 |
|---|---|
| `prompts/` | 要试的 5 条提示词（下表） |
| `reference/<件>_4b.safetensors`、`_2b`、`_4b4layer` | H3MacPi 引擎用公开的 3 个矩阵输出的行（`embedding` BF16 [行, 5120]、`ids` I32） |
| `reference/<件>_32b.safetensors` | H3 自身 32B 的行（相同形状） |
| `clipproj/h3macpi_qwen3vl_4b_tap28.safetensors`、`…_2b_tap20` | 相同矩阵的、接近 ClipProj 的形式（`W`、`mean_in`、`std_in`、`mean_out`、`std_out`、`sink_out`，元数据 `tap`）。未公开。用于在 ClipProj 的节点中试用 |
| `custom_nodes/h3macpi_rows/` | 把 ComfyUI 的 CONDITIONING 导出为文件的节点（为本次确认编写） |
| `tools/compare_comfy.py` | 将导出的行与基准行、32B 的行对照 |
| `tools/rows_diff.py` | 比较两个行文件 |

| 件 | 内容 | 种子 |
|---|---|---|
| `ten1` | 英语叙述（栈桥上的街头艺人） | 33 |
| `tenl` | 有英语台词的车站场景 | 20261128 |
| `tja1` | 日语叙述（打烊后的花店） | 28 |
| `tstation` | 有日语台词（汉字）的车站场景 | 20261128 |
| `tstationk` | 把相同台词用假名写成的版本 | 20261128 |

- 车站的 3 件中，搬运行李的人说“我拿一半”。作为台词与说话者的组合有些奇怪，但比较编码器没有妨碍。
- 在 H3MacPi 中制作视频时的设置为 672×384、124 帧（车站 3 件为 141 帧）、20 步。

## 3. 准备

### 3.1 ComfyUI 与节点

- 使用最新的 ComfyUI。需要能读取 MiniMax H3 的版本。
- 要安装的节点有 3 个。

| 节点 | 获取 | 许可证 | 用途 |
|---|---|---|---|
| ComfyUI-H3-Text-Encoders | `https://github.com/alisson-anjos/ComfyUI-H3-Text-Encoders` | GPL-3.0 | Plato's Key 格式的文件。主要用“Plato's Key Load Any HF Text Encoder (H3)”试用 |
| ComfyUI-ClipProj | `https://github.com/nicolab28/ComfyUI-ClipProj` | MIT | `clipproj/` 的文件 |
| h3macpi_rows | 把本套件的 `custom_nodes/h3macpi_rows` 复制到 `ComfyUI/custom_nodes/` | — | 导出行 |

- 安装方法按各自的 README（clone 到 `custom_nodes`，然后 `pip install -r requirements.txt`）。
- GPL 节点只使用，不复制或修改其代码。

### 3.2 模型

| 项目 | 获取 | 放置位置 |
|---|---|---|
| 公开的 3 个矩阵 | `hf download kamahara/Qwen3-VL-PK-MiniMax-H3 --revision 7fd37b0104f3f8ed055de9b50946be33554a843a --local-dir <工作目录>/pk` | 把 `qwen3-vl/*.safetensors` 放到 `ComfyUI/models/clip_projections/` |
| `clipproj/` 的 2 个 | 本套件 | `ComfyUI/models/clip_projections/` |
| Qwen3-VL-4B-Instruct、2B-Instruct（transformers 形式，BF16） | `hf download Qwen/Qwen3-VL-4B-Instruct`（8.9 GB）、`Qwen/Qwen3-VL-2B-Instruct`（4.3 GB） | HF 缓存。用于读取 HF 模型的节点，以及 §4 的比较 |
| ComfyUI 形式的 Qwen3-VL-4B | 根据 ClipProj 的 README，为 `Comfy-Org/Krea-2` 的 `text_encoders/qwen3vl_4b_fp8_scaled.safetensors`（fp8） | `ComfyUI/models/text_encoders/`。用于在 ClipProj 中试用 |
| MiniMax H3 的 ComfyUI 版（视频模型、VAE、32B 文本编码器） | `Comfy-Org/MiniMax-H3` | 按 ComfyUI 的 README。用于 §7 的视频 |

- 公开矩阵的 SHA-256 要与仓库的 `SHA256SUMS` 对照。
- 下载较大的项目（MiniMax H3 本体）只在进入 §7 时需要。

## 4. 阶段 0：只用 transformers，在 CUDA 上是否得到相同的行

在 ComfyUI 之前，先看公开的实现示例在这台机器上是否也能输出与 H3MacPi 相同的行。如果这里不一致，前提本身就崩了。

```sh
cd <工作目录>
for c in ten1 tenl tja1 tstation tstationk; do
  for k in "4b qwen3vl_4b" "2b qwen3vl_2b" "4b4layer 4layer_qwen3vl_4b"; do
    set -- $k
    python pk/examples/encode_prompt.py pk/qwen3-vl/minimax_h3_32b_pk_ridge_$2.safetensors \
        "$(cat comfy_check/prompts/$c.txt)" out/${c}_$1_transformers.safetensors
    python comfy_check/tools/compare_comfy.py out/${c}_$1_transformers.safetensors comfy_check/reference $c $1
  done
done
```

- 注意文件名的组合。4 层矩阵是 `minimax_h3_32b_pk_ridge_4layer_qwen3vl_4b.safetensors`，`4layer` 紧跟在 `pk_ridge` 之后。上面循环中的 `$2` 已按这个名称对齐。
- `encode_prompt.py` 如果有 CUDA，就在 CUDA 上计算。

**标准：** 关于“ComfyUI vs H3MacPi”的行（这里是 transformers 与 H3MacPi 的比较），

- 行数相同，`<d>` 的位置也相同。
- 余弦中位数为 0.999 以上，相对差的中位数为 2% 以下。Mac（MPS）与 CUDA 的 BF16 计算略有不同，所以不会完全一致。

## 5. 阶段 1：Plato's Key 的节点（ComfyUI-H3-Text-Encoders）

1. 在“Plato's Key Load Any HF Text Encoder (H3)”中，原始模型选 `Qwen/Qwen3-VL-4B-Instruct`，矩阵选 `minimax_h3_32b_pk_ridge_qwen3vl_4b.safetensors`。
2. 连接提示词生成 CONDITIONING，再连接到“H3MacPi: Save conditioning rows”。`name` 设为 `tstation_4b_pk` 之类。
3. 执行后会生成 `ComfyUI/output/h3macpi_rows/<name>.safetensors`。用下面的命令比较。

   ```sh
   python comfy_check/tools/compare_comfy.py ComfyUI/output/h3macpi_rows/tstation_4b_pk.safetensors comfy_check/reference tstation 4b
   ```

4. 改变节点设置，看哪个与 H3MacPi 一致。设置名称可能因节点版本而异。用画面上有的项目试。
   - 层的指定：28（或者交给文件的元数据）
   - 隐藏状态的归一化（`layer_norm_hidden_state` 等）：开、关
   - 恢复首行（`inject_token0_sink`）：开、关
5. 2B（`…_qwen3vl_2b`，第 20 层）和 4 层（`…_4layer_qwen3vl_4b`）也做同样的操作。4 层矩阵可能在加载时被拒绝。那种情况下，原样记录错误文本。
6. 提示词至少试 `tstation`（有 `<d>`）和 `ten1`（无 `<d>`）这 2 件。

**观察点：**

- **行数：** 如果与 H3MacPi 不同，就是 token 切分或固定模板不同。如果 `<d>` 变成 3 个 token，只有 `tstation` 数量增加。
- **首行的范数：** 32B 的行约为 15,000。如果节点恢复了别的值就会变。
- **行的余弦：** 施加归一化后，应该会大幅下降。

## 6. 阶段 2：ClipProj 的节点

1. 在 ComfyUI 的 CLIP 加载中读取 `qwen3vl_4b_fp8_scaled.safetensors`。
2. 把 `clipproj/h3macpi_qwen3vl_4b_tap28.safetensors` 传给 ClipProj 的节点。节点名称和输入连接方法见 ClipProj 的 README。
3. 像 §5 一样导出行，用 `compare_comfy.py … 4b` 比较。
4. 2B 用的 `…_2b_tap20` 只在有 ComfyUI 形式的 Qwen3-VL-2B 时才试。

- ComfyUI 的 4B 是 fp8，因此预计会与用 BF16 拟合的矩阵略有偏差。余弦中位数在 0.99 左右时，视频中是否出现差异在 §7 中看。
- 这个文件按 `tags: keep`（把 `<d>` 以 ID 151669 原样传入）拟合。ClipProj 的节点如何切分 `<d>`，也可以从行数看出。

## 7. 阶段 3：视频与声音

对在 §5 或 §6 中行与 H3MacPi 大致一致的路径，用 MiniMax H3 的 ComfyUI 流程制作视频。

- 比较 2 条：
  - (a) 32B 文本编码器（MiniMax H3 的标准配置）
  - (b) 矩阵路径
- 件与设置：
  - `tstation`、`ten1`、`tja1` 3 件。如果有时间，也做 `tstationk` 和 `tenl`。
  - 尺寸、帧数、种子按 §2 的表。步数为 20，采样器和 CFG 用各自流程的默认值。
- 观察点：
  - 画面是否符合文字。
  - `tstation` 的台词“……要是重的话我拿一半”（……要是重的话，我拿一半）的读法。
  - 英语台词是否容易听清。
- H3MacPi 中的结果（参考。用 4B、第 28 层矩阵制作）：
  - 汉字台词只有第一个词不同，其他都正确。
  - 假名台词正确。
  - 英语台词语速偏快。
  - 日语叙述（`tja1`）与 32B 一样，不符合文字。

## 8. 希望返回的内容

汇总到 `comfy_check_result/`，返回给 M5（NAS 的同一位置即可）。

- `report.md`。写以下项目。
  - 机器（GPU、VRAM、OS）
  - ComfyUI 的 commit、各节点的 commit 或版本、PyTorch 和 transformers 的版本
  - 对每条试过的路径：能否读取（读不了则写错误文本）、使用的设置、`compare_comfy.py` 的输出
  - 观看和聆听视频的结果
- 导出的行文件（`h3macpi_rows/*.safetensors`）。
- 阶段 0 的输出（`out/*_transformers.safetensors`）。
- 制作的视频和 ComfyUI 工作流的 JSON。

## 9. 判定标准

| 结果 | 含义 |
|---|---|
| 行数相同，与 H3MacPi 的余弦中位数为 0.999 以上 | 在 ComfyUI 中也能得到与 H3MacPi 相同的条件。可以在模型卡中写明该路径和设置 |
| 行数相同，但为 0.99〜0.999 | fp8 或计算的差异。视频中看不出差异就可以使用 |
| 行数不同，或低于 0.99 | 层、归一化、首行、`<d>` 中有一项不同。记录用哪种设置能接近 |
| 无法读取 | 记录错误文本。应对（节点版本、文件形式）由 M5 侧考虑 |

- 不要向公开的仓库上传任何内容。结果先返回 M5。
