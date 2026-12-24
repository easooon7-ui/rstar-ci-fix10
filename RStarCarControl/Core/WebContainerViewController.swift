import Foundation
import UIKit
import WebKit
import PhotosUI

/// 避免 `WKUserContentController` 强引用 handler 造成的循环引用包装。
final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    private weak var target: WKScriptMessageHandler?

    init(_ target: WKScriptMessageHandler) {
        self.target = target
        super.init()
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}

/// iOS 主容器控制器：透明 `WKWebView` + 原生金属 3D 容器占位 + 实时磨砂模糊层 + 液态玻璃原生底栏。
///
/// 自底向上层级：
/// 1. `view`（主题底色，深浅切换防白闪）
/// 2. `metalStageView`（底层原生 3D 容器，供 t78 嵌入 Filament Metal `MTKView` / 渲染视图，由 `Car3d.setRect` 控制 frame 与可见性）
/// 3. `modalBlurOverlay`（原生 `UIVisualEffectView` 实时毛玻璃，仅模糊底层 3D 背景，不糊网页文字；触摸穿透）
/// 4. `webView`（`isOpaque = false`、背景全透明的 `WKWebView`；H5 `#tabbar` 纯点击热区由它接收）
/// 5. `glassNavOverlay`（顶层液态玻璃底栏视觉：`isUserInteractionEnabled = false` 触摸穿透给 H5 `#tabbar`）
final class WebContainerViewController: UIViewController, WKScriptMessageHandler, WKUIDelegate, WKNavigationDelegate, PHPickerViewControllerDelegate, UIScrollViewDelegate {
    let metalStageView: UIView
    let modalBlurOverlay: ModalBlurOverlay
    let webView: WKWebView
    let glassNavOverlay: GlassNavOverlay
    private let schemeHandler: AssetSchemeHandler

    private var pageLoaded = false
    private var didRetryHtmlStringReload = false
    private var latestWebSnapshot: UIImage?
    private var webSnapshotInFlight = false
    private var lastNavBarSyncTime: CFTimeInterval = 0
    private var lastWebSnapshotTime: CFTimeInterval = 0
    private var currentIsLight = false
    private var lastSafeArea: UIEdgeInsets = .zero

    /// t78 可注入最新 3D 渲染帧提供者（Metal 纹理转 UIImage，用于与 Web 层精确合成磨砂背景）
    var threeDFrameProvider: (() -> UIImage?)?
    /// t78 注入：弹窗磨砂截图前立即请求一次离屏 3D 帧回读，保证车模姿态与当前画面一致
    var onThreeDSnapshotRequested: (() -> Void)?
    /// `Car3d.setRect` 指定的底层 Metal 容器 frame（CSS px == pt）；未指定时铺满 `view.bounds`
    var metalStageCustomFrame: CGRect?
    private let metalStageMaskLayer = CAShapeLayer()

    /// FIX5_TOP_CLIP：首页内嵌 3D 框上滑时，裁掉进入顶部状态栏/灵动岛安全区的部分（不拉伸车模宽高比）；车控/座舱全屏时不裁。
    func applyMetalStageTopClip() {
        let screenH = view.bounds.height
        guard screenH > 100 else { metalStageView.layer.mask = nil; return }
        let custom = metalStageCustomFrame
        let f = metalStageView.frame
        let isEmbeddedHome = (custom != nil) && (f.height < screenH - 80)
        let topSafe = max(view.safeAreaInsets.top, 48.0)
        if isEmbeddedHome && f.minY < -1.0 && f.minY < topSafe - 0.5 {
            let localTop = topSafe - f.minY
            let visibleH = max(0.0, f.height - localTop)
            metalStageMaskLayer.frame = metalStageView.bounds
            metalStageMaskLayer.path = UIBezierPath(rect: CGRect(x: 0, y: localTop, width: f.width, height: visibleH)).cgPath
            metalStageView.layer.mask = metalStageMaskLayer
        } else {
            metalStageView.layer.mask = nil
        }
    }
    private var enteredSafeModeFor3D = false
    private var safeModeCrashTrace: String = ""
    private var safeModeAlertShown = false
    private var bootGeneration: UInt64 = 0
    private var navStateTimer: Timer? // FIX3_NAV_SYNC_TIMER
    private var lastVpDiagLogTime: CFTimeInterval = 0
    var insetSanityEnabledForTesting: Bool = true

    override init(nibName nibNameOrNil: String?, bundle nibBundleOrNil: Bundle?) {
        let handler = AssetSchemeHandler()
        metalStageView = UIView(frame: .zero)
        modalBlurOverlay = ModalBlurOverlay(frame: .zero)
        glassNavOverlay = GlassNavOverlay(frame: .zero)
        schemeHandler = handler

        let config = WebContainerViewController.buildWebConfiguration(schemeHandler: handler)
        webView = WKWebView(frame: .zero, configuration: config)
        super.init(nibName: nibNameOrNil, bundle: nibBundleOrNil)
    }

    required init?(coder: NSCoder) {
        let handler = AssetSchemeHandler()
        metalStageView = UIView(frame: .zero)
        modalBlurOverlay = ModalBlurOverlay(frame: .zero)
        glassNavOverlay = GlassNavOverlay(frame: .zero)
        schemeHandler = handler

        let config = WebContainerViewController.buildWebConfiguration(schemeHandler: handler)
        webView = WKWebView(frame: .zero, configuration: config)
        super.init(coder: coder)
    }

    private static func buildWebConfiguration(schemeHandler: AssetSchemeHandler) -> WKWebViewConfiguration {
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(schemeHandler, forURLScheme: RStarConfig.urlScheme)
        config.websiteDataStore = WKWebsiteDataStore.default()
        config.allowsInlineMediaPlayback = true
        config.allowsAirPlayForMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        if #available(iOS 14.0, *) {
            config.preferences.isFraudulentWebsiteWarningEnabled = false
        }
        // WKWebView 默认 javaScriptEnabled = true（避免 iOS 14+ deprecated 属性警告）
        // 注：isInspectable 属于 WKWebView 实例属性（非 configuration），在 viewDidLoad 中开启
        // JsBridgeShim 必须在 WKWebView 创建前随 configuration 挂载，确保首屏 .atDocumentStart 即注入
        if let shimJS = Self.loadShimScript() {
            config.userContentController.addUserScript(
                WKUserScript(source: shimJS, injectionTime: .atDocumentStart, forMainFrameOnly: true)
            )
        }
        return config
    }

    deinit {
        navStateTimer?.invalidate()
        NotificationCenter.default.removeObserver(self)
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "android")
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "car3d")
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "glassNav")
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "modalGlass")
    }

    private var lightStatusBarBg = false

    override var preferredStatusBarStyle: UIStatusBarStyle {
        return lightStatusBarBg ? .darkContent : .lightContent
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 0.06, green: 0.07, blue: 0.09, alpha: 1.0)
        if #available(iOS 16.4, *) {
            webView.isInspectable = true
        }

        // 2. 底层原生 3D 容器
        metalStageView.backgroundColor = .clear
        metalStageView.isUserInteractionEnabled = false
        metalStageView.clipsToBounds = true
        metalStageView.frame = view.bounds
        view.addSubview(metalStageView)

        // 3. 原生实时毛玻璃层（在 3D 之上、WebView 之下，仅模糊底层 3D 背景）
        modalBlurOverlay.backgroundColor = .clear
        modalBlurOverlay.isUserInteractionEnabled = false
        modalBlurOverlay.frame = view.bounds
        modalBlurOverlay.webOffset = CGPoint(x: 0, y: 0)
        modalBlurOverlay.snapshotProvider = { [weak self] in
            guard let self = self else { return nil }
            self.onThreeDSnapshotRequested?()
            // 弹窗打开时秒回快照不混入可能含弹窗卡片的旧 Web 截图，只用真实 3D 车模帧合成，杜绝自遮挡重影
            return self.composeUnderlyingImage(webImage: self.modalBlurOverlay.modalOpen ? nil : self.latestWebSnapshot)
        }
        view.addSubview(modalBlurOverlay)

        // 4. 透明 WKWebView
        webView.frame = view.bounds
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        webView.isOpaque = false
        webView.backgroundColor = UIColor.clear
        webView.scrollView.backgroundColor = UIColor.clear
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.automaticallyAdjustsScrollIndicatorInsets = false
        webView.scrollView.bounces = true
        webView.scrollView.alwaysBounceVertical = true
        webView.scrollView.showsHorizontalScrollIndicator = false
        webView.scrollView.delaysContentTouches = false
        webView.isMultipleTouchEnabled = true
        webView.allowsBackForwardNavigationGestures = false
        webView.uiDelegate = self
        webView.navigationDelegate = self
        webView.scrollView.delegate = self

        let ucc = webView.configuration.userContentController
        ucc.add(WeakScriptMessageHandler(self), name: "android")
        ucc.add(WeakScriptMessageHandler(self), name: "car3d")
        ucc.add(WeakScriptMessageHandler(self), name: "glassNav")
        ucc.add(WeakScriptMessageHandler(self), name: "modalGlass")

        view.insertSubview(webView, aboveSubview: modalBlurOverlay)

        // 5. 顶层原生液态玻璃底栏（触摸穿透）
        glassNavOverlay.isUserInteractionEnabled = false
        glassNavOverlay.frame = defaultNavBarFrame()
        view.addSubview(glassNavOverlay)

        // 配置 Router 注入依赖与回调
        let router = WebBridgeRouter.shared
        router.hostViewController = self
        router.metalStageView = metalStageView
        router.modalBlurOverlay = modalBlurOverlay
        router.glassNavOverlay = glassNavOverlay
        router.safeTopProvider = { [weak self] in
            guard let self = self else { return 0 }
            return self.view.safeAreaInsets.top
        }
        router.safeBottomProvider = { [weak self] in
            guard let self = self else { return 0 }
            return self.view.safeAreaInsets.bottom
        }
        router.systemIsDarkProvider = { [weak self] in
            guard let self = self else { return false }
            return self.traitCollection.userInterfaceStyle == .dark
        }
        router.pickAvatarAction = { [weak self] in
            self?.presentAvatarPicker()
        }
        router.systemShareAction = { [weak self] text in
            self?.presentShare(text: text)
        }

        LocationBridgeProvider.shared.startIfPermitted()

        // t78：挂载 Filament 3D 引擎、Metal 视图与 Car3d 29 桥（必须在 webView.load 之前完成）
        // 若上次 3D 启动在 15 秒保护期内崩溃，本次自动进入安全模式（跳过 3D，保证 H5 云控/蓝牙钥匙/卡密可用并弹出诊断码）
        let envInfo = ProcessInfo.processInfo.environment
        let isXCTestHost = envInfo["XCTestConfigurationFilePath"] != nil || envInfo["XCTestBundlePath"] != nil
        if !isXCTestHost {
            let prep = BootTraceGuard.prepareLaunch3D()
            if prep.enterSafeMode {
                enteredSafeModeFor3D = true
                safeModeCrashTrace = prep.lastTrace
                BootTraceGuard.mark3DStableIfNeeded()
            } else {
                Car3dBridge.shared.attach(to: self)
                scheduleBootStableWatchdog()
            }
        }

        // 订阅 JS 执行广播与生命周期/键盘通知
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(onEvaluateJSNotification(_:)), name: .rstarEvaluateJS, object: nil)
        nc.addObserver(self, selector: #selector(keyboardWillChangeFrame(_:)), name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        nc.addObserver(self, selector: #selector(keyboardWillHide(_:)), name: UIResponder.keyboardWillHideNotification, object: nil)
        nc.addObserver(self, selector: #selector(appDidBecomeActive), name: UIApplication.didBecomeActiveNotification, object: nil)
        nc.addObserver(self, selector: #selector(onWidgetCommandEnqueued(_:)), name: .rstarWidgetCommandEnqueued, object: nil)
        nc.addObserver(self, selector: #selector(appWillResignActive), name: UIApplication.willResignActiveNotification, object: nil)
        nc.addObserver(self, selector: #selector(appDidEnterBackground), name: UIApplication.didEnterBackgroundNotification, object: nil)
        nc.addObserver(self, selector: #selector(appWillEnterForeground), name: UIApplication.willEnterForegroundNotification, object: nil)

        // FIX3_NAV_SYNC_INIT: 初始停在登录页，默认抑制底栏；定时与 DOM 同步确认进入主界面后再恢复
        glassNavOverlay.setPageSuppressNav(true)
        glassNavOverlay.nativeKeyboardVisible = false
        navStateTimer?.invalidate()
        navStateTimer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            self.enforceWebContentInsetSanity(reason: "timer")
            self.syncNavBarGeometryFromWeb()
        }

        // 初始加载虚拟源首页：主文档直接通过官方 load(_:mimeType:characterEncodingName:baseURL:) 喂 UTF-8 Data，
        // 绕过 WKURLSchemeHandler 主 HTML 响应的非标 MIME/编码探测链路（根治 CSS 源码上屏 + 中文 GBK 乱码）；
        // baseURL 保持 .../index.html，相对路径（ui.css/app.js）与 location.href 与原虚拟源完全一致。
        let urlStr = "\(RStarConfig.urlScheme)://\(RStarConfig.virtualHost)/index.html"
        if let baseURL = URL(string: urlStr), let htmlData = schemeHandler.mainDocumentData() {
            didRetryHtmlStringReload = false
            webView.load(htmlData, mimeType: "text/html", characterEncodingName: "utf-8", baseURL: baseURL)
        } else if let url = URL(string: urlStr) {
            webView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30))
        }
    }

    // MARK: - 3D 启动安全保护（防闪退循环 + 崩溃定位码展示）

    private func scheduleBootStableWatchdog() {
        bootGeneration &+= 1
        let gen = bootGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 15.0) { [weak self] in
            guard let self = self, self.bootGeneration == gen, !self.enteredSafeModeFor3D else { return }
            BootTraceGuard.mark3DStableIfNeeded()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard enteredSafeModeFor3D, !safeModeAlertShown else { return }
        safeModeAlertShown = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            self?.presentSafeModeAlertIfNeeded()
        }
    }

    private func presentSafeModeAlertIfNeeded() {
        guard enteredSafeModeFor3D, presentedViewController == nil else { return }
        let traceInfo = safeModeCrashTrace.isEmpty ? "（未捕获到最后步骤，可能崩溃发生在极早期系统层）" : safeModeCrashTrace
        let alert = UIAlertController(
            title: "已进入 2D 安全保护模式",
            message: "上次启动在 3D/桥接初始化后几秒内异常退出，本次已自动临时关闭 3D，以保证登录、云控、弹窗和蓝牙钥匙功能可正常测试。\n\n定位到最后执行点：\n\(traceInfo)\n\n请点「复制诊断码」发给开发者精准修复；也可点「重试 3D」再次尝试开启车模。",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "复制诊断码", style: .default) { [weak self] _ in
            guard let self = self else { return }
            UIPasteboard.general.string = "RSTAR_3D_CRASH_TRACE: \(self.safeModeCrashTrace)"
            let ok = UIAlertController(title: "已复制", message: "诊断码已复制到剪贴板，请直接粘贴到微信/豆包发给开发者。", preferredStyle: .alert)
            ok.addAction(UIAlertAction(title: "知道了", style: .cancel))
            self.present(ok, animated: true)
        })
        alert.addAction(UIAlertAction(title: "重试 3D", style: .default) { [weak self] _ in
            guard let self = self else { return }
            self.enteredSafeModeFor3D = false
            BootTraceGuard.startTrace()
            UserDefaults.standard.set(true, forKey: BootTraceGuard.defaultsInflightKey)
            UserDefaults.standard.synchronize()
            Car3dBridge.shared.attach(to: self)
            self.scheduleBootStableWatchdog()
        })
        alert.addAction(UIAlertAction(title: "先用 2D 模式", style: .cancel))
        present(alert, animated: true)
    }

    private static func loadShimScript() -> String? {
        let candidates: [String?] = [
            Bundle.main.path(forResource: "JsBridgeShim", ofType: "js"),
            Bundle.main.path(forResource: "JsBridgeShim", ofType: "js", inDirectory: "Core"),
            Bundle.main.path(forResource: "JsBridgeShim", ofType: "js", inDirectory: "AppRes"),
            Bundle.main.path(forResource: "JsBridgeShim", ofType: "js", inDirectory: "Resources"),
        ]
        for path in candidates.compactMap({ $0 }) {
            if let s = try? String(contentsOfFile: path, encoding: .utf8), !s.isEmpty {
                return s
            }
        }
        if let url = Bundle.main.url(forResource: "JsBridgeShim", withExtension: "js"),
           let s = try? String(contentsOf: url, encoding: .utf8), !s.isEmpty {
            return s
        }
        return nil
    }

    private func defaultNavBarFrame() -> CGRect {
        let w = view.bounds.width
        let h = view.bounds.height
        let safeBottom = view.safeAreaInsets.bottom
        let bottomGap = max(safeBottom, 0) + 12
        let barH: CGFloat = min(max(62, w * 0.175), 76)
        let leftRight = max(14, w * 0.04)
        return CGRect(x: leftRight, y: h - bottomGap - barH, width: w - leftRight * 2, height: barH)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        metalStageView.frame = metalStageCustomFrame ?? view.bounds
        applyMetalStageTopClip()
        // FIX3_VIEWPORT_GUARD: 非键盘态强制 webView 铺满容器且清理残留 contentInset
        if webView.frame != view.bounds, view.bounds.width > 0, view.bounds.height > 0 {
            webView.frame = view.bounds
        }
        enforceWebContentInsetSanity(reason: "layout")
        modalBlurOverlay.frame = view.bounds
        modalBlurOverlay.webOffset = webView.frame.origin

        // 初始阶段按默认安全区底栏校准，页面加载后由 H5 #tabbar rect 精确接管
        if !pageLoaded {
            glassNavOverlay.frame = defaultNavBarFrame()
        } else {
            syncNavBarGeometryFromWeb()
        }

        let safe = view.safeAreaInsets
        if safe.top != lastSafeArea.top || safe.bottom != lastSafeArea.bottom {
            lastSafeArea = safe
            pushSafeAreaCache()
        }
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        enforceWebContentInsetSanity(reason: "safeAreaChanged")
        syncNavBarGeometryFromWeb()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle {
            let light = traitCollection.userInterfaceStyle == .light
            currentIsLight = light
            applyBackgroundTheme(light: light)
            evaluateJS("window.__onSysTheme && window.__onSysTheme();")
            pushCache(name: "top", value: String(Int(round(view.safeAreaInsets.top))))
            pushCache(name: "bottomGap", value: String(Int(round(view.safeAreaInsets.bottom))))
        }
    }

    private func applyBackgroundTheme(light: Bool) {
        currentIsLight = light
        let bg = light
            ? UIColor(red: 0.95, green: 0.96, blue: 0.98, alpha: 1.0)
            : UIColor(red: 0.06, green: 0.07, blue: 0.09, alpha: 1.0)
        view.backgroundColor = bg
    }

    // MARK: - WKScriptMessageHandler（4 通道）

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        let allowedNames = ["android", "car3d", "glassNav", "modalGlass"]
        guard allowedNames.contains(message.name) else { return }
        guard let body = message.body as? [String: Any] else { return }
        // 仅接收主框架来源消息（防止 iframe 子框架越权调用桥）
        if !message.frameInfo.isMainFrame {
            return
        }
        WebBridgeRouter.shared.handleAsyncMessage(bridge: message.name, body: body)
        triggerModalGlassRefinementIfNeeded(name: message.name, body: body)
    }

    // MARK: - WKUIDelegate（同步 prompt 桥）

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (String?) -> Void) {
        let prefix = "__rstar_sync__:"
        guard prompt.hasPrefix(prefix) else {
            // 非桥同步 prompt 不弹系统弹窗，原样回默认值，防止网页阻塞
            completionHandler(defaultText)
            return
        }
        // 安全约束：只接受主框架调用（与 Android shouldOverrideUrlLoading/prompt 白名单一致）
        guard frame.isMainFrame else {
            completionHandler("")
            return
        }
        let jsonStr = String(prompt.dropFirst(prefix.count))
        guard let data = jsonStr.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let bridge = obj["b"] as? String,
              let method = obj["m"] as? String else {
            completionHandler("")
            return
        }
        let args = (obj["a"] as? [Any]) ?? []
        // 当前回调即运行在主线程，handleSync 内部全部同步内存读取，无跨线程等待死锁风险
        let result = WebBridgeRouter.shared.handleSync(bridge: bridge, method: method, args: args)
        completionHandler(result)
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        completionHandler()
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        completionHandler(false)
    }

    // MARK: - WKNavigationDelegate（来源与 URL 白名单）

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }
        let scheme = (url.scheme ?? "").lowercased()

        // 主容器自有虚拟源（rstar://appassets.rstar.local/...）直接放行
        if scheme == RStarConfig.urlScheme.lowercased() {
            if (url.host ?? "").lowercased() == RStarConfig.virtualHost.lowercased() {
                decisionHandler(.allow)
            } else {
                decisionHandler(.cancel)
            }
            return
        }

        // about:blank / srcdoc / blob 仅在非主框架或同一 WebView 内部放行
        if scheme == "about" || scheme == "blob" || scheme == "data" {
            decisionHandler(.allow)
            return
        }

        // 外部 http/https：不在主 WebView 内跳转（防脱离本地安全上下文），交给系统浏览器/外部桥
        if navigationAction.targetFrame == nil || scheme == "http" || scheme == "https" {
            if navigationAction.navigationType == .linkActivated {
                DispatchQueue.main.async {
                    UIApplication.shared.open(url, options: [:], completionHandler: nil)
                }
            }
            decisionHandler(.cancel)
            return
        }

        if SecurityGuardPolicy.shared.isAllowedOpenUri(url.absoluteString) {
            DispatchQueue.main.async {
                ExternalOpenBridge.shared.open(uri: url.absoluteString)
            }
        }
        decisionHandler(.cancel)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        pageLoaded = true
        // 首页渲染健康自检：若样式表未加载或正文出现 CSS 源码特征，自动用 UTF-8 HTML 字符串重载兜底（仅一次，防死循环）
        if !didRetryHtmlStringReload, let currentURL = webView.url, (currentURL.host ?? "").lowercased() == RStarConfig.virtualHost.lowercased() {
            let checkJS = "({sheets:document.styleSheets?document.styleSheets.length:0,styles:document.querySelectorAll('style').length,text:(document.body&&document.body.innerText)?document.body.innerText.slice(0,160):''})"
            webView.evaluateJavaScript(checkJS) { [weak self] result, _ in
                guard let self = self, let dict = result as? [String: Any] else { return }
                let sheets = (dict["sheets"] as? NSNumber)?.intValue ?? -1
                let styles = (dict["styles"] as? NSNumber)?.intValue ?? -1
                let text = (dict["text"] as? String) ?? ""
                NSLog("[RSTAR_DOM_CHECK] sheets=%d styles=%d prefix=%@", sheets, styles, String(text.prefix(60)))
                let rawCssLeaked = text.contains("backdrop-filter:") && !text.contains("解锁") && !text.contains("验证码登录")
                if (sheets <= 0 || rawCssLeaked) && !self.didRetryHtmlStringReload,
                   let htmlData = self.schemeHandler.mainDocumentData(),
                   let htmlStr = String(data: htmlData, encoding: .utf8),
                   let baseURL = URL(string: "\(RStarConfig.urlScheme)://\(RStarConfig.virtualHost)/index.html") {
                    self.didRetryHtmlStringReload = true
                    NSLog("[RSTAR_DOM_CHECK] fallback reload via loadHTMLString(utf-8)")
                    self.webView.loadHTMLString(htmlStr, baseURL: baseURL)
                }
            }
        }
        pushAllInitialCaches()
        applyBackgroundTheme(light: traitCollection.userInterfaceStyle == .light)

        // 通知 H5 原生侧就绪（前端若监听则立即触发首屏就绪逻辑）
        evaluateJS("window.__rstarReady && window.__rstarReady();")
        evaluateJS("window.__onSysTheme && window.__onSysTheme();")

        // 立即与稍后多次校准底栏几何并预热 Web 快照
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.syncNavBarGeometryFromWeb() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in self?.syncNavBarGeometryFromWeb(); self?.refreshWebSnapshotAsync() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in self?.syncNavBarGeometryFromWeb(); self?.refreshWebSnapshotAsync() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in self?.syncNavBarGeometryFromWeb(); self?.refreshWebSnapshotAsync() }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        // 保持主题底色可见，绝不白屏
        applyBackgroundTheme(light: traitCollection.userInterfaceStyle == .light)
    }

    // MARK: - UIScrollViewDelegate（底栏滚动节流联动）

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        glassNavOverlay.onScroll()
        let now = CACurrentMediaTime()
        if now - lastNavBarSyncTime > 0.25 {
            lastNavBarSyncTime = now
            syncNavBarGeometryFromWeb()
        }
        if now - lastWebSnapshotTime > 1.0 {
            refreshWebSnapshotAsync()
        }
    }

    // MARK: - H5 #tabbar / #navPlus 几何同步（CSS px == pt）

    private func syncNavBarGeometryFromWeb() {
        guard viewIfLoaded != nil else { return }
        let js = """
        (function(){
          try {
            var el = document.getElementById('tabbar');
            var plus = document.getElementById('navPlus');
            if (!el) return JSON.stringify({ok:false});
            var r = el.getBoundingClientRect();
            if (!r || r.width < 20) return JSON.stringify({ok:false});
            var pr = plus ? plus.getBoundingClientRect() : null;
            var sup = false;
            // FIX3_NAV_SUPPRESS_RULES: 登录页可见 / 加载层可见 / html.kb-open / body.kbx 时隐藏原生底栏
            var st = document.getElementById('setup');
            if (st) {
              var scs = getComputedStyle(st), sr = st.getBoundingClientRect();
              if (scs.display !== 'none' && scs.visibility !== 'hidden' && parseFloat(scs.opacity || '1') > 0.05 && sr.height > 40) sup = true;
            }
            if (document.documentElement.classList.contains('kb-open') || document.body.classList.contains('kbx')) sup = true;
            var ld = document.getElementById('loading');
            if (ld) {
              var lcs = getComputedStyle(ld);
              if (!ld.classList.contains('hide') && lcs.display !== 'none' && lcs.visibility !== 'hidden' && parseFloat(lcs.opacity || '1') > 0.35) sup = true;
            }
            var isLight = document.documentElement.classList.contains('light') || document.body.classList.contains('light');
            var loginVis = false;
            if (st) {
              var sc2 = getComputedStyle(st);
              loginVis = (sc2.display !== 'none' && sc2.visibility !== 'hidden');
            }
            var out = {
              ok: true,
              l: r.left, t: r.top, w: r.width, h: r.height,
              sup: sup, light: isLight, loginVis: loginVis,
              ih: window.innerHeight,
              iwt: window.innerWidth,
              vvh: window.visualViewport ? window.visualViewport.height : window.innerHeight,
              vvt: window.visualViewport ? window.visualViewport.offsetTop : 0,
              ct: parseFloat(getComputedStyle(document.documentElement).getPropertyValue('--top')) || 0
            };
            if (pr) { out.pl = pr.left; out.pt = pr.top; out.pw = pr.width; out.ph = pr.height; }
            return JSON.stringify(out);
          } catch (e) { return JSON.stringify({ok:false, err:String(e)}); }
        })();
        """
        webView.evaluateJavaScript(js) { [weak self] res, _ in
            guard let self = self, let str = res as? String,
                  let data = str.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  (obj["ok"] as? Bool) == true else { return }
            func num(_ k: String) -> CGFloat { CGFloat((obj[k] as? NSNumber)?.doubleValue ?? 0.0) }
            let barRect = CGRect(x: num("l"), y: num("t"), width: num("w"), height: num("h"))
            var plusRect: CGRect? = nil
            if obj["pw"] != nil {
                plusRect = CGRect(x: num("pl"), y: num("pt"), width: num("pw"), height: num("ph"))
            }
            let sup = (obj["sup"] as? Bool) ?? false
            let light = (obj["light"] as? Bool) ?? true
            self.glassNavOverlay.setPageSuppressNav(sup)
            self.glassNavOverlay.updateGeometryFromWeb(barRect: barRect, plusRect: plusRect)
            if self.lightStatusBarBg != light {
                self.lightStatusBarBg = light
                self.setNeedsStatusBarAppearanceUpdate()
            }
            if self.glassNavOverlay.isLightTheme != light {
                self.glassNavOverlay.onTheme(light ? 1 : 0)
            }
            let iw = Int(num("iwt")), ih = Int(num("ih"))
            let vvh = num("vvh"), vvt = num("vvt")
            let bx = Int(barRect.minX), by = Int(barRect.minY), bw = Int(barRect.width), bh = Int(barRect.height)
            let lvis = (obj["loginVis"] as? Bool) ?? false
            let ctVar = num("ct")
            self.logViewportDiagnosticsIfNeeded(extra: "inner=(\(iw),\(ih)) vv=(h:\(vvh),top:\(vvt)) bar=(\(bx),\(by),\(bw),\(bh)) loginVis=\(lvis) sup=\(sup) --top=\(ctVar)")
        }
    }

    /// FIX3_VIEWPORT_GUARD 非键盘态清理 WebKit 可能残留的 scrollView.contentInset / adjustedContentInset 偏移
    private func enforceWebContentInsetSanity(reason: String) {
        guard insetSanityEnabledForTesting, viewIfLoaded != nil else { return }
        let sv = webView.scrollView
        let ci = sv.contentInset
        let kbOn = glassNavOverlay.nativeKeyboardVisible
        // FIX4_KB_NO_FLY：键盘态同样把 WebKit 强加的 contentInset.bottom（键盘高度）清零。
        // 前端键盘态已隐藏车图区并将登录卡片贴顶（完全位于键盘上方），无需外层滚动避让；
        // 若保留 ci.bottom 会让外层 scrollView 产生一整个键盘高度的可滚动空间，与前端位移叠加导致卡片飞到屏幕顶部。
        let needsInsetFix = (abs(ci.top) > 0.5 || abs(ci.bottom) > 0.5 || abs(ci.left) > 0.5 || abs(ci.right) > 0.5)
        if needsInsetFix {
            NSLog("[FIX3_VIEWPORT] enforceInset reason=\(reason) kbOn=\(kbOn) ci=(\(ci.top),\(ci.bottom)) -> reset")
            var target = sv.contentInset
            target.top = 0
            target.bottom = 0
            target.left = 0
            target.right = 0
            sv.contentInset = target
        }

        // FIX3_OUTER_SCROLL_GUARD: 外层文档 scrollView 不应存在纵向偏移或缩放（键盘态亦锁定，杜绝键盘把页面往上推）
        if abs(sv.zoomScale - 1.0) > 0.01 {
            NSLog("[FIX3_VIEWPORT] reset zoomScale \(sv.zoomScale) -> 1.0 reason=\(reason)")
            sv.zoomScale = 1.0
        }
        let expectedY = kbOn ? -sv.contentInset.top : -sv.adjustedContentInset.top
        let off = sv.contentOffset
        if abs(off.y - expectedY) > 2.0 || abs(off.x) > 2.0 {
            // 仅在未处于用户手指拖拽/惯性减速时复位，防止打断任何手势
            if !sv.isTracking && !sv.isDragging && !sv.isDecelerating {
                NSLog("[FIX3_VIEWPORT] reset outer contentOffset (\(off.x),\(off.y)) -> (0,\(expectedY)) reason=\(reason)")
                sv.setContentOffset(CGPoint(x: 0, y: expectedY), animated: false)
            }
        }
    }


    private func logViewportDiagnosticsIfNeeded(extra: String) {
        let now = CACurrentMediaTime()
        guard now - lastVpDiagLogTime > 1.5 else { return }
        lastVpDiagLogTime = now
        let wf = webView.frame
        let vf = viewIfLoaded?.frame ?? .zero
        let ci = webView.scrollView.contentInset
        let adj = webView.scrollView.adjustedContentInset
        let safe = view.safeAreaInsets
        let winB = view.window?.bounds ?? .zero
        NSLog("[FIX3_VIEWPORT] win=\(String(describing: winB)) viewFrame=\(String(describing: vf)) wvFrame=\(String(describing: wf)) ci=(\(ci.top),\(ci.bottom)) adj=(\(adj.top),\(adj.bottom)) off=(\(webView.scrollView.contentOffset.x),\(webView.scrollView.contentOffset.y)) safe=(\(safe.top),\(safe.bottom)) \(extra)")
        // 非键盘态若 JS 视觉视口偏移不为 0 或页面被滚动，温和归位
        if !glassNavOverlay.nativeKeyboardVisible {
            let fixJS = "(function(){try{var vv=window.visualViewport;if(vv&&(vv.offsetTop>2||vv.scale>1.01)){window.scrollTo(0,0);}if(window.scrollY!==0&&Math.abs(window.scrollY)<600){window.scrollTo(0,0);}}catch(e){}})();"
            webView.evaluateJavaScript(fixJS, completionHandler: nil)
        }
    }

    // MARK: - 快照合成与真模糊推送（供 ModalGlass.capture / setModalOpen / setModalBlurRect）

    /// 读取 WebView 真实跨进程像素（`drawHierarchy` 对 WKWebView 无效，必须用 `takeSnapshot`）
    private func refreshWebSnapshotAsync(completion: ((UIImage?) -> Void)? = nil) {
        guard !webSnapshotInFlight else { return }
        webSnapshotInFlight = true
        lastWebSnapshotTime = CACurrentMediaTime()
        let config = WKSnapshotConfiguration()
        config.snapshotWidth = nil
        // rect 不设置默认整个可视 WebView 区域
        webView.takeSnapshot(with: config) { [weak self] image, _ in
            guard let self = self else { return }
            self.webSnapshotInFlight = false
            if let img = image, img.size.width > 16, img.size.height > 16 {
                self.latestWebSnapshot = img
            }
            completion?(image)
        }
    }

    private func composeUnderlyingImage(webImage: UIImage?) -> UIImage? {
        let size = view.bounds.size
        guard size.width > 16, size.height > 16 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0 // 固定 1x 足够做高斯模糊，显著降低 JPEG base64 体积与生成耗时（<30ms）
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { ctx in
            let cg = ctx.cgContext
            // 1. 背景底色
            let bg = currentIsLight
                ? UIColor(red: 0.93, green: 0.94, blue: 0.96, alpha: 1.0)
                : UIColor(red: 0.06, green: 0.07, blue: 0.09, alpha: 1.0)
            bg.setFill()
            cg.fill(CGRect(origin: .zero, size: size))

            // 2. 底层 3D 视图（优先取 t78 渲染帧 provider，按 metalStageView 在屏幕上的真实 frame 绘制，保持与下方画面 1:1 对齐）
            if let threeD = threeDFrameProvider?(), threeD.size.width > 16 {
                let targetRect = metalStageView.isHidden ? CGRect(origin: .zero, size: size) : metalStageView.frame
                threeD.draw(in: targetRect)
            } else if !metalStageView.isHidden && metalStageView.bounds.width > 16 {
                UIGraphicsPushContext(cg)
                cg.saveGState()
                cg.translateBy(x: metalStageView.frame.minX, y: metalStageView.frame.minY)
                metalStageView.layer.render(in: cg)
                cg.restoreGState()
                UIGraphicsPopContext()
            }

            // 3. WebView 可视背景（`rstar-glass-cap` 隐藏了弹窗卡片，首页底层 HTML 卡片自然叠合在 3D 上）
            if let web = webImage, web.size.width > 16 {
                web.draw(in: CGRect(origin: .zero, size: size))
            }
        }
    }

    /// 在弹窗打开时做「秒回 + 精修」双次模糊快照：先立即回调不碰 160ms 超时线，再异步抓最新 Web 像素精修一次
    private func scheduleRefinedGlassCapture(light: Bool) {
        onThreeDSnapshotRequested?()
        // 确保截图前 <html> 带 rstar-glass-cap（隐藏弹窗卡片自身，避免模糊底图里混入弹窗造成重影/自遮挡）；
        // 仅当该类是我们临时添加时才在截图后恢复移除，绝不干扰 H5 自己管理的状态机。
        let ensureCapJS = "(function(){try{var r=document.documentElement;if(!r)return '0';var h=r.classList.contains('rstar-glass-cap');if(!h)r.classList.add('rstar-glass-cap');return h?'1':'0';}catch(e){return '0';}})();"
        webView.evaluateJavaScript(ensureCapJS) { [weak self] res, _ in
            guard let self = self else { return }
            let hadCap = (res as? String) == "1"
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.refreshWebSnapshotAsync { [weak self] freshWeb in
                    guard let self = self else { return }
                    if !hadCap {
                        self.webView.evaluateJavaScript("try{document.documentElement.classList.remove('rstar-glass-cap');}catch(e){}", completionHandler: nil)
                    }
                    let composed = self.composeUnderlyingImage(webImage: freshWeb)
                    self.modalBlurOverlay.onCarSceneSnapshot(
                        image: composed,
                        x: 0, y: 0,
                        w: Double(self.view.bounds.width),
                        h: Double(self.view.bounds.height),
                        light: light
                    )
                }
            }
        }
    }

    /// 弹窗打开且 3D 场景变化时，实时推送最新 3D 磨砂底图（不影响 DOM class）
    func pushLiveModalGlassFrameIfNeeded() {
        guard modalBlurOverlay.modalOpen else { return }
        onThreeDSnapshotRequested?()
        if let snap = threeDFrameProvider?(), snap.size.width > 16 {
            let composed = composeUnderlyingImage(webImage: nil)
            modalBlurOverlay.onCarSceneSnapshot(
                image: composed,
                x: 0, y: 0,
                w: Double(view.bounds.width),
                h: Double(view.bounds.height),
                light: modalBlurOverlay.currentLight
            )
        }
    }

    // MARK: - 原生头像选择（PHPickerViewController 免权限弹窗，512px / JPEG 0.85）

    func presentAvatarPicker() {
        var config = PHPickerConfiguration()
        config.selectionLimit = 1
        config.filter = .images
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = self
        present(picker, animated: true)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard let provider = results.first?.itemProvider else { return }
        if provider.canLoadObject(ofClass: UIImage.self) {
            provider.loadObject(ofClass: UIImage.self) { [weak self] object, _ in
                guard let img = object as? UIImage else { return }
                DispatchQueue.global(qos: .userInitiated).async {
                    guard let dataUrl = self?.makeAvatarDataURL(from: img) else { return }
                    DispatchQueue.main.async {
                        WebBridgeRouter.shared.emitAvatarDataURL(dataUrl)
                    }
                }
            }
        }
    }

    private func makeAvatarDataURL(from image: UIImage) -> String? {
        let w = image.size.width
        let h = image.size.height
        guard w > 1, h > 1 else { return nil }
        let maxSide = max(w, h)
        let scaleRatio = maxSide > 512 ? (512.0 / maxSide) : 1.0
        let targetSize = CGSize(width: (w * scaleRatio).rounded(.down), height: (h * scaleRatio).rounded(.down))

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        let resized = renderer.image { _ in
            UIColor.white.setFill()
            UIRectFill(CGRect(origin: .zero, size: targetSize))
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
        guard let jpeg = resized.jpegData(compressionQuality: 0.85) else { return nil }
        return "data:image/jpeg;base64," + jpeg.base64EncodedString()
    }

    func presentShare(text: String?) {
        WebBridgeRouter.shared.presentSystemShare(text: text)
    }

    /// 供 t78 Filament Metal 容器接入：把 Metal 渲染视图嵌入底层容器（自动铺满当前 `metalStageView`）
    func attach3DMetalView(_ view: UIView) {
        view.frame = metalStageView.bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.isUserInteractionEnabled = false
        metalStageView.addSubview(view)
        metalStageView.isHidden = false
    }

    // MARK: - JS 执行与缓存推送辅助

    private func evaluateJS(_ script: String) {
        let work = {
            self.webView.evaluateJavaScript(script, completionHandler: nil)
        }
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }

    @objc private func onEvaluateJSNotification(_ note: Notification) {
        guard let script = note.object as? String, !script.isEmpty else { return }
        evaluateJS(script)
    }

    private func pushCache(name: String, value: String) {
        let nLit = SecurityGuardPolicy.jsSingleQuoted(name)
        let vLit = SecurityGuardPolicy.jsSingleQuoted(value)
        evaluateJS("try{window.__rstarSyncBridge && window.__rstarSyncBridge(\(nLit), \(vLit));}catch(e){}")
    }

    private func pushSafeAreaCache() {
        pushCache(name: "top", value: String(Int(round(view.safeAreaInsets.top))))
        pushCache(name: "bottomGap", value: String(Int(round(view.safeAreaInsets.bottom))))
    }

    private func pushAllInitialCaches() {
        pushCache(name: "cfg", value: BridgeStore.shared.cfgJson())
        pushCache(name: "licStatus", value: LicenseGuard.shared.licStatus())
        pushSafeAreaCache()
    }

    // MARK: - 键盘（`__kbInset` 传物理像素 + 原生底栏避让）

    @objc private func keyboardWillChangeFrame(_ note: Notification) {
        guard let userInfo = note.userInfo,
              let frameValue = userInfo[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue else { return }
        let endFrameScreen = frameValue.cgRectValue
        let endFrameInView = view.convert(endFrameScreen, from: nil)
        let intersection = view.bounds.intersection(endFrameInView)
        let heightPt = intersection.isNull ? 0 : max(0, intersection.height)

        let scale = view.window?.screen.scale ?? UIScreen.main.scale
        let px = Int(round(Double(heightPt) * Double(scale)))
        let isOn = heightPt > 1
        evaluateJS("window.__kbInset && window.__kbInset(\(px), \(isOn ? "true" : "false"));")
        // FIX3_KB_STATE: 原生键盘只写独立状态 nativeKeyboardVisible，不覆盖前端桥的 keyboardFlag
        glassNavOverlay.nativeKeyboardVisible = isOn
        enforceWebContentInsetSanity(reason: "keyboardWillChangeFrame")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.enforceWebContentInsetSanity(reason: "keyboardShow+0.15")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            self?.enforceWebContentInsetSanity(reason: "keyboardShow+0.4")
        }
        syncNavBarGeometryFromWeb()
    }

    @objc private func keyboardWillHide(_ note: Notification) {
        evaluateJS("window.__kbInset && window.__kbInset(0, false);")
        glassNavOverlay.nativeKeyboardVisible = false
        enforceWebContentInsetSanity(reason: "keyboardWillHide")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            self?.enforceWebContentInsetSanity(reason: "keyboardWillHide+0.2")
            self?.syncNavBarGeometryFromWeb()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.enforceWebContentInsetSanity(reason: "keyboardWillHide+0.5")
            self?.syncNavBarGeometryFromWeb()
        }
    }

    // MARK: - 前后台生命周期（`__xrPauseAll` / `__xrResumeAll` / `__onSysTheme`）

    @objc private func appDidBecomeActive() {
        guard isViewLoaded else { return }
        evaluateJS("window.__xrResumeAll && window.__xrResumeAll(); window.__onSysTheme && window.__onSysTheme();")
        pushAllInitialCaches()
        syncNavBarGeometryFromWeb()
        triggerWidgetCmdPoll()
    }

    // MARK: - 小组件指令消费（AppIntent / iOS 15–16 深链写入 App Group widget_cmd 后即时拉起前端消费）

    @objc private func onWidgetCommandEnqueued(_ note: Notification) {
        triggerWidgetCmdPoll()
    }

    private func triggerWidgetCmdPoll() {
        guard isViewLoaded else { return }
        // 优先调用前端全局 pollWidgetCmd（内部走 Android.widgetCmd() 一次性读出并删除 App Group widget_cmd，绝不重复执行）
        // 若页面尚未加载完毕，widget_cmd 持久化保留在 App Group 中，由前端启动后的 1.2s 轮询兜底消费。
        evaluateJS("setTimeout(function(){try{if(typeof window.pollWidgetCmd==='function'){window.pollWidgetCmd();}}catch(e){}},350);")
    }

    @objc private func appWillEnterForeground() {
        guard isViewLoaded else { return }
        refreshWebSnapshotAsync()
    }

    @objc private func appWillResignActive() {
        guard isViewLoaded else { return }
        evaluateJS("window.__xrPauseAll && window.__xrPauseAll();")
    }

    @objc private func appDidEnterBackground() {
        guard isViewLoaded else { return }
        evaluateJS("window.__xrPauseAll && window.__xrPauseAll();")
    }
}

extension WebContainerViewController {
    /// 在 `userContentController` 收到消息时同时支持弹窗磨砂二次精修触发（在 VC 内拦截两个 `ModalGlass` 动作）
    func triggerModalGlassRefinementIfNeeded(name: String, body: [String: Any]) {
        guard name == "modalGlass", let m = body["m"] as? String else { return }
        let args = body["a"] as? [Any] ?? []
        if m == "capture" {
            let light = (args.first as? Bool) ?? false
            scheduleRefinedGlassCapture(light: light)
        } else if m == "setModalOpen" {
            let open = (args.first as? Bool) ?? false
            let light = (args.count > 1 ? args[1] as? Bool : nil) ?? false
            if open { scheduleRefinedGlassCapture(light: light) }
        }
    }
}
