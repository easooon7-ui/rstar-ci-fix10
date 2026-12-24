import Foundation
import UIKit
import QuartzCore

/// R星车控 iOS 3D 车控桥接宿主（t78）：
/// - 持有 `RStarCar3dCore`（Filament 1.74 Metal 渲染引擎）并嵌入 `metalStageView`（位于 `modalBlurOverlay` 下方）；
/// - 通过 `BridgeExtensions.shared.registerCar3d` 挂载 29 个 `window.Car3d` 方法（由 `WebBridgeRouter` 统一分发）；
/// - `CADisplayLink` 主线程驱动渲染，并注入 `threeDFrameProvider` 保证弹窗磨砂玻璃使用真实 3D 车模像素合成；
/// - 在 `metalStageView` 内叠加轻量空调风效流线视图（对应 Android `CarAcFlowView` 的空调出风可视化）。
final class Car3dBridge {
    static let shared = Car3dBridge()

    private var core: RStarCar3dCore?
    private weak var hostVC: WebContainerViewController?
    private var displayLink: CADisplayLink?
    private var acOverlay: CarAcFlowOverlayView?
    private var attached = false

    private init() {}

    /// 在 `WebContainerViewController.viewDidLoad` 中、`webView.load` 之前调用。
    func attach(to vc: WebContainerViewController) {
        let work = { [weak self, weak vc] in
            guard let self = self, let vc = vc else { return }
            self.hostVC = vc
            if self.core == nil {
                self.core = RStarCar3dCore()
            }
            guard let core = self.core else { return }

            if core.metalView.superview !== vc.metalStageView {
                vc.attach3DMetalView(core.metalView)
                core.metalView.isHidden = false
            }

            // 空调气流叠加层置于 metalView 之上、metalStageView 内（仍处于磨砂层下方，磨砂时随 3D 场景一起柔化）
            if self.acOverlay == nil {
                let flow = CarAcFlowOverlayView(frame: vc.metalStageView.bounds)
                flow.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                flow.isUserInteractionEnabled = false
                flow.backgroundColor = .clear
                flow.isOpaque = false
                flow.setAcState(on: core.acOn, temp: core.acTemp)
                flow.setMode(core.ctrlModeKey)
                flow.setHostVisible(lastVisible)
                vc.metalStageView.addSubview(flow)
                self.acOverlay = flow
            } else if self.acOverlay?.superview !== vc.metalStageView {
                self.acOverlay?.removeFromSuperview()
                vc.metalStageView.addSubview(self.acOverlay!)
            }
            // 确保气流层在 metalView 之上（位于 ModalBlurOverlay 磨砂层下方，随磨砂自然柔化）
            if let flow = self.acOverlay, flow.superview === vc.metalStageView {
                vc.metalStageView.bringSubviewToFront(flow)
            }

            vc.threeDFrameProvider = { [weak core] in
                core?.snapshotImage()
            }
            vc.onThreeDSnapshotRequested = { [weak core] in
                core?.requestSnapshotRefresh()
            }

            self.registerHandlers(core: core)

            // 首帧预热与 3D 快照
            core.setPaintHex("#2f5c70", matte: false)
            core.requestSnapshotRefresh()
            self.startDisplayLinkIfNeeded()
            self.attached = true
        }
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }

    private func registerHandlers(core: RStarCar3dCore) {
        BridgeExtensions.shared.registerCar3d(
            sync: { [weak self] method, _ -> String? in
                // prompt 同步桥在主线程执行；若不在主线程则同步跳主线程保证读值一致
                let coreRef = self?.core ?? core
                var result: String? = nil
                let read = {
                    switch method {
                    case "isReady":
                        result = coreRef.modelReady ? "true" : "false"
                    case "isAnimating":
                        result = coreRef.introRunning ? "true" : "false"
                    case "getOrbitAngles":
                        result = coreRef.getOrbitAngles()
                    default:
                        result = nil
                    }
                }
                if Thread.isMainThread { read() } else { DispatchQueue.main.sync(execute: read) }
                return result
            },
            async: { [weak self] method, args -> Bool in
                // setModalBlurRect / setBackdropBlur 已由 WebBridgeRouter 直接转给 ModalBlurOverlay，
                // 这里绝不重复调用模糊层 API，直接确认成功。
                if method == "setModalBlurRect" || method == "setBackdropBlur" {
                    return true
                }
                let capturedArgs = args.map { $0 }
                DispatchQueue.main.async { [weak self] in
                    self?.dispatchAsyncOnMain(method: method, args: capturedArgs)
                }
                return true
            }
        )
    }

    private func dispatchAsyncOnMain(method: String, args: [Any]) {
        guard let core = core else { return }
        let mutatingMethods: Set<String> = [
            "orbitDrag", "orbitStart", "pinchZoom", "playAct", "playIntro",
            "setBody", "setCtrlMode", "setPaint", "setPitch", "setScene", "setState",
            "setTrim", "setTyreGlow", "setView", "setViewInstant", "setYaw", "toggleAllBody", "setRect"
        ]
        if mutatingMethods.contains(method) { sceneRevision &+= 1 }
        switch method {
        case "orbitStart":
            core.orbitStart()
        case "orbitEnd":
            core.orbitEnd()
        case "orbitDrag":
            core.orbitDragDx(Self.doubleArg(args, 0), dy: Self.doubleArg(args, 1))
        case "pinchZoom":
            core.pinchZoomScale(Self.doubleArg(args, 0))
        case "ping":
            core.requestSnapshotRefresh()
        case "playAct":
            core.playActKey(Self.strArg(args, 0))
        case "playIntro":
            core.playIntroKey(Self.strArg(args, 0))
        case "setAc":
            core.setAcOn(Self.boolArg(args, 0), temp: Self.doubleArg(args, 1))
            acOverlay?.setAcState(on: core.acOn, temp: core.acTemp)
            acOverlay?.setMode(core.ctrlModeKey)
        case "setBody":
            core.setBodyKey(Self.strArg(args, 0), on: Self.boolArg(args, 1))
        case "setCtrlMode":
            core.setCtrlModeKey(Self.strArg(args, 0))
            acOverlay?.setMode(core.ctrlModeKey)
        case "setPaint":
            core.setPaintHex(Self.strArg(args, 0), matte: Self.boolArg(args, 1))
            core.requestSnapshotRefresh()
        case "setPaused":
            let p = Self.boolArg(args, 0)
            // t68: refuse idle-sleep pause while a native intro animation is still running
            if p && !lastVisible && core.introRunning { return }
            // t79: 夜·暗影（TeslaStage）在首页可见且未隐藏时持续行驶，拒绝进入空闲休眠
            if p && currentSceneKey == "nightShadow" && core.ctrlModeKey == "home" && lastVisible { return }
            core.setPausedFlag(p)
            displayLink?.isPaused = false // 保持 displayLink 运转以便恢复时平滑衔接，由 core 内部 pausedFlag 控帧
        case "setPitch":
            core.setPitchOffset(Self.doubleArg(args, 0))
        case "setRect":
            lastVisible = Self.boolArg(args, 4)
            acOverlay?.setHostVisible(lastVisible)
            // Router 已同步调整 metalStageView frame；这里补充触发一次离屏回读与 viewport 刷新
            core.requestSnapshotRefresh()
        case "setScene":
            let sk = Self.strArg(args, 0)
            core.setSceneKey(sk)
            currentSceneKey = sk
            acOverlay?.setMode(core.ctrlModeKey)
            // 切到夜·暗影首页时主动唤醒核心渲染
            if sk == "nightShadow" && core.ctrlModeKey == "home" {
                core.setPausedFlag(false)
            }
            core.requestSnapshotRefresh()
        case "setState":
            core.setStateJson(Self.strArg(args, 0))
            core.requestSnapshotRefresh()
        case "setThemeLight":
            core.setThemeLightFlag(Self.boolArg(args, 0))
        case "setTrim":
            core.setTrimKey(Self.strArg(args, 0))
            core.requestSnapshotRefresh()
        case "setTyreGlow":
            core.setTyreGlowA(Self.boolArg(args, 0), b: Self.boolArg(args, 1),
                              c: Self.boolArg(args, 2), d: Self.boolArg(args, 3), sim: Self.boolArg(args, 4))
        case "setView":
            core.setViewKey(Self.strArg(args, 0), instant: false)
            acOverlay?.setMode(core.ctrlModeKey)
        case "setViewInstant":
            core.setViewKey(Self.strArg(args, 0), instant: true)
            acOverlay?.setMode(core.ctrlModeKey)
        case "setYaw":
            core.setYaw(Self.doubleArg(args, 0), instant: Self.boolArg(args, 1))
        case "toggleAllBody":
            core.toggleAllBody()
        case "homeScrollInfo":
            core.homeScrollOk(Self.boolArg(args, 0), y: Self.doubleArg(args, 1), mx: Self.doubleArg(args, 2))
        default:
            break
        }
    }

    private func startDisplayLinkIfNeeded() {
        if displayLink != nil { return }
        let link = CADisplayLink(target: self, selector: #selector(onDisplayLinkTick(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private var lastModalGlassPushTime: CFTimeInterval = 0
    private var lastVisible: Bool = true
    private var currentSceneKey: String = "studio"
    private var sceneRevision: UInt64 = 1
    private var lastPushedRevision: UInt64 = 0

    @objc private func onDisplayLinkTick(_ link: CADisplayLink) {
        guard let core = core else { return }
        // 夜·暗影首页可见时不允许处于 paused 状态（双层保护：core 内部亦拒绝 pause）
        if currentSceneKey == "nightShadow" && core.ctrlModeKey == "home" && lastVisible && core.paused {
            core.setPausedFlag(false)
        }
        core.renderFrame()
        acOverlay?.sync(on: core.acOn, temp: core.acTemp, mode: core.ctrlModeKey, hostVisible: lastVisible)
        // nightShadow 动态场景在磨砂弹窗打开期间也推进磨砂底图刷新
        if currentSceneKey == "nightShadow" { sceneRevision &+= 1 }

        // 弹窗磨砂开启且 3D 场景有变化（转车/换漆/灯效/车门）时，才用最新 3D 帧刷新磨砂底图；
        // 场景静止时绝不重复替换 base64 大图，避免 JPEG 解码抖动。
        if let vc = hostVC, vc.modalBlurOverlay.modalOpen {
            let now = CACurrentMediaTime()
            if sceneRevision != lastPushedRevision && now - lastModalGlassPushTime > 0.18 {
                lastModalGlassPushTime = now
                lastPushedRevision = sceneRevision
                vc.pushLiveModalGlassFrameIfNeeded()
            }
        }
    }

    private static func strArg(_ args: [Any], _ idx: Int) -> String {
        guard idx < args.count else { return "" }
        if let s = args[idx] as? String { return s }
        if let n = args[idx] as? NSNumber { return n.stringValue }
        return ""
    }

    private static func doubleArg(_ args: [Any], _ idx: Int) -> Double {
        guard idx < args.count else { return 0 }
        let v = args[idx]
        if let n = v as? NSNumber { return n.doubleValue }
        if let s = v as? String { return Double(s) ?? 0 }
        return 0
    }

    private static func boolArg(_ args: [Any], _ idx: Int) -> Bool {
        guard idx < args.count else { return false }
        let v = args[idx]
        if let n = v as? NSNumber { return n.boolValue }
        if let s = v as? String { return s == "true" || s == "1" }
        return false
    }
}
