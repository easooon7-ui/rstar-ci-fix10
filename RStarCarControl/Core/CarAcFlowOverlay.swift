import Foundation
import UIKit
import QuartzCore

/// t79 座舱页冷/暖气流粒子动态层（对齐 Android `CarAcFlowView` + `setAc` 联动逻辑）。
///
/// 核心约束：
/// - 16~30°C 连续冷蓝 → 柔白 → 暖橙渐变；
/// - 仅在 `cabin`（座舱）模式、空调开启（`acOn`）且容器可见（`hostVisible`）时挂载运行；
/// - 自带独立 `CADisplayLink` 推进粒子相位，非活跃时立即销毁 link 并隐藏，零后台功耗；
/// - 叠加在原生 Metal 车模层上方、原生弹窗磨砂层（`ModalBlurOverlay`）下方，磨砂弹窗时随 3D 场景一起被自然柔化。
final class CarAcFlowOverlayView: UIView {

    private struct ParticleSeed {
        let originIndex: Int
        let lane: CGFloat          // 横向相对偏移 [-1, 1]
        let speed: CGFloat         // 基础相位推进速度
        let phaseOffset: CGFloat   // 初始相位 [0, 1)
        let swirl: CGFloat         // 横向摆动幅度系数
        let heightScale: CGFloat   // 轨迹长度系数
    }

    private var acOn: Bool = false
    private var tempC: Float = 24.0
    private var mode: String = "home"
    private var hostVisible: Bool = true

    private var displayLink: CADisplayLink?
    private var lastLinkTimestamp: CFTimeInterval = 0
    private var phase: CGFloat = 0
    private(set) var isFlowRunning: Bool = false

    private let seeds: [ParticleSeed]

    override init(frame: CGRect) {
        var s: [ParticleSeed] = []
        // 固定种子伪随机（确定性布局，每次进入座舱视觉一致）
        var state: UInt64 = 20261223
        func nextRand() -> CGFloat {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return CGFloat(state % 10000) / 10000.0
        }
        // 3 组出风口 × 16 条丝带粒子 + 12 个柔光粒子
        for origin in 0..<3 {
            for i in 0..<16 {
                let lane = (CGFloat(i) / 15.0 - 0.5) * 2.0
                s.append(ParticleSeed(originIndex: origin, lane: lane,
                                      speed: 0.42 + nextRand() * 0.22,
                                      phaseOffset: CGFloat((i * 7 + origin * 3) % 16) / 16.0 + nextRand() * 0.04,
                                      swirl: 0.6 + nextRand() * 0.6,
                                      heightScale: 0.82 + nextRand() * 0.34))
            }
        }
        for origin in 0..<3 {
            for i in 0..<12 {
                let lane = (CGFloat(i) / 11.0 - 0.5) * 1.8
                s.append(ParticleSeed(originIndex: origin, lane: lane,
                                      speed: 0.36 + nextRand() * 0.28,
                                      phaseOffset: nextRand(),
                                      swirl: 0.9 + nextRand() * 0.5,
                                      heightScale: 0.75 + nextRand() * 0.45))
            }
        }
        self.seeds = s
        super.init(frame: frame)

        self.backgroundColor = .clear
        self.isOpaque = false
        self.isUserInteractionEnabled = false
        self.isHidden = true
        self.contentMode = .redraw
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        displayLink?.invalidate()
        displayLink = nil
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            stopLink()
        } else {
            updateRunningState()
        }
    }

    // MARK: - 对外状态接口

    func setAcState(on: Bool, temp: Float) {
        let clamped = min(30.0, max(16.0, temp))
        let changed = (self.acOn != on) || abs(self.tempC - clamped) > 0.01
        self.acOn = on
        self.tempC = clamped
        if changed { setNeedsDisplay() }
        updateRunningState()
    }

    func setMode(_ mode: String) {
        let m: String
        if mode == "cabin" || mode == "ctrlCabin" {
            m = "cabin"
        } else if mode == "body" || mode == "ctrlBody" {
            m = "body"
        } else {
            m = "home"
        }
        if self.mode != m {
            self.mode = m
            updateRunningState()
        }
    }

    func setHostVisible(_ visible: Bool) {
        if self.hostVisible != visible {
            self.hostVisible = visible
            updateRunningState()
        }
    }

    func sync(on: Bool, temp: Float, mode: String, hostVisible: Bool) {
        setAcState(on: on, temp: temp)
        setMode(mode)
        setHostVisible(hostVisible)
    }

    // MARK: - 动画心跳管理（仅 cabin 模式且可见时运行）

    private func shouldRun() -> Bool {
        return acOn && (mode == "cabin" || mode == "ctrlCabin") && hostVisible && window != nil
    }

    private func updateRunningState() {
        let active = shouldRun()
        isHidden = !active
        isFlowRunning = active
        if active {
            if displayLink == nil {
                let link = CADisplayLink(target: self, selector: #selector(onFlowTick(_:)))
                if #available(iOS 15.0, *) {
                    link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
                }
                link.add(to: .main, forMode: .common)
                displayLink = link
                lastLinkTimestamp = 0
            }
        } else {
            stopLink()
            setNeedsDisplay()
        }
    }

    private func stopLink() {
        displayLink?.invalidate()
        displayLink = nil
        isFlowRunning = false
    }

    @objc private func onFlowTick(_ link: CADisplayLink) {
        guard shouldRun() else {
            updateRunningState()
            return
        }
        let dt: CGFloat
        if lastLinkTimestamp > 0 {
            dt = CGFloat(min(0.05, max(0.001, link.timestamp - lastLinkTimestamp)))
        } else {
            dt = 1.0 / 60.0
        }
        lastLinkTimestamp = link.timestamp
        // 冷暖风速差异：冷风下沉吹拂略快，暖风柔和蒸腾略缓
        let tempNorm = CGFloat((tempC - 16.0) / 14.0)
        phase += dt * (1.08 - 0.22 * tempNorm)
        setNeedsDisplay()
    }

    // MARK: - 16~30°C 连续蓝/橙渐变与粒子流线绘制

    private func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { return a + (b - a) * t }

    private func flowRGB() -> (CGFloat, CGFloat, CGFloat) {
        let t = CGFloat(min(1.0, max(0.0, (tempC - 16.0) / 14.0)))
        let cold: (CGFloat, CGFloat, CGFloat) = (0.30, 0.80, 1.00) // 16°C 冷蓝
        let mid:  (CGFloat, CGFloat, CGFloat) = (0.92, 0.96, 1.00) // 23°C 中性柔白
        let warm: (CGFloat, CGFloat, CGFloat) = (1.00, 0.58, 0.24) // 30°C 暖橙
        if t <= 0.5 {
            let f = t * 2.0
            return (lerp(cold.0, mid.0, f), lerp(cold.1, mid.1, f), lerp(cold.2, mid.2, f))
        } else {
            let f = (t - 0.5) * 2.0
            return (lerp(mid.0, warm.0, f), lerp(mid.1, warm.1, f), lerp(mid.2, warm.2, f))
        }
    }

    private func pointOnFlow(origin: CGPoint, s: ParticleSeed, progress: CGFloat, tempNorm: CGFloat, size: CGSize) -> CGPoint {
        let w = size.width, h = size.height
        // 冷风偏水平吹向乘员（-dy 较小），暖风偏上扬吹玻璃（-dy 更大）
        let baseLen = h * (0.27 + 0.11 * tempNorm) * s.heightScale
        let spreadX = w * (0.035 + 0.055 * progress) // 越远越扩散
        let x0 = origin.x + s.lane * w * 0.022
        let y0 = origin.y

        // 二次贝塞尔控制点（模拟出风口方向与涡旋）
        let wave = sin(phase * 2.4 + Double(s.phaseOffset * 6.28) + Double(s.lane * 2.0)) * Double(w * 0.012) * Double(s.swirl)
        let lateral = s.lane * spreadX * 1.9 + CGFloat(wave)
        let cx = x0 + lateral * 0.55
        let cy = y0 - baseLen * 0.48
        let ex = x0 + lateral * 1.45
        let ey = y0 - baseLen

        let u = progress
        let inv = 1.0 - u
        let px = inv * inv * x0 + 2 * inv * u * cx + u * u * ex
        let py = inv * inv * y0 + 2 * inv * u * cy + u * u * ey
        return CGPoint(x: px, y: py)
    }

    override func draw(_ rect: CGRect) {
        guard shouldRun(), let ctx = UIGraphicsGetCurrentContext() else { return }
        let size = rect.size
        guard size.width > 20, size.height > 20 else { return }

        let (r, g, b) = flowRGB()
        let tint = UIColor(red: r, green: g, blue: b, alpha: 1.0)
        let tempNorm = CGFloat(min(1.0, max(0.0, (tempC - 16.0) / 14.0)))

        let origins: [CGPoint] = [
            CGPoint(x: size.width * 0.36, y: size.height * 0.56), // 左出风口
            CGPoint(x: size.width * 0.64, y: size.height * 0.56), // 右出风口
            CGPoint(x: size.width * 0.50, y: size.height * 0.52)  // 中央出风口
        ]

        ctx.saveGState()
        ctx.setLineCap(.round)

        // 1) 柔和连续气流丝带（分段渐变透明度模拟拖尾）
        let subSegments = 14
        for (idx, s) in seeds.enumerated() {
            guard s.originIndex < origins.count else { continue }
            let origin = origins[s.originIndex]
            let progHead = (phase * s.speed + s.phaseOffset).truncatingRemainder(dividingBy: 1.0)
            // 丝带窗口宽度（不跨 wrap 边界，避免跳变）
            let window: CGFloat = 0.30
            let tailProg = max(0.0, progHead - window)
            if progHead <= tailProg { continue }
            let lifeAlpha = sin(progHead * .pi) * sin(min(1.0, progHead / 0.12) * .pi * 0.5)
            guard lifeAlpha > 0.02 else { continue }

            let isDot = idx >= 48
            if isDot {
                // 2) 柔光粒子光点（外层光晕 + 内核亮点）
                let p = pointOnFlow(origin: origin, s: s, progress: progHead, tempNorm: tempNorm, size: size)
                let rad = max(2.2, size.width * 0.006) * (0.7 + 0.5 * progHead)
                ctx.setFillColor(tint.withAlphaComponent(min(0.22, lifeAlpha * 0.20)).cgColor)
                ctx.fillEllipse(in: CGRect(x: p.x - rad * 2.4, y: p.y - rad * 2.4, width: rad * 4.8, height: rad * 4.8))
                ctx.setFillColor(tint.withAlphaComponent(min(0.55, lifeAlpha * 0.42)).cgColor)
                ctx.fillEllipse(in: CGRect(x: p.x - rad, y: p.y - rad, width: rad * 2, height: rad * 2))
            } else {
                for seg in 0..<subSegments {
                    let u0 = lerp(tailProg, progHead, CGFloat(seg) / CGFloat(subSegments))
                    let u1 = lerp(tailProg, progHead, CGFloat(seg + 1) / CGFloat(subSegments))
                    let p0 = pointOnFlow(origin: origin, s: s, progress: u0, tempNorm: tempNorm, size: size)
                    let p1 = pointOnFlow(origin: origin, s: s, progress: u1, tempNorm: tempNorm, size: size)
                    let segRatio = CGFloat(seg + 1) / CGFloat(subSegments)
                    let alpha = lifeAlpha * segRatio * segRatio * 0.24
                    ctx.setStrokeColor(tint.withAlphaComponent(alpha).cgColor)
                    ctx.setLineWidth(max(1.4, size.width * 0.0042) * (0.7 + 0.5 * segRatio))
                    ctx.move(to: p0)
                    ctx.addLine(to: p1)
                    ctx.strokePath()
                }
            }
        }
        ctx.restoreGState()
    }
}
