import Foundation
import UIKit

/// iOS 原生底部液态玻璃导航悬浮层（1:1 复刻 Android `GlassBar` 视觉算法与图标路径）。
///
/// 核心特征（与原版 `GlassBar.smali` 字节码一致）：
/// - 分体布局：左侧胶囊严格贴合 H5 `#tabbar` 热区，右侧独立圆形玻璃钮严格贴合 H5 `#navPlus` 热区（圆心重合、直径同高）。
/// - 图标：原版自绘 24×24 线性图标（房子 icon 0、方向盘辐条 icon 1、人像 icon 3），线宽 `1.6 * (iconBox/24)`，圆角线帽。
/// - 排布：未选中只画图标居中；选中项展开「图标 + 文字」（文字字号 `0.201*h`、色 `#14171B`）并套原版亮薄荷水晶胶囊（#3FD0BE/#7FE7D6/#57E0CF 径向渐变 + 顶部白高光 + 双描边 + 青晕）；
///   3 个槽位中心用原版 `anchorFor` 公式计算，选中切换平滑动画过渡。
/// - 玻璃材质：iOS 26+ 通过运行时 `NSClassFromString("UIGlassEffect")` 启用系统真液态玻璃（免编译期 SDK 符号依赖），
///   低版本回退通透 `systemThinMaterial`；配顶部亮、底部柔的渐变玻璃高光描边（绝无黑色描边）与柔和投影。
/// - 显隐：综合前端 `onVisible`、前端 `onKeyboard(1/0)`、原生键盘显隐标志 `nativeKeyboardVisible` 与页面级抑制 `pageSuppressNav`（登录页/加载页隐藏）。

/// 原版 `GlassBar.drawCrystalPill` 1:1 自绘亮薄荷水晶胶囊。
/// 使用纯 CoreGraphics 绘制（不使用原生 layer.border），确保真机与离屏渲染一致、绝无黑框或竖线伪影。
final class PillCrystalView: UIView {
    /// 构建标记（供 IPA 二进制校验新代码已编入）
    static let buildTag = "PillCrystalView.drawCrystalPill.v4"

    private static func rgba(_ hex: UInt32, _ alphaScale: CGFloat = 1.0) -> CGColor {
        let r = CGFloat((hex >> 16) & 0xFF) / 255.0
        let g = CGFloat((hex >> 8) & 0xFF) / 255.0
        let b = CGFloat(hex & 0xFF) / 255.0
        let a = CGFloat((hex >> 24) & 0xFF) / 255.0 * alphaScale
        return UIColor(red: r, green: g, blue: b, alpha: max(0, min(1, a))).cgColor
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let w = bounds.width
        let h = bounds.height
        guard w > 4, h > 4 else { return }

        let left: CGFloat = 0
        let top: CGFloat = 0
        let bottom = h
        let centerX = w * 0.5
        let centerY = h * 0.5
        let radius = h * 0.5
        let capsuleRect = CGRect(x: left, y: top, width: w, height: h)

        // 1. 基础青底（外部光晕由外层 CAGradientLayer 椭圆径向渐变柔和绘制，无 setShadow 硬边伪影）
        ctx.saveGState()
        ctx.setFillColor(Self.rgba(0x553FD0BE))
        ctx.addPath(UIBezierPath(roundedRect: capsuleRect, cornerRadius: radius).cgPath)
        ctx.fillPath()
        ctx.restoreGState()

        // 2. 胶囊内部渐变层（严格 clip 在圆角矩形内）
        let clipPath = UIBezierPath(roundedRect: capsuleRect, cornerRadius: radius).cgPath
        ctx.saveGState()
        ctx.addPath(clipPath)
        ctx.clip()

        let cs = CGColorSpaceCreateDeviceRGB()

        // (a) 主径向渐变：#F53FD0BE -> #B07FE7D6 -> #FF3FD0BE -> #FF57E0CF（中心 left+0.36w, centerY-0.06h，半径 0.62w）
        let mainCenter = CGPoint(x: left + 0.36 * w, y: centerY - 0.06 * h)
        let mainCols = [
            Self.rgba(0xF53FD0BE),
            Self.rgba(0xB07FE7D6),
            Self.rgba(0xFF3FD0BE),
            Self.rgba(0xFF57E0CF),
        ] as CFArray
        var mainLocs: [CGFloat] = [0.0, 0.36, 0.72, 1.0]
        if let g1 = CGGradient(colorsSpace: cs, colors: mainCols, locations: &mainLocs) {
            ctx.drawRadialGradient(g1, startCenter: mainCenter, startRadius: 0, endCenter: mainCenter, endRadius: 0.62 * w, options: [.drawsAfterEndLocation])
        }

        // (b) 次径向渐变：左上局部青晕 #B83FD0BE -> #003FD0BE（中心 left+0.42w, centerY-0.12h，半径 0.38w）
        let subCenter = CGPoint(x: left + 0.42 * w, y: centerY - 0.12 * h)
        let subCols = [Self.rgba(0xB83FD0BE), Self.rgba(0x003FD0BE)] as CFArray
        if let g2 = CGGradient(colorsSpace: cs, colors: subCols, locations: nil) {
            ctx.drawRadialGradient(g2, startCenter: subCenter, startRadius: 0, endCenter: subCenter, endRadius: 0.38 * w, options: [.drawsAfterEndLocation])
        }

        // (c) 底部白色反光 LinearGradient：#38FFFFFF -> #B0FFFFFF -> #00FFFFFF（bottom-0.7h -> bottom）
        let botCols = [Self.rgba(0x38FFFFFF), Self.rgba(0xB0FFFFFF), Self.rgba(0x00FFFFFF)] as CFArray
        var botLocs: [CGFloat] = [0.0, 0.5, 1.0]
        if let g3 = CGGradient(colorsSpace: cs, colors: botCols, locations: &botLocs) {
            ctx.drawLinearGradient(g3, start: CGPoint(x: centerX, y: bottom - 0.7 * h), end: CGPoint(x: centerX, y: bottom), options: [])
        }

        // (d) 顶部白色液态高光带 LinearGradient：#F7FFFFFF -> #66FFFFFF -> #00FFFFFF（top -> top+0.26h）
        let topCols = [Self.rgba(0xF7FFFFFF), Self.rgba(0x66FFFFFF), Self.rgba(0x00FFFFFF)] as CFArray
        var topLocs: [CGFloat] = [0.0, 0.5, 1.0]
        if let g4 = CGGradient(colorsSpace: cs, colors: topCols, locations: &topLocs) {
            ctx.drawLinearGradient(g4, start: CGPoint(x: centerX, y: top), end: CGPoint(x: centerX, y: top + 0.26 * h), options: [])
        }

        ctx.restoreGState()

        // 3. 双层描边（无原生 borderWidth，纯 CGPath stroke）
        // 外圈：#F2FFFFFF，线宽 max(1, 0.008*h)
        let swOuter = max(1.0, 0.008 * h)
        let outerRect = capsuleRect.insetBy(dx: swOuter * 0.5, dy: swOuter * 0.5)
        ctx.saveGState()
        ctx.setStrokeColor(Self.rgba(0xF2FFFFFF))
        ctx.setLineWidth(swOuter)
        ctx.addPath(UIBezierPath(roundedRect: outerRect, cornerRadius: max(1, radius - swOuter * 0.5)).cgPath)
        ctx.strokePath()
        ctx.restoreGState()

        // 内圈：#66B7F4EC，inset 0.038*h，线宽 max(1, 0.012*h)
        let insetIn = 0.038 * h
        let swInner = max(1.0, 0.012 * h)
        let innerRect = capsuleRect.insetBy(dx: insetIn + swInner * 0.5, dy: insetIn + swInner * 0.5)
        if innerRect.width > 2, innerRect.height > 2 {
            ctx.saveGState()
            ctx.setStrokeColor(Self.rgba(0x66B7F4EC))
            ctx.setLineWidth(swInner)
            ctx.addPath(UIBezierPath(roundedRect: innerRect, cornerRadius: max(1, radius - insetIn - swInner * 0.5)).cgPath)
            ctx.strokePath()
            ctx.restoreGState()
        }
    }
}

final class GlassNavOverlay: UIView {
    static let kPlus = "plus"
    static let kLabelHome = "首页"
    static let kLabelCtrl = "车控"
    static let kLabelMe = "我的"
    static let kTabCtrl = "pCtrl"
    static let kTabMe = "pMe"
    static let kTabHome = "pHome"

    private(set) var currentTabIndex: Int = 0 // 0=首页 1=车控 2=我的
    private(set) var plusIconKey: String = "plus"
    private(set) var themeFlag: Int = 0       // 1=浅色 0=深色（与前端 onTheme 一致；初始随系统外观）
    private(set) var visibleFlag: Int = 1
    private(set) var keyboardFlag: Int = 0    // 前端桥语义：1=键盘在/弹层临时撤条（隐藏），0=恢复

    /// 原生键盘显示标志（由容器键盘通知驱动，不覆盖前端桥 `keyboardFlag`）
    var nativeKeyboardVisible: Bool = false {
        didSet { if nativeKeyboardVisible != oldValue { refreshVisibility() } }
    }
    /// 页面级抑制（登录 `#setup` 可见 / 加载中 / 页面 kb 类），由容器根据 H5 DOM 同步
    private(set) var pageSuppressNav: Bool = true {
        didSet { if pageSuppressNav != oldValue { refreshVisibility() } }
    }

    private var tabGeomCache: String = "0.0,0.0,0.0,0.0"

    // 主胶囊：外层阴影壳 + 玻璃层 + 渐变描边层
    private let glassBackdropView = UIView()
    private let capsuleEffectView: UIVisualEffectView
    private let capsuleTintView = UIView()
    private let pillGlowView = UIView()
    private var navPillAnimating = false
    private var lastLaidOutTabIndex: Int = -1
    private var navLastTargetPillFrame: CGRect = .zero
    private let pillGlowGradient = CAGradientLayer()
    private let selectionPillView = PillCrystalView()
    private let rimView = UIView()
    private let rimGradient = CAGradientLayer()
    private let rimMask = CAShapeLayer()

    private let tabIcons: [UIImageView] = (0..<3).map { _ in UIImageView() }
    private let tabLabels: [UILabel] = [GlassNavOverlay.kLabelHome, GlassNavOverlay.kLabelCtrl, GlassNavOverlay.kLabelMe].map { text in
        let lb = UILabel()
        lb.text = text
        lb.textAlignment = .center
        lb.isUserInteractionEnabled = false
        return lb
    }

    // 右侧独立加号圆：外层阴影壳 + 玻璃层 + 图标 + 圆形渐变描边
    private let plusCircleView = UIView()
    private let plusEffectView: UIVisualEffectView
    private let plusTintView = UIView()
    private let plusIconView = UIImageView()
    private let plusRimView = UIView()
    private let plusRimGradient = CAGradientLayer()
    private let plusRimMask = CAShapeLayer()

    private var navPlusExtraFrame: CGRect?
    private var lastIconRenderKey: String = ""
    private var lastScrollPostTime: CFTimeInterval = 0
    private var scrollFlushScheduled: Bool = false

    override init(frame: CGRect) {
        // 初始深浅色跟随系统 trait，首次同步后立即与 H5 一致
        let initLight = UITraitCollection.current.userInterfaceStyle == .light
        themeFlag = initLight ? 1 : 0

        capsuleEffectView = UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterial))
        plusEffectView = UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterial))
        super.init(frame: frame)

        isUserInteractionEnabled = false
        backgroundColor = .clear
        clipsToBounds = false

        // --- 主胶囊 ---
        glassBackdropView.backgroundColor = .clear
        glassBackdropView.isUserInteractionEnabled = false
        glassBackdropView.layer.masksToBounds = false
        addSubview(glassBackdropView)

        capsuleEffectView.clipsToBounds = true
        capsuleEffectView.layer.cornerCurve = .continuous
        capsuleEffectView.isUserInteractionEnabled = false
        glassBackdropView.addSubview(capsuleEffectView)

        capsuleTintView.isUserInteractionEnabled = false
        capsuleEffectView.contentView.addSubview(capsuleTintView)

        // 选中水晶胶囊：自绘原版 drawCrystalPill（多径向亮青水晶 + 白色液态高光 + 青晕外发光 + 双层描边）
        selectionPillView.isUserInteractionEnabled = false
        selectionPillView.backgroundColor = .clear
        selectionPillView.isOpaque = false
        selectionPillView.layer.borderWidth = 0
        selectionPillView.layer.shadowOpacity = 0
        pillGlowView.isUserInteractionEnabled = false
        pillGlowView.backgroundColor = .clear
        // FIX5_NAV_GLOW：原版无此外置薄荷矩形色块，停用 pillGlowView，只保留 selectionPillView 水晶渐变胶囊
        pillGlowView.isHidden = true
        pillGlowView.alpha = 0
        pillGlowGradient.type = .radial
        pillGlowGradient.startPoint = CGPoint(x: 0.5, y: 0.5)
        pillGlowGradient.endPoint = CGPoint(x: 1.0, y: 0.5)
        pillGlowGradient.locations = [0.0, 0.52, 1.0]
        pillGlowGradient.colors = [
            UIColor(red: 0x3F / 255.0, green: 0xD0 / 255.0, blue: 0xBE / 255.0, alpha: 0.24).cgColor,
            UIColor(red: 0x3F / 255.0, green: 0xD0 / 255.0, blue: 0xBE / 255.0, alpha: 0.09).cgColor,
            UIColor(red: 0x3F / 255.0, green: 0xD0 / 255.0, blue: 0xBE / 255.0, alpha: 0.0).cgColor,
        ]
        // FIX5_NAV_GLOW：不再把 pillGlowView 挂入视图层级，彻底消除直角薄荷色块
        capsuleEffectView.contentView.addSubview(selectionPillView)

        for i in 0..<3 {
            let iv = tabIcons[i]
            iv.contentMode = .scaleAspectFit
            iv.isUserInteractionEnabled = false
            capsuleEffectView.contentView.addSubview(iv)
            tabLabels[i].isUserInteractionEnabled = false
            capsuleEffectView.contentView.addSubview(tabLabels[i])
        }

        // 渐变高光描边（主胶囊）
        rimView.backgroundColor = .clear
        rimView.isUserInteractionEnabled = false
        rimGradient.colors = [
            UIColor.white.withAlphaComponent(0.78).cgColor,
            UIColor.white.withAlphaComponent(0.22).cgColor,
            UIColor.white.withAlphaComponent(0.42).cgColor,
        ]
        rimGradient.locations = [0.0, 0.5, 1.0]
        rimGradient.startPoint = CGPoint(x: 0.5, y: 0.0)
        rimGradient.endPoint = CGPoint(x: 0.5, y: 1.0)
        rimMask.fillColor = nil
        rimMask.strokeColor = UIColor.white.cgColor
        rimMask.lineWidth = 1.4
        rimGradient.mask = rimMask
        rimView.layer.addSublayer(rimGradient)
        addSubview(rimView)

        // --- 右侧加号圆 ---
        plusCircleView.backgroundColor = .clear
        plusCircleView.isUserInteractionEnabled = false
        plusCircleView.layer.masksToBounds = false
        plusCircleView.layer.shadowColor = UIColor.black.cgColor
        addSubview(plusCircleView)

        plusEffectView.clipsToBounds = true
        plusEffectView.layer.cornerCurve = .continuous
        plusEffectView.isUserInteractionEnabled = false
        plusCircleView.addSubview(plusEffectView)

        plusTintView.isUserInteractionEnabled = false
        plusEffectView.contentView.addSubview(plusTintView)

        plusIconView.contentMode = .scaleAspectFit
        plusIconView.isUserInteractionEnabled = false
        plusEffectView.contentView.addSubview(plusIconView)

        plusRimView.backgroundColor = .clear
        plusRimView.isUserInteractionEnabled = false
        plusRimGradient.colors = rimGradient.colors
        plusRimGradient.locations = [0.0, 0.5, 1.0]
        plusRimGradient.startPoint = CGPoint(x: 0.5, y: 0.0)
        plusRimGradient.endPoint = CGPoint(x: 0.5, y: 1.0)
        plusRimMask.fillColor = nil
        plusRimMask.strokeColor = UIColor.white.cgColor
        plusRimMask.lineWidth = 1.4
        plusRimGradient.mask = plusRimMask
        plusRimView.layer.addSublayer(plusRimGradient)
        plusCircleView.addSubview(plusRimView)

        updateGlassEffectsAndColors()
        updateIconsIfNeeded(force: true)
        refreshVisibility()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var isLightTheme: Bool { themeFlag != 0 }

    // MARK: - 液态玻璃材质（运行时动态启用 iOS 26 UIGlassEffect，低版本优雅回退）

    private static func makeGlassEffect(isLight: Bool) -> UIVisualEffect {
        if #available(iOS 26.0, *) {
            // 通过 NSClassFromString 动态获取，确保在旧 Xcode SDK（无 UIGlassEffect 符号）下同样编译通过
            if let glassCls = NSClassFromString("UIGlassEffect") as? NSObject.Type {
                let obj = glassCls.init()
                if let fx = obj as? UIVisualEffect {
                    return fx
                }
            }
        }
        return UIBlurEffect(style: isLight ? .systemThinMaterial : .systemMaterial)
    }

    private func updateGlassEffectsAndColors() {
        let fx = Self.makeGlassEffect(isLight: isLightTheme)
        capsuleEffectView.effect = fx
        plusEffectView.effect = fx

        capsuleTintView.backgroundColor = UIColor.white.withAlphaComponent(isLightTheme ? 0.05 : 0.02)
        plusTintView.backgroundColor = UIColor.white.withAlphaComponent(isLightTheme ? 0.06 : 0.02)

        let rimAlphas: [CGFloat] = isLightTheme ? [0.78, 0.24, 0.48] : [0.42, 0.10, 0.22]
        let rimColors = rimAlphas.map { UIColor.white.withAlphaComponent($0).cgColor }
        rimGradient.colors = rimColors
        plusRimGradient.colors = rimColors

        glassBackdropView.layer.shadowOpacity = isLightTheme ? 0.11 : 0.28
        glassBackdropView.layer.shadowRadius = 16
        glassBackdropView.layer.shadowOffset = CGSize(width: 0, height: 6)
        plusCircleView.layer.shadowOpacity = isLightTheme ? 0.11 : 0.28
        plusCircleView.layer.shadowRadius = 12
        plusCircleView.layer.shadowOffset = CGSize(width: 0, height: 5)

        selectionPillView.backgroundColor = .clear
        selectionPillView.setNeedsDisplay()

        updateIconsIfNeeded(force: true)
        setNeedsLayout()
    }

    // MARK: - 原版图标路径（24×24 坐标系，线宽 1.6）

    private static func makeIconImage(iconId: Int, size: CGFloat, color: UIColor) -> UIImage {
        let side = max(8, size)
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side))
        let img = renderer.image { _ in
            let s = side / 24.0
            let lineWidth = max(1.2, 1.6 * s)
            let colorCG = color.cgColor

            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * s, y: y * s) }
            func strokePath(_ build: (UIBezierPath) -> Void) {
                let p = UIBezierPath()
                build(p)
                p.lineWidth = lineWidth
                p.lineCapStyle = .round
                p.lineJoinStyle = .round
                color.setStroke()
                p.stroke()
            }
            let circleColor = UIColor(cgColor: colorCG)
            _ = circleColor

            if iconId == 0 {
                // 首页房子（原版 :cond_1 分支）
                strokePath { p in
                    p.move(to: pt(4.6, 10.6))
                    p.addLine(to: pt(12.0, 4.6))
                    p.addLine(to: pt(19.4, 10.6))
                    p.move(to: pt(6.2, 9.6))
                    p.addLine(to: pt(6.2, 19.0))
                    p.addLine(to: pt(10.0, 19.0))
                    p.addLine(to: pt(10.0, 14.6))
                    p.addLine(to: pt(14.0, 14.6))
                    p.addLine(to: pt(14.0, 19.0))
                    p.addLine(to: pt(17.8, 19.0))
                    p.addLine(to: pt(17.8, 9.6))
                }
            } else if iconId == 1 {
                // 车控方向盘（原版 icon 1：外圆 + 内圆 + 三辐条）
                strokePath { p in
                    p.addArc(withCenter: pt(12.0, 12.0), radius: 8.6 * s, startAngle: 0, endAngle: .pi * 2, clockwise: true)
                }
                strokePath { p in
                    p.addArc(withCenter: pt(12.0, 12.0), radius: 2.4 * s, startAngle: 0, endAngle: .pi * 2, clockwise: true)
                }
                strokePath { p in
                    p.move(to: pt(12.0, 9.6)); p.addLine(to: pt(12.0, 3.6))
                    p.move(to: pt(10.2, 13.6)); p.addLine(to: pt(6.3, 17.0))
                    p.move(to: pt(13.8, 13.6)); p.addLine(to: pt(17.7, 17.0))
                }
            } else {
                // 我的人像（原版 icon 3：圆头 + 双肩弧线）
                strokePath { p in
                    p.addArc(withCenter: pt(12.0, 8.6), radius: 3.5 * s, startAngle: 0, endAngle: .pi * 2, clockwise: true)
                }
                strokePath { p in
                    p.move(to: pt(4.6, 19.0))
                    p.addCurve(to: pt(12.0, 14.0), controlPoint1: pt(4.6, 15.4), controlPoint2: pt(8.6, 14.0))
                    p.addCurve(to: pt(19.4, 19.0), controlPoint1: pt(15.4, 14.0), controlPoint2: pt(19.4, 15.4))
                }
            }
        }
        return img
    }

    private static func makePlusGlyphImage(size: CGFloat, color: UIColor) -> UIImage {
        let side = max(8, size)
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side))
        return renderer.image { _ in
            let s = side / 24.0
            let p = UIBezierPath()
            p.move(to: CGPoint(x: 6.4 * s, y: 12.0 * s))
            p.addLine(to: CGPoint(x: 17.6 * s, y: 12.0 * s))
            p.move(to: CGPoint(x: 12.0 * s, y: 6.4 * s))
            p.addLine(to: CGPoint(x: 12.0 * s, y: 17.6 * s))
            p.lineWidth = max(1.2, 1.6 * s)
            p.lineCapStyle = .round
            color.setStroke()
            p.stroke()
        }
    }

    private var normalIconColor: UIColor {
        // 原版 drawTabs：深色 0xA8FFFFFF，浅色 0x93404A55
        return isLightTheme
            ? UIColor(red: 0x40 / 255.0, green: 0x4A / 255.0, blue: 0x55 / 255.0, alpha: 0x93 / 255.0)
            : UIColor.white.withAlphaComponent(0xA8 / 255.0)
    }

    private var selectedInkColor: UIColor {
        // 原版选中图标与文字颜色 0xFF14171B
        return UIColor(red: 0x14 / 255.0, green: 0x17 / 255.0, blue: 0x1B / 255.0, alpha: 1.0)
    }

    private func updateIconsIfNeeded(force: Bool = false) {
        let h = bounds.height > 4 ? bounds.height : 75.0
        let iconBox = 0.45 * h
        let key = String(format: "%.2f_%d_%d", iconBox, isLightTheme ? 1 : 0, plusIconKey.hashValue)
        guard force || key != lastIconRenderKey else { return }
        lastIconRenderKey = key

        for i in 0..<3 {
            // 原版图标映射：tab0->icon0, tab1->icon1, tab2->icon3
            let iconId = (i == 2) ? 3 : i
            tabIcons[i].image = Self.makeIconImage(iconId: iconId, size: iconBox, color: normalIconColor)
            tabIcons[i].tag = -2
        }

        let plusSize = plusIconView.bounds.width > 4 ? plusIconView.bounds.width : iconBox
        let plusColor = isLightTheme
            ? UIColor(red: 0x4E / 255.0, green: 0x55 / 255.0, blue: 0x60 / 255.0, alpha: 1.0)
            : UIColor(red: 0xDD / 255.0, green: 0xE2 / 255.0, blue: 0xEA / 255.0, alpha: 1.0)

        if plusIconKey == "key" || plusIconKey == "keyon" {
            let themeDir = isLightTheme ? "light" : "dark"
            let fabPath = Bundle.main.path(forResource: plusIconKey, ofType: "png", inDirectory: "AppRes/fab/\(themeDir)")
                ?? Bundle.main.path(forResource: plusIconKey, ofType: "png", inDirectory: "Resources/fab/\(themeDir)")
            if let path = fabPath, let img = UIImage(contentsOfFile: path) {
                plusIconView.image = img
            } else {
                plusIconView.image = UIImage(systemName: plusIconKey == "keyon" ? "key.fill" : "key")
                plusIconView.tintColor = UIColor(red: 0x14 / 255.0, green: 0x9C / 255.0, blue: 0x8C / 255.0, alpha: 1.0)
            }
            _ = plusColor
            _ = plusSize
        } else {
            plusIconView.image = Self.makePlusGlyphImage(size: plusSize, color: plusColor)
        }

        for i in 0..<3 {
            tabLabels[i].font = UIFont.systemFont(ofSize: max(11, 0.201 * h), weight: .medium)
            tabLabels[i].textColor = selectedInkColor
        }
    }

    // MARK: - 原版 anchorFor 锚点算法

    private static func anchorFor(i: Int, sel: Int, x0: CGFloat, availW: CGFloat, widths: [CGFloat]) -> CGFloat {
        let s = min(2, max(0, sel))
        let t = min(2, max(0, i))
        let wSel = widths[s]
        let rest = max(0.0, (availW - wSel) * 0.5)
        if t < s {
            return x0 + rest * (CGFloat(t) + 0.5)
        } else if t == s {
            return x0 + rest * CGFloat(s) + wSel * 0.5
        } else {
            return x0 + rest * CGFloat(s) + wSel + rest * (CGFloat(t - s) - 0.5)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let h = bounds.height
        guard w > 20, h > 20 else { return }

        // 1. 主胶囊玻璃层与阴影
        capsuleEffectView.frame = CGRect(x: 0, y: 0, width: w, height: h)
        capsuleEffectView.layer.cornerRadius = h * 0.5
        glassBackdropView.frame = CGRect(x: 0, y: 0, width: w, height: h)
        glassBackdropView.layer.shadowPath = UIBezierPath(roundedRect: capsuleEffectView.frame, cornerRadius: h * 0.5).cgPath
        capsuleTintView.frame = capsuleEffectView.bounds

        rimView.frame = CGRect(x: 0, y: 0, width: w, height: h)
        rimGradient.frame = rimView.bounds
        rimMask.frame = rimView.bounds
        rimMask.path = UIBezierPath(roundedRect: rimView.bounds.insetBy(dx: 0.8, dy: 0.8), cornerRadius: max(1, h * 0.5 - 0.8)).cgPath

        // 2. 原版 drawTabs 尺寸常量
        let s0 = 0.6 * h
        let iconBox = 0.45 * h
        let textSize = 0.335 * s0
        let textGap = 0.06 * s0
        let padX = 0.33 * s0
        let iconSlotW = 0.56 * s0
        let font = UIFont.systemFont(ofSize: textSize, weight: .medium)
        let texts = [GlassNavOverlay.kLabelHome, GlassNavOverlay.kLabelCtrl, GlassNavOverlay.kLabelMe]
        var widths = [CGFloat](repeating: 0, count: 3)
        for i in 0..<3 {
            let tw = (texts[i] as NSString).size(withAttributes: [.font: font]).width
            widths[i] = (padX + iconSlotW + textGap + tw + padX) * 0.94
        }

        let k = currentTabIndex
        // iOS 的 bounds 已严格等于 H5 `#tabbar`（原版 x0=bar.left+0.16h、availW=bar.width-0.32h 正好对应此内容区）
        let x0: CGFloat = 0
        let availW = w
        var centers = [CGFloat](repeating: 0, count: 3)
        for i in 0..<3 {
            centers[i] = Self.anchorFor(i: i, sel: k, x0: x0, availW: availW, widths: widths)
        }

        // 水晶胶囊尺寸（原版宽 1.05*widths[sel]，高 0.66h*1.15）
        let rawPillW = 1.05 * widths[k]
        let pillW = min(rawPillW, availW)
        let pillH = min(h - 4, 0.66 * h * 1.15)
        let centerClampMin = pillW * 0.5
        let centerClampMax = availW - pillW * 0.5
        let pillCenterX = max(centerClampMin, min(centerClampMax, Self.anchorFor(i: k, sel: k, x0: x0, availW: availW, widths: widths)))

        // 3. 右侧加号圆：圆心严格对齐 H5 `#navPlus` 中心，直径与 H5 `#navPlus` 一致（不再截小到 54）
        let plusD: CGFloat
        var plusCenterLocal: CGPoint
        if let pf = navPlusExtraFrame, pf.width > 8 && pf.height > 8 {
            plusD = min(pf.width, pf.height)
            plusCenterLocal = CGPoint(x: pf.midX - frame.minX, y: pf.midY - frame.minY)
        } else {
            plusD = h
            plusCenterLocal = CGPoint(x: w + h * 0.16 + plusD * 0.5, y: h * 0.5)
        }
        plusCircleView.bounds = CGRect(x: 0, y: 0, width: plusD, height: plusD)
        plusCircleView.center = plusCenterLocal
        plusEffectView.frame = plusCircleView.bounds
        plusEffectView.layer.cornerRadius = plusD * 0.5
        plusTintView.frame = plusEffectView.bounds
        plusCircleView.layer.shadowPath = UIBezierPath(ovalIn: plusCircleView.bounds).cgPath

        plusRimView.frame = plusCircleView.bounds
        plusRimGradient.frame = plusRimView.bounds
        plusRimMask.path = UIBezierPath(ovalIn: plusRimView.bounds.insetBy(dx: 0.8, dy: 0.8)).cgPath

        plusIconView.frame = CGRect(x: (plusD - plusD * 0.45) * 0.5, y: (plusD - plusD * 0.45) * 0.5, width: plusD * 0.45, height: plusD * 0.45)

        // 4. 图标与文字摆放（未选中只图标居中；选中图标+文字横向组合居中于水晶胶囊）
        updateIconsIfNeeded()

        // FIX5_NAV_SYNC：先算好每个图标/文字的目标 frame，与水晶胶囊放在同一个动画闭包里同步插值
        var targetIconFrames = [CGRect](repeating: .zero, count: 3)
        var targetLabelFrames = [CGRect](repeating: .zero, count: 3)
        var targetLabelHidden = [Bool](repeating: true, count: 3)
        var targetIconImages = [UIImage?](repeating: nil, count: 3)

        for i in 0..<3 {
            let iconId = (i == 2) ? 3 : i
            if i == k {
                let twText = (texts[i] as NSString).size(withAttributes: [.font: font]).width
                let fullContentW = iconBox + textGap + twText
                let iconCenterX: CGFloat
                if fullContentW > pillW * 0.92 {
                    iconCenterX = (pillCenterX - fullContentW * 0.5) + iconBox * 0.5
                } else {
                    iconCenterX = (pillCenterX - fullContentW * 0.5) + iconBox * 0.5 + iconBox * 0.02
                }
                targetIconFrames[i] = CGRect(x: iconCenterX - iconBox * 0.5, y: h * 0.5 - iconBox * 0.5, width: iconBox, height: iconBox)
                targetIconImages[i] = Self.makeIconImage(iconId: iconId, size: iconBox, color: selectedInkColor)
                let textLeft = iconCenterX + iconBox * 0.5 + textGap
                targetLabelFrames[i] = CGRect(x: textLeft, y: h * 0.5 - font.lineHeight * 0.5, width: twText + 4, height: font.lineHeight)
                targetLabelHidden[i] = false
            } else {
                targetIconFrames[i] = CGRect(x: centers[i] - iconBox * 0.5, y: h * 0.5 - iconBox * 0.5, width: iconBox, height: iconBox)
                targetIconImages[i] = Self.makeIconImage(iconId: iconId, size: iconBox, color: normalIconColor)
                targetLabelFrames[i] = CGRect(x: centers[i] - (texts[i] as NSString).size(withAttributes: [.font: font]).width * 0.5, y: h * 0.5 - font.lineHeight * 0.5, width: (texts[i] as NSString).size(withAttributes: [.font: font]).width + 4, height: font.lineHeight)
                targetLabelHidden[i] = true
            }
        }

        let targetPillFrame = CGRect(x: pillCenterX - pillW * 0.5, y: (h - pillH) * 0.5, width: pillW, height: pillH)

        // 若胶囊正在向同一目标位置滑动，忽略中途重复 layout，避免 beginFromCurrentState 反复重启动画导致卡顿
        if navPillAnimating && targetPillFrame.equalTo(navLastTargetPillFrame) {
            return
        }

        let applyPill = {
            self.selectionPillView.frame = targetPillFrame
            self.selectionPillView.setNeedsDisplay()
            for i in 0..<3 {
                self.tabIcons[i].frame = targetIconFrames[i]
                self.tabLabels[i].frame = targetLabelFrames[i]
                self.tabLabels[i].isHidden = targetLabelHidden[i]
                if let img = targetIconImages[i] {
                    self.tabIcons[i].image = img
                    self.tabIcons[i].tag = (i == self.currentTabIndex) ? -1 : -2
                }
            }
        }

        // 非首次布局且 Tab 未变化时直接落位（尺寸变化/滚动重排不做位移动画）；切换 Tab 时同步动画
        let tabChanged = (lastLaidOutTabIndex != k)
        lastLaidOutTabIndex = k
        if window != nil && tabChanged {
            navPillAnimating = true
            navLastTargetPillFrame = targetPillFrame
            UIView.animate(withDuration: 0.24, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut], animations: applyPill, completion: { _ in
                self.navPillAnimating = false
            })
        } else {
            navPillAnimating = false
            applyPill()
        }

        // tabGeom 缓存（原版为 3 个中心相对 bar.left 的偏移 + bar.width）
        tabGeomCache = String(format: "%.1f,%.1f,%.1f,%.1f", centers[0], centers[1], centers[2], w)
    }

    private func refreshVisibility() {
        // 前端桥 onKeyboard 传 1=隐藏、0=显示（与安卓 MainActivity$7$3 `v != 1` 显示一致）
        let shouldShow = (visibleFlag != 0) && (keyboardFlag != 1) && (!nativeKeyboardVisible) && (!pageSuppressNav)
        isHidden = !shouldShow
    }

    /// 容器根据 H5 DOM（登录页 `#setup`、加载层、键盘类）同步页面级显隐抑制
    func setPageSuppressNav(_ suppress: Bool) {
        if Thread.isMainThread {
            pageSuppressNav = suppress
        } else {
            DispatchQueue.main.async { [weak self] in self?.pageSuppressNav = suppress }
        }
    }

    /// 供容器同步 H5 `#tabbar` 与 `#navPlus` 的 CSS px 矩形（容器 pt 坐标）
    func updateGeometryFromWeb(barRect: CGRect, plusRect: CGRect?) {
        guard barRect.width > 20, barRect.height > 10 else { return }
        let changed = (frame != barRect) || (navPlusExtraFrame != plusRect)
        frame = barRect
        navPlusExtraFrame = plusRect
        if changed {
            setNeedsLayout()
            layoutIfNeeded()
        }
    }

    // MARK: - GlassNav 8 个桥方法（全部 post 主线程）

    func onDirty() {
        runOnMain { [weak self] in
            guard let self = self else { return }
            self.updateGlassEffectsAndColors()
            self.refreshVisibility()
            self.setNeedsLayout()
            self.layoutIfNeeded()
        }
    }

    func onKeyboard(_ heightOrFlag: Int) {
        runOnMain { [weak self] in
            guard let self = self else { return }
            // 前端传 1 表示键盘在/弹层撤条（隐藏），传 0 表示恢复
            self.keyboardFlag = (heightOrFlag == 0) ? 0 : 1
            self.refreshVisibility()
        }
    }

    func onPlusIcon(_ iconKey: String) {
        runOnMain { [weak self] in
            guard let self = self else { return }
            self.plusIconKey = iconKey.isEmpty ? "plus" : iconKey
            self.updateIconsIfNeeded(force: true)
            self.setNeedsLayout()
        }
    }

    func onScroll() {
        runOnMain { [weak self] in
            guard let self = self else { return }
            let now = CACurrentMediaTime()
            let elapsed = now - self.lastScrollPostTime
            if elapsed >= 0.13 {
                self.lastScrollPostTime = now
                self.performScrollUpdate()
            } else if !self.scrollFlushScheduled {
                self.scrollFlushScheduled = true
                let delay = max(0.01, 0.13 - elapsed)
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    guard let self = self else { return }
                    self.scrollFlushScheduled = false
                    self.lastScrollPostTime = CACurrentMediaTime()
                    self.performScrollUpdate()
                }
            }
        }
    }

    private func performScrollUpdate() {
        setNeedsLayout()
        superview?.setNeedsLayout()
    }

    func onTab(_ tabKey: String) {
        runOnMain { [weak self] in
            guard let self = self else { return }
            switch tabKey {
            case GlassNavOverlay.kTabHome, GlassNavOverlay.kLabelHome:
                self.currentTabIndex = 0
            case GlassNavOverlay.kTabCtrl, GlassNavOverlay.kLabelCtrl:
                self.currentTabIndex = 1
            case GlassNavOverlay.kTabMe, GlassNavOverlay.kLabelMe:
                self.currentTabIndex = 2
            default:
                break
            }
            self.setNeedsLayout()
            self.layoutIfNeeded()
        }
    }

    func onTheme(_ themeFlag: Int) {
        runOnMain { [weak self] in
            guard let self = self else { return }
            guard self.themeFlag != themeFlag else { return }
            self.themeFlag = themeFlag
            self.updateGlassEffectsAndColors()
        }
    }

    func onVisible(_ visible: Int) {
        runOnMain { [weak self] in
            guard let self = self else { return }
            self.visibleFlag = visible
            self.refreshVisibility()
        }
    }

    func tabGeom() -> String {
        return tabGeomCache
    }

    private func runOnMain(_ block: @escaping () -> Void) {
        if Thread.isMainThread { block() } else { DispatchQueue.main.async(execute: block) }
    }
}
