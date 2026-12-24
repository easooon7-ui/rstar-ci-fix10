import Foundation
import WebKit

/// `rstar://appassets.rstar.local/` 自定义源资源加载器（替代 Android WebViewAssetLoader 的 `https://appassets.rstar.local/`）。
///
/// 规则（IOS_PORT_SPEC 1.3）：
/// 1. 只允许虚拟 host `appassets.rstar.local`，自定义 scheme `rstar`。
/// 2. 拒绝任何含 `..` 的路径，以及直接以 `enc/`、`enc3d/` 开头的密文访问请求（didFailWithError）。
/// 3. `index.html` / `app.js` / `home-dock2.js` 三个特判：优先读取 `Resources/enc/<name>.enc`
///    并用 `AssetCrypto`（CryptoKit AES.GCM FG 密钥）在内存中解密回源完整页面/脚本；
///    若密文缺失或解密失败，回退读取明文资产，但绝不返回 114B 占位假壳。
/// 4. 其它静态资源直接读取 Bundle `Resources/<rel>` 明文并返回精确 MIME。
final class AssetSchemeHandler: NSObject, WKURLSchemeHandler {
    private let fileManager = FileManager.default
    private let lock = NSLock()
    private var stoppedTasks = Set<ObjectIdentifier>()

    private static let specialFrontendNames: Set<String> = [
        "index.html", "app.js", "home-dock2.js",
    ]

    private static let mimeMap: [String: String] = [
        "html": "text/html; charset=utf-8",
        "htm": "text/html; charset=utf-8",
        "js": "application/javascript; charset=utf-8",
        "mjs": "application/javascript; charset=utf-8",
        "css": "text/css; charset=utf-8",
        "json": "application/json; charset=utf-8",
        "map": "application/json; charset=utf-8",
        "txt": "text/plain; charset=utf-8",
        "xml": "application/xml; charset=utf-8",
        "png": "image/png",
        "jpg": "image/jpeg",
        "jpeg": "image/jpeg",
        "webp": "image/webp",
        "gif": "image/gif",
        "bmp": "image/bmp",
        "ico": "image/x-icon",
        "svg": "image/svg+xml",
        "glb": "model/gltf-binary",
        "gltf": "model/gltf+json",
        "bin": "application/octet-stream",
        "mp4": "video/mp4",
        "webm": "video/webm",
        "mp3": "audio/mpeg",
        "wav": "audio/wav",
        "ogg": "audio/ogg",
        "woff": "font/woff",
        "woff2": "font/woff2",
        "ttf": "font/ttf",
        "otf": "font/otf",
        "ktx2": "image/ktx2",
    ]

    static func mimeType(forExtension ext: String) -> String {
        return mimeMap[ext.lowercased()] ?? "application/octet-stream"
    }

    // MARK: - SecurityGuard 三套白名单入口（委托 SecurityGuardPolicy，供外部直接检索与调用）

    /// 网络请求白名单：`https` + 精确域名 / `.is.autonavi.com` 后缀，拒绝 user/password
    func isAllowedWebGetUrl(_ url: String) -> Bool {
        return SecurityGuardPolicy.shared.isAllowedWebGetUrl(url)
    }

    /// 外部 URI 打开白名单：`https`、`mailto`、`tel`、`amapuri`、`baidumap`、`androidamap` 等
    func isAllowedOpenUri(_ uri: String) -> Bool {
        return SecurityGuardPolicy.shared.isAllowedOpenUri(uri)
    }

    /// 持久化写入键白名单：20 键，且拒绝一切 `rstar_lic` 前缀
    func isAllowedSetKey(_ key: String) -> Bool {
        return SecurityGuardPolicy.shared.isAllowedSetKey(key)
    }

    private static func canonicalRelativePath(from url: URL) -> String? {
        var path = url.path
        if let qIdx = path.firstIndex(of: "?") {
            path = String(path[..<qIdx])
        }
        if let fIdx = path.firstIndex(of: "#") {
            path = String(path[..<fIdx])
        }
        path = path.removingPercentEncoding ?? path
        while path.hasPrefix("/") {
            path.removeFirst()
        }
        // 兼容前端或样式表中 assets/xxx 引用
        if path.hasPrefix("assets/") {
            path = String(path.dropFirst("assets/".count))
        }
        if path.isEmpty || path == "/" {
            path = "index.html"
        }
        return path
    }

    private static func isPathAllowed(_ rel: String) -> Bool {
        if rel.contains("..") || rel.contains("\\") { return false }
        let lower = rel.lowercased()
        if lower.hasPrefix("enc/") || lower.hasPrefix("enc3d/") { return false }
        return true
    }

    private func resourceRootURL() -> URL {
        let base = Bundle.main.resourceURL ?? Bundle.main.bundleURL
        let appRes = base.appendingPathComponent("AppRes", isDirectory: true)
        if fileManager.fileExists(atPath: appRes.path) {
            return appRes
        }
        return base.appendingPathComponent("Resources", isDirectory: true)
    }

    private func plaintextURL(for rel: String) -> URL? {
        let base = Bundle.main.resourceURL ?? Bundle.main.bundleURL
        for sub in ["AppRes", "Resources"] {
            let candidate = base.appendingPathComponent(sub, isDirectory: true).appendingPathComponent(rel)
            if fileManager.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        // 部分扁平打包场景回退 Bundle 根目录查找（安全起见同样已过滤 `..`）
        var candidate = base.appendingPathComponent(rel)
        if fileManager.fileExists(atPath: candidate.path) {
            return candidate
        }
        return nil
    }

    /// 主 HTML 字节直供（供 WebView 走官方 load(_:mimeType:characterEncodingName:baseURL:) 直接加载）
    func mainDocumentData() -> Data? {
        return loadData(for: "index.html")
    }

    private func loadData(for rel: String) -> Data? {
        // 1. 三个特判优先从 Resources/enc/<name>.enc 内存解密回源
        if Self.specialFrontendNames.contains(rel.lowercased()) {
            let encRel = "enc/" + rel
            if let decrypted = AssetCrypto.decryptBundledFrontend(encRelativePath: encRel), isValidPlaintext(decrypted, name: rel) {
                return decrypted
            }
        }
        // 2. 明文静态资产读取
        if let fileURL = plaintextURL(for: rel), let data = try? Data(contentsOf: fileURL), !data.isEmpty {
            if Self.specialFrontendNames.contains(rel.lowercased()), !isValidPlaintext(data, name: rel) {
                return nil
            }
            return data
        }
        return nil
    }

    private func isValidPlaintext(_ data: Data, name: String) -> Bool {
        if name.lowercased() == "index.html" {
            // 严防 114B 假壳或异常小文件：真实源页 > 100KB 且包含 HTML 标记
            guard data.count > 1024 else { return false }
            let text = String(decoding: data.prefix(16384), as: UTF8.self).lowercased()
            return text.contains("<html") || text.contains("<!doctype") || text.contains("<script") || text.contains("<meta")
        }
        return !data.isEmpty
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        let taskID = ObjectIdentifier(urlSchemeTask)
        lock.lock()
        stoppedTasks.remove(taskID)
        lock.unlock()

        let respondOK: (Data, String) -> Void = { [weak self] data, mime in
            guard let self = self else { return }
            self.lock.lock()
            let cancelled = self.stoppedTasks.contains(taskID)
            self.lock.unlock()
            if cancelled { return }
            let url = urlSchemeTask.request.url ?? URL(string: "rstar://appassets.rstar.local/index.html")!
            // WKURLSchemeHandler 规范：mimeType 仅传纯媒体类型（不能拼 ; charset=utf-8），字符编码通过 textEncodingName 单独传递。
            // 否则 WebKit 在非标准 scheme 下编码探测异常：UTF-8 中文被按 GBK 解成“杈”字头乱码且样式表失效、CSS 源码外显。
            let pureMime = (mime.components(separatedBy: ";").first ?? mime).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let extraTextual: Set<String> = [
                "application/javascript", "text/javascript", "application/json",
                "application/xml", "image/svg+xml", "model/gltf+json"
            ]
            let isTextual = pureMime.hasPrefix("text/") || extraTextual.contains(pureMime)
            let encodingName: String? = isTextual ? "utf-8" : nil
            let resp = URLResponse(url: url, mimeType: pureMime, expectedContentLength: data.count, textEncodingName: encodingName)
            urlSchemeTask.didReceive(resp)
            urlSchemeTask.didReceive(data)
            urlSchemeTask.didFinish()
        }

        let failWith: (Int) -> Void = { code in
            let err: NSError
            switch code {
            case 403:
                // NSURLErrorNoPermissionsToReadFile = -1102（URLError 无 notAllowed 成员）
                err = NSError(domain: NSURLErrorDomain, code: -1102, userInfo: [NSLocalizedDescriptionKey: "Forbidden asset path"])
            case 404:
                err = NSError(domain: NSURLErrorDomain, code: URLError.fileDoesNotExist.rawValue, userInfo: [NSLocalizedDescriptionKey: "Asset not found"])
            default:
                err = NSError(domain: NSURLErrorDomain, code: URLError.badURL.rawValue, userInfo: nil)
            }
            urlSchemeTask.didFailWithError(err)
        }

        guard let url = urlSchemeTask.request.url,
              url.scheme?.lowercased() == RStarConfig.urlScheme else {
            failWith(400)
            return
        }
        // host 校验：若为自定义 rstar scheme，必须指向 appassets.rstar.local（或空 host 兼容某些相对跳转形式）
        if let host = url.host, !host.isEmpty, host.lowercased() != RStarConfig.virtualHost {
            failWith(403)
            return
        }
        guard let rel = Self.canonicalRelativePath(from: url), Self.isPathAllowed(rel) else {
            failWith(403)
            return
        }

        if let data = loadData(for: rel) {
            let ext = (rel as NSString).pathExtension
            respondOK(data, Self.mimeType(forExtension: ext))
        } else {
            failWith(404)
        }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {
        let taskID = ObjectIdentifier(urlSchemeTask)
        lock.lock()
        stoppedTasks.insert(taskID)
        lock.unlock()
    }
}
