import SwiftUI
import UIKit

/// 根 SwiftUI 视图：通过 `UIViewControllerRepresentable` 承载正式 `WebContainerViewController`
/// （统一调度 WKWebView 桥、原生 3D 容器、真模糊磨砂弹窗层与液态玻璃原生底栏，杜绝双 WebView 并存）。
struct RStarRootView: View {
    var body: some View {
        ZStack {
            Color(red: 0.06, green: 0.07, blue: 0.09)
                .ignoresSafeArea()
            WebContainerRepresentable()
                .ignoresSafeArea()
        }
        .ignoresSafeArea()
        .onOpenURL { url in
            // t80：小组件 iOS 15–16 Link 深链回退（rstar://widget?cmd=...）统一由共享存储层解析并写 widget_cmd
            _ = WidgetSharedStore.shared.handleDeepLink(url)
        }
    }
}

struct WebContainerRepresentable: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> WebContainerViewController {
        return WebContainerViewController()
    }

    func updateUIViewController(_ uiViewController: WebContainerViewController, context: Context) {
        // 生命周期、安全区与主题回调由 WebContainerViewController 自身维护
    }

    static func dismantleUIViewController(_ uiViewController: WebContainerViewController, coordinator: ()) {
        // 释放 WebView 代理与消息处理器引用
        uiViewController.webView.navigationDelegate = nil
        uiViewController.webView.uiDelegate = nil
    }
}
