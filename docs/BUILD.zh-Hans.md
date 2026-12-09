# H3MacPi 开发指南

[English](BUILD.md) | [简体中文](BUILD.zh-Hans.md) | [繁體中文](BUILD.zh-HK.md)

本指南面向需要构建、测试、签名或分发 H3MacPi 的开发者。如果你只是想使用 H3MacPi，请直接安装已签名的[发行版 .dmg](https://github.com/qg-hs/H3MacPi/releases/latest)。从源码构建需要 Xcode Command Line Tools。

## 快速开始

```sh
make -j8 libh3.a
cd native/H3MacPi
./package_app.sh
open .build/H3MacPi.app
```

首次启动时，如果还没有注册任何模型，应用会提示直接从 Hugging Face 下载
MiniMax-H3（参见[功能特性](TECHNICAL.md#features)）——你也可以用模型管理器将其指向已有的检查点。

如果有受支持的 GPU，可以在计算模式选择器中选择构建 int8
注意力缓存（快速路径）；也可以选择节省内存的 SSD 流式模式，
跳过该步骤，直接流式加载原始 BF16 权重。

## 仓库结构

```
include/                        公开的 C API：h3.h（h3_load_dir、h3_generate、h3_build_attention_cache……）、
                                h3_vsr.h、h3_seedvr2.h、h3_latent_upscale.h、h3_lora_extract.h、h3_refmod.h
src/core/                       h3.c（h3_generate），以及同目录下的 h3_params.c、h3_references.c、h3_conditioning.c
                                和 h3_plan_generation.c；主机端数学运算、内存管理与规划；h3_options.c，
                                记录所有 H3_ 环境开关的对照表（`build/bin/h3_options` 会打印该表）
src/io/                         权重（safetensors、GGUF、量化格式）、分词器、视频/音频文件
src/model/                      DiT（h3_dit.c 及 h3_dit_setup.c、h3_dit_weights.c、h3_dit_block.c）及其调度、
                                LoRA、HyperFlow、文本/视觉编码器、VAE、RefMod；h3_model_family.c，
                                模型族、采样器与计算模式的对照表
src/gpu/                        Metal 层（h3_gpu.m 及 h3_gpu_blocks.m、h3_gpu_linear.m、h3_gpu_attention.m、
                                h3_gpu_conv.m）以及引擎的 Metal 计算内核（h3_shaders_core.metal、
                                h3_shaders_tensorops.metal、h3_shaders_blocks.metal）
src/upscale/                    放大模块，构建为 libh3upscale.a：SwiftVR（h3_vsr*）、SeedVR2（h3_seedvr2*）、
                                潜空间放大器、它们对应的 GPU 代码（h3_gpu_vsr.m、h3_gpu_sv2.m）及内核
tools/                          命令行工具（h3_build_attention_cache.c -> build_attention_cache、
                                h3_build_adaln_curve.c -> build_adaln_curve……）以及夹具脚本
build/                          `make` 生成的所有产物：build/libh3.a、build/libh3upscale.a、build/h3_shaders.metal
                                （拼接后的内核源码）、build/obj/、build/bin/（不在 git 中）
tests/                          C 测试套件（make test / make parity）
native/H3MacPi/                 原生 macOS 应用（SwiftPM）
  Sources/CH3                   向 Swift 暴露 libh3.a C API 的 C 适配层
  Sources/H3Engine              对 C API 的 Swift 异步封装（用 AsyncThrowingStream 实现进度上报与取消）
  Sources/H3Upscale             放大模块的 Swift 封装（SwiftVR、SeedVR2、潜空间放大器）
  Sources/H3MacPi                SwiftUI 应用本体（H3MacPi.app），包括 ModelLibrary/ModelManagerView
                                （已注册的模型/LoRA）、ModelDownloader（Hugging Face 下载）以及
                                HTTPServer/GenerationViewModel+API（内嵌的自动化 API）；
                                Upscale/ 存放放大相关功能：Upscale/Methods 中每个方法对应一个类型，
                                并在 UpscalerRegistry（UpscalerMethod.swift）中列出
  Sources/H3MacPiSpike               供 H3Engine 使用的最小进程内 spike/参考客户端，并非随应用分发的程序
  package_app.sh                构建并打包 H3MacPi.app；同时负责签名/公证，详见下文
  make_dmg.sh                   将已构建的 H3MacPi.app 打包为可分发的 .dmg
```

## 从源码构建

从源码构建需要 Xcode Command Line Tools（`clang`、`swift`、
`ar`）；预构建的 `.dmg` 则不需要。

### 库

```sh
make -j8 libh3.a     # 构建 C/Objective-C 引擎
make test             # 确定性的主机端测试套件（若已安装夹具，还包括 Metal/MLX 一致性检查）
make parity            # 仅运行 Metal/MLX 数值检查
```

`make build_attention_cache` 构建上文提到的独立缓存准备工具，
`make build_adaln_curve` 构建曲线形式的 AdaLN 工具；
两者都不属于默认的 `make` 目标。

`make` 构建的所有内容都会落在 `build/` 中：生成引擎位于
`build/libh3.a`，放大模块位于 `build/libh3upscale.a`（它依赖引擎，
而非反过来；`make libh3.a` 会同时构建两者以及拼接后的着色器源码），
工具和测试位于 `build/bin/`（请从仓库根目录运行，例如
`build/bin/h3_gguf_tool`）。

### 原生应用

```sh
cd native/H3MacPi
./package_app.sh
```

该脚本不会重新构建 `libh3.a`——请先在仓库根目录运行 `make libh3.a`，
修改引擎代码后也要再运行一次。随后 `package_app.sh` 会执行
`swift build -c release` 并组装 `H3MacPi.app`。它会将产物构建到仓库之外的
临时目录（`${TMPDIR}H3MacPi-build-scratch`），而不是 SwiftPM 默认的
树内 `.build`，因为如果仓库位于同步文件夹（Google Drive、iCloud Drive、Dropbox……）
中，同步守护进程可能会锁住 SwiftPM 的 `build.db`，导致构建间歇性失败，
并报出误报的 "disk I/O error"——如果遇到这种情况，请先确认你的检出是否位于
同步目录中，再断定是构建不稳定。

快速模式需要 ccv：按照 [tools/ccv_eval/README.md](../tools/ccv_eval/README.md)
的说明构建一个打过补丁、启用 MPS 的 ccv 检出，然后将该路径传给
两个步骤（发行版 `.dmg` 就是这样构建的）：

```sh
make -j8 libh3.a CCV_DIR=/path/to/ccv
cd native/H3MacPi
CCV_DIR=/path/to/ccv ./package_app.sh
```

不设置 `CCV_DIR` 时，应用会按原方式构建，不启用快速模式。

界面支持英文、简体中文和香港繁体中文。默认语言是简体中文，与系统语言无关；可在“通用设置 > 生成 > 语言”中切换，重启应用后生效。
Swift 源码中的英文字符串就是键；表文件位于
`native/H3MacPi/Packaging/{en,zh-Hans,zh-HK}.lproj/Localizable.strings`，由
`package_app.sh` 复制进应用。字符串只有作为 SwiftUI 字面量
（`Text("…")`、`Button("…")` 等）或 `String(localized: "…")` 使用时，才会以翻译后的形式
显示在界面中。`./check_localizations.sh`（位于 `native/H3MacPi`）会用
编译器提取这些键，并列出任一表中缺失的项。想在不改设置的情况下试用另一种
语言：`open .build/H3MacPi.app --args -AppleLanguages '(zh-Hans)'`。

#### 代码签名与公证

签名和公证通过两个环境变量按需启用，因此两者都未设置时，
直接运行 `./package_app.sh` 会生成未签名的开发构建：

```sh
H3C_SIGN_IDENTITY="Developer ID Application: NAME (TEAMID)" \
H3C_NOTARY_PROFILE="some-keychain-profile" \
./package_app.sh
```

- `H3C_SIGN_IDENTITY` —— 来自
  `security find-identity -v -p codesigning` 的 `Developer ID Application` 签名身份。需要加入
  Apple Developer Program 并创建该证书（Xcode → Settings →
  Accounts → Manage Certificates → `+` → Developer ID Application —— 此操作
  不需要 Xcode 项目，只需用到账户管理器）。仅签名
  （不设置 `H3C_NOTARY_PROFILE`）就足以在启用
  Hardened Runtime 的情况下于本地运行应用。
- `H3C_NOTARY_PROFILE` —— 通过
  `xcrun notarytool store-credentials <profile> --apple-id ... --team-id ...`
  一次性保存的配置名（需要[应用专用密码](https://appleid.apple.com)，而不是你的
  常规 Apple ID 密码）。设置两个变量后，脚本还会
  压缩、提交公证审核、等待并装订公证票据，因此
  生成的 `.app` 可在任何 Mac 上通过 Gatekeeper（`spctl -a -vvv -t exec`）。

这里无需担心嵌套框架或内嵌 dylib ——
`H3MacPi` 只链接 Apple 系统框架和
静态链接的 `libh3.a`（设置 `CCV_DIR` 时还会链接 `libccv.a`），因此对
bundle 执行一次 `codesign --deep` 即可。

#### 以 .dmg 分发

```sh
./make_dmg.sh
```

将已构建的 `H3MacPi.app` 打包为带拖放到 Applications 快捷方式的压缩 `.dmg`，
仅使用 `hdiutil`（不依赖第三方
dmg 构建工具）。请先运行 `package_app.sh`。如果设置了 `H3C_SIGN_IDENTITY` 和
`H3C_NOTARY_PROFILE`，`make_dmg.sh` 还会对 `.dmg` 文件本身进行签名、公证和
装订 —— 这一步是可选的，因为 Gatekeeper 在启动时真正检查的
是 `.app` 自身的签名/装订，但这样做能让 `.dmg`
本身也通过 Gatekeeper 检查，从而获得完全干净的下载体验。

## 测试

```sh
make test
make parity
```

`make test` 会运行确定性的主机端测试套件；如果（被 git 忽略的）MLX 夹具已安装于 `misc/fixtures/` 下，
还会在运行时编译 Metal 源码，并用具名 MLX 输出校验一个玩具 H3 块 ——
这是有意安排在运行时进行的，与 Iris 保持一致，因此不需要 Xcode 离线 Metal
工具链。`make parity` 仅运行这些 Metal/MLX 检查。SwiftVR
一致性测试（`h3_real_vsr_test`）同样只在已下载的
SwiftVR 权重和 `tools/dump_swiftvr_fixture.py` 的夹具
都存在时运行，否则打印 `skip:`。

相同种子可复现性：`make test` 包含 `h3_determinism_tests`
（线程组归约内核的重复运行结果必须逐位一致）。
安装发行版权重后，`make h3_repro_check CCV_DIR=...` 和
`./h3_repro_check` 会生成一段短视频 Ref2VA 片段三次（约 4 分钟），
除非交给编码器的 RGB 帧和解码音频完全一致，否则就会失败。`--run` 可以按每次运行覆盖请求，
而请求相同（忽略 `cache`）的运行会相互比较 —— 例如 `--run cache=0 --run
cache=conditioning --run cache=conditioning` 会相互校验缓存关闭、缓存未命中和
缓存命中三种情况。
