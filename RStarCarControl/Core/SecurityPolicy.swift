import Foundation

/// 对应 Android `SecurityGuard` 的 URL 与持久化键白名单策略。
final class SecurityGuardPolicy {
    static let shared = SecurityGuardPolicy()
    private init() {}

    // MARK: - 1.4.1 isAllowedWebGetUrl（网络请求白名单）

    private let webGetExactHosts: Set<String> = [
        "api.bigdatacloud.net",
        "ditu.amap.com",
        "webapi.amap.com",
        "restapi.amap.com",
        "www.amap.com",
        "nominatim.openstreetmap.org",
        "photon.komoot.io",
        "routing.openstreetmap.de",
        "router.project-osrm.org",
    ]

    func isAllowedWebGetUrl(_ urlString: String) -> Bool {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.lowercased().hasPrefix("https://") else {
            return false
        }
        guard let comps = URLComponents(string: trimmed),
              let scheme = comps.scheme?.lowercased(),
              scheme == "https" else {
            return false
        }
        if comps.user != nil || comps.password != nil {
            return false
        }
        guard let host = comps.host?.lowercased(), !host.isEmpty else {
            return false
        }
        if webGetExactHosts.contains(host) {
            return true
        }
        return host.hasSuffix(".is.autonavi.com")
    }

    // MARK: - 1.4.2 isAllowedWebViewNav / open(uri)

    private let navSchemes: Set<String> = [
        "https", "mailto", "tel", "amapuri", "baidumap", "androidamap",
    ]

    private let openUriSchemes: Set<String> = [
        "https", "mailto", "tel", "amapuri", "baidumap", "androidamap", "rstar",
    ]

    func isAllowedWebViewNav(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        if scheme == "rstar" {
            return url.host?.lowercased() == "appassets.rstar.local"
        }
        guard navSchemes.contains(scheme) else { return false }
        if url.absoluteString.contains("..") { return false }
        return true
    }

    func isAllowedOpenUri(_ uri: String) -> Bool {
        let trimmed = uri.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.contains("..") else { return false }
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased() else {
            return false
        }
        return openUriSchemes.contains(scheme)
    }

    // MARK: - 1.4.3 set(k, v) 20 键白名单（严禁 rstar_lic 前缀）

    let allowedSetKeys: Set<String> = [
        "token", "userId", "clientId", "accToken", "txCookie",
        "vin", "plate", "series", "carName", "phone",
        "demo", "autoAuth", "autoCode", "autoPhone", "vehModel",
        "vehModelCode", "vehColor", "vehColorCode", "vehEngine", "ble_key_enabled",
    ]

    func isAllowedSetKey(_ key: String) -> Bool {
        if key.hasPrefix("rstar_lic") { return false }
        return allowedSetKeys.contains(key)
    }

    /// logoutClear 只清以下 19 个会话与车辆键（与 Android Bridge 字节码 0x13 一致），保留票据、卡密与 `xr_theme`
    let logoutSessionKeys: [String] = [
        "token", "userId", "clientId", "accToken", "txCookie",
        "vin", "plate", "series", "carName", "phone",
        "demo", "autoAuth", "autoCode", "autoPhone",
        "vehModel", "vehModelCode", "vehColor", "vehColorCode", "vehEngine",
    ]

    // MARK: - JS / JSON 安全序列化工具

    /// 生成可安全嵌入 `evaluateJavaScript` 的 JS 字符串字面量（带单引号，转义控制字符）
    static func jsSingleQuoted(_ s: String) -> String {
        var out = "'"
        for scalar in s.unicodeScalars {
            switch scalar {
            case "\\": out += "\\\\"
            case "'": out += "\\'"
            case "\"": out += "\\\""
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case "\u{2028}": out += "\\u2028"
            case "\u{2029}": out += "\\u2029"
            case "\u{2028}"...("\u{2029}"): out += "\\u\(String(format: "%04x", scalar.value))"
            default:
                if scalar.value < 0x20 {
                    out += String(format: "\\u%04x", scalar.value)
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        out += "'"
        return out
    }

    /// 把任意可 JSON 序列化对象编码为 JS 字面量（如字典直接作为对象传给 `__licCb({...})`）
    static func jsonLiteral(_ object: Any, fallback: String = "null") -> String {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: []),
              let str = String(data: data, encoding: .utf8) else {
            return fallback
        }
        // 防止对象内含 </script> 破坏执行上下文
        return str.replacingOccurrences(of: "</", with: "<\\/")
    }

    static func jsonString(_ object: Any, fallback: String = "{}") -> String {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
              let str = String(data: data, encoding: .utf8) else {
            return fallback
        }
        return str
    }
}

