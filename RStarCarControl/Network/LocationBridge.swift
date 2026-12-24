import Foundation
import CoreLocation

/// 基于 CoreLocation 的定位服务桥（对应 Android `myLoc()` 返回 `"<lat>,<lon>"` 纯字符串，无定位返回 `""`）。
final class LocationBridge: NSObject, CLLocationManagerDelegate {
    static let shared = LocationBridge()

    private var manager: CLLocationManager?
    private var lastLocation: CLLocation?
    private var didRegister = false
    private let lock = NSLock()

    private override init() {
        super.init()
    }

    /// 主线程初始化定位管理器（iOS 要求 CLLocationManager 在有 RunLoop 的主线程创建与接收回调）
    private func ensureManagerOnMain() -> CLLocationManager? {
        if let m = manager { return m }
        if !Thread.isMainThread {
            var out: CLLocationManager? = nil
            DispatchQueue.main.sync { out = self.ensureManagerOnMain() }
            return out
        }
        let m = CLLocationManager()
        m.delegate = self
        m.desiredAccuracy = kCLLocationAccuracyHundredMeters
        m.distanceFilter = kCLDistanceFilterNone
        m.pausesLocationUpdatesAutomatically = true
        manager = m
        return m
    }

    func registerBridges() {
        lock.lock()
        if didRegister { lock.unlock(); return }
        didRegister = true
        lock.unlock()

        BridgeExtensions.shared.registerAndroidSync("myLoc") { [weak self] _ in
            self?.myLocString() ?? ""
        }
    }

    /// 当前经纬度字符串 `"<lat>,<lon>"`（缓存 3 分钟内的有效定位；若无定位且已授权则后台触发一次定位请求，首次先返回空）
    func myLocString() -> String {
        let now = Date()
        if let loc = lastLocation, abs(now.timeIntervalSince(loc.timestamp)) < 180 {
            return String(format: "%.6f,%.6f", loc.coordinate.latitude, loc.coordinate.longitude)
        }
        guard let m = ensureManagerOnMain() else { return "" }
        let status = m.authorizationStatus
        if status == .authorizedWhenInUse || status == .authorizedAlways {
            if m.location != nil {
                lastLocation = m.location
                let c = m.location!.coordinate
                return String(format: "%.6f,%.6f", c.latitude, c.longitude)
            }
            DispatchQueue.main.async { m.requestLocation() }
            return ""
        } else if status == .notDetermined {
            // 前端主动读取定位时才触发权限申请，不随冷启动强弹权限框
            DispatchQueue.main.async { m.requestWhenInUseAuthorization() }
            return ""
        }
        return ""
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        if let latest = locations.last {
            lastLocation = latest
            let s = String(format: "%.6f,%.6f", latest.coordinate.latitude, latest.coordinate.longitude)
            // 定位到达后同步给 JS 热缓存（若前端维护 myLoc 缓存读取，这里双通道同步内存最新值）
            let lit = SecurityGuardPolicy.jsSingleQuoted(s)
            NotificationCenter.default.post(name: .rstarEvaluateJS, object: "try{window.__rstarSyncBridge && window.__rstarSyncBridge('myLoc', \(lit));}catch(e){}")
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // 定位失败静默保留上次缓存，不向控制台打印含位置坐标的敏感日志
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        if status == .authorizedWhenInUse || status == .authorizedAlways {
            manager.requestLocation()
        }
    }
}
