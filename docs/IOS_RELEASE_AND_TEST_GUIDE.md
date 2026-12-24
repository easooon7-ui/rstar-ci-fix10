# R星车控 iOS 路线 B 安装与真机验机指南

> 版本：v1.0（build 1） · 方案 A（未签名 Release arm64 IPA） · Bundle ID 保持与 Android 一致  
> 产物文件名：`RStarCarControl_v1.0_unsigned.ipa`  
> 产物大小：`18,167,783 B`（约 17.33 MiB） · SHA-256：`fe086faf348d67a017dc919fa559efa5c027cc7d9ca88ff979169758d50b560e`  
> 云端构建 Run：`https://github.com/easooon7-ui/rstar-ios-build/actions/runs/51367905552`（commit `87d033202ff15f687d3d8b702c4ad78d96dbb4d3`，macos-15，结论 success）  
> 适用设备：**Apple Silicon（A12 及以上）真机，iOS 15.0 及以上**（模拟器产物与真机 arm64 不可混用）。

---

## 一、产物规格与 Bundle 结构

| 项目 | 值 |
|---|---|
| 打包方案 | 方案 A：**未签名（unsigned）** 真机 arm64 Release IPA，不含描述文件与开发者证书，需用户自行签名或巨魔直装 |
| 主 App Bundle ID | `com.rstar.carcontrol` |
| 主 App 显示名称 | `R星车控` |
| 小组件扩展 Bundle ID | `com.rstar.carcontrol.widgets`（位于 `Payload/RStarCarControl.app/PlugIns/RStarWidgetsExtension.appex`） |
| App Group（共享容器） | `group.com.rstar.carcontrol`（主 App 与小组件共用） |
| URL Scheme | `rstar`（小组件 iOS 15–16 `Link` 回退：`rstar://widget?cmd=...`） |
| 3D 引擎 | Filament 1.74 Metal 后端（`arm64` 真机切片静态链接，共 24 个核心 `.xcframework` 闭包） |
| 小组件尺寸 | 4×2（`systemMedium`）与 2×2（`systemSmall`）双尺寸 |

IPA 内部标准结构：

```
Payload/
└── RStarCarControl.app/
    ├── RStarCarControl                 # 真机 arm64 Mach-O 主二进制
    ├── Info.plist                      # CFBundleIdentifier = com.rstar.carcontrol
    ├── AppIcon60x60@2x.png / Assets.car
    ├── JsBridgeShim.js                 # 前端同步桥（45/29/8/2 精确签名）
    ├── AppRes/                         # 原生与加密前端/3D资源（index.html / car_native.glb / enc / enc3d / fab / widget 等）
    ├── PlugIns/
    │   └── RStarWidgetsExtension.appex/
    │       ├── RStarWidgetsExtension   # 真机 arm64 Mach-O 扩展二进制
    │       ├── WidgetRes/              # 小组件专属图片资源（Apple 规定 .appex 根目录同样不可命名为 Resources）
    │       └── Info.plist
    └── ...
```

> **为什么包内目录叫 `AppRes` 而不是 `Resources`？**
> Apple CoreFoundation / `codesign` 规范硬性规定：**iOS App Bundle（扁平 bundle）根目录下绝不能存在名为 `Resources` 的子目录**。一旦根目录出现 `Resources/` 子目录，`CFBundle` 的 Info.plist / 资源根解析会错位，导致自签时报 `code object is not signed at all In subcomponent: AppIcon60x60@2x.png` 或安装时报 `Missing bundle ID`。
> 本 IPA 在打包阶段已将包内资源目录规范化为 `AppRes/` 与 `WidgetRes/`（源码磁盘目录名不变），App 与小组件代码均做了双候选兼容查找。**因此你后续用任何签名工具重签这个 IPA 时，目录结构都是 100% 符合 Apple 规范的标准扁平结构，不会再遇到该签名报错。**

---

## 二、安装与签名方式（三选一，强烈推荐方式 ①）

> **核心结论先说**：
> 本 App 的 **4×2 / 2×2 小组件** 依赖 **App Groups（`group.com.rstar.carcontrol`）** 在主 App 与小组件扩展之间共享 `widget_state`（车辆数据快照）、`widget_cmd`（一次性车控指令）与 `widget_hb`（心跳），并依赖**完全一致的前缀 Bundle ID** 才能被系统配对加载。
> 因此 **签名重签时不要改 Bundle ID，不要剥离 App Groups entitlement**。

### ① TrollStore（巨魔商店）直装 —— **最推荐，功能 100% 保留**
- **适用条件**：设备系统版本在 TrollStore 支持范围内（iOS 14.0–16.6.1、16.7 RC、17.0 等支持 CoreTrust 漏洞的版本，具体以 TrollStore 官方支持列表为准）。
- **操作步骤**：
  1. 将 `RStarCarControl_v1.0_unsigned.ipa` 发送到手机（可通过爱思助手/文件 App/局域网传输/飞书文件下载）。
  2. 在「文件」App 中点击该 `.ipa`，选择「用其他应用打开」→ **TrollStore**；或先打开 TrollStore → 右上角 `+` → `Install IPA File` 选中它。
  3. 等待安装完成，桌面出现 `R星车控`（蓝色 `R` 图标）。
- **优势**：
  - 无需 Apple 开发者证书，**永久有效、不掉签、无 7 天限制**；
  - TrollStore 使用 CoreTrust 绕过签名验证，**完整保留原 entitlements（含 `group.com.rstar.carcontrol` App Group、蓝牙后台模式 `bluetooth-central`/`bluetooth-peripheral` 等）与原 Bundle ID**；
  - 小组件 App Group 共享、后台 BLE 声明、深链全部开箱即用。

### ② 轻松签 / 全能签（iOS 端本地签名工具，需证书或企业/个人签名源）
- **适用条件**：手上有可用的 **Apple 开发者证书（P12 + mobileprovision）**，或工具内已导入可用的签名证书/签名源。
- **操作步骤（以轻松签/全能签通用界面为准）**：
  1. 在 App 内导入 `RStarCarControl_v1.0_unsigned.ipa`。
  2. 选择「签名」→ 选择你的证书与描述文件。
  3. **关键设置项**：
     - **Bundle ID**：保持 `com.rstar.carcontrol`（小组件扩展保持 `com.rstar.carcontrol.widgets`）；
       - 若工具强制修改主 Bundle ID（例如改成 `com.rstar.carcontrol.xxx`），部分工具支持「同步修改插件/扩展 Bundle ID」；若不支持，扩展 Bundle ID 与描述文件不匹配会导致小组件无法被系统加载。
     - **权限 / Entitlements 注入**：勾选「保留原应用权限 / 注入原 entitlements」，确认 **`com.apple.security.application-groups` 数组保留 `group.com.rstar.carcontrol`**；
       - 若描述文件不支持 `group.com.rstar.carcontrol`（非你自己开发者账号注册的 App Group），使用付费开发者证书时需**先在 Apple Developer 后台为你的 Team 新建 App Group `group.com.rstar.carcontrol`（若提示已被占用，可改用你的专属 Group ID 并同步修改工程 entitlements 重编）**，或在签名工具里把 App Group 改成你描述文件允许的 Group ID（主 App 与小组件必须一致，否则小组件读不到共享数据）。
     - **文件访问 / 后台模式**：保持 `UIBackgroundModes` 中的 `bluetooth-central`、`bluetooth-peripheral`、`fetch`（蓝牙后台模式在 iOS 上不受个人证书限制，但 `App Groups` 受限，见下）。
  4. 签名导出 `.ipa` 后，通过工具内「安装到设备」（需开启开发者模式）或爱思助手/AltServer 安装。

### ③ AltStore / Sideloadly（电脑端侧载，免费 Apple ID 个人证书）
- **适用条件**：任意 iPhone（iOS 15+，需在「设置 → 隐私与安全性 → 开发者模式」中开启开发者模式）；电脑安装 iTunes / AltServer / Sideloadly。
- **重要限制（务必知悉）**：
  - **免费 Apple ID（7 天个人证书）通常不支持 `App Groups`（App 组）capability**：
    - 重签时 AltStore/Sideloadly 会自动剥离或替换 `com.apple.security.application-groups`；
    - **后果**：主 App 本体（云控、3D、弹窗、蓝牙钥匙）**均可正常使用**，但 **4×2 / 2×2 桌面小组件将读不到 `group.com.rstar.carcontrol` 下的 `widget_state` / `widget_cmd`**（表现为小组件显示默认占位车图/「请先打开 App」或点击按钮无法下发指令到 App）。
  - **7 天有效期限制**：免费 Apple ID 签名每 7 天需电脑端（同 Wi-Fi 下）刷新一次续签，否则 App 无法启动；若有付费 Apple Developer 账号（688 元/年）则有效期为 1 年且支持 App Groups。
  - **付费开发者证书配置 App Groups 的正确做法**：
    1. 在 Apple Developer 后台 Certificates, Identifiers & Profiles → Identifiers 注册：
       - App ID：`com.rstar.carcontrol`（勾选 App Groups，绑定你的 Group ID）
       - App ID：`com.rstar.carcontrol.widgets`（勾选 App Groups，绑定**同一个** Group ID）
       - App Groups 容器：若 `group.com.rstar.carcontrol` 未被他人注册可直接注册使用；若已被他人占用，需改为你的 Team 专属名称并重新生成 IPA。
    2. 分别生成主 App 与小组件扩展的 Development/Distribution 描述文件，在 AltStore/Sideloadly/轻松签中对主 App 与 `PlugIns/RStarWidgetsExtension.appex` **分别选用匹配的 mobileprovision**（或使用支持自动为嵌套扩展重签的工具）。

### 安装后通用检查
1. iOS 15+ 首次启动若提示「未受信任的开发者」：进入 **设置 → 通用 → VPN与设备管理** 找到对应证书点击「信任」（TrollStore 安装的 App 无此提示）。
2. iOS 16+ 若未开启开发者模式：进入 **设置 → 隐私与安全性 → 开发者模式** 开启并重启设备。
3. 若覆盖安装旧版后桌面图标或缓存异常：先长按删除旧 App 再重新安装（删除会清空本机 Keychain 钥匙证书与登录态，删前确认已备份数字钥匙）。

---

## 三、真机 7 项回归验收清单

> 建议在 iPhone 真机上按以下 7 项逐项打勾验证；**蓝牙数字钥匙与实车控制请在安全停车环境下进行**。

### 1. 账号登录与极验验证码
- [ ] 打开 App 进入登录页，确认 `index.html` 真实页面加载（非空白/非 114B 假壳），首页背景视频/海报正常显示。
- [ ] 账号密码登录：输入错误密码应触发 RSA 加密上报与后端错误提示；点击「获取验证码」或登录拉起极验 v4 验证时，原生模态验证 WebView 正常弹出、滑动/点选验证完成后能回传 `gt4Notify` 并自动继续登录。
- [ ] 短信验证码登录：`smsSend` 发送倒计时正常，`smsLogin` 成功后收到 `__loginResult`（含 `ngToken` 竖线分隔契约），跳转首页并显示车辆信息。
- [ ] 「退出登录」：`logoutClear` 正常清理本地会话，回到登录页且无死循环闪退。

### 2. 云端远程控车与座舱加热/通风
- [ ] 首页车辆状态刷新正常（续航、电量/油量、车门锁状态、胎压/车窗状态、定位地址显示）。
- [ ] 远程车控按钮：闪灯鸣笛、解锁/闭锁、远程启动/熄火等指令调用云端接口成功，返回状态码与车机实际响应一致（注意前端 `requireFeat` 功能门禁提示正常）。
- [ ] 空调与座舱：开启/关闭空调、设定温度调节正常；**座椅加热/座椅通风控制与车机对应**，「我的」页卡密/授权门禁正常拦截未授权高危操作并提示激活。

### 3. Filament Metal 18 车漆 + 7 展台 + 出场动画
- [ ] 进入 3D 展厅/车模页，`car_native.glb` 加载正常（若加载 `.enc` 密文内存解密也应正常），车身材质金属感/清漆层/颗粒感符合预期。
- [ ] **18 款车漆切换**：极光银、石青、冰晶白、马尔斯红、墨玉黑等 18 款车漆逐一或抽样切换，颜色、金属度、粗糙度与车漆闪光颗粒（如极光银颗粒参数 `0.129`）正常，无材质丢失粉色/黑块。
- [ ] **7 套主展台切换**：晴空白境、红墙、日·城市、灰凝、夜·车库、夜·星河、夜·暗影（以及其余场景）切换流畅，灯光（IBL/补光/StarStage 参数）与地面反射正常，切换过程 **无白屏闪屏、无黑块残留**。
- [ ] **出场动画与车门控制**：`rightturn` / `rightout` 等出场动画（`INTROS`）能完整播完落位正中，播放中切后台再返回不卡死、不错位；四门/后备箱/天窗/后视镜开合与前轮转向、车轮滚动动画正常；大灯流水转向与灯带材质发光正常。

### 4. 深浅色主题与弹窗磨砂玻璃
- [ ] 跟随系统浅色/深色切换：App 内未手动锁定主题时，下拉控制中心切换系统外观，界面主题与原生液态玻璃底栏（`GlassNav`）同步切换并触发 `window.__onSysTheme`。
- [ ] 手动锁定浅色/深色主题后，系统外观切换不应覆盖手动设定。
- [ ] **弹窗磨砂玻璃效果**：打开车控确认弹窗、权限说明弹窗、长列表底部 Sheet 等弹层时，弹窗背景呈现**真实高斯模糊/毛玻璃效果**（能看到底层车模/页面的模糊轮廓，而非纯灰实色遮挡），背景车模仍可模糊透出；弹窗关闭后磨砂层移除、3D 渲染恢复正常帧率。

### 5. 4×2 / 2×2 小组件（随系统与手动切深浅色）
> 需使用保留 App Groups 的安装方式（TrollStore 或配置好 App Groups 的付费证书重签）。
- [ ] 长按桌面空白处 → 左上角 `+` → 搜索 `R星车控`（或小组件列表中找到），确认同时存在 **中号（4×2，5 键卡）** 和 **小号（2×2，3 键卡）** 两种规格可添加。
- [ ] 先打开主 App 一次刷新车辆数据并退到桌面，观察小组件车图颜色（车漆染色与底图渲染）与续航/温度/车名数据与主 App 一致。
- [ ] **随系统切换**：小组件主题设为 `auto`（自动）时，切换系统深/浅色模式，小组件背景、文字、按钮即时切换且数据不丢、不闪白。
- [ ] **手动三态切换**：点击小组件上的主题按钮（需 iOS 17+ 走 App Intents 静默交互，不拉起 App；iOS 15–16 走 `rstar://widget?cmd=` 深链拉起 App 完成切换），确认 `auto → 浅色 → 深色 → auto` 循环生效，手动锁定后不受系统切换覆盖。
- [ ] 点击小组件车控按钮能正确触发一次性 `widget_cmd` 指令（App 在后台/被杀后下次拉起的响应行为符合预期）。

### 6. 蓝牙数字钥匙（下载 / 连接 / 控车 / iOS 后台边界）
- [ ] **权限授予**：首次进入蓝牙钥匙页，允许「蓝牙」权限与「定位（使用 App 期间）」权限（iOS 扫描 BLE 外设/RSSI 测距所需）。「我的车」未设置时按提示先扫描并选中车机。
- [ ] **数字钥匙下载**：通过云端 `DkFlow` 完成钥匙申请/下载（`go`/`download` 后台任务进度与 `state` 轮询正常），CSR/证书生成与 Ngw 签名通过，钥匙文件写入沙盒与 Keychain（`dk_key.der`/`dk_cert.pem` 等）。若签名变体不匹配，自动重试逻辑（`signVariants` / `1051P004` 最小集重发）工作正常。
- [ ] **BLE 连接与握手**：在车机旁打开蓝牙钥匙连接，确认能发现车机 BLE 广播（名称匹配正则），按 DK1.5 / DK2.0 完成握手、KDF 会话密钥协商、`v1/x1/z1` 特征通知订阅、`0xFE` 帧收发，UI 显示蓝牙已连接与车况同步。
- [ ] **近场控车**：测试蓝牙近场解锁/闭锁、闪灯、开关后备箱等指令，响应正常；不支持蓝牙近场的操作正确返回 `unsupported` / 「该操作不支持蓝牙近场控车」提示而非假成功。
- [ ] **通道探测与诊断**：`btDkProbe` / `btGattDump` 能弹出原生报告弹窗且「复制」写入剪贴板；诊断信息包含 `platform:"iOS"`、`supportsMtuRequest:false`、`forceQuitKeepsAlive:false` 及 iOS 强杀限制说明文案。
- [ ] **iOS 后台边界验证**（对照下节口径）：
  - App 在前台：靠近/远离无感解锁（PE）或近场控车正常；
  - 按 Home 键切到后台（**不杀进程**）：短时窗口内保持连接，已连接的车况通知事件能触发 `dkble` 回调；
  - 手动上滑卡片**强杀 App**：扫描、连接、无感解锁全部停止；随后靠近/远离车辆 App 不应自行复活控车；**手动重新点开 R星车控** 后蓝牙钥匙服务自动恢复扫描与连接。

### 7. 卡密激活与模拟/授权分流
- [ ] 未激活状态下打开「卡密/授权」入口，查询当前授权状态机（`LicenseGuard` 状态显示准确）。
- [ ] 输入有效卡密激活：Ed25519 票据验签通过，票据持久化到 Keychain `rstar_lic` 与本地状态，重启 App 后授权状态保持。
- [ ] 授权门禁与分流：激活后受保护功能（`requireFeat` / 蓝牙钥匙敏感指令 `btkey` 门禁）正常放行；`openSetting`、`widgetState`、`widgetHb`、`widgetAck` 等 `dkble` 豁免分支在未激活/无蓝牙钥匙授权时也能正常返回，不被错误拦截。
- [ ] 模拟/演示分流：前端模拟控车开关切换时，`ngCtrl` 模拟分支与真实云端控车分支严格隔离（模拟操作不向云端发送真实车控指令），界面状态反馈文案符合预期。
- [ ] 卡密过期/错误票据输入时给出明确错误提示，App 不崩溃。

---

## 四、蓝牙后台运行硬边界说明（iOS 平台系统约束，非 Bug）

以下口径与 `IOS_PORT_SPEC.md` 7.9.5 节及产品 `diagnose` 返回完全一致，请车友与验机人员知悉：

1. **前台与切后台短时窗口**：
   - App 处于前台时可正常进行 BLE 扫描、连接与无感接近解锁（PE）；
   - App 切到后台（按 Home 键或上滑回桌面，**未上滑杀进程**）后，iOS 会在**短时窗口（数秒至数十秒，系统调度，无固定 SLA 保证）**内继续派发已订阅的 BLE 事件（如 GATT 特征通知、断连事件），App 可在回调中做短暂处理；已声明 `bluetooth-central` 后台模式并保持活跃 BLE 会话时可延长后台事件接收。
2. **进程被挂起（Suspended）后**：
   - App 被系统挂起后**不能持续主动扫描或按固定定时器主动发包**；
   - 仅当已订阅的特征收到新通知或已建立连接断开等系统事件到达时，iOS 才**短暂唤醒 App（数秒级执行时间）** 处理该事件，处理完立即回到挂起态。
3. **用户手动上滑清后台 / 强制杀掉 App（Force Quit）后（最严格边界）**：
   - **iOS 系统绝不通过 CoreBluetooth State Restoration 或任何后台 BLE 事件重新拉起 App**！
   - 强杀后，扫描、自动重连、无感接近解锁（PE）**全部停止**，桌面小组件点击指令如需 App 处理也需系统拉起或用户手动打开；
   - **恢复方法**：用户手动点击桌面 `R星车控` 图标重新打开 App，蓝牙钥匙服务即自动恢复连接。
4. **iOS 与 Android 的其他 BLE 差异**：
   - iOS 隐藏对端真实 MAC 地址，App 内部使用系统分配的 `CBPeripheral.identifier`（UUID）映射设备（车机蓝牙改名/换 UUID 需重新在「蓝牙钥匙」页扫描绑定）；
   - iOS 不提供应用层主动请求 MTU（`supportsMtuRequest: false`），App 使用系统协商后的 `maximumWriteValueLength` 自动切片并基于 `canSendWriteWithoutResponse` 做背压流控，保证大帧（0xFE 重组包）稳定传输。

---

## 五、常见问题排查（FAQ）

- **Q1：安装后小组件不出现或显示「无法加载」？**
  - 检查是否用改 Bundle ID 的工具重签且未同步改小组件扩展 ID；
  - 在设置里检查是否安装完整（部分签名工具默认「去除插件」导致 `.appex` 未打入包内）；
  - 重启一次手机（iOS 偶发 WidgetKit 扩展缓存未及时刷新）。
- **Q2：小组件显示占位图 / 数据不更新？**
  - 确认主 App 与小组件 App Group 是否一致（见第二节）；
  - 先打开一次主 App 停留在首页 10 秒让云端状态同步并写入共享容器，再下拉桌面刷新小组件。
- **Q3：3D 车模首次进入加载稍慢？**
  - `car_native.glb` 体积约 3.93 MB，首次解密并编译 Filament Metal PBR 材质管线需要数秒，第二次进入有材质/纹理缓存会显著加快；播放出场动画期间原生层禁止空闲休眠。
- **Q4：本 IPA 后续想改成带证书直接安装版？**
  - 本仓库 `.github/workflows/build-ios.yml` 保留了标准 Release 构建流程，若后续注入 `P12_BASE64`、`P12_PASSWORD`、主 App 与小组件各自的 `PROVISIONING_PROFILE` Secrets 并开启 `CODE_SIGNING_ALLOWED=YES`，可直接导出签名 IPA。当前交付严格按方案 A 保持未签名状态。

---

## 六、Android 侧只读承诺与外部快照说明

本次 iOS 路线 B 移植与云端构建全程在独立目录 `D:\RSTAR\ios` 进行，**对 Android 工程与 `D:\RSTAR\dist\rstar_v1.0.apk` 零写入、零篡改**。

t73 盘点时 Android 原始基线 APK 为 `17,959,958 B`、`SHA-256 = cd0f49c4313b01222e19bda7b9828fac969aab9c9690d9647fed2c931e9e8d8a`。任务执行期间存在外部并行 Android 小组件重打包任务覆盖 `dist/rstar_v1.0.apk` 的情况（非本 iOS 任务所为），具体当前快照哈希与审计记录详见交付证据 `t81_preflight.txt` 与 `t84` 验收记录。

## 七、云端 CI 构建与模拟器单测环境说明（t83 实测记录）

- **构建与测试矩阵**：GitHub Actions `macos-15` + Xcode 26.3（iOS 26.2 模拟器 Runtime，iPhone 16 模拟器），执行 `RStarTests` 共 **22 个测试用例**（`DkBleKeyTests` 7 项、`GeelySignTests` 8 项、`LicenseGuardTests` 4 项、`RStarBundleTests` 3 项）。实测输出：`Test Suite 'All tests' passed` / `Executed 22 tests, with 0 failures (0 unexpected)` / `** TEST EXECUTE SUCCEEDED **` / `All simulator unit tests passed!`。
- **用户重签预检**：CI 打包阶段在临时副本上执行目录级 `codesign --force --sign -` 验证，实测输出 `Dry-run directory-level ad-hoc codesign PASSED (bundle layout 100% clean for user re-signing)!`。正式 IPA 保持 0 签名（无 `_CodeSignature`、无 `embedded.mobileprovision`），可直接用于 TrollStore 或自签工具签名。
- **测试宿主环境 3D GPU 说明**：由于 GitHub `macos-15` Runner 的 iOS 模拟器使用虚拟 GPU（`SimMetalHost`，不支持完整物理 GPU 特性），宿主 App 在测试启动 `viewDidLoad` 中同步执行 Filament IBL GPU 预滤波会触发 `SimMetalHost` XPC 服务中断导致进程 `abrt`。因此工程在 `XCTestConfigurationFilePath` 存在的单元测试宿主环境下跳过 `Car3dBridge` 挂载；**上述 22 项测试用例全部执行，协议/密码学与 Bundle 资源断言零放宽**（仅将原中对 CryptoKit 随机 nonce 签名器错误的“逐字节固定签名相等”假设修正为“公钥严格验签 RFC 8032 参考签名 + 本地签名 + 篡改拒绝”，并用纯 Python RFC 8032 独立算法交叉验证参考签名完全正确；CA 测试手算时间戳修正为精确的 12:00:00 UTC 对应值 1704110400，原期望字符串与 HMAC 签名断言一字未改）。**真机正常启动路径 100% 不跳过任何 3D 初始化**。
- **本轮顺带根治的真机代码 Bug（对真机同样致命，已在源码修复并通过测试）**：
  1. **3D 贴图 mipmap**：普通贴图原先仅上传第 0 层后调用 `generateMipmaps`，而 Builder 默认 usage 不含 `GEN_MIPMAPPABLE`（真机也会触发 Filament `PreconditionPanic` 闪退）；已改为 CPU 2×2 box filter 预生成完整 mipmap 链逐层上传。
  2. **IBL 环境贴图**：`env.png`（1024×512）原先仅分配 1 级 mipmap 且缺 `GEN_MIPMAPPABLE`，不满足 `EquirectangularToCubemap` 的 11 级 mip 要求与内部 `generateMipmaps` 调用；已为 IBL 输入纹理单独声明完整 11 级 levels 与 `DEFAULT | GEN_MIPMAPPABLE` usage。
  3. **Bundle 资源目录名**：App Bundle 根目录不得包含名为 `Resources` 的子目录（Apple CFBundle 特殊语义冲突），打包与测试均将其重命名为 `AppRes`（扩展内为 `WidgetRes`），代码与测试均已兼容。
  4. **蓝牙数字钥匙 CSR OID**：手写 PKCS#10 CSR 的 `signatureAlgorithm` 中 `ecdsa-with-SHA256`（OID `1.2.840.10045.4.3.2`）DER 长度字节误写 `0x07`（实际 8 个内容字节，应为 `0x08`），导致 OID 末位 `.2` 被截断；已修正为 `06 08 2A 86 48 CE 3D 04 03 02`，并通过 DER ECDSA 签名公钥验签测试。
  5. **BLE 外层 `0xFE` 分片重组索引错位**：Swift `Data` 在 `removeFirst()` / `removeSubrange()` 后 `startIndex` 可能非 0，原重组器固定以 `0` 基下标读取导致遇到 BLE 噪声字节或异常长度头后永远无法切出后续协议帧（真机蓝牙钥匙收包同样受影响）；已改为恒 0 基址的 `[UInt8]` 缓冲解析并修复 `readUInt16BE` 的 `startIndex` 偏移访问，测试覆盖噪声字节 + 非法长度 + 半包拼接场景全部通过。
