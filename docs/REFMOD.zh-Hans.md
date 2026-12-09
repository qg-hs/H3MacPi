# 制作和使用 RefMod（已保存的参考）

[English](REFMOD.md) | [简体中文](REFMOD.zh-Hans.md) | [繁體中文](REFMOD.zh-HK.md)

RefMod 是一种小文件（`.safetensors`）：把参考图像、视频或音频编码一次后
保存而成。保存好的 RefMod 可以在任何一次生成中作为参考使用。
它不会被再次编码，文本编码器（Qwen）也看不到它，因此提示词里无需写
`<Picture 1>` 之类的编号。

它的格式与 ComfyUI 节点包
[ComfyUI-MiniMaxH3Mod](https://github.com/Luisacaotica/ComfyUI-MiniMaxH3Mod) 的 RefMod 格式一致。
在 H3MacPi 中制作的 RefMod 可以在 ComfyUI 中加载，在 ComfyUI 中制作的 RefMod
（包括由多个成员组成的捆绑包）也可以在 H3MacPi 中使用。

- [RefMod 是什么](#what-a-refmod-is)
- [需要准备什么](#what-you-need)
- [制作 RefMod](#making-a-refmod)
- [在生成中使用 RefMod](#using-one-in-a-generation)
- [管理 RefMod](#managing-refmods)
- [在别处制作的 RefMod](#refmods-made-elsewhere)
- [项目、续写与衔接](#projects-continuing-and-joining)
- [限制与注意事项](#limits-and-cautions)
- [API](#api)
- [工作原理](#how-it-works)
- [许可](#license)

## RefMod 是什么

普通参考（即「Reference images, videos and audio」中的文件）每次生成都要
经过两个步骤：

1. 先用视频或音频 VAE 编码，然后作为参考交给 DiT（负责绘制视频的部分）。
2. 图像和视频还会展示给 Qwen，这样提示词中的 `<Picture 1>` 或
   `<Video 1>` 才能指向它们。

RefMod 就是把第 1 步的结果保存下来的文件。生成时会跳过第 1 步，
直接把保存好的内容交给 DiT，第 2 步则不再执行。

| | 普通参考 | RefMod |
|---|---|---|
| 每次生成时是否编码 | 是 | 否（读取已保存的内容） |
| 是否展示给 Qwen | 是（带编号的 `<Picture n>` 等） | 否（没有编号） |
| 文件 | 图像、视频或音频本身 | `.safetensors`（几 KB 到几百 KB） |

由于 Qwen 看不到 RefMod，它不适合在提示词中用编号指代「这个人」或
「这个物体」。它会把参考的整体观感，连同提示词中的文字，一起带入生成。

## 需要准备什么

- **Ref2VA 模型。** 和参考功能一样，制作和使用 RefMod 都离不开 Ref2VA。
  如果还没有，可以在模型管理器中用「Add Ref2VA…」添加。
- 使用「Fast (int8 cache)」生成时，也会像普通参考一样使用 Ref2VA 缓存。

## 制作 RefMod

1. 在面板中选择「**From images**」，再选择
   「**Reference images, videos and audio**」。
2. 用「**Choose Files…**」添加作为起点的图像、视频或音频。
3. 在对应行上点「**Save as RefMod…**」。
4. 在表单中填写名称，然后点「**Create**」。

RefMod 会保存到 RefMod 文件夹
（`~/Library/Application Support/H3MacPi/RefMods/`），并显示在模型管理器的
「RefMod」列表中。开启「Replace the original reference with the RefMod」
（默认开启）时，RefMod 会占据参考列表中原始文件所在的那一行，位置不变；
关闭时，原始行会保留，RefMod 添加到末尾（两者都保留会让同一参考被计算
两次）。如果视频参考还使用其声音，该行会保留，RefMod 添加到末尾，
因为 RefMod 只保存画面。

制作 RefMod 和生成一样是 GPU 任务，所以如果在生成途中发起制作，会等这次
生成结束后才开始。表单中的「Stop」可以停止制作。

### 表单

| 字段 | 默认值 | 含义 |
|---|---|---|
| Name | 文件名 | 列表中的名称，同时也是文件名 |
| Resolution cap | 1024 px | 短边超过该值的图像或视频会在编码前缩小。不会放大任何内容（短边不足 320 px 的会放大到 320 px） |
| Frames to keep | 16 | 仅限视频。从整个视频中均匀抽帧，帧数会向下取整到 5、22、39……（16 会得到 5）。不足 5 帧的视频只使用第一帧 |
| Max seconds | 15 | 仅限音频。从开头起最多使用这么多秒 |

### 关于压缩 RefMod

H3MacPi 制作的每个 RefMod 都是 Full。它会原样保存编码后的内容，
与同尺寸下编码的普通参考一致。

ComfyUI-MiniMaxH3Mod 还提供「Compressed」，会把内容平均分摊到一个小网格中。
这样参考 token 更少，但细节和运动会丢失。用角色设计图制作的压缩 RefMod
只保留了粗略的颜色，结果画出来的是另一个人。因此，H3MacPi 不再提供制作
压缩 RefMod 的功能。在 ComfyUI 或其他地方制作的压缩 RefMod 仍可加载和
使用，列表会将它们显示为「Compressed」。

以下示例是在这台 Mac（M5，24 GB）上，用一张 768×512 的图像和 3 秒音频
制作的。时间为首次运行的耗时，包含加载 VAE。

| 制作内容 | 参考 token | 文件 | 时间 |
|---|---|---|---|
| 图像，Full | 384 | 74 KB | 6 秒 |
| 音频，3 秒 | 240 | 16 KB | 2 秒 |

作为对比，同一张图像在 Landscape、Small 设置下生成时作为普通参考只占 117 个
token。普通参考会缩小以适配输出尺寸，而 RefMod 会按制作时的尺寸使用
（默认短边最大 1024 px）。因此，Full RefMod 的 token 数可能比同一张图像
作为普通参考时更多。想减轻负担，可以用较低的分辨率上限来制作。

### 将多张图像堆叠成一个 RefMod

同一角色或物体的多张图片可以放进一个 RefMod。这就是
ComfyUI-MiniMaxH3Mod 的「stack」形式，网上公开的 RefMod
（20 到 22 张 512 px 的照片，Full）就是这样制作的。

1. 将两张或更多图像添加到参考列表。
2. 点列表下方的「**Stack Images into a RefMod…**」。
3. 在表单中勾选要堆叠的图像，然后点「**Create**」。

图像会逐张编码，并按顺序沿时间轴排列，每张占一个潜空间帧。列表会显示为
「4 images」之类。尺寸由第一张图像决定：其余图像会缩放以覆盖它，再从
中心裁剪。分辨率上限默认为 512 px。参考 token 会随每张图像增加。开启
「Replace the stacked references with the RefMod」时，所选图像所在的行会
被移除，RefMod 占据第一张的位置。一个堆叠最多包含 32 张图像，视频不能堆叠。

从角色设计图裁出的四个视图（正面、侧面、背面和脸部，尺寸 512×864）做成了
一个 1,728 token、325 KB 的堆叠，耗时 20 秒。用相同的提示词和种子生成，
头发和衣服效果不错。但裁剪图中的网格、标签和并排人物也一并带了进来，
而且为夜间户外舞台写的提示词仍然生成了类似设计图的画面。同样四张图像
作为普通参考时也是如此。请只堆叠展示角色本身的图片：不要文字或边框，
背景尽量接近纯色。

## 在生成中使用 RefMod

1. 选择「**From images**」，再选择「**Reference images, videos and audio**」。
2. 点「**Add RefMod…**」，从菜单中选择一个 RefMod。如果文件不在列表中，
   可以用菜单里的「Choose Files…」选择（旁边的「Choose Files…」也能接受
   `.safetensors`）。
3. 如有需要，可以和普通参考（图像、视频、音频）组合使用。顺序就是列表
   中的顺序。
4. 写好提示词，然后生成。

RefMod 所在行会显示名称、内容（种类、尺寸、token 数、Full 或压缩）以及
强度滑块。列表下方的「Tokens the references add」和「Memory needed」会把
RefMod 也计算在内。

### 强度

强度范围为 0.05 到 1，默认为 1。

- **1**：按原样使用保存的内容。
- **低于 1**：内容会与自身的模糊副本混合。值越低，参考丢失的细节越多，
  效果也越弱。

这是 ComfyUI-MiniMaxH3Mod 中 Apply 节点的算法。它表示模糊的程度，而不是
「按百分之多少复现」之类的权重。取 0.3 时，参考的形状和颜色仍在，
但细节已经相当模糊。

### 捆绑包

选择捆绑包（即包含多个 RefMod 的文件）会打开
「Choose the bundle's members」窗口。勾选要使用的成员，然后点「Add」：
每个成员都会成为参考中独立的一行，并有自己的强度设置。

### 音频 RefMod

用音频制作的 RefMod 同样可用。与普通音频参考不同，它不会把 `<Audio 1>`
放进提示词。普通音频参考旁边需要有图像或视频参考；音频 RefMod 则可以
单独使用。

### 编写提示词

RefMod 没有 `<Picture n>` 之类的编号。编号只分配给普通参考，并按种类
分别从 1 开始计数。例如，按「图像、RefMod、图像」的顺序，两张图像分别是
`<Picture 1>` 和 `<Picture 2>`。RefMod 的内容请用文字描述，
例如「a red ball…」。

## 管理 RefMod

从工具栏打开「**Model Manager**」，然后在列表中选择「**RefMod**」。

- 每行显示名称、文件位置及其内容（如果是捆绑包，则按成员分别显示）。
- 每行的「…」菜单包含「Rename」、「Show in Finder」、「Move the file to the
  Trash and remove」（对于 RefMod 文件夹之外的文件，则显示「Remove from the
  list」）。
- 「**Open Folder**」会在 Finder 中打开 RefMod 文件夹。放进去的
  `.safetensors` 会在下次打开时列出。
- 用「**Add…**」选取的文件会被复制到 RefMod 文件夹，并显示在列表中。
- 拖动行可以重新排序；「Add RefMod…」菜单会遵循这个顺序。

## 在别处制作的 RefMod

用 ComfyUI-MiniMaxH3Mod 的「Extract H3 RefMod」制作的文件，以及其他人
公开的 RefMod，都可以直接使用。可以在模型管理器的「RefMod」下用「Add…」
导入，也可以放进 RefMod 文件夹。

- 可读取的格式：单文件（格式 2 到 4）和捆绑包（格式 5），内容可以是
  图像、视频或音频。
- 损坏或形状错误的文件（例如有两帧的图像）会在列表中显示原因，
  且无法在生成中使用。
- H3MacPi 制作的是格式 4 的单文件，不制作捆绑包。

公开的 RefMod 附带发布者自己的许可和说明；使用前请先查看。对于基于
真实人物的 RefMod，请留意肖像权和名誉权问题。

## 项目、续写与衔接

- **项目。** 打开项目后生成时，所用到的 RefMod 文件会被复制到项目的
  `references` 文件夹中，与其他参考相同。强度和捆绑包成员也会被记录，
  「Restore Settings」会将它们恢复。删除原始 RefMod 不会破坏项目中视频的
  设置。
- **续写视频和衔接生成。** RefMod 会像普通参考一样沿用。
- **Custom Clips。** 关闭了「Use the same reference images」的片段，可以在其
  参考中用「Add RefMod…」添加 RefMod。与面板中一样，每行有自己的强度，
  遇到捆绑包时会询问要添加哪些成员。将片段导出到文件时，强度和捆绑包
  成员也会一并记录。

## 限制与注意事项

- RefMod 按其内容计入参考限制（9 张图像、3 个视频、3 个音频，共 12 个）。
  参考音频（包括 RefMod）总计最多 15 秒。
- 视频 RefMod 只保存制作时抽取的帧（默认为 5 帧），不会记住整段长视频的
  运动。
- 在别处制作的压缩 RefMod 已经丢失了细节和运动，不适合用于人物或角色。
- 由于 Qwen 看不到 RefMod，图像的背景、文字和布局往往会随角色一起被
  带入。要将角色放入另一个场景，请只用角色本身的图片制作 RefMod，
  或改用普通参考。
- RefMod 会保持保存时的状态。编辑原始图像后，请重新制作。
- RefMod 没有 `<Picture n>`，因此若要按编号区分多个人物，请使用普通参考。

## API

[本地 API](API.md) 可以完成上述所有操作（需要 `Authorization: Bearer <token>`）。
与 [API.md](API.md) 中一样，示例通过标准输入传入该请求头：
Mac 上的其他账户可以用 `ps` 读取命令行。

- 列出：`GET /api/refmods`
- 制作：`POST /api/refmods/extract`（制作期间，`GET /api/status` 中的
  `refmod_extracting` 为 true）。用 `POST /api/refmods/extract/cancel` 停止
- 生成：在 `POST /api/generate` 的
  `reference_paths` 中放入路径或 `{"path", "strength", "member"}`。

```bash
TOKEN_FILE="$HOME/Library/Application Support/H3MacPi/api-token"
printf 'Authorization: Bearer %s\n' "$(cat "$TOKEN_FILE")" |
curl -X POST http://127.0.0.1:8420/api/refmods/extract \
  -H @- -H "Content-Type: application/json" \
  -d '{"path": "/Users/me/Pictures/cat.png", "name": "cat"}'
```

```bash
TOKEN_FILE="$HOME/Library/Application Support/H3MacPi/api-token"
printf 'Authorization: Bearer %s\n' "$(cat "$TOKEN_FILE")" |
curl -X POST http://127.0.0.1:8420/api/generate \
  -H @- -H "Content-Type: application/json" \
  -d '{"prompt": "a cat walks through a garden",
       "reference_paths": [{"path": "/Users/me/Library/Application Support/H3MacPi/RefMods/cat.safetensors", "strength": 0.8}]}'
```

`strength` 大于 0 且不超过 1，`member` 是捆绑包成员的编号（从 0 开始）。
每个字段的说明见 [API.md](API.md)。

## 工作原理

RefMod 会原样保存 Ref2VA 视频 VAE（图像、视频）或音频 VAE（音频）生成的
归一化潜空间。ComfyUI 的 VAE 会产生相同的值，因此两边的 RefMod 无需转换
即可通用。生成时，这个潜空间会被放到普通参考潜空间所在的位置，并且不会
向 Qwen 展示任何内容。强度所涉及的模糊处理遵循上游定义，并已对照 PyTorch 校验。
详情请参见[技术参考](TECHNICAL.md)中的「RefMods: saved reference latents」。

H3MacPi 不包含以下 ComfyUI-MiniMaxH3Mod 功能：`copies`（将同一 RefMod
堆叠多次）、保留预设、逐步改变强度的曲线、把 RefMod 还原成图像再展示给
Qwen 的实验性路径、堆叠视频、将多个来源合并或遮罩成一个 RefMod，
以及制作捆绑包。

## 许可

RefMod 的格式和算法遵循 ComfyUI-MiniMaxH3Mod（MIT License，作者 Luisa），
但不包含其任何代码
（[THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md)）。在 H3MacPi 中制作的
RefMod 由 MiniMax H3 模型的 VAE 编码（MiniMax H3 Community License）。
制作所用的图像、视频和音频，其权利仍归各自所有者所有。分享或使用
RefMod 时适用哪些条件，需要你根据模型许可和源材料的权利自行判断。
