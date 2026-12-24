import XCTest
@testable import RStarCarControl

final class RStarBundleTests: XCTestCase {
    private var appBundle: Bundle {
        Bundle(for: RStarBundleMarker.self)
    }

    private func findBundledResource(_ subpaths: [String]) -> URL? {
        guard let base = appBundle.resourceURL else { return nil }
        for sub in subpaths {
            let u = base.appendingPathComponent(sub)
            if FileManager.default.fileExists(atPath: u.path) {
                return u
            }
        }
        return nil
    }

    func testIndexHtmlIsRealPageNotStub() throws {
        let url = try XCTUnwrap(
            findBundledResource(["AppRes/index.html", "Resources/index.html"]),
            "Bundle 内未找到 index.html（AppRes 或 Resources 子目录）"
        )
        let data = try Data(contentsOf: url)
        XCTAssertGreaterThan(data.count, 100_000, "index.html 疑似 114B 假壳或空文件，实际 \(data.count) B")
        let text = String(decoding: data, as: UTF8.self).lowercased()
        XCTAssertTrue(text.contains("<html"))
        XCTAssertTrue(text.contains("app.js"))
    }

    func testCoreAssetsBundled() throws {
        let glbPlain = findBundledResource(["AppRes/car_native.glb", "Resources/car_native.glb"])
        let glbEnc = findBundledResource(["AppRes/enc3d/car_native.glb.enc", "Resources/enc3d/car_native.glb.enc"])
        XCTAssertTrue(glbPlain != nil || glbEnc != nil, "车模 GLB 或其密文未打进包")

        let uiCss = try XCTUnwrap(findBundledResource(["AppRes/ui.css", "Resources/ui.css"]), "ui.css 未打进包")
        XCTAssertTrue(FileManager.default.fileExists(atPath: uiCss.path), "ui.css 路径不可访问")
    }

    func testConfigurationConstants() {
        XCTAssertEqual(RStarConfig.bundleId, "com.rstar.carcontrol")
        XCTAssertEqual(RStarConfig.appGroup, "group.com.rstar.carcontrol")
        XCTAssertEqual(RStarConfig.urlScheme, "rstar")
        let iconName = appBundle.object(forInfoDictionaryKey: "CFBundleIconName") as? String
        XCTAssertEqual(iconName, "AppIcon")
    }
}
