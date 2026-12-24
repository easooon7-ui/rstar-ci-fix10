import Foundation
import CryptoKit

// MARK: - DkNet 响应结构（`ok()` 与 `msg()` 对齐原版 DkNet$Resp 字节码）

struct DkNetResp {
    let status: Int
    let body: String
    let json: [String: Any]?

    var codeStr: String {
        guard let j = json, let c = j["code"], !(c is NSNull) else { return "" }
        if let s = c as? String { return s }
        if let n = c as? NSNumber { return n.stringValue }
        return ""
    }

    /// `DkNet.Resp.ok()`：HTTP ∈ [200,300)；若 code 非空则属于 {"0","200","000000","success"}；code 为空时要求 body 以 `{` 开头
    func ok() -> Bool {
        guard status >= 200 && status < 300 else { return false }
        let code = codeStr.trimmingCharacters(in: .whitespacesAndNewlines)
        if !code.isEmpty {
            return code == "0" || code == "200" || code == "000000" || code.lowercased() == "success"
        }
        if let j = json, let s = j["success"] as? Bool, s { return true }
        return body.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{")
    }

    /// `Resp.msg()`：顶层或 data 字典中的 msg/message/desc/description/errorMsg/errorMessage
    func msg() -> String {
        guard let j = json else { return "" }
        for k in ["msg", "message", "desc", "description", "errorMsg", "errorMessage"] {
            if let s = j[k] as? String, s != "null", !s.isEmpty { return s }
        }
        if let d = j["data"] as? [String: Any] {
            for k in ["msg", "message", "desc"] {
                if let s = d[k] as? String, s != "null", !s.isEmpty { return s }
            }
        }
        return ""
    }
}

// MARK: - 数字钥匙云端客户端（严格移植原版 `DkNet` 网关签名 + `DkFlow` 流程）

final class DkCloudClient {
    static let shared = DkCloudClient()

    static let defaultHost = "https://gric-hf-api.geely.com"
    static let connectTimeout: TimeInterval = 12.0
    static let readTimeout: TimeInterval = 12.0

    static let pathVehicleDetail = "/ms-vehicle-account/api/v1.0/vehicle-detail?os=1"
    static let pathCreateCert = "/ms-tsp-dkbs-geely/api/v1.0/app/certificatecenter/create-app-certificate"
    static let pathKeyListV2 = "/ms-tsp-dkbs-geely/api/v2.0/app/digital-key-center/key-list"
    static let pathKeyListV15 = "/ms-tsp-bks-geely/api/v1.5/digital-key-center/key-list"
    static let pathKeyInfoV2 = "/ms-tsp-dkbs-geely/api/v1.0/app/digital-key-center/key-info"
    static let pathKeyInfoV15 = "/ms-tsp-bks-geely/api/v1.5/digital-key-center/key-info"
    static let pathActiveBlu15 = "/ms-tsp-bks-geely/api/v1.5/digital-key-center/active-blu-key"
    static let pathCreateOwner = "/ms-tsp-dkbs-geely/api/v1.0/app/digital-key-center/create-owner-blu-key"
    static let pathRepush = "/ms-tsp-dkbs-geely/api/v1.0/app/digital-key-center/repush-key-to-vehicle"
    static let pathLoopStatus = "/ms-tsp-dkbs-geely/api/v1.0/app/digital-key-center/loop-key-status"
    static let pathAuthBlu = "/ms-tsp-dkbs-geely/api/v1.0/app/digital-key-center/auth-blu-key"
    static let pathRemoveKey = "/ms-tsp-dkbs-geely/api/v1.0/app/digital-key-center/remove-one-key"

    /// `alreadyAccepted` 8 个幂等放行关键词（lower 后子串匹配）+ 中文幂等补充
    static let alreadyAcceptedKeywords = [
        "已存在", "已绑定", "已激活", "同步中",
        "already exist", "already bound", "already active", "in progress",
    ]

    static func alreadyAccepted(body: String, msg: String) -> Bool {
        let s = (body + " " + msg).lowercased()
        if alreadyAcceptedKeywords.contains(where: { s.contains($0.lowercased()) }) { return true }
        for extra in ["重复", "已有车主钥匙", "已开通", "已下发", "exist"] {
            if s.contains(extra) { return true }
        }
        return false
    }

    static func existsLike(body: String, msg: String) -> Bool {
        let s = (body + " " + msg).lowercased()
        if alreadyAccepted(body: body, msg: msg) { return true }
        for k in ["只能有一把", "已拥有", "车主钥匙已", "1036b026", "duplicate"] {
            if s.contains(k.lowercased()) { return true }
        }
        return false
    }

    // MARK: 状态与缓存（线程安全由 stateLock 保护）

    private let stateLock = NSLock()
    private let taskQueue = DispatchQueue(label: "com.rstar.dk.flow.serial", qos: .userInitiated)
    private let keylistQueue = DispatchQueue(label: "com.rstar.dk.keylist.serial", qos: .userInitiated)

    private var busy = false
    private var phase = "idle"
    private var statusMsg = ""
    private var lastOk = false

    private var keylistInFlight = false
    private var cachedKeyListResult: [String: Any]? = nil
    private var cachedKeyListAt: TimeInterval = 0
    private var cachedKeyListScope = ""

    private var session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 12.0
        cfg.timeoutIntervalForResource = 20.0
        cfg.httpShouldSetCookies = false
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: cfg)
    }()

    private init() {}

    // MARK: 基础辅助与身份读取

    private func ud() -> UserDefaults { UserDefaults.standard }

    private func trace(_ s: String) {
        DkCertStore.shared.trace(s)
    }

    static func argStr(_ v: Any?) -> String {
        if let s = v as? String { return s == "null" ? "" : s }
        if let n = v as? NSNumber { return n.stringValue }
        return ""
    }

    private func ngMetaDict() -> [String: Any] {
        guard let raw = ud().string(forKey: "ngMeta"), let d = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return [:] }
        return obj
    }

    private func curVin() -> String {
        let v1 = (ud().string(forKey: "vin") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !v1.isEmpty { return v1.uppercased() }
        let meta = ngMetaDict()
        let v2 = Self.argStr(meta["vin"]).trimmingCharacters(in: .whitespacesAndNewlines)
        return v2.uppercased()
    }

    private func curUserId() -> String {
        for k in ["userId", "ngUserId"] {
            if let s = ud().string(forKey: k), !s.isEmpty, s != "null" { return s }
        }
        let meta = ngMetaDict()
        for k in ["userId", "user_id", "uid", "memberId"] {
            let s = Self.argStr(meta[k])
            if !s.isEmpty { return s }
        }
        // JWT payload 兜底（ngToken / accToken 为 JWT 时提取 userId/sub/uid）
        for tkKey in ["ngToken", "accToken", "token"] {
            if let tk = ud().string(forKey: tkKey), let uid = Self.userIdFromJWT(tk), !uid.isEmpty {
                return uid
            }
        }
        return ""
    }

    static func userIdFromJWT(_ token: String) -> String? {
        let parts = token.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var b64 = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b64.count % 4 != 0 { b64.append("=") }
        guard let data = Data(base64Encoded: b64),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        for k in ["userId", "user_id", "memberId", "uid", "userNo", "sub"] {
            let s = argStr(obj[k])
            if !s.isEmpty && s.count >= 3 { return s }
        }
        return nil
    }

    private func ngToken() -> String {
        let t = ud().string(forKey: "ngToken") ?? ""
        return t.isEmpty ? (ud().string(forKey: "token") ?? "") : t
    }

    private func deviceId() -> String {
        let d = LicenseGuard.shared.deviceId()
        return d.isEmpty ? "rstariosdevice0001" : d
    }

    private func tspPlatform() -> String {
        let t = Self.argStr(ngMetaDict()["tspPlatform"])
        if !t.isEmpty && t != "null" { return t }
        let u = ud().string(forKey: "tspPlatform") ?? ""
        return (u.isEmpty || u == "null") ? "3" : u
    }

    private func seriesCode() -> String {
        let sc = Self.argStr(ngMetaDict()["seriesCode"]).trimmingCharacters(in: .whitespacesAndNewlines)
        if !sc.isEmpty { return sc }
        let rawSeries = ud().string(forKey: "series") ?? ""
        if rawSeries.range(of: "^[A-Za-z0-9-]{2,20}$", options: .regularExpression) != nil {
            return rawSeries
        }
        if let r = rawSeries.range(of: "[A-Za-z][A-Za-z0-9]{2,}-?[A-Za-z0-9]*", options: .regularExpression) {
            return String(rawSeries[r])
        }
        return "FS11-A1"
    }

    // MARK: `DkNet` 网关签名与 HTTP 请求（严格对齐原版 `x-signature`）

    /// `DkNet.WHITE` 21 键签名白名单（小写）
    static let gatewaySignWhiteKeys: Set<String> = [
        "x-tenant-id", "x-sales-platform", "x-app-id", "x-api-signature-nonce", "x-timestamp",
        "x-api-signature-version", "x-project-id", "authorization", "accept-language", "x-device-id",
        "x-platform", "x-app-version", "x-ota-version", "x-device-brand", "x-device-model",
        "x-device-os-version", "x-vehicle-identifier", "x-vehicle-brand", "x-vehicle-series",
        "x-vehicle-model", "x-tsp-platform",
    ]

    static let gatewayHmacKeyAscii = "e70024ed24bda3cbd4a6295ed3fac5aa"

    /// 构造 `DkNet.sign` 的 StringToSign（公开为 internal 供单元测试精确断言）
    static func dkGatewayStringToSign(method: String, urlString: String, headers: [String: String], body: Data?) -> String {
        var sb = ""
        for key in headers.keys.sorted() {
            let lk = key.lowercased()
            let val = headers[key] ?? ""
            if gatewaySignWhiteKeys.contains(lk) && !val.isEmpty {
                sb += "\(lk):\(val)\n"
            }
        }
        // query 规范化
        if let qRange = urlString.range(of: "?") {
            let q = String(urlString[qRange.upperBound...])
            if !q.isEmpty {
                var pairs: [String] = []
                for seg in q.split(separator: "&", omittingEmptySubsequences: true) {
                    let s = String(seg)
                    let eq = s.firstIndex(of: "=")
                    let k: String
                    var v: String
                    if let e = eq {
                        k = String(s[..<e])
                        v = String(s[s.index(after: e)...])
                    } else {
                        k = s
                        v = ""
                    }
                    v = v.replacingOccurrences(of: "%2F", with: "/")
                         .replacingOccurrences(of: "*", with: "%2A")
                         .replacingOccurrences(of: "%3F", with: "?")
                    pairs.append("\(k)=\(v)")
                }
                sb += pairs.sorted().joined(separator: "&") + "\n"
            }
        }
        if let b = body, !b.isEmpty {
            sb += NgwSigner.md5Base64(b) + "\n"
        }
        sb += method.uppercased() + "\n"
        var pathPart = urlString
        if let qIdx = pathPart.firstIndex(of: "?") {
            pathPart = String(pathPart[..<qIdx])
        }
        if let lastCom = pathPart.range(of: ".com", options: .backwards) {
            pathPart = String(pathPart[lastCom.upperBound...])
        }
        sb += pathPart
        return sb
    }

    static func dkGatewaySignature(method: String, urlString: String, headers: [String: String], body: Data?) -> String {
        let sts = dkGatewayStringToSign(method: method, urlString: urlString, headers: headers, body: body)
        return NgwSigner.hmacSHA256Base64(keyAscii: gatewayHmacKeyAscii, message: sts)
    }

    private func buildDkHeaders(vin: String, token: String) -> [String: String] {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let osVer = "\(os.majorVersion).\(os.minorVersion)"
        var h: [String: String] = [
            "accept": "application/json; charset=UTF-8",
            "accept-language": "zh_CN",
            "authorization": token,
            "x-api-signature-nonce": UUID().uuidString.lowercased(),
            "x-api-signature-version": "2.1",
            "x-app-id": "GEELYCNCH001M0001",
            "x-app-version": "3.56.0",
            "x-device-brand": "Apple",
            "x-device-id": deviceId(),
            "x-device-model": "iPhone",
            "x-device-os-version": osVer,
            "x-platform": "Android",
            "x-sales-platform": "GEELY",
            "x-tenant-id": "GEELY",
            "x-timestamp": String(Int64(Date().timeIntervalSince1970 * 1000)),
            "x-tsp-platform": tspPlatform(),
            "x-vehicle-brand": "GEELY",
            "x-vehicle-series": Data(seriesCode().utf8).base64EncodedString(),
            "content-type": "application/json; charset=UTF-8",
        ]
        if !vin.isEmpty, let enc = GeelyCrypto.encryptVinCBC(vin), !enc.isEmpty {
            h["x-vehicle-identifier"] = enc
        }
        return h
    }

    private func dkRequest(path: String, method: String, body: [String: Any]?, tag: String, timeout: TimeInterval = 10.0) -> DkNetResp {
        let urlString = path.hasPrefix("http") ? path : (Self.defaultHost + path)
        guard let url = URL(string: urlString) else {
            return DkNetResp(status: -1, body: "{\"code\":\"-1\",\"msg\":\"URL构造失败\"}", json: ["code": "-1", "msg": "URL构造失败"])
        }
        var bodyData: Data? = nil
        if let b = body {
            bodyData = try? JSONSerialization.data(withJSONObject: b, options: [])
        }

        var headers = buildDkHeaders(vin: curVin(), token: ngToken())
        // 关键：签名头名必须是 x-signature，不能是 x-ca-signature，且 authorization 不带 Bearer 前缀
        headers.removeValue(forKey: "x-ca-signature")
        let sig = Self.dkGatewaySignature(method: method, urlString: urlString, headers: headers, body: bodyData)
        headers["x-signature"] = sig

        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = method.uppercased()
        for (k, v) in headers {
            req.setValue(v, forHTTPHeaderField: k)
        }
        if method.uppercased() != "GET", let bd = bodyData {
            req.httpBody = bd
        }

        let sem = DispatchSemaphore(value: 0)
        var respData: Data? = nil
        var httpStatus = -1
        var errText = ""
        let task = session.dataTask(with: req) { data, resp, error in
            respData = data
            if let http = resp as? HTTPURLResponse { httpStatus = http.statusCode }
            if let e = error { errText = e.localizedDescription }
            sem.signal()
        }
        task.resume()
        let waited = sem.wait(timeout: .now() + timeout + 2.0)
        if waited == .timedOut {
            task.cancel()
            errText = "请求超时"
        }

        let bodyStr = respData.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        let json = (try? JSONSerialization.jsonObject(with: respData ?? Data())) as? [String: Any]
        let r = DkNetResp(status: httpStatus, body: bodyStr, json: json)
        if r.ok() {
            trace("\(tag) ok HTTP \(r.status) len=\(bodyStr.count)")
        } else {
            let brief = String((r.msg().isEmpty ? bodyStr.replacingOccurrences(of: "\n", with: " ") : r.msg()).prefix(70))
            trace("\(tag) FAIL HTTP \(r.status) code=\(r.codeStr.isEmpty ? "-" : r.codeStr) \(brief)\(errText.isEmpty ? "" : " err=" + String(errText.prefix(30)))")
        }
        return r
    }

    private func postJson(_ path: String, _ body: [String: Any], _ tag: String, timeout: TimeInterval = 9.0) -> DkNetResp {
        return dkRequest(path: path, method: "POST", body: body, tag: tag, timeout: timeout)
    }

    /// 签名/鉴权错误判定：仅这类错误触发换 ECDSA mode 重试；参数错误(1051P004)不算签名错误
    static func isSignatureError(_ r: DkNetResp) -> Bool {
        if r.status == 401 || r.status == 403 { return true }
        let s = (r.codeStr + " " + r.msg() + " " + String(r.body.prefix(200))).lowercased()
        for k in ["signature", "sign error", "invalidsign", "签名", "验签", "00a06", "a06", "hmac"] {
            if s.contains(k) { return true }
        }
        return false
    }

    // MARK: JSON 深层提取辅助

    static func findStringDeep(_ root: Any?, keys: [String], maxDepth: Int = 8) -> String {
        guard maxDepth >= 0, let node = root else { return "" }
        if let dict = node as? [String: Any] {
            for k in keys {
                if let v = dict[k] {
                    let s = argStr(v)
                    if !s.isEmpty && s != "null" { return s }
                }
            }
            // 再遍历所有值深入查找
            for (_, v) in dict {
                if v is [String: Any] || v is [Any] {
                    let found = findStringDeep(v, keys: keys, maxDepth: maxDepth - 1)
                    if !found.isEmpty { return found }
                }
            }
        } else if let arr = node as? [Any] {
            for item in arr {
                let found = findStringDeep(item, keys: keys, maxDepth: maxDepth - 1)
                if !found.isEmpty { return found }
            }
        }
        return ""
    }

    static func pickStr(_ dict: [String: Any], _ keys: [String]) -> String {
        for k in keys {
            if let v = dict[k] {
                let s = argStr(v).trimmingCharacters(in: .whitespacesAndNewlines)
                if !s.isEmpty && s != "null" { return s }
            }
        }
        return ""
    }

    private func toPemIfNeeded(_ raw: String) -> String {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.contains("-----BEGIN") { return t }
        let cleaned = t.replacingOccurrences(of: "\n", with: "").replacingOccurrences(of: "\r", with: "")
        if let data = Data(base64Encoded: cleaned), data.count > 80 {
            let b64 = data.base64EncodedString()
            var lines: [String] = []
            var i = b64.startIndex
            while i < b64.endIndex {
                let n = b64.index(i, offsetBy: 64, limitedBy: b64.endIndex) ?? b64.endIndex
                lines.append(String(b64[i..<n]))
                i = n
            }
            return "-----BEGIN CERTIFICATE-----\n" + lines.joined(separator: "\n") + "\n-----END CERTIFICATE-----\n"
        }
        return t
    }

    private func ecdsaSign(_ message: String) -> String {
        guard !message.isEmpty else { return "" }
        return DkCertStore.shared.signB64(message)
    }

    private func cachedSignMode() -> Int {
        let m = ud().integer(forKey: "dk_sign_mode")
        return (m >= 0 && m < 4) ? m : 0
    }

    private func orderedModes() -> [Int] {
        let first = cachedSignMode()
        var out = [first]
        for m in 0..<4 where m != first { out.append(m) }
        return out
    }

    /// 与原版 `DkFlow.signVariants` 一致的消息格式（单测固定断言这四种）
    static func signVariantMessage(a: String, b: String, c: String, mode: Int) -> String {
        switch mode {
        case 0: return "[\(a), \(b), \(c)]"
        case 1: return "\(a),\(b),\(c)"
        case 2: return "\(a)\(b)\(c)"
        default: return "\(a)|\(b)|\(c)"
        }
    }

    // MARK: 递归提取钥匙列表行（原版 collectRowsRec）

    static func isKeyRowCandidate(_ d: [String: Any]) -> Bool {
        if !pickStr(d, ["dkId", "digitalKeyId", "digitalkeyId"]).isEmpty { return true }
        if !pickStr(d, ["digitalKey"]).isEmpty { return true }
        if !pickStr(d, ["temId"]).isEmpty && !pickStr(d, ["vin", "bindDevice", "deviceId", "mobileId", "phoneId"]).isEmpty { return true }
        let hasId = !pickStr(d, ["id"]).isEmpty
        let hasPhone = !pickStr(d, ["phoneId", "mobileId"]).isEmpty
        return hasId && hasPhone
    }

    static func collectKeyRows(from root: Any?, currentVin: String) -> [[String: Any]] {
        var out: [[String: Any]] = []
        func walk(_ node: Any?, _ depth: Int) {
            guard depth <= 7, let n = node else { return }
            if let d = n as? [String: Any] {
                if isKeyRowCandidate(d) {
                    let rv = pickStr(d, ["vin"]).uppercased()
                    if rv.isEmpty || currentVin.isEmpty || rv == currentVin.uppercased() {
                        out.append(d)
                    }
                }
                for (_, v) in d {
                    if v is [String: Any] || v is [Any] { walk(v, depth + 1) }
                }
            } else if let arr = n as? [Any] {
                for item in arr { walk(item, depth + 1) }
            }
        }
        walk(root, 0)
        // 去重 + 按物料完整度/钥匙 ID 优先级排序
        var seen = Set<String>()
        var unique: [[String: Any]] = []
        for r in out {
            let k = pickStr(r, ["dkId", "digitalKeyId", "digitalkeyId"]) + "|" + pickStr(r, ["temId"]) + "|" + pickStr(r, ["mobileId", "phoneId"])
            if seen.contains(k) { continue }
            seen.insert(k)
            unique.append(r)
        }
        func score(_ d: [String: Any]) -> Int {
            var s = 0
            if !pickStr(d, ["digitalKey", "digitalkey"]).isEmpty { s += 40 }
            if !pickStr(d, ["communicateKey", "communicationKey", "communicatekey"]).isEmpty { s += 30 }
            if !pickStr(d, ["identityKey", "identitykey"]).isEmpty { s += 20 }
            if !pickStr(d, ["dkId", "digitalKeyId", "digitalkeyId"]).isEmpty { s += 12 }
            let st = pickStr(d, ["dkStatus", "status"])
            if ["1", "2", "4"].contains(st) { s += 6 }
            return s
        }
        return unique.sorted { score($0) > score($1) }
    }

    // MARK: 本地物料摘要与 Bundle

    private func localMaterialSummary() -> [String: Any] {
        let m = readMergedMaterial()
        let dkId = Self.pickStr(m, ["dkId", "digitalKeyId", "digitalkeyId"])
        let hasDkKey = !Self.pickStr(m, ["digitalKey", "digitalkey"]).isEmpty
        return [
            "has": m.isEmpty ? 0 : 1,
            "cert": DkCertStore.shared.hasCert() ? 1 : 0,
            "key": hasDkKey ? 1 : 0,
            "dkId": dkId,
            "proto": Self.materialProtocol(m),
        ]
    }

    private func readMergedMaterial() -> [String: Any] {
        // 原版以 dk_keyinfo.json（protocol15:false）为主物料文件，dk_keyinfo15.json 仅作补充。
        // fix10：以主文件为底，仅把副文件中主文件缺失或为空的非空字段补齐，绝不覆盖主文件已有密钥字段。
        let main = DkCertStore.shared.readKeyInfoDict(protocol15: false)
        let sub = DkCertStore.shared.readKeyInfoDict(protocol15: true)
        if main.isEmpty { return sub }
        if sub.isEmpty { return main }
        var out = main
        for (k, v) in sub {
            let curEmpty: Bool = {
                if let s = out[k] as? String { return s.isEmpty }
                return out[k] == nil
            }()
            if curEmpty {
                if let vs = v as? String, vs.isEmpty { continue }
                out[k] = v
            }
        }
        return out
    }

    static func materialProtocol(_ m: [String: Any]) -> String {
        let p = (pickStr(m, ["protocol", "proto"]) as String).lowercased()
        if p.contains("20") || p == "dk20" { return "dk20" }
        return "dk15"
    }

    /// 判断物料是否满足原版 `materialOk`：
    /// digitalKey 必须非空；proto 为 dk15 时必须 identityKey 与 communicateKey 同时非空；dk20 以 digitalKey 非空为准。
    static func materialReady(_ m: [String: Any]) -> Bool {
        let digitalKey = pickStr(m, ["digitalKey", "digitalkey"])
        if digitalKey.isEmpty { return false }
        let comm = pickStr(m, ["communicateKey", "communicationKey", "communicatekey", "communicationkey"])
        let ident = pickStr(m, ["identityKey", "identitykey"])
        if materialProtocol(m) != "dk20" {
            return !comm.isEmpty && !ident.isEmpty
        }
        return true
    }

    /// 三要素完整度评分（仅用于防降级覆盖保护：分数高的完整物料绝不被残料覆盖）
    static func materialScore(_ m: [String: Any]) -> Int {
        var s = 0
        if !pickStr(m, ["digitalKey", "digitalkey"]).isEmpty { s += 40 }
        if !pickStr(m, ["communicateKey", "communicationKey", "communicatekey"]).isEmpty { s += 30 }
        if !pickStr(m, ["identityKey", "identitykey"]).isEmpty { s += 30 }
        return s
    }

    static func dkIdOf(_ m: [String: Any]) -> String {
        return pickStr(m, ["dkId", "digitalKeyId", "digitalkeyId"])
    }

    func bundle() -> [String: Any] {
        let m = readMergedMaterial()
        let dkId = Self.dkIdOf(m)
        let digitalKey = Self.pickStr(m, ["digitalKey", "digitalkey"])
        let commKey = Self.pickStr(m, ["communicateKey", "communicationKey", "communicatekey"])
        let identityKey = Self.pickStr(m, ["identityKey", "identitykey"])
        let mobileId = Self.pickStr(m, ["mobileId", "phoneId"])
        let proto = Self.materialProtocol(m)
        let ready = Self.materialReady(m)
        let pem = DkCertStore.shared.certPem()

        var out: [String: Any] = [
            "ok": ready,
            "ready": ready,
            "msg": ready ? "" : missingMaterialHint(digitalKey: digitalKey, commKey: commKey, identityKey: identityKey),
            "vin": Self.pickStr(m, ["vin"]).isEmpty ? curVin() : Self.pickStr(m, ["vin"]),
            "dkId": dkId,
            "mobileId": mobileId,
            "phoneId": mobileId,
            "userId": Self.pickStr(m, ["userId"]).isEmpty ? curUserId() : Self.pickStr(m, ["userId"]),
            "protocol": proto,
            "isDk15": proto != "dk20",
            "hasDigitalKey": !digitalKey.isEmpty,
            "hasCommKey": !commKey.isEmpty,
            "hasIdentityKey": !identityKey.isEmpty,
        ]
        if !pem.isEmpty { out["appCertPem"] = pem }
        let pk = DkCertStore.shared.privateKeyPem()
        if !pk.isEmpty { out["appPrivateKeyPem"] = pk }
        if !identityKey.isEmpty { out["identityKey"] = identityKey }
        if !commKey.isEmpty {
            out["communicateKey"] = commKey
            out["communicationKey"] = commKey
        }
        if !digitalKey.isEmpty {
            out["digitalKey"] = digitalKey
            out["digitalkey"] = digitalKey
            out["key"] = digitalKey
        }
        if let cmac = m["cmacKeyCert"] ?? m["cmacKey"], !(cmac is NSNull) {
            out["cmacKeyCert"] = cmac
        }
        if let coef = m["phoneCoef"] ?? m["coef"], !(coef is NSNull) {
            out["phoneCoef"] = coef
        }
        if let sv = m["savedAt"] { out["savedAt"] = sv }
        return out
    }

    private func missingMaterialHint(digitalKey: String, commKey: String, identityKey: String) -> String {
        if digitalKey.isEmpty {
            return "钥匙物料缺少 digitalKey，若官方 App 尚未开通车主手机钥匙请先在官方 App 激活后重试"
        }
        if commKey.isEmpty && identityKey.isEmpty {
            return "钥匙物料缺少 identityKey/communicateKey（对称密钥未下发），请先在吉利官方 App 激活手机钥匙后再同步"
        }
        return "钥匙物料不完整"
    }

    func stateJson() -> [String: Any] {
        stateLock.lock()
        let b = busy, p = phase, m = statusMsg, ok = lastOk
        stateLock.unlock()
        let bdl = bundle()
        let dkId = bdl["dkId"] as? String ?? ""
        let proto = bdl["protocol"] as? String ?? "dk15"
        let tokPresent = !ngToken().isEmpty
        let vinNow = curVin()
        var out: [String: Any] = [
            "ok": true,
            "busy": b,
            "phase": p,
            "msg": m,
            "lastOk": ok,
            "ready": (bdl["ready"] as? Bool) ?? false,
            "dkId": dkId,
            "protocol": proto,
            "isDk15": proto != "dk20",
            "hasToken": tokPresent,
            "vin": vinNow,
        ]
        if !dkId.isEmpty {
            out["key"] = ["dkId": dkId, "protocol": proto]
        }
        return out
    }

    private func setFlow(busy b: Bool? = nil, phase p: String? = nil, msg m: String? = nil, lastOk ok: Bool? = nil) {
        stateLock.lock()
        if let b = b { busy = b }
        if let p = p { phase = p }
        if let m = m { statusMsg = m }
        if let ok = ok { lastOk = ok }
        stateLock.unlock()
    }

    private func isFlowBusy() -> Bool {
        stateLock.lock(); defer { stateLock.unlock() }
        return busy
    }

    // MARK: 钥匙列表查询（原版 6 组 × mode 0..3 + v1.5 无签名兜底）

    struct KeyListOutcome {
        var ok: Bool = false          // 是否至少一个接口返回了 ok()（区分「查询失败」与「查询成功但为空」）
        var rows: [[String: Any]] = []
        var source: String = ""
        var lastCode: String = ""
        var lastMsg: String = ""
    }

    private func listKeysV2() -> ([[String: Any]], DkNetResp?) {
        let devId = deviceId()
        let vin = curVin()
        let uid = curUserId()
        let combos: [(Int, Int)] = [(4, 2), (0, 0), (1, 2), (0, 2), (2, 2), (3, 2)]
        let lastCombo = ud().integer(forKey: "dk_last_combo_idx")
        var order = Array(0..<combos.count)
        if lastCombo >= 0 && lastCombo < combos.count {
            order.remove(at: lastCombo)
            order.insert(lastCombo, at: 0)
        }

        var emptyOkCount = 0
        var lastFail: DkNetResp? = nil
        let modes = orderedModes()

        for ci in order {
            let (dkType, type) = combos[ci]
            var brokeByParam = false
            for (mi, m) in modes.enumerated() {
                if brokeByParam { break }
                var body: [String: Any] = ["deviceId": devId, "vin": vin, "userId": uid]
                if dkType > 0 { body["dkType"] = dkType }
                if type > 0 { body["type"] = type }
                let sig = ecdsaSign(Self.signVariantMessage(a: devId, b: uid, c: vin, mode: m))
                if !sig.isEmpty { body["signature"] = sig }
                let r = postJson(Self.pathKeyListV2, body, "list[c\(ci).m\(m)]", timeout: 7.0)
                if r.ok() {
                    ud().set(m, forKey: "dk_sign_mode")
                    ud().set(ci, forKey: "dk_last_combo_idx")
                    let payload: Any = r.json?["data"] ?? (r.json as Any? ?? [:])
                    let rows = Self.collectKeyRows(from: payload, currentVin: vin)
                    if !rows.isEmpty {
                        trace("list v2 hit combo=\(ci) mode=\(m) rows=\(rows.count)")
                        return (rows, r)
                    }
                    // 原版 cond_3：ok() 但 firstRow==null 视为该组合有效但空，跳出当前内层 mode 进入下一组
                    emptyOkCount += 1
                    if emptyOkCount >= 2 {
                        trace("list v2 two empty ok combos, fallback v1.5")
                        return ([], r)
                    }
                    brokeByParam = true
                } else if Self.isSignatureError(r) {
                    if mi == modes.count - 1 { brokeByParam = true }
                    continue
                } else {
                    // 非签名错误（如 1051P004 参数错误）：换下一组 body
                    lastFail = r
                    brokeByParam = true
                }
            }
        }
        return ([], lastFail)
    }

    private func listKeysV15(deviceIdCand: String? = nil) -> ([[String: Any]], DkNetResp) {
        let devId = deviceIdCand ?? deviceId()
        var body: [String: Any] = ["vin": curVin()]
        if !devId.isEmpty { body["deviceId"] = devId }
        let r = postJson(Self.pathKeyListV15, body, "list[v15]", timeout: 7.0)
        let payload15: Any = r.json?["data"] ?? (r.json as Any? ?? [:])
        let rows = r.ok() ? Self.collectKeyRows(from: payload15, currentVin: curVin()) : []
        return (rows, r)
    }

    /// 完整云端钥匙查询（v2 优先 + v1.5 补充密钥物料），不依赖 UI 状态
    private func performFetchKeyList() -> KeyListOutcome {
        var outcome = KeyListOutcome()
        // fix10 提速：若近期已验证 v2 列表签名不可用而 v1.5 能稳定返回钥匙（星瑞 DK1.5 常见），
        // 冷却期内先直查 v1.5 列表，避免每次下载前傻跑 6 组 × 4 模式签名试错空转十几秒。
        let v2SkipUntil = ud().double(forKey: "dk_v2list_fail_until")
        if v2SkipUntil > Date().timeIntervalSince1970 {
            let (rows15Fast, r15Fast) = listKeysV15()
            if r15Fast.ok() {
                outcome.ok = true
                if !rows15Fast.isEmpty {
                    outcome.rows = rows15Fast
                    outcome.source = "v1.5"
                    trace("keylist fast-path: v1.5 rows=\(rows15Fast.count) (skip v2 cooling)")
                    return outcome
                }
            }
            _ = rows15Fast
        }
        let (rowsV2, rV2) = listKeysV2()
        if let rv = rV2, rv.ok() { outcome.ok = true }
        if !rowsV2.isEmpty {
            outcome.rows = rowsV2
            outcome.source = "v2"
        } else if let rv = rV2, !rv.ok() {
            outcome.lastCode = rv.codeStr
            outcome.lastMsg = rv.msg().isEmpty ? "HTTP \(rv.status)" : rv.msg()
        }

        // 判断 v2 行里是否已带 DK1.5 对称密钥；若无则查 v1.5（星瑞 DK1.5 的密钥字段在 v1.5 行内下发）
        let v2HasCrypto = rowsV2.contains { Self.materialReady($0) }
        if rowsV2.isEmpty || !v2HasCrypto {
            let (rows15, r15) = listKeysV15()
            if r15.ok() {
                outcome.ok = true
                if !rows15.isEmpty {
                    if outcome.rows.isEmpty {
                        outcome.rows = rows15
                        outcome.source = "v1.5"
                    } else {
                        // 合并：优先保留含密钥字段的 v1.5 行，同时保留 v2 有 dkId 的行
                        var merged: [[String: Any]] = []
                        for r in rows15 + outcome.rows {
                            let dkId = Self.dkIdOf(r)
                            if !dkId.isEmpty && merged.contains(where: { Self.dkIdOf($0) == dkId }) { continue }
                            merged.append(r)
                        }
                        // 若 v1.5 首行含 digitalKey 而 v2 首行不含，将 v1.5 首行排前
                        outcome.rows = merged
                    }
                }
            } else if !outcome.ok {
                outcome.lastCode = r15.codeStr
                outcome.lastMsg = r15.msg().isEmpty ? "HTTP \(r15.status)" : r15.msg()
            }
        }
        // 记录本次列表可用来源：v2 无结果但 v1.5 成功有行 -> 记录 30 分钟冷却；v2 恢复正常则清零
        if rowsV2.isEmpty {
            let v15OkNonEmpty = outcome.rows.contains { Self.pickStr($0, ["deviceId", "bindDeviceId"]).count > 0 || !Self.dkIdOf($0).isEmpty }
            if outcome.source == "v1.5" && v15OkNonEmpty {
                ud().set(Date().timeIntervalSince1970 + 1800.0, forKey: "dk_v2list_fail_until")
            }
        } else {
            ud().removeObject(forKey: "dk_v2list_fail_until")
        }
        return outcome
    }

    private func buildKeyListResult(from o: KeyListOutcome) -> [String: Any] {
        let first = o.rows.first
        let dkId = first.map { Self.dkIdOf($0) } ?? ""
        let temId = first.map { Self.pickStr($0, ["temId", "tBoxId"]) } ?? ""
        let dkStatus = first.map { Self.pickStr($0, ["dkStatus", "status"]) } ?? ""
        let bindDev = first.map { Self.pickStr($0, ["bindDevice", "deviceId", "mobileId", "phoneId"]) } ?? ""
        var dict: [String: Any] = [
            "ok": true,
            "queryOk": o.ok,
            "count": first != nil ? 1 : 0,
            "dkId": dkId,
            "temId": temId,
            "dkStatus": dkStatus,
            "bindDevice": bindDev,
            "proto": o.source.isEmpty ? "dk15" : o.source,
            "ready": true,
            "local": localMaterialSummary(),
            "msg": first != nil ? "云端已找到钥匙记录" : (o.ok ? "云端暂无该设备的钥匙记录" : "钥匙列表查询失败：\(o.lastMsg)"),
        ]
        if let f = first {
            dict["row"] = [
                "dkId": Self.dkIdOf(f),
                "temId": Self.pickStr(f, ["temId", "tBoxId"]),
                "dkStatus": Self.pickStr(f, ["dkStatus", "status"]),
                "dkType": Self.pickStr(f, ["dkType"]),
            ]
        }
        return dict
    }

    private func scopeKey() -> String {
        return "\(curVin())|\(deviceId())|\(ngToken().prefix(12))"
    }

    private func cachedKeyListFresh(maxAge: TimeInterval) -> [String: Any]? {
        stateLock.lock()
        defer { stateLock.unlock() }
        guard let c = cachedKeyListResult else { return nil }
        let qOk = (c["queryOk"] as? Bool) ?? false
        let cnt = (c["count"] as? Int) ?? 0
        // 后台刷新进行中且旧缓存为空列表时，不返回陈旧的 count=0，避免激活完成后被旧缓存覆盖回「未绑定」
        if keylistInFlight && cnt == 0 { return nil }
        // 空列表缓存最多保留 2 秒，非空列表保留 maxAge
        let limit = cnt == 0 ? min(maxAge, 2.0) : maxAge
        if qOk, cachedKeyListScope == scopeKey(),
           Date().timeIntervalSince1970 - cachedKeyListAt < limit {
            return c
        }
        return nil
    }

    private func oKeyListOk(_ c: [String: Any]) -> Bool {
        return (c["queryOk"] as? Bool) ?? false
    }

    private func startBackgroundKeyListRefreshIfNeeded() {
        stateLock.lock()
        if keylistInFlight { stateLock.unlock(); return }
        keylistInFlight = true
        stateLock.unlock()

        keylistQueue.async { [weak self] in
            guard let self = self else { return }
            let o = self.performFetchKeyList()
            let res = self.buildKeyListResult(from: o)
            self.stateLock.lock()
            self.cachedKeyListResult = res
            self.cachedKeyListAt = Date().timeIntervalSince1970
            self.cachedKeyListScope = self.scopeKey()
            self.keylistInFlight = false
            self.stateLock.unlock()
            self.trace("keylist refresh done count=\(res["count"] ?? 0) queryOk=\(o.ok)")
        }
    }

    private func handleKeyListBridge() -> [String: Any] {
        // fix10 重要修复：绝不在主线程 sleep 6.5 秒卡死 WebView！
        // 1) 下载/激活任务进行中：不另起云端 key-list 并发请求，直接返回已有缓存快照或 flowBusy 标记
        if isFlowBusy() {
            stateLock.lock()
            let snap = cachedKeyListResult
            stateLock.unlock()
            if var s = snap {
                s["local"] = localMaterialSummary()
                s["flowBusy"] = true
                return s
            }
            return [
                "ok": true, "async": true, "flowBusy": true, "ready": false,
                "count": 0, "local": localMaterialSummary(),
                "msg": "钥匙同步任务进行中，请稍候",
            ]
        }
        // 2) 非任务期：10 秒新鲜缓存立即返回
        if let c = cachedKeyListFresh(maxAge: 10.0) { return c }
        startBackgroundKeyListRefreshIfNeeded()
        // 3) 最多仅等待 0.8 秒快速出结果，未完成立即 async:true 交给前端 700ms 异步轮询
        let deadline = Date().addingTimeInterval(0.8)
        while Date() < deadline {
            if let c = cachedKeyListFresh(maxAge: 10.0) { return c }
            Thread.sleep(forTimeInterval: 0.08)
        }
        return [
            "ok": true,
            "async": true,
            "ready": false,
            "local": localMaterialSummary(),
            "msg": "正在查询云端钥匙列表",
        ]
    }

    // MARK: 证书申请 ensureCert（原版 body：`deviceId` + PEM `csr`）

    private func ensureCert() -> (Bool, String) {
        let store = DkCertStore.shared
        let devId = deviceId()
        if store.hasCert() && store.certOwner() == devId {
            trace("cert: reuse local cert")
            return (true, "")
        }
        trace("cert: generating CSR for owner=\(String(devId.prefix(6)))…")
        store.deleteCertOnly()
        let csr = store.csrPem(deviceId: devId)
        guard !csr.isEmpty else { return (false, "CSR 生成失败") }

        for attempt in 1...2 {
            let r = postJson(Self.pathCreateCert, ["deviceId": devId, "csr": csr], "cert[\(attempt)]", timeout: 10.0)
            if r.ok() {
                var pem = Self.findStringDeep(r.json, keys: ["certPem", "certificate", "cert", "appCert", "certContent"])
                if pem.isEmpty, let dataObj = r.json?["data"] as? String, dataObj.count > 80 {
                    pem = dataObj
                }
                pem = toPemIfNeeded(pem)
                if pem.contains("BEGIN") || pem.count > 80 {
                    store.saveCertPem(pem, deviceId: devId)
                    trace("cert: saved PEM len=\(pem.count)")
                    return (true, "")
                }
                trace("cert: ok() but certPem missing in body")
            }
            if attempt == 1 { Thread.sleep(forTimeInterval: 0.8) }
        }
        return (false, "设备证书申请失败（详见诊断日志 trace）")
    }

    private func certLastErrorText() -> String {
        let lines = DkCertStore.shared.traceLines().suffix(8)
        for l in lines.reversed() where l.contains("cert[") {
            if let r = l.range(of: "FAIL ") {
                return String(l[r.upperBound...])
            }
        }
        return "网络异常或未返回证书"
    }

    // MARK: 创建车主钥匙（原版 body：deviceId / proprietary:"" / temId / source:"1" + signature(a=deviceId,b=userId,c=vin,mode=0)）

    private func createOwnerKey(temId: String) -> (ok: Bool, msg: String, code: String) {
        let devId = deviceId()
        let uid = curUserId()
        let vin = curVin()
        for m in orderedModes() {
            var body: [String: Any] = [
                "deviceId": devId,
                "proprietary": "",
                "temId": temId,
                "source": "1",
            ]
            let sig = ecdsaSign(Self.signVariantMessage(a: devId, b: uid, c: vin, mode: m))
            if !sig.isEmpty { body["signature"] = sig }
            let r = postJson(Self.pathCreateOwner, body, "create[m\(m)]", timeout: 10.0)
            let mText = r.msg().isEmpty ? "HTTP \(r.status)" : r.msg()
            if r.ok() || Self.alreadyAccepted(body: r.body, msg: r.msg()) || Self.existsLike(body: r.body, msg: r.msg()) {
                ud().set(m, forKey: "dk_sign_mode")
                return (true, mText, r.codeStr)
            }
            if Self.isSignatureError(r) && m != orderedModes().last! {
                continue
            }
            return (false, mText, r.codeStr)
        }
        return (false, "签名重试均失败", "")
    }

    // MARK: 车辆 TBox temId 获取

    private func fetchTemId() -> String {
        let cached = ud().string(forKey: "dk_temId") ?? ""
        let cached2 = ud().string(forKey: "temId") ?? ""
        if !cached.isEmpty { return cached }
        if !cached2.isEmpty { return cached2 }
        let r = dkRequest(path: Self.pathVehicleDetail, method: "GET", body: nil, tag: "vehicleDetail", timeout: 8.0)
        if r.ok(), let j = r.json {
            let tid = Self.findStringDeep(j, keys: ["tBoxId", "temId", "tboxId", "tboxID"])
            if !tid.isEmpty {
                ud().set(tid, forKey: "dk_temId")
                return tid
            }
        }
        return cached
    }

    // MARK: 物料规范化与安全落盘（fix10 严格对齐原版 fetchDk15 / pullInfo / materialOk）

    /// 从响应或行里提取三要素（兼容 `data` 嵌套与顶层）
    private func extractKeyTriple(_ root: Any) -> (dk: String, ident: String, comm: String, dataDict: [String: Any]) {
        var dict: [String: Any] = [:]
        if let d = root as? [String: Any] {
            if let data = d["data"] as? [String: Any] { dict = data }
            else { dict = d }
        }
        func deepPick(_ keys: [String: Any]?, _ names: [String]) -> String {
            if let dd = keys {
                for n in names {
                    let v = Self.pickStr(dd, [n])
                    if !v.isEmpty { return v }
                }
            }
            return ""
        }
        var dk = deepPick(dict, ["digitalKey", "digitalkey"])
        var ident = deepPick(dict, ["identityKey", "identitykey"])
        var comm = deepPick(dict, ["communicateKey", "communicationKey", "communicatekey", "communicationkey"])
        if (dk.isEmpty || ident.isEmpty || comm.isEmpty), let top = root as? [String: Any], top["data"] is [String: Any] {
            if dk.isEmpty { dk = Self.pickStr(top, ["digitalKey", "digitalkey"]) }
            if ident.isEmpty { ident = Self.pickStr(top, ["identityKey", "identitykey"]) }
            if comm.isEmpty { comm = Self.pickStr(top, ["communicateKey", "communicationKey", "communicatekey", "communicationkey"]) }
        }
        return (dk, ident, comm, dict)
    }

    /// 安全落盘到 dk_keyinfo.json（主）与 dk_keyinfo15.json（副）：
    /// - 先与本地已有物料按字段合并（已有非空密钥绝不被空值/残料冲掉）；
    /// - DK1.5 三要素齐全才作为主成功物料覆盖主文件；DK2.0 物料按 allowPartial 允许写入。
    @discardableResult
    private func persistMaterial(dataObj: [String: Any], fallbackRow: [String: Any]?, dkIdHint: String, temIdHint: String, vinHint: String, devHint: String, proto: String, source: String, rawJson: String) -> [String: Any] {
        var out = dataObj
        if let row = fallbackRow {
            for (k, v) in row {
                let curEmpty: Bool = {
                    if let s = out[k] as? String { return s.isEmpty }
                    return out[k] == nil
                }()
                if curEmpty { out[k] = v }
            }
        }
        let old = DkCertStore.shared.readKeyInfoDict(protocol15: false)
        for (k, v) in old {
            if let vs = v as? String {
                if vs.isEmpty { continue }
                let curEmpty: Bool = {
                    if let cs = out[k] as? String { return cs.isEmpty }
                    return out[k] == nil
                }()
                if curEmpty { out[k] = v }
            }
        }

        let triple = extractKeyTriple(out)
        if !triple.dk.isEmpty { out["digitalKey"] = triple.dk; out["digitalkey"] = triple.dk }
        if !triple.ident.isEmpty { out["identityKey"] = triple.ident }
        if !triple.comm.isEmpty { out["communicateKey"] = triple.comm; out["communicationKey"] = triple.comm }
        if Self.pickStr(out, ["dkId", "digitalKeyId", "digitalkeyId"]).isEmpty && !dkIdHint.isEmpty {
            out["dkId"] = dkIdHint
        }
        if Self.pickStr(out, ["temId"]).isEmpty && !temIdHint.isEmpty {
            out["temId"] = temIdHint
        }
        if Self.pickStr(out, ["vin"]).isEmpty && !vinHint.isEmpty {
            out["vin"] = vinHint
        }
        if Self.pickStr(out, ["deviceId"]).isEmpty && !devHint.isEmpty {
            out["deviceId"] = devHint
        }
        let mid = Self.pickStr(out, ["mobileId", "phoneId"])
        if !mid.isEmpty {
            out["mobileId"] = mid
            out["phoneId"] = mid
        }
        out["protocol"] = proto
        out["source"] = source

        // fix10 防降级保护闸：非三要素齐全的新物料绝不覆盖本地已就绪（materialOk）的完整主物料
        if proto == "dk15" {
            let tNew = extractKeyTriple(out)
            if tNew.ident.isEmpty || tNew.comm.isEmpty || tNew.dk.isEmpty {
                if Self.materialReady(old) {
                    trace("skip persist: partial material rejected (keep existing ready material)")
                    return old
                }
            }
        }

        if JSONSerialization.isValidJSONObject(out),
           let rawData = try? JSONSerialization.data(withJSONObject: out) {
            let compact = String(data: rawData, encoding: .utf8) ?? "{}"
            // 主文件 dk_keyinfo.json（原版所有 materialOk/bundle/read 的主入口）
            DkCertStore.shared.saveKeyInfoJson(out, protocol15: false, rawJson: rawJson.isEmpty ? compact : rawJson)
            // 同步一份到 dk_keyinfo15.json 供历史副文件读取路径使用
            DkCertStore.shared.saveKeyInfoJson(out, protocol15: true, rawJson: "")
        }
        if !Self.dkIdOf(out).isEmpty { ud().set(Self.dkIdOf(out), forKey: "dk_lastDkId") }
        stateLock.lock()
        cachedKeyListResult = nil
        stateLock.unlock()
        trace("material saved proto=\(proto) src=\(source) dk.len=\(triple.dk.count) ident.len=\(triple.ident.count) comm.len=\(triple.comm.count)")
        return out
    }

    private func materialOkLocal() -> Bool {
        let m = DkCertStore.shared.readKeyInfoDict(protocol15: false)
        return Self.materialReady(m)
    }

    private func hasDk20CertFields(_ m: [String: Any]) -> Bool {
        return !Self.pickStr(m, ["cmacKeyCert", "vehicleCert", "blePublicKey", "keyCert", "vehicleCertificate"]).isEmpty
    }

    /// 原版 bindDev：读主物料文件里的 bindDeviceId / bindDevice / deviceId
    private func bindDevExact() -> String {
        let m = DkCertStore.shared.readKeyInfoDict(protocol15: false)
        return Self.pickStr(m, ["bindDeviceId", "bindDevice", "deviceId"])
    }

    private func orderedDevSet(_ list: [String], allowEmptyLast: Bool = false) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for item in list {
            let s = item.trimmingCharacters(in: .whitespacesAndNewlines)
            if s.isEmpty {
                if allowEmptyLast && !seen.contains("") {
                    seen.insert("")
                    out.append("")
                }
                continue
            }
            if !seen.contains(s) {
                seen.insert(s)
                out.append(s)
            }
        }
        return out
    }

    // MARK: fetchDk15（1:1 复刻原版 DkFlow.fetchDk15，smali 4970~6081）

    private func fetchDk15Exact(hintDev: String) -> Bool {
        setFlow(phase: "DK1.5 物料", msg: "正在通过 DK1.5 通道拉取钥匙密钥", lastOk: false)
        let vin = curVin()
        // 原版 dc 顺序：本机 deviceId -> 传入 hintDev（非空）-> "" 空串
        let dcs = orderedDevSet([deviceId(), hintDev, ""], allowEmptyLast: true)
        var rowsV15: [[String: Any]] = []
        for dc in dcs {
            var body: [String: Any] = ["vin": vin]
            if !dc.isEmpty { body["deviceId"] = dc }
            let r = postJson(Self.pathKeyListV15, body, "k15List(\(String(dc.prefix(8))))", timeout: 7.0)
            if r.ok(), let j = r.json {
                let got = Self.collectKeyRows(from: j["data"] ?? j, currentVin: vin)
                if !got.isEmpty {
                    rowsV15 = got
                    trace("k15 list(dev=\(String(dc.prefix(8)))) rows=\(got.count) -> use first non-empty")
                    break
                }
            }
            trace("k15 list(dev=\(String(dc.prefix(8)))) HTTP \(r.status) code=\(r.codeStr) \(r.msg())")
        }
        if rowsV15.isEmpty {
            trace("k15: v1.5 列表为空")
            return false
        }

        for row in rowsV15 {
            // 0) 若行里本身直接携带三要素明文，立即落盘返回（原版 ensureLocalKey 等价加速）
            let rowTriple = extractKeyTriple(row)
            if !rowTriple.dk.isEmpty && !rowTriple.ident.isEmpty && !rowTriple.comm.isEmpty {
                persistMaterial(dataObj: rowTriple.dataDict, fallbackRow: row, dkIdHint: Self.dkIdOf(row), temIdHint: Self.pickStr(row, ["temId"]), vinHint: vin, devHint: deviceId(), proto: "dk15", source: "v1.5-list-row", rawJson: "")
                if materialOkLocal() { return true }
            }

            // 原版 rowDkId 顺序：id, digitalKeyId, digitalkeyId, dkId, phoneId
            let rowDkId = Self.pickStr(row, ["id", "digitalKeyId", "digitalkeyId", "dkId", "phoneId"])
            guard !rowDkId.isEmpty else { continue }
            let rowDev = Self.pickStr(row, ["deviceId", "bindDeviceId", "phoneId", "mobileId"])
            let tem = Self.pickStr(row, ["temId"])
            var rowVin = Self.pickStr(row, ["vin"])
            if rowVin.isEmpty { rowVin = vin }

            // 原版 key-info 设备号顺序：行内 rowDev -> 参数 hintDev -> 本机 deviceId（去重非空）
            let devCands = orderedDevSet([rowDev, hintDev, deviceId()])
            let keyNames = ["digitalKeyId", "dkId"]
            for (knIdx, keyName) in keyNames.enumerated() {
                for (vIdx, dc) in devCands.enumerated() {
                    for variant in 0..<2 {
                        // 原版 variant==0 且 temId 为空时跳过；variant==0 带 temId，variant==1 不带 temId
                        if variant == 0 && tem.isEmpty { continue }
                        var body: [String: Any] = [keyName: rowDkId]
                        if !dc.isEmpty { body["deviceId"] = dc }
                        if !rowVin.isEmpty { body["vin"] = rowVin }
                        if variant == 0 && !tem.isEmpty { body["temId"] = tem }

                        let tag = "k15[\(knIdx)][\(vIdx)][\(variant)]"
                        let r = postJson(Self.pathKeyInfoV15, body, tag, timeout: 6.5)
                        guard r.ok(), let j = r.json else {
                            trace("\(tag) HTTP \(r.status) code=\(r.codeStr) \(r.msg())")
                            continue
                        }
                        let dataObj = (j["data"] as? [String: Any]) ?? [:]
                        if dataObj.isEmpty {
                            trace("\(tag) data not object HTTP \(r.status) code=\(r.codeStr)")
                            continue
                        }
                        let t = extractKeyTriple(j)
                        if !t.dk.isEmpty && !t.ident.isEmpty && !t.comm.isEmpty {
                            _ = persistMaterial(dataObj: dataObj, fallbackRow: row, dkIdHint: rowDkId, temIdHint: tem, vinHint: rowVin, devHint: dc, proto: "dk15", source: "v1.5-key-info", rawJson: r.body)
                            trace("k15 saved dkId.len=\(rowDkId.count) identity=1 comm=1")
                            return true
                        }
                        trace("\(tag) 返回缺少密钥 dk=\(t.dk.isEmpty ? 0 : 1) iden=\(t.ident.isEmpty ? 0 : 1) comm=\(t.comm.isEmpty ? 0 : 1)，继续尝试")
                    }
                }
            }
        }
        return false
    }

    // MARK: pullInfo（1:1 复刻原版 DkFlow.pullInfo，smali 9519~10530）

    private func pullInfoExact(dkId: String, hintDev: String) -> Bool {
        setFlow(phase: "拉取物料", msg: "正在拉取云端钥匙密钥物料", lastOk: false)
        guard !dkId.isEmpty else { return false }
        let vin = curVin()
        let devSet = orderedDevSet([hintDev, bindDevExact(), deviceId()])
        let urls = [Self.pathKeyInfoV15, Self.pathKeyInfoV2] // idx 0: v1.5，idx 1: v1.0
        // 原版 5 组字段组合
        let combos: [[String]] = [
            ["digitalKeyId", "deviceId"],
            ["dkId", "deviceId"],
            ["dkId", "deviceId", "dkCategory"],
            ["dkId"],
            ["dkId", "deviceId", "vin"],
        ]
        var fallbackOut: [String: Any]? = nil
        var fallbackHint: (dc: String, urlIdx: Int) = ("", 0)

        for (urlIdx, url) in urls.enumerated() {
            for dc in devSet {
                for (cIdx, fields) in combos.enumerated() {
                    var body: [String: Any] = [:]
                    for f in fields {
                        switch f {
                        case "digitalKeyId", "dkId": body[f] = dkId
                        case "deviceId": body[f] = dc
                        case "vin": body[f] = vin
                        case "dkCategory":
                            body["dkCategory"] = "dk"
                            body["dkAm"] = ""
                            body["vehicleCoefClassification"] = ""
                        default: break
                        }
                    }
                    let tag = "info[\(urlIdx)][\(cIdx)]"
                    let r = postJson(url, body, tag, timeout: 6.5)
                    guard r.ok(), let j = r.json else {
                        trace("\(tag) HTTP \(r.status) code=\(r.codeStr) \(r.msg())")
                        continue
                    }
                    guard let data = j["data"] as? [String: Any] else {
                        trace("\(tag) data not JSONObject")
                        continue
                    }
                    if let rd = try? JSONSerialization.data(withJSONObject: data),
                       let rs = String(data: rd, encoding: .utf8) {
                        DkCertStore.shared.writeJsonObject("dk_keyinfo.raw.json", ["raw": rs])
                    }

                    var out = data
                    if Self.pickStr(out, ["dkId"]).isEmpty { out["dkId"] = dkId }
                    if Self.pickStr(out, ["vin"]).isEmpty && !vin.isEmpty { out["vin"] = vin }
                    if Self.pickStr(out, ["deviceId"]).isEmpty { out["deviceId"] = dc }

                    let t = extractKeyTriple(data)
                    // ① DK1.5 三要素齐全（digitalKey + identityKey + communicateKey）立即落盘成功返回
                    if !t.ident.isEmpty && !t.comm.isEmpty && !t.dk.isEmpty {
                        let src = (urlIdx == 0) ? "v1.5-key-info" : "v1.0-key-info-dk15"
                        out["protocol"] = "dk15"
                        out["source"] = src
                        _ = persistMaterial(dataObj: out, fallbackRow: nil, dkIdHint: dkId, temIdHint: Self.pickStr(out, ["temId"]), vinHint: vin, devHint: dc, proto: "dk15", source: src, rawJson: r.body)
                        trace("info saved DK1.5 keys=\(out.count)")
                        return true
                    }

                    // ② 原版 urlIdx == 1（v1.0 key-info）时尝试 DK2.0 物料分支
                    if urlIdx == 1 && !t.dk.isEmpty {
                        out["protocol"] = "dk20"
                        out["source"] = "v2.0-key-info"
                        if hasDk20CertFields(out) {
                            _ = persistMaterial(dataObj: out, fallbackRow: nil, dkIdHint: dkId, temIdHint: Self.pickStr(out, ["temId"]), vinHint: vin, devHint: dc, proto: "dk20", source: "v2.0-key-info", rawJson: r.body)
                            trace("info saved DK2.0(cert) keys=\(out.count)")
                            return true
                        }
                        if fallbackOut == nil {
                            fallbackOut = out
                            fallbackHint = (dc, urlIdx)
                        }
                    }
                    trace("\(tag) keys=\(data.count) dk=\(t.dk.isEmpty ? 0 : 1) iden=\(t.ident.isEmpty ? 0 : 1) comm=\(t.comm.isEmpty ? 0 : 1) -> continue")
                }
            }
        }

        // 原版尾部兜底：若曾拿到过 DK2.0 候选 data 且本机有证书，写为兜底物料
        if let fb = fallbackOut, DkCertStore.shared.hasCert() {
            _ = persistMaterial(dataObj: fb, fallbackRow: nil, dkIdHint: dkId, temIdHint: Self.pickStr(fb, ["temId"]), vinHint: vin, devHint: fallbackHint.dc, proto: "dk20", source: "v2.0-key-info", rawJson: "")
            trace("info saved DK2.0(fallback) keys=\(fb.count)")
            return true
        }
        trace("拉取物料失败")
        return false
    }

    // 兼容旧接口包装（runActivateMain 等处继续可用，内部全部走新版精确链路）
    /// 兼容激活流程的列表行物料兜底：提取行内可用密钥并交由 persistMaterial 合并落盘（带防降级保护）
    @discardableResult
    private func saveMaterialIfPresent(from rawRoot: Any, fallbackRow: [String: Any]?, dkIdHint: String, temIdHint: String, protoHint: String, source: String) -> Bool {
        let digitalKey = Self.findStringDeep(rawRoot, keys: ["digitalKey", "digitalkey"])
        guard !digitalKey.isEmpty else { return false }
        let ident = Self.findStringDeep(rawRoot, keys: ["identityKey", "identitykey"])
        var comm = Self.findStringDeep(rawRoot, keys: ["communicateKey", "communicationKey", "communicatekey", "communicationkey"])
        if comm.isEmpty, let row = fallbackRow {
            comm = Self.pickStr(row, ["communicateKey", "communicationKey", "communicatekey", "communicationkey"])
        }
        let proto = protoHint.isEmpty ? "dk15" : protoHint
        var out: [String: Any] = (rawRoot as? [String: Any]) ?? [:]
        if let row = fallbackRow { for (k, v) in row where out[k] == nil { out[k] = v } }
        if let d = out["data"] as? [String: Any] { for (k, v) in d { out[k] = v } }
        out["digitalKey"] = digitalKey
        if !ident.isEmpty { out["identityKey"] = ident }
        if !comm.isEmpty { out["communicateKey"] = comm }
        out["protocol"] = proto
        let merged = persistMaterial(dataObj: out, fallbackRow: fallbackRow, dkIdHint: dkIdHint, temIdHint: temIdHint, vinHint: curVin(), devHint: bindDevExact(), proto: proto, source: source, rawJson: "")
        return !Self.pickStr(merged, ["digitalKey"]).isEmpty
    }

    private func pullKeyInfo(dkId: String, temId: String, row: [String: Any]?) -> Bool {
        let hint = row.map { Self.pickStr($0, ["deviceId", "bindDeviceId", "phoneId", "mobileId"]) } ?? ""
        let ok = pullInfoExact(dkId: dkId.isEmpty ? (row.map { Self.dkIdOf($0) } ?? "") : dkId, hintDev: hint)
        return ok && materialOkLocal()
    }

    private func fetchDk15FromV15List(preferredRow: [String: Any]?, dkIdHint: String, temIdHint: String) -> Bool {
        let hint = preferredRow.map { Self.pickStr($0, ["deviceId", "bindDeviceId", "phoneId", "mobileId"]) } ?? ""
        _ = dkIdHint
        _ = temIdHint
        let ok = fetchDk15Exact(hintDev: hint)
        return ok && materialOkLocal()
    }

    // MARK: repush / loop / auth / active（严格按原版 activate 的 body 与签名消息）

    /// 原版 signDkExact：签名原文固定为 `[deviceId, userId, vin]`（带英文方括号与逗号空格），
    /// 要求 deviceId、userId、vin 三者均非空，否则返回空串并记录原因。
    private func signDkExact(dev: String, uid: String, vin: String) -> String {
        if dev.isEmpty || uid.isEmpty || vin.isEmpty {
            trace("signDk: missing dev/uid/vin (dev=\(dev.isEmpty ? 0 : 1) uid=\(uid.isEmpty ? 0 : 1) vin=\(vin.isEmpty ? 0 : 1))")
            return ""
        }
        let plain = "[\(dev), \(uid), \(vin)]"
        return DkCertStore.shared.signB64(plain)
    }

    /// 原版 signedDkExact（smali 12578~12840）：
    /// body = {deviceId, dkId, vin?(非空), temId?(非空), signature}
    /// 成功判定 = r.ok() 或 alreadyAccepted；若返回码 1051P004 且带 vin，自动重试不含 vin/temId 的极简 body。
    private func signedDkExactPost(path: String, dkId: String, dev: String, vin: String, temId: String, tag: String) -> DkNetResp {
        let uid = curUserId()
        let sig = signDkExact(dev: dev, uid: uid, vin: vin)
        guard !sig.isEmpty else {
            let reason = (uid.isEmpty ? "缺少车主 userId（请退出重新登录吉利账号）" : "本机数字钥匙签名私钥不可用，请重新同步证书")
            trace("\(tag): signature empty (\(reason))")
            return DkNetResp(status: -1, body: "{\"code\":\"SIGN_EMPTY\",\"msg\":\"\(reason)\"}", json: ["code": "SIGN_EMPTY", "msg": reason])
        }
        var body: [String: Any] = ["deviceId": dev, "dkId": dkId, "signature": sig]
        if !vin.isEmpty { body["vin"] = vin }
        if !temId.isEmpty { body["temId"] = temId }
        let r = postJson(path, body, "\(tag)-exact", timeout: 9.0)
        if r.ok() || Self.alreadyAccepted(body: r.body, msg: r.msg()) { return r }

        if r.codeStr.uppercased() == "1051P004" && body["vin"] != nil {
            let minBody: [String: Any] = ["deviceId": dev, "dkId": dkId, "signature": sig]
            let r2 = postJson(path, minBody, "\(tag)-min", timeout: 9.0)
            if r2.ok() || Self.alreadyAccepted(body: r2.body, msg: r2.msg()) { return r2 }
            return r2
        }
        return r
    }

    /// 供 repush / auth 统一入口调用（对齐原版 signedDkExact）
    private func signedDkPost(path: String, dkId: String, vin: String, temId: String, tag: String, dev: String? = nil) -> DkNetResp {
        return signedDkExactPost(path: path, dkId: dkId, dev: dev ?? deviceId(), vin: vin, temId: temId, tag: tag)
    }

    private func queryLoopStatus(dkId: String) -> (ok: Bool, dkStatus: String) {
        let r = postJson(Self.pathLoopStatus, ["dkId": dkId, "syncType": 2], "loop", timeout: 6.0)
        if r.codeStr == "1036B010" { return (true, "4") }
        let st = Self.findStringDeep(r.json, keys: ["dkStatus", "status"])
        return (r.ok(), st)
    }

    private func activeBluKey(dkId: String, temId: String, vin: String) -> (ok: Bool, msg: String, code: String) {
        // 形态 A：原版 activeExact 极简 body `{temId, digitalKeyId}` 无签名
        let exactBody: [String: Any] = ["temId": temId, "digitalKeyId": dkId]
        let r1 = postJson(Self.pathActiveBlu15, exactBody, "activeExact", timeout: 9.0)
        if r1.ok() || Self.alreadyAccepted(body: r1.body, msg: r1.msg()) {
            return (true, r1.msg(), r1.codeStr)
        }
        // 形态 B：带签名 body 兜底
        for m in orderedModes() {
            var body: [String: Any] = ["digitalKeyId": dkId, "dkId": dkId, "temId": temId, "vin": vin, "deviceId": deviceId()]
            let sig = ecdsaSign(Self.signVariantMessage(a: dkId, b: vin, c: temId, mode: m))
            if !sig.isEmpty { body["signature"] = sig }
            let r2 = postJson(Self.pathActiveBlu15, body, "active[m\(m)]", timeout: 9.0)
            if r2.ok() || Self.alreadyAccepted(body: r2.body, msg: r2.msg()) {
                return (true, r2.msg(), r2.codeStr)
            }
            if !Self.isSignatureError(r2) {
                return (false, r2.msg().isEmpty ? "HTTP \(r2.status)" : r2.msg(), r2.codeStr)
            }
        }
        return (false, r1.msg().isEmpty ? "激活接口未通过" : r1.msg(), r1.codeStr)
    }

    private func removeKey(dkId: String) -> DkNetResp {
        var body: [String: Any] = ["deviceId": deviceId()]
        if !dkId.isEmpty { body["dkId"] = dkId }
        return postJson(Self.pathRemoveKey, body, "removeKey", timeout: 10.0)
    }

    // MARK: 主激活流程（严格对齐原版 activate 的阶段推进 + 明确中文错误反馈）

    private func startFlowTask() {
        if isFlowBusy() {
            trace("flow already busy, ignore duplicate start")
            return
        }
        setFlow(busy: true, phase: "准备", msg: "正在申请证书并创建钥匙", lastOk: false)
        taskQueue.async { [weak self] in
            guard let self = self else { return }
            self.runActivateMain()
        }
    }

    private func runActivateMain() {
        defer { setFlow(busy: false) }
        trace("=== DK activate begin ===")

        let token = ngToken()
        let vin = curVin()
        if token.isEmpty {
            setFlow(phase: "登录校验", msg: "车云登录凭证（ngToken）为空，请先登录吉利车主账号", lastOk: false)
            return
        }
        if vin.isEmpty {
            setFlow(phase: "车辆校验", msg: "当前车辆 VIN 为空，请重新登录或切换车辆后再试", lastOk: false)
            return
        }

        // 1) 设备证书
        setFlow(phase: "证书申请", msg: "正在校验并申请设备证书", lastOk: false)
        let certRes = ensureCert()
        guard certRes.0 else {
            let detail = certLastErrorText()
            setFlow(phase: "证书申请", msg: "设备证书申请失败：\(detail)", lastOk: false)
            trace("flow STOP at cert")
            return
        }

        // 2) 查询云端钥匙列表
        setFlow(phase: "查询钥匙", msg: "正在查询云端数字钥匙", lastOk: false)
        var outcome = performFetchKeyList()
        // 刷新缓存供 keylist 立即读到
        let klSnapshot = buildKeyListResult(from: outcome)
        stateLock.lock()
        cachedKeyListResult = klSnapshot
        cachedKeyListAt = Date().timeIntervalSince1970
        cachedKeyListScope = scopeKey()
        stateLock.unlock()

        var row = outcome.rows.first
        var createdNew = false

        if row == nil {
            if !outcome.ok {
                let detail = outcome.lastMsg.isEmpty ? "网络或服务端异常" : "\(outcome.lastCode.isEmpty ? "" : "[\(outcome.lastCode)] ")\(outcome.lastMsg)"
                setFlow(phase: "查询钥匙", msg: "查询云端钥匙列表失败：\(detail)", lastOk: false)
                trace("flow STOP: keylist query failed (not treating as empty)")
                return
            }
            // 确认云端无钥匙记录 -> 创建车主钥匙
            if curUserId().isEmpty {
                setFlow(phase: "创建钥匙", msg: "未读取到用户 ID（userId），请退出账号重新登录后再激活", lastOk: false)
                trace("flow STOP: empty userId")
                return
            }
            let temId = fetchTemId()
            setFlow(phase: "创建钥匙", msg: "云端无钥匙记录，正在申请创建车主钥匙", lastOk: false)
            let cr = createOwnerKey(temId: temId)
            if !cr.ok {
                let codePart = cr.code.isEmpty ? "" : "[\(cr.code)] "
                setFlow(phase: "创建钥匙", msg: "创建车主钥匙失败：\(codePart)\(cr.msg)", lastOk: false)
                trace("flow STOP: create failed")
                return
            }
            createdNew = true
            trace("create accepted, re-querying list")
            outcome = performFetchKeyList()
            row = outcome.rows.first
        }

        var dkId = row.map { Self.dkIdOf($0) } ?? ""
        var temId = row.map { Self.pickStr($0, ["temId", "tBoxId"]) } ?? ""
        if temId.isEmpty { temId = fetchTemId() }
        if dkId.isEmpty {
            // create 响应成功但列表延迟未出：从已存 dk_lastDkId 或再短轮询一次列表
            for _ in 0..<3 {
                Thread.sleep(forTimeInterval: 1.0)
                outcome = performFetchKeyList()
                row = outcome.rows.first
                if let r = row {
                    dkId = Self.dkIdOf(r)
                    if temId.isEmpty { temId = Self.pickStr(r, ["temId", "tBoxId"]) }
                    if !dkId.isEmpty { break }
                }
            }
        }

        guard !dkId.isEmpty else {
            setFlow(phase: "创建钥匙", msg: createdNew ? "创建请求已提交，但云端钥匙列表尚未生成记录，请 1 分钟后重试" : "云端钥匙记录缺少 dkId", lastOk: false)
            return
        }
        ud().set(dkId, forKey: "dk_lastDkId")

        // 若列表行内已直接带 DK1.5 对称密钥，先落盘一份兜底
        if let r = row {
            _ = saveMaterialIfPresent(from: r, fallbackRow: r, dkIdHint: dkId, temIdHint: temId, protoHint: "dk15", source: "key-list-row")
        }

        // 3) 下发车辆 repush
        setFlow(phase: "下发车辆", msg: "正在将钥匙下发到车机（TBox）", lastOk: false)
        let rp = signedDkPost(path: Self.pathRepush, dkId: dkId, vin: vin, temId: temId, tag: "repush")
        let repushOk = rp.ok() || Self.alreadyAccepted(body: rp.body, msg: rp.msg())
        if !repushOk {
            trace("repush non-fatal continue: code=\(rp.codeStr) msg=\(String(rp.msg().prefix(40)))")
        }

        // 4) loop-key-status 轮询（body {dkId, syncType:2}）
        setFlow(phase: "车端同步", msg: "等待车机确认钥匙同步状态", lastOk: false)
        var loopHit = false
        for i in 0..<5 {
            let (lok, st) = queryLoopStatus(dkId: dkId)
            trace("loop[\(i)] ok=\(lok) status=\(st)")
            if ["2", "4", "5"].contains(st) {
                loopHit = true
                break
            }
            if i < 4 { Thread.sleep(forTimeInterval: 1.5) }
        }

        // 5) 云端认证 auth-blu-key
        setFlow(phase: "云端认证", msg: "正在完成云端蓝牙钥匙认证", lastOk: false)
        let au = signedDkPost(path: Self.pathAuthBlu, dkId: dkId, vin: vin, temId: temId, tag: "auth")
        let authOk = au.ok() || Self.alreadyAccepted(body: au.body, msg: au.msg())

        // 6) 激活 active-blu-key
        setFlow(phase: "激活下载", msg: "正在激活并下载钥匙", lastOk: false)
        let act = activeBluKey(dkId: dkId, temId: temId, vin: vin)

        // 7) 拉取钥匙对称密钥物料（key-info + v1.5 列表行兜底）
        setFlow(phase: "下载密钥", msg: "正在拉取本机钥匙加密密钥", lastOk: false)
        var matOk = Self.materialReady(readMergedMaterial())
        if !matOk {
            matOk = pullKeyInfo(dkId: dkId, temId: temId, row: row)
        }
        if !matOk {
            matOk = fetchDk15FromV15List(preferredRow: row, dkIdHint: dkId, temIdHint: temId)
        }

        if Self.materialReady(readMergedMaterial()) {
            setFlow(phase: "已完成", msg: "钥匙已激活并下载到本机", lastOk: true)
            stateLock.lock()
            cachedKeyListResult = nil // 让前端 refreshCloud 拿到 count=1
            stateLock.unlock()
            trace("=== DK activate SUCCESS dkId.len=\(dkId.count) loopHit=\(loopHit) ===")
            return
        }

        // 云端激活状态与本地物料结果如实区分，给出可执行指引
        let cloudActivated = act.ok || authOk || loopHit
        if cloudActivated {
            setFlow(
                phase: "下载密钥",
                msg: "云端钥匙已激活，但未获取到完整对称密钥。请先在「吉利汽车」官方 App 激活一次手机蓝牙钥匙，再回本 App 点重新同步",
                lastOk: false
            )
            trace("flow partial: cloud ok but local material incomplete")
        } else {
            let actMsg = act.msg.isEmpty ? "HTTP \(act.code)" : act.msg
            setFlow(phase: "激活下载", msg: "钥匙激活失败：\(act.code.isEmpty ? "" : "[\(act.code)] ")\(actMsg)", lastOk: false)
            trace("flow failed at active/auth")
        }
    }


    // MARK: 原版 queryLoopStatusExact / waitVehicleSyncExact / bindOwnerExact / download（fix10）

    /// 返回与原版一致的整数状态码：1036B010 -> 4；data.dkStatus 为 1/2/4 时即使非 ok 也放行；
    /// 非 ok 且无合法状态 -> -2；data 缺失或解析失败 -> -1；其余返回解析到的整数。
    private func queryLoopStatusExactCode(dkId: String) -> Int {
        let r = postJson(Self.pathLoopStatus, ["dkId": dkId, "syncType": 2], "loop-exact", timeout: 6.0)
        if r.codeStr.uppercased() == "1036B010" { return 4 }
        if let data = r.json?["data"] as? [String: Any], let rawSt = data["dkStatus"] {
            var st: Int? = nil
            if let n = rawSt as? NSNumber { st = n.intValue }
            else if let s = rawSt as? String { st = Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
            if let v = st {
                if v == 1 || v == 2 || v == 4 { return v }
                if !r.ok() { return -2 }
                return v
            }
        }
        if !r.ok() { return -2 }
        // data 不是字典但 json 是有效响应时按解析失败处理
        return -1
    }

    private func waitVehicleSyncExact(dkId: String) -> Int {
        var last = -1
        for i in 1...16 {
            Thread.sleep(forTimeInterval: 3.5)
            last = queryLoopStatusExactCode(dkId: dkId)
            trace("loop-wait[\(i)/16] status=\(last)")
            if last == 3 || last == 4 || last == 5 { return last }
        }
        return last
    }

    private func failFlow(_ phaseName: String, _ message: String) -> Bool {
        setFlow(phase: phaseName, msg: message, lastOk: false)
        trace("download STOP [\(phaseName)]: \(message)")
        return false
    }

    private func bindOwnerExact(dkId: String, temId: String, localDev: String, vin: String, rowDev: String) -> Bool {
        let loopSt = queryLoopStatusExactCode(dkId: dkId)
        trace("official loop status=\(loopSt)")
        if loopSt == 1 || loopSt == 2 || loopSt == 4 {
            setFlow(phase: "下发车辆", msg: "正在将云端钥匙下发到车机（TBox）", lastOk: false)
            let rp = signedDkExactPost(path: Self.pathRepush, dkId: dkId, dev: localDev, vin: vin, temId: temId, tag: "车辆下发")
            if !(rp.ok() || Self.alreadyAccepted(body: rp.body, msg: rp.msg())) {
                let em = rp.msg().isEmpty ? "code=\(rp.codeStr) HTTP \(rp.status)" : "[\(rp.codeStr)] \(rp.msg())"
                return failFlow("下发车辆", "车辆下发失败：\(em)")
            }
            setFlow(phase: "等待车辆响应", msg: "钥匙已下发，等待车辆确认同步状态（车辆休眠时请靠近唤醒）", lastOk: false)
            let syncSt = waitVehicleSyncExact(dkId: dkId)
            if syncSt != 3 && syncSt != 5 && syncSt != 4 {
                if syncSt == -2 {
                    return failFlow("等待车辆响应", "车辆同步状态查询失败，请检查网络、账号或车辆状态后重试")
                }
                if syncSt == -1 {
                    return failFlow("等待车辆响应", "车辆同步状态解析失败，请靠近或唤醒车辆后重试")
                }
                return failFlow("等待车辆响应", "车辆尚未响应数字钥匙下发（当前休眠或认证未完成），请靠近或唤醒车辆后重试")
            }
        } else if loopSt == -1 {
            return failFlow("车辆状态", "车辆同步状态解析失败，请靠近车辆后重试")
        } else {
            trace("official loop: 跳过 repush，status=\(loopSt)")
        }

        setFlow(phase: "云端认证", msg: "正在完成云端蓝牙钥匙认证", lastOk: false)
        var au = signedDkExactPost(path: Self.pathAuthBlu, dkId: dkId, dev: localDev, vin: vin, temId: temId, tag: "云端认证")
        if !(au.ok() || Self.alreadyAccepted(body: au.body, msg: au.msg())) {
            if !rowDev.isEmpty && rowDev != localDev {
                trace("auth 换用云端行 deviceId=\(String(rowDev.prefix(12))) 重试")
                setFlow(phase: "云端认证", msg: "正在切换绑定设备标识重试云端认证", lastOk: false)
                au = signedDkExactPost(path: Self.pathAuthBlu, dkId: dkId, dev: rowDev, vin: vin, temId: temId, tag: "云端认证-rowDev")
            }
        }
        if !(au.ok() || Self.alreadyAccepted(body: au.body, msg: au.msg())) {
            let em = au.msg().isEmpty ? "code=\(au.codeStr) HTTP \(au.status)" : "[\(au.codeStr)] \(au.msg())"
            return failFlow("云端认证", "云端认证失败：\(em)")
        }

        setFlow(phase: "激活下载", msg: "云端认证已通过，正在激活蓝牙钥匙", lastOk: false)
        let act = activeBluKey(dkId: dkId, temId: temId, vin: vin)
        if !act.ok {
            let em = act.msg.isEmpty ? "code=\(act.code)" : "[\(act.code)] \(act.msg)"
            return failFlow("激活下载", "激活下载失败：\(em)")
        }
        return true
    }

    private func startDownloadTask() {
        if isFlowBusy() {
            trace("download already busy, ignore duplicate start")
            return
        }
        setFlow(busy: true, phase: "准备", msg: "正在准备同步云端钥匙到本机", lastOk: false)
        taskQueue.async { [weak self] in
            guard let self = self else { return }
            self.runDownloadMain()
        }
    }

    /// 原版 download(Context)（smali 3472~4018）：
    /// 已有云端钥匙 -> 优先 fetchDk15 快速路 -> pullInfo -> 必要时 bindOwnerExact -> 最终检查三要素物料就绪。
    private func runDownloadMain() {
        defer { setFlow(busy: false) }
        trace("=== DK download begin (fix10) ===")

        let vin = curVin()
        let localDev = deviceId()
        if vin.isEmpty {
            _ = failFlow("车辆校验", "当前车辆 VIN 为空，请重新登录车主账号或重新同步车辆后重试")
            return
        }

        // 1) 设备证书：有证书且归属本机直接复用，无证书才申请
        if !DkCertStore.shared.hasCert() {
            setFlow(phase: "证书", msg: "正在同步设备安全证书", lastOk: false)
            let cr = ensureCert()
            guard cr.0, DkCertStore.shared.hasCert() else {
                _ = failFlow("证书", "设备证书申请失败：\(certLastErrorText())")
                return
            }
        } else {
            trace("download: cert exists, skip ensureCert")
        }

        // 2) 钥匙列表：严格查询云端钥匙行，并同步刷新前端 keylist 缓存（前端立即命中，不再二次并发拉取）
        setFlow(phase: "钥匙列表", msg: "正在查询云端车主钥匙列表", lastOk: false)
        let outcome = performFetchKeyList()
        // 按原版 rowPriority 对候选行重排，确保优先处理车主已激活状态的钥匙
        let rowsSorted = outcome.rows.sorted { Self.rowPriorityScore($0) > Self.rowPriorityScore($1) }
        stateLock.lock()
        cachedKeyListResult = buildKeyListResult(from: outcome)
        cachedKeyListAt = Date().timeIntervalSince1970
        cachedKeyListScope = "\(curVin())|\(deviceId())|\(ngToken().prefix(12))"
        stateLock.unlock()

        guard let row = rowsSorted.first else {
            // 列表无行：走原版兜底 fetchDk15(ctx, "")
            trace("download: listKeys row == nil, try fetchDk15(\"\")")
            if fetchDk15Exact(hintDev: ""), materialOkLocal() {
                finishDownloadOk("已载入 DK1.5 钥匙物料")
            } else {
                _ = failFlow("钥匙列表", outcome.ok
                    ? "云端没有可用的手机钥匙（请先在吉利官方 App 开通手机蓝牙钥匙）"
                    : "查询云端钥匙列表失败：\(outcome.lastMsg.isEmpty ? "请检查网络后重试" : outcome.lastMsg)")
            }
            return
        }

        // 提取行字段（与原版 download 对齐）
        let dkId = Self.pickStr(row, ["dkId", "digitalkeyId", "digitalKeyId", "id", "phoneId"])
        var temId = Self.pickStr(row, ["temId"])
        if temId.isEmpty { temId = fetchTemId() }
        let rowDev = Self.pickStr(row, ["deviceId", "bindDeviceId", "deviceNo", "phoneId", "mobileId"])
        trace("download row: dkId.len=\(dkId.count) rowDev.len=\(rowDev.count) temId.len=\(temId.count)")

        // 快速路 ①：原版 fetchDk15(ctx, rowDev) 优先拉 DK1.5 对称密钥
        if fetchDk15Exact(hintDev: rowDev), materialOkLocal() {
            finishDownloadOk("已载入 DK1.5 钥匙物料")
            return
        }

        // 快速路 ②：pullInfo(ctx, dkId, rowDev, false) 拉取并检查物料
        if !dkId.isEmpty {
            _ = pullInfoExact(dkId: dkId, hintDev: rowDev)
            if materialOkLocal() {
                finishDownloadOk("已载入钥匙物料（DK2.0/兼容通道）")
                return
            }
        }

        // 主链路 ③：bindOwnerExact 按需下发车辆/云端认证/激活
        guard !dkId.isEmpty else {
            _ = failFlow("钥匙列表", "云端钥匙记录缺少钥匙 ID（dkId），无法同步")
            return
        }
        let bound = bindOwnerExact(dkId: dkId, temId: temId, localDev: localDev, vin: vin, rowDev: rowDev)
        if !bound {
            // 原版：bindOwnerExact 失败仍再试一次 fetchDk15(ctx, rowDev)（部分车辆不支持 DK2.0 证书走纯 DK1.5）
            if fetchDk15Exact(hintDev: rowDev), materialOkLocal() {
                finishDownloadOk("已载入 DK1.5 钥匙物料（DK1.5 兼容模式）")
                return
            }
            // 保留 bindOwnerExact 已写入的真实失败原因（若失败原因为空则补默认文案）
            stateLock.lock()
            let curM = statusMsg
            stateLock.unlock()
            if curM.isEmpty {
                _ = failFlow("下载钥匙", "钥匙同步未完成，请靠近车辆保持网络畅通后重试")
            }
            return
        }

        // 主链路 ④：bindOwnerExact 成功后拉取并确认本机三要素物料齐全
        _ = pullInfoExact(dkId: dkId, hintDev: rowDev)
        if materialOkLocal() {
            finishDownloadOk("车主钥匙已激活并下载")
            return
        }
        if fetchDk15Exact(hintDev: rowDev), materialOkLocal() {
            finishDownloadOk("已载入 DK1.5 钥匙物料")
            return
        }
        // 行内若已有可用物料字段再做一次合并兜底
        let rowData: [String: Any] = (row["data"] as? [String: Any]) ?? row
        let rt = extractKeyTriple(rowData)
        if !rt.dk.isEmpty {
            _ = persistMaterial(dataObj: rt.dataDict, fallbackRow: row, dkIdHint: dkId, temIdHint: temId, vinHint: vin, devHint: localDev, proto: "dk15", source: "row-fallback", rawJson: "")
        }
        if materialOkLocal() {
            finishDownloadOk("车主钥匙已激活并下载")
            return
        }
        _ = failFlow("下载密钥", "钥匙云端已激活，但未取齐本机密钥三要素（digitalKey/identityKey/communicateKey）。可点「重试下载」，或进入「智能诊断 → 高级工程详情 → 复制诊断信息」查看各接口返回码")
    }

    static func rowPriorityScore(_ d: [String: Any]) -> Int {
        let st = pickStr(d, ["dkStatus", "status", "keyStatus"])
        var s = 0
        if st == "4" || st == "5" { s = 100 }
        else if st == "3" { s = 70 }
        else if st == "1" || st == "2" { s = 40 }
        if !pickStr(d, ["identityKey", "identitykey"]).isEmpty { s += 50 }
        if !pickStr(d, ["digitalKey", "digitalkey"]).isEmpty { s += 20 }
        if !pickStr(d, ["dkId", "digitalkeyId", "digitalKeyId", "id"]).isEmpty { s += 10 }
        return s
    }

    private func finishDownloadOk(_ message: String) {
        setFlow(phase: "已完成", msg: message, lastOk: true)
        // 清掉旧缓存里的 local 摘要，确保下次 keylist 立即反映最新物料
        stateLock.lock()
        cachedKeyListResult = nil
        stateLock.unlock()
        trace("=== DK download SUCCESS: \(message) ===")
    }

    // MARK: callDk 桥入口

    func callDk(_ cmdRaw: String, _ arg: String) -> String {
        let cmd = cmdRaw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var dict: [String: Any] = [:]

        switch cmd {
        case "state":
            return SecurityGuardPolicy.jsonString(stateJson(), fallback: "{\"ok\":false}")

        case "bundle":
            dict = bundle()

        case "download":
            if isFlowBusy() {
                dict = stateJson()
                dict["started"] = false
                break
            }
            startDownloadTask()
            dict = stateJson()
            dict["msg"] = "正在同步云端钥匙到本机"
            dict["started"] = true

        case "go", "start", "activate":
            if isFlowBusy() {
                dict = stateJson()
                dict["started"] = false
                break
            }
            stateLock.lock()
            cachedKeyListResult = nil
            stateLock.unlock()
            startFlowTask()
            dict = stateJson()
            dict["msg"] = "正在申请证书并创建钥匙"
            dict["started"] = true

        case "keylist":
            dict = handleKeyListBridge()

        case "keyprobe", "probe":
            dict = runShortTask(timeout: 6.5) { [weak self] () -> [String: Any] in
                guard let self = self else { return ["ok": false, "msg": "内部错误"] }
                if cmd == "probe" {
                    let temId = self.fetchTemId()
                    return ["ok": !temId.isEmpty, "temId": temId, "hasCert": DkCertStore.shared.hasCert(), "msg": temId.isEmpty ? "未获取到 TBox 标识" : "链路可用"]
                }
                let rowsV15 = self.listKeysV15()
                return ["ok": rowsV15.1.ok(), "count": rowsV15.0.isEmpty ? 0 : 1, "msg": rowsV15.1.ok() ? "" : rowsV15.1.msg()]
            }

        case "sync":
            let dkId = (bundle()["dkId"] as? String) ?? ""
            let targetDk = dkId.isEmpty ? (ud().string(forKey: "dk_lastDkId") ?? "") : dkId
            dict = runShortTask(timeout: 7.5) { [weak self] () -> [String: Any] in
                guard let self = self, !targetDk.isEmpty else { return ["ok": false, "msg": "缺少 dkId 无法同步"] }
                let r = self.queryLoopStatus(dkId: targetDk)
                return ["ok": r.ok, "dkStatus": r.dkStatus, "msg": r.ok ? "已同步到车机" : "车机尚未确认同步"]
            }

        case "repush":
            let dkId = (bundle()["dkId"] as? String) ?? (ud().string(forKey: "dk_lastDkId") ?? "")
            dict = runShortTask(timeout: 8.0) { [weak self] () -> [String: Any] in
                guard let self = self, !dkId.isEmpty else { return ["ok": false, "msg": "缺少 dkId 无法重发"] }
                let r = self.signedDkPost(path: Self.pathRepush, dkId: dkId, vin: self.curVin(), temId: self.ud().string(forKey: "dk_temId") ?? "", tag: "repushManual")
                return ["ok": r.ok(), "msg": r.ok() ? "已重发" : r.msg()]
            }

        case "delete":
            let dkId = (bundle()["dkId"] as? String) ?? ""
            let r = removeKey(dkId: dkId)
            dict = ["ok": r.ok() || Self.alreadyAccepted(body: r.body, msg: r.msg()), "msg": r.msg()]
            DkCertStore.shared.deleteKeyInfoFiles()
            stateLock.lock()
            cachedKeyListResult = nil
            stateLock.unlock()

        case "steps":
            let stext = DkCertStore.shared.stepsText()
            return SecurityGuardPolicy.jsonString([
                "ok": true, "text": stext, "steps": stext, "lines": DkCertStore.shared.traceLines().count,
            ] as [String: Any])

        case "sim", "simskin":
            dict = ["ok": true]

        case "evt":
            if let d = arg.data(using: .utf8), let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                let act = obj["act"] as? String ?? ""
                let m = obj["msg"] as? String ?? ""
                DkCertStore.shared.trace("ui-evt \(act) \(m)")
            }
            dict = ["ok": true]

        case "diag":
            let tk = ngToken()
            let head = tk.isEmpty ? "" : String(tk.prefix(6)) + "…"
            dict = [
                "ok": true,
                "tokenLen": tk.count,
                "tokenHead": head,
                "tspPlatform": tspPlatform(),
                "host": Self.defaultHost,
                "hasCert": DkCertStore.shared.hasCert(),
                "certOwnerMatch": DkCertStore.shared.certOwner() == deviceId(),
                "signMode": cachedSignMode(),
            ]

        case "wipe":
            DkCertStore.shared.wipe()
            stateLock.lock()
            cachedKeyListResult = nil
            stateLock.unlock()
            dict = ["ok": true, "msg": "本机钥匙数据已清除"]

        default:
            dict = ["ok": false, "msg": "不支持的指令: \(cmd)"]
        }

        return SecurityGuardPolicy.jsonString(dict, fallback: "{\"ok\":false,\"msg\":\"encode failed\"}")
    }

    private func runShortTask(timeout: TimeInterval, work: @escaping () -> [String: Any]) -> [String: Any] {
        let sem = DispatchSemaphore(value: 0)
        var result: [String: Any]? = nil
        DispatchQueue.global(qos: .userInitiated).async {
            result = work()
            sem.signal()
        }
        if sem.wait(timeout: .now() + timeout) == .timedOut {
            return ["ok": true, "async": true, "msg": "请求处理中，请稍后重试"]
        }
        return result ?? ["ok": false, "msg": "请求异常"]
    }
}
