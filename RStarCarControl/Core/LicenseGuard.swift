import Foundation
import CryptoKit
import Security
import UIKit
import WidgetKit

/// iOS 授权守卫：与 Android `LicenseGuard` 1:1 对齐（Ed25519 票据验签 + 7 步短路状态机 + Keychain 存储 + 主备双域名四接口）。
///
/// 安全要点：
/// - 票据格式 `<P>.<S>`：对点号前字符串 `P` 的原始 ASCII/UTF-8 字节做 Ed25519 验签（`S` 为 Base64URL 无填充 64B 签名）；
/// - 私钥与验签使用系统 `CryptoKit` `Curve25519.Signing.PublicKey`，不引入第三方库；
/// - `ticket`、`card_key`、`card_id`、`last_online`、`device_id`、`device_seed` 全部存 Keychain（service `rstar_lic`，`ThisDeviceOnly`）；
/// - UserDefaults `set` 严禁写任何 `rstar_lic` 前缀键（见 `SecurityGuardPolicy.isAllowedSetKey`）；
/// - iOS `envOk` 固定为 `true`（不引入 Android 签名指纹/root 检查，避免误伤 TestFlight 与重签包）。
final class LicenseGuard {
    static let shared = LicenseGuard()

    /// 鉴权服务主域名（与 Android `LicenseGuard.baseUrl()` 1:1 一致，Cloudflare Workers 自定义域名）
    static let serverBaseURL = "https://auth.20263418.xyz"
    /// 鉴权服务备用域名（与 Android `LicenseGuard.backupUrl()` 1:1 一致：主域名解析/网络/TLS异常或 5xx/非 JSON 时自动兜底切换）
    static let serverBackupURL = "https://auth.rstarauto.dpdns.org"
    static let packageName = "com.rstar.carcontrol"
    static let appVersion = "1.0"
    static let keychainService = "rstar_lic"
    static let defaultFeatures = "ctrl,status,trip,btkey"

    /// 命中后必须清除本地票据与卡密并回 `cleared:true` 的 6 个致命业务码
    static let fatalCodes: Set<String> = [
        "NOT_BOUND", "CARD_STATUS", "CARD_REVOKED", "CARD_NOT_FOUND", "TICKET_REVOKED", "TICKET_EXPIRED",
    ]

    /// 可选 JS 执行闭包（单测注入用）；未注入时必须回退到 .rstarEvaluateJS 通知，绝不能静默丢弃回调
    var jsEvaluator: ((String) -> Void)?

    /// 单测可注入自定义 URLSession 工厂（如挂载 URLProtocol stub 离线拦截网络）；默认为 nil 使用 ephemeral session
    var urlSessionFactory: (() -> URLSession)?

    private let lock = NSLock()
    private var cachedDeviceId: String?

    private init() {}

    /// iOS 环境完整性固定为 true（不拦截重签/TestFlight）
    var envOk: Bool { true }

    // MARK: - Keychain（Security 框架原生接口，service = rstar_lic）

    private func keychainBaseQuery(account: String) -> [String: Any] {
        return [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keychainService,
            kSecAttrAccount as String: account,
        ]
    }

    private func kcSet(_ account: String, value: String?) {
        lock.lock()
        defer { lock.unlock() }
        guard let value = value, let data = value.data(using: .utf8) else {
            let q = keychainBaseQuery(account: account)
            SecItemDelete(q as CFDictionary)
            return
        }
        let query = keychainBaseQuery(account: account)
        let updateAttrs: [String: Any] = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, updateAttrs as CFDictionary)
        if status == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            if addStatus != errSecSuccess && addStatus != errSecDuplicateItem {
                // 并发兜底：重复时再尝试更新一次
                if addStatus == errSecDuplicateItem {
                    SecItemUpdate(query as CFDictionary, updateAttrs as CFDictionary)
                }
            }
        }
    }

    private func kcGet(_ account: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        var query = keychainBaseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func kcDelete(_ account: String) {
        lock.lock()
        defer { lock.unlock() }
        let query = keychainBaseQuery(account: account)
        SecItemDelete(query as CFDictionary)
    }

    // MARK: - 设备标识与指纹（deviceId 由 Keychain 持久化 seed 派生）

    private func persistentSeed() -> String {
        if let existing = kcGet("device_seed"), existing.count == 32 {
            return existing.lowercased()
        }
        let seed = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        kcSet("device_seed", value: seed)
        return seed
    }

    private static func sha256Hex(_ string: String) -> String {
        let digest = SHA256.hash(data: Data(string.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    func deviceId() -> String {
        if let cached = cachedDeviceId, !cached.isEmpty { return cached }
        if let stored = kcGet("device_id"), stored.count >= 16 {
            cachedDeviceId = stored
            return stored
        }
        let seed = persistentSeed()
        let full = Self.sha256Hex("rstar-device-v1|\(seed)")
        let derived = String(full.prefix(32))
        kcSet("device_id", value: derived)
        cachedDeviceId = derived
        return derived
    }

    /// 环境指纹（替代 Android `android_id` 指纹）：`SHA256("rstar-lic-v1|<seed>|com.rstar.carcontrol")` 前 16 字节 hex
    func environmentFingerprint() -> String {
        let seed = persistentSeed()
        return String(Self.sha256Hex("rstar-lic-v1|\(seed)|\(Self.packageName)").prefix(32))
    }

    /// 当前绑定车辆 VIN（统一大写 trim，对应 Android `currentVin` 读 `xingrui` 存储的 `vin`）
    func currentVin() -> String {
        let raw = UserDefaults.standard.string(forKey: "vin") ?? ""
        return raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    // MARK: - Ed25519 验签与票据解析（对应 `LicenseGuard.z`）

    private func publicKeyData() -> Data {
        let enc: [UInt8] = [
            0x69, 0xfa, 0x17, 0xc7, 0xb3, 0x67, 0x9c, 0x94, 0xdb, 0xcf, 0xfb, 0xe9, 0x8d, 0xa4, 0xdc, 0xd2,
            0x24, 0x10, 0x12, 0xed, 0xad, 0x9c, 0xa8, 0x38, 0xec, 0xff, 0x89, 0x20, 0x84, 0x30, 0xc5, 0x15,
        ]
        let mask: [UInt8] = [
            0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88, 0x99, 0xaa, 0xbb, 0xcc, 0xdd, 0xee, 0xff, 0x0f,
            0x2b, 0x7d, 0x19, 0x64, 0xa8, 0x3e, 0x51, 0x9c, 0x06, 0xfa, 0x4d, 0x82, 0x35, 0xbe, 0x60, 0xc7,
        ]
        var out = [UInt8](repeating: 0, count: 32)
        for i in 0..<32 { out[i] = enc[i] ^ mask[i] }
        return Data(out)
    }

    private lazy var publicKey: Curve25519.Signing.PublicKey? = {
        guard let key = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKeyData()) else {
            return nil
        }
        return key
    }()

    /// Base64URL 无填充解码（兼容 Android Base64 flag 11 = URL_SAFE | NO_WRAP | NO_PADDING）
    static func decodeBase64URL(_ s: String) -> Data? {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        t = t.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let rem = t.count % 4
        if rem == 2 { t += "==" } else if rem == 3 { t += "=" } else if rem == 1 { return nil }
        return Data(base64Encoded: t)
    }

    /// 解析并验签票据（Ed25519 over ASCII(P)，v == 1，jti 非空）
    func parseTicket(_ ticket: String) -> [String: Any]? {
        let t = ticket.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count >= 20 else { return nil }
        guard let firstDot = t.firstIndex(of: "."), firstDot != t.startIndex,
              let lastDot = t.lastIndex(of: "."), firstDot == lastDot else {
            return nil
        }
        let p = String(t[..<firstDot])
        let sStart = t.index(after: firstDot)
        let s = String(t[sStart...])
        guard s.count >= 80, s.count < 1000 else { return nil }
        guard let sigData = Self.decodeBase64URL(s), sigData.count == 64 else { return nil }
        guard let pk = publicKey else { return nil }
        let messageData = Data(p.utf8)
        guard pk.isValidSignature(sigData, for: messageData) else { return nil }
        guard let payloadData = Self.decodeBase64URL(p),
              let obj = try? JSONSerialization.jsonObject(with: payloadData),
              let json = obj as? [String: Any] else {
            return nil
        }
        let vNum: Int
        if let n = json["v"] as? NSNumber { vNum = n.intValue }
        else { vNum = 1 }
        guard vNum == 1 else { return nil }
        let jti = json["jti"] as? String ?? ""
        guard !jti.isEmpty else { return nil }
        return json
    }

    private func optInt64(_ any: Any?, default def: Int64 = 0) -> Int64 {
        if let n = any as? NSNumber { return n.int64Value }
        if let s = any as? String, let v = Int64(s) { return v }
        return def
    }

    private func optInt(_ any: Any?, default def: Int) -> Int {
        if let n = any as? NSNumber { return n.intValue }
        if let s = any as? String, let v = Int(s) { return v }
        return def
    }

    /// 对应 `LicenseGuard.j(payload, feat)`：feat 为空或 `"all"` 直接放行，否则必须在票据 `feat` 逗号列表内
    private func checkFeature(_ payload: [String: Any], feat: String?) -> Bool {
        guard let f = feat, !f.isEmpty, f != "all" else { return true }
        let ticketFeat = payload["feat"] as? String ?? Self.defaultFeatures
        if !ticketFeat.contains(f) { return false }
        return ticketFeat.components(separatedBy: ",").contains(f)
    }

    // MARK: - 状态机（对应 `A(ctx, vin, feat)` 7 步短路顺序）

    /// 计算授权状态：`active / grace / expired / none / vin_mismatch / env_invalid`
    func state(vin: String? = nil, feat: String? = nil) -> String {
        // ① 环境校验（iOS envOk 恒 true）
        guard envOk else { return "env_invalid" }

        // ② 票据存在、格式、签名、deviceId 绑定校验
        let ticket = kcGet("ticket") ?? ""
        guard ticket.count >= 20, let payload = parseTicket(ticket) else { return "none" }
        let ticketDevice = payload["deviceId"] as? String ?? ""
        guard !ticketDevice.isEmpty, ticketDevice == deviceId() else { return "none" }

        // ③ VIN 一致性（传入 vin 与票据 vin 均非空时忽略大小写比较）
        let reqVin = (vin ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let tVin = payload["vin"] as? String ?? ""
        if !reqVin.isEmpty && !tVin.isEmpty {
            if tVin.lowercased() != reqVin.lowercased() {
                return "vin_mismatch"
            }
        }

        // ④ 功能权限集合检查
        guard checkFeature(payload, feat: feat) else { return "none" }

        // ⑤⑥⑦ 有效期与宽限期（在线宽限上限 lastOnline + 7 天）
        let now = Int64(Date().timeIntervalSince1970)
        let exp = optInt64(payload["exp"], default: 0)
        let grace = optInt(payload["grace"], default: 3)
        if now < exp { return "active" }

        var deadline = exp + Int64(grace) * 86400
        let lastOnline = Int64(kcGet("last_online") ?? "") ?? 0
        if lastOnline > 0 {
            let onlineLimit = lastOnline + 604800
            deadline = min(deadline, onlineLimit)
        }
        if grace > 0 && now <= deadline { return "grace" }
        return "expired"
    }

    /// 对应 `u(ctx, vin, feat)`：active / grace 返回 true
    func u(vin: String, feat: String?) -> Bool {
        let s = state(vin: vin, feat: feat)
        return s == "active" || s == "grace"
    }

    func requireFeat(_ feat: String) -> Bool {
        return u(vin: currentVin(), feat: feat)
    }

    func isCtrlAllowed() -> Bool {
        return u(vin: currentVin(), feat: "ctrl")
    }

    /// 拒绝授权响应（四键精确 JSON：`ok:false, err:NOT_LICENSED, authState, code:NOT_LICENSED`）
    func denyFeat(_ feat: String) -> String {
        let authState = state(vin: currentVin(), feat: feat)
        let obj: [String: Any] = [
            "ok": false,
            "err": "NOT_LICENSED",
            "authState": authState,
            "code": "NOT_LICENSED",
        ]
        return SecurityGuardPolicy.jsonString(obj, fallback: "{\"ok\":false,\"err\":\"NOT_LICENSED\",\"authState\":\"\(authState)\",\"code\":\"NOT_LICENSED\"}")
    }

    // MARK: - statusJson 与 cfgAuthFragment

    private func statusDictionary() -> [String: Any] {
        let s = state(vin: currentVin(), feat: nil)
        let ticket = kcGet("ticket") ?? ""
        var dict: [String: Any] = [
            "ok": true,
            "action": "status",
            "state": s,
            "authState": s,
            "envOk": envOk,
        ]
        let parsed = ticket.count >= 20 ? parseTicket(ticket) : nil
        if let p = parsed {
            let exp = optInt64(p["exp"], default: 0)
            let grace = optInt(p["grace"], default: 3)
            let iat = optInt64(p["iat"], default: 0)
            dict["plan"] = p["plan"] as? String ?? "pro"
            dict["feat"] = p["feat"] as? String ?? Self.defaultFeatures
            dict["vin"] = p["vin"] as? String ?? ""
            dict["cardId"] = p["card_id"] as? String ?? (kcGet("card_id") ?? "")
            dict["cardKey"] = kcGet("card_key") ?? ""
            dict["iat"] = iat
            dict["exp"] = exp
            dict["grace"] = grace
            dict["needRenew"] = Int64(Date().timeIntervalSince1970) >= (exp - 43200)
        } else {
            dict["plan"] = ""
            dict["feat"] = ""
            dict["vin"] = ""
            dict["cardId"] = ""
            dict["cardKey"] = ""
            dict["exp"] = 0
            dict["grace"] = 0
            dict["needRenew"] = false
        }
        dict["lastOnlineAt"] = Int64(kcGet("last_online") ?? "") ?? 0
        dict["deviceId"] = deviceId()
        dict["hasTicket"] = ticket.count >= 20
        dict["server"] = Self.serverBaseURL
        return dict
    }

    func statusJson() -> String {
        return SecurityGuardPolicy.jsonString(statusDictionary(), fallback: "{\"ok\":true,\"state\":\"none\",\"authState\":\"none\",\"envOk\":true}")
    }

    /// 拼接到 `Android.cfg()` 末尾的 3 个授权键片段（`cfgAuthFragment` 1:1）
    func cfgAuthFragment() -> String {
        let st = statusDictionary()
        let authState = (st["authState"] as? String ?? "none").replacingOccurrences(of: "\"", with: "")
        let exp = optInt64(st["exp"], default: 0)
        let grace = optInt(st["grace"], default: 3)
        return ",\"authState\":\"\(authState)\",\"authExp\":\(exp),\"authGraceDays\":\(grace)"
    }

    // MARK: - JS 回调（主线程）

    private func emitJS(_ script: String) {
        let work = { [weak self] in
            guard let self = self else { return }
            if let eval = self.jsEvaluator {
                eval(script)
            } else {
                // 与 WebBridgeRouter / BridgeRuntime / GeelyNgwClient 一致：走 .rstarEvaluateJS 广播，
                // 由 WebContainerViewController 在主线程执行 webView.evaluateJavaScript（修复 jsEvaluator 恒 nil 导致回调被吞）。
                NotificationCenter.default.post(name: .rstarEvaluateJS, object: script)
            }
        }
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }

    private func pushStatusCacheToJS() {
        let sj = statusJson()
        let lit = SecurityGuardPolicy.jsSingleQuoted(sj)
        emitJS("try{window.__rstarSyncBridge && window.__rstarSyncBridge('licStatus', \(lit));}catch(e){}")
    }

    private func sendLicCallback(action: String, extra: [String: Any], silent: Bool, stateOverride: String? = nil) {
        var merged = extra
        let st = statusDictionary()
        let curState = stateOverride ?? (st["state"] as? String ?? "none")
        merged["action"] = action
        merged["state"] = curState
        merged["authState"] = curState
        if merged["silent"] == nil { merged["silent"] = silent }
        if merged["ok"] == nil { merged["ok"] = false }
        // 附带常用状态字段，便于前端一次回调完成 UI 同步
        for k in ["exp", "grace", "plan", "feat", "vin", "cardKey", "lastOnlineAt", "cardId", "hasTicket", "needRenew", "envOk"] {
            if merged[k] == nil, let v = st[k] { merged[k] = v }
        }
        let lit = SecurityGuardPolicy.jsonLiteral(merged)
        // 先同步刷新热缓存，再触发前端回调（前端 __licCb 同时兼容对象与 JSON 字符串入参）
        pushStatusCacheToJS()
        emitJS("try{window.__licCb && window.__licCb(\(lit));}catch(e){}")
    }

    // MARK: - 云端四接口（主备双域名自动兜底，超时对齐 Android connect 5s / read 8s，action 不进 body）

    /// 串行传递最近一次单次请求的失败原因（对应 Android `post` 中的 `lastErr`）
    private final class LastErrBox {
        var value: [String: Any] = ["ok": false, "code": "NETWORK", "err": "NETWORK"]
    }

    /// 单次 HTTPS POST（对应 Android `postOnce`）：
    /// 返回 nil（触发切备）的条件仅为：非 https URL、连接/DNS/TLS/超时异常、HTTP >= 500、空响应体、非 JSON 字典；
    /// HTTP 4xx 等返回合法 JSON 的业务响应直接透传，不触发切备。
    private func postOnce(base: String, path: String, body: [String: Any], lastErr: LastErrBox, completion: @escaping ([String: Any]?) -> Void) {
        // 确保 body 中绝不包含 action 字段
        var cleanBody = body
        cleanBody.removeValue(forKey: "action")
        guard let url = URL(string: base + path), url.scheme?.lowercased() == "https" else {
            lastErr.value = ["ok": false, "code": "BAD_URL", "err": "BAD_URL"]
            completion(nil)
            return
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8.0)
        request.httpMethod = "POST"
        request.timeoutInterval = 8.0
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try? JSONSerialization.data(withJSONObject: cleanBody, options: [])

        let session: URLSession
        if let customFactory = urlSessionFactory {
            session = customFactory()
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 8.0
            config.timeoutIntervalForResource = 12.0
            session = URLSession(configuration: config)
        }
        let task = session.dataTask(with: request) { data, response, error in
            defer { session.finishTasksAndInvalidate() }
            // 1) 网络/DNS/TLS/超时异常（对应安卓 catch Throwable）：记 NETWORK，返回 nil 触发切备
            guard error == nil, let httpResp = response as? HTTPURLResponse else {
                lastErr.value = ["ok": false, "code": "NETWORK", "err": "NETWORK"]
                completion(nil)
                return
            }
            let httpCode = httpResp.statusCode
            // 2) HTTP 5xx 或空响应体：记 HTTP_<code>，返回 nil 触发切备
            guard let bodyData = data, !bodyData.isEmpty else {
                lastErr.value = ["ok": false, "code": "HTTP_\(httpCode)"]
                completion(nil)
                return
            }
            if httpCode >= 500 {
                lastErr.value = ["ok": false, "code": "HTTP_\(httpCode)"]
                completion(nil)
                return
            }
            // 3) 非 5xx 且非空：解析为 JSON 字典则直接透传业务响应（含 4xx 业务错误码，不切备）；非 JSON 记 HTTP_<code> 切备
            if let obj = try? JSONSerialization.jsonObject(with: bodyData, options: []), let dict = obj as? [String: Any] {
                completion(dict)
            } else {
                lastErr.value = ["ok": false, "code": "HTTP_\(httpCode)"]
                completion(nil)
            }
        }
        task.resume()
    }

    /// 主备顺序兜底（对应 Android `post`）：先试主域名 `serverBaseURL`，失败再试备用 `serverBackupURL`，均失败返回 `lastErr`
    private func postJSON(path: String, body: [String: Any], completion: @escaping ([String: Any]) -> Void) {
        let lastErr = LastErrBox()
        let primary = Self.serverBaseURL
        let backup = Self.serverBackupURL
        postOnce(base: primary, path: path, body: body, lastErr: lastErr) { [weak self] resp in
            if let resp = resp {
                DispatchQueue.main.async { completion(resp) }
                return
            }
            guard let self = self, !backup.isEmpty, backup != primary else {
                DispatchQueue.main.async { completion(lastErr.value) }
                return
            }
            self.postOnce(base: backup, path: path, body: body, lastErr: lastErr) { resp2 in
                if let resp2 = resp2 {
                    DispatchQueue.main.async { completion(resp2) }
                } else {
                    DispatchQueue.main.async { completion(lastErr.value) }
                }
            }
        }
    }

    private func deviceModelString() -> String {
        var systemInfo = utsname()
        uname(&systemInfo)
        let machineMirror = Mirror(reflecting: systemInfo.machine)
        let identifier = machineMirror.children.reduce("") { identifier, element in
            guard let value = element.value as? Int8, value != 0 else { return identifier }
            return identifier + String(UnicodeScalar(UInt8(value)))
        }
        return identifier.isEmpty ? "iPhone" : identifier
    }

    private func osVersionString() -> String {
        return "iOS " + UIDevice.current.systemVersion
    }

    private func isValidCardKey(_ s: String) -> Bool {
        let pattern = "^RSTAR(-[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{4}){4}$"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
        let range = NSRange(s.startIndex..<s.endIndex, in: s)
        return regex.firstMatch(in: s, range: range) != nil
    }

    private func isValidVin(_ s: String) -> Bool {
        if s.count != 17 { return false }
        let pattern = "^[A-Z0-9]{17}$"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
        let range = NSRange(s.startIndex..<s.endIndex, in: s)
        return regex.firstMatch(in: s, range: range) != nil
    }

    private func applyFatalClear() {
        kcDelete("ticket")
        kcDelete("card_key")
        kcDelete("card_id")
        kcSet("last_online", value: "0")
    }

    private func handleTicketGrantingResult(action: String, server: [String: Any], cardKeyUsed: String?, silent: Bool) {
        let okFlag = (server["ok"] as? Bool) ?? ((server["ok"] as? NSNumber)?.boolValue ?? false)
        let code = server["code"] as? String ?? server["err"] as? String ?? ""
        let newTicket = server["ticket"] as? String ?? ""
        if okFlag && !newTicket.isEmpty && parseTicket(newTicket) != nil {
            kcSet("ticket", value: newTicket)
            if let cid = server["card_id"] as? String, !cid.isEmpty {
                kcSet("card_id", value: cid)
            } else if let cidNum = server["card_id"] as? NSNumber {
                kcSet("card_id", value: cidNum.stringValue)
            }
            if let ck = cardKeyUsed, !ck.isEmpty {
                kcSet("card_key", value: ck)
            }
            if let srvKey = server["card_key"] as? String, !srvKey.isEmpty {
                kcSet("card_key", value: srvKey)
            }
            kcSet("last_online", value: String(Int64(Date().timeIntervalSince1970)))
            var extra: [String: Any] = ["ok": true, "code": "OK"]
            if let msg = server["msg"] as? String { extra["msg"] = msg }
            if let msg = server["message"] as? String { extra["message"] = msg }
            sendLicCallback(action: action, extra: extra, silent: silent)
            return
        }

        if Self.fatalCodes.contains(code) {
            applyFatalClear()
            var extra: [String: Any] = [
                "ok": false, "code": code, "err": code,
                "state": "none", "authState": "none", "cleared": true,
            ]
            if let msg = server["msg"] as? String { extra["msg"] = msg }
            if let msg = server["message"] as? String { extra["message"] = msg }
            sendLicCallback(action: action, extra: extra, silent: silent, stateOverride: "none")
            return
        }

        let failCode = code.isEmpty ? "NETWORK" : code
        var extra: [String: Any] = [
            "ok": false, "code": failCode, "err": failCode, "cleared": false,
        ]
        if let msg = server["msg"] as? String { extra["msg"] = msg }
        if let msg = server["message"] as? String { extra["message"] = msg }
        sendLicCallback(action: action, extra: extra, silent: silent)
    }

    /// 激活：`POST /api/auth/activate`，卡密与 VIN 先本地校验
    func activate(cardKey: String, silent: Bool = false) {
        let card = cardKey.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard envOk else {
            sendLicCallback(action: "activate", extra: ["ok": false, "code": "ENV_INVALID", "err": "ENV_INVALID"], silent: silent)
            return
        }
        guard isValidCardKey(card) else {
            sendLicCallback(action: "activate", extra: ["ok": false, "code": "INVALID_CARD", "err": "INVALID_CARD"], silent: silent)
            return
        }
        let vin = currentVin()
        guard isValidVin(vin) else {
            sendLicCallback(action: "activate", extra: ["ok": false, "code": "INVALID_VIN", "err": "INVALID_VIN"], silent: silent)
            return
        }
        let body: [String: Any] = [
            "card_key": card,
            "vin": vin,
            "deviceId": deviceId(),
            "model": deviceModelString(),
            "osVer": osVersionString(),
            "appVer": Self.appVersion,
        ]
        DispatchQueue.global(qos: .userInitiated).async {
            self.postJSON(path: "/api/auth/activate", body: body) { [weak self] resp in
                self?.handleTicketGrantingResult(action: "activate", server: resp, cardKeyUsed: card, silent: silent)
            }
        }
    }

    /// 续期：`POST /api/auth/renew`
    func renew(silent: Bool = false) {
        let ticket = kcGet("ticket") ?? ""
        guard !ticket.isEmpty else {
            sendLicCallback(action: "renew", extra: ["ok": false, "code": "NO_TICKET", "err": "NO_TICKET"], silent: silent)
            return
        }
        let body: [String: Any] = [
            "ticket": ticket,
            "deviceId": deviceId(),
            "vin": currentVin(),
            "appVer": Self.appVersion,
        ]
        DispatchQueue.global(qos: .userInitiated).async {
            self.postJSON(path: "/api/auth/renew", body: body) { [weak self] resp in
                self?.handleTicketGrantingResult(action: "renew", server: resp, cardKeyUsed: nil, silent: silent)
            }
        }
    }

    /// 恢复授权：`POST /api/auth/restore`，HTTP body 严格只有 `deviceId` 和 `vin` 两个键
    func restore(silent: Bool = true) {
        let vin = currentVin()
        guard isValidVin(vin) else {
            // 非 17 位 VIN 不发 HTTP 请求；静默恢复失败不打扰用户（cleared 不设 true）
            sendLicCallback(action: "restore", extra: ["ok": false, "code": "INVALID_VIN", "err": "INVALID_VIN"], silent: silent)
            return
        }
        let body: [String: Any] = [
            "deviceId": deviceId(),
            "vin": vin,
        ]
        DispatchQueue.global(qos: .userInitiated).async {
            self.postJSON(path: "/api/auth/restore", body: body) { [weak self] resp in
                self?.handleTicketGrantingResult(action: "restore", server: resp, cardKeyUsed: nil, silent: silent)
            }
        }
    }

    /// 解绑：`POST /api/auth/unbind`，HTTP body 为本地 `card_key` 与 `deviceId`（不传 ticket 字段）
    func unbind(cardKeyOrArg: String) {
        let stored = kcGet("card_key") ?? ""
        let trimmedArg = cardKeyOrArg.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let cardToUse = !stored.isEmpty ? stored : trimmedArg
        guard !cardToUse.isEmpty else {
            sendLicCallback(action: "unbind", extra: ["ok": false, "code": "NO_CARD_KEY", "err": "NO_CARD_KEY"], silent: false)
            return
        }
        let body: [String: Any] = [
            "card_key": cardToUse,
            "deviceId": deviceId(),
        ]
        DispatchQueue.global(qos: .userInitiated).async {
            self.postJSON(path: "/api/auth/unbind", body: body) { [weak self] resp in
                guard let self = self else { return }
                let okFlag = (resp["ok"] as? Bool) ?? ((resp["ok"] as? NSNumber)?.boolValue ?? false)
                let code = resp["code"] as? String ?? resp["err"] as? String ?? ""
                if okFlag || Self.fatalCodes.contains(code) {
                    self.kcDelete("ticket")
                    self.kcDelete("card_key")
                    self.kcDelete("card_id")
                    self.kcSet("last_online", value: "0")
                    self.sendLicCallback(
                        action: "unbind",
                        extra: ["ok": okFlag, "code": okFlag ? "OK" : code, "err": okFlag ? "" : code, "cleared": true],
                        silent: false,
                        stateOverride: "none"
                    )
                } else {
                    let failCode = code.isEmpty ? "NETWORK" : code
                    var extra: [String: Any] = ["ok": false, "code": failCode, "err": failCode, "cleared": false]
                    if let msg = resp["msg"] as? String { extra["msg"] = msg }
                    if let msg = resp["message"] as? String { extra["message"] = msg }
                    self.sendLicCallback(action: "unbind", extra: extra, silent: false)
                }
            }
        }
    }

    // MARK: - 原生桥静态便捷入口（与 Android 方法名对应，供 WebBridgeRouter 与自检调用）

    func licStatus() -> String { return statusJson() }
    func licActivate(_ cardKey: String) { activate(cardKey: cardKey, silent: false) }
    func licRenew() { renew(silent: false) }
    func licUnbind(_ cardKeyOrArg: String) { unbind(cardKeyOrArg: cardKeyOrArg) }
    func licRestore() { restore(silent: true) }

    // MARK: - 数字钥匙桥 `dkble(cmd, jsonArg)` 前置门禁（含四免授权分支，对齐 Bridge.dkble 字节码）

    /// 返回非 nil 表示已完成本次 `dkble` 处理并应直接返回该字符串；
    /// 返回 nil 表示不属于免授权命令且已通过 `requireFeat("btkey")`，调用方应继续交给 BLE/DK 引擎（t77）。
    func handleDkbleGateOrNil(cmd: String, jsonArg: String) -> String? {
        switch cmd {
        case "openSetting":
            // 委托 DkBleManager 智能处理：未决定权限触发系统授权弹窗、已拒绝跳本 App 设置页
            return DkBleManager.shared.performOpenSetting(targetRaw: jsonArg)
        case "widgetState":
            saveWidgetState(jsonArg)
            return "{\"ok\":true}"
        case "widgetHb":
            let ts = String(Int64(Date().timeIntervalSince1970 * 1000))
            UserDefaults.standard.set(ts, forKey: "widget_hb")
            sharedAppGroupDefaults()?.set(ts, forKey: "widget_hb")
            return "{\"ok\":true}"
        case "widgetAck":
            let ts = String(Int64(Date().timeIntervalSince1970 * 1000))
            sharedAppGroupDefaults()?.set(jsonArg.isEmpty ? ts : jsonArg, forKey: "widget_ack")
            return "{\"ok\":true}"
        default:
            break
        }
        // 非免授权命令强制过 btkey 授权门禁
        if !requireFeat("btkey") {
            return denyFeat("btkey")
        }
        return nil
    }

    /// 写入小组件共享状态（App Group `group.com.rstar.carcontrol`），并触发 WidgetKit 时间线刷新
    func saveWidgetState(_ jsonString: String) {
        UserDefaults.standard.set(jsonString, forKey: "widget_state")
        if let defaults = sharedAppGroupDefaults() {
            defaults.set(jsonString, forKey: "widget_state")
        }
        // t80：委托共享存储层立即落盘 App Group、后台预热 640/480 车漆 PNG 缓存并 reloadAllTimelines
        _ = WidgetSharedStore.shared.saveWidgetState(jsonString)
        refreshWidgetsTimelines()
    }

    func sharedAppGroupDefaults() -> UserDefaults? {
        let suiteName = Bundle.main.object(forInfoDictionaryKey: "RStarAppGroup") as? String ?? "group.com.rstar.carcontrol"
        return UserDefaults(suiteName: suiteName)
    }

    private func refreshWidgetsTimelines() {
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// 到期前自动续期检查（对应 Android `renewIfNeeded`：needRenew 时后台静默续期）
    func renewIfNeeded() {
        let st = statusDictionary()
        if (st["needRenew"] as? Bool) == true, (st["hasTicket"] as? Bool) == true {
            renew(silent: true)
        }
    }
}
