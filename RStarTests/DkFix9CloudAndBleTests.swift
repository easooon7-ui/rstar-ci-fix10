import XCTest
@testable import RStarCarControl

/// fix9 数字钥匙云端网关签名、钥匙行过滤、桥状态字段与蓝牙智能诊断字典离线单元测试
final class DkFix9CloudAndBleTests: XCTestCase {

    private let testHeaders: [String: String] = [
        "accept": "application/json; charset=UTF-8",
        "accept-language": "zh_CN",
        "authorization": "TEST_NG_TOKEN_ABC",
        "x-api-signature-nonce": "11111111-2222-3333-4444-555555555555",
        "x-api-signature-version": "2.1",
        "x-app-id": "GEELYCNCH001M0001",
        "x-app-version": "3.56.0",
        "x-platform": "Android",
        "x-timestamp": "1700000000000",
        "x-vehicle-brand": "GEELY",
    ]

    private let testUrl = "https://gric-hf-api.geely.com/ms-tsp-dkbs-geely/api/v2.0/app/digital-key-center/key-list"

    private var testBody: Data {
        return Data(#"{"deviceId":"DEV123","vin":"LB37852D0PS000001"}"#.utf8)
    }

    func testGatewayStringToSignMatchesSmaliLayout() {
        let sts = DkCloudClient.dkGatewayStringToSign(
            method: "POST", urlString: testUrl, headers: testHeaders, body: testBody
        )
        let expected = "accept-language:zh_CN\n"
            + "authorization:TEST_NG_TOKEN_ABC\n"
            + "x-api-signature-nonce:11111111-2222-3333-4444-555555555555\n"
            + "x-api-signature-version:2.1\n"
            + "x-app-id:GEELYCNCH001M0001\n"
            + "x-app-version:3.56.0\n"
            + "x-platform:Android\n"
            + "x-timestamp:1700000000000\n"
            + "x-vehicle-brand:GEELY\n"
            + "nZbOV7qxE0GCfhWdCBTaBA==\n"
            + "POST\n"
            + "/ms-tsp-dkbs-geely/api/v2.0/app/digital-key-center/key-list"
        XCTAssertEqual(sts, expected)
        XCTAssertFalse(sts.contains("accept:application/json"), "非白名单 accept 头不得参与网关签名")
    }

    func testGatewaySignatureHmacSha256Base64Vector() {
        let sig = DkCloudClient.dkGatewaySignature(
            method: "POST", urlString: testUrl, headers: testHeaders, body: testBody
        )
        // 基准值由 Python hmac.new(b"e70024ed24bda3cbd4a6295ed3fac5aa", sts, sha256) 独立计算
        XCTAssertEqual(sig, "L08gOAep4//fiNz/yGIxVKeEL2b3tTMO2S6aZufY1W4=")
    }

    func testSignVariantMessageFormatsForRepushAndAuth() {
        XCTAssertEqual(DkCloudClient.signVariantMessage(a: "DK123", b: "VIN456", c: "TEM789", mode: 0), "[DK123, VIN456, TEM789]")
        XCTAssertEqual(DkCloudClient.signVariantMessage(a: "DK123", b: "VIN456", c: "TEM789", mode: 1), "DK123,VIN456,TEM789")
        XCTAssertEqual(DkCloudClient.signVariantMessage(a: "DK123", b: "VIN456", c: "TEM789", mode: 2), "DK123VIN456TEM789")
        XCTAssertEqual(DkCloudClient.signVariantMessage(a: "DK123", b: "VIN456", c: "TEM789", mode: 3), "DK123|VIN456|TEM789")
    }

    func testCollectKeyRowsFiltersForeignVin() {
        let payload: [String: Any] = [
            "code": "0000",
            "data": [
                "records": [
                    ["dkId": "DK_SELF_1", "vin": "VIN_SELF", "temId": "T1"],
                    ["dkId": "DK_OTHER", "vin": "VIN_OTHER", "temId": "T2"],
                    ["dkId": "DK_SELF_2", "vin": "vin_self", "temId": "T3"],
                ]
            ],
        ]
        let rows = DkCloudClient.collectKeyRows(from: payload, currentVin: "VIN_SELF")
        XCTAssertEqual(rows.count, 2, "必须过滤掉其它 VIN 的钥匙行并保留大小写归一后的本车 VIN 行")
        for r in rows {
            XCTAssertNotEqual(r["dkId"] as? String, "DK_OTHER")
        }
    }

    func testDkStateJsonContainsRequiredFrontendKeys() {
        let raw = DkCloudClient.shared.callDk("state", "")
        let obj = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any]
        let st = obj ?? nil
        XCTAssertNotNil(st, "dkc('state') 必须返回可解析 JSON 对象")
        guard let s = st else { return }
        XCTAssertNotNil(s["hasToken"] as? Bool, "stateJson 必须含布尔 hasToken（前端 refreshCloud 据此设置 S.logged）")
        XCTAssertNotNil(s["vin"] as? String, "stateJson 必须含字符串 vin")
        XCTAssertNotNil(s["busy"] as? Bool)
        XCTAssertNotNil(s["lastOk"] as? Bool)
        XCTAssertNotNil(s["ready"] as? Bool)
        XCTAssertNotNil(s["msg"] as? String)
    }

    func testDiagnoseDictContainsAllRequiredBooleanFlags() {
        let dg = DkBleManager.shared.diagnoseDict()
        let requiredBools = [
            "btSupported", "btEnabled", "btPermission",
            "locationEnabled", "locationPermission", "hasPermission", "locationAlways",
            "batteryUnrestricted", "powerSaveMode", "hasLocalKey", "isDk15",
        ]
        for k in requiredBools {
            XCTAssertNotNil(dg[k] as? Bool, "diagnose 字段 \(k) 必须为 Bool，否则前端 dTrue 会误判未开启")
        }
        XCTAssertEqual(dg["btSupported"] as? Bool, true)
        XCTAssertEqual(dg["batteryUnrestricted"] as? Bool, true)
        XCTAssertEqual(dg["powerSaveMode"] as? Bool, false)
        XCTAssertNotNil(dg["missingPermissions"] as? [String])
    }

    func testBundleAndOpenSettingBridgeShape() {
        let rawBundle = DkCloudClient.shared.callDk("bundle", "")
        let b = (try? JSONSerialization.jsonObject(with: Data(rawBundle.utf8))) as? [String: Any]
        XCTAssertNotNil(b?["ok"] as? Bool)
        XCTAssertNotNil(b?["ready"] as? Bool)
        XCTAssertNotNil(b?["protocol"] as? String)

        let openRes = DkBleManager.shared.performOpenSetting(targetRaw: "{\"target\":\"battery\"}")
        let o = (try? JSONSerialization.jsonObject(with: Data(openRes.utf8))) as? [String: Any]
        XCTAssertEqual(o?["ok"] as? Bool, true)
    }
}
