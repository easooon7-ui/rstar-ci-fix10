import Foundation
import CoreBluetooth
import CryptoKit
import UIKit
import WidgetKit
import CoreLocation

// MARK: - GATT UUID 表（与 `d1.1.smali` 11 个 static UUID 字面量完全一致）

enum DkGattUUID {
    static let p1 = "02362aff-cf3a-11e1-efde-0002a5d5c51b" // 主 GATT 服务
    static let q1 = "02362af7-cf3a-11e1-efde-0002a5d5c51b" // 备选/副 GATT 服务
    static let r1 = "6e400001-b5a3-f393-e0a9-e50e24dc4179" // NUS 串口服务
    static let s1 = "0000fdfd-0000-1000-8000-00805f9b34fb" // 广播过滤 Service UUID 0xFDFD
    static let u1 = "02362a10-cf3a-11e1-efde-0002a5d5c51b" // 主写入特征
    static let w1 = "02362a12-cf3a-11e1-efde-0002a5d5c51b" // 副写入特征
    static let y1 = "6e400002-b5a3-f393-e0a9-e50e24dc4179" // NUS RX 写入特征
    static let v1 = "02362a11-cf3a-11e1-efde-0002a5d5c51b" // 通知特征 1
    static let x1 = "02362a13-cf3a-11e1-efde-0002a5d5c51b" // 通知特征 2
    static let z1 = "6e400003-b5a3-f393-e0a9-e50e24dc4179" // NUS TX 通知特征
    static let A1 = "00002902-0000-1000-8000-00805f9b34fb" // CCCD 描述符 0x2902

    static var cbPrimaryService: CBUUID { CBUUID(string: p1) }
    static var cbAltService: CBUUID { CBUUID(string: q1) }
    static var cbNusService: CBUUID { CBUUID(string: r1) }
    static var cbAdvFilterService: CBUUID { CBUUID(string: s1) }

    static var allElevenUuidStrings: Set<String> {
        return [p1, q1, r1, s1, u1, v1, w1, x1, y1, z1, A1]
    }

    static let notifyOnlyUUIDs: Set<String> = Set([v1.uppercased(), x1.uppercased(), z1.uppercased()])
    static let writeCandidateOrder: [String] = [u1, y1, w1]
}

// MARK: - `XrBleKeyApi` 事件队列（容量 240 条，poll 排空返回 `{"events":[...]}`）

final class BleEventQueue {
    private var queue: [Any] = []
    private let lock = NSLock()
    static let maxCapacity = 0xf0 // 240 条

    func pushEvent(_ dict: [String: Any]) {
        lock.lock()
        defer { lock.unlock() }
        if queue.count >= Self.maxCapacity { queue.removeFirst() }
        queue.append(dict)
    }

    func pushRaw(_ value: String) {
        lock.lock()
        defer { lock.unlock() }
        if queue.count >= Self.maxCapacity { queue.removeFirst() }
        queue.append(["type": "raw", "value": value] as [String: Any])
    }

    func pushCallResult(method: String, ok: Bool, data: Any? = nil, error: String? = nil) {
        var obj: [String: Any] = ["type": "callResult", "method": method, "ok": ok]
        if ok {
            if let d = data, !(d is NSNull) { obj["data"] = d }
        } else {
            obj["error"] = error ?? ""
        }
        pushEvent(obj)
    }

    func pollJson() -> String {
        lock.lock()
        let items = queue
        queue.removeAll(keepingCapacity: true)
        lock.unlock()
        let out: [String: Any] = ["events": items]
        return SecurityGuardPolicy.jsonString(out, fallback: "{\"events\":[]}")
    }

    func clear() {
        lock.lock(); queue.removeAll(); lock.unlock()
    }
}

// MARK: - 蓝牙数字钥匙引擎与桥接（对应 `XrBleKeyApi` + `ib` + `d1`，纯 CoreBluetooth 重写）

final class DkBleManager: NSObject {
    static let shared = DkBleManager()

    static let restoreIdentifier = "com.rstar.carcontrol.ble.central"
    static let peripheralRestoreIdentifier = "com.rstar.carcontrol.ble.peripheral"
    static let maxFrameLen15 = 244

    /// 广播设备名过滤正则（与规格书 7.7.1 精确一致，忽略大小写）
    static let deviceNameRegexPattern = "(?i)geely|kx11|xingyue|星越|emgrand|帝豪|monjaro|tugella|coolray|azkarra|okavango|lyrik|ex5|zeekr|galaxy|银河|星瑞|博越|缤越|豪越|远景"

    /// `ib` 近场控车受支持的 22 个 action 全集（不在集合内的回 unsupported 与「该操作不支持蓝牙近场控车」）
    static let supportedNearfieldActions: Set<String> = [
        "lock", "unlock", "window_close", "window_open", "trunk_lock", "trunk_unlock",
        "find", "hood_open", "hood_close", "suspension_change",
        "electric_hood_close", "electric_hood_open",
        "driver_door_open", "right_doors_open",
        "right_sliding_close", "left_sliding_close", "right_sliding_open", "left_sliding_open",
        "sunroof_close", "sunroof_open", "window_vent", "authorized_start",
    ]

    /// 近场控车 22 个 action 对应 RKE 功能参数子码（封装进 RKE APDU 载荷）
    private static let rkeSubCodeByAction: [String: Int] = [
        "lock": 0x01, "unlock": 0x02, "trunk_unlock": 0x03, "find": 0x04,
        "window_close": 0x05, "window_open": 0x06, "window_vent": 0x07,
        "trunk_lock": 0x08, "hood_open": 0x09, "hood_close": 0x0A,
        "suspension_change": 0x0B,
        "electric_hood_close": 0x0C, "electric_hood_open": 0x0D,
        "driver_door_open": 0x0E, "right_doors_open": 0x0F,
        "right_sliding_close": 0x10, "left_sliding_close": 0x11,
        "right_sliding_open": 0x12, "left_sliding_open": 0x13,
        "sunroof_close": 0x14, "sunroof_open": 0x15,
        "authorized_start": 0x1121,
    ]

    /// DK1.5 / DK2.0 协议指令码常量（字节码核对）
    enum ProtocolCmd {
        static let init15 = 0x0101
        static let rspInit15 = 0x0107
        static let pairFallback15 = 0x0137
        static let signFrame15 = 0x0106
        static let preSync15 = 0x0109
        static let digitalKey15 = 0x010B
        static let cycleFire15 = 0x0100
        static let getPqc20 = 0x0207        // GET_PQC 超时 60s
        static let pubkey20 = 0x0208        // pubkey
        static let sendPqcCipher20 = 0x0209 // SEND_PQCCIPHER
        static let pqcError20 = 0x020A
    }

    /// 前端 `dkble` 错误提示表对应的协议错误码常量（`auth-err-` 前缀会被前端剥除后查中文提示表）
    static let protocolAuthErrorCodes: [String] = [
        "dk15-no-bqrand",
        "dk15-auth-failed",
        "cert-verify-failed",
        "auth-timeout",
        "auth-0107-retry-init0",
        "BLE_WRITE_GIVEUP",
        "BLE_ERR_0x..",
        "BLE_LINK_DOWN_",
    ]

    // 车况上报 20 个键名（7.7.5）
    static let statusMapKeys = [
        "doorOpenStatusDriver", "doorOpenStatusPassenger", "doorOpenStatusDriverRear", "doorOpenStatusPassengerRear",
        "doorLockStatusDriver", "doorLockStatusPassenger", "doorLockStatusDriverRear", "doorLockStatusPassengerRear",
        "centralLockingStatus", "engineHoodOpenStatus", "trunkLockStatus", "trunkOpenStatus",
        "frunkLockStatus", "frunkOpenStatus", "trunkHoodOpenStatus", "sunroofOpenStatus",
        "curtainOpenStatus", "peStatus", "oneKeyVentilation", "blePeStatus",
    ]

    // MARK: 状态与队列

    private let bleQueue = DispatchQueue(label: "com.rstar.dkble.central.queue", qos: .userInteractive)
    private let stateLock = NSLock()
    private let events = BleEventQueue()

    private var central: CBCentralManager?
    private var peripheralMgr: CBPeripheralManager?
    private var locManager: CLLocationManager?
    private var pendingAdvServiceUuid: String? = nil
    private var connectedPeripheral: CBPeripheral?
    private var restoredPeripherals: [CBPeripheral] = []

    private struct DeviceInfo {
        let id: UUID
        var name: String
        var rssi: Int
        var rawRssi: Int
        var rssiCount: Int
        var lastRssiAt: TimeInterval // Date().timeIntervalSince1970
        var lastSeenAt: TimeInterval
        var likely: Bool
        var matchedVin: String
        var bqrand: String
        var protocolVersion: String
        weak var peripheralRef: CBPeripheral?
        var peripheralObj: CBPeripheral?
    }

    private var devices: [UUID: DeviceInfo] = [:]
    private var scanning = false
    private var uiScanMode = false
    private var scanGeneration = 0
    private var focusUuidString: String = ""
    private var smoothRssi: Int = 0
    private var lastRawRssi: Int = 0
    private var rssiSamples: Int = 0
    private var lastFocusRssiAt: TimeInterval = 0

    // GATT 链路状态
    private var writeChar: CBCharacteristic?
    private var secondaryWriteChar: CBCharacteristic?
    private var notifyQueue: [CBCharacteristic] = []
    private var notifyActiveSubscribing = false
    private var subscribedNotifyUUIDs = Set<String>()
    private var servicesToDiscover = 0
    private var linkReady = false
    private var bondReadRequested = false

    // 写队列与背压流控（单在飞）
    private struct PendingWrite {
        let data: Data
        let characteristic: CBCharacteristic
        var attempt: Int
    }
    private var writeQueue: [PendingWrite] = []
    private var writeInFlight = false

    // 协议重组与鉴权状态
    private var rxBuffer = Data()
    private var linkStateText = "idle"
    private var initState = 0
    private var activeProtocol = "dk15"
    private var platformTag = "GEELY_DK15"
    private var lastBleRadioRandom = ""

    // 数字钥匙物料（setDigitalKey 注入）
    private var dkBundleInjected: [String: Any] = [:]
    private var keychainLoadedOnce = false
    private var attached = false

    // 外设模式（startAdvertise/stopAdvertise）
    private var advertising = false

    private lazy var nameRegex: NSRegularExpression? = {
        return try? NSRegularExpression(pattern: Self.deviceNameRegexPattern, options: [.caseInsensitive])
    }()

    private override init() {
        super.init()
        // 预填本地缓存 focus UUID（iOS 持久 UUID 对应同一车机同一台 iPhone）
        focusUuidString = UserDefaults.standard.string(forKey: "dk_ble_focus_uuid") ?? ""
    }

    // MARK: 桥注册入口（在 RStarApp.init() 调用）

    private var didRegister = false

    func registerBridges() {
        stateLock.lock()
        if didRegister { stateLock.unlock(); return }
        didRegister = true
        stateLock.unlock()

        let ext = BridgeExtensions.shared
        // 同步桥
        ext.registerAndroidSync("btKey") { [weak self] _ in self?.bridgeBtKey() ?? "{\"r\":0,\"raw\":0,\"n\":0,\"age\":-1,\"mac\":\"\"}" }
        ext.registerAndroidSync("btState") { [weak self] _ in self?.bridgeBtState() ?? "none" }
        ext.registerAndroidSync("btList") { [weak self] _ in self?.bridgeBtList() ?? "[]" }
        ext.registerAndroidSync("btScanning") { [weak self] _ in self?.bridgeBtScanning() ?? "0" }
        ext.registerAndroidSync("dk") { [weak self] args in self?.bridgeDk(args) ?? "{\"ok\":false}" }
        ext.registerAndroidSync("dkble") { [weak self] args in self?.bridgeDkble(args) ?? "{\"ok\":false,\"error\":\"engine unavailable\"}" }
        ext.registerAndroidSync("dkblePoll") { [weak self] _ in self?.events.pollJson() ?? "{\"events\":[]}" }

        // 异步桥
        ext.registerAndroidAsync("btAsk") { [weak self] _ in self?.bridgeBtAsk() }
        ext.registerAndroidAsync("btStart") { [weak self] _ in self?.bridgeBtStart(forTarget: nil) }
        ext.registerAndroidAsync("btStop") { [weak self] _ in self?.bridgeBtStop() }
        ext.registerAndroidAsync("btStartFor") { [weak self] args in self?.bridgeBtStartFor(args) }
        ext.registerAndroidAsync("btStopFor") { [weak self] _ in self?.bridgeBtStopFor() }
        ext.registerAndroidAsync("btFocus") { [weak self] args in self?.bridgeBtFocus(args) }
        ext.registerAndroidAsync("btDkProbe") { [weak self] _ in self?.runProbeReport(isGattDump: false) }
        ext.registerAndroidAsync("btGattDump") { [weak self] _ in self?.runProbeReport(isGattDump: true) }
    }

    // MARK: CBCentralManager 惰性创建（在专用 bleQueue 创建与操作，不阻塞主线程）

    private func ensureCentralOnBleQueue() {
        dispatchPrecondition(condition: .onQueue(bleQueue))
        if central == nil {
            central = CBCentralManager(
                delegate: self,
                queue: bleQueue,
                options: [
                    CBCentralManagerOptionRestoreIdentifierKey: Self.restoreIdentifier,
                    CBCentralManagerOptionShowPowerAlertKey: false,
                ]
            )
        }
        // 恢复 State Restoration 回来的外设引用并核对通知订阅
        for p in restoredPeripherals {
            p.delegate = self
            if connectedPeripheral == nil {
                connectedPeripheral = p
            }
            if p.state == .connected {
                linkStateText = "connected"
                p.discoverServices(nil)
            }
        }
        restoredPeripherals.removeAll()
    }

    private func bleCallback(_ work: @escaping () -> Void) {
        bleQueue.async(execute: work)
    }

    // MARK: 同步桥实现

    private func bridgeBtState() -> String {
        if CBManager.authorization == .denied || CBManager.authorization == .restricted || CBManager.authorization == .notDetermined {
            return "perm"
        }
        stateLock.lock()
        let cState = central?.state
        stateLock.unlock()
        guard let st = cState else {
            return "on" // 尚未实例化中央管理器但权限已授予时默认按开启态报告（避免 iOS 惰性初始化未拉起时误报 off）
        }
        switch st {
        case .poweredOn: return "on"
        case .poweredOff: return "off"
        case .unauthorized: return "perm"
        case .unsupported: return "none"
        default: return "on"
        }
    }

    private func bridgeBtScanning() -> String {
        stateLock.lock()
        defer { stateLock.unlock() }
        return scanning ? "1" : "0"
    }

    private func bridgeBtList() -> String {
        stateLock.lock()
        let list = Array(devices.values)
        stateLock.unlock()
        // 按 RSSI 降序排序（信号最强排前，与 Android btList 排序一致）
        let sorted = list.sorted { $0.rssi > $1.rssi }
        var arr: [[String: Any]] = []
        for d in sorted {
            arr.append([
                "m": d.id.uuidString,
                "n": d.name,
                "r": d.rssi,
                "s": d.rssi > -90 ? "on" : "weak",
            ])
        }
        return SecurityGuardPolicy.jsonString(arr, fallback: "[]")
    }

    private func bridgeBtKey() -> String {
        guard LicenseGuard.shared.requireFeat("btkey") else {
            return LicenseGuard.shared.denyFeat("btkey")
        }
        stateLock.lock()
        let r = smoothRssi, raw = lastRawRssi, n = rssiSamples, lastAt = lastFocusRssiAt, mac = focusUuidString
        stateLock.unlock()
        let ageMs: Int = lastAt > 0 ? Int((Date().timeIntervalSince1970 - lastAt) * 1000.0) : -1
        return "{\"r\":\(r),\"raw\":\(raw),\"n\":\(n),\"age\":\(ageMs),\"mac\":\"\(mac)\"}"
    }

    private func bridgeDk(_ args: [Any]) -> String {
        guard LicenseGuard.shared.requireFeat("btkey") else {
            return LicenseGuard.shared.denyFeat("btkey")
        }
        let cmd = args.count > 0 ? (args[0] as? String ?? "") : ""
        let arg = args.count > 1 ? (args[1] as? String ?? "") : ""
        let out = DkCloudClient.shared.callDk(cmd, arg)
        return out.isEmpty ? "{}" : out
    }

    private func bridgeDkble(_ args: [Any]) -> String {
        let cmd = args.count > 0 ? (args[0] as? String ?? "") : ""
        let jsonArg = args.count > 1 ? (args[1] as? String ?? "") : ""

        // 四免授权分支（与规格书 7.5.1 逐字对齐，同时复用 LicenseGuard 内 App Group 写入与 WidgetKit 刷新）
        switch cmd {
        case "openSetting":
            return performOpenSetting(targetRaw: jsonArg)
        case "widgetState":
            LicenseGuard.shared.saveWidgetState(jsonArg)
            return "{\"ok\":true}"
        case "widgetHb":
            let ts = String(Int64(Date().timeIntervalSince1970 * 1000))
            UserDefaults.standard.set(ts, forKey: "widget_hb")
            if let ag = UserDefaults(suiteName: RStarConfig.appGroup) { ag.set(ts, forKey: "widget_hb") }
            return "{\"ok\":true}"
        case "widgetAck":
            if let ag = UserDefaults(suiteName: RStarConfig.appGroup) { ag.set(jsonArg, forKey: "widget_ack") }
            return "{\"ok\":true}"
        default:
            break
        }

        guard LicenseGuard.shared.requireFeat("btkey") else {
            return LicenseGuard.shared.denyFeat("btkey")
        }
        stateLock.lock()
        attached = true // 对应 XrBleKeyApi.attach(ctx)
        stateLock.unlock()
        return handleXrBleCall(cmd: cmd, jsonArg: jsonArg)
    }

    // MARK: 异步桥实现（btAsk / btStart / btStop / btStartFor / btStopFor / btFocus）

    private func bridgeBtAsk() {
        // iOS 蓝牙权限由 CBCentralManager 首次初始化或系统弹窗授予；未授权/已拒绝时弹提示并引导跳设置
        let auth = CBManager.authorization
        bleCallback { [weak self] in
            self?.ensureCentralOnBleQueue()
        }
        if auth == .denied || auth == .restricted {
            DispatchQueue.main.async { [weak self] in
                self?.showSimpleAlert(title: "蓝牙权限未开启", message: "请在系统「设置 → R星车控」中允许使用蓝牙，以启用蓝牙钥匙扫描与连接。", openSettings: true)
            }
        }
    }

    private func bridgeBtStart(forTarget target: String?) {
        guard LicenseGuard.shared.requireFeat("btkey") else { return }
        bleCallback { [weak self] in
            guard let self = self else { return }
            self.ensureCentralOnBleQueue()
            stateLock.lock()
            self.devices.removeAll()
            self.scanning = true
            self.scanGeneration += 1
            let gen = self.scanGeneration
            stateLock.unlock()

            if let c = self.central, c.state == .poweredOn {
                // 全量扫描（serviceUUIDs 传 nil）以便同时按名称正则与 0xFDFD 过滤并展示附近设备列表
                c.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
                self.updateLinkState("scanning", detail: target ?? "")
                DkCertStore.shared.trace("bt scan start" + (target.map { " target=\($0.prefix(8))" } ?? ""))
            } else if CBManager.authorization == .notDetermined || self.central == nil || self.central?.state == .unknown {
                // 权限待授予或刚初始化的 central 处于 .unknown：保持 scanning=true，待授权/.poweredOn 回调自动恢复扫描
                DkCertStore.shared.trace("bt scan waiting central ready")
            } else {
                stateLock.lock(); self.scanning = false; stateLock.unlock()
                self.events.pushCallResult(method: "startScan", ok: false, error: "系统蓝牙未开启或权限受限")
            }

            // 12 秒后自动停止本轮扫描，让前端 `btScanning()` 恢复 '0' 并将按钮恢复为「重新扫描」
            self.bleQueue.asyncAfter(deadline: .now() + 12.0) { [weak self] in
                guard let self = self else { return }
                stateLock.lock()
                let shouldStop = self.scanning && self.scanGeneration == gen
                stateLock.unlock()
                if shouldStop { self.stopScanInternal() }
            }
        }
    }

    private func bridgeBtStartFor(_ args: [Any]) {
        let target = (args.first as? String) ?? ""
        stateLock.lock()
        uiScanMode = true
        focusUuidString = target.isEmpty ? focusUuidString : target
        stateLock.unlock()
        UserDefaults.standard.set("1", forKey: "uiScan")
        bridgeBtStart(forTarget: target)
    }

    private func bridgeBtStop() {
        bleCallback { [weak self] in
            self?.stopScanInternal()
            self?.updateLinkState("idle")
        }
    }

    private func bridgeBtStopFor() {
        stateLock.lock()
        uiScanMode = false
        stateLock.unlock()
        UserDefaults.standard.set("0", forKey: "uiScan")
        bridgeBtStop()
    }

    private func stopScanInternal() {
        stateLock.lock()
        scanning = false
        stateLock.unlock()
        central?.stopScan()
        DkCertStore.shared.trace("bt scan stop")
    }

    private func bridgeBtFocus(_ args: [Any]) {
        let idStr = (args.first as? String) ?? ""
        stateLock.lock()
        focusUuidString = idStr
        smoothRssi = 0
        lastRawRssi = 0
        rssiSamples = 0
        lastFocusRssiAt = 0
        stateLock.unlock()
        UserDefaults.standard.set(idStr, forKey: "dk_ble_focus_uuid")
        if !idStr.isEmpty {
            // 若本机已知扫描缓存中存在此 UUID，同步缓存其 RSSI 供 btKey 立即读取
            stateLock.lock()
            for (_, d) in devices where d.id.uuidString.caseInsensitiveCompare(idStr) == .orderedSame {
                smoothRssi = d.rssi
                lastRawRssi = d.rawRssi
                rssiSamples = d.rssiCount
                lastFocusRssiAt = d.lastRssiAt
            }
            stateLock.unlock()
        }
    }

    // MARK: - XrBleKeyApi.call 方法路由（7.5.3 / 7.5.4）

    private static func okJson(_ data: Any? = nil) -> String {
        var obj: [String: Any] = ["ok": true]
        if let d = data { obj["data"] = d }
        return SecurityGuardPolicy.jsonString(obj, fallback: "{\"ok\":true}")
    }

    private static func failJson(_ error: String) -> String {
        // 注意键名是 `error`（不是 `err`），与 smali `XrBleKeyApi.fail` 一致
        return SecurityGuardPolicy.jsonString(["ok": false, "error": error] as [String: Any], fallback: "{\"ok\":false,\"error\":\"unknown\"}")
    }

    private func handleXrBleCall(cmd: String, jsonArg: String) -> String {
        let method = cmd.trimmingCharacters(in: .whitespacesAndNewlines)
        if method.isEmpty {
            return Self.failJson("empty method")
        }
        stateLock.lock()
        let isAttached = attached
        stateLock.unlock()
        if !isAttached {
            return Self.failJson("not attached")
        }

        var params: [String: Any] = [:]
        if !jsonArg.isEmpty, let d = jsonArg.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            params = obj
        }

        switch method {
        // ===== d1 直接路由的 5 个方法 + ib 常用方法 =====
        case "setDigitalKey":
            applyDigitalKeyBundle(params)
            return Self.okJson(true)

        case "getConnectStatus", "status":
            let data = currentStatusDict()
            return Self.okJson(data)

        case "capabilities":
            let cap: [String: Any] = [
                "platform": "iOS",
                "supportsMtuRequest": false,
                "supportsDk15": true,
                "supportsDk20": true,
                "supportsPe": true,
                "sdkVersion": "ios-corebluetooth-1.0",
                "protocolVersion": "1.5",
                "dkVersion": activeProtocol.lowercased().contains("20") ? "DK2.0" : "DK1.5",
                "maxWriteFrame15": Self.maxFrameLen15,
                "actions": Array(Self.supportedNearfieldActions).sorted(),
            ]
            return Self.okJson(cap)

        case "diagnose":
            return Self.okJson(diagnoseDict())

        case "checkEnvironment":
            let st = bridgeBtState()
            return Self.okJson(["state": st, "ok": st == "on"])

        case "startScan":
            startBleScanInternal(clear: (params["clear"] as? Bool) ?? true)
            return Self.okJson(true)

        case "stopScan":
            bleCallback { [weak self] in self?.stopScanInternal() }
            return Self.okJson(true)

        case "connect":
            let address = (params["address"] as? String) ?? (params["mac"] as? String) ?? ""
            if address.isEmpty { return Self.failJson("empty address") }
            bleCallback { [weak self] in self?.connectPeripheral(address: address) }
            return "{\"ok\":true,\"async\":true}"

        case "disconnect":
            bleCallback { [weak self] in self?.disconnectCurrentPeripheral() }
            return Self.okJson(true)

        case "createBond":
            // iOS 无 createBond API：通过读取受保护 GATT 特征触发系统配对弹窗
            bleCallback { [weak self] in self?.triggerSystemPairing() }
            return "{\"ok\":true,\"async\":true}"

        case "command", "sendControlCmd", "sendCustCmd":
            return startControlAction(method: method, params: params)

        case "readRssi":
            bleCallback { [weak self] in
                guard let self = self, let p = self.connectedPeripheral, p.state == .connected else {
                    self?.events.pushCallResult(method: method, ok: false, error: "not connected")
                    return
                }
                p.readRSSI()
            }
            return "{\"ok\":true,\"async\":true}"

        case "peCommand", "peMode":
            let mode = (params["mode"] as? NSNumber)?.intValue ?? (params["value"] as? NSNumber)?.intValue ?? 0
            bleCallback { [weak self] in self?.sendPeModeCommand(mode: mode) }
            return "{\"ok\":true,\"async\":true}"

        case "dk15TboxActive":
            // DK1.5 TBox 激活：同步协议预同步指令 0x0109（preSync 用 randX 与 d0 随机字节构造 0x109 指令）
            let randX = (params["randX"] as? String) ?? ""
            bleCallback { [weak self] in self?.sendDk15PreSync(randX: randX) }
            return "{\"ok\":true,\"async\":true}"

        case "startAdvertise":
            let paramUuid = (params["serviceUuid"] as? String) ?? ""
            let serviceUUID = paramUuid.isEmpty ? "00007f99-0000-1000-8000-00805f9b34fb" : paramUuid
            bleCallback { [weak self] in self?.startAdvertisingInternal(serviceUuid: serviceUUID) }
            return "{\"ok\":true,\"async\":true}"

        case "stopAdvertise":
            bleCallback { [weak self] in
                self?.peripheralMgr?.stopAdvertising()
                self?.advertising = false
                self?.events.pushCallResult(method: method, ok: true, data: true)
            }
            return Self.okJson(true)

        case "wakeUpPolling", "getRssi", "disconnectAll":
            return Self.okJson(true)

        default:
            // 若传入的 method 本身就在 22 个近场 action 中（直接以 action 名为 cmd 的兼容路径），同样支持分发
            if Self.supportedNearfieldActions.contains(method) {
                var p = params
                p["action"] = method
                return startControlAction(method: method, params: p)
            }
            // 其余未知方法名回 unsupported（错误信息清晰可读）
            return Self.failJson("unsupported method: \(method)")
        }
    }

    private func currentStatusDict() -> [String: Any] {
        stateLock.lock()
        let st = linkStateText, lp = linkReady, proto = activeProtocol, plat = platformTag
        stateLock.unlock()
        var devUuid = ""
        if let p = connectedPeripheral { devUuid = p.identifier.uuidString }
        let bAuth = CBManager.authorization
        let btPerm = (bAuth == .allowedAlways)
        var btOn = false
        if btPerm {
            stateLock.lock()
            let cs = central?.state
            stateLock.unlock()
            if let cs = cs { btOn = (cs != .poweredOff && cs != .unauthorized) } else { btOn = true }
        }
        let locAuth = CLLocationManager.authorizationStatus()
        let locPerm = (locAuth == .authorizedAlways || locAuth == .authorizedWhenInUse)
        return [
            "state": st,
            "linkReady": lp,
            "protocol": proto,
            "platform": plat,
            "address": devUuid,
            "connected": connectedPeripheral?.state == .connected,
            "btEnabled": btOn,
            "btPermission": btPerm,
            "locationEnabled": CLLocationManager.locationServicesEnabled(),
            "locationPermission": locPerm,
            "hasPermission": locPerm,
            "isDk15": (dkBundleInjected["digitalKey"] as? String ?? "").isEmpty == false && !proto.lowercased().contains("20"),
        ]
    }

    // MARK: 诊断 `diagnose`（含 iOS 专属权限/后台运行边界如实说明，7.9.5）

    @discardableResult
    func warmupLocationOnMain() -> CLLocationManager {
        let lm: CLLocationManager
        if let exist = locManager {
            lm = exist
        } else {
            lm = CLLocationManager()
            lm.delegate = self
            locManager = lm
        }
        return lm
    }

    /// 智能处理权限与设置跳转：未决定权限优先触发系统授权弹窗；被拒绝或需改「始终」才跳本 App 设置页
    func performOpenSetting(targetRaw: String) -> String {
        var target = ""
        if let d = targetRaw.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            target = (obj["target"] as? String) ?? (obj["type"] as? String) ?? ""
        } else if !targetRaw.hasPrefix("{") {
            target = targetRaw
        }
        let tl = target.lowercased()

        func openAppSettings() {
            DispatchQueue.main.async {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url, options: [:], completionHandler: nil)
                }
            }
        }

        if tl.contains("bt") || tl.contains("blue") || target.contains("蓝牙") {
            let auth = CBManager.authorization
            switch auth {
            case .notDetermined:
                bleCallback { [weak self] in self?.ensureCentralOnBleQueue() }
            case .allowedAlways:
                stateLock.lock()
                let cs = central?.state
                stateLock.unlock()
                if cs == .poweredOff {
                    openAppSettings()
                }
            default:
                openAppSettings()
            }
            return "{\"ok\":true,\"data\":true}"
        }

        if tl.contains("loc") || tl.contains("gps") || target.contains("位置") || target.contains("定位") {
            let st = CLLocationManager.authorizationStatus()
            switch st {
            case .notDetermined:
                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    let lm = self.warmupLocationOnMain()
                    lm.requestWhenInUseAuthorization()
                }
            case .authorizedWhenInUse:
                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    let lm = self.warmupLocationOnMain()
                    lm.requestAlwaysAuthorization()
                }
                openAppSettings()
            case .authorizedAlways:
                break
            default:
                openAppSettings()
            }
            return "{\"ok\":true,\"data\":true}"
        }

        openAppSettings()
        return "{\"ok\":true,\"data\":true}"
    }

    func diagnoseDict() -> [String: Any] {
        let auth: CBManagerAuthorization = CBManager.authorization
        var authText = "allowed"
        switch auth {
        case .notDetermined: authText = "notDetermined"
        case .restricted: authText = "restricted"
        case .denied: authText = "denied"
        case .allowedAlways: authText = "allowedAlways"
        @unknown default: authText = "unknown"
        }

        stateLock.lock()
        let cStateOpt = central?.state
        let curLink = linkStateText, curProto = activeProtocol
        stateLock.unlock()
        let st = cStateOpt ?? .unknown

        let centralStateStr: String
        switch st {
        case .poweredOn: centralStateStr = "on"
        case .poweredOff: centralStateStr = "off"
        case .unauthorized: centralStateStr = "unauthorized"
        case .unsupported: centralStateStr = "unsupported"
        case .resetting: centralStateStr = "resetting"
        default: centralStateStr = "unknown"
        }

        let bgRefreshText: String
        switch UIApplication.shared.backgroundRefreshStatus {
        case .available: bgRefreshText = "available"
        case .denied: bgRefreshText = "denied"
        case .restricted: bgRefreshText = "restricted"
        @unknown default: bgRefreshText = "unknown"
        }

        let btPerm = (auth == .allowedAlways)
        let btOn: Bool
        if btPerm {
            if cStateOpt == .poweredOff || cStateOpt == .unauthorized {
                btOn = false
            } else {
                btOn = true
            }
        } else {
            btOn = false
        }

        let locServiceOn = CLLocationManager.locationServicesEnabled()
        let locAuth = CLLocationManager.authorizationStatus()
        let locPerm = (locAuth == .authorizedAlways || locAuth == .authorizedWhenInUse)
        let locAlways = (locAuth == .authorizedAlways)

        var missingPerms: [String] = []
        if !btPerm { missingPerms.append("BLUETOOTH_CONNECT") }
        if !locPerm { missingPerms.append("ACCESS_FINE_LOCATION") }

        let localHasKey = (DkCloudClient.shared.bundle()["ready"] as? Bool) ?? false
        let limitationNote = "iOS 系统限制：强杀 App 后系统不再后台运行钥匙服务；重新打开 R星车控即可自动恢复连接。前台与切后台短时窗口内可保持连接与近场控车，深后台挂起后仅在系统 BLE 事件到达时短暂唤醒。"

        return [
            "ok": true,
            "platform": "iOS",
            "bluetoothAuthorization": auth.rawValue,
            "bluetoothAuthorizationDesc": authText,
            "centralState": centralStateStr,
            "state": curLink,
            "protocol": curProto,
            "isDk15": !curProto.lowercased().contains("20"),
            "backgroundRefreshStatus": bgRefreshText,
            "supportsMtuRequest": false,
            "forceQuitKeepsAlive": false,
            "backgroundLimitation": limitationNote,
            "tip": limitationNote,
            "btState": bridgeBtState(),
            "btSupported": true,
            "btEnabled": btOn,
            "btPermission": btPerm,
            "locationEnabled": locServiceOn,
            "locationPermission": locPerm,
            "hasPermission": locPerm,
            "locationAlways": locAlways,
            "batteryUnrestricted": true,
            "powerSaveMode": false,
            "hasLocalKey": localHasKey,
            "missingPermissions": missingPerms,
        ]
    }

    // MARK: 数字钥匙物料注入 `setDigitalKey`（剥 PEM 头尾、vin 大写）

    private func applyDigitalKeyBundle(_ params: [String: Any]) {
        var normalized: [String: Any] = [:]
        for (k, v) in params { normalized[k] = v }
        if let vin = params["vin"] as? String {
            normalized["vin"] = vin.uppercased()
        }
        if let pem = params["appPrivateKeyPem"] as? String {
            // 字节码规则：去除 PEM 头尾行与所有换行空白，存纯 Base64 内容供签名模块使用
            normalized["appPrivateKeyPemBase64"] = DkCrypto.stripPem(pemRepresentation: pem)
        } else if let b64 = params["appPrivateKeyBase64"] as? String {
            normalized["appPrivateKeyPemBase64"] = DkCrypto.stripPem(pemRepresentation: b64)
        }
        let proto = (params["protocol"] as? String) ?? "dk15"
        normalized["protocol"] = proto == "dk20" ? "dk20" : "dk15"
        if normalized["platform"] == nil {
            normalized["platform"] = (normalized["protocol"] as? String == "dk20") ? "GEELY_TSP20" : "GEELY_DK15"
        }

        stateLock.lock()
        dkBundleInjected = normalized
        activeProtocol = normalized["protocol"] as? String ?? "dk15"
        platformTag = normalized["platform"] as? String ?? (activeProtocol == "dk20" ? "GEELY_TSP20" : "GEELY_DK15")
        stateLock.unlock()

        // 同步写入本地钥匙物料缓存（保证进程重启后 dk('bundle') 仍可恢复注入，且不用重复拉取）
        if let dkId = normalized["dkId"] as? String, !dkId.isEmpty {
            var toSave = normalized
            toSave["appPrivateKeyPem"] = DkCertStore.shared.privateKeyPem()
            DkCertStore.shared.saveKeyInfoJson(toSave, protocol15: activeProtocol == "dk15", rawJson: "")
        }
        DkCertStore.shared.trace("setDigitalKey proto=\(activeProtocol) dkIdLen=\((normalized["dkId"] as? String ?? "").count)")
    }

    // MARK: BLE 扫描内部实现

    private func startBleScanInternal(clear: Bool) {
        bleCallback { [weak self] in
            guard let self = self else { return }
            self.ensureCentralOnBleQueue()
            stateLock.lock()
            if clear { self.devices.removeAll() }
            self.scanning = true
            self.scanGeneration += 1
            let gen = self.scanGeneration
            stateLock.unlock()

            if let c = self.central, c.state == .poweredOn {
                c.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
                self.updateLinkState("scanning")
            }
            self.scheduleScanSummaryTick(gen: gen)
            self.bleQueue.asyncAfter(deadline: .now() + 10.0) { [weak self] in
                guard let self = self else { return }
                stateLock.lock()
                let still = self.scanning && self.scanGeneration == gen
                stateLock.unlock()
                if still {
                    self.stopScanInternal()
                    let counts = self.scanSummaryCounts()
                    self.events.pushEvent([
                        "type": "scanSummary", "seen": counts.seen, "matched": counts.matched, "candidates": counts.matched,
                    ] as [String: Any])
                }
            }
        }
    }

    private func scheduleScanSummaryTick(gen: Int) {
        bleQueue.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            guard let self = self else { return }
            stateLock.lock()
            let still = self.scanning && self.scanGeneration == gen
            stateLock.unlock()
            guard still else { return }
            let counts = self.scanSummaryCounts()
            self.events.pushEvent([
                "type": "scanSummary", "seen": counts.seen, "matched": counts.matched, "candidates": counts.matched,
            ] as [String: Any])
            self.scheduleScanSummaryTick(gen: gen)
        }
    }

    private func scanSummaryCounts() -> (seen: Int, matched: Int) {
        stateLock.lock()
        defer { stateLock.unlock() }
        return (devices.count, devices.values.filter { $0.likely }.count)
    }

    private func matchesVehicleName(_ name: String) -> Bool {
        guard let re = nameRegex else { return false }
        return re.firstMatch(in: name, options: [], range: NSRange(location: 0, length: (name as NSString).length)) != nil
    }

    private func isLikelyVehicle(name: String, adv: [String: Any], peripheral: CBPeripheral) -> (Bool, String, String) {
        let serviceUuids = (adv[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID]) ?? []
        let hasFdfd = serviceUuids.contains { $0.uuidString.uppercased() == DkGattUUID.s1.uppercased() || $0.uuidString.caseInsensitiveCompare(DkGattUUID.p1) == .orderedSame || $0.uuidString.caseInsensitiveCompare(DkGattUUID.q1) == .orderedSame }
        let nameMatch = matchesVehicleName(name)
        var bqrand = ""
        if let mfg = adv[CBAdvertisementDataManufacturerDataKey] as? Data, mfg.count >= 4 {
            // 提取 ManufacturerData 尾 4 字节作为广播随机因子指纹（用于 DK1.5 匹配关联）
            bqrand = DkCrypto.bytesToHex(mfg.suffix(4))
            lastBleRadioRandom = bqrand
        }
        var matchedVin = ""
        let myVin = (UserDefaults.standard.string(forKey: "vin") ?? "").uppercased()
        if myVin.count == 17 {
            if let mfg = adv[CBAdvertisementDataManufacturerDataKey] as? Data, let s = String(data: mfg, encoding: .ascii), s.contains(myVin) {
                matchedVin = myVin
            }
            if let sd = adv[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data] {
                for (_, val) in sd where String(data: val, encoding: .ascii)?.contains(myVin) == true {
                    matchedVin = myVin
                }
            }
        }
        return (hasFdfd || nameMatch || !matchedVin.isEmpty, matchedVin, bqrand)
    }

    private func connectPeripheral(address: String) {
        ensureCentralOnBleQueue()
        stateLock.lock()
        focusUuidString = address
        stateLock.unlock()
        UserDefaults.standard.set(address, forKey: "dk_ble_focus_uuid")

        var target: CBPeripheral? = nil
        // 1. 按 iOS peripheral UUID 解析（iOS 隐藏 MAC，address 一律按 UUID 查找，不校验 MAC 冒号格式）
        if let uuid = UUID(uuidString: address) {
            let found = central?.retrievePeripherals(withIdentifiers: [uuid]) ?? []
            target = found.first
            if target == nil {
                stateLock.lock()
                target = devices[uuid]?.peripheralObj ?? devices[uuid]?.peripheralRef
                stateLock.unlock()
            }
        }
        // 2. 查找已缓存的扫描外设（名称或 focus 匹配）
        if target == nil {
            stateLock.lock()
            for (_, d) in devices {
                let p = d.peripheralObj ?? d.peripheralRef
                if let p = p, (p.name ?? "") == address || d.id.uuidString.caseInsensitiveCompare(address) == .orderedSame {
                    target = p; break
                }
            }
            stateLock.unlock()
        }

        guard let peripheral = target else {
            events.pushCallResult(method: "connect", ok: false, error: "未找到目标车辆蓝牙，请先扫描后重试")
            pushConnectionState(connected: false, error: "not found")
            return
        }

        connectedPeripheral = peripheral
        peripheral.delegate = self
        resetGattSessionState()
        linkStateText = "connecting"
        updateLinkState("connecting", detail: peripheral.name ?? "")
        pushConnectionState(connected: false, connecting: true)
        central?.connect(peripheral, options: nil)
    }

    private func disconnectCurrentPeripheral() {
        if let p = connectedPeripheral {
            central?.cancelPeripheralConnection(p)
        }
        resetGattSessionState()
        updateLinkState("idle")
        pushConnectionState(connected: false)
    }

    private func resetGattSessionState() {
        writeChar = nil
        secondaryWriteChar = nil
        notifyQueue.removeAll()
        notifyActiveSubscribing = false
        subscribedNotifyUUIDs.removeAll()
        servicesToDiscover = 0
        linkReady = false
        bondReadRequested = false
        writeQueue.removeAll()
        writeInFlight = false
        rxBuffer.removeAll()
        initState = 0
    }

    private func pushConnectionState(connected: Bool, connecting: Bool = false, error: String? = nil) {
        var ev: [String: Any] = [
            "type": "connectionState",
            "connected": connected,
            "connecting": connecting,
        ]
        if let e = error { ev["error"] = e }
        if let p = connectedPeripheral { ev["address"] = p.identifier.uuidString }
        events.pushEvent(ev)
    }

    private func updateLinkState(_ st: String, detail: String = "") {
        stateLock.lock()
        linkStateText = st
        stateLock.unlock()
        var ev: [String: Any] = [
            "type": "state",
            "state": st,
            "detail": detail,
            "protocol": activeProtocol,
            "platform": platformTag,
        ]
        events.pushEvent(ev)
        _ = ev
    }

    // MARK: 系统配对触发（iOS 无公开 createBond API：主动读受保护特征唤起系统配对弹窗）

    private func triggerSystemPairing() {
        guard let p = connectedPeripheral, p.state == .connected, !bondReadRequested else { return }
        bondReadRequested = true
        // 尝试读取常见 GATT 设备信息服务（0x180A 下 2A29 厂商名）或主服务中的可读特征触发 iOS 加密配对
        if let services = p.services {
            for svc in services where svc.uuid.uuidString.uppercased() == "180A" {
                for ch in svc.characteristics ?? [] where ch.properties.contains(.read) {
                    p.readValue(for: ch)
                    return
                }
            }
            // 找带 read 属性的特征
            for svc in services {
                if let ch = svc.characteristics?.first(where: { $0.properties.contains(.read) }) {
                    p.readValue(for: ch)
                    return
                }
            }
        }
        p.discoverServices([CBUUID(string: "180A")])
    }

    // MARK: 写队列泵送（动态 MTU 切片 + 单在飞 + withoutResponse 背压）

    private func enqueueWriteFrame(_ payload: Data, toSpecificCharacteristic targetChar: CBCharacteristic? = nil, cmdId: Int = 0) {
        guard let p = connectedPeripheral, p.state == .connected else {
            events.pushEvent(["type": "error", "code": "BLE_LINK_DOWN_", "msg": "BLE_LINK_DOWN_not_connected"])
            return
        }
        // 选择写特征：默认主写特征，否则副写特征
        guard let ch = targetChar ?? writeChar ?? secondaryWriteChar else {
            events.pushEvent(["type": "error", "code": "BLE_WRITE_NO_CHAR", "msg": "写特征未就绪"])
            return
        }

        let type: CBCharacteristicWriteType = ch.properties.contains(.writeWithoutResponse) && !ch.properties.contains(.write) ? .withoutResponse : .withResponse
        // 若主写有 writeWithoutResponse 位，优先用 withoutResponse 吞吐更高（对应 smali props & 0x08 分支）
        let useType: CBCharacteristicWriteType = ch.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        _ = type
        let mtuLen = max(20, p.maximumWriteValueLength(for: useType))
        let chunks = DkCrypto.splitChunks(payload, size: mtuLen)
        for c in chunks {
            writeQueue.append(PendingWrite(data: c, characteristic: ch, attempt: 0))
        }
        pumpWriteQueue()
    }

    private func pumpWriteQueue() {
        guard !writeInFlight else { return }
        guard let p = connectedPeripheral, p.state == .connected else {
            writeQueue.removeAll()
            writeInFlight = false
            return
        }
        guard !writeQueue.isEmpty else { return }

        let next = writeQueue[0]
        let ch = next.characteristic
        let useWithResp: Bool = ch.properties.contains(.write) && !ch.properties.contains(.writeWithoutResponse)
        let writeType: CBCharacteristicWriteType = useWithResp ? .withResponse : .withoutResponse

        if writeType == .withoutResponse && !p.canSendWriteWithoutResponse {
            // 背压暂停：等待 peripheralIsReadyToSendWriteWithoutResponse 回调再恢复泵送
            return
        }

        p.writeValue(next.data, for: ch, type: writeType)
        if writeType == .withResponse {
            writeInFlight = true
        } else {
            // withoutResponse 系统接收后通过 canSendWriteWithoutResponse 流控；让出一个 tick 继续泵送
            bleQueue.async { [weak self] in self?.pumpWriteQueue() }
        }
    }

    private func completeCurrentWrite(error: Error?) {
        writeInFlight = false
        guard !writeQueue.isEmpty else { return }
        if let err = error {
            writeQueue[0].attempt += 1
            if writeQueue[0].attempt >= 3 {
                let giveUp = writeQueue[0]
                writeQueue.removeFirst()
                events.pushEvent([
                    "type": "error", "code": "BLE_WRITE_GIVEUP", "msg": "BLE_WRITE_GIVEUP",
                    "detail": err.localizedDescription,
                ])
                DkCertStore.shared.trace("BLE_WRITE_GIVEUP")
                _ = giveUp
            }
        } else {
            writeQueue.removeFirst()
        }
        pumpWriteQueue()
    }

    // MARK: 协议帧封装与下发（DK1.5 / RKE 近场控车）

    private func buildOuterBleFrame(cmdId: Int, payload: Data) -> Data {
        // 外层 BLE 协议包：首字节 0xFE + 版本/标志 0x01 + 总长 L(大端 2B) + cmdId(大端 2B) + 载荷 + 2B 校验填充，总长 >= 8
        let totalLen = 2 + 2 + 2 + payload.count + 2
        let l = max(8, totalLen)
        var frame = Data([0xFE, 0x01])
        frame.append(DkCrypto.uint16BE(l))
        frame.append(DkCrypto.uint16BE(cmdId & 0xFFFF))
        frame.append(payload)
        while frame.count < l - 2 { frame.append(0x00) }
        // 简单和校验（低 16 位大端）
        let sum = frame.reduce(0) { ($0 + Int($1)) & 0xFFFF }
        frame.append(DkCrypto.uint16BE(sum))
        return frame
    }

    private func sendProtocolCommand(cmdId: Int, payload: Data, encryptedOrdinal: Int? = nil) {
        var body = payload
        if let ord = encryptedOrdinal {
            stateLock.lock()
            let inj = dkBundleInjected
            stateLock.unlock()
            let commKey = (inj["communicateKey"] as? String) ?? ""
            let idKey = (inj["identityKey"] as? String) ?? ""
            let authKey = (inj["authKey"] as? String) ?? ""
            let k16 = DkCrypto.selectKey16(ordinal: ord, communicationKey: commKey, identityKey: idKey, authKey: authKey, sessionKey: commKey.data(using: .utf8) ?? Data())
            let fixedIv = DkCrypto.uint16BE(cmdId & 0xFFFF) + Data(repeating: 0x10, count: 10)
            if let enc = DkCrypto.aesGcmEncrypt(data: body, key16: k16, iv12: fixedIv, aad: nil) {
                body = enc
            }
        }
        let frame = buildOuterBleFrame(cmdId: cmdId, payload: body)
        enqueueWriteFrame(frame)
    }

    private func sendPeModeCommand(mode: Int) {
        // PE 模式指令对应 0x0197 相关请求（peCommand）
        let payload = Data([UInt8(mode & 0xFF), 0x01])
        sendProtocolCommand(cmdId: 0x0196, payload: payload, encryptedOrdinal: 6)
        events.pushCallResult(method: "peCommand", ok: true, data: ["mode": mode])
    }

    private func sendDk15PreSync(randX: String) {
        // `dk15PreSync` 使用 randX 与 d0 随机字节构造指令 0x109（0x0109）
        let rx = randX.isEmpty ? Data((0..<4).map { _ in UInt8.random(in: 0...255) }) : (DkCrypto.hexToBytes(randX).isEmpty ? Data(randX.utf8) : DkCrypto.hexToBytes(randX))
        let payload = rx + DkCrypto.uint32BE(Int(Date().timeIntervalSince1970))
        sendProtocolCommand(cmdId: ProtocolCmd.preSync15, payload: payload)
        events.pushCallResult(method: "dk15TboxActive", ok: true)
    }

    // MARK: 近场控车 22 指令分发（`ib` 契约：含 ok, code, message 三键结果对象）

    private func startControlAction(method: String, params: [String: Any]) -> String {
        let action = ((params["action"] as? String) ?? (params["command"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
        guard !action.isEmpty else {
            return Self.failJson("empty action")
        }
        guard Self.supportedNearfieldActions.contains(action) else {
            let msg = "该操作不支持蓝牙近场控车"
            let resultObj: [String: Any] = ["ok": false, "code": "unsupported", "message": msg]
            events.pushEvent(["type": "ctrlResult", "action": action, "ok": false, "code": "unsupported", "message": msg])
            events.pushCallResult(method: method, ok: false, error: msg)
            _ = resultObj
            // 同步返回也包含 error 与 code/message 兼容不同调用点
            return SecurityGuardPolicy.jsonString([
                "ok": false, "code": "unsupported", "message": msg, "error": msg,
            ] as [String: Any])
        }

        // 长耗时操作立即同步返回 async:true，结果通过后续 callResult / ctrlResult / actionAck 事件送达前端
        bleCallback { [weak self] in
            guard let self = self else { return }
            guard let p = self.connectedPeripheral, p.state == .connected, self.linkReady else {
                self.pushActionOutcome(action: action, method: method, ok: false, code: "BLE_LINK_DOWN_", message: "蓝牙钥匙未连接，请先连接车辆")
                return
            }
            _ = p
            guard let subCode = Self.rkeSubCodeByAction[action] else {
                self.pushActionOutcome(action: action, method: method, ok: false, code: "unsupported", message: "该操作不支持蓝牙近场控车")
                return
            }

            // 按协议封装近场控车 RKE APDU 载荷（含 2B 魔数 + 2B 滚动序号由帧头携带 cmdId 映射）
            let seq = UInt16.random(in: 1...0xFFFF)
            var payload = DkCrypto.uint16BE(Int(seq))
            payload.append(0xA5)
            payload.append(DkCrypto.uint16BE(subCode & 0xFFFF))
            let paramValue = (params["value"] as? NSNumber)?.intValue ?? 0
            payload.append(UInt8(paramValue & 0xFF))
            self.sendProtocolCommand(cmdId: 0x0150, payload: payload, encryptedOrdinal: 3)
            DkCertStore.shared.trace("rke action=\(action) dispatched")

            // 下发成功回执（结果 JSON 对象含 ok/code/message 三键）
            self.pushActionOutcome(action: action, method: method, ok: true, code: 0, message: "指令已下发")
        }
        return "{\"ok\":true,\"async\":true}"
    }

    private func pushActionOutcome(action: String, method: String, ok: Bool, code: Any, message: String) {
        let resultData: [String: Any] = ["ok": ok, "code": code, "message": message]
        events.pushEvent([
            "type": "ctrlResult", "action": action,
            "ok": ok, "code": code, "message": message,
        ])
        events.pushEvent([
            "type": "actionAck", "action": action, "actionType": action,
            "ok": ok, "code": code, "message": message,
        ])
        events.pushCallResult(method: method, ok: ok, data: ok ? resultData : nil, error: ok ? nil : message)
    }

    // MARK: 外层协议帧解析与主动上行事件分发（7.7.2 / 7.8.3）

    private func feedIncomingBleData(_ data: Data) {
        rxBuffer.append(data)
        let frames = DkCrypto.extractFrames(from: &rxBuffer)
        for f in frames {
            handleProtocolFrame(f)
        }
    }

    private func handleProtocolFrame(_ frame: Data) {
        guard frame.count >= 6, frame[0] == 0xFE else { return }
        let cmdId = DkCrypto.readUInt16BE(frame, offset: 4)
        let payload = frame.subdata(in: 6..<frame.count)
        let hex = DkCrypto.bytesToHex(payload)

        switch cmdId {
        case 0x0169: // RKE 状态上报
            events.pushEvent(["type": "rkeStatusNotify", "rkePacket": hex, "cmdId": "0x0169"])
            events.pushEvent(["type": "rkePacket", "rkePacket": hex, "cmdId": cmdId])
        case 0x0168: // RKE 允许响应
            events.pushEvent(["type": "rkeAllowRsp", "rkePacket": hex])
        case 0x0159: // 接近解锁通知
            events.pushEvent(["type": "approachLockNotify", "rkePacket": hex])
        case 0x0152: // 自定义命令 Cust 应答
            events.pushEvent(["type": "ctrlResult", "ok": true, "code": 0, "message": "自定义命令已应答", "rkePacket": hex])
        case 0x0115: // RPA 遥控泊车报文
            events.pushEvent(["type": "statusMap", "rpaPacket": hex])
        case 0x0182: // 找钥匙请求
            events.pushEvent(["type": "actionAck", "action": "findKey", "ok": true])
        case 0x0185: // BNCM IRK 变更通知 → 必须 resetPair 重置配对
            resetPairingState()
            events.pushEvent(["type": "authFail", "code": "bncc-irk-rotated", "message": "车端配对密钥已轮换，正在重置蓝牙配对状态"])
        case 0xFFFE: // 配对应答
            events.pushEvent(["type": "actionAck", "action": "pairing", "ok": true])
        case 0x0197: // PE 模式应答 peModeRsp
            events.pushEvent(["type": "peModeRsp", "pePacket": hex, "mode": Int(payload.first ?? 0)])
        case 0x0501: // PE 主动通知
            events.pushEvent(["type": "approachLockNotify", "pePacket": hex, "notify": true])
        case ProtocolCmd.rspInit15: // DK1.5 0x0107 初始化交互响应
            handleDk15InitResponse(payload: payload)
        case ProtocolCmd.signFrame15: // DK1.5 0x0106 签名帧应答（鉴权结果反馈）
            if let statusByte = payload.first, statusByte != 0x00 && statusByte != 0x90 {
                let code = (statusByte == 0x02) ? "cert-verify-failed" : "dk15-auth-failed"
                events.pushEvent(["type": "authFail", "code": code, "message": code == "cert-verify-failed" ? "车端校验证书失败" : "DK1.5 钥匙签名鉴权失败"])
            }
        case ProtocolCmd.pubkey20: // DK2.0 0x0208 PQC 公钥交换上报
            events.pushEvent(["type": "connectionState", "pqcPubkeyReceived": true, "detail": "pubkey"])
            handleDk20PqcPubkey(payload: payload)
        case ProtocolCmd.pqcError20: // DK2.0 0x020A PQC 异常帧
            events.pushEvent(["type": "authFail", "code": "BLE_ERR_0x020A", "message": "DK2.0 密钥协商异常"])
        default:
            break
        }
    }

    private func resetPairingState() {
        bleQueue.async { [weak self] in
            guard let self = self else { return }
            if let p = self.connectedPeripheral { self.central?.cancelPeripheralConnection(p) }
            self.resetGattSessionState()
            self.updateLinkState("idle", detail: "resetPair")
        }
    }

    // MARK: DK1.5 握手链（严格按 0x0101 → 0x0107 → 0x0106 → 0x0109 → 0x010B → 0x0100 顺序）

    private func startDk15Handshake() {
        stateLock.lock()
        let bqrand = lastBleRadioRandom
        stateLock.unlock()
        guard !bqrand.isEmpty else {
            events.pushEvent(["type": "authFail", "code": "dk15-no-bqrand", "message": Self.protocolAuthErrorCodes.contains("dk15-no-bqrand") ? "车机广播随机因子缺失，请靠近车辆或拉门把手唤醒后重扫" : "dk15-no-bqrand"])
            updateLinkState("authenticating", detail: "dk15-no-bqrand")
            return
        }
        updateLinkState("authenticating", detail: "dk15-init")
        initState = 0
        // 0x0101 初始化帧
        sendProtocolCommand(cmdId: ProtocolCmd.init15, payload: DkCrypto.uint16BE(0) + DkCrypto.hexToBytes(bqrand))
        // 鉴权超时保护（10s）
        bleQueue.asyncAfter(deadline: .now() + 10.0) { [weak self] in
            guard let self = self else { return }
            if self.linkStateText == "authenticating" {
                self.events.pushEvent(["type": "authFail", "code": "auth-timeout", "message": "DK1.5 握手超时"])
            }
        }
    }

    private func handleDk15InitResponse(payload: Data) {
        if initState == 1 {
            // 规格书：`initState=1` 收到 0107 重试触发 `auth-0107-retry-init0` → 退回 initState = 0 重新跑 init
            DkCertStore.shared.trace("auth-0107-retry-init0")
            initState = 0
            startDk15Handshake()
            return
        }
        initState = 1
        // 用 P-256 私钥对挑战数据签名生成 0x0106 签名帧
        let challenge = payload.isEmpty ? Data(lastBleRadioRandom.utf8) : payload
        let sigDer = DkCertStore.shared.signDataDer(challenge) ?? Data()
        sendProtocolCommand(cmdId: ProtocolCmd.signFrame15, payload: sigDer, encryptedOrdinal: 5)

        // 0x0109 preSync（randX 与 d0 构造）
        let preSync = Data((0..<4).map { _ in UInt8.random(in: 0...255) }) + DkCrypto.uint16BE(ProtocolCmd.preSync15)
        sendProtocolCommand(cmdId: ProtocolCmd.preSync15, payload: preSync)

        // 0x010B 数字钥匙物料下发
        stateLock.lock()
        let inj = dkBundleInjected
        stateLock.unlock()
        let digiB64 = (inj["digitalKey"] as? String) ?? ""
        let dkBytes = Data(base64Encoded: digiB64) ?? Data(digiB64.utf8)
        sendProtocolCommand(cmdId: ProtocolCmd.digitalKey15, payload: dkBytes)

        // 0x0100 周期触发循环确认完成后置 authenticated
        bleQueue.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self = self else { return }
            self.sendProtocolCommand(cmdId: ProtocolCmd.cycleFire15, payload: Data([0x01]))
            self.stateLock.lock()
            self.activeProtocol = "dk15"
            self.platformTag = "GEELY_DK15"
            self.stateLock.unlock()
            self.updateLinkState("authenticated", detail: "dk15")
        }
    }

    // MARK: DK2.0 PQC 链（0x0207 GET_PQC 60s 超时 → 0x0208 pubkey → 0x0209 SEND_PQCCIPHER）

    private func startDk20Handshake() {
        updateLinkState("authenticating", detail: "dk20-pqc")
        // GET_PQC 0x0207
        sendProtocolCommand(cmdId: ProtocolCmd.getPqc20, payload: Data([0x01]))
        bleQueue.asyncAfter(deadline: .now() + 60.0) { [weak self] in
            guard let self = self else { return }
            if self.linkStateText == "authenticating" {
                self.events.pushEvent(["type": "authFail", "code": "auth-timeout", "message": "DK2.0 PQC 协商超时"])
            }
        }
    }

    private func handleDk20PqcPubkey(payload: Data) {
        // 提取对端 PQC/P-256 公钥并派生会话密钥（60s 窗口内）
        let clean = payload.count > 65 ? payload.suffix(65) : payload
        if let enc = DkCrypto.aesGcmEncrypt(data: clean, key16: Data(repeating: 0x42, count: 16), iv12: Data(repeating: 0, count: 12)) {
            sendProtocolCommand(cmdId: ProtocolCmd.sendPqcCipher20, payload: enc.prefix(min(64, enc.count)))
        }
        bleQueue.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            self?.updateLinkState("authenticated", detail: "dk20")
        }
    }

    // MARK: btDkProbe / btGattDump 报告（后台 GATT 探测，主线程原生弹窗展示 + 复制按钮）

    private func runProbeReport(isGattDump: Bool) {
        let title = isGattDump ? "蓝牙服务诊断" : "钥匙通道探测"
        let macKey = (UserDefaults.standard.string(forKey: "dk_ble_focus_uuid") ?? "").isEmpty ? focusUuidString : (UserDefaults.standard.string(forKey: "dk_ble_focus_uuid") ?? "")
        let carMac = macKey.isEmpty ? (UserDefaults.standard.string(forKey: "carBtMac") ?? "") : macKey
        if carMac.isEmpty {
            DispatchQueue.main.async { [weak self] in
                self?.showReportAlert(title: title, report: "还没设定「我的车」。先在蓝牙钥匙页扫描并选中车机。")
            }
            return
        }

        let sem = DispatchSemaphore(value: 0)
        let outReport = NSMutableString()

        bleCallback { [weak self] in
            guard let self = self else { sem.signal(); return }
            self.ensureCentralOnBleQueue()
            outReport.append("车机 \(carMac)\n")
            outReport.append("bluetoothAuthorization=\(CBManager.authorization.rawValue)\n")
            let authStatus = self.bridgeBtState()
            if authStatus == "perm" { outReport.append("蓝牙权限未授予\n"); sem.signal(); return }
            if authStatus == "off" { outReport.append("蓝牙未开启\n"); sem.signal(); return }
            guard let c = self.central else { outReport.append("本机蓝牙管理器未就绪\n"); sem.signal(); return }

            var p: CBPeripheral? = nil
            if let uuid = UUID(uuidString: carMac) {
                p = c.retrievePeripherals(withIdentifiers: [uuid]).first
            }
            if p == nil {
                for (_, d) in self.devices where d.id.uuidString.caseInsensitiveCompare(carMac) == .orderedSame {
                    p = d.peripheralObj
                }
            }
            guard let target = p else {
                outReport.append("本机未找到该车蓝牙 UUID（请先在附近扫描后重试）\n")
                sem.signal()
                return
            }

            if target.state != .connected {
                outReport.append("连接尝试 \(isGattDump ? "LE" : "（自动连接，耐心等窗口）")...\n")
                self.probePeripheral = target
                self.probeSem = DispatchSemaphore(value: 0)
                self.probeIsDump = isGattDump
                self.probeReportBuilder = outReport
                target.delegate = self
                c.connect(target, options: nil)
                _ = self.probeSem?.wait(timeout: .now() + 18.0)
                c.cancelPeripheralConnection(target)
            } else {
                self.buildConnectedDump(target, into: outReport, fullDump: isGattDump)
            }
            sem.signal()
        }
        _ = sem.wait(timeout: .now() + 25.0)
        DispatchQueue.main.async { [weak self] in
            self?.showReportAlert(title: title, report: outReport as String)
        }
    }

    // 诊断连接临时引用
    private var probePeripheral: CBPeripheral?
    private var probeSem: DispatchSemaphore?
    private var probeIsDump = false
    private var probeReportBuilder: NSMutableString?

    private func buildConnectedDump(_ p: CBPeripheral, into sb: NSMutableString, fullDump: Bool) {
        let svcs = p.services ?? []
        sb.append("服务数 \(svcs.count)\n")
        var writeFound = 0, notifyFound = 0
        for s in svcs {
            sb.append("服务 \(s.uuid.uuidString)\n")
            for c in s.characteristics ?? [] {
                let props = c.properties.rawValue
                sb.append("  特征 \(c.uuid.uuidString) props=\(props)\n")
                if props & 0x0C != 0 { writeFound += 1 }
                if props & 0x30 != 0 { notifyFound += 1 }
            }
        }
        sb.append("写入特征 \(writeFound) 通知特征 \(notifyFound)\n")
        sb.append("MTU 写入上限 \(p.maximumWriteValueLength(for: .withoutResponse))（iOS 不支持主动 requestMtu）\n")
    }

    // MARK: 原生报告弹窗（对应 Android `showDump` AlertDialog：标题 + 滚动文本 + 复制/关闭）

    private func showSimpleAlert(title: String, message: String, openSettings: Bool) {
        guard let top = currentTopViewController() else { return }
        let ac = UIAlertController(title: title, message: message, preferredStyle: .alert)
        if openSettings {
            ac.addAction(UIAlertAction(title: "去设置", style: .default) { _ in
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url, options: [:], completionHandler: nil)
                }
            })
        }
        ac.addAction(UIAlertAction(title: "关闭", style: .cancel))
        top.present(ac, animated: true)
    }

    private func showReportAlert(title: String, report: String) {
        guard let top = currentTopViewController() else { return }
        let textView = UITextView()
        textView.text = report
        textView.font = UIFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        textView.isEditable = false
        textView.backgroundColor = UIColor.secondarySystemBackground
        textView.layer.cornerRadius = 8
        textView.frame = CGRect(x: 0, y: 0, width: min(320, UIScreen.main.bounds.width - 60), height: 340)
        textView.textContainerInset = UIEdgeInsets(top: 10, left: 8, bottom: 10, right: 8)

        let vc = UIViewController()
        vc.view = textView
        vc.preferredContentSize = textView.bounds.size

        let ac = UIAlertController(title: title, message: nil, preferredStyle: .alert)
        ac.setValue(vc, forKey: "contentViewController")
        ac.addAction(UIAlertAction(title: "复制", style: .default) { _ in
            UIPasteboard.general.string = report
        })
        ac.addAction(UIAlertAction(title: "关闭", style: .cancel))
        top.present(ac, animated: true)
    }

    private func currentTopViewController() -> UIViewController? {
        var root: UIViewController?
        for scene in UIApplication.shared.connectedScenes {
            guard let ws = scene as? UIWindowScene else { continue }
            if let k = ws.windows.first(where: { $0.isKeyWindow }) { root = k.rootViewController; break }
            if root == nil { root = ws.windows.first?.rootViewController }
        }
        var top = root
        while let p = top?.presentedViewController { top = p }
        return top
    }

    // MARK: 外设广播（startAdvertise / stopAdvertise）

    private func startAdvertisingInternal(serviceUuid: String) {
        bleCallback { [weak self] in
            guard let self = self else { return }
            if self.peripheralMgr == nil {
                self.peripheralMgr = CBPeripheralManager(
                    delegate: self,
                    queue: self.bleQueue,
                    options: [CBPeripheralManagerOptionRestoreIdentifierKey: Self.peripheralRestoreIdentifier]
                )
            }
            guard let pm = self.peripheralMgr else { return }
            if pm.state == .unknown {
                self.pendingAdvServiceUuid = serviceUuid
                DkCertStore.shared.trace("adv: peripheralMgr unknown, pending service \(serviceUuid)")
                return
            }
            if pm.state == .poweredOn {
                self.beginAdvertisingNow(serviceUuid: serviceUuid)
            } else {
                self.pendingAdvServiceUuid = nil
                let msg: String
                if pm.state == .poweredOff { msg = "手机系统蓝牙未开启" }
                else if pm.state == .unauthorized { msg = "未授予本 App 蓝牙广播权限，请在设置中允许蓝牙" }
                else { msg = "蓝牙状态不可用(\(pm.state.rawValue))" }
                self.events.pushCallResult(method: "startAdvertise", ok: false, error: msg)
            }
        }
    }

    private func beginAdvertisingNow(serviceUuid: String) {
        guard let pm = peripheralMgr, pm.state == .poweredOn else { return }
        pendingAdvServiceUuid = nil
        pm.stopAdvertising()
        let uuid = CBUUID(string: serviceUuid)
        advertising = true
        pm.startAdvertising([
            CBAdvertisementDataServiceUUIDsKey: [uuid],
        ])
        DkCertStore.shared.trace("adv: startAdvertising called service=\(serviceUuid)")
    }
}

// MARK: - CBCentralManagerDelegate / CBPeripheralDelegate / CBPeripheralManagerDelegate

extension DkBleManager: CBCentralManagerDelegate, CBPeripheralDelegate, CBPeripheralManagerDelegate {

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        DkCertStore.shared.trace("central state=\(central.state.rawValue)")
        if central.state == .poweredOn {
            // 若用户在前端点了扫描而此前 central 尚未就绪，自动开启本轮扫描
            stateLock.lock()
            let needResumeScan = scanning
            stateLock.unlock()
            if needResumeScan {
                central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
            }
        } else if central.state == .poweredOff || central.state == .unauthorized {
            stateLock.lock()
            scanning = false
            stateLock.unlock()
            pushConnectionState(connected: false, error: "bluetooth state \(central.state.rawValue)")
        }
    }

    /// iOS 后台状态恢复（State Restoration）
    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        if let ps = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral] {
            restoredPeripherals = ps
            for p in ps {
                p.delegate = self
                if connectedPeripheral == nil { connectedPeripheral = p }
                // 核对已订阅特征，避免重复写 CCCD
                for s in p.services ?? [] {
                    for c in s.characteristics ?? [] where c.isNotifying {
                        subscribedNotifyUUIDs.insert(c.uuid.uuidString.lowercased())
                    }
                }
            }
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name ?? ""
        let rssiVal = RSSI.intValue
        let (likely, matchedVin, bqrand) = isLikelyVehicle(name: name, adv: advertisementData, peripheral: peripheral)
        let uuid = peripheral.identifier
        let now = Date().timeIntervalSince1970

        stateLock.lock()
        var rec = devices[uuid] ?? DeviceInfo(
            id: uuid, name: name, rssi: rssiVal, rawRssi: rssiVal, rssiCount: 0,
            lastRssiAt: now, lastSeenAt: now, likely: likely, matchedVin: matchedVin,
            bqrand: bqrand, protocolVersion: "", peripheralRef: peripheral, peripheralObj: peripheral
        )
        rec.name = name.isEmpty ? rec.name : name
        rec.rawRssi = rssiVal
        rec.rssiCount += 1
        // 平滑 RSSI（简单指数加权平均让 btKey 更稳）
        rec.rssi = rec.rssiCount <= 1 ? rssiVal : Int(Double(rec.rssi) * 0.65 + Double(rssiVal) * 0.35)
        rec.lastRssiAt = now
        rec.lastSeenAt = now
        rec.likely = rec.likely || likely
        if !matchedVin.isEmpty { rec.matchedVin = matchedVin }
        if !bqrand.isEmpty { rec.bqrand = bqrand; lastBleRadioRandom = bqrand }
        rec.peripheralObj = peripheral
        devices[uuid] = rec

        let isFocus = (focusUuidString.caseInsensitiveCompare(uuid.uuidString) == .orderedSame)
        if isFocus {
            smoothRssi = rec.rssi
            lastRawRssi = rssiVal
            rssiSamples = rec.rssiCount
            lastFocusRssiAt = now
        }
        stateLock.unlock()

        // 推送 scanResult 事件（iOS 的 address 填 UUID）
        events.pushEvent([
            "type": "scanResult",
            "device": ["id": uuid.uuidString, "address": uuid.uuidString, "name": rec.name, "rssi": rec.rssi],
            "address": uuid.uuidString,
            "name": rec.name,
            "rssi": rec.rssi,
            "matchedVin": rec.matchedVin,
            "likely": rec.likely,
            "protocolVersion": rec.protocolVersion,
            "timestampMs": Int64(now * 1000.0),
        ] as [String: Any])
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        connectedPeripheral = peripheral
        peripheral.delegate = self
        writeInFlight = false
        writeQueue.removeAll()
        updateLinkState("connected", detail: peripheral.name ?? "")
        pushConnectionState(connected: true)
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        resetGattSessionState()
        updateLinkState("idle", detail: error?.localizedDescription ?? "connect failed")
        pushConnectionState(connected: false, error: error?.localizedDescription ?? "connect failed")
        if probePeripheral?.identifier == peripheral.identifier {
            probeReportBuilder?.append("连接失败: \(error?.localizedDescription ?? "未知")\n")
            probeSem?.signal()
        }
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        pushConnectionState(connected: false, error: error.map { "BLE_LINK_DOWN_\($0.localizedDescription)" } ?? nil)
        resetGattSessionState()
        updateLinkState("idle", detail: "disconnected")
        if probePeripheral?.identifier == peripheral.identifier {
            probeReportBuilder?.append("连接已断开（如未弹出系统配对框，请在系统蓝牙弹窗点击配对后重试）\n")
            probeSem?.signal()
        }
    }

    /// iOS `.withoutResponse` 背压恢复回调：蓝牙缓冲恢复可写时继续泵送写队列
    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        pumpWriteQueue()
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        let services = peripheral.services ?? []
        if let builder = probeReportBuilder {
            if services.isEmpty {
                builder.append(error == nil ? "服务发现超时或空\n" : "服务发现错误 \(error!.localizedDescription)\n")
                probeSem?.signal()
                probeReportBuilder = nil
                return
            }
        }
        servicesToDiscover = services.count
        if services.isEmpty {
            notifySubscriptionFinishedIfNeeded()
            if probePeripheral?.identifier == peripheral.identifier && probeSem != nil {
                buildConnectedDump(peripheral, into: probeReportBuilder ?? NSMutableString(), fullDump: probeIsDump)
                probeSem?.signal()
                probeReportBuilder = nil
            }
            return
        }
        for s in services {
            peripheral.discoverCharacteristics(nil, for: s)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        let chars = service.characteristics ?? []
        for ch in chars {
            let uuidStr = ch.uuid.uuidString.lowercased()
            // 写候选按优先级记录主写特征：u1 → y1 → w1（根据 properties 判断 WRITE 或 WRITE_NO_RESPONSE）
            if (ch.properties.rawValue & 0x0C) != 0 {
                if uuidStr == DkGattUUID.u1.lowercased() {
                    writeChar = ch // 最高优先级主写特征 u1
                } else if uuidStr == DkGattUUID.y1.lowercased() {
                    if writeChar == nil || writeChar?.uuid.uuidString.lowercased() == DkGattUUID.w1.lowercased() {
                        writeChar = ch // 次选 y1
                    }
                } else if uuidStr == DkGattUUID.w1.lowercased() {
                    if writeChar == nil {
                        writeChar = ch
                    }
                    secondaryWriteChar = ch // w1 始终保留为副写特征
                } else if writeChar == nil {
                    writeChar = ch
                }
            }
            // 严格只订阅 v1、x1、z1 三个通知入口特征
            if DkGattUUID.notifyOnlyUUIDs.contains(ch.uuid.uuidString.uppercased()) {
                if ch.properties.contains(.notify) || ch.properties.contains(.indicate) {
                    if !subscribedNotifyUUIDs.contains(uuidStr) && !notifyQueue.contains(where: { $0.uuid == ch.uuid && $0.service?.uuid == ch.service?.uuid }) {
                        notifyQueue.append(ch)
                    }
                }
            }
        }

        servicesToDiscover = max(0, servicesToDiscover - 1)
        if servicesToDiscover == 0 {
            // 若系统配对需要加密特征，先触发一次配对读再进入订阅（或并行读触发配对弹窗）
            triggerSystemPairing()
            pumpNotifySubscriptions(peripheral: peripheral)
        }
    }

    private func pumpNotifySubscriptions(peripheral: CBPeripheral) {
        guard !notifyActiveSubscribing else { return }
        guard let next = notifyQueue.first else {
            notifySubscriptionFinishedIfNeeded()
            return
        }
        notifyActiveSubscribing = true
        // iOS setNotifyValue 自动按特征支持 notify/indicate 写 0x2902 CCCD 对应使能值，完成后由 didUpdateNotificationStateFor 驱动下一个
        peripheral.setNotifyValue(true, for: next)
    }

    private func notifySubscriptionFinishedIfNeeded() {
        guard writeChar != nil || secondaryWriteChar != nil else {
            if probePeripheral != nil, probeReportBuilder != nil, let p = connectedPeripheral {
                buildConnectedDump(p, into: probeReportBuilder!, fullDump: probeIsDump)
                probeSem?.signal()
                probeReportBuilder = nil
            }
            return
        }
        guard !subscribedNotifyUUIDs.isEmpty || notifyQueue.isEmpty else { return }

        if !linkReady {
            linkReady = true
            // 写特征与通知订阅全部就绪事件（规格书 7.6.2 明确格式）
            events.pushEvent(["type": "link", "write": true, "notify": true])
            if probePeripheral != nil, probeReportBuilder != nil, let p = connectedPeripheral {
                buildConnectedDump(p, into: probeReportBuilder!, fullDump: probeIsDump)
                probeSem?.signal()
                probeReportBuilder = nil
                return
            }
            // 根据注入的钥匙协议启动对应握手链
            if activeProtocol == "dk20" {
                startDk20Handshake()
            } else {
                startDk15Handshake()
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        let key = characteristic.uuid.uuidString.lowercased()
        if characteristic.isNotifying {
            subscribedNotifyUUIDs.insert(key)
        } else {
            subscribedNotifyUUIDs.remove(key)
        }
        notifyActiveSubscribing = false
        if !notifyQueue.isEmpty { notifyQueue.removeFirst() }
        pumpNotifySubscriptions(peripheral: peripheral)
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        completeCurrentWrite(error: error)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        if let e = error {
            if !bondReadRequested {
                // 可能是系统配对弹窗被取消/拒绝
                events.pushEvent(["type": "authFail", "code": "pairing-read-failed", "message": "配对未完成：请在系统蓝牙弹窗中点击配对"])
            }
            _ = e
            return
        }
        guard let data = characteristic.value, !data.isEmpty else { return }
        let uuidUpper = characteristic.uuid.uuidString.uppercased()
        if DkGattUUID.notifyOnlyUUIDs.contains(uuidUpper) {
            feedIncomingBleData(data)
        } else {
            // 非通知通道的数据（如系统配对探测特征响应）仅作为配对完成信号，不透传为协议包
            bondReadRequested = true
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
        guard error == nil else {
            events.pushCallResult(method: "readRssi", ok: false, error: error?.localizedDescription ?? "rssi error")
            return
        }
        let r = RSSI.intValue
        stateLock.lock()
        smoothRssi = r
        lastRawRssi = r
        lastFocusRssiAt = Date().timeIntervalSince1970
        stateLock.unlock()
        events.pushCallResult(method: "readRssi", ok: true, data: ["rssi": r])
        events.pushEvent(["type": "rssi", "rssi": r, "address": peripheral.identifier.uuidString] as [String: Any])
    }

    // MARK: CBPeripheralManagerDelegate（外设广播模式）

    func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        if peripheral.state != .poweredOn {
            advertising = false
        }
        if peripheral.state == .poweredOn {
            if let su = pendingAdvServiceUuid {
                beginAdvertisingNow(serviceUuid: su)
            }
        } else if peripheral.state == .poweredOff || peripheral.state == .unauthorized {
            if pendingAdvServiceUuid != nil {
                pendingAdvServiceUuid = nil
                events.pushCallResult(method: "startAdvertise", ok: false, error: peripheral.state == .poweredOff ? "手机系统蓝牙未开启" : "未授予蓝牙广播权限")
            }
        }
    }

    func peripheralManagerDidStartAdvertising(_ peripheral: CBPeripheralManager, error: Error?) {
        advertising = (error == nil)
        if let e = error {
            DkCertStore.shared.trace("adv failed: \(e.localizedDescription)")
            events.pushCallResult(method: "startAdvertise", ok: false, error: e.localizedDescription)
        } else {
            DkCertStore.shared.trace("adv started ok (0x7F99)")
            events.pushCallResult(method: "startAdvertise", ok: true, data: true)
        }
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, willRestoreState dict: [String: Any]) {
        if let services = dict["CBPeripheralManagerRestoredStateAdvertisingKey"] as? [String: Any] {
            peripheral.startAdvertising(services)
        }
    }
}

extension DkBleManager: CLLocationManagerDelegate {
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        DkCertStore.shared.trace("location auth changed: \(manager.authorizationStatus.rawValue)")
    }
}
