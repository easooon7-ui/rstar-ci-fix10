import Foundation
import CoreGraphics
import ImageIO
#if canImport(UIKit)
import UIKit
#endif

/// 1:1 移植安卓 WidgetCarRenderer.java 的车漆与磨砂着色算法。
/// - 输入：`widget_car_base.png`（1280×581 透明底车模）+ `widget_car_mask.png`（灰度车漆遮罩）
/// - 输出：640px（4×2）/ 480px（2×2）无损 PNG 原子缓存至 App Group 共享容器目录
/// - 内存红线严控（WidgetKit 30MB）：直接在 RGBA8888 UInt8 缓冲区原地逐像素计算，不创建额外 Int 像素数组；
///   处理完成立即释放 base/mask 临时缓冲；Extension 优先读磁盘缓存 PNG，主 App 收到状态时已预热生成。
public final class WidgetCarColorizer {
    public static let shared = WidgetCarColorizer()

    public static let cacheVersion = 5
    public static let maxBitmapW = 640
    public static let defaultPaintHex = "2f5c70"
    private static let minValidPNGBytes = 4096

    private let lock = NSLock()
    #if canImport(UIKit)
    private let imageMemoryCache = NSCache<NSString, UIImage>()
    #endif

    private init() {
        #if canImport(UIKit)
        imageMemoryCache.countLimit = 8
        #endif
    }

    // MARK: - 公开接口

    public static func normalizeHex(_ raw: String?) -> String {
        guard let raw = raw else { return defaultPaintHex }
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s.hasPrefix("#") { s = String(s.dropFirst()) }
        guard s.count == 6 else { return defaultPaintHex }
        let hexSet = CharacterSet(charactersIn: "0123456789abcdef")
        return s.rangeOfCharacter(from: hexSet.inverted) == nil ? s : defaultPaintHex
    }

    public func cacheDirectory(createIfNeeded: Bool = true) -> URL? {
        let fm = FileManager.default
        var base = WidgetSharedStore.shared.containerURL()
        if base == nil {
            base = fm.urls(for: .cachesDirectory, in: .userDomainMask).first
        }
        guard let root = base else { return nil }
        let dir = root.appendingPathComponent("WidgetCarCache", isDirectory: true)
        if createIfNeeded && !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: nil)
        }
        return dir
    }

    public func cacheFileURL(paintHex: String?, matte: Bool, targetW: Int, createDir: Bool = true) -> URL? {
        let clean = Self.normalizeHex(paintHex)
        let reqW = max(240, min(Self.maxBitmapW, targetW))
        let key = "wcar_v\(Self.cacheVersion)_\(clean)\(matte ? "_m_" : "_g_")\(reqW).png"
        guard let dir = cacheDirectory(createIfNeeded: createDir) else { return nil }
        return dir.appendingPathComponent(key, isDirectory: false)
    }

    /// 预热缓存（主 App 侧写状态时调用，后台队列执行）
    public func warmCache(paintHex: String, matte: Bool, targetWidths: [Int] = [640, 480]) {
        for w in targetWidths {
            _ = renderPNGData(paintHex: paintHex, matte: matte, targetW: w)
        }
    }

    /// 返回染色后的 PNG 数据（优先命中磁盘原子缓存；未命中时像素级着色并原子落盘）
    public func renderPNGData(paintHex: String?, matte: Bool, targetW: Int, bundle: Bundle = Bundle.main) -> Data? {
        lock.lock()
        defer { lock.unlock() }

        let clean = Self.normalizeHex(paintHex)
        let reqW = max(240, min(Self.maxBitmapW, targetW))
        if let fileURL = cacheFileURL(paintHex: clean, matte: matte, targetW: reqW),
           let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
           let size = attrs[.size] as? NSNumber, size.intValue > Self.minValidPNGBytes,
           let data = try? Data(contentsOf: fileURL, options: .mappedIfSafe) {
            return data
        }

        guard let png = renderInternal(cleanHex: clean, matte: matte, reqW: reqW, bundle: bundle) else {
            return nil
        }

        // 原子写入（先写 .tmp 再替换目标，避免 Widget 进程读到半截 PNG）
        if let target = cacheFileURL(paintHex: clean, matte: matte, targetW: reqW) {
            let fm = FileManager.default
            let tmp = target.appendingPathExtension("tmp")
            try? fm.removeItem(at: tmp)
            do {
                try png.write(to: tmp, options: .atomic)
                let tmpSize = (try? fm.attributesOfItem(atPath: tmp.path)[.size] as? NSNumber)?.intValue ?? 0
                if tmpSize > Self.minValidPNGBytes {
                    if fm.fileExists(atPath: target.path) {
                        try fm.removeItem(at: target)
                    }
                    try fm.moveItem(at: tmp, to: target)
                } else {
                    try? fm.removeItem(at: tmp)
                }
            } catch {
                try? fm.removeItem(at: tmp)
            }
            pruneOldCache(keepName: target.lastPathComponent)
        }
        return png
    }

    #if canImport(UIKit)
    /// 供 SwiftUI 使用的车模 UIImage（NSCache 内存缓存按 paint+matte+width 键控；切深浅主题键不变，复用同一 UIImage 不闪不丢）
    public func carUIImage(paintHex: String?, matte: Bool, targetW: Int, bundle: Bundle = Bundle.main) -> UIImage? {
        let clean = Self.normalizeHex(paintHex)
        let reqW = max(240, min(Self.maxBitmapW, targetW))
        let memKey = "wcar_mem_v\(Self.cacheVersion)_\(clean)_\(matte ? 1 : 0)_\(reqW)" as NSString
        if let hit = imageMemoryCache.object(forKey: memKey) {
            return hit
        }
        // 优先按已落盘的缓存 PNG 路径解码（文件后备，按需映射不撑内存）
        if let url = cacheFileURL(paintHex: clean, matte: matte, targetW: reqW, createDir: false),
           let ui = UIImage(contentsOfFile: url.path) {
            imageMemoryCache.setObject(ui, forKey: memKey)
            return ui
        }
        if let data = renderPNGData(paintHex: clean, matte: matte, targetW: reqW, bundle: bundle),
           let ui = UIImage(data: data) {
            imageMemoryCache.setObject(ui, forKey: memKey)
            return ui
        }
        // 兜底：widget_car_final 静态车模（与 Java FALLBACK_CAR 一致）
        return WidgetCarColorizer.loadResourceUIImage(named: "widget_car_final", bundle: bundle)
    }
    #endif

    // MARK: - 1:1 像素级着色核心（对齐 WidgetCarRenderer.java renderInternal 第 64~190 行）

    private func renderInternal(cleanHex: String, matte: Bool, reqW: Int, bundle: Bundle) -> Data? {
        guard let baseCG = loadCGImage(named: "widget_car_base", bundle: bundle),
              let maskCG = loadCGImage(named: "widget_car_mask", bundle: bundle) else {
            // 对应 Java 第 73~75 行：base/mask 任一缺失时回退静态车模 widget_car_final
            if let fb = loadCGImage(named: "widget_car_final", bundle: bundle) {
                return pngData(from: fb)
            }
            return nil
        }

        let srcW = baseCG.width
        let srcH = baseCG.height
        let outW = max(240, min(min(srcW, Self.maxBitmapW), reqW))
        let outH = max(100, Int((Float(srcH) * Float(outW) / Float(srcW)).rounded()))

        // 原地计算：两个 RGBA8888 字节数组（640×291 时每个仅约 0.74MB，峰值总内存 < 5MB，远低于 30MB 红线）
        guard var baseBuf = renderIntoRGBA8(cg: baseCG, width: outW, height: outH),
              let maskBuf = renderIntoRGBA8(cg: maskCG, width: outW, height: outH) else {
            return nil
        }

        // 解析目标漆色 #RRGGBB
        var hexInt: UInt32 = 0x2f5c70
        _ = Scanner(string: cleanHex).scanHexInt32(&hexInt)
        let tr = Float((hexInt >> 16) & 0xff) / 255.0
        let tg = Float((hexInt >> 8) & 0xff) / 255.0
        let tb = Float(hexInt & 0xff) / 255.0
        let tlum = 0.299 * tr + 0.587 * tg + 0.114 * tb

        let n = outW * outH
        baseBuf.withUnsafeMutableBufferPointer { bp in
            maskBuf.withUnsafeBufferPointer { mp in
                guard let bpRaw = bp.baseAddress, let mpRaw = mp.baseAddress else { return }
                for i in 0..<n {
                    let bOff = i * 4
                    let mv = mpRaw[bOff + 2] // Java: mp[i] & 0xff（取低 8 位 B 通道，灰度遮罩 R=G=B）
                    if mv <= 1 { continue }
                    let m = Float(mv) / 255.0
                    // 内存格式为 premultipliedLast RGBA8888：bOff+3 是 alpha
                    let aByte = bpRaw[bOff + 3]
                    let a = Int(aByte)
                    if a == 0 { continue }

                    // 从预乘值还原非预乘原色（a=255 时与原值完全相等）
                    let rOrig: Float, gOrig: Float, bOrig: Float
                    if a == 255 {
                        rOrig = Float(bpRaw[bOff])
                        gOrig = Float(bpRaw[bOff + 1])
                        bOrig = Float(bpRaw[bOff + 2])
                    } else {
                        let invA = 255.0 / Float(a)
                        rOrig = min(255.0, Float(bpRaw[bOff]) * invA)
                        gOrig = min(255.0, Float(bpRaw[bOff + 1]) * invA)
                        bOrig = min(255.0, Float(bpRaw[bOff + 2]) * invA)
                    }

                    let L = (rOrig + gOrig + bOrig) / (3.0 * 255.0)
                    let Ln = clamp01((L - 0.14) / 0.78)

                    let Leff: Float
                    let spec: Float
                    if matte {
                        Leff = 0.18 + 0.66 * Ln
                        spec = 0.05 * powf(clamp01((Ln - 0.68) / 0.32), 2.4)
                    } else {
                        Leff = Ln
                        let spK: Float = tlum < 0.30 ? 0.42 : (tlum < 0.70 ? 0.28 : 0.22)
                        spec = spK * powf(clamp01((Ln - 0.64) / 0.36), 2.2)
                    }

                    let shade: Float
                    let sp: Float
                    if tlum > 0.72 {
                        shade = 0.42 + 0.62 * powf(Leff, 0.80)
                        sp = spec * 0.75
                    } else if tlum < 0.22 {
                        shade = 0.16 + 1.18 * powf(Leff, 1.38)
                        sp = spec * 1.15
                    } else {
                        shade = 0.20 + 1.32 * powf(Leff, 1.12)
                        sp = spec * 0.88
                    }

                    let cr = clamp01(tr * shade + sp) * 255.0
                    let cg = clamp01(tg * shade + sp) * 255.0
                    let cb = clamp01(tb * shade + sp) * 255.0

                    let nr = javaRound(rOrig * (1.0 - m) + cr * m)
                    let ng = javaRound(gOrig * (1.0 - m) + cg * m)
                    let nb = javaRound(bOrig * (1.0 - m) + cb * m)

                    // 写回预乘 RGBA（与 Android ARGB_8888 非预乘合成后存预乘 Bitmap 完全一致）
                    if a == 255 {
                        bpRaw[bOff] = UInt8(nr)
                        bpRaw[bOff + 1] = UInt8(ng)
                        bpRaw[bOff + 2] = UInt8(nb)
                        bpRaw[bOff + 3] = 255
                    } else {
                        let fa = Float(a) / 255.0
                        bpRaw[bOff] = UInt8(min(255, Int((Float(nr) * fa).rounded())))
                        bpRaw[bOff + 1] = UInt8(min(255, Int((Float(ng) * fa).rounded())))
                        bpRaw[bOff + 2] = UInt8(min(255, Int((Float(nb) * fa).rounded())))
                        bpRaw[bOff + 3] = UInt8(a)
                    }
                }
            }
        }

        // 由处理后的像素缓冲生成 CGImage（同样走非颠倒转换，确保上下方向与 Java 一致）
        guard let outCG = makeCGImageFromRGBA8(pixels: baseBuf, width: outW, height: outH) else {
            return nil
        }
        return pngData(from: outCG)
    }

    // MARK: - CoreGraphics 位图工具（严格保证像素第 0 行 = 图像顶部）

    private func renderIntoRGBA8(cg: CGImage, width: Int, height: Int) -> [UInt8]? {
        var buf = [UInt8](repeating: 0, count: width * height * 4)
        let cs = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue)
        let ok: Bool = buf.withUnsafeMutableBytes { rawPtr -> Bool in
            guard let baseAddr = rawPtr.baseAddress,
                  let ctx = CGContext(data: baseAddr, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: cs, bitmapInfo: bitmapInfo.rawValue) else {
                return false
            }
            // Quartz 默认 y 向上，翻转坐标系使图片顶部映射到内存第 0 行
            ctx.translateBy(x: 0, y: CGFloat(height))
            ctx.scaleBy(x: 1.0, y: -1.0)
            ctx.interpolationQuality = .high
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return ok ? buf : nil
    }

    private func makeCGImageFromRGBA8(pixels: [UInt8], width: Int, height: Int) -> CGImage? {
        // 上面 renderIntoRGBA8 的内存第 0 行已是图像顶部。
        // CGImageCreate 的 provider 数据第 0 行天然被解释为图像顶部，因此这里直接构造 CGImage 即可（不做二次翻转，保持正立）。
        let data = Data(pixels)
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        let cs = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue)
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: cs,
            bitmapInfo: bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }

    private func pngData(from cg: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, cg, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    // MARK: - 资源定位与缓存清理

    private static func findResourceURL(named name: String, bundle: Bundle) -> URL? {
        let subdirs: [String?] = [nil, "widget", "WidgetRes", "WidgetRes/widget", "AppRes", "AppRes/widget", "Resources", "Resources/widget"]
        for sub in subdirs {
            if let u = bundle.url(forResource: name, withExtension: "png", subdirectory: sub) {
                return u
            }
        }
        // 兜底扫描 Bundle 内全部 PNG 资源路径（应对 folder reference 多层嵌套）
        let paths = bundle.paths(forResourcesOfType: "png", inDirectory: nil)
        let target = name + ".png"
        for p in paths where (p as NSString).lastPathComponent == target {
            return URL(fileURLWithPath: p)
        }
        // 兜底 Bundle(for:) 与 shared 容器中的资源（主 App Bundle 内 widget/ 目录）
        let fm = FileManager.default
        if let base = bundle.resourceURL {
            let candidates = [
                base.appendingPathComponent("widget/\(name).png"),
                base.appendingPathComponent("WidgetRes/widget/\(name).png"),
                base.appendingPathComponent("WidgetRes/\(name).png"),
                base.appendingPathComponent("AppRes/widget/\(name).png"),
                base.appendingPathComponent("AppRes/\(name).png"),
                base.appendingPathComponent("Resources/widget/\(name).png"),
                base.appendingPathComponent("Resources/\(name).png"),
                base.appendingPathComponent("\(name).png")
            ]
            for u in candidates where fm.fileExists(atPath: u.path) {
                return u
            }
        }
        return nil
    }

    private func loadCGImage(named name: String, bundle: Bundle) -> CGImage? {
        guard let url = Self.findResourceURL(named: name, bundle: bundle) else { return nil }
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    #if canImport(UIKit)
    public static func loadResourceUIImage(named name: String, bundle: Bundle = Bundle.main) -> UIImage? {
        if let url = findResourceURL(named: name, bundle: bundle), let ui = UIImage(contentsOfFile: url.path) {
            return ui
        }
        return nil
    }
    #endif

    /// 与 Java pruneOldCache 对齐：清理非当前版本及 .tmp 缓存，当前版本最多保留 6 份
    private func pruneOldCache(keepName: String) {
        guard let dir = cacheDirectory(createIfNeeded: false) else { return }
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey], options: []) else { return }
        let curPrefix = "wcar_v\(Self.cacheVersion)_"
        var currentFiles: [(url: URL, date: Date)] = []
        for u in files {
            let n = u.lastPathComponent
            guard n.hasPrefix("wcar_") else { continue }
            if n == keepName { continue }
            if !n.hasPrefix(curPrefix) || n.hasSuffix(".tmp") {
                try? fm.removeItem(at: u)
            } else {
                let d = (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date.distantPast
                currentFiles.append((u, d))
            }
        }
        if currentFiles.count > 6 {
            currentFiles.sort { $0.date < $1.date }
            for item in currentFiles.prefix(currentFiles.count - 6) {
                try? fm.removeItem(at: item.url)
            }
        }
    }

    private func clamp01(_ v: Float) -> Float {
        return v < 0 ? 0 : (v > 1 ? 1 : v)
    }

    /// Java Math.round(float)：正数等价于 floor(x + 0.5)，避免 Swift rounded 银行家舍入分歧
    private func javaRound(_ v: Float) -> Int {
        let r = Int(floorf(v + 0.5))
        return r < 0 ? 0 : (r > 255 ? 255 : r)
    }
}
