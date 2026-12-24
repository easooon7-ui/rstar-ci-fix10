import XCTest
import CryptoKit
import CommonCrypto
@testable import RStarCarControl

/// t77 数字钥匙证书/协议/帧队列纯离线单元测试（不访问网络、不连接真实蓝牙硬件）
final class DkBleKeyTests: XCTestCase {

    // MARK: 1. CSR DER 结构递归 TLV 校验（验证嵌套与 SPKI 未多包一层 0x30）

    private func parseTLV(_ data: Data, from offset: Int) -> TLV? {
        let buf = Data(data) // 归零 startIndex 为 0
        guard offset >= 0, offset + 2 <= buf.count else { return nil }
        let tag = buf[offset]
        var idx = offset + 1
        var len = Int(buf[idx]); idx += 1
        if (len & 0x80) != 0 {
            let numBytes = len & 0x7F
            guard numBytes == 1 || numBytes == 2, idx + numBytes <= buf.count else { return nil }
            if numBytes == 1 { len = Int(buf[idx]) } else { len = (Int(buf[idx]) << 8) | Int(buf[idx + 1]) }
            idx += numBytes
        }
        guard idx + len <= buf.count else { return nil }
        return TLV(tag: tag, content: Data(buf.subdata(in: idx..<(idx + len))), endOffset: idx + len)
    }

    private func parseChildren(_ seqContent: Data) -> [TLV] {
        var out: [TLV] = []
        let buf = Data(seqContent)
        var pos = 0
        while pos < buf.count {
            guard let tlv = parseTLV(buf, from: pos), tlv.endOffset > pos else { break }
            out.append(tlv)
            pos = tlv.endOffset
        }
        return out
    }

    func testCsrPkcs10StructureAndDerEcdsaSignature() {
        let deviceId = "DK-TEST-0001ABCDEF"
        let store = DkCertStore.shared
        let pem = store.csrPem(deviceId: deviceId)

        XCTAssertTrue(pem.hasPrefix("-----BEGIN CERTIFICATE REQUEST-----\n"))
        XCTAssertTrue(pem.hasSuffix("-----END CERTIFICATE REQUEST-----\n"))
        for line in pem.components(separatedBy: "\n") where !line.isEmpty && !line.hasPrefix("-----") {
            XCTAssertLessThanOrEqual(line.count, 64, "PEM 行宽必须 <= 64 字符")
        }

        let b64 = DkCrypto.stripPem(pemRepresentation: pem)
        guard let der = Data(base64Encoded: b64), let root = parseTLV(der, from: 0) else {
            XCTFail("CSR DER 解析失败"); return
        }
        XCTAssertEqual(root.tag, 0x30)
        XCTAssertEqual(root.endOffset, der.count, "外层 SEQUENCE 长度必须精确包裹整个 CSR")

        let topChildren = parseChildren(root.content)
        XCTAssertEqual(topChildren.count, 3, "PKCS#10 顶层必须恰好 3 项：CRI, sigAlg, signature")
        XCTAssertEqual(topChildren[0].tag, 0x30) // CRI
        XCTAssertEqual(topChildren[1].tag, 0x30) // sigAlg
        XCTAssertEqual(topChildren[2].tag, 0x03) // signature BIT STRING

        // CRI 子元素：version(02 01 00), subject(30...), SPKI(30... 原始嵌入), attributes(A0 00)
        let criChildren = parseChildren(topChildren[0].content)
        XCTAssertEqual(criChildren.count, 4)
        XCTAssertEqual(criChildren[0].tag, 0x02)
        XCTAssertEqual(Array(criChildren[0].content), [0x00])
        XCTAssertEqual(criChildren[1].tag, 0x30)
        XCTAssertEqual(criChildren[2].tag, 0x30, "subjectPKInfo 的 tag 必须是直接嵌入的 SPKI SEQUENCE")
        XCTAssertEqual(criChildren[3].tag, 0xA0)
        XCTAssertEqual(criChildren[3].content.count, 0)

        // SPKI 结构校验：AlgorithmIdentifier SEQ + BIT STRING (0x03) 首字节 0x00 + 65 字节 04||X||Y 公钥
        let spkiChildren = parseChildren(criChildren[2].content)
        XCTAssertEqual(spkiChildren.count, 2)
        XCTAssertEqual(spkiChildren[1].tag, 0x03)
        XCTAssertEqual(spkiChildren[1].content.first, 0x00)
        XCTAssertEqual(spkiChildren[1].content.count, 66, "未压缩 P-256 公钥 BIT STRING 内容应为 1+65=66 字节（不多包一层 0x30）")
        XCTAssertEqual(spkiChildren[1].content[1], 0x04)

        // subject Name CN = UTF8String(deviceId)
        let subjectRdnSeq = parseChildren(criChildren[1].content)
        XCTAssertEqual(subjectRdnSeq.count, 1)
        let subjectAttrSeq = parseChildren(subjectRdnSeq[0].content)
        XCTAssertEqual(subjectAttrSeq.count, 1)
        let cnPair = parseChildren(subjectAttrSeq[0].content)
        XCTAssertEqual(cnPair.count, 2)
        XCTAssertEqual(cnPair[0].tag, 0x06)
        XCTAssertEqual(Array(cnPair[0].content), [0x55, 0x04, 0x03])
        XCTAssertEqual(cnPair[1].tag, 0x0C)
        XCTAssertEqual(String(data: cnPair[1].content, encoding: .utf8), deviceId)

        // signatureAlgorithm OID = ecdsa-with-SHA256
        let algChildren = parseChildren(topChildren[1].content)
        XCTAssertEqual(algChildren.count, 1)
        XCTAssertEqual(algChildren[0].tag, 0x06)
        XCTAssertEqual(Array(algChildren[0].content), [0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x04, 0x03, 0x02])

        // BIT STRING 内为 DER ECDSA 签名（0x30 开头、可由公钥验签通过）
        let bitContent = topChildren[2].content
        XCTAssertEqual(bitContent.first, 0x00)
        let sigBytes = bitContent.subdata(in: 1..<bitContent.count)
        XCTAssertEqual(sigBytes.first, 0x30)
        let pubkey = store.ensureKeyPair().publicKey
        guard let ecSig = try? P256.Signing.ECDSASignature(derRepresentation: sigBytes) else {
            XCTFail("签名非合法 X9.62 DER 编码"); return
        }
        XCTAssertTrue(pubkey.isValidSignature(ecSig, for: topChildren[0].fullTLV()))
    }

    // MARK: 2. AES-CBC 0x30 补齐怪癖与 AES-GCM AAD=IV12

    func testAesCbcPaddingQuirkWithAsciiZero() {
        let shortKey = Data("k1".utf8) // 2 字节密钥，剩余 14 字节补 0x30（ASCII '0'）而非 0x00
        let expectedKey16 = Data([0x6B, 0x31] + Array(repeating: UInt8(0x30), count: 14))
        XCTAssertEqual(DkCrypto.padKey16WithAsciiZero(shortKey), expectedKey16)

        let msg = Data("RStar-DK1.5-cbc-roundtrip-payload".utf8)
        let iv = Data([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16])
        guard let enc = DkCrypto.aesCbcEncrypt(key: shortKey, iv: iv, data: msg) else {
            XCTFail("AES-CBC 加密失败"); return
        }
        XCTAssertEqual(enc.count % 16, 0, "PKCS7 密文必须是 16 的整数倍")
        XCTAssertEqual(DkCrypto.aesCbcDecrypt(key: shortKey, iv: iv, data: enc), msg)
    }

    func testAesGcmAadIv12RoundtripAndRejectWrongAad() {
        let key = Data(repeating: 0x42, count: 16)
        let iv12 = Data([0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88, 0x99, 0xAA, 0xBB, 0xCC])
        let plain = Data("DK-APDU-SECRET".utf8)
        guard let sealed = DkCrypto.aesGcmEncrypt(data: plain, key16: key, iv12: iv12, aad: iv12) else {
            XCTFail("GCM 加密失败"); return
        }
        XCTAssertEqual(DkCrypto.aesGcmDecryptAadIv(cipherAndTag: sealed, key: key, iv12: iv12), plain, "AAD=IV12 时必须成功解密")
        // 验证：若按无 AAD 解密密钥相同但认证失败（证明加密时确实绑定了 IV12 作为 AAD）
        XCTAssertNil(DkCrypto.aesGcmDecrypt(cipherAndTag: sealed, key16: key, iv12: iv12), "加密绑定 AAD=IV12 后无 AAD 打开必须失败")
    }

    // MARK: 3. 4 种 signVariants 消息格式精确字节

    func testSignVariantsExactFormats() {
        XCTAssertEqual(DkCloudClient.signVariantMessage(a: "A", b: "B", c: "C", mode: 0), "[A, B, C]")
        XCTAssertEqual(DkCloudClient.signVariantMessage(a: "A", b: "B", c: "C", mode: 1), "A,B,C")
        XCTAssertEqual(DkCloudClient.signVariantMessage(a: "A", b: "B", c: "C", mode: 2), "ABC")
        XCTAssertEqual(DkCloudClient.signVariantMessage(a: "A", b: "B", c: "C", mode: 3), "A|B|C")
    }

    // MARK: 4. 外层 0xFE 帧重组与异常长度对齐（8 <= L <= 4096）

    func testOuterFrameReassemblyBoundsAndAlignment() {
        // 构造两帧：L=8 和 L=20，中间夹非 0xFE 噪声字节与非法长度 L=4
        func makeFrame(_ len: Int, tagByte: UInt8) -> Data {
            var d = Data([0xFE, 0x01, UInt8((len >> 8) & 0xFF), UInt8(len & 0xFF)])
            while d.count < len { d.append(tagByte) }
            return d
        }
        let f1 = makeFrame(8, tagByte: 0xAA)
        let f2 = makeFrame(20, tagByte: 0xBB)
        var buf = Data([0x12, 0x34]) + Data([0xFE, 0x00, 0x00, 0x04, 0x00, 0x00]) + f1 + f2.prefix(9)
        let out1 = DkCrypto.extractFrames(from: &buf)
        XCTAssertEqual(out1, [f1], "第一段应切出 1 帧 f1，剩余 f2 前 9 字节留在缓冲区")
        buf.append(f2.suffix(from: 9))
        let out2 = DkCrypto.extractFrames(from: &buf)
        XCTAssertEqual(out2, [f2])
        XCTAssertTrue(buf.isEmpty)
    }

    // MARK: 5. 事件队列 240 容量上限与排空契约

    func testBleEventQueueCapacity240AndDrain() {
        let q = BleEventQueue()
        for i in 0..<260 {
            q.pushEvent(["type": "t", "seq": i])
        }
        let json = q.pollJson()
        guard let data = json.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let events = obj["events"] as? [[String: Any]] else {
            XCTFail("pollJson 返回不是含 events 字典数组的 JSON 对象"); return
        }
        XCTAssertEqual(events.count, 240, "队列上限必须精确为 240（0xf0）")
        XCTAssertEqual(events.first?["seq"] as? Int, 20, "满 240 时溢出最旧事件，首条序号应为 20")
        XCTAssertEqual(events.last?["seq"] as? Int, 259)
        // poll 后队列清空
        let emptyJson = q.pollJson()
        XCTAssertEqual(emptyJson.replacingOccurrences(of: " ", with: ""), "{\"events\":[]}")
    }

    // MARK: 6. 11 个 GATT UUID 与 22 个近场 action 全集

    func testGatt11UuidsAnd22NearfieldActions() {
        XCTAssertEqual(DkGattUUID.allElevenUuidStrings.count, 11)
        XCTAssertEqual(DkGattUUID.notifyOnlyUUIDs, Set([DkGattUUID.v1.uppercased(), DkGattUUID.x1.uppercased(), DkGattUUID.z1.uppercased()]))
        XCTAssertEqual(DkBleManager.supportedNearfieldActions.count, 22)
        XCTAssertTrue(DkBleManager.supportedNearfieldActions.contains("authorized_start"))
        XCTAssertTrue(DkBleManager.supportedNearfieldActions.contains("window_vent"))
        XCTAssertEqual(DkBleManager.statusMapKeys.count, 20)
    }
}

private struct TLV {
    let tag: UInt8
    let content: Data
    let endOffset: Int
}

private extension TLV {
    /// 重建完整 TLV 编码（tag + DER 最小长度字节 + content），用于 ECDSA 验签消息字节核对
    func fullTLV() -> Data {
        var tlv = Data([tag])
        if content.count < 0x80 {
            tlv.append(UInt8(content.count))
        } else if content.count <= 0xFF {
            tlv.append(contentsOf: [0x81, UInt8(content.count)])
        } else {
            tlv.append(contentsOf: [0x82, UInt8((content.count >> 8) & 0xFF), UInt8(content.count & 0xFF)])
        }
        tlv.append(content)
        return tlv
    }
}
