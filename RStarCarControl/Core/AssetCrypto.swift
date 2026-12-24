import Foundation
import CryptoKit

/// 前端资产与 3D 模型资产 AES-256-GCM 内存解密器（纯 CryptoKit 实现，iOS 13+）。
///
/// 密文二进制布局（与 Android `AssetCrypt` / 构建脚本 `sg_crypto.mjs` / `c3d_crypto.mjs` 一致）：
///   `[0..<12)`   12 字节 IV / Nonce
///   `[12 ..< n-16)` 密文 CT（无 AAD）
///   `[n-16..<n)`  16 字节 GCM 认证 Tag
enum AssetCrypto {
    enum AssetKind {
        /// 前端网页资产（index.html / app.js / home-dock2.js 对应的 .enc），使用 FG 密钥
        case frontend
        /// 3D 模型与贴图资产（enc3d/*.enc），使用 D3 密钥
        case model3d
    }

    enum CryptoError: Error {
        case ciphertextTooShort(Int)
        case invalidNonce
        case invalidSealBox
        case keyDerivationFailed
    }

    /// FG 32 字节密钥经分段 XOR 掩码后的密文字节（运行时 XOR 还原，不存完整明文 hex）
    private static let fgEncA: [UInt8] = [
        0xd7, 0xc0, 0xd2, 0xb3, 0x15, 0x92, 0xb2, 0xc7,
        0xca, 0xee, 0x55, 0x3f, 0xd5, 0x21, 0x38, 0x54,
    ]
    private static let fgEncB: [UInt8] = [
        0x6f, 0xc6, 0x52, 0xa1, 0x4a, 0x14, 0x40, 0xba,
        0x42, 0xc5, 0x2a, 0xcb, 0x67, 0xcc, 0x9b, 0xf6,
    ]
    private static let fgMaskA: [UInt8] = [
        0x5a, 0xa5, 0x3c, 0xc3, 0x69, 0x96, 0x1b, 0xe4,
        0x2d, 0xd2, 0x71, 0x8e, 0x46, 0xb9, 0x04, 0xfb,
    ]
    private static let fgMaskB: [UInt8] = [
        0x3c, 0xc3, 0x5a, 0xa5, 0x96, 0x69, 0xe4, 0x1b,
        0xd2, 0x2d, 0x8e, 0x71, 0xb9, 0x46, 0xfb, 0x04,
    ]

    /// D3 32 字节密钥经分段 XOR 掩码后的密文字节
    private static let d3EncA: [UInt8] = [
        0x81, 0x6d, 0x9f, 0x6c, 0xc3, 0x55, 0xe9, 0xea,
        0xcd, 0xe9, 0xe9, 0xcf, 0x72, 0xe8, 0xba, 0x95,
    ]
    private static let d3EncB: [UInt8] = [
        0xed, 0xca, 0xd6, 0x6b, 0x0d, 0x33, 0x67, 0xc0,
        0xe1, 0x6e, 0xc1, 0x87, 0xed, 0x8c, 0x1f, 0xe7,
    ]
    private static let d3MaskA: [UInt8] = [
        0x33, 0xcc, 0x69, 0x96, 0xa5, 0x5a, 0x1b, 0xe4,
        0x71, 0x8e, 0xd2, 0x2d, 0x04, 0xfb, 0x46, 0xb9,
    ]
    private static let d3MaskB: [UInt8] = [
        0x96, 0x69, 0x5a, 0xa5, 0x3c, 0xc3, 0xe4, 0x1b,
        0x2d, 0xd2, 0x71, 0x8e, 0xfb, 0x04, 0x46, 0xb9,
    ]

    static func frontendKeyData() -> Data {
        return deriveKey(encA: fgEncA, encB: fgEncB, maskA: fgMaskA, maskB: fgMaskB)
    }

    static func model3dKeyData() -> Data {
        return deriveKey(encA: d3EncA, encB: d3EncB, maskA: d3MaskA, maskB: d3MaskB)
    }

    private static func deriveKey(encA: [UInt8], encB: [UInt8], maskA: [UInt8], maskB: [UInt8]) -> Data {
        guard encA.count == 16, encB.count == 16, maskA.count == 16, maskB.count == 16 else {
            return Data()
        }
        var out = [UInt8](repeating: 0, count: 32)
        for i in 0..<16 {
            out[i] = encA[i] ^ maskA[i]
            out[i + 16] = encB[i] ^ maskB[i]
        }
        return Data(out)
    }

    /// 纯内存 AES-256-GCM 解密（CryptoKit AES.GCM.SealedBox）
    static func decrypt(data: Data, keyData: Data) throws -> Data {
        guard data.count >= 12 + 16 else {
            throw CryptoError.ciphertextTooShort(data.count)
        }
        guard keyData.count == 32 else {
            throw CryptoError.keyDerivationFailed
        }
        let nonceData = data.subdata(in: 0..<12)
        let cipherData = data.subdata(in: 12..<(data.count - 16))
        let tagData = data.subdata(in: (data.count - 16)..<data.count)
        let nonce: AES.GCM.Nonce
        do {
            nonce = try AES.GCM.Nonce(data: nonceData)
        } catch {
            throw CryptoError.invalidNonce
        }
        let sealedBox: AES.GCM.SealedBox
        do {
            sealedBox = try AES.GCM.SealedBox(nonce: nonce, ciphertext: cipherData, tag: tagData)
        } catch {
            throw CryptoError.invalidSealBox
        }
        let key = SymmetricKey(data: keyData)
        return try AES.GCM.open(sealedBox, using: key)
    }

    /// 内存缓存（避免每次路由请求重复解密几百 KB JS）
    private static let cacheLock = NSLock()
    private static var plaintextCache: [String: Data] = [:]
    private static let maxCacheEntries = 16

    /// 解密 Bundle `Resources/enc/` 下指定的前端 `.enc` 密文资源
    static func decryptBundledFrontend(encRelativePath: String) -> Data? {
        let cacheKey = "fg:" + encRelativePath
        cacheLock.lock()
        if let cached = plaintextCache[cacheKey] {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        guard let fileURL = resolveBundledFile(relativePath: encRelativePath) else { return nil }
        guard let encData = try? Data(contentsOf: fileURL) else { return nil }
        guard let plain = try? decrypt(data: encData, keyData: frontendKeyData()) else { return nil }

        cacheLock.lock()
        if plaintextCache.count >= maxCacheEntries {
            plaintextCache.removeAll(keepingCapacity: true)
        }
        plaintextCache[cacheKey] = plain
        cacheLock.unlock()
        return plain
    }

    /// 解密 Bundle `Resources/enc3d/<key>.enc` 3D 模型资产（t78 Filament 加载车模调用）
    static func decryptBundledModel3D(assetKey: String) -> Data? {
        let clean = assetKey.hasPrefix("enc3d/") ? String(assetKey.dropFirst("enc3d/".count)) : assetKey
        let rel = "enc3d/" + (clean.hasSuffix(".enc") ? clean : clean + ".enc")
        let cacheKey = "d3:" + rel
        cacheLock.lock()
        if let cached = plaintextCache[cacheKey] {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        guard let fileURL = resolveBundledFile(relativePath: rel) else { return nil }
        guard let encData = try? Data(contentsOf: fileURL) else { return nil }
        guard let plain = try? decrypt(data: encData, keyData: model3dKeyData()) else { return nil }

        cacheLock.lock()
        if plaintextCache.count >= maxCacheEntries {
            plaintextCache.removeAll(keepingCapacity: true)
        }
        plaintextCache[cacheKey] = plain
        cacheLock.unlock()
        return plain
    }

    private static func resolveBundledFile(relativePath: String) -> URL? {
        guard !relativePath.contains("..") else { return nil }
        let base = Bundle.main.resourceURL ?? Bundle.main.bundleURL
        for sub in ["AppRes", "Resources"] {
            let direct = base.appendingPathComponent(sub).appendingPathComponent(relativePath)
            if FileManager.default.fileExists(atPath: direct.path) {
                return direct
            }
        }
        let fallback = base.appendingPathComponent(relativePath)
        if FileManager.default.fileExists(atPath: fallback.path) {
            return fallback
        }
        return nil
    }
}
