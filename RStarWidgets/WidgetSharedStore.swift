import Foundation
import UIKit
#if canImport(WidgetKit)
import WidgetKit
#endif

/// 小组件主题三态：auto（跟随系统 @Environment(\.colorScheme)）/ light（强制浅色）/ dark（强制深色）
public enum WidgetThemeMode: String, CaseIterable {
    case auto
    case light
    case dark

    /// 手动切换三态循环顺序：auto → 浅(light) → 深(dark) → auto
    public var nextMode: WidgetThemeMode {
        switch self {
        case .auto: return .light
        case .light: return .dark
        case .dark: return .auto
        }
    }

    public static func from(raw: String?) -> WidgetThemeMode {
        guard let s = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else { return .auto }
        switch s {
        case "light": return .light
        case "dark": return .dark
        default: return .auto
        }
    }
}

/// 小组件车辆状态模型（字段 1:1 对齐前端 app.js pushWidgetState 的 JSON payload）
public struct WidgetCarState {
    public var has: Bool = false
    public var model: String = "星瑞"
    public var rangeText: String = "--"
    public var rangeUnit: String = "km"
    public var fuelPct: Int = 35
    public var cabinTemp: String = ""
    public var loc: String = "位置同步中"
    public var locked: Bool = true
    public var engine: Bool = false
    public var trunk: Bool = false
    public var win: Bool = false
    public var ac: Bool = false
    public var paint: String = "#2f5c70"
    public var matte: Bool = false
    public var theme: String = "auto"
    public var isPlaceholder: Bool = false

    public init() {}

    /// 占位/演示数据（首次未同步或预览时使用，保证车模与版式始终完整）
    public static func previewSample() -> WidgetCarState {
        var s = WidgetCarState()
        s.has = true
        s.model = "星瑞"
        s.rangeText = "420"
        s.rangeUnit = "km"
        s.fuelPct = 65
        s.cabinTemp = "22"
        s.loc = "杭州市"
        s.locked = true
        s.ac = true
        s.paint = "#2f5c70"
        s.matte = false
        s.theme = "auto"
        s.isPlaceholder = true
        return s
    }

    public static func from(jsonString: String?) -> WidgetCarState? {
        guard let raw = jsonString?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty,
              let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return WidgetCarState(dict: obj)
    }

    public init(dict obj: [String: Any]) {
        func strVal(_ k: String) -> String? {
            if let v = obj[k] as? String { return v }
            if let n = obj[k] as? NSNumber { return n.stringValue }
            return nil
        }
        func boolVal(_ k: String, default def: Bool) -> Bool {
            if let b = obj[k] as? Bool { return b }
            if let n = obj[k] as? NSNumber { return n.boolValue }
            if let s = obj[k] as? String { return s == "true" || s == "1" }
            return def
        }

        has = boolVal("has", default: true)
        if let m = strVal("model"), !m.isEmpty { model = m }
        if let r = strVal("range"), !r.isEmpty { rangeText = r }

        let unit = strVal("rangeUnit") ?? "km"
        rangeUnit = unit.isEmpty ? "km" : unit

        // 油量百分比：优先 fuelPct，否则按 range*100/650 推算（与 WidgetProvider.java 200~209 行一致）
        let digits = rangeText.components(separatedBy: CharacterSet.decimalDigits.inverted).joined()
        let rNum = Int(digits) ?? 0
        if let f = obj["fuelPct"] as? NSNumber, f.doubleValue >= 0 {
            fuelPct = max(0, min(100, f.intValue))
        } else if let fs = obj["fuelPct"] as? String, let fv = Double(fs), fv >= 0 {
            fuelPct = max(0, min(100, Int(fv)))
        } else if rNum > 0 {
            fuelPct = max(4, min(100, Int((Double(rNum) * 100.0 / 650.0).rounded())))
        } else {
            fuelPct = 35
        }

        if let ct = strVal("cabinTemp"), !ct.isEmpty, ct != "--" { cabinTemp = ct }
        if let l = strVal("loc"), !l.isEmpty { loc = l }

        locked = boolVal("lock", default: true)
        engine = boolVal("engine", default: false)
        trunk = boolVal("trunk", default: false)
        win = boolVal("win", default: false)
        ac = boolVal("ac", default: false)

        let p = WidgetCarColorizer.normalizeHex(strVal("paint"))
        paint = "#" + p
        matte = boolVal("matte", default: false)
        theme = WidgetThemeMode.from(raw: strVal("theme")).rawValue
    }

    /// 状态摘要（1:1 对齐 WidgetProvider.java 第 220~236 行优先级）
    public var statusText: String {
        if engine { return "已启动" }
        if ac { return "空调中" }
        if trunk { return "后备箱开" }
        if win { return "车窗开" }
        if has && !locked { return "未上锁" }
        return "已锁车"
    }

    public var warnDot: Bool {
        if trunk || win { return true }
        if has && !locked { return true }
        return false
    }

    public var tempLocText: String {
        if cabinTemp.isEmpty { return loc }
        return "\(cabinTemp)°C · \(loc)"
    }
}

extension Notification.Name {
    /// 小组件命令已写入 App Group widget_cmd，主 App 收到后立即触发前端 pollWidgetCmd 消费
    public static let rstarWidgetCommandEnqueued = Notification.Name("com.rstar.carcontrol.widgetCommandEnqueued")
}

/// App Group 共享存储层（同时被主 App 与 RStarWidgetsExtension 编译，零外部业务依赖）
public final class WidgetSharedStore {
    public static let appGroup = "group.com.rstar.carcontrol"
    public static let keyWidgetState = "widget_state"
    public static let keyWidgetCmd = "widget_cmd"
    public static let keyWidgetHb = "widget_hb"
    public static let keyThemeGlobal = "w_theme"
    public static let keyThemePrefix = "w_theme_"

    public static let shared = WidgetSharedStore()

    public var defaults: UserDefaults? {
        return UserDefaults(suiteName: Self.appGroup)
    }

    private init() {}

    public func containerURL() -> URL? {
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Self.appGroup)
    }

    // MARK: - 车辆状态读写

    public func loadState() -> WidgetCarState {
        let d = defaults
        var raw = d?.string(forKey: Self.keyWidgetState)
        if raw == nil, let data = d?.data(forKey: Self.keyWidgetState) {
            raw = String(data: data, encoding: .utf8)
        }
        if let st = WidgetCarState.from(jsonString: raw) {
            return st
        }
        return .previewSample()
    }

    /// 主 App 侧收到 widgetState 时调用：立即写 App Group JSON、预生成 640/480 染色车模缓存并刷新全部 Widget 时间线
    @discardableResult
    public func saveWidgetState(_ jsonString: String) -> Bool {
        guard let st = WidgetCarState.from(jsonString: jsonString) else { return false }
        let cleanJson = jsonString
        defaults?.set(cleanJson, forKey: Self.keyWidgetState)
        // 兼容历史读取 UserDefaults.standard 的分支
        UserDefaults.standard.set(cleanJson, forKey: Self.keyWidgetState)

        // 预生成 640px（4×2）与 480px（2×2）PNG 缓存到 App Group 容器，Widget Extension 直接读文件零像素循环
        DispatchQueue.global(qos: .userInitiated).async {
            WidgetCarColorizer.shared.warmCache(paintHex: st.paint, matte: st.matte, targetWidths: [640, 480])
        }
        reloadAllTimelines()
        return true
    }

    // MARK: - 主题设置（按卡片 key 与全局主题均支持）

    /// 按作用域读取主题：优先 w_theme_<scope>（按卡片），其次全局 w_theme，再回退 widget_state.theme，最后 auto
    public func theme(forScope scope: String? = nil) -> WidgetThemeMode {
        if let s = normalizedScope(scope), let raw = defaults?.string(forKey: Self.keyThemePrefix + s) {
            return WidgetThemeMode.from(raw: raw)
        }
        if let raw = defaults?.string(forKey: Self.keyThemeGlobal) {
            return WidgetThemeMode.from(raw: raw)
        }
        if let raw = defaults?.string(forKey: Self.keyWidgetState),
           let st = WidgetCarState.from(jsonString: raw) {
            return WidgetThemeMode.from(raw: st.theme)
        }
        return .auto
    }

    /// 写入主题：scope 非空时写按卡片键 w_theme_<scope>；scope 为空/"global" 时写全局 w_theme
    public func setTheme(_ mode: WidgetThemeMode, forScope scope: String? = nil) {
        if let s = normalizedScope(scope) {
            defaults?.set(mode.rawValue, forKey: Self.keyThemePrefix + s)
        } else {
            defaults?.set(mode.rawValue, forKey: Self.keyThemeGlobal)
        }
        reloadAllTimelines()
    }

    /// 循环切换到下一档主题（auto → light → dark → auto）并返回切换后的主题
    @discardableResult
    public func cycleTheme(forScope scope: String? = nil) -> WidgetThemeMode {
        let next = theme(forScope: scope).nextMode
        setTheme(next, forScope: scope)
        return next
    }

    /// 设置全局主题并清除卡片级覆盖，让全部卡片统一生效
    public func setGlobalTheme(_ mode: WidgetThemeMode, scopes: [String] = ["systemSmall", "systemMedium"]) {
        defaults?.set(mode.rawValue, forKey: Self.keyThemeGlobal)
        for s in scopes {
            defaults?.removeObject(forKey: Self.keyThemePrefix + s)
        }
        reloadAllTimelines()
    }

    private func normalizedScope(_ scope: String?) -> String? {
        guard let s = scope?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty, s != "global" else {
            return nil
        }
        return s
    }

    // MARK: - 车控指令队列（与 Android SharedPreferences widget_cmd 一次性消费语义一致）

    public func enqueueCommand(_ cmd: String) {
        let c = cmd.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !c.isEmpty else { return }
        defaults?.set(c, forKey: Self.keyWidgetCmd)
        defaults?.synchronize()
        // 主 App 若在前台运行，收到通知立即触发 JS pollWidgetCmd；App 未启动则留在 App Group 供下次启动消费
        NotificationCenter.default.post(name: .rstarWidgetCommandEnqueued, object: c)
    }

    /// 读取并立即删除 widget_cmd（一次性消费）
    public func consumeCommand() -> String {
        guard let d = defaults, let cmd = d.string(forKey: Self.keyWidgetCmd) else { return "" }
        d.removeObject(forKey: Self.keyWidgetCmd)
        return cmd
    }

    /// 前端心跳是否新鲜（默认 30 秒内视为前端在线活跃，与 20s widgetHb 心跳节奏匹配）
    public func isFrontendAlive(within seconds: TimeInterval = 30) -> Bool {
        guard let raw = defaults?.string(forKey: Self.keyWidgetHb), let tsMs = Double(raw), tsMs > 0 else {
            return false
        }
        let nowMs = Date().timeIntervalSince1970 * 1000.0
        return abs(nowMs - tsMs) <= seconds * 1000.0
    }

    // MARK: - 深链处理 rstar://widget?cmd=...

    /// 处理小组件 iOS 15/16 回退深链（rstar://widget?cmd=lock 等）。返回 true 表示已消费该 URL。
    @discardableResult
    public func handleDeepLink(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "rstar" else { return false }
        let host = (url.host ?? "").lowercased()
        let path = url.path.lowercased()
        guard host == "widget" || path.contains("widget") else { return false }

        var items: [URLQueryItem] = []
        if let comps = URLComponents(url: url, resolvingAgainstBaseURL: false), let q = comps.queryItems {
            items = q
        }
        let cmd = items.first(where: { $0.name.lowercased() == "cmd" })?.value?.lowercased() ?? ""
        let scope = items.first(where: { $0.name.lowercased() == "scope" || $0.name.lowercased() == "widgetid" })?.value

        switch cmd {
        case "light", "dark", "auto":
            let mode = WidgetThemeMode.from(raw: cmd)
            if let sc = scope, !sc.isEmpty {
                setTheme(mode, forScope: sc)
            } else {
                setGlobalTheme(mode)
            }
            return true
        case "theme", "themetoggle":
            cycleTheme(forScope: scope)
            return true
        case "open", "":
            // 仅打开主 App，不下发控车命令
            return true
        default:
            let valid = ["lock", "start", "ac", "trunk", "find", "refresh", "win"]
            if valid.contains(cmd) {
                enqueueCommand(cmd)
                reloadAllTimelines()
                return true
            }
            return false
        }
    }

    // MARK: - 时间线刷新

    public func reloadAllTimelines() {
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }
}
