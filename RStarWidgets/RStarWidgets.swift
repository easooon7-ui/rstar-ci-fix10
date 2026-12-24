import SwiftUI
import UIKit
import WidgetKit
import AppIntents

// MARK: - iOS 17+ AppIntents（零启动静默交互）

/// 主题三态切换 Intent（auto → 浅 → 深 → auto），后台执行，绝不拉起主 App
@available(iOS 17.0, *)
struct WidgetThemeToggleIntent: AppIntent {
    static var title: LocalizedStringResource = "切换小组件深浅主题"
    static var description: IntentDescription? = IntentDescription("在跟随系统、强制浅色、强制深色三种模式间循环切换")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "卡片作用域")
    var scopeKey: String

    init() {
        self.scopeKey = ""
    }

    init(scopeKey: String) {
        self.scopeKey = scopeKey
    }

    func perform() async throws -> some IntentResult {
        let scope: String? = scopeKey.isEmpty ? nil : scopeKey
        _ = WidgetSharedStore.shared.cycleTheme(forScope: scope)
        WidgetSharedStore.shared.reloadAllTimelines()
        return .result()
    }
}

/// 车控指令静默下发 Intent（锁车 / 启动 / 空调 / 后备箱 / 寻车）
/// 将指令一次性写入 App Group widget_cmd 后立即返回，不拉起 App；主 App 在线（含心跳）时即时消费执行。
@available(iOS 17.0, *)
struct WidgetCmdIntent: AppIntent {
    static var title: LocalizedStringResource = "R星车控小组件指令"
    static var description: IntentDescription? = IntentDescription("静默下发锁车、启动、空调、后备箱或寻车指令")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "指令")
    var command: String

    init() {
        self.command = ""
    }

    init(command: String) {
        self.command = command
    }

    func perform() async throws -> some IntentResult {
        let cmd = command.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cmd.isEmpty {
            WidgetSharedStore.shared.enqueueCommand(cmd)
            WidgetSharedStore.shared.reloadAllTimelines()
        }
        return .result()
    }
}

/// 刷新指令 Intent：写入 refresh 并唤起主 App（对齐 Spec 12.3：refresh 由前端立即拉取最新车况并回写 widget_state）
@available(iOS 17.0, *)
struct WidgetRefreshIntent: AppIntent {
    static var title: LocalizedStringResource = "刷新车辆状态"
    static var description: IntentDescription? = IntentDescription("唤醒主 App 拉取最新车况并刷新小组件")
    static var openAppWhenRun: Bool = true

    init() {}

    func perform() async throws -> some IntentResult {
        WidgetSharedStore.shared.enqueueCommand("refresh")
        WidgetSharedStore.shared.reloadAllTimelines()
        return .result()
    }
}

// MARK: - 主题色板（色值 1:1 对齐 WidgetProvider.java 第 187~192 行）

private struct RStarWidgetPalette {
    let isLight: Bool
    let cTitle: Color
    let cRange: Color
    let cSub: Color
    let cIconIdle: Color
    let cIconOn: Color
    let cIconMuted: Color
    let cWarn: Color
    let btnBgIdle: Color
    let btnStrokeIdle: Color
    let btnBgActive: Color
    let btnStrokeActive: Color
    let barTrack: Color
    let bgGradient: LinearGradient

    init(isLight: Bool) {
        self.isLight = isLight
        if isLight {
            cTitle = Color(hex: 0x0f172a)
            cRange = Color(hex: 0x0b1220)
            cSub = Color(hex: 0x64748b)
            cIconIdle = Color(hex: 0x334155)
            cIconOn = Color(hex: 0x0d9488)
            cIconMuted = Color(hex: 0x64748b)
            btnBgIdle = Color(hex: 0xf1f5f9)
            btnStrokeIdle = Color.black.opacity(0.06)
            btnBgActive = Color(hex: 0x0d9488).opacity(0.13)
            btnStrokeActive = Color(hex: 0x0d9488).opacity(0.65)
            barTrack = Color(hex: 0xd8e2ec)
            bgGradient = LinearGradient(
                colors: [Color(hex: 0xfbfdff), Color(hex: 0xe9eff6)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
        } else {
            cTitle = Color(hex: 0xf1f5f9)
            cRange = Color(hex: 0xffffff)
            cSub = Color(hex: 0x8b97a8)
            cIconIdle = Color(hex: 0xdce4f0)
            cIconOn = Color(hex: 0x4be2cf)
            cIconMuted = Color(hex: 0x8b97a8)
            btnBgIdle = Color(hex: 0x1b2230).opacity(0.88)
            btnStrokeIdle = Color.white.opacity(0.10)
            btnBgActive = Color(hex: 0x4be2cf).opacity(0.17)
            btnStrokeActive = Color(hex: 0x4be2cf).opacity(0.75)
            barTrack = Color(hex: 0x2c3545)
            bgGradient = LinearGradient(
                colors: [Color(hex: 0x151b26), Color(hex: 0x0c1018)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
        }
        cWarn = Color(hex: 0xf59e0b)
    }
}

private extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xff) / 255.0
        let g = Double((hex >> 8) & 0xff) / 255.0
        let b = Double(hex & 0xff) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}

// MARK: - Timeline 数据模型与 Provider

struct RStarWidgetEntry: TimelineEntry {
    let date: Date
    let state: WidgetCarState
    let theme: WidgetThemeMode
}

struct RStarWidgetProvider: TimelineProvider {
    let familyScope: String

    init(familyScope: String = "systemMedium") {
        self.familyScope = familyScope
    }

    func placeholder(in context: Context) -> RStarWidgetEntry {
        RStarWidgetEntry(date: Date(), state: .previewSample(), theme: .auto)
    }

    func getSnapshot(in context: Context, completion: @escaping (RStarWidgetEntry) -> Void) {
        completion(loadEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<RStarWidgetEntry>) -> Void) {
        let entry = loadEntry()
        let nextRefresh = Date().addingTimeInterval(15 * 60)
        completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
    }

    private func loadEntry() -> RStarWidgetEntry {
        let store = WidgetSharedStore.shared
        return RStarWidgetEntry(
            date: Date(),
            state: store.loadState(),
            theme: store.theme(forScope: familyScope)
        )
    }
}

// MARK: - 通用视图组件

/// 资源图标加载（带静态缓存，复用 UIImage，避免每次 SwiftUI body 求值重复 IO）
private enum RStarWidgetIconCache {
    private static var cache: [String: UIImage] = [:]

    static func image(named name: String) -> UIImage? {
        if let hit = cache[name] { return hit }
        let subdirs: [String?] = ["WidgetRes", "WidgetRes/widget", "AppRes", "AppRes/widget", "Resources", "widget", "Resources/widget", nil]
        for sub in subdirs {
            if let url = Bundle.main.url(forResource: name, withExtension: "png", subdirectory: sub),
               let img = UIImage(contentsOfFile: url.path) {
                cache[name] = img
                return img
            }
        }
        return nil
    }

    static func iconView(name: String, fallbackSystem: String, tint: Color, size: CGFloat) -> some View {
        Group {
            if let ui = image(named: name) {
                Image(uiImage: ui)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: size, height: size)
            } else {
                Image(systemName: fallbackSystem)
                    .font(.system(size: size * 0.88, weight: .medium))
            }
        }
        .foregroundColor(tint)
    }
}

/// 车控快捷按钮：iOS 17+ AppIntent 后台静默执行；iOS 15–16 Link 深链拉起兜底
private struct RStarCommandButtonView: View {
    let cmd: String
    let iconName: String
    let fallbackSystem: String
    let active: Bool
    let palette: RStarWidgetPalette
    let height: CGFloat

    var body: some View {
        content
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(active ? palette.btnBgActive : palette.btnBgIdle)
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(active ? palette.btnStrokeActive : palette.btnStrokeIdle, lineWidth: active ? 1.3 : 1.0)
            )
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
    }

    private var icon: some View {
        RStarWidgetIconCache.iconView(
            name: iconName,
            fallbackSystem: fallbackSystem,
            tint: active ? palette.cIconOn : palette.cIconIdle,
            size: height * 0.46
        )
    }

    @ViewBuilder
    private var content: some View {
        if #available(iOS 17.0, *) {
            Button(intent: WidgetCmdIntent(command: cmd)) {
                icon
            }
            .buttonStyle(.plain)
        } else {
            Link(destination: URL(string: "rstar://widget?cmd=\(cmd)")!) {
                icon
            }
            .buttonStyle(.plain)
        }
    }
}

/// 右上角手动切深浅按钮（auto / sun / moon 图标随当前模式变化）
private struct RStarThemeToggleButtonView: View {
    let theme: WidgetThemeMode
    let scope: String
    let palette: RStarWidgetPalette
    let size: CGFloat

    var body: some View {
        content
            .frame(width: size, height: size)
            .background(palette.btnBgIdle)
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(palette.btnStrokeIdle, lineWidth: 1.0)
            )
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
    }

    private var icon: some View {
        let name: String
        let sys: String
        switch theme {
        case .auto:
            name = "widget_ic_theme_auto_v3"
            sys = "circle.lefthalf.filled"
        case .light:
            name = "widget_ic_sun_v3"
            sys = "sun.max.fill"
        case .dark:
            name = "widget_ic_moon_v3"
            sys = "moon.fill"
        }
        return RStarWidgetIconCache.iconView(name: name, fallbackSystem: sys, tint: palette.cIconMuted, size: size * 0.58)
    }

    @ViewBuilder
    private var content: some View {
        if #available(iOS 17.0, *) {
            Button(intent: WidgetThemeToggleIntent(scopeKey: scope)) {
                icon
            }
            .buttonStyle(.plain)
        } else {
            let urlStr = "rstar://widget?cmd=theme&scope=\(scope)"
            Link(destination: URL(string: urlStr)!) {
                icon
            }
            .buttonStyle(.plain)
        }
    }
}

/// 右上角刷新按钮
private struct RStarRefreshButtonView: View {
    let palette: RStarWidgetPalette
    let size: CGFloat

    var body: some View {
        content
            .frame(width: size, height: size)
            .background(palette.btnBgIdle)
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(palette.btnStrokeIdle, lineWidth: 1.0)
            )
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
    }

    private var icon: some View {
        RStarWidgetIconCache.iconView(name: "widget_ic_refresh_v3", fallbackSystem: "arrow.clockwise", tint: palette.cIconMuted, size: size * 0.58)
    }

    @ViewBuilder
    private var content: some View {
        if #available(iOS 17.0, *) {
            Button(intent: WidgetRefreshIntent()) {
                icon
            }
            .buttonStyle(.plain)
        } else {
            Link(destination: URL(string: "rstar://widget?cmd=refresh")!) {
                icon
            }
            .buttonStyle(.plain)
        }
    }
}

/// iOS 17+ 规范容器背景（保证桌面圆角一致、不裁切按钮）；iOS 15–16 原样展示自绘渐变背景
private struct RStarWidgetBackgroundModifier: ViewModifier {
    let gradient: LinearGradient
    func body(content: Content) -> some View {
        if #available(iOSApplicationExtension 17.0, *) {
            content.containerBackground(for: .widget) { gradient }
        } else {
            content
        }
    }
}

// MARK: - 4×2 与 2×2 卡片主视图

struct RStarWidgetEntryView: View {
    var entry: RStarWidgetEntry

    @Environment(\.widgetFamily) private var widgetFamily
    @Environment(\.colorScheme) private var colorScheme

    /// auto 模式原生响应 @Environment(\.colorScheme)：系统切深浅色由宿主直接以新环境重绘，零进程冷启、不丢车模与数据
    private var isLight: Bool {
        switch entry.theme {
        case .auto: return colorScheme != .dark
        case .light: return true
        case .dark: return false
        }
    }

    private var palette: RStarWidgetPalette { RStarWidgetPalette(isLight: isLight) }

    private var isSmall: Bool { widgetFamily == .systemSmall }

    private var scopeKey: String { isSmall ? "systemSmall" : "systemMedium" }

    var body: some View {
        Group {
            if isSmall {
                smallCard
            } else {
                mediumCard
            }
        }
        .modifier(RStarWidgetBackgroundModifier(gradient: palette.bgGradient))
    }

    // MARK: 4×2（systemMedium）：车型/状态灯/续航+油量条/车内温度+位置/高清染色车模+舞台光晕/底部 5 键/右上切深浅+刷新
    private var mediumCard: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let padH: CGFloat = 13
            let padV: CGFloat = 10
            let btnH: CGFloat = min(40, max(32, h * 0.235))
            let topH: CGFloat = 22
            let midH = max(46, h - padV * 2 - topH - btnH - 12)
            let p = palette
            let st = entry.state

            ZStack {
                p.bgGradient
                stageGlow(centerX: geo.size.width * 0.72, geoWidth: geo.size.width, geoHeight: h, palette: p)

                VStack(spacing: 5) {
                    // 顶部行：状态圆点 + 车型 + 状态摘要 | 右侧切深浅与刷新
                    HStack(spacing: 6) {
                        Circle()
                            .fill(st.warnDot ? p.cWarn : p.cIconOn)
                            .frame(width: 7, height: 7)
                        Text(st.model)
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundColor(p.cTitle)
                            .lineLimit(1)
                        Text(st.statusText)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(st.warnDot ? p.cWarn : p.cTitle.opacity(0.88))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        HStack(spacing: 5) {
                            RStarThemeToggleButtonView(theme: entry.theme, scope: scopeKey, palette: p, size: 22)
                            RStarRefreshButtonView(palette: p, size: 22)
                        }
                    }
                    .frame(height: topH)

                    // 中部：左续航+油量条+温度位置，右高清染色车模+光晕
                    HStack(spacing: 4) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(alignment: .lastTextBaseline, spacing: 3) {
                                Text(st.rangeText)
                                    .font(.system(size: 34, weight: .heavy, design: .rounded))
                                    .foregroundColor(p.cRange)
                                    .minimumScaleFactor(0.7)
                                    .lineLimit(1)
                                Text(st.rangeUnit)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(p.cSub)
                            }
                            fuelBar(palette: p, width: 112, height: 5)
                            Text(st.tempLocText)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundColor(p.cSub)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .frame(width: max(112, geo.size.width * 0.37), alignment: .leading)

                        Spacer(minLength: 0)

                        ZStack {
                            RadialGradient(
                                colors: [p.cIconOn.opacity(isLight ? 0.24 : 0.26), Color.clear],
                                center: .center, startRadius: 2, endRadius: 88
                            )
                            carImageView(targetW: 640)
                                .scaledToFit()
                                .frame(maxWidth: .infinity, maxHeight: midH - 4)
                                .shadow(color: Color.black.opacity(isLight ? 0.12 : 0.35), radius: 5, x: 0, y: 3)
                        }
                    }
                    .frame(height: midH)

                    // 底部 5 键：锁车 · 启动 · 空调 · 后备箱 · 寻车
                    HStack(spacing: 7) {
                        RStarCommandButtonView(
                            cmd: "lock",
                            iconName: (st.has && !st.locked) ? "widget_ic_unlock_v3" : "widget_ic_lock_v3",
                            fallbackSystem: (st.has && !st.locked) ? "lock.open" : "lock",
                            active: st.has && !st.locked,
                            palette: p, height: btnH
                        )
                        .accessibilityLabel("锁车")
                        RStarCommandButtonView(cmd: "start", iconName: "widget_ic_start_v3", fallbackSystem: "power", active: st.engine, palette: p, height: btnH)
                            .accessibilityLabel("启动")
                        RStarCommandButtonView(cmd: "ac", iconName: "widget_ic_ac_v3", fallbackSystem: "fan", active: st.ac, palette: p, height: btnH)
                            .accessibilityLabel("空调")
                        RStarCommandButtonView(cmd: "trunk", iconName: "widget_ic_trunk_v3", fallbackSystem: "car.side", active: st.trunk, palette: p, height: btnH)
                            .accessibilityLabel("后备箱")
                        RStarCommandButtonView(cmd: "find", iconName: "widget_ic_find_v3", fallbackSystem: "horn", active: false, palette: p, height: btnH)
                            .accessibilityLabel("寻车")
                    }
                }
                .padding(.horizontal, padH)
                .padding(.vertical, padV)
            }
        }
    }

    // MARK: 2×2（systemSmall）：车型/续航/状态/车模/3 键锁车·启动·空调/手切深浅与刷新
    private var smallCard: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let w = geo.size.width
            let padH: CGFloat = 11
            let padV: CGFloat = 9
            let btnH: CGFloat = min(36, max(28, h * 0.21))
            let heroH = max(36, h - padV * 2 - 20 - 28 - 5 - btnH - 12)
            let p = palette
            let st = entry.state

            ZStack {
                p.bgGradient
                stageGlow(centerX: w * 0.5, geoWidth: w, geoHeight: h, palette: p)

                VStack(spacing: 3) {
                    // 顶部：状态点 + 车型 | 切深浅 + 刷新
                    HStack(spacing: 4) {
                        Circle()
                            .fill(st.warnDot ? p.cWarn : p.cIconOn)
                            .frame(width: 6, height: 6)
                        Text(st.model)
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundColor(p.cTitle)
                            .lineLimit(1)
                        Spacer(minLength: 2)
                        RStarThemeToggleButtonView(theme: entry.theme, scope: scopeKey, palette: p, size: 20)
                        RStarRefreshButtonView(palette: p, size: 20)
                    }
                    .frame(height: 20)

                    // 续航 + km + 状态
                    HStack(alignment: .lastTextBaseline, spacing: 3) {
                        Text(st.rangeText)
                            .font(.system(size: 25, weight: .heavy, design: .rounded))
                            .foregroundColor(p.cRange)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        Text(st.rangeUnit)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(p.cSub)
                        Spacer(minLength: 2)
                        Text(st.statusText)
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundColor(st.warnDot ? p.cWarn : p.cSub)
                            .lineLimit(1)
                    }
                    .frame(height: 28)

                    // 油量/续航进度条
                    fuelBar(palette: p, width: w - padH * 2, height: 4.5)

                    // 车模大图 + 舞台光晕
                    ZStack {
                        RadialGradient(
                            colors: [p.cIconOn.opacity(isLight ? 0.22 : 0.24), Color.clear],
                            center: .center, startRadius: 1, endRadius: 64
                        )
                        carImageView(targetW: 480)
                            .scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: heroH)
                            .shadow(color: Color.black.opacity(isLight ? 0.10 : 0.32), radius: 4, x: 0, y: 2)
                    }
                    .frame(height: heroH)

                    // 底部 3 键：锁车 · 启动 · 空调
                    HStack(spacing: 7) {
                        RStarCommandButtonView(
                            cmd: "lock",
                            iconName: (st.has && !st.locked) ? "widget_ic_unlock_v3" : "widget_ic_lock_v3",
                            fallbackSystem: (st.has && !st.locked) ? "lock.open" : "lock",
                            active: st.has && !st.locked,
                            palette: p, height: btnH
                        )
                        RStarCommandButtonView(cmd: "start", iconName: "widget_ic_start_v3", fallbackSystem: "power", active: st.engine, palette: p, height: btnH)
                        RStarCommandButtonView(cmd: "ac", iconName: "widget_ic_ac_v3", fallbackSystem: "fan", active: st.ac, palette: p, height: btnH)
                    }
                }
                .padding(.horizontal, padH)
                .padding(.vertical, padV)
            }
        }
    }

    private func carImageView(targetW: Int) -> Image {
        let st = entry.state
        let ui = WidgetCarColorizer.shared.carUIImage(paintHex: st.paint, matte: st.matte, targetW: targetW)
        if let ui = ui {
            return Image(uiImage: ui)
        }
        return Image(systemName: "car.fill")
    }

    private func fuelBar(palette: RStarWidgetPalette, width: CGFloat, height: CGFloat) -> some View {
        GeometryReader { _ in
            ZStack(alignment: .leading) {
                Capsule().fill(palette.barTrack)
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [palette.cIconOn, Color(hex: 0x2dd4bf)],
                            startPoint: .leading, endPoint: .trailing
                        )
                    )
                    .frame(width: max(4, width * CGFloat(min(100, max(0, entry.state.fuelPct))) / 100.0))
            }
        }
        .frame(width: width, height: height)
    }

    private func stageGlow(centerX: CGFloat, geoWidth: CGFloat, geoHeight: CGFloat, palette: RStarWidgetPalette) -> some View {
        RadialGradient(
            colors: [palette.cIconOn.opacity(isLight ? 0.10 : 0.12), Color.clear],
            center: UnitPoint(x: centerX / max(1, geoWidth), y: 0.55),
            startRadius: 4,
            endRadius: max(geoWidth, geoHeight) * 0.55
        )
    }
}

// MARK: - Widget 注册（同时注册 4×2 systemMedium 与 2×2 systemSmall）

struct RStarMediumWidget: Widget {
    let kind: String = "RStarMediumWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: RStarWidgetProvider(familyScope: "systemMedium")) { entry in
            RStarWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("R星车控 4×2")
        .description("特斯拉风旗舰车控卡：续航、油量、车内温度、位置、高清车漆车模与 5 键车控，支持三态深浅切换。")
        .supportedFamilies([.systemMedium])
    }
}

struct RStarSmallWidget: Widget {
    let kind: String = "RStarSmallWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: RStarWidgetProvider(familyScope: "systemSmall")) { entry in
            RStarWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("R星车控 2×2")
        .description("精简车控卡：车型、续航、状态、染色车模与 3 键快捷控车，支持三态深浅切换。")
        .supportedFamilies([.systemSmall])
    }
}

@main
struct RStarWidgetsBundle: WidgetBundle {
    var body: some Widget {
        RStarMediumWidget()
        RStarSmallWidget()
    }
}
