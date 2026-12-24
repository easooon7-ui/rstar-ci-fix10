# R星车控 Android → iOS 移植规格书（IOS_PORT_SPEC）

> **文档性质**：t73 只读盘点交付物，同时作为后续 t74–t81 的**唯一实现规格输入**与 t81 离线预检的桥接口比对基准。
> **现网真源声明**：3D 部分严格以现网**手工维护的 smali**（`Car3dView.smali`、`Car3dStarStage.smali`、`Car3dStages.smali`、`Car3dHeadLamp.smali`、`ModalGlassHelper.smali`）为唯一真源，优先于 `javabuild/` 下旧 `.java` 文本；云控与授权以 `MainActivity$Bridge.smali`、`Ngw.smali`、`CaptchaActivity.smali`、`LicenseGuard.smali`、`SecurityGuard.smali` 与 FG 密钥解密后的 `app.js`/`index.html` 为准。
> **只读与路径纪律**：本盘点全程未修改任何 Android 文件（基线 APK 大小与 SHA-256 实测不变，见附录 B）。遵循项目 `AGENTS.md`，全文与 iOS 工程脚本**禁止引入本机用户目录绝对路径硬编码**（以环境变量 `%TEMP%` 表示临时取证目录），机器可读证据 JSON 统一存放于 `D:\RSTAR\ios\docs\spec_data\`。

| 项目 | 锁定值 |
|---|---|
| Android 包名 / Java 包 | `com.rstar.carcontrol` / `com.doubao.xingrui` |
| Android 基线 APK | `D:\RSTAR\dist\rstar_v1.0.apk`，17,959,958 B |
| 基线 APK SHA-256 | `cd0f49c4313b01222e19bda7b9828fac969aab9c9690d9647fed2c931e9e8d8a`（t81 以此为准；`AGENTS.md` 文字中的 `14394120` / `B3B31B...` 为历史旧文案） |
| iOS 路线 | **路线 B**：Google Filament iOS 官方 Metal 预编译静态库（`filament-*-ios.tgz`）+ Objective-C++（`.mm`）桥接 + Swift 壳 + 透明 `WKWebView` 前端 + SwiftUI WidgetKit 扩展 |
| iOS Bundle ID / App Group / URL Scheme | `com.rstar.carcontrol` / `group.com.rstar.carcontrol` / `rstar` |
| iOS 版本与架构 | 主 App iOS 15.0+ / arm64；Widget Extension iOS 16.0+ 兼容、iOS 17+ AppIntents 交互 |

---

## 1. 前端资产加载、AES-256-GCM 加密与 Web 安全策略

### 1.1 APK 内资产的真实形态（t74 `sync_assets.py` 必读红线）

对基线 APK zip 目录实测：`assets/` 下共 **69 个文件**，其中 **36 个明文非 `.enc` 文件** + **33 个 `.enc` 加密文件**（`assets/enc/` 3 个前端文件 + `assets/enc3d/` 30 个 3D/展台贴图文件）。

> **重大陷阱（红线条款）**：zip 内明文 `assets/index.html` **只有 114 字节，是占位假壳**！真正的前端 `index.html`（解密后 372,156 B）、`app.js`（解密后 489,830 B）、`home-dock2.js`（解密后 26,968 B）都在 `assets/enc/*.enc` 中；zip 内**没有明文 `car3d.html` 与明文 `car_native.glb`**！
> **t74 `sync_assets.py` 正确做法**：**直接从 APK zip（或 `apk_full/assets` 同名密文）原样提取 33 个 `.enc` 密文文件保持密文入 iOS Bundle Resources**，运行时由 iOS 原生代码用 CryptoKit 在**内存中解密**后提供给 WebView 或 Filament；**绝对不要拷贝 114B 的明文假 `index.html` 覆盖加密入口映射**。同时拷入 36 个明文非 `.enc` 资产（`fab/` 深浅图标、`scene_thumb_*.jpg`、`ui.css`、`home-dock2.css`、`car_front_mask.png` 等）。

| APK zip 内资产相对路径 | 大小 (B) | iOS 处理方式 |
|---|---:|---|
| `assets/car_front_mask.png` | 75365 | 明文静态资产原样拷入 Resources，由 `WKURLSchemeHandler` 直接回源 |
| `assets/car_home.jpg` | 85660 | 明文静态资产原样拷入 Resources，由 `WKURLSchemeHandler` 直接回源 |
| `assets/cma_metal.png` | 104768 | 明文静态资产原样拷入 Resources，由 `WKURLSchemeHandler` 直接回源 |
| `assets/cnstar.png` | 98978 | 明文静态资产原样拷入 Resources，由 `WKURLSchemeHandler` 直接回源 |
| `assets/fab/dark/ac.png` | 6154 | 明文静态资产原样拷入 Resources，由 `WKURLSchemeHandler` 直接回源 |
| `assets/fab/dark/find.png` | 3429 | 明文静态资产原样拷入 Resources，由 `WKURLSchemeHandler` 直接回源 |
| `assets/fab/dark/key.png` | 2460 | 明文静态资产原样拷入 Resources，由 `WKURLSchemeHandler` 直接回源 |
| `assets/fab/dark/keyon.png` | 2467 | 明文静态资产原样拷入 Resources，由 `WKURLSchemeHandler` 直接回源 |
| `assets/fab/dark/lock.png` | 2313 | 明文静态资产原样拷入 Resources，由 `WKURLSchemeHandler` 直接回源 |
| `assets/fab/dark/start.png` | 4081 | 明文静态资产原样拷入 Resources，由 `WKURLSchemeHandler` 直接回源 |
| `assets/fab/dark/trunk.png` | 4466 | 明文静态资产原样拷入 Resources，由 `WKURLSchemeHandler` 直接回源 |
| `assets/fab/dark/win.png` | 2775 | 明文静态资产原样拷入 Resources，由 `WKURLSchemeHandler` 直接回源 |
| `assets/fab/dark/winfull.png` | 3347 | 明文静态资产原样拷入 Resources，由 `WKURLSchemeHandler` 直接回源 |
| `assets/fab/light/ac.png` | 4964 | 明文静态资产原样拷入 Resources，由 `WKURLSchemeHandler` 直接回源 |
| `assets/fab/light/find.png` | 2965 | 明文静态资产原样拷入 Resources，由 `WKURLSchemeHandler` 直接回源 |
| `assets/fab/light/key.png` | 2469 | 明文静态资产原样拷入 Resources，由 `WKURLSchemeHandler` 直接回源 |
| `assets/fab/light/keyon.png` | 2467 | 明文静态资产原样拷入 Resources，由 `WKURLSchemeHandler` 直接回源 |
| `assets/fab/light/lock.png` | 2089 | 明文静态资产原样拷入 Resources，由 `WKURLSchemeHandler` 直接回源 |
| `assets/fab/light/start.png` | 3645 | 明文静态资产原样拷入 Resources，由 `WKURLSchemeHandler` 直接回源 |
| `assets/fab/light/trunk.png` | 3706 | 明文静态资产原样拷入 Resources，由 `WKURLSchemeHandler` 直接回源 |
| `assets/fab/light/win.png` | 2398 | 明文静态资产原样拷入 Resources，由 `WKURLSchemeHandler` 直接回源 |
| `assets/fab/light/winfull.png` | 2638 | 明文静态资产原样拷入 Resources，由 `WKURLSchemeHandler` 直接回源 |
| `assets/hc_car.png` | 388566 | 明文静态资产原样拷入 Resources，由 `WKURLSchemeHandler` 直接回源 |
| `assets/home-dock2.css` | 5566 | 明文静态资产原样拷入 Resources，由 `WKURLSchemeHandler` 直接回源 |
| `assets/index.html` | 114 | **114B 假壳，禁止作为页面加载**（iOS 页面由 `enc/index.html.enc` 内存解密提供） |
| `assets/login.mp4` | 424840 | 明文静态资产原样拷入 Resources，由 `WKURLSchemeHandler` 直接回源 |
| `assets/login_poster.jpg` | 14422 | 明文静态资产原样拷入 Resources，由 `WKURLSchemeHandler` 直接回源 |
| `assets/pre_title_w.png` | 54795 | 明文静态资产原样拷入 Resources，由 `WKURLSchemeHandler` 直接回源 |
| `assets/scene_thumb_daycity.jpg` | 11415 | 明文静态资产原样拷入 Resources，由 `WKURLSchemeHandler` 直接回源 |
| `assets/scene_thumb_garage.jpg` | 21196 | 明文静态资产原样拷入 Resources，由 `WKURLSchemeHandler` 直接回源 |
| `assets/scene_thumb_nightlake.jpg` | 23925 | 明文静态资产原样拷入 Resources，由 `WKURLSchemeHandler` 直接回源 |
| `assets/scene_thumb_nightshadow.jpg` | 14970 | 明文静态资产原样拷入 Resources，由 `WKURLSchemeHandler` 直接回源 |
| `assets/scene_thumb_redwall.jpg` | 20475 | 明文静态资产原样拷入 Resources，由 `WKURLSchemeHandler` 直接回源 |
| `assets/scene_thumb_skywhite.jpg` | 21950 | 明文静态资产原样拷入 Resources，由 `WKURLSchemeHandler` 直接回源 |
| `assets/scene_thumb_whitebox.jpg` | 21420 | 明文静态资产原样拷入 Resources，由 `WKURLSchemeHandler` 直接回源 |
| `assets/ui.css` | 460800 | 明文静态资产原样拷入 Resources，由 `WKURLSchemeHandler` 直接回源 |
| `assets/enc/app.js.enc` | 489858 | 原样拷贝 `.enc` 密文入 Resources，运行时 AES-256-GCM 内存解密（见 1.2） |
| `assets/enc/home-dock2.js.enc` | 26996 | 原样拷贝 `.enc` 密文入 Resources，运行时 AES-256-GCM 内存解密（见 1.2） |
| `assets/enc/index.html.enc` | 372184 | 原样拷贝 `.enc` 密文入 Resources，运行时 AES-256-GCM 内存解密（见 1.2） |
| `assets/enc3d/car_native.glb.enc` | 3930616 | 原样拷贝 `.enc` 密文入 Resources，运行时 AES-256-GCM 内存解密（见 1.2） |
| `assets/enc3d/dawn_ridge.png.enc` | 21807 | 原样拷贝 `.enc` 密文入 Resources，运行时 AES-256-GCM 内存解密（见 1.2） |
| `assets/enc3d/dawn_sky.png.enc` | 410 | 原样拷贝 `.enc` 密文入 Resources，运行时 AES-256-GCM 内存解密（见 1.2） |
| `assets/enc3d/env.png.enc` | 90208 | 原样拷贝 `.enc` 密文入 Resources，运行时 AES-256-GCM 内存解密（见 1.2） |
| `assets/enc3d/rw6_c00.webp.enc` | 33914 | 原样拷贝 `.enc` 密文入 Resources，运行时 AES-256-GCM 内存解密（见 1.2） |
| `assets/enc3d/rw6_c01.webp.enc` | 22740 | 原样拷贝 `.enc` 密文入 Resources，运行时 AES-256-GCM 内存解密（见 1.2） |
| `assets/enc3d/rw6_c02.webp.enc` | 21522 | 原样拷贝 `.enc` 密文入 Resources，运行时 AES-256-GCM 内存解密（见 1.2） |
| `assets/enc3d/rw6_c03.webp.enc` | 23964 | 原样拷贝 `.enc` 密文入 Resources，运行时 AES-256-GCM 内存解密（见 1.2） |
| `assets/enc3d/rw6_c04.webp.enc` | 21966 | 原样拷贝 `.enc` 密文入 Resources，运行时 AES-256-GCM 内存解密（见 1.2） |
| `assets/enc3d/rw6_c05.webp.enc` | 23366 | 原样拷贝 `.enc` 密文入 Resources，运行时 AES-256-GCM 内存解密（见 1.2） |
| `assets/enc3d/rw6_c06.webp.enc` | 21664 | 原样拷贝 `.enc` 密文入 Resources，运行时 AES-256-GCM 内存解密（见 1.2） |
| `assets/enc3d/rw6_c07.webp.enc` | 30456 | 原样拷贝 `.enc` 密文入 Resources，运行时 AES-256-GCM 内存解密（见 1.2） |
| `assets/enc3d/rw6_c08.webp.enc` | 24988 | 原样拷贝 `.enc` 密文入 Resources，运行时 AES-256-GCM 内存解密（见 1.2） |
| `assets/enc3d/rw6_c09.webp.enc` | 22976 | 原样拷贝 `.enc` 密文入 Resources，运行时 AES-256-GCM 内存解密（见 1.2） |
| `assets/enc3d/rw6_c10.webp.enc` | 27496 | 原样拷贝 `.enc` 密文入 Resources，运行时 AES-256-GCM 内存解密（见 1.2） |
| `assets/enc3d/rw6_c11.webp.enc` | 22398 | 原样拷贝 `.enc` 密文入 Resources，运行时 AES-256-GCM 内存解密（见 1.2） |
| `assets/enc3d/rw6_floor.webp.enc` | 54482 | 原样拷贝 `.enc` 密文入 Resources，运行时 AES-256-GCM 内存解密（见 1.2） |
| `assets/enc3d/song_c00.webp.enc` | 15502 | 原样拷贝 `.enc` 密文入 Resources，运行时 AES-256-GCM 内存解密（见 1.2） |
| `assets/enc3d/song_c01.webp.enc` | 14140 | 原样拷贝 `.enc` 密文入 Resources，运行时 AES-256-GCM 内存解密（见 1.2） |
| `assets/enc3d/song_c02.webp.enc` | 15086 | 原样拷贝 `.enc` 密文入 Resources，运行时 AES-256-GCM 内存解密（见 1.2） |
| `assets/enc3d/song_c03.webp.enc` | 14626 | 原样拷贝 `.enc` 密文入 Resources，运行时 AES-256-GCM 内存解密（见 1.2） |
| `assets/enc3d/song_c04.webp.enc` | 16186 | 原样拷贝 `.enc` 密文入 Resources，运行时 AES-256-GCM 内存解密（见 1.2） |
| `assets/enc3d/song_c05.webp.enc` | 16692 | 原样拷贝 `.enc` 密文入 Resources，运行时 AES-256-GCM 内存解密（见 1.2） |
| `assets/enc3d/song_c06.webp.enc` | 13424 | 原样拷贝 `.enc` 密文入 Resources，运行时 AES-256-GCM 内存解密（见 1.2） |
| `assets/enc3d/song_c07.webp.enc` | 14974 | 原样拷贝 `.enc` 密文入 Resources，运行时 AES-256-GCM 内存解密（见 1.2） |
| `assets/enc3d/song_c08.webp.enc` | 14732 | 原样拷贝 `.enc` 密文入 Resources，运行时 AES-256-GCM 内存解密（见 1.2） |
| `assets/enc3d/song_c09.webp.enc` | 15586 | 原样拷贝 `.enc` 密文入 Resources，运行时 AES-256-GCM 内存解密（见 1.2） |
| `assets/enc3d/song_c10.webp.enc` | 17006 | 原样拷贝 `.enc` 密文入 Resources，运行时 AES-256-GCM 内存解密（见 1.2） |
| `assets/enc3d/song_c11.webp.enc` | 15888 | 原样拷贝 `.enc` 密文入 Resources，运行时 AES-256-GCM 内存解密（见 1.2） |
| `assets/enc3d/song_floor.webp.enc` | 5032 | 原样拷贝 `.enc` 密文入 Resources，运行时 AES-256-GCM 内存解密（见 1.2） |

**其他必须同步的非 `assets/` 资源**：
- App 图标母图：`D:\RSTAR\res_src\ic_launcher_rstar_master.png` → 生成 `AppIcon.appiconset` 全尺寸（1024×1024 无 alpha 等全套 Xcode 槽位）。
- 小组件车模底图/遮罩：`apk_full\res\drawable-nodpi\widget_*`（以及 `WidgetCarRenderer.smali` 引用的车模底图与遮罩资源；相关原生类位于 `smali\com\doubao\xingrui\`：`WidgetCarRenderer.smali`、`WidgetProvider.smali`、`WidgetSmallProvider.smali`、`WidgetCommandRouter.smali`、`WidgetActionActivity.smali`、`WidgetActionReceiver.smali`）。

### 1.2 资产加密格式、密钥派生与已验证密钥（CryptoKit 参数）

- **密文布局**：`12 字节 IV（nonce） || ciphertext || 16 字节 GCM tag`（总长 = 明文长 + 28 字节），AES-256-GCM，**无 AAD（additionalData 为空）**。
- **密钥派生规则（`SecurityGuard` / 3D 资产解密器）**：由分段混淆材料异或派生，核心公式为 `key[i] = (S0[i] ^ M0[i]) ^ ((S1[i] ^ M1[i]) ^ (S2[i] ^ M2[i]))`（按字节逐位异或抵消掩码）；派生函数对长度 `< 29` 字节的输入段直接返回 `null`（防短材料误用）。iOS 侧已确认 32 字节最终密钥 hex 如下，t75 在 Swift 中可将密钥以分段字节数组常量异或还原，不在静态字符串中直接裸露 hex：

```text
FG (前端 index.html / app.js / home-dock2.js) 32B hex = 8d65ee707c04a923e73c24b193983caf53050804dc7da4a190e8a4bade8a60f2
D3 (3D 模型与展台贴图 car_native.glb / env / rw6 / song / dawn) 32B hex = b2a1f6fa660ff20ebc673be27613fc2c7ba38cce31f083dbccbcb0091688595e
```

**CryptoKit 解密实现模板（Swift）**：

```swift
func decryptAsset(_ data: Data, key: SymmetricKey) throws -> Data {
    precondition(data.count >= 28)
    let nonce = try AES.GCM.Nonce(data: data.prefix(12))
    let ct = data.subdata(in: 12..<(data.count - 16))
    let tag = data.suffix(16)
    let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: ct, tag: tag)
    return try AES.GCM.open(box, using: key) // 不传 authenticating，即无 AAD
}
```

**已实测解密通过的 IV 与 SHA-256 基准（iOS 单元测试可直接断言）**：

| 资产 | 密钥 | 密文内 12B IV (hex) | 密文长度 (B) / 密文 SHA-256 | 解密后长度 (B) / 明文 SHA-256 | 备注 |
|---|---|---|---|---|---|
| `assets/enc/app.js.enc` | FG | `48a04b663bb5bebcf9948fb7` | 489,858 / `19749ad24d2342dff0ace94ce06486bec7958c0943990c4afbb682434927cfb9` | 489,830 / `a25b99cb5d39968c09b3a248f136fe896e3e2cb623dec49672bd654cdde1d729` | 已用 Node AES-256-GCM 实测解密并反混淆 |
| `assets/enc/index.html.enc` | FG | `5297e8d79d409dcd64d460bd` | 372,184 / `cab6d852afa2890b1a008db033c06f5c39c979616c32971057b35f790ae30722` | 372,156 / `712fc02c993f52e5f7caf6ada2295b5cca58ada80131129311be948f9fea6f55` | 含原生 `Car3d` 包装与入口逻辑 |
| `assets/enc/home-dock2.js.enc` | FG | 以 `.enc` 头 12B 为准 | 26,996（总长含 12+16 开销） | 26,968 | 已用 FG 实测解密成功 |
| `assets/enc3d/car_native.glb.enc` | D3 | `c8250e18eff2283cf6ed6c99` | 3,930,616 / `e8cb2ffa09110c02aaeef6eb50d568943f62a901c7eebebd7c040eb1e6125486` | 3,930,588 / `9ce3fb383e82fb118b04af26c2fad7414394e24c6415814d6509ecdf18ab8a80` | 明文头 4 字节 `glTF`（可直接喂 `gltfio::AssetLoader` 内存 buffer） |

- `assets/enc3d/` 其余 29 个文件清单：`dawn_ridge.png.enc`、`dawn_sky.png.enc`、`env.png.enc`、`rw6_c00.webp.enc`..`rw6_c11.webp.enc` 与 `rw6_floor.webp.enc`（13 个）、`song_c00.webp.enc`..`song_c11.webp.enc` 与 `song_floor.webp.enc`（13 个）。全部使用同一 **D3** 密钥、各自文件头 12B 独立 IV。
- **3D 资产解密类 `AssetCrypt`（`D:\RSTAR\apk_full\smali\com\doubao\xingrui\AssetCrypt.smali`）**：类名 `Lcom/doubao/xingrui/AssetCrypt;`（t73 detail 点名的资产解密类，与 `LicenseGuard`、`SecurityGuard` 并列），公开入口 `public static open(Context, String path) -> InputStream`：负责读取 **`enc3d/` 前缀 + `.enc` 后缀** 的 3D 资产文件（若请求键不带 `enc3d/` 或 `.enc` 会拼接规范化，非法请求抛/报 `bad asset request`），解密失败报 `decrypt failed` / `decrypt error`；打开前会调用 **`SecurityGuard` 环境守卫校验（`guard failed` 分支）**——这是 Android 防注入/防二次打包保护，**iOS 端直接内存 AES-GCM 解密即可，不需要复刻 `guard failed` 拦截（否则 TestFlight/重签 IPA 会误拦自己）**。
- **iOS 3D 资产读取辅助函数约定**：给定逻辑键 `key`（如 `car_native.glb` 或 `enc3d/rw6_c00.webp`），规范化 `rel = key.hasPrefix("enc3d/") ? key : "enc3d/" + key`，若 `!rel.hasSuffix(".enc")` 则 `rel += ".enc"`；用 `Bundle.main.url(forResource:withExtension:)` 或 `subdirectory: "enc3d"` 读密文 `Data`，用 D3 调 `decryptAsset` 返回明文字节流（喂 `gltfio` 或 `CGImageSource`/WebP 解码器）。
- **3D 贴图上传 iOS Filament 注意**：iOS 15+ 支持 WebP 解码，但 `UIImage`/`ImageIO` 解码 WebP 后需先转成解压后的 RGBA8888 `Data` 再按 `(width, height)` 创建 `filament::Texture`（格式 `Texture::Format::RGBA8`，`Sampler` 设 mipmaps/线性过滤）；PNG（`env.png`、`dawn_*.png`）解密后同理处理。`env.png` 作为 IBL 环境贴图若为非 equirectangular KTX，需参考 Android 侧 `IndirectLight` 构建方式（若 Android 用 `Texture`+`IndirectLight.Builder` 直接贴 equirectangular 或反射探针，t78 对照 `Car3dView.smali` 的 `IndirectLight` 构建调用逐行对齐）。

### 1.3 自定义 URL Scheme 与 `SecurityGuard.interceptAsset` 映射

- **Android 原生与 iOS 虚拟源对照**：Android 原生 `SecurityGuard.interceptAsset` 使用的虚拟源是 **`https://appassets.rstar.local/`**（以及 `file:///android_asset/` 兼容路径），`isAllowedWebViewNav` 允许 `/` 相对路径、`https://appassets.rstar.local/` 与 `file:///android_asset/` 并拒绝 `..`；**iOS 因 WKWebView 自定义 handler 限制（不能注册 http/https scheme handler）改用自定义 scheme `rstar://appassets.rstar.local/index.html`**，路径映射与安全规则（拒绝 `..`、拒绝 `enc/` 与 `enc3d/` 直访、3 个特判映射）与 `SecurityGuard.interceptAsset` 逐条一致。
- **`SecurityGuard` 环境完整性校验（`verifyAppIntegrity` / `envOk` 来源）**：Android 侧通过扫描 `/proc/self/maps` 检测 `frida`/`gadget`/`xposed`/`lsposed`/`substrate`、检查 `/proc/self/status` 的 `TracerPid:` 反调试、以及校验包名 `com.rstar.carcontrol` 与签名证书哈希派生指纹（SHA-256）。这些 `frida`/`TracerPid` 都是 Linux/Android 专有机制，**iOS 的 `envOk` 直接返回 true（`verifyAppIntegrity` 等价方法返回 0 通过），仅做基本 Release 签名运行假设，避免误伤 TestFlight 安装**。
- **虚拟源（iOS 固定）**：`rstar://appassets.rstar.local/index.html`（scheme=`rstar`、host=`appassets.rstar.local`，与 Android `appassets.rstar.local` 保持相同 host 部分，页面内若用 `location.hostname` 判断环境也兼容）。用 `WKWebViewConfiguration.setURLSchemeHandler(_:forURLScheme:)` 注册自定义 scheme `rstar`（**不可注册 `http`/`https` 为自定义 scheme handler，WKWebView 会直接抛异常**）。页内相对路径 `app.js`、`home-dock2.js`、`ui.css` 及图片均自动继承同源 `rstar://appassets.rstar.local/...`，进入同一个 `AssetSchemeHandler`。
- **WKWebView 基础配置**：`webView.isOpaque = false`、`webView.backgroundColor = .clear`、`scrollView.backgroundColor = .clear`，叠放在原生 Filament Metal 视图之上（3D 场景从透明区域透出）；开启 `allowsInlineMediaPlayback = true`（登录页有 `assets/login.mp4`）。
- **`interceptAsset` 路径映射规则（逐条复刻）**：
  1. 取 URL path，去掉 query 与 fragment，去掉前导 `/`，若仍以 `assets/` 开头则剥掉 `assets/` 前缀得到相对键 `rel`。
  2. **安全拒绝**：若 `rel` 含 `..`（目录穿越），或剥完后以 `enc/`、`enc3d/` 开头（**禁止前端直接请求密文包路径绕过控制**），直接拒绝加载（`task.didFailWithError(NSError(domain: NSURLErrorDomain, code: NSURLErrorNotAllowed))`）。
  3. **三个特判映射（内存解密回源明文）**：`rel == "index.html"` → 读 Bundle 内 `enc/index.html.enc` 用 FG 解密，MIME `text/html`；`rel == "app.js"` → `enc/app.js.enc` 解密，MIME `application/javascript`；`rel == "home-dock2.js"` → `enc/home-dock2.js.enc` 解密，MIME `application/javascript`。统一按 UTF-8 编码，HTTP 响应头带 `Content-Type` 与 `Access-Control-Allow-Origin: *`、`Cache-Control: no-cache`。
  4. **其余明文静态资产**：直接从 Bundle Resources 读取并按扩展名返回 MIME：

| 扩展名（小写） | MIME | 扩展名 | MIME |
|---|---|---|---|
| `.html` / `.htm` | `text/html` | `.webp` | `image/webp` |
| `.js` / `.mjs` | `application/javascript` | `.glb` | `model/gltf-binary` |
| `.css` | `text/css` | `.gltf` | `model/gltf+json` |
| `.json` | `application/json` | `.bin` | `application/octet-stream` |
| `.png` | `image/png` | `.mp4` | `video/mp4` |
| `.jpg` / `.jpeg` | `image/jpeg` | `.woff2` / `.woff` | `font/woff2` / `font/woff` |
| `.otf` | `font/otf` | `.ttf` | `font/ttf` |

  > 注意保持目录结构：建议 iOS `Resources/` 内保持与 zip 一致的相对结构（`Resources/enc/*.enc`、`Resources/enc3d/*.enc`、`Resources/fab/...`、`Resources/scene_thumb_*.jpg`），或在 `project.yml` 中用 folder reference / 明确映射确保 `Bundle.main.url(forResource:withExtension:subdirectory:)` 能定位到 `enc/index.html.enc`。

### 1.4 `SecurityGuard` 三套白名单与 `set` 键白名单

#### 1.4.1 `isAllowedWebGetUrl(String url)`（`webGet` 域名白名单）

- 允许主机（要求 `https://`）：`api.bigdatacloud.net`、`ditu.amap.com`、`webapi.amap.com`、`restapi.amap.com`、`www.amap.com`、`.is.autonavi.com`（后缀匹配 `.is.autonavi.com`）、`nominatim.openstreetmap.org`、`photon.komoot.io`、`routing.openstreetmap.de`、`router.project-osrm.org`。
- 实现时用 `URLComponents` 严格取 `scheme?.lowercased() == "https"` 与 `host?.lowercased()`，拒绝 `user`/`password` 非空的 URL；host 匹配规则为「精确等于列表项」或（对以 `.` 开头的规则项）「host 以该后缀结尾」。拒绝时必须回调 `window.__http('<id>', '', 'blocked')`。

#### 1.4.2 `isAllowedWebViewNav(url)` 与 `open(String)`

- `isAllowedWebViewNav` 允许协议：`https`、`mailto`、`tel`、`amapuri`、`baidumap`、`androidamap` 以及本地自定义源 `rstar`；拒绝含 `..` 的可疑路径与 `file://` 越权访问。`WKNavigationDelegate` 的 `decidePolicyFor` 中对非本地外部链接返回 `.cancel` 并按规则调系统打开或忽略。
- `Bridge.open(String uri)`：`amapuri/androidamap` 统一转 `amapuri://` 优先打开高德 App（Info.plist 配 `LSApplicationQueriesSchemes`: `amapuri`, `baidumap`），未安装回退 Safari 高德网页；`baidumap` 同理；`https`/`tel`/`mailto` 直接 `UIApplication.shared.open`。

#### 1.4.3 `Bridge.set(String k, String v)` 的 20 键白名单与 `logoutClear()`

**允许写入 UserDefaults 的 20 个 key（除此之外一律忽略拒绝）**：

`token`, `userId`, `clientId`, `accToken`, `txCookie`, `vin`, `plate`, `series`, `carName`, `phone`, `demo`, `autoAuth`, `autoCode`, `autoPhone`, `vehModel`, `vehModelCode`, `vehColor`, `vehColorCode`, `vehEngine`, `ble_key_enabled`

- **硬性禁令**：`set` 里显式 `guard allowSetKeys.contains(k), !k.hasPrefix("rstar_lic") else { return }`。卡密票据与卡密明文只存 Keychain（见第 6 章）。
- `logoutClear()` 只清以下 **14 个账号会话键**：`token, userId, clientId, accToken, txCookie, vin, plate, series, carName, phone, demo, autoAuth, autoCode, autoPhone`；**保留** Keychain 票据与 `xr_theme` 等界面偏好。前端登出流程还会另调 `Android.dk('wipe','')` 清钥匙物料，iOS `dk` 的 `wipe` 分支需真实清除数字钥匙本地缓存。

---

## 2. JS ↔ 原生桥接口精确签名与实现规范

### 2.1 注入对象、宿主类与 iOS Shim 的 5 条硬约束

| JS 全局对象 | 注入位置 | Android 宿主类（smali） | 方法数 | iOS 对应模块（t75） |
|---|---|---|---:|---|
| `window.Android` | 主 WebView | `MainActivity$Bridge`（`D:\RSTAR\apk_full\smali\com\doubao\xingrui\MainActivity$Bridge.smali`） | **45** | `JsBridgeShim.js` + `WebBridgeRouter.swift` |
| `window.Car3d` | 主 WebView | `Car3dEmbed$JsBridge` | **29**（计划口径 28 主控 + 1 首页滚动 `homeScrollInfo`） | `JsBridgeShim.js` + `Car3dBridgeSwift` / `FilamentBridge` |
| `window.GlassNav` | 主 WebView | `MainActivity$7`（调 `GlassBar`） | **8** | `JsBridgeShim.js` + `GlassNavOverlay.swift` |
| `window.ModalGlass` | 主 WebView（`ModalGlassHelper.install` 注入名 `"ModalGlass"`） | `com.doubao.xingrui.ModalGlassHelper` | **2** | `JsBridgeShim.js` + `ModalBlurOverlay.swift` |
| `window.JSInterface` | **仅极验独立页 WebView**（`CaptchaActivity`） | `CaptchaActivity$CapBridge` | **1**（`gt4Notify`） | 仅 `CaptchaViewController.swift` 内注入，**主 WebView 绝不注入** |

**iOS Shim 5 条硬约束（违反任何一条前端都会崩或丢回调）**：

1. **必须是可写、可配置的普通 JS 对象 + 普通 JS function**：解密后的 `index.html` 启动时会把 `window.Car3d` 覆盖为一个新建的普通对象 `wrapped`（对每个方法名 `nk` 执行 `wrapped[nk] = raw[nk].bind(raw)` 实现「按需渲染 holdMap 唤醒包装」）。因此 `JsBridgeShim.js`（`WKUserScript` `injectionTime: .atDocumentStart`, `forMainFrameOnly: true`）里直接赋值普通对象字面量与普通 `function(...)`，**禁止 `Object.defineProperty` 设 `writable:false/configurable:false`、禁止返回不可扩展对象或只读 getter**，否则前端覆盖或 `.bind(raw)` 抛错。
2. **双向通道选型**：
   - **异步 `:V` 方法与长耗时动作**：走 `window.webkit.messageHandlers.<bridgeName>.postMessage({m:'name', a:[args...]})`，原生 `WKScriptMessageHandler` 在主线程分发（建议注册 messageHandler 名：`android`、`car3d`、`glassNav`、`modalGlass` 四个；shim 内部封装私有函数 `__send(bridgeName, method, args)`，业务方只调用 `window.Android.*` / `window.Car3d.*`）。
   - **同步返回接口**：采用 **「原生状态变化主动推送刷新 JS 内存热缓存 + `window.prompt` 同步兜底」双机制**。JS shim 内维护 `window.__rstarBridgeCache = {}`；原生每次相关状态变化时 `evaluateJavaScript` 调用 `window.__rstarSyncBridge && window.__rstarSyncBridge('cfg', valueString)` 更新缓存。同步 shim 函数逻辑：若方法属于「立即实时读取型」（如 `sysDark`, `top`, `bottomGap`, `btState`, `btScanning`, `widgetCmd`, `isReady`, `isAnimating`, `tabGeom`, `btKey`, `btList`, `btScanning` 等）或缓存为空 → 调 `window.prompt('__rstar_sync__:' + JSON.stringify({b:'android', m:name, a:args}), '')` 同步拿返回值；其余缓存型（`cfg, licStatus, ngStatus, ngInfo, ngVehicles, vehRaw`）优先返回缓存并后台触发一次原生刷新推缓存，首次缓存未就绪同样走 `prompt` 同步兜底。
   - 原生在 `WKUIDelegate` 实现 `webView(_:runJavaScriptTextInputPanelWithPrompt:defaultText:initiatedByFrame:completionHandler:)`：识别 `__rstar_sync__:` 前缀，解析 JSON 同步调用 Swift 路由处理器取得返回值字符串（对于同步返回 String 的方法**直接返回该字符串本身**（不要外层再包一层引号），布尔方法 `sysDark/isReady/isAnimating` 返回 JS 布尔字面量 `'true'`/`'false'` 或让 shim 内 `ret === 'true'` 转换 —— **t75 必须统一约定：Swift 处理器返回「原始值字符串」，shim 内按该方法 retSig 转换**：`Z` 返回 `s === 'true' || s === '1'`，`I/S` 返回 `parseInt(s)||0`，`D/F` 返回 `parseFloat(s)||0`，`String` 返回 `s`），最后 `completionHandler(resultString)`。非本前缀 prompt 直接 `completionHandler(defaultText)`。
3. **前端实际同步读取的接口全集**：`Android` 侧：`cfg, ngStatus, ngInfo, ngVehicles, vehRaw, myLoc, sysDark, top, bottomGap, btKey, btState, btList, btScanning, dk, dkble, dkblePoll, licStatus, widgetCmd`；`Car3d` 侧：`getOrbitAngles, isReady, isAnimating`；`GlassNav` 侧：`tabGeom`（除 `sysDark` 返回 boolean 外，其余 Android 同步接口 `retSig` 均为 `Ljava/lang/String;` 返回 JSON 或字符串值，与下方表格 `返回类型` 列严格一致）。
4. **坐标与单位**：JS 传入 `setRect(x,y,w,h,enabled)`、`setModalBlurRect(left,top,w,h,radius,enabled)` 的矩形坐标全部为 **CSS px**。iOS `1 CSS px == 1 UIKit point`，原生直接当 `pt` 用，**不要再乘 scale**！唯一例外是回调 `__kbInset` 传键盘高度，必须乘 `screen.scale`（见 3.6）。
5. **对象名与签名配对**：`window.Android` **禁止多加 `btCar` 等非现网方法**；`Car3d` 完整支持 29 个；`GlassNav` 8 个；`ModalGlass` 2 个。`JsBridgeShim.js` 必须 `node --check` 通过。

### 2.2 机器可读桥名称清单（供 t81 `preflight_check.py` 解析）

```json
{
  "Android": [
    "askPlate",
    "bottomGap",
    "btAsk",
    "btDkProbe",
    "btFocus",
    "btGattDump",
    "btKey",
    "btList",
    "btScanning",
    "btStart",
    "btStartFor",
    "btState",
    "btStop",
    "btStopFor",
    "cfg",
    "dk",
    "dkble",
    "dkblePoll",
    "logoutClear",
    "myLoc",
    "ngCtrl",
    "ngInfo",
    "ngRefresh",
    "ngStatus",
    "ngTripReq",
    "ngTrips",
    "ngVehicles",
    "open",
    "pickAvatar",
    "pwLogin",
    "set",
    "smsLogin",
    "smsSend",
    "startCaptcha",
    "sysDark",
    "top",
    "vehRaw",
    "vib",
    "webGet",
    "widgetCmd",
    "licStatus",
    "licActivate",
    "licRenew",
    "licUnbind",
    "licRestore"
  ],
  "Car3dCore28": [
    "getOrbitAngles",
    "isReady",
    "isAnimating",
    "orbitDrag",
    "orbitEnd",
    "orbitStart",
    "pinchZoom",
    "ping",
    "playAct",
    "playIntro",
    "setAc",
    "setBackdropBlur",
    "setBody",
    "setCtrlMode",
    "setModalBlurRect",
    "setPaint",
    "setPaused",
    "setPitch",
    "setRect",
    "setScene",
    "setState",
    "setThemeLight",
    "setTrim",
    "setTyreGlow",
    "setView",
    "setViewInstant",
    "setYaw",
    "toggleAllBody"
  ],
  "Car3dExtra": [
    "homeScrollInfo"
  ],
  "Car3dAll29": [
    "getOrbitAngles",
    "isReady",
    "isAnimating",
    "orbitDrag",
    "orbitEnd",
    "orbitStart",
    "pinchZoom",
    "ping",
    "playAct",
    "playIntro",
    "setAc",
    "setBackdropBlur",
    "setBody",
    "setCtrlMode",
    "setModalBlurRect",
    "setPaint",
    "setPaused",
    "setPitch",
    "setRect",
    "setScene",
    "setState",
    "setThemeLight",
    "setTrim",
    "setTyreGlow",
    "setView",
    "setViewInstant",
    "setYaw",
    "toggleAllBody",
    "homeScrollInfo"
  ],
  "GlassNav": [
    "onDirty",
    "onKeyboard",
    "onPlusIcon",
    "onScroll",
    "onTab",
    "onTheme",
    "onVisible",
    "tabGeom"
  ],
  "ModalGlass": [
    "capture",
    "setModalOpen"
  ],
  "CaptchaJSInterface": [
    "gt4Notify"
  ]
}
```

> **28 与 29 的口径说明**：`t73.detail` 文字写「28 个」，`Car3dEmbed$JsBridge.smali` 实测 `@JavascriptInterface` 方法为 **29 个**，多出的第 29 个是 `homeScrollInfo(ZDD)V`（调用 `HomeScrollProxy.onJsInfo`）。下方主表完整列出 28 个核心方法 + `homeScrollInfo` 共 29 行；iOS `JsBridgeShim.js` 与 Swift 处理器**必须 29 个全部实现**（少一个都会丢首页滚动同步）。t81 校验口径：`Android` 严格等于 45 全集；`GlassNav` 严格等于 8 全集；`Car3d` 覆盖核心 28 且全集等于 29（`Core28 ⊆ shim.Car3d` 且 `shim.Car3d == Car3dAll29`）。

### 2.3 `window.Android` 全部 45 个方法

| 方法名 | JS 调用签名 | 返回类型 | 同步性 | iOS 实现与返回契约 |
|---|---|---|---|---|
| `askPlate` | `Android.askPlate()` | `void` | 异步(回调驱动) | 弹出原生车牌输入/确认框，确认后原生回调 `window.__plateSaved('<车牌>')` |
| `bottomGap` | `Android.bottomGap()` | `String` | 同步返回 | 返回底部安全区间隙字符串（`retSig=String`，前端数值化使用；iOS 保持视觉一致换算） |
| `btAsk` | `Android.btAsk()` | `void` | 异步(回调驱动) | 请求蓝牙权限（iOS 触发 CBManager 授权请求，未授权引导去系统设置） |
| `btDkProbe` | `Android.btDkProbe()` | `void` | 异步(回调驱动) | 数字钥匙通道诊断探测，结果通过事件队列 `dkblePoll()` 或日志返回 |
| `btFocus` | `Android.btFocus(String)` | `void` | 异步(回调驱动) | 聚焦指定蓝牙设备（参数为设备标识：Android 为 MAC；**iOS 传 `CBPeripheral.identifier.uuidString`**，与 `btList` 的 `m` 字段一致；前端 localStorage 存于 `carBtMac`） |
| `btGattDump` | `Android.btGattDump()` | `void` | 异步(回调驱动) | 导出当前 GATT 服务/特征/属性/描述符诊断信息 |
| `btKey` | `Android.btKey()` | `String` | 同步返回 | **先过 `requireFeat('btkey')`**（失败返回 `denyFeat`）；返回 `{"r":目标RSSI,"raw":原始RSSI,"n":历史样本数,"age":距上次采样ms(无则-1),"mac":目标标识}` JSON 字符串 |
| `btList` | `Android.btList()` | `String` | 同步返回 | 返回已扫描设备 JSON 数组字符串 `[{"m":id,"n":name,"r":rssi整数,"s":信号描述},...]` 按 RSSI 降序（`m` 在 iOS 填 peripheral identifier UUID） |
| `btScanning` | `Android.btScanning()` | `String` | 同步返回 | 返回 `"1"`（扫描中）或 `"0"`（未扫描） |
| `btStart` | `Android.btStart()` | `void` | 异步(回调驱动) | 启动常规蓝牙扫描/数字钥匙扫描流程 |
| `btStartFor` | `Android.btStartFor(String)` | `void` | 异步(回调驱动) | 针对指定设备标识启动定向扫描与连接 |
| `btState` | `Android.btState()` | `String` | 同步返回 | 返回 `"perm"`（无权限）、`"off"`（蓝牙关闭）、`"on"`（可用）或 `"none"`（无蓝牙硬件/异常）；iOS 按 `CBManager.authorization` 与 `central.state` 映射 |
| `btStop` | `Android.btStop()` | `void` | 异步(回调驱动) | 停止常规蓝牙扫描 |
| `btStopFor` | `Android.btStopFor()` | `void` | 异步(回调驱动) | 停止指定目标的扫描/监听 |
| `cfg` | `Android.cfg()` | `String` | 同步返回 | **同步核心接口**：返回全局配置 JSON 字符串（23 个键见 4.5 节）；登录成功回调前必须先写好 UserDefaults 再触发 `__loginResult` |
| `dk` | `Android.dk(String, String)` | `String` | 同步返回 | **先过 `requireFeat('btkey')`**；`DkApi.init(ctx)` 后同步调 `DkApi.call(cmd, arg)` 返回 JSON 字符串（cmd 全集见 7.4.8 节） |
| `dkble` | `Android.dkble(String, String)` | `String` | 同步返回 | 参数序 **`(cmd, jsonArg)`**：① 免授权分支 `openSetting`→`{"ok":true,"data":true}`、`widgetState`→写小组件存储并刷新返回 `{"ok":true}`、`widgetHb`/`widgetAck`→`{"ok":true}`；② 其余先过 `requireFeat('btkey')`（失败回 `denyFeat`），再经 `XrBleKeyApi.call(cmd, arg)` 路由（见 7.5 节） |
| `dkblePoll` | `Android.dkblePoll()` | `String` | 同步返回 | 同步调用 `XrBleKeyApi.poll()`：排空线程安全事件队列（上限 **240** 条，满则丢最旧），返回 **`{"events":[...]}`** JSON 字符串；前端兼容元素为 JSON 字符串或对象（iOS 直接输出 JSON 对象数组最稳） |
| `logoutClear` | `Android.logoutClear()` | `void` | 异步(回调驱动) | 清除前 14 个账号类持久键（`token,userId,clientId,accToken,txCookie,vin,plate,series,carName,phone,demo,autoAuth,autoCode,autoPhone`），不清 `rstar_lic` 票据与 `xr_theme` |
| `myLoc` | `Android.myLoc()` | `String` | 同步返回 | 同步返回 `"<lat>,<lon>"`（非 JSON！iOS 用 CoreLocation 缓存最新定位经纬度字符串） |
| `ngCtrl` | `Android.ngCtrl(String, String, String, int)` | `void` | 异步(回调驱动) | `ngCtrl(serviceId, command, paramsJson, durMsInt)`：远程控车；**`paramsJson` 是 `[{"key":...,"value":...}]` JSONArray 字符串**（非对象）；原生入口强制 `LicenseGuard` 控车门禁，结果回调 `__gwResult('ctrl', ...)` |
| `ngInfo` | `Android.ngInfo()` | `String` | 同步返回 | 返回 Ngw 诊断 JSON（`ngw, log/ngLog, hasToken, ngToken`；异常回退 `{"ngw":"0"}`，正常先过 `requireFeat("status")`） |
| `ngRefresh` | `Android.ngRefresh()` | `void` | 异步(回调驱动) | 触发后台车况刷新并回调 `__gwResult('status', ...)` |
| `ngStatus` | `Android.ngStatus()` | `String` | 同步返回 | 同步返回最近一次车况快照 JSON（异常回退 `{"ok":false,"http":-3}`；成功快照为吉利原始 `{code:'1000',data:{vehicleStatus...}}` 包装） |
| `ngTripReq` | `Android.ngTripReq(String, String, String)` | `void` | 异步(回调驱动) | `ngTripReq(...)` 按 3 个 String 参数发起指定行程/轨迹请求，结果通过 `__gwResult('trip'/'track', ...)` 回调 |
| `ngTrips` | `Android.ngTrips()` | `void` | 异步(回调驱动) | 触发行程列表分页请求（轮询 TRIP_HOSTS），回调 `__gwResult('trip', ...)` |
| `ngVehicles` | `Android.ngVehicles()` | `String` | 同步返回 | 同步返回当前已缓存/可获取的车辆列表 JSON（配合后台拉取 `favorite-vehicles`） |
| `open` | `Android.open(String)` | `void` | 异步(回调驱动) | 打开外部 URI/地图链接（支持 `amapuri/androidamap/baidumap`、https、mailto、tel 等；iOS 映射高德 App URI、系统地图与 Safari 兜底） |
| `pickAvatar` | `Android.pickAvatar()` | `void` | 异步(回调驱动) | 调起相册选头像（iOS `PHPickerViewController` 无需相册全量权限）→ 压缩 JPEG base64 回调 `window.__avatarRaw('data:image/jpeg;base64,...')` 并弹出前端 `#avCrop` |
| `pwLogin` | `Android.pwLogin(String, String)` | `void` | 异步(回调驱动) | 账号密码登录第 1 步：写 `pendingPhone=account, pendingPwd=pwd`（`pendingSms=0` 默认）并立即拉起极验 v4（Intent 无 extras） |
| `set` | `Android.set(String, String)` | `void` | 异步(回调驱动) | 写持久配置键（仅限 **20 键白名单**，见 1.4.3 节；**拒绝 `rstar_lic` 前缀**）；iOS 存 UserDefaults |
| `smsLogin` | `Android.smsLogin(String, String)` | `void` | 异步(回调驱动) | 短信验证码登录：写 `pendingPhone=phone, pendingSms=2, pendingPwd=code` 后**不弹极验**直接后台走 `pwdChain`（`/useCode`） |
| `smsSend` | `Android.smsSend(String)` | `void` | 异步(回调驱动) | 发送短信验证码：写 `pendingPhone=phone, pendingSms=1, pendingPwd="-"`（`-` 哨兵）并拉起极验 v4 |
| `startCaptcha` | `Android.startCaptcha(String)` | `void` | 异步(回调驱动) | 启动极验验证：写 `pendingPhone=arg, pendingPwd=""` 并拉起极验（因 `pendingPwd` 为空，极验通过后走 `__loginResult('err','请使用账号密码登录')` 分支，如实复刻） |
| `sysDark` | `Android.sysDark()` | `boolean` | 同步返回 | 返回布尔值：当前系统是否深色模式（iOS 读 `traitCollection.userInterfaceStyle == .dark`） |
| `top` | `Android.top()` | `String` | 同步返回 | 返回顶部状态栏/安全区高度字符串（String，前端数值化使用） |
| `vehRaw` | `Android.vehRaw()` | `String` | 同步返回 | 同步返回原始车辆列表/车辆详情缓存 JSON 字符串 |
| `vib` | `Android.vib(int)` | `void` | 异步(回调驱动) | 震动反馈 `vib(int)` → iOS `UIImpactFeedbackGenerator` / `UINotificationFeedbackGenerator` 映射 |
| `webGet` | `Android.webGet(String, String)` | `void` | 异步(回调驱动) | 参数序 **`webGet(id, url)`**（第 1 参 id，第 2 参 URL！）：URL 过 `isAllowedWebGetUrl` 白名单 HTTPS 校验，拒绝回 `__http(id,'','blocked')`；成功回调 `__http(id, body, '')` |
| `widgetCmd` | `Android.widgetCmd()` | `String` | 同步返回 | 同步读出并删除持久化键 `widget_cmd`（一次性消费语义，空则返回 `""`） |
| `licStatus` | `Android.licStatus()` | `String` | 同步返回 | 同步返回 `LicenseGuard.statusJson(ctx)`（字段见 6.6.4 节；前端 `licApplyStatus` 仅在 `obj.ok` 为真时采纳） |
| `licActivate` | `Android.licActivate(String)` | `void` | 异步(回调驱动) | `licActivate(cardKey)`：卡密激活异步入口（先本地卡密格式/VIN/环境校验，再 POST `/api/auth/activate`），结果回调 `window.__licCb(...)` |
| `licRenew` | `Android.licRenew()` | `void` | 异步(回调驱动) | 授权续期异步入口（POST `/api/auth/renew`），结果回调 `window.__licCb` |
| `licUnbind` | `Android.licUnbind(String)` | `void` | 异步(回调驱动) | `licUnbind(cardKeyOrArg)`（1 个 String 参数）：解绑本机授权（POST `/api/auth/unbind`），成功清本地票据回 `action:'unbind'` |
| `licRestore` | `Android.licRestore()` | `void` | 异步(回调驱动) | 凭 `deviceId + VIN` 从云端恢复已购授权（POST `/api/auth/restore`；前端未激活且 VIN 满 17 位时自动调用，**15 秒节流**） |

### 2.4 `window.Car3d` 全部 29 个方法（28 核心 + `homeScrollInfo`）

| 方法名 | JS 调用签名 | 返回类型 | 同步性 | iOS 实现与参数语义 |
|---|---|---|---|---|
| `getOrbitAngles` | `Car3d.getOrbitAngles()` | `String` | 同步返回(热缓存/prompt) | 返回当前相机轨道角字符串（供前端回显或同步视角） |
| `isReady` | `Car3d.isReady()` | `boolean` | 同步返回(热缓存/prompt) | 3D 引擎与车模是否加载就绪（首帧就绪后原生另发 `window.__car3dNativeReady()`） |
| `isAnimating` | `Car3d.isAnimating()` | `boolean` | 同步返回(热缓存/prompt) | 是否正在播开场/车身动作动画（intro 运行时必为 true；**出场动画期间禁止进入空闲休眠暂停**，t68 防半路冻死） |
| `orbitDrag` | `Car3d.orbitDrag(double, double)` | `void` | 异步(原生即时处理) | `orbitDrag(dx, dy)`：360° 拖拽旋转增量 |
| `orbitEnd` | `Car3d.orbitEnd()` | `void` | 异步(原生即时处理) | 结束拖拽手势，恢复惯性/阻尼衰减 |
| `orbitStart` | `Car3d.orbitStart()` | `void` | 异步(原生即时处理) | 开始拖拽手势，打断当前视角插值 |
| `pinchZoom` | `Car3d.pinchZoom(double)` | `void` | 异步(原生即时处理) | `pinchZoom(scaleDelta)`：双指缩放相机距离/FOV 插值 |
| `ping` | `Car3d.ping()` | `void` | 异步(原生即时处理) | 3D 存活探测（passKeys 不唤醒渲染） |
| `playAct` | `Car3d.playAct(String)` | `void` | 异步(原生即时处理) | `playAct(key)`：播放车身/灯光动作（17 个原生支持键见 8.5 节；`ac-on/ac-off` 由前端 `__xrPlayAct` 拦截转为 `setAc`） |
| `playIntro` | `Car3d.playIntro(String)` | `void` | 异步(原生即时处理) | `playIntro(key)`：播放 9 套开场动画之一（key 见 8.4 节；特殊键 `'exit'` 走离场；触发后前端 `introGateUntil = now + 11500ms`） |
| `setAc` | `Car3d.setAc(boolean, double)` | `void` | 异步(原生即时处理) | `setAc(on, temp)`：座舱空调气流开关与温度（16–30°C 冷暖蓝→橙粒子） |
| `setBackdropBlur` | `Car3d.setBackdropBlur(boolean, double)` | `void` | 异步(原生即时处理) | `setBackdropBlur(enabled, param)`：原生弹窗背景高斯模糊开关与参数；`enabled=false` 亦触发关闭矩形 |
| `setBody` | `Car3d.setBody(String, boolean)` | `void` | 异步(原生即时处理) | `setBody(bodyKey, open)`：控制车身部件开合（`bodyOpen` 键 `trunk/sunroof/door` 等，驱动 `Trunk_Body` 与四门/天窗节点） |
| `setCtrlMode` | `Car3d.setCtrlMode(String)` | `void` | 异步(原生即时处理) | `setCtrlMode(mode)`：车身/座舱模式切换；切换时前端包装会先将视图 alpha 归零并等 `presentSeq` 新帧再恢复，**iOS 必须保证该窗口内 CADisplayLink 连续出新帧，禁止 idle 休眠造成永久 alpha=0** |
| `setModalBlurRect` | `Car3d.setModalBlurRect(double, double, double, double, double, boolean)` | `void` | 异步(原生即时处理) | `setModalBlurRect(left, top, w, h, radius, enabled)`（单位 **CSS px = iOS pt**）：设置原生磨砂模糊区域矩形与圆角；关闭传 `(0,0,0,0,0,false)` |
| `setPaint` | `Car3d.setPaint(String, boolean)` | `void` | 异步(原生即时处理) | `setPaint(hex, isCustom)`：按 hex 查 18 款 `paintRecipe`（旧色先经 `paIntMigrate` 迁移）应用金属漆参数 |
| `setPaused` | `Car3d.setPaused(boolean)` | `void` | 异步(原生即时处理) | `setPaused(paused)`：暂停或恢复渲染循环（由 `__xrPauseAll`/`__xrResumeAll` 联动） |
| `setPitch` | `Car3d.setPitch(double)` | `void` | 异步(原生即时处理) | `setPitch(rad)`：设置相机俯仰角 |
| `setRect` | `Car3d.setRect(double, double, double, double, boolean)` | `void` | 异步(原生即时处理) | `setRect(x, y, w, h, enabled)`（单位 CSS px）：设置原生 3D Surface 在屏幕上的显示区域与可见性；iOS 调整底层 Filament 容器 UIView frame 与相机 aspect/viewport；首页与车控页共用同一原生 3D 层 |
| `setScene` | `Car3d.setScene(String)` | `void` | 异步(原生即时处理) | `setScene(sceneKey)`：切换 23 个场景定义之一（7 个首页主展台见第 10 章）；切到 `nightShadow` 时置 `dynScene=true` 持续驱动行驶动画不休眠 |
| `setState` | `Car3d.setState(String)` | `void` | 异步(原生即时处理) | `setState(keyOrJson)`：下发车辆状态/场景状态字符串联动车身灯光/门盖状态 |
| `setThemeLight` | `Car3d.setThemeLight(boolean)` | `void` | 异步(原生即时处理) | `setThemeLight(light)`：切换 3D 场景明/暗主题光照与背景色（`LITE_BG` / `DARK_BG`） |
| `setTrim` | `Car3d.setTrim(String)` | `void` | 异步(原生即时处理) | `setTrim(trimKey)`：切换 11 套内饰配色之一（`INTERIOR_KEYS`，见 8.7 节） |
| `setTyreGlow` | `Car3d.setTyreGlow(boolean, boolean, boolean, boolean, boolean)` | `void` | 异步(原生即时处理) | `setTyreGlow(b1,b2,b3,b4,simMode)`：**前 4 参**写入 `tyreWarn[0..3]`（四轮胎压告警发光布尔数组），**第 5 参**写入 `tyreSimMode`（模拟演示模式），随后调 `updateTyreGlowAnim(0.5f, 0f)` 驱动呼吸渐变（详见 8.8.3） |
| `setView` | `Car3d.setView(String)` | `void` | 异步(原生即时处理) | `setView(viewKey)`：平滑插值切换到 11 个 `VIEWS` 预设镜头之一 |
| `setViewInstant` | `Car3d.setViewInstant(String)` | `void` | 异步(原生即时处理) | `setViewInstant(viewKey)`：瞬间切换镜头预设（用于初始化与 `__car3dNativeReady` 恢复） |
| `setYaw` | `Car3d.setYaw(double, boolean)` | `void` | 异步(原生即时处理) | `setYaw(yaw, animated)`：设置相机偏航角与是否动画过渡 |
| `toggleAllBody` | `Car3d.toggleAllBody()` | `void` | 异步(原生即时处理) | 一键全开/全关车身开合件演示动作（前端 holdMap 保活 5200ms） |
| `homeScrollInfo` | `Car3d.homeScrollInfo(boolean, double, double)` | `void` | 异步(原生即时处理) | **第 29 个补充桥方法（计划文字口径 28 之外的真实接口）**：委托 `HomeScrollProxy.onJsInfo(...)`，把首页滚动信息同步给原生层；列入完整桥清单与 shim 实现，passKeys 不唤醒渲染 |

### 2.5 `window.GlassNav` 全部 8 个方法

| 方法名 | JS 调用签名 | 返回类型 | 同步性 | iOS 实现说明 |
|---|---|---|---|---|
| `onDirty` | `GlassNav.onDirty()` | `void` | 异步(post 主线程) | 标记原生底部导航栏样式/徽标需要重绘（post 主线程） |
| `onKeyboard` | `GlassNav.onKeyboard(int)` | `void` | 异步(post 主线程) | `onKeyboard(height)`：前端键盘高度/显隐通知（关闭授权弹窗时前端主动传 0），用于原生导航栏避让 |
| `onPlusIcon` | `GlassNav.onPlusIcon(String)` | `void` | 异步(post 主线程) | `onPlusIcon(iconKey)`：切换底栏中央「+」按钮图标状态 |
| `onScroll` | `GlassNav.onScroll()` | `void` | 异步(post 主线程) | 通知底栏页面滚动状态（原生实现内 **130ms 节流** post 主线程） |
| `onTab` | `GlassNav.onTab(String)` | `void` | 异步(post 主线程) | `onTab(tabKey)`：通知原生底栏当前选中 tab（原生据此高亮并联动 3D 模式） |
| `onTheme` | `GlassNav.onTheme(int)` | `void` | 异步(post 主线程) | `onTheme(themeFlag)`：通知底栏深/浅色主题（int 标志） |
| `onVisible` | `GlassNav.onVisible(int)` | `void` | 异步(post 主线程) | `onVisible(visible)`：控制原生底栏显示/隐藏（1/0） |
| `tabGeom` | `GlassNav.tabGeom()` | `String` | 同步返回 | 同步返回 `GlassBar.tabGeomCache` 字符串（底栏各 tab 几何信息 JSON 缓存，供前端气泡/锚点定位；iOS 在底栏布局完成后刷新该缓存字符串） |

### 2.6 `window.ModalGlass` 2 个方法与弹窗磨砂回调（字节级确认）

实现类：`D:\RSTAR\apk_full\smali\com\doubao\xingrui\ModalGlassHelper.smali`，通过 `install(Activity, WebView)` 注入 `window.ModalGlass`。

| 方法名 | JS 调用签名 | 返回类型 | 同步性 | 精确行为 |
|---|---|---|---|---|
| `capture` | `capture(boolean)` | `void` | 异步 | `capture(light)`：置静态 `MODAL_OPEN = true`、`currentLight = light`；`seq = genSeq.incrementAndGet()`；post 主线程任务（`ModalGlassHelper$1`）截取当前画面与车模区域合成基准图 `baseSnap`，压缩为 JPEG Base64（前缀 `data:image/jpeg;base64,`），回调 JS `__rstarApplyGlass`。 |
| `setModalOpen` | `setModalOpen(boolean, boolean)` | `void` | 异步 | `setModalOpen(open, light)`：第 1 参写入 `MODAL_OPEN`，第 2 参写入 `currentLight`；当 `open == false` 时**递增 `genSeq`**（立即作废所有在途截图回调），并在 `synchronized(snapLock)` 内对缓存 `baseSnap.recycle()` 并置空（释放内存、防止关闭弹窗后旧磨砂图残留）。 |

- **3D 场景帧回传入口**：`ModalGlassHelper.onCarSceneSnapshot(Bitmap bmp, int x, int y, int w, int h, boolean light)`：**仅当 `MODAL_OPEN == true`、bitmap 非空未回收且 `w > 16 && h > 16`（`0x10`）** 时进入 `refreshCarRegionInternal` 合成；否则直接忽略。
- **原生 → JS 回调字符串精确模板**（`ModalGlassHelper$5.run()` 拼接）：

```javascript
window.__rstarApplyGlass && window.__rstarApplyGlass('<dataUrl>', <winWdp>, <winHdp>, <webOffXdp>, <webOffYdp>);
```
  4 个数值单位均为 **dp / CSS px**（窗口宽、窗口高、WebView 相对窗口 X/Y 偏移）。
- **防过期丢弃规则（反直觉细节，必须照写）**：仅当 **`seq != genSeq.get()` 且 `dataUrl.length() > 0`** 时直接 `return` 丢弃；**若 `dataUrl` 为空串，即使 `seq` 已过期也照常发送回调**——这是原生通知前端「清除 CSS 玻璃背景图」的专用信号，iOS 关闭弹窗时若不发空串清理，前端会残留旧 `--rstar-glass-img`！
- **iOS 实现**：优先用 Filament 当前帧离屏/像素缓冲（或最近一帧 `CAMetalLayer` 内容快照）+ 原生 UI 合成 JPEG，避免 `drawHierarchy` 对 Metal 层截出黑屏；若 Metal 直接截图受限，直接从 Filament 渲染器离屏 Texture 读回 RGBA 生成 UIImage 最稳（t75/t79 重点验证，不可返回 1×1 纯色假图糊弄）。

### 2.7 极验独立页 `window.JSInterface.gt4Notify(String)`

| 方法名 | JS 调用签名 | 返回类型 | 同步性 | 精确行为 |
|---|---|---|---|---|
| `gt4Notify` | `gt4Notify(jsonString)` | `void` | 异步（主线程分发） | 解析 JSON 的 `type` 字段：`"result"`（取 `data` 的 `lot_number, captcha_output, pass_token, gen_time` 并关闭）、`"get"`（执行 `try{jsBridge.callback('showBox')}catch(e){}` 展示滑块）、`"close"`（err `"已取消验证"` 关闭）、`"fail"`（**仅打日志 `"captcha fail, retry"`，不关闭**，允许用户重滑）、`"error"`（err `"验证失败"` 关闭）。详见 5.4 节。 |

---

## 3. 原生 → JS 回调契约全表（iOS 统一在主线程 `evaluateJavaScript`）

> **通用安全规则**：所有传给 JS 的动态字符串（错误信息、车牌、token、body、error）必须经 JS 字符串安全转义。推荐 Swift 辅助函数 `jsStr(_ s: String) -> String` 用 `JSONSerialization` 序列化 `[s]` 得到数组字面量再截取内部双引号字符串（或严格转义 `\` `'` `\n` `\r` `\u2028` `\u2029`），用 `'...'` 包裹传入，防止接口返回含引号/换行导致 JS 语法错误。

### 3.1 `window.__gwResult(type, obj)`（网关/车控/行程统一回调）

| `type` | `obj` 字段全集 | 前端消费判据与行为（iOS 组装字段时严格对齐） |
|---|---|---|
| `"status"` | `ok, data, _ng, http, ngHttp, ngCode, ngVeh, ngDiag, error, ngMeta, tyreN, code, plate, vin, ngToken, ngRaw, brandCode, tspPlatform, tspHost, series, vehModel/modelName, vehModelCode/modelCode, vehColor/colorName, vehColorCode/colorCode, vehEngine/engineType` | ① `obj.ok && obj.data && (obj.data.code==='1000'||'0'||'200')` → `render(obj.data.data)` 更新 `LAST`；② `obj.data.code==='1402'` → `tokenBad()`；③ `NOT_LICENSED / VIN_MISMATCH / EXPIRED`（在 `data.code` 或 `data.err`）→ `licRefresh()` 与 `__licOpenDlg(...)`；④ 失败且 `obj._ng && CFG.ngw==='1'` → 自动重调 `Android.ngRefresh()`；⑤ `tyreN` 为 4 个非空胎压计数；`series` 缺省 `"FS11-A1(20TD-7DCT)"` |
| `"ctrl"` | `ok, code, desc, msg, status, http, serviceId, command, host, raw, vin, _ng` | 业务成功码兼容 `'1000','0','-303','-305'`；解析 `data.sessionId`；`code/desc/msg` 用于 toast |
| `"trip"` | `ok, http, data, error` | `data.code=='0'` 成功；失败文案「行车日志获取失败」 |
| `"track"` | `ok, http, data, error, tid, vin` | 轨迹结果，`tid` 为行程 ID |
| `"cmd"` | `{ok, data}` | 通用命令回执 |

- `status` 的 `obj.data` 必须是吉利原始响应对象 `{"code":"1000","msg":"...","data":{"vehicleStatus":{...}}}`，前端调 `render(obj.data.data)` 读 `vehicleStatus`。

### 3.2 `window.__http('<id>', '<body>', '<err>')`（`webGet` 结果回调）

- 模板：`window.__http('<id>','<body转义>','<err转义>')`。前端用 `'g'+序号` 作 id 存 pending 表，回调删表项后执行 `cb(body||'', err||'')`。
- 原生请求头：`User-Agent: Mozilla/5.0 (Linux; Android 7.1.1; wv) AppleWebKit/537.36 Chrome/62.0 Mobile Safari/537.36`，`Accept: */*`。白名单拒绝回 `__http(id,'','blocked')`。

### 3.3 `window.__loginResult(type, msg)`（登录状态回调）

| `type` | 原生发出的精确格式 | 前端实际处理逻辑（t75/t76 必须配合） |
|---|---|---|
| `'ok'` | `window.__loginResult&&window.__loginResult('ok','<ngToken>|');`（第 2 参为 `ngToken + "|"`） | 恢复登录按钮「登录并连接」→ 清 localStorage `xr_guest`、`XR_GUEST=false` → **立即同步执行 `CFG = JSON.parse(Android['cfg']())` 重读配置**（**iOS 必须先写 UserDefaults 再回调**）→ `licBindDlg(); licRefresh();` → 保存 `phone` 到 localStorage → 隐藏 `tokbar` |
| `'sms'` | 成功严格为 `'已发送'`；失败 `'发送失败：'+clipS(raw,200)` | **仅当第 2 参严格等于 `'已发送'`** 才启动 60s 倒计时（按钮 `60s`…归零恢复「重新获取」）并提示「验证码已发出，请查收短信」；否则显示失败原因 |
| `'captcha'` | `__loginResult('captcha', '<err 为空则"验证失败">')` | 恢复登录按钮，显示 `msg || '验证未通过'` 并 toast |
| `'err'` | 如 `'请使用账号密码登录'` | 登录失败错误提示 |

### 3.4 `window.__licCb(jsonOrObj)`（卡密授权回调）与 17 个错误码文案

- 入参字段：`action`（`activate/renew/unbind/restore/status`）、`ok`、`silent`、`code||err`、`cleared`。
- `ok` 时：`unbind` → toast「已解绑本机 · 当前回到模拟演示模式」+ `licRefresh()` + `__licCloseDlg()`；其它 `silent` 只 `licRefresh()`，非 `silent` toast（renew 为「授权已续期」，否则「授权已激活 · 已切换到真实模式」），`activate/restore` 关弹窗且 `licIsOk()` 时 `setSimMode(false)`。
- 失败时：`licRefresh()`，文案取 `LIC_CODE_MSG[code] || ('操作失败（'+code+'）')`；`silent` 且有 `cleared` 时 toast，`!silent` 时 `licSetErr` + toast。
- **节流与超时真实数值**：前端激活/解绑超时保护与自动 `licRestore()` 节流间隔 `0x3a98` **均为 15000ms（15 秒）**（非 30 秒）。

**`LIC_CODE_MSG` 17 个错误码与中文文案（`app.js` 原文提取）**：

| `code` | 前端提示文案 |
|---|---|
| `NOT_LICENSED` | 当前功能需要激活授权 |
| `INVALID_CARD` | 卡密格式不正确，应为 RSTAR-XXXX-XXXX-XXXX-XXXX |
| `INVALID_VIN` | 当前车辆 VIN 无效，请先登录车主账号并同步车辆 |
| `NETWORK` | 无法连接授权服务器，请检查网络后重试 |
| `CARD_NOT_FOUND` | 卡密不存在，请核对后重试 |
| `CARD_REVOKED` | 该卡密已被吊销，无法使用 |
| `CARD_STATUS` | 本机授权已失效，请重新激活卡密 |
| `VIN_MISMATCH` | 该卡密已绑定其他车辆（一车一码），无法在本车使用 |
| `MAX_DEVICES` | 授权设备数已达上限，请先在旧设备上解绑本机 |
| `DEVICE_COOLDOWN` | 本机授权状态已变更，请重新激活卡密 |
| `TICKET_EXPIRED` | 授权已失效，请重新激活 |
| `TICKET_INVALID` | 票据无效，请重新激活 |
| `ENV_INVALID` | 运行环境校验异常，请在官方版本中使用 |
| `NOT_BOUND` | 本机授权已解除，请重新激活卡密 |
| `TICKET_REVOKED` | 授权已失效，请重新激活卡密 |
| `NO_TICKET` | 本机尚未激活授权 |
| `SERVER_ERROR` | 授权服务器暂时不可用，请稍后重试 |

### 3.5 弹窗磨砂玻璃「双兜底」铁律（用户多次投诉磨砂消失，iOS 必须同时做）

1. **兜底一（CSS 玻璃背景截图链）**：前端仅当 `dataUrl` 非空**且 `dataUrl.length > 20`** 时才写入 CSS 变量 `--rstar-glass-img` / `--mg-w` / `--mg-h` 并加 `rstar-glass-ready` class。iOS `ModalGlass.capture` 与 `ModalBlurOverlay` 必须在弹窗打开期间持续供给真实车模背景合成 JPEG dataURL，不能只回调空串或固定纯色假图；弹窗关闭时发送一次空串清理 CSS。
2. **兜底二（原生实时毛玻璃层）**：在 **`底层 Filament Metal 3D 视图` → `UIVisualEffectView 原生磨砂层（ModalBlurOverlay）` → `透明 WKWebView`** 层级中，按 `setModalBlurRect(left,top,w,h,radius,enabled)` 与 `setBackdropBlur` 摆放原生毛玻璃圆角裁切层（`UIVisualEffectView` + `cornerRadius` + 细高光边框），随 `currentLight` 切换浅深材质。
3. **切场景无白闪**：切场景/切模式时**保留上一帧有效磨砂背景直到新截图合成完成再原子替换**，切勿先隐藏磨砂层再等新图；`setModalOpen(false)` 或 `setModalBlurRect(0,0,0,0,0,false)` 时原生磨砂层同步隐藏。

### 3.6 其它全部原生 → JS 回调与生命周期钩子

| 回调 / 调用目标 | 触发时机 | 精确参数格式与单位（iOS 易错点标注） |
|---|---|---|
| `window.__car3dNativeReady()` | 3D 加载完成且**首帧成功渲染后** | 无参。前端执行 `pushNativeSaved()` 重推 `setPaint/setTrim/setScene/setYaw/setViewInstant`。若首帧早于页面 JS 就绪，需补发一次（加 `window.__car3dNativeReady &&` 守卫） |
| `window.__kbInset(<h>, <bool>)` | 软键盘弹出/收起 | **第 1 参传物理像素 `px = Int(round(高度pt * UIScreen.main.scale))`**！前端内部 `Math.round(h/(window.devicePixelRatio||2.5))` 换算 CSS px；直接传 pt 会在 3x 屏少算 3 倍。第 2 参布尔值 |
| `window.__onSysTheme()` | 系统深浅色变化（`traitCollectionDidChange`）与 `onResume` | 无参 |
| `window.__xrPauseAll()` | `onPause`（iOS 进入后台） | 前端暂停视频并调 `Car3d.setPaused(true)` |
| `window.__xrResumeAll(); window.__onSysTheme();` | `onResume`（iOS 回前台） | 顺序执行 |
| `__xrKeepTick()` 兼容 | 保活心跳 | iOS 兼容轻量空实现/守卫调用即可（前端自身调度内部 tick） |
| `window.__avatarRaw('data:image/jpeg;base64,...')` | `pickAvatar` 完成 | 带前缀 JPEG base64，前端弹 `#avCrop` 裁剪 |
| `window.__plateSaved('<车牌>')` | `askPlate` 确认车牌 | 车牌字符串 |
| `window.__bindCar(...)` | 绑车/选车流程需要原生主动同步时 | 按参数 JSON 传值并加存在性守卫 |
| `__onBack` 返回查询 | 返回手势/导航返回 | 执行 `(window.__onBack && window.__onBack())?'true':'false'`，返回 `'true'` 表示前端已消费，原生不退出页面 |

> **关于 `window.__nhs` 的取证结论（t73.detail 点名核查）**：在全部 `apk_full/**/*.smali` 中搜索字面量 `__nhs` **命中数为 0**，它不是原生→JS 回调，而是前端 JS 内部函数/标识。iOS 原生**不需要主动调用 `__nhs`**，不覆盖该属性即可。


---

## 4. 吉利云端接口：Ngw 签名、CA 阿里云网关签名、登录与极验

### 4.1 Ngw 签名算法（`Ngw.smali`，HmacSHA256）

#### 4.1.1 参与签名的 **21 个**小写 Header 白名单（`<clinit>` 逐字节确认，共 19 个 `x-` 键 + 2 个标准头）

```text
x-tenant-id, x-sales-platform, x-app-id, x-api-signature-nonce, x-timestamp,
x-api-signature-version, x-project-id, authorization, accept-language, x-device-id,
x-platform, x-app-version, x-ota-version, x-device-brand, x-device-model,
x-device-os-version, x-vehicle-identifier, x-vehicle-model, x-vehicle-brand,
x-vehicle-series, x-tsp-platform
```

> 注意：**包含 `x-vehicle-model`**，共 21 个。其它头（如 `content-type`、`Cookie`）**不参与** Ngw 签名。Header 查找时必须做**大小写不敏感归一化**（iOS 把 headers 字典统一转成小写键再查值）。

#### 4.1.2 StringToSign 拼接步骤（5 段顺序，前 4 段每段末尾带 `\n`，第 5 段末尾无换行）

1. **Header 段**：从请求头中挑出上述 21 个白名单键里**值非 null 且非空串**的项，按 **header key（小写）字典序升序排序**，拼成 `lowercaseKey + ":" + value + "\n"` 逐行追加（冒号后**无空格**）。
2. **Query 段**：若 URL 含 `?` 且 `?` 后非空：按 `&` 切分；每项按第一个 `=` 拆成 key 和 value（无 `=` 则 value 为空串）；对 **value** 依次做三个字符串替换：`.replace("*", "%2A")` → `.replace("%2F", "/")`（若原文是大写或小写 `%2f` 需留意 Java 大小写敏感原样为 `%2F`）→ `.replace("%3F", "?")`；然后拼成 `key + "=" + 处理后value`，全部项**按字符串字典序排序**后用 `&` 连接，**末尾补一个 `\n`**。若 URL 无 query 或 query 为空，Query 段为空串（不加多余空行 —— 由基准测试向量 `?target=new&latest=` 得到 `latest=&target=new\n` 可证：`target=new&latest=` 切分后排序为 `latest=`、`target=new`）。
3. **Body 段**：若请求 body 非 null 且非空字节数组，追加 `Base64_NO_WRAP( MD5( bodyUTF8Bytes ) ) + "\n"`（标准 Base64 不换行、带 `=` 填充）；body 为空则不追加此段（**不留空行**）。
4. **Method 段**：`HTTP_METHOD_UPPERCASE + "\n"`（如 `GET\n` 或 `POST\n`）。
5. **Path 段**：从完整 URL 中取 **最后一个 `.com` 之后**的子串（`substring(lastIndexOf(".com") + 4)`，对非 `.com` 域名兜底取 path），再截掉第一个 `?` 及其后内容（`substringBefore('?')`），得到纯路径（如 `/ms-vehicle-status/api/v2.0/vehicle/status/latest`）。**末尾不加换行**。

- **密钥与摘要**：HmacSHA256，key 为 ASCII 字节：`e70024ed24bda3cbd4a6295ed3fac5aa`；输出 **标准 Base64**（`Base64.NO_WRAP` = 不换行、保留 `=`，44 字符）写入 HTTP 请求头 **`x-signature`**。StringToSign 统一按 **UTF-8** 编码。
  > **命名勘误（重要）**：`plan.json` 中 t73.detail 文案写的是「`x-api-signature` HMAC/MD5 签名算法」，经全局扫描 `apk_full` 下全部 `.smali` 文件，字符串字面量 `"x-api-signature"` **命中数为 0**，而 `"x-signature"` 在 `Ngw.smali`（6 处）与 `DkNet.smali` 中实际用于写签名请求头。因此真实请求头名是 **`x-signature`**（`x-api-signature-version: 2.1` 是签名算法版本头，不是装签名摘要的头！）。

#### 4.1.3 已实算通过的 Swift 单测基准向量（t76 `GeelySignTests` 直接硬编码断言）

- **Ngw 签名测试向量**：
  - 输入 `method`：`GET`
  - 输入 `url`：`https://gric-g-api.geely.com/ms-vehicle-status/api/v2.0/vehicle/status/latest?target=new&latest=`
  - 输入 `headers`（JSON）：`{"x-app-id": "GEELYCNCH001M0001", "x-tenant-id": "GEELY", "x-timestamp": "1700000000000", "x-api-signature-nonce": "00000000-1111-2222-3333-444444444444", "x-api-signature-version": "2.1", "authorization": "TEST_NG_TOKEN", "content-type": "application/json; charset=UTF-8"}`
  - 预期 `stringToSign`（逐字节，末尾无换行）：

```text
authorization:TEST_NG_TOKEN
x-api-signature-nonce:00000000-1111-2222-3333-444444444444
x-api-signature-version:2.1
x-app-id:GEELYCNCH001M0001
x-tenant-id:GEELY
x-timestamp:1700000000000
latest=&target=new
GET
/ms-vehicle-status/api/v2.0/vehicle/status/latest
```

  - `stringToSign` UTF-8 hex（末尾 16 字节核对）：`6c652f7374617475732f6c6174657374`（完整 hex 见 `spec_data/test_vectors.json`）
  - 预期 `x-signature` Base64：**`unoWwdcMrC6O/3v2+bUgdvcxgPxFfX5nehPKhPt6eY8=`**

> 从该向量可直接验证排序与 query 规则：输入 headers 里混了一个 `content-type`，StringToSign 里**没有它**（白名单过滤生效）；URL query 原顺序是 `target=new&latest=`，StringToSign 第 6 行是 `latest=&target=new`（query 排序生效）；5 行 header 后紧跟 query 行、再 `GET`、再纯 path，无 body 段、末尾无换行。

### 4.2 Ngw 请求头、VIN 加密与车云接口路径

#### 4.2.1 Ngw 固定/动态请求头（`signHeaders`）

| Header | 值 |
|---|---|
| `authorization` | **直接放 `ngToken` 原串**（**不加 `Bearer ` 前缀**！） |
| `x-app-id` | `GEELYCNCH001M0001` |
| `x-app-version` | `3.56.0` |
| `x-api-signature-version` | `2.1` |
| `x-api-signature-nonce` | UUID 字符串（每次请求生成） |
| `x-platform` | **`Android`（iOS 必须保持 `Android` 不要改成 `iOS`，否则签名白名单指纹或后端渠道校验不一致）** |
| `x-sales-platform` | `GEELY` |
| `x-tenant-id` | `GEELY` |
| `x-tsp-platform` | `3`（Ngw 网关值为 `3`，注意与 CA 网关的 `2` 区分） |
| `x-timestamp` | 当前 Unix 毫秒字符串（如 `1700000000000`） |
| `x-device-id` | 本机持久设备 ID（32 位 UUID 等） |
| `x-device-brand` / `x-device-model` / `x-device-os-version` / `x-ota-version` | 按 Android 指纹构造（iOS 建议与 CA 保持一致的固定伪装 `huawei` / `BRA-AL00` / `Android 12 (API 32)` 或沿用 Ngw 固定默认值，保持一致性即可） |
| `Content-Type` | `application/json; charset=UTF-8`（不参与签名） |
| `Cookie` | 如有 `txCookie` 按需带（不参与 Ngw 签名） |

#### 4.2.2 车辆加密参数头（`ctrlHeaders` / 需要绑定车辆的请求）

- `x-vehicle-identifier`：对 VIN 做 **AES-128/CBC/PKCS5Padding**，key = ASCII `2cd8bafdd1c4789a`（16 字节），IV = ASCII `765a61ce8a29a2e1`（16 字节），输出 **Base64_NO_WRAP**（保留 `=`，去掉换行）。
  - **VIN 校验正则**：`^[A-Za-z0-9]{17}$`；车牌校验正则：`^[\u4e00-\u9fa5][A-Z][A-Z0-9]{5,6}$`（`Ngw.<clinit>` 原文）。
  - **Swift 实现提示**：CryptoKit 不支持 AES-CBC，需引入 `CommonCrypto`（`CCCryptor`：`kCCAlgorithmAES`、`kCCOptionPKCS7Padding`、16B IV，iOS 原生系统库无需第三方 Pod），或手写 AES-CBC。输出 `Data.base64EncodedString()` 本身就不含换行（`options: []`）。
- `x-vehicle-series`：`Base64_NO_WRAP(series 字符串 UTF-8)`，`series` 默认取配置或 `"FS11-A1"`（`cfg.series` 默认 `"FS11-A1(20TD-7DCT)"`）。
- `x-vehicle-brand`：默认 `"GEELY"`。
- 以上 3 个头都在 21 键签名白名单内（`x-vehicle-identifier`、`x-vehicle-brand`、`x-vehicle-series`），**必须先放入 headers 再做 Ngw 签名**，否则服务端验签失败！

**VIN AES-CBC 测试向量（已 Node 实算通过，t76 单测直接断言）**：

- 明文 VIN：`L6T7854Z8PD123456`
- key (ASCII)：`2cd8bafdd1c4789a`；IV (ASCII)：`765a61ce8a29a2e1`；模式：AES/CBC/PKCS5Padding
- 预期 Base64：**`IRy+PnpMhJXjjzfCKV/h483qtACqPPTZ0QoqAdUQ8Rw=`**

  （向量完整字段备查：`{"vin": "L6T7854Z8PD123456", "keyAscii": "2cd8bafdd1c4789a", "ivAscii": "765a61ce8a29a2e1", "expectedBase64NoWrap": "IRy+PnpMhJXjjzfCKV/h483qtACqPPTZ0QoqAdUQ8Rw="}`）

#### 4.2.3 车云接口路径与 Host

| 业务 | Method / URL | Body / 参数与说明 |
|---|---|---|
| **用 `accessCode` 换 Ngw token** | `POST https://gric-api.geely.com/ms-midground-user/api/v1.0/user/auth/get/token` | JSON body：`{"authCode": accessCode, "identityType": "1"}`（走 Ngw 签名）。取响应 `data.accessToken` 存为 `ngToken` |
| **收藏/绑定车辆列表** | `GET https://gric-api.geely.com/ms-vehicle-core/api/v1.0/vehicle/favorite-vehicles` | Ngw 签名；返回车辆 `vin, plate/no, series, modelName, colorName...`，成功后写本地 `vin, vehModel, vehModelCode, vehColor, vehColorCode, vehEngine, plate, series` 等 |
| **车况查询** | `GET https://gric-g-api.geely.com/ms-vehicle-status/api/v2.0/vehicle/status/latest?latest=&target=new` | Ngw 签名 + 车辆三头；`ngStatus` 桥缓存最近一次成功响应 JSON；异常时回 `{"ok":false,"http":-3}` |
| **远程控车** | `POST <host>/ms-remote-control/api/v1.0/remoteControl/control`（`host` 默认 `https://gric-g-api.geely.com`） | Body：`{"serviceId": sid, "command": cmd, "setting": {"serviceParameters": <JSONArray 或 []>}}`；**仅当 `dur > 0` 时**在 `setting` 里加 `"operationScheduling": {"duration": dur}`。原生 `ngCtrl` 入口须先过 `LicenseGuard` 控车检查（未激活拒绝并回调 `__gwResult('ctrl', {ok:false, code:'NOT_LICENSED', ...})`） |
| **行程列表/轨迹** | `POST <tripHost>/ms-vehicle-trail/api/v1.0/journalLog/trip/listForPage` | `TRIP_HOSTS` 轮询顺序：`https://gric-hf-api.geely.com`、`https://gric-g-api.geely.com`、`https://gric-g-static.geely.com`、`https://gric-hf-static.geely.com`；body：`{"current": page, "pageSize": size, "startTime": st, "endTime": et}`；响应 `code == '0'` 判成功 |

> **前置授权门禁**：`ngStatus` / `ngRefresh` / `ngInfo` / `ngVehicles` 相关调用在 Android 侧会先检查 `requireFeat("status")`；`ngCtrl` 检查 `requireFeat("ctrl")`（或 `isCtrlAllowed()`）；行程检查 `trip` 权限。iOS 在对应桥入口调用 `LicenseGuard.requireFeat` 并在拒绝时按 `denyFeat` 格式回包，保证授权弹窗能正常被前端拉起。

### 4.3 CA 阿里云网关签名（`MainActivity.caCall` 与 `gwValidate`）

#### 4.3.1 `caCall` 方法签名与 StringToSign 规则

- smali 方法签名：`private caCall(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;ZLjava/lang/String;)Ljava/lang/String;` —— 5 个参数依次为：`(method, path, queryOrParams, addCaSignHeaders: boolean, body)`。
- **固定参数**：
  - `host` = `https://geely-user-api.geely.com`
  - HmacSHA256 key（ASCII）= **`nLTrIjIPmri2h3eijwsz9QkR4a5Vdw6q`**，输出 **Base64_NO_WRAP(flags=2，带 `=`)** 放入 `x-ca-signature`
  - `Content-Type` / `accept` = `application/json; charset=utf-8`（小写 utf-8，注意与 Ngw 的大小写区别）
  - `contentMD5` = `Base64_NO_WRAP(MD5(body.getBytes("UTF-8")))`（无 body 时对空字节数组求 MD5 的 Base64，即 `1B2M2Y8AsgTpgAmY7PhCfg==`）
  - `nonce`：每次生成随机字符串/UUID；`ts`：当前毫秒；`dateStr`：`SimpleDateFormat("EEE, dd MMM yyyy HH:mm:ss", Locale.US)` 时区设 `GMT`，格式化结果后 **再拼接字面量 `" GMT+00:00"`**（如 `Mon, 01 Jan 2024 12:00:00 GMT+00:00` —— **这个多余后缀是 Java 代码原样拼接的怪癖，必须保留，否则日期头与服务端签名串不一致**）。
- **StringToSign 精确拼接**：
  ```text
  <METHOD大写> + "\n"
  + "application/json; charset=utf-8" + "\n"
  + contentMD5 + "\n"
  + (body 非空时 "application/json; charset=utf-8" 否则 "") + "\n"
  + dateStr + "\n"
  + (addCaSignHeaders 为 true 时:
      "x-ca-appcode:geely-app-user\nx-ca-key:204397973\nx-ca-nonce:" + nonce
      + "\nx-ca-timestamp:" + ts + "\n"   否则 "")
  + path
  + (query 非空时: "?" + 排序编码后的 query 字符串，否则 "")
  ```
  - query 参数经 `TreeMap`（按 key 字典序）排序，value 使用 Java `URLEncoder.encode(value, "UTF-8")` 编码规则（**空格编码为 `+` 而非 `%20`**，`*` 保留不编码 —— iOS 需自定义 `URLEncoder` 等价函数，不要用系统 `urlQueryAllowed` 直接替）。

#### 4.3.2 `caCall` 完整请求头（逐字提取自 `MainActivity.smali` 的 `caCall` 字节码）

> **重要**：这套头伪装成**华为渠道 Android 客户端**，吉利账号网关靠这些头做风控识别。iOS **必须原样照抄固定伪装值**（不要改成 `iPhone` / `iOS` / `3.56.0` 去破坏风控指纹）：

| Header | 精确值 / 来源 | 备注 |
|---|---|---|
| `accept` | `application/json; charset=utf-8` | 固定 |
| `content-type` | `application/json; charset=utf-8` | 固定 |
| `content-md5` | Base64_NO_WRAP(MD5(body)) | 参与签名 |
| `date` | `EEE, dd MMM yyyy HH:mm:ss` (GMT) + ` GMT+00:00` | 参与签名 |
| `x-ca-appcode` | `geely-app-user` | 参与签名头 |
| `x-ca-key` | `204397973` | 参与签名头 |
| `x-ca-nonce` | 动态 nonce | 参与签名头 |
| `x-ca-timestamp` | 动态毫秒 | 参与签名头 |
| `x-ca-signature` | Base64(HmacSHA256(StringToSign)) | HMAC key 见上 |
| `x-ca-signature-headers` | `x-ca-appcode,x-ca-key,x-ca-nonce,x-ca-timestamp` | 固定 |
| `ca_version` | `1` | 固定 |
| `tenantid` | `569001401001` | 固定 |
| `deviceSN` / `gl_dev_id` / `imei` / `geelyDeviceId` | `<appDevSn>`（首次生成后持久化在本机的设备序列号，形如持久 UUID/随机 hex） | 同一值 |
| `platform` | `Android` | 伪装 |
| `os` | `Android` | 伪装 |
| `appVersion` | `3.56.0` | 伪装（注意下方 `x-app-version` 是 3.55.0） |
| `gl_dev_platform` | `android` | 小写伪装 |
| `gl_app_version` | `3.56.0` | 伪装 |
| `gl_app_build` | `356000106` | 固定 |
| `gl_os_version` / `osVersion` / `androidVersion` | `12` | 伪装 Android 12 |
| `user-agent` | `ALIYUN-ANDROID-UA` | 固定（不可被 WKWebView/URLSession 默认 UA 覆盖） |
| `x-tenant-id` | `GEELY` | 固定 |
| `x-platform` | `Android` | 固定 |
| `x-sales-platform` | `GEELY` | 固定 |
| `x-device-brand` / `gl_dev_brand` | `huawei` | 华为渠道伪装 |
| `x-device-model` / `gl_dev_model` | `BRA-AL00` | 华为渠道伪装 |
| `x-device-os-version` | `Android 12 (API 32)` | 伪装 |
| `x-app-version` | **`3.55.0`** | **注意是 3.55.0（非 3.56.0）** |
| `x-app-id` | `GEELYCNCH001M0001` | 固定 |
| `accept-language` | `zh_CN` | 固定 |
| `x-device-id` | `6c7da743-fbe7-4023-8adf-b6564bfd25f2` | **字节码里写死的固定 UUID，原样照抄** |
| `x-vehicle-brand` | `GEELY` | 固定 |
| `x-tsp-platform` | **`2`** | **CA 网关是 `2`（Ngw 是 `3`）** |
| `token` / `authorization` | 已登录时的账号 `token`（登录前为空串或不写） | 动态 |
| `battery` / `isCharging` | `100` / `1` | 固定 |
| `isSetProxy` / `isUsbDebug` / `isMockLocation` / `isRoot` | `false`（四个均为字符串 `"false"`） | 风控环境伪装 |
| `appSignature` | `4a25003cfda7f61bc387c182551d5681` | **固定 APK 签名 MD5 指纹（不要换成 iOS 证书指纹）** |
| `channel` | `geely_huawei_store` | 固定渠道 |
| `screenResolution` | `1080x2340` | 固定 |
| `imsi` / `wifiName` / `deviceToken` / `sweet_security_info` | `""`（空字符串） | 固定 |
| `networkType` | `WIFI` | 固定 |
| `ip` | `10.0.0.12` | 固定 |
| `wifiSignalLevel` | `0` | 固定 |
| `isLbsEnabled` | `true` | 固定 |
| `lbsLatitude` / `lbsLongitude` | `0` | 固定字符串 |
| `txcookie` | 本地 `txCookie`（无则空串） | 动态 |

#### 4.3.3 极验结果换取 `certifyId`：`gwValidate`

- URL：`POST https://geely-user-api.geely.com/api/v1/security/geeTestV4/validate`（固定 host `https://geely-user-api.geely.com`）。
- Body（JSON）：`{"lotNumber": lotNumber, "genTime": genTime, "passToken": passToken, "captchaOutput": captchaOutput}`（4 个字符串键）。`gwValidate` 内部自己按上面的 CA 算法计算 StringToSign（包含 4 个 `x-ca-` 头行与 `POST\napplication/json; charset=utf-8\n` 等前缀），请求头先调 `appHeaders()` 再覆盖 `accept/content-type/content-md5/date/x-ca-*`，并补 `tenantid:569001401001, user-agent:ALIYUN-ANDROID-UA, ca_version:1, token:<cfg token>, txcookie:<cfg txCookie>, gl_user_id:<cfg userId>, accept-encoding:identity`。
- 解析响应 `data.certifyId` 作为后续短信/密码登录接口的 `certifyId` 参数。`certifyId` 为空视为校验失败，回调 `__loginResult('captcha', ...)` 或错误提示。

### 4.4 RSA 密码加密（`rsaEncrypt`）

- 算法：`RSA/ECB/PKCS1Padding`；公钥来源：登录密码链先调 `GET /api/v1/user/account/secret?scene=login`（走 CA 网关）取 `data.publicKey`（Base64 X.509 SubjectPublicKeyInfo DER 或带 PEM 头尾字符串，需剥 `-----BEGIN PUBLIC KEY-----` 等行与空白后 Base64 解码）。
- 加密内容：明文密码 UTF-8 字节；输出 **Base64_NO_WRAP** 字符串放入登录 body 的 `password` 字段，同时 body 里还要带上服务端下发的 `publicKey` 原值字段。
- **iOS 实现**：用 Security 框架 `SecKeyCreateWithData`（`kSecAttrKeyTypeRSA`、`kSecAttrKeyClassPublic`）+ `SecKeyCreateEncryptedData(key, .rsaEncryptionPKCS1, data as CFData, &err)`。注意：不要把带 PEM 头尾的文本直接喂 `SecKeyCreateWithData`，要先转纯 DER Data；X.509 SPKI 的 DER `SecKeyCreateWithData` 可直接识别（RSA 2048 SPKI 为 294 字节 DER）。**CryptoKit 不支持 RSA**，别用错框架。

---

## 5. 登录状态机、极验 v4 与前端指令映射

### 5.1 登录三入口与 `pwdChain` 分支

| 桥调用 | 写入的内存/持久状态（`pendingPhone / pendingPwd / pendingSms`） | 下一步动作 |
|---|---|---|
| `pwLogin(account, pwd)`（参数 2 个 String） | `pendingPhone = account`, `pendingPwd = pwd`, `pendingSms = 0` | **拉起极验 Activity**（`requestCode = 0x3e9` = 1001，Intent **不带任何 extras**，`lotNumber` 等通过 `gt4-index.html?data=` URL 参数传入） |
| `smsSend(phone)` | `pendingPhone = phone`, `pendingSms = 1`, `pendingPwd = "-"`（**`"-"` 哨兵**表示发短信流程） | 拉起极验（1001） |
| `startCaptcha(arg)` | `pendingPhone = arg`, `pendingPwd = ""`（**空串**） | 拉起极验；验证成功回 `onActivityResult` 时因 `pendingPwd` 为空，走 `__loginResult('err', '请使用账号密码登录')`（现网原样行为） |
| `smsLogin(phone, code)` | `pendingPhone = phone`, `pendingSms = 2`, `pendingPwd = code` | **不弹极验**，直接后台执行 `pwdChain` 的 `sms == 2` 分支（`/useCode`） |

**`pwdChain` 分支详情（在后台线程执行，UI 回调切主线程）**：
- 公共前置（`sms != 2` 时才执行）：先用极验回调给的 4 元组 `(lotNumber, captchaOutput, passToken, genTime)` 调 `gwValidate` 得到 `certifyId`。
- **`sms == 1`（发短信）**：`caCall` → `POST /api/v1/message/sendSmsCode`，body `{"mobile": pendingPhone, "certifyId": certifyId, "scene": "login"}`。响应业务码 `code` ∈ `success / 0 / 200`（字符串不区分大小写视实现）视为成功：若响应含 `data.txCookie` 则保存 `txCookie` 到持久键，并回调 `__loginResult('sms', '已发送')`（**必须严格 `"已发送"` 三字**）；失败回调 `__loginResult('sms', '发送失败：' + clipS(raw, 200))`（截取 raw 前 200 字符）。
- **`sms == 0`（密码登录）**：
  1. `caCall` → `GET /api/v1/user/account/secret?scene=login` 取 `data.publicKey`（失败/为空报错）。
  2. `rsaEncrypt(publicKey, pendingPwd)` 得加密密码 Base64。
  3. `caCall` → `POST /api/v2/userCenter/login/usePassword`，body：`{"account": pendingPhone, "password": encPwd, "publicKey": publicKey, "certifyId": certifyId}`。失败文案：「账号或密码不正确」（或透传服务端 msg）。
- **`sms == 2`（验证码登录）**：`caCall` → `POST /api/v2/userCenter/login/useCode`，body：`{"phone": pendingPhone, "identifyCode": pendingPwd}`。
- **登录成功公共收尾（密码/验证码共用）**：
  1. 从登录响应取 `data.token`（账号 token）。
  2. 调 `caCall` → `GET /auth/accessCode?clientId=1276520006489870336` 取 `data.accessCode`。
  3. 用 `accessCode` 调 Ngw `POST https://gric-api.geely.com/ms-midground-user/api/v1.0/user/auth/get/token`（body `{"authCode":accessCode,"identityType":"1"}`）换得 `data.accessToken` 作为 `ngToken`。
  4. **按顺序写入持久配置（UserDefaults）**：`token`（账号 token）、`ngToken`、`ngw = "1"`、`oldOk = "0"`，以及从账号信息/车辆接口能拿到的 `userId`（若有）等。
  5. **主线程回调**：精确执行 `window.__loginResult && window.__loginResult('ok', '<ngToken>|');`（**`<ngToken>` 后必须紧跟 `|` 再收尾**，见 3.3 节，前端代码按此正则/字符串格式解析）。

### 5.2 `cfg()` 返回 JSON 的键与默认值

`Android.cfg()` 同步返回 JSON 字符串，包含以下键（前端 `CFG` 直接消费）：

| key | 默认值 / 来源 |
|---|---|
| `token` | UserDefaults `token` 或 `""` |
| `vin` | UserDefaults `vin` 或 `""` |
| `userId` | UserDefaults `userId` 或 `""` |
| `deviceId` | 本机持久 32 位无横线 UUID（首次生成写入，之后不变） |
| `clientId` | UserDefaults `clientId` 或 `"1276520006489870336"`（若现网为空则以登录 accessCode 用的 `1276520006489870336` 为准，iOS 默认可先返回空串由前端同步，建议填 `"1276520006489870336"`） |
| `series` | UserDefaults `series` 或 `"FS11-A1(20TD-7DCT)"` |
| `vehModel`, `vehModelCode`, `vehColor`, `vehColorCode`, `vehEngine` | 对应 UserDefaults 键或 `""` |
| `plate` | UserDefaults `plate` 或 `""` |
| `carName` | UserDefaults `carName` 或 `"星瑞"` |
| `demo` | UserDefaults `demo` 或 `"0"`（模拟演示开关字符串） |
| `ngw` | UserDefaults `ngw` 或 `"0"`（登录 Ngw 成功后设为 `"1"`） |
| `oldOk` | UserDefaults `oldOk` 或 `"1"` |
| `ngToken`, `ngLog`, `ngRaw`, `ngDiag`, `ngKeys` | 对应缓存/持久值或 `""`（`ngToken` 取 UserDefaults `ngToken`） |
| `authState`, `authExp` | `LicenseGuard` 当前状态字符串与到期时间戳 |
| `authGraceDays` | 票据宽限天数，默认 `3` |

### 5.3 前端 `ngMap` 控车指令精确映射（t75/t76 联调基准，已反混淆验证）

- 前端控车统一经 `cmd(service, paramsArr, dur, stopFlag)` 下发，先过 `mtAllow`（**260ms** 防抖节流），再过模拟模式分支与授权检查，最终调用：
  `Android.ngCtrl(m.sid, m.cmd, JSON.stringify(m.ps || []), m.dur || 0)`
  —— **第 3 参 `paramsJson` 是 JSON 数组字符串 `[{"key":"...","value":"..."}, ...]`，不是对象**！iOS 原生构造控车 HTTP body 时把它作为 JSON 数组解析后原样嵌入 `setting.serviceParameters`（若解析失败给 `[]`）。
- 前端 `cmd` 名与中文名映射：`CMDNAME = {'RDU':'解锁', 'RDL':'锁车', 'RTU':'后备箱', 'RWS':'车窗', 'RCE':'空调', 'RES':'发动机', 'RHL':'鸣笛闪灯'}`（`ngMap` 源码片段存于 `spec_data/frontend_verified_snippets.json`）。

| 业务 `service` | 原生 `serviceId (m.sid)` | `command (m.cmd)` | `ps`（serviceParameters 数组元素 `{key, value}`） | `dur` |
|---|---|---|---|---|
| `RWS`（车窗） | `RWS`（或特定分支 `RWS_2`） | 停止通风类分支切 `stop` / 否则 `start` | 读 key `'rws'`：值为 `'ventilate'` → `rws=ventilate` 通风；值为 `'all'` → 走 `RWS_2` 关窗分支；其它值 → `window` 开关窗参数（精确原样以 `ngMap` JSON 中代码片段为准，iOS 原生只负责透传 `paramsJson`） | 默认按前端传入 |
| `RCE`（空调） | `RCE` | 开启 `start` / 关闭 `stop` | ① `ps` 中含 `rce.heat` 或 `rce.ventilation`（**座椅加热/通风专用分支**）：**原样透传前端 `ps` 数组**，`dur` 用前端传入值或 `60`；② 普通空调 `stopFlag` 真：追加/构造 `{key:'rce.conditioner', value:'1'}` 且 `command='stop'`；③ 普通空调开启：构造 `rce.conditioner='1'` 与 `{key:'rce.temp', value:String(前端 rce 温度 || PREFS.preTemp || 23)}` | 普通默认 `60`（座椅分支透传原 dur 或 60） |
| `RES`（发动机） | `RES` | `start` 或 `stop` | `[{key:'engStrtType', value:'1'}]` | `10`（前端 dur 缺省时） |
| `RTU`（后备箱） | `RTU` | `start` | `[{key:'target', value:'trunk'}]`（以 `ngMap` 代码片段字段为准） | 前端传入 |
| `RSU`（天窗） | `RSU` | `start` | `[{key:'target', value:'sunroof'}]` | 前端传入 |
| `RDL` / `RDU`（锁车/解锁） | `RDL` 或 `RDU`（各自作 `sid`） | **`command` 恒为 `'start'`**（锁/解由 sid 区分，不由 cmd 区分！） | `[{key:'door', value:'all'}]` | 前端传入 |
| `RHL`（鸣笛闪灯） | `RHL` | `start` | `[{key:'rhl', value:'horn-light-flash'}]` | 前端传入 |

> **iOS 原生职责边界**：`ngCtrl(serviceId, command, paramsJson, durMs)` 原生层**不解析业务语义去改写参数**，只做：① 参数非空与 VIN 检查；② 授权门禁检查；③ 把 `paramsJson` 解析为 JSON 数组塞进 `serviceParameters`（空/无效给 `[]`），`durMs > 0` 时写入 `operationScheduling.duration`；④ 执行 Ngw 签名 POST 并回调 `__gwResult('ctrl', ...)`。所有 `ngMap` 业务转换留在前端 `app.js` 原样完成（因为前端资产是从 APK 原样解密加载的，前端自己会跑 `ngMap`！）。上方表格用于理解前端传下来的参数形态与测试断言。

#### 5.3.1 座椅加热/通风与车窗状态字段（前端读取路径，iOS 无需重写但状态快照必须包含）

前端从 `LAST.vehicleStatus.additionalVehicleStatus.climateStatus || LAST.vehicleStatus.climateStatus || {}` 读取座椅状态，字段定义（`SEAT_META` 原文）：

| 座位 | 加热字段（等级键, 状态键） | 通风字段（状态键, 等级键） | 下发 `actSeat` 指令 params |
|---|---|---|---|
| `FL`（主驾） | `['drvHeatLv', 'drvHeatSts']` | `['drvVentSts', 'drvVentLv']` | 加热：`[{key:'rce.heat',value:'1'/'0'},{key:'rce.level',value:'1'/'0'}]`；通风：key 为 `'rce.ventilation'`，其余同，均经 `cmd('RCE', params, 60, false)` |
| `FR`（副驾） | `['passHeatLv', 'passHeatingSts']` | `['passVentSts', 'passVentLv']` | 同上（注意 `passHeatLv` 和 `passHeatingSts` 命名不对称是吉利接口原样） |
| `RL`（左后） | `['rlHeatLv', 'rlHeatingSts']` | `['rlVentSts', 'rlVentLv']` | 同上 |
| `RR`（右后） | `['rrHeatLv', 'rrHeatingSts']` | `['rrVentSts', 'rrVentLv']` | 同上 |

- 车窗状态字段 `WIN_KEYS`（4 个）与 `seatClimate()` 源码已存于 `spec_data/frontend_verified_snippets.json`；iOS 只要保证 `ngRefresh()` 回传的吉利原始车况 JSON 原样透传不裁剪 `additionalVehicleStatus` 与 `climateStatus` 子树，座椅卡片即自动工作。前端在开启某座椅加热时会互斥关掉对应通风位（逻辑在前端内）。

### 5.4 极验 v4 独立验证页规格（`CaptchaActivity` + `gt4Notify`）

- **独立 `WKWebView` 模态控制器**（`CaptchaViewController`）：**必须单独新建 WebView**（不要复用主 WebView，避免污染 `window.Android` 与极验 JS 环境），在其 configuration 上 `add(self, name: "JSInterface")` 并通过 `WKUserScript` 在 `documentStart` 注入 `window.JSInterface = { gt4Notify: function(s){ window.webkit.messageHandlers.JSInterface.postMessage(s); } };`（普通可写函数）。主 WebView **绝不注入 `JSInterface`**。
- **加载 URL**：`https://captcha4.geely.com/www/gt4-index.html?data=<encoded>`，其中 `<encoded>` 是对 JSON 字符串做 **Java `URLEncoder.encode(json, "UTF-8")` 编码后再把 `"+"` 全部替换为 `"%20"`** 的结果（空格必须 `%20`）。
- **`data` JSON 参数**：
  - `captchaId`: `"37c5534e44ee98e72fe04e55a4431f01"`
  - `protocol`: `"https://"`
  - `clientVersion`: `"1.8.3.1"`
  - `clientType`: `"android"`（**保持 `android`**，不要改成 ios，与吉利服务端注册的 captchaId 客户端类型匹配）
  - `apiServers`: `"https://captcha4.geely.com"`，`staticServers`: `"https://captcha4.geely.com/www/js/"`（完整键值以 `CaptchaActivity.smali` 中 `data` JSON 构建代码为准；若含 `challenge`/`offline`/`product` 等按原值）
  - WebView UA 与设置：开启 JS、`domStorageEnabled`（iOS 默认开）、`allowsInlineMediaPlayback`，UA 保持标准移动 Safari 或 Android 移动 UA（吉利 gt4 页面按 H5 自适应）。
- **`gt4Notify(jsonStr)` 5 种 `type` 分支（逐字节确认）**：

| `type` | 处理动作 |
|---|---|
| `"result"` | 从 payload（`data` 或根级字段，按 `CaptchaActivity$CapBridge` 字段层级读取 `lot_number`, `captcha_output`, `pass_token`, `gen_time`）取出 4 个字符串存入 `captchaResult` 临时槽，关闭模态控制器（等价 `setResult(RESULT_OK)` 并 `finish`）→ 主流程收到成功回调继续 `pwdChain` |
| `"get"` | 执行 JS `try{jsBridge.callback('showBox')}catch(e){}` 展开极验滑块/点选面板 |
| `"close"` | 关闭模态页，回调登录流程取消：等价 Activity Result 取消 → `__loginResult('captcha', '已取消验证')`（或前端约定取消文案，按 `CaptchaActivity` onActivityResult 取消分支原样回传 `"已取消验证"`） |
| `"fail"` | **不关闭页面、不回调失败结果**，仅写一行日志 `"captcha fail, retry"`，让用户在当前滑块页继续重试 |
| `"error"` | 关闭模态页并回传失败 err `"验证失败"` → 登录流程回调 `__loginResult('captcha', '验证失败')` |

- **`onActivityResult(requestCode == 1001)` 回调主登录流程的精确分支**：
  - `resultCode == RESULT_OK`（拿到 4 元组）且 **`pendingPwd != null && pendingPwd.length() > 0`**（非空，注意 `smsSend` 写的 `"-"` 长度 1 也满足非空！）→ 后台继续执行 `pwdChain`；
  - 若 `resultCode == RESULT_OK` 但 **`pendingPwd` 为 null 或空串**（即 `startCaptcha(arg)` 场景）→ 执行 `__loginResult('err', '请使用账号密码登录')`；
  - 若取消/关闭/`error` → 执行 `__loginResult('captcha', err != null ? err : '验证失败')`。


---

## 6. LicenseGuard 卡密授权体系（Ed25519 离线票据 + 云端激活/续期/恢复/解绑）

### 6.1 核心密码学参数与后端 Base URL

- **Ed25519 验签公钥（32 字节 hex，字节码 XOR 解混淆实锤）**：`78d82483e601eb1c42654025504a23dd0f6d0b8905a2f9a4ea05c4a2b18ea5d2`。
  - iOS 使用 CryptoKit：`Curve25519.Signing.PublicKey(rawRepresentation: pubkeyData32)`，调 `publicKey.isValidSignature(sig64, for: messageData)` 验签。
  - **被签名消息是票据前半段 `P` 的 US-ASCII 字节**（**不是** base64 解码后的 payload 字节！这是最容易写错的地方：对 `<P>.<S>` 格式，取点号前字符串 `P` 的 UTF-8/ASCII 原始字节作为被签名消息 `message`）。
- **后端 Base URL（写死常量，已解混淆确认）**：`https://devoted-snipe-d4g09pu364fdfad46-1569932347.ap-shanghai.app.tcloudbase.com`（腾讯云开发 CloudBase 云函数 HTTP 触发地址）。iOS 网络层强制 `https://` 且校验证书链。

### 6.2 `deviceId` 与设备环境指纹 `x(ctx)`

- **`deviceId`**：首次启动生成 **32 位小写无横线 UUID hex**（`UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()`），持久化存储（UserDefaults `device_id` 或 Keychain，之后永久复用，卸载重装变更由用户 `restore` 恢复处理）。
- **环境指纹 `x(ctx)`（32 位 hex 字符串）**：`SHA256("rstar-lic-v1|" + android_id + "|" + packageName)` 的**前 16 字节转小写 hex（32 个 hex 字符）**；其中 `packageName = com.rstar.carcontrol`。
  - **iOS 适配差异记录**：iOS 无公开稳定 `android_id`，用首次启动生成并存入 **Keychain（`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`，不随备份迁移以贴近设备绑定语义，或持久化 UserDefaults 保证同机稳定）** 的随机 32 位设备种子替代 `android_id`，拼串格式保持 `"rstar-lic-v1|" + seed + "|com.rstar.carcontrol"` 不变，输出仍为 16B hex。

### 6.3 票据格式与本地校验状态机（`state()` 返回值精确字符串）

票据字符串格式 `<P>.<S>`：
- 必须**恰好包含 1 个点号 `.`**；点号后签名段 `S` 的字符串长度 **>= 80**（Base64URL 编码的 64 字节签名理论长 86 字符）。
- `S` 用 **Base64URL 无 padding** 解码（`-`→`+`，`_`→`/`，按模 4 补 `=`）得到 64 字节 Ed25519 签名，对消息 `P`（ASCII）用 6.1 公钥验签。
- 验签通过后，`P` 用 Base64URL 无 padding 解码为 JSON 对象，字段：`v, jti, iat, exp, grace, deviceId, vin, feat, plan, state`。
- JSON 基础要求：**`v == 1`**（整数）且 **`jti` 非空字符串**；`grace` 缺省默认 **`3`**（天）；`exp` 为到期 Unix 秒时间戳。

**本地 `state` 判定顺序（严格按顺序短路返回）**：

| 判定顺序 | 条件 | 返回状态字符串 |
|---|---|---|
| 1 | 环境校验 `envOk` 失败（Android 完整性检查；**iOS 默认返回 true 通过**，见 6.7 节说明） | `"env_invalid"` |
| 2 | 本地票据为空 / 长度 < 20 / 验签失败 / 格式非 `<P>.<S>` / `v!=1` / `jti` 空 / 票据内 `deviceId` 与本机 `deviceId` 不一致 | `"none"` |
| 3 | 传入或绑定的 `vin` 非空且与票据 `vin` 不一致（`vin` 比较统一大写 trim） | `"vin_mismatch"` |
| 4 | 请求特性 `feat` 不在票据权限集合内：调用方未传 feat 时用默认 `"ctrl,status,trip,btkey"`；票据 JSON 的 `feat` 为空时也默认 `"ctrl,status,trip,btkey"`；按英文逗号拆分去空格后判断包含 | `"none"` |
| 5 | 当前 Unix 秒 `now < exp` | `"active"` |
| 6 | 已过 `exp`，计算宽限截止：`deadline = exp + grace * 86400`；若本地记录 `lastOnline > 0`（上次在线时间戳，秒），取 `deadline = min(deadline, lastOnline + 604800)`（即离线/宽限最长不超过上次在线后 7 天）；满足 `grace > 0 && now <= deadline` | `"grace"` |
| 7 | 其余全部过期情况 | `"expired"` |

### 6.4 `requireFeat`、`denyFeat` 与原生二次门禁

- **`requireFeat(ctx, feat)`（内部方法 `u(ctx, vin, feat)`）**：仅当状态字符串严格等于 **`"active"` 或 `"grace"`** 时返回 `true`，其余一律 `false`（含 `expired`！到期进入 `expired` 即不可继续用功能，宽限期是 `grace`）。
- **`denyFeat(ctx, feat)` 返回 JSON 精确格式**（供所有被拦截桥方法返回给前端）：

```json
{"ok": false, "err": "NOT_LICENSED", "authState": "<当前state状态字符串>", "code": "NOT_LICENSED"}
```

  - 四个键：`ok:false`、`err:"NOT_LICENSED"`、`code:"NOT_LICENSED"`、`authState:<state>`。前端 `__gwResult` 与桥返回处识别 `NOT_LICENSED` 后自动弹卡密授权框。
- **`isCtrlAllowed()`（静态方法）**：供 `ngCtrl`、远程控车等原生内部做第二道防线检查，逻辑同样要求当前状态为 `active` 或 `grace` 且 `ctrl` 权限存在。

### 6.5 云端 4 个 HTTP 接口、请求体键与响应处理

- **通用 HTTP 规则 `r(path, body)`**：强制 https；connect 与 read 超时均 **8000ms（8 秒）**；请求头 `Content-Type: application/json; charset=utf-8`；HTTP 状态码 >= 400 时读 `errorStream`；**只要响应文本非空就直接 `JSONObject(text)` 解析**（不强求 HTTP 2xx）；网络异常或解析失败回 `{"ok":false, "code":"NETWORK"}`。
- **重要区分**：`action` 字段**只加在回传给前端的 `__licCb` 结果 JSON 里**，**不进发给服务器的 HTTP body**！各接口 HTTP body 精确键如下：

| 动作 | HTTP POST 路径 | HTTP 请求 JSON body 字段 | 本地前置校验 |
|---|---|---|---|
| **激活 `activateAsync`** | `/api/auth/activate` | `{"card_key": cardKey, "vin": 大写VIN, "deviceId": deviceId, "model": "", "osVer": "", "appVer": "1.0"}` | 卡密先过正则 `^RSTAR(-[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{4}){4}$`（32 字符去掉连字符共 32 位？注意：**4 组、每组 4 字符**即 `RSTAR-XXXX-XXXX-XXXX-XXXX`，`X` 字符集为 `ABCDEFGHJKLMNPQRSTUVWXYZ23456789` 去掉了易混淆的 I/O/0/1），不符本地直接回 `INVALID_CARD`；`VIN` 须合法（大写 17 位）否则 `INVALID_VIN`；环境异常 `ENV_INVALID` |
| **续期 `renewAsync`** | `/api/auth/renew` | `{"ticket": 当前票据, "deviceId": deviceId, "vin": 大写VIN, "appVer": "1.0"}` | 本地无票据时返回未激活/无票据错误 |
| **恢复 `restoreAsync`** | `/api/auth/restore` | **`{"deviceId": deviceId, "vin": 大写VIN}`（仅这 2 个键，不要多传 card_key）** | VIN 为空或长度非 17 不请求（前端也在 VIN 满 17 位才触发） |
| **解绑 `unbindAsync`** | `/api/auth/unbind` | `{"card_key": 本地存的卡密明文 card_key, "deviceId": deviceId}` | 本地无卡密明文时报错提示 |
| （迁移内部流程） | `/api/auth/migrate`（旧机解绑/换机场景） | `{"oldDeviceId":..., "newDeviceId":..., "ticket":...}` | 仅在迁移接口被调用时使用 |

- **响应处理**：
  - 服务端返回成功（`ok` 为真或 `code` 表示成功，且携带新 `ticket`）时：本地原子更新票据 `ticket`、卡密明文 `card_key`、卡号 `card_id`（若下发）、并更新 `last_online = 当前Unix秒`（存 Keychain 见 6.7）。
  - **6 个「致命码」`m(code)`（命中后必须清除本地票据并回 `cleared:true`）**：`NOT_BOUND, CARD_STATUS, CARD_REVOKED, CARD_NOT_FOUND, TICKET_REVOKED, TICKET_EXPIRED`。命中时本地删除保存的票据与卡密绑定，回调 `__licCb` 结果包含 `"state":"none", "authState":"none", "cleared":true` 和 `ok:false, code:<原错误码>`。
  - 其它非致命失败（如 `NETWORK`, `VIN_MISMATCH`, `MAX_DEVICES`, `DEVICE_COOLDOWN`, `INVALID_CARD` 等）不清本地有效票据，原样回传 `code` 让前端查 `LIC_CODE_MSG` 文案（见 3.4 节）。
  - 所有异步操作最终必须回调前端 `window.__licCb(...)`，结果 JSON 中设置正确的 `action`（`activate/renew/unbind/restore`）与 `silent`（由桥参数或内部调用语义决定，`licRestore` 自动恢复可带 `silent:true` 以减少打扰，但清票据 `cleared:true` 时前端会提示）。iOS 桥 `licActivate(cardKey)` 参数 1 个 String（smali 签名 `(Ljava/lang/String;)V`）；`licUnbind`/`licRenew`/`licRestore` 参数个数与签名以 2.3 表精确签名为准。

### 6.6 本地存储字段与桥接口返回值

#### 6.6.1 本地持久化字段与 Keychain 设计
- **Keychain service `rstar_lic`**（`kSecClassGenericPassword`）保存四项敏感值（可合并为一个 JSON 字符串 item 或分 key 存）：
  - `ticket`（当前 Ed25519 票据原文）
  - `card_key`（激活用卡密明文，续期/解绑需要）
  - `card_id`（服务端下发卡号 ID，若有）
  - `last_online`（上次联网校验成功 Unix 秒，数字字符串）
- **UserDefaults `set` 拦截**：任何 `k.hasPrefix("rstar_lic")` 一律拒绝，防前端 JS 或注入脚本直接伪造本地票据状态。

#### 6.6.2 `statusJson(ctx)` 计算逻辑
- 汇总 `state(ctx, vin)` 当前状态、`exp`、`grace`、`feat`、`plan`、`vin`、`card_key`（注意字段名用 `cardKey` 驼峰，见下表）、`last_online`、`card_id`、`envOk`、是否有票据等，并计算 `needRenew`（如处于 `grace` 或距 `exp` 小于阈值需要续期时标记）。

#### 6.6.3 异步入口与前端节流配合
- `activateAsync` / `renewAsync` / `restoreAsync` / `unbindAsync` 均在后台线程执行 HTTP，结束切主线程发 `__licCb`；`LicStatus` 同步查询不发网络请求。
- 与前端 15 秒 busy 保护（`0x3a98`）配合：云端请求超时 8s，重试或异常分支最迟在 14s 内回 `__licCb`，防止前端按钮永久转圈。

#### 6.6.4 `licStatus`（桥接口）返回字段

`Android.licStatus()`（`Bridge.licStatus()` 调 `LicenseGuard.statusJson(ctx)`）同步返回以下 JSON 字符串，**前端 `licApplyStatus` 仅当解析后 `obj.ok` 为真值时才采纳更新全局授权状态**：

| JSON 字段 | 类型 | 含义 |
|---|---|---|
| `ok` | bool | 本地状态查询是否成功（正常恒为 `true`） |
| `state` / `authState` | String | 当前授权状态：`active / grace / expired / none / vin_mismatch / env_invalid`（两个键同时给相同值最兼容） |
| `exp` | long/number | 票据到期 Unix 秒时间戳 |
| `grace` | int | 宽限天数（默认 3） |
| `plan` | String | 套餐标识（来自票据 `plan`） |
| `feat` | String | 授权功能列表（逗号分隔，默认 `ctrl,status,trip,btkey`） |
| `vin` | String | 票据绑定的 VIN |
| `cardKey` | String | 本地保存的卡密（供 UI 脱敏展示） |
| `lastOnlineAt` | long/number | 上次在线校验时间戳 |
| `cardId` | String | 卡 ID（如有） |
| `envOk` | bool | 环境校验结果（iOS 恒 `true`） |
| `hasTicket` | bool | 本地是否持有有效格式票据 |
| `needRenew` | bool | 是否需要续期提示 |
| `action` | String | 固定 `"status"` |

### 6.7 iOS 差异说明（写入代码注释与验收记录）
- Android `envOk` 检查 APK 签名证书指纹或调试器/root 环境；iOS 在 `LicenseGuard` 内固定返回 `envOk = true`（不引入会误判 TestFlight/重签包的硬编码指纹校验），状态机第 1 步不会触发 `env_invalid`。
- 指纹 `android_id` 用 Keychain 持久随机种子替代（见 6.2），`deviceId` 用持久 UUID 替代，保证同一台 iPhone 上 `deviceId` 与指纹长期稳定，服务端一车一码/设备绑定语义不变。

---

## 7. 数字钥匙云端签发（DkFlow/DkNet/DkCert）与蓝牙钥匙（DkBle/Dk15/Dk20）

> **来源与合规边界**：现有 BLE 引擎源自第三方 Flutter 插件移植（类包 `cn.asea.geely_car`，含 `BleKey`、`MethodChannel`/`EventChannel` 桥接），字节码中可见 `MethodChannel` 调用痕迹。**iOS 严禁引入 Flutter 引擎**，全部用纯 Swift（`CoreBluetooth` + `CryptoKit` + `Security`）重写 BLE 协议栈、APDU 加密与云端钥匙签发，对 JS 桥保持 `dk` / `dkble` / `dkblePoll` 契约 100% 一致。

### 7.1 `DkNet` 网络与签名层

- **默认 Host**：`https://gric-hf-api.geely.com`（**注意是 `gric-hf-api`，不是 `gric-g`**！若传入 path 以 `http` 开头则直接用完整 URL，否则拼接默认 host + path）。
- **超时**：connect timeout = `0x61a8` = **25000ms（25s）**，read timeout = `0x7530` = **30000ms（30s）**。
- **签名算法**：与 Ngw 完全相同的 **21 键白名单 HmacSHA256 算法**（见 4.1 节：key ASCII `e70024ed24bda3cbd4a6295ed3fac5aa`、标准 Base64 输出、`x-signature` 头），`authorization` 直接放 `ngToken`（不加 Bearer）。
- **默认额外请求头**：默认带 `x-vehicle-identifier`（VIN AES/CBC 加密 Base64，算法同 4.2.2）、`x-vehicle-brand`（默认 `GEELY`）、`x-vehicle-series`（Base64）以及 `tspPlatform` 相关标识（默认 `3`）；三头同样需在签名前放入 headers。
- **`DkNet.Resp` 成功判定 `ok()`**（字节码确认）：HTTP 状态码在 `[200, 300)` 区间内，且满足：若解析出的业务 `code` 为 null/空串 → 要求 `body.trim().startsWith("{")`；若 `code` 非空 → `code` 必须属于 **`{"0", "200", "000000", "success"}`** 四者之一（区分字符串原值比较）。
- **`Resp.msg()` 候选键顺序**：依次尝试 JSON 键 **`msg` → `message` → `desc` → `description` → `errorMsg`**，取第一个非 null 且字符串不等于 `"null"` 的值作为提示语。

### 7.2 `DkCert` 设备证书与 P-256 CSR（PKCS#10 手写 DER）

- **密钥算法**：`EC` 曲线 **`secp256r1`（P-256 / prime256v1）**，非 Ed25519。签名算法为 **`SHA256withECDSA`**。
- **本地沙盒文件（4 个）**：`dk_key.der`（PKCS#8 私钥 DER）、`dk_pub.der`（X.509 SPKI 公钥 DER）、`dk_cert.pem`（云端签发的证书 PEM）、`dk_owner.txt`（签发时的 `deviceId`）。`wipe` 删除这 4 个文件。
  - iOS 沙盒路径：`FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]/DK/` 下同名 4 文件（目录不存在时先创建）。
- **`ensureCert(ctx, deviceId)` 逻辑**：若本地已有 `dk_cert.pem` 非空且 `dk_owner.txt` 内容 == 当前 `deviceId`，直接跳过复用；否则先调 `wipe()` 清空旧密钥与证书，重新生成 P-256 密钥对并构建 CSR 上传申请证书。
- **`signB64(dataString)` 签名输出格式（关键）**：使用私钥做 **`SHA256withECDSA`** 签名 UTF-8 字节，输出的是 **ASN.1 DER（X9.62）编码的 ECDSA 签名**（结构 `SEQUENCE { r INTEGER, s INTEGER }`，长度约 70–72 字节，**不是** CryptoKit 默认的 raw 64 字节 `r||s`），再做标准 Base64 编码。
  - **Swift 等价 API（直接用 Security，天然输出 DER/X9.62）**：
    `SecKeyCreateSignature(privateKey, .ecdsaSignatureMessageX962SHA256, data as CFData, &err)` —— 该算法常量的签名输出**正是 X9.62/DER 编码**，再 `Data.base64EncodedString()` 即可，**千万不要转 raw 64 字节**！（若用 CryptoKit `P256.Signing.PrivateKey` 的 `.signature(for:)` 返回 `ECDSASignature`，需调 `.derRepresentation` 而非 `.rawRepresentation`。）
- **手写 ASN.1 DER PKCS#10 CSR 精确结构（`csrPem` 字节码已完整核对）**：
  1. 外层：`SEQUENCE`（tag `0x30`，长度用标准 DER 长/短格式编码：长度 <128 单字节；>=128 用 `0x81`/`0x82` 大端长度字节）。
  2. 内层依次为：
     - **CertificationRequestInfo**：`SEQUENCE` 包含：
       a) `version`：`INTEGER 0`（字节 `02 01 00`）；
       b) `subject`：`Name` = `SEQUENCE { SET { SEQUENCE { OID 2.5.4.3 (bytes 06 03 55 04 03), UTF8String(deviceId) } } }`（OID `[2,5,4,3]` 编码字节 `55 04 03`；**Common Name 的值就是 `deviceId`**）；
       c) `subjectPKInfo`：**直接嵌入 P-256 公钥的 X.509 SPKI DER 字节**（公钥对象的 `getEncoded()`，外层**不要再套一层 `SEQUENCE`**！字节码注释/流程已专门核实「不外套 0x30」）；
       d) `attributes`：**空属性 `[0]`，字节 `A0 00`**（tag `0xA0`、长度 `0x00`）。
     - **signatureAlgorithm**：`AlgorithmIdentifier` = `SEQUENCE { OID 1.2.840.10045.4.3.2 }`（`ecdsa-with-SHA256`，OID 弧 `[1,2,840,10045,4,3,2]`，编码字节 `06 07 2A 86 48 CE 3D 04 03 02`）。
     - **signature**：`BIT STRING`（tag `0x03`，内容第 1 字节为未使用位数 `0x00`，其后紧跟 **DER ECDSA 签名**（用刚生成的 P-256 私钥对 CertificationRequestInfo 完整 DER 字节做 `SHA256withECDSA`））。
  3. **PEM 格式化**：完整 CSR DER 做标准 Base64（flags=5 内部先 NO_WRAP 或换行处理）后按 **每 64 字符一行 `wrap` 换行**，头 `-----BEGIN CERTIFICATE REQUEST-----`、尾 `-----END CERTIFICATE REQUEST-----`（中间含 `\n` 换行）。
  - **CSR 申请 HTTP**：`POST /ms-tsp-dkbs-geely/api/v1.0/app/certificatecenter/create-app-certificate`，body：`{"deviceId": deviceId, "csr": csrPem}`（`csr` 带 BEGIN/END PEM 头尾与 64 列换行）。成功后从响应 `data` 提取证书 PEM 保存到 `dk_cert.pem` 并把 `deviceId` 写入 `dk_owner.txt`。

### 7.3 `DkFlow` 业务流、接口全集与错误重试规则

#### 7.3.1 接口与端点全表

| 用途 | Method / Path（均走 `DkNet`） | Body / 参数关键键 |
|---|---|---|
| 查询车辆 TBox `temId` | `GET /ms-vehicle-account/api/v1.0/vehicle-detail?os=1` | 从响应 `data` 或 `data.vehicle` 中按候选键 `tBoxId` / `tboxId` / `temId` 提取 `temId`（mobileId/TBox 标识） |
| 创建设备证书 | `POST /ms-tsp-dkbs-geely/api/v1.0/app/certificatecenter/create-app-certificate` | `{"deviceId":..., "csr":...}`（见 7.2） |
| v2 钥匙列表 | `POST /ms-tsp-dkbs-geely/api/v2.0/app/digital-key-center/key-list` | 多参数组合重试：`{deviceId, vin, userId, dkType, type, signature}`，`dkType` 试 `1/2/3`，`type` 试 `1/2/4`，并组合含/不含 `userId`、`type`、`dkType` 的子集重发 |
| v1.5 钥匙列表（兜底） | `POST /ms-tsp-bks-geely/api/v1.5/digital-key-center/key-list` | v2 全部失败后走 v1.5；`fetchDk15` 遍历 `temId / mobileId / digitalKeyId / dkId / phoneId` 候选标识集 |
| 钥匙详情 | `POST` v1.0 app 路径或 v1.5 bks 路径下 `.../digital-key-center/key-info` | `deviceId` 候选集用 `LinkedHashSet` 去重且按插入顺序：`temId` → `bindDev` → `deviceId`；响应字段名兼容：`identityKey` / `identitykey`、`communicateKey` / `communicationKey` / `communicatekey`、`digitalKey` / `digitalkey` |
| 激活 v1.5 蓝牙钥匙 | `POST /ms-tsp-bks-geely/api/v1.5/digital-key-center/active-blu-key` | `{"temId": temId, "digitalKeyId": dkId}` |
| 车主创建数字钥匙 | `POST /ms-tsp-dkbs-geely/api/v1.0/app/digital-key-center/create-owner-blu-key` | body 含 `vin`、`source: "proprietary"` 及 `deviceId/userId` 等参数与签名 |
| 重发钥匙到车机 | `POST .../digital-key-center/repush-key-to-vehicle` | 走 `signedDkExact`（见 7.3.3） |
| 同步状态轮询 | `POST .../digital-key-center/loop-key-status` | body `{"dkId": dkId, "syncType": ...}`；检查 `data.dkStatus` ∈ **`{2, 4}`** 为达标（已同步到车机） |
| 本机钥匙认证 | `POST .../digital-key-center/auth-blu-key` | `signedDkExact` 签名参数集 |
| 删除钥匙 | `POST .../digital-key-center/remove-one-key` | body `{"deviceId":..., "dkId":..., "signature":...}`（`signature` 来自签名方法） |

#### 7.3.2 `signVariants` 4 种签名消息格式（字节码已逐字核实）

输入参数 `a = deviceId`、`b = userId`、`c = vin`（参数拼接顺序按 `signVariants` 形参语义），`mode` 取值 `0..3` 生成待签名消息字符串（UTF-8），再经 `DkCert.signB64` 签名：

| `mode` | 待签名消息字符串精确格式 |
|---|---|
| `0` | `"[" + a + ", " + b + ", " + c + "]"`（JSON 风格数组，**逗号后有空格**） |
| `1` | `a + "," + b + "," + c`（逗号分隔，无空格无括号） |
| `2` | `a + b + c`（直接首尾相连，无分隔符） |
| `3` | `a + "\|" + b + "\|" + c`（竖线分隔） |

- **`signedDkExact`（标准 `signDkExact`）**：调 `signDkExact(deviceId, userId, vin)`，即消息为 mode 0 形式 `"["+deviceId+", "+userId+", "+vin+"]"`，`signature = signB64(该消息)`；body 含 `deviceId, dkId` 以及非空时的 `vin`、`temId` 与 `signature`。

#### 7.3.3 三类异常码与 8 个幂等放行关键词（直接决定 t77 签名错重试修复）

1. **签名错误 `sigErr(body, msg)`**：满足以下任一条件即判为签名格式不被接受——
   - `body` 含 `"00A06"`（不区分大小写按原码 `00A06`）或 `"Signature"` 或 `"signature"`；
   - 或 `msg` 含中文 `"签名"`。
   - **动作**：切换下一个 `mode`（`0→1→2→3` 循环）或下一组 `deviceId` 候选值重新签名并重发请求；一旦某种组合成功，**缓存命中的组合索引/模式**，后续同会话签名优先复用（t77 核心任务）。
2. **`1051P004`（参数校验不通过/多参不兼容）**：当响应 `code` `equalsIgnoreCase("1051P004")` 且当前请求 body 含有 `vin` 键时 → **重发最小参数集 `{deviceId, dkId, signature}`**（去掉 `vin` 和 `temId`，**`signature` 复用刚才已算出的值，不重新签名**！这是 smali 原逻辑）。
3. **`1036B010`（轮询进行中/并发告警）**：在 `loop` 轮询 `loop-key-status` 时遇到 `code == "1036B010"`，若 `data.dkStatus` 已经属于 `{2, 4}` 达标集合，则**视为已同步成功继续后续流程**（不报错中断）；未达标则按轮询间隔继续重试直到超时。
4. **`alreadyAccepted` 8 个幂等关键词（原样字符串集合）**：对 `lower(body + " " + msg)` 做子串包含检查，命中任意一个即视为「云端已接受/已存在，幂等成功继续流程」：
   `已存在`、`已绑定`、`已激活`、`同步中`、`already exist`、`already bound`、`already active`、`in progress`（全部先转小写再匹配英文项）。

#### 7.3.4 本地物料缓存与 `bundle` 输出

- 拉到的钥匙详情 JSON 持久化到沙盒：`dk_keyinfo.json`、`dk_keyinfo15.json`、`dk_keyinfo.raw.json`；序列化内容附加 `"savedAt": "yyyy-MM-dd HH:mm:ss"` 格式时间字符串（`SimpleDateFormat` 同格式 `DateFormatter`）。前端 `dk('state')` 等指令会读取这些物料判断本地是否已有钥匙。
- `activate`（激活下发总流程顺序）：`ensureCert` → `listKeys`（查是否已有钥匙）→ 若无则 `create-owner-blu-key`（遇 `alreadyAccepted` 继续）→ `repush-key-to-vehicle` → `loop-key-status` 轮询至 `dkStatus` ∈ `{2,4}` → `auth-blu-key`。
- **`bundle(ctx)` 返回 JSON 字段**（用于喂给 BLE 层 `setDigitalKey`）：
  `ok, msg, vin, userId, deviceId, phoneId, digitalKey, identityKey, communicateKey, dkId, protocol`（`"dk15"` 或 `"dk20"`）、`source`、`appCertPem`、`appPrivateKeyPem`（本机 P-256 私钥 PEM —— 注意私钥 DER 转 PKCS#8 PEM 后给 DK1.5 签名模块用，PKCS#8 PEM 头 `-----BEGIN PRIVATE KEY-----`）。
- **trace 调试日志**：每行格式 `MM-dd HH:mm:ss <msg>`，追加写入内存环形列表并落盘 `dk_steps.txt`，**最大保留行数精确为 `0xa0` = 160 行**（超限时删最旧行），同时同步一份到外部可见路径 `dk_trace.txt`（iOS 写 App 沙盒 Documents 并在 `dk('steps')` 返回）。

### 7.4 `DkApi` 与 `dk` 桥接口

#### 7.4.1 桥入口授权门禁
`Android.dk(cmd, arg)`：先调 `requireFeat('btkey')`（未过返回 `denyFeat(ctx, 'btkey')` 的 JSON）→ `DkApi.init(ctx)` → 同步调用 `DkApi.call(cmd, arg)` 并返回其 JSON 字符串结果。`DkApi.call` 返回结果若是JSONObject则转字符串，空则默认回 `{}` 或 `{"ok":false,...}` 兜底，绝不让前端拿到 null 崩溃。

#### 7.4.2–7.4.7 子模块职责速查

- **钥匙状态查询**：读本地 `dk_keyinfo` / `dk_keyinfo15` 缓存、票据状态、当前 VIN/`temId` 匹配情况组装返回。
- **列表拉取**：v2 `key-list` 多组合重试 + v1.5 兜底。
- **物料拉取 `keyinfo` / `keyinfo15`**：按 `deviceId` 候选集拉详情并落盘缓存文件。
- **重发/同步**：`repush-key-to-vehicle` + `loop-key-status`（处理 `1036B010`）。
- **删除**：`remove-one-key`（带签名），成功后清理对应本地缓存文件。
- **模拟开关兼容**：`sim` / `simskin` 调用原生 UI 层 `GlassBar` 模拟相关设置（iOS 在 `GlassNavOverlay` 提供同名模拟开关或返回 `{"ok":true}` 兼容占位并在 diag 注明）。

#### 7.4.8 `DkApi.call(cmd, arg)` 支持的 `cmd` 指令全集

| `cmd`（入参 1） | 功能与返回要点 |
|---|---|
| `state`（默认，空 cmd 也走此项） | 返回当前数字钥匙综合状态 JSON（缓存钥匙、协议类型、是否有证书、状态描述等） |
| `keylist` | 拉取/返回云端钥匙列表（v2→v1.5） |
| `listraw` | 返回钥匙列表接口的原始响应文本 |
| `keyinfo` | 拉取/读取 v2 钥匙详情物料 |
| `keyinfo15` | 拉取/读取 v1.5（DK1.5）钥匙详情物料 |
| `bundle` | 返回 7.3.4 节完整 `bundle` JSON（供前端或原生直接喂 BLE `setDigitalKey`） |
| `go` / `start` | 一键激活下发总流程（7.3.4 `activate` 全流程） |
| `activate` | 激活流程（同 `go`/`start` 主路径或显式激活入口） |
| `download` | 下载/拉取钥匙物料并保存本地 |
| `keyprobe` / `probe` | `probe` 为 **DK1.5 探针**（检查车辆/钥匙链路可用性，`keyprobe` 为通用钥匙探测） |
| `sync` | 触发钥匙同步轮询 `loop-key-status` |
| `repush` | 重发钥匙到车机 `repush-key-to-vehicle`（支持签名变体重试与 `1051P004` 最小集） |
| `delete` | 删除云端/车端钥匙 `remove-one-key` 并清本地缓存 |
| `steps` | 读取并返回 `dk_steps.txt` 日志内容（最多 160 行 trace） |
| `sim` / `simskin` | 切换 `GlassBar` 模拟/模拟皮肤相关开关 |
| `diag` | 返回诊断信息 JSON：包含 `ngToken` 的 **`tokenLen`（长度）与 `tokenHead`（截断前几位 + `…` 省略号的脱敏头部，绝不完整泄露 token）**、`tspPlatform`、`host`、证书状态等 |
| `wipe` | 清除本机钥匙数据（调用 `DkCert.wipe` 删 4 个证书文件与钥匙缓存文件），返回提示含 **`"本机钥匙数据已清除"`** |

### 7.5 BLE 桥层分流：`dkble` / `dkblePoll` / `XrBleKeyApi`

#### 7.5.1 `Android.dkble(cmd, jsonArg)` 精确分流（参数序 `(String cmd, String jsonArg)`）

| 分支条件 | 是否要求 `btkey` 授权 | 精确返回 JSON 与动作 |
|---|---|---|
| `cmd == "openSetting"` | **免授权** | 调系统设置跳转工具（`PermissionRouter.openJson`）打开 App/蓝牙/定位设置，同步返回 **`{"ok":true,"data":true}`**（iOS 用 `UIApplication.openSettingsURLString` 并同样返回此串） |
| `cmd == "widgetState"` | **免授权** | 调用 `WidgetProvider.saveAndRefresh(ctx, jsonArg)` 保存小组件状态并触发刷新，同步返回 **`{"ok":true}`**（**t80 小组件数据源！iOS 在此分支把 `jsonArg` 写入 App Group `group.com.rstar.carcontrol` 共享存储（UserDefaults suite 或共享 JSON 文件），并调 `WidgetCenter.shared.reloadAllTimelines()`**） |
| `cmd == "widgetHb"` | **免授权** | 写入心跳键 `widget_hb`（当前时间戳），返回 **`{"ok":true}`**（iOS 写 App Group `widget_hb`） |
| `cmd == "widgetAck"` | **免授权** | 小组件命令确认回执，返回 **`{"ok":true}`** |
| **其余所有 `cmd`** | **必须先过 `requireFeat('btkey')`**（不过返回 `denyFeat`） | `XrBleKeyApi.attach(ctx)` 后调 `XrBleKeyApi.call(cmd, jsonArg)` 返回其 String 结果 |

#### 7.5.2 `XrBleKeyApi` 事件队列与 `poll()` 契约（前端已验证兼容）

- **底层容器**：`ArrayDeque<String>`，外部 `synchronized` 锁保护；**容量上限 `0xf0` = 240 条**（入队前若 `size() >= 240` 先 `pollFirst()` 丢掉最旧一条，再 `addLast` 新事件）。
- **入队事件形态**：
  - BLE 引擎主动推送的事件（Map 或 JSONObject）直接序列化为 JSON 字符串入队；
  - 非 JSON 对象的原始值包装成 **`{"type":"raw","value": <字符串形式值>}`** 入队；
  - **异步桥调用的结果回调**由 `pushCallResult(method, ok, data, error)` 包装成如下结构入队：

```json
{"type":"callResult", "method":"<原调用cmd>", "ok":true或false, "data":<成功时的数据，可省>, "error":<失败时的错误字符串，可省>}
```

- **`poll()` 返回外层格式**：排空当前队列全部元素，构造 **`{"events": [ <元素1>, <元素2>, ... ]}`** 的 **JSON 字符串** 返回（空队列时返回 `{"events":[]}`）。
  - **前端消费证据（已从 `app.js` 核实）**：前端解析 `JSON.parse(Android.dkblePoll())` 后遍历 `events` 数组，对每个 `item` 执行 `'string' == typeof item ? JSON.parse(item) : item`（先 try/catch 容错），随后检查 `ev.type` 分发（`state`, `scanResult`, `vehicleStatus`, `ctrlResult`, `actionAck`, `callResult` 等）。**因此 iOS 直接构造 Swift `[ [String: Any] ]` 字典数组序列化成 JSON 对象元素数组（而非 JSON 字符串元素）完全合法且更安全（无二次转义问题）**。
- **前端轮询机制**：前端有定时器周期性调用 `Android.dkblePoll()` 拉取事件（iOS 事件入队即存队列等前端轮询即可，**同时**保留前端依赖的 `window` 事件监听若存在 —— 经核实前端主走 `dkblePoll` 轮询，所以队列容量 240 与事件 `type` 字段准确是重中之重）。

#### 7.5.3 `XrBleKeyApi.call(cmd, jsonArg)` 参数与返回规范

- 解析 `jsonArg`（空或非法 JSON 时容错为空对象），取目标方法名路由到原生 BLE 引擎（对应 Flutter 插件 `BleKey` 的 `MethodChannel` 方法集）。
- 入参/状态校验失败的同步返回格式：
  - 成功：`{"ok":true}` 或 `{"ok":true,"data":<结果值>}`
  - 失败：`{"ok":false,"error":"<错误字符串>"}`（注意键名是 **`error`**，不是 `err`！例如空 method 回 `error:"empty method"`，未 attach 回 `"not attached"`）。
- 长耗时操作（扫描、连接、数字钥匙下发/激活、远程 BLE 控车指令）**立即同步返回 `{"ok":true,"async":true}`**，真正的结果与进度通过后续推入事件队列的 `{"type":"callResult","method":cmd,...}` 与业务事件（`state` / `scanResult` / `ctrlResult` 等）送达前端。
- 纯同步查询方法（如 `getConnectStatus`, `checkEnvironment`, `capabilities`, `diagnose` 等）直接同步返回 `{"ok":true,"data":...}`（与 smali `XrBleKeyApi.call` 中同步 switch 分支对齐）。

#### 7.5.4 BLE 引擎支持的方法路由与 `ib` 近场控车指令

- 底层 `BleKey`（`cn.asea.geely_car.BleKey`）`onMethodCall` 只把 **5 个方法名** 路由给底层核心引擎 `d1`：`peCommand`, `startAdvertise`, `stopAdvertise`, `dk15TboxActive`, `command`；**其余全部方法名**交给上层业务封装类 `ib` 处理。
- `ib` 公开/内部方法面：`getConnectStatus(dkType)`, `startScan(clear)`, `stopScan`, `connect(address)`, `disconnect`, `sendControlCmd(...)`, `sendCustCmd(...)`, `peMode(mode)`, `checkEnvironment`, `capabilities`, `diagnose` 等（与 `setDigitalKey` 入参一起构成 iOS `XrBleKeyApi` 需要实现的 Swift 方法表）。
- **`setDigitalKey` 入参键**（数字钥匙物料注入 BLE 引擎）：`vin`（统一**大写**）、`dkId`、`deviceId`、`digitalKey`、`userId`、`appCertPem`、`appPrivateKeyPem`（**去除 PEM 头尾行与所有换行空白后的纯 Base64 私钥内容** —— 字节码对 PEM 做了 `.replace` 剥头尾和 `\s+` 清理，iOS 同样处理）、`protocol`（`dk20` 或 `dk15`）、`dkGeneration`、`platform` / `cloudPlatform`（值域如 `GEELY_TSP`, `GEELY_TSP20`, `GEELY_DK15`, `ZEEKR` 等）。
- 其它常用参数键：`action`, `payload`, `value`, `data`, `cmd`, `deviceSn`, `address`（iOS 传 peripheral identifier UUID）, `timestampSec`, `gear`, `randX`, `randY`, `mode`, `resetPair`, `sealedBundle`（其中 **`dk15PreSync` 流程使用 `randX` 参数和 `d0` 随机字节数组构造指令 `0x109`**）。

**`ib`（实际文件 `smali_classes2\o\Ib.smali`，方法 `public final k(MethodCall, MethodChannel$Result)`）近场控车 `action` 受支持的 22 个指令字符串全集（直接从该方法字节码常量提取）**：

`lock`（锁车）, `unlock`（解锁）, `window_close`（关窗）, `window_open`（开窗）, `trunk_lock`（后备箱锁）, `trunk_unlock`（后备箱解锁）, `find`（寻车/鸣笛闪灯）, `hood_open`（前机盖开）, `hood_close`（前机盖关）, `suspension_change`（悬架）, `electric_hood_close`（电前机盖关）, `electric_hood_open`（电前机盖开）, `driver_door_open`（主驾门开）, `right_doors_open`（右侧门开）, `right_sliding_close`（右滑门关）, `left_sliding_close`（左滑门关）, `right_sliding_open`（右滑门开）, `left_sliding_open`（左滑门开）, `sunroof_close`（天窗关）, `sunroof_open`（天窗开）, `window_vent`（车窗通风）, `authorized_start`（授权启动）。

- **入参与返回结构**：请求参数从 `jsonArg` JSON 取 `action`（部分调用路径也兼容读 `command` 键），分发到上述 22 个动作之一；执行结果回调包装为包含 **`ok`（布尔）、`code`、`message`** 三个键的 JSON 结果对象返回（失败或不支持时 `ok:false`，不支持的动作 `code` 含 **`unsupported`**，错误文案含 **`"该操作不支持蓝牙近场控车"`**）。iOS `XrBleKeyApi` 对该类调用按 `async` 模式回执并推送 `callResult`/`ctrlResult` 事件给前端。

#### 7.5.5 BLE 事件 `type` 与 `state` 字段规范

| 事件 `type` | 附带关键字段 | 说明 |
|---|---|---|
| `state` | `state`（如 `idle`, `scanning`, `connecting`, `authenticating`, `authenticated` 等）, `detail`, `protocol`（`dk15` 或 `dk20`）, `platform`（`GEELY_DK15`, `GEELY_TSP`, `GEELY_TSP20`, `ZEEKR` 等） | 连接/鉴权状态变化主事件；DK1.5 完成握手后 `state:"authenticated"` |
| `scanResult` | `device` / `devices`, `address`（iOS 填 UUID）, `name`, `rssi`, `matchedVin`, `likely`（bool）, `protocolVersion`, `timestampMs` | 扫描匹配结果 |
| `scanSummary` | `seen`, `matched`, `candidates` | 一轮扫描汇总 |
| `connectionState` | 连接状态详情 | GATT 连接断开/就绪通知 |
| `ctrlResult` / `actionAck` / `actionType` | 指令执行结果、指令类型标识 | 控车回执（对应控车 action） |
| `statusMap` / `vehicleStatus` | 车况字段 map（20 个键见 7.7.5） | 蓝牙近场车况上报 |
| `rkeAllowRsp` / `rkeStatusNotify` / `rkePacket` | RKE 包原始字节或状态字段 | 远程无钥匙进入协议包透传 |
| `approachLockNotify` | 接近解锁事件字段 | PE 无感接近/远离闭锁解锁事件 |
| `peModeRsp` | `pePacket`, `mode` | PE 模式指令应答（对应 `0x0197`） |
| `authFail` | 错误原因/错误码 | 鉴权失败事件 |
| `callResult` | `method`, `ok`, `data` 或 `error` | 异步桥调用最终结果（见 7.5.2） |
| `link` | `write: true`, `notify: true` | GATT 写特征与通知特征全部就绪（见 7.6） |

### 7.6 DkBle GATT 服务、11 个 UUID 与连接/订阅/写入规则

来源类：`Lo/d1;` —— 注意磁盘真实文件名因 Windows 大小写冲突为 `D:\RSTAR\apk_full\smali_classes2\o\d1.1.smali`（文件首行 `.class` 描述符 `Lo/d1;` 已核实），11 个 UUID 字面量在该文件内 100% 命中。`Lo/D0;` 位于 `o\D0.smali`（15 个静态密码学工具方法），`Lo/d0;` 为 `o\d0.1.smali`，`Lo/Ib;` / `Lo/ib;` 分别为 `o\Ib.smali` / `o\ib.1.smali`。

#### 7.6.1 11 个 GATT UUID 精确映射（字段名 = 字节码 static 字段名）

| smali 字段 | UUID 字符串 | 角色 |
|---|---|---|
| `p1` | `02362aff-cf3a-11e1-efde-0002a5d5c51b` | 主 GATT 服务 UUID（吉利私有服务 02362aff...） |
| `q1` | `02362af7-cf3a-11e1-efde-0002a5d5c51b` | 备选/副 GATT 服务 UUID（02362af7...） |
| `r1` | `6e400001-b5a3-f393-e0a9-e50e24dc4179` | NUS 串口服务 UUID（6e400001... Nordic UART Service） |
| `s1` | `0000fdfd-0000-1000-8000-00805f9b34fb` | **广播过滤 Service UUID `0xFDFD`**（0000fdfd-...，扫描时匹配广播包中的 16-bit Service UUID） |
| `u1` | `02362a10-cf3a-11e1-efde-0002a5d5c51b` | **主写入特征**（02362a10-...，私有服务写指令入口） |
| `w1` | `02362a12-cf3a-11e1-efde-0002a5d5c51b` | **副写入特征**（02362a12-...，辅助/备用写入口） |
| `y1` | `6e400002-b5a3-f393-e0a9-e50e24dc4179` | **NUS RX 写入特征**（6e400002-...，往 NUS 服务写指令） |
| `v1` | `02362a11-cf3a-11e1-efde-0002a5d5c51b` | **通知特征 1**（02362a11-...，接收上报通知） |
| `x1` | `02362a13-cf3a-11e1-efde-0002a5d5c51b` | **通知特征 2**（02362a13-...，接收上报通知） |
| `z1` | `6e400003-b5a3-f393-e0a9-e50e24dc4179` | **NUS TX 通知特征**（6e400003-...，NUS 串口收包通知） |
| `A1` | `00002902-0000-1000-8000-00805f9b34fb` | 客户端特征配置描述符 **CCCD**（标准 `0x2902`，写通知/指示使能描述符） |

> 校验提示：上表 11 个 UUID 与 `d1.1.smali` 字符串字面量集合完全相等（已脚本核对：`True`）。

#### 7.6.2 服务/特征发现与订阅流程

1. **服务匹配**：连接后 `discoverServices`（iOS `peripheral.discoverServices`），优先匹配 `p1`（`02362aff-...`）服务；同时兼容 `q1` 与 `r1`（NUS）服务存在时的双通道布局（按 smali 中查找服务与特征的优先级顺序）。
2. **写特征选择**：在写候选（`u1` / `y1` / `w1` 等）中，根据特征 properties 判断：
   - **`(props & 0x0c) != 0`**（`0x04` WRITE 或 `0x08` WRITE_NO_RESPONSE 位任一置位）作为**主写特征**；`w1`（`02362a12`）作为副写特征（特定命令通道）。
3. **通知/指示特征订阅（严格只订阅 3 个通知入口）**：通知回调入口**只接受 `v1`、`x1`、`z1`** 三个特征的数据；发现服务后遍历特征，对需要开启的 `v1`/`x1`/`z1`：
   - 若特征 `properties & 0x20`（`PROPERTY_INDICATE`）非 0 → 写 CCCD（`A1` = `00002902`）值为 **`[0x02, 0x00]`（ENABLE_INDICATION）**；
   - 否则 → 写 CCCD 值为 **`[0x01, 0x00]`（ENABLE_NOTIFICATION）**。
   - **必须串行订阅**：放进订阅队列逐个等待 `onDescriptorWrite` 完成回调再写下一个（Android smali 用串行队列逐个写描述符防止协议栈丢请求；iOS 用 `peripheral.setNotifyValue(true, for: characteristic)`，由 `didUpdateNotificationStateFor` 回调驱动队列下一个，若需显式 CCCD 语义可在队列中等通知状态回调完成再发下一个）。
4. **就绪事件**：写特征与通知订阅均就绪后，发送事件 `{"type":"link", "write":true, "notify":true}` 入 `dkblePoll` 队列。

#### 7.6.3 MTU、分片长度与写队列流控

- **MTU**：Android 侧 `requestMtu(247)`（`0xf7` = 247）；协议层定义 **`MAX_FRAME_LEN15 = 244`**（`247 - 3` 字节 ATT 通知/写头 = 244 字节单包上限）。
- **写队列 `A()`**：**单在飞（一次只发一包）**，前包 `onCharacteristicWrite` 回调后才写下一包；
  - 若写特征 `properties & 0x08` 非 0 → 用 **WriteWithResponse（type 2）**；否则用 **WriteNoResponse（type 1）**；
  - 写失败会重试，超过最大重试次数后发出事件 **`BLE_WRITE_GIVEUP`** 并清理在飞状态防死锁。

### 7.7 广播匹配、外层分片重组、APDU 与密码学原语（`D0` / `u0.1` / `i4`）

#### 7.7.1 广播设备名过滤正则与 `bleRadioRandom`（BQRand）

- **广播名正则（忽略大小写 `(?i)`）**：
  ```regex
  (?i)geely|kx11|xingyue|星越|emgrand|帝豪|monjaro|tugella|coolray|azkarra|okavango|lyrik|ex5|zeekr|galaxy|银河|星瑞|博越|缤越|豪越|远景
  ```
- **广播服务 UUID 过滤**：广播包携带 `0xFDFD`（`s1`）或吉利私有服务 `p1/q1` 时优先级更高；广播 ManufacturerData / ServiceData 中解析 **`bleRadioRandom`（BQRand，蓝牙随机因子）**（用于 `DkBleMatcher15` 匹配与 DK1.5 鉴权挑战）。
- **DK1.5 硬性前置**：启动 DK1.5 鉴权时必须已从目标车辆广播中提取到 `bleRadioRandom`；若缺失直接报错 **`dk15-no-bqrand`** 终止本次鉴权（车机未处于广播/唤醒态，需重新唤醒车辆或拉门把手后重扫）。

#### 7.7.2 外层 BLE 包帧格式与分片重组

- 接收字节流进入重组缓冲区：当缓冲**首字节为 `0xFE`** 且当前包长度 `< 8` 时丢弃异常字节；若遇到新首字节 `0xFE` 且累计包长异常时重置缓冲；**第 2、3 字节（下标 `b[2]`、`b[3]`）为包总长 `L` 的大端编码**：`L = ((b[2] & 0xFF) << 8) | (b[3] & 0xFF)`。
- 合法性要求：**`8 <= L <= 4096`**（L 是整帧总长，BLE 单包 244B 只是链路层分片，一个 L 可达数 KB 的协议帧由多片拼成）。
- 按期望总长 `L` 攒满字节后才切出一帧完整协议包交给上层；不足 `L` 继续等后续 notify 包；若下一块首字节又是新 `0xFE` 而当前帧未齐且判超时/错帧则重置重组。

#### 7.7.3 `Lo/D0;` 15 个密码学与帧工具方法（精确签名）

- `static constructor <clinit>()V`
- `public static a([B[B[B)[B`
- `public static b([B[B[B)[B`
- `public static c([B[B[B)[B`
- `public static d(IIIII[BLo/A0;[B[B[B)[B`
- `public static e(I[B)I`
- `public static f([B)Ljava/lang/String;`
- `public static g([B)[B`
- `public static h(Ljava/security/interfaces/ECPrivateKey;[B)Lo/x9;`
- `public static i(Ljava/lang/String;)[B`
- `public static j(I)[B`
- `public static k(Lo/C0;)Lo/C0;`
- `public static l(I)[B`
- `public static m(I[B)Ljava/util/List;`
- `public static n([B)[B`

关键实现语义（字节码核实）：

| 方法 | 精确算法与易错细节 |
|---|---|
| `a([B[B[B)[B` / `b([B[B[B)[B` | **AES/CBC/PKCS5Padding**（`a` 解密 mode 2，`b` 加密 mode 1）。**密钥补齐怪癖（极其重要）**：新建 16 字节数组**先全部填入 ASCII `'0'`（`0x30`）**，再把传入 key 的前 `min(key.length, 16)` 字节拷入开头！即 key 不足 16 字节补的是 **`0x30` 而不是 `0x00`**，超过 16 字节截断为 16。iOS 用 CommonCrypto 或自实现 AES-CBC 时务必用 `0x30` 补齐 |
| `c([B[B[B)[B` | **AES-128-GCM 解密**：参数含密文（尾附 16B tag）、key（取 16B 或 32B 视长度）、12B IV；`GCMParameterSpec(128, iv12)`，且 **`cipher.updateAAD(iv12)` —— AAD 就是 12 字节 IV 本身**！iOS CryptoKit `AES.GCM.open(SealedBox(nonce: iv12, ciphertext: ct, tag: tag), using: key, authenticating: iv12)` **必须传 `authenticating: iv12`**，否则解密必失败 |
| `h(ECPrivateKey, [B) -> Lo/x9;` | **secp256r1（P-256）ECDH 密钥协商**（字节码内含自实现 secp256r1 椭圆曲线点乘与坐标校验逻辑，防止无效曲线点）。iOS 用 CryptoKit `P256.KeyAgreement.PrivateKey` + `sharedSecretFromKeyAgreement(with: P256.KeyAgreement.PublicKey(x963Representation: peerPub))` 并核对输出对称密钥派生方式 |
| `d(IIIII[B Lo/A0; [B[B[B)[B` | 协议外层/会话帧封装方法（5 个 int 控制字/序号/类型参数 + `byte[]` + `A0` 上下文 + 3 个 `byte[]` 载荷），直接按 smali `D0` 的 `d` 方法字节序组装指令逐行移植到 Swift `Data` 拼接 |
| `m(I[B) -> List<byte[]>` | 按给定分片长度 `I` 对输入 `byte[]` 切片成 `List<byte[]>`（用于 `MAX_FRAME_LEN15=244` 单写切片），最后一片为剩余字节 |
| `e/f/g/i/j/k/l/n` | 字节序转换（`j`/`l` int 转 4B/2B 大端字节数组等）、hex 字符串转换（`f` 字节转 hex 串、`i` hex 串转字节）、GCM/帧辅助包装（`k` 处理 `C0` 参数对象，`g`/`n` 返回派生/变换字节串）；实现时把 `t73_extra_methods.json` 的 `D0_byte_methods` 完整 smali 交给实现者逐行对照，不凭猜测改字节序 |

（`D0_byte_methods` 完整指令片段已存于 `spec_data/t73_extra_methods.json`，其中 `a/b/c/m` 关键 const-string 与算法名：`["%02X", "5AC635D8AA3A93E7B3EBBD55769886BC651D06B0CC53B0F63BCE3C3E27D2604B", "AES", "AES/CBC/PKCS5Padding", "AES/GCM/NoPadding", "EC", "ECDH", "ECDH X mismatch vs JCA", "FFFFFFFF00000001000000000000000000000000FFFFFFFFFFFFFFFFFFFFFFFF", "Invalid peer factor length: ", "ONE", "US", "Vehicle ECDH publ`）

#### 7.7.4 APDU 内层加密帧与 97 字节会话密钥 KDF（`u0.1.smali` / `S1.smali`）

- **状态字 SW**：APDU 响应最后 2 字节状态字，**成功固定为 `0x9000`**（`T1.a` 判断）；常见业务错误码如 **`0x4e21`, `0x4e25`, `0x4e26`**（在 `u0.1` KDF/鉴权方法中作为返回失败码常量出现）。
- **内层报文头（明文外层帧内部）**：载荷起始包含 **2 字节固定协议魔数 `m4.d.a()`** + **2 字节大端滚动序号（`s7.t` 自增计数器，每次发送 `& 0xFFFF` 取低 16 位回绕）**。
- **密钥选择（按枚举 `j4` 的 ordinal 选择对应 key16）**：

| `j4` ordinal | 密钥来源 | 长度处理 |
|---|---|
| `3` | `communication_key`（通信密钥，持久化 Base64 字符串） | Base64 解码后取前 16B |
| `4` | `identity_key`（身份密钥） | Base64 解码后取前 16B |
| `5` | `auth_key`（鉴权密钥） | Base64 解码后取前 16B |
| `6` | `s7.p`（会话密钥 sessionKey） | 取 sessionKey 前 16B |

- **内层载荷加密**：使用所选 16B key 做 **AES-128-GCM**（tag 长度 128bit = 16B，**固定 12 字节 IV `i4.b`**，注意与 7.7.3 `D0.c` 的 AAD=IV 规则区分，按 smali 调用点是否传 AAD 原样对齐，若 GCM 构造只设 IV 无 `updateAAD` 则不传 AAD）。
- **会话密钥 KDF 97 字节缓冲布局（`u0.1.smali` 方法 `public final a([B)Z` 完整指令已核对）**：
  1. 先校验响应前 2 字节协议魔数；不匹配返回 `0x4e26` 类失败码。
  2. 用 **`auth_key` 前 16B** 解密响应密文载荷，得到随机/派生中间量 `s7.o`。
  3. 分配 **97 字节（`0x61` = 97）** 的 KDF 输入缓冲 `buf`，按精确偏移填充：
     - `[0 .. 16)`：`s7.o`（16 字节）
     - `[16 .. 32)`：`s7.n`（16 字节随机数/挑战数）
     - `[32 .. 64)`：保留 0（smali 未显式拷贝段，Java 数组默认 0）
     - `[64 .. 64 + min(17, lenA))`：写入 `Arrays.copyOf(E.p(), 17)`（最多 17 字节，`E.p()` 为车辆/钥匙侧参数或公钥片段）
     - `[81 .. 81 + min(16, lenB))`：写入 `Arrays.copyOf(E.m(), 16)`（最多 16 字节，紧接在 81 偏移处）
  4. 调 `E.r(buf, key16)` 派生后经 **`i4.f`（SHA-256 摘要）** 得到 32 字节结果存入 **`s7.p`（sessionKey）**；另一条路径把 `s7.n` + `s7.o` 拼成 64 字节缓冲经 `i4.f`（SHA-256）派生 `sessionIv` 分量。
  - **Swift 实现要求**：由于偏移 64 和 81 的填充与 `E.r` 输入输出长度细节直接决定密钥一致性，t77 编码前用 Python/Node 对照 `spec_data/t73_extra_methods.json` 的 `frame_reasm_methods` 中 `u0.1.smali` 完整 `code` 字段逐行复刻（不要凭本段文字缩略偏移自行改动数组长度）。

#### 7.7.5 车况上报 20 个字段名与事件推送 cmdId

- 车况 20 个键：`doorOpenStatusDriver, doorOpenStatusPassenger, doorOpenStatusDriverRear, doorOpenStatusPassengerRear, doorLockStatusDriver, doorLockStatusPassenger, doorLockStatusDriverRear, doorLockStatusPassengerRear, centralLockingStatus, engineHoodOpenStatus, trunkLockStatus, trunkOpenStatus, frunkLockStatus, frunkOpenStatus, trunkHoodOpenStatus, sunroofOpenStatus, curtainOpenStatus, peStatus, oneKeyVentilation, blePeStatus`。

### 7.8 蓝牙配对、DK1.5 握手链、DK2.0 PQC 链与主动推送命令码

#### 7.8.1 DK1.5 握手与鉴权指令链（顺序不可颠倒）

1. **广播准备**：扫描匹配车辆广播（名正则 / `0xFDFD`）→ 解析出 **`bleRadioRandom`（BQRand）**，缺失报 `dk15-no-bqrand` 并触发重新扫描。
2. **系统配对（Bond）**：Android 调 `device.createBond()` 创建系统蓝牙配对；**若 `createBond` 失败，回退发送 BLE 指令 `0x0137`**（走指令通道完成配对/绑定协商）。
3. **初始化指令 `0x0101`（init）**：发送 `0x0101` 初始化帧，状态字段 `initState = 0`。
4. **交互响应 `0x0107`**：接收车辆 `0x0107` 应答帧（`initState = 1` 阶段收到对应交互响应；若在 `initState=1` 收到 `0107` 重试触发事件/日志标识 **`auth-0107-retry-init0`** 则把 `initState` **退回 `0` 重新跑 init**）。
5. **签名帧 `0x0106` 与钥匙下发**：
   - `0x0106`：签名帧（用 `appPrivateKeyPem` 对应 P-256 私钥对挑战/会话数据进行签名，生成 `0x0106` 鉴权帧）；
   - `0x0109`：preSync 帧（`dk15PreSync` 使用 `randX` 和 `d0` 字节构造，指令码 `0x109`）；
   - `0x010B`：digitalKey（数字钥匙物料）下发帧。
6. **完成循环指令 `0x0100`（auto cycle_fire）**：`0x0100` 周期触发/循环确认完成后置状态为 **`authenticated`**（事件 `state` 字段 `state:"authenticated"`, `protocol:"dk15"`, `platform:"GEELY_DK15"`）。

#### 7.8.2 DK2.0（含 PQC 后量子密钥交换）指令码

| 指令码 hex | 名称/含义 | 备注 |
|---|---|---|
| `0x0207` | `GET_PQC`（请求对端后量子公钥/参数） | 超时 **60s** |
| `0x0208` | `pubkey`（PQC/设备公钥交换上报） | 接收公钥载荷 |
| `0x0209` | `SEND_PQCCIPHER`（发送封装后的 PQC 密文） | 密钥封装密文下发 |
| `0x020A` | PQC 错误/异常帧 | 触发错误处理 |

#### 7.8.3 车辆主动上行事件 cmdId 与 PE 命令

| cmdId | 用途 / 触发动作 |
|---|---|
| `0x0169` | RKE 状态上报（`rkeStatus`） |
| `0x0168` | RKE 允许响应（`rkeAllow`） |
| `0x0159` | 接近解锁通知（`approachLock`） |
| `0x0152` | 自定义命令（`Cust`）应答 |
| `0x0115` | RPA 遥控泊车相关报文 |
| `0x0182` | 找钥匙（find key）请求/通知 |
| `0x0185` | **BNCM IRK 变更通知 —— 收到后必须重置配对（`resetPair` 逻辑）**，因为车端解析密钥 IRK 已轮换，旧配对信息失效 |
| `0xfffe` | 配对应答（pairing ack） |
| `0x0197` | PE 模式应答（`peModeRsp`，携带 `pePacket, mode`） |
| `0x0501` | PE 主动通知（`switch` 分支处理 PE 状态推送） |

- **常见错误码字符串**：`dk15-no-bqrand`, `dk15-auth-failed`, `cert-verify-failed`, `auth-timeout`, `auth-0107-retry-init0`, `BLE_ERR_0x..`（十六进制错误码后缀）, `BLE_LINK_DOWN_`（链路断开前缀）, `BLE_WRITE_GIVEUP`。前端对带 `auth-err-` 前缀的错误码会去掉前缀查中文提示映射表（前端映射表在 `app.js` 内，iOS 透传这些标准错误字符串即可命中前端提示）。

### 7.9 iOS CoreBluetooth 边界与系统差异（t73 `verify` 点名核查，必须逐条落地）

#### 7.9.1 设备标识：iOS 隐藏 MAC 地址的处理（前端无感适配方案）

- Android 以 BLE MAC 作为设备地址（`btList[].m`、`connect(address)`、`btFocus(mac)`、`carBtMac`）；**iOS CoreBluetooth 完全不暴露外设真实 MAC**，`CBPeripheral` 只提供系统分配的持久 UUID `peripheral.identifier`（`uuidString`，同一台 iPhone 对同一外设保持不变，不同 iPhone 不同）。
- **统一透明映射方案（iOS 采用，前端代码零改动）**：
  1. `Android.btList()` 返回数组里的 `"m"` 字段在 iOS **直接填 `peripheral.identifier.uuidString`**（`n` 为广播名、`r` 为 RSSI、`s` 为信号强度描述）。
  2. 前端把选中的 `m` 存入 localStorage `carBtMac` 或调 `btFocus(m)` / `dkble('connect', '{"address":m}')` 回传时，iOS 桥与 BLE 引擎把收到的「地址/MAC」参数**一律先按 `UUID(uuidString:)` 解析查找 `central.retrievePeripherals(withIdentifiers:)`，或查本地映射表，不要校验是否为 `AA:BB:..` MAC 格式**。
  3. 本地维护「设备指纹（VIN 后几位 + 广播名 + `bleRadioRandom` 关联特征）↔ 当前 UUID」映射持久化，换手机/系统重置 UUID 变化时通过扫描 VIN 匹配自动重绑定。
  4. 扫描识别车辆身份**只能靠**：① 广播名正则（7.7.1）；② 广播 Service UUID `0xFDFD` 或吉利私有服务 UUID；③ 广播 ManufacturerData / ServiceData 中的 VIN 编码或 `bleRadioRandom` 匹配；④ 连接后读 GATT 设备信息特征匹配 VIN。

#### 7.9.2 系统配对（无 `createBond` 公开 API）

- iOS **没有公开的 `createBond()` API**。iOS 在 App 首次对「需要加密/配对权限的受保护 GATT 特征」执行 `readValue` 或 `writeValue` 时，**系统自动弹出系统蓝牙配对对话框**。
- **iOS 实现策略**：建立 GATT 连接并发现服务后，若当前设备需要系统配对，**主动读取一次已知的加密保护特征**（如设备信息/密钥协商保护特征）触发 iOS 系统配对弹窗，然后 `pairing` 流程监听 `didDisconnectPeripheral` 或读写成功作为配对完成信号；在 GATT 加密特征读写就绪前不要提前发送依赖加密链路的 `0x0101`。
- Android 的「`createBond` 失败回退 `0x0137`」逻辑在 iOS 改为：若系统配对弹窗被取消（读写返回加密错误/回调失败），走 App 内提示「请在系统蓝牙弹窗中点击配对」并重试读写触发系统配对；`0x0137` 指令本身仍作为协议内绑定命令在协议要求处发送。

#### 7.9.3 MTU 与 `.withoutResponse` 背压流控

- iOS **不支持 App 主动调用 `requestMtu`**，ATT MTU 由 CoreBluetooth 系统与车机自动协商。
- 单包最大可写长度**必须实时查询**：`peripheral.maximumWriteValueLength(for: type)`（`type` 为 `.withResponse` 或 `.withoutResponse`）。对超长协议帧按该值切片（不要在 iOS 硬编码 244 切片却实际 MTU 更小导致写入失败；若系统协商 MTU=247，则该方法返回恰好 244，与 `MAX_FRAME_LEN15` 一致）。
- 写入 `type` 映射：`.withResponse`（对应 Android WriteWithResponse type 2）与 `.withoutResponse`（对应 NoResponse type 1）。
- **`.withoutResponse` 防拥塞铁律**：iOS 底层蓝牙缓冲满时 `peripheral.canSendWriteWithoutResponse` 变为 `false`，此时继续 `writeValue` 会被系统直接丢弃！必须暂停从写队列取包，并实现 `CBCentralManagerDelegate.peripheralIsReadyToSendWriteWithoutResponse(_:)` 回调，在该回调里恢复泵送剩余队列（配合单在飞队列 `A()` 实现平滑流控，严禁无脑 `DispatchQueue` 死循环猛发）。

#### 7.9.4 后台权限声明与 State Restoration（状态恢复）

- **`Info.plist` 必须配置**：
  - `NSBluetoothAlwaysUsageDescription`（文案如：「需要蓝牙权限以连接车辆数字钥匙并实现无钥匙控车」）
  - `NSBluetoothPeripheralUsageDescription`（兼容 iOS 12 及以下文案，项目最低 iOS 15 建议一并写上）
  - 定位权限文案（若有地图/定位功能）：`NSLocationWhenInUseUsageDescription`
  - **`UIBackgroundModes`** 数组加入：**`bluetooth-central`**（核心）、`bluetooth-peripheral`（若启用外设模式如 `startAdvertise`）、`fetch`（后台刷新）。
  - `LSBluetoothPeripheralAppUsesIndicate` 无此项，不用写。
- **状态恢复（State Restoration）**：初始化 `CBCentralManager` 时传 options：`[CBCentralManagerOptionRestoreIdentifierKey: "com.rstar.carcontrol.ble.central"]`（无感钥匙外设可关联专属 central 标识）；在 `centralManager(_:willRestoreState:)` 中取出 `CBCentralManagerRestoredStatePeripheralsKey` 恢复已知 `CBPeripheral` 引用并重新设置 delegate、恢复未完成的服务发现与通知订阅（回调里逐个核对特征 UUID 与订阅状态，不重复写 CCCD）。

#### 7.9.5 后台保活硬边界（必须写入 `diagnose` 返回与产品说明，不夸大能力）

1. **前台与切后台短时窗口**：App 处于前台时可正常 BLE 扫描、连接、无感接近解锁（PE）；App 切后台后，系统在短时窗口内（数秒至数十秒级，具体时长由 iOS 系统调度决定，**无固定 SLA 保证**）仍派发已订阅的 BLE 事件（GATT 断连、特征通知等），App 可在这些回调中做短暂处理。
2. **被挂起（Suspended）后**：App 进程挂起时**不能持续扫描或主动定时发 BLE 包**；只有当已订阅的特征收到通知或已建立连接断开等系统事件到达时，iOS 才短暂唤醒 App 处理（数秒后台执行时间）。
3. **用户手动上滑清后台 / 强制杀掉 App（Force Quit）后**：**iOS 绝不通过 State Restoration 或后台 BLE 事件重新拉起 App**！任何扫描/连接/无感解锁在强杀后全部停止，直到用户手动重新点开 App。`diagnose` 必须把这一点如实写入返回字段。
4. **近场控车与无感解锁产品预期**：iOS 上「无感接近解锁（PE）」在前台与后台短时活跃/连接保持期内可靠，深后台或强杀后不可靠；App 内 `diagnose` 返回建议增加 iOS 专属字段：`platform:"iOS"`, `bluetoothAuthorization`（`CBManager.authorization` 数值与文案）、`centralState`（`on/off/unauthorized/...`）、`backgroundRefreshStatus`、`supportsMtuRequest:false`、`forceQuitKeepsAlive:false`，供前端 `btDkProbe` / 诊断页向用户明确提示：**「iOS 系统限制：强杀 App 后系统不再后台运行钥匙服务；重新打开 R星车控即可自动恢复连接」**。


---

## 8. 3D 引擎（Filament Metal）、车漆、视角、开场动画、动作与灯效

### 8.1 路线 B 技术架构与 Filament 资源映射

- **引擎获取**：使用 Google Filament 官方 Release 的 iOS 预编译包 `filament-<版本>-ios.tgz`（在 `t82` 确认的具体版本基线与 Android 侧 `Car3dView` 使用的 Filament 材质编译目标版本尽量接近，避免材质 `.filamat` 版本不兼容）。解压后将 `lib/arm64`（或 `lib` 下 iphoneos arm64 目录）的静态库与 `include/` 头文件通过 XcodeGen `project.yml` 链接到主工程 target。
- **语言分层**：
  - Swift 层：`Car3dBridgeSwift.swift` 暴露给 `WKScriptMessageHandler` 的全部 `Car3d` 方法（29 个）与生命周期通知；
  - Objective-C++ 桥：`FilamentBridge.h`（纯 ObjC 接口供 Swift 调）+ `FilamentBridge.mm`（内部 `#include <filament/Engine.h>`、`<filament/Renderer.h>`、`<filament/View.h>`、`<filament/Camera.h>`、`<filament/Scene.h>`、`<gltfio/AssetLoader.h>` 等 C++ 头）。
  - 头文件依赖过滤：Swift 导入 `.h` 时**绝不能直接 `#import` 任何 `.h` C++ 头文件**（否则 Swift 编译报错）；`FilamentBridge.h` 只出现 Foundation/UIKit 类型与 `void*` 不透明指针，C++ 指针全部封装在 `.mm` 内部的 `struct Impl`。
- **Engine / SwapChain / Renderer**：`filament::Engine::create(filament::backend::Backend::METAL)`（Engine 创建参数中 `config` 按 Android 侧抗锯齿/颜色管理默认）；Metal 视图用 `MTKView` 或普通 `UIView` 重写 `+layerClass` 返回 `[CAMetalLayer class]`，把 layer 的 `CAMetalLayer*` 原生指针传给 `Renderer`/`SwapChain`：`filament::SwapChain* sc = engine->createSwapChain((__bridge void*)metalLayer);`；`Renderer` 配 `renderView` 时指定 `clearOptions` 为透明或场景背景色（首页与车控页共用一套 Engine/Scene/Renderer/Camera，通过 `Car3d.setRect` 改 Metal UIView 的 frame 与 `view->setViewport`/`Camera` aspect，避免双引擎重复加载 4MB 车模）。
- **串行渲染线程纪律**：Filament `Engine` 非线程安全。iOS 设一个专属串行队列（如 `com.rstar.filament`）或主线程 `CADisplayLink` 回调内执行所有 Filament API 调用（t78 统一选定一种并全模块遵守，**禁止 Swift 桥从任意后台并发队列直接调 `FilamentBridge.mm`**）。
- **模型与贴图内存加载**：
  - 车模：`car_native.glb.enc` 用 **D3** 密钥内存解密得到 `glTF` 二进制（3,930,588 B），直接 `assetLoader->createAsset((const uint8_t*)bytes, (uint32_t)size)` 加载进 Scene；不要先写明文 `.glb` 到公开 Documents 目录（若写临时文件必须放沙盒 tmp 并在用后删除）。
  - 材质文件：若 GLB 使用自定义 `.filamat`（Android `Car3dView` 在运行时动态构建材质或加载包内材质 —— 注意 zip 资产 69 项中**没有独立 `.filamat` 文件**，说明车漆/玻璃/车灯/内饰材质在 Android 侧是通过 GLB 内嵌材质 + `MaterialInstance` 参数动态设置（如 `metallicFactor`、`roughnessFactor`、`clearCoatFactor`、`emissiveFactor`、`normalScale` 等）实现的！t78 先确认 GLB 内嵌材质的 parameter 名集合，用 `materialInstance->setParameter("metallicFactor", ...)` 等接口直接设置，参数名以 GLB 内材质定义与 `Car3dView` smali 字符串为准）。

### 8.2 18 款星瑞车漆配方（`paintRecipe` 10 维参数与 `paIntMigrate` 迁移表）

#### 8.2.1 `recipe10` 下标精确含义与材质参数公式（字节码核实）

| `recipe10` 下标 | 名称 | 公式 / 作用 |
|---|---|---|
| `r0`（index 0） | metallicBase | `metallicBase: metallicFactor = r0 * 0.55` |
| `r1`（index 1） | roughnessFactor | `roughnessFactor: passed directly` |
| `r2`（index 2） | clearCoatFactor | `clearCoatFactor: passed directly` |
| `r3`（index 3） | clearCoatRoughnessFactor | `clearCoatRoughnessFactor: passed directly` |
| `r4`（index 4） | flakeNormalScale | `flakeNormalScale: if r4 > 0.001 and flake normal texture loaded -> normalIndex=0, normalScale=r4, normalMap=flakeTex, normalUvMatrix=MAT3(diag 10,10,1); else normalIndex=-1, normalScale=0` |
| `r5`（index 5） | saturationScale (applied to linear RGB around Rec.709 luma) | `saturationScale (applied to linear RGB around Rec.709 luma)` |
| `r6`（index 6） | brightnessScale (multiplier after saturation) | `brightnessScale (multiplier after saturation)` |
| `r7`（index 7） | baseLinearR | `baseLinearR` |
| `r8`（index 8） | baseLinearG | `baseLinearG` |
| `r9`（index 9） | baseLinearB | `baseLinearB` |

- **基色饱和度/亮度变换精确公式（`baseColorFormula`）**：
  `L = 0.2126*r7 + 0.7152*r8 + 0.0722*r9`（Rec.709 线性亮度）；对每个颜色通道 `rC ∈ {r7, r8, r9}`：
  `outC = clamp(((rC - L) * r5 + L) * r6, 0.0, 1.0)`；
  设置 `baseColorFactor = (outR, outG, outB, 1.0)`，`baseColorIndex = -1`（不使用 baseColor 纹理贴图）。
- **金属度**：`metallicFactor = r0 * 0.55`（**注意乘了 0.55 系数，不是直接等于 r0**！`r0` 在配方里上限 1.0 对应 0.55 金属感）；`roughnessFactor = r1`（直接传）。
- **清漆**：`clearCoatFactor = r2`，`clearCoatRoughnessFactor = r3`，`clearCoatNormalIndex = -1`（无清漆法线贴图）。
- **金属闪粉法线贴图（flake）**：当 **`r4 > 0.001`** 且闪粉 normal 贴图已加载时：`normalIndex = 0`（开启 normal 槽位）、`normalScale = r4`、`normalMap = flakeTex`、法线 UV 矩阵（列主序 mat3）= `[10, 0, 0,  0, 10, 0,  0, 0, 1]`（即 U、V 方向各重复放大 10 倍）；否则 `normalIndex = -1`、`normalScale = 0`。
- **环境光遮蔽参数**：`aoIndex = -1`, `aoStrength = 0.0`。
- **默认配方 `paintRecipeDefault`**（当 hex 不在 18 款表内也不匹配迁移时兜底）：`[1.0, 0.08, 1.0, 0.02, 0.069, 1.0, 1.0, 0.028, 0.107, 0.162]`。

#### 8.2.2 18 款车漆完整参数表（按 `target18HexOrder` 及 `paints18` 顺序生成，数值来自 `paintRecipe` 实测）

| 序号 | 车漆 ID (`id`) | 中文名 | 标准 hex | 适用年款 / 来源 | UI metallic / roughness / clearCoat / ccRough / flake | recipe10 `[r0,r1,r2,r3,r4,r5,r6,r7,r8,r9]` 精确值 | 风格说明 (`finish`) |
|---:|---|---|---|---|---|---|---|
| 1 | `XINGRUI_PAINT_TIANQINGYOU` | **天青釉** | `#4696ae` | 21 部分配置 | 1.0 / 0.08 / 1.0 / 0.02 / 0.0527 | `[1.0, 0.08, 1.0, 0.02, 0.0527, 1.0, 1.0, 0.061, 0.305, 0.423]` | 明快青蓝金属漆，修正为实车天青蓝 |
| 2 | `XINGRUI_PAINT_XUANWUHUI` | **玄武灰** | `#5e6366` | 21–25 | 1.0 / 0.09 / 1.0 / 0.02 / 0.0552 | `[1.0, 0.09, 1.0, 0.02, 0.0552, 1.0, 1.0, 0.112, 0.125, 0.133]` | 深石墨灰金属漆，压暗去银 |
| 3 | `XINGRUI_PAINT_MARS_RED` | **马尔斯红** | `#b0222c` | 21 早期 | 1.0 / 0.07 / 1.0 / 0.02 / 0.0502 | `[1.0, 0.07, 1.0, 0.02, 0.0502, 1.0, 1.0, 0.434, 0.016, 0.025]` | 高饱和深红金属漆，收敛粉调 |
| 4 | `XINGRUI_PAINT_ICE_WHITE` | **冰晶白** | `#f5f7fa` | 21–26 长期提供 | 0.0 / 0.08 / 1.0 / 0.02 / 0.0443 | `[0.0, 0.08, 1.0, 0.02, 0.0443, 1.0, 1.0, 0.913, 0.93, 0.956]` | 冷调珍珠白非金属基底 |
| 5 | `XINGRUI_PAINT_AURORA_SILVER` | **极光银** | `#bfc1c4` | 21–23 | 1.0 / 0.08 / 1.0 / 0.02 / 0.129 | `[1.0, 0.08, 1.0, 0.02, 0.129, 1.0, 1.0, 0.521, 0.533, 0.552]` | 中性亮银金属漆，避免泛白 |
| 6 | `XINGRUI_PAINT_MOYU_BLACK` | **墨玉黑** | `#24262d` | 21–25 | 1.0 / 0.06 / 1.0 / 0.01 / 0.0401 | `[1.0, 0.06, 1.0, 0.01, 0.0401, 1.0, 1.0, 0.018, 0.019, 0.026]` | 近黑蓝灰层次，保留清漆高光 |
| 7 | `XINGRUI_PAINT_CANGQIONG_GRAY` | **苍穹灰** | `#a6bccb` | 22后期起～26 | 1.0 / 0.09 / 1.0 / 0.02 / 0.0502 | `[1.0, 0.09, 1.0, 0.02, 0.0502, 1.0, 1.0, 0.381, 0.503, 0.597]` | 冷调浅银蓝灰金属漆 |
| 8 | `XINGRUI_PAINT_SHIQING` | **石青** | `#2f5c70` | 23 只此青绿专属 | 1.0 / 0.08 / 1.0 / 0.02 / 0.069 | `[1.0, 0.08, 1.0, 0.02, 0.069, 1.0, 1.0, 0.028, 0.107, 0.162]` | 深邃青蓝珠光金属，对齐实车 |
| 9 | `XINGRUI_PAINT_SHILV` | **石绿** | `#23554f` | 23 只此青绿专属；25部分版本重放 | 1.0 / 0.08 / 1.0 / 0.02 / 0.0627 | `[1.0, 0.08, 1.0, 0.02, 0.0627, 1.0, 1.0, 0.017, 0.091, 0.078]` | 深祖母绿珠光金属，压暗去薄荷 |
| 10 | `XINGRUI_PAINT_XIAOYAO_PURPLE` | **逍遥紫** | `#7a6ca0` | 24–26 | 1.0 / 0.08 / 1.0 / 0.02 / 0.0602 | `[1.0, 0.08, 1.0, 0.02, 0.0602, 1.0, 1.0, 0.195, 0.15, 0.352]` | 灰调丁香紫金属珠光 |
| 11 | `XINGRUI_PAINT_CAIQING` | **采青色** | `#77958a` | 24–26（多为1.5T专属） | 1.0 / 0.08 / 1.0 / 0.02 / 0.0602 | `[1.0, 0.08, 1.0, 0.02, 0.0602, 1.0, 1.0, 0.184, 0.301, 0.254]` | 灰调鼠尾草青绿金属 |
| 12 | `XINGRUI_PAINT_MATTE_GRAY` | **云砚磨砂灰** | `#6f7b85` | 25–26 高配选装哑光 | 0.0 / 0.55 / 0.0 / 0.0 / 0.0148 | `[0.0, 0.55, 0.0, 0.0, 0.0148, 1.0, 1.0, 0.159, 0.198, 0.235]` | 蓝调板岩灰哑光，压暗去浅灰 |
| 13 | `XINGRUI_PAINT_YUEYA_QING` | **月牙青** | `#7d9ca7` | 26 东方曜 | 1.0 / 0.08 / 1.0 / 0.02 / 0.0577 | `[1.0, 0.08, 1.0, 0.02, 0.0577, 1.0, 1.0, 0.205, 0.332, 0.386]` | 浅银青蓝金属，修正偏橄榄 |
| 14 | `XINGRUI_PAINT_MOGAO_BLUE` | **莫高蓝** | `#455f7a` | 26 东方曜 | 1.0 / 0.08 / 1.0 / 0.02 / 0.0577 | `[1.0, 0.08, 1.0, 0.02, 0.0577, 1.0, 1.0, 0.06, 0.114, 0.195]` | 敦煌藏青蓝金属珠光 |
| 15 | `XINGRUI_PAINT_AGATE_BLACK` | **玛瑙黑** | `#1b1d1f` | 26 新款替换墨玉黑 | 1.0 / 0.05 / 1.0 / 0.01 / 0.0376 | `[1.0, 0.05, 1.0, 0.01, 0.0376, 1.0, 1.0, 0.011, 0.012, 0.014]` | 高亮镜面黑，保留清漆高光 |
| 16 | `XINGRUI_PAINT_AILIK_BLUE` | **艾里克蓝** | `#5b7e9b` | 26 i‑HEV 混动专属 | 1.0 / 0.08 / 1.0 / 0.02 / 0.0552 | `[1.0, 0.08, 1.0, 0.02, 0.0552, 1.0, 1.0, 0.105, 0.209, 0.328]` | 温润湖蓝金属漆 |
| 17 | `XINGRUI_PAINT_QINGSHAN_PURPLE` | **晴山紫** | `#817ca2` | 24 天宫版选装专属 | 1.0 / 0.08 / 1.0 / 0.02 / 0.0602 | `[1.0, 0.08, 1.0, 0.02, 0.0602, 1.0, 1.0, 0.22, 0.202, 0.361]` | 灰调晴山紫珠光金属 |
| 18 | `XINGRUI_PAINT_STARRY_BLUE` | **星空蓝（定制）** | `#43619b` | 定制（非官方公示） | 1.0 / 0.08 / 1.0 / 0.02 / 0.0627 | `[1.0, 0.08, 1.0, 0.02, 0.0627, 1.0, 1.0, 0.056, 0.12, 0.328]` | 定制深邃星空蓝金属漆 |

- 特别核对 **极光银 `#bfc1c4`**：`recipe10` = `[1.0, 0.08, 1.0, 0.02, 0.129, 1.0, 1.0, 0.521, 0.533, 0.552]`（其中 `r4` 闪粉 `flake` = `0.129`，`r1` roughness = `0.08`，`r0*0.55` 金属度 = `0.55`）。
- 特别核对 **冰晶白 `#f5f7fa`**：`recipe10` = `[0.0, 0.08, 1.0, 0.02, 0.0443, 1.0, 1.0, 0.913, 0.93, 0.956]`（其中 `r4` 闪粉 `flake` = `0.0443`，`r1` roughness = `0.08`，`r0*0.55` 金属度 = `0.0`）。
- 特别核对 **云砚磨砂灰 `#6f7b85`**：`recipe10` = `[0.0, 0.55, 0.0, 0.0, 0.0148, 1.0, 1.0, 0.159, 0.198, 0.235]`（其中 `r4` 闪粉 `flake` = `0.0148`，`r1` roughness = `0.55`，`r0*0.55` 金属度 = `0.0`）。
- 特别核对 **星空蓝（定制） `#43619b`**：`recipe10` = `[1.0, 0.08, 1.0, 0.02, 0.0627, 1.0, 1.0, 0.056, 0.12, 0.328]`（其中 `r4` 闪粉 `flake` = `0.0627`，`r1` roughness = `0.08`，`r0*0.55` 金属度 = `0.55`）。

#### 8.2.3 旧色 hex → 新车漆 hex 迁移映射表 `paIntMigrate`（共 71 键）

- 作用：老用户本地保存或吉利接口下发的旧款色 hex 若不在当前 18 款 `target18HexOrder` 内，先查 `paIntMigrate`（按小写或原格式 hex 键查表，建议键统一转小写比较）映射为新标准 hex，再套对应 `paintRecipe`；查不到则走 `paintRecipeDefault`。自定义车漆 hex 若前端传 `setPaint(hex, true)` 走自定义模式则保留自定义色并使用默认配方微调（按 `setPaint` smali 分支逻辑）。

| 旧 hex | 新 hex | 旧 hex | 新 hex |
|---|---|---|---|
| `#3f6a76` | `#2f5c70`  | `#a2a4a8` | `#5e6366` |
| `#e8eaea` | `#f5f7fa`  | `#b84550` | `#b0222c` |
| `#16171a` | `#1b1d1f`  | `#f7f7f8` | `#f5f7fa` |
| `#0d0e10` | `#24262d`  | `#f6f6f6` | `#bfc1c4` |
| `#8b8f94` | `#a6bccb`  | `#2c2c2f` | `#24262d` |
| `#4b4f57` | `#5e6366`  | `#97999e` | `#a6bccb` |
| `#c9ccce` | `#bfc1c4`  | `#4b6579` | `#2f5c70` |
| `#86a8a4` | `#4696ae`  | `#557e6c` | `#23554f` |
| `#8e1f24` | `#b0222c`  | `#615073` | `#7a6ca0` |
| `#5d7d6d` | `#77958a`  | `#456f81` | `#77958a` |
| `#436e5c` | `#23554f`  | `#9b9b9b` | `#6f7b85` |
| `#4a6a52` | `#23554f`  | `#597669` | `#7d9ca7` |
| `#63666a` | `#6f7b85`  | `#3f5986` | `#455f7a` |
| `#8a7e97` | `#7a6ca0`  | `#292a2d` | `#1b1d1f` |
| `#a9b8ac` | `#7d9ca7`  | `#506984` | `#5b7e9b` |
| `#b0a2c3` | `#817ca2`  | `#654b6c` | `#817ca2` |
| `#2b4c73` | `#455f7a`  | `#376b9d` | `#43619b` |
| `#8fa9bd` | `#5b7e9b`  | `#697c86` | `#4696ae` |
| `#718c99` | `#4696ae`  | `#aaacaf` | `#5e6366` |
| `#41464b` | `#5e6366`  | `#c45059` | `#b0222c` |
| `#812c36` | `#b0222c`  | `#fafafc` | `#f5f7fa` |
| `#e7e9e8` | `#f5f7fa`  | `#f1f1f2` | `#bfc1c4` |
| `#aeb6be` | `#bfc1c4`  | `#45454b` | `#24262d` |
| `#17191d` | `#24262d`  | `#9ea0a4` | `#a6bccb` |
| `#687783` | `#a6bccb`  | `#506f81` | `#2f5c70` |
| `#315e63` | `#2f5c70`  | `#5d8676` | `#23554f` |
| `#526f56` | `#23554f`  | `#69557c` | `#7a6ca0` |
| `#51415d` | `#7a6ca0`  | `#4b7689` | `#77958a` |
| `#416b5b` | `#77958a`  | `#a2a2a4` | `#6f7b85` |
| `#62656a` | `#6f7b85`  | `#617c6f` | `#7d9ca7` |
| `#6a9b91` | `#7d9ca7`  | `#456190` | `#455f7a` |
| `#315e91` | `#455f7a`  | `#3f3f45` | `#1b1d1f` |
| `#202124` | `#1b1d1f`  | `#556f8b` | `#5b7e9b` |
| `#356a91` | `#5b7e9b`  | `#6c5076` | `#817ca2` |
| `#77647e` | `#817ca2`  | `#506c95` | `#43619b` |
| `#5d737c` | `#4696ae`  | — | — |

### 8.3 相机预设 `VIEWS`（11 套镜头，`[x, y, z, pitch, fov]`）

| View Key | `[x, y, z, pitch, fov]`（float32 原值保留 4 位小数近似展示，代码内嵌 JSON 全精度见 JSON 表） | 精确原值数组 |
|---|---|---|
| `three` | `[4.9231, 3.0912, 0.4423, 0.74, 34]` | `[4.923099994659424, 3.091200113296509, 0.4422999918460846, 0.7400000095367432, 34.0]` |
| `front30` | `[4.7, 2.7, 0.62, 0.66, 35]` | `[4.699999809265137, 2.700000047683716, 0.6200000047683716, 0.6600000262260437, 35.0]` |
| `front60` | `[3.35, 5.8, 0.68, 0.7, 33]` | `[3.3499999046325684, 5.800000190734863, 0.6800000071525574, 0.699999988079071, 33.0]` |
| `front34` | `[3.9, 2.1, 1.1, 0.64, 34]` | `[3.9000000953674316, 2.0999999046325684, 1.100000023841858, 0.6399999856948853, 34.0]` |
| `side` | `[0.15, 7.55, 0.9, 0.7, 32]` | `[0.15000000596046448, 7.550000190734863, 0.8999999761581421, 0.699999988079071, 32.0]` |
| `rear60` | `[-3.35, 5.8, 0.62, 0.71, 34]` | `[-3.3499999046325684, 5.800000190734863, 0.6200000047683716, 0.7099999785423279, 34.0]` |
| `rear34` | `[-4.1, 3.8, 0.3, 0.72, 36]` | `[-4.099999904632568, 3.799999952316284, 0.30000001192092896, 0.7200000286102295, 36.0]` |
| `rear` | `[-4.55, 0, 0.88, 0.72, 36]` | `[-4.550000190734863, 0.0, 0.8799999952316284, 0.7200000286102295, 36.0]` |
| `top` | `[-0.18, 0, 6.6, 0.5, 76]` | `[-0.18000000715255737, 0.0, 6.599999904632568, 0.5, 76.0]` |
| `low` | `[3.5, 2.9, 0.34, 0.48, 36]` | `[3.5, 2.9000000953674316, 0.3400000035762787, 0.47999998927116394, 36.0]` |
| `nose` | `[4.55, 0, 0.68, 0.62, 36]` | `[4.550000190734863, 0.0, 0.6800000071525574, 0.6200000047683716, 36.0]` |

- `INTERIOR_KEYS` 共 11 个：`original`, `qinglv`, `bluegray`, `black`, `space`, `tianshan`, `blackpurple`, `whitepurple`, `blackwhite`, `mocha`, `wine`。注意 `VIEWS` 是 **dict（11 个 key）**，`setView(viewKey)` 按 key 查此 dict；`setViewInstant` 立即应用，无插值。
- 参数说明：`x,y,z` 为相机位置/轨道目标相对车心的偏移分量（或 spherical 转换后的位置参数，t78 对照 `Car3dView` 的 `Camera`/`manipulator` 消费 `VIEWS` 字段的 smali 代码逐行对齐），`pitch` 为俯仰角（`0.74` 等弧度量级数值），`fov` 为垂直视场角（角度制数值 34/35 等，调 `Camera::setProjection` 时按 smali 中 `toDegrees`/`toRadians` 转换调用原样处理）。

### 8.4 9 套开场动画 `INTROS` 完整参数（含 `rightturn` / `rightout` 与特殊键 `'exit'`）

- `playIntro(key)` 支持以下 **9 个 key**：`blackout`, `orbit`, `welcome`, `straight`, `diagonal`, `arc`, `turn`, `rightturn`, `rightout`；另有特殊调用键 **`playIntro('exit')`**（走离场动画分支，触发后前端 `introGateUntil = now + 11500`）。
- 每条 `INTROS[k]` 包含：`dur`（总时长秒）、`follow`（相机跟随/目标跟随权重系数）、`cam`（关键帧行，**每行为 6 元组 `[tSec, x, y, z, pitch, fov]`**）、`exp`（曝光关键帧 `[tSec, ev]`）、`motion`（车体/舞台运动关键帧 `[tSec, m1, m2, m3]`，4 元素行按 smali 消费顺序原样插值）、`cues`（触发提示列表 `{t, kind, val}`，`t` 单位秒，`kind` 多为 `"mode"`，`val` 为灯光模式字符串如 `off, drl, low, welcome, unlock, hazard, left` 等）。
- **插值与重采样规则**：`camKeys(F dur, [[F rows)` 与运行时 60Hz 帧循环：相邻关键帧之间按时间 `tSec` 做线性（或 smali 中平滑曲线）插值生成每帧相机位置/俯仰/fov；前端按下 `playIntro` 后 11500ms 内 `introGateUntil` 拦截并发生效内的普通拖拽镜头调用，原生在动画结束（或被打断）时置 `isAnimating = false`。

#### 8.4.1 `blackout`（dur = 6.4 s，follow = 0）

- **相机 `cam`（`[tSec, x, y, z, pitch, fov]`）**：
  `[0, 4.55, 0, 0.55, 0.55, 40]`;  `[3.2, 4.05, 1.2, 0.98, 0.66, 36]`;  `[6.4, 4.3, 2.7, 1.72, 0.74, 34]`
- **曝光 `exp`（`[tSec, ev]`）**：`[0, 0]`;  `[0.8, 0]`;  `[2.65, 1.05]`
- **运动 `motion`（`[tSec, m1, m2, m3]`）**：`[0, 0, 0, 0]`
- **灯光/事件 `cues`**：
  - `t=0s` → `kind=mode`，`val=off`
  - `t=0.85s` → `kind=mode`，`val=drl`
  - `t=2.45s` → `kind=mode`，`val=welcome`
  - `t=5.15s` → `kind=mode`，`val=drl`

#### 8.4.2 `orbit`（dur = 7.2 s，follow = 0）

- **相机 `cam`（`[tSec, x, y, z, pitch, fov]`）**：
  `[0, -3.9, 3.4, 1.45, 0.78, 34]`;  `[3.6, 0.2, 5.6, 1.08, 0.7, 32]`;  `[7.2, 4.3, 2.7, 1.72, 0.74, 34]`
- **曝光 `exp`（`[tSec, ev]`）**：`[0, 0.12]`;  `[1.6, 1.05]`
- **运动 `motion`（`[tSec, m1, m2, m3]`）**：`[0, 0, 0, 0]`
- **灯光/事件 `cues`**：
  - `t=0s` → `kind=mode`，`val=off`
  - `t=1.15s` → `kind=mode`，`val=unlock`
  - `t=4.85s` → `kind=mode`，`val=drl`

#### 8.4.3 `welcome`（dur = 7.4 s，follow = 0）

- **相机 `cam`（`[tSec, x, y, z, pitch, fov]`）**：
  `[0, 0.18, 0, 6.4, 0.5, 46]`;  `[3.7, 2.4, 2.4, 2.3, 0.65, 38]`;  `[7.4, 4.3, 2.7, 1.72, 0.74, 34]`
- **曝光 `exp`（`[tSec, ev]`）**：`[0, 0]`;  `[0.6, 0]`;  `[2.3, 1.05]`
- **运动 `motion`（`[tSec, m1, m2, m3]`）**：`[0, 0, 0, 0]`
- **灯光/事件 `cues`**：
  - `t=0s` → `kind=mode`，`val=off`
  - `t=0.85s` → `kind=mode`，`val=unlock`
  - `t=4.9s` → `kind=mode`，`val=drl`

#### 8.4.4 `straight`（dur = 8.8 s，follow = 0.55）

- **相机 `cam`（`[tSec, x, y, z, pitch, fov]`）**：
  `[0, 0.6, 6.6, 1.5, 0.74, 38]`;  `[8.8, 0.2, 6.2, 1.45, 0.74, 37]`
- **曝光 `exp`（`[tSec, ev]`）**：`[0, 0]`;  `[0.6, 1.05]`;  `[7.9, 1.05]`;  `[8.8, 0]`
- **运动 `motion`（`[tSec, m1, m2, m3]`）**：`[0, -8, 0, 0]`;  `[3.4, 0, 0, 0]`;  `[5.2, 0, 0, 0]`;  `[8.8, 9, 0, 0]`
- **灯光/事件 `cues`**：
  - `t=0s` → `kind=mode`，`val=low`
  - `t=3.5s` → `kind=mode`，`val=unlock`
  - `t=5.3s` → `kind=mode`，`val=low`
  - `t=8.6s` → `kind=mode`，`val=drl`

#### 8.4.5 `diagonal`（dur = 9 s，follow = 0.6）

- **相机 `cam`（`[tSec, x, y, z, pitch, fov]`）**：
  `[0, 3, 6, 1.65, 0.72, 37]`;  `[9, 2.4, 5.6, 1.55, 0.72, 36]`
- **曝光 `exp`（`[tSec, ev]`）**：`[0, 0]`;  `[0.6, 1.05]`;  `[8.1, 1.05]`;  `[9, 0]`
- **运动 `motion`（`[tSec, m1, m2, m3]`）**：`[0, -7, -4, -15]`;  `[3.6, 0, 0, 0]`;  `[5.4, 0, 0, 0]`;  `[9, 8, 4.5, 15]`
- **灯光/事件 `cues`**：
  - `t=0s` → `kind=mode`，`val=drl`
  - `t=3.7s` → `kind=mode`，`val=welcome`
  - `t=5.5s` → `kind=mode`，`val=low`
  - `t=8.9s` → `kind=mode`，`val=drl`

#### 8.4.6 `arc`（dur = 9.4 s，follow = 0.6）

- **相机 `cam`（`[tSec, x, y, z, pitch, fov]`）**：
  `[0, -3.4, 6.6, 2, 0.72, 36]`;  `[9.4, -2.8, 6, 1.9, 0.72, 35]`
- **曝光 `exp`（`[tSec, ev]`）**：`[0, 0]`;  `[0.6, 1.05]`;  `[8.4, 1.05]`;  `[9.4, 0]`
- **运动 `motion`（`[tSec, m1, m2, m3]`）**：`[0, -7, -6, 34]`;  `[3.8, 0, 0, 0]`;  `[5.6, 0, 0, 0]`;  `[9.4, 8, -7, -34]`
- **灯光/事件 `cues`**：
  - `t=0s` → `kind=mode`，`val=low`
  - `t=3.9s` → `kind=mode`，`val=hazard`
  - `t=5.7s` → `kind=mode`，`val=low`
  - `t=9.2s` → `kind=mode`，`val=drl`

#### 8.4.7 `turn`（dur = 9.8 s，follow = 0.45）

- **相机 `cam`（`[tSec, x, y, z, pitch, fov]`）**：
  `[0, 0.6, 6.8, 1.5, 0.74, 38]`;  `[9.8, 0.2, 6.2, 1.45, 0.74, 37]`
- **曝光 `exp`（`[tSec, ev]`）**：`[0, 0]`;  `[0.6, 1.05]`;  `[8.9, 1.05]`;  `[9.8, 0]`
- **运动 `motion`（`[tSec, m1, m2, m3]`）**：`[0, -7, -3, 0]`;  `[4, 0, 0, 0]`;  `[6.2, 0, 0, 0]`;  `[9.8, 8, 0, 0]`
- **灯光/事件 `cues`**：
  - `t=0s` → `kind=mode`，`val=drl`
  - `t=1.6s` → `kind=mode`，`val=low`
  - `t=4.3s` → `kind=mode`，`val=unlock`
  - `t=6.4s` → `kind=mode`，`val=low`
  - `t=9.6s` → `kind=mode`，`val=drl`

#### 8.4.8 `rightturn`（dur = 3.55 s，follow = 0）

- **相机 `cam`（`[tSec, x, y, z, pitch, fov]`）**：
  `[0, 4.92, 3.09, 1.38, 0.74, 36]`;  `[3.55, 4.92, 3.09, 1.38, 0.74, 36]`
- **曝光 `exp`（`[tSec, ev]`）**：`[0, 1.05]`;  `[3.55, 1.05]`
- **运动 `motion`（`[tSec, m1, m2, m3]`）**：`[0, -5.4, 4.6, -90]`;  `[3.15, 0, 0, 0]`;  `[3.55, 0, 0, 0]`
- **灯光/事件 `cues`**：
  - `t=0s` → `kind=mode`，`val=left`
  - `t=1.95s` → `kind=mode`，`val=low`
  - `t=2.85s` → `kind=mode`，`val=drl`

#### 8.4.9 `rightout`（dur = 2.85 s，follow = 0）

- **相机 `cam`（`[tSec, x, y, z, pitch, fov]`）**：
  `[0, 4.92, 3.09, 1.38, 0.74, 36]`;  `[2.85, 4.92, 3.09, 1.38, 0.74, 36]`
- **曝光 `exp`（`[tSec, ev]`）**：`[0, 1.05]`;  `[2.85, 1.05]`
- **运动 `motion`（`[tSec, m1, m2, m3]`）**：`[0, 0, 0, 0]`;  `[2.85, 12.6, -3.4, -18]`
- **灯光/事件 `cues`**：
  - `t=0.1s` → `kind=mode`，`val=drl`
  - `t=0.3s` → `kind=mode`，`val=low`
  - `t=1.85s` → `kind=mode`，`val=off`

> **`rightturn` 与 `rightout` 特别说明（t73 detail 点名）**：`rightturn` 时长 `3.55s`、`follow=0`，首条 cue 在 `t=0.0s` 将灯模式设为 **`left`**（左转向流水，随后 `t=1.95s` 切 `low`、`t=2.85s` 切 `drl`），车模 motion 带绕 Y 旋转分量（如 `t=0` 时 `[-5.4, 4.6, -90.0]` 中的第 4 分量 `-90.0` 为旋转/偏航角量级参数 —— 原生按 `Car3dView` 解析 `motion` 4 元组的字节码字段顺序原样映射，不要按列名瞎猜坐标系）。`rightout` 时长 `2.85s`，出场向左前/侧方驶离（`motion` 终点偏移 `12.6, -3.4, -18.0`），灯序 `drl → low → off`（t=1.85s 熄灭）。出场播放期间 `isAnimating()` 必须为 `true`，**严禁进入 800ms 空闲休眠冻在半路**（对应 t68 已修 Android 问题）。

### 8.5 `playAct` 动作系统与车身开合节点

#### 8.5.1 原生 `applyAct` 支持的 17 个 `playAct` key（来自 smali 分支实测）

`welcome`, `trunk-close`, `brake`, `lock`, `off`, `low`, `drl`, `unlock`, `win-vent`, `win-open`, `hazard`, `roof-open`, `door-open`, `trunk-open`, `door-close`, `win-close`, `roof-close`

#### 8.5.2 前端业务口径 16 个（含 H5 层拦截转换）

- 前端业务暴露给用户的动作卡片是 14 个车身/灯效 key + 2 个空调 key（`ac-on` / `ac-off`），其中 **`ac-on` / `ac-off` 被前端 `__xrPlayAct` 在 H5 层拦截，不会原样发给原生 `playAct`**，而是转成调用 **`Car3d.setAc(on, temp)`**：`ac-on`（开制冷/吹风）temp 取 **`18`**，`ac-off`（开暖风）temp 取 **`28`**；其它座舱温度联动读取输入框 `#cabinTempVal`（范围限制 **16–30°C**，非法默认 **`23`**）。
- 前端包装 `holdMap` 给 `playAct` 预留 **`6500ms`** 唤醒时长。

#### 8.5.3 控制的 GLB 节点、后视镜、复位延迟与开合映射

- **动作驱动节点集合（`applyActNodeTargets`）**：`Trunk_Body`, `Door_RB`, `Door_LB`, `Door_RF`, `Door_LF`, `Roof_Sunroof`（后备箱 `Trunk_Body`、四车门 `Door_RB` / `Door_LB` / `Door_RF` / `Door_LF`、天窗 `Roof_Sunroof`）。
- **后视镜节点**：节点名包含/匹配 `mirror`（折叠/展开动画；具体子节点全名匹配规则以 `Car3dView` 中 `mirror` 字符串匹配 smali 为准）。
- **`bodyOpen` 参数键映射**（`setBody(bodyKey, open)`）：`{"trunk": "trunk", "sunroof": "sunroof", "door": "door", "Roof_Sunroof": "sunroof"}`（如 `trunk → trunk`、`sunroof`/`Roof_Sunroof → sunroof`、`door → door`）。
- **自动复位延迟 `applyActResetDelaysMs`**：`[0, 1900, 4600, 6000]` ms —— 即 **`[0, 1900, 4600, 6000]` 毫秒** 四档延迟节点，用于部分演示动作在峰值保持后按时间自动回落（比如车门短暂开启后展示保持再关闭，不同动作选对应档位，t78 实现 `applyAct` 时对照 `applyAct_method` 中 switch 分支选择的延迟档位索引与旋转角度常量）。
- **车身开合角度来源纪律**：车门绕铰链轴（侧门绕竖直 Z/Y 轴旋转、后备箱绕后横梁轴旋转、天窗平移或倾角位移）的**精确旋转角度（度/弧度）与 pivot 轴向量**，t78 直接读取 `spec_data/t73_extra_methods.json` 的 `applyAct_method.lines_head` 及原文件 `Car3dView.smali` 中 `applyAct` 分支的 `const/high16` 浮点常量设置节点 transform，不要凭空取 45°/60° 拍脑袋。`applyAct` 常量池已知字符串：`["win3", "win", "mirror", "trunk", "door", "sunroof", "orbit", "Trunk_Body", "Door_LF", "Door_RF", "Door_LB", "Door_RB", "Roof_Sunroof"]`。

### 8.6 车漆材质之外的关键参数常量与灯光/底盘常量

| 静态常量字段 | 精确原值（JSON 读取） | 用途说明 |
|---|---|---|
| `DARK_BG` | `[0.004999999888241291, 0.009999999776482582, 0.013000000268220901]` | 深色模式背景色线性 RGB |
| `LITE_BG` | `[0.7200000286102295, 0.7400000095367432, 0.7599999904632568]` | 浅色模式背景色线性 RGB |
| `SSAA_STEPS` | `[1.0, 1.0, 1.5, 2.0]` | 超采样抗锯齿档位（1x, 1x, 1.5x, 2x） |
| `AO_MODE_LABELS` | `["轻", "重", "关"]` | AO 模式标签文案（轻/重/关 三档） |
| `CHROME_MODE_LABELS` | `["出厂灰", "亮银", "镜面"]` | 镀铬材质模式标签（出厂灰/亮银/镜面） |
| `TAIL_STEPS` | `[1.0, 0.5, 0.20000000298023224, 0.0]` | 尾灯亮度四档步进系数（1.0, 0.5, 0.2, 0） |
| `HEAD_LAMP_GLB` | `[[0.7129999995231628, 0.722000002861023, 2.0250000953674316], [-0.7129999995231628, 0.722000002861023, 2.0250000953674316]]` | 前大灯坐标参考点（左右对称 x = ±0.713） |
| `TAIL_ROLE` | `["REAR_GLASS", "REAR_STRIP", "REAR_TURN"]` | 尾灯材质实例角色 key（REAR_GLASS, REAR_STRIP, REAR_TURN） |
| `TAIL_EMI_TRIM` | `[1.440000057220459, 0.8600000143051147, 0.9399999976158142]` | 尾灯自发光强度 trim 参数组（1.44, 0.86, 0.94） |
| `TAIL_ALB_TRIM` | `[1.0, 0.7099999785423279, 0.8100000023841858]` | 尾灯 albedo/颜色 trim 参数组（1.0, 0.71, 0.81） |
| `FLAKE_UV_MAT3` | `[10.0, 0.0, 0.0, 0.0, 10.0, 0.0, 0.0, 0.0, 1.0]` | 金属闪粉法线 UV 矩阵（列主序，10x 重复） |

- `Car3dView.PAINTS` 常量表（注意：这是静态表中的旧版/另一份色名速查数组，如 `['#3f6a76','石青','0']` 等；**车漆参数应用优先级以 8.2 节 18 款 `paintRecipe` 表为准**，`PAINTS` 仅作名称/历史索引参考）：
  - `#3f6a76(石青)`, `#e8eaea(冰晶白)`, `#16171a(玛瑙黑)`, `#0d0e10(墨玉黑)`, `#8b8f94(苍穹灰)`, `#4b4f57(玄武灰)`, `#c9ccce(极光银)`, `#86a8a4(天青釉)`, `#8e1f24(马尔斯红)`, `#5d7d6d(采青色)`, `#436e5c(石绿)`, `#63666a(磨砂灰)`, `#8a7e97(逍遥紫)`, `#a9b8ac(月牙青)`, `#b0a2c3(晴山紫)`, `#2b4c73(莫高蓝)`, `#8fa9bd(艾里克蓝)`

### 8.7 11 套内饰配色（`INTERIOR_KEYS` 与 `INTERIOR_SCHEMES`）

`INTERIOR_KEYS` 共 11 个英文 key，与 `INTERIOR_SCHEMES` 11 行按下标一一对应。每行 `INTERIOR_SCHEMES[i]` 为 **8 个元素的字符串数组**：`[0]` 为中文名，`[1]..[6]` 为 **6 个内饰材质部件颜色 hex**，`[7]` 为尾字段（实测 11 行均为 `""` 空字符串）。

| index | trim key | 中文名 | 6 个材质色 hex（按原数组下标 1..6） | 尾字段 [7] |
|---:|---|---|---|---|
| 0 | `original` | 原厂 | `#ffffff` → `#ffffff` → `#4a4d53` → `#9aa9b8` → `#b9c0c8` → `#3f5a78` | `` |
| 1 | `qinglv` | 青绿黑灰 | `#24262a` → `#888d95` → `#4a4d52` → `#767b82` → `#1b1d20` → `#1e2023` | `` |
| 2 | `bluegray` | 蓝灰 | `#2b3644` → `#b8bcbe` → `#35404f` → `#7c8ea0` → `#b6bcc4` → `#26313f` | `` |
| 3 | `black` | 黑色 | `#2a2c30` → `#33363a` → `#24262a` → `#2c2f33` → `#1d1e21` → `#1d1f22` | `` |
| 4 | `space` | 时空黑 | `#24262a` → `#2e3034` → `#1f2124` → `#25272a` → `#191b1e` → `#1a1c1f` | `` |
| 5 | `tianshan` | 天山白 | `#e4dfd7` → `#ece8e1` → `#e6e0d6` → `#e5e0d8` → `#1b1c20` → `#202226` | `` |
| 6 | `blackpurple` | 黑紫 | `#26272b` → `#382f44` → `#222327` → `#3a3147` → `#d7d9dc` → `#1c1e22` | `` |
| 7 | `whitepurple` | 白紫 | `#e6e1dc` → `#d8cee8` → `#ddd6e2` → `#c9b8dd` → `#d7d9de` → `#1c1e23` | `` |
| 8 | `blackwhite` | 黑白 | `#e5e2dc` → `#2c2e31` → `#232529` → `#d4d1cb` → `#1b1d20` → `#1c1e21` | `` |
| 9 | `mocha` | 摩卡棕 | `#6d4a36` → `#825a43` → `#3a2c24` → `#6a4b38` → `#211c19` → `#241c18` | `` |
| 10 | `wine` | 酒红 | `#622a34` → `#74313c` → `#2d1b21` → `#5f2732` → `#1e181b` → `#21161a` | `` |

### 8.8 座舱剖切（`setCabinCutaway`）与胎压/车轮发光（`tyreGlow`）

#### 8.8.1 座舱剖切保留规则（`isCabinKeepEntity` 11 个保留子串）

`setCabinCutaway(boolean on)`（切换到座舱视角查看内饰时使用）逻辑：
- **保留可见子串表（`cabinKeepEntitySubstrings11`，11 个实体名子串）**：当实体名包含以下任意子串之一时，属于「座舱内部保留件」**不隐藏**：
  `FrontSeat01_Cloth`, `FrontSeat02_Cloth`, `RearSeat_Cloth`, `FrontSeat`, `ChromePlastic`, `RearSeat`, `Body_Leather`, `Body_ChromePlastic_Internal`, `SteeringWheel`, `Body_Int`, `Body_CenterConsole`。
- **隐藏规则**：遍历所有 renderable entities，凡不属于保留集合且命中车身外壳/玻璃等隐藏判定的实体，记录到 `cabinHiddenEnts` 列表并执行 `RenderableManager.setLayerMask(instance, 0xff, 0)`（layerMask 高位 `0xff` 匹配、可见性掩码置 `0` 即隐藏该实体而不销毁）；恢复时 `setCabinCutaway(false)` 对 `cabinHiddenEnts` 中保存的实体执行 `setLayerMask(instance, 0xff, 1)` 恢复可见（其中 `Body_Plate` 车牌前缀实体按 `cabinLayerMaskRule` 单独处理）。
  - `cabinLayerMaskRule` 原文（smali 取证注释）：`setCabinCutaway(true): for each renderable entity, if hidden -> RenderableManager.setLayerMask(inst, 0xff, 0), add to cabinHiddenEnts. setCabinCutaway(false): for entities in cabinHiddenEnts restore setLayerMask(inst, 0xff, 1) (Body_Plate prefix handled).`
- iOS 实现注意：层掩码过滤在 Filament 中同时需要 **`view->setLayerMask(...)` 或实体级 `RenderableManager::setLayerMask`** 配合 `Camera` / `Renderable` 的 layerMask 匹配才生效（Android 这里用的是实体 `setLayerMask(inst, 0xff, 0/1)`，即操作 Renderable 所在 layer 位；iOS 必须原样用 Renderable 的 `setLayerMask` 或直接从 `scene` 增删 entity，t78 对照 `Car3dView.setCabinCutaway` 是改 Renderable layerMask 还是 `setVisibility` —— 上面 JSON 记录的调用名为 `RenderableManager.setLayerMask(inst, 0xff, 0/1)`，照此实现并确保 `Renderer`/`View` 的 layerMask 包含 bit0）。

#### 8.8.2 `hideSet` 与 `hideMatch(String name)` 的真实匹配语义（重要：带 `*` 才是前缀）

- 已核实 `hideMatch` 方法字节码（见 `t73_extra_methods.json.hideMatch_body`）：遍历 `hideSet` 中的字符串项，**只处理以 `"*"` 结尾的条目** —— 去掉末尾 `*` 得到 prefix 后对实体名做 `startsWith(prefix)` 匹配；**不以 `"*"` 结尾的普通条目直接 `continue` 跳过（没有 equals 全等匹配分支！）**。
- 因此 iOS 若实现 `hideMatch` 必须原样复刻：
  ```swift
  func hideMatch(_ name: String) -> Bool {
      for item in hideSet where item.hasSuffix("*") {
          let prefix = String(item.dropLast())
          if name.hasPrefix(prefix) { return true }
      }
      return false
  }
  ```
  （若直接写 `hideSet.contains(name)` 会导致带 `*` 的隐藏项全部失效，切内饰后外壳挡住镜头！）

#### 8.8.3 `setTyreGlow`（5 个布尔参数）与胎压告警发光（`tyreWarn` / `tyreSimMode`）

- **桥签名**：`Car3d.setTyreGlow(Z, Z, Z, Z, Z)`（`JsBridge.setTyreGlow(ZZZZZ)V` → 委托到视图/舞台方法链，完整 smali 委托在 `t73_extra_methods.json.JsBridge_setTyreGlow_body` 与 `Car3dView_5Z_bodies`）。
- **5 个布尔参数精确去向**：
  - **前 4 个参数** `b1, b2, b3, b4` → 写入四轮胎压告警状态数组 **`tyreWarn[0..3]`**（顺序对应四个轮胎角位；为 true 表示该轮胎压异常需红色/警示发光高亮）；
  - **第 5 个参数** `simMode` → 写入 **`tyreSimMode`**（模拟演示模式开关：开启时不依赖真实胎压告警值而按演示逻辑模拟胎压发光效果）；
  - 赋值完成后立即调用 **`updateTyreGlowAnim(0.5f, 0.0f)`**（用固定 `0.5f` 相位或过渡参数触发呼吸/渐变动画更新，后续在渲染帧循环中按时间继续推进 `updateTyreGlowAnim` 的相位参数）。
- **前端桥接链**：`Car3dView`（5Z 方法本体）与 `Car3dStages.setTyreGlow` 均有对应方法体（已提取至 `Car3dView_5Z_bodies` / `Car3dStages_setTyreGlow`），`Car3dEmbed` 或 `Car3dView` 层把它转发给当前激活的舞台/车模材质实例（轮胎发光材质或胎圈 emissive 材质），t78 实现时按这两段 JSON 代码片段对齐材质实例名与 emissiveFactor 颜色值。

### 8.9 `Car3dHeadLamp` 前大灯材质与流水转向（车灯还原核心）

- **文件路径**：`D:\RSTAR\apk_full\smali_classes4\com\doubao\carlight\Car3dHeadLamp.smali`（**注意在 `smali_classes4` 下，不在主 `smali` 下**）。
- **13 个方法签名全集**：
  - `static constructor <clinit>()V`
  - `constructor <init>()V`
  - `static applyFront(Lcom/google/android/filament/Engine;Lcom/google/android/filament/MaterialInstance;Ljava/lang/String;Ljava/lang/String;F)Z`
  - `private static buildChromeTex(Lcom/google/android/filament/Engine;Z)Lcom/google/android/filament/Texture;`
  - `private static buildIntTex(Lcom/google/android/filament/Engine;I)Lcom/google/android/filament/Texture;`
  - `private static clamp01(F)F`
  - `private static ensureTextures(Lcom/google/android/filament/Engine;)V`
  - `private static evalContinuousRibbon(FF)F`
  - `static setupChrome(Lcom/google/android/filament/Engine;Lcom/google/android/filament/MaterialInstance;)V`
  - `static setupInt(Lcom/google/android/filament/Engine;Lcom/google/android/filament/MaterialInstance;Z)V`
  - `private static smoothRange(FFFF)F`
  - `private static stampGeelyBadge(Ljava/nio/ByteBuffer;Z)V`
  - `private static uploadSrgb(Lcom/google/android/filament/Engine;Ljava/nio/ByteBuffer;I)Lcom/google/android/filament/Texture;`

- **4 个车灯材质实例名称**：`MI_HeadLampGlass`（大灯玻璃罩）、`MI_HeadLampChrome`（镀铬灯带/灯腔反光件）、`MI_HeadLampDrl`（日行灯 DRL）、`MI_HeadLampInt`（大灯内部发光/内构面）。
- **`applyFront` 灯光模式与自发光参数**（支持的模式 key 包含：`off`, `low`, `high`/`highbeam`（以 smali 字符串为准）, `unlock`, `welcome`, `leftlow`, `drl`, `left`, `hazard` 等 —— 上面 9 套 INTROS 的 `cues` 用到的 `off/drl/low/welcome/unlock/left` 都会调到 `applyFront`）：
  - 按模式字符串分支设置 `emissiveFactor`（RGB 线性浮点，例如实测常量组 `[0.86, 1.02, 0.94]`、`[0.95, 0.98, 1.0]`、偏蓝白高亮的 `[2.55, 2.6, 3.8]` 等）与 `emissiveStrength`（如 `5.0`、`4.7`、`6.4` 等浮点强度），并通过参数控制大灯发光纹理贴图索引切换（不同亮灯阶段使用不同 int 纹理：迎宾灯语→DRL→近光灯逐步点亮）。
- **程序化生成灯带贴图（不依赖外部图片文件，iOS 用 Swift/CoreGraphics 同样按像素/路径绘制）**：
  - `buildChromeTex`：生成 **1024×1024** 镀铬灯带纹理，内部调 `evalContinuousRibbon` 在连续 U 坐标上求发光带区间：主区间 **`[0.278, 0.344]`** 与 `[0.788, 0.894]`（左右两段对称灯带），边缘平滑过渡宽度约 **`0.001–0.0042`**（smoothstep 软边抗锯齿）。
  - `buildIntTex`：生成 **3 张 512×512** 内构/点亮阶段纹理，内部调 `stampGeelyBadge` 用字模绘入 `"GEELY"` 品牌字母标识到灯腔内部（iOS 可用 CoreGraphics `NSString.draw` 或等宽几何字模按 smali 中字模坐标画入，保证灯腔内能看到吉利字母）。
  - `setupChrome`：镀铬材质 metallic ≈ **`1.0`**（或参数基值 1.0）、roughness ≈ **`0.26`**（具体按 setupChrome 中 0.3/0.26 参数设置点原值）；`setupInt`：内部金属反光件 `metallic ≈ 0.985`。
- **流水转向灯（sequential turn signal）**：实体/子片命名 **`TurnSlice_L1`..`L6`** 与 **`TurnSlice_R1`..`R6`**（t78 计划中流水转向切片；`left`/`right`/`hazard` 模式下按时间相位依次点亮 6 段切片 `emissiveStrength`/`emissiveFactor` 形成流动效果）。
- **t78 精确移植要求**：`headlamp_methods` 列表里已保存 `Car3dHeadLamp` 13 个方法的字节码行（`lines`）与常量字符串（`strings`），t78 写 Swift 版 `HeadLampRenderer` 时直接逐方法读取 `spec_data/t73_extra_methods.json` 的 `headlamp_methods` 对照每个模式的 float 常量与条件分支，禁止只写 4 档近似色糊弄。

---

## 9. 按需渲染（On-demand Rendering）、生命周期与 `presentSeq` 防透明死锁

### 9.1 前端 `index.html` 对 `window.Car3d` 的「按需渲染」包装层（原样保留）

因为前端资产是从 APK 原样解密加载的，`index.html` 中内联的包装代码会在页面初始化时**替换 `window.Car3d`**，给所有桥方法包一层「唤醒渲染 + 保活计时」外壳。iOS 原生层必须理解并配合这套机制，否则会出现「画面静止不动」「切模式 alpha 永久 0」「切场景白闪」三类顽疾：

- **核心常量**：
  - `IDLE_MS = 800`：无交互且无保活任务持续 **800ms** 后，前端包装层让原生 3D 进入空闲低功耗/暂停帧状态（通过 `Car3d.setPaused(true)` 或内部渲染节拍标志，t78 读解密 `index.html` 中 `Car3d.setPaused` 调用点确认具体调用方式，原生 `setPaused` 只是允许休眠的「用户/系统暂停」维度之一，不能被 idle 覆盖掉用户显式 `setPaused(false)` 或前台激活状态）。
  - **`passKeys`（这些调用本身不唤醒渲染/不刷新保活计时，共 7 个）**：`isReady`, `isAnimating`, `ping`, `getOrbitAngles`, `homeScrollInfo`, `setBackdropBlur`, `setModalBlurRect`。
  - **`holdMap`（各方法触发后额外保持唤醒的毫秒数）**：

| 方法名 | holdMap 唤醒保持时间 (ms) |
|---|---:|
| `playIntro` | 11500 |
| `playAct` | 6500 |
| `toggleAllBody` | 5200 |
| `setBody` | 3600 |
| `setScene` | 3600 |
| `setPaint` | 2000 |
| `setTrim` | 2000 |
| `setState` | 4200 |
| `setAc` | 1600 |
| `setView` | 1800 |
| `setViewInstant` | 1800 |
| `setYaw` | 1800 |
| `setPitch` | 1200 |
| `orbitStart` | 1100 |
| `orbitDrag` | 900 |
| `pinchZoom` | 900 |
| `orbitEnd` | 2200 |
| `setCtrlMode` | 1500 |
| `setThemeLight` | 1400 |
| `setTyreGlow` | 1400 |

  - 未列在 `holdMap` 和 `passKeys` 中的其它写方法（如 `setRect`）被调用时按默认短时唤醒处理（唤醒当帧立即渲染）。
- **特殊前端状态标记**：
  - `introGateUntil`：调 `playIntro(...)` 后设为 `now + 11500`（ms 时间戳），在该时间之前拦截非紧急交互，防止开场动画被拖动打断。
  - **`dynScene` 动态场景常亮**：当执行 **`setScene('nightShadow')`**（夜·暗影特斯拉动态舞台）时，前端将 `dynScene = true`，**关闭空闲休眠、持续保持渲染循环**（因为该场景有动态路面、车轮滚动与光影动画，停了就像定格照片）；切到其他场景时清除 `dynScene`。
  - **`presentSeq` 与 `setCtrlMode` 切模式防透明机制**：前端切车身/座舱模式（`setCtrlMode`）时，会先将原生 Metal 视图（或对应容器）的 **`alpha` 设为 `0`** 隐藏旧帧，然后**监听/等待原生渲染帧计数 `presentSeq` 递增（确认新场景已经渲染并呈现出新帧）后，再把 `alpha` 恢复为 `1`**。
  - **原生必须实现的配套契约（极其重要）**：
    1. iOS 在 `FilamentBridge` 每次成功 `renderer->render(view)` 并向 `CAMetalLayer` 提交新 drawable（或 `present`）后，递增内部 `presentSeq` 计数器；
    2. **在 `setCtrlMode` / `setScene` 切换后的过渡窗口内（例如 1.5–2 秒），原生必须强制 `CADisplayLink` 连续渲染出若干帧，绝不允许因为 idle 休眠或 `setPaused` 内部标志而不调用 render**，否则 `presentSeq` 不增长，前端 alpha 永远停在 0，屏幕上车模消失！
    3. `setScene('nightShadow')` 与 `playIntro`（含 `rightout` 出场动画）执行期间，原生层自行在内部维护「动画活跃中」标志（不依赖前端计时器准时恢复），动画未播完前 `CADisplayLink` 不停。

### 9.2 生命周期映射表（Android Activity ↔ iOS 场景生命周期）

| Android 回调 | iOS 对应通知/方法 | 原生与前端动作 |
|---|---|---|
| `onResume` | `UIScene.willEnterForegroundNotification` / `sceneDidBecomeActive`（及 `MainViewController.viewWillAppear`） | 恢复 `CADisplayLink.isPaused = false`；清除后台暂停标志；`evaluateJavaScript` 执行 `window.__xrResumeAll && window.__xrResumeAll(); window.__onSysTheme && window.__onSysTheme();`；恢复 BLE 连接/扫描按需重连 |
| `onPause` | `UIScene.didEnterBackgroundNotification`（锁屏/切后台；注意临时拉起系统权限弹窗、极验半屏页不要误触 `didEnterBackground`，用 `scenePhase` 或通知精确区分） | `evaluateJavaScript` 执行 `window.__xrPauseAll && window.__xrPauseAll();`；暂停不必要的渲染帧循环省电；BLE 保持已连接链路与后台模式声明 |
| `onDestroy` / 配置变化 | 主界面 App 生命周期内常驻不销毁（iOS 单根控制器架构，极验页用 `present`/`dismiss` 模态承载） | 避免 Activity 重建导致 3D 重载白屏，iOS 天然无旋转重建问题，锁死 `UIViewController` 方向跟随前端（默认竖屏 portrait） |
| 深浅色切换 `uiMode` | `traitCollectionDidChange`（`userInterfaceStyle` 改变） | 若前端主题设置为自动（非手动锁定主题），回调 `window.__onSysTheme && window.__onSysTheme()`；同步更新原生 `UIVisualEffectView` 样式 |
| 内存警告 | `UIApplication.didReceiveMemoryWarningNotification` | 释放 Filament 中非必要的大尺寸临时纹理缓存/旧磨砂截图缓存（保留当前激活车漆材质与当前展台资源），防 Jetsam 强杀 |

---

## 10. 场景体系、7 大主展台与 23 套场景定义全参数

### 10.1 `sceneDef19` 19 段字段格式与光照系数换算公式

每个场景定义是一个包含 **19 段字符串**的数组（在 `SCENE_DEFS` 静态字符串中以 `|` 分隔存储，前端/原生 `split("|")` 后得到 19 段）。字段含义与物理量换算（已在 `Car3dView.applyScene` 字节码中核实精确乘数）：

| 下标 | 字段名 | 解析方式与换算公式 |
|---|---|---|
| 0 | `key` | 场景唯一 key（字符串，如 `skywhite`） |
| 1 | `nameZh` | 场景中文名（字符串） |
| 2 | `bgTopHex(linear` | 顶部背景色 hex（不带 #，经 `hexLin` 转线性 RGB） |
| 3 | `bgBotHex(linear` | 底部背景色 hex（`hexLin` 转线性 RGB；用于背景渐变或 Skybox 着色） |
| 4 | `skyParamA` | `skyParamA`：传给天空/背景材质 `setParameter` 的参数 A（如 0.85） |
| 5 | `skyParamB` | `skyParamB`：传给天空/背景材质 `setParameter` 的参数 B |
| 6 | `envFactor` | `envFactor`：**IBL 环境光强度 = `r6 * 6200.0`**（lux，喂给 `IndirectLight` 强度） |
| 7 | `sunColorHex` | `sunColorHex`：主太阳光颜色 hex（`hexLin` 转线性 RGB） |
| 8 | `sunIntensityFactor` | `sunIntensityFactor`：**太阳光照度 = `r8 * 11200.0` lux**，调 `LightManager.setIntensity(sunEntity, ...)`（夜间/特定分支另乘 0.52 系数时以 smali 条件分支为准） |
| 9 | `sunDirOrPosX` | `sunX`：太阳光位置/方向 X 分量 |
| 10 | `sunDirOrPosY` | `sunY`：太阳光位置/方向 Y 分量 |
| 11 | `sunDirOrPosZ` | `sunZ`：太阳光位置/方向 Z 分量 |
| 12 | `rimColorHex` | `rimColorHex`：轮廓光（rim light）颜色 hex（`hexLin`） |
| 13 | `rimIntensityFactor` | `rimIntensityFactor`：**轮廓光强度 = `r13 * 36000.0`**，调 **`LightManager.setIntensityCandela`**（单位坎德拉 cd！注意不是 lux） |
| 14 | `rimPosX` | `rimX`：轮廓光位置 X |
| 15 | `rimPosY` | `rimY`：轮廓光位置 Y |
| 16 | `rimPosZ` | `rimZ`：轮廓光位置 Z |
| 17 | `fillOrThirdLightFactor` | `fillOrThirdLightFactor`：**第 3 盏灯强度 = `r17 * 40000.0` cd**，调 `setIntensityCandela` |
| 18 | `sceneTailFloat` | `sceneTailFloat`：场景曝光/饱和度尾系数（实测默认约 0.84–1.08 之间，按 `Car3dView` 消费该下标的赋值点原样应用） |

- **固定辅助灯（所有场景通用补光常量）**：光色固定为 RGB **`(1.0, 1.0, 0.55)`**（偏暖黄色辅光），世界坐标位置 **`(-7.2, 4.6, -7.8)`**（从 `Car3dView.applyScene` 常量读取；具体灯类型 `Point`/`Spot`/`Directional` 与 falloff 参数按 smali `LightManager.Builder` 类型字段设置）。
- **颜色转换 `hexLin`**：hex（6 位）拆成 0..255 三个 sRGB 分量除以 255 后，**转线性空间**（sRGB → linear：`c <= 0.04045 ? c/12.92 : pow((c+0.055)/1.055, 2.4)`），供 Filament `setColor`/`setShadowingEnabled` 等线性颜色接口使用。

### 10.2 7 大首页主展台（前端场景切换器 7 张卡片对应的精确参数）

首页展台卡片列表（与 `Car3dStages` / 前端 7 主展台按钮一致，注意第 1 个 key 是 **`skywhite` 晴空白境**，区别于 23 全场景里的 `studio` 晨湖）：

| 顺序 | key | 中文名 | 渲染舞台类 `stageClass` | 缩略图资产路径（已核对 zip 存在） |
|---:|---|---|---|---|
| 1 | `skywhite` | 晴空白境 | `Car3dSkyStage` | `assets/scene_thumb_skywhite.jpg` |
| 2 | `redwall` | 红墙 | `Car3dRedStage` | `assets/scene_thumb_redwall.jpg` |
| 3 | `dayCity` | 日·城市 | `Car3dCityStage` | `assets/scene_thumb_daycity.jpg` |
| 4 | `whitebox` | 灰凝 | `Car3dDarkStage` | `assets/scene_thumb_whitebox.jpg` |
| 5 | `nightGarage` | 夜·车库 | `Car3dDarkStage` | `assets/scene_thumb_garage.jpg` |
| 6 | `nightLake` | 夜·星河 | `Car3dStarStage` | `assets/scene_thumb_nightlake.jpg` |
| 7 | `nightShadow` | 夜·暗影 | `Car3dTeslaStage` | `assets/scene_thumb_nightshadow.jpg` |

**7 主展台完整 `sceneDef19` 参数展开表**：

| 场景 key | bgTop | bgBot | f4 | f5 | envI | sunColor | sunI | sunXYZ | rimColor | rimI | rimXYZ | f17 | f18 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| `skywhite`（晴空白境） | `c6e0ef` | `dbeaf3` | 0.14 | 0.42 | **0.44** | `ffffff` | **1.18** | -7.5, 10.5, 6.2 | `a9d4ff` | **0.44** | 8.2, 5.0, -8.0 | 0.04 | 0.99 |
| `redwall`（红墙） | `cfe1ef` | `63666b` | 0.95 | 0.02 | **0.38** | `ffe8ce` | **1.50** | -14.5, 8.4, 7.8 | `b7cde8` | **0.50** | 11, 5.2, -9 | 0.08 | 1.00 |
| `dayCity`（日·城市） | `dfe9ef` | `d8dfe4` | 0.72 | 0.08 | **0.40** | `ffffff` | **1.48** | -8, 12, 5 | `aac4ff` | **0.48** | 9, 5, -9 | 0.04 | 0.99 |
| `whitebox`（灰凝） | `121926` | `323c4c` | 0.64 | 0.10 | **0.56** | `d6e1f5` | **0.86** | 6.2, 9.4, -1.2 | `8ba3cc` | **0.46** | -6.0, 2.8, 4.4 | 0.04 | 1.02 |
| `nightGarage`（夜·车库） | `08090d` | `1e2128` | 0.75 | 0.06 | **0.15** | `fff1da` | **0.68** | 0, 9, 0 | `8ea6d8` | **0.28** | 0, 3, -12 | 0.00 | 0.88 |
| `nightLake`（夜·星河） | `010207` | `17130f` | 0.86 | 0.00 | **0.35** | `c8dcff` | **0.68** | -6.5, 8.5, -5.0 | `7fa8e0` | **0.62** | 7.5, 4.5, -8.0 | 0.06 | 1.02 |
| `nightShadow`（夜·暗影） | `232527` | `0b0c0f` | 0.30 | 0.08 | **0.55** | `eef4ff` | **0.86** | 1.8, 10.5, -2.2 | `8a97b0` | **0.34** | -6.0, 4.8, 5.5 | 0.02 | 1.00 |

### 10.3 夜·星河（`nightLake` / `Car3dStarStage`）专属参数与 4 盏补光

`nightLake`（夜·星河）使用 **`Car3dStarStage`** 舞台渲染：

- **核心光照三参数（t73 detail 点名，实测字符串）**：`envI = 0.35`（对应 IBL = `0.35 * 6200 = 2170` lux）、`sunI = 0.68`（对应 sun = `0.68 * 11200 = 7616` lux）、`rimI = 0.62`（对应 rim = `0.62 * 36000 = 22320` cd）；`bgTop=010207`、`bgBot=17130f`、`sunColor=c8dcff`、`rimColor=7fa8e0`、`f17=0.06`、`f18=1.02`。
- **StarStage 额外 4 盏舞台点光/补光 `starStageExactLights`（`params8` 8 元组结构）**：
  - `params8` 每元含义：**`[R, G, B, x, y, z, intensityCandela, fallbackAttenuationMeters]`** —— 前 3 个是 RGB 线性颜色分量，`[3..5]` 是世界坐标位置 `(x,y,z)`，**第 7 个元素（index 6）是坎德拉发光强度 `cd`（如 16000 / 9200）**，**第 8 个元素（index 7）是衰减距离半径/回退距离米数（如 18m、20m、12m），不是色温**！（t73 detail 重点核对项）

| 补光灯标签 | RGB 颜色分量 | 位置 `(x, y, z)` | cd 发光强度（index 6） | 衰减米数（index 7） |
|---|---|---|---:|---:|
| `stageLight1` | `0.66, 0.78, 1.0` | `(-4.4, 5.2, -6.2)` | **16000** | **18 m** |
| `stageLight2` | `0.48, 0.62, 0.92` | `(4.6, 3.2, 5.4)` | **9200** | **20 m** |
| `stageLight3` | `0.3, 0.42, 0.7` | `(0, 2.4, 6.0)` | **2800** | **18 m** |
| `stageLight4` | `1.0, 1.0, 1.0` | `(0, 2.0, 0)` | **0** | **12 m** |

  - 即实测 4 盏补光强度为 **`16000` cd、 `9200` cd、 `2800` cd、 `0` cd（第 4 盏强度为 0，作为预留/占位灯参数保留原样传入）**。
- **其余舞台类说明**：
  - `Car3dSkyStage`（`skywhite` 晴空白境）：干净天空白盒极简背景 + 柔和天光与阴影地面；
  - `Car3dRedStage`（`redwall` 红墙）：加载 **`rw6` 系列贴图**（`assets/enc3d/rw6_c00.webp.enc`..`rw6_c11.webp.enc` 与 `rw6_floor.webp.enc` 共 13 张，D3 密钥解密后作为舞台背景墙分块与地板贴图上传 `Texture`）—— 这是红墙场景专属资产；
  - `Car3dCityStage`（`dayCity` 日·城市）：加载 **`song` 系列贴图**（`assets/enc3d/song_c00.webp.enc`..`song_c11.webp.enc` 与 `song_floor.webp.enc` 共 13 张，D3 密钥解密）构建城市楼群/天际线环幕；
  - `Car3dDarkStage`（`whitebox` 灰凝、`nightGarage` 夜·车库）：暗色质感棚拍/地下车库光效（支持 `SSAA_STEPS` 超采样档位）；
  - `Car3dTeslaStage`（`nightShadow` 夜·暗影）：动态行驶场景（滚动路面贴图/速度线 + 车轮节点旋转动画 + 环境流光，前端 `dynScene=true` 常亮不休眠）。

### 10.4 全部 23 套场景 `SCENE_DEFS` 完整原始表（`Car3d.setScene` 可传入的全部合法 key）

- 23 个合法 key 按 `SCENE_DEFS` 声明顺序为：`studio`, `whitebox`, `lightcrack`, `redwall`, `dayCoast`, `dayCity`, `dayForest`, `nightNeon`, `nightStars`, `nightGarage`, `nightTop`, `trackDusk`, `gradPearl`, `gradDeep`, `gradDusk`, `gradFrost`, `gradMilk`, `gradGraph`, `ctrlBody`, `ctrlCabin`, `skywhite`, `nightLake`, `nightShadow`。
- **t78 防错说明**：`setScene` 必须支持以上 23 个 key（包括前端的 7 主展台 key `skywhite` 以及场景列表中的 `studio`, `lightcrack`, `dayCoast` 等），其中 `ctrlBody` 和 `ctrlCabin` 是车控专用镜头/环境预设（用于车身控制页与座舱控制页的背景与灯光联动）。

| # | key | 中文名 | `bgTop` | `bgBot` | `envI` | `sunI` | `rimI` | 完整原始 19 段 `sceneDef19` 字符串（`|` 分隔） |
|---:|---|---|---|---|---|---|---|---|
| 1 | `studio` | 晨湖 | 2a3140 | 9a9493 | 0.46 | 1.12 | 0.42 | `studio|晨湖|2a3140|9a9493|0.85|0.05|0.46|ffe3c6|1.12|7.5|6.5|-8|9cb8d8|0.42|-7|5|8|0.12|0.96` |
| 2 | `whitebox` | 灰凝 | 121926 | 323c4c | 0.56 | 0.86 | 0.46 | `whitebox|灰凝|121926|323c4c|0.64|0.10|0.56|d6e1f5|0.86|6.2|9.4|-1.2|8ba3cc|0.46|-6.0|2.8|4.4|0.04|1.02` |
| 3 | `lightcrack` | 光缝 | 030303 | 08090a | 0.26 | 0.30 | 0.45 | `lightcrack|光缝|030303|08090a|0.22|0.22|0.26|ffd6a0|0.30|0|3.0|-7.2|9fb2d0|0.45|0|2.2|6.0|0.20|0.94` |
| 4 | `redwall` | 红墙 | cfe1ef | 63666b | 0.38 | 1.50 | 0.50 | `redwall|红墙|cfe1ef|63666b|0.95|0.02|0.38|ffe8ce|1.50|-14.5|8.4|7.8|b7cde8|0.50|11|5.2|-9|0.08|1.00` |
| 5 | `dayCoast` | 日·海岸 | dcebf2 | ffffff | 0.30 | 0.75 | 0.24 | `dayCoast|日·海岸|dcebf2|ffffff|0.82|0.05|0.30|fff1d2|0.75|-12|9|6|8ec4ef|0.24|10|5|-8|0.10|0.84` |
| 6 | `dayCity` | 日·城市 | dfe9ef | d8dfe4 | 0.40 | 1.48 | 0.48 | `dayCity|日·城市|dfe9ef|d8dfe4|0.72|0.08|0.40|ffffff|1.48|-8|12|5|aac4ff|0.48|9|5|-9|0.04|0.99` |
| 7 | `dayForest` | 日·山野 | dde6cf | ffffff | 0.28 | 0.72 | 0.22 | `dayForest|日·山野|dde6cf|ffffff|0.95|0.02|0.28|ffe5b0|0.72|-9|10|8|9fc4d4|0.22|8|4|-10|0.04|0.84` |
| 8 | `nightNeon` | 夜·霓虹 | 0a0714 | 181524 | 0.68 | 0.85 | 1.35 | `nightNeon|夜·霓虹|0a0714|181524|0.24|0.52|0.68|6a78c8|0.85|-7|8|6|ff3aa0|1.35|7|4|-7|0.55|1.08` |
| 9 | `nightStars` | 夜·星空 | 050a16 | 6c6a66 | 0.50 | 2.1 | 0.80 | `nightStars|夜·星空|050a16|6c6a66|0.72|0.06|0.50|c4d8ff|2.1|-6|9|-8|718cff|0.80|7|4|8|0.00|1.05` |
| 10 | `nightGarage` | 夜·车库 | 08090d | 1e2128 | 0.15 | 0.68 | 0.28 | `nightGarage|夜·车库|08090d|1e2128|0.75|0.06|0.15|fff1da|0.68|0|9|0|8ea6d8|0.28|0|3|-12|0.00|0.88` |
| 11 | `nightTop` | 夜·顶光 | 0a2f27 | 0d1114 | 0.40 | 3.0 | 0.45 | `nightTop|夜·顶光|0a2f27|0d1114|0.72|0.06|0.40|eaf4ff|3.0|0.5|8|0.8|35b4ac|0.45|7|4|-9|0.00|1.05` |
| 12 | `trackDusk` | 竖版·赛道 | 120405 | 050508 | 0.00 | 1.7 | 1.25 | `trackDusk|竖版·赛道|120405|050508|0.98|0.00|0.00|d6e4ff|1.7|9|6.5|11|ff5a22|1.25|-7|3.2|-13|0.25|1.04` |
| 13 | `gradPearl` | 渐·月白 | f4eee4 | f3ece2 | 0.16 | 0.74 | 0.30 | `gradPearl|渐·月白|f4eee4|f3ece2|0.95|0.00|0.16|fff4e6|0.74|-7|9|7|c9dcff|0.30|6|5|-9|0.10|0.85` |
| 14 | `gradDeep` | 渐·深海 | 0d3443 | 0d3443 | 0.52 | 1.80 | 1.40 | `gradDeep|渐·深海|0d3443|0d3443|0.75|0.05|0.52|bfe2ff|1.80|-7|8|7|4fd8ff|1.40|7|3|-8|0.35|1.00` |
| 15 | `gradDusk` | 渐·暮砂 | e8d5c3 | e8d5c3 | 0.14 | 0.82 | 0.32 | `gradDusk|渐·暮砂|e8d5c3|e8d5c3|0.90|0.00|0.14|ffd5ae|0.82|-8|7|6|9fc4dd|0.32|8|5|-9|0.10|0.86` |
| 16 | `gradFrost` | 渐·霜青 | eef6f5 | e9f2f1 | 0.15 | 0.68 | 0.28 | `gradFrost|渐·霜青|eef6f5|e9f2f1|0.94|0.00|0.15|f4f9ff|0.68|-7|9|7|d8f2ff|0.28|6|5|-9|0.08|0.84` |
| 17 | `gradMilk` | 渐·奶杏 | fbf3ea | f3e9dd | 0.14 | 0.70 | 0.28 | `gradMilk|渐·奶杏|fbf3ea|f3e9dd|0.94|0.00|0.14|fff0dc|0.70|-8|8|6|cfe0ff|0.28|8|5|-9|0.08|0.84` |
| 18 | `gradGraph` | 渐·雾灰 | c6cccf | bfc6ca | 0.18 | 0.72 | 0.30 | `gradGraph|渐·雾灰|c6cccf|bfc6ca|0.92|0.02|0.18|f2f7ff|0.72|-7|8|7|cfe3ff|0.30|7|4|-8|0.08|0.86` |
| 19 | `ctrlBody` | 车身 | 050912 | 0a1320 | 0.44 | 1.08 | 0.28 | `ctrlBody|车身|050912|0a1320|0.94|0.00|0.44|bfd4ff|1.08|7.2|14.0|8.2|b4c8e0|0.28|-8|5|-9|0.00|0.88` |
| 20 | `ctrlCabin` | 座舱 | 070a12 | 070a12 | 0.64 | 1.17 | 0.52 | `ctrlCabin|座舱|070a12|070a12|0.95|0.00|0.64|eef4ff|1.17|0.74|9.0|1.04|9ab8e8|0.52|-5|6|-5|0.00|1.06` |
| 21 | `skywhite` | 晴空白境 | c6e0ef | dbeaf3 | 0.44 | 1.18 | 0.44 | `skywhite|晴空白境|c6e0ef|dbeaf3|0.14|0.42|0.44|ffffff|1.18|-7.5|10.5|6.2|a9d4ff|0.44|8.2|5.0|-8.0|0.04|0.99` |
| 22 | `nightLake` | 夜·星河 | 010207 | 17130f | 0.35 | 0.68 | 0.62 | `nightLake|夜·星河|010207|17130f|0.86|0.00|0.35|c8dcff|0.68|-6.5|8.5|-5.0|7fa8e0|0.62|7.5|4.5|-8.0|0.06|1.02` |
| 23 | `nightShadow` | 夜·暗影 | 232527 | 0b0c0f | 0.55 | 0.86 | 0.34 | `nightShadow|夜·暗影|232527|0b0c0f|0.30|0.08|0.55|eef4ff|0.86|1.8|10.5|-2.2|8a97b0|0.34|-6.0|4.8|5.5|0.02|1.00` |

---

## 11. 原生界面组件：磨砂双兜底、底部玻璃导航栏 GlassNav 与系统交互

### 11.1 磨砂玻璃双兜底实现结构汇总（详见 2.6 与 3.5）

- **视图层级（从底到顶）**：
  1. 背景底色容器 UIView（随 `setThemeLight` 显示 `DARK_BG` 或 `LITE_BG` 对应的 sRGB 背景色，防止 3D 首帧未出时白屏/黑屏闪烁）；
  2. Filament Metal 视图容器（默认铺满全屏，`setRect` 时调整 frame 与 visibility）；
  3. `ModalBlurOverlay`（原生磨砂层容器，内含一个或多个 `UIVisualEffectView`）：由 `Car3d.setModalBlurRect(l,t,w,h,r,enabled)` 与 `setBackdropBlur` 驱动显隐、位置尺寸与圆角；
  4. 透明 `WKWebView`（`isOpaque=false`, `backgroundColor=.clear`, `scrollView.backgroundColor=.clear`）铺满全屏（或按前端安全区 inset 由 CSS 控制内边距）；
  5. 原生底部玻璃导航栏 `GlassNavOverlay`（默认位于 WebView 上层底部，若前端使用纯 H5 底栏时 `GlassNav.onVisible(0)` 会将其隐藏 —— 遵循前端 `onVisible` 指令）。
- **双向同步闭环**：前端弹窗打开 → 调 `ModalGlass.setModalOpen(true, light)` 或 `ModalGlass.capture(light)` + `Car3d.setModalBlurRect(...)` → iOS `ModalBlurOverlay` 显示原生毛玻璃，同时截图合成管线产出非空 JPEG dataURL 回调 `__rstarApplyGlass` → 前端写入 `--rstar-glass-img` 显示 CSS 磨砂。两条链路互为备份，缺一不可。

### 11.2 底部玻璃导航栏 `GlassNav`（`GlassBar` 对应物）

- **原生表现**：Android `GlassBar` 是一个自绘 `Canvas` View（使用 `sans-serif-medium` 字体绘制文字，5 个 tab 槽位）。从 `GlassBar.<init>` 常量池提取到的 tab 标识与文案为：内部标识 `'plus'`（中央加号按钮）、中文标签 `'车控'`、`'我的'`、`'首页'`（另有第 4/5 个常规入口及 `'pCtrl'`, `'pMe'`, `'pHome'` 页面/状态标识）。iOS 若实现原生 `GlassNavOverlay`，用 `UIVisualEffectView`（毛玻璃胶囊圆角底栏）+ 按钮组实现；**当 `GlassNav.onVisible(0)` 时隐藏原生底栏让前端 H5 底栏显示，避免双底栏重叠**。
- **8 个桥方法行为要点**：`onDirty()` 标脏重绘；`onKeyboard(I)` 键盘避让；`onPlusIcon(String)` 切中央加号图标；`onScroll()` **原生 130ms 节流** post 主线程；`onTab(String)` 选中 tab；`onTheme(I)` 主题；`onVisible(I)` 显隐；**`tabGeom()` 同步返回 `tabGeomCache` 字符串**。
- **`tabGeomCache` 精确格式（从 `GlassBar.drawTabs` 字节码末尾 StringBuilder 提取）**：**4 个 `float` 值用英文逗号 `,` 连接**（格式 `f1 + "," + f2 + "," + f3 + "," + bar.width()`，无括号无空格），4 个 float 依次为 drawTabs 中算出的三个坐标/间距 float 变量和底栏矩形 `bar.width()`。iOS `tabGeom()` 在底栏完成布局（`layoutSubviews`）后按同规则更新缓存字符串（未计算前返回 `""` 空串或同格式 `"0.0,0.0,0.0,0.0"` —— 建议布局后必定刷新为真实 4 浮点值，返回 Swift `String`）。

### 11.3 定位、键盘、返回、震动、选头像、车牌、外部打开

| 能力 | iOS 原生实现要求 |
|---|---|
| 定位 `myLoc()` | `CLLocationManager`（Info.plist `NSLocationWhenInUseUsageDescription`），后台缓存最新 `location`；`myLoc()` 同步返回 `"<latitude>,<longitude>"`（英文逗号分隔两个十进制浮点字符串，例如 `"30.2741,120.1551"`；无定位权限或暂无定位时返回空串 `""` 或缓存最后值，不抛异常） |
| 键盘高度 `__kbInset` | 监听 `UIResponder.keyboardWillChangeFrameNotification` / `keyboardWillHideNotification`：取 `userInfo[UIKeyboardFrameEndUserInfoKey]` 的 CGRect 转换到 `view` 坐标系，算出遮挡 WebView 底部的 `pt` 高度（若被弹窗 inset 挡住则扣除底部安全区重叠），**乘以 `view.window?.screen.scale ?? UIScreen.main.scale` 转为物理像素**后调用 `window.__kbInset(<pxInt>, <true/false>)` |
| 返回拦截 `__onBack` | 支持屏幕左边缘右滑手势（自定义返回按钮或边缘手势触发时先 `evaluateJavaScript("(window.__onBack && window.__onBack())?'true':'false'")`，若返回 `'true'` 则不执行任何退出操作；若 `'false'` 且无模态页则按前端首页逻辑处理，主界面为根控制器通常无需退出 App） |
| 震动 `vib(I)` | 按 `I` 毫秒或档位值映射 `UIImpactFeedbackGenerator(style: .light/.medium)` 或 `UINotificationFeedbackGenerator`，在主线程触发 |
| 选头像 `pickAvatar()` | 用 `PHPickerViewController`（`PHPickerConfiguration` 选 1 张图片，无需相册权限弹窗）→ 取出 `UIImage` 缩放到合理边长（如最长边 512）→ `jpegData(compressionQuality: 0.85)` → Base64 拼 `data:image/jpeg;base64,` → 主线程执行 `window.__avatarRaw('<dataUrl>')`（动态字符串经 `jsStr` 转义） |
| 车牌 `askPlate()` | 用原生 `UIAlertController`（textField 预填 `cfg.plate`）或自定义车牌键盘弹窗，确认非空后先持久化 `plate`（`set` 白名单内允许写）并主线程回调 `window.__plateSaved('<车牌>')` |
| 系统深色 `sysDark()` | `view.traitCollection.userInterfaceStyle == .dark` 返回 JS boolean `true`/`false` |
| `top()` / `bottomGap()` | `top()` 返回顶部安全区 `view.safeAreaInsets.top`（String）；`bottomGap()` 返回底部安全区 `view.safeAreaInsets.bottom`（String）；在 `viewSafeAreaInsetsDidChange` 后调用 `__rstarSyncBridge` 推送热缓存更新 |

---

## 12. 桌面小组件（Android AppWidget → iOS WidgetKit）完整数据与指令契约

### 12.1 Android 小组件架构与共享存储取证

Android 侧 6 个小组件核心类（位于 `apk_full/smali/com/doubao/xingrui/`）：
- `WidgetProvider.smali`（标准尺寸 Provider，布局 `widget_car_v2`）
- `WidgetSmallProvider.smali`（小尺寸 2×2 Provider，布局 `widget_car_2x2`）
- `WidgetCarRenderer.smali`（车模渲染器：根据当前车漆 `paint`、是否哑光 `matte`、底图与遮罩在 Bitmap 上染色绘制车辆）
- `WidgetCommandRouter.smali`（命令路由器：Intent extra 键名为 `"cmd"`，关联标识 `"xingrui"`，读写 SharedPreferences 键 `"widget_cmd"`）
- `WidgetActionActivity.smali`（透明中转 Activity：处理 `widget_cmd`、`widget_hb`，日志 tag `XrWAct`；分支字符串含 `silent`（静默模式，不亮屏拉起主界面）、`need-app`（前端未就绪需拉起主 App）、`boot-main`、`pi-sent`、`pi-fail`、`parse-fail`）
- `WidgetActionReceiver.smali`（广播接收器：处理 `widget_action` 动作与 `geely_widget` 事件，含 `pending_action`、`busy`、`action`、`context` 等键）

**Android SharedPreferences 文件名：`xingrui`**（小组件相关读写均在该 prefs 文件）。核心键：

| SharedPreferences 键（`xingrui`） | 写入方 | 读取方 | 内容与 iOS 映射 |
|---|---|---|---|
| `widget_state` | **前端 JS**：通过免授权分支 `Android.dkble('widgetState', jsonStr)` → `WidgetProvider.saveAndRefresh(ctx, jsonStr)` | 小组件渲染器 | JSON 字符串，实测读取的字段键：`model`（车型/车漆模型信息）、`paint`（车漆色 hex，渲染时读取）、`matte`（是否哑光布尔/字符串）、`range`（续航里程数）、`rangeUnit`（单位字符串如 `"km"`）、`loc`（位置/地点文字）、`cabinTemp`（车内温度数值/字符串）、`fuelPct`（油量百分比）、`has`（是否有有效车辆数据布尔标记）、`lock`（车锁状态）、`engine`（发动机状态）、`ac`（空调状态）、`trunk`（后备箱状态）、`win`（车窗状态）。**iOS 映射**：`dkble` 的 `widgetState` 分支把该字符串原样写入 App Group `group.com.rstar.carcontrol` 共享容器键 `widget_state` 并调 `WidgetCenter.shared.reloadAllTimelines()` |
| `widget_hb` | 前端 JS：`dkble('widgetHb', ...)` | 小组件 | 心跳时间戳（判断 App 存活/前端活跃时间），iOS 写 App Group `widget_hb` |
| `widget_cmd` | 小组件按钮点击（`WidgetCommandRouter` / `WidgetActionReceiver`） | **主 App 前端 JS**：调用 `Android.widgetCmd()` | 待执行命令字符串（一次性消费：读出即删）。iOS 由 Widget Intent 或深链写入 App Group `widget_cmd`，主 App `widgetCmd()` 桥读出后**立即删除该键**再返回字符串 |
| `widget_state` 内或 prefs 中的 `webReady` / `widget_ack` | 前端 WebView 加载就绪通知 / `dkble('widgetAck')` | `WidgetActionReceiver` / `WidgetActionActivity` | `webReady` 为真时小组件可直接静默下发 `widget_cmd` 由前端执行；不为真（前端未加载）时小组件需拉起主 App（iOS 上 iOS 15/16 用 URL 深链拉起；iOS 17+ AppIntent `openAppWhenRun = true` 打开 App 并写 `widget_cmd`） |
| `w_theme_<appWidgetId>` | 小组件皮肤切换按钮（`light` / `dark` / `auto`） | `WidgetProvider` | 每个小组件实例的主题设置：`light`（浅色皮肤）、`dark`（深色皮肤）、`auto`（跟随系统明暗自动切换），自动模式读取系统 `isNight` 或前端写入的主题状态 |

### 12.2 小组件动作指令字符串与按钮资源（`WidgetActionReceiver` 字节码提取）

- **支持的动作 `cmd` 值**（`WidgetActionReceiver` 常量池精确字符串）：
  - **`lock`**（锁车/控车动作 1）、**`start`**（启动动作/引擎相关）、**`ac`**（空调开关）、**`trunk`**（后备箱开启）、**`find`**（寻车鸣笛闪灯）、**`refresh`**（刷新车况 —— 触发后前端调 `Android.ngRefresh()` 刷新并把新 `widget_state` 写回）
  - **`open`**（打开主 App 动作）、**`light` / `dark` / `auto`**（**切换小组件皮肤主题**三档，分别写 `w_theme_<id>`，不是发给车控的指令，由 Provider 本地消费！）
- **按钮 drawable 资源 ID（用于绘制按钮图标及按下/高亮态）**：`widget_btn_theme`（皮肤切换按钮）、`widget_btn_auto` / `widget_btn_auto_on`、`widget_btn_light` / `widget_btn_light_on`、`widget_btn_dark` / `widget_btn_dark_on`（`light/auto/dark` 三主题按钮普通态与 `_on` 选中态）；背景与舞台光晕资源：`widget_bg`、`widget_bg_auto`、`widget_bg_light`、`widget_bg_dark`（默认/三主题背景图）以及 `widget_stage_glow`、`widget_stage_glow_auto`、`widget_stage_glow_light`、`widget_stage_glow_dark`（舞台发光底衬）。
- **渲染车模资源与尺寸参数**：车模底图/遮罩在 `res/drawable-nodpi/` 下的 `widget_*` PNG（t74 `sync_assets.py` 必须把这些 `widget_*.png` 和 `drawable-nodpi/widget_*` 里的 PNG 全部从 `apk_full/res` 拷入 iOS `SharedWidgetAssets/` 并打入主 App 和 Widget Extension 双 target，供 SwiftUI/CoreGraphics 读取）；`WidgetProvider` 字符串里还有 `widget_car_2x2`、`widget_car_v2` 布局标识。

### 12.3 iOS WidgetKit 落地方案（t80 直接按此实现）

- **Target**：新增 `RstarWidgetExtension`（WidgetKit Extension，SwiftUI 生命周期 `WidgetBundle`），Bundle ID `com.rstar.carcontrol.widget`，与主 App 共享 App Group **`group.com.rstar.carcontrol`**（两个 target 的 `.entitlements` 都配 `com.apple.security.application-groups` = `[group.com.rstar.carcontrol]`，云端打包需开发者账号开启 App Groups 能力）。
- **共享读取层 `WidgetSharedStore.swift`**：封装 `UserDefaults(suiteName: "group.com.rstar.carcontrol")`：
  - 主 App 侧：① `dkble('widgetState', arg)` 免授权分支写 `widget_state` 并 `WidgetCenter.shared.reloadAllTimelines()`；② `dkble('widgetHb')` 写 `widget_hb`；③ `Android.widgetCmd()` 同步从该 suite 读 `widget_cmd`，非 nil 则先 `removeObject(forKey: "widget_cmd")` 再返回该字符串（空返回 `""`）—— **保证与 Android SharedPreferences 一次性消费语义完全一致**；
  - Widget Extension 侧：`TimelineProvider` 在 `getSnapshot` / `getTimeline` 中读取 `widget_state` JSON 与 `w_theme` 渲染 SwiftUI 视图；无数据时展示占位演示车模或「打开 R星车控同步车辆状态」提示。
- **UI 还原（两种尺寸对应 Android `2x2` 与 `v2`）**：
  - `.systemSmall`（对应 `widget_car_2x2`）：车模大图居中 + 续航 `range` + `rangeUnit` + 车型/车牌标签 + 1 个核心快捷按钮（锁车 `lock`）；
  - `.systemMedium`（对应 `widget_car_v2`）：左侧/上方车模染色渲染图（用共享的底图+遮罩按 `paint` hex 染色，`matte` 为真时不叠加高光滤镜），周围环绕续航 `range km`、车内温度 `cabinTemp`、油量 `fuelPct%`、位置 `loc` 摘要，底部一排 4 个圆角按钮（`lock` 锁车、`ac` 空调、`trunk` 后备箱、`find` 寻车）+ 皮肤/刷新入口；
  - 背景按 `w_theme`（`light`/`dark`/`auto`）选择深浅色渐变与 `widget_stage_glow*` 光晕素材，风格与原 Android 小组件一致。
- **交互触发**：
  - **iOS 17+**：用 `Button(intent: RstarWidgetCommandIntent(command: "lock"))`（`AppIntent`）→ 在 `perform()` 中把 `command` 写入 App Group `widget_cmd`；若命令为 `refresh` 或需要前端在线链路，设置 `openAppWhenRun = true` 唤起主 App，主 App `applicationDidBecomeActive` / 页面 ready 后前端轮询 `widgetCmd()` 立即拿到命令并走 `ngMap`/`ngCtrl` 执行，执行后前端调 `dkble('widgetAck')` 并可回写新 `widget_state`。
  - **iOS 15–16 兼容兜底**：通过 `Link(destination: URL(string: "rstar://widget?cmd=lock")!)` 或 `.widgetURL(...)` 触发主 App `onOpenURL` → 原生解析 query `cmd` 写入 App Group `widget_cmd` → 前端就绪后 `widgetCmd()` 消费。

---

## 13. iOS 工程结构规划、CI 构建与 t74–t84 任务映射

### 13.1 目录与文件清单（全部位于 `D:\RSTAR\ios\`，不触碰任何 Android 目录）

```text
D:\RSTAR\ios\
├── project.yml                         # XcodeGen 工程定义（主 App + Widget Extension + 测试 target）
├── Info.plist                          # 权限文案、UIBackgroundModes、LSApplicationQueriesSchemes、URL Scheme rstar
├── Rstar.entitlements                  # App Groups: group.com.rstar.carcontrol
├── RstarWidget.entitlements            # 小组件 App Groups
├── .github/workflows/build-ios.yml     # CI 构建 workflow（t74）
├── scripts/
│   └── sync_assets.py                  # 从 APK zip 拷 33 个 .enc + 36 明文资产 + 图标 + widget 图（禁拷 114B 假壳当页面）
├── Vendor/                             # CI 下载/解压 filament-*-ios.tgz 预编译库与 include 头（不入 git 大文件或走 CI 缓存）
├── Resources/                          # 由 sync_assets.py 填充：enc/, enc3d/, fab/, scene_thumb_*.jpg, ui.css 等
├── SharedWidgetAssets/                 # widget_*.png 车模底图遮罩、图标，共享给 App 与 Widget Extension
├── Sources/                            # 主 App（Swift + ObjC++）
│   ├── App/                            # RstarApp.swift / AppDelegate.swift / SceneDelegate 或 SwiftUI App 生命周期
│   ├── Web/                            # MainWebViewController.swift, AssetSchemeHandler.swift, SecurityGuard.swift (URL 白名单)
│   ├── Bridge/                         # JsBridgeShim.js, WebBridgeRouter.swift, BridgeStore.swift (20键 set/UserDefaults/cfg)
│   ├── Net/                            # GeelySigner.swift (Ngw 21键), CASigner.swift (CA华为头), RSACryptor.swift, NgwApi.swift, CAApi.swift, LoginFlow.swift, CaptchaViewController.swift
│   ├── License/                        # LicenseGuard.swift (Ed25519票据/6状态/4接口), KeychainStore.swift, AssetCrypto.swift (FG/D3 AES-GCM)
│   ├── DK/                             # DkNet.swift, DkCert.swift (DER CSR), DkFlow.swift (签名变体/业务码), DkApi.swift
│   ├── BLE/                            # XrBleKeyApi.swift (事件队列240/poll), DkBleEngine.swift (CoreBluetooth), DkCrypto.swift (D0/KDF/AES-CBC 0x30补齐), DkFrames.swift (重组/APDU), Dk15Auth.swift, Dk20Pqc.swift
│   ├── Glass/                          # ModalBlurOverlay.swift (UIVisualEffectView双兜底), GlassNavOverlay.swift
│   └── Filament/                       # Car3dBridgeSwift.swift, FilamentBridge.h, FilamentBridge.mm, PaintRecipes.swift, ScenesData.swift, IntroPlayer.swift, BodyActions.swift, HeadLampRenderer.swift
├── Widget/                             # RstarWidget.swift, WidgetIntents.swift (AppIntent), WidgetSharedStore.swift, CarTintView.swift
├── Tests/                              # GeelySignTests.swift (Ngw/VIN向量), AssetCryptoTests.swift (FG/D3基准SHA), DkCertTests.swift, LicenseTicketTests.swift
└── docs/                               # 本规格书 IOS_PORT_SPEC.md 与 spec_data/*.json
```

### 13.2 `JsBridgeShim.js` 实现要点（t75 交付物，须 `node --check` 通过）

- 注入时机：`WKUserScript(source: shimJS, injectionTime: .atDocumentStart, forMainFrameOnly: true)`。
- 用 `var` / 普通对象字面量构建四个全局对象 `window.Android`、`window.Car3d`、`window.GlassNav`、`window.ModalGlass`（都是普通可写 `window` 属性，前端后续覆盖 `window.Car3d = wrapped` 完全自由）：
  - 非同步返回方法（`:V`）：`function(){ __post('android', '方法名', Array.prototype.slice.call(arguments)); }`（Car3d 用 `'car3d'`，GlassNav 用 `'glassNav'`，ModalGlass 用 `'modalGlass'`；`window.webkit.messageHandlers[bridgeName].postMessage({m:method, a:args})`，包 try/catch 防消息通道未就绪时报错中断页面脚本）。
  - 同步返回方法（见 2.1 第 3 条列表）：内部调 `__sync('android', name, args, retType)`，先查热缓存（仅纯缓存型方法如 `cfg/licStatus/ngStatus/ngInfo/ngVehicles/vehRaw`），否则调 `window.prompt('__rstar_sync__:' + JSON.stringify({b:b, m:name, a:args}), '')` 同步拿原生字符串并按 `retType` 转换（`String` 直返原串，`Z` 转布尔，`I` 转整数）。同时暴露 `window.__rstarSyncBridge = function(name, val){ __cache[name] = val; }` 供原生推送刷新。
- `Car3d` 必须包含全部 29 个方法（28 核心 + `homeScrollInfo`）；`Android` 严格 45 个（不许多 `btCar`）；`GlassNav` 严格 8 个；`ModalGlass` 严格 2 个。自检脚本可用 Node `vm` 沙箱加载 shim 后提取 `Object.keys(sandbox.Android)` 与 `spec_data` JSON 对比集合完全相等。

### 13.3 XcodeGen `project.yml` 与 CI 构建要点（t74）

- **XcodeGen**：工程目录只放 `project.yml`（CI 上 `brew install xcodegen` 后 `xcodegen generate` 生成 `.xcodeproj`，避免把几百 KB 的 pbxproj 手写出来易错）。
  - 主 App target：`type: application`，`platform: iOS`，`deploymentTarget: "15.0"`，`sources` 包含 `Sources`（按路径自动识别 `.swift` 与 `.mm`）、`Resources`、`SharedWidgetAssets`（resources build phase），`info` 指向 `Info.plist`，`entitlements` 指向 `Rstar.entitlements`，链接 Vendor 下 Filament 静态库（`libfilament.a`, `libgltfio.a`, `libgltfio_core.a`（若包内拆分）, `libfilaflat.a`（若运行时不编译材质可不需要）, `libbackend.a`（若合并发行版静态库名以 tgz 实际内容为准）以及系统 framework：`Metal`, `MetalKit`, `QuartzCore`, `UIKit`, `WebKit`, `CryptoKit`（自动）, `Security`, `CoreBluetooth`, `CoreLocation`, `PhotosUI`, `WidgetKit`（Widget 侧）, `AppIntents`（Widget 侧）与系统 C++ 运行库 `-lc++`）。
  - 编译 flag：`.mm` 文件与 `FilamentBridge` 相关配置开启 `-fobjc-arc`（Xcode 默认 ARC）与 C++17/20（Filament 新版需要 `-std=c++17` 或 `c++20`），`HEADER_SEARCH_PATHS` 指向 `Vendor/include`（若 include 下有 `filament` 子目录，Filament 官方 iOS tgz 通常结构为 `include/filament/...` 或 `include/filament/...` 以实际解压目录配置）。`ENABLE_BITCODE = NO`（现代 Xcode 必须关 Bitcode）。
- **GitHub Actions `.github/workflows/build-ios.yml`**：macOS runner（如 `macos-14` / `macos-15`），步骤：checkout → 安装 xcodegen → 下载指定版本 Filament iOS tgz 并解压到 `ios/Vendor` → Python 运行 `scripts/sync_assets.py`（拉取/使用仓库内基线 APK 输入源，**注意云端构建不能在 CI 上直接访问本机 `D:\RSTAR` 盘符** —— 因此 `sync_assets.py` 在本地运行时从 `D:\RSTAR\dist\rstar_v1.0.apk` 抽取生成 `Resources/` 并把这些生成资产**纳入仓库提交**（或打包成 release 附件供 CI 下载），确保 CI 无需本机路径即可构建）→ 若配置签名证书/PAT/开发者账号 secrets 则签名打包 IPA，未配置签名则先跑 `xcodebuild -project ... -scheme Rstar -sdk iphoneos -configuration Release build CODE_SIGNING_ALLOWED=NO`（**无签名构建验证编译通过**）+ 单元测试 → 上传 artifact。后续到 **t82 `type=ask`** 再让用户拍板云端方案与签名凭据。

### 13.4 任务依赖与验收对照（t73 → t84）

| 任务 | 依赖 | 类型 | 核心交付与验收 |
|---|---|---|---|
| `t73` | `[]` | 本地盘点 | **本文档 `D:\RSTAR\ios\docs\IOS_PORT_SPEC.md`**：覆盖 45 Android + 28(+1) Car3d + 8 GlassNav（外加 ModalGlass 2、gt4Notify 1）桥接口、Ngw 21 键签名、DkBle 11 UUID 与握手流程、18 车漆 / 7 展台真实参数、CoreBluetooth 边界，未改任何 Android 文件 |
| `t74` | `t73` | 本地工程 | XcodeGen `project.yml`、`Info.plist`、entitlements、`build-ios.yml`、`sync_assets.py` 并**实跑退出码 0**（33 个 `.enc` + 36 明文资产 + 图标 + widget 图齐全、不拷 114B 假壳当页面） |
| `t75` | `t74` | 本地前端桥 | `JsBridgeShim.js`（`node --check` 通过、普通可写对象、热缓存+prompt 同步、45/29/8/2 精确签名）+ `AssetSchemeHandler` + `AssetCrypto`（FG/D3 AES-GCM 解密基准断言通过）+ `ModalGlass` 磨砂双兜底骨架 |
| `t76` | `t74` | 本地云控 | Ngw 21 键签名与 VIN AES-CBC（`GeelySignTests` 对本文测试向量通过）、CA 华为头签名、RSA 密码加密、车云接口、登录状态机与极验独立 WebView（`gt4Notify` 5 分支） |
| `t77` | `t74` | 本地 BLE/DK | CoreBluetooth BLE 栈（UUID、MTU 自适应、withoutResponse 背压、State Restoration、无 MAC 用 peripheral UUID）、`D0` 密码学（CBC 0x30 补齐、GCM AAD=IV）、KDF、DK1.5/DK2.0 握手状态机、`DkFlow` 签名变体 `0..3` 错重试与 `1051P004` 最小集、`XrBleKeyApi` 240 事件队列 `dkblePoll` |
| `t78` | `t74` | 本地 3D | Filament `.mm` 桥接与 GLB 内存解密加载、18 车漆 `recipe10`、11 `VIEWS`、9 `INTROS`（含 rightturn/rightout）、17 playAct 与节点、11 内饰、cabin 剖切（11 保留子串）与 tyreGlow（前 4 参 tyreWarn + 第 5 simMode）、`Car3dHeadLamp` 4 材质/灯带贴图/流水转向 |
| `t79` | `t78` | 本地展台 | 7 大主展台（Sky/Red/City/Dark/Star/Tesla Stage，StarStage 16000/9200 补光与 0.35/0.68/0.62 参数）+ 23 全场景、按需渲染与 `presentSeq`/alpha 防白闪、`dynScene`（nightShadow 常亮） |
| `t80` | `t74` | 本地小组件 | WidgetKit Extension + App Group 共享 `widget_state` / `widget_cmd`（一次性消费）/ `widget_hb` + 车漆染色渲染 + 按钮动作指令 |
| `t81` | `t75,t76,t77,t79,t80` | 本地 shell 预检 | 离线预检脚本校验 45/29(28)/8 桥集合精确匹配、`node --check` shim、无 `<用户目录>` 硬编码泄漏、YAML 可解析、Android 基线 APK 哈希仍为 `cd0f49c4313b01222e19bda7b9828fac969aab9c9690d9647fed2c931e9e8d8a`（17,959,958 B） |
| `t82` | `t81` | **`ask`（必须停下问用户）** | **停下来向用户确认 3 件事**：① 云端打包方案 A/B（GitHub Actions macOS 托管 runner 还是用户自有云 Mac/其它 CI）；② 代码托管仓库地址与推送凭据 PAT（是否有私有仓库、是否允许新建/推送 `ios/` 代码）；③ 最终 Bundle ID（默认建议 `com.rstar.carcontrol`，以及 App Group / 推送或后台能力是否已在其 Apple Developer 账号配置）与签名证书方式（Ad Hoc / Development / TestFlight）。**未获明确授权前严禁外推代码、严禁自建远端仓库** |
| `t83` | `t82` | 云端构建 | 按用户确认的云端方案推送并触发构建 IPA，收集构建日志修复编译问题 |
| `t84` | `t83` | IPA 交付 | 拿到可安装 `.ipa` 后用 **`present_files` 单本地绝对路径文件卡片**交付（不在正文写裸路径或链接标签），附签名方式与安装说明 |

---

## 附录 A. 机器可读证据 JSON 索引（`D:\RSTAR\ios\docs\spec_data\`）

| 文件 | 内容与用途 |
|---|---|
| `bridge_interfaces_exact.json` | 45+8+29+2+1 桥接口精确参数签名 `paramsSig` / 返回签名 `retSig`（t81 正则比对与 t75 shim 生成数据源） |
| `bridge_interfaces.json` | 早期桥接口汇总记录 |
| `paint_recipes_18.json` | 18 款车漆 `recipe10` 完整配方、参数含义、基色公式、71 条 `paIntMigrate` 迁移表、`paintRecipeDefault` |
| `car3d_static_tables.json` | `VIEWS`（dict 11）、`INTROS`（9 套含 cam 6 元组/exp/motion/cues）、`INTERIOR_KEYS`/`INTERIOR_SCHEMES`（11 项 8 段）、`SCENE_DEFS`（23 条）、`DARK_BG`/`LITE_BG`/`SSAA_STEPS`/`AO_MODE_LABELS`/`CHROME_MODE_LABELS`/`TAIL_STEPS`/`HEAD_LAMP_GLB`/`TAIL_ROLE`/`TAIL_EMI_TRIM`/`TAIL_ALB_TRIM`/`FLAKE_UV_MAT3` |
| `scenes_primary_7.json` | `fields19` 19 字段含义、`primary7` 7 主展台精确参数、`allScenes23` 23 场景 dict、`starStageExactLights` 4 盏补光参数 |
| `actions_and_intros.json` | 17 个 `playAct` 支持 key、节点目标、复位延迟 `[0,1900,4600,6000]`、cabin 保留 11 子串与层掩码规则、`bodyOpen` 键、INTROS cue 结构说明 |
| `t73_extra_methods.json` | `D0` 15 方法签名与字节码方法、`frame_reasm_methods`（含 `u0.1.smali` 97B KDF 完整指令）、`Car3dHeadLamp` 13 方法头与 `headlamp_methods` 字节码行、`hideMatch_body`、`JsBridge_setTyreGlow_body`、`Car3dView_5Z_bodies`、`applyAct_method`、ModalGlass 方法源码等 |
| `ble_gatt_and_dk_notes.json` | `uuidFields` 11 个 GATT UUID 字段映射、`instanceUuidFields` 与 BLE 角色方法笔记 |
| `dk_cloud_and_cert.json` | `DkFlow/DkNet/DkCert/DkApi` 75/23/23/6 个方法摘要、`verified_details`（`signVariants_full`, `signedDkExact_full`, `sigErr`, `alreadyAccepted`, `trace`, `csrPem_full`, `csr_oid_arcs`, `timeouts_ctx`, `DkNetResp` 等完整 smali 与 `apk_assets_zip` 69 项清单） |
| `asset_crypto_keys.json` | FG / D3 资产密钥与 AES-256-GCM 布局取证记录 |
| `security_and_webget.json` | `SecurityGuard` URL 白名单、`interceptAsset` 与 `webGet` 取证记录 |
| `bridge_dk_ble_poll.json` | `Bridge.dk` / `dkble` / `dkblePoll` 方法字节码证据 |
| `xrble_api_and_denyfeat.json` | `XrBleKeyApi` `call`/`poll`/`pushEvent` 与 `LicenseGuard.denyFeat`/`requireFeat` 字节码证据 |
| `bridge_extra_and_widget.json` | 其它桥方法、nightLake 字段核对与小组件 smali 文件清单 |
| `frontend_verified_snippets.json` | 从 FG 解密 `app.js` 提取的 `ngMap`、`SEAT_META`、`actSeat`、`seatClimate`、`WIN_KEYS` 与 `LIC_CODE_MSG` 原文片段（注：其内部 `sourceFile` 元字段为本机临时路径，不在规格书中引用） |
| `test_vectors.json` | `ngwSignTestVector`（含完整 `stringToSign`、UTF-8 hex、预期签名 Base64）与 `vinAesCbcTestVector` 实测向量 |

## 附录 B. 只读基线与合规自检声明

- 本规格书编写过程中，对 `D:\RSTAR\apk_full\`、`D:\RSTAR\javabuild\`、`D:\RSTAR\res_src\`、`D:\RSTAR\dist\`、`D:\RSTAR\archive\`、`D:\RSTAR\tools\` 等所有 Android 目录**只执行读取与哈希校验，未做任何写入或修改**。
- 基线 APK 实测大小 **17,959,958 B**，SHA-256 **`cd0f49c4313b01222e19bda7b9828fac969aab9c9690d9647fed2c931e9e8d8a`**（每次生成后均由构建脚本现场重算核对）。
- 全文不出现硬编码用户目录绝对路径（以 `%TEMP%` 表示本机临时工作目录 `%TEMP%\rstar_ios_work`），符合 `AGENTS.md` 纪律。

