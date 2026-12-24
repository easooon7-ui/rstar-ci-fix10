import Foundation
import CoreLocation
import UIKit

/// 跨模块桥扩展挂点中心：t76（`Network/` 云控与登录极验）、t77（`BleKey/` 蓝牙数字钥匙）、t78（`Car3d/` Filament 3D）
/// 在初始化时向本中心注册各自的桥处理器；`WebBridgeRouter` 对 45+29+8+2 个方法拥有完整 `switch case` 分发，
/// 优先委派已注册的模块处理器，未注册时执行 t75 内置的安全实现或规格书规定的默认回退。
final class BridgeExtensions {
    static let shared = BridgeExtensions()
    private let lock = NSLock()

    private var _androidAsync: [String: ([Any]) -> Void] = [:]
    private var _androidSync: [String: ([Any]) -> String] = [:]
    private var _car3dSync: ((String, [Any]) -> String?)?
    private var _car3dAsync: ((String, [Any]) -> Bool)?

    private init() {}

    func registerAndroidAsync(_ method: String, handler: @escaping ([Any]) -> Void) {
        lock.lock(); defer { lock.unlock() }
        _androidAsync[method] = handler
    }

    func registerAndroidSync(_ method: String, handler: @escaping ([Any]) -> String) {
        lock.lock(); defer { lock.unlock() }
        _androidSync[method] = handler
    }

    func registerCar3d(sync: @escaping (String, [Any]) -> String?, async: @escaping (String, [Any]) -> Bool) {
        lock.lock(); defer { lock.unlock() }
        _car3dSync = sync
        _car3dAsync = async
    }

    func androidAsyncHandler(for method: String) -> (([Any]) -> Void)? {
        lock.lock(); defer { lock.unlock() }
        return _androidAsync[method]
    }

    func androidSyncHandler(for method: String) -> (([Any]) -> String)? {
        lock.lock(); defer { lock.unlock() }
        return _androidSync[method]
    }

    func car3dSyncHandler() -> ((String, [Any]) -> String?)? {
        lock.lock(); defer { lock.unlock() }
        return _car3dSync
    }

    func car3dAsyncHandler() -> ((String, [Any]) -> Bool)? {
        lock.lock(); defer { lock.unlock() }
        return _car3dAsync
    }
}

/// 持久化键值与 `Android.cfg()` / `Android.set` / `Android.logoutClear` 实现（对齐 `Bridge.cfg` 字节码拼接）。
final class BridgeStore {
    static let shared = BridgeStore()
    private let defaults = UserDefaults.standard
    private let lock = NSLock()

    private init() {}

    private func getString(_ key: String, default def: String = "") -> String {
        if let v = defaults.object(forKey: key) as? String { return v }
        if let v = defaults.object(forKey: key) as? NSNumber { return v.stringValue }
        return def
    }

    /// 写 20 键白名单（拒绝一切 `rstar_lic` 前缀，越界键直接忽略）
    func setValue(key: String, value: String) {
        guard SecurityGuardPolicy.shared.isAllowedSetKey(key) else { return }
        lock.lock()
        defaults.set(value, forKey: key)
        lock.unlock()
        if key == "vin" {
            // VIN 变更后同步刷新授权状态热缓存（供前端轮询外即时感知 vin_mismatch）
            pushBridgeCacheToJS("licStatus", LicenseGuard.shared.licStatus())
        }
        pushBridgeCacheToJS("cfg", cfgJson())
    }

    /// 退出登录清理：只清 14 个账号会话键，不清 Keychain 票据、`rstar_lic` 相关项与 `xr_theme`
    func logoutClear() {
        lock.lock()
        for key in SecurityGuardPolicy.shared.logoutSessionKeys {
            defaults.removeObject(forKey: key)
        }
        lock.unlock()
        // 委托给已注册的云控清理（t76），随后推最新 cfg 缓存
        BridgeExtensions.shared.androidAsyncHandler(for: "logoutClear")?([] as [Any])
        pushBridgeCacheToJS("cfg", cfgJson())
        pushBridgeCacheToJS("licStatus", LicenseGuard.shared.licStatus())
    }

    /// 读取并消费 `widget_cmd`（一次性消费语义：读出后立即删除，空则返回 `""`）
    func consumeWidgetCommand() -> String {
        let defaults = UserDefaults.standard
        var cmd = defaults.string(forKey: "widget_cmd") ?? ""
        if cmd.isEmpty, let groupDefaults = LicenseGuard.shared.sharedAppGroupDefaults() {
            cmd = groupDefaults.string(forKey: "widget_cmd") ?? ""
            groupDefaults.removeObject(forKey: "widget_cmd")
        }
        defaults.removeObject(forKey: "widget_cmd")
        return cmd
    }

    /// 构建 `Android.cfg()` 返回 JSON 字符串。
    /// 逐行对齐 Android `MainActivity$Bridge.cfg()`（行 981–1002）+ `LicenseGuard.cfgAuthFragment()`：
    /// - 前 20 个基础拼接字段（token, vin, userId, clientId, series, vehModel, vehModelCode, vehColor, vehColorCode,
    ///   vehEngine, plate, name, demo, ngw, oldOk, ngToken, ngLog, ngRaw, ngDiag, ngKeys）加上字节码行 984 的 `deviceId` 共 21 个字符串键；
    /// - 追加 `authState`(String)、`authExp`(number)、`authGraceDays`(int) 3 个授权字段。
    func cfgJson() -> String {
        lock.lock()
        defer { lock.unlock() }
        var obj: [String: Any] = [
            "token": getString("token", default: ""),
            "vin": getString("vin", default: ""),
            "userId": getString("userId", default: ""),
            "deviceId": LicenseGuard.shared.deviceId(),
            "clientId": getString("clientId", default: ""),
            "series": getString("series", default: "FS11-A1(20TD-7DCT)"),
            "vehModel": getString("vehModel", default: ""),
            "vehModelCode": getString("vehModelCode", default: ""),
            "vehColor": getString("vehColor", default: ""),
            "vehColorCode": getString("vehColorCode", default: ""),
            "vehEngine": getString("vehEngine", default: ""),
            "plate": getString("plate", default: ""),
            // 注意 JSON 键名为 `name`，持久化键为 `carName`，默认「星瑞」
            "name": getString("carName", default: "星瑞"),
            "demo": getString("demo", default: ""),
            "ngw": getString("ngw", default: "0"),
            "oldOk": getString("oldOk", default: "1"),
            "ngToken": getString("ngToken", default: ""),
            "ngLog": getString("ngLog", default: ""),
            "ngRaw": getString("ngRaw", default: ""),
            "ngDiag": getString("ngDiag", default: ""),
            "ngKeys": getString("ngKeys", default: ""),
        ]
        // cfgAuthFragment 三键：authState / authExp / authGraceDays
        let frag = LicenseGuard.shared.cfgAuthFragment()
        if let data = ("{" + frag.dropFirst() + "}").data(using: .utf8),
           let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for (k, v) in parsed { obj[k] = v }
        } else {
            obj["authState"] = "none"
            obj["authExp"] = 0
            obj["authGraceDays"] = 3
        }
        return SecurityGuardPolicy.jsonString(obj, fallback: "{\"token\":\"\",\"authState\":\"none\",\"authExp\":0,\"authGraceDays\":3}")
    }

    private func pushBridgeCacheToJS(_ name: String, _ value: String) {
        let script = "try{window.__rstarSyncBridge && window.__rstarSyncBridge(\(SecurityGuardPolicy.jsSingleQuoted(name)), \(SecurityGuardPolicy.jsSingleQuoted(value)));}catch(e){}"
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .rstarEvaluateJS, object: script)
        }
    }
}

extension Notification.Name {
    /// 请求主容器执行 JS（userInfo 无，object 为 String 脚本），解耦非 UI 类与 WKWebView 直接引用
    static let rstarEvaluateJS = Notification.Name("com.rstar.evaluateJS")
}

// MARK: - 定位服务（myLoc() 返回 "<lat>,<lon>" 字符串，非 JSON）

final class LocationBridgeProvider: NSObject, CLLocationManagerDelegate {
    static let shared = LocationBridgeProvider()

    private var manager: CLLocationManager?
    private var lastLocation: CLLocation?

    private override init() {
        super.init()
    }

    private func ensureManager() -> CLLocationManager {
        if let m = manager { return m }
        let m = CLLocationManager()
        m.delegate = self
        m.desiredAccuracy = kCLLocationAccuracyHundredMeters
        m.distanceFilter = 25
        manager = m
        return m
    }

    func startIfPermitted() {
        let m = ensureManager()
        let status = m.authorizationStatus
        if status == .authorizedWhenInUse || status == .authorizedAlways {
            m.startUpdatingLocation()
        } else if status == .notDetermined {
            m.requestWhenInUseAuthorization()
        }
    }

    func currentLocationString() -> String {
        if let loc = lastLocation {
            let age = abs(loc.timestamp.timeIntervalSinceNow)
            if age < 600 {
                return "\(loc.coordinate.latitude),\(loc.coordinate.longitude)"
            }
        }
        // 有权限时尝试触发一次缓存/单次定位，但同步接口不阻塞等待网络
        if CLLocationManager.locationServicesEnabled() {
            let status = manager?.authorizationStatus ?? CLLocationManager.authorizationStatus()
            if status == .authorizedWhenInUse || status == .authorizedAlways {
                ensureManager().startUpdatingLocation()
            }
        }
        return ""
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        if let loc = locations.last { lastLocation = loc }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        if status == .authorizedWhenInUse || status == .authorizedAlways {
            manager.startUpdatingLocation()
        }
    }
}

// MARK: - webGet(id, url) 白名单 HTTPS 代理（回调 window.__http(id, body, err)）

final class WebGetBridge {
    static let shared = WebGetBridge()

    private let androidWebViewUA = "Mozilla/5.0 (Linux; Android 7.1.1; wv) AppleWebKit/537.36 Chrome/62.0 Mobile Safari/537.36"

    private init() {}

    func webGet(id: String, urlString: String) {
        guard SecurityGuardPolicy.shared.isAllowedWebGetUrl(urlString) else {
            callbackHTTP(id: id, body: "", err: "blocked")
            return
        }
        guard let url = URL(string: urlString) else {
            callbackHTTP(id: id, body: "", err: "bad_url")
            return
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15.0)
        request.httpMethod = "GET"
        request.timeoutInterval = 15.0
        request.setValue(androidWebViewUA, forHTTPHeaderField: "User-Agent")
        request.setValue("*/*", forHTTPHeaderField: "Accept")

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15.0
        let session = URLSession(configuration: config)
        let task = session.dataTask(with: request) { data, response, error in
            defer { session.finishTasksAndInvalidate() }
            if let error = error {
                let nsErr = error as NSError
                self.callbackHTTP(id: id, body: "", err: "err:\(nsErr.code)")
                return
            }
            if let http = response as? HTTPURLResponse, http.statusCode >= 400, data == nil || data!.isEmpty {
                self.callbackHTTP(id: id, body: "", err: "http:\(http.statusCode)")
                return
            }
            let body = data.flatMap { String(data: $0, encoding: .utf8) } ?? (data.flatMap { String(decoding: $0, as: UTF8.self) } ?? "")
            self.callbackHTTP(id: id, body: body, err: "")
        }
        task.resume()
    }

    private func callbackHTTP(id: String, body: String, err: String) {
        let idLit = SecurityGuardPolicy.jsSingleQuoted(id)
        let bodyLit = SecurityGuardPolicy.jsSingleQuoted(body)
        let errLit = SecurityGuardPolicy.jsSingleQuoted(err)
        let script = "try{window.__http && window.__http(\(idLit), \(bodyLit), \(errLit));}catch(e){}"
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .rstarEvaluateJS, object: script)
        }
    }
}

// MARK: - open(uri) 外部链接与高德地图跳转

final class ExternalOpenBridge {
    static let shared = ExternalOpenBridge()
    private init() {}

    func open(uri: String) {
        let trimmed = uri.trimmingCharacters(in: .whitespacesAndNewlines)
        guard SecurityGuardPolicy.shared.isAllowedOpenUri(trimmed), let url = URL(string: trimmed) else {
            return
        }
        DispatchQueue.main.async {
            let scheme = url.scheme?.lowercased() ?? ""
            if scheme == "rstar" { return }

            if scheme == "androidamap" || scheme == "amapuri" {
                // 优先转标准 amapuri 打开高德 App，未安装则回退高德网页版
                var comps = URLComponents(string: trimmed)
                if scheme == "androidamap" {
                    let rebuilt = "amapuri" + String((url.absoluteString).dropFirst("androidamap".count))
                    comps = URLComponents(string: rebuilt)
                }
                let amapURL = comps?.url ?? URL(string: "amapuri://")
                if let au = amapURL {
                    UIApplication.shared.canOpenURL(au) { canOpen in
                        if canOpen {
                            UIApplication.shared.open(au, options: [:], completionHandler: nil)
                        } else {
                            self.openAmapWebFallback(original: trimmed)
                        }
                    }
                    return
                }
            }

            if scheme == "baidumap" {
                UIApplication.shared.canOpenURL(url) { canOpen in
                    UIApplication.shared.open(canOpen ? url : (URL(string: "https://map.baidu.com/")!), options: [:], completionHandler: nil)
                }
                return
            }

            UIApplication.shared.canOpenURL(url) { canOpen in
                if canOpen {
                    UIApplication.shared.open(url, options: [:], completionHandler: nil)
                }
            }
        }
    }

    private func openAmapWebFallback(original: String) {
        var fallback = original
        if fallback.lowercased().hasPrefix("amapuri://") {
            fallback = "https://uri.amap.com/" + String(fallback.dropFirst("amapuri://".count))
        } else if fallback.lowercased().hasPrefix("androidamap://") {
            fallback = "https://uri.amap.com/" + String(fallback.dropFirst("androidamap://".count))
        }
        if let webURL = URL(string: fallback), let urlComp = URLComponents(string: fallback), urlComp.scheme == "https" {
            UIApplication.shared.open(webURL, options: [:], completionHandler: nil)
        } else if let generic = URL(string: "https://uri.amap.com/marker") {
            UIApplication.shared.open(generic, options: [:], completionHandler: nil)
        }
    }
}

private extension UIApplication {
    func canOpenURL(_ url: URL, completion: @escaping (Bool) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let ok = self.canOpenURL(url)
            DispatchQueue.main.async { completion(ok) }
        }
    }
}
