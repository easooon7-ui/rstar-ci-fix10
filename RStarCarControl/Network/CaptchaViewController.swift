import Foundation
import UIKit
import WebKit

/// 极验 v4 独立验证模态控制器（1:1 对应 `CaptchaActivity` + `CapBridge.gt4Notify`）。
///
/// 安全与隔离约束：
/// - **独立新建 `WKWebView`**（绝不复用主 WebView），仅在本控制器的 `WKWebViewConfiguration` 注入 `window.JSInterface`，
///   主 WebView 绝不注入 `JSInterface` 或 `gt4Notify`。
/// - `data` JSON 参数按 `CaptchaActivity.buildUrl` 字节码逐字节对齐（apiServers/staticServers 为数组、
///   timeout=5000、outside=true、displayMode=1、debug=false、clientType="android"），
///   经 Java `URLEncoder` 编码后把 `+` 替换为 `%20`。
/// - `gt4Notify` 五种 `type` 严格对应：`result` / `get` / `close` / `fail`（不关闭）/ `error`。
final class CaptchaViewController: UIViewController, WKScriptMessageHandler, WKNavigationDelegate {
    static let captchaId = "37c5534e44ee98e72fe04e55a4431f01"
    static let baseURL = "https://captcha4.geely.com/www/gt4-index.html"

    private var webView: WKWebView!
    private let activityIndicator = UIActivityIndicatorView(style: .large)
    private var didFinishFlow = false
    private var didRequestShowBox = false

    private final class WeakBridgeProxy: NSObject, WKScriptMessageHandler {
        private weak var target: WKScriptMessageHandler?
        init(_ t: WKScriptMessageHandler) { self.target = t; super.init() }
        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            target?.userContentController(userContentController, didReceive: message)
        }
    }

    override init(nibName nibNameOrNil: String?, bundle nibBundleOrNil: Bundle?) {
        super.init(nibName: nibNameOrNil, bundle: nibBundleOrNil)
        modalPresentationStyle = .overFullScreen
        modalTransitionStyle = .crossDissolve
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: "JSInterface")
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: "gt4Notify")
    }

    /// 构造与 `CaptchaActivity.buildUrl` 完全一致的加载 URL（可单测校验）
    static func buildCaptchaURL(challenge: String = UUID().uuidString.lowercased()) -> URL? {
        // 用 NSMutableDictionary/Array 保留与字节码一致的字段值；JSONSerialization 输出紧凑 JSON
        let dict: [String: Any] = [
            "displayArea": "center",
            "protocol": "https://",
            "loading": "./gt4-loading.gif",
            "captchaId": captchaId,
            "challenge": challenge,
            "debug": false,
            "language": "zh-cn",
            "apiServers": ["https://captcha4.geely.com"],
            "staticServers": ["https://captcha4.geely.com/www/js/"],
            "timeout": 5000,
            "clientVersion": "1.8.3.1",
            "clientType": "android",
            "outside": true,
            "displayMode": 1,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: dict, options: []),
              let jsonStr = String(data: data, encoding: .utf8) else { return nil }
        let encoded = CaGatewaySigner.javaURLEncode(jsonStr).replacingOccurrences(of: "+", with: "%20")
        return URL(string: baseURL + "?data=" + encoded)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor.black.withAlphaComponent(0.35)

        let config = WKWebViewConfiguration()
        config.websiteDataStore = WKWebsiteDataStore.default()
        config.allowsInlineMediaPlayback = true
        config.allowsAirPlayForMediaPlayback = true
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        config.userContentController.add(WeakBridgeProxy(self), name: "JSInterface")
        // FIX3_CAPTCHA_GT4: 极验 gt4-index.html 在 WKWebView 中优先检测并调用 window.webkit.messageHandlers.gt4Notify
        // （而非 window.JSInterface）。必须显式注册原生 handler，否则 onReady 发出的 ready/get 消息会被
        // JS TypeError 吞掉，导致永远卡在 loading 不出滑块。双通道并存互不冲突。
        config.userContentController.add(WeakBridgeProxy(self), name: "gt4Notify")

        // 注入 window.JSInterface 兜底桥（普通可写对象 + 普通 function），只在当前独立模态 WebView 内生效
        let bridgeShim = """
        (function(){
          if (!window.JSInterface) {
            window.JSInterface = {};
          }
          window.JSInterface.gt4Notify = function(s) {
            try {
              var msg = (typeof s === 'string') ? s : JSON.stringify(s);
              if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.gt4Notify) {
                window.webkit.messageHandlers.gt4Notify.postMessage(msg);
              } else if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.JSInterface) {
                window.webkit.messageHandlers.JSInterface.postMessage(msg);
              }
            } catch(e) {}
          };
        })();
        """
        config.userContentController.addUserScript(WKUserScript(source: bridgeShim, injectionTime: .atDocumentStart, forMainFrameOnly: true))

        webView = WKWebView(frame: view.bounds, configuration: config)
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        webView.isOpaque = false
        webView.backgroundColor = UIColor.clear
        webView.scrollView.backgroundColor = UIColor.clear
        webView.navigationDelegate = self
        view.addSubview(webView)

        // 常驻轻量右上角关闭兜底按钮（防止极验 CDN 异常时用户无法退出；点击等价 close 取消）
        let closeBtn = UIButton(type: .system)
        closeBtn.setTitle("关闭", for: .normal)
        closeBtn.titleLabel?.font = UIFont.systemFont(ofSize: 14, weight: .medium)
        closeBtn.setTitleColor(UIColor(white: 1, alpha: 0.95), for: .normal)
        closeBtn.backgroundColor = UIColor.black.withAlphaComponent(0.42)
        closeBtn.layer.cornerRadius = 18
        closeBtn.frame = CGRect(x: view.bounds.width - 74, y: view.safeAreaInsets.top + 8, width: 60, height: 36)
        closeBtn.autoresizingMask = [.flexibleLeftMargin, .flexibleBottomMargin]
        closeBtn.addTarget(self, action: #selector(onCloseTapped), for: .touchUpInside)
        view.addSubview(closeBtn)

        activityIndicator.center = CGPoint(x: view.bounds.width / 2, y: view.bounds.height / 2)
        activityIndicator.autoresizingMask = [.flexibleLeftMargin, .flexibleRightMargin, .flexibleTopMargin, .flexibleBottomMargin]
        activityIndicator.color = .white
        view.addSubview(activityIndicator)
        activityIndicator.startAnimating()

        if let url = Self.buildCaptchaURL() {
            webView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 25))
        }
    }

    @objc private func onCloseTapped() {
        completeFlow(success: false, err: "已取消验证")
    }

    // MARK: - WKScriptMessageHandler（gt4Notify 5 分支）

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard (message.name == "JSInterface" || message.name == "gt4Notify"), message.frameInfo.isMainFrame else { return }
        let jsonStr: String
        if let s = message.body as? String { jsonStr = s }
        else if JSONSerialization.isValidJSONObject(message.body),
                let d = try? JSONSerialization.data(withJSONObject: message.body),
                let s = String(data: d, encoding: .utf8) { jsonStr = s }
        else { return }

        guard let data = jsonStr.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = obj["type"] as? String else { return }

        switch type {
        case "result":
            // 字节码确认：从 obj['data'] 子对象读取 lot_number/captcha_output/pass_token/gen_time
            let dataObj = obj["data"] as? [String: Any] ?? [:]
            let lot = dataObj["lot_number"] as? String ?? ""
            let output = dataObj["captcha_output"] as? String ?? ""
            let token = dataObj["pass_token"] as? String ?? ""
            let gen = dataObj["gen_time"] as? String ?? ""
            guard !lot.isEmpty || !token.isEmpty else {
                completeFlow(success: false, err: "验证失败")
                return
            }
            completeFlow(success: true, err: nil, lot: lot, captchaOutput: output, passToken: token, genTime: gen)

        case "ready":
            activityIndicator.stopAnimating()
            activityIndicator.isHidden = true

        case "get":
            triggerShowBoxAttempt(attempt: 0)

        case "close":
            completeFlow(success: false, err: "已取消验证")

        case "fail":
            // 规格书：仅打日志 `"captcha fail, retry"`，不关闭页面、不回调失败，让用户继续重滑
            NSLog("captcha fail, retry")

        case "error":
            completeFlow(success: false, err: "验证失败")

        default:
            break
        }
    }

    /// 收到极验 `get` 回调后执行 `showBox` 弹出验证框；若页面脚本尚未挂载 `jsBridge` 则短延迟重试
    private func triggerShowBoxAttempt(attempt: Int) {
        guard !didFinishFlow, attempt < 12 else { return }
        let js = """
        (function(){
          try {
            if (window.jsBridge && typeof window.jsBridge.callback === 'function') {
              window.jsBridge.callback('showBox');
              return true;
            }
            if (window.captchaObj && typeof window.captchaObj.showBox === 'function') {
              window.captchaObj.showBox();
              return true;
            }
          } catch(e) {}
          return false;
        })();
        """
        webView.evaluateJavaScript(js) { [weak self] result, _ in
            guard let self = self, !self.didFinishFlow else { return }
            let ok = (result as? Bool) ?? false
            if ok {
                self.didRequestShowBox = true
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                    self.triggerShowBoxAttempt(attempt: attempt + 1)
                }
            }
        }
    }

    private func completeFlow(success: Bool, err: String?,
                              lot: String = "", captchaOutput: String = "",
                              passToken: String = "", genTime: String = "") {
        guard !didFinishFlow else { return }
        didFinishFlow = true
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: "JSInterface")
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: "gt4Notify")
        let callback = {
            GeelyNgwClient.shared.handleCaptchaResult(
                success: success, errMessage: err,
                lotNumber: lot, captchaOutput: captchaOutput,
                passToken: passToken, genTime: genTime
            )
        }
        if presentingViewController != nil {
            dismiss(animated: true, completion: callback)
        } else {
            if let nav = navigationController {
                nav.popViewController(animated: true)
            }
            callback()
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        activityIndicator.stopAnimating()
        activityIndicator.isHidden = true
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        activityIndicator.stopAnimating()
    }

    // MARK: - 模态展示入口

    static func presentForLogin() {
        guard let top = topViewController() else { return }
        // 若已有 CaptchaViewController 在展示则不重复弹
        var check: UIViewController? = top
        while let vc = check {
            if vc is CaptchaViewController { return }
            check = vc.presentingViewController
        }
        let vc = CaptchaViewController()
        top.present(vc, animated: true)
    }

    private static func topViewController() -> UIViewController? {
        var root: UIViewController?
        for scene in UIApplication.shared.connectedScenes {
            guard let ws = scene as? UIWindowScene else { continue }
            if let key = ws.windows.first(where: { $0.isKeyWindow }) {
                root = key.rootViewController
                break
            }
            if root == nil { root = ws.windows.first?.rootViewController }
        }
        var top = root
        while let p = top?.presentedViewController { top = p }
        return top
    }
}
