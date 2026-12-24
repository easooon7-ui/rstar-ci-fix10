import Foundation
import CryptoKit
import CommonCrypto
import Security

// MARK: - Ngw 签名器（`Ngw.smali` 1:1：21 个白名单 Header + 5 段 StringToSign + HmacSHA256）

enum NgwSigner {
    /// HmacSHA256 密钥（ASCII）
    static let hmacKeyAscii = "e70024ed24bda3cbd4a6295ed3fac5aa"

    /// `<clinit>` 逐字节确认的 21 个小写参与签名 Header 白名单（含 x-vehicle-model，不含 content-type）
    static let signedHeaderWhitelist: Set<String> = [
        "x-tenant-id", "x-sales-platform", "x-app-id", "x-api-signature-nonce", "x-timestamp",
        "x-api-signature-version", "x-project-id", "authorization", "accept-language", "x-device-id",
        "x-platform", "x-app-version", "x-ota-version", "x-device-brand", "x-device-model",
        "x-device-os-version", "x-vehicle-identifier", "x-vehicle-model", "x-vehicle-brand",
        "x-vehicle-series", "x-tsp-platform",
    ]

    /// 构造 5 段 StringToSign（前 4 段非空时带 `\n`，第 5 段纯路径末尾无换行）
    static func stringToSign(method: String, url: String, headers: [String: String], body: Data?) -> String {
        // 1. Header 段：大小写不敏感归一化为小写键，仅保留白名单且 value 非空，按 key 字典序升序
        var lowerHeaders: [String: String] = [:]
        for (k, v) in headers {
            lowerHeaders[k.lowercased()] = v
        }
        var headerLines: [String] = []
        for k in lowerHeaders.keys.sorted() {
            guard signedHeaderWhitelist.contains(k) else { continue }
            let v = lowerHeaders[k] ?? ""
            if !v.isEmpty {
                headerLines.append("\(k):\(v)\n")
            }
        }
        var out = headerLines.joined()

        // 2. Query 段：? 后非空则按 & 切分、value 做三个替换、整体字典序排序 & 连接、末尾补 \n
        if let qIdx = url.firstIndex(of: "?") {
            let qPart = String(url[url.index(after: qIdx)...])
            if !qPart.isEmpty {
                let items = qPart.split(separator: "&", omittingEmptySubsequences: false).map { seg -> String in
                    let s = String(seg)
                    if let eqIdx = s.firstIndex(of: "=") {
                        let k = String(s[..<eqIdx])
                        var v = String(s[s.index(after: eqIdx)...])
                        v = v.replacingOccurrences(of: "*", with: "%2A")
                        v = v.replacingOccurrences(of: "%2F", with: "/")
                        v = v.replacingOccurrences(of: "%3F", with: "?")
                        return "\(k)=\(v)"
                    } else {
                        return "\(s)="
                    }
                }.sorted()
                if !items.isEmpty {
                    out += items.joined(separator: "&") + "\n"
                }
            }
        }

        // 3. Body 段：body 非空时追加 Base64(MD5(body)) + "\n"，空 body 不加段
        if let bodyData = body, !bodyData.isEmpty {
            out += md5Base64(bodyData) + "\n"
        }

        // 4. Method 段
        out += method.uppercased() + "\n"

        // 5. Path 段：取最后一个 `.com` 之后的子串再截掉 `?` 后缀（非 .com 兜底取标准 path），末尾无换行
        var pathPart: String
        if let comRange = url.range(of: ".com", options: .backwards) {
            pathPart = String(url[comRange.upperBound...])
        } else if let u = URL(string: url), !u.path.isEmpty {
            pathPart = u.path
        } else {
            pathPart = url
        }
        if let qi = pathPart.firstIndex(of: "?") {
            pathPart = String(pathPart[..<qi])
        }
        out += pathPart
        return out
    }

    static func md5Base64(_ data: Data) -> String {
        let digest = Insecure.MD5.hash(data: data)
        return Data(digest).base64EncodedString(options: [])
    }

    static func hmacSHA256Base64(keyAscii: String, message: String) -> String {
        let key = SymmetricKey(data: Data(keyAscii.utf8))
        let mac = HMAC<SHA256>.authenticationCode(for: Data(message.utf8), using: key)
        return Data(mac).base64EncodedString(options: [])
    }

    static func signatureBase64(method: String, url: String, headers: [String: String], body: Data?) -> String {
        let sts = stringToSign(method: method, url: url, headers: headers, body: body)
        return hmacSHA256Base64(keyAscii: hmacKeyAscii, message: sts)
    }
}

// MARK: - CA 阿里云网关签名器（`MainActivity.caCall` / `gwValidate` 1:1）

enum CaGatewaySigner {
    static let host = "https://geely-user-api.geely.com"
    static let hmacKeyAscii = "nLTrIjIPmri2h3eijwsz9QkR4a5Vdw6q"
    static let appCode = "geely-app-user"
    static let caKey = "204397973"
    static let jsonContentType = "application/json; charset=utf-8"

    /// Java `URLEncoder.encode(s, "UTF-8")` 等价实现：空格 `+`，保留 `A-Za-z0-9` 与 `.-*_`，其余 UTF-8 `%XX`（大写 hex）
    static func javaURLEncode(_ s: String) -> String {
        let unreserved: Set<UInt8> = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-*_".utf8)
        var out = ""
        for byte in Data(s.utf8) {
            if byte == 0x20 {
                out.append("+")
            } else if unreserved.contains(byte) {
                out.append(Character(UnicodeScalar(byte)))
            } else {
                out += String(format: "%%%02X", byte)
            }
        }
        return out
    }

    static func caDateHeader(_ date: Date = Date()) -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = TimeZone(identifier: "GMT")
        fmt.dateFormat = "EEE, dd MMM yyyy HH:mm:ss"
        return fmt.string(from: date) + " GMT+00:00"
    }

    /// 把 `k1=v1&k2=v2` 按 key TreeMap 排序后拼接：`key` 原样、`value` 经 Java URLEncoder 编码，用 `&` 连接
    static func sortedQueryString(_ query: String) -> String {
        guard !query.isEmpty else { return "" }
        var map: [String: String] = [:]
        for part in query.split(separator: "&", omittingEmptySubsequences: true) {
            let p = String(part)
            if let eq = p.firstIndex(of: "=") {
                let k = String(p[..<eq])
                let v = String(p[p.index(after: eq)...])
                map[k] = v
            } else {
                map[p] = ""
            }
        }
        return map.keys.sorted().map { k in
            "\(k)=\(javaURLEncode(map[k] ?? ""))"
        }.joined(separator: "&")
    }

    static func stringToSign(method: String,
                             path: String,
                             contentMD5: String,
                             bodyNonEmpty: Bool,
                             dateStr: String,
                             addCaSignHeaders: Bool,
                             nonce: String,
                             ts: String,
                             query: String) -> String {
        // FIX5_CA_SIGN：p4=true（极验/公钥/usePassword）沿用 fix4 真机已验证通过的 STS 规则，绝不回退；
        // p4=false（原版 /auth/accessCode 走 caCall p4=false）严格对齐原版：无 body 时第3行 MD5 与第4行 Content-Type 均为空，且不含 x-ca 段。
        let md5Line = bodyNonEmpty ? contentMD5 : (addCaSignHeaders ? contentMD5 : "")
        let ctLine = (bodyNonEmpty || addCaSignHeaders) ? jsonContentType : ""
        var s = method.uppercased() + "\n"
            + jsonContentType + "\n"
            + md5Line + "\n"
            + ctLine + "\n"
            + dateStr + "\n"
        if addCaSignHeaders {
            s += "x-ca-appcode:\(appCode)\n"
                + "x-ca-key:\(caKey)\n"
                + "x-ca-nonce:\(nonce)\n"
                + "x-ca-timestamp:\(ts)\n"
        }
        s += path
        let sortedQ = sortedQueryString(query)
        if !sortedQ.isEmpty {
            s += "?" + sortedQ
        }
        return s
    }

    static func signatureBase64(stringToSign: String) -> String {
        NgwSigner.hmacSHA256Base64(keyAscii: hmacKeyAscii, message: stringToSign)
    }

    /// 构造完整 CA 伪装请求头（严格按 `MainActivity.caCall` 头表，固定华为渠道 Android 指纹）
    static func buildHeaders(method: String,
                             path: String,
                             query: String,
                             body: Data?,
                             addCaSignHeaders: Bool = true,
                             appDevSn: String,
                             token: String,
                             txCookie: String,
                             nonce: String = UUID().uuidString.lowercased(),
                             ts: String = String(Int64(Date().timeIntervalSince1970 * 1000)),
                             date: Date = Date()) -> [String: String] {
        let bodyData = body ?? Data()
        let md5 = NgwSigner.md5Base64(bodyData)
        let dateStr = caDateHeader(date)
        let bodyNonEmpty = !bodyData.isEmpty
        let sts = stringToSign(method: method, path: path, contentMD5: md5, bodyNonEmpty: bodyNonEmpty,
                               dateStr: dateStr, addCaSignHeaders: addCaSignHeaders, nonce: nonce, ts: ts, query: query)
        let sig = signatureBase64(stringToSign: sts)

        let secInfo = "{\"appVersion\":\"3.39.0\",\"platform\":\"android\",\"battery\":\"80\",\"isCharging\":\"1\",\"isSetProxy\":\"false\",\"isUsbDebug\":\"false\",\"isMockLocation\":\"false\",\"isRoot\":\"false\",\"appSignature\":\"4A25003CFDA7F61BC387C182551D5681\",\"channel\":\"%E5%90%89%E5%88%A9\",\"screenResolution\":\"2340*1080\",\"brand\":\"huawei\",\"model\":\"BRA-AL00\",\"geelyDeviceId\":\"\(appDevSn)\",\"os\":\"android\",\"osVersion\":\"12\",\"androidVersion\":\"32\",\"networkType\":\"WIFI\"}"
        var h: [String: String] = [
            "accept": jsonContentType,
            "content-type": jsonContentType,
            "content-md5": md5,
            "date": dateStr,
            "ca_version": "1",
            "tenantid": "569001401001",
            "deviceSN": appDevSn,
            "gl_dev_id": appDevSn,
            "imei": appDevSn,
            "geelyDeviceId": appDevSn,
            "platform": "Android",
            "os": "Android",
            "appVersion": "3.56.0",
            "gl_dev_platform": "android",
            "gl_dev_model": "BRA-AL00",
            "gl_dev_brand": "huawei",
            "gl_app_version": "3.56.0",
            "gl_app_build": "356000106",
            "gl_os_version": "12",
            "osVersion": "12",
            "androidVersion": "12",
            "user-agent": "ALIYUN-ANDROID-UA",
            "x-tenant-id": "GEELY",
            "x-platform": "Android",
            "x-sales-platform": "GEELY",
            "x-device-brand": "huawei",
            "x-device-model": "BRA-AL00",
            "x-device-os-version": "Android 12 (API 32)",
            "x-app-version": "3.55.0",
            "x-app-id": "GEELYCNCH001M0001",
            "accept-language": "zh_CN",
            "x-device-id": "6c7da743-fbe7-4023-8adf-b6564bfd25f2",
            "x-vehicle-brand": "GEELY",
            "x-tsp-platform": "2",
            "battery": "100",
            "isCharging": "1",
            "isSetProxy": "false",
            "isUsbDebug": "false",
            "isMockLocation": "false",
            "isRoot": "false",
            "appSignature": "4a25003cfda7f61bc387c182551d5681",
            "channel": "geely_huawei_store",
            "screenResolution": "1080x2340",
            "imsi": "",
            "wifiName": "",
            "deviceToken": "",
            "sweet_security_info": secInfo,
            "networkType": "WIFI",
            "ip": "10.0.0.12",
            "wifiSignalLevel": "0",
            "isLbsEnabled": "true",
            "lbsLatitude": "0",
            "lbsLongitude": "0",
            "gl_user_id": UserDefaults.standard.string(forKey: "userId") ?? "",
        ]
        if !token.isEmpty {
            h["token"] = token
            h["authorization"] = token
        }
        if !txCookie.isEmpty {
            h["txcookie"] = txCookie
        }
        // x-ca-appcode / x-ca-key / x-ca-nonce / x-ca-timestamp / x-ca-signature 五个头原版恒发（无论 p4 真假）
        h["x-ca-appcode"] = appCode
        h["x-ca-key"] = caKey
        h["x-ca-nonce"] = nonce
        h["x-ca-timestamp"] = ts
        h["x-ca-signature"] = sig
        if addCaSignHeaders {
            h["x-ca-signature-headers"] = "x-ca-appcode,x-ca-key,x-ca-nonce,x-ca-timestamp"
        } else {
            // FIX5_CA_SIGN：原版 p4=false 时 x-ca-signature-headers 发空串，且无 body 不发 content-type / content-md5
            h["x-ca-signature-headers"] = ""
            if !bodyNonEmpty {
                h.removeValue(forKey: "content-type")
                h.removeValue(forKey: "content-md5")
            }
        }
        return h
    }

    /// 与原版 `captureRespCookie` 对齐：从 CA 响应头 `txcookie`（首选）或 `Set-Cookie` 中的 `txcookie=` 提取会话凭证
    static func extractTxCookie(from headers: [AnyHashable: Any]) -> String {
        for (k, v) in headers where String(describing: k).lowercased() == "txcookie" {
            let s = String(describing: v).trimmingCharacters(in: .whitespacesAndNewlines)
            if !s.isEmpty { return s }
        }
        var cookieLines: [String] = []
        for (k, v) in headers where String(describing: k).lowercased() == "set-cookie" {
            if let arr = v as? [String] {
                cookieLines.append(contentsOf: arr)
            } else {
                cookieLines.append(String(describing: v))
            }
        }
        for line in cookieLines {
            var searchStart = line.startIndex
            while searchStart < line.endIndex,
                  let range = line.range(of: "txcookie=", options: [.caseInsensitive], range: searchStart..<line.endIndex) {
                // 边界检查：前一个字符不能是字母/数字/下划线/连字符，防止误匹配 not_txcookie=
                if range.lowerBound > line.startIndex {
                    let prev = line[line.index(before: range.lowerBound)]
                    if prev.isLetter || prev.isNumber || prev == "_" || prev == "-" {
                        searchStart = range.upperBound
                        continue
                    }
                }
                let valStart = range.upperBound
                var valEnd = valStart
                while valEnd < line.endIndex {
                    let ch = line[valEnd]
                    if ch == ";" || ch == "," { break }
                    valEnd = line.index(after: valEnd)
                }
                let val = String(line[valStart..<valEnd]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !val.isEmpty { return val }
                searchStart = range.upperBound
            }
        }
        return ""
    }
}

// MARK: - 吉利加密工具（VIN AES-128-CBC 与 RSA PKCS1 密码加密）

enum GeelyCrypto {
    static let vinAesKeyAscii = "2cd8bafdd1c4789a"
    static let vinAesIvAscii = "765a61ce8a29a2e1"

    /// `x-vehicle-identifier`：AES-128/CBC/PKCS5Padding，输出 Base64_NO_WRAP
    static func encryptVinCBC(_ vin: String) -> String? {
        let data = Data(vin.utf8)
        let keyData = Data(vinAesKeyAscii.utf8)
        let ivData = Data(vinAesIvAscii.utf8)
        let capacity = data.count + kCCBlockSizeAES128
        var output = Data(count: capacity)
        var moved: size_t = 0
        let status: CCCryptorStatus = output.withUnsafeMutableBytes { outPtr in
            data.withUnsafeBytes { inPtr in
                keyData.withUnsafeBytes { keyPtr in
                    ivData.withUnsafeBytes { ivPtr in
                        CCCrypt(CCOperation(kCCEncrypt),
                                CCAlgorithm(kCCAlgorithmAES),
                                CCOptions(kCCOptionPKCS7Padding),
                                keyPtr.baseAddress, kCCKeySizeAES128,
                                ivPtr.baseAddress,
                                inPtr.baseAddress, data.count,
                                outPtr.baseAddress, capacity,
                                &moved)
                    }
                }
            }
        }
        guard status == kCCSuccess else { return nil }
        return output.prefix(moved).base64EncodedString(options: [])
    }

    static func isValidVin(_ vin: String) -> Bool {
        let p = #"^[A-Za-z0-9]{17}$"#
        return vin.range(of: p, options: .regularExpression) != nil
    }

    static func isValidPlate(_ plate: String) -> Bool {
        let p = #"^[\u4e00-\u9fa5][A-Z][A-Z0-9]{5,6}$"#
        return plate.range(of: p, options: .regularExpression) != nil
    }

    /// 剥掉 PEM 头尾和空白字符，只保留纯 Base64 字符
    static func stripPemToBase64(_ raw: String) -> String {
        var lines: [String] = []
        for line in raw.components(separatedBy: .newlines) {
            let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.hasPrefix("-----BEGIN") || t.hasPrefix("-----END") || t.isEmpty { continue }
            lines.append(t)
        }
        let joined = lines.joined()
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=".unicodeScalars)
        var out = ""
        for scalar in joined.unicodeScalars where allowed.contains(scalar) {
            out.unicodeScalars.append(scalar)
        }
        return out
    }

    /// RSA/ECB/PKCS1Padding 加密密码（Security.framework SecKeyCreateEncryptedData）
    static func rsaEncryptPassword(publicKeyRaw: String, plainPassword: String) -> String? {
        let b64 = stripPemToBase64(publicKeyRaw)
        guard let der = Data(base64Encoded: b64), !der.isEmpty else { return nil }
        let attrs: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass as String: kSecAttrKeyClassPublic,
        ]
        var err: Unmanaged<CFError>?
        guard let secKey = SecKeyCreateWithData(der as CFData, attrs as CFDictionary, &err) else {
            return nil
        }
        let plainData = Data(plainPassword.utf8)
        guard let encData = SecKeyCreateEncryptedData(secKey, .rsaEncryptionPKCS1, plainData as CFData, &err) else {
            return nil
        }
        return (encData as Data).base64EncodedString(options: [])
    }
}

// MARK: - 吉利云端控制器（登录状态机 + Ngw 车况/控车/行程 + 持久化与桥挂点）

final class GeelyNgwClient {
    static let shared = GeelyNgwClient()

    static let caHost = CaGatewaySigner.host
    static let tokenExchangeURL = "https://gric-api.geely.com/ms-midground-user/api/v1.0/user/auth/get/token"
    static let favoriteVehiclesURL = "https://gric-api.geely.com/ms-vehicle-core/api/v1.0/vehicle/favorite-vehicles"
    static let defaultTspHost = "https://gric-g-api.geely.com"
    static let tripHosts = [
        "https://gric-g-static.geely.com",
        "https://gric-hf-static.geely.com",
        "https://gric-hf-api.geely.com",
        "https://gric-g-api.geely.com",
    ]
    static let clientId = "1276520006489870336"
    static let defaultSeries = "FS11-A1(20TD-7DCT)"

    /// 串行后台队列：保证 pending*、登录链、token 持久化写入顺序严格 FIFO（绝不在主线程发 HTTP）
    private let workQueue = DispatchQueue(label: "com.rstar.geely.ngw.serial", qos: .userInitiated)
    private var didRegister = false
    private let regLock = NSLock()

    private init() {}

    // MARK: 注册桥 handler（App 启动时调用一次）

    func registerBridges() {
        regLock.lock()
        if didRegister { regLock.unlock(); return }
        didRegister = true
        regLock.unlock()

        let ext = BridgeExtensions.shared
        ext.registerAndroidAsync("pwLogin") { [weak self] args in self?.bridgePwLogin(args) }
        ext.registerAndroidAsync("smsSend") { [weak self] args in self?.bridgeSmsSend(args) }
        ext.registerAndroidAsync("smsLogin") { [weak self] args in self?.bridgeSmsLogin(args) }
        ext.registerAndroidAsync("startCaptcha") { [weak self] args in self?.bridgeStartCaptcha(args) }
        ext.registerAndroidAsync("ngRefresh") { [weak self] _ in self?.ngRefresh() }
        ext.registerAndroidAsync("ngCtrl") { [weak self] args in self?.bridgeNgCtrl(args) }
        ext.registerAndroidAsync("ngTrips") { [weak self] _ in self?.ngTrips() }
        ext.registerAndroidAsync("ngTripReq") { [weak self] args in self?.bridgeNgTripReq(args) }
        ext.registerAndroidAsync("logoutClear") { [weak self] _ in self?.cleanupNetworkSession() }

        ext.registerAndroidSync("ngStatus") { [weak self] _ in self?.syncNgStatus() ?? "{\"ok\":false,\"http\":-3}" }
        ext.registerAndroidSync("ngInfo") { [weak self] _ in self?.syncNgInfo() ?? "{\"ngw\":\"0\"}" }
        ext.registerAndroidSync("ngVehicles") { [weak self] _ in self?.syncNgVehicles() ?? "{\"ok\":false,\"http\":-3}" }
        ext.registerAndroidSync("vehRaw") { [weak self] _ in self?.syncVehRaw() ?? "{\"err\":\"还没有原始数据 · 先在首页下拉刷新一次\"}" }
    }

    // MARK: 工具辅助

    private func defaults() -> UserDefaults { UserDefaults.standard }

    private func getStr(_ key: String) -> String {
        defaults().string(forKey: key) ?? ""
    }

    private func pushJs(_ script: String) {
        NotificationCenter.default.post(name: .rstarEvaluateJS, object: script)
    }

    private func emitLoginResult(_ type: String, _ msg: String) {
        let tLit = SecurityGuardPolicy.jsSingleQuoted(type)
        let mLit = SecurityGuardPolicy.jsSingleQuoted(msg)
        // 若携带 ok，则先同步刷新 cfg 热缓存再回调，确保前端 __loginResult 内同步读 Android.cfg() 命中最新数据
        if type == "ok" {
            let cfgLit = SecurityGuardPolicy.jsSingleQuoted(BridgeStore.shared.cfgJson())
            pushJs("try{window.__rstarSyncBridge && window.__rstarSyncBridge('cfg', \(cfgLit));}catch(e){}")
        }
        pushJs("window.__loginResult && window.__loginResult(\(tLit), \(mLit));")
    }

    private func emitGwResult(id: String, dict: [String: Any]) {
        let lit = SecurityGuardPolicy.jsonLiteral(dict)
        let idLit = SecurityGuardPolicy.jsSingleQuoted(id)
        pushJs("window.__gwResult && window.__gwResult(\(idLit), \(lit));")
    }

    private func pushCfgCacheToJs() {
        let cfgLit = SecurityGuardPolicy.jsSingleQuoted(BridgeStore.shared.cfgJson())
        pushJs("try{window.__rstarSyncBridge && window.__rstarSyncBridge('cfg', \(cfgLit));}catch(e){}")
    }

    private static func jsonData(_ obj: Any) -> Data? {
        return try? JSONSerialization.data(withJSONObject: obj, options: [])
    }

    private static func compactJsonString(_ obj: Any) -> String {
        guard let data = jsonData(obj), let s = String(data: data, encoding: .utf8) else { return "{}" }
        return s
    }

    private func appDevSn() -> String {
        let ud = defaults()
        if let s = ud.string(forKey: "appDevSn"), !s.isEmpty { return s }
        // 与 Android 初始序列号形态一致的 16 位随机 hex，生成后本机持久不变
        let hex = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16)).lowercased()
        ud.set(hex, forKey: "appDevSn")
        return hex
    }

    private func isBizSuccessCode(_ any: Any?) -> Bool {
        if let n = any as? NSNumber {
            let v = n.intValue
            return v == 0 || v == 200 || v == 1000
        }
        if let s = any as? String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return t == "0" || t == "200" || t == "1000" || t.lowercased() == "success"
        }
        return false
    }

    private func strOf(_ any: Any?) -> String {
        if let s = any as? String { return s }
        if let n = any as? NSNumber { return n.stringValue }
        return ""
    }

    private func dictOf(_ any: Any?) -> [String: Any]? {
        return any as? [String: Any]
    }

    private func clip(_ s: String, _ maxLen: Int) -> String {
        return s.count <= maxLen ? s : String(s.prefix(maxLen))
    }

    // MARK: HTTP 底层执行（仅限后台队列同步等待，带超时保护）

    private struct HttpReply {
        let status: Int
        let json: [String: Any]?
        let raw: String
    }

    private func performSyncHttp(method: String, urlString: String, headers: [String: String], body: Data?) -> HttpReply {
        guard let url = URL(string: urlString) else {
            return HttpReply(status: -1, json: nil, raw: "{\"ok\":false,\"error\":\"BAD_URL\"}")
        }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20.0)
        req.httpMethod = method.uppercased()
        for (k, v) in headers {
            req.setValue(v, forHTTPHeaderField: k)
        }
        req.httpBody = body

        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 20.0
        cfg.timeoutIntervalForResource = 25.0
        cfg.httpShouldSetCookies = false
        let session = URLSession(configuration: cfg)
        defer { session.finishTasksAndInvalidate() }

        let sem = DispatchSemaphore(value: 0)
        var outStatus = -3
        var outData: Data? = nil
        var outTxCookie = ""
        let isCaGateway = (url.host == "geely-user-api.geely.com")
        let task = session.dataTask(with: req) { data, resp, err in
            if let http = resp as? HTTPURLResponse {
                outStatus = http.statusCode
                if isCaGateway {
                    let c = CaGatewaySigner.extractTxCookie(from: http.allHeaderFields)
                    if !c.isEmpty { outTxCookie = c }
                }
            } else if err != nil {
                outStatus = -2
            }
            outData = data
            sem.signal()
        }
        task.resume()
        _ = sem.wait(timeout: .now() + 26.0)
        if !outTxCookie.isEmpty {
            UserDefaults.standard.set(outTxCookie, forKey: "txCookie")
        }

        let raw = outData.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        let json = outData.flatMap { try? JSONSerialization.jsonObject(with: $0, options: []) } as? [String: Any]
        return HttpReply(status: outStatus, json: json, raw: raw)
    }

    // MARK: CA 网关请求与 `gwValidate`

    @discardableResult
    private func caCall(method: String, path: String, query: String = "", addCaSignHeaders: Bool = true, bodyObj: Any? = nil, tokenOverride: String? = nil) -> HttpReply {
        let bodyData: Data? = bodyObj.flatMap { Self.jsonData($0) }
        let token = tokenOverride ?? getStr("token")
        let headers = CaGatewaySigner.buildHeaders(
            method: method, path: path, query: query, body: bodyData,
            addCaSignHeaders: addCaSignHeaders, appDevSn: appDevSn(), token: token, txCookie: getStr("txCookie")
        )
        let sortedQ = CaGatewaySigner.sortedQueryString(query)
        var urlStr = Self.caHost + path
        if !sortedQ.isEmpty { urlStr += "?" + sortedQ }
        let reply = performSyncHttp(method: method, urlString: urlStr, headers: headers, body: bodyData)
        // 若响应返回了新的 txCookie 则持久化更新
        if let dataObj = dictOf(reply.json?["data"]), let txc = dataObj["txCookie"] as? String, !txc.isEmpty {
            defaults().set(txc, forKey: "txCookie")
        }
        return reply
    }

    private func gwValidate(lotNumber: String, genTime: String, passToken: String, captchaOutput: String) -> (ok: Bool, certifyId: String) {
        // 按规格书 4.3.3：gwValidate 使用带 x-ca 头签名的 POST（addCaSignHeaders = true）
        let body: [String: Any] = [
            "lotNumber": lotNumber,
            "genTime": genTime,
            "passToken": passToken,
            "captchaOutput": captchaOutput,
        ]
        let reply = caCall(method: "POST", path: "/api/v1/security/geeTestV4/validate", query: "", addCaSignHeaders: true, bodyObj: body)
        let dataObj = dictOf(reply.json?["data"])
        let certId = dataObj?["certifyId"] as? String ?? ""
        let codeOk = isBizSuccessCode(reply.json?["code"]) || (reply.json?["code"] as? NSNumber)?.intValue == 200
        return (reply.status >= 200 && reply.status < 300 && codeOk && !certId.isEmpty, certId)
    }

    // MARK: Ngw 请求签名头构造

    /// 读取车辆元数据 `ngMeta`（JSON 字符串持久化在 UserDefaults）与当前 VIN/seriesCode
    private func vehicleMeta() -> (vin: String, seriesCode: String, series: String, brandCode: String, tspPlatform: String, tspHost: String) {
        let ud = defaults()
        var seriesCode = ""
        var brandCode = "GEELY"
        var tspPlatform = "3"
        var tspHost = ""
        if let metaStr = ud.string(forKey: "ngMeta"), !metaStr.isEmpty,
           let d = metaStr.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            seriesCode = obj["seriesCode"] as? String ?? ""
            let bc = obj["brandCode"] as? String ?? ""
            if !bc.isEmpty { brandCode = bc }
            let tp = strOf(obj["tspPlatform"])
            if !tp.isEmpty { tspPlatform = tp }
            let th = obj["tspHost"] as? String ?? ""
            if !th.isEmpty { tspHost = th }
        }
        let fullSeries = (ud.string(forKey: "series") ?? "").isEmpty ? Self.defaultSeries : (ud.string(forKey: "series") ?? Self.defaultSeries)
        if seriesCode.isEmpty {
            if let paren = fullSeries.firstIndex(of: "(") {
                seriesCode = String(fullSeries[..<paren]).trimmingCharacters(in: .whitespaces)
            } else {
                seriesCode = fullSeries.trimmingCharacters(in: .whitespaces)
            }
        }
        if tspHost.isEmpty { tspHost = Self.defaultTspHost }
        return (getStr("vin"), seriesCode.isEmpty ? "FS11-A1" : seriesCode, fullSeries, brandCode, tspPlatform, tspHost)
    }

    private func ngwSignHeaders(method: String, url: String, body: Data?, token: String, withVehicle: Bool) -> [String: Any] {
        let meta = vehicleMeta()
        var h: [String: String] = [
            "x-app-id": "GEELYCNCH001M0001",
            "x-app-version": "3.56.0",
            "x-api-signature-version": "2.1",
            "x-api-signature-nonce": UUID().uuidString.lowercased(),
            "x-platform": "Android",
            "x-sales-platform": "GEELY",
            "x-tenant-id": "GEELY",
            "x-tsp-platform": "3",
            "accept": "application/json; charset=UTF-8",
            "accept-language": "zh_CN",
            "x-timestamp": String(Int64(Date().timeIntervalSince1970 * 1000)),
            "x-device-id": LicenseGuard.shared.deviceId(),
            "x-device-brand": "huawei",
            "x-device-model": "BRA-AL00",
            "x-device-os-version": "Android 12 (API 32)",
            "x-ota-version": "12",
            "Content-Type": "application/json; charset=UTF-8",
        ]
        if !token.isEmpty {
            h["authorization"] = token
        }
        if withVehicle {
            if !meta.vin.isEmpty, let vinEnc = GeelyCrypto.encryptVinCBC(meta.vin) {
                h["x-vehicle-identifier"] = vinEnc
            }
            let sB64 = Data(meta.seriesCode.utf8).base64EncodedString(options: [])
            h["x-vehicle-series"] = sB64
            h["x-vehicle-brand"] = meta.brandCode.isEmpty ? "GEELY" : meta.brandCode
        }
        let sig = NgwSigner.signatureBase64(method: method, url: url, headers: h, body: body)
        h["x-signature"] = sig
        return h
    }

    private func ngwCall(method: String, urlString: String, bodyObj: Any? = nil, tokenOverride: String? = nil, withVehicle: Bool = false) -> HttpReply {
        let bodyData = bodyObj.flatMap { Self.jsonData($0) }
        let token = tokenOverride ?? getStr("ngToken")
        let headersAny = ngwSignHeaders(method: method, url: urlString, body: bodyData, token: token, withVehicle: withVehicle)
        var headers: [String: String] = [:]
        for (k, v) in headersAny { if let s = v as? String { headers[k] = s } }
        return performSyncHttp(method: method, urlString: urlString, headers: headers, body: bodyData)
    }

    // MARK: - FIX8 车辆域接口（严格对齐原版 Ngw.status / ctrlHeaders）与车况规范化

    /// 对齐原版 `Ngw.status` 对 tspHost 的处理：空用默认、无 http 前缀补 https://、去末尾 `/`
    static func normalizeTspHost(_ raw: String) -> String {
        var h = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if h.isEmpty { h = Self.defaultTspHost }
        if !h.hasPrefix("http") { h = "https://" + h }
        while h.hasSuffix("/") { h.removeLast() }
        return h.isEmpty ? Self.defaultTspHost : h
    }

    /// 原版 `signHeaders` + `status`/`ctrlHeaders` 的车辆域请求头：
    /// 不含 x-ota-version，GET 不带 content-type；x-tsp-platform 使用车辆真实 tspPlatform（空才回退 "3"）。
    static func buildVehicleDomainHeaders(method: String, url: String, bodyData: Data?, token: String,
                                          meta: (vin: String, seriesCode: String, series: String, brandCode: String, tspPlatform: String, tspHost: String),
                                          includeContentType: Bool, deviceId: String) -> [String: String] {
        var h: [String: String] = [
            "accept": "application/json; charset=UTF-8",
            "accept-language": "zh_CN",
            "x-api-signature-nonce": UUID().uuidString.lowercased(),
            "x-api-signature-version": "2.1",
            "x-app-id": "GEELYCNCH001M0001",
            "x-app-version": "3.56.0",
            "x-device-brand": "huawei",
            "x-device-id": deviceId,
            "x-device-model": "BRA-AL00",
            "x-device-os-version": "Android 12 (API 32)",
            "x-platform": "Android",
            "x-sales-platform": "GEELY",
            "x-tenant-id": "GEELY",
            "x-timestamp": String(Int64(Date().timeIntervalSince1970 * 1000)),
            "x-tsp-platform": "3",
        ]
        if !token.isEmpty {
            h["authorization"] = token
        }
        if !meta.vin.isEmpty, let vinEnc = GeelyCrypto.encryptVinCBC(meta.vin) {
            h["x-vehicle-identifier"] = vinEnc
        }
        let sc = meta.seriesCode.isEmpty ? "FS11-A1" : meta.seriesCode
        h["x-vehicle-series"] = Data(sc.utf8).base64EncodedString(options: [])
        h["x-vehicle-brand"] = meta.brandCode.isEmpty ? "GEELY" : meta.brandCode
        if !meta.tspPlatform.isEmpty {
            h["x-tsp-platform"] = meta.tspPlatform
        }
        if includeContentType {
            h["content-type"] = "application/json; charset=UTF-8"
        }
        h["x-signature"] = NgwSigner.signatureBase64(method: method, url: url, headers: h, body: bodyData)
        return h
    }

    private func ngwVehicleDomainCall(method: String, urlString: String, bodyObj: Any? = nil,
                                      meta: (vin: String, seriesCode: String, series: String, brandCode: String, tspPlatform: String, tspHost: String)? = nil,
                                      includeContentType: Bool = false) -> HttpReply {
        let m = meta ?? vehicleMeta()
        let bodyData = bodyObj.flatMap { Self.jsonData($0) }
        let headers = Self.buildVehicleDomainHeaders(
            method: method, url: urlString, bodyData: bodyData, token: getStr("ngToken"),
            meta: m, includeContentType: includeContentType, deviceId: LicenseGuard.shared.deviceId()
        )
        return performSyncHttp(method: method, urlString: urlString, headers: headers, body: bodyData)
    }

    /// 对应原版 `Ngw.sv(Object)`
    static func normSv(_ any: Any?) -> String {
        guard let v = any, !(v is NSNull) else { return "" }
        if let s = v as? String { return s == "null" ? "" : s }
        if let n = v as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() {
                return n.boolValue ? "true" : "false"
            }
            return n.stringValue
        }
        return String(describing: v)
    }

    /// 对应原版 `Ngw.putIf(JSONObject, String, Object)`
    static func putIfNonEmpty(_ dict: inout [String: Any], _ key: String, _ val: Any?) {
        if val is [String: Any] || val is [Any] { return }
        if !normSv(val).isEmpty, let v = val {
            dict[key] = v
        }
    }

    static func copyObj(_ obj: [String: Any]?) -> [String: Any] {
        guard let o = obj else { return [:] }
        var out: [String: Any] = [:]
        for (k, v) in o where !(v is NSNull) {
            out[k] = v
        }
        return out
    }

    /// 对应原版 `Ngw.find(Object, String...)`：先查当前层匹配候选键的非容器值，再递归子对象/数组前 5 项
    static func deepFind(_ node: Any?, _ keys: [String]) -> Any? {
        guard let n = node else { return nil }
        if let d = n as? [String: Any] {
            for cand in keys {
                if let v = d[cand], !(v is NSNull), !(v is [String: Any]), !(v is [Any]) {
                    return v
                }
                if let actualKey = d.keys.first(where: { $0.caseInsensitiveCompare(cand) == .orderedSame }),
                   let v = d[actualKey], !(v is NSNull), !(v is [String: Any]), !(v is [Any]) {
                    return v
                }
            }
            for (_, v) in d.sorted(by: { $0.key < $1.key }) {
                if v is [String: Any] || v is [Any] {
                    if let found = deepFind(v, keys) { return found }
                }
            }
            return nil
        }
        if let arr = n as? [Any] {
            for item in arr.prefix(5) {
                if let found = deepFind(item, keys) { return found }
            }
            return nil
        }
        return nil
    }

    static func isVinString(_ s: String) -> Bool {
        if s.count != 17 { return false }
        return s.range(of: "^[A-Za-z0-9]{17}$", options: .regularExpression) != nil
    }

    static func scanVinDict(_ d: [String: Any]) -> String {
        for k in d.keys.sorted() {
            if let s = d[k] as? String, isVinString(s) { return s }
        }
        return ""
    }

    /// 对应原版 `Ngw.findVinHolder(Object)`：递归找到包含 VIN 字段的那个 JSONObject
    static func findVinHolderDict(in node: Any) -> [String: Any]? {
        if let d = node as? [String: Any] {
            for k in d.keys.sorted() where k.lowercased().contains("vin") {
                if let s = d[k] as? String, isVinString(s) { return d }
            }
            if !scanVinDict(d).isEmpty { return d }
            for k in d.keys.sorted() {
                let v = d[k]
                if v is [String: Any] || v is [Any] {
                    if let r = findVinHolderDict(in: v as Any) { return r }
                }
            }
            return nil
        }
        if let arr = node as? [Any] {
            for item in arr {
                if let r = findVinHolderDict(in: item) { return r }
            }
            return nil
        }
        return nil
    }

    static func scanPlateInAny(_ node: Any) -> String {
        let pat = "^[\\u4e00-\\u9fa5][A-Z][A-Z0-9]{5,6}$"
        if let s = node as? String {
            return s.range(of: pat, options: .regularExpression) != nil ? s : ""
        }
        if let d = node as? [String: Any] {
            for k in d.keys.sorted() {
                let r = scanPlateInAny(d[k] as Any)
                if !r.isEmpty { return r }
            }
        } else if let arr = node as? [Any] {
            for item in arr {
                let r = scanPlateInAny(item)
                if !r.isEmpty { return r }
            }
        }
        return ""
    }

    /// 对应原版 `Ngw.pickStr(JSONObject, String...)`
    static func pickMetaStr(_ holder: [String: Any], _ keys: [String]) -> String {
        for k in keys {
            if let raw = holder[k] {
                let s = normSv(raw)
                if !s.isEmpty { return s }
            }
        }
        for k in keys {
            for actual in holder.keys where actual.caseInsensitiveCompare(k) == .orderedSame {
                let s = normSv(holder[actual])
                if !s.isEmpty { return s }
            }
        }
        return ""
    }

    private static func normTy(_ val: Double) -> String {
        guard val > 0 else { return "" }
        var v = val
        if v < 10.0 {
            v = v * 100.0
        } else if v < 50.0 {
            v = v * 10.0
        } else if v >= 10000.0 {
            v = v / 1000.0
        }
        if v >= 100.0 && v <= 420.0 {
            return String(Int64(v.rounded(.toNearestOrAwayFromZero)))
        }
        return ""
    }

    private static func collectLeaf(_ node: Any?, path: String, keyName: String, into out: inout [(String, String, String)], depth: Int) {
        if depth > 6 || out.count > 500 { return }
        if let d = node as? [String: Any] {
            for k in d.keys.sorted() {
                let childPath = path.isEmpty ? k : "\(path).\(k)"
                collectLeaf(d[k], path: childPath, keyName: k, into: &out, depth: depth + 1)
            }
        } else if let arr = node as? [Any] {
            let limit = min(arr.count, 4)
            for i in 0..<limit {
                collectLeaf(arr[i], path: "\(path)[\(i)]", keyName: keyName, into: &out, depth: depth + 1)
            }
        } else {
            let vs = normSv(node)
            if !vs.isEmpty {
                out.append((path, keyName, vs))
            }
        }
    }

    /// 对应原版 `Ngw.tyreFill(JSONObject)`：输出 4 个 `tyreStatus*`（单位 kPa 数值字符串）
    static func tyreFill(_ input: [String: Any]) -> [String: String] {
        var leaves: [(String, String, String)] = []
        collectLeaf(input, path: "", keyName: "", into: &leaves, depth: 0)
        var slots = ["", "", "", ""] // 0 FL, 1 FR, 2 RL, 3 RR
        for (_, keyLowerRaw, valStr) in leaves {
            let keyLower = keyLowerRaw.lowercased()
            if !(keyLower.contains("tyre") || keyLower.contains("tire") || keyLower.contains("tpms")) { continue }
            if keyLower.contains("warn") || keyLower.contains("alarm") || keyLower.contains("temp") || keyLower.contains("unit") || keyLower.contains("threshold") {
                continue
            }
            guard let dv = Double(valStr.trimmingCharacters(in: .whitespaces)) else { continue }
            var idx = -1
            if keyLower.contains("frontleft") || keyLower.contains("front_left") || keyLower.contains("leftfront") {
                idx = 0
            } else if keyLower.contains("frontright") || keyLower.contains("front_right") || keyLower.contains("rightfront") {
                idx = 1
            } else if keyLower.contains("rearleft") || keyLower.contains("rear_left") || keyLower.contains("leftrear") {
                idx = 2
            } else if keyLower.contains("rearright") || keyLower.contains("rear_right") || keyLower.contains("rightrear") {
                idx = 3
            } else if keyLower.hasSuffix("fl") || keyLower.contains("_fl") || keyLower.contains("fl_") {
                idx = 0
            } else if keyLower.hasSuffix("fr") || keyLower.contains("_fr") || keyLower.contains("fr_") {
                idx = 1
            } else if keyLower.hasSuffix("rl") || keyLower.contains("_rl") || keyLower.contains("rl_") {
                idx = 2
            } else if keyLower.hasSuffix("rr") || keyLower.contains("_rr") || keyLower.contains("rr_") {
                idx = 3
            } else if keyLower.contains("driver") {
                idx = keyLower.contains("rear") ? 2 : 0
            } else if keyLower.contains("passenger") {
                idx = keyLower.contains("rear") ? 3 : 1
            }
            if idx >= 0 && idx < 4 && slots[idx].isEmpty {
                let nt = normTy(dv)
                if !nt.isEmpty { slots[idx] = nt }
            }
        }
        if slots.allSatisfy({ $0.isEmpty }) { return [:] }
        return [
            "tyreStatusDriver": slots[0],
            "tyreStatusPassenger": slots[1],
            "tyreStatusDriverRear": slots[2],
            "tyreStatusPassengerRear": slots[3],
        ]
    }

    /// 1:1 移植原版 `Ngw.normalize(JSONObject)`：把扁平车况字段组装为前端需要的 `{vehicleStatus: {basicVehicleStatus, additionalVehicleStatus, updateTime}}`
    static func normalizeVehicleData(_ input: [String: Any]) -> [String: Any] {
        // basicVehicleStatus (v13)
        var basic: [String: Any] = [:]
        putIfNonEmpty(&basic, "distanceToEmpty", deepFind(input, ["combinedDistanceToEmpty", "distanceToEmpty", "range", "evRange", "fuelRange", "remainingRange", "enduranceMileage", "remainingMileage"]))
        putIfNonEmpty(&basic, "speed", deepFind(input, ["speed", "vehicleSpeed", "currentSpeed"]))

        let engVal = normSv(deepFind(input, ["engineStatus", "engineStatusValue"]))
        if !engVal.isEmpty {
            let isOn = (engVal == "2" || engVal.lowercased() == "true")
            basic["engineStatus"] = isOn ? "engine_on" : "engine_off"
        }

        let lat = normSv(deepFind(input, ["latitude", "lat"]))
        let lon = normSv(deepFind(input, ["longitude", "lon", "lng"]))
        if !lat.isEmpty || !lon.isEmpty {
            basic["position"] = ["latitude": lat, "longitude": lon]
        }

        // runningStatus (v8)
        var running = copyObj(input["runningStatus"] as? [String: Any])
        putIfNonEmpty(&running, "fuelLevel", deepFind(input, ["fuelLevel", "fuelLiter", "oilLevel", "fuelVolume"]))
        putIfNonEmpty(&running, "aveFuelConsumption", deepFind(input, ["aveFuelConsumption", "avgFuelConsumption", "averageFuelConsumption", "avgFuel"]))
        putIfNonEmpty(&running, "engineCoolantTemperature", deepFind(input, ["engineCoolantTemperature", "coolantTemperature", "coolantTemp"]))
        putIfNonEmpty(&running, "fuelLevelStatus", deepFind(input, ["fuelLevelStatus", "fuelStatus"]))

        // maintenanceStatus (v3)
        var maint = copyObj(input["maintenanceStatus"] as? [String: Any])
        putIfNonEmpty(&maint, "odometer", deepFind(input, ["odometer", "totalMileage", "mileage", "odo"]))
        putIfNonEmpty(&maint, "distanceToService", deepFind(input, ["distanceToService", "nextServiceDistance", "maintenanceMileage"]))
        let tFill = tyreFill(input)
        for (k, v) in tFill {
            maint[k] = v
        }
        let voltStr = normSv(deepFind(input, ["voltage", "batteryVoltage", "12vVoltage"]))
        if !voltStr.isEmpty {
            var mbs = copyObj(maint["mainBatteryStatus"] as? [String: Any])
            mbs["voltage"] = voltStr
            maint["mainBatteryStatus"] = mbs
        }

        // climateStatus (v4)
        var climate = copyObj(input["climateStatus"] as? [String: Any])
        putIfNonEmpty(&climate, "interiorTemp", deepFind(input, ["interiorTemp", "interiorTemperature", "inTemp", "insideTemp", "cabTemp", "cabinTemp"]))
        putIfNonEmpty(&climate, "exteriorTemp", deepFind(input, ["exteriorTemp", "exteriorTemperature", "outTemp", "outsideTemp", "ambientTemp", "outdoorTemp"]))
        putIfNonEmpty(&climate, "sunroofPos", deepFind(input, ["sunroofPos", "sunroofPosition"]))
        putIfNonEmpty(&climate, "airCleanSts", deepFind(input, ["airCleanSts"]))
        putIfNonEmpty(&climate, "preClimateActive", deepFind(input, ["preClimateActive"]))
        putIfNonEmpty(&climate, "drvHeatSts", deepFind(input, ["drvHeatLv", "drvHeatSts"]))
        putIfNonEmpty(&climate, "passHeatingSts", deepFind(input, ["passHeatLv", "passHeatingSts"]))
        putIfNonEmpty(&climate, "rlHeatingSts", deepFind(input, ["rlHeatLv", "rlHeatingSts"]))
        putIfNonEmpty(&climate, "rrHeatingSts", deepFind(input, ["rrHeatLv", "rrHeatingSts"]))
        putIfNonEmpty(&climate, "drvVentSts", deepFind(input, ["drvVentSts", "drvVentLv"]))
        putIfNonEmpty(&climate, "passVentSts", deepFind(input, ["passVentSts", "passVentLv"]))
        putIfNonEmpty(&climate, "rlVentSts", deepFind(input, ["rlVentSts", "rlVentLv"]))
        putIfNonEmpty(&climate, "rrVentSts", deepFind(input, ["rrVentSts", "rrVentLv"]))

        let winPairs = [
            ("winStatusDriver", "winPosDriver"),
            ("winStatusPassenger", "winPosPassenger"),
            ("winStatusDriverRear", "winPosDriverRear"),
            ("winStatusPassengerRear", "winPosPassengerRear"),
        ]
        for (targetKey, posKey) in winPairs {
            var wv = normSv(deepFind(input, [targetKey]))
            if wv.isEmpty {
                let pv = normSv(deepFind(input, [posKey]))
                if !pv.isEmpty {
                    wv = (pv == "0" || pv == "0.0") ? "2" : "1"
                }
            }
            if !wv.isEmpty {
                climate[targetKey] = wv
            }
        }

        // drivingSafetyStatus (v5)
        var safety = copyObj(input["drivingSafetyStatus"] as? [String: Any])
        let cls = normSv(deepFind(input, ["centralLockingStatus"]))
        if !cls.isEmpty {
            safety["doorLockStatusDriver"] = (cls == "0") ? "0" : "1"
        } else {
            putIfNonEmpty(&safety, "doorLockStatusDriver", deepFind(input, ["doorLockStatusDriver"]))
        }
        putIfNonEmpty(&safety, "trunkOpenStatus", deepFind(input, ["trunkOpenStatus"]))
        putIfNonEmpty(&safety, "trunkLockStatus", deepFind(input, ["trunkLockStatus"]))
        putIfNonEmpty(&safety, "doorOpenStatusDriver", deepFind(input, ["doorOpenStatusDriver"]))
        putIfNonEmpty(&safety, "doorOpenStatusPassenger", deepFind(input, ["doorOpenStatusPassenger"]))
        putIfNonEmpty(&safety, "doorOpenStatusDriverRear", deepFind(input, ["doorOpenStatusDriverRear"]))
        putIfNonEmpty(&safety, "doorOpenStatusPassengerRear", deepFind(input, ["doorOpenStatusPassengerRear"]))
        putIfNonEmpty(&safety, "handBrakeStatus", deepFind(input, ["handBrakeStatus", "parkingBrakeStatus"]))
        putIfNonEmpty(&safety, "electricParkBrakeStatus", deepFind(input, ["electricParkBrakeStatus"]))
        putIfNonEmpty(&safety, "engineHoodOpenStatus", deepFind(input, ["engineHoodOpenStatus"]))

        // additionalVehicleStatus (v6)：先收 input 顶层所有 JSONObject 子对象，再用规范化后的 4 个子状态覆盖
        var add: [String: Any] = [:]
        for (k, v) in input {
            if let sub = v as? [String: Any] {
                add[k] = sub
            }
        }
        if !running.isEmpty { add["runningStatus"] = running }
        if !maint.isEmpty { add["maintenanceStatus"] = maint }
        if !climate.isEmpty { add["climateStatus"] = climate }
        if !safety.isEmpty { add["drivingSafetyStatus"] = safety }

        var vs: [String: Any] = [
            "basicVehicleStatus": basic,
            "additionalVehicleStatus": add,
        ]
        let ut = normSv(deepFind(input, ["updateTime", "lastUpdateTime", "reportTime", "collectTime"]))
        if !ut.isEmpty {
            vs["updateTime"] = ut
        }
        return ["vehicleStatus": vs]
    }

    /// 对应原版 `MainActivity.briefKeys(JSONObject)`
    static func briefKeysSummary(_ d: [String: Any]) -> String {
        var sb = ""
        for k in d.keys.sorted() {
            if sb.count > 200 { break }
            if !sb.isEmpty { sb += "," }
            sb += k
            if let sub = d[k] as? [String: Any] {
                sb += "{"
                for (i, sk) in sub.keys.sorted().prefix(6).enumerated() {
                    if i > 0 { sb += "|" }
                    sb += sk
                }
                sb += "}"
            }
        }
        return String(sb.prefix(400))
    }

    /// 兼容服务器把 `data` 包成 JSON 字符串或整个 body 二次转义的情况
    static func parseDictLenient(_ any: Any?) -> [String: Any]? {
        if let d = any as? [String: Any] { return d }
        if let s = any as? String, !s.isEmpty, let sd = s.data(using: .utf8) {
            let firstObj = try? JSONSerialization.jsonObject(with: sd, options: [])
            if let d = firstObj as? [String: Any] { return d }
            if let innerStr = firstObj as? String, let id2 = innerStr.data(using: .utf8),
               let secondObj = try? JSONSerialization.jsonObject(with: id2, options: []),
               let d2 = secondObj as? [String: Any] {
                return d2
            }
        }
        return nil
    }

    /// 行程分页请求体（原版 Ngw.trips：只有 current/pageSize/startTime/endTime，均为 JSON 数字）
    static func makeTripPageBody(nowMs: Int64, current: Int = 1, pageSize: Int = 20) -> [String: Any] {
        return [
            "current": current,
            "pageSize": pageSize,
            "startTime": nowMs - 2_592_000_000,
            "endTime": nowMs,
        ]
    }

    // MARK: 登录三入口与 pwdChain（严格按规格书 5.1）

    private func argStr(_ args: [Any], _ idx: Int) -> String {
        guard idx < args.count else { return "" }
        if let s = args[idx] as? String { return s }
        return strOf(args[idx])
    }

    private func bridgePwLogin(_ args: [Any]) {
        let account = argStr(args, 0)
        let pwd = argStr(args, 1)
        let ud = defaults()
        ud.set(account, forKey: "pendingPhone")
        ud.set(pwd, forKey: "pendingPwd")
        ud.set("0", forKey: "pendingSms")
        ud.set("1", forKey: "phone_pending") // 仅存标记无需使用
        ud.removeObject(forKey: "phone_pending")
        ud.set(account, forKey: "phone")
        DispatchQueue.main.async {
            CaptchaViewController.presentForLogin()
        }
    }

    private func bridgeSmsSend(_ args: [Any]) {
        let phone = argStr(args, 0)
        let ud = defaults()
        ud.set(phone, forKey: "pendingPhone")
        ud.set("1", forKey: "pendingSms")
        ud.set("-", forKey: "pendingPwd") // "-" 哨兵表示发短信流程（非空，验证后进入 pwdChain）
        DispatchQueue.main.async {
            CaptchaViewController.presentForLogin()
        }
    }

    private func bridgeStartCaptcha(_ args: [Any]) {
        let phone = argStr(args, 0)
        let ud = defaults()
        ud.set(phone, forKey: "pendingPhone")
        ud.set("", forKey: "pendingPwd") // 空串 → 验证成功走 '请使用账号密码登录'
        DispatchQueue.main.async {
            CaptchaViewController.presentForLogin()
        }
    }

    private func bridgeSmsLogin(_ args: [Any]) {
        let phone = argStr(args, 0)
        let code = argStr(args, 1)
        let ud = defaults()
        ud.set(phone, forKey: "pendingPhone")
        ud.set("2", forKey: "pendingSms")
        ud.set(code, forKey: "pendingPwd")
        // 不弹极验，直接后台执行 pwdChain 的 sms == 2 分支
        workQueue.async { [weak self] in
            self?.runPwdChainSmsBranch(sms: 2, phone: phone, pwd: code, certifyId: "")
        }
    }

    /// 极验返回后进入登录主流程（`CaptchaViewController` 回调此方法）
    func handleCaptchaResult(success: Bool, errMessage: String?,
                             lotNumber: String = "", captchaOutput: String = "",
                             passToken: String = "", genTime: String = "") {
        if !success {
            let err = (errMessage?.isEmpty == false) ? (errMessage ?? "验证失败") : "验证失败"
            emitLoginResult("captcha", err)
            return
        }
        let ud = defaults()
        let sms = Int(ud.string(forKey: "pendingSms") ?? "0") ?? 0
        let phone = ud.string(forKey: "pendingPhone") ?? ""
        let pwd = ud.string(forKey: "pendingPwd") ?? ""
        // 5.4 节：pendingPwd 为空串（startCaptcha 场景）→ 如实回调错误
        guard !pwd.isEmpty else {
            emitLoginResult("err", "请使用账号密码登录")
            return
        }
        workQueue.async { [weak self] in
            guard let self = self else { return }
            // sms != 2 先拿极验 4 元组换 certifyId
            let v = self.gwValidate(lotNumber: lotNumber, genTime: genTime, passToken: passToken, captchaOutput: captchaOutput)
            guard v.ok, !v.certifyId.isEmpty else {
                self.emitLoginResult("captcha", "验证失败")
                return
            }
            self.runPwdChainSmsBranch(sms: sms, phone: phone, pwd: pwd, certifyId: v.certifyId)
        }
    }

    private var lastLoginUserId: String = ""

    private func udString(_ key: String) -> String {
        return defaults().string(forKey: key) ?? ""
    }

    private func userIdFromLastLogin(_ fallback: String) -> String? {
        return lastLoginUserId.isEmpty ? nil : lastLoginUserId
    }

    private func udClearTxCookie() {
        defaults().set("", forKey: "txCookie")
    }

    private func runPwdChainSmsBranch(sms: Int, phone: String, pwd: String, certifyId: String) {
        if sms == 1 {
            // 发短信验证码
            let body: [String: Any] = ["mobile": phone, "certifyId": certifyId, "scene": "login"]
            let reply = caCall(method: "POST", path: "/api/v1/message/sendSmsCode", query: "", addCaSignHeaders: true, bodyObj: body)
            if reply.status >= 200 && reply.status < 300, let json = reply.json, isBizSuccessCode(json["code"]) {
                if let dataObj = dictOf(json["data"]), let txc = dataObj["txCookie"] as? String, !txc.isEmpty {
                    defaults().set(txc, forKey: "txCookie")
                }
                emitLoginResult("sms", "已发送")
            } else {
                emitLoginResult("sms", "发送失败：" + clip(reply.raw, 200))
            }
            return
        }

        var accountToken = ""
        lastLoginUserId = ""
        if sms == 0 {
            // 密码登录：先取 RSA 公钥
            let secret = caCall(method: "GET", path: "/api/v1/user/account/secret", query: "scene=login", addCaSignHeaders: true, bodyObj: nil)
            guard secret.status >= 200 && secret.status < 300,
                  let sData = dictOf(secret.json?["data"]),
                  let pubKeyRaw = sData["publicKey"] as? String, !pubKeyRaw.isEmpty else {
                let msg = secret.json?["message"] as? String ?? secret.json?["msg"] as? String ?? "获取密码公钥失败"
                emitLoginResult("err", clip(msg, 120))
                return
            }
            guard let encPwd = GeelyCrypto.rsaEncryptPassword(publicKeyRaw: pubKeyRaw, plainPassword: pwd), !encPwd.isEmpty else {
                emitLoginResult("err", "密码加密失败，请重试")
                return
            }
            let body: [String: Any] = [
                "account": phone,
                "password": encPwd,
                "publicKey": pubKeyRaw,
                "certifyId": certifyId,
            ]
            let login = caCall(method: "POST", path: "/api/v2/userCenter/login/usePassword", query: "", addCaSignHeaders: true, bodyObj: body)
            guard login.status >= 200 && login.status < 300,
                  let json = login.json,
                  let lData = dictOf(json["data"]),
                  let tok = lData["token"] as? String, !tok.isEmpty else {
                let msg = login.json?["message"] as? String ?? login.json?["msg"] as? String ?? "账号或密码不正确"
                emitLoginResult("err", clip(msg, 120).isEmpty ? "账号或密码不正确" : clip(msg, 120))
                return
            }
            accountToken = tok
            lastLoginUserId = (lData["userId"] as? String) ?? ""
        } else {
            // sms == 2：验证码登录
            let body: [String: Any] = ["phone": phone, "identifyCode": pwd]
            let login = caCall(method: "POST", path: "/api/v2/userCenter/login/useCode", query: "", addCaSignHeaders: true, bodyObj: body)
            guard login.status >= 200 && login.status < 300,
                  let json = login.json,
                  let lData = dictOf(json["data"]),
                  let tok = lData["token"] as? String, !tok.isEmpty else {
                let msg = login.json?["message"] as? String ?? login.json?["msg"] as? String ?? "验证码错误或已过期"
                emitLoginResult("err", clip(msg, 120))
                return
            }
            accountToken = tok
            lastLoginUserId = (lData["userId"] as? String) ?? ""
        }

        // 登录成功公共收尾（严格按原版 MainActivity.pwdChain 2542~2570 顺序）
        // 1) 原版在调 /auth/accessCode 前清空 txCookie（smali 5473: txCookie = ""），避免 usePassword 会话 Cookie 干扰 accessCode 签发
        udClearTxCookie()

        // 2) 原版 /auth/accessCode 使用 caCall("GET", "/auth/accessCode?clientId=...", null, false, accountToken)，即 p4=false
        let acReply = caCall(method: "GET", path: "/auth/accessCode", query: "clientId=\(Self.clientId)", addCaSignHeaders: false, bodyObj: nil, tokenOverride: accountToken)

        // 3) 原版先判 data 为 String（直接就是 accessCode），再判 data 为 JSONObject 取 accessCode
        var accessCode = ""
        if let s = acReply.json?["data"] as? String, !s.isEmpty {
            accessCode = s
        } else if let acData = dictOf(acReply.json?["data"]), let s = acData["accessCode"] as? String, !s.isEmpty {
            accessCode = s
        } else if let s = acReply.json?["accessCode"] as? String, !s.isEmpty {
            accessCode = s
        }
        if accessCode.isEmpty {
            let serverMsg = (acReply.json?["message"] as? String) ?? (acReply.json?["msg"] as? String) ?? ""
            let codeStr: String = {
                if let n = acReply.json?["code"] as? NSNumber { return "\(n.intValue)" }
                if let s = acReply.json?["code"] as? String { return s }
                return ""
            }()
            var detail = "HTTP \(acReply.status)"
            if !codeStr.isEmpty { detail += " code=\(codeStr)" }
            if !serverMsg.isEmpty { detail += " " + serverMsg }
            if serverMsg.isEmpty && codeStr.isEmpty { detail += " " + clip(acReply.raw, 60) }
            emitLoginResult("err", clip("获取车云凭证失败（\(detail)）", 120))
            return
        }

        // 4) 原版 Ngw.getToken(accountToken, accessCode, devId)：signHeaders(accountToken, devId) 将 authorization=accountToken 参与签名
        let tokenReply = ngwCall(method: "POST", urlString: Self.tokenExchangeURL,
                                bodyObj: ["authCode": accessCode, "identityType": "1"], tokenOverride: accountToken, withVehicle: false)
        guard let tData = dictOf(tokenReply.json?["data"]),
              let ngToken = tData["accessToken"] as? String, !ngToken.isEmpty else {
            let tMsg = (tokenReply.json?["message"] as? String) ?? (tokenReply.json?["msg"] as? String) ?? clip(tokenReply.raw, 60)
            emitLoginResult("err", clip("连接车云网关失败（HTTP \(tokenReply.status) \(tMsg)）", 120))
            return
        }

        // 5) 原版持久化键序与取值（token/ngToken 均存换出的 JWT，accToken 存账号 token）
        var userId = udString("userId")
        if let lDataU = userIdFromLastLogin(userId), !lDataU.isEmpty { userId = lDataU }
        let ud = defaults()
        ud.set(ngToken, forKey: "token")
        ud.set(ngToken, forKey: "ngToken")
        ud.set("1", forKey: "ngw")
        ud.set("0", forKey: "oldOk")
        if !userId.isEmpty { ud.set(userId, forKey: "userId") }
        ud.set(accountToken, forKey: "accToken")
        ud.set("密码登录取凭证成功", forKey: "ngLog")
        ud.set("", forKey: "ngRaw")
        ud.set("", forKey: "demo")
        ud.set(phone, forKey: "phone")
        ud.set("1276520006489870336", forKey: "clientId")
        ud.synchronize()

        // 6) 原版回调 window.__loginResult('ok', userId + '|')
        emitLoginResult("ok", userId + "|")

        // 后台拉一次车辆列表填充 VIN 与车型配置（失败不阻塞登录成功结果）
        _ = fetchAndPersistVehicles()
    }

    // MARK: 车辆列表拉取与持久化（favorite-vehicles）

    @discardableResult
    func fetchAndPersistVehicles() -> [String: Any]? {
        let reply = ngwCall(method: "GET", urlString: Self.favoriteVehiclesURL, withVehicle: false)
        // 收藏车辆列表响应可能是数组或 {data: [...]} 或 {data: {list: [...]}}
        var list: [[String: Any]] = []
        if let dataObj = dictOf(reply.json?["data"]) {
            if let arr = dataObj["list"] as? [[String: Any]] { list = arr }
            else if let arr = dataObj["records"] as? [[String: Any]] { list = arr }
        } else if let arr = reply.json?["data"] as? [[String: Any]] {
            list = arr
        }
        if list.isEmpty, let rawData = reply.raw.data(using: .utf8) {
            let parsedAny = try? JSONSerialization.jsonObject(with: rawData)
            if let arr = parsedAny as? [[String: Any]] {
                list = arr
            } else if let pd = parsedAny as? [String: Any] {
                if let arr = pd["data"] as? [[String: Any]] { list = arr }
                else if let dd = pd["data"] as? [String: Any], let arr = dd["list"] as? [[String: Any]] { list = arr }
            }
        }

        guard reply.status >= 200 && reply.status < 300, !list.isEmpty else { return nil }

        let ud = defaults()
        let curVin = getStr("vin")
        let chosen: [String: Any]
        if !curVin.isEmpty, let match = list.first(where: { ($0["vin"] as? String ?? "") == curVin }) {
            chosen = match
        } else {
            chosen = list[0]
        }

        // 对齐原版 metaFrom：优先在整棵 JSON 树中定位含 VIN 的车辆对象 holder，再用候选键列表提取元数据
        var rootObj: Any = reply.json ?? chosen
        if let rawData = reply.raw.data(using: .utf8), let p = try? JSONSerialization.jsonObject(with: rawData) {
            rootObj = p
        }
        var mergedHolder = Self.findVinHolderDict(in: rootObj) ?? chosen
        for (k, v) in chosen where mergedHolder[k] == nil {
            mergedHolder[k] = v
        }
        let holder = mergedHolder

        func pick(_ keys: [String]) -> String {
            let s = Self.pickMetaStr(holder, keys)
            if !s.isEmpty { return s }
            for k in keys {
                if let st = chosen[k] as? String, !st.isEmpty { return st }
                if let n = chosen[k] as? NSNumber { return n.stringValue }
            }
            return ""
        }

        let scanVin = Self.scanVinDict(holder)
        let vin = !scanVin.isEmpty ? scanVin : pick(["vin", "vinCode", "vehicleVin", "carVin"])
        let platePicked = pick(["plateNo", "licensePlate", "plateNumber", "vehiclePlate", "plateCode", "carPlate", "plate", "plateNoShow"])
        let plate = platePicked.isEmpty ? Self.scanPlateInAny(rootObj) : platePicked
        let seriesRaw = pick(["series", "seriesName"])
        let modelName = pick(["modelName", "seriesName", "seriesNameVs"])
        let scPick = pick(["seriesCode", "seriesCodeVs", "modelCode", "series", "appinnerCode", "appInnerCode", "vehicleSeries"])
        let seriesCode: String = {
            let src = scPick.isEmpty ? (seriesRaw.isEmpty ? modelName : seriesRaw) : scPick
            let base = src.contains("(") ? String(src.split(separator: "(").first ?? Substring(src)) : src
            let t = base.trimmingCharacters(in: .whitespaces)
            return t.isEmpty ? "FS11-A1" : t
        }()
        let seriesFull: String = {
            if !seriesRaw.isEmpty { return seriesRaw }
            let exist = getStr("series")
            if !exist.isEmpty && exist != Self.defaultSeries { return exist }
            if !modelName.isEmpty { return modelName }
            return exist.isEmpty ? Self.defaultSeries : exist
        }()
        let brandCodePick = pick(["brandCode", "vehicleBrand", "brand"])
        let brandCode = brandCodePick.isEmpty ? "GEELY" : brandCodePick
        let tspPlatformRaw = pick(["tspPlatform", "tsp"])
        let tspPlatform = tspPlatformRaw.isEmpty ? "3" : tspPlatformRaw
        let tspHostRaw = pick(["tspHost", "tspDomain"])
        let tspHost = tspHostRaw.isEmpty ? Self.defaultTspHost : tspHostRaw
        let modelCode = pick(["modelCode", "appinnerCode", "appinnerCodeVs"])
        let colorName = pick(["colorName", "color", "exteriorColor", "bodyColor"])
        let colorCode = pick(["colorCode"])
        let engineType = pick(["engineType"])

        if !vin.isEmpty { ud.set(vin, forKey: "vin") }
        if !plate.isEmpty { ud.set(plate, forKey: "plate") }
        ud.set(seriesFull, forKey: "series")
        if !modelName.isEmpty { ud.set(modelName, forKey: "vehModel") }
        if !modelCode.isEmpty { ud.set(modelCode, forKey: "vehModelCode") }
        if !colorName.isEmpty { ud.set(colorName, forKey: "vehColor") }
        if !colorCode.isEmpty { ud.set(colorCode, forKey: "vehColorCode") }
        if !engineType.isEmpty { ud.set(engineType, forKey: "vehEngine") }

        let meta: [String: Any] = [
            "vin": vin,
            "seriesCode": seriesCode,
            "series": seriesFull,
            "brandCode": brandCode,
            "tspPlatform": tspPlatform,
            "tspHost": tspHost,
            "modelName": modelName,
            "modelCode": modelCode,
        ]
        ud.set(Self.compactJsonString(meta), forKey: "ngMeta")

        ud.set(Self.compactJsonString(reply.json ?? ["data": list]), forKey: "ng_vehicles_cache")
        writeVehRawAll(vehiclesJson: reply.raw, statusJson: ud.string(forKey: "ngRaw") ?? "")
        pushCfgCacheToJs()

        return [
            "vin": vin, "plate": plate, "series": seriesFull, "seriesCode": seriesCode,
            "brandCode": brandCode, "tspPlatform": tspPlatform, "tspHost": tspHost,
            "modelName": modelName, "modelCode": modelCode, "colorName": colorName,
            "colorCode": colorCode, "engineType": engineType,
        ]
    }

    // MARK: ngRefresh（拉取车况并回调 `__gwResult('status', ...)`）

    func ngRefresh() {
        workQueue.async { [weak self] in
            self?.performNgRefresh()
        }
    }

    private func performNgRefresh() {
        // 授权门禁：未激活时返回 d.code = NOT_LICENSED 触发前端 `licOpenDlg('NOT_LICENSED')` 卡密激活框
        guard LicenseGuard.shared.requireFeat("status") else {
            emitGwResult(id: "status", dict: [
                "ok": true, "http": 200,
                "data": ["code": "NOT_LICENSED", "err": "NOT_LICENSED", "message": "当前功能需要激活授权"],
            ])
            return
        }

        let token = getStr("ngToken")
        guard !token.isEmpty else {
            emitGwResult(id: "status", dict: [
                "ok": false, "http": 401, "error": "未登录车云",
                "data": ["code": "1402", "message": "未登录车云"],
            ] as [String: Any])
            return
        }

        // 对齐原版 Bridge$4：每次刷新先拉车辆档案刷新 ngMeta（失败不阻断，用本地已持久化元数据兜底）
        _ = fetchAndPersistVehicles()
        let meta = vehicleMeta()
        guard !meta.vin.isEmpty else {
            emitGwResult(id: "status", dict: [
                "ok": true, "http": 200,
                "data": ["code": "NO_VIN", "message": "未绑定车辆"],
            ] as [String: Any])
            return
        }

        let host = Self.normalizeTspHost(meta.tspHost)
        let url = "\(host)/ms-vehicle-status/api/v2.0/vehicle/status/latest?latest=&target=new"
        let reply = ngwVehicleDomainCall(method: "GET", urlString: url, meta: meta, includeContentType: false)

        let bodyJson = reply.json ?? Self.parseDictLenient(reply.raw)
        let codeVal: Any = bodyJson?["code"] ?? ""
        let codeStr = Self.normSv(codeVal)
        let msg = Self.normSv(bodyJson?["message"] ?? bodyJson?["msg"])
        let rawDataVal = bodyJson?["data"]
        let dataDict = Self.parseDictLenient(rawDataVal)
        let isHttp2xx = reply.status >= 200 && reply.status < 300
        let okFlag = isHttp2xx && (dataDict != nil) && (codeStr == "1000" || codeStr == "0" || codeStr == "200")

        let ud = defaults()
        let ngMetaStr = ud.string(forKey: "ngMeta") ?? "{}"
        ud.set(String(reply.raw.prefix(4000)), forKey: "ngRaw")
        ud.set(reply.raw, forKey: "ngLastStatusRaw")

        if okFlag, let dataObj = dataDict {
            let norm = Self.normalizeVehicleData(dataObj)
            var tyreN = 0
            if let vs = dictOf(norm["vehicleStatus"]),
               let add = dictOf(vs["additionalVehicleStatus"]),
               let maint = dictOf(add["maintenanceStatus"]) {
                for k in ["tyreStatusDriver", "tyreStatusPassenger", "tyreStatusDriverRear", "tyreStatusPassengerRear"] {
                    if let v = maint[k], !(v is NSNull), !Self.normSv(v).isEmpty { tyreN += 1 }
                }
            }
            let ngDiagStr = "车况 \(reply.status) · code \(codeStr) · 胎压 \(tyreN)/4 · series \(meta.seriesCode) / tsp \(meta.tspPlatform) · 正常"
            let ngKeysStr = Self.briefKeysSummary(dataObj)
            ud.set(ngDiagStr, forKey: "ngDiag")
            ud.set(ngKeysStr, forKey: "ngKeys")
            ud.set(Self.compactJsonString(["code": "1000", "data": norm]), forKey: "ng_status_cache")
            writeVehRawAll(vehiclesJson: ud.string(forKey: "ng_vehicles_cache") ?? "[]", statusJson: reply.raw)
            udSync()
            pushCfgCacheToJs()

            emitGwResult(id: "status", dict: [
                "ok": true,
                "http": reply.status,
                "_ng": 1,
                "data": [
                    "code": "1000",
                    "data": norm,
                    "message": msg.isEmpty ? "success" : msg,
                ] as [String: Any],
                "ngHttp": reply.status,
                "ngCode": codeStr.isEmpty ? "1000" : codeStr,
                "ngVeh": meta.vin,
                "ngMeta": ngMetaStr,
                "ngDiag": ngDiagStr,
                "ngKeys": ngKeysStr,
                "ngRaw": String(reply.raw.prefix(2000)),
                "tyreN": tyreN,
            ] as [String: Any])
        } else {
            let isAuthFail = (codeStr == "1402" || reply.status == 401 || reply.status == 403)
            let errShort: String = {
                if !msg.isEmpty { return String(msg.prefix(60)) }
                if !codeStr.isEmpty { return "code \(codeStr)" }
                return reply.status > 0 ? "HTTP \(reply.status)" : "网络没连上"
            }()
            let ngDiagStr = "车况 HTTP \(reply.status) · code \(codeStr.isEmpty ? "-" : codeStr) · \(msg.isEmpty ? errShort : msg)"
            ud.set(ngDiagStr, forKey: "ngDiag")
            udSync()
            pushCfgCacheToJs()

            // 注意：ok:false 时绝不带 _ng，避免前端 5574 行触发无限自动重试
            emitGwResult(id: "status", dict: [
                "ok": false,
                "http": reply.status,
                "ngHttp": reply.status,
                "ngCode": codeStr,
                "ngVeh": meta.vin,
                "ngMeta": ngMetaStr,
                "ngDiag": ngDiagStr,
                "error": errShort,
                "data": [
                    "code": isAuthFail ? "1402" : (codeStr.isEmpty ? "-1" : codeStr),
                    "message": msg.isEmpty ? errShort : msg,
                ],
            ] as [String: Any])
        }
    }

    private func udSync() {
        defaults().synchronize()
    }

    /// 用于同步桥短时拉取的并发队列（避免排在串行 `workQueue` 其他网络请求之后导致超时）
    private let syncFetchQueue = DispatchQueue(label: "com.rstar.geely.ngw.syncfetch", qos: .userInitiated, attributes: .concurrent)

    private func writeVehRawAll(vehiclesJson: String, statusJson: String) {
        let obj: [String: Any] = ["vehicles": vehiclesJson, "status": statusJson]
        defaults().set(Self.compactJsonString(obj), forKey: "vehRawAll")
    }

    // MARK: ngCtrl（远程控车，二道防线 `LicenseGuard.isCtrlAllowed()`）

    private func bridgeNgCtrl(_ args: [Any]) {
        let serviceId = argStr(args, 0)
        let command = argStr(args, 1)
        let paramsJson = argStr(args, 2)
        var dur: Int = 0
        if let n = args.count > 3 ? args[3] as? NSNumber : nil { dur = n.intValue }
        else if let s = args.count > 3 ? args[3] as? String : nil { dur = Int(Double(s) ?? 0) }

        workQueue.async { [weak self] in
            self?.performNgCtrl(serviceId: serviceId, command: command, paramsJson: paramsJson, dur: dur)
        }
    }

    private func performNgCtrl(serviceId: String, command: String, paramsJson: String, dur: Int) {
        // 二道防线：强制校验控车权限（plan 明确要求 `LicenseGuard.isCtrlAllowed()`）
        guard LicenseGuard.shared.isCtrlAllowed() else {
            emitGwResult(id: "ctrl", dict: [
                "ok": false,
                "code": "NOT_LICENSED",
                "err": "NOT_LICENSED",
                "msg": "当前功能需要激活授权",
                "desc": "当前功能需要激活授权",
                "http": 403,
            ])
            return
        }

        let vin = vehicleMeta().vin
        guard !serviceId.isEmpty, !command.isEmpty, GeelyCrypto.isValidVin(vin) else {
            emitGwResult(id: "ctrl", dict: [
                "ok": false, "code": "-1", "msg": "车辆信息无效或未登录", "desc": "车辆信息无效或未登录", "http": -1,
            ])
            return
        }

        guard !getStr("ngToken").isEmpty else {
            emitGwResult(id: "ctrl", dict: [
                "ok": false, "code": "1402", "msg": "车云令牌无效，请重新登录", "desc": "车云令牌无效，请重新登录", "http": 401,
            ])
            return
        }

        // 把 paramsJson（JSON 数组字符串）解析为数组原样嵌入 setting.serviceParameters，不改动业务参数
        var serviceParams: [Any] = []
        if !paramsJson.isEmpty, let pData = paramsJson.data(using: .utf8),
           let arr = try? JSONSerialization.jsonObject(with: pData) as? [Any] {
            serviceParams = arr
        }

        var setting: [String: Any] = ["serviceParameters": serviceParams]
        if dur > 0 {
            setting["operationScheduling"] = ["duration": dur]
        }
        let body: [String: Any] = [
            "serviceId": serviceId,
            "command": command,
            "setting": setting,
        ]

        let meta = vehicleMeta()
        let host = meta.tspHost.isEmpty ? Self.defaultTspHost : meta.tspHost
        let url = "\(host)/ms-remote-control/api/v1.0/remoteControl/control"
        let reply = ngwCall(method: "POST", urlString: url, bodyObj: body, withVehicle: true)

        let codeStr = strOf(reply.json?["code"])
        let msg = (reply.json?["message"] as? String) ?? (reply.json?["msg"] as? String) ?? ""
        let dataObj = dictOf(reply.json?["data"])
        let bizOk = reply.status >= 200 && reply.status < 300 && isBizSuccessCode(reply.json?["code"])

        // 组装前端 `id === 'ctrl'` 分支直接读取的平铺字段：ok/code/desc/msg/status/http
        var resDict: [String: Any] = [
            "ok": bizOk,
            "http": reply.status,
            "code": codeStr.isEmpty ? (bizOk ? "0" : "\(reply.status)") : codeStr,
            "msg": msg,
            "desc": msg,
        ]
        // data 内若含 status 则原样透传（status === 1 前端判定执行成功）；否则业务 ok 时给 status = 1 使提示成功
        if let st = dataObj?["status"] {
            resDict["status"] = st
        } else if let dStatus = reply.json?["status"] {
            resDict["status"] = dStatus
        } else if bizOk {
            resDict["status"] = 1
        }
        if !bizOk && msg.isEmpty {
            resDict["msg"] = "HTTP \(reply.status)"
            resDict["desc"] = "HTTP \(reply.status)"
        }
        emitGwResult(id: "ctrl", dict: resDict)
    }

    // MARK: 行程列表与轨迹（`ngTrips` / `ngTripReq`）

    func ngTrips() {
        workQueue.async { [weak self] in
            self?.performNgTrips()
        }
    }

    private func performNgTrips() {
        guard LicenseGuard.shared.requireFeat("trip") else {
            emitGwResult(id: "trip", dict: [
                "ok": true, "http": 200,
                "data": ["code": "NOT_LICENSED", "message": "当前功能需要激活授权"],
            ])
            return
        }

        let meta = vehicleMeta()
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let bodyDict = Self.makeTripPageBody(nowMs: nowMs, current: 1, pageSize: 20)

        // 对齐原版 Ngw.trips + Bridge$6：body 只含 4 个数字字段，ctrlHeaders + content-type，首个 code=="0" 立即返回
        var lastStatus = -3
        var lastReason = ""
        for host in Self.tripHosts {
            let url = "\(host)/ms-vehicle-trail/api/v1.0/journalLog/trip/listForPage"
            let reply = ngwVehicleDomainCall(method: "POST", urlString: url, bodyObj: bodyDict, meta: meta, includeContentType: true)
            lastStatus = reply.status
            let codeStr = Self.normSv(reply.json?["code"])
            let isHttp2xx = reply.status >= 200 && reply.status < 300
            if isHttp2xx, codeStr == "0" || codeStr == "1000" {
                let dataObj: Any = reply.json?["data"] ?? [:]
                emitGwResult(id: "trip", dict: [
                    "ok": true,
                    "http": reply.status,
                    "_ng": 1,
                    "data": [
                        "code": "1000",
                        "data": dataObj,
                        "message": reply.json?["message"] as? String ?? "",
                    ] as [String: Any],
                ] as [String: Any])
                return
            }
            if isHttp2xx {
                lastReason = "code \(codeStr.isEmpty ? "-" : codeStr)"
            } else {
                lastReason = "HTTP \(reply.status)"
            }
        }

        // 原版 Bridge$6 失败时 out 不含 data（前端显示「暂无新行程」而非报错），同时记录诊断到 ngLog 便于排查
        defaults().set("行程同步失败 · \(lastReason)", forKey: "ngTripLastError")
        emitGwResult(id: "trip", dict: [
            "ok": false,
            "http": lastStatus,
            "_ng": 1,
            "msg": lastReason.isEmpty ? "暂无新行程" : lastReason,
        ] as [String: Any])
    }

    private func bridgeNgTripReq(_ args: [Any]) {
        // 轨迹查询（对应 Android TrackTask：startTime/endTime/vin 或 id 参数）；门禁 requireFeat("trip")
        guard LicenseGuard.shared.requireFeat("trip") else { return }
        let a0 = argStr(args, 0), a1 = argStr(args, 1), a2 = argStr(args, 2)
        workQueue.async { [weak self] in
            guard let self = self else { return }
            let vin = a2.isEmpty ? vehicleMeta().vin : a2
            for host in Self.tripHosts {
                let url = "\(host)/ms-vehicle-trail/api/v1.0/journalLog/trip/point/list"
                let reply = self.ngwCall(method: "POST", urlString: url, bodyObj: ["id": a0, "tripId": a0, "startTime": a1, "endTime": a2, "vin": vin] as [String: Any], withVehicle: true)
                if reply.status >= 200 && reply.status < 300, let json = reply.json {
                    self.emitGwResult(id: "track", dict: [
                        "ok": true, "http": reply.status,
                        "data": json["data"] ?? json,
                    ])
                    return
                }
            }
            self.emitGwResult(id: "track", dict: ["ok": false, "http": -3, "data": [:]])
        }
    }

    // MARK: logoutClear 网络钩子（由 BridgeStore.logoutClear 调用，切勿回调 BridgeStore.logoutClear 防死循环）

    func cleanupNetworkSession() {
        let ud = defaults()
        // BridgeStore 已清 19 个会话键；这里清理云控附加缓存与标记（不触碰 rstar_lic Keychain）
        ud.set("", forKey: "ngToken")
        ud.set("0", forKey: "ngw")
        ud.set("1", forKey: "oldOk")
        ud.removeObject(forKey: "ngMeta")
        ud.removeObject(forKey: "ng_status_cache")
        ud.removeObject(forKey: "ng_vehicles_cache")
        ud.set("", forKey: "ngRaw")
        pushCfgCacheToJs()
    }

    // MARK: 同步桥实现（`ngStatus` / `ngInfo` / `ngVehicles` / `vehRaw`，含 requireFeat 门禁）

    private func syncNgStatus() -> String {
        // 1:1 对应 `MainActivity$Bridge.ngStatus`：requireFeat("status") 门禁 → 后台拉取并限时等待，返回 wrap(http, raw, ok) 字符串
        guard LicenseGuard.shared.requireFeat("status") else {
            return LicenseGuard.shared.denyFeat("status")
        }
        let meta = vehicleMeta()
        guard !getStr("ngToken").isEmpty, !meta.vin.isEmpty else {
            return "{\"ok\":false,\"http\":-3}"
        }
        let sem = DispatchSemaphore(value: 0)
        var resultRaw = ""
        syncFetchQueue.async { [weak self] in
            guard let self = self else { sem.signal(); return }
            let host = Self.normalizeTspHost(meta.tspHost)
            let url = "\(host)/ms-vehicle-status/api/v2.0/vehicle/status/latest?latest=&target=new"
            let reply = self.ngwVehicleDomainCall(method: "GET", urlString: url, meta: meta, includeContentType: false)
            let wrapper = Self.compactJsonString([
                "http": reply.status,
                "raw": String(reply.raw.replacingOccurrences(of: "\n", with: " ").prefix(4000)),
                "ok": reply.status >= 200 && reply.status < 300,
            ])
            self.defaults().set(String(wrapper.prefix(4000)), forKey: "ngRaw")
            if reply.status >= 200 && reply.status < 300 {
                let bodyJson = reply.json ?? Self.parseDictLenient(reply.raw)
                let codeStr = Self.normSv(bodyJson?["code"] ?? "")
                if let dataObj = Self.parseDictLenient(bodyJson?["data"]),
                   (codeStr == "1000" || codeStr == "0" || codeStr == "200") {
                    let norm = Self.normalizeVehicleData(dataObj)
                    self.defaults().set(Self.compactJsonString(["code": "1000", "data": norm]), forKey: "ng_status_cache")
                    self.defaults().set(reply.raw, forKey: "ngLastStatusRaw")
                }
            }
            resultRaw = wrapper
            sem.signal()
        }
        _ = sem.wait(timeout: .now() + 22.0)
        return resultRaw.isEmpty ? "{\"ok\":false,\"http\":-3}" : resultRaw
    }

    private func syncNgInfo() -> String {
        // 1:1 对应 `MainActivity$Bridge.ngInfo`：精确 3 键 {"ngw","log","hasToken"}，异常兜底 {"ngw":"0"}
        guard LicenseGuard.shared.requireFeat("status") else {
            return LicenseGuard.shared.denyFeat("status")
        }
        let ud = defaults()
        let ngwVal = ud.string(forKey: "ngw") ?? "0"
        let obj: [String: Any] = [
            "ngw": ngwVal.isEmpty ? "0" : ngwVal,
            "log": ud.string(forKey: "ngLog") ?? "",
            "hasToken": getStr("ngToken").isEmpty ? 0 : 1,
        ]
        return SecurityGuardPolicy.jsonString(obj, fallback: "{\"ngw\":\"0\"}")
    }

    private func syncNgVehicles() -> String {
        // 1:1 对应 `MainActivity$Bridge.ngVehicles`：后台请求 favorite-vehicles 并限时返回原始响应 JSON，失败回退 {"ok":false,"http":-3}
        let sem = DispatchSemaphore(value: 0)
        var resultRaw = ""
        syncFetchQueue.async { [weak self] in
            guard let self = self else { sem.signal(); return }
            let reply = self.ngwCall(method: "GET", urlString: Self.favoriteVehiclesURL, withVehicle: false)
            if reply.status >= 200 && reply.status < 300 && !reply.raw.isEmpty {
                self.defaults().set(reply.raw, forKey: "ng_vehicles_cache")
                self.defaults().set(reply.raw, forKey: "ngVehiclesRaw")
                resultRaw = reply.raw
            }
            sem.signal()
        }
        _ = sem.wait(timeout: .now() + 15.0)
        if resultRaw.isEmpty {
            let cached = defaults().string(forKey: "ng_vehicles_cache") ?? ""
            return cached.isEmpty ? "{\"ok\":false,\"http\":-3}" : cached
        }
        return resultRaw
    }

    private func syncVehRaw() -> String {
        let raw = defaults().string(forKey: "vehRawAll") ?? ""
        return raw.isEmpty ? "{\"err\":\"还没有原始数据 · 先在首页下拉刷新一次\"}" : raw
    }
}
