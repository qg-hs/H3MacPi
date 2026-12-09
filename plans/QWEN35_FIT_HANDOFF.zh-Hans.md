# 在 M4 Max 上拟合矩阵的交接（2026-11-27）

[English](QWEN35_FIT_HANDOFF.md) | 简体中文 | [繁體中文](QWEN35_FIT_HANDOFF.zh-HK.md)

为在 M4 Max 的另一个会话中完成 `QWEN35_ENCODER_PLAN.md` 附录 A.9 的工作（自行拟合从小 Qwen3-VL 映射到 H3 的 32B 条件的矩阵）而准备的软件包和步骤。M5（24 GB）侧负责 Q0b 的其余部分，以及使用所得矩阵生成和试听。

## 1. 要做什么

- H3 的视频模型将 Qwen3-VL-32B 第 50 层的输出（每个 token 一行 5,120 个值）作为条件读取。
- 小 Qwen3-VL（2B/4B）与 32B 共享相同的 tokenizer，因此同一句话会产生相同的行数。用岭回归（按公式求解，不训练）拟合将小模型的行映射到 32B 行的矩阵。
- 测量拟合出的矩阵是否比公开矩阵更接近 32B（对 Qwen3.5，英文散文行的接近度为 0.91–0.93，投影 + LoRA 为 0.957），尤其是在日文和台词行上。

## 2. 交接内容

放在 M5 的 `~/H3MacPi-models/qwen35/handoff/`。

| 文件 | 内容 | 大小 |
|---|---|---|
| `qwen35-q0.patch` | 引擎和工具的全部改动（22 个文件）。应用到 `main` 的 `c28a678` | 140 KB |
| `QWEN35_FIT_HANDOFF.md` | 本文档 | — |
| `QWEN35_ENCODER_PLAN.md` | 计划书的副本（未提交版本。历史见附录 A.5–A.9） | — |
| `q0_rows32/` | 用于验证。由 M5 引擎写出的 17 个测试用例的 32B 条件（用于 §5） | 17 MB |

此外，M4 Max 侧还需要以下内容：

| 项目 | 来源 | 大小 |
|---|---|---|
| H3 的 32B 文本编码器和 tokenizer | **M5 的已交付到 Mac Studio**（2026-11-27 用户的通知）。确认 `text_encoder/` 和 `tokenizer/` 两个文件夹都存在。将包含它们的所在位置传给 `fit_all.sh` 中的 `H3` | 18.2 GB |
| `Qwen/Qwen3-VL-2B-Instruct`、`Qwen/Qwen3-VL-4B-Instruct` | 从 Hugging Face 下载（可以从 M5 复制） | 4.0 GB、8.3 GB |

- **使用与 M5 相同的 32B 文件。** 这样矩阵才能与“应用实际使用的 32B 条件”一致。M5 的是 `qwen3vl_32b_minimax_h3-Q4_K_M.gguf`（18,218,065,024 字节，SHA-256 `11e6efe70a57ce7f4838c47bdbd1a1c4b8ce10e2b7747f1b065990b70f4b05fc`）。
- tokenizer 文件夹需要同时包含 `tokenizer.json` 和 `tokenizer_config.json`（后者使 `<d>` 和 `</d>` 成为特殊 token）。
- 除了补丁，也可以选择提交到分支 `qwen35-q0` 并推送（在 M4 Max 上就只需 fetch）。如有指示，M5 侧会执行。

## 3. M4 Max 侧的准备工作

```sh
# 1) 引擎。从 H3MacPi 仓库的 c28a678 建立工作树，并应用补丁
cd <H3MacPi 仓库>
git fetch origin
git worktree add -b qwen35-q0 ~/H3MacPi-models/qwen35/src c28a678
cd ~/H3MacPi-models/qwen35/src
git apply <收到的>/qwen35-q0.patch
make build/bin/h3_text_rows_batch        # 不需要 CCV_DIR（只使用文本编码器）

# 2) Python（M5 上使用的版本：Python 3.12、torch 2.15.0、transformers 5.23.0、
#    safetensors 0.8.0、numpy 2.5.4、tokenizers 0.23.3、huggingface_hub 2.4.0）
python3.12 -m venv ~/H3MacPi-models/fit-venv
~/H3MacPi-models/fit-venv/bin/pip install torch==2.15.0 transformers==5.23.0 safetensors numpy tokenizers huggingface_hub

# 3) 小模型
~/H3MacPi-models/fit-venv/bin/hf download Qwen/Qwen3-VL-2B-Instruct --local-dir ~/H3MacPi-models/qwen35/Qwen3-VL-2B
~/H3MacPi-models/fit-venv/bin/hf download Qwen/Qwen3-VL-4B-Instruct --local-dir ~/H3MacPi-models/qwen35/Qwen3-VL-4B
```

- `~/Documents` 会同步到 Google Drive，因此请把权重、特征和输出放在 `~/H3MacPi-models` 下。
- 预留约 40 GB 可用空间（32B 18.2 GB、小模型 12.3 GB、特征 9.4 GB、条件 0.6 GB）。

## 4. 步骤

`tools/qwen35_phase0/fit_all.sh` 会逐阶段执行。当位置与默认值不同时，通过环境变量传入。

```sh
cd ~/H3MacPi-models/qwen35/src/tools/qwen35_phase0
export PY=~/H3MacPi-models/fit-venv/bin/python
export H3="$HOME/Library/Application Support/H3MacPi/Imported/MiniMax-H3 GGUF/Ref2VA"   # text_encoder/ 和 tokenizer/ 所在的位置
# FIT（输出，默认 ~/H3MacPi-models/qwen35/fit）、VL2B、VL4B、COUNT（默认 480）也可以用同样方式修改

./fit_all.sh prompts    # 写出用于拟合的提示词
./fit_all.sh rows32     # 收集 32B 的条件（引擎，GPU）
./fit_all.sh collect    # 收集 2B/4B 的层输出（PyTorch，GPU）
./fit_all.sh sweep      # 求解矩阵并比较接近程度（CPU）
```

| 阶段 | 做什么 | 输出 | 耗时 |
|---|---|---|---|
| `prompts` | 用固定随机种子从词表生成提示。在任何 Mac 上都会得到相同的文件 | `fit/prompts/` 中的 496 条提示（479 条用于拟合 + 17 个测试用例）。按名称顺序拼接所有文件后，SHA-256 的开头为 `dcf3f8b08ae54e9a` | 数秒 |
| `rows32` | 使用引擎的 32B，逐条写出条件和 token ID。已完成的会跳过，因此中断后可以继续 | `fit/rows32/<name>.safetensors`（约 56,000 行，0.6 GB） | **在 M5 上，每条提示约 5.6 秒**（约 125 token 的句子，且没有其他程序占用 GPU 时）。496 条约需 45–50 分钟。同时运行 2 条会降到每条 27 秒，所以不要与其他 GPU 工作重叠。根据前 10 条显示的时间（`10 of 496 done … s`）估算 M4 Max 的耗时 |
| `collect` | 收集 2B/4B 的 9 层输出，对 `<d>` 做 2 种处理 | `fit/x_2b_keep`、`x_2b_quotes`、`x_4b_keep`、`x_4b_quotes`（合计 9.4 GB） | 在 M5 CPU 上每条提示 5 秒。在 GPU 上快得多 |
| `sweep` | 求解下表中的组合。不写出矩阵，只写接近度报告 | `fit/reports/<name>.txt`、`.json` | 每个需数十秒到几分钟 |

`sweep` 比较的内容：

| 内容 | 组合 |
|---|---|
| 单层 | 2B：0、8、12、16、20、24、26、27、28。4B：0、8、16、20、24、28、32、35、36（最后一个数字是经过最终归一化的输出） |
| 多层 | 2B：16+28、0+28、0+16+28、0+12+20+28、0+8+16+24+28。4B 同理 |
| `<d>` 的处理 | 原样输入（keep）或替换为引号（quotes） |
| 有/无标准化 | 与 `--plain` 比较（与公开矩阵相同的公式） |
| 提示数量 | `--part 0.5`（用一半数据拟合）。如果从一半到全部接近度仍有提升，就值得增加提示 |

单次额外运行：`./fit_all.sh one <features> <layer> [fit.py options]`。

**写出矩阵**（在决定要带回的候选之后）：

```sh
mkdir -p $FIT/keys
$PY fit.py --features $FIT/x_2b_keep --index $FIT/prompts/index.json --layers 28 \
    --out $FIT/keys/vl2b_L28.safetensors --report $FIT/keys/vl2b_L28.json
```

## 5. 与 M5 的验证（`rows32` 之后执行一次）

由于使用相同的 32B 和相同的引擎，17 个测试用例的条件应与 M5 几乎相同。

```sh
$PY compare_rows.py $FIT/rows32 <收到的>/q0_rows32
```

- token ID 必须全部相同。如果不同，说明 tokenizer 文件夹不同（例如缺少 `tokenizer_config.json`）。
- 由于 GPU 不同，行可能无法逐位一致。如果最小余弦低于 0.999，就要怀疑 32B 文件不同。

## 6. 如何阅读报告和判断标准

`fit.py` 对每个 λ 报告“未用于拟合的 10% 提示”上的接近度，选择最佳 λ，并按类别报告接近度。

| 值 | 含义 |
|---|---|
| `cos median`、`p10`、`min` | 与 32B 行的余弦相似度（逐行）的中位数、第 10 百分位和最小值 |
| `scaled` | 对每个通道缩放后测得的余弦。用于观察是否被少数大值通道拖累 |
| `norm` | 行范数的比值（越接近 1 越好） |
| `held <category>` | 未用于拟合的提示按类别的值。`inside <d>` 是台词内的行，`tags` 是 `<d>` 和 `</d>` 的行 |
| `q0_<case>` | 测试用例（单独写出的句子。不包括在拟合中） |

应关注的点：

1. **英文散文行**（`held en`、`q0_e3`）达到 0.957 或以上。这是投影 + LoRA（Qwen3.5-9B）的值，也是日文台词能够用假名正确说出的水平。公开矩阵为 0.91–0.93，连假名都会丢失声音。
2. **日文行和台词内的行**（`held ja`、`held ja_line inside <d>`、`held kana_line inside <d>`、`q0_d2 inside <d>`、`q0_d2k inside <d>`、`q0_j1`）。由于分隔符不同，Qwen3.5 无法测量这些，这次是主要关注点。
3. **2B 是否足够，还是需要 4B？**
4. **使用多层是否能改善？** 如果改善很小，1 层更好（1 层、无归一化的矩阵可以直接被当前引擎的 `H3_TEXT_PROJECTION` 读取）。
5. **是否过拟合？** 如果 `fitted`（用于拟合的行）与 `held out` 的差异很大、与 `--part 0.5` 的差异很大，或只有测试用例偏低，说明提示太少或措辞范围太窄。增加 `COUNT` 或扩展 `corpus.py` 中的词表。

**对比参考**（在 M5 上用相同定义测得的 Qwen3.5 值。由于 Qwen3.5 的分隔符不同，只比较了字符位置匹配的行。计划书附录 A.9）：

| 报告行 | 9B + 投影 + LoRA | 9B + 矩阵（公开） | 2B + 矩阵（公开） |
|---|---|---|---|
| `q0_e3` | 0.957 | 0.926 | 0.914 |
| `q0_e1`、`q0_e2` | 0.795、0.886 | 0.809、0.864 | 0.789、0.826 |
| `q0_j1`、`q0_j2` | 0.858、0.813 | 0.635、0.619 | 0.721、0.712 |
| `q0_d1 inside <d>`（英文） | 0.935 | 0.869 | 0.859 |
| `q0_d2 inside <d>`（汉字） | 0.866 | 0.783 | 0.725 |
| `q0_d2k inside <d>`（假名） | 0.853（发音正确） | 0.789（部分缺失） | 0.720（缺失更多） |
| `q0_d1`、`q0_d2`（台词外） | 0.970、0.965 | 0.945、0.935 | 0.939、0.925 |

- Qwen3.5 只能在大约一半的行上测量台词内的值。小 Qwen3-VL 可以在所有行上测量，因此略有不同。
- **目标**：英文散文行 0.957 或以上，假名台词内 0.85 或以上，日文句子（`q0_j1`）0.86 或以上。

不要仅凭接近度数字做决定。把好的候选带回 M5，生成台词用例并试听（在 M5 上，`keys_gen.sh` 从构建条件一直到带音频的视频）。

## 7. 要带回的内容

| 项目 | 大小 |
|---|---|
| `fit/reports/` 的全部 | 小 |
| `fit/keys/` 中的候选矩阵和报告（2B 的 1 层为 42 MB，4B 的 1 层为 52 MB，与层数成正比） | 数十到数百 MB |
| 如果改动了工具或词表，其 diff（`git diff`） | 小 |

在 M5 侧，用 `apply.py` 为测试用例构建条件，并用 `run.py gen <name>` 生成。若要在 M4 Max 上一直做到生成，需要 `CCV_DIR=<ccv-mfa location> make build/bin/h3_generate_cli` 以及应用的注意力缓存（`run.py` 顶部的 `CACHE`）。

## 8. 需要遵守的规则

- ComfyUI 节点（`ComfyUI-Qwen3.5-H3`、`ComfyUI-H3-Text-Encoders`）的代码是 GPL-3.0，因此不要复制。只使用公式和公开说明。
- 不要使用 llama.cpp、MLX 运行时或 Ollama。参考计算使用 PyTorch；产品是我们自己的引擎。
- 仅在该会话中获得用户许可后才下载。仅在用户要求时提交和推送。
- 本次拟合不包括图像输入（参考图像、首尾图像）。仅文本。
- 在纯 Qwen3-VL 嵌入表中，`<d>`（151669）和 `</d>`（151670）是内容相同的未使用行。`quotes` 则改为放入左双引号“和右双引号”。

## 9. 给另一个会话的首次指示示例

> 阅读 `plans/QWEN35_FIT_HANDOFF.md` 和 `plans/QWEN35_ENCODER_PLAN.md` 的附录 A.5–A.9，按照交接步骤拟合从 Qwen3-VL-2B/4B 映射到 H3 的 32B 条件的矩阵。按以下顺序进行：准备（§3）、4 个阶段（§4）、与 M5 的验证（§5），然后根据 §6 的要点总结结果，并列出一批要带回的候选矩阵。允许下载 Qwen3-VL-2B 和 4B。不要提交。

## 10. 当前状态（M5 侧）

| 项目 | 状态 |
|---|---|
| `h3_text_rows_batch` | 已在 17 个测试用例上运行。8 个纯文本用例与现有转储（`H3_TEXT_INPUT_DUMP`）逐位一致。token ID 与用 transformers 读取 H3 的 tokenizer 文件夹相同。这就是 `q0_rows32/` |
| `corpus.py` | 已运行（496 条提示。确认不同 Python 也会产生相同文件） |
| `collect.py`、`fit.py`、`apply.py`、`fit_all.sh`、`compare_rows.py` | 用 8 个测试用例的小数据（895 行）在 CPU 上完整运行过。尚未在数字有意义的规模上运行 |
| 补丁 | 已确认可以应用到干净的 `c28a678` |
| 引擎中的加载 | 通过将 `fit.py` 生成的 1 层矩阵（带 `tap`）直接传入引擎的 `H3_TEXT_PROJECTION` 路径进行了验证。2B 和 4B 都能加载，与 PyTorch（`apply.py`）的差异为每行中位数 0.75–0.84%（BF16 舍入的量级），首行逐位一致。**1 层、无归一化的矩阵（最后一个编号以外的层）可以原样在引擎中使用** |
