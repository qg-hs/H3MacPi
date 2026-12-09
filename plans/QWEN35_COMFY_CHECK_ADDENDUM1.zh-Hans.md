# 追加步骤 1（2026-11-28）：统一台词标签、用视频确认

[English](QWEN35_COMFY_CHECK_ADDENDUM1.md) | 简体中文 | [繁體中文](QWEN35_COMFY_CHECK_ADDENDUM1.zh-HK.md)

根据阶段 0、1 的结果，希望尝试以下内容。

## 对结果的理解

- 阶段 0 合格。公开的文件和实现示例在 CUDA 上也能输出与 H3MacPi 相同的行。
- 阶段 1（Plato's Key 的节点）在没有台词的句子中可用。3 条都能读取，层也与文件一致，不施加归一化。除去首行后，与 H3MacPi 的行相同。
- 有台词的句子中行发生偏移的原因，是原生 Qwen3-VL 的 `tokenizer_config.json` 中没有 H3 的标签。H3 的 `tokenizer_config.json` 只是在 Qwen3-VL 的版本末尾按此顺序加了 7 个标签（`<d>`、`</d>`、`<|cutoff|>`、`<|lyrics_start|>`、`<|lyrics_end|>`、`<|caption_start|>`、`<|caption_end|>`）。
- 首行会被节点替换为自己的值。1 层矩阵方向相同，只是范数相差约 3%，但 4 层矩阵方向相反（余弦 −0.95）。影响只能通过视频观察。

## 阶段 1b：给原始模型的 tokenizer 加标签

本套件的 `donor_tokenizer_h3/tokenizer_config.json`，是在 Qwen3-VL-4B（以及 2B。同一文件）的 `tokenizer_config.json` 的 `additional_special_tokens` 末尾加上上述 7 个标签。在 M5 上确认的结果是，`tokenizer.json` 保持不变，替换为此文件的 transformers tokenizer 在 5 件中都输出了与 H3MacPi 相同的 token ID（`tstation` 177、`tstationk` 179、`tenl` 175。`<d>` 为 151669）。

1. 把 Qwen3-VL-4B-Instruct 准备为本地文件夹（把 HF 缓存的快照整体复制。权重可以用硬链接或符号链接）。2B 也同样处理。
2. 把该文件夹的 `tokenizer_config.json` 替换为 `donor_tokenizer_h3/tokenizer_config.json`。
3. 在“Plato's Key Load Any HF Text Encoder (H3)”的原始模型中指定该本地文件夹。如果节点不接受路径，记录该情况并跳过此处。
4. 用 3 个矩阵重新计算有台词的 3 件（`tenl`、`tstation`、`tstationk`），用 `compare_comfy.py` 比较。

观察点：

- 行数和 `<d>` 的位置是否与 H3MacPi 相同。
- 除去首行后的余弦中位数，是否与没有台词的句子一样在 0.9999 左右。

## 阶段 2（ClipProj）如果空间不足可以跳过

由于 Plato's Key 的节点已经通过了没有台词的句子，降低优先级。磁盘剩余 5.3 GB 时，可能没有余量放置 ComfyUI 用的 4B（fp8）。

## 阶段 3：视频与声音（优先）

用 MiniMax H3 的 ComfyUI 流程，以相同的种子制作。尺寸、帧数、种子按 README 的 §2 表。

| 件 | (a) 32B | (b) 4B、1 层、阶段 1b 的 tokenizer | (c) 4B、4 层、阶段 1b 的 tokenizer |
|---|---|---|---|
| `tstation`（汉字台词） | 制作 | 制作 | 制作 |
| `ten1`（英语叙述） | 制作 | 制作 | 有时间的话 |
| `tja1`（日语叙述） | 制作 | 制作 | 有时间的话 |

- (b) 保持节点的默认值（`inject_token0_sink` 开）即可。
- (c) 是为了观察首行方向相反这一情况的影响。如果画面崩坏或声音紊乱，记录下来。
- 如果阶段 1b 不顺利，就用原生 tokenizer 制作 (b)(c)，记录 `tstation` 的台词听起来如何。

在 H3MacPi 中制作相同件的结果（参考。4B、1 层）如下。

- 汉字台词只有第一个词不同，其他都正确。
- 英语叙述符合文字。
- 日语叙述与 32B 一样不符合文字（节点中应该也相同）。

## 希望返回的内容

- 在 `report.md` 中加上阶段 1b 和阶段 3 的结果。
- 阶段 1b 中导出的行文件。
- 阶段 3 的视频和工作流的 JSON。
