# t74 工程落地补充说明（供 t75–t80 执行时严格对齐）

> 本文件为 t74 新增补充说明，**不改动 t73 已验收并登记 SHA-256 的 `IOS_PORT_SPEC.md`**。凡涉及「工程目录命名、Bundle 资源物理路径、加密资产运行时策略、Filament 链接方式」的事项，以本文与 `project.yml` 实际落地值为准；协议/接口签名细节仍以 `IOS_PORT_SPEC.md` 为准。

## 1. Target 与目录命名（与 `plan.json` t74.detail 一致）

- 主 App Target：**`RStarCarControl`**（`type: application`，iOS 15.0+，Bundle ID `com.rstar.carcontrol`，Display Name `R星车控`，Version `1.0` Build `1`）。
  - 源码目录：`RStarCarControl/Sources/`（**`project.yml` 只抓此目录作为源码输入**；后续 t75–t79 新增的 `.swift` / `.mm` / `.m` / `.cpp` 必须放在 `RStarCarControl/Sources/` 或其子目录下，放在 `RStarCarControl/` 根目录不会参与编译）。`HEADER_SEARCH_PATHS` 已包含 `$(SRCROOT)/RStarCarControl/Sources` 与 `$(SRCROOT)/RStarCarControl/Bridge`。
  - 若新增 Objective-C++ `.mm` 桥文件，可放 `RStarCarControl/Bridge/` 或 `RStarCarControl/Sources/Bridge/`，`HEADER_SEARCH_PATHS` 已包含 `$(SRCROOT)/RStarCarControl/Sources` 与 `$(SRCROOT)/RStarCarControl/Bridge`，无需再改搜索路径。
  - 需要桥接 Objective-C 与 Swift 时新建 `RStarCarControl/RStarCarControl-Bridging-Header.h` 并在 `project.yml` 主 App `settings.base` 加 `SWIFT_OBJC_BRIDGING_HEADER: RStarCarControl/RStarCarControl-Bridging-Header.h`（t74 阶段暂不声明不存在的 bridging header，避免 CI 编译报错）。
- Widget 扩展 Target：**`RStarWidgetsExtension`**（`type: app-extension`，deploymentTarget `16.0`，Bundle ID `com.rstar.carcontrol.widgets`，`com.apple.security.application-groups` = `group.com.rstar.carcontrol`）。iOS 17+ AppIntents 交互代码必须包在 `if #available(iOS 17.0, *)` 中。
- 单元测试 Target：**`RStarTests`**（`type: bundle.unit-test`，deploymentTarget `15.0`），共享 scheme **`RStarCarControl`** 的 `TestAction` 已挂载 `RStarTests`。
- Info.plist / Entitlements 路径：
  - 主 App：`RStarCarControl/Info.plist`、`RStarCarControl/RStarCarControl.entitlements`
  - 扩展：`RStarWidgetsExtension/Info.plist`、`RStarWidgetsExtension/RStarWidgetsExtension.entitlements`

## 2. Bundle 资源物理路径（极其重要：folder reference）

`project.yml` 通过 `type: folder` 引入 `RStarCarControl/Resources`（保留 `fab/dark/`、`scene_thumb_*` 等所有相对子目录）：

- 打包进主 App `.app` 后，资源根目录是 **`<App>.app/Resources/`**（不是 `.app/` 根！）。
- 因此 `WKURLSchemeHandler` 处理 `rstar://appassets.rstar.local/<rel>` 时：
  - 默认磁盘查找路径为 `Bundle.main.resourceURL.appendingPathComponent("Resources/" + rel)`；
  - `t74` 骨架 `RStarAssetSchemeHandler` 已按此实现并拒绝 `..` 越界与 `enc/`、`enc3d/` 直访；`t75` 扩展完整版时需保留 `Resources/` 前缀与相同的安全策略。
- 原生 3D 读取车模 `car_native.glb` 时路径为 `Bundle.main.resourceURL?.appendingPathComponent("Resources/car_native.glb")`（默认 `both` 模式明文存在）；若读取密文则为 `Resources/enc3d/<name>.enc`（D3 密钥 AES-GCM 解密）。
- 小组件扩展 `Resources` 目录通过 `type: folder` 引入，扩展内 widget 图位于 `Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "Resources")`（t74 的 `RStarWidgets.swift` 中的 `widgetImage` 已演示正确读取方式）。主 App `Resources/widget/` 下也有一份同名图片。

## 3. 明文与 `.enc` 的真实来源关系（已用 `build_all.py` 源码核实）

- `D:\RSTAR\apk_full\assets\` 是 **68 个完整明文文件**（`index.html` 372,446 B、`app.js` 429,263 B、`home-dock2.js` 32,978 B、`ui.css` 460,800 B、`car_native.glb` 3,930,588 B 等），这是 `build_all.py --protect` 加密打包前的**真源明文**（`build_all.py` 第 65 行注释：「构建期临时目录混淆+加密前端（不动 apk_full\assets 明文源码）」）。
- 基线 APK `dist/rstar_v1.0.apk` 内的 114B `index.html` 假壳和 `assets/enc/*.enc`、`assets/enc3d/*.enc` 是打包瞬间在 zip 层替换/注入的，**不是 `apk_full/assets` 里的文件**。
- 因此 iOS `sync_assets.py` 直接从 `apk_full/assets` 只读同步全部 68 个明文，并**额外纯 Python 生成 FG/D3 `.enc` 副本**（与 `sg_crypto.mjs`/`c3d_crypto.mjs` 同密钥同格式，无需 Node 混淆器，生成后自解密回验）：
  - 前端 3 个密文位于 `Resources/enc/{index.html,app.js,home-dock2.js}.enc`（`index.html` 加密前与 `obfuscate_assets.py` 一致去 HTML 注释并校验 `!important` 数不变；JS 直接加密源文件不跑 terser 混淆，解密后同样是合法 JS）。
  - 3D 30 个密文位于 `Resources/enc3d/<name>.enc`。
  - 默认运行时优先读明文即可；如后续决定纯密文发布，跑 `python3 scripts/sync_assets.py --mode enc` 即可，届时 `AssetSchemeHandler` 与 3D 加载需增加 `CryptoKit` AES-GCM 解密分支（格式 `12B IV || ct || 16B tag`、AAD 空、FG/D3 hex 见 `IOS_PORT_SPEC.md` 1.2）。

## 4. Filament iOS 静态库与链接事实（以官方 v1.74.0 podspec 核实）

- 官方 `filament-v1.74.0-ios.tgz` 内二进制是 **`lib/*.xcframework`**（非裸 `.a`），天然包含 device 与 Simulator 所需 slice；头文件根为 `include/`（例如 `#include <filament/Engine.h>`、`#include <gltfio/FilamentAsset.h>`）。
- `libgltfio` 在 1.74 官方包中的实际模块名是 **`libgltfio_core.xcframework`**（另配 `libdracodec`、`libuberarchive`、`libstb`），不是 `libgltfio.xcframework`。
- `project.yml` 挂载了 **24 个 `.xcframework`**（`embed: false, link: true`，即纯静态链接不嵌入 Frameworks 目录）+ 9 个系统 framework（`Metal`, `MetalKit`, `QuartzCore`, `UIKit`, `Foundation`, `CoreGraphics`, `ImageIO`, `CoreVideo`, `Accelerate`）+ `OTHER_LDFLAGS: -lc++`，C++ 标准为 `gnu++17`。
  - 该 24 库闭包与拓扑链接顺序**已在本地对官方 tgz 内全部 32 个静态库（`.a`）解析 Mach-O `LC_SYMTAB` 符号表实证得出**（32 个 xcframework 均实测同时包含 `device:arm64` 与 `simulator:arm64,x86_64` 切片，因此 Simulator 单测链接 Filament 架构兼容）。
  - 其中包含**仅靠 podspec 表层容易漏掉的隐藏依赖**：`libibl` 引用 `libibl-lite` 符号，`libgeometry` 引用 `libmikktspace` 符号 —— 已补入 `libibl-lite.xcframework` 和 `libmikktspace.xcframework`，且所有库按「引用者在前、被引用者在后」排序（`libutils`、`libzstd` 放最后）。
- 未添加 `-ObjC`（官方 podspec 也只要求 `libraries = 'c++'`，不加可避免不必要的全局符号强制拉入）。CI 在执行 `xcodegen generate` 前已完成 Filament 下载解压，故 22 个 xcframework 路径在生成工程时 100% 存在。

## 5. CI 无签名与签名分支要点

- 无证书分支（未配置 `BUILD_CERTIFICATE_BASE64` 或 `PROVISIONING_PROFILE_BASE64` 时自动触发）：
  - Simulator 测试使用 Python 从 `xcrun simctl list devices available -j` 动态选择最新可用 iPhone UDID 并提前 `bootstatus -b` 启动，避免硬编码模拟器型号导致镜像差异失败。
  - 无证书构建必须同时传全 `CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" DEVELOPMENT_TEAM="" PROVISIONING_PROFILE_SPECIFIER=""`（只传 `CODE_SIGNING_ALLOWED=NO` 在 `archive` 阶段仍可能报 `requires a development team`）。
  - 打包产物严格为 `Payload/RStarCarControl.app` 压缩而成的 **`RStarCarControl_v1.0_unsigned.ipa`**。
- 签名分支：导入临时 keychain、解析 `.mobileprovision` 中 `UUID/Name/TeamIdentifier`，执行 `xcodebuild archive` + `xcodebuild -exportArchive`（`ExportOptions.plist` 由 `plistlib` 生成），完成后 `always()` 清理临时 keychain 与证书文件。
