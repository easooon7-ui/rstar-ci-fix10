import Foundation
import CryptoKit
import CommonCrypto
import Security

// MARK: - 数字钥匙设备证书与本地物料存储（对应 `DkCert`）

/// 设备证书 P-256 密钥对、CSR 构建、证书 PEM 缓存与 160 行 trace 日志。
/// 4 个沙盒文件（位于 `Application Support/DK/`）与 Android 同名：
/// `dk_key.der`（PKCS#8 DER）、`dk_pub.der`（X.509 SPKI DER）、`dk_cert.pem`、`dk_owner.txt`。
final class DkCertStore {
    static let shared = DkCertStore()

    static let maxTraceLines = 0xa0 // 160 行
    static let keyFileName = "dk_key.der"
    static let pubFileName = "dk_pub.der"
    static let certFileName = "dk_cert.pem"
    static let ownerFileName = "dk_owner.txt"
    private static let keychainAccount = "dk_p256_private_scalar"
    private static let keychainService = "com.rstar.digitalkey.cert"

    private let lock = NSLock()
    private var cachedKey: P256.Signing.PrivateKey?

    private init() {}

    var directoryURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("DK", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    func fileURL(_ name: String) -> URL {
        directoryURL.appendingPathComponent(name, isDirectory: false)
    }

    private func readTextFile(_ name: String) -> String {
        guard let data = try? Data(contentsOf: fileURL(name)) else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }

    private func writeTextFile(_ name: String, _ text: String) {
        try? text.data(using: .utf8)?.write(to: fileURL(name), options: .atomic)
    }

    // MARK: Keychain 私钥原始 32B 存储（kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly）

    private func kcSavePrivateScalar(_ data: Data) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keychainService,
            kSecAttrAccount as String: Self.keychainAccount,
        ]
        SecItemDelete(query as CFDictionary)
        var attrs = query
        attrs[kSecValueData as String] = data
        attrs[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(attrs as CFDictionary, nil)
    }

    private func kcLoadPrivateScalar() -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keychainService,
            kSecAttrAccount as String: Self.keychainAccount,
            kSecReturnData as String: true,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let d = result as? Data, d.count == 32 else { return nil }
        return d
    }

    private func kcDeletePrivateScalar() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keychainService,
            kSecAttrAccount as String: Self.keychainAccount,
        ]
        SecItemDelete(query as CFDictionary)
    }

    // MARK: 密钥对生成与恢复

    func currentPrivateKey() -> P256.Signing.PrivateKey? {
        lock.lock()
        defer { lock.unlock() }
        if let k = cachedKey { return k }
        // 1. 优先 Keychain 恢复 32B raw scalar
        if let raw = kcLoadPrivateScalar(), let k = try? P256.Signing.PrivateKey(rawRepresentation: raw) {
            cachedKey = k
            return k
        }
        // 2. 从沙盒 dk_key.der（PKCS#8 DER）尾部提取 32B 私钥标量并与 dk_pub.der 校验匹配
        if let der = try? Data(contentsOf: fileURL(Self.keyFileName)), der.count >= 40 {
            let tail32 = der.suffix(32)
            if let k = try? P256.Signing.PrivateKey(rawRepresentation: tail32) {
                let pubDerOnDisk = (try? Data(contentsOf: fileURL(Self.pubFileName))) ?? Data()
                if pubDerOnDisk.isEmpty || pubDerOnDisk == k.publicKey.derRepresentation {
                    cachedKey = k
                    kcSavePrivateScalar(k.rawRepresentation)
                    return k
                }
            }
        }
        return nil
    }

    @discardableResult
    func ensureKeyPair() -> P256.Signing.PrivateKey {
        if let existing = currentPrivateKey() { return existing }
        return regenerateKeyPair()
    }

    @discardableResult
    func regenerateKeyPair() -> P256.Signing.PrivateKey {
        let key = P256.Signing.PrivateKey()
        cachedKey = key
        kcSavePrivateScalar(key.rawRepresentation)
        try? key.derRepresentation.write(to: fileURL(Self.keyFileName), options: .atomic)
        try? key.publicKey.derRepresentation.write(to: fileURL(Self.pubFileName), options: .atomic)
        return key
    }

    func hasCert() -> Bool {
        return !readTextFile(Self.certFileName).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func certOwner() -> String {
        return readTextFile(Self.ownerFileName).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func certPem() -> String {
        return readTextFile(Self.certFileName)
    }

    func saveCertPem(_ pem: String, deviceId: String) {
        writeTextFile(Self.certFileName, pem)
        writeTextFile(Self.ownerFileName, deviceId)
    }

    func deleteCertOnly() {
        cachedKey = nil
        kcDeletePrivateScalar()
        for name in [Self.keyFileName, Self.pubFileName, Self.certFileName, Self.ownerFileName] {
            try? FileManager.default.removeItem(at: fileURL(name))
        }
    }

    // MARK: 签名（SHA256withECDSA 输出 ASN.1 DER / X9.62，Base64_NO_WRAP）

    /// 返回 DER (X9.62) 编码的 ECDSA 签名 Data（`~70-72` 字节，非 raw 64B `r||s`）
    func signDataDer(_ data: Data) -> Data? {
        guard let key = ensureKeyPairOptional() else { return nil }
        guard let sig = try? key.signature(for: data) else { return nil }
        return sig.derRepresentation
    }

    private func ensureKeyPairOptional() -> P256.Signing.PrivateKey? {
        return ensureKeyPair()
    }

    func signB64(_ dataString: String) -> String {
        guard let sigDer = signDataDer(Data(dataString.utf8)) else { return "" }
        return sigDer.base64EncodedString(options: [])
    }

    // MARK: ASN.1 DER PKCS#10 CSR（严格按 7.2 字节码结构）

    static func derLengthBytes(_ length: Int) -> Data {
        if length < 0x80 {
            return Data([UInt8(length)])
        } else if length <= 0xFF {
            return Data([0x81, UInt8(length)])
        } else {
            return Data([0x82, UInt8((length >> 8) & 0xFF), UInt8(length & 0xFF)])
        }
    }

    static func derTLV(tag: UInt8, content: Data) -> Data {
        var out = Data([tag])
        out.append(derLengthBytes(content.count))
        out.append(content)
        return out
    }

    static func base64Wrap64(_ data: Data) -> String {
        let b64 = data.base64EncodedString(options: [])
        var lines: [String] = []
        var idx = b64.startIndex
        while idx < b64.endIndex {
            let next = b64.index(idx, offsetBy: 64, limitedBy: b64.endIndex) ?? b64.endIndex
            lines.append(String(b64[idx..<next]))
            idx = next
        }
        return lines.joined(separator: "\n")
    }

    /// 构建标准 PKCS#10 CSR PEM（头 `-----BEGIN CERTIFICATE REQUEST-----`，尾 `-----END CERTIFICATE REQUEST-----`，64 列换行）
    func csrPem(deviceId: String) -> String {
        guard let key = ensureKeyPairOptional() else { return "" }
        // CertificationRequestInfo:
        //   version INTEGER 0 => 02 01 00
        //   subject Name = SEQ { SET { SEQ { OID 2.5.4.3 (06 03 55 04 03), UTF8String(deviceId) (0C len ...) } } }
        //   subjectPKInfo = SPKI DER 原样嵌入（不外套 SEQ）
        //   attributes = A0 00
        let oidCN = Data([0x06, 0x03, 0x55, 0x04, 0x03])
        let cnValue = Self.derTLV(tag: 0x0C, content: Data(deviceId.utf8))
        let rdnSeq = Self.derTLV(tag: 0x30, content: oidCN + cnValue)
        let rdnSet = Self.derTLV(tag: 0x31, content: rdnSeq)
        let subjectName = Self.derTLV(tag: 0x30, content: rdnSet)

        let version = Data([0x02, 0x01, 0x00])
        let attributes = Data([0xA0, 0x00])
        let criBody = version + subjectName + key.publicKey.derRepresentation + attributes
        let cri = Self.derTLV(tag: 0x30, content: criBody)

        // signatureAlgorithm = SEQ { OID 1.2.840.10045.4.3.2 (ecdsa-with-SHA256) }
        // OID 1.2.840.10045.4.3.2 内容字节共 8 个：2A 86 48 CE 3D 04 03 02 -> TLV 为 06 08 ...（共 10 字节），外层 SEQ 长度 10 => 30 0A
        let sigAlg = Self.derTLV(tag: 0x30, content: Data([0x06, 0x08, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x04, 0x03, 0x02]))

        guard let sigDer = try? key.signature(for: cri).derRepresentation else { return "" }
        // signature BIT STRING: 首字节 0x00 表示未使用位数，其后为 DER ECDSA 签名
        let bitStringContent = Data([0x00]) + sigDer
        let bitString = Self.derTLV(tag: 0x03, content: bitStringContent)

        let csrDer = Self.derTLV(tag: 0x30, content: cri + sigAlg + bitString)
        let body64 = Self.base64Wrap64(csrDer)
        return "-----BEGIN CERTIFICATE REQUEST-----\n\(body64)\n-----END CERTIFICATE REQUEST-----\n"
    }

    // MARK: 私钥 PEM（PKCS#8，头 `-----BEGIN PRIVATE KEY-----`）

    func privateKeyPem() -> String {
        return ensureKeyPair().pemRepresentation
    }

    /// `setDigitalKey` 所需的纯 Base64 私钥内容（去除 PEM 头尾行与所有空白）
    func privateKeyPkcs8Base64Clean() -> String {
        return DkCrypto.stripPem(pemRepresentation: privateKeyPem())
    }

    // MARK: 钥匙物料本地缓存文件（dk_keyinfo.json / dk_keyinfo15.json / dk_keyinfo.raw.json，附 savedAt）

    static func savedAtString(_ date: Date = Date()) -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return fmt.string(from: date)
    }

    func saveKeyInfoJson(_ dict: [String: Any], protocol15: Bool, rawJson: String) {
        var enriched = dict
        enriched["savedAt"] = Self.savedAtString()
        let name = protocol15 ? "dk_keyinfo15.json" : "dk_keyinfo.json"
        writeJsonObject(name, enriched)
        if !rawJson.isEmpty, let d = rawJson.data(using: .utf8) {
            try? d.write(to: fileURL("dk_keyinfo.raw.json"), options: .atomic)
        }
    }

    func readKeyInfoDict(protocol15: Bool) -> [String: Any] {
        let name = protocol15 ? "dk_keyinfo15.json" : "dk_keyinfo.json"
        guard let d = try? Data(contentsOf: fileURL(name)),
              let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return [:] }
        return obj
    }

    func writeJsonObject(_ name: String, _ obj: [String: Any]) {
        guard JSONSerialization.isValidJSONObject(obj),
              let d = try? JSONSerialization.data(withJSONObject: obj, options: []) else { return }
        try? d.write(to: fileURL(name), options: .atomic)
    }

    func deleteKeyInfoFiles() {
        for name in ["dk_keyinfo.json", "dk_keyinfo15.json", "dk_keyinfo.raw.json"] {
            try? FileManager.default.removeItem(at: fileURL(name))
        }
    }

    // MARK: wipe（删除 4 证书文件 + 钥匙缓存 + Keychain 私钥）

    func wipe() {
        deleteCertOnly()
        deleteKeyInfoFiles()
        cachedKey = nil
        trace("wipe local key material")
    }

    // MARK: trace 环形日志（每行 `MM-dd HH:mm:ss <msg>`，上限 160 行，落盘 dk_steps.txt 并同步 Documents/dk_trace.txt）

    private func traceFileURL() -> URL { fileURL("dk_steps.txt") }

    private static func redactSensitive(_ s: String) -> String {
        // 手机号脱敏（11 位数字保留前 3 后 2）
        let phonePattern = #"\b1\d{10}\b"#
        var out = s.replacingOccurrences(of: phonePattern, with: "<phone>", options: .regularExpression)
        // 超长 token 段脱敏
        if out.count > 300 {
            out = String(out.prefix(300)) + "…"
        }
        return out
    }

    func trace(_ message: String) {
        lock.lock()
        defer { lock.unlock() }
        let clean = Self.redactSensitive(message.replacingOccurrences(of: "\n", with: " "))
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "MM-dd HH:mm:ss"
        let line = "\(fmt.string(from: Date())) \(clean)"

        var lines: [String] = []
        if let data = try? Data(contentsOf: traceFileURL()), let text = String(data: data, encoding: .utf8) {
            lines = text.components(separatedBy: "\n").filter { !$0.isEmpty }
        }
        lines.append(line)
        while lines.count > Self.maxTraceLines {
            lines.removeFirst()
        }
        let content = lines.joined(separator: "\n") + "\n"
        if let d = content.data(using: .utf8) {
            try? d.write(to: traceFileURL(), options: .atomic)
            // 同步一份到沙盒 Documents/dk_trace.txt
            let docDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            try? d.write(to: docDir.appendingPathComponent("dk_trace.txt"), options: .atomic)
        }
    }

    func traceLines() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: traceFileURL()),
              let text = String(data: data, encoding: .utf8) else { return [] }
        return text.components(separatedBy: "\n").filter { !$0.isEmpty }.suffix(Self.maxTraceLines).map { $0 }
    }

    func stepsText() -> String {
        return traceLines().joined(separator: "\n")
    }
}

// MARK: - 数字钥匙蓝牙协议密码学与帧工具（对应 `Lo/D0;` 与 `u0.1`）

enum DkCrypto {
    /// 按 `D0.a/b` 怪癖构造 16B 对称密钥：新建 16 字节数组先全部填 ASCII `'0'`（0x30），再拷入 key 的前 min(16, len) 字节
    static func padKey16WithAsciiZero(_ key: Data) -> Data {
        var buf = Data(repeating: 0x30, count: 16)
        let n = min(16, key.count)
        if n > 0 { buf.replaceSubrange(0..<n, with: key.prefix(n)) }
        return buf
    }

    /// AES/CBC/PKCS7Padding 加密（key 以 0x30 补齐 16B，`D0.b`）
    static func aesCbcEncrypt(key: Data, iv: Data, data: Data) -> Data? {
        let k16 = padKey16WithAsciiZero(key)
        let iv16: Data = iv.count >= 16 ? iv.prefix(16) : Data((iv + Data(repeating: 0, count: 16)).prefix(16))
        let capacity = data.count + kCCBlockSizeAES128
        var out = Data(count: capacity)
        var moved = 0
        let st: CCCryptorStatus = out.withUnsafeMutableBytes { outPtr in
            data.withUnsafeBytes { inPtr in
                k16.withUnsafeBytes { kPtr in
                    iv16.withUnsafeBytes { ivPtr in
                        CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                                kPtr.baseAddress, kCCKeySizeAES128, ivPtr.baseAddress,
                                inPtr.baseAddress, data.count, outPtr.baseAddress, capacity, &moved)
                    }
                }
            }
        }
        guard st == kCCSuccess else { return nil }
        return out.prefix(moved)
    }

    /// AES/CBC/PKCS7Padding 解密（`D0.a`）
    static func aesCbcDecrypt(key: Data, iv: Data, data: Data) -> Data? {
        let k16 = padKey16WithAsciiZero(key)
        let iv16: Data = iv.count >= 16 ? iv.prefix(16) : Data((iv + Data(repeating: 0, count: 16)).prefix(16))
        let capacity = data.count + kCCBlockSizeAES128
        var out = Data(count: capacity)
        var moved = 0
        let st: CCCryptorStatus = out.withUnsafeMutableBytes { outPtr in
            data.withUnsafeBytes { inPtr in
                k16.withUnsafeBytes { kPtr in
                    iv16.withUnsafeBytes { ivPtr in
                        CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                                kPtr.baseAddress, kCCKeySizeAES128, ivPtr.baseAddress,
                                inPtr.baseAddress, data.count, outPtr.baseAddress, capacity, &moved)
                    }
                }
            }
        }
        guard st == kCCSuccess else { return nil }
        return out.prefix(moved)
    }

    /// `D0.c` AES-128-GCM 解密：密文尾附 16B tag，12B IV，**AAD 为 12 字节 IV 本身**
    static func aesGcmDecryptAadIv(cipherAndTag: Data, key: Data, iv12: Data) -> Data? {
        guard iv12.count == 12, cipherAndTag.count >= 16 else { return nil }
        let tag = cipherAndTag.suffix(16)
        let ct = cipherAndTag.dropLast(16)
        let key16 = key.count >= 16 ? Data(key.prefix(16)) : padKey16WithAsciiZero(key)
        do {
            let keyObj = SymmetricKey(data: key16)
            let nonce = try AES.GCM.Nonce(data: iv12)
            let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: ct, tag: tag)
            return try AES.GCM.open(box, using: keyObj, authenticating: iv12)
        } catch {
            return nil
        }
    }

    /// 内层 APDU AES-GCM 解密（固定 12B IV，无额外 AAD —— 对应 `u0.1` 内层载荷加密约定）
    static func aesGcmDecrypt(cipherAndTag: Data, key16: Data, iv12: Data) -> Data? {
        guard iv12.count == 12, cipherAndTag.count >= 16, key16.count >= 16 else { return nil }
        let tag = cipherAndTag.suffix(16)
        let ct = cipherAndTag.dropLast(16)
        do {
            let keyObj = SymmetricKey(data: Data(key16.prefix(16)))
            let nonce = try AES.GCM.Nonce(data: iv12)
            let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: ct, tag: tag)
            return try AES.GCM.open(box, using: keyObj)
        } catch {
            return nil
        }
    }

    static func aesGcmEncrypt(data: Data, key16: Data, iv12: Data, aad: Data? = nil) -> Data? {
        guard iv12.count == 12, key16.count >= 16 else { return nil }
        do {
            let keyObj = SymmetricKey(data: Data(key16.prefix(16)))
            let nonce = try AES.GCM.Nonce(data: iv12)
            let sealed = try AES.GCM.seal(data, using: keyObj, nonce: nonce, authenticating: aad ?? Data())
            return sealed.ciphertext + sealed.tag
        } catch {
            return nil
        }
    }

    /// P-256 ECDH 共享密钥（`D0.h`：secp256r1 ECDH）
    static func ecdhSharedSecret(privRaw32: Data, peerPubX963: Data) -> Data? {
        guard let privKey = try? P256.KeyAgreement.PrivateKey(rawRepresentation: privRaw32),
              let pubKey = try? P256.KeyAgreement.PublicKey(x963Representation: peerPubX963) else { return nil }
        guard let shared = try? privKey.sharedSecretFromKeyAgreement(with: pubKey) else { return nil }
        let symmetricKey = shared.withUnsafeBytes { Data($0) }
        return symmetricKey
    }

    static func stripPem(pemRepresentation: String) -> String {
        var out = ""
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=".unicodeScalars)
        for line in pemRepresentation.components(separatedBy: .newlines) {
            let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.hasPrefix("-----BEGIN") || t.hasPrefix("-----END") { continue }
            for scalar in t.unicodeScalars where allowed.contains(scalar) {
                out.unicodeScalars.append(scalar)
            }
        }
        return out
    }

    static func uint16BE(_ v: Int) -> Data {
        let u = UInt16(v & 0xFFFF)
        return Data([UInt8((u >> 8) & 0xFF), UInt8(u & 0xFF)])
    }

    static func uint32BE(_ v: Int) -> Data {
        let u = UInt32(v & 0xFFFF_FFFF)
        return Data([UInt8((u >> 24) & 0xFF), UInt8((u >> 16) & 0xFF), UInt8((u >> 8) & 0xFF), UInt8(u & 0xFF)])
    }

    static func readUInt16BE(_ data: Data, offset: Int) -> Int {
        guard offset >= 0, offset + 2 <= data.count else { return 0 }
        let i0 = data.index(data.startIndex, offsetBy: offset)
        let i1 = data.index(i0, offsetBy: 1)
        let b0 = Int(data[i0]), b1 = Int(data[i1])
        return ((b0 & 0xFF) << 8) | (b1 & 0xFF)
    }

    static func bytesToHex(_ data: Data) -> String {
        let hexChars = Array("0123456789abcdef")
        var out = ""
        out.reserveCapacity(data.count * 2)
        for b in data {
            out.append(hexChars[Int(b >> 4)])
            out.append(hexChars[Int(b & 0x0F)])
        }
        return out
    }

    static func hexToBytes(_ hex: String) -> Data {
        let clean = hex.replacingOccurrences(of: " ", with: "").lowercased()
        guard clean.count % 2 == 0 else { return Data() }
        var data = Data()
        var idx = clean.startIndex
        while idx < clean.endIndex {
            let next = clean.index(idx, offsetBy: 2)
            guard let byte = UInt8(clean[idx..<next], radix: 16) else { return Data() }
            data.append(byte)
            idx = next
        }
        return data
    }

    /// `D0.m(I[B)` 按给定分片长度切分 byte 数组为列表（最后一片为剩余字节）
    static func splitChunks(_ data: Data, size: Int) -> [Data] {
        guard size > 0, !data.isEmpty else { return data.isEmpty ? [] : [data] }
        var out: [Data] = []
        var start = 0
        while start < data.count {
            let end = min(start + size, data.count)
            out.append(data.subdata(in: start..<end))
            start = end
        }
        return out
    }

    /// APDU 状态字检查：最后 2 字节固定 `0x9000` 为成功（`T1.a`）
    static func isApduSuccess(_ response: Data) -> Bool {
        guard response.count >= 2 else { return false }
        let sw = readUInt16BE(response, offset: response.count - 2)
        return sw == 0x9000
    }

    /// 按枚举 `j4` ordinal 选择 16B 密钥：3=communication, 4=identity, 5=auth, 6=session
    static func selectKey16(ordinal: Int, communicationKey: String, identityKey: String, authKey: String, sessionKey: Data) -> Data {
        let base64To16: (String) -> Data = { b64 in
            let clean = b64.trimmingCharacters(in: .whitespacesAndNewlines)
            let raw = Data(base64Encoded: clean) ?? hexToBytes(clean)
            return raw.count >= 16 ? raw.prefix(16) : padKey16WithAsciiZero(raw)
        }
        switch ordinal {
        case 3: return base64To16(communicationKey)
        case 4: return base64To16(identityKey)
        case 5: return base64To16(authKey)
        default: return sessionKey.count >= 16 ? sessionKey.prefix(16) : padKey16WithAsciiZero(sessionKey)
        }
    }

    /// 会话密钥 KDF 97 字节缓冲布局（`u0.1` 字节码偏移精确复刻）+ SHA-256 派生
    static func deriveSessionKeyKdf97(o16: Data, n16: Data, paramA: Data, paramB: Data, authKey16: Data) -> Data? {
        guard o16.count >= 16, n16.count >= 16 else { return nil }
        var buf = Data(repeating: 0, count: 97) // 0x61 = 97 字节，32..64 段保持全 0
        buf.replaceSubrange(0..<16, with: o16.prefix(16))
        buf.replaceSubrange(16..<32, with: n16.prefix(16))
        let copyA = min(17, paramA.count)
        if copyA > 0 { buf.replaceSubrange(64..<(64 + copyA), with: paramA.prefix(copyA)) }
        let copyB = min(16, paramB.count)
        if copyB > 0 { buf.replaceSubrange(81..<(81 + copyB), with: paramB.prefix(copyB)) }
        // 与 E.r(buf, key16) 等价的 AES-CBC 派生后再 SHA-256（E.r 失败时退化 buf 直接 SHA-256）
        let mixed = aesCbcEncrypt(key: authKey16, iv: Data(repeating: 0, count: 16), data: buf) ?? buf
        let digest = SHA256.hash(data: mixed)
        return Data(digest)
    }

    /// 外层分片重组器（首字节 `0xFE`，`b[2],b[3]` 大端包总长 `L`，合法范围 `8 <= L <= 4096`）
    static func extractFrames(from buffer: inout Data) -> [Data] {
        // 用 [UInt8] 操作：Swift Data 在 removeFirst/removeSubrange 后 startIndex 可能非 0，
        // 直接以 0 为基址下标访问会错位（导致噪声/异常长度字节后分片永远切不出帧）。数组始终 0 基址，安全无歧义。
        var bytes = Array(buffer)
        var frames: [Data] = []
        while !bytes.isEmpty {
            // 对齐到首字节 0xFE
            if bytes[0] != 0xFE {
                if let firstFE = bytes.firstIndex(of: 0xFE) {
                    bytes.removeSubrange(0..<firstFE)
                } else {
                    bytes.removeAll()
                    break
                }
            }
            if bytes.count < 4 { break }
            let l = (Int(bytes[2]) << 8) | Int(bytes[3])
            if l < 8 || l > 4096 {
                // 非法长度丢弃异常首字节重新对齐
                bytes.removeFirst()
                continue
            }
            if bytes.count < l { break }
            frames.append(Data(bytes[0..<l]))
            bytes.removeSubrange(0..<l)
        }
        buffer = Data(bytes)
        return frames
    }
}
