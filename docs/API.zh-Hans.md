# H3MacPi 本地 API 参考

[English](API.md) | [简体中文](API.zh-Hans.md) | [繁體中文](API.zh-HK.md)

本文档面向开发者，介绍如何在本地通过脚本操作 H3MacPi。使用前应用必须正在运行。安装方法请参阅 [README](../README.md)。

## API

**API 默认关闭，需要手动开启**（自 v0.10.0 起）：打开 **H3MacPi > 常规设置…**（⌥⌘,），在 API 标签页中勾选 **使用 API**。开启后立即开始监听，该设置会被记住，下次启动时依然有效。关闭后服务器随即停止并删除 token 文件；关闭期间不会监听任何端口，也不会响应任何请求。

只要 `H3MacPi.app` 正在运行且 API 已开启，它就会在 `http://127.0.0.1:8420` 上提供纯 JSON API。该 API 直接基于 POSIX socket 实现（见 [HTTPServer.swift](../native/H3MacPi/Sources/H3MacPi/HTTPServer.swift)），不依赖 Network.framework 或任何第三方服务器，也无需另行启动或停止进程。它驱动应用的主 `GenerationViewModel`／引擎实例，也就是第一个窗口所显示的那个（见 [AppModels.swift](../native/H3MacPi/Sources/H3MacPi/AppModels.swift) 和 [GenerationViewModel+API.swift](../native/H3MacPi/Sources/H3MacPi/GenerationViewModel+API.swift)）。应用运行期间，即使所有窗口都已关闭，API 仍会继续响应；关闭窗口会一并关闭其中的项目，因此需要时可用 `POST /api/project/open` 重新打开。任何时刻都只有一个任务，且与显示该实例的窗口共用——在窗口中点击生成按钮和调用 `POST /api/generate` 会争抢同一个槽位，没抢到的一方会收到明确的 `409`。

由其他源（origin）的网页发起的 POST 请求会收到 `403`：只要 `Origin` 头不是 `http://127.0.0.1:8420` 或 `http://localhost:8420`，或者带有浏览器自动添加的 `Sec-Fetch-Site: cross-site` / `same-site`，请求都会被拒绝，因此你访问的网站无法操纵本应用。脚本和 `curl` 不会发送这两个头，不受影响；`GET` 请求仍照常响应。

如果请求的 `Host` 头中的主机名既不是 `localhost` 也不是 IP 地址（端口不限），请求会收到 `403`。这可以阻止网页通过 DNS 重绑定访问本机：页面把自己的域名解析到 127.0.0.1 后，发出的 `Host` 仍然是该域名。curl 和各类脚本库会根据 URL 自动设置 `Host`，所以 `http://127.0.0.1:8420`、`http://[::1]:8420` 或 `http://localhost:8420` 都可以直接使用。

每个请求都必须通过 `Authorization: Bearer <token>` 携带应用的 API token；缺少 token 或 token 错误时，包括 `GET` 在内的所有端点都会返回 `401`。Mac 上的每个账户和每个进程都能访问 `127.0.0.1`，并不限于你自己；API 会读取你的提示词、路径和结果，并以你的身份写入文件，因此 token 是确保只有你能使用它的手段。应用每次启动都会生成新 token，写入 `~/Library/Application Support/H3MacPi/api-token`；该文件只有你的账户可读（权限模式 `0600`），正常退出时会被删除。每次启动脚本时都应读取该文件，不要另存 token 副本。**H3MacPi > 常规设置…**（⌥⌘,）会显示地址和 token，并提供复制按钮（以及一个 curl 示例），点击 **重新生成…** 会立即更换 token。不要把 token 放在命令行或 URL 中：Mac 上的其他账户可以用 `ps` 读取每个进程的命令行。使用 curl 时，请按下面的示例通过标准输入传入该头（`printf` 是 shell 内置命令，不会出现在 `ps` 中）；其他语言的脚本应读取文件，并在自己的代码中设置该头。

| 方法 | 路径 | 作用 |
|---|---|---|
| `POST` | `/api/generate` | 启动一个任务。JSON 请求体会完全替换当前草稿（见下文）；启动成功返回 `202`，请求有误返回 `400`，已有任务在运行时返回 `409`（H3 Prompt Studio 的本地 LLM 占用 GPU 时也一样；见下文“共享 GPU”）。`202` 响应包含 `job_id`（可用 `GET /api/jobs/{id}` 跟踪）和 `state`。如果请求体带有 `client_request_id`（客户端自定的 ID，1 到 128 个字符），再次发送相同的 ID 和相同的请求体（键顺序无关）不会启动新任务，而是返回同一个任务，状态码为 `200` 且 `"duplicate": true`，因此响应丢失的请求可以安全重发；相同的 ID 搭配不同的请求体则返回 `409`。 |
| `GET` | `/api/status` | 引擎／任务状态、进度比例、阶段及阶段说明、错误消息，以及结果是否就绪。同时运行多个视频或拼接生成时，`batch` 给出 `index`/`total`/`chained`，以及整个运行的 `elapsed_seconds` 和 `estimated_remaining_seconds`（当前视频的实时估计加上后续视频，并按目前观察到的速度折算）；顶层的 `estimated_remaining_seconds` 仍只针对当前视频。`generation_kind` 表示创作面板要生成的内容（`video` 或 `image`）；`generating_image` 表示当前运行中的生成是否产出图像；`form` 是表单当前保存的输入：视频侧包括 `prompt`、`creation_method`、`image_input_mode`、`first_frame`、`last_frame` 和 `references`（路径）；`image` 下的图像侧包括 `prompt`、`size`、`width`、`height`、`count`、`references`（编辑所用的图片，以路径表示，顺序与提示词中一致；仅凭提示词生成图像时为空）和 `plan`（表单完成计算后，编辑将占用的资源——在此之前以及没有参考图时为 `null`：`verdict` 为 `ok` / `tight` / `too_large`，另有 `text_tokens`、`vision_tokens`、`text_token_limit`、`dit_tokens`、`dit_reference_tokens`、`peak_bytes`、`memory_bytes`、`peak_stage`）。`form_revision` 是表单的修订号（用于 `POST /api/draft` 的 `expected_form_revision`）。`job_id` 是当前运行的 API 任务（没有则为 `null`）。 |
| `POST` | `/api/cancel` | 取消正在运行的任务（如果有）。传入 `{"job_id": "…"}` 时，只取消**该任务，且仅当它正在运行**（未知 ID 返回 `404`；任务已完成，或另一个生成正在运行，则返回 `409`，并且不取消任何任务）。 |
| `GET` | `/api/jobs` | 记录 `POST /api/generate` 已接受的任务（最新的在前；支持 `limit`，默认 50），以及 `active_job`。`?client_request_id=…` 返回该 ID 对应的任务（没有则 `404`）。最近 200 条记录保存在 `~/Library/Application Support/H3MacPi/api-jobs.json`，重启后仍然存在。 |
| `GET` | `/api/jobs/{id}` | 单个任务：`job_id`、`client_request_id`、`kind`、`state`（`accepted`、`running`、`completed`、`failed`、`cancelled`、`interrupted`）、`message`、`project_path`、时间戳（`created_at`、`started_at`、`finished_at`）、`cancel_requested`、`outputs`（任务添加到项目中的文件：`file`、`path`、`joined_clips`）和 `result`（用于展示的结果：链式生成时为拼接后的视频，否则为最后一个）。应用退出时仍在运行的任务会变为 `interrupted`（用它的 `client_request_id` 仍能查到；请换一个新 ID 重新生成）。 |
| `POST` | `/api/validate` | 检查用于 `POST /api/generate` 的视频请求体（带 `count`），但不进行生成。请求体由与 `generate` 相同的代码读取，表单自身的检查也会执行（提示词、输入、文本编码器、续接、自定义片段、LoRA 文件、pi-H3 步数……），随后**表单和 LoRA 设置会被恢复**：不会有任何改变，也不会启动任何任务。始终返回 `200`，包含 `valid`、`problems`、`status`，以及读取请求体被拒时的 `error`、`normalized`（读取后的表单，结构同项目保存时）、`memory`（`verdict`、`peak_bytes`、`memory_bytes`，尚未估算时为 `"unchecked"`）和 `form_revision`。尚不支持 `"kind": "image"` 或 `from_form`。 |
| `POST` | `/api/draft` | 把相同的视频请求体填入表单，但不启动生成（便于在窗口中检查，再在那里点击“生成”）。如果同时传入 `expected_form_revision`（`GET /api/status` 返回的 `form_revision`），而表单在那之后已发生更改，则返回 `409`，并且不做任何修改。请求体在读取阶段被拒时，表单和 LoRA 设置保持原样（`400`）。生成期间返回 `409`。接受时返回：`{"ok": true, "problems", "form", "form_revision"}`（`problems` 是表单的警告，不会阻止草稿）。 |
| `GET` | `/api/capabilities` | 本应用及其模型可以接受哪些请求：`api_version`（3）、`jobs`（`client_request_id`、重复请求、按任务取消、各状态）、应用版本和构建号、主要端点、`validate` 和 `draft` 接受的内容、秒数、自定义片段秒数、步数和数量的范围、当前视频模型（名称、`family`、步数，以及**它是否实际具备标准文本编码器 Qwen3-VL-32B**）、图像模型（是否为 P-H3-Image、是否允许轻量文本编码器），以及每个文本编码器的 `ready`、`available`（对标准编码器而言：当前模型是否具备）和 `can`（文本、首帧/尾帧、图像参考、RefMod、视频/音频参考、续接、链式生成、自定义片段、强制音频）。 |
| `GET` | `/api/result/video` | 以 `video/mp4` 流式传输当前结果；没有结果时返回 `404`，结果被下一个任务的 `generate()` 调用删除后同样返回 `404`。 |
| `GET` | `/api/result/image` | 以 `image/png` 返回预览中显示的项目图像；没有显示图像时返回 `404`。 |
| `GET` | `/api/models` | 已注册的 H3 模型目录（id、名称、路径、是否处于活动状态）。 |
| `GET` | `/api/image-models` | 已注册的静态图像模型文件夹（id、名称、路径、是否处于活动状态）。图像模型文件夹包含 `transformer/`（MiniMax H3 Image DiT）、`vae/`（图像 VAE 及其 `config.json`）、`tokenizer/`；如果没有自己的 `text_encoder/`（与视频模型的相同），则读取已注册视频模型的 `FL2VA/text_encoder`。`setup` 描述应用自己下载的模型：`phase`（`idle`、`listing`、`downloading`、`copying the text encoder`、`verifying`、`done` 或 `failed: ...`）、`location`（用于创建该模型专属文件夹的目录）、`directory`（该文件夹）、`installed`、`verified`（每个权重的 SHA-256 都与固定修订版本一致）、`repo`、`revision`、`license`、`license_url`、`download_bytes`，下载期间还有 `downloaded_bytes` / `total_bytes`、`text_encoder`（`own`：位于模型文件夹中；`shared`：使用视频模型的，在原位置读取；`needs_choice`：所选视频模型的文本编码器未找到，且已注册视频模型的文本编码器是否内容相同（每个完整文件的 SHA-256 相同）尚不可知，因此在选定之前不会读取任何一个；`missing`：没有可读取的）、`text_encoder_directory`（读取的文件夹，或 `null`）和 `text_encoder_video_model`（为其选定的视频模型文件夹，记录在模型文件夹中的 `H3IMAGE_TEXT_ENCODER.json` 里，包含每个文件的大小、前 1 MiB 的 SHA-256 和完整文件的 SHA-256；在找不到它时，只读取另一个已注册视频模型，且其文件已知具有相同的完整文件 SHA-256；未选择时为 `null`）。`phase` 还可以是 `comparing the text encoder`（放弃复制前的检查）和 `reading the text encoder`（正在读取所选视频模型的文本编码器以计算其 SHA-256）。 |
| `POST` | `/api/image-models/add` | `{"path", "name"?}` 注册一个图像模型文件夹，并将其设为当前使用的模型；文件夹不符合要求时（缺少某个部分，或其 transformer 实为视频模型）返回 `400` 并说明原因。返回列表。 |
| `POST` | `/api/image-models/setup` | `{"confirm_license": true}` 启动与设置面板按钮相同的流程：从 Comfy-Org/MiniMax-H3-Image 的固定修订版本下载 MiniMax H3 Image DiT 和 VAE（约 22 GB，支持断点续传），从 MiniMaxAI/MiniMax-H3-Image 获取 VAE 配置、tokenizer 和许可证文本，让已安装视频模型的文本编码器可供使用（视频模型在同一卷上时创建克隆；在另一卷上则不复制：记录该视频模型，并直接在原位置读取其文本编码器），检查每个文件的 SHA-256（不一致的文件会被删除并列出文件名），将记录写在权重旁，并注册模型。未确认时返回 `400`——适用 MiniMax-H3-Image Community License Agreement，该协议与视频模型的协议不同，禁止在欧盟、英国、韩国和美国使用该模型及生成的图像；已在运行时返回 `409`。必须先安装一个视频模型。`"location"`（可选）是用于创建该模型专属文件夹的目录，例如放在另一块磁盘上——即面板中的“位置”；`null` 表示使用应用自己的位置。如果模型在当前所在位置已有文件（请先在面板中删除），或文件夹不存在、无法写入，则返回 `400` 并说明原因。返回列表；轮询 `GET /api/image-models` 获取 `setup.phase`。 |
| `POST` | `/api/image-models/setup/cancel` | 停止设置流程（没有在运行时返回 `409`）。下载会从断点继续。 |
| `POST` | `/api/image-models/share-text-encoder` | `{"video_model"?}` 让 MiniMax H3 Image 共用某个视频模型的文本编码器（设置面板中的“与视频模型共用…”）：在后台读取模型文件夹中的副本，以及持有相同文件（名称、大小、前 1 MiB）的已注册视频模型的文本编码器，并比较它们的 SHA-256（此时 `phase` 为 `comparing the text encoder`）；匹配时删除副本，改为在原位置读取视频模型的文本编码器；不匹配时不做任何改变，`phase` 变为 `failed: ...`。完成后 `phase` 为 `idle`。如果副本不占用自己的空间（是克隆），或没有视频模型持有相同的文本编码器，返回 `409`。如果之前切换留下的 `text_encoder.removing` 存在，且与该次切换的记录不匹配，也返回 `409`（应用只会删除或恢复记录所涵盖的内容）。对于已经在读取视频模型文本编码器（或处于 `needs_choice`）的模型，`video_model`（已注册视频模型的文件夹）用于选择使用哪一个（未注册或没有文本编码器时 `400`）；其文件会先在后台完整读取并校验，然后才写入记录（`phase` 为 `reading the text encoder`；之前读取过的文件则立即完成）；内容不同的模型在相同种子下会生成不同的图像。设置期间或任何窗口正在生成图像时返回 `409`。比较或读取运行期间无法生成图像。返回列表。 |
| `GET` | `/api/refmods` | RefMod 库（模型管理 > RefMod）：每个文件的 `id`、`name`、`path`，以及从文件头部读取的 `format_version`、`bundle`、`file_name` 和 `members`（`index`、`kind` 为 image/video/audio、`mode` 为 full/compressed、`latent_t`/`latent_h`/`latent_w`、`tokens`、`name`、`source`、`pool`、`optimize_steps`、`supported`）——文件仍在读取时为 `null`，无法读取时则带有 `error`。 |
| `POST` | `/api/refmods/extract` | `{"path", "name"?, "mode"?, "resolution_cap"?, "latent_frames"?, "max_seconds"?}` 从图像、视频或音频文件制作 Full RefMod，存入 RefMods 文件夹：`mode` 只能是 `full`（`compressed` 返回 `400`：H3MacPi 不再制作压缩 RefMod，但仍会加载它们），`resolution_cap` 是短边上限（单位为像素，默认 1024），`latent_frames` 是视频保留的帧数（默认 16），`max_seconds` 是音频保留的秒数（默认 15）。用 `"paths": [...]` 代替 `"path"` 时，可将 2 到 32 张静态图像按顺序各取一个 latent 帧，堆叠成一个 RefMod（即上游所说的“stack”；此时 `resolution_cap` 默认 512；第一张图像确定画布，其余图像按 cover 方式裁剪到该画布）。返回 `202` 和 `{"output"}`，也就是即将写入的文件；已有另一个 RefMod 正在制作时返回 `409`。它会在生成任务之后于引擎队列中运行；`GET /api/status` 会报告 `refmod_extracting`、`refmod_extract_phase`、`refmod_extract_progress`（该阶段自身的 0-1）和 `refmod_extract_name`，完成时 `message` 会说明。 |
| `POST` | `/api/refmods/extract/cancel` | 停止正在制作的 RefMod（没有正在制作的任务时返回 `409`）。 |
| `GET` | `/api/loras` | 已注册的 LoRA 文件（id、名称、路径、强度、推荐步数、是否启用、在模型管理器中设置的步数规则 `sampler` 和 `audio_shift`，以及来自文件元数据的 `recommended_sampling`——文件仍在读取时为 `null`）。 |
| `GET` | `/api/upscalers` | 放大方法：`id`、`label`、`available`、`min_scale` 和 `max_scale`（`scale` 接受的范围；给定视频可能提前停止），以及无法选择时的 `reason`（此 Mac 不支持，或其模型未安装）；如果因生成、缓存构建或导入而需要等待，则给出 `busy_reason`。对于 `swiftVR`，还提供 `model_directory`、`model_installed`（原始权重在此）、`original_removed`（转换后已删除）、`cache`（运行时使用的已转换 `.h3vc`，或 null）、`license_accepted`、`setup`（`idle`、`listing`、`downloading`、`verifying`、`converting n/30`、`failed: …`、`done`），以及固定来源信息：`revision`（下载锁定到的 H-oliday/SwiftVR 修订版本，即最后一个在其模型卡中声明权重采用 Apache License 2.0 的修订版本）、`declared_license`、`verified`（此处的文件已按该修订版本通过 SHA-256 校验）和 `verified_at`。下载（约 20 GB）和转换可在应用中启动（放大视频 → 准备模型…，或 模型管理 → 放大模型），也可通过 `POST /api/upscalers/swiftVR/setup` 启动。 |
| `POST` | `/api/upscalers/swiftVR/setup` | `{"confirm_license": true}` 启动与面板按钮相同的流程：列出固定修订版本，下载缺失内容，按该修订版本校验每个文件的 SHA-256（不一致的文件会被删除并在 `setup` 中列出文件名），将许可证文本和记录保存在权重旁，并针对此 Mac 进行转换。返回 `{"ok", "setup"}`；未确认时 `400`（确认表示已阅读应用显示的许可声明）；已在运行时，或在首次转换之前有生成、缓存构建或导入占用 GPU 时，返回 `409`。可在 `GET /api/upscalers` 中跟踪 `setup`。 |
| `POST` | `/api/upscalers/swiftVR/remove-original` | 删除已转换的原始下载权重（约 20 GB）。转换后的缓存会保留，SwiftVR 仍可继续使用。返回 `{"ok", "freed_bytes", "cache"}`；原始权重不在此处、尚未针对此 Mac 转换，或模型正在设置时返回 `409`。再次转换需要重新下载。 |
| `POST` | `/api/upscalers/seedVR2/setup` | `{"confirm_license": true}` 列出 mlx-community/SeedVR2-3B-mlx-int8 的固定修订版本，下载缺失内容（约 4.7 GB，支持断点续传），按该修订版本校验每个文件的 SHA-256（不一致的文件会被删除并在 `setup` 中列出文件名），并将 Apache License 2.0 文本和记录保存在权重旁。无需转换：引擎直接读取文件。返回 `{"ok", "setup"}`；未确认时 `400`，已在运行时 `409`。对于 `seedVR2` 和 `seedVR2Video`，`GET /api/upscalers` 会报告 `model_directory`、`model_installed`、`license_accepted`、`setup`、`revision`、`declared_license`、`verified` 和 `verified_at`；`seedVR2Video` 还会报告 `window_frames`（17）、`overlap_frames`（5）和 `blend`（`hann`），说明它如何切分视频。 |
| `POST` | `/api/upscalers/openH3/setup` | `{"confirm_license": true}` 列出 Efficient-Large-Model/Open-H3-Regenerate-2K 的固定修订版本，下载缺失内容（合并后的 FP32 LoRA，约 12.5 GB；latent 放大器，691 MB；许可证文件；支持断点续传；如果 LoRA 文件夹中没有记录修订版本的副本，还包括 LightX2V Turbo v1.2，1.4 GB），按该修订版本校验每个文件的 SHA-256（不一致的文件会被删除并在 `setup` 中列出文件名），从合并 LoRA 中单独提取精修部分（rank 0–383）为 BF16（`extracting`，约 4.2 GB），删除合并文件并写入记录。返回 `{"ok", "setup"}`；未确认时 `400`，已在运行时 `409`。对于 `openH3`，`GET /api/upscalers` 会报告 `model_directory`、`model_installed`、`license_accepted`、`setup`（包括 `extracting`）、`revision`、`declared_license`（MiniMax H3 Community License）、`verified`、`verified_at`、`turbo`（它使用的 Turbo 文件）和 `max_pixels`。在 `GET /api/upscalers` 中，`openH3` 还会以 `strengths`（`id`、`label`、`sigmas`）和 `default_strength` 列出它支持的强度。 |
| `GET` | `/api/text-encoders` | 可用于生成视频的文本编码器：`standard`（H3 自带的 Qwen3-VL-32B，位于模型文件夹中）以及轻量编码器 `qwen3vl-4b`、`qwen3vl-4b-4layer`、`qwen3vl-2b`、`qwen3.5-9b`、`qwen3.5-9b-mlx4`。轻量编码器不支持续接、拼接片段或强制音频；它们支持首帧和尾帧、图像参考和 RefMod（不支持参考视频或音频），并能为 MiniMax H3 Image 提供图像参考。每项包含 `id`、`label`、`ready`、`selected`、`takes_images` 和 `text_to_video_only`（即 `takes_images` 的反面）；轻量编码器还包含 `download_bytes`、`missing_bytes` 和 `components`（`repo`、`revision`、`directory`、`present`、`verified`、`bytes`：它下载的仓库及其固定修订版本）。顶层：`selected`、`directory`（存放位置）、`setup`（`idle`、`listing`、`downloading`、`verifying`、`failed: …`、`done`）、`setup_id`、`license_accepted` 和 `license_notice`。 |
| `POST` | `/api/text-encoders/setup` | `{"id", "confirm_license": true}` 启动该轻量编码器对应的面板按钮操作：列出固定修订版本，下载缺失内容（支持断点续传），按应用的记录校验每个文件的 SHA-256（不一致的文件会被删除并在 `setup` 中列出文件名），并在文件旁写入记录。返回 `{"ok", "setup"}`；`id` 不是上述之一或未确认时 `400`，另一个设置正在进行时 `409`。可在 `GET /api/text-encoders` 中跟踪 `setup`。 |
| `GET` | `/api/project` | 打开的项目：名称、路径、`untitled`（窗口的未命名项目，保存前存放于 Application Support/H3MacPi/UntitledProjects；0.9 及更早版本的项目仍留在 Untitled）、数量，以及其中的视频（file、seed、完成时间、生成时间、`continued_from`、`can_continue`，拼接视频还有 `joined_clips` / `planned_clips`；`source_image` 是视频首帧所对应项目图像的 `asset_id`）。静态图像位于 `images` 下（file、path、`asset_id`、`width`、`height`、完成时间、从文件导入时的 `imported_from`、`has_latent`；生成的图像还有 `seed`、`prompt` 和生成时间；由编辑生成的图像还有 `references`，即按顺序构成它的图片：`file`、`source_image`（该图片对应的项目图像的 `asset_id`）、编码时的 `width` 和 `height`，以及 `used_latent`），并带有 `importing_images` 和 `displayed_image`（预览中的那张）。 |
| `POST` | `/api/project/new` | `{"name", "directory"?}` 按当前表单创建项目（默认目录 `~/Movies/H3MacPi`）并打开它。 |
| `POST` | `/api/project/open` | `{"path"}` 打开项目文件夹；表单会载入其保存的状态。 |
| `POST` | `/api/project/close` | 关闭项目。窗口会继续使用一个新的未命名项目（`{"ok": true, "untitled": true}`）；不含任何视频或图像的未命名项目会被删除。 |
| `POST` | `/api/project/save` | `{"name", "directory"?}` 为打开的未命名项目命名：其文件夹（包含所有视频、记录和 latent）会移动到 `directory/name`（默认目录 `~/Movies/H3MacPi`），项目随后采用该名称。移动完成后返回项目；项目已有名称或文件夹已存在时 `400`，生成、放大、导入、导出或另一次移动正在运行时 `409`。 |
| `POST` | `/api/project/move-video` | `{"video", "project"}` 将该视频移动到项目文件夹 `project`：其记录和 latent 随之移动，拼接生成时其片段文件夹（`chains/<name>`）也一起移动；记录所用的输入文件会被复制到该项目的 `references` 中，已占用的名称会得到 `-2`、`-3`…… 移动完成后返回 `{"ok", "project", "video"}`（它在该项目中的名称）；如果目标不是项目，或与当前项目相同，返回 `400` 并说明原因，正在写入文件时 `409`。 |
| `POST` | `/api/project/restore` | `{"video"}` 将该视频的请求放入表单，并固定其种子。 |
| `POST` | `/api/project/use-as-reference` | `{"video"}` 将该视频作为参考视频添加到表单。 |
| `POST` | `/api/project/delete-video` | `{"video"}` 将该视频及其记录移到废纸篓。 |
| `POST` | `/api/project/join` | `{"video"}` 将以该视频结尾的续接链拼接为项目中的 `<name>_joined.mp4`，并附带记录（对每段承接部分做交叉淡化），完成后返回 `{"path", "clips"}`。 |
| `POST` | `/api/project/upscale-video` | `{"video", "upscaler"?, "scale"?, "strength"?}` 为该项目的视频制作放大副本（2x 时为 `<name>_x2.mp4`，声音和元数据保持原样）；`scale` 是最多两位小数的数字（默认 2）。AI 放大器从 1 开始（尺寸不变，重新绘制），`standard` 和 `metalFX` 从 1.1 开始，后两者最大到 8，其他最大到 4，视频某一边达到 4096 像素、GPU 内存上限或 Open-H3 的 1344x768 限制时会更早停止；超过时返回 `400` 并说明范围。`upscaler` 为 `standard`（默认：高质量缩放，输出尺寸与 ×2 相同）、`metalFX`（MetalFX 空间缩放）、`realESRGANGeneral` 或 `realESRGANAnime`（Real-ESRGAN AI 放大，已内置）、`swiftVR`（SwiftVR 单步 AI 视频超分辨率；仅在权重已安装并转换后可用，见 plans/UPSCALE_PLAN.md），或 `swiftVRFourX`（同一模型以 4x 修复，帧较大时采用重叠分块，再将帧缩小到所选 scale：更柔和、更忠实于源，耗时约为五倍）。`seedVR2` 使用 SeedVR2-3B 逐帧处理（细节最多，但速度也慢得多；仅在权重安装后可用；实验性）；`seedVR2Video` 是同一模型以 17 帧为窗口、窗口间共享 5 个交叉淡化帧（闪烁更少，耗时约两倍，24 GB Mac 上最高 1920×1088；实验性）。`openH3` 是 Open-H3 重生成：视频的 latent 会被加宽，再由 H3 自身分两到三步重新绘制；`strength` 选择重绘程度：`light`（默认，σ 0.4）、`medium`（σ 0.7）或 `strong`（σ 0.909，源方案），对其他放大器则返回 `400`；尺寸会取整到 H3 的 1344×768 限制以内，只有带 latent 文件的生成视频才符合条件，仅在 `GET /api/upscalers` 报告 `model_installed` 时可用，无法处理的视频或倍数会返回 `400` 及原因（实验性）。立即返回 `{"video"}`，即新视频将要使用的名称；如果某一边会超过 4096 像素则 `400`，另一个放大正在运行，或对于 `swiftVR`、`seedVR2` 和 `seedVR2Video`，生成、缓存构建或导入正在运行（它们需要独占 GPU）时 `409`。`GET /api/status`（以及 `GET /api/project`）会报告 `upscaling_video`、`upscale_progress`（0-1）和 `message`。 |
| `POST` | `/api/upscale-file` | `{"path", "output", "upscaler"?, "scale"?}` 将任意视频文件放大后写入 `output`（一个 `.mp4` 路径），使用相同的放大器和缩放范围。视频会先写入 `output` 旁的隐藏文件，完成后再替换，因此放大失败或被取消时，现有 `output` 保持不变；`output` 指向输入文件本身（包括通过 `..`、符号链接或硬链接）时返回 `400`。其他站点的网页发送该请求时返回 `403`（外部 `Origin`，或 `Sec-Fetch-Site: cross-site` / `same-site`）；脚本和 `curl` 不受影响。`409` 情况同上。立即返回；进度和结果同上。 |
| `POST` | `/api/upscale/cancel` | 停止当前正在运行的放大；未完成的文件会被删除。没有在运行时 `409`。 |
| `POST` | `/api/project/import-video` | `{"path", "size_profile"?, "carry_frames"?, "crop_position"?}` 把在别处制作的视频导入打开的项目，以便续接：将其转换为最接近原始尺寸的分辨率（`"size_profile": "current"` 保持表单的尺寸，给出尺寸名称则采用该尺寸）和 24 fps，并把表单设置为从它续接；`carry_frames`（22、39 或 56；默认 22）是承接其结尾的长度；`crop_position`（`[x, y]`，各 0-1；默认 `[0.5, 0.5]`）指定宽高比不同而需要裁掉一部分时，保留部分所在的位置（`[0, 0.5]` 表示保留左侧）。立即返回 `{"video"}`，即新视频将要使用的名称；转换完成后会由 `GET /api/project` 列出，并可作为 `continue_from` 使用。 |
| `POST` | `/api/kind` | `{"kind": "video" \| "image"}` 切换创作面板生成的内容。两侧各自保留自己的提示词和设置。 |
| `POST` | `/api/project/import-image` | `{"path"}` 或 `{"paths": [...]}` 将图像文件作为静态图像导入打开的项目（项目文件夹中的 `images/`；没有打开项目时会新建一个未命名项目）。PNG 文件原样保留；其他格式会转换为 PNG 并校正方向，同时保留其携带的元数据。每张图像都会获得一条记录，注明其来源文件，且不会被标记为 AI 生成。立即返回 `{"ok", "count"}`；导入完成后 `GET /api/project` 会列出这些图像（运行中为 `importing_images`，某个文件无法读取时在 `message` 中说明）。 |
| `POST` | `/api/project/show-image` | `{"image"}` 在预览中显示该图像（`GET /api/project` 中 `images` 下的文件名）。 |
| `POST` | `/api/window/show` | `{"panel"}` 在窗口中弹出一个面板——`"advanced_settings"`（配合 `"section"`：标签页，`"basic"`、`"speed"` 或 `"lora"`），或 `"model_manager"`（配合 `"section"`：`"models"`、`"images"`、`"loras"`、`"refmods"` 或 `"upscalers"`）——或 `"text_encoder_setup"`（配合 `"section"`：`GET /api/text-encoders` 中的某个轻量文本编码器），或 `"model_download"`（模型下载向导；配合 `"section"`：`GET /api/text-encoders` 中的某个轻量文本编码器时，打开时不带标准文本编码器，并选中该编码器）——或收起这些面板（`"none"`）。供需要截取窗口画面的脚本使用。 |
| `POST` | `/api/project/use-image` | `{"image", "as"}` 将该图像交给视频表单而不生成：`"as": "first_frame"` 以它为起点生成视频（如果视频提示词为空，会改用图像的提示词），`"last_frame"` 以它结尾，`"reference"` 将其添加为参考图像（当前模型没有 Ref2VA 时，回复会带有 `warning`）。创作面板会切换到视频；图像会像其他输入一样被复制到项目的 `references`，并附带其记录。若要改为图像编辑：`"edit"` 使该图像成为图像表单的唯一参考，尺寸使用图像自身的尺寸（空白的图像提示词会以 `Edit <Picture 1>. ` 开头），`"edit_reference"` 将其添加到图像表单的参考中；创作面板会切换到图像。 |
| `POST` | `/api/project/delete-image` | `{"image"}` 将该图像、其记录和 latent 移到废纸篓。 |
| `POST` | `/api/project/upscale-image` | `{"image", "method"?, "factor"?, "strength"?}` 放大：为该图像制作更大的副本，作为新的项目图像。`method` 为 `redraw`（默认：由正在使用的图像模型重新绘制；它作为图像生成运行，可通过 `GET /api/status` 的 `generating_image` 和进度预览查看），或 `standard`、`metalFX`、`realESRGANGeneral`、`realESRGANAnime`、`swiftVR`、`swiftVRFourX`、`seedVR2`（作为放大运行，可通过 `GET /api/project` 的 `upscaling_video` 和 `upscale_progress` 查看；`POST /api/upscale/cancel` 可停止它）。`factor` 为 1 到 8（默认 2；重绘最高约 800 万像素，其他方法最高为单边 4096 像素）；`strength` 是重绘的 `gentle`、`standard`（默认）或 `strong`。启动后返回 `202`；无法启动时返回 `400` 或 `409` 及原因。新图像的记录带有 `upscaledFrom`、`upscaler` 和 `upscaleFactor`（重绘还带 `upscaleStrength`）。 |
| `POST` | `/api/project/move-image` | `{"image", "project"}` 将该图像连同其记录和 latent 移动到项目文件夹 `project`（已占用的名称会得到 `-2`、`-3`……）。移动完成后返回 `{"ok", "project", "image"}`；否则返回 `400` 并说明原因，正在写入文件时 `409`。 |

`POST /api/generate` 的请求体字段，除 `prompt` 外均为可选：

| 字段 | 默认值 | 说明 |
|---|---|---|
| `prompt` | — | 必填。 |
| `size_profile` | `"square"` | 一个预设 `<shape>-<size>`，其中 shape 为 `square`、`landscape` 或 `portrait`，size 为 `small`、`medium` 或 `large`；再加 `-x2` 表示输出放大 2 倍（例如 `landscape-large-x2`：960x544 放大到 1920x1088）；也可以用 `custom-<W>x<H>` / `custom-<W>x<H>-x2` 指定最终尺寸为 W x H（32 的倍数，带 `-x2` 时为 64 的倍数，此时以一半尺寸生成）；生成尺寸最多 600,000 像素，每边 256-1344。旧名称 `smallSquare`、`square`、`landscapeNative`、`landscapeUpscaled`、`portraitNative` 和 `portraitUpscaled` 仍然可用，分别对应小/中预设（参见 [GenerationModels.swift](../native/H3MacPi/Sources/H3MacPi/GenerationModels.swift) 中的 `SizeProfile`）。 |
| `seconds` | `5` | 1–15。 |
| `steps` | `20`，或第一个启用的 Turbo LoRA 的推荐步数；使用 HyperFlow H3 Flash 模型时为 `6` | 2–40；当前模型为 HyperFlow H3 Flash（[GGUF](GGUF.md#hyperflow-h3-flash)）时为 4、6 或 8。该模型还会在以下情况返回 `400` 并说明原因：使用 LoRA、选择 `quality` 以外的速度预设、`reuse` 不为 1、`dit_layers` 不为 50、`sampler: "renoise"`，或 `audio_shift` 不为 3。 |
| `reuse` | `2` | 1–3。更快的速度模式无论此值为何都以 1 运行。 |
| `compute_mode` | 应用针对此 GPU 的默认值 | `attentionCache`、`resident` 或 `ssdStreaming`。 |
| `speed_mode` | `"quality"` | `quality`、`fast` 或 `fastest`（见[速度模式](TECHNICAL.md#speed-modes)）。 |
| `dit_layers` | `50` | 35–50。较少的块可能破坏音频。 |
| `dit_layer_order` | `"hyperflow"` | 层数低于 50 时优先省略哪些块：`hyperflow` 或 `h3tiny`（见[速度模式](TECHNICAL.md#speed-modes)）。仅 HyperFlow H3 Flash 模型支持 `hyperflow`。 |
| `fast_attention` | `false` | `true` 时启用[快速模式](TECHNICAL.md#fast-mode-experimental)（高级设置中 Attention 下的 Fast (int8)）；不可用时返回 `400`。 |
| `sol_attention` | `false` | `true` 时启用 [Sol-Attn](TECHNICAL.md#sol-attn-experimental)（Attention 下的 Sol-Attn (sparse)）；不能与 `fast_attention` 同时使用（会返回 `400`）；不可用时返回 `400`。 |
| `sol_tau` | `0.5` | Sol-Attn 的稀疏度：`0.5`（Faster）或 `1.0`（Fastest）。 |
| `text_encoder` | `"standard"` | `standard`（H3 自带）或 `GET /api/text-encoders` 中的轻量文本编码器（`qwen3vl-4b`、`qwen3vl-4b-4layer`、`qwen3vl-2b`、`qwen3.5-9b`、`qwen3.5-9b-mlx4`），前提是它已设置好并支持所需功能（`takes_images`）——否则返回 `409` 并说明原因。会随视频一起记录。 |
| `seed` | 随机 | 0–18446744073709551615，可以是数字或十进制字符串（对于 JSON 数字为 double 的客户端，字符串能保持大种子精确）。 |
| `first_frame_path` / `last_frame_path` | 无 | FL2VA 锚点；不能与 `reference_paths` 同时使用。 |
| `frame_latents` | `false` | `true` 时，对于生成时使用首帧/尾帧图像的片段，直接使用这些图像的 latent 作为条件，而不是重新编码图像——仅适用于在此生成的图像（或其在项目 `references` 中的副本），且尺寸必须正好是片段生成的画布；其他帧照常编码。这样可跳过 VAE 编码（768x768 时约 6 秒），但不会让首帧更贴近原图；实验性功能。 |
| `seconds` / `chained` / `chain_clip_seconds` | `5` / `false` / `7` | 1-15 秒可在一次生成中完成；16-90 秒（或带 `"chained": true` 的 15 秒）通过拼接生成，由 5 或 7 秒的片段合成一个拼接视频。拼接长度需要打开的项目，且 `count` 为 1。 |
| `clip_prompts` | 无 | 仅用于拼接生成：字符串数组，按顺序每个片段一项，每项追加在该片段的 `prompt` 之后（空字符串或缺少对应条目时只使用 `prompt`）。 |
| `clip_references` | 无 | 仅用于带参考图像的拼接生成：一个 true/false 数组，按顺序每个片段一项，表示该片段是否使用参考图像（缺少的条目表示使用）。 |
| `clips` | 无 | 自定义片段：对象数组，每个片段一项：`seconds`（3-15；默认 7）、`prompt`（追加在 `prompt` 之后），从第二个片段起还有 `images`（`same` / `references` / `frames`）、`reference_paths`、`first_frame_path`（片段从它开始，以硬切拼接）、`last_frame_path`、`audio`（`carry_on` / `file` / `none`）、`audio_path`、`audio_offset`。第一个片段使用请求自身的图像和口型同步。需要打开的项目。 |
| `continue_from` | 无 | 打开项目中的某个视频（`GET /api/project` 中的文件名），用于续接：承接其最后 22 帧及声音。需要相同尺寸；不能与首帧/尾帧同时使用（参考可以）。放大副本会按原始视频的尺寸续接，随后新片段也会以同样方式放大为续接它的副本（该过程运行时，`GET /api/status` 中会出现 `upscaling_video`）；不能与拼接长度同时使用。 |
| `forced_audio_path` / `forced_audio_offset` | 无 / `0` | 口型同步：从 `forced_audio_offset` 秒开始，将该文件的音频（音频文件或视频的音轨）作为音轨保留，画面按此生成以匹配，输出本身携带这段音频。适用于所有创作方式。 |
| `reference_paths` | `[]` | 有序的 Ref2VA 参考；每个路径会自动识别图像/视频/音频，`.safetensors` 路径为 RefMod（保存的参考 latent，见 `GET /api/refmods`）。条目也可以是对象 `{"path", "strength"?, "member"?}`，用于 RefMod：`strength` 大于 0 且至多 1（默认 1），`member` 是 bundle 中从 0 开始的成员（必须指定 bundle；单 latent 文件默认为 `-1`）。如果包含任何音频路径，则至少需要一个图像、视频或 RefMod。 |
| `loras` | `[]` | 此任务的 LoRA 栈：`GET /api/loras` 中的名称，或 `{"name": ..., "strength": 0.8}` 对象（`strength` 会乘以适配器训练时的缩放系数；省略则保留条目保存的强度）。对象还可以设置 `"sampler"`（`"auto"`、`"euler"`、`"renoise"`）和 `"audio_shift"`（0 = auto）；与 `strength` 一样，这些值会保存到条目。省略 `loras` 表示不使用 LoRA，即使窗口中已开启一些。栈中有 pi-H3 适配器时（Lakonik/pi-H3：`pi_h3_*_dwd_adapter_int8_convrot.safetensors`，或 `pi_h3_*_adapter/diffusion_pytorch_model.safetensors`，按其文件夹名称列出），`steps` 必须是适配器自己的步数，2 或 4（其条目中的推荐步数，由文件名给出）——其他值会在生成开始前返回 `409` 并说明原因——并且不使用 `speed_mode` 和 `reuse`：每一步都完整计算，视频记录中为 `quality` 和 reuse 1。 |
| `sampler` / `audio_shift` | 来自 LoRA | 仅为此任务覆盖[步数规则和音频偏移](TECHNICAL.md#step-rule-and-audio-shift)（`"auto"`、`"euler"`、`"renoise"`；0 = auto），例如用于 A/B 测试。 |
| `lora_name` / `lora_scale` | 无 | `loras` 的旧版单 LoRA 形式；给出 `loras` 时忽略。 |
| `count` | `1` | 连续生成 1–20 个不同种子的视频；大于 1 需要打开的项目。 |
| `from_form` | `false` | `true` 表示按表单当前状态生成（例如在 `/api/project/restore` 之后）；只能同时提供 `count`（和 `kind`）。 |
| `kind` | `"video"` | 要生成的内容。`"image"` 使用当前图像模型生成静态图像，并接受自己更小的请求体：`prompt`（必填）、`image_size`（`<width>x<height>`，每边为 256 到 4096 之间 32 的倍数——与应用中“自定义…”的尺寸相同——或预设名称，如 `square-standard`、`landscape-large`、`portrait-standard` 或 `square-xl`；默认使用表单的）、`seed` 和 `count`（1–20；第一张图像使用 `seed`，其余自行抽取）。`references` 使其成为编辑：最多 16 张图片的数组——可以是完整路径的图像文件，也可以是打开项目中的图像（用 `GET /api/project` 列出的文件名）——提示词按该顺序称它们为 `<Picture 1>`、`<Picture 2>`、……（例如 `Edit <Picture 1>. Replace the cup with the bird from <Picture 2>. Keep everything else.`）；外部文件会先复制到项目的 `references`。一张图片的长边最多是其短边的 12.25 倍，文本编码器总共接受 16384 个 token——一张正方形图片约 1024 个，因此大约能放十五张；放不下的编辑（受上述 token 限制，或受此 Mac 的内存限制）会在启动时被拒绝并说明原因。没有 `references` 时，图像仅根据提示词生成，无论表单中有什么。`reference_short_edge`（512–2048；默认 1024）是图像模型编码参考图时使用的短边尺寸——较小的图片会放大到 1024，2048 可保留大图片的细节，但耗时数倍。`reference_latents`（`true`/`false`；默认 `true`）让在此生成的参考图使用其 latent——按自身尺寸使用，前提是文件自那以后未变——而不是重新编码图片；`false` 会编码每个参考。`text_encoder`（默认 `standard`，即从视频模型共享的 Qwen3-VL-32B）为 MiniMax H3 Image 选择 `GET /api/text-encoders` 中的轻量文本编码器（不适用于 P-H3-Image）；带 `references` 时只能使用 `qwen3.5-9b` 和 `qwen3.5-9b-mlx4`，它们能读取图片。它会作为表单设置保留（`GET /api/status`、`form.image.text_encoder`），并保存在每张图像的记录中。图像会进入打开的项目（没有打开项目时会新建一个未命名项目），每张都有记录和 latent，并由 `GET /api/project` 列出；没有注册图像模型时返回 `409` 并说明原因。不带 `kind` 的请求生成视频，并将创作面板切换到视频。 |

超出范围的值或类型错误的值（例如需要整数时传入 `true`、`"5"` 或 `2.5`）会返回 `400` 并说明允许范围；不会静默钳制或取整。

```sh
TOKEN_FILE="$HOME/Library/Application Support/H3MacPi/api-token"

printf 'Authorization: Bearer %s\n' "$(cat "$TOKEN_FILE")" |
  curl -X POST http://127.0.0.1:8420/api/generate -H @- -H "Content-Type: application/json" -d '{
  "prompt": "A red fox walks through fresh snow in a pine forest.",
  "size_profile": "square", "seconds": 5, "steps": 20
}'

printf 'Authorization: Bearer %s\n' "$(cat "$TOKEN_FILE")" | curl -H @- http://127.0.0.1:8420/api/status
printf 'Authorization: Bearer %s\n' "$(cat "$TOKEN_FILE")" | curl -H @- http://127.0.0.1:8420/api/result/video -o fox.mp4
```

这样标准输入就会携带该头，因此保存在文件中的请求体可以用 `-d @file` 发送：

```sh
TOKEN_FILE="$HOME/Library/Application Support/H3MacPi/api-token"
printf 'Authorization: Bearer %s\n' "$(cat "$TOKEN_FILE")" |
  curl -X POST http://127.0.0.1:8420/api/generate -H @- -H "Content-Type: application/json" -d @request.json
```

### 从其他设备访问

除非开启 **常规设置 > 允许同一网络中的其他设备使用 API**，否则 API 只监听 `127.0.0.1`。开启后，它也会在 Mac 的网络地址上响应——设置中会列出这些地址，例如 `http://192.168.1.5:8420` 和 `http://<name>.local:8420`——因此同一网络上的其他 Mac 或手机可以用相同的 token 访问。开启期间，token 会跨启动保留（其他设备无法读取 token 文件）；关闭时会更换 token，之前交给其他设备的 token 随即失效。macOS 可能会询问一次是否允许 H3MacPi 接受传入连接。

流量是未加密的明文 HTTP：同一网络上的任何设备都能在传输过程中读取 token、提示词和视频。请仅在可信的网络上使用，例如家庭网络；在其他环境中，应通过 SSH 隧道访问 Mac（`ssh -L 8420:127.0.0.1:8420 <user>@<mac>.local`，并开启远程登录），这样 API 仍只监听 `127.0.0.1`。请求中的路径指的是运行 H3MacPi 的那台 Mac 上的路径。单个连接发送请求最长可能耗时 30 秒，请求体最大 1 MB，服务器最多同时处理 32 个连接。

## 共享 GPU（H3 Prompt Studio 的本地 LLM）

H3MacPi 与 H3 Prompt Studio 的本地 LLM（`h3_llm_worker`）通过 `~/Library/Application Support/H3MacPi/gpu.lock` 上的 `flock(2)` 共享 GPU。worker 在加载权重前以独占方式获取该锁，并一直持有到退出；H3MacPi 在生成、拼接片段、放大或制作 RefMod 时以共享方式持有该锁（其窗口之间不会互相阻塞）。worker 持有锁时，H3MacPi 不会启动生成、放大或 RefMod，并会说明原因（通过 API 返回 `409`，`POST /api/validate` 返回 `problems`）；H3MacPi 持有锁时，worker 不会加载，并以 `gpu_busy` 退出。如果任一进程死亡，内核会释放锁。文件内容（worker 的 `pid` 等）只说明谁持有它。
