import SwiftUI
import UIKit

/// 用于单元测试定位主 App Bundle（Bundle(for: RStarBundleMarker.self)）
public final class RStarBundleMarker {}

/// iOS 端全局常量（与 IOS_PORT_SPEC.md 对齐；打包进 .app 的资源子目录名为 AppRes，避开 Apple 保留名 Resources）
enum RStarConfig {
    static let bundleId = "com.rstar.carcontrol"
    static let appGroup = "group.com.rstar.carcontrol"
    static let urlScheme = "rstar"
    static let virtualHost = "appassets.rstar.local"
    static let resourceSubdir = "AppRes"
}

@main
struct RStarApp: App {
    init() {
        // 防止冷启动、场景切换与切 Tab 时底层窗口闪白
        let bg = UIColor(red: 0.06, green: 0.07, blue: 0.09, alpha: 1.0)
        UIWindow.appearance().backgroundColor = bg
        UIScrollView.appearance().backgroundColor = .clear

        // t76：注册吉利云控、白名单 webGet 代理与 CoreLocation 定位桥（各自幂等）
        GeelyNgwClient.shared.registerBridges()
        SafeWebProxy.shared.registerBridges()
        LocationBridge.shared.registerBridges()
        // t77：注册数字钥匙云端协议与 CoreBluetooth 蓝牙数字钥匙桥（内部幂等）
        DkBleManager.shared.registerBridges()
    }

    var body: some Scene {
        WindowGroup {
            RStarRootView()
                .ignoresSafeArea()
                .preferredColorScheme(nil)
        }
    }
}
