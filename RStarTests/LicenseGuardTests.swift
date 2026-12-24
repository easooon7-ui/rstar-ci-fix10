import XCTest
import CryptoKit
@testable import RStarCarControl

/// `LicenseGuard` 卡密 Ed25519 验签、票据结构与门禁契约单元测试（纯离线，不发起网络请求）。
final class LicenseGuardTests: XCTestCase {

    private func hexToData(_ hex: String) -> Data? {
        guard hex.count % 2 == 0 else { return nil }
        var out = Data()
        var idx = hex.startIndex
        while idx < hex.endIndex {
            let next = hex.index(idx, offsetBy: 2)
            guard let byte = UInt8(hex[idx..<next], radix: 16) else { return nil }
            out.append(byte)
            idx = next
        }
        return out
    }

    private func base64URLEncode(_ data: Data) -> String {
        return data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    // MARK: 1. RFC 8032 Ed25519 跨平台确定性向量（测试种子与 Node crypto 结果交叉校验）

    func testEd25519SignatureMatchesRFC8032NodeVector() throws {
        // 测试专用离线种子（非线上私钥），对应公钥 b1c210...e6fe 由 CryptoKit 从 seed 重建并断言一致
        let seedHex = "6a08216a8c61a351c8afe6e6efc51da04c34dfbdab8cfb878dfd9ef247235a51"
        let rawPubHex = "b1c210723035405a6b70768e2438130ba1a3f823b7a17e7a678c67371976e6fe"
        let pB64u = "eyJ2IjoxLCJqdGkiOiJ1bml0LXRlc3QtanRpLTAwMSIsImRldmljZUlkIjoidGVzdGRldiIsInZpbiI6Ikw2VDc4NTRaOFBEMTIzNDU2IiwiZmVhdCI6ImN0cmwsc3RhdHVzLHRyaXAsYnRrZXkiLCJpYXQiOjE3MDAwMDAwMDAsImV4cCI6NDEwMjQ0NDgwMCwiZ3JhY2UiOjN9"
        let expectedSigB64u = "x0A2bS4Pxf4lQsaVr0IETwdYWk2KIwTSxi5gpV7qjIF_ijOkcY4e-DYaFWPjJ2HkKMkJeBi1Q5WfWFwmbdzOCg"

        let seedData = try XCTUnwrap(hexToData(seedHex))
        let pubExpected = try XCTUnwrap(hexToData(rawPubHex))
        let privKey = try Curve25519.Signing.PrivateKey(rawRepresentation: seedData)
        XCTAssertEqual(privKey.publicKey.rawRepresentation, pubExpected, "从 seed 派生公钥必须与 RFC 8032 一致")

        // LicenseGuard.parseTicket 验签的消息正是 `p`（payload 的 Base64URL 段本身 UTF-8 字节）
        // 说明：RFC 8032 规定 r=H(H(sk)[32..64]||M) 时为确定性签名（上方 expectedSigB64u 即按此独立计算的标准向量）；
        // Apple CryptoKit 的 `signature(for:)` 官方采用随机化 nonce（每次输出不同但均满足 [S]B=R+[k]A），
        // 因此跨平台一致性应通过“公钥能精确验签 RFC 8032 固定参考签名”来证明，而不是要求随机 nonce 签名逐字节等于固定值。
        let message = Data(pB64u.utf8)
        let sig = try privKey.signature(for: message)

        let pubKey = try Curve25519.Signing.PublicKey(rawRepresentation: pubExpected)

        // 1) Node / RFC 8032 参考签名经 Base64URL 解码后必须为 64 字节，且能被对应公钥严格验签通过
        let refB64 = expectedSigB64u
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let refPadded = refB64 + String(repeating: "=", count: (4 - refB64.count % 4) % 4)
        let refSig = try XCTUnwrap(Data(base64Encoded: refPadded))
        XCTAssertEqual(refSig.count, 64, "RFC 8032 参考签名必须为 64 字节")
        XCTAssertTrue(pubKey.isValidSignature(refSig, for: message), "RFC 8032 / Node 参考签名必须通过 CryptoKit 公钥验签")

        // 2) 本地 CryptoKit 新生成的签名也必须能通过同一公钥验签
        XCTAssertTrue(pubKey.isValidSignature(sig, for: message), "CryptoKit 本地生成的签名必须通过验签")

        // 3) 篡改载荷消息 1 字节后，参考签名与本地签名的验签都必须失败
        var tamperedMsg = message
        tamperedMsg[tamperedMsg.startIndex] ^= 0x01
        XCTAssertFalse(pubKey.isValidSignature(refSig, for: tamperedMsg), "参考签名遇篡改消息后验签必须拒绝")
        XCTAssertFalse(pubKey.isValidSignature(sig, for: tamperedMsg), "本地签名遇篡改消息后验签必须拒绝")

        // 4) 篡改参考签名 1 字节后验签必须失败
        var tamperedRefSig = refSig
        tamperedRefSig[tamperedRefSig.startIndex] ^= 0x80
        XCTAssertFalse(pubKey.isValidSignature(tamperedRefSig, for: message), "篡改参考签名后验签必须拒绝")
    }

    // MARK: 2. `LicenseGuard.parseTicket` 拒绝伪造签名与非线上私钥签发票据

    func testParseTicketRejectsForgedAndMalformedTickets() throws {
        let forgedValidPayloadB64u = "eyJ2IjoxLCJqdGkiOiJ1bml0LXRlc3QtanRpLTAwMSIsImRldmljZUlkIjoidGVzdGRldiIsInZpbiI6Ikw2VDc4NTRaOFBEMTIzNDU2IiwiZmVhdCI6ImN0cmwsc3RhdHVzLHRyaXAsYnRrZXkiLCJpYXQiOjE3MDAwMDAwMDAsImV4cCI6NDEwMjQ0NDgwMCwiZ3JhY2UiOjN9"
        let nodeTestTicket = forgedValidPayloadB64u + ".x0A2bS4Pxf4lQsaVr0IETwdYWk2KIwTSxi5gpV7qjIF_ijOkcY4e-DYaFWPjJ2HkKMkJeBi1Q5WfWFwmbdzOCg"

        // 用非线上私钥签出的格式完美、未过期、包含 ctrl 权限的票据，也必须被线上公钥拒绝
        XCTAssertNil(LicenseGuard.shared.parseTicket(nodeTestTicket),
                     "非线上卡密私钥签发的伪造票据绝不能通过 LicenseGuard.parseTicket")

        // 随机新生成的 Ed25519 私钥现场签发的票据同样拒绝
        let freshKey = Curve25519.Signing.PrivateKey()
        let msg = Data(forgedValidPayloadB64u.utf8)
        let freshSig = try freshKey.signature(for: msg)
        XCTAssertNil(LicenseGuard.shared.parseTicket(forgedValidPayloadB64u + "." + base64URLEncode(freshSig)),
                     "随机私钥签发票据必须被线上公钥拒绝")

        // 畸形输入
        XCTAssertNil(LicenseGuard.shared.parseTicket(""))
        XCTAssertNil(LicenseGuard.shared.parseTicket("a.b.c"))
        XCTAssertNil(LicenseGuard.shared.parseTicket("invalid.base64"))
        XCTAssertNil(LicenseGuard.shared.parseTicket("@@invalid@@.####"))
        // 缺少 jti 字段的载荷即便格式对也拒绝
        let noJtiB64 = base64URLEncode(Data("{\"v\":1}".utf8))
        XCTAssertNil(LicenseGuard.shared.parseTicket(noJtiB64 + "." + base64URLEncode(freshSig)))
    }

    // MARK: 3. Base64URL 解码兼容 `-` / `_` 与 padding

    func testBase64URLDecoding() throws {
        let raw = Data("Hello?World>1234?<>~".utf8)
        let b64u = base64URLEncode(raw)
        XCTAssertEqual(LicenseGuard.decodeBase64URL(b64u), raw)

        // 带 - 与 _ 的签名段可正常解码为 64 字节
        let sigB64u = "x0A2bS4Pxf4lQsaVr0IETwdYWk2KIwTSxi5gpV7qjIF_ijOkcY4e-DYaFWPjJ2HkKMkJeBi1Q5WfWFwmbdzOCg"
        let sigData = try XCTUnwrap(LicenseGuard.decodeBase64URL(sigB64u))
        XCTAssertEqual(sigData.count, 64)
    }

    // MARK: 4. 未授权时 denyFeat 与 statusJson 契约格式

    func testDenyFeatAndStatusJsonFormat() throws {
        let denyStr = LicenseGuard.shared.denyFeat("ctrl")
        let obj = try JSONSerialization.jsonObject(with: Data(denyStr.utf8)) as? [String: Any]
        let dict = try XCTUnwrap(obj)
        XCTAssertEqual(dict["ok"] as? Bool, false)
        XCTAssertEqual(dict["err"] as? String, "NOT_LICENSED")
        XCTAssertEqual(dict["code"] as? String, "NOT_LICENSED")
        XCTAssertNotNil(dict["authState"] as? String)

        let stStr = LicenseGuard.shared.statusJson()
        let stObj = try JSONSerialization.jsonObject(with: Data(stStr.utf8)) as? [String: Any]
        XCTAssertNotNil(stObj)

        let cfgFrag = LicenseGuard.shared.cfgAuthFragment()
        XCTAssertTrue(cfgFrag.hasPrefix(","), "cfgAuthFragment 以逗号起始用于拼接进 cfg JSON 末尾")
        let wrappedFrag = "{\"_dummy\":0" + cfgFrag + "}"
        let cfObj = try JSONSerialization.jsonObject(with: Data(wrappedFrag.utf8)) as? [String: Any]
        XCTAssertNotNil(cfObj)
        XCTAssertNotNil(cfObj?["authState"] as? String)

        let devId = LicenseGuard.shared.deviceId()
        XCTAssertEqual(devId.count, 32, "deviceId 应为 32 位稳定派生字符串")
    }

    // MARK: 5. 主备双域名常量与 statusJson 的 server 字段（纯离线，不发起网络请求）

    func testPrimaryAndBackupServerURLs() throws {
        XCTAssertEqual(LicenseGuard.serverBaseURL, "https://auth.20263418.xyz", "主鉴权域名必须与安卓 baseUrl() 一致")
        XCTAssertEqual(LicenseGuard.serverBackupURL, "https://auth.rstarauto.dpdns.org", "备用鉴权域名必须与安卓 backupUrl() 一致")
        XCTAssertNotEqual(LicenseGuard.serverBaseURL, LicenseGuard.serverBackupURL)
        XCTAssertEqual(URL(string: LicenseGuard.serverBaseURL)?.scheme, "https")
        XCTAssertEqual(URL(string: LicenseGuard.serverBackupURL)?.scheme, "https")
        XCTAssertEqual(URL(string: LicenseGuard.serverBaseURL)?.host, "auth.20263418.xyz")
        XCTAssertEqual(URL(string: LicenseGuard.serverBackupURL)?.host, "auth.rstarauto.dpdns.org")

        let stStr = LicenseGuard.shared.statusJson()
        let stObj = try JSONSerialization.jsonObject(with: Data(stStr.utf8)) as? [String: Any]
        let st = try XCTUnwrap(stObj)
        XCTAssertEqual(st["server"] as? String, "https://auth.20263418.xyz", "statusJson 的 server 字段应与安卓一致返回主域名")
    }

    // MARK: 6. 离线 URLProtocol stub 验证：原生授权网络请求结果必须真正回调到 JS（防 jsEvaluator 未接线回归）

    private static func extractLicCbDict(from script: String) -> [String: Any]? {
        // emitJS 生成格式：try{window.__licCb && window.__licCb({...});}catch(e){}
        guard let markerRange = script.range(of: "window.__licCb(") else { return nil }
        let tail = String(script[markerRange.upperBound...])
        guard let endRange = tail.range(of: ");}") else { return nil }
        let jsonText = String(tail[..<endRange.lowerBound])
        guard let data = jsonText.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    func testActivateMustDeliverParsedServerCodeToJS() throws {
        let prevVin = UserDefaults.standard.string(forKey: "vin")
        let fakeVin = "L6T7852Z5NN123456"
        UserDefaults.standard.set(fakeVin, forKey: "vin")
        defer {
            if let v = prevVin { UserDefaults.standard.set(v, forKey: "vin") }
            else { UserDefaults.standard.removeObject(forKey: "vin") }
        }

        let lock = NSLock()
        var payloads: [[String: Any]] = []
        var hosts: [String] = []
        let exp = expectation(description: "receive CARD_NOT_FOUND callback")
        exp.assertForOverFulfill = false

        MockAuthURLProtocol.handler = { urlStr in
            guard urlStr.contains("/api/auth/activate") else {
                return (404, "{\"ok\":false,\"code\":\"NO_TICKET\"}".data(using: .utf8)!)
            }
            lock.lock()
            hosts.append(URL(string: urlStr)?.host ?? "")
            lock.unlock()
            return (404, "{\"ok\":false,\"code\":\"CARD_NOT_FOUND\",\"err\":\"CARD_NOT_FOUND\"}".data(using: .utf8)!)
        }

        let g = LicenseGuard.shared
        g.jsEvaluator = { script in
            if let d = Self.extractLicCbDict(from: script), (d["action"] as? String) == "activate" {
                lock.lock()
                payloads.append(d)
                lock.unlock()
                exp.fulfill()
            }
        }
        g.urlSessionFactory = {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.protocolClasses = [MockAuthURLProtocol.self]
            return URLSession(configuration: cfg)
        }
        defer {
            g.jsEvaluator = nil
            g.urlSessionFactory = nil
            MockAuthURLProtocol.handler = nil
        }

        g.licActivate("RSTAR-AAAA-BBBB-CCCC-DDDD")
        wait(for: [exp], timeout: 5.0)

        lock.lock()
        let first = payloads.first
        let firstHost = hosts.first
        lock.unlock()
        let cb = try XCTUnwrap(first, "服务器返回 404 业务 JSON 后必须回调 window.__licCb")
        XCTAssertEqual(cb["action"] as? String, "activate")
        XCTAssertEqual(cb["code"] as? String, "CARD_NOT_FOUND", "回调必须携带服务器真实业务码，而不是超时或无回调")
        XCTAssertEqual(firstHost, "auth.20263418.xyz", "优先请求主域名")
    }

    func testPrimary5xxFallsBackToBackupAndDeliversCallback() throws {
        let prevVin = UserDefaults.standard.string(forKey: "vin")
        UserDefaults.standard.set("L6T7852Z5NN123456", forKey: "vin")
        defer {
            if let v = prevVin { UserDefaults.standard.set(v, forKey: "vin") }
            else { UserDefaults.standard.removeObject(forKey: "vin") }
        }

        let lock = NSLock()
        var hosts: [String] = []
        var payloads: [[String: Any]] = []
        let exp = expectation(description: "backup fallback callback")
        exp.assertForOverFulfill = false

        MockAuthURLProtocol.handler = { urlStr in
            guard urlStr.contains("/api/auth/activate") else {
                return (404, "{\"ok\":false,\"code\":\"NO_TICKET\"}".data(using: .utf8)!)
            }
            let host = URL(string: urlStr)?.host ?? ""
            lock.lock()
            hosts.append(host)
            lock.unlock()
            if host == "auth.20263418.xyz" {
                return (502, "<html>502 Bad Gateway</html>".data(using: .utf8)!)
            }
            return (404, "{\"ok\":false,\"code\":\"CARD_NOT_FOUND\",\"err\":\"CARD_NOT_FOUND\"}".data(using: .utf8)!)
        }

        let g = LicenseGuard.shared
        g.jsEvaluator = { script in
            if let d = Self.extractLicCbDict(from: script), (d["action"] as? String) == "activate" {
                lock.lock()
                payloads.append(d)
                lock.unlock()
                exp.fulfill()
            }
        }
        g.urlSessionFactory = {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.protocolClasses = [MockAuthURLProtocol.self]
            return URLSession(configuration: cfg)
        }
        defer {
            g.jsEvaluator = nil
            g.urlSessionFactory = nil
            MockAuthURLProtocol.handler = nil
        }

        g.licActivate("RSTAR-AAAA-BBBB-CCCC-DDDD")
        wait(for: [exp], timeout: 5.0)

        lock.lock()
        let reqHosts = hosts
        let cb = payloads.first
        lock.unlock()
        XCTAssertEqual(reqHosts.first, "auth.20263418.xyz")
        XCTAssertTrue(reqHosts.dropFirst().contains("auth.rstarauto.dpdns.org"), "主域名 502 且返回非 JSON 后必须切到备域名")
        let got = try XCTUnwrap(cb)
        XCTAssertEqual(got["code"] as? String, "CARD_NOT_FOUND", "切备成功后必须把备域名业务结果回调给 JS")
    }
}

private final class MockAuthURLProtocol: URLProtocol {
    static var handler: ((String) -> (Int, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let urlStr = request.url?.absoluteString, let h = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.cancelled))
            return
        }
        let (code, body) = h(urlStr)
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self = self, let url = self.request.url else { return }
            let resp = HTTPURLResponse(url: url, statusCode: code, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
            self.client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            self.client?.urlProtocol(self, didLoad: body)
            self.client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}
}
