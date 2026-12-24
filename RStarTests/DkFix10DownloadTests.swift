import XCTest
@testable import RStarCarControl

/// fix10 回归测试：DK1.5 三要素判定（对齐原版 materialOk）与 rowPriority 优先级、state 桥结构。
/// 说明：仅包含确定性同步断言，不触发真实云端网络任务，确保模拟器单测稳定无跨用例污染。
final class DkFix10DownloadTests: XCTestCase {

    func testMaterialReadyRequiresFullDk15Triple() {
        // 只有 digitalKey 残缺物料 -> false（绝不算就绪）
        XCTAssertFalse(DkCloudClient.materialReady([
            "protocol": "dk15",
            "digitalKey": "DKVAL",
        ]))
        // 只有 digitalKey + communicateKey 二要素（缺 identityKey） -> false（原版 DK1.5 必须两者皆有）
        XCTAssertFalse(DkCloudClient.materialReady([
            "protocol": "dk15",
            "digitalKey": "DKVAL",
            "communicateKey": "COMMVAL",
        ]))
        // 只有 digitalKey + identityKey 二要素（缺 communicateKey） -> false
        XCTAssertFalse(DkCloudClient.materialReady([
            "protocol": "dk15",
            "digitalKey": "DKVAL",
            "identityKey": "IDENTVAL",
        ]))
        // 三要素齐全 -> true
        XCTAssertTrue(DkCloudClient.materialReady([
            "protocol": "dk15",
            "digitalKey": "DKVAL",
            "identityKey": "IDENTVAL",
            "communicateKey": "COMMVAL",
        ]))
        // 兼容大小写键名（communicatekey / identitykey）-> true
        XCTAssertTrue(DkCloudClient.materialReady([
            "protocol": "dk15",
            "digitalkey": "DKVAL",
            "identitykey": "IDENTVAL",
            "communicatekey": "COMMVAL",
        ]))
        // DK2.0 证书物料只需 digitalKey 非空即可满足 materialReady
        XCTAssertTrue(DkCloudClient.materialReady([
            "protocol": "dk20",
            "digitalKey": "DKVAL",
        ]))
    }

    func testMaterialScoreMonotonicByCompleteness() {
        let partial: [String: Any] = ["protocol": "dk15", "digitalKey": "DKVAL"]
        let full: [String: Any] = ["protocol": "dk15", "digitalKey": "DKVAL", "identityKey": "IK", "communicateKey": "CK"]
        XCTAssertLessThan(DkCloudClient.materialScore(partial), DkCloudClient.materialScore(full))
        XCTAssertGreaterThanOrEqual(DkCloudClient.materialScore(full), 100)
    }

    func testRowPriorityPrefersActiveOwnerRow() {
        let rLow: [String: Any] = ["dkId": "DK_LOW", "dkStatus": "1"]
        let rHigh: [String: Any] = ["dkId": "DK_HIGH", "dkStatus": "4", "identityKey": "IK", "digitalKey": "DK"]
        XCTAssertGreaterThan(DkCloudClient.rowPriorityScore(rHigh), DkCloudClient.rowPriorityScore(rLow))
        let sorted = [rLow, rHigh].sorted { DkCloudClient.rowPriorityScore($0) > DkCloudClient.rowPriorityScore($1) }
        XCTAssertEqual(sorted.first?["dkId"] as? String, "DK_HIGH")
    }

    func testStateBridgeShapeContainsReadyBusyLastOk() {
        let raw = DkCloudClient.shared.callDk("state", "")
        let obj = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [String: Any]
        XCTAssertNotNil(obj)
        XCTAssertNotNil(obj?["busy"] as? Bool)
        XCTAssertNotNil(obj?["ready"] as? Bool)
        XCTAssertNotNil(obj?["lastOk"] as? Bool)
        XCTAssertNotNil(obj?["msg"] as? String)
    }
}
