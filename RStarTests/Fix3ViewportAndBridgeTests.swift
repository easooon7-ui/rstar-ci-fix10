import XCTest
import SwiftUI
import UIKit
import WebKit
@testable import RStarCarControl

/// FIX3 专项测试与几何诊断
final class Fix3ViewportAndBridgeTests: XCTestCase {

    func test01CaptchaGT4HandlerRegisteredAndCallable() {
        let ch = "0123456789abcdef0123456789abcdef"
        XCTAssertNotNil(CaptchaViewController.buildCaptchaURL(challenge: ch))
        let vc = CaptchaViewController(nibName: nil, bundle: nil)
        vc.loadViewIfNeeded()
        guard let wv = vc.view.subviews.compactMap({ $0 as? WKWebView }).first else {
            XCTFail("CaptchaViewController 未挂载 WKWebView")
            return
        }
        let exp = expectation(description: "post gt4 ready")
        wv.evaluateJavaScript("""
        (function(){
          try {
            if (!(window.webkit && window.webkit.messageHandlers)) return "NO_WEBKIT_MSG";
            var h = window.webkit.messageHandlers['gt' + '4' + 'Notify'];
            if (!h || typeof h.postMessage !== 'function') return "NO_GT4_HANDLER";
            h.postMessage(JSON.stringify({type: "ready", data: {ready: 0}}));
            return "OK";
          } catch(e) { return "ERR:" + String(e); }
        })()
        """) { res, err in
            print("[FIX3_CAPTCHA_PROBE] res=\(String(describing: res)) err=\(String(describing: err))")
            XCTAssertEqual(res as? String, "OK", "极验原生桥必须已注入并可成功投递 ready 消息")
            exp.fulfill()
        }
        wait(for: [exp], timeout: 10)
    }

    func test02GlassNavVisibilityDecoupling() {
        let nav = GlassNavOverlay(frame: CGRect(x: 40, y: 700, width: 226, height: 75))
        nav.setPageSuppressNav(true)
        nav.onKeyboard(0)
        nav.nativeKeyboardVisible = false
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        XCTAssertTrue(nav.isHidden, "登录页 pageSuppressNav=true 时底栏必须隐藏")

        nav.setPageSuppressNav(false)
        nav.onTab("pHome")
        RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        XCTAssertFalse(nav.isHidden, "首页解除抑制后底栏应显示")

        nav.onKeyboard(1)
        RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        XCTAssertTrue(nav.isHidden, "前端桥 onKeyboard(1) 应隐藏底栏")

        nav.onKeyboard(0)
        RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        XCTAssertFalse(nav.isHidden, "前端桥 onKeyboard(0) 且未抑制时应恢复显示")

        nav.nativeKeyboardVisible = true
        XCTAssertTrue(nav.isHidden)
        nav.nativeKeyboardVisible = false
        XCTAssertFalse(nav.isHidden)

        nav.updateGeometryFromWeb(barRect: CGRect(x: 41, y: 743, width: 226, height: 75), plusRect: CGRect(x: 277, y: 743, width: 75, height: 75))
        nav.layoutIfNeeded()
        XCTAssertEqual(nav.frame.height, 75, accuracy: 0.5)
        XCTAssertTrue(nav.tabGeom().contains(","))
    }

    private func evaluateJSONString(_ wv: WKWebView, js: String) -> String? {
        var out: String? = nil
        let e = expectation(description: "eval")
        wv.evaluateJavaScript(js) { r, err in
            out = (r as? String) ?? "ERR:\(String(describing: err))"
            e.fulfill()
        }
        wait(for: [e], timeout: 10)
        return out
    }

    private let probeJS = """
    (function(){
      var t = document.getElementById('tabbar');
      var lg = document.querySelector('.logo-img');
      var st = document.getElementById('setup');
      function r(el){ if(!el) return null; var b=el.getBoundingClientRect(); return [Math.round(b.left*10)/10,Math.round(b.top*10)/10,Math.round(b.width*10)/10,Math.round(b.height*10)/10]; }
      return JSON.stringify({
        iw: window.innerWidth, ih: window.innerHeight, dpr: window.devicePixelRatio,
        vv: window.visualViewport ? [Math.round(window.visualViewport.height*10)/10, Math.round(window.visualViewport.offsetTop*10)/10, window.visualViewport.scale] : null,
        htmlH: document.documentElement.clientHeight,
        bodyH: document.body ? document.body.clientHeight : 0,
        tabbar: r(t), logo: r(lg), setup: r(st), hero: r(document.querySelector('.hero')),
        ctVar: getComputedStyle(document.documentElement).getPropertyValue('--top'),
        bodyBg: getComputedStyle(document.body).backgroundColor,
        cls: document.documentElement.className
      });
    })()
    """

    /// A 组：纯 UIKit 直接挂 WebContainerViewController 到全屏 window
    func test03UIKitWebContainerGeometry() {
        let screen = UIScreen.main.bounds
        let win = UIWindow(frame: screen)
        let rootVC = UIViewController()
        win.rootViewController = rootVC
        win.makeKeyAndVisible()

        let vc = WebContainerViewController(nibName: nil, bundle: nil)
        rootVC.addChild(vc)
        vc.view.frame = rootVC.view.bounds
        rootVC.view.addSubview(vc.view)
        vc.didMove(toParent: rootVC)
        rootVC.view.layoutIfNeeded()

        RunLoop.current.run(until: Date().addingTimeInterval(4.5))

        let sv = vc.webView.scrollView
        print("[DIAG_UIKIT] screen=\(String(describing: screen)) win.bounds=\(String(describing: win.bounds))")
        print("[DIAG_UIKIT] vc.view.frame=\(String(describing: vc.view.frame)) bounds=\(String(describing: vc.view.bounds)) safe=\(vc.view.safeAreaInsets)")
        print("[DIAG_UIKIT] webView.frame=\(String(describing: vc.webView.frame)) ci=\(sv.contentInset) adj=\(sv.adjustedContentInset) off=\(sv.contentOffset)")
        print("[DIAG_UIKIT] metalStageCustomFrame=\(String(describing: vc.metalStageCustomFrame)) metalStage.frame=\(String(describing: vc.metalStageView.frame))")
        print("[DIAG_UIKIT] JS=\(evaluateJSONString(vc.webView, js: probeJS) ?? "nil")")

        // B 组对照实验：手动施加 contentInset(top:132, bottom:148) 验证是否能复现真机黑边（0.05s 读原始效果，0.6s 后看 guard 自动恢复）
        vc.insetSanityEnabledForTesting = false
        sv.contentInset = UIEdgeInsets(top: 132, left: 0, bottom: 148, right: 0)
        sv.contentOffset = CGPoint(x: 0, y: -132)
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        print("[DIAG_UIKIT_INSET_EXP_T005] immediate ci=\(sv.contentInset) adj=\(sv.adjustedContentInset) JS=\(evaluateJSONString(vc.webView, js: probeJS) ?? "nil")")
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        print("[DIAG_UIKIT_INSET_EXP_T065] after 0.65s (guard active) ci=\(sv.contentInset) adj=\(sv.adjustedContentInset) JS=\(evaluateJSONString(vc.webView, js: probeJS) ?? "nil")")
        vc.insetSanityEnabledForTesting = true
        sv.contentInset = .zero

        vc.view.removeFromSuperview()
        vc.removeFromParent()
        win.isHidden = true
    }

    /// C 组：完整 SwiftUI `RStarRootView` 通过 UIHostingController 挂进 window（完全复刻 App 生产根视图）
    func test04SwiftUIRootViewGeometry() {
        let screen = UIScreen.main.bounds
        let win = UIWindow(frame: screen)
        let host = UIHostingController(rootView: RStarRootView())
        win.rootViewController = host
        win.makeKeyAndVisible()
        host.view.frame = screen
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()

        RunLoop.current.run(until: Date().addingTimeInterval(5.0))

        // 递归查找视图树里的 WKWebView
        func findWebView(_ v: UIView) -> WKWebView? {
            if let w = v as? WKWebView { return w }
            for s in v.subviews {
                if let w = findWebView(s) { return w }
            }
            return nil
        }
        func dumpTree(_ v: UIView, depth: Int = 0) {
            if depth > 4 { return }
            let ind = String(repeating: "  ", count: depth)
            print("[DIAG_SWIFTUI_TREE] \(ind)\(type(of: v)) frame=\(String(describing: v.frame)) hidden=\(v.isHidden) alpha=\(v.alpha)")
            for s in v.subviews { dumpTree(s, depth: depth + 1) }
        }
        print("[DIAG_SWIFTUI] win.bounds=\(String(describing: win.bounds)) host.view.frame=\(String(describing: host.view.frame)) safe=\(host.view.safeAreaInsets)")
        dumpTree(win)
        if let wv = findWebView(win) {
            let sv = wv.scrollView
            print("[DIAG_SWIFTUI] webView.frame=\(String(describing: wv.frame)) super.frame=\(String(describing: wv.superview?.frame ?? .zero)) ci=\(sv.contentInset) adj=\(sv.adjustedContentInset)")
            print("[DIAG_SWIFTUI] JS=\(evaluateJSONString(wv, js: probeJS) ?? "nil")")
        } else {
            print("[DIAG_SWIFTUI] NO WKWebView FOUND in hierarchy")
        }
        win.isHidden = true
    }

    private func dumpStageTag(_ tag: String, _ vc: WebContainerViewController) {
        let sv = vc.webView.scrollView
        let js = evaluateJSONString(vc.webView, js: probeJS) ?? "nil"
        print("[\(tag)] vcView=\(String(describing: vc.view.frame)) wvFrame=\(String(describing: vc.webView.frame)) ci=(\(sv.contentInset.top),\(sv.contentInset.bottom)) off=(\(sv.contentOffset.x),\(sv.contentOffset.y)) adj=(\(sv.adjustedContentInset.top),\(sv.adjustedContentInset.bottom))")
        print("[\(tag)_JS] \(js)")
    }

    /// 模拟「进入首页 → 输入框弹键盘 → present 极验页 → 收键盘 → dismiss 极验页」全链路，抓取视口变化
    func test05KeyboardAndCaptchaPresentLifecycleGeometry() {
        let screen = UIScreen.main.bounds
        let win = UIWindow(frame: screen)
        let rootVC = UIViewController()
        win.rootViewController = rootVC
        win.makeKeyAndVisible()

        let vc = WebContainerViewController(nibName: nil, bundle: nil)
        rootVC.addChild(vc)
        vc.view.frame = rootVC.view.bounds
        rootVC.view.addSubview(vc.view)
        vc.didMove(toParent: rootVC)
        rootVC.view.layoutIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(3.5))

        // 进入首页（隐藏 setup 登录层）
        _ = evaluateJSONString(vc.webView, js: "(function(){var s=document.getElementById('setup');if(s)s.style.display='none';return 'hidden';})()")
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        dumpStageTag("DIAG_STAGE_HOME", vc)

        // 模拟键盘弹出通知（frame 底部 300pt 高键盘）
        let kbFrame = CGRect(x: 0, y: screen.height - 300, width: screen.width, height: 300)
        NotificationCenter.default.post(name: UIResponder.keyboardWillChangeFrameNotification, object: nil, userInfo: [
            UIResponder.keyboardFrameEndUserInfoKey: NSValue(cgRect: kbFrame)
        ])
        _ = evaluateJSONString(vc.webView, js: "(function(){window.scrollTo(0,-120); return 'scrolled';})()")
        RunLoop.current.run(until: Date().addingTimeInterval(1.0))
        dumpStageTag("DIAG_STAGE_KB_SHOW", vc)
        print("[DIAG_STAGE_KB_SHOW_NAV] hidden=\(vc.glassNavOverlay.isHidden) nativeKb=\(vc.glassNavOverlay.nativeKeyboardVisible) pageSup=\(vc.glassNavOverlay.pageSuppressNav)")

        // present 极验弹窗（模拟用户点登录弹出极验）
        let cap = CaptchaViewController(nibName: nil, bundle: nil)
        rootVC.present(cap, animated: false)
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        dumpStageTag("DIAG_STAGE_CAPTCHA_PRESENT", vc)

        // 收键盘 + dismiss 极验弹窗（用户取消/关闭极验回到登录页）
        NotificationCenter.default.post(name: UIResponder.keyboardWillHideNotification, object: nil, userInfo: [
            UIResponder.keyboardFrameEndUserInfoKey: NSValue(cgRect: CGRect(x: 0, y: screen.height, width: screen.width, height: 300))
        ])
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        cap.dismiss(animated: false)
        // 模拟回到登录页（setup 重新可见）
        _ = evaluateJSONString(vc.webView, js: "(function(){var s=document.getElementById('setup');if(s)s.style.display='';return 'setup-visible';})()")
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        dumpStageTag("DIAG_STAGE_AFTER_DISMISS", vc)
        print("[DIAG_STAGE_AFTER_DISMISS_NAV] hidden=\(vc.glassNavOverlay.isHidden) nativeKb=\(vc.glassNavOverlay.nativeKeyboardVisible) pageSup=\(vc.glassNavOverlay.pageSuppressNav)")

        // 再次进入首页（登录成功）
        _ = evaluateJSONString(vc.webView, js: "(function(){var s=document.getElementById('setup');if(s)s.style.display='none';return 'home2';})()")
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        dumpStageTag("DIAG_STAGE_HOME_AFTER_FLOW", vc)
        print("[DIAG_STAGE_HOME_AFTER_FLOW_NAV] hidden=\(vc.glassNavOverlay.isHidden) nativeKb=\(vc.glassNavOverlay.nativeKeyboardVisible) pageSup=\(vc.glassNavOverlay.pageSuppressNav)")

        vc.view.removeFromSuperview()
        vc.removeFromParent()
        win.isHidden = true
    }

    /// 渲染新液态玻璃底栏到浅/深两种背景并 base64 输出（供本地肉眼校验图标、文字、水晶胶囊、加号圆排布）
    func test06RenderGlassNavSnapshotsForVisualQA() {
        for (tag, light, selTab, bgTop, bgBot) in [
            ("LIGHT_HOME", true, "pHome", UIColor(red: 0.65, green: 0.80, blue: 0.88, alpha: 1.0), UIColor(red: 0.94, green: 0.94, blue: 0.93, alpha: 1.0)),
            ("DARK_CTRL", false, "pCtrl", UIColor(red: 0.12, green: 0.14, blue: 0.20, alpha: 1.0), UIColor(red: 0.22, green: 0.24, blue: 0.30, alpha: 1.0)),
        ] as [(String, Bool, String, UIColor, UIColor)] {
            let canvasSize = CGSize(width: 440, height: 160)
            let renderer = UIGraphicsImageRenderer(size: canvasSize)
            let img = renderer.image { ctx in
                // 渐变背景模拟车模浅色/深色场景
                let cg = ctx.cgContext
                let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [bgTop.cgColor, bgBot.cgColor] as CFArray, locations: [0, 1])!
                cg.drawLinearGradient(grad, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: canvasSize.height), options: [])

                let nav = GlassNavOverlay(frame: CGRect(x: 46, y: 30, width: 253, height: 84))
                nav.onTheme(light ? 1 : 0)
                nav.setPageSuppressNav(false)
                nav.nativeKeyboardVisible = false
                nav.onVisible(1)
                nav.onKeyboard(0)
                nav.onTab(selTab)
                nav.onPlusIcon("plus")
                nav.updateGeometryFromWeb(barRect: CGRect(x: 46, y: 30, width: 253, height: 84), plusRect: CGRect(x: 311, y: 30, width: 84, height: 84))
                // 放入容器视图以确保子图层（含超出胶囊 bounds 的加号圆）完整渲染
                let holder = UIView(frame: CGRect(origin: .zero, size: canvasSize))
                holder.backgroundColor = .clear
                holder.addSubview(nav)
                nav.layoutIfNeeded()
                holder.layoutIfNeeded()
                cg.saveGState()
                holder.layer.render(in: cg)
                cg.restoreGState()
            }
            if let data = img.pngData() {
                let b64 = data.base64EncodedString()
                print("[NAV_SNAP_BEGIN] \(tag) len=\(b64.count)")
                var i = 0
                var part = 0
                while i < b64.count {
                    let end = min(b64.count, i + 3000)
                    let s = b64.index(b64.startIndex, offsetBy: i)
                    let e = b64.index(b64.startIndex, offsetBy: end)
                    print("[NAV_SNAP:\(tag):\(part)] \(String(b64[s..<e]))")
                    i = end
                    part += 1
                }
                print("[NAV_SNAP_END] \(tag)")
            }
        }
        XCTAssertTrue(true)
    }

    /// 验证 LaunchScreen 与 UILaunchScreen 已写入主 App Info.plist（系统据此解除 2:3 兼容黑边画布）
    func test07LaunchScreenConfigurationPresent() {
        let bundle = Bundle(for: RStarBundleMarker.self)
        let lsName = bundle.object(forInfoDictionaryKey: "UILaunchStoryboardName") as? String
        let lsDict = bundle.object(forInfoDictionaryKey: "UILaunchScreen") as? [String: Any]
        print("[LAUNCH_SCREEN_CHECK] bundle=\(bundle.bundlePath) UILaunchStoryboardName=\(String(describing: lsName)) UILaunchScreen=\(String(describing: lsDict))")
        print("[LAUNCH_SCREEN_CHECK] mainScreenBounds=\(String(describing: UIScreen.main.bounds))")
        XCTAssertNotNil(lsName, "UILaunchStoryboardName must be declared to disable iOS compatibility letterboxing")
        XCTAssertNotNil(lsDict, "UILaunchScreen dict must be declared to disable iOS compatibility letterboxing")
    }
}
