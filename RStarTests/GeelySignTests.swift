import XCTest
import Security
import CommonCrypto
@testable import RStarCarControl

/// t76 吉利云控签名与加解密单元测试（全部离线执行，向量来自 `docs/spec_data/test_vectors.json` 与 Node RFC 独立计算）
final class GeelySignTests: XCTestCase {

    // MARK: 1. Ngw GET 基准测试向量（test_vectors.json ngwSignTestVector）

    func testNgwGetTestVectorStringToSignAndSignature() throws {
        let method = "GET"
        let url = "https://gric-g-api.geely.com/ms-vehicle-status/api/v2.0/vehicle/status/latest?target=new&latest="
        let headers = [
            "x-app-id": "GEELYCNCH001M0001",
            "x-tenant-id": "GEELY",
            "x-timestamp": "1700000000000",
            "x-api-signature-nonce": "00000000-1111-2222-3333-444444444444",
            "x-api-signature-version": "2.1",
            "authorization": "TEST_NG_TOKEN",
            "content-type": "application/json; charset=UTF-8",
        ]
        let expectedSts = "authorization:TEST_NG_TOKEN\n" +
            "x-api-signature-nonce:00000000-1111-2222-3333-444444444444\n" +
            "x-api-signature-version:2.1\n" +
            "x-app-id:GEELYCNCH001M0001\n" +
            "x-tenant-id:GEELY\n" +
            "x-timestamp:1700000000000\n" +
            "latest=&target=new\n" +
            "GET\n" +
            "/ms-vehicle-status/api/v2.0/vehicle/status/latest"

        let sts = NgwSigner.stringToSign(method: method, url: url, headers: headers, body: nil)
        XCTAssertEqual(sts, expectedSts, "Ngw GET StringToSign 必须与测试向量逐字节一致")
        XCTAssertFalse(sts.contains("content-type"), "content-type 不在 21 键签名白名单内，绝不能参与签名")

        let sig = NgwSigner.signatureBase64(method: method, url: url, headers: headers, body: nil)
        XCTAssertEqual(sig, "unoWwdcMrC6O/3v2+bUgdvcxgPxFfX5nehPKhPt6eY8=", "x-signature Base64 必须与预期完全一致")
    }

    // MARK: 2. Ngw POST 测试向量（含 query 转义、车辆三头、非白名单头过滤与 body MD5 段）

    func testNgwPostWithBodyAndQueryEscaping() {
        let bodyStr = "{\"serviceId\":\"RDL\",\"command\":\"start\",\"setting\":{\"serviceParameters\":[{\"key\":\"door\",\"value\":\"all\"}]}}"
        let body = Data(bodyStr.utf8)
        let url = "https://gric-api.geely.com/ms-remote-control/api/v1.0/remoteControl/control?target=new&code=%2Fa*b%3F"
        let headers = [
            "x-app-id": "GEELYCNCH001M0001",
            "x-tenant-id": "GEELY",
            "x-timestamp": "1700000000123",
            "x-api-signature-nonce": "11111111-2222-3333-4444-555555555555",
            "x-api-signature-version": "2.1",
            "authorization": "NG_TOKEN_TEST",
            "x-vehicle-identifier": "IRy+PnpMhJXjjzfCKV/h483qtACqPPTZ0QoqAdUQ8Rw=",
            "x-vehicle-series": "RlMxMS1BQQ==",
            "x-vehicle-brand": "GEELY",
            "Content-Type": "application/json; charset=UTF-8",
            "Cookie": "must-not-be-signed=1",
        ]
        let expectedSts = "authorization:NG_TOKEN_TEST\n" +
            "x-api-signature-nonce:11111111-2222-3333-4444-555555555555\n" +
            "x-api-signature-version:2.1\n" +
            "x-app-id:GEELYCNCH001M0001\n" +
            "x-tenant-id:GEELY\n" +
            "x-timestamp:1700000000123\n" +
            "x-vehicle-brand:GEELY\n" +
            "x-vehicle-identifier:IRy+PnpMhJXjjzfCKV/h483qtACqPPTZ0QoqAdUQ8Rw=\n" +
            "x-vehicle-series:RlMxMS1BQQ==\n" +
            "code=/a%2Ab?&target=new\n" +
            "h/skI6AQQ9BE0SeGyCPFpw==\n" +
            "POST\n" +
            "/ms-remote-control/api/v1.0/remoteControl/control"

        let sts = NgwSigner.stringToSign(method: "POST", url: url, headers: headers, body: body)
        XCTAssertEqual(sts, expectedSts)
        XCTAssertEqual(NgwSigner.signatureBase64(method: "POST", url: url, headers: headers, body: body),
                       "l1nuzPV5NiXmOjVJaE8feowA0y6IxBI0ZP2g/3KbFYc=")
    }

    // MARK: 3. VIN AES-128/CBC 测试向量与格式校验

    func testVinAesCbcTestVector() {
        XCTAssertEqual(GeelyCrypto.encryptVinCBC("L6T7854Z8PD123456"),
                       "IRy+PnpMhJXjjzfCKV/h483qtACqPPTZ0QoqAdUQ8Rw=")
        XCTAssertTrue(GeelyCrypto.isValidVin("L6T7854Z8PD123456"))
        XCTAssertFalse(GeelyCrypto.isValidVin("SHORT"))
        XCTAssertFalse(GeelyCrypto.isValidVin("L6T7854Z8PD12345!"))
    }

    // MARK: 4. Java URLEncoder 与 CA 签名向量

    func testJavaURLEncoderSemantics() {
        XCTAssertEqual(CaGatewaySigner.javaURLEncode("a b+c*d~e"), "a+b%2Bc*d%7Ee")
        XCTAssertEqual(CaGatewaySigner.javaURLEncode("2cd8/baf=12*"), "2cd8%2Fbaf%3D12*")
        XCTAssertEqual(CaGatewaySigner.javaURLEncode("吉利"), "%E5%90%89%E5%88%A9")
    }

    func testCaGatewayStringToSignAndSignature() {
        let nonce = "00000000-1111-2222-3333-444444444444"
        let ts = "1700000000000"
        let md5 = NgwSigner.md5Base64(Data())
        XCTAssertEqual(md5, "1B2M2Y8AsgTpgAmY7PhCfg==")

        let date = Date(timeIntervalSince1970: 1704110400) // 2024-01-01 12:00:00 GMT（精确 Unix 秒数）
        let dateStr = CaGatewaySigner.caDateHeader(date)
        XCTAssertEqual(dateStr, "Mon, 01 Jan 2024 12:00:00 GMT+00:00")

        // FIX4_CA_GET_SIGN：恒发 content-type 请求头，故 StringToSign 第 4 行恒为 jsonContentType
        let expectedSts = "GET\n" +
            "application/json; charset=utf-8\n" +
            "1B2M2Y8AsgTpgAmY7PhCfg==\n" +
            "application/json; charset=utf-8\n" +
            "Mon, 01 Jan 2024 12:00:00 GMT+00:00\n" +
            "x-ca-appcode:geely-app-user\n" +
            "x-ca-key:204397973\n" +
            "x-ca-nonce:00000000-1111-2222-3333-444444444444\n" +
            "x-ca-timestamp:1700000000000\n" +
            "/auth/accessCode?clientId=1276520006489870336"

        let sts = CaGatewaySigner.stringToSign(
            method: "GET", path: "/auth/accessCode", contentMD5: md5, bodyNonEmpty: false,
            dateStr: dateStr, addCaSignHeaders: true, nonce: nonce, ts: ts,
            query: "clientId=1276520006489870336"
        )
        XCTAssertEqual(sts, expectedSts)
        XCTAssertEqual(CaGatewaySigner.signatureBase64(stringToSign: sts), "ke/hx+H++g5EoWFQ+PHmYWGMaXa4ZEoE4LEslwqTPpo=")

        let headers = CaGatewaySigner.buildHeaders(
            method: "GET", path: "/auth/accessCode", query: "clientId=1276520006489870336",
            body: nil, addCaSignHeaders: true, appDevSn: "cf363eea3adb6b44",
            token: "ACC_TOKEN", txCookie: "", nonce: nonce, ts: ts, date: date
        )
        XCTAssertEqual(headers["x-ca-signature"], "ke/hx+H++g5EoWFQ+PHmYWGMaXa4ZEoE4LEslwqTPpo=")
        XCTAssertEqual(headers["user-agent"], "ALIYUN-ANDROID-UA")
        XCTAssertEqual(headers["x-app-version"], "3.55.0", "字节码确认 x-app-version 头为 3.55.0")
        XCTAssertEqual(headers["appVersion"], "3.56.0")
        XCTAssertEqual(headers["x-tsp-platform"], "2")
        XCTAssertEqual(headers["x-ca-signature-headers"], "x-ca-appcode,x-ca-key,x-ca-nonce,x-ca-timestamp")
    }

    func testFix4CaGetSignatureHeadersAndCookieCapture() throws {
        let md5 = NgwSigner.md5Base64(Data())
        let dateStr = "Mon, 01 Jan 2024 12:00:00 GMT+00:00"
        // GET（bodyNonEmpty=false）StringToSign 第 4 行必须与实际发出的 content-type 头一致（非空）
        let stsGet = CaGatewaySigner.stringToSign(
            method: "GET", path: "/api/v1/user/account/secret", contentMD5: md5, bodyNonEmpty: false,
            dateStr: dateStr, addCaSignHeaders: true, nonce: "n1", ts: "t1", query: "scene=login"
        )
        let lines = stsGet.components(separatedBy: "\n")
        XCTAssertEqual(lines[3], CaGatewaySigner.jsonContentType, "GET StringToSign 第4行必须非空，否则网关按 content-type 头验签失败返回 403")

        // 空 token / 空 txCookie 不发对应头；非空才发
        let hEmpty = CaGatewaySigner.buildHeaders(
            method: "GET", path: "/api/v1/user/account/secret", query: "scene=login",
            body: nil, addCaSignHeaders: true, appDevSn: "cf363eea3adb6b44",
            token: "", txCookie: "", nonce: "n1", ts: "t1"
        )
        XCTAssertNil(hEmpty["token"])
        XCTAssertNil(hEmpty["authorization"])
        XCTAssertNil(hEmpty["txcookie"])
        XCTAssertEqual(hEmpty["content-type"], CaGatewaySigner.jsonContentType)
        XCTAssertEqual(hEmpty["gl_dev_model"], "BRA-AL00")
        XCTAssertEqual(hEmpty["gl_dev_brand"], "huawei")
        let secRaw = try XCTUnwrap(hEmpty["sweet_security_info"])
        XCTAssertFalse(secRaw.isEmpty, "sweet_security_info 不应为空串")
        let secObj = try JSONSerialization.jsonObject(with: Data(secRaw.utf8)) as? [String: Any]
        XCTAssertEqual(secObj?["geelyDeviceId"] as? String, "cf363eea3adb6b44")
        XCTAssertEqual(secObj?["appSignature"] as? String, "4A25003CFDA7F61BC387C182551D5681")

        let hFull = CaGatewaySigner.buildHeaders(
            method: "GET", path: "/auth/accessCode", query: "clientId=1276520006489870336",
            body: nil, addCaSignHeaders: true, appDevSn: "cf363eea3adb6b44",
            token: "TOK123", txCookie: "TXC456", nonce: "n1", ts: "t1"
        )
        XCTAssertEqual(hFull["token"], "TOK123")
        XCTAssertEqual(hFull["authorization"], "TOK123")
        XCTAssertEqual(hFull["txcookie"], "TXC456")

        // txcookie 响应头提取（直读响应头 + Set-Cookie 解析）
        XCTAssertEqual(CaGatewaySigner.extractTxCookie(from: ["TxCookie": " direct_tok "]), "direct_tok")
        XCTAssertEqual(CaGatewaySigner.extractTxCookie(from: ["Set-Cookie": "acw_tc=abc; path=/; HttpOnly, txcookie=cook_tok_9; path=/"]), "cook_tok_9")
        XCTAssertEqual(CaGatewaySigner.extractTxCookie(from: ["Set-Cookie": "not_txcookie=wrong; path=/"]), "")
        XCTAssertEqual(CaGatewaySigner.extractTxCookie(from: [:]), "")
    }

    func testCaSortedQueryAndPostBodySignature() {
        XCTAssertEqual(CaGatewaySigner.sortedQueryString("b=2&a=hello world&c=a*b"), "a=hello+world&b=2&c=a*b")
        let body = Data("{\"mobile\":\"13800000000\",\"scene\":\"login\"}".utf8)
        let md5 = NgwSigner.md5Base64(body)
        let dateStr = "Mon, 01 Jan 2024 12:00:00 GMT+00:00"
        let sts = CaGatewaySigner.stringToSign(
            method: "POST", path: "/api/v1/message/sendSmsCode", contentMD5: md5, bodyNonEmpty: true,
            dateStr: dateStr, addCaSignHeaders: false, nonce: "n", ts: "t", query: ""
        )
        XCTAssertTrue(sts.hasPrefix("POST\napplication/json; charset=utf-8\n\(md5)\napplication/json; charset=utf-8\nMon, 01 Jan 2024 12:00:00 GMT+00:00\n/api/v1/message/sendSmsCode"),
                      "body 非空且 addCaSignHeaders=false 时，第 4 行应为 content-type 且不含 x-ca-* 段")
    }

    // MARK: 5. RSA PKCS1 密码加密（运行时生成 2048 位密钥对做加密→解密往返 + PEM 剥头测试）

    func testRsaPkcs1PasswordEncryptionRoundTrip() throws {
        let tag = Data("com.rstar.tests.rsa.unit".utf8) as CFData
        let keyAttrs: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits as String: 2048,
            kSecAttrIsPermanent as String: false,
        ]
        let pubAttrs: [String: Any] = [
            kSecAttrIsPermanent as String: false,
        ]
        var err: Unmanaged<CFError>?
        guard let privKey = SecKeyCreateRandomKey(keyAttrs as CFDictionary, &err),
              let pubKey = SecKeyCopyPublicKey(privKey) else {
            XCTFail("无法生成测试 RSA 密钥对")
            return
        }
        _ = tag; _ = pubAttrs

        guard let spkiDer = SecKeyCopyExternalRepresentation(pubKey, &err) as Data? else {
            XCTFail("无法导出公钥外部表示")
            return
        }

        // 测试 1：直接传 DER Base64（无 PEM 头尾）
        let b64 = spkiDer.base64EncodedString()
        let pwd = "Rstar@Test2026!#密码"
        guard let enc1 = GeelyCrypto.rsaEncryptPassword(publicKeyRaw: b64, plainPassword: pwd) else {
            XCTFail("RSA PKCS1 加密返回 nil")
            return
        }
        let enc1Data = Data(base64Encoded: enc1)!
        let dec1 = SecKeyCreateDecryptedData(privKey, .rsaEncryptionPKCS1, enc1Data as CFData, &err) as Data?
        XCTAssertEqual(dec1.flatMap { String(data: $0, encoding: .utf8) }, pwd)

        // 测试 2：传带 PEM 头尾与换行的公钥（公网 secret 接口返回格式）
        var pemBody = ""
        var idx = b64.startIndex
        while idx < b64.endIndex {
            let next = b64.index(idx, offsetBy: 64, limitedBy: b64.endIndex) ?? b64.endIndex
            pemBody += String(b64[idx..<next]) + "\n"
            idx = next
        }
        let pem = "-----BEGIN PUBLIC KEY-----\n\(pemBody)-----END PUBLIC KEY-----\n"
        XCTAssertEqual(GeelyCrypto.stripPemToBase64(pem), b64)

        guard let enc2 = GeelyCrypto.rsaEncryptPassword(publicKeyRaw: pem, plainPassword: pwd) else {
            XCTFail("PEM 格式 RSA 加密失败")
            return
        }
        let enc2Data = Data(base64Encoded: enc2)!
        let dec2 = SecKeyCreateDecryptedData(privKey, .rsaEncryptionPKCS1, enc2Data as CFData, &err) as Data?
        XCTAssertEqual(dec2.flatMap { String(data: $0, encoding: .utf8) }, pwd)
        XCTAssertNotEqual(enc1, enc2, "RSA PKCS#1 v1.5 每次加密带随机填充，密文不应相同")
    }

    // MARK: 6. 极验 URL 参数编码与 data JSON 键类型

    func testCaptchaURLParameters() throws {
        let ch = "00000000-1111-2222-3333-444444444444"
        let url = try XCTUnwrap(CaptchaViewController.buildCaptchaURL(challenge: ch))
        XCTAssertTrue(url.absoluteString.hasPrefix("https://captcha4.geely.com/www/gt4-index.html?data="))
        XCTAssertFalse(url.absoluteString.contains("+"), "空格必须编码为 %20，不允许残留 + 号")

        let encoded = String(url.absoluteString.split(separator: "=").dropFirst().joined(separator: "="))
        // 将 %20 还原回空格后用标准解码
        let plusRestored = encoded.replacingOccurrences(of: "%20", with: " ")
        let jsonText = try XCTUnwrap(plusRestored.removingPercentEncoding)
        let obj = try JSONSerialization.jsonObject(with: Data(jsonText.utf8)) as? [String: Any]
        let dict = try XCTUnwrap(obj)
        XCTAssertEqual(dict["captchaId"] as? String, "37c5534e44ee98e72fe04e55a4431f01")
        XCTAssertEqual(dict["challenge"] as? String, ch)
        XCTAssertEqual(dict["outside"] as? Bool, true)
        XCTAssertEqual((dict["displayMode"] as? NSNumber)?.intValue, 1)
        XCTAssertEqual((dict["timeout"] as? NSNumber)?.intValue, 5000)
        XCTAssertNotNil(dict["apiServers"] as? [Any], "apiServers 必须是 JSON 数组")
        XCTAssertNotNil(dict["staticServers"] as? [Any], "staticServers 必须是 JSON 数组")
    }

    // MARK: 4.1 FIX5 accessCode p4=false 签名与请求头一致性（严格对齐原版 MainActivity.caCall p4=false）

    func testFix5CaAccessCodeP4FalseHeadersAndSignature() {
        let nonce = "00000000-1111-2222-3333-444444444444"
        let ts = "1700000000000"
        let date = Date(timeIntervalSince1970: 1704110400) // 2024-01-01 12:00:00 GMT
        let dateStr = CaGatewaySigner.caDateHeader(date)

        let expectedSts = "GET\n" +
            "application/json; charset=utf-8\n" +
            "\n" +
            "\n" +
            "Mon, 01 Jan 2024 12:00:00 GMT+00:00\n" +
            "/auth/accessCode?clientId=1276520006489870336"
        let sts = CaGatewaySigner.stringToSign(
            method: "GET", path: "/auth/accessCode", contentMD5: "1B2M2Y8AsgTpgAmY7PhCfg==", bodyNonEmpty: false,
            dateStr: dateStr, addCaSignHeaders: false, nonce: nonce, ts: ts,
            query: "clientId=1276520006489870336"
        )
        XCTAssertEqual(sts, expectedSts)
        let expectedSig = "oYHNp26eLXTtMmsGvWSPGfPRGk5hHHtxjCbFZ+9NLqU="
        XCTAssertEqual(CaGatewaySigner.signatureBase64(stringToSign: sts), expectedSig)

        let h = CaGatewaySigner.buildHeaders(
            method: "GET", path: "/auth/accessCode", query: "clientId=1276520006489870336",
            body: nil, addCaSignHeaders: false, appDevSn: "cf363eea3adb6b44",
            token: "ACC_TOKEN", txCookie: "", nonce: nonce, ts: ts, date: date
        )
        XCTAssertEqual(h["x-ca-signature"], expectedSig)
        XCTAssertEqual(h["x-ca-appcode"], "geely-app-user")
        XCTAssertEqual(h["x-ca-key"], "204397973")
        XCTAssertEqual(h["x-ca-signature-headers"], "")
        XCTAssertNil(h["content-md5"], "p4=false 且无 body 时原版不发 content-md5")
        XCTAssertNil(h["content-type"], "p4=false 且无 body 时原版不发 content-type")
        XCTAssertEqual(h["token"], "ACC_TOKEN")
        XCTAssertEqual(h["authorization"], "ACC_TOKEN")
        XCTAssertNil(h["txcookie"], "txCookie 清空后不应发送 txcookie 头")
    }

}

// MARK: - fix8 车况规范化（Ngw.normalize）与车辆域请求参数单测

final class GeelyVehicleDataFix8Tests: XCTestCase {

    func testTripPageBodyNumericAndWindow() {
        let nowMs: Int64 = 1_700_000_000_000
        let body = GeelyNgwClient.makeTripPageBody(nowMs: nowMs, current: 1, pageSize: 20)
        XCTAssertEqual(body.count, 4, "行程请求体只能有 current/pageSize/startTime/endTime 四个键")
        XCTAssertNil(body["vin"], "原版 trips 请求体绝不传 vin")
        XCTAssertNil(body["startTime"] as? String, "startTime 必须是数字而不是空字符串")
        XCTAssertEqual((body["current"] as? NSNumber)?.intValue, 1)
        XCTAssertEqual((body["pageSize"] as? NSNumber)?.intValue, 20)
        XCTAssertEqual((body["startTime"] as? NSNumber)?.int64Value, nowMs - 2_592_000_000)
        XCTAssertEqual((body["endTime"] as? NSNumber)?.int64Value, nowMs)

        let data = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        let jsonStr = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        XCTAssertTrue(jsonStr.contains("\"startTime\":1697408000000"), "序列化 JSON 中 startTime 应为 30 天前毫秒整数，实际: \(jsonStr)")
    }

    func testTripHostsOrderAlignedWithOriginal() {
        XCTAssertEqual(GeelyNgwClient.tripHosts, [
            "https://gric-g-static.geely.com",
            "https://gric-hf-static.geely.com",
            "https://gric-hf-api.geely.com",
            "https://gric-g-api.geely.com",
        ])
    }

    func testNormalizeTspHostVariants() {
        XCTAssertEqual(GeelyNgwClient.normalizeTspHost(""), "https://gric-g-api.geely.com")
        XCTAssertEqual(GeelyNgwClient.normalizeTspHost("gric-g-api.geely.com"), "https://gric-g-api.geely.com")
        XCTAssertEqual(GeelyNgwClient.normalizeTspHost("gric-hf-api.geely.com/"), "https://gric-hf-api.geely.com")
        XCTAssertEqual(GeelyNgwClient.normalizeTspHost("https://custom.example.com/"), "https://custom.example.com")
    }

    func testNormalizeFlatVehicleStatusPayload() {
        let flat: [String: Any] = [
            "odometer": 12345,
            "fuelLevel": 52,
            "combinedDistanceToEmpty": 486,
            "interiorTemp": 24.5,
            "exteriorTemp": 18,
            "engineStatus": "2",
            "latitude": 30.28,
            "longitude": 120.15,
            "updateTime": 1_798_000_000_000,
            "speed": 0,
            "tyrePressureFl": 235,
            "tyrePressureFr": 236,
            "tyrePressureRl": 231,
            "tyrePressureRr": 232,
        ]
        let norm = GeelyNgwClient.normalizeVehicleData(flat)
        let vs = norm["vehicleStatus"] as? [String: Any]
        XCTAssertNotNil(vs, "顶层必须包含 vehicleStatus 嵌套结构，否则前端 render() 全部显示 --")
        XCTAssertEqual(vs?["updateTime"] as? String, "1798000000000")

        let basic = vs?["basicVehicleStatus"] as? [String: Any]
        XCTAssertEqual((basic?["distanceToEmpty"] as? NSNumber)?.intValue, 486)
        XCTAssertEqual(basic?["engineStatus"] as? String, "engine_on")
        let pos = basic?["position"] as? [String: String]
        XCTAssertEqual(pos?["latitude"], "30.28")
        XCTAssertEqual(pos?["longitude"], "120.15")

        let add = vs?["additionalVehicleStatus"] as? [String: Any]
        let running = add?["runningStatus"] as? [String: Any]
        XCTAssertEqual((running?["fuelLevel"] as? NSNumber)?.intValue, 52)

        let maint = add?["maintenanceStatus"] as? [String: Any]
        XCTAssertEqual((maint?["odometer"] as? NSNumber)?.intValue, 12345)
        XCTAssertEqual(maint?["tyreStatusDriver"] as? String, "235")
        XCTAssertEqual(maint?["tyreStatusPassenger"] as? String, "236")
        XCTAssertEqual(maint?["tyreStatusDriverRear"] as? String, "231")
        XCTAssertEqual(maint?["tyreStatusPassengerRear"] as? String, "232")

        let climate = add?["climateStatus"] as? [String: Any]
        XCTAssertEqual((climate?["interiorTemp"] as? NSNumber)?.doubleValue, 24.5)
        XCTAssertEqual((climate?["exteriorTemp"] as? NSNumber)?.intValue, 18)
    }

    func testNormalizeDeepNestedFallback() {
        let nested: [String: Any] = [
            "ext": [
                "status": [
                    "oilLevel": 41,
                    "cabTemp": 23,
                    "range": 380,
                    "engineStatusValue": 1,
                ] as [String: Any]
            ] as [String: Any]
        ]
        let norm = GeelyNgwClient.normalizeVehicleData(nested)
        let vs = norm["vehicleStatus"] as? [String: Any]
        let basic = vs?["basicVehicleStatus"] as? [String: Any]
        XCTAssertEqual((basic?["distanceToEmpty"] as? NSNumber)?.intValue, 380)
        XCTAssertEqual(basic?["engineStatus"] as? String, "engine_off")
        let add = vs?["additionalVehicleStatus"] as? [String: Any]
        XCTAssertEqual(((add?["runningStatus"] as? [String: Any])?["fuelLevel"] as? NSNumber)?.intValue, 41)
        XCTAssertEqual(((add?["climateStatus"] as? [String: Any])?["interiorTemp"] as? NSNumber)?.intValue, 23)
    }

    func testTyreBarAndFilterRules() {
        let barInput: [String: Any] = [
            "tyreFrontLeft": 2.36,
            "tyreFrontRight": 2.35,
            "tyreRearLeft": 2.31,
            "tyreRearRight": 2.32,
            "tyrePressureWarn": 235,
            "tyreTempFrontLeft": 35,
            "tyreUnit": 2,
        ]
        let t = GeelyNgwClient.tyreFill(barInput)
        XCTAssertEqual(t["tyreStatusDriver"], "236")
        XCTAssertEqual(t["tyreStatusPassenger"], "235")
        XCTAssertEqual(t["tyreStatusDriverRear"], "231")
        XCTAssertEqual(t["tyreStatusPassengerRear"], "232")
    }

    func testTyreTensAndWordSlots() {
        // 10~50 之间乘 10（如 23.6 bar*10 -> 236 kPa），driver/passenger 关键字定位轮位
        let tensInput: [String: Any] = [
            "tpms_pressure_driver": 23.6,
            "tpms_pressure_passenger": 24.1,
            "tpms_pressure_driver_rear": 22.8,
            "tpms_pressure_passenger_rear": 23.0,
        ]
        let t = GeelyNgwClient.tyreFill(tensInput)
        XCTAssertEqual(t["tyreStatusDriver"], "236")
        XCTAssertEqual(t["tyreStatusPassenger"], "241")
        XCTAssertEqual(t["tyreStatusDriverRear"], "228")
        XCTAssertEqual(t["tyreStatusPassengerRear"], "230")
        XCTAssertTrue(GeelyNgwClient.tyreFill(["fuelLevel": 50]).isEmpty)
    }

    func testWindowAndDoorLockMapping() {
        let input: [String: Any] = [
            "winPosDriver": "0",
            "winPosPassenger": "0.0",
            "winPosDriverRear": 25,
            "winPosPassengerRear": 50,
            "winStatusPassengerRear": "0",
            "centralLockingStatus": "0",
            "doorLockStatusDriver": 1,
        ]
        let norm = GeelyNgwClient.normalizeVehicleData(input)
        let add = ((norm["vehicleStatus"] as? [String: Any])?["additionalVehicleStatus"] as? [String: Any]) ?? [:]
        let climate = add["climateStatus"] as? [String: Any]
        XCTAssertEqual(climate?["winStatusDriver"] as? String, "2")
        XCTAssertEqual(climate?["winStatusPassenger"] as? String, "2")
        XCTAssertEqual(climate?["winStatusDriverRear"] as? String, "1")
        XCTAssertEqual(climate?["winStatusPassengerRear"] as? String, "0", "已有 winStatus* 时不被 winPos* 覆盖")

        let safety = add["drivingSafetyStatus"] as? [String: Any]
        XCTAssertEqual(safety?["doorLockStatusDriver"] as? String, "0", "centralLockingStatus=0 映射 doorLockStatusDriver='0'")

        let input2 = GeelyNgwClient.normalizeVehicleData(["centralLockingStatus": 1])
        let safety2 = (((input2["vehicleStatus"] as? [String: Any])?["additionalVehicleStatus"] as? [String: Any])?["drivingSafetyStatus"] as? [String: Any]) ?? [:]
        XCTAssertEqual(safety2["doorLockStatusDriver"] as? String, "1")
    }

    func testVehicleDomainHeadersUseVehicleTspAndOmitOta() {
        let vin = "LB37852Z0NZ123456"
        let meta = (vin: vin, seriesCode: "FS11-A1", series: "星瑞", brandCode: "", tspPlatform: "5", tspHost: "gric-g-api.geely.com")
        let url = "https://gric-g-api.geely.com/ms-vehicle-status/api/v2.0/vehicle/status/latest?latest=&target=new"
        let hGet = GeelyNgwClient.buildVehicleDomainHeaders(
            method: "GET", url: url, bodyData: nil, token: "TEST_TOKEN",
            meta: meta, includeContentType: false, deviceId: "DEV123"
        )
        XCTAssertEqual(hGet["x-tsp-platform"], "5", "必须按车辆 meta.tspPlatform 发送，不能写死 3")
        XCTAssertEqual(hGet["x-vehicle-brand"], "GEELY")
        XCTAssertEqual(hGet["x-vehicle-identifier"], GeelyCrypto.encryptVinCBC(vin))
        XCTAssertEqual(hGet["authorization"], "TEST_TOKEN")
        XCTAssertNil(hGet["content-type"], "原版 status GET 不带 content-type")
        XCTAssertNil(hGet["x-ota-version"], "原版 status 不带 x-ota-version")
        XCTAssertEqual((hGet["x-vehicle-series"] ?? "").isEmpty, false)
        let seriesDecoded = Data(base64Encoded: hGet["x-vehicle-series"] ?? "").flatMap { String(data: $0, encoding: .utf8) }
        XCTAssertEqual(seriesDecoded, "FS11-A1")
        XCTAssertNotNil(hGet["x-signature"])
        XCTAssertFalse(hGet["x-signature"]?.isEmpty ?? true)

        // 空 tspPlatform 回退 "3"；POST trips 带 content-type
        let metaEmptyTsp = (vin: vin, seriesCode: "FS11-A1", series: "星瑞", brandCode: "GEELY", tspPlatform: "", tspHost: "")
        let bodyData = try? JSONSerialization.data(withJSONObject: GeelyNgwClient.makeTripPageBody(nowMs: 1_700_000_000_000))
        let hPost = GeelyNgwClient.buildVehicleDomainHeaders(
            method: "POST", url: "https://gric-g-static.geely.com/ms-vehicle-trail/api/v1.0/journalLog/trip/listForPage",
            bodyData: bodyData ?? Data(), token: "T",
            meta: metaEmptyTsp, includeContentType: true, deviceId: "DEV123"
        )
        XCTAssertEqual(hPost["x-tsp-platform"], "3")
        XCTAssertEqual(hPost["content-type"], "application/json; charset=UTF-8")
        XCTAssertNotNil(hPost["x-signature"])
    }

    func testMetaCandidatesAndVinHolder() {
        let holder: [String: Any] = [
            "vinCode": "LB37852Z0NZ123456",
            "tsp": "4",
            "tspDomain": "gric-hf-api.geely.com",
        ]
        let root: [String: Any] = [
            "data": [
                ["vehicleInfo": holder as [String: Any]]
            ]
        ]
        let found = GeelyNgwClient.findVinHolderDict(in: root)
        XCTAssertNotNil(found)
        XCTAssertEqual(GeelyNgwClient.pickMetaStr(found ?? [:], ["tspPlatform", "tsp"]), "4")
        XCTAssertEqual(GeelyNgwClient.pickMetaStr(found ?? [:], ["tspHost", "tspDomain"]), "gric-hf-api.geely.com")
        XCTAssertEqual(GeelyNgwClient.scanPlateInAny(["car": ["licensePlate": "粤J12345"]]), "粤J12345")
    }

    func testParseDictLenientStringData() throws {
        let innerJson = "{\"odometer\":8888,\"fuelLevel\":45}"
        let parsed = GeelyNgwClient.parseDictLenient(innerJson)
        XCTAssertNotNil(parsed)
        XCTAssertEqual((parsed?["odometer"] as? NSNumber)?.intValue, 8888)
        let norm = GeelyNgwClient.normalizeVehicleData(parsed ?? [:])
        let maint = (((norm["vehicleStatus"] as? [String: Any])?["additionalVehicleStatus"] as? [String: Any])?["maintenanceStatus"] as? [String: Any]) ?? [:]
        XCTAssertEqual((maint["odometer"] as? NSNumber)?.intValue, 8888)
    }
}

