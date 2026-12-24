import Foundation

/// `webGet(id, url)` 白名单 HTTPS 代理（对应 `SecurityGuard` + `WebGetBridge`）。
/// 仅放行 t73 白名单域名（高德 `.is.autonavi.com` / `amap.com`、OSM、BigDataCloud 等），拒绝非 HTTPS、user/password、非白名单主机。
/// 前端契约：`window.__http(id, body, err)` —— 有 body 即走正文回调，仅当 body 为空且 err 非空时走失败回调。
final class SafeWebProxy {
    static let shared = SafeWebProxy()

    private let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 15.0
        cfg.timeoutIntervalForResource = 20.0
        cfg.httpShouldSetCookies = false
        cfg.httpCookieAcceptPolicy = .never
        return URLSession(configuration: cfg)
    }()

    private var didRegister = false
    private let lock = NSLock()

    private init() {}

    func registerBridges() {
        lock.lock()
        if didRegister { lock.unlock(); return }
        didRegister = true
        lock.unlock()

        BridgeExtensions.shared.registerAndroidAsync("webGet") { [weak self] args in
            let id = (args.count > 0 ? args[0] as? String : nil) ?? ""
            let url = (args.count > 1 ? args[1] as? String : nil) ?? ""
            self?.webGet(id: id, urlString: url)
        }
    }

    func webGet(id: String, urlString: String) {
        // 白名单与方案严格校验（复用 t75 SecurityGuardPolicy 同一规则）
        guard SecurityGuardPolicy.shared.isAllowedWebGetUrl(urlString) else {
            callbackHttp(id: id, body: "", err: "blocked")
            return
        }
        guard let url = URL(string: urlString), url.scheme?.lowercased() == "https" else {
            callbackHttp(id: id, body: "", err: "blocked")
            return
        }

        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15.0)
        req.httpMethod = "GET"
        // 与 Android WebGet 保持一致的移动 UA
        req.setValue("Mozilla/5.0 (Linux; Android 12; BRA-AL00) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/110.0.0.0 Mobile Safari/537.36", forHTTPHeaderField: "User-Agent")
        req.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")

        let task = session.dataTask(with: req) { [weak self] data, response, error in
            guard let self = self else { return }
            if error != nil {
                self.callbackHttp(id: id, body: "", err: "net")
                return
            }
            if let http = response as? HTTPURLResponse, !(http.statusCode >= 200 && http.statusCode < 300) {
                self.callbackHttp(id: id, body: "", err: "http:\(http.statusCode)")
                return
            }
            guard let d = data, !d.isEmpty else {
                self.callbackHttp(id: id, body: "", err: "empty")
                return
            }
            let text = String(data: d, encoding: .utf8) ?? String(decoding: d, as: UTF8.self)
            self.callbackHttp(id: id, body: text, err: "")
        }
        task.resume()
    }

    private func callbackHttp(id: String, body: String, err: String) {
        let idLit = SecurityGuardPolicy.jsSingleQuoted(id)
        let bodyLit = SecurityGuardPolicy.jsSingleQuoted(body)
        let errLit = SecurityGuardPolicy.jsSingleQuoted(err)
        let script = "try{window.__http && window.__http(\(idLit), \(bodyLit), \(errLit));}catch(e){}"
        NotificationCenter.default.post(name: .rstarEvaluateJS, object: script)
    }
}
