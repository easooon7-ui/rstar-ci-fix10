# R星车控 iOS（RStarCarControl）

Android `com.rstar.carcontrol` → iOS 路线 B 原生移植工程（Google Filament iOS Metal + Objective-C++ `.mm` 桥 + Swift 壳 + 透明 `WKWebView` 前端 + WidgetKit 小组件）。

本目录自包含 XcodeGen 配置、同步后的前端/3D 资产、AppIcon、Info.plist、Entitlements 与 GitHub Actions 无 Mac 云端打包流水线。**推送到远端时，建议直接将本 `ios/` 目录作为独立 Git 仓库根**（不含 Android smali、`rstar_release.jks` 或构建私钥）。

## 目录结构

```text
ios/
├── project.yml                          # XcodeGen 配置（主 App + Widget 扩展 + 单测 Target，共享 scheme）
├── .github/workflows/build-ios.yml      # macos-14 云端 CI（Filament 下载缓存、xcodegen、Simulator 测试、无签名/有签名 IPA、Artifacts）
├── .gitignore
├── scripts/
│   ├── sync_assets.py                   # 只读读取 Android 明文真源，生成 Resources、widget 图与全套 AppIcon
│   ├── fetch_filament.py                # 下载官方 Filament iOS tgz，校验官方 sha256 并解压 xcframework 到 Vendor/filament
│   └── verify_bundle_resources.py       # 仓库内资源自包含校验（CI 与本地预检使用）
├── RStarCarControl/                     # 主 App Target（iOS 15.0+，arm64，com.rstar.carcontrol）
│   ├── Info.plist
│   ├── RStarCarControl.entitlements
│   ├── PrivacyInfo.xcprivacy
│   ├── Sources/                         # Swift / Objective-C++ 源码（后续 t75–t79 在此扩充）
│   ├── Assets.xcassets/                 # AppIcon.appiconset（由 sync_assets.py 生成全套尺寸）
│   └── Resources/                       # folder reference 整目录打入 .app/Resources/（保留子目录层级）
├── RStarWidgetsExtension/               # WidgetKit 扩展 Target（deploymentTarget 16.0，com.rstar.carcontrol.widgets）
│   ├── Info.plist
│   ├── RStarWidgetsExtension.entitlements
│   ├── Sources/                         # 小组件源码目录（RStarWidgets.swift 等）
│   └── Resources/                       # widget_*.png（folder reference 位于扩展 .appex/Resources/）
├── RStarTests/                          # 单元测试 Target（XCTest）
└── docs/                                # 移植规格书（t73）与工程补充说明
```

## 本地资产同步

在 Windows 开发机上（只读源目录，绝不改动 `apk_full` / `dist`）：

```bash
python scripts/sync_assets.py            # 默认 --mode both：明文全量 + enc/ 与 enc3d/ 密文双轨 + widget 图 + AppIcon
python scripts/verify_bundle_resources.py
```

`--mode` 取值：
- `both`（默认）：68 个明文资产全量拷入 `RStarCarControl/Resources/`，同时生成 `Resources/enc/*.enc`（3 个，FG 密钥）与 `Resources/enc3d/*.enc`（30 个，D3 密钥）。运行时优先读明文（零解密失败面），密文作为完整性/保护备份。
- `plain`：只生成明文 68 资产与 widget 图。
- `enc`：前端与 3D 仅保留密文（`enc/`、`enc3d/`），未加密的 35 个明文资源照常拷贝，并保留真明文 `index.html` 以防假壳。

## Filament iOS 依赖

- 版本固定 **`1.74.0`**（与 Android `filament-android-1.74.0.jar` / `gltfio-android-1.74.0.jar` 严格一致，防止 `car_native.glb` 内嵌材质二进制跨版本不兼容）。
- 官方预编译包：`https://github.com/google/filament/releases/download/v1.74.0/filament-v1.74.0-ios.tgz`
- 官方 SHA-256：`880ed17b49b53b2b144e5a4ed5fc6a5766e4c0a613f58dd9d114408bd08f7fc4`
- 本地手动预拉（macOS/Linux/Windows 通用，仅解压 `include/` 与 `lib/*.xcframework`）：
  `python3 scripts/fetch_filament.py --version 1.74.0`

## GitHub Actions 使用

1. 在 GitHub 新建私有仓库（**必须先获得仓库所有者明确授权后再推送**，见 `plan.json` t82）。
2. 将本 `ios/` 目录内容推为仓库根（CI 亦兼容 `ios/` 子目录布局）。
3. Actions → `RStarCarControl iOS Build` → Run workflow（也可直接 push 触发）：
   - **未配置 Secrets（默认）**：自动执行 XcodeGen → Simulator 单元测试 → arm64 Release 无证书归档 → 打包 `RStarCarControl_v1.0_unsigned.ipa`（`Payload/RStarCarControl.app`）上传 Artifacts。可直接用于巨魔（TrollStore）或自签工具签名安装。
   - **配置了签名 Secrets**：导入临时 keychain 与描述文件，执行签名归档并导出 `RStarCarControl_v1.0_signed.ipa`。

支持的 Secrets：
| Secret 名 | 必需 | 说明 |
|---|---|---|
| `BUILD_CERTIFICATE_BASE64` | 签名模式必需 | P12 证书文件 Base64 |
| `P12_PASSWORD` | 签名模式必需 | P12 导出密码 |
| `PROVISIONING_PROFILE_BASE64` | 签名模式必需 | 主 App 描述文件 `.mobileprovision` Base64 |
| `WIDGET_PROVISIONING_PROFILE_BASE64` | 可选 | 小组件扩展 `.appex` 独立描述文件 Base64（若提供则自动加入导出映射） |
| `DEVELOPMENT_TEAM` | 可选 | Team ID（未填时自动从描述文件读取 TeamIdentifier） |
| `EXPORT_METHOD` | 可选 | `development`（默认）/ `ad-hoc` / `enterprise` / `app-store` |
