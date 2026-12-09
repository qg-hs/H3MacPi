# H3MacPi 開發指南

[English](BUILD.md) | [簡體中文](BUILD.zh-Hans.md) | [繁體中文](BUILD.zh-HK.md)

本指南面向需要構建、測試、簽名或分發 H3MacPi 的開發者。如果你只是想使用 H3MacPi，請直接安裝已簽名的[發行版 .dmg](https://github.com/qg-hs/H3MacPi/releases/latest)。從原始碼構建需要 Xcode Command Line Tools。

## 快速開始

```sh
make -j8 libh3.a
cd native/H3MacPi
./package_app.sh
open .build/H3MacPi.app
```

首次啟動時，如果還沒有註冊任何模型，應用會提示直接從 Hugging Face 下載
MiniMax-H3（參見[功能特性](TECHNICAL.md#features)）——你也可以用模型管理器將其指向已有的檢查點。

如果有受支援的 GPU，可以在計算模式選擇器中選擇構建 int8
注意力快取（快速路徑）；也可以選擇節省記憶體的 SSD 流式模式，
跳過該步驟，直接流式載入原始 BF16 權重。

## 倉庫結構

```
include/                        公開的 C API：h3.h（h3_load_dir、h3_generate、h3_build_attention_cache……）、
                                h3_vsr.h、h3_seedvr2.h、h3_latent_upscale.h、h3_lora_extract.h、h3_refmod.h
src/core/                       h3.c（h3_generate），以及同目錄下的 h3_params.c、h3_references.c、h3_conditioning.c
                                和 h3_plan_generation.c；主機端數學運算、記憶體管理與規劃；h3_options.c，
                                記錄所有 H3_ 環境開關的對照表（`build/bin/h3_options` 會列印該表）
src/io/                         權重（safetensors、GGUF、量化格式）、分詞器、影片/音訊檔案
src/model/                      DiT（h3_dit.c 及 h3_dit_setup.c、h3_dit_weights.c、h3_dit_block.c）及其排程、
                                LoRA、HyperFlow、文字/視覺編碼器、VAE、RefMod；h3_model_family.c，
                                模型族、取樣器與計算模式的對照表
src/gpu/                        Metal 層（h3_gpu.m 及 h3_gpu_blocks.m、h3_gpu_linear.m、h3_gpu_attention.m、
                                h3_gpu_conv.m）以及引擎的 Metal 計算核心（h3_shaders_core.metal、
                                h3_shaders_tensorops.metal、h3_shaders_blocks.metal）
src/upscale/                    放大模組，構建為 libh3upscale.a：SwiftVR（h3_vsr*）、SeedVR2（h3_seedvr2*）、
                                潛空間放大器、它們對應的 GPU 程式碼（h3_gpu_vsr.m、h3_gpu_sv2.m）及核心
tools/                          命令列工具（h3_build_attention_cache.c -> build_attention_cache、
                                h3_build_adaln_curve.c -> build_adaln_curve……）以及夾具指令碼
build/                          `make` 生成的所有產物：build/libh3.a、build/libh3upscale.a、build/h3_shaders.metal
                                （拼接後的核心原始碼）、build/obj/、build/bin/（不在 git 中）
tests/                          C 測試套件（make test / make parity）
native/H3MacPi/                 原生 macOS 應用（SwiftPM）
  Sources/CH3                   向 Swift 暴露 libh3.a C API 的 C 適配層
  Sources/H3Engine              對 C API 的 Swift 非同步封裝（用 AsyncThrowingStream 實現進度上報與取消）
  Sources/H3Upscale             放大模組的 Swift 封裝（SwiftVR、SeedVR2、潛空間放大器）
  Sources/H3MacPi                SwiftUI 應用本體（H3MacPi.app），包括 ModelLibrary/ModelManagerView
                                （已註冊的模型/LoRA）、ModelDownloader（Hugging Face 下載）以及
                                HTTPServer/GenerationViewModel+API（內嵌的自動化 API）；
                                Upscale/ 存放放大相關功能：Upscale/Methods 中每個方法對應一個型別，
                                並在 UpscalerRegistry（UpscalerMethod.swift）中列出
  Sources/H3MacPiSpike               供 H3Engine 使用的最小程序內 spike/參考客戶端，並非隨應用分發的程式
  package_app.sh                構建並打包 H3MacPi.app；同時負責簽名/公證，詳見下文
  make_dmg.sh                   將已構建的 H3MacPi.app 打包為可分發的 .dmg
```

## 從原始碼構建

從原始碼構建需要 Xcode Command Line Tools（`clang`、`swift`、
`ar`）；預構建的 `.dmg` 則不需要。

### 庫

```sh
make -j8 libh3.a     # 構建 C/Objective-C 引擎
make test             # 確定性的主機端測試套件（若已安裝夾具，還包括 Metal/MLX 一致性檢查）
make parity            # 僅執行 Metal/MLX 數值檢查
```

`make build_attention_cache` 構建上文提到的獨立快取準備工具，
`make build_adaln_curve` 構建曲線形式的 AdaLN 工具；
兩者都不屬於預設的 `make` 目標。

`make` 構建的所有內容都會落在 `build/` 中：生成引擎位於
`build/libh3.a`，放大模組位於 `build/libh3upscale.a`（它依賴引擎，
而非反過來；`make libh3.a` 會同時構建兩者以及拼接後的著色器原始碼），
工具和測試位於 `build/bin/`（請從倉庫根目錄執行，例如
`build/bin/h3_gguf_tool`）。

### 原生應用

```sh
cd native/H3MacPi
./package_app.sh
```

該指令碼不會重新構建 `libh3.a`——請先在倉庫根目錄執行 `make libh3.a`，
修改引擎程式碼後也要再執行一次。隨後 `package_app.sh` 會執行
`swift build -c release` 並組裝 `H3MacPi.app`。它會將產物構建到倉庫之外的
臨時目錄（`${TMPDIR}H3MacPi-build-scratch`），而不是 SwiftPM 預設的
樹內 `.build`，因為如果倉庫位於同步資料夾（Google Drive、iCloud Drive、Dropbox……）
中，同步守護程序可能會鎖住 SwiftPM 的 `build.db`，導致構建間歇性失敗，
並報出誤報的 "disk I/O error"——如果遇到這種情況，請先確認你的檢出是否位於
同步目錄中，再斷定是構建不穩定。

快速模式需要 ccv：按照 [tools/ccv_eval/README.md](../tools/ccv_eval/README.md)
的說明構建一個打過補丁、啟用 MPS 的 ccv 檢出，然後將該路徑傳給
兩個步驟（發行版 `.dmg` 就是這樣構建的）：

```sh
make -j8 libh3.a CCV_DIR=/path/to/ccv
cd native/H3MacPi
CCV_DIR=/path/to/ccv ./package_app.sh
```

不設定 `CCV_DIR` 時，應用會按原方式構建，不啟用快速模式。

介面支援英文、簡體中文和香港繁體中文。預設語言是簡體中文，與系統語言無關；可在“通用設定 > 生成 > 語言”中切換，重啟應用後生效。
Swift 原始碼中的英文字串就是鍵；表檔案位於
`native/H3MacPi/Packaging/{en,zh-Hans,zh-HK}.lproj/Localizable.strings`，由
`package_app.sh` 複製進應用。字串只有作為 SwiftUI 字面量
（`Text("…")`、`Button("…")` 等）或 `String(localized: "…")` 使用時，才會以翻譯後的形式
顯示在介面中。`./check_localizations.sh`（位於 `native/H3MacPi`）會用
編譯器提取這些鍵，並列出任一表中缺失的項。想在不改設定的情況下試用另一種
語言：`open .build/H3MacPi.app --args -AppleLanguages '(zh-Hans)'`。

#### 程式碼簽名與公證

簽名和公證透過兩個環境變數按需啟用，因此兩者都未設定時，
直接執行 `./package_app.sh` 會生成未簽名的開發構建：

```sh
H3C_SIGN_IDENTITY="Developer ID Application: NAME (TEAMID)" \
H3C_NOTARY_PROFILE="some-keychain-profile" \
./package_app.sh
```

- `H3C_SIGN_IDENTITY` —— 來自
  `security find-identity -v -p codesigning` 的 `Developer ID Application` 簽名身份。需要加入
  Apple Developer Program 並建立該證書（Xcode → Settings →
  Accounts → Manage Certificates → `+` → Developer ID Application —— 此操作
  不需要 Xcode 項目，只需用到賬戶管理器）。僅簽名
  （不設定 `H3C_NOTARY_PROFILE`）就足以在啟用
  Hardened Runtime 的情況下於本地執行應用。
- `H3C_NOTARY_PROFILE` —— 透過
  `xcrun notarytool store-credentials <profile> --apple-id ... --team-id ...`
  一次性儲存的配置名（需要[應用專用密碼](https://appleid.apple.com)，而不是你的
  常規 Apple ID 密碼）。設定兩個變數後，指令碼還會
  壓縮、提交公證稽核、等待並裝訂公證票據，因此
  生成的 `.app` 可在任何 Mac 上透過 Gatekeeper（`spctl -a -vvv -t exec`）。

這裡無需擔心巢狀框架或內嵌 dylib ——
`H3MacPi` 只連結 Apple 系統框架和
靜態連結的 `libh3.a`（設定 `CCV_DIR` 時還會連結 `libccv.a`），因此對
bundle 執行一次 `codesign --deep` 即可。

#### 以 .dmg 分發

```sh
./make_dmg.sh
```

將已構建的 `H3MacPi.app` 打包為帶拖放到 Applications 快捷方式的壓縮 `.dmg`，
僅使用 `hdiutil`（不依賴第三方
dmg 構建工具）。請先執行 `package_app.sh`。如果設定了 `H3C_SIGN_IDENTITY` 和
`H3C_NOTARY_PROFILE`，`make_dmg.sh` 還會對 `.dmg` 檔案本身進行簽名、公證和
裝訂 —— 這一步是可選的，因為 Gatekeeper 在啟動時真正檢查的
是 `.app` 自身的簽名/裝訂，但這樣做能讓 `.dmg`
本身也透過 Gatekeeper 檢查，從而獲得完全乾淨的下載體驗。

## 測試

```sh
make test
make parity
```

`make test` 會執行確定性的主機端測試套件；如果（被 git 忽略的）MLX 夾具已安裝於 `misc/fixtures/` 下，
還會在執行時編譯 Metal 原始碼，並用具名 MLX 輸出校驗一個玩具 H3 塊 ——
這是有意安排在執行時進行的，與 Iris 保持一致，因此不需要 Xcode 離線 Metal
工具鏈。`make parity` 僅執行這些 Metal/MLX 檢查。SwiftVR
一致性測試（`h3_real_vsr_test`）同樣只在已下載的
SwiftVR 權重和 `tools/dump_swiftvr_fixture.py` 的夾具
都存在時執行，否則列印 `skip:`。

相同種子可復現性：`make test` 包含 `h3_determinism_tests`
（執行緒組歸約核心的重複執行結果必須逐位一致）。
安裝發行版權重後，`make h3_repro_check CCV_DIR=...` 和
`./h3_repro_check` 會生成一段短影片 Ref2VA 片段三次（約 4 分鐘），
除非交給編碼器的 RGB 幀和解碼音訊完全一致，否則就會失敗。`--run` 可以按每次執行覆蓋請求，
而請求相同（忽略 `cache`）的執行會相互比較 —— 例如 `--run cache=0 --run
cache=conditioning --run cache=conditioning` 會相互校驗快取關閉、快取未命中和
快取命中三種情況。
