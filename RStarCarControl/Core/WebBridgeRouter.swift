import Foundation
import UIKit
import WebKit
import CoreBluetooth

/// 全量 JS ↔ Swift 桥路由器。
///
/// 分发覆盖（与 t73 规格书 2.2 机器可读清单严格 1:1）：
/// - `Android`：45 个方法（18 个同步返回 + 27 个 `:V` 异步动作），集合严格封闭于规格表；
/// - `Car3d`：29 个方法（28 核心 + `homeScrollInfo`），其中同步 3 个、异步 26 个；
/// - `GlassNav`：8 个方法（同步 `tabGeom` + 7 个异步）；
/// - `ModalGlass`：2 个方法（`capture` / `setModalOpen`）。
///
/// 同步返回值约定：统一返回「原始值字符串」（String 直返不包外层引号，布尔 `sysDark/isReady/isAnimating` 返回 `"true"`/`"false"`），
/// 由 `WKUIDelegate` 在 `window.prompt('__rstar_sync__:...')` 中 `completionHandler(resultString)` 直接交回 JS Shim 按 retType 转换。

/// 启动崩溃黑匣子与防闪退安全模式守卫（纯 Swift，与 C++ 侧共用 rstar_boot_trace.txt 与 UserDefaults 开关）。
enum BootTraceGuard {
    static let defaultsTraceKey = "rstar_boot_trace"
    static let defaultsInflightKey = "rstar_3d_boot_inflight"
    private static var traceStartUptime: TimeInterval = 0
    private static var wroteCount: Int = 0
    private static let maxTraceWrites = 3000 // 上限保护，防止异常死循环刷盘

    static var traceFilePath: String {
        let dir = NSSearchPathForDirectoriesInDomains(.cachesDirectory, .userDomainMask, true).first ?? NSTemporaryDirectory()
        return (dir as NSString).appendingPathComponent("rstar_boot_trace.txt")
    }

    static func startTrace() {
        traceStartUptime = ProcessInfo.processInfo.systemUptime
        wroteCount = 0
        writeRaw("TRACE_START", truncate: true, sync: true)
        UserDefaults.standard.set(true, forKey: defaultsTraceKey)
        UserDefaults.standard.synchronize()
    }

    static func trace(_ tag: String) {
        guard UserDefaults.standard.bool(forKey: defaultsTraceKey) else { return }
        if ProcessInfo.processInfo.systemUptime - traceStartUptime > 15.0 || wroteCount >= maxTraceWrites {
            stopTrace()
            return
        }
        writeRaw(tag, truncate: false, sync: false)
    }

    private static func writeRaw(_ text: String, truncate: Bool, sync: Bool) {
        wroteCount += 1
        let path = traceFilePath
        let line = (text + "\n")
        guard let data = line.data(using: .utf8) else { return }
        autoreleasepool {
            let fm = FileManager.default
            if truncate || !fm.fileExists(atPath: path) {
                try? data.write(to: URL(fileURLWithPath: path), options: .atomic)
                return
            }
            if let fh = try? FileHandle(forWritingTo: URL(fileURLWithPath: path)) {
                fh.seekToEndOfFile()
                fh.write(data)
                if sync { try? fh.synchronize() }
                try? fh.close()
            }
        }
    }

    static func stopTrace() {
        UserDefaults.standard.set(false, forKey: defaultsTraceKey)
        try? FileManager.default.removeItem(atPath: traceFilePath)
    }

    static func readLastTraceLine() -> String {
        guard let txt = try? String(contentsOfFile: traceFilePath, encoding: .utf8) else { return "" }
        let lines = txt.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return lines.last ?? ""
    }

    /// 返回是否进入本次安全模式（true=跳过 3D 防再闪退），若非安全模式则自动开启新一轮 3D 启动监测
    static func prepareLaunch3D() -> (enterSafeMode: Bool, lastTrace: String) {
        let ud = UserDefaults.standard
        if ud.bool(forKey: defaultsInflightKey) {
            // 上一次 3D 启动后 15 秒保护期内异常退出
            let last = readLastTraceLine()
            ud.set(false, forKey: defaultsInflightKey)
            ud.synchronize()
            UserDefaults.standard.set(false, forKey: defaultsTraceKey)
            return (true, last)
        }
        ud.set(true, forKey: defaultsInflightKey)
        ud.synchronize()
        startTrace()
        return (false, "")
    }

    static func mark3DStableIfNeeded() {
        UserDefaults.standard.set(false, forKey: defaultsInflightKey)
        UserDefaults.standard.synchronize()
        stopTrace()
    }
}

final class WebBridgeRouter {
    static let shared = WebBridgeRouter()

    /// 容器注入的依赖闭包（主线程调用）
    var safeTopProvider: () -> CGFloat = { 0 }
    var safeBottomProvider: () -> CGFloat = { 0 }
    var systemIsDarkProvider: () -> Bool = { false }
    var pickAvatarAction: (() -> Void)?
    var systemShareAction: ((String?) -> Void)?

    weak var metalStageView: UIView?
    weak var hostViewController: UIViewController?
    weak var modalBlurOverlay: ModalBlurOverlay?
    weak var glassNavOverlay: GlassNavOverlay?

    private let lock = NSLock()
    private var isDarkOverride: Bool?

    private init() {}

    func setSystemIsDarkOverride(_ val: Bool?) {
        lock.lock(); defer { lock.unlock() }
        isDarkOverride = val
    }

    private func jsEval(_ script: String) {
        let work = {
            NotificationCenter.default.post(name: .rstarEvaluateJS, object: script)
        }
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }

    private func runMain(_ work: @escaping () -> Void) {
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }

    // MARK: - 统一入口

    /// 异步消息分发（来自 `WKScriptMessageHandler` `postMessage({m, a})`）
    func handleAsyncMessage(bridge: String, body: [String: Any]) {
        guard let method = body["m"] as? String, !method.isEmpty else { return }
        BootTraceGuard.trace("BRIDGE_ASYNC \(bridge).\(method)")
        let args = body["a"] as? [Any] ?? []
        switch bridge {
        case "android":
            handleAndroidAsync(method: method, args: args)
        case "car3d":
            handleCar3dAsync(method: method, args: args)
        case "glassNav":
            handleGlassNavAsync(method: method, args: args)
        case "modalGlass":
            handleModalGlassAsync(method: method, args: args)
        default:
            break
        }
    }

    /// 同步消息分发（来自 `window.prompt('__rstar_sync__:...')` 解析后的 `{b, m, a}`），主线程同步执行
    func handleSync(bridge: String, method: String, args: [Any]) -> String {
        BootTraceGuard.trace("BRIDGE_SYNC \(bridge).\(method)")
        switch bridge {
        case "android":
            return handleAndroidSync(method: method, args: args)
        case "car3d":
            return handleCar3dSync(method: method, args: args)
        case "glassNav":
            return handleGlassNavSync(method: method, args: args)
        case "modalGlass":
            handleModalGlassAsync(method: method, args: args)
            return ""
        default:
            return ""
        }
    }

    // MARK: - 参数读取辅助

    private func strArg(_ args: [Any], _ idx: Int) -> String {
        guard idx < args.count, !(args[idx] is NSNull) else { return "" }
        if let s = args[idx] as? String { return s }
        if let n = args[idx] as? NSNumber { return n.stringValue }
        return String(describing: args[idx])
    }

    private func intArg(_ args: [Any], _ idx: Int) -> Int {
        guard idx < args.count else { return 0 }
        if let n = args[idx] as? NSNumber { return n.intValue }
        if let s = args[idx] as? String { return Int(Double(s) ?? 0) }
        return 0
    }

    private func doubleArg(_ args: [Any], _ idx: Int) -> Double {
        guard idx < args.count else { return 0 }
        if let n = args[idx] as? NSNumber { return n.doubleValue }
        if let s = args[idx] as? String { return Double(s) ?? 0 }
        return 0
    }

    private func boolArg(_ args: [Any], _ idx: Int) -> Bool {
        guard idx < args.count else { return false }
        if let b = args[idx] as? Bool { return b }
        if let n = args[idx] as? NSNumber { return n.boolValue }
        if let s = args[idx] as? String { return s == "true" || s == "1" }
        return false
    }

    // MARK: - Android 同步方法（18 个精确实现，返回原始值字符串）

    private func handleAndroidSync(method: String, args: [Any]) -> String {
        switch method {
        case "cfg":
            return BridgeStore.shared.cfgJson()

        case "licStatus":
            return LicenseGuard.shared.licStatus()

        case "sysDark":
            lock.lock()
            let ov = isDarkOverride
            lock.unlock()
            if let ov = ov { return ov ? "true" : "false" }
            return systemIsDarkProvider() ? "true" : "false"

        case "top":
            let v = safeTopProvider()
            return String(Int(round(Double(v))))

        case "bottomGap":
            let v = safeBottomProvider()
            return String(Int(round(Double(v))))

        case "myLoc":
            return LocationBridgeProvider.shared.currentLocationString()

        case "widgetCmd":
            return BridgeStore.shared.consumeWidgetCommand()

        case "ngStatus":
            if let h = BridgeExtensions.shared.androidSyncHandler(for: "ngStatus") {
                let r = h(args)
                if !r.isEmpty { return r }
            }
            // 1:1 门禁：先过 requireFeat('status')，未授权回 denyFeat('status')
            guard LicenseGuard.shared.requireFeat("status") else {
                return LicenseGuard.shared.denyFeat("status")
            }
            let cached = UserDefaults.standard.string(forKey: "ng_status_cache") ?? ""
            return cached.isEmpty ? "{\"ok\":false,\"http\":-3}" : cached

        case "ngInfo":
            if let h = BridgeExtensions.shared.androidSyncHandler(for: "ngInfo") {
                let r = h(args)
                if !r.isEmpty { return r }
            }
            guard LicenseGuard.shared.requireFeat("status") else {
                return LicenseGuard.shared.denyFeat("status")
            }
            let ud = UserDefaults.standard
            let ngw = ud.string(forKey: "ngw") ?? "0"
            let ngLog = ud.string(forKey: "ngLog") ?? ""
            let hasToken: Int = ((ud.string(forKey: "ngToken") ?? "").isEmpty ? 0 : 1)
            return SecurityGuardPolicy.jsonString([
                "ngw": ngw.isEmpty ? "0" : ngw,
                "log": ngLog,
                "hasToken": hasToken,
            ], fallback: "{\"ngw\":\"0\"}")

        case "ngVehicles":
            if let h = BridgeExtensions.shared.androidSyncHandler(for: "ngVehicles") {
                let r = h(args)
                if !r.isEmpty { return r }
            }
            let cached = UserDefaults.standard.string(forKey: "ng_vehicles_cache") ?? ""
            return cached.isEmpty ? "{\"ok\":false,\"http\":-3}" : cached

        case "vehRaw":
            if let h = BridgeExtensions.shared.androidSyncHandler(for: "vehRaw") {
                let r = h(args)
                if !r.isEmpty { return r }
            }
            let raw = UserDefaults.standard.string(forKey: "vehRawAll") ?? ""
            return raw.isEmpty ? "{\"err\":\"还没有原始数据 · 先在首页下拉刷新一次\"}" : raw

        case "btKey":
            if !LicenseGuard.shared.requireFeat("btkey") {
                return LicenseGuard.shared.denyFeat("btkey")
            }
            if let h = BridgeExtensions.shared.androidSyncHandler(for: "btKey") {
                return h(args)
            }
            return "{\"r\":0,\"raw\":0,\"n\":0,\"age\":-1,\"mac\":\"\"}"

        case "btState":
            if let h = BridgeExtensions.shared.androidSyncHandler(for: "btState") {
                return h(args)
            }
            let auth = CBManager.authorization
            if auth == .denied || auth == .restricted || auth == .notDetermined {
                return "perm"
            }
            return "on"

        case "btList":
            if let h = BridgeExtensions.shared.androidSyncHandler(for: "btList") {
                return h(args)
            }
            return "[]"

        case "btScanning":
            if let h = BridgeExtensions.shared.androidSyncHandler(for: "btScanning") {
                return h(args)
            }
            return "0"

        case "dk":
            if !LicenseGuard.shared.requireFeat("btkey") {
                return LicenseGuard.shared.denyFeat("btkey")
            }
            if let h = BridgeExtensions.shared.androidSyncHandler(for: "dk") {
                return h(args)
            }
            return "{\"ok\":false,\"code\":\"DK_NOT_READY\"}"

        case "dkble":
            let cmd = strArg(args, 0)
            let jsonArg = strArg(args, 1)
            // 四免授权命令（widgetState/widgetHb/widgetAck/openSetting）与 btkey 门禁统一在 LicenseGuard 处理
            if let gated = LicenseGuard.shared.handleDkbleGateOrNil(cmd: cmd, jsonArg: jsonArg) {
                return gated
            }
            if let h = BridgeExtensions.shared.androidSyncHandler(for: "dkble") {
                return h(args)
            }
            return "{\"ok\":false,\"code\":\"BLE_NOT_READY\"}"

        case "dkblePoll":
            if let h = BridgeExtensions.shared.androidSyncHandler(for: "dkblePoll") {
                return h(args)
            }
            return "{\"events\":[]}"

        default:
            return ""
        }
    }

    // MARK: - Android 异步方法（27 个 `:V` 精确实现）

    private func handleAndroidAsync(method: String, args: [Any]) {
        if method == "__cacheRefresh__" {
            handleCacheRefreshRequest(target: strArg(args, 0))
            return
        }
        switch method {
        case "set":
            // Android.set(String, String)：20 键白名单，拒绝 rstar_lic 前缀
            let k = strArg(args, 0)
            let v = strArg(args, 1)
            BridgeStore.shared.setValue(key: k, value: v)

        case "logoutClear":
            BridgeStore.shared.logoutClear()

        case "vib":
            let strength = intArg(args, 0)
            runMain {
                let style: UIImpactFeedbackGenerator.FeedbackStyle
                if strength >= 40 { style = .heavy }
                else if strength >= 15 { style = .medium }
                else { style = .light }
                let generator = UIImpactFeedbackGenerator(style: style)
                generator.prepare()
                generator.impactOccurred()
            }

        case "webGet":
            // 参数序：(id, url)！第 1 参 id、第 2 参 url
            let id = strArg(args, 0)
            let url = strArg(args, 1)
            if let h = BridgeExtensions.shared.androidAsyncHandler(for: "webGet") {
                h([id, url])
            } else {
                WebGetBridge.shared.webGet(id: id, urlString: url)
            }

        case "open":
            ExternalOpenBridge.shared.open(uri: strArg(args, 0))

        case "askPlate":
            presentAskPlate()

        case "pickAvatar":
            runMain { [weak self] in
                if let action = self?.pickAvatarAction {
                    action()
                } else {
                    self?.pickAvatarFallback()
                }
            }

        case "licActivate":
            LicenseGuard.shared.licActivate(strArg(args, 0))

        case "licRenew":
            LicenseGuard.shared.licRenew()

        case "licUnbind":
            LicenseGuard.shared.licUnbind(strArg(args, 0))

        case "licRestore":
            LicenseGuard.shared.licRestore()

        case "ngCtrl":
            // 优先交给已注册的 GeelyNgwClient（内含 LicenseGuard.isCtrlAllowed() 二道防线与 __gwResult 回调）；
            // 未注册时退回入口 requireFeat("ctrl") 门禁拦截。
            if let h = BridgeExtensions.shared.androidAsyncHandler(for: "ngCtrl") {
                h(args)
            } else {
                guard LicenseGuard.shared.requireFeat("ctrl") else { return }
            }

        case "ngRefresh":
            if let h = BridgeExtensions.shared.androidAsyncHandler(for: "ngRefresh") {
                h(args)
            }

        case "ngTrips":
            BridgeExtensions.shared.androidAsyncHandler(for: "ngTrips")?(args)

        case "ngTripReq":
            BridgeExtensions.shared.androidAsyncHandler(for: "ngTripReq")?(args)

        case "pwLogin":
            let phone = strArg(args, 0)
            let pwd = strArg(args, 1)
            let ud = UserDefaults.standard
            ud.set(phone, forKey: "pendingPhone")
            ud.set(pwd, forKey: "pendingPwd")
            ud.set("0", forKey: "pendingSms")
            if let h = BridgeExtensions.shared.androidAsyncHandler(for: "pwLogin") {
                h(args)
            }

        case "smsSend":
            let phone = strArg(args, 0)
            let ud = UserDefaults.standard
            ud.set(phone, forKey: "pendingPhone")
            ud.set("1", forKey: "pendingSms")
            ud.set("-", forKey: "pendingPwd")
            if let h = BridgeExtensions.shared.androidAsyncHandler(for: "smsSend") {
                h(args)
            }

        case "smsLogin":
            let phone = strArg(args, 0)
            let code = strArg(args, 1)
            let ud = UserDefaults.standard
            ud.set(phone, forKey: "pendingPhone")
            ud.set("2", forKey: "pendingSms")
            ud.set(code, forKey: "pendingPwd")
            if let h = BridgeExtensions.shared.androidAsyncHandler(for: "smsLogin") {
                h(args)
            } else {
                // t76 登录模块未注册前如实回调错误，不伪造登录成功
                emitLoginResult(type: "err", message: "登录通道尚未就绪")
            }

        case "startCaptcha":
            let arg = strArg(args, 0)
            let ud = UserDefaults.standard
            ud.set(arg, forKey: "pendingPhone")
            ud.set("", forKey: "pendingPwd")
            if let h = BridgeExtensions.shared.androidAsyncHandler(for: "startCaptcha") {
                h(args)
            }

        case "btAsk":
            if let h = BridgeExtensions.shared.androidAsyncHandler(for: "btAsk") {
                h(args)
            } else {
                // iOS 系统蓝牙权限需在 App 设置开启，未授权时触发本机设置引导由 t77 完整接管
                runMain {
                    if CBManager.authorization == .denied, let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url, options: [:], completionHandler: nil)
                    }
                }
            }

        case "btStart":
            BridgeExtensions.shared.androidAsyncHandler(for: "btStart")?(args)

        case "btStop":
            BridgeExtensions.shared.androidAsyncHandler(for: "btStop")?(args)

        case "btStartFor":
            BridgeExtensions.shared.androidAsyncHandler(for: "btStartFor")?(args)

        case "btStopFor":
            BridgeExtensions.shared.androidAsyncHandler(for: "btStopFor")?(args)

        case "btFocus":
            BridgeExtensions.shared.androidAsyncHandler(for: "btFocus")?(args)

        case "btDkProbe":
            BridgeExtensions.shared.androidAsyncHandler(for: "btDkProbe")?(args)

        case "btGattDump":
            BridgeExtensions.shared.androidAsyncHandler(for: "btGattDump")?(args)

        default:
            break
        }
    }

    // MARK: - Car3d 29 个方法（3 同步 + 26 异步，含 homeScrollInfo）

    private func handleCar3dSync(method: String, args: [Any]) -> String {
        switch method {
        case "getOrbitAngles":
            if let h = BridgeExtensions.shared.car3dSyncHandler(), let r = h("getOrbitAngles", args), !r.isEmpty {
                return r
            }
            return "0,0,0"

        case "isReady":
            if let h = BridgeExtensions.shared.car3dSyncHandler(), let r = h("isReady", args) {
                return r
            }
            return "false"

        case "isAnimating":
            if let h = BridgeExtensions.shared.car3dSyncHandler(), let r = h("isAnimating", args) {
                return r
            }
            return "false"

        default:
            return ""
        }
    }

    private func handleCar3dAsync(method: String, args: [Any]) {
        switch method {
        case "setRect":
            // 单位 CSS px == iOS pt，直接调整底层原生 Metal 容器 frame 与可见性（不乘 scale）
            let x = CGFloat(doubleArg(args, 0))
            let y = CGFloat(doubleArg(args, 1))
            let w = CGFloat(doubleArg(args, 2))
            let h = CGFloat(doubleArg(args, 3))
            let enabled = boolArg(args, 4)
            runMain { [weak self] in
                guard let self = self, let stage = self.metalStageView else { return }
                let frame = CGRect(x: x, y: y, width: max(0, w), height: max(0, h))
                // 记录自定义 frame，避免 viewDidLayoutSubviews 将其重置回 view.bounds
                (self.hostViewController as? WebContainerViewController)?.metalStageCustomFrame = frame
                stage.frame = frame
                (self.hostViewController as? WebContainerViewController)?.applyMetalStageTopClip()
                stage.isHidden = !enabled || w <= 1 || h <= 1
                // 严格保持层级：metalStageView 在 modalBlurOverlay 下方，modalBlurOverlay 在 webView 下方。
                // 禁止 bringSubviewToFront 抬升 stage 或 modalBlurOverlay。
                if let overlay = self.modalBlurOverlay, overlay.superview === stage.superview {
                    stage.superview?.insertSubview(stage, belowSubview: overlay)
                }
            }
            _ = BridgeExtensions.shared.car3dAsyncHandler()?("setRect", args)

        case "setModalBlurRect":
            let l = doubleArg(args, 0), t = doubleArg(args, 1)
            let w = doubleArg(args, 2), h = doubleArg(args, 3)
            let r = doubleArg(args, 4), enabled = boolArg(args, 5)
            runMain { [weak self] in
                self?.modalBlurOverlay?.setModalBlurRect(l, t, w, h, r, enabled)
            }
            _ = BridgeExtensions.shared.car3dAsyncHandler()?("setModalBlurRect", args)

        case "setBackdropBlur":
            let enabled = boolArg(args, 0), param = doubleArg(args, 1)
            runMain { [weak self] in
                self?.modalBlurOverlay?.setBackdropBlur(enabled, param)
            }
            _ = BridgeExtensions.shared.car3dAsyncHandler()?("setBackdropBlur", args)

        case "setThemeLight":
            let light = boolArg(args, 0)
            runMain { [weak self] in
                let bg = light
                    ? UIColor(red: 0.95, green: 0.96, blue: 0.98, alpha: 1.0)
                    : UIColor(red: 0.06, green: 0.07, blue: 0.09, alpha: 1.0)
                self?.hostViewController?.view.backgroundColor = bg
                self?.metalStageView?.backgroundColor = UIColor.clear
            }
            _ = BridgeExtensions.shared.car3dAsyncHandler()?("setThemeLight", args)

        case "setPaused":
            _ = BridgeExtensions.shared.car3dAsyncHandler()?("setPaused", args)

        case "orbitDrag":
            _ = BridgeExtensions.shared.car3dAsyncHandler()?("orbitDrag", args)
        case "orbitEnd":
            _ = BridgeExtensions.shared.car3dAsyncHandler()?("orbitEnd", args)
        case "orbitStart":
            _ = BridgeExtensions.shared.car3dAsyncHandler()?("orbitStart", args)
        case "pinchZoom":
            _ = BridgeExtensions.shared.car3dAsyncHandler()?("pinchZoom", args)
        case "ping":
            _ = BridgeExtensions.shared.car3dAsyncHandler()?("ping", args)
        case "playAct":
            _ = BridgeExtensions.shared.car3dAsyncHandler()?("playAct", args)
        case "playIntro":
            _ = BridgeExtensions.shared.car3dAsyncHandler()?("playIntro", args)
        case "setAc":
            _ = BridgeExtensions.shared.car3dAsyncHandler()?("setAc", args)
        case "setBody":
            _ = BridgeExtensions.shared.car3dAsyncHandler()?("setBody", args)
        case "setCtrlMode":
            _ = BridgeExtensions.shared.car3dAsyncHandler()?("setCtrlMode", args)
        case "setPaint":
            _ = BridgeExtensions.shared.car3dAsyncHandler()?("setPaint", args)
        case "setPitch":
            _ = BridgeExtensions.shared.car3dAsyncHandler()?("setPitch", args)
        case "setScene":
            _ = BridgeExtensions.shared.car3dAsyncHandler()?("setScene", args)
        case "setState":
            _ = BridgeExtensions.shared.car3dAsyncHandler()?("setState", args)
        case "setTrim":
            _ = BridgeExtensions.shared.car3dAsyncHandler()?("setTrim", args)
        case "setTyreGlow":
            _ = BridgeExtensions.shared.car3dAsyncHandler()?("setTyreGlow", args)
        case "setView":
            _ = BridgeExtensions.shared.car3dAsyncHandler()?("setView", args)
        case "setViewInstant":
            _ = BridgeExtensions.shared.car3dAsyncHandler()?("setViewInstant", args)
        case "setYaw":
            _ = BridgeExtensions.shared.car3dAsyncHandler()?("setYaw", args)
        case "toggleAllBody":
            _ = BridgeExtensions.shared.car3dAsyncHandler()?("toggleAllBody", args)
        case "homeScrollInfo":
            // 第 29 个补充桥方法：首页滚动信息同步给原生层（不唤醒 3D 渲染）
            _ = BridgeExtensions.shared.car3dAsyncHandler()?("homeScrollInfo", args)

        default:
            break
        }
    }

    // MARK: - GlassNav 8 方法

    private func handleGlassNavSync(method: String, args: [Any]) -> String {
        switch method {
        case "tabGeom":
            return glassNavOverlay?.tabGeom() ?? "0.0,0.0,0.0,0.0"
        default:
            return ""
        }
    }

    private func handleGlassNavAsync(method: String, args: [Any]) {
        guard let nav = glassNavOverlay else { return }
        switch method {
        case "onDirty":
            nav.onDirty()
        case "onKeyboard":
            nav.onKeyboard(intArg(args, 0))
        case "onPlusIcon":
            nav.onPlusIcon(strArg(args, 0))
        case "onScroll":
            nav.onScroll()
        case "onTab":
            nav.onTab(strArg(args, 0))
        case "onTheme":
            nav.onTheme(intArg(args, 0))
        case "onVisible":
            nav.onVisible(intArg(args, 0))
        default:
            break
        }
    }

    // MARK: - ModalGlass 2 方法

    private func handleModalGlassAsync(method: String, args: [Any]) {
        switch method {
        case "capture":
            let light = boolArg(args, 0)
            modalBlurOverlay?.capture(light: light)

        case "setModalOpen":
            let open = boolArg(args, 0)
            let light = boolArg(args, 1)
            modalBlurOverlay?.setModalOpen(open, light)

        default:
            break
        }
    }

    private func handleCacheRefreshRequest(target: String) {
        // Shim 纯缓存型后台刷新请求：重新推送最新缓存到 JS（非桥方法，不进 switch case）
        var val = ""
        switch target {
        case "cfg": val = BridgeStore.shared.cfgJson()
        case "licStatus": val = LicenseGuard.shared.licStatus()
        case "ngStatus":
            if let h = BridgeExtensions.shared.androidSyncHandler(for: "ngStatus") {
                val = h([])
            } else {
                val = handleAndroidSync(method: "ngStatus", args: [])
            }
        case "ngInfo": val = handleAndroidSync(method: "ngInfo", args: [])
        case "ngVehicles":
            if let h = BridgeExtensions.shared.androidSyncHandler(for: "ngVehicles") { val = h([]) }
            else { val = handleAndroidSync(method: "ngVehicles", args: []) }
        case "vehRaw": val = handleAndroidSync(method: "vehRaw", args: [])
        default: break
        }
        if !val.isEmpty {
            pushCacheToJS(name: target, value: val)
        }
    }

    // MARK: - 原生 UI 与回调辅助

    private func pushCacheToJS(name: String, value: String) {
        let nLit = SecurityGuardPolicy.jsSingleQuoted(name)
        let vLit = SecurityGuardPolicy.jsSingleQuoted(value)
        jsEval("try{window.__rstarSyncBridge && window.__rstarSyncBridge(\(nLit), \(vLit));}catch(e){}")
    }

    private func emitLoginResult(type: String, message: String) {
        let tLit = SecurityGuardPolicy.jsSingleQuoted(type)
        let mLit = SecurityGuardPolicy.jsSingleQuoted(message)
        jsEval("window.__loginResult && window.__loginResult(\(tLit), \(mLit));")
    }

    private func presentAskPlate() {
        runMain { [weak self] in
            guard let self = self, let presenter = self.topPresenter() else { return }
            let current = UserDefaults.standard.string(forKey: "plate") ?? ""
            let alert = UIAlertController(title: "设置车牌", message: "请输入完整车牌号（留空确认可清除）", preferredStyle: .alert)
            alert.addTextField { tf in
                tf.placeholder = "如 浙A12345"
                tf.text = current
                tf.autocapitalizationType = .allCharacters
                tf.clearButtonMode = .whileEditing
            }
            alert.addAction(UIAlertAction(title: "取消", style: .cancel))
            alert.addAction(UIAlertAction(title: "确定", style: .default, handler: { [weak self] _ in
                let text = (alert.textFields?.first?.text ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .uppercased()
                BridgeStore.shared.setValue(key: "plate", value: text)
                let lit = SecurityGuardPolicy.jsSingleQuoted(text)
                self?.jsEval("window.__plateSaved && window.__plateSaved(\(lit));")
            }))
            presenter.present(alert, animated: true)
        }
    }

    private func pickAvatarFallback() {
        // 由 WebContainerViewController 注入 pickAvatarAction 承载 PHPickerViewController 逻辑
    }

    private func topPresenter() -> UIViewController? {
        if let host = hostViewController {
            var top = host
            while let presented = top.presentedViewController {
                top = presented
            }
            return top
        }
        return nil
    }

    /// 系统分享面板（供原生分享入口与前端桥调用）
    func presentSystemShare(text: String? = nil, image: UIImage? = nil) {
        runMain { [weak self] in
            guard let self = self, let presenter = self.topPresenter() else { return }
            var items: [Any] = []
            if let t = text, !t.isEmpty { items.append(t) }
            if let img = image { items.append(img) }
            guard !items.isEmpty else { return }
            let av = UIActivityViewController(activityItems: items, applicationActivities: nil)
            if let pop = av.popoverPresentationController {
                pop.sourceView = self.hostViewController?.view
                pop.sourceRect = self.hostViewController?.view.bounds ?? CGRect(x: 0, y: 0, width: 100, height: 100)
            }
            presenter.present(av, animated: true)
        }
    }

    /// 头像回调（`PHPickerViewController` 选图压缩后调用）：发送完整 `data:image/jpeg;base64,...`
    func emitAvatarDataURL(_ dataUrl: String) {
        guard dataUrl.hasPrefix("data:image/jpeg;base64,") else { return }
        let lit = SecurityGuardPolicy.jsSingleQuoted(dataUrl)
        jsEval("window.__avatarRaw && window.__avatarRaw(\(lit));")
    }
}
