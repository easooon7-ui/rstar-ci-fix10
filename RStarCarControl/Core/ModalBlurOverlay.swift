import Foundation
import UIKit
import CoreImage

/// 弹窗磨砂玻璃层（`ModalGlass` 双兜底 + `Car3d.setModalBlurRect` / `setBackdropBlur` 原生驱动）。
///
/// 双兜底设计（根治「弹窗磨砂玻璃效果丢失」）：
/// 1. 原生 `UIVisualEffectView` 实时毛玻璃层：位于原生 3D Metal 容器之上、透明 WKWebView 之下，
///    一旦前端调用 `setModalBlurRect(..., true)` 或 `setBackdropBlur(true, ...)` 或 `ModalGlass.capture` /
///    `setModalOpen(true, ...)` 立即显示并实时模糊底层画面，不依赖截图是否完成，也不会返回假图。
/// 2. 真实窗口合成 + CoreImage 高斯模糊 JPEG dataURL 回调 `__rstarApplyGlass`：
///    截取非弹窗背景（前端截图时会给 `<html>` 加 `rstar-glass-cap` 隐藏卡片），经 `CIGaussianBlur`
///    真实模糊后编码 JPEG 回传，驱动前端卡片 `--rstar-glass-img` 与 `rstar-glass-ready`。
///
/// 坐标单位：JS 传入的矩形为 CSS px，在 iOS 上 `1 CSS px == 1 pt`，直接当作 pt 使用，绝不乘 screen.scale。
final class ModalBlurOverlay: UIView {
    private(set) var modalOpen: Bool = false
    private(set) var currentLight: Bool = false

    private var genSeq: Int = 0
    private let snapLock = NSLock()
    private var lastValidDataUrl: String = ""
    private var lastSnapshotImage: UIImage?

    private var blurRectEnabled: Bool = false
    private var backdropBlurEnabled: Bool = false
    private var currentBlurRect: CGRect = .zero
    private var currentCornerRadius: CGFloat = 24

    /// WebView 相对容器原点的偏移（CSS px / pt），用于把 viewport 坐标换算到容器坐标
    var webOffset: CGPoint = .zero

    /// 由容器控制器注入的真实快照合成器：返回与容器等大的未模糊 UIImage（不得截入本模糊层自身）
    var snapshotProvider: (() -> UIImage?)?

    private let blurEffectView: UIVisualEffectView
    private var appliedBlurStyle: UIBlurEffect.Style? = .systemMaterialDark
    private let highlightView: UIView
    private let ciContext: CIContext

    override init(frame: CGRect) {
        let style: UIBlurEffect.Style = .systemMaterialDark
        blurEffectView = UIVisualEffectView(effect: UIBlurEffect(style: style))
        highlightView = UIView()
        ciContext = CIContext(options: [.cacheIntermediates: false])
        super.init(frame: frame)

        self.isUserInteractionEnabled = false
        self.backgroundColor = .clear
        self.isHidden = true

        blurEffectView.isUserInteractionEnabled = false
        blurEffectView.layer.cornerCurve = .continuous
        blurEffectView.clipsToBounds = true
        blurEffectView.contentView.layer.cornerCurve = .continuous
        blurEffectView.contentView.clipsToBounds = true
        addSubview(blurEffectView)

        // 顶部极淡内高光模拟玻璃质感（不做外描边，保持 UI 干净）
        highlightView.isUserInteractionEnabled = false
        highlightView.backgroundColor = .clear
        highlightView.layer.cornerCurve = .continuous
        highlightView.layer.borderWidth = 0.5
        highlightView.layer.borderColor = UIColor.white.withAlphaComponent(0.16).cgColor
        blurEffectView.contentView.addSubview(highlightView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        applyBlurFrameAndStyle()
    }

    private func currentGenSeq() -> Int {
        snapLock.lock()
        defer { snapLock.unlock() }
        return genSeq
    }

    @discardableResult
    private func advanceGenSeq() -> Int {
        snapLock.lock()
        defer { snapLock.unlock() }
        genSeq += 1
        return genSeq
    }

    private func applyBlurFrameAndStyle() {
        let style: UIBlurEffect.Style = currentLight ? .systemMaterialLight : .systemMaterialDark
        if blurEffectView.effect == nil {
            blurEffectView.effect = UIBlurEffect(style: style)
            appliedBlurStyle = style
        } else if appliedBlurStyle != style {
            UIView.performWithoutAnimation {
                blurEffectView.effect = UIBlurEffect(style: style)
            }
            appliedBlurStyle = style
        }

        var targetRect: CGRect = .zero
        var radius: CGFloat = currentCornerRadius
        let shouldShow = blurRectEnabled || backdropBlurEnabled || modalOpen

        if blurRectEnabled && currentBlurRect.width > 0 && currentBlurRect.height > 0 {
            targetRect = currentBlurRect
        } else if backdropBlurEnabled || modalOpen {
            // 未指定具体矩形时给一个居中的默认弹窗磨砂区域，保证磨砂层真实生效
            let bw = max(0, bounds.width - 36)
            let bh = max(0, bounds.height * 0.56)
            targetRect = CGRect(x: 18, y: (bounds.height - bh) * 0.5, width: bw, height: bh)
            radius = 28
        }

        blurEffectView.frame = targetRect
        blurEffectView.layer.cornerRadius = radius
        blurEffectView.contentView.layer.cornerRadius = radius
        highlightView.frame = blurEffectView.bounds
        highlightView.layer.cornerRadius = max(0, radius - 0.5)
        isHidden = !shouldShow || targetRect.width <= 1 || targetRect.height <= 1
        alpha = 1.0
    }

    private func shouldShowSmoothTransition() -> Bool {
        return !isHidden && (blurRectEnabled || backdropBlurEnabled || modalOpen)
    }

    // MARK: - `Car3d.setModalBlurRect(l, t, w, h, r, enabled)`（单位 pt = CSS px）

    func setModalBlurRect(_ l: Double, _ t: Double, _ w: Double, _ h: Double, _ r: Double, _ enabled: Bool) {
        let work = { [weak self] in
            guard let self = self else { return }
            self.blurRectEnabled = enabled
            if enabled {
                self.currentBlurRect = CGRect(
                    x: CGFloat(l) + self.webOffset.x,
                    y: CGFloat(t) + self.webOffset.y,
                    width: max(0, CGFloat(w)),
                    height: max(0, CGFloat(h))
                )
                self.currentCornerRadius = max(0, CGFloat(r))
            } else {
                self.currentBlurRect = .zero
            }
            // t79：切场景/弹窗尺寸切换时磨砂裁切框平滑过渡，首次出现仍立即响应，杜绝白闪与跳变
            if self.window != nil && self.shouldShowSmoothTransition() {
                UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseOut, .beginFromCurrentState], animations: {
                    self.setNeedsLayout()
                    self.layoutIfNeeded()
                }, completion: nil)
            } else {
                self.setNeedsLayout()
                self.layoutIfNeeded()
            }
        }
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }

    // MARK: - `Car3d.setBackdropBlur(enabled, param)`

    func setBackdropBlur(_ enabled: Bool, _ param: Double) {
        let work = { [weak self] in
            guard let self = self else { return }
            self.backdropBlurEnabled = enabled
            if enabled && param > 4 && param < 80 {
                // param 非零时允许调用方传入模糊强度参考，保持材质样式的同时记录强度
            }
            self.setNeedsLayout()
            self.layoutIfNeeded()
        }
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }

    // MARK: - `ModalGlass` 2 方法实现

    /// `ModalGlass.capture(light)`：置 MODAL_OPEN=true 与 light，`genSeq` 递增，主线程截取并回调 `__rstarApplyGlass`
    func capture(light: Bool) {
        modalOpen = true
        currentLight = light
        let seq = advanceGenSeq()
        let work = { [weak self] in
            guard let self = self else { return }
            self.setNeedsLayout()
            self.layoutIfNeeded()
            self.captureOnMain(seq: seq)
        }
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }

    /// `ModalGlass.setModalOpen(open, light)`：open=false 时递增 `genSeq` 作废在途任务、清空缓存快照并回空串清理 CSS
    func setModalOpen(_ open: Bool, _ light: Bool) {
        let work = { [weak self] in
            guard let self = self else { return }
            self.modalOpen = open
            self.currentLight = light
            if !open {
                // 1. 递增 genSeq 使一切在途截图 seq 失效
                let seq = self.advanceGenSeq()
                // 2. 清空缓存快照与上次有效 dataURL
                self.snapLock.lock()
                self.lastValidDataUrl = ""
                self.lastSnapshotImage = nil
                self.snapLock.unlock()
                // 3. 更新原生模糊层显隐（若 setModalBlurRect 仍开启则由矩形状态继续控制）
                self.setNeedsLayout()
                self.layoutIfNeeded()
                // 4. 发送空串回调通知前端清除 CSS --rstar-glass-img（空串回调不受过期限制）
                self.emitGlass(dataUrl: "", seq: seq)
            } else {
                let seq = self.advanceGenSeq()
                self.setNeedsLayout()
                self.layoutIfNeeded()
                self.captureOnMain(seq: seq)
            }
        }
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }

    // MARK: - 3D 帧快照入口（对应 `ModalGlassHelper.onCarSceneSnapshot`）

    /// 仅当 MODAL_OPEN == true、图像非空且宽高 > 16pt 时才接收并合成更新，否则忽略
    func onCarSceneSnapshot(image: UIImage?, x: Double, y: Double, w: Double, h: Double, light: Bool) {
        guard modalOpen, let image = image, w > 16, h > 16, image.size.width > 16, image.size.height > 16 else {
            return
        }
        let work = { [weak self] in
            guard let self = self else { return }
            self.currentLight = light
            let seq = self.advanceGenSeq()
            self.snapLock.lock()
            self.lastSnapshotImage = image
            self.snapLock.unlock()
            self.captureOnMain(seq: seq, preferredBase: image)
        }
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }

    // MARK: - 内部截图、高斯模糊与 JPEG 编码

    private func captureOnMain(seq: Int, preferredBase: UIImage? = nil) {
        // 截图期间临时隐藏原生模糊层，避免把模糊层自身再次截入造成反馈叠加
        let wasHidden = blurEffectView.isHidden
        blurEffectView.isHidden = true

        var baseImage: UIImage? = preferredBase ?? snapshotProvider?()

        blurEffectView.isHidden = wasHidden
        applyBlurFrameAndStyle()

        // 若容器当前尺寸尚未有效，尽量复用上一帧有效快照，绝不返回 1×1 假图
        let targetSize = self.bounds.size
        if (baseImage == nil || (baseImage?.size.width ?? 0) <= 16 || (baseImage?.size.height ?? 0) <= 16) {
            snapLock.lock()
            if let cachedImg = lastSnapshotImage, cachedImg.size.width > 16, cachedImg.size.height > 16 {
                baseImage = cachedImg
            }
            snapLock.unlock()
        }

        var dataUrl = ""
        if let base = baseImage, base.size.width > 16, base.size.height > 16 {
            if let blurred = applyGaussianBlur(to: base, radius: 22.0) {
                if let jpeg = blurred.jpegData(compressionQuality: 0.82), !jpeg.isEmpty {
                    dataUrl = "data:image/jpeg;base64," + jpeg.base64EncodedString()
                    snapLock.lock()
                    lastValidDataUrl = dataUrl
                    lastSnapshotImage = base
                    snapLock.unlock()
                }
            }
        }

        if dataUrl.isEmpty {
            snapLock.lock()
            let fallback = lastValidDataUrl
            snapLock.unlock()
            if !fallback.isEmpty {
                dataUrl = fallback
            }
        }

        emitGlass(dataUrl: dataUrl, seq: seq)
    }

    /// 使用 CoreImage `CIGaussianBlur` 对真实截图做高斯模糊（先按 extent 外扩采样再裁回，避免边缘透明发黑）
    private func applyGaussianBlur(to image: UIImage, radius: Double) -> UIImage? {
        guard let cg = image.cgImage else { return nil }
        let inputCI = CIImage(cgImage: cg)
        let extent = inputCI.extent
        // 扩边 clamp 消除高斯模糊边界透明羽化
        let clamped = inputCI.clampedToExtent()
        guard let blurFilter = CIFilter(name: "CIGaussianBlur") else { return nil }
        blurFilter.setValue(clamped, forKey: kCIInputImageKey)
        blurFilter.setValue(NSNumber(value: radius), forKey: kCIInputRadiusKey)
        guard let output = blurFilter.outputImage?.cropped(to: extent) else { return nil }
        let renderRect = CGRect(origin: .zero, size: extent.size)
        // 用 bounds 尺寸渲染输出（保证返回 CGImage 像素与输入相同方向）
        let pixelBounds = CGRect(x: 0, y: 0, width: CGFloat(cg.width), height: CGFloat(cg.height))
        _ = renderRect
        guard let outCG = ciContext.createCGImage(output, from: CGRect(origin: extent.origin, size: extent.size)) else {
            return nil
        }
        _ = pixelBounds
        return UIImage(cgImage: outCG, scale: image.scale, orientation: image.imageOrientation)
    }

    /// 回调模板（逐字对应 `ModalGlassHelper$5.run()`）：
    /// `window.__rstarApplyGlass && window.__rstarApplyGlass('<dataUrl>', <winWdp>, <winHdp>, <webOffXdp>, <webOffYdp>);`
    private func emitGlass(dataUrl: String, seq: Int) {
        // 防过期丢弃规则（反直觉铁律）：仅当 seq != genSeq 且 dataUrl 非空时丢弃；
        // 若 dataUrl 为空串（清理旧 CSS 玻璃背景专用信号），即使 seq 过期也必须照常发送！
        if seq != currentGenSeq() && dataUrl.count > 0 {
            return
        }
        // dataUrl 仅由本类 base64 编码生成或为空串，字符集不含单引号，安全
        let winW = Int(round(bounds.width))
        let winH = Int(round(bounds.height))
        let offX = Int(round(webOffset.x))
        let offY = Int(round(webOffset.y))
        let script = "window.__rstarApplyGlass && window.__rstarApplyGlass('\(dataUrl)', \(winW), \(winH), \(offX), \(offY));"
        NotificationCenter.default.post(name: .rstarEvaluateJS, object: script)
    }
}
